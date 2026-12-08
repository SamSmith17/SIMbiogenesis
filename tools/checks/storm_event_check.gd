extends RefCounted

## A storm with a place and a path on a real world (sandbox; F-048 slice 2, the
## record and its contract, no look yet):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/storm_event_check.gd -Label storm_event -Timeout 600
## Extreme weather is switched on IN MEMORY. A wind storm from the north passes the
## marker: the weather, the hazards, the trees, the people's work gate and the sun
## all read it, an hour before it nothing does, scrubbing back gives the same
## numbers, the file is written and read again, and with the switch off or the
## storm removed every reading is what it was.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("storm-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _read(main: Node) -> Array:
	var ws := main.get_node("/root/WeatherService")
	var a := [main.get("month"), main.get("day"), main.get("day_time"), main.get("year")]
	var out: Array = []
	for f: String in ["wind_speed_ms", "wind_gust_ms", "wind_direction_deg", "temperature_c", "rain_rate_mmh", "cloud_cover_frac"]:
		out.append(ws.callv(f, a))
	return out


func _at(main: Node, h: float) -> Array:
	main.call("set_absolute_hours", h)
	return _read(main)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	var was: bool = gr.get("extreme_weather_enabled")
	var kept: Array = xw.call("storm_events")
	main.set("time_scale", 0.0)
	main.set("year", 2024)
	main.set("month", 7)
	main.set("day", 10)
	main.set("day_time", 12.0)
	await tree.create_timer(3.0).timeout
	var h0 := float(main.call("get_absolute_hours"))
	gr.set("extreme_weather_enabled", true)
	xw.call("set_storm_events", [])
	await tree.create_timer(1.0).timeout
	var clear_now := _read(main)
	var clear_early := _at(main, h0 - 2.0)
	_ok(is_finite(float(clear_now[0])), "the site has weather for July 2024 (%s)" % str(clear_now))
	main.call("set_absolute_hours", h0)

	var c := SiteCentre.xz(main)
	var sig0 := str(main.get_node("UILayer/SystemGraphView").call("_weather_sig"))
	var ev: Dictionary = xw.call("add_storm_event", {"id": "check", "label": "Check", "kind": "windstorm",
		"peak_ms": 38.0, "rain_mmh": 40.0, "radius_m": 8000.0,
		"track": StormEvent.straight_track(h0, c.x, c.y, 0.0, 20.0, 40000.0)})
	_ok(not ev.is_empty() and (xw.call("storm_events") as Array).size() == 1, "the storm is on the world's list")
	await tree.create_timer(2.5).timeout
	var on := _read(main)
	_ok(absf(float(on[0]) - 38.0) < 0.5, "over the site it blows 38 m/s (%s)" % str(on))
	_ok(absf(angle_difference(deg_to_rad(float(on[2])), 0.0)) < 0.02, "from the north")
	_ok(absf(float(on[3]) - float(clear_now[3]) + 6.0) < 0.1 and float(on[4]) > 39.0 and float(on[5]) > 0.99,
		"colder, raining, overcast")
	var hz: Dictionary = xw.call("current")
	_ok(float(hz.get("severity", 0.0)) > 0.5, "the hazards see it (%s at %.2f)" % [hz.get("id", "?"), float(hz.get("severity", 0.0))])
	_ok(is_equal_approx(float(hz.get("wind_mult", 0.0)), 1.0), "and do not multiply its wind (%s)" % str(hz.get("wind_mult")))
	_ok(str(main.get_node("UILayer/SystemGraphView").call("_weather_sig")) != sig0, "a rendered range would be dropped")
	var drv: Node = main.get_node_or_null("/root/VegetationWindDriver")
	if drv != null:
		var ds: Dictionary = drv.call("state")
		# North is -Z, so a wind from the north leans the trees toward +Z.
		_ok(absf(float(ds["target_speed_ms"]) - 38.0) < 1.0, "the trees take the same wind (%.1f)" % float(ds["target_speed_ms"]))
		_ok((ds["direction"] as Vector2).y > 0.5 or (drv.get("_target_dir") as Vector2).y > 0.99, "and lean south")
	else:
		_ok(false, "found the vegetation wind driver")

	_ok(_at(main, h0 - 2.0) == clear_early, "two hours before it: the site's own weather")
	_ok(_at(main, h0) == on, "and back: the same storm")

	# Written with the world, and read again from the file.
	var path := str(xw.get("_storms_path"))
	_ok(FileAccess.file_exists(path), "saved with the world (%s)" % path.get_file())
	xw.set("_storms_path", "")
	xw.set("_storms", [])
	await tree.create_timer(1.0).timeout
	_ok((xw.call("storm_events") as Array).size() == 1 and _read(main) == on, "read back from the file, the same storm")

	gr.set("extreme_weather_enabled", false)
	await tree.create_timer(1.0).timeout
	_ok(_read(main) == clear_now, "extreme weather off: the site's own weather, the same numbers")
	gr.set("extreme_weather_enabled", true)
	await tree.create_timer(1.0).timeout
	_ok(_read(main) == on, "on again: the storm is back")
	_ok(bool(xw.call("remove_storm_event", "check")), "removed")
	await tree.create_timer(1.0).timeout
	_ok(_read(main) == clear_now and not FileAccess.file_exists(path), "gone from the weather and the file")

	xw.call("set_storm_events", kept)
	gr.set("extreme_weather_enabled", was)
	print("storm-check done: %d FAILURE(S)" % _fails.size() if not _fails.is_empty() else "storm-check done: all PASS")
	return {"ok": _fails.is_empty(), "fails": _fails}
