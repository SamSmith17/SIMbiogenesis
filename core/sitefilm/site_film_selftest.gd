extends SceneTree
## Godot --headless --path . --script core/sitefilm/site_film_selftest.gd   (--import first)
## The site report film's pure half: the timeline, the year's clock, the three power cuts.

const EXPECTED_CHECKS := 37
var _n := 0
var _bad := 0


func _ok(c: bool, what: String) -> void:
	_n += 1
	if not c:
		_bad += 1
		print("FAIL: ", what)


func _init() -> void:
	_timeline()
	_year()
	_backup()
	_tubes()
	_ok(_n + 1 == EXPECTED_CHECKS, "ran %d checks, expected %d" % [_n + 1, EXPECTED_CHECKS])
	print("site_film_selftest: %s (%d checks, %d failed)" % ["PASS" if _bad == 0 else "FAIL", _n, _bad])
	quit(0 if _bad == 0 else 1)


func _timeline() -> void:
	var a := SiteFilm.timeline(SiteFilm.defaults(), true)
	var b := SiteFilm.timeline(SiteFilm.defaults(), false)
	_ok(a.size() == SiteFilm.CHAPTERS.size(), "every chapter with a house")
	_ok(b.size() == a.size() - 1, "no x-ray without one")
	var t := 0.0
	var joined := true
	for c: Dictionary in a:
		joined = joined and is_equal_approx(float(c["t0"]), t)
		t += float(c["dur"])
	_ok(joined, "chapters follow each other")
	_ok(SiteFilm.seconds(a) > 120.0 and SiteFilm.seconds(a) < 240.0, "two to four minutes")
	_ok(str(a[0]["id"]) == "space" and str(a[-1]["id"]) == "end", "from space to the end")
	var sk := SiteFilm.defaults()
	sk["film_skip"] = ["solar"]
	_ok(SiteFilm.timeline(sk, true).size() == a.size() - 1, "a chapter can be left out")
	var rs := 0.0
	for s: Array in SiteFilm.REPORT_STEPS:
		rs += float(s[1])
	for c: Array in SiteFilm.CHAPTERS:
		if c[0] == "report":
			_ok(is_equal_approx(rs, float(c[1])), "the report's steps fill its chapter")
		if c[0] == "solar":
			_ok(SiteFilm.SOLAR_MONTH_S * 12.0 < float(c[1]) - 8.0, "the solar year total gets its time")
	_ok(str(SiteFilm.report_step(0.0)["id"]) == "ratings" and str(SiteFilm.report_step(33.9)["id"]) == "wind", "report steps in order")
	for c: Array in SiteFilm.CHAPTERS:
		if str(c[2]).to_lower().contains("tour"):
			_ok(false, "never called a tour")


func _year() -> void:
	_ok(SiteFilm.days_in(2026) == 365 and SiteFilm.days_in(2028) == 366, "days in a year")
	var a := SiteFilm.year_hour(2026, 9.5, 0.0)
	var b := SiteFilm.year_hour(2026, 9.5, 1.0)
	_ok(is_equal_approx(fposmod(a, 24.0), 9.5), "starts at the start hour")
	_ok(absf((b - a) - (364.0 * 24.0 + 24.0)) < 0.001, "one year and one whole day of drift")
	_ok(absf(fposmod(SiteFilm.year_hour(2026, 9.5, 0.5), 24.0) - 21.5) < 0.1, "half way it is twelve hours later in the day")
	var rises := true
	var last := -1.0
	for i in 800:
		var h := SiteFilm.year_hour(2026, 9.5, float(i) / 799.0)
		rises = rises and h > last
		last = h
	_ok(rises, "the clock only runs forward")
	var ga := SiteFilm.year_hour(2026, 9.5, 1.0)
	var gb := SiteFilm.month_hour(2026, 6, 15.0, 15.0, 0.0)
	_ok(is_equal_approx(SiteFilm.glide_hour(ga, gb, 0.0), ga) and is_equal_approx(SiteFilm.glide_hour(ga, gb, 1.0), gb), "a glide keeps its ends")
	var calm := true
	for i in 101:
		var hd := fposmod(SiteFilm.glide_hour(ga, gb, float(i) / 100.0), 24.0)
		calm = calm and hd > 9.4 and hd < 15.1
	_ok(calm, "months go by without a night")
	calm = true
	for i in 600:
		var x0 := SiteFilm.solar_hour(2026, float(i) * 0.02)
		var x1 := SiteFilm.solar_hour(2026, float(i + 1) * 0.02)
		calm = calm and absf(fposmod(x1, 24.0) - fposmod(x0, 24.0)) < 0.4 and x1 > x0 - 1.0
	_ok(calm, "the sun swings over and back through the months, no jumps")
	var c := CelestialClock.new()
	var d: Dictionary = c.call("abs_hours_to_date", SiteFilm.year_start_h(2026) + 12.0)
	_ok(int(d["year"]) == 2026 and int(d["month"]) == 1 and int(d["day"]) == 1, "the game's calendar agrees: %s" % d)
	d = c.call("abs_hours_to_date", SiteFilm.month_hour(2026, 7, 8.0, 18.0, 0.0))
	_ok(int(d["month"]) == 7 and int(d["day"]) == 15, "the 15th of a month")


func _backup() -> void:
	var wk := HouseOutageTest.estimate_week()
	var r := SiteFilmBackup.run({}, wk)
	var n: Dictionary = r["none"]
	var g: Dictionary = r["battery"]
	var t: Dictionary = r["tandem"]
	for k: String in ["none", "battery", "tandem"]:
		var x: Dictionary = r[k]
		print("  %s: min %.1f C, heat %.1f h, generator %s h, %s L, began %s, ended %s" % [k, x["min_c"], x["heat_h"], x.get("gen_h", "-"),
			x.get("fuel_used_l", "-"), x.get("began", "-"), x.get("ended", "-")])
	_ok(float(n["min_c"]) < 8.0, "with nothing the house goes cold")
	_ok(float(g["heat_h"]) > 5.0 and float(g["heat_h"]) < 30.0, "a battery alone buys hours, not days")
	_ok(float(g["min_c"]) < 10.0 and float(g["min_c"]) >= float(n["min_c"]), "then the house goes cold too")
	_ok(float(t["min_c"]) > 19.0, "the pair keeps it warm")
	_ok(float(t["gen_h"]) < 36.0, "the engine is off more than half the time")
	var same := (t["began"] as PackedFloat32Array).size() >= 3
	for v: float in t["began"]:
		same = same and absf(v - SiteFilmBackup.START_AT) < 0.015
	_ok(same, "every charge starts at the same level")
	same = true
	for v: float in t["ended"]:
		same = same and absf(v - SiteFilmBackup.STOP_AT) < 0.03
	_ok(same, "and stops at the same level")
	_ok(float(t["min_soc_kwh"]) > 0.15 * float(t["cap_kwh"]), "the battery never runs flat")
	var tab := SiteFilmBackup.pace(t["gen"], 6.7, 77.0)
	_ok(absf(SiteFilmBackup.paced_hour(tab, 6.7, 77.0, 0.0) - 6.7) < 0.01 and absf(SiteFilmBackup.paced_hour(tab, 6.7, 77.0, 1.0) - 77.0) < 0.01, "the paced clock keeps its ends")
	var fwd := true
	var was := 0.0
	for i in 501:
		var x := SiteFilmBackup.paced_hour(tab, 6.7, 77.0, float(i) / 500.0)
		fwd = fwd and x >= was
		was = x
	_ok(fwd, "and only runs forward")
	_ok(not SiteFilmBackup.flag(n["on"], 20.0) and SiteFilmBackup.flag(n["on"], 3.0), "nothing: dark after the cut")
	_ok(SiteFilmBackup.flag(g["on"], 8.0) and not SiteFilmBackup.flag(g["on"], 60.0), "battery: on at first, dark by day three")
	_ok(SiteFilmBackup.flag(t["on"], 6.2), "pair: no dark minutes")
	_ok(SiteFilmBackup.run({}, wk)["tandem"]["fuel_l"] == t["fuel_l"], "the same twice")


func _tubes() -> void:
	var doc := {"runs": [{"svc": "power", "path": [[0, 0, 0], [0, 2, 0], [3, 2, 0]]}, {"svc": "hot", "path": [[0, 0, 0], [1, 0, 0]]}]}
	var b := SiteFilmRuns.build(HouseDoc.normalize(doc).merged(doc, true))
	_ok((b["rows"] as Array).size() == 2 and is_equal_approx(float(b["rows"][0]["metres"]), 5.0), "tubes per service with their length")
	var pl := {"meter": Vector3(0, 1.5, 0), "out": Vector3(0, 0, -1), "wall_top": 3.0}
	var sp := SiteFilmRuns.service_path(pl, Vector3(0, 0, -20))
	_ok(sp[0].y > 5.0 and sp[0].distance_to(Vector3(0, sp[0].y, -20)) < 1.5 and sp[-1].distance_to(pl["meter"]) < 0.1, "the service runs from the pole to the meter: %s %s" % [sp[0], sp[-1]])
	_ok(SiteFilmRuns.group_of("vent") == "drain" and SiteFilmRuns.group_of("gas") == "gas" and SiteFilmRuns.group_of("cold") == "cold", "service groups")
	(b["node"] as Node).free()
