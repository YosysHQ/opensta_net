# A port delay on a braced clock name replaces the kept one and stays
source test/lib/check.tcl
link_top test/data/simple.v
create_clock -name {clk[0]} -period 10 [get_ports clk]
set_input_delay 1 [get_ports in] -source_latency_included -clock [get_clocks {clk[0]}]
set_input_delay 2 -clock [get_clocks {clk[0]}] [get_ports in]
yosys add -wire w1 top
check_eq [lost_cmds [log_of opensta_net]] {}
check_eq [count_lines [written_sdc] {set_input_delay 2.0000 *}] 1
