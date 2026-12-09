extends SceneTree

## Solar storms (offline, F-048 slice 13): NOAA's G scale and the severity from Kp, the record's Kp curve and
## its scrub purity, clean and the JSON round trip at full precision, the grid-failure rule (G5 always, G4 by
## seed and stable, G3 never), the overlay laid over the real Kp, the hazards' identity, the famous table,
## the plan's sentences and watch, the real series' grid rule, the rates and the generator, the director's
## list. Needs --import first.
##   Godot --headless --path . --script core/space/solar_storm_selftest.gd

const EXPECTED_CHECKS := 91
const H0 := 17758000.0           # late 2026, absolute hours
const PNW := [48.42, -122.33]

var _n := 0
var _fails := 0


func _ck(name: String, cond: bool, detail: Variant = "") -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL: ", name, "  ", detail)


func _initialize() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	UnitsPref.reset_for_test(false)
	_test_scale()
	_test_curve()
	_test_clean()
	_test_blackout()
	_test_overlay()
	_test_hazards()
	_test_famous()
	_test_plan()
	_test_rates_and_generator()
	_test_director()
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("SOLAR STORM SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


func _rec(peak: float, sd: int = 7, extra: Dictionary = {}) -> Dictionary:
	var d := {"start_h": H0, "peak_kp": peak, "rise_h": 4.0, "hold_h": 8.0, "fall_h": 24.0, "seed": sd, "id": "t%d" % sd}
	d.merge(extra, true)
	return SolarStormEvent.clean(d)


func _test_scale() -> void:
	var cases := [[4.66, 0], [4.67, 1], [5.0, 1], [5.33, 1], [5.67, 2], [6.0, 2], [6.67, 3], [7.0, 3], [7.67, 4], [8.0, 4],
		[8.67, 4], [9.0, 5]]
	var ok := true
	for c: Array in cases:
		ok = ok and SolarStormEvent.g_level(float(c[0])) == int(c[1])
	_ck("G scale: Kp 5 = G1 ... 8 = G4, 9- still G4, 9 = G5", ok)
	_ck("G scale: NaN is none", SolarStormEvent.g_level(NAN) == 0)
	_ck("G scale: kp_of_g round trips", SolarStormEvent.kp_of_g(1) == 5.0 and SolarStormEvent.kp_of_g(5) == 9.0
		and SolarStormEvent.g_level(SolarStormEvent.kp_of_g(3)) == 3)
	_ck("severity: 0 below Kp 5 (4.67 too)", SolarStormEvent.severity_of_kp(4.0) == 0.0 and SolarStormEvent.severity_of_kp(4.67) < 0.005)
	_ck("severity: 1.0 at Kp 9 and above", SolarStormEvent.severity_of_kp(9.0) == 1.0 and SolarStormEvent.severity_of_kp(9.5) == 1.0)
	_ck("severity: Kp 5 is a storm", SolarStormEvent.severity_of_kp(5.0) > 0.005)
	var mono := true
	var prev := 0.0
	for i in 41:
		var sv := SolarStormEvent.severity_of_kp(4.0 + float(i) * 0.125)
		mono = mono and sv >= prev - 1e-9
		prev = sv
	_ck("severity: smooth and never falls as Kp rises", mono)
	var th := HazardCatalog.notify_threshold("geomagnetic_storm")
	_ck("notified from G3 (7-) and not below",
		SolarStormEvent.severity_of_kp(6.67) >= th and SolarStormEvent.severity_of_kp(6.33) < th, th)


func _test_curve() -> void:
	var ev := _rec(9.0)
	_ck("curve: nothing before it starts", SolarStormEvent.kp_at(ev, H0 - 1.0) == 0.0)
	_ck("curve: nothing at the very start", SolarStormEvent.kp_at(ev, H0) == 0.0)
	_ck("curve: the peak at the end of the rise and through the hold",
		is_equal_approx(SolarStormEvent.kp_at(ev, H0 + 4.0), 9.0) and is_equal_approx(SolarStormEvent.kp_at(ev, H0 + 9.0), 9.0)
		and is_equal_approx(SolarStormEvent.kp_at(ev, SolarStormEvent.peak_h(ev)), 9.0))
	var up := true
	var down := true
	var last := -1.0
	for i in 41:
		var k := SolarStormEvent.kp_at(ev, H0 + float(i) * 0.1)
		up = up and k >= last - 1e-9
		last = k
	last = 99.0
	for i in 61:
		var k2 := SolarStormEvent.kp_at(ev, H0 + 12.0 + float(i) * 0.4)
		down = down and k2 <= last + 1e-9
		last = k2
	_ck("curve: climbs and falls, never the other way", up and down)
	_ck("curve: back to nothing at its end", SolarStormEvent.kp_at(ev, SolarStormEvent.end_h(ev)) == 0.0
		and SolarStormEvent.kp_at(ev, SolarStormEvent.end_h(ev) + 5.0) == 0.0)
	_ck("curve: end is the three durations", is_equal_approx(SolarStormEvent.end_h(ev), H0 + 36.0))
	# Scrub purity: the same instants in another order give the same Kp.
	var ts := [H0 + 3.0, H0 + 30.0, H0 + 9.0, H0 + 1.0, H0 + 20.0]
	var fwd: Array = []
	for t: float in ts:
		fwd.append(SolarStormEvent.kp_at(ev, t))
	var rev: Array = []
	var ts2 := ts.duplicate()
	ts2.reverse()
	for t: float in ts2:
		rev.append(SolarStormEvent.kp_at(ev, t))
	rev.reverse()
	_ck("curve: a pure function of the clock (scrub back gives the same)", fwd == rev)
	_ck("curve: NaN is nothing", SolarStormEvent.kp_at(ev, NAN) == 0.0 and SolarStormEvent.kp_at({}, H0) == 0.0)


func _test_clean() -> void:
	var ev := _rec(9.0, 11, {"start_h": 17758000.123456789})
	var back: Variant = JSON.parse_string(JSON.stringify(ev, "\t", true, true))
	var again := SolarStormEvent.clean(back)
	_ck("clean: a JSON round trip keeps every number at full precision",
		again == ev and float(again["start_h"]) == 17758000.123456789, [again.get("start_h"), ev.get("start_h")])
	_ck("clean: NaN or missing start is refused", SolarStormEvent.clean({"start_h": NAN, "peak_kp": 8.0}).is_empty()
		and SolarStormEvent.clean({"peak_kp": 8.0}).is_empty() and SolarStormEvent.clean("x").is_empty())
	_ck("clean: a missing peak is refused", SolarStormEvent.clean({"start_h": H0}).is_empty())
	var c := SolarStormEvent.clean({"start_h": H0, "peak_kp": 99.0, "rise_h": -4.0, "hold_h": 9999.0, "fall_h": 0.0, "source": "x"})
	_ck("clean: numbers are clamped and the source is known",
		float(c["peak_kp"]) == 9.5 and float(c["rise_h"]) == 0.5 and float(c["hold_h"]) == 72.0 and float(c["fall_h"]) == 1.0
		and str(c["source"]) == "directed")
	_ck("clean: a peak under Kp 5 is lifted to a storm", float(SolarStormEvent.clean({"start_h": H0, "peak_kp": 2.0})["peak_kp"]) == 5.0)
	var list: Array = []
	for i in 40:
		list.append(_rec(8.0, i + 1))
	list.append(_rec(8.0, 3))
	_ck("clean_list: capped, and no id twice", SolarStormEvent.clean_list(list).size() == SolarStormEvent.MAX)
	var kept := SolarStormEvent.clean({"start_h": H0, "peak_kp": 9.0, "seed": 4, "blackout": {"on": true, "from_h": H0 + 5.0, "to_h": H0 + 14.0}})
	_ck("clean: a record's own failure is kept", SolarStormEvent.blackout_window(kept) == [H0 + 5.0, H0 + 14.0])
	var off := SolarStormEvent.clean({"start_h": H0, "peak_kp": 9.0, "seed": 4, "blackout": {"on": false}})
	_ck("clean: and so is a record that says the grid holds", SolarStormEvent.blackout_window(off).is_empty())
	_ck("world path: the file kind exists", not WorldPaths.site_file("solar_storms", 48.42, -122.33).is_empty())


func _test_blackout() -> void:
	var g5 := _rec(9.0, 5)
	var w := SolarStormEvent.blackout_window(g5)
	_ck("blackout: a G5 always fails the grid", not w.is_empty())
	var peak := SolarStormEvent.peak_h(g5)
	_ck("blackout: from the peak to two hours after it", float(w[0]) >= peak and float(w[0]) <= peak + 2.0, w)
	var dur := float(w[1]) - float(w[0])
	_ck("blackout: lasting 6 to 30 hours", dur >= 6.0 and dur <= 30.0, dur)
	var all5 := true
	for sd in 100:
		all5 = all5 and not SolarStormEvent.blackout_window(_rec(9.0, sd + 1)).is_empty()
	_ck("blackout: every G5 of 100 seeds", all5)
	var none3 := true
	for sd in 100:
		none3 = none3 and SolarStormEvent.blackout_window(_rec(7.0, sd + 1)).is_empty() and SolarStormEvent.blackout_window(_rec(6.7, sd + 1)).is_empty()
	_ck("blackout: a G3 never", none3)
	var on4 := 0
	var stable := true
	for sd in 400:
		var a := SolarStormEvent.blackout_window(_rec(8.2, sd + 1))
		var b := SolarStormEvent.blackout_window(_rec(8.2, sd + 1))
		stable = stable and a == b
		if not a.is_empty():
			on4 += 1
	var share := float(on4) / 400.0
	_ck("blackout: a G4 sometimes, near the estimate's 0.3", share > 0.2 and share < 0.4, share)
	_ck("blackout: and the same seed always gives the same answer", stable)
	var mid := (float(w[0]) + float(w[1])) * 0.5
	_ck("grid: down in the middle of the window, up before and after",
		SolarStormEvent.blackout_sev(g5, mid) == 1.0 and SolarStormEvent.blackout_sev(g5, float(w[0]) - 0.5) == 0.0
		and SolarStormEvent.blackout_sev(g5, float(w[1]) + 0.5) == 0.0)
	var r1 := SolarStormEvent.blackout_sev(g5, float(w[0]) + 0.05)
	_ck("grid: it goes over minutes, not at one instant", r1 > 0.0 and r1 < 1.0, [r1, w])
	_ck("grid: a G3 record has no failure to read", SolarStormEvent.blackout_sev(_rec(7.0), H0 + 10.0) == 0.0)


func _test_overlay() -> void:
	SolarStormOverlay.clear()
	_ck("overlay: idle with nothing in it", SolarStormOverlay.idle() and SolarStormOverlay.kp_at(1.0e9) == 0.0)
	var sw := SpaceWeatherService.new()
	sw.offline_for_test = true
	var u := 1.8e9
	sw._swpc = [[u - 100.0, 6.0, "observed"]]
	var real := sw.kp_at(u)
	_ck("overlay: with none the real value comes back as it was",
		float(real["kp"]) == 6.0 and str(real["source"]) == "observed")
	var ev := _rec(8.0, 3)
	var u0 := u - 6.0 * 3600.0
	SolarStormOverlay.set_entries([{"ev": ev, "unix0": u0}])
	_ck("overlay: no longer idle", not SolarStormOverlay.idle() and SolarStormOverlay.count() == 1)
	var top := sw.kp_at(u)
	_ck("overlay: a stronger storm wins, and says so", str(top["source"]) == "event" and float(top["kp"]) > 6.0, top)
	_ck("overlay: asking for the real series alone ignores it", str(sw.kp_at(u, false)["source"]) == "observed")
	var weak := _rec(5.0, 4)
	SolarStormOverlay.set_entries([{"ev": weak, "unix0": u0}])
	_ck("overlay: a weaker one leaves the real Kp alone", str(sw.kp_at(u)["source"]) == "observed" and float(sw.kp_at(u)["kp"]) == 6.0)
	SolarStormOverlay.set_entries([{"ev": ev, "unix0": u0}, {"ev": weak, "unix0": u0}])
	_ck("overlay: the strongest of several", is_equal_approx(SolarStormOverlay.kp_at(u0 + 5.0 * 3600.0), 8.0))
	var r0 := SolarStormOverlay.rev
	SolarStormOverlay.set_entries([{"ev": ev, "unix0": u0}, {"ev": weak, "unix0": u0}])
	_ck("overlay: the same list again moves nothing", SolarStormOverlay.rev == r0)
	SolarStormOverlay.clear()
	_ck("overlay: cleared, the real value is back bit for bit", sw.kp_at(u) == real)
	sw.free()


func _test_hazards() -> void:
	var blank := HazardState.blank()
	for id: String in ["geomagnetic_storm", "blackout"]:
		var st := HazardEvaluators.state_for(id, 0.8, "weather")
		var same := true
		for k: String in blank.keys():
			if ["id", "label", "severity", "source", "take_cover"].has(k):
				continue
			same = same and str(st[k]) == str(blank[k])
		_ck("hazard: %s changes nothing but its own name and severity" % id, same and str(st["id"]) == id and is_equal_approx(float(st["severity"]), 0.8))
		_ck("hazard: %s is simulated, and nothing at 0" % id, HazardCatalog.is_simulated(id) and not HazardState.is_active(HazardEvaluators.state_for(id, 0.0)))
	var one := HazardEvaluators.state_for("geomagnetic_storm", 0.6, "event")
	_ck("hazard: next to nothing it is itself", is_equal_approx(float(HazardState.combine(blank, one)["severity"]), 0.6)
		and not HazardState.is_active(HazardState.combine(blank, blank)))
	_ck("eval: no Kp, no storm", HazardEvaluators.evaluate_geomagnetic_storm({}) == 0.0)
	_ck("eval: an assumed Kp never makes one",
		HazardEvaluators.evaluate_geomagnetic_storm({"kp": 9.0, "kp_source": "assumed"}) == 0.0)
	_ck("eval: a measured Kp 9 is the top of the scale",
		HazardEvaluators.evaluate_geomagnetic_storm({"kp": 9.0, "kp_source": "archive"}) == 1.0
		and HazardEvaluators.evaluate_geomagnetic_storm({"kp": 9.0, "kp_source": "event"}) == 1.0)
	_ck("eval: a quiet Kp is nothing", HazardEvaluators.evaluate_geomagnetic_storm({"kp": 3.0, "kp_source": "observed"}) == 0.0)
	_ck("eval: the grid is the sample's grid_down, clamped, NaN safe",
		HazardEvaluators.evaluate_blackout({"grid_down": 0.7}) == 0.7 and HazardEvaluators.evaluate_blackout({"grid_down": 3.0}) == 1.0
		and HazardEvaluators.evaluate_blackout({"grid_down": NAN}) == 0.0 and HazardEvaluators.evaluate_blackout({}) == 0.0)
	var consts: Dictionary = (load("res://core/weather/extreme_weather_director.gd") as GDScript).get_script_constant_map()
	var ns: Array = consts.get("NO_SYNTHESIS", [])
	_ck("catalog: both are never synthesised by the climatology layer", ns.has("geomagnetic_storm") and ns.has("blackout"), ns)
	var prof := HazardRiskProfile.from_climatology({})
	_ck("risk profile: a solar storm is derived like the grid", str((prof["geomagnetic_storm"] as Dictionary)["level"]) == HazardCatalog.RISK_MODERATE)


func _test_famous() -> void:
	var all_ok := true
	for k: String in SolarStormFamous.keys():
		var row := SolarStormFamous.get_row(k)
		var rec := SolarStormFamous.record(row, H0, "replay")
		all_ok = all_ok and not row.is_empty() and not rec.is_empty() and str(rec["label"]) == str(row["name"])
	_ck("famous: five storms, each makes a clean record", SolarStormFamous.keys().size() == 5 and all_ok)
	_ck("famous: the older ones are hand records and say they are estimates",
		not bool(SolarStormFamous.get_row("carrington_1859")["archive"]) and not bool(SolarStormFamous.get_row("railroad_1921")["archive"])
		and str(SolarStormFamous.get_row("carrington_1859")["source"]).contains("ESTIMATE")
		and str(SolarStormFamous.get_row("railroad_1921")["source"]).contains("ESTIMATE"))
	_ck("famous: 1859 is beyond the scale", float(SolarStormFamous.record(SolarStormFamous.get_row("carrington_1859"), H0, "directed")["peak_kp"]) == 9.5
		and SolarStormPlan.kp_text(9.5) == "beyond the Kp scale")
	var clk := CelestialClock.new()
	clk.longitude = -122.33
	var gan := SolarStormFamous.start_h(SolarStormFamous.get_row("gannon_2024"), clk)
	var dd: Dictionary = clk.abs_hours_to_date(gan)
	_ck("famous: Gannon starts on 10 May 2024 by the site clock", int(dd["year"]) == 2024 and int(dd["month"]) == 5 and int(dd["day"]) == 10, dd)
	var qb := SolarStormFamous.record(SolarStormFamous.get_row("quebec_1989"), H0, "directed")
	var qw := SolarStormEvent.blackout_window(qb)
	_ck("famous: Quebec's grid is down 9 hours", not qw.is_empty() and is_equal_approx(float(qw[1]) - float(qw[0]), 9.0))
	var hw := SolarStormEvent.blackout_window(SolarStormFamous.record(SolarStormFamous.get_row("halloween_2003"), H0, "directed"))
	_ck("famous: Malmo's hour in 2003", not hw.is_empty() and is_equal_approx(float(hw[1]) - float(hw[0]), 1.0))
	var ga := SolarStormFamous.record(SolarStormFamous.get_row("gannon_2024"), H0, "directed")
	_ck("famous: Gannon is a G5 and the rule fails the grid for it", SolarStormEvent.g_level(float(ga["peak_kp"])) == 5 and not SolarStormEvent.blackout_window(ga).is_empty())


func _test_plan() -> void:
	var ev := SolarStormPlan.make({"g": 5, "in_h": 2.0, "hours": 36.0, "now_h": H0})
	_ck("plan: a G5 arriving in 2 h", is_equal_approx(SolarStormEvent.start_h(ev), H0 + 2.0) and float(ev["peak_kp"]) == 9.0)
	_ck("plan: its hours add up", is_equal_approx(SolarStormEvent.end_h(ev) - SolarStormEvent.start_h(ev), 36.0))
	_ck("plan: a G5 fails the grid, a G3 does not",
		not SolarStormEvent.blackout_window(ev).is_empty() and SolarStormEvent.blackout_window(SolarStormPlan.make({"g": 3, "now_h": H0})).is_empty())
	var words := SolarStormPlan.words(ev)
	_ck("plan: the sentence says the Kp, the G and the grid", words.contains("Kp 9") and words.contains("G5") and words.contains("grid"), words)
	_ck("plan: and a G3 says the grid holds", SolarStormPlan.words(SolarStormPlan.make({"g": 3, "now_h": H0})).contains("holds"))
	var b := SolarStormPlan.band(ev)
	_ck("band: from the first G1 hour to the grid back, round the peak",
		float(b["first_h"]) >= SolarStormEvent.start_h(ev) and float(b["peak_h"]) > float(b["first_h"]) and float(b["last_h"]) > float(b["peak_h"]))
	var wt := SolarStormPlan.watch(ev)
	var sc := float(wt["time_scale"])
	_ck("watch: from before it to after the grid is back",
		float(wt["start_h"]) < SolarStormEvent.start_h(ev) and float(wt["end_h"]) >= float(b["last_h"]))
	_ck("watch: a minute on screen, inside the clock's speeds",
		sc >= StormPlan.WATCH_MIN_SCALE and sc <= StormPlan.WATCH_MAX_SCALE
		and is_equal_approx((float(wt["end_h"]) - float(wt["start_h"])) / sc, SolarStormPlan.WATCH_SECONDS), sc)
	_ck("watch: nothing to watch for nothing", SolarStormPlan.watch({}).is_empty())
	_ck("kp text: whole and in thirds", SolarStormPlan.kp_text(7.0) == "Kp 7" and SolarStormPlan.kp_text(6.67) == "Kp 6.7")
	_ck("source words", SolarStormPlan.source_word("event") == "your storm" and SolarStormPlan.source_word("assumed") == "assumed quiet")


func _site() -> Dictionary:
	return {"lat": PNW[0], "lon": PNW[1], "xz": Vector2.ZERO}


func _test_rates_and_generator() -> void:
	var rates := StormRates.rates(PNW[0], PNW[1], {})
	var r: Dictionary = rates["solar_storm"]
	_ck("rates: known at every place, from the scales", bool(r["known"]) and str(r["source"]) == "scales" and float(r["per_year"]) > 3.0 and float(r["per_year"]) < 4.5, r.get("per_year"))
	_ck("rates: the same in Townsville", is_equal_approx(float(StormRates.rates(-19.26, 146.82, {})["solar_storm"]["per_year"]), float(r["per_year"])))
	_ck("rates: uniform through the year", is_equal_approx(float((r["months"] as Array)[0]), 1.0 / 12.0))
	_ck("rates: G5 is 4 of the 60 G4+ days", is_equal_approx(float(r["g5_share"]), 4.0 / 60.0))
	var clock := CelestialClock.new()
	clock.longitude = PNW[1]
	var opts := {"seed": 1, "times": 50.0, "clock": clock, "kinds": ["solar_storm"], "room": {"solar": 100000}}
	var plan := StormGenerator.plan(_site(), rates, H0, 25.0, opts)
	var evs: Array = plan["events"]
	_ck("generator: thousands of them at 50x over 25 years", evs.size() > 3000, evs.size())
	var g5 := 0
	var good := true
	var labelled := true
	for e: Dictionary in evs:
		var rec: Dictionary = e["record"]
		good = good and str(e["type"]) == "solar" and str(rec["source"]) == "generated" and SolarStormEvent.g_level(float(rec["peak_kp"])) >= 4
		labelled = labelled and str(rec["label"]).begins_with("Solar storm, ")
		if SolarStormEvent.g_level(float(rec["peak_kp"])) == 5:
			g5 += 1
	_ck("generator: all generated, G4 or more, and labelled 'Solar storm, Month Year'", good and labelled, (evs[0] as Dictionary)["record"]["label"] if not evs.is_empty() else "")
	var share := float(g5) / float(maxi(evs.size(), 1))
	_ck("generator: the G5 share is the scales'", share > 0.04 and share < 0.10, share)
	var plan1 := StormGenerator.plan(_site(), rates, H0, 1.0, {"seed": 1, "times": 1.0, "clock": clock, "kinds": ["solar_storm"]})
	var plan2 := StormGenerator.plan(_site(), rates, H0, 1.0, {"seed": 1, "times": 1.0, "clock": clock, "kinds": ["solar_storm"]})
	_ck("generator: stable for one seed", JSON.stringify(plan1["events"]) == JSON.stringify(plan2["events"]))
	var capped := StormGenerator.plan(_site(), rates, H0, 25.0, {"seed": 1, "times": 50.0, "clock": clock, "kinds": ["solar_storm"]})
	_ck("generator: room defaults to the list's cap", (capped["events"] as Array).size() == SolarStormEvent.MAX and int(capped["left_out"]) > 0)
	var inwin := true
	for e: Dictionary in evs:
		inwin = inwin and float(e["at_h"]) >= H0 and float(e["at_h"]) < H0 + 25.0 * StormGenerator.HOURS_PER_YEAR
	_ck("generator: all inside the span asked for", inwin)


func _test_director() -> void:
	var xw: Node = load("res://core/weather/extreme_weather_director.gd").new()
	root.add_child(xw)
	xw.call("set_solar_storms", [])
	var a: Dictionary = xw.call("add_solar_storm", SolarStormPlan.make({"g": 5, "in_h": 3.0, "now_h": H0}))
	_ck("director: a storm is added and kept", not a.is_empty() and (xw.call("solar_storms") as Array).size() == 1)
	_ck("director: the player may hold only a few of their own", _fill_own(xw))
	var room: Dictionary = xw.call("generated_room")
	_ck("director: the room for made ones is the cap less the player's", int(room["solar"]) == SolarStormEvent.MAX - SolarStormEvent.MAX_OWN, room)
	var gen := SolarStormPlan.make({"g": 4, "in_h": 50.0, "now_h": H0, "source": "generated", "label": "Made", "seed": 9})
	var res: Dictionary = xw.call("add_generated", [{"type": "solar", "record": gen, "at_h": H0 + 50.0}])
	_ck("director: a made one is added beside them", int(res["solar"]) == 1 and (xw.call("solar_storms") as Array).size() == SolarStormEvent.MAX_OWN + 1, res)
	_ck("director: clearing takes the made one and only it", int(xw.call("clear_generated")) == 1
		and (xw.call("solar_storms") as Array).size() == SolarStormEvent.MAX_OWN)
	var id := str(a["id"])
	_ck("director: remove", bool(xw.call("remove_solar_storm", id)) and not bool(xw.call("remove_solar_storm", id)))
	xw.call("set_solar_storms", [])
	_ck("director: the grid is up with nothing wrong", float(xw.call("grid_down_at", H0)) == 0.0 and float(xw.call("grid_power_pushed")) == 1.0)
	xw.queue_free()


func _fill_own(xw: Node) -> bool:
	for i in 12:
		xw.call("add_solar_storm", SolarStormPlan.make({"g": 3, "in_h": 100.0 + float(i) * 70.0, "now_h": H0, "seed": 100 + i}))
	return (xw.call("solar_storms") as Array).size() == SolarStormEvent.MAX_OWN
