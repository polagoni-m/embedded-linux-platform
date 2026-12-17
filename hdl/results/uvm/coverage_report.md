# Functional coverage (merged over all regression runs)

Source: `coverage_merged.dat` (verilator_coverage merge of every run's covergroup bins).
'Random only' merges just the `*_rand_test` runs: it shows which bins need the directed tests.

| Covergroup | Item | Bins | Hit | Coverage | Random only |
|---|---|---|---|---|---|
| cg_fir_in | cp_sample | 9 | 9 | 100.0% | 88.9% |
| cg_fir_in | cp_gap | 4 | 4 | 100.0% | 100.0% |
| cg_fir_in | cp_in_stall | 2 | 2 | 100.0% | 100.0% |
| cg_fir_in | cp_ratio | 4 | 4 | 100.0% | 100.0% |
| cg_fir_in | x_ratio_gap | 16 | 16 | 100.0% | 100.0% |
| cg_fir_in | x_ratio_stall | 8 | 8 | 100.0% | 100.0% |
| **cg_fir_in** | **all items** | | | **100.0%** | **98.1%** |
| cg_fir_out | cp_sat | 3 | 3 | 100.0% | 33.3% |
| cg_fir_out | cp_out_stall | 2 | 2 | 100.0% | 100.0% |
| cg_fir_out | x_sat_stall | 6 | 6 | 100.0% | 33.3% |
| **cg_fir_out** | **all items** | | | **100.0%** | **55.6%** |
| cg_spi | cp_rw | 2 | 2 | 100.0% | 100.0% |
| cg_spi | cp_addr | 11 | 11 | 100.0% | 100.0% |
| cg_spi | cp_len | 4 | 4 | 100.0% | 100.0% |
| cg_spi | cp_half | 4 | 4 | 100.0% | 100.0% |
| cg_spi | cp_wrap | 2 | 2 | 100.0% | 100.0% |
| cg_spi | cp_abort | 2 | 2 | 100.0% | 100.0% |
| cg_spi | x_rw_addr | 22 | 22 | 100.0% | 100.0% |
| cg_spi | x_rw_len | 8 | 8 | 100.0% | 100.0% |
| cg_spi | x_rw_half | 8 | 8 | 100.0% | 100.0% |
| **cg_spi** | **all items** | | | **100.0%** | **100.0%** |

## Summary

* `cg_fir_in`: 100.0% (random tests alone: 98.1%)
* `cg_fir_out`: 100.0% (random tests alone: 55.6%)
* `cg_spi`: 100.0% (random tests alone: 100.0%)

## Bins never hit

None: every defined bin was hit at least once.

## Bins hit only by the directed tests

* `cg_fir_in.cp_sample.max_neg`
* `cg_fir_out.cp_sat.sat_pos`
* `cg_fir_out.cp_sat.sat_neg`
* `cg_fir_out.x_sat_stall.<sat_neg,backpressured>`
* `cg_fir_out.x_sat_stall.<sat_neg,taken_at_once>`
* `cg_fir_out.x_sat_stall.<sat_pos,backpressured>`
* `cg_fir_out.x_sat_stall.<sat_pos,taken_at_once>`

## All bins

<details><summary>cg_fir_in.cp_sample</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `zero` | 263 | 131 |
| `max_pos` | 342 | 125 |
| `max_neg` | 220 | 0 |
| `small_pos` | 475 | 471 |
| `small_neg` | 478 | 478 |
| `mid_pos` | 1873 | 1797 |
| `mid_neg` | 1952 | 1850 |
| `large_pos` | 578 | 578 |
| `large_neg` | 587 | 567 |

</details>

<details><summary>cg_fir_in.cp_gap</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `back_to_back` | 2814 | 2355 |
| `short_gap` | 1812 | 1520 |
| `medium_gap` | 1472 | 1468 |
| `long_gap` | 670 | 654 |

</details>

<details><summary>cg_fir_in.cp_in_stall</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `accepted_at_once` | 1888 | 1665 |
| `waited_fifo_full` | 4880 | 4332 |

</details>

<details><summary>cg_fir_in.cp_ratio</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `a_2x_to_10x_faster` | 2098 | 2098 |
| `a_up_to_2x_faster` | 1200 | 1200 |
| `b_up_to_2x_faster` | 1499 | 1499 |
| `b_2x_to_10x_faster` | 1971 | 1200 |

</details>

<details><summary>cg_fir_in.x_ratio_gap</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `<a_2x_to_10x_faster,back_to_back>` | 819 | 819 |
| `<a_2x_to_10x_faster,long_gap>` | 231 | 231 |
| `<a_2x_to_10x_faster,medium_gap>` | 519 | 519 |
| `<a_2x_to_10x_faster,short_gap>` | 529 | 529 |
| `<a_up_to_2x_faster,back_to_back>` | 472 | 472 |
| `<a_up_to_2x_faster,long_gap>` | 125 | 125 |
| `<a_up_to_2x_faster,medium_gap>` | 305 | 305 |
| `<a_up_to_2x_faster,short_gap>` | 298 | 298 |
| `<b_2x_to_10x_faster,back_to_back>` | 928 | 469 |
| `<b_2x_to_10x_faster,long_gap>` | 139 | 123 |
| `<b_2x_to_10x_faster,medium_gap>` | 298 | 294 |
| `<b_2x_to_10x_faster,short_gap>` | 606 | 314 |
| `<b_up_to_2x_faster,back_to_back>` | 595 | 595 |
| `<b_up_to_2x_faster,long_gap>` | 175 | 175 |
| `<b_up_to_2x_faster,medium_gap>` | 350 | 350 |
| `<b_up_to_2x_faster,short_gap>` | 379 | 379 |

</details>

<details><summary>cg_fir_in.x_ratio_stall</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `<a_2x_to_10x_faster,accepted_at_once>` | 62 | 62 |
| `<a_2x_to_10x_faster,waited_fifo_full>` | 2036 | 2036 |
| `<a_up_to_2x_faster,accepted_at_once>` | 122 | 122 |
| `<a_up_to_2x_faster,waited_fifo_full>` | 1078 | 1078 |
| `<b_2x_to_10x_faster,accepted_at_once>` | 1287 | 1064 |
| `<b_2x_to_10x_faster,waited_fifo_full>` | 684 | 136 |
| `<b_up_to_2x_faster,accepted_at_once>` | 417 | 417 |
| `<b_up_to_2x_faster,waited_fifo_full>` | 1082 | 1082 |

</details>

<details><summary>cg_fir_out.cp_sat</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `none` | 6688 | 5997 |
| `sat_pos` | 40 | 0 |
| `sat_neg` | 40 | 0 |

</details>

<details><summary>cg_fir_out.cp_out_stall</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `taken_at_once` | 4426 | 3769 |
| `backpressured` | 2342 | 2228 |

</details>

<details><summary>cg_fir_out.x_sat_stall</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `<none,backpressured>` | 2316 | 2228 |
| `<none,taken_at_once>` | 4372 | 3769 |
| `<sat_neg,backpressured>` | 14 | 0 |
| `<sat_neg,taken_at_once>` | 26 | 0 |
| `<sat_pos,backpressured>` | 12 | 0 |
| `<sat_pos,taken_at_once>` | 28 | 0 |

</details>

<details><summary>cg_spi.cp_rw</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `write` | 1697 | 1634 |
| `read` | 2393 | 2366 |

</details>

<details><summary>cg_spi.cp_addr</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `id` | 227 | 226 |
| `version` | 229 | 229 |
| `scratch` | 231 | 220 |
| `ctrl` | 222 | 221 |
| `uart` | 712 | 706 |
| `fir_in` | 496 | 448 |
| `fir_out` | 495 | 477 |
| `fir_status` | 253 | 252 |
| `fir_count` | 227 | 227 |
| `unmapped_lo` | 415 | 414 |
| `unmapped_hi` | 583 | 580 |

</details>

<details><summary>cg_spi.cp_len</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `cmd_only` | 147 | 139 |
| `single` | 860 | 853 |
| `short_b` | 1177 | 1122 |
| `long_b` | 1906 | 1886 |

</details>

<details><summary>cg_spi.cp_half</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `at_limit` | 245 | 241 |
| `fast` | 857 | 781 |
| `mid_rate` | 1506 | 1497 |
| `slow` | 1482 | 1481 |

</details>

<details><summary>cg_spi.cp_wrap</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `no` | 4066 | 3978 |
| `yes` | 24 | 22 |

</details>

<details><summary>cg_spi.cp_abort</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `no` | 3682 | 3599 |
| `yes` | 408 | 401 |

</details>

<details><summary>cg_spi.x_rw_addr</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `<read,ctrl>` | 197 | 197 |
| `<read,fir_count>` | 116 | 116 |
| `<read,fir_in>` | 223 | 223 |
| `<read,fir_out>` | 250 | 232 |
| `<read,fir_status>` | 135 | 135 |
| `<read,id>` | 157 | 156 |
| `<read,scratch>` | 170 | 168 |
| `<read,uart>` | 466 | 463 |
| `<read,unmapped_hi>` | 292 | 290 |
| `<read,unmapped_lo>` | 205 | 204 |
| `<read,version>` | 182 | 182 |
| `<write,ctrl>` | 25 | 24 |
| `<write,fir_count>` | 111 | 111 |
| `<write,fir_in>` | 273 | 225 |
| `<write,fir_out>` | 245 | 245 |
| `<write,fir_status>` | 118 | 117 |
| `<write,id>` | 70 | 70 |
| `<write,scratch>` | 61 | 52 |
| `<write,uart>` | 246 | 243 |
| `<write,unmapped_hi>` | 291 | 290 |
| `<write,unmapped_lo>` | 210 | 210 |
| `<write,version>` | 47 | 47 |

</details>

<details><summary>cg_spi.x_rw_len</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `<read,cmd_only>` | 71 | 71 |
| `<read,long_b>` | 1244 | 1225 |
| `<read,short_b>` | 630 | 625 |
| `<read,single>` | 448 | 445 |
| `<write,cmd_only>` | 76 | 68 |
| `<write,long_b>` | 662 | 661 |
| `<write,short_b>` | 547 | 497 |
| `<write,single>` | 412 | 408 |

</details>

<details><summary>cg_spi.x_rw_half</summary>

| Bin | Hits (all) | Hits (random only) |
|---|---|---|
| `<read,at_limit>` | 143 | 141 |
| `<read,fast>` | 500 | 477 |
| `<read,mid_rate>` | 884 | 883 |
| `<read,slow>` | 866 | 865 |
| `<write,at_limit>` | 102 | 100 |
| `<write,fast>` | 357 | 304 |
| `<write,mid_rate>` | 622 | 614 |
| `<write,slow>` | 616 | 616 |

</details>

