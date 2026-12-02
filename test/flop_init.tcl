# a ref on a flop Q keeps the flop init, dfflegalize then inverts the init 1 flop as with no ref
source test/lib/check.tcl
yosys read_verilog [temp_file {module top(input clk, d, output q);
  reg r = 1;
  always @(posedge clk) r <= d;
  assign q = r;
endmodule}]
yosys hierarchy -top top
yosys proc
yosys techmap
yosys rename -wire -suffix _reg {t:$_DFF*}
yosys opensta_net -liberty test/data/moved_pins.lib -link
set_false_path -through [get_pins r_reg/Q]
yosys dfflegalize -cell {$_DFF_P_} 0
yosys opensta_net -unprotect
yosys opt_clean
yosys write_rtlil [set path [temp_file {}]]
set rtlil [read_file $path]
check_eq [regexp -all {cell \$_NOT_} $rtlil] 2
check_eq [regexp -all {attribute .init 1'1} $rtlil] 0
