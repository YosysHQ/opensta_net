# every token word resolves first, so a deleted cell next to a cell that became a wire is a loss
source test/lib/check.tcl
yosys read_verilog test/data/removed_cell.v
yosys hierarchy -top top
yosys proc
yosys techmap
yosys opensta_net -liberty test/data/moved_pins.lib -link
create_clock -name clk -period 10 [get_ports clk]
set mux {[get_cells -of_objects [get_pins -of_objects [get_nets n] -filter "direction==output"]]}
set and {[get_cells -of_objects [get_pins -of_objects [get_nets y] -filter "direction==output"]]}
sta "set_false_path -from $mux -to $and"
sta "set_multicycle_path 2 -to \[list $and $mux\]"
yosys opt_expr -mux_undef
yosys delete {t:$_AND_}
check_eq [sync_losses [log_of opensta_net]] 2
