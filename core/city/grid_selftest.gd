extends SceneTree
## The town's hourly power balance, its feeders and the way it flows (F-058 slice 6).

const EXPECTED_CHECKS := 50
var n := 0
var bad := 0


func ck(ok: bool, what: String) -> void:
	n += 1
	if not ok:
		bad += 1
		print("FAIL ", what)


func near(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol


func _initialize() -> void:
	_mix()
	_balance()
	_flow()
	_town()
	_dark()
	_place()
	_text()
	if n != EXPECTED_CHECKS:
		bad += 1
		print("FAIL ran %d checks, expected %d" % [n, EXPECTED_CHECKS])
	print("grid_selftest: %d checks, %d failed -> %s" % [n, bad, "PASS" if bad == 0 else "FAIL"])
	quit(1 if bad > 0 else 0)


func _mix() -> void:
	var worst := 0.0
	for rows: Dictionary in [GridMix.US, GridMix.COUNTRIES]:
		for k: Variant in rows:
			var s := 0.0
			for i in range(1, rows[k].size()):
				s += float(rows[k][i])
			worst = maxf(worst, absf(s - 100.0))
			if rows[k].size() != GridMix.FUELS.size() + 1:
				worst = 99.0
	ck(worst < 1.0, "every region's sources add up to about 100 %% (worst off by %.2f)" % worst)
	ck(GridMix.US.size() == 28 and GridMix.US_TOWNS.size() == 26, "every EPA region but Puerto Rico's has towns, and the US row is the fallback")
	var ok := true
	for r: String in GridMix.US_TOWNS:
		ok = ok and GridMix.US.has(r)
		for t: Array in GridMix.US_TOWNS[r]:
			ok = ok and GridMix.us_region(t[0], t[1]) == r
	ck(ok, "each town finds its own region")
	var nw := GridMix.mix_for(GridMix.ID_US, 48.4321, -122.1234)
	ck(str(nw["name"]).contains("NWPP") and near(nw["mix"]["hydro"], 0.387, 0.004), "the test site is on the Northwest's hydro")
	ck(bool(nw["near"]), "a US region is said to be a guess by the nearest town")
	var de := GridMix.mix_for(276, 52.5, 13.4)
	ck(de["name"] == "Germany" and near(de["mix"]["wind"], 0.285, 0.004) and float(de["mix"]["nuclear"]) == 0.0, "Germany has its own row")
	var no := GridMix.mix_for(-1, 0, 0)
	ck(not bool(no["known"]) and no["year"] == 2025, "an unknown country gets the world's average, and says so")
	var s := 0.0
	for f in GridMix.FUELS:
		s += float(de["mix"][f])
	ck(near(s, 1.0, 1e-6), "shares add up to one")


func _balance() -> void:
	var s := 0.0
	for h in 24:
		s += GridBalance.day_value(GridBalance.HOME_DAY, h)
	ck(near(s / 24.0, 1.0, 1e-6), "a home's day averages one")
	ck(GridBalance.day_value(GridBalance.HOME_DAY, 19.0) > 1.4 and GridBalance.day_value(GridBalance.HOME_DAY, 3.0) < 0.65, "homes peak in the evening")
	ck(GridBalance.day_value(GridBalance.WORK_DAY, 13.0) > 1.3, "workplaces peak by day")
	ck(near(GridBalance.day_value(GridBalance.HOME_DAY, 23.5), (GridBalance.day_value(GridBalance.HOME_DAY, 23.0) + GridBalance.day_value(GridBalance.HOME_DAY, 24.0)) * 0.5, 1e-6), "midnight joins up")
	# A 170 m2 home over a year, by hand: 170 x 64 / 8760 = 1.242 kW.
	var one := {1: {"home": 170.0, "work": 0.0, "lights": 0}}
	ck(near(GridBalance.mean_kw(one, true), 1.242, 0.001), "a US home takes 1.24 kW on average")
	ck(near(GridBalance.mean_kw(one, false), 0.621, 0.001), "elsewhere half of that")
	ck(near(GridBalance.weather_factor(30.0), 1.3, 1e-6) and GridBalance.weather_factor(15.0) == 1.0 and GridBalance.weather_factor(NAN) == 1.0, "heat adds cooling, mild weather nothing")
	var fs := {1: {"home": 9000.0, "work": 1500.0, "lights": 20}, 2: {"home": 4000.0, "work": 0.0, "lights": 5}, 0: {"home": 0.0, "work": 6000.0, "lights": 0}}
	var worst := 0.0
	var low := 0.0
	var idle := true
	for m: Variant in [276, 578, 250, 710, 840]:
		var mix: Dictionary = GridMix.mix_for(m, 48.4, -122.1)["mix"]
		for h in 24:
			for w: float in [0.0, 1.0, 2.4]:
				var sun := maxf(0.0, sin((h - 6.0) / 12.0 * PI))
				var o := GridBalance.hour(fs, {"h": h, "temp": 12.0, "night": 0.0 if sun > 0.1 else 1.0, "sun": sun, "wind": w}, mix, true)
				var made := 0.0
				for f: String in o["by"]:
					made += float(o["by"][f])
					low = minf(low, float(o["by"][f]))
				worst = maxf(worst, absf(made - float(o["need"])) / float(o["need"]))
				worst = maxf(worst, absf(float(o["load"]) + float(o["lost_lines"]) + float(o["lost_town"]) - float(o["need"])) / float(o["need"]))
				idle = idle and (sun > 0.0 or float(o["by"]["solar"]) == 0.0)
	ck(worst < 1e-6, "what is made is what is used plus what is lost, at every hour and in every mix (off by %.9f)" % worst)
	ck(low >= -1e-9, "nothing makes less than nothing")
	ck(idle, "no solar at night")
	var mean := GridBalance.mean_kw(fs, true)
	var tot := 0.0
	var lost := 0.0
	for h in 24:
		var o := GridBalance.hour(fs, {"h": h, "night": 0.0}, GridMix.mix_for(-1, 0, 0)["mix"], true, mean)
		tot += float(o["load"])
		lost += float(o["lost_lines"]) + float(o["lost_town"])
	ck(lost / tot > 0.045 and lost / tot < 0.062, "about 5 %% is lost over a day (%.1f %%)" % (100.0 * lost / tot))
	var dark := fs.duplicate(true)
	dark[1]["on"] = false
	var a := GridBalance.hour(fs, {"h": 19}, GridMix.mix_for(276, 0, 0)["mix"], true, mean)
	var b := GridBalance.hour(dark, {"h": 19}, GridMix.mix_for(276, 0, 0)["mix"], true, mean)
	ck(float(b["feeders"][1]) == 0.0 and near(b["feeders"][2], a["feeders"][2], 1e-9), "a feeder that is cut asks for nothing, the others for the same")
	ck(near(float(a["load"]) - float(b["load"]), a["feeders"][1], 1e-6), "the town's load falls by that feeder")
	var all_off := dark.duplicate(true)
	for k: int in all_off:
		all_off[k]["on"] = false
	var z := GridBalance.hour(all_off, {"h": 12, "sun": 1.0}, GridMix.mix_for(276, 0, 0)["mix"], true, mean)
	var zs := 0.0
	for f: String in z["by"]:
		zs += float(z["by"][f])
	ck(float(z["need"]) == 0.0 and near(zs, 0.0, 1e-9), "a town with no power at all needs none made")
	var windy := GridBalance.supply(100.0, 100.0, {"sun": 1.0, "wind": 2.5}, {"wind": 0.6, "solar": 0.3, "hydro": 0.1})
	ck(float(windy["held_back"]) > 0.0 and near(float(windy["wind"]) + float(windy["solar"]) + float(windy["hydro"]), 100.0, 1e-6), "too much wind and sun is held back")
	ck(GridBalance.floors({"building": "garage"}, 40.0, 1.0) == Vector2.ZERO, "a garage uses nothing")
	ck(near(GridBalance.floors({"building": "house"}, 100.0, 2.0).x, 170.0, 1e-4) and GridBalance.floors({"building": "yes", "shop": "bakery"}, 100.0, 1.0).x == 0.0, "homes and shops are told apart")
	ck(near(GridBalance.line_mw(230.0), 140.0, 1e-6) and GridBalance.line_mw(300.0) > 140.0 and GridBalance.line_mw(300.0) < 420.0 and GridBalance.line_mw(0.0) == 0.0, "a line's usual load by its voltage")


## A T: 0 - 1 - 2, and 1 - 3; 4 - 5 on another feeder.
func _net() -> Dictionary:
	var poles := []
	for q: Array in [[0, 0, 1], [40, 0, 1], [80, 0, 1], [40, 30, 1], [500, 0, 2], [540, 0, 2]]:
		poles.append({"pos": Vector2(q[0], q[1]), "feeder": q[2]})
	return {"poles": poles, "spans": [{"a": 1, "b": 0}, {"a": 1, "b": 2}, {"a": 3, "b": 1}, {"a": 4, "b": 5}], "drops": [], "lights": []}


func _flow() -> void:
	var t := _net()
	GridFlow.orient(t["poles"], t["spans"], Vector2(-100, 0))
	var p: Array = t["poles"]
	var s: Array = t["spans"]
	ck(p[0]["along"] == 0.0 and near(p[2]["along"], 80.0, 1e-3) and near(p[3]["along"], 70.0, 1e-3), "metres of wire from the feed")
	ck(p[4]["along"] == 0.0 and near(p[5]["along"], 40.0, 1e-3), "the second feeder starts at its own near end")
	ck(s[0]["dir"] == -1.0 and s[1]["dir"] == 1.0 and s[2]["dir"] == -1.0, "every span runs away from the feed")
	ck(near(s[0]["s0"], 40.0, 1e-3), "a span knows its metres at end a")
	GridFlow.orient(t["poles"], t["spans"], Vector2.INF)
	ck(p[0]["along"] == 0.0, "with no source known it starts at an end of the line")
	var im := GridFlow.image({1: {"on": true, "load": 0.5}, 2: {"on": false, "load": 0.0}, 99999: {"on": false}})
	ck(im.get_pixel(1, 0).r == 1.0 and near(im.get_pixel(1, 0).g, 0.5, 0.01), "a feeder's load is in the picture")
	ck(im.get_pixel(2, 0).r == 0.0 and im.get_pixel(3, 0).r == 1.0, "a cut feeder is dark, one nobody named is not")
	ck(im.get_size() == Vector2i(GridFlow.TEX_W, GridFlow.TEX_H) and GridFlow.TEX_W * GridFlow.TEX_H >= GridFlow.LINE_BASE * 2, "room for every feeder and line")


func _box(c: Vector2, w: float) -> PackedVector2Array:
	return PackedVector2Array([c + Vector2(-w, -w), c + Vector2(w, -w), c + Vector2(w, w), c + Vector2(-w, w)])


func _homes() -> Array:
	return [{"points": _box(Vector2(80, 12), 5), "tags": {"building": "house"}}, {"points": _box(Vector2(40, 45), 5), "tags": {"building": "house"}},
		{"points": _box(Vector2(540, 12), 5), "tags": {"building": "retail"}}, {"points": _box(Vector2(300, 300), 5), "tags": {"building": "house"}},
		{"points": _box(Vector2(20, 12), 3), "tags": {"building": "garage"}}, {"points": _box(Vector2(9000, 0), 5), "tags": {"building": "house"}}]


func _town() -> void:
	var t := _net()
	t["drops"] = [{"pole": 2, "bld": 0}]
	t["lights"] = [{"pos": Vector2(40, 0), "pole": 1, "feeder": 1}, {"pos": Vector2(300, 290), "pole": -1, "feeder": 0}]
	var o := GridTown.assign(t, _homes(), Vector2.ZERO, 1000.0, Vector2(-100, 0))
	var f: Dictionary = o["feeders"]
	ck(f[1]["homes"] == 2 and f[2]["works"] == 1 and f[0]["homes"] == 1, "buildings are on the feeder of their pole, the far one on none")
	ck(o["of"] == PackedInt32Array([1, 1, 2, 0, -1, -1]), "the garage and the one past the edge are on nothing")
	ck(near(f[1]["home"], 85.0 * 2.0, 0.1), "a 100 m2 house is one storey of 85 m2 (%.1f)" % f[1]["home"])
	ck(f[1]["lights"] == 1 and f[0]["lights"] == 1, "lights count with their feeder")
	var s: Array = t["spans"]
	ck(near(s[0]["carry"], 1.0, 1e-3), "the first span carries it all")
	ck(s[1]["carry"] > 0.4 and s[1]["carry"] < 0.6 and s[2]["carry"] > 0.4 and s[2]["carry"] < 0.6, "past the fork each arm its half")
	ck(t["drops"][0]["carry"] > 0.0 and near(t["drops"][0]["s0"], 80.0, 1e-3), "a house's line starts at its pole")


func _dark() -> void:
	var of := PackedInt32Array([1, 1, 2, 0, -1, -1])
	ck(GridTown.dark_map(_homes(), of, {}).is_empty(), "nothing cut, nothing drawn")
	var d := GridTown.dark_map(_homes(), of, {1: true})
	var r: Vector4 = d["rect"]
	var im: Image = d["image"]
	var at := func(p: Vector2) -> float:
		return im.get_pixel(clampi(int((p.x - r.x) / r.z * im.get_width()), 0, im.get_width() - 1), clampi(int((p.y - r.y) / r.z * im.get_width()), 0, im.get_width() - 1)).r
	ck(at.call(Vector2(80, 12)) == 0.0 and at.call(Vector2(85.0, 12)) == 0.0 and at.call(Vector2(40, 45)) == 0.0, "its houses are dark, walls and all")
	ck(at.call(Vector2(60, 28)) == 1.0, "between them it is not")
	ck(r.x + r.z < 400.0, "the picture covers only them")


func _place() -> void:
	ck(GridPlace.country_at(48.4321, -122.1234) == 840, "the test site is in the US")
	ck(GridPlace.country_at(52.0, 10.0) == 276, "the middle of Germany is in Germany")
	ck(GridPlace.country_at(0.0, -140.0) == -1, "the open sea is in no country")


## The shader's side, and that nothing in the simulation reads any of it.
func _text() -> void:
	var inc := FileAccess.get_file_as_string("res://core/city/city_power.gdshaderinc")
	ck(inc.contains("float city_power(float feeder)") and inc.contains("city_feeders") and inc.contains("grid_power"), "one function says who has power, feeder by feeder")
	ck(inc.contains("ivec2(id %% %d, id / %d)" % [GridFlow.TEX_W, GridFlow.TEX_W]), "the shader reads the picture the way it is written")
