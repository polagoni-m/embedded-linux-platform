#!/bin/bash
# SPDX-License-Identifier: MIT
# Create a signed elp-ota bundle for the rootfs slot.
#   mkbundle.sh ROOTFS.ext4 VERSION OUT.tar [--key K --cert C]
# The manifest (compatible, version, payload sha256/size) is signed as a
# detached CMS (DER) by the dev signer certificate in keys/dev/ota/.
set -euo pipefail
ROOTFS=$1; VERSION=$2; OUT=$3; shift 3
REPO=$(cd "$(dirname "$0")/.." && pwd)
KEY=$REPO/keys/dev/ota/dev.key.pem
CERT=$REPO/keys/dev/ota/dev.cert.pem
while [ $# -gt 0 ]; do
	case "$1" in
	--key) KEY=$2; shift 2 ;;
	--cert) CERT=$2; shift 2 ;;
	*) echo "unknown option $1" >&2; exit 2 ;;
	esac
done
if [ ! -f "$KEY" ] && [ "$KEY" = "$REPO/keys/dev/ota/dev.key.pem" ]; then
	"$REPO/scripts/gen_dev_keys.sh" >/dev/null
fi
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
gzip -1 -n -c "$ROOTFS" > "$WORK/rootfs.ext4.gz"
cat > "$WORK/manifest" <<EOT
compatible=elp-qemu-aarch64
version=$VERSION
image=rootfs.ext4.gz
sha256=$(sha256sum "$WORK/rootfs.ext4.gz" | cut -d' ' -f1)
size=$(stat -c %s "$WORK/rootfs.ext4.gz")
EOT
# detached signature (content supplied separately at verify time)
openssl cms -sign -binary -noattr -outform DER -in "$WORK/manifest" -signer "$CERT" -inkey "$KEY" \
	-md sha256 -out "$WORK/manifest.cms"
tar -C "$WORK" -cf "$OUT" manifest manifest.cms rootfs.ext4.gz
echo "mkbundle: $OUT (version $VERSION, $(stat -c %s "$OUT") bytes)"
