# SPDX-License-Identifier: MIT
"""cocotb tests for fpga_spi_dsp_top: SPI register access, UART and FIR via SPI."""
from __future__ import annotations

import random
import sys
from pathlib import Path

import cocotb
import numpy as np
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

HDL = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HDL / "model"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
from coverage import Coverage  # noqa: E402
from fir_model import fir_fixed, load_coeffs  # noqa: E402
from spi_master import SpiMaster  # noqa: E402

COEFFS = load_coeffs(HDL / "model" / "fir_coeffs.mem")
ADDRS = list(range(0x0D)) + ["unmapped"]
COV = Coverage("spi")
COV.group("read_addr", ADDRS)
COV.group("write_addr", ADDRS)
COV.group("burst_len", ["1", "2", "3+"])
COV.group("event", ["cs_abort", "max_sclk", "tx_dropped", "rx_overrun"])

RO_CONST = {0x00: 0xA5, 0x01: 0x10}
RW = {0x02, 0x03, 0x07}


def abin(a):
    return a if a <= 0x0C else "unmapped"


async def setup(dut, half=4) -> SpiMaster:
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())
    spi = SpiMaster(dut, half)
    dut.uart_rx.value = 1
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 5)
    return spi


async def rd(spi, a, n=1):
    v = await spi.read(a, n)
    for i in range(n):
        COV.hit("read_addr", abin(a + i))
    COV.hit("burst_len", str(n) if n < 3 else "3+")
    return v


async def wr(spi, a, data):
    data = [data] if isinstance(data, int) else data
    await spi.write(a, data)
    for i in range(len(data)):
        COV.hit("write_addr", abin(a + i))
    COV.hit("burst_len", str(len(data)) if len(data) < 3 else "3+")


@cocotb.test()
async def id_and_version(dut):
    spi = await setup(dut)
    assert await rd(spi, 0x00) == [0xA5]
    assert await rd(spi, 0x01) == [0x10]
    assert await rd(spi, 0x00, 2) == [0xA5, 0x10]


@cocotb.test()
async def scratch_write_read(dut):
    spi = await setup(dut)
    rnd = random.Random(1)
    for _ in range(40):
        v = rnd.randrange(256)
        await wr(spi, 0x02, v)
        assert await rd(spi, 0x02) == [v]


@cocotb.test()
async def burst_auto_increment(dut):
    spi = await setup(dut)
    await wr(spi, 0x02, [0x11, 0x00])  # SCRATCH, CTRL
    await wr(spi, 0x07, [0x34])
    got = await rd(spi, 0x00, 4)
    assert got == [0xA5, 0x10, 0x11, 0x00], got
    got = await rd(spi, 0x0C, 4)  # runs past the end of the map into unmapped space
    assert got[1:] == [0, 0, 0], got


@cocotb.test()
async def random_register_ops(dut):
    """300 random single/burst reads and writes against a reference model."""
    spi = await setup(dut)
    rnd = random.Random(42)
    model = {0x02: 0, 0x03: 0, 0x07: 0}
    for _ in range(300):
        a = rnd.choice([0x00, 0x01, 0x02, 0x03, 0x07, 0x0D, 0x20, 0x7F])
        if rnd.random() < 0.5 and a in RW:
            v = rnd.randrange(256)
            if a == 0x03:
                v &= 0xFE  # keep the UART loopback bit clear in this test
            await wr(spi, a, v)
            model[a] = v
        elif rnd.random() < 0.5 and a in (0x0D, 0x20, 0x7F):
            await wr(spi, a, rnd.randrange(256))  # writes to unmapped space are ignored
        else:
            n = rnd.choice([1, 1, 2, 3])
            got = await rd(spi, a, n)
            for i, g in enumerate(got):
                aa = (a + i) & 0x7F
                exp = RO_CONST.get(aa, model.get(aa, None))
                if exp is None:
                    if aa >= 0x0D:
                        exp = 0
                    else:
                        continue  # status-type registers checked elsewhere
                assert g == exp, f"addr {aa:#x}: got {g:#x} expected {exp:#x}"


@cocotb.test()
async def cs_abort_mid_byte(dut):
    spi = await setup(dut)
    await wr(spi, 0x02, 0x5A)
    # write command to SCRATCH, then CS released after 4 data bits
    await spi.xfer([0x02, 0xFF], abort_after_bits=12)
    COV.hit("event", "cs_abort")
    assert await rd(spi, 0x02) == [0x5A]
    # abort inside the command byte
    await spi.xfer([0x02, 0x00], abort_after_bits=3)
    assert await rd(spi, 0x02) == [0x5A]
    await wr(spi, 0x02, 0xC3)
    assert await rd(spi, 0x02) == [0xC3]


@cocotb.test()
async def max_sclk_rate(dut):
    """SCLK = clk/8 (half period 4 clk): the documented maximum."""
    spi = await setup(dut, half=4)
    COV.hit("event", "max_sclk")
    for v in (0x00, 0xFF, 0xA5, 0x5A):
        await wr(spi, 0x02, v)
        assert await rd(spi, 0x02) == [v]


@cocotb.test()
async def uart_loopback_via_spi(dut):
    spi = await setup(dut)
    await wr(spi, 0x03, 0x01)  # internal loopback
    rnd = random.Random(3)
    for _ in range(24):
        v = rnd.randrange(256)
        await wr(spi, 0x04, v)
        for _ in range(200):
            st = (await rd(spi, 0x05))[0]
            if st & 0x02:
                break
        else:
            raise AssertionError("rx_valid never set")
        assert await rd(spi, 0x06) == [v]
        await wr(spi, 0x06, 0)  # pop
        assert (await rd(spi, 0x05))[0] & 0x02 == 0


@cocotb.test()
async def uart_error_flags(dut):
    spi = await setup(dut)
    await wr(spi, 0x03, 0x01)
    await wr(spi, 0x04, 0x41)
    await wr(spi, 0x04, 0x42)  # arrives while the first byte is still on the line
    st = (await rd(spi, 0x05))[0]
    assert st & 0x10, f"tx_dropped not set: {st:#x}"
    COV.hit("event", "tx_dropped")
    await ClockCycles(dut.clk, 104 * 12)
    await wr(spi, 0x04, 0x43)  # second byte received without popping the first
    await ClockCycles(dut.clk, 104 * 12)
    st = (await rd(spi, 0x05))[0]
    assert st & 0x04, f"rx_overrun not set: {st:#x}"
    COV.hit("event", "rx_overrun")
    await wr(spi, 0x05, 0x1C)  # W1C
    assert (await rd(spi, 0x05))[0] & 0x1C == 0


@cocotb.test()
async def fir_via_spi(dut):
    spi = await setup(dut)
    rnd = np.random.default_rng(5)
    xs = rnd.integers(-32768, 32768, size=48).tolist()
    got = []
    for i, x in enumerate(xs):
        u = x & 0xFFFF
        await wr(spi, 0x07, [u & 0xFF, u >> 8])  # LO, HI (push)
        for _ in range(20):
            st = (await rd(spi, 0x0B))[0]
            if st & 0x01:
                break
        else:
            raise AssertionError("FIR out_valid never set")
        lo, hi, st2, cnt = await rd(spi, 0x09, 4)
        y = lo | (hi << 8)
        got.append(y - 0x10000 if y & 0x8000 else y)
        assert cnt == (i + 1) & 0xFF
    exp = fir_fixed(np.array(xs), COEFFS).tolist()
    assert got == exp
    COV.write("all")


@cocotb.test()
async def writes_to_read_only_ignored(dut):
    spi = await setup(dut)
    before = await rd(spi, 0x00, 13)
    for a in (0x00, 0x01, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x7F):
        await wr(spi, a, 0x00 if a == 0x0B else 0xFF)  # 0x0B is W1C: write 0 = no-op
    after = await rd(spi, 0x00, 13)
    assert after == before, (before, after)
    assert after[0:2] == [0xA5, 0x10]
    COV.write("all")  # last test: write the merged coverage again
