"""Generate directed and randomized INT8 test vectors for SystemVerilog testbenches.

Produces row-major hex files consumable by $readmemh plus a metadata JSON file
recording seeds and exact test counts for reproducibility.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import List, Tuple

import numpy as np

from golden_model import hex_u8, hex_u32, matmul_int8_to_int32


def build_directed_cases(n: int) -> List[Tuple[str, np.ndarray, np.ndarray]]:
    cases: List[Tuple[str, np.ndarray, np.ndarray]] = []
    zeros = np.zeros((n, n), dtype=np.int8)
    eye = np.eye(n, dtype=np.int8)
    ramp = np.arange(n * n, dtype=np.int64).reshape(n, n)
    ramp_signed = ((ramp * 7) - 30).clip(-128, 127).astype(np.int8)
    pos = (np.arange(1, n * n + 1, dtype=np.int64).reshape(n, n) * 5).clip(-128, 127).astype(np.int8)
    neg = -pos
    mixed = np.where((np.indices((n, n)).sum(axis=0) % 2) == 0, pos, neg).astype(np.int8)
    all_max = np.full((n, n), 127, dtype=np.int8)
    all_min = np.full((n, n), -128, dtype=np.int8)
    alt = np.where((np.indices((n, n)).sum(axis=0) % 2) == 0, 127, -128).astype(np.int8)

    cases.append(("all_zero", zeros, zeros))
    cases.append(("identity_left", eye, ramp_signed))
    cases.append(("identity_right", ramp_signed, eye))
    cases.append(("mul_by_zero", mixed, zeros))
    cases.append(("all_positive", pos, pos))
    cases.append(("all_negative", neg, neg))
    cases.append(("mixed_signs", mixed, ramp_signed))
    cases.append(("all_max_127", all_max, all_max))
    cases.append(("all_min_128", all_min, all_min))
    cases.append(("min_x_max", all_min, all_max))
    cases.append(("alternating_extremes", alt, -np.where(alt == -128, 127, alt).astype(np.int8)))

    if n == 2:
        # Phase 1 worked example.
        cases.append((
            "phase1_worked",
            np.array([[3, -4], [-128, 2]], dtype=np.int8),
            np.array([[5, -1], [-128, 7]], dtype=np.int8),
        ))

    return cases


def generate_suite(n: int, num_random: int, seed: int, out_dir: Path) -> dict:
    rng = np.random.default_rng(seed)
    directed = build_directed_cases(n)
    all_cases: List[Tuple[str, np.ndarray, np.ndarray, np.ndarray]] = []

    for name, a, b in directed:
        all_cases.append((name, a, b, matmul_int8_to_int32(a, b)))

    special_vals = np.array([-128, -127, -1, 0, 1, 126, 127], dtype=np.int8)
    for idx in range(num_random):
        if idx % 10 == 0:
            # 10% corner-biased random matrices to hit extreme combinations.
            a = rng.choice(special_vals, size=(n, n))
            b = rng.choice(special_vals, size=(n, n))
        else:
            a = rng.integers(-128, 128, size=(n, n), dtype=np.int16).astype(np.int8)
            b = rng.integers(-128, 128, size=(n, n), dtype=np.int16).astype(np.int8)
        all_cases.append((f"rand_{idx}", a, b, matmul_int8_to_int32(a, b)))

    out_dir.mkdir(parents=True, exist_ok=True)
    a_lines: List[str] = []
    b_lines: List[str] = []
    c_lines: List[str] = []
    for _, a, b, c in all_cases:
        a_lines.extend(hex_u8(v) for v in a.reshape(-1))
        b_lines.extend(hex_u8(v) for v in b.reshape(-1))
        c_lines.extend(hex_u32(v) for v in c.reshape(-1))

    (out_dir / f"a_n{n}.hex").write_text("\n".join(a_lines) + "\n", encoding="ascii")
    (out_dir / f"b_n{n}.hex").write_text("\n".join(b_lines) + "\n", encoding="ascii")
    (out_dir / f"c_n{n}.hex").write_text("\n".join(c_lines) + "\n", encoding="ascii")

    return {
        "N": n,
        "seed": seed,
        "directed_count": len(directed),
        "random_count": num_random,
        "total_cases": len(all_cases),
        "directed_names": [name for name, _, _ in directed],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate systolic array test vectors.")
    parser.add_argument("--num-random", type=int, default=1000, help="Random matrices per N")
    parser.add_argument("--seed", type=int, default=42, help="Base RNG seed")
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=Path(__file__).resolve().parent.parent / "verification" / "test_vectors",
    )
    args = parser.parse_args()

    meta = {
        "n2": generate_suite(2, args.num_random, args.seed + 1000, args.out_dir),
        "n4": generate_suite(4, args.num_random, args.seed, args.out_dir),
    }
    meta_path = args.out_dir / "meta.json"
    meta_path.write_text(json.dumps(meta, indent=2) + "\n", encoding="ascii")
    print(f"Generated vectors in {args.out_dir}")
    print(f"  N=2: {meta['n2']['directed_count']} directed + {meta['n2']['random_count']} random = {meta['n2']['total_cases']}")
    print(f"  N=4: {meta['n4']['directed_count']} directed + {meta['n4']['random_count']} random = {meta['n4']['total_cases']}")


if __name__ == "__main__":
    main()
