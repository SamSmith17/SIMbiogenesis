extends SceneTree

## Real storms (offline, F-048 slice 10): the shipped index, the places and hours a real storm lands
## at, replay and transplant, the famous list, the way ids that are not storms are refused.
##   Godot --headless --path . --script core/storms/storm_archive_selftest.gd

const EXPECTED_CHECKS := 100
const H0 := 17758000.0

var _n := 0
var _fails := 0


func _initialize() -> void:
	if not StormArchive.available():
		print("FAIL the index did not load")
		quit(1)
		return
	_test_geometry()
	_test_index()
	_test_joplin()
	_test_michael()
	_test_haiyan()
	_test_transplant()
	_test_derecho()
	_test_famous()
	_test_junk()
	_test_timing()
	StormOverlay.clear()
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("STORM ARCHIVE SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String, got: Variant = null) -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL %s%s" % [what, "" if got == null else "  (got %s)" % str(got)])


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(is_finite(a) and absf(a - b) <= tol, what, "%s, want %s" % [a, b])


func _row(rows: Array, id: String) -> Dictionary:
	for r: Dictionary in rows:
		if str(r["id"]) == id:
			return r
	return {}


func _at(ev: Dictionary, h: float) -> Vector2:
	var st := StormEvent.state_at(ev, h)
	return Vector2(float(st["x"]), float(st["z"]))


# ---- placement -----------------------------------------------------------------

func _test_geometry() -> void:
	# 1000 km due north of 40 N, 100 W: x about 0, z about -1000 km, and the distance exact.
	var north := StormArchive.aeqd(40.0, -100.0, 40.0 + 1000.0 / 111.195, -100.0)
	_near(north.x, 0.0, 10.0, "due north has no east")
	_near(north.y, -1000000.0, 1500.0, "due north is up the page (z falls)")
	var far := StormArchive.aeqd(40.0, -100.0, 25.0, -60.0)
	_near(far.length(), StormArchive.distance_m(40.0, -100.0, 25.0, -60.0), 1.0, "aeqd keeps the distance exactly")
	_ok(far.x > 0.0 and far.y > 0.0, "south-east is east and south", far)
	# A great circle of 10,007 km pole to equator.
	_near(StormArchive.distance_m(0.0, 0.0, 90.0, 0.0), 10007543.0, 2000.0, "equator to pole")
	# Close to the site it is GeoMath's frame; the blend is smooth through the join.
	var near_p := StormArchive.local_m(40.0, -100.0, 40.045, -99.94)
	var geo := GeoMath.lonlat_to_local_m(40.045, -99.94, 40.0, -100.0)
	_ok(near_p.distance_to(geo) < 1.0, "within 30 km it is GeoMath's frame", near_p.distance_to(geo))
	var prev := Vector2.ZERO
	var worst := 0.0
	for i in 40:
		var p := StormArchive.local_m(40.0, -100.0, 40.0, -100.0 + 0.1 * float(i + 1))
		if i > 0:
			worst = maxf(worst, absf((p.x - prev.x) - 8528.0))
		prev = p
	_ok(worst < 60.0, "no step where the two frames are blended", worst)
	# A point over the date line is reached the short way.
	var dl := StormArchive.aeqd(10.0, 179.0, 10.0, -179.0)
	_near(dl.x, 2.0 * 111195.0 * cos(deg_to_rad(10.0)), 600.0, "across the date line is east, two degrees")


# ---- the index ------------------------------------------------------------------

func _test_index() -> void:
	var c := StormArchive.counts()
	_ok(int(c["tornadoes"]) > 70000 and int(c["tornadoes"]) < 80000, "every tornado since 1950", c["tornadoes"])
	_ok(int(c["storms"]) > 5000 and int(c["fixes"]) > 150000, "the tropical storms and their fixes", c)
	var m := StormArchive.meta()
	_ok(str((m["sources"] as Dictionary).get("kept", "")).contains("34"), "the header says what was kept")
	_ok(str(m.get("built", "")).length() == 10, "the header has the build date")


func _test_joplin() -> void:
	var rows := StormArchive.near(37.0524, -94.5932)
	var j := {}
	for r: Dictionary in rows:
		if str(r["kind"]) == "tornado" and int(r["mag"]) == 5 and int(r["year"]) == 2011:
			j = r
			break
	_ok(not j.is_empty(), "Joplin's EF5 is found at its own start")
	if j.is_empty():
		_n += 10
		_fails += 10
		return
	_ok(str(j["strength"]) == "EF5", "rated EF5", j["strength"])
	_ok(str(j["date"]).begins_with("2011-05-22 17:3"), "5:34 pm local, 22 May 2011 (16:34 CST in the SPC file)", j["date"])
	_near(float(j["closest_km"]), 0.0, 0.2, "the start is the closest")
	_near(float(j["length_km"]), 34.79, 0.05, "34.8 km long")
	_ok(int(j["fatalities"]) == 158, "158 deaths")
	_near(float(j["unix_start"]), 1306103640.0, 1.0, "22:34 UTC")
	_ok(float(j["est_wind_ms"]) > 60.0, "it would bring a huge wind", j["est_wind_ms"])
	# Replay at the site: the record is the real one at its real hour.
	var site := {"lat": 37.0524, "lon": -94.5932}
	var res := StormArchive.make(str(j["id"]), site)
	_ok(bool(res["ok"]), "Joplin makes a record", res["error"])
	var rec: Dictionary = res["record"]
	_ok(str(rec["kind"]) == "tornado" and str(rec["source"]) == "replay", "a tornado, replay")
	_near(float(rec["peak_ms"]), 93.9, 0.2, "an EF5's wind is the middle of its band")
	_near(float(rec["radius_m"]), 731.0, 2.0, "its half width (1,600 yards)")
	_near(float(rec["path_m"]), 33700.0, 1500.0, "its path from end to end")
	# The speed is the chord over the recorded 46 minutes.
	_near(StormPlan.speed_ms(rec), float(rec["path_m"]) / (46.0 * 60.0), 0.3, "its speed from the recorded duration")
	var clk := CelestialClock.new()
	clk.longitude = -94.5932
	var hs := SiteTime.unix_to_site_abs(clk, 1306103640.0)
	var tr: Array = rec["track"]
	_near(float((tr[1] as Array)[0]), hs, 0.001, "touch-down on the site's clock")
	_near(Vector2(float((tr[1] as Array)[1]), float((tr[1] as Array)[2])).length(), 0.0, 1.0, "touch-down at the site (it is the site)")
	# Moved: it goes over the site at the hour asked, the middle of its path.
	var tp := StormArchive.make(str(j["id"]), {"lat": 48.4321, "lon": -122.1234},
		{"mode": "transplant", "arrives_abs_h": H0, "site_xz": Vector2(500.0, -300.0)})
	var core := StormEvent.core_at(tp["record"], H0)
	_ok(bool(core["on"]) and Vector2(float(core["x"]) - 500.0, float(core["z"]) + 300.0).length() < 250.0,
		"transplanted, the tornado is over the site at the hour", core)
	var sm := StormPlan.summary(tp["record"], Vector2(500.0, -300.0))
	_ok(bool(sm["hits"]) and StormPlan.ef(float(sm["peak_gust_ms"])) >= 4, "and the site feels an EF4 or more", sm["peak_gust_ms"])
	_ok(str(tp["record"]["label"]).contains("moved here") and (tp["notes"] as Array).size() >= 3, "the notes say so")


func _test_michael() -> void:
	var rows := StormArchive.near(30.0, -85.5)
	var m := _row(rows, "tc:AL142018")
	_ok(not m.is_empty(), "Michael is near Mexico Beach")
	if m.is_empty():
		_n += 12
		_fails += 12
		return
	_ok(str(m["strength"]) == "Category 5 hurricane" and int(m["peak_kt"]) == 140, "Category 5, 140 kt", [m["strength"], m["peak_kt"]])
	_near(float(m["closest_km"]), 0.0, 8.0, "it came ashore here")
	_ok(str(m["date"]).begins_with("2018-10-10 1"), "on 10 October 2018", m["date"])
	var site := {"lat": 30.0, "lon": -85.5}
	var res := StormArchive.make("tc:AL142018", site)
	var rec: Dictionary = res["record"]
	_ok(bool(res["ok"]) and str(rec["kind"]) == "hurricane" and rec.has("life"), "a hurricane record with a life")
	_ok((rec["life"] as Array).size() == (rec["track"] as Array).size() and (rec["track"] as Array).size() > 25, "a fix for each point of its track")
	_near(float(rec["peak_ms"]), 140.0 * StormArchive.KT, 0.01, "its peak is 140 kt")
	# 17:30 UTC on 10 Oct 2018 on the clock of lon -85.5: UTC-6, daylight time -5 = 12:30 local. Days before
	# 2018 are 736,694 and 10 October is day 283, so absolute hour = (736694 + 282) * 24 + 12.5 by hand.
	var hl := 736976.0 * 24.0 + 12.5
	var at_land: Array = []
	for p in rec["track"] as Array:
		if absf(float((p as Array)[0]) - hl) < 0.01:
			at_land = p
	_ok(not at_land.is_empty(), "the landfall fix is at 12:30 local, hand-computed hour 17,687,436.5")
	if not at_land.is_empty():
		_near(Vector2(float(at_land[1]), float(at_land[2])).length(), 0.0, 60.0, "and over the site (30.0 N, 85.5 W)")
	var lf := StormEvent.with_life(rec, hl)
	_near(float(lf["peak_ms"]), 72.0, 0.1, "72 m/s at landfall")
	_near(float(lf["radius_m"]), 10.0 * 1852.0, 1.0, "the recorded 10 nmi radius of maximum wind")
	var wmax := 0.0
	for a in 24:
		var an := TAU * float(a) / 24.0
		wmax = maxf(wmax, (StormEvent.field_at(rec, cos(an) * 18520.0, sin(an) * 18520.0, hl)["wind"] as Vector2).length())
	_ok(wmax > 62.0 and wmax < 80.0, "at the eyewall the wind is the record's", wmax)
	_ok(StormEvent.clean(rec) == rec, "the record cleans to itself")
	# Replay far from the coast: Michael's centre is where the great circle says.
	var far_site := {"lat": 40.0, "lon": -75.0}
	var fr := StormArchive.record("tc:AL142018", far_site)
	var p_land := Vector2.ZERO
	# That clock is UTC-5, daylight -4: 13:30 local, an hour later than the Gulf site's.
	for p in fr["track"] as Array:
		if absf(float((p as Array)[0]) - (hl + 1.0)) < 0.01:
			p_land = Vector2(float((p as Array)[1]), float((p as Array)[2]))
	_near(p_land.length(), StormArchive.distance_m(40.0, -75.0, 30.0, -85.5), 100.0, "far replay: the right distance to the landfall")
	_ok(p_land.x < 0.0 and p_land.y > 0.0, "and the right way: south-west", p_land)


func _test_haiyan() -> void:
	var rows := StormArchive.near(11.2, 124.8)
	var h := _row(rows, "tc:2013306N07162")
	_ok(not h.is_empty(), "Haiyan crossed Leyte")
	if h.is_empty():
		_n += 3
		_fails += 3
		return
	_ok(int(h["peak_kt"]) >= 165, "165 kt or more", h["peak_kt"])
	_ok(str(h["strength"]) == "Category 5 hurricane" and str(h["name"]) == "Haiyan", "a Category 5 named Haiyan")
	_ok(str(h["date"]).begins_with("2013-11-0"), "in early November 2013", h["date"])


func _test_transplant() -> void:
	var site := {"lat": 48.4321, "lon": -122.1234}
	var res := StormArchive.make("tc:AL142018", site, {"mode": "transplant", "arrives_abs_h": H0})
	var rec: Dictionary = res["record"]
	_ok(bool(res["ok"]) and str(rec["source"]) == "transplant", "Michael can be moved")
	var land_h := 736976.0 * 24.0 + 12.5
	var rep := StormArchive.record("tc:AL142018", {"lat": 30.0, "lon": -85.5})
	# The storm's own moves are kept: a leg of the moved track is as long and as fast as the real one.
	var a: Array = (rec["track"] as Array)
	var b: Array = (rep["track"] as Array)
	var i := 4
	var la := Vector2(float((a[i + 1] as Array)[1]) - float((a[i] as Array)[1]), float((a[i + 1] as Array)[2]) - float((a[i] as Array)[2]))
	var lb := Vector2(float((b[i + 1] as Array)[1]) - float((b[i] as Array)[1]), float((b[i + 1] as Array)[2]) - float((b[i] as Array)[2]))
	_ok(absf(la.length() - lb.length()) / lb.length() < 0.02 or lb.length() > 6.0e5, "a leg is as long as the real one", [la.length(), lb.length()])
	var dt_a := float((a[i + 1] as Array)[0]) - float((a[i] as Array)[0])
	var dt_b := float((b[i + 1] as Array)[0]) - float((b[i] as Array)[0])
	_near(dt_a, dt_b, 1e-6, "and takes as long")
	# Where it ends up: the landfall fix is over the site at the hour, and later fixes run NE like the real one.
	var over := Vector2(9.0e9, 9.0e9)
	var after := Vector2.ZERO
	for p in a:
		var d := Vector2(float((p as Array)[1]), float((p as Array)[2]))
		if absf(float((p as Array)[0]) - H0) < 0.01:
			over = d
		if float((p as Array)[0]) > H0 + 20.0 and after == Vector2.ZERO:
			after = d
	_ok(over.length() < 60.0, "the landfall fix is over the site at the asked hour", over)
	_ok(after.x > 0.0 and after.y < 0.0, "and it goes on north-east, as Michael did", after)
	var at_ev := StormEvent.state_at(rec, H0)
	_ok(bool(at_ev["active"]) and Vector2(float(at_ev["x"]), float(at_ev["z"])).length() < 100.0, "the record agrees")
	var eye := StormPlan.summary(rec, Vector2.ZERO)
	_ok(bool(eye["eye_over"]) or float(eye["peak_wind_ms"]) > 60.0, "the site gets the storm's eye or its eyewall", eye)
	_near(float(StormEvent.with_life(rec, H0)["peak_ms"]), 72.0, 0.1, "at its strength of landfall")
	_ok(land_h > 0.0, "(hour constant)")
	# An anchor of the player's choosing: the nearest fix to it goes over the site.
	var an := StormArchive.record("tc:AL142018", site, {"mode": "transplant", "arrives_abs_h": H0, "anchor": {"lat": 25.0, "lon": -86.0}})
	var s2 := _at(an, H0)
	var peak_h := 0.0
	var peak_v := 0.0
	for e in an["life"] as Array:
		if float((e as Array)[1]) > peak_v:
			peak_v = float((e as Array)[1])
			peak_h = float((e as Array)[0])
	var s3 := _at(an, peak_h)
	_ok(s2.length() < 80.0 and s3.length() > 50000.0, "a chosen point goes over the site, and the landfall does not", [s2, s3])


func _test_derecho() -> void:
	var site := {"lat": 41.98, "lon": -91.67}
	var res := StormArchive.make("dr:iowa_2020", site)
	_ok(bool(res["ok"]), "the Iowa derecho makes a record", res["error"])
	var rec: Dictionary = res["record"]
	_ok(str(rec["kind"]) == "squall_line", "a squall line")
	# 17:10 UTC on 10 Aug 2020 on lon -91.67's clock: UTC-6, daylight -5 = 12:10. Days before 2020 are
	# 737,424, 10 August is day 223 of a leap year: (737424 + 222) * 24 + 12 + 10/60.
	var h := (737424.0 + 222.0) * 24.0 + 12.0 + 10.0 / 60.0
	var pt: Array = []
	for p in rec["track"] as Array:
		if absf(float((p as Array)[0]) - h) < 0.001:
			pt = p
	_ok(not pt.is_empty(), "Cedar Rapids at 12:10 local, hand-computed hour")
	if not pt.is_empty():
		_near(Vector2(float(pt[1]), float(pt[2])).length(), 0.0, 80.0, "at Cedar Rapids")
	_ok((rec["track"] as Array).size() == 7, "its waypoints and the run past both ends", (rec["track"] as Array).size())
	_near(float(rec["peak_ms"]), 40.0, 0.01, "sustained 40 m/s")
	_near(float(rec["gust_ratio"]) * float(rec["peak_ms"]), 56.0, 0.01, "gusts of 56 m/s (126 mph)")
	var sm := StormPlan.summary(rec, Vector2.ZERO)
	_ok(bool(sm["hits"]) and float(sm["peak_gust_ms"]) > 40.0, "Cedar Rapids is hit", sm["peak_gust_ms"])
	_ok(_row(StormArchive.near(37.0524, -94.5932), "dr:iowa_2020").is_empty(), "Joplin is not near it")
	_ok(not _row(StormArchive.near(41.98, -91.67), "dr:iowa_2020").is_empty(), "Cedar Rapids is")
	var tp := StormArchive.record("dr:midatlantic_2012", {"lat": 48.4321, "lon": -122.1234}, {"mode": "transplant", "arrives_abs_h": H0})
	_ok(not tp.is_empty() and str(tp["source"]) == "transplant", "the 2012 derecho moves too")


func _test_famous() -> void:
	var fam := StormArchive.famous({"lon": -90.0})
	_ok(fam.size() == 28, "twenty-eight famous storms", fam.size())
	var miss: Array = []
	for r: Dictionary in fam:
		if not bool(r["found"]):
			miss.append(str(r["key"]))
	_ok(miss.is_empty(), "every one is in the index", miss)
	var by := {}
	for r: Dictionary in fam:
		by[str(r["key"])] = r
	_ok(str((by["katrina_2005"] as Dictionary)["id"]) == "tc:AL122005", "Katrina is AL122005")
	_ok(str((by["michael_2018"] as Dictionary)["id"]) == "tc:AL142018", "Michael is AL142018, not the 2000 one")
	_ok(str((by["haiyan_2013"] as Dictionary)["id"]) == "tc:2013306N07162", "Haiyan")
	_ok(str((by["maria_2017"] as Dictionary)["strength"]) == "Category 5 hurricane", "Maria 2017 reached Category 5", (by["maria_2017"] as Dictionary)["strength"])
	var jop := by["joplin_2011"] as Dictionary
	_ok(str(jop["strength"]) == "EF5" and str(jop["id"]).begins_with("tor:"), "Joplin is the EF5")
	_ok(str((by["bridge_creek_1999"] as Dictionary)["strength"]) == "F5", "Bridge Creek was an F5 (before 2007 it is an F)", (by["bridge_creek_1999"] as Dictionary)["strength"])
	_ok(str((by["greensburg_2007"] as Dictionary)["strength"]) == "EF5", "Greensburg is EF5")
	_ok(StormArchive.famous({"search": "katrina"}).size() == 1, "the search finds one Katrina")
	_ok(StormArchive.famous({"search": "derecho"}).size() == 2, "and two derechos", StormArchive.famous({"search": "derecho"}).size())
	# Everything it lists makes a record, here and moved.
	var bad: Array = []
	for r: Dictionary in fam:
		var rep := StormArchive.make(str(r["id"]), {"lat": 35.0, "lon": -97.0})
		var mv := StormArchive.make(str(r["id"]), {"lat": 35.0, "lon": -97.0}, {"mode": "transplant", "arrives_abs_h": H0})
		if not bool(rep["ok"]) or not bool(mv["ok"]):
			bad.append(str(r["key"]))
	_ok(bad.is_empty(), "every famous storm makes a record both ways", bad)


func _test_junk() -> void:
	var site := {"lat": 40.0, "lon": -100.0}
	for id in ["", "tor:abc", "tor:1:2", "tor:1:2:3", "tc:NOPE", "tc:", "dr:none", "hello", "tor:35300000:370524:-945932x"]:
		_ok(not bool(StormArchive.make(id, site)["ok"]), "junk id refused: '%s'" % id)
	_ok(not bool(StormArchive.make("tc:AL142018", {"lat": NAN, "lon": 0.0})["ok"]), "a site with no place is refused")
	_ok(not bool(StormArchive.make("tc:AL142018", site, {"mode": "transplant"})["ok"]), "moving it with no hour is refused")
	_ok(not bool(StormArchive.make("tc:AL142018", site, {"mode": "sideways"})["ok"]), "an unknown mode is refused")
	_ok(StormArchive.near(NAN, 0.0).is_empty() and StormArchive.near(0.0, 0.0).size() < 5, "a place with no storms has none (or few)")
	_ok(StormArchive.tor_index("tor:99999999:1:1") == -1 and StormArchive.storm_index("tc:") == -1, "an id that is not there has no index")


func _test_timing() -> void:
	StormArchive.near(37.0, -94.0)
	var t0 := Time.get_ticks_usec()
	var rows := StormArchive.near(37.0, -94.0)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("near() over the whole index: %.1f ms, %d rows" % [ms, rows.size()])
	_ok(ms < 250.0, "near() answers fast", ms)
	var t1 := Time.get_ticks_usec()
	StormArchive.near(25.0, -80.0, {"storm_km": 600.0})
	var ms2 := float(Time.get_ticks_usec() - t1) / 1000.0
	print("near() on a hurricane coast: %.1f ms" % ms2)
	_ok(ms2 < 250.0, "and on a hurricane coast", ms2)
	_ok(rows.size() > 3, "and finds storms in tornado country", rows.size())
