# SVA in rtl/cdc/async_fifo.sv: can the assertions fire? (Verilator --assert)

tb/async_fifo_sva_tb.sv: random pushes and pops, wclk 6.002 ns, rclk 9.998 ns, 20 us.
The mutant registers the binary pointer in place of its Gray copy.

| Build | Bench counts | Assertion failures | Messages |
|---|---|---|---|
| real | pushes=979 pops=971 data_errors=0 | 0 |  |
| mutant_binary_wgray | pushes=1678 pops=930 data_errors=928 | 839 | 839 async_fifo: write Gray pointer changed by more than one bit |

Expected: 0 failures on the real RTL, at least one on the mutant.
