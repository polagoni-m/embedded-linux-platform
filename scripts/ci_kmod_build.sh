#!/bin/bash
# SPDX-License-Identifier: MIT
# Build the out-of-tree TMP105 IIO module against a plain kernel.org tree of
# the same version the Buildroot images use, configured from the arch
# defconfig plus this repo's kernel fragments. Used by CI, where a full
# Buildroot build is too slow; locally the module is also built by Buildroot.
#
#   scripts/ci_kmod_build.sh [ARCH] [TARBALL]
#     ARCH     arm64 (default) or arm
#     TARBALL  linux-6.18.7.tar.xz; downloaded from kernel.org if not given
# Needs: gcc-aarch64-linux-gnu or gcc-arm-linux-gnueabihf, flex, bison, bc,
# libssl-dev, libelf-dev.
set -euo pipefail
ARCH=${1:-arm64}
KVER=6.18.7
TARBALL=${2:-}
REPO=$(cd "$(dirname "$0")/.." && pwd)
WORK=${WORK:-$(mktemp -d)}
case "$ARCH" in
arm64) CROSS=aarch64-linux-gnu-; FRAG=qemu-aarch64; DEFCONFIG=defconfig ;;
arm)   CROSS=arm-linux-gnueabihf-; FRAG=qemu-vexpress; DEFCONFIG=vexpress_defconfig ;;
*) echo "unsupported ARCH $ARCH" >&2; exit 2 ;;
esac
CROSS=${CROSS_COMPILE:-$CROSS}

if [ -z "$TARBALL" ]; then
	TARBALL=$WORK/linux-$KVER.tar.xz
	curl -fsSL -o "$TARBALL" "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-$KVER.tar.xz"
fi
# modules_prepare needs every Kconfig file, scripts/, include/ and the target
# arch; driver/filesystem/network C sources are not needed, so skip them to
# keep the extracted tree small.
tar -C "$WORK" -xf "$TARBALL" \
	--exclude="linux-$KVER/Documentation/*/*" \
	--exclude="linux-$KVER/drivers/*.c" \
	--exclude="linux-$KVER/sound/*.c" \
	--exclude="linux-$KVER/fs/*/*.c" \
	--exclude="linux-$KVER/net/*/*.c" \
	--exclude="linux-$KVER/tools/testing" \
	--exclude="linux-$KVER/tools/perf"
K=$WORK/linux-$KVER

make -C "$K" ARCH="$ARCH" CROSS_COMPILE="$CROSS" -s "$DEFCONFIG"
"$K/scripts/kconfig/merge_config.sh" -m -O "$K" "$K/.config" \
	"$REPO/br2-external/board/elp/common/linux.fragment" \
	"$REPO/br2-external/board/elp/$FRAG/linux.fragment" > /dev/null
make -C "$K" ARCH="$ARCH" CROSS_COMPILE="$CROSS" -s olddefconfig
for opt in CONFIG_MODULES CONFIG_I2C CONFIG_IIO; do
	grep -qx "$opt=y" "$K/.config" || { echo "$opt not enabled after merge" >&2; exit 1; }
done
make -C "$K" ARCH="$ARCH" CROSS_COMPILE="$CROSS" -s -j"$(nproc)" modules_prepare

B=$WORK/module
rm -rf "$B"; cp -r "$REPO/drivers/elp-tmp105" "$B"
# W=1: extra warnings; fail on any compiler warning from the driver itself.
# modules_prepare does not produce Module.symvers (that needs a full kernel
# build), so modpost cannot resolve kernel exports here: KBUILD_MODPOST_WARN=1
# turns those into warnings. Symbol resolution against the real kernel is
# covered by the Buildroot build, where the module is loaded and tested.
make -C "$K" M="$B" ARCH="$ARCH" CROSS_COMPILE="$CROSS" W=1 KBUILD_MODPOST_WARN=1 modules 2>&1 | tee "$WORK/build.log"
if grep "warning:" "$WORK/build.log" | grep -vq "compiler differs"; then
	echo "driver build produced warnings" >&2; exit 1
fi
test -f "$B/elp_tmp105.ko"
"$K/scripts/checkpatch.pl" --no-tree --strict --terse -f "$B/elp_tmp105.c"
modinfo "$B/elp_tmp105.ko" | grep -E "^(license|vermagic|alias)"
echo "kmod-build OK: $ARCH, Linux $KVER"
