"""Netlist edit fuzzer for opensta_net, see README.md.

python3 fuzz/fuzz.py out 1 200   seeds 1 to 200 in out/<seed>, keeps the failing dirs
python3 fuzz/fuzz.py out 7       seed 7, replays a kept out/7
"""

import argparse
import json
import os
import random
import re
import shutil
import sys
from collections import Counter
from multiprocessing import Pool
from pathlib import Path
from subprocess import PIPE, STDOUT, Popen

ROOT = Path(__file__).resolve().parent.parent
YOSYS = os.environ.get("YOSYS", str(ROOT / "deps/yosys/build/yosys"))
PLUGIN = os.environ.get("PLUGIN", str(ROOT / "opensta_net.so"))
LIB = os.environ.get(
    "FZ_LIB", str(ROOT / "deps/OpenSTA/test/nangate45/Nangate45_typ.lib")
)
TIMEOUT = 900
TOLERANCE = 1e-3
PATHS = 8

# every module has these ports, instances pass them through
FIXED = ("clk", "clk2", "rst")

# a latch is a gate whose G takes a clock
GATES = {
    "INV": ("A", "ZN"),
    "BUF": ("A", "Z"),
    "NAND2": ("A1 A2", "ZN"),
    "NOR2": ("A1 A2", "ZN"),
    "AND2": ("A1 A2", "ZN"),
    "OR2": ("A1 A2", "ZN"),
    "XOR2": ("A B", "Z"),
    "AOI21": ("A B1 B2", "ZN"),
    "MUX2": ("A B S", "Z"),
    "DLH": ("D G", "Q"),
}

# flop -> its reset or set pin connection
FLOPS = {"DFF": "", "DFFR": ", .RN(rst)", "DFFS": ", .SN(rst)"}
TIES = ["-hicell", "LOGIC1_X1", "Z", "-locell", "LOGIC0_X1", "Z"]

PROTOCOL = """set fz_failed [catch {%s} fz_message]
puts "@@ $fz_failed [string map {\\n { }} $fz_message]"
flush stdout
"""

STA_TCL = r"""
namespace eval fz {
proc conn {path} {
	set file [open $path w]
	foreach inst [sta::network_leaf_instances] {
		set pins [$inst pin_iterator]
		while {[$pins has_next]} {
			set pin [$pins next]
			set members {}
			set value {}
			if {[$pin net] ne "NULL"} {
				set others [$pin connected_pin_iterator]
				while {[$others has_next]} {
					set other [$others next]
					if {[$other is_leaf] || [$other is_top_level_port]} { lappend members [get_full_name $other] }
					# a constant on a scope pin is a net of the parent or of the scope
					set nets [list [$other net]]
					if {[$other term] ne "NULL"} { lappend nets [[$other term] net] }
					foreach net $nets {
						if {$net ne "NULL" && [$net is_ground]} { set value =0 }
						if {$net ne "NULL" && [$net is_power]} { set value =1 }
					}
				}
				$others finish
			}
			if {$value ne {}} { set members $value }
			puts $file "[get_full_name $pin]\t[join $members \t]"
		}
		$pins finish
	}
	close $file
}
proc slacks {path} {
	set file [open $path w]
	foreach delay {max min} {
		foreach end [find_timing_paths -path_delay $delay -group_path_count 1000000 -endpoint_path_count %d -unique_paths_to_endpoint] {
			set words [list $delay [get_full_name [get_property $end endpoint]] [get_full_name [get_property $end startpoint]]]
			foreach property {startpoint_clock endpoint_clock} {
				set clock [get_property $end $property]
				if {$clock ni {{} NULL}} { set clock [get_name $clock] }
				lappend words $clock
			}
			puts $file "[join $words \t]\t[get_property $end slack]"
		}
	}
	foreach inst [sta::network_leaf_instances] {
		set pins [$inst pin_iterator]
		while {[$pins has_next]} {
			set pin [$pins next]
			if {![catch {get_property $pin slew_max} slew]} { puts $file "slew\t[get_full_name $pin]\t$slew" }
		}
		$pins finish
	}
	# see order_bound
	with_output_to_variable disabled { report_disabled_edges }
	if {[regexp -line {\sloop$} $disabled]} { puts $file "order\t1" }
	close $file
}
}
"""


class Finding(Exception):
    pass


class NoTarget(Exception):
    pass


class Yosys:
    def __init__(self, dir, name, kind):
        self.kind = kind
        self.log = open(dir / f"{name}.log", "w")
        self.tcl = open(dir / f"{name}.tcl", "w")
        # --foreground keeps yosys in our process group, so Ctrl-C reaches it
        cmd = ["timeout", "--foreground", str(TIMEOUT), "prlimit", f"--as={2 << 30}"]
        cmd += ["setarch", "-R", YOSYS, "-q", "-m", PLUGIN, "-C"]
        self.proc = Popen(cmd, stdin=PIPE, stdout=PIPE, stderr=STDOUT, text=True)

    def run(self, *words):
        code = "yosys " + " ".join(f"{{{w}}}" for w in words)
        self.tcl.write(code + "\n")
        self.tcl.flush()
        lines = []
        try:
            self.proc.stdin.write(PROTOCOL % code)
            self.proc.stdin.flush()
            for ln in self.proc.stdout:
                if ln.startswith("@@ 0 "):
                    return
                if ln.startswith("@@ "):
                    error = last_match(lines, "ERROR|Error", ln[5:].strip())
                    raise Finding(f"{self.kind} {code}: {error}")
                self.log.write(ln)
                lines.append(ln)
        except BrokenPipeError:
            pass
        self.log.flush()
        # timeout exits 124 when it kills yosys
        kind = "timeout" if self.proc.wait() == 124 else "crash"
        error = last_match(lines, "ERROR|Assert|Abort|Segmentation", "no output")
        raise Finding(f"{kind} {code[:200]}: {error}")

    def close(self):
        try:
            self.proc.stdin.close()
        except BrokenPipeError:
            pass
        self.proc.wait()
        self.proc.stdout.close()
        self.log.close()
        self.tcl.close()


def last_match(lines, regex, default):
    found = [ln.strip() for ln in lines if re.search(regex, ln)]
    return found[-1] if found else default


class Generator:
    def __init__(self, rng):
        self.rng = rng
        self.ports, self.leaves, self.children, self.nets = {}, {}, {}, {}
        # most seeds are small
        self.scale = rng.choice([1, 1, 1, 2, 5])

    def verilog(self):
        names = [f"m{i}" for i in range(self.rng.randint(1, 3), 0, -1)] + ["top"]
        return "\n".join(self.module(n, names[:i][::-1]) for i, n in enumerate(names))

    def fresh(self, prefix):
        self.count += 1
        return f"{prefix}{self.count}"

    def wire(self, prefix, width=1):
        name = self.fresh(prefix)
        self.body.append(f"wire {bus(width)}{name};")
        self.sources += [name] if width == 1 else bus_bits(name, width)
        return name

    def source(self):
        if self.rng.random() < 0.08:
            return f"1'b{self.rng.randint(0, 1)}"
        return self.rng.choice(self.sources)

    def module(self, name, later):
        rng = self.rng
        self.count, self.body, self.sources = 0, [], []
        self.clocks = ["clk", "clk2"]
        ports = [("input", port, 1) for port in FIXED]
        ports += [("input", f"in{i}", 1) for i in range(rng.randint(1, 4))]
        ports += [("input", "bi", rng.randint(2, 4))] if rng.random() < 0.3 else []
        ports += [("output", f"out{i}", 1) for i in range(rng.randint(1, 3))]
        ports += [("output", "bo", rng.randint(2, 4))] if rng.random() < 0.3 else []
        for dir, port, width in ports[len(FIXED) :]:
            if dir == "input":
                self.sources += [port] if width == 1 else bus_bits(port, width)
        inputs = len(self.sources)
        self.leaves[name], self.children[name] = [], []
        flops = [
            (self.fresh("r"), rng.choice(list(FLOPS)), self.wire("q"), self.wire("qn"))
            for _ in range(rng.randint(0, 3 * self.scale))
        ]
        for child in later:
            for _ in range(int(rng.random() < 0.4) + int(name == "top")):
                self.instance(name, child)
        for _ in range(rng.randint(3, 12 * self.scale)):
            self.gate(name, rng.choice(list(GATES)))
        if rng.random() < 0.5:
            pins = f".CK(clk), .E({self.source()}), .SE(1'b0), .GCK(gck)"
            self.body += ["wire gck;", f"CLKGATETST_X1 cg ({pins});"]
            self.leaves[name].append(("cg", "CLKGATETST"))
            self.clocks.append("gck")
        for flop, family, q, qn in flops:
            clock, d = rng.choice(self.clocks), self.source()
            pins = f".CK({clock}), .Q({q}), .QN({qn}), .D({d}){FLOPS[family]}"
            self.body.append(f"{family}_X1 {flop} ({pins});")
            self.leaves[name].append((flop, family))
        # top outputs never take a top input directly
        inner = self.sources[inputs:] if name == "top" else self.sources
        for dir, port, width in ports:
            if dir == "output" and inner:
                for bit in [port] if width == 1 else bus_bits(port, width):
                    self.body.append(f"assign {bit} = {rng.choice(inner)};")
        self.ports[name] = ports
        self.nets[name] = self.sources[inputs:]
        decls = [f"{dir} {bus(width)}{port}" for dir, port, width in ports]
        body = "\n".join(self.body)
        return f"module {name} ({', '.join(decls)});\n{body}\nendmodule\n"

    def instance(self, name, child):
        pins = [f".{port}({port})" for port in FIXED]
        for dir, port, width in self.ports[child][len(FIXED) :]:
            if dir == "input":
                conn = f"{{{', '.join(self.source() for _ in range(width))}}}"
            else:
                conn = self.wire("w", width)
            pins.append(f".{port}({conn})")
        inst = self.fresh("s")
        self.body.append(f"{child} {inst} ({', '.join(pins)});")
        self.children[name].append((inst, child))

    def gate(self, name, family):
        inputs, output = GATES[family]
        gate = self.fresh("u")
        pins = []
        for pin in inputs.split():
            source = self.rng.choice(self.clocks) if pin == "G" else self.source()
            pins.append(f".{pin}({source})")
        pins.append(f".{output}({self.wire('n')})")
        self.body.append(f"{family}_X1 {gate} ({', '.join(pins)});")
        self.leaves[name].append((gate, family))

    def paths(self, module="top", prefix=""):
        found = [(prefix + cell, family) for cell, family in self.leaves[module]]
        for inst, child in self.children[module]:
            found += self.paths(child, f"{prefix}{inst}/")
        return found

    def scopes(self, module="top", prefix=""):
        found = []
        for inst, child in self.children[module]:
            found.append((prefix + inst, child))
            found += self.scopes(child, f"{prefix}{inst}/")
        return found

    def sdc(self):
        rng = self.rng
        leaves = self.paths()
        flops = [path for path, family in leaves if family in FLOPS]
        gates = [(path, family) for path, family in leaves if family in GATES]
        gated = [path for path, family in leaves if family == "CLKGATETST"]
        inputs = ["rst"] + [
            port if width == 1 else f"{port}[*]"
            for dir, port, width in self.ports["top"][len(FIXED) :]
            if dir == "input"
        ]
        ports = f"[get_ports {{{' '.join(inputs)}}}]"
        small = rng.randint(0, 9) / 100
        lines = [
            f"create_clock -name clk -period {rng.choice([0.3, 0.5, 1.0])} [get_ports clk]",
            f"create_clock -name clk2 -period {rng.choice([0.3, 0.5, 1.0])} [get_ports clk2]",
            f"set_input_delay {rng.randint(0, 9) / 100} -clock clk {ports}",
            f"set_output_delay {rng.randint(0, 9) / 100} -clock clk [all_outputs]",
            "set_load 0.01 [all_outputs]",
        ]
        if gated and rng.random() < 0.5:
            pin = f"{rng.choice(gated)}/GCK"
            lines.append(
                f"create_generated_clock -name gclk -source [get_ports clk] -divide_by 1 [get_pins {pin}]"
            )
        extras = [
            "set_clock_groups -asynchronous -group clk -group clk2",
            f"set_clock_uncertainty {small} [all_clocks]",
            f"set_clock_latency {small} [get_clocks clk]",
            f"set_driving_cell -lib_cell BUF_X1 {ports}",
            f"set_input_transition {small} {ports}",
            f"set_case_analysis {rng.randint(0, 1)} [get_ports {{{rng.choice(inputs)}}}]",
            "set_max_transition 0.2 [current_design]",
            "set_max_fanout 4 [current_design]",
            "set_max_capacitance 0.05 [current_design]",
            "set_propagated_clock [all_clocks]",
            "set_false_path -from [get_ports rst]",
        ]
        lines += [line for line in extras if rng.random() < 0.3]
        for _ in range(rng.randint(0, 2) if flops else 0):
            a, b, port = rng.choice(flops), rng.choice(flops), rng.choice(inputs)
            options = [
                f"set_false_path -from [get_pins {a}/CK] -to [get_pins {b}/D]",
                f"set_multicycle_path 2 -setup -to [get_pins {b}/D]",
                f"set_max_delay 0.2 -from [get_ports {{{port}}}] -to [get_pins {b}/D]",
            ]
            lines.append(rng.choice(options))
        for path, family in rng.sample(gates, min(len(gates), rng.randint(0, 2))):
            options = [
                f"set_disable_timing [get_cells {path}]",
                f"set_false_path -through [get_pins {path}/{GATES[family][1]}]",
            ]
            lines.append(rng.choice(options))
        # scope and net refs
        scopes = self.scopes()
        nets = self.nets["top"] + [
            f"{path}/{bit}" for path, child in scopes for bit in self.nets[child]
        ]
        for _ in range(rng.randint(0, 3)):
            path, child = rng.choice(scopes)
            dir, port, width = rng.choice(self.ports[child][len(FIXED) :])
            bits = [port] if width == 1 else bus_bits(port, width)
            pin = f"{{{path}/{rng.choice(bits)}}}"
            net = f"{{{rng.choice(nets)}}}"
            options = [
                f"set_false_path -through [get_pins {pin}]",
                f"set_max_delay 0.4 -through [get_pins {pin}]",
                f"set_disable_timing [get_pins {pin}]",
                f"set_clock_latency 0.1 [get_pins {{{path}/clk}}]",
                f"set_max_delay 0.4 -through [get_cells {path}]",
                f"set_false_path -through [get_nets {net}]",
                f"set_max_delay 0.4 -through [get_nets {net}]",
                f"set_load 5 [get_nets {net}]",
            ]
            if dir == "input":
                value = rng.randint(0, 1)
                options.append(f"set_case_analysis {value} [get_pins {pin}]")
            lines.append(rng.choice(options))
        return "\n".join(lines) + "\n"


def bus(width):
    return f"[{width - 1}:0] " if width > 1 else ""


def bus_bits(port, width):
    return [f"{port}[{i}]" for i in range(width)]


def load_modules(path):
    modules = json.loads(Path(path).read_text())["modules"]
    top = next(n for n, m in modules.items() if "top" in m["attributes"])
    return modules, top


class Design:
    def __init__(self, path):
        modules, top = load_modules(path)
        self.lib = {n for n, m in modules.items() if "blackbox" in m["attributes"]}
        self.modules = {n: m for n, m in modules.items() if n not in self.lib}
        self.live = set()
        self.reach(top)

    # the original of a copy_module can be unused
    def reach(self, name):
        self.live.add(name)
        for cell in self.modules[name]["cells"].values():
            if cell["type"] in self.modules and cell["type"] not in self.live:
                self.reach(cell["type"])

    def cells(self, kind):
        types = self.lib if kind == "leaf" else self.modules
        found = []
        for module in sorted(self.live):
            cells = sorted(self.modules[module]["cells"].items())
            found += [(module, n, c) for n, c in cells if c["type"] in types]
        return found

    def wires(self):
        found = []
        for module in sorted(self.live):
            ports = self.modules[module]["ports"]
            names = sorted(self.modules[module]["netnames"])
            found += [(module, n) for n in names if n not in ports]
        return found

    def pins(self, dir, families=()):
        found = []
        for module, name, cell in self.cells("leaf"):
            if families and cell_family(cell["type"]) not in families:
                continue
            for port, port_dir in sorted(cell["port_directions"].items()):
                if port_dir == dir and port in cell["connections"]:
                    found.append((module, name, port, cell["connections"][port][0]))
        return found

    def sig(self, module, bit):
        if isinstance(bit, str):
            return f"1'{bit}"
        nets = self.modules[module]["netnames"]
        for _, name in sorted((net["hide_name"], name) for name, net in nets.items()):
            net = nets[name]
            plain = "offset" not in net and "upto" not in net and "[" not in name
            if bit in net["bits"] and plain:
                if len(net["bits"]) == 1:
                    return name
                return f"{name}[{net['bits'].index(bit)}]"
        raise NoTarget

    # a load on a flop output or a module input closes no loop
    def sources(self, module):
        pins = self.pins("output", FLOPS)
        found = [bit for m, _, _, bit in pins if m == module]
        for name, port in sorted(self.modules[module]["ports"].items()):
            if port["direction"] == "input" and name not in FIXED:
                found += port["bits"]
        return [bit for bit in found if isinstance(bit, int)]


def cell_family(type):
    return type.split("_X")[0]


def pick(items, index):
    if not items:
        raise NoTarget
    return items[index % len(items)]


def cell_sel(module, cell):
    return f"{module}/c:{pattern(cell)}"


def pattern(name):
    return re.sub(r"([][*?\\])", r"\\\1", name)


def in_module(module, *commands):
    return [["cd", module], *commands, ["cd", ".."]]


def op_flatten_one(design, target, choice, new):
    module, cell, _ = pick(design.cells("scope"), target)
    return [["flatten", cell_sel(module, cell)]]


def op_copy_module(design, target, choice, new):
    module, cell, data = pick(design.cells("scope"), target)
    copy = f"{data['type']}_{new}"
    return [
        ["copy", data["type"], copy],
        ["chtype", "-set", copy, cell_sel(module, cell)],
    ]


def op_rename(design, target, choice, new):
    if choice % 3 == 2:
        module, name = pick(design.wires(), target)
    else:
        module, name, _ = pick(design.cells("leaf" if choice % 3 else "scope"), target)
    return in_module(module, ["rename", name, new])


def op_resize(design, target, choice, new):
    module, cell, data = pick(design.cells("leaf"), target)
    family = cell_family(data["type"]) + "_X"
    sizes = sorted(n for n in design.lib if n.startswith(family) and n != data["type"])
    return [["chtype", "-set", pick(sizes, choice), cell_sel(module, cell)]]


def op_buffer(design, target, choice, new):
    before_input = choice % 2
    pins = design.pins("input" if before_input else "output")
    module, cell, port, bit = pick(pins, target)
    net = design.sig(module, bit)
    # after an output, the driver keeps its net only if no other wire or port has it
    nets = design.modules[module]["netnames"].values()
    if not before_input and (sum(bit in n["bits"] for n in nets) > 1 or "[" in net):
        raise NoTarget
    to, source = (new, net) if before_input else (net, new)
    return insert(module, cell, port, new, to, source, "BUF_X1", "A", "Z")


# the cell pin gets the new wire, then insbuf puts the cell between to and source
def insert(module, cell, port, new, to, source, *buffer):
    return [
        ["add", "-wire", new, "1", module],
        *in_module(
            module,
            ["connect", "-nomap", "-port", cell, port, new],
            ["connect", "-nomap", "-set", to, source],
        ),
        ["insbuf", "-buf", *buffer, f"{module}/w:{pattern(to)}"],
    ]


# a copy of the gate that drives a load takes over that load, like a resizer clone
def op_clone(design, target, choice, new):
    module, cell, port, bit = pick(design.pins("input"), target)
    gates = design.pins("output", GATES)
    gate = pick([c for m, c, _, b in gates if m == module and b == bit], choice)
    data = design.modules[module]["cells"][gate]
    kind = data["type"]
    inputs, output = GATES[cell_family(kind)]
    pins = inputs.split()
    sigs = [design.sig(module, data["connections"][pin][0]) for pin in pins]
    # insbuf cannot buffer a constant
    if sigs[0].startswith("1'"):
        raise NoTarget
    commands = insert(module, cell, port, new, new, sigs[0], kind, pins[0], output)
    # name the copy, the load takes the wire on an input and keeps its name
    driver = f"%ci1:+[{output}]"
    commands.append(["rename", "-wire", "-suffix", "_c", f"{module}/w:{new}", driver])
    rest = zip(pins[1:], sigs[1:])
    connects = [["connect", "-port", f"{new}_c", pin, sig] for pin, sig in rest]
    return commands + in_module(module, *connects)


def op_unbuffer(design, target, choice, new):
    buffers = [c for c in design.cells("leaf") if c[2]["type"].startswith("BUF_")]
    module, cell, data = pick(buffers, target)
    source = design.sig(module, data["connections"]["A"][0])
    sink = design.sig(module, data["connections"]["Z"][0])
    return [
        ["delete", cell_sel(module, cell)],
        *in_module(module, ["connect", "-set", sink, source]),
    ]


def op_reconnect(design, target, choice, new):
    module, cell, port, _ = pick(design.pins("input"), target)
    source = design.sig(module, pick(design.sources(module), choice))
    return in_module(module, ["connect", "-port", cell, port, source])


def op_tie(design, target, choice, new):
    module, cell, port, _ = pick(design.pins("input"), target)
    return in_module(module, ["connect", "-port", cell, port, f"1'{choice % 2}"])


def op_delete(design, target, choice, new):
    module, cell, _ = pick(design.cells("leaf"), target)
    return [["delete", cell_sel(module, cell)]]


def op_submod(design, target, choice, new):
    cells = design.cells("leaf")
    module, _, _ = pick(cells, target)
    same = [cell for m, cell, _ in cells if m == module]
    chosen = sorted({pick(same, target + i * choice) for i in range(1 + choice % 3)})
    return [["submod", "-name", new] + [cell_sel(module, cell) for cell in chosen]]


# name -> weight, neutral, op or commands. A neutral op loses no constraint and keeps
# the slacks. opt_clean has no -purge, it would drop $scopeinfo.
OPS = {
    "flatten_one": (3, True, op_flatten_one),
    "flatten_all": (1, True, [["flatten"]]),
    "copy_module": (2, True, op_copy_module),
    "rename": (5, True, op_rename),
    "save_load": (1, True, [["design", "-save", "fz"], ["design", "-load", "fz"]]),
    "splitnets": (2, True, [["splitnets"]]),
    "resize": (3, False, op_resize),
    "buffer": (3, False, op_buffer),
    "unbuffer": (2, False, op_unbuffer),
    "reconnect": (3, False, op_reconnect),
    "tie": (2, False, op_tie),
    "delete": (2, False, op_delete),
    "submod": (2, False, op_submod),
    "opt_clean": (2, False, [["opt_clean"]]),
    "opt_merge": (1, False, [["opt_merge", "-share_all"]]),
    "clone": (2, False, op_clone),
    "hilomap": (1, False, [["hilomap", "-singleton", *TIES]]),
    "insbuf": (1, False, [["insbuf", "-buf", "BUF_X1", "A", "Z"]]),
}


def program(rng, count):
    lines = []
    while len(lines) < count:
        neutral_only = rng.random() < 0.4
        kinds = {
            name: weight
            for name, (weight, neutral, _) in OPS.items()
            if (neutral or not neutral_only) and rng.random() < 0.7
        }
        if not kinds:
            continue
        names, weights = zip(*kinds.items())
        for _ in range(rng.randint(1, 6)):
            name = rng.choices(names, weights)[0]
            lines.append(f"{name} {rng.randrange(1 << 20)} {rng.randrange(1 << 20)}")
        lines.append("sync 0 0")
    return lines


def sta_name(raw):
    return re.sub(r"([/\[\]\\])", r"\\\1", raw)


# leaf pin -> the leaf pins and top ports of its net, or =0 or =1, named like the
# adapter names them, by scope path and RTLIL names
class RefNets:
    def __init__(self, path):
        self.modules, top = load_modules(path)
        self.parent = {}
        self.pins = {}
        self.ports = {}
        self.outputs = []
        self.unfold(top, "", {})
        for name, port in self.modules[top]["ports"].items():
            for i, bit in enumerate(port["bits"]):
                index = f"[{i}]" if len(port["bits"]) > 1 else ""
                self.ports[sta_name(name) + index] = self.node("", {}, bit)

    def find(self, node):
        while self.parent.get(node, node) != node:
            node = self.parent[node]
        return node

    def union(self, a, b):
        a, b = self.find(a), self.find(b)
        if a != b:
            # a constant stays the root
            if a in ("0", "1"):
                a, b = b, a
            self.parent[a] = b

    # outer maps the port bits of the scope to nodes of its parent
    def node(self, scope, outer, bit):
        if bit in ("0", "1"):
            return bit
        if isinstance(bit, int):
            return outer.get(bit, (scope, bit))
        return object()

    def unfold(self, name, scope, outer):
        for cell_name, cell in sorted(self.modules[name]["cells"].items()):
            conns = cell["connections"]
            if cell["type"] == "$barrier":
                for a, y in zip(conns["A"], conns["Y"]):
                    self.union(self.node(scope, outer, a), self.node(scope, outer, y))
            child = self.modules.get(cell["type"])
            if child is None:
                continue
            path = scope + sta_name(cell_name)
            if "blackbox" in child["attributes"]:
                for port, bits in conns.items():
                    self.pins[f"{path}/{port}"] = self.node(scope, outer, bits[0])
                    if child["ports"].get(port, {}).get("direction") == "output":
                        self.outputs.append(f"{path}/{port}")
                continue
            inner = {}
            for port, data in child["ports"].items():
                for bit, outer_bit in zip(data["bits"], conns.get(port, [])):
                    there = self.node(scope, outer, outer_bit)
                    if isinstance(bit, int) and bit not in inner:
                        inner[bit] = there
                    else:
                        # a feedthrough or a constant port
                        self.union(self.node(path + "/", inner, bit), there)
            self.unfold(cell["type"], path + "/", inner)

    # a net with two leaf drivers, see order_bound
    def multi_driven(self):
        roots = Counter(self.find(self.pins[pin]) for pin in self.outputs)
        return any(n > 1 for root, n in roots.items() if root not in ("0", "1"))

    def conn(self):
        groups = {}
        for name, node in [*self.pins.items(), *self.ports.items()]:
            groups.setdefault(self.find(node), []).append(name)
        conn = {}
        for name, node in self.pins.items():
            root = self.find(node)
            conn[name] = (
                f"={root}" if root in ("0", "1") else tuple(sorted(groups[root]))
            )
        return conn


def live_conn(path):
    conn = {}
    for ln in Path(path).read_text().splitlines():
        pin, *members = [w for w in ln.split("\t") if w]
        if members[:1] in (["=0"], ["=1"]):
            conn[pin] = members[0]
        else:
            conn[pin] = tuple(sorted({pin, *members}))
    return conn


def conn_diff(got, want):
    for pin in sorted(set(got) | set(want)):
        # a liberty pin with no RTLIL port, like IQ of a flop, has no net
        if pin not in want and got[pin] == (pin,):
            continue
        if got.get(pin) != want.get(pin):
            return f"{pin} live {got.get(pin)} RTLIL {want.get(pin)}"


# rows of (key, slack), a key is delay, endpoint, startpoint and the two clocks,
# or slew and a pin
def read_slacks(path):
    rows = []
    for ln in Path(path).read_text().splitlines():
        *key, slack = ln.split("\t")
        if re.fullmatch(r"-?[0-9.e+-]+", slack):
            rows.append((tuple(key), float(slack)))
    return rows


def worst(rows):
    found = {}
    for key, slack in rows:
        found[key] = min(slack, found.get(key, slack))
    return found


# a path past the PATHS listed ones of its endpoint can be missing on one side,
# stock lists PATHS per clock group
def past_listed(rows, key, slack):
    group = key[:2] + key[4:]
    listed = [s for k, s in rows if k[:2] + k[4:] == group]
    return len(listed) >= PATHS and slack >= max(listed) - TOLERANCE


def slack_diff(got, want):
    live, fresh = worst(got), worst(want)
    for key in sorted(set(live) | set(fresh)):
        a, b = live.get(key), fresh.get(key)
        if a is not None and b is not None and abs(a - b) <= TOLERANCE:
            continue
        if b is None and past_listed(want, key, a):
            continue
        if a is None and past_listed(got, key, b):
            continue
        return f"{key} live {a} fresh {b}"


# worst slack per endpoint, a drop can take a slew command too
def ends(rows):
    paths = [(key[:2], slack) for key, slack in rows if key[0] != "slew"]
    return list(worst(paths).items())


# like ends, per clock pair
def clock_ends(rows):
    return list(worst((key[:2] + key[3:], slack) for key, slack in rows).items())


# stock times loops and multi-driven nets in graph order
def order_bound(rows):
    return any(key == ("order",) for key, _ in rows)


def same_slacks(got, want):
    got = sorted((key[0], slack) for key, slack in got)
    want = sorted((key[0], slack) for key, slack in want)
    return len(got) == len(want) and all(
        a[0] == b[0] and abs(a[1] - b[1]) <= TOLERANCE for a, b in zip(got, want)
    )


def sdc_heads(path):
    text = re.sub(r"\\\n\s*", " ", Path(path).read_text())
    skip = ("#", "current_design")
    return Counter(
        ln.split()[0] for ln in text.splitlines() if ln and not ln.startswith(skip)
    )


class Case:
    def __init__(self, dir):
        self.dir = dir
        self.yosys = Yosys(dir, "live", "error")
        self.window = []
        self.last_slacks = None
        self.last_heads = Counter()
        self.propagated = False

    def start(self):
        (self.dir / "fz.tcl").write_text(STA_TCL % PATHS)
        self.yosys.run("read_liberty", "-lib", LIB)
        self.yosys.run("read_verilog", self.dir / "seed.v")
        self.yosys.run("hierarchy", "-top", "top")
        sdc = self.dir / "seed.sdc"
        self.propagated = "set_propagated_clock" in sdc.read_text()
        self.link(self.yosys, sdc)
        self.sync()

    def link(self, yosys, sdc):
        fz = self.dir / "fz.tcl"
        yosys.run("opensta_net", "-liberty", LIB, "-link", "-sdc", sdc, "-source", fz)

    def step(self, line, number):
        name, target, choice = line.split()
        if name == "sync":
            return self.sync()
        commands = OPS[name][2]
        if callable(commands):
            self.yosys.run("write_json", self.dir / "state.json")
            design = Design(self.dir / "state.json")
            try:
                commands = commands(design, int(target), int(choice), f"fz{number}")
            except NoTarget:
                return
        for words in commands:
            self.yosys.run(*words)
        self.window.append(name)

    def sync(self):
        d = self.dir
        self.yosys.run("tee", "-q", "-o", d / "sync.log", "opensta_net")
        log = (d / "sync.log").read_text()
        if rebuild := last_match(log.splitlines(), "cannot rebuild", None):
            raise Finding(f"rebuild {rebuild}")
        dumps = f"::fz::conn {{{d}/live.conn}} ; ::fz::slacks {{{d}/live.slack}}"
        dumps += f" ; write_sdc -no_timestamp {{{d}/w.sdc}}"
        self.yosys.run("opensta_net", "-eval", dumps)
        self.yosys.run("write_rtlil", d / "dump.il")
        self.yosys.run("write_json", d / "dump.json")
        nets = RefNets(d / "dump.json")
        want = nets.conn()
        if diff := conn_diff(live_conn(d / "live.conn"), want):
            raise Finding(f"connectivity {diff}")
        live = read_slacks(d / "live.slack")
        if nets.multi_driven():
            live.append((("order",), 1.0))
        self.check_fresh(live)
        self.check_follow(live, log)
        self.window = []

    def check_fresh(self, live):
        d = self.dir
        fresh = Yosys(d, "fresh", "fresh")
        try:
            fresh.run("read_liberty", "-lib", LIB)
            fresh.run("read_rtlil", d / "dump.il")
            self.link(fresh, d / "w.sdc")
            fresh.run("opensta_net", "-eval", f"::fz::slacks {{{d}/fresh.slack}}")
        finally:
            fresh.close()
        fresh_rows = read_slacks(d / "fresh.slack")
        if order_bound(live) or order_bound(fresh_rows):
            return
        if diff := slack_diff(live, fresh_rows):
            raise Finding(f"timing {diff}")

    def check_follow(self, live, log):
        heads = sdc_heads(self.dir / "w.sdc")
        # "applied without" and "dropped ... from it" keep the command
        gone = r"`(\S+) .*` (?:dropped: |lost or changed: (?:no object found|failed|a netlist constant))"
        reported = Counter(re.findall(gone, log))
        for head, count in self.last_heads.items():
            left = count - heads[head]
            if left > reported[head]:
                raise Finding(
                    f"silent_loss {left} {head} gone, {reported[head]} reported"
                )
        losses = re.findall(r"`.*` lost or changed.*", log)
        if self.window and all(OPS[name][1] for name in self.window):
            if losses:
                raise Finding(f"follow_loss {losses[0]}")
            by_order = order_bound(live) or order_bound(self.last_slacks)
            got, want = live, self.last_slacks
            # after a drop only the worst slacks stay, stock can list other paths
            if "dropped: " in log:
                got, want = ends(got), ends(want)
            # CRPR path order depends on names
            elif self.propagated:
                got, want = clock_ends(got), clock_ends(want)
            if not by_order and not same_slacks(got, want):
                raise Finding(
                    f"follow_timing slacks changed by {' '.join(self.window)}"
                )
        self.last_heads, self.last_slacks = heads, live


def run_case(job):
    dir, seed, ops = job
    new = not (dir / "seed.v").exists()
    if new:
        dir.mkdir(parents=True, exist_ok=True)
        rng = random.Random(seed)
        gen = Generator(rng)
        (dir / "seed.v").write_text(gen.verilog())
        (dir / "seed.sdc").write_text(gen.sdc())
        (dir / "prog.txt").write_text("\n".join(program(rng, ops)) + "\n")
    (dir / "fail.txt").unlink(missing_ok=True)
    finding = None
    case = Case(dir)
    try:
        case.start()
        for number, line in enumerate((dir / "prog.txt").read_text().splitlines()):
            case.step(line, number)
    except Finding as e:
        finding = str(e)
    except Exception as e:
        finding = f"harness {e!r}"
    finally:
        case.yosys.close()
    if finding:
        (dir / "fail.txt").write_text(finding + "\n")
    elif new:
        shutil.rmtree(dir)
    return seed, finding


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument("out")
    ap.add_argument("first", type=int)
    ap.add_argument("count", type=int, nargs="?", default=1)
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--ops", type=int, default=30, help="instructions per case")
    args = ap.parse_args()
    out = Path(args.out).resolve()
    seeds = range(args.first, args.first + args.count)
    jobs = [(out / str(s), s, args.ops) for s in seeds]
    failed = 0
    with Pool(args.jobs) as pool:
        for seed, finding in pool.imap_unordered(run_case, jobs):
            print(seed, finding or "pass", flush=True)
            failed += finding is not None
    if failed:
        sys.exit(f"{failed} of {args.count} failed")


if __name__ == "__main__":
    main()
