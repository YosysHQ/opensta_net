# opt_merge keeps a cell with a ref at a constant pin
source test/lib/check.tcl
link_top [temp_file {module top(input a, output y1, y2);
  AND2_X1 u1(.A1(a), .A2(1'b1), .ZN(y1));
  AND2_X1 u2(.A1(a), .A2(1'b1), .ZN(y2));
endmodule}] top $nangate
set_disable_timing [get_pins u1/A2]
yosys opt_merge -share_all
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [count_lines [written_sdc] {set_disable_timing [get_pins {u1/A2}]}] 1
