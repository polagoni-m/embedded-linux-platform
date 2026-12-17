// SPDX-License-Identifier: MIT
// Reference models (untimed, transaction level).

// Bit-exact FIR model: y = sat16((sum_k x[n-k]*c[k] + 2^14) >>> 15),
// coefficients from the same generated rtl/fir_coeffs.svh as the RTL.
class fir_ref_model;
  shortint taps[16];
  // result of the last push
  bit      sat_pos, sat_neg;

  function new();
    reset();
  endfunction

  function void reset();
    foreach (taps[i]) taps[i] = 0;
  endfunction

  function shortint push(shortint x);
    longint acc;
    longint y;
    for (int i = 15; i > 0; i--) taps[i] = taps[i-1];
    taps[0] = x;
    acc = 16384;
    for (int i = 0; i < 16; i++) acc += longint'(taps[i]) * longint'(fir_coeff(4'(i)));
    y = acc >>> 15;
    sat_pos = (y > 32767);
    sat_neg = (y < -32768);
    if (sat_pos) y = 32767;
    if (sat_neg) y = -32768;
    return shortint'(y);
  endfunction
endclass

// Register-level model of fpga_spi_dsp_top (see the register map in
// rtl/fpga_spi_dsp_top.sv). Reads have no side effects. The UART is modelled
// as idle; after any write to UART_TXDATA the UART status/data registers are
// no longer predicted (uart_dirty) and their reads are not checked.
class spi_reg_model;
  bit [7:0]    scratch, ctrl, fir_in_lo, fir_count;
  bit          fir_out_valid, fir_dropped;
  shortint     fir_out;
  bit          uart_dirty;
  fir_ref_model fir;

  function new();
    fir = new();
    reset();
  endfunction

  function void reset();
    scratch = 0; ctrl = 0; fir_in_lo = 0; fir_count = 0;
    fir_out_valid = 0; fir_dropped = 0; fir_out = 0; uart_dirty = 0;
    fir.reset();
  endfunction

  // Returns 1 if the read value is predicted (checked).
  function bit read(bit [6:0] a, output bit [7:0] v);
    read = 1;
    case (a)
      7'h00: v = 8'hA5;
      7'h01: v = 8'h10;
      7'h02: v = scratch;
      7'h03: v = ctrl;
      7'h05, 7'h06: begin v = 8'h00; read = !uart_dirty; end
      7'h07: v = fir_in_lo;
      7'h09: v = fir_out[7:0];
      7'h0A: v = fir_out[15:8];
      7'h0B: v = {5'b0, fir_dropped, 1'b0, fir_out_valid};  // FIR idle when read over SPI
      7'h0C: v = fir_count;
      default: v = 8'h00;
    endcase
  endfunction

  function void write(bit [6:0] a, bit [7:0] d);
    case (a)
      7'h02: scratch = d;
      7'h03: ctrl = d;
      7'h04: uart_dirty = 1;
      7'h07: fir_in_lo = d;
      7'h08: begin
        // the FIR finishes (about 21 clk) long before the next SPI byte ends
        fir_out = fir.push(shortint'({d, fir_in_lo}));
        fir_out_valid = 1;
        fir_count++;
      end
      7'h0B: if (d[2]) fir_dropped = 0;
      default: ;
    endcase
  endfunction
endclass
