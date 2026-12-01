# -through a net out of a feedthrough scope has no driver on its segment, flatten keeps that scope
source test/lib/check.tcl
link_top [temp_file {module ft(input a, output q); assign q = a; endmodule
module top(input clk, input a, output z); wire s, n; DFF r0(.CLK(clk), .D(a), .Q(s)); ft u0(.a(s), .q(n)); DFF r1(.CLK(clk), .D(n), .Q(z)); endmodule}]
create_clock -name clk -period 10 [get_ports clk]
set_false_path -through [get_nets n]
check_eq [llength [find_timing_paths -from [get_cells r0] -to [get_cells r1]]] 1
yosys flatten
check_eq [lost_cmds [log_of opensta_net]] {}
check_eq [llength [find_timing_paths -from [get_cells r0] -to [get_cells r1]]] 1
