# getters of captured scripts, see ::ysta::run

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
