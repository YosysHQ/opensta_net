# replay, see resolveAndApply

proc ::ysta::run_scripts {space scripts} {
	set lost 0
	set last_scales {}
	set by_points {}
	foreach item $scripts {
		lassign $item mode text scales
		use_mode $mode
		# usually shared
		if {$scales ne $last_scales} {
			set_unit_scales $scales
			set last_scales $scales
		}
		set ::ysta::ran_points {}
		set failed [catch {namespace eval $space $text} error]
		# one line for the log text, a user word of a kept script can have a backslash-newline
		set log_text [short_numbers [string trim [regsub -all {\s+} [string map {"\\\n" " "} $text] { }]]]
		incr lost [loss $failed $error $log_text]
		note_overrides by_points $log_text
	}
	return $lost
}
# 4 digits in log texts, like write_sdc
proc ::ysta::short_numbers {text} {
	set map {}
	foreach number [lsort -unique [regexp -all -inline {\m\d+\.\d{20}\M} $text]] { lappend map $number [format %.4f $number] }
	return [string map $map $text]
}
# A later command on the same points drops the earlier
# by name, a shared dict copies on each set
proc ::ysta::note_overrides {by_points_var log_text} {
	upvar 1 $by_points_var by_points
	foreach points [lsort -unique $::ysta::ran_points] {
		if {[dict exists $by_points $points]} { loss 0 {} [dict get $by_points $points] "a later command on the same paths overrides it" }
		dict set by_points $points $log_text
	}
}
# A raw name with no object counts as lost
# unwritten commands are lost whole, others drop the name
proc ::ysta::not_found {cmd op} {
	lassign $cmd - id message
	if {$id ni {101 138} || ![regexp {'(.*)'} $message -> name]} return
	missing $name
	set entered [lindex $::ysta::entered end]
	if {$id == 138 || [namespace tail [lindex $entered 0]] in $::ysta::unwritten_cmds} { resolve {} }
	# drop it from the kept command too, so it warns once
	for {set at [llength $entered]} {[incr at -1] > 0} {} {
		set word [lindex $entered $at]
		if {[catch {lsearch -exact $word $name} found] || $found < 0} continue
		set word [lreplace $word $found $found]
		# nothing left
		if {$word eq {}} { resolve {} }
		lset ::ysta::entered end $at $word
		return
	}
}
proc ::ysta::apply {} {
	set scene [::sta::cmd_scene]
	set cmd_mode [::sta::cmd_mode_name]
	set scales [unit_scales]
	# sta_warn and sta_error add the script file and line to messages
	set script [info script]
	info script {}
	set ::ysta::kept {}
	trace add execution ::sta::sta_warn enter ::ysta::not_found
	try {
		set lost [run_scripts ::ysta::sdc $::ysta::captured]
	} finally {
		trace remove execution ::sta::sta_warn enter ::ysta::not_found
		set_unit_scales $scales
		info script $script
	}
	# the scene sets its own mode
	::sta::set_cmd_scene $scene
	use_mode $cmd_mode
	# a new clock can get the handle word of an old one, so the handles that the scripts got do not stay
	forget_handles {Clock Edge}
	return $lost
}
