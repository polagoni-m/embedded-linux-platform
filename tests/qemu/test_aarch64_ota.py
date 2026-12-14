# SPDX-License-Identifier: MIT
"""A/B OTA on QEMU aarch64 virt with elp-ota + the U-Boot boot-count script.

Bundles are served from the host over HTTP (guest 10.0.2.2 = host loopback).
"""
from __future__ import annotations

import functools
import http.server
import re
import sys
import threading
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from aarch64_common import IMAGES, OUT, boot, debugfs_write, make_bundle, make_disk, rootfs_copy, set_version, sh, workdir  # noqa: E402

pytestmark = pytest.mark.skipif(not (IMAGES / "u-boot.bin").exists(), reason="aarch64 images not built")


class Server:
    def __init__(self, root: Path):
        handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(root))
        handler.log_message = lambda *a, **k: None
        self.httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.port = self.httpd.server_address[1]
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def url(self, name: str) -> str:
        return f"http://10.0.2.2:{self.port}/{name}"

    def close(self):
        self.httpd.shutdown()


def boot_slot(con, slot: str, healthy: bool = True):
    con.expect(rf"elp: booting slot {slot}", timeout=180)
    con.expect(r"Starting kernel", timeout=60)
    if healthy:
        con.expect(rf"elp-health: slot {slot} healthy, marked good", timeout=180)
        con.login()


def test_good_update_switches_slot():
    w = workdir()
    v2 = rootfs_copy(w, "rootfs_v2.ext4")
    set_version(v2, "2.0")
    make_bundle(v2, "2.0", w / "update-2.0.tar")
    disk = make_disk(w, IMAGES / "rootfs.ext4")
    srv = Server(w)
    con = boot(disk, "ota_good_update.log")
    try:
        boot_slot(con, "A")
        assert "version=1.0" in con.check("elp-ota status")
        out = con.check(f"elp-ota install {srv.url('update-2.0.tar')}", timeout=300)
        assert "signature OK" in out and "installed version 2.0 to slot B" in out
        assert con.check("fw_printenv -n BOOT_ORDER") == "B A"
        assert con.check("fw_printenv -n BOOT_B_LEFT") == "3"
        con.child.sendline("reboot")
        boot_slot(con, "B")
        st = con.check("elp-ota status")
        assert "booted=B" in st and "version=2.0" in st
        assert con.check("fw_printenv -n BOOT_B_LEFT") == "3"  # health check marked it good
        # the new slot stays selected across another reboot
        con.child.sendline("reboot")
        boot_slot(con, "B")
        assert "version=2.0" in con.check("elp-ota status")
    finally:
        con.close()
        srv.close()


def test_bad_update_rolls_back_after_three_attempts():
    """The update installs fine, but its telemetryd is broken, so the health
    check fails and reboots without marking the slot good. After
    BOOT_B_LEFT attempts U-Boot falls back to slot A."""
    w = workdir()
    bad = rootfs_copy(w, "rootfs_bad.ext4")
    set_version(bad, "3.0-bad")
    debugfs_write(bad, "/usr/bin/telemetryd", b"#!/bin/sh\necho 'telemetryd: simulated defect' >&2\nexit 1\n", mode="0100755")
    make_bundle(bad, "3.0-bad", w / "update-bad.tar")
    disk = make_disk(w, IMAGES / "rootfs.ext4")
    srv = Server(w)
    con = boot(disk, "ota_bad_update_rollback.log", timeout=300)
    try:
        boot_slot(con, "A")
        out = con.check(f"elp-ota install {srv.url('update-bad.tar')}", timeout=300)
        assert "installed version 3.0-bad to slot B" in out
        con.child.sendline("reboot")
        attempts = 0
        while True:
            con.expect(r"elp: booting slot ([AB]) \(BOOT_ORDER=B A A_LEFT=(\d) B_LEFT=(\d)\)", timeout=240)
            slot = con.child.match.group(1)
            if slot == "A":
                break
            attempts += 1
            con.expect(r"elp-health: slot B UNHEALTHY, rebooting", timeout=240)
        assert attempts == 3, f"slot B was tried {attempts} times"
        con.expect(r"elp-health: slot A healthy, marked good", timeout=240)
        con.login()
        st = con.check("elp-ota status")
        assert "booted=A" in st and "version=1.0" in st, st
        assert con.check("fw_printenv -n BOOT_B_LEFT") == "0"
        (OUT / "ota_rollback_summary.txt").write_text(
            f"bad bundle 3.0-bad installed to slot B; slot B boot attempts before rollback: {attempts}; "
            f"final: {' '.join(st.split())}\n"
        )
    finally:
        con.close()
        srv.close()


def test_tampered_and_foreign_bundles_refused():
    w = workdir()
    v2 = rootfs_copy(w, "rootfs_v2.ext4")
    set_version(v2, "2.0")
    good = make_bundle(v2, "2.0", w / "good.tar")
    # 1. payload modified after signing
    t = w / "tamper"
    t.mkdir()
    sh("tar", "-xf", str(good), "-C", str(t))
    gz = bytearray((t / "rootfs.ext4.gz").read_bytes())
    gz[len(gz) // 2] ^= 0xFF
    (t / "rootfs.ext4.gz").write_bytes(bytes(gz))
    sh("tar", "-C", str(t), "-cf", str(w / "tampered.tar"), "manifest", "manifest.cms", "rootfs.ext4.gz")
    # 2. signed by a certificate that does not chain to the keyring
    k = w / "k"
    k.mkdir()
    sh("openssl", "req", "-batch", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", str(k / "key.pem"),
       "-out", str(k / "cert.pem"), "-subj", "/CN=foreign signer", "-days", "2")
    make_bundle(v2, "2.0", w / "foreign.tar", key=k / "key.pem", cert=k / "cert.pem")
    disk = make_disk(w, IMAGES / "rootfs.ext4")
    srv = Server(w)
    con = boot(disk, "ota_refused_bundles.log")
    try:
        boot_slot(con, "A")
        before = con.check("dd if=/dev/vda3 bs=1M count=8 2>/dev/null | md5sum")
        rc, out = con.run(f"elp-ota install {srv.url('tampered.tar')}", timeout=300)
        assert rc != 0 and "payload sha256 mismatch, nothing written" in out, out
        rc, out = con.run(f"elp-ota install {srv.url('foreign.tar')}", timeout=300)
        assert rc != 0 and "signature verification FAILED" in out, out
        assert con.check("dd if=/dev/vda3 bs=1M count=8 2>/dev/null | md5sum") == before
        assert con.check("fw_printenv -n BOOT_ORDER") == "A B"
        assert re.search(r"booted=A", con.check("elp-ota status"))
    finally:
        con.close()
        srv.close()
