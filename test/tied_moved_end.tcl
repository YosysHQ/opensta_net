# One end gets a mux, the tied end leaves once
source test/lib/check.tcl
link_moved_pins
set_false_path -to [get_pins {re_reg/D s_reg/D}]
group_path -name g -to [get_pins {re_reg/D s_reg/D}]
# Tying rn puts s_reg/D on a constant
yosys delete top/rn_reg
yosys connect -set rn 1'b0
yosys dfflibmap -liberty $::nangate
check_eq [count_lines [log_of opensta_net] {*dropped s_reg/D from it: *}] 2
check_eq [lsearch -all -inline [split [written_sdc] \n] {*s_reg/D*}] {}
