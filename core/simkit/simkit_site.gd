extends RefCounted

## Whole-system design harness: put a design ON a loaded world (graph, people's
## spaces, labour rule, the date), shared by the dry-run runner and the world
## builder.

const Builder := preload("res://core/simkit/simkit_builder.gd")


static func load_design(name_or_path: String) -> Dictionary:
	var path := name_or_path
	if not path.begins_with("res://") and not path.begins_with("user://"):
		path = "res://core/simkit/designs/%s.json" % name_or_path
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


## The site's weather archive for the year of `abs_h`, loaded (awaits frames).
static func ensure_weather(main: Node, abs_h: float) -> bool:
	var ws: Node = main.get_tree().root.get_node_or_null("WeatherService")
	if ws == null:
		return false
	var d: Dictionary = main.get("clock").call("abs_hours_to_date", abs_h)
	var want := int(ws.call("effective_year", int(d.get("year", 2024))))
	var lat := float(main.get("latitude"))
	var lon := float(main.get("longitude"))
	if int(ws.get("_data_year")) == want and bool(ws.call("covers", lat, lon)):
		return true
	ws.call("request_weather", lat, lon, int(d.get("year", 2024)))
	for i in 600:
		await main.get_tree().process_frame
		if int(ws.get("_data_year")) == want and bool(ws.call("covers", lat, lon)):
			return true
	return false


static func set_date(main: Node, start: Dictionary) -> float:
	main.set("year", int(start.get("year", 2024)))
	main.set("month", int(start.get("month", 1)))
	main.set("day", int(start.get("day", 1)))
	main.set("day_time", float(start.get("hour", 6.0)))
	return float(main.call("get_absolute_hours"))


## Remove everything a player or an earlier build put on the graph (the PBI
## sources stay).
static func clear_graph(model: GraphModel) -> void:
	var ids: Array = []
	for it: Dictionary in model.items:
		if str(it.get("type", "")) != "pbi" and str(it.get("scope_id", "root")) == "root":
			ids.append(str(it.get("id", "")))
	for iid in ids:
		model.remove_item(str(iid))


## The people's spaces as ground areas round the site centre:
## design.spaces = [{type, at: [dx, dz], size: [w, d], capacity, label, tank}].
## `tank` (a design node id) bills what is used there to that store.
## `centre` (finite) puts them round that point instead of the marker (a
## blueprint added elsewhere on the site).
static func tag_spaces(main: Node, bridge: Object, design: Dictionary, ids: Dictionary,
		centre: Vector2 = Vector2.INF) -> int:
	var reg: Object = bridge.call("registry_for", main)
	if reg == null:
		return 0
	var c: Vector2 = centre if centre.is_finite() else SiteCentre.xz(main)
	# A blueprint turned about its origin (`_turn_deg`, F-041 P16) turns its
	# spaces with it.
	var turn := float(design.get("_turn_deg", 0.0))
	var n := 0
	for s: Dictionary in (design.get("spaces", []) as Array):
		var at: Array = s.get("at", [0, 0])
		var size: Array = s.get("size", [4, 4])
		var hw := float(size[0]) * 0.5
		var hd := float(size[1]) * 0.5
		var poly := []
		for corner in [Vector2(-hw, -hd), Vector2(hw, -hd), Vector2(hw, hd), Vector2(-hw, hd)]:
			var o: Vector2 = Vector2(float(at[0]), float(at[1])) + corner
			if turn != 0.0:
				o = BlueprintLayout.rotate(o, turn)
			poly.append([c.x + o.x, c.y + o.y])
		var sid := str(reg.call("set_space_type", {"kind": "area", "poly": poly},
			str(s.get("type", "")), int(s.get("capacity", 0)), str(s.get("label", ""))))
		if sid.is_empty():
			continue
		n += 1
		var tank_ids: Array = ids.get(str(s.get("tank", "")), [])
		if not tank_ids.is_empty():
			reg.call("set_space_fields", sid, {"graph_item_id": str(tank_ids[0])})
	return n


## Put the design on the world. Returns the builder's result + {start_abs}.
static func apply(main: Node, sgv: Node, design: Dictionary) -> Dictionary:
	var model: GraphModel = sgv.get("model")
	# A blueprint added to a running world keeps the world's date.
	var start_abs := 0.0
	if bool(design.get("_keep_date", false)):
		start_abs = float(main.call("get_absolute_hours"))
	else:
		start_abs = set_date(main, design.get("start", {}) as Dictionary)
	# A design built onto a world that already has its site (PBIs and the SoI's
	# rain catchment: the first arrival) must not clear what the site is made of.
	if not bool(design.get("_keep_environment", false)):
		var gone: Array = []
		for it: Dictionary in model.items:
			if str(it.get("type", "")) == "habitat" or str((it.get("specs", {}) as Dictionary).get("role", "")) == "habitat":
				gone.append(str(it.get("id", "")))
		clear_graph(model)
		# The new camps may reuse the old ids ("hab"): the bridge must not hand
		# them the old camps' boards and projects.
		var bridge: Object = sgv.call("npc_population_bridge") if sgv.has_method("npc_population_bridge") else null
		if bridge != null and bridge.has_method("forget_camp"):
			var flow: Object = sgv.call("resource_flow_engine") if sgv.has_method("resource_flow_engine") else null
			for iid in gone:
				bridge.call("forget_camp", str(iid), flow)
	# People live where the site marker is (or the blueprint's origin).
	var c: Vector2 = SiteCentre.xz(main)
	if design.get("_origin") is Vector2:
		c = design["_origin"]
	design["_start_abs"] = start_abs
	# Field crops take a climate factor from the site's latitude (FieldCrop).
	design["_lat"] = float(main.get("latitude")) if main.get("latitude") != null else NAN
	for n: Dictionary in (design.get("nodes", []) as Array):
		if str(n.get("preset", "")).begins_with("Population"):
			var st: Dictionary = n.get("set", {})
			st["home_x"] = c.x
			st["home_z"] = c.y
			if not st.has("pop_routine"):
				st["pop_routine"] = NpcRoutine.default_day().to_array()
			n["set"] = st
	var res := Builder.build(model, design, sgv)
	res["start_abs"] = start_abs
	# Finite labour: machines wait for the crew (ChoreLedger is the meter).
	var loader: Node = main.find_child("TerrainLoader", true, false)
	# A blueprint added to a world keeps the world's labour rule (`_keep_ledger`).
	if loader != null and loader.has_method("get_chore_ledger") and not bool(design.get("_keep_ledger", false)):
		var ledger: Object = loader.call("get_chore_ledger")
		if ledger != null:
			ledger.set("infinite_labor", bool(design.get("infinite_labor", false)))
			# No abstract pool of hours either: the crew is the gate.
			if not bool(design.get("infinite_labor", false)):
				ledger.set("chore_hours_available", 0.0)
	if sgv.has_method("_sync_chore_ledger_to_flow"):
		sgv.call("_sync_chore_ledger_to_flow")
	# A scene with no TerrainLoader (the headless kernel) has no ledger, and a
	# flow engine with none lets every recipe step that needs hands run by
	# itself. Give it one, set the same way.
	var flow: Object = sgv.call("resource_flow_engine") if sgv.has_method("resource_flow_engine") else null
	if flow != null and flow.get("chore_ledger") == null:
		var own := ChoreLedger.create_default()
		own.infinite_labor = bool(design.get("infinite_labor", false))
		if not own.infinite_labor:
			own.chore_hours_available = 0.0
		flow.set("chore_ledger", own)
	if sgv.has_method("_sync_solar_ui_from_graph"):
		sgv.call("_sync_solar_ui_from_graph")
	# The load proxies (what an automation switches) are made a frame after a
	# structural change, and a NEW proxy with automations starts OFF. A rule
	# that fires on the run's first step would be undone by that; make them now.
	var host: Node = sgv.get_node_or_null("GraphSimLoadHost")
	if host != null and host.has_method("refresh"):
		host.call("refresh")
	return res
