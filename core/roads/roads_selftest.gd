extends SceneTree

## Roads for vehicles (F-041 P7): RoadRules, RoadGraph, RoadRouter,
## RoadLanes, RoadRoutes, DriveYields and VehicleDrive's routed plans.
## Offline; --import first:
##   Godot.exe --headless --path . --script core/roads/roads_selftest.gd

const EXPECTED_CHECKS := 121

var _checks := 0
var _fails := 0


func _check(what: String, ok: bool, note: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		push_error("FAIL: %s %s" % [what, note])


func _initialize() -> void:
	_test_rules()
	_test_topology()
	_test_access()
	_test_oneway()
	_test_router()
	_test_clip()
	_test_festival()
	_test_cache()
	_test_pick()
	_test_lanes()
	_test_routes()
	_test_yields()
	_test_plans()
	_test_parking_rules()
	_test_parking_runs()
	_test_parking_allocate()
	_test_dropoff()
	_test_dropoff_plan()
	_test_open_ground()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a runtime error aborted a test?)" % [_checks, EXPECTED_CHECKS])
	print("ROADS SELFTEST %s  (%s)" % ["PASS" if _fails == 0 else "FAIL",
		"%d checks" % _checks if _fails == 0 else "%d of %d checks failed" % [_fails, _checks]])
	quit(1 if _fails > 0 else 0)


func _way(pts: Array, tags: Dictionary = {"highway": "residential"}) -> Dictionary:
	var pv := PackedVector2Array()
	for p in pts:
		pv.append(p)
	return {"points": pv, "tags": tags, "half_width_m": TerrainRoadFlatten.highway_half_width(tags)}


## A 3 × 3 grid of residential streets 100 m apart, sharing their crossings.
func _grid(extra: Array = []) -> Array:
	var roads: Array = []
	for k in 3:
		var y := 100.0 * k
		roads.append(_way([Vector2(0, y), Vector2(100, y), Vector2(200, y)]))
		roads.append(_way([Vector2(y, 0), Vector2(y, 100), Vector2(y, 200)]))
	roads.append_array(extra)
	return roads


func _test_rules() -> void:
	_check("maxspeed: 50", is_equal_approx(RoadRules.parse_maxspeed("50"), 50.0 / 3.6))
	_check("maxspeed: 30 mph", is_equal_approx(RoadRules.parse_maxspeed("30 mph"), 30.0 * 1.609344 / 3.6))
	_check("maxspeed: DE:zone20", is_equal_approx(RoadRules.parse_maxspeed("DE:zone20"), 20.0 / 3.6))
	_check("maxspeed: DE:zone:30", is_equal_approx(RoadRules.parse_maxspeed("DE:zone:30"), 30.0 / 3.6))
	_check("maxspeed: DE:urban", is_equal_approx(RoadRules.parse_maxspeed("DE:urban"), 50.0 / 3.6))
	_check("maxspeed: none is no limit", is_nan(RoadRules.parse_maxspeed("none")))
	_check("maxspeed: walk", is_equal_approx(RoadRules.parse_maxspeed("walk"), 7.0 / 3.6))
	_check("speed: by class with no tag", is_equal_approx(RoadRules.speed_ms({"highway": "residential"}),
		30.0 / 3.6))
	_check("speed: a limit lowers it", is_equal_approx(
		RoadRules.speed_ms({"highway": "primary", "maxspeed": "30"}), 30.0 / 3.6))
	_check("speed: a limit never raises it", is_equal_approx(
		RoadRules.speed_ms({"highway": "residential", "maxspeed": "100"}), 30.0 / 3.6))
	_check("side: Berlin drives on the right", not RoadRules.drives_left(52.516, 13.377))
	_check("side: London on the left", RoadRules.drives_left(51.5, -0.12))
	_check("side: Sydney on the left", RoadRules.drives_left(-33.87, 151.2))
	_check("side: New York on the right", not RoadRules.drives_left(40.7, -74.0))


func _test_topology() -> void:
	var g := RoadGraph.build(_grid())
	_check("topology: 9 crossings share nodes", g.node_count() == 9, str(g.node_count()))
	_check("topology: 12 street edges", g.edge_count() == 12, str(g.edge_count()))
	_check("topology: the middle crossing has four", g.degree(g.node_at(Vector2(100, 100))) == 4)
	var bridge := _way([Vector2(50, -50), Vector2(50, 250)], {"highway": "residential", "bridge": "yes"})
	var g2 := RoadGraph.build(_grid([bridge]))
	_check("topology: a bridge with no shared vertex is not joined",
		g2.node_count() == 11 and g2.degree(g2.node_at(Vector2(50, -50))) == 1
		and g2.node_at(Vector2(50, 0)) == -1)


func _test_access() -> void:
	var ways := [_way([Vector2(0, 0), Vector2(50, 0)], {"highway": "footway"}),
		_way([Vector2(0, 10), Vector2(50, 10)], {"highway": "residential", "tunnel": "yes"}),
		_way([Vector2(0, 20), Vector2(50, 20)], {"highway": "service", "access": "private"}),
		_way([Vector2(0, 30), Vector2(50, 30)], {"highway": "residential", "motor_vehicle": "destination"}),
		_way([Vector2(0, 40), Vector2(50, 40)], {"highway": "service", "access": "no", "motor_vehicle": "yes"})]
	var g := RoadGraph.build(ways)
	_check("access: footway, tunnel, private left out; destination and motor_vehicle=yes kept",
		g.edge_count() == 2, str(g.edge_count()))
	var e_dest := g.nearest_edge(Vector2(25, 30), 1.0)
	_check("access: destination-only costs three times", not e_dest.is_empty()
		and is_equal_approx(float(g.e_mul[int(e_dest["e"])]),
			RoadRules.penalty("residential") * RoadRules.DESTINATION_COST))
	var gf := RoadGraph.build(ways, {"mode": "foot"})
	_check("access: on foot the footway is walked", gf.nearest_edge(Vector2(25, 0), 1.0).size() > 0)


func _test_oneway() -> void:
	var g := RoadGraph.build([_way([Vector2(0, 0), Vector2(100, 0)], {"highway": "residential", "oneway": "yes"}),
		_way([Vector2(0, 50), Vector2(100, 50)], {"highway": "residential", "oneway": "-1"}),
		_way([Vector2(0, 90), Vector2(100, 90)], {"highway": "primary", "junction": "roundabout"})])
	var a := g.node_at(Vector2(0, 0))
	var b := g.node_at(Vector2(100, 0))
	_check("oneway: yes allows the way's direction", RoadRouter.route(g, a, b)["ok"])
	_check("oneway: yes refuses the other", not RoadRouter.route(g, b, a)["ok"])
	var c := g.node_at(Vector2(0, 50))
	var d := g.node_at(Vector2(100, 50))
	_check("oneway: -1 is reversed", RoadRouter.route(g, d, c)["ok"] and not RoadRouter.route(g, c, d)["ok"])
	_check("oneway: a roundabout is one way", not RoadRouter.route(g, g.node_at(Vector2(100, 90)),
		g.node_at(Vector2(0, 90)))["ok"])


func _test_router() -> void:
	var g := RoadGraph.build(_grid())
	var r := RoadRouter.route(g, g.node_at(Vector2(0, 0)), g.node_at(Vector2(200, 200)))
	_check("router: shortest across the grid is 400 m", r["ok"] and is_equal_approx(float(r["length_m"]), 400.0),
		str(r["length_m"]))
	# A primary road round the outside, 600 m, beats residential short cuts
	# only when it is quicker: make the direct line slower than the detour.
	var roads := [_way([Vector2(0, 0), Vector2(300, 0)], {"highway": "living_street"}),
		_way([Vector2(0, 0), Vector2(0, 100), Vector2(300, 100), Vector2(300, 0)], {"highway": "primary"})]
	var g2 := RoadGraph.build(roads)
	var r2 := RoadRouter.route(g2, g2.node_at(Vector2(0, 0)), g2.node_at(Vector2(300, 0)))
	_check("router: travel time, not distance (the primary round beats a living street)",
		is_equal_approx(float(r2["length_m"]), 500.0), str(r2["length_m"]))
	var direct := g.nearest_edge(Vector2(50, 0), 1.0)
	var blocked := {int(direct["e"]): true}
	var r3 := RoadRouter.route(g, g.node_at(Vector2(0, 0)), g.node_at(Vector2(100, 0)), blocked)
	_check("router: a blocked edge is driven round", r3["ok"] and float(r3["length_m"]) > 100.0)
	var t0 := Time.get_ticks_usec()
	var big := _big_grid(40)
	var rb := RoadRouter.route(big, big.node_at(Vector2(0, 0)), big.node_at(Vector2(39 * 30, 39 * 30)))
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var t1 := Time.get_ticks_usec()
	rb = RoadRouter.route(big, big.node_at(Vector2(0, 0)), big.node_at(Vector2(39 * 30, 39 * 30)))
	var ms_route := float(Time.get_ticks_usec() - t1) / 1000.0
	print("  roads: 1600-node grid built + routed in %.1f ms, the route alone %.2f ms" % [ms, ms_route])
	_check("router: a 1600-node route under 20 ms headless", rb["ok"] and ms_route < 20.0, "%.2f ms" % ms_route)


func _big_grid(n: int) -> RoadGraph:
	var roads: Array = []
	for k in n:
		var row: Array = []
		var col: Array = []
		for j in n:
			row.append(Vector2(30.0 * j, 30.0 * k))
			col.append(Vector2(30.0 * k, 30.0 * j))
		roads.append(_way(row))
		roads.append(_way(col))
	return RoadGraph.build(roads)


func _test_clip() -> void:
	var g := RoadGraph.build(_grid(), {"centre": Vector2(100, 100), "half": 60.0})
	var all_in := true
	for p in g.nodes:
		if p.x < 39.99 or p.x > 160.01 or p.y < 39.99 or p.y > 160.01:
			all_in = false
	_check("clip: every node inside the region", all_in)
	_check("clip: the cut ends are boundary nodes", g.boundary.size() == 4 and
		g.boundary.has(g.node_at(Vector2(40, 100))), str(g.boundary))


func _test_festival() -> void:
	var fest := {"points": PackedVector2Array([Vector2(100, 160), Vector2(100, 110)]),
		"half_width_m": 3.0, "tags": {"highway": "festival"}}
	var base := RoadGraph.build([_way([Vector2(0, 100), Vector2(200, 100)])])
	var g := base.with_festival([fest])
	var end_n := g.node_at(Vector2(100, 110))
	_check("festival: the free end is snapped to the road (10 m)", g.degree(end_n) == 2,
		str(g.degree(end_n)))
	_check("festival: driven from the road", RoadRouter.route(g, g.node_at(Vector2(0, 100)),
		g.node_at(Vector2(100, 160)))["ok"])
	_check("festival: the OSM graph is left as it was", base.edge_count() == 1)
	var far := {"points": PackedVector2Array([Vector2(100, 200), Vector2(100, 140)]),
		"half_width_m": 3.0, "tags": {"highway": "festival"}}
	_check("festival: an end 40 m off is not snapped",
		base.with_festival([far]).degree(base.with_festival([far]).node_at(Vector2(100, 140))) == 1)


func _test_cache() -> void:
	var roads := _grid()
	var g := RoadGraph.build(roads, {"centre": Vector2(100, 100), "half": 500.0})
	var g2 := RoadGraph.from_dict(JSON.parse_string(JSON.stringify(g.to_dict())))
	_check("cache: round trip keeps nodes and edges", g2 != null and g2.node_count() == g.node_count()
		and g2.edge_count() == g.edge_count())
	var a := RoadRouter.route(g, 0, g.node_count() - 1)
	var b := RoadRouter.route(g2, 0, g2.node_count() - 1)
	_check("cache: the same route after the round trip", is_equal_approx(float(a["length_m"]), float(b["length_m"])))
	var more := roads.duplicate()
	more.append(_way([Vector2(0, 300), Vector2(100, 300)]))
	_check("cache: the signature follows the payload",
		RoadGraph.payload_signature(roads) != RoadGraph.payload_signature(more)
		and RoadGraph.payload_signature(roads) == RoadGraph.payload_signature(roads.duplicate(true)))
	_check("cache: an old version is refused", RoadGraph.from_dict({"v": 999}) == null)


## A 1 km street with a junction every 50 m, a primary at the far end.
func _line_graph() -> RoadGraph:
	var pts: Array = []
	for i in 21:
		pts.append(Vector2(50.0 * i, 0.0))
	var roads: Array = [_way(pts)]
	for i in range(1, 20):
		roads.append(_way([Vector2(50.0 * i, 0.0), Vector2(50.0 * i, 40.0)],
			{"highway": "primary" if i == 9 else "service"}))
	return RoadGraph.build(roads)


func _test_pick() -> void:
	var g := _line_graph()
	var tgt := g.node_at(Vector2(0, 0))
	var s := RoadRouter.pick_start(g, tgt, "site")
	var m := RoadRouter.driving_metres(g, tgt, true)
	_check("pick: the start is 300-600 m of driving away", s >= 0 and m[s] >= 300.0 and m[s] <= 600.0,
		str(m[s]) if s >= 0 else "none")
	_check("pick: on the biggest road there", g.node_rank(s) == RoadRules.rank("primary"))
	_check("pick: the same answer every time", RoadRouter.pick_start(g, tgt, "site") == s)
	var hide := func(p: Vector2) -> bool: return p.distance_to(g.nodes[s]) < 1.0
	var s2 := RoadRouter.pick_start(g, tgt, "site", hide)
	_check("pick: a node the camera sees is passed over", s2 >= 0 and s2 != s)


func _test_lanes() -> void:
	_check("lanes: a two-way street keeps half a lane in", is_equal_approx(RoadLanes.lane_offset(4.0, 1, false), 2.0))
	_check("lanes: a one-lane one-way keeps the middle", is_equal_approx(RoadLanes.lane_offset(4.0, 1, true), 0.0))
	_check("lanes: a two-lane one-way keeps the right lane", is_equal_approx(RoadLanes.lane_offset(4.0, 2, true), 2.0))
	var poly := {"pts": PackedVector2Array([Vector2(0, 0), Vector2(100, 0)]),
		"half": PackedFloat32Array([4.0]), "lanes": PackedInt32Array([1]), "ow": PackedInt32Array([0]),
		"speed": PackedFloat32Array([8.0])}
	var right := RoadLanes.drive_line(poly, false)
	var left := RoadLanes.drive_line(poly, true)
	_check("lanes: driving east on the right is south of the middle (+Z)",
		(right["pts"] as PackedVector2Array)[5].y > 1.9)
	_check("lanes: on the left it is north", (left["pts"] as PackedVector2Array)[5].y < -1.9)
	var corner := {"pts": PackedVector2Array([Vector2(0, 0), Vector2(100, 0), Vector2(100, 100)]),
		"half": PackedFloat32Array([4.0, 4.0]), "lanes": PackedInt32Array([1, 1]),
		"ow": PackedInt32Array([0, 0]), "speed": PackedFloat32Array([8.0, 8.0])}
	var dl := RoadLanes.drive_line(corner, false)
	var vs: PackedFloat32Array = dl["v"]
	var vmin := 1e9
	for v in vs:
		vmin = minf(vmin, v)
	# A right turn toward the kerb: clearance 4 - 2 = 2 m (+1 m margin), 90°.
	var r := (2.0 + RoadLanes.KERB_MARGIN_M) / (1.0 - cos(PI / 4.0))
	_check("lanes: through a corner, v = sqrt(a r)", is_equal_approx(vmin, sqrt(RoadLanes.CORNER_LAT_MS2 * r)),
		"%.2f vs %.2f" % [vmin, sqrt(RoadLanes.CORNER_LAT_MS2 * r)])
	var pts: PackedVector2Array = dl["pts"]
	var max_gap := 0.0
	for i in pts.size() - 1:
		max_gap = maxf(max_gap, pts[i].distance_to(pts[i + 1]))
	_check("lanes: sampled every 2 m or less", max_gap <= RoadLanes.SAMPLE_M + 0.01, str(max_gap))
	# The inside corner's kerbs are y = 4 and x = 96: the arc may cut the
	# pavement (KERB_MARGIN_M) but never the block behind it.
	var into_block := 0
	for p in pts:
		if p.x < 96.0 - RoadLanes.KERB_MARGIN_M - 0.1 and p.y > 4.0 + RoadLanes.KERB_MARGIN_M + 0.1:
			into_block += 1
	_check("lanes: the turn never cuts into the block inside the corner", into_block == 0, str(into_block))
	var left_turn := RoadLanes.drive_line({"pts": PackedVector2Array([Vector2(0, 0), Vector2(100, 0),
		Vector2(100, -100)]), "half": PackedFloat32Array([4.0, 4.0]), "lanes": PackedInt32Array([1, 1]),
		"ow": PackedInt32Array([0, 0]), "speed": PackedFloat32Array([8.0, 8.0])}, false)
	var vmin2 := 1e9
	for v in left_turn["v"] as PackedFloat32Array:
		vmin2 = minf(vmin2, v)
	_check("lanes: a turn across the other lane is wider (faster)", vmin2 > vmin + 0.5,
		"%.2f vs %.2f" % [vmin2, vmin])


func _test_routes() -> void:
	var g := _line_graph()
	var park := Vector2(-30, 10)
	var arr := RoadRoutes.arrival(g, park, 90.0, 100.0, {"salt": "site"})
	_check("routes: an arrival along the roads", str(arr.get("via", "")) == "roads"
		and (arr["route"] as Array).size() == (arr["route_v"] as Array).size())
	var last: Array = (arr["route"] as Array)[(arr["route"] as Array).size() - 1]
	_check("routes: it ends in the spot", Vector2(float(last[0]), float(last[1])).distance_to(park) < 0.05)
	var pl := VehicleDrive.plan(arr)
	_check("routes: VehicleDrive plays it (300+ m)", float(pl["length"]) > 300.0, str(pl["length"]))
	_check("routes: driven on the right (westbound keeps to the north side, -Z)",
		_mean_y(arr, -400.0, -50.0) < -1.0, str(_mean_y(arr, -400.0, -50.0)))
	_check("routes: no road near, no routed drive", RoadRoutes.arrival(g, Vector2(5000, 5000), 0.0, 0.0).is_empty())
	var dep := RoadRoutes.departure(g, park, 90.0, 120.0, {"salt": "site"})
	var first: Array = (dep["route"] as Array)[0]
	_check("routes: a departure leaves from the spot", bool(dep.get("out", false))
		and Vector2(float(first[0]), float(first[1])).distance_to(park) < 0.05)
	var gate := {"placed": true, "pos": Vector2(20, 20), "entry": Vector2(20, 8), "yaw_deg": 0.0}
	var ag := RoadRoutes.arrival(g, park, 90.0, 100.0, {"salt": "site", "gate": gate})
	var through := false
	for p in ag["route"]:
		if Vector2(float(p[0]), float(p[1])).distance_to(Vector2(20, 20)) < 0.05:
			through = true
	_check("routes: through a placed gate", through)


## The mean y of a drive's samples with x in (lo, hi] metres along -x.
func _mean_y(arr: Dictionary, lo: float, hi: float) -> float:
	var sum := 0.0
	var n := 0
	for p in arr["route"]:
		var x := -float(p[0])
		# The main street only (not the side street the drive may start on).
		if x > lo and x <= hi and absf(float(p[1])) < 10.0:
			sum += float(p[1])
			n += 1
	return sum / maxf(float(n), 1.0) if n > 0 else 0.0


func _test_yields() -> void:
	var pts := PackedVector2Array([Vector2(0, 0), Vector2(100, 0)])
	var s := PackedFloat64Array([0.0, 100.0])
	_check("yields: someone in the lane ahead", is_equal_approx(DriveYields.first_block(pts, s, 10.0, 30.0, 1.5,
		[Vector2(30, 0.5)]), 30.0))
	_check("yields: someone on the pavement is not in the way",
		DriveYields.first_block(pts, s, 10.0, 30.0, 1.5, [Vector2(30, 4.0)]) < 0.0)
	_check("yields: someone behind is not in the way",
		DriveYields.first_block(pts, s, 50.0, 30.0, 1.5, [Vector2(30, 0.0)]) < 0.0)
	var ss := DriveYields.stop_s(10.0, 6.0, 15.0, 0.6)
	_check("yields: no sooner than it can brake to", is_equal_approx(ss, 10.0 + 36.0 / 1.2))
	_check("yields: never in the creep at the end", not DriveYields.may_stop([], 95.0, 100.0, false))
	var y := DriveYields.add([], 40.0, 10.0)
	y = DriveYields.extend_last(y, 10.0 + 30.0 / 3600.0)
	_check("yields: a hold grows while blocked", is_equal_approx(float(y[0][2]) - 10.0, 30.0 / 3600.0))
	y = DriveYields.extend_last(y, 11.0)
	_check("yields: never past the longest hold", is_equal_approx(float(y[0][2]) - 10.0, DriveYields.MAX_HOLD_H))
	_check("yields: clean sorts and drops junk",
		DriveYields.clean([[50.0, 1.0, 2.0], "x", [20.0, 1.0, 0.5]]) == [[20.0, 1.0, 1.0], [50.0, 1.0, 2.0]])


func _straight(start_h: float, yl: Array = []) -> Dictionary:
	var route: Array = []
	var rv: Array = []
	for i in 21:
		route.append([10.0 * i, 0.0])
		rv.append(8.0)
	var a := {"start_h": start_h, "route": route, "route_v": rv, "park": [200.0, 0.0, -90.0], "via": "roads"}
	if not yl.is_empty():
		a["yields"] = yl
	return a


func _test_plans() -> void:
	var a := _straight(10.0)
	var base := VehicleDrive.duration_h(a)
	var hold := 25.0 / 3600.0
	var at := VehicleDrive.hour_at_s(a, 80.0)
	var b := _straight(10.0, [[80.0, at, at + hold]])
	var dur_b := VehicleDrive.duration_h(b)
	_check("plans: the stop's hold is added to the drive", dur_b > base + hold * 0.99, "%.5f %.5f" % [dur_b, base])
	var reach := VehicleDrive.hour_at_s(b, 80.0)
	var p1 := VehicleDrive.pose_at(b, reach + 1.0 / 3600.0)
	var p2 := VehicleDrive.pose_at(b, reach + hold - 1.0 / 3600.0)
	_check("plans: it stands at the stop for the hold", (p1["pos"] as Vector2).distance_to(Vector2(80, 0)) < 0.05
		and (p2["pos"] as Vector2).distance_to(Vector2(80, 0)) < 0.05 and float(p1["speed"]) < 0.01)
	var last_s := -1.0
	var mono := true
	var h := 10.0
	while h < 10.0 + dur_b:
		var ps := float(VehicleDrive.pose_at(b, h)["s"])
		if ps < last_s - 1e-6:
			mono = false
		last_s = ps
		h += 1.0 / 3600.0
	_check("plans: never goes backwards", mono)
	var h10 := VehicleDrive.hour_at_s(a, 10.0)
	_check("plans: before braking it is where it was without the stop",
		(VehicleDrive.pose_at(b, h10)["pos"] as Vector2).distance_to(VehicleDrive.pose_at(a, h10)["pos"]) < 0.05)
	_check("plans: a pure function of the clock", VehicleDrive.pose_at(b, 10.01) == VehicleDrive.pose_at(b, 10.01))
	_check("plans: the plan is the same for an equal record",
		VehicleDrive.plan(b)["t"] == VehicleDrive.plan(b.duplicate(true))["t"])
	var legacy := VehicleDrive.make(Vector2(0, 50), Vector2(100, 0), 90.0, 5.0)
	var with_empty := legacy.duplicate(true)
	with_empty["yields"] = []
	_check("plans: an old record plans as before (no stops = no change)",
		VehicleDrive.plan(legacy)["t"] == VehicleDrive.plan(with_empty)["t"]
		and not legacy.has("route_v"))
	_check("plans: a routed drive keeps the road's speed (8 m/s, not 6)",
		_peak(VehicleDrive.plan(a)) > VehicleDrive.CRUISE_MS + 0.5, str(_peak(VehicleDrive.plan(a))))
	_check("plans: park_h includes the hold", is_equal_approx(VehicleDrive.park_h(b) - VehicleDrive.park_h(a),
		dur_b - base))


func _peak(pl: Dictionary) -> float:
	var m := 0.0
	for v in pl["v"] as PackedFloat32Array:
		m = maxf(m, v)
	return m


# --- street parking (F-041 P8) ----------------------------------------------------

func _g(roads: Array, left: bool = false) -> RoadGraph:
	return RoadGraph.build(roads, {"mode": "car"})


func _test_parking_rules() -> void:
	var r := StreetParking.side_rule({"parking:both": "lane"}, "right")
	_check("parking: both=lane is a slot", str(r["state"]) == "ok" and str(r["orient"]) == "parallel")
	_check("parking: a side wins over both", str(StreetParking.side_rule(
		{"parking:both": "lane", "parking:left": "no"}, "left")["state"]) == "ban")
	_check("parking: no is a ban", str(StreetParking.side_rule({"parking:both": "no"}, "left")["state"]) == "ban")
	_check("parking: a way's no_stopping bans both sides", str(StreetParking.side_rule(
		{"parking:both": "lane", "restriction": "no_stopping"}, "right")["state"]) == "ban")
	_check("parking: a side's no_parking restriction bans it", str(StreetParking.side_rule(
		{"parking:right": "lane", "parking:right:restriction": "no_parking"}, "right")["state"]) == "ban")
	_check("parking: a taxi lane (access=no) is not ours", str(StreetParking.side_rule(
		{"parking:right": "lane", "parking:right:access": "no", "parking:right:taxi": "designated"}, "right")["state"]) == "ban")
	_check("parking: the old scheme's parallel lane", str(StreetParking.side_rule(
		{"parking:lane:right": "parallel"}, "right")["state"]) == "ok")
	_check("parking: the old scheme's no_stopping condition", str(StreetParking.side_rule(
		{"parking:lane:both": "parallel", "parking:condition:both": "no_stopping"}, "left")["state"]) == "ban")
	_check("parking: untagged says nothing", str(StreetParking.side_rule({}, "left")["state"]) == "none")
	_check("parking: orientation read", str(StreetParking.side_rule(
		{"parking:left": "street_side", "parking:left:orientation": "perpendicular"}, "left")["orient"]) == "perpendicular")


func _test_parking_runs() -> void:
	# One residential street, west to east, 200 m, no junctions.
	var g := _g([_way([Vector2(0, 0), Vector2(200, 0)])])
	var runs := StreetParking.runs(g, Vector2(100, 0), 500.0)
	_check("runs: an untagged residential street gives a kerb each side", runs.size() == 2
		and str((runs[0] as Dictionary)["kind"]) == "kerb", str(runs.size()))
	var right := {}
	var left := {}
	for r in runs:
		if int((r as Dictionary)["side"]) == 1:
			right = r
		else:
			left = r
	_check("runs: the right kerb faces along the street (right-hand traffic)",
		(right["dir"] as Vector2).dot(Vector2(1, 0)) > 0.99 and (left["dir"] as Vector2).dot(Vector2(1, 0)) < -0.99)
	_check("runs: the right kerb is on the right of the way", (right["a"] as Vector2).y > 0.0
		and (left["a"] as Vector2).y < 0.0)
	var lh := StreetParking.runs(g, Vector2(100, 0), 500.0, {"left": true})
	var lh_right := {}
	for r in lh:
		if int((r as Dictionary)["side"]) == 1:
			lh_right = r
	_check("runs: left-hand traffic turns the right kerb round", (lh_right["dir"] as Vector2).dot(Vector2(1, 0)) < -0.99)
	var ow := _g([_way([Vector2(0, 0), Vector2(200, 0)], {"highway": "residential", "oneway": "-1"})])
	var ok_ow := true
	for r in StreetParking.runs(ow, Vector2(100, 0), 500.0):
		if ((r as Dictionary)["dir"] as Vector2).dot(Vector2(-1, 0)) < 0.99:
			ok_ow = false
	_check("runs: a one-way street's both kerbs face its way", ok_ow)
	var pri := _g([_way([Vector2(0, 0), Vector2(200, 0)], {"highway": "primary"})])
	_check("runs: an untagged primary has no kerb parking", StreetParking.runs(pri, Vector2(100, 0), 500.0).is_empty())
	var tagged := _g([_way([Vector2(0, 0), Vector2(200, 0)], {"highway": "primary", "parking:right": "lane",
		"parking:left": "no"})])
	var tr := StreetParking.runs(tagged, Vector2(100, 0), 500.0)
	_check("runs: a tagged primary parks only on its open side", tr.size() == 1
		and int((tr[0] as Dictionary)["side"]) == 1 and str((tr[0] as Dictionary)["kind"]) == "street")
	# A side street joins at x = 100: both halves keep clear of the junction.
	var tj := _g([_way([Vector2(0, 0), Vector2(100, 0), Vector2(200, 0)]), _way([Vector2(100, 0), Vector2(100, 120)])])
	var clear := true
	for r in StreetParking.runs(tj, Vector2(100, 0), 500.0):
		for k in ["a", "b"]:
			if ((r as Dictionary)[k] as Vector2).distance_to(Vector2(100, 0)) < StreetParking.END_CLEAR_M - 0.01:
				clear = false
	_check("runs: kept clear of a junction", clear)


func _test_parking_allocate() -> void:
	var g := _g([_way([Vector2(0, 0), Vector2(200, 0)])])
	var runs := StreetParking.runs(g, Vector2(0, 0), 500.0)
	var site := Vector2(0, 30)
	var walk := func(p: Vector2) -> float: return p.distance_to(site)
	var needs := [{"id": "bus", "len": 12.0, "w": 2.5}, {"id": "truck", "len": 8.0, "w": 2.5},
		{"id": "van", "len": 6.0, "w": 2.1}]
	var a := StreetParking.allocate(runs, needs, walk)
	_check("allocate: every vehicle gets a slot", a.size() == 3, str(a.keys()))
	var rects: Array = []
	for nd in needs:
		var sl: Dictionary = a[str((nd as Dictionary)["id"])]
		rects.append(StreetParking.rect(Vector2(float(sl["pos"][0]), float(sl["pos"][1])),
			VehicleDrive.forward(deg_to_rad(float(sl["yaw_deg"]))), float(nd["len"]), float(nd["w"])))
	var overlap := false
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if not Geometry2D.intersect_polygons(rects[i], rects[j]).is_empty():
				overlap = true
	_check("allocate: no two vehicles on one patch", not overlap)
	_check("allocate: the first gets the slot nearest the site",
		float(a["bus"]["walk_m"]) <= float(a["truck"]["walk_m"]) + 1e-6
		and float(a["bus"]["walk_m"]) < 35.0, str(a["bus"]["walk_m"]))
	_check("allocate: the same answer twice", a == StreetParking.allocate(runs, needs, walk))
	var bld := PackedVector2Array([Vector2(-5, 2), Vector2(30, 2), Vector2(30, 12), Vector2(-5, 12)])
	var b := StreetParking.allocate(runs, [{"id": "bus", "len": 12.0, "w": 2.5}], walk, [bld])
	var bs: Dictionary = b.get("bus", {})
	_check("allocate: never on top of a building", not bs.is_empty() and not StreetParking.blocked(
		StreetParking.rect(Vector2(float(bs["pos"][0]), float(bs["pos"][1])),
		VehicleDrive.forward(deg_to_rad(float(bs["yaw_deg"]))), 12.0, 2.5), [bld]))
	var far := StreetParking.allocate(runs, needs, func(p: Vector2) -> float: return 9999.0)
	_check("allocate: out of walking reach, no slot", far.is_empty())
	var perp := _g([_way([Vector2(0, 0), Vector2(200, 0)], {"highway": "residential",
		"parking:both": "street_side", "parking:both:orientation": "perpendicular"})])
	var pr := StreetParking.allocate(StreetParking.runs(perp, Vector2.ZERO, 500.0, {"kerb": false}),
		[{"id": "truck", "len": 8.0, "w": 2.5}, {"id": "car", "len": 4.5, "w": 1.9}], walk)
	_check("allocate: a perpendicular row takes a car, not a truck", not pr.has("truck") and pr.has("car"))
	# One kerb in two runs (a festival road laid over the OSM road): the
	# second run must not hand out the patch the first one gave away.
	var twice: Array = []
	for r in runs:
		twice.append(r)
		var dup: Dictionary = (r as Dictionary).duplicate()
		dup["id"] = str(dup["id"]) + "_dup"
		twice.append(dup)
	var tw := StreetParking.allocate(twice, needs, walk)
	var rs2: Array = []
	for nd in needs:
		var sl2: Dictionary = tw.get(str((nd as Dictionary)["id"]), {})
		if not sl2.is_empty():
			rs2.append(StreetParking.rect(Vector2(float(sl2["pos"][0]), float(sl2["pos"][1])),
				VehicleDrive.forward(deg_to_rad(float(sl2["yaw_deg"]))), float(nd["len"]), float(nd["w"])))
	var ov2 := false
	for i in rs2.size():
		for j in range(i + 1, rs2.size()):
			if not Geometry2D.intersect_polygons(rs2[i], rs2[j]).is_empty():
				ov2 = true
	_check("allocate: two runs on one kerb never park two vehicles on one patch", rs2.size() == 3 and not ov2,
		str(tw))


func _test_dropoff() -> void:
	var g := _g([_way([Vector2(0, 0), Vector2(200, 0)])])
	var site := Vector2(100, 40)
	var d := StreetParking.dropoff_points(g, site, [12.0, 8.0])
	_check("dropoff: one point per vehicle", d.size() == 2)
	var p0: Vector2 = (d[0] as Dictionary)["pos"]
	var p1: Vector2 = (d[1] as Dictionary)["pos"]
	_check("dropoff: in the lane on the site's side", p0.y > 0.0 and p0.y < 6.0 and absf(p0.x - 100.0) < 12.0,
		str(p0))
	var fwd := VehicleDrive.forward(deg_to_rad(float((d[0] as Dictionary)["yaw_deg"])))
	_check("dropoff: facing the way that puts its kerb toward the site",
		Vector2(-fwd.y, fwd.x).dot(site - p0) > 0.0)
	_check("dropoff: the second stands behind the first, apart", (p0 - p1).dot(fwd) > 10.0 - 0.01)
	_check("reach: no streets = the old way in", StreetParking.site_reachable(null, Vector2.ZERO, 0.0, []))
	var spot := Vector2(100, 40)
	_check("reach: open ground off a street is reachable",
		StreetParking.site_reachable(g, spot, 180.0, []))
	var wall := PackedVector2Array([Vector2(80, 10), Vector2(120, 10), Vector2(120, 20), Vector2(80, 20)])
	_check("reach: a building between the street and the spot is not",
		not StreetParking.site_reachable(g, spot, 180.0, [wall]))


func _test_dropoff_plan() -> void:
	var a := _straight(10.0)
	a["dropoff"] = [80.0, 5.0 / 60.0]
	var w := VehicleDrive.dropoff_window(a)
	_check("dropoff plan: a window as long as the hold", w.size() == 2 and is_equal_approx(w[1] - w[0], 5.0 / 60.0))
	var mid := (w[0] + w[1]) * 0.5
	_check("dropoff plan: standing at the kerb inside it", VehicleDrive.at_dropoff(a, mid)
		and (VehicleDrive.pose_at(a, mid)["pos"] as Vector2).distance_to(Vector2(80, 0)) < 0.05)
	_check("dropoff plan: here before it parks", VehicleDrive.here_h(a) < VehicleDrive.park_h(a) - 5.0 / 60.0 + 1e-6)
	var b := a.duplicate(true)
	b["dropoff"] = [80.0, 15.0 / 60.0]
	_check("dropoff plan: a longer hold parks it later by as much",
		is_equal_approx(VehicleDrive.park_h(b) - VehicleDrive.park_h(a), 10.0 / 60.0))
	var none := _straight(10.0)
	_check("dropoff plan: no drop-off = here when parked", VehicleDrive.here_h(none) == VehicleDrive.park_h(none))
	var first := {"start_h": 1.0, "route": [[0, 0], [50, 0]], "route_v": [8, 4], "park": [50, 0, -90], "road": [0, 1]}
	var on := {"route": [[50, 0], [64, 0], [120, 0]], "route_v": [4, 4, 4]}
	var j := RoadRoutes.with_dropoff(first, on, Vector2(120, 0), -90.0, 0.1)
	_check("dropoff join: one route on to the slot", (j["route"] as Array).size() == 4
		and (j["route_v"] as Array).size() == 4 and float(j["park"][0]) == 120.0)
	_check("dropoff join: the stop is where the first part ended", is_equal_approx(float(j["dropoff"][0]), 50.0))


func _test_open_ground() -> void:
	var tmpl := FirstArrivalKit.template()
	var rect := ArrivalWorldRules.layout_rect(tmpl)
	_check("open ground: the layout box holds the structure and the spaces",
		rect.has_point(Vector2(0, -44)) and rect.has_point(Vector2(-14, 8)) and rect.has_point(Vector2(-2, 18)))
	var c := Vector2(500, 500)
	_check("open ground: a clear marker stays", ArrivalWorldRules.open_centre(c, rect, []) == c)
	var house := PackedVector2Array([c + Vector2(-10, -10), c + Vector2(10, -10), c + Vector2(10, 10), c + Vector2(-10, 10)])
	var moved := ArrivalWorldRules.open_centre(c, rect, [house])
	_check("open ground: off a building onto the nearest clear patch", moved.is_finite()
		and moved != c and moved.distance_to(c) < 120.0, str(moved))
	var all_built := PackedVector2Array([Vector2(-2000, -2000), Vector2(3000, -2000), Vector2(3000, 3000), Vector2(-2000, 3000)])
	_check("open ground: nowhere clear = INF", not ArrivalWorldRules.open_centre(c, rect, [all_built]).is_finite())
	var many: Array = []
	for i in 50:
		many.append(PackedVector2Array([Vector2(i, 0), Vector2(i + 1, 0), Vector2(i + 1, 1)]))
	_check("urban: fifty houses near the centre", ArrivalWorldRules.is_urban(Vector2.ZERO, many)
		and not ArrivalWorldRules.is_urban(Vector2(5000, 0), many))
