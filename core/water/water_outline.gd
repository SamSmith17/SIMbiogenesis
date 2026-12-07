class_name WaterOutline
extends RefCounted

## Rounds the outline of a mapped water area for DRAWING. A mapped shoreline is
## a few dozen straight edges; drawn as they are, a lake reads as a polygon and
## a river bank as a zig-zag. Each vertex becomes a short curve that leaves and
## arrives along its two edges (a quadratic Bezier from part-way down one edge
## to part-way up the next; with short edges that is the quadratic B-spline of
## the outline), so the result has no corners, never overshoots and stays
## inside the outline's own corner triangles.
##
## Kept as mapped: a sharp corner (a pier, a rectangular basin), a vertex
## another water area shares (two river reaches meeting on one cross line must
## stay joined) and the long middle of a long edge (a canal stays straight).
## Pure; the saved outlines are never changed (ponds bind to the graph by
## their mapped outline).

## Kinds drawn by people: tighter rounding, corners kept from a smaller turn.
const MAN_MADE := ["reflecting_pool", "basin", "canal", "swimming_pool", "fountain",
	"harbour", "dock", "lock", "moat", "wastewater", "fishpond", "ditch", "drain"]
## A turn sharper than this (degrees) stays a corner.
const CORNER_DEG := 68.0
const CORNER_DEG_MAN_MADE := 34.0
## A curve takes at most this much of each edge (m) on its side of the vertex.
const REACH_M := 16.0
const REACH_M_MAN_MADE := 4.0
## The curve is cut into pieces no further than this (m) from the true curve.
const SAG_M := 0.08
const MAX_PIECES := 8
## Outlines past this many vertices are already fine-grained: left alone.
const MAX_VERTS := 6000
## Two vertices within this (m) are one point when looking for shared ones.
const SHARE_SNAP := 10.0


static func is_man_made(kind: String) -> bool:
	return kind in MAN_MADE


## Key of a point for the shared-vertex test.
static func point_key(p: Vector2) -> Vector2i:
	return Vector2i(roundi(p.x * SHARE_SNAP), roundi(p.y * SHARE_SNAP))


## {point key -> how many of `rings` have a vertex there}.
static func shared_points(rings: Array) -> Dictionary:
	var count := {}
	for r_v in rings:
		var ring: PackedVector2Array = r_v
		var seen := {}
		for p in ring:
			var k := point_key(p)
			if seen.has(k):
				continue
			seen[k] = true
			count[k] = int(count.get(k, 0)) + 1
	return count


## `ring` (open, either winding) with its vertices rounded. `shared` (from
## shared_points) pins the vertices more than one ring has.
static func smooth_ring(ring: PackedVector2Array, kind: String = "",
		shared: Dictionary = {}) -> PackedVector2Array:
	var n := ring.size()
	if n < 4 or n > MAX_VERTS:
		return ring
	var man := is_man_made(kind)
	var corner_cos := cos(deg_to_rad(CORNER_DEG_MAN_MADE if man else CORNER_DEG))
	var reach := REACH_M_MAN_MADE if man else REACH_M
	var out := PackedVector2Array()
	for i in n:
		var v := ring[i]
		var a := ring[(i + n - 1) % n]
		var b := ring[(i + 1) % n]
		var ea := a - v
		var eb := b - v
		var la := ea.length()
		var lb := eb.length()
		if la < 0.02 or lb < 0.02:
			out.append(v)
			continue
		# cos of the turn: 1 = straight on, 0 = a right angle.
		var turn_cos := (-ea / la).dot(eb / lb)
		if turn_cos < corner_cos or turn_cos > 0.9995 \
				or int(shared.get(point_key(v), 1)) > 1:
			out.append(v)
			continue
		var p0 := v + ea * (minf(la * 0.5, reach) / la)
		var p1 := v + eb * (minf(lb * 0.5, reach) / lb)
		# The curve's middle stands this far from the vertex.
		var bulge := 0.5 * v.distance_to((p0 + p1) * 0.5)
		var pieces := clampi(ceili(sqrt(bulge / SAG_M)), 1, MAX_PIECES)
		if pieces <= 1:
			out.append(0.25 * p0 + 0.5 * v + 0.25 * p1)
			continue
		for k in range(pieces + 1):
			var t := float(k) / float(pieces)
			var q := (1.0 - t) * (1.0 - t) * p0 + 2.0 * t * (1.0 - t) * v + t * t * p1
			# The curve of one vertex ends where the next one starts (the middle
			# of a short edge): that point is written once.
			if out.is_empty() or out[out.size() - 1].distance_squared_to(q) > 1e-4:
				out.append(q)
	if out.size() >= 2 and out[0].distance_squared_to(out[out.size() - 1]) < 1e-4:
		out.remove_at(out.size() - 1)
	return out if out.size() >= 3 else ring
