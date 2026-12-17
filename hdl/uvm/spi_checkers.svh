// SPDX-License-Identifier: MIT
// SPI scoreboard (register model) and functional coverage.

class spi_scoreboard extends uvm_subscriber #(spi_txn);
  `uvm_component_utils(spi_scoreboard)
  spi_reg_model model;
  int unsigned  n_frames, n_checked, n_masked, n_errors, n_writes;
  function new(string name, uvm_component parent);
    super.new(name, parent);
    model = new();
  endfunction

  function void write(spi_txn t);
    bit       is_read;
    bit [6:0] a;
    bit [7:0] exp;
    n_frames++;
    if (t.mosi.size() == 0) return;           // command byte cut short: nothing happens
    is_read = t.mosi[0][7];
    a = t.mosi[0][6:0];
    // MISO is low during the command byte
    if (t.miso[0] != 8'h00) begin
      n_errors++;
      `uvm_error("SB_SPI", $sformatf("MISO 0x%02h during the command byte, expected 0x00", t.miso[0]))
    end
    for (int i = 1; i < t.mosi.size(); i++) begin
      if (is_read) begin
        if (model.read(a, exp)) begin
          n_checked++;
          if (t.miso[i] !== exp) begin
            n_errors++;
            `uvm_error("SB_SPI", $sformatf("read 0x%02h: got 0x%02h expected 0x%02h (byte %0d, half=%0d clk)",
                                           a, t.miso[i], exp, i, t.half_clks))
          end
        end else begin
          n_masked++;
        end
      end else begin
        model.write(a, t.mosi[i]);
        n_writes++;
      end
      a = a + 7'd1;   // auto-increment, wraps 0x7F -> 0x00
    end
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SB_SPI", $sformatf("frames=%0d writes=%0d reads_checked=%0d reads_masked=%0d mismatches=%0d",
                                  n_frames, n_writes, n_checked, n_masked, n_errors), UVM_NONE)
  endfunction
endclass

class spi_coverage extends uvm_subscriber #(spi_txn);
  `uvm_component_utils(spi_coverage)

  covergroup cg_spi with function sample(bit is_read, bit [6:0] addr, int unsigned len,
                                         int unsigned half_clks, bit wrap, bit aborted);
    option.per_instance = 1;
    cp_rw: coverpoint is_read { bins write = {0}; bins read = {1}; }
    cp_addr: coverpoint addr {
      bins id          = {7'h00};
      bins version     = {7'h01};
      bins scratch     = {7'h02};
      bins ctrl        = {7'h03};
      bins uart        = {[7'h04:7'h06]};
      bins fir_in      = {[7'h07:7'h08]};
      bins fir_out     = {[7'h09:7'h0A]};
      bins fir_status  = {7'h0B};
      bins fir_count   = {7'h0C};
      bins unmapped_lo = {[7'h0D:7'h3F]};
      bins unmapped_hi = {[7'h40:7'h7F]};
    }
    cp_len: coverpoint len {
      bins cmd_only = {0};
      bins single   = {1};
      bins short_b  = {[2:3]};
      bins long_b   = {[4:8]};
    }
    cp_half: coverpoint half_clks {
      bins at_limit = {4};          // f_SCLK = f_clk / 8, the documented maximum
      bins fast     = {[5:6]};
      bins mid_rate = {[7:10]};
      bins slow     = {[11:16]};
    }
    cp_wrap: coverpoint wrap { bins no = {0}; bins yes = {1}; }        // burst crosses 0x7F -> 0x00
    cp_abort: coverpoint aborted { bins no = {0}; bins yes = {1}; }    // CS released mid-byte
    x_rw_addr: cross cp_rw, cp_addr;
    x_rw_len: cross cp_rw, cp_len;
    x_rw_half: cross cp_rw, cp_half;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_spi = new();
  endfunction

  function void write(spi_txn t);
    int unsigned len;
    bit [6:0] a;
    if (t.mosi.size() == 0) return;
    len = t.mosi.size() - 1;
    a = t.mosi[0][6:0];
    cg_spi.sample(t.mosi[0][7], a, len, t.half_clks,
                  (len > 0) && (int'(a) + int'(len) - 1 > 127), t.partial_bits != 0);
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("COV_SPI", $sformatf("cg_spi=%0.2f%% rw=%0.2f addr=%0.2f len=%0.2f half=%0.2f wrap=%0.2f abort=%0.2f x_rw_addr=%0.2f x_rw_len=%0.2f x_rw_half=%0.2f",
        cg_spi.get_inst_coverage(), cg_spi.cp_rw.get_inst_coverage(), cg_spi.cp_addr.get_inst_coverage(),
        cg_spi.cp_len.get_inst_coverage(), cg_spi.cp_half.get_inst_coverage(),
        cg_spi.cp_wrap.get_inst_coverage(), cg_spi.cp_abort.get_inst_coverage(),
        cg_spi.x_rw_addr.get_inst_coverage(), cg_spi.x_rw_len.get_inst_coverage(),
        cg_spi.x_rw_half.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
