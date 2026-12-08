extends SceneTree

## Storms with a place and a path (offline, F-048 slice 2).
##   Godot --headless --path . --script core/storms/storm_event_selftest.gd
##
## The record (cleaning, limits, JSON), where it is at an instant (scrubs both
## ways), what it does at a point, and the CONTRACT with the weather: with no
## storm every number is the same bits, in one every reader sees the same storm.

const EXPECTED_CHECKS := 67
const H0 := 17758000.0

var WS: GDScript = null
var _n := 0
var _fails := 0


func _initialize() -> void:
	WS = load("res://core/weather_service.gd")
	_test_clean()
	_test_track()
	_test_field()
	_test_overlay()
	_test_weather()
	_test_hazard()
	StormOverlay.clear()
	MicroclimateCorrections.clear()
	WS.set("now_unix_override", -1.0)
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("STORM EVENT SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String, got: Variant = null) -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL %s%s" % [what, "" if got == null else "  (got %s)" % str(got)])


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(is_finite(a) and absf(a - b) <= tol, what, "%s, want %s" % [a, b])


## Over the site at H0, from the west at 20 m/s, 8 km wide either side.
func _storm(over: Dictionary = {}) -> Dictionary:
	var r := {"id": "t", "kind": "windstorm", "peak_ms": 40.0, "gust_ratio": 1.5, "rain_mmh": 50.0,
		"temp_drop_c": 8.0, "pressure_drop_hpa": 6.0, "radius_m": 8000.0, "cover": 1.0,
		"track": StormEvent.straight_track(H0, 0.0, 0.0, 270.0, 20.0, 72000.0)}
	r.merge(over, true)
	return StormEvent.clean(r)


func _test_clean() -> void:
	for bad: Variant in [null, 3, {}, {"kind": "windstorm"}, {"kind": "nope", "track": [[0, 0, 0], [1, 0, 0]]},
			{"kind": "windstorm", "track": [[1.0, 0, 0], [1.0, 5, 5]]}]:
		_ok(StormEvent.clean(bad).is_empty(), "refused: %s" % str(bad))
	var e := StormEvent.clean({"track": [[2.0, 0, 0], [1.0, 9, 9], ["x", 0, 0], [NAN, 1, 1], [3.0, 4, 5]],
		"peak_ms": 9999.0, "gust_ratio": NAN, "cover": "wet", "source": "god", "radius_m": -4})
	_ok((e["track"] as Array).size() == 2, "points out of order or broken are dropped", e.get("track"))
	_ok(e["peak_ms"] == 140.0 and e["radius_m"] == 10.0, "numbers are held to the limits")
	_ok(e["gust_ratio"] == 1.4 and e["cover"] == 1.0 and e["source"] == "directed", "junk takes the default")
	_ok(not str(e["id"]).is_empty() and StormEvent.clean(e)["id"] == e["id"], "an id is made once")
	_ok(StormEvent.clean(e) == e, "cleaning a clean record changes nothing")
	var s := _storm()
	var back: Variant = JSON.parse_string(JSON.stringify(s, "", true, true))
	var rt := StormEvent.clean(back)
	var same := true
	for i in 2:
		same = same and rt["track"][i][0] == s["track"][i][0] and absf(rt["track"][i][1] - s["track"][i][1]) < 1e-6 			and absf(rt["track"][i][2] - s["track"][i][2]) < 1e-6
	_ok(same, "a track survives a save, its hours to the bit", rt["track"])
	_ok(hash(str(rt)) == hash(str(s)), "and so does the record")
	_ok(StormEvent.clean_list([s, s, {}, _storm({"id": "u"})]).size() == 2, "one of each id, bad ones left out")


func _test_track() -> void:
	var s := _storm()
	var c := StormEvent.state_at(s, H0)
	_near(float(c["x"]), 0.0, 1.0, "over the point at the pass hour (x)")
	_near(float(c["z"]), 0.0, 1.0, "and z")
	var v: Vector2 = c["vel"]
	_ok(v.distance_to(Vector2(20.0, 0.0)) < 0.01, "from the west it goes east at 20 m/s", v)
	for p: Array in [[0.0, Vector2(0, 1)], [90.0, Vector2(-1, 0)], [180.0, Vector2(0, -1)], [270.0, Vector2(1, 0)]]:
		var t := _storm({"track": StormEvent.straight_track(H0, 0, 0, float(p[0]), 15.0, 30000.0)})
		var vel: Vector2 = StormEvent.state_at(t, H0)["vel"]
		_ok(vel.normalized().distance_to(p[1]) < 1e-3, "from %d degrees" % int(p[0]), vel)
	_ok(not bool(StormEvent.state_at(s, StormEvent.start_h(s) - 0.01)["active"]), "not there before")
	_ok(not bool(StormEvent.state_at(s, StormEvent.end_h(s) + 0.01)["active"]), "nor after")
	_ok(StormEvent.state_at(s, StormEvent.start_h(s))["strength"] == 0.0 and float(c["strength"]) == 1.0,
		"it builds and dies")
	var up: Array = []
	var down: Array = []
	for i in 41:
		up.append(StormEvent.field_at(s, 500.0, -900.0, H0 - 0.5 + i * 0.025).hash())
	for i in range(40, -1, -1):
		down.push_front(StormEvent.field_at(s, 500.0, -900.0, H0 - 0.5 + i * 0.025).hash())
	_ok(up == down, "scrubbing back gives what it gave going forward")


func _test_field() -> void:
	var s := _storm()
	var m := StormEvent.field_at(s, 0.0, 0.0, H0)
	_ok(m["w"] == 1.0, "the middle is all storm")
	_ok((m["wind"] as Vector2).distance_to(Vector2(40, 0)) < 0.01, "its wind blows the way it moves", m["wind"])
	_near(float(m["gust_ms"]), 60.0, 0.01, "gusts by the ratio")
	_ok(StormEvent.field_at(s, 0.0, 8001.0, H0) == StormEvent.calm()
		or float(StormEvent.field_at(s, 0.0, 8001.0, H0)["w"]) == 0.0, "nothing outside its radius")
	_ok(float(StormEvent.field_at(s, NAN, 0.0, H0)["w"]) == 0.0, "no place, no storm")
	var last := 2.0
	var mono := true
	var step := 0.0
	for i in 161:
		var w := float(StormEvent.field_at(s, 0.0, i * 50.0, H0)["w"])
		mono = mono and w <= last + 1e-9
		if i > 0:
			step = maxf(step, last - w)
		last = w
	_ok(mono and step < 0.05, "it fades out smoothly with distance", step)


func _test_overlay() -> void:
	var base := func(n: String) -> float:
		return {"wind_speed_10m": 36.0, "wind_direction_10m": 90.0, "cloud_cover": 0.0,
			"shortwave_radiation": 800.0}.get(n, NAN)
	var rev := StormOverlay.rev
	StormOverlay.clear()
	_ok(StormOverlay.idle and StormOverlay.rev == rev, "clearing nothing changes nothing")
	_ok(StormOverlay.apply("temperature_2m", 12.345, H0, base) == 12.345, "no storm: the same number")
	StormOverlay.set_events([_storm()], Vector2.ZERO)
	_ok(not StormOverlay.idle and StormOverlay.rev == rev + 1, "a storm moves the revision")
	_ok(StormOverlay.apply("temperature_2m", 12.345, H0 - 5.0, base) == 12.345, "hours before it: the same number")
	_near(StormOverlay.apply("wind_speed_10m", 36.0, H0, base), 144.0, 0.01, "40 m/s in km/h")
	_near(StormOverlay.apply("wind_direction_10m", 90.0, H0, base), 270.0, 0.01, "from the west")
	_near(StormOverlay.apply("windgusts_10m", 50.0, H0, base), 216.0, 0.01, "gusts")
	_near(StormOverlay.apply("precipitation", 0.0, H0, base), 50.0, 0.01, "rain")
	_near(StormOverlay.apply("temperature_2m", 30.0, H0, base), 22.0, 0.01, "colder")
	_near(StormOverlay.apply("surface_pressure", 1000.0, H0, base), 994.0, 0.01, "the pressure falls")
	_near(StormOverlay.apply("cloud_cover", 10.0, H0, base), 100.0, 0.01, "overcast")
	_near(StormOverlay.apply("shortwave_radiation", 800.0, H0, base), 200.0, 0.1, "a quarter of a clear day's sun")
	_near(StormOverlay.apply("direct_radiation", 600.0, H0, base), 0.0, 0.01, "none of it direct")
	_near(StormOverlay.apply("diffuse_radiation", 200.0, H0, base), 200.0, 0.1, "all of it diffuse")
	var grey := func(n: String) -> float: return 100.0 if n == "cloud_cover" else 200.0
	_near(StormOverlay.apply("shortwave_radiation", 200.0, H0, grey), 200.0, 0.01, "an overcast is not dimmed twice")
	_ok(StormOverlay.apply("snow_depth", 0.3, H0, base) == 0.3, "what it does not touch stays")
	_ok(is_nan(StormOverlay.apply("wind_speed_80m", NAN, H0, base)), "a height the data lacks stays unknown")
	_near(StormOverlay.apply("wind_speed_10m", NAN, H0, func(_n: String) -> float: return NAN), 144.0, 0.01,
		"a storm with no weather data still blows")
	# Coming in against an easterly the wind drops, then turns: never 90 degrees at full strength.
	var weakest := INF
	for i in 400:
		weakest = minf(weakest, StormOverlay.apply("wind_speed_10m", 36.0, H0 - 0.2 + i * 0.0005, base))
	_ok(weakest < 10.0, "opposed winds cancel on the way through", weakest)
	StormOverlay.set_events([_storm(), _storm({"id": "weak", "radius_m": 9000.0, "peak_ms": 5.0})], Vector2(20000.0, 0.0))
	_ok(StormOverlay.weight(H0) == 0.0, "20 km away at that hour: not here")
	_near(StormOverlay.weight(H0 + 20000.0 / 20.0 / 3600.0), 1.0, 1e-6, "here when it gets here")
	StormOverlay.clear()


## Through the real WeatherService, on a canned year.
func _test_weather() -> void:
	WS.set("now_unix_override", float(Time.get_unix_time_from_datetime_string("2026-06-01T00:00:00")))
	var fake := GDScript.new()
	fake.source_code = "extends Node\nvar clock\nvar year := 2024\nvar month := 7\nvar day := 10\nvar day_time := 12.0\nvar latitude := 0.0\nvar longitude := 0.0\n"
	fake.reload()
	var m := Node.new()
	m.set_script(fake)
	var clk := CelestialClock.new()
	clk.longitude = 0.0
	clk.auto_dst = false
	m.set("clock", clk)
	m.set("latitude", 48.0)
	var ws: Node = WS.new()
	ws.set("_main_node", m)
	ws.set("_sim_year", 2024)
	ws.call("_note_site", 48.0, 0.0)
	var vals := {"wind_speed_10m": 18.0, "wind_direction_10m": 200.0, "windgusts_10m": 30.0, "temperature_2m": 25.0,
		"precipitation": 0.0, "cloud_cover": 20.0, "cloud_cover_low": 0.0, "shortwave_radiation": 700.0,
		"relative_humidity_2m": 50.0}
	var series := {}
	for k: String in vals:
		var a := PackedFloat32Array()
		a.resize(8784)
		a.fill(float(vals[k]))
		series[k] = a
	ws.set("_series", series)
	ws.set("_data_lat", 48.0)
	ws.set("_data_lon", 0.0)
	ws.set("_data_year", 2024)
	ws.set("_data_utc_off_h", 0.0)

	var h: float = float(WS.call("_abs_local_h", 2024, 7, 10, 12.0)) + StormOverlay.ABS_H_1970
	var d: Dictionary = clk.abs_hours_to_date(h)
	_ok(int(d["year"]) == 2024 and int(d["month"]) == 7 and int(d["day"]) == 10
		and absf(float(d["day_time"]) - 12.0) < 1e-4, "the two clocks count from the same zero", d)

	var read := func(hour: float) -> Array:
		return [ws.call("wind_speed_ms", 7, 10, hour, 2024), ws.call("wind_gust_ms", 7, 10, hour, 2024),
			ws.call("wind_direction_deg", 7, 10, hour, 2024), ws.call("temperature_c", 7, 10, hour, 2024),
			ws.call("rain_rate_mmh", 7, 10, hour, 2024), ws.call("cloud_cover_frac", 7, 10, hour, 2024),
			ws.call("sample", "shortwave_radiation", 7, 10, hour, 2024), ws.call("humidity_pct", 7, 10, hour, 2024)]
	StormOverlay.clear()
	var off: Array = read.call(12.0)
	var early: Array = read.call(3.0)
	_near(float(off[0]), 5.0, 1e-4, "the canned day blows 5 m/s")
	MicroclimateCorrections.set_physics([{"var": "wind_ms", "mult": 2.0, "add": 0.0, "physics": true}])
	_near(float(ws.call("wind_speed_ms", 7, 10, 12.0, 2024)), 10.0, 1e-4, "the site's calibration doubles it")
	StormOverlay.set_events([_storm({"track": StormEvent.straight_track(h, 0, 0, 270.0, 20.0, 72000.0)})], Vector2.ZERO)
	var on: Array = read.call(12.0)
	_near(float(on[0]), 40.0, 0.05, "the storm's wind, not twice it")
	_near(float(on[1]), 60.0, 0.05, "its gusts")
	_near(float(on[2]), 270.0, 0.1, "its direction")
	_near(float(on[3]), 17.0, 0.05, "its cold")
	_near(float(on[4]), 50.0, 0.1, "its rain")
	_near(float(on[5]), 1.0, 1e-3, "its cloud")
	_ok(str(ws.get("_src")) == "archive",
		"what the data is called does not change")
	MicroclimateCorrections.clear()
	_ok(read.call(3.0) == early, "nine hours earlier every reading is the same")
	StormOverlay.clear()
	_ok(read.call(12.0) == off, "and with the storm off, the same bits as before")
	m.free()
	ws.free()


func _test_hazard() -> void:
	var dir: GDScript = load("res://core/weather/extreme_weather_director.gd")
	var hz := HazardState.blank()
	hz["wind_mult"] = 2.6
	hz["gust_mult"] = 3.0
	var out: Dictionary = dir.call("without_wind_twice", hz, 1.0)
	_ok(out["wind_mult"] == 1.0 and out["gust_mult"] == 1.0, "inside the storm the trees see its wind once")
	_ok(hz["wind_mult"] == 2.6, "the shared state is not edited")
	_ok(dir.call("without_wind_twice", hz, 0.0)["wind_mult"] == 2.6, "outside it nothing changes")
