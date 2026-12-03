extends SceneTree

## The gift loop, offline (F-041 P12): GiftLoopModel, GiftSimRun and the simkit
## guard's `gifts` block. Offline; --import first:
##   Godot.exe --headless --path . --script core/passersby/gift_loop_selftest.gd

const Guard := preload("res://core/simkit/simkit_guard.gd")

const EXPECTED_CHECKS := 57

var _checks := 0
var _fails := 0


func _check(what: String, ok: bool, note: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		push_error("FAIL: %s %s" % [what, note])


func _initialize() -> void:
	_test_costs()
	_test_no_gifts_no_joins()
	_test_caps()
	_test_determinism_and_seasons()
	_test_resources_add_up()
	_test_growth_and_strain()
	_test_mass_and_peak()
	_test_sun_and_sites()
	_test_sim_run()
	_test_guard()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a runtime error aborted a test?)" % [_checks, EXPECTED_CHECKS])
	print("GIFT LOOP SELFTEST %s  (%s)" % ["PASS" if _fails == 0 else "FAIL",
		"%d checks" % _checks if _fails == 0 else "%d of %d checks failed" % [_fails, _checks]])
	quit(1 if _fails > 0 else 0)


func _sim(over: Dictionary = {}) -> Dictionary:
	var p := GiftLoopModel.defaults()
	p["days"] = 28
	for k in over:
		p[k] = over[k]
	return GiftLoopModel.simulate(p)


func _test_costs() -> void:
	# 0.25 kg x 4.186 kJ/(kg K) x 80 K = 83.72 kJ = 0.02326 kWh; / 0.8 = 0.02907.
	var tea := GiftLoopModel.gift_cost("tea")
	_check("tea kWh by hand", absf(float(tea["kwh"]) - 0.25 * 4.186 * 80.0 / 3600.0 / 0.8) < 1e-9)
	_check("tea kWh is about 0.029", absf(float(tea["kwh"]) - 0.029) < 0.0005)
	_check("tea water 0.25 L, no food", is_equal_approx(float(tea["water_l"]), 0.25) and float(tea["food_kg"]) == 0.0)
	var soup := GiftLoopModel.gift_cost("soup")
	_check("soup water 0.35 L and food 0.12 kg", is_equal_approx(float(soup["water_l"]), 0.35) and is_equal_approx(float(soup["food_kg"]), 0.12))
	_check("soup kWh is about 0.045", absf(float(soup["kwh"]) - 0.045) < 0.001, str(soup["kwh"]))
	var mix := GiftLoopModel.mean_gift_cost(0.5)
	_check("a half-and-half mix is the mean", absf(float(mix["kwh"]) - (float(tea["kwh"]) + float(soup["kwh"])) * 0.5) < 1e-9)
	_check("a seasonal stop chance is a probability", GiftLoopModel.stop_prob(12) > GiftLoopModel.stop_prob(6) and GiftLoopModel.stop_prob(1, 5.0) <= 1.0)


func _test_no_gifts_no_joins() -> void:
	var r := _sim({"gifts_on": false})
	_check("no gifts: no gifts", float(r["summary"]["gifts_per_day"]) == 0.0)
	_check("no gifts: no joins", int(r["summary"]["joins"]) == 0 and int(r["summary"]["crew_end"]) == GiftLoopModel.CREW0)
	var r0 := _sim({"join_base": 0.0})
	_check("JOIN_BASE 0: gifts but no joins", float(r0["summary"]["gifts_per_day"]) > 50.0 and int(r0["summary"]["joins"]) == 0)


func _test_caps() -> void:
	var full := _sim({"beds": 10})
	_check("no free bed: nobody joins", int(full["summary"]["joins"]) == 0)
	var r := _sim({"days": 56})
	var per_day_ok := true
	var week_ok := true
	var rows: Array = r["rows"]
	for i in rows.size():
		if int((rows[i] as Dictionary)["joins"]) > GiftLoopModel.JOINS_PER_DAY:
			per_day_ok = false
		var w := 0
		for j in range(maxi(i - 6, 0), i + 1):
			w += int((rows[j] as Dictionary)["joins"])
		if w > GiftLoopModel.JOINS_PER_WEEK:
			week_ok = false
	_check("joins a day are capped", per_day_ok)
	_check("joins in any 7 days are capped", week_ok)
	_check("the roster cap holds", int(_sim({"days": 120, "beds": 90})["summary"]["crew_end"]) <= GiftLoopModel.ROSTER_CAP)
	_check("caps_allow refuses a low morale", not GiftLoopModel.caps_allow(10, 20, 9.0, 0, NpcPeak.ELIGIBLE_MORALE - 0.01))
	_check("caps_allow refuses low stocks", not GiftLoopModel.caps_allow(10, 20, GiftLoopModel.MIN_DAYS_REMAINING - 0.1, 0, 0.9))
	_check("caps_allow allows the good case", GiftLoopModel.caps_allow(10, 20, 9.0, 0, 0.9, 0))


func _test_determinism_and_seasons() -> void:
	var a := _sim({"days": 40})
	var b := _sim({"days": 40})
	_check("same inputs, same run", JSON.stringify(a["summary"]) == JSON.stringify(b["summary"]) and JSON.stringify(a["rows"]) == JSON.stringify(b["rows"]))
	var jun := _sim({"month": 6})
	var dec := _sim({"month": 12})
	_check("December gifts far below June", float(dec["summary"]["gifts_per_day"]) < 0.1 * float(jun["summary"]["gifts_per_day"]))
	_check("December joins nothing", int(dec["summary"]["joins"]) == 0 and int(dec["summary"]["joins"]) <= int(jun["summary"]["joins"]))
	var wal := _sim({"site": "walton"})
	_check("Walton's flux gives almost no gifts", float(wal["summary"]["gifts_per_day"]) < 0.05 * float(jun["summary"]["gifts_per_day"]))


func _test_resources_add_up() -> void:
	var r := _sim({"days": 10})
	var s: Dictionary = r["summary"]
	var cost := GiftLoopModel.mean_gift_cost(GiftLoopModel.SOUP_SHARE)
	var g := float(s["gifts_per_day"])
	_check("kWh a day is gifts x the table", absf(float(s["kwh_per_day"]) - g * float(cost["kwh"])) < 1e-6)
	_check("litres a day is gifts x the table", absf(float(s["l_per_day"]) - g * float(cost["water_l"])) < 1e-6)
	_check("kg a day is gifts x the table", absf(float(s["kg_per_day"]) - g * float(cost["food_kg"])) < 1e-6)
	var more := _sim({"days": 10, "servers": 2, "p_stop": 0.5})
	_check("the server rate caps gifts (1 server: 40/h)", float(_sim({"days": 10, "p_stop": 0.5})["summary"]["gifts_per_day"]) <= GiftLoopModel.MU_PER_SERVER_H * 12.0 + 1e-6)
	_check("a second server serves more when asked for more", float(more["summary"]["gifts_per_day"]) > float(_sim({"days": 10, "p_stop": 0.5})["summary"]["gifts_per_day"]))


func _test_growth_and_strain() -> void:
	var well := _sim({"days": 56})
	var jw: Array = []
	var rows: Array = well["rows"]
	for wk in range(1, 4):
		var n := 0
		for d in range(wk * 7, wk * 7 + 7):
			n += int((rows[d] as Dictionary)["joins"])
		jw.append(n)
	_check("a well-run camp gains 1-3 people a week in weeks 2-4", jw.all(func(v): return v >= 1 and v <= 3), str(jw))
	_check("joiners are more load (crew grows, so does the demand)", int(well["summary"]["crew_end"]) > GiftLoopModel.CREW0)
	var unchecked := _sim({"days": 56, "uncapped": true, "follow_crew": false})
	var cd := int(unchecked["summary"]["collapse_day"])
	_check("unchecked growth outruns a StarShade-only site in 2-4 weeks", cd >= 14 and cd <= 28, str(cd))
	_check("a well-run camp does not collapse in June", int(well["summary"]["collapse_day"]) < 0)
	var plain := _sim({"days": 56, "gifts_on": false})
	_check("without gifts there is no collapse either", int(plain["summary"]["collapse_day"]) < 0)


func _test_mass_and_peak() -> void:
	for pair in [[3, 0], [9, 0], [12, 2], [25, 5]]:
		_check("peak rate at integers is NpcPeak's (%d, %d)" % [pair[0], pair[1]],
			is_equal_approx(GiftLoopModel.peak_rate_h(float(pair[0]), float(pair[1])), NpcPeak.rate_h(pair[0], pair[1])))
	var lo := GiftLoopModel.peak_rate_h(9.0, 0.0)
	var hi := GiftLoopModel.peak_rate_h(10.0, 0.0)
	_check("the rate in between is in between", GiftLoopModel.peak_rate_h(9.5, 0.0) > lo and GiftLoopModel.peak_rate_h(9.5, 0.0) < hi)
	_check("a low-morale crew never peaks", GiftLoopModel.expected_peakers(10.0, 0.0, NpcPeak.ELIGIBLE_MORALE - 0.05) == 0.0)
	_check("stopped passers-by add peakers", GiftLoopModel.expected_peakers(10.0, 1.0, 0.8) > GiftLoopModel.expected_peakers(10.0, 0.0, 0.8))
	_check("no peaker, no join", GiftLoopModel.join_chance(0.0, 1.0) == 0.0)


func _test_sun_and_sites() -> void:
	var b := GiftLoopModel.site("berlin")
	_check("June sun beats December at Berlin", GiftLoopModel.solar_kwh_day(b, 6) > 5.0 * GiftLoopModel.solar_kwh_day(b, 12))
	var shape := GiftLoopModel.solar_shape(52.5, 6)
	var sum := 0.0
	for v in shape:
		sum += v
	_check("the hourly sun shape sums to one", absf(sum - 1.0) < 1e-4)
	_check("no sun at 2 am, some at noon", shape[2] == 0.0 and shape[12] > 0.05)
	_check("Berlin's plaza is busy, Walton's track is not", GiftLoopModel.site_peak_per_h(b) > 50.0 * GiftLoopModel.site_peak_per_h(GiftLoopModel.site("walton")))
	_check("flux follows the day curve", GiftLoopModel.passing_per_h(b, 3.0) < 0.1 * GiftLoopModel.passing_per_h(b, 14.0))


func _test_sim_run() -> void:
	_check("an empty block is no station", GiftSimRun.from_data({}) == null and GiftSimRun.from_data(null) == null)
	var g := GiftSimRun.from_data({"site": "berlin", "join_base": 1.0})
	_check("night: closed", float(g.step({"t0": 3.0, "dt": 0.1, "month": 6, "hour": 3.0, "soc_frac": 0.8,
		"crew": 10, "days_remaining": 9.0, "morale": 0.8})["gifts"]) == 0.0)
	var o := g.step({"t0": 24.0 + 13.0, "dt": 0.1, "month": 6, "hour": 13.0, "soc_frac": 0.8,
		"crew": 10, "days_remaining": 9.0, "morale": 0.8})
	_check("afternoon: gifts, with the table's energy", float(o["gifts"]) > 0.5 and
		absf(float(o["kwh"]) - float(o["gifts"]) * float(g.cost["kwh"])) < 1e-9)
	_check("a flat bank closes it", float(g.step({"t0": 24.0 + 13.1, "dt": 0.1, "month": 6, "hour": 13.1,
		"soc_frac": 0.2, "crew": 10, "days_remaining": 9.0, "morale": 0.8})["gifts"]) == 0.0)
	_check("an empty water tank closes it", float(g.step({"t0": 24.0 + 13.2, "dt": 0.1, "month": 6, "hour": 13.2,
		"soc_frac": 0.8, "crew": 10, "days_remaining": 9.0, "morale": 0.8, "water_l": 0.0})["gifts"]) == 0.0)
	# Many steps of a full crew: it recruits, and respects the daily cap.
	var h := GiftSimRun.from_data({"join_base": 1.0, "beds": 40})
	var joins := 0
	for step_i in 400:
		var hr := 17.0 + float(step_i % 50) * 0.1
		var r := h.step({"t0": 24.0 * 3.0 + hr, "dt": 0.1, "month": 6, "hour": hr, "soc_frac": 0.8,
			"crew": 20, "days_remaining": 9.0, "morale": 0.8})
		joins += int(r["joins"])
	_check("a full crew at the hearth recruits", joins > 0)
	_check("one day's joins stay inside the daily cap", joins <= GiftLoopModel.JOINS_PER_DAY)
	var s := h.summary(1.0)
	_check("the summary carries the totals", int(s["joins"]) == joins and float(s["gifts"]) > 0.0)


func _test_guard() -> void:
	var ok := Guard.check_design({"nodes": [], "gifts": {"site": "berlin", "servers": 2, "join_base": 1.0}})
	_check("a valid gifts block passes the guard", ok.is_empty(), str(ok))
	_check("an unknown gifts key is refused", not Guard.check_design({"nodes": [], "gifts": {"url": "x"}}).is_empty())
	_check("an unknown site is refused", not Guard.check_design({"nodes": [], "gifts": {"site": "moon"}}).is_empty())
	_check("a text where a number goes is refused", not Guard.check_design({"nodes": [], "gifts": {"servers": "two"}}).is_empty())
	_check("a design with no gifts is as before", Guard.check_design({"nodes": []}).is_empty())
