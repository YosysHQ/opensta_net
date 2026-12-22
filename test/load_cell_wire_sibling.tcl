# opt_clean makes the cell of a load pin a wire, the load u4/A behind the barrier of another ref takes its paths too
source test/lib/check.tcl
yosys read_verilog -icells [temp_file {module top(input x, b, output o3, o4);
  wire n;
  \$_BUF_ u1(.A(x), .Y(n));
  \$_AND_ u3(.A(n), .B(b), .Y(o3));
  \$_AND_ u4(.A(n), .B(b), .Y(o4));
endmodule}]
yosys hierarchy -top top
yosys opensta_net -liberty test/data/moved_pins.lib -link
set_disable_timing [get_pins u1/A]
set_clock_latency 1 [get_pins u4/A]
proc paths_from_x {} { llength [find_timing_paths -from [get_ports x] -unconstrained -group_path_count 10] }
check_eq [paths_from_x] 0
yosys opt_clean
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [paths_from_x] 0
