extends SceneTree

## Sun and shade study (offline): the options' limits, the grid, which days a
## period holds in both hemispheres, the light split, clear-sky totals by
## hand-checkable facts, sky directions even over the half sky, the far
## skyline, the light camera's frame, and the result: lookups, colours, places
## on roofs / ground / clear of steps and roads, a ray down to the map, files.
##   Godot --headless --path . --script core/solaraccess/solar_access_selftest.gd

const EXPECTED_CHECKS := 98
var _n := 0
var _bad := 0


func _ok(c: bool, what: String) -> void:
	_n += 1
	if not c:
		_bad += 1
		print("FAIL ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s: %f vs %f" % [what, a, b])


func _initialize() -> void:
	_options()
	_days()
	_light()
	_build()
	_geometry()
	_result()
	_kept()
	_shader_text()
	_ok(_n + 1 == EXPECTED_CHECKS, "check count %d, expected %d" % [_n + 1, EXPECTED_CHECKS])
	print("solar_access_selftest: %s (%d checks)" % ["PASS" if _bad == 0 else "FAIL %d" % _bad, _n])
	quit(0 if _bad == 0 else 1)


func _options() -> void:
	var r := SolarAccessPlan.resolve({})
	_ok(r == SolarAccessPlan.DEFAULTS, "defaults resolve to themselves")
	r = SolarAccessPlan.resolve({"size_m": 1e9, "cell_m": NAN, "period": "never", "month": 40, "hour_from": 20, "hour_to": 3,
		"junk": 1, "trees": false, "accuracy": 9})
	_ok(r["size_m"] == SolarAccessPlan.SIZE_MAX and r["cell_m"] == SolarAccessPlan.DEFAULTS["cell_m"], "size capped, NaN refused")
	_ok(r["period"] == "year" and r["month"] == 12 and r["accuracy"] == 2 and not r["trees"], "bad words fall back")
	_ok(r["hour_to"] == 21.0 and not r.has("junk"), "hours in order, unknown keys dropped")
	var g := SolarAccessPlan.grid_for(120.0, 0.5)
	_ok(g["n"] == 240 and is_equal_approx(g["cell"], 0.5), "120 m at half a metre")
	g = SolarAccessPlan.grid_for(2000.0, 0.25)
	_ok(g["n"] == SolarAccessPlan.GRID_MAX, "grid capped")
	_near(g["cell"] * g["n"], 2000.0, 0.001, "the spacing grows with the cap")
	_ok(SolarAccessPlan.estimate_samples({"accuracy": 2}) > SolarAccessPlan.estimate_samples({"accuracy": 0}), "fine costs more")
	_ok(SolarAccessPlan.receiver_normal(SolarAccessPlan.resolve({}), 48.0) == Vector3.ZERO, "surface = its own normal")
	var p := SolarAccessPlan.receiver_normal(SolarAccessPlan.resolve({"receiver": "panel", "panel_tilt": 30.0}), 48.0)
	_ok(p.z > 0.49 and absf(p.y - cos(deg_to_rad(30.0))) < 1e-4, "a panel looks south in the north")
	p = SolarAccessPlan.receiver_normal(SolarAccessPlan.resolve({"receiver": "panel", "panel_tilt": 30.0}), -33.0)
	_ok(p.z < -0.49, "and north in the south")


func _days() -> void:
	_ok(SolarAccessPlan.days_of({"period": "year"}, 2024, 48.0, 1, 1).size() == 366, "a leap year")
	_ok(SolarAccessPlan.days_of({"period": "year"}, 2025, 48.0, 1, 1).size() == 365, "a plain one")
	_ok(SolarAccessPlan.season_months("summer", 48.0) == [6, 7, 8], "northern summer")
	_ok(SolarAccessPlan.season_months("summer", -33.0) == [12, 1, 2], "southern summer")
	var d := SolarAccessPlan.days_of({"period": "day"}, 2025, 48.0, 3, 1)
	_ok(d.size() == 1 and d[0][2] == 60, "1 March is day 60")
	_ok(SolarAccessPlan.days_of({"period": "month", "month": 2}, 2024, 0.0, 1, 1).size() == 29, "February 2024")


func _light() -> void:
	var s := SolarAccessPlan.split_light(45.0, NAN, NAN, NAN)
	_ok(not s["real"] and s["dni"] > 700.0 and s["dni"] < 1150.0, "a clear sky at 45 degrees")
	var m := SolarAccessPlan.split_light(45.0, 600.0, 200.0, NAN)
	_near(m["dni"] * sin(deg_to_rad(45.0)) + m["dhi"], 600.0, 0.01, "the two parts add up to what was measured")
	_ok(m["real"], "measured light says so")
	m = SolarAccessPlan.split_light(1.0, 300.0, 10.0, NAN)
	_ok(m["dni"] <= SolarIrradiance.dni_clear_sky_wm2(1.0) * 1.15 + 1e-6, "the beam near the horizon is capped")
	_near(m["dni"] * sin(deg_to_rad(1.0)) + m["dhi"], 300.0, 0.01, "what was cut goes to the sky")
	var cl := SolarAccessPlan.split_light(45.0, NAN, NAN, 1.0)
	_ok(cl["dni"] < 0.15 * s["dni"], "an overcast with no measurement has little beam")
	_ok(SolarAccessPlan.split_light(-3.0, 50.0, 50.0, 0.0)["dni"] == 0.0, "no beam below the horizon")
	_near(SolarAccessPlan.erbs(0.05 * 1361.0, 1.0), 1.0 - 0.09 * 0.05, 1e-6, "Erbs, dull sky")
	_near(SolarAccessPlan.erbs(0.9 * 1361.0, 1.0), 0.165, 1e-6, "Erbs, bright sky")


func _run(o: Dictionary, lat: float, fn := Callable(), horizon := PackedFloat32Array()) -> Dictionary:
	var b := SolarAccessPlan.Builder.new(o, 2025, lat, -122.0, 6, 21, fn)
	while not b.step(1000000):
		pass
	return b.finish(horizon)


func _build() -> void:
	var y := _run({"accuracy": 0, "clouds": false}, 48.0)
	var sun := 0
	var sky := 0
	var level := 0.0
	var skyw := 0.0
	var south := 0.0
	var all_up := true
	var last := -1
	var ordered := true
	for s in y["samples"]:
		var d: Vector3 = s["dir"]
		all_up = all_up and d.y > 0.0 and absf(d.length() - 1.0) < 1e-4
		ordered = ordered and int(s["group"]) >= last
		last = int(s["group"])
		if s["kind"] == 0:
			sun += 1
			level += s["beam"] * d.y
			south += d.z * s["beam"]
		else:
			sky += 1
			skyw += s["weight"] * d.y
	_ok(sun > 100 and sun < 200 and sky == 48, "a quick year: %d suns, %d skies" % [sun, sky])
	_ok(all_up and ordered, "every light is up, and groups come in order")
	_ok(south > 0.0, "at 48 N the sun stands in the south")
	_near((level + skyw) / 365.0, y["ghi_day"], y["ghi_day"] * 0.04, "the samples carry the period's light")
	_ok(y["ghi_day"] > 3.5 and y["ghi_day"] < 5.5, "clear-sky year at 48 N: %.2f kWh/m2/day" % y["ghi_day"])
	_ok(y["real_share"] == 0.0 and y["groups"].size() == 12 and y["groups"][0][0] == 1, "twelve groups, the first in January")
	var day := _run({"period": "day", "clouds": false, "sky": false}, 48.0)
	_ok(day["days"] == 1 and day["samples"].size() > 50, "one day in quarter hours: %d" % day["samples"].size())
	_near(day["sunny_h_day"], 15.4, 0.7, "midsummer at 48 N is ~16 h long")
	var am := _run({"period": "day", "clouds": false, "sky": false, "hour_from": 6.0, "hour_to": 10.0}, 48.0)
	var east := true
	for s in am["samples"]:
		east = east and (s["dir"] as Vector3).x > 0.0
	_ok(east and am["samples"].size() > 0, "a morning window holds only eastern suns")
	var dull := func(_m: int, _d: int, _h: float) -> Dictionary: return {"ghi": 100.0, "dhi": 100.0, "cloud": 1.0}
	var grey := _run({"period": "month"}, 48.0, dull)
	var beams := 0
	for s in grey["samples"]:
		beams += 1 if s["kind"] == 0 else 0
	_ok(beams == 0 and grey["real_share"] == 1.0, "a month under cloud has no sun positions at all")
	var walls := PackedFloat32Array()
	walls.resize(SolarAccessPlan.HORIZON_N)
	walls.fill(89.0)
	_ok(_run({"period": "day", "clouds": false}, 48.0, Callable(), walls)["samples"].is_empty(), "cliffs all round: no light")


func _geometry() -> void:
	var c := Vector3.ZERO
	var up := 0.0
	for i in 160:
		var d := SolarAccessPlan.sky_dir(i)
		c += d
		up += 1.0 if d.y > 0.5 else 0.0
	_ok(absf(c.x) / 160.0 < 0.03 and absf(c.z) / 160.0 < 0.03, "sky directions lean to no side")
	_near(up / 160.0, 0.5, 0.02, "half of them stand over 30 degrees")
	_near(c.y / 160.0, 0.5, 0.02, "a level face gets 2 x their mean height = all of it")
	var h := SolarAccessPlan.horizon_profile(Vector3.ZERO, 1000.0, 20000.0,
		func(_x: float, z: float) -> float: return 1000.0 if z < -9000.0 else 0.0)
	_near(h[0], rad_to_deg(atan(1000.0 / 9200.0)), 0.4, "a ridge to the north")
	_ok(h[h.size() / 2] < 0.1, "nothing to the south")
	_ok(SolarAccessPlan.below_horizon(Vector3(0, 0.05, -1).normalized(), h), "a low northern light is behind it")
	_ok(not SolarAccessPlan.below_horizon(Vector3(0, 0.05, 1).normalized(), h), "a low southern one is not")
	_ok(not SolarAccessPlan.below_horizon(Vector3(0, 0.01, 1), PackedFloat32Array()), "no skyline, nothing hidden")
	for d in [Vector3(0, 1, 0), Vector3(0.3, 0.2, 0.9), Vector3(0, 0.1, -1), Vector3(-1, 0.05, 0.01)]:
		var b := SolarAccessPlan.light_basis(d)
		_ok(b.is_conformal() and b.determinant() > 0.99 and b.z.dot((d as Vector3).normalized()) > 0.9999, "camera for %s" % d)
		var f := SolarAccessPlan.light_frame(b, Vector3(5, 0, 7), 50.0, -10.0, 20.0)
		var inside := true
		for x in [-45.0, 55.0]:
			for z in [-43.0, 57.0]:
				for y in [-10.0, 20.0]:
					var q := Vector3(x, y, z) - (f["centre"] as Vector3)
					inside = inside and absf(q.dot(b.x)) <= f["size"] * 0.5 and absf(q.dot(b.y)) <= f["size"] * 0.5
		_ok(inside, "the whole area is in the picture from %s" % d)


## A made-up yard: 100 x 100 at 0.5 m. A roof 10 x 10 m, 3 m up, in full sun;
## a strip of shade on its north side; a road along the east; ground else.
func _yard() -> SolarAccessResult:
	var r := SolarAccessResult.new()
	r.n = 100
	r.cell = 0.5
	r.centre = Vector3(10.0, 50.0, -20.0)
	r.plan = {"ghi_day": 4.0, "sunny_h_day": 6.0, "days": 365}
	r.opts = SolarAccessPlan.resolve({})
	r.data.resize(40000)
	for row in 100:
		for c in 100:
			var i := (row * 100 + c) * 4
			var roof := row >= 40 and row < 60 and c >= 40 and c < 60
			var shade := row >= 34 and row < 40 and c >= 40 and c < 60
			r.data[i] = 4.0 if roof else (0.8 if shade else 3.0 + float(c) * 0.005)
			r.data[i + 1] = r.data[i] / 4.0
			r.data[i + 2] = r.data[i] * 1.5
			r.data[i + 3] = 3.0 if roof else 0.0
	r.data[0] = -1.0
	r.ground_n = 50
	r.ground.resize(2500)
	r.ground.fill(50.0)
	r.blocked.resize(2500)
	for row in 50:
		for c in range(40, 50):
			r.blocked[row * 50 + c] = 1
	r.analyse()
	return r


func _result() -> void:
	var r := _yard()
	var on := r.sample_at(10.0, -20.0)
	_ok(on["energy"] == 4.0 and is_equal_approx(on["y"], 53.0) and is_equal_approx(on["over_m"], 3.0), "the roof is sunny, 3 m up")
	_near(r.sample_at(10.0, -26.5)["energy"], 0.8, 1e-5, "the ground north of it is not")
	_ok(r.sample_at(10.0 - 24.9, -20.0 - 24.9).is_empty() and r.sample_at(500.0, 0.0).is_empty(), "nothing measured = nothing said")
	var hill := SolarAccessResult.new()
	hill.n = 1000
	hill.cell = 1.0
	hill.ground_n = 50
	for k in 2500:
		hill.ground.append(float(k % 50) * 10.0)
	_near(hill.ground_at(5.0, 0.0) - hill.ground_at(0.0, 0.0), 2.5, 0.01, "the ground is a slope between its points, not steps")
	_ok(r.stats["energy_top"] == 4.0 and r.stats["valid"] == 9999, "the hot end is open ground's light")
	_near(r.stats["sunny_share"], 0.45, 0.2, "share in good sun")
	_near(r.stats["shaded_share"], 0.012, 0.002, "share in shade")
	_ok(SolarAccessResult.ramp_color("heat", 0.2).b > SolarAccessResult.ramp_color("heat", 0.2).r, "shade is blue")
	var hot := SolarAccessResult.ramp_color("heat", 1.0)
	_ok(hot.r > 0.8 and hot.b < 0.2, "full sun is red")
	var mono := true
	var lum := -1.0
	for i in 20:
		var l := SolarAccessResult.ramp_color("cividis", i / 19.0).get_luminance()
		mono = mono and l > lum
		lum = l
	_ok(mono, "the colour-blind ramp only gets lighter")
	var tops := r.best_places(4.0, 2.0, "top", 3)
	_ok(tops.size() >= 1 and tops[0]["on_top"] and is_equal_approx(tops[0]["energy"], 4.0), "the best place up top is the roof")
	var inside := true
	for t in tops:
		inside = inside and absf(t["x"] - 10.0) <= 3.01 and absf(t["z"] + 20.0) <= 4.01
	_ok(inside, "and the whole patch is on it")
	var low := r.best_places(4.0, 2.0, "ground", 5)
	_ok(low.size() == 5 and not low[0]["on_top"], "five on the ground")
	var off_road := true
	for p in low:
		off_road = off_road and p["x"] < 10.0 + 15.0 and not r.blocked_at(p["x"], p["z"])
	_ok(off_road, "none on the road, where the sun was best")
	_ok(low[0]["energy"] >= low[4]["energy"], "best first")
	_ok(Vector2(low[0]["x"], low[0]["z"]).distance_to(Vector2(low[1]["x"], low[1]["z"])) >= 6.0, "well apart")
	_ok(r.best_places(12.0, 12.0, "top", 3).is_empty(), "nothing bigger than the roof fits on it")
	_ok(r.best_places(90.0, 90.0).is_empty(), "nor bigger than the map")
	var hit := r.ray_hit(Vector3(10.0, 90.0, -20.0), Vector3.DOWN)
	_ok(hit.is_finite() and absf(hit.y - 53.0) < 1.0, "a look straight down lands on the roof")
	_ok(not r.ray_hit(Vector3(10.0, 90.0, -20.0), Vector3.UP).is_finite(), "a look at the sky on nothing")
	_near(r.face_at(50 * 100 + 50)["slope"], 0.0, 1e-4, "a flat roof")
	for row in 100:
		for col in [4, 5, 6]:
			r.data[(row * 100 + col) * 4 + 3] = -float(row) * r.cell
	var face := r.face_at(50 * 100 + 5)
	_near(face["slope"], 45.0, 0.1, "a slope falling a metre a metre")
	_near(face["bearing"], 180.0, 0.1, "one that falls to the south faces south")
	var im := r.image("energy", "heat")
	_ok(im.get_pixel(50, 50).r > 0.8 and im.get_pixel(50, 36).b > 0.4 and im.get_pixel(0, 0).a == 0.0, "the picture: red roof, blue shade, empty corner")
	var dir := OS.get_temp_dir().path_join("solar_access_selftest_%d" % OS.get_process_id())
	_ok(r.write(dir, "heat") == dir and FileAccess.file_exists(dir.path_join("points.csv")), "files written")
	var lines := FileAccess.get_file_as_string(dir.path_join("points.csv")).split("\n", false)
	_ok(lines.size() == 10000, "a row a point and a header")
	var js: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("study.json")))
	_ok(js.has("points_a_side") and not js.has("lat") and not str(js).contains("latitude"), "no place on Earth in the file")
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)


## The study as it is kept with the world.
func _kept() -> void:
	var r := _yard()
	r.plan["groups"] = [[6, 21, 172]]
	r.plan["real_share"] = 1.0
	var bands: Array = r.stats["bands"]
	var sum := 0.0
	for b in bands:
		sum += float(b)
	_ok(bands.size() == 11 and absf(sum - 1.0) < 1e-5, "the spread of light adds up to the whole area")
	_near(bands[2], 0.012, 0.0005, "the shaded strip is in the third tenth")
	_near(bands[9], 0.04, 0.0005, "the roof gets what open ground gets: the last tenth, not 'more'")
	var places := r.best_places(4.0, 2.0, "any", 3)
	var rep := SolarAccessReport.make(r, places, {"w": 4.0, "d": 2.0, "where": "any"}, "heat")
	var dir := OS.get_temp_dir().path_join("solar_access_kept_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(dir)
	var js := dir.path_join("a.json")
	var bin := dir.path_join("a.bin")
	_ok(SolarAccessReport.read(js).is_empty() and SolarAccessReport.read_map(bin, "x") == null, "nothing kept = nothing read")
	_ok(SolarAccessReport.write(js, rep) and SolarAccessReport.write_map(bin, r, rep["id"]), "both files written")
	var back := SolarAccessReport.read(js)
	_ok(back.get("id") == rep["id"] and back["opts"] == r.opts and (back["places"] as Array).size() == places.size(), "the report comes back")
	_ok(SolarAccessReport.place_words(back["places"][0]) == SolarAccessReport.place_words(places[0]), "and words its places the same")
	_ok(SolarAccessReport.period_words({"period": "day"}, back["first_day"]) == "21 June", "a day by its date")
	var m := SolarAccessReport.read_map(bin, rep["id"])
	_ok(m != null and m.data == r.data and m.ground == r.ground and m.blocked == r.blocked and m.centre == r.centre, "the whole map comes back")
	_ok(m != null and m.stats == r.stats and m.opts == r.opts and m.plan == r.plan, "with its totals and options")
	_ok(SolarAccessReport.read_map(bin, "another") == null, "another study's map is not used")
	var tex := SolarAccessReport.map_texture(back, "energy")
	var im := tex.get_image() if tex != null else Image.create_empty(100, 100, false, Image.FORMAT_RGBA8)
	_ok(im.get_pixel(50, 50).r > 0.8 and im.get_pixel(50, 36).b > 0.4 and im.get_pixel(0, 0).a == 0.0, "the small picture: red roof, blue shade, empty corner")
	var f := FileAccess.get_file_as_bytes(bin)
	var cut := FileAccess.open(bin, FileAccess.WRITE)
	cut.store_buffer(f.slice(0, 8))
	cut.close()
	_ok(SolarAccessReport.read_map(bin, rep["id"]) == null, "a cut-off file is refused")
	_ok(not str(back.keys()).contains("lat"), "no place on Earth in it")
	_ok(WorldPaths.KINDS.has([SolarAccessReport.KIND, "json"]) and WorldPaths.KINDS.has([SolarAccessReport.KIND, "bin"]), "and it goes where the world goes")
	for x in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(x))
	DirAccess.remove_absolute(dir)


func _shader_text() -> void:
	var s := FileAccess.get_file_as_string("res://core/solaraccess/solar_access_overlay.gdshader")
	_ok(s.contains("uniform vec4 spots[%d]" % SolarAccessOverlay.MAX_SPOTS), "the shader holds as many places as the overlay sends")
	_ok(SolarAccessCasters.BITS & ((1 << 17) | (1 << 18) | (1 << 19) | 1) == 0, "the study's layers are nobody else's")
