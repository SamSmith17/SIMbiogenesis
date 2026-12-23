class_name RoadGraph
extends RefCounted

## The roads as a graph a vehicle can be routed over (F-041 P7). Pure.
##
## Nodes are the ways' vertices, keyed by their position rounded to a
## centimetre, so two ways that share an OSM node share a graph node and a
## crossing with no shared vertex (a bridge over a road, a tunnel under it)
## is NOT joined. Edges are consecutive vertices of a way. Ways a vehicle may
## not use (RoadRules.allowed) are left out in "car" mode.
##
## Clipping: with a region (a square round `centre`, half `half`), a segment
## is kept where it lies inside; a segment cut by the square's edge ends at a
## BOUNDARY node there.
##
## Festival roads join the graph like OSM roads; an end of one that shares
## no node is snapped to the nearest edge within SNAP_M (that edge is split,
## and a short connector edge runs to it).

const KEY_SCALE := 100.0
const SNAP_M := 25.0
const GRID_M := 50.0
## 2: ways keep `restriction` with their parking tags (F-041 P8).
const VERSION := 3

var mode := "car"
var region := Rect2()
var nodes := PackedVector2Array()
var boundary := PackedInt32Array()
var e_a := PackedInt32Array()
var e_b := PackedInt32Array()
var e_len := PackedFloat32Array()
## 0 both ways, 1 only a → b, -1 only b → a.
var e_dir := PackedInt32Array()
var e_speed := PackedFloat32Array()
## Travel-time multiplier (class penalty × destination-only).
var e_mul := PackedFloat32Array()
var e_half := PackedFloat32Array()
var e_lanes := PackedInt32Array()
var e_rank := PackedInt32Array()
var e_way := PackedInt32Array()
## Per way: {cls, ow, name, park (parking:* tags), festival}.
var ways: Array = []
## Per node: PackedInt32Array of edge ids.
var adj: Array = []
var vmax := 1.0

var _key: Dictionary = {}
var _egrid: Dictionary = {}
var _ngrid: Dictionary = {}


## opts: centre (Vector2), half (float, INF / 0 = no clipping), mode ("car" |
## "foot"), festival (Array of festival road dicts).
static func build(roads: Array, opts: Dictionary = {}) -> RoadGraph:
	var g := RoadGraph.new()
	g.mode = str(opts.get("mode", "car"))
	var half := float(opts.get("half", 0.0))
	if half > 0.0 and half < INF:
		var c: Vector2 = opts.get("centre", Vector2.ZERO)
		g.region = Rect2(c - Vector2(half, half), Vector2(half, half) * 2.0)
	for r in roads:
		if r is Dictionary:
			g._add_way(r as Dictionary, false)
	var fest: Array = opts.get("festival", [])
	var fest_ways: Array = []
	for r in fest:
		if r is Dictionary:
			var wi := g._add_way(r as Dictionary, true)
			if wi >= 0:
				fest_ways.append([wi, _pts_of(r as Dictionary)])
	g._snap_festival(fest_ways)
	return g


## Join each festival road's free ends to the nearest edge (the grid and
## the adjacency are rebuilt between snaps: a snap splits an edge).
func _snap_festival(fest_ways: Array) -> void:
	_finish()
	for fw in fest_ways:
		var pts: PackedVector2Array = fw[1]
		if pts.size() < 2:
			continue
		for p in [pts[0], pts[pts.size() - 1]]:
			if _snap_end(int(fw[0]), p):
				_finish()


## A road dict's points as a PackedVector2Array (cached payloads and festival
## records may hold Arrays of pairs).
static func _pts_of(r: Dictionary) -> PackedVector2Array:
	var raw: Variant = r.get("points", PackedVector2Array())
	if raw is PackedVector2Array:
		return raw
	var out := PackedVector2Array()
	if raw is Array:
		for p in raw:
			if p is Vector2:
				out.append(p)
			elif p is Array and (p as Array).size() >= 2:
				out.append(Vector2(float(p[0]), float(p[1])))
	return out


func _add_way(r: Dictionary, festival: bool) -> int:
	var tags: Dictionary = r.get("tags", {}) if r.get("tags", {}) is Dictionary else {}
	if festival and not tags.has("highway"):
		tags = tags.duplicate()
		tags["highway"] = "festival"
	if not RoadRules.allowed(tags, mode):
		return -1
	var pts := _pts_of(r)
	if pts.size() < 2:
		return -1
	var cls := RoadRules.highway_of(tags, "festival" if festival else "residential")
	var ow := RoadRules.oneway(tags) if mode == "car" else 0
	var speed := RoadRules.speed_ms(tags, cls)
	var mul := RoadRules.penalty(cls)
	if mode == "car" and RoadRules.destination_only(tags):
		mul *= RoadRules.DESTINATION_COST
	var half_w := float(r.get("half_width_m", TerrainRoadFlatten.highway_half_width(tags)))
	var lanes := RoadRules.lanes_per_direction(tags, ow)
	var wi := ways.size()
	ways.append({"cls": cls, "ow": ow, "name": str(tags.get("name", r.get("name", ""))),
		"park": RoadRules.parking_tags(tags), "festival": festival})
	if not str(tags.get("bridge", "no")) in ["no", ""]:
		ways[wi]["bridge"] = clampi(int(str(tags.get("layer", "1")).to_float()), 1, 5)
	var added := 0
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var ca_in := true
		var cb_in := true
		if region.size != Vector2.ZERO:
			var clip := _clip(a, b)
			if clip.is_empty():
				continue
			ca_in = clip[2]
			cb_in = clip[3]
			a = clip[0]
			b = clip[1]
		if a.distance_to(b) < 0.01:
			continue
		var na := _node(a)
		var nb := _node(b)
		if na == nb:
			continue
		if not ca_in:
			boundary.append(na)
		if not cb_in:
			boundary.append(nb)
		_edge(na, nb, ow, speed, mul, half_w, lanes, RoadRules.rank(cls), wi)
		added += 1
	return wi if added > 0 else -1


## Liang–Barsky: [a', b', a kept (not clipped), b kept] or [] when outside.
func _clip(a: Vector2, b: Vector2) -> Array:
	var d := b - a
	var t0 := 0.0
	var t1 := 1.0
	var lo := region.position
	var hi := region.end
	var pp := [-d.x, d.x, -d.y, d.y]
	var qq := [a.x - lo.x, hi.x - a.x, a.y - lo.y, hi.y - a.y]
	for k in 4:
		var p := float(pp[k])
		var q := float(qq[k])
		if absf(p) < 1e-12:
			if q < 0.0:
				return []
			continue
		var t := q / p
		if p < 0.0:
			if t > t1:
				return []
			t0 = maxf(t0, t)
		else:
			if t < t0:
				return []
			t1 = minf(t1, t)
	if t1 - t0 < 1e-9:
		return []
	return [a + d * t0, a + d * t1, t0 <= 0.0, t1 >= 1.0]


static func key_of(p: Vector2) -> Vector2i:
	return Vector2i(roundi(p.x * KEY_SCALE), roundi(p.y * KEY_SCALE))


func _node(p: Vector2) -> int:
	var k := key_of(p)
	if _key.has(k):
		return int(_key[k])
	var id := nodes.size()
	nodes.append(p)
	_key[k] = id
	return id


func node_at(p: Vector2) -> int:
	return int(_key.get(key_of(p), -1))


func _edge(na: int, nb: int, ow: int, speed: float, mul: float, half_w: float,
		lanes: int, rk: int, wi: int) -> int:
	var id := e_a.size()
	e_a.append(na)
	e_b.append(nb)
	e_len.append(nodes[na].distance_to(nodes[nb]))
	e_dir.append(ow)
	e_speed.append(speed)
	e_mul.append(mul)
	e_half.append(half_w)
	e_lanes.append(lanes)
	e_rank.append(rk)
	e_way.append(wi)
	return id


## Split edge e at point p (on it): the node there (an end when p is one).
func split_edge(e: int, p: Vector2) -> int:
	var s := _node(p)
	if s == e_a[e] or s == e_b[e]:
		return s
	var nb := e_b[e]
	e_b[e] = s
	e_len[e] = nodes[e_a[e]].distance_to(p)
	_edge(s, nb, e_dir[e], e_speed[e], e_mul[e], e_half[e], e_lanes[e], e_rank[e], e_way[e])
	return s


func _snap_end(wi: int, p: Vector2) -> bool:
	var n := node_at(p)
	if n < 0 or n >= adj.size():
		return false
	# Already joined to another way: nothing to snap.
	for e in adj[n] as PackedInt32Array:
		if e_way[e] != wi:
			return false
	var best := nearest_edge(p, SNAP_M, wi)
	if best.is_empty():
		return false
	var be := int(best["e"])
	var s := split_edge(be, best["p"])
	if s != n and nodes[s].distance_to(p) > 0.01:
		_edge(n, s, 0, e_speed[be], RoadRules.penalty("festival"),
			e_half[be], 1, RoadRules.rank("festival"), wi)
	return true


func _finish() -> void:
	vmax = 1.0
	for e in e_a.size():
		vmax = maxf(vmax, e_speed[e])
	# Packed arrays fetched from an Array are copies: write them back.
	var fixed: Array = []
	fixed.resize(nodes.size())
	for i in nodes.size():
		fixed[i] = PackedInt32Array()
	for e in e_a.size():
		var la: PackedInt32Array = fixed[e_a[e]]
		la.append(e)
		fixed[e_a[e]] = la
		var lb: PackedInt32Array = fixed[e_b[e]]
		lb.append(e)
		fixed[e_b[e]] = lb
	adj = fixed
	var bset := {}
	for b in boundary:
		bset[b] = true
	boundary = PackedInt32Array(bset.keys())
	_egrid = {}
	_ngrid = {}
	for e in e_a.size():
		var pa := nodes[e_a[e]]
		var pb := nodes[e_b[e]]
		var c0 := _cell(Vector2(minf(pa.x, pb.x), minf(pa.y, pb.y)))
		var c1 := _cell(Vector2(maxf(pa.x, pb.x), maxf(pa.y, pb.y)))
		for cx in range(c0.x, c1.x + 1):
			for cy in range(c0.y, c1.y + 1):
				var k := Vector2i(cx, cy)
				if not _egrid.has(k):
					_egrid[k] = PackedInt32Array()
				var l: PackedInt32Array = _egrid[k]
				l.append(e)
				_egrid[k] = l
	for i in nodes.size():
		var k2 := _cell(nodes[i])
		if not _ngrid.has(k2):
			_ngrid[k2] = PackedInt32Array()
		var l2: PackedInt32Array = _ngrid[k2]
		l2.append(i)
		_ngrid[k2] = l2


static func _cell(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / GRID_M), floori(p.y / GRID_M))


func edge_count() -> int:
	return e_a.size()


func node_count() -> int:
	return nodes.size()


func other(e: int, n: int) -> int:
	return e_b[e] if e_a[e] == n else e_a[e]


## Whether a vehicle may drive edge e leaving node n.
func can_leave(e: int, n: int) -> bool:
	var d := e_dir[e]
	if d == 0:
		return true
	return (d == 1 and e_a[e] == n) or (d == -1 and e_b[e] == n)


## Seconds (weighted by the class penalty) to drive edge e.
func cost(e: int) -> float:
	return float(e_len[e]) / maxf(float(e_speed[e]), 0.5) * float(e_mul[e])


func way_of(e: int) -> Dictionary:
	var wi := e_way[e]
	return ways[wi] if wi >= 0 and wi < ways.size() else {}


func degree(n: int) -> int:
	return (adj[n] as PackedInt32Array).size()


## The biggest road class at a node.
func node_rank(n: int) -> int:
	var best := 0
	for e in adj[n] as PackedInt32Array:
		best = maxi(best, e_rank[e])
	return best


## The nearest edge to p within max_d: {e, p (on it), d, t} or {}. An edge of
## way `skip_way` is not considered.
func nearest_edge(p: Vector2, max_d: float = INF, skip_way: int = -1) -> Dictionary:
	var best := {}
	var best_d := max_d
	var cands: PackedInt32Array
	if max_d == INF or _egrid.is_empty():
		cands = PackedInt32Array(range(e_a.size()))
	else:
		cands = _cells_near(_egrid, p, max_d)
	var seen := {}
	for e in cands:
		if seen.has(e) or e_way[e] == skip_way:
			continue
		seen[e] = true
		var a := nodes[e_a[e]]
		var b := nodes[e_b[e]]
		var ab := b - a
		var L2 := ab.length_squared()
		var t := clampf((p - a).dot(ab) / maxf(L2, 1e-9), 0.0, 1.0)
		var q := a + ab * t
		var d := q.distance_to(p)
		if d <= best_d:
			best_d = d
			best = {"e": e, "p": q, "d": d, "t": t}
	return best


## The nearest node to p within max_d (-1 when none). `filter` (node -> bool)
## may rule nodes out.
func nearest_node(p: Vector2, max_d: float = INF, filter: Callable = Callable()) -> int:
	var best := -1
	var best_d := max_d
	var cands: PackedInt32Array
	if max_d == INF or _ngrid.is_empty():
		cands = PackedInt32Array(range(nodes.size()))
	else:
		cands = _cells_near(_ngrid, p, max_d)
	for n in cands:
		var d := nodes[n].distance_to(p)
		if d <= best_d and (not filter.is_valid() or bool(filter.call(n))):
			best_d = d
			best = n
	return best


func _cells_near(grid: Dictionary, p: Vector2, r: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var c0 := _cell(p - Vector2(r, r))
	var c1 := _cell(p + Vector2(r, r))
	for cx in range(c0.x, c1.x + 1):
		for cy in range(c0.y, c1.y + 1):
			var k := Vector2i(cx, cy)
			if grid.has(k):
				out.append_array(grid[k])
	return out


## Edges whose centre line passes within `buffer` of any footprint polygon
## (a prop standing on the road): {edge id: true}.
func edges_touching(footprints: Array, buffer_fn: Callable = Callable()) -> Dictionary:
	var out := {}
	for fp in footprints:
		var poly: PackedVector2Array = fp
		if poly.size() < 3:
			continue
		var c := Vector2.ZERO
		var rad := 0.0
		for q in poly:
			c += q
		c /= float(poly.size())
		for q in poly:
			rad = maxf(rad, q.distance_to(c))
		for e in _cells_near(_egrid, c, rad + 8.0):
			if out.has(e):
				continue
			var buf := float(buffer_fn.call(e)) if buffer_fn.is_valid() else minf(float(e_half[e]), 3.5)
			if _seg_poly_dist(nodes[e_a[e]], nodes[e_b[e]], poly) < buf:
				out[e] = true
	return out


static func _seg_poly_dist(a: Vector2, b: Vector2, poly: PackedVector2Array) -> float:
	if Geometry2D.is_point_in_polygon(a, poly) or Geometry2D.is_point_in_polygon(b, poly):
		return 0.0
	var best := INF
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		if Geometry2D.segment_intersects_segment(a, b, p, q) != null:
			return 0.0
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)))
		best = minf(best, a.distance_to(Geometry2D.get_closest_point_to_segment(a, p, q)))
		best = minf(best, b.distance_to(Geometry2D.get_closest_point_to_segment(b, p, q)))
	return best


# --- the cache -------------------------------------------------------------------

## A payload's identity: how many ways, and a hash of the first and last 64.
static func payload_signature(roads: Array) -> String:
	var h := []
	var n := roads.size()
	for i in range(0, mini(64, n)):
		h.append(_way_hash(roads[i]))
	for i in range(maxi(64, n - 64), n):
		h.append(_way_hash(roads[i]))
	return "%d_%x" % [n, h.hash()]


static func _way_hash(r: Variant) -> int:
	if not (r is Dictionary):
		return 0
	var pts := _pts_of(r as Dictionary)
	var tags: Variant = (r as Dictionary).get("tags", {})
	return [pts.size(), pts[0] if pts.size() > 0 else Vector2.ZERO,
		pts[pts.size() - 1] if pts.size() > 0 else Vector2.ZERO, str(tags).hash()].hash()


func to_dict() -> Dictionary:
	var np: Array = []
	for p in nodes:
		np.append(snappedf(p.x, 0.01))
		np.append(snappedf(p.y, 0.01))
	return {"v": VERSION, "mode": mode,
		"region": [region.position.x, region.position.y, region.size.x, region.size.y],
		"nodes": np, "boundary": Array(boundary),
		"a": Array(e_a), "b": Array(e_b), "dir": Array(e_dir),
		"speed": Array(e_speed), "mul": Array(e_mul), "half": Array(e_half),
		"lanes": Array(e_lanes), "rank": Array(e_rank), "way": Array(e_way),
		"ways": ways}


static func from_dict(d: Dictionary) -> RoadGraph:
	if int(d.get("v", 0)) != VERSION:
		return null
	var g := RoadGraph.new()
	g.mode = str(d.get("mode", "car"))
	var rg: Array = d.get("region", [0, 0, 0, 0])
	if rg.size() >= 4:
		g.region = Rect2(float(rg[0]), float(rg[1]), float(rg[2]), float(rg[3]))
	var np: Array = d.get("nodes", [])
	for i in range(0, np.size() - 1, 2):
		var p := Vector2(float(np[i]), float(np[i + 1]))
		g._key[key_of(p)] = g.nodes.size()
		g.nodes.append(p)
	g.boundary = PackedInt32Array(d.get("boundary", []))
	g.e_a = PackedInt32Array(d.get("a", []))
	g.e_b = PackedInt32Array(d.get("b", []))
	g.e_dir = PackedInt32Array(d.get("dir", []))
	g.e_speed = PackedFloat32Array(d.get("speed", []))
	g.e_mul = PackedFloat32Array(d.get("mul", []))
	g.e_half = PackedFloat32Array(d.get("half", []))
	g.e_lanes = PackedInt32Array(d.get("lanes", []))
	g.e_rank = PackedInt32Array(d.get("rank", []))
	g.e_way = PackedInt32Array(d.get("way", []))
	g.ways = d.get("ways", [])
	var ne := g.e_a.size()
	if g.e_b.size() != ne or g.e_dir.size() != ne or g.e_speed.size() != ne or g.e_way.size() != ne:
		return null
	g.e_len = PackedFloat32Array()
	g.e_len.resize(ne)
	for e in ne:
		if g.e_a[e] >= g.nodes.size() or g.e_b[e] >= g.nodes.size():
			return null
		g.e_len[e] = g.nodes[g.e_a[e]].distance_to(g.nodes[g.e_b[e]])
	g._finish()
	return g


## A copy with festival roads joined (the OSM graph is cached once; the
## festival roads change as the player draws them).
func with_festival(fest: Array) -> RoadGraph:
	if fest.is_empty():
		return self
	var g := RoadGraph.from_dict(to_dict())
	if g == null:
		return self
	g.region = Rect2()  # a festival road is never clipped away
	var fest_ways: Array = []
	for r in fest:
		if r is Dictionary:
			var wi := g._add_way(r as Dictionary, true)
			if wi >= 0:
				fest_ways.append([wi, _pts_of(r as Dictionary)])
	g._snap_festival(fest_ways)
	g.region = region
	return g
