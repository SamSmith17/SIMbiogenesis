class_name HouseServices
extends RefCounted

## A placed house's services in the systems graph (F-043 Phase 7): the scene half
## of HouseFixtures. Pure data lives in HouseFixtures / HouseZones; this reconciles
## the plan's fixtures with graph items and the wires between them, and draws
## each wire as a conduit run through the house's zones.
##
## One graph GROUP per house (decision D8): a compound named after the house, its
## scope holding a graph item for every fixture (`specs.house_fixture` = the
## fixture id, `bound_prop_id` = the house), one in-line breaker per circuit
## (`specs.house_circuit`, bound to the panel's fixture so every run from it starts
## at the panel face) and the wires between them. The group exposes the panel's
## AC in, the water entry and the stack's drain out, so the site can feed it.
##
## A wire made here is a house RUN when its `conduit_style.house` is the house
## prop id: ConduitRouteDispatch solves it through the zones. Circuit wires are
## made by `sync` (`house_wire` key); pipes, drains, ducts and data cables are made
## by `add_run` (`house_run` true) and persist until removed.

const KEY_GROUP := "house_group"
## On a site AC wire into a house that has its own service: drawn, carrying nothing (F-061 P4b).
const KEY_NOT_IN_USE := "not_in_use"
const KEY_FIXTURE := "house_fixture"
const KEY_CIRCUIT := "house_circuit"
const KEY_WIRE := "house_wire"
const KEY_RUN := "house_run"
const KEY_TEST := "house_test_load"
const KEY_NAMED := "house_named"       ## the name the house last gave a breaker

const AC_STYLE_SIZE := {}


static func scope_of(house_id: String) -> String:
	return "scope_house_%s" % house_id


static func view(main: Node) -> Node:
	if main == null:
		return null
	var sgv: Node = ServiceLocator.graph()
	if sgv == null:
		sgv = main.find_child("SystemGraphView", true, false)
	return sgv


static func model_of(main: Node) -> GraphModel:
	var sgv := view(main)
	var m: Variant = sgv.get("model") if sgv != null else null
	return m as GraphModel


## Runs `fn` as ONE undo step on the graph (the view's history is held while it runs).
static func edit(main: Node, fn: Callable) -> Variant:
	var sgv := view(main)
	if sgv == null:
		return fn.call()
	if sgv.has_method("edit_as_one_step"):
		return sgv.call("edit_as_one_step", fn)
	var was: bool = bool(sgv.get("_history_suppress"))
	sgv.set("_history_suppress", true)
	var res: Variant = fn.call()
	sgv.set("_history_suppress", was)
	if sgv.has_method("_push_history"):
		sgv.call("_push_history")
	if sgv.has_method("_mark_dirty_for_autosave"):
		sgv.call("_mark_dirty_for_autosave")
	return res


static func _handles_fn() -> Callable:
	var gc: Script = load("res://system_graph/graph_canvas.gd")
	var statics: Dictionary = gc.get_script_constant_map().get("HANDLES", {}) as Dictionary
	return func(it: Dictionary) -> Array: return GraphPortService.resolved_handles(it, statics)


# --- reading -------------------------------------------------------------------------

## The group item of a house, or {}.
static func group_of(m: GraphModel, house_id: String) -> Dictionary:
	for it_v: Variant in m.items:
		var it: Dictionary = it_v
		if str((it.get("specs", {}) as Dictionary).get(KEY_GROUP, "")) == house_id:
			return it
	return {}


## fixture id -> graph item id, circuit id -> breaker item id.
static func index(m: GraphModel, house_id: String) -> Dictionary:
	var fx := {}
	var cc := {}
	for it_v: Variant in m.items:
		var it: Dictionary = it_v
		var sp: Dictionary = it.get("specs", {}) as Dictionary
		if str(sp.get("bound_prop_id", "")) != house_id:
			continue
		if str(sp.get(KEY_CIRCUIT, "")) != "":
			cc[str(sp[KEY_CIRCUIT])] = str(it["id"])
		elif str(sp.get(KEY_FIXTURE, "")) != "":
			fx[str(sp[KEY_FIXTURE])] = str(it["id"])
	return {"fixtures": fx, "circuits": cc}


## Every connection that belongs to a house: [conn].
static func connections_of(m: GraphModel, house_id: String) -> Array:
	var out: Array = []
	for c_v: Variant in m.connections:
		var c: Dictionary = c_v
		if str((c.get("conduit_style", {}) as Dictionary).get("house", "")) == house_id:
			out.append(c)
	return out


static func runs_of(m: GraphModel, house_id: String) -> Array:
	var out: Array = []
	for c: Dictionary in connections_of(m, house_id):
		if bool(c.get(KEY_RUN, false)):
			out.append(c)
	return out


## The graph items of a house's SYSTEMS VIEW as a set {item id: true}: the fixtures,
## breakers and test loads bound to the house (they live inside its one group; the
## group's own card is left out, the Process lens shows what is in it), and the
## items bound to any prop mounted on the house or on something mounted on it
## (PlacedPropHosts.children_of, recursive). The scoped Process lens and As built
## draw only these and the lines between two of them.
static func scope_ids(main: Node, house_id: String) -> Dictionary:
	var out := {}
	var m := model_of(main)
	if m == null or house_id.is_empty():
		return out
	var props := {house_id: true}
	var layer := PlacedPropService._layer_for_main(main)
	if layer != null:
		var queue: Array = [house_id]
		var guard := 0
		while not queue.is_empty() and guard < 512:
			guard += 1
			var cur := str(queue.pop_front())
			for rec: Dictionary in PlacedPropHosts.children_of(layer, cur):
				var rid := str(rec.get("id", ""))
				if rid != "" and not props.has(rid):
					props[rid] = true
					queue.append(rid)
	var gscope := scope_of(house_id)
	for it_v: Variant in m.items:
		var it: Dictionary = it_v
		var sp: Dictionary = it.get("specs", {}) as Dictionary
		if str(sp.get(KEY_GROUP, "")) == house_id:
			continue
		if props.has(str(sp.get("bound_prop_id", ""))) or str(it.get("scope_id", "root")) == gscope:
			out[str(it["id"])] = true
	if layer != null:
		for pid: String in props:
			var rec2 := layer.find_by_id(pid)
			var gid := str(rec2.get("graph_item_id", ""))
			if gid != "" and not m.get_item(gid).is_empty():
				out[gid] = true
	return out


# --- sync ------------------------------------------------------------------------------

## Brings the graph in line with the doc's fixtures and circuits: items, breakers
## and the circuit wires, inside the house's group. Idempotent; live state (a
## breaker's closed / tripped, a load's state and watts) survives. -> {group,
## fixtures, circuits}.
static func sync(main: Node, house_id: String, doc: Dictionary, label: String = "House") -> Dictionary:
	var m := model_of(main)
	if m == null or house_id.is_empty():
		return {}
	return _in_bulk(main, func() -> Dictionary: return _sync(m, house_id, doc, label)) as Dictionary


## `fn` as one undo step with one refresh of the view at its end: a whole house is a
## hundred items and wires, and each write alone makes the view work everything out again.
static func _in_bulk(main: Node, fn: Callable) -> Variant:
	var sgv := view(main)
	if sgv == null or not ("_sim_bulk_update" in sgv):
		return edit(main, fn)
	return edit(main, func() -> Variant:
		var was: bool = bool(sgv.get("_sim_bulk_update"))
		sgv.set("_sim_bulk_update", true)
		var res: Variant = fn.call()
		sgv.set("_sim_bulk_update", was)
		if not was and sgv.has_method("_on_model_changed"):
			sgv.call("_on_model_changed", "add_item")
		return res)


static func _sync(m: GraphModel, house_id: String, doc: Dictionary, label: String) -> Dictionary:
	var scope := scope_of(house_id)
	var grp := group_of(m, house_id)
	if grp.is_empty():
		grp = _make_group(m, house_id, label, scope)
	var idx := index(m, house_id)
	var fx_items: Dictionary = idx["fixtures"]
	var cc_items: Dictionary = idx["circuits"]
	var want_fx := {}
	var n := 0
	for e: Dictionary in HouseFixtures.all(doc):
		var fx: Dictionary = e["fx"]
		var fid := str(fx["id"])
		want_fx[fid] = true
		if fx_items.has(fid) and not m.get_item(str(fx_items[fid])).is_empty():
			_refresh_item(m, m.get_item(str(fx_items[fid])), fx, house_id, label)
			continue
		var proto := HouseFixtures.item_for(fx, house_id, label)
		var col := n % 3
		var row := n / 3
		var it := {"type": proto["type"], "scope_id": scope, "x": 40.0 + col * 230.0, "y": 40.0 + row * 150.0,
			"width": proto["width"], "height": proto["height"], "specs": proto["specs"], "parent_compound_id": str(grp["id"])}
		if str(fx["kind"]) == "panel":
			var ph := HouseFixtures.panel_handles(fx)
			if not ph.is_empty():
				it["handles"] = ph
				it["width"] = 24.0 + 26.0 * float(ph.size() - 1)
		m.add_item(it)
		fx_items[fid] = str(it["id"])
		n += 1
	# Fixtures gone from the plan.
	for fid: String in fx_items.keys():
		if not want_fx.has(fid):
			_remove_item(m, str(fx_items[fid]))
			fx_items.erase(fid)
	# Circuits: one breaker each.
	var want_cc := {}
	var wires: Array = []
	for e: Dictionary in HouseFixtures.of_kind(doc, "panel"):
		var panel: Dictionary = e["fx"]
		var pid := str(panel["id"])
		var k := 0
		for c_v: Variant in panel.get("circuits", []):
			var c: Dictionary = c_v
			var cid := str(c["id"])
			want_cc[cid] = true
			var amps := float(c.get("amps", HouseFixtures.DEFAULT_AMPS))
			if cc_items.has(cid) and not m.get_item(str(cc_items[cid])).is_empty():
				var bit := m.get_item(str(cc_items[cid]))
				var bsp: Dictionary = (bit.get("specs", {}) as Dictionary).duplicate(true)
				var bn := "%s · %d A" % [str(c.get("name", cid)), int(amps)]
				# The name follows the circuit's (typed ones too, F-061), unless it was
				# changed on the breaker itself.
				var ours := _breaker_name_is_ours(bsp)
				var rename := ours and str(bsp.get("name", "")) != bn
				if absf(float(bsp.get("rating_a", 0.0)) - amps) > 0.01 or rename \
						or absf(float(bsp.get("volts", 120.0)) - float(c.get("volts", 120.0))) > 0.5:
					bsp["rating_a"] = amps
					if ours:
						bsp["name"] = bn
						bsp[KEY_NAMED] = bn
					bsp["volts"] = float(c.get("volts", 120.0))
					m.update_item(str(bit["id"]), {"specs": bsp})
			else:
				var specs := BreakerTrip.make_specs("%s · %d A" % [str(c.get("name", cid)), int(amps)], amps)
				specs[KEY_NAMED] = str(specs.get("name", ""))
				specs["volts"] = float(c.get("volts", 120.0))
				specs["bound_prop_id"] = house_id
				specs[KEY_FIXTURE] = pid
				specs[KEY_CIRCUIT] = cid
				var bi := {"type": BreakerTrip.TYPE, "scope_id": scope, "x": 40.0 + k * 100.0, "y": 560.0,
					"width": 80.0, "height": 90.0, "specs": specs, "parent_compound_id": str(grp["id"])}
				m.add_item(bi)
				cc_items[cid] = str(bi["id"])
			# panel circuit k -> the breaker; breaker / switch -> its members.
			if fx_items.has(pid):
				wires.append({"key": "%s>%s" % [pid, cid], "from": str(fx_items[pid]), "fh": "circuit_%d" % k,
					"to": str(cc_items[cid]), "th": "input", "route": false})
			for w: Dictionary in HouseFixtures.circuit_wiring(doc, cid):
				var src := str(w["from"])
				var src_item := str(cc_items[cid]) if src == "panel" else str(fx_items.get(src, ""))
				var dst_item := str(fx_items.get(str(w["to"]), ""))
				if src_item == "" or dst_item == "":
					continue
				wires.append({"key": "%s>%s" % [cid if src == "panel" else src, str(w["to"])], "from": src_item,
					"fh": "output", "to": dst_item, "th": _power_in(m.get_item(dst_item)), "route": true,
					"svc": "power", "awg": _awg_for(amps)})
			k += 1
	_planned_pipes(m, doc, fx_items, wires)
	_backup_wires(m, doc, fx_items, wires)
	for cid: String in cc_items.keys():
		if not want_cc.has(cid):
			_remove_item(m, str(cc_items[cid]))
			cc_items.erase(cid)
	_sync_wires(m, house_id, scope, wires, doc)
	_expose(m, str(grp["id"]), doc, fx_items)
	_stamp_island(m, str(grp["id"]), doc)
	return {"group": str(grp["id"]), "fixtures": fx_items, "circuits": cc_items}


## F-061 P4a: with its service on, a house's group is a power island of kind "house": its
## loads draw from the utility or its backup (SystemGraphView._tick_house_power), never the
## site's inverter. With it off the keys are taken away again and nothing changes.
static func _stamp_island(m: GraphModel, group_id: String, doc: Dictionary) -> void:
	var grp := m.get_item(group_id)
	if grp.is_empty():
		return
	var sp: Dictionary = grp.get("specs", {}) as Dictionary
	var on := bool(HouseBackupParts.of(doc).get("on", false))
	var is_on := bool(sp.get("power_island", false)) and str(sp.get("power_island_kind", "")) == "house"
	# the site's feed stays drawn, marked "not in use" while the house has its own service (P4b)
	for cid: String in GraphHousePower.site_wires(m, group_id):
		if bool(m.get_connection(cid).get(KEY_NOT_IN_USE, false)) != on:
			m.update_connection(cid, {KEY_NOT_IN_USE: true if on else null})
	if on == is_on:
		return
	var sp2 := sp.duplicate(true)
	if on:
		sp2["power_island"] = true
		sp2["power_island_kind"] = "house"
	else:
		sp2.erase("power_island")
		sp2.erase("power_island_kind")
	m.update_item(group_id, {"specs": sp2})


## A breaker's name is still the one the house gave it: the player has not renamed it
## on the graph. Breakers from before KEY_NAMED count as ours when they read "<name> · N A".
static func _breaker_name_is_ours(bsp: Dictionary) -> bool:
	var cur := str(bsp.get("name", ""))
	if bsp.has(KEY_NAMED):
		return cur == str(bsp[KEY_NAMED])
	var cut := cur.rfind(" · ")
	return cut > 0 and cur.substr(cut + 3).trim_suffix(" A").is_valid_int()


static func _remove_item(m: GraphModel, iid: String) -> void:
	for c_v: Variant in m.connections.duplicate():
		var c: Dictionary = c_v
		if str(c.get("source_item_id", "")) == iid or str(c.get("target_item_id", "")) == iid:
			m.remove_connection(str(c["id"]))
	m.remove_item(iid)


static func _power_in(it: Dictionary) -> String:
	return "power_in" if str(it.get("type", "")) == "processor" else "input"


static func _awg_for(amps: float) -> int:
	return int(HouseAutowire.AWG.get(int(amps), 12))


## An item whose fixture changed: a panel with more circuits, a renamed stub.
static func _refresh_item(m: GraphModel, it: Dictionary, fx: Dictionary, house_id: String, label: String) -> void:
	var sp: Dictionary = it.get("specs", {}) as Dictionary
	var want := HouseFixtures.item_for(fx, house_id, label)
	var ws: Dictionary = want["specs"]
	var patch := {}
	if str(fx["kind"]) == "panel":
		var ns := sp.duplicate(true)
		for k: String in HouseFixtures.panel_specs(fx):
			if k == "channel_count" or k.ends_with("_name") or k == "main_amps" or k == "max_amps_per_circuit" or not ns.has(k):
				ns[k] = ws[k]
		if ns.hash() != sp.hash():
			patch["specs"] = ns
		var ph := HouseFixtures.panel_handles(fx)
		if (it.get("handles", []) as Array).size() != ph.size():
			patch["handles"] = ph
			patch["width"] = 24.0 + 26.0 * float(ph.size() - 1) if not ph.is_empty() else float(want["width"])
	elif str(sp.get("name", "")) != str(ws.get("name", "")) and (fx.has("akey") or fx.has("name")):
		var ns2 := sp.duplicate(true)
		ns2["name"] = ws["name"]
		patch["specs"] = ns2
	if not patch.is_empty():
		m.update_item(str(it["id"]), patch)


const PIPE_KIND := {"cold": "water", "hot": "hot_water", "gas": "propane", "drain": "greywater", "vent": "greywater"}


## The pipes HouseAutowire laid, as wires between their fixtures.
static func _planned_pipes(m: GraphModel, doc: Dictionary, fx_items: Dictionary, wires: Array) -> void:
	for r_v: Variant in doc.get("runs", []):
		var r: Dictionary = r_v
		var svc := str(r.get("svc", ""))
		if not PIPE_KIND.has(svc):
			continue
		var a := m.get_item(str(fx_items.get(str(r["from"]), "")))
		var b := m.get_item(str(fx_items.get(str(r["to"]), "")))
		if a.is_empty() or b.is_empty():
			continue
		var kind := str(PIPE_KIND[svc])
		wires.append({"key": str(r["key"]), "from": str(a["id"]), "fh": ProcessEdit.source_handle(a, kind),
			"to": str(b["id"]), "th": ProcessEdit.target_handle(b, kind), "route": true, "svc": svc, "kind": kind,
			"size": float(r.get("size", 0.0))})


## The backup gear's cables (F-061 P3a): the meter to the panel's service, the inlet to the
## transfer switch or panel. They stand open: the house's timeline (F-061 P4) carries the power.
static func _backup_wires(m: GraphModel, doc: Dictionary, fx_items: Dictionary, wires: Array) -> void:
	for r_v: Variant in doc.get("runs", []):
		var r: Dictionary = r_v
		if not bool(r.get("backup", false)):
			continue
		var a := m.get_item(str(fx_items.get(str(r["from"]), "")))
		var b := m.get_item(str(fx_items.get(str(r["to"]), "")))
		if a.is_empty() or b.is_empty():
			continue
		var th := "ac_in" if str((b.get("specs", {}) as Dictionary).get("house_kind", "")) == "panel" else "input"
		wires.append({"key": str(r["key"]), "from": str(a["id"]), "fh": "output", "to": str(b["id"]), "th": th,
			"route": true, "svc": "power", "awg": int(r.get("awg", 10))})


## What a house's run is drawn as: its conduit type, style and what it carries, for the
## player's choice of materials and look.
static func _dress(house_id: String, w: Dictionary, choice: Dictionary, planned: Dictionary) -> Dictionary:
	var out := {"visible_3d": true, "route_solver": "v2"}
	var style := {"house": house_id}
	var svc := str(w.get("svc", "power"))
	var run: Dictionary = planned.get(str(w["key"]), {}) as Dictionary
	var cd := HouseAutowire.conduit_for(run if not run.is_empty() else w, choice)
	style.merge(cd.get("style", {}) as Dictionary)
	out["conduit_type"] = str(cd.get("type", "romex"))
	if str(choice.get("look", "")) == "real":
		style["house_look"] = "real"
	if not run.is_empty():
		style["plan_run"] = str(run["key"])
		style["plan_sig"] = hash(run["path"])
		if str(run.get("tee", "")) != "":
			style["tee"] = str(run["tee"])
	if svc != "power":
		out["house_service"] = {"cold": "water"}.get(svc, svc)
		out["resource_kind"] = str(w["kind"])
		out["resource_type"] = str(w["kind"])
		if svc == "drain":
			out["house_drain"] = true
	out["conduit_style"] = style
	return out


static func _sync_wires(m: GraphModel, house_id: String, scope: String, wires: Array, doc: Dictionary) -> void:
	var choice := HouseAutowire.choices_of(doc)
	var planned := {}
	for r_v: Variant in doc.get("runs", []):
		planned[str((r_v as Dictionary)["key"])] = r_v
	var have := {}
	for c: Dictionary in connections_of(m, house_id):
		if str(c.get(KEY_WIRE, "")) != "":
			have[str(c[KEY_WIRE])] = c
		elif bool(c.get(KEY_RUN, false)):
			_dress_by_hand(m, house_id, c, choice)
	var want := {}
	for w: Dictionary in wires:
		var key := str(w["key"])
		want[key] = true
		var dress := _dress(house_id, w, choice, planned) if bool(w["route"]) else {}
		if have.has(key):
			var old: Dictionary = have[key]
			if str(old.get("source_item_id", "")) == str(w["from"]) and str(old.get("target_item_id", "")) == str(w["to"]) \
					and str(old.get("source_handle_id", "")) == str(w["fh"]):
				var patch := {}
				for k: String in dress:
					if not old.has(k) or not _same(old[k], dress[k]):
						patch[k] = dress[k]
				if not patch.is_empty():
					m.update_connection(str(old["id"]), patch)
				continue
			m.remove_connection(str(old["id"]))
		var conn := {"polarity": "resource" if w.has("kind") else "ac", "scope_id": scope, "source_item_id": w["from"],
			"source_handle_id": w["fh"], "target_item_id": w["to"], "target_handle_id": w["th"], KEY_WIRE: key,
			"conduit_style": {"house": house_id}}
		conn.merge(dress, true)
		m.add_connection(conn)
	for key: String in have.keys():
		if not want.has(key):
			m.remove_connection(str((have[key] as Dictionary)["id"]))


static func _same(a: Variant, b: Variant) -> bool:
	return JSON.stringify(a, "", true) == JSON.stringify(b, "", true)


## A pipe the player drew takes the house's materials and look too.
static func _dress_by_hand(m: GraphModel, house_id: String, c: Dictionary, choice: Dictionary) -> void:
	var svc := str({"water": "cold", "hot": "hot", "drain": "drain", "gas": "gas"}.get(str(c.get("house_service", "")), ""))
	var style: Dictionary = (c.get("conduit_style", {}) as Dictionary).duplicate(true)
	var patch := {}
	if svc != "":
		var cd := HouseAutowire.conduit_for({"svc": svc, "size": 2.0 if svc == "drain" else 0.5}, choice)
		if str(c.get("conduit_type", "")) != str(cd["type"]):
			patch["conduit_type"] = str(cd["type"])
			style = {"house": house_id}
			style.merge(cd["style"])
		if str(c.get("resource_kind", "")) == "":
			patch["resource_kind"] = str(PIPE_KIND[svc])
	if str(choice.get("look", "")) == "real":
		style["house_look"] = "real"
	else:
		style.erase("house_look")
	if not _same(style, c.get("conduit_style", {})):
		patch["conduit_style"] = style
	if not patch.is_empty():
		m.update_connection(str(c["id"]), patch)


# --- wiring the house by itself ---------------------------------------------------------------

## Plans a placed house's wiring and plumbing from what stands in it (HouseAutowire).
## Returns its {doc, notes, stats}; nothing is written.
static func plan_auto(main: Node, house_id: String, doc: Dictionary, spec: Dictionary) -> Dictionary:
	var items := HouseSpaces.items(main, house_id, doc) if house_id != "" else []
	return HouseAutowire.plan(doc, items, {"foundation": str(spec.get("foundation", "slab")),
		"roof_y": HouseZones.roof_fn_for(spec, doc)})


## Did planning change anything that is drawn or wired?
static func plan_differs(a: Dictionary, b: Dictionary) -> bool:
	var sig := func(d: Dictionary) -> String:
		var fx: Array = []
		for e: Dictionary in HouseFixtures.all(d):
			fx.append([e["storey"], e["fx"]])
		return JSON.stringify([fx, d.get("runs", []), d.get("services", {})], "", true)
	return sig.call(a) != sig.call(b)


static var _auto_due := {}


## Something in a house moved, came or went (first person, the designer's own edits go
## through the designer): plans it again when the house keeps its wiring up to date.
static func touch(main: Node, house_id: String) -> void:
	if main == null or house_id.is_empty() or _auto_due.has(house_id):
		return
	var doc := HouseSpaces.house_doc(main, house_id)
	if doc.is_empty() or not bool(HouseAutowire.choices_of(doc)["auto"]) or not main.is_inside_tree():
		return
	_auto_due[house_id] = true
	main.get_tree().create_timer(0.3).timeout.connect(func() -> void:
		_auto_due.erase(house_id)
		if is_instance_valid(main):
			_replan_placed(main, house_id))


static func _replan_placed(main: Node, house_id: String) -> void:
	var rec := PlacedPropService.get_prop_record(main, house_id)
	var doc := HouseSpaces.house_doc(main, house_id)
	if rec.is_empty() or doc.is_empty():
		return
	var spec: Dictionary = (rec["building_spec"] as Dictionary).duplicate(true)
	var r := plan_auto(main, house_id, doc, spec)
	if not plan_differs(doc, r["doc"]):
		return
	spec["plan"] = r["doc"]
	PlacedPropService.update_prop_record(main, house_id, {"building_spec": spec}, true)
	sync(main, house_id, r["doc"])


static func _make_group(m: GraphModel, house_id: String, label: String, scope: String) -> Dictionary:
	var comp := {"type": "compound", "x": 120.0, "y": 120.0, "width": 200.0, "height": 130.0, "scope_id": "root",
		"specs": {"name": "%s · services" % label, "summary": "House wiring and plumbing",
			"child_count": 0, "port_in_count": 0, "port_out_count": 0, "exposed_ports": [],
			"compound_kind": "", KEY_GROUP: house_id},
		"handles": [], "is_virtual": false}
	m.add_item(comp)
	var cid := str(comp["id"])
	m.ensure_scope(scope, "root", cid, "%s services" % label)
	m.update_item(cid, {"child_scope_id": scope})
	return m.get_item(cid)


## The group's promoted ports: the panel's AC in, the water entry, the stack's drain.
static func _expose(m: GraphModel, group_id: String, doc: Dictionary, fx_items: Dictionary) -> void:
	var eps: Array = []
	var id_map := {}
	var pick := func(kind: String) -> String:
		var l := HouseFixtures.of_kind(doc, kind)
		return str((l[0]["fx"] as Dictionary)["id"]) if not l.is_empty() else ""
	var pf: String = pick.call("panel")
	if pf != "" and fx_items.has(pf):
		id_map["panel"] = str(fx_items[pf])
		eps.append({"child": "panel", "handle_id": "ac_in", "child_handle": "ac_in", "direction": "in",
			"polarity": "ac", "kind": "", "label": "AC in"})
	var ef: String = pick.call("entry")
	if ef != "" and fx_items.has(ef):
		id_map["entry"] = str(fx_items[ef])
		eps.append({"child": "entry", "handle_id": "water_in", "child_handle": "input", "direction": "in",
			"polarity": "resource", "kind": "water", "label": "Water in"})
	var sf: String = pick.call("stack")
	if sf != "" and fx_items.has(sf):
		id_map["stack"] = str(fx_items[sf])
		eps.append({"child": "stack", "handle_id": "drain_out", "child_handle": "output", "direction": "out",
			"polarity": "resource", "kind": "greywater", "label": "Drain out"})
	var grp := m.get_item(group_id)
	var cur: Array = ((grp.get("specs", {}) as Dictionary).get("exposed_ports", []) as Array)
	var same := cur.size() == eps.size()
	if same:
		for i in cur.size():
			same = same and str((cur[i] as Dictionary).get("child_item_id", "")) == str(id_map.get(str((eps[i] as Dictionary)["child"]), ""))
	if same:
		return
	GraphComponentDefs._apply_exposed_ports(m, group_id, eps, id_map)


# --- runs ----------------------------------------------------------------------------------

## Draws a pipe, drain, duct or data cable between two fixtures:
## {ok, id, why, kind, duct?}. The run is solved through the house's zones.
static func add_run(main: Node, house_id: String, doc: Dictionary, from_fid: String, to_fid: String,
		label: String = "House") -> Dictionary:
	var m := model_of(main)
	if m == null:
		return {"ok": false, "why": "No graph to draw on."}
	var ea := HouseFixtures.find(doc, from_fid)
	var eb := HouseFixtures.find(doc, to_fid)
	if ea.is_empty() or eb.is_empty() or from_fid == to_fid:
		return {"ok": false, "why": "A run joins two different fixtures."}
	var ka := str((ea["fx"] as Dictionary)["kind"])
	var kb := str((eb["fx"] as Dictionary)["kind"])
	var rk := HouseFixtures.run_kind(ka, kb)
	if rk.is_empty():
		return {"ok": false, "why": "%s to %s is not a service. Try water entry to tap, drain to stack, vent to vent, or data to data." \
			% [HouseFixtures.label_of(ka), HouseFixtures.label_of(kb)]}
	# Flow runs from entry -> tap and drain -> stack; swap a run drawn the other way.
	var swap := (ka == "tap" and kb == "entry") or (ka == "stack" and kb == "drain") \
		or (kb == "entry" and ka == "heater") or (ka == "tap_hot" and kb == "heater") or (ka == "gas" and kb == "gas_entry")
	var src_f := to_fid if swap else from_fid
	var dst_f := from_fid if swap else to_fid
	var res := {}
	edit(main, func() -> void:
		var s := _sync(m, house_id, doc, label)
		var fx_items: Dictionary = s["fixtures"]
		var a := m.get_item(str(fx_items.get(src_f, "")))
		var b := m.get_item(str(fx_items.get(dst_f, "")))
		if a.is_empty() or b.is_empty():
			res = {"ok": false, "why": "The fixtures are not on the graph yet."}
			return
		for c_v: Variant in runs_of(m, house_id):
			var c: Dictionary = c_v
			if str(c.get("source_item_id", "")) == str(a["id"]) and str(c.get("target_item_id", "")) == str(b["id"]):
				res = {"ok": false, "why": "That run is already drawn.", "id": str(c["id"])}
				return
		var style := {"house": house_id}
		var extra := {}
		var conn := {"scope_id": scope_of(house_id), "source_item_id": str(a["id"]), "target_item_id": str(b["id"]),
			"visible_3d": true, "conduit_type": str(rk["conduit"]), "route_solver": "v2", KEY_RUN: true,
			"house_service": str(rk["service"])}
		if str(rk["polarity"]) == "data":
			var lr := ProcessEdit.link_data(m, str(a["id"]), str(b["id"]), _handles_fn())
			if not bool(lr.get("ok", false)):
				res = {"ok": false, "why": str(lr.get("why", "Could not wire those."))}
				return
			var made := m.get_connection(str(lr["id"]))
			var cs: Dictionary = (made.get("conduit_style", {}) as Dictionary).duplicate()
			cs.merge(style, true)
			m.update_connection(str(lr["id"]), {"visible_3d": true, "conduit_type": "ethernet", "conduit_style": cs,
				"route_solver": "v2", KEY_RUN: true, "house_service": "data"})
			res = {"ok": true, "id": str(lr["id"]), "why": "", "kind": "data"}
			return
		conn["polarity"] = "resource"
		conn["resource_type"] = str(rk["resource"])
		conn["resource_kind"] = str(rk["resource"])
		conn["source_handle_id"] = ProcessEdit.source_handle(a, str(rk["resource"]))
		conn["target_handle_id"] = ProcessEdit.target_handle(b, str(rk["resource"]))
		if str(rk["service"]) == "duct":
			var ra := HouseFixtures.room_of(doc, int(ea["storey"]), ea["fx"] as Dictionary)
			var duct := HouseFixtures.duct_for_room(float(ra.get("net_area", 12.0)) if not ra.is_empty() else 12.0)
			style["size_in"] = duct["size_in"]
			conn["duct_cfm"] = duct["cfm"]
			conn["duct_size_in"] = duct["size_in"]
			conn["duct_registers"] = duct["registers"]
			conn["duct_note"] = duct["note"]
			extra = duct
		if str(rk["service"]) == "drain":
			conn["house_drain"] = true
		conn["conduit_style"] = style
		m.add_connection(conn)
		res = {"ok": true, "id": str(conn["id"]), "why": "", "kind": str(rk["service"]), "duct": extra})
	return res


static func remove_run(main: Node, conn_id: String) -> bool:
	var m := model_of(main)
	if m == null or m.get_connection(conn_id).is_empty():
		return false
	edit(main, func() -> void: m.remove_connection(conn_id))
	return true


# --- states --------------------------------------------------------------------------------

## Flips a switch: its breaker item opens or closes and the lights it wires turn
## off or on. -> the new closed state, or null when the fixture has no item.
static func toggle_switch(main: Node, house_id: String, fid: String) -> Variant:
	var m := model_of(main)
	if m == null:
		return null
	var idx := index(m, house_id)
	var iid := str((idx["fixtures"] as Dictionary).get(fid, ""))
	var it := m.get_item(iid)
	if it.is_empty():
		return null
	var closed := not bool((it.get("specs", {}) as Dictionary).get("closed", true))
	edit(main, func() -> void:
		var sp: Dictionary = (it["specs"] as Dictionary).duplicate(true)
		sp["closed"] = closed
		if closed:
			sp["tripped"] = false
		m.update_item(iid, {"specs": sp})
		for c_v: Variant in m.connections:
			var c: Dictionary = c_v
			if str(c.get("source_item_id", "")) != iid:
				continue
			var tgt := m.get_item(str(c.get("target_item_id", "")))
			if str((tgt.get("specs", {}) as Dictionary).get("house_kind", "")) == "light":
				var ts: Dictionary = (tgt["specs"] as Dictionary).duplicate(true)
				ts["requested_state"] = "on" if closed else "off"
				m.update_item(str(tgt["id"]), {"specs": ts}))
	return closed


## Plugs a test load into an outlet (0 unplugs it). The outlet is a pass-through
## socket, so the load is an appliance plugged into it (`house_test_load`).
static func set_test_load(main: Node, house_id: String, fid: String, watts: float) -> bool:
	var m := model_of(main)
	if m == null:
		return false
	var idx := index(m, house_id)
	var iid := str((idx["fixtures"] as Dictionary).get(fid, ""))
	var it := m.get_item(iid)
	if it.is_empty():
		return false
	edit(main, func() -> void:
		var have := ""
		for c_v: Variant in m.connections:
			var c: Dictionary = c_v
			if str(c.get("source_item_id", "")) == iid:
				var t := m.get_item(str(c.get("target_item_id", "")))
				if bool((t.get("specs", {}) as Dictionary).get(KEY_TEST, false)):
					have = str(t["id"])
		if watts <= 0.0:
			if have != "":
				_remove_item(m, have)
			return
		if have != "":
			var tsp: Dictionary = (m.get_item(have)["specs"] as Dictionary).duplicate(true)
			tsp["avg_watts"] = watts
			tsp["max_watts"] = watts
			m.update_item(have, {"specs": tsp})
			return
		var specs := {"name": "Test load · %s" % fid, "bound_prop_id": house_id, KEY_TEST: true,
			"avg_watts": watts, "max_watts": watts, "current_state": "on", "requested_state": "on"}
		var ld := {"type": "appliance", "scope_id": str(it.get("scope_id", "root")), "x": float(it.get("x", 0.0)),
			"y": float(it.get("y", 0.0)) + 130.0, "width": 110.0, "height": 80.0, "specs": specs}
		if str(it.get("parent_compound_id", "")) != "":
			ld["parent_compound_id"] = str(it["parent_compound_id"])
		m.add_item(ld)
		m.add_connection({"polarity": "load", "scope_id": str(it.get("scope_id", "root")), "source_item_id": iid,
			"source_handle_id": "output", "target_item_id": str(ld["id"]), "target_handle_id": "input"}))
	return true


## Drops every graph item and wire a house made (the house was deleted).
static func remove_all(main: Node, house_id: String) -> void:
	var m := model_of(main)
	if m == null:
		return
	edit(main, func() -> void:
		for c: Dictionary in connections_of(m, house_id):
			m.remove_connection(str(c["id"]))
		var ids: Array = []
		for it_v: Variant in m.items:
			var it: Dictionary = it_v
			var sp: Dictionary = it.get("specs", {}) as Dictionary
			if str(sp.get("bound_prop_id", "")) == house_id and (sp.has(KEY_FIXTURE) or sp.has(KEY_CIRCUIT) or sp.has(KEY_TEST)):
				ids.append(str(it["id"]))
		for iid: String in ids:
			_remove_item(m, iid)
		var g := group_of(m, house_id)
		if not g.is_empty():
			m.remove_item(str(g["id"]))
			m.remove_scope(scope_of(house_id)))
