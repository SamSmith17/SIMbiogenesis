extends SceneTree

## EnduranceGrade (F-053 phase 3a, the cabin-air contract): the piecewise
## formula on hand cases, indefinite, a bad week that empties a tank, an
## imports-only site, energy import allowed vs not, drawdown excluded, the
## supply classes, well recharge and the high-score record. Pure, offline.
## Run `--import` first (a new class_name):
##   Godot --headless --path . --script system_graph/endurance_grade_selftest.gd
## Carries EXPECTED_CHECKS (a runtime error aborts a test function while the
## suite still prints PASS).

const EXPECTED_CHECKS := 67

var _checks := 0
var _fails := 0


func _initialize() -> void:
	_test_channel_days()
	_test_compute()
	_test_energy_import()
	_test_drawdown()
	_test_bad_week()
	_test_classes()
	_test_recharge()
	_test_records()
	_test_text()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: check count drifted — expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _fails == 0:
		print("ENDURANCE GRADE SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("ENDURANCE GRADE SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(0 if _fails == 0 else 1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("  FAIL: %s  %s" % [label, detail])


func _near(a: float, b: float, tol: float = 1e-9) -> bool:
	return absf(a - b) <= tol


func _test_channel_days() -> void:
	# demand 10/d, renewable 8/d mean, 2/d in the bad week, stock 100.
	# net_bad 8 -> S7 = 100 - 56 = 44 > 0; net_mean 2 -> 7 + 44 / 2 = 29 days.
	var a := EnduranceGrade.channel_days(10.0, 8.0, 2.0, 100.0)
	_check("hand case: 7 + S7 / net_mean = 29 d", _near(float(a["days"]), 29.0), str(a))
	# Stock 40: S7 = 40 - 56 < 0 -> 40 / 8 = 5 days (the bad week empties it).
	var b := EnduranceGrade.channel_days(10.0, 8.0, 2.0, 40.0)
	_check("hand case: the bad week empties it, S / net_bad = 5 d", _near(float(b["days"]), 5.0))
	# Renewable covers the mean, not the bad week: survives it -> indefinite.
	var c := EnduranceGrade.channel_days(10.0, 12.0, 3.0, 100.0)
	_check("survives the bad week and the mean is covered -> indefinite", bool(c["indefinite"]) and float(c["days"]) == INF)
	var d := EnduranceGrade.channel_days(10.0, 12.0, 3.0, 20.0)
	_check("mean covered but the bad week is not -> finite", _near(float(d["days"]), 20.0 / 7.0))
	var e := EnduranceGrade.channel_days(10.0, 10.0, 10.0, 0.0)
	_check("renewable = demand with no stock -> indefinite", bool(e["indefinite"]))
	var f := EnduranceGrade.channel_days(10.0, 0.0, 0.0, 0.0)
	_check("nothing at all -> 0 days", _near(float(f["days"]), 0.0) and not bool(f["indefinite"]))
	_check("exactly 7 days of stock in the bad week", _near(float(EnduranceGrade.channel_days(10.0, 0.0, 0.0, 70.0)["days"]), 7.0))


func _test_compute() -> void:
	var r := EnduranceGrade.compute(
		{"water": {"demand": 50.0}, "food": 1.5},
		{"water": 400.0, "food": 30.0},
		{"water": {"renewable": 60.0, "mix": {"steady": 1.0}}, "food": {"renewable": 0.0}},
		{"sun_frac": 0.3, "rain_frac": 0.0, "wind_frac": 0.3}, {"occupants": 2})
	_check("water on steady supply is indefinite", bool((r["per_channel"] as Dictionary)["water"]["indefinite"]))
	_check("imports-only food: endurance = stock / demand", _near(float(r["days"]), 30.0 / 1.5), str(r["days"]))
	_check("the limiting channel", str(r["limiting_channel"]) == "food")
	_check("person-days = days x occupants", _near(float(r["person_days"]), 40.0))
	_check("an archive bad week is not est", not bool(r["est"]))
	var all_renew := EnduranceGrade.compute({"water": 50.0}, {"water": 1000.0},
		{"water": {"renewable": 80.0, "mix": {"rain": 1.0}}}, {"rain_frac": 0.5})
	_check("renewable over demand through the bad week -> indefinite", bool(all_renew["indefinite"]))
	_check("indefinite is a flag with INF days, no limiting channel",
		float(all_renew["days"]) == INF and str(all_renew["limiting_channel"]) == "")
	var empty := EnduranceGrade.compute({}, {}, {}, {})
	_check("no demand anywhere -> indefinite, est (no bad week given)", bool(empty["indefinite"]) and bool(empty["est"]))
	var zero_dem := EnduranceGrade.compute({"water": 0.0, "food": 2.0}, {"food": 4.0}, {}, {})
	_check("a channel with no demand never limits", str(zero_dem["limiting_channel"]) == "food"
		and not (zero_dem["per_channel"] as Dictionary).has("water"))
	var at := EnduranceGrade.compute({"atmosphere.co2@s1": 2.0, "atmosphere.o2@s1": 1.0},
		{"atmosphere.co2@s1": 1.0, "atmosphere.o2@s1": 10.0}, {}, {})
	_check("seal sub-channels report the base name", str(at["limiting_channel"]) == "atmosphere"
		and str(at["limiting_key"]) == "atmosphere.co2@s1")


func _test_energy_import() -> void:
	var ch := {"energy": 10.0}
	var st := {"energy": 20.0}
	var sup := {"energy": {"renewable": 4.0, "reliance": 8.0, "mix": {"sun": 1.0}}}
	var bw := {"sun_frac": 0.5}
	var no := EnduranceGrade.compute(ch, st, sup, bw)
	# Grid removed: net_bad = 10 - 2 = 8, S7 < 0 -> 20 / 8.
	_check("grid not allowed: reliance removed", _near(float(no["days"]), 2.5))
	_check("grid not allowed: it is listed as excluded",
		_near(float((no["per_channel"] as Dictionary)["energy"]["excluded"]), 8.0))
	var yes := EnduranceGrade.compute(ch, st, sup, bw, {"energy_import_allowed": true})
	# Grid allowed, weather-free: bad 2 + 8 = 10 = demand -> indefinite.
	_check("grid allowed (energetically open): indefinite", bool(yes["indefinite"]))
	var other := EnduranceGrade.compute({"water": 10.0}, {"water": 20.0},
		{"water": {"renewable": 0.0, "reliance": 50.0}}, bw, {"energy_import_allowed": true})
	_check("energy import never opens water", _near(float(other["days"]), 2.0))


func _test_drawdown() -> void:
	var r := EnduranceGrade.compute({"water": 100.0}, {"water": 200.0},
		{"water": {"renewable": 60.0, "drawdown": 90.0, "mix": {"steady": 1.0}}}, {})
	# Only the 60 renewable counts: net 40 a day, S7 = 200 - 280 < 0 -> 5 d.
	_check("drawdown is never available", _near(float(r["days"]), 5.0), str(r["days"]))
	_check("drawdown listed as excluded", _near(float((r["per_channel"] as Dictionary)["water"]["excluded"]), 90.0))


func _test_bad_week() -> void:
	var bw := {"sun_frac": 0.2, "rain_frac": 0.0, "wind_frac": 0.5}
	_check("sun mix", _near(EnduranceGrade.bad_week_frac({"sun": 1.0}, bw), 0.2))
	_check("steady is weather-free", _near(EnduranceGrade.bad_week_frac({"steady": 3.0}, bw), 1.0))
	_check("weighted mix", _near(EnduranceGrade.bad_week_frac({"sun": 1.0, "wind": 1.0, "steady": 2.0}, bw), (0.2 + 0.5 + 2.0) / 4.0))
	_check("an empty mix keeps everything", _near(EnduranceGrade.bad_week_frac({}, bw), 1.0))
	# A rain-fed tank: the dry week drains it before day 7.
	var r := EnduranceGrade.compute({"water": 50.0}, {"water": 200.0},
		{"water": {"renewable": 60.0, "mix": {"rain": 1.0}}}, {"rain_frac": 0.0})
	_check("a dry week empties a rain-fed tank in 4 days", _near(float(r["days"]), 4.0))
	var est := EnduranceGrade.compute({"water": 50.0}, {"water": 200.0},
		{"water": {"renewable": 60.0}}, {})
	_check("no archive: the est fallback, marked est", bool(est["est"])
		and _near(float(est["per_channel"]["water"]["bad_frac"]), float(EnduranceGrade.BAD_WEEK_EST["rain_frac"])))


func _test_classes() -> void:
	_check("rain catchment is renewable", EnduranceGrade.supply_class_of({"type": "catchment", "specs": {}}) == "renewable")
	_check("sun / wind PBI is renewable", EnduranceGrade.supply_class_of({"type": "pbi", "specs": {}}) == "renewable")
	_check("a bed is renewable", EnduranceGrade.supply_class_of({"type": "plant", "specs": {}}) == "renewable")
	_check("grid is reliance", EnduranceGrade.supply_class_of({"type": "processor",
		"specs": {"name": "Grid Import", "counts_as_import": true, "import_kind": "electric"}}) == "reliance")
	_check("a material import is reliance", EnduranceGrade.supply_class_of({"type": "processor",
		"specs": {"material_import": true}}) == "reliance")
	_check("an unlimited tank is reliance", EnduranceGrade.supply_class_of({"type": "resource",
		"specs": {"allow_negative": true}}) == "reliance")
	_check("a mined store is drawdown", EnduranceGrade.supply_class_of({"type": "resource", "specs": {"mined": true}}) == "drawdown")
	_check("a plain tank is internal", EnduranceGrade.supply_class_of({"type": "resource", "specs": {}}) == "internal")
	var well := {"type": "processor", "specs": {"name": "Well Pump 2", "inputs": [],
		"outputs": [{"kind": "water", "rate": 150.0}]}}
	_check("a well (copy-numbered) is a well, renewable up to recharge",
		EnduranceGrade.is_well(well) and EnduranceGrade.supply_class_of(well) == "renewable")
	_check("a transfer pump with an input is not a well", not EnduranceGrade.is_well({"type": "processor",
		"specs": {"name": "Pump", "inputs": [{"kind": "water", "rate": 10.0}], "outputs": [{"kind": "water", "rate": 10.0}]}}))
	_check("an atmospheric water generator is not a well", not EnduranceGrade.is_well({"type": "processor",
		"specs": {"name": "AWG", "air": "condense", "inputs": [], "outputs": [{"kind": "water", "rate": 1.0}]}}))
	_check("a user override wins", EnduranceGrade.supply_class_of({"type": "processor",
		"specs": {"counts_as_import": true, "supply_class": "renewable"}}) == "renewable")
	_check("a recycler is internal", EnduranceGrade.supply_class_of({"type": "processor",
		"specs": {"inputs": [{"kind": "greywater", "rate": 1.0}], "outputs": [{"kind": "water", "rate": 0.9}]}}) == "internal")


func _test_recharge() -> void:
	_check("aridity classes", EnduranceGrade.aridity_class(0.03) == "hyper_arid" and EnduranceGrade.aridity_class(0.1) == "arid"
		and EnduranceGrade.aridity_class(0.3) == "semi_arid" and EnduranceGrade.aridity_class(0.6) == "dry_subhumid"
		and EnduranceGrade.aridity_class(1.2) == "humid")
	# 10,000 m2 x 300 mm x 3 % / 8766 h = 10.267 L/h.
	var r := EnduranceGrade.default_recharge_lph(10000.0, 300.0, "semi_arid")
	_check("SoI area x precip x fraction / 8766", _near(r, 10000.0 * 300.0 * 0.03 / 8766.0), "%.4f" % r)
	_check("an aridity index picks its class", _near(EnduranceGrade.default_recharge_lph(10000.0, 300.0, 0.3), r))
	_check("arid zones recharge 0.1-5 % (Scanlon 2006)", EnduranceGrade.recharge_fraction("hyper_arid") >= 0.001
		and EnduranceGrade.recharge_fraction("semi_arid") <= 0.05)
	var s := EnduranceGrade.well_split(150.0, 10.0)
	_check("over recharge: the excess is drawdown", _near(float(s["renewable"]), 10.0) and _near(float(s["drawdown"]), 140.0))
	var u := EnduranceGrade.well_split(5.0, 10.0)
	_check("under recharge: all renewable", _near(float(u["renewable"]), 5.0) and float(u["drawdown"]) == 0.0)


## F-053 3b: the words (EnduranceText). The English source is the key, so these
## pin both the sentences and the rule that an old record is a dash, never 0.
func _test_text() -> void:
	# days_str keeps one decimal under 10 days and rounds to whole days from 10.
	var fin := {"endurance_indefinite": false, "endurance_days": 4.5, "endurance_limiting": "water", "endurance_est": true}
	_check("headline: finite days", EnduranceText.headline(fin) == "Runs 4.5 days on its own flows", EnduranceText.headline(fin))
	_check("headline: whole days from 10", EnduranceText.headline({"endurance_indefinite": false, "endurance_days": 36.4})
		== "Runs 36 days on its own flows")
	_check("headline: indefinite", EnduranceText.headline({"endurance_indefinite": true,
		"endurance": {"per_channel": {"water": {"days": INF}}}}) == "Runs indefinitely on its own flows")
	_check("headline: nothing to feed reads a dash, not indefinite", EnduranceText.headline({"endurance_indefinite": true,
		"endurance": {"per_channel": {}}}) == EnduranceText.DASH)
	_check("headline: no grade at all reads a dash", EnduranceText.headline({}) == EnduranceText.DASH
		and EnduranceText.headline({"score": 3.0}) == EnduranceText.DASH)
	_check("the limit and the est tag", EnduranceText.limiting_text(fin) == "Limited by water" and EnduranceText.est_tag(fin) == "est"
		and EnduranceText.est_tag({"endurance_indefinite": false}) == "")
	_check("summary joins the three", EnduranceText.summary(fin) == "Runs 4.5 days on its own flows · Limited by water (est)",
		EnduranceText.summary(fin))
	_check("an old stored record is a dash, a finite one days, an indefinite one 'indefinite'",
		EnduranceText.record_text({"score": 100.0}) == EnduranceText.DASH
		and EnduranceText.record_text({"endurance_indefinite": false, "endurance_days": 4.5}) == "4.5 days"
		and EnduranceText.record_text({"endurance_indefinite": true}) == "indefinite")
	_check("a board with no entry says a dash (HighScoreStore.best_entry of an unknown challenge)",
		EnduranceText.record_line(HighScoreStore.best_entry(48.4321, -122.1234, "no_such_challenge_xyz")) == "Endurance " + EnduranceText.DASH)
	_check("the air channel is called air", EnduranceText.channel_name("atmosphere") == "air")
	var wl := EnduranceText.well_lines({"output": 30.0, "recharge": 20.0, "drawdown": 10.0}, true)
	_check("well lines: drawdown named when output exceeds recharge", wl.size() == 3 and str(wl[2]).begins_with("Drawdown 10.0 L/h"), str(wl))
	_check("well lines: no known recharge says so", str(EnduranceText.well_lines({"output": 30.0}, false)[1]).begins_with("Site recharge unknown"))
	var sl := EnduranceText.seal_lines({"o2_pct": 20.1, "o2_floor_pct": 19.5, "co2_ppm": 800.0, "co2_ceiling_ppm": 5000.0,
		"rh_pct": 55.0, "leak_pct_day": 0.03, "endurance_days": 4.2})
	_check("seal lines: O2, CO2, RH, leak and the air's days", sl.size() == 5 and str(sl[4]) == "Air lasts 4.2 days", str(sl))
	_check("seal lines: no grade is a dash", str(EnduranceText.seal_lines({"endurance_days": -1.0}).back()) == "Air lasts " + EnduranceText.DASH)


func _test_records() -> void:
	_check("old metrics: no record fields", EnduranceGrade.record_fields({"score": 3.0}).is_empty())
	var ind := EnduranceGrade.record_fields({"endurance_indefinite": true, "endurance_days": INF})
	_check("indefinite records the flag, never INF", bool(ind["endurance_indefinite"]) and not ind.has("endurance_days"))
	_check("JSON round trip of an indefinite record", JSON.parse_string(JSON.stringify(ind)) is Dictionary)
	var old := EnduranceGrade.from_record({"score": 100.0, "mean_closure_pct": 0.5})
	_check("an old high-score record reads ABSENT, not zero", not bool(old["present"]))
	var fin := EnduranceGrade.from_record(EnduranceGrade.record_fields(
		{"endurance_indefinite": false, "endurance_days": 12.5, "endurance_limiting": "water"}))
	_check("a finite record reads back", bool(fin["present"]) and _near(float(fin["days"]), 12.5))
