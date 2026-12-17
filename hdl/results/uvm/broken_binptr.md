# Broken async FIFO (binary pointers synchronised) vs metastability injection

Same fir_rand_test, seeds 1..10, three builds/settings:

| RTL | Metastability window | Runs | FAIL |
|---|---|---|---|
| CDC_BROKEN_BINPTR | 2000 ps | 10 | 0 |
| CDC_BROKEN_BINPTR | 0 (injection off) | 10 | 0 |
| correct (Gray pointers) | 2000 ps | 10 | 0 |

Per-run lines: [broken_binptr.log](broken_binptr.log).

With a one-cycle metastability model this FIFO tolerates binary pointers (see the note in
../cdc/formal_async_fifo.md, which reaches the same result by proof); the structural check
(../cdc/cdc_lint.md, CDC-BUS) is what flags the bug. First error lines of failing runs, if any:

```
```
