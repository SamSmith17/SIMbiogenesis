extends SceneTree

## Offline checks for HouseDrop (F-057 phase 8): where a dragged palette card lands, whether it may go
## there and why not, the one-click room fix and the free spot a plain click picks. Run (after --import):
##   Godot --headless --path . --script core/house/house_drop_selftest.gd

const EXPECTED_CHECKS := 51

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_picks()
	_test_aim()
	_test_verdicts()
	_test_make_room()
	_test_free_spots()
	_test_services()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_drop_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _poly(pts: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(p)
	return out


## 10 x 8 house, a partition at x = 5: a kitchen (west), a living room (east) and, on a second plan, an
## unnamed room. Walls 0.2 m on the footprint.
func _house(name_rooms: bool = true) -> Dictionary:
	var doc := HouseDoc.from_footprint(_poly([Vector2(0, 0), Vector2(10, 0), Vector2(10, 8), Vector2(0, 8)]), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(5, 0.1), Vector2(5, 7.9), {"t": 0.12})
	if name_rooms:
		HousePlan.tag_room(plan, Vector2(2.5, 2.0), "Kitchen", "kitchen")
		HousePlan.tag_room(plan, Vector2(7.5, 2.0), "Living", "living")
	return HouseDoc.normalize(doc)


func _test_picks() -> void:
	_ok(HouseDrop.kind_of("module:flat_daybed") == "module" and HouseDrop.id_of("module:flat_daybed") == "flat_daybed", "a module pick parses")
	_ok(HouseDrop.valid_pick("module:battery_bank") and HouseDrop.valid_pick("svc:outlet"), "known cards are valid")
	_ok(not HouseDrop.valid_pick("module:nothing") and not HouseDrop.valid_pick("junk"), "unknown cards are not")
	var fx := ""
	for r: Dictionary in SpaceFixtureCatalog.rows_for("kitchen"):
		fx = str(r["id"])
		break
	_ok(fx != "" and HouseDrop.valid_pick("fixture:%s" % fx), "a kitchen fixture is a valid card")
	_ok(HouseDrop.room_type_for("fixture:%s" % fx) == "kitchen", "a kitchen fixture asks for a kitchen")
	_ok(HouseDrop.room_type_for("module:battery_bank") == "", "a module asks for no room type")
	_ok(HouseDrop.is_body("module:battery_bank") and not HouseDrop.is_body("svc:outlet"), "furniture has a body, an outlet has not")
	_ok(HouseDrop.is_wall_unit("module:controller") and not HouseDrop.is_wall_unit("module:battery_bank"), "the inverter hangs on a wall")
	_ok(HouseDrop.size_of("module:battery_bank").is_equal_approx(HouseModuleCatalog.size_of("battery_bank")), "size comes from the catalog")
	_ok(not HouseDrop.label_of("svc:outlet").is_empty(), "a card has a label")


func _test_aim() -> void:
	var doc := _house()
	var a := HouseDrop.aim(doc, "module:battery_bank", Vector2(2.0, 0.6), 0.0, 0)
	_ok(bool(a["snapped"]), "a piece near a wall leans its back on it")
	var gap := HouseRooms.wall_gap(HouseDoc.storey(doc, 0), a["centre"], a["size"], float(a["yaw_deg"]), a["back"])
	_ok(gap < 0.02, "its back touches the wall face (gap %.3f)" % gap)
	var f := HouseDrop.aim(doc, "module:battery_bank", Vector2(2.0, 0.6), 0.0, 0, true)
	_ok(not bool(f["snapped"]) and (f["centre"] as Vector2).is_equal_approx(Vector2(2.0, 0.6)), "free (Alt) keeps the point")
	var mid := HouseDrop.aim(doc, "module:battery_bank", Vector2(2.5, 4.0), 90.0, 0)
	_ok(not bool(mid["snapped"]) and absf(float(mid["yaw_deg"]) - 90.0) < 0.01, "away from walls the turn is kept")
	var o := HouseDrop.aim(doc, "svc:outlet", Vector2(2.0, 0.6), 30.0, 0)
	_ok((o["centre"] as Vector2).is_equal_approx(Vector2(2.0, 0.6)), "an outlet keeps the point")


func _test_verdicts() -> void:
	var doc := _house()
	var fx := ""
	for r: Dictionary in SpaceFixtureCatalog.rows_for("kitchen"):
		fx = "fixture:%s" % str(r["id"])
		break
	var in_kitchen := HouseDrop.aim(doc, fx, Vector2(2.5, 4.0), 0.0, 0)
	var v := HouseDrop.verdict(doc, fx, in_kitchen, 0)
	_ok(bool(v["ok"]), "a kitchen fixture goes in the kitchen")
	var in_living := HouseDrop.aim(doc, fx, Vector2(7.5, 4.0), 0.0, 0)
	var v2 := HouseDrop.verdict(doc, fx, in_living, 0)
	_ok(bool(v2["ok"]) and str(v2["make_type"]) == "", "in the living room it is taken too: a room's kind is no gate")
	_ok(str(v2["reason"]) == "", "with no complaint: %s" % str(v2["reason"]))
	_ok(not HouseDrop.fixable(v2), "so there is nothing to fix")
	var out := HouseDrop.aim(doc, fx, Vector2(20.0, 20.0), 0.0, 0)
	var v3 := HouseDrop.verdict(doc, fx, out, 0)
	_ok(not bool(v3["ok"]) and not HouseDrop.fixable(v3) and str(v3["reason"]).find("inside a room") >= 0, "outside the house it is refused with no fix")
	var m_in := HouseDrop.verdict(doc, "module:battery_bank", HouseDrop.aim(doc, "module:battery_bank", Vector2(7.5, 4.0), 0.0, 0), 0)
	_ok(bool(m_in["ok"]), "equipment goes in any room")
	var m_out := HouseDrop.verdict(doc, "module:battery_bank", HouseDrop.aim(doc, "module:battery_bank", Vector2(-3.0, 4.0), 0.0, 0), 0)
	_ok(not bool(m_out["ok"]) and str(m_out["reason"]).find("inside the house") >= 0, "equipment outside the house is refused")
	var bare := _house(false)
	var vb := HouseDrop.verdict(bare, fx, HouseDrop.aim(bare, fx, Vector2(2.5, 4.0), 0.0, 0), 0)
	_ok(bool(vb["ok"]), "an unnamed room takes it too")
	var dine := ""
	for r: Dictionary in SpaceFixtureCatalog.rows_for("dining"):
		dine = "fixture:%s" % str(r["id"])
		break
	var vd := HouseDrop.verdict(doc, dine, HouseDrop.aim(doc, dine, Vector2(2.5, 4.0), 0.0, 0), 0)
	_ok(bool(vd["ok"]), "a chair may stand in a kitchen")
	var frow := HouseModuleCatalog.row(HouseModuleCatalog.fixture_module_id("fridge"))
	_ok(str(frow.get("fixture", "")) == "fridge" and str(frow.get("model_id", "")) == "space_room", "a fridge has a row as a piece of its own")
	var fex: Dictionary = HouseModuleCatalog.record_extra("fx_stove").get("space_spec", {})
	var fbody := SpaceFixtureCatalog.body_centre((fex.get("fixtures", [{}]) as Array)[0] as Dictionary)
	_ok(fbody.length() < 0.001, "a loose stove's body stands at its own point (%.3f)" % fbody.length())


func _test_make_room() -> void:
	var doc := _house(false)
	var plan := HouseDoc.storey(doc, 0)
	_ok(HouseDrop.make_room_type(plan, Vector2(2.5, 4.0), "kitchen"), "an unnamed room can be made a kitchen")
	var r := HousePlan.room_at(plan, Vector2(2.5, 4.0))
	_ok(str(r["type"]) == "kitchen" and str(r["name"]) == "Kitchen", "it is a kitchen named Kitchen")
	var doc2 := _house()
	var p2 := HouseDoc.storey(doc2, 0)
	_ok(HouseDrop.make_room_type(p2, Vector2(7.5, 4.0), "dining"), "a named room changes type")
	var r2 := HousePlan.room_at(p2, Vector2(7.5, 4.0))
	_ok(str(r2["type"]) == "dining" and str(r2["name"]) == "Living", "its name stays (%s)" % str(r2["name"]))
	_ok(not HouseDrop.make_room_type(p2, Vector2(50, 50), "kitchen"), "nothing outside a room")
	_ok(not HouseDrop.make_room_type(p2, Vector2(7.5, 4.0), ""), "no type, no change")
	var n_tags := (p2["tags"] as Array).size()
	HouseDrop.make_room_type(p2, Vector2(7.5, 4.0), "laundry")
	_ok((p2["tags"] as Array).size() == n_tags, "a retype adds no second tag")


func _test_free_spots() -> void:
	var doc := _house()
	var s := HouseDrop.free_spot(doc, "module:battery_bank", 0, Vector2(2.5, 4.0), [])
	_ok(bool(s["ok"]), "a free spot is found for a battery bank")
	var poly := HouseRooms.item_poly(s["centre"], HouseDrop.size_of("module:battery_bank"), float(s["yaw_deg"]))
	var room := HousePlan.room_at(HouseDoc.storey(doc, 0), Vector2(2.5, 4.0))
	var inside := true
	for q: Vector2 in poly:
		inside = inside and Geometry2D.is_point_in_polygon(q, room["net"])
	_ok(inside, "it stands wholly inside the room in view")
	# a second one does not overlap the first
	var item := {"centre": s["centre"], "size": HouseDrop.size_of("module:battery_bank"), "yaw": float(s["yaw_deg"]), "storey": 0}
	var s2 := HouseDrop.free_spot(doc, "module:battery_bank", 0, Vector2(2.5, 4.0), [item])
	_ok(bool(s2["ok"]), "a second spot is found")
	var p2 := HouseRooms.item_poly(s2["centre"], HouseDrop.size_of("module:battery_bank"), float(s2["yaw_deg"]))
	_ok(Geometry2D.intersect_polygons(poly, p2).is_empty(), "the second does not overlap the first")
	var fx := ""
	for r: Dictionary in SpaceFixtureCatalog.rows_for("kitchen"):
		fx = "fixture:%s" % str(r["id"])
		break
	var k := HouseDrop.free_spot(doc, fx, 0, Vector2(7.5, 4.0), [])
	_ok(bool(k["ok"]), "a kitchen fixture clicked with the living room in view goes to the kitchen")
	_ok((k["centre"] as Vector2).x < 5.0, "... which is the west room (x %.2f)" % (k["centre"] as Vector2).x)
	var bare := _house(false)
	var kb := HouseDrop.free_spot(bare, fx, 0, Vector2(2.5, 4.0), [])
	_ok(bool(kb["ok"]), "with no kitchen the click still finds it a free spot")
	var crowd: Array = []
	var filled := false
	for i in 80:
		var sp := HouseDrop.free_spot(doc, "module:battery_bank", 0, Vector2(2.5, 4.0), crowd, "")
		if not bool(sp["ok"]):
			filled = true
			break
		crowd.append({"centre": sp["centre"], "size": HouseDrop.size_of("module:battery_bank"), "yaw": float(sp["yaw_deg"]), "storey": 0})
	_ok(filled and crowd.size() >= 4, "rooms fill up and then say so (%d placed)" % crowd.size())
	var empty_plan := HouseDoc.from_footprint(_poly([Vector2(0, 0), Vector2(4, 0), Vector2(4, 4), Vector2(0, 4)]), 1)
	var plan := HouseDoc.storey(empty_plan, 0)
	plan["walls"] = {}
	var nr := HouseDrop.free_spot(empty_plan, "module:battery_bank", 0, Vector2(2, 2), [])
	_ok(not bool(nr["ok"]) and str(nr["reason"]) != "", "with no room there is a reason")


func _test_services() -> void:
	var doc := _house()
	var a := HouseDrop.aim(doc, "svc:outlet", Vector2(2.0, 0.3), 0.0, 0)
	var v := HouseDrop.verdict(doc, "svc:outlet", a, 0)
	_ok(bool(v["ok"]), "an outlet by a wall is fine (%s)" % str(v["reason"]))
	var far := HouseDrop.verdict(doc, "svc:outlet", HouseDrop.aim(doc, "svc:outlet", Vector2(2.5, 4.0), 0.0, 0), 0)
	_ok(not bool(far["ok"]) and str(far["reason"]).find("wall") >= 0, "an outlet in the middle of a room is refused: %s" % str(far["reason"]))
	var before := (HouseDoc.storey(doc, 0)["fixtures"] as Array).size()
	HouseFixtures.check(doc, 0, "outlet", Vector2(2.0, 0.3))
	_ok((HouseDoc.storey(doc, 0)["fixtures"] as Array).size() == before, "the check puts nothing in the plan")
	var sp := HouseDrop.free_spot(doc, "svc:outlet", 0, Vector2(2.5, 4.0), [])
	_ok(bool(sp["ok"]), "a click on the outlet card finds a wall spot")
	var r := HouseFixtures.add(doc, 0, "outlet", sp["centre"])
	_ok(bool(r["ok"]), "and the real add agrees")
	var light := HouseDrop.verdict(doc, "svc:light", HouseDrop.aim(doc, "svc:light", Vector2(2.5, 4.0), 0.0, 0), 0)
	_ok(bool(light["ok"]), "a light goes anywhere inside")
	var lo := HouseDrop.verdict(doc, "svc:light", HouseDrop.aim(doc, "svc:light", Vector2(30.0, 4.0), 0.0, 0), 0)
	_ok(not bool(lo["ok"]), "a light outside the house is refused")
	var again := HouseDrop.verdict(doc, "svc:outlet", HouseDrop.aim(doc, "svc:outlet", sp["centre"], 0.0, 0), 0)
	_ok(not bool(again["ok"]), "the same spot twice is refused (%s)" % str(again["reason"]))
	var second := HouseDrop.free_spot(doc, "svc:outlet", 0, Vector2(2.5, 4.0), [])
	_ok(bool(second["ok"]) and not (second["centre"] as Vector2).is_equal_approx(sp["centre"]), "the next click finds another spot")
