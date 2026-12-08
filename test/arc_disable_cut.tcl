# a disabled arc of a replaced cell is cut at the pins of the new cells
# after an input pin, so paths that end there stay
source test/lib/check.tcl
link_top [temp_file {module top(input a, input b, output y);
  wire k1;
  INV_X1 k(.A(a), .ZN(k1));
  AND2_X1 c(.A1(k1), .A2(b), .ZN(y));
endmodule}] top $nangate
set_disable_timing -from A1 -to ZN [get_cells c]
yosys techmap -map [temp_file {module AND2_X1(input A1, input A2, output ZN);
  wire n;
  NAND2_X1 _TECHMAP_REPLACE_(.A1(A1), .A2(A2), .ZN(n));
  INV_X1 inv(.A(n), .ZN(ZN));
endmodule}]
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [llength [find_timing_paths -unconstrained -from [get_ports a] -to [get_ports y]]] 0
check_eq [llength [find_timing_paths -unconstrained -through [get_nets k1]]] 1
# abc -dff renames an init 1 flop and adds an inverter after Q
# the C->Q disable is cut before Q, so a later load on Q stays cut
yosys design -reset
yosys read_verilog [temp_file {module top(input clk, input en, input a, output y);
  reg r = 1;
  always @(posedge clk) if (en) r <= a;
  assign y = r;
endmodule}]
yosys hierarchy -top top
yosys proc
yosys opt_dff
yosys techmap
yosys rename -wire -suffix _reg {t:$_*DFF*}
yosys opensta_net -liberty test/data/moved_pins.lib
yosys opensta_net -liberty $nangate -link
create_clock -name clk -period 10 [get_ports clk]
set_disable_timing -from C -to Q [get_cells r_reg]
yosys abc -dff
check_eq [sync_losses [log_of opensta_net]] 0
yosys dfflibmap -liberty $nangate
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [llength [find_timing_paths -from [all_registers]]] 0
