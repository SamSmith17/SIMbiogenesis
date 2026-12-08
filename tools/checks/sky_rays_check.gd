extends "res://tools/checks/sunset_look_check.gd"

## Sun rays (F-047 slice 4) on a REAL world (sandbox, read-only; an open site):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/sky_rays_check.gd -Label sky_rays -Timeout 600
## Scattered cumulus and a low sun: the same picture with the rays on and off (shots under
## screenshots\sky_rays\). Asserts that they change the sky near the sun, leave its mean brightness,
## fan out FROM the sun (a spoke changes less along itself than across), are drawn only when
## something moves, and are gone under an empty sky, with a high sun and with the setting at 0. Prints their GPU cost.


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	_out = "user://screenshots/sky_rays"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	var drv: Node = main.get_node_or_null("CloudSky")
	var rays: SkyRays = main.get_node_or_null("SkyRays")
	var solar: Node = main.find_child("SolarUI", true, false)
	var clock: Object = main.get("clock")
	_ok(drv != null and rays != null and solar != null, "Main made the rays beside the cloud deck")
	if not _fails.is_empty():
		return {"ok": false, "failures": _fails}
	var vp := main.get_viewport()
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("month", 2)
	main.set("day", 10)
	vp.use_taa = false
	solar.set_process(false)
	main.set("horizon_inputs_override", {"rh": 65.0, "rain_mmh": 0.0})
	main.call("set_cloud_detail", 2)
	main.call("set_sun_ray_strength", 1.0)
	_hide_ui(main)
	await _frames(tree, 30)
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
	await tree.create_timer(2.0).timeout

	var deck := CloudDeck.preset("fair_cu")
	(deck["layers"][0] as Dictionary)["cover"] = 0.22
	deck["total_cover"] = 0.22
	for alt in [3.0, -1.0, 12.0]:
		_set_hour(main, _hour_for_altitude(main, clock, float(alt), true))
		await _force(tree, main, drv, solar, deck)
		await _frames(tree, 24)
		_aim2(cam, eye, _to_sun(clock), "sunset")
		await _frames(tree, SETTLE_FRAMES)
		var on: Image = await _grab(main)
		var lit := float(rays.state()["strength"])
		rays.set_suspended(true)
		await _frames(tree, 8)
		var off: Image = await _grab(main)
		rays.set_suspended(false)
		on.save_png("%s/sun_%d_on.png" % [_out, int(alt)])
		off.save_png("%s/sun_%d_off.png" % [_out, int(alt)])
		var d := _compare(on, off, cam, _to_sun(clock), eye)
		print("sky-rays: sun %.0f deg: strength %.2f, spread %.4f, mean %+.4f, across / along %.2f" % [alt, lit, d[0], d[1], d[2]])
		if alt == 3.0:
			_ok(float(d[0]) > 0.008, "the rays show in the sky round a low sun", "spread %.4f" % d[0])
			_ok(absf(float(d[1])) < 0.012, "and the sky is as bright as before", "mean %+.4f" % d[1])
			_ok(float(d[2]) > 1.15, "they run outward from the sun", "across / along %.2f" % d[2])

	# ---- Drawn only when something moves ----------------------------------------------
	_set_hour(main, _hour_for_altitude(main, clock, 3.0, true))
	await _frames(tree, 40)
	var n0 := int(rays.state()["renders"])
	await _frames(tree, 60)
	_ok(int(rays.state()["renders"]) - n0 <= 2, "a held clock draws nothing", "%d in 60 frames" % (int(rays.state()["renders"]) - n0))

	# ---- What it costs ------------------------------------------------------------------
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var ms := [0.0, 0.0]
	for _rep in 4:
		for k in 2:
			rays.set_suspended(k == 0)
			await _frames(tree, 15)
			ms[k] = float(ms[k]) + 0.25 * float(await _gpu_ms(tree, rid, 1.0))
	print("sky-rays: GPU, reading them: off %.2f ms, on %.2f ms (%+.2f)" % [ms[0], ms[1], float(ms[1]) - float(ms[0])])
	_ok(float(ms[1]) - float(ms[0]) < 0.5, "reading them is cheap", "%+.2f ms" % (float(ms[1]) - float(ms[0])))

	# ---- Where there are none -------------------------------------------------------------
	main.call("set_sun_ray_strength", 0.0)
	await _frames(tree, 4)
	_ok(float(rays.state()["strength"]) == 0.0, "the setting at 0 turns them off")
	main.call("set_sun_ray_strength", 1.0)
	# Uneven mountains before the sun throw rays of their own (sun_path_check).
	rays.override = {"ridges": false}
	await _force_clear(tree, drv)
	await _frames(tree, 8)
	_ok(float(rays.state()["strength"]) == 0.0, "an empty sky has none")
	rays.override = {}
	await _force(tree, main, drv, solar, deck)
	main.set("month", 6)
	main.set("day_time", 12.5)
	await _frames(tree, 12)
	_ok(float(rays.state()["strength"]) == 0.0, "a high sun has none")

	RenderStylePrefs.set_style(style0)
	drv.call("clear_forced")
	main.set("horizon_inputs_override", {})
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	solar.set_process(true)
	await _frames(tree, 4)
	print("sky-rays %s (%d failures)" % ["PASS" if _fails.is_empty() else "FAIL", _fails.size()])
	return {"ok": _fails.is_empty(), "failures": _fails}


## [the standard deviation of on - off over the sky 8 to 35 degrees from the sun, its mean, how much more
## it changes across the spokes than along them].
func _compare(on: Image, off: Image, cam: Camera3D, sun: Vector3, eye: Vector3) -> Array:
	var v := []
	var across := 0.0
	var along := 0.0
	var size := Vector2(on.get_size())
	var scale := size.x / cam.get_viewport().get_visible_rect().size.x
	var at := func(a: float, r: float) -> float:
		var dir := SkyRayMath.dir_of(Vector2(a, r / SkyRayMath.MAX_DEG), sun)
		if dir.y < 0.08 or cam.is_position_behind(eye + dir * 100.0):
			return NAN
		var p := cam.unproject_position(eye + dir * 100.0) * scale
		if p.x < 1 or p.y < 1 or p.x >= size.x - 1 or p.y >= size.y - 1:
			return NAN
		return on.get_pixel(int(p.x), int(p.y)).get_luminance() - off.get_pixel(int(p.x), int(p.y)).get_luminance()
	for i in range(-60, 60):
		for j in 10:
			var a := i / 360.0
			var r := 10.0 + j * 2.5
			var c: float = at.call(a, r)
			if not is_finite(c):
				continue
			v.append(c)
			# The same distance across the sky, sideways and outward.
			var da: float = at.call(a + 4.0 / (TAU * sin(deg_to_rad(r)) * 57.3), r)
			var dr: float = at.call(a, r + 4.0)
			if is_finite(da) and is_finite(dr):
				across += absf(da - c)
				along += absf(dr - c)
	if v.size() < 50:
		return [0.0, 0.0, 0.0]
	var m := 0.0
	for x in v:
		m += float(x) / v.size()
	var sd := 0.0
	for x in v:
		sd += pow(float(x) - m, 2.0) / v.size()
	return [sqrt(sd), m, across / maxf(along, 1e-6)]
