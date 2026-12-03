class_name RoadLanes
extends RefCounted

## The line a vehicle drives along a routed road (F-041 P7). Pure.
##
## The road's centre line is moved to the driving side, onto the outermost
## lane in the vehicle's direction (a two-way road: half its width, cut into
## the lanes going that way; a one-way road: its whole width), then every
## corner is rounded with an arc the vehicle can drive. The arc's radius is
## the largest that keeps its middle off the kerb on the inside of the turn
## (a turn across the other lanes is wider than one toward the kerb) and fits
## in half of each straight beside it. Speed through it: v = sqrt(a·r).

## Kerb to the nearest wall or post a vehicle may cut toward (pavement).
const KERB_MARGIN_M := 1.0
const R_MAX_M := 80.0
const R_MIN_M := 0.5
const MITER_LIMIT := 2.5
const SAMPLE_M := 2.0
const CORNER_LAT_MS2 := 1.2


## The right of a direction in world XZ (forward -Z, right +X).
static func right_of(d: Vector2) -> Vector2:
	return Vector2(-d.y, d.x)


## The lane's distance from the centre line toward the driving side.
static func lane_offset(half_w: float, lanes: int, one_way: bool) -> float:
	var n := maxi(lanes, 1)
	if one_way:
		var lw := 2.0 * half_w / float(n)
		return maxf(half_w - lw * 0.5, 0.0)
	var lw2 := half_w / float(n)
	return maxf(half_w - lw2 * 0.5, 0.0)


## Offset a polyline: segment i moves by offs[i] (to the right, or the left
## when `left`). Joins are the two lines' crossing, or the middle of the two
## ends where that would reach past MITER_LIMIT × the offset.
static func offset_path(pts: PackedVector2Array, offs: PackedFloat32Array, left: bool) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := pts.size()
	if n < 2:
		return pts
	var sgn := -1.0 if left else 1.0
	var dirs: Array = []
	for i in n - 1:
		var d := pts[i + 1] - pts[i]
		dirs.append(d.normalized() if d.length() > 1e-6 else Vector2.ZERO)
	for i in n:
		if i == 0:
			out.append(pts[0] + right_of(dirs[0]) * float(offs[0]) * sgn)
			continue
		if i == n - 1:
			out.append(pts[i] + right_of(dirs[n - 2]) * float(offs[n - 2]) * sgn)
			continue
		var d0: Vector2 = dirs[i - 1]
		var d1: Vector2 = dirs[i]
		var o0 := float(offs[i - 1]) * sgn
		var o1 := float(offs[i]) * sgn
		var p0 := pts[i] + right_of(d0) * o0
		var p1 := pts[i] + right_of(d1) * o1
		var cr := d0.cross(d1)
		if absf(cr) < 1e-4:
			out.append((p0 + p1) * 0.5)
			continue
		# p0 + d0 t = p1 + d1 s  →  t = (p1 - p0) × d1 / (d0 × d1).
		var t := (p1 - p0).cross(d1) / cr
		var q := p0 + d0 * t
		var lim := MITER_LIMIT * maxf(absf(o0), absf(o1)) + 0.01
		if q.distance_to(pts[i]) > lim:
			out.append((p0 + p1) * 0.5)
		else:
			out.append(q)
	return out


## Round each corner and sample the line every SAMPLE_M: {pts, v} where v is
## each point's speed cap (the segment's speed, sqrt(a·r) on an arc). seg_v:
## the speed of each segment; clear: per vertex, how far the inside kerb of
## the turn is from the line (INF = no kerb).
static func fillet(pts: PackedVector2Array, seg_v: PackedFloat32Array,
		clear: PackedFloat32Array, a_lat: float = CORNER_LAT_MS2) -> Dictionary:
	var n := pts.size()
	var out := PackedVector2Array()
	var vv := PackedFloat32Array()
	if n < 2:
		return {"pts": pts, "v": PackedFloat32Array([0.0]) if n == 1 else PackedFloat32Array()}
	var lens := PackedFloat32Array()
	for i in n - 1:
		lens.append(pts[i].distance_to(pts[i + 1]))
	# Each interior vertex: its tangent length and arc.
	var t_in := PackedFloat32Array()
	t_in.resize(n)
	var arcs: Array = []
	arcs.resize(n)
	for i in range(1, n - 1):
		var d0 := (pts[i] - pts[i - 1]).normalized()
		var d1 := (pts[i + 1] - pts[i]).normalized()
		var th := acos(clampf(d0.dot(d1), -1.0, 1.0))
		if th < 1e-3 or lens[i - 1] < 1e-3 or lens[i] < 1e-3:
			continue
		var tan_h := tan(th * 0.5)
		var r := R_MAX_M
		var c := float(clear[i]) if i < clear.size() else INF
		if c < INF:
			r = minf(r, (c + KERB_MARGIN_M) / maxf(1.0 - cos(th * 0.5), 1e-6))
		var t_max := 0.5 * minf(lens[i - 1], lens[i])
		r = minf(r, t_max / maxf(tan_h, 1e-6))
		r = maxf(r, R_MIN_M)
		var t := minf(r * tan_h, t_max)
		r = t / maxf(tan_h, 1e-6)
		t_in[i] = t
		var turn_right := d0.cross(d1) > 0.0
		var nrm := right_of(d0) if turn_right else -right_of(d0)
		var start := pts[i] - d0 * t
		arcs[i] = {"start": start, "end": pts[i] + d1 * t, "centre": start + nrm * r, "r": r,
			"th": th, "right": turn_right}
	# Walk: straight from (vertex i + its tangent) to (vertex i+1 − its tangent), then the arc.
	for i in n - 1:
		var a := pts[i] + (pts[i + 1] - pts[i]).normalized() * t_in[i] if i > 0 else pts[0]
		var b := pts[i + 1] - (pts[i + 1] - pts[i]).normalized() * t_in[i + 1]
		var sv := float(seg_v[i]) if i < seg_v.size() else 6.0
		var L := a.distance_to(b)
		var steps := maxi(int(ceil(L / SAMPLE_M)), 1)
		for k in steps:
			out.append(a.lerp(b, float(k) / float(steps)))
			vv.append(sv)
		var arc: Variant = arcs[i + 1] if i + 1 < n - 1 else null
		if arc is Dictionary:
			var ad := arc as Dictionary
			var r2 := float(ad["r"])
			var cap := minf(sv, float(seg_v[i + 1]) if i + 1 < seg_v.size() else sv)
			cap = minf(cap, sqrt(a_lat * r2))
			var c2: Vector2 = ad["centre"]
			var a0 := (ad["start"] as Vector2 - c2).angle()
			var a1 := (ad["end"] as Vector2 - c2).angle()
			var sweep := angle_difference(a0, a1)
			var arc_len := absf(sweep) * r2
			var ast := maxi(int(ceil(arc_len / SAMPLE_M)), 2)
			for k in ast:
				var ang := a0 + sweep * float(k) / float(ast)
				out.append(c2 + Vector2(cos(ang), sin(ang)) * r2)
				vv.append(cap)
	out.append(pts[n - 1])
	vv.append(float(seg_v[n - 2]) if seg_v.size() >= n - 1 else 6.0)
	return {"pts": out, "v": vv}


## The drive line for a routed path (RoadRouter.path_polyline): moved to the
## lane on the driving side, corners rounded. {pts, v}.
static func drive_line(poly: Dictionary, left: bool, a_lat: float = CORNER_LAT_MS2) -> Dictionary:
	var pts: PackedVector2Array = poly.get("pts", PackedVector2Array())
	var n := pts.size()
	if n < 2:
		return {"pts": pts, "v": PackedFloat32Array()}
	var half: PackedFloat32Array = poly.get("half", PackedFloat32Array())
	var lanes: PackedInt32Array = poly.get("lanes", PackedInt32Array())
	var ow: PackedInt32Array = poly.get("ow", PackedInt32Array())
	var speed: PackedFloat32Array = poly.get("speed", PackedFloat32Array())
	var offs := PackedFloat32Array()
	for i in n - 1:
		offs.append(lane_offset(float(half[i]) if i < half.size() else 4.0,
			int(lanes[i]) if i < lanes.size() else 1, (int(ow[i]) if i < ow.size() else 0) != 0))
	var lp := offset_path(pts, offs, left)
	# The kerb on the inside of each turn.
	var clear := PackedFloat32Array()
	clear.resize(n)
	clear.fill(INF)
	var drive_sign := -1.0 if left else 1.0
	for i in range(1, n - 1):
		var d0 := (pts[i] - pts[i - 1]).normalized()
		var d1 := (pts[i + 1] - pts[i]).normalized()
		var cr := d0.cross(d1)
		if absf(cr) < 1e-6:
			continue
		var hw := minf(float(half[i - 1]), float(half[i]))
		var o := minf(float(offs[i - 1]), float(offs[i]))
		var toward_kerb := signf(cr) == drive_sign
		clear[i] = hw - o if toward_kerb else hw + o
	return fillet(lp, speed, clear, a_lat)
