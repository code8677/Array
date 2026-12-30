# -----------------------------------------------------------------------------
# File: scripts/vivado_synth.tcl
# Description:
#   Out-of-context Xilinx Vivado synthesis & timing report script for a generic
#   Xilinx 7-series device (Artix-7 xc7a100tcsg324-1). Run from repository root:
#     vivado -mode batch -source scripts/vivado_synth.tcl -tclargs 4
#     vivado -mode batch -source scripts/vivado_synth.tcl -tclargs 2
#     vivado -mode batch -source scripts/vivado_synth.tcl -tclargs 8
# -----------------------------------------------------------------------------

set N_VAL 4
if {$argc >= 1} {
    set N_VAL [lindex $argv 0]
}

set PART "xc7a100tcsg324-1"
set OUT_DIR "reports/synthesis/vivado_n${N_VAL}"
file mkdir $OUT_DIR

set RTL_FILES [list \
    rtl/pe.sv \
    rtl/systolic_array.sv \
    rtl/input_skew.sv \
    rtl/controller_fsm.sv \
    rtl/matrix_buffers.sv \
    rtl/axi4lite_slave.sv \
    rtl/top.sv \
]

read_verilog -sv $RTL_FILES
read_xdc constraints/timing.xdc

synth_design -top top -part $PART -generic "N=${N_VAL}" -mode out_of_context

# Generate synthesis, timing, critical-path, and power reports.
report_utilization        -file "${OUT_DIR}/utilization.rpt"
report_utilization -hierarchical -file "${OUT_DIR}/utilization_hier.rpt"
report_timing_summary     -max_paths 10 -file "${OUT_DIR}/timing_summary.rpt"
report_timing -sort_by slack -max_paths 5 -path_type full -file "${OUT_DIR}/critical_paths.rpt"
report_power              -file "${OUT_DIR}/power_est.rpt"

write_checkpoint -force "${OUT_DIR}/post_synth.dcp"
puts "Vivado OOC synthesis completed for N=${N_VAL} on ${PART}. Reports in ${OUT_DIR}."
