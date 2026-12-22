# a keep of a techmap template stays after unprotect
source test/lib/check.tcl
link_top [temp_file {module top(input a, output y);
  INV_X1 u1(.A(a), .ZN(y));
endmodule}] top $nangate
set_false_path -through [get_cells u1]
yosys opensta_net
yosys techmap -map [temp_file {module INV_X1(input A, output ZN);
  (* keep *) INV_X2 _TECHMAP_REPLACE_ (.A(A), .ZN(ZN));
endmodule}]
yosys opensta_net -unprotect
yosys select -assert-count 1 c:u1 a:keep %i
