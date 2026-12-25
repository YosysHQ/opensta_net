# opensta_net

OpenSTA network adapter for Yosys

## usage

> [!WARNING]
> Until merged, please use the Yosys in `deps`. Stock Yosys lacks the API this plugin needs.

Build and run a tcl script like so:
```sh
git submodule update --init --recursive
nix-shell --run "make deps && make"
deps/yosys/build/yosys -m ./opensta_net.so -c run.tcl
```

An example tcl script may look like this:
```tcl
# import the Yosys commands into Tcl
yosys -import

set lib cells.lib
read_verilog top.v
synth -top top
dfflibmap -liberty $lib
abc -liberty $lib
opt_clean -purge

# link once, then constrain in the OpenSTA interpreter
opensta_net -liberty $lib -link
opensta_net -eval {
	create_clock -period 10 -name clk [get_ports clk]
	set_input_delay 1 -clock clk [get_ports a]
}
opensta_net -eval report_checks

# run yosys passes
flatten
opt
opensta_net -eval report_checks

# cleanup after yosys
opensta_net -unprotect
write_verilog -noattr out.v
```

The examples below also need `yosys -import`. It imports `proc` and `rename` as `procs` and `renames`. It skips names that Tcl already has, like `read` and `eval`, so call these as `yosys read`.

## constraining

Link once after mapping, then constrain with an SDC file (`-sdc`), a Tcl file (`-source`) or a Tcl string (`-eval`):
```tcl
opensta_net -liberty $lib -link
opensta_net -sdc top.sdc
opensta_net -eval report_checks
```
For all options, see `help opensta_net`. One call can take several options, a value option at most once. They run in this order: liberty, link or sync, sdc, source, eval, unprotect.

## running passes

Run Yosys passes as usual. The constraints follow the design, and the next `opensta_net` call syncs to the new netlist first. If the sync cannot find a constrained object, it warns:
```text
Warning: opensta_net: sync: `set_false_path -through [get_pins {u_a/Y}]` lost or changed: no object found for u_a/Y
```

To get the warning right at the pass that caused it, run `opensta_net` after that pass. Edit the design only with Yosys commands.

## writing the netlist

`-link` protects constrained objects with `$barrier` cells and `keep` attributes. Remove them before you write the netlist. `-unprotect` also ends the network and the constraints, so write the SDC first:
```tcl
opensta_net -eval {write_sdc out.sdc} -unprotect
write_verilog -noattr -norename out.v
```
`-norename` keeps the `$` names that the SDC uses.

## limitations

- `-link` needs a mapped netlist. A pass that adds an unmapped cell, like `insbuf` without `-buf`, unlinks the network until it is mapped.
- `-eval` and `-source` run in their own Tcl interpreter, with no Yosys variables, procs or `yosys` command.
- OpenSTA network edits fail, and `link_design` clears all constraints.
- Each sync after a design change rebuilds the network and replays all constraints. It gets slower with design size and constraint count.
- A rebuild drops parasitics, SDF and VCD or SAIF activities, and makes old handles invalid. Read the files and get the handles again after a pass.
- `write_sdc` can differ from your SDC, because the sync moves constraints onto the new netlist. A constraint with no path left is dropped with a log line only.
- A constrained driver pin that a pass moves to another net loses its constraints.
- A constrained load pin whose cell a pass turns into a wire keeps its leaf loads for `set_input_delay`, `set_max_delay` and `set_min_delay` `-from` or `-to`, and a clock target. A path from it to a top output port there changes with no log line.
- `set_case_analysis` on a netlist constant is dropped. Stock OpenSTA times with it. A tie cell is not a netlist constant.
- `abc9` loses the constraints on the logic it maps. Use `abc`.
- `flatten -noscopeinfo`, and `opt_clean -purge` right after `flatten`, lose the constraints inside the flattened cells.
- Constrained objects and their neighbors are not optimized until `-unprotect`, in every instance of a shared module. Run `flatten` or `uniquify` before `-link`.

## running tests

```sh
bash test/run.sh         # all tests
bash test/run.sh flatten # one test
make test                # also the OpenSTA conformance suite
# fuzzing
make fuzz                                  # seeds 1 to 200 in fuzz/out
python3 fuzz/fuzz.py out 1 1000 --jobs 12  # keeps each failing case in out/<seed>, the finding is in fail.txt
python3 fuzz/fuzz.py out 7                 # seed 7, replays a kept out/7
```
