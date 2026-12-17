// SPDX-License-Identifier: MIT
// Asynchronous FIFO with Gray-code pointers (the classic two-synchroniser
// design described in C. E. Cummings, "Simulation and Synthesis Techniques
// for Asynchronous FIFO Design", SNUG 2002).
//
//   * pointers are AW+1 bits: the extra MSB tells "full" from "empty";
//   * each side keeps a binary pointer (to address the memory) and a Gray
//     copy that is registered, so it changes by exactly one bit per push/pop;
//   * only the Gray copies cross, through sync_2ff;
//   * empty is computed in the read domain, full in the write domain. Both
//     are pessimistic (a synchronised pointer is 2-3 cycles old), never wrong;
//   * read data is mem[rbin] (first-word fall-through), valid while !rempty.
//
// Deliberate bugs for the CDC checks (never defined in a normal build):
//   CDC_BROKEN_BINPTR  synchronise the binary pointers instead of the Gray
//                      copies (multi-bit bus with several bits changing).
module async_fifo #(
    parameter int DW = 16,
    parameter int AW = 3            // depth 2**AW
) (
    // write side
    input  logic          wclk,
    input  logic          wrst_n,
    input  logic          winc,
    input  logic [DW-1:0] wdata,
    output logic          wfull,
    // read side
    input  logic          rclk,
    input  logic          rrst_n,
    input  logic          rinc,
    output logic [DW-1:0] rdata,
    output logic          rempty
);
  localparam int DEPTH = 1 << AW;

  (* cdc_fifo_mem = 1 *) logic [DW-1:0] mem[DEPTH];

  logic [AW:0] wbin, rbin, wbin_next, rbin_next;
  (* cdc_gray = 1 *) logic [AW:0] wgray, rgray;
  logic [AW:0] wgray_next, rgray_next;
  logic [AW:0] wq2_rgray, rq2_wgray;   // synchronised Gray pointers
  logic        wfull_next, rempty_next;

  function automatic logic [AW:0] bin2gray(input logic [AW:0] b);
    bin2gray = b ^ (b >> 1);
  endfunction

  // ---------------- write domain ----------------
  assign wbin_next  = wbin + {{AW{1'b0}}, (winc && !wfull)};
  assign wgray_next = bin2gray(wbin_next);

  always_ff @(posedge wclk) begin
    if (winc && !wfull) mem[wbin[AW-1:0]] <= wdata;
  end

  always_ff @(posedge wclk or negedge wrst_n) begin
    if (!wrst_n) begin
      wbin  <= '0;
      wgray <= '0;
      wfull <= 1'b0;
    end else begin
      wbin  <= wbin_next;
      wgray <= wgray_next;
      wfull <= wfull_next;
    end
  end

  // ---------------- read domain ----------------
  assign rbin_next  = rbin + {{AW{1'b0}}, (rinc && !rempty)};
  assign rgray_next = bin2gray(rbin_next);
  assign rdata      = mem[rbin[AW-1:0]];

  always_ff @(posedge rclk or negedge rrst_n) begin
    if (!rrst_n) begin
      rbin   <= '0;
      rgray  <= '0;
      rempty <= 1'b1;
    end else begin
      rbin   <= rbin_next;
      rgray  <= rgray_next;
      rempty <= rempty_next;
    end
  end

  // ---------------- crossings ----------------
`ifdef CDC_BROKEN_BINPTR
  // BUG (deliberate): binary pointers through bit-wise synchronisers. When
  // several bits change at once they can be captured from different counts.
  logic [AW:0] rq2_wbin, wq2_rbin;
  sync_2ff #(.WIDTH(AW + 1)) u_sync_w2r (.clk(rclk), .rst_n(rrst_n), .d(wbin), .q(rq2_wbin));
  sync_2ff #(.WIDTH(AW + 1)) u_sync_r2w (.clk(wclk), .rst_n(wrst_n), .d(rbin), .q(wq2_rbin));
  assign rq2_wgray = bin2gray(rq2_wbin);
  assign wq2_rgray = bin2gray(wq2_rbin);
`else
  sync_2ff #(.WIDTH(AW + 1)) u_sync_w2r (.clk(rclk), .rst_n(rrst_n), .d(wgray), .q(rq2_wgray));
  sync_2ff #(.WIDTH(AW + 1)) u_sync_r2w (.clk(wclk), .rst_n(wrst_n), .d(rgray), .q(wq2_rgray));
`endif

  // full: the next write pointer equals the synchronised read pointer with
  // the two MSBs inverted (one lap ahead); empty: the pointers are equal.
  assign wfull_next  = (wgray_next == {~wq2_rgray[AW:AW-1], wq2_rgray[AW-2:0]});
  assign rempty_next = (rgray_next == rq2_wgray);

`ifndef SYNTHESIS
`ifndef FORMAL
  // ---------------- SVA (simulation, Verilator --assert) ----------------
  // A1/A2: each Gray pointer changes by at most one bit per clock of its domain.
  a_wgray_onehot: assert property (@(posedge wclk) disable iff (!wrst_n)
                                   $onehot0(wgray ^ $past(wgray)))
    else $error("async_fifo: write Gray pointer changed by more than one bit");
  a_rgray_onehot: assert property (@(posedge rclk) disable iff (!rrst_n)
                                   $onehot0(rgray ^ $past(rgray)))
    else $error("async_fifo: read Gray pointer changed by more than one bit");
  // A3/A4: a push while full / a pop while empty is ignored (pointer holds).
  a_no_overflow: assert property (@(posedge wclk) disable iff (!wrst_n)
                                  (winc && wfull) |=> (wbin == $past(wbin)))
    else $error("async_fifo: write pointer moved while full");
  a_no_underflow: assert property (@(posedge rclk) disable iff (!rrst_n)
                                   (rinc && rempty) |=> (rbin == $past(rbin)))
    else $error("async_fifo: read pointer moved while empty");
  // A5: the registered Gray copy always matches the binary pointer.
  a_wgray_match: assert property (@(posedge wclk) disable iff (!wrst_n) wgray == bin2gray(wbin));
  a_rgray_match: assert property (@(posedge rclk) disable iff (!rrst_n) rgray == bin2gray(rbin));
`endif
`endif

`ifdef FORMAL
  // ---------------- SymbiYosys (formal/async_fifo.sby, multiclock) ----------------
  // Both clocks are free inputs, so every clock ratio and phase is covered.
  (* gclk *) logic f_gclk;
  logic f_past_valid = 1'b0;
  always @(posedge f_gclk) f_past_valid <= 1'b1;

  // Reset both domains at the start, then leave reset asserted-free.
  always @(*) if (!f_past_valid) assume (!wrst_n && !rrst_n);
  always @(posedge f_gclk) if (f_past_valid && $past(wrst_n)) assume (wrst_n);
  always @(posedge f_gclk) if (f_past_valid && $past(rrst_n)) assume (rrst_n);
  // The two resets are released independently (in fir_cdc_wrap each comes
  // from its own reset_sync), so either side may leave reset first.

  logic [AW:0] f_fill;
  assign f_fill = wbin - rbin;

  always @(*) begin
    if (wrst_n && rrst_n) begin
      // F1: never more than DEPTH entries (no overflow, no underflow: an
      //     underflow would wrap f_fill to a huge value)
      assert (f_fill <= (AW + 1)'(DEPTH));
      // F2: a really full FIFO is always flagged full (full may also stay set
      //     a few read-clock edges after a pop: pessimistic, never unsafe)
      if (f_fill == (AW + 1)'(DEPTH)) assert (wfull);
      // F3: empty is never deasserted while the FIFO is really empty
      if (f_fill == '0) assert (rempty);
      // F4: Gray copies match their binary pointers
      assert (wgray == bin2gray(wbin));
      assert (rgray == bin2gray(rbin));
    end
  end

  // F5: each Gray pointer changes by at most one bit per global step
  always @(posedge f_gclk) begin
    if (f_past_valid && wrst_n && rrst_n && $past(wrst_n) && $past(rrst_n)) begin
      assert (((wgray ^ $past(wgray)) & ((wgray ^ $past(wgray)) - 1'b1)) == '0);
      assert (((rgray ^ $past(rgray)) & ((rgray ^ $past(rgray)) - 1'b1)) == '0);
    end
  end

  // Reachability (negated, ABC bmc3 reports the frame): the FIFO can fill up.
`ifdef COVER_FULL
  always @(*) if (wrst_n) assert (!wfull);
`endif
`endif
endmodule
