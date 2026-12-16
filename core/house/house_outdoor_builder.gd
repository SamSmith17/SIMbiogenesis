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
const BALUSTER_GAP := 0.12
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
	m.fill("wood", poly, [], top, true, col)
	m.fill("wood", poly, [], top - RIM_H, false, WOOD_DARK)
	for i in poly.size():
		if HouseOutdoor.touches_house(doc, o, i):
			continue
		var f := HouseOutdoor.edge_frame(o, i)
		var out: Vector2 = f["out"]
		m.wall_quad("wood", f["p0"], f["p1"], top - RIM_H, top, out, WOOD_DARK)
	for j: Array in HouseOutdoor.joists(o):
		m.bar("wood", Vector3((j[0] as Vector2).x, top - RIM_H * 0.5 - 0.02, (j[0] as Vector2).y),
			Vector3((j[1] as Vector2).x, top - RIM_H * 0.5 - 0.02, (j[1] as Vector2).y), 0.045, RIM_H * 0.7, WOOD_DARK)
	for q: Vector2 in HouseOutdoor.posts(doc, o):
		m.box("wood", Vector3(q.x, (top + (-fs - POST_BELOW)) * 0.5 - RIM_H * 0.5, q.y),
			Vector3(POST_W, top - RIM_H - (-fs - POST_BELOW), POST_W), WOOD_DARK)
	for r: Array in HouseOutdoor.rail_runs(doc, fs, o):
		_rail(m, r[0], r[1], top)


## One run of guard: a top rail, a bottom rail, posts and balusters.
static func _rail(m: HouseMesh, p: Vector2, q: Vector2, top: float) -> void:
	var ln := p.distance_to(q)
	if ln < 0.05:
		return
	var d := (q - p) / ln
	var rh := HouseOutdoor.RAIL_H
	m.bar("trim", Vector3(p.x, top + rh, p.y), Vector3(q.x, top + rh, q.y), 0.09, RAIL_T, PAINT)
	m.bar("trim", Vector3(p.x, top + 0.1, p.y), Vector3(q.x, top + 0.1, q.y), 0.06, RAIL_T, PAINT)
	var np := maxi(int(ceil(ln / RAIL_POST_GAP)), 1)
	for k in range(0, np + 1):
		var c := p + d * (ln * float(k) / float(np))
		m.box("trim", Vector3(c.x, top + (rh + 0.04) * 0.5, c.y), Vector3(RAIL_POST_W, rh + 0.04, RAIL_POST_W), PAINT)
	var nb := maxi(int(floor(ln / BALUSTER_GAP)), 1)
	for k in range(1, nb):
		var c := p + d * (ln * float(k) / float(nb))
		m.box("trim", Vector3(c.x, top + 0.1 + (rh - 0.1) * 0.5, c.y), Vector3(BALUSTER_W, rh - 0.1, BALUSTER_W), PAINT)


static func _porch_roof(m: HouseMesh, doc: Dictionary, o: Dictionary, fs: float) -> void:
	var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
	var top := float(o.get("top_m", 0.0))
	var hh := float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
	m.fill("wood", poly, [], top + hh - 0.04, false, PAINT)
	for i in poly.size():
		if HouseOutdoor.touches_house(doc, o, i):
			continue
		var f := HouseOutdoor.edge_frame(o, i)
		var p0: Vector2 = f["p0"]
		var p1: Vector2 = f["p1"]
		m.bar("wood", Vector3(p0.x, top + hh - 0.14, p0.y), Vector3(p1.x, top + hh - 0.14, p1.y), 0.1, 0.2, WOOD_DARK)
	for q: Vector2 in HouseOutdoor.posts(doc, o):
		m.box("wood", Vector3(q.x, top + hh * 0.5, q.y), Vector3(POST_W, hh, POST_W), PAINT)


static func _pergola(m: HouseMesh, doc: Dictionary, o: Dictionary, fs: float) -> void:
	var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
	var h := float(o.get("h_m", HouseOutdoor.DEFAULT_ROOF_H))
	var top := -fs + h
	var col := board_color(o)
	for q: Vector2 in HouseOutdoor.posts(doc, o):
		m.box("wood", Vector3(q.x, (top + (-fs - POST_BELOW)) * 0.5, q.y), Vector3(POST_W, top + fs + POST_BELOW, POST_W), col)
	for i in poly.size():
		var f := HouseOutdoor.edge_frame(o, i)
		var p0: Vector2 = f["p0"]
		var p1: Vector2 = f["p1"]
		m.bar("wood", Vector3(p0.x, top - 0.1, p0.y), Vector3(p1.x, top - 0.1, p1.y), 0.1, 0.2, col)
	var shade := str(o.get("shade", "slats"))
	if shade == "slats" or shade == "cloth":
		var sp := float(o.get("rafter_m", 0.5)) if shade == "slats" else maxf(float(o.get("rafter_m", 0.5)), 1.0)
		var tmp := o.duplicate()
		tmp["rafter_m"] = sp
		for r: Array in HouseOutdoor.rafters(tmp):
			m.bar("wood", Vector3((r[0] as Vector2).x, top + 0.03, (r[0] as Vector2).y),
				Vector3((r[1] as Vector2).x, top + 0.03, (r[1] as Vector2).y), 0.05, 0.1, col)
	if shade == "cloth":
		m.fill("trim", poly, [], top + 0.1, true, CLOTH)
		m.fill("trim", poly, [], top + 0.1, false, CLOTH)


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
