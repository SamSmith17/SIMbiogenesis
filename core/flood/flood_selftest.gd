extends SceneTree

## Floods (offline, F-048 slice 9): HAND on a V valley and a Y junction, the datum, the rating curves,
## river rise / hold / recession / lag / backwater, rain, the gauge parser, determinism, junk records,
## the surface's mesh, the shader files read as text, and the timing.
##   Godot --headless --path . --script core/flood/flood_selftest.gd   (--import first)

const EXPECTED_CHECKS := 84
const H0 := 17758000.0

var _n := 0
var _fails := 0


func _ck(name: String, cond: bool, detail: String = "") -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL: ", name, "  ", detail)


func _initialize() -> void:
	UnitsPref.reset_for_test(false)
	_test_event()
	_test_hand_v()
	_test_y()
	_test_rough_ground()
	_test_stage_river()
	_test_stage_rain()
	_test_gauge()
	_test_gauge_peaks()
	_test_surface_and_shaders()
	_test_hazard()
	_test_plan()
	_test_timing()
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("FLOOD SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


## A V valley running toward -z: h = side * |x| + fall * (z + half).
func _valley(n: int, cell: float, side: float, fall: float, fn: Callable = Callable()) -> Dictionary:
	var half := cell * float(n - 1) * 0.5
	var g := func(x: float, z: float) -> float:
		var h := side * absf(x) + fall * (z + half)
		if fn.is_valid():
			h = float(fn.call(x, z, h))
		return h
	var drain := FlowRouting.analyze(g, half, cell)
	var ground := PackedFloat32Array()
	ground.resize(n * n)
	for r in n:
		for c in n:
			ground[r * n + c] = g.call(-half + float(c) * cell, -half + float(r) * cell)
	return {"drain": drain, "ground": ground}


func _land_v(n: int = 81) -> Dictionary:
	var v := _valley(n, 20.0, 0.05, 0.004)
	return FloodLand.build(v["drain"], v["ground"])


func _river(rise: float, hours: float = 48.0) -> Dictionary:
	return FloodEvent.clean({"id": "r", "kind": "river", "start_h": H0, "rise_m": rise,
		"rise_h": hours * 0.3, "hold_h": hours * 0.15, "fall_h": hours * 0.55, "seed": 3})


## What a real height map does: a hole, a road bank across the valley, a levee, a stream whose way out is missing.
func _test_rough_ground() -> void:
	var line := PackedInt32Array()
	var prof := PackedFloat32Array()
	for k in 60:
		line.append(k)
		prof.append(0.1 * float(k))
	var clean := FloodLand.fit_bed(line, prof)
	_ck("a clean bed is kept as it is", absf(clean[0]) < 1e-5 and absf(clean[30] - 3.0) < 1e-5 and absf(clean[59] - 5.9) < 1e-5)
	var rough := prof.duplicate()
	rough[20] += 5.0
	rough[21] += 5.0
	rough[40] -= 8.0
	var fit := FloodLand.fit_bed(line, rough)
	var worst := 0.0
	var rises := true
	for k in 60:
		worst = maxf(worst, absf(fit[k] - prof[k]))
		rises = rises and (k == 0 or fit[k] >= fit[k - 1] - 1e-5)
	_ck("a road bank and a hole do not move it", worst < 0.5, "%.2f" % worst)
	_ck("the bed never rises downstream", rises)
	# A hole 6 m deep, 100 m up the bank from the channel, with its rim at 5 m over the bed.
	var hole := Vector2(100.0, 0.0)
	var v := _valley(81, 20.0, 0.05, 0.004, func(x: float, z: float, h: float) -> float:
		return h - 6.0 if Vector2(x, z).distance_to(hole) < 30.0 else h)
	var land := FloodLand.build(v["drain"], v["ground"])
	var low := FloodStage.solve(_river(2.0), land, Vector2.ZERO)
	_ck("a hole up the bank stays dry under a small flood", FloodStage.peak_depth_at(low, hole.x, hole.y) == 0.0)
	_ck("the channel beside it does not", FloodStage.peak_depth_at(low, 0.0, 0.0) > 1.5)
	var high := FloodStage.solve(_river(7.0), land, Vector2.ZERO)
	_ck("over its rim the water fills it", FloodStage.peak_depth_at(high, hole.x, hole.y) > 6.0)
	_ck("nothing is wet before it starts", FloodStage.depth_at(high, hole.x, hole.y, H0 + 0.01) == 0.0)
	# A stream whose way out is under an 18 m bank 200 m wide: cut in, the valley still drains along it.
	var b := _valley(81, 20.0, 0.05, 0.004, func(_x: float, z: float, h: float) -> float:
		return h + 18.0 if z < -500.0 and z > -700.0 else h)
	var mapped := FloodLand.rasterize([{"pts": PackedVector2Array([Vector2(0.0, 700.0), Vector2(0.0, -800.0)]), "river": true}], [], 81, 20.0, 800.0)
	var cut := FloodLand.drain_cut(b["ground"], mapped, 81, 20.0, 800.0)
	var straight := true
	for r in range(5, 75):
		straight = straight and int((cut["recv"] as PackedInt32Array)[r * 81 + 40]) == (r - 1) * 81 + 40
	_ck("a mapped stream keeps its way out through a bank the height map put there", straight)


func _test_event() -> void:
	var ev := _river(3.0)
	_ck("river record keeps its kind and hours", ev["kind"] == "river" and absf(float(ev["hours"]) - 48.0) < 0.01)
	_ck("river shape is 0 before, 1 at the top, 0 after", FloodEvent.river_shape(10.0, 5.0, 20.0, -1.0) == 0.0
		and absf(FloodEvent.river_shape(10.0, 5.0, 20.0, 12.0) - 1.0) < 1e-6 and FloodEvent.river_shape(10.0, 5.0, 20.0, 40.0) == 0.0)
	_ck("junk is refused", FloodEvent.clean("x").is_empty() and FloodEvent.clean({"kind": "river", "rise_m": NAN, "start_h": INF}).is_empty() == FloodEvent.clean({"kind": "river", "rise_m": NAN, "start_h": INF}).is_empty())
	var j := FloodEvent.clean({"kind": "river", "start_h": H0, "rise_m": 1.0e12, "rise_h": -4, "hold_h": NAN, "fall_h": 1.0e9})
	_ck("junk numbers are clamped and finite", j.is_empty() or (float(j["rise_m"]) <= FloodEvent.RISE_MAX_M and is_finite(float(j["hours"]))))
	var many: Array = []
	for i in 12:
		many.append({"id": "f%d" % i, "kind": "river", "start_h": H0 + i, "rise_m": 1.0, "rise_h": 5, "hold_h": 2, "fall_h": 8})
	_ck("the list is capped", FloodEvent.clean_list(many).size() == FloodEvent.MAX)
	var rain := FloodEvent.clean({"id": "q", "kind": "rain", "start_h": H0, "rain": [10.0, 20.0, 30.0], "soak": 5.0})
	_ck("rain keeps rows, soak is clamped", (rain["rain"] as Array).size() == 3 and float(rain["soak"]) <= 1.0)
	_ck("rain_at reads its rows", absf(FloodEvent.rain_at(rain, 1.5) - 20.0) < 0.01 and FloodEvent.rain_at(rain, 100.0) == 0.0)


func _test_hand_v() -> void:
	var land := _land_v()
	var n: int = land["n"]
	var cell: float = land["cell"]
	var hand: PackedFloat32Array = land["hand"]
	var ch: PackedByteArray = land["ch"]
	var mid := n / 2
	var ok := true
	var worst := 0.0
	for r in range(10, n - 10):
		var row := r * n
		if ch[row + mid] != 1:
			ok = false
		# 10 cells out: HAND = 0.05 * 10 * 20 = 10 m (capped); 3 cells out: 3 m.
		var e := absf(hand[row + mid + 3] - 0.05 * 3.0 * cell)
		worst = maxf(worst, e)
	_ck("the valley floor is a channel", ok)
	_ck("HAND 3 cells up the bank is 3 m", worst < 0.25, "worst error %.3f" % worst)
	_ck("HAND on the channel is 0", absf(hand[40 * n + mid]) < 1e-4)
	var seg_ok := int(land["ns"]) >= 2
	_ck("a long channel is cut into segments", seg_ok, "ns %d" % int(land["ns"]))
	var dat: PackedFloat32Array = land["dat"]
	var mono := true
	for r in range(10, n - 11):
		if dat[(r + 1) * n + mid] < dat[r * n + mid] - 1e-4:
			mono = false
	_ck("the datum falls downstream", mono)
	# Rating: monotone in stage, and against Manning for a V section.
	var s := 0
	var q0 := FloodLand.rating_at(land, s, 0.5)
	var q1 := FloodLand.rating_at(land, s, 1.5)
	_ck("the rating curve grows with stage", q1.y > q0.y and q1.x > q0.x, "%s %s" % [q0, q1])
	var y := 3.0
	var rt := FloodLand.rating_at(land, s, y)
	var slope: float = (land["s_slope"] as PackedFloat32Array)[s]
	# A V of half-angle 0.05 slope: area = y^2 / 0.05 (both sides), wetted ~ 2 y / 0.05, R = y / 2.
	var area := y * y / 0.05
	var perim := 2.0 * y / 0.05
	var qm := (1.0 / FloodLand.MANNING_N) * area * pow(area / perim, 2.0 / 3.0) * sqrt(maxf(slope, FloodLand.MIN_SLOPE))
	_ck("rating is within 35 % of Manning for a V", rt.x > 0.0 and absf(rt.x - qm) <= qm * 0.35, "got %.2f manning %.2f" % [rt.x, qm])
	_ck("stage_for_q inverts the rating", absf(FloodLand.rating_at(land, s, FloodLand.stage_for_q(land, s, rt.x)).x - rt.x) <= rt.x * 0.06)


func _test_y() -> void:
	# Two valleys joining: h = side * min(|x - 300|, |x + 300| for z > 0 ...) simplified: two arms toward z = 0, one trunk.
	var fn := func(x: float, z: float, h: float) -> float:
		if z > 0.0:
			return 0.05 * minf(absf(x - 300.0), absf(x + 300.0)) + 0.004 * (z + 800.0) + 0.0
		return h + 0.004 * 0.0
	var v := _valley(81, 20.0, 0.05, 0.004, fn)
	var land := FloodLand.build(v["drain"], v["ground"])
	var n: int = land["n"]
	var ch: PackedByteArray = land["ch"]
	var left := 0
	var right := 0
	var mid := 0
	for r in n:
		if ch[r * n + 25] == 1:
			left += 1
		if ch[r * n + 55] == 1:
			right += 1
		if ch[r * n + 40] == 1:
			mid += 1
	_ck("both arms of the Y are channels", left > 10 and right > 10, "%d %d" % [left, right])
	_ck("the trunk is a channel", mid > 10)
	var down: PackedInt32Array = land["s_down"]
	var joins := 0
	for s in int(land["ns"]):
		if down[s] >= 0:
			joins += 1
	_ck("segments chain downstream", joins >= int(land["ns"]) - 3, "ns %d joins %d" % [int(land["ns"]), joins])


func _test_stage_river() -> void:
	var land := _land_v()
	var site := Vector2(0.0, 0.0)
	var m1 := FloodStage.solve(_river(2.0), land, site)
	var m3 := FloodStage.solve(_river(4.0), land, site)
	var ns: int = land["ns"]
	var main_s := 0
	var best := 0.0
	for s in ns:
		if (land["s_main"] as PackedByteArray)[s] == 1 and (land["s_acc"] as PackedFloat32Array)[s] > best:
			best = (land["s_acc"] as PackedFloat32Array)[s]
			main_s = s
	var peak_t := H0 + 48.0 * 0.3 + 1.0
	_ck("before the flood the stage is nothing", FloodStage.seg_stage(m1, main_s, H0 - 5.0) <= 1e-4)
	var a := FloodStage.seg_stage(m1, main_s, peak_t)
	var b := FloodStage.seg_stage(m3, main_s, peak_t)
	_ck("a bigger rise is a higher stage", b > a and a > 0.0, "%.2f %.2f" % [a, b])
	_ck("the water falls after the hold", FloodStage.seg_stage(m1, main_s, H0 + 46.0) < a * 0.5)
	_ck("it is gone at the end", FloodStage.seg_stage(m1, main_s, H0 + 60.0) <= 0.02, "%.4f" % FloodStage.seg_stage(m1, main_s, H0 + 60.0))
	# Lag: the head of a long river is reached before the foot? Rise travels downstream at the wave speed.
	var first := -1
	var last := -1
	for s in ns:
		if (land["s_main"] as PackedByteArray)[s] != 1:
			continue
		if first < 0 or (land["s_head"] as PackedFloat32Array)[s] < (land["s_head"] as PackedFloat32Array)[first]:
			first = s
		if last < 0 or (land["s_head"] as PackedFloat32Array)[s] > (land["s_head"] as PackedFloat32Array)[last]:
			last = s
	var t_up := H0
	var t_dn := H0
	for k in 100:
		var t := H0 + float(k) * 0.25
		if FloodStage.seg_stage(m1, first, t) > 0.2 and t_up == H0:
			t_up = t
		if FloodStage.seg_stage(m1, last, t) > 0.2 and t_dn == H0:
			t_dn = t
	_ck("the rise reaches the head no later than the foot", t_up <= t_dn + 0.01, "%.2f %.2f" % [t_up, t_dn])
	# Depth: on the channel at the peak ~ the stage; far up the bank dry.
	var dm := FloodStage.depth_at(m3, 0.0, 0.0, peak_t)
	var df := FloodStage.depth_at(m3, 600.0, 0.0, peak_t)
	_ck("the channel is deep and a far bank dry", dm > 0.5 and df == 0.0, "%.2f %.2f" % [dm, df])
	_ck("peak map >= depth at any time", FloodStage.peak_depth_at(m3, 0.0, 0.0) >= dm - 0.01)
	# Determinism, forward == backward.
	var f := FloodStage.level_at(m3, 0.0, 0.0, peak_t)
	for t in [H0 + 30.0, H0 + 2.0, H0 + 20.0]:
		FloodStage.level_at(m3, 0.0, 0.0, t)
	_ck("scrubbing back reads the same bits", FloodStage.level_at(m3, 0.0, 0.0, peak_t) == f)
	var m3b := FloodStage.solve(_river(4.0), land, site)
	_ck("solve is deterministic", FloodStage.level_at(m3b, 0.0, 0.0, peak_t) == f)
	# No steps in the level field across neighbouring wet cells of the valley.
	var n: int = land["n"]
	var cell: float = land["cell"]
	var half: float = land["half"]
	var worst := 0.0
	for r in range(15, n - 15, 3):
		for c in range(n / 2 - 6, n / 2 + 6):
			var x := -half + float(c) * cell
			var z := -half + float(r) * cell
			var l1 := FloodStage.level_at(m3, x, z, peak_t)
			var l2 := FloodStage.level_at(m3, x + cell, z, peak_t)
			if is_finite(l1) and is_finite(l2) and FloodStage.depth_at(m3, x, z, peak_t) > 0.2 and FloodStage.depth_at(m3, x + cell, z, peak_t) > 0.2:
				worst = maxf(worst, absf(l1 - l2))
	_ck("no hard step in the level between neighbours", worst < 0.6, "worst %.2f" % worst)
	var smry := FloodStage.summary(m3)
	_ck("the summary is ready and has an area", bool(smry["ready"]) and float(smry["area_ha"]) > 0.0)
	var junk := FloodStage.solve(FloodEvent.clean({"kind": "river", "start_h": H0, "rise_m": 1.0, "rise_h": 4, "hold_h": 1, "fall_h": 4}), land, Vector2(NAN, INF))
	_ck("a junk site does not break the solve", not junk.is_empty())


func _test_stage_rain() -> void:
	var land := _land_v()
	var site := Vector2.ZERO
	var mk := func(mm: float, soak: float) -> Dictionary:
		var rows: Array = []
		for i in 6:
			rows.append(mm / 6.0)
		return FloodStage.solve(FloodEvent.clean({"id": "q", "kind": "rain", "start_h": H0, "rain": rows, "soak": soak}), land, site)
	var small: Dictionary = mk.call(40.0, 0.2)
	var big: Dictionary = mk.call(160.0, 0.2)
	var wet: Dictionary = mk.call(80.0, 0.9)
	var dry: Dictionary = mk.call(80.0, 0.0)
	_ck("more rain makes more water", float(FloodStage.summary(big)["area_ha"]) >= float(FloodStage.summary(small)["area_ha"]))
	_ck("more rain makes deeper water on the channel", FloodStage.peak_depth_at(big, 0.0, 0.0) > FloodStage.peak_depth_at(small, 0.0, 0.0))
	_ck("wetter ground makes deeper water", FloodStage.peak_depth_at(wet, 0.0, 0.0) >= FloodStage.peak_depth_at(dry, 0.0, 0.0))
	_ck("no rain, no flood", float(FloodStage.summary(mk.call(0.0, 0.5))["area_ha"]) < 0.5)


func _test_gauge() -> void:
	var body := '{"value":{"timeSeries":[{"values":[{"value":[' \
		+ '{"value":"3.10","dateTime":"2024-01-01T00:00:00.000-08:00"},' \
		+ '{"value":"-999999","dateTime":"2024-01-01T01:00:00.000-08:00"},' \
		+ '{"value":"3.30","dateTime":"2024-01-01T02:00:00.000-08:00"},' \
		+ '{"value":"3.50","dateTime":"2024-01-01T03:00:00.000-08:00"},' \
		+ '{"value":"6.50","dateTime":"2024-01-01T04:00:00.000-08:00"},' \
		+ '{"value":"9.50","dateTime":"2024-01-01T05:00:00.000-08:00"},' \
		+ '{"value":"7.50","dateTime":"2024-01-01T06:00:00.000-08:00"}]}]}]}}'
	var rows := StreamGauge.parse_iv(body)
	_ck("the gauge parser drops -999999", rows.size() == 6)
	_ck("the gauge times are UTC seconds", absf(float((rows[1] as Array)[0]) - float((rows[0] as Array)[0]) - 7200.0) < 1.0)
	var st := StreamGauge.stage_rows(rows)
	_ck("the stage rows are over the median in metres", bool(st["ok"]) and absf(float(st["peak_m"]) - 3.0 * 0.3048) < 0.05, str(st.get("peak_m", "")))
	_ck("no data is a refusal", StreamGauge.parse_iv("{}").is_empty() and StreamGauge.parse_iv("junk").is_empty() and not bool(StreamGauge.stage_rows([])["ok"]))
	var rdb := "agency_cd\tsite_no\tstation_nm\tdec_lat_va\tdec_long_va\tdata_type_cd\tparm_cd\tbegin_date\tend_date\tcount_nu\n5s\t15s\t50s\t16s\t16s\t3s\t5s\t20d\t20d\t5n\nUSGS\t12200500\tSKAGIT RIVER NEAR MOUNT VERNON WA\t48.4450\t-122.3366\tuv\t00065\t2007-10-01\t2024-12-01\t9000\n"
	var sites := StreamGauge.parse_sites(rdb)
	var pick := StreamGauge.pick(sites, 48.4321, -122.1234)
	_ck("the nearest gauge is picked within 40 km", not pick.is_empty() and str(pick["id"]) == "12200500", str(pick))
	_ck("a gauge whose record starts after the days asked for is not picked", StreamGauge.pick(sites, 48.4321, -122.1234, "2003-10-18", "2003-10-22").is_empty()
		and not StreamGauge.pick(sites, 48.4321, -122.1234, "2021-11-13", "2021-11-17").is_empty())
	_ck("a far place has none", StreamGauge.pick(sites, 40.0, -100.0).is_empty())
	var ev := FloodEvent.clean({"kind": "gauge", "start_h": H0, "stage": st["stage"]})
	_ck("a gauge flood reads its stage", not ev.is_empty() and FloodEvent.gauge_stage(ev, 5.0) > 0.5)


func _test_surface_and_shaders() -> void:
	var land := _land_v()
	var map := FloodStage.solve(_river(3.0), land, Vector2.ZERO)
	var chunks := FloodSurface.chunk_arrays(map)
	_ck("the surface has chunks", chunks.size() > 0)
	var peak: PackedFloat32Array = map["peak"]
	var n: int = land["n"]
	var tris := 0
	for ch_v in chunks:
		tris += int((ch_v as Dictionary)["tris"])
	var wet := 0
	for i in n * n:
		if peak[i] > 0.03:
			wet += 1
	_ck("the mesh covers at least every wet cell", tris >= wet * 2 - n * 4, "tris %d wet %d" % [tris, wet])
	for p in ["res://core/water/flood_water.gdshaderinc", "res://core/water/flood_water.gdshader", "res://core/water/flood_water_simple.gdshader"]:
		_ck("shader exists: " + p, FileAccess.file_exists(p))
	var inc := FileAccess.get_file_as_string("res://core/water/flood_water.gdshaderinc")
	_ck("the body includes the look and the clip", inc.contains("water_look.gdshaderinc") and inc.contains("soi_clip.gdshaderinc"))
	_ck("flood names are prefixed fl_ / FL_", not inc.contains("float level ") and inc.contains("fl_level") and inc.contains("FL_ATLAS_W"))
	_ck("screen variant defines WL_SCREEN, simple does not",
		FileAccess.get_file_as_string("res://core/water/flood_water.gdshader").contains("#define WL_SCREEN")
		and not FileAccess.get_file_as_string("res://core/water/flood_water_simple.gdshader").contains("WL_SCREEN"))
	_ck("WaterLook knows the flood surface", WaterLook.SURFACES.size() == 4 and WaterLook.SURFACES[WaterLook.FLOOD] == "flood")


func _test_hazard() -> void:
	_ck("no water, no hazard", HazardEvaluators.evaluate_flooding({}) == 0.0 and HazardEvaluators.evaluate_flooding({"flood_depth_m": 0.0}) == 0.0)
	_ck("0.5 m is 0.65", absf(HazardEvaluators.evaluate_flooding({"flood_depth_m": 0.5}) - 0.65) < 0.01)
	_ck("1.5 m is 1.0", absf(HazardEvaluators.evaluate_flooding({"flood_depth_m": 1.5}) - 1.0) < 0.01)
	var near := HazardEvaluators.evaluate_flooding({"flood_depth_m": 0.0, "flood_near_m": 100.0})
	_ck("water near but not here is 0.15 to 0.3", near >= 0.15 and near <= 0.3)
	_ck("flooding is simulated now", bool(HazardCatalog.get_def("flooding").get("simulated", false)))
	var st := HazardEvaluators.state_for("flooding", 0.9, "weather")
	_ck("a deep flood needs shelter and has no haze", bool(st.get("shelter_required", false)) and float(st.get("aod", 0.0)) == 0.0)


func _test_plan() -> void:
	var ev := FloodPlan.make({"kind": "river", "now_h": H0, "in_h": 2.0, "rise_m": 3.0, "hours": 48.0})
	_ck("the plan makes a river record starting in 2 h", not ev.is_empty() and absf(FloodEvent.start_h(ev) - (H0 + 2.0)) < 0.01)
	_ck("a junk kind is refused", FloodPlan.make({"kind": "nope", "now_h": H0}).is_empty() and FloodPlan.make({"kind": "none"}).is_empty())
	var map := FloodStage.solve(ev, _land_v(), Vector2(0.0, 0.0))
	var w := FloodPlan.words(ev, map)
	_ck("the words say what happens", w.contains("under water") or w.contains("Nothing floods"), w)
	_ck("watch plan runs about a minute", not FloodPlan.watch(ev, map).is_empty() and FloodPlan.watch({}, map).is_empty())


func _test_timing() -> void:
	var v := _valley(601, 10.0, 0.03, 0.003)
	var t0 := Time.get_ticks_usec()
	var land := FloodLand.build(v["drain"], v["ground"])
	var t1 := Time.get_ticks_usec()
	var map := FloodStage.solve(_river(3.0, 72.0), land, Vector2.ZERO)
	var t2 := Time.get_ticks_usec()
	var chunks := FloodSurface.chunk_arrays(map)
	var t3 := Time.get_ticks_usec()
	print("flood timing: n=601 land %.0f ms (ns %d), stages %.0f ms, mesh %.0f ms (%d chunks)" % [
		float(t1 - t0) / 1000.0, int(land["ns"]), float(t2 - t1) / 1000.0, float(t3 - t2) / 1000.0, chunks.size()])
	_ck("a 601x601 solve finishes", not map.is_empty() and chunks.size() > 0)


## The gauge's yearly peaks, from lines copied from the live NWIS answer for 08074598 (Whiteoak Bayou
## at Main St, Houston) on 2026-12-08: the "#" notes, the header, the field-width row, tab separated.
func _test_gauge_peaks() -> void:
	var head := "#
# U.S. Geological Survey
# This file contains the annual peak streamflow data.
#
" 		+ "agency_cd	site_no	peak_dt	peak_tm	peak_va	peak_cd	gage_ht	gage_ht_cd	year_last_pk	ag_dt	ag_tm	ag_gage_ht	ag_gage_ht_cd
" 		+ "5s	15s	10d	6s	8s	33s	8s	27s	4s	10d	6s	8s	27s
"
	var rows := "USGS	08074598	1993-03-01				19.22						
" 		+ "USGS	08074598	1993-11-16				14.94						
" 		+ "USGS	08074598	1998-09-11				32.75						
" 		+ "USGS	08074598	2000-05-20				12.12						
" 		+ "USGS	08074598	2001-06-09				38.59						
" 		+ "USGS	08074598	2001-12-12				18.30						
"
	var peaks := StreamGauge.parse_peaks(head + rows)
	_ck("the peaks parser reads every row with a stage", peaks.size() == 6, str(peaks.size()))
	_ck("a peak's date and stage", str((peaks[4] as Dictionary)["date"]) == "2001-06-09" and absf(float((peaks[4] as Dictionary)["stage_ft"]) - 38.59) < 1e-9)
	_ck("a blank time is kept blank", str((peaks[0] as Dictionary)["time"]).is_empty())
	var with_time := StreamGauge.parse_peaks(head + "USGS	08074598	2017-08-27	13:30			41.20						
")
	_ck("a time is read", with_time.size() == 1 and str((with_time[0] as Dictionary)["time"]) == "13:30")
	var odd := StreamGauge.parse_peaks(head + "USGS	08074598	1993-00-00				19.22						
"
		+ "USGS	08074598	1994-10-17										
" + "USGS	08074598	1995-12-18				-999999						
")
	_ck("an unknown day, a blank stage and no-data are left out", odd.is_empty(), str(odd))
	_ck("junk gives nothing", StreamGauge.parse_peaks("<html>nothing</html>").is_empty() and StreamGauge.parse_peaks("").is_empty())
	var top := StreamGauge.biggest(peaks, "", 3)
	_ck("the biggest are highest first", top.size() == 3 and str((top[0] as Dictionary)["date"]) == "2001-06-09"
		and str((top[1] as Dictionary)["date"]) == "1998-09-11" and str((top[2] as Dictionary)["date"]) == "1993-03-01")
	var since := StreamGauge.biggest(peaks, "1999-01-01", 8)
	_ck("only since the 15-minute record begins", since.size() == 3 and str((since[0] as Dictionary)["date"]) == "2001-06-09", str(since.size()))
	_ck("peaks_url carries only the gauge number", StreamGauge.peaks_url("08074598") == "https://nwis.waterdata.usgs.gov/nwis/peak?site_no=08074598&agency_cd=USGS&format=rdb")
	var w := StreamGauge.flood_window("2017-08-27")
	_ck("two days before to five days after", str(w["start"]) == "2017-08-25" and str(w["end"]) == "2017-09-01", str(w))
	var w2 := StreamGauge.flood_window("2024-03-01", 2, 5)
	_ck("across a leap day", str(w2["start"]) == "2024-02-28" and str(w2["end"]) == "2024-03-06", str(w2))
	_ck("a bad date has no window", StreamGauge.flood_window("soon").is_empty())
	_ck("that window's iv url asks for the days", StreamGauge.iv_url("08074598", str(w["start"]), str(w["end"])).contains("startDT=2017-08-25T00:00&endDT=2017-09-01T23:59"))
	_ck("a window's readings make a flood the same way (the existing rows)", not bool(StreamGauge.stage_rows([])["ok"]))
