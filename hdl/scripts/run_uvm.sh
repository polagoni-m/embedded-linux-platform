#!/bin/bash
# SPDX-License-Identifier: MIT
# UVM regression (SystemVerilog UVM, Accellera uvm-core 2020.3.1, Verilator).
#
#   hdl/scripts/run_uvm.sh [SEEDS]        default SEEDS=20
#
# Builds the testbench once, runs every random test with seeds 1..SEEDS and
# the directed tests with a few seeds, merges the functional coverage of all
# runs (verilator_coverage) and writes hdl/results/uvm/:
#   regression.md       pass/fail per run, clock configs, scoreboard counts
#   regression.log      one line per run (sanitised paths)
#   coverage_report.md  merged covergroup bins, hit counts, closure per coverpoint
#   coverage_merged.dat merged coverage database (verilator_coverage format)
# Then a second build with a deliberately broken FIFO (binary pointers
# synchronised, +define+CDC_BROKEN_BINPTR) runs with metastability injection
# to show that the injection model exposes it: hdl/results/uvm/broken_binptr.md
#
# Env: VERILATOR (default verilator), UVM_HOME (default: fetched into
# hdl/build/uvm-core), JOBS (default nproc), BROKEN_SEEDS (default 10).
set -uo pipefail
HDL=$(cd "$(dirname "$0")/.." && pwd)
REPO=$(cd "$HDL/.." && pwd)
SEEDS=${1:-20}
BROKEN_SEEDS=${BROKEN_SEEDS:-10}
VERILATOR=${VERILATOR:-verilator}
VCOV=${VCOV:-$(dirname "$(command -v "$VERILATOR")")/verilator_coverage}
JOBS=${JOBS:-$(nproc)}
B=$HDL/build/uvm
OUT=$HDL/results/uvm
UVM_TAG=2020.3.1
UVM_HOME=${UVM_HOME:-$HDL/build/uvm-core}
mkdir -p "$B" "$OUT"

if [ ! -f "$UVM_HOME/src/uvm_pkg.sv" ]; then
	git clone -q --depth 1 --branch "$UVM_TAG" https://github.com/accellera-official/uvm-core "$UVM_HOME"
fi

sanitize() { sed -e "s|$REPO/|<repo>/|g" -e "s|$UVM_HOME/|<uvm-core>/|g" -e "s|$HOME|<home>|g"; }

RTL="$HDL/rtl/spi_slave.sv $HDL/rtl/uart_tx.sv $HDL/rtl/uart_rx.sv $HDL/rtl/fir16.sv $HDL/rtl/fpga_spi_dsp_top.sv
     $HDL/rtl/cdc/sync_2ff.sv $HDL/rtl/cdc/reset_sync.sv $HDL/rtl/cdc/async_fifo.sv $HDL/rtl/cdc/fir_cdc_wrap.sv"
TB="$HDL/uvm/elp_if.sv $HDL/uvm/elp_uvm_pkg.sv $HDL/uvm/tb_top.sv"

build() {  # name, extra verilator args...
	local name=$1; shift
	rm -rf "$B/$name"
	# shellcheck disable=SC2086
	"$VERILATOR" --binary --timing --assert --coverage-user -j "$JOBS" \
		-Wno-fatal -Wno-lint -Wno-style --timescale 1ps/1ps \
		+define+UVM_NO_DPI +define+CDC_META_SIM "$@" \
		+incdir+"$UVM_HOME/src" +incdir+"$HDL/rtl" +incdir+"$HDL/uvm" \
		"$UVM_HOME/src/uvm_pkg.sv" $RTL $TB --top-module tb_top -Mdir "$B/$name" -o Vtb \
		> "$B/build_$name.log" 2>&1
}

echo "building testbench ($("$VERILATOR" --version))"
t0=$(date +%s)
if ! build main; then
	sanitize < "$B/build_main.log" | grep -E '%Error' | head -20
	echo "build failed"; exit 1
fi
build_s=$(( $(date +%s) - t0 ))

status=0
rm -rf "$B"/cov* "$B/logs"; mkdir -p "$B/cov" "$B/logs"
LOG=$OUT/regression.log
: > "$LOG"

run_one() {  # binary, tag, test, seed, extra plusargs...
	local bin=$1 tag=$2 test=$3 seed=$4; shift 4
	local log=$B/logs/${tag}.${test}.${seed}.log
	local covdir=$B/cov; [ "$tag" = main ] || covdir=$B/cov_$tag
	mkdir -p "$covdir"
	local ts te res cfg sb cov meta sva
	ts=$(date +%s.%N)
	timeout 900 "$bin" +UVM_TESTNAME="$test" +verilator+seed+"$seed" +UVM_NO_RELNOTES \
		+verilator+coverage+file+"$covdir/${test}.${seed}.dat" "$@" > "$log" 2>&1
	local rc=$?
	te=$(date +%s.%N)
	if grep -q '\*\* TEST PASSED \*\*' "$log" && ! grep -qE '%Error|Assertion failed|UVM_(ERROR|FATAL) [^:]' "$log" \
		&& [ $rc -eq 0 ]; then res=PASS; else res=FAIL; fi
	cfg=$(sed -n 's/.*\[CFG\] //p' "$log" | head -1)
	sb=$(sed -n 's/.*\[SB_[A-Z]*\] //p' "$log" | head -1)
	meta=$(sed -n 's/^CDC_META: metastability events injected: //p' "$log" | head -1)
	sva=$(grep -cE 'Assertion failed|async_fifo:|fir_cdc_wrap:' "$log")
	printf '%s seed=%s %s wall=%.1fs | %s | %s | meta: %s | sva_fail_lines=%s\n' "$test" "$seed" "$res" \
		"$(awk "BEGIN{print $te - $ts}")" "${cfg:-clk 100 MHz}" "$sb" "${meta:-n/a}" "$sva"
	[ "$res" = PASS ]
}

echo "running: random tests x $SEEDS seeds, directed tests"
for seed in $(seq 1 "$SEEDS"); do
	run_one "$B/main/Vtb" main spi_rand_test "$seed" >> "$LOG" || status=1
	run_one "$B/main/Vtb" main fir_rand_test "$seed" >> "$LOG" || status=1
done
for seed in 1 2 3 4; do
	[ "$seed" -le "$SEEDS" ] || [ "$seed" -eq 1 ] || continue
	run_one "$B/main/Vtb" main fir_corner_test "$seed" >> "$LOG" || status=1
done
run_one "$B/main/Vtb" main spi_corner_test 1 >> "$LOG" || status=1
sanitize < "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
cat "$LOG" | cut -c1-200

# merged functional coverage: all runs, and random tests only (to show what
# the directed tests add)
"$VCOV" --write "$OUT/coverage_merged.dat" "$B"/cov/*.dat > /dev/null
"$VCOV" --write "$B/coverage_random_only.dat" "$B"/cov/*_rand_test.*.dat > /dev/null
python3 "$HDL/scripts/uvm_cov_report.py" "$OUT/coverage_merged.dat" "$B/coverage_random_only.dat" \
	> "$OUT/coverage_report.md"
sed -i -e "s|$REPO/|<repo>/|g" "$OUT/coverage_merged.dat"

npass=$(grep -c ' PASS ' "$LOG"); nfail=$(grep -c ' FAIL ' "$LOG")
{
	echo "# UVM regression"
	echo
	echo "* Simulator: $("$VERILATOR" --version | sed 's/ rev .*//')"
	echo "* UVM: Accellera uvm-core $UVM_TAG (SystemVerilog, compiled with +define+UVM_NO_DPI)"
	echo "* Build: $build_s s on $JOBS threads; seeds 1..$SEEDS for the random tests"
	echo "* Runs: $((npass + nfail)), PASS $npass, FAIL $nfail"
	echo "* Metastability injection (+define+CDC_META_SIM) is on in every run (window 300 ps)"
	awk '
		/^spi_/ { for (i = 1; i <= NF; i++) { split($i, kv, "=");
			if (kv[1] == "frames") sf += kv[2]; if (kv[1] == "writes") sw += kv[2];
			if (kv[1] == "reads_checked") sr += kv[2]; if (kv[1] == "mismatches") sm += kv[2] } }
		/^fir_/ { for (i = 1; i <= NF; i++) { split($i, kv, "=");
			if (kv[1] == "inputs") fi += kv[2]; if (kv[1] == "matched") fm += kv[2];
			if (kv[1] == "saturated") fs += kv[2]; if (kv[1] == "mismatches") fx += kv[2] } }
		{ m = $0; sub(/.*meta: /, "", m); sub(/ \|.*/, "", m); n = split(m, a, " ");
		  for (i = 1; i <= n; i++) { split(a[i], kv, "="); me += kv[2] } }
		END {
			printf "* Totals: SPI %d frames, %d register writes, %d reads checked, %d mismatches;", sf, sw, sr, sm
			printf " FIR %d samples, %d outputs matched bit-exact (%d saturated), %d mismatches;", fi, fm, fs, fx
			printf " %d metastability events injected\n", me
		}' "$LOG"
	echo
	echo "| Test | Seed | Result | Wall | Clocks / config | Scoreboard | Metastability events (per synchroniser) |"
	echo "|---|---|---|---|---|---|---|"
	sed -E 's/^([a-z_]+) seed=([0-9]+) (PASS|FAIL) wall=([0-9.]+s) \| (.*) \| (.*) \| meta: (.*) \| sva_fail_lines=([0-9]+)$/| \1 | \2 | \3 | \4 | \5 | \6 | \7 |/' "$LOG"
	echo
	echo "Functional coverage: [coverage_report.md](coverage_report.md)"
} > "$OUT/regression.md"

# ---------------- broken FIFO (binary pointers) under metastability injection ----------------
if [ "$BROKEN_SEEDS" -eq 0 ]; then
	echo "broken-variant runs skipped (BROKEN_SEEDS=0)"
elif echo "building broken variant (CDC_BROKEN_BINPTR)" && build broken_binptr +define+CDC_BROKEN_BINPTR; then
	BLOG=$B/broken.log; : > "$BLOG"
	for seed in $(seq 1 "$BROKEN_SEEDS"); do
		run_one "$B/broken_binptr/Vtb" broken fir_rand_test "$seed" +meta_window_ps=2000 >> "$BLOG"
		run_one "$B/broken_binptr/Vtb" broken_nometa fir_rand_test "$seed" +meta_window_ps=0 | sed 's/fir_rand_test/fir_rand_test(no-meta)/' >> "$BLOG"
		run_one "$B/main/Vtb" main_meta2000 fir_rand_test "$seed" +meta_window_ps=2000 | sed 's/fir_rand_test/fir_rand_test(correct-rtl)/' >> "$BLOG"
	done
	sanitize < "$BLOG" > "$OUT/broken_binptr.log"
	bf=$(grep -c '^fir_rand_test seed=.* FAIL' "$BLOG")
	nf=$(grep -c '^fir_rand_test(no-meta) seed=.* FAIL' "$BLOG")
	cf=$(grep -c '^fir_rand_test(correct-rtl) seed=.* FAIL' "$BLOG")
	{
		echo "# Broken async FIFO (binary pointers synchronised) vs metastability injection"
		echo
		echo "Same fir_rand_test, seeds 1..$BROKEN_SEEDS, three builds/settings:"
		echo
		echo "| RTL | Metastability window | Runs | FAIL |"
		echo "|---|---|---|---|"
		echo "| CDC_BROKEN_BINPTR | 2000 ps | $BROKEN_SEEDS | $bf |"
		echo "| CDC_BROKEN_BINPTR | 0 (injection off) | $BROKEN_SEEDS | $nf |"
		echo "| correct (Gray pointers) | 2000 ps | $BROKEN_SEEDS | $cf |"
		echo
		echo "Per-run lines: [broken_binptr.log](broken_binptr.log)."
		echo
		echo "With a one-cycle metastability model this FIFO tolerates binary pointers (see the note in"
		echo "../cdc/formal_async_fifo.md, which reaches the same result by proof); the structural check"
		echo "(../cdc/cdc_lint.md, CDC-BUS) is what flags the bug. First error lines of failing runs, if any:"
		echo
		echo '```'
		for f in "$B"/logs/broken.fir_rand_test.*.log; do
			grep -m 2 -E 'UVM_ERROR .*\[SB_FIR\]|async_fifo:|fir_cdc_wrap:|%Error' "$f" \
				| sed -E "s|^|$(basename "$f" .log): |; s|$REPO/|<repo>/|g" | cut -c1-220
		done
		echo '```'
	} > "$OUT/broken_binptr.md"
else
	echo "broken build failed"; status=1
fi

echo "PASS $npass FAIL $nfail"
exit $status
