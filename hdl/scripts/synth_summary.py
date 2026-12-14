#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Summarise nextpnr utilisation and Fmax reports into Markdown."""
import json
import re
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "results" / "synth"


def load(name):
    p = OUT / name
    return json.loads(p.read_text()) if p.exists() else None


def fmax(rep):
    vals = {k: v for k, v in rep.get("fmax", {}).items()}
    return vals


def util(rep, keys):
    u = rep.get("utilization", {})
    return {k: (u[k]["used"], u[k]["available"]) for k in keys if k in u}


print("# Synthesis and place-and-route (nextpnr static timing, not measured on silicon)\n")
ice = load("ice40_nextpnr_report.json")
if ice:
    print("## iCE40 UP5K (sg48), target 48 MHz\n")
    print("| Resource | Used | Available |\n|---|---|---|")
    for k, (a, b) in util(ice, ["ICESTORM_LC", "SB_DFF", "ICESTORM_RAM", "ICESTORM_DSP", "SB_IO", "SB_GB"]).items():
        print(f"| {k} | {a} | {b} |")
    for clk, v in fmax(ice).items():
        print(f"\nFmax `{clk}`: **{v['achieved']:.2f} MHz** (constraint {v['constraint']:.2f} MHz)")
    stat = (OUT / "ice40_stat.txt").read_text() if (OUT / "ice40_stat.txt").exists() else ""
    ffs = sum(int(n) for n in re.findall(r"SB_DFF\w*\s+(\d+)", stat))
    luts = re.search(r"SB_LUT4\s+(\d+)", stat)
    print(f"\nYosys cell counts: SB_LUT4 = {luts.group(1) if luts else '?'}, flip-flops (all SB_DFF* types) = {ffs}")
ecp = load("ecp5_nextpnr_report.json")
if ecp:
    print("\n## ECP5 LFE5U-25F (CABGA256), target 100 MHz\n")
    print("| Resource | Used | Available |\n|---|---|---|")
    for k, (a, b) in util(ecp, ["TRELLIS_COMB", "TRELLIS_FF", "DP16KD", "MULT18X18D", "TRELLIS_IO"]).items():
        print(f"| {k} | {a} | {b} |")
    for clk, v in fmax(ecp).items():
        print(f"\nFmax `{clk}`: **{v['achieved']:.2f} MHz** (constraint {v['constraint']:.2f} MHz)")
