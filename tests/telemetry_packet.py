# SPDX-License-Identifier: MIT
"""Independent Python decoder for the 64-byte telemetry packet (robot-telemetry-net format)."""
from __future__ import annotations

import struct
import zlib
from dataclasses import dataclass

FMT = ">HBBIII Q fffffff HH I I"
SIZE = 64
STATUS_SENSOR_OK = 1 << 8
STATUS_READ_ERROR = 1 << 9
STATUS_NO_SENSOR = 1 << 10


@dataclass
class Packet:
    source_id: int
    seq: int
    t_send_ns: int
    temp_c: float
    read_us: float
    status: int


def decode(data: bytes) -> Packet:
    if len(data) != SIZE:
        raise ValueError(f"size {len(data)} != 64")
    f = struct.unpack(FMT.replace(" ", ""), data)
    magic, ver, kind, source, seq, res0, t_ns = f[0:7]
    x, y = f[7], f[8]
    status, res1, crc = f[15], f[16], f[17]
    if magic != 0x5455 or ver != 1 or kind != 1:
        raise ValueError("bad header")
    if res0 != 0 or res1 != 0:
        raise ValueError("reserved fields not zero")
    if zlib.crc32(data[:60]) & 0xFFFFFFFF != crc:
        raise ValueError("bad crc")
    return Packet(source, seq, t_ns, x, y, status)
