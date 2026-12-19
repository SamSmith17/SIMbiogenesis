class_name HouseGarageBuilder
extends RefCounted

## The 3D of a garage (F-057 phase 11): slab, walls with the door gap, the roof of a
## detached one and the walk-in collision. Pure, autoload-free; every triangle goes
## through HouseMesh.tri (clockwise from a hand-written normal). The door panels are
## NOT here: they move, so gameplay/garage_doors.gd builds them from HouseGarage's
## door_parts / part_xf. The static mesh leaves the doorway open and the collision too
## (the runtime puts a blocker in it while the door is shut).
## An attached garage's roof is a piece of the house roof (HouseGarage.pieces), so this
## draws only its walls, slab and ceiling.

const RT := 0.08                    ## roof thickness
const SHEET_COL := Color(0.30, 0.30, 0.33)
const SOFFIT_COL := Color(0.80, 0.80, 0.78)
const INNER_COL := Color(0.90, 0.89, 0.85)
const RAMP_T := 0.15


## The outer-plane top height over a point of edge i at u along it.
static func _top(o: Dictionary, fs: float, p: Vector2) -> float:
	return HouseGarage.top_at(o, fs, p)


## The u values a wall's top bends at (the apex of a gable end).
static func _breaks(o: Dictionary, wall: Dictionary) -> Array:
	var out: Array = [0.0, float(wall["len"])]
	if str(o.get("roof", "gable")) == "gable" and (int(wall["i"]) == 0 or int(wall["i"]) == 2):
		out.append(float(wall["len"]) * 0.5)
	for g: Variant in wall["door"]:
		out.append(float(g))
	out.sort()
	return out


static func emit(m: HouseMesh, doc: Dictionary, o: Dictionary, fs: float) -> void:
	var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
	if poly.size() < 3:
		return
	var fy := HouseGarage.floor_y(o, fs)
	# the slab: concrete from the ground up to the floor
	m.prism("wood", poly, fy - 0.3 if HouseGarage.has_own_floor(o) else minf(fy - 0.15, -fs), fy, HouseGarage.SLAB_COL)
	for wall: Dictionary in HouseGarage.walls(doc, o):
		_wall(m, o, wall, fy, fs)
	# the ceiling under the roof, the inside of the room
	var inner := HouseGarage.inner_poly(doc, o)
	if inner.size() >= 3:
		m.fill("wood", inner, [], HouseGarage.wall_top(o, fs) - 0.02, false, SOFFIT_COL)
	if not bool(o.get("attached", false)):
		_roof(m, o, fs)


static func _wall(m: HouseMesh, o: Dictionary, wall: Dictionary, fy: float, fs: float) -> void:
	var a: Vector2 = wall["a"]
	var d: Vector2 = wall["d"]
	var out_n: Vector2 = wall["out"]
	var door: Array = wall["door"]
	var dh := float(o.get("door_h", 2.13))
	var brk := _breaks(o, wall)
	var t := HouseGarage.WALL_T
	var inw := -out_n * t
	var col := HouseGarage.WALL_COL
	for k in brk.size() - 1:
		var u0: float = brk[k]
		var u1: float = brk[k + 1]
		if u1 - u0 < 1e-4:
			continue
		var in_door := not door.is_empty() and u0 >= float(door[0]) - 1e-6 and u1 <= float(door[1]) + 1e-6
		var y0 := fy + (dh if in_door else 0.0)
		var p0 := a + d * u0
		var p1 := a + d * u1
		var t0 := _top(o, fs, p0)
		var t1 := _top(o, fs, p1)
		# outer face, inner face, top
		m.quad("wood", Vector3(p0.x, y0, p0.y), Vector3(p1.x, y0, p1.y), Vector3(p1.x, t1, p1.y),
			Vector3(p0.x, t0, p0.y), Vector3(out_n.x, 0.0, out_n.y), col)
		var q0 := p0 + inw
		var q1 := p1 + inw
		m.quad("wood", Vector3(q0.x, y0, q0.y), Vector3(q1.x, y0, q1.y), Vector3(q1.x, t1, q1.y),
			Vector3(q0.x, t0, q0.y), Vector3(-out_n.x, 0.0, -out_n.y), INNER_COL)
		var tn := (Vector3(p1.x, t1, p1.y) - Vector3(p0.x, t0, p0.y)).cross(Vector3(inw.x, 0.0, inw.y))
		if tn.y < 0.0:
			tn = -tn
		if tn.length_squared() > 1e-10:
			m.quad("trim", Vector3(p0.x, t0, p0.y), Vector3(p1.x, t1, p1.y), Vector3(q1.x, t1, q1.y),
				Vector3(q0.x, t0, q0.y), tn.normalized(), col.darkened(0.1))
		if in_door:
			# the header's underside
			m.quad("wood", Vector3(p0.x, y0, p0.y), Vector3(p1.x, y0, p1.y), Vector3(q1.x, y0, q1.y),
				Vector3(q0.x, y0, q0.y), Vector3.DOWN, INNER_COL)
	# the jambs either side of the door
	if not door.is_empty():
		for side in [0, 1]:
			var u := float(door[side])
			var pj := a + d * u
			var qj := pj + inw
			var nj := d * (1.0 if side == 1 else -1.0)
			m.quad("wood", Vector3(pj.x, fy, pj.y), Vector3(qj.x, fy, qj.y), Vector3(qj.x, fy + dh, qj.y),
				Vector3(pj.x, fy + dh, pj.y), Vector3(nj.x, 0.0, nj.y), col.darkened(0.08))


## A roof plane with thickness: its top face, underside and edges.
static func _plane(m: HouseMesh, pts: Array, col: Color) -> void:
	var n: Vector3 = (pts[1] - pts[0]).cross(pts[3] - pts[0])
	if n.length_squared() < 1e-10:
		return
	n = n.normalized()
	if n.y < 0.0:
		n = -n
	var down := Vector3(0.0, RT, 0.0)
	var cen: Vector3 = (pts[0] + pts[1] + pts[2] + pts[3]) * 0.25
	m.quad("trim", pts[0], pts[1], pts[2], pts[3], n, col)
	m.quad("trim", pts[0] - down, pts[1] - down, pts[2] - down, pts[3] - down, -n, SOFFIT_COL)
	for i in 4:
		var p: Vector3 = pts[i]
		var q: Vector3 = pts[(i + 1) % 4]
		var sn := (q - p).cross(n)
		if sn.length_squared() < 1e-10:
			continue
		sn = sn.normalized()
		if sn.dot((p + q) * 0.5 - cen) < 0.0:
			sn = -sn
		m.quad("trim", p, q, q - down, p - down, sn, col.darkened(0.2))


## The roof of a garage with a house of its own: two planes under a gable, one for a
## lean-to, `EAVE_M` past the walls.
static func _roof(m: HouseMesh, o: Dictionary, fs: float) -> void:
	var fr := HouseGarage.frame(o)
	if fr.is_empty():
		return
	var e := HouseGarage.EAVE_M
	var w: float = fr["w"]
	var depth: float = fr["depth"]
	var p0: Vector2 = fr["p0"]
	var d: Vector2 = fr["d"]
	var inn: Vector2 = fr["inn"]
	var base := HouseGarage.wall_top(o, fs)
	var tn := tan(deg_to_rad(clampf(float(o.get("pitch_deg", HouseGarage.PITCH_GABLE)), 2.0, 45.0)))
	var lean := str(o.get("roof", "gable")) == "lean_to"
	var at := func(s: float, tt: float) -> Vector3:
		var q := p0 + d * s + inn * tt
		var y := base + (tt * tn if lean else minf(s, w - s) * tn)
		return Vector3(q.x, y, q.y)
	if str(o.get("roof", "gable")) == "lean_to":
		_plane(m, [at.call(-e, -e), at.call(w + e, -e), at.call(w + e, depth + e), at.call(-e, depth + e)], SHEET_COL)
		return
	_plane(m, [at.call(-e, -e), at.call(w * 0.5, -e), at.call(w * 0.5, depth + e), at.call(-e, depth + e)], SHEET_COL)
	_plane(m, [at.call(w * 0.5, -e), at.call(w + e, -e), at.call(w + e, depth + e), at.call(w * 0.5, depth + e)], SHEET_COL)


# --- collision -------------------------------------------------------------------------

## The slab, the walls with the doorway open (and a header over it), the ceiling and,
## for an attached garage, a ramp up to the house floor (the player has no step-up).
static func collision(m: HouseMesh, doc: Dictionary, o: Dictionary, fs: float) -> void:
	var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
	var fy := HouseGarage.floor_y(o, fs)
	HouseInteriorBuilder.slab(m, poly, [], fy - 0.3 if HouseGarage.has_own_floor(o) else minf(fy - 0.2, -fs), fy)
	var wh := float(o.get("wall_h", HouseGarage.DEFAULT_WALL_H))
	var dh := float(o.get("door_h", 2.13))
	var t := HouseGarage.WALL_T
	for wall: Dictionary in HouseGarage.walls(doc, o):
		var d: Vector2 = wall["d"]
		var out_n: Vector2 = wall["out"]
		var a: Vector2 = wall["a"]
		var d3 := Vector3(d.x, 0.0, d.y)
		var basis := Basis(d3, Vector3.UP, d3.cross(Vector3.UP))
		var piece := func(u0: float, u1: float, y0: float, y1: float) -> void:
			if u1 - u0 < 0.01 or y1 - y0 < 0.01:
				return
			var c := a + d * ((u0 + u1) * 0.5) - out_n * (t * 0.5)
			m.obox("col", Transform3D(basis, Vector3(c.x, (y0 + y1) * 0.5, c.y)),
				Vector3(u1 - u0, y1 - y0, t), HouseGarage.WALL_COL)
		var door: Array = wall["door"]
		if door.is_empty():
			piece.call(0.0, float(wall["len"]), fy, fy + wh)
		else:
			piece.call(0.0, float(door[0]), fy, fy + wh)
			piece.call(float(door[0]), float(door[1]), fy + dh, fy + wh)
			piece.call(float(door[1]), float(wall["len"]), fy, fy + wh)
	var inner := HouseGarage.inner_poly(doc, o)
	if inner.size() >= 3:
		var top := HouseGarage.wall_top(o, fs)
		HouseInteriorBuilder.slab(m, inner, [], top - 0.1, top)
	# a ramp from the house floor down to the garage floor, at the shared door
	if bool(o.get("attached", false)) and fy < -0.02:
		var link := str(o.get("link", ""))
		var plan := HouseDoc.storey(doc, 0)
		if link != "" and not plan.is_empty() and (plan["openings"] as Dictionary).has(link):
			var op: Dictionary = plan["openings"][link]
			var w: Dictionary = plan["walls"][str(op["wall"])]
			var a := HousePlan.pos(plan, str(w["a"]))
			var b := HousePlan.pos(plan, str(w["b"]))
			var dd := (b - a).normalized()
			var c := a + dd * float(op["at"])
			var hes := HouseOutdoor.house_edges(doc, o)
			if not hes.is_empty():
				var f := HouseOutdoor.edge_frame(o, hes[0])
				var into: Vector2 = -(f["out"] as Vector2)      # the shared edge's normal points into the house
				var run := 0.9
				var p := Vector3(c.x, -RAMP_T * 0.5, c.y)
				var q := Vector3(c.x + into.x * run, fy - RAMP_T * 0.5, c.y + into.y * run)
				m.bar("col", p, q, float(op["w"]) + 0.3, RAMP_T, HouseGarage.WALL_COL)
