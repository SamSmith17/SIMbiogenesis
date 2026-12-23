extends SceneTree

## Offline checks for rooms as spaces and furniture in a house (F-043 Phase 6):
## which room types make which spaces, a stand-on point inside L and U rooms,
## a storey's frames and their round trip through PlacedPropHosts, fixtures
## placed by plan point, the back-to-wall snap, door swings and the furniture
## checks, and the module catalog.
## Run:
##   Godot --headless --path . --script core/house/house_rooms_selftest.gd

const EXPECTED_CHECKS := 104

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_types()
	_test_room_points()
	_test_frames()
	_test_fixtures()
	_test_back_snap()
	_test_checks()
	_test_modules()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_rooms_selftest: %d passed, %d failed" % [_pass, _fail])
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


func _poly(pts: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(p)
	return out


## A 10 x 8 house (x 0..10, z 0..8), 0.2 m outer walls on the footprint, a
## partition at x = 5 with a door at z = 6.5 that swings into the west room.
func _house() -> Dictionary:
	var doc := HouseDoc.from_footprint(_poly([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(5, 0.1), Vector2(5, 7.9), {"t": 0.12})
	var wid := ""
	for w: String in plan["walls"]:
		var a := HousePlan.pos(plan, str(plan["walls"][w]["a"]))
		var b := HousePlan.pos(plan, str(plan["walls"][w]["b"]))
		if absf(a.x - 5.0) < 0.2 and absf(b.x - 5.0) < 0.2:
			wid = w
	var oid := HousePlan.add_opening(plan, wid, 6.0, 0.9, {"type": "door", "swing": "l"})
	if oid != "":
		plan["openings"][oid]["flip"] = false
	HousePlan.tag_room(plan, Vector2(2.5, 2.0), "Kitchen", "kitchen")
	HousePlan.tag_room(plan, Vector2(7.5, 2.0), "Living", "living")
	return HouseDoc.normalize(doc)


func _test_types() -> void:
	_ok(HouseRooms.has_space("kitchen") and str(HouseRooms.space_defs("kitchen")[0]["space_type"]) == "kitchen", "a kitchen is a kitchen space")
	_ok(str(HouseRooms.space_defs("dining")[0]["space_type"]) == "dining", "a dining room is a dining space")
	var bath: Array = HouseRooms.space_defs("bathroom")
	_ok(bath.size() == 2 and str(bath[0]["space_type"]) == "restroom" and str(bath[1]["space_type"]) == "shower",
		"a bathroom is a toilet and a shower")
	_ok(str(HouseRooms.space_defs("bedroom")[0]["space_type"]) == "sleep", "a bedroom is somewhere to sleep")
	for ty in ["kitchen", "dining", "bathroom", "bedroom"]:
		for d: Dictionary in HouseRooms.space_defs(ty):
			_ok(SpaceTypes.is_valid(str(d["space_type"])), "%s: %s is a real space type" % [ty, str(d["space_type"])])
	for ty in ["living", "hall", "garage", "utility", "office", "storage", "workshop", "power", "server", "other", ""]:
		_ok(not HouseRooms.has_space(ty) and not HouseRooms.wants_prop(ty), "%s makes no space and no prop" % ty)
	_ok(not HouseRooms.has_space("laundry") and HouseRooms.wants_prop("laundry") and HouseRooms.fixture_type("laundry") == "laundry",
		"laundry holds fixtures but is no space")
	_ok(HouseRooms.fixture_type("kitchen") == "kitchen" and HouseRooms.fixture_type("dining") == "dining" and HouseRooms.fixture_type("bedroom") == "",
		"which rooms take which fixture rows")
	_ok(HouseRooms.spec_type("bathroom") == "restroom" and HouseRooms.spec_type("kitchen") == "kitchen", "a room's prop spec type")
	_ok(HouseRooms.storey_of_key(HouseRooms.key_of(2, "t7")) == 2 and HouseRooms.tag_of_key(HouseRooms.key_of(2, "t7")) == "t7", "a room key splits back into storey and tag")
	var doc := _house()
	var sr := HouseRooms.space_rooms(doc)
	_ok(sr.size() == 1 and str(sr[0]["type"]) == "kitchen", "only the kitchen of kitchen + living has a prop")
	_ok(HouseRooms.rooms(doc).size() == 2, "both named rooms are listed")


func _test_room_points() -> void:
	# An L: 8 x 8 with the top right 4 x 4 cut away.
	var l_poly := _poly([Vector2(0, 0), Vector2(4, 0), Vector2(4, 4), Vector2(8, 4), Vector2(8, 8), Vector2(0, 8)])
	var ldoc := HouseDoc.from_footprint(l_poly, 1)
	HousePlan.tag_room(HouseDoc.storey(ldoc, 0), Vector2(1, 1), "Den", "dining")
	var lr := HouseRooms.rooms(ldoc)
	_ok(lr.size() == 1 and Geometry2D.is_point_in_polygon(lr[0]["point"], lr[0]["poly"]), "the L room's point is inside it")
	# A U: the centroid sits in the notch.
	var u_poly := _poly([Vector2(0, 0), Vector2(9, 0), Vector2(9, 8), Vector2(6, 8), Vector2(6, 3), Vector2(3, 3), Vector2(3, 8), Vector2(0, 8)])
	var udoc := HouseDoc.from_footprint(u_poly, 1)
	HousePlan.tag_room(HouseDoc.storey(udoc, 0), Vector2(1, 1), "Hall", "kitchen")
	var ur := HouseRooms.rooms(udoc)
	_ok(ur.size() == 1 and Geometry2D.is_point_in_polygon(ur[0]["point"], ur[0]["poly"]), "the U room's point is inside it")
	var doc := _house()
	var kr: Dictionary = HouseRooms.rooms(doc)[0]
	_ok(Geometry2D.is_point_in_polygon(kr["point"], kr["poly"]) and float(kr["area"]) > 15.0, "the rectangle's point is inside it")


func _test_frames() -> void:
	var doc := _house()
	HouseDoc.copy_up(doc, 0)
	var f0 := HouseRooms.local_frame(doc, 0, Vector2(3, 2), 30.0)
	var f1 := HouseRooms.local_frame(doc, 1, Vector2(3, 2), 30.0)
	_near(f0.origin.y, 0.0, 1e-6, "storey 1 stands at y 0")
	_near(f1.origin.y, HouseDoc.level_h(doc, 0), 1e-6, "storey 2 stands one level up")
	_near(f1.origin.x, 3.0, 1e-6, "the plan x is the frame's x")
	_near(f1.origin.z, 2.0, 1e-6, "the plan z is the frame's z")
	var up := HouseRooms.local_frame(doc, 0, Vector2(3, 2), 0.0, 1.1)
	_near(up.origin.y, 1.1, 1e-6, "a wall unit is raised")
	_ok(HouseRooms.storey_at_y(doc, f1.origin.y) == 1 and HouseRooms.storey_at_y(doc, f1.origin.y + 1.1) == 1 and HouseRooms.storey_at_y(doc, 1.1) == 0,
		"a height belongs to its storey")
	# A house turned and moved: the child's frame round-trips through PlacedPropHosts.
	var host := Transform3D(Basis.from_euler(Vector3(0, deg_to_rad(37.0), 0)), Vector3(120.0, 14.5, -64.0))
	var loc := PlacedPropHosts.xf_to_array(f1)
	var child := PlacedPropHosts.carried(host, loc)
	var back: Array = PlacedPropHosts.local_of(host, child)
	var worst := 0.0
	for i in 12:
		worst = maxf(worst, absf(float(back[i]) - float(loc[i])))
	_ok(worst < 1e-4, "the local frame round-trips through local_of / carried (%.6f)" % worst)
	var pose := HouseRooms.plan_pose(PlacedPropHosts.xf_from_array(back))
	_near((pose["p"] as Vector2).x, 3.0, 1e-3, "the plan point survives")
	_near(float(pose["yaw"]), 30.0, 0.05, "the yaw survives")
	_near(float(pose["y"]), HouseDoc.level_h(doc, 0), 1e-3, "the height survives")
	# World: the child stands where the house frame puts a plan point.
	var want := host * Vector3(3, HouseDoc.level_h(doc, 0), 2)
	_near(child.origin.distance_to(want), 0.0, 1e-4, "the child stands at host x local")
	# A moved house carries it the same distance.
	var host2 := Transform3D(host.basis, host.origin + Vector3(5, 0, 0))
	var child2 := PlacedPropHosts.carried(host2, loc)
	_near(child2.origin.x - child.origin.x, 5.0, 1e-4, "moving the house 5 m moves the child 5 m")


func _test_fixtures() -> void:
	var origin := Vector2(2.5, 2.0)
	var spec := SpaceDesign.normalize({"type": "kitchen", "shell": "host"})
	var got := HouseRooms.add_fixture_at(spec, "counter_prep", origin, Vector2(3.4, 1.0), 90.0)
	_ok(str(got["id"]) != "" and (got["spec"]["fixtures"] as Array).size() == 1, "a counter is added to the room's spec")
	var item := HouseRooms.fixture_item("0:t1", "p1", origin, 0, (got["spec"]["fixtures"] as Array)[0])
	_near((item["centre"] as Vector2).x, 3.4, 1e-4, "the counter stands where it was put (x)")
	_near((item["centre"] as Vector2).y, 1.0, 1e-4, "the counter stands where it was put (z)")
	_near(float(item["yaw"]), 90.0, 1e-4, "and turned that way")
	_ok(item["size"] == Vector2(1.5, 0.6) and str(item["label"]) == "Prep counter", "its footprint and name are the catalog's")
	var moved := HouseRooms.move_fixture_to(got["spec"], str(got["id"]), origin, Vector2(2.0, 3.0), 0.0)
	var item2 := HouseRooms.fixture_item("0:t1", "p1", origin, 0, (moved["fixtures"] as Array)[0])
	_near((item2["centre"] as Vector2).distance_to(Vector2(2.0, 3.0)), 0.0, 1e-4, "a moved fixture stands at its new point")
	var fr := HouseRooms.add_fixture_at(spec, "fridge", origin, Vector2(1.0, 1.0), 180.0)
	var fitem := HouseRooms.fixture_item("0:t1", "p1", origin, 0, (fr["spec"]["fixtures"] as Array)[0])
	_near((fitem["centre"] as Vector2).distance_to(Vector2(1.0, 1.0)), 0.0, 1e-4, "a fridge (not a cook's counter) stands at its point")
	var bad := HouseRooms.add_fixture_at(spec, "no_such_thing", origin, Vector2.ZERO, 0.0)
	_ok(str(bad["id"]) == "", "an unknown fixture adds nothing")
	var pts := HouseRooms.item_poly(Vector2(3, 3), Vector2(2.0, 1.0), 0.0)
	_near(absf(HouseRooms._area(pts)), 2.0, 1e-6, "an item's footprint has its width x depth")
	var pts2 := HouseRooms.item_poly(Vector2(3, 3), Vector2(2.0, 1.0), 90.0)
	_near(absf(HouseRooms._area(pts2)), 2.0, 1e-6, "turned, it keeps its area")
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in pts2:
		lo = lo.min(p)
		hi = hi.max(p)
	_near(hi.x - lo.x, 1.0, 1e-5, "turned a quarter, the width runs along z")


func _test_back_snap() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	var size := Vector2(1.0, 0.6)
	var back := Vector2(0, -1)
	# Near the west wall: its inner face is at x = 0.2 (a 0.2 m wall on the footprint).
	var fw: Dictionary = HouseRooms.nearest_face(plan, Vector2(1.0, 4.0), Vector2(1.0, 4.0), 1.0)
	_near((fw["q"] as Vector2).x, 0.2, 1e-4, "the west wall's inside face is at x 0.2")
	var s := HouseRooms.back_snap(plan, Vector2(0.6, 4.0), size, 0.0, back)
	_ok(bool(s["snapped"]), "an item near a wall snaps")
	_near(float(s["yaw_deg"]), 90.0, 0.01, "its back is turned to the west wall")
	_near((s["centre"] as Vector2).x, 0.2 + 0.3 + 0.002, 0.002, "and rests on the face")
	_near((s["centre"] as Vector2).y, 4.0, 1e-4, "it keeps its place along the wall")
	var n := HouseRooms.back_snap(plan, Vector2(2.5, 4.0), size, 0.0, back)
	_ok(not bool(n["snapped"]) and (n["centre"] as Vector2) == Vector2(2.5, 4.0), "an item in the middle of the room stays")
	# Near the north wall (z = 0.2): the back faces -z, which is yaw 0 already.
	var nth := HouseRooms.back_snap(plan, Vector2(2.0, 0.55), size, 0.0, back)
	_ok(bool(nth["snapped"]) and absf(float(nth["yaw_deg"])) < 0.01, "against the north wall it faces the room (yaw 0)")
	_near((nth["centre"] as Vector2).y, 0.2 + 0.3 + 0.002, 0.002, "and stands against it")
	# Without turning: the item keeps its yaw and is only slid onto the face.
	var keep := HouseRooms.back_snap(plan, Vector2(0.45, 4.0), size, 90.0, back, 0.35, false)
	_ok(bool(keep["snapped"]) and absf(float(keep["yaw_deg"]) - 90.0) < 0.01, "a kept yaw stays")
	_near((keep["centre"] as Vector2).x, 0.2 + 0.3 + 0.002, 0.003, "and the item is slid onto the face")
	# A serving table's back is +Z.
	var serve := HouseRooms.back_snap(plan, Vector2(0.6, 4.0), size, 0.0, HouseRooms.back_local("serve_table"))
	_near(float(serve["yaw_deg"]), -90.0, 0.01, "a serving table turns its other side to the wall")
	# The partition has two faces; an item in the east room snaps to its own side.
	var east := HouseRooms.back_snap(plan, Vector2(5.5, 3.0), size, 0.0, back)
	_ok(bool(east["snapped"]) and (east["centre"] as Vector2).x > 5.06, "in the east room it leans on the partition's east face")
	var west := HouseRooms.back_snap(plan, Vector2(4.5, 3.0), size, 0.0, back)
	_ok(bool(west["snapped"]) and (west["centre"] as Vector2).x < 4.94, "in the west room on its west face")
	_near(HouseRooms.wall_gap(plan, Vector2(0.5, 4.0), size, 90.0, back), 0.0, 0.01, "a wall unit with its back on the wall has no gap")
	_ok(HouseRooms.wall_gap(plan, Vector2(2.5, 4.0), size, 0.0, back) > 1.0, "one in the middle has a big gap")
	# Moved by hand (slide_clear): the yaw is kept, walls are never entered.
	_ok(HouseRooms.slide_clear(plan, Vector2(2.5, 4.0), size, 30.0) == Vector2(2.5, 4.0), "in the open it stays where it is put")
	_near(HouseRooms.slide_clear(plan, Vector2(0.3, 4.0), size, 0.0).x, 0.2 + 0.5 + 0.002, 0.002, "pushed into a wall it stops at the face")
	_near(HouseRooms.slide_clear(plan, Vector2(0.76, 4.0), size, 0.0).x, 0.2 + 0.5 + 0.002, 0.002, "a small gap closes")
	var corner := HouseRooms.slide_clear(plan, Vector2(0.3, 0.3), size, 0.0)
	_ok(absf(corner.x - 0.702) < 0.003 and absf(corner.y - 0.502) < 0.003, "a corner stops it both ways")
	_ok(HouseRooms.slide_clear(plan, Vector2(5.3, 3.0), size, 0.0).x > 5.5, "a partition pushes it back to the side it is on")
	_near(HouseRooms.slide_clear(plan, Vector2(0.3, 4.0), size, 90.0).x, 0.2 + 0.3 + 0.002, 0.002, "turned, its short side meets the wall")


func _test_checks() -> void:
	var doc := _house()
	var origin := Vector2(2.5, 2.0)
	var size := Vector2(0.5, 0.5)
	var specs := {}
	# A chair at the door: the door is on the partition at z 6.0, swinging west.
	var chair := {"uid": "c1", "kind": "fixture", "label": "Chair", "storey": 0, "centre": Vector2(4.5, 6.0),
		"size": size, "yaw": 0.0, "back": Vector2(0, -1), "wall": false}
	var swings := HouseRooms.swing_zones(HouseDoc.storey(doc, 0))
	_ok(swings.size() == 1, "one door, one swing zone")
	var found := HouseRooms.checks(doc, [chair], specs)
	var texts: Array = []
	for c: Dictionary in found:
		texts.append(str(c["text"]))
	_ok(texts.has("Chair is in the way of a door."), "a chair in the door's swing is flagged")
	var clear := chair.duplicate()
	clear["centre"] = Vector2(1.0, 6.0)
	_ok(not _has(HouseRooms.checks(doc, [clear], specs), "door"), "a chair away from the door is not")
	var out := chair.duplicate()
	out["centre"] = Vector2(14.0, 3.0)
	_ok(_has(HouseRooms.checks(doc, [out], specs), "outside every room"), "a chair outside the house is flagged")
	var unit := {"uid": "w1", "kind": "module", "label": "Inverter", "storey": 0, "centre": Vector2(2.5, 4.0),
		"size": Vector2(0.6, 0.35), "yaw": 0.0, "back": Vector2(0, -1), "wall": true}
	_ok(_has(HouseRooms.checks(doc, [unit], specs), "hangs on nothing"), "a wall unit in the middle of the room is flagged")
	var hung := unit.duplicate()
	hung["centre"] = Vector2(2.5, 0.2 + 0.175)
	_ok(not _has(HouseRooms.checks(doc, [hung], specs), "hangs on nothing"), "one on the wall is not")
	var counter := {"uid": "k1", "kind": "fixture", "label": "Prep counter", "storey": 0, "centre": Vector2(2.5, 0.4),
		"size": Vector2(1.5, 0.6), "yaw": 0.0, "back": Vector2(0, -1), "wall": false}
	var plain := HouseRooms.checks(doc, [counter], specs)
	_ok(not _has(plain, "door") and not _has(plain, "outside"), "a counter on the north wall has no furniture complaint")
	# The kitchen with no counter says what will not run.
	_ok(_has(plain, "Kitchen: No"), "a kitchen with no stove or counter says so")
	var full := SpaceDesign.normalize({"type": "kitchen", "shell": "host"})
	for cat in ["counter_store", "counter_prep", "stove", "sink", "serve_table"]:
		full = HouseRooms.add_fixture_at(full, cat, origin, origin + Vector2(float(["counter_store", "counter_prep", "stove", "sink", "serve_table"].find(cat)), 0), 0.0)["spec"]
	var good := HouseRooms.checks(doc, [], {str(HouseRooms.space_rooms(doc)[0]["key"]): full})
	_ok(not _has(good, "Kitchen: No"), "a kitchen with every station has no kitchen complaint")
	# A room of another type has no kitchen complaint.
	var kdoc := _house()
	var living_only := HouseDoc.from_footprint(_poly([Vector2(0, 0), Vector2(6, 0), Vector2(6, 5), Vector2(0, 5)]), 1)
	HousePlan.tag_room(HouseDoc.storey(living_only, 0), Vector2(3, 2), "Lounge", "living")
	_ok(HouseRooms.checks(living_only, [], {}).is_empty() and kdoc.size() > 0, "a living room has nothing to complain about")
	# The second storey's items are checked on that storey's plan.
	var two := _house()
	HouseDoc.copy_up(two, 0)
	var up := chair.duplicate()
	up["storey"] = 1
	up["centre"] = Vector2(4.5, 6.0)
	_ok(_has(HouseRooms.checks(two, [up], specs), "door"), "an upstairs chair at an upstairs door is flagged too")


func _has(found: Array, word: String) -> bool:
	for c: Dictionary in found:
		if str(c["text"]).find(word) >= 0:
			return true
	return false


func _test_modules() -> void:
	_ok(HouseModuleCatalog.ROWS.size() == 5, "five equipment rows")
	for id in ["battery_bank", "controller", "net_cabinet", "water_heater"]:
		var r := HouseModuleCatalog.row(id)
		_ok(not r.is_empty() and HouseModuleCatalog.size_of(id).x > 0.2, "%s has a row and a footprint" % id)
	_ok(bool(HouseModuleCatalog.row("controller").get("wall", false)) and not bool(HouseModuleCatalog.row("battery_bank").get("wall", true)),
		"the inverter hangs on a wall, the bank stands")
	_near(float(HouseModuleCatalog.row("controller")["mount_y"]), SpaceDesign.WALL_MOUNT_Y, 1e-6, "it hangs where the Spaces designer hangs one")
	var flats := HouseModuleCatalog.flat_rows()
	_ok(flats.size() == 6, "six flat-pack pieces")
	var bed := HouseModuleCatalog.row("flat_daybed")
	_ok(not bed.is_empty() and HouseModuleCatalog.size_of("flat_daybed").x > 1.5, "the daybed is a real size (%s)" % str(HouseModuleCatalog.size_of("flat_daybed")))
	_ok(HouseModuleCatalog.record_extra("battery_bank").has("battery_bank_spec"), "a battery bank row carries its spec")
	_ok(HouseModuleCatalog.record_extra("controller").has("controller_spec"), "an inverter row carries its spec")
	_ok(HouseModuleCatalog.record_extra("net_cabinet").has("net_cabinet_spec"), "a cabinet row carries its spec")
	var wh: Dictionary = HouseModuleCatalog.record_extra("water_heater")
	_ok(wh.has("space_spec") and ((wh["space_spec"] as Dictionary)["fixtures"] as Array).size() == 1, "the water heater is one fixture")
	_ok(HouseModuleCatalog.record_extra("flat_daybed").has("flatpack_spec"), "a daybed carries its flat-pack design")
	_ok(HouseModuleCatalog.row("nothing").is_empty() and HouseModuleCatalog.record_extra("nothing").is_empty(), "an unknown row is empty")
	_ok(SpaceFixtureCatalog.row("water_heater").get("look", "") == "heater" and SpaceFixtureCatalog.watts("water_heater") == 4500.0, "the heater fixture is 4500 W")
	var buckets := {}
	SpaceRoomBuilder.draw_fixture(buckets, {"catalog": "water_heater", "x": 0.0, "z": 0.0, "yaw_deg": 0.0})
	_ok(not buckets.is_empty(), "the water heater is drawn")
	var fb := {}
	SpaceRoomBuilder.draw_fixture(fb, {"catalog": "furnace", "x": 0.0, "z": 0.0, "yaw_deg": 0.0})
	_ok(not fb.is_empty() and str(HouseModuleCatalog.row("furnace").get("fixture", "")) == "furnace", "the furnace is a module and is drawn")
	_ok(HouseModuleCatalog.ids().size() == 11 + HomeFurniture.ROWS.size(), "every module id in all")
	var sample := item_back_checks()
	_ok(sample, "an item's back is -Z unless it is served from the front")


func item_back_checks() -> bool:
	return HouseRooms.back_local("counter_prep") == Vector2(0, -1) and HouseRooms.back_local("serve_table") == Vector2(0, 1) \
		and HouseRooms.back_local("fridge") == Vector2(0, -1)
