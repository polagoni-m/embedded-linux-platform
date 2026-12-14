# SPDX-License-Identifier: MIT
# cocotb + Verilator. Usage:  make -C hdl/tb TB=fir|uart|top [SIM=icarus]
SIM ?= verilator
TOPLEVEL_LANG = verilog
TB ?= fir
RTL := $(abspath ../rtl)
SIM_BUILD = sim_build/$(TB)

ifeq ($(TB),fir)
  TOPLEVEL = fir16
  MODULE = test_fir
  VERILOG_SOURCES = $(RTL)/fir16.sv
endif
ifeq ($(TB),uart)
  TOPLEVEL = uart_loop_tb
  MODULE = test_uart
  VERILOG_SOURCES = $(RTL)/uart_tx.sv $(RTL)/uart_rx.sv $(abspath uart_loop_tb.sv)
endif
ifeq ($(TB),top)
  TOPLEVEL = fpga_spi_dsp_top
  MODULE = test_top
  VERILOG_SOURCES = $(RTL)/spi_slave.sv $(RTL)/uart_tx.sv $(RTL)/uart_rx.sv $(RTL)/fir16.sv $(RTL)/fpga_spi_dsp_top.sv
endif

ifeq ($(SIM),verilator)
  EXTRA_ARGS += -I$(RTL) -Wno-fatal
endif
ifeq ($(SIM),icarus)
  COMPILE_ARGS += -g2012 -I$(RTL)
endif

include $(shell cocotb-config --makefiles)/Makefile.sim
