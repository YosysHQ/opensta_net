# A flop copy gets its set_assigned_check and set_property
source test/lib/check.tcl
link_top [temp_file {module top(input clk, a, output y, z);
  DFF r (.CLK(clk), .D(a), .Q(y));
  DFF c (.CLK(clk), .D(a), .Q(z));
endmodule}]
define_property -object_type instance -type string p
set_assigned_check -setup -from [get_pins r/CLK] -to [get_pins r/D] 0.7
set_property [get_cells r] p v
# c takes the cut wires and ref of r
foreach port {CLK D} {
	regexp -line {^top/(\S+)$} [log_of select -list c:r %ci1:+\[$port\] w:* %i] -> cut
	yosys connect -port c $port $cut
}
rtlil::set_attr -sint top c netview_ref [rtlil::get_attr -sint top r netview_ref]
rtlil::set_attr -string top c hdlname r
check_eq [lost_cmds [log_of opensta_net]] {}
check_eq [lmap cell {r c} { get_property [lindex [get_timing_edges -from [get_pins $cell/CLK] -to [get_pins $cell/D]] 0] delay_max_rise }] {0.700000 0.700000}
check_eq [lmap cell {r c} { get_property [get_cells $cell] p }] {v v}
