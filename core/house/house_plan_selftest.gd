extends SceneTree

## Offline checks for the house plan wall graph (F-043 spike): snapping,
## splitting at T and X joins, openings that follow their wall, nodes
## dragged across walls, islands, storey data, room detection on three test plans, wall
## bands and room floors tiling the house exactly, room tags surviving edits.
## Run:
##   Godot --headless --path . --script core/house/house_plan_selftest.gd

const HP := preload("res://core/house/house_plan.gd")
const EXPECTED_CHECKS := 128

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_snap_and_duplicates()
	_test_four_rooms()
	_test_l_house()
	_test_t_hallway()
	_test_json_round_trip()
	_test_from_footprint_outer()
	_test_wall_lengths_and_rooms()
	_test_openings()
	_test_settle()
	_test_islands()
	_test_storey_data()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_plan_selftest: %d passed, %d failed" % [_pass, _fail])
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


## The spike's plans put the centre lines on the outline.
func _fp(poly: PackedVector2Array) -> Dictionary:
	return HP.from_footprint(poly, HP.EXT_T, "centre")


func _area(poly: PackedVector2Array) -> float:
	var s := 0.0
	for i in poly.size():
		s += poly[i].cross(poly[(i + 1) % poly.size()])
	return s * 0.5


func _joins(plan: Dictionary) -> Dictionary:
	var out := {}
	for nid: String in plan["nodes"]:
		var k := HP.join_kind(plan, nid)
		out[k] = int(out.get(k, 0)) + 1
	return out


## Every wall band plus every room floor covers the outside face exactly:
## no gaps at the joins, no overlap.
func _tiles(plan: Dictionary, what: String) -> void:
	var walls := 0.0
	for wid: String in plan["walls"]:
		walls += _area(HP.outline(plan, wid))
	for nid: String in plan["nodes"]:
		walls += _area(HP.joint(plan, nid))
	var floors := 0.0
	for r: Dictionary in HP.rooms(plan):
		floors += float(r["net_area"])
	_near(walls + floors, _area(HP.outer_poly(plan)), 1e-3, "%s: wall bands + posts + floors = the house" % what)
	# And no two bands overlap.
	var ids: Array = (plan["walls"] as Dictionary).keys()
	var overlap := 0.0
	for i in ids.size():
		for j in range(i + 1, ids.size()):
			for piece in Geometry2D.intersect_polygons(HP.outline(plan, ids[i]), HP.outline(plan, ids[j])):
				overlap += absf(_area(piece))
	_near(overlap, 0.0, 1e-3, "%s: no two wall bands overlap" % what)


func _node_near(plan: Dictionary, p: Vector2) -> String:
	for nid: String in plan["nodes"]:
		if HP.pos(plan, nid).distance_to(p) < 1e-3:
			return nid
	return ""


func _wall_between(plan: Dictionary, p: Vector2, q: Vector2) -> String:
	var a := _node_near(plan, p)
	var b := _node_near(plan, q)
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		if (str(w["a"]) == a and str(w["b"]) == b) or (str(w["a"]) == b and str(w["b"]) == a):
			return wid
	return ""


func _test_snap_and_duplicates() -> void:
	var plan := HP.empty()
	HP.add_wall(plan, Vector2(0, 0), Vector2(4, 0))
	HP.add_wall(plan, Vector2(4.03, 0.02), Vector2(4, 3))
	_ok((plan["nodes"] as Dictionary).size() == 3, "an end 3 cm off a node lands on it")
	_ok(HP.join_kind(plan, _node_near(plan, Vector2(4, 0))) == "L", "and makes an L")
	var made := HP.add_wall(plan, Vector2(0, 0), Vector2(4, 0))
	_ok(made.is_empty() and (plan["walls"] as Dictionary).size() == 2, "drawing over a wall adds nothing")
	HP.add_wall(plan, Vector2(2, 0.04), Vector2(2, -2))
	_ok(_node_near(plan, Vector2(2, 0)) != "", "an end 4 cm off a wall lands on it and splits it")
	_ok(HP.join_kind(plan, _node_near(plan, Vector2(2, 0))) == "T", "and makes a T")
	_ok(HP.rooms(plan).is_empty(), "open walls make no room")


## A 10 x 8 house split in four by two crossing partitions.
func _test_four_rooms() -> void:
	var plan := _fp(PackedVector2Array([
		Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	HP.add_wall(plan, Vector2(5, 0), Vector2(5, 8))
	HP.add_wall(plan, Vector2(0, 4), Vector2(10, 4))
	_ok((plan["nodes"] as Dictionary).size() == 9, "9 nodes (%d)" % (plan["nodes"] as Dictionary).size())
	_ok((plan["walls"] as Dictionary).size() == 12, "12 walls (%d)" % (plan["walls"] as Dictionary).size())
	var j := _joins(plan)
	_ok(int(j.get("L", 0)) == 4 and int(j.get("T", 0)) == 4 and int(j.get("X", 0)) == 1,
		"4 L, 4 T, 1 X (%s)" % str(j))
	var rs := HP.rooms(plan)
	_ok(rs.size() == 4, "four rooms (%d)" % rs.size())
	var total := 0.0
	for r: Dictionary in rs:
		_near(float(r["area"]), 20.0, 1e-4, "each room is 5 x 4 on the centre lines")
		_near(float(r["net_area"]), 4.84 * 3.84, 1e-4, "and 4.84 x 3.84 inside the wall faces")
		total += float(r["area"])
	_near(_area(HP.outer_poly(plan)), 10.2 * 8.2, 1e-4, "the outside face is 10.2 x 8.2")
	_near(_area(HP.joint(plan, _node_near(plan, Vector2(5, 4)))), 0.0144, 1e-6, "the X leaves a 12 cm post")
	_near(_area(HP.joint(plan, _node_near(plan, Vector2(5, 0)))), 0.012, 1e-6, "a T on the outer wall leaves a triangle")
	_tiles(plan, "four rooms")
	# Drag the centre: the rooms change shape, the house does not.
	HP.move_node(plan, _node_near(plan, Vector2(5, 4)), Vector2(6.0, 4.5))
	var after := 0.0
	var sizes: Array = []
	for r: Dictionary in HP.rooms(plan):
		after += float(r["area"])
		sizes.append(snappedf(float(r["area"]), 0.01))
	_near(after, total, 1e-4, "moving the centre keeps 80 m² in all")
	_ok(sizes.max() > 20.5 and sizes.min() < 19.5, "but the rooms are no longer equal (%s)" % str(sizes))
	_tiles(plan, "four rooms, centre moved")


## An L-shaped house: one room, a reflex corner.
func _test_l_house() -> void:
	var plan := _fp(PackedVector2Array([
		Vector2(0, 0), Vector2(10, 0), Vector2(10, 4), Vector2(4, 4), Vector2(4, 9), Vector2(0, 9)]))
	var rs := HP.rooms(plan)
	_ok(rs.size() == 1, "one room (%d)" % rs.size())
	_near(float(rs[0]["area"]), 60.0, 1e-4, "60 m² on the centre lines")
	_near(float(rs[0]["net_area"]), 56.24, 1e-4, "56.24 m² inside the wall faces")
	_ok(int(_joins(plan).get("L", 0)) == 6, "six L corners")
	_tiles(plan, "L house")
	# Drawn the other way round (clockwise), the same house.
	var cw := PackedVector2Array([Vector2(0, 9), Vector2(4, 9), Vector2(4, 4), Vector2(10, 4),
		Vector2(10, 0), Vector2(0, 0)])
	var rs2 := HP.rooms(_fp(cw))
	_ok(rs2.size() == 1 and absf(float(rs2[0]["area"]) - 60.0) < 1e-4, "a clockwise outline gives the same room")


## A 12 x 6 house: a hallway along the front, two rooms behind it split by a
## wall that T's into the hallway wall and the back wall, and a stub wall
## that stops short inside one room.
func _test_t_hallway() -> void:
	var plan := _fp(PackedVector2Array([
		Vector2(0, 0), Vector2(12, 0), Vector2(12, 6), Vector2(0, 6)]))
	HP.add_wall(plan, Vector2(0, 2), Vector2(12, 2))
	HP.add_wall(plan, Vector2(6, 2), Vector2(6, 6))
	_ok(HP.rooms(plan).size() == 3, "hallway + two rooms")
	HP.add_wall(plan, Vector2(3, 6), Vector2(3, 4.5))
	var rs := HP.rooms(plan)
	_ok(rs.size() == 3, "a stub wall makes no new room (%d)" % rs.size())
	var j := _joins(plan)
	_ok(int(j.get("T", 0)) == 5 and int(j.get("end", 0)) == 1 and int(j.get("L", 0)) == 4,
		"5 T, 1 free end, 4 L (%s)" % str(j))
	var hall: Dictionary = rs[0]
	_near(float(hall["area"]), 24.0, 1e-4, "the hallway is 12 x 2")
	_near(float(hall["net_area"]), 11.8 * 1.84, 1e-4, "11.8 x 1.84 inside")
	var left: Dictionary = rs[1]
	_ok((left["spurs"] as Array).size() == 1, "the left room holds the stub")
	_near(float(left["net_area"]), 5.84 * 3.84 - 1.4 * 0.12, 1e-4, "its floor less the stub's band")
	_near(float(rs[2]["net_area"]), 5.84 * 3.84, 1e-4, "the right room has the whole floor")
	_tiles(plan, "T hallway")
	# Name two rooms, then take the wall between them down.
	HP.tag_room(plan, Vector2(3, 3), "Bedroom", "sleep")
	HP.tag_room(plan, Vector2(9, 4), "Office")
	rs = HP.rooms(plan)
	_ok(str(rs[1]["name"]) == "Bedroom" and str(rs[1]["type"]) == "sleep", "the left room is the bedroom")
	_ok(str(rs[2]["name"]) == "Office", "the right room is the office")
	_ok(str(rs[0]["name"]) == "", "the hallway has no name yet")
	var walls_before := (plan["walls"] as Dictionary).size()
	HP.remove_wall(plan, _wall_between(plan, Vector2(6, 2), Vector2(6, 6)))
	rs = HP.rooms(plan)
	_ok(rs.size() == 2, "taking the wall down joins the two rooms (%d)" % rs.size())
	_near(float(rs[1]["area"]), 48.0, 1e-4, "into one 12 x 4 room")
	_ok(str(rs[1]["name"]) == "Bedroom", "which keeps the first name")
	var loose := HP.loose_tags(plan)
	_ok(loose.size() == 1 and str(loose[0]["name"]) == "Office", "the second name is left loose")
	_ok((plan["walls"] as Dictionary).size() == walls_before - 3,
		"the two Ts it left heal into straight walls (%d)" % (plan["walls"] as Dictionary).size())
	_ok(_node_near(plan, Vector2(6, 2)) == "" and _node_near(plan, Vector2(6, 6)) == "",
		"and their nodes are gone")
	_tiles(plan, "T hallway, wall removed")


func _test_json_round_trip() -> void:
	var plan := _fp(PackedVector2Array([
		Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	HP.add_wall(plan, Vector2(5, 0), Vector2(5, 8))
	HP.tag_room(plan, Vector2(2, 4), "Kitchen", "kitchen")
	var back: Variant = JSON.parse_string(JSON.stringify(plan))
	_ok(back is Dictionary, "the plan survives JSON")
	var a := HP.rooms(plan)
	var b := HP.rooms(back)
	_ok(a.size() == b.size() and a.size() == 2, "with the same rooms")
	_ok(str(b[0]["name"]) == "Kitchen", "and the same names")
	# A wall drawn after the round trip still gets a fresh id.
	HP.add_wall(back, Vector2(0, 4), Vector2(5, 4))
	_ok(HP.rooms(back).size() == 3, "and keeps editing")


## Every vertex of `a` has a vertex of `b` within 1 mm, and the other way.
func _same_loop(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	if a.size() != b.size():
		return false
	for p in a:
		var hit := false
		for q in b:
			if p.distance_to(q) < 1e-3:
				hit = true
		if not hit:
			return false
	return true


func _test_from_footprint_outer() -> void:
	var rect := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)])
	var plan := HP.from_footprint(rect)
	_ok(_same_loop(HP.outer_poly(plan), rect), "a rectangle's outside face is the footprint")
	_near(float(plan["walls"][(plan["walls"] as Dictionary).keys()[0]]["t"]), 0.2, 1e-9, "walls are 20 cm")
	var rs := HP.rooms(plan)
	_near(float(rs[0]["net_area"]), 9.6 * 7.6, 1e-4, "and the floor is the footprint less a wall each side")
	var l := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 4), Vector2(4, 4),
		Vector2(4, 9), Vector2(0, 9)])
	_ok(_same_loop(HP.outer_poly(HP.from_footprint(l)), l), "an L house's outside face is the footprint")
	var osm := PackedVector2Array([Vector2(0, 0), Vector2(8, 0), Vector2(9, 3), Vector2(7, 6),
		Vector2(3, 7), Vector2(1, 5), Vector2(-1, 2)])
	var p7 := HP.from_footprint(osm)
	_ok(_same_loop(HP.outer_poly(p7), osm), "and a 7-corner OSM-like polygon's")
	_near(_area(HP.outer_poly(p7)), _area(osm), 1e-3, "with the same area")
	var cw := osm.duplicate()
	cw.reverse()
	_ok(_same_loop(HP.outer_poly(HP.from_footprint(cw)), osm), "whichever way it is wound")
	_ok(bool(p7["walls"][(p7["walls"] as Dictionary).keys()[0]].get("ext", false)),
		"its walls are marked outside walls")


func _test_wall_lengths_and_rooms() -> void:
	var plan := _fp(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	var top := _wall_between(plan, Vector2(0, 0), Vector2(10, 0))
	_near(HP.wall_len(plan, top), 10.0, 1e-6, "a wall's length is on the centre line")
	_near(HP.face_len(plan, top, "l"), 9.8, 1e-6, "its inside face is 9.8")
	_near(HP.face_len(plan, top, "r"), 10.2, 1e-6, "its outside face 10.2")
	HP.add_wall(plan, Vector2(5, 0), Vector2(5, 8))
	var half := _wall_between(plan, Vector2(0, 0), Vector2(5, 0))
	_near(HP.face_len(plan, half, "l"), 4.9 - 0.06, 1e-6, "a T takes half the partition off one face (4.84)")
	_near(float(HP.room_at(plan, Vector2(2, 4))["area"]), 40.0, 1e-4, "room_at finds the room")
	_ok(HP.room_at(plan, Vector2(20, 4)).is_empty(), "and nothing outside the house")
	_ok((HP.outer_walls(plan) as Array).size() == 6, "the outside is six walls (%d)" % (HP.outer_walls(plan) as Array).size())


func _test_openings() -> void:
	var plan := _fp(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	var top := _wall_between(plan, Vector2(0, 0), Vector2(10, 0))
	var d1 := HP.add_opening(plan, top, 0.0, 0.9)
	_near(float(plan["openings"][d1]["at"]), 0.1 + 0.1 + 0.45, 1e-6, "a door keeps its jamb from the corner face")
	_ok(HP.add_opening(plan, top, 1.0, 0.9) == "", "a second one over it is refused")
	var w1 := HP.add_opening(plan, top, 7.0, 1.2, {"type": "window"})
	_near(float(plan["openings"][w1]["sill"]), 0.9, 1e-9, "a window gets a 0.9 sill")
	_near(HP.opening_pos(plan, w1).distance_to(Vector2(7, 0)), 0.0, 1e-6, "and sits at 7 m")
	_ok(HP.move_opening(plan, w1, 8.0), "it slides")
	_ok(not HP.move_opening(plan, w1, 0.7), "but not onto the door")
	_near(float(plan["openings"][w1]["at"]), 8.0, 1e-9, "(it stayed)")
	HP.move_opening(plan, w1, 7.0)
	# A T on the wall splits it; the window stays where it is.
	HP.add_wall(plan, Vector2(5, 0), Vector2(5, 8))
	_near(HP.opening_pos(plan, w1).distance_to(Vector2(7, 0)), 0.0, 1e-3, "a split leaves the window at 7 m")
	_ok(HP.openings_on(plan, str(plan["openings"][w1]["wall"])).size() == 1, "alone on its new wall")
	_ok(str(plan["openings"][w1]["wall"]) != top, "which is the second piece")
	_near(float(plan["openings"][w1]["at"]), 2.0, 1e-6, "2 m from its node")
	# Taking the partition down heals the wall: the window is at 7 m again.
	HP.remove_wall(plan, _wall_between(plan, Vector2(5, 0), Vector2(5, 8)))
	_near(HP.opening_pos(plan, w1).distance_to(Vector2(7, 0)), 0.0, 1e-3, "a heal leaves it at 7 m")
	_near(HP.opening_pos(plan, d1).distance_to(Vector2(0.65, 0)), 0.0, 1e-3, "and the door too")
	_ok(str(plan["openings"][w1]["wall"]) == str(plan["openings"][d1]["wall"]), "both on one wall again")
	# An opening that straddles a split stays on the longer piece, clamped.
	var p2 := _fp(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	var tw := _wall_between(p2, Vector2(0, 0), Vector2(10, 0))
	var o2 := HP.add_opening(p2, tw, 4.0, 1.0)
	HP.move_opening(p2, o2, 4.0)
	HP.add_wall(p2, Vector2(4.2, 0), Vector2(4.2, 8))
	_ok(str(p2["openings"][o2]["wall"]) != tw, "a straddling opening goes to the longer piece (5.8 m)")
	_near(float(p2["openings"][o2]["at"]), 0.5, 1e-6, "clamped against the cut (half its width)")
	# A wall healed the other way round re-bases an opening from its far end.
	var p3 := HP.empty()
	HP.add_wall(p3, Vector2(0, 0), Vector2(4, 0))
	HP.add_wall(p3, Vector2(8, 0), Vector2(4, 0))
	var second := _wall_between(p3, Vector2(8, 0), Vector2(4, 0))
	var o3 := HP.add_opening(p3, second, 1.0, 0.8)
	var stub := HP.add_wall(p3, Vector2(4, 0), Vector2(4, 3))
	HP.remove_wall(p3, str(stub[0]))
	_ok((p3["walls"] as Dictionary).size() == 1, "the T heals into one wall")
	_near(HP.opening_pos(p3, o3).distance_to(Vector2(7, 0)), 0.0, 1e-3,
		"an opening on a wall that ran the other way stays at 7 m")
	# Removing a wall reports what it dropped, and its fixtures go.
	var p4 := _fp(PackedVector2Array([Vector2(0, 0), Vector2(6, 0), Vector2(6, 4), Vector2(0, 4)]))
	var bw := _wall_between(p4, Vector2(0, 0), Vector2(6, 0))
	var o4 := HP.add_opening(p4, bw, 3.0, 0.9)
	(p4["fixtures"] as Array).append({"id": "f1", "wall": bw})
	(p4["fixtures"] as Array).append({"id": "f2", "wall": _wall_between(p4, Vector2(6, 0), Vector2(6, 4))})
	var dropped := HP.remove_wall(p4, bw)
	_ok(dropped == [o4], "remove_wall returns the opening it dropped")
	_ok((p4["fixtures"] as Array).size() == 1 and str(p4["fixtures"][0]["id"]) == "f2", "and drops its fixture only")


func _test_settle() -> void:
	var plan := _fp(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	HP.add_wall(plan, Vector2(5, 0), Vector2(5, 8))
	HP.add_wall(plan, Vector2(0, 6), Vector2(3, 6))
	_ok(HP.rooms(plan).size() == 2, "a stub makes no room (2)")
	HP.move_node(plan, _node_near(plan, Vector2(3, 6)), Vector2(7, 6))
	_ok(HP.rooms(plan).size() == 3, "dragged across the partition the rooms go 2 to 3 (%d)" % HP.rooms(plan).size())
	var x := _node_near(plan, Vector2(5, 6))
	_ok(x != "" and HP.join_kind(plan, x) == "X", "both walls split into an X at (5, 6)")
	_ok(HP.unsplit_pairs(plan).is_empty(), "nothing crosses unjoined")
	_tiles(plan, "stub dragged across")
	# Dropped onto a node: they merge, and the line they make is one wall.
	var p2 := _fp(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	HP.add_wall(p2, Vector2(0, 6), Vector2(3, 6))
	HP.add_wall(p2, Vector2(10, 6), Vector2(7, 6))
	_ok((p2["nodes"] as Dictionary).size() == 8 and (p2["walls"] as Dictionary).size() == 8, "two stubs: 8 nodes, 8 walls")
	HP.move_node(p2, _node_near(p2, Vector2(3, 6)), Vector2(7.02, 6.01))
	_ok((p2["nodes"] as Dictionary).size() == 6 and (p2["walls"] as Dictionary).size() == 7,
		"dropped on a node they merge and heal (%d nodes, %d walls)" % [
			(p2["nodes"] as Dictionary).size(), (p2["walls"] as Dictionary).size()])
	_ok(HP.rooms(p2).size() == 2, "into two rooms")
	# Dropped onto a wall: it lands on it and splits it.
	var p3 := _fp(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	HP.add_wall(p3, Vector2(0, 6), Vector2(3, 6))
	HP.move_node(p3, _node_near(p3, Vector2(3, 6)), Vector2(10.03, 6.02))
	_ok(HP.rooms(p3).size() == 2, "a stub dropped on the far wall closes two rooms")
	_ok(_node_near(p3, Vector2(10, 6.02)) != "" and HP.join_kind(p3, _node_near(p3, Vector2(10, 6.02))) == "T",
		"with a T where it landed (10, 6.02)")
	_tiles(p3, "stub dropped on a wall")
	# An opening on a wall that gets cut by a crossing wall stays put.
	var p4 := _fp(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	HP.add_wall(p4, Vector2(0, 6), Vector2(3, 6))
	var cut := _wall_between(p4, Vector2(0, 0), Vector2(0, 6))
	var oo := HP.add_opening(p4, cut, 3.0, 0.9)
	HP.move_node(p4, _node_near(p4, Vector2(3, 6)), Vector2(5, 3))
	_near(HP.opening_pos(p4, oo).distance_to(Vector2(0, 3)), 0.0, 1e-3, "an opening survives its neighbour moving")


func _test_islands() -> void:
	var plan := _fp(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	HP.add_wall(plan, Vector2(3, 3), Vector2(5, 3))
	HP.add_wall(plan, Vector2(5, 3), Vector2(5, 5))
	HP.add_wall(plan, Vector2(5, 5), Vector2(3, 5))
	HP.add_wall(plan, Vector2(3, 5), Vector2(3, 3))
	var rs := HP.rooms(plan)
	_ok(rs.size() == 2, "a closet standing alone is a second room (%d)" % rs.size())
	var big: Dictionary = rs[0] if float(rs[0]["area"]) > 40.0 else rs[1]
	_ok((big["holes"] as Array).size() == 1, "and a hole in the big one")
	_near(float(big["net_area"]), 9.8 * 7.8 - 2.12 * 2.12, 1e-4, "its floor loses the closet's outside face")
	_near(_area(HP.outer_poly(plan)), 10.2 * 8.2, 1e-4, "the house's outside face ignores the closet")
	_tiles(plan, "closet island")
	_ok(HP.room_at(plan, Vector2(4, 4))["area"] < 5.0, "a point inside the closet is in the closet")
	_ok(HP.room_at(plan, Vector2(2.95, 4)).is_empty(), "one in its wall is in no room")
	_ok(HP.room_at(plan, Vector2(7, 4))["area"] > 40.0, "and one outside it is in the big room")


func _test_storey_data() -> void:
	var old := {"v": 1, "seq": 3, "nodes": {"n1": [0, 0], "n2": [4, 0], "n3": [4, 4]},
		"walls": {"w1": {"a": "n1", "b": "n2", "t": 0.2, "h": 2.7}, "w2": {"a": "n2", "b": "n3"},
			"w3": {"a": "n3", "b": "n9"}},
		"tags": [{"name": "Hall", "type": "", "at": [1, 1]}, {"name": "x"}]}
	HP.normalize(old)
	_ok(int(old["v"]) == 2 and old["openings"] is Dictionary and old["fixtures"] is Array
		and old["voids"] is Array, "a spike storey gets every key")
	_ok((old["walls"] as Dictionary).size() == 2, "a wall on a missing node goes")
	_ok((old["tags"] as Array).size() == 1 and str(old["tags"][0]["id"]) == "t4", "a tag gets an id, one with no place goes")
	_near(float(old["walls"]["w2"]["t"]), HP.INT_T, 1e-9, "a wall with no thickness gets 12 cm")
	var plan := _fp(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]))
	HP.add_wall(plan, Vector2(5, 0), Vector2(5, 8))
	var top := _wall_between(plan, Vector2(5, 0), Vector2(10, 0))
	var oid := HP.add_opening(plan, top, 2.5, 1.0, {"type": "window"})
	var tid := HP.tag_room(plan, Vector2(7, 4), "Den", "quiet", {"floor": "wood", "open": true})
	HP.add_void(plan, PackedVector2Array([Vector2(1, 1), Vector2(2, 1), Vector2(2, 2), Vector2(1, 2)]))
	var back: Variant = JSON.parse_string(JSON.stringify(plan))
	_ok(back is Dictionary, "a storey with an opening, a tag and a void survives JSON")
	HP.normalize(back)
	_near(HP.opening_pos(back, oid).distance_to(HP.opening_pos(plan, oid)), 0.0, 1e-9, "the opening is where it was")
	var rs: Array = HP.rooms(back)
	var den: Dictionary = {}
	for r: Dictionary in rs:
		if str(r["name"]) == "Den":
			den = r
	_ok(not den.is_empty() and str(den["tag"]) == tid and str(den.get("floor", "")) == "wood", "the tag keeps its id and look")
	var vp := HP.void_polys(back)
	_ok(vp.size() == 2, "a drawn void and an open-to-below room are both voids (%d)" % vp.size())
	_near(_area(vp[1]), 4.84 * 7.8, 1e-3, "the room's void is its floor")
	_ok(HP.remove_void(back, str(back["voids"][0]["id"])) and HP.void_polys(back).size() == 1, "a void can go")
	HP.add_wall(back, Vector2(0, 4), Vector2(5, 4))
	_ok(HP.rooms(back).size() == 3, "and the plan keeps editing")
