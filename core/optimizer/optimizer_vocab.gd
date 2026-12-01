class_name OptimizerVocab
extends RefCounted

## The optimizer's closed vocabulary, v1 (plans/LOCAL_AI_OPTIMIZER_PLAN.md
## §3.2): six rule templates with their numbers' ranges and steps, and the
## catalog of what a rule may switch or read on one graph — targets L1…,
## tanks T1…, existing rules R1… The aliases are what a brief (and later
## the local model) sees; ids stay inside this catalog.
## Pure; the graph is a GraphModel.serialize() dict.

## template -> {param: [lo, hi, step]}; `tank`, `direction`, `rule` and
## `weekdays` are not numbers and are checked by the guard.
const TEMPLATES := {
	"time_window": {"on_at": [0.0, 23.75, 0.25], "off_at": [0.0, 23.75, 0.25]},
	"soc_shed": {"off_below_pct": [10.0, 90.0, 5.0], "on_above_pct": [15.0, 95.0, 5.0],
		"for_min": [0.0, 60.0, 5.0]},
	"solar_surplus": {"on_above_w": [200.0, 20000.0, 100.0], "soc_above_pct": [50.0, 100.0, 5.0],
		"off_below_w": [0.0, 19900.0, 100.0]},
	"tank_band": {"low_pct": [5.0, 90.0, 5.0], "high_pct": [10.0, 100.0, 5.0]},
	"temp_gate": {"on_above_c": [-10.0, 45.0, 0.5], "off_below_c": [-12.0, 44.0, 0.5],
		"after": [0.0, 23.75, 0.25], "before": [0.25, 24.0, 0.25]},
	"disable_rule": {},
}
const DIRECTIONS := ["fill", "draw"]
## Item types a rule may switch. Pop-driven habitats ignore requested_state
## (measured in Phase 0), so they are never targets.
const TARGET_TYPES := ["appliance", "acload", "processor"]
## Processor roles that generate rather than consume.
const GENERATOR_ROLES := ["siphon_hydro", "hydro", "csplab", "csp_concentrator", "heliostat", "generator", "genset"]
const MAX_RULES_PER_TARGET := 6


## {targets: [{alias, id, name, type, watts}], tanks: [{alias, id, name,
## kind, cap}], rules: [{alias, item_id, auto_id, name, optimizer}],
## by_alias: {alias: entry}, by_id: {item id: alias}}.
static func catalog_for(graph: Dictionary, goals: Dictionary, padlocks: Dictionary = {}) -> Dictionary:
	var targets: Array = []
	var tanks: Array = []
	var rules: Array = []
	for it_v in graph.get("items", []):
		if not (it_v is Dictionary):
			continue
		var it: Dictionary = it_v
		var iid := str(it.get("id", ""))
		var ity := str(it.get("type", ""))
		var sp: Dictionary = it.get("specs", {}) if it.get("specs", {}) is Dictionary else {}
		var name := str(sp.get("name", iid))
		for a in sp.get("graph_automations", []):
			if a is Dictionary:
				rules.append({"item_id": iid, "auto_id": str(a.get("id", "")),
					"name": str(a.get("alias", "Automation")),
					"optimizer": (a.get("origin", {}) is Dictionary and str((a.get("origin", {}) as Dictionary).get("by", "")) == "optimizer"),
					"enabled": bool(a.get("enabled", true))})
		if bool(it.get("is_ghost", false)) or bool(sp.get("is_virtual", false)) or iid.begins_with("virtual_"):
			continue
		if ity in TARGET_TYPES and is_switchable(it) and not bool(padlocks.get(iid, false)) \
				and OptimizerGoals.role_of(goals, it) != "critical":
			targets.append({"id": iid, "name": name, "type": ity, "watts": watts_of(sp),
				"role": OptimizerGoals.role_of(goals, it)})
		elif ity == "resource" and not bool(sp.get("unlimited_capacity", false)) \
				and not bool(sp.get("stream_source", false)):
			tanks.append({"id": iid, "name": name,
				"kind": ResourceKinds.normalize_kind(str(sp.get("resource_kind", ""))),
				"cap": float(sp.get("capacity_qty", sp.get("capacity_l", 0.0)))})
	targets.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["watts"]) > float(b["watts"]) if float(a["watts"]) != float(b["watts"]) else str(a["id"]) < str(b["id"]))
	tanks.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["cap"]) > float(b["cap"]) if float(a["cap"]) != float(b["cap"]) else str(a["id"]) < str(b["id"]))
	var by_alias := {}
	var by_id := {}
	for i in targets.size():
		targets[i]["alias"] = "L%d" % (i + 1)
		by_alias[targets[i]["alias"]] = targets[i]
		by_id[targets[i]["id"]] = targets[i]["alias"]
	for i in tanks.size():
		tanks[i]["alias"] = "T%d" % (i + 1)
		by_alias[tanks[i]["alias"]] = tanks[i]
		by_id[tanks[i]["id"]] = tanks[i]["alias"]
	for i in rules.size():
		rules[i]["alias"] = "R%d" % (i + 1)
		by_alias[rules[i]["alias"]] = rules[i]
	return {"targets": targets, "tanks": tanks, "rules": rules, "by_alias": by_alias, "by_id": by_id}


## A processor whose run switch does something (not a valve / pump in a
## line, not a population node).
static func is_switchable(it: Dictionary) -> bool:
	var sp: Dictionary = it.get("specs", {}) if it.get("specs", {}) is Dictionary else {}
	if bool(sp.get("pop_driven", false)) or str(sp.get("role", "")) in ["habitat", "flowctl"]:
		return false
	# Anything that MAKES power (turbines, concentrators, gensets) is not a load
	# to shed: switching it off only ever loses energy.
	if str(sp.get("role", "")) in GENERATOR_ROLES or sp.has("turbine_kind") or sp.has("hydro_off"):
		return false
	if str(it.get("type", "")) == "processor" and FlowCtl.is_flowctl(it):
		return false
	return true


static func watts_of(sp: Dictionary) -> float:
	for k in ["watts", "avg_watts", "power_w", "rated_watts", "rated_power_w"]:
		if sp.has(k):
			return maxf(float(sp[k]), 0.0)
	return 0.0


## Snap a number onto its template range and step.
static func snap(template: String, param: String, v: float) -> float:
	var spec: Array = (TEMPLATES.get(template, {}) as Dictionary).get(param, [])
	if spec.size() < 3:
		return v
	var lo := float(spec[0])
	var hi := float(spec[1])
	var st := float(spec[2])
	return clampf(lo + roundf((clampf(v, lo, hi) - lo) / st) * st, lo, hi)
