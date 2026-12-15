# a case on a netlist constant is dropped at once, see dropTied
source test/lib/check.tcl
link_top [temp_file {
module sub(input a, output y); INV u(.A(a), .Y(y)); endmodule
module wrap(input a, output y); sub s(.a(a), .y(y)); endmodule
module tie(output y); assign y = 1'b0; endmodule
module top(input d, output x, y, z);
  wire t;
  wrap w(.a(1'b1), .y(x));
  tie u_tie(.y(t));
  INV i(.A(t), .Y(y));
  INV n(.A(d), .Y(z));
endmodule
}]
set log [log_of opensta_net -eval {
	set_case_analysis rising [get_pins w/s/u/A]
	set_case_analysis 0 [get_pins {i/A n/A}]
}]
check_eq [count_lines $log {*`set_case_analysis rising` dropped at w/s/u/A: a netlist constant is not the case value}] 1
check_eq [count_lines $log {*`set_case_analysis 0` dropped at i/A: on a constant}] 1
check_eq [count_lines [written_sdc] {set_case_analysis*}] 1
