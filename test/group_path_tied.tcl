# A group_path with a tied -through stays over a rebuild
source test/lib/check.tcl
link_top [temp_file {module top(input clk, input in, output out, output o);
  DFF u_dff0 (.CLK(clk), .D(in), .Q(out));
  INV u_tie (.A(1'b0), .Y(o));
endmodule}]
create_clock -name clk -period 10 [get_ports clk]
group_path -name g -from [get_ports in] -through [get_pins u_tie/A]
set before [written_sdc]
yosys add -wire w top
check_eq [written_sdc] $before
