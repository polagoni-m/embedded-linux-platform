# Formal: async FIFO (SymbiYosys, Yosys 0.33, multiclock)

Both clocks are free inputs (any ratio, any phase). sync_2ff carries a formal
metastability model: a bit that changed just before the sampling edge may resolve to its old value.

| Task | What | Engine | Result | Expected |
|---|---|---|---|---|
| prove | no overflow/underflow, full/empty never hide the real state, Gray pointers one-bit steps (unbounded) | abc pdr | PASS | PASS |
| bmc | same assertions, 40 steps | abc bmc3 | PASS | PASS |
| reach_full | FIFO full is reachable (negated cover) (assertion fails in frame 16) | abc bmc3 | FAIL | FAIL |
| binptr | same proof, binary pointers synchronised (CDC_BROKEN_BINPTR) | abc pdr | PASS | info |

Notes:

* reach_full FAIL is the expected result: the assertion 'never full' is violated, so the full
  state is reachable and the proof above is not vacuous for it.
* binptr (informational, PASS): the model lets a bit resolve at most one destination cycle
  late, so a binary pointer can be captured as a mixed value it never held, but only for one
  cycle. In this FIFO each side moves its pointer at most once per cycle and a pointer only
  changes after the other side has just made room or data, so the wrong value is never acted
  on twice and the occupancy properties still hold. The metastability-injection simulation
  agrees (results/uvm/broken_binptr.md: no failures). The bug is caught by the structural check
  (cdc_lint.md, rule CDC-BUS): with binary pointers the safety depends on details (pointer step
  of one, flag timing, bit skew below one cycle) that Gray coding makes unnecessary, so the
  rule forbids it whether or not a given model fails.
