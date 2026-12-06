extends SceneTree

## Offline checks for house stairs (F-043): riser and flight counts against
## the pallet rack's stair maths, each shape's flights, landings, top and walk
## path pinned by hand, the stairwell in the floor above, the spiral.
## Run:
##   Godot --headless --path . --script core/house/house_stair_selftest.gd

const EXPECTED_CHECKS := 71

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_counts()
	_test_straight()
	_test_shapes()
	_test_wrap()
	_test_spiral()
	_test_walk_paths()
	_test_edge_cases()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_stair_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.4f vs %.4f)" % [what, a, b])


func _at(v: Vector2, x: float, z: float, what: String) -> void:
	_ok(v.distance_to(Vector2(x, z)) < 1e-3, "%s (%.3f, %.3f vs %.3f, %.3f)" % [what, v.x, v.y, x, z])


func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		a += poly[i].cross(poly[(i + 1) % poly.size()])
	return a * 0.5


func _stair(shape: String, extra: Dictionary = {}) -> Dictionary:
	var s := {"shape": shape, "at": [0.0, 0.0], "yaw_deg": 0.0, "width_m": 0.9, "tread_m": 0.27}
	s.merge(extra, true)
	return s


func _test_counts() -> void:
	_ok(HouseStair.riser_count(2.7) == 15, "2.7 m takes 15 risers")
	_ok(HouseStair.riser_count(3.0) == 16, "3.0 m takes 16")
	_ok(HouseStair.riser_count(0.2) == 2, "never fewer than 2")
	# The flights are the pallet rack's, read from the bottom.
	var same := true
	for n in range(2, 22):
		for shape in ["straight", "landing", "l", "u", "wrap"]:
			for frac in [0.3, 0.5, 0.7]:
				var mine := HouseStair.flight_counts(n, shape, frac)
				var rack: Array = PalletRackBuilder.stair_flight_counts(n, shape, frac)
				rack.reverse()
				if mine != rack:
					same = false
					print("  counts differ ", n, " ", shape, " ", frac, " ", mine, " ", rack)
	_ok(same, "flight counts equal PalletRackBuilder.stair_flight_counts reversed")
	_ok(HouseStair.flight_counts(15, "landing", 0.5) == [8, 7], "a landing stair at half: 8 then 7 risers")
	_ok(HouseStair.flight_counts(15, "wrap", 0.5) == [4, 4, 7], "a wrap: 4, 4, 7")


func _test_straight() -> void:
	var sol := HouseStair.solve(_stair("straight"), 2.7, 0.25)
	_near(float(sol["riser"]), 0.18, 1e-9, "risers are 18 cm")
	_ok((sol["flights"] as Array).size() == 1 and (sol["landings"] as Array).is_empty(), "one flight, no landing")
	_at(sol["top"], 3.78, 0.0, "the top edge is 14 treads on")
	_at(sol["top_dir"], 1.0, 0.0, "going east")
	_near(_area(sol["footprint"][0]), 3.78 * 0.9, 1e-6, "it covers 3.78 x 0.9")
	_at(sol["bottom"], -0.27, 0.0, "the walk starts a tread before the first riser")
	_at(sol["exit"], 4.23, 0.0, "and ends 45 cm past the top edge")
	# The stairwell: steps under 45 cm need no opening (two of them).
	_ok((sol["well"] as Array).size() == 1, "one stairwell")
	_near(_area(sol["well"][0]), (3.24 + 0.1) * 1.0, 1e-3, "from the third step on, 5 cm clear all round")
	var low := HouseStair.solve(_stair("straight"), 2.7, 0.25)
	_ok(not (low["well"][0] as PackedVector2Array).is_empty(), "the opening is a polygon")
	var yawed := HouseStair.solve(_stair("straight", {"yaw_deg": 90.0, "at": [2.0, 1.0]}), 2.7, 0.25)
	_at(yawed["top"], 2.0, 1.0 + 3.78, "yaw 90 climbs toward +z")
	# A taller storey: 3.0 m = 16 risers of 18.75 cm.
	var tall := HouseStair.solve(_stair("straight"), 3.0, 0.25)
	_ok(int(tall["n"]) == 16 and absf(float(tall["riser"]) - 0.1875) < 1e-9, "3 m = 16 risers of 18.75 cm")


func _test_shapes() -> void:
	var land := HouseStair.solve(_stair("landing"), 2.7, 0.25)
	_ok((land["flights"] as Array).size() == 2 and (land["landings"] as Array).size() == 1, "landing: two flights, one landing")
	_near(float(land["flights"][0]["y1"]), 8.0 * 0.18, 1e-9, "the landing is 8 risers up")
	_at(land["flights"][1]["foot"], 1.89 + 0.9144, 0.0, "the upper flight starts after the 0.9144 landing")
	_at(land["top"], 1.89 + 0.9144 + 1.62, 0.0, "and ends 6 treads on")
	var lt := HouseStair.solve(_stair("l"), 2.7, 0.25)
	_at(lt["flights"][1]["foot"], 2.34, -0.45, "L left: the upper flight leaves the landing's left edge")
	_at(lt["top"], 2.34, -2.07, "and climbs north")
	_at(lt["top_dir"], 0.0, -1.0, "heading (0, -1)")
	_near(_area(lt["landings"][0]["poly"]), 0.81, 1e-6, "on a 0.9 m square")
	var rt := HouseStair.solve(_stair("l", {"turn": "right"}), 2.7, 0.25)
	_at(rt["top"], 2.34, 2.07, "L right climbs south")
	var u := HouseStair.solve(_stair("u"), 2.7, 0.25)
	_at(u["flights"][1]["foot"], 1.89, -1.0, "U left: the upper flight starts a flight width and a gap beside")
	_at(u["top_dir"], -1.0, 0.0, "and comes back west")
	_at(u["top"], 0.27, -1.0, "its top is 1.62 m back")
	_near(_area(u["landings"][0]["poly"]), 0.9 * 1.9, 1e-6, "the landing spans both flights (0.9 x 1.9)")
	var ur := HouseStair.solve(_stair("u", {"turn": "right"}), 2.7, 0.25)
	_at(ur["top"], 0.27, 1.0, "U right comes back on the other side")
	# turn_pct moves the landing: at 20 % it is 3 risers up.
	var low := HouseStair.solve(_stair("landing", {"turn_pct": 20.0}), 2.7, 0.25)
	_near(float(low["flights"][0]["y1"]), 3.0 * 0.18, 1e-9, "turn_pct 20 puts the landing 3 risers up")
	# The U's wells: the whole upper flight and the landing are under the floor.
	_ok(not (u["well"] as Array).is_empty(), "a U has a stairwell")
	var well_area := 0.0
	for p: PackedVector2Array in u["well"]:
		well_area += _area(p)
	_ok(well_area > 2.0 and well_area < 6.0, "of a plausible size (%.2f m²)" % well_area)


func _test_wrap() -> void:
	var w := HouseStair.solve(_stair("wrap"), 2.7, 0.25)
	_ok((w["flights"] as Array).size() == 3 and (w["landings"] as Array).size() == 2, "wrap: three flights, two landings")
	_at(w["flights"][1]["foot"], 1.26, -0.45, "the middle flight")
	_at(w["flights"][2]["foot"], 0.81, -1.71, "the top flight starts back over the first")
	_at(w["top"], -0.81, -1.71, "and ends west of where it began")
	_ok(int(w["flights"][0]["m"]) == 4 and int(w["flights"][1]["m"]) == 4 and int(w["flights"][2]["m"]) == 7, "4, 4 and 7 risers")
	_near(float(w["flights"][2]["y1"]), 2.7, 1e-9, "it ends at the floor above")


func _test_spiral() -> void:
	var sp := HouseStair.solve(_stair("spiral", {"at": [4.0, 3.0]}), 2.7, 0.25)
	_ok(str(sp["shape"]) == "spiral" and (sp["flights"] as Array).is_empty(), "a spiral has no flights")
	_near(_area(sp["footprint"][0]), 12.0 * 0.81 * sin(deg_to_rad(15.0)), 1e-6, "its footprint is the 24-gon of radius 0.9")
	_ok((sp["spiral"]["treads"] as Array).size() == 14, "14 treads, the 15th step is the floor")
	var top: Vector2 = sp["top"]
	_at(top, 4.0 + 0.9 * cos(deg_to_rad(24.0)), 3.0 + 0.9 * sin(deg_to_rad(24.0)), "the top is 336 degrees round (left turn)")
	_at(sp["top_dir"], cos(deg_to_rad(24.0)), sin(deg_to_rad(24.0)), "and steps off outward")
	var path: Array = sp["walk"]
	_ok(path.size() == 16, "16 path points")
	_near((path[15] as Vector3).y, 2.7, 1e-5, "the path climbs the full height")
	var r := Vector2((path[5] as Vector3).x - 4.0, (path[5] as Vector3).z - 3.0).length()
	_near(r, 0.06 + 0.84 * 0.6, 1e-6, "on a walking line 60 % out")
	var a1 := Vector2((path[1] as Vector3).x - 4.0, (path[1] as Vector3).z - 3.0).angle()
	var a2 := Vector2((path[2] as Vector3).x - 4.0, (path[2] as Vector3).z - 3.0).angle()
	_near(rad_to_deg(wrapf(a2 - a1, -PI, PI)), -24.0, 1e-3, "turning left, 24 degrees a step (angle falls)")
	var sr := HouseStair.solve(_stair("spiral", {"turn": "right", "tread_deg": 20.0}), 2.7, 0.25)
	var b1 := Vector2((sr["walk"][1] as Vector3).x, (sr["walk"][1] as Vector3).z).angle()
	var b2 := Vector2((sr["walk"][2] as Vector3).x, (sr["walk"][2] as Vector3).z).angle()
	_near(rad_to_deg(wrapf(b2 - b1, -PI, PI)), 20.0, 1e-3, "turning right at 20 degrees a step")
	_ok((sp["well"] as Array).size() == 1, "the stairwell is a circle")
	_near(_area(sp["well"][0]), 12.0 * 0.95 * 0.95 * sin(deg_to_rad(15.0)), 1e-6, "of radius 0.95")


func _test_walk_paths() -> void:
	for shape in HouseStair.SHAPES:
		var sol := HouseStair.solve(_stair(shape), 2.7, 0.25)
		var path: Array = sol["walk"]
		var steady := true
		var up := true
		var biggest := 0.0
		for i in range(1, path.size()):
			var a: Vector3 = path[i - 1]
			var b: Vector3 = path[i]
			biggest = maxf(biggest, Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z)))
			if b.y < a.y - 1e-9:
				up = false
		steady = biggest < 1.0
		_ok(up and steady, "%s: the walk climbs and never jumps more than a metre (%.2f)" % [shape, biggest])
		_near((path[path.size() - 1] as Vector3).y, 2.7, 1e-5, "%s: the walk ends at the upper floor" % shape)


func _test_edge_cases() -> void:
	var short := HouseStair.solve(_stair("u"), 0.3, 0.1)
	_ok(int(short["n"]) == 2 and (short["flights"] as Array).size() == 2, "a very low U still has two flights of one riser")
	_ok(not (short["walk"] as Array).is_empty(), "and a path")
	var bad := HouseStair.resolve({"shape": "zigzag", "turn": "up", "width_m": 9.0, "turn_pct": 5.0})
	_ok(str(bad["shape"]) == "straight" and str(bad["turn"]) == "left", "unknown shape and turn fall back")
	_near(float(bad["width_m"]), 2.0, 1e-9, "width is clamped to 2 m")
	_near(float(bad["turn_pct"]), 20.0, 1e-9, "and the landing to 20 to 80 %")
	var back: Variant = JSON.parse_string(JSON.stringify(HouseStair.resolve(_stair("wrap"))))
	_ok(HouseStair.solve(back, 2.7, 0.25)["top"].distance_to(Vector2(-0.81, -1.71)) < 1e-3, "a record survives JSON")
