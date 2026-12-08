# A rebuild reads raw -name and uncertainty clock names whole
source test/lib/check.tcl
link_top test/data/simple.v
create_clock -name {c k} -period 10 [get_ports clk]
set_clock_uncertainty 0.1 [get_clocks [list {c k}]]
# -setup is not taken as the value
set_clock_uncertainty -setup 0.2 [get_pins u_dff0/CLK]
set_clock_groups -name {cg -to x} -asynchronous -group [get_clocks [list {c k}]]
set before [written_sdc]
yosys add -wire w top
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [written_sdc] $before
# a value keeps more than 4 decimals
create_clock -name p -period 1.234568 [get_ports clk]
# a newline in a name, the rest still syncs
create_clock -name "v\nx -name y" -period 5
yosys add -wire w2 top
set log [log_of opensta_net]
check_eq [sync_losses $log] 2
check_eq [count_lines $log {*-period 5.0000` lost*}] 1
check_eq [get_property [get_clocks p] period] 1.234568
