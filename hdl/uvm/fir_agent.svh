// SPDX-License-Identifier: MIT
// FIR stream agent for fir_cdc_wrap (clk_a side): sample item, driver, sink
// (random output back-pressure and enable toggling), monitor, agent.

class fir_item extends uvm_sequence_item;
  rand shortint     sample;
  rand int unsigned gap;      // idle clk_a cycles before this sample is offered
  // Full-scale negative is written -32768, not -16'sh8000: Verilator 5.054
  // evaluates -16'sh8000 in a dist as +32768 (outside shortint), so that item
  // was never chosen and random runs never produced -32768.
  constraint c_sample { sample dist { 0 := 2, 32767 := 2, -32768 := 2,
                                      [1:255] :/ 8, [-255:-1] :/ 8,
                                      [256:16383] :/ 30, [-16384:-256] :/ 30,
                                      [16384:32766] :/ 9, [-32767:-16385] :/ 9 }; }
  constraint c_gap    { gap <= 40; gap dist {0 := 40, [1:3] :/ 25, [4:20] :/ 25, [21:40] :/ 10}; }
  `uvm_object_utils(fir_item)
  function new(string name = "fir_item");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("sample=%0d gap=%0d", sample, gap);
  endfunction
endclass

// Observed by the monitor.
class fir_obs extends uvm_object;
  bit          is_output;   // 0 = sample accepted at the input, 1 = result taken at the output
  shortint     value;
  int unsigned gap;         // input: idle cycles since the previous accepted sample
  int unsigned stall;       // input: cycles in_valid waited for in_ready; output: cycles out_valid waited
  `uvm_object_utils(fir_obs)
  function new(string name = "fir_obs");
    super.new(name);
  endfunction
endclass

// Test-level configuration of the FIR side (one object per test run).
class fir_cfg extends uvm_object;
  rand int unsigned ratio_bucket;     // which cp_ratio bin this run targets
  rand int unsigned ratio_pct;        // Ta/Tb in percent
  rand int unsigned period_b_ps;
  int unsigned      period_a_ps;      // derived: Tb * ratio_pct / 100 (rounded up, even)
  rand int unsigned jitter_ps;        // on clk_b, per half period
  rand int unsigned out_ready_pct;    // probability that out_ready is high in a cycle
  rand bit          toggle_enable;    // randomly pause the clk_b side
  constraint c_ratio { ratio_bucket < 4;
                       (ratio_bucket == 0) -> ratio_pct inside {[10:49]};
                       (ratio_bucket == 1) -> ratio_pct inside {[50:99]};
                       (ratio_bucket == 2) -> ratio_pct inside {[100:199]};
                       (ratio_bucket == 3) -> ratio_pct inside {[200:1000]}; }
  // both periods between 2 ns and 100 ns
  constraint c_per   { period_b_ps inside {[2000:40000]}; period_b_ps % 2 == 0;
                       (period_b_ps * ratio_pct) inside {[200000:10000000]}; }
  constraint c_jit   { jitter_ps <= period_b_ps / 20; }
  constraint c_rdy   { out_ready_pct inside {[20:100]}; out_ready_pct dist {100 := 1, [20:99] :/ 3}; }
  `uvm_object_utils(fir_cfg)
  function new(string name = "fir_cfg");
    super.new(name);
  endfunction
  function void post_randomize();
    period_a_ps = (period_b_ps * ratio_pct + 99) / 100;
    period_a_ps += period_a_ps % 2;
  endfunction
  function int unsigned ratio_pct_actual();
    return period_a_ps * 100 / period_b_ps;
  endfunction
  function string convert2string();
    return $sformatf("Ta=%0dps Tb=%0dps (Ta/Tb=%0d%%) jitter_b=%0dps out_ready=%0d%% toggle_enable=%0d",
                     period_a_ps, period_b_ps, ratio_pct_actual(), jitter_ps, out_ready_pct, toggle_enable);
  endfunction
endclass

// Race-free timing without clocking blocks: the testbench changes DUT inputs
// on the falling edge of clk_a; DUT outputs (in_ready, out_valid, out_sample)
// only change on the rising edge, so they are read on the falling edge too.
class fir_driver extends uvm_driver #(fir_item);
  `uvm_component_utils(fir_driver)
  virtual fir_if vif;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual fir_if)::get(this, "", "fir_vif", vif))
      `uvm_fatal("NOVIF", "fir_vif not set")
  endfunction
  task run_phase(uvm_phase phase);
    bit rdy;
    vif.in_valid = 1'b0;
    @(negedge vif.clk_a);
    forever begin
      seq_item_port.get_next_item(req);
      repeat (req.gap) @(negedge vif.clk_a);
      vif.in_valid  = 1'b1;
      vif.in_sample = req.sample;
      forever begin
        rdy = vif.in_ready;       // value the DUT sees at the next rising edge
        @(negedge vif.clk_a);
        if (rdy) break;           // transferred on the rising edge just passed
      end
      vif.in_valid = 1'b0;
      seq_item_port.item_done();
    end
  endtask
endclass

// Output side: random out_ready, optional random enable toggling.
class fir_sink extends uvm_component;
  `uvm_component_utils(fir_sink)
  virtual fir_if vif;
  fir_cfg cfg;
  bit     force_ready_off;    // set by directed tests
  bit     force_enable_off;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual fir_if)::get(this, "", "fir_vif", vif))
      `uvm_fatal("NOVIF", "fir_vif not set")
    if (!uvm_config_db#(fir_cfg)::get(this, "", "fir_cfg", cfg))
      `uvm_fatal("NOCFG", "fir_cfg not set")
  endfunction
  task run_phase(uvm_phase phase);
    int unsigned en_timer = 0;
    forever begin
      @(negedge vif.clk_a);
      vif.out_ready = !force_ready_off && ($urandom_range(99, 0) < cfg.out_ready_pct);
      if (force_enable_off) vif.enable = 1'b0;
      else if (cfg.toggle_enable) begin
        if (en_timer == 0) begin
          vif.enable = ($urandom_range(99, 0) < 75);
          en_timer = $urandom_range(60, 5);
        end else en_timer--;
      end else vif.enable = 1'b1;
    end
  endtask
endclass

class fir_monitor extends uvm_monitor;
  `uvm_component_utils(fir_monitor)
  virtual fir_if vif;
  uvm_analysis_port #(fir_obs) ap;
  int unsigned n_in, n_out, n_full_cycles;
  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual fir_if)::get(this, "", "fir_vif", vif))
      `uvm_fatal("NOVIF", "fir_vif not set")
  endfunction
  task run_phase(uvm_phase phase);
    fir_obs o;
    bit rdy, ov;
    shortint os;
    int unsigned idle = 0, in_stall = 0, out_stall = 0;
    forever begin
      @(negedge vif.clk_a);
      rdy = vif.in_ready;
      ov  = vif.out_valid;
      os  = vif.out_sample;
      if (!rdy) n_full_cycles++;
      @(posedge vif.clk_a);
      if (vif.in_valid) begin
        if (rdy) begin
          o = fir_obs::type_id::create("o");
          o.is_output = 0; o.value = vif.in_sample; o.gap = idle; o.stall = in_stall;
          ap.write(o);
          n_in++;
          idle = 0; in_stall = 0;
        end else in_stall++;
      end else idle++;
      if (ov) begin
        if (vif.out_ready) begin
          o = fir_obs::type_id::create("o");
          o.is_output = 1; o.value = os; o.stall = out_stall;
          ap.write(o);
          n_out++;
          out_stall = 0;
        end else out_stall++;
      end
    end
  endtask
endclass

typedef uvm_sequencer #(fir_item) fir_sequencer;

class fir_agent extends uvm_agent;
  `uvm_component_utils(fir_agent)
  fir_driver    drv;
  fir_sink      sink;
  fir_monitor   mon;
  fir_sequencer sqr;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    mon = fir_monitor::type_id::create("mon", this);
    if (get_is_active() == UVM_ACTIVE) begin
      drv  = fir_driver::type_id::create("drv", this);
      sink = fir_sink::type_id::create("sink", this);
      sqr  = fir_sequencer::type_id::create("sqr", this);
    end
  endfunction
  function void connect_phase(uvm_phase phase);
    if (get_is_active() == UVM_ACTIVE) drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass

// ---------------- sequences ----------------
class fir_rand_seq extends uvm_sequence #(fir_item);
  `uvm_object_utils(fir_rand_seq)
  int unsigned n = 300;
  function new(string name = "fir_rand_seq");
    super.new(name);
  endfunction
  task body();
    fir_item it;
    repeat (n) begin
      it = fir_item::type_id::create("it");
      start_item(it);
      if (!it.randomize()) `uvm_fatal("RAND", "fir_item randomize failed")
      finish_item(it);
    end
  endtask
endclass

// Plays a fixed list of samples with a fixed gap.
class fir_list_seq extends uvm_sequence #(fir_item);
  `uvm_object_utils(fir_list_seq)
  shortint     samples[$];
  int unsigned gap = 0;
  function new(string name = "fir_list_seq");
    super.new(name);
  endfunction
  task body();
    fir_item it;
    foreach (samples[i]) begin
      it = fir_item::type_id::create("it");
      start_item(it);
      it.sample = samples[i];
      it.gap = gap;
      finish_item(it);
    end
  endtask
endclass
