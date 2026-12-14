# SPDX-License-Identifier: MIT
"""Known gap: the U-Boot environment on the FAT partition is not locked down.

The test writes a uboot.env whose bootcmd loads the raw (unsigned) Image and
DTB from the FAT partition and starts them with booti. A locked-down U-Boot
(CONFIG_ENV_WRITEABLE_LIST, booti/bootz/bootefi disabled) must ignore that
bootcmd and boot the signed FIT from slot A instead.

With the current images the unsigned kernel boots, so the test is marked
xfail(strict=True): once the U-Boot fix in docs/verified-boot.md is built,
it passes and the marker must be removed.

Console log: results/aarch64/vboot_env_bypass.log
"""
from __future__ import annotations

import shutil
import struct
import subprocess
import zlib

import pexpect
import pytest

from aarch64_common import IMAGES, OUT, REPO, workdir

ENV_SIZE = 0x40000  # CONFIG_ENV_SIZE of qemu_arm64, see /etc/fw_env.config
EVIL_BOOTCMD = (
    "echo elp-test: bootcmd from uboot.env; "
    "fatload virtio 0:1 0x40400000 Image; fatload virtio 0:1 0x48000000 elp-virt.dtb; "
    "setenv bootargs console=ttyAMA0 root=/dev/vda2 rootwait elp_unsigned_boot=1; "
    "booti 0x40400000 - 0x48000000"
)


def uboot_env(entries: list[str]) -> bytes:
    data = b"\0".join(e.encode() for e in entries) + b"\0\0"
    data = data.ljust(ENV_SIZE - 4, b"\0")
    return struct.pack("<I", zlib.crc32(data)) + data


@pytest.mark.xfail(strict=True, reason="U-Boot env and boot commands not locked down yet (docs/verified-boot.md)")
def test_env_cannot_boot_unsigned_kernel():
    work = workdir()
    disk = work / "disk.img"
    shutil.copy(IMAGES / "disk.img", disk)
    env = work / "uboot.env"
    env.write_bytes(uboot_env(["stdin=serial", "stdout=serial", "stderr=serial", "bootcmd=" + EVIL_BOOTCMD]))
    for f in (env, IMAGES / "Image", IMAGES / "elp-virt.dtb"):
        subprocess.run(["mcopy", "-o", "-i", f"{disk}@@1M", str(f), "::"], check=True)
    OUT.mkdir(parents=True, exist_ok=True)
    with open(OUT / "vboot_env_bypass.log", "w") as log:
        con = pexpect.spawn(f"{REPO}/scripts/run_qemu.sh --mode uboot --disk {disk}",
                            encoding="utf-8", timeout=180, logfile=log)
        try:
            i = con.expect([r"Kernel command line: .*elp_unsigned_boot=1", r"sha256,rsa2048:elp-dev\+ OK"])
        finally:
            con.terminate(force=True)
            shutil.rmtree(work, ignore_errors=True)
    assert i == 1, "U-Boot booted an unsigned kernel from a bootcmd stored in uboot.env"
