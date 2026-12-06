# -probe is written and keeps internal pin paths over a rebuild
source test/lib/check.tcl
link_top test/data/simple.v
create_clock -name clk -period 10 [get_ports clk]
set_output_delay 1 -clock clk [get_ports out]
set_max_delay -probe -from [get_clocks clk] -to [get_pins u_inv1/A] 3
# A comment can span lines
set_min_delay -pro -to [get_pins u_inv2/A] 0.5 -comment "c\nd"
set before [written_sdc]
yosys add -wire extra top
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [llength [find_timing_paths -to [get_ports out]]] 1
check_eq [llength [find_timing_paths -path_delay min -to [get_ports out]]] 1
check_eq [count_lines $before {set_max_delay * -probe 3.0000}] 1
check_eq [written_sdc] $before
