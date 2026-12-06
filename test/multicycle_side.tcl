# A sync keeps multicycle clock sides and a path margin
source test/lib/check.tcl
link_top test/data/simple.v
create_clock -name clk -period 10 [get_ports clk]
set_multicycle_path -setup -start 2 -to [get_pins u_inv1/A] -comment s
set_multicycle_path -hold -end 1 -to [get_pins u_inv2/A] -comment e
set_path_margin -setup 0.5 -to [get_pins u_inv1/A]
set before [written_sdc]
check_eq [count_lines $before {set_multicycle_path -setup -start *}] 1
check_eq [count_lines $before {set_path_margin *}] 1
yosys add -wire extra top
check_eq [lost_cmds [log_of opensta_net]] {}
check_eq [written_sdc] $before
