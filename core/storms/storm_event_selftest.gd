extends SceneTree

## Storms with a place and a path (offline, F-048 slice 2).
##   Godot --headless --path . --script core/storms/storm_event_selftest.gd
##
## The record (cleaning, limits, JSON), where it is at an instant (scrubs both
## ways), what it does at a point, and the CONTRACT with the weather: with no
## storm every number is the same bits, in one every reader sees the same storm.

const EXPECTED_CHECKS := 233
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
	_test_tornado()
	_test_hurricane()
	_test_cloudburst()
	_test_life()
	_test_storm_base()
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


# ---- tornado (F-048 slice 6a) -------------------------------------------------

## From the southwest at 15 m/s; its path (15 km) is centred on the origin at H0.
func _tor(over: Dictionary = {}) -> Dictionary:
	var r := {"id": "tn", "kind": "tornado", "peak_ms": 65.0, "gust_ratio": 1.0, "rain_mmh": 50.0,
		"temp_drop_c": 5.0, "pressure_drop_hpa": 60.0, "radius_m": 150.0, "path_m": 15000.0, "seed": 5,
		"track": StormEvent.straight_track(H0, 0.0, 0.0, 225.0, 15.0, 60000.0)}
	r.merge(over, true)
	return StormEvent.clean(r)


func _test_tornado() -> void:
	var ev := _tor()
	_ok(not ev.is_empty() and StormEvent.has_core("tornado") and not StormEvent.has_core("windstorm"), "a tornado is a kind with an object")
	# The record: its own numbers, cleaned.
	_ok(float(_tor({"path_m": 10.0})["path_m"]) == 500.0 and float(_tor({"path_m": 1.0e9})["path_m"]) == 200000.0, "path length is limited")
	_ok(float(_tor({"radius_m": 5000.0})["radius_m"]) == 1300.0 and float(_tor({"peak_ms": 5.0})["peak_ms"]) == 30.0, "so are its width and peak")
	_ok(bool(_tor({"south": true})["south"]) and not bool(ev["south"]) and not _storm().has("path_m") and not _storm().has("south"), "south is a flag, and other kinds carry neither")
	var tp := StormEvent.tornado_at(ev, H0)
	var st0 := StormEvent.state_at(ev, H0)
	_ok(bool(tp["on"]) and absf(float(tp["x"]) - float(st0["x"])) < 1e-6 and absf(float(tp["z"]) - float(st0["z"])) < 1e-6, "it passes where it was aimed (no wander in the middle)")
	_near(float(tp["strength"]), 1.0, 1e-6, "full strength mid path")
	var vm := float(tp["vmax"])
	_near(vm, 50.0, 0.01, "vmax = peak less the forward speed")
	_near(StormEvent.vortex_vt(150.0, float(tp["rm_m"]), vm), 29.0, 0.05, "the wind is 29 m/s at the path's half width")
	var c := Vector2(float(tp["x"]), float(tp["z"]))
	# Spin: counter-clockwise from above in the north, the other way in the south.
	var sw := _tor({"south": true})
	var rm := float(tp["rm_m"])
	var spin := true
	var spin_s := true
	for q in [[Vector2(200.0, 0.0), 1, -1.0], [Vector2(0.0, -200.0), 0, -1.0], [Vector2(-200.0, 0.0), 1, 1.0], [Vector2(0.0, 200.0), 0, 1.0]]:
		var p: Vector2 = q[0]
		var f := StormEvent.field_at(ev, c.x + p.x, c.y + p.y, H0)["wind"] as Vector2
		var fs := StormEvent.field_at(sw, c.x + p.x, c.y + p.y, H0)["wind"] as Vector2
		var comp := f[int(q[1])] * float(q[2])
		var comp_s := fs[int(q[1])] * float(q[2])
		spin = spin and comp > 5.0
		spin_s = spin_s and comp_s < 5.0
		var v0 := StormEvent.vortex_wind(p, rm, vm, Vector2.ZERO, false)
		var v1 := StormEvent.vortex_wind(p, rm, vm, Vector2.ZERO, true)
		spin = spin and v0[int(q[1])] * float(q[2]) > 0.0
		spin_s = spin_s and v1[int(q[1])] * float(q[2]) < 0.0
	_ok(spin, "it turns counter-clockwise in the north: east of it the wind goes north")
	_ok(spin_s, "and the other way in the south")
	# The right side of the track is the strong side.
	var vel: Vector2 = tp["vel"]
	var dir := vel.normalized()
	var right := Vector2(-dir.y, dir.x)
	var fr := (StormEvent.field_at(ev, c.x + right.x * 150.0, c.y + right.y * 150.0, H0)["wind"] as Vector2).length()
	var fl := (StormEvent.field_at(ev, c.x - right.x * 150.0, c.y - right.y * 150.0, H0)["wind"] as Vector2).length()
	_ok(fr > fl + 10.0, "the right of its track is stronger than the left", "%.1f vs %.1f" % [fr, fl])
	var top := 0.0
	for ri in range(0, 301, 5):
		for a in 72:
			var an := TAU * float(a) / 72.0
			var f2 := StormEvent.field_at(ev, c.x + cos(an) * ri, c.y + sin(an) * ri, H0)
			top = maxf(top, float(f2["gust_ms"]))
	_ok(absf(top - 65.0) < 3.25, "the peak wind is the peak asked for", top)
	# Before it touches down and after it lifts: the supercell is there, the vortex is not.
	var t_before := H0 - (7500.0 + 3000.0) / 15.0 / 3600.0
	var t_after := H0 + (7500.0 + 3000.0) / 15.0 / 3600.0
	for h in [t_before, t_after]:
		var sb := StormEvent.state_at(ev, h)
		var fb := StormEvent.field_at(ev, float(sb["x"]), float(sb["z"]), h)
		_ok(not bool(StormEvent.tornado_at(ev, h)["on"]) and float(fb["w"]) == 0.0 and float(fb["cover_w"]) > 0.9, "off the ground: no vortex wind, the cloud stays")
	var t_up := H0 - 7500.0 / 15.0 / 3600.0 + 2.0 / 3600.0
	_ok(float(StormEvent.tornado_at(ev, t_up)["strength"]) < 0.02 and float(StormEvent.tornado_at(ev, t_up - 10.0 / 3600.0)["strength"]) == 0.0, "it touches down smoothly")
	# 5 km away.
	var f5 := StormEvent.field_at(ev, c.x + 5000.0, c.y, H0)
	_ok(float(f5["w"]) == 0.0 and float(f5["cover_w"]) > 0.9, "5 km off: the cloud, not the wind")
	var f40 := StormEvent.field_at(ev, c.x + 60000.0, c.y, H0)
	_ok(float(f40["cover_w"]) == 0.0, "and none 60 km off")
	# Continuity in 0.2 s of sim time, scrub purity.
	var cont := true
	for i in 40:
		var an2 := TAU * float(i) / 40.0
		var rr := 150.0 + 40.0 * float(i % 7) + 300.0
		var px := c.x + cos(an2) * rr
		var pz := c.y + sin(an2) * rr
		var fa := StormEvent.field_at(ev, px, pz, H0)
		var fb2 := StormEvent.field_at(ev, px, pz, H0 + 0.2 / 3600.0)
		cont = cont and ((fa["wind"] as Vector2) - (fb2["wind"] as Vector2)).length() < 4.0 \
			and absf(float(fa["w"]) - float(fb2["w"])) < 0.2 and absf(float(fa["rain_mmh"]) - float(fb2["rain_mmh"])) < 3.0
	_ok(cont, "nothing jumps in 0.2 s")
	_ok(StormEvent.field_at(ev, c.x + 77.0, c.y - 40.0, H0 + 0.01) == StormEvent.field_at(ev, c.x + 77.0, c.y - 40.0, H0 + 0.01), "a pure function of the clock")
	# Its path wanders by at most 4 % of its length.
	var wmax := 0.0
	for i in 60:
		var h := H0 - 0.45 + 0.9 * float(i) / 59.0
		var tt := StormEvent.tornado_at(ev, h)
		if bool(tt["on"]):
			var ss := StormEvent.state_at(ev, h)
			wmax = maxf(wmax, Vector2(float(tt["x"]) - float(ss["x"]), float(tt["z"]) - float(ss["z"])).length())
	_ok(wmax > 20.0 and wmax <= 600.0 + 1.0, "the path wanders, but under 4 % of its length", wmax)
	_ok(StormEvent.core_at(_storm(), H0)["rm_m"] == 0.0 and bool(StormEvent.core_at(_storm(), H0)["on"]), "a kind with no object has its centre as its core")
	# The supercell round it: rain ahead and to the left, cold behind, its own weights.
	var rain_pt := c + dir * 6000.0 - right * 4000.0
	StormOverlay.set_events([ev], rain_pt)
	_ok(StormOverlay.weight_of("precipitation", H0) > 0.95 and StormOverlay.weight_of("wind_speed_10m", H0) == 0.0, "rain falls where the vortex wind is not")
	_ok(StormOverlay.apply("wind_speed_10m", 10.0, H0, Callable(self, "_base")) == 10.0, "and the wind is the day's there")
	_near(StormOverlay.apply("precipitation", 0.0, H0, Callable(self, "_base")), 50.0, 3.0, "50 mm/h in its core")
	_near(StormOverlay.apply("temperature_2m", 25.0, H0, Callable(self, "_base")), 20.0, 0.3, "5 C colder in the rain")
	_ok(StormOverlay.weight_of("weather_code", H0) > 0.9 and StormOverlay.apply("weather_code", 1.0, H0, Callable(self, "_base")) == 95.0, "a thunderstorm code near it")
	StormOverlay.set_events([ev], c + right * rm)
	_ok(StormOverlay.weight_of("wind_speed_10m", H0) > 0.99 and StormOverlay.weight_of("surface_pressure", H0) > 0.99, "under the vortex the wind and pressure are its own")
	_ok(StormOverlay.apply("surface_pressure", 1000.0, H0, Callable(self, "_base")) < 990.0, "and the pressure falls by about 20 hPa")
	StormOverlay.set_events([_sq()], Vector2.ZERO)
	_ok(StormOverlay.weight_of("precipitation", H0) == StormOverlay.weight(H0) and StormOverlay.weight_of("temperature_2m", H0) == StormOverlay.weight(H0), "a kind with no extra weights weighs everything by w")
	# One big tower, ahead and to the left.
	var cells := StormEvent.cells_at(ev, H0, Vector2.ZERO)
	_ok(cells.size() == 1 and float(cells[0]["thunder"]) == 1.0 and int(cells[0]["genus"]) == CloudDeck.Genus.CB, "one thunderstorm tower")
	if cells.size() == 1:
		var d0 := (st0["vel"] as Vector2).normalized()
		var cp := Vector2(float(cells[0]["x_m"]), float(cells[0]["z_m"])) - c
		_near(cp.dot(d0), 3000.0, 1.0, "3 km ahead")
		_near(cp.dot(Vector2(-d0.y, d0.x)), -3000.0, 1.0, "and 3 km to the left")
		_ok(absf(float(cells[0]["vx_ms"]) - float(st0["vel"].x)) < 1e-6, "moving with the storm")
	_ok(StormEvent.cells_at(ev, H0 - 30.0, Vector2.ZERO).is_empty(), "none before it is there")


# ---- hurricane (slice 7a) -------------------------------------------------------
func _hur(over: Dictionary = {}) -> Dictionary:
	var c := {"kind": "hurricane", "arrives_abs_h": H0, "from_deg": 270.0, "speed_ms": 5.5, "peak_ms": 55.0,
		"radius_m": 30000.0, "rain_mmh": 60.0, "miss_m": 0.0, "lat": 30.0}
	c.merge(over, true)
	return StormPlan.make(c, Vector2.ZERO)


## The strongest wind within 2 radii of where the storm's centre is at h.
func _wmax_about(ev: Dictionary, h: float, rm: float) -> float:
	var st := StormEvent.state_at(ev, h)
	var best := 0.0
	var gx := -2.0 * rm
	while gx <= 2.0 * rm:
		var gz := -2.0 * rm
		while gz <= 2.0 * rm:
			best = maxf(best, (StormEvent.field_at(ev, float(st["x"]) + gx, float(st["z"]) + gz, h)["wind"] as Vector2).length())
			gz += 2000.0
		gx += 2000.0
	return best


func _wmax(ev: Dictionary, h: float, rm: float) -> float:
	var best := 0.0
	var gx := -2.0 * rm
	while gx <= 2.0 * rm:
		var gz := -2.0 * rm
		while gz <= 2.0 * rm:
			best = maxf(best, (StormEvent.field_at(ev, gx, gz, h)["wind"] as Vector2).length())
			gz += 2000.0
		gx += 2000.0
	return best


func _test_hurricane() -> void:
	var ev := _hur()
	_ok(not ev.is_empty() and str(ev["kind"]) == "hurricane", "a hurricane record")
	_near(StormEvent.hur_dp_hpa(55.0), 74.0, 2.0, "dp for 55 m/s by Atkinson & Holliday")
	_near(StormEvent.hur_dp_hpa(95.0), 120.0, 0.001, "dp is capped at 120")
	_near(float(ev["pressure_drop_hpa"]), StormEvent.hur_dp_hpa(55.0), 0.01, "the plan gives it the wind's fall")
	_near(float(_hur({"pressure_drop_hpa": 40.0})["pressure_drop_hpa"]), 40.0, 0.001, "a named fall is kept")
	var big := StormEvent.clean({"kind": "hurricane", "radius_m": 1.0e6, "peak_ms": 200.0,
		"track": StormEvent.straight_track(H0, 0.0, 0.0, 270.0, 5.0, 100000.0)})
	_near(float(big["radius_m"]), 120000.0, 0.001, "radius_m limited for a hurricane")
	_near(float(big["peak_ms"]), 95.0, 0.001, "peak_ms limited for a hurricane")
	# The centre is over the site at H0: the eye.
	var c := StormEvent.field_at(ev, 0.0, 0.0, H0)
	_ok((c["wind"] as Vector2).length() < 5.0, "calm at the centre", c["wind"])
	_near(float(c["cover"]), 0.15, 0.01, "the eye opens the cloud deck")
	_near(float(c["rain_mmh"]), 0.0, 0.001, "no rain in the eye")
	_ok(float(c["rain_w"]) > 0.99 and float(c["cover_w"]) > 0.99 and float(c["w"]) > 0.99, "the eye is the storm's own")
	var e := StormEvent.field_at(ev, 30000.0, 0.0, H0)
	_ok(float(e["rain_mmh"]) >= 55.0, "heavy rain at the eyewall", e["rain_mmh"])
	_near(float(e["cover"]), 1.0, 0.01, "closed cloud at the eyewall")
	var wm := _wmax(ev, H0, 30000.0)
	_ok(absf(wm - 55.0) <= 55.0 * 0.03, "the strongest wind is the peak, within 3 %", wm)
	var wr := (StormEvent.field_at(ev, 0.0, 30000.0, H0)["wind"] as Vector2).length()
	var wl := (StormEvent.field_at(ev, 0.0, -30000.0, H0)["wind"] as Vector2).length()
	_ok(wr > wl + 5.0, "the right of the track is stronger", [wr, wl])
	var evs := _hur({"lat": -30.0})
	_ok(bool(evs.get("south", false)), "a southern record flags south")
	var sr := (StormEvent.field_at(evs, 0.0, 30000.0, H0)["wind"] as Vector2).length()
	var sl := (StormEvent.field_at(evs, 0.0, -30000.0, H0)["wind"] as Vector2).length()
	_ok(sl > sr + 5.0, "reversed in the south", [sr, sl])
	_ok((e["wind"] as Vector2).y < -20.0, "east of the centre the wind blows north", e["wind"])
	_ok((StormEvent.field_at(evs, 30000.0, 0.0, H0)["wind"] as Vector2).y > 20.0, "south: east of the centre it blows south")
	_ok(float(c["pressure_d_hpa"]) < -70.0, "the pressure is lowest in the eye", c["pressure_d_hpa"])
	# A weak storm has no eye.
	var weak := _hur({"peak_ms": 25.0})
	var wc := StormEvent.field_at(weak, 0.0, 0.0, H0)
	_near(float(wc["cover"]), 1.0, 0.01, "a weak storm has no eye in the sky")
	_ok(float(wc["rain_mmh"]) > 10.0, "and rains in the middle", wc["rain_mmh"])
	# Continuous along a line through it.
	var prev := {}
	var jw := 0.0
	var jr := 0.0
	var jc := 0.0
	var jp := 0.0
	var x := -400000.0
	while x <= 400000.0:
		var f := StormEvent.field_at(ev, x, 10000.0, H0)
		if not prev.is_empty():
			jw = maxf(jw, ((f["wind"] as Vector2) - (prev["wind"] as Vector2)).length())
			jr = maxf(jr, absf(float(f["rain_mmh"]) - float(prev["rain_mmh"])))
			jc = maxf(jc, absf(float(f["cover"]) - float(prev["cover"])))
			jp = maxf(jp, absf(float(f["pressure_d_hpa"]) - float(prev["pressure_d_hpa"])))
		prev = f
		x += 500.0
	_ok(jw < 3.0, "wind has no jump along a line", jw)
	_ok(jr < 15.0, "rain has no jump", jr)
	_ok(jc < 0.25, "cover has no jump", jc)
	_ok(jp < 0.6, "pressure has no jump", jp)
	# Bands: the rain between the eyewall and 5 Rm is not everywhere the same.
	var lo := INF
	var hi := 0.0
	for i in 72:
		var a := TAU * float(i) / 72.0
		var rb := StormEvent.field_at(ev, 100000.0 * cos(a), 100000.0 * sin(a), H0)
		lo = minf(lo, float(rb["rain_mmh"]))
		hi = maxf(hi, float(rb["rain_mmh"]))
	_ok(hi > lo + 8.0, "spiral bands round the storm", [lo, hi])
	# Far away, and scrub purity.
	_ok(float(StormEvent.field_at(ev, 2.0e6, 0.0, H0)["w"]) == 0.0, "calm far away")
	_ok(float(StormEvent.field_at(ev, 800000.0, 0.0, H0).get("rain_w", 0.0)) == 0.0, "no rain weight 800 km out")
	var f1 := StormEvent.field_at(ev, 12345.0, -6789.0, H0 + 3.0)
	StormEvent.field_at(ev, 0.0, 0.0, H0 - 5.0)
	var f2 := StormEvent.field_at(ev, 12345.0, -6789.0, H0 + 3.0)
	_ok(f1["wind"] == f2["wind"] and f1["rain_mmh"] == f2["rain_mmh"] and f1["pressure_d_hpa"] == f2["pressure_d_hpa"], "scrub purity")
	# Finite everywhere, junk too.
	var fin := true
	for pt in [Vector2(0, 0), Vector2(1, 0), Vector2(0.001, 0.001), Vector2(30000, 0), Vector2(1e5, -1e5), Vector2(NAN, 0.0)]:
		var g := StormEvent.field_at(ev, pt.x, pt.y, H0)
		fin = fin and is_finite((g["wind"] as Vector2).length()) and is_finite(float(g["rain_mmh"])) and is_finite(float(g["cover"]))
	_ok(fin, "every number is finite")
	# Towers.
	var cn := 0
	var cfin := true
	for i in 12:
		var cells := StormEvent.cells_at(ev, H0 + float(i) * 0.7 - 3.0, Vector2.ZERO)
		cn = maxi(cn, cells.size())
		for cell in cells:
			cfin = cfin and is_finite(float(cell["x_m"])) and is_finite(float(cell["z_m"]))
	_ok(cn >= 3 and cn <= CloudDeck.MAX_CELLS and cfin, "the eyewall has towers", cn)
	# Through the overlay.
	StormOverlay.set_events([ev], Vector2.ZERO)
	_ok(StormOverlay.has_sea and StormOverlay.slow, "the overlay knows a sea storm that changes slowly")
	var bf := func(_v: String) -> float: return NAN
	_near(StormOverlay.apply("surface_pressure", 1013.0, H0, bf), 1013.0 - StormEvent.hur_dp_hpa(55.0), 3.0, "the pressure in the eye")
	StormOverlay.set_events([_storm()], Vector2.ZERO)
	_ok(not StormOverlay.has_sea and not StormOverlay.slow, "a wind storm makes no sea and keeps the fine step")
	StormOverlay.clear()


func _test_cloudburst() -> void:
	var ev := _storm({"kind": "cloudburst", "peak_ms": 6.0, "radius_m": 20000.0, "rain_mmh": 60.0,
		"track": StormEvent.straight_track(H0, 0.0, 0.0, 225.0, 2.0, 40000.0)})
	_ok(not ev.is_empty() and ev["kind"] == "cloudburst", "a cloudburst is a kind")
	var mid := StormEvent.field_at(ev, 0.0, 0.0, H0)
	var edge := StormEvent.field_at(ev, 19000.0, 0.0, H0)
	_ok(float(mid["rain_mmh"]) > 55.0 and float(edge["rain_mmh"]) < float(mid["rain_mmh"]) * 0.5, "heavy rain at the middle, less at the edge")
	_ok((mid["wind"] as Vector2).length() <= 6.5 and int(mid["wcode"]) == 95, "little wind, a thunder code in heavy rain")
	_ok(float(StormEvent.field_at(ev, 30000.0, 0.0, H0)["w"]) == 0.0, "calm outside the rain")
	var a := StormEvent.field_at(ev, 3000.0, 1000.0, H0 + 1.0)
	StormEvent.field_at(ev, 0.0, 0.0, H0 - 4.0)
	_ok(StormEvent.field_at(ev, 3000.0, 1000.0, H0 + 1.0)["rain_mmh"] == a["rain_mmh"], "scrub purity")


## A real storm's changes of strength (F-048 slice 10): the optional `life` key.
func _test_life() -> void:
	# Records with no life keep every number's bits: a frozen hash taken from the code before it existed.
	_ok(StormFieldHash.value() == 2385306449, "no life: field_at and cells_at are the same bits", StormFieldHash.value())
	var tr: Array = StormEvent.straight_track(H0, 0.0, 0.0, 270.0, 5.0, 100000.0)
	var h_a := H0 - 4.0
	var h_b := H0 + 4.0
	var life: Array = [[h_a, 30.0, 40000.0], [H0, 80.0, 20000.0], [h_b, 50.0, 30000.0]]
	var ev := StormEvent.clean({"kind": "hurricane", "radius_m": 30000.0, "peak_ms": 80.0, "track": tr, "life": life})
	_ok(ev.has("life") and (ev["life"] as Array).size() == 3, "a hurricane keeps its life")
	_ok(not StormEvent.clean({"kind": "tornado", "track": tr, "life": life}).has("life"), "a kind that has no life drops it")
	_ok(not StormEvent.clean({"kind": "hurricane", "track": tr, "life": [[1.0, 30.0, 20000.0]]}).has("life"), "one entry is no life")
	var junk := StormEvent.clean({"kind": "hurricane", "track": tr, "life": [[h_b, 30.0, 20000.0], [h_a, 40.0, 30000.0],
		[NAN, 1.0, 2.0], ["x", 1, 2], [h_b + 1.0, 500.0, 5.0e6], [h_b + 2.0, 40.0, 30000.0], 7]})
	_ok(junk.has("life") and (junk["life"] as Array).size() == 3, "junk, backwards and non-finite entries are dropped", junk.get("life"))
	_near(float((junk["life"] as Array)[1][1]), 95.0, 0.001, "a life's wind is held to the kind's limit")
	_near(float((junk["life"] as Array)[1][2]), 120000.0, 0.001, "a life's radius is held to the kind's limit")
	var many: Array = []
	for i in 300:
		many.append([H0 + float(i), 40.0, 30000.0])
	_ok((StormEvent.clean({"kind": "hurricane", "track": tr, "life": many})["life"] as Array).size() == StormEvent.MAX_LIFE,
		"a life is capped")
	# Linear in time between entries, held outside.
	var at := StormEvent.with_life(ev, H0 - 2.0)
	_near(float(at["peak_ms"]), 55.0, 0.001, "peak halfway up the first leg")
	_near(float(at["radius_m"]), 30000.0, 0.001, "radius halfway down the first leg")
	_near(float(StormEvent.with_life(ev, H0 + 2.0)["peak_ms"]), 65.0, 0.001, "peak halfway down the second leg")
	_near(float(StormEvent.with_life(ev, h_a - 100.0)["peak_ms"]), 30.0, 0.001, "held before the first entry")
	_near(float(StormEvent.with_life(ev, h_b + 100.0)["radius_m"]), 30000.0, 0.001, "held after the last entry")
	_ok(StormEvent.with_life(_hur(), H0) == _hur() and not StormEvent.with_life(_hur(), H0).has("life"), "no life: with_life is the record")
	# The field follows it: the same spot is windier at the peak than when it was weak.
	var w_weak := _wmax_about(ev, H0 - 3.9, 40000.0)
	var w_peak := _wmax_about(ev, H0, 20000.0)
	_ok(w_peak > w_weak + 30.0, "stronger at the peak of its life than at the start", [w_weak, w_peak])
	_ok(absf(w_peak - 80.0) <= 80.0 * 0.05, "the wind at the peak is the life's peak, within 5 %", w_peak)
	_ok(w_weak >= 27.0 and w_weak <= 36.0, "the wind at the start is the life's start", w_weak)
	# The sea reads it too.
	var c0 := StormEvent.state_at(ev, H0)
	var c1 := StormEvent.state_at(ev, H0 - 3.9)
	var wv := StormSea.waves(ev, float(c0["x"]) + 40000.0, float(c0["z"]), H0, Vector2(0.0, 1.0))
	var wv0 := StormSea.waves(ev, float(c1["x"]) + 40000.0, float(c1["z"]), H0 - 3.9, Vector2(0.0, 1.0))
	_ok(not wv.is_empty() and not wv0.is_empty() and absf(float(wv["hs"]) - float(wv0["hs"])) > 0.3, "the waves follow the life (the radius and wind it has then)",
		[wv.get("hs"), wv0.get("hs")])
	# Same as the record's own numbers with a life that is flat.
	var flat := ev.duplicate(true)
	flat["life"] = [[h_a, 80.0, 20000.0], [h_b, 80.0, 20000.0]]
	var plain := ev.duplicate(true)
	plain.erase("life")
	plain["peak_ms"] = 80.0
	plain["radius_m"] = 20000.0
	_ok(var_to_str(StormEvent.field_at(flat, 25000.0, 7000.0, H0 - 1.0)) == var_to_str(StormEvent.field_at(plain, 25000.0, 7000.0, H0 - 1.0)),
		"a flat life is the same field as no life")


## The storm's dark base in the sky (StormBase): the footprint, its fade, which storm is drawn,
## and the constants the sky shader mirrors.
func _test_storm_base() -> void:
	var tor := StormEvent.clean({"id": "tb", "kind": "tornado", "peak_ms": 70.0, "radius_m": 150.0, "path_m": 15000.0,
		"track": StormEvent.straight_track(H0, 0.0, 0.0, 270.0, 15.0, 60000.0)})
	var fp := StormBase.footprint(tor, H0)
	_ok(not fp.is_empty() and int(fp["shape"]) == StormBase.SHAPE_ROUND, "a tornado's storm has a round base", fp)
	_ok(StormBase.footprint(_storm(), H0).is_empty(), "a plain wind storm has none")
	_ok(StormBase.footprint(tor, StormEvent.start_h(tor) - 1.0).is_empty(), "none before the storm")
	_near(float(fp["x"]), StormBase.ROUND_AHEAD_M, 1.0, "its middle is ahead of the vortex (it moves east)")
	_ok(float(fp["z"]) < 0.0 and float(fp["rain_z"]) < float(fp["z"]), "the rain is left of the motion, further than the middle", fp)
	_ok(StormBase.inside_m(fp, 0.0, 0.0) > 5000.0, "the vortex is well inside it", StormBase.inside_m(fp, 0.0, 0.0))
	_near(StormBase.cover_at(fp, 0.0, 0.0), 1.0, 1e-6, "full over the vortex")
	_ok(StormBase.cover_at(fp, 40000.0, 0.0) == 0.0 and StormBase.cover_at(fp, 0.0, 30000.0) == 0.0, "nothing well outside")
	var mono := true
	var last := 2.0
	var step := 0.0
	for i in 200:
		var c := StormBase.cover_at(fp, float(fp["x"]) + float(i) * 100.0, float(fp["z"]))
		mono = mono and c <= last + 1e-9
		step = maxf(step, last - c if last <= 1.0 else 0.0)
		last = c
	_ok(mono and step < 0.08 and last == 0.0, "it fades out smoothly at its edge", step)
	_near(StormBase.rain_at(fp, float(fp["rain_x"]), float(fp["rain_z"])), 1.0, 1e-6, "rain in the middle of the core")
	_ok(StormBase.rain_at(fp, 0.0, 0.0) < 0.05, "none at the vortex: the rain-free base", StormBase.rain_at(fp, 0.0, 0.0))
	var south := tor.duplicate(true)
	south["south"] = true
	_ok(float(StormBase.footprint(south, H0)["rain_z"]) > 0.0, "the rain is on the other side in the south")
	_ok(StormBase.footprint(tor, H0 + 0.2)["x"] > fp["x"], "it travels with the storm")
	_ok(StormBase.footprint(tor, H0) == fp, "the same hour gives the same footprint")
	# A squall line coming from the west: its front's middle is over the site at H0.
	var sq := StormEvent.clean({"id": "sb", "kind": "squall_line", "peak_ms": 33.0, "radius_m": 100000.0,
		"track": StormEvent.straight_track(H0, 0.0, 0.0, 270.0, 25.0, 300000.0)})
	var lf := StormBase.footprint(sq, H0)
	_ok(int(lf["shape"]) == StormBase.SHAPE_LINE and float(lf["across_m"]) == 100000.0, "a squall line's is a band as long as the line", lf)
	_ok(StormBase.cover_at(lf, 5000.0, 0.0) == 0.0, "nothing 5 km ahead of the gust front")
	_near(StormBase.cover_at(lf, -10000.0, 0.0), 1.0, 1e-6, "full 10 km behind it")
	_ok(StormBase.cover_at(lf, -StormBase.LINE_DEPTH_M - 2000.0, 0.0) == 0.0, "gone behind its depth")
	_ok(StormBase.cover_at(lf, -10000.0, 110000.0) == 0.0, "and past the line's ends")
	_ok(StormBase.rain_at(lf, -8000.0, 0.0) > 0.99 and StormBase.rain_at(lf, 2000.0, 0.0) == 0.0
		and StormBase.rain_at(lf, -30000.0, 0.0) == 0.0, "rain from the front back, not ahead of it")
	# The bow: at the line's ends the front trails (StormEvent's own bow).
	_ok(StormBase.cover_at(lf, -10000.0, 80000.0) == 0.0 and StormBase.cover_at(lf, -30000.0, 80000.0) > 0.9,
		"the base follows the bowed front", StormBase.cover_at(lf, -30000.0, 80000.0))
	_ok(StormBase.LINE_BOW == StormEvent.SQ_BOW and StormBase.BASE_M == TornadoLook.BASE_M, "one bow and one cloud base for all of it")
	# Which one is drawn.
	_ok(StormBase.pick([tor, sq, _storm()], H0, Vector2(0.0, 0.0)) == fp or StormBase.pick([tor, sq], H0, Vector2(0.0, 0.0)) == lf,
		"of two, the one the viewer is deeper under")
	_ok(StormBase.pick([tor], H0, Vector2(300000.0, 0.0)).is_empty(), "none when it is far away")
	_ok(StormBase.to_globals({}) == [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO], "no base: all zero (the sky draws nothing)")
	var g := StormBase.to_globals(fp)
	_ok((g[1] as Vector4).w == 1.0 and (g[1] as Vector4).z == StormBase.BASE_M and (g[2] as Vector4).w == 0.0, "the globals carry it", g)
	StormOverlay.set_events([tor], Vector2.ZERO)
	_ok(StormOverlay.base(H0, Vector2.ZERO) == fp and StormOverlay.base(H0 - 50.0, Vector2.ZERO).is_empty(), "the overlay hands out the nearest one")
	StormOverlay.clear()
	_ok(StormOverlay.base(H0, Vector2.ZERO).is_empty(), "and none with no storm")
	# The sky shader's mirrors.
	var src := FileAccess.get_file_as_string("res://core/env/sky_clouds.gdshaderinc")
	var want := {"CL_SB_BOW": StormBase.LINE_BOW, "CL_SB_LEAD_KM": StormBase.LINE_LEAD_M * 0.001,
		"CL_SB_REAR_SOFT": StormBase.REAR_SOFT, "CL_SB_EDGE_KM": StormBase.EDGE_M * 0.001}
	var all := true
	for nm: String in want:
		var re := RegEx.create_from_string("const float %s = ([0-9.]+);" % nm)
		var m := re.search(src)
		all = all and m != null and absf(float(m.get_string(1)) - float(want[nm])) < 1e-6
	_ok(all, "the shader's constants are StormBase's")
	var sky := FileAccess.get_file_as_string("res://core/env/sky.gdshader")
	var pg := FileAccess.get_file_as_string("res://project.godot")
	var decl := true
	for nm: String in ["storm_base_a", "storm_base_b", "storm_base_c"]:
		decl = decl and sky.contains("global uniform vec4 %s;" % nm) and pg.contains("%s={" % nm)
	_ok(decl, "its three globals are declared in the sky shader and in project.godot")
	_ok(src.contains("if( storm_base_b.w > 0.001 )") and sky.contains("if( storm_base_b.w > 0.001 )"),
		"nothing of it runs at strength 0")
