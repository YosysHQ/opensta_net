# flatten keeps the scope of a hierarchical pin, the pin stays
source test/lib/check.tcl
link_top test/data/flat.v
create_clock -name hc -period 10 [get_pins u1/u2/y]
set_false_path -through [get_pins u1/u2/a]
set_case_analysis 1 [get_pins u1/a]
set_false_path -from [get_pins u1/a]
yosys flatten
check_eq [lost_cmds [log_of opensta_net]] {}
yosys add -wire extra top
check_eq [sync_losses [log_of opensta_net]] 0
set sdc [written_sdc]
check_eq [count_lines $sdc {create_clock -name hc -period 10.0000 [get_pins {u1/u2/y}]}] 1
check_eq [count_lines $sdc {set_false_path -through [get_pins {u1/u2/a}]}] 1
check_eq [count_lines $sdc {set_case_analysis 1 [get_pins {u1/a}]}] 1
