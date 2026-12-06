extends RefCounted

## People walk an edited two-storey house (F-043 Phase 6b, sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_nav_check.gd -Label home_nav -Timeout 900
## A 10 x 8 m house is placed with a plan: a partition with a doorway, a front
## door, a straight stair, a bedroom upstairs over the entry room. The real
## NPC bridge bakes its nav grid: interior walls are blocked bands with gaps at
## the doorways, the upper floor and the stair are layers. A route from the
## street to the upstairs bedroom through the real planner is checked for
## walls and height; then a REAL person (a one-person camp, sleepy, the bedroom
## assigned to them) walks it by themselves: from the front door through the
## entry room and the partition doorway, up the stair and into the bedroom,
## without crossing a wall, rising along the stair. Removes what it placed.

var _fails: Array = []


## The grid is 0.75 m: a route may pass a doorway's edge by about half a cell.
const GAP_SLACK_M := 0.4


func _ok(cond: bool, what: String) -> void:
	print("homenav %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _rect(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


func _wall_between(plan: Dictionary, p: Vector2, q: Vector2) -> String:
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		if (a.distance_to(p) < 0.01 and b.distance_to(q) < 0.01) or (a.distance_to(q) < 0.01 and b.distance_to(p) < 0.01):
			return wid
	return ""


func _house() -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9)), 2.45, 0.9, {"type": "door"})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(0, 0), Vector2(0, 3.9)), 1.95, 0.9, {"type": "door", "swing": "l"})
	HousePlan.tag_room(plan, Vector2(-2.5, 2.0), "Living", "living")
	HouseDoc.copy_up(doc, 0)
	HousePlan.tag_room(HouseDoc.storey(doc, 1), Vector2(2.5, 2.0), "Bedroom", "bedroom")
	HouseDoc.add_stair(doc, 0, {"shape": "straight", "at": Vector2(-3.5, -2.4), "yaw_deg": 90.0, "turn": "left"})
	return HouseDoc.normalize(doc)


func _clear_spot(main: Node, loader: Node, p0: Vector3) -> Vector2:
	var space := (main as Node3D).get_world_3d().direct_space_state
	var box := BoxShape3D.new()
	box.size = Vector3(15.0, 4.5, 13.0)
	for ring in range(10, 320, 6):
		for k in 16:
			var c := Vector2(p0.x, p0.z) + Vector2.from_angle(TAU * float(k) / 16.0) * float(ring)
			var lo := INF
			var hi := -INF
			for off: Vector2 in [Vector2(0, 0), Vector2(-7, -6), Vector2(7, -6), Vector2(-7, 6), Vector2(7, 6), Vector2(0, 9)]:
				var gy := float(loader.call("_ground_height_at", c.x + off.x, c.y + off.y))
				lo = minf(lo, gy)
				hi = maxf(hi, gy)
			if hi - lo > 0.6:
				continue
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = box
			q.transform = Transform3D(Basis.IDENTITY, Vector3(c.x, hi + 0.6 + 2.25, c.y))
			if space.intersect_shape(q, 1).is_empty():
				return c
	return Vector2.INF


## The wall (if any) a world-space polyline crosses outside a doorway, on one
## storey, tested in the house's own frame.
func _crossing(doc: Dictionary, inv: Transform3D, si: int, a_w: Vector2, b_w: Vector2) -> String:
	var plan := HouseDoc.storey(doc, si)
	var gaps := HouseInteriorBuilder.door_gaps(doc, si, plan)
	var la3 := inv * Vector3(a_w.x, 0.0, a_w.y)
	var lb3 := inv * Vector3(b_w.x, 0.0, b_w.y)
	var a := Vector2(la3.x, la3.z)
	var b := Vector2(lb3.x, lb3.z)
	var n := maxi(int(a.distance_to(b) / 0.05), 1)
	for s in range(n + 1):
		var p := a.lerp(b, float(s) / float(n))
		for wid: String in plan["walls"]:
			var w: Dictionary = plan["walls"][wid]
			var wa := HousePlan.pos(plan, str(w["a"]))
			var wb := HousePlan.pos(plan, str(w["b"]))
			var wl := wa.distance_to(wb)
			if wl < 0.01:
				continue
			var d := Geometry2D.get_closest_point_to_segment(p, wa, wb)
			if d.distance_to(p) > float(w["t"]) * 0.5 - 0.02:
				continue
			var u := (p - wa).dot((wb - wa) / wl)
			var open := false
			for g: Dictionary in gaps:
				if str(g["wall"]) == wid and u >= float(g["u0"]) - GAP_SLACK_M and u <= float(g["u1"]) + GAP_SLACK_M:
					open = true
			if not open:
				return wid
	return ""


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	main.set("day_time", 20.0)
	main.set("time_scale", 0.0)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var player := main.get_node_or_null("Player") as CharacterBody3D
	_ok(loader != null and player != null, "a map with a player")
	if loader == null or player == null:
		return {"ok": false, "fails": _fails}
	var view: Node = ServiceLocator.graph()
	var bridge: Object = view.get("_npc_population") if view != null else null
	_ok(bridge != null, "the NPC population bridge is there")
	if bridge == null:
		return {"ok": false, "fails": _fails}
	var spot := _clear_spot(main, loader, player.global_position)
	_ok(spot != Vector2.INF, "open, level ground for the house")
	if spot == Vector2.INF:
		return {"ok": false, "fails": _fails}
	var doc := _house()
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), doc)
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	_ok(not pid.is_empty(), "the house is placed")
	if pid.is_empty():
		return {"ok": false, "fails": _fails}
	for _i in 20:
		await tree.process_frame
	HouseSpaces.sync(main, pid, doc)
	for _i in 20:
		await tree.process_frame
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var xf := prop.global_transform
	var inv := xf.affine_inverse()
	var reg: SpaceRegistry = bridge.get("_registry_ref")
	if reg == null:
		reg = _find_registry(main)
	var bed_sid := ""
	var rooms := HouseSpaces.room_props(main, pid)
	for key: String in rooms:
		if key.begins_with("1:"):
			for sp: Dictionary in reg.spaces:
				var t: Dictionary = sp.get("target", {}) as Dictionary
				if str(t.get("prop_id", "")) == str((rooms[key] as Dictionary)["id"]) and str(sp.get("space_type", "")) == "sleep":
					bed_sid = str(sp["id"])
	_ok(bed_sid != "", "the upstairs bedroom is a sleep space")
	var door_w := xf * Vector3(2.45, 0.0, 6.0)
	var front := Vector2(door_w.x, door_w.z)
	# One person, camped just outside the front door.
	var model = view.get("model")
	var preset: Dictionary = {}
	for p in ComponentPresets.HABITATS:
		if str((p as Dictionary).get("label", "")) == "Population":
			preset = (p as Dictionary).duplicate(true)
	preset["scope_id"] = "root"
	preset["x"] = 0.0
	preset["y"] = 0.0
	var sp0: Dictionary = preset["specs"]
	sp0["occupants"] = 1.0
	sp0["pop_driven"] = true
	sp0["home_x"] = front.x
	sp0["home_z"] = front.y
	model.add_item(preset)
	var hid := str(preset["id"])
	view.call("provision_habitat", hid, "week")
	PopTestPrefs.set_easy_override(false)
	var was := {"time_scale": main.get("time_scale"), "day_time": main.get("day_time")}
	main.set("time_scale", 0.002)
	# Wait for the nav grid to bake with the house in it.
	var grid: NpcNavGrid = null
	for _i in 4000:
		await tree.process_frame
		grid = bridge.call("nav_grid")
		if grid != null and grid.is_ready() and not (bridge.get("_houses") as Array).is_empty():
			break
	_ok(grid != null and grid.is_ready(), "the nav grid is baked")
	_ok(not (bridge.get("_houses") as Array).is_empty(), "the bridge knows the edited house")
	if grid == null or not grid.is_ready():
		model.remove_item(hid)
		return {"ok": false, "fails": _fails}
	# --- the grid
	var c_wall := grid.cell_of(Vector2((xf * Vector3(0.0, 0.0, -2.0)).x, (xf * Vector3(0.0, 0.0, -2.0)).z))
	_ok(not grid.is_walkable(c_wall.x, c_wall.y, 0), "an interior wall is blocked on the ground floor")
	_ok(not grid.is_walkable(c_wall.x, c_wall.y, 1), "...and on the upper floor")
	var dw := xf * Vector3(0.0, 0.0, 1.95)
	var c_door := grid.cell_of(Vector2(dw.x, dw.z))
	_ok(grid.is_walkable(c_door.x, c_door.y, 0) and grid.is_walkable(c_door.x, c_door.y, 1), "the partition doorway is open on both floors")
	_ok(grid.upper_surface_cells() > 30, "the upper floor and the stair are walkable layers (%d cells)" % grid.upper_surface_cells())
	var bw := xf * Vector3(2.5, 0.0, 2.0)
	var bed_xz := Vector2(bw.x, bw.z)
	var want_elev := grid.elev_on_layer(bed_xz, 1)
	print("homenav: upstairs floor is %.2f m above the ground here" % want_elev)
	_ok(int(bridge.call("_space_layer", bed_sid)) == 1, "the bedroom is on layer 1")
	# --- a route through the real planner
	var path: Variant = bridge.call("_plan_path", front, bed_xz, "", bed_sid, 0)
	_ok(path is PackedVector2Array and (path as PackedVector2Array).size() >= 3, "the planner routes street -> upstairs bedroom")
	if path is PackedVector2Array:
		var pts: PackedVector2Array = path
		var bad := ""
		var cur := 0.0
		var worst := 0.0
		var top := 0.0
		var door_pass := false
		var prev := pts[0]
		for k in range(1, pts.size()):
			var n := maxi(int(prev.distance_to(pts[k]) / 0.25), 1)
			for s in range(1, n + 1):
				var q := prev.lerp(pts[k], float(s) / float(n))
				var nxt := grid.surface_elev(q, cur)
				worst = minf(worst, nxt - cur)
				var si := 1 if (cur + nxt) * 0.5 > 1.35 else 0
				var seg_a := prev.lerp(pts[k], float(s - 1) / float(n))
				var w := _crossing(doc, inv, si, seg_a, q)
				if w != "" and bad == "":
					bad = "%s on storey %d" % [w, si]
				var lq := inv * Vector3(q.x, 0.0, q.y)
				if si == 0 and Vector2(lq.x, lq.z).distance_to(Vector2(0.0, 1.95)) < 0.7:
					door_pass = true
				cur = nxt
				top = maxf(top, cur)
			prev = pts[k]
		_ok(bad == "", "the route crosses no wall outside a doorway (%s)" % bad)
		_ok(door_pass, "it goes through the partition doorway")
		_ok(worst > -0.1, "the height only rises along it (worst step %.2f)" % worst)
		_ok(absf(cur - want_elev) < 0.2 and absf(top - want_elev) < 0.2, "it ends on the upper floor (%.2f, top %.2f)" % [cur, top])
	# --- a person walks it
	var engines: Dictionary = bridge.get("_engines")
	var engine: NpcPopulationEngine = engines.get(hid)
	_ok(engine != null and not engine.agents.is_empty(), "the one-person camp has its engine")
	if engine != null and not engine.agents.is_empty():
		var a: NpcAgent = engine.agents[0]
		main.set("day_time", 23.0)
		for _i in 90:
			await tree.process_frame
		a.state = NpcAgent.State.IDLE
		a.at_space_id = ""
		a.pos = front
		a.walk_elev = 0.0
		a.needs["sleep"] = 0.99
		reg.assign_agent(bed_sid, a.id)
		var trace: Array = []
		var crossed := ""
		var prev_pos := a.pos
		var prev_elev := 0.0
		var max_drop := 0.0
		var climbed := false
		for f in 3000:
			await tree.process_frame
			var elev := a.elev()
			var si2 := 1 if (elev + prev_elev) * 0.5 > 1.35 else 0
			if a.pos.distance_to(prev_pos) > 0.001:
				var w2 := _crossing(doc, inv, si2, prev_pos, a.pos)
				if w2 != "" and crossed == "":
					crossed = "%s storey %d at frame %d" % [w2, si2, f]
			max_drop = minf(max_drop, elev - prev_elev)
			if elev > 1.0:
				climbed = true
			if f % 10 == 0:
				trace.append("%d:(%.1f,%.1f)e%.2f%s%s" % [f, a.pos.x - xf.origin.x, a.pos.y - xf.origin.z, elev, str(a.state), a.activity + "@" + a.at_space_id.substr(0, 6)])
			prev_pos = a.pos
			prev_elev = elev
			if a.state == NpcAgent.State.DOING and a.activity == "sleep" and f > 30:
				break
		print("homenav: trace ", " ".join(PackedStringArray(trace)))
		_ok(crossed == "", "the person never crosses a wall (%s)" % crossed)
		_ok(climbed, "the person climbs the stair")
		_ok(max_drop > -1.0, "no drop in height on the way (%.2f)" % max_drop)
		var near := a.pos.distance_to(bed_xz)
		_ok(near < 4.0, "the person ends in the bedroom (%.1f m from its middle)" % near)
		_ok(absf(a.elev() - want_elev) < 0.4, "...on the upper floor (elev %.2f)" % a.elev())
	main.set("time_scale", float(was["time_scale"]))
	main.set("day_time", float(was["day_time"]))
	model.remove_item(hid)
	loader.call("delete_prop_by_id", pid)
	return {"ok": _fails.is_empty(), "fails": _fails}


func _find_registry(main: Node) -> SpaceRegistry:
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader != null:
		var r: Variant = loader.get("npc_spaces")
		if r is SpaceRegistry:
			return r
	return null
