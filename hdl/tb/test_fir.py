# SPDX-License-Identifier: MIT
"""cocotb tests for rtl/fir16.sv against the bit-exact NumPy model.

Inputs are driven and outputs sampled on the falling clock edge, so every
read sees settled values and every write is stable before the rising edge.
"""
from __future__ import annotations

import sys
from pathlib import Path

import cocotb
import numpy as np
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge

HDL = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HDL / "model"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
from coverage import Coverage  # noqa: E402
from fir_model import fir_fixed, load_coeffs  # noqa: E402

COEFFS = load_coeffs(HDL / "model" / "fir_coeffs.mem")
COV = Coverage("fir")
COV.group("input_range", [f"b{i}" for i in range(8)])  # 8 equal bins over int16
COV.group("output_sign", ["neg", "zero", "pos"])
COV.group("saturation", ["pos", "neg"])
COV.group("backpressure", ["push_while_busy", "valid_held_while_busy"])


def s16(v: int) -> int:
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    dut.rst_n.value = 0
    dut.in_valid.value = 0
    dut.in_sample.value = 0
    await ClockCycles(dut.clk, 3)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


async def run_samples(dut, xs) -> list[int]:
    """Push every sample (waiting for in_ready) and collect one output per sample."""
    outs: list[int] = []

    async def collect():
        while True:
            await FallingEdge(dut.clk)
            if int(dut.out_valid.value):
                outs.append(s16(int(dut.out_sample.value)))

    mon = cocotb.start_soon(collect())
    for x in xs:
        COV.hit("input_range", f"b{(int(x) + 32768) >> 13}")
        await FallingEdge(dut.clk)
        while not int(dut.in_ready.value):
            COV.hit("backpressure", "push_while_busy")
            await FallingEdge(dut.clk)
        dut.in_sample.value = int(x) & 0xFFFF
        dut.in_valid.value = 1
        await FallingEdge(dut.clk)  # accepted on the rising edge in between
        dut.in_valid.value = 0
    await ClockCycles(dut.clk, 25)
    mon.kill()
    for y in outs:
        COV.hit("output_sign", "neg" if y < 0 else "zero" if y == 0 else "pos")
        if y == 32767:
            COV.hit("saturation", "pos")
        if y == -32768:
            COV.hit("saturation", "neg")
    return outs


def check(xs, got):
    exp = fir_fixed(np.array(xs, dtype=np.int64), COEFFS).tolist()
    assert len(got) == len(exp), f"{len(got)} outputs for {len(exp)} inputs"
    mism = [(i, g, e) for i, (g, e) in enumerate(zip(got, exp)) if g != e]
    assert not mism, f"{len(mism)} mismatches, first: {mism[:5]}"


@cocotb.test()
async def impulse_response(dut):
    await reset(dut)
    xs = [32767] + [0] * 20
    got = await run_samples(dut, xs)
    check(xs, got)
    # 32767 * c / 32768 rounds to c (|c| < 2^14), so the response is the coefficients.
    assert got[:16] == COEFFS.tolist()
    assert got[16:] == [0] * 5
    COV.write("impulse_response")


@cocotb.test()
async def step_response(dut):
    await reset(dut)
    xs = [10000] * 40
    got = await run_samples(dut, xs)
    check(xs, got)
    assert got[-1] == 10000  # coefficients sum to exactly 32768: unity DC gain
    COV.write("step_response")


@cocotb.test()
async def random_bit_exact(dut):
    await reset(dut)
    rng = np.random.default_rng(2026)
    xs = rng.integers(-32768, 32768, size=2000).tolist()
    got = await run_samples(dut, xs)
    check(xs, got)
    COV.write("random_bit_exact")


@cocotb.test()
async def saturation(dut):
    """Inputs at full scale with the sign of each coefficient drive |acc| past int16."""
    await reset(dut)
    pat = [32767 if c >= 0 else -32768 for c in COEFFS[::-1]]
    neg = [-32768 if c >= 0 else 32767 for c in COEFFS[::-1]]
    xs = pat * 3 + neg * 3 + [0] * 16
    got = await run_samples(dut, xs)
    check(xs, got)
    assert 32767 in got and -32768 in got
    COV.write("saturation")


@cocotb.test()
async def sine_lowpass(dut):
    """A tone in the passband passes, a tone in the stopband is attenuated."""
    await reset(dut)
    n = np.arange(400)
    lo = (12000 * np.sin(2 * np.pi * 0.02 * n)).astype(int)
    hi = (12000 * np.sin(2 * np.pi * 0.45 * n)).astype(int)
    got_lo = await run_samples(dut, lo.tolist())
    check(lo.tolist(), got_lo)
    await reset(dut)
    got_hi = await run_samples(dut, hi.tolist())
    check(hi.tolist(), got_hi)
    a_lo = np.max(np.abs(got_lo[100:]))
    a_hi = np.max(np.abs(got_hi[100:]))
    assert a_lo > 11000 and a_hi < 12000 * 10 ** (-20 / 20), (a_lo, a_hi)
    COV.write("sine_lowpass")


@cocotb.test()
async def valid_held_high(dut):
    """in_valid held high: one sample accepted per in_ready window, none lost or doubled."""
    await reset(dut)
    xs = [1000 * (i + 1) for i in range(12)]
    outs, accepted = [], []
    i, advance = 0, False
    dut.in_sample.value = xs[0]
    dut.in_valid.value = 1
    while i < len(xs):
        await FallingEdge(dut.clk)
        if int(dut.out_valid.value):
            outs.append(s16(int(dut.out_sample.value)))
        if advance:
            dut.in_sample.value = xs[i]
            advance = False
            continue
        if int(dut.in_ready.value):
            accepted.append(xs[i])  # taken on the next rising edge
            i += 1
            advance = i < len(xs)
        else:
            COV.hit("backpressure", "valid_held_while_busy")
    await FallingEdge(dut.clk)
    dut.in_valid.value = 0
    for _ in range(25):
        await FallingEdge(dut.clk)
        if int(dut.out_valid.value):
            outs.append(s16(int(dut.out_sample.value)))
    assert accepted == xs
    check(xs, outs)
    COV.write("valid_held_high")
