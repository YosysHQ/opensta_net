# abc -dff then insbuf with no sync, the ref follows the new flop Q
source test/lib/check.tcl
yosys read_verilog [temp_file {module top(input clk, output y);
  reg q;
  always @(posedge clk) q <= ~q;
  assign y = q;
endmodule}]
yosys hierarchy -top top
yosys proc
yosys techmap
yosys rename -wire -suffix _reg {t:$_DFF*}
yosys opensta_net -liberty test/data/moved_pins.lib -link
create_clock -name clk -period 2 [get_ports clk]
create_generated_clock -name gclk -source [get_ports clk] -divide_by 2 [get_pins q_reg/Q]
yosys abc -dff
# insbuf puts buffers between the new flop and the cut wire
yosys insbuf -buf {$_BUF_} A Y
check_eq [lost_cmds [log_of opensta_net]] {}
check_eq [count_lines [written_sdc] {create_generated_clock * [get_pins {$abc$*/Q}]}] 1
