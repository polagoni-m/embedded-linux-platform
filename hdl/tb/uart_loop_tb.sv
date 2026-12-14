// SPDX-License-Identifier: MIT
// Test wrapper: uart_tx -> uart_rx, with a way to drive the line directly
// (framing errors, glitches).
module uart_loop_tb #(
    parameter int CLKS_PER_BIT = 8
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       start,
    input  logic [7:0] data,
    input  logic       inject_en,
    input  logic       inject_val,
    output logic       busy,
    output logic       tx,
    output logic [7:0] rx_data,
    output logic       rx_valid,
    output logic       rx_frame_err
);
  logic line;
  assign line = inject_en ? inject_val : tx;
  uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (.clk, .rst_n, .start, .data, .tx, .busy);
  uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
      .clk, .rst_n, .rx(line), .data(rx_data), .valid(rx_valid), .frame_err(rx_frame_err)
  );
endmodule
