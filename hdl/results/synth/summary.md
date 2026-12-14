# Synthesis and place-and-route (nextpnr static timing, not measured on silicon)

## iCE40 UP5K (sg48), target 48 MHz

| Resource | Used | Available |
|---|---|---|
| ICESTORM_LC | 954 | 5280 |
| ICESTORM_RAM | 0 | 30 |
| ICESTORM_DSP | 1 | 8 |
| SB_IO | 9 | 96 |
| SB_GB | 7 | 8 |

Fmax `clk$SB_IO_IN_$glb_clk`: **46.31 MHz** (constraint 48.00 MHz)

Yosys cell counts: SB_LUT4 = 536, flip-flops (all SB_DFF* types) = 580

## ECP5 LFE5U-25F (CABGA256), target 100 MHz

| Resource | Used | Available |
|---|---|---|
| TRELLIS_COMB | 1636 | 24288 |
| TRELLIS_FF | 580 | 24288 |
| DP16KD | 0 | 56 |
| MULT18X18D | 1 | 28 |
| TRELLIS_IO | 9 | 197 |

Fmax `$glbnet$clk$TRELLIS_IO_IN`: **119.89 MHz** (constraint 100.00 MHz)
