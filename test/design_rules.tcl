# A design rule on current_design stays after a sync
source test/lib/check.tcl
link_top test/data/simple.v
sta {set_max_fanout 4 [current_design]}
yosys add -wire w1 top
check_eq [count_lines [written_sdc] {set_max_fanout * [current_design]}] 1
