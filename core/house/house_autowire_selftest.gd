extends SceneTree

## The house that wires itself (offline; HouseAutowire + HouseRunRouter + HouseRunMesh).
##   Godot --headless --path . --script core/house/house_autowire_selftest.gd

const EXPECTED_CHECKS := 75
var _n := 0
var _bad := 0


func _ok(c: bool, what: String) -> void:
	_n += 1
	if not c:
		_bad += 1
		print("FAIL: ", what)


func _house(storeys: int = 1) -> Dictionary:
	var poly := PackedVector2Array([Vector2(-5, -4), Vector2(5, -4), Vector2(5, 4), Vector2(-5, 4)])
	var d := HouseDoc.from_footprint(poly, storeys)
	for si in storeys:
		var plan := HouseDoc.storey(d, si)
		HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
		HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
		HousePlan.add_opening(plan, "w%d" % [_wall_at(plan, Vector2(0, -2.0))], 1.9, 0.9, {"type": "door"})
		HousePlan.add_opening(plan, "w%d" % [_wall_at(plan, Vector2(2.5, 0.0))], 1.0, 0.8, {"type": "door"})
		HousePlan.tag_room(plan, Vector2(-2.5, 1.0), "Living", "living")
		HousePlan.tag_room(plan, Vector2(2.5, -2.0), "Kitchen", "kitchen")
		HousePlan.tag_room(plan, Vector2(2.5, 2.0), "Bathroom", "bathroom")
	return HouseDoc.normalize(d)


func _wall_at(plan: Dictionary, p: Vector2) -> int:
	return int(str(HouseFixtures.nearest_wall(plan, p)["wall"]).substr(1))


func _thing(uid: String, need: String, si: int, c: Vector2, yaw: float) -> Dictionary:
	var it := {"uid": uid, "id": uid, "kind": "fixture", "label": need, "storey": si, "centre": c,
		"size": Vector2(0.7, 0.65), "height": 0.9, "yaw": yaw, "back": Vector2(0, -1), "wall": true, "room_key": "", "room_prop": ""}
	if HouseAutowire.CATALOG_NEED.has(need):
		it["catalog"] = need
	else:
		it["furniture_kind"] = need
	return it


func _items(bath_si: int = 0) -> Array:
	return [_thing("fridge", "fridge", 0, Vector2(1.0, -3.5), 0.0), _thing("stove", "stove", 0, Vector2(2.2, -3.5), 0.0),
		_thing("sink", "sink", 0, Vector2(3.4, -3.5), 0.0), _thing("washer", "washer", 0, Vector2(4.4, -3.5), 0.0),
		_thing("wc", "toilet", bath_si, Vector2(1.0, 3.5), 180.0), _thing("basin", "vanity", bath_si, Vector2(2.2, 3.5), 180.0),
		_thing("shower", "shower", bath_si, Vector2(4.2, 3.4), 180.0)]


func _runs(d: Dictionary, svc: String) -> Array:
	return (d["runs"] as Array).filter(func(r: Dictionary) -> bool: return str(r["svc"]) == svc)


func _serving(d: Dictionary, uid: String, kind: String) -> int:
	return HouseFixtures.of_kind(d, kind).filter(func(e: Dictionary) -> bool: return str((e["fx"] as Dictionary).get("serves", "")).begins_with(uid)).size()


func _initialize() -> void:
	_test_needs()
	_test_one_storey()
	_test_again_and_off()
	_test_player_first()
	_test_panel_directory()
	_test_two_storeys()
	_test_gas_and_materials()
	_test_mesh()
	print("HOUSE AUTOWIRE SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _bad == 0 and _n == EXPECTED_CHECKS else "FAIL", _n, _bad])
	quit(0 if _bad == 0 and _n == EXPECTED_CHECKS else 1)


func _test_needs() -> void:
	var ch := HouseAutowire.choices_of({})
	_ok(HouseAutowire.need_of({"catalog": "sink"}, ch) == "sink", "a sink is a sink")
	_ok(HouseAutowire.need_of({"furniture_kind": "vanity"}, ch) == "basin", "a vanity is a basin")
	_ok(HouseAutowire.need_of({"furniture_kind": "sofa"}, ch) == "", "a sofa needs nothing")
	_ok(HouseAutowire.need_of({"catalog": "stove"}, {"stove": "gas"}) == "stove_gas", "a gas stove needs gas")
	for k: String in HouseAutowire.CHOICES:
		if not (HouseAutowire.CHOICES[k] as Array).any(func(o: Array) -> bool: return o[0] == HouseAutowire.SERVICES[k]):
			_ok(false, "the default of %s is one of its choices" % k)


func _test_one_storey() -> void:
	var r := HouseAutowire.plan(_house(), _items(), {"foundation": "stem"})
	var d: Dictionary = r["doc"]
	for u: String in ["fridge", "stove", "washer"]:
		_ok(_serving(d, u, "outlet") >= 1, "the %s has an outlet" % u)
	for u: String in ["sink", "washer", "basin", "shower"]:
		_ok(_serving(d, u, "tap") == 1 and _serving(d, u, "tap_hot") == 1, "the %s has cold and hot" % u)
		_ok(_serving(d, u, "drain") == 1, "the %s has a drain" % u)
	_ok(_serving(d, "wc", "tap") == 1 and _serving(d, "wc", "tap_hot") == 0, "a toilet has cold only")
	for k: String in ["panel", "entry", "stack", "heater"]:
		_ok(HouseFixtures.of_kind(d, k).size() == 1, "one %s" % k)
	# Every wet thing is reached, every box is on one circuit.
	var ends := {}
	for x: Dictionary in d["runs"]:
		ends[str(x["to"])] = int(ends.get(str(x["to"]), 0)) + 1
	var loose: Array = []
	for e: Dictionary in HouseFixtures.all(d):
		var fx: Dictionary = e["fx"]
		if str(fx["kind"]) in ["outlet", "light", "switch", "tap", "tap_hot"] and int(ends.get(str(fx["id"]), 0)) != 1:
			loose.append(fx["id"])
	_ok(loose.is_empty(), "one run ends at each box and tap (%s)" % [loose])
	_ok(_runs(d, "drain").size() == 5 and _runs(d, "vent").size() >= 1, "five drains and a vent (%d)" % _runs(d, "drain").size())
	_ok(_runs(d, "gas").is_empty(), "no gas in an electric house")
	var amps_ok := true
	var own := 0
	for e: Dictionary in HouseFixtures.of_kind(d, "panel"):
		for c: Dictionary in (e["fx"] as Dictionary)["circuits"]:
			var mem := HouseFixtures.all(d).filter(func(q: Dictionary) -> bool: return str((q["fx"] as Dictionary).get("circuit", "")) == str(c["id"]))
			amps_ok = amps_ok and mem.size() >= 1 and mem.size() <= HouseAutowire.LIGHTS_PER_CIRCUIT * 2
			if float(c["amps"]) == 40.0:
				own += 1
				amps_ok = amps_ok and mem.size() == 1 and float(c["volts"]) == 240.0
	_ok(amps_ok and own == 1, "the stove has a 40 A 240 V circuit of its own, the others are shared out")
	# Cables: the graph source of each is the panel, an outlet or a switch, never a light.
	var srcs_ok := true
	for x: Dictionary in _runs(d, "power"):
		var f := str(x["from"])
		if f != "" and not (str((HouseFixtures.find(d, f)["fx"] as Dictionary)["kind"]) in ["outlet", "switch"]):
			srcs_ok = false
		srcs_ok = srcs_ok and int(x["awg"]) == int(HouseAutowire.AWG[int(x["amps"])])
	_ok(srcs_ok, "a cable is fed by the panel, an outlet or a switch, and its gauge is its breaker's")
	_paths(d, "one storey")
	# Drains fall to the stack at 1/4 inch a foot or more.
	var fall_ok := true
	for x: Dictionary in _runs(d, "drain"):
		var p := HouseAutowire.path_of(x)
		var sx := HouseAutowire.path_of(_runs(d, "vent")[0])[0]
		for i in range(p.size() - 1):          # the stack's own pipe, where they all end, stands up
			fall_ok = fall_ok and (p[i + 1].y <= p[i].y + 0.001 or Vector2(p[i + 1].x - sx.x, p[i + 1].z - sx.z).length() < 0.02)
	_ok(fall_ok, "no drain climbs")
	# A run that tees off another starts ON a pipe of the same service.
	var tee_ok := true
	for x: Dictionary in _runs(d, "cold") + _runs(d, "hot"):
		if str(x["tee"]) != "a":
			continue
		var q := HouseAutowire.path_of(x)[0]
		tee_ok = tee_ok and (d["runs"] as Array).any(func(o: Dictionary) -> bool:
			if o["svc"] != x["svc"] or o["key"] == x["key"]:
				return false
			var p := HouseAutowire.path_of(o)
			for i in range(p.size() - 1):
				if Geometry3D.get_closest_point_to_segment(q, p[i], p[i + 1]).distance_to(q) < 0.02:
					return true
			return false)
	_ok(tee_ok, "a branch starts on the pipe it leaves")
	var slab := HouseAutowire.plan(_house(), _items(), {"foundation": "slab"})["doc"] as Dictionary
	_paths(slab, "on a slab")
	_ok(_runs(slab, "cold").size() == _runs(d, "cold").size(), "water is laid on a slab too")


func _paths(d: Dictionary, what: String) -> void:
	var square := true
	var inside := true
	var blocked: Array = []
	for x: Dictionary in d["runs"]:
		var p := HouseAutowire.path_of(x)
		for i in range(p.size() - 1):
			var v := p[i + 1] - p[i]
			var big := 0
			for c: float in [v.x, v.y, v.z]:
				big += 1 if absf(c) > 0.02 else 0
			# a drain falls along its leg, and a branch may meet a pipe at 45 degrees
			if big > 1 and not (str(x["svc"]) in ["drain", "vent"]):
				square = false
			# a level leg at waist height may not cross a doorway
			if absf(v.y) < 0.001 and v.length() > 0.2:
				var si := HouseRooms.storey_at_y(d, p[i].y)
				var y := p[i].y - HouseDoc.storey_y(d, si)
				for op: Dictionary in (HouseDoc.storey(d, si)["openings"] as Dictionary).values():
					var pl := HouseDoc.storey(d, si)
					var w: Dictionary = (pl["walls"] as Dictionary)[op["wall"]]
					var wa: Vector2 = HousePlan.pos(pl, str(w["a"]))
					var q := wa + (HousePlan.pos(pl, str(w["b"])) - wa).normalized() * float(op["at"])
					if y > 0.02 and y < 2.0 and Geometry2D.get_closest_point_to_segment(q, Vector2(p[i].x, p[i].z), Vector2(p[i + 1].x, p[i + 1].z)).distance_to(q) < 0.1:
						blocked.append(x["key"])
		for v3: Vector3 in p:
			if absf(v3.x) > 5.05 or absf(v3.z) > 4.05:
				inside = false
	_ok(square, "%s: wires and water run square to the house" % what)
	_ok(inside, "%s: every run stays inside the outside walls" % what)
	_ok(blocked.is_empty(), "%s: nothing crosses a doorway %s" % [what, blocked])


func _test_again_and_off() -> void:
	var h := _house()
	var a: Dictionary = HouseAutowire.plan(h, _items(), {"foundation": "stem"})["doc"]
	var b: Dictionary = HouseAutowire.plan(a, _items(), {"foundation": "stem"})["doc"]
	_ok(not HouseServices.plan_differs(a, b), "planning the same house again changes nothing")
	var j: Dictionary = HouseDoc.normalize(JSON.parse_string(JSON.stringify(a)))
	_ok(not HouseServices.plan_differs(HouseAutowire.plan(j, _items(), {"foundation": "stem"})["doc"], HouseAutowire.plan(a, _items(), {"foundation": "stem"})["doc"]),
		"nor does saving and loading it")
	var less := _items().filter(func(i: Dictionary) -> bool: return i["uid"] != "washer")
	var c: Dictionary = HouseAutowire.plan(a, less, {"foundation": "stem"})["doc"]
	_ok(_serving(c, "washer", "tap") == 0 and _serving(c, "sink", "tap") == 1, "a washer taken away takes its taps with it")
	var ids := func(d: Dictionary) -> Array: return HouseFixtures.all(d).map(func(e: Dictionary) -> String: return "%s=%s" % [e["fx"].get("akey", ""), e["fx"]["id"]])
	var ia: Array = ids.call(a)
	_ok((ids.call(c) as Array).all(func(s: String) -> bool: return ia.has(s) or s.begins_with("wall:")), "what stays keeps its id")
	HouseAutowire.strip(c)
	_ok(HouseFixtures.all(c).is_empty() and not c.has("runs"), "and all of it comes out again")


func _test_player_first() -> void:
	var h := _house()
	var pn := str(HouseFixtures.add(h, 0, "panel", Vector2(-4.8, -2.0))["id"])
	var ot := str(HouseFixtures.add(h, 0, "outlet", Vector2(-4.8, 1.0))["id"])
	var mine := HouseFixtures.add_circuit(h, pn, [ot], 15.0)
	var d: Dictionary = HouseAutowire.plan(h, _items(), {"foundation": "stem"})["doc"]
	_ok(HouseFixtures.of_kind(d, "panel").size() == 1 and not HouseFixtures.find(d, pn).is_empty(), "the player's panel is the one used")
	_ok(str((HouseFixtures.find(d, ot)["fx"] as Dictionary)["circuit"]) == mine, "their circuit keeps its outlet")
	_ok(HouseFixtures.circuit_wiring(d, mine).size() == 1, "and its wiring")
	var ac := ""
	for c: Dictionary in (HouseFixtures.find(d, pn)["fx"] as Dictionary)["circuits"]:
		if bool(c.get("auto", false)):
			ac = str(c["id"])
	_ok(HouseFixtures.circuit_wiring(d, ac).size() >= 1, "an automatic circuit is wired box to box")
	# A wall outlet the player takes out stays out; one they move stays where they put it.
	var wall := ""
	var lamp := ""
	for e: Dictionary in HouseFixtures.all(d):
		var ak := str((e["fx"] as Dictionary).get("akey", ""))
		if ak.begins_with("wall:") and wall == "":
			wall = str((e["fx"] as Dictionary)["id"])
		if ak.begins_with("light:") and lamp == "":
			lamp = str((e["fx"] as Dictionary)["id"])
	var n0 := HouseFixtures.of_kind(d, "outlet").size()
	HouseFixtures.remove(d, wall)
	HouseFixtures.move(d, lamp, Vector2(-1.0, -1.0))
	var d2: Dictionary = HouseAutowire.plan(d, _items(), {"foundation": "stem"})["doc"]
	_ok(HouseFixtures.of_kind(d2, "outlet").size() == n0 - 1, "a wall outlet taken out stays out")
	_ok(HouseFixtures.plan_point(d2, 0, HouseFixtures.find(d2, lamp)["fx"]).distance_to(Vector2(-1.0, -1.0)) < 0.02, "a light moved by hand stays there")
	_ok((d2["runs"] as Array).any(func(x: Dictionary) -> bool: return str(x["to"]) == lamp), "and its cable follows")


## F-061 P1: a directory typed in, then the house wired onto it: every circuit's home run
## starts on its own breaker's lug, the player's circuits take what they name.
func _test_panel_directory() -> void:
	var h := _house()
	var pn := str(HouseFixtures.add(h, 0, "panel", Vector2(-4.8, -2.0))["id"])
	var pe := HouseFixtures.find(h, pn)
	var rows: Array = []
	for e: Array in [[1, 1, 20.0, "Refrigerator", ""], [2, 1, 20.0, "Bathrooms", ""], [3, 2, 40.0, "Range", ""],
			[4, 1, 15.0, "Lights", ""], [6, 1, 20.0, "Laundry", ""], [8, 1, 15.0, "Workshop", ""], [9, 1, 20.0, "", ""]]:
		rows.append({"space": e[0], "half": "", "poles": e[1], "amps": e[2], "name": e[3], "feeds": e[4],
			"backup": false, "circuit": "", "auto": false, "role": "branch"})
	var res := HouseDirectory.apply(pe["fx"], rows, {"spaces": 20, "main_a": 100.0, "tandem_ok": "all"})
	_ok((res["issues"] as Array).filter(func(i: Dictionary) -> bool: return str(i["level"]) == "bad").is_empty(),
		"the directory has nothing wrong %s" % [res["issues"]])
	HouseDirectory.write(h, pn, res)
	var typed := {}
	for c: Dictionary in (HouseFixtures.find(h, pn)["fx"] as Dictionary)["circuits"]:
		typed[str(c["name"])] = str(c["id"])
	_ok(typed.size() == 6 and (HouseFixtures.find(h, pn)["fx"] as Dictionary)["load_center"] is Dictionary,
		"six circuits and the box as built (%d)" % typed.size())
	var d: Dictionary = HouseAutowire.plan(h, _items(), {"foundation": "stem"})["doc"]
	var fx: Dictionary = HouseFixtures.find(d, pn)["fx"]
	var members := func(cid: String) -> Array: return HouseFixtures.circuit_members(d, cid)
	_ok((members.call(str(typed["Refrigerator"])) as Array).size() >= 1, "Refrigerator takes the fridge")
	_ok((members.call(str(typed["Range"])) as Array).size() >= 1, "Range takes the stove")
	_ok((members.call(str(typed["Lights"])) as Array).size() >= 1, "Lights takes the lights")
	_ok((members.call(str(typed["Workshop"])) as Array).is_empty(), "Workshop names nothing in the house and gets nothing")
	var names_now := (fx["circuits"] as Array).map(func(c: Dictionary) -> String: return str(c["name"]))
	_ok(["Refrigerator", "Bathrooms", "Range", "Lights", "Laundry", "Workshop"].all(func(n: String) -> bool: return names_now.has(n)),
		"the typed names stay %s" % [names_now])
	var lc := LoadCenter.of(fx)
	var fr := LoadCenter.frame_of(lc, HouseFixtures.pose(d, 0, fx))
	# a home run is a cable that starts inside the panel's box
	var box_o: Vector3 = fr["o"]
	var homes := (d["runs"] as Array).filter(func(x: Dictionary) -> bool:
		return str(x["svc"]) == "power" and HouseAutowire.path_of(x)[0].distance_to(box_o) < 0.4)
	var on_lug := true
	var lugs := {}
	var shared := false
	for x: Dictionary in homes:
		var b := LoadCenter.breaker_of(lc, str(x["circuit"]))
		if b.is_empty():
			on_lug = false
			continue
		var lug := LoadCenter.to_house(fr, LoadCenter.terminal(lc, b))
		on_lug = on_lug and HouseAutowire.path_of(x)[0].distance_to(lug) < 0.005
		var k := "%.3f,%.3f,%.3f" % [lug.x, lug.y, lug.z]
		shared = shared or (lugs.has(k) and str(lugs[k]) != str(x["circuit"]))
		lugs[k] = str(x["circuit"])
	_ok(homes.size() >= 5 and on_lug, "every home run starts on its own breaker's lug (%d runs)" % homes.size())
	_ok(not shared, "no two circuits share a lug")
	var ports: Array = (HouseFixtures._ports_now(d, 0.0) as Dictionary).get(pn, [])
	var k0 := ports.filter(func(p: Dictionary) -> bool: return str(p["id"]) == "hf_%s_circuit_0" % pn)
	var b0 := LoadCenter.breaker_of(lc, str((fx["circuits"] as Array)[0]["id"]))
	var lug0 := LoadCenter.to_house(fr, LoadCenter.terminal(lc, b0))
	_ok(k0.size() == 1 and Vector3(float(k0[0]["x"]), float(k0[0]["y"]), float(k0[0]["z"])).distance_to(lug0) < 0.005,
		"the graph's circuit_0 port is on that breaker's lug")
	_ok(HouseAutowire.plan(d, _items(), {"foundation": "stem"})["doc"]["runs"].size() == (d["runs"] as Array).size(),
		"wiring again gives the same")


func _test_two_storeys() -> void:
	var d: Dictionary = HouseAutowire.plan(_house(2), _items(1), {"foundation": "stem"})["doc"]
	var wc := _runs(d, "drain").filter(func(x: Dictionary) -> bool: return int(HouseFixtures.find(d, str(x["from"]))["storey"]) == 1)
	_ok(wc.size() == 3, "the bathroom upstairs has its drains (%d)" % wc.size())
	_ok(wc.all(func(x: Dictionary) -> bool:
		var p := HouseAutowire.path_of(x)
		return p[0].y > 1.5 and p[p.size() - 1].y < p[0].y), "and they go down")
	_ok(_runs(d, "hot").any(func(x: Dictionary) -> bool:
		var p := HouseAutowire.path_of(x)
		return p[p.size() - 1].y > 2.0), "hot water climbs to it")
	_paths(d, "two storeys")


func _test_gas_and_materials() -> void:
	var h := _house()
	h["services"] = {"stove": "gas", "heater": "gas", "look": "real", "drain": "pvc", "water": "copper", "wire": "emt"}
	var d: Dictionary = HouseAutowire.plan(h, _items(), {"foundation": "stem"})["doc"]
	_ok(_runs(d, "gas").size() == 2 and HouseFixtures.of_kind(d, "gas_entry").size() == 1, "gas to the stove and the heater from one meter")
	_ok(str(HouseAutowire.choices_of(d)["drain"]) == "pvc", "the choices are kept")
	var ch := HouseAutowire.choices_of(d)
	var want := {"power": "emt_conduit", "cold": "copper_type_l", "hot": "copper_type_l", "drain": "pvc_pipe", "vent": "pvc_pipe", "gas": "gas_iron"}
	var got := {}
	for x: Dictionary in d["runs"]:
		got[str(x["svc"])] = str(HouseAutowire.conduit_for(x, ch)["type"])
	_ok(got == want, "each run is the material asked for (%s)" % got)
	var base := HouseAutowire.choices_of({})
	var abs3 := HouseAutowire.conduit_for({"svc": "drain", "size": 3.0}, base)
	_ok(str(abs3["type"]) == "abs_dwv" and absf(ConduitSpecs.od_m("abs_dwv", abs3["style"]) - 0.0889) < 0.001, "a 3 inch ABS drain is 3.5 inches outside")
	_ok(int(ConduitSpecs.row("romex", HouseAutowire.conduit_for({"svc": "power", "awg": 8}, base)["style"])["value"]) == 8, "a range has 8 gauge Romex")
	_ok(ServicePalette.service_for({"polarity": "resource", "resource_kind": "propane", "conduit_type": "gas_iron"}) == "fuel", "gas is fuel")


func _test_mesh() -> void:
	var pts := PackedVector3Array([Vector3(0, 0, 0), Vector3(0, -0.5, 0), Vector3(2, -0.5, 0), Vector3(2, -0.5, 1.5)])
	for t: String in ["abs_dwv", "pex_red", "romex", "copper_type_l", "gas_iron"]:
		var st := HouseRunMesh.empty()
		HouseRunMesh.append(st, pts, t, {}, {"real": true, "tee": "b"})
		var v: PackedVector3Array = st["v"]
		var n: PackedVector3Array = st["n"]
		var idx: PackedInt32Array = st["i"]
		var wound := true
		for i in range(0, idx.size(), 3):
			var c := (v[idx[i + 1]] - v[idx[i]]).cross(v[idx[i + 2]] - v[idx[i]])
			if c.length() > 1e-10 and c.dot(n[idx[i]] + n[idx[i + 1]] + n[idx[i + 2]]) > 0.0:
				wound = false
		_ok(wound and not v.is_empty(), "%s: every face is wound clockwise" % t)
	var red := HouseRunMesh.look_of("pex_red", {}, false, Color.BLUE)
	_ok(red["pipe"] == Color.BLUE and HouseRunMesh.look_of("romex", {"awg": 12}, true, Color.BLUE)["pipe"] == HouseRunMesh.NM_JACKET[12],
		"service colours, or the jacket a 12 gauge cable is sold in")
