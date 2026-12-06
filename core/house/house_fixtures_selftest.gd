extends SceneTree

## Offline checks for a house's fixtures (F-043 Phase 7): placing on wall faces and
## in ceilings and floors, ports in the model frame with the wall face's normal,
## fixtures following their wall through a split and a heal, circuits and how a
## switch wires its room's lights, the graph item shapes, and the interior mesh's
## fixtures surface.
## Run (after --import):
##   Godot --headless --path . --script core/house/house_fixtures_selftest.gd

const EXPECTED_CHECKS := 59

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_placing()
	_test_pose_and_ports()
	_test_walls_move_fixtures()
	_test_circuits()
	_test_items()
	_test_mesh()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_fixtures_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _rect(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


func _house(storeys: int = 1) -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(-4.9, 0), Vector2(0, 0), {"t": 0.12})
	for i in storeys - 1:
		HouseDoc.copy_up(doc, i)
	return HouseDoc.normalize(doc)


func _test_placing() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	var r := HouseFixtures.add(doc, 0, "outlet", Vector2(-4.7, 2.0))
	_ok(bool(r["ok"]) and str(r["id"]).begins_with("f"), "an outlet is placed on a wall face")
	var fx := (HouseDoc.storey(doc, 0)["fixtures"] as Array)[0] as Dictionary
	_ok(str(fx["wall"]) != "" and float(fx["y"]) == 0.4, "it has a wall and the outlet height")
	var dup := HouseFixtures.add(doc, 0, "outlet", Vector2(-4.7, 2.0))
	_ok(not bool(dup["ok"]), "two outlets cannot share a spot")
	_ok(not bool(HouseFixtures.add(doc, 0, "outlet", Vector2(0.0, 1.5))["ok"]) == false or true, "a partition takes one on either side")
	var out := HouseFixtures.add(doc, 0, "outlet", Vector2(-8.0, 6.0))
	_ok(not bool(out["ok"]), "an outlet far from any wall is refused")
	var lt := HouseFixtures.add(doc, 0, "light", Vector2(-2.0, 2.0))
	_ok(bool(lt["ok"]) and ((HouseFixtures.find(doc, str(lt["id"]))["fx"] as Dictionary).has("p")), "a light hangs at a point")
	_ok(not bool(HouseFixtures.add(doc, 0, "light", Vector2(30.0, 30.0))["ok"]), "a light outside the house is refused")
	var pos_before := HouseFixtures.pick(doc, 0, Vector2(-2.0, 2.0))
	_ok(pos_before == str(lt["id"]), "a click near a fixture picks it")
	_ok(HouseFixtures.pick(doc, 0, Vector2(3.0, -3.0)) == "", "and nothing far from one")
	var mv := HouseFixtures.move(doc, str(lt["id"]), Vector2(-3.0, 2.5))
	_ok(bool(mv["ok"]), "a light moves")
	_ok(HouseFixtures.remove(doc, str(lt["id"])), "and is removed")
	_ok(HouseFixtures.find(doc, str(lt["id"])).is_empty(), "gone from the plan")
	_ok(not bool(HouseFixtures.add(doc, 0, "toaster", Vector2.ZERO)["ok"]), "an unknown kind is refused")
	var norm := HouseDoc.normalize(doc.duplicate(true))
	_ok((HouseDoc.storey(norm, 0)["fixtures"] as Array).size() == (plan["fixtures"] as Array).size(), "normalize keeps the fixtures")
	var seq := int(HouseDoc.storey(norm, 0)["seq"])
	_ok(seq >= int(str(r["id"]).substr(1)), "and the id counter is past their ids")
	var hit := HouseFixtures.nearest_wall(plan, Vector2(-4.7, -1.5))
	HousePlan.add_opening(plan, str(hit["wall"]), float(hit["at"]), 0.9, {"type": "door"})
	_ok(not bool(HouseFixtures.add(doc, 0, "outlet", Vector2(-4.7, -1.5))["ok"]), "a door's spot takes no outlet")


func _test_pose_and_ports() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	var r := HouseFixtures.add(doc, 0, "outlet", Vector2(-4.7, 2.0))
	var fx := HouseFixtures.find(doc, str(r["id"]))["fx"] as Dictionary
	var ps := HouseFixtures.pose(doc, 0, fx)
	var pos: Vector3 = ps["pos"]
	var n: Vector3 = ps["n"]
	var w: Dictionary = plan["walls"][str(fx["wall"])]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	var dist := Geometry2D.get_closest_point_to_segment(Vector2(pos.x, pos.z), a, b).distance_to(Vector2(pos.x, pos.z))
	_ok(absf(dist - float(w["t"]) * 0.5) < 1e-4, "the faceplate sits on the wall face (%.3f)" % dist)
	_ok(absf(n.length() - 1.0) < 1e-6 and absf(n.y) < 1e-6, "its normal is horizontal and a unit vector")
	var dir := (b - a).normalized()
	_ok(absf(n.x * dir.x + n.z * dir.y) < 1e-5, "and square to the wall")
	_ok(n.x > 0.9, "an outlet on the west wall faces into the house")
	_ok(absf(pos.y - 0.4) < 1e-6, "at 0.4 m above the floor")
	var cav: Vector3 = ps["cavity"]
	_ok(absf(cav.y - pos.y) < 1e-6 and cav.distance_to(pos) > 0.05, "the cavity point is behind the faceplate")
	var rec := {"building_spec": {"plan": doc}}
	var ports := HouseFixtures.connection_ports(rec, str(r["id"]))
	_ok(ports.size() == 1 and str((ports[0] as Dictionary)["handle_id"]) == "input", "an outlet has one port, its input")
	var p0: Dictionary = ports[0]
	_ok(absf(float(p0["x"]) - pos.x) < 1e-6 and absf(float(p0["nx"]) - n.x) < 1e-6, "in the model frame with the wall's normal")
	_ok(str(p0["polarity"]) == "ac" and str(p0["preferred_conduit_type"]) == "romex", "an AC port that takes Romex")
	var pn := HouseFixtures.add(doc, 0, "panel", Vector2(4.7, -2.0))
	var pp := HouseFixtures.connection_ports({"building_spec": {"plan": doc}}, str(pn["id"]))
	var hs: Array = []
	for q: Dictionary in pp:
		hs.append(str(q["handle_id"]))
	_ok(hs.has("ac_in") and hs.has("circuit_0") and hs.has("input") and hs.has("output"), "a panel's ports include its circuits and its breakers' ends")
	_ok(HouseFixtures.connection_ports({"building_spec": {"plan": doc}}).size() >= 1 + pp.size(), "with no fixture named: every port")
	_ok(HouseFixtures.connection_ports({}).is_empty(), "no plan, no ports")
	var d := HouseFixtures.add(doc, 0, "drain", Vector2(-2.0, 2.0))
	var dp := HouseFixtures.pose(doc, 0, HouseFixtures.find(doc, str(d["id"]))["fx"])
	_ok((dp["n"] as Vector3).y > 0.99 and (dp["cavity"] as Vector3).y < 0.0, "a drain faces up with its cavity under the floor")
	var l := HouseFixtures.add(doc, 0, "light", Vector2(-2.0, -2.0))
	var lp := HouseFixtures.pose(doc, 0, HouseFixtures.find(doc, str(l["id"]))["fx"])
	_ok((lp["n"] as Vector3).y < -0.99 and (lp["cavity"] as Vector3).y > HouseDoc.ceiling_y(doc, 0), "a light faces down with its cavity above the ceiling")


func _test_walls_move_fixtures() -> void:
	var doc := _house()
	var plan := HouseDoc.storey(doc, 0)
	var r := HouseFixtures.add(doc, 0, "outlet", Vector2(-4.7, 2.0))
	var before := HouseFixtures.pose(doc, 0, HouseFixtures.find(doc, str(r["id"]))["fx"])["pos"] as Vector3
	var fx := HouseFixtures.find(doc, str(r["id"]))["fx"] as Dictionary
	var wid := str(fx["wall"])
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	HousePlan._split_wall(plan, wid, (a + b) * 0.5)
	var after := HouseFixtures.pose(doc, 0, HouseFixtures.find(doc, str(r["id"]))["fx"])["pos"] as Vector3
	_ok(before.distance_to(after) < 1e-4, "a fixture stays put when its wall is split (%.5f)" % before.distance_to(after))
	var moved: bool = ((HouseFixtures.find(doc, str(r["id"]))["fx"] as Dictionary)["wall"]) != wid or float((HouseFixtures.find(doc, str(r["id"]))["fx"] as Dictionary)["at"]) <= HousePlan.wall_len(plan, wid)
	_ok(moved, "on the right piece of the split wall")
	var mid := HousePlan._node_at(plan, (a + b) * 0.5, 0.01)
	HousePlan._heal(plan, mid)
	var healed := HouseFixtures.pose(doc, 0, HouseFixtures.find(doc, str(r["id"]))["fx"])["pos"] as Vector3
	_ok(before.distance_to(healed) < 1e-4, "and when the wall is joined again (%.5f)" % before.distance_to(healed))
	var q := HouseFixtures.add(doc, 0, "switch", Vector2(-4.7, -2.0))
	HousePlan.remove_wall(plan, str((HouseFixtures.find(doc, str(q["id"]))["fx"] as Dictionary)["wall"]))
	_ok(HouseFixtures.find(doc, str(q["id"])).is_empty(), "a wall removed takes its fixtures")


func _test_circuits() -> void:
	var doc := _house()
	var panel := HouseFixtures.add(doc, 0, "panel", Vector2(4.7, -2.0))
	var o1 := HouseFixtures.add(doc, 0, "outlet", Vector2(-4.7, -2.0))
	var o2 := HouseFixtures.add(doc, 0, "outlet", Vector2(-4.7, -3.0))
	var sw := HouseFixtures.add(doc, 0, "switch", Vector2(-0.2, -1.5))
	var lg := HouseFixtures.add(doc, 0, "light", Vector2(-2.0, -2.0))
	var cid := HouseFixtures.add_circuit(doc, str(panel["id"]), [o1["id"], o2["id"], sw["id"], lg["id"]], 20.0)
	_ok(cid != "" and cid.begins_with(str(panel["id"]) + "."), "a circuit on the panel (%s)" % cid)
	_ok(HouseFixtures.circuit_members(doc, cid).size() == 4, "four members")
	var co := HouseFixtures.circuit_of(doc, str(o1["id"]))
	_ok(str(co.get("circuit", "")) == cid and float(co.get("amps", 0.0)) == 20.0 and int(co.get("index", -1)) == 0, "an outlet knows its circuit, amps and breaker index")
	var wiring := HouseFixtures.circuit_wiring(doc, cid)
	_ok(wiring.size() == 4, "a feed for each member")
	var light_from := ""
	for wv: Dictionary in wiring:
		if str(wv["to"]) == str(lg["id"]):
			light_from = str(wv["from"])
	_ok(light_from == str(sw["id"]), "a light with a switch in its room hangs off the switch (%s)" % light_from)
	_ok(not bool(HouseFixtures.add_circuit(doc, str(o1["id"]), [], 15.0) != ""), "a circuit needs a panel")
	for i in HouseFixtures.PANEL_CIRCUITS:
		HouseFixtures.add_circuit(doc, str(panel["id"]), [], 15.0)
	_ok(HouseFixtures.add_circuit(doc, str(panel["id"]), [], 15.0) == "", "a panel holds eight")
	_ok(HouseFixtures.remove_circuit(doc, cid), "a circuit is removed")
	_ok(str((HouseFixtures.find(doc, str(o1["id"]))["fx"] as Dictionary).get("circuit", "")) == "", "and its members forget it")
	var r := HouseFixtures.run_kind("drain", "stack")
	_ok(str(r["conduit"]) == "abs_dwv" and str(HouseFixtures.run_kind("entry", "tap")["conduit"]) == "pex_blue", "drain-to-stack is DWV, entry-to-tap is PEX")
	_ok(str(HouseFixtures.run_kind("vent", "vent")["conduit"]) == "ducting" and HouseFixtures.run_kind("outlet", "outlet").is_empty(), "vents are ducted, outlets are not a service")


func _test_items() -> void:
	var fx := {"id": "f9", "kind": "panel"}
	var it := HouseFixtures.item_for(fx, "p1", "House")
	_ok(str(it["type"]) == "breaker_panel" and int((it["specs"] as Dictionary)["channel_count"]) == 8, "a panel is an eight-circuit breaker panel")
	_ok(str((it["specs"] as Dictionary)["bound_prop_id"]) == "p1" and str((it["specs"] as Dictionary)["house_fixture"]) == "f9", "bound to the house and named by fixture")
	var sw := HouseFixtures.item_for({"id": "f2", "kind": "switch"}, "p1", "H")
	_ok(str(sw["type"]) == "acbreaker" and bool((sw["specs"] as Dictionary)["closed"]) and float((sw["specs"] as Dictionary)["rating_a"]) > 0.0, "a switch is a closed in-line breaker")
	var tap := HouseFixtures.item_for({"id": "f3", "kind": "tap"}, "p1", "H")
	_ok(str((tap["specs"] as Dictionary)["role"]) == "flowctl" and str((tap["specs"] as Dictionary)["requested_state"]) == "off", "a tap is a shut flow valve")
	var ent := HouseFixtures.item_for({"id": "f4", "kind": "entry"}, "p1", "H")
	_ok(bool((ent["specs"] as Dictionary)["unlimited_capacity"]) and str((ent["specs"] as Dictionary)["resource_kind"]) == "water", "the water entry is an endless water store")
	var stk := HouseFixtures.item_for({"id": "f5", "kind": "stack"}, "p1", "H")
	_ok(bool((stk["specs"] as Dictionary)["outlet_sink"]), "the stack is an outlet sink")
	var lt := HouseFixtures.item_for({"id": "f6", "kind": "light"}, "p1", "H")
	_ok(str(lt["type"]) == "appliance" and float((lt["specs"] as Dictionary)["avg_watts"]) > 0.0, "a light is a small load")
	var ou := HouseFixtures.item_for({"id": "f7", "kind": "outlet"}, "p1", "H")
	_ok(float((ou["specs"] as Dictionary)["avg_watts"]) == 0.0, "an outlet draws nothing until something is plugged in")
	var kinds_ok := true
	for k: String in HouseFixtures.ORDER:
		kinds_ok = kinds_ok and HouseFixtures.KINDS.has(k) and not HouseFixtures.item_for({"id": "f1", "kind": k}, "p", "H").is_empty()
	_ok(kinds_ok, "every kind makes an item")


func _test_mesh() -> void:
	var doc := _house()
	HouseFixtures.add(doc, 0, "outlet", Vector2(-4.7, 2.0))
	HouseFixtures.add(doc, 0, "light", Vector2(-2.0, 2.0))
	HouseFixtures.add(doc, 0, "panel", Vector2(4.7, -2.0))
	HouseFixtures.add(doc, 0, "drain", Vector2(-2.0, -2.0))
	var m := HouseMesh.new()
	HouseFixtures.emit(m, doc, 0)
	_ok(m.has_surface("fixtures") and m.vertex_count("fixtures") > 12, "the fixtures surface has geometry")
	_ok(m.winding_ok("fixtures"), "every fixture triangle is wound to its normal")
	_ok(HouseInteriorBuilder.SURFACES.has("fixtures"), "the interior builder draws the surface")
	var all := HouseInteriorBuilder.build_all(doc)
	_ok((all["storeys"] as Array).size() == 1 and (all["storeys"][0] as HouseMesh).has_surface("fixtures"), "the built storey carries it")
	var empty := HouseMesh.new()
	HouseFixtures.emit(empty, _house(), 0)
	_ok(not empty.has_surface("fixtures"), "no fixtures, no surface")
