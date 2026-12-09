# stock commands that we wrap or refuse

# OpenSTA crashes on an empty first argument
proc ::ysta::skip_empty {cmd first args} {
	if {[llength $first]} { tailcall $cmd $first {*}$args }
}
foreach cmd {set_clock_sense_cmd find_fanin_pins find_fanin_insts find_fanout_pins find_fanout_insts} {
	if {[catch {rename ::sta::$cmd ::sta::ysta_$cmd} err]} { error "cannot wrap $cmd: $err" }
	interp alias {} ::sta::$cmd {} ::ysta::skip_empty ::sta::ysta_$cmd
}
foreach {why cmds} {
	{network edits are not supported, edit the design in yosys.}
	{read_verilog_cmd clear_network make_instance_cmd delete_instance_cmd replace_cell_cmd make_net_cmd
	 delete_net_cmd connect_pin_cmd disconnect_pin_cmd make_port_pin_cmd}
	{it would clear the constraints, the next opensta_net call rebuilds the network.} network_changed
	{the STA instance belongs to opensta_net.} delete_all_memory
} { foreach cmd $cmds { proc ::sta::$cmd {args} [list error "Error: 2929 [regsub {_cmd$} $cmd {}]: $why"] } }
# sdc_file_line needs include_file called in a proc
proc ::sta::ysta_include {file} { include_file $file 0 0 }
