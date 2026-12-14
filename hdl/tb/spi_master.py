# SPDX-License-Identifier: MIT
"""Bit-banged SPI mode 0 master for cocotb (SCLK = clk / (2 * half_period))."""
from __future__ import annotations

from cocotb.triggers import ClockCycles, RisingEdge


class SpiMaster:
    def __init__(self, dut, half_period: int = 4):
        self.dut = dut
        self.half = half_period
        dut.spi_sclk.value = 0
        dut.spi_cs_n.value = 1
        dut.spi_mosi.value = 0

    async def xfer(self, tx: list[int], abort_after_bits: int | None = None) -> list[int]:
        d, h = self.dut, self.half
        d.spi_cs_n.value = 0
        await ClockCycles(d.clk, h)
        rx = []
        bits_sent = 0
        for byte in tx:
            val = 0
            for bit in range(7, -1, -1):
                if abort_after_bits is not None and bits_sent == abort_after_bits:
                    d.spi_sclk.value = 0
                    d.spi_cs_n.value = 1
                    await ClockCycles(d.clk, 4 * h)
                    return rx
                d.spi_mosi.value = (byte >> bit) & 1
                await ClockCycles(d.clk, h)
                await RisingEdge(d.clk)
                val = (val << 1) | int(d.spi_miso.value)  # sample, then raise SCLK
                d.spi_sclk.value = 1
                await ClockCycles(d.clk, h)
                d.spi_sclk.value = 0
                bits_sent += 1
            rx.append(val)
        await ClockCycles(d.clk, h)
        d.spi_cs_n.value = 1
        await ClockCycles(d.clk, 4 * h)
        return rx

    async def write(self, addr: int, data: list[int] | int):
        data = [data] if isinstance(data, int) else data
        await self.xfer([addr & 0x7F] + [b & 0xFF for b in data])

    async def read(self, addr: int, n: int = 1) -> list[int]:
        rx = await self.xfer([0x80 | (addr & 0x7F)] + [0] * n)
        return rx[1:]

    async def read1(self, addr: int) -> int:
        return (await self.read(addr, 1))[0]
