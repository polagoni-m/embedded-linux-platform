# Boot time in QEMU (TCG, no KVM)

10 runs per target, wall clock measured on the host from QEMU spawn. Host: WSL2, 12 logical CPUs, shared with other workloads (1-min load average 2.14 at start, 1.95 at end). Emulated CPUs are much slower than real Cortex-A53/A9 silicon, so these numbers describe this emulation setup, not a board.

| Target | Metric | median (s) | min (s) | max (s) |
|---|---|---|---|---|
| aarch64 virt, U-Boot + signed FIT (full chain) | QEMU start to 'Starting kernel' (U-Boot, FIT verify) | 1.01 | 0.66 | 1.33 |
| aarch64 virt, U-Boot + signed FIT (full chain) | kernel timestamp of 'telemetryd: ready' | 3.21 | 2.72 | 9.54 |
| aarch64 virt, U-Boot + signed FIT (full chain) | QEMU start to telemetryd ready | 4.34 | 3.48 | 11.04 |
| aarch64 virt, U-Boot + signed FIT (full chain) | QEMU start to login prompt | 5.02 | 4.13 | 11.88 |
| aarch64 virt, direct kernel boot (-kernel, no U-Boot) | kernel timestamp of 'telemetryd: ready' | 2.83 | 2.63 | 2.98 |
| aarch64 virt, direct kernel boot (-kernel, no U-Boot) | QEMU start to telemetryd ready | 2.94 | 2.73 | 3.09 |
| aarch64 virt, direct kernel boot (-kernel, no U-Boot) | QEMU start to login prompt | 3.07 | 2.87 | 3.22 |
| vexpress-a9 sensor target, direct kernel + initramfs | kernel timestamp of 'telemetryd: ready' | 4.12 | 3.96 | 4.30 |
| vexpress-a9 sensor target, direct kernel + initramfs | QEMU start to telemetryd ready | 4.39 | 4.24 | 4.59 |
| vexpress-a9 sensor target, direct kernel + initramfs | QEMU start to login prompt | 4.46 | 4.28 | 4.66 |
