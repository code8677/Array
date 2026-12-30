"""Independent mathematical golden reference model for signed INT8 -> INT32 MatMul.

Uses NumPy int64 intermediate accumulation (never floating point) followed by
explicit two's-complement modulo-2^32 wraparound to signed INT32, matching the
hardware arithmetic contract without reproducing systolic dataflow.
"""

from __future__ import annotations

import numpy as np


def wrap_int32(arr: np.ndarray) -> np.ndarray:
    """Wrap integer values to signed 32-bit two's-complement (modulo 2^32)."""
    masked = np.bitwise_and(arr.astype(np.int64), np.int64(0xFFFFFFFF))
    return np.where(masked >= (1 << 31), masked - (1 << 32), masked).astype(np.int32)


def matmul_int8_to_int32(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    """Compute C = A x B for square signed INT8 matrices with INT32 wraparound."""
    a_arr = np.asarray(a, dtype=np.int8)
    b_arr = np.asarray(b, dtype=np.int8)
    if a_arr.ndim != 2 or b_arr.ndim != 2:
        raise ValueError("Inputs A and B must be 2D matrices.")
    if a_arr.shape != b_arr.shape or a_arr.shape[0] != a_arr.shape[1]:
        raise ValueError("Inputs A and B must be square matrices of identical size N x N.")

    # Exact integer matrix multiplication in 64-bit signed arithmetic.
    prod64 = np.matmul(a_arr.astype(np.int64), b_arr.astype(np.int64))
    return wrap_int32(prod64)


def hex_u8(val: int) -> str:
    return f"{int(val) & 0xFF:02x}"


def hex_u32(val: int) -> str:
    return f"{int(val) & 0xFFFFFFFF:08x}"


if __name__ == "__main__":
    # Self-check using the Phase 1 worked 2x2 example and INT8 extremes.
    a_ex = np.array([[3, -4], [-128, 2]], dtype=np.int8)
    b_ex = np.array([[5, -1], [-128, 7]], dtype=np.int8)
    c_ex = matmul_int8_to_int32(a_ex, b_ex)
    expected = np.array([[527, -31], [-896, 142]], dtype=np.int32)
    assert np.array_equal(c_ex, expected), f"Mismatch: {c_ex} vs {expected}"

    # Verify wraparound helper matches 2^31 -> -2^31.
    assert int(wrap_int32(np.array([1 << 31], dtype=np.int64))[0]) == -(1 << 31)
    assert int(wrap_int32(np.array([-(1 << 31) - 1], dtype=np.int64))[0]) == (1 << 31) - 1
    assert int(matmul_int8_to_int32([[-128]], [[-128]])[0, 0]) == 16384

    print("golden_model.py self-check PASSED")
    print("Phase-1 2x2 worked example C =\n", c_ex)
