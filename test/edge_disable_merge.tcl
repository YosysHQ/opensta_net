# opt_merge moves a tie cell edge disable to the kept twin
source test/lib/check.tcl
link_top [temp_file {module top(input a, output y1, output y2);
  wire t1, t2;
  LOGIC1_X1 u1(.Z(t1));
  LOGIC1_X1 u2(.Z(t2));
  AND2_X1 u3(.A1(a), .A2(t1), .ZN(y1));
  AND2_X1 u4(.A1(a), .A2(t2), .ZN(y2));
endmodule}] top $nangate
set_disable_timing [get_timing_edges -from [get_pins u2/Z] -to [get_pins u4/A2]]
set_false_path -through [get_pins u1/Z]
set_false_path -through [get_pins u4/A2]
# A keep makes opt_merge remove u2
yosys setattr -set keep 1 top/u1
yosys opt_merge -share_all
check_eq [lost_cmds [log_of opensta_net]] {}
check_eq [count_lines [written_sdc] {set_disable_timing [get_timing_edges -from [get_pins {u1/Z}] -to [get_pins {u4/A2}]]}] 1
check_eq [count_lines [written_sdc] {set_false_path*get_pins {u1/Z}*}] 1
