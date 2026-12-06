# A set_assigned_delay replay failing at one pin pair keeps no pairs
source test/lib/check.tcl
proc and2 {name arcs} {
	set timing {}
	foreach pin $arcs { append timing "timing () { related_pin : \"$pin\"; cell_rise (scalar) { values(\"0.10\"); } rise_transition (scalar) { values(\"0.05\"); } cell_fall (scalar) { values(\"0.10\"); } fall_transition (scalar) { values(\"0.05\"); } }\n" }
	return "cell ($name) { area : 1;\npin (A) { direction : input; capacitance : 0.01; }\npin (B) { direction : input; capacitance : 0.01; }\npin (Y) { direction : output; function : \"A&B\";\n$timing}\n}\n"
}
set lib [temp_file "library (two) {\ndelay_model : table_lookup;\ntime_unit : \"1ns\";\ncapacitive_load_unit (1, pf);\n[and2 AND2 {A B}][and2 AND2X {A}]}\n"]
link_top [temp_file {module top(input a, b, output y);
  AND2 u (.A(a), .B(b), .Y(y));
endmodule}] top $lib
proc delay_a {} { get_property [lindex [get_timing_edges -from [get_pins u/A] -to [get_pins u/Y]] 0] delay_max_rise }
set computed [delay_a]
set_assigned_delay -cell -from [get_pins {u/A u/B}] -to [get_pins u/Y] 0.5
yosys chtype -set AND2X top/u
check_eq [sync_losses [log_of opensta_net]] 1
check_eq [delay_a] $computed
