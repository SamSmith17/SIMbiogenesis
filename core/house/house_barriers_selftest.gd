extends SceneTree

## Offline checks for fences and retaining walls round a house (HouseBarriers,
## HouseBarrierBuilder, the pads HouseSite asks of the ground).
## Run (after --import):
##   Godot --headless --path . --script core/house/house_barriers_selftest.gd

const EXPECTED_CHECKS := 78

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_data()
	_test_path()
	_test_fence()
	_test_gates()
	_test_wall()
	_test_ground()
	_test_draw()
	_test_site()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL ran %d checks, expected %d (a test function stopped early?)" % [total, EXPECTED_CHECKS])
	print("HOUSE BARRIERS SELFTEST %s  (%d checks)" % ["PASS" if _fail == 0 else "FAIL (%d)" % _fail, _pass + _fail])
	quit(0 if _fail == 0 else 1)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.4f vs %.4f)" % [what, a, b])


func _spec() -> Dictionary:
	var doc := HouseDoc.from_footprint(PackedVector2Array([Vector2(-5, -4), Vector2(5, -4), Vector2(5, 4), Vector2(-5, 4)]), 1)
	return HouseSync.apply_plan({"roof_pitch_deg": 22.0}, doc)


func _line() -> PackedVector2Array:
	return PackedVector2Array([Vector2(8, 6), Vector2(14, 6), Vector2(14, 12)])


func _test_data() -> void:
	var doc := {}
	_ok(not HouseBarriers.has_any(doc), "a plan starts with none")
	_ok(HouseBarriers.add(doc, "fence", PackedVector2Array([Vector2(0, 0), Vector2(0.2, 0)])) == "", "too short is refused")
	_ok(HouseBarriers.add(doc, "hedge", _line()) == "", "an unknown kind is refused")
	var id := HouseBarriers.add(doc, "fence", _line())
	var o := HouseBarriers.find(doc, id)
	_ok(id == "b1" and HouseBarriers.is_id(id) and not HouseBarriers.is_id("o1"), "ids are b<n>")
	_ok(str(o["style"]) == "picket" and is_equal_approx(float(o["h_m"]), 1.1) and str(o["color"]) == "white", "a picket fence by default")
	HouseBarriers.set_keys(doc, id, {"style": "privacy"})
	_ok(is_equal_approx(float(o["h_m"]), 1.8) and str(o["color"]) == "wood", "a new style comes at its own height and colour")
	HouseBarriers.set_keys(doc, id, {"h_m": 9.0})
	_near(float(o["h_m"]), 3.5, 0.001, "heights are kept sensible")
	var id2 := HouseBarriers.add(doc, "retwall", _line(), {"material": "marble", "h_m": 1.5})
	var w := HouseBarriers.find(doc, id2)
	_ok(id2 == "b2" and str(w["material"]) == "stone" and is_equal_approx(float(w["h_m"]), 1.5), "a wall; an unknown material is stone")
	_ok(HouseBarriers.move(doc, id, Vector2(1, 0)) and HouseBarriers.pts_of(o)[0] == Vector2(9, 6), "moving moves every point")
	_ok(HouseBarriers.move_point(doc, id, 2, Vector2(15, 13)) and HouseBarriers.pts_of(o)[2] == Vector2(15, 13), "one point moves alone")
	var at := HouseBarriers.insert_point(doc, id, Vector2(12, 6.1))
	_ok(at == 1 and HouseBarriers.pts_of(o).size() == 4 and HouseBarriers.pts_of(o)[1].is_equal_approx(Vector2(12, 6)), "a new point lands on the line")
	_ok(HouseBarriers.remove_point(doc, id, 1) and HouseBarriers.pts_of(o).size() == 3, "and can be taken away")
	var two := HouseBarriers.add(doc, "fence", PackedVector2Array([Vector2(0, 20), Vector2(3, 20)]))
	_ok(not HouseBarriers.remove_point(doc, two, 0), "a path keeps two points")
	_ok(HouseBarriers.remove(doc, id2) and HouseBarriers.find(doc, id2).is_empty() and HouseBarriers.list(doc).size() == 2, "removed")
	var back: Dictionary = JSON.parse_string(JSON.stringify(doc))
	_ok(HouseBarriers.pts_of(HouseBarriers.find(back, id)).size() == 3 and str(HouseBarriers.find(back, id)["style"]) == "privacy", "it survives the save file")


func _test_path() -> void:
	var o := {"pts": [[0, 0], [6, 0], [6, 6]], "curved": false}
	var p := HouseBarriers.path_of(o)
	_ok(p.size() == 3, "a straight path is its points")
	_near(HouseBarriers.length_of(p), 12.0, 0.001, "its length")
	o["curved"] = true
	var c := HouseBarriers.path_of(o)
	_ok(c.size() > 12 and c[0] == Vector2(0, 0) and c[c.size() - 1] == Vector2(6, 6), "a curved path starts and ends on its ends")
	var through := false
	var max_step := 0.0
	for i in c.size():
		through = through or c[i].distance_to(Vector2(6, 0)) < 1e-4
		if i > 0:
			max_step = maxf(max_step, c[i].distance_to(c[i - 1]))
	_ok(through, "and passes through every point")
	_ok(max_step < 0.6, "in short steps (%.2f m)" % max_step)
	var cl := HouseBarriers.length_of(c)
	_ok(cl > 8.4 and cl < 13.5, "about as long as the points are apart (%.2f m)" % cl)
	var two := HouseBarriers.path_of({"pts": [[0, 0], [4, 0]], "curved": true})
	_ok(two.size() == 2, "two points are a straight line however it is set")
	var at := HouseBarriers.at_length(p, 9.0)
	_ok((at["p"] as Vector2).is_equal_approx(Vector2(6, 3)) and (at["dir"] as Vector2).is_equal_approx(Vector2(0, 1)), "a place along it")
	var nr := HouseBarriers.nearest(p, Vector2(6.4, 2.0))
	_near(float(nr["s"]), 8.0, 0.001, "the nearest place to a point")
	_ok(HouseBarriers.left_of(Vector2(1, 0)).is_equal_approx(Vector2(0, -1)), "left of east is up the page")
	var off := HouseBarriers.offset_path(p, 1.0)
	_ok(off[0].is_equal_approx(Vector2(0, -1)) and off[1].is_equal_approx(Vector2(7, -1)) and off[2].is_equal_approx(Vector2(7, 6)), "an offset keeps its distance round a corner")
	_near(absf(HouseGeo.area(HouseBarriers.strip(PackedVector2Array([Vector2(0, 0), Vector2(10, 0)]), 0.5, 2.5))), 20.0, 0.001, "a strip beside a line")


func _test_fence() -> void:
	var doc := {}
	var id := HouseBarriers.add(doc, "fence", _line(), {"style": "rail"})
	var o := HouseBarriers.find(doc, id)
	var parts := HouseBarriers.fence_parts(o, 0.35)
	var posts: Array = parts["posts"]
	var spans: Array = parts["spans"]
	_ok(posts.size() == spans.size() + 1 and posts.size() >= 7, "posts at the ends and between the runs (%d)" % posts.size())
	var corner := false
	var far := 0.0
	for q: Dictionary in posts:
		corner = corner or (q["p"] as Vector2).distance_to(Vector2(14, 6)) < 1e-3
	for s: Dictionary in spans:
		far = maxf(far, (s["a"] as Vector2).distance_to(s["b"]))
	_ok(corner, "a post stands on the corner")
	_ok(far <= HouseBarriers.POST_STEP_M + 1e-3, "no run longer than a rail (%.2f m)" % far)
	_near(float((posts[0] as Dictionary)["y"]), -0.35, 0.001, "with no ground read it stands on the house's ground")
	HouseBarriers.fit_ground(doc, id, func(p: Vector2) -> float: return -1.0 + 0.1 * p.x, 0.35)
	var p2: Array = HouseBarriers.fence_parts(o, 0.35)["posts"]
	_near(float((p2[0] as Dictionary)["y"]), -0.2, 0.011, "it follows the ground at its first point")
	_near(float((p2[p2.size() - 1] as Dictionary)["y"]), 0.4, 0.011, "and at its last")
	var mid := 0.0
	for q2: Dictionary in p2:
		if (q2["p"] as Vector2).distance_to(Vector2(11, 6)) < 1.3:
			mid = float(q2["y"])
	_ok(mid > -0.2 and mid < 0.4, "posts between stand on the ground between")
	HouseBarriers.set_keys(doc, id, {"curved": true})
	var cp: Array = HouseBarriers.fence_parts(o, 0.35)["posts"]
	_ok(cp.size() >= 6, "a curved fence has its posts along the curve")


func _test_gates() -> void:
	var doc := {}
	var id := HouseBarriers.add(doc, "fence", PackedVector2Array([Vector2(0, 0), Vector2(10, 0)]))
	var o := HouseBarriers.find(doc, id)
	var g := HouseBarriers.add_gate(doc, id, 5.0)
	_ok(g == "g1" and (o["gates"] as Array).size() == 1, "a gate")
	_ok(HouseBarriers.add_gate(doc, id, 5.4) == "", "none on top of another")
	var g2 := HouseBarriers.add_gate(doc, id, 0.0, 1.2)
	_near(float(HouseBarriers.find_gate(o, g2)["at_m"]), 0.7, 0.011, "a gate at the end is kept on the fence")
	var parts := HouseBarriers.fence_parts(o, 0.35)
	_ok((parts["gates"] as Array).size() == 2, "each gate is its own opening")
	var open := true
	for s: Dictionary in parts["spans"]:
		var a: Vector2 = s["a"]
		var b: Vector2 = s["b"]
		if minf(a.x, b.x) < 5.45 and maxf(a.x, b.x) > 4.55:
			open = false
	_ok(open, "no fence runs across a gate")
	var gate: Dictionary = {}
	for gd: Dictionary in parts["gates"]:
		if str(gd["id"]) == g:
			gate = gd
	_near((gate["a"] as Vector2).distance_to(gate["b"]), 1.0, 0.001, "the opening is the gate's width")
	_ok(HouseBarriers.set_gate(doc, id, g, {"w_m": 3.0}), "a gate can be widened")
	_near(float(HouseBarriers.find_gate(o, g)["w_m"]), 3.0, 0.001, "to a double gate")
	var pk := HouseBarriers.pick(doc, Vector2(5.2, 0.05))
	_ok(str(pk.get("part", "")) == "gate" and str(pk.get("sid", "")) == g, "a click on a gate picks the gate")
	_ok(str(HouseBarriers.pick(doc, Vector2(8.5, 0.05)).get("part", "")) == "line", "a click on the fence picks the fence")
	_ok(str(HouseBarriers.pick(doc, Vector2(10.0, 0.05)).get("part", "")) == "point", "a click on an end picks that point")
	_ok(HouseBarriers.pick(doc, Vector2(5, 2)).is_empty(), "a click away from it picks nothing")
	_ok(HouseBarriers.remove_gate(doc, id, g) and (o["gates"] as Array).size() == 1, "a gate can be taken out")
	var w := HouseBarriers.add(doc, "retwall", PackedVector2Array([Vector2(0, 5), Vector2(10, 5)]))
	_ok(HouseBarriers.add_gate(doc, w, 5.0) == "", "a retaining wall takes no gate")


func _test_wall() -> void:
	var doc := {}
	# a wall running east: its left is north (-z)
	var id := HouseBarriers.add(doc, "retwall", PackedVector2Array([Vector2(0, 0), Vector2(10, 0)]),
		{"h_m": 1.2, "low_m": -0.5, "fill_w": 3.0, "cut_w": 2.0, "thick_m": 0.3})
	var o := HouseBarriers.find(doc, id)
	_near(HouseBarriers.wall_high(o, 0.35), 0.7, 0.001, "the high ground is the low ground plus what it holds back")
	var pads := HouseBarriers.wall_pads(o, 0.35)
	_ok(pads.size() == 2, "it asks two levels of the ground")
	var lo: Dictionary = pads[0]
	var hi: Dictionary = pads[1]
	_near(float(lo["y"]), -0.5, 0.001, "the low one")
	_near(float(hi["y"]), 0.7, 0.001, "the high one")
	var hb := HouseGeo.bounds(hi["poly"])
	var lb := HouseGeo.bounds(lo["poly"])
	_ok(hb.end.y < 0.0 and lb.end.y > 2.0, "high ground behind (left), low ground before")
	_ok(not hb.intersects(lb.grow(-0.01)), "the two do not overlap")
	_ok(lb.position.y < -HouseBarriers.STEP_BACK_M, "the low ground runs on under and behind the wall, so the step is hidden")
	HouseBarriers.set_keys(doc, id, {"high": "right"})
	_ok(HouseGeo.bounds((HouseBarriers.wall_pads(o, 0.35)[1] as Dictionary)["poly"]).position.y > 0.0, "swapped, the high ground is on the other side")
	_ok(HouseBarriers.works({"barriers": [{"id": "b1", "kind": "fence", "pts": [[0, 0], [5, 0]]}]}, 0.35).is_empty(), "a fence shapes no ground")


func _test_ground() -> void:
	var doc := {}
	var id := HouseBarriers.add(doc, "retwall", PackedVector2Array([Vector2(0, 0), Vector2(10, 0)]))
	var o := HouseBarriers.find(doc, id)
	# the land climbs to the south (+z): 0.4 m per metre, 0 at the wall
	var ok := HouseBarriers.fit_ground(doc, id, func(p: Vector2) -> float: return 0.4 * p.y, 0.35, true)
	_ok(ok and str(o["high"]) == "right", "the high side is the side the land is higher on")
	_near(float(o["h_m"]), 2.0, 0.051, "it holds back the difference across it")
	_near(HouseBarriers.wall_low(o, 0.35) + float(o["h_m"]) * 0.5, 0.0, 0.02, "half cut, half filled about the ground it stands on")
	_ok(not HouseBarriers.fit_ground(doc, id, func(_p: Vector2) -> float: return NAN, 0.35, true), "unknown ground changes nothing")


func _test_draw() -> void:
	var fs := 0.35
	for style: String in HouseBarriers.FENCE_STYLES:
		var doc := {}
		var id := HouseBarriers.add(doc, "fence", _line(), {"style": style})
		HouseBarriers.add_gate(doc, id, 3.0)
		var m := HouseMesh.new()
		HouseBarrierBuilder.emit(m, doc, fs)
		var good := m.triangle_count() > 40
		for s: String in ["wood", "trim"]:
			if m.has_surface(s):
				good = good and m.winding_ok(s)
		_ok(good, "a %s fence is drawn, wound clockwise (%d triangles)" % [style, m.triangle_count()])
	for mat: String in HouseBarriers.WALL_MATERIALS:
		var doc2 := {}
		HouseBarriers.add(doc2, "retwall", _line(), {"material": mat, "curved": mat == "stone"})
		var m2 := HouseMesh.new()
		HouseBarrierBuilder.emit(m2, doc2, fs)
		var good2 := m2.triangle_count() > 30
		for s2: String in ["wood", "trim"]:
			if m2.has_surface(s2):
				good2 = good2 and m2.winding_ok(s2)
		_ok(good2, "a %s wall is drawn, wound clockwise (%d triangles)" % [mat, m2.triangle_count()])
	var doc3 := {}
	var f := HouseBarriers.add(doc3, "fence", PackedVector2Array([Vector2(0, 0), Vector2(10, 0)]))
	var c0 := HouseMesh.new()
	HouseBarrierBuilder.collision(c0, doc3, fs)
	HouseBarriers.add_gate(doc3, f, 5.0)
	var c1 := HouseMesh.new()
	HouseBarrierBuilder.collision(c1, doc3, fs)
	_ok(c0.has_surface("col") and c1.triangle_count() < c0.triangle_count() + 13 and c1.triangle_count() > 0, "a fence stops you")
	var blocked := false
	var v: Array = c1._s["col"]["v"]
	for i in range(0, v.size(), 3):
		var cx := ((v[i] as Vector3).x + (v[i + 1] as Vector3).x + (v[i + 2] as Vector3).x) / 3.0
		if cx > 4.7 and cx < 5.3:
			blocked = true
	_ok(not blocked, "and its gate lets you through")


func _test_site() -> void:
	var spec := _spec()
	_ok(HouseSite.earthworks_for(spec).is_empty(), "a house with no wall asks nothing of the ground")
	var doc: Dictionary = spec["plan"]
	HouseBarriers.add(doc, "fence", _line())
	_ok(HouseSite.earthworks_for(spec).is_empty(), "nor does a fence")
	HouseBarriers.add(doc, "retwall", PackedVector2Array([Vector2(8, -4), Vector2(8, 6)]), {"h_m": 1.0})
	var ew := HouseSite.earthworks_for(spec)
	_ok(not ew.is_empty() and (ew.get("pads", []) as Array).size() == 2, "a retaining wall asks its two levels")
	var lift := HouseInteriorBuilder.house_lift_m(spec)
	var fs := HouseOutdoor.floor_step(spec)
	_near(float(((ew["pads"] as Array)[1] as Dictionary)["y"]) - float(((ew["pads"] as Array)[0] as Dictionary)["y"]), 1.0, 0.001, "a metre apart")
	_near(float(((ew["pads"] as Array)[0] as Dictionary)["y"]), lift - fs, 0.001, "the low one at the house's ground")
	var res := HouseInteriorBuilder.meshes_for(spec)
	_ok(res.has("outdoor") and int(res.get("outdoor_tris", 0)) > 100, "the house's outdoor mesh holds them")
