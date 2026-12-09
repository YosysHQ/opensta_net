# mode switching for the replay

proc ::ysta::mode_exists {mode} { ::sta::is_object [::sta::find_mode $mode] }
# set_cmd_mode warns 1556 on a shared mode
proc ::ysta::use_mode {mode} {
	if {[::sta::cmd_mode_name] eq $mode} return
	# set_mode can move the scene away
	foreach scene [::sta::find_mode_scenes_matching * [list [::sta::find_mode $mode]]] {
		::sta::set_cmd_scene $scene
		if {[::sta::cmd_mode_name] eq $mode} return
	}
	::sta::set_cmd_mode $mode
}
# a new mode deletes a lone default
proc ::ysta::drop_deleted_default {args} {
	if {[mode_exists default]} return
	foreach {name index} {kept {0 0} captured 0 hier_disables 0} {
		set ::ysta::$name [lsearch -all -inline -not -exact -index $index [set ::ysta::$name] default]
	}
}
trace add execution ::sta::set_cmd_mode leave ::ysta::drop_deleted_default
