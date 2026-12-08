# -eval and -unprotect in one call, the SDC of -eval has the command of -eval, -unprotect then ends the network
# -unprotect warns of no experimental pass
# flatten keeps the scope of a clock on a hierarchical pin
source test/lib/check.tcl
link_top test/data/flat.v
create_clock -name hc -period 10 [get_pins u1/u2/y]
set_max_delay 3 -to [get_pins u1/r/D]
yosys flatten
set path [temp_file {}]
set log [log_of opensta_net -eval [subst -nocommands {
	set_false_path -through [get_cells u1/u2/k]
	write_sdc -no_timestamp $path
}] -unprotect]
check_eq [lost_cmds $log] {}
check_eq [count_lines $log {*experimental*}] 0
set sdc [regsub -all {\s*\\\n\s*} [read_file $path] " "]
file delete $path
check_eq [count_lines $sdc {create_clock -name hc -period 10.0000 [get_pins {u1/u2/y}]}] 1
check_eq [count_lines $sdc {set_false_path -through [get_cells {u1/u2/k}]}] 1
yosys select -assert-none t:\$barrier
check_eq [sta::network_is_linked] 0
# -eval drops the .ys quotes of one token only
check_eq [yosys {opensta_net -eval "concat a b"}] {a b}
check_eq [sta {"concat"; concat "a"}] {a}
# a repeated value option is an error
check_eq [count_lines [error_of {log_of opensta_net -eval {set e 1} -eval {set e 2}}] {*option -eval given more than once.}] 1
