extends SceneTree

## Storms to come (offline, F-048 slice 11): how often each kind comes to four places, the generator's
## draws (their count, months, stability, thinning, seeds), the records it makes, the cheap weather test,
## the southern hemisphere and the director's batch add.
##   Godot --headless --path . --script core/storms/storm_generator_selftest.gd

const EXPECTED_CHECKS := 150
const H0 := 17758000.0           # late 2026
const OKC := [35.47, -97.52]
const GULF := [30.40, -89.07]
const PNW := [48.42, -122.33]
const LONDON := [51.48, 0.0]
const TOWNSVILLE := [-19.26, 146.82]

var _n := 0
var _fails := 0

## A warning history of the kind HazardRiskProfile makes (a US place).
var _profile := {
	"thunderstorm": {"source": "vtec", "count": 300, "events_per_decade": 150.0, "level": "severe",
		"month_histogram": [0, 0, 2, 20, 60, 90, 80, 40, 8, 0, 0, 0]},
	"flooding": {"source": "vtec", "count": 100, "events_per_decade": 50.0, "level": "severe",
		"month_histogram": [4, 4, 8, 10, 12, 14, 10, 10, 8, 8, 6, 6]},
	"wildfire_smoke": {"source": "vtec", "count": 0, "events_per_decade": 0.0, "level": "none",
		"month_histogram": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]},
}


func _initialize() -> void:
	if not StormArchive.available():
		print("FAIL the index did not load")
		quit(1)
		return
	_test_rates()
	_test_draws()
	_test_stability()
	_test_records()
	_test_felt()
	_test_south()
	await process_frame
	_test_director()
	StormOverlay.clear()
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("STORM GENERATOR SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String, got: Variant = null) -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL %s%s" % [what, "" if got == null else "  (got %s)" % str(got)])


func _site(p: Array) -> Dictionary:
	return {"lat": float(p[0]), "lon": float(p[1]), "xz": Vector2.ZERO}


func _rates(p: Array, profile: Dictionary = _profile) -> Dictionary:
	return StormRates.rates(float(p[0]), float(p[1]), profile)


func _ids(list: Array) -> Array:
	var out: Array = []
	for c: Dictionary in list:
		out.append(StormGenerator._id(str(c["kind"]), int(c["year"]), int(c["k"])))
	return out


func _subset(a: Array, b: Array) -> bool:
	for x: Variant in a:
		if not b.has(x):
			return false
	return true


func _sum12(m: Array) -> float:
	var t := 0.0
	for v: Variant in m:
		t += float(v)
	return t


# ---- how often ------------------------------------------------------------------

func _test_rates() -> void:
	var ok := _rates(OKC)
	var gu := _rates(GULF)
	var pn := _rates(PNW)
	var lo := _rates(LONDON)
	# Every kind has a full row, and its months add to one.
	for k: String in StormRates.KINDS:
		for r: Dictionary in [ok, gu, pn, lo]:
			_ok((r[k] as Dictionary).has("per_year") and (r[k] as Dictionary).has("known") and (r[k] as Dictionary).has("why"), "a row for " + k)
			_ok(absf(_sum12((r[k] as Dictionary)["months"]) - 1.0) < 1e-6, "months of %s add to one" % k, _sum12((r[k] as Dictionary)["months"]))
	var t_ok := float(ok["tornado"]["per_year"])
	var t_gu := float(gu["tornado"]["per_year"])
	var t_pn := float(pn["tornado"]["per_year"])
	_ok(t_ok > 0.2 and t_ok < 1.2, "a tornado within 15 km of Oklahoma City about every few years", t_ok)
	_ok(t_ok > t_gu and t_gu > t_pn and t_pn > 0.0, "tornadoes: Oklahoma City > the Gulf coast > the Pacific Northwest", [t_ok, t_gu, t_pn])
	_ok(t_pn < 0.05, "the Pacific Northwest is rarely hit", t_pn)
	_ok(not bool(lo["tornado"]["known"]) and float(lo["tornado"]["per_year"]) == 0.0, "London: no tornado records, said so")
	_ok(str(lo["tornado"]["source"]) == "none" and not str(lo["tornado"]["why"]).is_empty(), "London: a plain reason", lo["tornado"]["why"])
	_ok(str(ok["tornado"]["source"]) == "records" and int(ok["tornado"]["n"]) > 100, "Oklahoma City rests on hundreds of records", ok["tornado"]["n"])
	var h_gu := float(gu["hurricane"]["per_year"])
	_ok(h_gu > 0.2 and h_gu < 1.5, "a tropical storm near the Gulf coast most years", h_gu)
	_ok(h_gu > float(ok["hurricane"]["per_year"]) * 5.0, "far more on the coast than inland", [h_gu, ok["hurricane"]["per_year"]])
	_ok(float(pn["hurricane"]["per_year"]) == 0.0 and bool(pn["hurricane"]["known"]), "none in the Pacific Northwest, and the records say so")
	_ok(float(lo["hurricane"]["per_year"]) < 0.05, "London: next to none", lo["hurricane"]["per_year"])
	# Months follow the records.
	var tm: Array = ok["tornado"]["months"]
	_ok(float(tm[3]) + float(tm[4]) + float(tm[5]) > 0.5, "Oklahoma tornadoes: April to June", tm)
	var hm: Array = gu["hurricane"]["months"]
	_ok(float(hm[7]) + float(hm[8]) + float(hm[9]) > 0.6, "Gulf storms: August to October", hm)
	# The warnings: events a decade, a share, and the months.
	_ok(absf(float(ok["squall_line"]["per_year"]) - 150.0 / 10.0 * StormRates.SHARE_DERECHO) < 1e-9, "a derecho is a share of the severe thunderstorm warnings")
	_ok(absf(float(ok["flood"]["per_year"]) - 5.0 * StormRates.SHARE_FLOOD) < 1e-9, "a flood is a share of the flood warnings")
	_ok(absf(float(ok["cloudburst"]["per_year"]) - 5.0 * StormRates.SHARE_CLOUDBURST) < 1e-9, "a cloudburst is a smaller share")
	_ok(str(ok["squall_line"]["source"]) == "warnings", "labelled as from warnings")
	var sm: Array = ok["squall_line"]["months"]
	_ok(float(sm[5]) > float(sm[0]) and float(sm[5]) > 0.2, "derechos follow the warnings' months", sm)
	_ok(bool(ok["wildfire"]["known"]) and float(ok["wildfire"]["per_year"]) == 0.0, "no fire warnings on record: zero, and said so")
	# No history: unknown. With only a level: the table.
	var none := _rates(OKC, {})
	_ok(not bool(none["flood"]["known"]) and float(none["flood"]["per_year"]) == 0.0, "no warning history: not known, no rate")
	_ok(not str(none["flood"]["why"]).is_empty(), "...with a reason")
	_ok(float(none["tornado"]["per_year"]) == t_ok, "tornadoes do not need the warning history")
	var lvl := _rates(LONDON, {"flooding": {"source": "climatology", "count": 0, "level": "high", "month_histogram": []},
		"wildfire_smoke": {"source": "climatology", "count": 0, "level": "unknown", "month_histogram": []}})
	_ok(str(lvl["flood"]["source"]) == "climate" and float(lvl["flood"]["per_year"]) == 0.30, "a level with no history: the table", lvl["flood"]["per_year"])
	_ok(not bool(lvl["wildfire"]["known"]), "an unknown level is not a rate")
	_ok(float(lvl["flood"]["months"][0]) > 0.0, "months with no history come from the default")
	var sh := _rates(TOWNSVILLE, {"flooding": {"source": "climatology", "count": 0, "level": "high", "month_histogram": []}})
	_ok(float(sh["flood"]["months"][6]) > float(lvl["flood"]["months"][6]) - 1.0 and absf(float(sh["cloudburst"]["months"][0]) - float(StormRates.DEFAULT_MONTHS["cloudburst"][6]) / _sum12(StormRates.DEFAULT_MONTHS["cloudburst"])) < 1e-6,
		"southern default months are turned half a year")


# ---- the draws ------------------------------------------------------------------

func _test_draws() -> void:
	var r := _rates(OKC)
	var site := _site(OKC)
	# 500 drawn years: the count is the rate, within statistical error.
	var c1 := StormGenerator.candidates(site, r, H0, 500.0, {"kinds": ["tornado"], "seed": 3})
	var want := float(r["tornado"]["per_year"]) * 500.0
	_ok(absf(float(c1.size()) - want) < 5.0 * sqrt(want), "500 years of tornadoes = rate x 500", [c1.size(), want])
	var c20 := StormGenerator.candidates(site, r, H0, 500.0, {"kinds": ["tornado"], "seed": 3, "times": 20.0})
	_ok(absf(float(c20.size()) - want * 20.0) < 5.0 * sqrt(want * 20.0), "...and 20x as often is 20x as many", [c20.size(), want * 20.0])
	var cf := StormGenerator.candidates(site, r, H0, 500.0, {"kinds": ["flood"], "seed": 3})
	var wf := float(r["flood"]["per_year"]) * 500.0
	_ok(absf(float(cf.size()) - wf) < 5.0 * sqrt(wf), "500 years of floods = rate x 500", [cf.size(), wf])
	# Months follow the analogs'.
	var hist := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	var clk := CelestialClock.new()
	clk.longitude = float(OKC[1])
	for c: Dictionary in c20:
		hist[int(clk.abs_hours_to_date(float(c["at_h"]))["month"]) - 1] += 1.0
	var l1 := 0.0
	for i in 12:
		l1 += absf(float(hist[i]) / float(c20.size()) - float((r["tornado"]["months"] as Array)[i]))
	_ok(l1 < 0.12, "the months drawn follow the records' months", l1)
	# Every candidate is inside the span, in time order.
	var inside := true
	var ordered := true
	var prev := -INF
	for c: Dictionary in c20:
		inside = inside and float(c["at_h"]) >= H0 and float(c["at_h"]) < H0 + 500.0 * StormGenerator.HOURS_PER_YEAR
		ordered = ordered and float(c["at_h"]) >= prev
		prev = float(c["at_h"])
	_ok(inside, "all inside the span")
	_ok(ordered, "in time order")
	# Hurricanes at the Gulf: the August-October peak holds.
	var gr := _rates(GULF)
	var ch := StormGenerator.candidates(_site(GULF), gr, H0, 300.0, {"kinds": ["hurricane"], "seed": 1, "times": 2.0})
	var late := 0
	clk.longitude = float(GULF[1])
	for c: Dictionary in ch:
		var m := int(clk.abs_hours_to_date(float(c["at_h"]))["month"])
		if m >= 8 and m <= 10:
			late += 1
	_ok(ch.size() > 100 and float(late) / float(ch.size()) > 0.6, "Gulf storms drawn: mostly August to October", [late, ch.size()])
	# An analog is a real one from the records, and the shift is a whole number of years or so.
	var a0: Dictionary = c1[0]
	_ok((a0["analog"] as Dictionary).has("id") and str(a0["analog"]["id"]).begins_with("tor:"), "a tornado is an analog of a real one")
	var drift := absf(float(a0["shift_h"]) / StormGenerator.HOURS_PER_YEAR - roundf(float(a0["shift_h"]) / StormGenerator.HOURS_PER_YEAR))
	_ok(drift < 0.02, "moved by a whole number of years, give or take the jitter", drift)


# ---- stable ---------------------------------------------------------------------

func _test_stability() -> void:
	var r := _rates(OKC)
	var site := _site(OKC)
	var opts := {"seed": 7, "times": 5.0}
	var one := StormGenerator.candidates(site, r, H0, 1.0, opts)
	var ten := StormGenerator.candidates(site, r, H0, 10.0, opts)
	var end1 := H0 + StormGenerator.HOURS_PER_YEAR
	var ten_first: Array = ten.filter(func(c: Dictionary) -> bool: return float(c["at_h"]) < end1)
	_ok(one.size() > 3, "one year at 5x has several", one.size())
	_ok(_ids(one) == _ids(ten_first), "one year and ten agree about the first year")
	var same_at := true
	for i in one.size():
		same_at = same_at and float((one[i] as Dictionary)["at_h"]) == float((ten_first[i] as Dictionary)["at_h"])
	_ok(same_at, "...to the hour")
	# A span that starts mid-year.
	var mid := H0 + 200.0 * 24.0
	var m2 := StormGenerator.candidates(site, r, mid, 2.0, opts)
	var from_start := StormGenerator.candidates(site, r, H0, 4.0, opts).filter(
		func(c: Dictionary) -> bool: return float(c["at_h"]) >= mid and float(c["at_h"]) < mid + 2.0 * StormGenerator.HOURS_PER_YEAR)
	_ok(_ids(m2) == _ids(from_start), "a span starting mid-year holds the same events")
	# Raising the rate keeps what the lower one had.
	var t1 := _ids(StormGenerator.candidates(site, r, H0, 20.0, {"seed": 7, "times": 1.0}))
	var t5 := _ids(StormGenerator.candidates(site, r, H0, 20.0, {"seed": 7, "times": 5.0}))
	var t20 := _ids(StormGenerator.candidates(site, r, H0, 20.0, {"seed": 7, "times": 20.0}))
	_ok(_subset(t1, t5) and _subset(t5, t20), "raising how often keeps the earlier ones")
	_ok(t20.size() > t5.size() and t5.size() > t1.size(), "...and adds more", [t1.size(), t5.size(), t20.size()])
	# Another seed, other storms. The same seed, the same everything.
	var s1 := _ids(StormGenerator.candidates(site, r, H0, 20.0, {"seed": 1, "times": 5.0}))
	var s2 := _ids(StormGenerator.candidates(site, r, H0, 20.0, {"seed": 2, "times": 5.0}))
	_ok(s1 != s2, "another seed gives others")
	var common := 0
	for x: Variant in s1:
		if s2.has(x):
			common += 1
	_ok(common < s1.size() / 2, "...mostly different", [common, s1.size()])
	var p1 := StormGenerator.plan(site, r, H0, 5.0, {"seed": 4, "times": 4.0})
	var p2 := StormGenerator.plan(site, r, H0, 5.0, {"seed": 4, "times": 4.0})
	_ok(JSON.stringify(_records(p1), "", true, true) == JSON.stringify(_records(p2), "", true, true), "the same call makes the same records, to the bit")
	# Another place: other draws.
	var g := _ids(StormGenerator.candidates(_site(GULF), _rates(GULF), H0, 20.0, {"seed": 1, "times": 5.0}))
	_ok(g != s1, "another place, other draws")
	# 25 years at 50x stays small enough to build in one go.
	var t0 := Time.get_ticks_usec()
	var big := StormGenerator.plan(site, r, H0, 25.0, {"seed": 1, "times": 50.0})
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("storm-generator: 25 years at 50x: %d events, %d left out, %.0f ms" % [(big["events"] as Array).size(), int(big["left_out"]), ms])
	_ok(ms < 150.0, "25 years at 50x builds in under 150 ms", ms)
	_ok(int(big["left_out"]) > 0 and (big["events"] as Array).size() <= StormEvent.MAX_EVENTS + WildfireEvent.MAX + FloodEvent.MAX + SolarStormEvent.MAX, "...and respects the lists' room")


## Equal, numbers to a few units in the last digit of a double (Godot's JSON parser is off by an ulp or two).
func _near(a: Variant, b: Variant) -> bool:
	if a is Dictionary and b is Dictionary:
		if (a as Dictionary).size() != (b as Dictionary).size():
			return false
		for k: Variant in a:
			if not (b as Dictionary).has(k) or not _near(a[k], b[k]):
				return false
		return true
	if a is Array and b is Array:
		if (a as Array).size() != (b as Array).size():
			return false
		for i in (a as Array).size():
			if not _near(a[i], b[i]):
				return false
		return true
	if (a is float or a is int) and (b is float or b is int):
		return absf(float(a) - float(b)) <= 1e-9 * maxf(1.0, absf(float(b)))
	return a == b


func _records(plan: Dictionary) -> Array:
	var out: Array = []
	for e: Dictionary in plan["events"]:
		out.append(e["record"])
	return out


# ---- the records ----------------------------------------------------------------

func _test_records() -> void:
	var site := _site(GULF)
	var r := _rates(GULF, {"thunderstorm": _profile["thunderstorm"], "flooding": _profile["flooding"],
		"wildfire_smoke": {"source": "vtec", "count": 40, "events_per_decade": 40.0, "level": "high",
			"month_histogram": [0, 0, 1, 2, 4, 6, 10, 10, 4, 2, 1, 0]}})
	var p := StormGenerator.plan(site, r, H0, 25.0, {"seed": 11, "times": 6.0})
	var evs: Array = p["events"]
	var kinds := {}
	for e: Dictionary in evs:
		kinds[e["kind"]] = true
	_ok(kinds.has("tornado") and kinds.has("hurricane") and kinds.has("flood") and kinds.has("squall_line") and kinds.has("cloudburst"),
		"all the kinds with a rate are made", kinds.keys())
	_ok(kinds.has("wildfire"), "...a wildfire too, with a fire rate", kinds.keys())
	var clean_all := true
	var round_all := true
	var gen_all := true
	var id_ok := true
	var names_ok := true
	var life_ok := true
	var future_ok := true
	var named := 0
	for e: Dictionary in evs:
		var rec: Dictionary = e["record"]
		var t := str(e["type"])
		var c: Dictionary = StormEvent.clean(rec) if t == "storm" else (FloodEvent.clean(rec) if t == "flood" else (SolarStormEvent.clean(rec) if t == "solar" else WildfireEvent.clean(rec)))
		clean_all = clean_all and JSON.stringify(c, "", true, true) == JSON.stringify(rec, "", true, true)
		var back: Variant = JSON.parse_string(JSON.stringify(rec, "", true, true))
		var back_c: Dictionary = StormEvent.clean(back) if t == "storm" else (FloodEvent.clean(back) if t == "flood" else (SolarStormEvent.clean(back) if t == "solar" else WildfireEvent.clean(back)))
		var same := _near(back_c, rec)
		if not same and round_all:
			print("round trip differs in ", t, " ", rec.get("id"))
		round_all = round_all and same
		gen_all = gen_all and str(rec["source"]) == "generated"
		if t == "storm":
			id_ok = id_ok and str(rec["id"]).begins_with("gen:" + str(e["kind"]) + ":")
			future_ok = future_ok and StormEvent.start_h(rec) < float(e["at_h"]) + 24.0 * 40.0
		else:
			id_ok = id_ok and str(rec["id"]).begins_with("gen_" + str(e["kind"]) + "_")
		if str(e["kind"]) == "hurricane":
			life_ok = life_ok and (rec.get("life", []) as Array).size() >= 2
			var nm := str(e["analog"]).split(",")[0].strip_edges()
			if not nm.is_empty():
				named += 1
				names_ok = names_ok and not str(rec["label"]).contains(nm) and not str(rec["label"]).to_lower().contains(nm.to_lower())
		var lab := str(rec["label"])
		names_ok = names_ok and (lab.begins_with(I18n.t("Tornado")) or lab.begins_with(I18n.t("Hurricane")) or lab.begins_with("Tropical storm") or lab.begins_with(I18n.t("Derecho"))
			or lab.begins_with(I18n.t("Cloudburst")) or lab.begins_with(I18n.t("Flood")) or lab.begins_with(I18n.t("Wildfire")) or lab.begins_with("Solar storm"))
	_ok(clean_all, "every record is already clean")
	_ok(round_all, "every record survives a JSON round trip at full precision")
	_ok(gen_all, "every record says it is generated")
	_ok(id_ok, "ids are stable, by kind and year")
	_ok(life_ok, "a hurricane carries its life")
	_ok(names_ok and named > 0, "labels are plain and never a real storm's name", named)
	# The first storm: where its hours are.
	var first: Dictionary = evs[0]
	_ok(float(first["at_h"]) >= H0, "the first is in the future", first["at_h"])
	# Tornado analogs: the real one's direction, length, rating and width are kept; its path is within 15 km.
	var tor: Dictionary = {}
	for e: Dictionary in evs:
		if str(e["kind"]) == "tornado":
			tor = e
			break
	var rec_t: Dictionary = tor["record"]
	var hit: Dictionary = (StormGenerator.candidates(site, r, H0, 25.0, {"seed": 11, "times": 6.0, "kinds": ["tornado"]})[0] as Dictionary)["analog"]
	var real := StormArchive.make(str(hit["id"]), site, {"mode": "transplant", "arrives_abs_h": 0.0, "site_xz": Vector2.ZERO})["record"] as Dictionary
	_ok(is_equal_approx(float(rec_t["peak_ms"]), float(real["peak_ms"])) and is_equal_approx(float(rec_t["radius_m"]), float(real["radius_m"])), "a tornado keeps the real one's rating and width")
	_ok(is_equal_approx(float(rec_t["path_m"]), float(real["path_m"])), "...and its length")
	var tr: Array = rec_t["track"]
	var tr_real: Array = real["track"]
	var dir_a := Vector2(float(tr[2][1]) - float(tr[1][1]), float(tr[2][2]) - float(tr[1][2])).normalized()
	var dir_b := Vector2(float(tr_real[2][1]) - float(tr_real[1][1]), float(tr_real[2][2]) - float(tr_real[1][2])).normalized()
	_ok(dir_a.distance_to(dir_b) < 1e-6, "...and its direction")
	var near_m := INF
	for i in tr.size() - 1:
		var a := Vector2(float(tr[i][1]), float(tr[i][2]))
		var b := Vector2(float(tr[i + 1][1]), float(tr[i + 1][2]))
		var f := clampf(-a.dot(b - a) / maxf((b - a).length_squared(), 1e-9), 0.0, 1.0)
		near_m = minf(near_m, (a + (b - a) * f).length())
	_ok(near_m <= StormRates.NEAR_KM * 1000.0 + 1.0, "its path passes within 15 km of the site", near_m)
	var tdur_real := float(tr_real[2][0]) - float(tr_real[1][0])
	var tdur := float(tr[2][0]) - float(tr[1][0])
	_ok(absf(tdur - tdur_real) < 1e-6, "...at the real one's speed")
	# Only a tornado or a tropical storm can be an analog.
	_ok(not bool(StormArchive.make("dr:iowa_2020", site, {"mode": "analog", "shift_h": 0.0})["ok"]), "a derecho is not an analog")
	var left_cap := true
	for e: Dictionary in evs:
		left_cap = left_cap and float(e["at_h"]) >= H0
	_ok(left_cap, "no event before the start")
	# Room: a smaller room keeps the soonest.
	var room := StormGenerator.plan(site, r, H0, 25.0, {"seed": 11, "times": 6.0, "room": {"storm": 5, "wildfire": 0, "flood": 1, "solar": 0}})
	var by := {"storm": 0, "wildfire": 0, "flood": 0, "solar": 0}
	for e: Dictionary in room["events"]:
		by[e["type"]] = int(by[e["type"]]) + 1
	_ok(by["storm"] == 5 and by["wildfire"] == 0 and by["flood"] == 1, "a small room is filled and no more", by)
	_ok(int(room["left_out"]) > 0, "...and the rest are counted as left out", room["left_out"])
	var soon := true
	var storms_all: Array = evs.filter(func(e: Dictionary) -> bool: return str(e["type"]) == "storm")
	var storms_room: Array = (room["events"] as Array).filter(func(e: Dictionary) -> bool: return str(e["type"]) == "storm")
	for i in storms_room.size():
		soon = soon and str((storms_room[i] as Dictionary)["id"]) == str((storms_all[i] as Dictionary)["id"])
	_ok(soon, "...with the soonest kept")


# ---- felt -----------------------------------------------------------------------

func _test_felt() -> void:
	var site := Vector2.ZERO
	var over := StormPlan.make({"kind": "windstorm", "arrives_abs_h": H0, "from_deg": 270.0, "speed_ms": 15.0, "peak_ms": 30.0,
		"radius_m": 10000.0, "miss_m": 0.0}, site)
	var far := StormPlan.make({"kind": "windstorm", "arrives_abs_h": H0, "from_deg": 270.0, "speed_ms": 15.0, "peak_ms": 30.0,
		"radius_m": 10000.0, "miss_m": 400000.0}, site)
	_ok(StormGenerator.is_felt(over, site), "a storm over the site is felt")
	_ok(not StormGenerator.is_felt(far, site), "one 400 km off is not")
	var gs := _site(GULF)
	var r := _rates(GULF)
	var opt := {"seed": 5, "times": 10.0, "kinds": ["hurricane", "tornado"], "room": {"storm": 64}}
	var all := StormGenerator.plan(gs, r, H0, 25.0, opt)
	opt["felt_only"] = true
	var felt := StormGenerator.plan(gs, r, H0, 25.0, opt)
	var only := true
	for e: Dictionary in felt["events"]:
		only = only and StormGenerator.is_felt(e["record"], Vector2.ZERO)
	_ok(only, "with the filter on, every storm is felt")
	_ok((felt["events"] as Array).size() > 0 and (felt["events"] as Array).size() <= (all["events"] as Array).size(), "...and there are some, no more than without", [(felt["events"] as Array).size(), (all["events"] as Array).size()])
	# Cheap: far cheaper than the full summary of the same ones.
	var t0 := Time.get_ticks_usec()
	for e: Dictionary in (all["events"] as Array).slice(0, 10):
		StormGenerator.is_felt(e["record"], Vector2.ZERO)
	var ms_felt := float(Time.get_ticks_usec() - t0) / 1000.0
	t0 = Time.get_ticks_usec()
	for e: Dictionary in (all["events"] as Array).slice(0, 10):
		StormPlan.summary(e["record"], Vector2.ZERO)
	var ms_full := float(Time.get_ticks_usec() - t0) / 1000.0
	print("storm-generator: felt test %.1f ms, full summary %.1f ms (10 storms)" % [ms_felt, ms_full])
	_ok(ms_felt * 3.0 < ms_full, "the weather test is several times cheaper than the summary", [ms_felt, ms_full])
	# What it calls felt, the full summary calls a hit (for the ones it finds felt).
	var agree := true
	for e: Dictionary in (felt["events"] as Array).slice(0, 12):
		if str(e["kind"]) == "hurricane":
			agree = agree and bool(StormPlan.summary(e["record"], Vector2.ZERO)["hits"])
	_ok(agree, "a hurricane it calls felt is a hit in the full summary")
	# The summaries cache: one storm out of the window is not summarised, and a second call is free.
	var evs: Array = _records(all)
	var w0 := StormEvent.start_h(evs[0])
	var sums := StormPlan.summaries(evs, Vector2.ZERO, w0 - 1.0, w0 + 1.0)
	_ok(sums.has(str((evs[0] as Dictionary)["id"])) and sums.size() < evs.size(), "summaries outside the window are not made", [sums.size(), evs.size()])
	var t1 := Time.get_ticks_usec()
	var again := StormPlan.summaries(evs, Vector2.ZERO, w0 - 1.0, w0 + 1.0)
	_ok(again.size() == sums.size() and Time.get_ticks_usec() - t1 < 20000, "...and a second call is a lookup", Time.get_ticks_usec() - t1)
	var budget := StormPlan.summaries(evs, Vector2.ZERO, -INF, INF, 1)
	_ok(StormPlan.pending > 0 and budget.size() < evs.size(), "a budget leaves some for later", [StormPlan.pending, budget.size()])
	var rest := StormPlan.summaries(evs, Vector2.ZERO)
	_ok(rest.size() == evs.size() and StormPlan.pending == 0, "...and a call without one finishes them")
	# The overlay: an hour in the list's span but outside every storm costs a few comparisons.
	StormOverlay.set_events(evs, Vector2.ZERO)
	var span0 := StormEvent.start_h(evs[0])
	var span1 := StormEvent.end_h(evs.back())
	var between := 0
	var t2 := Time.get_ticks_usec()
	var reads := 4000
	var calm := true
	for i in reads:
		var h := span0 + (span1 - span0) * (float(i) + 0.37) / float(reads)
		var f := StormOverlay.field(h + 0.0)
		if float(f["w"]) == 0.0:
			between += 1
		else:
			calm = false
	var us := float(Time.get_ticks_usec() - t2) / float(reads)
	print("storm-generator: a weather read in %d storms: %.1f us (%d of %d outside every storm)" % [evs.size(), us, between, reads])
	_ok(us < 60.0, "a weather read among many storms is cheap", us)
	StormOverlay.clear()


# ---- the southern hemisphere ----------------------------------------------------

func _test_south() -> void:
	var site := _site(TOWNSVILLE)
	var r := _rates(TOWNSVILLE, {})
	_ok(bool(r["hurricane"]["known"]) and float(r["hurricane"]["per_year"]) > 0.05, "cyclones are common at Townsville", r["hurricane"]["per_year"])
	var hm: Array = r["hurricane"]["months"]
	_ok(float(hm[0]) + float(hm[1]) + float(hm[2]) + float(hm[11]) > 0.6, "...and in the southern summer", hm)
	_ok(not bool(r["tornado"]["known"]), "no tornado records")
	var p := StormGenerator.plan(site, r, H0, 25.0, {"seed": 2, "times": 6.0, "kinds": ["hurricane"], "room": {"storm": 64}})
	var evs: Array = p["events"]
	_ok(evs.size() > 3, "storms are made", evs.size())
	var south := true
	for e: Dictionary in evs:
		south = south and bool((e["record"] as Dictionary)["south"])
	_ok(south, "every one turns the southern way")
	var gp := StormGenerator.plan(_site(GULF), _rates(GULF), H0, 25.0, {"seed": 2, "times": 6.0, "kinds": ["hurricane"], "room": {"storm": 64}})
	var north := true
	for e: Dictionary in gp["events"]:
		north = north and not bool((e["record"] as Dictionary)["south"])
	_ok(north and (gp["events"] as Array).size() > 3, "and the Gulf's turn the northern way")
	# A made kind: the wind direction follows the tropics / mid-latitudes rule.
	var rd := _rates(TOWNSVILLE, _profile)
	var d := StormGenerator.candidates(site, rd, H0, 100.0, {"kinds": ["squall_line"], "seed": 1, "times": 5.0})
	var pl := StormGenerator.plan(site, rd, H0, 100.0, {"kinds": ["squall_line"], "seed": 1, "times": 5.0, "room": {"storm": 3}})
	var east := true
	for e: Dictionary in pl["events"]:
		var rec: Dictionary = e["record"]
		var fd := StormPlan.from_deg(rec)
		east = east and fd >= 55.0 and fd <= 125.0
	_ok(d.size() > 0 and east, "a tropical derecho comes from the east", d.size())
	var wp := StormGenerator.plan(_site(OKC), _rates(OKC), H0, 100.0, {"kinds": ["squall_line"], "seed": 1, "times": 5.0, "room": {"storm": 3}})
	var west := true
	for e: Dictionary in wp["events"]:
		var fd2 := StormPlan.from_deg(e["record"])
		west = west and fd2 >= 220.0 and fd2 <= 320.0
	_ok(west and (wp["events"] as Array).size() > 0, "a mid-latitude one from the west")


# ---- the world's lists ----------------------------------------------------------

func _test_director() -> void:
	var xw: Node = load("res://core/weather/extreme_weather_director.gd").new()
	root.add_child(xw)
	var player := StormPlan.make({"kind": "windstorm", "arrives_abs_h": H0 + 40.0, "from_deg": 270.0, "speed_ms": 15.0,
		"peak_ms": 30.0, "radius_m": 10000.0, "label": "Mine"}, Vector2.ZERO)
	var real := StormArchive.make("tor:0:0:0", _site(OKC), {"mode": "replay"})
	_ok(not bool(real["ok"]), "a made-up id is refused")
	xw.call("set_storm_events", [player])
	var room: Dictionary = xw.call("generated_room")
	_ok(int(room["storm"]) == StormEvent.MAX_EVENTS - 1 and int(room["wildfire"]) == WildfireEvent.MAX and int(room["flood"]) == FloodEvent.MAX and int(room["solar"]) == SolarStormEvent.MAX,
		"the room is the lists' caps less what the player put there", room)
	var site := _site(OKC)
	var r := _rates(OKC)
	var p := StormGenerator.plan(site, r, H0, 25.0, {"seed": 1, "times": 50.0, "room": room})
	var res: Dictionary = xw.call("add_generated", p["events"])
	var storms: Array = xw.call("storm_events")
	var floods: Array = xw.call("floods")
	_ok(storms.size() == StormEvent.MAX_EVENTS and int(res["storm"]) == StormEvent.MAX_EVENTS - 1, "the storm list is full and no more", [storms.size(), res])
	_ok(floods.size() == FloodEvent.MAX, "so is the flood list", floods.size())
	var mine := 0
	for e: Dictionary in storms:
		if str(e["id"]) == str(player["id"]):
			mine += 1
	_ok(mine == 1, "the player's own storm is still there")
	var ids := {}
	for e: Dictionary in storms:
		ids[e["id"]] = true
	_ok(ids.size() == storms.size(), "no id twice")
	# A second batch replaces the first and leaves the player's alone.
	var p2 := StormGenerator.plan(site, r, H0, 5.0, {"seed": 2, "times": 3.0, "room": room})
	var res2: Dictionary = xw.call("add_generated", p2["events"])
	var storms2: Array = xw.call("storm_events")
	var gen2 := 0
	for e: Dictionary in storms2:
		if str(e["source"]) == "generated":
			gen2 += 1
	_ok(gen2 == int(res2["storm"]) and storms2.size() == gen2 + 1, "a new batch replaces the old one", [gen2, res2["storm"], storms2.size()])
	var mine2 := 0
	for e: Dictionary in storms2:
		if str(e["id"]) == str(player["id"]):
			mine2 += 1
	_ok(mine2 == 1, "...and the player's storm is untouched")
	var n_clear := int(xw.call("clear_generated"))
	_ok(n_clear >= gen2 and (xw.call("storm_events") as Array).size() == 1 and (xw.call("floods") as Array).is_empty(), "clear takes them all and only them", n_clear)
	_ok(int(xw.call("clear_generated")) == 0, "clearing again takes none")
	xw.call("set_storm_events", [])
	xw.queue_free()
