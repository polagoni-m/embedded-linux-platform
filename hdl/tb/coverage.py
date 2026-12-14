# SPDX-License-Identifier: MIT
"""Small functional-coverage collector: named groups of bins with hit counts."""
from __future__ import annotations

import json
import os
from collections import Counter
from pathlib import Path

RESULTS = Path(__file__).resolve().parents[1] / "results" / "coverage"


class Coverage:
    def __init__(self, name: str):
        self.name = name
        self.groups: dict[str, tuple[list[str], Counter]] = {}

    def group(self, gname: str, bins):
        self.groups[gname] = ([str(b) for b in bins], Counter())

    def hit(self, gname: str, b):
        bins, cnt = self.groups[gname]
        b = str(b)
        if b in bins:
            cnt[b] += 1

    def report(self) -> dict:
        out = {}
        for g, (bins, cnt) in self.groups.items():
            hit = sum(1 for b in bins if cnt[b] > 0)
            out[g] = {
                "bins": len(bins),
                "hit": hit,
                "percent": round(100.0 * hit / len(bins), 1),
                "missed": [b for b in bins if cnt[b] == 0],
                "min_hits": min(cnt[b] for b in bins),
            }
        return out

    def write(self, test: str):
        RESULTS.mkdir(parents=True, exist_ok=True)
        path = RESULTS / f"{self.name}__{test}.json"
        path.write_text(json.dumps(self.report(), indent=2) + "\n")
        return path


def sim_name() -> str:
    return os.environ.get("SIM", "verilator")
