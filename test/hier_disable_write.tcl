# write_sdc keeps a hierarchical pin disable, OpenSTA alone omits it
source test/lib/check.tcl
yosys read_verilog test/data/hier_thru.v
yosys hierarchy -top top
yosys proc
yosys techmap
yosys opensta_net -liberty test/data/moved_pins.lib -link
set_disable_timing [get_pins u/a]
set path [temp_file {}]
write_sdc -no_timestamp $path
check_eq [count_lines [read_file $path] {set_disable_timing *u/a*}] 1
# a rebuild keeps it once
yosys add -wire extra top
write_sdc -no_timestamp $path
check_eq [count_lines [read_file $path] {set_disable_timing *u/a*}] 1
# -map_hpins writes leaf pins only
write_sdc -no_timestamp -map_hpins $path
check_eq [count_lines [read_file $path] {set_disable_timing *u/a*}] 0
# set_mode deletes a lone default mode, a new default gets none of its items
set_load -subtract_pin_load 2 [get_nets y]
set_mode mA
set_mode default
yosys add -wire extra2 top
check_eq [lsearch -all -inline -glob [split [written_sdc] \n] set_*] {}
