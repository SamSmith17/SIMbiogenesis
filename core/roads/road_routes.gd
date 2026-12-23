class_name RoadRoutes
extends RefCounted

## A vehicle's drive along the roads, as a record VehicleDrive plays (F-041
## P7). Pure over a RoadGraph.
##
## In: the vehicle appears on a road a few blocks of driving away
## (RoadRouter.pick_start; the whole convoy shares one start), follows the
## quickest roads to the road node nearest its way in (outside a placed gate,
## else the approach to its spot), keeping to its lane with rounded corners
## (RoadLanes), then through the gate and in to the spot as before.
## Out: from the spot to the nearest road node, then along the roads to a node
## a few blocks away, where it is gone.
##
## The record: {start_h, route [[x, z]…], route_v [m/s per point], park,
## via: "roads", out?}. {} when the site has no drivable road within
## ACCESS_M, and the caller keeps the old gate route.

const ACCESS_M := 300.0
## Off the road: through a gate and into the spot.
const TAIL_MS := 4.0
## Points closer than this to the line through their neighbours are dropped
## (speed equal), so a record is a few dozen points, not hundreds.
const SIMPLIFY_M := 0.05


## The road node a vehicle leaves the roads at for this spot: nearest the
## way in. -1 when no road is within ACCESS_M.
static func access_node(g: RoadGraph, park_xz: Vector2, park_yaw_deg: float, gate: Dictionary) -> int:
	if g == null or g.node_count() == 0:
		return -1
	var at := way_in(park_xz, park_yaw_deg, gate)
	return g.nearest_node(at, ACCESS_M, func(n: int) -> bool: return g.degree(n) > 0)


static func way_in(park_xz: Vector2, park_yaw_deg: float, gate: Dictionary) -> Vector2:
	if bool(gate.get("placed", false)):
		return gate.get("entry", gate.get("pos", park_xz))
	return VehicleDrive.approach_point(park_xz, park_yaw_deg)


## The convoy's shared start: a node a few blocks of driving from `access`.
static func convoy_start(g: RoadGraph, access: int, salt: String, visible: Callable = Callable(),
		blocked: Dictionary = {}) -> int:
	return RoadRouter.pick_start(g, access, salt, visible, RoadRouter.MIN_M, RoadRouter.MAX_M, blocked)


## The arrival record, or {}. opts: gate (site_gate()), left (bool), start
## (node id; else picked from `salt`), salt, visible, blocked.
static func arrival(g: RoadGraph, park_xz: Vector2, park_yaw_deg: float, start_h: float,
		opts: Dictionary = {}) -> Dictionary:
	var gate: Dictionary = opts.get("gate", {})
	var acc := access_node(g, park_xz, park_yaw_deg, gate)
	if acc < 0:
		return {}
	var blocked: Dictionary = opts.get("blocked", {})
	var st := int(opts.get("start", -1))
	if st < 0:
		st = convoy_start(g, acc, str(opts.get("salt", "")), opts.get("visible", Callable()), blocked)
	if st < 0 or st == acc:
		return {}
	var r := RoadRouter.route(g, st, acc, blocked)
	if not bool(r["ok"]):
		return {}
	var dl := RoadLanes.drive_line(RoadRouter.path_polyline(g, r), bool(opts.get("left", false)))
	var pts: PackedVector2Array = dl["pts"]
	var vs: PackedFloat32Array = dl["v"]
	var road_end := pts.size() - 1
	var must := PackedInt32Array()
	var tail: Array = []
	if bool(gate.get("placed", false)):
		tail.append(gate.get("entry", gate.get("pos")))
		tail.append(gate.get("pos"))
	var appr := VehicleDrive.approach_point(park_xz, park_yaw_deg)
	tail.append(appr)
	tail.append(park_xz)
	for p in tail:
		var q: Vector2 = p
		if pts.size() > 0 and pts[pts.size() - 1].distance_to(q) < 1.0:
			continue
		pts.append(q)
		vs.append(TAIL_MS)
		must.append(pts.size() - 1)
	var rec := _record(pts, vs, 0, road_end, must)
	var br := bridges_on(g, r, rec["route"])
	if not br.is_empty():
		rec["bridge"] = br
	rec["start_h"] = start_h
	rec["park"] = [park_xz.x, park_xz.y, park_yaw_deg]
	rec["via"] = "roads"
	return rec


## The departure record, or {}. opts as arrival, but `end` instead of start.
static func departure(g: RoadGraph, park_xz: Vector2, park_yaw_deg: float, start_h: float,
		opts: Dictionary = {}) -> Dictionary:
	var gate: Dictionary = opts.get("gate", {})
	var placed := bool(gate.get("placed", false))
	var ex := VehicleDrive.exit_point(park_xz, park_yaw_deg)
	var from_pt: Vector2 = gate.get("entry", gate.get("pos")) if placed else ex
	if g == null or g.node_count() == 0:
		return {}
	var acc := g.nearest_node(from_pt, ACCESS_M, func(n: int) -> bool: return g.degree(n) > 0)
	if acc < 0:
		return {}
	var blocked: Dictionary = opts.get("blocked", {})
	var en := int(opts.get("end", -1))
	if en < 0:
		en = RoadRouter.pick_end(g, acc, str(opts.get("salt", "")), opts.get("visible", Callable()),
			RoadRouter.MIN_M, RoadRouter.MAX_M, blocked)
	if en < 0 or en == acc:
		return {}
	var r := RoadRouter.route(g, acc, en, blocked)
	if not bool(r["ok"]):
		return {}
	var dl := RoadLanes.drive_line(RoadRouter.path_polyline(g, r), bool(opts.get("left", false)))
	var pts := PackedVector2Array([park_xz, ex])
	var vs := PackedFloat32Array([TAIL_MS, TAIL_MS])
	var must := PackedInt32Array([1])
	if placed:
		pts.append(gate.get("pos"))
		vs.append(TAIL_MS)
		pts.append(gate.get("entry", gate.get("pos")))
		vs.append(TAIL_MS)
		must.append_array(PackedInt32Array([2, 3]))
	var dp: PackedVector2Array = dl["pts"]
	var dv: PackedFloat32Array = dl["v"]
	var road_start := pts.size()
	for i in dp.size():
		if pts[pts.size() - 1].distance_to(dp[i]) < 1.0:
			continue
		pts.append(dp[i])
		vs.append(dv[i])
	var rec := _record(pts, vs, mini(road_start, pts.size() - 1), pts.size() - 1, must)
	var br := bridges_on(g, r, rec["route"])
	if not br.is_empty():
		rec["bridge"] = br
	rec["start_h"] = start_h
	rec["park"] = [park_xz.x, park_xz.y, park_yaw_deg]
	rec["out"] = true
	rec["via"] = "roads"
	return rec


## On from where a vehicle stands (a drop-off at the kerb) to its slot along
## the roads: forward out of the stop, the quickest way to the slot's
## approach, then in. {route, route_v} (the first point is `from_xz`), or {}.
static func onward(g: RoadGraph, from_xz: Vector2, from_yaw_deg: float, to_xz: Vector2,
		to_yaw_deg: float, opts: Dictionary = {}) -> Dictionary:
	if g == null or g.node_count() == 0:
		return {}
	var blocked: Dictionary = opts.get("blocked", {})
	var ex := VehicleDrive.exit_point(from_xz, from_yaw_deg)
	var appr := VehicleDrive.approach_point(to_xz, to_yaw_deg)
	var deg := func(n: int) -> bool: return g.degree(n) > 0
	var na := g.nearest_node(ex, ACCESS_M, deg)
	var nb := g.nearest_node(appr, ACCESS_M, deg)
	var pts := PackedVector2Array([from_xz, ex])
	var vs := PackedFloat32Array([TAIL_MS, TAIL_MS])
	var r := {}
	if na >= 0 and nb >= 0 and na != nb:
		r = RoadRouter.route(g, na, nb, blocked)
		if bool(r["ok"]):
			var dl := RoadLanes.drive_line(RoadRouter.path_polyline(g, r), bool(opts.get("left", false)))
			var dp: PackedVector2Array = dl["pts"]
			var dv: PackedFloat32Array = dl["v"]
			for i in dp.size():
				if pts[pts.size() - 1].distance_to(dp[i]) < 1.0:
					continue
				pts.append(dp[i])
				vs.append(dv[i])
	var must := PackedInt32Array()
	for q in [appr, to_xz]:
		var qv: Vector2 = q
		if pts[pts.size() - 1].distance_to(qv) < 1.0:
			continue
		pts.append(qv)
		vs.append(TAIL_MS)
		must.append(pts.size() - 1)
	must.append(1)
	var rec := _record(pts, vs, 0, -1, must)
	return {"route": rec["route"], "route_v": rec["route_v"],
		"bridge": bridges_on(g, r, rec["route"]) if bool(r.get("ok", false)) else []}


## Joins a drive to a drop-off with the drive on from it: one record whose
## `dropoff` = [s at the kerb, hold_h] and whose park is the slot. {} when
## either part is missing.
static func with_dropoff(first: Dictionary, on: Dictionary, slot_xz: Vector2, slot_yaw_deg: float,
		hold_h: float) -> Dictionary:
	var r1: Array = first.get("route", [])
	var r2: Array = on.get("route", [])
	if r1.size() < 2 or r2.size() < 2:
		return {}
	var route := r1.duplicate(true)
	var rv: Array = (first.get("route_v", []) as Array).duplicate()
	var s := 0.0
	for i in range(1, r1.size()):
		s += Vector2(float(r1[i - 1][0]), float(r1[i - 1][1])).distance_to(
			Vector2(float(r1[i][0]), float(r1[i][1])))
	for i in range(1, r2.size()):
		route.append(r2[i])
		rv.append((on.get("route_v", []) as Array)[i])
	var rec := first.duplicate(true)
	rec["route"] = route
	rec["route_v"] = rv
	rec["park"] = [slot_xz.x, slot_xz.y, slot_yaw_deg]
	rec["dropoff"] = [snappedf(s, 0.01), maxf(hold_h, 0.0)]
	var br: Array = (first.get("bridge", []) as Array).duplicate(true)
	for b: Array in on.get("bridge", []):
		br.append([float(b[0]) + s, float(b[1]) + s, b[2]])
	if not br.is_empty():
		rec["bridge"] = br
	return rec


## {route, route_v, road: [first, last] route index on the roads} with
## straight runs at one speed thinned out (the road part's ends, the gate and
## the approach are kept).
## The stretches of a route on bridges: [[from s, to s, layer]], s along the route
## (F-058 5a). A vehicle there takes the deck's height, never the ground's.
static func bridges_on(g: RoadGraph, r: Dictionary, route: Array) -> Array:
	var out: Array = []
	var nodes: PackedInt32Array = r.get("nodes", PackedInt32Array())
	var edges: PackedInt32Array = r.get("edges", PackedInt32Array())
	var open := false
	for i in edges.size():
		var l := int(g.way_of(edges[i]).get("bridge", 0))
		var on := l > 0
		if on and open and int(out[-1][2]) == l:
			out[-1][1] = g.nodes[nodes[i + 1]]
		elif on:
			out.append([g.nodes[nodes[i]], g.nodes[nodes[i + 1]], l])
		open = on
	var s0 := 0.0
	for b: Array in out:
		b[0] = snappedf(_s_at(route, b[0], s0), 0.01)
		b[1] = snappedf(_s_at(route, b[1], float(b[0])), 0.01)
		s0 = b[1]
	return out


## Metres along a route to the spot nearest p, not before `from`.
static func _s_at(route: Array, p: Vector2, from: float) -> float:
	var s := 0.0
	var best := from
	var bd := INF
	for i in range(1, route.size()):
		var a := Vector2(route[i - 1][0], route[i - 1][1])
		var b := Vector2(route[i][0], route[i][1])
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		var at := s + a.distance_to(q)
		if at >= from - 0.01 and q.distance_to(p) < bd - 0.01:
			bd = q.distance_to(p)
			best = at
		s += a.distance_to(b)
	return best


static func _record(pts: PackedVector2Array, vs: PackedFloat32Array, road_a: int = 0,
		road_b: int = -1, must: PackedInt32Array = PackedInt32Array()) -> Dictionary:
	var keep := PackedInt32Array([0])
	for i in range(1, pts.size() - 1):
		if i == road_a or i == road_b or must.has(i):
			keep.append(i)
			continue
		var a := pts[keep[keep.size() - 1]]
		var b := pts[i + 1]
		var p := pts[i]
		var same_v := absf(float(vs[i]) - float(vs[keep[keep.size() - 1]])) < 0.01 \
			and absf(float(vs[i]) - float(vs[i + 1])) < 0.01
		var dev := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))
		if same_v and dev < SIMPLIFY_M and a.distance_to(b) < 60.0:
			continue
		keep.append(i)
	if pts.size() > 1:
		keep.append(pts.size() - 1)
	var route: Array = []
	var rv: Array = []
	var ra := 0
	var rb := keep.size() - 1
	for j in keep.size():
		var i := keep[j]
		if i == road_a:
			ra = j
		if i == road_b:
			rb = j
		route.append([snappedf(pts[i].x, 0.01), snappedf(pts[i].y, 0.01)])
		rv.append(snappedf(float(vs[i]), 0.01))
	return {"route": route, "route_v": rv, "road": [ra, rb]}
