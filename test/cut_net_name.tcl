# A net of only cut wires keeps its name over a rebuild
source test/lib/check.tcl
link_top [temp_file {module top(input clk, a, b, output y, z);
  wire q, n;
  DFF r (.CLK(clk), .D(a), .Q(q));
  INV g (.A(q), .Y(n));
  INV h (.A(n), .Y(y));
  INV x (.A(b), .Y(z));
endmodule}]
set_false_path -through [get_nets q]
# x/A takes the r/Q cut wire and the barrier leaves
set at_q {c:r %co1:+[Q] w:* %i}
regexp -line {^top/(\S+)$} [log_of select -list {*}$at_q] -> cut
regexp -line {^top/(\S+)$} [log_of select -list {*}$at_q %co1:+\[A\] t:\$barrier %i] -> barrier
yosys connect -port x A $cut
yosys connect -port $barrier A b
# Its capture cuts r/Q again
set_max_delay 1 -through [get_nets -of_objects [get_pins r/Q]]
set before [written_sdc]
yosys design -save cut_net_name
yosys design -load cut_net_name
check_eq [written_sdc] $before
# Same after -unprotect, a new link, and read_sdc
yosys opensta_net -unprotect
yosys opensta_net -link
read_sdc [temp_file $before]
check_eq [written_sdc] $before
