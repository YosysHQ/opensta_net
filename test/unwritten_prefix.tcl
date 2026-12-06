# an abbreviated option that write_sdc does not write is kept through a rebuild
source test/lib/check.tcl
link_top test/data/simple.v
create_clock -name clk -period 10 [get_ports clk]
set_clock_latency -source 1 [get_clocks clk]
set_input_delay -source_lat 2 -clock clk [get_ports in]
set included [get_property [lindex [find_timing_paths -from [get_ports in] -to [get_pins u_dff0/D]] 0] slack]
yosys add -wire extra top
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [get_property [lindex [find_timing_paths -from [get_ports in] -to [get_pins u_dff0/D]] 0] slack] $included
check_eq [sta {llength $::ysta::kept}] 1
