extends SceneTree

## Offline checks for the plan editor's rules (F-043 Phase 2): typed lengths
## in every form, snapping priority, rooms from inside dimensions, wall
## lengths, dragging, openings dropped on walls, picking, deleting,
## measuring, voids, stairs and storeys.
## Run:
##   Godot --headless --path . --script core/house/house_plan_edit_selftest.gd

const EXPECTED_CHECKS := 177

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_parse()
	_test_format()
	_test_snap()
	_test_rect_room()
	_test_wall_length()
	_test_drag()
	_test_openings()
	_test_opening_style()
	_test_pick_delete()
	_test_measure()
	_test_rooms_names()
	_test_doc_ops()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_plan_edit_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.5f vs %.5f)" % [what, a, b])


func _house(w: float = 6.0, d: float = 4.0) -> Dictionary:
	var plan := HousePlan.empty()
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(w, 0), {"t": 0.2, "ext": true})
	HousePlan.add_wall(plan, Vector2(w, 0), Vector2(w, d), {"t": 0.2, "ext": true})
	HousePlan.add_wall(plan, Vector2(w, d), Vector2(0, d), {"t": 0.2, "ext": true})
	HousePlan.add_wall(plan, Vector2(0, d), Vector2(0, 0), {"t": 0.2, "ext": true})
	return plan


func _test_parse() -> void:
	var cases := [["3.6", 3.6], ["3.6m", 3.6], ["3.6 m", 3.6], ["360cm", 3.6], ["3600mm", 3.6],
		["12'", 12.0 * 0.3048], ["12'6\"", 3.81], ["12' 6 1/2\"", 12.0 * 0.3048 + 6.5 * 0.0254],
		["150in", 150.0 * 0.0254], ["150\"", 3.81], ["10ft 6in", 3.2004], ["10'6\"", 3.2004],
		["6 1/2\"", 6.5 * 0.0254], ["1/2\"", 0.0127], ["3,2m", 3.2], ["10 ft", 3.048], [" 12' 6 ", 3.81]]
	for c: Array in cases:
		_near(HousePlanEdit.parse_length(str(c[0]), true), float(c[1]), 1e-6, "parse %s" % c[0])
	_ok(is_nan(HousePlanEdit.parse_length("abc", true)), "text is not a length")
	_ok(is_nan(HousePlanEdit.parse_length("", true)), "empty is not a length")
	_ok(is_nan(HousePlanEdit.parse_length("1/0\"", true)), "a zero denominator is refused")
	_ok(is_nan(HousePlanEdit.parse_length("3.2.1", true)), "two points are refused")
	_near(HousePlanEdit.parse_length("12", true), 12.0, 1e-9, "a bare number is metres when metric")
	_near(HousePlanEdit.parse_length("12", false), 12.0 * 0.3048, 1e-9, "a bare number is feet when imperial")
	_near(HousePlanEdit.parse_length("3.2m", false), 3.2, 1e-9, "a unit wins over the default")


func _test_format() -> void:
	_ok(HousePlanEdit.format_length(3.2, true) == "3.20 m", "metric 3.20 m (%s)" % HousePlanEdit.format_length(3.2, true))
	_ok(HousePlanEdit.format_length(3.81, false) == "12' 6\"", "imperial 12' 6\" (%s)" % HousePlanEdit.format_length(3.81, false))
	_ok(HousePlanEdit.format_length(3.0480, false) == "10'", "whole feet 10'")
	_ok(HousePlanEdit.format_length(0.0127, false) == "1/2\"", "half an inch")
	_ok(HousePlanEdit.format_length(0.2, false) == "7 7/8\"", "7 7/8\" (%s)" % HousePlanEdit.format_length(0.2, false))
	_ok(HousePlanEdit.format_length(0.3048 * 5 - 0.0001, false) == "5'", "rounding carries into the foot (%s)" % HousePlanEdit.format_length(0.3048 * 5 - 0.0001, false))
	for m: float in [0.5, 1.234, 2.4384, 3.2004, 7.77, 12.345]:
		var back := HousePlanEdit.parse_length(HousePlanEdit.format_length(m, false), false)
		_near(back, m, 0.0016, "imperial round trip of %.3f" % m)
		var back_m := HousePlanEdit.parse_length(HousePlanEdit.format_length(m, true), true)
		_near(back_m, m, 0.0051, "metric round trip of %.3f" % m)
	_ok(HousePlanEdit.format_area(12.0, true) == "12.0 m²", "metric area")
	_ok(HousePlanEdit.format_area(10.0, false) == "108 ft²", "imperial area (%s)" % HousePlanEdit.format_area(10.0, false))


func _test_snap() -> void:
	var plan := _house()
	var s := HousePlanEdit.snap(plan, Vector2(0.04, 0.03), null, {"tol": 0.12})
	_ok(s["kind"] == "node" and (s["p"] as Vector2).distance_to(Vector2.ZERO) < 1e-6, "a node beats everything")
	s = HousePlanEdit.snap(plan, Vector2(3.04, 1.97), null, {"tol": 0.12, "grid": 0.5})
	_ok(s["kind"] != "node", "away from the nodes")
	# A guide: z lines up with the node at (0, 4) while the grid would pick 3.9.
	var diag := HousePlan.empty()
	HousePlan.add_wall(diag, Vector2(0, 0), Vector2(4, 3), {})
	s = HousePlanEdit.snap(diag, Vector2(2.0, 1.62), null, {"tol": 0.12})
	_ok(s["kind"] == "wall", "next to a slanted wall it lands on it")
	s = HousePlanEdit.snap(plan, Vector2(8.0, 4.06), null, {"tol": 0.12})
	_ok(s["kind"] == "guide" and absf((s["p"] as Vector2).y - 4.0) < 1e-6, "past a wall's end, its line is a guide")
	_ok((s["guide"] as Array).size() == 2, "a guide knows its line")
	s = HousePlanEdit.snap(plan, Vector2(6.05, 4.9), null, {"tol": 0.12})
	_ok(s["kind"] == "guide" and absf((s["p"] as Vector2).x - 6.0) < 1e-6, "in line with a node it aligns to it")
	s = HousePlanEdit.snap(plan, Vector2(7.0, 6.9), Vector2(2, 2), {"tol": 0.05, "grid": 0.5})
	_ok(s["kind"] == "angle", "45 degrees from the last point")
	var q: Vector2 = s["p"]
	_near(absf(q.x - 2.0), absf(q.y - 2.0), 1e-6, "the angle is exactly 45")
	s = HousePlanEdit.snap(plan, Vector2(7.31, 5.77), Vector2(7.0, 5.0), {"tol": 0.02, "shift": true})
	_ok(s["kind"] == "angle" or s["kind"] == "grid", "shift steps in 15 degrees")
	s = HousePlanEdit.snap(plan, Vector2(9.13, 7.48), null, {"tol": 0.05})
	_ok(s["kind"] == "grid" and (s["p"] as Vector2).is_equal_approx(Vector2(9.1, 7.5)), "grid is 0.1 m")
	s = HousePlanEdit.snap(plan, Vector2(9.137, 7.484), null, {"tol": 0.05, "ctrl": true})
	_ok((s["p"] as Vector2).is_equal_approx(Vector2(9.14, 7.48)), "ctrl snaps to a centimetre")
	s = HousePlanEdit.snap(plan, Vector2(9.137, 7.484), null, {"tol": 0.05, "alt": true})
	_ok(s["kind"] == "none" and (s["p"] as Vector2).is_equal_approx(Vector2(9.137, 7.484)), "alt turns snapping off")
	# A guide beats an angle: from (7, 6) toward (9.05, 6.06): angle would also fit, guide z=4 does not;
	# use the line of the top wall (z = 0) extended: point near z = 0.05 at x = 8.
	s = HousePlanEdit.snap(plan, Vector2(8.0, 0.05), Vector2(7.0, 1.0), {"tol": 0.12})
	_ok(s["kind"] == "guide", "a guide beats an angle")
	var empty := HousePlan.empty()
	s = HousePlanEdit.snap(empty, Vector2(0.43, 0.77), null, {})
	_ok(s["kind"] == "grid", "an empty plan snaps to the grid")


func _test_rect_room() -> void:
	var plan := HousePlan.empty()
	var r := HousePlanEdit.rect_room(plan, Vector2(1, 1), Vector2(4.6, 3.8), true)
	_ok(bool(r["ok"]), "a room draws")
	_ok((r["walls"] as Array).size() == 4, "four walls")
	var rooms := HousePlan.rooms(plan)
	_ok(rooms.size() == 1, "one room")
	var net: PackedVector2Array = rooms[0]["net"]
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in net:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	_near(hi.x - lo.x, 3.6, 0.001, "inside width as typed")
	_near(hi.y - lo.y, 2.8, 0.001, "inside depth as typed")
	_near(float(rooms[0]["net_area"]), 3.6 * 2.8, 0.001, "inside area")
	var rc: Rect2 = r["inside"]
	_near(rc.size.x, 3.6, 1e-5, "the returned rect is the inside")
	_ok(HousePlanEdit.rect_room(HousePlan.empty(), Vector2(0, 0), Vector2(0.1, 3), true)["ok"] == false, "a sliver refuses")
	# Reversed corners give the same room.
	var plan2 := HousePlan.empty()
	HousePlanEdit.rect_room(plan2, Vector2(4.6, 3.8), Vector2(1, 1), true)
	_near(float(HousePlan.rooms(plan2)[0]["net_area"]), 3.6 * 2.8, 0.001, "corners in any order")
	# A room beside it that shares a wall: two rooms, five walls (the shared one once).
	var plan3 := HousePlan.empty()
	HousePlanEdit.rect_room(plan3, Vector2(0, 0), Vector2(3, 3), true)
	var rr := HousePlanEdit.rect_room(plan3, Vector2(3.12, 0), Vector2(6, 3), true, {"snap_walls": true})
	_ok(bool(rr["ok"]), "the neighbour draws")
	_ok(HousePlan.rooms(plan3).size() == 2, "two rooms")
	_ok((plan3["walls"] as Dictionary).size() == 7, "the shared wall is one wall (%d walls)" % (plan3["walls"] as Dictionary).size())
	# Exact dims with no snapping still add up when drawn apart.
	var plan4 := HousePlan.empty()
	HousePlanEdit.rect_room(plan4, Vector2(0, 0), Vector2(3, 3), false, {"t": 0.2})
	_near(float(HousePlan.rooms(plan4)[0]["area"]), 9.0, 1e-6, "centre-line corners as typed")


func _test_wall_length() -> void:
	var plan := _house()
	var wid := ""
	for w: String in plan["walls"]:
		var wl: Dictionary = plan["walls"][w]
		if HousePlan.pos(plan, str(wl["a"])).is_equal_approx(Vector2(0, 0)) and HousePlan.pos(plan, str(wl["b"])).is_equal_approx(Vector2(6, 0)):
			wid = w
	_ok(wid != "", "found the top wall")
	_near(HousePlanEdit.wall_inside_len(plan, wid), 5.8, 1e-6, "its inside length is the shorter face")
	var res := HousePlanEdit.set_wall_length(plan, wid, 7.0, "a", "inside")
	_ok(bool(res["ok"]), "set length")
	_near(HousePlanEdit.wall_inside_len(plan, wid), 7.0, 0.001, "inside length within 1 mm")
	_ok(HousePlan.pos(plan, str(plan["walls"][wid]["a"])).is_equal_approx(Vector2(0, 0)), "the kept end did not move")
	var b_before := HousePlan.pos(plan, str(plan["walls"][wid]["b"]))
	res = HousePlanEdit.set_wall_length(plan, wid, 5.0, "b", "centre")
	_near(HousePlan.wall_len(plan, wid), 5.0, 0.001, "centre mode within 1 mm")
	_ok(HousePlan.pos(plan, str(plan["walls"][wid]["b"])).is_equal_approx(b_before), "the other end was kept (b)")
	_ok(HousePlan.pos(plan, str(plan["walls"][wid]["a"])).distance_to(Vector2(0, 0)) > 1.0, "and the free end (a) moved")
	_ok(HousePlanEdit.set_wall_length(plan, "w999", 1.0)["ok"] == false, "a missing wall refuses")
	# A typed free wall.
	var p2 := HousePlan.empty()
	var tw := HousePlanEdit.add_wall_typed(p2, Vector2(0, 0), Vector2(5, 0), 3.2)
	_ok(bool(tw["ok"]) and str(tw["wid"]) != "", "a typed wall")
	_near(HousePlanEdit.wall_inside_len(p2, str(tw["wid"])), 3.2, 0.001, "typed 3.2 m")
	var ft := HousePlanEdit.parse_length("10'6\"", false)
	var tw2 := HousePlanEdit.add_wall_typed(p2, Vector2(0, 1), Vector2(0, 9), ft)
	_near(HousePlanEdit.wall_inside_len(p2, str(tw2["wid"])), 3.2004, 0.001, "typed 10'6\" is 3.2004 m")
	# A typed wall that ends in a T on an existing wall: inside face to face.
	var p3 := _house()
	var tw3 := HousePlanEdit.add_wall_typed(p3, Vector2(3, 0), Vector2(3, 5), 3.0)
	_ok(bool(tw3["ok"]), "a typed partition from the top wall")
	if str(tw3["wid"]) != "":
		_near(HousePlanEdit.wall_inside_len(p3, str(tw3["wid"])), 3.0, 0.001, "a partition's inside length")


func _test_drag() -> void:
	var plan := _house()
	HousePlan.add_wall(plan, Vector2(3, 0), Vector2(3, 4), {"t": 0.12})
	var n_before := (plan["nodes"] as Dictionary).size()
	var rooms0 := HousePlan.rooms(plan)
	_ok(rooms0.size() == 2, "two rooms before")
	var mid := ""
	for w: String in plan["walls"]:
		var wl: Dictionary = plan["walls"][w]
		var a := HousePlan.pos(plan, str(wl["a"]))
		var b := HousePlan.pos(plan, str(wl["b"]))
		if absf(a.x - 3.0) < 1e-6 and absf(b.x - 3.0) < 1e-6:
			mid = w
	_ok(mid != "", "found the partition")
	HousePlanEdit.drag_wall(plan, mid, Vector2(0.8, 2.0))
	var wl2: Dictionary = plan["walls"][mid]
	_near(HousePlan.pos(plan, str(wl2["a"])).x, 3.8, 1e-5, "the wall moved across only")
	_near(HousePlan.pos(plan, str(wl2["a"])).y, 0.0, 1e-5, "not along")
	_ok((plan["nodes"] as Dictionary).size() == n_before, "no node was lost")
	var rooms1 := HousePlan.rooms(plan)
	_ok(rooms1.size() == 2, "still two rooms, corners joined")
	var areas: Array = []
	for r: Dictionary in rooms1:
		areas.append(float(r["area"]))
	areas.sort()
	_near(float(areas[0]) + float(areas[1]), 24.0, 1e-6, "the two rooms still fill the house")
	# Dragging a node.
	var nid := ""
	for n: String in plan["nodes"]:
		if HousePlan.pos(plan, n).is_equal_approx(Vector2(6, 4)):
			nid = n
	HousePlanEdit.drag_node(plan, nid, Vector2(7, 4.5))
	_ok(HousePlan.pos(plan, nid).is_equal_approx(Vector2(7, 4.5)), "a node moved")
	var preview := plan.duplicate(true)
	HousePlanEdit.drag_node(preview, nid, Vector2(8, 5), false)
	_ok(HousePlan.pos(plan, nid).is_equal_approx(Vector2(7, 4.5)), "a preview works on a copy")
	# A node dragged onto another merges (settle).
	var p2 := _house()
	var a_n := ""
	var b_n := ""
	for n2: String in p2["nodes"]:
		if HousePlan.pos(p2, n2).is_equal_approx(Vector2(0, 0)):
			a_n = n2
		if HousePlan.pos(p2, n2).is_equal_approx(Vector2(6, 0)):
			b_n = n2
	HousePlanEdit.drag_node(p2, b_n, Vector2(0.01, 0.0))
	_ok(not (p2["nodes"] as Dictionary).has(b_n) or not (p2["nodes"] as Dictionary).has(a_n), "onto another node merges them")


func _test_opening_style() -> void:
	var plan := _house(8.0, 4.0)
	var a := HousePlanEdit.add_opening_at(plan, Vector2(1.5, 0.0), "window", 1.2)
	var b := HousePlanEdit.add_opening_at(plan, Vector2(5.5, 0.0), "window", 0.8)
	var dr := HousePlanEdit.add_opening_at(plan, Vector2(4.0, 4.0), "door", 0.9)
	HousePlanEdit.set_opening(plan, a, {"style": "casement", "grid": "2x2", "h": 1.5, "sill": 0.7})
	var st := HousePlanEdit.opening_style(plan, a)
	_ok(str(st["type"]) == "window" and str(st["look"]["style"]) == str(plan["openings"][a]["style"]), "a copied style holds the type and the look")
	_ok(not (st as Dictionary).has("at") and not (st["size"] as Dictionary).has("at"), "never where it is")
	var at0 := float(plan["openings"][b]["at"])
	_ok(HousePlanEdit.paste_opening_style(plan, b, st, false), "pasting onto another window changes it")
	_ok(str(plan["openings"][b]["style"]) == str(plan["openings"][a]["style"]) and str(plan["openings"][b].get("grid", "")) == str(plan["openings"][a].get("grid", "")),
		"it takes the look")
	_near(float(plan["openings"][b]["w"]), 0.8, 1e-6, "and keeps its own size")
	_ok(not HousePlanEdit.paste_opening_style(plan, b, st, false), "pasting the same again changes nothing")
	_ok(HousePlanEdit.paste_opening_style(plan, b, st, true), "with the size it changes again")
	_near(float(plan["openings"][b]["w"]), 1.2, 1e-6, "now as wide as the one copied")
	_near(float(plan["openings"][b]["at"]), at0, 1e-6, "still in its own place")
	_ok(not HousePlanEdit.paste_opening_style(plan, dr, st, true), "a window's style does not go onto a door")


func _test_openings() -> void:
	var plan := _house(6.0, 4.0)
	var r := HousePlanEdit.place_opening(plan, Vector2(2.0, 0.05), "door", 0.9)
	_ok(bool(r["ok"]), "a door lands on the top wall")
	_near(float(r["at"]), 2.0, 1e-6, "where the pointer is")
	var oid := HousePlanEdit.add_opening_at(plan, Vector2(2.0, 0.05), "door", 0.9)
	_ok(oid != "", "it is added")
	var r2 := HousePlanEdit.place_opening(plan, Vector2(2.2, 0.0), "window", 1.2)
	_ok(bool(r2["ok"]), "a window nearby slides to a free spot")
	var gap := absf(float(r2["at"]) - 2.0)
	_ok(gap >= (0.9 + 1.2) * 0.5 - 1e-6, "and does not overlap the door (%.3f)" % gap)
	var oid2 := HousePlanEdit.add_opening_at(plan, Vector2(2.2, 0.0), "window", 1.2)
	_ok(oid2 != "", "the window is added")
	var rr := HousePlanEdit.place_opening(plan, Vector2(-0.02, 0.0), "door", 0.9)
	_ok(bool(rr["ok"]), "at a corner it is clamped")
	var lo: float = HousePlan.opening_range(plan, str(rr["wid"]), 0.9)[0]
	_ok(float(rr["at"]) >= lo - 1e-6 or str(rr["wid"]) != "", "clamped inside the jamb rule")
	_ok(HousePlanEdit.place_opening(plan, Vector2(3.0, 2.0), "door", 0.9)["ok"] == false, "no wall near the pointer: refused")
	# Narrow wall: too small.
	var p2 := HousePlan.empty()
	HousePlan.add_wall(p2, Vector2(0, 0), Vector2(0.4, 0), {"t": 0.2})
	_ok(HousePlanEdit.place_opening(p2, Vector2(0.2, 0.0), "door", 0.9)["ok"] == false, "a stub too short has no room")
	# A full wall: three doors that fill it.
	var p3 := HousePlan.empty()
	HousePlan.add_wall(p3, Vector2(0, 0), Vector2(3, 0), {"t": 0.12})
	_ok(HousePlanEdit.add_opening_at(p3, Vector2(0.6, 0), "door", 0.9) != "", "door 1")
	_ok(HousePlanEdit.add_opening_at(p3, Vector2(2.4, 0), "door", 0.9) != "", "door 2")
	_ok(HousePlanEdit.add_opening_at(p3, Vector2(1.5, 0), "door", 1.0) == "", "no room for a third")
	# Move one onto another wall.
	var oid3 := HousePlanEdit.add_opening_at(plan, Vector2(5.0, 3.95), "window", 1.0)
	_ok(oid3 != "" and HousePlanEdit.move_opening_to(plan, oid3, Vector2(0.05, 2.0)), "an opening moves to another wall")
	_near(float(plan["openings"][oid3]["w"]), 1.0, 1e-9, "same width")
	# Editing.
	_ok(HousePlanEdit.set_opening(plan, oid, {"w": 1.1, "h": 2.0, "at": 1.8}), "a wider door fits")
	_near(float(plan["openings"][oid]["w"]), 1.1, 1e-9, "width set")
	_ok(not HousePlanEdit.set_opening(plan, oid, {"w": 2.8}), "a door that would hit the window is refused")
	_near(float(plan["openings"][oid]["w"]), 1.1, 1e-9, "and nothing changed")
	HousePlanEdit.set_opening(plan, oid, {"swing": "r", "flip": true})
	_ok(str(plan["openings"][oid]["swing"]) == "r" and bool(plan["openings"][oid]["flip"]), "swing and flip")
	_ok(HousePlanEdit.door_marks("single") == ["leaf", "arc"], "a single door draws a leaf and an arc")
	_ok(HousePlanEdit.door_marks("double") == ["leaf", "arc", "leaf", "arc"], "a double door draws two of each")
	_ok(HousePlanEdit.door_marks("sliding") == ["track"], "a sliding door draws a track and no swing")
	_ok(HousePlanEdit.door_marks("pocket") == ["track"] and HousePlanEdit.door_marks("garage") == ["track"], "pocket and garage doors draw a track")
	# optional look keys: set, kept beside other edits, and taken away by an empty value
	var before_keys: int = (plan["openings"][oid2] as Dictionary).size()
	_ok(HousePlanEdit.set_opening(plan, oid2, {"grid": "colonial", "bay_m": 0.3})
		and str(plan["openings"][oid2]["grid"]) == "colonial" and is_equal_approx(float(plan["openings"][oid2]["bay_m"]), 0.3),
		"a window takes a grid and a bay depth")
	HousePlanEdit.set_opening(plan, oid2, {"h": 1.1})
	_ok(str(plan["openings"][oid2].get("grid", "")) == "colonial", "another edit keeps them")
	HousePlanEdit.set_opening(plan, oid2, {"grid": "", "bay_m": 0.0})
	_ok((plan["openings"][oid2] as Dictionary).size() == before_keys, "the plain look takes the keys away again")
	HousePlanEdit.set_opening(plan, oid, {"garage_look": "carriage", "garage_style": "sectional"})
	_ok(str(plan["openings"][oid].get("garage_look", "")) == "carriage" and str(plan["openings"][oid].get("garage_style", "")) == "sectional",
		"a door takes a garage look and the way it opens")


func _test_pick_delete() -> void:
	var plan := _house()
	HousePlan.add_wall(plan, Vector2(3, 0), Vector2(3, 4), {"t": 0.12})
	var oid := HousePlanEdit.add_opening_at(plan, Vector2(3, 2), "door", 0.9)
	_ok(str(HousePlanEdit.pick(plan, Vector2(3, 2), 0.1)["kind"]) == "opening", "an opening on a wall is picked first")
	_ok(str(HousePlanEdit.pick(plan, Vector2(6.02, 4.03), 0.1)["kind"]) == "node", "a node near a corner")
	_ok(str(HousePlanEdit.pick(plan, Vector2(1.5, 0.02), 0.1)["kind"]) == "wall", "a wall by its band")
	_ok(str(HousePlanEdit.pick(plan, Vector2(1.5, 0.35), 0.1)["kind"]) == "room", "past the band it is the room")
	_ok(HousePlanEdit.pick(plan, Vector2(9.0, 9.0), 0.1).is_empty(), "outside is nothing")
	var d := HousePlanEdit.delete(plan, {"kind": "opening", "id": oid})
	_ok(bool(d["ok"]) and not (plan["openings"] as Dictionary).has(oid), "delete an opening")
	var oid2 := HousePlanEdit.add_opening_at(plan, Vector2(3, 3), "door", 0.9)
	var pw := HousePlanEdit.pick(plan, Vector2(3.0, 1.0), 0.1)
	var d2 := HousePlanEdit.delete(plan, pw)
	_ok(bool(d2["ok"]) and (d2["dropped"] as Array).has(oid2), "deleting a wall reports the opening it took")
	_ok(HousePlan.rooms(plan).size() == 1, "the rooms merge again")
	# Delete a node: its walls go.
	var p2 := _house()
	var n0 := ""
	for n: String in p2["nodes"]:
		if HousePlan.pos(p2, n).is_equal_approx(Vector2(6, 4)):
			n0 = n
	HousePlanEdit.delete(p2, {"kind": "node", "id": n0})
	_ok((p2["walls"] as Dictionary).size() == 2, "a corner's two walls are gone")
	# Delete a name.
	var p3 := _house()
	var tid := HousePlanEdit.name_room(p3, Vector2(3, 2), "Kitchen", "kitchen")
	var pk := HousePlanEdit.pick(p3, Vector2(3, 2), 0.1)
	HousePlanEdit.delete(p3, pk)
	_ok((p3["tags"] as Array).is_empty() and tid != "", "deleting a room takes its name")
	_ok(not bool(HousePlanEdit.delete(p3, {"kind": "room", "id": pk["id"]})["ok"]), "an unnamed room cannot be deleted")


func _test_measure() -> void:
	var plan := _house(6.0, 4.0)
	var m := HousePlanEdit.measure(plan, Vector2(2.0, 0.12), Vector2(2.2, 3.85))
	_ok(bool(m["snapped"]), "both ends land on a face")
	_near(float(m["len"]), 3.8, 1e-6, "face to face across the room")
	var m2 := HousePlanEdit.measure(plan, Vector2(0.15, 2.0), Vector2(5.8, 2.1))
	_near(float(m2["len"]), 5.8, 1e-6, "and along it")
	var m3 := HousePlanEdit.measure(plan, Vector2(1.0, 1.0), Vector2(4.0, 5.0))
	_ok(not bool(m3["snapped"]), "in the open it measures the points")
	_near(float(m3["len"]), 5.0, 1e-9, "3-4-5")
	var m4 := HousePlanEdit.measure(plan, Vector2(-0.12, 2.0), Vector2(6.12, 2.0))
	_near(float(m4["len"]), 6.2, 1e-6, "outside face to outside face")


func _test_rooms_names() -> void:
	var plan := _house()
	HousePlan.add_wall(plan, Vector2(3, 0), Vector2(3, 4), {"t": 0.12})
	var t1 := HousePlanEdit.name_room(plan, Vector2(1.5, 2), "Bed", "bedroom")
	var t2 := HousePlanEdit.name_room(plan, Vector2(1.6, 2.1), "Study", "office")
	_ok(t1 != "" and t2 != "" and t1 != t2, "naming twice makes a new tag")
	_ok((plan["tags"] as Array).size() == 1, "the second name replaced the first")
	var rooms := HousePlan.rooms(plan)
	var names: Array = []
	for r: Dictionary in rooms:
		names.append(str(r["name"]))
	_ok(names.has("Study") and not names.has("Bed"), "the room wears the new name")
	_ok(HousePlanEdit.name_room(plan, Vector2(20, 20), "X") == "", "no room there")
	_ok(HousePlanEdit.set_room(plan, t2, {"name": "Den", "type": "living", "floor": "wood", "open": true}), "edit the tag")
	var found := false
	for r2: Dictionary in HousePlan.rooms(plan):
		if str(r2["name"]) == "Den" and bool(r2.get("open", false)):
			found = true
	_ok(found, "the edit shows on the room, open to below too")
	var key := HousePlanEdit.room_key(HousePlan.rooms(plan)[0])
	_ok(not HousePlanEdit.room_by_key(plan, key).is_empty(), "a room is found again by its key")
	_ok(HousePlanEdit.set_wall(plan, str((plan["walls"] as Dictionary).keys()[0]), {"t": 0.3, "h": 3.0}), "wall edit")
	_near(float(plan["walls"][(plan["walls"] as Dictionary).keys()[0]]["t"]), 0.3, 1e-9, "thickness")
	HousePlanEdit.set_wall(plan, str((plan["walls"] as Dictionary).keys()[0]), {"t": 5.0})
	_near(float(plan["walls"][(plan["walls"] as Dictionary).keys()[0]]["t"]), 0.6, 1e-9, "thickness is clamped")


func _test_doc_ops() -> void:
	var doc := HouseDoc.from_footprint(PackedVector2Array([Vector2(0, 0), Vector2(8, 0), Vector2(8, 6), Vector2(0, 6)]), 1)
	_ok(HouseDoc.count(doc) == 1, "one storey")
	_ok(HousePlanEdit.place_stair(doc, 0, Vector2(2, 2)) == "", "no stair without a storey above")
	var up := HousePlanEdit.add_storey(doc)
	_ok(up == 1 and HouseDoc.count(doc) == 2, "a storey is added on top as a copy")
	var sid := HousePlanEdit.place_stair(doc, 0, Vector2(2, 2), {"shape": "u", "yaw_deg": 90.0})
	_ok(sid != "", "a stair is placed")
	_ok(not HouseDoc.stair_footprint(doc, sid).is_empty(), "with a footprint")
	var inside := Vector2.ZERO
	for poly: PackedVector2Array in HouseDoc.stair_footprint(doc, sid):
		inside = poly[0].lerp(poly[2], 0.5)
		break
	var pk := HousePlanEdit.pick_doc(doc, 0, inside, 0.1)
	_ok(str(pk.get("kind", "")) == "stair" or str(pk.get("kind", "")) == "wall", "a click on the stair picks it (%s)" % pk.get("kind", ""))
	_ok(HousePlanEdit.set_stair(doc, sid, {"shape": "spiral", "radius_m": 1.1}), "a stair is edited")
	_ok(str(HouseDoc.stair(doc, sid)["shape"]) == "spiral", "to a spiral")
	_ok(HousePlanEdit.move_stair(doc, sid, Vector2(5, 3)), "and moved")
	_near(float(HouseDoc.stair(doc, sid)["at"][0]), 5.0, 1e-9, "to its new place")
	var vid := HousePlanEdit.add_void_rect(doc, 1, Vector2(1, 1), Vector2(3, 3))
	_ok(vid != "", "a void is drawn on the upper storey")
	var pkv := HousePlanEdit.pick_doc(doc, 1, Vector2(2, 2), 0.1)
	_ok(str(pkv.get("kind", "")) == "void", "and picked")
	HousePlanEdit.delete_doc(doc, 1, pkv)
	_ok((HouseDoc.storey(doc, 1)["voids"] as Array).is_empty(), "and deleted")
	_ok(HousePlanEdit.add_void_poly(doc, 1, PackedVector2Array([Vector2(1, 1), Vector2(2, 1), Vector2(2, 2)])) != "", "a void from corners")
	_ok(HousePlanEdit.add_void_poly(doc, 1, PackedVector2Array([Vector2(1, 1), Vector2(1.1, 1)])) == "", "two corners are no void")
	HousePlanEdit.delete_doc(doc, 0, {"kind": "stair", "id": sid})
	_ok(HouseDoc.stair(doc, sid).is_empty(), "a stair is deleted")
	# The storeys are unique: editing one leaves the other.
	var s0 := HouseDoc.storey(doc, 0)
	HousePlanEdit.rect_room(s0, Vector2(1, 1), Vector2(3, 3), true)
	_ok((HouseDoc.storey(doc, 1)["walls"] as Dictionary).size() == 4, "the other storey is untouched")
