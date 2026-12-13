extends SceneTree

## WeatherService: which dataset answers for an instant (offline).
##   Godot --headless --path . --script core/weather/weather_service_selftest.gd
##
## The place (one world's weather never reaches the next: the 84 F December
## night at Bemis Hall, 2026-12-07), a predicted hour becoming the analysis and
## then the settled archive, the years either side of New Year, stand-in years
## said to be stand-ins, sums of the hour before, wind bearings, retry waits,
## the words for each source and the estimate used when there is nothing.

const EXPECTED_CHECKS := 69

const BEMIS := Vector2(42.4277, -71.3024)
const PORTUGAL := Vector2(40.44, -8.09)

var WS: GDScript = null
var _n := 0
var _fails := 0
var _fake_script: GDScript = null


func _initialize() -> void:
	WS = load("res://core/weather_service.gd")
	_fake_script = GDScript.new()
	_fake_script.source_code = "extends Node\nvar clock\nvar year := 2026\nvar month := 12\nvar day := 7\nvar day_time := 22.0\nvar latitude := 0.0\nvar longitude := 0.0\n"
	_fake_script.reload()
	_test_other_place()
	_test_forecast_to_archive()
	_test_generated_then_real()
	_test_new_year()
	_test_stand_in()
	_test_hour_sums()
	_test_bearings()
	_test_kept_years()
	_test_small_rules()
	_test_words()
	_test_estimate()
	_test_records_retry()
	WS.set("now_unix_override", -1.0)
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("WEATHER SERVICE SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String, got: Variant = null) -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL %s%s" % [what, "" if got == null else "  (got %s)" % str(got)])


# --- fixtures -------------------------------------------------------------------

## Unix time of a UTC date and hour.
static func _u(y: int, m: int, d: int, h: float = 0.0) -> float:
	return float(Time.get_unix_time_from_datetime_dict({"year": y, "month": m, "day": d,
		"hour": 0, "minute": 0, "second": 0})) + h * 3600.0


func _now(y: int, m: int, d: int, h: float = 0.0) -> void:
	WS.set("now_unix_override", _u(y, m, d, h))


## A service at a place, with a clock on UTC (longitude 0) unless told.
func _service(at: Vector2, year: int, clock_lon: float = 0.0) -> Node:
	var m := Node.new()
	m.set_script(_fake_script)
	var clk := CelestialClock.new()
	clk.longitude = clock_lon
	clk.auto_dst = false
	m.set("clock", clk)
	m.set("year", year)
	m.set("latitude", at.x)
	m.set("longitude", at.y)
	var ws: Node = WS.new()
	ws.set("_main_node", m)
	ws.set("_sim_year", year)
	ws.call("_note_site", at.x, at.y)
	return ws


func _free(ws: Node) -> void:
	(ws.get("_main_node") as Node).free()
	ws.free()


static func _series(n: int, f: Callable, names: Array) -> Dictionary:
	var out := {}
	for k in names:
		var a := []
		a.resize(n)
		for i in n:
			a[i] = f.call(i)
		out[k] = a
	return out


static func _year_json(year: int, v: float, names: Array = ["temperature_2m", "cloud_cover"]) -> String:
	var n := 8784 if (year % 4 == 0 and year % 100 != 0) or year % 400 == 0 else 8760
	return JSON.stringify({"utc_offset_seconds": 0, "hourly": _series(n, func(_i: int) -> float: return v, names)})


static func _forecast_json(first: String, n: int, f: Callable, names: Array = ["temperature_2m", "cloud_cover"]) -> String:
	var h := _series(n, f, names)
	h["time"] = [first]
	return JSON.stringify({"utc_offset_seconds": 0, "hourly": h})


# --- tests ----------------------------------------------------------------------

func _test_other_place() -> void:
	_now(2026, 12, 8, 3.0)
	var ws := _service(PORTUGAL, 2026)
	ws.parse_archive_json(_year_json(2025, 11.0), PORTUGAL.x, PORTUGAL.y, 2025, int(_u(2026, 3, 1)))
	# Generated 2026 made in Portugal, as the player's was.
	var made := PackedFloat32Array()
	made.resize(8760)
	made.fill(29.0)
	ws.set("_generated", {2026: {"temperature_2m": made, "cloud_cover": made}})
	ws.set("_gen_lat", PORTUGAL.x)
	ws.set("_gen_lon", PORTUGAL.y)
	ws.set("_gen_world", WorldPaths.active_world_id())
	_ok(bool(ws.covers(PORTUGAL.x, PORTUGAL.y)), "a generated year covers its own place")
	var rev := int(ws.get("data_rev"))

	# The next world.
	var main := ws.get("_main_node") as Node
	main.set("latitude", BEMIS.x)
	main.set("longitude", BEMIS.y)
	ws.call("_note_site", BEMIS.x, BEMIS.y)
	_ok(int(ws.get("data_rev")) > rev, "changing place moves data_rev")
	_ok(not bool(ws.covers(BEMIS.x, BEMIS.y)) and not bool(ws.has_data()), "nothing of Portugal's covers Massachusetts")
	_ok(is_nan(float(ws.temperature_c(12, 10, 22.0))), "no weather reads NAN, never the last place's", ws.temperature_c(12, 10, 22.0))
	_ok(not bool(ws.has_generated()), "the generated year stayed behind")
	_ok(str(ws.get_sample_source(12, 10, 22.0)) == "none", "its source is none")

	# The forecast alone is enough to count as weather.
	ws.parse_forecast_json(_forecast_json("2026-11-24T00:00", 720, func(_i: int) -> float: return 4.6),
		BEMIS.x, BEMIS.y, "2026-12-08", int(_u(2026, 12, 8, 2.0)))
	_ok(bool(ws.covers(BEMIS.x, BEMIS.y)), "the forecast alone covers the place")
	_ok(is_equal_approx(float(ws.temperature_c(12, 10, 22.0)), 4.6), "and the night is 4.6 C (40 F), not 29 (84 F)",
		ws.temperature_c(12, 10, 22.0))
	_ok(int(ws.full_year_of(BEMIS.x, BEMIS.y)) == 0, "a forecast is not a whole year")
	ws.parse_archive_json(_year_json(2025, 9.0), BEMIS.x, BEMIS.y, 2025, int(_u(2026, 3, 1)))
	_ok(int(ws.full_year_of(BEMIS.x, BEMIS.y)) == 2025, "the archive year is")
	_ok(int(ws.full_year_of(PORTUGAL.x, PORTUGAL.y)) == 0, "for its own place only")
	_free(ws)


## One hour's value as real time goes by: predicted, then analysed, then settled.
func _test_forecast_to_archive() -> void:
	var ws := _service(BEMIS, 2026)
	var start := _u(2026, 11, 24)
	_now(2026, 12, 7, 12.0)
	ws.parse_forecast_json(_forecast_json("2026-11-24T00:00", 720, func(_i: int) -> float: return 10.0),
		BEMIS.x, BEMIS.y, "2026-12-07", int(_u(2026, 12, 7, 11.0)))
	var cy_n := int((_u(2026, 12, 7, 24.0) - _u(2026, 1, 1)) / 3600.0)
	var arch := JSON.stringify({"utc_offset_seconds": 0, "hourly": _series(cy_n, func(_i: int) -> float: return 20.0, ["temperature_2m"])})
	ws.parse_current_year_json(arch, BEMIS.x, BEMIS.y, 2026, int(_u(2026, 12, 7, 10.0)))
	var info: Dictionary = ws.sample_info(12, 9, 12.0)
	_ok(float(ws.temperature_c(12, 9, 12.0)) == 10.0 and str(info["source"]) == "forecast", "an hour ahead is the forecast", info)
	_ok(absf(float(info["ahead_h"]) - 48.0) < 0.01, "48 h ahead of now", info["ahead_h"])
	info = ws.sample_info(12, 6, 12.0)
	_ok(float(ws.temperature_c(12, 6, 12.0)) == 10.0 and str(info["source"]) == "forecast" and float(info["ahead_h"]) < 0.0,
		"yesterday is the model's analysis, not the archive's unsettled tail", info)
	info = ws.sample_info(11, 28, 12.0)
	_ok(float(ws.temperature_c(11, 28, 12.0)) == 20.0 and str(info["source"]) == "archive_current",
		"nine days ago is the settled archive", info)
	_ok(float(ws.temperature_c(5, 1, 12.0)) == 20.0, "May is this year's archive, not last year's")
	info = ws.sample_info(12, 30, 12.0)
	_ok(str(info["source"]) == "none", "past the forecast with no archive there is nothing", info)

	# Ten days on, with a fresh archive, the very same hour is history.
	_now(2026, 12, 17, 12.0)
	var n2 := int((_u(2026, 12, 18) - _u(2026, 1, 1)) / 3600.0)
	ws.parse_current_year_json(JSON.stringify({"utc_offset_seconds": 0,
		"hourly": _series(n2, func(_i: int) -> float: return 21.0, ["temperature_2m"])}), BEMIS.x, BEMIS.y, 2026, int(_u(2026, 12, 17, 10.0)))
	_ok(float(ws.temperature_c(12, 9, 12.0)) == 21.0 and str(ws.get_sample_source(12, 9, 12.0)) == "archive_current",
		"ten days later the predicted hour reads the archive", ws.temperature_c(12, 9, 12.0))
	# The forecast in memory is ten days old: even an unsettled archive beats it.
	_ok(float(ws.temperature_c(12, 15, 12.0)) == 21.0, "a fresh archive beats a ten-day-old forecast", ws.temperature_c(12, 15, 12.0))
	_ok(start < _u(2026, 12, 9), "(the window holds that hour)")
	_free(ws)


func _test_generated_then_real() -> void:
	var ws := _service(BEMIS, 2026)
	_now(2026, 12, 7, 12.0)
	var made := PackedFloat32Array()
	made.resize(8760)
	made.fill(30.0)
	ws.set("_generated", {2026: {"temperature_2m": made}})
	ws.set("_gen_lat", BEMIS.x)
	ws.set("_gen_lon", BEMIS.y)
	ws.set("_gen_world", WorldPaths.active_world_id())
	ws.set("_gen_start_year", 2026)
	ws.set("_gen_effective_hoy", 0)
	ws.parse_forecast_json(_forecast_json("2026-11-24T00:00", 720, func(_i: int) -> float: return 10.0),
		BEMIS.x, BEMIS.y, "2026-12-07", int(_u(2026, 12, 7, 11.0)))
	_ok(float(ws.temperature_c(12, 10, 12.0)) == 10.0, "the real forecast beats a generated scenario for ten days", ws.temperature_c(12, 10, 12.0))
	_ok(float(ws.temperature_c(12, 20, 12.0)) == 30.0 and str(ws.get_sample_source(12, 20, 12.0)) == "generated",
		"past that the scenario stands", ws.temperature_c(12, 20, 12.0))
	_ok(float(ws.temperature_c(12, 1, 12.0)) == 10.0, "an hour that has gone by is never the made-up one", ws.temperature_c(12, 1, 12.0))
	_ok(is_nan(float(ws.surface_pressure_hpa(12, 20, 12.0))), "what the generator does not make is unknown")
	_free(ws)


func _test_new_year() -> void:
	_now(2027, 1, 2, 12.0)
	var ws := _service(BEMIS, 2027)
	# A window over New Year whose value is its hour.
	ws.parse_forecast_json(_forecast_json("2026-12-20T00:00", 720, func(i: int) -> float: return float(i) * 0.1),
		BEMIS.x, BEMIS.y, "2027-01-02", int(_u(2027, 1, 2, 11.0)))
	_ok(absf(float(ws.temperature_c(12, 31, 23.0, 2026)) - 28.7) < 1e-3, "31 December with its year", ws.temperature_c(12, 31, 23.0, 2026))
	_ok(absf(float(ws.temperature_c(1, 1, 0.0, 2027)) - 28.8) < 1e-3, "1 January with its year", ws.temperature_c(1, 1, 0.0, 2027))
	_ok(absf(float(ws.temperature_c(12, 31, 23.5, 2026)) - 28.75) < 1e-3, "no step at midnight")
	_ok(is_nan(float(ws.temperature_c(12, 31, 23.0, 2027))), "31 December of the year that begins is not that night")
	# The year left at 0 is the clock's.
	_ok(absf(float(ws.temperature_c(1, 1, 0.0)) - 28.8) < 1e-3, "no year = the clock's")
	# Rain over the last day, across midnight.
	ws.parse_forecast_json(_forecast_json("2026-12-20T00:00", 720, func(_i: int) -> float: return 2.0, ["temperature_2m", "precipitation"]),
		BEMIS.x, BEMIS.y, "2027-01-02", int(_u(2027, 1, 2, 11.0)))
	_ok(absf(float(ws.rain_24h_mm(1, 1, 6.0, 2027)) - 48.0) < 0.01, "24 h of rain reaches back into December", ws.rain_24h_mm(1, 1, 6.0, 2027))
	_free(ws)


func _test_stand_in() -> void:
	_now(2026, 12, 7, 12.0)
	var ws := _service(BEMIS, 2030)
	ws.parse_archive_json(_year_json(2025, 7.0), BEMIS.x, BEMIS.y, 2025, int(_u(2026, 3, 1)))
	var info: Dictionary = ws.sample_info(6, 1, 12.0)
	_ok(str(info["source"]) == "archive_substitute" and int(info["data_year"]) == 2025, "2030 is played on 2025's weather, and says so", info)
	info = ws.sample_info(6, 1, 12.0, false, 2025)
	_ok(str(info["source"]) == "archive" and int(info["data_year"]) == 2025, "2025 itself is its own archive", info)
	_ok(bool(WS.year_is_provisional(2025, int(_u(2026, 1, 3)))) and not bool(WS.year_is_provisional(2025, int(_u(2026, 2, 1)))),
		"a year fetched on 3 January is fetched again")
	_free(ws)


func _test_hour_sums() -> void:
	_now(2026, 12, 7, 12.0)
	var ws := _service(BEMIS, 2025)
	ws.parse_archive_json(JSON.stringify({"utc_offset_seconds": 0, "hourly": _series(8760, func(i: int) -> float: return float(i % 24),
		["temperature_2m", "precipitation", "shortwave_radiation"])}), BEMIS.x, BEMIS.y, 2025, int(_u(2026, 3, 1)))
	_ok(float(ws.temperature_c(1, 15, 10.0)) == 10.0, "an instant value is read at its hour")
	# The value stamped 11:00 is the sum of 10:00 to 11:00.
	_ok(absf(float(ws.rain_rate_mmh(1, 15, 10.5)) - 11.0) < 1e-3, "rain at 10:30 is the hour 10 to 11's", ws.rain_rate_mmh(1, 15, 10.5))
	_ok(absf(float(ws.solar_radiation_wm2(1, 15, 12.5)) - 13.0) < 1e-3, "sunlight the same", ws.solar_radiation_wm2(1, 15, 12.5))
	_free(ws)


func _test_bearings() -> void:
	var a := PackedFloat32Array([350.0, 10.0])
	_ok(absf(float(WS._at_index(a, 0.5, true, false)) - 0.0) < 0.01 or absf(float(WS._at_index(a, 0.5, true, false)) - 360.0) < 0.01,
		"350 to 10 degrees passes north, not south", WS._at_index(a, 0.5, true, false))
	_ok(absf(float(WS._at_index(a, 0.5, false, false)) - 180.0) < 0.01, "(a plain number would not)")
	var h := PackedFloat32Array([NAN, 5.0, 6.0])
	_ok(float(WS._at_index(h, 0.4, false, false)) == 5.0, "a missing hour gives way to its neighbour")
	_ok(is_nan(float(WS._at_index(PackedFloat32Array(), 0.0, false, false))), "an empty series is NAN")


func _test_kept_years() -> void:
	_now(2026, 12, 7, 12.0)
	var ws := _service(BEMIS, 2024)
	ws.parse_archive_json(_year_json(2023, 23.0), BEMIS.x, BEMIS.y, 2023, int(_u(2026, 3, 1)))
	ws.parse_archive_json(_year_json(2024, 24.0), BEMIS.x, BEMIS.y, 2024, int(_u(2026, 3, 1)))
	_ok(float(ws.temperature_c(12, 31, 12.0, 2023)) == 23.0 and float(ws.temperature_c(1, 1, 12.0, 2024)) == 24.0,
		"the year just left stays in memory")
	_ok(int(ws.full_year_of(BEMIS.x, BEMIS.y)) == 2024, "the loaded year is the one to sum")
	# A late answer for a place left behind is not taken.
	_ok(not bool(ws.call("_is_for_site", PORTUGAL.x, PORTUGAL.y)) and bool(ws.call("_is_for_site", BEMIS.x, BEMIS.y)),
		"a late reply for another place is refused")
	_free(ws)


func _test_small_rules() -> void:
	_ok(float(WS.retry_wait_s(1, 0)) == 15.0 and float(WS.retry_wait_s(2, 0)) == 30.0, "waits double")
	_ok(float(WS.retry_wait_s(20, 0)) == 900.0, "up to a quarter hour")
	_ok(float(WS.retry_wait_s(1, 429)) >= 300.0, "and longer when told to slow down")
	_now(2026, 12, 8, 1.0)
	_ok(str(WS._today_utc_str()) == "2026-12-08", "the archive's end date is the UTC day")
	var stamped := str(WS.stamp_fetch_time('{"hourly": {}}', 1234567))
	_ok(int(WS.fetch_time_of(stamped, "")) == 1234567 and JSON.parse_string(stamped) is Dictionary, "a file remembers when it was fetched", stamped)
	var d: Dictionary = WS._date_of_local_h(float(WS._abs_local_h(2024, 2, 29, 5.0)))
	_ok(int(d["year"]) == 2024 and int(d["month"]) == 2 and int(d["day"]) == 29 and absf(float(d["hour"]) - 5.0) < 1e-6, "dates round trip", d)


func _test_words() -> void:
	var now := int(_u(2026, 12, 7, 12.0))
	var W := WeatherProvenance
	_ok(W.describe({"source": "forecast", "fetched_unix": now - 7200, "ahead_h": 5.0}, 2026, now) == "Open-Meteo forecast, updated 2 hours ago",
		"a forecast says how old it is", W.describe({"source": "forecast", "fetched_unix": now - 7200, "ahead_h": 5.0}, 2026, now))
	_ok(W.describe({"source": "forecast", "fetched_unix": now - 3600, "ahead_h": -5.0}, 2026, now).begins_with("Open-Meteo weather model"),
		"an hour gone by is not called a forecast")
	_ok(W.describe({"source": "archive_substitute", "data_year": 2025}, 2030, now).contains("2030") \
		and W.describe({"source": "archive_substitute", "data_year": 2025}, 2030, now).contains("2025"), "a stand-in names both years")
	_ok(W.describe({"source": "none"}, 2026, now).contains("estimate") and W.is_estimate({"source": "none"}), "an estimate says it is one")
	_ok(not W.is_estimate({"source": "ha"}) and W.describe({"source": "ha"}, 2026, now).contains("Home Assistant"), "a sensor says it is one")
	_ok(W.describe({"source": "archive_current", "fetched_unix": now, "ahead_h": -240.0}, 2026, now).contains("ERA5") \
		and W.describe({"source": "archive_current", "fetched_unix": now, "ahead_h": -24.0}, 2026, now).contains("preliminary"),
		"yesterday's archive is preliminary, ten days ago's is not")
	_ok(W.ago(now - 60, now) == "just now" and W.ago(now - 3 * 86400, now) == "3 days ago", "ages in words", W.ago(now - 3 * 86400, now))


func _test_estimate() -> void:
	var c := SiteClimate.temp_on(BEMIS.x, 12, 7, 22.0)
	_ok(c > -12.0 and c < 8.0, "a December night in Massachusetts is cold with no data too", c)
	_ok(SiteClimate.temp_on(BEMIS.x, 7, 15, 15.0) > 20.0, "a July afternoon there is warm", SiteClimate.temp_on(BEMIS.x, 7, 15, 15.0))
	_ok(SiteClimate.temp_on(-35.0, 7, 15, 12.0) < SiteClimate.temp_on(-35.0, 1, 15, 12.0), "the south is the other way round")
	_ok(absf(float(GreenhouseYear.synthetic(45.0, 100, 9.0)["t"]) - SiteClimate.temp_c(45.0, 100, 9.0)) < 1e-9, "one rule, shared with the greenhouse year")


func _test_records_retry() -> void:
	var ws := _service(PORTUGAL, 2026)
	ws.call("_note_failed", "records", 429)
	_ok(not bool(ws.call("_may_try", "records")), "records 429 blocks an immediate retry")
	var retry: Dictionary = ws.get("_retry") as Dictionary
	var rec := (retry.get("records", {}) as Dictionary).duplicate()
	rec["at_ms"] = 0
	retry["records"] = rec
	ws.set("_retry", retry)
	_ok(bool(ws.call("_may_try", "records")), "records retry opens after the wait")
	ws.call("_note_worked", "records")
	_ok(not (ws.get("_retry") as Dictionary).has("records"), "records success clears retry state")
	ws.set("_records_want_lat", PORTUGAL.x)
	ws.set("_records_want_lon", PORTUGAL.y)
	_ok(str(ws.call("records_book_status")) == "fetching", "a wanted fetch reads as active", ws.call("records_book_status"))
	ws.set("_fetching_forecast", true)
	_ok(str(ws.call("records_book_status")) == "waiting", "records wait behind forecast", ws.call("records_book_status"))
	ws.set("_fetching_forecast", false)
	ws.set("_fetching_records", true)
	_ok(bool(ws.call("is_fetching_records")), "in-flight flag is set")
	_ok(str(ws.call("records_book_status")) == "fetching", "in flight still fetching", ws.call("records_book_status"))
	ws.set("_fetching_records", false)
	ws.call("_note_failed", "records", 500)
	_ok(str(ws.call("records_book_status")) == "retry", "a failure reads as retry not fetch", ws.call("records_book_status"))
	ws.set("_records_no_data", true)
	ws.set("_records_no_data_lat", PORTUGAL.x)
	ws.set("_records_no_data_lon", PORTUGAL.y)
	ws.set("_records_want_lat", NAN)
	_ok(str(ws.call("records_book_status")) == "no_data", "an empty book is no data", ws.call("records_book_status"))
	_free(ws)
