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
const TIMBER_DARK := Color(0.23, 0.17, 0.13)       ## dark-stained timber (frame "dark")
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
const BRACE_M := 0.45              ## a knee brace's run along its beam (and its drop down the post)
const PURLIN_TAIL_M := 0.15
const CLOTH_INSET_M := 0.05
const CLOTH_SAG_M := 0.11
const CLOTH_SEGS := 4
const RAIL_POST_GAP := 1.2
const RAIL_T := 0.045
const RAIL_BOX_T := 0.08
const CEIL_T := 0.1
const HEADER_H := 0.2
const ROOF_T := 0.16               ## the porch roof's thickness under its surface (soffit included)
const HEADER_EMBED_M := 0.12       ## how far a header's top reaches up into the roof
const STAIR_POST_GAP := 1.2
const STAIR_BOTTOM_Y := 0.1        ## the pitched bottom rail's height over the nosing line
const STAIR_SIDE_BOX_T := 0.08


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
			"garage":
				HouseGarageBuilder.emit(m, doc, o, fs)
			"pool":
				_pool(m, o)
			_:
				_floor(m, doc, o, fs)
				if str(o["kind"]) == "porch" and bool(o.get("roof", true)):
					_porch_roof(m, doc, o, fs)
		for s: Variant in o.get("stairs", []):
			var sol := HouseOutdoor.stair_solved_fs(doc, fs, str(o["id"]), str((s as Dictionary)["id"]))
			if not sol.is_empty():
				HouseStairs.emit(m, sol, -fs, false)
				_stair_rails(m, sol, -fs)
	HouseBarrierBuilder.emit(m, doc, fs)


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


# --- the rails of a deck stair ------------------------------------------------------

## A flight's nosing line: the height of the front edge of the steps at `s` metres
## along the flight (the first step's riser stands at s = 0), in the house frame.
static func nosing_y(sol: Dictionary, f: Dictionary, s: float, fy: float) -> float:
	var tread := float(sol["tread"])
	return fy + float(f["y0"]) + (s + tread) * float(sol["riser"]) / tread


## Where the stair's rails stand, as plain data (what the selftest reads and the
## drawing follows). Each flight of four risers or more has a handrail on both sides
## at HouseStairs.RAIL_H over the nosing line, parallel to the pitch (IRC R311.7.8:
## 34 to 38 in); posts at both ends and at most STAIR_POST_GAP apart; balusters no
## more than BALUSTER_CLEAR_MAX apart along any flight that climbs 30 in or more over
## the ground (R312.1.1). Landings 30 in up have a guard on their open edges.
## {hand: [{a, b, side, flight}], posts: [{at: Vector3, h}], balusters: [{x, z, y0, y1, d}],
##  landing_runs: [{p, q, y}]}.
static func stair_guard(sol: Dictionary, fy: float) -> Dictionary:
	var out := {"hand": [], "posts": [], "balusters": [], "landing_runs": []}
	if sol.is_empty() or str(sol.get("shape", "")) == "spiral":
		return out
	var tread := float(sol["tread"])
	var w := float(sol["width"])
	var fi := 0
	for f: Dictionary in sol["flights"]:
		fi += 1
		var foot: Vector2 = f["foot"]
		var dir: Vector2 = f["dir"]
		var run := float(f["run"])
		var d3 := Vector3(dir.x, 0.0, dir.y)
		if int(f["m"]) < HouseOutdoor.HANDRAIL_RISERS:
			continue
		var s_a := -tread * 0.5
		var np := maxi(int(ceil((run - s_a) / STAIR_POST_GAP - 1e-6)), 1)
		var bay := (run - s_a) / float(np)
		for side in [-1.0, 1.0]:
			var lat: float = side * w * 0.5
			var lat_v := Vector2(-dir.y, dir.x) * lat
			var hand_a := Vector3(foot.x + lat_v.x + dir.x * s_a, nosing_y(sol, f, s_a, fy) + HouseStairs.RAIL_H, foot.y + lat_v.y + dir.y * s_a)
			var hand_b := Vector3(foot.x + lat_v.x + dir.x * run, nosing_y(sol, f, run, fy) + HouseStairs.RAIL_H, foot.y + lat_v.y + dir.y * run)
			out["hand"].append({"a": hand_a, "b": hand_b, "side": side, "flight": fi - 1})
			for k in range(0, np + 1):
				var sk := s_a + bay * float(k)
				var q := foot + lat_v + dir * sk
				out["posts"].append({"at": Vector3(q.x, nosing_y(sol, f, sk, fy) - 0.05, q.y), "h": HouseStairs.RAIL_H + 0.1})
			for k in np:
				for off in baluster_offsets(bay):
					var sb := s_a + bay * float(k) + float(off)
					var yl := nosing_y(sol, f, sb, fy)
					if float(f["y1"]) < HouseOutdoor.GUARD_DROP_M - 1e-6:
						continue   # the side never stands 30 in over the ground
					var q2 := foot + lat_v + dir * sb
					out["balusters"].append({"x": q2.x, "z": q2.y, "y0": yl + STAIR_BOTTOM_Y + 0.035,
						"y1": yl + HouseStairs.RAIL_H - 0.04, "d": d3})
	var lands: Array = sol["landings"]
	for li in lands.size():
		var l: Dictionary = lands[li]
		if float(l["y"]) < HouseOutdoor.GUARD_DROP_M - 1e-6:
			continue
		var centres: Array = []
		centres.append(((sol["flights"][li] as Dictionary)["foot"] as Vector2) + ((sol["flights"][li] as Dictionary)["dir"] as Vector2) * float((sol["flights"][li] as Dictionary)["run"]))
		if li + 1 < (sol["flights"] as Array).size():
			centres.append((sol["flights"][li + 1] as Dictionary)["foot"])
		var poly: PackedVector2Array = l["poly"]
		for i in poly.size():
			for piece: Array in _cut_edge(poly[i], poly[(i + 1) % poly.size()], centres, w * 0.5):
				out["landing_runs"].append({"p": piece[0], "q": piece[1], "y": fy + float(l["y"])})
	return out


## The pieces of the edge p-q left after cutting `hw` each side of every centre that
## lies on the edge (where a flight joins the landing).
static func _cut_edge(p: Vector2, q: Vector2, centres: Array, hw: float) -> Array:
	var ln := p.distance_to(q)
	if ln < 1e-4:
		return []
	var d := (q - p) / ln
	var cuts: Array = []
	for c: Vector2 in centres:
		var t := (c - p).dot(d)
		if t < -0.02 or t > ln + 0.02 or p.distance_to(c) > 1e6:
			continue
		if (p + d * clampf(t, 0.0, ln)).distance_to(c) > 0.06:
			continue
		cuts.append([t - hw, t + hw])
	cuts.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var out: Array = []
	var cursor := 0.0
	for c: Array in cuts:
		if float(c[0]) - cursor > 0.05:
			out.append([p + d * cursor, p + d * float(c[0])])
		cursor = maxf(cursor, float(c[1]))
	if ln - cursor > 0.05:
		out.append([p + d * cursor, q])
	return out


static func _stair_rails(m: HouseMesh, sol: Dictionary, fy: float) -> void:
	var g := stair_guard(sol, fy)
	var shade := PAINT.darkened(0.07)
	for h: Dictionary in g["hand"]:
		var a: Vector3 = h["a"]
		var b: Vector3 = h["b"]
		m.bar("trim", a, b, 0.06, 0.04, PAINT)
		var down := Vector3(0.0, HouseStairs.RAIL_H - STAIR_BOTTOM_Y, 0.0)
		m.bar("trim", a - down, b - down, 0.04, 0.07, shade)
	for pst: Dictionary in g["posts"]:
		var at: Vector3 = pst["at"]
		var ph := float(pst["h"])
		m.box("trim", Vector3(at.x, at.y + ph * 0.5, at.z), Vector3(RAIL_POST_W, ph, RAIL_POST_W), PAINT)
		m.box("trim", Vector3(at.x, at.y + ph + 0.015, at.z), Vector3(RAIL_POST_W + 0.04, 0.03, RAIL_POST_W + 0.04), PAINT)
	var hb := BALUSTER_W * 0.5
	for b: Dictionary in g["balusters"]:
		var d3: Vector3 = b["d"]
		var side := Vector3(-d3.z, 0.0, d3.x)
		var c3 := Vector3(float(b["x"]), 0.0, float(b["z"]))
		var y0 := float(b["y0"])
		var y1 := float(b["y1"])
		for f: Array in [[d3, side], [-d3, -side], [side, -d3], [-side, d3]]:
			var nrm: Vector3 = f[0]
			var along: Vector3 = f[1]
			var a := c3 + nrm * hb - along * hb
			var e := c3 + nrm * hb + along * hb
			m.quad("trim", Vector3(a.x, y0, a.z), Vector3(e.x, y0, e.z), Vector3(e.x, y1, e.z), Vector3(a.x, y1, a.z),
				nrm, PAINT if absf(nrm.dot(side)) > 0.5 else shade)
	for r: Dictionary in g["landing_runs"]:
		_rail(m, r["p"], r["q"], float(r["y"]))


## The side walls of a flight (where it stands 30 in or more over the ground) and the
## landings' guards, for the player.
static func _stair_collision(m: HouseMesh, sol: Dictionary, fy: float) -> void:
	if sol.is_empty() or str(sol.get("shape", "")) == "spiral":
		return
	var tread := float(sol["tread"])
	var w := float(sol["width"])
	for f: Dictionary in sol["flights"]:
		if float(f["y1"]) < HouseOutdoor.GUARD_DROP_M:
			continue
		var foot: Vector2 = f["foot"]
		var dir: Vector2 = f["dir"]
		var run := float(f["run"])
		var n := Vector2(-dir.y, dir.x)
		for side in [-1.0, 1.0]:
			var lat: Vector2 = n * (side * (w * 0.5 + STAIR_SIDE_BOX_T * 0.5))
			var a := foot + lat + dir * (-tread)
			var b := foot + lat + dir * run
			m.bar("col", Vector3(a.x, nosing_y(sol, f, -tread, fy) + 0.5, a.y),
				Vector3(b.x, nosing_y(sol, f, run, fy) + 0.5, b.y), STAIR_SIDE_BOX_T, 1.0, WOOD)
	for r: Dictionary in stair_guard(sol, fy)["landing_runs"]:
		var p: Vector2 = r["p"]
		var q: Vector2 = r["q"]
		var d := (q - p).normalized()
		var d3 := Vector3(d.x, 0.0, d.y)
		var c := (p + q) * 0.5
		m.obox("col", Transform3D(Basis(d3, Vector3.UP, d3.cross(Vector3.UP)), Vector3(c.x, float(r["y"]) + 0.5, c.y)),
			Vector3(p.distance_to(q), HouseOutdoor.RAIL_H, RAIL_BOX_T), WOOD)


## The colour of a porch's or pergola's frame: PAINT for the plain columns (frame ""),
## else the timber's.
static func frame_color(o: Dictionary) -> Color:
	match str(o.get("frame", "")):
		"wood":
			return WOOD
		"dark":
			return TIMBER_DARK
		"grey":
			return Color(0.50, 0.49, 0.47)
	return PAINT


static func post_w(o: Dictionary) -> float:
	return clampf(float(o.get("post_m", POST_W)), 0.06, 0.5)


static func header_h(o: Dictionary) -> float:
	return clampf(float(o.get("header_m", HEADER_H)), 0.1, 0.6)


static func _porch_roof(m: HouseMesh, doc: Dictionary, o: Dictionary, fs: float) -> void:
	if HouseOutdoor.is_gable_porch(o) or o.has("frame") or o.has("post_m") or o.has("header_m"):
		_porch_roof_framed(m, doc, o)
		return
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
	# The header over every free edge follows the roof's underside up toward the house: its
	# top is HEADER_EMBED_M inside the roof, so it meets the roof along its whole run
	# (the roof is thicker than the beam, and the beam ends reach the posts).
	var wt := HouseDoc.wall_top_m(doc)
	var posts := HouseOutdoor.roof_posts(doc, o)
	for i in poly.size():
		if HouseOutdoor.touches_house(doc, o, i):
			continue
		var f := HouseOutdoor.edge_frame(o, i)
		var p0: Vector2 = f["p0"]
		var p1: Vector2 = f["p1"]
		m.bar("wood", Vector3(p0.x, header_top(doc, o, p0, wt, top + hh) - HEADER_H * 0.5, p0.y),
			Vector3(p1.x, header_top(doc, o, p1, wt, top + hh) - HEADER_H * 0.5, p1.y), 0.12, HEADER_H, PAINT.darkened(0.05))
	for q: Vector2 in posts:
		var ht := header_top(doc, o, q, wt, top + hh)
		var ph := ht - HEADER_H * 0.5 - top
		m.box("wood", Vector3(q.x, top + ph * 0.5, q.y), Vector3(POST_W, ph, POST_W), PAINT)
		# a base and a capital, so a post reads as a porch column
		m.box("wood", Vector3(q.x, top + 0.06, q.y), Vector3(POST_W + 0.07, 0.12, POST_W + 0.07), PAINT)
		m.box("wood", Vector3(q.x, top + ph - 0.2, q.y), Vector3(POST_W + 0.07, 0.07, POST_W + 0.07), PAINT)


## A porch roof with its own frame: a gable (open, with its truss showing, or closed
## with a boarded gable end and a flat ceiling), timber or painted posts and a header of
## the porch's own sizes.
static func _porch_roof_framed(m: HouseMesh, doc: Dictionary, o: Dictionary) -> void:
	var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
	var top := float(o.get("top_m", 0.0))
	var hh := float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
	var col := frame_color(o)
	var timber := str(o.get("frame", "")) != ""
	var beam := col.darkened(0.05) if not timber else col.darkened(0.08)
	var pw := post_w(o)
	var hd := header_h(o)
	var wt := HouseDoc.wall_top_m(doc)
	var gable := HouseOutdoor.is_gable_porch(o)
	var open := gable and bool(o.get("truss", true))
	var pc: Dictionary = {}
	for p: Dictionary in HouseOutdoor.porch_pieces(doc, wt):
		if str(p.get("outdoor_id", "")) == str(o.get("id", "")):
			pc = p
	if not open:
		# the flat beadboard ceiling
		var cy := top + hh - 0.04
		m.fill("wood", poly, [], cy, false, CEILING)
	# headers on the free edges, level with the eaves on a gable
	for i in poly.size():
		if HouseOutdoor.touches_house(doc, o, i):
			continue
		var f := HouseOutdoor.edge_frame(o, i)
		var p0: Vector2 = f["p0"]
		var p1: Vector2 = f["p1"]
		var y0 := header_top(doc, o, p0, wt, top + hh) - hd * 0.5
		var y1 := header_top(doc, o, p1, wt, top + hh) - hd * 0.5
		if gable:
			y0 = top + hh - ROOF_T + HEADER_EMBED_M - hd * 0.5
			y1 = y0
		m.bar("wood", Vector3(p0.x, y0, p0.y), Vector3(p1.x, y1, p1.y), maxf(pw * 0.85, 0.12), hd, beam)
	for q: Vector2 in HouseOutdoor.roof_posts(doc, o):
		var ht := header_top(doc, o, q, wt, top + hh)
		if gable:
			ht = top + hh - ROOF_T + HEADER_EMBED_M
		var ph := ht - hd * 0.5 - top
		m.box("wood", Vector3(q.x, top + ph * 0.5, q.y), Vector3(pw, ph, pw), col)
		if timber:
			# a timber post stands on a low plinth
			m.box("wood", Vector3(q.x, top + 0.04, q.y), Vector3(pw + 0.06, 0.08, pw + 0.06), CONCRETE)
		else:
			m.box("wood", Vector3(q.x, top + 0.06, q.y), Vector3(pw + 0.07, 0.12, pw + 0.07), col)
			m.box("wood", Vector3(q.x, top + ph - 0.2, q.y), Vector3(pw + 0.07, 0.07, pw + 0.07), col)
	if not gable or pc.is_empty():
		return
	# the gable: its end over the porch's outer edge
	var a := Vector2(pc["a"][0], pc["a"][1])
	var b := Vector2(pc["b"][0], pc["b"][1])
	var rd := (b - a).normalized()            # along the ridge, toward the open end
	var across := Vector2(-rd.y, rd.x)
	var half := float(pc["w"][0])
	var tanp := tan(deg_to_rad(float(pc["pitch"][0])))
	var eave_y := float(pc["base_y"]) - ROOF_T
	var apex_y := eave_y + half * tanp
	var e3 := func(q: Vector2, y: float) -> Vector3:
		return Vector3(q.x, y, q.y)
	var l := b - across * half
	var r := b + across * half
	var out3 := Vector3(rd.x, 0.0, rd.y)
	if not open:
		# a boarded gable end over the header, inside and out
		m.tri("wood", e3.call(l, eave_y), e3.call(r, eave_y), e3.call(b, apex_y), out3, col.darkened(0.03))
		m.tri("wood", e3.call(l, eave_y), e3.call(r, eave_y), e3.call(b, apex_y), -out3, col.darkened(0.12))
		return
	# the roof's underside between the eaves and the ridge: boards on the rafters
	var depth := 0.0
	for q in poly:
		depth = maxf(depth, (q - b).dot(-rd))
	var back := b - rd * depth          # where the porch meets the house wall
	var under := WOOD.darkened(0.1) if not timber else col.lightened(0.12)
	for s: float in [-1.0, 1.0]:
		var e0 := b + across * (half * s)
		var e1 := back + across * (half * s)
		var nrm := Vector3(across.x * s * tanp, -1.0, across.y * s * tanp).normalized()
		m.quad("wood", e3.call(e0, eave_y - 0.004), e3.call(e1, eave_y - 0.004), e3.call(back, apex_y - 0.004),
			e3.call(b, apex_y - 0.004), nrm, under)
	# the truss at the open end: top chords, a king post and two struts on the tie (the header)
	var ch := clampf(hd * 0.8, 0.12, 0.3)
	var cw := maxf(pw * 0.7, 0.1)
	var inset := rd * (-cw * 0.5)
	var tie_y := top + hh - ROOF_T + HEADER_EMBED_M
	for s: float in [-1.0, 1.0]:
		var foot := b + across * (half * s) + inset
		var peak := b + inset
		m.bar("wood", e3.call(foot, eave_y - ch * 0.5), e3.call(peak, apex_y - ch * 0.5), cw, ch, beam)
		var sf := b + across * (half * 0.5 * s) + inset
		m.bar("wood", e3.call(b + across * (0.06 * s) + inset, tie_y), e3.call(sf, eave_y + half * 0.5 * tanp - ch), cw * 0.8, ch * 0.7, beam)
	m.bar("wood", e3.call(b + inset, tie_y - 0.02), e3.call(b + inset, apex_y - ch * 0.5), cw, cw, beam)
	# a ridge beam back to the house, and a purlin half way up each slope
	var house_end := back
	m.bar("wood", e3.call(b, apex_y - ch * 0.5 - 0.01), e3.call(house_end, apex_y - ch * 0.5 - 0.01), cw, ch, beam)
	for s: float in [-1.0, 1.0]:
		var off := across * (half * 0.5 * s)
		var py := eave_y + half * 0.5 * tanp - ch * 0.4
		m.bar("wood", e3.call(b + off, py), e3.call(house_end + off, py), cw * 0.8, ch * 0.7, beam)


## The top of a porch header at plan point q: HEADER_EMBED_M inside the roof's
## underside there (the roof is ROOF_T thick); `fallback` with no roof piece.
static func header_top(doc: Dictionary, o: Dictionary, q: Vector2, wall_top: float, fallback: float) -> float:
	var y := HouseOutdoor.porch_roof_y(doc, o, q, wall_top)
	if is_nan(y):
		return fallback - 0.04
	return y - ROOF_T + HEADER_EMBED_M


static func _pergola(m: HouseMesh, doc: Dictionary, o: Dictionary, fs: float) -> void:
	var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
	var h := float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
	var top := -fs + h
	var col := board_color(o)
	if str(o.get("frame", "")) != "":
		col = frame_color(o)
	var dark := col.darkened(0.12)
	var pw := post_w(o)
	var posts := HouseOutdoor.posts(doc, o)
	for q: Vector2 in posts:
		m.box("wood", Vector3(q.x, (top + (-fs - POST_BELOW)) * 0.5, q.y), Vector3(pw, top + fs + POST_BELOW, pw), col)
		_footing(m, q, fs)
	if bool(o.get("braces", false)):
		# knee braces: from each post up to the beam it carries, along every free edge
		for i in poly.size():
			if HouseOutdoor.touches_house(doc, o, i):
				continue
			var bf := HouseOutdoor.edge_frame(o, i)
			var reach := minf(BRACE_M, float(bf["len"]) / 3.0)
			for e in 2:
				var end: Vector2 = bf["p0"] if e == 0 else bf["p1"]
				var into: Vector2 = (bf["dir"] as Vector2) * (1.0 if e == 0 else -1.0)
				var carried := false
				for q: Vector2 in posts:
					if q.distance_to(end) < 0.12:
						carried = true
				if not carried:
					continue
				var hi := end + into * reach
				m.bar("wood", Vector3(end.x, top - 0.2 - reach, end.y), Vector3(hi.x, top - 0.18, hi.y), pw * 0.6, pw * 0.6, dark)
	# beams on every edge, each run past its posts by a tail
	for i in poly.size():
		var f := HouseOutdoor.edge_frame(o, i)
		var dir: Vector2 = f["dir"]
		var t := Vector2.ZERO if HouseOutdoor.touches_house(doc, o, i) else dir * BEAM_TAIL_M
		var p0: Vector2 = (f["p0"] as Vector2) - t
		var p1: Vector2 = (f["p1"] as Vector2) + t
		m.bar("wood", Vector3(p0.x, top - 0.1, p0.y), Vector3(p1.x, top - 0.1, p1.y), 0.09, 0.2, dark)
	var shade := str(o.get("shade", "slats"))
	if shade != "slats" and shade != "cloth" and shade != "rafters":
		return
	var sp := float(o.get("rafter_m", 0.5)) if shade != "cloth" else maxf(float(o.get("rafter_m", 0.5)), 1.0)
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
	if shade == "rafters":
		return             # a trellis: rafters with their tails and nothing over them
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


# --- a swimming pool ----------------------------------------------------------------

const POOL_STONE := Color(0.80, 0.78, 0.73)
const POOL_PAVING := Color(0.70, 0.69, 0.66)
const POOL_COPING_T := 0.07
const POOL_WADE_M := 0.4           ## how deep a body stands in it (the collision floor under the rim)
const POOL_RAMP_M := 1.1


## The basin (liner walls and floor), the coping stone round it and the paving
## beyond. The water itself is a node of its own (pool_water_mesh).
static func _pool(m: HouseMesh, o: Dictionary) -> void:
	var poly := HouseOutdoor.pool_ring(o, 0.0)
	if poly.size() < 3:
		return
	var top := float(o.get("top_m", 0.0))
	var bottom := top - HouseOutdoor.pool_depth(o)
	var liner := HouseOutdoor.pool_liner(o)
	m.fill("trim", poly, [], bottom, true, liner.darkened(0.12))
	var n := poly.size()
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		var d := (b - a).normalized()
		# the wall faces INTO the pool: left of travel on a counter-clockwise outline
		m.wall_quad("trim", b, a, bottom, top, Vector2(-d.y, d.x), liner)
		# a waterline tile band
		m.wall_quad("trim", b + Vector2(-d.y, d.x) * 0.004, a + Vector2(-d.y, d.x) * 0.004,
			top - 0.3, top - 0.02, Vector2(-d.y, d.x), liner.darkened(0.3))
	var cop := HouseOutdoor.pool_ring(o, HouseOutdoor.pool_coping(o))
	m.fill("trim", cop, [poly], top, true, POOL_STONE)
	for i in cop.size():
		var a2 := cop[i]
		var b2 := cop[(i + 1) % cop.size()]
		var d2 := (b2 - a2).normalized()
		m.wall_quad("trim", a2, b2, top - 0.3, top, Vector2(d2.y, -d2.x), POOL_STONE.darkened(0.1))
	# the stone's lip over the water
	for i in n:
		var a3 := poly[i]
		var b3 := poly[(i + 1) % n]
		var d3 := (b3 - a3).normalized()
		m.wall_quad("trim", b3, a3, top - POOL_COPING_T, top, Vector2(-d3.y, d3.x), POOL_STONE.darkened(0.18))
	var apron := HouseOutdoor.pool_apron(o)
	if apron > 0.05:
		var pav := HouseOutdoor.pool_ring(o, HouseOutdoor.pool_coping(o) + apron)
		m.fill("trim", pav, [cop], top - 0.02, true, POOL_PAVING)
		for i in pav.size():
			var a4 := pav[i]
			var b4 := pav[(i + 1) % pav.size()]
			var d4 := (b4 - a4).normalized()
			m.wall_quad("trim", a4, b4, top - 0.35, top - 0.02, Vector2(d4.y, -d4.x), POOL_PAVING.darkened(0.12))


## The water of every pool in the doc as one mesh in the plan's frame (null
## with no pool). COLOR.a = the bank distance the still-water look reads / 20 m:
## a pool is clear to its floor, so it is one small value all over.
static func pool_water_mesh(doc: Dictionary) -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	for o: Dictionary in HouseOutdoor.pools(doc):
		var poly := HouseOutdoor.pool_ring(o, 0.0)
		var y := HouseOutdoor.pool_water_y(o)
		var tris := HouseGeo.triangulate(poly, [])
		for i in range(0, tris.size(), 3):
			var a := Vector3(tris[i].x, y, tris[i].y)
			var b := Vector3(tris[i + 1].x, y, tris[i + 1].y)
			var c := Vector3(tris[i + 2].x, y, tris[i + 2].y)
			# clockwise seen from above (Godot's front face)
			if (b - a).cross(c - a).y > 0.0:
				var t := b
				b = c
				c = t
			for v: Vector3 in [a, b, c]:
				verts.append(v)
				norms.append(Vector3.UP)
				cols.append(Color(1, 1, 1, 0.11))
				uvs.append(Vector2(v.x, v.z))
	if verts.is_empty():
		return null
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh


static func _pool_collision(m: HouseMesh, o: Dictionary) -> void:
	var poly := HouseOutdoor.pool_ring(o, 0.0)
	if poly.size() < 3:
		return
	var top := float(o.get("top_m", 0.0))
	var outer := HouseOutdoor.pool_ring(o, HouseOutdoor.pool_coping(o) + HouseOutdoor.pool_apron(o))
	HouseInteriorBuilder.slab(m, outer, [poly], top - 0.3, top)
	# a body wades (it cannot swim), and walks out up a ramp along the first edge
	HouseInteriorBuilder.slab(m, poly, [], top - POOL_WADE_M - 0.2, top - POOL_WADE_M)
	var a := poly[0]
	var b := poly[1]
	var d := (b - a).normalized()
	var inw := Vector2(-d.y, d.x)
	var x3 := Vector3(d.x, 0.0, d.y)
	var z3 := (Vector3(inw.x, 0.0, inw.y) * POOL_RAMP_M + Vector3.DOWN * POOL_WADE_M).normalized()
	var c := (a + b) * 0.5 + inw * POOL_RAMP_M * 0.5
	m.obox("col", Transform3D(Basis(x3, z3.cross(x3), z3), Vector3(c.x, top - POOL_WADE_M * 0.5 - 0.03, c.y)),
		Vector3(a.distance_to(b), 0.05, Vector2(POOL_RAMP_M, POOL_WADE_M).length()), WOOD)


# --- the walk-in collision --------------------------------------------------------

## Solids for the player: a slab under every deck and porch floor, rails as
## 1 m walls, the stairs as ramps (the player has no step-up), posts as thin
## boxes and a porch's ceiling as a thin slab (so the sky reads covered).
static func collision(m: HouseMesh, doc: Dictionary, fs: float) -> void:
	HouseBarrierBuilder.collision(m, doc, fs)
	for o: Dictionary in HouseOutdoor.list(doc):
		var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
		var kind := str(o["kind"])
		if kind == "pergola":
			var top := -fs + float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
			for q: Vector2 in HouseOutdoor.posts(doc, o):
				m.box("col", Vector3(q.x, (top - fs) * 0.5, q.y), Vector3(post_w(o), top + fs, post_w(o)), WOOD)
			continue
		if kind == "garage":
			HouseGarageBuilder.collision(m, doc, o, fs)
			continue
		if kind == "pool":
			_pool_collision(m, o)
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
				_stair_collision(m, sol, -fs)
		if kind == "porch" and bool(o.get("roof", true)):
			var hh := float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
			HouseInteriorBuilder.slab(m, poly, [], top + hh - CEIL_T, top + hh)
			for q: Vector2 in HouseOutdoor.roof_posts(doc, o):
				m.box("col", Vector3(q.x, top + hh * 0.5, q.y), Vector3(POST_W, hh, POST_W), WOOD)
