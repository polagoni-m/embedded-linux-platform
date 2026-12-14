#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Measure boot time of the QEMU targets over several runs.

For each run the host clock starts when QEMU is spawned and the script
records when these console lines appear:
  uboot mode : 'Starting kernel' (U-Boot + FIT verification done),
               'telemetryd: ready', 'login:'
  kernel mode: 'telemetryd: ready', 'login:'
  vexpress   : 'telemetryd: ready', 'login:'
It also records the kernel's own timestamp of the 'telemetryd: ready' line
(seconds since the kernel started), which does not include QEMU start-up or
U-Boot.

  scripts/measure_boot.py [--runs 10] [--targets uboot,kernel,vexpress]
Writes results/boot/boot_times.csv and results/boot/summary.md.
"""
from __future__ import annotations

import argparse
import csv
import os
import re
import shutil
import statistics
import sys
import tempfile
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "tests/qemu"))
from elpqemu import Console  # noqa: E402

OUT = REPO / "results/boot"


def a64_images() -> Path:
    p = Path(os.environ.get("ELP_IMAGES", Path.home() / "br-out/aarch64/images"))
    return p if (p / "u-boot.bin").exists() else Path.home() / "elp-images/aarch64"


def one_run(target: str, run: int) -> dict:
    tmp = Path(tempfile.mkdtemp(prefix="elpboot"))
    if target == "vexpress":
        cmd = f"{REPO}/scripts/run_vexpress.sh"
    else:
        disk = tmp / "disk.img"
        shutil.copy(a64_images() / "disk.img", disk)
        cmd = f"{REPO}/scripts/run_qemu.sh --mode {target} --disk {disk}"
    # keep the console log of the first run of each target as evidence
    log = OUT / "logs" / f"{target}_run00.log" if run == 0 else tmp / "console.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    con = Console(cmd, log, timeout=300)
    row = {"target": target, "run": run}
    try:
        if target == "uboot":
            con.expect(r"Starting kernel")
            row["uboot_handoff_s"] = round(con.elapsed(), 3)
        con.expect(r"\[\s*(\d+\.\d+)\] telemetryd: ready")
        row["daemon_ready_s"] = round(con.elapsed(), 3)
        row["daemon_ready_kernel_ts_s"] = float(con.child.match.group(1))
        con.expect(r"login: ")
        row["login_prompt_s"] = round(con.elapsed(), 3)
    finally:
        con.close()
        shutil.rmtree(tmp, ignore_errors=True)
    return row


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=10)
    ap.add_argument("--targets", default="uboot,kernel,vexpress")
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    rows = []
    load_before = os.getloadavg()
    for target in args.targets.split(","):
        for r in range(args.runs):
            row = one_run(target, r)
            print(row, flush=True)
            rows.append(row)
    load_after = os.getloadavg()
    fields = ["target", "run", "uboot_handoff_s", "daemon_ready_kernel_ts_s", "daemon_ready_s", "login_prompt_s"]
    with open(OUT / "boot_times.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for row in rows:
            w.writerow(row)

    names = {
        "uboot": "aarch64 virt, U-Boot + signed FIT (full chain)",
        "kernel": "aarch64 virt, direct kernel boot (-kernel, no U-Boot)",
        "vexpress": "vexpress-a9 sensor target, direct kernel + initramfs",
    }
    lines = [
        "# Boot time in QEMU (TCG, no KVM)",
        "",
        f"{args.runs} runs per target, wall clock measured on the host from QEMU spawn. "
        f"Host: WSL2, {os.cpu_count()} logical CPUs, shared with other workloads "
        f"(1-min load average {load_before[0]:.2f} at start, {load_after[0]:.2f} at end). "
        "Emulated CPUs are much slower than real Cortex-A53/A9 silicon, so these numbers "
        "describe this emulation setup, not a board.",
        "",
        "| Target | Metric | median (s) | min (s) | max (s) |",
        "|---|---|---|---|---|",
    ]
    for t in args.targets.split(","):
        sub = [r for r in rows if r["target"] == t]
        for key, label in (
            ("uboot_handoff_s", "QEMU start to 'Starting kernel' (U-Boot, FIT verify)"),
            ("daemon_ready_kernel_ts_s", "kernel timestamp of 'telemetryd: ready'"),
            ("daemon_ready_s", "QEMU start to telemetryd ready"),
            ("login_prompt_s", "QEMU start to login prompt"),
        ):
            vals = [r[key] for r in sub if key in r]
            if not vals:
                continue
            lines.append(
                f"| {names.get(t, t)} | {label} | {statistics.median(vals):.2f} | {min(vals):.2f} | {max(vals):.2f} |"
            )
    lines.append("")
    (OUT / "summary.md").write_text("\n".join(lines))
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
