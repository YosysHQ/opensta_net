# opt_clean makes the cell of a load pin on an undriven net a wire, its case value stays on the kept pin u3/A
source test/lib/check.tcl
yosys read_verilog -icells [temp_file {module top(input b, output o, z);
  wire n, u;
  \$_BUF_ u1(.A(u), .Y(n));
  \$_AND_ u3(.A(n), .B(b), .Y(o));
  assign z = n;
endmodule}]
yosys hierarchy -top top
yosys opensta_net -liberty test/data/moved_pins.lib -link
set_case_analysis 0 [get_pins u1/A]
yosys opt_clean
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [count_lines [written_sdc] {set_case_analysis 0 [get_pins {u3/A}]}] 1
