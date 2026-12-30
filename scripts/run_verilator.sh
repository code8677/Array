#!/usr/bin/env bash
set -euo pipefail

VERILATOR_BIN="${VERILATOR_BIN:-verilator}"
RTL=(rtl/pe.sv rtl/systolic_array.sv rtl/input_skew.sv rtl/controller_fsm.sv rtl/matrix_buffers.sv rtl/axi4lite_slave.sv rtl/top.sv)

for N_VAL in 2 4 8; do
  echo "=== Verilator Lint (N=${N_VAL}) ==="
  "${VERILATOR_BIN}" --lint-only -Wall -GN="${N_VAL}" --top-module top "${RTL[@]}"
done
echo "All Verilator lint checks passed."
