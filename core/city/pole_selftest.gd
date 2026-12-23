extends SceneTree
## Offline checks for power poles, wires and street lights (F-058 slice 4a).
## Godot.exe.exe --headless --path . --script core/city/pole_selftest.gd

const EXPECTED_CHECKS := 99
const LAT := 48.4321
const LON := -122.1234
var _n := 0
var _bad := 0


func ck(ok: bool, what: String) -> void:
	_n += 1
	if not ok:
		_bad += 1
		print("FAIL ", what)


func _road(pts: Array, cls: String = "residential", tags: Dictionary = {}) -> Dictionary:
	var t := tags.duplicate()
	t["highway"] = cls
	return {"points": PackedVector2Array(pts), "highway_type": cls, "tags": t}


func _house(c: Vector2, w: float = 12.0, d: float = 10.0) -> Dictionary:
	return {"points": PackedVector2Array([c + Vector2(-w, -d) * 0.5, c + Vector2(w, -d) * 0.5, c + Vector2(w, d) * 0.5,
		c + Vector2(-w, d) * 0.5]), "tags": {"building": "house"}}


## Two crossing streets, houses along both sides of the first (more to its south).
func _town() -> Dictionary:
	var h := []
	for i in 12:
		h.append(_house(Vector2(-275 + i * 50, 22)))
	for i in 5:
		h.append(_house(Vector2(-200 + i * 100, -22)))
	for i in 4:
		h.append(_house(Vector2(22, 60 + i * 40)))
	return {"roads": [_road([Vector2(-300, 0), Vector2(0, 0), Vector2(300, 0)], "residential", {"name": "First"}),
		_road([Vector2(0, -20), Vector2(0, 0), Vector2(0, 250)], "residential", {"name": "Second"})],
		"buildings": h, "reach": 500.0, "lat": LAT, "lon": LON}


func _by_src(list: Array, src: String) -> int:
	return list.filter(func(d: Dictionary) -> bool: return d["src"] == src).size()


func _ids(list: Array) -> Array:
	return list.map(func(d: Dictionary) -> String: return d["id"])


func _initialize() -> void:
	_test_town()
	_test_stable()
	_test_blocked()
	_test_mapped()
	_test_country()
	_test_lights()
	_test_edits()
	_test_wires()
	_test_shapes()
	_test_build()
	_test_text()
	ck(_n == EXPECTED_CHECKS - 1, "check count %d, expected %d" % [_n + 1, EXPECTED_CHECKS])
	print("pole selftest: %d checks, %d failed: %s" % [_n, _bad, "PASS" if _bad == 0 else "FAIL"])
	quit(1 if _bad > 0 else 0)


func _test_town() -> void:
	var inp := _town()
	var o := PoleLayout.plan(inp)
	var poles: Array = o["poles"]
	ck(poles.size() >= 18 and poles.size() <= 30, "a sensible number of poles (%d)" % poles.size())
	ck(_by_src(poles, "derived") == poles.size(), "all of them guessed")
	var ok_src := true
	for k in ["poles", "spans", "drops", "lights"]:
		for d: Dictionary in o[k]:
			ok_src = ok_src and str(d.get("src", "")) in ["mapped", "derived", "yours"]
	ck(ok_src, "every record says where it comes from")
	var uniq := {}
	for id: String in _ids(poles) + _ids(o["drops"]) + _ids(o["lights"]):
		uniq[id] = true
	ck(uniq.size() == poles.size() + (o["drops"] as Array).size() + (o["lights"] as Array).size(), "no id twice")
	# Along the first street: all on the south side, where more houses are.
	var first: String = CityRules.road_id(inp["roads"][0])
	var south := true
	var n := 0
	for p: Dictionary in poles:
		if str(p["id"]).begins_with(first) and p["kind"] != "drop":
			n += 1
			south = south and (p["pos"] as Vector2).y > 0.0
			south = south and str(p["id"]).contains(":R:")
	ck(n == 15, "one pole every 40 m of 600 m (%d)" % n)
	ck(south, "all on the side with more houses, the right of a street going east")
	var me := PoleLayout.new()
	me._centre = Vector2.ZERO
	me._reach = 500.0
	me._index_buildings(inp["buildings"])
	me._index_roads(inp["roads"])
	var free := true
	for p: Dictionary in poles:
		free = free and me.clear(p["pos"])
	ck(free, "no pole in a road or a house")
	ck(is_equal_approx(PoleLayout.offset_of(me.roads[0], 1), float(me.roads[0]["half"]) + 0.6 + (1.7 if me.roads[0]["kerb_r"] else 0.0)),
		"0.6 m behind the edge, or behind the sidewalk")
	ck(int(o["stats"]["feeders"]) == 1, "the crossing streets are one run (%d)" % int(o["stats"]["feeders"]))
	ck((o["spans"] as Array).size() == poles.size() - 1, "joined like a tree: no loops")
	var longest := 0.0
	for s: Dictionary in o["spans"]:
		longest = maxf(longest, (poles[s["a"]]["pos"] as Vector2).distance_to(poles[s["b"]]["pos"]))
	ck(longest <= PoleLayout.LINK_MAX_M, "no span over 70 m (%.0f)" % longest)
	var dl := 0.0
	for d: Dictionary in o["drops"]:
		dl = maxf(dl, (poles[d["pole"]]["pos"] as Vector2).distance_to(d["to"]))
	ck((o["drops"] as Array).size() == 21, "a line to every house (%d)" % (o["drops"] as Array).size())
	ck(dl <= PoleLayout.DROP_MAX_M + 0.01, "none over 35 m (%.1f)" % dl)
	var cans := poles.filter(func(p: Dictionary) -> bool: return p["can"]).size()
	ck(cans >= 2 and cans <= 6, "a transformer for about every six houses (%d)" % cans)
	var fd := {}
	for p: Dictionary in poles:
		fd[p["feeder"]] = true
	ck(fd.keys() == [1], "feeder numbers start at 1")
	ck(float(o["stats"]["ms"]) < 500.0, "quick")


func _test_stable() -> void:
	var a := PoleLayout.plan(_town())
	var b := PoleLayout.plan(_town())
	ck(str(a["poles"]) == str(b["poles"]) and str(a["spans"]) == str(b["spans"]), "the same town twice is the same plan")
	# A house more and a road more somewhere else: the ids already there stay.
	var inp := _town()
	(inp["roads"] as Array).push_front(_road([Vector2(-300, -300), Vector2(-100, -300)]))
	(inp["buildings"] as Array).append(_house(Vector2(-200, -280)))
	var c := _ids(PoleLayout.plan(inp)["poles"])
	var kept := true
	for id: String in _ids(a["poles"]):
		kept = kept and c.has(id)
	ck(kept, "an edit elsewhere renames nothing")
	var far := _town()
	(far["roads"] as Array).append(_road([Vector2(-300, 360), Vector2(300, 360)]))
	var hs: Array = far["buildings"]
	for i in 10:
		hs.append(_house(Vector2(-270 + i * 60, 382)))
	var two := PoleLayout.plan(far)
	var fs := {}
	for p: Dictionary in two["poles"]:
		fs[p["feeder"]] = true
	var want := range(1, int(two["stats"]["feeders"]) + 1)
	var got := fs.keys()
	got.sort()
	ck(got == want, "feeder numbers have no gaps %s" % [got])
	ck(want.size() == 2, "a street 100 m past the last pole is a run of its own (%d)" % want.size())
	var open := PoleLayout.plan({"roads": [_road([Vector2(-400, 0), Vector2(400, 0)])], "buildings":
		[_house(Vector2(-300, 25)), _house(Vector2(-180, 25)), _house(Vector2(-20, 25)), _house(Vector2(100, 25)), _house(Vector2(230, 25)), _house(Vector2(350, 25))],
		"reach": 600.0, "lat": LAT, "lon": LON})
	var line := (open["poles"] as Array).filter(func(p: Dictionary) -> bool: return p["kind"] != "drop")
	ck(line.size() == 10, "80 m apart where houses are few (%d)" % line.size())
	var none := PoleLayout.plan({"roads": [_road([Vector2(-400, 0), Vector2(400, 0)])], "buildings": [_house(Vector2(0, 25))],
		"reach": 600.0, "lat": LAT, "lon": LON})
	ck((none["poles"] as Array).is_empty(), "no poles along a road with one house in 800 m")
	var wide := _town()
	wide["roads"][0]["highway_type"] = "secondary"
	wide["roads"][0]["tags"]["highway"] = "secondary"
	var w := PoleLayout.plan(wide)
	ck((w["poles"] as Array).filter(func(p: Dictionary) -> bool: return p["kind"] == "three").size() == 15, "a main street carries three wires")


func _test_blocked() -> void:
	var base := PoleLayout.plan(_town())
	var p0: Vector2 = base["poles"][3]["pos"]
	# A driveway exactly there.
	var inp := _town()
	(inp["roads"] as Array).append(_road([Vector2(p0.x, 0), Vector2(p0.x, 40)], "service"))
	var o := PoleLayout.plan(inp)
	var moved: Dictionary = {}
	for p: Dictionary in o["poles"]:
		if p["id"] == base["poles"][3]["id"]:
			moved = p
	ck(not moved.is_empty() and absf((moved["pos"] as Vector2).x - p0.x) > 2.0, "a pole steps off a driveway")
	ck(not moved.is_empty() and absf((moved["pos"] as Vector2).x - p0.x) <= PoleLayout.SLIDE_M, "by at most 6 m")
	# Water over a whole stretch: no pole in it.
	inp = _town()
	var pond := PackedVector2Array([p0 + Vector2(-30, -2), p0 + Vector2(30, -2), p0 + Vector2(30, 20), p0 + Vector2(-30, 20)])
	inp["water"] = [pond]
	o = PoleLayout.plan(inp)
	var wet := false
	for p: Dictionary in o["poles"]:
		wet = wet or Geometry2D.is_point_in_polygon(p["pos"], pond)
	ck(not wet, "no pole in water")
	ck(not _ids(o["poles"]).has(base["poles"][3]["id"]), "a slot with no room is left out")
	inp = _town()
	inp["solids"] = [PackedVector2Array([p0 + Vector2(-1, -1), p0 + Vector2(1, -1), p0 + Vector2(1, 1), p0 + Vector2(-1, 1)])]
	o = PoleLayout.plan(inp)
	var hit := false
	for p: Dictionary in o["poles"]:
		hit = hit or (p["pos"] as Vector2).distance_to(p0) < 1.5
	ck(not hit, "nor on a placed thing")
	inp = _town()
	inp["roads"][0]["tags"]["parking:right"] = "street_side"
	inp["roads"][0]["tags"]["parking:right:orientation"] = "perpendicular"
	o = PoleLayout.plan(inp)
	var behind := INF
	for p: Dictionary in o["poles"]:
		if str(p["id"]).begins_with(CityRules.road_id(inp["roads"][0])) and p["kind"] != "drop":
			behind = minf(behind, (p["pos"] as Vector2).y)
	ck(behind > StreetRules.half_width(inp["roads"][0]["tags"], "residential") + 5.4, "poles stand behind parked cars (%.1f)" % behind)
	ck(PoleLayout.parking_band({}, 1) == 0.0, "and nothing changes where parking is not mapped")


func _test_mapped() -> void:
	var inp := _town()
	inp["poles"] = {"id": PackedInt64Array([11, 12]), "xy": PackedVector2Array([Vector2(-100, 6), Vector2(-60, 6)]),
		"tags": {0: {"power": "pole", "transformer": "main"}}}
	inp["offset"] = Vector2(2, 0)
	inp["minor_lines"] = [{"id": 77, "points": PackedVector2Array([Vector2(-100, 6), Vector2(-60, 6), Vector2(-60, -90)]), "tags": {"power": "minor_line"}}]
	var o := PoleLayout.plan(inp)
	var ids := _ids(o["poles"])
	ck(ids.has("n11") and ids.has("n12") and ids.has("w77:2"), "mapped poles and line corners keep their OSM ids")
	ck(_by_src(o["poles"], "mapped") == 3, "a pole on a line is one pole")
	ck((o["poles"][ids.find("n11")]["pos"] as Vector2).is_equal_approx(Vector2(-98, 6)), "moved with the map's own shift")
	ck(bool(o["poles"][ids.find("n11")]["can"]), "a mapped transformer is one")
	var close := INF
	for p: Dictionary in o["poles"]:
		if p["src"] == "derived" and p["kind"] != "drop":
			close = minf(close, absf((p["pos"] as Vector2).x + 78.0) if (p["pos"] as Vector2).y < 10.0 else INF)
	ck(close > 60.0, "nothing is guessed within 60 m of a mapped pole (%.0f)" % close)
	ck(int(o["stats"]["feeders"]) == 1, "the guessed line meets the mapped one")
	ck((o["spans"] as Array).filter(func(s: Dictionary) -> bool: return s["src"] == "mapped").size() == 2, "two mapped spans")
	inp["minor_lines"][0]["tags"]["location"] = "underground"
	o = PoleLayout.plan(inp)
	ck(_by_src(o["poles"], "mapped") == 2, "a buried line has no poles")
	inp["derived_poles"] = false
	o = PoleLayout.plan(inp)
	ck((o["poles"] as Array).size() == 2 and (o["drops"] as Array).is_empty(), "switched off, only mapped poles are left")


func _test_country() -> void:
	ck(CityRules.overhead(LAT, LON) and CityRules.overhead(35.6, 139.7), "wires hang in the USA and Japan")
	ck(not CityRules.overhead(52.5, 13.4) and not CityRules.overhead(51.5, -0.1), "not in Berlin or London")
	var inp := _town()
	inp["lat"] = 52.0
	inp["lon"] = 13.0
	var o := PoleLayout.plan(inp)
	ck((o["poles"] as Array).is_empty() and (o["drops"] as Array).is_empty(), "no poles are guessed there")
	ck((o["lights"] as Array).size() == 1, "a junction still has its light")
	# Dense blocks, many lamps: nothing guessed at all.
	var h := []
	for x in range(-9, 10):
		for y in [-32.0, 32.0]:
			h.append(_house(Vector2(x * 32.0, y), 30.0, 40.0))
	var ids := PackedInt64Array()
	var xy := PackedVector2Array()
	for i in 12:
		ids.append(500 + i)
		xy.append(Vector2(-275 + i * 50, 7))
	var dense := {"roads": [_road([Vector2(-300, 0), Vector2(300, 0)], "residential", {"lit": "yes"})], "buildings": h,
		"lamps": {"id": ids, "xy": xy, "tags": {0: {"height": "10"}, 1: {"support": "wall_mounted"}}}, "reach": 400.0, "lat": LAT, "lon": LON}
	o = PoleLayout.plan(dense)
	ck((o["poles"] as Array).is_empty(), "over 15 % built, the lines are underground")
	ck(bool(o["stats"]["surveyed"]) and _by_src(o["lights"], "derived") == 0, "a surveyed town gets no guessed lights")
	ck(_by_src(o["lights"], "mapped") == 12, "all its mapped ones")
	ck(is_equal_approx(o["lights"][0]["h"], 10.0) and o["lights"][1]["kind"] == "head", "a lamp's height and mount are read")
	ck((o["lights"][2]["dir"] as Vector2).is_equal_approx(Vector2(0, -1)), "a lamp faces its road")


func _test_lights() -> void:
	ck(PoleLayout.light_rule({"lit": "yes"}, "residential", false) == "full", "lit=yes: all along")
	ck(PoleLayout.light_rule({"lit": "no"}, "residential", true) == "none", "lit=no: none")
	ck(PoleLayout.light_rule({}, "residential", true) == "corner", "a town street: at its junctions")
	ck(PoleLayout.light_rule({}, "residential", false) == "none", "open country: none")
	ck(PoleLayout.light_rule({"lit": "24/7"}, "service", true) == "none", "a driveway: none")
	var o := PoleLayout.plan(_town())
	ck((o["lights"] as Array).size() == 1, "one light at the one junction (%d)" % (o["lights"] as Array).size())
	var l: Dictionary = o["lights"][0]
	ck((l["pos"] as Vector2).length() < 25.0 and (l["dir"] as Vector2).dot(-(l["pos"] as Vector2)) > 0.0, "beside it, facing it")
	ck(int(l["feeder"]) == 1, "on the town's feeder")
	var inp := _town()
	inp["roads"][0]["tags"]["lit"] = "yes"
	o = PoleLayout.plan(inp)
	ck((o["lights"] as Array).size() >= 11 and (o["lights"] as Array).size() <= 14, "45 m apart along a lit street (%d)" % (o["lights"] as Array).size())
	var shared := (o["lights"] as Array).filter(func(d: Dictionary) -> bool: return int(d["pole"]) >= 0)
	var same := true
	for d: Dictionary in shared:
		same = same and (d["pos"] as Vector2) == (o["poles"][d["pole"]]["pos"] as Vector2)
	ck(shared.size() >= 3 and same, "sharing a pole where one is within 8 m (%d)" % shared.size())
	inp["roads"][0]["tags"]["width"] = "16"
	o = PoleLayout.plan(inp)
	var n := 0
	for d: Dictionary in o["lights"]:
		n += 1 if (d["pos"] as Vector2).y < 0.0 else 0
	ck(n >= 4, "both sides of a wide street (%d north)" % n)
	inp["derived_lights"] = false
	ck((PoleLayout.plan(inp)["lights"] as Array).is_empty(), "switched off, none")
	inp = _town()
	inp["lamps"] = {"id": PackedInt64Array([9]), "xy": PackedVector2Array([Vector2(8, 8)]), "tags": {}}
	o = PoleLayout.plan(inp)
	ck(_ids(o["lights"]) == ["n9"], "a mapped lamp stands for the guessed one")


func _test_edits() -> void:
	var base := PoleLayout.plan(_town())
	var inp := _town()
	var id: String = base["poles"][4]["id"]
	inp["overrides"] = {id: {"hide": true}, base["poles"][5]["id"]: {"pos": Vector2(-70, 9)}}
	inp["own"] = [{"id": "o1", "kind": "pole", "pos": Vector2(-120, 30)}, {"id": "o2", "kind": "lamp", "pos": Vector2(-150, 10)}]
	var o := PoleLayout.plan(inp)
	ck(not _ids(o["poles"]).has(id), "a hidden pole is gone")
	ck((o["poles"][_ids(o["poles"]).find(base["poles"][5]["id"])]["pos"] as Vector2) == Vector2(-70, 9), "a moved one stands where it was put")
	ck(_by_src(o["poles"], "yours") == 1 and _by_src(o["lights"], "yours") == 1, "your own are kept as yours")
	var good := true
	for s: Dictionary in o["spans"]:
		good = good and int(s["a"]) < (o["poles"] as Array).size() and int(s["b"]) < (o["poles"] as Array).size() and s["a"] != s["b"]
	ck(good, "wires still name real poles")


func _test_wires() -> void:
	ck(is_equal_approx(WireBuilder.sag_for(40.0), 0.672), "0.67 m of sag on 40 m")
	ck(is_equal_approx(WireBuilder.y_at(10, 12, 1.0, 0.5), 10.0), "the sag is at the middle")
	ck(is_equal_approx(WireBuilder.y_at(10, 12, 1.0, 0.0), 10.0) and is_equal_approx(WireBuilder.y_at(10, 12, 1.0, 1.0), 12.0), "the ends are tied")
	var g := PackedFloat32Array()
	for i in 6:
		g.append(0.06 * 40.0 * float(i) / 5.0)
	var f := WireBuilder.fit_span(8.0, 8.0 + 2.4, g, 40.0)
	ck(is_equal_approx(f["sag"], WireBuilder.sag_for(40.0)) and f["raise"] == 0.0, "a 6 % slope needs nothing")
	var ok := true
	for i in range(1, 5):
		ok = ok and WireBuilder.y_at(8.0, 10.4, f["sag"], float(i) / 5.0) - g[i] >= WireBuilder.CLEAR_M
	ck(ok, "and keeps 4.7 m under it")
	var hump := PackedFloat32Array([0, 2.0, 4.0, 4.0, 2.0, 0])
	f = WireBuilder.fit_span(8.0, 8.0, hump, 60.0)
	ck(float(f["raise"]) > 0.5, "over a hump the poles are raised (%.2f)" % f["raise"])
	ck(8.0 + float(f["raise"]) - WireBuilder.sag_for(60.0) * 0.35 - 4.0 >= WireBuilder.CLEAR_M - 0.03, "enough")
	var low := PackedFloat32Array([0, 1.4, 2.4, 2.4, 1.4, 0])
	f = WireBuilder.fit_span(8.0, 8.0, low, 50.0)
	ck(float(f["sag"]) < WireBuilder.sag_for(50.0) and f["raise"] == 0.0, "over a rise the wire is pulled tighter first")
	var s := WireBuilder.Strip.new()
	s.add(Vector3(0, 8, 0), Vector3(40, 8, 0), 0.7, 0.01, 0.5, 3, 8)
	ck(s.v.size() == 18 and s.ix.size() == 48, "a span is a ribbon of 8 pieces")
	ck(is_equal_approx(s.v[8].y, 7.3) and is_equal_approx(s.v[8].x, 20.0), "its middle hangs 0.7 m down")
	ck(floori(s.uv2[0].y) == 3, "it knows its feeder")
	var a := PoleBuilder.frame(Vector3.ZERO, Vector2(1, 0))
	var b := PoleBuilder.frame(Vector3(40, 0, 0), Vector2(-1, 0))
	var w := WireBuilder.span_wires("three", "three", a, "three", b, 0.5)
	ck(w.size() == 4, "three wires and the house line")
	ck(signf((w[0][0] as Vector3).z) == signf((w[0][1] as Vector3).z), "they do not cross when two poles face each other")
	ck(WireBuilder.span_wires("single", "three", a, "single", b, 0.5).size() == 2, "one wire and the house line on a side street")
	ck(WireBuilder.span_wires("drop", "single", a, "drop", b, 0.5).size() == 1, "only the house line to a yard pole")


func _test_shapes() -> void:
	var wound := true
	var small := true
	var far := true
	for t: String in PoleBuilder.TYPES:
		for near: bool in [true, false]:
			var g := PoleBuilder.geo(t, near)
			for i in range(0, g.v.size(), 3):
				var n := (g.v[i + 1] - g.v[i]).cross(g.v[i + 2] - g.v[i])
				wound = wound and n.dot(g.n[i] + g.n[i + 1] + g.n[i + 2]) <= 1e-9
			if near:
				small = small and g.v.size() / 3 <= 300
			else:
				far = far and g.v.size() / 3 <= 40
	ck(wound, "every face is wound to be seen from outside")
	ck(small, "at most 300 triangles near")
	ck(far, "at most 40 far")
	var lens := true
	for t: String in PoleBuilder.LAMPS:
		var c := PoleBuilder.geo(t, true).c
		var lit := false
		for k in c:
			lit = lit or k.a > 0.5
		lens = lens and lit
	ck(lens, "every lamp has a lens that lights")
	ck(is_equal_approx(PoleBuilder.POLE_TOP + PoleBuilder.BURIED_M, 12.2), "a 40 ft pole, 1.8 m of it in the ground")
	var x := PoleBuilder.frame(Vector3(1, 2, 3), Vector2(0, 1))
	ck((x * Vector3(0, 0, 1)).is_equal_approx(Vector3(1, 2, 4)) and x.basis.determinant() > 0.0, "a lamp's front points along its direction")


func _test_build() -> void:
	var inp := _town()
	var job := {"inp": inp}
	CityPoles._plan_job(job)
	var q: PackedVector2Array = job["q"]
	var h := PackedFloat32Array()
	for p in q:
		h.append(p.x * 0.02 + 5.0)
	job["h"] = h
	CityPoles._build_job(job)
	var n := 0
	var kinds := {}
	for k: Vector2i in job["blocks"]:
		for t: String in job["blocks"][k]["mm"]:
			var c := (job["blocks"][k]["mm"][t] as PackedFloat32Array).size() / 16
			kinds[t] = int(kinds.get(t, 0)) + c
			n += c
	var o: Dictionary = job["out"]
	ck(int(kinds.get("single", 0)) + int(kinds.get("drop", 0)) + int(kinds.get("three", 0)) == (o["poles"] as Array).size(), "every pole is in one block")
	ck(int(kinds.get("card", 0)) == (o["lights"] as Array).size() and int(kinds.get("disc", 0)) == int(kinds["card"]), "every light has its glow and its pool")
	var d: Dictionary = o["drops"][0]
	var y := (d["at"] as Vector3).y - ((d["at"] as Vector3).x * 0.02 + 5.0)
	ck(y > 2.3 and y < 7.4, "a house line meets the eave (%.1f m)" % y)
	var hs := []
	for k: Vector2i in job["blocks"]:
		hs.append(job["blocks"][k]["hash"])
	var job2 := {"inp": _town()}
	CityPoles._plan_job(job2)
	job2["h"] = h
	CityPoles._build_job(job2)
	var hs2 := []
	for k: Vector2i in job2["blocks"]:
		hs2.append(job2["blocks"][k]["hash"])
	ck(hs == hs2, "the same town builds the same blocks, so nothing is stood up twice")


func _test_text() -> void:
	var inc := FileAccess.get_file_as_string("res://core/city/city_power.gdshaderinc")
	ck(inc.contains("float city_power(float feeder)") and inc.contains("grid_power"), "one function says who has power")
	var all := true
	var no_inst := true
	for f in ["pole", "street_light_glow", "street_light_spill"]:
		var s := FileAccess.get_file_as_string("res://core/city/%s.gdshader" % f)
		all = all and s.contains("city_power.gdshaderinc") and s.contains("city_power(") and s.contains("npc_night")
		no_inst = no_inst and not s.contains("instance uniform")
	ck(all, "every light asks it, and the night")
	var rt := FileAccess.get_file_as_string("res://core/city/street_light_runtime.gd")
	ck(inc.contains("smoothstep(0.10, 0.34, night)") and rt.contains("ON_FROM := 0.10") and rt.contains("ON_FULL := 0.34"),
		"the lamps come on at one darkness on the CPU and the GPU")
	ck(no_inst, "no per-object uniforms")
	ck(FileAccess.get_file_as_string("res://core/city/street_light_glow.gdshader").contains("fog_disabled"), "glow is not fogged into sheets")
	var l := CityLayer.new()
	ck(not l.is_on(CityLayer.POLES) and not l.is_on(CityLayer.LIGHTS), "an older world starts with nothing guessed")
	l.defaults_on = true
	ck(l.is_on(CityLayer.POLES) and l.is_on(CityLayer.LIGHTS), "a new one with both")
	var lights := []
	for q in [RenderProfile.QUALITY_LOW, RenderProfile.QUALITY_MEDIUM, RenderProfile.QUALITY_HIGH, RenderProfile.QUALITY_ULTRA]:
		lights.append(int(RenderProfile.city_profile(q)["lights"]))
	ck(lights == [0, 6, 12, 24], "real lights by graphics setting")
