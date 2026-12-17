// SPDX-License-Identifier: MIT
// UVM testbench top. Two DUTs, both always instantiated; each test drives
// the one its environment is configured for.
//   u_spi_top : fpga_spi_dsp_top (SPI register interface, UART, FIR), clk 100 MHz;
//               SCLK is generated asynchronously by the SPI agent
//   u_fir_cdc : fir_cdc_wrap (FIR in clk_b behind two async FIFOs), clk_a / clk_b
//               periods and jitter chosen per test (randomised per seed)
`include "uvm_macros.svh"
module tb_top;
  import uvm_pkg::*;
  import elp_uvm_pkg::*;

  localparam int CLK_PS = 10000;

  // ---------------- fpga_spi_dsp_top ----------------
  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #(CLK_PS / 2) clk = ~clk;

  spi_if spi_vif (.clk(clk));
  logic uart_tx, led_fir_valid;

  fpga_spi_dsp_top #(.CLKS_PER_BIT(16)) u_spi_top (
      .clk(clk), .rst_n(rst_n),
      .spi_sclk(spi_vif.sclk), .spi_cs_n(spi_vif.cs_n), .spi_mosi(spi_vif.mosi),
      .spi_miso(spi_vif.miso),
      .uart_tx(uart_tx), .uart_rx(1'b1), .led_fir_valid(led_fir_valid)
  );

  initial begin
    spi_vif.clk_period_ps = CLK_PS;
    repeat (5) @(posedge clk);
    rst_n = 1'b1;
  end

  // ---------------- fir_cdc_wrap ----------------
  cdc_clk_if clk_vif ();
  fir_if fir_vif (.clk_a(clk_vif.clk_a));

  fir_cdc_wrap #(.AW(3)) u_fir_cdc (
      .clk_a(clk_vif.clk_a), .clk_b(clk_vif.clk_b), .arst_n(clk_vif.arst_n),
      .enable(fir_vif.enable),
      .in_valid(fir_vif.in_valid), .in_sample(fir_vif.in_sample), .in_ready(fir_vif.in_ready),
      .out_valid(fir_vif.out_valid), .out_sample(fir_vif.out_sample), .out_ready(fir_vif.out_ready),
      .b_busy(fir_vif.b_busy)
  );


  initial begin
    uvm_config_db#(virtual spi_if)::set(null, "*", "spi_vif", spi_vif);
    uvm_config_db#(virtual fir_if)::set(null, "*", "fir_vif", fir_vif);
    uvm_config_db#(virtual cdc_clk_if)::set(null, "*", "clk_vif", clk_vif);
    run_test();
  end

`ifdef CDC_META_SIM
  final begin
    $display("CDC_META: metastability events injected: en=%0d busy=%0d a2b_w2r=%0d a2b_r2w=%0d b2a_w2r=%0d b2a_r2w=%0d",
             u_fir_cdc.u_en_sync.meta_events, u_fir_cdc.u_busy_sync.meta_events,
             u_fir_cdc.u_a2b.u_sync_w2r.meta_events, u_fir_cdc.u_a2b.u_sync_r2w.meta_events,
             u_fir_cdc.u_b2a.u_sync_w2r.meta_events, u_fir_cdc.u_b2a.u_sync_r2w.meta_events);
  end
`endif
endmodule
