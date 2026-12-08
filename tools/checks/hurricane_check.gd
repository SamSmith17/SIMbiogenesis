extends RefCounted

## A hurricane over the Newport Coast world (sandbox; F-048 slice 7a). run it with
##   tools\harness.ps1 -World newport -RunScript res://tools/checks/hurricane_check.gd -Label hurricane -Timeout 1500
## Extreme weather is switched on IN MEMORY and a Category 3 hurricane from the south-west puts its eye
## over the site marker at a July noon (the sea is to the west). The clock is held; readings are taken
## 8 h before, at the first eyewall (-1.5 h), in the eye, at the second eyewall (+1.5 h) and 16 h after:
## wind, its bearing, rain, cloud, pressure, the sea level and the wave height, and the hazard. Asserts
## the strong wind either side of a calm eye whose wind has turned round, no rain and an open sky in
## the eye, the lowest pressure there, the sea risen over the no-storm sea at the eyewall and back
## after, higher waves, and that taking the storm away gives the same bits as before. Shots under
## screenshots\hurricane\: out over the water, and up at the sky, before, at the first eyewall, in the
## eye (up, out to sea, inland) and after.

const CLAIM := "hurricane_check"
const OUT := "user://screenshots/hurricane"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("hurricane-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame


func _smp(main: Node, var_name: String) -> float:
	return float(main.get_node("/root/WeatherService").call("sample", var_name, main.get("month"),
		main.get("day"), main.get("day_time"), main.get("year")))


func _swing(a: float, b: float) -> float:
	var d := fposmod(a - b, 360.0)
	return minf(d, 360.0 - d)


## Moves the clock and lets the weather, the sea and the sky driver follow.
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


func _shoot(main: Node, vp: Viewport, eye: Vector3, target: Vector3, file: String) -> void:
	var pc := vp.get_camera_3d()
	var cam := Camera3D.new()
	cam.far = pc.far if pc != null else 6000.0
	cam.fov = 75.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	cam.global_position = eye
	cam.look_at(target, Vector3.UP)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var hidden := _layers()
	for cl in hidden:
		(cl as CanvasLayer).visible = false
	await _frames(main.get_tree(), 20)
	var path := "%s/%s.png" % [OUT, file]
	vp.get_texture().get_image().save_png(path)
	print("hurricane-check shot: %s" % ProjectSettings.globalize_path(path))
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()


## The storm's own fall of the pressure here (the weather archive carries none to add it to).
func _press(h: float) -> float:
	var f := StormOverlay.field(h)
	return 1013.0 + float(f["pressure_d_hpa"]) * float(f.get("press_w", f["w"]))


func _read(main: Node, svc: SeaLevelService, h: float) -> Dictionary:
	return {"wind": _smp(main, "wind_speed_10m") / 3.6, "dir": _smp(main, "wind_direction_10m"),
		"rain": _smp(main, "precipitation"), "cloud": _smp(main, "cloud_cover") / 100.0,
		"press": _press(h), "level": svc.model().level_at(h),
		"hs": float(svc.wave_state_at(h).get("hs", 0.0))}


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	var drv: Node = main.get_node_or_null("CloudSky")
	var loader := main.get_node_or_null("TerrainLoader")
	_ok(drv != null and loader != null, "the cloud driver and the loader exist")
	if drv == null or loader == null:
		return {"ok": false, "fails": _fails}
	var svc: SeaLevelService = loader.call("coast")
	_ok(svc != null, "this world has a coast")
	if svc == null:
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
	var t_wait := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_wait < 240000:
		var st0 := svc.status()
		if bool(st0["active"]) and bool(st0["spill_ready"]):
			break
		await tree.process_frame
	_ok(bool(svc.status()["active"]), "the sea stands")
	var noon := float(main.call("get_absolute_hours"))
	gr.set("extreme_weather_enabled", true)
	xw.call("set_storm_events", [])
	var site := SiteCentre.xz(main)

	var marks := [[-8.0, "before"], [-1.5, "wall1"], [0.0, "eye"], [1.5, "wall2"], [16.0, "after"]]
	var base := {}
	for m: Array in marks:
		await _go(main, drv, noon + float(m[0]), 1.2)
		base[m[1]] = _read(main, svc, noon + float(m[0]))

	var ev := StormPlan.make({"kind": "hurricane", "arrives_abs_h": noon, "from_deg": 225.0, "miss_m": 0.0,
		"peak_ms": 55.0, "radius_m": 30000.0, "lat": float(main.get("latitude")), "label": "Check hurricane"}, site)
	_ok(not ev.is_empty(), "StormPlan made a hurricane")
	xw.call("add_storm_event", ev)
	await tree.create_timer(1.0).timeout
	var sm := StormPlan.summary(ev, site)
	_ok(bool(sm["hits"]) and bool(sm["eye_over"]), "the eye passes over the site (%.0f m)" % float(sm["closest_m"]))
	print("hurricane-check: %s" % StormPlan.words(ev, site))

	var reads := {}
	var ids := {}
	for m: Array in marks:
		var h := noon + float(m[0])
		await _go(main, drv, h, 1.4)
		await tree.create_timer(0.4).timeout
		reads[m[1]] = _read(main, svc, h)
		ids[m[1]] = str((xw.call("current") as Dictionary).get("id", ""))
		var r: Dictionary = reads[m[1]]
		var b: Dictionary = base[m[1]]
		print("hurricane-check %6s: wind %.1f from %.0f rain %.1f cloud %.2f press %.1f sea %+.2f m (day %.2f) hs %.1f m (day %.1f) hazard %s" % [
			m[1], float(r["wind"]), float(r["dir"]), float(r["rain"]), float(r["cloud"]), float(r["press"]),
			float(r["level"]), float(b["level"]), float(r["hs"]), float(b["hs"]), ids[m[1]]])
	var w1: Dictionary = reads["wall1"]
	var e: Dictionary = reads["eye"]
	var w2: Dictionary = reads["wall2"]
	var af: Dictionary = reads["after"]
	var bf: Dictionary = reads["before"]
	_ok(float(w1["wind"]) > 35.0 and float(w2["wind"]) > 35.0, "a gale at both eyewalls (%.0f, %.0f m/s)" % [float(w1["wind"]), float(w2["wind"])])
	_ok(float(e["wind"]) < 12.0, "the eye is calm (%.1f m/s)" % float(e["wind"]))
	_ok(_swing(float(w1["dir"]), float(w2["dir"])) > 120.0, "the wind has turned round between the eyewalls")
	_ok(float(e["rain"]) < 0.5 and float(e["cloud"]) < 0.35, "no rain and an open sky in the eye")
	_ok(float(w1["rain"]) > 25.0, "heavy rain at the eyewall (%.0f mm/h)" % float(w1["rain"]))
	_ok(float(e["press"]) < float(w1["press"]) and float(e["press"]) < float(w2["press"]) and float(e["press"]) < float(bf["press"]) - 40.0,
		"the pressure is lowest in the eye (%.0f hPa)" % float(e["press"]))
	_ok(float(bf["press"]) < float(base["before"]["press"]) - 3.0, "pressure is already falling 8 h out")
	# From the south-west onto a west coast the first wall blows off the land and the second onto it.
	var up1 := float(w1["level"]) - float(base["wall1"]["level"])
	var up2 := float(w2["level"]) - float(base["wall2"]["level"])
	_ok(up2 > 1.0 and up2 < 6.0 and up2 > up1 + 0.5, "the sea comes up with the onshore wall (%+.2f m, %+.2f m at the first)" % [up2, up1])
	_ok(absf(float(af["level"]) - float(base["after"]["level"])) < 0.5, "and back after (%+.2f m)" % (float(af["level"]) - float(base["after"]["level"])))
	_ok(float(w1["hs"]) > float(base["wall1"]["hs"]) + 2.0, "the swell runs in against the first wall's wind (%.1f m)" % float(w1["hs"]))
	_ok(float(w2["hs"]) > float(w1["hs"]), "and the second wall's sea is higher (%.1f m)" % float(w2["hs"]))
	_ok(ids["wall1"] != "", "a hazard is resolved at the eyewall (%s)" % ids["wall1"])
	var bd := svc.model().breakdown_at(noon + 1.5)
	_ok((bd["parts"] as Dictionary).has("storm") and float((bd["parts"] as Dictionary)["storm"]) > 0.3, "the breakdown names the storm's part")

	# Shots: out over the water, and up at the sky.
	var pc := vp.get_camera_3d()
	var eye := (pc.global_position if pc != null else Vector3(site.x, 2.0, site.y)) + Vector3(0.0, 8.0, 0.0)
	var views := [["before", -3.0], ["wall1", -1.5], ["eye", 0.0], ["after", 16.0]]
	for v: Array in views:
		await _go(main, drv, noon + float(v[1]), 2.4)
		await _shoot(main, vp, eye, eye + Vector3(-1000.0, -20.0, -300.0), "%s_sea" % str(v[0]))
		await _shoot(main, vp, eye, eye + Vector3(-300.0, 900.0, -100.0), "%s_up" % str(v[0]))
	await _go(main, drv, noon, 2.4)
	await _shoot(main, vp, eye, eye + Vector3(1000.0, 60.0, 300.0), "eye_inland")

	# Taking it away gives the day back, bit for bit.
	_ok(bool(xw.call("remove_storm_event", str(ev["id"]))), "removed")
	await tree.create_timer(1.0).timeout
	var same := true
	for m: Array in marks:
		var h2 := noon + float(m[0])
		await _go(main, drv, h2, 1.2)
		await tree.create_timer(0.4).timeout
		var r2 := _read(main, svc, h2)
		same = same and r2 == base[m[1]]
	_ok(same, "with it gone the weather, the sea and the waves are the day's own again")

	xw.call("set_storm_events", kept)
	gr.set("extreme_weather_enabled", was)
	RenderStylePrefs.set_style(style0)
	vp.use_taa = taa0
	print("hurricane-check done: %s" % ("all PASS" if _fails.is_empty() else "%d FAILURE(S)" % _fails.size()))
	return {"ok": _fails.is_empty(), "fails": _fails}
