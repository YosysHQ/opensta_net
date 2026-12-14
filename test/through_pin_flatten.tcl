# see keepFeedthroughsBelow
# a clock keeps only its scope
source test/lib/check.tcl
set leaf {module leaf(input a, output y); INV g(.A(a), .Y(y)); endmodule}
set through [temp_file "$leaf
module ft(input a, output y); assign y = a; endmodule
module wrap(input a, output y); wire m; ft inner(.a(a), .y(m)); leaf l(.a(m), .y(y)); endmodule
module top(input in, output out); wrap u_wrap(.a(in), .y(out)); endmodule
"]
set plain [temp_file "$leaf
module wrap(input a, output y); leaf inner(.a(a), .y(y)); endmodule
module top(input in, output out); wrap u_wrap(.a(in), .y(out)); endmodule
"]
# u_wrap loops n back, stock reaches inner from above
set loop [temp_file "$leaf
module wrap(input a, output y); assign y = a; leaf inner(.a(a), .y()); endmodule
module top(input in, output out); wire n; INV d(.A(in), .Y(n)); wrap u_wrap(.a(n), .y(n)); INV o(.A(n), .Y(out)); endmodule
"]
proc inner_after_flatten {design constraint} {
	yosys design -reset
	link_top $design
	uplevel #0 $constraint
	yosys flatten
	return [llength [get_cells -quiet u_wrap/inner]]
}
check_eq [inner_after_flatten $through {set_false_path -through [get_pins u_wrap/a]}] 1
check_eq [inner_after_flatten $through {set_false_path -rise_through [get_pins u_wrap/a]}] 1
check_eq [inner_after_flatten $through {set_false_path -through [get_cells u_wrap]}] 1
check_eq [inner_after_flatten $through {set_disable_timing [get_pins u_wrap/a]}] 1
check_eq [inner_after_flatten $through {set_clock_latency 0.3 [get_pins u_wrap/a]}] 1
check_eq [inner_after_flatten $through {create_clock -name pclk -period 10 [get_pins u_wrap/a]}] 0
check_eq [inner_after_flatten $plain {set_false_path -through [get_pins u_wrap/a]}] 0
check_eq [inner_after_flatten $plain {set_false_path -through [get_cells u_wrap]}] 0
check_eq [inner_after_flatten $loop {set_false_path -through [get_pins u_wrap/a]}] 1
