extends SceneTree

## Offline deterministic selftest for the METAR cloud layers (F-042 slice 5):
## MetarParse, MetarStations and CloudDeck.merge_observed.
##
## Run: Godot.exe.exe --headless --path . --script core/weather/metar_selftest.gd
##
## No autoloads, no network. Pins: the cover codes in oktas and the feet to
## metres, the edge cases (SKC / CLR / NSC / NCD / CAVOK, VV, ///, CB / TCU), the
## IEM CSV line parser and the time lookup, the cache rule, the nearest station
## for three known coordinates, and the merge: weight 0 changes nothing, an
## automated station's CLR keeps the cirrus, CB forces a CB layer and cells,
## VV forces a fog layer, every output finite.
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test
## function while the suite still prints PASS.

const EXPECTED_CHECKS := 101

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	_test_parse()
	_test_edge_cases()
	_test_csv()
	_test_time_lookup()
	_test_cache_rule()
	_test_stations()
	_test_merge()
	_test_fuzz()
	_check("expected check count", _checks == EXPECTED_CHECKS,
		"ran %d, expected %d: a runtime error aborted a test function, or update EXPECTED_CHECKS" % [_checks, EXPECTED_CHECKS])
	print("metar selftest: %d checks, %d failure(s) -> %s" % [_checks, _fails, "PASS" if _fails == 0 else "FAIL"])
	quit(1 if _fails > 0 else 0)


func _finite_obs(o: Dictionary) -> bool:
	if not is_finite(float(o.get("vv_m", 0.0))):
		return false
	for l in o.get("layers", []):
		if not is_finite(float((l as Dictionary)["base_m"])) or not is_finite(float((l as Dictionary)["cover_oktas"])):
			return false
	return true


func _test_parse() -> void:
	var o := MetarParse.parse("KSEA 051553Z 15005KT 10SM FEW015 SCT040 BKN250 12/08 A3012 RMK AO2 SLP201")
	var l: Array = o["layers"]
	_check("three layers", l.size() == 3)
	_check("FEW is 2 oktas", int(l[0]["cover_oktas"]) == 2)
	_check("SCT is 4 oktas", int(l[1]["cover_oktas"]) == 4)
	_check("BKN is 6 oktas", int(l[2]["cover_oktas"]) == 6)
	_check("OVC is 8 oktas", int(MetarParse.parse("KXXX 010000Z OVC008")["layers"][0]["cover_oktas"]) == 8)
	_check("1500 ft is 457.2 m", is_equal_approx(float(l[0]["base_m"]), 457.2))
	_check("4000 ft is 1219.2 m", is_equal_approx(float(l[1]["base_m"]), 1219.2))
	_check("25000 ft is 7620 m", is_equal_approx(float(l[2]["base_m"]), 7620.0))
	_check("AO2 in the remarks marks an automated station", bool(o["auto"]))
	_check("no AUTO or AO mark is a staffed station",
		not bool(MetarParse.parse("KXXX 010000Z 00000KT 10SM FEW030 10/05 A3000")["auto"]))
	_check("AUTO in the body marks automated", bool(MetarParse.parse("KXXX 010000Z AUTO 00000KT 10SM CLR")["auto"]))
	var cb := MetarParse.parse("KXXX 151915Z 24010KT 6SM TSRA BKN030CB OVC080 25/18 A2990")
	_check("BKN030CB: cb flag", bool(cb["layers"][0]["cb"]) and not bool(cb["layers"][0]["tcu"]))
	_check("BKN030CB: base 914.4 m", is_equal_approx(float(cb["layers"][0]["base_m"]), 914.4))
	_check("TSRA is a weather group", (cb["wx"] as Array).has("TSRA"))
	var tcu := MetarParse.parse("KXXX 151915Z 24010KT 6SM SCT025TCU 25/18 A2990")
	_check("SCT025TCU: tcu flag", bool(tcu["layers"][0]["tcu"]) and not bool(tcu["layers"][0]["cb"]))
	var sorted := MetarParse.parse("KXXX 010000Z OVC100 FEW010")
	_check("layers come out sorted by base", float(sorted["layers"][0]["base_m"]) < float(sorted["layers"][1]["base_m"]))


func _test_edge_cases() -> void:
	for code in ["SKC", "CLR", "NSC", "NCD", "CAVOK"]:
		var o := MetarParse.parse("KXXX 010000Z 00000KT 10SM %s 10/05 A3000" % code)
		_check("%s: no layers, clear flag" % code, (o["layers"] as Array).is_empty() and bool(o["clear"]))
	var vv := MetarParse.parse("KXXX 010000Z 00000KT 1/8SM FG VV002 10/10 A3000")
	_check("VV002 is 200 ft = 60.96 m", is_equal_approx(float(vv["vv_m"]), 60.96))
	_check("VV: no cloud layers", (vv["layers"] as Array).is_empty())
	_check("FG is a weather group", (vv["wx"] as Array).has("FG"))
	_check("VV/// is an obscured sky of unknown depth: 0", float(MetarParse.parse("KXXX VV///")["vv_m"]) == 0.0)
	var unk := MetarParse.parse("KXXX 010000Z AUTO 00000KT 10SM FEW/// BKN035 10/05 A3000")
	_check("FEW/// (height unknown) is left out, BKN035 kept",
		(unk["layers"] as Array).size() == 1 and int(unk["layers"][0]["cover_oktas"]) == 6)
	var lowcase := MetarParse.parse("kxxx 010000z bkn020cb")
	_check("lower case parses", (lowcase["layers"] as Array).size() == 1 and bool(lowcase["layers"][0]["cb"]))
	_check("empty string: nothing", (MetarParse.parse("")["layers"] as Array).is_empty())
	_check("garbage: nothing, finite", _finite_obs(MetarParse.parse("^%$ é BKN BKNxyz OVC9999999 FEW0 //// ,,,")))
	_check("a bare cover word is not a layer", (MetarParse.parse("KXXX BKN OVC")["layers"] as Array).is_empty())


func _test_csv() -> void:
	var line := "BVS,2024-07-01 00:15,KBVS 010015Z AUTO 00000KT 9SM BKN027 BKN070 21/20 A3013 RMK A01"
	var r := MetarParse.parse_csv_line(line)
	var want := float(Time.get_unix_time_from_datetime_dict({"year": 2024, "month": 7, "day": 1, "hour": 0, "minute": 15, "second": 0}))
	_check("csv line: time is UTC unix", float(r["t"]) == want)
	_check("csv line: two layers", (r["obs"]["layers"] as Array).size() == 2)
	_check("csv line: station column", str(r["station"]) == "BVS")
	_check("csv header is skipped", MetarParse.parse_csv_line("station,valid,metar").is_empty())
	_check("csv comment is skipped", MetarParse.parse_csv_line("# DEBUG: something").is_empty())
	_check("csv line with a bad date is skipped", MetarParse.parse_csv_line("BVS,notadate,KBVS 010015Z CLR").is_empty())
	_check("csv line with one comma is skipped", MetarParse.parse_csv_line("BVS,2024-07-01 00:15").is_empty())
	var rem := MetarParse.parse_csv_line("XYZ,2024-07-01 01:00,KXYZ 010100Z OVC010 RMK AO2 SLP100,TEMP")
	_check("commas inside the metar text are kept", not rem.is_empty() and (rem["obs"]["layers"] as Array).size() == 1)
	var text := "station,valid,metar\n" + "\n".join([
		"BVS,2024-07-01 01:15,KBVS 010115Z AUTO FEW065",
		"BVS,2024-07-01 00:15,KBVS 010015Z AUTO BKN027",
		"BVS,2024-07-01 00:55,KBVS 010055Z AUTO CLR",
		"garbage"])
	var rec := MetarParse.parse_csv(text)
	var t: PackedFloat64Array = rec["t"]
	_check("csv: three records, one bad", t.size() == 3 and int(rec["n_bad"]) == 1)
	_check("csv: sorted by time", t[0] < t[1] and t[1] < t[2])
	_check("csv: obs follow their times", (rec["obs"][0]["layers"] as Array).size() == 1 and bool(rec["obs"][1]["clear"]))


func _test_time_lookup() -> void:
	var rec := MetarParse.parse_csv("station,valid,metar\n" + "\n".join([
		"X,2024-07-01 00:00,KXXX 010000Z BKN010",
		"X,2024-07-01 01:00,KXXX 010100Z BKN030",
		"X,2024-07-01 06:00,KXXX 010600Z OVC050"]))
	var t0 := float(rec["t"][0])
	var h := 3600.0
	var mid := MetarParse.at_time(rec["t"], rec["obs"], t0 + 0.5 * h)
	_check("between two reports: blended base",
		absf(float(mid["layers"][0]["base_m"]) - lerpf(304.8, 914.4, 0.5)) < 0.01)
	_check("between two reports: full time weight", float(mid["w_time"]) == 1.0)
	var at := MetarParse.at_time(rec["t"], rec["obs"], t0)
	_check("on a report: that report", absf(float(at["layers"][0]["base_m"]) - 304.8) < 0.01 and float(at["obs_unix"]) == t0)
	var after := MetarParse.at_time(rec["t"], rec["obs"], t0 + 1.0 * h + 1.2 * h)
	_check("1.2 h after the last close report: still used, fading", not after.is_empty()
		and float(after["w_time"]) > 0.0 and float(after["w_time"]) < 1.0)
	_check("3 h from any report: nothing", MetarParse.at_time(rec["t"], rec["obs"], t0 + 3.5 * h).is_empty())
	_check("1.4 h before the first report is in reach, 1.6 h is not",
		not MetarParse.at_time(rec["t"], rec["obs"], t0 - 1.4 * h).is_empty()
		and MetarParse.at_time(rec["t"], rec["obs"], t0 - 1.6 * h).is_empty())
	_check("no records: nothing", MetarParse.at_time(PackedFloat64Array(), [], 5.0).is_empty())
	_check("NAN time: nothing", MetarParse.at_time(rec["t"], rec["obs"], NAN).is_empty())
	var b := MetarParse.blend_obs({"layers": [{"cover_oktas": 8, "base_m": 100.0, "cb": false, "tcu": false}], "auto": true, "vv_m": -1.0, "clear": false, "wx": []},
		{"layers": [], "auto": true, "vv_m": -1.0, "clear": true, "wx": []}, 0.25)
	_check("a layer one report lacks fades with the time weight", is_equal_approx(float(b["layers"][0]["cover_oktas"]), 6.0))


func _test_cache_rule() -> void:
	var now := 1.7e9
	_check("a past month is never stale", not MetarParse.cache_is_stale(2024, 6, 2026, 12, 0.0, now))
	_check("an older year is never stale", not MetarParse.cache_is_stale(2023, 12, 2026, 1, 0.0, now))
	_check("this month, 10 minutes old: fresh", not MetarParse.cache_is_stale(2026, 12, 2026, 12, now - 600.0, now))
	_check("this month, 2 hours old: stale", MetarParse.cache_is_stale(2026, 12, 2026, 12, now - 7200.0, now))
	_check("cache path", MetarParse.cache_path("kbvs", 2024, 7) == "user://weather_cache/metar/KBVS_2024_07_v1.csv")
	var url := MetarParse.request_url("bvs", 2024, 7, 1.75e9)
	_check("url carries the station and dates only", url.contains("station=BVS") and url.contains("year1=2024&month1=7&day1=1")
		and url.contains("year2=2024&month2=8&day2=1") and not url.contains("lat") and not url.contains("lon"))
	var cur := Time.get_datetime_dict_from_unix_time(1750000000)
	var url2 := MetarParse.request_url("BVS", int(cur["year"]), int(cur["month"]), 1750000000.0)
	_check("the end date never passes tomorrow", url2.contains("day2=%d" % int(Time.get_datetime_dict_from_unix_time(1750000000 + 86400)["day"])))
	_check("an IEM request names both report types", url.contains("report_type=3") and url.contains("report_type=4")
		and url.contains("tz=Etc/UTC") and url.contains("format=onlycomma"))


func _test_stations() -> void:
	var rows := MetarStations.parse_table(FileAccess.get_file_as_string(MetarStations.TABLE_PATH))
	_check("the table has thousands of rows", rows.size() > 3000, str(rows.size()))
	var mv := MetarStations.nearest(48.4224, -122.3340, rows)   # Mount Vernon WA
	_check("Mount Vernon WA: Skagit Regional KBVS, within 25 km", str(mv.get("icao", "")) == "KBVS"
		and float(mv.get("dist_km", 99.0)) < 25.0, str(mv))
	var wal := MetarStations.nearest(33.3583, -115.7289, rows)   # Bombay Beach CA
	_check("Bombay Beach CA: a station within 60 km (KTRM / KIPL class)", not wal.is_empty() and float(wal["dist_km"]) < 60.0, str(wal))
	var lon := MetarStations.nearest(51.5, -0.12, rows)   # London
	_check("London: a station within 40 km (EGLL / EGLC / EGWU class)", not lon.is_empty() and str(lon["icao"]).begins_with("EG")
		and float(lon["dist_km"]) < 40.0, str(lon))
	_check("mid-ocean: no station", MetarStations.nearest(0.0, -140.0, rows).is_empty())
	_check("NAN coordinates: no station", MetarStations.nearest(NAN, 5.0, rows).is_empty())
	_check("by ICAO", str(MetarStations.by_icao("ksea", rows).get("iem_id", "")) == "SEA")
	_check("by ICAO, unknown", MetarStations.by_icao("ZZZZ", rows).is_empty())
	_check("the NWS gives KBVS: the IEM id is BVS", str(MetarStations.by_icao("KBVS", rows).get("iem_id", "")) == "BVS")
	_check("haversine: one degree of latitude is 111.2 km", absf(MetarStations.distance_km(10.0, 20.0, 11.0, 20.0) - 111.2) < 0.3)
	_check("distance weight: full at 25 km", MetarStations.spatial_weight(25.0) == 1.0 and MetarStations.spatial_weight(0.0) == 1.0)
	_check("distance weight: none at 60 km, half at 42.5", MetarStations.spatial_weight(60.0) == 0.0
		and is_equal_approx(MetarStations.spatial_weight(42.5), 0.5) and MetarStations.spatial_weight(500.0) == 0.0)
	_check("table parser skips short and bad rows",
		MetarStations.parse_table("icao,lat,lon,elev_m,network,iem_id\nAAAA,1,2,3,N,AAA\nBAD,x,y,3,N,B\nshort,1").size() == 1)


func _inferred() -> Dictionary:
	# A fair-weather deck: cumulus low, cirrus high.
	return {"layers": [
		{"genus": CloudDeck.Genus.CU, "base_m": 1500.0, "top_m": 2400.0, "cover": 0.4, "org": CloudDeck.Org.CELLS, "seed": 1},
		{"genus": CloudDeck.Genus.CI, "base_m": 9000.0, "top_m": 10000.0, "cover": 0.5, "org": CloudDeck.Org.STREAKS, "seed": 2}],
		"cells": [], "source": "proxy", "inferred": true, "total_cover": 0.7}


func _obs(text: String) -> Dictionary:
	var o := MetarParse.parse(text)
	o["station"] = "KXXX"
	o["obs_unix"] = 1.7e9
	return o


func _has_genus(deck: Dictionary, g: int) -> bool:
	for l in deck.get("layers", []):
		if int((l as Dictionary)["genus"]) == g:
			return true
	return false


func _deck_finite(deck: Dictionary) -> bool:
	for l in deck.get("layers", []):
		var ld: Dictionary = l
		for k in ["base_m", "top_m", "cover"]:
			if not is_finite(float(ld[k])):
				return false
	for c in deck.get("cells", []):
		for k in (c as Dictionary).keys():
			var v: Variant = (c as Dictionary)[k]
			if (v is float) and not is_finite(v):
				return false
	return is_finite(float(deck.get("total_cover", 0.0))) and (deck.get("layers", []) as Array).size() <= CloudDeck.MAX_LAYERS


func _test_merge() -> void:
	var inf := _inferred()
	var o := _obs("KXXX 010000Z AUTO 00000KT 10SM BKN030 20/10 A3000 RMK AO2")
	_check("weight 0 returns the inferred deck unchanged", CloudDeck.merge_observed(inf, o, 0.0) == inf)
	_check("no report returns the inferred deck unchanged", CloudDeck.merge_observed(inf, {}, 1.0) == inf)
	_check("a NAN weight changes nothing", CloudDeck.merge_observed(inf, o, NAN) == inf)
	var m := CloudDeck.merge_observed(inf, o, 1.0)
	_check("source metar with the station and time", str(m["source"]) == "metar" and str(m["station"]) == "KXXX" and float(m["obs_unix"]) == 1.7e9)
	_check("not inferred any more", not bool(m["inferred"]))
	_check("BKN030 replaces the cumulus: a 914 m Sc layer, cover 0.75",
		_has_genus(m, CloudDeck.Genus.SC) and not _has_genus(m, CloudDeck.Genus.CU))
	var sc: Dictionary = (m["layers"] as Array)[0]
	_check("the layer is at the reported base", absf(float(sc["base_m"]) - 914.4) < 0.01 and absf(float(sc["cover"]) - 0.75) < 1e-6)
	_check("an automated station leaves the inferred cirrus", _has_genus(m, CloudDeck.Genus.CI))
	var clr := CloudDeck.merge_observed(inf, _obs("KXXX 010000Z AUTO 00000KT 10SM CLR 20/10 A3000 RMK AO2"), 1.0)
	_check("CLR from an automated station removes the cumulus", not _has_genus(clr, CloudDeck.Genus.CU))
	_check("CLR from an automated station does not remove the cirrus", _has_genus(clr, CloudDeck.Genus.CI))
	var half := CloudDeck.merge_observed(inf, o, 0.5)
	var cu_cover := 0.0
	for l in half["layers"]:
		if int((l as Dictionary)["genus"]) == CloudDeck.Genus.CU:
			cu_cover = float((l as Dictionary)["cover"])
	_check("weight 0.5 keeps half the cumulus and half the Sc", absf(cu_cover - 0.2) < 1e-6 and _has_genus(half, CloudDeck.Genus.SC))
	# CB.
	var cbo := _obs("KXXX 151915Z 24010KT 6SM TSRA BKN030CB 25/18 A2990")
	var sample := {"lat_deg": 48.0, "local_hour": 12.0, "doy": 196.0, "sun_sin_alt": 0.8, "t_c": 25.0, "td_c": 18.0,
		"precip_mmh": 4.0, "cc": 0.9}
	var cbd := CloudDeck.merge_observed(inf, cbo, 1.0, {"sample": sample, "abs_hour": 1000.5, "site_seed": 7, "lat_deg": 48.0})
	_check("CB forces a cumulonimbus layer", _has_genus(cbd, CloudDeck.Genus.CB))
	var cbl: Dictionary = {}
	for l in cbd["layers"]:
		if int((l as Dictionary)["genus"]) == CloudDeck.Genus.CB:
			cbl = l
	_check("the CB sits at the reported base, tops out high", absf(float(cbl["base_m"]) - 914.4) < 0.01 and float(cbl["top_m"]) > 8000.0)
	_check("the CB layer is drawn as towers", int(cbl["org"]) == CloudDeck.Org.TOWERS)
	var cells: Array = cbd["cells"]
	_check("a CB deck has cells at the reported base", not cells.is_empty() and absf(float((cells[0] as Dictionary)["base_m"]) - 914.4) < 0.01)
	_check("cells are a pure function of the hour", CloudDeck.merge_observed(inf, cbo, 1.0, {"sample": sample, "abs_hour": 1000.5, "site_seed": 7})["cells"] == cells)
	_check("without a sample there are no cells, the layer still is CB",
		(CloudDeck.merge_observed(inf, cbo, 1.0)["cells"] as Array).is_empty() and _has_genus(CloudDeck.merge_observed(inf, cbo, 1.0), CloudDeck.Genus.CB))
	# An automated station cannot name a cloud type: the inferred towers stand, at its base.
	var storm_inf := inf.duplicate(true)
	(storm_inf["layers"] as Array)[0]["genus"] = CloudDeck.Genus.CB
	storm_inf["cells"] = [{"x_m": 1000.0, "z_m": -9000.0, "base_m": 1200.0, "top_m": 10000.0, "radius_m": 4000.0, "genus": CloudDeck.Genus.CB, "maturity": 0.9, "id": 1}]
	var auto_ctx := {"sample": sample, "abs_hour": 1000.5, "site_seed": 7, "lat_deg": 48.0}
	var autod := CloudDeck.merge_observed(storm_inf, _obs("KXXX 152000Z AUTO 00000KT 10SM BKN030 20/10 A3000 RMK AO2"), 1.0, auto_ctx)
	_check("an automated station's low layer keeps the inferred CB", _has_genus(autod, CloudDeck.Genus.CB))
	_check("and the towers stand at the reported base",
		not (autod["cells"] as Array).is_empty() and absf(float(((autod["cells"] as Array)[0] as Dictionary)["base_m"]) - 914.4) < 0.01)
	var staffd := CloudDeck.merge_observed(storm_inf, _obs("KXXX 152000Z 00000KT 10SM BKN030 20/10 A3000"), 1.0, auto_ctx)
	_check("a staffed station that names no CB removes the inferred one", not _has_genus(staffd, CloudDeck.Genus.CB) and (staffd["cells"] as Array).is_empty())
	var tsd := CloudDeck.merge_observed(inf, _obs("KXXX 152000Z AUTO 00000KT 5SM TSRA BKN030 20/10 A3000 RMK AO2"), 1.0, auto_ctx)
	_check("a reported thunderstorm makes the lowest layer a CB", _has_genus(tsd, CloudDeck.Genus.CB) and not (tsd["cells"] as Array).is_empty())
	var tcud := CloudDeck.merge_observed(inf, _obs("KXXX 151915Z SCT025TCU 20/10"), 1.0)
	_check("TCU forces towering cumulus", _has_genus(tcud, CloudDeck.Genus.TCU))
	# VV.
	var vvd := CloudDeck.merge_observed(inf, _obs("KXXX 010000Z 00000KT 1/8SM FG VV002 10/10 A3000"), 1.0)
	_check("VV forces a stratus layer near the ground", _has_genus(vvd, CloudDeck.Genus.ST) and float((vvd["layers"] as Array)[0]["base_m"]) < 100.0)
	_check("VV cover is nearly full", float((vvd["layers"] as Array)[0]["cover"]) > 0.9)
	# A staffed station that reports a high layer replaces the inferred cirrus.
	var staffed := CloudDeck.merge_observed(inf, _obs("KXXX 010000Z 00000KT 10SM SCT250 10/05 A3000"), 1.0)
	_check("a report with a high layer replaces the inferred high layers", _has_genus(staffed, CloudDeck.Genus.CI)
		and absf(float(((staffed["layers"] as Array)[0] as Dictionary)["base_m"]) - 7620.0) < 0.01)
	# Layers amounts are cumulative: FEW + BKN is 6/8 in all.
	var cum := CloudDeck.merge_observed(CloudDeck.blank(), _obs("KXXX 010000Z FEW010 BKN040"), 1.0)
	_check("a reported total is the sky closed: FEW + BKN adds up to 6/8", absf(float(cum["total_cover"]) - 0.75) < 1e-6)
	_check("at most three layers", (CloudDeck.merge_observed(CloudDeck.blank(),
		_obs("KXXX 010000Z FEW010 SCT020 BKN040 OVC080"), 1.0)["layers"] as Array).size() <= CloudDeck.MAX_LAYERS)
	_check("merge on a blank deck is finite", _deck_finite(cum))
	_check("describe names the station and the time", CloudDeck.describe(m).contains("Observed at KXXX ")
		and CloudDeck.describe(m).ends_with("UTC."), CloudDeck.describe(m))


func _test_fuzz() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var ok := true
	var words := ["FEW", "SCT", "BKN", "OVC", "VV", "CLR", "SKC", "///", "CB", "TCU", "AUTO", "RMK", "AO2", "010", "999", "-RA", "FG", "/"]
	for i in 200:
		var s := ""
		for j in rng.randi_range(0, 8):
			var w: String = words[rng.randi() % words.size()]
			if rng.randf() < 0.5:
				w += str(rng.randi_range(0, 999)).pad_zeros(3)
			s += w + " "
		var o := MetarParse.parse(s)
		ok = ok and _finite_obs(o)
		var m := CloudDeck.merge_observed(_inferred(), o, rng.randf() * 1.2 - 0.1, {"sample": {"cc": 0.5, "t_c": 20.0}, "abs_hour": float(i), "site_seed": i})
		ok = ok and _deck_finite(m)
	_check("200 random reports: parser and merge stay finite", ok)
