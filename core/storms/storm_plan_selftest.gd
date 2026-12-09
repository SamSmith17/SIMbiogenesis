extends SceneTree

## Storm plans (offline, F-048 slice 3): choices -> a record, when and how hard the
## site feels it, and the speed "Watch it" runs at.
##   Godot --headless --path . --script core/storms/storm_plan_selftest.gd

const EXPECTED_CHECKS := 103
const H0 := 17758000.0
const SITE := Vector2(1200.0, -800.0)

var _n := 0
var _fails := 0


func _initialize() -> void:
	UnitsPref.reset_for_test(false)
	_test_make()
	_test_summary()
	_test_watch()
	_test_junk()
	_test_squall()
	_test_tornado()
	_test_hurricane()
	_test_cloudburst()
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("STORM PLAN SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String, got: Variant = null) -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL %s%s" % [what, "" if got == null else "  (got %s)" % str(got)])


func _choice(from_deg: float, miss: float = 0.0) -> Dictionary:
	return {"kind": "windstorm", "arrives_abs_h": H0, "from_deg": from_deg, "speed_ms": 20.0,
		"peak_ms": 40.0, "radius_m": 10000.0, "miss_m": miss, "rain_mmh": 10.0, "label": "T"}


func _closest(ev: Dictionary) -> float:
	var best := INF
	var t0 := StormEvent.start_h(ev)
	var t1 := StormEvent.end_h(ev)
	for i in 4001:
		var h := t0 + (t1 - t0) * float(i) / 4000.0
		var s := StormEvent.state_at(ev, h)
		best = minf(best, Vector2(float(s["x"]) - SITE.x, float(s["z"]) - SITE.y).length())
	return best


func _test_make() -> void:
	for deg in [0.0, 90.0, 180.0, 270.0]:
		var ev := StormPlan.make(_choice(deg), SITE)
		_ok(not ev.is_empty() and ev["source"] == "directed", "made from %d" % int(deg))
		var s := StormEvent.state_at(ev, H0)
		_ok(Vector2(float(s["x"]) - SITE.x, float(s["z"]) - SITE.y).length() < 1.0,
			"from %d it is over the site at the asked hour" % int(deg))
		_ok(absf(StormPlan.from_deg(ev) - deg) < 0.01, "and says it comes from %d" % int(deg), StormPlan.from_deg(ev))
		var f := StormEvent.field_at(ev, SITE.x, SITE.y, H0)
		_ok(float(f["w"]) > 0.99, "and the site is in the middle of it")
		var a := StormEvent.field_at(ev, SITE.x, SITE.y, StormEvent.start_h(ev) + 0.001)
		_ok(float(a["w"]) == 0.0, "it starts outside the site")
	_ok(absf(StormPlan.speed_ms(StormPlan.make(_choice(0.0), SITE)) - 20.0) < 0.01, "its speed is kept")
	# Heading south from the north: its right hand is west, so +miss puts it west of the site.
	var r := StormPlan.make(_choice(0.0, 5000.0), SITE)
	var sr := StormEvent.state_at(r, H0)
	_ok(absf(float(sr["x"]) - (SITE.x - 5000.0)) < 1.0 and absf(float(sr["z"]) - SITE.y) < 1.0,
		"+5 km passes to the right of its heading", sr)
	var l := StormPlan.make(_choice(0.0, -5000.0), SITE)
	_ok(absf(float(StormEvent.state_at(l, H0)["x"]) - (SITE.x + 5000.0)) < 1.0, "-5 km passes to the left")
	var e := StormPlan.make(_choice(270.0, 7000.0), SITE)
	_ok(absf(_closest(e) - 7000.0) < 30.0, "the miss distance is measured", _closest(e))
	_ok(StormPlan.make(_choice(45.0), SITE) == StormPlan.make(_choice(45.0), SITE), "deterministic")
	_ok(StormPlan.compass_word(270.0) == "west" and StormPlan.compass_word(359.0) == "north", "compass words")


func _test_summary() -> void:
	var ev := StormPlan.make(_choice(270.0), SITE)
	var s := StormPlan.summary(ev, SITE)
	_ok(bool(s["hits"]), "a direct hit hits")
	_ok(absf(float(s["peak_h"]) - H0) < 0.05, "peak at the asked hour", s["peak_h"])
	_ok(float(s["first_h"]) < H0 and float(s["last_h"]) > H0, "felt before and after")
	_ok(absf(float(s["peak_wind_ms"]) - 40.0) < 0.5, "peak wind 40", s["peak_wind_ms"])
	_ok(absf(float(s["peak_gust_ms"]) - 56.0) < 0.8, "gusts 1.4 times", s["peak_gust_ms"])
	# Brute force: the first and last hours the field replaces the weather.
	var lo := INF
	var hi := -INF
	for i in 6001:
		var h := H0 - 3.0 + 6.0 * float(i) / 6000.0
		if float(StormEvent.field_at(ev, SITE.x, SITE.y, h)["w"]) >= StormPlan.FELT_W:
			lo = minf(lo, h)
			hi = maxf(hi, h)
	_ok(absf(float(s["first_h"]) - lo) < 0.03 and absf(float(s["last_h"]) - hi) < 0.03,
		"first and last match a brute-force scan", [s["first_h"], lo, s["last_h"], hi])
	_ok(float(s["closest_m"]) < 400.0, "closest approach near zero", s["closest_m"])
	var far := StormPlan.make(_choice(270.0, 30000.0), SITE)
	var f := StormPlan.summary(far, SITE)
	_ok(not bool(f["hits"]) and absf(float(f["closest_m"]) - 30000.0) < 400.0, "30 km off it misses", f["closest_m"])
	_ok(absf(float(f["closest_h"]) - H0) < 0.05, "and its closest pass is at the asked hour")
	var edge := StormPlan.summary(StormPlan.make(_choice(270.0, 9000.0), SITE), SITE)
	_ok(bool(edge["hits"]) and float(edge["peak_wind_ms"]) < float(s["peak_wind_ms"]), "grazing it is weaker")
	_ok(StormPlan.words(ev, SITE).contains("From the west") and StormPlan.words(ev, SITE).contains("mph"),
		"a sentence", StormPlan.words(ev, SITE))
	_ok(StormPlan.words(far, SITE).contains("misses"), "a miss says so", StormPlan.words(far, SITE))
	_ok(StormPlan.words({}, SITE) == "", "no record, no sentence")
	_ok(StormPlan.clock_text(24.0 * 3.0 + 14.0 + 5.0 / 60.0) == "14:05", "clock text")


func _test_watch() -> void:
	var ev := StormPlan.make(_choice(270.0), SITE)
	var s := StormPlan.summary(ev, SITE)
	var w := StormPlan.watch(ev, SITE)
	_ok(float(w["start_h"]) < float(s["first_h"]) and float(w["end_h"]) > float(s["last_h"]), "watch covers the passage")
	var scale := float(w["time_scale"])
	var secs := (float(s["last_h"]) - float(s["first_h"])) / scale
	_ok(scale >= StormPlan.WATCH_MIN_SCALE and scale <= StormPlan.WATCH_MAX_SCALE, "scale in range", scale)
	_ok(secs >= 40.0 and secs <= 60.0, "the passage lasts 40 to 60 seconds", secs)
	var slow := StormPlan.make(_choice(270.0), SITE)
	slow = StormPlan.make({"kind": "windstorm", "arrives_abs_h": H0, "speed_ms": 3.0, "radius_m": 2000.0}, SITE)
	var ws := StormPlan.watch(slow, SITE)
	_ok(float(ws["time_scale"]) >= StormPlan.WATCH_MIN_SCALE, "never slower than real time")
	var miss := StormPlan.watch(StormPlan.make(_choice(270.0, 30000.0), SITE), SITE)
	_ok(not miss.is_empty() and float(miss["start_h"]) < H0 and float(miss["end_h"]) > H0, "a miss is watched round its pass")
	_ok(StormPlan.watch({}, SITE).is_empty(), "nothing to watch")
	_ok(StormPlan.watch(ev, SITE) == w, "deterministic")


func _test_junk() -> void:
	_ok(StormPlan.make({"kind": "nope", "arrives_abs_h": H0}, SITE).is_empty(), "unknown kind refused")
	_ok(StormPlan.make({"kind": "windstorm"}, SITE).is_empty(), "no time refused")
	_ok(StormPlan.make({"kind": "windstorm", "arrives_abs_h": NAN}, SITE).is_empty(), "NAN time refused")
	var j := StormPlan.make({"kind": "windstorm", "arrives_abs_h": H0, "from_deg": "x", "speed_ms": INF,
		"peak_ms": -5.0, "radius_m": 1e12, "miss_m": NAN, "rain_mmh": 1e9}, Vector2(NAN, INF))
	_ok(not j.is_empty() and float(j["radius_m"]) <= 1500000.0 and float(j["rain_mmh"]) <= 300.0, "junk is clamped")
	_ok(float(j["peak_ms"]) >= 0.0, "peak not negative")
	var tr: Array = j["track"]
	_ok(is_finite(float(tr[0][1])) and is_finite(float(tr[1][2])), "track finite with a junk site")
	_ok(StormPlan.defaults("windstorm").has("speed_ms") and StormPlan.defaults("nope").is_empty(), "defaults come from the kind")
	_ok(StormPlan.param("windstorm", "peak_ms").size() == 4 and StormPlan.param("windstorm", "zz").is_empty(), "param rows")
	_ok(StormPlan.summary({}, SITE)["hits"] == false, "summary of nothing")
	_ok(StormPlan.speed_ms({}) == 0.0 and StormPlan.from_deg({}) == 0.0, "no track, no speed")
	var big := StormPlan.summary(StormPlan.make({"kind": "windstorm", "arrives_abs_h": H0, "speed_ms": 1.0}, SITE), SITE)
	_ok(bool(big["hits"]), "the slowest storm still sampled")


func _test_squall() -> void:
	var ev := StormPlan.make({"kind": "squall_line", "arrives_abs_h": H0}, SITE)
	_ok(not ev.is_empty() and ev["kind"] == "squall_line" and ev["temp_drop_c"] == 8.0 and ev["pressure_drop_hpa"] == -4.0
		and absf(float(ev["gust_ratio"]) * float(ev["peak_ms"]) - 46.2) < 0.1, "a squall line starts from its own defaults")
	_ok(absf(StormPlan.speed_ms(ev) - 25.0) < 0.01 and absf(StormPlan.from_deg(ev) - 270.0) < 0.01, "from the west at 25 m/s")
	var s := StormPlan.summary(ev, SITE)
	_ok(bool(s["hits"]), "a default line over the site hits it")
	# The front reaches the site (1200, -800) when its middle has gone 0 m past it.
	_ok(absf(float(s["first_h"]) - H0) * 3600.0 < 60.0, "the front arrives within a minute of the asked hour", (float(s["first_h"]) - H0) * 3600.0)
	_ok(absf(float(s["peak_h"]) - H0) * 3600.0 < 200.0, "the peak wind is found at the front", (float(s["peak_h"]) - H0) * 3600.0)
	_ok(float(s["peak_gust_ms"]) > 40.0, "gusts of 40 m/s or more", s["peak_gust_ms"])
	var rl := float(s["rain_last_h"])
	_ok(rl > H0 + 0.5 and rl < float(s["last_h"]) + 0.01, "rain ends well after the front", (rl - H0))
	var w := StormPlan.words(ev, SITE)
	_ok(w.contains("The front arrives at") and w.contains("rain until") and not w.contains("Over the site"), "the words give the front", w)
	_ok(StormPlan.words(StormPlan.make(_choice(270.0), SITE), SITE).contains("Over the site"), "a kind with no front keeps its sentence")
	var wt := StormPlan.watch(ev, SITE)
	_ok(absf(float(wt["start_h"]) - (float(s["peak_h"]) - 0.35)) < 1e-6 and absf(float(wt["end_h"]) - (float(s["peak_h"]) + 0.5)) < 1e-6,
		"watch it runs round the peak, not the whole passage", wt)
	_ok(float(wt["time_scale"]) > 0.01 and float(wt["time_scale"]) <= StormPlan.WATCH_MAX_SCALE, "at a sensible speed", wt["time_scale"])
	var f0 := StormEvent.field_at(ev, SITE.x, SITE.y, StormEvent.start_h(ev) + 0.001)
	_ok(float(f0["w"]) == 0.0 and float(f0.get("cover_w", 0.0)) == 0.0, "it starts far enough out not to be over the site")
	var e1 := StormEvent.state_at(ev, StormEvent.end_h(ev) - 0.001)
	_ok(Vector2(float(e1["x"]) - SITE.x, float(e1["z"]) - SITE.y).length() > 150000.0, "and ends past its trailing rain")
	var miss := StormPlan.summary(StormPlan.make({"kind": "squall_line", "arrives_abs_h": H0, "miss_m": 150000.0}, SITE), SITE)
	_ok(not bool(miss["hits"]), "150 km off the end it misses")
	# The table the report quotes.
	for m: float in [-25.0, -3.0, 1.0, 10.0, 60.0]:
		var f := StormEvent.field_at(ev, SITE.x, SITE.y, H0 + m / 60.0)
		print("table %+4d min  wind %.1f gust %.1f rain %.1f dT %.1f dP %.1f cover %.2f/%.2f w %.2f" % [m,
			(f["wind"] as Vector2).length(), float(f["gust_ms"]), float(f["rain_mmh"]), float(f["temp_d_c"]),
			float(f["pressure_d_hpa"]), float(f["cover"]), float(f.get("cover_w", f["w"])), float(f["w"])])


func _test_tornado() -> void:
	var ev := StormPlan.make({"kind": "tornado", "arrives_abs_h": H0, "from_deg": 225.0, "miss_m": -100.0, "lat": 45.0}, SITE)
	_ok(not ev.is_empty() and float(ev["path_m"]) == 15000.0 and not bool(ev["south"]) and float(ev["gust_ratio"]) == 1.0, "a tornado starts from its own defaults")
	_ok(bool(StormPlan.make({"kind": "tornado", "arrives_abs_h": H0, "lat": -33.0}, SITE)["south"]), "south of the equator it turns the other way")
	_ok(float(StormPlan.make({"kind": "tornado", "arrives_abs_h": H0, "path_m": 40000.0}, SITE)["path_m"]) == 40000.0, "its path length is a choice")
	var tr: Array = ev["track"]
	_ok(Vector2(float((tr[1] as Array)[1]) - float((tr[0] as Array)[1]), float((tr[1] as Array)[2]) - float((tr[0] as Array)[2])).length() >= 120000.0, "the track runs 45 km past its path each side")
	var s := StormPlan.summary(ev, SITE)
	_ok(bool(s["hits"]) and absf(float(s["closest_m"]) - 100.0) < 6.0, "passing 100 m from the site hits it", s["closest_m"])
	_ok(absf(float(s["peak_h"]) - float(s["closest_h"])) * 3600.0 < 15.0 and float(s["peak_wind_ms"]) > 40.0, "the peak is at the closest pass", s["peak_wind_ms"])
	_ok(absf(float(s["closest_h"]) - H0) * 3600.0 < 6.0, "at the hour asked for")
	var w := StormPlan.words(ev, SITE)
	_ok(w.contains("It passes") and w.contains("strongest wind here") and w.contains("(EF"), "the words name the pass and its rating", w)
	print("tornado words: ", w)
	var far := StormPlan.summary(StormPlan.make({"kind": "tornado", "arrives_abs_h": H0, "miss_m": 8000.0}, SITE), SITE)
	_ok(not bool(far["hits"]) and absf(float(far["closest_m"]) - 8000.0) < 100.0, "8 km off it misses and says how far")
	_ok(StormPlan.words(StormPlan.make({"kind": "tornado", "arrives_abs_h": H0, "miss_m": 8000.0}, SITE), SITE).contains("misses"), "and the words say so")
	var ws := StormPlan.watch(ev, SITE)
	_ok(absf(float(ws["start_h"]) - (float(s["peak_h"]) - 0.12)) < 1e-6 and absf(float(ws["end_h"]) - (float(s["peak_h"]) + 0.08)) < 1e-6, "watch it runs round the peak")
	var tbl := [[28.0, -1], [30.0, 0], [38.0, 0], [40.0, 1], [50.0, 2], [62.0, 3], [80.0, 4], [95.0, 5]]
	var ok := true
	for t in tbl:
		ok = ok and StormPlan.ef(float(t[0])) == int(t[1])
	_ok(ok, "the EF table: 65, 86, 111, 136, 166, over 200 mph")
	_ok(StormPlan.words(StormPlan.make(_choice(270.0), SITE), SITE).contains("Over the site"), "other kinds keep their sentence")


func _test_hurricane() -> void:
	var tbl := [[10.0, -1], [20.0, 0], [32.9, 0], [33.0, 1], [43.0, 2], [50.0, 3], [58.0, 4], [70.0, 5], [95.0, 5]]
	var ok := true
	for t in tbl:
		ok = ok and StormPlan.category(float(t[0])) == int(t[1])
	_ok(ok, "the Saffir-Simpson table: 17.5, 33, 43, 50, 58, 70 m/s")
	_ok(StormPlan.category_word(3) == "Category 3 hurricane" and StormPlan.category_word(0) == "Tropical storm", "category words")
	var c := {"kind": "hurricane", "arrives_abs_h": H0, "from_deg": 270.0, "speed_ms": 5.5, "peak_ms": 55.0,
		"radius_m": 30000.0, "rain_mmh": 60.0, "miss_m": 0.0, "lat": 30.0}
	var ev := StormPlan.make(c, SITE)
	_ok(not ev.is_empty() and absf(float(ev["pressure_drop_hpa"]) - 74.0) < 2.0, "the plan gives the wind's central fall", ev.get("pressure_drop_hpa"))
	var tr: Array = ev["track"]
	_ok(Vector2(float((tr[1] as Array)[1]) - float((tr[0] as Array)[1]), float((tr[1] as Array)[2]) - float((tr[0] as Array)[2])).length() >= 1.7e6, "the track runs 900 km past each side")
	var s := StormPlan.summary(ev, SITE)
	_ok(bool(s["hits"]) and bool(s["eye_over"]) and float(s["closest_m"]) < 50.0, "dead on: the eye is over the site", s["closest_m"])
	_ok(float(s["eye_to"]) - float(s["eye_from"]) > 1.0 and float(s["eye_from"]) < float(s["closest_h"]) and float(s["closest_h"]) < float(s["eye_to"]), "for over an hour, round the closest pass")
	_ok(absf(float(s["peak_wind_ms"]) - 55.0) < 3.0, "the strongest wind here is about the peak", s["peak_wind_ms"])
	var w := StormPlan.words(ev, SITE)
	_ok(w.begins_with("Category 3 hurricane. The eye passes over the site about") and w.contains("mph"), "the words say the category and the eye", w)
	print("hurricane words: ", w)
	var miss := StormPlan.make(c.merged({"miss_m": 60000.0}, true), SITE)
	var sm := StormPlan.summary(miss, SITE)
	_ok(bool(sm["hits"]) and not bool(sm["eye_over"]) and absf(float(sm["closest_m"]) - 60000.0) < 500.0, "60 km off the eye passes beside the site", sm["closest_m"])
	var wm := StormPlan.words(miss, SITE)
	_ok(wm.contains("It passes") and wm.contains("to the") and wm.begins_with("Category 3"), "and the words say where", wm)
	var wk := StormPlan.words(StormPlan.make(c.merged({"peak_ms": 40.0}, true), SITE), SITE)
	_ok(wk.begins_with("Category 1 hurricane"), "a 40 m/s one is a Category 1", wk)
	_ok(not bool(StormPlan.summary(StormPlan.make(c.merged({"peak_ms": 30.0}, true), SITE), SITE)["eye_over"]), "a tropical storm has no eye over the site")
	var wt := StormPlan.watch(ev, SITE)
	_ok(absf(float(wt["start_h"]) - (float(s["peak_h"]) - 14.0)) < 1e-6 and absf(float(wt["end_h"]) - (float(s["peak_h"]) + 10.0)) < 1e-6, "watch it runs 14 h before to 10 h after the peak")
	_ok(float(wt["time_scale"]) > 0.2 and float(wt["time_scale"]) <= 1.0, "at a speed the bar allows", wt["time_scale"])
	_ok(absf(StormPlan.speed_ms(ev) - 5.5) < 0.01, "5.5 m/s forward")



func _test_cloudburst() -> void:
	var ev := StormPlan.make({"kind": "cloudburst", "arrives_abs_h": H0}, SITE)
	_ok(not ev.is_empty() and ev["kind"] == "cloudburst" and absf(StormPlan.speed_ms(ev) - 2.0) < 0.01, "a cloudburst starts from its own defaults")
	_ok(absf(float(ev["rain_mmh"]) - 40.0) < 0.01 and float(ev["peak_ms"]) <= 20.0, "40 mm/h, a light wind")
	var s := StormPlan.summary(ev, SITE)
	_ok(bool(s["hits"]) and float(s["last_h"]) - float(s["first_h"]) > 2.0, "it rains over the site for hours", float(s["last_h"]) - float(s["first_h"]))
