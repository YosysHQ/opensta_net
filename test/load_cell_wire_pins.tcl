# opt_clean makes u1 and u2 wires, one pin options and path ends stay on the leaf loads, not on the ports z and zd
source test/lib/check.tcl
yosys read_verilog -icells [temp_file {module top(input clk, d, e, output q, q2, o, z, zd);
  wire n, m, k, w;
  \$_BUF_ u1(.A(clk), .Y(n));
  \$_DFF_P_ f(.C(n), .D(d), .Q(m));
  \$_DFF_P_ f2(.C(m), .D(d), .Q(q2));
  \$_BUF_ u2(.A(d), .Y(k));
  \$_AND_ u3(.A(k), .B(e), .Y(w));
  \$_DFF_P_ g(.C(clk), .D(w), .Q(o));
  assign q = m;
  assign z = n;
  assign zd = k;
endmodule}]
yosys hierarchy -top top
yosys opensta_net -liberty test/data/moved_pins.lib -link
create_clock -name clk -period 10 [get_ports clk]
create_generated_clock -name gc -source [get_pins u1/A] -divide_by 2 [get_pins f/Q]
set_data_check -from [get_pins u2/A] -to [get_pins u3/B] -setup 1
set_output_delay 2 -clock clk [get_pins u2/A]
set_input_delay 1 -clock clk -reference_pin [get_pins u1/A] [get_ports e]
proc kept {} { lsearch -all -inline [split [written_sdc] \n] {*[get_pins {u[123]/[AB]}]*} }
check_eq [llength [kept]] 4
yosys opt_clean
check_eq [sync_losses [log_of opensta_net]] 0
check_eq [count_lines [written_sdc] {*get_ports {z*}*}] 0
check_eq [lsearch -all -inline [split [written_sdc] \n] create_generated_clock*] {{create_generated_clock -name gc -source [get_pins {f/C}] -divide_by 2 [get_pins {f/Q}]}}
check_eq [count_lines [written_sdc] {set_data_check -from [get_pins {u3/A}] -to [get_pins {u3/B}]*}] 1
check_eq [count_lines [written_sdc] {set_input_delay*-reference_pin [get_pins {f/C}]*}] 1
