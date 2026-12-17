// SPDX-License-Identifier: MIT
// Interfaces for the UVM testbench.

// SPI pins of fpga_spi_dsp_top, plus the DUT clock (for timing reference).
interface spi_if (input logic clk);
  logic sclk = 1'b0;
  logic cs_n = 1'b1;
  logic mosi = 1'b0;
  logic miso;
  int unsigned clk_period_ps = 10000;
endinterface

// clk_a-side stream ports of fir_cdc_wrap.
interface fir_if (input logic clk_a);
  logic               enable = 1'b0;
  logic               in_valid = 1'b0;
  logic signed [15:0] in_sample = '0;
  logic               in_ready;
  logic               out_valid;
  logic signed [15:0] out_sample;
  logic               out_ready = 1'b0;
  logic               b_busy;
endinterface

// Clock and reset generator for the two FIR domains. The test sets the
// periods and the jitter before releasing reset; each half period gets a
// fresh random jitter in [-jitter_ps, +jitter_ps], so the phase between the
// two clocks wanders continuously.
interface cdc_clk_if;
  logic        clk_a = 1'b0;
  logic        clk_b = 1'b0;
  logic        arst_n = 1'b0;
  bit          running = 1'b0;
  int unsigned period_a_ps = 10000;
  int unsigned period_b_ps = 10000;
  int unsigned jitter_ps = 0;
  int unsigned edges_b = 0;

  function automatic int unsigned half_delay(int unsigned period, int unsigned jit);
    int signed j;
    j = (jit == 0) ? 0 : $signed($urandom_range(2 * jit, 0)) - $signed(jit);
    return int'(period / 2) + j;
  endfunction

  initial begin
    wait (running);
    forever begin
      #(half_delay(period_a_ps, 0));
      clk_a = ~clk_a;
    end
  end
  initial begin
    wait (running);
    #(period_b_ps / 3);  // arbitrary initial phase
    forever begin
      #(half_delay(period_b_ps, jitter_ps));
      clk_b = ~clk_b;
      edges_b++;
    end
  end
endinterface
