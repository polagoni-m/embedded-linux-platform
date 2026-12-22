# Design notes

These notes summarise the pipeline, the formulas the code implements, the main design choices and where each
headline number comes from. The topic write-ups are in [i2c-approach.md](i2c-approach.md),
[verified-boot.md](verified-boot.md), [ota.md](ota.md) and [reproduce.md](reproduce.md); the full results table is
in the [README](../README.md).

## What it does

A Buildroot BR2_EXTERNAL tree (Buildroot 2026.02.3, Linux 6.18.7, U-Boot 2026.01) builds two emulated targets. On
QEMU `vexpress-a9` an out-of-tree I2C IIO driver reads QEMU's TMP105 temperature-sensor model and a C++17 daemon
streams the readings as 64-byte UDP packets. On QEMU aarch64 `virt`, U-Boot verifies a signed FIT image and boots
one of two root-filesystem slots, with signed A/B updates and boot-count rollback. A separate FPGA design (SPI
slave, UART, 16-tap FIR) is verified in Verilator/cocotb and SymbiYosys and run through Yosys/nextpnr. Everything
runs in QEMU, Verilator or the synthesis tools; no physical board or FPGA is involved, and the sensor readings are
values set on the QEMU model through QMP.

## How it works

```mermaid
flowchart LR
    subgraph Build["Buildroot (br2-external/)"]
        DEF[configs/*_defconfig] --> BR[Buildroot make]
        PKG[package/elp-tmp105-iio<br/>package/elp-telemetryd] --> BR
        BR --> PB[post-build.sh<br/>mkimage: signed FIT]
        PB --> PI[post-image.sh / scripts/mkdisk.sh<br/>A/B disk image]
    end
    subgraph Vex["qemu-system-arm -M vexpress-a9"]
        QMP[QMP qom-set temperature] --> TMP[TMP105 model, I2C 0x48]
        TMP --> DRV[elp_tmp105.ko<br/>IIO in_temp_raw]
        DRV --> TD1[telemetryd<br/>pread at 10 Hz]
    end
    subgraph A64["qemu-system-aarch64 -M virt"]
        UB[U-Boot elp_boot<br/>BOOT_ORDER / BOOT_x_LEFT] --> FIT[bootm: verify RSA-2048/SHA-256 FIT]
        FIT --> LNX[Linux slot A or B]
        LNX --> HC[S99health -> elp-ota mark-good]
        OTA[elp-ota install bundle.tar] --> UB
    end
    PI --> A64
    BR --> Vex
    TD1 -- UDP :47800 --> HOST[host: pytest + pexpect<br/>tests/qemu/]
    HOST --> RES[results/*.txt, *.log, *.csv]
    subgraph HDL["hdl/"]
        FD[scripts/fir_design.py] --> RTL[rtl/*.sv]
        RTL --> COC[cocotb + Verilator]
        RTL --> SBY[SymbiYosys]
        RTL --> SYN[Yosys + nextpnr]
        COC --> HR[hdl/results/]
        SBY --> HR
        SYN --> HR
    end
```

Stages:

1. **Build.** [`br2-external/configs/`](../br2-external/configs/) holds the two defconfigs; kernel and U-Boot
   fragments and rootfs overlays live under [`br2-external/board/elp/`](../br2-external/board/elp/). The packages
   in [`br2-external/package/`](../br2-external/package/) build the driver and the daemon.
   [`post-build.sh`](../br2-external/board/elp/qemu-aarch64/post-build.sh) signs the FIT described by
   [`fit-image.its`](../br2-external/board/elp/qemu-aarch64/fit-image.its), and
   [`scripts/mkdisk.sh`](../scripts/mkdisk.sh) lays out the disk (FAT env, ext4 slot A, ext4 slot B).
2. **Driver.** [`drivers/elp-tmp105/elp_tmp105.c`](../drivers/elp-tmp105/elp_tmp105.c) binds to `ti,tmp105`
   through the device-tree overlay
   [`elp-tmp105-overlay.dts`](../br2-external/board/elp/qemu-vexpress/elp-tmp105-overlay.dts), checks the device in
   probe, sets 12-bit resolution and exposes `in_temp_raw`, `in_temp_scale` and `resolution_bits`.
3. **Daemon.** [`daemon/src/telemetryd.cpp`](../daemon/src/telemetryd.cpp) reads the IIO attribute with `pread` on a
   kept-open fd, reopens the device if it disappears, and sends packets built by
   [`daemon/src/packet.cpp`](../daemon/src/packet.cpp); [`daemon/src/iio_latency.cpp`](../daemon/src/iio_latency.cpp)
   measures read latency.
4. **Boot and update.** The U-Boot environment in
   [`elp-ab.env`](../br2-external/board/elp/qemu-aarch64/elp-ab.env) picks a slot, decrements its counter and runs
   `bootm`; [`elp-ota`](../br2-external/board/elp/qemu-aarch64/rootfs-overlay/usr/sbin/elp-ota) installs bundles
   and marks slots good; [`S99health`](../br2-external/board/elp/qemu-aarch64/rootfs-overlay/etc/init.d/S99health)
   decides when the running slot is healthy. [`scripts/mkbundle.sh`](../scripts/mkbundle.sh) creates bundles.
5. **Tests and measurements.** [`tests/qemu/`](../tests/qemu/) drives QEMU over the serial console (pexpect) and
   QMP; [`scripts/measure_boot.py`](../scripts/measure_boot.py) times 10 boots per target.
6. **HDL.** [`hdl/scripts/fir_design.py`](../hdl/scripts/fir_design.py) designs and quantises the FIR and writes
   the coefficient include; [`hdl/tb/`](../hdl/tb/) holds the cocotb benches,
   [`hdl/formal/spi_slave.sby`](../hdl/formal/spi_slave.sby) the formal tasks and
   [`hdl/scripts/synth.sh`](../hdl/scripts/synth.sh) the synthesis flow.

## Key equations

**Temperature conversion** ([`elp_tmp105.c`](../drivers/elp-tmp105/elp_tmp105.c), read path and `read_raw`). The
16-bit register is left-justified, so the driver sign-extends and shifts:

$$\text{raw} = \mathrm{sext}_{16}(r) \gg 4, \qquad T\,[\text{m}^\circ\text{C}] = 62.5 \cdot \text{raw}$$

$r$ is the register word, $\mathrm{sext}_{16}$ sign-extends from bit 15 (`sign_extend32(ret, 15)`), and 62.5 m°C per count is reported as `in_temp_scale` (IIO convention: userspace multiplies).

**FIR filter, fixed point** ([`hdl/rtl/fir16.sv`](../hdl/rtl/fir16.sv); bit-exact model `fir_fixed` in
[`hdl/model/fir_model.py`](../hdl/model/fir_model.py)):

$$\text{acc}[n] = \sum_{k=0}^{15} x[n-k]\, c_k, \qquad y[n] = \text{sat}_{16}\!\left(\left(\text{acc}[n] + 2^{14}\right) \gg 15\right)$$

$x$ are int16 samples, $c_k$ are Q1.15 coefficients that sum to 32768 (unity DC gain), acc is a 36-bit accumulator
(`ACCW = 36`), the $+2^{14}$ followed by an arithmetic shift is round-half-up, and $\text{sat}_{16}$ clips to
[-32768, 32767].

**Coefficient quantisation** (`quantise` in [`fir_design.py`](../hdl/scripts/fir_design.py)):
$c_k = \text{clip}(\text{round}(h_k \cdot 2^{15}))$, with $h$ from `scipy.signal.firwin(16, 0.25)` and a Hamming
window.

**SQNR** (`main` in [`fir_design.py`](../hdl/scripts/fir_design.py)):

$$\text{SQNR} = 10 \log_{10} \frac{\overline{y_{ref}^2}}{\overline{(y_{fix} - y_{ref})^2}}$$

$y_{ref}$ is the float-coefficient convolution and $y_{fix}$ the fixed-point output, over 200000 uniform random
samples in ±16384.

**CRC-32 of each telemetry packet** ([`daemon/src/packet.cpp`](../daemon/src/packet.cpp), `make_table` and `crc32`):
reflected IEEE polynomial 0xEDB88320, table-driven, $c \leftarrow T[(c \oplus b) \,\&\, \text{0xFF}] \oplus (c \gg 8)$,
matching robot-telemetry-net so its receivers decode the packets unchanged.

**Latency percentile** (`pct` in [`iio_latency.cpp`](../daemon/src/iio_latency.cpp)): nearest rank on sorted
samples, $p_q = s_{\lceil q n / 100 \rceil}$ (clamped to $[1, n]$).

**A/B slot choice** (`elp_pick` in [`elp-ab.env`](../br2-external/board/elp/qemu-aarch64/elp-ab.env)): boot the first
slot $s$ in `BOOT_ORDER` with `BOOT_s_LEFT` > 0, after decrementing that counter; if none is left,
reset both counters to 3 and reset the machine. `elp-ota mark-good` restores the counter to 3 once `S99health` passes.

## Design choices

- **vexpress-a9 for the sensor and aarch64 `virt` for boot/OTA, rather than one target**, because `virt` has no I2C
  bus (`-device tmp105` fails, see [`virt_has_no_i2c.txt`](../results/vexpress/virt_has_no_i2c.txt)), while
  vexpress-a9 has QEMU's SBCon I2C controller and TMP105 model with no QEMU patches.
- **An IIO driver rather than using the in-tree `lm75` hwmon driver**, to exercise probe checks, devm resources,
  a custom sysfs attribute and PM; `lm75` is disabled in the kernel fragment so only one driver can bind.
- **`pread` on a kept-open fd rather than open/read/close per sample**, which the latency tool measures directly:
  p50 2608 us vs 2898 us.
- **Signature required on the FIT configuration (`required = "conf"`) and legacy image formats disabled**, so
  `bootm` refuses unsigned, tampered or wrongly keyed images; signing the configuration binds kernel and DTB together.
- **A small shell updater (`elp-ota`) following RAUC's variable names rather than RAUC itself**, because RAUC's
  build dependencies did not fit the disk budget; keeping `BOOT_ORDER` / `BOOT_x_LEFT` and `rauc.slot=` keeps the
  scheme compatible.
- **Health-gated commit**: a new slot only gets its counter restored after the daemon is alive, passes `--selftest`
  and 3 UDP packets are seen; otherwise U-Boot exhausts 3 attempts and falls back.
- **Same 64-byte packet format as robot-telemetry-net**, reimplementing only the writer and CRC, so existing
  receivers work unchanged.
- **One-MAC FIR (16 cycles per sample) rather than 16 parallel multipliers**, which uses 1 DSP block on iCE40 UP5K
  and 1 MULT18 on ECP5.
- **A bit-exact NumPy model as the cocotb reference** rather than float tolerance checks, so any RTL arithmetic
  change shows up as a mismatch.
- **Formal reachability as negated assertions under ABC BMC** rather than SBY `cover` mode, because the packaged SMT
  solvers hung; three injected mutants check that the proof is not vacuous.

## Limits and assumptions

- **Emulation only.** All boot, driver and update results are from QEMU with TCG (no KVM) on a shared WSL2 host;
  times depend on host load and say nothing about a Cortex-A9 or Cortex-A53 chip. The 11.88 s maximum boot is the
  first, cold-cache run.
- **The sensor is QEMU's model.** Temperatures are set through QMP; on aarch64 the daemon runs in heartbeat
  (no-sensor) mode.
- **Verified boot scope.** The chain starts at U-Boot; `u-boot.bin` and the control DTB holding the public key come
  from QEMU and are not authenticated. Only kernel and DTB are signed; the root filesystem has no dm-verity.
- **Known bypass.** The U-Boot environment is writable and `booti`, `bootz`, `bootefi`, `bootflow` and `go` remain
  enabled, so changing `bootcmd` boots an unsigned kernel
  ([`vboot_env_bypass.log`](../results/aarch64/vboot_env_bypass.log)). The fix (writable-variable list, disabled boot
  commands) needs a U-Boot rebuild and is not done.
- **Update robustness.** Single-copy environment, no watchdog (a hang without panic is not retried), power loss
  during an update not tested. Development keys only.
- **HDL.** Never loaded on an FPGA; Fmax is nextpnr's static estimate and iCE40 UP5K misses its 48 MHz target
  (46.31 MHz). Formal properties cover the SPI control path; data values are checked by cocotb.
- **Sample sizes.** 10 boots per target; 2000 `pread` and 1000 open/read/close latency samples.
- **CI** runs the daemon tests, the kernel-module build, cocotb, formal and synthesis; Buildroot builds and QEMU
  tests are local only and their logs are committed.

## Where the numbers come from

| Result | Producing script | Output file |
|---|---|---|
| Boot to login median 5.02 s (min 4.13, max 11.88); to telemetryd ready 4.34 s; to "Starting kernel" 1.01 s; direct `-kernel` 3.07 s; vexpress 4.39 s | [`scripts/measure_boot.py`](../scripts/measure_boot.py) | [`results/boot/summary.md`](../results/boot/summary.md), [`boot_times.csv`](../results/boot/boot_times.csv) |
| `pread` latency p50 2608 us, p99 4702 us, n=2000, 0 errors; open+read+close p50 2898 us, p99 5202 us | `iio-latency` ([`iio_latency.cpp`](../daemon/src/iio_latency.cpp)) | [`results/driver/read_latency.txt`](../results/driver/read_latency.txt) |
| Sensor/driver/daemon tests 14/14 | [`tests/qemu/test_vexpress_sensor.py`](../tests/qemu/test_vexpress_sensor.py) | [`results/tests/test_vexpress_sensor.txt`](../results/tests/test_vexpress_sensor.txt) |
| Verified boot 4/4 (valid, tampered kernel, wrong key, unsigned FIT) | [`tests/qemu/test_aarch64_vboot.py`](../tests/qemu/test_aarch64_vboot.py) | [`results/tests/test_aarch64_vboot.txt`](../results/tests/test_aarch64_vboot.txt), [`results/aarch64/`](../results/aarch64/) |
| A/B OTA 3/3; bad bundle rolled back after 3 attempts | [`tests/qemu/test_aarch64_ota.py`](../tests/qemu/test_aarch64_ota.py) | [`results/tests/test_aarch64_ota.txt`](../results/tests/test_aarch64_ota.txt), [`ota_rollback_summary.txt`](../results/aarch64/ota_rollback_summary.txt) |
| Daemon host tests: 12 tests, 51 checks | [`daemon/tests/unit_tests.cpp`](../daemon/tests/unit_tests.cpp) | [`results/ci/daemon_host_tests.txt`](../results/ci/daemon_host_tests.txt) |
| Kernel module builds with `W=1` (exit 0) | Buildroot build | [`results/ci/module_build_aarch64_W1.log`](../results/ci/module_build_aarch64_W1.log) |
| cocotb 21/21; 10 coverage groups all bins hit | [`hdl/scripts/run_cocotb.sh`](../hdl/scripts/run_cocotb.sh), [`summarise_cocotb.py`](../hdl/scripts/summarise_cocotb.py) | [`hdl/results/cocotb_summary.md`](../hdl/results/cocotb_summary.md) |
| Formal: proof and BMC-40 PASS, 3/3 reach targets, 3/3 mutants caught | [`hdl/scripts/run_formal.sh`](../hdl/scripts/run_formal.sh) | [`hdl/results/formal.md`](../hdl/results/formal.md) |
| SQNR 79.6 dB; stopband 25.34 dB | [`hdl/scripts/fir_design.py`](../hdl/scripts/fir_design.py) | [`hdl/results/fir_quantization.md`](../hdl/results/fir_quantization.md) |
| iCE40 UP5K 954/5280 LC, Fmax 46.31 MHz; ECP5 25F 1636 TRELLIS_COMB, Fmax 119.89 MHz | [`hdl/scripts/synth.sh`](../hdl/scripts/synth.sh), [`synth_summary.py`](../hdl/scripts/synth_summary.py) | [`hdl/results/synth/summary.md`](../hdl/results/synth/summary.md) |
