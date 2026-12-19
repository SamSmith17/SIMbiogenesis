class_name HouseStairs
extends RefCounted

## Draws and collides a solved HouseStair (F-043 Phase 3). Pure: it fills a
## HouseMesh. `sol` is HouseDoc.stair_solved (plan coordinates, heights from
## the lower floor), `fy` the lower floor's height in the house frame.
##
## The picture: treads, risers, two stringers, a rail each side with a newel at
## each end, landings as slabs; a spiral has its wedge treads, risers, a centre
## post and an outer rail. The collision is a ramp slab a hair under the
## nosings for every flight (a smooth walk up, the player's step climb does the
## rest), slabs for the landings, and a solid under each spiral tread.

const WOOD := Color(0.50, 0.36, 0.22)
const DARK := Color(0.34, 0.24, 0.15)
const RAIL := Color(0.28, 0.20, 0.13)
const TREAD_T := 0.04
const RISER_T := 0.02
const NOSE_M := 0.025
const STRINGER_H := 0.22
const STRINGER_T := 0.04
const RAIL_H := 0.9
const RAMP_T := 0.2
const RAMP_DROP := 0.05       ## the ramp's top lies this far under the nosing line
const LANDING_T := 0.12
const TRIM := "trim"


## `rails` false leaves the side rails to the caller (a deck's stair draws its own,
## with balusters and a gap in the deck's guard: HouseOutdoorBuilder).
static func emit(m: HouseMesh, sol: Dictionary, fy: float, rails: bool = true) -> void:
	if sol.is_empty():
		return
	if str(sol["shape"]) == "spiral":
		_emit_spiral(m, sol, fy)
	else:
		_emit_flights(m, sol, fy, rails)


static func collision(m: HouseMesh, sol: Dictionary, fy: float) -> void:
	if sol.is_empty():
		return
	if str(sol["shape"]) == "spiral":
		_collide_spiral(m, sol, fy)
	else:
		_collide_flights(m, sol, fy)


# --- flights --------------------------------------------------------------------

static func _pt(foot: Vector2, dir: Vector2, s: float, lat: float, y: float) -> Vector3:
	var p := Vector2(-dir.y, dir.x)
	var q := foot + dir * s + p * lat
	return Vector3(q.x, y, q.y)


static func _frame(dir: Vector2) -> Basis:
	var d3 := Vector3(dir.x, 0.0, dir.y)
	return Basis(d3, Vector3.UP, d3.cross(Vector3.UP))


static func _emit_flights(m: HouseMesh, sol: Dictionary, fy: float, rails: bool = true) -> void:
	var tread := float(sol["tread"])
	var riser := float(sol["riser"])
	var w := float(sol["width"])
	for f: Dictionary in sol["flights"]:
		var foot: Vector2 = f["foot"]
		var dir: Vector2 = f["dir"]
		var n: int = f["m"]
		var y0 := fy + float(f["y0"])
		var run := float(f["run"])
		var basis := _frame(dir)
		for k in range(1, n + 1):
			var sk := float(k - 1) * tread
			var yk := y0 + float(k) * riser
			if k < n:
				var s0 := sk - NOSE_M
				var s1 := sk + tread
				m.obox(TRIM, Transform3D(basis, _pt(foot, dir, (s0 + s1) * 0.5, 0.0, yk - TREAD_T * 0.5)),
					Vector3(s1 - s0, TREAD_T, w), WOOD)
			m.obox(TRIM, Transform3D(basis, _pt(foot, dir, sk - RISER_T * 0.5, 0.0, y0 + (float(k) - 0.5) * riser)),
				Vector3(RISER_T, riser, w), WOOD)
		var s_a := -tread
		var y_a := y0
		var y_b := y0 + float(n) * riser
		var slope := (y_b - y_a) / maxf(run - s_a, 0.01)
		var s_r := s_a * 0.5
		for side in [-1.0, 1.0]:
			var lat: float = side * (w * 0.5 + 0.02)
			m.bar(TRIM, _pt(foot, dir, s_a, lat, y_a - STRINGER_H * 0.5),
				_pt(foot, dir, run, lat, y_b - STRINGER_H * 0.5), STRINGER_T, STRINGER_H, DARK)
			if not rails:
				continue
			var y_r := y_a + slope * (s_r - s_a)
			var style := str(sol.get("rail", "bars"))
			if style != "bars":
				HouseRails.emit(m, _pt(foot, dir, s_r, lat, y_r), _pt(foot, dir, run, lat, y_b), RAIL_H, style, RAIL)
				continue
			m.bar(TRIM, _pt(foot, dir, s_r, lat, y_r + RAIL_H), _pt(foot, dir, run, lat, y_b + RAIL_H),
				0.05, 0.05, RAIL)
			m.bar(TRIM, _pt(foot, dir, s_r, lat, y_r + RAIL_H * 0.5),
				_pt(foot, dir, run, lat, y_b + RAIL_H * 0.5), 0.03, 0.03, RAIL)
			for ps in [s_r, run]:
				var s: float = ps
				var base := _pt(foot, dir, s, lat, y_a + slope * (s - s_a))
				m.box(TRIM, base + Vector3(0, (RAIL_H + 0.1) * 0.5, 0), Vector3(0.07, RAIL_H + 0.1, 0.07), RAIL)
	for l: Dictionary in sol["landings"]:
		m.prism(TRIM, l["poly"], fy + float(l["y"]) - LANDING_T, fy + float(l["y"]), WOOD)


static func _collide_flights(m: HouseMesh, sol: Dictionary, fy: float) -> void:
	var tread := float(sol["tread"])
	var riser := float(sol["riser"])
	var w := float(sol["width"])
	var ang := atan2(riser, tread)
	var shift := RAMP_DROP + RAMP_T * 0.5 / cos(ang)
	for f: Dictionary in sol["flights"]:
		var foot: Vector2 = f["foot"]
		var dir: Vector2 = f["dir"]
		var n: int = f["m"]
		var y0 := fy + float(f["y0"])
		var run := float(f["run"])
		m.bar("col", _pt(foot, dir, -tread, 0.0, y0 - shift),
			_pt(foot, dir, run, 0.0, y0 + float(n) * riser - shift), w, RAMP_T, WOOD)
	for l: Dictionary in sol["landings"]:
		m.prism("col", l["poly"], fy + float(l["y"]) - RAMP_T, fy + float(l["y"]), WOOD)


# --- spiral ----------------------------------------------------------------------

static func _circle(c: Vector2, r: float, n: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n:
		out.append(c + Vector2.from_angle(TAU * float(i) / float(n)) * r)
	return out


static func _emit_spiral(m: HouseMesh, sol: Dictionary, fy: float) -> void:
	var sp: Dictionary = sol["spiral"]
	var c: Vector2 = sp["centre"]
	var r := float(sp["radius"])
	var pr := float(sp["post_r"])
	var sgn := float(sp["turn_sgn"])
	var a0 := float(sp["start_deg"])
	var td := float(sp["tread_deg"])
	var riser := float(sol["riser"])
	var n: int = sol["n"]
	var treads: Array = sp["treads"]
	var style := str(sol.get("rail", "bars"))
	var rd: Dictionary = sp.get("run", {})
	var rr := r - 0.03
	# the handrail's last point so far: the run's rail carries on from it
	var rail_end := Vector3.ZERO
	var has_end := false
	for t: Dictionary in treads:
		m.prism(TRIM, t["poly"], fy + float(t["y"]) - TREAD_T, fy + float(t["y"]), WOOD)
	for j in range(1, n + 1):
		var ang := a0 + sgn * float(j - 1) * td
		var u := Vector2.from_angle(deg_to_rad(ang))
		var u3 := Vector3(u.x, 0.0, u.y)
		var xf := Transform3D(Basis(u3, Vector3.UP, u3.cross(Vector3.UP)),
			Vector3(c.x + u.x * (pr + r) * 0.5, fy + (float(j) - 0.5) * riser, c.y + u.y * (pr + r) * 0.5))
		m.obox(TRIM, xf, Vector3(r - pr, riser, RISER_T), WOOD)
	m.prism(TRIM, _circle(c, pr, 12), fy, fy + float(sol["rise"]) + 1.05, DARK)
	if style != "none":
		# ONE handrail round the outside: a post on every step, the rail from step to
		# step, then level round the landing (the landing's own arc is left open where a
		# straight landing leaves across it)
		var pts: Array = []          # [point at tread height, post?]
		for t: Dictionary in treads:
			var ty := fy + float(t["y"])
			if bool(t.get("landing", false)):
				if rd.is_empty():
					var la0 := float(t["a0"])
					var la1 := float(t["a1"])
					var ls := maxi(ceili(absf(la1 - la0) / 15.0), 1)
					for lk in range(ls + 1):
						var lu := Vector2.from_angle(deg_to_rad(lerpf(la0, la1, float(lk) / float(ls))))
						pts.append([Vector3(c.x + lu.x * rr, ty, c.y + lu.y * rr), lk == ls])
				else:
					var lu0 := Vector2.from_angle(deg_to_rad(float(t["a0"])))
					pts.append([Vector3(c.x + lu0.x * rr, ty, c.y + lu0.y * rr), true])
				continue
			var ta := float(t["a0"])
			var tb := float(t["a1"])
			# long steps get the rail bent round them, not a chord across the corner
			var sub := maxi(ceili(absf(tb - ta) / 15.0), 1)
			for sk in range(sub):
				var uu := Vector2.from_angle(deg_to_rad(lerpf(ta, tb, (float(sk) + 0.5) / float(sub))))
				# the rail climbs evenly (a helix), not in steps
				var hy := ty - riser * 0.5 + riser * (float(sk) + 0.5) / float(sub)
				pts.append([Vector3(c.x + uu.x * rr, hy, c.y + uu.y * rr), sk == 0, ty])
		var up := Vector3(0, RAIL_H, 0)
		for k in pts.size():
			var q: Vector3 = pts[k][0]
			if bool(pts[k][1]):
				var py: float = float(pts[k][2]) if (pts[k] as Array).size() > 2 else q.y
				var ptop := q.y + RAIL_H
				m.box(TRIM, Vector3(q.x, (py + ptop) * 0.5, q.z), Vector3(0.04, ptop - py, 0.04), RAIL)
			if k == 0:
				continue
			var p: Vector3 = pts[k - 1][0]
			m.bar(TRIM, p + up, q + up, 0.05, 0.05, RAIL)
			match style:
				"balusters":
					for bi in [0.33, 0.66]:
						var bq: Vector3 = p.lerp(q, float(bi))
						m.box(TRIM, bq + up * 0.5, Vector3(0.02, RAIL_H - 0.06, 0.02), RAIL)
				"cable":
					for ci in HouseRails.CABLES:
						var cf := 0.12 + 0.165 * float(ci)
						m.bar(TRIM, p + up * cf, q + up * cf, 0.012, 0.012, HouseRails.CABLE_COL)
				"glass":
					var gd := Vector3(q.x - c.x, 0.0, q.z - c.y).normalized()
					m.quad2("glass", p + up * 0.08, q + up * 0.08, q + up * 0.95, p + up * 0.95, gd, HouseRails.GLASS_COL)
				_:
					m.bar(TRIM, p + up * 0.45, q + up * 0.45, 0.03, 0.03, RAIL)
		if not pts.is_empty():
			rail_end = pts[pts.size() - 1][0]
			has_end = true
	if not rd.is_empty():
		# the straight top landing, and a rail down each side for as far as it stands over
		# the opening (past the opening's edge it lies on the floor above and needs none)
		var ry := fy + float(rd["y"]) + 0.004
		m.prism(TRIM, rd["poly"], ry - TREAD_T, ry, WOOD)
		if style == "none":
			return
		var rp0: Vector2 = rd["p0"]
		var rdir: Vector2 = rd["dir"]
		var rside := Vector2(-rdir.y, rdir.x) * (float(rd["w"]) * 0.5 - 0.03)
		var open: Array = sol.get("open_above", [])
		var near_sd := 0.0
		if has_end:
			var e2 := Vector2(rail_end.x, rail_end.z)
			near_sd = 1.0 if e2.distance_to(rp0 + rside) < e2.distance_to(rp0 - rside) else -1.0
		for sd in [-1.0, 1.0]:
			var e0: Vector2 = rp0 + rside * float(sd) + rdir * 0.04
			var ln := float(rd["len"])
			if not open.is_empty():
				var last := -1.0
				var steps := maxi(ceili(ln / 0.04), 1)
				for k in range(steps + 1):
					var d := ln * float(k) / float(steps)
					var q2: Vector2 = rp0 + rside * float(sd) + rdir * d
					var inside := false
					for op: Variant in open:
						if op is PackedVector2Array and Geometry2D.is_point_in_polygon(q2, op):
							inside = true
							break
					if not inside and last >= 0.0:
						break
					if inside:
						last = d
				ln = last
			if ln < 0.12:
				continue
			var e1: Vector2 = rp0 + rside * float(sd) + rdir * ln
			HouseRails.emit(m, Vector3(e0.x, ry, e0.y), Vector3(e1.x, ry, e1.y), RAIL_H, style, RAIL)
			if has_end and float(sd) == near_sd:
				# the stair's handrail carries on into this side
				m.bar(TRIM, rail_end + Vector3(0, RAIL_H, 0), Vector3(e0.x, ry + RAIL_H, e0.y), 0.05, 0.05, RAIL)


static func _collide_spiral(m: HouseMesh, sol: Dictionary, fy: float) -> void:
	var sp: Dictionary = sol["spiral"]
	var rd: Dictionary = sp.get("run", {})
	if not rd.is_empty():
		m.prism("col", rd["poly"], fy + float(rd["y"]) - RAMP_T, fy + float(rd["y"]), WOOD)
	var c: Vector2 = sp["centre"]
	var sgn := float(sp["turn_sgn"])
	var riser := float(sol["riser"])
	for t: Dictionary in sp["treads"]:
		# A ramp: it rises from the last tread's height at the tread's start to its own
		# at its end, so a body (which cannot step) walks round the spiral.
		var poly: PackedVector2Array = HouseGeo.ccw(t["poly"])
		var a0 := float(t["a0"])
		var span := absf(float(t["a1"]) - a0)
		var top: Array = []
		for v: Vector2 in poly:
			var f := 0.5
			if v.distance_to(c) > 1e-4:
				f = clampf(wrapf(rad_to_deg((v - c).angle()) - a0, -180.0, 180.0) * sgn / maxf(span, 1e-3), 0.0, 1.0)
			if bool(t.get("landing", false)):
				f = 1.0
			top.append(Vector3(v.x, fy + float(t["y"]) - riser * (1.0 - f), v.y))
		for i in range(1, top.size() - 1):
			m.tri("col", top[0], top[i], top[i + 1], Vector3.UP, WOOD)
		var n := top.size()
		for i in n:
			var a: Vector3 = top[i]
			var b: Vector3 = top[(i + 1) % n]
			var out := Vector3(b.z - a.z, 0.0, a.x - b.x).normalized()
			m.quad("col", a, b, b - Vector3(0, 0.25, 0), a - Vector3(0, 0.25, 0), out, WOOD)
		var lo: Array = []
		for q: Vector3 in top:
			lo.append(q - Vector3(0, 0.25, 0))
		for i in range(1, lo.size() - 1):
			m.tri("col", lo[0], lo[i], lo[i + 1], Vector3.DOWN, WOOD)
	m.prism("col", _circle(sp["centre"], float(sp["post_r"]), 10), fy, fy + float(sol["rise"]), WOOD)
