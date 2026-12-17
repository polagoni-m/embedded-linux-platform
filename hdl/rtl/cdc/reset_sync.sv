// SPDX-License-Identifier: MIT
// Reset synchroniser: asserts asynchronously, releases synchronously to clk
// (two flops), so every flop in the domain leaves reset on the same edge.
module reset_sync (
    input  logic clk,
    input  logic arst_n,   // asynchronous reset in
    output logic rst_n     // reset out, release synchronous to clk
);
  (* cdc_reset_sync = 1 *) logic r1;

  always_ff @(posedge clk or negedge arst_n) begin
    if (!arst_n) begin
      r1    <= 1'b0;
      rst_n <= 1'b0;
    end else begin
      r1    <= 1'b1;
      rst_n <= r1;
    end
  end
endmodule
