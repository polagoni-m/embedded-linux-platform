// SPDX-License-Identifier: MIT
// Small self-checking bench for the async FIFO SVA (scripts/run_cdc.sh):
// random pushes/pops on two unrelated clocks, a data-order check, and the
// assertions in rtl/cdc/async_fifo.sv. Run once on the real RTL (no
// assertion may fire) and once on a mutant (assertions must fire), to show
// the assertions are live in Verilator.
module async_fifo_sva_tb;
  logic wclk = 0, rclk = 0, rst_n = 0;
  logic winc = 0, rinc = 0, wfull, rempty;
  logic [15:0] wdata = 0, rdata;
  int unsigned n_w = 0, n_r = 0, errors = 0;
  logic [15:0] model[$];

  always #3001 wclk = ~wclk;
  always #4999 rclk = ~rclk;

  async_fifo #(.DW(16), .AW(3)) dut (.*, .wrst_n(rst_n), .rrst_n(rst_n));

  always @(negedge wclk) begin
    if (rst_n) begin
      if (winc && !wfull_q) begin model.push_back(wdata); n_w++; end
      winc  <= ($urandom_range(99, 0) < 60);
      wdata <= 16'($urandom);
    end
  end
  logic wfull_q;
  always @(posedge wclk) wfull_q <= wfull;

  always @(posedge rclk) begin
    if (rst_n && rinc && !rempty) begin
      if (model.size() == 0 || rdata !== model[0]) errors++;
      if (model.size() != 0) void'(model.pop_front());
      n_r++;
    end
  end
  always @(negedge rclk) rinc <= ($urandom_range(99, 0) < 50);

  initial begin
    #50000 rst_n = 1;
    #20000000;
    $display("SVA_TB: pushes=%0d pops=%0d data_errors=%0d", n_w, n_r, errors);
    $finish;
  end
endmodule
