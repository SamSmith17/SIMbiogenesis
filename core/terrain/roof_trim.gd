class_name RoofTrim
extends RefCounted

## The parts that make a roof read as built (F-057 phase 7), for a roof that
## is a RoofPieces model: ridge and hip caps, valley flashing, a drip edge on
## every outer edge, soffits under the overhangs, half-round gutters on the
## eaves (never on rakes) and downspouts to the ground.
##
## Pure and autoload-free. Everything goes into a HouseMesh surface, so every
## triangle is wound clockwise seen from its hand-written normal (Godot's front
## face); BuildingBuilder copies the surface into the house's one trim surface.
## Only houses built as props (a plan, or roof pieces) call this: the street's
## merged mesh never does.
##
## Frame: the builder's (plan x, z; y up). `opts`:
##   roof (Color), trim (Color), ground_y (where downspouts end),
##   material ("shingle" | "metal" | "tile"), gutters (bool, default true).

const SURFACE := "t"

const CAP_HALF_M := 0.125        ## a ridge / hip cap is 0.25 m wide over the crease
const CAP_LIFT_M := 0.018
const CAP_EDGE_LIFT_M := 0.012
const VALLEY_HALF_M := 0.085     ## open valley flashing: 17 cm of metal shows
const VALLEY_LIFT_M := 0.012
const CREASE_MIN_M := 0.006      ## second difference over PROBE_M that counts as a crease
const PROBE_M := 0.08
const SCAN_STEP_M := 0.3
const SEG_MAX_M := 2.5

const DRIP_ON_M := 0.06          ## the drip edge's leg on the roof
const DRIP_LIP_M := 0.035        ## and its lip down the fascia
const DRIP_OUT_M := 0.012
const SOFFIT_DROP_M := 0.11      ## the soffit lies this far under the roof plane

const GUTTER_R_M := 0.062        ## a 5 inch half-round gutter
const GUTTER_GAP_M := 0.014      ## between the roof edge line and the gutter's back
const GUTTER_DROP_M := 0.038     ## its rim below the roof edge
const GUTTER_WALL_M := 0.006
const GUTTER_FACETS := 6
const GUTTER_MIN_M := 0.6        ## no gutter on an eave shorter than this
const SPOUT_W_M := 0.075         ## downspout section (3 x 2 inch)
const SPOUT_T_M := 0.055
const SPOUT_INSET_M := 0.2       ## the outlet's distance from the run's end
const SPOUT_WALL_GAP_M := 0.012
const SPOUT_WALL_REACH_M := 1.3  ## a wall further than this: the spout drops straight down
const SPOUT_FOOT_M := 0.14       ## its mouth over the ground
const SPOUT_MIN_RUN_M := 1.2     ## no downspout on a shorter gutter

const METAL := Color(0.60, 0.62, 0.63)


## What was drawn: {caps, valleys, gutters, spouts, soffit, drip} (counts of runs
## or faces) for selftests and the build log.
static func emit(m: HouseMesh, model: Dictionary, footprint: PackedVector2Array, opts: Dictionary = {}) -> Dictionary:
	var stats := {"caps": 0, "valleys": 0, "gutters": 0, "spouts": 0, "soffit": 0, "drip": 0,
		"gutter_m": 0.0, "cap_m": 0.0, "valley_m": 0.0}
	if model.is_empty() or (model.get("pieces", []) as Array).is_empty() or footprint.size() < 3:
		return stats
	var foot := _ccw(footprint)
	var ol: PackedVector2Array = _ccw(RoofPieces.outline(model, foot))
	if ol.size() < 3:
		return stats
	var roof_col: Color = opts.get("roof", Color(0.3, 0.3, 0.32))
	var trim_col: Color = opts.get("trim", Color(0.9, 0.88, 0.84))
	roof_col.a = 1.0
	trim_col.a = 1.0
	var cap_col := roof_col.darkened(0.2)
	if str(opts.get("material", "shingle")) == "metal":
		cap_col = roof_col.darkened(0.08)
	var t0 := Time.get_ticks_usec()
	# weathered valley metal: the roof's own colour greyed, so it reads as a line, not a stripe
	_creases(m, model, cap_col, roof_col.lerp(METAL, 0.55).darkened(0.18), stats)
	var t1 := Time.get_ticks_usec()
	_soffits(m, model, ol, foot, trim_col.darkened(0.1), stats)
	var t2 := Time.get_ticks_usec()
	var segs := _edge_segments(model, ol)
	_drip(m, segs, trim_col.lightened(0.05), stats)
	var t3 := Time.get_ticks_usec()
	if bool(opts.get("gutters", true)):
		_gutters(m, model, segs, ol, foot, trim_col.darkened(0.04), float(opts.get("ground_y", 0.0)), stats,
			opts.get("below", PackedVector2Array()), float(opts.get("drop_m", 0.0)))
	stats["us"] = [t1 - t0, t2 - t1, t3 - t2, Time.get_ticks_usec() - t3]
	return stats


static func _signed_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	var n := poly.size()
	for i in n:
		a += poly[i].x * poly[(i + 1) % n].y - poly[(i + 1) % n].x * poly[i].y
	return a * 0.5


static func _ccw(poly: PackedVector2Array) -> PackedVector2Array:
	if _signed_area(poly) < 0.0:
		var out := poly.duplicate()
		out.reverse()
		return out
	return poly


static func _h(model: Dictionary, p: Vector2) -> float:
	return RoofPieces.height_at(model, p)


static func _p3(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)


# --- ridge and hip caps, valley flashing -------------------------------------------

## How sharply the roof folds across the line at p: > 0 a ridge or hip, < 0 a
## valley, NAN off the roof.
static func _fold(model: Dictionary, p: Vector2, n: Vector2) -> float:
	var h := _h(model, p)
	var a := _h(model, p + n * PROBE_M)
	var b := _h(model, p - n * PROBE_M)
	if h == -INF or a == -INF or b == -INF:
		return NAN
	var f := h - (a + b) * 0.5
	# a STEP (one roof standing over another: a clerestory's edge, a taller block's
	# rake) is no fold: a fold shrinks with the probe, a step does not
	if absf(f) > CREASE_MIN_M:
		var a2 := _h(model, p + n * PROBE_M * 0.25)
		var b2 := _h(model, p - n * PROBE_M * 0.25)
		if a2 == -INF or b2 == -INF or absf(h - (a2 + b2) * 0.5) > absf(f) * 0.6:
			return NAN
	return f


static func _is_crease(model: Dictionary, p: Vector2, n: Vector2, valley: bool) -> bool:
	var f := _fold(model, p, n)
	if is_nan(f):
		return false
	return f < -CREASE_MIN_M if valley else f > CREASE_MIN_M


static func _creases(m: HouseMesh, model: Dictionary, cap_col: Color, valley_col: Color, stats: Dictionary) -> void:
	var done: Dictionary = {}
	for c: Dictionary in model.get("creases", []):
		var kind := str(c["kind"])
		if kind != "ridge" and kind != "hip" and kind != "valley":
			continue
		var a: Vector2 = c["a"]
		var b: Vector2 = c["b"]
		var ln := a.distance_to(b)
		if ln < 0.05:
			continue
		var d := (b - a) / ln
		var n := Vector2(-d.y, d.x)
		var valley := kind == "valley"
		# The model's ends come from samples: scan a little past both and keep
		# the stretches where the roof really folds.
		var margin := ln * 0.125 + 0.08
		var step := clampf(ln / 12.0, SCAN_STEP_M, 0.8)
		var steps := int(ceil((ln + margin * 2.0) / step))
		var run_start := NAN
		var prev_t := -margin
		var prev_ok := false
		for k in range(0, steps + 2):
			var t := minf(-margin + float(k) * step, ln + margin)
			var ok := k <= steps and _is_crease(model, a + d * t, n, valley)
			if ok and not prev_ok:
				run_start = t if k == 0 else _bisect(model, a, d, n, valley, prev_t, t)
			elif prev_ok and not ok:
				var run_end := _bisect(model, a, d, n, valley, t, prev_t)
				if run_end - run_start > 0.15:
					var p0 := a + d * run_start
					var p1 := a + d * run_end
					var key := "%d,%d,%d,%d" % [roundi(minf(p0.x, p1.x) * 50.0), roundi(minf(p0.y, p1.y) * 50.0),
						roundi(maxf(p0.x, p1.x) * 50.0), roundi(maxf(p0.y, p1.y) * 50.0)]
					if not done.has(key):
						done[key] = true
						_strip(m, model, p0, p1, n, valley, valley_col if valley else cap_col)
						stats["valleys" if valley else "caps"] += 1
						stats["valley_m" if valley else "cap_m"] += p0.distance_to(p1)
			prev_ok = ok
			prev_t = t


## Where the crease starts between `bad` (not a crease) and `good` (one).
static func _bisect(model: Dictionary, a: Vector2, d: Vector2, n: Vector2, valley: bool, bad: float, good: float) -> float:
	for _i in 5:
		var mid := (bad + good) * 0.5
		if _is_crease(model, a + d * mid, n, valley):
			good = mid
		else:
			bad = mid
	return good


## A folded strip over the crease from p0 to p1: two wings that lie on the two
## slopes. It is cut wherever the roof beside it bends (another piece's slope
## rising through it), so a wing never dips under the shingles.
static func _strip(m: HouseMesh, model: Dictionary, p0: Vector2, p1: Vector2, n: Vector2, valley: bool, col: Color) -> void:
	var ln := p0.distance_to(p1)
	var cuts := maxi(int(ceil(ln / SEG_MAX_M)), 1)
	for k in cuts:
		_strip_part(m, model, p0.lerp(p1, float(k) / float(cuts)), p0.lerp(p1, float(k + 1) / float(cuts)), n, valley, col, 0)


static func _strip_part(m: HouseMesh, model: Dictionary, q0: Vector2, q1: Vector2, n: Vector2, valley: bool,
		col: Color, depth: int) -> void:
	var half := VALLEY_HALF_M if valley else CAP_HALF_M
	var lift := VALLEY_LIFT_M if valley else CAP_LIFT_M
	var edge_lift := VALLEY_LIFT_M if valley else CAP_EDGE_LIFT_M
	if depth < 4 and q0.distance_to(q1) > 0.3:
		var qm := (q0 + q1) * 0.5
		for sg in [-1.0, 0.0, 1.0]:
			var off := n * (half * float(sg))
			var h0 := _h(model, q0 + off)
			var h1 := _h(model, q1 + off)
			var hm := _h(model, qm + off)
			if h0 == -INF or h1 == -INF or hm == -INF or absf(hm - (h0 + h1) * 0.5) > 0.004:
				_strip_part(m, model, q0, qm, n, valley, col, depth + 1)
				_strip_part(m, model, qm, q1, n, valley, col, depth + 1)
				return
	var hc0 := _h(model, q0)
	var hc1 := _h(model, q1)
	if hc0 == -INF or hc1 == -INF:
		return
	var c0 := _p3(q0, hc0 + lift)
	var c1 := _p3(q1, hc1 + lift)
	for sg in [-1.0, 1.0]:
		var off := n * (half * float(sg))
		var h0 := _h(model, q0 + off)
		var h1 := _h(model, q1 + off)
		if h0 == -INF or h1 == -INF:
			continue
		var e0 := _p3(q0 + off, h0 + edge_lift)
		var e1 := _p3(q1 + off, h1 + edge_lift)
		var nrm := (c1 - c0).cross(e0 - c0)
		if nrm.length_squared() < 1e-12:
			continue
		nrm = nrm.normalized()
		if nrm.y < 0.0:
			nrm = -nrm
		m.quad(SURFACE, c0, c1, e1, e0, nrm, col)
		if not valley:
			# the cap's edge: a thin face down to the shingles
			var drop := Vector3(0, CAP_EDGE_LIFT_M, 0)
			var side := Vector3(off.x, 0.0, off.y).normalized()
			m.quad(SURFACE, e0, e1, e1 - drop, e0 - drop, side, col.darkened(0.25))


# --- the outer edge -----------------------------------------------------------------

## The roof outline cut where the roof's lines cross it:
## [{a, b, d, out, ha, hb, kind: eave|rake|none, edge, first, last}].
static func _edge_segments(model: Dictionary, ol: PackedVector2Array) -> Array:
	var out: Array = []
	var n := ol.size()
	var lines: Array = model.get("lines", [])
	for i in n:
		var a := ol[i]
		var b := ol[(i + 1) % n]
		var ln := a.distance_to(b)
		if ln < 0.02:
			continue
		var d := (b - a) / ln
		var o := Vector2(d.y, -d.x)
		var ts: Array = [0.0, 1.0]
		for l: Vector3 in lines:
			var fa := l.x * a.x + l.y * a.y + l.z
			var fb := l.x * b.x + l.y * b.y + l.z
			if (fa > 1e-5 and fb < -1e-5) or (fa < -1e-5 and fb > 1e-5):
				var t := fa / (fa - fb)
				if t * ln > 0.02 and (1.0 - t) * ln > 0.02:
					ts.append(t)
		ts.sort()
		var first := true
		var start := out.size()
		for k in ts.size() - 1:
			var t0: float = ts[k]
			var t1: float = ts[k + 1]
			if (t1 - t0) * ln < 0.02:
				continue
			var q0 := a.lerp(b, t0)
			var q1 := a.lerp(b, t1)
			var inn := -o * 0.003
			var h0 := _h(model, q0 + d * 0.003 + inn)
			var h1 := _h(model, q1 - d * 0.003 + inn)
			var kind := "none"
			if h0 != -INF and h1 != -INF:
				var mid := (q0 + q1) * 0.5
				if absf(h1 - h0) < 0.004 + 0.01 * q0.distance_to(q1):
					var hin := _h(model, mid - o * 0.2)
					var hm := _h(model, mid + inn)
					kind = "eave" if (hin != -INF and hm != -INF and hin - hm > 0.02) else "level"
				else:
					kind = "rake"
			out.append({"a": q0, "b": q1, "d": d, "out": o, "ha": h0, "hb": h1, "kind": kind, "edge": i,
				"first": first, "last": false})
			first = false
		if out.size() > start:
			(out[out.size() - 1] as Dictionary)["last"] = true
	return out


## A metal drip edge on every covered outer edge: a leg on the roof and a lip
## down the face of the fascia.
static func _drip(m: HouseMesh, segs: Array, col: Color, stats: Dictionary) -> void:
	for s: Dictionary in segs:
		if str(s["kind"]) == "none":
			continue
		var a: Vector2 = s["a"]
		var b: Vector2 = s["b"]
		var o: Vector2 = s["out"]
		var o3 := Vector3(o.x, 0.0, o.y)
		var ha: float = s["ha"]
		var hb: float = s["hb"]
		var a_out := _p3(a + o * DRIP_OUT_M, ha + 0.006)
		var b_out := _p3(b + o * DRIP_OUT_M, hb + 0.006)
		var a_in := _p3(a - o * DRIP_ON_M, ha + 0.012)
		var b_in := _p3(b - o * DRIP_ON_M, hb + 0.012)
		m.quad(SURFACE, a_in, b_in, b_out, a_out, Vector3.UP, col)
		var dn := Vector3(0, DRIP_LIP_M, 0)
		m.quad(SURFACE, a_out, b_out, b_out - dn, a_out - dn, o3, col)
		stats["drip"] += 1


## Soffits: the underside of every overhang (what lies outside the walls),
## following the roof 3 cm under it. A porch's own roof is left to its ceiling.
static func _soffits(m: HouseMesh, model: Dictionary, ol: PackedVector2Array, foot: PackedVector2Array,
		col: Color, stats: Dictionary) -> void:
	var idx := Geometry2D.triangulate_polygon(ol)
	if idx.is_empty():
		return
	var tris: Array = []
	for t in range(0, idx.size(), 3):
		tris.append([ol[idx[t]], ol[idx[t + 1]], ol[idx[t + 2]]])
	tris = RoofPieces.split(tris, model)
	var porch: Dictionary = {}
	for pm: Dictionary in model["pieces"]:
		if str(pm["kind"]) == "porch":
			porch[str(pm["id"])] = true
	for tri: Array in tris:
		var tp := PackedVector2Array([tri[0], tri[1], tri[2]])
		if absf(_signed_area(tp)) < 1e-5:
			continue
		for part: PackedVector2Array in Geometry2D.clip_polygons(_ccw(tp), foot):
			if _signed_area(part) < 1e-4:
				continue
			var cen := Vector2.ZERO
			for q in part:
				cen += q
			cen /= float(part.size())
			if not porch.is_empty() and porch.has(RoofPieces.piece_at(model, cen)):
				continue
			var pi := Geometry2D.triangulate_polygon(part)
			for t in range(0, pi.size(), 3):
				var q0 := part[pi[t]]
				var q1 := part[pi[t + 1]]
				var q2 := part[pi[t + 2]]
				# each corner as the pieces over THIS triangle give it (as the roof
				# itself is drawn), and a soffit under every roof drawn below it
				var cc := (q0 + q1 + q2) / 3.0
				var layers: Array = [[RoofPieces.height_in(model, q0, cc), RoofPieces.height_in(model, q1, cc),
					RoofPieces.height_in(model, q2, cc)]]
				layers.append_array(RoofPieces.under_layers(model, [q0, q1, q2], cc))
				for hs: Array in layers:
					var h0 := float(hs[0])
					var h1 := float(hs[1])
					var h2 := float(hs[2])
					if h0 == -INF or h1 == -INF or h2 == -INF:
						continue
					var v0 := _p3(q0, h0 - SOFFIT_DROP_M)
					var v1 := _p3(q1, h1 - SOFFIT_DROP_M)
					var v2 := _p3(q2, h2 - SOFFIT_DROP_M)
					var nrm := (v1 - v0).cross(v2 - v0)
					if nrm.length_squared() < 1e-12:
						continue
					nrm = nrm.normalized()
					if nrm.y > 0.0:
						nrm = -nrm
					m.tri(SURFACE, v0, v1, v2, nrm, col)
				stats["soffit"] += 1


# --- gutters and downspouts ---------------------------------------------------------

## Eave runs: consecutive level eave segments of one outline edge.
## [{a, b, d, out, y, edge, start_vertex, end_vertex}].
static func eave_runs(segs: Array) -> Array:
	var runs: Array = []
	var cur: Dictionary = {}
	for s: Dictionary in segs:
		var joins := not cur.is_empty() and str(s["kind"]) == "eave" and int(cur["edge"]) == int(s["edge"]) \
			and (cur["b"] as Vector2).distance_to(s["a"]) < 1e-3 and absf(float(cur["y"]) - float(s["ha"])) < 0.006
		if joins:
			cur["b"] = s["b"]
			cur["end_vertex"] = bool(s["last"])
			continue
		if not cur.is_empty():
			runs.append(cur)
			cur = {}
		if str(s["kind"]) == "eave":
			cur = {"a": s["a"], "b": s["b"], "d": s["d"], "out": s["out"], "y": (float(s["ha"]) + float(s["hb"])) * 0.5,
				"edge": int(s["edge"]), "start_vertex": bool(s["first"]), "end_vertex": bool(s["last"])}
	if not cur.is_empty():
		runs.append(cur)
	return runs


## tan(half the turn) at the corner between two runs' directions: > 0 an outer
## corner (the gutter grows past it), < 0 an inner one.
static func _mitre(d0: Vector2, d1: Vector2) -> float:
	var turn := d0.angle_to(d1)       # CCW outline: a left turn is an outer corner
	return clampf(tan(turn * 0.5), -1.5, 1.5)


static func _gutters(m: HouseMesh, model: Dictionary, segs: Array, ol: PackedVector2Array, foot: PackedVector2Array,
		col: Color, ground_y: float, stats: Dictionary,
		below: PackedVector2Array = PackedVector2Array(), drop_m: float = 0.0) -> void:
	var runs := eave_runs(segs)
	var nr := runs.size()
	for i in nr:
		var r: Dictionary = runs[i]
		var a: Vector2 = r["a"]
		var b: Vector2 = r["b"]
		var ln := a.distance_to(b)
		if ln < GUTTER_MIN_M:
			continue
		var d: Vector2 = r["d"]
		var o: Vector2 = r["out"]
		# the neighbours at a shared outline corner, at the same height
		var ma := 0.0
		var mb := 0.0
		var cap_a := true
		var cap_b := true
		var inner_a := false
		var inner_b := false
		for j in nr:
			if j == i:
				continue
			var q: Dictionary = runs[j]
			if (q["a"] as Vector2).distance_to(q["b"]) < GUTTER_MIN_M or absf(float(q["y"]) - float(r["y"])) > 0.01:
				continue
			if bool(r["start_vertex"]) and (q["b"] as Vector2).distance_to(a) < 1e-3:
				ma = _mitre(q["d"], d)
				cap_a = false
				inner_a = ma < 0.0
			if bool(r["end_vertex"]) and (q["a"] as Vector2).distance_to(b) < 1e-3:
				mb = _mitre(d, q["d"])
				cap_b = false
				inner_b = mb < 0.0
		var y_rim := float(r["y"]) - GUTTER_DROP_M
		var sc := GUTTER_GAP_M + GUTTER_R_M
		_trough(m, a, b, d, o, y_rim, sc, ma, mb, cap_a, cap_b, col)
		stats["gutters"] += 1
		stats["gutter_m"] += ln
		if ln < SPOUT_MIN_RUN_M:
			continue
		# one downspout a run, at its end (never in an inner corner if the other end is free)
		var at_b := not inner_b or inner_a
		if inner_a and inner_b:
			continue
		var p := (b - d * SPOUT_INSET_M) if at_b else (a + d * SPOUT_INSET_M)
		# An upper storey: the downspout runs on down the storey below to the
		# ground. Where this wall hangs out past that storey (a box window) there
		# is no wall to carry one, and it gets none.
		var gy := ground_y
		if below.size() >= 3:
			if _wall_gap(p, foot, below) > SPOUT_WALL_REACH_M:
				continue
			gy -= drop_m
		_spout(m, p + o * sc, o, y_rim - GUTTER_R_M, foot, gy, col)
		stats["spouts"] += 1


## How far the storey below's wall is from this storey's wall point nearest p.
static func _wall_gap(p: Vector2, foot: PackedVector2Array, below: PackedVector2Array) -> float:
	var best := p
	var bd := INF
	for i in foot.size():
		var c := Geometry2D.get_closest_point_to_segment(p, foot[i], foot[(i + 1) % foot.size()])
		if c.distance_to(p) < bd:
			bd = c.distance_to(p)
			best = c
	var gap := INF
	for i in below.size():
		gap = minf(gap, Geometry2D.get_closest_point_to_segment(best, below[i], below[(i + 1) % below.size()]).distance_to(best))
	return gap


## A half-round trough from a to b: its back rim `GUTTER_GAP_M` off the edge
## line, both skins, mitred or capped ends.
static func _trough(m: HouseMesh, a: Vector2, b: Vector2, d: Vector2, o: Vector2, y_rim: float, sc: float,
		ma: float, mb: float, cap_a: bool, cap_b: bool, col: Color) -> void:
	var o3 := Vector3(o.x, 0.0, o.y)
	var d3 := Vector3(d.x, 0.0, d.y)
	var inner := col.darkened(0.35)
	var pa: Array = []      # [outer a, outer b, inner a, inner b, radial]
	for k in GUTTER_FACETS + 1:
		var th := PI + PI * float(k) / float(GUTTER_FACETS)
		var cs := cos(th)
		var sn := sin(th)
		var rad := o3 * cs + Vector3.UP * sn
		var row: Array = []
		for rr in [GUTTER_R_M, GUTTER_R_M - GUTTER_WALL_M]:
			var lat: float = sc + float(rr) * cs
			var y: float = y_rim + float(rr) * sn
			row.append(_p3(a + o * lat - d * (lat * ma), y))
			row.append(_p3(b + o * lat + d * (lat * mb), y))
		row.append(rad)
		pa.append(row)
	for k in GUTTER_FACETS:
		var r0: Array = pa[k]
		var r1: Array = pa[k + 1]
		var nrm := ((r0[4] as Vector3) + (r1[4] as Vector3)).normalized()
		m.quad(SURFACE, r0[0], r0[1], r1[1], r1[0], nrm, col)
		m.quad(SURFACE, r0[2], r0[3], r1[3], r1[2], -nrm, inner)
	# the two rims
	for k in [0, GUTTER_FACETS]:
		var r: Array = pa[k]
		m.quad(SURFACE, r[0], r[1], r[3], r[2], Vector3.UP, col)
	# end caps
	for e in 2:
		if (e == 0 and not cap_a) or (e == 1 and not cap_b):
			continue
		var nrm := -d3 if e == 0 else d3
		var centre := _p3((a if e == 0 else b) + o * sc, y_rim)
		for k in GUTTER_FACETS:
			m.tri(SURFACE, centre, (pa[k] as Array)[e], (pa[k + 1] as Array)[e], nrm, col)
			m.tri(SURFACE, centre, (pa[k] as Array)[e], (pa[k + 1] as Array)[e], -nrm, inner)


## A downspout from the gutter's outlet at `p` (plan), `y_out` (the trough's
## bottom): a short drop, a leg back to the wall when one is near, down the
## wall, and a kick-out at the foot.
static func _spout(m: HouseMesh, p: Vector2, o: Vector2, y_out: float, foot: PackedVector2Array,
		ground_y: float, col: Color) -> void:
	var y_foot := ground_y + SPOUT_FOOT_M
	if y_out - y_foot < 0.4:
		return
	# the nearest wall point
	var best := p
	var bd := INF
	var n := foot.size()
	for i in n:
		var c := Geometry2D.get_closest_point_to_segment(p, foot[i], foot[(i + 1) % n])
		var dd := c.distance_to(p)
		if dd < bd:
			bd = dd
			best = c
	var top := Vector3(p.x, y_out + 0.01, p.y)
	var neck := Vector3(p.x, y_out - 0.07, p.y)
	_duct(m, top, neck, o, col)
	var down := neck
	if bd < SPOUT_WALL_REACH_M and bd > SPOUT_T_M:
		var to_wall := (best - p) / bd
		var w := best - to_wall * (SPOUT_T_M * 0.5 + SPOUT_WALL_GAP_M)
		var run := p.distance_to(w)
		var fall := clampf(run * 0.9, 0.12, (neck.y - y_foot) * 0.5)
		down = Vector3(w.x, neck.y - fall, w.y)
		_duct(m, neck, down, o, col)
		o = -to_wall
	var base := Vector3(down.x, y_foot + 0.1, down.z)
	_duct(m, down, base, o, col)
	_duct(m, base, base + Vector3(o.x * 0.16, -0.1, o.y * 0.16), o, col)
	# two straps
	for f in [0.25, 0.8]:
		var y: float = lerpf(down.y, base.y, float(f))
		m.box(SURFACE, Vector3(down.x, y, down.z), Vector3(SPOUT_W_M + 0.02, 0.025, SPOUT_W_M + 0.02), col.darkened(0.15))


## A rectangular duct from p to q, its narrow side toward `o`.
static func _duct(m: HouseMesh, p: Vector3, q: Vector3, o: Vector2, col: Color) -> void:
	var ax := q - p
	if ax.length() < 1e-4:
		return
	var x := ax.normalized()
	var o3 := Vector3(o.x, 0.0, o.y)
	var side := x.cross(o3)
	if side.length_squared() < 1e-6:
		side = Vector3(-o.y, 0.0, o.x)
	side = side.normalized()
	var front := side.cross(x).normalized()
	m.obox(SURFACE, Transform3D(Basis(x, front, side), (p + q) * 0.5), Vector3(ax.length(), SPOUT_T_M, SPOUT_W_M), col)
