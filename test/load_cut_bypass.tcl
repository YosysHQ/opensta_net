# opt_expr would fold u2 and route paths around the constrained load pin u1/A
source test/lib/check.tcl
yosys read_verilog -icells [temp_file {module top(input x, b, output y, z, z2);
  wire n, yi;
  \$_NOT_ u1(.A(x), .Y(n));
  \$_NOT_ u2(.A(n), .Y(yi));
  \$_AND_ u3(.A(yi), .B(b), .Y(y));
  assign z = n;
  assign z2 = yi;
endmodule}]
yosys hierarchy -top top
yosys opensta_net -liberty test/data/moved_pins.lib -link
set_disable_timing [get_pins u1/A]
proc paths_from_x {} { llength [find_timing_paths -from [get_ports x] -unconstrained] }
check_eq [paths_from_x] 0
yosys opt_expr
check_eq [paths_from_x] 0
check_eq [lsearch -all -inline [split [written_sdc] \n] set_disable_timing*] {{set_disable_timing [get_pins {u1/A}]}}
