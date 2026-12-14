#!/bin/bash
# SPDX-License-Identifier: MIT
# SymbiYosys checks for the SPI slave, plus mutation sanity checks: each
# mutant injects one bug and must make the proof FAIL (shows the properties
# are not vacuous). Results: hdl/results/formal.md
set -uo pipefail
HDL=$(cd "$(dirname "$0")/.." && pwd)
F=$HDL/formal
OUT=$HDL/results/formal.md
cd "$F"
rm -rf spi_slave_* mut_*
status=0
{
echo "# Formal verification (SymbiYosys, Yosys $(yosys -V | awk '{print $2}'))"
echo
echo "| Task | What | Engine | Result | Expected |"
echo "|---|---|---|---|---|"
} > "$OUT"
run_task() {  # task, description, expected
	local t=$1 desc=$2 want=$3 r eng step
	timeout 900 sby -f spi_slave.sby "$t" > /dev/null 2>&1
	r=$(awk '{print $1}' "spi_slave_$t/status" 2>/dev/null)
	[ -z "$r" ] && r=TIMEOUT
	eng=$(sed -n 's/.*engine_0: \(abc [a-z0-9]*\).*/\1/p' "spi_slave_$t/logfile.txt" 2>/dev/null | head -n 1)
	step=$(sed -n 's/.*was asserted in frame \([0-9]*\).*/\1/p' "spi_slave_$t/logfile.txt" 2>/dev/null | head -n 1)
	[ -n "$step" ] && desc="$desc (reached in frame $step)"
	echo "| $t | $desc | ${eng:-abc} | $r | $want |" >> "$OUT"
	[ "$r" = "$want" ] || status=1
}
run_task prove "all assertions hold in every reachable state (unbounded)" PASS
run_task bmc "no assertion fails within 40 cycles" PASS
run_task reach_we "write strobe reachable" FAIL
run_task reach_re "read strobe in data phase reachable" FAIL
run_task reach_burst "2-byte write burst in one CS frame reachable" FAIL
echo >> "$OUT"
echo "reach_* tasks negate a cover target; FAIL (ABC reports the frame that reaches it) means the target is reachable, so the" >> "$OUT"
echo "proof is not vacuous for those scenarios." >> "$OUT"
echo >> "$OUT"
echo "## Mutation sanity checks (each must FAIL the proof)" >> "$OUT"
echo >> "$OUT"
echo "| Mutant | Injected bug | Proof result | Expected |" >> "$OUT"
echo "|---|---|---|---|" >> "$OUT"
mutate() {  # name, description, sed expression
	local name=$1 desc=$2 expr=$3
	mkdir -p "mut_$name"
	sed "$expr" "$HDL/rtl/spi_slave.sv" > "mut_$name/spi_slave.sv"
	if cmp -s "$HDL/rtl/spi_slave.sv" "mut_$name/spi_slave.sv"; then
		echo "| $name | $desc | NOT APPLIED | FAIL |" >> "$OUT"; status=1; return
	fi
	sed "s|../rtl/spi_slave.sv|mut_$name/spi_slave.sv|" spi_slave.sby > "mut_$name.sby"
	timeout 900 sby -f "mut_$name.sby" prove > /dev/null 2>&1
	local r
	r=$(awk '{print $1}' "mut_${name}_prove/status" 2>/dev/null)
	echo "| $name | $desc | ${r:-TIMEOUT} | FAIL |" >> "$OUT"
	[ "$r" = FAIL ] || status=1
}
mutate stuck_we "write strobe not cleared every cycle" "s/^      bus_we <= 1'b0;\$/      \/\/ mutant: default removed/"
mutate keep_bitcnt "bit counter not reset when CS is released" '/abandon any partial byte/{n;n;s/bit_cnt      <= .0;/bit_cnt      <= bit_cnt;/}'
mutate shift_any "MISO shifts without an SCLK falling edge" "s/if (sclk_fall \&\& state != S_IDLE)/if (state != S_IDLE)/"
rm -f mut_*.sby
cat "$OUT"
exit $status
