# replay of one command, tokens -> new objects

# the loads of a ref that is a wire now keep its paths, clock, value and edges
proc ::ysta::wire_as {cmd option} {
	if {[dict exists $::ysta::wire_as_by_cmd $cmd]} { return [dict get $::ysta::wire_as_by_cmd $cmd] }
	if {[string match *through $option] || $option eq "-reference_pin"} { return pins }
	return none
}
# an option with a pin behind new logic becomes one list of words per command to run
#   -to P      -> -through P -to the path ends after P, the paths stay the same
#   -from P    -> -from the starts that P clocks
#   -rise_from -> the starts behind inverting logic get -fall_from
proc ::ysta::moved_end_words {option word} {
	lassign [moved_ends $option $word] kept moved ends starts inverted_starts
	if {$moved eq {}} return
	lappend kept {*}$starts
	set commands {}
	if {$option eq "-from"} {
		lappend kept {*}$inverted_starts
	} elseif {$inverted_starts ne {}} {
		lappend commands [list [string map {rise fall fall rise} $option] $inverted_starts]
	}
	if {$kept ne {}} { lappend commands [list $option $kept] }
	if {$ends ne {}} { lappend commands [list [string range $option 0 end-2]through $moved -to $ends] }
	return $commands
}
proc ::ysta::with_word {commands word moved} {
	if {$moved eq {}} { return [lmap words $commands { linsert $words end $word }] }
	set next {}
	foreach words $commands {
		# the moved end words take the place of the option
		foreach end_words $moved { lappend next [list {*}[lrange $words 0 end-1] {*}$end_words] }
	}
	return $next
}
proc ::ysta::has_token {word} { expr {[string first __ysta_ $word] >= 0} }
# a path has no constant pin
proc ::ysta::tie_as {cmd value option} {
	# group_path keeps a tied -through, stock groups by ends only
	if {$cmd in $::ysta::path_cmds && ($cmd ne "group_path" || ![string match *through $option])} { return nopath }
	if {$cmd ne "set_case_analysis"} { return keep }
	switch -- $value { 0 - zero { return zero } 1 - one { return one } default { return edge } }
}
proc ::ysta::run {cmd args} {
	set cell [lindex $args end]
	if {$cmd eq "set_disable_timing" && [llength $args] > 1 && [has_token $cell]} {
		return [uplevel #0 [linsert [moved_arc $cell [lrange $args 0 end-1]] 0 ::sta::$cmd]]
	}
	set commands {{}}
	# every word resolves before the first error stops the command, so the loss sees all lost objects
	foreach word $args {
		set option [lindex $commands 0 end]
		set moved {}
		set failed [catch {
			# only a lost clock leaves an empty word, resolve makes it an error
			if {$word eq {}} { resolve {} }
			if {[has_token $word]} {
				set is_path_end [expr {$cmd in $::ysta::path_cmds && $option in $::ysta::path_end_options}]
				# resolve first, so a vacuous moved end does not hide a lost object of the word
				set resolved [resolve $word [wire_as $cmd $option] [tie_as $cmd [lindex $args 0] $option]]
				if {$is_path_end} { set moved [moved_end_words $option $word] }
				set word $resolved
				# a pin with several loads behind its barrier is one clock, the command takes one
				if {$option eq "-reference_pin"} { set word [lrange $word 0 0] }
			}
		} error]
		if {$failed && ![info exists first_error]} { set first_error $error }
		set commands [with_word $commands $word $moved]
	}
	if {[info exists first_error]} { error $first_error }
	# A -net delay joins two cells, so it stays whole
	if {$cmd eq "set_assigned_check" || "-cell" in $args} { set commands [concat {*}[lmap words $commands { per_cell $words }]] }
	# Stock set_property takes one object, a copied cell gives two
	if {$cmd eq "set_property" && [llength [lindex $commands 0 0]] > 1} {
		set commands [lmap object [lindex $commands 0 0] { lreplace [lindex $commands 0] 0 0 $object }]
	}
	if {$cmd in {set_assigned_check set_assigned_delay}} { return [run_arc_delays $cmd $commands] }
	# sdc_file_line of OpenSTA reads the text of each command on the stack as a list, so no {*} here
	foreach words $commands {
		uplevel #0 [linsert $words 0 ::sta::$cmd]
		if {$cmd in $::ysta::overriding_cmds} { lappend ::ysta::ran_points [path_points $cmd $words] }
	}
}
# Mode, command, matched flags and sorted path objects
proc ::ysta::path_points {cmd words} {
	set points [list [::sta::cmd_mode_name] $cmd]
	for {set at 0} {$at < [llength $words]} {incr at} {
		set word [lindex $words $at]
		if {$word in {-setup -hold -rise -fall}} { lappend points $word }
		if {[regexp {^-(rise_|fall_)?(from|through|to)$} $word]} { lappend points $word [lsort -unique [lindex $words [incr at]]] }
	}
	return $points
}
# A cell copy shares the input pin refs, see ownPins
# Stock needs an arc for each pin pair, so each cell runs alone
proc ::ysta::per_cell {words} {
	set cells {}
	foreach word $words {
		if {[::sta::is_object [lindex $word 0]]} { foreach pin $word { dict set cells [$pin instance] {} } }
	}
	set commands {}
	foreach cell [dict keys $cells] {
		set cell_words {}
		foreach word $words {
			if {[::sta::is_object [lindex $word 0]]} { set word [lmap pin $word { if {[$pin instance] ne $cell} continue; set pin }] }
			lappend cell_words $word
		}
		# A copy drives a new wire, so it has no -to pin
		if {{} ni $cell_words} { lappend commands $cell_words }
	}
	# If no cell has all pin words, stock reports the loss
	if {$commands eq {}} { return [list $words] }
	return $commands
}
# Hold arc writes, stock stops midway at a missing arc
proc ::ysta::run_arc_delays {cmd commands} {
	set ::ysta::arc_delays {}
	rename ::sta::set_arc_delay ::ysta::set_arc_delay_now
	proc ::sta::set_arc_delay {args} { lappend ::ysta::arc_delays $args }
	try {
		foreach words $commands { uplevel #0 [linsert $words 0 ::sta::$cmd] }
	} finally {
		rename ::sta::set_arc_delay {}
		rename ::ysta::set_arc_delay_now ::sta::set_arc_delay
	}
	foreach arc_delay $::ysta::arc_delays { ::sta::set_arc_delay {*}$arc_delay }
}
