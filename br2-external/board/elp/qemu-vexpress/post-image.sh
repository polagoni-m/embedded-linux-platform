#!/bin/sh
# Build the board DTB: upstream vexpress-v2p-ca9.dtb + the tmp105 overlay.
set -eu
BOARD_DIR=$(dirname "$0")
"$HOST_DIR/bin/dtc" -@ -q -I dts -O dtb -o "$BINARIES_DIR/elp-tmp105.dtbo" "$BOARD_DIR/elp-tmp105-overlay.dts"
"$HOST_DIR/bin/fdtoverlay" -i "$BINARIES_DIR/vexpress-v2p-ca9.dtb" -o "$BINARIES_DIR/elp-vexpress.dtb" \
	"$BINARIES_DIR/elp-tmp105.dtbo"
echo "post-image: wrote $BINARIES_DIR/elp-vexpress.dtb"
