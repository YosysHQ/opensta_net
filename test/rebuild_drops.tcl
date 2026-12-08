# a rebuild warns once about dropped parasitics and reads
source test/lib/check.tcl
link_top [temp_file {module top(input a, output z);
  wire n;
  INV_X1 u1(.A(a), .ZN(n));
  INV_X1 u2(.A(n), .ZN(z));
endmodule}] top $nangate
# wire-load estimates come back, a failed read loads nothing
set_wire_load_model -name 5K_hvratio_1_1
catch {read_spef nosuch.spef}
report_checks -unconstrained
yosys add -wire w1 top
check_eq [count_lines [log_of opensta_net] {*drops the loaded parasitics*}] 0
report_checks -unconstrained
sta::set_elmore u1/ZN u2/A 0.5
set sdf [temp_file {(DELAYFILE (SDFVERSION "3.0") (DESIGN "top") (TIMESCALE 1ns)
	(CELL (CELLTYPE "INV_X1") (INSTANCE u1) (DELAY (ABSOLUTE (IOPATH A ZN (0.5) (0.5))))))}]
read_sdf $sdf
read_saif -scope top [temp_file {(SAIFILE (DIVIDER / ) (TIMESCALE 1ns) (DURATION 1000)
	(INSTANCE top (NET (a (T0 500) (T1 500) (TC 300)))))}]
yosys add -wire w2 top
set log [log_of opensta_net]
check_eq [count_lines $log {*drops the loaded parasitics*}] 1
check_eq [count_lines $log "*the rebuild drops the data of read_saif, read_sdf, read them again."] 1
# remove_delay_slew_annotations drops the SDF data first
read_sdf $sdf
sta::remove_delay_slew_annotations
yosys add -wire w3 top
check_eq [count_lines [log_of opensta_net] "*drops*"] 0
