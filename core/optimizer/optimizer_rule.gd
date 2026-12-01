class_name OptimizerRule
extends RefCounted

## Ideas become ordinary graph automations (specs.graph_automations, run by
## AutomationSim in a copy and by AutomationEngine live), and patches carry
## them onto a graph copy.
##
## Idea   = {template, target (alias), params: {...}, why?} (OptimizerVocab).
## Patch  = {add: [{item_id, spec}], disable: [{item_id, auto_id}],
##           set: [{item_id, auto_id, path: [...], value}]}.
## Subject = what the tuner varies: {kind: "idea", idea} or
##           {kind: "rule", item_id, auto_id}.
## Every compiled spec carries origin {by: "optimizer", key} and an id
## "opt_<hash>_<n>" from the idea, so the same idea always compiles the same.
## Pure.

const BATTERY := "sensor.battery_level"
const SOLAR := "sensor.solar_power"
const TEMP := "sensor.outdoor_temperature"

## Numbers inside an existing rule the tuner may move: key -> [lo, hi, step].
const RULE_RANGES := {
	"hour": [0.0, 23.75, 0.25],
	"battery": [5.0, 95.0, 5.0],
	"solar": [0.0, 20000.0, 100.0],
	"tank": [0.0, 100.0, 5.0],
	"temp": [-10.0, 45.0, 0.5],
	"seconds": [0.0, 3600.0, 300.0],
}


static func idea_key(idea: Dictionary) -> String:
	var p: Dictionary = idea.get("params", {}) if idea.get("params", {}) is Dictionary else {}
	var keys := p.keys()
	keys.sort()
	var parts: Array = [str(idea.get("template", "")), str(idea.get("target", ""))]
	for k in keys:
		parts.append("%s=%s" % [k, str(p[k])])
	return "|".join(PackedStringArray(parts))


static func _hash8(s: String) -> String:
	return ("%08x" % (hash(s) & 0xffffffff))


## [{item_id, spec}] for an idea, or [] when the alias is unknown.
static func compile(idea: Dictionary, cat: Dictionary) -> Array:
	var t := str(idea.get("template", ""))
	var p: Dictionary = idea.get("params", {}) if idea.get("params", {}) is Dictionary else {}
	var tgt: Dictionary = (cat.get("by_alias", {}) as Dictionary).get(str(idea.get("target", "")), {})
	if t == "disable_rule" or tgt.is_empty():
		return []
	var iid := str(tgt["id"])
	var key := idea_key(idea)
	var base := "opt_%s" % _hash8(key)
	var name := str(tgt.get("name", iid))
	var out: Array = []
	var mk := func(n: int, alias: String, trig: Array, cond: Array, cmd: String) -> void:
		out.append({"item_id": iid, "spec": {"id": "%s_%d" % [base, n], "alias": alias, "enabled": true,
			"triggers": trig, "conditions": cond,
			"actions": [{"kind": "scene_node", "command": cmd}],
			"origin": {"by": "optimizer", "key": key}}})
	match t:
		"time_window":
			var wd: Array = p.get("weekdays", []) if p.get("weekdays", []) is Array else []
			var cond: Array = [] if wd.is_empty() else [{"kind": "time", "after_hour": 0.0, "before_hour": 24.0, "weekdays": wd.duplicate()}]
			mk.call(1, "%s on at %s" % [name, hhmm(float(p.get("on_at", 0.0)))],
				[{"kind": "time", "at_hour": float(p.get("on_at", 0.0))}], cond, "turn_on")
			mk.call(2, "%s off at %s" % [name, hhmm(float(p.get("off_at", 0.0)))],
				[{"kind": "time", "at_hour": float(p.get("off_at", 0.0))}], cond.duplicate(true), "turn_off")
		"soc_shed":
			# Off on the way down, AND whenever something else switches it on
			# while the battery is still low (the load's own schedule would
			# otherwise run it flat the next evening: the trigger only fires
			# on entering the range).
			var lo_pct := float(p.get("off_below_pct", 30.0))
			mk.call(1, "%s off below %d %% battery" % [name, int(lo_pct)],
				[{"kind": "numeric", "entity_id": BATTERY, "below": lo_pct,
					"for_seconds": float(p.get("for_min", 0.0)) * 60.0},
					{"kind": "state", "entity_id": "node.%s" % iid, "to_state": "on"}],
				[{"kind": "numeric", "entity_id": BATTERY, "below": lo_pct}], "turn_off")
			mk.call(2, "%s back on above %d %% battery" % [name, int(p.get("on_above_pct", 60))],
				[{"kind": "numeric", "entity_id": BATTERY, "above": float(p.get("on_above_pct", 60.0))}], [], "turn_on")
		"solar_surplus":
			mk.call(1, "%s on with spare sun" % name,
				[{"kind": "numeric", "entity_id": SOLAR, "above": float(p.get("on_above_w", 1000.0))}],
				[{"kind": "numeric", "entity_id": BATTERY, "above": float(p.get("soc_above_pct", 80.0))}], "turn_on")
			mk.call(2, "%s off when the sun drops" % name,
				[{"kind": "numeric", "entity_id": SOLAR, "below": float(p.get("off_below_w", 200.0))}], [], "turn_off")
		"tank_band":
			var tk: Dictionary = (cat.get("by_alias", {}) as Dictionary).get(str(p.get("tank", "")), {})
			if tk.is_empty():
				return []
			var ent := "tank.%s.level" % str(tk["id"])
			var lo := float(p.get("low_pct", 20.0))
			var hi := float(p.get("high_pct", 80.0))
			if str(p.get("direction", "fill")) == "draw":
				mk.call(1, "%s on while %s is above %d %%" % [name, str(tk["name"]), int(hi)],
					[{"kind": "numeric", "entity_id": ent, "above": hi}], [], "turn_on")
				mk.call(2, "%s off when %s drops below %d %%" % [name, str(tk["name"]), int(lo)],
					[{"kind": "numeric", "entity_id": ent, "below": lo}], [], "turn_off")
			else:
				mk.call(1, "%s on when %s drops below %d %%" % [name, str(tk["name"]), int(lo)],
					[{"kind": "numeric", "entity_id": ent, "below": lo}], [], "turn_on")
				mk.call(2, "%s off when %s is above %d %%" % [name, str(tk["name"]), int(hi)],
					[{"kind": "numeric", "entity_id": ent, "above": hi}], [], "turn_off")
		"temp_gate":
			var aft := float(p.get("after", 0.0))
			var bef := float(p.get("before", 24.0))
			mk.call(1, "%s on above %s °C" % [name, str(float(p.get("on_above_c", 30.0)))],
				[{"kind": "numeric", "entity_id": TEMP, "above": float(p.get("on_above_c", 30.0))}],
				[{"kind": "time", "after_hour": aft, "before_hour": bef}], "turn_on")
			mk.call(2, "%s off below %s °C" % [name, str(float(p.get("off_below_c", 26.0)))],
				[{"kind": "numeric", "entity_id": TEMP, "below": float(p.get("off_below_c", 26.0))}], [], "turn_off")
			if bef < 24.0:
				mk.call(3, "%s off at %s" % [name, hhmm(bef)], [{"kind": "time", "at_hour": bef}], [], "turn_off")
	return out


## The patch an idea makes (add its rules, or switch an existing rule off).
static func patch_for_idea(idea: Dictionary, cat: Dictionary) -> Dictionary:
	if str(idea.get("template", "")) == "disable_rule":
		var r: Dictionary = (cat.get("by_alias", {}) as Dictionary).get(str((idea.get("params", {}) as Dictionary).get("rule", "")), {})
		if r.is_empty():
			return {}
		return {"disable": [{"item_id": str(r["item_id"]), "auto_id": str(r["auto_id"])}]}
	var add := compile(idea, cat)
	return {} if add.is_empty() else {"add": add}


## A copy of `graph` with `patch` applied. The input is never changed.
static func apply_patch(graph: Dictionary, patch: Dictionary) -> Dictionary:
	var g := graph.duplicate(true)
	if patch.is_empty():
		return g
	var by_id := {}
	for it in g.get("items", []):
		if it is Dictionary:
			by_id[str(it.get("id", ""))] = it
	for a in patch.get("add", []):
		var it: Dictionary = by_id.get(str(a.get("item_id", "")), {})
		if it.is_empty():
			continue
		if not (it.get("specs", null) is Dictionary):
			it["specs"] = {}
		var sp: Dictionary = it["specs"]
		var autos: Array = sp.get("graph_automations", []) if sp.get("graph_automations", []) is Array else []
		autos = autos.filter(func(x: Variant) -> bool:
			return not (x is Dictionary and str((x as Dictionary).get("id", "")) == str((a["spec"] as Dictionary).get("id", ""))))
		autos.append((a["spec"] as Dictionary).duplicate(true))
		sp["graph_automations"] = autos
	for d in patch.get("disable", []):
		var spec := _find_spec(by_id, str(d.get("item_id", "")), str(d.get("auto_id", "")))
		if not spec.is_empty():
			spec["enabled"] = false
	for s in patch.get("set", []):
		var spec := _find_spec(by_id, str(s.get("item_id", "")), str(s.get("auto_id", "")))
		if spec.is_empty():
			continue
		var path: Array = s.get("path", [])
		var node: Variant = spec
		for i in range(path.size() - 1):
			var k: Variant = path[i]
			if node is Dictionary and (node as Dictionary).has(k):
				node = node[k]
			elif node is Array and int(k) >= 0 and int(k) < (node as Array).size():
				node = node[int(k)]
			else:
				node = null
				break
		if node == null or path.is_empty():
			continue
		var last: Variant = path[path.size() - 1]
		if node is Dictionary:
			node[last] = s["value"]
		elif node is Array and int(last) < (node as Array).size():
			node[int(last)] = s["value"]
	return g


static func _find_spec(by_id: Dictionary, item_id: String, auto_id: String) -> Dictionary:
	var it: Dictionary = by_id.get(item_id, {})
	var sp: Dictionary = it.get("specs", {}) if it.get("specs", {}) is Dictionary else {}
	for a in sp.get("graph_automations", []):
		if a is Dictionary and str(a.get("id", "")) == auto_id:
			return a
	return {}


## Ids of the items a patch switches (for "does it need the flow engine").
static func touched_items(patch: Dictionary) -> Array:
	var out: Array = []
	for k in ["add", "disable", "set"]:
		for e in patch.get(k, []):
			var iid := str((e as Dictionary).get("item_id", ""))
			if not iid.is_empty() and not (iid in out):
				out.append(iid)
	return out


## Whether simulating `patch` needs the copy's resource flow: it switches a
## processor, or a rule it adds / tunes reads a tank.
static func needs_flow(graph: Dictionary, patch: Dictionary) -> bool:
	var types := {}
	for it in graph.get("items", []):
		if it is Dictionary:
			types[str(it.get("id", ""))] = str(it.get("type", ""))
	for iid in touched_items(patch):
		if str(types.get(iid, "")) == "processor":
			return true
	if JSON.stringify(patch).contains("\"tank."):
		return true
	return false


# --- tunables -------------------------------------------------------------------

## The numbers the tuner may move on a subject: [{key, lo, hi, step, value}].
static func tunables(subject: Dictionary, graph: Dictionary) -> Array:
	var out: Array = []
	if str(subject.get("kind", "")) == "idea":
		var idea: Dictionary = subject["idea"]
		var t := str(idea.get("template", ""))
		var p: Dictionary = idea.get("params", {})
		var spec: Dictionary = OptimizerVocab.TEMPLATES.get(t, {})
		for k in spec.keys():
			if p.has(k):
				var r: Array = spec[k]
				out.append({"key": k, "lo": float(r[0]), "hi": float(r[1]), "step": float(r[2]), "value": float(p[k])})
		return out
	var by_id := {}
	for it in graph.get("items", []):
		if it is Dictionary:
			by_id[str(it.get("id", ""))] = it
	var a := _find_spec(by_id, str(subject.get("item_id", "")), str(subject.get("auto_id", "")))
	if a.is_empty():
		return out
	for part in ["triggers", "conditions"]:
		var list: Array = a.get(part, []) if a.get(part, []) is Array else []
		for i in list.size():
			var e: Dictionary = list[i]
			var kind := str(e.get("kind", ""))
			if kind == "time":
				for k in ["at_hour", "after_hour", "before_hour"]:
					if e.has(k) and not (k == "before_hour" and float(e[k]) >= 24.0) and not (k == "after_hour" and float(e[k]) <= 0.0 and part == "conditions" and float(e.get("before_hour", 24.0)) >= 24.0):
						out.append(_tun([part, i, k], "hour", float(e[k])))
			elif kind == "numeric":
				var ent := str(e.get("entity_id", ""))
				var cls := "battery" if ent == BATTERY else ("solar" if ent in [SOLAR, "sensor.load_power", "sensor.total_ac_load"] else ("temp" if ent == TEMP else ("tank" if ent.begins_with("tank.") else "")))
				if cls.is_empty():
					continue
				for k in ["above", "below"]:
					if e.has(k) and e[k] != null:
						out.append(_tun([part, i, k], cls, float(e[k])))
				if e.has("for_seconds") and part == "triggers":
					out.append(_tun([part, i, "for_seconds"], "seconds", float(e["for_seconds"])))
	return out


static func _tun(path: Array, cls: String, v: float) -> Dictionary:
	var r: Array = RULE_RANGES[cls]
	return {"key": JSON.stringify(path), "path": path, "lo": float(r[0]), "hi": float(r[1]),
		"step": float(r[2]), "value": v}


## The patch a subject makes with `values` ({key: number}) in place of its own.
static func subject_patch(subject: Dictionary, values: Dictionary, cat: Dictionary) -> Dictionary:
	if str(subject.get("kind", "")) == "idea":
		return patch_for_idea(idea_with(subject["idea"], values), cat)
	var sets: Array = []
	for k in values.keys():
		var path: Variant = JSON.parse_string(str(k))
		if path is Array:
			# JSON numbers come back as floats; indices must be ints.
			var p2: Array = []
			for x in path:
				p2.append(int(x) if (x is float and fmod(x, 1.0) == 0.0) else x)
			sets.append({"item_id": str(subject["item_id"]), "auto_id": str(subject["auto_id"]),
				"path": p2, "value": float(values[k])})
	return {"set": sets}


static func idea_with(idea: Dictionary, values: Dictionary) -> Dictionary:
	var out := idea.duplicate(true)
	var p: Dictionary = out.get("params", {})
	for k in values.keys():
		p[k] = values[k]
	out["params"] = p
	return out


# --- words ----------------------------------------------------------------------

static func hhmm(h: float) -> String:
	var m := int(round(fposmod(h, 24.0) * 60.0))
	return "%02d:%02d" % [(m / 60) % 24, m % 60]


## Plain words for an idea (names, never ids or aliases).
static func describe(idea: Dictionary, cat: Dictionary) -> String:
	var by: Dictionary = cat.get("by_alias", {})
	var p: Dictionary = idea.get("params", {}) if idea.get("params", {}) is Dictionary else {}
	var tgt := str((by.get(str(idea.get("target", "")), {}) as Dictionary).get("name", "a load"))
	match str(idea.get("template", "")):
		"time_window":
			var wd: Array = p.get("weekdays", []) if p.get("weekdays", []) is Array else []
			return I18n.f("Run the {load} from {on} to {off}{days}.", {"load": tgt,
				"on": hhmm(float(p.get("on_at", 0.0))), "off": hhmm(float(p.get("off_at", 0.0))),
				"days": "" if wd.is_empty() else I18n.t(" on some days")})
		"soc_shed":
			return I18n.f("Switch the {load} off when the battery falls below {lo} % and back on above {hi} %.",
				{"load": tgt, "lo": "%d" % int(p.get("off_below_pct", 30)), "hi": "%d" % int(p.get("on_above_pct", 60))})
		"solar_surplus":
			return I18n.f("Run the {load} while the panels make more than {w} and the battery is above {soc} %.",
				{"load": tgt, "w": UiText.num(float(p.get("on_above_w", 1000.0)), "W"), "soc": "%d" % int(p.get("soc_above_pct", 80))})
		"tank_band":
			var tk := str((by.get(str(p.get("tank", "")), {}) as Dictionary).get("name", "the tank"))
			if str(p.get("direction", "fill")) == "draw":
				return I18n.f("Run the {load} while {tank} is above {hi} %, until it falls below {lo} %.",
					{"load": tgt, "tank": tk, "hi": "%d" % int(p.get("high_pct", 80)), "lo": "%d" % int(p.get("low_pct", 20))})
			return I18n.f("Run the {load} when {tank} falls below {lo} %, until it is above {hi} %.",
				{"load": tgt, "tank": tk, "hi": "%d" % int(p.get("high_pct", 80)), "lo": "%d" % int(p.get("low_pct", 20))})
		"temp_gate":
			return I18n.f("Run the {load} above {on} °C between {a} and {b}, off below {off} °C.",
				{"load": tgt, "on": str(float(p.get("on_above_c", 30.0))), "off": str(float(p.get("off_below_c", 26.0))),
				"a": hhmm(float(p.get("after", 0.0))), "b": hhmm(float(p.get("before", 24.0)))})
		"disable_rule":
			var r: Dictionary = by.get(str(p.get("rule", "")), {})
			return I18n.f("Switch off the rule \"{rule}\".", {"rule": str(r.get("name", "?"))})
	return I18n.t("An automation change.")


## Words for a tuned existing rule: what moved, from what to what.
static func describe_set(subject: Dictionary, values: Dictionary, graph: Dictionary) -> String:
	var tun := tunables(subject, graph)
	var by_id := {}
	for it in graph.get("items", []):
		if it is Dictionary:
			by_id[str(it.get("id", ""))] = it
	var a := _find_spec(by_id, str(subject.get("item_id", "")), str(subject.get("auto_id", "")))
	var parts: Array = []
	for t in tun:
		var k := str(t["key"])
		if not values.has(k) or absf(float(values[k]) - float(t["value"])) < 1e-6:
			continue
		var cls := _class_of(str(k))
		parts.append("%s → %s" % [_fmt(float(t["value"]), cls, a, t), _fmt(float(values[k]), cls, a, t)])
	var it: Dictionary = by_id.get(str(subject.get("item_id", "")), {})
	var load := str((it.get("specs", {}) as Dictionary).get("name", "the load"))
	return I18n.f("Retune \"{rule}\" on the {load}: {changes}.", {"rule": str(a.get("alias", "a rule")), "load": load,
		"changes": ", ".join(PackedStringArray(parts)) if not parts.is_empty() else I18n.t("as it is")})


static func _class_of(key: String) -> String:
	if key.contains("hour"):
		return "hour"
	if key.contains("for_seconds"):
		return "seconds"
	return "value"


static func _fmt(v: float, cls: String, a: Dictionary, t: Dictionary) -> String:
	match cls:
		"hour":
			return hhmm(v)
		"seconds":
			return UiText.duration(v / 3600.0)
	var path: Array = t.get("path", [])
	var ent := ""
	if path.size() >= 2:
		var list: Array = a.get(str(path[0]), [])
		if int(path[1]) < list.size():
			ent = str((list[int(path[1])] as Dictionary).get("entity_id", ""))
	if ent == SOLAR:
		return UiText.num(v, "W")
	if ent == TEMP:
		return "%s °C" % str(v)
	return "%d %%" % int(round(v))
