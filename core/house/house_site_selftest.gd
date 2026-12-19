extends SceneTree

## Offline checks for what a house asks of its site and roof (F-057): hillside
## lots and pools (HouseSite, StructureEarthworks pads and pits, the "pool"
## outdoor kind), roof pieces that lean (shed, clerestory, height_in), decks at
## an upper storey, and solar panels laid on a roof (plan_on_surface).
## Run (after --import):
##   Godot --headless --path . --script core/house/house_site_selftest.gd

const EXPECTED_CHECKS := 84

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_hillside()
	_test_fit()
	_test_pool()
	_test_ground()
	_test_lean_roof()
	_test_stair_sides()
	_test_upper_deck()
	_test_roof_solar()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL ran %d checks, expected %d (a test function stopped early?)" % [total, EXPECTED_CHECKS])
	print("HOUSE SITE SELFTEST %s  (%d checks)" % ["PASS" if _fail == 0 else "FAIL (%d)" % _fail, _pass + _fail])
	quit(0 if _fail == 0 else 1)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.4f vs %.4f)" % [what, a, b])


## A 10 x 8 m house of two storeys (x -5..5, z -4..4).
func _spec() -> Dictionary:
	var doc := HouseDoc.from_footprint(PackedVector2Array([Vector2(-5, -4), Vector2(5, -4), Vector2(5, 4), Vector2(-5, 4)]), 1)
	HouseDoc.copy_up(doc, 0)
	return HouseSync.apply_plan({"roof_pitch_deg": 22.0}, doc)


func _rec(spec: Dictionary) -> Dictionary:
	return {"id": "h1", "model_id": BuildingFeatures.MODEL_ID, "x": 0.0, "z": 0.0, "yaw": 0.0, "building_spec": spec}


func _test_hillside() -> void:
	var spec := _spec()
	_ok(not HouseSite.has_hillside(spec) and HouseSite.earthworks_for(spec).is_empty(), "a house on level ground asks nothing of it")
	_ok(str(HouseSite.resolve({"uphill": "north"})["uphill"]) == "", "an unknown side is no slope")
	spec[HouseSite.KEY] = {"uphill": "-z", "sink_m": 0.4}
	_ok(HouseSite.has_hillside(spec), "a house with an uphill side is on a slope")
	var ew := HouseSite.hillside_works(spec)
	_ok(bool(ew["hole"]) and is_equal_approx(float(ew["floor_y"]), 0.0), "the opening holds the lower floor")
	var cut: Dictionary = (ew["cuts"] as Array)[0]
	var cz := 0.0
	for q: Array in cut["poly"]:
		cz += float(q[1]) / 4.0
	_ok(cz > 4.0, "the level cut lies on the downhill side")
	var up := HouseDoc.storey_y(spec["plan"], 1)
	var pad: Dictionary = (ew["pads"] as Array)[0]
	var pz := 0.0
	for q2: Array in pad["poly"]:
		pz += float(q2[1]) / 4.0
	_ok(pz < -4.0, "the pad lies on the uphill side")
	_near(float(pad["y"]), up - HouseSite.FLOOR_CLEAR_M, 0.001, "the pad is level with the upper floor")
	var got := StructureEarthworks.spec_for_record(_rec(spec))
	_ok(not got.is_empty() and StructureEarthworks.is_on(_rec(spec)), "a hillside house has earthworks")
	_near(float(got["sink_m"]), 0.4, 0.001, "its sink is the hillside's")
	_ok(HouseSite.earthworks_for(spec) == got, "the same design gives the same answer (cached)")
	var one := spec.duplicate(true)
	(one["plan"]["storeys"] as Array).resize(1)
	_ok((HouseSite.hillside_works(one)["pads"] as Array).is_empty(), "a one-storey house gets no uphill pad")


func _test_fit() -> void:
	var spec := _spec()
	# the ground falls 0.25 m per metre toward +z; 1 m over the floor at the middle
	var slope := func(p: Vector2) -> float: return 1.0 - 0.25 * p.y
	var res := HouseSite.fit(spec, slope)
	_ok(bool(res["ok"]) and str(res["uphill"]) == "-z", "the uphill side is the higher one")
	_near(float(res["rise_m"]), 0.25 * 11.0, 0.01, "the rise across the house and its margins")
	# downhill ground (z = 5.5) is 0.375 m under the floor: the house sinks to meet it
	_near(float(res["sink_m"]), 0.375 + HouseSite.FLOOR_CLEAR_M, 0.001, "the lower floor sinks to the downhill ground")
	var east := HouseSite.fit(spec, func(p: Vector2) -> float: return 0.3 * p.x)
	_ok(str(east["uphill"]) == "+x", "a slope that climbs to the right")
	var flat := HouseSite.fit(spec, func(_p: Vector2) -> float: return 0.1)
	_ok(bool(flat["ok"]) and str(flat["uphill"]) == "", "level ground is no hillside")
	_ok(not bool(HouseSite.fit(spec, func(_p: Vector2) -> float: return NAN)["ok"]), "unknown ground gives no answer")


func _test_pool() -> void:
	var spec := _spec()
	var doc: Dictionary = spec["plan"]
	var id := HouseOutdoor.add(doc, "pool", HouseOutdoor.rect(Vector2(8.0, -2.0), Vector2(12.0, 6.0)), {"top_m": -0.2, "storey": 1})
	var o := HouseOutdoor.find(doc, id)
	_ok(id != "" and HouseOutdoor.is_pool(o) and HouseOutdoor.pools(doc).size() == 1, "a pool is an outdoor object")
	_ok(not o.has("storey") and not o.has("h_m"), "a pool has no storey and no roof height")
	var fs := HouseOutdoor.floor_step(spec)
	_ok(HouseOutdoor.rails_of(doc, fs, o).is_empty() and HouseOutdoor.posts(doc, o).is_empty(), "no rails, no posts")
	_ok(HouseOutdoor.add_stair(doc, id, 0) == "", "no stairs on a pool")
	_near(absf(HouseGeo.area(HouseOutdoor.pool_ring(o, 0.5))), 5.0 * 9.0, 0.01, "the ring grows square (4 x 8 by half a metre)")
	_near(HouseOutdoor.pool_water_y(o), -0.2 - HouseOutdoor.POOL_WATER_DROP_M, 0.001, "the water stands under the rim")
	var m := HouseMesh.new()
	HouseOutdoorBuilder.emit(m, doc, fs)
	_ok(m.has_surface("trim") and m.winding_ok("trim"), "the basin and its paving are drawn, wound clockwise")
	var cm := HouseMesh.new()
	HouseOutdoorBuilder.collision(cm, doc, fs)
	_ok(cm.has_surface("col"), "it has a floor to wade on")
	var wm := HouseOutdoorBuilder.pool_water_mesh(doc)
	var ok := wm != null
	if ok:
		var v: PackedVector3Array = wm.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for i in range(0, v.size(), 3):
			ok = ok and (v[i + 1] - v[i]).cross(v[i + 2] - v[i]).y < 0.0
		_near(float(v.size()) / 3.0, 2.0, 0.0, "the water of a rectangle is two triangles")
	else:
		_ok(false, "the water mesh")
	_ok(ok, "the water faces up (clockwise from above)")
	_ok(HouseOutdoorBuilder.pool_water_mesh(_spec()["plan"]) == null, "no pool, no water")
	var bad := false
	for c: Dictionary in HouseOutdoor.check(doc, spec):
		bad = bad or (c.get("ids", []) as Array).has(id)
	_ok(not bad, "the design checks ask no guard rail of a pool")
	var pw := HouseSite.pool_works(spec)
	_ok((pw["pits"] as Array).size() == 1 and (pw["pads"] as Array).size() == 1, "a pool asks for a pit and a level pad")
	_near(float(pw["pits"][0]["floor_y"]), -0.2 - HouseOutdoor.POOL_DEPTH_M - 0.1, 0.001, "the pit goes under the basin")
	var ew := HouseSite.earthworks_for(spec)
	_ok(not ew.is_empty() and not bool(ew["hole"]) and is_zero_approx(float(ew["sink_m"])), "a pool alone leaves the house where it stands")


func _test_ground() -> void:
	var spec := _spec()
	spec[HouseSite.KEY] = {"uphill": "-z", "sink_m": 0.5, "pad_w": 3.0}
	HouseOutdoor.add(spec["plan"], "pool", HouseOutdoor.rect(Vector2(8.0, -2.0), Vector2(12.0, 6.0)), {"top_m": 0.1})
	var pl := StructureEarthworks.placement(_rec(spec), 100.0)
	var y0 := 99.5
	_ok((pl["pads"] as Array).size() == 2 and (pl["pits"] as Array).size() == 1, "the placement carries the pads and the pit")
	var up := HouseDoc.storey_y(spec["plan"], 1)
	var a := StructureEarthworks.ask_at(pl, Vector2(0.0, -5.5), 1.5)
	_near(a.x, y0 + up - 0.05, 0.001, "inside the uphill pad the ground is raised to it")
	_near(a.y, y0 + up - 0.05, 0.001, "and cut to it")
	var b := StructureEarthworks.ask_at(pl, Vector2(0.0, -9.0), 1.5)
	_ok(b.x < a.x and b.x > -INF and b.y > a.y, "past its edge the pad falls away as a bank")
	_ok(StructureEarthworks.ask_at(pl, Vector2(0.0, -40.0), 1.5).x == -INF, "far from it nothing is filled")
	var c := StructureEarthworks.ask_at(pl, Vector2(10.0, 2.0), 1.5)
	_ok(c.z < y0 + 0.1 - HouseOutdoor.POOL_DEPTH_M, "inside the pool the ground is sunk under the basin")
	var holes := StructureEarthworks.holes_of([pl])
	_ok(holes.size() == 2, "the house's opening and the pool's pit are both openings")
	var d := StructureEarthworks.ask_at(pl, Vector2(0.0, 6.0), 1.5)
	_near(d.y, y0 - 0.05, 0.001, "the downhill strip is cut level with the lower floor")


func _main_roof() -> Array:
	return RoofPieces.normalize([{"id": "rp1", "kind": "main", "a": [-5.0, 0.0], "b": [5.0, 0.0], "w": [4.0, 4.0],
		"pitch": [20.0, 20.0], "ends": ["gable", "gable"], "eave_m": 0.5}])


func _test_lean_roof() -> void:
	var eaves := {-1: 5.4}
	var slope := tan(deg_to_rad(20.0))
	# a shed over a bump on the +z wall carries the main slope on down
	var shed := HouseRoofEdit.add_lean(_main_roof(), Rect2(-1.5, 3.9, 3.0, 1.3), "shed", {"wall_top": 5.4})
	_ok(bool(shed["ok"]), "a shed piece goes on beside the roof")
	var sp: Dictionary = (shed["pieces"] as Array)[1]
	_ok(str(sp["kind"]) == "shed" and bool(sp["follow"]), "it follows the roof behind it")
	var m := RoofPieces.model(shed["pieces"], eaves, 0.0)
	_near(RoofPieces.height_at(m, Vector2(0.0, 5.0)), 5.4 - slope * 1.0, 0.02, "the slope runs on down over the bump")
	_ok(RoofPieces.dormer_geometry(m)["windows"].is_empty(), "a shed has no window band")
	# a clerestory on the +z slope stands over it, parallel
	var cl := HouseRoofEdit.add_lean(_main_roof(), Rect2(-2.0, 0.5, 4.0, 2.0), "clerestory", {"wall_top": 5.4, "lift_m": 0.9})
	_ok(bool(cl["ok"]), "a clerestory goes on the slope")
	var m2 := RoofPieces.model(cl["pieces"], eaves, 0.0)
	var host := 5.4 + slope * (4.0 - 1.5)
	_near(RoofPieces.height_at(m2, Vector2(0.0, 1.5)), host + 0.9, 0.03, "its roof stands its lift over the slope under it")
	_ok(not RoofPieces.dormer_geometry(m2)["windows"].is_empty(), "with a band of windows under its low edge")
	# a corner ON its edge: the raised height for triangles inside, the slope's for those outside
	var edge := Vector2(0.0, 2.5 + 0.25)
	_near(RoofPieces.height_in(m2, edge, edge + Vector2(0.0, 0.2)), 5.4 + slope * (4.0 - edge.y), 0.01, "outside the clerestory its edge stays on the main slope")
	_ok(RoofPieces.height_in(m2, edge, edge - Vector2(0.0, 0.2)) > 5.4 + slope * (4.0 - edge.y) + 0.5, "inside it the edge is raised")
	_ok(not bool(HouseRoofEdit.add_lean(_main_roof(), Rect2(20.0, 20.0, 3.0, 2.0), "clerestory", {"wall_top": 5.4})["ok"]),
		"a clerestory off the roof is refused")
	# dragged across the ridge from the +z slope: that slope is carried on over the ridge,
	# and the windows are under its high edge, looking the other way
	var rc := HouseRoofEdit.add_lean(_main_roof(), Rect2(-2.0, -1.5, 4.0, 2.0), "clerestory", {"wall_top": 5.4})
	_ok(bool(rc["ok"]), "a clerestory dragged across the ridge goes on")
	var rp: Dictionary = (rc["pieces"] as Array)[1]
	_ok(str(rp.get("band", "")) == "high" and is_zero_approx(float(rp["lift_m"])) and float(rp["a"][1]) > 0.0,
		"its low edge is on the slope nearer the ridge, its windows under the high edge")
	var m3 := RoofPieces.model(rc["pieces"], eaves, 0.0)
	_near(RoofPieces.height_at(m3, Vector2(0.0, 0.3)), 5.4 + slope * (4.0 - 0.3), 0.02, "below the ridge it is the slope itself")
	_near(RoofPieces.height_at(m3, Vector2(0.0, -1.2)), 5.4 + slope * (4.0 + 1.2), 0.03, "past the ridge the slope carries on up")
	var g3 := RoofPieces.dormer_geometry(m3)
	var wins: Array = g3["windows"]
	_ok(not wins.is_empty(), "with a band of windows")
	var faces_n := true
	for w3: Dictionary in wins:
		if (w3["p"] as Vector2).y > -1.3 or (w3["out"] as Vector2).y > -0.9:
			faces_n = false
	_ok(faces_n, "the band is on the far side of the ridge, under the high edge")
	var back := HouseRoofEdit.set_piece(rc["pieces"], str(rp["id"]), {"band": "", "lift_m": 0.9})
	_ok(str(((back as Array)[1] as Dictionary).get("band", "")) == "", "the Windows choice switches it back")
	# a taller roof's gable end over a lower roof beside it is closed
	var two := RoofPieces.normalize([
		{"id": "rp1", "kind": "main", "a": [-8.0, 0.0], "b": [8.0, 0.0], "w": [3.0, 3.0], "pitch": [20.0, 20.0], "ends": ["gable", "gable"], "eave_m": 0.3},
		{"id": "rp2", "kind": "wing", "a": [-3.0, 0.0], "b": [3.0, 0.0], "w": [5.0, 5.0], "pitch": [20.0, 20.0], "ends": ["gable", "gable"], "eave_m": 0.3}])
	var steps := 0
	var step_hi := 0.0
	for f4: Dictionary in RoofPieces.dormer_geometry(RoofPieces.model(two, eaves, 0.0))["faces"]:
		if str(f4["kind"]) == "step":
			steps += 1
			for v4: Vector3 in (f4["tri"] as Array):
				step_hi = maxf(step_hi, v4.y)
	_ok(steps > 0, "the taller roof's gable end over the lower roof gets a wall")
	_near(step_hi, 5.4 + slope * 5.0, 0.03, "up to its ridge")
	var one_steps := 0
	for f5: Dictionary in RoofPieces.dormer_geometry(RoofPieces.model(_main_roof(), eaves, 0.0))["faces"]:
		if str(f5["kind"]) == "step":
			one_steps += 1
	_ok(one_steps == 0, "a roof of one piece gets none")
	# under the taller roof's rake the lower roof carries on
	var m6 := RoofPieces.model(two, eaves, 0.0)
	var tri6 := [Vector2(3.1, 0.5), Vector2(3.25, 0.5), Vector2(3.1, 0.7)]
	var lay := RoofPieces.under_layers(m6, tri6, Vector2(3.15, 0.57))
	_ok(lay.size() == 1, "under the taller roof's overhang the lower roof is drawn too")
	if lay.size() == 1:
		_near(float((lay[0] as Array)[0]), 5.4 + slope * 2.5, 0.03, "at the lower roof's own height")
	else:
		_ok(false, "at the lower roof's own height")
	_ok(RoofPieces.under_layers(m6, tri6, Vector2(2.0, 0.57)).is_empty(), "and nothing twice inside its walls")
	var cut6 := RoofPieces.split([[Vector2(2.0, 0.2), Vector2(3.28, 0.2), Vector2(2.0, 1.0)]], m6)
	var straddle := false
	for t6: Array in cut6:
		var lo6 := minf((t6[0] as Vector2).x, minf((t6[1] as Vector2).x, (t6[2] as Vector2).x))
		var hi6 := maxf((t6[0] as Vector2).x, maxf((t6[1] as Vector2).x, (t6[2] as Vector2).x))
		if lo6 < 2.99 and hi6 > 3.01:
			straddle = true
	_ok(not straddle, "roof triangles are cut along its end wall")
	# a wall under that overhang stops at the lower roof (no fin up to the rake above)
	_near(RoofPieces.wall_top_in(m6, Vector2(3.15, 0.57), Vector2(3.15, 0.57)), RoofPieces.height_at(m6, Vector2(3.6, 0.57)) + 0.0, 0.2,
		"a wall under the taller roof's overhang stands only as high as the lower roof")
	_near(RoofPieces.wall_top_in(m6, Vector2(2.0, 0.57), Vector2(2.0, 0.57)), RoofPieces.height_at(m6, Vector2(2.0, 0.57)), 0.001,
		"and inside its own walls a wall goes up to the taller roof")


func _test_stair_sides() -> void:
	var spec := _spec()
	var doc: Dictionary = spec["plan"]
	# a deck 6 m along the house and 1 m deep: its ends are short sides
	var id := HouseOutdoor.add(doc, "deck", HouseOutdoor.rect(Vector2(-3.0, 4.0), Vector2(3.0, 5.0)), {})
	var o := HouseOutdoor.find(doc, id)
	var long_e := -1
	var short_e := -1
	for i in HouseOutdoor.edge_count(o):
		if HouseOutdoor.touches_house(doc, o, i):
			continue
		var f := HouseOutdoor.edge_frame(o, i)
		if float(f["len"]) > 3.0:
			long_e = i
		elif (f["out"] as Vector2).x > 0.5:
			short_e = i
	_ok(long_e >= 0 and short_e >= 0, "the deck has a long open side and a short end")
	var sid := HouseOutdoor.add_stair(doc, id, long_e, 5.5, 1.2)
	_ok(sid != "", "a stair goes on the long side")
	var sf := HouseOutdoor.edge_frame(o, short_e)
	var end_mid: Vector2 = ((sf["p0"] as Vector2) + (sf["p1"] as Vector2)) * 0.5
	_ok(HouseOutdoor.move_stair_near(doc, id, sid, end_mid + (sf["out"] as Vector2) * 0.2), "dragged past the corner it moves")
	var st := HouseOutdoor.find_stair(o, sid)
	_ok(int(st["edge"]) == short_e, "onto the short end")
	_ok(float(st["w"]) <= 0.9 + 1e-6 and float(st["w"]) >= HouseOutdoor.STAIR_W_MIN - 1e-6, "narrowed to fit it (%.2f m)" % float(st["w"]))
	var lf := HouseOutdoor.edge_frame(o, long_e)
	HouseOutdoor.move_stair_near(doc, id, sid, (lf["p0"] as Vector2).lerp(lf["p1"], 0.5) + (lf["out"] as Vector2) * 0.5)
	st = HouseOutdoor.find_stair(o, sid)
	_ok(int(st["edge"]) == long_e and is_equal_approx(float(st["w"]), 1.2), "back on the long side it has its width again")
	var short_sid := HouseOutdoor.add_stair(doc, id, short_e)
	_ok(short_sid != "", "the Stair tool puts one on a short end too")
	_ok(HouseOutdoor.next_stair_side(doc, id, sid) and int(HouseOutdoor.find_stair(o, sid)["edge"]) != long_e, "Move to the next side steps round the deck")


func _test_upper_deck() -> void:
	var spec := _spec()
	var doc: Dictionary = spec["plan"]
	var id := HouseOutdoor.add(doc, "deck", HouseOutdoor.rect(Vector2(-2.0, 4.0), Vector2(2.0, 6.5)), {"storey": 1})
	var o := HouseOutdoor.find(doc, id)
	_ok(HouseOutdoor.level_of(doc, o) == 1, "a deck can stand at the upper storey")
	_near(float(o["top_m"]), HouseDoc.storey_y(doc, 1), 0.001, "level with that storey's floor")
	_ok(not HouseOutdoor.rails_of(doc, HouseOutdoor.floor_step(spec), o).is_empty(), "it gets guard rails")
	_ok(HouseOutdoor.set_level(doc, id, 0) and not HouseOutdoor.find(doc, id).has("storey"), "and can be put back on the ground storey")


func _test_roof_solar() -> void:
	# a roof that climbs toward -z at 20 degrees, with a 1 m step up at z < 0
	var slope := tan(deg_to_rad(20.0))
	var surf := func(p: Vector2) -> Dictionary:
		if absf(p.x) > 8.0 or absf(p.y) > 6.0:
			return {"ok": false}
		return {"ok": true, "y": 10.0 - slope * p.y + (1.0 if p.y < 0.0 else 0.0), "normal": Vector3(0.0, 1.0, slope).normalized()}
	var poly := PackedVector2Array([Vector2(-4, -4), Vector2(4, -4), Vector2(4, 5), Vector2(-4, 5)])
	var res := SolarArrayBuilder.plan_on_surface(poly, surf, {}, 0)
	_ok(not res.is_empty() and (res["xforms"] as Array).size() > 10, "panels are laid on the roof")
	_near(float(res["tilt_deg"]), 20.0, 0.2, "at the roof's tilt")
	_near(fposmod(float(res["azimuth_deg"]), 360.0), 180.0, 1.0, "facing the way the roof does")
	var spec := SolarArrayBuilder.resolve_panel_spec({})
	var half := float(spec["panel_w_m"] if bool(res["landscape"]) else spec["panel_h_m"]) * 0.5 * cos(deg_to_rad(20.0))
	var across := false
	for xf: Transform3D in res["xforms"]:
		across = across or absf(xf.origin.z) < half * 0.8
	_ok(not across, "no panel lies across the step in the roof")
	var n := (res["xforms"] as Array).size()
	var more := SolarArrayBuilder.plan_on_surface(poly, surf, {}, n + 4)
	_ok((more["xforms"] as Array).size() == n + 4, "an outline a little small for the count asked for is let out")
	var fewer := SolarArrayBuilder.plan_on_surface(poly, surf, {}, 5)
	_ok((fewer["xforms"] as Array).size() == 5, "fewer panels than fit are trimmed to the count")
