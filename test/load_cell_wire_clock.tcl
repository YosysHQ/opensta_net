# opt_clean makes the cell of a clock pin a wire, the clock stays off the top output z, so its output delay stays
source test/lib/check.tcl
yosys read_verilog -icells [temp_file {module top(input x, d, output q, z);
  wire n;
  \$_BUF_ u1(.A(x), .Y(n));
  \$_DFF_P_ f(.C(n), .D(d), .Q(q));
  assign z = n;
endmodule}]
yosys hierarchy -top top
yosys opensta_net -liberty test/data/moved_pins.lib -link
create_clock -name cx -period 10 [get_ports x]
create_clock -name cu -period 5 [get_pins u1/A]
set_output_delay 1 -clock cx [get_ports z]
proc z_checks {} { llength [find_timing_paths -to [get_ports z] -path_delay min_max] }
check_eq [z_checks] 2
yosys opt_clean
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [z_checks] 2
