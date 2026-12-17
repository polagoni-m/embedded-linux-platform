// SPDX-License-Identifier: MIT
// Environment and tests.

class elp_env extends uvm_env;
  `uvm_component_utils(elp_env)
  bit            has_spi, has_fir;
  spi_agent      spi_agt;
  spi_scoreboard spi_sb;
  spi_coverage   spi_cov;
  fir_agent      fir_agt;
  fir_scoreboard fir_sb;
  fir_coverage   fir_cov;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    void'(uvm_config_db#(bit)::get(this, "", "has_spi", has_spi));
    void'(uvm_config_db#(bit)::get(this, "", "has_fir", has_fir));
    if (has_spi) begin
      spi_agt = spi_agent::type_id::create("spi_agt", this);
      spi_sb  = spi_scoreboard::type_id::create("spi_sb", this);
      spi_cov = spi_coverage::type_id::create("spi_cov", this);
    end
    if (has_fir) begin
      fir_agt = fir_agent::type_id::create("fir_agt", this);
      fir_sb  = fir_scoreboard::type_id::create("fir_sb", this);
      fir_cov = fir_coverage::type_id::create("fir_cov", this);
    end
  endfunction
  function void connect_phase(uvm_phase phase);
    if (has_spi) begin
      spi_agt.mon.ap.connect(spi_sb.analysis_export);
      spi_agt.mon.ap.connect(spi_cov.analysis_export);
    end
    if (has_fir) begin
      fir_agt.mon.ap.connect(fir_sb.analysis_export);
      fir_agt.mon.ap.connect(fir_cov.analysis_export);
    end
  endfunction
endclass

class elp_base_test extends uvm_test;
  `uvm_component_utils(elp_base_test)
  elp_env env;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    env = elp_env::type_id::create("env", this);
    uvm_top.set_timeout(200ms, 0);
  endfunction
  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int unsigned errs = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (errs == 0) `uvm_info("RESULT", "** TEST PASSED **", UVM_NONE)
    else `uvm_info("RESULT", $sformatf("** TEST FAILED ** (%0d errors)", errs), UVM_NONE)
  endfunction
endclass

// ======================= SPI register interface =======================
class spi_base_test extends elp_base_test;
  `uvm_component_utils(spi_base_test)
  virtual spi_if vif;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    uvm_config_db#(bit)::set(this, "env", "has_spi", 1);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual spi_if)::get(this, "", "spi_vif", vif))
      `uvm_fatal("NOVIF", "spi_vif not set")
  endfunction
  task wait_reset();
    #(20 * vif.clk_period_ps);
  endtask
endclass

class spi_rand_test extends spi_base_test;
  `uvm_component_utils(spi_rand_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task run_phase(uvm_phase phase);
    spi_rand_seq seq = spi_rand_seq::type_id::create("seq");
    phase.raise_objection(this);
    void'($value$plusargs("n_items=%d", seq.n));
    wait_reset();
    seq.start(env.spi_agt.sqr);
    phase.drop_objection(this);
  endtask
endclass

// Directed corner cases. Each read is also checked by the scoreboard; the
// test checks a few values inline as well (UART loopback, which the
// scoreboard does not predict).
class spi_corner_test extends spi_base_test;
  `uvm_component_utils(spi_corner_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task automatic xfer(bit is_read, bit [6:0] addr, bit [7:0] data[$], int unsigned rd_len,
                      int unsigned half_clks, int unsigned abort_bits, output bit [7:0] miso[$]);
    spi_directed_seq s = spi_directed_seq::type_id::create("s");
    s.is_read = is_read; s.addr = addr; s.data = data; s.rd_len = rd_len;
    s.half_clks = half_clks; s.half_extra_ps = 0; s.abort_bits = abort_bits;
    s.start(env.spi_agt.sqr);
    miso = s.rsp_item.miso;
  endtask

  task automatic expect_byte(string what, bit [7:0] got, bit [7:0] exp);
    if (got !== exp) `uvm_error("CORNER", $sformatf("%s: got 0x%02h expected 0x%02h", what, got, exp))
    else `uvm_info("CORNER", $sformatf("%s: 0x%02h ok", what, got), UVM_LOW)
  endtask

  task run_phase(uvm_phase phase);
    bit [7:0] m[$];
    bit [7:0] none[$];
    shortint  pat[16];
    phase.raise_objection(this);
    wait_reset();
    // 1. SCLK exactly at the documented limit f_clk/8 (half period = 4 clk, in phase)
    xfer(1, 7'h00, none, 2, 4, 0, m);
    expect_byte("ID at f_clk/8", m[1], 8'hA5);
    expect_byte("VERSION at f_clk/8", m[2], 8'h10);
    xfer(0, 7'h02, '{8'h3C}, 0, 4, 0, m);
    xfer(1, 7'h02, none, 1, 4, 0, m);
    expect_byte("SCRATCH write/read at f_clk/8", m[1], 8'h3C);
    // 2. CS released in the middle of the data byte: the partial byte is dropped
    for (int b = 1; b <= 7; b++) xfer(0, 7'h02, none, 0, 8, b, m);
    xfer(1, 7'h02, none, 1, 8, 0, m);
    expect_byte("SCRATCH after aborted writes", m[1], 8'h3C);
    // 3. CS released in the middle of the command byte
    xfer(0, 7'h02, none, 0, 8, 0, m);
    // 4. write burst wrapping 0x7E -> 0x7F -> 0x00 -> 0x01 -> 0x02 (SCRATCH) -> 0x03 (CTRL)
    xfer(0, 7'h7E, '{8'h11, 8'h22, 8'h33, 8'h44, 8'h55, 8'h06}, 0, 6, 0, m);
    xfer(1, 7'h7F, none, 5, 6, 0, m);     // read burst wrapping too
    expect_byte("0x7F", m[1], 8'h00);
    expect_byte("ID after wrap", m[2], 8'hA5);
    expect_byte("SCRATCH via wrapped burst", m[4], 8'h55);
    expect_byte("CTRL via wrapped burst", m[5], 8'h06);
    // 5. unmapped space reads zero
    xfer(1, 7'h40, none, 8, 16, 0, m);
    xfer(1, 7'h0D, none, 8, 5, 0, m);
    // 6. FIR through the register interface: impulse, then a pattern that
    //    saturates the output in both directions
    for (int i = 0; i < 16; i++) pat[i] = (i == 0) ? 16'sh7fff : 16'sh0000;
    foreach (pat[i]) begin
      xfer(0, 7'h07, '{pat[i][7:0], pat[i][15:8]}, 0, 5, 0, m);
      xfer(1, 7'h09, none, 4, 5, 0, m);
    end
    for (int s = 0; s < 2; s++) begin
      for (int i = 0; i < 16; i++) begin
        // taps[k] = x[n-k]; push oldest first, so sample i lands in tap 15-i
        bit pos_coef = (fir_coeff(4'(15 - i)) > 0);
        pat[i] = ((pos_coef ? 1 : 0) ^ s) ? 16'sh7fff : -16'sh8000;
      end
      foreach (pat[i]) xfer(0, 7'h07, '{pat[i][7:0], pat[i][15:8]}, 0, 5, 0, m);
      xfer(1, 7'h09, none, 2, 5, 0, m);
      expect_byte(s ? "FIR_OUT_HI negative saturation" : "FIR_OUT_HI positive saturation",
                  m[2], s ? 8'h80 : 8'h7F);
    end
    // W1C on FIR_STATUS (in_dropped is never set over SPI; the write is harmless)
    xfer(0, 7'h0B, '{8'h04}, 0, 6, 0, m);
    // 7. UART internal loopback: CTRL bit0, send 0x5A, wait one frame, read it back
    xfer(0, 7'h03, '{8'h01}, 0, 6, 0, m);
    xfer(0, 7'h04, '{8'h5A}, 0, 6, 0, m);
    #(12 * 16 * vif.clk_period_ps);       // 10 bits at CLKS_PER_BIT = 16, plus margin
    xfer(1, 7'h05, none, 2, 6, 0, m);
    expect_byte("UART_STATUS after loopback (rx_valid)", m[1], 8'h02);
    expect_byte("UART_RXDATA", m[2], 8'h5A);
    // a second byte while RX still holds the first: rx_overrun is set
    xfer(0, 7'h04, '{8'hC3, 8'h00}, 0, 4, 0, m);   // 0x04 then 0x05 (W1C 0: no-op)
    #(12 * 16 * vif.clk_period_ps);
    xfer(1, 7'h05, none, 2, 6, 0, m);
    expect_byte("UART_STATUS (rx_valid|overrun)", m[1], 8'h06);
    expect_byte("UART_RXDATA second byte", m[2], 8'hC3);
    xfer(0, 7'h05, '{8'h1C, 8'h00}, 0, 6, 0, m);   // W1C all sticky bits, then pop RX
    xfer(1, 7'h05, none, 1, 6, 0, m);
    expect_byte("UART_STATUS after W1C + pop", m[1], 8'h00);
    phase.drop_objection(this);
  endtask
endclass

// ======================= FIR behind the CDC wrapper =======================
class fir_base_test extends elp_base_test;
  `uvm_component_utils(fir_base_test)
  fir_cfg cfg;
  virtual cdc_clk_if clk_vif;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  // Tests can constrain the configuration by overriding this.
  virtual function void make_cfg();
    if (!cfg.randomize()) `uvm_fatal("RAND", "fir_cfg randomize failed")
  endfunction
  function void build_phase(uvm_phase phase);
    uvm_config_db#(bit)::set(this, "env", "has_fir", 1);
    cfg = fir_cfg::type_id::create("cfg");
    make_cfg();
    uvm_config_db#(fir_cfg)::set(this, "*", "fir_cfg", cfg);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual cdc_clk_if)::get(this, "", "clk_vif", clk_vif))
      `uvm_fatal("NOVIF", "clk_vif not set")
  endfunction
  task start_clocks();
    `uvm_info("CFG", cfg.convert2string(), UVM_NONE)
    clk_vif.period_a_ps = cfg.period_a_ps;
    clk_vif.period_b_ps = cfg.period_b_ps;
    clk_vif.jitter_ps = cfg.jitter_ps;
    clk_vif.running = 1'b1;
    #(4 * (cfg.period_a_ps + cfg.period_b_ps));
    clk_vif.arst_n = 1'b1;
    #(6 * (cfg.period_a_ps + cfg.period_b_ps));
  endtask
  task drain();
    int unsigned guard = 0;
    while (env.fir_sb.pending() != 0 && guard < 200000) begin
      #(cfg.period_a_ps);
      guard++;
    end
    #(10 * (cfg.period_a_ps + cfg.period_b_ps));
  endtask
endclass

class fir_rand_test extends fir_base_test;
  `uvm_component_utils(fir_rand_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task run_phase(uvm_phase phase);
    fir_rand_seq seq = fir_rand_seq::type_id::create("seq");
    phase.raise_objection(this);
    void'($value$plusargs("n_items=%d", seq.n));
    start_clocks();
    seq.start(env.fir_agt.sqr);
    drain();
    phase.drop_objection(this);
  endtask
endclass

class fir_corner_test extends fir_base_test;
  `uvm_component_utils(fir_corner_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void make_cfg();
    if (!cfg.randomize() with { out_ready_pct == 100; toggle_enable == 0; })
      `uvm_fatal("RAND", "fir_cfg randomize failed")
  endfunction

  task play(shortint s[$], int unsigned gap);
    fir_list_seq seq = fir_list_seq::type_id::create("seq");
    seq.samples = s;
    seq.gap = gap;
    seq.start(env.fir_agt.sqr);
  endtask

  task run_phase(uvm_phase phase);
    shortint s[$];
    phase.raise_objection(this);
    start_clocks();
    // 1. impulses at both extremes (the response is the coefficient set)
    s = {16'sh7fff};
    repeat (16) s.push_back(0);
    s.push_back(-16'sh8000);
    repeat (16) s.push_back(0);
    play(s, 0);
    // 2. sign-matched extremes: |sum c[k]| > 1.0, so the output saturates;
    //    both polarities, first with the output taken at once, then with the
    //    output taken only 25% of the cycles (saturated results wait)
    for (int bp = 0; bp < 2; bp++) begin
      for (int pol = 0; pol < 2; pol++) begin
        s.delete();
        for (int i = 0; i < 16; i++)
          s.push_back(((fir_coeff(4'(15 - i)) > 0) ^ (pol == 1)) ? 16'sh7fff : -16'sh8000);
        repeat (3) s.push_back(s[15]);
        cfg.out_ready_pct = (bp == 1) ? 25 : 100;   // read by fir_sink every cycle
        play(s, 1);
        #(100 * (cfg.period_a_ps + cfg.period_b_ps));
      end
    end
    cfg.out_ready_pct = 100;
    // 3. full back-pressure: output not taken, both FIFOs fill, in_ready drops
    env.fir_agt.sink.force_ready_off = 1;
    s.delete();
    for (int i = 0; i < 40; i++) s.push_back(shortint'(i * 811 - 16000));
    fork
      play(s, 0);
      begin
        #(400 * (cfg.period_a_ps + cfg.period_b_ps));
        env.fir_agt.sink.force_ready_off = 0;
      end
    join
    // 4. FIR side paused through the synchronised enable, input FIFO fills
    env.fir_agt.sink.force_enable_off = 1;
    s.delete();
    for (int i = 0; i < 12; i++) s.push_back(shortint'(-i * 2500));
    fork
      play(s, 0);
      begin
        #(300 * (cfg.period_a_ps + cfg.period_b_ps));
        env.fir_agt.sink.force_enable_off = 0;
      end
    join
    // 5. Nyquist-rate alternation at full scale, back to back
    s.delete();
    for (int i = 0; i < 32; i++) s.push_back(i[0] ? -16'sh8000 : 16'sh7fff);
    play(s, 0);
    drain();
    phase.drop_objection(this);
  endtask
endclass
