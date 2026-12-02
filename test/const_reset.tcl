# a constant at a ref reset pin passes at the next checkpoint, opt_dff then drops the dead reset
source test/lib/check.tcl
yosys read_verilog [temp_file {module top(input clk, d, rst, ce, output q, p);
  reg r, s;
  wire rst_t = rst & ce;
  always @(posedge clk or posedge rst_t) if (rst_t) r <= 0; else r <= d;
  always @(posedge clk or posedge rst_t) if (rst_t) s <= 0; else s <= d;
  assign q = r;
  assign p = s;
endmodule}]
yosys hierarchy -top top
yosys proc
yosys techmap
yosys opt_clean
yosys rename -wire -suffix _reg {t:$_DFF*}
yosys opensta_net -liberty test/data/moved_pins.lib -link
create_clock -name clk -period 10 [get_ports clk]
set_false_path -to [get_pins r_reg/R]
set_case_analysis 1 [get_pins r_reg/R]
set_case_analysis 0 [get_pins s_reg/R]
yosys delete {t:$_AND_}
yosys connect -set rst_t 1'b0
yosys opt_clean
set log [log_of opensta_net]
# -to R has no path left, a case value is a loss only when it is not the constant
check_eq [lost_cmds $log] {{set_case_analysis 1 [get_pins {r_reg/R}]}}
check_eq [count_lines $log {*`set_false_path -to *` dropped: *}] 1
check_eq [count_lines $log {*`set_case_analysis 0 *` dropped: *}] 1
yosys opt_dff
yosys opt_clean
check_eq [sync_losses [log_of opensta_net]] 0
yosys select -assert-none {t:$_DFF_PP0_}
