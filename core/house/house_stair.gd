class_name HouseStair
extends RefCounted

## A stair from one storey up to the next (F-043). Pure, autoload-free.
##
## The record (JSON-safe), kept in HouseDoc.stairs:
##   {id, storey (the lower one), shape, at: [x, z], yaw_deg, turn, turn_pct,
##    width_m, tread_m, radius_m, tread_deg, start_deg}
## Frame: house-local plan metres, Vector2(x, z). Angles are plan angles,
## yaw 0 = +x (east), 90 = +z. Left and right are as seen on the plan with
## north up, as you CLIMB: left of heading (1, 0) is (0, -1).
##
## Shapes: straight, landing (two flights in line with a landing), l (a
## quarter turn on a square landing), u (a switchback), wrap (three flights,
## two quarter turns the same way), spiral.
## Flights are laid out the way PalletRackBuilder lays out its stairs
## (stair_flight_counts, the landing rules): a flight of m risers has m - 1
## treads, the last step up is the landing or the floor above. `at` is the
## first riser's face, centred on the width, for the flight shapes, and the
## centre post for a spiral (`start_deg` = the plan angle of the first tread,
## `treads by angle` = tread_deg, the turn is `turn`).
##
## `solve` returns everything the 3D, the stairwell and the NPCs need.

const SHAPES := ["straight", "landing", "l", "u", "wrap", "spiral"]
const TURNS := ["left", "right"]
const WIDTH_M := 0.9
const TREAD_M := 0.27
const MAX_RISER_M := 0.19      ## IRC R311.7.5.1: 7 3/4" at most; 7.5" kept
const LANDING_MIN_M := 0.9144  ## 3 ft, as the pallet rack's landings
const U_GAP_M := 0.1
const HEADROOM_M := 2.0        ## clear height wanted over any step
const WELL_CLEAR_M := 0.05     ## the stairwell opening reaches this past the stair
const EXIT_M := 0.45           ## where a person stands just off the top step
const SPIRAL_R := 0.9
const SPIRAL_POST_R := 0.06
const SPIRAL_TREAD_DEG := 24.0
const SPIRAL_SEGS := 24


## The record with every field filled and clamped.
static func resolve(stair: Dictionary) -> Dictionary:
	var s := stair.duplicate(true)
	var shape := str(s.get("shape", "straight"))
	s["shape"] = shape if SHAPES.has(shape) else "straight"
	var turn := str(s.get("turn", "left"))
	s["turn"] = turn if TURNS.has(turn) else "left"
	var at: Array = s.get("at", [0.0, 0.0]) if s.get("at") is Array else [0.0, 0.0]
	s["at"] = [float(at[0]), float(at[1])]
	s["yaw_deg"] = float(s.get("yaw_deg", 0.0))
	s["turn_pct"] = clampf(float(s.get("turn_pct", 50.0)), 20.0, 80.0)
	s["width_m"] = clampf(float(s.get("width_m", WIDTH_M)), 0.6, 2.0)
	s["tread_m"] = clampf(float(s.get("tread_m", TREAD_M)), 0.2, 0.4)
	s["radius_m"] = clampf(float(s.get("radius_m", SPIRAL_R)), 0.5, 1.6)
	s["tread_deg"] = clampf(float(s.get("tread_deg", SPIRAL_TREAD_DEG)), 10.0, 45.0)
	s["start_deg"] = float(s.get("start_deg", 0.0))
	s["post_r"] = clampf(float(s.get("post_r", SPIRAL_POST_R)), 0.02, 0.3)
	return s


## Risers for a rise: the fewest that keep each under MAX_RISER_M.
static func riser_count(rise: float) -> int:
	return maxi(2, ceili(rise / MAX_RISER_M - 1e-6))


## Risers per flight, lowest flight first (PalletRackBuilder.stair_flight_counts
## read from the bottom). A stair too short for its flights has fewer.
static func flight_counts(n: int, shape: String, frac: float) -> Array:
	match shape:
		"landing", "l", "u":
			if n < 2:
				return [n]
			var low := clampi(roundi(float(n) * frac), 1, n - 1)
			return [low, n - low]
		"wrap":
			if n < 3:
				return flight_counts(n, "l", frac)
			var k1 := clampi(roundi(float(n) * frac), 2, n - 1)
			var k2 := clampi(roundi(float(k1) * 0.5), 1, k1 - 1)
			return [k2, k1 - k2, n - k1]
	return [n]


static func _left(d: Vector2) -> Vector2:
	return Vector2(d.y, -d.x)


static func _ccw(poly: PackedVector2Array) -> PackedVector2Array:
	var a := 0.0
	for i in poly.size():
		a += poly[i].cross(poly[(i + 1) % poly.size()])
	if a < 0.0:
		var r := poly.duplicate()
		r.reverse()
		return r
	return poly


## A rectangle from `p` for `len` along `d`, `w` wide about the centre line.
static func _rect(p: Vector2, d: Vector2, ln: float, w: float) -> PackedVector2Array:
	var n := _left(d) * (w * 0.5)
	return _ccw(PackedVector2Array([p - n, p + d * ln - n, p + d * ln + n, p + n]))


## The stair solved for floor-to-floor `level_h` and floor build-up `joist_m`.
static func solve(stair: Dictionary, level_h: float = 2.7, joist_m: float = 0.25) -> Dictionary:
	var s := resolve(stair)
	var n := riser_count(level_h)
	var riser := level_h / float(n)
	var out: Dictionary
	if str(s["shape"]) == "spiral":
		out = _solve_spiral(s, n, riser)
	else:
		out = _solve_flights(s, n, riser)
	out["shape"] = str(s["shape"])
	out["rise"] = level_h
	out["n"] = n
	out["riser"] = riser
	out["tread"] = float(s["tread_m"])
	out["width"] = float(s["width_m"]) if str(s["shape"]) != "spiral" else float(s["radius_m"])
	out["exit"] = (out["top"] as Vector2) + (out["top_dir"] as Vector2) * EXIT_M
	out["well"] = _well(out, level_h - joist_m - HEADROOM_M)
	return out


static func _solve_flights(s: Dictionary, n: int, riser: float) -> Dictionary:
	var w := float(s["width_m"])
	var tread := float(s["tread_m"])
	var counts := flight_counts(n, str(s["shape"]), float(s["turn_pct"]) / 100.0)
	var shape := str(s["shape"]) if counts.size() > 1 else "straight"
	var at: Array = s["at"]
	var foot := Vector2(float(at[0]), float(at[1]))
	var dir := Vector2.from_angle(deg_to_rad(float(s["yaw_deg"])))
	var y := 0.0
	var flights: Array = []
	var landings: Array = []
	var walk: Array = []
	var footprint: Array = []
	var top := foot
	for i in counts.size():
		var m: int = counts[i]
		var run := float(maxi(m - 1, 0)) * tread
		top = foot + dir * run
		var poly := _rect(foot, dir, run, w) if run > 1e-6 else PackedVector2Array()
		flights.append({"foot": foot, "dir": dir, "m": m, "y0": y, "y1": y + riser * m,
			"run": run, "poly": poly})
		if not poly.is_empty():
			footprint.append(poly)
		for k in range(m + 1):
			var q := foot + dir * (float(k - 1) * tread)
			walk.append(Vector3(q.x, y + riser * float(k), q.y))
		y += riser * float(m)
		if i == counts.size() - 1:
			break
		var sv := _left(dir) if str(s["turn"]) == "left" else -_left(dir)
		var lpoly: PackedVector2Array
		var lc: Vector2
		var next_foot: Vector2
		var next_dir := dir
		match shape:
			"landing":
				var ld := maxf(w, LANDING_MIN_M)
				lpoly = _rect(top, dir, ld, w)
				lc = top + dir * (ld * 0.5)
				next_foot = top + dir * ld
			"u":
				var span := w + U_GAP_M
				var a0 := top - sv * (w * 0.5)
				var a1 := top + sv * (span + w * 0.5)
				lpoly = _ccw(PackedVector2Array([a0, a1, a1 + dir * w, a0 + dir * w]))
				lc = top + dir * (w * 0.5) + sv * (span * 0.5)
				next_foot = top + sv * span
				next_dir = -dir
			_:
				# l and wrap: a quarter turn on a square landing.
				lpoly = _rect(top, dir, w, w)
				lc = top + dir * (w * 0.5)
				next_dir = sv
				next_foot = top + dir * (w * 0.5) + sv * (w * 0.5)
		landings.append({"poly": lpoly, "y": y, "c": lc})
		footprint.append(lpoly)
		walk.append(Vector3(lc.x, y, lc.y))
		foot = next_foot
		dir = next_dir
	var first: Dictionary = flights[0]
	var q0 := (first["foot"] as Vector2) - (first["dir"] as Vector2) * tread
	return {"flights": flights, "landings": landings, "footprint": footprint, "walk": walk,
		"bottom": q0, "bottom_dir": first["dir"], "top": top, "top_dir": dir, "spiral": {}}


static func _solve_spiral(s: Dictionary, n: int, riser: float) -> Dictionary:
	var at: Array = s["at"]
	var c := Vector2(float(at[0]), float(at[1]))
	var r := float(s["radius_m"])
	var pr := float(s["post_r"])
	var td := float(s["tread_deg"])
	var sgn := -1.0 if str(s["turn"]) == "left" else 1.0
	var a0 := float(s["start_deg"])
	var treads: Array = []
	var footprint_poly := PackedVector2Array()
	for i in SPIRAL_SEGS:
		footprint_poly.append(c + Vector2.from_angle(TAU * float(i) / float(SPIRAL_SEGS)) * r)
	for j in range(1, n):
		var ang0 := a0 + sgn * float(j - 1) * td
		var ang1 := a0 + sgn * float(j) * td
		var wedge := PackedVector2Array()
		for k in range(5):
			var f := float(k) / 4.0
			wedge.append(c + Vector2.from_angle(deg_to_rad(lerpf(ang0, ang1, f))) * r)
		for k in range(4, -1, -1):
			var f2 := float(k) / 4.0
			wedge.append(c + Vector2.from_angle(deg_to_rad(lerpf(ang0, ang1, f2))) * pr)
		treads.append({"a0": ang0, "a1": ang1, "y": riser * float(j), "poly": _ccw(wedge)})
	var walk_r := pr + (r - pr) * 0.6
	var walk: Array = []
	for k in range(n + 1):
		var q := c + Vector2.from_angle(deg_to_rad(a0 + sgn * (float(k) - 0.5) * td)) * walk_r
		walk.append(Vector3(q.x, riser * float(k), q.y))
	var a_top := a0 + sgn * float(n - 1) * td
	var top_dir := Vector2.from_angle(deg_to_rad(a_top))
	var bottom_dir := Vector2.from_angle(deg_to_rad(a0))
	return {"flights": [], "landings": [], "footprint": [footprint_poly], "walk": walk,
		"bottom": c + bottom_dir * r, "bottom_dir": -bottom_dir,
		"top": c + top_dir * r, "top_dir": top_dir,
		"spiral": {"centre": c, "radius": r, "post_r": pr, "turn_sgn": sgn, "start_deg": a0,
			"tread_deg": td, "treads": treads}}


## The opening in the floor above: every part of the stair whose steps stand
## higher than `thr` (so under 2 m of clear height remains), grown by
## WELL_CLEAR_M and merged. CCW outlines only.
static func _well(sol: Dictionary, thr: float) -> Array:
	var pieces: Array = []
	if str(sol["shape"]) == "spiral":
		var sp: Dictionary = sol["spiral"]
		var any_high := false
		for t: Dictionary in sp["treads"]:
			if float(t["y"]) > thr + 1e-9:
				any_high = true
		if any_high:
			var circle := PackedVector2Array()
			var rr := float(sp["radius"]) + WELL_CLEAR_M
			for i in SPIRAL_SEGS:
				circle.append((sp["centre"] as Vector2) + Vector2.from_angle(TAU * float(i) / float(SPIRAL_SEGS)) * rr)
			return [circle]
		return []
	var tread := float(sol["tread"])
	var riser := float(sol["riser"])
	var w := float(sol["width"])
	for f: Dictionary in sol["flights"]:
		var m: int = f["m"]
		var j0 := 0
		for j in range(1, m):
			if float(f["y0"]) + riser * float(j) > thr + 1e-9:
				j0 = j
				break
		if j0 == 0:
			continue
		var s0 := float(j0 - 1) * tread
		pieces.append(_rect((f["foot"] as Vector2) + (f["dir"] as Vector2) * s0,
			f["dir"], float(f["run"]) - s0, w))
	for l: Dictionary in sol["landings"]:
		if float(l["y"]) > thr + 1e-9:
			pieces.append(l["poly"])
	var grown: Array = []
	for p: PackedVector2Array in pieces:
		for g: PackedVector2Array in Geometry2D.offset_polygon(p, WELL_CLEAR_M, Geometry2D.JOIN_MITER):
			grown.append(g)
	var merged: Array = []
	for g: PackedVector2Array in grown:
		var cur := g
		var rest: Array = []
		for m_poly: PackedVector2Array in merged:
			var u: Array = Geometry2D.merge_polygons(cur, m_poly)
			if u.size() == 1 or (u.size() > 1 and _area(u[1]) < 0.0):
				cur = u[0]
			else:
				rest.append(m_poly)
		rest.append(cur)
		merged = rest
	var out: Array = []
	for p: PackedVector2Array in merged:
		if _area(p) > 1e-6:
			out.append(p)
	return out


static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		a += poly[i].cross(poly[(i + 1) % poly.size()])
	return a * 0.5
