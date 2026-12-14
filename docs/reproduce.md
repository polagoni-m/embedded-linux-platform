# Reproducing the results

Tested on Ubuntu 24.04 (WSL2) on x86-64. All paths below are examples; the
Buildroot output and download directories live outside the repository.

## Host packages

```sh
sudo apt-get install -y build-essential cmake git rsync bc cpio unzip file wget \
  qemu-system-arm qemu-system-misc mtools dosfstools fdisk e2fsprogs u-boot-tools \
  python3-pexpect python3-numpy python3-scipy python3-matplotlib python3-venv \
  verilator iverilog yosys nextpnr-ice40 nextpnr-ecp5 fpga-icestorm
python3 -m venv --system-site-packages ~/venvs/elp
~/venvs/elp/bin/pip install cocotb==1.9.2 pytest
# SymbiYosys matching the apt yosys 0.33
git clone --depth 1 --branch yosys-0.33 https://github.com/YosysHQ/sby.git /tmp/sby
make -C /tmp/sby install PREFIX=$HOME/tools/sby && export PATH=$HOME/tools/sby/bin:$PATH
```

## Buildroot images

```sh
wget https://buildroot.org/downloads/buildroot-2026.02.3.tar.xz && tar xf buildroot-2026.02.3.tar.xz
cd buildroot-2026.02.3
export BR2_DL_DIR=~/br-dl
REPO=~/ws/embedded-linux-platform

# ARMv7 sensor target (driver + telemetry)
make O=~/br-out/vexpress BR2_EXTERNAL=$REPO/br2-external elp_qemu_vexpress_defconfig
nice -n 10 make O=~/br-out/vexpress -j6

# aarch64 target (U-Boot verified boot + A/B OTA)
make O=~/br-out/aarch64 BR2_EXTERNAL=$REPO/br2-external elp_qemu_aarch64_defconfig
nice -n 10 make O=~/br-out/aarch64 -j6
```

| Target | Output in `images/` |
|---|---|
| vexpress | `zImage`, `elp-vexpress.dtb` (in-tree DTB plus the TMP105 overlay) and `rootfs.cpio.gz` |
| aarch64 | `u-boot.bin`, `u-boot-control.dtb` (public key inside), `fitImage` (signed), `rootfs.ext4`, `disk.img` (FAT env + slot A + slot B) and `update-1.0.tar` (signed bundle) |

## Run

```sh
scripts/run_vexpress.sh                 # sensor target, Ctrl-A x to quit
scripts/run_qemu.sh                     # aarch64: U-Boot -> signed FIT -> slot A
scripts/run_qemu.sh --mode kernel       # aarch64: direct -kernel boot, no U-Boot
```

## Tests

```sh
source ~/venvs/elp/bin/activate
# daemon (host)
cmake -S daemon -B build/daemon -DELP_BUILD_TESTS=ON && cmake --build build/daemon && ctest --test-dir build/daemon
# QEMU end-to-end (each writes its console logs under results/)
python -m pytest -v tests/qemu/test_vexpress_sensor.py
python -m pytest -v tests/qemu/test_aarch64_vboot.py
python -m pytest -v tests/qemu/test_aarch64_ota.py
python -m pytest -v tests/qemu/test_aarch64_env_lockdown.py   # known gap, xfail
# elp-ota slot bookkeeping (host, no QEMU)
python -m pytest -v tests/host/test_elp_ota_cli.py
python scripts/measure_boot.py --runs 10
# kernel module against a kernel.org tree (what CI runs)
scripts/ci_kmod_build.sh arm64 ~/br-dl/linux/linux-6.18.7.tar.xz
# HDL
hdl/scripts/run_cocotb.sh
hdl/scripts/run_formal.sh
hdl/scripts/synth.sh
python3 hdl/scripts/fir_design.py
```

The driver read-latency numbers come from `iio-latency`, which runs on the
target and is driven by `test_vexpress_sensor.py::test_read_latency`.

## Disk use

| Item | Size |
|---|---|
| `~/br-dl` (sources and toolchains) | about 0.5 GB |
| `~/br-out/aarch64` after the build | about 2.9 GB, measured with finished package build directories emptied during the build (Buildroot keeps them by default, so expect more) |
| Saved aarch64 images (`~/elp-images/aarch64`) | about 120 MB |

The aarch64 target excludes unused kernel sources (`br2-external/external.mk`).
Run `make O=... clean` when you are done with a target.
