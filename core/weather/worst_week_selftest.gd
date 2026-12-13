extends SceneTree

## Worst-week finder (F-009 slice 1): pure ranking of solar+wind drought, coldest
## snap, and longest cloudy run in one hourly year.
##
## Run (--import first for class_name WorstWeek):
##   Godot.exe.exe --headless --path . --script core/weather/worst_week_selftest.gd
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test
## function while the suite still prints PASS.

const EXPECTED_CHECKS := 40

const YEAR := 2025
const HOURS := 8760
const _WS := preload("res://core/weather_service.gd")

var _fails := 0
var _checks := 0


func _initialize() -> void:
	_test_planted_year()
	_test_uniform_year()
	_test_determinism()
	_test_hand_drought_score()
	_test_scorecard()
	_check("expected check count", _checks == EXPECTED_CHECKS,
		"ran %d, expected %d" % [_checks, EXPECTED_CHECKS])
	print("WORST WEEK SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _checks])
	quit(1 if _fails > 0 else 0)


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _hourly(fill: Callable) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(HOURS)
	for i in HOURS:
		a[i] = fill.call(i)
	return a


func _series(hour_fill: Callable) -> Dictionary:
	return {
		"year": YEAR,
		"shortwave_radiation": _hourly(func(i: int) -> float: return (hour_fill.call(i) as Vector4).x),
		"wind_speed_10m": _hourly(func(i: int) -> float: return (hour_fill.call(i) as Vector4).y),
		"temperature_2m": _hourly(func(i: int) -> float: return (hour_fill.call(i) as Vector4).z),
		"cloud_cover": _hourly(func(i: int) -> float: return (hour_fill.call(i) as Vector4).w),
	}


func _planted_series() -> Dictionary:
	const SW_BASE := 500.0
	const WIND_KMH := 36.0
	const TEMP_BASE := 10.0
	const CLOUD_BASE := 10.0
	const DROUGHT_DOY := 50
	const COLD_DOY := 150
	const CLOUDY_DOY := 250
	const CLOUDY_LEN := 25
	return _series(func(i: int) -> Vector4:
		var doy := i / 24
		var sw := SW_BASE
		var w := WIND_KMH
		var t := TEMP_BASE
		var c := CLOUD_BASE
		if doy >= DROUGHT_DOY and doy < DROUGHT_DOY + WorstWeek.WINDOW_DAYS:
			sw = 0.0
			w = 0.0
		if doy >= COLD_DOY and doy < COLD_DOY + WorstWeek.WINDOW_DAYS:
			t = -20.0
		if doy >= CLOUDY_DOY and doy < CLOUDY_DOY + CLOUDY_LEN:
			c = 85.0
		return Vector4(sw, w, t, c)
	)


func _uniform_series() -> Dictionary:
	return _series(func(_i: int) -> Vector4:
		return Vector4(100.0, 18.0, 5.0, 30.0)
	)


func _test_planted_year() -> void:
	var r := WorstWeek.rank(_planted_series())
	var d: Dictionary = r["solar_wind_drought"]
	var c: Dictionary = r["coldest_snap"]
	var cl: Dictionary = r["longest_cloudy"]
	_check("drought window length", int(d.get("length_days", 0)) == WorstWeek.WINDOW_DAYS)
	_check("drought starts doy 50", int(d.get("doy0", -1)) == 50,
		"got doy0=%s score=%s" % [str(d.get("doy0")), str(d.get("score"))])
	_check("drought score is 0", is_equal_approx(float(d.get("score", NAN)), 0.0),
		"got %s" % str(d.get("score")))
	_check("coldest window length", int(c.get("length_days", 0)) == WorstWeek.WINDOW_DAYS)
	_check("coldest starts doy 150", int(c.get("doy0", -1)) == 150)
	_check("coldest mean -20 C", is_equal_approx(float(c.get("score", NAN)), -20.0))
	_check("longest cloudy length 25", int(cl.get("length_days", 0)) == 25)
	_check("longest cloudy starts doy 250", int(cl.get("doy0", -1)) == 250)
	_check("cloudy score is length", is_equal_approx(float(cl.get("score", NAN)), 25.0))
	var md: Vector2i = _WS.month_day_from_doy0(50, false)
	_check("drought month/day", int(d.get("month", 0)) == md.x and int(d.get("day", 0)) == md.y)


func _test_uniform_year() -> void:
	var r := WorstWeek.rank(_uniform_series())
	var d: Dictionary = r["solar_wind_drought"]
	var c: Dictionary = r["coldest_snap"]
	var cl: Dictionary = r["longest_cloudy"]
	_check("uniform drought not empty", not d.is_empty())
	_check("uniform drought earliest tie", int(d.get("doy0", -1)) == 0)
	_check("uniform drought score 14", is_equal_approx(float(d.get("score", NAN)), 14.0))
	_check("uniform coldest earliest tie", int(c.get("doy0", -1)) == 0)
	_check("uniform coldest mean 5", is_equal_approx(float(c.get("score", NAN)), 5.0))
	_check("uniform no cloudy days", int(cl.get("length_days", -1)) == 0)
	_check("uniform cloudy score 0", is_equal_approx(float(cl.get("score", NAN)), 0.0))


func _test_determinism() -> void:
	var s := _planted_series()
	var a := WorstWeek.rank(s)
	var b := WorstWeek.rank(s)
	_check("deterministic drought doy", int(a["solar_wind_drought"]["doy0"]) == int(b["solar_wind_drought"]["doy0"]))
	_check("deterministic coldest doy", int(a["coldest_snap"]["doy0"]) == int(b["coldest_snap"]["doy0"]))
	_check("deterministic cloudy doy", int(a["longest_cloudy"]["doy0"]) == int(b["longest_cloudy"]["doy0"]))


func _joined(sc: Dictionary) -> String:
	return "\n".join(PackedStringArray(sc.get("lines", [])))


## F-009 slice 2: the card's sentences for the frozen year.
func _test_scorecard() -> void:
	var sc := WorstWeek.scorecard(_planted_series())
	var lines: Array = sc["lines"]
	_check("scorecard loaded", bool(sc["loaded"]))
	_check("scorecard three lines", lines.size() == 3, "got %d" % lines.size())
	_check("scorecard names the year", int(sc["year"]) == YEAR
		and str(sc["heading"]).contains("2025"), str(sc["heading"]))
	# doy0 50 / 150 / 250 in a common year: Feb 20, May 31, Sep 8.
	var drought := str(lines[0])
	var cold := str(lines[1])
	var cloudy := str(lines[2])
	_check("drought sentence: date and 7 days",
		drought.contains("Feb 20") and drought.contains("7 days"), drought)
	_check("coldest sentence: date and mean",
		cold.contains("May 31") and cold.contains("-20.0 °C"), cold)
	_check("cloudy sentence: date and 25 days",
		cloudy.contains("Sep 8") and cloudy.contains("25 days"), cloudy)
	_check("sentence dates agree with the calendar helper",
		WorstWeek.MONTH_ABBR[(_WS.month_day_from_doy0(150, false) as Vector2i).x - 1] == "May")
	var all_text := _joined(sc) + str(sc["heading"])
	for banned in ["1-in-20", "survive", "loss of load"]:
		_check("scorecard avoids '%s'" % banned, not all_text.to_lower().contains(banned), all_text)
	# A year with no cloudy day says so plainly.
	var calm := WorstWeek.scorecard(_uniform_series())
	_check("no-cloud year says no cloudy stretch",
		str(calm["lines"][2]).begins_with("No cloudy stretch"), str(calm["lines"][2]))
	# Nothing loaded: the not-loaded sentence, no crash.
	var none := WorstWeek.scorecard({})
	_check("empty series is not loaded", not bool(none["loaded"]))
	_check("empty series gives the not-loaded sentence",
		(none["lines"] as Array).size() == 1
		and str(none["lines"][0]).contains("not loaded yet"), _joined(none))
	var short := WorstWeek.scorecard({"year": YEAR,
		"shortwave_radiation": PackedFloat32Array([1.0, 2.0]),
		"wind_speed_10m": PackedFloat32Array([1.0, 2.0]),
		"temperature_2m": PackedFloat32Array([1.0, 2.0]),
		"cloud_cover": PackedFloat32Array([1.0, 2.0])})
	_check("under a week of data is not loaded", not bool(short["loaded"]))


func _test_hand_drought_score() -> void:
	# One 7-day window: sun 0, wind 0 → score 0. One normal day: sun 12000 Wh/m²,
	# wind proxy 24*(10 m/s)³ = 24000; year max equals those → daily resource 2.
	var s := _planted_series()
	var r := WorstWeek.rank(s)
	var d: Dictionary = r["solar_wind_drought"]
	var daily_sun_max := 500.0 * 24.0
	var wind_ms := 36.0 / 3.6
	var daily_wind_max := 24.0 * wind_ms * wind_ms * wind_ms
	var one_day_res := daily_sun_max / daily_sun_max + daily_wind_max / daily_wind_max
	_check("pinned daily resource unit", is_equal_approx(one_day_res, 2.0))
	var expected_bad := 0.0
	var expected_good := one_day_res * float(WorstWeek.WINDOW_DAYS)
	_check("hand bad week", is_equal_approx(float(d.get("score", NAN)), expected_bad))
	var alt := 0.0
	for k in WorstWeek.WINDOW_DAYS:
		alt += one_day_res
	_check("hand good week", is_equal_approx(alt, expected_good))
	_check("bad beats good", float(d.get("score", NAN)) < alt - 0.01)
	_check("cloud threshold pinned", is_equal_approx(WorstWeek.CLOUDY_DAILY_MEAN_PCT, 70.0))
	_check("window days pinned", WorstWeek.WINDOW_DAYS == 7)