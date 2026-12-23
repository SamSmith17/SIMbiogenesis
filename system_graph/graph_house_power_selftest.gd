extends SceneTree

## A house's own power on the graph (F-061 P4a; offline): with its service on a house's
## group is a power island of kind "house", the site's inverter reaches none of its loads,
## and its timeline decides which of them have power. With the service off nothing
## changes. Vehicle islands keep their own rule.
##   Godot --headless --path . --script system_graph/graph_house_power_selftest.gd

const EXPECTED_CHECKS := 69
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
	_test_ops_and_status()
	_test_site_wire_marked()
	_test_carry_state()
	_test_furnace()
	_test_battery_and_standby()
	if _n != EXPECTED_CHECKS:
		_bad += 1
		print("  FAIL: ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("GRAPH HOUSE POWER SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _bad == 0 else "FAIL", _n, _bad])
	quit(0 if _bad == 0 else 1)


func _house_doc(furnace: bool = false) -> Dictionary:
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
	if furnace:
		items.append({"uid": "furnace", "id": "furnace", "kind": "module", "module": "furnace", "label": "Furnace",
			"storey": 0, "centre": Vector2(-4.4, -3.4), "size": Vector2(0.5, 0.74), "height": 1.15, "yaw": 0.0,
			"back": Vector2(0, -1), "wall": true, "room_key": "", "room_prop": "", "catalog": ""})
	return HouseAutowire.plan(d, items, {"foundation": "stem"})["doc"]


## The site at root (panel, controller, battery) and a house group whose AC in is wired to
## the site's controller; every house load switched on.
func _world(service_on: bool, furnace: bool = false) -> Dictionary:
	var m = GraphModelScript.new()
	m.add_item({"id": "c1", "type": "controller", "x": 0.0, "y": 0.0, "specs": {"max_voc": 480.0}})
	m.add_item({"id": "b1", "type": "battery", "x": 0.0, "y": 200.0, "specs": {"kwh": 20.8, "voltage": 51.2, "soc": 0.5}})
	var doc := _house_doc(furnace)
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


## P4b: what the player may do, and the card's words.
func _test_ops_and_status() -> void:
	var spec := HousePowerModel.resolve_spec({"transfer": {"kind": "interlock"},
		"circuits": [{"id": "c1", "amps": 15.0, "poles": 1, "backup": true, "loads": []},
			{"id": "c2", "amps": 20.0, "poles": 1, "backup": false, "loads": []}]})
	var smp := {"pos": "utility", "gen": "off", "fuel_l": 20.0, "main_open": false, "u": true}
	_ok(GraphHousePower.check_op(spec, smp, "transfer", "alternate") == "Turn off the main breaker first",
		"an interlock needs the main off first")
	smp["main_open"] = true
	_ok(GraphHousePower.check_op(spec, smp, "transfer", "alternate") == "", "... and then it moves")
	_ok(GraphHousePower.check_op(spec, smp, "gen_start") == "", "the generator starts with fuel")
	var dry := smp.duplicate()
	dry["fuel_l"] = 0.0
	_ok(GraphHousePower.check_op(spec, dry, "gen_start") == "The generator is out of fuel", "no fuel: refused")
	var run := smp.duplicate()
	run["gen"] = "running"
	_ok(GraphHousePower.check_op(spec, run, "refuel").begins_with("Stop the generator"), "no refuelling gasoline while it runs")
	_ok(GraphHousePower.check_op(spec, run, "gen_start") == "The generator is already running", "a running generator is not started again")
	_ok(GraphHousePower.check_op(spec, smp, "gen_stop") == "The generator is not running", "stop: not running")
	var alt := smp.duplicate()
	alt["pos"] = "alternate"
	_ok(GraphHousePower.check_op(spec, alt, "breaker", {"id": "main", "closed": true}).begins_with("Move the interlock back"),
		"the main stays off while the interlock is on the generator")
	var none := HousePowerModel.resolve_spec({})
	_ok(GraphHousePower.check_op(none, smp, "transfer", "alternate") == "There is no transfer switch or interlock", "no switch: refused")
	# the card's words
	var st := GraphHousePower.status(spec, {"pos": "alternate", "gen": "running", "fuel_l": 10.0, "main_open": true, "u": false,
		"util_w": 0.0, "alt_w": 1500.0}, {"c1": "alternate"})
	_ok(str(st["utility"]) == "Utility power: out", "the card says the utility is out")
	_ok(str(st["switch"]).begins_with("Interlock: on the generator"), "... the interlock on the generator")
	_ok(str(st["generator"]) == "Generator running", "... the generator running")
	_ok(str(st["use"]).begins_with("Using 1,500 W of"), "... watts used of watts available (%s)" % str(st["use"]))
	_ok(not is_nan(float(st["hours"])) and float(st["hours"]) > 1.0, "... hours of fuel at this rate (%.1f)" % float(st["hours"]))
	var rows: Array = st["circuits"]
	_ok(rows.size() == 2 and bool(rows[0]["on"]) and not bool(rows[1]["on"]), "one row per circuit, on or off")
	_ok(GraphHousePower.status(spec, {}, {}).is_empty(), "no sample: nothing to say")


## Turning the service on marks the site's feed "not in use"; off clears it.
func _test_site_wire_marked() -> void:
	var on := _world(true)
	var m: GraphModel = on["m"]
	var wires := GraphHousePower.site_wires(m, str(on["group"]))
	_ok(wires.size() == 1, "the site's feed into the house is found (%d)" % wires.size())
	HouseServices._sync(m, "house_1", on["doc"], "House")
	_ok(bool(m.get_connection(str(wires[0])).get("not_in_use", false)), "service on: the feed is marked not in use")
	var doc: Dictionary = on["doc"]
	var svc := HouseBackupParts.of(doc)
	svc["on"] = false
	HouseBackupParts.write(doc, svc)
	HouseServices._sync(m, "house_1", doc, "House")
	_ok(not m.get_connection(str(wires[0])).has("not_in_use"), "service off: the mark goes")
	var inside := 0
	for c: Dictionary in m.connections:
		if bool(c.get("not_in_use", false)):
			inside += 1
	_ok(inside == 0, "no wire inside the house is ever marked")


## A changed spec carries the house's state on: fuel, generator and switch go on, each
## circuit keeps its breaker, a new circuit starts closed.
func _test_carry_state() -> void:
	var spec := {"circuits": [{"id": "c1", "amps": 15.0, "poles": 1, "backup": true, "loads": []}]}
	var st := HousePowerModel.initial_state(HousePowerModel.resolve_spec(spec), 100.0)
	st["fuel_l"] = 7.5
	st["gen"] = "running"
	st["pos"] = "alternate"
	(st["brk"]["c1"] as Dictionary)["closed"] = false
	var spec2 := {"circuits": [{"id": "c1", "amps": 15.0, "poles": 1, "backup": true, "loads": []},
		{"id": "c2", "amps": 20.0, "poles": 1, "backup": false, "loads": []}]}
	var out := GraphHousePower.carry_state(st, spec2, 101.0)
	_ok(absf(float(out["fuel_l"]) - 7.5) < 1e-6 and str(out["gen"]) == "running" and str(out["pos"]) == "alternate",
		"fuel, generator and switch carry on")
	_ok(not bool(out["brk"]["c1"]["closed"]), "a circuit keeps its breaker")
	_ok(bool(out["brk"]["c2"]["closed"]), "a new circuit starts closed")
	_ok(float(out["h"]) == 101.0, "the state is dated at the hand-over")
	var tl := HousePowerTimeline.new(spec2, 101.0, out)
	tl.fill_forward_chunk(101.5, 10_000_000)
	_ok(str(tl.sample_at(101.4).get("gen", "")) == "running", "the new timeline runs on from it")
	_ok(GraphHousePower.carry_state({}, spec2, 5.0)["brk"].size() == 2, "no old state: a fresh one")


## F-061 P5: the furnace needs both its circuit and the gas; with either one off the
## house cools as HouseThermal says.
func _test_furnace() -> void:
	var w := _world(true, true)
	var m: GraphModel = w["m"]
	var doc: Dictionary = w["doc"]
	_ok(not HouseFixtures.of_kind(doc, "furnace").is_empty(), "the wiring put the furnace's cable in")
	_ok(not HouseFixtures.of_kind(doc, "gas_entry").is_empty(), "and a gas line to it")
	var info := GraphHousePower.build(m, str(w["group"]), doc)
	var spec: Dictionary = info["spec"]
	var fu: Dictionary = spec["furnace"]
	_ok(not fu.is_empty() and str(fu["circuit"]) != "", "the spec has the furnace on its circuit")
	var own := true
	for c: Dictionary in spec["circuits"]:
		if str(c["id"]) == str(fu.get("circuit", "")):
			own = (c["loads"] as Array).is_empty()
	_ok(own, "its circuit carries nothing else (it is the model's own load)")
	_ok(str(spec["gas"]) == "natural_gas", "gas comes in")
	# January, -5 C outdoors, the power out from hour 1 to hour 9
	var t0 := 2000.0
	var tl := HousePowerTimeline.new(HousePowerModel.resolve_spec(spec), t0)
	tl.outdoor_fn = func(_h: float) -> float: return -5.0
	tl.set_outages([{"from_h": t0 + 1.0, "to_h": t0 + 9.0}])
	tl.fill_forward_chunk(t0 + 12.0, 50_000_000)
	var before := tl.sample_at(t0 + 0.9)
	_ok(absf(float(before["temp_c"]) - 20.0) < 0.6, "the furnace holds the thermostat (%.2f C)" % float(before["temp_c"]))
	var cold := tl.sample_at(t0 + 9.0 - 1.0 / 60.0)   # the last minute down (up at the end minute)
	_ok(str(cold["furnace"]) == "no_power", "in the outage the furnace has no power")
	var want := HouseThermal.temp_after(float(before["temp_c"]), -5.0, 0.0, 250.0, 40.0, 8.1 - 1.0 / 60.0)
	_ok(absf(float(cold["temp_c"]) - want) < 0.3, "the house cools as HouseThermal says (%.2f vs %.2f)" % [float(cold["temp_c"]), want])
	var st := GraphHousePower.status_of(tl.spec, cold, tl.live_circuits(cold), tl)
	_ok(str(st.get("cold", "")).contains("10 °C") and str(st["cold"]).contains("No heat for"), "the card says how long and how cold (%s)" % str(st.get("cold", "")))
	var after := tl.sample_at(t0 + 12.0)
	_ok(float(after["temp_c"]) > float(cold["temp_c"]) + 1.0, "power back: it heats again")
	# gas shut off: the blower has power but nothing lights
	var svc := HouseBackupParts.of(doc)
	svc["gas"] = "none"
	HouseBackupParts.write(doc, svc)
	var spec2: Dictionary = GraphHousePower.build(m, str(w["group"]), doc)["spec"]
	var tl2 := HousePowerTimeline.new(HousePowerModel.resolve_spec(spec2), t0)
	tl2.outdoor_fn = func(_h: float) -> float: return -5.0
	tl2.fill_forward_chunk(t0 + 4.0, 50_000_000)
	var s2 := tl2.sample_at(t0 + 4.0)
	_ok(str(s2["furnace"]) == "no_gas" and float(s2["temp_c"]) < 19.0, "no gas: power but no heat (%.2f C)" % float(s2["temp_c"]))


## P7: the same house with a battery backup panel, then with a standby generator on an
## automatic switch, through one winter outage each.
func _test_battery_and_standby() -> void:
	var w := _world(true, true)
	var m: GraphModel = w["m"]
	var doc: Dictionary = w["doc"]
	HouseBackupParts.set_transfer(doc, "backup_panel")
	var info := GraphHousePower.build(m, str(w["group"]), doc)
	var spec: Dictionary = info["spec"]
	_ok(str(spec["alternate"]) == "battery" and str((spec["transfer"] as Dictionary)["scope"]) == "circuits",
		"a backup panel: the battery carries chosen circuits")
	var fc := str((spec["furnace"] as Dictionary).get("circuit", ""))
	var backed := []
	for c: Dictionary in spec["circuits"]:
		if bool(c.get("backup", false)):
			backed.append(str(c["id"]))
	_ok(backed.has(fc), "the furnace's circuit is on the battery (%s of %s)" % [str(backed), fc])
	var t0 := 3000.0
	var tl := HousePowerTimeline.new(HousePowerModel.resolve_spec(spec), t0)
	tl.outdoor_fn = func(_h: float) -> float: return -5.0
	tl.set_outages([{"from_h": t0 + 1.0, "to_h": t0 + 9.0}])
	tl.fill_forward_chunk(t0 + 10.0, 50_000_000)
	var mid := tl.sample_at(t0 + 5.0)
	_ok(absf(float(mid["temp_c"]) - 20.0) < 0.8, "on the battery the furnace keeps the house warm (%.2f C)" % float(mid["temp_c"]))
	_ok(float(mid["soc_kwh"]) < 10.0 and float(mid["soc_kwh"]) > 1.0, "the battery runs down (%.2f kWh)" % float(mid["soc_kwh"]))
	var live := tl.live_circuits(mid)
	_ok(live.has(fc) and live.size() == backed.size(), "only the backed-up circuits have power (%d)" % live.size())
	var st := GraphHousePower.status_of(tl.spec, mid, live, tl)
	_ok(str(st.get("fuel", "")).begins_with("Battery ") and not is_nan(float(st.get("hours", NAN))),
		"the card gives the battery's charge and hours (%s)" % str(st.get("fuel", "")))
	var after := tl.sample_at(t0 + 9.5)
	_ok(str(after["bat"]) == "charging", "the grid back: it charges (%s)" % str(after["bat"]))
	# a standby generator on an automatic switch carries the whole house
	HouseBackupParts.set_transfer(doc, "automatic")
	HouseBackupParts.set_mount(doc, "standby")
	var sp2: Dictionary = GraphHousePower.build(m, str(w["group"]), doc)["spec"]
	var tl2 := HousePowerTimeline.new(HousePowerModel.resolve_spec(sp2), t0)
	tl2.outdoor_fn = func(_h: float) -> float: return -5.0
	tl2.set_outages([{"from_h": t0 + 1.0, "to_h": t0 + 3.0}])
	tl2.fill_forward_chunk(t0 + 4.0, 50_000_000)
	var first := tl2.sample_at(t0 + 1.0 + 1.0 / 60.0)
	_ok(str(first["gen"]) == "running" and str(first["pos"]) == "alternate", "the automatic switch starts and transfers in the first minute")
	var on := tl2.sample_at(t0 + 2.0)
	_ok(tl2.live_circuits(on).size() == (sp2["circuits"] as Array).size(), "the whole house runs on the standby unit")
	var back := tl2.sample_at(t0 + 3.5)
	_ok(str(back["pos"]) == "utility" and str(back["gen"]) == "off", "the grid back: it returns, cools down and stops (%s)" % str(back["gen"]))

