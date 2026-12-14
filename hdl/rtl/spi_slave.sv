// SPDX-License-Identifier: MIT
// SPI mode 0 (CPOL=0, CPHA=0) slave with a byte-wide register bus.
//
// Transaction (MSB first, CS low for the whole transfer):
//   byte 0 : {R/W, addr[6:0]}    R/W = 1 read, 0 write
//   byte 1+: data; the address auto-increments after every data byte
// Reads: the register is fetched when the previous byte completes and is
// shifted out on the following SCLK falling edges, so reads must be free of
// side effects (they are, see fpga_spi_dsp_top.sv).
//
// SCLK, CS_n and MOSI are synchronised into 'clk' (2 flops), so
// f_SCLK <= f_clk / 8 is required (edge detect latency + half-period margin).
module spi_slave (
    input  logic       clk,
    input  logic       rst_n,
    // SPI pins
    input  logic       sclk,
    input  logic       cs_n,
    input  logic       mosi,
    output logic       miso,
    // register bus (all strobes are single-cycle)
    output logic       bus_we,
    output logic       bus_re,
    output logic [6:0] bus_addr,
    output logic [7:0] bus_wdata,
    input  logic [7:0] bus_rdata
);
  typedef enum logic [1:0] {S_IDLE, S_CMD, S_DATA} state_t;

  logic [2:0] sclk_q;
  logic [1:0] cs_q, mosi_q;
  logic       sclk_rise, sclk_fall, cs_active;

  state_t     state;
  logic [2:0] bit_cnt;
  logic [6:0] rx_shift;   // first 7 bits of the byte in flight
  logic [7:0] tx_shift;
  logic [7:0] rd_buf;
  logic       load_pending;
  logic       is_read;
  logic [6:0] addr;
  logic       re_d;
  logic [7:0] rx_byte;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sclk_q <= '0;
      cs_q   <= 2'b11;
      mosi_q <= '0;
    end else begin
      sclk_q <= {sclk_q[1:0], sclk};
      cs_q   <= {cs_q[0], cs_n};
      mosi_q <= {mosi_q[0], mosi};
    end
  end

  assign sclk_rise = sclk_q[1] & ~sclk_q[2];
  assign sclk_fall = ~sclk_q[1] & sclk_q[2];
  assign cs_active = ~cs_q[1];
  assign rx_byte   = {rx_shift, mosi_q[1]};
  assign miso      = cs_active & tx_shift[7];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state        <= S_IDLE;
      bit_cnt      <= '0;
      rx_shift     <= '0;
      tx_shift     <= '0;
      rd_buf       <= '0;
      load_pending <= 1'b0;
      is_read      <= 1'b0;
      addr         <= '0;
      bus_we       <= 1'b0;
      bus_re       <= 1'b0;
      bus_addr     <= '0;
      bus_wdata    <= '0;
      re_d         <= 1'b0;
    end else begin
      bus_we <= 1'b0;
      bus_re <= 1'b0;
      re_d   <= bus_re;
      if (!cs_active) begin
        // CS released: abandon any partial byte.
        state        <= S_IDLE;
        bit_cnt      <= '0;
        tx_shift     <= '0;
        load_pending <= 1'b0;
        is_read      <= 1'b0;
      end else begin
        if (state == S_IDLE) state <= S_CMD;
        if (re_d) begin
          rd_buf       <= bus_rdata;
          load_pending <= 1'b1;
        end
        if (sclk_rise && state != S_IDLE) begin
          rx_shift <= rx_byte[6:0];
          bit_cnt  <= bit_cnt + 3'd1;
          if (bit_cnt == 3'd7) begin
            if (state == S_CMD) begin
              state   <= S_DATA;
              is_read <= rx_byte[7];
              addr    <= rx_byte[6:0];
              if (rx_byte[7]) begin
                bus_re   <= 1'b1;
                bus_addr <= rx_byte[6:0];
              end
            end else if (is_read) begin
              addr     <= addr + 7'd1;
              bus_re   <= 1'b1;
              bus_addr <= addr + 7'd1;
            end else begin
              addr      <= addr + 7'd1;
              bus_we    <= 1'b1;
              bus_addr  <= addr;
              bus_wdata <= rx_byte;
            end
          end
        end
        if (sclk_fall && state != S_IDLE) begin
          if (load_pending) begin
            tx_shift     <= rd_buf;
            load_pending <= 1'b0;
          end else begin
            tx_shift <= {tx_shift[6:0], 1'b0};
          end
        end
      end
    end
  end

`ifdef FORMAL
  // Properties are checked by formal/spi_slave.sby (SymbiYosys, k-induction).
  logic f_past_valid = 1'b0;
  always_ff @(posedge clk) f_past_valid <= 1'b1;

  // Start in reset.
  always_comb if (!f_past_valid) assume (!rst_n);

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n && $past(rst_n)) begin
      // P1: never a read and a write strobe at the same time
      assert (!(bus_we && bus_re));
      // P2: strobes are single-cycle pulses
      if ($past(bus_we)) assert (!bus_we);
      if ($past(bus_re)) assert (!bus_re);
      // P3: a write strobe only for a write transaction in the data phase
      if (bus_we) assert ($past(state) == S_DATA && !$past(is_read));
      // P4: a read strobe only for a read command / read data phase
      if (bus_re) assert (is_read);
      // P5: CS inactive -> FSM back to idle with an empty bit counter next cycle
      if (!$past(cs_active)) begin
        assert (state == S_IDLE);
        assert (bit_cnt == 3'd0);
        assert (!bus_we && !bus_re);
        assert (!load_pending);
      end
      // P6: the bit counter only moves on an SCLK rising edge (or CS release)
      if ($past(cs_active) && !$past(sclk_rise)) assert (bit_cnt == $past(bit_cnt));
      // P7: MISO is driven low while CS is inactive
      if (!cs_active) assert (!miso);
      // P8: MISO only changes on an SCLK falling edge or CS change
      if ($past(cs_active) && cs_active && !$past(sclk_fall)) assert (miso == $past(miso));
    end
    // Invariants that make the induction step go through.
    if (rst_n) begin
      assert (state != 2'b11);
      if (state == S_IDLE) assert (bit_cnt == 3'd0);
      if (state != S_DATA) assert (!is_read);
    end
  end

  // Reachability: a write and a read strobe, and a burst of two writes.
  logic [1:0] f_writes = '0;
  always_ff @(posedge clk) begin
    if (!rst_n || !cs_active) f_writes <= '0;
    else if (bus_we && f_writes != 2'd3) f_writes <= f_writes + 2'd1;
    if (rst_n) begin
`ifdef COVER_ID
      // Reachability as a negated assertion, so an ABC BMC engine can find
      // the trace (formal/spi_slave.sby, reach_* tasks: FAIL = reached).
      if (`COVER_ID == 0) assert (!bus_we);
      if (`COVER_ID == 1) assert (!(bus_re && state == S_DATA));
      if (`COVER_ID == 2) assert (f_writes != 2'd2);
`else
      cover (bus_we);
      cover (bus_re && state == S_DATA);
      cover (f_writes == 2'd2);
`endif
    end
  end
`endif
endmodule
