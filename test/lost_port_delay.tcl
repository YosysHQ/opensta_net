# Losing a port delay that replaced a kept one brings neither back
source test/lib/check.tcl
link_top test/data/simple.v
create_clock -name c -period 10 [get_ports clk]
create_clock -name v -period 10
set_input_delay -clock c -source_latency_included 1 [get_ports in]
set_input_delay 2 [get_ports in] -clock v -source_latency_included
delete_clock v
yosys add -wire w1 top
check_eq [sync_losses [log_of opensta_net]] 1
check_eq [count_lines [written_sdc] "set_input_delay *"] 0
