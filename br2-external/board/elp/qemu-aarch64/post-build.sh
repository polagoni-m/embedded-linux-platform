#!/bin/sh
# SPDX-License-Identifier: MIT
# Runs after the target tree is assembled, before the rootfs image is made:
#  1. compile the board DTB
#  2. build and sign the FIT (kernel + DTB) and put it in the rootfs (/boot)
#  3. write the public key into U-Boot's control DTB (required = "conf");
#     QEMU passes that DTB to U-Boot (-dtb), as TF-A/ROM would on hardware
#  4. install the OTA keyring, fw_env.config mount point and release info
set -eu
BOARD_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$BOARD_DIR/../../../.." && pwd)
KEYDIR="$REPO/keys/dev"
# Dev keys are not in git: generate them locally on first build.
if [ ! -f "$KEYDIR/elp-dev.key" ] || [ ! -f "$KEYDIR/elp-dev.crt" ] || [ ! -f "$KEYDIR/ota/ca.cert.pem" ]; then
	"$REPO/scripts/gen_dev_keys.sh"
fi
# host-uboot-tools 2025.10 as packaged by Buildroot 2026.02 builds mkimage
# without CONFIG_TOOLS_FIT_SIGNATURE (it only defines CONFIG_FIT_SIGNATURE), so
# its mkimage silently writes an unsigned FIT. The mkimage built inside the
# U-Boot tree has the same FIT/RSA config as the U-Boot that verifies the
# image, so use that one and keep a copy for the tests (mkimage-signed).
MKIMAGE=$(ls -d "$BUILD_DIR"/uboot-*/tools/mkimage | head -n 1)
cp "$MKIMAGE" "$HOST_DIR/bin/mkimage-signed"

"$HOST_DIR/bin/dtc" -q -I dts -O dtb -o "$BINARIES_DIR/elp-virt.dtb" "$BOARD_DIR/elp-virt.dts"

# FIT, signed. -K adds the public key to a copy of the DTB used as U-Boot's
# control DTB; -r marks the key as required for configuration verification.
cp "$BINARIES_DIR/elp-virt.dtb" "$BINARIES_DIR/u-boot-control.dtb"
cp "$BOARD_DIR/fit-image.its" "$BINARIES_DIR/fit-image.its"
(cd "$BINARIES_DIR" && "$MKIMAGE" -f fit-image.its -k "$KEYDIR" -K u-boot-control.dtb -r fitImage | grep -q "Signature written")
"$HOST_DIR/bin/fdtget" -t s "$BINARIES_DIR/u-boot-control.dtb" /signature/key-elp-dev required | grep -qx conf

mkdir -p "$TARGET_DIR/boot" "$TARGET_DIR/uboot" "$TARGET_DIR/etc/elp-ota"
cp "$BINARIES_DIR/fitImage" "$TARGET_DIR/boot/fitImage"
cp "$KEYDIR/ota/ca.cert.pem" "$TARGET_DIR/etc/elp-ota/keyring.pem"

grep -q '^/dev/vda1' "$TARGET_DIR/etc/fstab" || \
	echo "/dev/vda1	/uboot	vfat	defaults,noatime	0	0" >> "$TARGET_DIR/etc/fstab"

GIT_REV=$(git -C "$REPO" describe --always --dirty 2>/dev/null || echo unknown)
cat > "$TARGET_DIR/etc/elp-release" <<EOT
ELP_VERSION=1.0
ELP_GIT=$GIT_REV
ELP_BUILD_DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOT
