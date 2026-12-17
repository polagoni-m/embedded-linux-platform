# Structural CDC check (scripts/cdc_lint.py, Yosys 0.33 netlist)

Each variant is synthesised to a flattened RTL netlist and every flop/memory input cone is
searched for sources clocked by another clock. Expected: the correct design has no ERROR;
every deliberately broken variant has at least one ERROR of the expected rule.

| Variant | Define | Expected | ERROR | WARN | WAIVED | OK | Verdict |
|---|---|---|---|---|---|---|---|
| correct | - | no ERROR | 0 | 1 | 1 | 10 | PASS |
| broken_nosync | CDC_BROKEN_NOSYNC | CDC-NOSYNC | 21 | 0 | 1 | 9 | PASS (caught) |
| broken_combo | CDC_BROKEN_COMBO | CDC-COMBO | 2 | 0 | 1 | 9 | PASS (caught) |
| broken_binptr | CDC_BROKEN_BINPTR | CDC-BUS | 4 | 1 | 1 | 6 | PASS (caught) |
| spi_slave (existing) | - | no ERROR | 0 | 2 | 0 | 3 | PASS |

## Details

### fir_cdc_wrap: correct

Clock domains: clk_a, clk_b; flops: 60; memories: 3

| Severity | Rule | Source | Src domain | Destination | Dst domain | Bits | Note |
|---|---|---|---|---|---|---|---|
| WARN | CDC-RECONV | `en_a_q, u_a2b.wgray` | clk_a | `logic in clk_b` | clk_b | 1 | separately synchronised signals reconverge; safe only if the protocol keeps them stable relative to each other |
| WAIVED | FIFO-MEM | `u_a2b.mem` | clk_a | `u_fir.taps[0]` | clk_b | 256 | async FIFO storage read; protected by Gray pointer handshake |
| OK | GRAY-BUS | `u_a2b.rgray` |  | `4-bit bus` | clk_a | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | GRAY-BUS | `u_a2b.wgray` |  | `4-bit bus` | clk_b | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | GRAY-BUS | `u_b2a.rgray` |  | `4-bit bus` | clk_b | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | GRAY-BUS | `u_b2a.wgray` |  | `4-bit bus` | clk_a | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | SYNC2 | `busy_b_q` | clk_b | `u_busy_sync.meta` | clk_a | 1 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `en_a_q` | clk_a | `u_en_sync.meta` | clk_b | 1 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_a2b.rgray` | clk_b | `u_a2b.u_sync_r2w.meta` | clk_a | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_a2b.wgray` | clk_a | `u_a2b.u_sync_w2r.meta` | clk_b | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_b2a.rgray` | clk_a | `u_b2a.u_sync_r2w.meta` | clk_b | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_b2a.wgray` | clk_b | `u_b2a.u_sync_w2r.meta` | clk_a | 4 | 2-flop synchroniser (cdc_sync) |

Summary: 0 ERROR, 1 WARN, 1 WAIVED, 10 OK

### fir_cdc_wrap: broken_nosync

Clock domains: clk_a, clk_b; flops: 58; memories: 3

| Severity | Rule | Source | Src domain | Destination | Dst domain | Bits | Note |
|---|---|---|---|---|---|---|---|
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `b_empty` | clk_b | 1 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_a2b.rbin` | clk_b | 4 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_a2b.rgray` | clk_b | 4 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.busy` | clk_b | 1 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.idx` | clk_b | 4 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[0]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[10]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[11]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[12]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[13]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[14]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[15]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[1]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[2]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[3]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[4]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[5]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[6]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[7]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[8]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| ERROR | CDC-NOSYNC | `en_b` | clk_a | `u_fir.taps[9]` | clk_b | 16 | crossing into a flop that is not a synchroniser (through logic) |
| WAIVED | FIFO-MEM | `u_a2b.mem` | clk_a | `u_fir.taps[0]` | clk_b | 256 | async FIFO storage read; protected by Gray pointer handshake |
| OK | GRAY-BUS | `u_a2b.rgray` |  | `4-bit bus` | clk_a | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | GRAY-BUS | `u_a2b.wgray` |  | `4-bit bus` | clk_b | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | GRAY-BUS | `u_b2a.rgray` |  | `4-bit bus` | clk_b | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | GRAY-BUS | `u_b2a.wgray` |  | `4-bit bus` | clk_a | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | SYNC2 | `busy_b_q` | clk_b | `u_busy_sync.meta` | clk_a | 1 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_a2b.rgray` | clk_b | `u_a2b.u_sync_r2w.meta` | clk_a | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_a2b.wgray` | clk_a | `u_a2b.u_sync_w2r.meta` | clk_b | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_b2a.rgray` | clk_a | `u_b2a.u_sync_r2w.meta` | clk_b | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_b2a.wgray` | clk_b | `u_b2a.u_sync_w2r.meta` | clk_a | 4 | 2-flop synchroniser (cdc_sync) |

Summary: 21 ERROR, 0 WARN, 1 WAIVED, 9 OK

### fir_cdc_wrap: broken_combo

Clock domains: clk_a, clk_b; flops: 60; memories: 3

| Severity | Rule | Source | Src domain | Destination | Dst domain | Bits | Note |
|---|---|---|---|---|---|---|---|
| ERROR | CDC-COMBO | `a_full` | clk_a | `u_en_sync.meta` | clk_b | 1 | combinational logic in front of the synchroniser |
| ERROR | CDC-COMBO | `en_a_q` | clk_a | `u_en_sync.meta` | clk_b | 1 | combinational logic in front of the synchroniser |
| WAIVED | FIFO-MEM | `u_a2b.mem` | clk_a | `u_fir.taps[0]` | clk_b | 256 | async FIFO storage read; protected by Gray pointer handshake |
| OK | GRAY-BUS | `u_a2b.rgray` |  | `4-bit bus` | clk_a | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | GRAY-BUS | `u_a2b.wgray` |  | `4-bit bus` | clk_b | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | GRAY-BUS | `u_b2a.rgray` |  | `4-bit bus` | clk_b | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | GRAY-BUS | `u_b2a.wgray` |  | `4-bit bus` | clk_a | 1 | Gray-coded register (cdc_gray), one bit changes per source clock |
| OK | SYNC2 | `busy_b_q` | clk_b | `u_busy_sync.meta` | clk_a | 1 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_a2b.rgray` | clk_b | `u_a2b.u_sync_r2w.meta` | clk_a | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_a2b.wgray` | clk_a | `u_a2b.u_sync_w2r.meta` | clk_b | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_b2a.rgray` | clk_a | `u_b2a.u_sync_r2w.meta` | clk_b | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_b2a.wgray` | clk_b | `u_b2a.u_sync_w2r.meta` | clk_a | 4 | 2-flop synchroniser (cdc_sync) |

Summary: 2 ERROR, 0 WARN, 1 WAIVED, 9 OK

### fir_cdc_wrap: broken_binptr

Clock domains: clk_a, clk_b; flops: 56; memories: 3

| Severity | Rule | Source | Src domain | Destination | Dst domain | Bits | Note |
|---|---|---|---|---|---|---|---|
| ERROR | CDC-BUS | `u_a2b.rbin` |  | `4-bit bus` | clk_a | 1 | multi-bit register synchronised bit by bit without Gray coding |
| ERROR | CDC-BUS | `u_a2b.wbin` |  | `4-bit bus` | clk_b | 1 | multi-bit register synchronised bit by bit without Gray coding |
| ERROR | CDC-BUS | `u_b2a.rbin` |  | `4-bit bus` | clk_b | 1 | multi-bit register synchronised bit by bit without Gray coding |
| ERROR | CDC-BUS | `u_b2a.wbin` |  | `4-bit bus` | clk_a | 1 | multi-bit register synchronised bit by bit without Gray coding |
| WARN | CDC-RECONV | `en_a_q, u_a2b.wbin` | clk_a | `logic in clk_b` | clk_b | 1 | separately synchronised signals reconverge; safe only if the protocol keeps them stable relative to each other |
| WAIVED | FIFO-MEM | `u_a2b.mem` | clk_a | `u_fir.taps[0]` | clk_b | 256 | async FIFO storage read; protected by Gray pointer handshake |
| OK | SYNC2 | `busy_b_q` | clk_b | `u_busy_sync.meta` | clk_a | 1 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `en_a_q` | clk_a | `u_en_sync.meta` | clk_b | 1 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_a2b.rbin` | clk_b | `u_a2b.u_sync_r2w.meta` | clk_a | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_a2b.wbin` | clk_a | `u_a2b.u_sync_w2r.meta` | clk_b | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_b2a.rbin` | clk_a | `u_b2a.u_sync_r2w.meta` | clk_b | 4 | 2-flop synchroniser (cdc_sync) |
| OK | SYNC2 | `u_b2a.wbin` | clk_b | `u_b2a.u_sync_w2r.meta` | clk_a | 4 | 2-flop synchroniser (cdc_sync) |

Summary: 4 ERROR, 1 WARN, 1 WAIVED, 6 OK

### spi_slave (existing block; SCLK/CS_n/MOSI asynchronous)

Clock domains: clk; flops: 16; memories: 0

| Severity | Rule | Source | Src domain | Destination | Dst domain | Bits | Note |
|---|---|---|---|---|---|---|---|
| WARN | CDC-RECONV | `cs_n, mosi, sclk` | spi_async | `logic in clk` | clk | 1 | separately synchronised signals reconverge; safe only if the protocol keeps them stable relative to each other |
| WARN | CDC-RECONV | `cs_n, sclk` | spi_async | `logic in clk` | clk | 1 | separately synchronised signals reconverge; safe only if the protocol keeps them stable relative to each other |
| OK | SYNC2 | `cs_n` | spi_async | `cs_q` | clk | 1 | 2-flop synchroniser (inferred) |
| OK | SYNC2 | `mosi` | spi_async | `mosi_q` | clk | 1 | 2-flop synchroniser (inferred) |
| OK | SYNC2 | `sclk` | spi_async | `sclk_q` | clk | 1 | 2-flop synchroniser (inferred) |

Summary: 0 ERROR, 2 WARN, 0 WAIVED, 3 OK

## Notes

* The spi_slave WARN (reconvergence of the separately synchronised SCLK, CS_n and MOSI) is
  expected and safe by protocol: in SPI mode 0, MOSI is stable for half an SCLK period around
  the SCLK rising edge and the slave requires f_SCLK <= f_clk/8, so all three synchronised
  copies settle before they are combined. A commercial CDC tool would report it the same way
  and it would be waived with that justification.
* The fir_cdc_wrap WARN (the synchronised enable and the read-side FIFO flag, itself fed by
  the synchronised Gray pointer, both feed the FIR pop logic) was reviewed: enable is a
  quasi-static control that only pauses popping, independent of the data, so a one-cycle
  skew between the two only moves the pop by a cycle. The UVM tests toggle enable at random.
* Not checked here: reset-domain crossings (each domain uses rtl/cdc/reset_sync.sv), glitch
  analysis beyond 'logic before a synchroniser', and timing constraints (set_max_delay /
  set_false_path) for the synchroniser paths.
