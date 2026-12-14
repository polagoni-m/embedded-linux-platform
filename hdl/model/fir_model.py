# SPDX-License-Identifier: MIT
"""Bit-exact NumPy model of rtl/fir16.sv.

Arithmetic (matches the RTL exactly):
  x[n]       int16 input sample
  c[k]       int16 coefficient, Q1.15
  acc        sum_k x[n-k] * c[k], exact (fits in 36 bits)
  y[n]       saturate_int16((acc + 2**14) >> 15)   # round half up, arithmetic shift
The delay line starts at zero (RTL reset state).
"""
from __future__ import annotations

import numpy as np

FRAC_BITS = 15
ACC_BITS = 36


def saturate16(v: np.ndarray) -> np.ndarray:
    return np.clip(v, -32768, 32767)


def fir_fixed(x: np.ndarray, coeffs: np.ndarray) -> np.ndarray:
    """Filter int16 samples with Q1.15 int16 coefficients, return int16 output."""
    x = np.asarray(x, dtype=np.int64)
    c = np.asarray(coeffs, dtype=np.int64)
    assert x.min(initial=0) >= -32768 and x.max(initial=0) <= 32767
    assert c.min() >= -32768 and c.max() <= 32767
    acc = np.convolve(x, c)[: len(x)]  # exact in int64
    lim = 1 << (ACC_BITS - 1)
    assert np.all(acc < lim) and np.all(acc >= -lim), "accumulator overflow"
    y = (acc + (1 << (FRAC_BITS - 1))) >> FRAC_BITS  # numpy >> on int64 is arithmetic
    return saturate16(y).astype(np.int64)


def load_coeffs(path) -> np.ndarray:
    """Read the $readmemh-style coefficient file written by fir_design.py."""
    vals = []
    with open(path) as f:
        for line in f:
            line = line.split("//")[0].strip()
            if not line:
                continue
            v = int(line, 16)
            vals.append(v - 0x10000 if v & 0x8000 else v)
    return np.array(vals, dtype=np.int64)
