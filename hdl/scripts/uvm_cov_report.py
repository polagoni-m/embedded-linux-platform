#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Markdown report of merged covergroup coverage from verilator_coverage .dat files.

usage: uvm_cov_report.py ALL.dat [RANDOM_ONLY.dat]

Coverage of a coverpoint or cross = bins hit / bins defined (ignore and
illegal bins excluded); covergroup coverage = mean over its coverpoints and
crosses (IEEE 1800 default weights of 1). With a second file, a column shows
the coverage the random tests reached on their own.
"""
import re
import sys
from collections import OrderedDict


def load(path):
    bins = OrderedDict()   # (group, item, bin) -> count
    for line in open(path, encoding="latin-1"):
        if not line.startswith("C '"):
            continue
        m = re.match(r"C '(.*)' (\d+)\s*$", line)
        if not m:
            continue
        fields = dict(kv.split("\x02", 1) for kv in m.group(1).split("\x01") if "\x02" in kv)
        if fields.get("t") != "covergroup":
            continue
        h = fields["h"]
        if "[ignore]" in h or "[illegal]" in h:
            continue
        full, rest = h.split(".", 1)
        item, b = rest.split(".", 1)
        group = full.split("::")[-1]
        bins[(group, item, b)] = bins.get((group, item, b), 0) + int(m.group(2))
    return bins


def summarise(bins):
    items = OrderedDict()
    for (g, it, b), n in bins.items():
        items.setdefault((g, it), []).append((b, n))
    return items


def pct(hit, tot):
    return 100.0 * hit / tot if tot else 0.0


def main():
    allb = load(sys.argv[1])
    rnd = load(sys.argv[2]) if len(sys.argv) > 2 else None
    items = summarise(allb)
    groups = OrderedDict()
    for (g, it), bl in items.items():
        groups.setdefault(g, []).append((it, bl))

    out = ["# Functional coverage (merged over all regression runs)", ""]
    out.append("Source: `coverage_merged.dat` (verilator_coverage merge of every run's covergroup bins).")
    if rnd is not None:
        out.append("'Random only' merges just the `*_rand_test` runs: it shows which bins need the directed tests.")
    out.append("")
    out.append("| Covergroup | Item | Bins | Hit | Coverage | Random only |")
    out.append("|---|---|---|---|---|---|")
    totals = []
    for g, its in groups.items():
        cov_all, cov_rnd = [], []
        for it, bl in its:
            hit = sum(1 for _, n in bl if n > 0)
            p = pct(hit, len(bl))
            cov_all.append(p)
            if rnd is not None:
                rh = sum(1 for b, _ in bl if rnd.get((g, it, b), 0) > 0)
                rp = pct(rh, len(bl))
                cov_rnd.append(rp)
                rs = f"{rp:.1f}%"
            else:
                rs = "-"
            out.append(f"| {g} | {it} | {len(bl)} | {hit} | {p:.1f}% | {rs} |")
        ga = sum(cov_all) / len(cov_all)
        gr = (sum(cov_rnd) / len(cov_rnd)) if cov_rnd else None
        totals.append((g, ga, gr))
        out.append(f"| **{g}** | **all items** | | | **{ga:.1f}%** | {'**%.1f%%**' % gr if gr is not None else '-'} |")
    out.append("")
    out.append("## Summary")
    out.append("")
    for g, ga, gr in totals:
        extra = f" (random tests alone: {gr:.1f}%)" if gr is not None else ""
        out.append(f"* `{g}`: {ga:.1f}%{extra}")
    out.append("")

    unhit = [(g, it, b) for (g, it), bl in items.items() for b, n in bl if n == 0]
    out.append("## Bins never hit")
    out.append("")
    if unhit:
        for g, it, b in unhit:
            out.append(f"* `{g}.{it}.{b}`")
    else:
        out.append("None: every defined bin was hit at least once.")
    out.append("")
    if rnd is not None:
        directed_only = [(g, it, b) for (g, it), bl in items.items() for b, n in bl
                         if n > 0 and rnd.get((g, it, b), 0) == 0]
        out.append("## Bins hit only by the directed tests")
        out.append("")
        if directed_only:
            for g, it, b in directed_only:
                out.append(f"* `{g}.{it}.{b}`")
        else:
            out.append("None.")
        out.append("")

    out.append("## All bins")
    out.append("")
    for g, its in groups.items():
        for it, bl in its:
            out.append(f"<details><summary>{g}.{it}</summary>")
            out.append("")
            out.append("| Bin | Hits (all) | Hits (random only) |")
            out.append("|---|---|---|")
            for b, n in bl:
                r = rnd.get((g, it, b), 0) if rnd is not None else "-"
                out.append(f"| `{b}` | {n} | {r} |")
            out.append("")
            out.append("</details>")
            out.append("")
    print("\n".join(out))


if __name__ == "__main__":
    main()
