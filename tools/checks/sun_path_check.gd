extends "res://tools/checks/sunset_look_check.gd"

## What stands between a low sun and the clouds (F-047 slice 5) on a REAL world (sandbox, read-only; the far ground and the
## weather toward the sun are fetched the first time; an open site with mountains round it):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/sun_path_check.gd -Label sun_path -Timeout 700
## The far ground and the skyline are there; the map on the GPU is SunPathMath's light; with cloud toward the sun a low
## deck stays grey that burns with an open way; mountains shade it too and show in the map; the real weather of a past
## evening is used and said; nothing with a high sun, at cloud detail 0 or under a forced clear sky. Prints the GPU cost
## and writes shots under screenshots\sun_path\. --sun-path-date=YYYY-MM-DD for the real evening.


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	_out = "user://screenshots/sun_path"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	var date := [2024, 2, 10]
	for arg in OS.get_cmdline_user_args():
		if str(arg).begins_with("--sun-path-date="):
			var p := str(arg).substr(16).split("-")
			date = [int(p[0]), int(p[1]), int(p[2])]
	var drv: Node = main.get_node_or_null("CloudSky")
	var path: SunPath = main.get_node_or_null("SunPath")
	var rays: SkyRays = main.get_node_or_null("SkyRays")
	var solar: Node = main.find_child("SolarUI", true, false)
	var clock: Object = main.get("clock")
	_ok(drv != null and path != null and rays != null and solar != null, "Main made it beside the cloud deck")
	if not _fails.is_empty():
		return {"ok": false, "failures": _fails}
	var vp := main.get_viewport()
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("year", int(date[0]))
	main.set("month", int(date[1]))
	main.set("day", int(date[2]))
	vp.use_taa = false
	main.set("horizon_inputs_override", {"rh": 40.0, "rain_mmh": 0.0})
	main.call("set_cloud_detail", 2)
	_hide_ui(main)
	_set_hour(main, _hour_for_altitude(main, clock, 0.0, true))
	await _frames(tree, 30)

	# ---- The real evening first: the weather drives it ---------------------------------------
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 150000 and (float(path.state()["known"]) < 0.9 or path.far().texture() == null or path.far().skyline().is_empty()):
		await tree.create_timer(0.5).timeout
	_ok(path.far().texture() != null, "the mountains round the site are here", "%.0f s" % ((Time.get_ticks_msec() - t0) * 0.001))
	var sky := path.far().skyline()
	var hi := -9.0
	for v in sky:
		hi = maxf(hi, v)
	_ok(sky.size() == FarTerrain.SKY_N and hi > 0.5, "and their skyline", "up to %.1f degrees" % hi)
	if str((drv.call("state") as Dictionary)["source"]) in SunPath.WEATHER_SOURCES:
		_ok(float(path.state()["known"]) > 0.9 and (path.state()["way"] as Array).size() == 4, "the weather toward this evening's sunset is known", str(path.state()["way"]))
		_ok(path.describe() != "", "and said on the settings page", path.describe())
		print("sun-path: %04d-%02d-%02d, glow %.2f, towers %s, %s" % [date[0], date[1], date[2], path.state()["glow"], path.state()["towers"], path.describe()])
	else:
		print("sun-path: the deck is not from the weather here (%s): the real evening is skipped" % (drv.call("state") as Dictionary)["source"])
	solar.set_process(false)

	var pc := vp.get_camera_3d()
	var eye := (pc.global_position if pc != null else Vector3(0.0, 2.0, 0.0)) + Vector3(0.0, 6.0, 0.0)
	_fov0 = pc.fov if pc != null else 75.0
	var cam := Camera3D.new()
	cam.far = pc.far if pc != null else 4000.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	await tree.create_timer(1.5).timeout

	# ---- The map is the rule ---------------------------------------------------------------------
	var way := []
	for k in SunwardSky.DIST_KM.size():
		way.append(Vector4(float(SunwardSky.DIST_KM[k]), [0.2, 0.7, 0.4, 0.1][k], [0.0, 0.5, 0.2, 0.0][k], 0.3))
	var deck := stacked("sc_overcast+ac+ci")
	await _force(tree, main, drv, solar, deck)
	_set_hour(main, _hour_for_altitude(main, clock, -1.0, true))
	for terrain in [false, true]:
		path.override = {"way": way, "terrain": terrain}
		await _frames(tree, 12)
		path.redraw_now()
		await _frames(tree, 4)
		var img := path.texture().get_image()
		var now: Dictionary = path.get("_prev")
		var rise: Callable = path.rise_fn(now) if terrain else Callable()
		var worst := 0.0
		var shade := 0.0
		for iy in range(3, 64, 12):
			for ix in range(3, 64, 12):
				var at := (Vector2(ix + 0.5, iy + 0.5) / 64.0 - Vector2(0.5, 0.5)) * 400.0
				var c := img.get_pixel(ix, iy)
				for s in 3:
					var want := SunPathMath.light((now["h"] as Vector3)[s], at, float(now["alt"]), way, rise)
					worst = maxf(worst, absf(want - [c.r, c.g, c.b][s]))
					shade += (1.0 - want) / 108.0
		_ok(worst < 0.04, "the map is SunPathMath's light%s" % (", mountains and all" if terrain else ""), "worst %.3f, mean shade %.2f" % [worst, shade])
		img.save_png("%s/map_%s.png" % [_out, "mountains" if terrain else "weather"])

	# ---- Grey or burning -----------------------------------------------------------------------------
	var shares := {}
	for probe in [["open", 0.0, false], ["cloud", 0.95, false], ["mountains", 0.0, true]]:
		var w := []
		for k in SunwardSky.DIST_KM:
			w.append(Vector4(float(k), float(probe[1]), float(probe[1]) * 0.5, 0.0))
		path.override = {"way": w, "terrain": probe[2]}
		for dk in ["sc_overcast", "ac+fair_cu"]:
			await _force(tree, main, drv, solar, stacked(dk))
			_set_hour(main, _hour_for_altitude(main, clock, 0.0, true))
			await _frames(tree, 24)
			_aim2(cam, eye, _to_sun(clock), "sunset")
			await _frames(tree, SETTLE_FRAMES)
			var im: Image = await _grab(main)
			im.save_png("%s/%s_%s.png" % [_out, str(dk).replace("+", "_"), probe[0]])
			shares["%s %s" % [dk, probe[0]]] = _warm(im)
	print("sun-path: warm share of the upper picture: %s" % str(shares))
	_ok(float(shares["sc_overcast open"]) > float(shares["sc_overcast cloud"]) + 0.15, "with an open way a low deck burns, with cloud out there it stays grey",
		"%.2f against %.2f" % [shares["sc_overcast open"], shares["sc_overcast cloud"]])

	# ---- Mountains in the light's way: sunrise with the sun a little under the horizon, where the Earth alone
	# would still leave a low deck lit (Walton: the Cascades are 145 km off) ------------------------------------
	var open_way := []
	for k in SunwardSky.DIST_KM:
		open_way.append(Vector4(float(k), 0.0, 0.0, 0.0))
	_set_hour(main, _hour_for_altitude(main, clock, -0.6, false))
	await _force(tree, main, drv, solar, stacked("sc_overcast"))
	var mean := {}
	for terrain in [false, true]:
		path.override = {"way": open_way, "terrain": terrain}
		await _frames(tree, 24)
		_aim2(cam, eye, _to_sun(clock), "sunset")
		await _frames(tree, SETTLE_FRAMES)
		var shot: Image = await _grab(main)
		shot.save_png("%s/sunrise_%s.png" % [_out, "mountains" if terrain else "flat"])
		var m: Image = path.texture().get_image()
		m.save_png("%s/map_sunrise_%s.png" % [_out, "mountains" if terrain else "flat"])
		var now2: Dictionary = path.get("_prev")
		mean[terrain] = [m.get_pixel(32, 32).r, _warm(shot)]
		mean["sea"] = SunPathMath.light((now2["h"] as Vector3).x, Vector2.ZERO, float(now2["alt"]), open_way, func(_t: float, _r: float) -> float: return 0.0)
	print("sun-path: sunrise, a low deck over the site, [light, warm share]: no ground %s, over the sea %.2f, over the mountains %s" % [mean[false], mean["sea"], mean[true]])
	_ok(float(mean["sea"]) > 0.8 and float((mean[true] as Array)[0]) < 0.5, "the mountains toward the sunrise shade the deck",
		"%.2f against %.2f over the sea" % [(mean[true] as Array)[0], mean["sea"]])

	# ---- Mountains before the sun throw rays ------------------------------------------------------------
	drv.call("force_clear")
	path.override = {"way": [Vector4(75, 0, 0, 0), Vector4(150, 0, 0, 0), Vector4(250, 0, 0, 0), Vector4(375, 0, 0, 0)]}
	main.set("horizon_inputs_override", {"rh": 75.0, "rain_mmh": 0.0})
	for alt in [0.5, -1.0]:
		_set_hour(main, _hour_for_altitude(main, clock, alt, true))
		await _frames(tree, 24)
		_aim2(cam, eye + Vector3(0.0, 250.0, 0.0), _to_sun(clock), "sunset")
		# The skyline is worked out again on a worker once the camera has moved.
		await tree.create_timer(1.0).timeout
		print("sun-path: clear sky, sun %.1f deg, rays %.2f, uneven skyline %s" % [alt, rays.state()["strength"], SkyRayMath.ridges_matter(path.far().skyline(), _to_sun(clock))])
		(await _grab(main)).save_png("%s/clear_sun_%s.png" % [_out, "up" if alt > 0.0 else "down"])

	# ---- What it costs --------------------------------------------------------------------------------------
	path.override = {"way": way}
	await _force(tree, main, drv, solar, deck)
	_set_hour(main, _hour_for_altitude(main, clock, 0.0, true))
	_aim2(cam, eye, _to_sun(clock), "up60")
	await _frames(tree, 30)
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var ms := [0.0, 0.0]
	for _rep in 4:
		for k in 2:
			path.set_suspended(k == 0)
			await _frames(tree, 15)
			ms[k] = float(ms[k]) + 0.25 * float(await _gpu_ms(tree, rid, 1.0))
	path.set_suspended(false)
	print("sun-path: GPU, reading it: off %.2f ms, on %.2f ms (%+.2f)" % [ms[0], ms[1], float(ms[1]) - float(ms[0])])
	_ok(float(ms[1]) - float(ms[0]) < 0.4, "reading it is cheap", "%+.2f ms" % (float(ms[1]) - float(ms[0])))
	var mine: SubViewport = path.get_node("Map")
	RenderingServer.viewport_set_measure_render_time(mine.get_viewport_rid(), true)
	var draw_ms := 0.0
	var cpu := 0
	for _i in 10:
		var u0 := Time.get_ticks_usec()
		path.redraw_now()
		cpu += Time.get_ticks_usec() - u0
		await _frames(tree, 3)
		draw_ms = maxf(draw_ms, RenderingServer.viewport_get_measured_render_time_gpu(mine.get_viewport_rid()))
	print("sun-path: drawing the map once: GPU %.2f ms, script %.2f ms" % [draw_ms, cpu * 0.0001])
	var n0 := int(path.state()["renders"])
	await _frames(tree, 90)
	_ok(int(path.state()["renders"]) - n0 <= 1, "a held clock draws nothing", "%d in 90 frames" % (int(path.state()["renders"]) - n0))

	# ---- Where it does not count ---------------------------------------------------------------------------------
	main.call("set_cloud_detail", 0)
	await _frames(tree, 4)
	_ok(float(path.state()["weight"]) == 0.0, "nothing at cloud detail 0")
	main.call("set_cloud_detail", 2)
	main.set("month", 6)
	main.set("day_time", 12.5)
	await _frames(tree, 8)
	_ok(float(path.state()["weight"]) == 0.0 and float(path.state()["glow"]) == 1.0, "nothing with a high sun")

	path.override = {}
	RenderStylePrefs.set_style(style0)
	drv.call("clear_forced")
	main.set("horizon_inputs_override", {})
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	solar.set_process(true)
	await _frames(tree, 4)
	print("sun-path %s (%d failures)" % ["PASS" if _fails.is_empty() else "FAIL", _fails.size()])
	return {"ok": _fails.is_empty(), "failures": _fails}


## The share of the picture's upper two thirds whose red stands well over its blue.
func _warm(img: Image) -> float:
	var im := img.duplicate() as Image
	im.resize(160, 90, Image.INTERPOLATE_BILINEAR)
	var n := 0
	for y in 60:
		for x in 160:
			var c := im.get_pixel(x, y)
			n += 1 if c.r > c.b * 1.25 else 0
	return n / 9600.0
