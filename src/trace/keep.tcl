# commands write_sdc omits, kept for the next capture

# a command can delete a clock, so a kept command has no clock handle, only a getter by name
proc ::ysta::enter {cmd op} {
	foreach clock [regexp -all -inline {\m_[0-9a-f]+_p_Clock\M} $cmd] {
		set cmd [string map [list $clock [list "\[get_clocks [list [get_name $clock]]\]"]] $cmd]
	}
	lappend ::ysta::entered $cmd
}
proc ::ysta::record {cmd code result op} {
	set named [lindex $::ysta::entered end]
	set ::ysta::entered [lrange $::ysta::entered 0 end-1]
	if {$code != 0} return
	keep [namespace tail [lindex $cmd 0]] $cmd $named
}
proc ::ysta::keep {name cmd named} {
	set family [list [::sta::cmd_mode_name]]
	if {[dict exists $::ysta::families $name]} { lappend family [dict get $::ysta::families $name] }
	if {$name in {set_input_delay set_output_delay}} { drop_replaced $family $cmd }
	set family_is_kept [expr {[llength $family] == 2 && [lsearch -exact -index 0 $::ysta::kept $family] >= 0}]
	if {!$family_is_kept && ![unwritten $name $cmd]} return
	lappend ::ysta::kept [list $family [activity_as_density [lreplace $named 0 0 $name]] [unit_scales]]
}
# replay in the units of the first run
proc ::ysta::unit_scales {} {
	concat {*}[lmap unit {time capacitance resistance voltage current power distance} { list $unit [::sta::unit_scale $unit] }]
}
proc ::ysta::set_unit_scales {scales} {
	foreach {unit scale} $scales { ::sta::set_cmd_unit_scale $unit $scale }
}
# Drop kept delays that a new port delay replaces
# Else a replay that loses it brings them back
proc ::ysta::drop_replaced {family cmd} {
	if {[lsearch -exact -index 0 $::ysta::kept $family] < 0} return
	lassign [port_delay_words $cmd] args add_delay
	if {$add_delay} return
	set ports [lindex $args end]
	# Keep the family from its first unwritten command on, like a replay
	set started 0
	set ::ysta::kept [lmap item $::ysta::kept {
		lassign $item item_family item_cmd
		if {$item_family eq $family} {
			set others [lmap port [lindex [port_delay_words $item_cmd] 0 end] { if {$port in $ports} continue; set port }]
			if {$others eq {} || (!$started && ![unwritten [lindex $item_cmd 0] $item_cmd])} continue
			set started 1
		}
		set item
	}]
}
# Positional words of a port delay and its -add_delay flag
proc ::ysta::port_delay_words {cmd} {
	set args [lrange $cmd 1 end]
	::sta::parse_key_args [lindex $cmd 0] args keys {-clock -reference_pin} \
		flags {-rise -fall -max -min -clock_fall -add_delay -source_latency_included -network_latency_included} 0
	list $args [info exists flags(-add_delay)]
}
proc ::ysta::unwritten {name cmd} {
	# a rebuild drops the set_property of these objects, so we keep it
	if {$name eq "set_property"} {
		# no object gives an empty type
		return [expr {[::sta::object_type [lindex $cmd 1]] in {Pin Instance Net Clock Port}}]
	}
	# write_sdc omits the global one
	if {$name eq "set_min_pulse_width"} { return [expr {[llength [lsearch -all -not -glob $cmd -*]] == 2}] }
	if {$name in $::ysta::unwritten_cmds} { return 1 }
	if {![dict exists $::ysta::unwritten_options $name]} { return 0 }
	# OpenSTA takes a prefix of an option, same match as its parse_key_args
	set options [dict get $::ysta::unwritten_options $name]
	foreach word $cmd {
		if {[::sta::is_keyword_arg $word] && [lsearch -glob $options $word*] >= 0} { return 1 }
	}
	return 0
}
# OpenSTA divides -activity by the min clock period of now, a later run would take another period
proc ::ysta::activity_as_density {cmd} {
	set at [lsearch -exact $cmd -activity]
	if {[lindex $cmd 0] ne "set_power_activity" || $at < 0} { return $cmd }
	set period [::sta::time_sta_ui [::sta::clock_min_period [::sta::cmd_mode_name]]]
	set cmd [lreplace $cmd $at $at+1 -density [expr {[lindex $cmd $at+1] / $period}]]
	set at [lsearch -exact $cmd -clock]
	if {$at >= 0} { set cmd [lreplace $cmd $at $at+1] }
	return $cmd
}
# undone by remove_delay_slew_annotations
proc ::ysta::drop_assigned {args} {
	set ::ysta::reads [lsearch -all -inline -not -exact $::ysta::reads read_sdf_file]
	foreach name {kept captured} {
		set ::ysta::$name [lsearch -all -inline -not -regexp -index 1 [set ::ysta::$name] {^(::)?(sta::)?set_assigned_}]
	}
}
trace add execution ::sta::remove_delay_slew_annotations leave ::ysta::drop_assigned
