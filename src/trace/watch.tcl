# state a rebuild drops, see epoch.cc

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
