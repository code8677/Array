# -----------------------------------------------------------------------------
# File: constraints/timing.xdc
# Target: Generic Xilinx 7-series FPGA (e.g., Artix-7 xc7a100tcsg324-1)
#
# NOTE: The 10.000 ns (100.0 MHz) clock period below is an ASSUMED initial
# constraint for out-of-context / synthesis exploration, NOT a measured Vivado
# maximum frequency (Fmax). Replace I/O delays with real board/SoC interconnect
# budgets when integrating onto a physical device.
# -----------------------------------------------------------------------------

# Primary AXI4-Lite clock: 100.0 MHz (10.000 ns period) -- ASSUMED CONSTRAINT
create_clock -name s_axi_aclk -period 10.000 -waveform {0.000 5.000} [get_ports s_axi_aclk]

# Assumed clock uncertainty (jitter + margin)
set_clock_uncertainty 0.250 [get_clocks s_axi_aclk]

# Assumed external I/O timing budgets (20% of period = 2.000 ns)
set axi_inputs [remove_from_collection [all_inputs] [get_ports s_axi_aclk]]
set_input_delay  -clock s_axi_aclk -max 2.000 $axi_inputs
set_input_delay  -clock s_axi_aclk -min 0.500 $axi_inputs

set_output_delay -clock s_axi_aclk -max 2.000 [all_outputs]
set_output_delay -clock s_axi_aclk -min 0.500 [all_outputs]
