# A rebuild reads raw -name and uncertainty clock names whole
source test/lib/check.tcl
link_top test/data/simple.v
create_clock -name {c k} -period 10 [get_ports clk]
set_clock_uncertainty 0.1 [get_clocks [list {c k}]]
set_clock_groups -name {cg -to x} -asynchronous -group [get_clocks [list {c k}]]
set before [written_sdc]
yosys add -wire w top
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [written_sdc] $before
