extends RefCounted

## Vehicles driving in along the real streets (F-041 P7), on Berlin:
##   tools\harness.ps1 -World berlin -RunScript res://tools/checks/routed_drive_check.gd -Label routed_drive_berlin -Timeout 1800
## A van is placed by the site; "drive in" gives it an arrival along the
## roads. Checked: the road graph is built; the van appears a few blocks of
## driving away; the road part of its drive stays on drivable roads, keeps to
## the right lane and never crosses a building footprint (sampled every
## 2 m); a crowd standing across the road makes it stop and the stop is
## recorded; scrubbing back and forth through the stop puts the van exactly
## on the recorded path, and running the same hours again records nothing
## new; a departure leaves along the roads too. What it placed is removed.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("routeddrive %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _settle(tree: SceneTree) -> void:
	await tree.create_timer(1.2).timeout
	await _frames(tree, 4)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	var day0: float = floor(float(main.call("get_absolute_hours")) / 24.0) * 24.0
	main.call("set_absolute_hours", day0 + 11.0)
	main.set("time_scale", 0.0)
	await _frames(tree, 10)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var player := main.get_node_or_null("Player") as CharacterBody3D
	_ok(loader != null and player != null, "a map with a player")
	if loader == null:
		return {"ok": false, "fails": _fails}
	loader.call("clear_vehicle_arrivals")
	loader.call("clear_vehicle_departures")
	# The graph.
	var t0 := Time.get_ticks_usec()
	var g: RoadGraph = loader.call("road_graph")
	var gms := float(Time.get_ticks_usec() - t0) / 1000.0
	_ok(g != null and g.node_count() > 100, "the road graph is built (%d nodes, %d edges, %.0f ms to hand)" % [
		g.node_count() if g != null else 0, g.edge_count() if g != null else 0, gms])
	print("routeddrive: graph stats %s" % str(loader.get("road_graph_stats")))
	if g == null:
		return {"ok": false, "fails": _fails}
	# A van parked on a street near the site: the nearest street to the
	# site's centre, 8 m along it, on the right-hand kerb.
	var centre := SiteCentre.xz(loader)
	var ne := g.nearest_edge(centre, 400.0)
	_ok(not ne.is_empty(), "a street near the site (%.0f m)" % float(ne.get("d", INF)))
	if ne.is_empty():
		return {"ok": false, "fails": _fails}
	var e := int(ne["e"])
	var ea := g.nodes[g.e_a[e]]
	var eb := g.nodes[g.e_b[e]]
	var dir := (eb - ea).normalized()
	var park: Vector2 = (ne["p"] as Vector2) + RoadLanes.right_of(dir) * RoadLanes.lane_offset(
		float(g.e_half[e]), int(g.e_lanes[e]), g.e_dir[e] != 0)
	var yaw_deg := rad_to_deg(VehicleDrive.yaw_for(dir))
	var vid := PlacedPropService.place_prepped_at(main, VehicleBuilder.MODEL_ID,
		{"record_extra": {"vehicle_spec": VehicleSpec.to_json_safe(VehiclePresets.builtin("van")),
			"collision_enabled": true}}, park.x, park.y, yaw_deg)
	await _frames(tree, 12)
	_ok(not vid.is_empty(), "a van is placed on the street")
	var now := float(main.call("get_absolute_hours"))
	t0 = Time.get_ticks_usec()
	var n := int(loader.call("schedule_vehicle_arrivals", now + 1.0 / 60.0))
	var sms := float(Time.get_ticks_usec() - t0) / 1000.0
	var arr: Dictionary = PlacedPropService.get_prop_record(main, vid).get("arrival", {})
	_ok(n >= 1 and str(arr.get("via", "")) == "roads", "the van drives in along the roads (%s, %.1f ms to schedule)" % [
		str(arr.get("via", "the gate")), sms])
	if str(arr.get("via", "")) != "roads":
		return _finish(main, loader, [vid])
	# A* on its own.
	var acc := RoadRoutes.access_node(g, park, yaw_deg, loader.call("site_gate"))
	var st := RoadRouter.pick_start(g, acc, "%.4f,%.4f" % [float(loader.get("_lat")), float(loader.get("_lon"))])
	t0 = Time.get_ticks_usec()
	var rt := RoadRouter.route(g, st, acc)
	var rms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("routeddrive: A* %d nodes in %.2f ms" % [(rt["nodes"] as PackedInt32Array).size(), rms])
	_ok(rms < 10.0, "a route is found in under 10 ms (%.2f ms)" % rms)
	var m := RoadRouter.driving_metres(g, acc, true)
	_ok(st >= 0 and m[st] >= 250.0 and m[st] <= 900.0, "it appears a few blocks of driving away (%.0f m)" % (m[st] if st >= 0 else -1.0))
	# The road part: every point before the slow tail.
	var road := _road_samples(arr)
	_ok(road.size() > 50, "the road part is sampled (%d points every 2 m)" % road.size())
	var off_road := 0
	var wrong_side := 0
	var sided := 0
	for i in road.size():
		var p: Vector2 = road[i]
		var q := g.nearest_edge(p, 30.0)
		if q.is_empty() or float(q["d"]) > float(g.e_half[int(q["e"])]) + 1.5:
			off_road += 1
			continue
		if i == 0 or i == road.size() - 1:
			continue
		var travel := (road[i + 1] - road[i - 1]).normalized()
		var qe := int(q["e"])
		var edge_dir := (g.nodes[g.e_b[qe]] - g.nodes[g.e_a[qe]]).normalized()
		if absf(travel.dot(edge_dir)) < 0.95 or float(q["d"]) < 0.3:
			continue  # in a corner, or on a one-way's middle
		sided += 1
		if (p - (q["p"] as Vector2)).dot(RoadLanes.right_of(travel)) < 0.0:
			wrong_side += 1
	_ok(off_road <= road.size() / 50, "the road part stays on drivable roads (%d of %d off)" % [off_road, road.size()])
	_ok(sided > 20 and wrong_side <= sided / 20, "it keeps to the right (%d of %d samples on the left)" % [wrong_side, sided])
	var hits := _building_hits(loader.call("get_osm_buildings"), road)
	_ok(hits == 0, "it never crosses a building footprint (%d samples inside one)" % hits)
	# A crowd across the road part, 40 % of the way along it.
	var rec := loader.call("drive_yield_recorder") as DriveYieldRecorder
	var pl := VehicleDrive.plan(arr)
	var pts: PackedVector2Array = pl["pts"]
	var ss: PackedFloat64Array = pl["s"]
	var road_len := _road_length(arr)
	var s_crowd := _road_offset(arr) + road_len * 0.4
	var k := 0
	while k < ss.size() - 1 and ss[k] < s_crowd:
		k += 1
	var cp := pts[k]
	var cdir := (pts[mini(k + 1, pts.size() - 1)] - pts[maxi(k - 1, 0)]).normalized()
	var crowd: Array = [cp, cp + RoadLanes.right_of(cdir), cp - RoadLanes.right_of(cdir)]
	rec.test_obstacles = crowd
	var start := float(arr["start_h"])
	main.call("set_absolute_hours", start - 1.0 / 3600.0)
	await _frames(tree, 4)
	main.set("time_scale", 10.0 / 3600.0)
	# Drive until it has stood at the crowd a few seconds of real time.
	var waited := 0.0
	var holding_seen := 0.0
	while waited < 120.0:
		await tree.create_timer(0.5).timeout
		waited += 0.5
		var cur: Dictionary = PlacedPropService.get_prop_record(main, vid).get("arrival", {})
		if DriveYields.holding(DriveYields.clean(cur.get("yields", [])), float(main.call("get_absolute_hours"))):
			holding_seen += 0.5
			if holding_seen >= 3.0:
				break
	var mid: Dictionary = PlacedPropService.get_prop_record(main, vid).get("arrival", {})
	var yl := DriveYields.clean(mid.get("yields", []))
	print("routeddrive: recorder ticks %d, last stop %s, last look %s, crowd at s %.0f of %.0f" % [rec.ticks, str(rec.last_stop), str(rec.last_look),
		s_crowd, road_len])
	_ok(not yl.is_empty() and rec.stops_recorded >= 1, "it stops for the crowd, and the stop is recorded (%d)" % yl.size())
	await _shot(main, player, PlacedPropRuntime.find_by_prop_id(main, vid) as Node3D, "stopped_for_crowd")
	if yl.is_empty():
		return _finish(main, loader, [vid])
	var stop_pt := VehicleDrive.pose_at(mid, float(yl[0][1]) + 1.0 / 3600.0)
	var vlen := float(VehicleDesign.solve(VehicleBuilder.spec_for_record(
		PlacedPropService.get_prop_record(main, vid))).get("length_m", 6.0))
	var front := (stop_pt["pos"] as Vector2).distance_to(cp) - vlen * 0.5
	_ok(front > DriveYields.STANDOFF_M - 0.5 and front < 25.0,
		"its front stands short of the crowd (%.1f m)" % front)
	# The crowd steps aside; it drives on and parks.
	rec.test_obstacles = []
	main.set("time_scale", 30.0 / 3600.0)
	var park_wait := 0.0
	while park_wait < 120.0:
		await tree.create_timer(0.5).timeout
		park_wait += 0.5
		var a2: Dictionary = PlacedPropService.get_prop_record(main, vid).get("arrival", {})
		if float(main.call("get_absolute_hours")) > VehicleDrive.park_h(a2) + 1.0 / 3600.0:
			break
	main.set("time_scale", 0.0)
	var done: Dictionary = PlacedPropService.get_prop_record(main, vid).get("arrival", {})
	var yd := DriveYields.clean(done.get("yields", []))
	var hold_s := (float(yd[0][2]) - float(yd[0][1])) * 3600.0
	_ok(hold_s > 5.0, "the hold lasts while they stood there (%.0f s)" % hold_s)
	# Scrub back and forth through the stop: the van is on the recorded path.
	var worst := 0.0
	for f in [0.2, 0.9, 0.5, 0.1, 0.7, 0.35]:
		var h := start + VehicleDrive.duration_h(done) * float(f)
		main.call("set_absolute_hours", h)
		await _settle(tree)
		var vprop := PlacedPropRuntime.find_by_prop_id(main, vid) as Node3D
		var want: Vector2 = VehicleDrive.pose_at(done, h)["pos"]
		var got := Vector2(vprop.global_position.x, vprop.global_position.z) if vprop != null else Vector2.INF
		worst = maxf(worst, got.distance_to(want))
	_ok(worst < 0.5, "scrubbed back and forth, the van is on the recorded path (worst %.2f m)" % worst)
	var in_hold := float(yd[0][1]) + (float(yd[0][2]) - float(yd[0][1])) * 0.5
	main.call("set_absolute_hours", in_hold)
	await _settle(tree)
	var vheld := PlacedPropRuntime.find_by_prop_id(main, vid) as Node3D
	var held := Vector2(vheld.global_position.x, vheld.global_position.z) if vheld != null else Vector2.INF
	_ok(held.distance_to(VehicleDrive.pose_at(done, float(yd[0][1]))["pos"]) < 0.3,
		"in the middle of the hold it stands at the stop")
	# Run the same hours again with the crowd there: nothing new is recorded.
	rec.test_obstacles = crowd
	var before_n := rec.stops_recorded
	main.call("set_absolute_hours", start + 1.0 / 3600.0)
	await _frames(tree, 4)
	main.set("time_scale", 30.0 / 3600.0)
	await tree.create_timer(6.0).timeout
	main.set("time_scale", 0.0)
	rec.test_obstacles = []
	var again: Dictionary = PlacedPropService.get_prop_record(main, vid).get("arrival", {})
	_ok(rec.stops_recorded == before_n and DriveYields.clean(again.get("yields", [])) == yd,
		"replaying recorded hours records nothing new")
	await _shot(main, player, PlacedPropRuntime.find_by_prop_id(main, vid) as Node3D, "parked")
	# Out again along the roads.
	main.call("set_absolute_hours", VehicleDrive.park_h(again) + 5.0 / 60.0)
	await _frames(tree, 4)
	var nd := int(loader.call("schedule_vehicle_departures", float(main.call("get_absolute_hours")) + 1.0 / 60.0))
	var dep: Dictionary = PlacedPropService.get_prop_record(main, vid).get("departure", {})
	_ok(nd >= 1 and str(dep.get("via", "")) == "roads" and bool(dep.get("out", false)),
		"a departure leaves along the roads")
	var dsamp := _road_samples(dep)
	_ok(_building_hits(loader.call("get_osm_buildings"), dsamp) == 0, "and never crosses a building")
	return _finish(main, loader, [vid])


## The drive's points on the roads: every plan sample up to the slow tail
## (its route_v), every 2 m.
func _road_samples(arr: Dictionary) -> PackedVector2Array:
	var route: Array = arr.get("route", [])
	var rr: Array = arr.get("road", [0, route.size() - 1])
	var ctrl := PackedVector2Array()
	for i in range(int(rr[0]), mini(int(rr[1]) + 1, route.size())):
		ctrl.append(Vector2(float(route[i][0]), float(route[i][1])))
	var out := PackedVector2Array()
	for i in ctrl.size() - 1:
		var steps := maxi(int(ceil(ctrl[i].distance_to(ctrl[i + 1]) / 2.0)), 1)
		for k in steps:
			out.append(ctrl[i].lerp(ctrl[i + 1], float(k) / float(steps)))
	return out


## Arc length along the drive where its road part starts.
func _road_offset(arr: Dictionary) -> float:
	var route: Array = arr.get("route", [])
	var rr: Array = arr.get("road", [0, 0])
	var L := 0.0
	for i in range(0, mini(int(rr[0]), route.size() - 1)):
		L += Vector2(float(route[i][0]), float(route[i][1])).distance_to(
			Vector2(float(route[i + 1][0]), float(route[i + 1][1])))
	return L


func _road_length(arr: Dictionary) -> float:
	var r := _road_samples(arr)
	var L := 0.0
	for i in r.size() - 1:
		L += r[i].distance_to(r[i + 1])
	return L


func _building_hits(buildings: Array, samples: PackedVector2Array) -> int:
	var boxes: Array = []
	for b in buildings:
		var poly: PackedVector2Array = (b as Dictionary).get("points", PackedVector2Array())
		if poly.size() < 3:
			continue
		var r := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			r = r.expand(p)
		boxes.append([r, poly])
	var hits := 0
	for p in samples:
		for bx in boxes:
			if (bx[0] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, bx[1]):
				hits += 1
				break
	return hits


## The van is looked up again for each shot: the props are rebuilt whenever the
## ground moves under them (a channel re-carve once the river areas are solved).
func _shot(main: Node, player: Node3D, vprop: Node3D, label: String) -> void:
	if vprop == null or not is_instance_valid(vprop) or player == null:
		return
	var tree := main.get_tree()
	var at := vprop.global_position
	player.global_position = at + Vector3(14.0, 2.0, 14.0)
	var cam := main.get_viewport().get_camera_3d()
	if cam != null:
		cam.look_at(at + Vector3(0, 1.0, 0), Vector3.UP)
	await _frames(tree, 8)
	var img := main.get_viewport().get_texture().get_image()
	if img != null:
		img.save_png("%s/%s.png" % [_dir, label])


func _finish(main: Node, loader: Node, ids: Array) -> Dictionary:
	main.set("time_scale", 0.0)
	var rec: Variant = loader.call("drive_yield_recorder")
	if rec != null:
		(rec as DriveYieldRecorder).test_obstacles = []
	loader.call("clear_vehicle_arrivals")
	loader.call("clear_vehicle_departures")
	for id in ids:
		if not str(id).is_empty():
			loader.call("delete_prop_by_id", str(id))
	return {"ok": _fails.is_empty(), "fails": _fails}
