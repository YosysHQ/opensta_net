# an OpenSTA warning is a yosys warning, printed once
source test/lib/check.tcl
link_top test/data/simple.v
yosys logger -expect warning {Warning 363: pin 'nosuch/Y' not found} 1
yosys logger -expect warning {line 1, pin 'nosuch/Z' not found} 1
check_eq [count_lines [log_of opensta_net -eval {get_pins nosuch/Y}] {*nosuch/Y*}] 1
yosys opensta_net -sdc [temp_file "get_pins nosuch/Z\n"]
yosys logger -check-expected
# a raw list with a lost name keeps its unwritten option on the rest
# replay warnings are sync losses, -werror does not stop them
yosys logger -werror {Warning 101}
set_load -subtract_pin_load 0.05 {n1 q0}
yosys cd top; yosys rename n1 nx; yosys cd
check_eq [count_lines [log_of opensta_net] "*lost or changed: applied without n1"] 1
check_eq [count_lines [sta_out {report_net q0}] "*Total capacitance: 0.05"] 1
# the kept command drops the name, so the next sync has no loss
yosys add -wire w top
check_eq [sync_losses [log_of opensta_net]] 0
