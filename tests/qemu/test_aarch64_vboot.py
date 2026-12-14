# SPDX-License-Identifier: MIT
"""U-Boot verified boot on QEMU aarch64 virt.

U-Boot's control DTB carries /signature/key-elp-dev with required = "conf",
so every FIT configuration must carry a valid sha256,rsa2048 signature made
with that key, and every image hash in it must match.

Each negative case puts the bad FIT in slot A and a good one in slot B: the
bad slot must be rejected by U-Boot on every attempt (3), and the board must
then come up from slot B through the boot-count fallback.
"""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from aarch64_common import HOST_BIN, IMAGES, OUT, boot, debugfs_read, debugfs_write, make_disk, rootfs_copy, sh, workdir  # noqa: E402

pytestmark = pytest.mark.skipif(not (IMAGES / "u-boot.bin").exists(), reason="aarch64 images not built")

GOOD_SIG = r"Verifying Hash Integrity \.\.\. sha256,rsa2048:elp-dev\+ OK"
ATTEMPTS = 3


def boot_to_login(disk, log):
    con = boot(disk, log)
    return con


def expect_rejections_then_slot_b(con, reject_pattern: str):
    """Slot A must fail verification ATTEMPTS times, then slot B boots."""
    rejections = 0
    while True:
        i = con.expect([r"elp: booting slot ([AB])", r"Starting kernel"], timeout=180)
        if i == 1:
            raise AssertionError("a kernel was started from a slot that should have been rejected")
        slot = con.child.match.group(1)
        if slot == "B":
            break
        con.expect(reject_pattern, timeout=60)
        con.expect(r"elp: slot A did not boot", timeout=30)
        rejections += 1
    assert rejections == ATTEMPTS, f"slot A rejected {rejections} times, expected {ATTEMPTS}"
    con.expect(GOOD_SIG, timeout=60)
    con.expect(r"Starting kernel", timeout=60)
    con.login(timeout=180)
    assert "rauc.slot=B" in con.check("cat /proc/cmdline")
    return rejections


def test_valid_image_boots():
    w = workdir()
    disk = make_disk(w, IMAGES / "rootfs.ext4")
    con = boot(disk, "vboot_valid.log")
    try:
        con.expect(r"elp: booting slot A", timeout=120)
        con.expect(GOOD_SIG, timeout=60)
        con.expect(r"Trying 'kernel-1' kernel subimage", timeout=30)
        con.expect(r"Verifying Hash Integrity \.\.\. sha256\+ OK", timeout=30)
        con.expect(r"Starting kernel", timeout=60)
        con.expect(r"telemetryd: ready", timeout=120)
        con.expect(r"elp-health: slot A healthy, marked good", timeout=60)
        con.login()
        assert "rauc.slot=A" in con.check("cat /proc/cmdline")
        model = con.check("cat /proc/device-tree/model").strip("\x00")
        assert model == "embedded-linux-platform QEMU virt (Cortex-A53)"
        assert con.check("fw_printenv -n BOOT_A_LEFT") == "3"
        out = con.check("telemetry-probe --count 5 --timeout-ms 3000")
        assert "valid=5 invalid=0" in out
        assert "status=0x0400" in out  # NO_SENSOR heartbeat on this board
    finally:
        con.close()


def _tamper_kernel(fit: bytes, image: bytes) -> tuple[bytes, int]:
    off = fit.find(image[0x10000:0x10040])
    assert off > 0, "kernel payload not found in FIT"
    start = off - 0x10000
    pos = start + len(image) // 2
    b = bytearray(fit)
    b[pos] ^= 0x01
    return bytes(b), pos


def test_tampered_kernel_rejected():
    w = workdir()
    a = rootfs_copy(w, "rootfs_a.ext4")
    fit = debugfs_read(a, "/boot/fitImage")
    bad, pos = _tamper_kernel(fit, (IMAGES / "Image").read_bytes())
    debugfs_write(a, "/boot/fitImage", bad)
    (OUT / "vboot_tamper_offset.txt").write_text(
        f"flipped bit 0 of byte {pos} of the {len(fit)}-byte FIT (inside kernel-1 data)\n"
    )
    disk = make_disk(w, a, IMAGES / "rootfs.ext4")
    con = boot(disk, "vboot_tampered_kernel.log")
    try:
        n = expect_rejections_then_slot_b(
            con, r"Bad hash value for 'hash-1' hash node in 'kernel-1' image node[\s\S]*?Bad Data Hash"
        )
        assert n == ATTEMPTS
    finally:
        con.close()


def _sign_fit(w: Path, keydir: Path | None, signed: bool = True) -> bytes:
    its = (IMAGES / "fit-image.its").read_text()
    if not signed:
        its = re.sub(r"\s*signature-1 \{.*?\};", "", its, flags=re.S)
    build = w / "fit"
    build.mkdir()
    for f in ("Image", "elp-virt.dtb"):
        (build / f).symlink_to(IMAGES / f)
    (build / "fit.its").write_text(its)
    cmd = [str(HOST_BIN / "mkimage-signed"), "-f", "fit.its"]
    if keydir:
        cmd += ["-k", str(keydir)]
    cmd.append("fitImage")
    subprocess.run(cmd, cwd=build, check=True, capture_output=True)
    return (build / "fitImage").read_bytes()


def test_wrong_key_rejected():
    w = workdir()
    keys = w / "otherkeys"
    keys.mkdir()
    sh("openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(keys / "elp-dev.key"))
    sh("openssl", "req", "-batch", "-new", "-x509", "-key", str(keys / "elp-dev.key"), "-out", str(keys / "elp-dev.crt"),
       "-subj", "/CN=attacker key")
    a = rootfs_copy(w, "rootfs_a.ext4")
    debugfs_write(a, "/boot/fitImage", _sign_fit(w, keys))
    disk = make_disk(w, a, IMAGES / "rootfs.ext4")
    con = boot(disk, "vboot_wrong_key.log")
    try:
        expect_rejections_then_slot_b(con, r"sha256,rsa2048:elp-dev-\s+error![\s\S]*?Failed to verify required signature 'key-elp-dev'")
    finally:
        con.close()


def test_unsigned_fit_rejected():
    w = workdir()
    a = rootfs_copy(w, "rootfs_a.ext4")
    debugfs_write(a, "/boot/fitImage", _sign_fit(w, None, signed=False))
    disk = make_disk(w, a, IMAGES / "rootfs.ext4")
    con = boot(disk, "vboot_unsigned.log")
    try:
        expect_rejections_then_slot_b(con, r"(Verification failed|Failed to verify required signature|Bad Data Hash)")
    finally:
        con.close()
