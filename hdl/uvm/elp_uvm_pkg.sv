// SPDX-License-Identifier: MIT
// UVM verification package for fpga-spi-dsp (SPI register interface) and
// fir_cdc_wrap (FIR in its own clock domain behind async FIFOs).
`include "uvm_macros.svh"
package elp_uvm_pkg;
  import uvm_pkg::*;

  // FIR coefficients: the same generated file the RTL includes
  `include "fir_coeffs.svh"

  `include "ref_models.svh"
  `include "spi_agent.svh"
  `include "spi_checkers.svh"
  `include "fir_agent.svh"
  `include "fir_checkers.svh"
  `include "elp_env_tests.svh"
endpackage
