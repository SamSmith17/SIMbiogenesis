class_name SiteBlueprintApplier
extends RefCounted

## Puts a "design + world block" INTO a loaded world: the graph, its 3D twins
## as kits, PV racks, props, the people's spaces, the standing chores, and (for
## an opening) a camp's vehicles, gate, cargo container and arrive -> deploy
## schedule. The first arrival (F-041 P3), tools/fixes/closed_loop_world.gd and
## a blueprint added from the Library (`add_blueprint`, P15) all go through it.
##
## Positions in the world block are metres east / south of the site marker.
## Every prop it places carries `tag` (a record key = true) and `extra`'s keys,
## so a rebuild can find and remove them.

const Site := preload("res://core/simkit/simkit_site.gd")

var main: Node
var sgv: Node
var loader: Node
var model: GraphModel
var centre := Vector2.ZERO
## The whole blueprint turned about `centre` (degrees, like a prop's yaw):
## every offset `at()` hands out and every yaw placed turn with it.
var turn_deg := 0.0
var tag := "sysdesign"
## Extra record keys stamped on every prop placed (the first arrival marks its
## props `first_arrival: true`).
var extra: Dictionary = {}
var ids := {}
var notes: Array = []
## [{pid, x, z, yaw, stow, [truck]}]: what the crew builds; each starts as a kit.
var kits: Array = []
## Milliseconds per placing step (add_blueprint reports them in its timings).
var prof: Dictionary = {}


func _prof(key: String, t0: int) -> void:
	prof[key] = int(prof.get(key, 0)) + (Time.get_ticks_msec() - t0)


func setup(p_main: Node, p_tag: String = "sysdesign", p_extra: Dictionary = {}) -> bool:
	main = p_main
	tag = p_tag
	extra = p_extra.duplicate(true)
	sgv = ServiceLocator.graph()
	loader = main.find_child("TerrainLoader", true, false) if main != null else null
	if sgv == null or loader == null:
		return false
	model = sgv.get("model")
	centre = SiteCentre.xz(main)
	return model != null


func frames(n: int) -> void:
	for i in n:
		await main.get_tree().process_frame


func at(a: Variant) -> Vector2:
	var arr: Array = a
	var o := Vector2(float(arr[0]), float(arr[1]))
	if turn_deg != 0.0:
		o = BlueprintLayout.rotate(o, turn_deg)
	return centre + o


## The record keys a placed prop of this blueprint carries.
func stamp(more: Dictionary = {}) -> Dictionary:
	var out := {tag: true}
	out.merge(extra, true)
	out.merge(more, true)
	return out


## Remove what an earlier run of this tag placed (and the gate, and every
## tagged space): a clean slate for a rebuild.
func remove_earlier_build() -> int:
	var gone := 0
	for r in (loader.call("placed_prop_records") as Array).duplicate():
		var rec: Dictionary = r
		if bool(rec.get(tag, false)) or str(rec.get("model_id", "")) == SiteGateBuilder.MODEL_ID:
			if bool(loader.call("delete_prop_by_id", str(rec.get("id", "")))):
				gone += 1
	var reg: Object = loader.get("npc_spaces")
	if reg != null:
		for s in (reg.get("spaces") as Array).duplicate():
			reg.call("remove_space", str((s as Dictionary).get("id", "")))
	return gone


## The site gate (world.gate: {at, yaw}).
func place_gate(world: Dictionary) -> void:
	var gate: Dictionary = world.get("gate", {})
	var g := at(gate.get("at", [0, 110]))
	loader.call("set_site_gate_here", g.x, g.y, float(gate.get("yaw", 0.0)))


## The vehicles (world.vehicles: [{preset | spec, at, yaw}]); `spec` is a
## ready vehicle spec (a cargo truck), `preset` a VehiclePresets id. Returns
## their prop ids in order ("" for one that was not placed).
func place_vehicles(world: Dictionary) -> Array:
	var out: Array = []
	for v: Dictionary in (world.get("vehicles", []) as Array):
		var p := at(v.get("at", [0, 0]))
		var spec: Dictionary = (v["spec"] as Dictionary).duplicate(true) if v.get("spec") is Dictionary \
			else VehicleSpec.to_json_safe(VehiclePresets.builtin(str(v.get("preset", "van"))))
		var vid := PlacedPropService.place_prepped_at(main, VehicleBuilder.MODEL_ID, {"record_extra":
			stamp({"vehicle_spec": spec, "collision_enabled": true})}, p.x, p.y, float(v.get("yaw", 0.0)))
		if vid.is_empty():
			notes.append("vehicle %s was not placed" % str(v.get("preset", v.get("name", ""))))
		out.append(vid)
		await frames(3)
	return out


## The cargo container (world.container: {at, yaw}); "" when there is none.
func place_container(world: Dictionary) -> String:
	var container_id := ""
	if world.has("container"):
		var c: Dictionary = world["container"]
		var cp := at(c.get("at", [0, 0]))
		var cr := PlacedPropService.place_model_at_xz(main, "cargo_container", cp.x, cp.y,
			stamp({"yaw": float(c.get("yaw", 0.0))}))
		container_id = str(cr.get("prop_id", ""))
	await frames(5)
	return container_id


## Everything the crew builds starts as a kit: packed where it will stand, or
## stowed in a host (the container, a truck) with its home remembered. A kit
## with a `truck` index stows in hosts[truck]; else in `container_id`.
## Returns how many were stowed.
func pack_and_stow_kits(container_id: String, hosts: Array = []) -> int:
	var stowed := 0
	for k: Dictionary in kits:
		var pid := str(k["pid"])
		# A linkage frame folds first (its stow sweep is the packing): wait for
		# the record to say so (a coroutine reached through call() is not awaited).
		# Everything else is packed with no rebuild: ONE rebuild of the map's
		# props after the loop (each rebuild redraws every placed prop).
		var is_linkage := str(PlacedPropService.get_prop_record(main, pid).get("model_id", "")) == LinkageStructureBuilder.MODEL_ID
		loader.call("set_prop_packed", pid, true, is_linkage)
		if is_linkage:
			for i in 600:
				if bool(PlacedPropService.get_prop_record(main, pid).get("packed", false)):
					break
				await main.get_tree().process_frame
		PlacedPropService.update_prop_record(main, pid, {"deploy_home": {
			"x": float(k["x"]), "z": float(k["z"]), "yaw": float(k["yaw"]), "y_offset": 0.0}}, false)
		if bool(k.get("stow", false)):
			var host := container_id
			if k.has("truck") and int(k["truck"]) >= 0 and int(k["truck"]) < hosts.size():
				host = str(hosts[int(k["truck"])])
			if not host.is_empty():
				if bool(loader.call("stow_prop_in", pid, host)):
					stowed += 1
				else:
					notes.append("%s did not fit its truck: it waits at its place" % pid)
	if not kits.is_empty():
		loader.call("_save_props_and_share")
		loader.call("_rebuild_placed_props")
	await frames(10)
	return stowed


## Tag the people's area spaces from the design's `spaces` list (bridge needed),
## round this applier's centre.
func tag_spaces(bridge: Object, design: Dictionary, skip_types: Array = []) -> int:
	var d := {"spaces": [], "_turn_deg": turn_deg}
	for s: Dictionary in (design.get("spaces", []) as Array):
		if not (str(s.get("type", "")) in skip_types):
			(d["spaces"] as Array).append(s)
	var n := Site.tag_spaces(main, bridge, d, ids, centre) if bridge != null else 0
	loader.call("save_npc_spaces")
	return n


## ARRIVE at `arrive_h`, DEPLOY `gap_h` after the last vehicle parks. Returns
## {arrive_h, last_park, deploy_h}. The vehicles must be placed.
func schedule_arrive_deploy(vehicle_ids: Array, arrive_h: float, gap_h: float = 0.25,
		spacing_h: float = 0.0) -> Dictionary:
	var sd: Object = sgv.call("site_deploy")
	sd.call("add_event", SiteDeploySchedule.ACTION_ARRIVE, arrive_h)
	# A convoy: the vehicles set off `spacing_h` apart (0 = the default gap).
	if spacing_h > 0.0 and sd.has_method("set_drive_spacing"):
		sd.call("set_drive_spacing", SiteDeploySchedule.ACTION_ARRIVE, spacing_h)
	# The director writes each vehicle's arrival on its own tick: wait for them
	# all (a handful of frames; at most ~1.5 s) before reading the park hours.
	for i in 90:
		await main.get_tree().process_frame
		var all_set := true
		for vid in vehicle_ids:
			if str(vid).is_empty():
				continue
			if not (PlacedPropService.get_prop_record(main, str(vid)).get("arrival") is Dictionary):
				all_set = false
				break
		if all_set and i >= 4:
			break
	var last_park := arrive_h
	for vid in vehicle_ids:
		var rec := PlacedPropService.get_prop_record(main, str(vid))
		if rec.get("arrival") is Dictionary:
			# The crew is here (a street vehicle at its drop-off, still loaded):
			# the DEPLOY's carry rows take the crates from where it stands.
			last_park = maxf(last_park, float(VehicleDrive.here_h(rec["arrival"])))
	var deploy_h := last_park + gap_h
	sd.call("add_event", SiteDeploySchedule.ACTION_DEPLOY, deploy_h)
	return {"arrive_h": arrive_h, "last_park": last_park, "deploy_h": deploy_h}


## Labour is the crew's (the ledger is only the meter), saved with the world.
func set_crew_labour() -> void:
	var ledger: Object = loader.call("get_chore_ledger")
	if ledger == null:
		return
	ledger.set("infinite_labor", false)
	ledger.set("chore_hours_available", 0.0)
	loader.call("save_chore_ledger")


# --- twins, PV, props, chores (F-041 P15: moved from tools/fixes/closed_loop_world.gd) ---

## The placed prop bound to graph item `iid` ("" when none).
func prop_of_item(iid: String) -> String:
	for r in (loader.call("placed_prop_records") as Array):
		if str((r as Dictionary).get("graph_item_id", "")) == iid:
			return str((r as Dictionary).get("id", ""))
	return ""


## One twin per expanded node id, laid out on a grid from `at` (or at the
## entry's `positions`, one [east, south] per id). Options:
##   bed         a grow_bed_spec patch (layout, area, crops) for the bed twin
##   with_dome   a DomeLabPresets id: a dome stands over each twin (the beds
##               inside it), placed as its own kit
##   walk_in     people walk into it (the nav grid leaves it open)
##   face_centre turn it so its local +Z (a keyhole's slot) faces the camp
## `only` limits it to those graph ids (an in-place update of a built world).
func place_twins(tw: Dictionary, only: Array = []) -> void:
	var list: Array = ids.get(str(tw.get("node", "")), [])
	for i in list.size():
		var iid := str(list[i])
		if not only.is_empty() and not only.has(iid):
			continue
		var it := model.get_item(iid)
		if it.is_empty():
			continue
		var p := at(twin_offset(tw, i))
		var yaw := float(tw.get("yaw", 0.0)) + turn_deg
		if bool(tw.get("face_centre", false)):
			var to := centre - p
			yaw = rad_to_deg(atan2(to.x, to.y))
		var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		if tw.has("model"):
			specs["model_id"] = str(tw["model"])
		var preset := {"type": str(it.get("type", "processor")), "label": str(specs.get("name", iid)),
			"icon": "", "width": float(it.get("width", 150.0)), "height": float(it.get("height", 140.0)),
			"specs": specs}
		var tp := Time.get_ticks_msec()
		sgv.call("_on_lib_place_model_requested", preset, iid, Vector3(p.x, 0.0, p.y))
		_prof("twin_place", tp)
		tp = Time.get_ticks_msec()
		await frames(3)
		_prof("frames", tp)
		tp = Time.get_ticks_msec()
		var pid := prop_of_item(iid)
		_prof("find_prop", tp)
		if pid.is_empty():
			notes.append("no twin for %s" % iid)
			continue
		var patch := stamp({"yaw": yaw})
		if tw.has("dome") and not tw.has("with_dome"):
			patch["domelab_spec"] = (DomeLabPresets.builtin(str(tw["dome"])).get("spec", {}) as Dictionary).duplicate(true)
		if tw.has("bed"):
			patch["grow_bed_spec"] = bed_spec_patch(PlacedPropService.get_prop_record(main, pid), tw["bed"])
		if bool(tw.get("walk_in", false)):
			patch["walk_in"] = true
		tp = Time.get_ticks_msec()
		PlacedPropService.update_prop_record(main, pid, patch, true)
		_prof("twin_update", tp)
		if bool(tw.get("untag", false)):
			untag(pid)
		kits.append({"pid": pid, "x": p.x, "z": p.y, "yaw": yaw, "stow": bool(tw.get("stow", false)),
			"cat": SiteBlueprint.twin_category(tw, str(it.get("type", "")), specs)})
		if tw.has("with_dome"):
			tp = Time.get_ticks_msec()
			await place_dome_over(pid, iid, str(tw["with_dome"]), p, yaw)
			_prof("dome", tp)
	await frames(3)


## Where twin `i` of an entry stands, metres east / south of the marker.
static func twin_offset(tw: Dictionary, i: int) -> Array:
	var positions: Array = tw.get("positions", [])
	if i < positions.size():
		return positions[i]
	var step: Array = tw.get("step", [6, 6])
	var cols := maxi(int(tw.get("cols", 1)), 1)
	var origin: Array = tw.get("at", [0, 0])
	return [float(origin[0]) + float(i % cols) * float(step[0]),
		float(origin[1]) + floorf(float(i) / float(cols)) * float(step[1])]


## The record's grow_bed_spec with the design's patch over it (its planting
## hour and seed kept).
static func bed_spec_patch(rec: Dictionary, bed: Variant) -> Dictionary:
	var out: Dictionary = (rec.get("grow_bed_spec", {}) as Dictionary).duplicate(true) \
			if rec.get("grow_bed_spec") is Dictionary else {}
	if bed is Dictionary:
		for k in (bed as Dictionary).keys():
			out[k] = (bed as Dictionary)[k]
	return out


## A greenhouse dome over a bed twin: its own kit, not bound to the graph
## (the beds are the node), the dome's sleeping space untagged (people work
## in it, they do not sleep in it), walk-in for the nav grid.
func place_dome_over(bed_pid: String, iid: String, dome: String, p: Vector2, yaw: float) -> void:
	var spec: Dictionary = (DomeLabPresets.builtin(dome).get("spec", {}) as Dictionary).duplicate(true)
	var r := PlacedPropService.place_model_at_xz(main, DomeLabBuilder.MODEL_ID, p.x, p.y,
		stamp({"yaw": yaw, "walk_in": true, "domelab_spec": spec, "greenhouse_for": iid,
			"greenhouse_beds": bed_pid}))
	await frames(3)
	if not bool(r.get("ok", false)):
		notes.append("no dome over %s" % iid)
		return
	var dpid := str(r["prop_id"])
	# The spec is on the record before the dome is built (place_model_at_xz
	# writes `extra` first): no second build.
	untag(dpid)
	kits.append({"pid": dpid, "x": p.x, "z": p.y, "yaw": yaw, "stow": false, "cat": SiteBlueprint.CAT_FOOD})


## A ground rack bound to the design's array (its yaw is the array's azimuth).
func place_pv(pv: Dictionary) -> void:
	var arr: Array = ids.get(str(pv.get("solar", "")), [])
	if arr.is_empty() or str(arr[0]).is_empty():
		notes.append("no array for %s" % str(pv.get("solar", "")))
		return
	var p := at(pv.get("at", [0, 0]))
	var r := PlacedPropService.place_model_at_xz(main, PvArrayBuilder.MODEL_ID, p.x, p.y, stamp({
		"yaw": float(pv.get("yaw", 0.0)) + turn_deg, "graph_item_id": str(arr[0]),
		"pv_array_spec": {"count": int(pv.get("count", 18)), "cols": int(pv.get("cols", 9)),
			"rows": int(pv.get("rows", 2)), "tilt_deg": float(pv.get("tilt_deg", 30.0))}}))
	await frames(6)
	if bool(r.get("ok", false)):
		kits.append({"pid": str(r["prop_id"]), "x": p.x, "z": p.y, "yaw": float(pv.get("yaw", 0.0)) + turn_deg,
			"stow": false, "cat": SiteBlueprint.CAT_POWER})


## A plain prop; `bind` ties a model-less node to it, `space` tags it.
func place_prop(pr: Dictionary) -> void:
	var p := at(pr.get("at", [0, 0]))
	var r := PlacedPropService.place_model_at_xz(main, str(pr.get("model", "")), p.x, p.y,
		stamp({"yaw": float(pr.get("yaw", 0.0)) + turn_deg}))
	await frames(3)
	if not bool(r.get("ok", false)):
		notes.append("prop %s was not placed" % str(pr.get("model", "")))
		return
	var pid := str(r["prop_id"])
	var bound: Array = ids.get(str(pr.get("bind", "")), [])
	if not bound.is_empty():
		var iid := str(bound[0])
		var it := model.get_item(iid)
		var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		sp["bound_prop_id"] = pid
		var c := SiteCentre.xz(main)
		model.update_item(iid, {"specs": sp, "site_x_m": p.x - c.x, "site_z_m": p.y - c.y})
		PlacedPropService.update_prop_record(main, pid, {"graph_item_id": iid}, false)
	if pr.has("space"):
		var reg: Object = loader.get("npc_spaces")
		if reg != null:
			reg.call("set_space_type", {"kind": "prop", "prop_id": pid}, str(pr["space"]),
				int(pr.get("capacity", 0)), str(pr.get("label", "")))
	kits.append({"pid": pid, "x": p.x, "z": p.y, "yaw": float(pr.get("yaw", 0.0)) + turn_deg, "stow": bool(pr.get("stow", false)),
		"cat": SiteBlueprint.prop_category(pr)})


## Remove the NPC space a placed prop was tagged with when placed.
func untag(pid: String) -> void:
	var reg: Object = loader.get("npc_spaces")
	if reg == null:
		return
	var s: Dictionary = reg.call("space_for_target", {"kind": "prop", "prop_id": pid})
	if not s.is_empty():
		reg.call("remove_space", str(s.get("id", "")))


## The design's standing chores as [label, hours, opts] rows: a chore with
## `each` becomes one per expanded node id ("{n}" in its label is the
## module's number), its target that module's twin.
func standing_chores(world: Dictionary) -> Array:
	var out: Array = []
	for ch: Dictionary in (world.get("chores", []) as Array):
		var opts := {"repeat": str(ch.get("repeat", "daily")),
			"window": {"start_h": float(ch.get("start_h", 9.0)), "end_h": float(ch.get("end_h", 17.0))},
			"min_workers": int(ch.get("min_workers", 1)), "max_workers": int(ch.get("max_workers", 1)),
			"priority": 60}
		if ch.has("exposure"):
			opts["exposure"] = str(ch["exposure"])
		var label := str(ch.get("label", "Chore"))
		if bool(ch.get("each", false)) and not ch.has("at"):
			var list: Array = ids.get(str(ch.get("node", "")), [])
			for k in list.size():
				var o: Dictionary = opts.duplicate(true)
				var pid := prop_of_item(str(list[k]))
				if not pid.is_empty():
					o["target"] = {"kind": "prop", "id": pid}
				out.append([label.replace("{n}", str(k + 1)), float(ch.get("hours", 0.5)), o])
			continue
		var target := chore_target(ch)
		if not target.is_empty():
			opts["target"] = target
		out.append([label.replace("{n}", "1"), float(ch.get("hours", 0.5)), opts])
	return out


## Every label the design's chores can take (to find them on a board again).
static func chore_label_pattern(label: String) -> RegEx:
	var re := RegEx.new()
	var esc := label
	for c in ["\\", ".", "(", ")", "[", "]", "+", "*", "?", "^", "$", "|"]:
		esc = esc.replace(c, "\\" + c)
	re.compile("^" + esc.replace("{n}", "\\d+") + "$")
	return re


func chore_target(ch: Dictionary) -> Dictionary:
	if ch.has("at"):
		var p := at(ch["at"])
		return {"kind": "pos", "x": p.x, "z": p.y}
	var list: Array = ids.get(str(ch.get("node", "")), [])
	if list.is_empty():
		return {}
	var pid := prop_of_item(str(list[0]))
	if pid.is_empty():
		return {}
	return {"kind": "prop", "id": pid}


# --- a blueprint added to a running world (F-041 P15) ---

## Add preset `preset_id` (SiteBlueprint.PRESETS) at world xz `origin`.
## `mode` crew = every kit packed where it stands and queued for the crew in
## build order (power first); instant = everything stands at once. Call
## `setup` first. Returns {ok, error, record, kits, queued, notes}.
## Where the world is in the way, as Callable(world_xz: Vector2, reach: float)
## -> bool: a building, a road, water (the vegetation exclusion index) or a
## placed prop's footprint under the spot or round its edge. Built once and
## reused (it indexes every building of the map).
func world_blocked_fn() -> Callable:
	var excl := Callable()
	if loader.has_method("veg_point_excluded_callable"):
		excl = loader.call("veg_point_excluded_callable")
	var polys: Array = loader.call("nav_solid_footprints") if loader.has_method("nav_solid_footprints") else []
	var boxes: Array = []
	for poly in polys:
		var pa: PackedVector2Array = poly
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for v in pa:
			lo = Vector2(minf(lo.x, v.x), minf(lo.y, v.y))
			hi = Vector2(maxf(hi.x, v.x), maxf(hi.y, v.y))
		boxes.append([Rect2(lo, hi - lo), pa])
	return func(p: Vector2, reach: float) -> bool:
		var pts: Array = [p]
		if reach > 0.0:
			for k in 8:
				var a := TAU * float(k) / 8.0
				pts.append(p + Vector2(cos(a), sin(a)) * reach * 0.85)
		for q in pts:
			var qv: Vector2 = q
			if excl.is_valid() and bool(excl.call(qv)):
				return true
			for b in boxes:
				if (b[0] as Rect2).grow(0.5).has_point(qv) and Geometry2D.is_point_in_polygon(qv, b[1]):
					return true
		return false


## The same in a blueprint's own frame (offsets from `origin`, before `turn`).
static func offset_blocked_fn(world_fn: Callable, origin: Vector2, turn: float) -> Callable:
	return func(o: Vector2, reach: float) -> bool:
		return bool(world_fn.call(origin + BlueprintLayout.rotate(o, turn), reach))


## opts: layout (a BlueprintLayout record), turn_deg, blocked_world (a
## world_blocked_fn() already built, e.g. by the ghost).
func add_blueprint(preset_id: String, origin: Vector2, mode: String = SiteBlueprint.MODE_CREW,
		opts: Dictionary = {}) -> Dictionary:
	var out := {"ok": false, "error": "", "record": {}, "kits": 0, "queued": 0, "notes": notes}
	var design := SiteBlueprint.load_preset_design(preset_id)
	if design.is_empty():
		out["error"] = "no such blueprint"
		return out
	var file := SiteBlueprint.path_for(float(main.get("latitude")), float(main.get("longitude")))
	if loader.has_method("site_blueprints_path"):
		file = str(loader.call("site_blueprints_path"))
	var records := SiteBlueprint.load_records(file)
	var prefix := SiteBlueprint.prefix_for(records)
	var bid := prefix.trim_suffix("_")
	tag = "blueprint_part"
	extra = {"site_blueprint": bid}
	centre = origin
	turn_deg = float(opts.get("turn_deg", 0.0))
	var layout := BlueprintLayout.resolve(opts.get("layout", {}))
	var add_opts := {"turn_deg": turn_deg}
	if str(layout["kind"]) != BlueprintLayout.KIND_DESIGN:
		var wfn: Callable = opts.get("blocked_world", Callable())
		if not wfn.is_valid():
			wfn = world_blocked_fn()
		add_opts["layout"] = layout
		add_opts["blocked"] = offset_blocked_fn(wfn, origin, turn_deg)
	var d := SiteBlueprint.design_for_add(design, prefix, origin, add_opts)
	# Its people live here from now (not from the site's own ARRIVE).
	for n: Dictionary in (d.get("nodes", []) as Array):
		if str(n.get("preset", "")).begins_with("Population"):
			var st: Dictionary = n.get("set", {})
			st["here_since_h"] = float(main.call("get_absolute_hours"))
			n["set"] = st
	var world: Dictionary = d.get("world", {})
	# The new nodes stand beside the world's on the graph canvas.
	var right := 0.0
	var top := INF
	for it: Dictionary in model.items:
		if str(it.get("scope_id", "root")) == "root" and str(it.get("type", "")) != "pbi":
			right = maxf(right, float(it.get("x", 0.0)) + float(it.get("width", 150.0)))
			top = minf(top, float(it.get("y", 0.0)))
	var before := {}
	for it: Dictionary in model.items:
		before[str(it.get("id", ""))] = true
	var tm := {}
	var t := Time.get_ticks_msec()
	# Every graph write of the add in one batch: the view runs its change
	# cascade (redraw, telemetry, the solar sync) once at the end, not once
	# per node, wire and binding (seconds each on a big site).
	var was_bulk: bool = sgv.get("_sim_bulk_update")
	var was_hist: bool = sgv.get("_history_suppress")
	sgv.set("_sim_bulk_update", true)
	sgv.set("_history_suppress", true)
	var built := Site.apply(main, sgv, d)
	if not bool(built.get("ok", false)):
		sgv.set("_sim_bulk_update", was_bulk)
		sgv.set("_history_suppress", was_hist)
		out["error"] = "the graph did not build: %s" % str(built.get("errors", []))
		return out
	ids = built["ids"]
	tm["graph_ms"] = Time.get_ticks_msec() - t
	t = Time.get_ticks_msec()
	_shift_new_items(before, right, top)
	await frames(3)
	for tw: Dictionary in (world.get("twins", []) as Array):
		await place_twins(tw)
	for pv: Dictionary in (world.get("pv", []) as Array):
		await place_pv(pv)
	for pr: Dictionary in (world.get("props", []) as Array):
		await place_prop(pr)
	sgv.set("_sim_bulk_update", was_bulk)
	sgv.set("_history_suppress", was_hist)
	if sgv.has_method("_on_model_changed"):
		sgv.call("_on_model_changed", "add_item")
	await frames(6)
	tm["place_ms"] = Time.get_ticks_msec() - t
	t = Time.get_ticks_msec()
	var bridge: Object = sgv.call("npc_population_bridge") if sgv.has_method("npc_population_bridge") else null
	tag_spaces(bridge, d)
	# Their standing chores, once the new camp's board exists.
	var hab_id := str((ids.get("hab", [""]) as Array)[0]) if ids.has("hab") else ""
	# The new camp works a board (a festival site runs a small camp in the light
	# tier, which has none) while its kits go up and its chores are written.
	var pin_owner := "site_blueprint_%s" % bid
	if bridge != null and not hab_id.is_empty() and bridge.has_method("pin_for_work"):
		bridge.call("pin_for_work", hab_id, pin_owner, true)
		# The camp is made on the bridge's next tick, which a held clock never
		# runs: tick it once now (no time passes).
		bridge.call("tick_at", model, sgv.get("_resource_flow"), main, float(main.call("get_absolute_hours")))
	if bridge != null and not hab_id.is_empty():
		var board: Object = null
		for i in 240:
			board = bridge.call("chore_board_for", hab_id)
			if board != null:
				break
			await main.get_tree().process_frame
			if i % 30 == 29:
				bridge.call("tick_at", model, sgv.get("_resource_flow"), main, float(main.call("get_absolute_hours")))
		if board != null:
			for row in standing_chores(world):
				var r: Array = row
				board.call("add_chore", str(r[0]), float(r[1]), r[2])
		else:
			notes.append("no chore board yet: the standing chores were not added")
	tm["spaces_chores_ms"] = Time.get_ticks_msec() - t
	t = Time.get_ticks_msec()
	var prop_ids: Array = []
	for k: Dictionary in kits:
		prop_ids.append(str(k["pid"]))
		PlacedPropService.update_prop_record(main, str(k["pid"]),
			{"build_category": str(k.get("cat", SiteBlueprint.CAT_OTHER))}, false)
	var queued := 0
	if mode == SiteBlueprint.MODE_CREW:
		queued = await queue_for_crew()
	# The director pins the crews it handed kits to; this pin was for the board.
	if bridge != null and bridge.has_method("pin_for_work"):
		bridge.call("pin_for_work", hab_id, pin_owner, false)
	tm["queue_ms"] = Time.get_ticks_msec() - t
	var item_ids: Array = []
	for k in ids:
		for iid in (ids[k] as Array):
			if not str(iid).is_empty() and not item_ids.has(str(iid)):
				item_ids.append(str(iid))
	var rec := SiteBlueprint.record(bid, preset_id, origin, mode, prefix, item_ids, prop_ids,
		float(main.call("get_absolute_hours")), turn_deg, layout)
	records.append(rec)
	SiteBlueprint.save_records(file, records)
	var insp: Variant = sgv.get("_inspector_panel")
	if insp != null and insp.has_method("sync_all_load_automations"):
		insp.call("sync_all_load_automations", model)
	if sgv.has_method("_flush_graph_autosave"):
		sgv.set("_autosave_pending", true)
		sgv.call("_flush_graph_autosave")
	out["ok"] = true
	out["record"] = rec
	out["kits"] = kits.size()
	out["queued"] = queued
	tm.merge(prof, true)
	out["timings"] = tm
	return out


## Every kit packed where it stands, then handed to the crew one by one in
## build order (the order they are queued is the site's build order).
## Returns how many the director took.
func queue_for_crew() -> int:
	await pack_and_stow_kits("", [])
	var sd: Object = sgv.call("site_deploy") if sgv.has_method("site_deploy") else null
	if sd == null:
		notes.append("no deploy director: the kits wait packed")
		return 0
	var n := 0
	var inv: Array = sd.call("inventory", SiteDeploySchedule.ACTION_DEPLOY)
	for k: Dictionary in SiteBlueprint.order(kits):
		var r: Dictionary = sd.call("queue_item", "prop", str(k["pid"]), SiteDeploySchedule.ACTION_DEPLOY,
			{"inventory": inv})
		if bool(r.get("ok", false)):
			n += 1
		else:
			notes.append("%s: %s" % [str(k["pid"]), str(r.get("error", ""))])
	return n


## Build it now: every kit of blueprint `bid` still packed or under
## construction finished at once, with no crew. Returns how many.
func finish_now(bid: String) -> int:
	var file := SiteBlueprint.path_for(float(main.get("latitude")), float(main.get("longitude")))
	if loader.has_method("site_blueprints_path"):
		file = str(loader.call("site_blueprints_path"))
	var records := SiteBlueprint.load_records(file)
	var sd: Object = sgv.call("site_deploy") if sgv.has_method("site_deploy") else null
	var n := 0
	for i in records.size():
		var r: Dictionary = records[i]
		if str(r["id"]) != bid:
			continue
		for pid in (r["prop_ids"] as Array):
			var rec := PlacedPropService.get_prop_record(main, str(pid))
			if rec.is_empty():
				continue
			var bs: Variant = rec.get("build_state")
			var busy := bs is Dictionary and not (bs as Dictionary).is_empty()
			if not bool(rec.get("packed", false)) and not busy:
				continue
			if sd != null and bool(sd.call("finish_prop_now", str(pid), SiteDeploySchedule.ACTION_DEPLOY)):
				n += 1
			else:
				loader.call("set_prop_packed", str(pid), false)
				n += 1
		r["mode"] = SiteBlueprint.MODE_INSTANT
		records[i] = r
	SiteBlueprint.save_records(file, records)
	return n


## The world's blueprint list.
func blueprint_records() -> Array:
	var file := SiteBlueprint.path_for(float(main.get("latitude")), float(main.get("longitude")))
	if loader.has_method("site_blueprints_path"):
		file = str(loader.call("site_blueprints_path"))
	return SiteBlueprint.load_records(file)


## Move the items this build added (not in `before`) to the right of the
## world's graph, keeping their own layout.
func _shift_new_items(before: Dictionary, right: float, top: float) -> void:
	var lo := Vector2(INF, INF)
	var fresh: Array = []
	for it: Dictionary in model.items:
		var iid := str(it.get("id", ""))
		if before.has(iid) or str(it.get("scope_id", "root")) != "root":
			continue
		fresh.append(it)
		lo = Vector2(minf(lo.x, float(it.get("x", 0.0))), minf(lo.y, float(it.get("y", 0.0))))
	if fresh.is_empty() or before.size() <= 1:
		return
	var d := Vector2(right + 300.0 - lo.x, (0.0 if not is_finite(top) else top) - lo.y)
	var moves := {}
	for it: Dictionary in fresh:
		moves[str(it["id"])] = Vector2(float(it.get("x", 0.0)), float(it.get("y", 0.0))) + d
	model.move_items(moves)
