class_name StreetNet
extends RefCounted

## The street network (F-058 phase 3a), pure and worker-safe: the mapped car ways
## inside the reach as CHAINS (runs of road between junctions, joined across a
## bend only where width, bridge state and the bend allow it) and CLUSTERS (the
## junctions, close ones merged into one). StreetJunctions shapes each cluster,
## StreetProfile gives every chain its heights.

## A run of road may bend this much at a vertex and still be one chain.
const JOIN_BEND_DEG := 35.0
## Junctions whose kerbs need more road than lies between them become one, up to
## this long a link between them (m).
const MERGE_LINK_M := 45.0

var centre := Vector2.ZERO
var reach := 1500.0
var g: RoadGraph = null
## Per chain: {pts, cum, L, w (paved half width), wt (with sidewalk), cls, rank,
## bridge, tags, kerb_l, kerb_r, dirt, a, b, ca, cb (cut-backs at each end),
## ride_a, ride_b (merge hosts), poly_a, poly_b, cl_a, cl_b, dead, hs, ts, gs, s0, ds}
var chains: Array = []
## Per junction: {c, arms [[chain, end]], n, span, poly, tri, plane, fallback}
var clusters: Array = []
var stats := {}


## `roads`: the merged road records (points, tags, half_width_m). `cover`: the
## building cover grid (StreetRules.cover_grid).
static func build(roads: Array, centre_xz: Vector2, reach_m: float, cover: Dictionary = {}) -> StreetNet:
	var n := StreetNet.new()
	n.centre = centre_xz
	n.reach = reach_m
	n._build(roads, cover)
	return n


func _build(roads: Array, cover: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	g = RoadGraph.new()
	g.mode = "car"
	g.region = Rect2(centre - Vector2(reach, reach), Vector2(reach, reach) * 2.0)
	var box := g.region
	var tags_of := {}
	var ways: Array = []
	for r: Variant in roads:
		if not (r is Dictionary):
			continue
		var src: Dictionary = (r as Dictionary).get("tags", {}) if (r as Dictionary).get("tags", {}) is Dictionary else {}
		if not StreetRules.drawn(src):
			continue
		var pts := RoadGraph._pts_of(r as Dictionary)
		if pts.size() < 2:
			continue
		var bb := Rect2(pts[0], Vector2.ZERO)
		for p in pts:
			bb = bb.expand(p)
		if not bb.grow(1.0).intersects(box):
			continue
		# The graph refuses private ways; a street draws them.
		var t := src.duplicate()
		for k in ["access", "motor_vehicle", "vehicle", "motorcar"]:
			t.erase(k)
		ways.append({"pts": pts, "t": t, "src": src, "link": str(src.get("highway", "")).ends_with("_link")})
	stats["ramps_snapped"] = RampJoin.snap(ways)
	for w: Dictionary in ways:
		var wi := g._add_way({"points": w["pts"], "tags": w["t"]}, false)
		if wi >= 0:
			tags_of[wi] = w["src"]
	g._finish()
	stats["graph_ms"] = _ms(t0)
	var wd := PackedFloat32Array()
	var br := PackedByteArray()
	for wi in g.ways.size():
		var t: Dictionary = tags_of.get(wi, {})
		wd.append(StreetRules.half_width(t, str(g.ways[wi]["cls"])))
		br.append(0 if str(t.get("bridge", "no")) in ["no", ""] else 1)
	var joint := PackedByteArray()
	joint.resize(g.node_count())
	for nd in g.node_count():
		var l: PackedInt32Array = g.adj[nd]
		if l.size() == 2:
			var w0 := g.e_way[l[0]]
			var w1 := g.e_way[l[1]]
			var d0 := (g.nodes[g.other(l[0], nd)] - g.nodes[nd]).normalized()
			var d1 := (g.nodes[nd] - g.nodes[g.other(l[1], nd)]).normalized()
			# A sharp corner is a junction of two arms: a strip cannot be mitred round it on a slope.
			if absf(wd[w0] - wd[w1]) < 0.35 and br[w0] == br[w1] and absf(d0.angle_to(d1)) < deg_to_rad(JOIN_BEND_DEG):
				continue
		joint[nd] = 1
	var used := PackedByteArray()
	used.resize(g.edge_count())
	var node_chains := {}
	for pass_i in 2:   # the second pass takes loops with no joint on them
		for nd in g.node_count():
			if pass_i == 0 and joint[nd] == 0:
				continue
			for e in (g.adj[nd] as PackedInt32Array):
				if used[e] == 1:
					continue
				var ns := PackedInt32Array([nd])
				var cur := nd
				var ce := e
				while true:
					used[ce] = 1
					cur = g.other(ce, cur)
					ns.append(cur)
					if joint[cur] == 1 or cur == nd:
						break
					var l2: PackedInt32Array = g.adj[cur]
					var nx := l2[0] if l2[0] != ce else l2[1]
					if used[nx] == 1:
						break
					ce = nx
				var pts2 := PackedVector2Array()
				for k in ns:
					pts2.append(g.nodes[k])
				var wi2 := g.e_way[e]
				var cls := str(g.ways[wi2]["cls"])
				var t2: Dictionary = tags_of.get(wi2, {})
				var mid := pts2[pts2.size() / 2]
				var ed := StreetRules.edge(t2, cls, StreetRules.cover_at(cover, mid))
				var kerb := bool(ed["kerb_l"]) or bool(ed["kerb_r"])
				var c := {"pts": pts2, "w": wd[wi2], "wt": wd[wi2] + (StreetRules.SIDEWALK_M + 0.2 if kerb else 0.0),
					"cls": cls, "rank": RoadRules.rank(cls), "bridge": br[wi2] == 1, "tags": t2,
					"kerb_l": ed["kerb_l"], "kerb_r": ed["kerb_r"], "dirt": ed["dirt"],
					"a": nd, "b": cur, "ca": 0.0, "cb": 0.0, "ride_a": -1, "ride_b": -1,
					"poly_a": false, "poly_b": false, "dead": false}
				measure(c)
				var ci := chains.size()
				chains.append(c)
				for en: Array in [[nd, 0], [cur, 1]]:
					if not node_chains.has(en[0]):
						node_chains[en[0]] = []
					(node_chains[en[0]] as Array).append([ci, en[1]])
	_cluster(node_chains)
	stats["net_ms"] = _ms(t0)
	stats["chains"] = chains.size()


static func measure(c: Dictionary) -> void:
	var pts: PackedVector2Array = c["pts"]
	var cum := PackedFloat32Array([0.0])
	for i in range(1, pts.size()):
		cum.append(cum[i - 1] + pts[i].distance_to(pts[i - 1]))
	c["cum"] = cum
	c["L"] = cum[cum.size() - 1]


## Junctions closer than their own size are one junction.
func _cluster(node_chains: Dictionary) -> void:
	var parent := {}
	var size := {}
	for nd: int in node_chains:
		parent[nd] = nd
		var mw := 0.0
		for a: Array in node_chains[nd]:
			mw = maxf(mw, float(chains[a[0]]["wt"]))
		size[nd] = mw * 1.15 + 2.0 if (node_chains[nd] as Array).size() >= 3 else 0.0
	var find := func(x: int) -> int:
		while int(parent[x]) != x:
			parent[x] = parent[int(parent[x])]
			x = int(parent[x])
		return x
	for c: Dictionary in chains:
		if c["bridge"]:
			continue
		var sa := float(size[c["a"]])
		var sb := float(size[c["b"]])
		if sa > 0.0 and sb > 0.0 and c["a"] != c["b"] and float(c["L"]) < sa + sb:
			var ra: int = find.call(c["a"])
			var rb: int = find.call(c["b"])
			if ra != rb:
				parent[ra] = rb
			c["dead"] = true
	# Junctions whose kerbs need more road than there is between them are one junction too.
	for round_i in 4:
		clusters = _gather(node_chains, find)
		var need := {}
		var home := {}
		for ci in clusters.size():
			for x: Dictionary in StreetJunctions.arms(self, clusters[ci], true):
				var k := Vector2i(x["a"][0], x["a"][1])
				need[k] = x["t"]
				home[k] = clusters[ci]
		var again := false
		for ci in chains.size():
			var c: Dictionary = chains[ci]
			var ka := Vector2i(ci, 0)
			var kb := Vector2i(ci, 1)
			if c["dead"] or c["bridge"] or float(c["L"]) > MERGE_LINK_M or not need.has(ka) or not need.has(kb):
				continue
			if int(home[ka]["n"]) < 3 or int(home[kb]["n"]) < 3 or float(need[ka]) + float(need[kb]) < float(c["L"]):
				continue
			var ra: int = find.call(c["a"])
			var rb: int = find.call(c["b"])
			if ra != rb:
				parent[ra] = rb
				again = true
			c["dead"] = true
		if not again:
			break
	clusters = _gather(node_chains, find)
	for cl: Dictionary in clusters:
		StreetJunctions.shape(self, cl)


func _gather(node_chains: Dictionary, find: Callable) -> Array:
	var res: Array = []
	var by := {}
	var order: Array = node_chains.keys()
	order.sort()
	for nd: int in order:
		var r: int = find.call(nd)
		if not by.has(r):
			by[r] = {"nodes": [], "arms": []}
		by[r]["nodes"].append(nd)
		for a: Array in node_chains[nd]:
			if not chains[a[0]]["dead"]:
				by[r]["arms"].append(a)
	var roots: Array = by.keys()
	roots.sort()
	for r: int in roots:
		var arms: Array = by[r]["arms"]
		if arms.is_empty():
			continue
		if arms.size() == 1 and by[r]["nodes"].size() == 1:
			continue   # a dead end, or the edge of the reach
		var c := Vector2.ZERO
		for nd: int in by[r]["nodes"]:
			c += g.nodes[nd]
		res.append({"c": c / float(by[r]["nodes"].size()), "arms": arms, "n": arms.size(),
			"span": by[r]["nodes"].size()})
	return res


# --- along a chain --------------------------------------------------------------------------------------------------

## The largest reach (m, up to `max_m`) whose streets stand on at most `max_tiles`
## graded tiles (D9): tiles are counted from the drawn ways inside the square,
## each grown by one tile for the side slopes, nearest first.
static func reach_for(roads: Array, centre_xz: Vector2, max_m: float, max_tiles: int) -> float:
	var span := float(TerrainEditTiles.TILE_CELLS) * TerrainEditTiles.CELL_M
	var box := Rect2(centre_xz - Vector2(max_m, max_m), Vector2(max_m, max_m) * 2.0)
	var hit := {}
	for r: Variant in roads:
		if not (r is Dictionary):
			continue
		var tags: Dictionary = (r as Dictionary).get("tags", {}) if (r as Dictionary).get("tags", {}) is Dictionary else {}
		if not StreetRules.drawn(tags):
			continue
		var pts := RoadGraph._pts_of(r as Dictionary)
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var n := maxi(1, ceili(a.distance_to(b) / (span * 0.5)))
			for k in n + 1:
				var p := a.lerp(b, float(k) / float(n))
				if not box.has_point(p):
					continue
				var t := Vector2i(floori(p.x / span), floori(p.y / span))
				for oz in [-1, 0, 1]:
					for ox in [-1, 0, 1]:
						hit[t + Vector2i(ox, oz)] = true
	if hit.size() <= max_tiles:
		return max_m
	var d := PackedFloat32Array()
	for t: Vector2i in hit:
		var c := (Vector2(t) + Vector2(0.5, 0.5)) * span - centre_xz
		d.append(maxf(absf(c.x), absf(c.y)))
	d.sort()
	return clampf(floorf((d[max_tiles - 1] - span) / 100.0) * 100.0, 300.0, max_m)


static func seg(c: Dictionary, s: float) -> int:
	var cum: PackedFloat32Array = c["cum"]
	return clampi(cum.bsearch(s, false) - 1, 0, cum.size() - 2)


static func point_at(c: Dictionary, s: float) -> Vector2:
	var i := seg(c, s)
	var cum: PackedFloat32Array = c["cum"]
	var pts: PackedVector2Array = c["pts"]
	return pts[i].lerp(pts[i + 1], clampf((s - cum[i]) / maxf(cum[i + 1] - cum[i], 1e-4), 0.0, 1.0))


## Unit vector to the right of travel (a -> b) at s.
static func normal_at(c: Dictionary, s: float) -> Vector2:
	var i := seg(c, s)
	var pts: PackedVector2Array = c["pts"]
	return (pts[i + 1] - pts[i]).normalized().orthogonal()


## [s along, metres to the right, beyond an end]
static func nearest(c: Dictionary, p: Vector2) -> Array:
	var pts: PackedVector2Array = c["pts"]
	var cum: PackedFloat32Array = c["cum"]
	var best := INF
	var out := [0.0, INF, true]
	for i in pts.size() - 1:
		var q := Geometry2D.get_closest_point_to_segment(p, pts[i], pts[i + 1])
		var d := p.distance_squared_to(q)
		if d < best:
			best = d
			var nn := (pts[i + 1] - pts[i]).normalized().orthogonal()
			var lat := (p - q).dot(nn)
			var past := (i == 0 and q.is_equal_approx(pts[0])) or (i == pts.size() - 2 and q.is_equal_approx(pts[-1]))
			out = [cum[i] + pts[i].distance_to(q), lat, past and d - lat * lat > 0.01]
	return out


static func _ms(t0: int) -> float:
	return snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.1)
