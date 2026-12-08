# a sync keeps the constraints, scene and order of each mode
source test/lib/check.tcl
link_top test/data/simple.v
# set_mode moves the only scene away from mA
set_mode mA
define_scene default -mode mA -liberty simple
create_clock -name ca -period 10 [get_ports clk]
set_mode mB
yosys add -wire w top
yosys opensta_net
check_eq [lsort [all_clocks]] {}
set_mode mA
check_eq [get_name [all_clocks]] ca
# scenes that share a mode give no warning 1556
define_scene s1 -mode mA -liberty simple
define_scene s2 -mode mA -liberty simple
define_scene s3 -mode mB -liberty simple
set_scene s2
set_max_delay 2 -from [get_ports in] -to [get_ports out]
set_scene s3
create_clock -name cb -period 20 [get_ports clk]
set_multicycle_path 3 -setup -from [get_clocks cb]
foreach scene {s2 s3} {
	set_scene $scene
	yosys add -wire w$scene top
	check_eq [count_lines [log_of opensta_net] {Warning 1556: *}] 0
	check_eq [get_name [sta::cmd_scene]] $scene
}
# the tighter exception of mA does not move before the clock of mB
check_eq [count_lines [written_sdc] {set_multicycle_path -setup -from [get_clocks {cb}] 3}] 1
