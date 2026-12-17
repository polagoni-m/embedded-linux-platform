// SPDX-License-Identifier: MIT
// fir16 moved into its own clock domain (clk_b), fed from and drained to the
// bus domain (clk_a) through two Gray-pointer async FIFOs.
//
//   clk_a domain                     |  clk_b domain
//   in_valid/in_sample --> async_fifo u_a2b --> fir16 --+
//   enable -> en_a_q --> sync_2ff u_en_sync --> en_b    |
//   out_valid/out_sample <-- async_fifo u_b2a <---------+
//   b_busy <-- sync_2ff u_busy_sync <-- busy_b_q
//   arst_n -> reset_sync (one per domain)
//
// clk_b side flow control: a sample is popped only when the FIR is idle and
// the return FIFO is not full. fir16 handles one sample at a time, so at most
// one result is in flight and the return FIFO can never overflow.
//
// Deliberate bugs for the CDC checks (never defined in a normal build):
//   CDC_BROKEN_NOSYNC  'enable' used in clk_b with no synchroniser
//   CDC_BROKEN_COMBO   combinational logic in front of the synchroniser
//   CDC_BROKEN_BINPTR  (async_fifo.sv) binary pointers synchronised
module fir_cdc_wrap #(
    parameter int AW = 3
) (
    input  logic               clk_a,
    input  logic               clk_b,
    input  logic               arst_n,
    // clk_a domain
    input  logic               enable,      // level; 0 pauses the FIR side
    input  logic               in_valid,
    input  logic signed [15:0] in_sample,
    output logic               in_ready,
    output logic               out_valid,
    output logic signed [15:0] out_sample,
    input  logic               out_ready,
    output logic               b_busy       // clk_b "FIR busy", synchronised to clk_a
);
  logic rst_a_n, rst_b_n;
  reset_sync u_rst_a (.clk(clk_a), .arst_n(arst_n), .rst_n(rst_a_n));
  reset_sync u_rst_b (.clk(clk_b), .arst_n(arst_n), .rst_n(rst_b_n));

  // ---------------- clk_a ----------------
  logic en_a_q, a_full, a_out_empty;
  always_ff @(posedge clk_a or negedge rst_a_n) begin
    if (!rst_a_n) en_a_q <= 1'b0;
    else          en_a_q <= enable;
  end
  assign in_ready  = !a_full;
  assign out_valid = !a_out_empty;

  // ---------------- crossings ----------------
  logic en_b;
`ifdef CDC_BROKEN_NOSYNC
  assign en_b = en_a_q;  // BUG (deliberate): clk_a flop used directly in clk_b
`elsif CDC_BROKEN_COMBO
  // BUG (deliberate): AND of two clk_a flops in front of the synchroniser;
  // the gate output can glitch and the glitch can be captured.
  sync_2ff #(.WIDTH(1)) u_en_sync (.clk(clk_b), .rst_n(rst_b_n), .d(en_a_q & in_ready), .q(en_b));
`else
  sync_2ff #(.WIDTH(1)) u_en_sync (.clk(clk_b), .rst_n(rst_b_n), .d(en_a_q), .q(en_b));
`endif

  logic               b_empty, b_ret_full, fir_in_ready, fir_in_valid, fir_o_valid;
  logic signed [15:0] b_sample, fir_o_sample;

  async_fifo #(.DW(16), .AW(AW)) u_a2b (
      .wclk(clk_a), .wrst_n(rst_a_n), .winc(in_valid), .wdata(in_sample), .wfull(a_full),
      .rclk(clk_b), .rrst_n(rst_b_n), .rinc(fir_in_valid), .rdata(b_sample), .rempty(b_empty)
  );

  async_fifo #(.DW(16), .AW(AW)) u_b2a (
      .wclk(clk_b), .wrst_n(rst_b_n), .winc(fir_o_valid), .wdata(fir_o_sample), .wfull(b_ret_full),
      .rclk(clk_a), .rrst_n(rst_a_n), .rinc(out_ready && out_valid), .rdata(out_sample),
      .rempty(a_out_empty)
  );

  // ---------------- clk_b ----------------
  assign fir_in_valid = en_b && !b_empty && fir_in_ready && !b_ret_full;

  fir16 u_fir (
      .clk(clk_b), .rst_n(rst_b_n),
      .in_valid(fir_in_valid), .in_sample(b_sample), .in_ready(fir_in_ready),
      .out_valid(fir_o_valid), .out_sample(fir_o_sample)
  );

  logic busy_b_q;
  always_ff @(posedge clk_b or negedge rst_b_n) begin
    if (!rst_b_n) busy_b_q <= 1'b0;
    else          busy_b_q <= !fir_in_ready;
  end
  sync_2ff #(.WIDTH(1)) u_busy_sync (.clk(clk_a), .rst_n(rst_a_n), .d(busy_b_q), .q(b_busy));

`ifndef SYNTHESIS
  // A FIR result must never meet a full return FIFO (it cannot be stalled).
  a_no_result_drop: assert property (@(posedge clk_b) disable iff (!rst_b_n)
                                     fir_o_valid |-> !b_ret_full)
    else $error("fir_cdc_wrap: FIR result dropped (return FIFO full)");
`endif
endmodule
