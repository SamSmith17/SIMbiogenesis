class_name GraphDcLoad
extends RefCounted

## DC loads on the system graph (F-021 Phase 2).
##
## A load (appliance / acload, Network Designer devices included) whose specs
## say `dc_in: true` gets a + and − DC terminal (`dcPositive`, `dcNegative`).
## When its + terminal is wired to the site's battery bank it runs off the
## bank and leaves the AC sum; how it is fed decides what the battery pays:
##
##   - straight to the bank (a battery, a controller's battery terminal, a DC
##     bus tank, another DC load's terminal, a DC breaker): its watts;
##   - through a DC-DC converter (a controller with specs.kind "dc_dc", load
##     side out, battery / dcIn side in): its watts ÷ the converter's
##     efficiency (`conversion_efficiency`, default CONV_EFF_DEFAULT);
##   - through a charge controller's LOAD terminal (`loadPositive`): its
##     watts, cut when the bank falls to the controller's low-voltage
##     disconnect and back at its reconnect (DcLedger.lvd_step).
##
## A DC load whose + leg reaches only a battery inside a camp or a living
## vehicle is "on its own battery" and is not counted (those islands have
## their own power model). A + leg that reaches nothing runs on nothing.
##
## Pure over a GraphModel: the topology is cached on the graph's revisions;
## the watts are read per call (on / off, schedules).

const DC_HANDLES: Array = [
	{"id": "dcPositive", "polarity": "positive", "rx": 0.2, "ry": 0.0},
	{"id": "dcNegative", "polarity": "negative", "rx": 0.8, "ry": 0.0},
]
const LOAD_TYPES: Array = ["appliance", "acload"]
## Victron Orion-Tr Smart 12/12-30 data sheet: 87 % (isolated); a generic
## buck / boost converter is 85–95 %. Used when a converter carries none.
const CONV_EFF_DEFAULT := 0.87
## A controller's load output with no setting: off at 20 % SOC, back at 40 %.
## An estimate (typical "battery life" style defaults), flagged on readouts.
const LVD_SOC_DEFAULT := 0.20
const LVR_SOC_DEFAULT := 0.40
const MAX_HOPS := 24

static var _cache_model: WeakRef = null
static var _cache_key := ""
static var _cache_topo: Dictionary = {}


## True for a load that can run on DC (it has the terminals).
static func is_dc_capable(item: Dictionary) -> bool:
	return str(item.get("type", "")) in LOAD_TYPES \
		and bool((item.get("specs", {}) as Dictionary).get("dc_in", false))


static func dc_handles() -> Array:
	return DC_HANDLES.duplicate(true)


## The wiring, cached on the graph's revisions:
## {loads: {iid: {battery, terminal, eff, converters: [ids]}},
##  off_bank: {iid: reason}, terminals: {ctrl id: {lvd, lvr, estimate}}}
## Drop the cached topology (a DC breaker tripped: a sim write, which moves
## no revision the key reads).
static func invalidate() -> void:
	_cache_key = ""


static func topology(model: GraphModel) -> Dictionary:
	if model == null:
		return {"loads": {}, "off_bank": {}, "terminals": {}}
	var flat := GraphNesting.flat_connections_cached(model)
	var key := "%d|%d|%d|%d" % [int(model.struct_rev), int(model.user_rev), flat.size(), model.items.size()]
	if _cache_model != null and _cache_model.get_ref() == model and key == _cache_key:
		return _cache_topo
	var topo := _build(model, flat)
	_cache_model = weakref(model)
	_cache_key = key
	_cache_topo = topo
	return topo


## True when this load runs on the bank (so it is not an AC load).
static func is_dc_path(model: GraphModel, item_id: String) -> bool:
	return (topology(model)["loads"] as Dictionary).has(item_id)


## What the DC loads draw right now:
## {direct_kw, conv_loss_kw, terminals: [{id, kw, lvd, lvr, estimate}],
##  by_item: {iid: {w, via "bank"|"converter"|"terminal", ctrl}}, off_bank: {iid: why}}
## `direct_kw` includes converter losses; terminal loads are listed per
## controller so the caller can apply its low-voltage cut.
## Phase 3: each DC wire's current and, with wire losses on (`losses` −1 =
## the player's setting, read through `tree`; 0 / 1 = forced), its I²R loss
## go into `wires` {conn id: {amps, volts, loss_w, drop_pct}} and
## `wire_loss_kw` (inside `direct_kw`: the battery pays it). Telemetry is
## written onto the real wires as GraphAcLoad does for AC (dc_amps,
## dc_volts, loss_w, drop_pct, overload_ratio).
static func compute(model: GraphModel, tree: SceneTree = null, sim_host: Node = null,
		losses: int = -1) -> Dictionary:
	var out := {"direct_kw": 0.0, "conv_loss_kw": 0.0, "terminals": [], "by_item": {},
		"off_bank": {}, "wires": {}, "wire_loss_kw": 0.0}
	if model == null:
		return out
	var topo := topology(model)
	out["off_bank"] = (topo["off_bank"] as Dictionary).duplicate()
	var loads: Dictionary = topo["loads"]
	if loads.is_empty():
		return out
	var flat := GraphNesting.flat_connections_cached(model)
	var term_kw: Dictionary = {}
	for iid: String in loads.keys():
		var item := model.get_item(iid)
		if item.is_empty() or bool(item.get("is_ghost", false)):
			continue
		var w := item_watts(model, item, tree, sim_host, flat)
		var path: Dictionary = loads[iid]
		var eff := clampf(float(path.get("eff", 1.0)), 0.05, 1.0)
		var at_bank := w / eff
		var ctrl := str(path.get("terminal", ""))
		var via := "terminal" if not ctrl.is_empty() else ("converter" if eff < 1.0 else "bank")
		(out["by_item"] as Dictionary)[iid] = {"w": w, "via": via, "ctrl": ctrl, "bank_w": at_bank}
		if not ctrl.is_empty():
			term_kw[ctrl] = float(term_kw.get(ctrl, 0.0)) + at_bank / 1000.0
		else:
			out["direct_kw"] = float(out["direct_kw"]) + at_bank / 1000.0
		out["conv_loss_kw"] = float(out["conv_loss_kw"]) + (at_bank - w) / 1000.0
	var terms: Dictionary = topo["terminals"]
	var ids := term_kw.keys()
	ids.sort()
	for cid in ids:
		var t: Dictionary = terms.get(cid, {}) as Dictionary
		(out["terminals"] as Array).append({"id": str(cid), "kw": float(term_kw[cid]),
			"lvd": float(t.get("lvd", LVD_SOC_DEFAULT)), "lvr": float(t.get("lvr", LVR_SOC_DEFAULT)),
			"estimate": bool(t.get("estimate", true))})
	_wire_currents(model, loads, out, tree, losses)
	return out


## The current in each DC wire (its loads' watts at that wire's voltage:
## the load's below a converter, the battery's above it) and its I²R loss
## when wire losses are on.
static func _wire_currents(model: GraphModel, loads: Dictionary, out: Dictionary, tree: SceneTree,
		losses: int) -> void:
	var amps: Dictionary = {}   # conn id -> A
	var volts: Dictionary = {}
	var by: Dictionary = out["by_item"]
	for iid: String in by.keys():
		var e: Dictionary = by[iid]
		var path: Dictionary = loads.get(iid, {}) as Dictionary
		var v_bank := float(path.get("v_bank", 12.0))
		var v_load := load_voltage(model, model.get_item(iid), path, v_bank)
		e["volts"] = v_load
		e["amps"] = float(e.get("w", 0.0)) / v_load if v_load > 0.0 else 0.0
		for leg in [path.get("path", []), path.get("neg", [])]:
			for step in (leg as Array):
				var cid := str((step as Array)[0])
				var bank_side := str((step as Array)[1]) == "bank"
				var v := v_bank if bank_side else v_load
				var w := float(e.get("bank_w", 0.0)) if bank_side else float(e.get("w", 0.0))
				if v <= 0.0:
					continue
				amps[cid] = float(amps.get(cid, 0.0)) + w / v
				volts[cid] = v
	# A wire that carried a DC load and no longer does (a breaker tripped, a
	# load switched to AC) reads 0, not its last current.
	for c in model.connections:
		var cd: Dictionary = c
		if float(cd.get("dc_amps", 0.0)) != 0.0 and not amps.has(str(cd.get("id", ""))):
			cd["dc_amps"] = 0.0
			cd["loss_w"] = 0.0
			cd["drop_pct"] = 0.0
			cd["overload_ratio"] = 0.0
	if amps.is_empty():
		return
	var global_on := false
	if losses == 1:
		global_on = true
	elif losses < 0:
		global_on = GraphAcLoad.losses_enabled(tree)
	var real: Dictionary = {}
	for c in model.connections:
		real[str((c as Dictionary).get("id", ""))] = c
	var loss_w := 0.0
	var wires: Dictionary = out["wires"]
	for cid: String in amps.keys():
		var a := float(amps[cid])
		var v := float(volts[cid])
		var rec := {"amps": a, "volts": v, "loss_w": 0.0, "drop_pct": 0.0}
		var conn: Dictionary = real.get(cid, {}) as Dictionary
		var type_id := ConduitKinds.derive_type_for_connection(conn) if not conn.is_empty() else ""
		var on := false
		if not conn.is_empty() and losses != 0 and ConduitKinds.is_electrical_type(type_id):
			on = bool(conn.get("simulate_losses", global_on))
		var ratio := 0.0
		if on:
			var meta: Dictionary = ConduitSpecs.loss_meta(type_id, conn.get("conduit_style", {}) as Dictionary)
			var length := maxf(float(conn.get("route_length_m", 0.0)), float(conn.get("estimated_length", 0.0)))
			# A kind's resistance is the loop's (both conductors) unless it is a
			# single conductor; a DC graph wire is one conductor, + or −.
			var per_m := float(meta.get("resistance_ohm_per_m", 0.0))
			if not bool(ConduitKinds.type_meta(type_id).get("single_conductor", false)):
				per_m *= 0.5
			var r := per_m * length
			rec["loss_w"] = a * a * r
			rec["drop_pct"] = a * r / v
			ratio = ConduitLoss.electrical_overload_ratio(a, float(meta.get("ampacity_a", 0.0)))
			loss_w += float(rec["loss_w"])
		wires[cid] = rec
		if not conn.is_empty():
			conn["dc_amps"] = a
			conn["dc_volts"] = v
			conn["loss_w"] = float(rec["loss_w"])
			conn["drop_pct"] = float(rec["drop_pct"])
			conn["overload_ratio"] = ratio
	out["wire_loss_kw"] = loss_w / 1000.0
	out["direct_kw"] = float(out["direct_kw"]) + loss_w / 1000.0


## The site bank's voltage: its bus voltage (batteries in series add up,
## GraphDcElectrical), else the battery's own.
static func bank_voltage(model: GraphModel, battery_id: String) -> float:
	var bat := model.get_item(battery_id)
	var v := float((bat.get("specs", {}) as Dictionary).get("voltage", 0.0))
	var dc: Dictionary = GraphDcElectrical.analyze(model, GraphNesting.flat_connections_cached(model))
	for b in (dc.get("banks", []) as Array):
		if ((b as Dictionary).get("battery_ids", []) as Array).has(battery_id):
			var bv := float((b as Dictionary).get("bus_voltage", 0.0))
			if bv > 0.0:
				return bv
	return v if v > 0.0 else 12.0


## A DC load's voltage: its own dc_v, else its converter's output, else the bank's.
static func load_voltage(model: GraphModel, item: Dictionary, path: Dictionary, v_bank: float) -> float:
	var v := float((item.get("specs", {}) as Dictionary).get("dc_v", 0.0))
	if v > 0.0:
		return v
	for c in (path.get("converters", []) as Array):
		var cv := float((model.get_item(str(c)).get("specs", {}) as Dictionary).get("system_voltage", 0.0))
		if cv > 0.0:
			return cv
	return v_bank


## One DC load's draw (W): its own (GraphAcLoad's rules for on / off, scene
## devices and schedules, without the AC bus) plus, for a PoE switch or
## injector on DC, the devices it powers.
static func item_watts(model: GraphModel, item: Dictionary, tree: SceneTree, sim_host: Node,
		flat: Array) -> float:
	var w := GraphAcLoad.dc_item_watts(model, item, tree, sim_host)
	# A Network Designer device's graph watts include its wall adapter; on DC
	# it draws its own (specs.dc_watts), in the same proportion.
	var sp: Dictionary = item.get("specs", {}) as Dictionary
	var avg := float(sp.get("avg_watts", 0.0))
	if w > 0.0 and avg > 0.0 and float(sp.get("dc_watts", 0.0)) > 0.0:
		w *= float(sp["dc_watts"]) / avg
	if w > 0.0 and NetPower.is_pse(item):
		var ends: Array = GraphAcLoad._ends_index(flat).get(str(item.get("id", "")), []) as Array
		for pd in NetPower.poe_children(item, ends, model.get_item):
			var child := model.get_item(str(pd))
			if not child.is_empty():
				w += GraphAcLoad.dc_item_watts(model, child, tree, sim_host)
	return maxf(w, 0.0)


# ------------------------------------------------------------------ topology

static func _build(model: GraphModel, flat: Array) -> Dictionary:
	var out := {"loads": {}, "off_bank": {}, "terminals": {}, "island_loads": {}}
	var ends: Dictionary = {}   # "iid|handle" -> [[other iid, other handle, conn id], …]
	for c in flat:
		var conn: Dictionary = c
		if bool(conn.get("severed", false)):
			continue
		if not str(conn.get("polarity", "")) in ["positive", "negative", "smart_battery"]:
			continue
		var cid := str(conn.get("id", ""))
		var a := "%s|%s" % [str(conn.get("source_item_id", "")), str(conn.get("source_handle_id", ""))]
		var b := "%s|%s" % [str(conn.get("target_item_id", "")), str(conn.get("target_handle_id", ""))]
		if not ends.has(a):
			ends[a] = []
		if not ends.has(b):
			ends[b] = []
		(ends[a] as Array).append([str(conn.get("target_item_id", "")), str(conn.get("target_handle_id", "")), cid])
		(ends[b] as Array).append([str(conn.get("source_item_id", "")), str(conn.get("source_handle_id", "")), cid])
	if ends.is_empty():
		return out
	var islands := GraphSystems.island_scopes(model)
	for item: Dictionary in model.items:
		if not is_dc_capable(item):
			continue
		var iid := str(item.get("id", ""))
		if not ends.has(iid + "|dcPositive"):
			continue
		var own_island := str(islands.get(str(item.get("scope_id", "root")), "")) if not islands.is_empty() else ""
		var res := _trace(model, ends, iid, "Positive", islands)
		if res.has("battery") and own_island.is_empty():
			res["neg"] = (_trace(model, ends, iid, "Negative", islands).get("path", []) as Array)
			res["v_bank"] = bank_voltage(model, str(res["battery"]))
			(out["loads"] as Dictionary)[iid] = res
			var cid := str(res.get("terminal", ""))
			if not cid.is_empty() and not (out["terminals"] as Dictionary).has(cid):
				(out["terminals"] as Dictionary)[cid] = lvd_thresholds(model, model.get_item(cid),
					str(res["battery"]))
		elif res.has("island_battery"):
			# A camp's or a vehicle's own load on its own battery: that island's
			# power model takes it (CampPowerModel's DC load), not the site's.
			(out["island_loads"] as Dictionary)[iid] = res
			if own_island.is_empty():
				(out["off_bank"] as Dictionary)[iid] = "On a camp's or a vehicle's battery: that system pays for it."
		elif not own_island.is_empty():
			pass   # an island's load that is not wired to its battery: an AC load there
		else:
			(out["off_bank"] as Dictionary)[iid] = "Its + terminal reaches no battery."
	return out


## Breadth-first from the load's + (or −) terminal. The first battery reached
## wins (fewest hops); the path's converters multiply the efficiency, and the
## first controller load terminal on the way is the one that cuts it. `path`
## is the wires walked, each [conn id, "load" | "bank"] (bank = past a
## converter, at the battery's voltage). A battery inside a camp or vehicle is
## returned as `island_battery` with its island.
static func _trace(model: GraphModel, ends: Dictionary, start: String, pol: String,
		islands: Dictionary) -> Dictionary:
	var queue: Array = [[start, "dc" + pol, 1.0, "", [], 0, []]]
	var seen := {}
	var island_res := {}
	while not queue.is_empty():
		var s: Array = queue.pop_front()
		var node := str(s[0])
		var handle := str(s[1])
		var eff := float(s[2])
		var term := str(s[3])
		var convs: Array = s[4]
		var hops := int(s[5])
		var path: Array = s[6]
		var k := "%s|%s" % [node, handle]
		if seen.has(k) or hops > MAX_HOPS:
			continue
		seen[k] = true
		var side := "bank" if not convs.is_empty() else "load"
		for o in (ends.get(k, []) as Array):
			var oid := str((o as Array)[0])
			var oh := str((o as Array)[1])
			var p2 := path.duplicate()
			p2.append([str((o as Array)[2]), side])
			var other := model.get_item(oid)
			if other.is_empty():
				continue
			var ot := str(other.get("type", ""))
			var osp: Dictionary = other.get("specs", {}) as Dictionary
			if ot in ["battery", "smartbattery"]:
				if bool(osp.get("destroyed", false)) or GraphDcElectrical.is_packed(other):
					continue
				var isl := str(islands.get(str(other.get("scope_id", "root")), "")) if not islands.is_empty() else ""
				var res := {"battery": oid, "terminal": term, "eff": eff, "converters": convs, "path": p2}
				if not isl.is_empty():
					if island_res.is_empty():
						island_res = {"island_battery": oid, "island": isl, "terminal": term, "eff": eff,
							"converters": convs, "path": p2}
					continue
				return res
			var nxt: Array = []   # [handle, eff, term, convs]
			if ot == "controller":
				var is_conv := str(osp.get("kind", "")) == "dc_dc"
				if oh == "load" + pol:
					if is_conv:
						var c2 := convs.duplicate()
						c2.append(oid)
						var ce := conversion_efficiency(osp) if pol == "Positive" else 1.0
						nxt.append(["battery" + pol, eff * ce, term, c2])
						nxt.append(["dcIn" + pol, eff * ce, term, c2])
					else:
						nxt.append(["battery" + pol, eff, oid if term.is_empty() else term, convs])
				elif oh == "battery" + pol:
					nxt.append([oh, eff, term, convs])   # the bank bus: one node
			elif ot == "resource" and str(osp.get("resource_kind", "")) == "dc_electricity":
				nxt.append([oh, eff, term, convs])
				nxt.append(["negative" if oh == "positive" else "positive", eff, term, convs])
			elif ot == "breaker" and oh in ["input", "output"]:
				if bool(osp.get("closed", true)) and not bool(osp.get("tripped", false)):
					nxt.append(["output" if oh == "input" else "input", eff, term, convs])
			elif ot == "combiner" and (oh == "output" or oh.begins_with("input")):
				# A distributor (the wire sheet's): its inputs and its output are one bus.
				nxt.append(["output", eff, term, convs])
				for ii in range(1, 9):
					nxt.append(["input%d" % ii, eff, term, convs])
			elif ot in LOAD_TYPES and oh == "dc" + pol:
				nxt.append([oh, eff, term, convs])   # loads sharing one feed
			for n in nxt:
				queue.append([oid, str((n as Array)[0]), float((n as Array)[1]), str((n as Array)[2]),
					(n as Array)[3], hops + 1, p2])
	return island_res


## A converter's efficiency (0..1): the inspector writes a percent.
static func conversion_efficiency(sp: Dictionary) -> float:
	var ce := float(sp.get("conversion_efficiency_pct", -1.0)) / 100.0
	if ce <= 0.0:
		ce = float(sp.get("conversion_efficiency", CONV_EFF_DEFAULT))
	return CONV_EFF_DEFAULT if ce <= 0.0 else clampf(ce, 0.05, 1.0)


## A controller load output's cut-off and reconnect as SOC fractions:
## `lvd_soc_pct` / `lvr_soc_pct` when set; else `lvd_v` / `lvr_v` turned into
## SOC through the bank's chemistry (resting voltage per cell: a voltage set
## for a loaded battery reads low, so it is floored at 5 %); else the
## defaults, flagged as an estimate.
static func lvd_thresholds(model: GraphModel, ctrl: Dictionary, battery_id: String) -> Dictionary:
	var sp: Dictionary = ctrl.get("specs", {}) as Dictionary
	if sp.has("lvd_soc_pct"):
		var d := clampf(float(sp["lvd_soc_pct"]) / 100.0, 0.0, 0.95)
		var r := clampf(float(sp.get("lvr_soc_pct", float(sp["lvd_soc_pct"]) + 20.0)) / 100.0, d, 1.0)
		return {"lvd": d, "lvr": r, "estimate": false}
	if float(sp.get("lvd_v", 0.0)) > 0.0:
		var bat := model.get_item(battery_id)
		var bsp: Dictionary = bat.get("specs", {}) as Dictionary
		var chem := BattChem.infer(bsp)
		var bank_v := float(bsp.get("voltage", sp.get("system_voltage", 12.0)))
		var cell_v := float(BattChem.field(chem, "cell_nominal_v")) if not chem.is_empty() else 0.0
		if not chem.is_empty() and cell_v > 0.0 and bank_v > 0.0:
			var cells := maxf(roundf(bank_v / cell_v), 1.0)
			var d := maxf(BattChem.soc_from_ocv(chem, float(sp["lvd_v"]) / cells), 0.05)
			var rv := float(sp.get("lvr_v", float(sp["lvd_v"]) * 1.1))
			var r := maxf(BattChem.soc_from_ocv(chem, rv / cells), d + 0.05)
			return {"lvd": d, "lvr": minf(r, 1.0), "estimate": false, "chem": chem}
	return {"lvd": LVD_SOC_DEFAULT, "lvr": LVR_SOC_DEFAULT, "estimate": true}
