extends SceneTree

## A house's own power on the graph (F-061 P4a; offline): with its service on a house's
## group is a power island of kind "house", the site's inverter reaches none of its loads,
## and its timeline decides which of them have power. With the service off nothing
## changes. Vehicle islands keep their own rule.
##   Godot --headless --path . --script system_graph/graph_house_power_selftest.gd

const EXPECTED_CHECKS := 22
const GraphModelScript := preload("res://system_graph/data/graph_model.gd")
var _n := 0
var _bad := 0


func _ok(c: bool, what: String) -> void:
	_n += 1
	if not c:
		_bad += 1
		print("  FAIL: ", what)


func _initialize() -> void:
	_test_island_and_reach()
	_test_timeline_on_the_graph()
	_test_vehicle_unchanged()
	if _n != EXPECTED_CHECKS:
		_bad += 1
		print("  FAIL: ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("GRAPH HOUSE POWER SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _bad == 0 else "FAIL", _n, _bad])
	quit(0 if _bad == 0 else 1)


func _house_doc() -> Dictionary:
	var poly := PackedVector2Array([Vector2(-5, -4), Vector2(5, -4), Vector2(5, 4), Vector2(-5, 4)])
	var d := HouseDoc.from_footprint(poly, 1)
	var plan := HouseDoc.storey(d, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_opening(plan, "w%d" % int(str(HouseFixtures.nearest_wall(plan, Vector2(0, -2.0))["wall"]).substr(1)),
		1.9, 0.9, {"type": "door"})
	HousePlan.tag_room(plan, Vector2(-2.5, 1.0), "Living", "living")
	HousePlan.tag_room(plan, Vector2(2.5, 0.0), "Kitchen", "kitchen")
	d = HouseDoc.normalize(d)
	var thing := func(uid: String, need: String, c: Vector2) -> Dictionary:
		return {"uid": uid, "id": uid, "kind": "fixture", "label": need, "storey": 0, "centre": c,
			"size": Vector2(0.7, 0.65), "height": 0.9, "yaw": 0.0, "back": Vector2(0, -1), "wall": true,
			"room_key": "", "room_prop": "", "catalog": need}
	var items := [thing.call("fridge", "fridge", Vector2(1.0, -3.5)), thing.call("washer", "washer", Vector2(3.0, -3.5))]
	return HouseAutowire.plan(d, items, {"foundation": "stem"})["doc"]


## The site at root (panel, controller, battery) and a house group whose AC in is wired to
## the site's controller; every house load switched on.
func _world(service_on: bool) -> Dictionary:
	var m = GraphModelScript.new()
	m.add_item({"id": "c1", "type": "controller", "x": 0.0, "y": 0.0, "specs": {"max_voc": 480.0}})
	m.add_item({"id": "b1", "type": "battery", "x": 0.0, "y": 200.0, "specs": {"kwh": 20.8, "voltage": 51.2, "soc": 0.5}})
	var doc := _house_doc()
	var svc := HouseBackupParts.of(doc)
	svc["on"] = service_on
	HouseBackupParts.write(doc, svc)
	var r: Dictionary = HouseServices._sync(m, "house_1", doc, "House")
	var gid := str(r["group"])
	var scope := str(m.get_item(gid).get("child_scope_id", ""))
	m.add_connection({"polarity": "ac", "scope_id": "root", "source_item_id": "c1", "source_handle_id": "acOutput",
		"target_item_id": gid, "target_handle_id": "ac_in"})
	var loads := 0
	for it_v: Variant in m.get_items_in_scope(scope):
		var it: Dictionary = it_v
		if GraphAcLoad.LOAD_TYPES.has(str(it.get("type", ""))) and _has_ac_wire(m, str(it["id"])):
			var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
			sp["requested_state"] = "on"
			sp["current_state"] = "on"
			if float(sp.get("avg_watts", 0.0)) <= 0.0:
				sp["avg_watts"] = 100.0
			m.update_item(str(it["id"]), {"specs": sp})
			loads += 1
	return {"m": m, "doc": doc, "group": gid, "scope": scope, "loads": loads}


func _has_ac_wire(m: GraphModel, iid: String) -> bool:
	for c: Dictionary in m.connections:
		if str(c.get("polarity", "")) in ["ac", "load", "ac_240"] \
				and (str(c.get("source_item_id", "")) == iid or str(c.get("target_item_id", "")) == iid):
			return true
	return false


func _test_island_and_reach() -> void:
	var off := _world(false)
	var mo: GraphModel = off["m"]
	_ok(int(off["loads"]) > 0, "the house has loads (%d)" % int(off["loads"]))
	_ok(not GraphHousePower.is_house_island(mo.get_item(str(off["group"]))), "service off: not an island")
	_ok(GraphHousePower.houses(mo).is_empty(), "service off: no house listed")
	var w_off := GraphAcLoad.compute_watts_offline(mo, false)
	_ok(w_off > 0.0, "service off: the site's inverter feeds the house (%.0f W)" % w_off)
	var on := _world(true)
	var mn: GraphModel = on["m"]
	var grp := mn.get_item(str(on["group"]))
	_ok(GraphHousePower.is_house_island(grp), "service on: an island of kind house")
	_ok(GraphSystems.island_kind(grp) == GraphSystems.KIND_HOUSE, "GraphSystems names the kind")
	_ok(str(GraphHousePower.house_scopes(mn).get(str(on["scope"]), "")) == str(on["group"]), "its scope maps to it")
	_ok(GraphAcLoad.compute_watts_offline(mn, false) == 0.0, "service on: the site's inverter feeds nothing in it")
	_ok(GraphAcLoad._reachable_ac_load_ids(mn).is_empty(), "no house load is reachable from the site")
	# switching the service off again takes the island away
	var doc: Dictionary = on["doc"]
	var svc := HouseBackupParts.of(doc)
	svc["on"] = false
	HouseBackupParts.write(doc, svc)
	HouseServices._sync(mn, "house_1", doc, "House")
	_ok(not GraphHousePower.is_house_island(mn.get_item(str(on["group"]))), "service off again: the island goes")
	_ok(absf(GraphAcLoad.compute_watts_offline(mn, false) - w_off) < 0.01, "... and the site bills as before")


func _test_timeline_on_the_graph() -> void:
	var on := _world(true)
	var m: GraphModel = on["m"]
	var info := GraphHousePower.build(m, str(on["group"]), on["doc"])
	var spec: Dictionary = info["spec"]
	_ok((spec["circuits"] as Array).size() > 0, "the spec has the panel's circuits (%d)" % (spec["circuits"] as Array).size())
	_ok((info["breaker_of"] as Dictionary).size() == (spec["circuits"] as Array).size(), "each circuit has its breaker item")
	var on_circuit := 0
	for c: Dictionary in spec["circuits"]:
		on_circuit += (c["loads"] as Array).size()
	_ok(on_circuit > 0, "loads are on circuits (%d)" % on_circuit)
	_ok((info["loads"] as Array).size() == int(on["loads"]), "every house load maps to a circuit (%d of %d)" % [(info["loads"] as Array).size(), int(on["loads"])])
	var info2 := GraphHousePower.build(m, str(on["group"]), on["doc"])
	_ok(int(info2["key"]) == int(info["key"]), "the same graph gives the same key")
	var t0 := 1000.0
	var tl := HousePowerTimeline.new(spec, t0)
	tl.outdoor_fn = func(_h: float) -> float: return 0.0
	tl.set_outages([{"from_h": t0 + 2.0, "to_h": t0 + 4.0}])
	tl.fill_forward_chunk(t0 + 5.0, 10_000_000)
	var up := GraphHousePower.item_ac(info, tl.sample_at(t0 + 1.0), tl)
	_ok(not up.is_empty() and up.values().all(func(v: bool) -> bool: return v), "utility up: every load has power")
	var down := GraphHousePower.item_ac(info, tl.sample_at(t0 + 3.0), tl)
	_ok(not down.is_empty() and down.values().all(func(v: bool) -> bool: return not v), "an outage with no backup: none has")
	var back := GraphHousePower.item_ac(info, tl.sample_at(t0 + 4.5), tl)
	_ok(back.values().all(func(v: bool) -> bool: return v), "the utility back: every load again")
	# a switched-off breaker in the timeline cuts only its circuit
	var cid := str((spec["circuits"] as Array)[0]["id"])
	tl.add_op({"h": t0 + 0.5, "op": "breaker", "arg": {"id": cid, "closed": false}})
	tl.fill_forward_chunk(t0 + 5.0, 10_000_000)
	var some := GraphHousePower.item_ac(info, tl.sample_at(t0 + 1.0), tl)
	var cof: Dictionary = info["circuit_of"]
	var right := true
	for lid: String in some:
		right = right and bool(some[lid]) == (str(cof.get(lid, "")) != cid)
	_ok(right, "a breaker switched off cuts its own circuit's loads only")


func _test_vehicle_unchanged() -> void:
	var m = GraphModelScript.new()
	var d := VehicleDesign.solve(VehiclePresets.builtin("magic_tool_bus"))
	var def_id := VehicleGraph.def_id_for("prop_bus")
	var def := VehicleGraph.definition(d, def_id)
	m.put_definition(def)
	var cid: String = GraphComponentDefs.realize(m, def_id, "root", Vector2(0, 900), {
		"name": str(def["name"]), "vehicle_prop_id": "prop_bus", "bound_prop_id": "prop_bus", "node_banner": false})
	GraphComponentDefs.make_unique(m, cid)
	_ok(GraphHousePower.house_scopes(m).is_empty(), "a vehicle island is not a house")
	_ok(GraphSystems.island_kind(m.get_item(cid)) == GraphSystems.KIND_VEHICLE, "it is still a vehicle")
