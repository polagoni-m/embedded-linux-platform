#!/bin/sh
# SPDX-License-Identifier: MIT
# Assemble the A/B disk image and the signed OTA bundle for this build.
set -eu
BOARD_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$BOARD_DIR/../../../.." && pwd)
export PATH="$HOST_DIR/bin:$HOST_DIR/sbin:$PATH"
"$REPO/scripts/mkdisk.sh" "$BINARIES_DIR/rootfs.ext4" "$BINARIES_DIR/disk.img"
"$REPO/scripts/mkbundle.sh" "$BINARIES_DIR/rootfs.ext4" "1.0" "$BINARIES_DIR/update-1.0.tar"
