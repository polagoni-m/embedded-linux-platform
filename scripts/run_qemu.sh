#!/bin/bash
# SPDX-License-Identifier: MIT
# Boot the aarch64 'virt' platform.
#
#   scripts/run_qemu.sh [--mode uboot|kernel] [--disk DISK.img] [--qmp SOCK] [-- extra qemu args]
#
#   uboot  (default) QEMU -> U-Boot (-bios) -> A/B slot pick -> signed FIT
#          verified with the key in the control DTB -> kernel -> rootfs slot
#   kernel QEMU loads Image + elp-virt.dtb directly, rootfs = slot A
#          (no U-Boot, no verification; used to measure the U-Boot share of boot time)
#
# Images: $ELP_IMAGES or ~/br-out/aarch64/images (falls back to ~/elp-images/aarch64).
# The disk is modified at run time (U-Boot env, slot writes): pass a copy.
set -euo pipefail
IMAGES=${ELP_IMAGES:-$HOME/br-out/aarch64/images}
[ -f "$IMAGES/u-boot.bin" ] || IMAGES=$HOME/elp-images/aarch64
MODE=uboot
DISK=$IMAGES/disk.img
QMP=""
while [ $# -gt 0 ]; do
	case "$1" in
	--mode) MODE=$2; shift 2 ;;
	--disk) DISK=$2; shift 2 ;;
	--qmp) QMP=$2; shift 2 ;;
	--) shift; break ;;
	*) echo "unknown option $1" >&2; exit 2 ;;
	esac
done
[ -f "$DISK" ] || { echo "missing disk image $DISK" >&2; exit 1; }
# Must match the memory/CPU layout the board DTB was generated for (elp-virt.dts).
# acpi=off: with firmware (-bios) and ACPI on, QEMU swaps the PL061 GPIO at
# 0x9030000 for an ACPI GED device, so the PL061 node in the board DTB would
# point at nothing and the kernel takes an external abort probing it.
args=(
	-M virt,acpi=off -cpu cortex-a53 -smp 2 -m 512
	-nographic
	-netdev user,id=n0 -device virtio-net-device,netdev=n0
	-drive "if=none,id=hd0,format=raw,file=$DISK" -device virtio-blk-device,drive=hd0
)
case "$MODE" in
uboot)
	# u-boot-control.dtb = board DTB + /signature/key-elp-dev (required = "conf").
	# QEMU hands it to U-Boot at the start of RAM (CONFIG_OF_BOARD).
	args+=(-bios "$IMAGES/u-boot.bin" -dtb "$IMAGES/u-boot-control.dtb")
	;;
kernel)
	args+=(-kernel "$IMAGES/Image" -dtb "$IMAGES/elp-virt.dtb"
		-append "console=ttyAMA0 root=/dev/vda2 rootwait panic=5")
	;;
*) echo "bad --mode $MODE" >&2; exit 2 ;;
esac
[ -n "$QMP" ] && args+=(-qmp "unix:$QMP,server=on,wait=off")
exec qemu-system-aarch64 "${args[@]}" "$@"
