class_name GraphHousePower
extends RefCounted
## A house's power on the graph (F-061 P4a): reads a house group's plan and graph into a
## HousePowerModel spec, and maps a HousePowerTimeline sample back onto graph items.
## Pure over a GraphModel and the house plan: no nodes, no autoloads.
##
## A house runs its own power only when its plan's service is on (`doc.service.on`). Then
## its group is a power island of kind "house" (`power_island: true`, `power_island_kind:
## "house"`, stamped by HouseServices.sync) and the site's AC walk stops at its door: the
## house draws from the utility or its backup, never from the site's inverter.
##
## Spec circuits come from the plan's panel (LoadCenter's breakers for poles and backup),
## each with the loads reached from its breaker on the graph. A load counts at its rated
## watts while the player has it on (`requested_state` not "off"): its proxy turns
## `current_state` off when the house cuts its power, so reading that would feed back.

const KIND_HOUSE := "house"


## Whether a group compound is a house's power island.
static func is_house_island(item: Dictionary) -> bool:
	var sp: Dictionary = item.get("specs", {}) as Dictionary
	return bool(sp.get("power_island", false)) and str(sp.get("power_island_kind", "")) == KIND_HOUSE


## Every house island: [{group, house_id, scope}]. [] in a world with none (the fast path).
static func houses(model: GraphModel) -> Array:
	var out: Array = []
	if model == null:
		return out
	for it: Dictionary in model.items:
		if str(it.get("type", "")) != "compound" or not is_house_island(it):
			continue
		var sp: Dictionary = it.get("specs", {}) as Dictionary
		out.append({"group": str(it.get("id", "")), "house_id": str(sp.get(HouseServices.KEY_GROUP, "")),
			"scope": str(it.get("child_scope_id", ""))})
	return out


## Every scope inside a house island -> the group's id. {} with no house (callers test
## `is_empty()` first, so a world with no house pays nothing).
static func house_scopes(model: GraphModel) -> Dictionary:
	var all := GraphSystems.island_scopes(model)
	if all.is_empty():
		return {}
	var out := {}
	for s: String in all:
		var gid := str(all[s])
		if is_house_island(model.get_item(gid)):
			out[s] = gid
	return out


static func _rated_w(specs: Dictionary) -> float:
	for k: String in ["avg_watts", "watts", "rated_watts", "max_watts"]:
		var w := float(specs.get(k, 0.0))
		if w > 0.0:
			return w
	return 0.0


static func _wanted_on(item: Dictionary) -> bool:
	var sp: Dictionary = item.get("specs", {}) as Dictionary
	var is_on_v: Variant = item.get("is_on", null)
	if is_on_v != null and not bool(is_on_v):
		return false
	return str(sp.get("requested_state", "on")).to_lower() != "off"


## The spec a house's timeline runs on, and how its items map to circuits:
## {spec, breaker_of {circuit id: breaker item id}, circuit_of {load item id: circuit id},
##  loads [item ids], key (a hash of everything the timeline depends on)}.
static func build(model: GraphModel, group_id: String, doc: Dictionary, flat: Array = []) -> Dictionary:
	var grp := model.get_item(group_id)
	var house_id := str((grp.get("specs", {}) as Dictionary).get(HouseServices.KEY_GROUP, ""))
	var scope := str(grp.get("child_scope_id", ""))
	var svc := HouseBackupParts.of(doc)
	var idx := HouseServices.index(model, house_id)
	var cc_items: Dictionary = idx["circuits"]
	if flat.is_empty():
		flat = GraphNesting.flat_connections_cached(model)
	# AC edges inside the house, both ways
	var adj := {}
	for c: Dictionary in flat:
		var pol := str(c.get("polarity", ""))
		if not ["ac", "load", "ac_240"].has(pol):
			continue
		var a := str(c.get("source_item_id", ""))
		var b := str(c.get("target_item_id", ""))
		if not adj.has(a):
			adj[a] = []
		adj[a].append(b)
		if not adj.has(b):
			adj[b] = []
		adj[b].append(a)
	var circuits: Array = []
	var breaker_of := {}
	var circuit_of := {}
	var loads: Array = []
	for e: Dictionary in HouseFixtures.of_kind(doc, "panel"):
		var panel: Dictionary = e["fx"]
		var lc := LoadCenter.of(panel)
		var panel_item := str((idx["fixtures"] as Dictionary).get(str(panel["id"]), ""))
		var row_of := {}
		for b: Dictionary in lc.get("breakers", []):
			row_of[str(b.get("circuit", ""))] = b
		for c_v: Variant in panel.get("circuits", []):
			var c: Dictionary = c_v
			var cid := str(c["id"])
			var br: Dictionary = row_of.get(cid, {})
			var amps := float(c.get("amps", br.get("amps", HouseFixtures.DEFAULT_AMPS)))
			var poles := int(br.get("poles", 2 if float(c.get("volts", 120.0)) >= 200.0 else 1))
			var row := {"id": cid, "amps": amps, "poles": poles, "backup": bool(br.get("backup", c.get("backup", false))),
				"loads": []}
			var bid := str(cc_items.get(cid, ""))
			if bid != "":
				breaker_of[cid] = bid
				# loads reached from this breaker, not crossing another breaker or the panel
				var seen := {bid: true}
				var queue: Array = (adj.get(bid, []) as Array).duplicate()
				while not queue.is_empty():
					var nid := str(queue.pop_front())
					if seen.has(nid):
						continue
					seen[nid] = true
					var it := model.get_item(nid)
					if it.is_empty() or str(it.get("scope_id", "")) != scope:
						continue
					var ty := str(it.get("type", ""))
					# another circuit's breaker or the panel ends the circuit; a light switch
					# (an acbreaker with no circuit of its own) passes on
					if nid == panel_item or str((it.get("specs", {}) as Dictionary).get(HouseServices.KEY_CIRCUIT, "")) != "":
						continue
					if GraphAcLoad.LOAD_TYPES.has(ty):
						if not circuit_of.has(nid):
							circuit_of[nid] = cid
							loads.append(nid)
							if _wanted_on(it):
								var w := _rated_w(it.get("specs", {}) as Dictionary)
								if w > 0.0:
									(row["loads"] as Array).append({"watts": w, "surge_x": maxf(float((it.get("specs", {}) as Dictionary).get("surge_x", 1.0)), 1.0)})
					if GraphAcLoad.PASS_THROUGH_TYPES.has(ty) or GraphAcLoad.LOAD_TYPES.has(ty):
						for nb: Variant in adj.get(nid, []):
							queue.append(str(nb))
			# typed loads on the circuit row (P1's directory) count too
			for ld: Variant in c.get("loads", []):
				if ld is Dictionary and str((ld as Dictionary).get("item", "")) == "":
					(row["loads"] as Array).append((ld as Dictionary).duplicate(true))
			circuits.append(row)
	var tr: Dictionary = svc["transfer"]
	var g: Dictionary = svc["generator"]
	var alt := str(svc.get("alternate", "generator"))
	if str(tr["kind"]) == "none":
		alt = "none"
	var spec := {"circuits": circuits,
		"transfer": {"kind": str(tr["kind"]), "scope": str(tr.get("scope", "whole")), "amps": float(tr.get("amps", 30.0))},
		"alternate": alt,
		"generator": {"run_w": float(g.get("run_w", 7000.0)), "surge_w": float(g.get("surge_w", 8750.0)),
			"fuel": str(g.get("fuel", "gasoline")), "tank_l": float(g.get("tank_l", 25.0))},
		"inlet_w": float(tr.get("amps", 30.0)) * 240.0, "furnace": {}}
	return {"spec": spec, "breaker_of": breaker_of, "circuit_of": circuit_of, "loads": loads,
		"key": JSON.stringify(spec).hash()}


## What a sample means for the graph: {load item id: AC up}. Every load in the house's
## scope is listed (one not on any circuit runs while the utility is up).
static func item_ac(info: Dictionary, sample: Dictionary, timeline: HousePowerTimeline) -> Dictionary:
	var out := {}
	if sample.is_empty():
		return out
	var live := timeline.live_circuits(sample)
	var cof: Dictionary = info["circuit_of"]
	for lid: String in info["loads"]:
		out[lid] = live.has(str(cof.get(lid, "")))
	return out
