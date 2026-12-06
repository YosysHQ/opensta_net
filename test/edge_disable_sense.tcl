# A sync keeps -filter sense and -of_objects lib arc disables
source test/lib/check.tcl
link_top [temp_file {module top(input a, b, ci, output co, s, z);
  FA_X1 u1(.A(a), .B(b), .CI(ci), .CO(co), .S(s));
  INV_X1 u2(.A(a), .ZN(z));
endmodule}] top $nangate
proc rising {cell} { get_timing_edges -from [get_pins $cell/A] -to [get_pins $cell/S] -filter {sense == positive_unate} }
set_disable_timing [rising u1]
# Stock -of_objects gives one word per cell, so use a one-arc cell
set_disable_timing [get_timing_edges -of_objects [get_lib_cells */INV_X1]]
set before [written_sdc]
check_eq [count_lines $before {*-filter {sense == positive_unate}*}] 1
yosys cd top
yosys rename u1 u3
yosys cd
check_eq [lost_cmds [log_of opensta_net]] {}
check_eq [written_sdc] [string map {u1/ u3/} $before]
# Disabling only some edges of the sense warns
set out [sta_out { unset_disable_timing [lindex [rising u3] 0] }]
check_eq [count_lines $out {Warning 2932:*}] 1
# An unknown mode is an error
check_eq [catch {sta {::ysta::same_sense_disables bogus}}] 1
