# embedded-linux-platform

![QEMU serial console: bad OTA update rolls back to slot A](docs/media/demo.gif)

*QEMU aarch64 serial console during a bad OTA update: U-Boot boots slot B three times, the health check fails each time, and the boot counter rolls back to slot A (excerpt of the committed log `results/aarch64/ota_bad_update_rollback.log`, sped up; QEMU emulation, not hardware)*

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
* cocotb, formal and synthesis.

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
* **CI covers only the fast parts.** `.github/workflows/ci.yml` runs on GitHub
  Actions, but the Buildroot builds and QEMU tests are local only.
* **Not a product BSP.** No secure boot of the first stage, no hardening and
  no factory provisioning.

## Docs

- [Design notes](docs/DESIGN_NOTES.md): pipeline, key equations, design choices and where each result comes from.
- Extension branch: [`uvm-cdc`](https://github.com/polagoni-m/embedded-linux-platform/tree/uvm-cdc) (SystemVerilog UVM testbench and clock-domain-crossing checks for the FPGA design).

## Licences

* Project code: MIT (`LICENSE`).
* `drivers/elp-tmp105/`: the kernel module is **GPL-2.0-only** (SPDX
  headers, `drivers/elp-tmp105/COPYING`), as code that links against the
  Linux kernel must be.
* `br2-external/board/elp/qemu-aarch64/elp-ab.env` and the U-Boot patch
  generated from it: GPL-2.0+, like U-Boot.
