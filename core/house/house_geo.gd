class_name HouseGeo
extends RefCounted

## Small plan-geometry helpers for the house meshes (F-043 Phase 3). Pure,
## autoload-free. Plan points are Vector2(x, z); heights are y.


static func area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		a += poly[i].cross(poly[(i + 1) % poly.size()])
	return a * 0.5


static func ccw(poly: PackedVector2Array) -> PackedVector2Array:
	if area(poly) < 0.0:
		var r := poly.duplicate()
		r.reverse()
		return r
	return poly


static func bounds(poly: PackedVector2Array) -> Rect2:
	if poly.is_empty():
		return Rect2()
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	return Rect2(lo, hi - lo)


## A point well inside a polygon: the sample furthest from every edge on a
## coarse grid (a room's centroid can fall outside an L).
static func inner_point(poly: PackedVector2Array) -> Vector2:
	var bb := bounds(poly)
	var best := poly[0] if not poly.is_empty() else Vector2.ZERO
	var best_d := -1.0
	var n := 14
	for i in range(1, n):
		for j in range(1, n):
			var q := bb.position + Vector2(bb.size.x * float(i) / float(n), bb.size.y * float(j) / float(n))
			if not Geometry2D.is_point_in_polygon(q, poly):
				continue
			var d := INF
			for k in poly.size():
				var c := Geometry2D.get_closest_point_to_segment(q, poly[k], poly[(k + 1) % poly.size()])
				d = minf(d, q.distance_to(c))
			if d > best_d:
				best_d = d
				best = q
	return best


## Distance from a point to the boundary of a polygon.
static func edge_dist(p: Vector2, poly: PackedVector2Array) -> float:
	var d := INF
	for k in poly.size():
		var c := Geometry2D.get_closest_point_to_segment(p, poly[k], poly[(k + 1) % poly.size()])
		d = minf(d, p.distance_to(c))
	return d


## Triangles (counter-clockwise, flat PackedVector2Array of 3n points) of a
## polygon with holes. Holes are subtracted with Geometry2D, and where one
## would stay a hole the polygon is cut in strips at every hole corner first,
## so a hole only ever notches a strip (Geometry2D never gives a polygon with
## a hole, and triangulate_polygon takes none).
static func triangulate(outer: PackedVector2Array, holes: Array = []) -> PackedVector2Array:
	var out := PackedVector2Array()
	if outer.size() < 3:
		return out
	var pieces: Array = [ccw(outer)]
	var ordered: Array = []
	for h: PackedVector2Array in holes:
		if h.size() >= 3 and absf(area(h)) > 1e-6:
			ordered.append(ccw(h))
	for h: PackedVector2Array in ordered:
		var next: Array = []
		for p: PackedVector2Array in pieces:
			var res: Array = Geometry2D.clip_polygons(p, h)
			var has_hole := false
			for r: PackedVector2Array in res:
				if area(r) < -1e-9:
					has_hole = true
			if not has_hole:
				next.append_array(res)
				continue
			next.append_array(_strip_subtract(p, h))
		pieces = next
	for p: PackedVector2Array in pieces:
		if area(p) <= 1e-7:
			continue
		var idx := Geometry2D.triangulate_polygon(p)
		for t in range(0, idx.size(), 3):
			var a := p[idx[t]]
			var b := p[idx[t + 1]]
			var c := p[idx[t + 2]]
			if (b - a).cross(c - a) < 0.0:
				var tmp := b
				b = c
				c = tmp
			out.append(a)
			out.append(b)
			out.append(c)
	return out


## `p` minus `h` where `h` lies inside `p`: p cut into strips at the hole's
## corners, the hole taken from each strip.
static func _strip_subtract(p: PackedVector2Array, h: PackedVector2Array) -> Array:
	var xs: Array[float] = []
	var bb := bounds(p)
	xs.append(bb.position.x - 0.001)
	xs.append(bb.end.x + 0.001)
	for q in h:
		xs.append(q.x)
	xs.sort()
	var out: Array = []
	var y0 := bb.position.y - 1.0
	var y1 := bb.end.y + 1.0
	for i in xs.size() - 1:
		if xs[i + 1] - xs[i] < 1e-5:
			continue
		var strip := PackedVector2Array([Vector2(xs[i], y0), Vector2(xs[i + 1], y0),
			Vector2(xs[i + 1], y1), Vector2(xs[i], y1)])
		for piece: PackedVector2Array in Geometry2D.intersect_polygons(p, strip):
			for r: PackedVector2Array in Geometry2D.clip_polygons(piece, h):
				if area(r) > 1e-9:
					out.append(r)
	return out


## The solid rectangles of a flat panel u0..u1 by y0..y1 with rectangular holes
## taken out: [[ua, ub, ya, yb], ...]. holes: [[u0, u1, y0, y1], ...]. The panel
## is cut in columns at every hole edge; each column keeps what is under, over
## and between its holes.
static func panel_rects(u0: float, u1: float, y0: float, y1: float, holes: Array) -> Array:
	var cuts: Array[float] = [u0, u1]
	for h: Array in holes:
		if float(h[1]) <= u0 + 1e-6 or float(h[0]) >= u1 - 1e-6:
			continue
		cuts.append(clampf(float(h[0]), u0, u1))
		cuts.append(clampf(float(h[1]), u0, u1))
	cuts.sort()
	var us: Array[float] = []
	for c in cuts:
		if us.is_empty() or c - us[us.size() - 1] > 1e-6:
			us.append(c)
	var out: Array = []
	for i in us.size() - 1:
		var ua := us[i]
		var ub := us[i + 1]
		var mid := (ua + ub) * 0.5
		var blocks: Array = []
		for h: Array in holes:
			if mid > float(h[0]) and mid < float(h[1]):
				blocks.append([clampf(float(h[2]), y0, y1), clampf(float(h[3]), y0, y1)])
		blocks.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		var cursor := y0
		for b: Array in blocks:
			if float(b[0]) > cursor + 1e-6:
				out.append([ua, ub, cursor, float(b[0])])
			cursor = maxf(cursor, float(b[1]))
		if cursor < y1 - 1e-6:
			out.append([ua, ub, cursor, y1])
	return out
