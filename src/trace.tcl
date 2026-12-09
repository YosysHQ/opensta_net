# Tcl side of opensta_net, captures the constraint commands and applies them again after a rebuild
namespace eval ::ysta::sdc {}
namespace eval ::ysta {
	# stack, a command can run commands
	variable entered {}
	# {{mode family} cmd scales} that write_sdc omits, a capture adds them
	variable kept {}
	# {mode script scales} of the last capture, objects are tokens
	variable captured {}
	# {mode pin} of hierarchical pin disables, write_sdc omits them
	variable hier_disables {}
	# from 1 on old clock handles and stale nets exist
	variable rebuilds 0
	# 1 while user parasitics are loaded
	variable parasitics_read 0
	# linked to C++, while set old nets get a stale name
	variable writing_sdc
	# reads whose data a rebuild drops
	variable reads {}

	# a kept command keeps the later ones of its family, so the order stays
	variable families {
		set_input_delay in unset_input_delay in set_output_delay out unset_output_delay out
		set_load load set_power_activity power unset_power_activity power
		set_disable_inferred_clock_gating icg unset_disable_inferred_clock_gating icg
	}
	variable unwritten_cmds {set_clock_gating_check set_disable_inferred_clock_gating set_wire_load_model
		set_wire_load_selection_group set_pvt set_power_activity
		set_assigned_delay set_assigned_check set_assigned_transition}
	variable unwritten_options {
		set_input_delay {-network_latency_included -source_latency_included}
		set_output_delay {-network_latency_included -source_latency_included}
		set_load -subtract_pin_load
	}
	variable path_cmds {set_false_path set_multicycle_path set_max_delay set_min_delay set_path_margin group_path}
	variable path_end_options {-from -to -rise_from -fall_from -rise_to -fall_to}
	# A later one on the same points removes the earlier, see note_overrides
	variable overriding_cmds {set_multicycle_path set_max_delay set_min_delay set_path_margin}
	# Points the running script set, see path_points
	variable ran_points {}
	# wire_as per command, see WireAs in constraints.h
	variable wire_as_by_cmd {
		set_disable_timing edges set_case_analysis driven set_logic_zero driven set_logic_one driven
		set_logic_dc driven create_clock pins create_generated_clock pins set_clock_latency pins
	}
}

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
proc ::ysta::note_parasitics {cmd code result op} { if {$code == 0} { set ::ysta::parasitics_read 1 } }
foreach cmd {read_spef_cmd set_pi_model_cmd set_elmore_cmd} { trace add execution ::sta::$cmd leave ::ysta::note_parasitics }

# OpenSTA keeps a hierarchical pin disable as wire edges of its leaf pins, so we undo it while its pins live
proc ::ysta::record_hier_disable {cmd code result op} {
	set pin [lindex $cmd 1]
	if {$code != 0 || ![$pin is_hierarchical]} return
	set item [list [::sta::cmd_mode_name] $pin]
	set disables [lsearch -all -inline -exact -not $::ysta::hier_disables $item]
	if {[namespace tail [lindex $cmd 0]] eq "disable_pin"} { lappend disables $item }
	set ::ysta::hier_disables $disables
}
foreach cmd {disable_pin unset_disable_pin} { trace add execution ::sta::$cmd leave ::ysta::record_hier_disable }
proc ::ysta::record_read {cmd code result op} {
	if {$code == 0} { lappend ::ysta::reads [namespace tail [lindex $cmd 0]] }
}
foreach cmd {read_sdf_file read_vcd_file read_saif_file} { trace add execution ::sta::$cmd leave ::ysta::record_read }
# also clears them
proc ::ysta::take_reads {} {
	set reads [string map {_file {}} [join [lsort -unique $::ysta::reads] {, }]]
	set ::ysta::reads {}
	return $reads
}
proc ::ysta::undo_hier_disables {} {
	set scene [::sta::cmd_scene]
	set cmd_mode [::sta::cmd_mode_name]
	foreach item $::ysta::hier_disables {
		lassign $item mode pin
		use_mode $mode
		# the pin of an unlinked network is gone with its edges
		catch {::sta::unset_disable_pin $pin}
	}
	set ::ysta::hier_disables {}
	::sta::set_cmd_scene $scene
	use_mode $cmd_mode
}
# -filter line for a whole sense disable
proc ::ysta::edge_disable_line {from to sense} {
	return "set_disable_timing \[get_timing_edges -from \[get_pins {[get_full_name $from]}\] -to \[get_pins {[get_full_name $to]}\] -filter {sense == $sense}\]"
}
# A partial sense disable has no -filter line
proc ::ysta::warn_partial_edge_disables {cmd code result op} {
	set lines {}
	foreach edge [regexp -all -inline {\m_[0-9a-f]+_p_Edge\M} $cmd] {
		set edges [::get_timing_edges -from [$edge from_pin] -to [$edge to_pin]]
		if {[llength $edges] < 2} continue
		set edges [::sta::filter_timing_arcs "sense == [$edge sense]" $edges]
		set disabled [lsearch -all -exact [lmap other $edges { $other is_disabled_constraint }] 1]
		if {$disabled eq {} || [llength $disabled] == [llength $edges]} continue
		dict set lines [edge_disable_line [$edge from_pin] [$edge to_pin] [$edge sense]] {}
	}
	foreach line [dict keys $lines] {
		::sta::sta_warn 2932 "write_sdc cannot write a disable of some edges of $line, a rebuild drops it."
	}
}
foreach cmd {set_disable_timing unset_disable_timing} { trace add execution ::sta::$cmd leave ::ysta::warn_partial_edge_disables }
proc ::ysta::clear {} {
	forget_handles
	foreach name {kept captured reads} { set ::ysta::$name {} }
}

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
# a getter takes the exact name with no wildcards, a name with no object is missing
proc ::ysta::exact {finder name} {
	set object [$finder $name]
	if {$object ne "NULL"} { return [list $object] }
	missing $name
}
proc ::ysta::find_port {name} { [[::sta::top_instance] cell] find_port $name }

# a getter of a captured script gives its tokens back, ::ysta::run resolves them
foreach getter {get_pins get_cells get_nets get_ports} { interp alias {} ::ysta::sdc::$getter {} ::ysta::sdc::list }
# write_sdc joins getters with list
proc ::ysta::sdc::list {args} { concat {*}$args }
# write_sdc writes a clock name raw in braces, find_clock takes the exact name, a list goes on without a lost clock
proc ::ysta::sdc::get_clocks {name} { ::ysta::exact ::sta::find_clock $name }
# write_sdc starts with current_design top, the design stays
# with no name it gives the top for a design rule like set_max_fanout
proc ::ysta::sdc::current_design {args} {
	if {$args eq {}} { return [::current_design] }
}
# the word of tokens resolves again for each pin, so a lost object is in the loss text once per pin
proc ::ysta::edges_between {froms tos} {
	set edges {}
	foreach from $froms {
		foreach to [resolve $tos] { lappend edges {*}[::get_timing_edges -from $from -to $to] }
	}
	return $edges
}
# Edge disables come as -from pin -to pin with an optional -filter
# Lib cell arc disables come as -of_objects
proc ::ysta::sdc::get_timing_edges {args} {
	if {[lindex $args 0] eq "-of_objects"} { return [::get_timing_edges {*}$args] }
	lassign $args from_flag froms to_flag tos filter_flag filter
	set edges [::ysta::edges_between [::ysta::resolve $froms] $tos]
	# a start behind new clock logic, the edges of the starts that it clocks
	if {$edges eq {}} {
		set starts [get_fanout -from [::ysta::resolve $froms] -flat -endpoints_only -trace_arcs all]
		# A fanout -to pin is a load, so skip its check edges
		set is_load [lmap to [::ysta::resolve $tos] { expr {$to in $starts} }]
		if {1 ni $is_load} { set edges [::ysta::edges_between $starts $tos] }
	}
	# New one-input cells can sit on the wire edge, see appendBufferedEdges
	if {$edges eq {}} { set edges [::ysta::buffered_edges $froms $tos] }
	if {$filter_flag eq "-filter"} { set edges [::sta::filter_timing_arcs $filter $edges] }
	if {$edges eq {}} { error "no timing edge between the pins" }
	return $edges
}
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

# Sdc::clear keeps the resistance and voltage of nets of an earlier network, we drop their stale name lines
# and add the hier pin and edge disables write_sdc omits, last for the token order
proc ::ysta::fix_written_sdc {path gzip mode leaf} {
	set in [open $path rb]
	if {$gzip} { zlib push gunzip $in }
	set text [string trimright [read $in] \n]
	close $in
	# -probe goes before the value, see make_path_delay
	set fixed [regsub -all -line { (\S+) (-comment \{)__ysta_probe} $text { -probe \1 \2}]
	set fixed [regsub -all -line {( -probe \S+) -comment \{\}$} $fixed {\1}]
	set kept [lsearch -all -inline -not -glob [split $fixed \n] *__ysta_stale*]
	# -map_hpins writes leaf pins only
	if {!$leaf} {
		foreach item [lsearch -all -inline -exact -index 0 $::ysta::hier_disables $mode] {
			lappend kept "set_disable_timing \[get_pins {[get_full_name [lindex $item 1]]}\]"
		}
	}
	lappend kept {*}[lsort -unique [lmap item [same_sense_disables $mode] { edge_disable_line {*}$item }]]
	if {$kept eq [split $text \n]} return
	set out [open $path wb]
	if {$gzip} { zlib push gzip $out }
	puts $out [join $kept \n]
	close $out
}
# Mark -probe in the comment for fix_written_sdc
if {[catch {rename ::sta::make_path_delay ::sta::ysta_make_path_delay} err]} { error "cannot wrap make_path_delay: $err" }
proc ::sta::make_path_delay {from thrus to min_max ignore_clk_latency break_path delay comment} {
	if {!$break_path} { set comment __ysta_probe$comment }
	::sta::ysta_make_path_delay $from $thrus $to $min_max $ignore_clk_latency $break_path $delay $comment
}
if {[catch {rename ::sta::write_sdc_cmd ::sta::ysta_write_sdc_cmd} err]} { error "cannot wrap write_sdc_cmd: $err" }
proc ::sta::write_sdc_cmd {filename mode leaf compatible digits gzip no_timestamp} {
	set ::ysta::writing_sdc 1
	# a -through hierarchical pin stays one, flatten keeps it, -map_hpins asks for leaf pins
	set ::ysta::hier_pin_names [expr {!$leaf}]
	try {
		::sta::ysta_write_sdc_cmd $filename $mode $leaf $compatible $digits $gzip $no_timestamp
	} finally {
		set ::ysta::writing_sdc 0
		set ::ysta::hier_pin_names 0
	}
	set path [file normalize $filename]
	# an unknown mode writes no file, a device is not read back
	if {![::ysta::mode_exists $mode] || ![file isfile $path]} return
	::ysta::fix_written_sdc $path $gzip $mode $leaf
}
# sdc_file_line needs include_file called in a proc
proc ::sta::ysta_include {file} { include_file $file 0 0 }

# a rebuild deletes the commands SWIG never deletes
proc ::ysta::forget_handles {{types {Instance Pin Net Term ExceptionFrom ExceptionThru ExceptionTo Clock Edge Port}}} {
	foreach type $types {
		foreach cmd [info commands ::_*_p_$type] { rename $cmd {} }
	}
}
# we refuse a handle that no getter gave since the rebuild
# old ports stay alive but name nothing
proc ::ysta::check_handles {cmd op} {
	foreach {handle type} [regexp -all -inline {\m_[0-9a-f]+_p_(Clock|Edge|Port)\M} $cmd] {
		if {[info commands ::$handle] ne {}} continue
		set object [dict get {Clock clock Edge {timing edge} Port port} $type]
		error "Error: 2931 a $object handle of an earlier network names no object, get the $object again."
	}
}
# getters crash on freed objects, sta procs pass fresh handles
proc ::ysta::check_script_handles {cmd op} {
	if {[regexp {^::y?sta\M} [uplevel 1 namespace current]]} return
	check_handles $cmd $op
}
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
