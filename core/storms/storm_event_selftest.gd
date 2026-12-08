extends SceneTree

## Storms with a place and a path (offline, F-048 slice 2).
##   Godot --headless --path . --script core/storms/storm_event_selftest.gd
##
## The record (cleaning, limits, JSON), where it is at an instant (scrubs both
## ways), what it does at a point, and the CONTRACT with the weather: with no
## storm every number is the same bits, in one every reader sees the same storm.

const EXPECTED_CHECKS := 109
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
	_test_squall()
	_test_squall_cells()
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
	# Ahead of a squall line the cloud is the storm's and the wind is still the day's.
	StormOverlay.set_events([StormPlan.make({"kind": "squall_line", "arrives_abs_h": h + 0.1, "from_deg": 270.0}, Vector2.ZERO)],
		Vector2.ZERO)
	var ahead: Array = read.call(12.0)
	_ok(float(ahead[5]) > 0.9 and float(ahead[6]) < 300.0, "the service gives the anvil's cloud before the wind", ahead)
	_near(float(ahead[0]), 10.0, 1e-4, "and the day's own calibrated wind")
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


# ---- squall line (F-048 slice 5a) -------------------------------------------

## From the west at 25 m/s over the site at H0, half 100 km long.
func _sq(over: Dictionary = {}) -> Dictionary:
	var r := {"id": "sq", "kind": "squall_line", "peak_ms": 33.0, "gust_ratio": 1.4, "rain_mmh": 60.0,
		"temp_drop_c": 8.0, "pressure_drop_hpa": -4.0, "radius_m": 100000.0, "seed": 7, "ramp_h": 0.25,
		"track": StormEvent.straight_track(H0, 0.0, 0.0, 270.0, 25.0, 300000.0)}
	r.merge(over, true)
	return StormEvent.clean(r)


func _base(n: String) -> float:
	return {"wind_speed_10m": 14.4, "wind_direction_10m": 270.0, "cloud_cover": 10.0, "cloud_cover_low": 5.0,
		"shortwave_radiation": 800.0, "temperature_2m": 25.0, "surface_pressure": 1000.0,
		"precipitation": 0.0, "windgusts_10m": 25.0}.get(n, NAN)


func _first(site: Vector2, test: Callable, h_from: float, h_to: float, dt_s: float = 2.0) -> float:
	StormOverlay.set_events([_sq()], site)
	var h := h_from
	while h <= h_to:
		if bool(test.call(h)):
			return h
		h += dt_s / 3600.0
	return NAN


func _test_squall() -> void:
	var ev := _sq()
	_ok(not ev.is_empty() and StormPlan.has_front("squall_line") and not StormPlan.has_front("windstorm"), "a squall line is a kind with a front")
	var ap := func(n: String, h: float) -> float:
		return StormOverlay.apply(n, _base(n), h, _base)
	var lo := H0 - 1.6
	var hi := H0 + 1.0
	var t_cloud := _first(Vector2.ZERO, func(h: float) -> bool: return float(ap.call("cloud_cover", h)) > 60.0, lo, hi)
	var t_w30 := _first(Vector2.ZERO, func(h: float) -> bool: return float(ap.call("wind_speed_10m", h)) > 40.0, lo, hi)
	var t_w100 := _first(Vector2.ZERO, func(h: float) -> bool: return float(ap.call("wind_speed_10m", h)) > 100.0, lo, hi)
	var t_rain := _first(Vector2.ZERO, func(h: float) -> bool: return float(ap.call("precipitation", h)) >= 1.0, lo, hi)
	var t_cold := _first(Vector2.ZERO, func(h: float) -> bool: return float(ap.call("temperature_2m", h)) <= 22.0, lo, hi)
	var t_press := _first(Vector2.ZERO, func(h: float) -> bool: return float(ap.call("surface_pressure", h)) >= 1002.0, lo, hi)
	_ok(is_finite(t_cloud) and is_finite(t_w100) and is_finite(t_rain) and is_finite(t_cold) and is_finite(t_press),
		"every part of the line passes the site", [t_cloud, t_w100, t_rain, t_cold, t_press])
	_ok(t_cloud < t_w30 - 0.3, "the anvil comes first, 20+ minutes ahead of the wind", (t_w30 - t_cloud) * 60.0)
	_ok((t_w100 - t_w30) * 3600.0 < 60.0, "the wind jumps from the day's to a gale within a minute", (t_w100 - t_w30) * 3600.0)
	_ok(t_rain > t_w100 and t_rain - t_w100 < 0.1, "rain after the wind, within minutes", (t_rain - t_w100) * 3600.0)
	_ok(t_cold >= t_w30 and t_press >= t_w30, "cold and the pressure rise come behind the front")
	_near(t_w30, H0, 0.02, "the front is at the site when the track says")
	# Gust and the whole picture at 5 km behind the front.
	StormOverlay.set_events([ev], Vector2.ZERO)
	var f5 := StormEvent.field_at(ev, -5000.0, 0.0, H0)
	_near(float(f5["pressure_d_hpa"]), 4.0, 0.7, "about +4 hPa at 5 km behind")
	_ok((f5["wind"] as Vector2).x > 25.0 and float(f5["gust_ms"]) > (f5["wind"] as Vector2).length(), "a gale blowing the way it moves, gusting")
	var f4 := StormEvent.field_at(ev, -4500.0, 0.0, H0)
	_ok(int(f4["wcode"]) == 95 and float(f4["cape"]) == 2500.0, "thunderstorm code and CAPE in the line")
	_ok(int(StormEvent.field_at(ev, -40000.0, 0.0, H0)["wcode"]) == 61 and is_nan(float(StormEvent.field_at(ev, -40000.0, 0.0, H0)["cape"])), "trailing rain further back")
	_near(float(StormEvent.field_at(ev, -40000.0, 0.0, H0)["rain_mmh"]), 5.0 * (0.85 + 0.15), 0.8, "about 5 mm/h in the trailing area")
	# Ends: z is across the track (it moves east, so the line runs north-south).
	var mx := 0.0
	for z: float in [110000.0, 150000.0, -120000.0]:
		for i in 400:
			mx = maxf(mx, float(StormEvent.field_at(ev, -i * 500.0 + 60000.0, z, H0)["w"]))
	_ok(mx == 0.0, "a point off the end of the line feels none of its wind or rain", mx)
	var cl := 0.0
	for i in 400:
		cl = maxf(cl, float(StormEvent.field_at(ev, 30000.0 - i * 500.0, 110000.0, H0).get("cover_w", 0.0)))
	_ok(cl > 0.3, "but may have its cloud", cl)
	# Bowing: the middle is hit before the ends.
	var hit := func(z: float) -> float:
		for i in 6000:
			var h := H0 - 0.4 + i * 0.5 / 3600.0
			if float(StormEvent.field_at(ev, 0.0, z, h)["w"]) >= 0.5:
				return h
		return NAN
	var dt_end := (float(hit.call(80000.0)) - float(hit.call(0.0))) * 3600.0
	_near(dt_end, 0.25 * 100000.0 * 0.64 / 25.0, 25.0, "the ends lag the middle by the bow")
	_ok(float(hit.call(0.0)) < float(hit.call(60000.0)) and float(hit.call(60000.0)) < float(hit.call(90000.0)), "and further out lag more")
	# Continuity over one second of sim time, at three places across the line.
	var step := {"w": 0.0, "wind": 0.0, "gust": 0.0, "rain": 0.0, "temp": 0.0, "press": 0.0, "cw": 0.0}
	for z: float in [0.0, 50000.0, -85000.0]:
		var prev := StormEvent.field_at(ev, 0.0, z, H0 - 1.5)
		for i in range(1, 10800):
			var h := H0 - 1.5 + i / 3600.0
			var f := StormEvent.field_at(ev, 0.0, z, h)
			# The wind's own numbers only count where the storm has a say.
			var live := maxf(float(f["w"]), float(prev["w"])) > 0.0
			step["w"] = maxf(step["w"], absf(float(f["w"]) - float(prev["w"])))
			step["wind"] = maxf(step["wind"], ((f["wind"] as Vector2) - (prev["wind"] as Vector2)).length() if live else 0.0)
			step["gust"] = maxf(step["gust"], absf(float(f["gust_ms"]) - float(prev["gust_ms"])) if live else 0.0)
			step["rain"] = maxf(step["rain"], absf(float(f["rain_mmh"]) - float(prev["rain_mmh"])))
			step["temp"] = maxf(step["temp"], absf(float(f["temp_d_c"]) - float(prev["temp_d_c"])))
			step["press"] = maxf(step["press"], absf(float(f["pressure_d_hpa"]) - float(prev["pressure_d_hpa"])))
			step["cw"] = maxf(step["cw"], absf(float(f.get("cover_w", 0.0)) - float(prev.get("cover_w", 0.0))))
			prev = f
	_ok(step["w"] <= 0.1 and step["wind"] <= 1.5 and step["gust"] <= 2.5 and step["rain"] <= 2.5
		and step["temp"] <= 0.5 and step["press"] <= 0.2 and step["cw"] <= 0.01, "no field jumps more than the front's own rise in a second", step)
	# Behind the front the wind only falls.
	var last := 1.0e9
	var mono := true
	for i in 120:
		var wv := (StormEvent.field_at(ev, -3000.0 - i * 800.0, 0.0, H0)["wind"] as Vector2).length()
		mono = mono and wv <= last + 1e-9
		last = wv
	_ok(mono and last < 12.0 and last > 5.0, "behind the core the wind decays toward a following wind", last)
	# Four directions.
	for p: Array in [[0.0, Vector2(0, 1)], [90.0, Vector2(-1, 0)], [180.0, Vector2(0, -1)], [270.0, Vector2(1, 0)]]:
		var e := _sq({"id": "d%d" % int(p[0]), "track": StormEvent.straight_track(H0, 0, 0, float(p[0]), 25.0, 300000.0)})
		var dir: Vector2 = p[1]
		var behind := StormEvent.field_at(e, -dir.x * 5000.0, -dir.y * 5000.0, H0)
		var ahead := StormEvent.field_at(e, dir.x * 5000.0, dir.y * 5000.0, H0)
		_ok(float(behind["rain_mmh"]) > 40.0 and (behind["wind"] as Vector2).normalized().dot(dir) > 0.99
			and float(ahead["w"]) < 0.8 and float(ahead["rain_mmh"]) == 0.0, "from %d degrees: the same line, turned" % int(p[0]))
	# Scrubbing back gives what going forward gave.
	var up: Array = []
	var down: Array = []
	for i in 61:
		up.append(StormEvent.field_at(ev, -8000.0, 20000.0, H0 - 0.3 + i * 0.01).hash())
	for i in range(60, -1, -1):
		down.push_front(StormEvent.field_at(ev, -8000.0, 20000.0, H0 - 0.3 + i * 0.01).hash())
	_ok(up == down, "a squall line scrubs the same both ways")
	# Anvil ahead: the cloud weight reaches a long way before the wind weight does.
	StormOverlay.set_events([ev], Vector2(30000.0, 0.0))
	_ok(StormOverlay.weight(H0) == 0.0 and StormOverlay.cover_weight(H0) > 0.05, "30 km ahead: cloud and no wind weight")
	_ok(StormOverlay.apply("wind_speed_10m", 36.0, H0, _base) == 36.0 and StormOverlay.apply("temperature_2m", 25.0, H0, _base) == 25.0
		and StormOverlay.apply("cloud_cover", 10.0, H0, _base) > 10.0, "the wind and temperature are the day's, bit for bit, and the sky is not")
	_ok(StormOverlay.apply("shortwave_radiation", 800.0, H0, _base) < 800.0, "sunlight falls under the anvil")
	# The older kind is what it was.
	var acc := ""
	var wst := _storm()
	for i in 40:
		for j in 6:
			acc += str(StormEvent.field_at(wst, -9000.0 + i * 450.0, -3000.0 + j * 1200.0, H0 - 0.3 + i * 0.015))
	_ok(acc.hash() == 3519518158 and acc.length() == 40486, "the wind storm's field is the same bits as before", [acc.hash(), acc.length()])
	_ok(StormOverlay.cover_weight(H0) >= 0.0 and not StormEvent.field_at(wst, 0.0, 0.0, H0).has("cover_w"), "a kind with no cover weight is untouched")
	StormOverlay.clear()


func _test_squall_cells() -> void:
	var ev := _sq()
	_ok(StormEvent.cells_at(_storm(), H0, Vector2.ZERO).is_empty(), "a kind with no towers has none")
	_ok(StormEvent.cells_at(ev, H0 - 40.0, Vector2.ZERO).is_empty(), "nor does a storm that is not there")
	var c0 := StormEvent.cells_at(ev, H0, Vector2.ZERO)
	_ok(c0.size() == CloudDeck.MAX_CELLS, "the nearest eight of the line's towers", c0.size())
	var ids := {}
	var along := true
	var vel_ok := true
	for c: Dictionary in c0:
		ids[int(c["id"])] = true
		var z := float(c["z_m"])
		var fs := -0.25 * 100000.0 * (z / 100000.0) * (z / 100000.0)
		along = along and absf(z) <= 92000.0 and float(c["x_m"]) <= fs - 2999.0 and float(c["x_m"]) >= fs - 6001.0
		vel_ok = vel_ok and absf(float(c["vx_ms"]) - 25.0) < 1e-6 and absf(float(c["vz_ms"])) < 1e-6 \
			and float(c["thunder"]) == 1.0 and int(c["genus"]) == CloudDeck.Genus.CB
	_ok(ids.size() == c0.size(), "each with its own id")
	_ok(along, "standing along the bowed front, 3 to 6 km behind it")
	_ok(vel_ok, "moving with the storm, thunder on")
	_ok(StormEvent.cells_at(ev, H0, Vector2.ZERO) == c0, "a pure function of the clock")
	var min_n := 99
	var step_ok := true
	for i in 90:
		var h := H0 - 0.5 + i * 0.037
		var a := StormEvent.cells_at(ev, h, Vector2(0.0, 40000.0))
		var b := StormEvent.cells_at(ev, h + 1.0 / 3600.0, Vector2(0.0, 40000.0))
		min_n = mini(min_n, a.size())
		var pos := {}
		for c: Dictionary in a:
			pos[int(c["id"])] = Vector2(float(c["x_m"]), float(c["z_m"]))
		for c: Dictionary in b:
			if pos.has(int(c["id"])):
				step_ok = step_ok and (Vector2(float(c["x_m"]), float(c["z_m"])) - (pos[int(c["id"])] as Vector2)).length() < 26.0
	_ok(min_n >= 5, "the line is never empty", min_n)
	_ok(step_ok, "a tower moves 25 m in a second, no more")
	var far := StormEvent.cells_at(ev, H0, Vector2(0.0, 90000.0))
	var nearest := INF
	for c: Dictionary in far:
		nearest = minf(nearest, Vector2(float(c["x_m"]), float(c["z_m"])).distance_to(Vector2(0.0, 90000.0)))
	_ok(nearest < 40000.0 and far != c0, "the eight nearest to a point at the end of the line are by it", nearest)
	StormOverlay.set_events([ev], Vector2.ZERO)
	_ok(StormOverlay.cells(H0, Vector2.ZERO) == c0 and StormOverlay.near(H0, Vector2.ZERO), "the overlay hands them over")
	_ok(not StormOverlay.near(H0 - 3.0, Vector2.ZERO) and StormOverlay.cells(H0 - 5.0, Vector2.ZERO).is_empty(), "and none long before")
	StormOverlay.clear()
