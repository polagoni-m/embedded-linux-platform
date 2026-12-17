# UVM regression

* Simulator: Verilator 5.054 2026-11-01
* UVM: Accellera uvm-core 2020.3.1 (SystemVerilog, compiled with +define+UVM_NO_DPI)
* Build: 92 s on 12 threads; seeds 1..20 for the random tests
* Runs: 45, PASS 45, FAIL 0
* Metastability injection (+define+CDC_META_SIM) is on in every run (window 300 ps)
* Totals: SPI 4090 frames, 5747 register writes, 9527 reads checked, 0 mismatches; FIR 6768 samples, 6768 outputs matched bit-exact (80 saturated), 0 mismatches; 1044 metastability events injected

| Test | Seed | Result | Wall | Clocks / config | Scoreboard | Metastability events (per synchroniser) |
|---|---|---|---|---|---|---|
| spi_rand_test | 1 | PASS | 4.6s | clk 100 MHz | frames=200 writes=274 reads_checked=415 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 1 | PASS | 2.6s | Ta=56276ps Tb=19472ps (Ta/Tb=289%) jitter_b=959ps out_ready=91% toggle_enable=0 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=0 a2b_w2r=8 a2b_r2w=1 b2a_w2r=1 b2a_r2w=6 |
| spi_rand_test | 2 | PASS | 4.4s | clk 100 MHz | frames=200 writes=290 reads_checked=523 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 2 | PASS | 2.5s | Ta=78148ps Tb=19488ps (Ta/Tb=401%) jitter_b=374ps out_ready=39% toggle_enable=1 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=0 a2b_w2r=12 a2b_r2w=0 b2a_w2r=2 b2a_r2w=8 |
| spi_rand_test | 3 | PASS | 4.3s | clk 100 MHz | frames=200 writes=260 reads_checked=497 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 3 | PASS | 2.6s | Ta=17606ps Tb=20712ps (Ta/Tb=85%) jitter_b=1034ps out_ready=60% toggle_enable=1 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=2 busy=12 a2b_w2r=10 a2b_r2w=8 b2a_w2r=9 b2a_r2w=7 |
| spi_rand_test | 4 | PASS | 5.4s | clk 100 MHz | frames=200 writes=300 reads_checked=390 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 4 | PASS | 2.9s | Ta=4342ps Tb=4096ps (Ta/Tb=106%) jitter_b=66ps out_ready=71% toggle_enable=1 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=4 busy=24 a2b_w2r=23 a2b_r2w=22 b2a_w2r=21 b2a_r2w=22 |
| spi_rand_test | 5 | PASS | 4.5s | clk 100 MHz | frames=200 writes=286 reads_checked=453 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 5 | PASS | 2.7s | Ta=2080ps Tb=2000ps (Ta/Tb=104%) jitter_b=12ps out_ready=70% toggle_enable=1 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=15 busy=70 a2b_w2r=44 a2b_r2w=51 b2a_w2r=49 b2a_r2w=39 |
| spi_rand_test | 6 | PASS | 4.6s | clk 100 MHz | frames=200 writes=271 reads_checked=494 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 6 | PASS | 2.9s | Ta=43828ps Tb=34240ps (Ta/Tb=128%) jitter_b=1712ps out_ready=30% toggle_enable=0 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=1 a2b_w2r=2 a2b_r2w=1 b2a_w2r=4 b2a_r2w=2 |
| spi_rand_test | 7 | PASS | 4.6s | clk 100 MHz | frames=200 writes=261 reads_checked=485 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 7 | PASS | 2.7s | Ta=8254ps Tb=8336ps (Ta/Tb=99%) jitter_b=390ps out_ready=100% toggle_enable=0 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=10 a2b_w2r=9 a2b_r2w=7 b2a_w2r=9 b2a_r2w=8 |
| spi_rand_test | 8 | PASS | 5.3s | clk 100 MHz | frames=200 writes=270 reads_checked=480 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 8 | PASS | 2.8s | Ta=21594ps Tb=38560ps (Ta/Tb=56%) jitter_b=543ps out_ready=100% toggle_enable=0 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=7 a2b_w2r=5 a2b_r2w=4 b2a_w2r=3 b2a_r2w=4 |
| spi_rand_test | 9 | PASS | 4.4s | clk 100 MHz | frames=200 writes=255 reads_checked=479 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 9 | PASS | 2.8s | Ta=52654ps Tb=39888ps (Ta/Tb=132%) jitter_b=1923ps out_ready=100% toggle_enable=1 | inputs=299 outputs=299 matched=299 saturated=0 mismatches=0 | en=0 busy=1 a2b_w2r=4 a2b_r2w=1 b2a_w2r=2 b2a_r2w=3 |
| spi_rand_test | 10 | PASS | 4.4s | clk 100 MHz | frames=200 writes=314 reads_checked=439 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 10 | PASS | 2.5s | Ta=89512ps Tb=15984ps (Ta/Tb=560%) jitter_b=783ps out_ready=26% toggle_enable=1 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=1 busy=0 a2b_w2r=11 a2b_r2w=0 b2a_w2r=4 b2a_r2w=9 |
| spi_rand_test | 11 | PASS | 4.4s | clk 100 MHz | frames=200 writes=249 reads_checked=504 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 11 | PASS | 2.9s | Ta=7282ps Tb=34672ps (Ta/Tb=21%) jitter_b=362ps out_ready=53% toggle_enable=1 | inputs=299 outputs=299 matched=299 saturated=0 mismatches=0 | en=3 busy=31 a2b_w2r=0 a2b_r2w=16 b2a_w2r=15 b2a_r2w=4 |
| spi_rand_test | 12 | PASS | 4.3s | clk 100 MHz | frames=200 writes=262 reads_checked=503 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 12 | PASS | 3.6s | Ta=13196ps Tb=39984ps (Ta/Tb=33%) jitter_b=287ps out_ready=73% toggle_enable=0 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=6 a2b_w2r=5 a2b_r2w=4 b2a_w2r=9 b2a_r2w=2 |
| spi_rand_test | 13 | PASS | 4.8s | clk 100 MHz | frames=200 writes=325 reads_checked=439 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 13 | PASS | 2.9s | Ta=8894ps Tb=25408ps (Ta/Tb=35%) jitter_b=641ps out_ready=67% toggle_enable=0 | inputs=299 outputs=299 matched=299 saturated=0 mismatches=0 | en=0 busy=25 a2b_w2r=0 a2b_r2w=13 b2a_w2r=12 b2a_r2w=1 |
| spi_rand_test | 14 | PASS | 4.6s | clk 100 MHz | frames=200 writes=308 reads_checked=440 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 14 | PASS | 2.8s | Ta=8746ps Tb=17848ps (Ta/Tb=49%) jitter_b=815ps out_ready=54% toggle_enable=1 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=4 busy=22 a2b_w2r=5 a2b_r2w=11 b2a_w2r=9 b2a_r2w=3 |
| spi_rand_test | 15 | PASS | 4.3s | clk 100 MHz | frames=200 writes=300 reads_checked=456 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 15 | PASS | 2.8s | Ta=21168ps Tb=39936ps (Ta/Tb=53%) jitter_b=1291ps out_ready=100% toggle_enable=1 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=9 a2b_w2r=6 a2b_r2w=4 b2a_w2r=6 b2a_r2w=6 |
| spi_rand_test | 16 | PASS | 4.6s | clk 100 MHz | frames=200 writes=272 reads_checked=490 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 16 | PASS | 3.1s | Ta=12782ps Tb=39938ps (Ta/Tb=32%) jitter_b=228ps out_ready=23% toggle_enable=1 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=14 a2b_w2r=4 a2b_r2w=8 b2a_w2r=5 b2a_r2w=2 |
| spi_rand_test | 17 | PASS | 5.6s | clk 100 MHz | frames=200 writes=303 reads_checked=520 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 17 | PASS | 3.0s | Ta=18700ps Tb=38958ps (Ta/Tb=48%) jitter_b=1037ps out_ready=89% toggle_enable=1 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=10 a2b_w2r=0 a2b_r2w=7 b2a_w2r=6 b2a_r2w=1 |
| spi_rand_test | 18 | PASS | 4.7s | clk 100 MHz | frames=200 writes=310 reads_checked=467 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 18 | PASS | 2.8s | Ta=60488ps Tb=34368ps (Ta/Tb=176%) jitter_b=1537ps out_ready=36% toggle_enable=1 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=3 a2b_w2r=4 a2b_r2w=2 b2a_w2r=0 b2a_r2w=3 |
| spi_rand_test | 19 | PASS | 4.3s | clk 100 MHz | frames=200 writes=221 reads_checked=520 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 19 | PASS | 2.8s | Ta=11920ps Tb=37248ps (Ta/Tb=32%) jitter_b=1739ps out_ready=44% toggle_enable=0 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=18 a2b_w2r=6 a2b_r2w=7 b2a_w2r=6 b2a_r2w=0 |
| spi_rand_test | 20 | PASS | 4.7s | clk 100 MHz | frames=200 writes=306 reads_checked=440 reads_masked=0 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |
| fir_rand_test | 20 | PASS | 2.7s | Ta=82302ps Tb=32024ps (Ta/Tb=257%) jitter_b=1414ps out_ready=37% toggle_enable=0 | inputs=300 outputs=300 matched=300 saturated=0 mismatches=0 | en=0 busy=1 a2b_w2r=0 a2b_r2w=1 b2a_w2r=1 b2a_r2w=1 |
| fir_corner_test | 1 | PASS | 0.3s | Ta=72726ps Tb=34304ps (Ta/Tb=212%) jitter_b=1695ps out_ready=100% toggle_enable=0 | inputs=193 outputs=193 matched=193 saturated=20 mismatches=0 | en=0 busy=1 a2b_w2r=2 a2b_r2w=1 b2a_w2r=1 b2a_r2w=4 |
| fir_corner_test | 2 | PASS | 0.2s | Ta=50136ps Tb=9792ps (Ta/Tb=512%) jitter_b=187ps out_ready=100% toggle_enable=0 | inputs=192 outputs=192 matched=192 saturated=20 mismatches=0 | en=0 busy=4 a2b_w2r=5 a2b_r2w=4 b2a_w2r=1 b2a_r2w=2 |
| fir_corner_test | 3 | PASS | 0.2s | Ta=30850ps Tb=10352ps (Ta/Tb=298%) jitter_b=516ps out_ready=100% toggle_enable=0 | inputs=193 outputs=193 matched=193 saturated=20 mismatches=0 | en=0 busy=1 a2b_w2r=8 a2b_r2w=1 b2a_w2r=2 b2a_r2w=8 |
| fir_corner_test | 4 | PASS | 0.2s | Ta=10630ps Tb=2072ps (Ta/Tb=513%) jitter_b=33ps out_ready=100% toggle_enable=0 | inputs=193 outputs=193 matched=193 saturated=20 mismatches=0 | en=0 busy=5 a2b_w2r=30 a2b_r2w=4 b2a_w2r=3 b2a_r2w=34 |
| spi_corner_test | 1 | PASS | 0.2s | clk 100 MHz | frames=90 writes=110 reads_checked=93 reads_masked=5 mismatches=0 | en=0 busy=0 a2b_w2r=0 a2b_r2w=0 b2a_w2r=0 b2a_r2w=0 |

Functional coverage: [coverage_report.md](coverage_report.md)
