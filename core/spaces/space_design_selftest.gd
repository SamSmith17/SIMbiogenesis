extends SceneTree

## Space layouts (F-031): a camp kitchen's stations match the meal
## planner's defaults, two prep counters split the chops, a missing stove
## blocks that step, dining seats and shower/restroom stall counts match the
## builders, and a shed keeps a door on +Z. Laundry fixtures emit nothing.
##
##   Godot --headless --path . --script core/spaces/space_design_selftest.gd

const EXPECTED_CHECKS := 70

var _checks := 0
var _failed := 0


func _initialize() -> void:
	print("SPACE DESIGN SELFTEST")
	_test_preset()
	_test_block_and_appliances()
	_test_laundry_and_library()
	_test_mesh()
	_test_rooms()
	_test_shed_and_registry()
	_test_hosts()
	_test_occupy()
	_test_layout_editing()
	_test_people_choose()
	_test_item_size()
	if _checks != EXPECTED_CHECKS:
		_failed += 1
		print("  FAIL: ran %d checks, expected %d (a test function aborted?)" % [_checks, EXPECTED_CHECKS])
	if _failed == 0:
		print("SPACE DESIGN SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("SPACE DESIGN SELFTEST FAIL  (%d of %d checks failed)" % [_failed, _checks])
	quit(1 if _failed > 0 else 0)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failed += 1
		push_error("FAIL: %s  %s" % [label, detail])
		print("  FAIL: %s  %s" % [label, detail])


func _test_preset() -> void:
	var spec := SpaceDesign.preset("camp_kitchen")
	var st: Dictionary = SpaceDesign.derive(spec)["stations"]
	_check("camp_kitchen stations equal the meal planner's defaults",
		str(st) == str(MealJobPlan.default_stations()))
	var two := SpaceDesign.preset("camp_kitchen_two_prep")
	var st2: Dictionary = SpaceDesign.derive(two)["stations"]
	var jobs: Array = MealJobPlan.jobs_for(MealJobPlan.STEP_PREP, 32.0, 3, st2)
	var chops: Array = jobs.filter(func(j): return str(j["kind"]) == "chop")
	_check("two prep fixtures: chops use prep#0 and prep#1",
		chops.size() >= 2 and str(chops[0]["station"]) == "prep#0" and str(chops[1]["station"]) == "prep#1")
	var tl := MealJobPlan.build(MealJobPlan.STEP_PREP, 32.0, 3, {"stations": st2})
	var tchops: Array = (tl["jobs"] as Array).filter(func(j): return str(j["kind"]) == "chop")
	var t := maxf(float(tchops[0]["t0"]), float(tchops[1]["t0"])) + 0.05
	var at := CrewJobPlan.state_at(tl, t)
	var spots: Array = []
	for w in at["workers"]:
		if int(w["job"]) == int(tchops[0]["id"]) or int(w["job"]) == int(tchops[1]["id"]):
			if str(w["activity"]) == "work":
				spots.append(w["pos"])
	var apart := spots.size() == 2 and Vector2(spots[0].x, spots[0].z).distance_to(
		Vector2(spots[1].x, spots[1].z)) > CrewJobPlan.SIDE_STEP_M
	_check("the two chop poses are farther apart than a side-step", apart)
	var ports: Array = SpaceDesign.derive(spec)["ports"]
	var used := {}
	for p in ports:
		used[str(p["kind"])] = bool(p["used"])
	_check("a kitchen's doorway uses power, water and waste",
		bool(used["power"]) and bool(used["water"]) and bool(used["waste"]))


func _test_block_and_appliances() -> void:
	var bare := SpaceDesign.preset("camp_kitchen")
	var fixtures: Array = (bare["fixtures"] as Array).duplicate()
	fixtures.append({
		"id": "fx_blend", "catalog": "blender", "x": 1.4, "y": 0.0, "z": MealJobPlan.COOK_Z,
		"yaw_deg": 0.0, "params": {}, "serviceable": true,
	})
	fixtures.append({
		"id": "fx_micro", "catalog": "microwave", "x": 1.9, "y": 0.0, "z": MealJobPlan.COOK_Z,
		"yaw_deg": 0.0, "params": {}, "serviceable": false,
	})
	bare["fixtures"] = fixtures
	var with_app := SpaceDesign.derive(bare)
	var kinds: Array = MealJobPlan.jobs_for(MealJobPlan.STEP_PREP, 8.0, 1, with_app["stations"]).map(
		func(j): return str(j["kind"]))
	_check("a blender does not add a job kind",
		kinds.has("chop") and kinds.has("pot") and not kinds.has("blend"))
	var expect := SpaceFixtureCatalog.watts("blender") + SpaceFixtureCatalog.watts("microwave")
	_check("extra_w is the sum of the non-primary watts",
		is_equal_approx(float(with_app["extra_w"]), expect), "%.1f" % float(with_app["extra_w"]))
	_check("extra_w is not a graph watts field", not with_app.has("watts"))
	var only := {"type": "kitchen", "shell": "none", "fixtures": [{
		"id": "fx_blend", "catalog": "blender", "x": 0.0, "y": 0.0, "z": 0.0,
		"yaw_deg": 0.0, "params": {}, "serviceable": false,
	}]}
	var miss := MealJobPlan.missing_primary(MealJobPlan.STEP_PREP, SpaceDesign.derive(only)["stations"])
	_check("a blender does not stand in for a prep counter", miss.has("prep"))
	var no_stove := SpaceDesign.preset("camp_kitchen")
	var kept: Array = []
	for f in no_stove["fixtures"]:
		if str((f as Dictionary)["catalog"]) != "stove":
			kept.append(f)
	no_stove["fixtures"] = kept
	var st: Dictionary = SpaceDesign.derive(no_stove)["stations"]
	var cook_miss := MealJobPlan.missing_primary(MealJobPlan.STEP_COOK, st)
	_check("no stove: the cook step is missing the stove",
		cook_miss.size() == 1 and cook_miss[0] == "stove")
	var blocked := MealJobPlan.build(MealJobPlan.STEP_COOK, 8.0, 1, {"stations": st})
	_check("no stove: build does not schedule",
		(blocked["jobs"] as Array).is_empty() and float(blocked["makespan"]) == 0.0
		and (blocked["blocked"] as Array).has("missing:stove"))
	var back := SpaceDesign.from_json(SpaceDesign.to_json(bare))
	var flag := false
	for f in back["fixtures"]:
		if str((f as Dictionary)["id"]) == "fx_blend" and bool((f as Dictionary)["serviceable"]):
			flag = true
	_check("serviceable survives a JSON round trip", flag)


func _test_laundry_and_library() -> void:
	_check("a washer emits no station", str(SpaceFixtureCatalog.row("washer")["emits"]).is_empty()
		and str(SpaceFixtureCatalog.row("dryer")["emits"]).is_empty()
		and str(SpaceFixtureCatalog.row("folding_table")["emits"]).is_empty())
	var laundry := {"type": "laundry", "shell": "none", "fixtures": [
		{"id": "w", "catalog": "washer", "x": -0.6, "y": 0.0, "z": 0.0, "yaw_deg": 0.0, "params": {}, "serviceable": false},
		{"id": "d", "catalog": "dryer", "x": 0.6, "y": 0.0, "z": 0.0, "yaw_deg": 0.0, "params": {}, "serviceable": false},
		{"id": "t", "catalog": "folding_table", "x": 0.0, "y": 0.0, "z": 1.0, "yaw_deg": 0.0, "params": {}, "serviceable": false},
	]}
	var st: Dictionary = SpaceDesign.derive(laundry)["stations"]
	var only_start := true
	for k in st.keys():
		if str(k) != CrewJobPlan.START:
			only_start = false
	_check("laundry fixtures do not appear in the stations", only_start and st.size() == 1)
	var path := OS.get_temp_dir().path_join("spaces_lib_%d.json" % Time.get_ticks_usec())
	var spec := SpaceDesign.preset("camp_kitchen")
	spec["fixtures"][0]["serviceable"] = true
	var ok := SpaceDesign.save_library(path, [{"id": "mine", "name": "Mine", "spec": spec}])
	var loaded: Array = SpaceDesign.load_library(path)
	DirAccess.remove_absolute(path)
	var got := false
	if loaded.size() == 1:
		var back: Dictionary = loaded[0]
		got = str(back["id"]) == "mine" and bool((back["spec"]["fixtures"] as Array)[0]["serviceable"])
	_check("a temp library round-trips the design", ok and got)


func _test_mesh() -> void:
	var plain := CampKitchenBuilder.build_node()
	var plain_n := plain.find_children("*", "MeshInstance3D", true, false).size()
	_check("a kitchen with no space_spec is still the unmerged camp kitchen",
		plain_n > 30 and str(plain.get_meta("stations")) == str(MealJobPlan.default_stations()))
	plain.free()
	var node := CampKitchenBuilder.build_node({"space_spec": SpaceDesign.preset("camp_kitchen_two_prep")})
	var n := node.find_children("*", "MeshInstance3D", true, false).size()
	var st: Dictionary = node.get_meta("stations", {})
	_check("a laid-out kitchen merges to at most 8 meshes", n > 0 and n <= 8, "%d" % n)
	_check("that mesh publishes prep#0 and prep#1", st.has("prep#0") and st.has("prep#1"))
	node.free()


func _test_rooms() -> void:
	var dining := SpaceDesign.preset("dining_4")
	var seats: Array = SpaceDesign.derive(dining)["seats"]
	_check("a four-seat dining room has four seats", seats.size() == 4)
	var area := dining.duplicate(true)
	area["shell"] = "area"
	_check("an area shell derives without a prop id",
		(SpaceDesign.derive(area)["seats"] as Array).size() == 4)
	var laundry := SpaceDesign.derive(SpaceDesign.preset("laundry_pair"))
	var only_start := true
	for k in (laundry["stations"] as Dictionary).keys():
		if str(k) != CrewJobPlan.START:
			only_start = false
	_check("laundry derives no stations and no seats",
		only_start and (laundry["seats"] as Array).is_empty())
	var req := {"restroom_slots": 40, "shower_slots": 40, "kitchen_seats": 6}
	_check("match clamps restroom stalls to the builder max",
		int(SpaceDesign.match_counts("restroom", req)["stalls"]) == ToiletBankBuilder.MAX_STALLS)
	_check("match clamps shower stalls to the builder max",
		int(SpaceDesign.match_counts("shower", req)["stalls"]) == ShowerHouseBuilder.MAX_STALLS)
	_check("match sets dining seats from kitchen seats",
		int(SpaceDesign.match_counts("dining", req)["seats"]) == 6)
	var grown := SpaceDesign.apply_match(dining, {"seats": 6})
	_check("applying a seat count rebuilds the chairs",
		(SpaceDesign.derive(grown)["seats"] as Array).size() == 6)
	var shower := SpaceDesign.apply_match(SpaceDesign.preset("camp_4"), {"stalls": 2})
	_check("a matched shower stays a param view",
		str(shower["layout"]) != "fixtures" and int((shower["params"] as Dictionary)["stalls"]) == 2)
	var a := ShowerHouseBuilder.resolve(SpaceDesign.builder_spec(SpaceDesign.preset("camp_4")))
	var b := ShowerHouseBuilder.resolve({"stalls": 4, "rows": 1, "style": "timber", "heater": "solar", "color": 0, "stall_lights": true})
	_check("the 4-stall shower matches the shower builder's builtin", str(a) == str(b))
	var hand := {"stalls": 4, "rows": 1, "style": "porta", "wash": true, "color": 0}
	_check("a porta bank's stall spots match the toilet builder",
		str(ToiletBankBuilder.stall_spots(SpaceDesign.builder_spec(SpaceDesign.preset("porta_4"))))
		== str(ToiletBankBuilder.stall_spots(hand)))
	var room := SpaceRoomBuilder.build_node(dining)
	var meshes := room.find_children("*", "MeshInstance3D", true, false).size()
	_check("a dining room of four chairs is at most 8 meshes",
		meshes > 0 and meshes <= 8 and room.get_meta("seat_spots", []).size() == 4, "%d" % meshes)
	room.free()


func _test_shed_and_registry() -> void:
	var spec := SpaceDesign.preset("dining_4")
	spec["shell"] = "shed"
	spec = SpaceDesign.normalize(spec)
	var shed := SpaceRoomBuilder.build_node(spec)
	var box := SpaceRoomBuilder.merged_aabb(shed)
	_check("a shed has a door on +Z and a finite body",
		SpaceRoomBuilder.door_gap_clear(shed) and box.size.x > 1.0 and box.size.y > 1.0 and box.size.z > 1.0
		and not is_inf(box.size.x))
	shed.free()
	var reg := SpaceRegistry.create_empty()
	var sid := reg.set_space_type({"kind": "area", "poly": [[0, 0], [8, 0], [8, 8], [0, 8]]},
		"restroom", 0, "Loo")
	reg.set_space_fields(sid, {"room_prop": "prop_a"})
	var again := SpaceRegistry.create_empty()
	again.deserialize(reg.serialize())
	_check("room_prop survives a registry round trip",
		str(again.find_by_id(sid).get("room_prop", "")) == "prop_a")
	var old: Dictionary = reg.serialize()
	((old["spaces"] as Array)[0] as Dictionary).erase("room_prop")
	var legacy := SpaceRegistry.create_empty()
	legacy.deserialize(old)
	_check("a v2 space with no room_prop still loads",
		str(legacy.find_by_id(sid).get("room_prop", "")).is_empty()
		and str(legacy.find_by_id(sid).get("space_type", "")) == "restroom")


func _only_start(stations: Dictionary) -> bool:
	for k in stations.keys():
		if str(k) != CrewJobPlan.START:
			return false
	return true


func _test_hosts() -> void:
	var shop := SpaceDesign.preset("workshop_bay")
	var shop_d := SpaceDesign.derive(shop)
	_check("a workshop derives no meal stations and no seats",
		_only_start(shop_d["stations"]) and (shop_d["seats"] as Array).is_empty())
	var typed := true
	for ty in ["workshop", "recycling", "power", "server"]:
		typed = typed and not SpaceTypes.is_valid(ty)
	_check("workshop, recycling, power and server are not registry types", typed)
	_check("the machine host list is the closed seven",
		SpaceDesign.MACHINE_HOSTS == ["gantry_machine", "trash_printer", "mud_printer",
			"pp_shredder", "pp_beam_extruder", "pp_sheet_press", "waste_bin"])
	var crushers_ok := true
	for h in SpaceDesign.preset("recycling_floor")["hosts"]:
		var hd: Dictionary = h
		if not str(hd["model_id"]).is_empty() or str(hd["graph_preset_id"]).is_empty():
			crushers_ok = false
	_check("a crusher entry has a graph preset and no model", crushers_ok)
	var power := SpaceDesign.normalize({
		"type": "power", "shell": "shed", "name": "Power",
		"fixtures": [{"id": "dry", "catalog": "dryer", "x": 0.5, "y": 0.0, "z": 0.2}],
		"hosts": [{"id": "ctl", "model_id": "ctrllab_unit", "library_id": "generic_mppt_150_50",
			"serviceable": true, "x": -1.0, "z": 0.0}],
	})
	var pd := SpaceDesign.derive(power)
	_check("a power room derives no meal stations, seats or stalls",
		_only_start(pd["stations"]) and (pd["seats"] as Array).is_empty())
	var from_dry := 0
	var water := 0
	for run in SpaceDesign.runs(power):
		var rd: Dictionary = run
		if str(rd["from"]) == "dry" and str(rd["kind"]) == "power" and str(rd["to"]) == "door":
			from_dry += 1
		if str(rd["kind"]) == "water":
			water += 1
	_check("runs has one power segment for the dryer and no water",
		from_dry == 1 and water == 0)
	_check("a server room offers only the two network models",
		SpaceDesign.host_models("server") == ["netlab_device", "netlab_cabinet"])
	var flagged: Dictionary = power["hosts"][0]
	_check("serviceable round-trips on a host",
		bool(SpaceDesign.normalize(power)["hosts"][0]["serviceable"]) and bool(flagged["serviceable"]))
	var local := SpaceDesign.host_local({"x": 1.0, "y": 0.0, "z": 2.0, "yaw_deg": 90.0})
	var back := PlacedPropHosts.xf_from_array(PlacedPropHosts.xf_to_array(local))
	_check("a host frame round-trips through the mount array",
		back.origin.distance_to(local.origin) < 1e-4)
	var once := SpaceDesign.apply_kitchen_load(power, 1500.0)
	var twice := SpaceDesign.apply_kitchen_load(once["spec"], float(once["watts"]))
	_check("the kitchen load is added once",
		bool(once["changed"]) and is_equal_approx(float(once["watts"]), 3500.0)
		and not bool(twice["changed"]) and is_equal_approx(float(twice["watts"]), 3500.0))
	var kept := SpaceDesign.normalize({"hosts": [{"id": "h", "model_id": "waste_bin", "prop_id": "prop_a"}]})
	_check("a host's prop id is kept", str(kept["hosts"][0]["prop_id"]) == "prop_a")
	var refused := SpaceDesign.add_host(shop, "can_crusher")
	_check("a workshop does not gain a crusher row", (refused["hosts"] as Array).is_empty())


func _test_occupy() -> void:
	var bare := SpaceDesign.derive({"type": "laundry", "shell": "host"})
	_check("a host shell with no prop is an issue and does not throw",
		(bare["issues"] as Array).size() == 1 and bare.has("stations"))
	var sat := SpaceDesign.normalize({
		"type": "laundry", "shell": "host", "host_prop_id": "prop_b",
		"host_x": 1.5, "host_y": 0.2, "host_z": -0.4, "host_yaw_deg": 90.0,
	})
	var again := SpaceDesign.normalize(SpaceDesign.from_json(SpaceDesign.to_json(sat)))
	var issues: Array = SpaceDesign.derive(sat)["issues"]
	_check("a host prop id round-trips and clears the issue",
		str(again["host_prop_id"]) == "prop_b" and issues.is_empty())
	_check("the offset round-trips",
		is_equal_approx(float(again["host_x"]), 1.5) and is_equal_approx(float(again["host_yaw_deg"]), 90.0))
	var dumped := JSON.stringify(SpaceDesign.derive(sat))
	_check("occupy does not pull in an Earthship", not dumped.contains("earthship"))


## Seats face their table, benches seat three, a turned stove turns its cook,
## the checks name what is missing, and the editing helpers keep things apart.
func _test_layout_editing() -> void:
	var hall := SpaceDesign.preset("dining_hall")
	var seats: Array = SpaceDesign.derive(hall)["seats"]
	var tables: Array = []
	for f in hall["fixtures"]:
		if str((f as Dictionary)["catalog"]) == "table":
			tables.append(Vector3(float(f["x"]), 0.0, float(f["z"])))
	var facing_ok := seats.size() == 32
	for seat in seats:
		var p: Vector3 = (seat as Dictionary)["pos"]
		var yaw := float((seat as Dictionary)["yaw"])
		var look := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var nearest := Vector3.INF
		for t in tables:
			if nearest == Vector3.INF or (t as Vector3).distance_to(p) < nearest.distance_to(p):
				nearest = t
		var to_table := Vector3(nearest.x - p.x, 0.0, nearest.z - p.z).normalized()
		if look.dot(to_table) < 0.7:
			facing_ok = false
	_check("32 diners each face the table they sit at", facing_ok, "%d seats" % seats.size())
	var clean := true
	for id in ["camp_kitchen", "camp_kitchen_two_prep", "camp_kitchen_full", "dining_4", "dining_12",
			"dining_benches", "dining_hall", "laundry_pair", "power_room", "server_room"]:
		for c in SpaceDesign.checks(SpaceDesign.preset(id)):
			if str((c as Dictionary)["level"]) != "info":
				clean = false
				print("    %s: %s" % [id, str((c as Dictionary)["text"])])
	_check("every built-in layout passes its own checks", clean)
	_check("two picnic tables with benches seat twelve",
		(SpaceDesign.derive(SpaceDesign.preset("dining_benches"))["seats"] as Array).size() == 12)
	var size := SpaceDesign.room_size(hall)
	var shed := SpaceRoomBuilder.build_node(hall)
	_check("the mess hall's shed grows round its tables and keeps its door",
		size.x > SpaceRoomBuilder.SHED_W and SpaceRoomBuilder.door_gap_clear(shed)
		and shed.find_children("*", "MeshInstance3D", true, false).size() == 1,
		"%.1f x %.1f" % [size.x, size.y])
	shed.free()
	var open_cut := SpaceRoomBuilder.build_node({"space_spec": hall, "cutaway": true})
	_check("the designer's cutaway shed has no roof over the tables",
		SpaceRoomBuilder.merged_aabb(open_cut).size.y < 1.2)
	open_cut.free()
	var k := SpaceDesign.preset("camp_kitchen")
	var no_stove := SpaceDesign.remove_item(k, "fx_stove")
	var errs := 0
	for c in SpaceDesign.checks(no_stove):
		if str((c as Dictionary)["level"]) == "error" and str((c as Dictionary)["text"]).contains("stove"):
			errs += 1
	_check("a kitchen with no stove says so once, as an error",
		errs == 1 and (no_stove["fixtures"] as Array).size() == 4)
	var more := SpaceDesign.add_fixture(k, "fridge")
	more = SpaceDesign.add_fixture(more, "counter_prep")
	var overlaps := 0
	for c in SpaceDesign.checks(more):
		if str((c as Dictionary)["text"]).contains("same spot"):
			overlaps += 1
	_check("added fixtures land on free floor", overlaps == 0 and (more["fixtures"] as Array).size() == 7)
	var moved := SpaceDesign.set_item_pose(k, "fx_stove", 3.5, -2.0, 90.0)
	var body := SpaceFixtureCatalog.body_centre(SpaceDesign.item_by_id(moved, "fx_stove"))
	var st: Dictionary = SpaceDesign.derive(moved)["stations"]
	var pose: Dictionary = st["stove"]
	var cook_dir := ((pose["face"] as Vector3) - (pose["pos"] as Vector3)).normalized()
	_check("a moved stove's body stands where it was put",
		absf(body.x - 3.5) < 1e-4 and absf(body.z + 2.0) < 1e-4)
	_check("its cook stands half a metre off and faces it",
		absf((pose["pos"] as Vector3).distance_to(body) - 0.5) < 1e-3
		and cook_dir.dot((body - (pose["pos"] as Vector3)).normalized()) > 0.99)
	var hit := SpaceDesign.pick(moved, Vector3(3.5, 6.0, -2.0), Vector3.DOWN)
	_check("a ray straight down on the stove picks it", str(hit.get("id", "")) == "fx_stove")
	var shop := SpaceDesign.preset("workshop_bay")
	for m in ["pp_shredder", "pp_sheet_press", "waste_bin", "trash_printer", "gantry_machine"]:
		shop = SpaceDesign.add_host(shop, str(m))
	var host_overlaps := 0
	for c in SpaceDesign.checks(shop):
		if str((c as Dictionary)["text"]).contains("same spot"):
			host_overlaps += 1
	var ids := {}
	for h in shop["hosts"]:
		ids[str((h as Dictionary)["id"])] = true
	_check("five machines in a workshop get their own floor and their own ids",
		host_overlaps == 0 and ids.size() == 5)
	var kitchen_node := CampKitchenBuilder.build_node({"space_spec": moved})
	_check("a laid-out kitchen is one merged mesh",
		kitchen_node.find_children("*", "MeshInstance3D", true, false).size() == 1)
	kitchen_node.free()


## Hungry people take a free seat at a table before standing at the kitchen,
## and fall back to the kitchen when every seat is taken.
func _test_people_choose() -> void:
	var reg := SpaceRegistry.create_empty()
	var kitchen := reg.set_space_type({"kind": "area", "poly": [[8, -2], [12, -2], [12, 2], [8, 2]]},
		"kitchen", 0, "Kitchen")
	var dining := reg.set_space_type({"kind": "area", "poly": [[28, -2], [32, -2], [32, 2], [28, 2]]},
		"dining", 1, "Dining")
	var pos_of := func(space: Dictionary) -> Variant:
		return SpaceRegistry.area_interior_point((space.get("target", {}) as Dictionary).get("poly", []))
	var first := reg.nearest_for_need("hunger", Vector2.ZERO, pos_of, true, "a")
	_check("a free seat 30 m away beats standing at a kitchen 10 m away",
		str(first.get("id", "")) == dining)
	reg.claim(dining, "a")
	var second := reg.nearest_for_need("hunger", Vector2.ZERO, pos_of, true, "b")
	_check("with every seat taken the next person eats at the kitchen",
		str(second.get("id", "")) == kitchen)
	var only := SpaceRegistry.create_empty()
	var k2 := only.set_space_type({"kind": "area", "poly": [[8, -2], [12, -2], [12, 2], [8, 2]]},
		"kitchen", 0, "Kitchen")
	_check("with only a kitchen tagged the choice is the plain nearest kitchen",
		str(only.nearest_for_need("hunger", Vector2.ZERO, pos_of, true, "a").get("id", "")) == k2
		and str(only.nearest_space_by("kitchen", Vector2.ZERO, pos_of, true, "a").get("id", "")) == k2)
	var far := SpaceRegistry.create_empty()
	var k3 := far.set_space_type({"kind": "area", "poly": [[8, -2], [12, -2], [12, 2], [8, 2]]},
		"kitchen", 0, "Kitchen")
	far.set_space_type({"kind": "area", "poly": [[98, -2], [102, -2], [102, 2], [98, 2]]},
		"dining", 4, "Far dining")
	_check("a table 100 m off does not pull people past the kitchen",
		str(far.nearest_for_need("hunger", Vector2.ZERO, pos_of, true, "a").get("id", "")) == k3)


## F-057 phase 6: a fixture can be sized within its row's `resizable` range; a record
## with no size is exactly what it was.
func _test_item_size() -> void:
	var spec := SpaceDesign.preset("dining_4")
	var tid := ""
	var fid := ""
	for f in spec["fixtures"]:
		if str((f as Dictionary)["catalog"]) == "table" and tid == "":
			tid = str(f["id"])
	var kit := SpaceDesign.preset("camp_kitchen")
	for f in kit["fixtures"]:
		if str((f as Dictionary)["catalog"]) == "fridge":
			fid = str(f["id"])
	var before := SpaceDesign.item_boxes(spec)
	var base := SpaceFixtureCatalog.size_of("table")
	_check("a record with no size is the row's size", SpaceFixtureCatalog.size_for({"catalog": "table"}).is_equal_approx(base))
	spec = SpaceDesign.set_item_size(spec, tid, Vector2(1.5, 0.9))
	var it := SpaceDesign.item_by_id(spec, tid)
	_check("set_item_size stores the size", it.has("size") and absf(float(it["size"][0]) - 1.5) < 1e-6, str(it.get("size")))
	var wmax: float = float(SpaceFixtureCatalog.resizable_of("table")["w"][1])
	spec = SpaceDesign.set_item_size(spec, tid, Vector2(99.0, 0.01))
	var it2 := SpaceDesign.item_by_id(spec, tid)
	_check("a size past the range clamps", absf(float(it2["size"][0]) - wmax) < 1e-6 and float(it2["size"][1]) >= 0.5 - 1e-6, str(it2.get("size")))
	spec = SpaceDesign.set_item_size(spec, tid, Vector2(base.x, base.y))
	_check("the row's own size drops the key", not SpaceDesign.item_by_id(spec, tid).has("size"))
	_check("with the size removed the boxes are what they were", var_to_str(SpaceDesign.item_boxes(spec)) == var_to_str(before))
	var kit_before := var_to_str(SpaceDesign.item_boxes(kit))
	kit = SpaceDesign.set_item_size(kit, fid, Vector2(3.0, 3.0))
	_check("a fridge keeps its size", var_to_str(SpaceDesign.item_boxes(kit)) == kit_before and not SpaceDesign.item_by_id(kit, fid).has("size"))
	var spec2 := SpaceDesign.preset("dining_4")
	spec2 = SpaceDesign.set_item_size(spec2, tid, Vector2(1.5, 0.9))
	var norm := SpaceDesign.normalize(spec2)
	_check("a size survives normalize", SpaceDesign.item_by_id(norm, tid).has("size"))
