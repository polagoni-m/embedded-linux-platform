#!/bin/bash
# SPDX-License-Identifier: MIT
# CDC checks for the clock-domain-crossing RTL (rtl/cdc/). Results in hdl/results/cdc/:
#   cdc_lint.md          structural CDC check (scripts/cdc_lint.py on the Yosys
#                        netlist) of fir_cdc_wrap, of three deliberately broken
#                        variants (each must be caught), and of spi_slave
#   formal_async_fifo.md SymbiYosys multiclock proof of the async FIFO, with a
#                        metastability model, plus the broken binary-pointer variant
#   verilator_lint.log   verilator --lint-only -Wall on the CDC RTL
set -uo pipefail
HDL=$(cd "$(dirname "$0")/.." && pwd)
REPO=$(cd "$HDL/.." && pwd)
OUT=$HDL/results/cdc
B=$HDL/build/cdc
VERILATOR=${VERILATOR:-verilator}
mkdir -p "$OUT" "$B"
status=0
C=$HDL/rtl/cdc
WRAP="$C/sync_2ff.sv $C/reset_sync.sv $C/async_fifo.sv $C/fir_cdc_wrap.sv $HDL/rtl/fir16.sv"
CLKA="enable=clk_a in_valid=clk_a in_sample=clk_a out_ready=clk_a"

netlist() {  # out.json, top, defines..., -- files
	local json=$1 top=$2; shift 2
	local defs="" files=""
	while [ $# -gt 0 ] && [ "$1" != "--" ]; do defs="$defs -D$1"; shift; done
	shift
	files="$*"
	yosys -q -p "read_verilog -sv -I$HDL/rtl $defs $files; hierarchy -top $top; proc; flatten; memory -nomap; opt_clean; write_json $json" \
		> "$B/$(basename "$json" .json).yosys.log" 2>&1
}

MD=$OUT/cdc_lint.md
{
	echo "# Structural CDC check (scripts/cdc_lint.py, Yosys $(yosys -V | awk '{print $2}') netlist)"
	echo
	echo "Each variant is synthesised to a flattened RTL netlist and every flop/memory input cone is"
	echo "searched for sources clocked by another clock. Expected: the correct design has no ERROR;"
	echo "every deliberately broken variant has at least one ERROR of the expected rule."
	echo
	echo "| Variant | Define | Expected | ERROR | WARN | WAIVED | OK | Verdict |"
	echo "|---|---|---|---|---|---|---|---|"
} > "$MD"
DETAILS=$B/details.md
: > "$DETAILS"

lint_variant() {  # name, define-or-none, expected rule or NONE
	local name=$1 def=$2 want=$3 json=$B/$1.json args=() p sum e w wv ok verdict
	if [ "$def" = none ]; then netlist "$json" fir_cdc_wrap -- $WRAP
	else netlist "$json" fir_cdc_wrap "$def" -- $WRAP; fi
	for p in $CLKA; do args+=(--port-domain "$p"); done
	python3 "$HDL/scripts/cdc_lint.py" "$json" --top fir_cdc_wrap "${args[@]}" \
		--title "fir_cdc_wrap: $name" --md "$DETAILS" > "$B/$name.lint.txt"
	sum=$(sed -n 's/^Summary: //p' "$B/$name.lint.txt")
	e=$(echo "$sum" | awk '{print $1}'); w=$(echo "$sum" | awk '{print $3}')
	wv=$(echo "$sum" | awk '{print $5}'); ok=$(echo "$sum" | awk '{print $7}')
	if [ "$want" = NONE ]; then
		[ "$e" = 0 ] && verdict=PASS || verdict=FAIL
	else
		grep -q "| ERROR | $want |" "$B/$name.lint.txt" && verdict="PASS (caught)" || verdict="FAIL (missed)"
	fi
	[[ $verdict == PASS* ]] || status=1
	echo "| $name | ${def/none/-} | ${want/NONE/no ERROR} | $e | $w | $wv | $ok | $verdict |" >> "$MD"
}
lint_variant correct none NONE
lint_variant broken_nosync CDC_BROKEN_NOSYNC CDC-NOSYNC
lint_variant broken_combo CDC_BROKEN_COMBO CDC-COMBO
lint_variant broken_binptr CDC_BROKEN_BINPTR CDC-BUS

# spi_slave: SCLK, CS_n and MOSI are asynchronous inputs (SPI master clock)
netlist "$B/spi_slave.json" spi_slave -- "$HDL/rtl/spi_slave.sv"
python3 "$HDL/scripts/cdc_lint.py" "$B/spi_slave.json" --top spi_slave \
	--port-domain sclk=spi_async --port-domain cs_n=spi_async --port-domain mosi=spi_async \
	--title "spi_slave (existing block; SCLK/CS_n/MOSI asynchronous)" --md "$DETAILS" > "$B/spi_slave.lint.txt"
s_sum=$(sed -n 's/^Summary: //p' "$B/spi_slave.lint.txt")
{
	echo "| spi_slave (existing) | - | no ERROR | $(echo "$s_sum" | awk '{print $1" | "$3" | "$5" | "$7}') | $(echo "$s_sum" | grep -q '^0 ERROR' && echo PASS || echo FAIL) |"
	echo
	echo "## Details"
	echo
	cat "$DETAILS"
	echo "## Notes"
	echo
	echo "* The spi_slave WARN (reconvergence of the separately synchronised SCLK, CS_n and MOSI) is"
	echo "  expected and safe by protocol: in SPI mode 0, MOSI is stable for half an SCLK period around"
	echo "  the SCLK rising edge and the slave requires f_SCLK <= f_clk/8, so all three synchronised"
	echo "  copies settle before they are combined. A commercial CDC tool would report it the same way"
	echo "  and it would be waived with that justification."
	echo "* The fir_cdc_wrap WARN (the synchronised enable and the read-side FIFO flag, itself fed by"
	echo "  the synchronised Gray pointer, both feed the FIR pop logic) was reviewed: enable is a"
	echo "  quasi-static control that only pauses popping, independent of the data, so a one-cycle"
	echo "  skew between the two only moves the pop by a cycle. The UVM tests toggle enable at random."
	echo "* Not checked here: reset-domain crossings (each domain uses rtl/cdc/reset_sync.sv), glitch"
	echo "  analysis beyond 'logic before a synchroniser', and timing constraints (set_max_delay /"
	echo "  set_false_path) for the synchroniser paths."
} >> "$MD"
grep -q '^0 ERROR' <<< "$s_sum" || status=1

# ---------------- formal: async FIFO ----------------
FM=$OUT/formal_async_fifo.md
cd "$HDL/formal"
rm -rf async_fifo_*
{
	echo "# Formal: async FIFO (SymbiYosys, Yosys $(yosys -V | awk '{print $2}'), multiclock)"
	echo
	echo "Both clocks are free inputs (any ratio, any phase). sync_2ff carries a formal"
	echo "metastability model: a bit that changed just before the sampling edge may resolve to its old value."
	echo
	echo "| Task | What | Engine | Result | Expected |"
	echo "|---|---|---|---|---|"
} > "$FM"
ftask() {  # task, description, expected
	local t=$1 desc=$2 want=$3 r step
	timeout 1200 sby -f async_fifo.sby "$t" > /dev/null 2>&1
	r=$(awk '{print $1}' "async_fifo_$t/status" 2>/dev/null)
	[ -z "$r" ] && r=TIMEOUT
	step=$(sed -n 's/.*was asserted in frame \([0-9]*\).*/\1/p' "async_fifo_$t/logfile.txt" 2>/dev/null | head -n 1)
	[ -n "$step" ] && desc="$desc (assertion fails in frame $step)"
	echo "| $t | $desc | $(sed -n 's/.*engine_0: \(abc [a-z0-9]*\).*/\1/p' "async_fifo_$t/logfile.txt" 2>/dev/null | head -n 1) | $r | $want |" >> "$FM"
	[ "$want" = "info" ] || [ "$r" = "$want" ] || status=1
}
ftask prove "no overflow/underflow, full/empty never hide the real state, Gray pointers one-bit steps (unbounded)" PASS
ftask bmc "same assertions, 40 steps" PASS
ftask reach_full "FIFO full is reachable (negated cover)" FAIL
ftask binptr "same proof, binary pointers synchronised (CDC_BROKEN_BINPTR)" info
{
	echo
	echo "Notes:"
	echo
	echo "* reach_full FAIL is the expected result: the assertion 'never full' is violated, so the full"
	echo "  state is reachable and the proof above is not vacuous for it."
	echo "* binptr (informational, PASS): the model lets a bit resolve at most one destination cycle"
	echo "  late, so a binary pointer can be captured as a mixed value it never held, but only for one"
	echo "  cycle. In this FIFO each side moves its pointer at most once per cycle and a pointer only"
	echo "  changes after the other side has just made room or data, so the wrong value is never acted"
	echo "  on twice and the occupancy properties still hold. The metastability-injection simulation"
	echo "  agrees (results/uvm/broken_binptr.md: no failures). The bug is caught by the structural check"
	echo "  (cdc_lint.md, rule CDC-BUS): with binary pointers the safety depends on details (pointer step"
	echo "  of one, flag timing, bit skew below one cycle) that Gray coding makes unnecessary, so the"
	echo "  rule forbids it whether or not a given model fails."
} >> "$FM"
cd "$HDL"

# ---------------- verilator lint ----------------
"$VERILATOR" --lint-only -Wall -Wno-DECLFILENAME -DSYNTHESIS -I"$HDL/rtl" $WRAP --top-module fir_cdc_wrap \
	> "$B/vlint.log" 2>&1
vrc=$?
{
	echo "\$ verilator --lint-only -Wall -Wno-DECLFILENAME -DSYNTHESIS rtl/cdc/*.sv rtl/fir16.sv --top-module fir_cdc_wrap"
	echo "($("$VERILATOR" --version | sed 's/ rev .*//'))"
	sed -e "s|$REPO/|<repo>/|g" -e "s|$HOME|<home>|g" "$B/vlint.log"
	echo "exit status: $vrc"
} > "$OUT/verilator_lint.log"
[ $vrc = 0 ] || status=1

# ---------------- SVA non-vacuity: real FIFO vs a mutant ----------------
SM=$OUT/sva_async_fifo.md
sva_run() {  # name, fifo source
	local name=$1 src=$2 d=$B/sva_$1
	rm -rf "$d"
	"$VERILATOR" --binary --timing --assert -Wno-fatal -Wno-lint -Wno-style --timescale 1ps/1ps \
		"$C/sync_2ff.sv" "$src" "$HDL/tb/async_fifo_sva_tb.sv" --top-module async_fifo_sva_tb \
		-Mdir "$d" -o Vt > "$d.build.log" 2>&1 || { echo "| $name | build failed | | |" >> "$SM"; status=1; return; }
	"$d/Vt" +verilator+error+limit+1000000 > "$d.run.log" 2>&1
	local nf line
	nf=$(grep -c 'async_fifo: ' "$d.run.log")
	line=$(sed -n 's/^SVA_TB: //p' "$d.run.log")
	echo "| $name | $line | $nf | $(grep -o 'async_fifo: [^"]*' "$d.run.log" | sort | uniq -c | sed 's/^ *//' | paste -sd ';' -) |" >> "$SM"
	echo "$nf"
}
{
	echo "# SVA in rtl/cdc/async_fifo.sv: can the assertions fire? (Verilator --assert)"
	echo
	echo "tb/async_fifo_sva_tb.sv: random pushes and pops, wclk 6.002 ns, rclk 9.998 ns, 20 us."
	echo "The mutant registers the binary pointer in place of its Gray copy."
	echo
	echo "| Build | Bench counts | Assertion failures | Messages |"
	echo "|---|---|---|---|"
} > "$SM"
nf_ok=$(sva_run real "$C/async_fifo.sv")
sed 's/assign wgray_next = bin2gray(wbin_next);/assign wgray_next = wbin_next;/' "$C/async_fifo.sv" > "$B/async_fifo_mut.sv"
if cmp -s "$C/async_fifo.sv" "$B/async_fifo_mut.sv"; then echo "mutant not applied"; status=1; fi
nf_mut=$(sva_run mutant_binary_wgray "$B/async_fifo_mut.sv")
[ "${nf_ok:-1}" = 0 ] || status=1
[ "${nf_mut:-0}" -gt 0 ] || status=1
echo >> "$SM"
echo "Expected: 0 failures on the real RTL, at least one on the mutant." >> "$SM"

sed -i -e "s|$REPO/|<repo>/|g" "$MD" "$FM" "$SM"
cat "$MD" | head -12
cat "$FM"
exit $status
