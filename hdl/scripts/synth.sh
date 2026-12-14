#!/bin/bash
# SPDX-License-Identifier: MIT
# Synthesis + place-and-route reports (no board; bitstream only).
#   iCE40 UP5K: yosys synth_ice40 -dsp -> nextpnr-ice40 -> icepack
#   ECP5 25F  : yosys synth_ecp5       -> nextpnr-ecp5 (timing/utilisation only)
# Reports go to hdl/results/synth/. Fmax is nextpnr's static timing estimate.
set -euo pipefail
HDL=$(cd "$(dirname "$0")/.." && pwd)
OUT=$HDL/results/synth
B=$HDL/build/synth
mkdir -p "$OUT" "$B"
SRC="$HDL/rtl/spi_slave.sv $HDL/rtl/uart_tx.sv $HDL/rtl/uart_rx.sv $HDL/rtl/fir16.sv $HDL/rtl/fpga_spi_dsp_top.sv"
SEED=${SEED:-1}

yosys -q -l "$OUT/yosys_ice40.log" -p "read_verilog -sv -I$HDL/rtl $SRC; synth_ice40 -dsp -top fpga_spi_dsp_top -json $B/ice40.json; tee -o $OUT/ice40_stat.txt stat"
nextpnr-ice40 --up5k --package sg48 --pcf "$HDL/synth/up5k.pcf" --json "$B/ice40.json" --asc "$B/ice40.asc" \
	--freq 48 --timing-allow-fail --seed "$SEED" --report "$OUT/ice40_nextpnr_report.json" --log "$OUT/nextpnr_ice40.log" -q
icepack "$B/ice40.asc" "$B/fpga_spi_dsp_up5k.bin"
icetime -d up5k -P sg48 -p "$HDL/synth/up5k.pcf" -mt "$B/ice40.asc" > "$OUT/icetime_up5k.txt" 2>&1 || true
sha256sum "$B/fpga_spi_dsp_up5k.bin" | sed "s|$B/||" > "$OUT/ice40_bitstream.sha256"
ls -l "$B/fpga_spi_dsp_up5k.bin" | awk '{print $5" bytes"}' >> "$OUT/ice40_bitstream.sha256"

yosys -q -l "$OUT/yosys_ecp5.log" -p "read_verilog -sv -I$HDL/rtl $SRC; synth_ecp5 -top fpga_spi_dsp_top -json $B/ecp5.json; tee -o $OUT/ecp5_stat.txt stat"
nextpnr-ecp5 --25k --package CABGA256 --lpf "$HDL/synth/ecp5.lpf" --json "$B/ecp5.json" \
	--freq 100 --timing-allow-fail --seed "$SEED" --report "$OUT/ecp5_nextpnr_report.json" --log "$OUT/nextpnr_ecp5.log" -q

python3 "$HDL/scripts/synth_summary.py" > "$OUT/summary.md"
cat "$OUT/summary.md"
