# SPDX-License-Identifier: MIT
"""Host tests for the elp-ota command line (no QEMU).

fw_printenv/fw_setenv are replaced by shims that keep the U-Boot variables in
a plain file, and the kernel command line is read from a temporary file, so
the slot bookkeeping of mark-good and mark-bad can be checked on the host.

    python -m pytest -v tests/host/test_elp_ota_cli.py
"""
from __future__ import annotations

import os
import subprocess
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
ELP_OTA = REPO / "br2-external/board/elp/qemu-aarch64/rootfs-overlay/usr/sbin/elp-ota"

FW_SETENV = """#!/bin/sh
f=$ELP_TEST_ENV
grep -v "^$1=" "$f" > "$f.tmp"; mv "$f.tmp" "$f"
[ $# -ge 2 ] && { k=$1; shift; echo "$k=$*" >> "$f"; }
exit 0
"""
FW_PRINTENV = """#!/bin/sh
[ "$1" = -n ] && shift
sed -n "s/^$1=//p" "$ELP_TEST_ENV" | grep . || exit 1
"""


@pytest.fixture()
def target(tmp_path: Path):
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    for name, body in (("fw_setenv", FW_SETENV), ("fw_printenv", FW_PRINTENV)):
        f = bin_dir / name
        f.write_text(body)
        f.chmod(0o755)
    env_file = tmp_path / "uboot.env"
    env_file.write_text("BOOT_ORDER=A B\nBOOT_A_LEFT=2\nBOOT_B_LEFT=3\n")
    cmdline = tmp_path / "cmdline"

    def run(*args: str, slot: str | None) -> subprocess.CompletedProcess:
        cmdline.write_text("console=ttyAMA0 root=/dev/vda2" + (f" rauc.slot={slot}" if slot else "") + "\n")
        env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}",
                   ELP_TEST_ENV=str(env_file), ELP_OTA_CMDLINE=str(cmdline))
        return subprocess.run(["sh", str(ELP_OTA), *args], env=env, capture_output=True, text=True)

    def var(name: str) -> str | None:
        for line in env_file.read_text().splitlines():
            if line.startswith(name + "="):
                return line.split("=", 1)[1]
        return None

    return run, var


def test_mark_good_resets_booted_slot(target):
    run, var = target
    r = run("mark-good", slot="A")
    assert r.returncode == 0, r.stderr
    assert var("BOOT_A_LEFT") == "3" and var("BOOT_B_LEFT") == "3"


def test_mark_bad_other_zeroes_the_other_slot(target):
    run, var = target
    r = run("mark-bad", "other", slot="B")
    assert r.returncode == 0, r.stderr
    assert var("BOOT_A_LEFT") == "0" and var("BOOT_B_LEFT") == "3"


@pytest.mark.parametrize("cmd", [("mark-good",), ("mark-bad", "other")])
def test_without_booted_slot_nothing_changes(target, cmd):
    """Booted outside the A/B loader (no rauc.slot=): refuse, keep both counters."""
    run, var = target
    r = run(*cmd, slot=None)
    assert r.returncode != 0
    assert "no booted slot" in r.stderr
    assert var("BOOT_A_LEFT") == "2" and var("BOOT_B_LEFT") == "3"
