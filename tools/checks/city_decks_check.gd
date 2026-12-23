extends RefCounted

## The second surface on a real junction (F-058 phase 5a, sandbox):
##   tools\harness.ps1 -World w6acadacc41dc -RunScript res://tools/checks/city_decks_check.gd -Label city_decks -Timeout 900
## Moves the site marker to the interchange and switches the streets on. Then, at ONE
## spot where a street passes over a motorway: Forward held walks the player over the
## bridge and, from below, under it; a van drives over and another under; the walking
## map finds the way over; the ground is still the ground; and a world saved while
## standing on the bridge opens with the player on it.

const SITE := Vector2(-1880.0, 1540.0)
const WAIT_S := 240.0
const ROW5_MS := 3.0

var _fails: Array = []
var _dir := "user://screenshots/city_decks"
var _tree: SceneTree
var _loader: Node


func _ok(cond: bool, what: String) -> void:
	print("citydecks %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


func _grab(name: String) -> void:
	await RenderingServer.frame_post_draw
	_tree.root.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _done() -> Dictionary:
	print("citydecks: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "failures": _fails}


func _ready_all(rt: CityRuntime) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(WAIT_S * 1000.0):
		var st := rt.streets()
		if st.is_ready() and st.is_settled() and rt.decks().is_ready():
			return true
		await _tree.process_frame
	return false


func _ground(p: Vector2) -> float:
	return float(_loader.call("ground_height_at", p.x, p.y))


## First person, on foot, no drone: whatever the world was saved in.
func _on_foot(player: Node) -> void:
	for l in _tree.root.find_children("*", "CanvasLayer", true, false):
		(l as CanvasLayer).visible = false
	var sv := _tree.root.find_children("*", "SettlementView", true, false)
	for v in sv:
		if v.has_method("close"):
			v.call("close")
	if bool(player.get("is_fpv_drone_mode")) and player.has_method("toggle_remote_drone_view"):
		player.call("toggle_remote_drone_view")
	if player.has_method("_apply_camera_mode"):
		player.call("_apply_camera_mode", false)


func _face(player: Node3D, dir: Vector2) -> void:
	player.rotation.y = atan2(-dir.x, -dir.y)


## Holds Forward from a to b (metres, on the surface at height y0). Returns
## {reached, worst (m between the feet and `want`), top}.
func _walk(player: CharacterBody3D, a: Vector2, b: Vector2, y0: float, want: Callable, shot_at: float, shot: String) -> Dictionary:
	var dir := (b - a).normalized()
	player.global_position = Vector3(a.x, y0 + 0.15, a.y)
	player.velocity = Vector3.ZERO
	_face(player, dir)
	for i in 20:
		await _tree.physics_frame
	Input.action_press("move_forward")
	var out := {"reached": false, "worst": 0.0, "top": -INF, "at": 0.0}
	var shot_done := false
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		await _tree.physics_frame
		var p := Vector2(player.global_position.x, player.global_position.z)
		var along := (p - a).dot(dir)
		_face(player, (a + dir * (along + 8.0) - p).normalized())
		var d := absf(player.global_position.y - float(want.call(p, player.global_position.y)))
		if d > out["worst"]:
			out["worst"] = d
			out["at"] = along
		out["top"] = maxf(out["top"], player.global_position.y)
		if not shot_done and along > shot_at:
			shot_done = true
			await _grab(shot)
		if along >= a.distance_to(b):
			out["reached"] = true
			break
	Input.action_release("move_forward")
	return out


## The graph edges in a line through edge e, `far` metres each way: [first node, last node].
func _line_of(g: RoadGraph, e: int, far: float) -> Array:
	var ends := [g.e_a[e], g.e_b[e]]
	if g.e_dir[e] < 0:
		ends.reverse()
	for side in 2:
		var at: int = ends[side]
		var d: Vector2 = (g.nodes[ends[1]] - g.nodes[ends[0]]).normalized() * (1.0 if side == 1 else -1.0)
		var last := e
		var gone := 0.0
		while gone < far:
			var best := -1
			var bc := 0.6
			for f in g.edge_count():
				if f == last or (g.e_a[f] != at and g.e_b[f] != at):
					continue
				var o := g.e_b[f] if g.e_a[f] == at else g.e_a[f]
				var way := 1 if g.e_a[f] == at else -1
				if g.e_dir[f] != 0 and g.e_dir[f] != (way if side == 1 else -way):
					continue
				var c := (g.nodes[o] - g.nodes[at]).normalized().dot(d)
				if c > bc:
					bc = c
					best = f
			if best < 0:
				break
			var n := g.e_b[best] if g.e_a[best] == at else g.e_a[best]
			d = (g.nodes[n] - g.nodes[at]).normalized()
			gone += g.nodes[n].distance_to(g.nodes[at])
			at = n
			last = best
		ends[side] = at
	return ends


## A drive along the graph from node a to node b, as RoadRoutes makes them.
func _leg(g: RoadGraph, a: int, b: int, start_h: float) -> Dictionary:
	var r := RoadRouter.route(g, a, b)
	if r.is_empty() or (r["nodes"] as PackedInt32Array).size() < 2:
		return {}
	var dl := RoadLanes.drive_line(RoadRouter.path_polyline(g, r), false)
	var route: Array = []
	var vs: Array = []
	var pts: PackedVector2Array = dl["pts"]
	for i in pts.size():
		route.append([pts[i].x, pts[i].y])
		vs.append(float(dl["v"][i]))
	var d := pts[-1] - pts[-2]
	var out := {"start_h": start_h, "route": route, "route_v": vs, "road": [0, route.size() - 1], "via": "roads",
		"park": [pts[-1].x, pts[-1].y, rad_to_deg(VehicleDrive.yaw_for(d.normalized()))]}
	var br := RoadRoutes.bridges_on(g, r, route)
	if not br.is_empty():
		out["bridge"] = br
	return out


func _drive(main: Node, vid: String, leg: Dictionary, spot: Vector2, shot: String) -> Dictionary:
	_loader.call("set_drive_leg", vid, "arrival", leg)
	_loader.call("_wake_drive_runtimes")
	var ds: DeckSet = _loader.call("city_deck_set")
	var worst := 0.0
	var where := 0.0
	var n := 0
	var y_at := NAN
	var near := INF
	var total := VehicleDrive.duration_h(leg)
	var lift := NAN
	for i in 61:
		var h := float(leg["start_h"]) + total * (0.04 + 0.92 * float(i) / 60.0)
		main.call("set_absolute_hours", h)
		for k in 3:
			await _tree.process_frame
		var v := PlacedPropRuntime.find_by_prop_id(main, vid) as Node3D
		if v == null:
			continue
		var pose := VehicleDrive.pose_at(leg, h)
		var p: Vector2 = pose["pos"]
		if Vector2(v.global_position.x, v.global_position.z).distance_to(p) > 1.0:
			continue
		var want := _ground(p)
		var l := VehicleDrive.bridge_layer(leg, float(pose["s"]))
		if l > 0:
			var yaw := float(pose["yaw"])
			var dy := ds.road_y(p.x, p.y, Vector2(sin(yaw), cos(yaw)), l)
			if not is_nan(dy):
				want = dy
		if is_nan(lift):
			lift = v.global_position.y - want
		n += 1
		if absf(v.global_position.y - want - lift) > worst:
			worst = absf(v.global_position.y - want - lift)
			where = float(pose["s"])
		if p.distance_to(spot) < near:
			near = p.distance_to(spot)
			y_at = v.global_position.y - lift
			if near < 6.0:
				await _grab(shot)
	return {"n": n, "worst": worst, "where": where, "y": y_at, "near": near}


func run(main: Node, harness: Node) -> Dictionary:
	_tree = main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_loader = main.get_node_or_null("TerrainLoader")
	var player := main.get_node_or_null("Player") as CharacterBody3D
	_ok(_loader != null and player != null, "the terrain and the player are up")
	if _loader == null or player == null:
		return _done()
	var day0: float = floor(float(main.call("get_absolute_hours")) / 24.0) * 24.0
	main.call("set_absolute_hours", day0 + 12.0)
	main.set("time_scale", 0.0)
	var rt: CityRuntime = _loader.call("city")
	if rt.streets_on():
		rt.set_streets(false)
		await _wait(1.0)
	_tree.root.get_node("SoiService").call("set_center_xz", SITE.x, SITE.y)
	await _wait(0.5)
	_ok(SiteCentre.xz(_loader).distance_to(SITE) < 1.0, "the site marker is at the interchange")
	_ok(_loader.call("city_deck_set") == null, "streets off: no bridges")
	rt.set_streets(true)
	var t0 := Time.get_ticks_msec()
	_ok(await _ready_all(rt), "streets and bridges stand (%.0f s)" % (float(Time.get_ticks_msec() - t0) / 1000.0))
	var ds: DeckSet = _loader.call("city_deck_set")
	if ds == null:
		_ok(false, "there are bridges")
		return _done()
	print("citydecks: %d decks, %s, worst %s" % [ds.decks.size(), rt.streets().stats, rt.decks().stats])
	_ok(float(rt.decks().stats.get("worst_deck", 0.0)) <= ROW5_MS, "making them solid costs at most 3 ms a frame (%.2f)" % float(rt.decks().stats.get("worst_deck", 0.0)))
	_ok(int(rt.streets().stats.get("decks_short", 0)) == 0, "none lower than what passes under it asks")

	# ---- the spot: a street over the motorway -------------------------------------------
	var g: RoadGraph = _loader.call("road_graph")
	var best := -INF
	var deck := {}
	var spot := Vector2.ZERO
	var below := -1
	for d: Dictionary in ds.decks:
		if str(d["cls"]).begins_with("motorway"):
			continue
		var pts: PackedVector2Array = d["pts"]
		for i in range(1, pts.size() - 1):
			for e in g.edges_near(pts[i], 2.0) if g.has_method("edges_near") else _edges_near(g, pts[i], 2.0):
				if g.way_of(e).has("bridge") or not str(g.way_of(e)["cls"]).begins_with("motorway"):
					continue
				var gap := float(d["y"][i]) - _ground(pts[i])
				if gap > best:
					best = gap
					deck = d
					spot = pts[i]
					below = e
	_ok(not deck.is_empty() and best > 4.5, "a street passes %.1f m over the motorway" % best)
	if deck.is_empty():
		return _done()
	var top := ds.tops(spot.x, spot.y)[0]
	var low := _ground(spot)
	_ok(absf(float(_loader.call("surface_near", spot.x, spot.y, low)) - low) < 0.001
		and absf(float(_loader.call("surface_near", spot.x, spot.y, top)) - top) < 0.001, "asked at that spot, each level answers for itself")

	# ---- on foot ----------------------------------------------------------------------
	_on_foot(player)
	await _wait(0.5)
	var dp: PackedVector2Array = deck["pts"]
	var along := (dp[-1] - dp[0]).normalized()
	var a := dp[0] - along * 6.0
	var b := dp[-1] + along * 6.0
	var surf := func(p: Vector2, y: float) -> float: return float(_loader.call("surface_near", p.x, p.y, y))
	var w := await _walk(player, a, b, _ground(a), surf, a.distance_to(spot), "01_walking_over")
	_ok(w["reached"] and w["top"] > low + 4.5, "Forward walks the player over the bridge (highest %.1f m over the motorway)" % (w["top"] - low))
	_ok(w["worst"] < 0.45, "with their feet on it all the way (worst %.2f m at %.0f m)" % [w["worst"], w["at"]])
	var across := (g.nodes[g.e_b[below]] - g.nodes[g.e_a[below]]).normalized()
	var ua := spot - across * 22.0
	var ub := spot + across * 22.0
	var gnd := func(p: Vector2, _y: float) -> float: return _ground(p)
	var u := await _walk(player, ua, ub, _ground(ua), gnd, 8.0, "02_walking_under")
	_ok(u["reached"] and u["top"] < top - 3.5, "and under it, by the motorway (highest %.1f m under the deck)" % (top - u["top"]))
	_ok(u["worst"] < 0.45, "on the ground all the way (worst %.2f m at %.0f m)" % [u["worst"], u["at"]])

	# ---- on wheels ----------------------------------------------------------------------
	_loader.call("clear_vehicle_arrivals")
	_loader.call("clear_vehicle_departures")
	var over_e := -1
	var od := 0.0
	for e in _edges_near(g, spot, 3.0):
		if g.way_of(e).has("bridge"):
			var c := absf((g.nodes[g.e_b[e]] - g.nodes[g.e_a[e]]).normalized().dot(along))
			if c > od:
				od = c
				over_e = e
	_ok(over_e >= 0, "the route map knows the bridge")
	var h0 := day0 + 12.0
	for k in 2:
		var e: int = over_e if k == 0 else below
		if e < 0:
			continue
		var ends := _line_of(g, e, 110.0)
		var leg := _leg(g, ends[0], ends[1], h0)
		_ok(not leg.is_empty() and leg.has("bridge") == (k == 0) or k == 1, "a drive %s it, %s" % ["over" if k == 0 else "under", leg.get("bridge", "no bridge")])
		if leg.is_empty():
			_ok(false, "the drive has a route")
			continue
		var end: Array = leg["park"]
		var vid := PlacedPropService.place_prepped_at(main, VehicleBuilder.MODEL_ID,
			{"record_extra": {"vehicle_spec": VehicleSpec.to_json_safe(VehiclePresets.builtin("van")), "collision_enabled": true}},
			end[0], end[1], end[2])
		await _wait(0.4)
		var cam := Camera3D.new()
		main.add_child(cam)
		# Over: from the motorway, up beside the deck. Under: along the motorway, 2.2 m over it.
		var eye := spot - across * (26.0 if k == 0 else 30.0)
		cam.look_at_from_position(Vector3(eye.x, _ground(eye) + (9.0 if k == 0 else 2.2), eye.y),
			Vector3(spot.x, (top if k == 0 else low) + 1.0, spot.y))
		cam.make_current()
		var r := await _drive(main, vid, leg, spot, "03_driving_over" if k == 0 else "04_driving_under")
		cam.queue_free()
		_ok(r["n"] > 40 and r["worst"] < 0.05, "%s: its wheels are on its road (%d looks, worst %.3f m at %.0f m)" % ["over" if k == 0 else "under", r["n"], r["worst"], r["where"]])
		var want := top if k == 0 else low
		_ok(absf(float(r["y"]) - want) < 1.2, "%s: at the crossing it is on its own level (%.1f, level %.1f, %.1f m off)" % ["over" if k == 0 else "under", r["y"], want, r["near"]])
		_loader.call("delete_prop_by_id", vid)
		main.call("set_absolute_hours", h0)

	# ---- the walking map ------------------------------------------------------------------
	_people(ds, dp, along, spot, below, g)

	# ---- saved on the bridge ----------------------------------------------------------------
	player.global_position = Vector3(spot.x, top + 0.1, spot.y)
	player.velocity = Vector3.ZERO
	await _wait(1.0)
	_ok(absf(player.global_position.y - top) < 0.3, "standing on the bridge")
	var prev := _tree.current_scene.get_instance_id()
	WorldSession.save_now(main)
	WorldSession.launch(WorldSession.active_record())
	var main2: Node = await harness.call("_await_world_scene", prev)
	_ok(main2 != null, "the world opens again")
	if main2 == null:
		return _done()
	main2.set("time_scale", 0.0)
	_loader = main2.get_node("TerrainLoader")
	var rt2: CityRuntime = _loader.call("city")
	_ok(rt2.streets_on() and await _ready_all(rt2), "its streets and bridges are back")
	await _wait(1.5)
	var p2 := main2.get_node("Player") as Node3D
	_ok(Vector2(p2.global_position.x, p2.global_position.z).distance_to(spot) < 3.0 and absf(p2.global_position.y - top) < 0.6,
		"and the player is on the bridge (%.1f m from its deck)" % (p2.global_position.y - top))
	await _grab("05_reloaded")
	rt2.set_streets(false)
	await _wait(1.0)
	_ok(_loader.call("city_deck_set") == null, "switched off: the bridges are gone")
	return _done()


func _edges_near(g: RoadGraph, p: Vector2, r: float) -> Array:
	var out: Array = []
	for e in g.edge_count():
		if p.distance_to(Geometry2D.get_closest_point_to_segment(p, g.nodes[g.e_a[e]], g.nodes[g.e_b[e]])) < r:
			out.append(e)
	return out


## The people's own map of the bridge, with the motorway shut to them.
func _people(ds: DeckSet, dp: PackedVector2Array, along: Vector2, spot: Vector2, below: int, g: RoadGraph) -> void:
	var a := dp[0] - along * 12.0
	var b := dp[-1] + along * 12.0
	var gf := func(x: float, z: float) -> float: return float(_loader.call("ground_height_at", x, z))
	var grid := NpcNavGrid.new()
	if not grid.configure_for_points(PackedVector2Array([a, b, spot])):
		_ok(false, "a walking map round the bridge")
		return
	var things := ds.nav_entries(gf, NpcNavGrid.F_STRUCTURE, NpcNavGrid.F_BLOCKED)
	var m := (g.nodes[g.e_b[below]] - g.nodes[g.e_a[below]]).normalized()
	var n := m.orthogonal() * 5.0
	things.append({"poly": PackedVector2Array([spot - m * 400.0 - n, spot + m * 400.0 - n, spot + m * 400.0 + n, spot - m * 400.0 + n]), "flags": NpcNavGrid.F_BLOCKED})
	grid.begin_bake(gf, things, "deck", func(x: float, z: float) -> PackedFloat32Array: return ds.walk_tops(x, z, gf.call(x, z)))
	var guard := 0
	while not grid.is_ready() and guard < 20000:
		grid.bake_step(4000)
		guard += 1
	var q := NpcNavQuery.new()
	q.setup(grid)
	q.strict_lines = true
	var path := q.find_path(a, b)
	var up := 0.0
	var h := 0.0
	var prev := a
	for p: Vector2 in path:
		var k := maxi(1, ceili(prev.distance_to(p) / 0.5))
		for j in k:
			h = grid.surface_elev(prev.lerp(p, float(j + 1) / float(k)), h)
			up = maxf(up, h)
		prev = p
	_ok(path.size() > 0 and up > 4.0, "a person who may not cross the motorway takes the bridge (%.1f m up, %d legs)" % [up, path.size()])
