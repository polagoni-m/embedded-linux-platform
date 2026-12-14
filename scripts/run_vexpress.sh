#!/bin/bash
# SPDX-License-Identifier: MIT
# Boot the vexpress-a9 sensor target: kernel + overlay DTB + initramfs, with
# QEMU's tmp105 model on the motherboard I2C bus at 0x48.
#
#   scripts/run_vexpress.sh [--qmp SOCKET] [-- extra qemu args]
# Images default to $ELP_VEXPRESS_IMAGES or ~/br-out/vexpress/images.
set -euo pipefail
IMAGES=${ELP_VEXPRESS_IMAGES:-$HOME/br-out/vexpress/images}
[ -d "$IMAGES" ] || IMAGES=$HOME/elp-images/vexpress  # saved copy (see docs/reproduce.md)
QMP=""
while [ $# -gt 0 ]; do
	case "$1" in
	--qmp) QMP=$2; shift 2 ;;
	--) shift; break ;;
	*) echo "unknown option $1" >&2; exit 2 ;;
	esac
done
for f in zImage elp-vexpress.dtb rootfs.cpio.gz; do
	[ -f "$IMAGES/$f" ] || { echo "missing $IMAGES/$f (build elp_qemu_vexpress_defconfig first)" >&2; exit 1; }
done
args=(
	-M vexpress-a9 -m 256 -smp 1
	-kernel "$IMAGES/zImage"
	-dtb "$IMAGES/elp-vexpress.dtb"
	-initrd "$IMAGES/rootfs.cpio.gz"
	-append "console=ttyAMA0"
	-nographic -audio none
	-nic user
	-device tmp105,id=tmp0,address=0x48
)
[ -n "$QMP" ] && args+=(-qmp "unix:$QMP,server=on,wait=off")
exec qemu-system-arm "${args[@]}" "$@"
