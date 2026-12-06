# A path delay end moved onto a later one gets dropped
source test/lib/check.tcl
link_top test/data/simple.v
create_clock -name clk -period 10 [get_ports clk]
set_max_delay -probe -from [get_clocks clk] -to [get_pins u_inv1/A] 3 -comment a
set_max_delay -probe -from [get_clocks clk] -to [get_pins u_inv2/A] 3 -comment b
# Like a buffer removal, the output net takes the input cut wire
set cut [lindex [regexp -inline {top/(\S+)} [log_of select -list top/u_inv1 %ci1:+INV\[A\] w:* %i]] 1]
yosys delete top/u_inv1
yosys connect -set n1 $cut
check_eq [count_lines [log_of opensta_net] {*`set_max_delay * -comment {a}` dropped: *}] 1
