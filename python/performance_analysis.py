"""Performance modeling & Python software baseline comparison.

Compares:
  - Pure-Python triple-loop INT8->INT32 matrix multiply (measured on this host)
  - NumPy matmul baseline (measured on this host)
  - Hardware compute-only cycles & time (assuming a labeled clock constraint)
  - Hardware end-to-end cycles & time including AXI4-Lite loads, START, and reads

Never fabricates FPGA Fmax: assumed clock period (10 ns = 100 MHz) is clearly
labeled as an assumption matching constraints/timing.xdc.
"""

from __future__ import annotations

import argparse
import json
import platform
import time
from pathlib import Path

import numpy as np

from golden_model import matmul_int8_to_int32


def py_triple_loop_matmul(a: list[list[int]], b: list[list[int]], n: int) -> list[list[int]]:
    c = [[0] * n for _ in range(n)]
    for i in range(n):
        for j in range(n):
            acc = 0
            for k in range(n):
                acc += a[i][k] * b[k][j]
            acc &= 0xFFFFFFFF
            if acc >= 0x80000000:
                acc -= 0x100000000
            c[i][j] = acc
    return c


def measure_sw_us(n: int, iters: int = 5000) -> tuple[float, float]:
    rng = np.random.default_rng(123)
    a_np = rng.integers(-128, 128, size=(n, n), dtype=np.int16).astype(np.int8)
    b_np = rng.integers(-128, 128, size=(n, n), dtype=np.int16).astype(np.int8)
    a_py = a_np.tolist()
    b_py = b_np.tolist()

    # Warm-up
    _ = py_triple_loop_matmul(a_py, b_py, n)
    _ = matmul_int8_to_int32(a_np, b_np)

    t0 = time.perf_counter()
    for _ in range(iters):
        py_triple_loop_matmul(a_py, b_py, n)
    py_us = (time.perf_counter() - t0) * 1e6 / iters

    t0 = time.perf_counter()
    for _ in range(iters):
        matmul_int8_to_int32(a_np, b_np)
    np_us = (time.perf_counter() - t0) * 1e6 / iters

    return py_us, np_us


def analyze_n(n: int, f_mhz: float, iters: int) -> dict:
    # Exact cycle formulas for the implemented RTL (verified in simulation):
    # - Active COMPUTE cycles (CYCLE_COUNT): 3N - 2
    # - Controller latency (accepted START -> DONE=1): 3N (includes LOAD + CAPTURE)
    # - Optimal back-to-back AXI4-Lite cycles (simultaneous AW+W, BREADY=1, RREADY=1):
    #     Per write in axi4lite_slave.sv: 3 cycles (capture -> wr_fire -> B handshake)
    #     Per read  in axi4lite_slave.sv: 2 cycles (AR handshake -> R handshake)
    compute_cycles = 3 * n - 2
    fsm_cycles = 3 * n
    axi_wr_per_txn = 3
    axi_rd_per_txn = 2
    load_ab_cycles = (2 * n * n) * axi_wr_per_txn
    start_cycles = axi_wr_per_txn
    poll_status_min_cycles = axi_rd_per_txn
    read_c_cycles = (n * n) * axi_rd_per_txn
    e2e_cycles = load_ab_cycles + start_cycles + fsm_cycles + poll_status_min_cycles + read_c_cycles

    period_ns = 1000.0 / f_mhz
    compute_us = compute_cycles * period_ns / 1000.0
    fsm_us = fsm_cycles * period_ns / 1000.0
    e2e_us = e2e_cycles * period_ns / 1000.0

    total_macs = n ** 3
    eff_mac_per_cyc_compute = total_macs / compute_cycles
    eff_mac_per_cyc_e2e = total_macs / e2e_cycles
    pe_util_pct = 100.0 * total_macs / ((n * n) * compute_cycles)

    py_us, np_us = measure_sw_us(n, iters=iters)

    return {
        "N": n,
        "PEs": n * n,
        "total_MACs": total_macs,
        "compute_cycles": compute_cycles,
        "fsm_cycles_start_to_done": fsm_cycles,
        "axi_load_ab_cycles_ideal": load_ab_cycles,
        "axi_start_cycles_ideal": start_cycles,
        "axi_read_c_cycles_ideal": read_c_cycles,
        "e2e_cycles_ideal": e2e_cycles,
        "pe_utilization_pct_compute": round(pe_util_pct, 2),
        "effective_mac_per_cycle_compute": round(eff_mac_per_cyc_compute, 3),
        "effective_mac_per_cycle_e2e": round(eff_mac_per_cyc_e2e, 3),
        "assumed_clock_mhz": f_mhz,
        "hw_compute_only_us": round(compute_us, 4),
        "hw_fsm_us": round(fsm_us, 4),
        "hw_e2e_ideal_us": round(e2e_us, 4),
        "sw_python_loop_us": round(py_us, 3),
        "sw_numpy_us": round(np_us, 3),
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--freq-mhz", type=float, default=100.0, help="Assumed clock MHz (NOT measured Vivado Fmax)")
    parser.add_argument("--iters", type=int, default=5000)
    parser.add_argument(
        "--out",
        type=Path,
        default=Path(__file__).resolve().parent.parent / "reports" / "timing" / "performance_model.json",
    )
    args = parser.parse_args()

    results = [analyze_n(n, args.freq_mhz, args.iters) for n in (2, 4, 8)]
    payload = {
        "note": "Clock frequency is an ASSUMED constraint (100 MHz / 10 ns), NOT a measured Vivado Fmax.",
        "host_python": platform.python_version(),
        "host_platform": platform.platform(),
        "results": results,
    }
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(payload, indent=2) + "\n", encoding="ascii")

    print(f"Assumed clock: {args.freq_mhz:.1f} MHz (NOT measured FPGA Fmax)")
    print(f"{'N':>2} {'MACs':>5} {'CompCyc':>8} {'FSMCyc':>7} {'E2ECyc*':>8} {'PEUtil%':>8} {'Comp(us)':>9} {'E2E*(us)':>9} {'PyLoop(us)':>11} {'NumPy(us)':>10}")
    for r in results:
        print(
            f"{r['N']:>2} {r['total_MACs']:>5} {r['compute_cycles']:>8} {r['fsm_cycles_start_to_done']:>7} "
            f"{r['e2e_cycles_ideal']:>8} {r['pe_utilization_pct_compute']:>8.2f} {r['hw_compute_only_us']:>9.4f} "
            f"{r['hw_e2e_ideal_us']:>9.4f} {r['sw_python_loop_us']:>11.3f} {r['sw_numpy_us']:>10.3f}"
        )


if __name__ == "__main__":
    main()
