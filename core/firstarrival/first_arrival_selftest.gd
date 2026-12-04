extends SceneTree

## Headless self-test for the first arrival's pure parts (F-041 P3): the
## empty-world rule, the season dates and dawn, the template, the kit (every
## crate's size and handling class, the trucks it needs, that stow_plan places
## every crate), the week's tanks, the beds, power first in the build order,
## the real-rules lock, the packed-battery gate, the convoy camera pose and
## the lead vehicle. Carries EXPECTED_CHECKS (a runtime error aborts a test
## function while PASS still prints). Run --import first.
##   godot --headless --path . --script core/firstarrival/first_arrival_selftest.gd

const EXPECTED_CHECKS := 184

var _failures := 0
var _checks := 0


func _init() -> void:
	PopTestPrefs.reset_defaults()
	_test_empty_world()
	_test_seasons_and_dawn()
	_test_template()
	_test_kit()
	_test_trucks_and_stow()
	_test_supplies_and_beds()
	_test_build_order()
	_test_rules_lock()
	_test_packed_gate()
	_test_convoy()
	_test_convoy_out()
	_test_world_block()
	_test_scenario_and_defs()
	_test_growth()
	PopTestPrefs.reset_defaults()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("FIRST ARRIVAL SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("FIRST ARRIVAL SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


# --- the empty-world rule ----------------------------------------------------------

func _berlin_like() -> Array:
	var items: Array = []
	for i in 29:
		items.append({"id": "env_%d" % i, "type": "pbi" if i % 3 != 0 else "catchment", "specs": {"name": "env"}})
	return items


func _test_empty_world() -> void:
	var items := _berlin_like()
	_check("a Berlin-like 29-node PBI graph with no props is empty",
		ArrivalWorldRules.is_empty_world(items, []))
	_check("a graph with nothing is empty", ArrivalWorldRules.is_empty_world([], []))
	_check("the site gate alone does not make it busy",
		ArrivalWorldRules.is_empty_world(items, [{"id": "g", "model_id": "site_gate"}]))
	_check("one placed prop does", not ArrivalWorldRules.is_empty_world(items, [{"id": "p", "model_id": "shiftpod"}]))
	var with_hab := _berlin_like()
	with_hab.append({"id": "hab", "type": "processor", "specs": {"pop_driven": true}})
	_check("a habitat on the graph is not empty", not ArrivalWorldRules.is_empty_world(with_hab, []))
	var with_bat := _berlin_like()
	with_bat.append({"id": "b", "type": "battery", "specs": {}})
	_check("a battery is not empty", not ArrivalWorldRules.is_empty_world(with_bat, []))
	var with_ss := _berlin_like()
	with_ss.append({"id": "ss", "type": "pbi", "specs": {"source": "starshade"}})
	_check("StarShade content is not empty even in a PBI-typed item",
		not ArrivalWorldRules.is_empty_world(with_ss, []))
	_check("a vehicle is not empty", not ArrivalWorldRules.is_empty_world(items, [{"id": "v", "model_id": "vehiclelab_vehicle"}]))


# --- seasons and dawn ---------------------------------------------------------------

func _sun_elevation(abs_h: float, lat: float, lon: float) -> float:
	var c := CelestialClock.new()
	c.latitude = lat
	c.longitude = lon
	c.set_absolute_hours(abs_h)
	return float(SolarPosition.get_position(lat, lon, c.get_julian_day_utc()).get("elevation_deg", 99.0))


func _test_seasons_and_dawn() -> void:
	_check("four seasons", ArrivalWorldRules.SEASONS.size() == 4)
	var d := ArrivalWorldRules.season_date("winter", 52.5, 2026)
	_check("northern winter opens in December", int(d["month"]) == 12 and int(d["year"]) == 2026)
	var ds := ArrivalWorldRules.season_date("winter", -33.9, 2026)
	_check("southern winter opens in June", int(ds["month"]) == 6)
	_check("spring and summer are easy, winter hard",
		str(ArrivalWorldRules.SEASON_INFO["spring"]["difficulty"]) == "easy"
		and str(ArrivalWorldRules.SEASON_INFO["summer"]["difficulty"]) == "easy"
		and str(ArrivalWorldRules.SEASON_INFO["autumn"]["difficulty"]) == "harder"
		and str(ArrivalWorldRules.SEASON_INFO["winter"]["difficulty"]) == "hard")
	_check("a picker text names the difficulty", ArrivalWorldRules.season_choice_text("autumn").contains("harder"))
	for site in [[48.4321, -122.1234, "Mount Vernon"], [33.3561, -115.7366, "Bombay Beach"],
			[-33.9, 151.2, "Sydney"], [52.5154, 13.3796, "Berlin"]]:
		var lat: float = site[0]
		var lon: float = site[1]
		for season in ArrivalWorldRules.SEASONS:
			var dawn := ArrivalWorldRules.start_abs_h(str(season), lat, lon, 2026)
			var c := CelestialClock.new()
			c.latitude = lat
			c.longitude = lon
			c.set_absolute_hours(dawn)
			var tod: float = dawn - floorf(dawn / 24.0) * 24.0
			# The dawn is the clock's own sunrise hour on that day to the minute.
			_check("%s %s: dawn is the clock's sunrise (±2 min)" % [site[2], season],
				absf(tod - c.sunrise_hour) < 2.0 / 60.0, "%.3f vs %.3f" % [tod, c.sunrise_hour])
	# The sun really is at the horizon at dawn, at three latitudes.
	for site in [[48.4321, -122.1234], [33.3561, -115.7366], [-33.9, 151.2]]:
		var e := _sun_elevation(ArrivalWorldRules.start_abs_h("spring", float(site[0]), float(site[1]), 2026),
			float(site[0]), float(site[1]))
		_check("lat %.1f: the sun is at the horizon at dawn (%.2f deg)" % [site[0], e], absf(e) < 2.5)
	var a := ArrivalWorldRules.start_abs_h("summer", 48.3, -122.2, 2026)
	var b := ArrivalWorldRules.start_abs_h("winter", 48.3, -122.2, 2026)
	_check("the winter dawn is later in the day than the summer dawn at 48 N",
		(b - floorf(b / 24.0) * 24.0) > (a - floorf(a / 24.0) * 24.0) + 2.0)


# --- the template -------------------------------------------------------------------

func _test_template() -> void:
	var t := FirstArrivalKit.template()
	_check("the template parses", not t.is_empty() and str(t.get("template", "")) == "starshade_v1")
	_check("ten people, a week, from dawn", int(t["people"]) == 10 and str(t["provision"]) == "week" and str(t["start"]) == "dawn")
	var hab: Dictionary = {}
	for n in (t["nodes"] as Array):
		if str((n as Dictionary)["id"]) == "hab":
			hab = n
	_check("the habitat holds 10 and is pop-driven",
		int((hab.get("set", {}) as Dictionary).get("occupants", 0)) == 10 and bool((hab["set"] as Dictionary).get("pop_driven", false)))
	_check("the labour is the crew's", not bool(t.get("infinite_labor", true)))
	var w: Dictionary = t["world"]
	_check("a bus, a truck and a van", (w["vehicles"] as Array).size() == 3)
	_check("a gate and a structure spot", w.has("gate") and w.has("structure"))
	# Every preset the template names is in the library.
	var Builder := load("res://core/simkit/simkit_builder.gd")
	var missing := 0
	for n in (t["nodes"] as Array):
		if (Builder.find_preset(str((n as Dictionary)["preset"])) as Dictionary).is_empty():
			missing += 1
	_check("every node's preset is in the library", missing == 0)
	for v in (w["vehicles"] as Array):
		if (v as Dictionary).has("preset"):
			_check("vehicle preset %s exists" % str(v["preset"]),
				str(VehiclePresets.builtin(str(v["preset"])).get("type", "")) != "" and VehicleCatalog.TYPES.has(str(VehiclePresets.builtin(str(v["preset"])).get("type", ""))))


# --- the kit --------------------------------------------------------------------------

func _test_kit() -> void:
	var units := FirstArrivalKit.units()
	var by_id := {}
	for u in units:
		by_id[str((u as Dictionary)["id"])] = u
	_check("four unit kinds", units.size() == 4 and by_id.has("frame") and by_id.has("controller")
		and by_id.has("battery") and by_id.has("shiftpod"))
	var panels := FirstArrivalKit.frame_panels()
	_check("the Constellation carries 60 panels, 6 kW", int(panels["count"]) == 60 and absf(float(panels["watts"]) - 6000.0) < 1.0)
	var fs: Dictionary = (by_id["frame"] as Dictionary)["spec"]
	_check("the frame crate is five bundles and 60 panels (about 1.5 t)", float(fs["mass_kg"]) > 1200.0 and float(fs["mass_kg"]) < 3000.0,
		str(fs.get("mass_kg")))
	_check("the frame block is 2 across and 3 high",
		float(fs["d_m"]) > 1.5 and float(fs["h_m"]) > 2.0 and float(fs["w_m"]) > 2.3)
	_check("the frame is a forklift load, not a hand carry",
		PackKitter.handling_for(float(fs["mass_kg"])) == "forklift" and not bool((by_id["frame"] as Dictionary)["hand_carry"]))
	for id in ["controller", "battery", "shiftpod"]:
		var sp: Dictionary = (by_id[id] as Dictionary)["spec"]
		_check("%s crate is at most 60 kg (%.1f)" % [id, float(sp["mass_kg"])],
			float(sp["mass_kg"]) <= 60.0 and bool((by_id[id] as Dictionary)["hand_carry"]))
	_check("four battery modules of about 2.5 kWh and 30 kg each",
		int((by_id["battery"] as Dictionary)["count"]) == 4
		and absf(float(((by_id["battery"] as Dictionary)["spec"] as Dictionary)["mass_kg"]) - 35.0) < 8.0)
	_check("the battery bank is 2.56 kWh",
		absf(float(BankDesign.graph_specs(BankDesign.solve(FirstArrivalKit.battery_bank())).get("kwh", 0.0)) - 2.56) < 0.1)
	_check("three shiftpods", int((by_id["shiftpod"] as Dictionary)["count"]) == 3)
	# The records carry what places the right thing.
	var fr: Dictionary = (by_id["frame"] as Dictionary)["record"]
	_check("the frame record carries the Constellation and its own crate",
		(fr["linkage_spec"] as Dictionary).has("structure") and (fr["packed_spec_override"] as Dictionary).has("mass_kg"))
	_check("the frame record's crate is what packed_spec_for_record answers",
		absf(float(PlacedPropRuntime.packed_spec_for_record({"model_id": "linkage_structure", "packed_spec_override": fr["packed_spec_override"]})["mass_kg"]) - float(fs["mass_kg"])) < 0.01)
	_check("without the override a linkage record is one bundle",
		float(PlacedPropRuntime.packed_spec_for_record({"model_id": "linkage_structure", "linkage_spec": fr["linkage_spec"]})["mass_kg"]) < float(fs["mass_kg"]) / 3.0)
	_check("the controller record is a controller design", (by_id["controller"]["record"] as Dictionary).has("controller_spec"))
	_check("the battery record is a bank design", (by_id["battery"]["record"] as Dictionary).has("battery_bank_spec"))
	_check("units are cached and equal on a second ask", JSON.stringify(FirstArrivalKit.units()) == JSON.stringify(units))


func _test_trucks_and_stow() -> void:
	var plan := FirstArrivalKit.plan_trucks()
	_check("the kit fits the trucks", bool(plan["ok"]) and (plan["overflow"] as Array).is_empty())
	var trucks: Array = plan["trucks"]
	# PINNED: the 26 ft Freightliner box takes the whole kit; a second truck
	# would appear only if a crate stopped fitting.
	_check("one 26 ft cargo truck carries the whole kit", trucks.size() == 1, str(trucks.size()))
	var n := 0
	for t in trucks:
		n += ((t as Dictionary)["unit_ids"] as Array).size()
	_check("all nine crates are placed (frame, controller, 4 batteries, 3 shiftpods)", n == 9, str(n))
	_check("the payload is not over the truck's rating", bool((trucks[0] as Dictionary)["payload_ok"]))
	var bay: Dictionary = (trucks[0] as Dictionary)["bay"]
	var stow := UnpackScenario.stow_plan("first_arrival_kit", bay)
	_check("stow_plan places every crate in the truck's bay", bool(stow["ok"]) and (stow["overflow"] as Array).is_empty()
		and (stow["placements"] as Array).size() == 9, str((stow["placements"] as Array).size()))
	_check("stow_plan is deterministic", JSON.stringify(stow) == JSON.stringify(UnpackScenario.stow_plan("first_arrival_kit", bay)))
	var ts := FirstArrivalKit.truck_spec()
	_check("the truck is a box truck on a heavy chassis, a longer taller box",
		str(ts["type"]) == "box_truck" and str(ts["chassis_id"]) == "freightliner_m2"
		and float((ts["body"] as Dictionary)["length_m"]) > 7.0)
	_check("a second truck is named apart", str(FirstArrivalKit.truck_spec({}, 1)["name"]).ends_with(" 2"))
	_check("the 16 ft NPR box does NOT take the frame",
		not _fits_in(VehicleCargo.bay(VehicleDesign.solve(VehicleSpec.default_spec("box_truck"))), "frame"))
	# A bigger kit asks for another truck.
	var big := FirstArrivalKit.template()["kit"] as Dictionary
	big["shiftpods"] = 80
	var plan2 := FirstArrivalKit.plan_trucks(big)
	_check("a kit with eighty shiftpods needs more than one truck", bool(plan2["ok"]) and (plan2["trucks"] as Array).size() >= 2,
		str((plan2["trucks"] as Array).size()))


func _fits_in(bay: Dictionary, unit_id: String) -> bool:
	var sp := FirstArrivalKit.unit_spec(unit_id)
	sp["this_side_up"] = true
	var res := PackSolver.solve(bay, [sp])
	return (res["placements"] as Array).size() == 1


# --- supplies and beds ---------------------------------------------------------------

func _test_supplies_and_beds() -> void:
	var t := FirstArrivalKit.template()
	var sup := CampProvisioning.supply(int(t["people"]), str(t["provision"]))
	var daily := CampProvisioning.rates_per_day(10)
	var week := CampProvisioning.preset("week")
	_check("a week is seven days", absf(float(week["days"]) - 7.0) < 1e-6)
	for kind in ["water", "food", "biomass"]:
		var want := snappedf(float(daily[kind]) * 7.0 * float(week["margin"]), 0.5)
		_check("the week's %s tank = rate x 7 days x margin (%.1f)" % [kind, want],
			absf(float((sup[kind] as Dictionary)["capacity"]) - want) < 1e-6)
		_check("%s starts full" % kind, absf(float(sup[kind]["stock"]) - float(sup[kind]["capacity"])) < 1e-6)
	_check("the wastes start empty and have room for the week", float(sup["greywater"]["stock"]) == 0.0
		and float(sup["greywater"]["capacity"]) > 0.0)
	_check("about 25 % margin on the week", absf(float(week["margin"]) - 1.25) < 1e-6)
	var tmpl_world := t["world"] as Dictionary
	var presets: Array = []
	for v in (tmpl_world["vehicles"] as Array):
		if (v as Dictionary).has("preset"):
			presets.append(str(v["preset"]))
	var beds := FirstArrivalKit.beds(presets, int((t["kit"] as Dictionary)["shiftpods"]))
	_check("beds for the whole crew in the vehicles plus shiftpods (%d)" % beds, beds >= 10)
	_check("the vehicles alone do not sleep ten (so the shiftpods matter)", FirstArrivalKit.beds(presets, 0) < 10)


# --- the build order -----------------------------------------------------------------

func _test_build_order() -> void:
	var items: Array = []
	for u in FirstArrivalKit.units():
		var uu: Dictionary = u
		for k in int(uu["count"]):
			items.append({"id": "%s_%d" % [str(uu["id"]), k], "model_id": str(uu["model_id"]),
				"label": str(ModelCatalog.find(str(uu["model_id"])).get("label", str(uu["label"])))})
	var order := SiteBuildQueue.default_order(items)
	var last_power := -1
	var first_shelter := 9999
	for i in order.size():
		var it: Dictionary = {}
		for x in items:
			if str((x as Dictionary)["id"]) == str(order[i]):
				it = x
		var cat := SiteBuildQueue.category_of(it)
		if cat == "power":
			last_power = i
		elif cat == "shelter":
			first_shelter = mini(first_shelter, i)
	_check("the deploy order is power first, shelter after", last_power >= 0 and last_power < first_shelter,
		"%d %d %s" % [last_power, first_shelter, str(order)])
	_check("the controller crate counts as power", SiteBuildQueue.category_of(
		{"model_id": "ctrllab_unit", "label": "Controller"}) == "power")
	_check("a battery module counts as power", SiteBuildQueue.category_of(
		{"model_id": "batterylab_bank", "label": "Battery bank"}) == "power")
	_check("a shiftpod counts as shelter", SiteBuildQueue.category_of(
		{"model_id": "shiftpod", "label": "Shiftpod"}) == "shelter")
	_check("a pack-up reads the same list reversed (power last)",
		(SiteBuildQueue.effective_order([], items, SiteDeploySchedule.ACTION_PACKUP)[0] as String).begins_with("shiftpod"))


# --- the real-rules lock --------------------------------------------------------------

func _test_rules_lock() -> void:
	_check("real rules are real", bool(ArrivalWorldRules.effective_test_prefs("real")["real"]))
	_check("a world that turned the lock off is not", not bool(ArrivalWorldRules.effective_test_prefs("off")["real"]))
	_check("a running arrival locks", ArrivalWorldRules.rules_lock({"state": "running", "rules": "real"}))
	_check("a running arrival with the lock off does not", not ArrivalWorldRules.rules_lock({"state": "running", "rules": "off"}))
	_check("an offered or declined world does not lock",
		not ArrivalWorldRules.rules_lock({"state": "offered", "rules": "real"})
		and not ArrivalWorldRules.rules_lock({"state": "declined", "rules": "real"}))
	_check("a world with no record does not lock", not ArrivalWorldRules.rules_lock({}))
	PopTestPrefs.reset_defaults()
	PopTestPrefs.set_ideal_supply(false)
	PopTestPrefs.set_easy_override(true)
	_check("with the testing switch on, ideal supply reads on", PopTestPrefs.ideal_supply() and PopTestPrefs.no_departures())
	PopTestPrefs.set_real_rules(true)
	_check("under real rules the guardrails read off",
		not PopTestPrefs.ideal_supply() and not PopTestPrefs.ignore_capacity() and not PopTestPrefs.no_departures()
		and not PopTestPrefs.mute_alarms() and not PopTestPrefs.any_active() and not PopTestPrefs.saved_ideal_supply())
	_check("a habitat's own infinite supply is its own switch and still works", PopTestPrefs.habitat_ideal("infinite"))
	PopTestPrefs.set_real_rules(false)
	_check("lifting the lock brings the switches back", PopTestPrefs.ideal_supply() and PopTestPrefs.no_departures())
	PopTestPrefs.reset_defaults()
	_check("with nothing set the switches are off (the lock changes nothing)",
		not PopTestPrefs.ideal_supply() and not PopTestPrefs.real_rules())


# --- the packed electrical gate (already there: this pins it) ---------------------------

func _test_packed_gate() -> void:
	var model := GraphModel.new()
	var plain := {"id": "bat_a", "type": "battery", "scope_id": "root", "x": 0.0, "y": 0.0,
		"width": 100.0, "height": 80.0, "specs": {"kwh": 2.56, "voltage": 51.2}}
	var crated := {"id": "bat_b", "type": "battery", "scope_id": "root", "x": 200.0, "y": 0.0,
		"width": 100.0, "height": 80.0, "specs": {"kwh": 2.56, "voltage": 51.2, "packed_3d": true}}
	model.add_item(plain)
	model.add_item(crated)
	_check("an item with no packed flag is not packed", not GraphDcElectrical.is_packed(model.get_item("bat_a")))
	_check("a crated battery is packed", GraphDcElectrical.is_packed(model.get_item("bat_b")))
	_check("an uncrated battery is a net terminal", GraphDcElectrical._net_key(model, "bat_a", "positive") != "")
	_check("a crated battery is open-circuit (no net key)", GraphDcElectrical._net_key(model, "bat_b", "positive") == "")
	# Clearing the flag brings it back: the gate is the flag and nothing else.
	var sp: Dictionary = (model.get_item("bat_b").get("specs", {}) as Dictionary).duplicate(true)
	sp.erase("packed_3d")
	model.update_item("bat_b", {"specs": sp})
	_check("unpacking it restores its terminal", GraphDcElectrical._net_key(model, "bat_b", "positive") != "")


# --- the convoy camera and the lead vehicle ------------------------------------------------

func _test_convoy() -> void:
	_test_arrival_camera()
	# The lead vehicle: of two on the road the one that started first.
	var gate := Vector2(0.0, 120.0)
	var a1 := VehicleDrive.make(gate, Vector2(0.0, 0.0), 0.0, 100.0, [], Vector2(0.0, 212.0))
	var a2 := VehicleDrive.make(gate, Vector2(8.0, 0.0), 0.0, 100.05, [], Vector2(0.0, 212.0))
	var recs: Array = [
		{"id": "late", "x": 8.0, "z": 0.0, "yaw": 0.0, "arrival": a2},
		{"id": "first", "x": 0.0, "z": 0.0, "yaw": 0.0, "arrival": a1},
		{"id": "idle", "x": 30.0, "z": 0.0, "yaw": 0.0}]
	var mid := 100.0 + VehicleDrive.duration_h(a1) * 0.5
	var lead := FirstArrival.lead_driving(recs, mid)
	_check("the lead is the vehicle that started first", str(lead.get("id", "")) == "first", str(lead))
	_check("before anyone starts there is no lead", FirstArrival.lead_driving(recs, 99.0).is_empty())
	_check("when everyone has parked there is no lead",
		FirstArrival.lead_driving(recs, 100.1 + VehicleDrive.duration_h(a1) + VehicleDrive.duration_h(a2)).is_empty())
	_check("a parked vehicle with no arrival is never the lead", str(FirstArrival.lead_driving([recs[2]], mid).get("id", "x")) == "x")


## The arrival camera's framing (F-041 P9): pure functions of the lead's pose.
func _test_arrival_camera() -> void:
	var AC := ArrivalCamera
	# The chase: a vehicle at (10, 5, 20) heading north (-Z), camera on its left.
	var pos := Vector3(10.0, 5.0, 20.0)
	var c := AC.chase_rig(pos, 0.0, -1.0)
	var eye: Vector3 = c["eye"]
	_check("chase: the camera is behind the lead", absf(eye.z - (20.0 + AC.CHASE_BACK_M)) < 1e-3)
	_check("chase: low over the road", absf(eye.y - (5.0 + AC.CHASE_UP_M)) < 1e-4)
	_check("chase: on the road's side (left where traffic keeps right)", absf(eye.x - (10.0 - AC.CHASE_SIDE_M)) < 1e-3)
	_check("chase: it looks past the vehicle down the road", (c["target"] as Vector3).z < pos.z - 1.0)
	var c_left := AC.chase_rig(pos, 0.0, 1.0)
	_check("chase: where traffic keeps left it is on the right", (c_left["eye"] as Vector3).x > pos.x)
	var turned := AC.chase_rig(Vector3.ZERO, PI * 0.5, -1.0)
	_check("chase: turned with the vehicle it stays behind it",
		((turned["eye"] as Vector3) - Vector3.UP * AC.CHASE_UP_M).dot(AC.forward(PI * 0.5)) < -AC.CHASE_BACK_M + 0.01)
	var xf := AC.look(eye, c["target"])
	_check("the camera looks at its target", (-xf.basis.z).dot(((c["target"] as Vector3) - eye).normalized()) > 0.9999)
	_check("looking straight down still gives a camera", AC.look(Vector3(0, 10, 0), Vector3.ZERO).basis.determinant() > 0.9)
	# The crane: nothing far out, all of it at the stop, never backwards.
	_check("crane: not begun far from the stop", AC.crane_k(AC.CRANE_M + 5.0) == 0.0 and AC.crane_k(INF) == 0.0)
	_check("crane: complete at the stop", absf(AC.crane_k(0.0) - 1.0) < 1e-6)
	var mono := true
	var prev := 0.0
	for i in 46:
		var k := AC.crane_k(AC.CRANE_M - float(i))
		if k < prev - 1e-9:
			mono = false
		prev = k
	_check("crane: it only ever advances as the lead closes in", mono)
	# The whole shot: phases in order, no jump in the camera.
	var focus := Vector3(10.0, 5.0, -80.0)
	var ctx := {"heading": 0.0, "focus": focus, "stop_yaw": 0.0, "side": -1.0}
	var far := ctx.duplicate()
	far.merge({"pos": Vector3(10.0, 5.0, 60.0), "rem_m": 140.0})
	_check("far from the stop the shot is the chase", str(AC.frame(far)["phase"]) == AC.PHASE_CHASE)
	var near := ctx.duplicate()
	near.merge({"pos": Vector3(10.0, 5.0, -60.0), "rem_m": 20.0})
	var fn := AC.frame(near)
	_check("near the stop it is the crane", str(fn["phase"]) == AC.PHASE_CRANE)
	_check("the crane is higher than the chase", (fn["eye"] as Vector3).y > 5.0 + AC.CHASE_UP_M + 1.0)
	_check("and narrows the lens", float(fn["fov"]) < AC.CHASE_FOV and float(fn["fov"]) > AC.SETTLE_FOV)
	var worst := 0.0
	var last_eye := Vector3.INF
	for i in 141:
		var rem := 140.0 - float(i)
		var f := ctx.duplicate()
		f.merge({"pos": Vector3(10.0, 5.0, -80.0 + rem), "rem_m": rem})
		var e: Vector3 = AC.frame(f)["eye"]
		if last_eye != Vector3.INF:
			worst = maxf(worst, e.distance_to(last_eye))
		last_eye = e
	_check("a metre of driving never moves the camera more than 2 m", worst < 2.0, "%.2f" % worst)
	var at_stop := ctx.duplicate()
	at_stop.merge({"pos": focus, "rem_m": 0.0})
	var stopped := ctx.duplicate()
	stopped.merge({"pos": focus, "rem_m": 0.0, "stopped": true, "settle_s": 0.0})
	var fs := AC.frame(stopped)
	_check("stopped, the shot is the settle", str(fs["phase"]) == AC.PHASE_SETTLE)
	_check("the crane ends exactly where the settle begins",
		(AC.frame(at_stop)["eye"] as Vector3).distance_to(fs["eye"]) < 1e-3
		and (AC.frame(at_stop)["target"] as Vector3).distance_to(fs["target"]) < 1e-3)
	_check("the settle is high over the stop", absf((fs["eye"] as Vector3).y - (5.0 + AC.SETTLE_UP_M)) < 1e-4)
	_check("and looks at it", (fs["target"] as Vector3).distance_to(focus + Vector3.UP * AC.SETTLE_AIM_UP_M) < 1e-4)
	stopped["settle_s"] = 600.0
	var late: Vector3 = AC.frame(stopped)["eye"]
	var d0 := Vector2((fs["eye"] as Vector3).x - focus.x, (fs["eye"] as Vector3).z - focus.z)
	var d1 := Vector2(late.x - focus.x, late.z - focus.z)
	_check("the settle drifts round the stop at one distance", absf(d0.length() - d1.length()) < 1e-3)
	_check("and never past its limit", absf(d0.angle_to(d1)) <= deg_to_rad(AC.DRIFT_MAX_DEG) + 1e-4 and absf(d0.angle_to(d1)) > 0.3)
	# A wall where the plain rig stands: the settle turns or lifts clear of it.
	var wall_x := (fs["eye"] as Vector3).x
	var wall := func(e: Vector3, t: Vector3) -> bool:
		# A building 25 m tall over every x beyond halfway to the plain eye.
		var lo := minf(e.x, t.x)
		var hi := maxf(e.x, t.x)
		var mid := (focus.x + wall_x) * 0.5
		if wall_x > focus.x:
			return not (hi >= mid and maxf(e.y, t.y) < 25.0)
		return not (lo <= mid and maxf(e.y, t.y) < 25.0)
	var all_clear := func(_e: Vector3, _t: Vector3) -> bool: return true
	_check("an open site keeps the plain settle",
		float(AC.choose_settle(focus, 0.0, -1.0, all_clear)["turn"]) == 0.0
		and float(AC.choose_settle(focus, 0.0, -1.0, all_clear)["up"]) == AC.SETTLE_UP_M)
	var pk := AC.choose_settle(focus, 0.0, -1.0, wall)
	var sp := AC.settle_rig(focus, 0.0, -1.0, 0.0, pk)
	_check("a building in the way moves the settle", float(pk["turn"]) != 0.0 or float(pk["up"]) > AC.SETTLE_UP_M)
	_check("and the moved eye sees the stop", bool(wall.call(sp["eye"], sp["target"])))
	var spd := AC.settle_rig(focus, 0.0, -1.0, deg_to_rad(AC.DRIFT_MAX_DEG), pk)
	_check("its drift stays clear too", float(pk["drift"]) == 0.0 or bool(wall.call(spd["eye"], spd["target"])))
	var with_pick := stopped.duplicate()
	with_pick["pick"] = pk
	with_pick["settle_s"] = 0.0
	_check("the shot uses the chosen settle", (AC.frame(with_pick)["eye"] as Vector3).distance_to(sp["eye"]) < 1e-3)
	_check("the settle holds while vehicles are still coming", not AC.settle_over(10.0, -1.0))
	_check("it ends a few seconds after the last is here", AC.settle_over(10.0, AC.SETTLE_HOLD_S))
	_check("and at its longest whatever comes", AC.settle_over(AC.SETTLE_MAX_S, -1.0))
	# The outro: from the shot's view to the player's camera.
	var a := AC.look(Vector3(0, 9, 0), Vector3(0, 0, -10))
	var b := Transform3D(Basis.IDENTITY, Vector3(30, 1.7, 5))
	var o0 := AC.outro(a, 46.0, b, 75.0, 0.0)
	var o1 := AC.outro(a, 46.0, b, 75.0, 1.0)
	_check("the outro starts on the shot's view", (o0["xf"] as Transform3D).origin.distance_to(a.origin) < 1e-4 and absf(float(o0["fov"]) - 46.0) < 1e-4)
	_check("and ends on the player's camera", (o1["xf"] as Transform3D).origin.distance_to(b.origin) < 1e-4
		and (o1["xf"] as Transform3D).basis.is_equal_approx(b.basis) and absf(float(o1["fov"]) - 75.0) < 1e-4)
	# Where a vehicle stops, and the convoy's order and focus.
	var gate := Vector2(0.0, 120.0)
	var a1 := VehicleDrive.make(gate, Vector2(0.0, 0.0), 0.0, 100.0, [], Vector2(0.0, 212.0))
	var a2 := VehicleDrive.make(gate, Vector2(8.0, 0.0), 0.0, 100.01, [], Vector2(0.0, 212.0))
	var a3 := VehicleDrive.make(gate, Vector2(300.0, 0.0), 0.0, 100.02, [], Vector2(0.0, 212.0))
	var recs: Array = [
		{"id": "second", "x": 8.0, "z": 0.0, "yaw": 0.0, "arrival": a2},
		{"id": "first", "x": 0.0, "z": 0.0, "yaw": 0.0, "arrival": a1},
		{"id": "far", "x": 300.0, "z": 0.0, "yaw": 0.0, "arrival": a3},
		{"id": "idle", "x": 30.0, "z": 0.0, "yaw": 0.0}]
	var st := AC.stop_of(recs[1])
	_check("a vehicle with no drop-off stops in its spot", (st["pos"] as Vector2).distance_to(Vector2.ZERO) < 1e-4
		and absf(float(st["here_h"]) - VehicleDrive.park_h(a1)) < 1e-9)
	_check("at the end of its route", absf(float(st["s"]) - float(VehicleDrive.plan(a1)["length"])) < 1e-6)
	var conv := AC.convoy_of(recs, 100.0)
	_check("the convoy is the vehicles still to arrive, first off first",
		conv.size() == 3 and str(conv[0]["id"]) == "first" and str(conv[2]["id"]) == "far", str(conv.size()))
	_check("a vehicle already in its spot is not in it", AC.convoy_of(recs, VehicleDrive.park_h(a1) + 0.001).size() == 2)
	_check("the focus is the middle of the stops near the lead's", AC.focus_of(conv).distance_to(Vector2(4.0, 0.0)) < 1e-4)
	# The convoy look: lights at dawn, and the ARRIVE keeps its headway.
	_check("drive lights are on at dawn and at night",
		VehicleDriveLights.level_for(0.0) == 1.0 and VehicleDriveLights.level_for(-0.5) == 1.0)
	_check("and off in daylight", VehicleDriveLights.level_for(sin(deg_to_rad(20.0))) == 0.0)
	var lp := VehicleDriveLights.points({"length_m": 8.0, "width_m": 2.4})
	_check("headlamps at the front, tail lamps at the rear",
		(lp["head"][0] as Vector3).z < -3.9 and (lp["tail"][0] as Vector3).z > 3.9 and (lp["head"] as Array).size() == 2)
	var srec := SiteDeploySchedule.empty()
	SiteDeploySchedule.add_event(srec, SiteDeploySchedule.ACTION_ARRIVE, 100.0)
	SiteDeploySchedule.event_of(srec, SiteDeploySchedule.ACTION_ARRIVE)["spacing_h"] = FirstArrival.CONVOY_HEADWAY_H
	var kept := SiteDeploySchedule.event_of(SiteDeploySchedule.normalize(srec), SiteDeploySchedule.ACTION_ARRIVE)
	_check("the ARRIVE event keeps the convoy's headway through a save",
		absf(float(kept.get("spacing_h", 0.0)) - FirstArrival.CONVOY_HEADWAY_H) < 1e-9)
	_check("the convoy sets off closer together than the default",
		FirstArrival.CONVOY_HEADWAY_H < VehicleDrive.DEFAULT_SPACING_H and FirstArrival.CONVOY_HEADWAY_H > 0.0)


## The convoy leaving (P10): board, pull out, chase, watch, in that order and
## without a jump; the order vehicles pull out in.
func _test_convoy_out() -> void:
	var AC := ArrivalCamera
	var focus := Vector3(0.0, 2.0, 0.0)
	var hold := Vector3(40.0, 5.0, -100.0)
	var wt := Vector3(60.0, 3.0, -160.0)
	var base := {"focus": focus, "board_yaw": 0.0, "side": -1.0, "settle_s": 4.0, "heading": 0.3,
		"watch_m": 100.0, "hold_eye": hold, "watch_target": wt}
	var at := func(s_m: float) -> Dictionary:
		var c := base.duplicate()
		c["started"] = true
		c["s_m"] = s_m
		# The lead on a straight road heading -Z from the focus.
		c["pos"] = Vector3(0.0, 2.0, -s_m)
		c["heading"] = 0.0
		return AC.frame_out(c)
	var board := AC.frame_out(base)
	_check("before the lead moves the camera holds the board view", str(board["phase"]) == AC.PHASE_BOARD
		and (board["target"] as Vector3).distance_to(focus + Vector3.UP * AC.SETTLE_AIM_UP_M) < 1e-4)
	var same := AC.settle_rig(focus, 0.0, -1.0, AC.drift_rad(4.0))
	_check("the board view is the settle rig, drifted", (board["eye"] as Vector3).distance_to(same["eye"]) < 1e-4)
	var order: Array = []
	var prev_eye: Vector3 = board["eye"]
	var worst := 0.0
	var s := 0.0
	while s <= 130.0:
		var fr: Dictionary = at.call(s)
		if order.is_empty() or str(order[order.size() - 1]) != str(fr["phase"]):
			order.append(str(fr["phase"]))
		# The eye moves no further than the lead does (plus the arc and the swing).
		worst = maxf(worst, (fr["eye"] as Vector3).distance_to(prev_eye))
		prev_eye = fr["eye"]
		s += 0.5
	_check("the phases come in order: pull out, chase, watch",
		order == [AC.PHASE_PULLOUT, AC.PHASE_CHASE, AC.PHASE_WATCH], str(order))
	_check("the pull-out starts on the board view", (at.call(0.0)["eye"] as Vector3).distance_to(board["eye"]) < 1e-4
		and absf(float(at.call(0.0)["fov"]) - AC.SETTLE_FOV) < 1e-4)
	var c30 := AC.chase_rig(Vector3(0.0, 2.0, -AC.PULL_M), 0.0, -1.0)
	_check("and ends on the chase", (at.call(AC.PULL_M)["eye"] as Vector3).distance_to(c30["eye"]) < 1e-4
		and str(at.call(AC.PULL_M)["phase"]) == AC.PHASE_CHASE)
	_check("the eye never jumps on the way out (worst %.2f m per half metre driven)" % worst, worst < 2.5)
	_check("the watch stops at the hold and looks at its target",
		(at.call(100.0)["eye"] as Vector3).distance_to(hold) < 1e-4
		and (at.call(100.0)["target"] as Vector3).distance_to(wt) < 1e-4
		and (at.call(INF)["eye"] as Vector3).distance_to(hold) < 1e-4)
	_check("a short route is chased all the way, a long one watched from part way",
		is_inf(AC.watch_m_for(80.0)) and AC.watch_m_for(400.0) == AC.WATCH_M
		and AC.watch_m_for(140.0) >= AC.PULL_M + AC.WATCH_BLEND_M and AC.watch_m_for(140.0) < AC.WATCH_M)
	_check("the watch lasts while vehicles are leaving, then a moment more",
		not AC.watch_over(10.0, -1.0) and AC.watch_over(10.0, AC.WATCH_HOLD_S) and AC.watch_over(AC.WATCH_MAX_S, -1.0))
	# The order they pull out in.
	var gate := Vector2(0.0, 300.0)
	var d1 := VehicleDrive.make_out(gate, Vector2(0.0, 0.0), 0.0, 200.0 + FirstArrival.CONVOY_HEADWAY_H)
	var d2 := VehicleDrive.make_out(gate, Vector2(8.0, 0.0), 0.0, 200.0)
	var recs: Array = [
		{"id": "bus", "x": 0.0, "z": 0.0, "yaw": 0.0, "departure": d1},
		{"id": "truck", "x": 8.0, "z": 0.0, "yaw": 0.0, "departure": d2},
		{"id": "van", "x": 16.0, "z": 0.0, "yaw": 0.0},
		{"id": "other", "x": 50.0, "z": 0.0, "yaw": 0.0, "departure": d2}]
	var out := AC.convoy_out_of(recs, ["bus", "truck", "van"])
	_check("the leaving convoy is the boarded vehicles, first to pull out first, the unscheduled last",
		out.size() == 3 and str(out[0]["id"]) == "truck" and str(out[1]["id"]) == "bus" and str(out[2]["id"]) == "van",
		str(out.map(func(c): return c["id"])))
	_check("the board view starts before the last one boards", AC.BOARD_LEAD_S > NpcBoarding.DOOR_LEAD_S)
	var open_sky := func(_a: Vector3, _b: Vector3) -> bool: return true
	var bp := AC.choose_settle(focus, 0.0, -1.0, open_sky, AC.BOARD_BACKS_M, AC.BOARD_UPS_M)
	var be: Vector3 = AC.settle_rig(focus, 0.0, -1.0, 0.0, bp)["eye"]
	var se: Vector3 = AC.settle_rig(focus, 0.0, -1.0)["eye"]
	_check("the board view stands lower and closer than the arrival settle (%.1f m up against %.1f m)" % [be.y - focus.y, se.y - focus.y],
		be.y < se.y and be.distance_to(focus) < se.distance_to(focus))


# --- the world block and the scenario ----------------------------------------------------

func _test_world_block() -> void:
	var t := FirstArrivalKit.template()
	var trucks1 := [{"spec": FirstArrivalKit.truck_spec(), "unit_ids": []}]
	var w1 := FirstArrival.world_block(t, trucks1)
	_check("one truck: bus, truck, van", (w1["vehicles"] as Array).size() == 3
		and (w1["vehicles"][1] as Dictionary).has("spec") and (w1["vehicles"][0] as Dictionary).has("preset"))
	var trucks2 := [{"spec": FirstArrivalKit.truck_spec(), "unit_ids": []}, {"spec": FirstArrivalKit.truck_spec({}, 1), "unit_ids": []}]
	var w2 := FirstArrival.world_block(t, trucks2)
	_check("two trucks: four vehicles, the second beside the first",
		(w2["vehicles"] as Array).size() == 4 and float(w2["vehicles"][2]["at"][0]) > float(w2["vehicles"][1]["at"][0]))
	_check("the first truck follows the bus in the list", FirstArrival.truck_vehicle_index(t, 0) == 1
		and FirstArrival.truck_vehicle_index(t, 1) == 2)
	var h0 := FirstArrival.crate_home(t, "battery", 0)
	var h1 := FirstArrival.crate_home(t, "battery", 1)
	_check("battery modules stand in a row 1.2 m apart", absf(float(h1["at"][0]) - float(h0["at"][0]) - 1.2) < 1e-6
		and float(h0["at"][1]) == float(h1["at"][1]))
	_check("the frame stands on the structure spot", (FirstArrival.crate_home(t, "frame", 0)["at"] as Array) == (t["world"]["structure"]["at"] as Array))
	_check("shiftpods are spaced along a row", float(FirstArrival.crate_home(t, "shiftpod", 2)["at"][0])
		> float(FirstArrival.crate_home(t, "shiftpod", 0)["at"][0]) + 5.0)


func _test_scenario_and_defs() -> void:
	_check("the scenario is listed", UnpackScenario.scenario_ids().has("first_arrival_kit"))
	var sc := UnpackScenario.find("first_arrival_kit")
	var n := 0
	for u in (sc["units"] as Array):
		n += int((u as Dictionary)["count"])
	_check("it has nine crates", n == 9)
	_check("every scenario unit names a kit unit", (sc["units"] as Array).all(func(u): return not FirstArrivalKit.unit_named(str((u as Dictionary)["kit_unit"])).is_empty()))
	_check("a kit unit's record is the placed prop's keys",
		(FirstArrivalKit.unit_record("frame")).has("linkage_spec") and FirstArrivalKit.unit_record("nope").is_empty())
	var def := PackDefs.find("first_arrival_kit")
	_check("the PackDefs kit has the four kinds", not def.is_empty() and (def["units"] as Array).size() == 4)
	var real := PackDefs.realize("first_arrival_kit")
	var q := 0
	for u in real:
		q += int((u as Dictionary).get("qty", 1))
	_check("realized, it is nine crates' worth", q == 9, str(q))
	_check("the starshade kit scenario is untouched", UnpackScenario.scenario_for_kit("starshade_kit") == "starshade_kit")


# --- camp growth (P14) ---------------------------------------------------------------

func _test_growth() -> void:
	var M := ArrivalMilestones
	var st := {"state": "running", "last_park": 1000.0, "growth": []}
	var good := {"now_h": 1000.0 + M.GROWTH_FIRST_AFTER_H + 1.0, "morale": 0.9, "roster": 10,
		"free_beds": 2, "days_remaining": 5.0, "phase": "ok", "k": 2}
	_check("growth: a thriving camp after its first day draws a vehicle", bool(M.growth_due(st, good)["due"]))
	var g := good.duplicate()
	g["now_h"] = 1010.0
	_check("growth: not the day the convoy parks", not bool(M.growth_due(st, g)["due"]))
	g = good.duplicate()
	g["morale"] = NpcPeak.ELIGIBLE_MORALE - 0.01
	_check("growth: not with morale under the peak level", not bool(M.growth_due(st, g)["due"]))
	g = good.duplicate()
	g["days_remaining"] = M.GROWTH_MIN_DAYS - 0.1
	_check("growth: not with stores under three days", not bool(M.growth_due(st, g)["due"]))
	g = good.duplicate()
	g["free_beds"] = -1
	_check("growth: not while people sleep without a bed", not bool(M.growth_due(st, g)["due"]))
	g = good.duplicate()
	g["phase"] = "warning"
	_check("growth: not while the crew talks of leaving", not bool(M.growth_due(st, g)["due"]))
	g = good.duplicate()
	g["roster"] = M.GROWTH_ROSTER_CAP - 1
	_check("growth: not past the roster cap", not bool(M.growth_due(st, g)["due"]))
	var st2 := st.duplicate(true)
	st2["growth"] = [{"at_h": float(good["now_h"]) - 10.0}]
	_check("growth: at most once every few days", not bool(M.growth_due(st2, good)["due"]))
	var g2 := good.duplicate()
	g2["now_h"] = float(good["now_h"]) - 10.0 + M.GROWTH_EVERY_H + 0.1
	_check("growth: due again once the gap has passed", bool(M.growth_due(st2, g2)["due"]))
	var full := st.duplicate(true)
	for i in M.GROWTH_MAX:
		(full["growth"] as Array).append({"at_h": 0.0})
	g2 = good.duplicate()
	g2["now_h"] = 1e6
	_check("growth: never more than the cap", not bool(M.growth_due(full, g2)["due"]))
	_check("growth: nothing before the opening runs",
		not bool(M.growth_due({"state": "offered", "last_park": 0.0}, g2)["due"]))
	var st3 := {"growth": [{"park_h": 50.0}, {"park_h": 80.0, "added": true}, {"park_h": 200.0}]}
	_check("growth: people are added once their vehicle is here, once",
		M.growth_to_add(st3, 100.0) == [0], str(M.growth_to_add(st3, 100.0)))
