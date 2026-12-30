#!/usr/bin/env bash
set -euo pipefail

echo "=== Step 1: Python Golden Model & Vectors ==="
python3 python/golden_model.py
python3 python/generate_vectors.py --num-random 1000 --seed 42
python3 python/performance_analysis.py --freq-mhz 100 --iters 5000

echo "=== Step 2: Verilator Lint ==="
bash scripts/run_verilator.sh

echo "=== Step 3: Icarus Verilog Unit + Top Regressions ==="
bash scripts/run_iverilog.sh

echo "=== ALL TESTS PASSED ==="
