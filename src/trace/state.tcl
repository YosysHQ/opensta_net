# Tcl side of opensta_net, captures the constraint commands and applies them again after a rebuild
# shared state, loads first, see TRACE_TCL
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
	# clock pins and one pin options are none, a kept pin is the target, see SdcObjectRef::objects
	variable wire_as_by_cmd {
		set_disable_timing edges set_case_analysis driven set_logic_zero driven set_logic_one driven
		set_logic_dc driven set_clock_latency pins
	}
}
proc ::ysta::clear {} {
	forget_handles
	foreach name {kept captured reads} { set ::ysta::$name {} }
}
