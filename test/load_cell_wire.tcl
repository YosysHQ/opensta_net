# opt_clean makes the cell of a constrained load pin a wire, its paths go on to u3/A and the top output z
source test/lib/check.tcl
yosys read_verilog -icells [temp_file {module top(input x, b, output o, z);
  wire n;
  \$_BUF_ u1(.A(x), .Y(n));
  \$_AND_ u3(.A(n), .B(b), .Y(o));
  assign z = n;
endmodule}]
yosys hierarchy -top top
yosys opensta_net -liberty test/data/moved_pins.lib -link
set_disable_timing [get_pins u1/A]
proc paths_from_x {} { llength [find_timing_paths -from [get_ports x] -unconstrained -group_path_count 10] }
check_eq [paths_from_x] 0
yosys opt_clean
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [paths_from_x] 0
check_eq [count_lines [written_sdc] {set_disable_timing*-to [get_ports {z}]*}] 1
