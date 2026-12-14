// SPDX-License-Identifier: MIT
// fpga-spi-dsp top level: SPI register interface to a UART and a FIR filter.
//
// Register map (7-bit address, 8-bit data; reads have no side effects):
//   0x00 ID           RO  0xA5
//   0x01 VERSION      RO  0x10
//   0x02 SCRATCH      RW
//   0x03 CTRL         RW  bit0 = UART internal loopback (TX -> RX)
//   0x04 UART_TXDATA  WO  write = queue one byte (dropped and flagged if busy)
//   0x05 UART_STATUS  RO  bit0 tx_busy, bit1 rx_valid, bit2 rx_overrun,
//                         bit3 rx_frame_err, bit4 tx_dropped
//                     W1C bits 2..4
//   0x06 UART_RXDATA  RO  last received byte; any write pops it (clears rx_valid)
//   0x07 FIR_IN_LO    RW  low byte of the next input sample
//   0x08 FIR_IN_HI    RW  high byte; the write pushes {HI,LO} into the FIR
//   0x09 FIR_OUT_LO   RO  low byte of the latest output
//   0x0A FIR_OUT_HI   RO
//   0x0B FIR_STATUS   RO  bit0 out_valid (cleared by the next push),
//                         bit1 busy, bit2 in_dropped (W1C)
//   0x0C FIR_COUNT    RO  number of outputs produced (mod 256)
//   others            RO  0x00
module fpga_spi_dsp_top #(
    parameter int CLKS_PER_BIT = 104   // 12 MHz / 115200 baud
) (
    input  logic clk,
    input  logic rst_n,
    input  logic spi_sclk,
    input  logic spi_cs_n,
    input  logic spi_mosi,
    output logic spi_miso,
    output logic uart_tx,
    input  logic uart_rx,
    output logic led_fir_valid
);
  localparam logic [7:0] ID = 8'hA5;
  localparam logic [7:0] VERSION = 8'h10;

  logic       bus_we;
  /* verilator lint_off UNUSEDSIGNAL */
  logic       bus_re;  // reads have no side effects, so the strobe is unused here
  /* verilator lint_on UNUSEDSIGNAL */
  logic [6:0] bus_addr;
  logic [7:0] bus_wdata, bus_rdata;

  spi_slave u_spi (
      .clk, .rst_n,
      .sclk(spi_sclk), .cs_n(spi_cs_n), .mosi(spi_mosi), .miso(spi_miso),
      .bus_we, .bus_re, .bus_addr, .bus_wdata, .bus_rdata
  );

  // ---------------- registers ----------------
  logic [7:0] scratch, ctrl, fir_in_lo, rx_byte, fir_count;
  logic       rx_valid, rx_overrun, rx_frame_err, tx_dropped, fir_dropped, fir_out_valid;
  logic signed [15:0] fir_out;

  // UART
  logic tx_start, tx_busy, tx_line, rx_line, rxu_valid, rxu_ferr;
  logic [7:0] rxu_data;
  assign rx_line = ctrl[0] ? tx_line : uart_rx;
  assign uart_tx = tx_line;
  assign tx_start = bus_we && bus_addr == 7'h04 && !tx_busy;

  uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
      .clk, .rst_n, .start(tx_start), .data(bus_wdata), .tx(tx_line), .busy(tx_busy)
  );
  uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
      .clk, .rst_n, .rx(rx_line), .data(rxu_data), .valid(rxu_valid), .frame_err(rxu_ferr)
  );

  // FIR
  logic fir_in_valid, fir_in_ready, fir_o_valid;
  logic signed [15:0] fir_o_sample;
  assign fir_in_valid = bus_we && bus_addr == 7'h08 && fir_in_ready;
  fir16 u_fir (
      .clk, .rst_n,
      .in_valid(fir_in_valid), .in_sample({bus_wdata, fir_in_lo}), .in_ready(fir_in_ready),
      .out_valid(fir_o_valid), .out_sample(fir_o_sample)
  );
  assign led_fir_valid = fir_out_valid;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      scratch <= '0; ctrl <= '0; fir_in_lo <= '0; rx_byte <= '0; fir_count <= '0;
      rx_valid <= 1'b0; rx_overrun <= 1'b0; rx_frame_err <= 1'b0; tx_dropped <= 1'b0;
      fir_dropped <= 1'b0; fir_out_valid <= 1'b0; fir_out <= '0;
    end else begin
      // hardware events
      if (rxu_valid) begin
        if (rx_valid) rx_overrun <= 1'b1;
        rx_byte  <= rxu_data;
        rx_valid <= 1'b1;
      end
      if (rxu_ferr) rx_frame_err <= 1'b1;
      if (fir_o_valid) begin
        fir_out       <= fir_o_sample;
        fir_out_valid <= 1'b1;
        fir_count     <= fir_count + 8'd1;
      end
      // bus writes
      if (bus_we) begin
        case (bus_addr)
          7'h02: scratch <= bus_wdata;
          7'h03: ctrl <= bus_wdata;
          7'h04: if (tx_busy) tx_dropped <= 1'b1;
          7'h05: begin
            if (bus_wdata[2]) rx_overrun <= 1'b0;
            if (bus_wdata[3]) rx_frame_err <= 1'b0;
            if (bus_wdata[4]) tx_dropped <= 1'b0;
          end
          7'h06: if (!rxu_valid) rx_valid <= 1'b0;
          7'h07: fir_in_lo <= bus_wdata;
          7'h08: begin
            if (fir_in_ready) fir_out_valid <= 1'b0;
            else fir_dropped <= 1'b1;
          end
          7'h0B: if (bus_wdata[2]) fir_dropped <= 1'b0;
          default: ;
        endcase
      end
    end
  end

  // Read mux (combinational on bus_addr; the SPI slave samples it one cycle
  // after bus_re).
  always_comb begin
    case (bus_addr)
      7'h00: bus_rdata = ID;
      7'h01: bus_rdata = VERSION;
      7'h02: bus_rdata = scratch;
      7'h03: bus_rdata = ctrl;
      7'h05: bus_rdata = {3'b0, tx_dropped, rx_frame_err, rx_overrun, rx_valid, tx_busy};
      7'h06: bus_rdata = rx_byte;
      7'h07: bus_rdata = fir_in_lo;
      7'h09: bus_rdata = fir_out[7:0];
      7'h0A: bus_rdata = fir_out[15:8];
      7'h0B: bus_rdata = {5'b0, fir_dropped, !fir_in_ready, fir_out_valid};
      7'h0C: bus_rdata = fir_count;
      default: bus_rdata = 8'h00;
    endcase
  end

  // FIR_IN_HI reads back as 0 (write-only push register); WO TXDATA reads 0.
endmodule
