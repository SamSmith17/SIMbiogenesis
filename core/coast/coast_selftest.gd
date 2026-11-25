extends SceneTree

## The Coast (offline): the harmonic tide against NOAA's own predictions at
## two stations and three years, highs and lows to the minute, no seam at New
## Year, the clock's UTC rule == CelestialClock's, the TwlModel (blank,
## composition, breakdown, tier, signature, series terms with gaps), the
## CO-OPS and Open-Meteo Marine parsers, a harmonic fit that predicts the
## next month, the ocean mask (edge-seeded flat sea, an inland basin, a
## polder behind a dike, real bathymetry, Bombay Beach's low valley not a
## coast), the seabed (only sea cells move, deeper offshore, Terrarium blend),
## the coast record, tidal bodies and the sea timeline bins.
## Fixtures in testdata/ are NOAA CO-OPS and Open-Meteo replies (2026-11-24).
##   Godot.exe --headless --path . --script core/coast/coast_selftest.gd

## A runtime error aborts a test function while PASS still prints: count.
const EXPECTED_CHECKS := 159
const TD := "res://core/coast/testdata/"

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_harmonics_vs_noaa()
	_test_extrema()
	_test_year_seam()
	_test_utc_rule()
	_test_model()
	_test_series_term()
	_test_coops_parsers()
	_test_marine_and_fit()
	_test_ocean_mask()
	_test_seabed()
	_test_fine_seeds()
	_test_record_and_bodies()
	_test_timeline_bins()
	_test_cost()
	_test_surge()
	_test_floods_and_severity()
	_test_submersion()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		print("FAIL check count %d, expected %d (a test function aborted?)" % [total, EXPECTED_CHECKS])
		_fail += 1
	print("coast selftest: %d passed, %d failed — %s" % [_pass, _fail, "PASS" if _fail == 0 else "FAILURE"])
	quit(0 if _fail == 0 else 1)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.6f vs %.6f)" % [what, a, b])


func _read(name: String) -> String:
	return FileAccess.get_file_as_string(TD + name)


func _prep(station: String) -> Dictionary:
	return TideHarmonics.prep(CoopsApi.parse_harcon(_read("coops_%s_harcon.json" % station)))


## NOAA predictions (MSL datum, GMT) as [[t_j2000_h, m], …].
func _pred(station: String, year: int) -> Array:
	var d: Variant = JSON.parse_string(_read("coops_%s_pred_%d_48h.json" % [station, year]))
	var out: Array = []
	for r_v in (d as Dictionary)["predictions"]:
		var r: Dictionary = r_v
		out.append([MarineApi.iso_to_j2000_h(str(r["t"])), float(r["v"])])
	return out


func _test_harmonics_vs_noaa() -> void:
	for st in ["9435380", "8729840"]:
		var p := _prep(st)
		_ok((p["rows"] as Array).size() >= 30, "%s: most constituents known (%d, skipped %s)" % [
			st, (p["rows"] as Array).size(), str(p["skipped"])])
		for year in [2015, 2026, 2034]:
			var pr := _pred(st, year)
			var se := 0.0
			var mx := 0.0
			for row in pr:
				var e := TideHarmonics.height(p, float(row[0])) - float(row[1])
				se += e * e
				mx = maxf(mx, absf(e))
			var rms := sqrt(se / float(pr.size()))
			_ok(rms <= 0.02, "%s %d: RMS within 2 cm of NOAA (%.2f cm)" % [st, year, rms * 100.0])
			_ok(mx <= 0.05, "%s %d: max error within 5 cm (%.2f cm)" % [st, year, mx * 100.0])


func _test_extrema() -> void:
	var p := _prep("9435380")
	for year in [2015, 2026]:
		var pr := _pred("9435380", year)
		# NOAA's extremes from its 6-minute series.
		var obs: Array = []
		for i in range(1, pr.size() - 1):
			var a := float(pr[i - 1][1])
			var b := float(pr[i][1])
			var c := float(pr[i + 1][1])
			if (b > a and b >= c) or (b < a and b <= c):
				obs.append(float(pr[i][0]))
		var mine := TideHarmonics.extrema(p, float(pr[0][0]), float(pr[-1][0]), 0.05)
		_ok(mine.size() >= 7, "%d: highs and lows found over 48 h (%d)" % [year, mine.size()])
		var worst := 0.0
		for t_v in obs:
			var best := INF
			for e_v in mine:
				best = minf(best, absf(float((e_v as Dictionary)["t"]) - float(t_v)))
			worst = maxf(worst, best)
		_ok(worst * 60.0 <= 6.0, "%d: every NOAA high / low within 6 minutes (%.1f min)" % [year, worst * 60.0])
	var e2 := TideHarmonics.extrema(p, 0.0, 30.0, 0.1)
	var alternate := true
	for i in range(1, e2.size()):
		if bool((e2[i] as Dictionary)["high"]) == bool((e2[i - 1] as Dictionary)["high"]):
			alternate = false
	_ok(alternate and e2.size() >= 4, "highs and lows alternate")


func _test_year_seam() -> void:
	var p := _prep("9435380")
	var t := MarineApi.iso_to_j2000_h("2026-01-01 00:00")
	var step := 1.0 / 60.0
	var before := TideHarmonics.height(p, t - step)
	var at := TideHarmonics.height(p, t)
	var after := TideHarmonics.height(p, t + step)
	# A minute either side moves the tide ≤ ~1 cm; the second difference is tiny.
	_ok(absf(at - before) < 0.02 and absf(after - at) < 0.02, "no jump at New Year")
	_ok(absf((after - at) - (at - before)) < 0.002, "smooth through New Year (second difference)")


func _test_utc_rule() -> void:
	var clock := CelestialClock.new()
	clock.longitude = -124.0449
	clock.latitude = 44.6254
	clock.auto_dst = true
	var cases := [[2026, 7, 15, 12.0], [2026, 1, 15, 3.5], [2026, 3, 8, 1.5], [2026, 3, 8, 3.5],
		[2026, 11, 1, 0.5], [2026, 11, 1, 3.0], [2024, 2, 29, 23.9]]
	for cs in cases:
		clock.year = int(cs[0])
		clock.month = int(cs[1])
		clock.day = int(cs[2])
		clock.day_time = float(cs[3])
		var abs_h := clock.get_absolute_hours()
		var jd := clock.abs_hours_to_julian_day_utc(abs_h)
		var mine := TwlModel.utc_j2000_h(abs_h, clock.zone_meridian_deg(), "us")
		_near(mine, (jd - 2451545.0) * 24.0, 1e-4, "UTC rule == CelestialClock at %s" % str(cs))
	_near(TwlModel.utc_j2000_h(TwlModel.J2000_ABS_H, 0.0, "none"), 0.0, 1e-9, "J2000 is hour 0 at Greenwich")
	var local := TwlModel.local_abs_h(1000.0, -120.0, "us")
	_near(TwlModel.utc_j2000_h(local, -120.0, "us"), 1000.0, 1e-6, "local_abs_h inverts utc_j2000_h")


func _test_model() -> void:
	var blank := TwlModel.blank()
	_ok(is_nan(blank.level_at(1.75e7)), "blank model: no level (draw no sea)")
	_ok(blank.tier() == "none", "blank model: tier none")
	var harcon := CoopsApi.parse_harcon(_read("coops_9435380_harcon.json"))
	var m := TwlModel.new()
	m.zone_meridian_deg = -120.0
	m.add(TwlModel.term_datum(1.124, "measured"))
	m.add(TwlModel.term_harmonic(harcon, "measured"))
	var h := 17790000.0
	var tide := TideHarmonics.height(TideHarmonics.prep(harcon), m.to_utc(h))
	_near(m.level_at(h), 1.124 + tide, 1e-9, "level = datum + tide")
	var b := m.breakdown_at(h)
	var sum := 0.0
	for v in (b["parts"] as Dictionary).values():
		sum += float(v)
	_near(sum, float(b["total"]), 1e-9, "breakdown parts sum to the total")
	_ok(m.tier() == "measured", "tier measured")
	var sig0 := m.signature()
	m.add(TwlModel.term_offset(0.2))
	_near(m.level_at(h), 1.324 + tide, 1e-9, "calibration adds")
	_ok(m.signature() != sig0, "signature moves with the calibration")
	m.add(TwlModel.term_trend(3.0, 1992.0, "modelled"))
	_ok(m.tier() == "modelled", "tier = the worst enabled term")
	m.set_enabled("trend", false)
	_ok(m.tier() == "measured", "a disabled term does not count")
	var mx := m.max_between(h, h + 25.0, 0.1)
	_ok(mx >= m.level_at(h) and mx <= 1.324 + 2.0, "max over a day bounds the level (%.2f)" % mx)


func _test_series_term() -> void:
	var v := PackedFloat64Array([0.0, 1.0, NAN, 3.0])
	var t := TwlModel.term_series(100.0, 1.0, v)
	_near(TwlModel.eval_term(t, 100.5), 0.5, 1e-9, "series: linear between samples")
	_near(TwlModel.eval_term(t, 101.5), 0.0, 1e-9, "series: a NAN gap is 0")
	_near(TwlModel.eval_term(t, 50.0), 0.0, 1e-9, "series: before it is 0")
	_near(TwlModel.eval_term(t, 103.0), 3.0, 1e-9, "series: its last sample")


func _test_coops_parsers() -> void:
	var h := CoopsApi.parse_harcon(_read("coops_9435380_harcon.json"))
	_ok(h.size() == 37, "harcon: 37 constituents (%d)" % h.size())
	_near(float((h[0] as Dictionary)["amplitude"]), 0.887, 1e-9, "harcon: M2 amplitude")
	var d := CoopsApi.parse_datums(_read("coops_9435380_datums.json"))
	_ok(bool(d["ok"]) and bool(d["navd88_tied"]), "datums: parsed and NAVD88-tied")
	_near(CoopsApi.datum_shift(d), 1.124, 1e-6, "datums: MSL − NAVD88 at South Beach")
	_near(CoopsApi.datum_about_msl(d, "MHHW"), 1.185, 1e-6, "datums: MHHW above MSL")
	_ok(is_nan(CoopsApi.datum_shift({"values": {"MSL": 2.0}})), "datums: not tied → NAN")
	_ok(CoopsApi.parse_error('{"error":{"message":"No data was found."}}') == "No data was found.", "error body read")
	_ok(CoopsApi.parse_error(_read("coops_9435380_harcon.json")) == "", "a good body is not an error")
	_ok(CoopsApi.parse_harcon('{"error":{"message":"x"}}').is_empty(), "an error body has no constituents")
	var list := CoopsApi.parse_stations('{"stations":[{"id":"9435380","name":"South Beach","lat":44.625,"lng":-124.043},'
		+ '{"id":"9437540","name":"Garibaldi","lat":45.5545,"lng":-123.919},{"id":"x","name":"no coords"}]}')
	_ok(list.size() == 2, "stations: rows without coordinates skipped")
	var st := CoopsApi.pick_station(list, 44.6254, -124.0449)
	_ok(str(st.get("id", "")) == "9435380" and float(st["km"]) < 1.0, "the nearest station picked")
	_ok(CoopsApi.pick_station(list, 33.35, -115.73).is_empty(), "no station within 50 km of Bombay Beach")


func _test_marine_and_fit() -> void:
	var m := MarineApi.parse(_read("openmeteo_marine_44.62_-124.07_2026_48h.json"))
	_ok(bool(m["ok"]) and (m["v"] as PackedFloat64Array).size() == 48, "marine: 48 hourly values")
	_near(float(m["t0"]), MarineApi.iso_to_j2000_h("2026-06-01T00:00"), 1e-9, "marine: starts at its first hour")
	_near(float(m["step_h"]), 1.0, 1e-9, "marine: hourly")
	_ok(not bool(MarineApi.parse('{"hourly":{"time":["2026-01-01T00:00","2026-01-01T01:00"],"sea_level_height_msl":[null,null]}}')["ok"]),
		"marine: all null (inland) is not a sea")
	_near(MarineApi.iso_to_j2000_h("2000-01-01T12:00"), 0.0, 1e-9, "J2000 noon is hour 0")
	# Fit 100 days of the South Beach tide (short-period constituents: the
	# seasonal Sa / Ssa and fortnightly Mf cannot come from three months),
	# predict a month later.
	var short_h: Array = []
	for r_v in CoopsApi.parse_harcon(_read("coops_9435380_harcon.json")):
		if not str((r_v as Dictionary)["name"]) in ["SA", "SSA", "MM", "MF", "MSF"]:
			short_h.append(r_v)
	var p := TideHarmonics.prep(short_h)
	var t0 := MarineApi.iso_to_j2000_h("2026-03-01T00:00")
	var ts := PackedFloat64Array()
	var zs := PackedFloat64Array()
	for i in 100 * 24:
		var t := t0 + float(i)
		ts.append(t)
		zs.append(NAN if i % 97 == 5 else TideHarmonics.height(p, t) + 0.3)
	var f := TideHarmonics.fit(ts, zs)
	_ok(bool(f.get("ok", false)), "fit: solved")
	_near(float(f["mean"]), 0.3, 0.03, "fit: the mean")
	var fp := TideHarmonics.prep(f["harcon"])
	var se := 0.0
	var n := 0
	var later := t0 + 130.0 * 24.0
	for i in 48 * 10:
		var t := later + float(i) * 0.1
		var e := TideHarmonics.height(fp, t) - TideHarmonics.height(p, t)
		se += e * e
		n += 1
	var rms := sqrt(se / float(n))
	_ok(rms < 0.05, "fit: a month on, within 5 cm of the full tide (%.1f cm)" % (rms * 100.0))
	var m2 := {}
	for r_v in f["harcon"]:
		if str((r_v as Dictionary)["name"]) == "M2":
			m2 = r_v
	_near(float(m2.get("amplitude", 0.0)), 0.887, 0.03, "fit: M2 amplitude")
	_near(fposmod(float(m2.get("phase_GMT", 0.0)) - 231.2 + 180.0, 360.0) - 180.0, 0.0, 3.0, "fit: M2 phase")
	_ok(not bool(TideHarmonics.fit(PackedFloat64Array([1.0, 2.0]), PackedFloat64Array([0.0, 0.0]))["ok"]),
		"fit: too few samples refused")


## A west-to-east grid: sea at 0 on the west, a beach, land rising east.
func _coast_grid(n: int, flat_sea: bool) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(n * n)
	for r in n:
		for c in n:
			var v := 0.0
			if c < n / 3:
				v = 0.0 if flat_sea else -2.5 - float(n / 3 - c) * 4.0
			else:
				v = float(c - n / 3) * 2.0 + 0.5
			h[r * n + c] = v
	return h


func _test_ocean_mask() -> void:
	var n := 60
	var h := _coast_grid(n, true)
	# An inland basin below sea level behind a ridge (east, cut off).
	for r in range(20, 30):
		for c in range(45, 55):
			h[r * n + c] = -5.0
	var an := OceanMask.analyse(h, n, n)
	_ok(bool(an["sea"]) and bool(an["flat"]) and not bool(an["bathy"]), "flat DEM sea found")
	var sd: PackedByteArray = an["seeds"]
	_ok(sd[25 * n + 5] == 1, "the open sea is seeded")
	_ok(sd[25 * n + 50] == 0, "an inland basin below sea level is not the sea")
	_ok(sd[25 * n + 30] == 0, "land is not the sea")
	var hb := _coast_grid(n, false)
	var ab := OceanMask.analyse(hb, n, n)
	_ok(bool(ab["bathy"]) and not bool(ab["flat"]), "real bathymetry recognised")
	# Bombay Beach: low valley (−40..−70) reaching the edge, no ocean.
	var bb := PackedFloat32Array()
	bb.resize(n * n)
	for r in n:
		for c in n:
			bb[r * n + c] = -70.0 + float(c) * 1.2 if r > n / 2 else 50.0 + float(c)
	_ok(not bool(OceanMask.analyse(bb, n, n)["sea"]), "an inland sub-sea-level valley is not a coast")
	_ok(not OceanMask.is_coastal(bb, n, n), "is_coastal false for the valley")
	_ok(OceanMask.is_coastal(h, n, n), "is_coastal true for the flat sea")
	# NoData sea (SRTMGL3).
	var hn := _coast_grid(n, true)
	for i in hn.size():
		if hn[i] == 0.0:
			hn[i] = NAN
	_ok(bool(OceanMask.analyse(hn, n, n)["flat"]), "a NoData sea counts as a flat sea")
	# Distance transform: a cell k columns off the beach is ~k cells away.
	var dist := OceanMask.distance_to_land(sd, n, n, 10.0)
	_near(dist[25 * n + (n / 3 - 5)], 50.0, 5.0, "distance to land ~ 5 cells")
	_ok(dist[25 * n + 30] == 0.0, "land has distance 0")
	_near(OceanMask.schematic_depth(0.0), 0.0, 1e-9, "the shelf starts at the shore")
	var dc := pow(OceanMask.CLOSURE_DEPTH_M / OceanMask.DEAN_A, 1.5)
	_near(OceanMask.schematic_depth(dc - 0.01), OceanMask.schematic_depth(dc + 0.01), 0.01, "continuous at the closure depth")
	_ok(OceanMask.schematic_depth(100.0) < OceanMask.schematic_depth(1000.0)
		and OceanMask.schematic_depth(1000.0) < OceanMask.schematic_depth(5000.0), "deeper further out")
	_near(OceanMask.schematic_depth(100.0), 0.1 * pow(100.0, 2.0 / 3.0), 1e-6, "Dean's profile nearshore")


func _test_seabed() -> void:
	var n := 60
	var half := 3000.0
	var h := _coast_grid(n, true)
	var res := OceanMask.seabed(h, n, n, half)
	var g: PackedFloat32Array = res["grid"]
	_ok(int(res["changed"]) > 0 and str(res["tier"]) == "schematic", "seabed made (%d cells)" % int(res["changed"]))
	var land_same := true
	var sea_lower := true
	var never_higher := true
	for i in h.size():
		var c := i % n
		if c >= n / 3 and g[i] != h[i]:
			land_same = false
		if c < n / 3 and not (g[i] < 0.0):
			sea_lower = false
		if g[i] > h[i] + 1e-6:
			never_higher = false
	_ok(land_same, "land untouched")
	_ok(sea_lower, "every sea cell below sea level")
	_ok(never_higher, "never higher than the DEM")
	_ok(g[25 * n + 2] < g[25 * n + n / 3 - 2], "deeper further from shore")
	var hb := _coast_grid(n, false)
	var rb := OceanMask.seabed(hb, n, n, half)
	_ok(int(rb["changed"]) == 0 and (rb["grid"] as PackedFloat32Array) == hb, "real bathymetry left alone")
	# Terrarium offshore: deep known depths pull the far shelf toward them.
	var bg := PackedFloat32Array()
	bg.resize(n * n)
	bg.fill(-150.0)
	var rt := OceanMask.seabed(h, n, n, half, 0.0, {"grid": bg, "n": n, "half": half})
	var gt: PackedFloat32Array = rt["grid"]
	_ok(bool(rt["bathy_used"]), "Terrarium depths used offshore")
	_ok(gt[25 * n + 0] < g[25 * n + 0], "far offshore follows the known depth")
	_near(gt[25 * n + n / 3 - 1], g[25 * n + n / 3 - 1], 1e-4, "nearshore keeps the schematic shelf")


func _test_fine_seeds() -> void:
	var n := 40
	var half := 2000.0
	var h := PackedFloat32Array()
	h.resize(n * n)
	for r in n:
		for c in n:
			h[r * n + c] = -3.0 if c < 10 else (-2.0 if c >= 34 else 2.0)
	# Coarse: ocean only on the west.
	var cn := 20
	var cb := PackedByteArray()
	cb.resize(cn * cn)
	for r in cn:
		for c in cn:
			cb[r * cn + c] = 255 if c < 4 else 0
	var sd := SeaLevelService.fine_seeds(h, n, half, 0.0, {"seeds": cb, "n": cn, "half": half})
	_ok(sd[20 * n + 3] == 1, "fine seeds: the open sea")
	_ok(sd[20 * n + 37] == 0, "fine seeds: a polder below sea level at the edge is not the sea")
	var sd2 := SeaLevelService.fine_seeds(h, n, half, 0.0, {})
	_ok(sd2[20 * n + 37] == 1, "without a coarse mask the edge rule alone seeds it")


func _test_record_and_bodies() -> void:
	var r := CoastRecord.normalize({})
	_ok(not r.has("on") and str(r["source"]) == "auto" and bool(r["seabed"]), "record defaults (on = auto)")
	_ok(CoastRecord.sparse({}).is_empty(), "an untouched record saves nothing")
	var s := CoastRecord.sparse({"on": false, "source": "bogus", "calibration_m": 9.0})
	_ok(bool(s.has("on")) and not bool(s["on"]) and not s.has("source"), "sparse keeps on, drops a bad source")
	_near(float(s["calibration_m"]), 5.0, 1e-9, "calibration clamped")
	_ok(SeaLevelService.is_tidal_body({"tags": {"natural": "bay"}}), "a bay is the sea's")
	_ok(SeaLevelService.is_tidal_body({"tags": {"natural": "water", "water": "lagoon"}}), "a lagoon is the sea's")
	_ok(not SeaLevelService.is_tidal_body({"tags": {"natural": "water", "water": "pond"}}), "a pond is not")
	_ok(not SeaLevelService.is_tidal_body({"user": true, "tags": {"natural": "bay"}}), "a player's pond never is")
	_ok(SeaLevelService.bathy_path(44.6254, -124.0449, 30000.0).begins_with("user://terrain_cache/coast/bathy_"),
		"seabed cache path")


func _test_timeline_bins() -> void:
	var m := TwlModel.new()
	m.add(TwlModel.term_datum(1.0, "measured"))
	m.add(TwlModel.term_harmonic(CoopsApi.parse_harcon(_read("coops_9435380_harcon.json")), "measured"))
	var b := TimelineSeaChannels.bins_exact("sea_twl", m, 1.0, 17790000, 24)
	var mean: PackedFloat32Array = b["mean"]
	var mn: PackedFloat32Array = b["mn"]
	var mx: PackedFloat32Array = b["mx"]
	_ok(mean.size() == 24, "sea bins: 24 hours")
	var ok := true
	for i in 24:
		if not (mn[i] <= mean[i] + 1e-5 and mean[i] <= mx[i] + 1e-5):
			ok = false
	_ok(ok, "sea bins: min ≤ mean ≤ max")
	_near(float(mean[0]), m.level_at(17790000.5), 0.25, "sea bins: the first hour's mean near its middle")
	var bt := TimelineSeaChannels.bins_exact("sea_tide", m, 1.0, 17790000, 24)
	_near(float((bt["mean"] as PackedFloat32Array)[0]) + 1.0, float(mean[0]), 1e-4, "tide lane = level − datum")
	var be := TimelineSeaChannels.bins_exact("sea_twl", TwlModel.blank(), 1.0, 0, 4)
	_ok(is_nan(float((be["mean"] as PackedFloat32Array)[0])), "no sea: empty bins")


func _test_cost() -> void:
	var p := _prep("9435380")
	var t0 := Time.get_ticks_usec()
	var acc := 0.0
	for i in 2000:
		acc += TideHarmonics.height(p, float(i) * 0.1)
	var us := float(Time.get_ticks_usec() - t0) / 2000.0
	print("coast: one 37-constituent evaluation %.1f µs" % us)
	_ok(us < 200.0 and is_finite(acc), "tide evaluation cheap (%.1f µs)" % us)


## Observed − predicted → surge; tide + surge replays the gauge exactly. The
## fixture is South Beach's first week of 2022 (the 3 January king tide with
## ~0.4 m of surge on top: 2.254 m above MSL at 20:00 UTC).
func _test_surge() -> void:
	var y := 2022
	_ok(CoastSurge.hours_in_year(2024) == 8784 and CoastSurge.hours_in_year(2022) == 8760, "surge: leap-year hours")
	_ok(CoastSurge.year_of(CoastSurge.year_t0(y)) == y and CoastSurge.year_of(CoastSurge.year_t0(y + 1) - 0.5) == y,
		"surge: year_of round trip")
	var obs := CoastSurge.blank_year(y)
	var n := CoastSurge.put_rows(obs, y, CoastSurge.parse_rows(_read("coops_9435380_hourly_2022_jan.json")))
	_ok(n == 168, "surge: a week of hourly heights placed (%d)" % n)
	_ok(CoastSurge.parse_rows('{"error":{"message":"x"}}').is_empty(), "surge: an error body has no rows")
	var prep := _prep("9435380")
	var res := CoastSurge.residual(obs, y, prep)
	var i := 2 * 24 + 20
	_near(obs[i], 2.254, 1e-6, "surge: the 3 January high (observed)")
	_near(res[i], 0.394, 0.05, "surge: about 0.4 m of surge on it")
	var t := CoastSurge.year_t0(y) + float(i)
	_near(res[i] + TideHarmonics.height(prep, t), obs[i], 1e-5, "surge: residual + tide = observed")
	_ok(is_nan(res[500]), "surge: hours with no reading stay NAN")
	var m := TwlModel.new()
	m.zone_meridian_deg = 0.0
	m.dst_rule = "none"
	m.add({"id": "tide", "kind": "harmonic", "tier": "measured", "prep": prep, "n": 37})
	m.add(TwlModel.term_series(CoastSurge.year_t0(y), 1.0, res, "surge_2022", "measured"))
	var local := t + TwlModel.J2000_ABS_H
	_near(m.level_at(local), 2.254, 1e-6, "surge: the model replays the gauge")
	_near(TimelineSeaChannels.value_at("sea_surge", m, local), res[i], 1e-9, "surge lane: the surge part")
	var m2 := TwlModel.new()
	m2.add({"id": "tide", "kind": "harmonic", "tier": "measured", "prep": prep, "n": 37})
	_ok(is_nan(TimelineSeaChannels.value_at("sea_surge", m2, local)), "surge lane: NAN without surge")
	var mean := 0.0
	for k in 168:
		mean += res[k]
	mean /= 168.0
	_ok(absf(mean) < 0.3, "surge: the week's mean residual is small (%.3f m)" % mean)
	# Inverse barometer.
	_near(CoastSurge.inverse_barometer(1013.25), 0.0, 1e-12, "IB: 0 at the reference pressure")
	_near(CoastSurge.inverse_barometer(993.25), 0.20, 1e-9, "IB: a 20 hPa low raises the sea 20 cm")
	_near(CoastSurge.inverse_barometer(1033.25), -0.20, 1e-9, "IB: a high lowers it")
	_ok(is_nan(CoastSurge.inverse_barometer(NAN)), "IB: no pressure, no answer")
	var ptext := _read("openmeteo_pmsl_44.62_-124.07_2022_jan.json")
	_ok(CoastSurge.put_pressure(res, y, ptext, true) == 0, "IB: observed hours are kept")
	var ib := CoastSurge.blank_year(y)
	_ok(CoastSurge.put_pressure(ib, y, ptext, true) == 168, "IB: a week of pressure placed")
	_ok(is_finite(ib[i]) and absf(ib[i]) < 0.6, "IB: a plausible value (%.3f m)" % ib[i])
	# Tiers.
	m.add(TwlModel.term_series(CoastSurge.year_t0(2023), 1.0, CoastSurge.blank_year(2023), "surge_2023", "simplified"))
	_ok(m.tier() == "simplified", "tier: an air-pressure surge reads simplified")
	_ok(TwlModel.TIERS.find("simplified") < TwlModel.TIERS.find("modelled"), "tier: simplified is worse than modelled")


func _test_floods_and_severity() -> void:
	var d := CoopsApi.parse_datums(_read("coops_9435380_datums.json"))
	var msl := float((d["values"] as Dictionary)["MSL"])
	var fl := CoastSurge.flood_levels(_read("coops_9435380_floods.json"), d)
	_ok(str(fl["source"]) == "NOS", "floods: NOS's full set over NWS's partial one")
	_near(float(fl["minor"]), 4.537 - msl, 1e-6, "floods: minor about MSL")
	_near(float(fl["major"]), 5.207 - msl, 1e-6, "floods: major about MSL")
	_ok(float(fl["minor"]) < float(fl["moderate"]) and float(fl["moderate"]) < float(fl["major"]), "floods: in order")
	var est := CoastSurge.flood_levels("", d)
	_ok(str(est["source"]) == "estimated", "floods: none published → estimated")
	_near(float(est["minor"]), CoopsApi.datum_about_msl(d, "MHHW") + 0.3, 1e-6, "floods: estimate = MHHW + 0.3 m")
	var one := CoastSurge.flood_levels('{"nws_minor": 5.0}', d)
	_ok(float(one["minor"]) < float(one["moderate"]) and float(one["moderate"]) < float(one["major"]),
		"floods: a single band is completed in order")
	# Severity.
	var a := 1.8
	var b := 2.1
	var c := 2.5
	_near(CoastSurge.severity(a - 0.31, a, b, c), 0.0, 1e-9, "severity: 0 well under minor")
	_near(CoastSurge.severity(a, a, b, c), 0.35, 1e-9, "severity: 0.35 at minor")
	_near(CoastSurge.severity(b, a, b, c), 0.65, 1e-9, "severity: 0.65 at moderate")
	_near(CoastSurge.severity(c, a, b, c), 1.0, 1e-9, "severity: 1 at major")
	_near(CoastSurge.severity(NAN, a, b, c), 0.0, 1e-9, "severity: no level → 0")
	var prev := -1.0
	var mono := true
	var x := 1.0
	while x < 3.0:
		var sv := CoastSurge.severity(x, a, b, c)
		mono = mono and sv >= prev
		prev = sv
		x += 0.01
	_ok(mono, "severity: never falls as the sea rises")
	_ok(CoastSurge.band(2.2, a, b, c) == "moderate" and CoastSurge.band(1.0, a, b, c) == "", "severity: band names")
	_ok(bool(CoastSurge.king_tide(1.185 + 0.3, 1.185, 0.0)["king"]), "king tide: 0.3 m over MHHW")
	_ok(not bool(CoastSurge.king_tide(1.185, 1.185, 0.0)["king"]), "king tide: not at MHHW")
	# The hazard.
	_near(HazardEvaluators.evaluate_storm_surge({}), 0.0, 1e-9, "hazard: no sea, no surge")
	_near(HazardEvaluators.evaluate_storm_surge({"twl_m": c, "flood_minor_m": a, "flood_moderate_m": b,
		"flood_major_m": c}), 1.0, 1e-9, "hazard: major flooding is severity 1")
	var st := HazardEvaluators.state_for("storm_surge", 1.0)
	_ok(HazardState.is_active(st) and bool(st["shelter_required"]), "hazard: a major surge needs shelter")
	_ok(HazardCatalog.is_simulated("storm_surge"), "hazard: storm surge is simulated")
	_ok(bool(CoastRecord.sparse({"surge": false}).get("surge", true)) == false
		and not CoastRecord.sparse({}).has("surge"), "record: surge saved only when off")


class _StubLoader:
	extends Node
	var _built_center_elev := 0.0
	var _detail_vertical_offset := 0.0
	var recs: Array = []

	func _ground_height_at(_x: float, _z: float) -> float:
		return -0.5

	func surface_height_at(_x: float, _z: float) -> float:
		return -0.5

	# A roofed opening (an Earthship) west of x = -90: water_height_at is its roof.
	func water_height_at(x: float, _z: float) -> float:
		return 2.0 if x < -90.0 else -0.5

	func placed_prop_records() -> Array:
		return recs


func _test_submersion() -> void:
	var ld := _StubLoader.new()
	var svc := SeaLevelService.new()
	svc.set("_loader", ld)
	svc.set("_rec", {"on": true})
	svc.set("_coarse", {"sea": true})
	var m := TwlModel.new()
	m.add(TwlModel.term_datum(1.0, "measured"))
	svc.set("_model", m)
	svc.set("_level_m", 1.0)
	# A 3×3 reach mask over ±100 m: reached at -5 m everywhere but a bermed
	# corner (+100, -100) that the sea reaches only over 3 m.
	var sp := PackedFloat32Array([-5, -5, 3, -5, -5, -5, -5, -5, -5])
	svc.set("_spill", sp)
	svc.set("_spill_n", 3)
	svc.set("_spill_half", 100.0)
	svc.set("_spill_ready", true)
	_ok(svc.active(), "submersion: the stub sea is active")
	_near(svc.submersion_m(0.0, 0.0, -0.5), 1.5, 1e-6, "submersion: 1.5 m over open ground")
	_near(svc.prop_submersion_m({"x": 0.0, "z": 0.0, "mount_h_m": 1.0}), 0.5, 1e-6, "submersion: a 1 m mount keeps half of it out")
	_near(svc.prop_submersion_m({"x": 0.0, "z": 0.0, "y_offset": 2.0}), 0.0, 1e-6, "submersion: raised above the sea, dry")
	_near(svc.submersion_m(100.0, -100.0, -0.5), 0.0, 1e-6, "submersion: behind the berm, dry")
	_near(svc.submersion_m(-95.0, 0.0, -0.5), 0.0, 1e-6, "submersion: under a roof, dry")
	svc.set("_level_m", 2.5)
	_ok(svc.submersion_m(-95.0, 0.0, -0.5) > 2.9, "submersion: the sea over the roof floods it")
	svc.set("_level_m", 1.0)
	ld.recs = [{"id": "a", "label": "Pump", "x": 0.0, "z": 0.0}, {"id": "b", "x": 100.0, "z": -100.0},
		{"id": "c", "x": 0.0, "z": 0.0, "stowed_in": "box"}]
	svc.call("_flood_scan")
	var wet: Array = svc.flooded()
	_ok(wet.size() == 1 and str((wet[0] as Dictionary)["id"]) == "a", "flood scan: only the wet prop (stowed crates skipped)")
	svc.free()
	ld.free()
