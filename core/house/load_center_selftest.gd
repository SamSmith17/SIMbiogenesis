extends SceneTree

## Offline checks for a house panel as built (F-061 P1, LoadCenter): breaker spaces
## on the face (odd left, even right, a 1 in pitch), 2-pole breakers and the two legs,
## tandem halves, what `check` says, breakers following the circuit list, and every
## breaker's cable landing on its own lug; the panel directory (HouseDirectory).
## Run (after --import):
##   Godot --headless --path . --script core/house/load_center_selftest.gd

const EXPECTED_CHECKS := 49

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_spaces()
	_test_legs_and_poles()
	_test_check()
	_test_tandems()
	_test_from_circuits()
	_test_landing()
	_test_normalize()
	_test_directory()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("load_center_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _keys(issues: Array) -> Array:
	var out: Array = []
	for i: Dictionary in issues:
		out.append(str(i["key"]))
	return out


func _circuits(n: int, volts: float = 120.0) -> Array:
	var out: Array = []
	for i in n:
		out.append({"id": "f1.%d" % (i + 1), "amps": 15.0, "name": "Circuit %d" % (i + 1), "volts": volts})
	return out


func _test_spaces() -> void:
	var lc := LoadCenter.normalize(LoadCenter.defaults())
	var p1 := LoadCenter.space_pose(lc, 1)
	var p2 := LoadCenter.space_pose(lc, 2)
	var p3 := LoadCenter.space_pose(lc, 3)
	_ok(absf((p1["centre"] as Vector2).y - (p2["centre"] as Vector2).y) < 1e-6, "spaces 1 and 2 share a row")
	_ok(absf((p1["centre"] as Vector2).y - (p3["centre"] as Vector2).y - 0.0254) < 1e-6, "space 3 is 25.4 mm under space 1")
	_ok((p1["centre"] as Vector2).x < 0.0 and (p2["centre"] as Vector2).x > 0.0, "odd spaces on the left, even on the right")
	_ok(str(p1["side"]) == "left" and str(p2["side"]) == "right", "the pose says which side")
	var bx := LoadCenter.box_size(lc)
	_ok(absf(bx.x - 0.362) < 1e-6 and absf(bx.y - 0.531) < 1e-6 and absf(bx.z - 0.095) < 1e-6, "the default box is a 20-space Homeline")
	var p20 := LoadCenter.space_pose(lc, 20)
	var bottom := (p20["centre"] as Vector2).y - (p20["size"] as Vector2).y * 0.5
	_ok(bottom > -bx.y * 0.5 and (p1["centre"] as Vector2).y < bx.y * 0.5, "every row is inside the box")
	_ok(LoadCenter.box_size(LoadCenter.normalize({"spaces": 40})).y > bx.y, "a 40-space box is taller")


func _test_legs_and_poles() -> void:
	var lc := LoadCenter.normalize(LoadCenter.defaults())
	_ok(LoadCenter.leg_of(lc, 1) == "A" and LoadCenter.leg_of(lc, 2) == "A", "row one is leg A")
	_ok(LoadCenter.leg_of(lc, 3) == "B" and LoadCenter.leg_of(lc, 5) == "A", "the legs alternate by row")
	var b := LoadCenter.place_at(lc, "c1", 2, 2, 30.0)
	_ok(not b.is_empty(), "a 2-pole breaker fits at space 2")
	var occ := LoadCenter.occupancy(lc)
	_ok(occ.has("2:a") and occ.has("4:b") and not occ.has("6:a"), "a 2-pole breaker at 2 takes 2 and 4")
	_ok(LoadCenter.leg_of(lc, 2) != LoadCenter.leg_of(lc, 4), "its two spaces are on the two legs")
	_ok(LoadCenter.place_at(lc, "c2", 4, 1, 15.0).is_empty(), "space 4 is taken")
	var ps := LoadCenter.space_pose(lc, 2, 2)
	_ok(absf((ps["size"] as Vector2).y - 0.0508) < 1e-6, "a 2-pole breaker is two spaces tall")


func _test_check() -> void:
	var lc := LoadCenter.normalize(LoadCenter.defaults())
	(lc["breakers"] as Array).append({"space": 19, "poles": 2, "half": "", "amps": 30.0, "kind": "std",
		"role": "branch", "circuit": "a", "label": "Dryer", "backup": false})
	var ks := _keys(LoadCenter.check(lc))
	_ok(ks.has("out_of_range"), "a 2-pole breaker at 19 runs past a 20-space panel")
	var lc2 := LoadCenter.normalize(LoadCenter.defaults())
	(lc2["breakers"] as Array).append({"space": 5, "poles": 1, "circuit": "a", "label": "A"})
	(lc2["breakers"] as Array).append({"space": 3, "poles": 2, "circuit": "b", "label": "B"})
	lc2 = LoadCenter.normalize(lc2)
	_ok(_keys(LoadCenter.check(lc2)).has("overlap"), "two breakers in one space is an error")
	var lc3 := LoadCenter.normalize(LoadCenter.defaults())
	(lc3["breakers"] as Array).append({"space": 1, "poles": 1, "circuit": "", "label": ""})
	lc3 = LoadCenter.normalize(lc3)
	var ks3 := _keys(LoadCenter.check(lc3, [{"id": "x", "name": "Kitchen"}]))
	_ok(ks3.has("no_circuit") and ks3.has("no_breaker"), "a breaker with no circuit and a circuit with no breaker")
	var lc4 := LoadCenter.of({"circuits": _circuits(6)})
	_ok(LoadCenter.check(lc4, _circuits(6)).is_empty(), "a panel made from its circuits has nothing wrong")
	var lc5 := LoadCenter.normalize({"tandem_ok": "none", "breakers": [{"space": 1, "half": "a", "circuit": "c"}]})
	_ok(_keys(LoadCenter.check(lc5)).has("tandem_not_ok"), "a tandem where the panel takes none")
	var lc6 := LoadCenter.normalize({"breakers": [{"space": 3, "poles": 1, "circuit": "d"}]})
	_ok(_keys(LoadCenter.check(lc6, [{"id": "d", "volts": 240.0}])).has("volts_poles"), "a 240 V circuit on a 1-pole breaker")


func _test_tandems() -> void:
	var lc := LoadCenter.normalize(LoadCenter.defaults())
	var placed := 0
	for i in 41:
		if not LoadCenter.assign_free(lc, "t%d" % i, 1).is_empty():
			placed += 1
	_ok(placed == 40, "a 20-space panel taking tandems holds 40 circuits (%d)" % placed)
	_ok(LoadCenter.check(lc).is_empty(), "all 40 sit with nothing wrong")
	var halves := 0
	for b: Dictionary in lc["breakers"]:
		if str(b["half"]) != "":
			halves += 1
	_ok(halves == 40, "every space is a tandem")
	var lc2 := LoadCenter.normalize({"tandem_ok": "none"})
	var placed2 := 0
	for i in 21:
		if not LoadCenter.assign_free(lc2, "u%d" % i, 1).is_empty():
			placed2 += 1
	_ok(placed2 == 20, "with no tandems the 21st is refused")
	var a := LoadCenter.space_pose(lc, 1, 1, "a")
	var b2 := LoadCenter.space_pose(lc, 1, 1, "b")
	_ok((a["centre"] as Vector2).y > (b2["centre"] as Vector2).y, "half a sits above half b")


func _test_from_circuits() -> void:
	var cs := _circuits(5)
	cs.append({"id": "f1.9", "amps": 30.0, "name": "Dryer", "volts": 240.0})
	var lc := LoadCenter.of({"circuits": cs})
	var dry := LoadCenter.breaker_of(lc, "f1.9")
	_ok(int(dry.get("poles", 0)) == 2, "a 240 V circuit gets a 2-pole breaker")
	_ok(str(LoadCenter.breaker_of(lc, "f1.1").get("label", "")) == "Circuit 1", "a breaker takes its circuit's name")
	# Typed places stay; a circuit that goes takes its breaker with it, a spare stays.
	var b3 := LoadCenter.breaker_of(lc, "f1.3")
	b3["space"] = 15
	(lc["breakers"] as Array).append({"space": 17, "poles": 1, "half": "", "amps": 20.0, "kind": "std",
		"role": "spare", "circuit": "", "label": "", "backup": false})
	cs.remove_at(1)
	LoadCenter.sync_breakers(lc, cs)
	_ok(int(LoadCenter.breaker_of(lc, "f1.3")["space"]) == 15, "a breaker the player moved stays where it is")
	_ok(LoadCenter.breaker_of(lc, "f1.2").is_empty(), "a circuit that is gone takes its breaker")
	var spares := 0
	for b: Dictionary in lc["breakers"]:
		if str(b["role"]) == "spare":
			spares += 1
	_ok(spares == 1, "a spare breaker stays")
	cs.append({"id": "f1.10", "amps": 20.0, "name": "Shop"})
	LoadCenter.sync_breakers(lc, cs, {"f1.10": 19})
	_ok(int(LoadCenter.breaker_of(lc, "f1.10")["space"]) == 19, "a new circuit takes the space it asks for when it is free")


func _test_landing() -> void:
	var lc := LoadCenter.of({"circuits": _circuits(12)})
	var seen := {}
	var first_ok := true
	var inside := true
	var bx := LoadCenter.box_size(lc)
	for b: Dictionary in lc["breakers"]:
		var path := LoadCenter.landing(lc, b)
		var t := LoadCenter.terminal(lc, b)
		first_ok = first_ok and path.size() >= 3 and path[0].distance_to(t) < 1e-6
		for i in path.size() - 1:          # square legs: one axis at a time
			var v := path[i + 1] - path[i]
			var moved := int(absf(v.x) > 1e-6) + int(absf(v.y) > 1e-6) + int(absf(v.z) > 1e-6)
			first_ok = first_ok and moved == 1
		inside = inside and absf(t.x) < bx.x * 0.5 and absf(t.y) < bx.y * 0.5 and t.z < 0.0 and t.z > -bx.z
		for p: Vector3 in [path[0], path[1]]:
			var k := "%.4f,%.4f,%.4f" % [p.x, p.y, p.z]
			seen[k] = int(seen.get(k, 0)) + 1
	_ok(first_ok, "every landing starts on its own lug")
	_ok(inside, "every lug is inside the box")
	var shared := false
	for k: String in seen:
		shared = shared or int(seen[k]) > 1
	_ok(not shared, "no two breakers share a lug or a gutter point")
	var fr := LoadCenter.frame_of(lc, {"pos": Vector3(1, 1.4, 2), "n": Vector3(0, 0, 1), "up": Vector3.UP})
	_ok((fr["right"] as Vector3).distance_to(Vector3.RIGHT) < 1e-6, "facing a panel on a wall facing +Z, its right is +X")
	var p := LoadCenter.to_house(fr, Vector3(0.1, 0.2, -0.05))
	_ok(p.distance_to(Vector3(1.1, 1.6, 1.95)) < 1e-6, "the face frame maps into the house")


func _test_normalize() -> void:
	var lc := LoadCenter.normalize({"spaces": 21, "breakers": [{"space": 0}, {"space": 2, "poles": 7, "kind": "x"}], "extra": 1})
	_ok(int(lc["spaces"]) == 22, "an odd space count rounds up to whole rows")
	_ok((lc["breakers"] as Array).size() == 1 and int(lc["breakers"][0]["poles"]) == 1 and str(lc["breakers"][0]["kind"]) == "std", "bad rows are cleaned")
	_ok(int(lc.get("extra", 0)) == 1, "unknown keys are kept")
	var newer := {"v": LoadCenter.VERSION + 1, "breakers": "anything"}
	_ok(LoadCenter.read_only(newer) and LoadCenter.normalize(newer)["breakers"] == "anything", "a newer record is left as it is")
	_ok(LoadCenter.assign_free(newer, "c").is_empty(), "and nothing is added to it")


func _test_directory() -> void:
	var cs := _circuits(4)
	cs[1]["auto"] = true
	cs[1]["akey"] = "room:kitchen"
	var fx := {"id": "f1", "kind": "panel", "circuits": cs}
	var rows := HouseDirectory.rows_of(fx)
	_ok(rows.size() == 4 and str(rows[0]["circuit"]) == "f1.1", "the directory reads one row a breaker, space order")
	# rename the automatic one, drop circuit 3, add one in a free space
	for r: Dictionary in rows:
		if str(r["circuit"]) == "f1.2":
			r["name"] = "Kitchen counters"
	rows = rows.filter(func(r: Dictionary) -> bool: return str(r["circuit"]) != "f1.3")
	rows.append({"space": 9, "half": "", "poles": 2, "amps": 30.0, "name": "Dryer", "feeds": "laundry",
		"backup": false, "circuit": "", "auto": false, "role": "branch"})
	rows.append({"space": 11, "half": "", "poles": 1, "amps": 20.0, "name": "", "feeds": "",
		"backup": false, "circuit": "", "auto": false, "role": "branch"})
	var res := HouseDirectory.apply(fx, rows, HouseDirectory.box_of(fx))
	var ids := (res["circuits"] as Array).map(func(c: Dictionary) -> String: return str(c["id"]))
	_ok(ids == ["f1.1", "f1.2", "f1.4", "f1.5"], "ids kept, in their order, the new one on the end %s" % [ids])
	_ok(res["removed"] == ["f1.3"], "the circuit whose row went is listed to take out")
	_ok(not (res["circuits"][1] as Dictionary).has("auto"), "an automatic circuit renamed is the player's now")
	_ok(float(res["circuits"][3]["volts"]) == 240.0 and str(res["circuits"][3]["feeds"]) == "laundry", "a 2-pole row is 240 V and keeps its feeds")
	var roles := (res["load_center"]["breakers"] as Array).map(func(b: Dictionary) -> String: return str(b["role"]))
	_ok(roles.has("spare"), "a breaker with amps and no name is a spare")
	var sm := HouseDirectory.sample()
	var sres := HouseDirectory.apply({"id": "f2", "kind": "panel", "circuits": []}, sm["rows"], sm["box"], "sample")
	_ok((sres["issues"] as Array).filter(func(i: Dictionary) -> bool: return str(i["level"]) == "bad").is_empty(),
		"the sample directory has nothing wrong %s" % [sres["issues"]])
	_ok(str(sres["load_center"]["source"]) == "sample" and (sres["circuits"] as Array).size() == 16, "the sample is marked a sample (%d circuits)" % (sres["circuits"] as Array).size())
