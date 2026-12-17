class_name HouseOutdoorBuilder
extends RefCounted

## The 3D of HouseOutdoor's decks, porches and pergolas (F-057 phase 4): the
## drawn mesh (surfaces "wood" and "trim") and the walk-in collision (surface
## "col"). Pure, autoload-free; every triangle goes through HouseMesh.tri, so
## each one is wound clockwise from its hand-written normal. `fs` is the floor
## step: how far the house floor (y = 0) stands over the ground (y = -fs).

const WOOD := Color(0.62, 0.47, 0.32)
const WOOD_DARK := Color(0.42, 0.31, 0.21)
const PAINT := Color(0.93, 0.92, 0.89)
const CLOTH := Color(0.88, 0.84, 0.72)
const RIM_H := 0.2
const POST_W := 0.14
const POST_BELOW := 0.3
const RAIL_POST_W := 0.07
const BALUSTER_W := 0.03
const BALUSTER_CLEAR_MAX := 0.1    ## IRC R312.1.3: under 4 in (0.1016 m) clear between balusters
const RAIL_BOTTOM_Y := 0.09        ## the bottom rail's middle over the deck (under 4 in clear below it)
const BOARD_W := 0.14              ## a 5/4 x 6 deck board with its gap
const BOARD_GAP := 0.008
const BOARD_T := 0.028
const BOARD_LEN := 3.6
const MAX_BOARD_ROWS := 120
const JOIST_W := 0.045
const FOOTING_W := 0.32
const FOOTING_H := 0.1
const CONCRETE := Color(0.62, 0.61, 0.58)
const CEILING := Color(0.86, 0.90, 0.90)      ## a pale haint-blue porch ceiling
const BEAD_W := 0.09
const BEAD_GROOVE_W := 0.008
const RAFTER_W := 0.045
const RAFTER_H := 0.14
const RAFTER_TAIL_M := 0.3
const BEAM_TAIL_M := 0.22
const PURLIN_GAP_M := 0.35
const PURLIN_TAIL_M := 0.15
const CLOTH_INSET_M := 0.05
const CLOTH_SAG_M := 0.11
const CLOTH_SEGS := 4
const RAIL_POST_GAP := 1.2
const RAIL_T := 0.045
const RAIL_BOX_T := 0.08
const CEIL_T := 0.1


static func board_color(o: Dictionary) -> Color:
	match str(o.get("board", "wood")):
		"grey":
			return Color(0.50, 0.49, 0.47)
		"dark":
			return WOOD_DARK
		"paint":
			return PAINT
	return WOOD


## The drawn parts of every object in the doc, into `m`.
static func emit(m: HouseMesh, doc: Dictionary, fs: float) -> void:
	for o: Dictionary in HouseOutdoor.list(doc):
		m.c0 = Color(0, 0, 0, 0)
		m.c1 = Color(0, 0, 0, 0)
		match str(o["kind"]):
			"pergola":
				_pergola(m, doc, o, fs)
			_:
				_floor(m, doc, o, fs)
				if str(o["kind"]) == "porch" and bool(o.get("roof", true)):
					_porch_roof(m, doc, o, fs)
		for s: Variant in o.get("stairs", []):
			var sol := HouseOutdoor.stair_solved_fs(doc, fs, str(o["id"]), str((s as Dictionary)["id"]))
			if not sol.is_empty():
				HouseStairs.emit(m, sol, -fs)


static func _floor(m: HouseMesh, doc: Dictionary, o: Dictionary, fs: float) -> void:
	var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
	var top := float(o.get("top_m", 0.0))
	var col := board_color(o)
	_decking(m, poly, top, col)
	# under the boards: the shadow seen through the gaps, and their underside
	m.fill("wood", poly, [], top - BOARD_T * 0.5, true, col.darkened(0.78))
	m.fill("wood", poly, [], top - BOARD_T, false, col.darkened(0.5))
	var frame_h := RIM_H - BOARD_T
	var frame_y := top - BOARD_T - frame_h * 0.5
	for i in poly.size():
		var f := HouseOutdoor.edge_frame(o, i)
		var out: Vector2 = f["out"]
		var p0: Vector2 = (f["p0"] as Vector2) - out * (JOIST_W * 0.5)
		var p1: Vector2 = (f["p1"] as Vector2) - out * (JOIST_W * 0.5)
		# the rim joist (a ledger where the edge is on the house)
		m.bar("wood", Vector3(p0.x, frame_y, p0.y), Vector3(p1.x, frame_y, p1.y), JOIST_W, frame_h, WOOD_DARK)
		if not HouseOutdoor.touches_house(doc, o, i):
			# the boards' cut ends and edges over the rim
			m.wall_quad("wood", f["p0"], f["p1"], top - BOARD_T, top, out, col.darkened(0.16))
	var jn := 0
	for j: Array in HouseOutdoor.joists(o):
		jn += 1
		m.bar("wood", Vector3((j[0] as Vector2).x, frame_y, (j[0] as Vector2).y),
			Vector3((j[1] as Vector2).x, frame_y, (j[1] as Vector2).y), JOIST_W, frame_h,
			WOOD_DARK.lightened(0.10 if jn % 2 == 0 else 0.04))
	for q: Vector2 in HouseOutdoor.posts(doc, o):
		m.box("wood", Vector3(q.x, (top + (-fs - POST_BELOW)) * 0.5 - RIM_H * 0.5, q.y),
			Vector3(POST_W, top - RIM_H - (-fs - POST_BELOW), POST_W), WOOD_DARK)
		_footing(m, q, fs)
	for r: Array in HouseOutdoor.rail_runs(doc, fs, o):
		_rail(m, r[0], r[1], top)


## A concrete pad where a post meets the ground.
static func _footing(m: HouseMesh, q: Vector2, fs: float) -> void:
	m.box("wood", Vector3(q.x, -fs + FOOTING_H * 0.5 - 0.02, q.y), Vector3(FOOTING_W, FOOTING_H, FOOTING_W), CONCRETE)


## The deck boards: rows along the long side, `BOARD_GAP` apart, butt joints
## staggered row to row, each board a little lighter or darker than the next.
static func _decking(m: HouseMesh, poly: PackedVector2Array, top: float, col: Color) -> void:
	var ax := HouseOutdoor.axis_of(poly)
	var across := Vector2(-ax.y, ax.x)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q in poly:
		lo = Vector2(minf(lo.x, q.dot(ax)), minf(lo.y, q.dot(across)))
		hi = Vector2(maxf(hi.x, q.dot(ax)), maxf(hi.y, q.dot(across)))
	var rows := maxi(int(ceil((hi.y - lo.y) / BOARD_W)), 1)
	if rows > MAX_BOARD_ROWS:
		m.fill("wood", poly, [], top, true, col)
		return
	var pitch := (hi.y - lo.y) / float(rows)
	for k in rows:
		var c0 := lo.y + pitch * float(k) + BOARD_GAP * 0.5
		var c1 := lo.y + pitch * float(k + 1) - BOARD_GAP * 0.5
		# butt joints: every BOARD_LEN, shifted a third of a board row to row
		var s := lo.x - BOARD_LEN + fposmod(float(k % 3) * BOARD_LEN / 3.0 + float(k % 2) * 0.4, BOARD_LEN)
		var seg := 0
		while s < hi.x:
			var s0 := maxf(s + BOARD_GAP * 0.5, lo.x - 0.01)
			var s1 := minf(s + BOARD_LEN - BOARD_GAP * 0.5, hi.x + 0.01)
			s += BOARD_LEN
			seg += 1
			if s1 - s0 < 0.02:
				continue
			var rect := PackedVector2Array([ax * s0 + across * c0, ax * s1 + across * c0,
				ax * s1 + across * c1, ax * s0 + across * c1])
			var shade := float((k * 7919 + seg * 104729) % 17) / 16.0
			var bc := col.darkened(0.10 * shade) if shade < 0.6 else col.lightened(0.07 * (shade - 0.6))
			for part: PackedVector2Array in Geometry2D.intersect_polygons(poly, rect):
				if absf(HouseGeo.area(part)) < 1e-4:
					continue
				m.fill("wood", HouseGeo.ccw(part), [], top, true, bc)


## Where the balusters of one bay stand, measured from the bay's start: the
## clear gap between two of them, and to the posts at both ends, is never over
## `BALUSTER_CLEAR_MAX` (IRC R312.1.3: a 4 inch sphere must not pass).
static func baluster_offsets(bay_len: float, post_w: float = RAIL_POST_W) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var clear := bay_len - post_w
	if clear <= BALUSTER_CLEAR_MAX:
		return out
	var n := int(ceil((clear - BALUSTER_CLEAR_MAX) / (BALUSTER_W + BALUSTER_CLEAR_MAX) - 1e-6))
	n = maxi(n, 1)
	var gap := (clear - float(n) * BALUSTER_W) / float(n + 1)
	for k in n:
		out.append(post_w * 0.5 + gap * float(k + 1) + BALUSTER_W * (float(k) + 0.5))
	return out


## One run of guard: a cap rail over a top rail, a bottom rail, posts with
## caps, and balusters no more than 4 inches apart.
static func _rail(m: HouseMesh, p: Vector2, q: Vector2, top: float) -> void:
	var ln := p.distance_to(q)
	if ln < 0.05:
		return
	var d := (q - p) / ln
	var d3 := Vector3(d.x, 0.0, d.y)
	var side := Vector3(-d.y, 0.0, d.x)
	var rh := HouseOutdoor.RAIL_H
	var shade := PAINT.darkened(0.07)
	m.bar("trim", Vector3(p.x, top + rh, p.y), Vector3(q.x, top + rh, q.y), 0.11, 0.032, PAINT)
	m.bar("trim", Vector3(p.x, top + rh - 0.05, p.y), Vector3(q.x, top + rh - 0.05, q.y), 0.04, 0.07, shade)
	m.bar("trim", Vector3(p.x, top + RAIL_BOTTOM_Y, p.y), Vector3(q.x, top + RAIL_BOTTOM_Y, q.y), 0.04, 0.07, shade)
	var np := maxi(int(ceil(ln / RAIL_POST_GAP)), 1)
	var bay := ln / float(np)
	for k in range(0, np + 1):
		var c := p + d * (bay * float(k))
		m.box("trim", Vector3(c.x, top + (rh - 0.02) * 0.5, c.y), Vector3(RAIL_POST_W, rh - 0.02, RAIL_POST_W), PAINT)
		m.box("trim", Vector3(c.x, top + rh + 0.03, c.y), Vector3(RAIL_POST_W + 0.04, 0.03, RAIL_POST_W + 0.04), PAINT)
	var y0 := top + RAIL_BOTTOM_Y + 0.035
	var y1 := top + rh - 0.085
	var hb := BALUSTER_W * 0.5
	for k in np:
		for off in baluster_offsets(bay):
			var c := p + d * (bay * float(k) + off)
			var c3 := Vector3(c.x, 0.0, c.y)
			# four sides only: the ends are inside the rails
			for f: Array in [[d3, side], [-d3, -side], [side, -d3], [-side, d3]]:
				var nrm: Vector3 = f[0]
				var along: Vector3 = f[1]
				var a := c3 + nrm * hb - along * hb
				var b := c3 + nrm * hb + along * hb
				m.quad("trim", Vector3(a.x, y0, a.z), Vector3(b.x, y0, b.z), Vector3(b.x, y1, b.z), Vector3(a.x, y1, a.z),
					nrm, PAINT if absf(nrm.dot(side)) > 0.5 else shade)


static func _porch_roof(m: HouseMesh, doc: Dictionary, o: Dictionary, fs: float) -> void:
	var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
	var top := float(o.get("top_m", 0.0))
	var hh := float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
	var cy := top + hh - 0.04
	# a beadboard ceiling: narrow boards, a dark groove between each two
	m.fill("wood", poly, [], cy, false, CEILING)
	var groove := CEILING.darkened(0.22)
	var ax := HouseOutdoor.axis_of(poly)
	for g: Array in HouseOutdoor.cross_lines(poly, BEAD_W):
		var g0: Vector2 = g[0]
		var g1: Vector2 = g[1]
		var w := ax * (BEAD_GROOVE_W * 0.5)
		m.quad("wood", Vector3(g0.x - w.x, cy - 0.004, g0.y - w.y), Vector3(g1.x - w.x, cy - 0.004, g1.y - w.y),
			Vector3(g1.x + w.x, cy - 0.004, g1.y + w.y), Vector3(g0.x + w.x, cy - 0.004, g0.y + w.y), Vector3.DOWN, groove)
	for i in poly.size():
		if HouseOutdoor.touches_house(doc, o, i):
			continue
		var f := HouseOutdoor.edge_frame(o, i)
		var p0: Vector2 = f["p0"]
		var p1: Vector2 = f["p1"]
		m.bar("wood", Vector3(p0.x, top + hh - 0.14, p0.y), Vector3(p1.x, top + hh - 0.14, p1.y), 0.12, 0.2, PAINT.darkened(0.05))
	for q: Vector2 in HouseOutdoor.posts(doc, o):
		m.box("wood", Vector3(q.x, top + hh * 0.5, q.y), Vector3(POST_W, hh, POST_W), PAINT)
		# a base and a capital, so a post reads as a porch column
		m.box("wood", Vector3(q.x, top + 0.06, q.y), Vector3(POST_W + 0.07, 0.12, POST_W + 0.07), PAINT)
		m.box("wood", Vector3(q.x, top + hh - 0.28, q.y), Vector3(POST_W + 0.07, 0.07, POST_W + 0.07), PAINT)


static func _pergola(m: HouseMesh, doc: Dictionary, o: Dictionary, fs: float) -> void:
	var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
	var h := float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
	var top := -fs + h
	var col := board_color(o)
	var dark := col.darkened(0.12)
	for q: Vector2 in HouseOutdoor.posts(doc, o):
		m.box("wood", Vector3(q.x, (top + (-fs - POST_BELOW)) * 0.5, q.y), Vector3(POST_W, top + fs + POST_BELOW, POST_W), col)
		_footing(m, q, fs)
	# beams on every edge, each run past its posts by a tail
	for i in poly.size():
		var f := HouseOutdoor.edge_frame(o, i)
		var dir: Vector2 = f["dir"]
		var t := Vector2.ZERO if HouseOutdoor.touches_house(doc, o, i) else dir * BEAM_TAIL_M
		var p0: Vector2 = (f["p0"] as Vector2) - t
		var p1: Vector2 = (f["p1"] as Vector2) + t
		m.bar("wood", Vector3(p0.x, top - 0.1, p0.y), Vector3(p1.x, top - 0.1, p1.y), 0.09, 0.2, dark)
	var shade := str(o.get("shade", "slats"))
	if shade != "slats" and shade != "cloth":
		return
	var sp := float(o.get("rafter_m", 0.5)) if shade == "slats" else maxf(float(o.get("rafter_m", 0.5)), 1.0)
	var tmp := o.duplicate()
	tmp["rafter_m"] = sp
	var rafters := HouseOutdoor.rafters(tmp)
	var ry := top + RAFTER_H * 0.5
	for r: Array in rafters:
		var r0: Vector2 = r[0]
		var r1: Vector2 = r[1]
		var rd := (r1 - r0).normalized()
		# the rafter over the beams, and a tail past each: cut back underneath
		m.bar("wood", Vector3(r0.x, ry, r0.y), Vector3(r1.x, ry, r1.y), RAFTER_W, RAFTER_H, col)
		for e in 2:
			var from := r0 if e == 0 else r1
			var sgn := -1.0 if e == 0 else 1.0
			var mid := from + rd * (sgn * RAFTER_TAIL_M * 0.6)
			var tip := from + rd * (sgn * RAFTER_TAIL_M)
			m.bar("wood", Vector3(from.x, ry + RAFTER_H * 0.125, from.y), Vector3(mid.x, ry + RAFTER_H * 0.125, mid.y),
				RAFTER_W, RAFTER_H * 0.75, col)
			m.bar("wood", Vector3(mid.x, ry + RAFTER_H * 0.25, mid.y), Vector3(tip.x, ry + RAFTER_H * 0.25, tip.y),
				RAFTER_W, RAFTER_H * 0.5, col)
	if shade == "slats":
		# purlins across the rafters
		var ax := HouseOutdoor.axis_of(poly)
		var across := Vector2(-ax.y, ax.x)
		var lo := INF
		var hi := -INF
		for q in poly:
			lo = minf(lo, q.dot(across))
			hi = maxf(hi, q.dot(across))
		var n := clampi(int(round((hi - lo) / PURLIN_GAP_M)), 1, 40)
		for k in range(0, n + 1):
			var sdist := lerpf(lo + 0.06, hi - 0.06, float(k) / float(n))
			var span := HouseOutdoor._line_span(poly, across * sdist, ax)
			if span.is_empty():
				continue
			var a := across * sdist + ax * (float(span[0]) - PURLIN_TAIL_M)
			var b := across * sdist + ax * (float(span[1]) + PURLIN_TAIL_M)
			m.bar("wood", Vector3(a.x, top + RAFTER_H + 0.02, a.y), Vector3(b.x, top + RAFTER_H + 0.02, b.y), 0.04, 0.04, dark)
	else:
		# shade cloth: a panel slung between each two rafters, sagging in the middle
		for k in rafters.size() - 1:
			var a0: Vector2 = (rafters[k] as Array)[0]
			var a1: Vector2 = (rafters[k] as Array)[1]
			var b0: Vector2 = (rafters[k + 1] as Array)[0]
			var b1: Vector2 = (rafters[k + 1] as Array)[1]
			var ad := (a1 - a0).normalized() * CLOTH_INSET_M
			var bd := (b1 - b0).normalized() * CLOTH_INSET_M
			a0 += ad
			a1 -= ad
			b0 += bd
			b1 -= bd
			var cc := CLOTH if k % 2 == 0 else CLOTH.darkened(0.05)
			for sgm in CLOTH_SEGS:
				var u0 := float(sgm) / float(CLOTH_SEGS)
				var u1 := float(sgm + 1) / float(CLOTH_SEGS)
				var y0 := top + RAFTER_H + 0.01 - CLOTH_SAG_M * 4.0 * u0 * (1.0 - u0)
				var y1 := top + RAFTER_H + 0.01 - CLOTH_SAG_M * 4.0 * u1 * (1.0 - u1)
				var v0 := Vector3(lerpf(a0.x, b0.x, u0), y0, lerpf(a0.y, b0.y, u0))
				var v1 := Vector3(lerpf(a1.x, b1.x, u0), y0, lerpf(a1.y, b1.y, u0))
				var v2 := Vector3(lerpf(a1.x, b1.x, u1), y1, lerpf(a1.y, b1.y, u1))
				var v3 := Vector3(lerpf(a0.x, b0.x, u1), y1, lerpf(a0.y, b0.y, u1))
				var nrm := (v1 - v0).cross(v3 - v0)
				if nrm.length_squared() < 1e-10:
					continue
				nrm = nrm.normalized()
				if nrm.y < 0.0:
					nrm = -nrm
				m.quad("trim", v0, v1, v2, v3, nrm, cc)
				m.quad("trim", v0, v1, v2, v3, -nrm, cc.darkened(0.22))


# --- the walk-in collision --------------------------------------------------------

## Solids for the player: a slab under every deck and porch floor, rails as
## 1 m walls, the stairs as ramps (the player has no step-up), posts as thin
## boxes and a porch's ceiling as a thin slab (so the sky reads covered).
static func collision(m: HouseMesh, doc: Dictionary, fs: float) -> void:
	for o: Dictionary in HouseOutdoor.list(doc):
		var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
		var kind := str(o["kind"])
		if kind == "pergola":
			var top := -fs + float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
			for q: Vector2 in HouseOutdoor.posts(doc, o):
				m.box("col", Vector3(q.x, (top - fs) * 0.5, q.y), Vector3(POST_W, top + fs, POST_W), WOOD)
			continue
		var top := float(o.get("top_m", 0.0))
		HouseInteriorBuilder.slab(m, poly, [], top - 0.2, top)
		for r: Array in HouseOutdoor.rail_runs(doc, fs, o):
			var p: Vector2 = r[0]
			var q: Vector2 = r[1]
			var d := (q - p).normalized()
			var d3 := Vector3(d.x, 0.0, d.y)
			var c := (p + q) * 0.5
			m.obox("col", Transform3D(Basis(d3, Vector3.UP, d3.cross(Vector3.UP)), Vector3(c.x, top + 0.5, c.y)),
				Vector3(p.distance_to(q), HouseOutdoor.RAIL_H, RAIL_BOX_T), WOOD)
		for s: Variant in o.get("stairs", []):
			var sol := HouseOutdoor.stair_solved_fs(doc, fs, str(o["id"]), str((s as Dictionary)["id"]))
			if not sol.is_empty():
				HouseStairs.collision(m, sol, -fs)
		if kind == "porch" and bool(o.get("roof", true)):
			var hh := float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
			HouseInteriorBuilder.slab(m, poly, [], top + hh - CEIL_T, top + hh)
			for q: Vector2 in HouseOutdoor.posts(doc, o):
				m.box("col", Vector3(q.x, top + hh * 0.5, q.y), Vector3(POST_W, hh, POST_W), WOOD)
