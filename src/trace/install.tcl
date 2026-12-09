# traces on stock constraint commands, after watch.tcl for the trace order

# traces and no wrapper procs, namespace import binds the command, so a rename leaves the import unwrapped
foreach cmd [array names ::sta::cmd_args] {
	if {[info commands ::sta::$cmd] eq {}} continue
	if {![regexp {^(create_|set_|unset_|delete_|group_path)} $cmd]} {
		trace add execution ::sta::$cmd enter ::ysta::check_script_handles
		continue
	}
	if {$cmd in {delete_from_list delete_instance delete_net set_cmd_units set_mode set_scene}} continue
	trace add execution ::sta::$cmd enter ::ysta::enter
	# the last trace runs first, a refused handle then leaves nothing in entered
	trace add execution ::sta::$cmd enter ::ysta::check_handles
	trace add execution ::sta::$cmd leave ::ysta::record
	interp alias {} ::ysta::sdc::$cmd {} ::ysta::run $cmd
}
