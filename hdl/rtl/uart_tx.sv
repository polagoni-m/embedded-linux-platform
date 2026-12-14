// SPDX-License-Identifier: MIT
// 8N1 UART transmitter. One start bit, 8 data bits LSB first, one stop bit.
module uart_tx #(
    parameter int CLKS_PER_BIT = 16
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       start,     // pulse: send 'data' (ignored while busy)
    input  logic [7:0] data,
    output logic       tx,
    output logic       busy
);
  localparam int CW = $clog2(CLKS_PER_BIT);

  logic [CW-1:0] clk_cnt;
  logic [3:0]    bit_idx;   // 0 = start, 1..8 = data, 9 = stop
  logic [7:0]    shreg;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      tx      <= 1'b1;
      busy    <= 1'b0;
      clk_cnt <= '0;
      bit_idx <= '0;
      shreg   <= '0;
    end else if (!busy) begin
      tx <= 1'b1;
      if (start) begin
        busy    <= 1'b1;
        shreg   <= data;
        bit_idx <= '0;
        clk_cnt <= '0;
        tx      <= 1'b0;  // start bit
      end
    end else if (clk_cnt == CW'(CLKS_PER_BIT - 1)) begin
      clk_cnt <= '0;
      if (bit_idx == 4'd9) begin
        busy <= 1'b0;
        tx   <= 1'b1;
      end else begin
        bit_idx <= bit_idx + 4'd1;
        if (bit_idx == 4'd8) begin
          tx <= 1'b1;  // stop bit
        end else begin
          tx    <= shreg[0];
          shreg <= {1'b0, shreg[7:1]};
        end
      end
    end else begin
      clk_cnt <= clk_cnt + 1'b1;
    end
  end
endmodule
