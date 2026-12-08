extends "res://tools/checks/sunset_look_check.gd"

## Thunderstorms and their lightning on a REAL world (sandbox, read-only; an open site):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/storm_lightning_check.gd -Label storms -Timeout 600
## The cb_anvil deck forced over the site, at night and by day (shots under screenshots\storms\): a flash inside the
## tower lights the tower and not the sky beside it, a bolt stands between its base and the land and lights the
## land; flashes come by themselves while the clock runs and not while it is held, at the setting 0 or with no
## storm; a storm seen growing over two hours; what a flash and the towers cost the GPU.


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	_out = "user://screenshots/storms"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	var drv: Node = main.get_node_or_null("CloudSky")
	var fx: LightningVfx = main.get_node_or_null("LightningVfx")
	var solar: Node = main.find_child("SolarUI", true, false)
	var clock: Object = main.get("clock")
	_ok(drv != null and fx != null and solar != null, "Main made the lightning beside the cloud deck")
	if not _fails.is_empty():
		return {"ok": false, "failures": _fails}
	var vp := main.get_viewport()
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("month", 7)
	main.set("day", 10)
	vp.use_taa = false
	solar.set_process(false)
	main.set("horizon_inputs_override", {"rh": 55.0, "rain_mmh": 0.0})
	main.call("set_cloud_detail", 2)
	main.call("set_lightning_amount", 1.0)
	_hide_ui(main)
	await _frames(tree, 30)
	var pc := vp.get_camera_3d()
	var eye := (pc.global_position if pc != null else Vector3(0.0, 2.0, 0.0)) + Vector3(0.0, 25.0, 0.0)
	_fov0 = pc.fov if pc != null else 75.0
	var cam := Camera3D.new()
	cam.far = pc.far if pc != null else 4000.0
	cam.fov = 65.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	await tree.create_timer(2.0).timeout

	var deck := CloudDeck.preset("cb_anvil")
	(deck["layers"][0] as Dictionary)["cover"] = 0.15
	# One storm, a good way off so that all of it is in the picture.
	var c0: Dictionary = deck["cells"][0]
	c0["x_m"] = eye.x - 12000.0
	c0["z_m"] = eye.z - 14000.0
	deck["cells"] = [c0]
	var at := Vector3(float(c0["x_m"]), 0.0, float(c0["z_m"]))
	var flat := Vector3(at.x - eye.x, 0.0, at.z - eye.z).normalized()
	for night in [true, false]:
		var tag := "night" if night else "day"
		_set_hour(main, _hour_for_altitude(main, clock, -16.0 if night else 30.0, true))
		await _force(tree, main, drv, solar, deck)
		cam.global_position = eye
		cam.look_at(eye + flat * 100.0 + Vector3.UP * 22.0, Vector3.UP)
		await _frames(tree, SETTLE_FRAMES)
		fx.clear()
		await _frames(tree, 2)
		var dark: Image = await _grab(main)
		dark.save_png("%s/%s_none.png" % [_out, tag])
		# By hand, so that each is caught at its brightest: the process is held while it is grabbed.
		fx.set_process(false)
		for kind in 2:
			fx.clear()
			_ok(fx.strike_now(kind, 0, 11 + kind), "%s: the storm can flash (%s)" % [tag, ["inside", "to the ground"][kind]])
			fx.hold_at(0.001 if kind == 0 else StormLightning.LEADER_S + 0.004)
			await _frames(tree, 6)
			var lit: Image = await _grab(main)
			lit.save_png("%s/%s_%s.png" % [_out, tag, ["cloud", "ground"][kind]])
			var st := fx.state()
			var tower := _gain(lit, dark, cam, eye, (st["sent_a"] as Vector4), 0.05)
			var beside := _gain(lit, dark, cam, eye, (st["sent_a"] as Vector4), 0.05, flat.cross(Vector3.UP) * 14.0)
			print("storm-lightning: %s %s: tower %+.3f, beside it %+.3f, land light %.3f" % [tag, ["cloud", "ground"][kind], tower, beside, float(st["light"])])
			if night:
				_ok(tower > 0.06, "night: the flash lights the cloud it is in", "%+.3f" % tower)
				_ok(absf(beside) < 0.4 * tower, "night: and not the sky beside it", "%+.3f" % beside)
			else:
				_ok(tower < 0.25, "day: a flash inside a sunlit cloud is faint", "%+.3f" % tower)
			if kind == 1:
				_ok(int(st["bolts"]) == 1 and float(st["light"]) > 0.005, "%s: a bolt is drawn and the land is lit a little" % tag, str(st["light"]))
		# A near one.
		if night:
			fx.clear()
			var near := c0.duplicate()
			near["x_m"] = eye.x + flat.x * 3000.0
			near["z_m"] = eye.z + flat.z * 3000.0
			var d2 := deck.duplicate(true)
			d2["cells"] = [near]
			await _force(tree, main, drv, solar, d2)
			cam.look_at(eye + flat * 100.0 + Vector3.UP * 12.0, Vector3.UP)
			await _frames(tree, SETTLE_FRAMES)
			var before: Image = await _grab(main)
			fx.strike_now(1, 0, 21)
			fx.hold_at(StormLightning.LEADER_S + 0.004)
			await _frames(tree, 6)
			var after: Image = await _grab(main)
			after.save_png("%s/night_near.png" % _out)
			_ok(_mean(after, 0.8, 1.0) > _mean(before, 0.8, 1.0) + 0.01, "night: a near bolt lights the land", "%.3f, before %.3f" % [_mean(after, 0.8, 1.0), _mean(before, 0.8, 1.0)])
			_ok(not (fx.state()["claps"] as Array).is_empty(), "and its thunder is on its way")
		fx.clear()
		fx.set_process(true)

	# ---- By themselves ---------------------------------------------------------------------
	_set_hour(main, _hour_for_altitude(main, clock, -16.0, true))
	await _force(tree, main, drv, solar, deck)
	var n0: Array = fx.state()["counts"]
	await tree.create_timer(6.0).timeout
	_ok(fx.state()["counts"] == n0, "a held clock: no lightning")
	main.set("time_scale", 60.0 / 3600.0)
	await tree.create_timer(20.0).timeout
	var n1: Array = fx.state()["counts"]
	var got := int(n1[0]) + int(n1[1]) - int(n0[0]) - int(n0[1])
	_ok(got >= 2 and got <= 22, "the clock running: flashes come, not a strobe", "%d in 20 s" % got)
	main.call("set_lightning_amount", 0.0)
	await tree.create_timer(1.0).timeout
	var n2: Array = fx.state()["counts"]
	await tree.create_timer(5.0).timeout
	_ok(fx.state()["counts"] == n2 and (fx.state()["sent_a"] as Vector4).w == 0.0, "the setting at 0: none")
	main.call("set_lightning_amount", 1.0)
	await _force(tree, main, drv, solar, CloudDeck.preset("fair_cu"))
	await tree.create_timer(1.0).timeout
	_ok(int(fx.state()["cells"]) == 0 and float(fx.state()["light"]) == 0.0, "fair weather: no storm, its light put away")
	main.set("time_scale", 0.0)

	# ---- One storm growing --------------------------------------------------------------------
	_set_hour(main, _hour_for_altitude(main, clock, 22.0, true))
	cam.look_at(eye + flat * 100.0 + Vector3.UP * 22.0, Vector3.UP)
	var ages := [0.2, 0.45, 0.7, 1.1, 1.7, 2.4]
	for i in ages.size():
		var c := CloudDeck.storm_cell(CloudDeck.Genus.CB, float(ages[i]), 99, 4711 * 16, 1300.0, 12000.0, 0.7)
		if c.is_empty():
			continue
		c["x_m"] = eye.x + flat.x * 26000.0
		c["z_m"] = eye.z + flat.z * 26000.0
		await _force(tree, main, drv, solar, {"layers": [], "cells": [c], "source": "forced", "inferred": false, "total_cover": 0.1})
		await _frames(tree, 10)
		(await _grab(main)).save_png("%s/life_%d.png" % [_out, i])

	# ---- What it costs ------------------------------------------------------------------------
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	_set_hour(main, _hour_for_altitude(main, clock, -16.0, true))
	await _force(tree, main, drv, solar, deck)
	fx.set_process(false)
	var bare := deck.duplicate(true)
	bare["cells"] = []
	var ms := [0.0, 0.0, 0.0]
	for _rep in 3:
		for k in 3:
			fx.clear()
			await _force(tree, main, drv, solar, bare if k == 0 else deck)
			if k == 2:
				fx.strike_now(1, 0, 12)
				fx.hold_at(StormLightning.LEADER_S + 0.004)
			await _frames(tree, 15)
			ms[k] = float(ms[k]) + float(await _gpu_ms(tree, rid, 1.0)) / 3.0
	print("storm-lightning: GPU: no storm %.2f ms, a storm %.2f (%+.2f), flashing %.2f (%+.2f)" % [ms[0], ms[1], float(ms[1]) - float(ms[0]), ms[2], float(ms[2]) - float(ms[1])])
	_ok(float(ms[2]) - float(ms[1]) < 0.6, "a flash is cheap", "%+.2f ms" % (float(ms[2]) - float(ms[1])))
	fx.clear()
	fx.set_process(true)

	RenderStylePrefs.set_style(style0)
	drv.call("clear_forced")
	main.set("horizon_inputs_override", {})
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	solar.set_process(true)
	await _frames(tree, 4)
	print("storm-lightning %s (%d failures)" % ["PASS" if _fails.is_empty() else "FAIL", _fails.size()])
	return {"ok": _fails.is_empty(), "failures": _fails}


## How much brighter the picture is round a point in the sky (km, world), `off` km aside.
func _gain(a: Image, b: Image, cam: Camera3D, eye: Vector3, at: Vector4, r: float, off: Vector3 = Vector3.ZERO) -> float:
	var dir := (Vector3(at.x, at.y, at.z) * 1000.0 + off * 1000.0 - eye).normalized()
	if cam.is_position_behind(eye + dir * 100.0):
		return 0.0
	var size := Vector2(a.get_size())
	var p := cam.unproject_position(eye + dir * 100.0) * (size.x / cam.get_viewport().get_visible_rect().size.x)
	var sum := 0.0
	var n := 0
	for i in range(-6, 7):
		for j in range(-6, 7):
			var q := p + Vector2(i, j) / 6.0 * r * size.y
			if q.x >= 0 and q.y >= 0 and q.x < size.x and q.y < size.y:
				sum += a.get_pixelv(Vector2i(q)).get_luminance() - b.get_pixelv(Vector2i(q)).get_luminance()
				n += 1
	return sum / maxf(n, 1.0)


func _mean(im: Image, y0: float, y1: float) -> float:
	var sum := 0.0
	var n := 0
	for y in range(int(y0 * im.get_height()), int(y1 * im.get_height()), 6):
		for x in range(0, im.get_width(), 6):
			sum += im.get_pixel(x, y).get_luminance()
			n += 1
	return sum / maxf(n, 1.0)
