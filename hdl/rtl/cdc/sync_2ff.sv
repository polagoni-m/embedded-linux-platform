// SPDX-License-Identifier: MIT
// Two-flop synchroniser for single-bit levels, or for a multi-bit bus whose
// value changes by at most one bit at a time (Gray-coded FIFO pointers).
// Never use it for a binary bus: the bits can resolve in different cycles.
//
// The structural CDC check (scripts/cdc_lint.py) recognises the first stage
// by the cdc_sync attribute on 'meta' and then checks that:
//   * the D input of 'meta' comes straight from a flop in the source domain
//     (no combinational logic in front of the synchroniser),
//   * 'meta' only feeds the second stage 'q'.
//
// Simulation-only metastability model (+define+CDC_META_SIM): when an input
// bit changed less than meta_window_ps before the sampling edge, the first
// stage resolves at random to the old or the new value, so the synchroniser
// latency varies between 2 and 3 destination cycles, as it does in a real
// circuit. Logic that relies on an exact latency fails under this model; a
// correct CDC design does not.
module sync_2ff #(
    parameter int WIDTH = 1,
    parameter logic [WIDTH-1:0] RESET_VAL = '0
) (
    input  logic             clk,     // destination clock
    input  logic             rst_n,   // destination-domain reset
    input  logic [WIDTH-1:0] d,       // from a flop in the source domain
    output logic [WIDTH-1:0] q
);
  (* cdc_sync = 1 *) logic [WIDTH-1:0] meta;

`ifdef CDC_META_SIM
  int unsigned meta_window_ps = 300;  // +meta_window_ps=<n> overrides
  realtime     last_change[WIDTH];
  logic [WIDTH-1:0] d_prev;
  int unsigned meta_events = 0;       // read by the testbench

  initial begin
    void'($value$plusargs("meta_window_ps=%d", meta_window_ps));
    for (int i = 0; i < WIDTH; i++) last_change[i] = -1.0e9;
    d_prev = d;
  end

  // time of the last change of each input bit
  always @(d) begin
    for (int i = 0; i < WIDTH; i++) if (d[i] !== d_prev[i]) last_change[i] = $realtime;
    d_prev = d;
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      meta <= RESET_VAL;
      q    <= RESET_VAL;
    end else begin
      for (int i = 0; i < WIDTH; i++) begin
        if (meta[i] != d[i] && ($realtime - last_change[i]) < real'(meta_window_ps)) begin
          if ($urandom_range(1, 0) == 1) meta[i] <= d[i];  // else keep the old value
          meta_events = meta_events + 1;
        end else begin
          meta[i] <= d[i];
        end
      end
      q <= meta;
    end
  end
`elsif FORMAL
  // Formal metastability model (formal/async_fifo.sby): an input bit that
  // changed in the global time step just before the sampling edge may
  // resolve to its old value (the solver chooses, per bit, through f_hold).
  // Bits that were stable resolve correctly. With Gray pointers at most one
  // bit can be in that state, so the synchronised value is the old or the
  // new pointer; with binary pointers it can be neither.
  (* gclk *) logic f_gclk;
  (* anyseq *) logic [WIDTH-1:0] f_hold;
  logic [WIDTH-1:0] f_d_q = RESET_VAL;
  logic [WIDTH-1:0] f_lag;
  always @(posedge f_gclk) f_d_q <= d;
  assign f_lag = f_hold & (d ^ f_d_q);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      meta <= RESET_VAL;
      q    <= RESET_VAL;
    end else begin
      meta <= (d & ~f_lag) | (meta & f_lag);
      q    <= meta;
    end
  end
`else
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      meta <= RESET_VAL;
      q    <= RESET_VAL;
    end else begin
      meta <= d;
      q    <= meta;
    end
  end
`endif
endmodule
