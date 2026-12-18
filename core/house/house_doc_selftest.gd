extends SceneTree

## Offline checks for the house document and its sync with building_spec
## (F-043 Phase 1): storeys that start as copies and then differ, voids and
## stairwells, decks and soffits, stairs through the doc, plain-word checks,
## HouseSync (footprint, massing, door / window elements, remapping) and that
## specs with no `footprint` still resolve as before.
## Run:
##   Godot --headless --path . --script core/house/house_doc_selftest.gd

const EXPECTED_CHECKS := 130

var _pass := 0
var _fail := 0

const RECT := [Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]


func _initialize() -> void:
	_test_new_house()
	_test_copy_up()
	_test_unique_storeys()
	_test_remove_storey()
	_test_voids_and_wells()
	_test_deck_and_soffit()
	_test_stairs_in_doc()
	_test_checks()
	_test_normalize_and_json()
	_test_features_footprint()
	_test_sync()
	_test_styles()
	_test_roof_pieces()
	_test_garage_doc()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_doc_selftest: %d passed, %d failed" % [_pass, _fail])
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


func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		a += poly[i].cross(poly[(i + 1) % poly.size()])
	return a * 0.5


func _poly(pts: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(p)
	return out


func _house(storeys: int = 1) -> Dictionary:
	return HouseDoc.from_footprint(_poly(RECT), storeys)


func _wall_at(plan: Dictionary, p: Vector2) -> String:
	var best := ""
	var best_d := 0.01
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p,
			HousePlan.pos(plan, str(w["a"])), HousePlan.pos(plan, str(w["b"]))))
		if d < best_d:
			best_d = d
			best = wid
	return best


func _open_at(plan: Dictionary, p: Vector2, w: float, opts: Dictionary) -> String:
	var wid := _wall_at(plan, p)
	var wa := HousePlan.pos(plan, str(plan["walls"][wid]["a"]))
	var wb := HousePlan.pos(plan, str(plan["walls"][wid]["b"]))
	return HousePlan.add_opening(plan, wid, (p - wa).dot((wb - wa).normalized()), w, opts)


func _messages(doc: Dictionary) -> Array:
	var out: Array = []
	for m: Dictionary in HouseDoc.check(doc):
		out.append(str(m["text"]))
	return out


func _has_msg(doc: Dictionary, part: String) -> int:
	var n := 0
	for t: String in _messages(doc):
		if t.contains(part):
			n += 1
	return n


func _test_new_house() -> void:
	var doc := _house()
	_ok(HouseDoc.count(doc) == 1, "a new house has one storey")
	_near(_area(HouseDoc.footprint(doc)), 80.0, 1e-3, "its footprint is the outline")
	_near(HouseDoc.wall_top_m(doc), 3.0, 1e-9, "one storey: walls 2.7 + 0.3 plate")
	var two := _house(2)
	_ok(HouseDoc.count(two) == 2, "from_footprint can make two storeys")
	_near(HouseDoc.wall_top_m(two), 5.7, 1e-9, "two storeys: 5.7")
	_near(HouseDoc.storey_y(two, 1), 2.7, 1e-9, "the upper floor is 2.7 m up")
	_near(HouseDoc.storey_y(two, 2), 5.4, 1e-9, "a third would start at 5.4")
	_near(HouseDoc.ceiling_y(two, 0), 2.45, 1e-9, "the ground ceiling is under the floor build-up (2.45)")
	_near(HouseDoc.ceiling_y(two, 1), 5.4, 1e-9, "the top ceiling is the full storey")
	# A T on an outer wall adds no corner to the footprint.
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(5, 0.1), Vector2(5, 7.9))
	_ok(HousePlan.outer_poly(plan).size() == 6, "the outer loop has the two T nodes (6)")
	_ok(HouseDoc.footprint(doc).size() == 4, "the footprint drops them (4)")
	_ok(HouseDoc.drop_collinear(_poly([Vector2(0, 0), Vector2(5, 0), Vector2(10, 0), Vector2(10, 5)])).size() == 3,
		"drop_collinear drops the middle of a straight run")


func _test_copy_up() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(5, 0.1), Vector2(5, 7.9))
	var front := _open_at(plan, Vector2(2.5, 0.1), 0.9, {"type": "door"})
	var win := _open_at(plan, Vector2(8, 0.1), 1.2, {"type": "window"})
	var inner := _open_at(plan, Vector2(5, 4), 0.9, {"type": "door"})
	HousePlan.tag_room(plan, Vector2(2, 4), "Kitchen", "kitchen")
	HousePlan.add_void(plan, _poly([Vector2(1, 1), Vector2(2, 1), Vector2(2, 2), Vector2(1, 2)]))
	var sid := HouseDoc.add_stair(doc, 0, {})
	_ok(sid == "", "no stair before there is a storey above")
	var up := HouseDoc.copy_up(doc, 0)
	_ok(up == 1 and HouseDoc.count(doc) == 2, "copy_up adds storey 2")
	var upper := HouseDoc.storey(doc, 1)
	_ok((upper["walls"] as Dictionary).size() == (plan["walls"] as Dictionary).size(), "with the same walls")
	_ok(str(upper["openings"][front]["type"]) == "window", "an outside door becomes a window")
	_near(float(upper["openings"][front]["w"]), 0.9, 1e-9, "of the same width")
	_near(float(upper["openings"][front]["sill"]), 0.9, 1e-9, "with a 0.9 m sill")
	_ok(str(upper["openings"][win]["type"]) == "window" and float(upper["openings"][win]["w"]) == 1.2, "a window stays")
	_ok(str(upper["openings"][inner]["type"]) == "door", "an inside door stays a door")
	_ok((upper["tags"] as Array).is_empty() and (upper["voids"] as Array).is_empty(), "names and voids are not copied")
	_ok(str(plan["openings"][front]["type"]) == "door", "and storey 1 is untouched")
	# Middle insert: stairs above move up.
	var d3 := _house(3)
	HouseDoc.add_stair(d3, 1, {})
	var mid := HouseDoc.copy_up(d3, 0)
	_ok(mid == 1 and HouseDoc.count(d3) == 4 and int(d3["stairs"][0]["storey"]) == 2,
		"a storey inserted below moves the stair up one")


func _test_unique_storeys() -> void:
	var doc := _house(2)
	var base := HouseDoc.footprint(doc)
	var plan1 := HouseDoc.storey(doc, 1)
	var corner := Vector2.ZERO
	for nid: String in HousePlan.outer_nodes(plan1):
		var p := HousePlan.pos(plan1, nid)
		if p.x > 5.0:
			corner = p
			HousePlan.move_node(plan1, nid, p + Vector2(-2.0, 0.0))
	_ok(corner != Vector2.ZERO, "the east corners of storey 2 moved in")
	_near(_area(HouseDoc.storey_footprint(doc, 1)), 8.0 * 8.0, 1e-3, "storey 2 is now 8 x 8")
	_near(_area(HouseDoc.footprint(doc)), 80.0, 1e-3, "storey 1's loop is unchanged: the footprint is storey 1's")
	_ok(HouseDoc.footprint(doc) == base, "same vertices")
	var d2 := _house(2)
	var moved := HouseDoc.move_outer_node(d2, 1, Vector2(9.9, 0.1), Vector2(8.9, 0.1))
	_ok(moved, "move_outer_node finds the node by its position")
	_ok(not HouseDoc.move_outer_node(d2, 1, Vector2(3.3, 3.3), Vector2(0, 0)), "and refuses a spot with none")
	_ok(HouseDoc.storey_footprint(d2, 1).size() == 4 and absf(_area(HouseDoc.storey_footprint(d2, 1)) - 80.0) > 1.0,
		"only storey 2 changed")
	_near(_area(HouseDoc.footprint(d2)), 80.0, 1e-3, "storey 1 did not")


func _test_remove_storey() -> void:
	var doc := _house(3)
	HouseDoc.add_stair(doc, 0, {})
	HouseDoc.add_stair(doc, 1, {"shape": "l"})
	_ok(not HouseDoc.remove_storey(_house(1), 0), "the last storey cannot be removed")
	_ok(HouseDoc.remove_storey(doc, 2), "the top goes")
	_ok((doc["stairs"] as Array).size() == 1 and int(doc["stairs"][0]["storey"]) == 0, "with the stair that climbed into it")
	var d2 := _house(3)
	HouseDoc.add_stair(d2, 1, {})
	HouseDoc.remove_storey(d2, 0)
	_ok(HouseDoc.count(d2) == 2 and int(d2["stairs"][0]["storey"]) == 0, "taking the ground floor away moves the stair down")
	var d3 := _house(3)
	HouseDoc.add_stair(d3, 0, {})
	HouseDoc.remove_storey(d3, 1)
	_ok((d3["stairs"] as Array).is_empty(), "a storey between two stairs takes both away")


func _test_voids_and_wells() -> void:
	var doc := _house(2)
	var plan1 := HouseDoc.storey(doc, 1)
	HousePlan.add_void(plan1, _poly([Vector2(6, 5), Vector2(8, 5), Vector2(8, 7), Vector2(6, 7)]))
	HousePlan.add_wall(plan1, Vector2(5, 0.1), Vector2(5, 7.9))
	HousePlan.tag_room(plan1, Vector2(2, 4), "Atrium", "", {"open": true})
	var sid := HouseDoc.add_stair(doc, 0, {"at": Vector2(5.5, 1.0), "yaw_deg": 0.0})
	_ok(sid != "", "a stair from storey 1 to 2")
	_ok(HouseDoc.voids(doc, 0).is_empty(), "storey 1 has no voids")
	var v := HouseDoc.voids(doc, 1)
	_ok(v.size() == 3, "storey 2: a drawn void, an open room and the stairwell (%d)" % v.size())
	_near(_area(v[0]), 4.0, 1e-6, "the drawn one is 2 x 2")
	_near(_area(v[1]), 4.74 * 7.6, 1e-3, "the open room is its floor")
	_near(_area(v[2]), 3.34, 1e-3, "the stairwell is the stair from its third step, 5 cm clear")
	var cut := HouseDoc.floor_cut(doc, 1)
	_ok((cut["holes"] as Array).size() == 3 and _area(cut["outer"]) > 79.9, "the slab: the outline and three holes")
	_ok(HouseDoc.ceiling_holes(doc, 0).size() == 3 and HouseDoc.ceiling_holes(doc, 1).is_empty(),
		"the ceiling below has the same holes, the top one none")
	var well := HouseDoc.stair_well(doc, sid)
	_ok(well.size() == 1 and _near_bool(_area(well[0]), 3.34, 1e-3), "stair_well gives the opening")


func _near_bool(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol


func _test_deck_and_soffit() -> void:
	var doc := _house(2)
	_ok(HouseDoc.deck_polys(doc, 0).is_empty() and HouseDoc.soffit_polys(doc, 0).is_empty(),
		"same loops: no deck, no soffit")
	_ok(HouseDoc.deck_polys(doc, 1).is_empty(), "the top storey has no deck")
	var plan1 := HouseDoc.storey(doc, 1)
	for nid: String in HousePlan.outer_nodes(plan1):
		var p := HousePlan.pos(plan1, nid)
		if p.x > 5.0:
			HousePlan.move_node(plan1, nid, p + Vector2(-2.0, 0.0))
	var deck := HouseDoc.deck_polys(doc, 0)
	_ok(deck.size() == 1 and _near_bool(_area(deck[0]), 2.0 * 8.0, 1e-3), "a 2 m setback leaves a 2 x 8 deck")
	_ok(HouseDoc.soffit_polys(doc, 0).is_empty(), "and no soffit")
	var d2 := _house(2)
	var p1 := HouseDoc.storey(d2, 1)
	for nid: String in HousePlan.outer_nodes(p1):
		var p := HousePlan.pos(p1, nid)
		if p.x > 5.0:
			HousePlan.move_node(p1, nid, p + Vector2(1.5, 0.0))
	var soffit := HouseDoc.soffit_polys(d2, 0)
	_ok(soffit.size() == 1 and _near_bool(_area(soffit[0]), 1.5 * 8.0, 1e-3), "a 1.5 m overhang is a 1.5 x 8 soffit")
	_ok(HouseDoc.deck_polys(d2, 0).is_empty(), "with no deck")


func _test_stairs_in_doc() -> void:
	var doc := _house(3)
	_ok(HouseDoc.add_stair(doc, 2, {}) == "" and HouseDoc.add_stair(doc, -1, {}) == "", "no stair from the top or below the ground")
	var a := HouseDoc.add_stair(doc, 0, {"at": Vector2(1.5, 2.0)})
	var b := HouseDoc.add_stair(doc, 1, {"shape": "spiral", "at": [5.0, 4.0], "turn": "right"})
	_ok(a != b and a != "" and b != "", "two stairs with their own ids")
	var path := HouseDoc.stair_path(doc, a)
	_near((path[0] as Vector3).y, 0.0, 1e-5, "the first stair's path starts at the ground floor")
	_near((path[path.size() - 1] as Vector3).y, 2.7, 1e-5, "and ends at the floor above")
	var path_b := HouseDoc.stair_path(doc, b)
	_near((path_b[0] as Vector3).y, 2.7, 1e-5, "the second stair starts on storey 2 (2.7 m)")
	_near((path_b[path_b.size() - 1] as Vector3).y, 5.4, 1e-5, "and reaches 5.4 m")
	_ok(HouseDoc.stair_footprint(doc, b).size() == 1, "a spiral's footprint is its circle")
	_ok(HouseDoc.remove_stair(doc, a) and not HouseDoc.remove_stair(doc, a), "a stair can be removed once")
	_ok(HouseDoc.stair(doc, a).is_empty() and not HouseDoc.stair(doc, b).is_empty(), "and only that one")


func _test_checks() -> void:
	var clean := _house(2)
	HouseDoc.add_stair(clean, 0, {"at": Vector2(1.5, 2.0)})
	_ok(HouseDoc.check(clean).is_empty(), "a plain two-storey house with a stair has no problems (%s)" % str(_messages(clean)))
	# A wall in the way of the top step.
	var wall := _house(2)
	HouseDoc.add_stair(wall, 0, {"at": Vector2(1.5, 2.0)})
	HousePlan.add_wall(HouseDoc.storey(wall, 1), Vector2(5.4, 0.1), Vector2(5.4, 7.9))
	_ok(_has_msg(wall, "the top lands on a wall") == 1, "a wall over the top step is reported once")
	var other := _messages(wall)
	_ok(other.size() == 1 and other[0] == "Stair 1 (storey 1 to 2): the top lands on a wall.",
		"in plain words (%s)" % str(other))
	# A stair that starts off the floor.
	var off := _house(2)
	HouseDoc.add_stair(off, 0, {"at": Vector2(9.5, 2.0)})
	_ok(_has_msg(off, "starts outside the floor it stands on") == 1, "a stair off the floor")
	_ok(_has_msg(off, "stairwell reaches outside the floor above") == 1, "and its stairwell")
	_ok(_has_msg(off, "the top steps off the edge") == 1, "and its top")
	# The bottom against a wall.
	var low := _house(2)
	HouseDoc.add_stair(low, 0, {"at": Vector2(2.0, 2.0)})
	HousePlan.add_wall(HouseDoc.storey(low, 0), Vector2(1.75, 0.1), Vector2(1.75, 7.9))
	_ok(_has_msg(low, "the bottom starts at a wall") == 1, "a wall where the stair begins")
	# Hand-made trouble on one storey: each message appears once.
	var bad := _house(1)
	var plan := HouseDoc.storey(bad, 0)
	var n1 := HousePlan._add_node(plan, Vector2(5, 0.1))
	var n2 := HousePlan._add_node(plan, Vector2(5, 7.9))
	HousePlan._make_wall(plan, n1, n2, {"t": 0.12})
	var top := _wall_at(plan, Vector2(2, 0.1))
	for spec: Array in [[4.5, 1.0], [4.8, 1.0], [0.0, 1.0], [9.9, 1.0]]:
		var oid := HousePlan._new_id(plan, "o")
		plan["openings"][oid] = HousePlan._opening_filled({"wall": top, "at": spec[0], "w": spec[1], "type": "door"})
	HousePlan.tag_room(plan, Vector2(50, 50), "Nowhere")
	HousePlan.tag_room(plan, Vector2(60, 60), "Neither")
	for loop_pts: Array in [[Vector2(2, 2), Vector2(2.4, 2), Vector2(2.4, 2.4), Vector2(2, 2.4)]]:
		for i in 4:
			HousePlan.add_wall(plan, loop_pts[i], loop_pts[(i + 1) % 4])
	var texts := _messages(bad)
	var seen := {}
	var dup := false
	for t: String in texts:
		if seen.has(t):
			dup = true
		seen[t] = true
	_ok(not dup, "no message twice (%d messages)" % texts.size())
	_ok(_has_msg(bad, "2 room names are not inside any room") == 1, "two loose names: one message")
	_ok(_has_msg(bad, "doors or windows run off their walls") == 1, "openings off their walls: one message")
	_ok(_has_msg(bad, "doors or windows overlap each other") == 1, "overlapping openings: one message")
	_ok(_has_msg(bad, "a wall meets the middle of a door or window") == 1, "a wall meeting an opening")
	_ok(_has_msg(bad, "walls cross without being joined") == 1, "walls that cross without a join")
	_ok(_has_msg(bad, "too small to be a room") == 1, "and the closed shape too small to be a room")
	var ids_ok := false
	for m: Dictionary in HouseDoc.check(bad):
		if str(m["text"]).contains("overlap"):
			ids_ok = (m["ids"] as Array).size() >= 2
	_ok(ids_ok, "a message carries the ids it is about")


func _test_normalize_and_json() -> void:
	var spike := {"v": 1, "seq": 2, "nodes": {"n1": [0, 0], "n2": [4, 0], "n3": [4, 4], "n4": [0, 4]},
		"walls": {"w1": {"a": "n1", "b": "n2", "t": 0.2, "h": 2.7}, "w2": {"a": "n2", "b": "n3", "t": 0.2, "h": 2.7},
			"w3": {"a": "n3", "b": "n4", "t": 0.2, "h": 2.7}, "w4": {"a": "n4", "b": "n1", "t": 0.2, "h": 2.7}},
		"tags": [{"name": "Den", "type": "", "at": [2, 2]}]}
	var doc := HouseDoc.normalize({"storeys": [spike], "stairs": [{"storey": 4, "shape": "u"}, {"storey": 0}]})
	_ok(HouseDoc.count(doc) == 1 and int(doc["v"]) == 1, "a spike storey loads as a one-storey house")
	_ok((doc["stairs"] as Array).is_empty(), "and stairs on missing storeys are dropped")
	_ok(HouseDoc.storey(doc, 0)["openings"] is Dictionary and str(HouseDoc.storey(doc, 0)["tags"][0]["id"]) != "", "with its keys filled")
	_ok(HouseDoc.normalize({}).get("storeys").size() == 1, "an empty doc gets a storey")
	# The whole doc through JSON.
	var house := _house(2)
	var sid := HouseDoc.add_stair(house, 0, {"shape": "wrap", "at": Vector2(1.5, 2.0), "turn": "right"})
	HousePlan.add_void(HouseDoc.storey(house, 1), _poly([Vector2(6, 5), Vector2(8, 5), Vector2(8, 7), Vector2(6, 7)]))
	var back: Variant = JSON.parse_string(JSON.stringify(house))
	_ok(back is Dictionary, "a house survives JSON")
	HouseDoc.normalize(back)
	_ok(HouseDoc.stair_solved(back, sid)["top"].distance_to(HouseDoc.stair_solved(house, sid)["top"]) < 1e-6,
		"with its stair")
	_ok(HouseDoc.voids(back, 1).size() == HouseDoc.voids(house, 1).size(), "and its voids")
	_near(_area(HouseDoc.footprint(back)), 80.0, 1e-3, "and its footprint")
	var s1: String = JSON.stringify(HouseDoc.check(house))
	_ok(s1 == JSON.stringify(HouseDoc.check(back)), "and its checks")


func _test_features_footprint() -> void:
	var cottage := BuildingPresets.cottage()
	_ok(not cottage.has("footprint"), "a preset has no footprint key")
	var fp := BuildingFeatures.footprint_of(cottage)
	_ok(fp == _poly([Vector2(-4, -3), Vector2(4, -3), Vector2(4, 3), Vector2(-4, 3)]), "the cottage is 8 x 6 about its centre")
	var sizes := {}
	for b: Dictionary in BuildingPresets.builtins():
		var spec: Dictionary = b["spec"]
		var wing := str(spec.get("wing", "none"))
		var want := 4 if wing == "none" else (6 if wing == "l" else 8)
		sizes[str(b["id"])] = BuildingFeatures.footprint_of(spec).size() == want
	_ok(not sizes.values().has(false), "every preset keeps the corner count its wing gives (%s)" % str(sizes))
	var with := cottage.duplicate(true)
	with["footprint"] = [[0, 0], [5, 0], [5, 5]]
	_ok(BuildingFeatures.footprint_of(with).size() == 3 and BuildingFeatures.footprint_of(with)[1] == Vector2(5, 0),
		"a footprint key wins")
	with["footprint"] = [[0, 0], [5, 0]]
	_ok(BuildingFeatures.footprint_of(with).size() == 4, "but fewer than 3 points is ignored")
	with["footprint"] = _poly([Vector2(0, 0), Vector2(2, 0), Vector2(2, 2)])
	_ok(BuildingFeatures.footprint_of(with).size() == 3, "a packed one works too")


func _test_sync() -> void:
	var cottage := BuildingPresets.cottage()
	var old_fp := BuildingFeatures.footprint_of(cottage)
	var doc := HouseDoc.from_footprint(old_fp, 2)
	var res := HouseSync.import_elements(cottage, doc)
	_ok(int(res["added"]) == 5 and int(res["skipped"]) == 0, "the cottage's door and four windows go into the plan (%s)" % str(res))
	var spec := HouseSync.apply_plan(cottage, doc)
	_ok(not cottage.has("plan") and not cottage.has("footprint"), "apply_plan leaves its input alone")
	_ok(HouseSync.has_plan(spec) and not HouseSync.has_plan(cottage), "has_plan")
	var fp := BuildingFeatures.footprint_of(spec)
	_ok(fp.size() == 4 and absf(_area(fp) - 48.0) < 1e-3, "the footprint is the plan's outside face (48 m²)")
	_near(float(spec["width_m"]), 8.0, 1e-3, "width 8")
	_near(float(spec["depth_m"]), 6.0, 1e-3, "depth 6")
	_near(float(spec["wall_top_m"]), 5.7, 1e-9, "walls 5.7 m over two storeys")
	_near(float(spec["height_m"]), 5.7 + 3.0 * tan(deg_to_rad(35.0)), 0.02, "plus the roof's rise (35 degrees over a 3 m run)")
	_ok(str(spec["wing"]) == "none", "no wing")
	# Every old element is where it was.
	var kept := 0
	var derived := 0
	var moved_ok := true
	var old_anchor: Array = []
	for e: Dictionary in cottage["elements"]:
		var a := old_fp[int(e["edge"])]
		var b := old_fp[(int(e["edge"]) + 1) % 4]
		old_anchor.append([str(e["type"]), a + (b - a).normalized() * float(e["u_m"])])
	for e: Dictionary in spec["elements"]:
		var a := fp[int(e["edge"])]
		var b := fp[(int(e["edge"]) + 1) % 4]
		var q := a + (b - a).normalized() * float(e["u_m"])
		var found := false
		for o: Array in old_anchor:
			if str(o[0]) == str(e["type"]) and (o[1] as Vector2).distance_to(q) < 1e-3:
				found = true
		moved_ok = moved_ok and found
		if bool(e.get("from_plan", false)):
			derived += 1
		else:
			kept += 1
	_ok(derived == 5 and kept == 3, "5 door / window elements from the plan, porch, steps and light kept (%d, %d)" % [derived, kept])
	_ok(moved_ok, "each at the world spot it had")
	_ok(str(spec["elements"][3]["id"]).begins_with("hx_0_"), "plan elements are named hx_<storey>_<opening>")
	# JSON safe.
	var back: Variant = JSON.parse_string(JSON.stringify(spec))
	_ok(back is Dictionary and BuildingFeatures.footprint_of(back).size() == 4, "the spec survives JSON")
	# Remapping a porch when a corner is added.
	var rect := _poly([Vector2(0, 0), Vector2(10, 0), Vector2(10, 6), Vector2(0, 6)])
	var porch := [{"type": "porch", "edge": 0, "u_m": 7.0, "w_m": 3.0, "depth_m": 1.5}]
	var split_south := _poly([Vector2(0, 0), Vector2(5, 0), Vector2(10, 0), Vector2(10, 6), Vector2(0, 6)])
	var m1 := HouseSync.remap_edge_elements(rect, split_south, porch)
	_ok(int(m1[0]["edge"]) == 1 and absf(float(m1[0]["u_m"]) - 2.0) < 1e-6, "a corner added on its facade: edge 1, 2 m along")
	var split_east := _poly([Vector2(0, 0), Vector2(10, 0), Vector2(10, 3), Vector2(10, 6), Vector2(0, 6)])
	var m2 := HouseSync.remap_edge_elements(rect, split_east, porch)
	_ok(int(m2[0]["edge"]) == 0 and absf(float(m2[0]["u_m"]) - 7.0) < 1e-6, "one added on another side leaves it")
	var small := _poly([Vector2(0, 0), Vector2(4, 0), Vector2(4, 6), Vector2(0, 6)])
	var m3 := HouseSync.remap_edge_elements(rect, small, porch)
	_ok(float(m3[0]["u_m"]) <= 4.0 - 1.5 - 0.5 + 1e-6, "a shorter facade clamps it (%.2f)" % float(m3[0]["u_m"]))
	_ok(int(porch[0]["edge"]) == 0 and float(porch[0]["u_m"]) == 7.0, "the input is not changed")
	# Exterior elements on an L house, one per storey, none for inside doors.
	var l := _poly([Vector2(0, 0), Vector2(10, 0), Vector2(10, 4), Vector2(4, 4), Vector2(4, 9), Vector2(0, 9)])
	var ld := HouseDoc.from_footprint(l, 2)
	var p0 := HouseDoc.storey(ld, 0)
	_open_at(p0, Vector2(7, 3.9), 1.2, {"type": "window"})
	_open_at(p0, Vector2(2, 0.1), 0.9, {"type": "door"})
	HousePlan.add_wall(p0, Vector2(0.1, 6), Vector2(3.9, 6))
	_open_at(p0, Vector2(2, 6), 0.8, {"type": "door"})
	_open_at(HouseDoc.storey(ld, 1), Vector2(7, 3.9), 1.2, {"type": "window"})
	var ls := HouseSync.apply_plan({}, ld)
	var els: Array = ls["elements"]
	_ok(els.size() == 3, "a ground window and door and an upper window: 3 elements, the inside door none (%d)" % els.size())
	var lfp := BuildingFeatures.footprint_of(ls)
	var win_ok := false
	var up_ok := false
	for e: Dictionary in els:
		var a := lfp[int(e["edge"])]
		var b := lfp[(int(e["edge"]) + 1) % lfp.size()]
		var q := a + (b - a).normalized() * float(e["u_m"])
		if str(e["type"]) == "window" and q.distance_to(Vector2(7, 4)) < 1e-3:
			if absf(float(e["v_m"]) - 0.9) < 1e-9:
				win_ok = true
			if absf(float(e["v_m"]) - 3.6) < 1e-9:
				up_ok = true
	_ok(win_ok, "the ground window is on the footprint edge z = 4, 3 m from its corner, sill 0.9")
	_ok(up_ok, "and the upper one has its sill over the first floor (2.7 + 0.9)")
	var emp := HouseSync.exterior_elements({})
	_ok(emp.is_empty(), "no plan, no elements")
	# look keys on a window opening reach its facade element; none are added otherwise
	var bare := true
	for e: Dictionary in els:
		bare = bare and not e.has("grid") and not e.has("bay_m")
	var el := {"type": "window"}
	HouseSync.copy_look({"type": "window", "grid": "colonial", "bay_m": 0.3, "garage_look": "x"}, el)
	var del := {"type": "door"}
	HouseSync.copy_look({"type": "door", "grid": "colonial"}, del)
	_ok(bare and str(el.get("grid", "")) == "colonial" and is_equal_approx(float(el.get("bay_m", 0.0)), 0.3) and el.size() == 3 and del.size() == 1,
		"a window's grid and bay reach its element; a plain opening adds no keys, a door none")


## Phase 0 of F-057: the plan's door and window styles are the facade's.
func _test_styles() -> void:
	var door_ok := true
	for st: String in BuildingFeatures.DOOR_STYLES:
		door_ok = door_ok and HouseSync._style_for("door", st) == st
	_ok(door_ok, "every listed door style goes to the facade unchanged")
	var win_ok := true
	for st: String in BuildingFeatures.WINDOW_STYLES:
		win_ok = win_ok and HouseSync._style_for("window", st) == st
	_ok(win_ok, "every listed window style goes to the facade unchanged")
	_ok(HouseSync._style_for("door", "trapdoor") == "single", "an unknown door style falls back to single")
	_ok(HouseSync._style_for("window", "bay") == "double_hung", "an unknown window style falls back to double hung")
	var doc := HouseDoc.from_footprint(_poly(RECT), 1)
	var p0 := HouseDoc.storey(doc, 0)
	_open_at(p0, Vector2(2, 0.1), 0.9, {"type": "door", "style": "pocket"})
	_open_at(p0, Vector2(5, 0.1), 1.0, {"type": "window", "style": "casement"})
	_open_at(p0, Vector2(2, 7.9), 1.0, {"type": "window", "style": "fixed"})
	_open_at(p0, Vector2(6, 7.9), 1.0, {"type": "window", "style": "slider"})
	var els := HouseSync.apply_plan({}, doc)["elements"] as Array
	var styles := {}
	for e: Dictionary in els:
		styles[str(e["style"])] = true
	_ok(styles.has("pocket"), "a pocket door stays pocket in the exterior elements")
	_ok(styles.has("casement"), "a casement window stays casement")
	_ok(styles.has("fixed"), "a fixed window stays fixed")
	_ok(styles.has("slider"), "a slider window stays slider")


func _test_roof_pieces() -> void:
	# A roof piece's region is cut out of a setback's deck.
	var doc := _house(2)
	var plan1 := HouseDoc.storey(doc, 1)
	for nid: String in HousePlan.outer_nodes(plan1):
		var p := HousePlan.pos(plan1, nid)
		if p.x > 5.0:
			HousePlan.move_node(plan1, nid, p + Vector2(-4.0, 0.0))
	var deck := HouseDoc.deck_polys(doc, 0)
	var cover := [PackedVector2Array([Vector2(6, -1), Vector2(10.5, -1), Vector2(10.5, 5), Vector2(6, 5)])]
	var cut := HouseDoc.deck_polys(doc, 0, cover)
	var cut_area := 0.0
	for d: PackedVector2Array in cut:
		cut_area += _area(d)
	_ok(not deck.is_empty() and cut_area < _area(deck[0]) - 10.0, "a roof piece's region is cut out of the deck")
	# apply_plan keeps the pieces that stand on the house and sets the height from the highest ridge.
	var cottage := BuildingPresets.cottage()
	var d1 := HouseDoc.from_footprint(BuildingFeatures.footprint_of(cottage), 1)
	var spec := cottage.duplicate(true)
	spec["roof_pieces"] = [
		{"id": "rp1", "a": [-2, 0], "b": [2, 0], "w": [3, 3], "pitch": [30, 30]},
		{"id": "rp2", "a": [60, 60], "b": [64, 60], "w": [3, 3], "pitch": [30, 30]}]
	var out := HouseSync.apply_plan(spec, d1)
	_ok((out["roof_pieces"] as Array).size() == 1 and str(out["roof_pieces"][0]["id"]) == "rp1",
		"a piece standing off the house is dropped")
	_near(float(out["height_m"]), float(out["wall_top_m"]) + 3.0 * tan(deg_to_rad(30.0)), 0.02,
		"the height is the wall top plus the highest ridge")


## A garage is part of the saved plan: it survives normalize and JSON, with its door.
func _test_garage_doc() -> void:
	var doc := _house(1)
	var bb := HouseGeo.bounds(HouseDoc.footprint(doc))
	var gid := HouseGarage.add_at(doc, Vector2(bb.get_center().x, bb.end.y + 2.0), 20.0 * HouseGarage.FT, 22.0 * HouseGarage.FT)
	_ok(gid != "", "a garage is added to a plan")
	var back: Variant = JSON.parse_string(JSON.stringify(doc))
	_ok(back is Dictionary, "the plan with a garage is JSON")
	var d2 := HouseDoc.normalize(back as Dictionary)
	var g2 := HouseOutdoor.find(d2, gid)
	_ok(not g2.is_empty() and str(g2["kind"]) == "garage" and bool(g2["attached"]), "the garage and its attachment survive a save")
	_near(float(g2["door_w"]), 16.0 * HouseGarage.FT, 0.001, "and its 16 ft door")
	_ok(str(g2["link"]) != "" and (HouseDoc.storey(d2, 0)["openings"] as Dictionary).has(str(g2["link"])), "and the shared door in the wall")
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), doc)
	var moved: Dictionary = (spec["plan"] as Dictionary).duplicate(true)
	_ok(HouseGarage.garages(moved).size() == 1, "the placed record carries the garage (it moves and packs with the house)")
	HouseOutdoor.remove(d2, gid)
	_ok(not HouseOutdoor.has_any(d2) and not (HouseDoc.storey(d2, 0)["openings"] as Dictionary).has(str(g2["link"])), "deleting it takes the door and the object out")
