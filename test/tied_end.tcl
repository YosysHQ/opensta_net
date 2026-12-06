# A tied path end is reported next to a loss
source test/lib/check.tcl
link_moved_pins
set_max_delay 5 -to [get_pins {rn_reg/D re_reg/D s_reg/D}]
# Deleting rn_reg loses rn_reg/D, tying rn ties s_reg/D
yosys delete top/rn_reg
yosys connect -set rn 1'b0
check_eq [count_lines [log_of opensta_net] {*lost or changed: applied without rn_reg/D, dropped s_reg/D on a constant}] 1
