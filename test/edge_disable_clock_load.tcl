# Disable moves to the wire edge into the load, not the flop checks
source test/lib/check.tcl
link_top [temp_file {module top(input a, input clk, output y);
  wire n, w;
  DFF_X1 u1(.D(a), .CK(clk), .Q(n));
  assign w = n;
  DFF_X1 u2(.D(w), .CK(w), .Q(y));
endmodule}] top $nangate
set_disable_timing [get_timing_edges -from [get_pins u1/Q] -to [get_pins u2/D]]
yosys insbuf -buf BUF_X1 A Z
check_eq [lost_cmds [log_of opensta_net]] {}
check_eq [count_lines [written_sdc] {set_disable_timing [get_timing_edges -from [get_pins {*/Z}] -to [get_pins {u2/D}]]}] 1
