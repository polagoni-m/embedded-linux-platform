# Formal verification (SymbiYosys, Yosys 0.33)

| Task | What | Engine | Result | Expected |
|---|---|---|---|---|
| prove | all assertions hold in every reachable state (unbounded) | abc pdr | PASS | PASS |
| bmc | no assertion fails within 40 cycles | abc bmc3 | PASS | PASS |
| reach_we | write strobe reachable (reached in frame 36) | abc bmc3 | FAIL | FAIL |
| reach_re | read strobe in data phase reachable (reached in frame 20) | abc bmc3 | FAIL | FAIL |
| reach_burst | 2-byte write burst in one CS frame reachable (reached in frame 53) | abc bmc3 | FAIL | FAIL |

reach_* tasks negate a cover target; FAIL (ABC reports the frame that reaches it) means the target is reachable, so the
proof is not vacuous for those scenarios.

## Mutation sanity checks (each must FAIL the proof)

| Mutant | Injected bug | Proof result | Expected |
|---|---|---|---|
| stuck_we | write strobe not cleared every cycle | FAIL | FAIL |
| keep_bitcnt | bit counter not reset when CS is released | FAIL | FAIL |
| shift_any | MISO shifts without an SCLK falling edge | FAIL | FAIL |
