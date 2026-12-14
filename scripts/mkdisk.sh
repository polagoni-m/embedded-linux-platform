#!/bin/bash
# SPDX-License-Identifier: MIT
# Build the virtio disk: MBR, p1 = FAT (U-Boot env), p2 = rootfs slot A,
# p3 = rootfs slot B. Both slots start with the same image.
#   mkdisk.sh ROOTFS_A.ext4 OUT.img [ROOTFS_B.ext4]
set -euo pipefail
A=$1; OUT=$2; B=${3:-$1}
MiB=$((1024 * 1024))
BOOT_MB=16; SLOT_MB=128
P1=1; P2=$((P1 + BOOT_MB)); P3=$((P2 + SLOT_MB)); END=$((P3 + SLOT_MB))
for f in "$A" "$B"; do
	[ "$(stat -c %s "$f")" -le $((SLOT_MB * MiB)) ] || { echo "$f larger than slot" >&2; exit 1; }
done
rm -f "$OUT"
truncate -s $((END * MiB)) "$OUT"
sfdisk -q "$OUT" <<EOT
label: dos
start=$((P1 * 2048)), size=$((BOOT_MB * 2048)), type=c
start=$((P2 * 2048)), size=$((SLOT_MB * 2048)), type=83
start=$((P3 * 2048)), size=$((SLOT_MB * 2048)), type=83
EOT
TMP=$(mktemp)
truncate -s $((BOOT_MB * MiB)) "$TMP"
mkfs.vfat -n UBOOT "$TMP" >/dev/null
dd if="$TMP" of="$OUT" bs=1M seek=$P1 conv=notrunc status=none
rm -f "$TMP"
dd if="$A" of="$OUT" bs=1M seek=$P2 conv=notrunc status=none
dd if="$B" of="$OUT" bs=1M seek=$P3 conv=notrunc status=none
echo "mkdisk: $OUT (boot ${BOOT_MB}M, slot A/B ${SLOT_MB}M each)"
