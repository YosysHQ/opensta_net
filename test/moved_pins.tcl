# passes move pins behind new logic
source test/lib/check.tcl
link_moved_pins
create_clock -name clk -period 10 [get_ports clk]
set_false_path -rise_from [get_pins rn_reg/C]
set_false_path -to [get_pins {re_reg/D s_reg/D}]
set_max_delay 9 -from [get_pins rn_reg/C]
set_disable_timing -from C -to Q [get_cells s_reg]
set_disable_timing [get_cells re_reg]
set_disable_timing [get_timing_edges -from [get_pins rn_reg/C] -to [get_pins rn_reg/Q]]
group_path -name g -to [get_pins re_reg/D]
# dfflibmap puts an inverter before the rn clock
# it puts a mux before D of re
yosys dfflibmap -liberty $nangate
yosys abc -liberty $nangate
yosys insbuf -buf BUF_X1 A Z
# the sync keeps the -from edge, -to endpoints, arc ports, timing edge
check_eq [sync_losses [log_of opensta_net]] 0
set sdc [written_sdc]
check_eq [count_lines $sdc {set_false_path -fall_from [get_pins {rn_reg/CK}]}] 1
check_eq [count_lines $sdc {set_false_path -to [get_pins {s_reg/D}]}] 1
check_eq [count_lines $sdc {set_false_path -through [get_pins {*/B}] -to [get_pins {re_reg/D}]}] 1
check_eq [count_lines $sdc {group_path -name g -through [get_pins {*/B}] -to [get_pins {re_reg/D}]}] 1
check_eq [count_lines $sdc {set_max_delay -from [get_pins {rn_reg/CK}] 9.0000}] 1
check_eq [count_lines $sdc {set_disable_timing -from {CK} -to {Q} [get_cells {s_reg}]}] 1
check_eq [count_lines $sdc {set_disable_timing [get_timing_edges -from [get_pins {rn_reg/CK}] -to [get_pins {rn_reg/Q}]]}] 1
check_eq [count_lines $sdc {set_disable_timing [get_cells {re_reg}]}] 1
check_eq [count_lines $sdc {set_disable_timing [get_cells *}] 1
# -rise_from behind an inverter with no timing_sense keeps only the real edge
yosys design -reset
link_moved_pins
create_clock -name clk -period 10 [get_ports clk]
set_false_path -rise_from [get_pins rn_reg/C]
yosys dfflibmap -liberty $nangate
check_eq [llength [find_timing_paths -from [get_pins rn_reg/CK] -to [get_pins s_reg/D]]] 1
