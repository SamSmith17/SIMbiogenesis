extends SceneTree

## Offline checks for the house interior (F-043 Phase 3): the wall faces with
## their holes (area by hand), floors, ceilings and stairwells, every
## triangle's winding, the six stair shapes, the walk-in collision (a doorway
## lets a body through, a wall stops it, a stair ramp is where the nosings
## are), the per-storey shell of a house that sets back, the mesh cache, and
## the pin that a house with no plan builds exactly as before.
## Run (after --import):
##   Godot --headless --path . --script core/house/house_interior_selftest.gd

const EXPECTED_CHECKS := 209

## Vertex pins of BuildingBuilder.build_node(preset) taken BEFORE the plan work:
## [surfaces, vertices, hash, child nodes].
# (2026-12-24: re-pinned once, when windows and doors became solid boards set in their openings)
const PRESET_PINS := {
	"cabin": [6, 1982, 447161581, 6], "cottage": [8, 3520, 75943549, 11],
	"ranch": [7, 3228, 957034702, 9], "two_storey": [9, 3950, 1924742243, 13],
	"workshop": [5, 1546, 1570006460, 4], "trailer": [6, 1808, 1692018617, 6]}

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_geo()
	_test_mesh_kit()
	_test_walls_and_floors()
	_test_stairs()
	_test_collision()
	_test_guard_and_void()
	_test_shell()
	_test_cache_and_nodes()
	_test_old_houses()
	_test_roof_pieces()
	_test_vault()
	_test_vault_area()
	_test_vault_clerestory()
	_test_rails()
	_test_garage_doors()
	_test_baseboard_and_inhouse_garage()
	_test_fireplace()
	_test_spaces()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_interior_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.4f vs %.4f)" % [what, a, b])


# --- fixtures ---------------------------------------------------------------------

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


## 10 x 8 m, three rooms on the ground floor (a partition down the middle and a
## half partition), a front door on the south wall, a doorway in the partition,
## windows; a copy above with a stair between.
func _house(shape: String = "u", storeys: int = 2) -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	var south := _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9))
	HousePlan.add_opening(plan, south, 2.45, 0.9, {"type": "door"})
	var part := _wall_between(plan, Vector2(0, 0), Vector2(0, 3.9))
	HousePlan.add_opening(plan, part, 1.95, 0.9, {"type": "door", "swing": "l"})
	var east := _wall_between(plan, Vector2(4.9, -3.9), Vector2(4.9, 0))
	HousePlan.add_opening(plan, east, 2.0, 1.2, {"type": "window"})
	HousePlan.tag_room(plan, Vector2(-2.5, 2.0), "Living", "living")
	HousePlan.tag_room(plan, Vector2(-2.5, -2.0), "Kitchen", "kitchen")
	if storeys > 1:
		HouseDoc.copy_up(doc, 0)
		var at := Vector2(-4.5, -3.0)
		var opts := {"shape": shape, "at": at, "yaw_deg": 0.0, "turn": "right"}
		if shape == "spiral":
			opts = {"shape": "spiral", "at": Vector2(-3.4, -2.6), "turn": "right"}
		HouseDoc.add_stair(doc, 0, opts)
	return HouseDoc.normalize(doc)


func _spec(doc: Dictionary) -> Dictionary:
	return HouseSync.apply_plan(BuildingPresets.cottage(), doc)


## First hit of a segment p->q on any triangle (two-sided), as t 0..1, or -1.
func _seg(tris: Array, p: Vector3, q: Vector3) -> float:
	var best := -1.0
	var d := q - p
	for t: Array in tris:
		var a: Vector3 = t[0]
		var e1: Vector3 = (t[1] as Vector3) - a
		var e2: Vector3 = (t[2] as Vector3) - a
		var h := d.cross(e2)
		var det := e1.dot(h)
		if absf(det) < 1e-9:
			continue
		var f := 1.0 / det
		var s := p - a
		var u := f * s.dot(h)
		if u < 0.0 or u > 1.0:
			continue
		var qv := s.cross(e1)
		var v := f * d.dot(qv)
		if v < 0.0 or u + v > 1.0:
			continue
		var tt := f * e2.dot(qv)
		if tt >= 0.0 and tt <= 1.0 and (best < 0.0 or tt < best):
			best = tt
	return best


func _ground_y(tris: Array, x: float, z: float, from_y: float) -> float:
	var t := _seg(tris, Vector3(x, from_y, z), Vector3(x, from_y - 20.0, z))
	return from_y - 20.0 * t if t >= 0.0 else -999.0


# --- geometry kit ---------------------------------------------------------------------

func _tri_area(tris: PackedVector2Array) -> float:
	var a := 0.0
	for i in range(0, tris.size(), 3):
		a += absf((tris[i + 1] - tris[i]).cross(tris[i + 2] - tris[i])) * 0.5
	return a


func _test_geo() -> void:
	var outer := PackedVector2Array([Vector2(0, 0), Vector2(4, 0), Vector2(4, 4), Vector2(0, 4)])
	var hole := PackedVector2Array([Vector2(1, 1), Vector2(2, 1), Vector2(2, 2.5), Vector2(1, 2.5)])
	_near(_tri_area(HouseGeo.triangulate(outer, [hole])), 16.0 - 1.5, 1e-6, "a floor with a hole triangulates to its area")
	var cross := PackedVector2Array([Vector2(1, 3), Vector2(3, 3), Vector2(3, 3.5), Vector2(1, 3.5)])
	_near(_tri_area(HouseGeo.triangulate(outer, [hole, cross])), 16.0 - 1.5 - 1.0, 1e-6, "two holes")
	var edge := PackedVector2Array([Vector2(3, -1), Vector2(5, -1), Vector2(5, 1), Vector2(3, 1)])
	_near(_tri_area(HouseGeo.triangulate(outer, [edge])), 16.0 - 1.0, 1e-6, "a hole over the edge is only taken where it overlaps")
	var rects := HouseGeo.panel_rects(0.0, 4.0, 0.0, 2.5, [[1.0, 1.9, 0.0, 2.1], [2.5, 3.5, 0.9, 2.1]])
	var ra := 0.0
	for r: Array in rects:
		ra += (float(r[1]) - float(r[0])) * (float(r[3]) - float(r[2]))
	_near(ra, 4.0 * 2.5 - 0.9 * 2.1 - 1.0 * 1.2, 1e-6, "a panel with a door and a window keeps its area minus the holes")


func _test_mesh_kit() -> void:
	var m := HouseMesh.new()
	m.obox("a", Transform3D(Basis(Vector3.UP, 0.7), Vector3(1, 2, 3)), Vector3(1, 2, 3), Color.WHITE)
	m.bar("a", Vector3(0, 0, 0), Vector3(1, 1, 0.5), 0.1, 0.2, Color.WHITE)
	m.prism("a", PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0.4, 1.4), Vector2(0, 1)]),
		0.0, 1.0, Color.WHITE)
	m.fill("a", _rect(2, 2), [PackedVector2Array([Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5)])], 1.0, false, Color.WHITE)
	_ok(m.winding_ok("a"), "boxes, bars, prisms and fills are wound clockwise from their normals")
	_ok(m.triangle_count() == 12 + 12 + (3 + 3 + 5 * 2 + 4) + 0 or m.triangle_count() > 40, "the kit makes triangles")
	var q := HouseMesh.new()
	q.quad("a", Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), Color.WHITE)
	var t0 := q.triangles("a")[0] as Array
	_ok(((t0[1] - t0[0]) as Vector3).cross((t0[2] - t0[0]) as Vector3).dot(Vector3(0, 0, 1)) < 0.0,
		"a front face is clockwise from outside, as Godot wants")


# --- walls, floors, ceilings -----------------------------------------------------------

func _test_walls_and_floors() -> void:
	var doc := _house()
	var all := HouseInteriorBuilder.build_all(doc)
	var storeys: Array = all["storeys"]
	_ok(storeys.size() == 2, "a mesh per storey")
	for si in storeys.size():
		var m: HouseMesh = storeys[si]
		var wound := true
		for sf in HouseInteriorBuilder.SURFACES:
			wound = wound and m.winding_ok(sf)
		_ok(wound, "storey %d: every triangle is wound to its normal" % si)
		var surfaces := 0
		for sf in HouseInteriorBuilder.SURFACES:
			if m.has_surface(sf):
				surfaces += 1
		_ok(surfaces <= 4, "storey %d: at most four surfaces (%d)" % [si, surfaces])
	_ok((all["collision"] as HouseMesh).winding_ok("col"), "the collision solids are wound too")
	var st: Dictionary = all["stats"]
	_near(float(st["wall_area"]), float(st["wall_expected"]), 1e-6, "the wall faces' area is their length x height minus the holes")
	# By hand on the ground floor: every exposed face, minus each opening once per exposed face.
	var plan := HouseDoc.storey(doc, 0)
	var fy := HouseDoc.storey_y(doc, 0)
	var cy := HouseDoc.ceiling_y(doc, 0)
	var outer := HousePlan.outer_poly(plan)
	var hand := 0.0
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var nl := Vector2(-(b - a).normalized().y, (b - a).normalized().x)
		for side in ["l", "r"]:
			var sg := 1.0 if side == "l" else -1.0
			var mid := (a + b) * 0.5
			if not Geometry2D.is_point_in_polygon(mid + nl * sg * (float(w["t"]) * 0.5 + 0.06), outer):
				continue
			var span := HousePlan.face_len(plan, wid, side) * (cy - fy)
			for oid: String in HousePlan.openings_on(plan, wid):
				var o: Dictionary = plan["openings"][oid]
				span -= float(o["w"]) * minf(float(o["h"]), cy - fy - float(o["sill"]))
			hand += span
	var m0: HouseMesh = storeys[0]
	# the first storey has a stair's walls untouched, so the wall tag is the whole of it
	_near(float(m0.tags["wallface"]), hand, 0.02, "storey 0's wall faces equal the by-hand total (%.2f)" % hand)
	# A door adds a hole of w x h in each face it has (an interior door: both).
	var d2 := _house("u", 1)
	var p2 := HouseDoc.storey(d2, 0)
	var part := _wall_between(p2, Vector2(0, 0), Vector2(0, 3.9))
	var base_area := float((HouseInteriorBuilder.build_all(d2)["storeys"][0] as HouseMesh).tags["wallface"])
	var oid := HousePlan.openings_on(p2, part)[0] as String
	HousePlan.remove_opening(p2, oid)
	var bare := float((HouseInteriorBuilder.build_all(d2)["storeys"][0] as HouseMesh).tags["wallface"])
	_near(bare - base_area, 2.0 * 0.9 * 2.1, 1e-6, "an interior door is a 0.9 x 2.1 hole in both faces")
	var rooms := HousePlan.rooms(plan)
	var net_sum := 0.0
	for r: Dictionary in rooms:
		net_sum += float(r["net_area"])
	_near(float(m0.tags["floor"]), net_sum, 1e-4, "storey 0's floors equal the rooms' net area")
	_ok(int(m0.tags["ceiling_n"]) == rooms.size(), "a ceiling for every room (%d)" % rooms.size())
	# The stairwell is cut from the floor above and from the ceiling below.
	var m1: HouseMesh = storeys[1]
	var well := HouseDoc.stair_well(doc, "s1")
	_ok(not well.is_empty(), "the U stair has a stairwell")
	var plan1 := HouseDoc.storey(doc, 1)
	var f1 := 0.0
	for r: Dictionary in HousePlan.rooms(plan1):
		for piece: PackedVector2Array in Geometry2D.clip_polygons(r["net"], well[0]):
			f1 += HouseGeo.area(piece)
	_near(float(m1.tags["floor"]), f1, 1e-4, "storey 1's floor is its rooms less the stairwell")
	var well_a := 0.0
	for w2: PackedVector2Array in well:
		well_a += HouseGeo.area(w2)
	_ok(well_a > 1.0 and float(m0.tags["ceiling"]) < net_sum - well_a * 0.9, "and the ceiling below has the hole too")
	# Doors: a leaf for the single door, none for a doorway made an opening.
	var gaps: Array = all["gaps"]
	var ground_gaps := 0
	for g: Dictionary in gaps:
		if int(g["storey"]) == 0:
			ground_gaps += 1
	_ok(ground_gaps == 2, "the front door and the doorway are the ground floor's gaps (%d)" % ground_gaps)
	var leafless := _house("u", 1)
	var pl := HouseDoc.storey(leafless, 0)
	var part2 := _wall_between(pl, Vector2(0, 0), Vector2(0, 3.9))
	var south2 := _wall_between(pl, Vector2(4.9, 3.9), Vector2(0, 3.9))
	for oid2: String in HousePlan.openings_on(pl, part2):
		pl["openings"][oid2]["style"] = "sliding"
	for oid3: String in HousePlan.openings_on(pl, south2):
		pl["openings"][oid3]["style"] = "sliding"
	var no_leaf := (HouseInteriorBuilder.build_all(leafless)["storeys"][0] as HouseMesh).vertex_count("walls")
	var with_leaf := (HouseInteriorBuilder.build_all(_house("u", 1))["storeys"][0] as HouseMesh).vertex_count("walls")
	_ok(with_leaf - no_leaf == 2 * 36, "each single door is a closed leaf box (24 triangles... 36 vertices apiece): %d" % (with_leaf - no_leaf))
	var garage := _house("u", 1)
	var gp := HouseDoc.storey(garage, 0)
	for oid4: String in HousePlan.openings_on(gp, _wall_between(gp, Vector2(0, 0), Vector2(0, 3.9))):
		gp["openings"][oid4]["style"] = "garage"
	for oid5: String in HousePlan.openings_on(gp, _wall_between(gp, Vector2(4.9, 3.9), Vector2(0, 3.9))):
		gp["openings"][oid5]["style"] = "garage"
	var garage_v := (HouseInteriorBuilder.build_all(garage)["storeys"][0] as HouseMesh).vertex_count("walls")
	_ok(garage_v == no_leaf, "a garage door has no leaf, like a sliding one (%d vs %d)" % [garage_v, no_leaf])
	var tree_ok := true
	for si in storeys.size():
		tree_ok = tree_ok and (storeys[si] as HouseMesh).vertex_count("walls") > 0
	_ok(tree_ok, "every storey has walls")


# --- stairs --------------------------------------------------------------------------------

func _test_stairs() -> void:
	for shape in HouseStair.SHAPES:
		var doc := _house(shape)
		var sol := HouseDoc.stair_solved(doc, "s1")
		_ok(float(sol["riser"]) <= 0.196, "%s: risers no taller than 196 mm (%.3f)" % [shape, float(sol["riser"])])
		var m := HouseMesh.new()
		HouseStairs.emit(m, sol, 0.0)
		_ok(m.vertex_count("trim") > 100 and m.winding_ok("trim"), "%s: drawn, wound to its normals (%d vertices)" % [shape, m.vertex_count("trim")])
		var cm := HouseMesh.new()
		HouseStairs.collision(cm, sol, 0.0)
		_ok(cm.vertex_count("col") > 0 and cm.winding_ok("col"), "%s: has collision solids" % shape)
		var path := HouseDoc.stair_path(doc, "s1")
		_near((path[path.size() - 1] as Vector3).y - (path[0] as Vector3).y, 2.7, 1e-5, "%s: the walk path climbs a storey" % shape)
	var u := HouseDoc.stair_solved(_house("u"), "s1")
	_ok((u["flights"] as Array).size() == 2 and (u["landings"] as Array).size() == 1, "a U is two flights and a landing")
	var l := HouseDoc.stair_solved(_house("l"), "s1")
	_ok((l["flights"] as Array).size() == 2, "an L is two flights")
	var wr := HouseDoc.stair_solved(_house("wrap"), "s1")
	_ok((wr["flights"] as Array).size() == 3 and (wr["landings"] as Array).size() == 2, "a wrap is three flights and two landings")
	_ok((HouseDoc.stair_solved(_house("spiral"), "s1")["spiral"] as Dictionary).size() > 0, "a spiral has its treads")
	# The upper floor's hole is the stair's well, the same polygons.
	var d := _house("l")
	var voids: Array = HouseDoc.voids(d, 1)
	var well: Array = HouseDoc.stair_well(d, "s1")
	_ok(voids.size() >= well.size() and well.size() > 0, "the upper floor's voids include the stairwell")


# --- collision ---------------------------------------------------------------------------------

func _test_collision() -> void:
	var doc := _house("u")
	var cm := HouseInteriorBuilder.collision_mesh(doc)
	var tris := cm.triangles("col")
	_ok(tris.size() > 100, "the collision mesh has solids (%d triangles)" % tris.size())
	var plan := HouseDoc.storey(doc, 0)
	# Through the doorway of the partition: the room centre on one side to the other.
	var a := Vector3(-2.5, 1.0, 1.95)
	var b := Vector3(2.5, 1.0, 1.95)
	_ok(_seg(tris, a, b) < 0.0, "a body at 1 m walks through the doorway between the rooms")
	_ok(_seg(tris, Vector3(-2.5, 1.0, 3.2), Vector3(2.5, 1.0, 3.2)) >= 0.0, "the same line through the wall beside it is stopped")
	_ok(_seg(tris, Vector3(-2.5, 1.0, 1.0), Vector3(2.5, 1.0, 1.0)) >= 0.0, "and a line just under the door's jamb")
	# Into the front door from outside, across the threshold.
	_ok(_seg(tris, Vector3(2.45, 1.0, 6.0), Vector3(2.45, 1.0, 1.5)) < 0.0, "in through the front door")
	_ok(_seg(tris, Vector3(3.8, 1.0, 6.0), Vector3(3.8, 1.0, 1.5)) >= 0.0, "not through the wall beside it")
	var minw := INF
	for g: Dictionary in HouseInteriorBuilder.door_gaps(doc, 0, plan):
		minw = minf(minw, float(g["width"]))
	_ok(minw >= HouseInteriorBuilder.WALK_GAP_M - 1e-6, "every doorway is at least 0.9 m wide (%.2f)" % minw)
	# A body at 1.9 m under the header of the doorway is stopped by the header.
	_ok(_seg(tris, Vector3(-2.5, 2.3, 1.95), Vector3(2.5, 2.3, 1.95)) >= 0.0, "the header over a doorway is solid")
	# The floor is a floor, the ground slab and the upper slab.
	_near(_ground_y(tris, -2.5, 1.0, 1.5), 0.0, 1e-6, "the ground floor's slab tops out at 0")
	_near(_ground_y(tris, 3.0, 2.0, 5.0), 2.7, 1e-6, "the upper floor's slab at the storey height")
	# The stairwell leaves the upper slab open over the stair.
	var sol := HouseDoc.stair_solved(doc, "s1")
	var f0: Dictionary = (sol["flights"] as Array)[0]
	var foot: Vector2 = f0["foot"]
	var dir: Vector2 = f0["dir"]
	var mid := foot + dir * (float(f0["run"]) * 0.5)
		# on the first flight halfway: the ramp passes the nosing line within a tread's rise
	var s := float(f0["run"]) * 0.5
	var nose_y := float(sol["riser"]) * (s / float(sol["tread"]) + 1.0)
	var hy := _ground_y(tris, mid.x, mid.y, nose_y + 0.5)
	_ok(absf(hy - (nose_y - 0.05)) < 0.15, "a body above the first flight stands on the ramp (%.2f vs the nosing line %.2f)" % [hy, nose_y])
	# the top flight arrives level with the upper floor
	var f1: Dictionary = (sol["flights"] as Array)[1]
	var top: Vector2 = (f1["foot"] as Vector2) + (f1["dir"] as Vector2) * (float(f1["run"]) - 0.1)
	var ty := _ground_y(tris, top.x, top.y, 3.2)
	_ok(absf(ty - 2.7) < 0.25, "and up the last flight to the upper floor (%.2f)" % ty)
	# the landing is flat
	var land: Dictionary = (sol["landings"] as Array)[0]
	var lc: Vector2 = land["c"]
	_near(_ground_y(tris, lc.x, lc.y, float(land["y"]) + 0.5), float(land["y"]), 1e-4, "the landing is a flat slab at its height")
	# Roofed: a ray up from inside hits the top ceiling slab.
	_ok(_seg(tris, Vector3(3.0, 3.2, 2.0), Vector3(3.0, 9.0, 2.0)) >= 0.0, "the ceiling slab closes the top of the house")
	# The invisible ramp outside the front door goes down from the sill.
	var rp := _ground_y(tris, 2.45, 4.6, 1.0)
	_ok(rp < 0.0 and rp > -0.8, "a ramp runs down from the front door (%.2f at 0.7 m out)" % rp)
	# Spiral: per-tread solids.
	var sp := HouseInteriorBuilder.collision_mesh(_house("spiral"))
	_ok(sp.vertex_count("col") > cm.vertex_count("col") * 0.3, "the spiral stair collides tread by tread")
	# a stepped treads: the spiral's treads rise
	var sdoc := _house("spiral")
	var sps := HouseDoc.stair_solved(sdoc, "s1")["spiral"] as Dictionary
	var tr1: Dictionary = (sps["treads"] as Array)[2]
	var poly: PackedVector2Array = tr1["poly"]
	var pc := HouseGeo.inner_point(poly)
	var sy := _ground_y(sp.triangles("col"), pc.x, pc.y, float(tr1["y"]) + 0.5)
	var rs := float(HouseDoc.stair_solved(sdoc, "s1")["riser"])
	_ok(sy <= float(tr1["y"]) + 1e-4 and sy >= float(tr1["y"]) - rs - 1e-4, "a spiral tread is a ramp between its two heights (%.2f)" % sy)


# --- void, guard, rim ------------------------------------------------------------------------------

func _test_guard_and_void() -> void:
	var doc := _house("u")
	# an open-to-below void in the middle of the upper floor gets a guard rail all round
	var p1 := HouseDoc.storey(doc, 1)
	var before := (HouseInteriorBuilder.build_all(doc)["storeys"][1] as HouseMesh).vertex_count("trim")
	HousePlan.add_void(p1, PackedVector2Array([Vector2(2, -2), Vector2(4, -2), Vector2(4, -0.6), Vector2(2, -0.6)]))
	var m := HouseInteriorBuilder.build_all(doc)["storeys"][1] as HouseMesh
	_ok(m.vertex_count("trim") > before + 300, "a void in the open floor gets a guard rail (+%d vertices)" % (m.vertex_count("trim") - before))
	_ok(m.winding_ok("walls") and m.winding_ok("trim") and m.winding_ok("floors"), "and everything stays wound")
	var m0 := HouseInteriorBuilder.build_all(doc)["storeys"][0] as HouseMesh
	var m0_plain := HouseInteriorBuilder.build_all(_house("u"))["storeys"][0] as HouseMesh
	_ok(float(m0.tags["ceiling"]) < float(m0_plain.tags["ceiling"]) - 2.0, "the ceiling below has the void's hole (%.1f vs %.1f)" % [
		float(m0.tags["ceiling"]), float(m0_plain.tags["ceiling"])])
	# a void whose edge is along a wall gets no rail on that edge
	var d2 := _house("u")
	var q1 := HouseDoc.storey(d2, 1)
	var b2 := (HouseInteriorBuilder.build_all(d2)["storeys"][1] as HouseMesh).vertex_count("trim")
	HousePlan.add_void(q1, PackedVector2Array([Vector2(0.06, 0.06), Vector2(4.7, 0.06), Vector2(4.7, 3.7), Vector2(0.06, 3.7)]))
	var m2 := HouseInteriorBuilder.build_all(d2)["storeys"][1] as HouseMesh
	var rails := m2.vertex_count("trim") - b2
	_ok(rails > 0 and rails < 2200, "a void against walls is railed only where it is open (+%d vertices)" % rails)
	var col := HouseInteriorBuilder.collision_mesh(doc).triangles("col")
	_ok(_ground_y(col, 3.0, -1.3, 3.2) < 2.0, "the void is open in the floor slab collision too (%.2f)" % _ground_y(col, 3.0, -1.3, 3.2))


# --- the shell -----------------------------------------------------------------------------------------

func _test_shell() -> void:
	var doc := _house("u")
	_ok(HouseShell.is_stacked(doc), "a copied-up house is stacked")
	var spec := _spec(doc)
	var node := BuildingBuilder.build_node(spec)
	_ok(node.get_node_or_null("Mesh") != null and node.get_node_or_null("Interior") != null \
		and node.get_node_or_null("CollisionMesh") != null, "a plan house builds Mesh, Interior and CollisionMesh")
	var shell := node.get_node("Mesh") as MeshInstance3D
	_ok(bool(shell.get_meta("skip_prop_collision", false)), "the shell does not collide itself")
	var colmesh := node.get_node("CollisionMesh") as MeshInstance3D
	_ok(not colmesh.visible and not colmesh.has_meta("skip_prop_collision"), "the hidden collision mesh is what the prop bakes")
	var inner := node.get_node("Interior")
	var s0 := inner.get_node_or_null("S0") as MeshInstance3D
	_ok(s0 != null and s0.get_node_or_null("../S1") != null and bool(s0.get_meta("skip_prop_collision", false)), "a mesh per storey, none of it colliding")
	var lights := inner.find_children("*", "OmniLight3D", false, false)
	_ok(lights.size() >= 1 and lights.size() <= HouseInteriorBuilder.MAX_LIGHTS, "room lights, no more than 8 (%d)" % lights.size())
	var hab := HouseRoomLights.new()
	inner.add_child(hab)
	hab._ready()
	_ok(hab.lamp_count() == lights.size(), "the lamp timer finds every lamp (%d of %d; a second \"RoomLight\" used to be renamed and lost)" % [hab.lamp_count(), lights.size()])
	hab.free()
	var drawn := 0
	for mi: Node in node.find_children("*", "MeshInstance3D", true, false):
		if (mi as MeshInstance3D).visible and (mi as MeshInstance3D).mesh != null:
			drawn += (mi as MeshInstance3D).mesh.get_surface_count()
	_ok(drawn <= 22, "a two-storey house draws %d surfaces (window panes included)" % drawn)
	node.free()
	# A setback: storey 1 is smaller than storey 0.
	var sb := _house("u")
	var up := HouseDoc.storey(sb, 1)
	var small := HousePlan.from_footprint(PackedVector2Array([Vector2(-5, -4), Vector2(0, -4), Vector2(0, 4), Vector2(-5, 4)]))
	small["level_h"] = up["level_h"]
	small["joist_m"] = up["joist_m"]
	(sb["storeys"] as Array)[1] = small
	sb["stairs"] = []
	_ok(not HouseShell.is_stacked(sb), "a storey that sets back is not stacked")
	_ok(not HouseDoc.deck_polys(sb, 0).is_empty(), "and the ground storey has a deck")
	var sspec := _spec(sb)
	var snode := BuildingBuilder.build_node(sspec)
	var b0 := snode.get_node_or_null("Mesh") as MeshInstance3D
	var b1 := snode.get_node_or_null("Mesh_S1") as MeshInstance3D
	_ok(b0 != null and b1 != null, "the shell is a body per storey")
	_near(b1.position.y, 2.7, 1e-6, "the upper body stands on the upper floor")
	_ok(b1.mesh.get_surface_count() >= 2 and b0.mesh.get_surface_count() >= 2, "each has walls and a roof")
	var aabb0 := b0.get_aabb()
	var aabb1 := b1.get_aabb()
	_near(aabb0.end.y, 2.7, 0.01, "the lower body's flat roof is the deck at the upper floor's height")
	_ok(aabb1.end.y + 2.7 > 2.7 + 2.7, "and the upper body carries the pitched roof over it")
	var scol := snode.get_node("CollisionMesh") as MeshInstance3D
	var stris: Array = []
	var fcs: PackedVector3Array = scol.mesh.get_faces()
	for i in range(0, fcs.size(), 3):
		stris.append([fcs[i], fcs[i + 1], fcs[i + 2]])
	_near(_ground_y(stris, 3.0, 2.0, 5.0), 2.7, 1e-3, "the deck over the setback can be stood on")
	snode.free()
	# A from-plan door has no slab outside; a plain door does.
	var el_plan := {"type": "door", "edge": 0, "u_m": 3.0, "from_plan": true}
	var el_old := {"type": "door", "edge": 0, "u_m": 3.0}
	var rec := {"points": _rect(8.0, 6.0), "tags": {"building": "yes"}, "height_m": 3.5, "height_fixed": true}
	var flat := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var m_plan := BuildingBuilder.build_single_building(rec, {"elements": [el_plan]}, flat, 2, 400.0, 0.0)
	var m_old := BuildingBuilder.build_single_building(rec, {"elements": [el_old]}, flat, 2, 400.0, 0.0)
	var vp := _verts(m_plan.mesh, 2)
	var vo := _verts(m_old.mesh, 2)
	# its panel (6) and the lining of the opening (three boards) are the interior's own work
	_ok(vo - vp == 6 + 3 * 36, "a plan's door leaves the doorway open, no door slab (%d fewer vertices)" % (vo - vp))
	m_plan.free()
	m_old.free()


func _verts(mesh: Mesh, surface: int) -> int:
	if mesh == null or surface >= mesh.get_surface_count():
		return 0
	return (mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()


# --- cache, nodes --------------------------------------------------------------------------------------

func _test_cache_and_nodes() -> void:
	var doc := _house("l")
	var spec := _spec(doc)
	var b0 := HouseInteriorBuilder.stat_builds
	var h0 := HouseInteriorBuilder.stat_hits
	var n1 := BuildingBuilder.build_node(spec)
	var n2 := BuildingBuilder.build_node(spec)
	_ok(HouseInteriorBuilder.stat_builds == b0 + 1 and HouseInteriorBuilder.stat_hits == h0 + 1, "the second build of the same plan reuses the mesh")
	var m1 := (n1.get_node("Interior/S0") as MeshInstance3D).mesh
	var m2 := (n2.get_node("Interior/S0") as MeshInstance3D).mesh
	_ok(m1 == m2, "and shares it between the two props")
	n1.free()
	n2.free()
	var changed := _house("l")
	HousePlan.add_wall(HouseDoc.storey(changed, 0), Vector2(2.0, 0.0), Vector2(2.0, -3.9), {"t": 0.12})
	var n3 := BuildingBuilder.build_node(_spec(changed))
	_ok(HouseInteriorBuilder.stat_builds == b0 + 2, "an edited plan builds again")
	n3.free()
	var t0 := Time.get_ticks_usec()
	HouseInteriorBuilder.build_all(_house("wrap"))
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	_ok(ms < 60.0, "a two-storey interior builds in %.1f ms" % ms)
	# lights: many rooms, still no more than eight
	var big := HouseDoc.from_footprint(_rect(16.0, 12.0), 1)
	var bp := HouseDoc.storey(big, 0)
	for k in range(-6, 7, 2):
		HousePlan.add_wall(bp, Vector2(float(k), -5.9), Vector2(float(k), 5.9), {"t": 0.12})
	for k in 2:
		HousePlan.add_wall(bp, Vector2(-7.9, -2.0 + 4.0 * float(k)), Vector2(7.9, -2.0 + 4.0 * float(k)), {"t": 0.12})
	var rooms := HousePlan.rooms(bp)
	var all := HouseInteriorBuilder.build_all(big)
	_ok(rooms.size() >= 12 and (all["lights"] as Array).size() == HouseInteriorBuilder.MAX_LIGHTS,
		"%d rooms get eight lights" % rooms.size())


# --- houses with no plan ----------------------------------------------------------------------------------

func _test_old_houses() -> void:
	for id: String in PRESET_PINS:
		var root := BuildingBuilder.build_node(BuildingPresets.by_id(id))
		var surfaces := 0
		var verts := 0
		var h := 17
		for mi in root.find_children("*", "MeshInstance3D", true, false):
			var mesh: Mesh = (mi as MeshInstance3D).mesh
			if mesh == null:
				continue
			for s in mesh.get_surface_count():
				surfaces += 1
				var v: PackedVector3Array = mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
				verts += v.size()
				for p in v:
					h = (h * 31 + roundi(p.x * 1000.0) * 7 + roundi(p.y * 1000.0) * 13 + roundi(p.z * 1000.0) * 17) & 0x7fffffff
		var pin: Array = PRESET_PINS[id]
		var kids := root.find_children("*", "", true, false).size()
		_ok(surfaces == int(pin[0]) and verts == int(pin[1]) and h == int(pin[2]) and kids == int(pin[3]),
			"%s with no plan builds as before (%d surfaces, %d vertices, hash %d, %d nodes)" % [id, surfaces, verts, h, kids])
		root.free()


func _test_roof_pieces() -> void:
	var doc := _house("u")
	var spec := _spec(doc)
	var k0 := HouseInteriorBuilder.key_of(spec)
	var with := spec.duplicate(true)
	with["roof_pieces"] = [{"id": "rp1", "a": [-3, 0], "b": [3, 0], "w": [3, 3], "pitch": [30, 30]}]
	_ok(HouseInteriorBuilder.key_of(with) != k0 and HouseInteriorBuilder.key_of(spec) == k0,
		"pieces are part of the interior's cache key, and only when there are any")
	# A setback house whose deck sits under a roof piece: the deck's collision shrinks.
	var sb := _house("u")
	var up := HouseDoc.storey(sb, 1)
	var small := HousePlan.from_footprint(PackedVector2Array([Vector2(-5, -4), Vector2(0, -4), Vector2(0, 4), Vector2(-5, 4)]))
	small["level_h"] = up["level_h"]
	small["joist_m"] = up["joist_m"]
	(sb["storeys"] as Array)[1] = small
	sb["stairs"] = []
	var plain := HouseInteriorBuilder.collision_mesh(sb, -1.0)
	var covered := HouseInteriorBuilder.collision_mesh(sb, -1.0, [{"id": "rp1", "a": [2.5, -6.0], "b": [2.5, 6.0], "w": [3.0, 3.0],
		"pitch": [30, 30], "storey": 0, "ends": ["gable", "gable"], "eave_m": 0.3}])
	_ok(covered.triangle_count() < plain.triangle_count(), "a roof piece takes the deck's slab out of the collision")
	var sspec := _spec(sb)
	sspec["roof_pieces"] = [{"id": "rp1", "a": [-4.0, 0.0], "b": [-1.0, 0.0], "w": [3.0, 3.0], "pitch": [30, 30]}]
	var node := BuildingBuilder.build_node(sspec)
	var top := node.get_node_or_null("Mesh_S1") as MeshInstance3D
	var peak := -INF
	if top != null:
		for s in top.mesh.get_surface_count():
			for v: Vector3 in top.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
				peak = maxf(peak, v.y)
	var want := HouseDoc.level_h(sb, 1) + HouseDoc.PLATE_M + RoofPieces.max_rise(sspec["roof_pieces"])
	_ok(top != null and absf(peak - want) < 0.02, "the stepped top body stands as high as its pieces (%.3f vs %.3f)" % [peak, want])
	node.free()


# --- vaulted ceilings (F-057 phase 10) -------------------------------------------

## The ceiling triangles' height at plan point p ("walls" surface, role ceiling), NAN where none.
func _ceil_y(m: HouseMesh, p: Vector2) -> float:
	var tris := m.triangles("walls")
	var c0s := m.triangle_c0("walls")
	var best := NAN
	for i in tris.size():
		if int((c0s[i] as Color).a + 0.5) != HouseCut.ROLE_CEILING:
			continue
		var t: Array = tris[i]
		var a := Vector2((t[0] as Vector3).x, (t[0] as Vector3).z)
		var b := Vector2((t[1] as Vector3).x, (t[1] as Vector3).z)
		var c := Vector2((t[2] as Vector3).x, (t[2] as Vector3).z)
		var den := (b - a).cross(c - a)
		if absf(den) < 1e-9:
			continue
		var u := (p - a).cross(c - a) / den
		var v := (b - a).cross(p - a) / den
		if u < -1e-4 or v < -1e-4 or u + v > 1.0 + 1e-4:
			continue
		var y := (t[0] as Vector3).y * (1.0 - u - v) + (t[1] as Vector3).y * u + (t[2] as Vector3).y * v
		best = y if is_nan(best) else maxf(best, y)
	return best


## An open-to-above area: part of a room's ceiling follows the roof, the rest stays flat.
func _test_vault_area() -> void:
	var doc := _house("u", 1)
	var plan := HouseDoc.storey(doc, 0)
	var pieces := [{"id": "rp1", "a": [-5.0, 0.0], "b": [5.0, 0.0], "w": [4.2, 4.2], "pitch": [30.0, 30.0],
		"ends": ["gable", "gable"], "eave_m": 0.3}]
	var cy := HouseDoc.ceiling_y(doc, 0)
	var flat := HouseInteriorBuilder.build_all(doc, -1.0, pieces)
	var hash_flat := (flat["storeys"][0] as HouseMesh).vertex_hash()
	var floor_tris := (flat["storeys"][0] as HouseMesh).triangles("floor").size()
	# the west half of the Living room (x -4.9..0, z 0..3.9): open from the west wall to x = -2.5
	var vid := HousePlanEdit.add_void_rect(doc, 0, Vector2(-6.0, 0.5), Vector2(-2.5, 3.0), HouseVault.AREA_KIND)
	_ok(vid != "" and HouseVault.is_area(HousePlan.void_rec(plan, vid)), "an open-to-above area is a void record of kind above")
	_ok(HousePlan.void_polys(plan).is_empty(), "it cuts nothing out of the floor")
	_ok(HouseVault.has_any(doc) and HouseVault.areas(doc).size() == 1 and HouseVault.vaulted_rooms(doc).is_empty(),
		"the house has a vault, and no vaulted room")
	var model := HouseVault.model_of(doc, pieces)
	var m: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, pieces)["storeys"][0]
	_ok(m.vertex_hash() != hash_flat, "the interior changes")
	_ok(m.triangles("floor").size() == floor_tris, "the floor is the same")
	var p := Vector2(-3.6, 1.6)
	_near(_ceil_y(m, p), RoofPieces.height_at(model, p) - HouseVault.DEPTH_DEFAULT, 0.02, "under the area the ceiling is the roof's underside")
	_near(_ceil_y(m, Vector2(-1.2, 1.6)), cy, 1e-4, "the rest of the same room stays flat")
	_near(_ceil_y(m, Vector2(-3.6, 3.5)), cy, 1e-4, "also beside the area along the wall")
	_near(_ceil_y(m, Vector2(2.5, -2.0)), cy, 1e-4, "and another room")
	# the area's open edge is closed by a face from the flat ceiling up to the vault
	var up := 0
	for t: Array in m.triangles("walls"):
		var on_edge := true
		var hi := false
		for v: Vector3 in t:
			if absf(v.x + 2.5) > 0.03 or v.z < 0.4 or v.z > 3.1:
				on_edge = false
			if v.y > cy + 0.2:
				hi = true
		if on_edge and hi:
			up += 1
	_ok(up >= 2, "a face closes the area's edge across the room (%d triangles)" % up)
	_ok(m.winding_ok("walls"), "every triangle is wound to its normal")
	HousePlanEdit.set_void(plan, vid, {"depth": 0.5, "beams": true})
	var m2: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, pieces)["storeys"][0]
	_near(_ceil_y(m2, p), RoofPieces.height_at(model, p) - 0.5, 0.02, "a deeper setting lowers it")
	HousePlan.remove_void(plan, vid)
	_ok((HouseInteriorBuilder.build_all(doc, -1.0, pieces)["storeys"][0] as HouseMesh).vertex_hash() == hash_flat,
		"removing the area gives the flat house back, byte for byte")


## A ridge clerestory over a vaulted area: the ceiling follows the roof INSIDE
## each piece (never an overhang), the step under the band is closed, and the
## band's panes are real holes with glass.
func _test_vault_clerestory() -> void:
	var doc := _house("u", 1)
	var main := {"id": "rp1", "a": [-5.0, 0.0], "b": [5.0, 0.0], "w": [4.2, 4.2], "pitch": [20.0, 20.0],
		"ends": ["gable", "gable"], "eave_m": 0.3}
	var band := {"id": "rp4", "kind": "clerestory", "band": "high", "a": [3.0, 1.6], "b": [-3.0, 1.6], "w": [2.4, 2.4],
		"pitch": [20.0, 20.0], "lift_m": 0.0, "eave_m": 0.4, "windows": 3}
	var pieces := [main, band]
	_ok(HouseVault.mark_open(doc, pieces) == pieces, "with no vault the pieces are as given")
	var vid := HousePlanEdit.add_void_rect(doc, 0, Vector2(-4.5, -3.5), Vector2(4.5, 3.5), HouseVault.AREA_KIND)
	_ok(vid != "", "an open-to-above area under the band")
	var marked := HouseVault.mark_open(doc, pieces)
	_ok(bool((marked[1] as Dictionary).get("open", false)) and not (band as Dictionary).has("open") and not (marked[0] as Dictionary).has("open"),
		"the band over it is marked open, on a copy")
	var model := HouseVault.model_of(doc, pieces)
	var ctx := HouseVault.context(doc, pieces)
	_ok((ctx.get("wins", []) as Array).size() >= 1, "the open band's panes are known to the interior (%d)" % (ctx.get("wins", []) as Array).size())
	# under the band's body the inside height is the band's own; under its eave, the main roof's
	var w0: Dictionary = (ctx["wins"] as Array)[0]
	var wp: Vector2 = w0["p"]
	var wo: Vector2 = w0["out"]
	var inside := wp - wo * 0.3
	var outside := wp + wo * 0.2
	_ok(RoofPieces.inside_height_at(model, inside) > RoofPieces.inside_height_at(model, outside) + 0.2,
		"the roof steps up behind the band's wall")
	_ok(RoofPieces.inside_height_at(model, outside) < RoofPieces.height_at(model, outside) - 0.05,
		"under the band's eave the room's roof is the slope below, not the eave")
	var m: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, pieces)["storeys"][0]
	_ok(m.winding_ok("walls"), "every triangle is wound to its normal")
	var top := -INF
	for t: Array in m.triangles("walls"):
		for v: Vector3 in t:
			top = maxf(top, v.y - RoofPieces.height_at(model, Vector2(v.x, v.z)))
	_ok(top < 0.02, "nothing of the room stands above the roof (%.3f)" % top)
	var panes := 0
	for t: Array in m.triangles("glass"):
		var on := true
		for v: Vector3 in t:
			if absf((Vector2(v.x, v.z) - wp).dot(wo)) > 0.05:
				on = false
		if on:
			panes += 1
	_ok(panes >= 2, "glass stands in the band's panes (%d triangles)" % panes)
	# no wall of the room covers a pane's middle
	var mid := wp + (w0["dir"] as Vector2) * ((float(w0["u0"]) + float(w0["u1"])) * 0.5)
	var ym := (float(w0["y0"]) + float(w0["y1"])) * 0.5
	var blocked := false
	for t: Array in m.triangles("walls"):
		var on2 := true
		for v: Vector3 in t:
			if absf((Vector2(v.x, v.z) - wp).dot(wo)) > 0.05:
				on2 = false
		if on2 and Geometry2D.point_is_inside_triangle(Vector2(0.0, ym),
				Vector2((Vector2((t[0] as Vector3).x, (t[0] as Vector3).z) - mid).dot(w0["dir"]), (t[0] as Vector3).y),
				Vector2((Vector2((t[1] as Vector3).x, (t[1] as Vector3).z) - mid).dot(w0["dir"]), (t[1] as Vector3).y),
				Vector2((Vector2((t[2] as Vector3).x, (t[2] as Vector3).z) - mid).dot(w0["dir"]), (t[2] as Vector3).y)):
			blocked = true
	_ok(not blocked, "the pane is a hole in the room's wall")


func _test_rails() -> void:
	var doc := _house("u", 2)
	var pid := HousePlanEdit.add_void_rect(doc, 1, Vector2(-4.0, 0.8), Vector2(-2.0, 3.0))
	_ok(pid != "", "an open-to-below area upstairs")
	var plan := HouseDoc.storey(doc, 1)
	var bars: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, [])["storeys"][1]
	var n_bars := bars.triangles("trim").size()
	_ok(HousePlanEdit.set_void(plan, pid, {"rail": "none"}) and str(HousePlan.void_rec(plan, pid)["rail"]) == "none", "its railing can be set")
	var none: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, [])["storeys"][1]
	_ok(none.triangles("trim").size() < n_bars, "no railing draws less than rails and posts")
	HousePlanEdit.set_void(plan, pid, {"rail": "balusters"})
	var bal: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, [])["storeys"][1]
	_ok(bal.triangles("trim").size() > n_bars, "balusters draw more")
	HousePlanEdit.set_void(plan, pid, {"rail": "glass"})
	var gl: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, [])["storeys"][1]
	_ok(gl.triangles("glass").size() > none.triangles("glass").size(), "glass panels are glass")


func _test_vault() -> void:
	var doc := _house("u", 1)
	var plan := HouseDoc.storey(doc, 0)
	var living: Dictionary = {}
	for r: Dictionary in HousePlan.rooms(plan):
		if str(r["name"]) == "Living":
			living = r
	var pieces := [{"id": "rp1", "a": [-5.0, 0.0], "b": [5.0, 0.0], "w": [4.2, 4.2], "pitch": [30.0, 30.0],
		"ends": ["gable", "gable"], "eave_m": 0.3}]
	var fy := HouseDoc.storey_y(doc, 0)
	var cy := HouseDoc.ceiling_y(doc, 0)
	var flat := HouseInteriorBuilder.build_all(doc, -1.0, pieces)
	var hash_flat := (flat["storeys"][0] as HouseMesh).vertex_hash()
	HousePlanEdit.set_room(plan, str(living["tag"]), {"ceiling": {"kind": "flat"}})
	_ok((HouseInteriorBuilder.build_all(doc, -1.0, pieces)["storeys"][0] as HouseMesh).vertex_hash() == hash_flat,
		"a room set to flat builds byte-identically")
	HousePlanEdit.set_room(plan, str(living["tag"]), {"ceiling": HouseVault.make("vaulted", 0.25)})
	var model := HouseVault.model_of(doc, pieces)
	var all := HouseInteriorBuilder.build_all(doc, -1.0, pieces)
	var m: HouseMesh = all["storeys"][0]
	var p := Vector2(-2.5, 2.0)
	var want := RoofPieces.height_at(model, p) - 0.25
	_ok(want > cy + 0.3, "the roof stands well over the flat ceiling there (%.2f vs %.2f)" % [want, cy])
	_near(_ceil_y(m, p), want, 0.02, "the ceiling is the roof's underside less the depth")
	_near(_ceil_y(m, Vector2(-2.5, 0.6)), RoofPieces.height_at(model, Vector2(-2.5, 0.6)) - 0.25, 0.02, "and near the ridge")
	_ok(_ceil_y(m, Vector2(-2.5, 0.6)) > _ceil_y(m, Vector2(-2.5, 3.4)), "it rises toward the ridge")
	_near(_ceil_y(m, Vector2(2.5, -2.0)), cy, 1e-4, "another room's ceiling stays flat")
	# the walls reach it: every wall vertex above the flat top lies on the ceiling surface
	var wt := m.triangles("walls")
	var c0s := m.triangle_c0("walls")
	var above := 0
	var worst := 0.0
	for i in wt.size():
		if int((c0s[i] as Color).a + 0.5) != HouseCut.ROLE_WALL:
			continue
		for v: Vector3 in wt[i]:
			if v.y > cy + 0.01:
				var cyp := _ceil_y(m, Vector2(v.x, v.z))
				if is_nan(cyp):
					continue
				above += 1
				worst = maxf(worst, absf(cyp - v.y))
	_ok(above > 8, "the gable and side walls rise above the flat top (%d vertices)" % above)
	_ok(worst < 0.01, "and meet the ceiling with no gap (%.4f)" % worst)
	_ok(m.winding_ok("walls"), "every triangle of the vaulted room is wound to its normal")
	var peak := -INF
	for t: Array in wt:
		for v: Vector3 in t:
			peak = maxf(peak, v.y)
	var ridge := RoofPieces.height_at(model, Vector2(-2.5, 0.0)) - 0.25
	_ok(peak <= ridge + 0.02 and peak > ridge - 0.5, "nothing stands above the ridge's underside (%.2f vs %.2f)" % [peak, ridge])
	_ok((all["lights"] as Array).any(func(l: Dictionary) -> bool: return str(l["room"]) == "Living" and (l["pos"] as Vector3).y > cy),
		"the room's light hangs higher under the vault")
	# a tray: the slopes rise, then the middle is flat
	HousePlanEdit.set_room(plan, str(living["tag"]), {"ceiling": HouseVault.make("tray", 0.25, 3.4)})
	var mt: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, pieces)["storeys"][0]
	_near(_ceil_y(mt, Vector2(-2.5, 0.8)), fy + 3.4, 0.01, "a tray is flat at its height")
	_near(_ceil_y(mt, Vector2(-2.5, 1.9)), fy + 3.4, 0.01, "all across its middle")
	_ok(_ceil_y(mt, Vector2(-2.5, 3.8)) < fy + 3.4 - 0.001 or absf(_ceil_y(mt, Vector2(-2.5, 3.8)) - cy) < 0.5, "the sloped edge is under the tray")
	var tmax := -INF
	var tmin := INF
	for i in mt.triangles("walls").size():
		if int((mt.triangle_c0("walls")[i] as Color).a + 0.5) == HouseCut.ROLE_CEILING:
			for v: Vector3 in mt.triangles("walls")[i]:
				if absf(v.x + 2.5) < 2.4 and v.z > 0.1:
					tmax = maxf(tmax, v.y)
					tmin = minf(tmin, v.y)
	_ok(tmax <= fy + 3.4 + 0.01 and tmin >= cy - 1e-4, "the tray never goes over its height or under the flat ceiling")
	# exposed beams
	HousePlanEdit.set_room(plan, str(living["tag"]), {"ceiling": HouseVault.make("vaulted", 0.25, 3.2, true)})
	var mb: HouseMesh = HouseInteriorBuilder.build_all(doc, -1.0, pieces)["storeys"][0]
	_ok(mb.has_surface("trim") and mb.vertex_count("trim") > m.vertex_count("trim") + 24, "exposed beams add a ridge beam and ties")
	_ok(mb.winding_ok("trim"), "the beams are wound to their normals")
	# no pieces: the spec's own roof shape is the vault
	var spec := _spec(doc)
	spec.erase("roof_pieces")
	var derived := HouseVault.pieces_for(spec)
	_ok(not derived.is_empty() and not HouseVault.model_of(doc, derived).is_empty(), "no pieces: the ceiling follows the spec's roof frame")
	var k1 := HouseInteriorBuilder.key_of(spec)
	var spec2 := spec.duplicate(true)
	spec2["roof_pitch_deg"] = 40.0
	_ok(HouseInteriorBuilder.key_of(spec2) != k1, "a vaulted house's cache key follows the roof pitch")
	var ents := HouseInteriorBuilder.meshes_for(spec)
	var lit := false
	for l: Dictionary in ents["lights"]:
		if str(l["room"]) == "Living" and (l["pos"] as Vector3).y > cy:
			lit = true
	_ok(lit, "and the built node's light follows it")
	# collision is still the flat slab (a body never reaches the roof)
	_ok((all["collision"] as HouseMesh).triangle_count() > 0, "the collision still builds")


## The garage door's poses (pure): closed it fills the opening, open it is out of the way.
func _test_garage_doors() -> void:
	var o := HouseGarage.defaults(6.1)
	o["door_w"] = 16.0 * HouseGarage.FT
	o["door_h"] = 7.0 * HouseGarage.FT
	var parts := HouseGarage.door_parts(o)
	_ok(parts.size() == 4, "a sectional door is four panels")
	var lo := INF
	var hi := -INF
	for k in parts.size():
		var xf := HouseGarage.part_xf(o, k, 0.0)
		var h := (parts[k]["size"] as Vector3).y
		lo = minf(lo, xf.origin.y - h * 0.5)
		hi = maxf(hi, xf.origin.y + h * 0.5)
	_near(lo, 0.0, 0.02, "shut, the panels start at the floor")
	_near(hi, float(o["door_h"]), 0.02, "and end at the door's height")
	var up := true
	var back := true
	for k in parts.size():
		var xf2 := HouseGarage.part_xf(o, k, 1.0)
		up = up and xf2.origin.y > float(o["door_h"]) - 0.05
		back = back and xf2.origin.z > 0.0 + 0.2
	_ok(up and back, "open, the panels roll up and back under the ceiling, out of the doorway")
	var c := o.duplicate()
	c["door_style"] = "carriage"
	_ok(HouseGarage.door_parts(c).size() == 2, "a carriage door is two leaves")
	var swung := HouseGarage.part_xf(c, 0, 1.0)
	_ok(swung.origin.z < -0.3, "the leaves swing outward")
	var t := o.duplicate()
	t["door_style"] = "tilt"
	var tilted := HouseGarage.part_xf(t, 0, 1.0)
	_ok(tilted.origin.z < -float(o["door_h"]) * 0.4 and tilted.origin.y > float(o["door_h"]) - 0.2, "a tilt-up door swings up and out")
	var box := HouseGarage.opening_box(o)
	_near((box["size"] as Vector3).x, float(o["door_w"]), 0.001, "the opening box is the door's width")
	# a no-garage house has no door node; one with a garage does
	var spec := {"plan": _house("straight", 1)}
	var root := Node3D.new()
	GarageDoors.attach(root, spec)
	_ok(root.get_node_or_null("GarageDoors") == null, "a house with no garage gets no door node")
	HouseGarage.add_at(spec["plan"], Vector2(0.0, 5.0), 20.0 * HouseGarage.FT, 22.0 * HouseGarage.FT)
	GarageDoors.attach(root, spec)
	_ok(root.get_node_or_null("GarageDoors") != null, "a house with a garage gets its doors")
	root.free()


## Baseboards stop at doorways (the jambs carry CUSTOM1.w = 1, the shader skips skirting),
## and a garage door in the house's own wall is a door node, not a roof piece.
func _test_baseboard_and_inhouse_garage() -> void:
	var doc := _house("straight", 1)
	var m: HouseMesh = HouseInteriorBuilder.build_all(doc)["storeys"][0]
	var flagged := 0
	var plain := 0
	for c: Variant in (m._s["walls"]["c1"] as Array):
		if (c as Color).a > 0.5:
			flagged += 1
		else:
			plain += 1
	_ok(flagged > 0 and plain > flagged, "doorway jambs are flagged (no skirting) and the walls are not")
	_ok(HouseGarage.plan_doors(doc).is_empty(), "no garage-style door, no in-house garage door")
	var plan := HouseDoc.storey(doc, 0)
	var east := _wall_between(plan, Vector2(4.9, -3.9), Vector2(4.9, 0))
	var east2 := _wall_between(plan, Vector2(4.9, 0), Vector2(4.9, 3.9))
	var oid := HousePlan.add_opening(plan, east2, 1.95, 0.0, {"type": "door", "style": "garage"})
	_ok(oid != "" and absf(float((plan["openings"][oid] as Dictionary)["w"]) - HousePlan.GARAGE_DOOR_W) < 0.01, "a garage-style door is a 9 ft door")
	var pd := HouseGarage.plan_doors(doc)
	_ok(pd.size() == 1 and str(pd[0]["id"]) == "po_" + oid, "the house has one garage door of its own")
	var before := HouseSync.apply_plan(BuildingPresets.cottage(), _house("straight", 1))
	var after := HouseSync.apply_plan(BuildingPresets.cottage(), doc)
	_ok((before.get("roof_pieces", []) as Array).size() == (after.get("roof_pieces", []) as Array).size(), "an in-house garage door adds no roof piece")
	var root := Node3D.new()
	GarageDoors.attach(root, {"plan": doc})
	_ok(root.get_node_or_null("GarageDoors") != null, "the in-house garage door gets a door node")
	root.free()
	_ok(east != "", "wall lookup")
	var lifted := {"base_y_offset_m": 0.5}
	_near(HouseInteriorBuilder.house_lift_m(lifted), 0.5, 0.001, "the Raise lifts the interior with the shell")
	_near(HouseInteriorBuilder.house_lift_m({}), 0.0, 0.001, "no Raise, no lift")


# --- fireplaces and spaces ------------------------------------------------------------------

func _wall_area(doc: Dictionary) -> Array:
	var st: Dictionary = HouseInteriorBuilder.build_all(doc)["stats"]
	return [float(st["wall_area"]), float(st["wall_expected"])]


func _test_fireplace() -> void:
	var doc := _house("u", 1)
	var plan := HouseDoc.storey(doc, 0)
	var north := _wall_between(plan, Vector2(0, -3.9), Vector2(0, 0))
	var before := _wall_area(doc)
	var fid := HousePlan.add_opening(plan, north, 1.9, 0.9, {"type": "fireplace", "sides": "l"})
	_ok(fid != "", "a fireplace goes on a wall like a door")
	var o: Dictionary = plan["openings"][fid]
	_ok(str(o["sides"]) == "l" and bool(o["lit"]) and float(o["h"]) < 1.0, "it gets its own keys (open on one side, lit, a low opening)")
	var after := _wall_area(doc)
	_near(after[0], after[1], 1e-6, "with a fireplace the wall faces still add up")
	_near(before[0] - after[0], float(o["w"]) * float(o["h"]), 1e-4, "it cuts only the one face it opens on")
	var gaps := HouseInteriorBuilder.door_gaps(doc, 0, plan)
	var is_gap := false
	for g: Dictionary in gaps:
		is_gap = is_gap or str(g["opening"]) == fid
	_ok(not is_gap, "a fireplace is no doorway")
	var f := HouseFireplace.frame(plan, fid)
	var nl: Vector2 = f["nl"]
	var c: Vector2 = (f["a"] as Vector2) + (f["d"] as Vector2) * float(f["at"])
	var tris := HouseInteriorBuilder.collision_mesh(doc).triangles("col")
	var p0 := c + nl * 2.0
	var p1 := c - nl * 2.0
	_ok(_seg(tris, Vector3(p0.x, 0.4, p0.y), Vector3(p1.x, 0.4, p1.y)) >= 0.0, "nobody walks through the firebox")
	_ok(float(f["bl"]) > 0.3 and float(f["br"]) == 0.0, "a 12 cm wall gets a chimney breast on its open side (%.2f)" % float(f["bl"]))
	var q := c + nl * (float(f["h"]) + float(f["bl"]) * 0.5)
	var qd: Vector2 = f["d"]
	var qa := q - qd * 1.0
	var qb := q + qd * 1.0
	_ok(_seg(tris, Vector3(qa.x, 1.6, qa.y), Vector3(qb.x, 1.6, qb.y)) >= 0.0, "the breast is solid to walk into")
	var all := HouseInteriorBuilder.build_all(doc)
	var wound := true
	for sf in HouseInteriorBuilder.SURFACES:
		wound = wound and ((all["storeys"] as Array)[0] as HouseMesh).winding_ok(sf)
	_ok(wound, "a fireplace's triangles are wound to their normals")
	var fires := HouseFireplace.fires(doc)
	_ok(fires.size() == 1 and bool(fires[0]["lit"]) and float(fires[0]["depth"]) > 0.3, "it burns in a firebox deep enough for a fire (%s)" % str(fires))
	var mk := HouseFireplace.plan_marks(plan, fid)
	_ok((mk["breasts"] as Array).size() == 1 and (mk["hearths"] as Array).size() == 1, "the plan draws one breast and one hearth")
	_ok(Geometry2D.is_point_in_polygon(mk["fire"], mk["box"]), "the fire is in the firebox")
	# a thick wall, open both ways: a see-through fireplace with no back
	plan["walls"][north]["t"] = 0.5
	HousePlanEdit.set_opening(plan, fid, {"sides": "both"})
	var f2 := HouseFireplace.frame(plan, fid)
	_ok(float(f2["bl"]) < 0.05 and float(f2["br"]) < 0.05, "a 50 cm wall needs (almost) no breast (%.2f, %.2f)" % [float(f2["bl"]), float(f2["br"])])
	_ok(is_nan(HouseFireplace.back_e(f2, plan["openings"][fid])), "open both ways it has no back")
	var both := _wall_area(doc)
	_near(both[0], both[1], 1e-6, "open both ways the faces still add up")
	_ok((HouseFireplace.plan_marks(plan, fid)["hearths"] as Array).size() == 2, "and a hearth on each side")
	var t2 := HouseInteriorBuilder.collision_mesh(doc).triangles("col")
	var c2: Vector2 = (f2["a"] as Vector2) + (f2["d"] as Vector2) * float(f2["at"])
	var r0 := c2 + nl * 2.0
	var r1 := c2 - nl * 2.0
	_ok(_seg(t2, Vector3(r0.x, 0.4, r0.y), Vector3(r1.x, 0.4, r1.y)) >= 0.0, "still no way through it")
	# an outside wall's fireplace is no facade element, and the storey above does not get one
	var west := _wall_between(plan, Vector2(-4.9, -3.9), Vector2(-4.9, 3.9))
	if west == "":
		west = _wall_between(plan, Vector2(-4.9, 3.9), Vector2(-4.9, -3.9))
	var ow := HousePlan.add_opening(plan, west, 2.0, 0.9, {"type": "fireplace"})
	_ok(ow != "", "a fireplace goes on an outside wall")
	var spec := _spec(doc)
	var as_el := false
	for e: Variant in spec.get("elements", []):
		if e is Dictionary and (str((e as Dictionary).get("id", "")).ends_with("_" + ow) or str((e as Dictionary).get("id", "")).ends_with("_" + fid)):
			as_el = true
	_ok(not as_el, "a fireplace is no door in the facade")
	var up := HouseDoc.copy_up(doc, 0)
	var any_fp := false
	for oid: String in HouseDoc.storey(doc, up)["openings"]:
		any_fp = any_fp or HouseFireplace.is_fireplace(HouseDoc.storey(doc, up)["openings"][oid])
	_ok(not any_fp, "copying a storey up leaves its fireplaces behind")
	HousePlanEdit.set_opening(plan, fid, {"lit": false})
	var lit_n := 0
	for fr: Dictionary in HouseFireplace.fires(doc):
		if bool(fr["lit"]):
			lit_n += 1
	_ok(HouseFireplace.fires(doc).size() == 2 and lit_n == 1, "a fire can be put out")
	var norm := HousePlan.normalize(plan.duplicate(true))
	_ok(HouseFireplace.is_fireplace(norm["openings"][fid]) and str(norm["openings"][fid]["sides"]) == "both", "a fireplace survives a save and load")


func _test_spaces() -> void:
	var doc := _house("u", 1)
	var plan := HouseDoc.storey(doc, 0)
	# the west half is one room ("Living" at -2.5, 2 and "Kitchen" at -2.5, -2 are tags in it)
	var walls_before := (plan["walls"] as Dictionary).size()
	var zid := HousePlanEdit.add_zone_rect(plan, Vector2(-4.5, -3.5), Vector2(-1.0, -0.5), "Kitchen corner", "kitchen")
	_ok(zid != "", "a space is drawn inside a room, with no walls")
	_ok((plan["walls"] as Dictionary).size() == walls_before, "it adds no walls")
	var rs := HouseRooms.rooms(doc)
	var z: Dictionary = {}
	for r: Dictionary in rs:
		if bool(r.get("zone", false)):
			z = r
	_ok(not z.is_empty() and str(z["type"]) == "kitchen" and str(z["name"]) == "Kitchen corner", "the rooms list takes the space with its use")
	_near(float(z.get("area", 0.0)), 3.5 * 3.0, 1e-4, "its area is its outline's")
	var at := HouseRooms.room_at(doc, 0, Vector2(-3.0, -2.0))
	_ok(bool(at.get("zone", false)), "a point in the space is in the space, not just the room")
	var outside := HouseRooms.room_at(doc, 0, Vector2(-3.0, 2.5))
	_ok(not outside.is_empty() and not bool(outside.get("zone", false)), "beside it is the room")
	var pk := HousePlanEdit.pick_doc(doc, 0, Vector2(-3.0, -2.0))
	_ok(str(pk.get("kind", "")) == "zone", "a click in it picks the space")
	var pc := HousePlanEdit.pick_doc(doc, 0, Vector2(-1.0, -0.5))
	_ok(str(pc.get("kind", "")) == "zone_corner", "a click on its corner picks the corner")
	HousePlanEdit.move_zone_corner(plan, zid, int(pc["corner"]), Vector2(-0.5, -0.5))
	_near(HouseGeo.area(HousePlan.zone_poly(HousePlan.zone(plan, zid))), (3.5 + 4.0) * 0.5 * 3.0, 1e-3, "dragging a corner reshapes it (one corner moves)")
	HousePlan.set_zone(plan, zid, {"floor": "tile"})
	var st: Dictionary = HouseInteriorBuilder.build_all(doc)["stats"]
	_near(float(st["wall_area"]), float(st["wall_expected"]), 1e-6, "a space changes no wall")
	var norm := HousePlan.normalize(plan.duplicate(true))
	_ok(str(HousePlan.zone(norm, zid).get("floor", "")) == "tile", "a space survives a save and load")
	HousePlanEdit.delete(plan, pk)
	_ok(HousePlan.zone(plan, zid).is_empty(), "Delete removes it")
