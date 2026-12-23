extends SceneTree

## Offline checks for a house's backup power gear (F-061 P3a: HouseBackupParts,
## HouseBackupCheck): the service record, the meter and inlet only on an outside face and
## seated from the ground, the 20 ft rule, the cord's reach, the pad's slope, the panel's
## working space, the generator never in a garage or under a porch, a standby unit's
## 5 ft, the interlock breaker, and "Place for me".
## Run (after --import):
##   Godot --headless --path . --script core/house/house_backup_selftest.gd

const EXPECTED_CHECKS := 97

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_service()
	_test_outside()
	_test_openings()
	_test_cord()
	_test_pad()
	_test_panel_clear()
	_test_garage_and_porch()
	_test_standby()
	_test_transfer()
	_test_battery()
	_test_place_for_me()
	_test_mesh()
	_test_autowire()
	_test_no_openings()
	_test_deck()
	_test_tags()
	_test_pick_boxes()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_backup_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


## A 10 x 8 m house, outer face at x = +-5 and z = +-4, a window in the south wall
## (z = -4) at x = 0, a panel on an inner wall.
func _house() -> Dictionary:
	var poly := PackedVector2Array([Vector2(-5, -4), Vector2(5, -4), Vector2(5, 4), Vector2(-5, 4)])
	var d := HouseDoc.from_footprint(poly, 1)
	var plan := HouseDoc.storey(d, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.8), Vector2(0, 3.8), {"t": 0.12})
	var south := str(HouseFixtures.nearest_wall(plan, Vector2(0.0, -3.9))["wall"])
	var w: Dictionary = plan["walls"][south]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	var at := (Vector2(0.0, -4.0) - a).dot((b - a).normalized())
	HousePlan.add_opening(plan, south, at, 1.0, {"type": "window"})
	d = HouseDoc.normalize(d)
	var r := HouseFixtures.add(d, 0, "panel", Vector2(-0.2, 2.0))
	_ok(bool(r["ok"]), "a panel goes on the inner wall")
	return d


func _flat(_p: Vector2) -> float:
	return 0.0


func _issues(d: Dictionary, rule: String, level: String, ctx: Dictionary = {}) -> Array:
	var out: Array = []
	for i: Dictionary in HouseBackupCheck.run(d, ctx):
		if str(i["rule"]) == rule and (level == "" or str(i["level"]) == level):
			out.append(i)
	return out


func _window() -> Dictionary:
	return HouseBackupParts.openings(_house_cached)[0]


var _house_cached := {}


func _test_service() -> void:
	var d := _house()
	_house_cached = d
	var s := HouseBackupParts.of(d)
	_ok(str((s["transfer"] as Dictionary)["kind"]) == "none" and not bool((s["generator"] as Dictionary)["placed"])
		and is_equal_approx(float((s["generator"] as Dictionary)["cord_m"]), 9.1), "a house starts with no backup gear, a 30 ft cord")
	HouseBackupParts.place_generator(d, Vector2(1.0, -12.0), 0.0)
	var t := HouseBackupParts.of(JSON.parse_string(JSON.stringify(d)) as Dictionary)
	_ok(HouseBackupParts.gen_pos(t).is_equal_approx(Vector2(1.0, -12.0)) and bool((t["pad"] as Dictionary)["placed"]),
		"the generator and its pad survive a JSON round trip")
	_ok(HouseBackupParts.openings(d).size() == 1, "the house has one outside opening")


func _test_outside() -> void:
	var d := _house()
	var inside := HouseFixtures.add(d, 0, "meter", Vector2(4.85, 0.0))
	_ok(not bool(inside["ok"]) and str(inside["why"]).contains("outside"), "a meter is refused on the inside face")
	var outside := HouseFixtures.add(d, 0, "meter", Vector2(5.2, 0.0))
	_ok(bool(outside["ok"]), "a meter goes on the outside face")
	var low := func(_p: Vector2) -> float: return -0.6
	_ok(HouseBackupParts.seat(d, str(outside["id"]), low), "the meter is seated from the ground")
	var fx: Dictionary = HouseFixtures.find(d, str(outside["id"]))["fx"]
	_ok(is_equal_approx(float(fx["y"]), 0.9), "1.5 m over ground 0.6 m below the floor is 0.9 m over it (%.2f)" % float(fx["y"]))
	_ok(is_equal_approx(HouseBackupParts.height_over_ground(d, fx, low), 1.5), "its height over the ground reads back")
	var high := func(_p: Vector2) -> float: return 2.0
	_ok(_issues(d, "meter_h", "bad", {"ground_fn": high}).size() == 1, "a meter under the ground outside is bad")
	_ok(not bool(HouseFixtures.move(d, str(outside["id"]), Vector2(4.85, 1.0))["ok"]), "and cannot be moved inside")
	var fs := HouseDrop.free_spot(d, "svc:gen_inlet", 0, Vector2(0.0, -6.0), [])
	_ok(bool(fs["ok"]) and bool(HouseFixtures.check(d, 0, "gen_inlet", fs["centre"])["ok"]),
		"a click on the inlet card finds a spot on the outside face")


func _gen_at_distance(d: Dictionary, dist: float) -> void:
	var w: Dictionary = HouseBackupParts.openings(d)[0]
	var mid: Vector2 = ((w["a"] as Vector2) + (w["b"] as Vector2)) * 0.5
	var half := (HouseBackupParts.GEN_SIZE["portable"] as Vector3).z * 0.5
	HouseBackupParts.place_generator(d, mid + Vector2(0.0, -(dist + half)), 0.0)


func _test_openings() -> void:
	var d := _house()
	_gen_at_distance(d, 6.09)
	var bad := _issues(d, "openings", "bad")
	_ok(bad.size() == 1 and str(bad[0]["text"]).contains("window") and str(bad[0]["src"]) == HouseBackupCheck.SRC_CDC,
		"6.09 m from the window is too close, the CDC named")
	_gen_at_distance(d, 6.11)
	_ok(_issues(d, "openings", "bad").is_empty() and _issues(d, "openings", "info").size() == 1,
		"6.11 m passes, with the distance as a note")
	_ok(absf(HouseBackupParts.poly_seg_dist(HouseBackupParts.gen_poly(HouseBackupParts.of(d)),
		HouseBackupParts.openings(d)[0]["a"], HouseBackupParts.openings(d)[0]["b"]) - 6.11) < 0.005, "the distance is to the window's span")


func _test_cord() -> void:
	_ok(HouseBackupParts.cord_reaches(9.1, 7.9), "a 9.1 m cord spans 7.9 m")
	_ok(not HouseBackupParts.cord_reaches(9.1, 8.0), "but not 8.0 m")
	var d := _house()
	var r := HouseFixtures.add(d, 0, "gen_inlet", Vector2(0.0, -4.2) + Vector2(2.5, 0.0))
	_ok(bool(r["ok"]), "an inlet goes on the outside face")
	var inl := HouseBackupParts.inlet_at(d)
	HouseBackupParts.place_generator(d, (inl["p"] as Vector2) + Vector2(0.0, -12.0), 0.0)
	var cd := HouseBackupParts.cord(d, Callable(self, "_flat"))
	_ok(bool(cd["ok"]) and not bool(cd["reaches"]) and float(cd["short"]) > 0.0, "12 m away, the cord is short")
	_ok(_issues(d, "cord", "bad").size() == 1, "a short cord is bad")
	HouseBackupParts.place_generator(d, (inl["p"] as Vector2) + Vector2(0.0, -7.0), 0.0)
	cd = HouseBackupParts.cord(d, Callable(self, "_flat"))
	_ok(bool(cd["reaches"]) and _issues(d, "cord", "").is_empty(), "7 m away it reaches")
	var len := HouseBackupParts.path_length(cd["points"] as Array)
	_ok(len > float(cd["span"]) and len < float(cd["have"]) + 1.2, "the cord drawn is longer than the line, about its own length (%.2f)" % len)


func _test_pad() -> void:
	var pts := PackedVector2Array([Vector2(-0.6, -0.45), Vector2(0.6, -0.45), Vector2(0.6, 0.45), Vector2(-0.6, 0.45)])
	var sl := HouseBackupParts.slope(pts, [0.0, 0.03, 0.03, 0.0])
	_ok(absf(sl - 0.025) < 1e-6, "0.03 m over 1.2 m is 2.5 %% (%.4f)" % sl)
	_ok(HouseBackupParts.slope(pts, [0.0, 0.0, 0.0, 0.0]) < 1e-9, "a flat pad is level")
	var d := _house()
	HouseBackupParts.place_generator(d, Vector2(0.0, -12.0), 0.0)
	var tilt := func(p: Vector2) -> float: return p.x * 0.025
	_ok(_issues(d, "pad_level", "warn", {"ground_fn": tilt}).size() == 1, "a 2.5 % pad warns")
	var gentle := func(p: Vector2) -> float: return p.x * 0.01
	_ok(_issues(d, "pad_level", "", {"ground_fn": gentle}).is_empty(), "1 % does not")


func _test_panel_clear() -> void:
	var d := _house()
	var pe: Dictionary = HouseFixtures.of_kind(d, "panel")[0]
	var cs := HouseBackupCheck.clear_space(d, 0, pe["fx"])
	_ok(cs.size() == 4 and absf(cs[0].distance_to(cs[3]) - 0.909) < 0.01, "the space reaches 36 in out")
	_ok(_issues(d, "panel_clear", "").is_empty(), "an empty floor is clear")
	var pfx: Dictionary = pe["fx"]
	var ps := HouseFixtures.pose(d, 0, pfx)
	var n: Vector3 = ps["n"]
	var pos: Vector3 = ps["pos"]
	var c := Vector2(pos.x, pos.z) + Vector2(n.x, n.z) * 0.8
	var fridge := {"id": "fridge", "label": "the fridge", "storey": 0,
		"poly": HouseBackupParts.rect(c + Vector2(n.x, n.z) * 0.3, 0.7, 0.7, 0.0)}
	var hit := _issues(d, "panel_clear", "warn", {"obstacles": [fridge]})
	_ok(hit.size() == 1 and str(hit[0]["text"]).contains("fridge"), "a fridge 0.8 m in front of the panel warns")


func _test_garage_and_porch() -> void:
	var d := _house()
	HouseBackupParts.place_generator(d, Vector2(-1.0, 0.0), 0.0)
	_ok(_issues(d, "inside", "bad").size() == 1, "a generator inside the house is bad")
	var gid := HouseOutdoor.add(d, "garage", PackedVector2Array([Vector2(5, -2), Vector2(11, -2), Vector2(11, 3), Vector2(5, 3)]))
	_ok(gid != "", "a garage is added")
	HouseBackupParts.place_generator(d, Vector2(8.0, 0.5), 0.0)
	_ok(_issues(d, "inside", "bad").size() >= 1, "a generator in the garage is bad")
	var pid := HouseOutdoor.add(d, "porch", PackedVector2Array([Vector2(-5, 4), Vector2(-1, 4), Vector2(-1, 6.5), Vector2(-5, 6.5)]))
	_ok(pid != "", "a porch is added")
	HouseBackupParts.place_generator(d, Vector2(-3.0, 5.3), 0.0)
	_ok(_issues(d, "roof", "bad").size() == 1, "a generator under the porch is bad")


func _test_standby() -> void:
	var d := _house()
	HouseBackupParts.set_mount(d, "standby")
	_gen_at_distance(d, 1.0)
	_ok(_issues(d, "openings", "warn").size() == 1, "a standby unit 1 m from the window warns")
	_gen_at_distance(d, 1.6)
	_ok(_issues(d, "openings", "").is_empty(), "1.6 m passes the 5 ft rule")
	_ok(_issues(d, "cord", "").is_empty(), "a standby unit has no cord")


func _test_transfer() -> void:
	var d := _house()
	var r := HouseBackupParts.set_transfer(d, "interlock")
	var lc := LoadCenter.of(HouseFixtures.of_kind(d, "panel")[0]["fx"])
	var gen: Array = []
	for b: Dictionary in lc["breakers"]:
		if str(b.get("role", "")) == "gen_in":
			gen.append(b)
	_ok(bool(r["ok"]) and gen.size() == 1 and int(gen[0]["space"]) == 1 and int(gen[0]["poles"]) == 2,
		"an interlock puts a 2-pole generator breaker at the top")
	HouseBackupParts.set_transfer(d, "none")
	lc = LoadCenter.of(HouseFixtures.of_kind(d, "panel")[0]["fx"])
	var left := 0
	for b: Dictionary in lc["breakers"]:
		if str(b.get("role", "")) == "gen_in":
			left += 1
	_ok(left == 0, "none takes it out")
	HouseBackupParts.set_transfer(d, "manual")
	_ok(HouseFixtures.of_kind(d, "transfer_switch").size() == 1, "a manual transfer switch stands beside the panel")


## P7: a home battery backup panel and an automatic transfer switch.
func _test_battery() -> void:
	var d := _house()
	var pfx: Dictionary = HouseFixtures.of_kind(d, "panel")[0]["fx"]
	var lc := LoadCenter.of(pfx)
	LoadCenter.place_at(lc, "c_furn", 3, 1, 15.0, "Furnace")
	LoadCenter.place_at(lc, "c_kit", 4, 1, 20.0, "Kitchen outlets")
	pfx["load_center"] = lc
	var r := HouseBackupParts.set_transfer(d, "backup_panel")
	_ok(HouseFixtures.of_kind(d, "home_battery").size() == 1, "a battery goes on the panel's wall (%s)" % str(r["why"]))
	_ok(str(HouseBackupParts.of(d)["alternate"]) == "battery", "a backup panel is fed by the battery")
	var marked := {}
	for b: Dictionary in LoadCenter.of(HouseFixtures.of_kind(d, "panel")[0]["fx"])["breakers"]:
		marked[str(b.get("label", ""))] = bool(b.get("backup", false))
	_ok(bool(marked.get("Furnace", false)) and not bool(marked.get("Kitchen outlets", true)),
		"with nothing chosen the furnace circuit goes on the battery, the kitchen does not (%s)" % str(marked))
	HouseBackupParts.set_setting(d, "kwh", 500.0)
	HouseBackupParts.set_setting(d, "inverter_w", 7600.0)
	var bt: Dictionary = HouseBackupParts.of(d)["battery"]
	_ok(float(bt["kwh"]) == 200.0 and float(bt["surge_w"]) == 15200.0, "battery figures kept in range, the surge twice the inverter")
	var tags := HouseBackupParts.tags(d)
	_ok(tags.any(func(t: Dictionary) -> bool: return str(t["kind"]) == "home_battery" and str(t["text"]).contains("kWh")),
		"the battery says its size when looked at")
	var d2 := _house()
	HouseBackupParts.set_transfer(d2, "automatic")
	_ok(HouseFixtures.of_kind(d2, "transfer_switch").size() == 1 and str(HouseBackupParts.of(d2)["alternate"]) == "generator",
		"an automatic transfer switch stands beside the panel, fed by the generator")
	HouseBackupParts.set_setting(d2, "warmup_s", 9000.0)
	_ok(float((HouseBackupParts.of(d2)["transfer"] as Dictionary)["warmup_s"]) == 3600.0, "a delay is kept under an hour")


func _test_place_for_me() -> void:
	var d := _house()
	var gently := func(p: Vector2) -> float: return -0.3 + p.y * 0.002
	var r := HouseBackupParts.place_for_me(d, gently)
	_ok(bool(r["ok"]) and str(r["meter"]) != "" and str(r["inlet"]) != "", "place for me puts a meter and an inlet")
	var mfx: Dictionary = HouseFixtures.find(d, str(r["meter"]))["fx"]
	var ifx: Dictionary = HouseFixtures.find(d, str(r["inlet"]))["fx"]
	var plan := HouseDoc.storey(d, 0)
	_ok(HouseBackupParts.outside_side(plan, str(mfx["wall"])) == str(mfx["side"])
		and HouseBackupParts.outside_side(plan, str(ifx["wall"])) == str(ifx["side"]), "both on the outside face")
	_ok(absf(HouseBackupParts.height_over_ground(d, ifx, gently) - 0.9) < 0.02, "the inlet 0.9 m over the ground")
	_ok(bool((HouseBackupParts.of(d)["generator"] as Dictionary)["placed"]), "the generator is put down")
	var bad := 0
	for i: Dictionary in HouseBackupCheck.run(d, {"ground_fn": gently}):
		if str(i["level"]) == "bad":
			bad += 1
			print("  ", i["text"])
	_ok(bad == 0, "nothing it placed is bad")
	_ok(bool(HouseBackupParts.cord(d, gently)["reaches"]), "the cord reaches")


func _test_mesh() -> void:
	var d := _house()
	_ok(HouseBackupMesh.build(d).triangle_count() == 0, "no generator, nothing drawn")
	HouseFixtures.add(d, 0, "gen_inlet", Vector2(2.5, -4.2))
	HouseBackupParts.place_generator(d, Vector2(2.5, -11.0), 0.0)
	var low := func(_p: Vector2) -> float: return -0.4
	_ok(HouseBackupParts.seat_ground(d, low), "the pad's ground is stored")
	var gfn := HouseBackupParts.stored_ground_fn(d)
	_ok(is_equal_approx(float(gfn.call(Vector2(2.5, -11.0))), -0.4), "the stored ground reads back under the pad")
	var hm := HouseBackupMesh.build(d)
	var all_ok := true
	for sname: String in HouseBackupMesh.SURFACES:
		all_ok = all_ok and hm.winding_ok(sname)
	_ok(hm.has_surface("pad") and hm.has_surface("body") and hm.has_surface("cord"), "pad, generator and cord drawn")
	_ok(all_ok, "every triangle wound to its normal")
	var lowest := INF
	for v: Vector3 in hm.arrays_of("pad")[Mesh.ARRAY_VERTEX]:
		lowest = minf(lowest, v.y)
	_ok(lowest <= -0.4, "the pad reaches the ground (%.2f)" % lowest)
	HouseBackupParts.set_mount(d, "standby")
	var hs := HouseBackupMesh.build(d)
	_ok(not hs.has_surface("cord") and hs.winding_ok("body"), "a standby unit has no cord")
	var fm := HouseMesh.new()
	HouseFixtures.emit(fm, d, 0)
	_ok(fm.winding_ok("fixtures"), "the meter and inlet detail is wound right")


func _test_autowire() -> void:
	var d := _house()
	var mr := HouseFixtures.add(d, 0, "meter", Vector2(-2.0, 4.2))
	var ir := HouseFixtures.add(d, 0, "gen_inlet", Vector2(-3.0, 4.2))
	_ok(bool(mr["ok"]) and bool(ir["ok"]), "a meter and an inlet on the north wall")
	HouseBackupParts.set_transfer(d, "interlock")
	var r := HouseAutowire.plan(d, [])
	var nd: Dictionary = r["doc"]
	var bk: Array = []
	for run: Dictionary in nd.get("runs", []):
		if bool(run.get("backup", false)):
			bk.append(run)
	_ok(bk.size() == 2, "two backup cables: meter and inlet (%d)" % bk.size())
	var to_gen := false
	for run: Dictionary in bk:
		if str(run["from"]) == str(ir["id"]) and int(run["awg"]) == 10 and (run["path"] as Array).size() >= 2:
			to_gen = true
	_ok(to_gen, "the inlet runs to the panel in 10 AWG")
	var lc := LoadCenter.of(HouseFixtures.of_kind(nd, "panel")[0]["fx"])
	var kept := false
	for b2: Dictionary in lc["breakers"]:
		kept = kept or str(b2.get("role", "")) == "gen_in"
	_ok(kept, "the generator breaker survives wiring the house")


func _test_no_openings() -> void:
	var d := _house()
	var plan := HouseDoc.storey(d, 0)
	plan["openings"] = {}
	HouseBackupParts.place_generator(d, Vector2(2.5, -6.5), 0.0)
	var iss := HouseBackupCheck.run(d, {})
	var hit: Dictionary = {}
	for i: Dictionary in iss:
		if str(i["rule"]) == "openings":
			hit = i
	_ok(str(hit.get("level", "")) == "bad", "with no openings drawn, 2 m from the wall still breaks the rule")
	_ok(str(hit.get("text", "")).contains("wall") and not str(hit.get("text", "")).contains("inf"),
		"and says it measured from the wall: %s" % str(hit.get("text", "")))


func _test_deck() -> void:
	var d := _house()
	var deck := PackedVector2Array([Vector2(-5, -4), Vector2(5, -4), Vector2(5, -12), Vector2(-5, -12)])
	HouseOutdoor.add(d, "deck", deck)
	HouseBackupParts.place_generator(d, Vector2(0.0, -11.0), 0.0)
	var bad := false
	for i: Dictionary in HouseBackupCheck.run(d, {}):
		bad = bad or (str(i["rule"]) == "roof" and str(i["level"]) == "bad")
	_ok(bad, "a generator on or under a deck is bad")
	HouseFixtures.add(d, 0, "gen_inlet", Vector2(-3.0, 4.2))
	var flat := func(_p: Vector2) -> float: return 0.0
	var best := HouseBackupParts.best_gen_spot(d, flat)
	_ok(not best.is_empty() and not Geometry2D.is_point_in_polygon(best["p"], deck),
		"Place for me keeps it off the deck (%s)" % [best.get("p", "none")])


func _test_tags() -> void:
	var d := _house()
	HouseFixtures.add(d, 0, "gen_inlet", Vector2(-3.0, 4.2))
	HouseFixtures.add(d, 0, "meter", Vector2(-1.5, 4.2))
	HouseBackupParts.place_generator(d, Vector2(-3.0, 8.0), 0.0)
	var tl := HouseBackupParts.tags(d)
	var texts := tl.map(func(t: Dictionary) -> String: return str(t["text"]))
	_ok(texts.has("Generator inlet, 30 A, 240 V"), "the inlet says its rating (%s)" % [texts])
	_ok(texts.has("Electric meter"), "the meter has a tag")
	_ok(texts.any(func(t: String) -> bool: return t.begins_with("Portable generator, 7.0 kW, 30 ft")), "the generator says its size and cord")
	var inl: Dictionary = tl.filter(func(t: Dictionary) -> bool: return str(t["kind"]) == "gen_inlet")[0]
	var p: Vector3 = inl["pos"]
	var nn: Vector3 = inl["n"]
	var cam := p + nn * 3.0
	_ok(HouseBackupParts.tag_looked_at(cam, p - cam, p, nn), "looked at from outside, it shows")
	_ok(not HouseBackupParts.tag_looked_at(p - nn * 3.0, nn, p, nn), "from inside the wall, it does not")
	_ok(not HouseBackupParts.tag_looked_at(cam, (p - cam).rotated(Vector3.UP, 0.6), p, nn), "looking away, it does not")


## P4b: the crosshair's boxes on the generator and the transfer switch.
func _test_pick_boxes() -> void:
	var d := _house()
	_ok(HouseBackupParts.pick_boxes(d).is_empty(), "nothing placed, nothing to pick")
	var gently := func(p: Vector2) -> float: return -0.3 + p.y * 0.002
	HouseBackupParts.place_for_me(d, gently)
	HouseBackupParts.set_transfer(d, "manual")
	var picks := HouseBackupParts.pick_boxes(d)
	var ids := picks.map(func(p: Dictionary) -> String: return str(p["id"]))
	_ok(ids.has("generator") and ids.has("transfer"), "the generator and the switch can be picked (%s)" % str(ids))
	for p: Dictionary in picks:
		if str(p["id"]) == "generator":
			var c := HouseBackupParts.gen_pos(HouseBackupParts.of(d))
			var o: Vector3 = (p["box"] as Transform3D).origin
			_ok(Vector2(o.x, o.z).distance_to(c) < 0.01, "the generator's box is on the generator")
			_ok((p["lamp"] as Vector3).y > o.y, "its light is on top")
		else:
			var sz: Vector3 = p["size"]
			_ok(sz.x > 0.2 and sz.y > 0.3, "the switch's box has the switch's size")
