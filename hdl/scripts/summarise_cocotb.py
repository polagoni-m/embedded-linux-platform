#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Summarise cocotb JUnit results and functional coverage into Markdown."""
import json
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

HDL = Path(__file__).resolve().parents[1]
OUT = HDL / "results"
sim = sys.argv[1] if len(sys.argv) > 1 else "verilator"
rows, total, failed = [], 0, 0
for tb in ("fir", "uart", "top"):
    p = OUT / f"cocotb_{tb}_results.xml"
    if not p.exists():
        rows.append(f"| {tb} | missing | | |")
        failed += 1
        continue
    cases = ET.parse(p).getroot().iter("testcase")
    n = f = 0
    names = []
    for c in cases:
        n += 1
        bad = c.find("failure") is not None or c.find("error") is not None
        f += bad
        names.append(c.get("name") + (" (FAIL)" if bad else ""))
    total += n
    failed += f
    rows.append(f"| {tb} | {n - f}/{n} | {', '.join(names)} |")
print(f"# cocotb results ({sim})\n")
print("| Bench | Passed | Tests |\n|---|---|---|")
print("\n".join(rows))
print(f"\n**Total: {total - failed}/{total} passed.**\n")
print("## Functional coverage (bins hit / bins, merged over tests)\n")
print("| Group | Hit | Bins | % |\n|---|---|---|---|")
merged = {}
for p in sorted((OUT / "coverage").glob("*.json")):
    name = p.name.split("__")[0]
    for g, r in json.loads(p.read_text()).items():
        key = f"{name}.{g}"
        cur = merged.setdefault(key, {"bins": r["bins"], "missed": set(r["missed"]) if r["hit"] < r["bins"] else set(), "seen": 0})
        cur["missed"] &= set(r["missed"])
        cur["seen"] += 1
for key, r in sorted(merged.items()):
    hit = r["bins"] - len(r["missed"])
    print(f"| {key} | {hit} | {r['bins']} | {100.0 * hit / r['bins']:.1f} |")
(OUT / "cocotb_summary.json").write_text(json.dumps({"sim": sim, "total": total, "failed": failed}) + "\n")
sys.exit(1 if failed else 0)
