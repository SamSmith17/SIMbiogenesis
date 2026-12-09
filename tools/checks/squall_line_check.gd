extends RefCounted

## A squall line (derecho) over a REAL world (sandbox; F-048 slice 5a). WRITTEN, not yet run:
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/squall_line_check.gd -Label squall_line -Timeout 900
## Extreme weather is switched on IN MEMORY and a default line comes in from the west through
## StormPlan.make at a July noon. At 25 min before, 3 min before, 1, 10 and 60 min after its front
## passes the site this prints wind / gust / rain / temperature / cloud, the hazards, and how many
## thunderstorm towers the sky driver holds (its target and what is drawn). It asserts the order of
## events (cloud, then wind, then rain, cold behind), that towers are drawn and move east with the
## line, that the sun falls under the anvil, that scrubbing back reproduces every reading, and that
## removing the storm gives the day's own weather and sky back. Two shots toward the storm (west,
## level, 60 m up) at 25 and 3 min before, under screenshots\squall\, with every CanvasLayer hidden
## for the grab and put back after.

const CLAIM := "squall_line_check"
const OUT := "user://screenshots/squall_line"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("squall-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _read(main: Node) -> Array:
	var ws := main.get_node("/root/WeatherService")
	var a := [main.get("month"), main.get("day"), main.get("day_time"), main.get("year")]
	var out: Array = []
	for f: String in ["wind_speed_ms", "wind_gust_ms", "rain_rate_mmh", "temperature_c", "cloud_cover_frac"]:
		out.append(ws.callv(f, a))
	return out


func _sun(main: Node) -> float:
	return float(main.get_node("/root/WeatherService").call("sample", "shortwave_radiation", main.get("month"),
		main.get("day"), main.get("day_time"), main.get("year")))


func _cells(drv: Node, which: String) -> Array:
	return ((drv.call("state") as Dictionary).get(which, {}) as Dictionary).get("cells", [])


func _mean_x(cells: Array) -> float:
	var s := 0.0
	for c: Dictionary in cells:
		s += float(c["x_m"])
	return s / maxf(cells.size(), 1.0)


func _frames(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame


## Moves the clock, lets the weather, the solar sum and the sky driver follow.
func _go(main: Node, drv: Node, h: float, wait_s: float = 1.6) -> void:
	main.call("set_absolute_hours", h)
	await main.get_tree().create_timer(wait_s).timeout
	drv.call("push_now")
	await _frames(main.get_tree(), 6)


func _layers() -> Array:
	var out: Array = []
	for n in (Engine.get_main_loop() as SceneTree).root.find_children("*", "CanvasLayer", true, false):
		var cl := n as CanvasLayer
		if cl.visible:
			out.append(cl)
	return out


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	var drv: Node = main.get_node_or_null("CloudSky")
	var solar: Node = main.find_child("SolarUI", true, false)
	_ok(drv != null and solar != null, "the cloud driver and SolarUI exist")
	if drv == null or solar == null:
		return {"ok": false, "fails": _fails}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var was: bool = gr.get("extreme_weather_enabled")
	var kept: Array = xw.call("storm_events")
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var vp := main.get_viewport()
	var taa0 := vp.use_taa
	vp.use_taa = false
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("year", 2024)
	main.set("month", 7)
	main.set("day", 10)
	main.set("day_time", 12.0)
	main.call("set_cloud_detail", 2)
	await tree.create_timer(3.0).timeout
	var noon := float(main.call("get_absolute_hours"))
	var arrive := noon + 1.0
	gr.set("extreme_weather_enabled", true)
	xw.call("set_storm_events", [])
	var site := SiteCentre.xz(main)

	# The day's own weather and sky, with no storm: what everything must return to.
	await _go(main, drv, arrive - 3.0 / 60.0)
	var day_read := _read(main)
	var day_solar := _sun(main)
	var day_cells := _cells(drv, "deck").size()
	_ok(is_finite(float(day_read[0])), "the site has weather for July 2024 (%s)" % str(day_read))

	var ev := StormPlan.make({"kind": "squall_line", "arrives_abs_h": arrive, "from_deg": 270.0, "label": "Check line"}, site)
	_ok(not ev.is_empty(), "StormPlan made a squall line")
	xw.call("add_storm_event", ev)
	await tree.create_timer(1.0).timeout

	var marks := [[-25.0, "-25"], [-3.0, "-3"], [1.0, "+1"], [10.0, "+10"], [60.0, "+60"]]
	var reads := {}
	var solar_at := {}
	var cells_at := {}
	var ids := {}
	for m: Array in marks:
		var mins := float(m[0])
		await _go(main, drv, arrive + mins / 60.0)
		var r := _read(main)
		reads[m[1]] = r
		solar_at[m[1]] = _sun(main)
		var hz: Dictionary = xw.call("current")
		var tc := _cells(drv, "target")
		var dc := _cells(drv, "deck")
		cells_at[m[1]] = dc
		ids[m[1]] = str(hz.get("id", ""))
		print("squall-check %5s min: wind %.1f gust %.1f rain %.1f mm/h temp %.1f C cloud %.2f sun %.0f W/m2 hazard %s (%.2f) cells target %d drawn %d" % [
			m[1], float(r[0]), float(r[1]), float(r[2]), float(r[3]), float(r[4]), solar_at[m[1]],
			ids[m[1]], float(hz.get("severity", 0.0)), tc.size(), dc.size()])
	var r25: Array = reads["-25"]
	var r3: Array = reads["-3"]
	var r1: Array = reads["+1"]
	var r10: Array = reads["+10"]
	var r60: Array = reads["+60"]
	_ok(float(r25[4]) > float(day_read[4]) + 0.15, "25 min ahead the anvil already clouds the sky")
	_ok(absf(float(r3[0]) - float(day_read[0])) < 1.0 and float(r3[2]) == float(day_read[2]), "3 min ahead the wind and rain are the day's own")
	_ok(float(r1[0]) > 25.0 and float(r1[1]) > float(r1[0]), "1 min after the front it blows a gale and gusts")
	_ok(float(r1[2]) > 20.0, "and rains hard")
	_ok(float(r1[3]) < float(day_read[3]) - 3.0, "the air is colder")
	_ok(float(r10[0]) < float(r1[0]) and float(r10[0]) > 20.0 and float(r10[2]) > 20.0, "10 min behind it still blows hard in heavy rain")
	_ok(float(r60[0]) < 10.0 and float(r60[2]) > 1.0 and float(r60[2]) < 10.0, "an hour behind: a light following wind and the trailing rain")
	_ok(float(solar_at["-3"]) < day_solar * 0.8, "the sun reading falls under the cloud before the front arrives")
	_ok(float(solar_at["+10"]) < day_solar * 0.5, "and under the rain")
	_ok(ids["+1"] in ["damaging_winds", "thunderstorm"], "the hazard is the storm, not dust (%s)" % ids["+1"])

	var c25: Array = cells_at["-25"]
	var c3: Array = cells_at["-3"]
	_ok(c25.size() > 0 and c3.size() > 0, "thunderstorm towers are drawn in the sky (%d, %d)" % [c25.size(), c3.size()])
	_ok(day_cells == 0 or day_cells < c3.size(), "the day's own sky had none like them")
	_ok(c3.size() > 0 and c25.size() > 0 and _mean_x(c3) > _mean_x(c25) + 15000.0, "and they move east with the line")

	# Shots toward the storm.
	var pc := vp.get_camera_3d()
	var eye := (pc.global_position if pc != null else Vector3(site.x, 2.0, site.y)) + Vector3(0.0, 60.0, 0.0)
	var cam := Camera3D.new()
	cam.far = pc.far if pc != null else 4000.0
	cam.fov = 70.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	cam.global_position = eye
	cam.look_at(eye + Vector3(-1000.0, 90.0, 0.0), Vector3.UP)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var hidden := _layers()
	for cl in hidden:
		(cl as CanvasLayer).visible = false
	for m: Array in [[-25.0, "m25"], [-10.0, "m10"], [-3.0, "m03"], [4.0, "p04"]]:
		await _go(main, drv, arrive + float(m[0]) / 60.0, 2.5)
		await _frames(tree, 20)
		if str(m[1]) == "m03":
			# The line's dark base (StormBase) stands in the sky to the west, not yet overhead.
			var sb: Dictionary = (drv.call("state") as Dictionary).get("storm_base", {})
			_ok(not sb.is_empty() and int(sb.get("shape", -1)) == StormBase.SHAPE_LINE
				and StormBase.cover_at(sb, site.x, site.y) == 0.0 and StormBase.cover_at(sb, site.x - 15000.0, site.y) > 0.9,
				"the line's dark base is in the sky behind its front, not yet over the site")
		var img := vp.get_texture().get_image()
		var path := "%s/squall_%s.png" % [OUT, m[1]]
		img.save_png(path)
		print("squall-check shot: %s" % ProjectSettings.globalize_path(path))
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()

	# Scrubbing back gives what going forward gave.
	for m: Array in [[10.0, "+10"], [-25.0, "-25"], [1.0, "+1"]]:
		await _go(main, drv, arrive + float(m[0]) / 60.0)
		_ok(_read(main) == reads[m[1]], "scrubbed back to %s min: the same readings" % m[1])

	# Taking it away gives the day back.
	_ok(bool(xw.call("remove_storm_event", str(ev["id"]))), "removed")
	await tree.create_timer(1.0).timeout
	await _go(main, drv, arrive - 3.0 / 60.0)
	_ok(_read(main) == day_read, "with the line gone the weather is the day's own again")
	_ok(absf(_sun(main) - day_solar) < 0.05, "and so is the sun")
	_ok(_cells(drv, "deck").size() == day_cells, "and the sky's towers")
	_ok(((drv.call("state") as Dictionary).get("storm_base", {}) as Dictionary).is_empty(), "and no storm base is left in the sky")

	xw.call("set_storm_events", kept)
	gr.set("extreme_weather_enabled", was)
	RenderStylePrefs.set_style(style0)
	vp.use_taa = taa0
	print("squall-check done: %s" % ("all PASS" if _fails.is_empty() else "%d FAILURE(S)" % _fails.size()))
	return {"ok": _fails.is_empty(), "fails": _fails}
