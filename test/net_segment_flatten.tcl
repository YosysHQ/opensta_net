# -through a top net is its segment, flatten must not widen it to the nets of the scopes
source test/lib/check.tcl
yosys read_verilog test/data/two_blocks.v
yosys hierarchy -top top
yosys proc
yosys techmap
yosys rename -wire -suffix _reg {t:$_*DFF*}
yosys opensta_net -liberty test/data/moved_pins.lib -link
create_clock -name clk -period 10 [get_ports clk]
set_false_path -through [get_nets n]
# u0 to the top register is false, u0 to u1 and u0 to itself do not leave the driver side
proc paths {from to} { llength [find_timing_paths -from [get_cells $from] -to [get_cells $to]] }
check_eq [list [paths u0/r_reg t_reg] [paths u0/r_reg u1/r_reg] [paths u0/r_reg u0/r_reg]] {0 1 1}
yosys flatten
check_eq [lost_cmds [log_of opensta_net]] {}
check_eq [list [paths u0/r_reg t_reg] [paths u0/r_reg u1/r_reg] [paths u0/r_reg u0/r_reg]] {0 1 1}
