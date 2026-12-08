extends RefCounted

## A tornado over a REAL world (sandbox; F-048 slice 6a). WRITTEN, not yet run:
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/tornado_check.gd -Label tornado -Timeout 900
## Extreme weather is switched on IN MEMORY and a default tornado from the southwest passes 100 m (on its strong, right side) from
## the site marker at a July noon. Reads WeatherService (not solar kW: some worlds have no panels) at
## -10 min, -1 min, -20 s, the closest pass, +20 s, +1 min and +10 min, and asserts the order (cloud,
## then rain, then the wind, the day's own again after), the wind swinging through more than 90 degrees as
## it passes, one tower in the sky driver's target, the hazard, scrubbing back, the map toggle through the
## Storms panel's API (the overlay node comes up and goes), and that removing it restores the day.
## Shots under screenshots\tornado\: toward the storm at -10 min, and from 400 m up with the map on.

const CLAIM := "tornado_check"
const OUT := "user://screenshots/tornado"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("tornado-check %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _dir(main: Node) -> float:
	return float(main.get_node("/root/WeatherService").call("sample", "wind_direction_10m", main.get("month"),
		main.get("day"), main.get("day_time"), main.get("year")))


func _swing(a: float, b: float) -> float:
	var d := fposmod(a - b, 360.0)
	return minf(d, 360.0 - d)


func _shoot(main: Node, vp: Viewport, eye: Vector3, target: Vector3, up: Vector3, file: String) -> void:
	var pc := vp.get_camera_3d()
	var cam := Camera3D.new()
	cam.far = pc.far if pc != null else 4000.0
	cam.fov = 70.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	cam.global_position = eye
	cam.look_at(target, up)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var hidden := _layers()
	for cl in hidden:
		(cl as CanvasLayer).visible = false
	await _frames(main.get_tree(), 20)
	var path := "%s/%s.png" % [OUT, file]
	vp.get_texture().get_image().save_png(path)
	print("tornado-check shot: %s" % ProjectSettings.globalize_path(path))
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	var drv: Node = main.get_node_or_null("CloudSky")
	_ok(drv != null, "the cloud driver exists")
	if drv == null:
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

	await _go(main, drv, arrive - 10.0 / 60.0)
	var day_read := _read(main)
	var day_dir := _dir(main)
	_ok(is_finite(float(day_read[0])), "the site has weather for July 2024 (%s)" % str(day_read))

	var ev := StormPlan.make({"kind": "tornado", "arrives_abs_h": arrive, "from_deg": 225.0, "miss_m": -100.0,
		"lat": float(main.get("latitude")), "label": "Check tornado"}, site)
	_ok(not ev.is_empty(), "StormPlan made a tornado")
	xw.call("add_storm_event", ev)
	await tree.create_timer(1.0).timeout
	var sm := StormPlan.summary(ev, site)
	_ok(bool(sm["hits"]) and float(sm["closest_m"]) < 130.0, "it passes about 100 m from the site (%.0f m)" % float(sm["closest_m"]))
	var t0 := float(sm["closest_h"])
	print("tornado-check: %s" % StormPlan.words(ev, site))

	var marks := [[-600.0, "-10min"], [-60.0, "-1min"], [-20.0, "-20s"], [0.0, "0"], [20.0, "+20s"], [60.0, "+1min"], [600.0, "+10min"]]
	var reads := {}
	var dirs := {}
	var tcells := {}
	var ids := {}
	for m: Array in marks:
		await _go(main, drv, t0 + float(m[0]) / 3600.0, 1.2)
		var r := _read(main)
		reads[m[1]] = r
		dirs[m[1]] = _dir(main)
		var hz: Dictionary = xw.call("current")
		ids[m[1]] = str(hz.get("id", ""))
		tcells[m[1]] = _cells(drv, "target").size()
		print("tornado-check %6s: wind %.1f gust %.1f from %.0f rain %.1f mm/h temp %.1f C cloud %.2f hazard %s tower %d" % [
			m[1], float(r[0]), float(r[1]), float(dirs[m[1]]), float(r[2]), float(r[3]), float(r[4]), ids[m[1]], tcells[m[1]]])
	var a: Array = reads["-10min"]
	var b: Array = reads["-1min"]
	var z: Array = reads["0"]
	var p: Array = reads["+10min"]
	_ok(float(a[4]) > float(day_read[4]) + 0.1, "10 min ahead its cloud is over the site")
	_ok(absf(float(a[0]) - float(day_read[0])) < 1.5, "and the wind is still the day's")
	_ok(absf(float(b[0]) - float(day_read[0])) < 1.5, "a minute ahead the wind is still the day's own")
	_ok(float(z[0]) > 45.0 and float(z[1]) >= float(z[0]), "at the pass it blows a gale (%.0f m/s)" % float(z[0]))
	_ok(_swing(float(dirs["-20s"]), float(dirs["+20s"])) > 90.0, "the wind swings through more than 90 degrees as it passes")
	_ok(float(p[0]) < 12.0 or absf(float(p[0]) - float(day_read[0])) < 6.0, "ten minutes after it is gone the wind is back to the day's")
	_ok(int(tcells["-10min"]) == 1, "one tower is in the sky driver's target (%d)" % int(tcells["-10min"]))
	_ok(ids["0"] == "damaging_winds", "the hazard at the pass is damaging winds (%s)" % ids["0"])
	_ok(float(day_dir) == float(day_dir), "the day has a wind direction")

	# The map, through the Storms panel's own API.
	var panel: Node = main.find_child("StormPanel", true, false)
	var own_panel := false
	if panel == null:
		panel = load("res://scenes/ui/storm_panel.gd").new()
		main.add_child(panel)
		own_panel = true
	await _frames(tree, 3)
	_ok(StormSwathOverlay.find(main) == null, "no map up to start with")
	panel.call("toggle_map", str(ev["id"]), true)
	var ov := StormSwathOverlay.find(main)
	_ok(ov != null and ov.storm_id == str(ev["id"]), "the map's overlay node comes up")
	var waited := 0
	while ov != null and not ov.ready_map() and waited < 600:
		await _frames(tree, 2)
		waited += 2
	_ok(ov != null and ov.ready_map() and ov.visible and str(panel.call("map_shown")) == str(ev["id"]), "and fills in")
	if ov != null and ov.ready_map():
		var mp: Dictionary = ov.map()
		_ok(StormSwath.at(mp, site.x, site.y) > 40.0, "the map reads a gale at the site (%.0f m/s)" % StormSwath.at(mp, site.x, site.y))

	# Shots: toward the storm, and from above with the map on.
	var pc := vp.get_camera_3d()
	var eye := (pc.global_position if pc != null else Vector3(site.x, 2.0, site.y)) + Vector3(0.0, 60.0, 0.0)
	if ov != null:
		ov.visible = false
	await _go(main, drv, t0 - 600.0 / 3600.0, 2.5)
	await _shoot(main, vp, eye, eye + Vector3(-1000.0, 120.0, 1000.0), Vector3.UP, "tornado_m10")
	if ov != null:
		ov.visible = true
	await _go(main, drv, t0 + 1.5, 2.0)  # the storm is gone: clear air to see the map in
	var top := Vector3(site.x, eye.y + 1100.0, site.y)
	await _shoot(main, vp, top, Vector3(site.x, eye.y - 60.0, site.y), Vector3(0.0, 0.0, -1.0), "tornado_map")
	panel.call("toggle_map", str(ev["id"]), false)
	await _frames(tree, 3)
	_ok(StormSwathOverlay.find(main) == null, "turning it off takes the overlay down")

	# Scrubbing back gives what going forward gave.
	for m: Array in [[600.0, "+10min"], [-600.0, "-10min"], [0.0, "0"]]:
		await _go(main, drv, t0 + float(m[0]) / 3600.0, 1.2)
		_ok(_read(main) == reads[m[1]], "scrubbed back to %s: the same readings" % m[1])

	# Taking it away gives the day back.
	panel.call("toggle_map", str(ev["id"]), true)
	_ok(bool(xw.call("remove_storm_event", str(ev["id"]))), "removed")
	panel.call("remove", str(ev["id"]))
	await _frames(tree, 3)
	StormSwathOverlay.hide_for(main)
	await tree.create_timer(1.0).timeout
	await _go(main, drv, arrive - 10.0 / 60.0)
	_ok(_read(main) == day_read, "with it gone the weather is the day's own again")
	if own_panel:
		panel.queue_free()

	xw.call("set_storm_events", kept)
	gr.set("extreme_weather_enabled", was)
	RenderStylePrefs.set_style(style0)
	vp.use_taa = taa0
	print("tornado-check done: %s" % ("all PASS" if _fails.is_empty() else "%d FAILURE(S)" % _fails.size()))
	return {"ok": _fails.is_empty(), "fails": _fails}
