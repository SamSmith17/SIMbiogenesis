extends SceneTree
## Offline checks for transmission towers and lines (F-058 slice 4b).
## Godot.exe.exe --headless --path . --script core/city/tower_selftest.gd

const EXPECTED_CHECKS := 69
var _n := 0
var _bad := 0


func ck(ok: bool, what: String) -> void:
	_n += 1
	if not ok:
		_bad += 1
		print("FAIL ", what)


func _initialize() -> void:
	_test_tags()
	_test_shapes()
	_test_ties()
	_test_mesh()
	_test_layout()
	_test_edges()
	_test_yards()
	_test_sag()
	_test_build()
	if _n != EXPECTED_CHECKS:
		_bad += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("tower selftest: %d checks, %d failed - %s" % [_n, _bad, "PASS" if _bad == 0 else "FAIL"])
	quit(0 if _bad == 0 else 1)


func _test_tags() -> void:
	ck(TowerSpec.kv_of("230000") == 230, "a voltage in volts")
	ck(TowerSpec.kv_of("92000;230000") == 230, "of several voltages the highest")
	ck(TowerSpec.kv_of("") == 0 and TowerSpec.kv_of("high") == 0 and TowerSpec.kv_of(null) == 0, "no voltage, or a word, is not said")
	ck(TowerSpec.class_of(0)[1] == TowerSpec.UNKNOWN_KV, "an unknown voltage is taken as middling")
	for c: Array in [[69, 18.0], [92, 21.0], [161, 25.0], [230, 24.0], [345, 40.0], [500, 40.0], [765, 40.0]]:
		ck(TowerSpec.class_of(c[0])[2] == c[1], "%d kV stands %d m" % c)
	ck(TowerSpec.cables_of({}) == 3 and TowerSpec.cables_of({"circuits": "2"}) == 6, "three wires a circuit when not said")
	ck(TowerSpec.cables_of({"cables": "3;3"}) == 6 and TowerSpec.cables_of({"cables": "2"}) == 2, "cables as mapped")
	ck(TowerSpec.cables_of({"cables": "99"}) == TowerSpec.MAX_CABLES, "never more than fit")


func _test_shapes() -> void:
	ck(TowerSpec.shape_of("tower", {}, 69, 3) == "lattice", "a mapped tower is a lattice at any voltage")
	ck(TowerSpec.shape_of("pole", {}, 115, 3) == "pole", "a mapped pole is a pole")
	ck(TowerSpec.shape_of("pole", {}, 230, 3) == "hframe", "at 230 kV on poles, a frame of two")
	ck(TowerSpec.shape_of("pole", {}, 230, 6) == "pole", "two circuits do not fit on it")
	ck(TowerSpec.shape_of("tower", {"structure": "tubular"}, 345, 6) == "pole", "the structure tag wins")
	ck(TowerSpec.shape_of("pole", {"structure": "lattice"}, 115, 3) == "lattice", "both ways")
	ck(TowerSpec.shape_of("portal", {}, 230, 3) == "portal", "a portal is a portal")
	ck(TowerSpec.shape_of("tower", {}, 500, 3) == "flat" and TowerSpec.shape_of("tower", {}, 500, 6) == "lattice", "one big circuit hangs level, two do not")
	ck(TowerSpec.make("tower", {"height": "52 m"}, 230, 3)["h"] == 51.0, "a mapped height wins, to the nearest 3 m")
	for n in range(1, 13):
		for de: String in ["", "one-level", "donau", "donau_inverse", "three-level", "barrel", "two-level"]:
			var s := TowerSpec.make("tower", {"design": de}, 230, n)
			if (s["ties"] as Array).size() != n:
				ck(false, "%d wires on a %s tower" % [n, de])
	ck(true, "every design holds every number of wires")
	var d := TowerSpec.make("tower", {"design": "donau"}, 380, 6)
	ck(d["arms"].size() == 2 and d["arms"][0]["x1"] > d["arms"][1]["x1"], "a donau tower's lower arm is the longer")
	var one := TowerSpec.make("tower", {"design": "one-level"}, 110, 6)
	ck(one["arms"].size() == 1, "one level has one arm")
	var big := TowerSpec.make("tower", {}, 500, 3)
	var small := TowerSpec.make("tower", {}, 115, 3)
	ck(big["ins"] > small["ins"] and big["arms"][-1]["x1"] - big["arms"][-1]["x0"] > 0.0, "higher voltage, longer insulators")
	ck(TowerSpec.make("pole", {}, 69, 3)["shields"].is_empty() and small["shields"].size() == 1, "a shield wire from 92 kV up")


func _test_ties() -> void:
	var a: Dictionary = TowerSpec.make("tower", {}, 230, 6)
	var m := TowerSpec.match_ties(a["ties"], a["ties"], 6, false)
	ck(m.size() == 6 and m.all(func(p: Array) -> bool: return p[0] == p[1]), "alike towers: each wire to its own place")
	var t := TowerSpec.match_ties(a["ties"], a["ties"], 6, true)
	var ok := t.size() == 6
	for p: Array in t:
		ok = ok and is_equal_approx((a["ties"][p[0]] as Vector3).x, -(a["ties"][p[1]] as Vector3).x)
	ck(ok, "a tower turned round takes them on its other side")
	var b: Dictionary = TowerSpec.make("portal", {}, 230, 3)
	var u := TowerSpec.match_ties(a["ties"], b["ties"], 6, false)
	ck(u.size() == 3, "only as many as the smaller holds")
	ck(TowerSpec.match_ties([], a["ties"], 3, false).is_empty(), "none to none")


func _test_mesh() -> void:
	var tris := 0
	var wound := true
	var fine := true
	for a: Array in [["tower", {}, 230, 6], ["tower", {"design": "donau"}, 380, 6], ["tower", {"design": "barrel"}, 380, 12], ["tower", {}, 500, 3],
			["pole", {}, 115, 3], ["pole", {}, 230, 3], ["portal", {}, 110, 6], ["pole", {"structure": "tubular"}, 345, 6]]:
		var s := TowerSpec.make(a[0], a[1], a[2], a[3])
		var g := TowerBuilder.geo(s)
		tris = maxi(tris, g.v.size() / 3)
		for i in range(0, g.v.size(), 3):
			wound = wound and (g.v[i + 1] - g.v[i]).cross(g.v[i + 2] - g.v[i]).dot(g.n[i] + g.n[i + 1] + g.n[i + 2]) <= 0.0001
		var lo := INF
		var hi := -INF
		for p in g.v:
			fine = fine and p.is_finite()
			lo = minf(lo, p.y)
			hi = maxf(hi, p.y)
		fine = fine and absf(lo + TowerBuilder.BURIED_M) < 0.6 and absf(hi - float(s["h"])) < 0.8
		# A wire hangs from something: the member under each tie reaches it.
		for t: Vector3 in s["ties"]:
			var near := INF
			for m: TowerBuilder.Bar in TowerBuilder.members(s):
				near = minf(near, minf(m.a.distance_to(t), m.b.distance_to(t)))
			fine = fine and near < 0.1
	ck(tris <= 1300, "a tower is at most 1,300 triangles close up (%d)" % tris)
	ck(wound, "every triangle faces out")
	ck(fine, "legs in the ground, the top at its height, a string to every wire")
	var s := TowerSpec.make("tower", {}, 500, 3)
	ck(TowerBuilder.lines(s).size() <= 45, "the far picture is at most 45 lines (%d)" % TowerBuilder.lines(s).size())
	ck(TowerBuilder.feet(s).size() == 4 and TowerBuilder.feet(TowerSpec.make("pole", {}, 230, 3)).size() == 2, "four legs, two legs")


## A line of `pts`; a tower node at each listed index.
func _pack(pts: Array, at: Array, tags: Dictionary = {}, power: String = "tower") -> Dictionary:
	var t := tags.duplicate()
	t["power"] = "line"
	if not t.has("voltage"):
		t["voltage"] = "230000"
	var xy := PackedVector2Array()
	var ids := PackedInt64Array()
	var tt := {}
	for i: int in at:
		tt[ids.size()] = {"power": power}
		xy.append(pts[i])
		ids.append(9000000001 + i)
	return {"lines": [{"id": 77, "points": PackedVector2Array(pts), "tags": t}], "towers": {"id": ids, "xy": xy, "tags": tt},
		"substations": [], "half": 10000.0}


func _test_layout() -> void:
	var p := _pack([Vector2(0, 0), Vector2(250, 0), Vector2(500, 0), Vector2(750, 10)], [0, 1, 2, 3])
	var o := TransmissionLayout.plan(p)
	ck(o["towers"].size() == 4 and o["stats"]["derived"] == 0 and o["spans"].size() == 3, "mapped towers and nothing else")
	ck(o["towers"][0]["id"] == "n9000000001" and o["towers"][0]["src"] == "mapped", "known by their map number")
	ck(absf((o["towers"][1]["dir"] as Vector2).dot(Vector2.RIGHT)) > 0.999, "it stands across its line")
	ck(str(TransmissionLayout.plan(p)) == str(o), "the same every time")
	# No nodes at all: a bend gets one, a straight point does not, a long gap is filled.
	o = TransmissionLayout.plan(_pack([Vector2(0, 0), Vector2(200, 0), Vector2(400, 0), Vector2(600, 200), Vector2(600, 1700)], []))
	ck(o["stats"]["mapped"] == 0 and o["towers"].all(func(t: Dictionary) -> bool: return t["src"] == "derived"), "guessed ones say so")
	var at := func(v: Vector2) -> bool: return o["towers"].any(func(t: Dictionary) -> bool: return (t["pos"] as Vector2).is_equal_approx(v))
	ck(at.call(Vector2(400, 0)) and not at.call(Vector2(200, 0)), "one at the bend, none at a straight point")
	var longest := 0.0
	for s: Dictionary in o["spans"]:
		longest = maxf(longest, (o["towers"][s["a"]]["pos"] as Vector2).distance_to(o["towers"][s["b"]]["pos"]))
	ck(longest <= TransmissionLayout.SPAN_MAX_M and at.call(Vector2(600, 500)), "a long gap is filled (longest %.0f m)" % longest)
	ck(TransmissionLayout.plan(_pack([Vector2(0, 0), Vector2(600, 0)], [0, 1]))["towers"].size() == 2, "a long span between two mapped towers stays")
	o = TransmissionLayout.plan(_pack([Vector2(0, 0), Vector2(300, 0)], [0, 1], {"location": "underground"}))
	ck(o["towers"].is_empty(), "a buried line is not drawn")
	p = _pack([Vector2(0, 0), Vector2(300, 0)], [0, 1])
	(p["lines"][0]["tags"] as Dictionary)["power"] = "cable"
	ck(TransmissionLayout.plan(p)["towers"].is_empty(), "nor a cable")
	# Two circuits mapped as two ways on the same towers.
	p = _pack([Vector2(0, 0), Vector2(300, 0)], [0, 1], {"cables": "3"})
	var twin: Dictionary = (p["lines"][0] as Dictionary).duplicate(true)
	twin["id"] = 78
	p["lines"].append(twin)
	o = TransmissionLayout.plan(p)
	ck(o["spans"].size() == 1 and o["spans"][0]["n"] == 6 and o["towers"][0]["n"] == 6, "two lines on one row of towers hang side by side")
	ck(o["stats"]["feeders"] == 1, "joined lines are one feeder")
	# A guessed tower is like the mapped ones of its line.
	o = TransmissionLayout.plan(_pack([Vector2(0, 0), Vector2(200, 0), Vector2(300, 200)], [0, 1], {}, "pole"))
	ck(o["towers"][2]["src"] == "derived" and o["towers"][2]["power"] == "pole", "a guessed one is like its neighbours")
	o = TransmissionLayout.plan(_pack([Vector2(0, 0), Vector2(300, 0)], [0, 1]).merged({"offset": Vector2(5, -3)}))
	ck(o["towers"][0]["pos"] == Vector2(5, -3), "moved with the map's own shift")


func _test_edges() -> void:
	var p := _pack([Vector2(-3000, 0), Vector2(-500, 0), Vector2(0, 0), Vector2(500, 0), Vector2(3000, 0)], [0, 1, 2, 3, 4])
	p["half"] = 1000.0
	var o := TransmissionLayout.plan(p)
	var most := 0.0
	for t: Dictionary in o["towers"]:
		most = maxf(most, absf((t["pos"] as Vector2).x))
	ck(most <= 1000.0 and most > 900.0, "a line stops at the edge of the world (%.0f m)" % most)
	ck(o["spans"].size() == 4, "and reaches it both ways")
	p = _pack([Vector2(5000, 0), Vector2(6000, 0)], [0, 1])
	p["half"] = 1000.0
	ck(TransmissionLayout.plan(p)["towers"].is_empty(), "a line outside is not there")


func _test_yards() -> void:
	var p := _pack([Vector2(0, 0), Vector2(200, 0), Vector2(400, 0)], [0, 1, 2])
	p["substations"] = [{"id": 5, "points": PackedVector2Array([Vector2(300, -80), Vector2(460, -80), Vector2(460, 80), Vector2(300, 80), Vector2(300, -80)]), "tags": {}}]
	var o := TransmissionLayout.plan(p)
	var last: Vector2 = o["towers"][-1]["pos"]
	ck(o["towers"].size() == 3 and last.is_equal_approx(Vector2(300, 0)), "a line ends at the substation's fence")
	ck(o["towers"][-1]["power"] == "portal" and o["towers"][-1]["src"] == "derived", "on a portal")
	(p["substations"][0]["tags"] as Dictionary)["location"] = "underground"
	ck((TransmissionLayout.plan(p)["towers"][-1]["pos"] as Vector2).x == 400.0, "a buried substation does not stop it")


func _test_sag() -> void:
	ck(absf(TransmissionRuntime.sag_for(300.0) - 8.1) < 0.01 and TransmissionRuntime.sag_for(2000.0) <= 80.0, "8 m on 300 m")
	var flat := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0])
	var f := TransmissionRuntime.fit_span(20.0, 20.0, flat, 250.0, 7.0)
	ck(f["short"] == 0.0 and is_equal_approx(f["sag"], TransmissionRuntime.sag_for(250.0)), "room enough: the full sag")
	f = TransmissionRuntime.fit_span(14.0, 14.0, flat, 300.0, 7.0)
	ck(f["short"] == 0.0 and f["sag"] < TransmissionRuntime.sag_for(300.0), "less room: pulled tighter")
	f = TransmissionRuntime.fit_span(10.0, 10.0, flat, 400.0, 7.0)
	ck(f["short"] > 3.0, "no room: the towers are too short")


func _job(p: Dictionary, hill: float) -> Dictionary:
	var res := 65
	var g := PackedFloat32Array()
	for r in res:
		for c in res:
			g.append(hill * maxf(0.0, 1.0 - absf(float(c) - 34.0) / 2.0))
	var job := {"inp": p.merged({"grid": g, "res": res, "extent_m": 6400.0, "center": 0.0, "detail_half": 0.0})}
	TransmissionRuntime._plan_job(job)
	TransmissionRuntime._build_job(job)
	return job


func _test_build() -> void:
	var p := _pack([Vector2(-600, 0), Vector2(-300, 0), Vector2(0, 0), Vector2(300, 0), Vector2(600, 0)], [0, 1, 2, 3, 4], {"cables": "3"})
	var job := _job(p, 0.0)
	var o: Dictionary = job["out"]
	ck((job["close"] as PackedInt32Array).is_empty(), "off the detailed square no height is asked of the game")
	ck(o["stats"]["wires"] == 12, "three wires a span (%d)" % o["stats"]["wires"])
	var near := 0
	var far := 0
	for k: Vector3i in job["blocks"]:
		if k.z == 0:
			for key: String in job["blocks"][k]["mm"]:
				near += (job["blocks"][k]["mm"][key] as PackedFloat32Array).size() / 16
		else:
			far += 1 if job["blocks"][k]["wire"] is ArrayMesh and job["blocks"][k]["steel"] is ArrayMesh else 0
	ck(near == 5 and far >= 1, "every tower close up, lines and wires far off")
	var ok := true
	for t: Dictionary in o["towers"]:
		ok = ok and t["y"] == 0.0
	ck(ok, "feet on the ground")
	# A ridge under one span: its towers grow until the wires clear it.
	var h0: float = o["specs"][o["towers"][2]["key"]]["h"]
	job = _job(p, 12.0)
	o = job["out"]
	var short := 0.0
	for s: Dictionary in o["spans"]:
		short = maxf(short, s["short"])
	ck(o["specs"][o["towers"][2]["key"]]["h"] > h0 and short <= 0.01, "towers either side of a ridge are taller, and the wires clear it")
	var again := _job(p, 12.0)
	var same := true
	for k: Vector3i in job["blocks"]:
		same = same and job["blocks"][k]["hash"] == again["blocks"][k]["hash"]
	ck(same, "built again it is the same, so nothing is stood up twice")
	for f: String in DirAccess.get_files_at("res://core/city"):
		if f.begins_with("transmission") and f.ends_with(".gd"):
			var src := FileAccess.get_file_as_string("res://core/city/" + f)
			ck(not src.contains("SolarUI") and not src.contains("SystemGraph") and not src.contains("ResourceFlow"), "%s reads nothing of the simulation" % f)
