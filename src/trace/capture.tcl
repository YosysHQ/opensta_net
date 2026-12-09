# write_sdc per mode -> token scripts -> kept commands

proc ::ysta::split_commands {text} {
	set commands {}
	set script {}
	foreach line [split $text \n] {
		append script $line \n
		if {[string index $line end] eq "\\" || ![info complete $script]} continue
		if {![regexp {^\s*(#|$)} $script]} { lappend commands $script }
		set script {}
	}
	# an incomplete command stays, its evaluation reports the error
	if {[string trim $script] ne {}} { lappend commands $script }
	return $commands
}
# Brace the raw -name up to the next option
# The raw clock of set_clock_uncertainty gets a getter
proc ::ysta::braced_name {script} {
	# joined first, else a line continuation after the name gets into the braces
	set script [string trim [string map {"\\\n" " "} $script]]
	if {[regexp {^(set_clock_uncertainty (?:-setup |-hold )?-?[0-9.]\S*) ([^[].*)$} $script -> head clock]} {
		set script "$head \[get_clocks [list $clock]\]"
	}
	if {![regexp {^(\S+) -name } $script head cmd]} { return $script }
	set from [string length $head]
	set to [string length $script]
	# A name with an option of its command still gets cut
	set next_by_cmd {create_clock add|period create_generated_clock add|source
		set_clock_groups asynchronous|logically_exclusive|physically_exclusive group_path (rise_|fall_)?(from|through|to)}
	# a raw name can hold a newline
	if {![dict exists $next_by_cmd $cmd]} { return $script }
	if {[regexp -indices -start $from "\\s+-([dict get $next_by_cmd $cmd])\\M" $script next]} { set to [lindex $next 0] }
	return [string replace $script $from $to-1 [list [string range $script $from $to-1]]]
}
proc ::ysta::written_scripts {mode} {
	close [file tempfile path]
	try {
		# exact to 1 ulp
		write_sdc -no_timestamp -digits 20 -mode $mode $path
		set file [open $path]
		fconfigure $file -encoding utf-8
		set scripts [lmap script [split_commands [read $file]] { braced_name $script }]
	} finally {
		catch {close $file}
		file delete $path
	}
	return $scripts
}
# the higher the tighter
proc ::ysta::tightness {script} {
	set signs {set_min_delay 1 set_max_delay -1 set_multicycle_path -1}
	if {![regexp {\S+} $script name] || ![dict exists $signs $name]} return
	# the value is the last word before -comment
	set value [lindex [regexp -all -inline {\S+} [regsub {\s+-comment\s+(\{.*\}|\S+)$} $script {}]] end]
	if {![string is double -strict $value]} return
	expr {[dict get $signs $name] * $value}
}
# OpenSTA takes the later path exception on a shared path, so the tightest goes last
proc ::ysta::tightest_last {commands} {
	set places {}
	set by_tightness {}
	for {set at 0} {$at < [llength $commands]} {incr at} {
		set tightness [tightness [lindex $commands $at 1]]
		if {$tightness eq {}} continue
		lappend places $at
		lappend by_tightness [list $tightness [lindex $commands $at]]
	}
	foreach place $places sorted [lsort -real -index 0 $by_tightness] { lset commands $place [lindex $sorted 1] }
	return $commands
}
# Tokens of commands with any -through, see keeps_reach
proc ::ysta::through_tokens {} {
	set words {}
	foreach item [lsearch -all -inline -regexp -index 1 $::ysta::captured {\s-(rise_|fall_)?through\s}] {
		lappend words {*}[regexp -all -inline {__ysta_tok_\d+} [lindex $item 1]]
	}
	return $words
}
# an error keeps the last capture
proc ::ysta::capture {args} {
	set written {}
	set scales [unit_scales]
	foreach mode $args {
		# per mode, exceptions stay after their clocks
		set scripts [lmap script [written_scripts $mode] { list $mode $script $scales }]
		lappend written {*}[tightest_last $scripts]
	}
	# a kept command runs after the written ones, so the apply keeps only it again
	# named gives out token numbers too, so it stays after written_scripts
	set kept {}
	foreach item $::ysta::kept {
		set mode [lindex $item 0 0]
		if {$mode in $args} { lappend kept [list $mode [named [lindex $item 1]] [lindex $item 2]] }
	}
	set ::ysta::captured [list {*}$written {*}$kept]
}

# get_full_name of a pin, a cell, a net or a top port gives a token in a capture
proc ::ysta::object_word {object} {
	set name [list [get_full_name $object]]
	if {[::sta::object_type $object] ne "Clock"} { return $name }
	return "\[get_clocks $name\]"
}
proc ::ysta::names {word} {
	# a clock getter of enter stays
	if {[string match {\[get_clocks *\]} $word]} { return [list $word] }
	if {[::sta::is_object $word]} { return [list [object_word $word]] }
	if {[catch {llength $word}] || [lindex $word 0] eq $word} return
	set words {}
	set has_object 0
	foreach item $word {
		set names [names $item]
		if {$names ne {}} { set has_object 1 }
		if {$names eq {}} { set names [list [list $item]] }
		lappend words {*}$names
	}
	if {$has_object} { return $words }
}
proc ::ysta::named {cmd} {
	if {[catch {llength $cmd}]} { return $cmd }
	lset cmd 0 [namespace tail [lindex $cmd 0]]
	set script {}
	foreach word $cmd {
		set names [names $word]
		switch [llength $names] {
			0 { lappend script [list $word] }
			1 { lappend script [lindex $names 0] }
			default { lappend script "\[list [join $names]\]" }
		}
	}
	join $script
}
