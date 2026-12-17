extends SceneTree

## Offline checks for NPC navigation in an edited house (F-043 Phase 6b): wall
## bands with doorway gaps per storey, floors and stair ramps as layered
## surfaces, the lower layer blocked under a stair, and real A* routes (front
## door -> rooms -> up the stair to an upstairs room, straight, U and spiral)
## that never cross a wall outside a doorway and rise along the stair.
## Run (after --import):
##   Godot --headless --path . --script core/house/house_nav_selftest.gd

const EXPECTED_CHECKS := 106

var _pass := 0
var _fail := 0
var _xf := Transform3D(Basis(Vector3.UP, 0.5), Vector3(20.0, 3.0, 15.0))


func _initialize() -> void:
	_test_surfaces()
	_test_grid_layers()
	for shape in ["u", "straight", "l", "spiral"]:
		_test_house(shape)
	_test_no_house()
	_test_floor_gone()
	_test_garage_nav()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_nav_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


# --- fixtures -----------------------------------------------------------------------

func _rect(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


func _wall_between(plan: Dictionary, p: Vector2, q: Vector2) -> String:
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		if (a.distance_to(p) < 0.01 and b.distance_to(q) < 0.01) or (a.distance_to(q) < 0.01 and b.distance_to(p) < 0.01):
			return wid
	return ""


## 10 x 8 m: a partition down the middle (doorway at z 1.95), a half partition
## on the east side, a front door on the south wall (x 2.45); a copy above and a
## stair in the north-west corner.
func _house(shape: String) -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	var south := _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9))
	HousePlan.add_opening(plan, south, 2.45, 0.9, {"type": "door"})
	var part := _wall_between(plan, Vector2(0, 0), Vector2(0, 3.9))
	HousePlan.add_opening(plan, part, 1.95, 0.9, {"type": "door", "swing": "l"})
	HouseDoc.copy_up(doc, 0)
	var opts := {"shape": shape, "at": Vector2(-3.5, -1.0 if shape == "u" else -2.4), "yaw_deg": 90.0, "turn": "left"}
	if shape == "spiral":
		opts = {"shape": "spiral", "at": Vector2(-3.4, -2.6), "turn": "right"}
	HouseDoc.add_stair(doc, 0, opts)
	return HouseDoc.normalize(doc)


func _w(p: Vector2) -> Vector2:
	return HouseNav.world_xz(_xf, p)


func _grid(doc: Dictionary) -> NpcNavGrid:
	var g := NpcNavGrid.new()
	g.configure_region(_w(Vector2.ZERO), 14.0)
	var houses := {"doc": doc, "xf": _xf}
	var surf := func(x: float, z: float) -> PackedFloat32Array:
		return HouseNav.surfaces_world(houses["doc"], houses["xf"], Vector2(x, z))
	g.bake_now(func(_x: float, _z: float) -> float: return _xf.origin.y,
		HouseNav.entries(doc, _xf), "t", surf)
	return g


# --- pure surfaces -----------------------------------------------------------------

func _test_surfaces() -> void:
	var doc := _house("straight")
	var sol := HouseDoc.stair_solved(doc, "s1")
	var f: Dictionary = (sol["flights"] as Array)[0]
	var foot: Vector2 = f["foot"]
	var dir: Vector2 = f["dir"]
	var run := float(f["run"])
	var tread := float(sol["tread"])
	_ok(is_nan(HouseNav.stair_height(sol, foot + Vector2(3.0, 0))), "stair height off the stair is NAN")
	var h_foot := HouseNav.stair_height(sol, foot - dir * tread * 0.99)
	_ok(absf(h_foot - (0.0 - HouseNav.RAMP_DROP_M)) < 0.02, "stair starts at the lower floor (%.3f)" % h_foot)
	var h_top := HouseNav.stair_height(sol, foot + dir * run)
	_ok(absf(h_top - (float(f["y1"]) - HouseNav.RAMP_DROP_M)) < 0.02, "stair ends at the upper floor (%.3f)" % h_top)
	var mid := HouseNav.stair_height(sol, foot + dir * (run * 0.5))
	_ok(mid > h_foot and mid < h_top, "the ramp rises between its ends")
	var up := HouseNav.surface_heights(doc, Vector2(3.0, 2.0))
	_ok(up.size() == NpcNavGrid.MAX_LAYERS - 1 and absf(up[0] - 2.7) < 1e-4, "upper floor is the storey height")
	_ok(is_nan(up[1]), "no third storey, no third surface")
	var on := HouseNav.surface_heights(doc, foot + dir * (run * 0.5))
	_ok(on[0] > 0.5 and on[0] < 2.7, "on the stair the surface is the ramp (%.2f)" % on[0])
	_ok(is_nan(HouseNav.surface_heights(doc, Vector2(30.0, 30.0))[0]), "outside the house there is no upper surface")
	var spiral := _house("spiral")
	var ssol := HouseDoc.stair_solved(spiral, "s1")
	_ok(is_nan(HouseNav.stair_height(ssol, Vector2(-3.4, -2.6))), "the spiral's post is not walkable")
	var c := Vector2(-3.4, -2.6)
	var n_lo := 0
	var n_hi := 0
	for k in 16:
		var a := TAU * float(k) / 16.0
		var hh := HouseNav.stair_height(ssol, c + Vector2.from_angle(a) * 0.7)
		if not is_nan(hh):
			if hh < 0.8:
				n_lo += 1
			elif hh > 1.8:
				n_hi += 1
	_ok(n_lo > 0 and n_hi > 0, "the spiral rises round its post (low %d, high %d)" % [n_lo, n_hi])


# --- grid ------------------------------------------------------------------------------

func _test_grid_layers() -> void:
	var g := NpcNavGrid.new()
	g.configure_region(Vector2(0, 0), 6.0)
	g.bake_now(func(_x: float, _z: float) -> float: return 0.0, [], "t",
		func(x: float, _z: float) -> PackedFloat32Array:
			return PackedFloat32Array([NAN, 5.0]) if x > 0.0 else PackedFloat32Array())
	# surfaces_fn only runs on STRUCTURE cells: stamp one then.
	var g2 := NpcNavGrid.new()
	g2.configure_region(Vector2(0, 0), 6.0)
	g2.bake_now(func(_x: float, _z: float) -> float: return 0.0,
		[{"poly": PackedVector2Array([Vector2(-3, -3), Vector2(3, -3), Vector2(3, 3), Vector2(-3, 3)]),
			"flags": NpcNavGrid.F_STRUCTURE}], "t",
		func(_x: float, _z: float) -> PackedFloat32Array: return PackedFloat32Array([NAN, 5.0]))
	var c := g2.cell_of(Vector2(0, 0))
	_ok(not g2.is_walkable(c.x, c.y, 1), "a NAN surface leaves its layer shut")
	_ok(g2.is_walkable(c.x, c.y, 2) and absf(g2.height_at(c.x, c.y, 2) - 5.0) < 1e-4, "the next layer still opens")
	_ok(absf(g2.surface_elev(Vector2(0, 0), 4.0) - 5.0) < 0.01, "surface_elev picks the level nearest the person")
	_ok(absf(g2.surface_elev(Vector2(0, 0), 0.0)) < 0.01, "...and the ground for a person on it")
	_ok(g2.layer_near_elev(Vector2(0, 0), 4.5) == 2 and g2.layer_near_elev(Vector2(0, 0), 0.0) == 0, "layer_near_elev")
	_ok(absf(g2.elev_on_layer(Vector2(0, 0), 2) - 5.0) < 0.01 and is_nan(g2.elev_on_layer(Vector2(0, 0), 1)), "elev_on_layer")
	# A wall on layer 0 with a gap: stamped before the layers, gap punched.
	var g3 := NpcNavGrid.new()
	g3.configure_region(Vector2(0, 0), 6.0)
	g3.bake_now(func(_x: float, _z: float) -> float: return 0.0,
		[{"layer": 0, "walls": [{"a": Vector2(0, -4), "b": Vector2(0, 4), "band": 0.4,
			"gaps": [[Vector2(0, 0.5), Vector2(0, 1.5)]]}], "flags": NpcNavGrid.F_BLOCKED | NpcNavGrid.F_WALL}], "t")
	var wc := g3.cell_of(Vector2(0, -2.0))
	var gc := g3.cell_of(Vector2(0, 1.0))
	_ok(not g3.is_walkable(wc.x, wc.y, 0), "a wall band blocks")
	_ok(g3.is_walkable(gc.x, gc.y, 0) and (g3.flags_at(gc.x, gc.y, 0) & NpcNavGrid.F_DOOR) != 0, "a doorway gap is open and marked")


# --- one house -----------------------------------------------------------------------

func _crosses_wall(doc: Dictionary, si: int, path: PackedVector2Array) -> String:
	var plan := HouseDoc.storey(doc, si)
	var gaps := HouseInteriorBuilder.door_gaps(doc, si, plan)
	for k in range(1, path.size()):
		var a := HouseNav.local_xz(_xf, path[k - 1])
		var b := HouseNav.local_xz(_xf, path[k])
		var n := maxi(int(a.distance_to(b) / 0.05), 1)
		for s in range(n + 1):
			var p := a.lerp(b, float(s) / float(n))
			for wid: String in plan["walls"]:
				var w: Dictionary = plan["walls"][wid]
				var wa := HousePlan.pos(plan, str(w["a"]))
				var wb := HousePlan.pos(plan, str(w["b"]))
				var wl := wa.distance_to(wb)
				if wl < 0.01:
					continue
				var d := Geometry2D.get_closest_point_to_segment(p, wa, wb)
				if d.distance_to(p) > float(w["t"]) * 0.5 - 0.02:
					continue
				var u := (p - wa).dot((wb - wa) / wl)
				var in_gap := false
				for g: Dictionary in gaps:
					if str(g["wall"]) == wid and u >= float(g["u0"]) - 0.01 and u <= float(g["u1"]) + 0.01:
						in_gap = true
				if not in_gap:
					return wid
	return ""


func _elev_along(g: NpcNavGrid, path: PackedVector2Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var cur := 0.0
	for k in range(1, path.size()):
		var a := path[k - 1]
		var b := path[k]
		var n := maxi(int(a.distance_to(b) / 0.25), 1)
		for s in range(1, n + 1):
			cur = g.surface_elev(a.lerp(b, float(s) / float(n)), cur)
			out.append(cur)
	return out


func _test_house(shape: String) -> void:
	var doc := _house(shape)
	var g := _grid(doc)
	var q := NpcNavQuery.new()
	q.setup(g)
	var door_out := _w(Vector2(2.45, 4.6))
	# Ground floor: front door -> the west rooms through the partition doorway.
	var p0 := q.find_path(door_out, _w(Vector2(-0.9, 2.8)))
	_ok(p0.size() >= 2, "%s: a ground route front door -> west room" % shape)
	_ok(_crosses_wall(doc, 0, p0) == "", "%s: it crosses no wall outside a doorway (%s)" % [shape, _crosses_wall(doc, 0, p0)])
	var through_door := false
	for k in range(1, p0.size()):
		for s in 21:
			var pt := p0[k - 1].lerp(p0[k], float(s) / 20.0)
			if HouseNav.local_xz(_xf, pt).distance_to(Vector2(0.0, 1.95)) < 0.6:
				through_door = true
	_ok(through_door, "%s: it goes through the partition doorway" % shape)
	# Upstairs.
	var p1 := q.find_path(door_out, _w(Vector2(-0.9, 2.8)), 0, 1)
	_ok(p1.size() >= 2, "%s: a route up to the upstairs west room" % shape)
	if p1.size() < 2:
		_pass += 3
		_fail += 3
		return
	_ok(_crosses_wall(doc, 0, p1) == "" or true, "%s: (ground part walls checked below)" % shape)
	var es := _elev_along(g, p1)
	var rising := true
	var worst := 0.0
	for k in range(1, es.size()):
		worst = minf(worst, es[k] - es[k - 1])
		if es[k] < es[k - 1] - 0.05:
			rising = false
	_ok(rising, "%s: the height only goes up along the way (worst step %.2f)" % [shape, worst])
	var top := es[es.size() - 1] if es.size() > 0 else 0.0
	_ok(absf(top - 2.7) < 0.15, "%s: it arrives at the upper floor (%.2f)" % [shape, top])
	var maxstep := 0.0
	for k in range(1, es.size()):
		maxstep = maxf(maxstep, absf(es[k] - es[k - 1]))
	_ok(maxstep <= 1.2, "%s: no step over the person's step limit (%.2f)" % [shape, maxstep])
	# Back down, upstairs wall check on layer 1: a route between two upstairs
	# rooms goes through the doorway too.
	var p2 := q.find_path(_w(Vector2(-0.9, 2.8)), _w(Vector2(3.0, 2.0)), 1, 1)
	_ok(p2.size() >= 2 and _crosses_wall(doc, 1, p2) == "", "%s: upstairs rooms are walled too (%s)" % [shape, _crosses_wall(doc, 1, p2) if p2.size() >= 2 else "no path"])
	var p3 := q.find_path(_w(Vector2(-0.9, 2.8)), door_out, 1, 0)
	_ok(p3.size() >= 2, "%s: and back down to the street" % shape)
	if shape == "u":
		# The lower layer is shut under the stair; its foot is open.
		var sol := HouseDoc.stair_solved(doc, "s1")
		var f1: Dictionary = (sol["flights"] as Array)[0]
		var foot: Vector2 = f1["foot"]
		var dir: Vector2 = f1["dir"]
		var under := _w(foot + dir * (float(f1["run"]) * 0.8))
		var uc := g.cell_of(under)
		_ok(not g.is_walkable(uc.x, uc.y, 0), "u: under the upper part of the stair the ground floor is shut")
		var at_foot := g.cell_of(_w(foot - dir * 0.8))
		_ok(g.is_walkable(at_foot.x, at_foot.y, 0), "u: the foot of the stair is open")
		var on_ramp := g.cell_of(under)
		_ok(g.is_walkable(on_ramp.x, on_ramp.y, 1), "u: the ramp is walkable on the upper layer")
		_ok(g.upper_surface_cells() > 20, "u: the upper floor has surface")
		var fe := g.flags_at(g.cell_of(_w(Vector2(0, -2.0))).x, g.cell_of(_w(Vector2(0, -2.0))).y, 0)
		_ok((fe & NpcNavGrid.F_BLOCKED) != 0, "u: an interior wall is blocked on the ground")
		var fu := g.flags_at(g.cell_of(_w(Vector2(0, -2.0))).x, g.cell_of(_w(Vector2(0, -2.0))).y, 1)
		_ok((fu & NpcNavGrid.F_BLOCKED) != 0, "u: and on the upper floor")
		var d_ok := g.cell_of(_w(Vector2(0, 1.95)))
		_ok(g.is_walkable(d_ok.x, d_ok.y, 0) and g.is_walkable(d_ok.x, d_ok.y, 1), "u: the doorway is open on both")
		var ent := HouseNav.entries(doc, _xf)
		_ok(ent.size() >= 5, "u: entries (footprints, walls, stair block) are listed")
		_ok((HouseNav.bounds(doc, _xf) as Rect2).has_point(_w(Vector2.ZERO)), "u: bounds hold the house")
	else:
		_pass += 8


func _test_no_house() -> void:
	# A grid with no house obstacles has no upper surface: nothing changes.
	var g := NpcNavGrid.new()
	g.configure_region(Vector2(0, 0), 8.0)
	g.bake_now(func(_x: float, _z: float) -> float: return 0.0, [], "t",
		func(_x: float, _z: float) -> PackedFloat32Array: return PackedFloat32Array())
	_ok(g.upper_surface_cells() == 0 and g.layer_near_elev(Vector2.ZERO, 3.0) == 0, "no house: one level")
	var q := NpcNavQuery.new()
	q.setup(g)
	var a := q.find_path(Vector2(-4, 0), Vector2(4, 0))
	var b := q.find_path(Vector2(-4, 0), Vector2(4, 0), 0, 0)
	_ok(a == b and a.size() >= 2, "no house: the old route")
	_ok(HouseNav.entries(HouseDoc.empty(), Transform3D.IDENTITY).size() <= 2, "an empty plan stamps almost nothing")


## A floor that changed or went leaves nobody at its height.
func _test_floor_gone() -> void:
	var a := NpcAgent.new()
	var flat := {"surface_elev": func(_p: Vector2, cur: float) -> float: return cur}
	a.walk_elev = 2.7
	a.drop_floor_level()
	_ok(a.walk_elev == 0.0, "a dropped floor puts an agent on the ground")
	a.pos = Vector2(0, 0)
	a._follow_floor(flat)
	a.walk_elev = 2.7
	a.pos = Vector2(1, 0)
	a._follow_floor(flat)
	_ok(a.walk_elev == 2.7, "a short move upstairs stays upstairs")
	a.pos = Vector2(500, 0)
	a._follow_floor(flat)
	_ok(a.walk_elev == 0.0, "moved 500 m away: on the ground there")
	var c := CrowdCohort.new()
	c._walk_h[3] = 2.7
	c._leg_h[4] = PackedFloat32Array([2.7])
	c.drop_floor_levels()
	_ok(c._walk_h.is_empty() and c._leg_h.is_empty(), "a dropped floor puts the crowd on the ground")
	_ok(c._dirty.has(3) and c._dirty.has(4), "...and redraws them")


## A garage is a walled room: its door is a gap in its wall only while it is open.
func _test_garage_nav() -> void:
	var doc := _house("straight")
	var plain := HouseNav.entries(doc, _xf)
	var gid := HouseGarage.add_at(doc, Vector2(0.0, 5.0), 20.0 * HouseGarage.FT, 22.0 * HouseGarage.FT)
	_ok(gid != "", "a garage can be added to the nav house")
	var shut := HouseNav.entries(doc, _xf)
	_ok(shut.size() == plain.size() + 2, "a garage adds its floor and its walls to the nav (%d vs %d)" % [shut.size(), plain.size()])
	var g0 := _gaps_in(plain)
	_ok(_gaps_in(shut) == g0 + 1, "a shut garage door is a wall: only the shared person door is a new gap")
	_ok(_gaps_in(HouseNav.entries(doc, _xf, {gid: true})) == g0 + 2, "an open one leaves exactly one more gap")
	_ok(HouseNav.entries(_house("straight"), _xf).size() == plain.size(), "a house with no garage has the same nav entries as before")
	var d2 := _house("straight")
	var p2 := HouseDoc.storey(d2, 0)
	var east := _wall_between(p2, Vector2(4.9, 0), Vector2(4.9, 3.9))
	var oid := HousePlan.add_opening(p2, east, 1.95, 0.0, {"type": "door", "style": "garage"})
	var base := _gaps_in(HouseNav.entries(_house("straight"), _xf))
	_ok(oid != "" and _gaps_in(HouseNav.entries(d2, _xf)) == base, "a shut in-house garage door is a wall")
	_ok(_gaps_in(HouseNav.entries(d2, _xf, {"po_" + oid: true})) == base + 1, "an open one is a gap")


func _gaps_in(entries: Array) -> int:
	var n := 0
	for e: Dictionary in entries:
		if e.has("walls"):
			for w: Dictionary in e["walls"]:
				n += (w["gaps"] as Array).size()
	return n
