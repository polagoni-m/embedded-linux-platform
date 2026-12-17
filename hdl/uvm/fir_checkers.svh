// SPDX-License-Identifier: MIT
// FIR scoreboard (bit-exact reference model, in-order) and functional coverage.

typedef struct {
  shortint y;
  bit      sat_pos;
  bit      sat_neg;
} fir_exp_t;

class fir_scoreboard extends uvm_subscriber #(fir_obs);
  `uvm_component_utils(fir_scoreboard)
  fir_ref_model model;
  fir_exp_t     expq[$];
  int unsigned  n_in, n_out, n_match, n_errors, n_sat;
  function new(string name, uvm_component parent);
    super.new(name, parent);
    model = new();
  endfunction

  function void write(fir_obs o);
    fir_exp_t e;
    if (!o.is_output) begin
      n_in++;
      e.y = model.push(o.value);
      e.sat_pos = model.sat_pos;
      e.sat_neg = model.sat_neg;
      expq.push_back(e);
    end else begin
      n_out++;
      if (expq.size() == 0) begin
        n_errors++;
        `uvm_error("SB_FIR", $sformatf("unexpected output %0d (no input pending)", o.value))
        return;
      end
      e = expq.pop_front();
      if (e.sat_pos || e.sat_neg) n_sat++;
      if (o.value !== e.y) begin
        n_errors++;
        `uvm_error("SB_FIR", $sformatf("output #%0d: got %0d expected %0d", n_out, o.value, e.y))
      end else n_match++;
    end
  endfunction

  function int unsigned pending();
    return expq.size();
  endfunction

  function void check_phase(uvm_phase phase);
    if (expq.size() != 0) begin
      n_errors++;
      `uvm_error("SB_FIR", $sformatf("%0d expected outputs never arrived", expq.size()))
    end
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SB_FIR", $sformatf("inputs=%0d outputs=%0d matched=%0d saturated=%0d mismatches=%0d",
                                  n_in, n_out, n_match, n_sat, n_errors), UVM_NONE)
  endfunction
endclass

class fir_coverage extends uvm_subscriber #(fir_obs);
  `uvm_component_utils(fir_coverage)
  fir_cfg       cfg;
  fir_ref_model model;   // own copy, to classify each result (saturated or not)

  covergroup cg_fir_in with function sample(shortint x, int unsigned gap, int unsigned stall,
                                            int unsigned ratio_pct);
    option.per_instance = 1;
    cp_sample: coverpoint x {
      bins zero      = {0};
      bins max_pos   = {16'sh7fff};
      bins max_neg   = {-16'sh8000};
      bins small_pos = {[1:255]};
      bins small_neg = {[-255:-1]};
      bins mid_pos   = {[256:16383]};
      bins mid_neg   = {[-16384:-256]};
      bins large_pos = {[16384:32766]};
      bins large_neg = {[-32767:-16385]};
    }
    cp_gap: coverpoint gap {
      bins back_to_back = {0};
      bins short_gap    = {[1:3]};
      bins medium_gap   = {[4:20]};
      bins long_gap     = {[21:$]};
    }
    cp_in_stall: coverpoint (stall > 0) { bins accepted_at_once = {0}; bins waited_fifo_full = {1}; }
    // clock ratio Ta/Tb in percent: a much faster, a faster, b faster, b much faster
    cp_ratio: coverpoint ratio_pct {
      bins a_2x_to_10x_faster = {[10:49]};
      bins a_up_to_2x_faster = {[50:99]};
      bins b_up_to_2x_faster = {[100:199]};
      bins b_2x_to_10x_faster = {[200:1000]};
    }
    x_ratio_gap: cross cp_ratio, cp_gap;
    x_ratio_stall: cross cp_ratio, cp_in_stall;
  endgroup

  covergroup cg_fir_out with function sample(bit sat_pos, bit sat_neg, int unsigned stall);
    option.per_instance = 1;
    cp_sat: coverpoint {sat_pos, sat_neg} {
      bins none    = {2'b00};
      bins sat_pos = {2'b10};
      bins sat_neg = {2'b01};
    }
    cp_out_stall: coverpoint stall {
      bins taken_at_once = {0};
      bins backpressured = {[1:$]};
    }
    x_sat_stall: cross cp_sat, cp_out_stall;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_fir_in = new();
    cg_fir_out = new();
    model = new();
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(fir_cfg)::get(this, "", "fir_cfg", cfg))
      `uvm_fatal("NOCFG", "fir_cfg not set")
  endfunction

  bit pend_sat_pos[$], pend_sat_neg[$];

  function void write(fir_obs o);
    if (!o.is_output) begin
      void'(model.push(o.value));
      pend_sat_pos.push_back(model.sat_pos);
      pend_sat_neg.push_back(model.sat_neg);
      cg_fir_in.sample(o.value, o.gap, o.stall, cfg.ratio_pct);
    end else if (pend_sat_pos.size() != 0) begin
      cg_fir_out.sample(pend_sat_pos.pop_front(), pend_sat_neg.pop_front(), o.stall);
    end
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("COV_FIR", $sformatf("cg_fir_in=%0.2f%% sample=%0.2f gap=%0.2f in_stall=%0.2f ratio=%0.2f x_ratio_gap=%0.2f x_ratio_stall=%0.2f | cg_fir_out=%0.2f%% sat=%0.2f out_stall=%0.2f x_sat_stall=%0.2f",
        cg_fir_in.get_inst_coverage(), cg_fir_in.cp_sample.get_inst_coverage(),
        cg_fir_in.cp_gap.get_inst_coverage(), cg_fir_in.cp_in_stall.get_inst_coverage(),
        cg_fir_in.cp_ratio.get_inst_coverage(), cg_fir_in.x_ratio_gap.get_inst_coverage(),
        cg_fir_in.x_ratio_stall.get_inst_coverage(), cg_fir_out.get_inst_coverage(),
        cg_fir_out.cp_sat.get_inst_coverage(), cg_fir_out.cp_out_stall.get_inst_coverage(),
        cg_fir_out.x_sat_stall.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
