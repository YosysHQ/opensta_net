# constraints on hierarchical objects survive flatten, the flat names find the same objects
source test/lib/check.tcl
link_top test/data/flat.v
yosys opensta_net -sdc test/data/flat.sdc
# the map gives the names after flatten
proc objects {map} {
	return [join [list \
		[format %.2f [worst_slack -max]] \
		[names [get_cells [string map $map {u1/r u1/u2/j}]]] \
		[names [get_pins [string map $map {u1/r/Q u1/u2/k/Y}]]] \
		[names [get_nets [string map $map {u1/mid u1/u2/n}]]] \
		[names [get_cells [string map $map u1/u2/*]]] \
		[names [get_pins [string map $map u1/*/D]]]] \n]
}
set objects "1.65
u1/r u1/u2/j
u1/r/Q u1/u2/k/Y
u1/mid u1/u2/n
u1/u2/j u1/u2/k
u1/r/D"
check_eq [objects {}] $objects
check_eq [names [get_nets -of_objects [get_pins u1/r/Q]]] u1/y
set sdc [written_sdc]
yosys flatten
check_eq [lost_cmds [log_of opensta_net]] {}
# flatten keeps the scopes of the net refs, names, timing and SDC stay
check_eq [objects {}] $objects
check_eq [written_sdc] $sdc
yosys select -assert-none {t:$scopeinfo}
