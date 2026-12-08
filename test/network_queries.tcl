# answers as stock
source test/lib/check.tcl
link_top [temp_file {module sub(input a, output y);
  wire s1, s_alias;
  INV i1 (.A(a), .Y(s1));
  assign s_alias = s1;
  INV i2 (.A(s_alias), .Y(y));
endmodule
(* hdlname = "foo" *)
module top(input a, output y, z, v, u);
  wire n1, alias_w, tied;
  (* src = "d.v:2", keep = 1, wide = 40'h1_0000_0005 *) INV u1 (.A(a), .Y(n1));
  assign alias_w = n1;
  INV u2 (.A(alias_w), .Y(y));
  assign tied = 1'b0;
  INV u3 (.A(tied), .Y(z));
  sub s (.a(a), .y(v));
  sub t (.a(a), .y(u));
endmodule}]
# the top cell takes its module name, not its hdlname
check_eq [current_design] top
# a cell gives its attributes, a wide one as bits
check_eq [lmap key {src keep wide nosuch} { [get_cells u1] get_attribute $key }] {d.v:2 1 0000000100000000000000000000000000000101 {}}
# each public wire of a net finds it
check_eq [names [get_nets {n1 tied}]] {alias_w zero_}
# a flat alias also finds it by hdlname path
yosys setattr -set keep_hierarchy 1 top/s
yosys flatten -separator /
yosys setattr -unset keep_hierarchy top/s
yosys flatten
check_eq [names [get_nets {s/s_alias t/s_alias}]] {s.s1 t/s1}
# a new hdlname moves the path name without a rebuild
yosys setattr -set hdlname {"r s_alias"} {top/s.s_alias}
check_eq [names [get_nets r/s_alias]] s.s1
