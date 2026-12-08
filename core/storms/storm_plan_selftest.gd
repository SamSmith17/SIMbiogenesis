extends SceneTree

## Storm plans (offline, F-048 slice 3): choices -> a record, when and how hard the
## site feels it, and the speed "Watch it" runs at.
##   Godot --headless --path . --script core/storms/storm_plan_selftest.gd

const EXPECTED_CHECKS := 58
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
