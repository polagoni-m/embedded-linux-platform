# embedded-linux-platform

An embedded Linux platform built with Buildroot and run entirely in
emulation:

* an out-of-tree I2C IIO driver for a TMP105, with a C++ daemon that sends
  its readings as UDP telemetry;
* U-Boot verified boot of a signed FIT image;
* A/B root filesystem updates with boot-count rollback;
* a small FPGA design (SPI slave, UART, 16-tap FIR) verified with cocotb
  and SymbiYosys and synthesised with Yosys/nextpnr.

**Everything here runs in QEMU, Verilator and Yosys/nextpnr. Nothing has run
on a physical board.**
* Development signing keys are generated locally on first build
  (`scripts/gen_dev_keys.sh`, gitignored); none are committed.
* This is a learning and portfolio project, not a product BSP.
* FPGA Fmax figures are nextpnr static-timing estimates, never measured on
  silicon.

## Contents

| Path | What |
|---|---|
| `br2-external/` | Buildroot BR2_EXTERNAL tree (Buildroot 2026.02.3, Linux 6.18.7, U-Boot 2026.01). Two defconfigs, board files, rootfs overlays, packages for the driver and the daemon |
| `drivers/elp-tmp105/` | out-of-tree TMP105 IIO driver (**GPL-2.0-only**) and its DT binding |
| `daemon/` | `telemetryd`, `telemetry-probe` and `iio-latency` (C++17, MIT) with host unit tests |
| `scripts/` | QEMU launchers, A/B disk and OTA bundle tools, boot-time measurement, CI kernel-module build |
| `tests/` | pexpect + QMP end-to-end tests that drive QEMU |
| `keys/dev/` | locally generated dev keys (gitignored): FIT signing key and OTA CA/signer |
| `hdl/` | fpga-spi-dsp: SystemVerilog RTL, cocotb benches, formal, synthesis |
| `hdl/uvm/`, `hdl/rtl/cdc/` | SystemVerilog UVM testbench; CDC blocks (synchroniser, async FIFO, FIR in its own clock domain) |
| `results/`, `hdl/results/` | logs and numbers produced by the scripts. Every figure in this README comes from these files |
| `docs/` | [I2C approach](docs/i2c-approach.md), [verified boot](docs/verified-boot.md), [A/B OTA](docs/ota.md), [reproduce](docs/reproduce.md) |

## Architecture

```
                        host (x86-64, WSL2)
 +----------------------------------------------------------------------+
 |  pytest + pexpect (serial console)    QMP socket     UDP :47800      |
 |        |                                  |              ^           |
 +--------|----------------------------------|--------------|-----------+
          v                                  v              |
 +---------------- qemu-system-arm -M vexpress-a9 ----------|-----------+
 |  TMP105 model (I2C 0x48) <- qom-set temperature          |           |
 |      |                                                   |           |
 |  SBCon I2C @0x10016000 -- i2c-versatile -- i2c-algo-bit  |           |
 |      |                                                   |           |
 |  elp_tmp105.ko (IIO)  -> /sys/bus/iio/devices/iio:deviceN/in_temp_*  |
 |      |                                                   |           |
 |  telemetryd: pread(in_temp_raw) at 10 Hz -> 64-byte packet --------+ |
 +----------------------------------------------------------------------+

 +---------------- qemu-system-aarch64 -M virt,acpi=off -----------------+
 |  u-boot.bin (-bios) + control DTB with RSA public key (-dtb)          |
 |  virtio-blk disk.img:  p1 FAT  uboot.env                              |
 |                        p2 ext4 slot A  (/boot/fitImage signed)        |
 |                        p3 ext4 slot B  (/boot/fitImage signed)        |
 |  Linux -> telemetryd (heartbeats) -> S99health -> elp-ota mark-good   |
 |  elp-ota install http://10.0.2.2:PORT/bundle.tar -> inactive slot     |
 +-----------------------------------------------------------------------+
```

### Two QEMU targets, and why

QEMU's `virt` machine has no I2C bus: `-device tmp105` fails with "No
'i2c-bus' bus found" (`results/vexpress/virt_has_no_i2c.txt`). The
driver therefore runs on `vexpress-a9`. There, QEMU's real SBCon I2C
controller and TMP105 models are present, and no QEMU patches are needed.
U-Boot verified boot and A/B updates run on aarch64 `virt`. The driver and
daemon packages are built for both. See [docs/i2c-approach.md](docs/i2c-approach.md).

## Boot flow (aarch64)

```
QEMU -bios u-boot.bin -dtb u-boot-control.dtb
  -> U-Boot 2026.01: load uboot.env (FAT), pick slot from BOOT_ORDER / BOOT_x_LEFT,
     decrement counter, saveenv
  -> ext4load /boot/fitImage from slot partition
  -> bootm: verify conf-1 RSA-2048/SHA-256 signature (key required = "conf"),
            then SHA-256 of kernel-1 and fdt-1
  -> Linux 6.18.7 (root=/dev/vdaN rauc.slot=X)
  -> BusyBox init: S60telemetryd -> telemetryd ("telemetryd: ready" to /dev/kmsg)
  -> S99health: daemon alive + --selftest + 3 UDP packets seen -> elp-ota mark-good
```

## Device tree

The vexpress board DTB is the in-tree `vexpress-v2p-ca9.dtb` with this
overlay applied by `fdtoverlay`
(`br2-external/board/elp/qemu-vexpress/elp-tmp105-overlay.dts`):

```dts
&v2m_i2c_dvi {
	#address-cells = <1>;
	#size-cells = <0>;

	temperature-sensor@48 {
		compatible = "ti,tmp105";
		reg = <0x48>;
		label = "board-temp";
	};
};
```

The binding is described in `drivers/elp-tmp105/bindings/ti,tmp105-iio.yaml`.

The aarch64 board uses its own full DTS, `br2-external/board/elp/qemu-aarch64/elp-virt.dts`.
It started from QEMU's generated tree and was given its own model and
compatible. It is the DTB inside the signed FIT.

## Driver design (`drivers/elp-tmp105/elp_tmp105.c`, GPL-2.0-only)

* **Binding.** `module_i2c_driver`, matching `ti,tmp105` (OF) and `tmp105`
  (I2C id). The in-tree `lm75` hwmon driver is disabled in the kernel
  fragment so the two cannot both bind.
* **Probe.**
  * Checks the adapter supports SMBus byte and word data.
  * Enables the optional `vs` supply.
  * Reads the configuration register to confirm a device answers. If none
    does, it fails with `-ENODEV` via `dev_err_probe`.
  * Writes 12-bit resolution and reads it back (`-EIO` on mismatch).
  * Registers the IIO device.
  * All resources are `devm_`-managed. A devm action puts the sensor into
    shutdown mode on unbind or remove.
* **IIO interface.**
  * `in_temp_raw` (12-bit two's complement) and `in_temp_scale` = 62.5,
    giving milli-degC.
  * A `resolution_bits` attribute (9 to 12) that waits out the conversion
    time after a change, plus `resolution_bits_available`.
* **Locking and errors.** A mutex serialises register access. I2C errors
  are returned to userspace unchanged.
* **Power management.** Suspend and resume through simple PM ops.

Tests in `tests/qemu/test_vexpress_sensor.py` cover:
* 6 temperatures set through QMP;
* unbind/rebind while the daemon keeps running;
* a probe at an address with no device (fails cleanly);
* module unload and reload;
* the resolution attribute.

## Telemetry daemon

* `telemetryd` reads `in_temp_raw` with `pread` on a kept-open fd. It
  sends 64-byte big-endian UDP packets in the format of
  [robot-telemetry-net](https://github.com/polagoni-m/robot-telemetry-net),
  so that project's receivers decode them unchanged. Only the packet
  writer and CRC-32 were reimplemented here; see
  `daemon/include/elp/packet.hpp`.
* Field mapping: `x` = temperature (degC) and `y` = duration of the sysfs
  read (us). Status bits: 8 = sample valid, 9 = read error, 10 = no sensor
  (heartbeat).
* The daemon reopens the IIO device if it disappears. This happens during
  unbind/rebind.

## Verified boot and OTA

* **Verified boot.**
  * The FIT (kernel + DTB) is signed by `mkimage` in the Buildroot
    post-build script.
  * `-K` puts the public key into U-Boot's control DTB with
    `required = "conf"`.
  * Legacy (unsigned) image formats are disabled in U-Boot.
  * Only `bootm` enforces the signature; other boot paths and the
    environment are not locked down yet (see Limitations).
  * See [docs/verified-boot.md](docs/verified-boot.md).
* **A/B update.**
  * Bundles are a tar of manifest, CMS signature and gzip rootfs.
    `elp-ota` checks the signature against the on-device keyring and the
    payload SHA-256, then writes the inactive slot and flips `BOOT_ORDER`.
  * U-Boot counts down `BOOT_x_LEFT` on every attempt, and the health check
    resets the counter only when the slot is healthy.
  * **RAUC is not used.** Its glib/Python build dependencies did not fit
    this machine's disk budget. The tool follows RAUC's U-Boot variable
    names and `rauc.slot=` convention instead. See
    [docs/ota.md](docs/ota.md) for exactly what is implemented and what is
    not.

## HDL: fpga-spi-dsp (`hdl/`)

```
           +------------------------ fpga_spi_dsp_top -------------------------+
 SCLK ---->| 2-FF sync -> spi_slave (mode 0) --- reg bus (addr, wdata, we, re)  |
 CS_n ---->|               cmd byte {R/W, addr[6:0]}, auto-increment            |
 MOSI ---->|                    |                                               |
 MISO <----|                    v                                               |
           |   register map: ID 0xA5 | VER | SCRATCH | CTRL | UART TX/RX/STATUS  |
           |                 FIR_IN (lo/hi, push) | FIR_OUT | FIR_STATUS | COUNT |
           |        |                    |                        |              |
           |        v                    v                        v              |
           |   uart_tx (8N1) --TX-->  uart_rx (8N1, glitch      fir16: 16 taps,  |
           |   (loopback mux in CTRL)  reject, frame error)     Q1.15, 1 MAC,    |
           |                                                    16 cycles/sample |
           +-------------------------------------------------------------------+
```

* **FIR.**
  * Coefficients come from `hdl/scripts/fir_design.py`
    (`scipy.signal.firwin(16, 0.25)`, Hamming, Q1.15, sum = 32768).
  * Pipeline: fetch, multiply, accumulate, saturate, with a 36-bit
    accumulator and round-half-up.
  * The NumPy model (`hdl/model/fir_model.py`) is bit-exact with the RTL.
  * Quantisation analysis: `hdl/results/fir_quantization.md`.
* **cocotb (Verilator 5.020, cocotb 1.9.2).**
  * Covers impulse, step, random bit-exact, saturation, sine, back-pressure,
    UART waveform and loopback, framing errors, start-bit glitches, and SPI
    register read, write, burst, abort and maximum SCLK rate.
  * Functional coverage counters are merged across tests.
* **SymbiYosys.**
  * Unbounded proof (ABC PDR) of the SPI FSM properties.
  * 40-cycle BMC.
  * Reachability of write, read and burst.
  * Three injected mutants that must break the proof.
* **Synthesis.** Yosys + nextpnr for iCE40 UP5K (bitstream with `icepack`)
  and ECP5 25F (place and route and timing only).

## UVM + CDC verification (`hdl/uvm/`, `hdl/rtl/cdc/`)

A SystemVerilog UVM testbench for the SPI register interface and for the FIR,
and a clock-domain-crossing extension: the FIR moved into its own clock
domain behind two asynchronous FIFOs. Simulation, formal and static checks
only; nothing here has run on an FPGA board.

```
 tb_top
 +-- fpga_spi_dsp_top (clk 100 MHz)  <-- spi_agent: SCLK generated asynchronously to clk
 |                                       (half period 4..16 clk + a random fraction)
 +-- fir_cdc_wrap                     <-- fir_agent on clk_a (driver, sink, monitor)
       clk_a | in  --> async_fifo (Gray ptrs) --> fir16 (clk_b) --> async_fifo --> out | clk_a
             | enable -> sync_2ff ------------------> clk_b
             | b_busy <- sync_2ff <------------------ clk_b
       clk_a / clk_b periods 2-100 ns, ratio 0.1x-10x, jitter on clk_b, chosen per seed
```

**Simulator and UVM.** Verilator 5.054 (conda-forge build, installed in user
space with micromamba) running Accellera **uvm-core 2020.3.1**, the
SystemVerilog UVM reference implementation, fetched at build time. This is
real SystemVerilog UVM, not pyuvm: classes, the factory, `uvm_config_db`,
sequences, TLM analysis ports, phases and objections, `randomize()` with
constraints (Verilator solves them with z3) and covergroups with crosses
(`--coverage-user`, merged with `verilator_coverage`). The Ubuntu 24.04
Verilator package (5.020) is too old for this: among other things it ignores
`randomize()` constraints (CONSTRAINTIGN). CI installs 5.054 from a pinned
conda lock file (`hdl/ci/verilator-linux-64.lock`).

**Testbench (`hdl/uvm/`).**
* `spi_agent`: sequence item (R/W, address, burst length, data, SCLK rate,
  optional CS abort mid-byte), mode-0 driver, pin-level monitor.
* `spi_scoreboard`: register model of `fpga_spi_dsp_top` (FIR registers
  predicted with a bit-exact FIR model); every MISO byte of every read is
  checked, including address wrap 0x7F -> 0x00.
* `fir_agent`: driver with random gaps, sink with random `out_ready` and
  random `enable` pauses, monitor on the clk_a ports; `fir_scoreboard` with
  the bit-exact FIR model (coefficients from the same `fir_coeffs.svh`).
* Covergroups: `cg_spi` (R/W x 11 address regions, burst lengths, SCLK
  rate incl. the f_clk/8 limit, wrap, abort, 3 crosses), `cg_fir_in` (sample
  ranges, gaps, FIFO-full stalls, clock-ratio buckets, 2 crosses),
  `cg_fir_out` (saturation x back-pressure).
* Tests: `spi_rand_test` and `fir_rand_test` (constrained random),
  `spi_corner_test` (SCLK exactly at f_clk/8, CS released at every bit of a
  byte, wrapping bursts, unmapped space, FIR impulse and saturation through
  the registers, UART loopback and overrun) and `fir_corner_test` (impulses,
  positive/negative saturation with and without back-pressure, both FIFOs
  full, FIR side paused through the synchronised enable, full-scale
  Nyquist input).

**Regression** (`hdl/scripts/run_uvm.sh 20`, `hdl/results/uvm/regression.md`):
45 runs, 45 PASS: `spi_rand_test` and `fir_rand_test` with seeds 1-20,
`fir_corner_test` with seeds 1-4, `spi_corner_test`. Totals: SPI 4090 frames,
5747 register writes, 9527 reads checked, 0 mismatches; FIR 6768 samples, 6768
outputs matched bit-exact (80 saturated), 0 mismatches; 1044 metastability
events injected. Testbench build 77 s on 12 threads; each run takes a few seconds.

**Functional coverage** (`hdl/results/uvm/coverage_report.md`, merged over
all runs): `cg_spi` 100%, `cg_fir_in` 100%, `cg_fir_out` 100%;
no bin left unhit. The random tests alone reach 100% / 100% / 55.6%: output
saturation (alone and crossed with back-pressure) comes only from the directed
tests, which is why they exist.

**CDC design (`hdl/rtl/cdc/`).**
* `sync_2ff`: 2-flop synchroniser. With `+define+CDC_META_SIM` an input bit
  that changed less than 300 ps before the sampling edge resolves at random to
  the old or the new value (latency 2 or 3 cycles); the regression runs with
  this metastability injection on and counts the events per synchroniser.
* `async_fifo`: Gray-code pointers (N+1 bits), pessimistic full/empty,
  first-word fall-through; SVA: one-bit Gray steps, pointers hold on push
  while full / pop while empty, Gray copy matches the binary pointer.
* `reset_sync` per domain (asynchronous assert, synchronous release).
* `fir_cdc_wrap`: one result in flight, so the return FIFO cannot overflow
  (also an SVA).

**CDC checks** (`hdl/scripts/run_cdc.sh`, results in `hdl/results/cdc/`):
* **Structural CDC check** (`hdl/scripts/cdc_lint.py`, on the flattened
  Yosys netlist): finds every flop/memory input that depends on another clock
  and classifies it as 2-flop synchroniser, Gray-coded bus, FIFO-memory
  waiver, reconvergence warning or error. The correct wrapper has 0 ERROR (synchronisers and
Gray buses recognised, FIFO memory waived, 1 reviewed reconvergence WARN). The
three deliberately broken variants are all caught: `CDC_BROKEN_NOSYNC`
(enable used in clk_b unsynchronised) -> CDC-NOSYNC, `CDC_BROKEN_COMBO` (AND gate
in front of the synchroniser) -> CDC-COMBO, `CDC_BROKEN_BINPTR` (binary FIFO
pointers synchronised bit by bit) -> CDC-BUS (`hdl/results/cdc/cdc_lint.md`).
On the existing `spi_slave` it infers the three input synchronisers and warns
that SCLK/CS_n/MOSI reconverge, which the SPI protocol makes safe.
* **Formal** (`hdl/formal/async_fifo.sby`, SymbiYosys multiclock, both clocks
  free, with a formal metastability model in `sync_2ff`): unbounded proof (ABC PDR) PASS and 40-step BMC PASS
for: occupancy never above the depth (no overflow/underflow), a full FIFO is
always flagged full, an empty FIFO always flagged empty, Gray copies match and
step by one bit; either side's reset may be released first; "FIFO full"
reachable in frame 16 (non-vacuity)
(`hdl/results/cdc/formal_async_fifo.md`).
* **SVA non-vacuity**: a small bench runs the FIFO SVA on the real RTL (979 pushes,
971 pops, 0 data errors, 0 assertion failures) and on a mutant that registers
the binary pointer as its "Gray" copy (839 assertion failures)
(`hdl/results/cdc/sva_async_fifo.md`).
* **Verilator lint** `-Wall` on the CDC RTL: clean (`verilator_lint.log`).

**Binary-pointer experiment.** With binary pointers synchronised bit by bit, 10 seeds of
`fir_rand_test` with metastability injection (2000 ps window) did not fail, and
neither did the formal proof with the one-cycle metastability model
(`hdl/results/uvm/broken_binptr.md`, `hdl/results/cdc/formal_async_fifo.md`).
In this FIFO a mixed pointer value lasts one cycle and each side can act on it
only once, so the occupancy properties survive. Only the structural rule
(CDC-BUS) flags the bug - a concrete case of why CDC sign-off relies on
structural checks, not on a passing simulation.

**Limitations of this part.**
* Simulation, formal and static checks only; no FPGA board, no gate-level or
  post-route CDC analysis, no SDC constraints on the synchroniser paths.
* `cdc_lint.py` is a small rule-based checker written for this repo, not a
  commercial CDC tool (Spyglass CDC, Questa CDC, Conformal): no reset-domain
  crossing analysis, no glitch analysis beyond "logic in front of a
  synchroniser", no protocol inference beyond the cdc_gray / cdc_fifo_mem
  attributes, and reconvergence is only reported, not proven safe. The
  cdc_gray attribute is trusted, not checked, by the script: that the
  pointer really steps by one bit is checked by the SVA and the formal proof.
* The metastability models are behavioural (random old/new value within a
  window, at most one cycle late); they say nothing about MTBF.
* Free-tool UVM: uvm-core is compiled with `UVM_NO_DPI` (no DPI-based HDL
  back-door access or command-line regex overrides), there is no UVM register
  layer (RAL) model - the SPI register model is a plain class - and
  Verilator's UVM, constraint and covergroup support is recent (this flow
  found one constraint-evaluation quirk: `-16'sh8000` in a `dist`, see
  `hdl/uvm/fir_agent.svh`).
* The register model does not predict UART timing: after a write to
  UART_TXDATA the UART status/data reads are not scored (counted as masked);
  the directed test checks them itself.

## Results

All numbers below were measured in emulation or by the tools named. Source
files are listed per row.

| Area | Result | Source |
|---|---|---|
| Boot, aarch64, U-Boot + signed FIT, QEMU start to login | median 5.02 s (min 4.13, max 11.88), 10 runs | `results/boot/summary.md` |
| Boot, aarch64, U-Boot + signed FIT, QEMU start to telemetryd ready | median 4.34 s | `results/boot/summary.md` |
| Boot, aarch64, U-Boot + FIT verification until "Starting kernel" | median 1.01 s | `results/boot/summary.md` |
| Boot, aarch64, direct `-kernel`, QEMU start to login | median 3.07 s | `results/boot/summary.md` |
| Boot, vexpress-a9 sensor target, QEMU start to telemetryd ready | median 4.39 s (kernel timestamp 4.12 s) | `results/boot/summary.md` |
| Driver read latency, `pread` of `in_temp_raw` (full I2C transaction) | p50 2608 us, p99 4702 us, n=2000, 0 errors | `results/driver/read_latency.txt` |
| Driver read latency, open+read+close | p50 2898 us, p99 5202 us, n=1000 | `results/driver/read_latency.txt` |
| Sensor/driver/daemon end-to-end tests (vexpress) | 14/14 passed | `results/tests/test_vexpress_sensor.txt` |
| Verified boot: valid boots; tampered kernel, wrong key, unsigned FIT rejected 3x then fallback to slot B | 4/4 passed | `results/tests/test_aarch64_vboot.txt`, `results/aarch64/vboot_*.log` |
| A/B OTA: good update switches slots; bad update rolls back after 3 attempts; tampered and foreign bundles refused | 3/3 passed | `results/tests/test_aarch64_ota.txt`, `results/aarch64/ota_*` |
| Daemon host unit tests | 12 tests (51 checks), ctest 2/2 | `results/ci/daemon_host_tests.txt` |
| Kernel module, Buildroot tree, `W=1` | builds clean (`results/ci/module_build_aarch64_W1.log`); `scripts/ci_kmod_build.sh` also runs checkpatch `--strict`, whose output is not in the committed log | `results/ci/module_build_aarch64_W1.log` |
| cocotb | 21/21 passed (FIR 6, UART 5, top 10) | `hdl/results/cocotb_summary.md` |
| Functional coverage | 10 groups, all bins hit (including 256/256 UART byte values and 14/14 SPI write addresses) | `hdl/results/cocotb_summary.md` |
| Formal | proof PASS, BMC-40 PASS, 3/3 cover targets reached, 3/3 mutants caught | `hdl/results/formal.md` |
| UVM regression (Verilator 5.054, uvm-core 2020.3.1) | 45/45 runs PASS (2 random tests x 20 seeds, 4 + 1 directed runs); 9527 SPI reads and 6768 FIR outputs checked, 0 mismatches | `hdl/results/uvm/regression.md` |
| UVM functional coverage, merged | cg_spi 100%, cg_fir_in 100%, cg_fir_out 100% (random tests alone 100% / 100% / 55.6%) | `hdl/results/uvm/coverage_report.md` |
| Structural CDC check | correct design 0 ERROR; 3/3 broken crossings caught (CDC-NOSYNC, CDC-COMBO, CDC-BUS) | `hdl/results/cdc/cdc_lint.md` |
| Async FIFO formal (multiclock) | proof PASS, BMC-40 PASS, full reachable (frame 16) | `hdl/results/cdc/formal_async_fifo.md` |
| FIR quantisation | SQNR 79.6 dB vs float; stopband 25.34 dB (float and Q1.15) | `hdl/results/fir_quantization.md` |
| iCE40 UP5K | 954/5280 LC (536 SB_LUT4), 580 FF, 1/8 DSP, 0 BRAM; Fmax 46.31 MHz (nextpnr, 48 MHz target not met) | `hdl/results/synth/summary.md` |
| ECP5 25F | 1636 TRELLIS_COMB (LUT4 + carry cells), 580 FF, 1 MULT18, 0 BRAM; Fmax 119.89 MHz (nextpnr, 100 MHz target) | `hdl/results/synth/summary.md` |

Boot times are wall-clock times on a shared WSL2 host with TCG emulation (no
KVM). They describe this setup, not a board. The 11.88 s maximum is the
first, cold-cache run.

## Reproduce

Short version (full steps, packages and disk use in [docs/reproduce.md](docs/reproduce.md)):

```sh
cd buildroot-2026.02.3
make O=~/br-out/aarch64 BR2_EXTERNAL=$REPO/br2-external elp_qemu_aarch64_defconfig && make O=~/br-out/aarch64
make O=~/br-out/vexpress BR2_EXTERNAL=$REPO/br2-external elp_qemu_vexpress_defconfig && make O=~/br-out/vexpress
cd $REPO
python -m pytest -v tests/qemu/            # needs both image sets
python scripts/measure_boot.py --runs 10
hdl/scripts/run_cocotb.sh && hdl/scripts/run_formal.sh && hdl/scripts/synth.sh
```

CI (`.github/workflows/ci.yml`) runs only the fast parts:
* the daemon build and tests;
* the kernel module against a kernel.org 6.18.7 tree configured from
  defconfig plus this repo's fragments (`scripts/ci_kmod_build.sh`);
* cocotb, formal and synthesis;
* the UVM regression with 3 seeds and the CDC checks (`hdl-uvm-cdc` job).

The Buildroot builds and QEMU tests are local only. Their logs are
committed in `results/`. The workflow runs on GitHub Actions on every push
and pull request; each step was also run locally with the same commands.

## Limitations

* **QEMU only, no board.**
  * Every boot, driver and update result comes from QEMU. Nothing has run
    on a physical board.
  * The I2C sensor is QEMU's TMP105 model on the vexpress-a9 machine
    (32-bit), behind QEMU's emulated SBCon I2C controller. The aarch64
    `virt` target has no I2C bus, so there the daemon runs in heartbeat
    (no-sensor) mode.
  * Boot times and driver latencies are TCG (no KVM) wall-clock times on a
    shared WSL2 host. They depend on host load and say nothing about a
    real Cortex-A9 or Cortex-A53.
* **HDL.**
  * Simulated with Verilator and synthesised, but never loaded on an FPGA.
  * The UVM/CDC work is simulation, formal and a home-made structural
    check, not a commercial CDC sign-off flow; see the limitations in the
    UVM + CDC section.
  * Fmax is nextpnr's static timing estimate. iCE40 UP5K misses its
    48 MHz target (46.31 MHz).
  * Formal reachability uses negated assertions checked with ABC BMC
    (`reach_*` tasks), not SBY `cover` mode, because the packaged SMT
    solvers hung. The formal properties cover the SPI control path
    (strobes, FSM, MISO timing); data values are checked by the cocotb
    benches.
* **Chain of trust and verified boot scope.**
  * The chain starts at U-Boot. The control DTB that holds the public key
    comes from QEMU (`-dtb`). Nothing authenticates `u-boot.bin` or that
    DTB. On hardware, a ROM or TF-A stage would verify U-Boot and the key
    would be fused or built in.
  * Only the kernel and DTB are signed. The root filesystem has no
    integrity protection (no dm-verity).
  * The whole U-Boot environment is loaded from the writable FAT
    partition, and `booti`, `bootz`, `bootefi`, `bootflow` and `go` stay
    enabled in the `qemu_arm64` U-Boot. Anyone who can write that partition
    (including root on the running system, through `fw_setenv`) can change
    `bootcmd` and boot an unsigned kernel
    (`results/aarch64/vboot_env_bypass.log`). Closing this needs a U-Boot
    rebuild: `CONFIG_ENV_WRITEABLE_LIST` with only `BOOT_ORDER` and
    `BOOT_x_LEFT` writable, those boot commands and the EFI loader disabled,
    and no console interrupt of autoboot. See
    [docs/verified-boot.md](docs/verified-boot.md).
  * Development keys only.
* **Updates.**
  * RAUC is not used. `elp-ota` is a custom shell updater that follows
    RAUC's U-Boot variable names and boot-counter scheme.
  * The U-Boot environment is a single copy (not redundant).
  * There is no watchdog. A boot that hangs without panicking is not
    retried until someone resets the machine.
  * Power loss during an update is not tested.
* **CI covers the fast parts.** `.github/workflows/ci.yml` runs on GitHub
  Actions; the Buildroot builds and QEMU tests are local only.
* **Not a product BSP.** No secure boot of the first stage, no hardening and
  no factory provisioning.

## Licences

* Project code: MIT (`LICENSE`).
* `drivers/elp-tmp105/`: the kernel module is **GPL-2.0-only** (SPDX
  headers, `drivers/elp-tmp105/COPYING`), as code that links against the
  Linux kernel must be.
* `br2-external/board/elp/qemu-aarch64/elp-ab.env` and the U-Boot patch
  generated from it: GPL-2.0+, like U-Boot.
* Third-party tools fetched at build time, not vendored: Accellera
  uvm-core 2020.3.1 (Apache-2.0), Verilator (LGPL-3.0-only or
  Artistic-2.0), Yosys and SymbiYosys (ISC), z3 (MIT), micromamba
  (BSD-3-Clause). `hdl/rtl/cdc/async_fifo.sv` follows the design in
  C. E. Cummings, "Simulation and Synthesis Techniques for Asynchronous FIFO
  Design" (SNUG 2002); the code is written for this repo.
