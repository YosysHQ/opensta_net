# -source runs in the OpenSTA interpreter, it has no yosys command
# the capture of a failed call has the commands before the error
source test/lib/check.tcl
link_top test/data/simple.v
set log [error_of {log_of opensta_net -source [temp_file {
	set_false_path -through [get_pins u_inv1/Y]
	error "sourced [info commands yosys] [info commands rtlil::*]."
}]}]
check_eq [count_lines $log {* sourced  .}] 1
yosys add -wire w top
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [count_lines [written_sdc] {set_false_path -through [get_pins {u_inv1/Y}]}] 1
# A later message doesn't name a sourced file
check_eq [count_lines [error_of {log_of opensta_net -eval set_clock_uncertainty}] {*Error 420: missing uncertainty value.}] 1
# messages give the real file and line, also after a nested source
# a name that looks like an option or a redirect is a file
set here [pwd]
set dir [temp_file {}]
file delete $dir
file mkdir $dir
cd $dir
foreach {name text} [list -e "\n\nreport_net -bogus x\n" >y.tcl "catch {source -e}\n\nreport_net -bogus x\n"] {
	set file [open $name w]
	puts -nonewline $file $text
	close $file
	check_eq [count_lines [error_of {log_of opensta_net -source $name}] "*$name line 3, report_net -bogus*"] 1
}
cd $here
file delete -force $dir
