# SPDX-License-Identifier: MIT
"""Helpers for the aarch64 virt tests: images, disk variants, signed bundles."""
from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from elpqemu import REPO, RESULTS, Console

IMAGES = Path(os.environ.get("ELP_IMAGES", Path.home() / "br-out/aarch64/images"))
if not (IMAGES / "u-boot.bin").exists():
    IMAGES = Path.home() / "elp-images/aarch64"
HOST_BIN = Path(os.environ.get("ELP_HOST_BIN", Path.home() / "br-out/aarch64/host/bin"))
if not (HOST_BIN / "mkimage-signed").exists():
    HOST_BIN = IMAGES / "host-bin"  # saved copy next to the saved images
OUT = RESULTS / "aarch64"


def workdir() -> Path:
    d = Path(tempfile.mkdtemp(prefix="elp-a64-"))
    return d


def sh(*cmd, **kw) -> str:
    r = subprocess.run(cmd, check=True, capture_output=True, text=True, **kw)
    return r.stdout


def debugfs_write(ext4: Path, guest_path: str, content: bytes | Path, mode: str | None = None):
    """Replace one file inside an ext4 image (no mount, no root)."""
    if isinstance(content, (bytes, bytearray)):
        tmp = Path(tempfile.mkstemp()[1])
        tmp.write_bytes(content)
        src = tmp
    else:
        src = content
    subprocess.run(["debugfs", "-w", "-R", f"rm {guest_path}", str(ext4)], capture_output=True)
    sh("debugfs", "-w", "-R", f"write {src} {guest_path}", str(ext4))
    if mode:
        sh("debugfs", "-w", "-R", f"sif {guest_path} mode {mode}", str(ext4))


def debugfs_read(ext4: Path, guest_path: str) -> bytes:
    tmp = Path(tempfile.mkstemp()[1])
    sh("debugfs", "-R", f"dump {guest_path} {tmp}", str(ext4))
    return tmp.read_bytes()


def rootfs_copy(work: Path, name: str) -> Path:
    dst = work / name
    shutil.copy(IMAGES / "rootfs.ext4", dst)
    return dst


def set_version(ext4: Path, version: str):
    rel = debugfs_read(ext4, "/etc/elp-release").decode()
    lines = [l for l in rel.splitlines() if not l.startswith("ELP_VERSION=")]
    debugfs_write(ext4, "/etc/elp-release", ("ELP_VERSION=" + version + "\n" + "\n".join(lines) + "\n").encode())


def make_disk(work: Path, slot_a: Path, slot_b: Path | None = None, name: str = "disk.img") -> Path:
    disk = work / name
    env = dict(os.environ, PATH=f"{HOST_BIN}:{os.environ['PATH']}")
    args = [str(REPO / "scripts/mkdisk.sh"), str(slot_a), str(disk)]
    if slot_b:
        args.append(str(slot_b))
    sh(*args, env=env)
    return disk


def make_bundle(rootfs: Path, version: str, out: Path, key: Path | None = None, cert: Path | None = None) -> Path:
    args = [str(REPO / "scripts/mkbundle.sh"), str(rootfs), version, str(out)]
    if key:
        args += ["--key", str(key), "--cert", str(cert)]
    sh(*args)
    return out


def boot(disk: Path, log_name: str, mode: str = "uboot", timeout: float = 240.0) -> Console:
    return Console(f"{REPO}/scripts/run_qemu.sh --mode {mode} --disk {disk}", OUT / log_name, timeout=timeout)
