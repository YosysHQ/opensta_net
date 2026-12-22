// Tcl commands of the sync apply, see ::ysta::run in trace/run.tcl and ::ysta::apply in trace/apply.tcl
#include "opensta_net.h"

#include "sta/Graph.hh"
#include "sta/Liberty.hh"
#include "sta/Mode.hh"
#include "sta/Sdc.hh"
#include "sta/TimingArc.hh"
#include "sta/TimingRole.hh"

USING_YOSYS_NAMESPACE

namespace opensta_net {

int tclResolve(ClientData, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[])
{
	if (wrongArgCount(interp, objc, objv, 1, 3, "word ?wire_as? ?tie_as?"))
		return TCL_ERROR;
	static const char *const names[] = {"none", "pins", "driven", "edges", nullptr};      // WireAs order
	static const char *const ties[] = {"keep", "nopath", "zero", "one", "edge", nullptr}; // TieAs order
	int index = int(WireAs::None);
	if (objc >= 3 && Tcl_GetIndexFromObj(interp, objv[2], names, "wire_as", TCL_EXACT, &index) != TCL_OK)
		return TCL_ERROR;
	int tie_index = int(TieAs::Keep);
	if (objc == 4 && Tcl_GetIndexFromObj(interp, objv[3], ties, "tie_as", TCL_EXACT, &tie_index) != TCL_OK)
		return TCL_ERROR;
	WireAs wire_as = WireAs(index);
	TieAs tie_as = TieAs(tie_index);
	Tcl_Obj *objects = Tcl_NewListObj(0, nullptr);
	bool has_no_path = false;
	for (const std::string &item : tclWords(objv[1])) {
		SdcObjectRef *ref = tokenRef(item);
		if (ref == nullptr) {
			Tcl_ListObjAppendElement(interp, objects, Tcl_NewStringObj(item.c_str(), -1));
			continue;
		}
		// a cell that is a wire now gives the command no object
		has_no_path = has_no_path || (ref->isWire() && wire_as != WireAs::Driven);
		has_no_path = appendFound(*ref, wire_as, tie_as, objects) || has_no_path;
	}
	Tcl_SetObjResult(interp, objects);
	if (!the_sta->loss.conflict.empty()) {
		Tcl_SetObjResult(interp, Tcl_NewStringObj("a case value conflicts with a netlist constant", -1));
		return TCL_ERROR;
	}
	return foundOrLost(interp, objects, has_no_path);
}

// call after the result is set, a loss puts its Tcl error there
int foundOrLost(Tcl_Interp *interp, Tcl_Obj *objects, bool empty_is_vacuous)
{
	int count = 0;
	Tcl_ListObjLength(interp, objects, &count);
	if (count != 0)
		return TCL_OK;
	if (empty_is_vacuous)
		return vacuous(interp);
	// an empty word of the user lost no object
	if (the_sta->loss.missing.empty())
		return TCL_OK;
	the_sta->loss.empty_word = true;
	Tcl_SetObjResult(interp, Tcl_NewStringObj("no object found", -1));
	return TCL_ERROR;
}

// min_args and max_args count words after the command name
bool wrongArgCount(Tcl_Interp *interp, int objc, Tcl_Obj *const objv[], int min_args, int max_args, const char *usage)
{
	if (objc > min_args && objc <= max_args + 1)
		return false;
	Tcl_WrongNumArgs(interp, 1, objv, usage);
	return true;
}

// true when each object of the ref is on a constant, the command then has no object of it
bool appendFound(const SdcObjectRef &ref, WireAs wire_as, TieAs tie_as, Tcl_Obj *objects)
{
	Handles found = ref.objects(wire_as);
	bool has_objects = !found.empty();
	if (tie_as != TieAs::Keep)
		dropTied(found, tie_as);
	bool all_tied = has_objects && found.empty();
	if (ref.isWire() && wire_as == WireAs::Driven && ref.pins.empty()) // a kept pin needs no driver
		std::erase_if(found, hasNoWireDriver);
	if (found.empty() && !all_tied && (!ref.isWire() || wire_as == WireAs::Driven))
		the_sta->loss.missing += " " + ref.name;
	the_sta->loss.partial = the_sta->loss.partial || ref.partial;
	if (!ref.isWire() || wire_as != WireAs::Edges) {
		handleList(found, objects);
		return all_tied;
	}
	for (ysta::Handle load : found)
		appendWireEdges(objects, load);
	return all_tied;
}

// drops the objects on a constant, a case value other than the constant is a conflict
void dropTied(Handles &found, TieAs tie_as)
{
	using Const = Netlist::Net::Const;
	Handles kept;
	for (ysta::Handle handle : found) {
		Const tie = tieOf(handle);
		if (tie == Const::None) {
			kept.push_back(handle);
			continue;
		}
		bool is_case_value = (tie == Const::Zero && tie_as == TieAs::Zero) || (tie == Const::One && tie_as == TieAs::One);
		std::string name = " " + objectName(&staNetwork(), handle);
		if (tie_as != TieAs::NoPath && !is_case_value)
			the_sta->loss.conflict += name;
		else
			the_sta->loss.tied += name;
	}
	found = kept;
}

Netlist::Net::Const tieOf(ysta::Handle handle)
{
	const ysta::YosysNetwork &network = staNetwork();
	if (handle.kind() == ysta::Handle::Kind::Net)
		return network.constantOf(network.recordOf(handle, &NetView::nets));
	if (handle.kind() != ysta::Handle::Kind::Pin)
		return Netlist::Net::Const::None;
	const Netlist::Pin *pin = network.recordOf(handle, &NetView::pins);
	const Netlist::Net *net = pin->net != nullptr ? pin->net : pin->inner; // a top port pin has only an inner net
	return net == nullptr ? Netlist::Net::Const::None : network.constantOf(net);
}

// see dropTied
void dropTiedCases()
{
	for (sta::Mode *mode : the_sta->modes()) {
		sta::LogicValueMap cases = mode->sdc()->caseLogicValues(); // a copy, the loop removes
		for (const auto &[pin, value] : cases)
			dropTiedCase(pin, value, mode);
	}
}

void dropTiedCase(const sta::Pin *pin, sta::LogicValue value, sta::Mode *mode)
{
	static const char *const case_values[] = {"0", "1", "X", "rising", "falling"}; // LogicValue order
	using Const = Netlist::Net::Const;
	Const tie = tieOf(ysta::Handle(pin));
	if (tie == Const::None)
		return;
	sta::LogicValue tie_value = tie == Const::One ? sta::LogicValue::one : sta::LogicValue::zero;
	std::string name = objectName(&staNetwork(), ysta::Handle(pin));
	the_sta->removeCaseAnalysis(const_cast<sta::Pin *>(pin), mode);
	const char *case_value = case_values[int(value)];
	if (value == tie_value)
		log("opensta_net: `set_case_analysis %s` dropped at %s: on a constant\n", case_value, name.c_str());
	else
		log_warning("opensta_net: `set_case_analysis %s` dropped at %s: a netlist constant is not the case "
		            "value\n", case_value, name.c_str());
}

bool hasNoWireDriver(ysta::Handle load)
{
	return std::ranges::none_of(edgesAt(load, Direction::Backward), &sta::Edge::isWire);
}

Tcl_Obj *handleList(const Handles &handles, Tcl_Obj *list)
{
	for (ysta::Handle handle : handles)
		Tcl_ListObjAppendElement(nullptr, list, Tcl_NewStringObj(objectHandle(handle).c_str(), -1));
	return list;
}

int vacuous(Tcl_Interp *interp)
{
	the_sta->loss.vacuous = true;
	Tcl_SetObjResult(interp, Tcl_NewStringObj("the new logic has no path of the command", -1));
	return TCL_ERROR;
}

// port name now, "" when its pins are not on one cell
std::string arcPort(const SdcObjectRef &ref, const std::string &port)
{
	bool has_cut = ref.gone;
	for (const auto &[old_port, is_output, pins] : ref.port_cuts) {
		has_cut = has_cut || old_port == port;
		for (const Netlist::Pin *pin : pins) {
			if (old_port == port && ref.instances.size() == 1 && pin->inst == ref.instances[0])
				return pin->port().name;
		}
	}
	return has_cut ? "" : port;
}

// pins at the cut side of one port, of each port of the side when port is ""
Handles cutPins(const SdcObjectRef &ref, PortSide side, const std::string &port)
{
	Handles found;
	for (const auto &[name, is_output, pins] : ref.port_cuts) {
		Handles cut = staNetwork().handles(pins);
		bool on_side = is_output == (side == PortSide::Outputs);
		bool is_wanted_port = port.empty() || name == port;
		if (on_side && is_wanted_port)
			found.insert(found.end(), cut.begin(), cut.end());
	}
	return found;
}

std::vector<sta::Edge *> edgesAt(const sta::Pin *pin, Direction direction)
{
	sta::Graph *graph = the_sta->ensureGraph();
	bool forward = direction == Direction::Forward;
	sta::Vertex *vertex = forward ? graph->pinDrvrVertex(pin) : graph->pinLoadVertex(pin);
	std::vector<sta::Edge *> edges;
	if (vertex == nullptr)
		return edges;
	std::unique_ptr<sta::VertexEdgeIterator> at;
	if (forward)
		at = std::make_unique<sta::VertexOutEdgeIterator>(vertex, graph);
	else
		at = std::make_unique<sta::VertexInEdgeIterator>(vertex, graph);
	while (at->hasNext())
		edges.push_back(at->next());
	return edges;
}

void appendEdges(Tcl_Obj *list, const sta::Pin *from, const sta::Pin *to)
{
	Tcl_Interp *interp = the_sta->tclInterp();
	std::string from_handle = objectHandle(ysta::Handle(from));
	std::string to_handle = objectHandle(ysta::Handle(to));
	std::string get_edges = "::get_timing_edges -from " + from_handle + " -to " + to_handle;
	if (Tcl_EvalEx(interp, get_edges.c_str(), -1, TCL_EVAL_GLOBAL) == TCL_OK)
		Tcl_ListObjAppendList(nullptr, list, Tcl_GetObjResult(interp));
}

void appendPinEdges(Tcl_Obj *list, const sta::Pin *pin, Direction direction)
{
	sta::Graph *graph = the_sta->ensureGraph();
	PinSet other_pins;
	for (sta::Edge *edge : edgesAt(pin, direction)) {
		const sta::Pin *from = edge->from(graph)->pin();
		const sta::Pin *to = edge->to(graph)->pin();
		// appendEdges gives every edge of the pin pair
		if (other_pins.insert(from == pin ? to : from).second)
			appendEdges(list, from, to);
	}
}

// a pin disable does not cut paths that end at the pin
void appendWireEdges(Tcl_Obj *list, const sta::Pin *pin)
{
	sta::Graph *graph = the_sta->ensureGraph();
	Direction direction = staNetwork().isDriver(pin) ? Direction::Forward : Direction::Backward;
	for (sta::Edge *edge : edgesAt(pin, direction)) {
		if (edge->isWire())
			appendEdges(list, edge->from(graph)->pin(), edge->to(graph)->pin());
	}
}

// a check arc is the check edges from what -from reaches to what -to reaches
// false when another port also reaches the clock or the checked pin of one
bool appendCheckEdges(ArcCut &arc)
{
	// reach ends at the outputs of the old cell
	PinSet from_reach, to_reach;
	for (ysta::Handle pin : arc.from_pins)
		reachMask(pin, Direction::Forward, ReachNothing, {}, arc.outputs, from_reach);
	for (ysta::Handle pin : arc.to_pins)
		reachMask(pin, Direction::Forward, ReachNothing, {}, arc.outputs, to_reach);
	sta::Graph *graph = the_sta->ensureGraph();
	std::set<CheckPins> checks;
	for (const sta::Pin *pin : from_reach) {
		for (sta::Edge *edge : edgesAt(pin, Direction::Forward)) {
			const sta::Pin *checked = edge->to(graph)->pin();
			if (edge->role()->isTimingCheck() && to_reach.count(checked))
				checks.insert({pin, checked});
		}
	}
	bool exact = true;
	for (const auto &[clock_pin, checked] : checks) {
		exact = exact && reachesOnly(clock_pin, arc.from_pins, arc.inputs);
		exact = exact && reachesOnly(checked, arc.to_pins, arc.inputs);
		appendEdges(arc.edges, clock_pin, checked);
	}
	return exact;
}

// edges that stand for an arc of a gone cell, they have just the arc paths
// false when an arc path has no such edge, the command is then lost
bool appendArcEdges(Tcl_Obj *list, const SdcObjectRef &ref, const std::string &from, const std::string &to)
{
	PortSide to_side = PortSide::Outputs;
	for (const auto &[port, is_output, pins] : ref.port_cuts) {
		if (!is_output && port == to)
			to_side = PortSide::Inputs; // a check arc
	}
	ReachMask check_reach = to.empty() ? ReachTarget : ReachOtherEnd;
	Handles from_pins = cutPins(ref, PortSide::Inputs, from);
	Handles inputs = cutPins(ref, PortSide::Inputs, "");
	Handles to_pins = cutPins(ref, to_side, to);
	Handles outputs = cutPins(ref, PortSide::Outputs, "");
	ArcCut arc = {
		.from_pins = from_pins,
		.inputs = inputs,
		.to_pins = to_pins,
		.outputs = outputs,
		.check_reach = check_reach,
		.edges = list,
	};
	if (to_side == PortSide::Inputs)
		return appendCheckEdges(arc);
	for (ysta::Handle pin : arc.from_pins)
		cutArcPaths(arc, pin);
	return arc.exact;
}

// The single wire or comb arc source of the pin, else nullptr
const sta::Pin *onlySource(const sta::Pin *pin)
{
	sta::Graph *graph = the_sta->ensureGraph();
	const sta::Pin *source = nullptr;
	for (sta::Edge *edge : edgesAt(pin, Direction::Backward)) {
		const sta::TimingRole *role = edge->role();
		if (role->isTimingCheck())
			continue;
		const sta::Pin *from = edge->from(graph)->pin();
		bool is_path_arc = role->isWire() || role == sta::TimingRole::combinational();
		if (!is_path_arc || (source != nullptr && source != from))
			return nullptr;
		source = from;
	}
	return source;
}

// Wire edge into the load if a one-source chain reaches a -from pin
// The load can be a -from pin itself, like after opt_merge
void appendBufferedEdges(Tcl_Obj *list, const Handles &from_pins, const sta::Pin *to)
{
	const sta::Pin *driver = onlySource(to);
	if (driver == nullptr || hasNoWireDriver(to))
		return;
	PinSet seen;
	for (const sta::Pin *pin = to; pin != nullptr && seen.insert(pin).second; pin = onlySource(pin)) {
		if (std::ranges::count(from_pins, ysta::Handle(pin)) != 0) {
			appendEdges(list, driver, to);
			return;
		}
	}
}

// Pins of the tokens in a word
Handles wordPins(Tcl_Obj *word)
{
	Handles pins;
	for (const std::string &item : tclWords(word)) {
		SdcObjectRef *ref = tokenRef(item);
		if (ref == nullptr)
			continue;
		for (ysta::Handle handle : ref->objects()) {
			if (handle.kind() == ysta::Handle::Kind::Pin)
				pins.push_back(handle);
		}
	}
	return pins;
}

// Buffered edges into each -to pin, see get_timing_edges in trace/getters.tcl
int tclBufferedEdges(ClientData, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[])
{
	if (wrongArgCount(interp, objc, objv, 2, 2, "from_word to_word"))
		return TCL_ERROR;
	Handles from_pins = wordPins(objv[1]);
	Tcl_Obj *edges = Tcl_NewListObj(0, nullptr);
	for (ysta::Handle to : wordPins(objv[2]))
		appendBufferedEdges(edges, from_pins, to);
	// Last, since appendEdges sets the result
	Tcl_SetObjResult(interp, edges);
	return TCL_OK;
}

// All same-sense edges of the pin pair disabled
bool isWholeSenseDisable(sta::Edge *edge, const sta::EdgeSet &disabled, sta::Graph *graph)
{
	const sta::Pin *to = edge->to(graph)->pin();
	int same_sense = 0;
	sta::VertexOutEdgeIterator out_edges(edge->from(graph), graph);
	while (out_edges.hasNext()) {
		sta::Edge *other = out_edges.next();
		if (other->to(graph)->pin() != to || other->sense() != edge->sense())
			continue;
		if (!disabled.contains(other))
			return false;
		same_sense++;
	}
	return same_sense > 1;
}

// Whole sense disables that write_sdc omits
int tclSameSenseDisables(ClientData, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[])
{
	if (wrongArgCount(interp, objc, objv, 1, 1, "mode"))
		return TCL_ERROR;
	sta::Mode *mode = the_sta->findMode(Tcl_GetString(objv[1]));
	if (!mode) {
		Tcl_SetObjResult(interp, Tcl_NewStringObj("no such mode", -1));
		return TCL_ERROR;
	}
	const sta::EdgeSet *disabled = mode->sdc()->disabledEdges();
	Tcl_Obj *list = Tcl_NewListObj(0, nullptr);
	// Disabled edges imply a graph, no need to build one
	sta::Graph *graph = the_sta->graph();
	for (sta::Edge *edge : *disabled) {
		if (!isWholeSenseDisable(edge, *disabled, graph))
			continue;
		Tcl_Obj *item = handleList({ysta::Handle(edge->from(graph)->pin()), ysta::Handle(edge->to(graph)->pin())});
		Tcl_ListObjAppendElement(nullptr, item, Tcl_NewStringObj(sta::to_string(edge->sense()).c_str(), -1));
		Tcl_ListObjAppendElement(nullptr, list, item);
	}
	Tcl_SetObjResult(interp, list);
	return TCL_OK;
}

// no path into the pin comes from an end that is no target
bool reachesOnly(const sta::Pin *pin, const Handles &targets, const Handles &ends)
{
	PinSet seen;
	return reachMask(pin, Direction::Backward, ReachNothing, targets, ends, seen) == ReachTarget;
}

// cuts the arc paths through the pin, by its edges when it has just such paths, else after it
void cutArcPaths(ArcCut &arc, const sta::Pin *pin)
{
	if (!arc.exact || !arc.seen.insert(pin).second)
		return;
	PinSet seen;
	ReachMask after = reachMask(pin, Direction::Forward, arc.check_reach, arc.to_pins, arc.outputs, seen);
	if ((after & ReachTarget) == 0)
		return;
	bool at_to_pin = std::ranges::count(arc.to_pins, ysta::Handle(pin)) != 0;
	if (after == ReachTarget && reachesOnly(pin, arc.from_pins, arc.inputs)) {
		bool at_from_pin = std::ranges::count(arc.from_pins, ysta::Handle(pin)) != 0;
		bool cut_at_cell_arcs = staNetwork().isDriver(pin) && !staNetwork().isLoad(pin) && !at_from_pin;
		// a -to pin has no arc path after it
		// drivers cut at their cell arcs, later loads stay cut
		// else after the pin, paths ending there stay
		if (at_to_pin)
			appendWireEdges(arc.edges, pin);
		else if (cut_at_cell_arcs)
			appendPinEdges(arc.edges, pin, Direction::Backward);
		else
			appendPinEdges(arc.edges, pin, Direction::Forward);
		return;
	}
	// arc paths end at a -to pin or at a check with other paths, no pin there has just them
	std::vector<sta::Edge *> edges = edgesAt(pin, Direction::Forward);
	bool has_check = std::ranges::any_of(edges, &sta::TimingRole::isTimingCheck, &sta::Edge::role);
	bool is_end = at_to_pin || (has_check && arc.check_reach == ReachTarget);
	arc.exact = !is_end;
	for (sta::Edge *edge : edges) {
		if (!is_end && !edge->role()->isTimingCheck())
			cutArcPaths(arc, edge->to(the_sta->graph())->pin());
	}
}

// a timing check counts as check_reach
ReachMask reachMask(const sta::Pin *pin, Direction direction, ReachMask check_reach, const Handles &targets,
                    const Handles &ends, PinSet &seen)
{
	if (std::ranges::count(targets, ysta::Handle(pin)))
		return ReachTarget;
	if (std::ranges::count(ends, ysta::Handle(pin)))
		return ReachOtherEnd;
	if (!seen.insert(pin).second)
		return ReachNothing;
	sta::Graph *graph = the_sta->ensureGraph();
	ReachMask mask = ReachNothing;
	bool has_arc = false;
	for (sta::Edge *edge : edgesAt(pin, direction)) {
		if (edge->role()->isTimingCheck()) {
			mask |= check_reach;
			continue;
		}
		sta::Vertex *next = direction == Direction::Forward ? edge->to(graph) : edge->from(graph);
		mask |= reachMask(next->pin(), direction, check_reach, targets, ends, seen);
		has_arc = true;
	}
	// a path that ends in the new logic is no arc path
	if (direction == Direction::Forward && !has_arc)
		mask |= ReachOtherEnd;
	return mask;
}

// a found cell has the port names a pass gave, ports not on one cell give the edges of appendArcEdges
int tclMovedArc(ClientData, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[])
{
	if (wrongArgCount(interp, objc, objv, 2, 2, "cell_word options"))
		return TCL_ERROR;
	const char *cell_word = Tcl_GetString(objv[1]);
	SdcObjectRef *ref = tokenRef(cell_word);
	if (ref == nullptr || ref->kind != SdcObjectRef::Kind::Instance) {
		Tcl_SetObjResult(interp, Tcl_ObjPrintf("%s is no cell of the last capture", cell_word));
		return TCL_ERROR;
	}
	std::string from, to;
	Tcl_Obj *words = Tcl_NewListObj(0, nullptr);
	bool ports_on_cell = arcWords(*ref, tclWords(objv[2]), from, to, words);
	Tcl_Obj *objects = Tcl_NewListObj(0, nullptr);
	bool is_deleted = ref->gone && ref->instances.empty() && ref->loads.empty();
	bool has_exact_cut = true;
	if (is_deleted) {
		the_sta->loss.missing += " " + ref->name;
	} else if (!ref->instances.empty() && ports_on_cell) {
		handleList(staNetwork().handles(ref->instances), objects);
	} else {
		Tcl_SetListObj(words, 0, nullptr);
		has_exact_cut = appendArcEdges(objects, *ref, from, to);
	}
	Tcl_ListObjAppendElement(interp, words, objects);
	Tcl_SetObjResult(interp, words);
	if (has_exact_cut)
		return foundOrLost(interp, objects, !is_deleted);
	Tcl_SetObjResult(interp, Tcl_NewStringObj("the new logic has the paths of the arc only with other paths", -1));
	return TCL_ERROR;
}

// appends each option with its port now, from and to get the old ports, false when a port is not on one cell
bool arcWords(const SdcObjectRef &ref, const std::vector<std::string> &options, std::string &from, std::string &to,
              Tcl_Obj *words)
{
	bool on_cell = true;
	for (size_t at = 0; at + 1 < options.size(); at += 2) {
		const std::string &option = options[at], &old_port = options[at + 1];
		if (option == "-from")
			from = old_port;
		else
			to = old_port;
		std::string port = arcPort(ref, old_port);
		on_cell = on_cell && !port.empty();
		Tcl_ListObjAppendElement(nullptr, words, Tcl_NewStringObj(option.c_str(), -1));
		Tcl_ListObjAppendElement(nullptr, words, Tcl_NewStringObj(port.c_str(), -1));
	}
	return on_cell;
}

bool isPathEnd(const sta::Pin *pin, PathSide side)
{
	const sta::Sdc *sdc = the_sta->cmdSdc();
	if (side == PathSide::Start)
		return sdc->isExceptionStartpoint(pin);
	return sdc->isExceptionEndpoint(pin);
}

void addPathEnds(const sta::Pin *pin, Handles &ends)
{
	sta::PinSeq from = {pin};
	bool flat = true, endpoints_only = true, thru_disabled = true, thru_constants = true;
	int all_levels = 0;
	sta::PinSet fanout = the_sta->findFanoutPins(&from, flat, endpoints_only, all_levels, all_levels, thru_disabled,
	                                             thru_constants, the_sta->cmdMode());
	for (const sta::Pin *end : fanout) {
		if (isPathEnd(end, PathSide::End))
			ends.push_back(end);
	}
}

void addStartsBehind(const sta::Pin *pin, Polarity polarity, MovedEnds &found, SeenStarts &seen)
{
	if (!seen.insert({pin, polarity}).second)
		return;
	bool inverted = polarity == Polarity::Inverted;
	if (isPathEnd(pin, PathSide::Start)) {
		Handles &starts = inverted ? found.inverted_starts : found.starts;
		starts.push_back(pin);
		return;
	}
	Polarity flipped = inverted ? Polarity::Same : Polarity::Inverted;
	for (sta::Edge *edge : edgesAt(pin, Direction::Forward)) {
		if (edge->role()->isTimingCheck())
			continue;
		const sta::Pin *to = edge->to(the_sta->graph())->pin();
		// arc sets lack a sense without timing_sense, arcs have one
		bool can_keep_polarity = false, can_flip_polarity = false;
		for (const sta::TimingArc *arc : edge->timingArcSet()->arcs()) {
			can_keep_polarity |= arc->sense() != sta::TimingSense::negative_unate;
			can_flip_polarity |= arc->sense() != sta::TimingSense::positive_unate;
		}
		if (can_keep_polarity)
			addStartsBehind(to, polarity, found, seen);
		if (can_flip_polarity)
			addStartsBehind(to, flipped, found, seen);
	}
}

// MovedEnds lists for ::ysta::moved_end_words, vacuous when only moved has objects
int tclMovedEnds(ClientData, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[])
{
	if (wrongArgCount(interp, objc, objv, 2, 2, "option word"))
		return TCL_ERROR;
	bool is_from = std::string_view(Tcl_GetString(objv[1])).ends_with("from");
	PathSide side = is_from ? PathSide::Start : PathSide::End;
	MovedEnds found = {.kept = Tcl_NewListObj(0, nullptr)};
	SeenStarts seen;
	for (const std::string &item : tclWords(objv[2])) {
		SdcObjectRef *ref = tokenRef(item);
		if (ref == nullptr)
			Tcl_ListObjAppendElement(interp, found.kept, Tcl_NewStringObj(item.c_str(), -1));
		else
			addMovedEnds(*ref, side, found, seen);
	}
	int kept_count = 0;
	Tcl_ListObjLength(interp, found.kept, &kept_count);
	Tcl_Obj *moved = handleList(found.moved);
	Tcl_Obj *ends = handleList(found.ends);
	Tcl_Obj *starts = handleList(found.starts);
	Tcl_Obj *inverted_starts = handleList(found.inverted_starts);
	Tcl_Obj *result_lists[] = {found.kept, moved, ends, starts, inverted_starts};
	Tcl_SetObjResult(interp, Tcl_NewListObj(std::size(result_lists), result_lists));
	bool has_new_ends = !found.ends.empty() || !found.starts.empty() || !found.inverted_starts.empty();
	if (!found.moved.empty() && kept_count == 0 && !has_new_ends)
		return vacuous(interp);
	return TCL_OK;
}

void addMovedEnds(const SdcObjectRef &ref, PathSide side, MovedEnds &found, SeenStarts &seen)
{
	bool was_end = side == PathSide::Start ? ref.was_start : ref.was_end;
	for (ysta::Handle handle : ref.objects()) {
		if (tieOf(handle) != Netlist::Net::Const::None)
			continue; // dropTied took it out
		bool is_moved_end = ref.kind == SdcObjectRef::Kind::Pin && was_end && !isPathEnd(handle, side);
		if (!is_moved_end) {
			handleList({handle}, found.kept);
			continue;
		}
		found.moved.push_back(handle);
		if (side == PathSide::Start)
			addStartsBehind(handle, Polarity::Same, found, seen);
		else
			addPathEnds(handle, found.ends);
	}
}

// the sync command goes on without the named object
int tclMissing(ClientData, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[])
{
	if (wrongArgCount(interp, objc, objv, 1, 1, "name"))
		return TCL_ERROR;
	std::string name = Tcl_GetString(objv[1]);
	the_sta->loss.missing += " " + name;
	return TCL_OK;
}

int tclLoss(ClientData, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[])
{
	if (wrongArgCount(interp, objc, objv, 3, 4, "failed error script ?drop_reason?"))
		return TCL_ERROR;
	int failed = 0;
	if (Tcl_GetBooleanFromObj(interp, objv[1], &failed) != TCL_OK)
		return TCL_ERROR;
	std::string reason = lossReason(the_sta->loss, failed, Tcl_GetString(objv[2]));
	// A drop reason drops a command that ran, see note_overrides
	bool is_dropped = reason.empty() && (the_sta->loss.vacuous || objc == 5);
	// Dropping some objects changes the command too
	bool drops_tied = reason.empty() && !is_dropped && !the_sta->loss.tied.empty();
	std::string tied = the_sta->loss.tied;
	the_sta->loss = {};
	if (!reason.empty() && !tied.empty())
		reason += ", dropped" + tied + " on a constant";
	std::string script = namedText(Tcl_GetString(objv[3]));
	if (!reason.empty())
		log_warning("opensta_net: sync: `%s` lost or changed: %s\n", script.c_str(), reason.c_str());
	if (is_dropped) {
		const char *drop_reason = objc == 5 ? Tcl_GetString(objv[4]) : "the new logic has no path of it";
		log("opensta_net: sync: `%s` dropped: %s\n", script.c_str(), drop_reason);
		the_sta->dropped++;
	}
	if (drops_tied)
		log("opensta_net: sync: `%s` dropped%s from it: on a constant\n", script.c_str(), tied.c_str());
	Tcl_SetObjResult(interp, Tcl_NewBooleanObj(!reason.empty()));
	return TCL_OK;
}

// missing before vacuous, a vacuous command is no loss but dropped, see tclLoss
std::string lossReason(const CommandLoss &loss, bool failed, const std::string &error)
{
	if (!loss.conflict.empty())
		return "a netlist constant is not the case value at" + loss.conflict;
	if (loss.empty_word || (loss.vacuous && !loss.missing.empty()))
		return "no object found for" + loss.missing;
	if (loss.vacuous)
		return "";
	if (failed)
		return "failed: " + error;
	if (!loss.missing.empty())
		return "applied without" + loss.missing;
	if (loss.partial)
		return "applied, but a wire or other logic drives an old output";
	return "";
}

// count of lost or changed commands, clocks and library objects apply by name
int resolveAndApply()
{
	Tcl_Interp *interp = the_sta->tclInterp();
	the_sta->loss = {};
	the_sta->dropped = 0;
	the_sta->tracker.resolve(staNetwork().view(), trackedRefs());
	int lost = 0;
	the_sta->replaying = true;
	bool applied = tclEval("::ysta::apply");
	the_sta->replaying = false;
	bool has_count = applied && Tcl_GetIntFromObj(interp, Tcl_GetObjResult(interp), &lost) == TCL_OK;
	if (!has_count)
		log_cmd_error("opensta_net: sync: %s\n", Tcl_GetStringResult(interp));
	return lost;
}

} // namespace opensta_net
