#!/usr/bin/env bash
set -euo pipefail

mkdir -p reports/simulation
RTL=(rtl/pe.sv rtl/systolic_array.sv rtl/input_skew.sv rtl/controller_fsm.sv rtl/matrix_buffers.sv rtl/axi4lite_slave.sv rtl/top.sv)

echo "=== Unit Testbenches (Icarus Verilog -g2012) ==="
iverilog -g2012 -Wall -o reports/simulation/pe_tb.vvp rtl/pe.sv tb/pe_tb.sv && vvp reports/simulation/pe_tb.vvp
iverilog -g2012 -Wall -o reports/simulation/systolic_array_tb.vvp rtl/pe.sv rtl/systolic_array.sv tb/systolic_array_tb.sv && vvp reports/simulation/systolic_array_tb.vvp
iverilog -g2012 -Wall -o reports/simulation/input_skew_tb.vvp rtl/input_skew.sv tb/input_skew_tb.sv && vvp reports/simulation/input_skew_tb.vvp
iverilog -g2012 -Wall -o reports/simulation/controller_tb.vvp rtl/controller_fsm.sv tb/controller_tb.sv && vvp reports/simulation/controller_tb.vvp
iverilog -g2012 -Wall -o reports/simulation/matrix_buffers_tb.vvp rtl/matrix_buffers.sv tb/matrix_buffers_tb.sv && vvp reports/simulation/matrix_buffers_tb.vvp
iverilog -g2012 -Wall -o reports/simulation/axi4lite_tb.vvp rtl/matrix_buffers.sv rtl/axi4lite_slave.sv tb/axi4lite_tb.sv && vvp reports/simulation/axi4lite_tb.vvp

echo "=== Top-Level Regressions (N=4 and N=2, 1000+ random tests each) ==="
iverilog -g2012 -Wall -Iverification -Ptop_tb.N=4 -o reports/simulation/top_n4.vvp "${RTL[@]}" verification/assertions.sv verification/coverage.sv tb/top_tb.sv && vvp reports/simulation/top_n4.vvp
iverilog -g2012 -Wall -Iverification -Ptop_tb.N=2 -o reports/simulation/top_n2.vvp "${RTL[@]}" verification/assertions.sv verification/coverage.sv tb/top_tb.sv && vvp reports/simulation/top_n2.vvp
