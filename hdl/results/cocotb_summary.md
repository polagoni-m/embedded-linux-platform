# cocotb results (verilator)

| Bench | Passed | Tests |
|---|---|---|
| fir | 6/6 | impulse_response, step_response, random_bit_exact, saturation, sine_lowpass, valid_held_high |
| uart | 5/5 | tx_waveform, loopback_all_bytes, loopback_random, framing_error, start_glitch_rejected |
| top | 10/10 | id_and_version, scratch_write_read, burst_auto_increment, random_register_ops, cs_abort_mid_byte, max_sclk_rate, uart_loopback_via_spi, uart_error_flags, fir_via_spi, writes_to_read_only_ignored |

**Total: 21/21 passed.**

## Functional coverage (bins hit / bins, merged over tests)

| Group | Hit | Bins | % |
|---|---|---|---|
| fir.backpressure | 2 | 2 | 100.0 |
| fir.input_range | 8 | 8 | 100.0 |
| fir.output_sign | 3 | 3 | 100.0 |
| fir.saturation | 2 | 2 | 100.0 |
| spi.burst_len | 3 | 3 | 100.0 |
| spi.event | 4 | 4 | 100.0 |
| spi.read_addr | 14 | 14 | 100.0 |
| spi.write_addr | 14 | 14 | 100.0 |
| uart.byte_value | 256 | 256 | 100.0 |
| uart.event | 3 | 3 | 100.0 |
