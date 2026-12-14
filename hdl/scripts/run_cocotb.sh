#!/bin/bash
# SPDX-License-Identifier: MIT
# Run all cocotb benches and summarise pass/fail counts into hdl/results/.
set -uo pipefail
HDL=$(cd "$(dirname "$0")/.." && pwd)
SIM=${SIM:-verilator}
OUT=$HDL/results
mkdir -p "$OUT"
rm -rf "$OUT/coverage"
status=0
for tb in fir uart top; do
	make -C "$HDL/tb" TB=$tb SIM=$SIM > "$OUT/cocotb_${tb}.log" 2>&1 || status=1
	cp "$HDL/tb/results.xml" "$OUT/cocotb_${tb}_results.xml" 2>/dev/null || true
	grep -E "TESTS=|FAIL" "$OUT/cocotb_${tb}.log" | tail -3
done
python3 "$HDL/scripts/summarise_cocotb.py" "$SIM" > "$OUT/cocotb_summary.md" || status=1
cat "$OUT/cocotb_summary.md"
exit $status
