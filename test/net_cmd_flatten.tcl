# flatten keeps the scope of a net, net-only commands stay on it
source test/lib/check.tcl
link_top test/data/flat.v
set_load 0.1 [get_nets u1/u2/y]
set_resistance 5 [get_nets u1/u2/y]
set_timing_derate -net_delay -early 0.9 [get_nets u1/u2/y]
set_voltage -object_list [get_nets u1/u2/y] 1.1
yosys flatten
check_eq [lost_cmds [log_of opensta_net]] {}
