# A -through object keeps each scope its net reaches through flatten
# -rise_through too, a clock on the pin keeps only its scope
source test/lib/check.tcl
set wrapped [temp_file {
module leaf(input a, output y); INV g(.A(a), .Y(y)); endmodule
module wrap(input a, output y); leaf inner(.a(a), .y(y)); endmodule
module top(input in, output out); wrap u_wrap(.a(in), .y(out)); endmodule
}]
proc inner_after_flatten {constraint} {
	yosys design -reset
	link_top $::wrapped
	uplevel #0 $constraint
	yosys flatten
	return [llength [get_cells -quiet u_wrap/inner]]
}
check_eq [inner_after_flatten {set_false_path -through [get_pins u_wrap/a]}] 1
check_eq [inner_after_flatten {set_false_path -rise_through [get_pins u_wrap/a]}] 1
check_eq [inner_after_flatten {create_clock -name pclk -period 10 [get_pins u_wrap/a]}] 0
