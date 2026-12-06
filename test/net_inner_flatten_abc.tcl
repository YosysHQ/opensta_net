# A -through scope port net survives flatten and abc in one epoch
# Its net reaches u0 and u1, so flatten keeps both
source test/lib/check.tcl
yosys read_verilog test/data/two_blocks.v
yosys hierarchy -top top
yosys proc
yosys techmap
yosys rename -wire -suffix _reg {t:$_*DFF*}
yosys opensta_net -liberty test/data/moved_pins.lib
yosys opensta_net -liberty $nangate -link
create_clock -name clk -period 10 [get_ports clk]
set_false_path -through [get_nets u1/a]
proc paths {from to} { llength [find_timing_paths -from [get_cells $from] -to [get_cells $to]] }
# only paths into u1 are false
check_eq [list [paths u0/r_reg t_reg] [paths u0/r_reg u1/r_reg]] {1 0}
yosys flatten
yosys abc -liberty $nangate
check_eq [lost_cmds [log_of opensta_net]] {}
check_eq [list [paths u0/r_reg t_reg] [paths u0/r_reg u1/r_reg]] {1 0}
