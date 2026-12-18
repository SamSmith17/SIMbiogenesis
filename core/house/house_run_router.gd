class_name HouseRunRouter
extends RefCounted

## Paths for a house's wires and pipes: up or down inside a wall, then square
## across the attic, a floor space or the crawl space. Pure, autoload-free.
##
## Frame: the house's plan frame (x, z; y up, storey 0's floor at 0).
##
## PLANES. Runs cross the house in level planes: plane 0 is under the ground
## floor (the crawl space, or under the slab), plane k is the joist space between
## storeys k-1 and k, and the last plane is the attic. Storey s lies between
## planes s and s + 1. A run goes from its fixture to a plane inside the wall the
## fixture is on, crosses in legs along x and z that stay inside the house, and
## comes back through the wall at its other end.
##
## TREE. Pipes of one service share a tree: each new pipe joins the nearest point
## of what is already laid (a tee), so no two pipes of a service lie on top of
## each other and lengths add up to what would be bought.

const ATTIC_UP_M := 0.12          ## the attic plane over the ceiling
const UNDER_M := 0.16             ## the crawl plane under the floor
const SLAB_UNDER_M := 0.30        ## drains under a slab
const EDGE_IN_M := 0.12           ## legs keep this far inside the outline
const JOIN_EPS := 0.004

var doc: Dictionary = {}
var n_storeys := 1
var crawl := true                 ## there is room under the ground floor
## Each service keeps to its own height in a plane, so hot, cold, gas and cables
## pass over each other: metres added to the plane's height.
var dy_under := 0.0
var dy_mid := 0.0
var dy_attic := 0.0
var _outline: Array = []          ## plane -> PackedVector2Array (grown a touch)
var _vaults: Array = []
var _lines_x: Array = []
var _lines_z: Array = []


func _init(d: Dictionary, foundation: String = "slab") -> void:
	doc = d
	n_storeys = HouseDoc.count(doc)
	crawl = HouseZones.CRAWL_FOUNDATIONS.has(foundation)
	for p in n_storeys + 1:
		var si := clampi(p, 0, n_storeys - 1) if p < n_storeys else n_storeys - 1
		var fp := HouseDoc.storey_footprint(doc, si)
		var grown := Geometry2D.offset_polygon(fp, 0.02, Geometry2D.JOIN_MITER)
		_outline.append(_biggest(grown) if not grown.is_empty() else fp)
	_vaults = HouseVault.vault_nets(doc)
	for si in n_storeys:
		for q: Vector2 in HouseZones._inset(HouseDoc.storey_footprint(doc, si), 0.35):
			_add(_lines_x, q.x)
			_add(_lines_z, q.y)


static func _biggest(polys: Array) -> PackedVector2Array:
	var best := PackedVector2Array()
	var ba := 0.0
	for q: PackedVector2Array in polys:
		var a := absf(HouseGeo.area(q))
		if a > ba:
			ba = a
			best = q
	return best


static func _add(arr: Array, v: float) -> void:
	for e: float in arr:
		if absf(e - v) < 0.05:
			return
	arr.append(v)


func attic() -> int:
	return n_storeys


## Height of plane `p`.
func plane_y(p: int) -> float:
	if p <= 0:
		return -UNDER_M + dy_under
	if p >= n_storeys:
		return HouseDoc.ceiling_y(doc, n_storeys - 1) + ATTIC_UP_M + dy_attic
	var jo := float(HouseDoc.storey(doc, p).get("joist_m", HousePlan.JOIST_M))
	return HouseDoc.storey_y(doc, p) - jo * 0.5 + clampf(dy_mid, -jo * 0.3, jo * 0.3)


## May a run cross plane `p` at this point? Inside the outline, and for the attic
## not over a vaulted room.
func open_at(p: int, q: Vector2) -> bool:
	var poly: PackedVector2Array = _outline[clampi(p, 0, _outline.size() - 1)]
	if poly.size() < 3 or not Geometry2D.is_point_in_polygon(q, poly):
		return false
	return p < n_storeys or _vaults.is_empty() or not HouseVault.under_vault(_vaults, q)


func leg_ok(p: int, a: Vector2, b: Vector2) -> bool:
	var len := a.distance_to(b)
	var steps := maxi(int(ceil(len / 0.25)), 1)
	for i in steps + 1:
		if not open_at(p, a.lerp(b, float(i) / float(steps))):
			return false
	return true


## Square legs from `a` to `b` in plane `p`: one turn when that stays inside the
## house, else the shortest way round along the house's own lines.
func cross(p: int, a: Vector2, b: Vector2, x_first: bool = true) -> PackedVector2Array:
	if absf(a.x - b.x) < JOIN_EPS or absf(a.y - b.y) < JOIN_EPS:
		if leg_ok(p, a, b):
			return PackedVector2Array([a, b])
	var c1 := Vector2(b.x, a.y)
	var c2 := Vector2(a.x, b.y)
	for c: Vector2 in ([c1, c2] if x_first else [c2, c1]):
		if leg_ok(p, a, c) and leg_ok(p, c, b):
			return PackedVector2Array([a, c, b])
	var g := _grid_path(p, a, b)
	return g if g.size() >= 2 else PackedVector2Array([a, c1, b])


## Dijkstra over the lines through both ends and the house's corners.
func _grid_path(p: int, a: Vector2, b: Vector2) -> PackedVector2Array:
	var xs: Array = [a.x, b.x]
	var zs: Array = [a.y, b.y]
	for v: float in _lines_x:
		_add(xs, v)
	for v: float in _lines_z:
		_add(zs, v)
	xs.sort()
	zs.sort()
	var nx := xs.size()
	var nz := zs.size()
	var at := func(i: int) -> Vector2: return Vector2(float(xs[i % nx]), float(zs[i / nx]))
	var start := -1
	var goal := -1
	for i in nx * nz:
		var q: Vector2 = at.call(i)
		if q.distance_to(a) < 0.051 and (start < 0 or q.distance_to(a) < (at.call(start) as Vector2).distance_to(a)):
			start = i
		if q.distance_to(b) < 0.051 and (goal < 0 or q.distance_to(b) < (at.call(goal) as Vector2).distance_to(b)):
			goal = i
	if start < 0 or goal < 0:
		return PackedVector2Array()
	var dist := {start: 0.0}
	var prev := {}
	var done := {}
	while true:
		var cur := -1
		var cd := INF
		for k: int in dist:
			if not done.has(k) and float(dist[k]) < cd:
				cd = float(dist[k])
				cur = k
		if cur < 0:
			return PackedVector2Array()
		if cur == goal:
			break
		done[cur] = true
		var cx := cur % nx
		var cz := cur / nx
		for d: Array in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
			var ix := cx + int(d[0])
			var iz := cz + int(d[1])
			if ix < 0 or iz < 0 or ix >= nx or iz >= nz:
				continue
			var ni := iz * nx + ix
			if done.has(ni):
				continue
			var pa: Vector2 = at.call(cur)
			var pb: Vector2 = at.call(ni)
			if not leg_ok(p, pa, pb):
				continue
			var turn := 0.0
			if prev.has(cur):
				var pp: Vector2 = at.call(int(prev[cur]))
				if absf((pa - pp).normalized().dot((pb - pa).normalized())) < 0.5:
					turn = 0.6
			var nd := cd + pa.distance_to(pb) + turn
			if nd < float(dist.get(ni, INF)):
				dist[ni] = nd
				prev[ni] = cur
	var out: Array = [goal]
	while prev.has(out[0]):
		out.push_front(prev[out[0]])
	var pts := PackedVector2Array([a])
	for i: int in out:
		pts.append(at.call(i))
	pts.append(b)
	return _clean2(pts)


static func _clean2(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q: Vector2 in pts:
		if out.size() > 0 and out[out.size() - 1].distance_to(q) < JOIN_EPS:
			continue
		if out.size() >= 2:
			var d1 := (out[out.size() - 1] - out[out.size() - 2]).normalized()
			var d2 := (q - out[out.size() - 1]).normalized()
			if d1.dot(d2) > 0.9999:
				out[out.size() - 1] = q
				continue
		out.append(q)
	return out


## Where a run may climb through storey `s` nearest to `q`: a point on the centre
## line of a wall, clear of its doors and windows.
func riser(s: int, q: Vector2) -> Vector2:
	var plan := HouseDoc.storey(doc, s)
	var best := q
	var bd := INF
	var ids: Array = (plan["walls"] as Dictionary).keys()
	ids.sort()
	for wid: String in ids:
		for iv: Array in clear_spans(plan, wid, -1.0, 0.1):
			var w: Dictionary = plan["walls"][wid]
			var a := HousePlan.pos(plan, str(w["a"]))
			var b := HousePlan.pos(plan, str(w["b"]))
			var dir := (b - a).normalized()
			var c := Geometry2D.get_closest_point_to_segment(q, a + dir * float(iv[0]), a + dir * float(iv[1]))
			var d := c.distance_to(q)
			if d < bd - 1e-6:
				bd = d
				best = c
	return best


## The stretches of a wall with no opening: [[from, to]] metres along it. With a
## height `y`, only openings that reach that height count; -1 counts them all.
static func clear_spans(plan: Dictionary, wid: String, y: float = -1.0, margin: float = 0.0) -> Array:
	var len := HousePlan.wall_len(plan, wid)
	var cuts: Array = []
	for oid: String in HousePlan.openings_on(plan, wid):
		var o: Dictionary = plan["openings"][oid]
		var sill := float(o.get("sill", 0.0))
		if y >= 0.0 and (y < sill - 0.06 or y > sill + float(o.get("h", 2.1)) + 0.06):
			continue
		var hw := float(o["w"]) * 0.5 + margin
		cuts.append([float(o["at"]) - hw, float(o["at"]) + hw])
	cuts.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var out: Array = []
	var at := margin
	for c: Array in cuts:
		if float(c[0]) > at + 0.02:
			out.append([at, float(c[0])])
		at = maxf(at, float(c[1]))
	if len - margin > at + 0.02:
		out.append([at, len - margin])
	return out


# --- one run ------------------------------------------------------------------------

## A terminal: {storey, cav: Vector3 (the point in its wall, over its ceiling or
## under its floor), mount: "wall" | "ceiling" | "floor"}. Its path to plane `p`
## (the last point lies in the plane), climbing through the walls of the storeys
## between. A floor fixture leaves downward and a ceiling one upward, whichever
## way the plane lies.
func to_plane(t: Dictionary, p: int) -> PackedVector3Array:
	var cav: Vector3 = t["cav"]
	var out := PackedVector3Array([cav])
	var q := Vector2(cav.x, cav.z)
	var s := int(t["storey"])
	var mount := str(t.get("mount", "wall"))
	var cur := s + 1 if mount == "ceiling" or (mount == "wall" and p > s) else s
	if mount == "wall":
		var q2 := _column(t, cur > s)
		if q2.distance_to(q) > JOIN_EPS:
			out.append(Vector3(q2.x, cav.y, q2.y))
			q = q2
	out.append(Vector3(q.x, plane_y(cur), q.y))
	while cur != p:
		var up := p > cur
		var st := cur if up else cur - 1       # the storey to pass through next
		var r := riser(st, q)
		for c: Vector2 in cross(cur, q, r).slice(1):
			out.append(Vector3(c.x, plane_y(cur), c.y))
		cur += 1 if up else -1
		q = r
		out.append(Vector3(q.x, plane_y(cur), q.y))
	return clean(out)


## Where a run from a wall fixture can go up (or down) the wall: straight from it, or
## beside the window or door in the way.
func _column(t: Dictionary, up: bool) -> Vector2:
	var cav: Vector3 = t["cav"]
	var here := Vector2(cav.x, cav.z)
	var wid := str(t.get("wall", ""))
	if wid == "":
		return here
	var plan := HouseDoc.storey(doc, int(t["storey"]))
	var y := cav.y - HouseDoc.storey_y(doc, int(t["storey"]))
	var cuts: Array = []
	for oid: String in HousePlan.openings_on(plan, wid):
		var o: Dictionary = plan["openings"][oid]
		var sill := float(o.get("sill", 0.0))
		if (up and sill + float(o.get("h", 2.1)) > y) or (not up and sill < y):
			cuts.append([float(o["at"]) - float(o["w"]) * 0.5 - 0.06, float(o["at"]) + float(o["w"]) * 0.5 + 0.06])
	var len := HousePlan.wall_len(plan, wid)
	var u := float(t["at"])
	var best := u
	var bd := INF
	var tries: Array = [u]
	for c: Array in cuts:
		tries.append_array([float(c[0]) - 0.02, float(c[1]) + 0.02])
	for v: float in tries:
		if v < 0.03 or v > len - 0.03:
			continue
		var ok := true
		for c: Array in cuts:
			ok = ok and (v <= float(c[0]) or v >= float(c[1]))
		if ok and absf(v - u) < bd - 1e-4:
			bd = absf(v - u)
			best = v
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	return here + (HousePlan.pos(plan, str(w["b"])) - a).normalized() * (best - u)


## The cheapest way between two terminals: through the studs, else through the
## plane that is shortest and stays inside the house. -> {path, ok}.
func route(a: Dictionary, b: Dictionary) -> Dictionary:
	var best := through_studs(a, b, 4.0)
	if best.size() >= 2:
		return {"path": best, "ok": true}
	var bc := INF
	var ok := false
	for p in range(0 if crawl else 1, n_storeys + 1):
		if p == 0 and (str(a.get("mount", "")) == "ceiling" and str(b.get("mount", "")) == "ceiling"):
			continue
		var path := between(a, b, p)
		var good := true
		for i in range(path.size() - 1):
			var u := Vector2(path[i].x, path[i].z)
			var v := Vector2(path[i + 1].x, path[i + 1].z)
			if u.distance_to(v) > JOIN_EPS and not leg_ok(p, u, v):
				good = false
				break
		var c := length(path) + (0.0 if good else 30.0)
		if c < bc - 0.01:
			bc = c
			best = path
			ok = good
	return {"path": best, "ok": ok}


## Both ends through plane `p`: down (or up) one wall, across, and back.
func between(a: Dictionary, b: Dictionary, p: int, x_first: bool = true) -> PackedVector3Array:
	var pa := to_plane(a, p)
	var pb := to_plane(b, p)
	var ea := pa[pa.size() - 1]
	var eb := pb[pb.size() - 1]
	var out := pa.duplicate()
	for c: Vector2 in cross(p, Vector2(ea.x, ea.z), Vector2(eb.x, eb.z), x_first):
		out.append(Vector3(c.x, ea.y, c.y))
	for i in range(pb.size() - 1, -1, -1):
		out.append(pb[i])
	return clean(out)


## Two terminals on one wall (or on two that meet) with no door or window between
## them at their height: straight through the studs. Empty when there is none.
func through_studs(a: Dictionary, b: Dictionary, max_m: float = 6.0) -> PackedVector3Array:
	var none := PackedVector3Array()
	if int(a["storey"]) != int(b["storey"]) or str(a.get("wall", "")) == "" or str(b.get("wall", "")) == "":
		return none
	var plan := HouseDoc.storey(doc, int(a["storey"]))
	var ca: Vector3 = a["cav"]
	var cb: Vector3 = b["cav"]
	var y0 := HouseDoc.storey_y(doc, int(a["storey"]))
	var y := maxf(ca.y, cb.y)
	var wa := str(a["wall"])
	var wb := str(b["wall"])
	if wa == wb:
		if absf(float(a["at"]) - float(b["at"])) > max_m or not _clear(plan, wa, float(a["at"]), float(b["at"]), y - y0):
			return none
		return clean(PackedVector3Array([ca, Vector3(ca.x, y, ca.z), Vector3(cb.x, y, cb.z), cb]))
	var w1: Dictionary = plan["walls"][wa]
	var w2: Dictionary = plan["walls"][wb]
	for n1: String in ["a", "b"]:
		for n2: String in ["a", "b"]:
			if str(w1[n1]) != str(w2[n2]):
				continue
			var e1 := 0.0 if n1 == "a" else HousePlan.wall_len(plan, wa)
			var e2 := 0.0 if n2 == "a" else HousePlan.wall_len(plan, wb)
			if absf(float(a["at"]) - e1) + absf(float(b["at"]) - e2) > max_m:
				continue
			if not _clear(plan, wa, float(a["at"]), e1, y - y0) or not _clear(plan, wb, float(b["at"]), e2, y - y0):
				continue
			var c := HousePlan.pos(plan, str(w1[n1]))
			return clean(PackedVector3Array([ca, Vector3(ca.x, y, ca.z), Vector3(c.x, y, c.y), Vector3(cb.x, y, cb.z), cb]))
	return none


static func _clear(plan: Dictionary, wid: String, u0: float, u1: float, y: float) -> bool:
	var lo := minf(u0, u1)
	var hi := maxf(u0, u1)
	for iv: Array in clear_spans(plan, wid, y):
		if lo >= float(iv[0]) - 0.02 and hi <= float(iv[1]) + 0.02:
			return true
	return false


static func clean(pts: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for q: Vector3 in pts:
		if out.size() > 0 and out[out.size() - 1].distance_to(q) < JOIN_EPS:
			continue
		if out.size() >= 2:
			var d1 := (out[out.size() - 1] - out[out.size() - 2]).normalized()
			var d2 := (q - out[out.size() - 1]).normalized()
			if d1.dot(d2) > 0.9999:
				out[out.size() - 1] = q
				continue
		out.append(q)
	return out


static func length(pts: PackedVector3Array) -> float:
	var s := 0.0
	for i in range(pts.size() - 1):
		s += pts[i].distance_to(pts[i + 1])
	return s


# --- a tree of pipes ------------------------------------------------------------------

## Starts a tree at `root` and carries it to plane `p`.
## {p, segs: [[a: Vector2, b: Vector2, run index]], runs: [PackedVector3Array]}
func tree(root: Dictionary, p: int) -> Dictionary:
	var path := to_plane(root, p)
	var e := path[path.size() - 1]
	return {"p": p, "y": plane_y(p), "root": path, "segs": [[Vector2(e.x, e.z), Vector2(e.x, e.z), -1]], "runs": []}


## Joins `t` to the tree: the path runs from the terminal to where it meets what is
## already laid. -> {path, join: Vector3, on: the run it joins (-1 = the root)}.
func join(tr: Dictionary, t: Dictionary) -> Dictionary:
	var p := int(tr["p"])
	var down := to_plane(t, p)
	var e := down[down.size() - 1]
	var q := Vector2(e.x, e.z)
	var best := Vector2.ZERO
	var bc := INF
	var on := -1
	for s: Array in tr["segs"]:
		var c := Geometry2D.get_closest_point_to_segment(q, s[0], s[1])
		var cost := absf(c.x - q.x) + absf(c.y - q.y)
		if cost < bc - 1e-4:
			bc = cost
			best = c
			on = int(s[2])
	var legs := cross(p, q, best)
	var out := down.duplicate()
	for i in range(1, legs.size()):
		out.append(Vector3(legs[i].x, e.y, legs[i].y))
	# the first run from the root carries the root's own riser
	var idx := (tr["runs"] as Array).size()
	if on == -1:
		var root: PackedVector3Array = tr["root"]
		var at := root[root.size() - 1]
		if Vector2(at.x, at.z).distance_to(best) < JOIN_EPS and not bool(tr.get("rooted", false)):
			tr["rooted"] = true
			for i in range(root.size() - 1, -1, -1):
				out.append(root[i])
	var path := clean(out)
	(tr["runs"] as Array).append(path)
	for i in range(1, legs.size()):
		(tr["segs"] as Array).append([legs[i - 1], legs[i], idx])
	if legs.size() < 2:
		(tr["segs"] as Array).append([q, q, idx])
	return {"path": path, "join": Vector3(best.x, e.y, best.y), "on": on, "index": idx}


## Gives every run of a drain tree its fall. The runs come in the order they were
## joined, so a run's branches always come after it: going backwards, each branch
## is lowered along its way and tells the run it meets how low it must lie there.
## `root_y` is the plane's height at the stack. Returns {runs, low: the lowest point}.
static func fall(runs: Array, joins: Array, slope: float, root_y: float = NAN) -> Dictionary:
	var need := {}                       # run index -> [[plan point, height]]
	var out: Array = runs.duplicate()
	var low := INF
	var top := root_y + 0.3 if is_finite(root_y) else INF     # joins are in the stack's plane, not on the way down to it
	for i in range(runs.size() - 1, -1, -1):
		var pts: PackedVector3Array = (runs[i] as PackedVector3Array).duplicate()
		for j: Array in need.get(i, []):
			pts = _split_at(pts, j[0], top)
		# the first corner in the plane is where the fall starts
		var k0 := 0
		for k in range(pts.size() - 1):
			if Vector2(pts[k + 1].x - pts[k].x, pts[k + 1].z - pts[k].z).length() > JOIN_EPS:
				k0 = k
				break
		var last := pts.size() - 1
		for k in range(k0, pts.size()):
			if k > k0:
				var run := Vector2(pts[k].x - pts[k - 1].x, pts[k].z - pts[k - 1].z).length()
				if run < JOIN_EPS and pts[k].y > pts[k - 1].y:
					last = k - 1           # the root's riser: the stack, not the drain
					break
				pts[k].y = minf(pts[k].y, pts[k - 1].y - slope * run)
			for j: Array in need.get(i, []):
				if pts[k].y < top and Vector2(pts[k].x, pts[k].z).distance_to(j[0]) < 0.01:
					pts[k].y = minf(pts[k].y, float(j[1]))
		for k in range(k0 + 1, last + 1):
			low = minf(low, pts[k].y)
		out[i] = pts
		var jn: Dictionary = joins[i]
		if int(jn["on"]) >= 0:
			var jp: Vector3 = jn["join"]
			var arr: Array = need.get(int(jn["on"]), [])
			arr.append([Vector2(jp.x, jp.z), pts[pts.size() - 1].y])
			need[int(jn["on"])] = arr
	# a branch ends on the pipe it meets, however low that had to go
	for i in runs.size():
		var on := int((joins[i] as Dictionary)["on"])
		if on < 0:
			# straight into the stack: it reaches down to meet the pipe
			var rp: PackedVector3Array = out[i]
			var re := rp[rp.size() - 1]
			if is_finite(root_y) and re.y < root_y - JOIN_EPS:
				rp.append(Vector3(re.x, root_y, re.z))
				out[i] = rp
			continue
		var jp: Vector3 = (joins[i] as Dictionary)["join"]
		var y := NAN
		for q: Vector3 in (out[on] as PackedVector3Array):
			if Vector2(q.x, q.z).distance_to(Vector2(jp.x, jp.z)) < 0.01 and (is_nan(y) or q.y < y):
				y = q.y
		if is_nan(y):
			continue
		var pts: PackedVector3Array = out[i]
		var e := pts[pts.size() - 1]
		if e.y - y > 0.05:
			pts.append(Vector3(e.x, y, e.z))
		else:
			pts[pts.size() - 1] = Vector3(e.x, y, e.z)
		out[i] = pts
	return {"runs": out, "low": low}


static func _split_at(pts: PackedVector3Array, q: Vector2, top: float = INF) -> PackedVector3Array:
	for p: Vector3 in pts:
		if p.y < top and Vector2(p.x, p.z).distance_to(q) < 0.01:
			return pts
	for i in range(pts.size() - 1):
		var a := Vector2(pts[i].x, pts[i].z)
		var b := Vector2(pts[i + 1].x, pts[i + 1].z)
		if a.distance_to(b) < JOIN_EPS or minf(pts[i].y, pts[i + 1].y) > top:
			continue
		var c := Geometry2D.get_closest_point_to_segment(q, a, b)
		if c.distance_to(q) < 0.01:
			var out := pts.slice(0, i + 1)
			out.append(Vector3(q.x, lerpf(pts[i].y, pts[i + 1].y, a.distance_to(c) / a.distance_to(b)), q.y))
			out.append_array(pts.slice(i + 1))
			return out
	return pts
