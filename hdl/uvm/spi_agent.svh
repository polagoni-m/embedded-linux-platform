// SPDX-License-Identifier: MIT
// SPI (mode 0) agent: sequence item, driver, monitor, agent.

// One CS frame: command byte {R/W, addr}, then 'len' data bytes, then
// optionally 'abort_bits' bits of a byte that is cut short by CS release.
class spi_item extends uvm_sequence_item;
  rand bit          is_read;
  rand bit [6:0]    addr;
  rand int unsigned len;            // data bytes after the command byte
  rand bit [7:0]    wdata[8];
  rand int unsigned half_clks;      // SCLK half period, whole DUT clk cycles
  rand int unsigned half_extra_ps;  // plus a fraction of a cycle: SCLK is async to clk
  rand int unsigned abort_bits;     // 0 = clean frame, else bits of a cut-short byte
  bit [7:0]         miso[$];        // response: MISO bytes, filled in by the driver

  constraint c_len   { len <= 8; len dist {0 := 1, 1 := 6, [2:3] := 4, [4:8] := 3}; }
  constraint c_addr  { addr dist {[0:12] :/ 75, [13:63] :/ 10, [64:127] :/ 15}; }
  constraint c_half  { half_clks inside {[4:16]};
                       half_clks dist {4 := 2, [5:6] := 3, [7:10] := 3, [11:16] := 2};
                       half_extra_ps < 10000; }
  constraint c_abort { abort_bits <= 7; abort_bits dist {0 := 9, [1:7] :/ 1}; }
  // Random traffic never writes UART_TXDATA (0x04): a UART frame makes the
  // UART status registers time dependent. The directed test covers it.
  constraint c_no_tx { foreach (wdata[i]) (!is_read && i < len) -> ((addr + 7'(i)) != 7'h04); }

  `uvm_object_utils(spi_item)
  function new(string name = "spi_item");
    super.new(name);
  endfunction

  function string convert2string();
    string s;
    s = $sformatf("%s addr=0x%02h len=%0d half=%0d clk+%0dps abort=%0d", is_read ? "RD" : "WR",
                  addr, len, half_clks, half_extra_ps, abort_bits);
    if (!is_read) for (int i = 0; i < int'(len); i++) s = {s, $sformatf(" %02h", wdata[i])};
    return s;
  endfunction
endclass

// What the monitor saw on the pins during one CS frame.
class spi_txn extends uvm_object;
  bit [7:0]    mosi[$];
  bit [7:0]    miso[$];
  int unsigned partial_bits;   // bits of a final byte cut short by CS release
  int unsigned half_clks;      // measured SCLK half period, whole clk cycles
  `uvm_object_utils(spi_txn)
  function new(string name = "spi_txn");
    super.new(name);
  endfunction
endclass

class spi_driver extends uvm_driver #(spi_item);
  `uvm_component_utils(spi_driver)
  virtual spi_if vif;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual spi_if)::get(this, "", "spi_vif", vif))
      `uvm_fatal("NOVIF", "spi_vif not set")
  endfunction

  task run_phase(uvm_phase phase);
    vif.cs_n = 1'b1;
    vif.sclk = 1'b0;
    vif.mosi = 1'b0;
    forever begin
      seq_item_port.get_next_item(req);
      drive(req);
      seq_item_port.item_done();
    end
  endtask

  task automatic shift_byte(bit [7:0] b, int unsigned nbits, int unsigned half, output bit [7:0] rx);
    rx = '0;
    for (int k = 7; k > 7 - int'(nbits); k--) begin
      vif.mosi = b[k];
      #(half);
      rx = {rx[6:0], vif.miso};   // mode 0: both sides sample on the rising edge
      vif.sclk = 1'b1;
      #(half);
      vif.sclk = 1'b0;
    end
  endtask

  task automatic drive(spi_item it);
    int unsigned half;
    bit [7:0] rx;
    bit [7:0] tx;
    half = it.half_clks * vif.clk_period_ps + it.half_extra_ps;
    it.miso.delete();
    vif.cs_n = 1'b0;
    #(half);
    shift_byte({it.is_read, it.addr}, 8, half, rx);
    it.miso.push_back(rx);
    for (int i = 0; i < int'(it.len); i++) begin
      tx = it.is_read ? 8'h00 : it.wdata[i];
      shift_byte(tx, 8, half, rx);
      it.miso.push_back(rx);
    end
    if (it.abort_bits != 0) shift_byte(8'(it.abort_bits * 37), it.abort_bits, half, rx);
    #(half);
    vif.cs_n = 1'b1;
    vif.mosi = 1'b0;
    // CS high long enough for the 2-flop synchroniser to see it
    #(8 * vif.clk_period_ps);
  endtask
endclass

class spi_monitor extends uvm_monitor;
  `uvm_component_utils(spi_monitor)
  virtual spi_if vif;
  uvm_analysis_port #(spi_txn) ap;
  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual spi_if)::get(this, "", "spi_vif", vif))
      `uvm_fatal("NOVIF", "spi_vif not set")
  endfunction

  task run_phase(uvm_phase phase);
    spi_txn t;
    bit [7:0] mo, mi;
    int unsigned bits;
    realtime t_rise1, t_rise2;
    forever begin
      @(negedge vif.cs_n);
      t = spi_txn::type_id::create("t");
      bits = 0; mo = '0; mi = '0;
      t_rise1 = 0; t_rise2 = 0;
      forever begin
        @(posedge vif.sclk or posedge vif.cs_n);
        if (vif.cs_n) break;
        mo = {mo[6:0], vif.mosi};
        mi = {mi[6:0], vif.miso};
        bits++;
        if (bits == 1) t_rise1 = $realtime;
        if (bits == 2) t_rise2 = $realtime;
        if (bits % 8 == 0) begin
          t.mosi.push_back(mo);
          t.miso.push_back(mi);
        end
      end
      t.partial_bits = bits % 8;
      t.half_clks = (t_rise2 > t_rise1) ? int'((t_rise2 - t_rise1) / 2.0) / vif.clk_period_ps : 0;
      ap.write(t);
    end
  endtask
endclass

typedef uvm_sequencer #(spi_item) spi_sequencer;

class spi_agent extends uvm_agent;
  `uvm_component_utils(spi_agent)
  spi_driver    drv;
  spi_monitor   mon;
  spi_sequencer sqr;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    mon = spi_monitor::type_id::create("mon", this);
    if (get_is_active() == UVM_ACTIVE) begin
      drv = spi_driver::type_id::create("drv", this);
      sqr = spi_sequencer::type_id::create("sqr", this);
    end
  endfunction
  function void connect_phase(uvm_phase phase);
    if (get_is_active() == UVM_ACTIVE) drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass

// ---------------- sequences ----------------
class spi_rand_seq extends uvm_sequence #(spi_item);
  `uvm_object_utils(spi_rand_seq)
  int unsigned n = 200;
  function new(string name = "spi_rand_seq");
    super.new(name);
  endfunction
  task body();
    spi_item it;
    repeat (n) begin
      it = spi_item::type_id::create("it");
      start_item(it);
      if (!it.randomize()) `uvm_fatal("RAND", "spi_item randomize failed")
      finish_item(it);
    end
  endtask
endclass

// Builds one directed frame. Returns the item so the caller can read MISO.
class spi_directed_seq extends uvm_sequence #(spi_item);
  `uvm_object_utils(spi_directed_seq)
  bit          is_read;
  bit [6:0]    addr;
  bit [7:0]    data[$];
  int unsigned rd_len = 1;
  int unsigned half_clks = 8;
  int unsigned half_extra_ps = 0;
  int unsigned abort_bits = 0;
  spi_item     rsp_item;
  function new(string name = "spi_directed_seq");
    super.new(name);
  endfunction
  task body();
    spi_item it = spi_item::type_id::create("it");
    start_item(it);
    it.is_read = is_read;
    it.addr = addr;
    it.len = is_read ? rd_len : data.size();
    foreach (data[i]) if (i < 8) it.wdata[i] = data[i];
    it.half_clks = half_clks;
    it.half_extra_ps = half_extra_ps;
    it.abort_bits = abort_bits;
    finish_item(it);
    rsp_item = it;
  endtask
endclass
