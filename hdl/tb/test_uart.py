# SPDX-License-Identifier: MIT
"""cocotb tests for uart_tx/uart_rx through tb/uart_loop_tb.sv."""
from __future__ import annotations

import random
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

sys.path.insert(0, str(Path(__file__).resolve().parent))
from coverage import Coverage  # noqa: E402

CPB = 8  # CLKS_PER_BIT of the wrapper
COV = Coverage("uart")
COV.group("byte_value", range(256))
COV.group("event", ["back_to_back", "frame_error", "glitch_rejected"])


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    dut.rst_n.value = 0
    dut.start.value = 0
    dut.data.value = 0
    dut.inject_en.value = 0
    dut.inject_val.value = 1
    await ClockCycles(dut.clk, 3)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


class RxMonitor:
    def __init__(self, dut):
        self.dut = dut
        self.bytes: list[int] = []
        self.frame_errors = 0
        self.task = cocotb.start_soon(self.run())

    async def run(self):
        while True:
            await RisingEdge(self.dut.clk)
            if int(self.dut.rx_valid.value):
                self.bytes.append(int(self.dut.rx_data.value))
            if int(self.dut.rx_frame_err.value):
                self.frame_errors += 1


async def send(dut, b: int):
    while int(dut.busy.value):
        await RisingEdge(dut.clk)
    dut.data.value = b
    dut.start.value = 1
    await RisingEdge(dut.clk)
    dut.start.value = 0
    await RisingEdge(dut.clk)


async def drive_line(dut, bits: list[int]):
    dut.inject_en.value = 1
    for b in bits:
        dut.inject_val.value = b
        await ClockCycles(dut.clk, CPB)
    dut.inject_val.value = 1


@cocotb.test()
async def tx_waveform(dut):
    """Check the TX line bit by bit at mid-bit for one byte: start, LSB first, stop."""
    await reset(dut)
    await send(dut, 0xA5)
    # start bit began one cycle after 'start' was sampled
    await ClockCycles(dut.clk, CPB // 2 - 2)
    seen = []
    for _ in range(10):
        seen.append(int(dut.tx.value))
        await ClockCycles(dut.clk, CPB)
    assert seen == [0, 1, 0, 1, 0, 0, 1, 0, 1, 1], seen


@cocotb.test()
async def loopback_all_bytes(dut):
    await reset(dut)
    mon = RxMonitor(dut)
    vals = list(range(256))
    for v in vals:
        await send(dut, v)
        COV.hit("byte_value", v)
    await ClockCycles(dut.clk, 12 * CPB)
    assert mon.bytes == vals
    assert mon.frame_errors == 0
    COV.hit("event", "back_to_back")
    COV.write("loopback_all_bytes")


@cocotb.test()
async def loopback_random(dut):
    await reset(dut)
    mon = RxMonitor(dut)
    rnd = random.Random(7)
    vals = [rnd.randrange(256) for _ in range(300)]
    for v in vals:
        await send(dut, v)
        if rnd.random() < 0.3:
            await ClockCycles(dut.clk, rnd.randrange(1, 40))
    await ClockCycles(dut.clk, 12 * CPB)
    assert mon.bytes == vals
    COV.write("loopback_random")


@cocotb.test()
async def framing_error(dut):
    await reset(dut)
    mon = RxMonitor(dut)
    # start, 8 data bits (0x55), stop bit = 0 (bad), then idle
    await drive_line(dut, [0] + [1, 0, 1, 0, 1, 0, 1, 0] + [0] + [1, 1])
    await ClockCycles(dut.clk, 4 * CPB)
    assert mon.frame_errors >= 1
    assert 0x55 not in mon.bytes
    COV.hit("event", "frame_error")
    # recovers: a good frame afterwards is received
    dut.inject_en.value = 0
    await ClockCycles(dut.clk, 12 * CPB)
    mon.bytes.clear()
    await send(dut, 0x3C)
    await ClockCycles(dut.clk, 12 * CPB)
    assert mon.bytes == [0x3C]
    COV.write("framing_error")


@cocotb.test()
async def start_glitch_rejected(dut):
    await reset(dut)
    mon = RxMonitor(dut)
    dut.inject_en.value = 1
    dut.inject_val.value = 0
    await ClockCycles(dut.clk, CPB // 2 - 2)  # shorter than half a bit
    dut.inject_val.value = 1
    await ClockCycles(dut.clk, 12 * CPB)
    assert mon.bytes == [] and mon.frame_errors == 0
    COV.hit("event", "glitch_rejected")
    COV.write("start_glitch_rejected")
