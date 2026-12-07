extends "res://tools/checks/cloud_types_look_check.gd"

## Sunrises and sunsets (F-047) on a REAL world (sandbox, read-only), an open site:
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/sunset_look_check.gd -Label sunset -Timeout 900
##
## Forces cloud decks and parks the clock at a ladder of sun heights, and shoots each toward
## the sun, 60 degrees up beside it, and away from it, as one contact sheet a deck:
## user://screenshots/sunset/<tag>/<deck>.png (rows = sun heights, columns = views).
##
## Asserts what a picture cannot:
##   - with the sun just under the horizon the altocumulus overhead has sunlit pixels that are
##     orange (red well over blue) AND shaded ones that are dark and bluish, in one frame;
##   - the same deck with the sun 45 degrees up has no orange in it;
##   - the moon halo: cirrostratus under a high full moon has a ring, nothing at 18 / 26 degrees
##     is brighter (skipped when no such night is found);
##   - the halo is gone with the sun 5 degrees up.
## With --sunset-baseline-shader=<res:// or absolute path of an old sky shader> it prints the
## GPU ms of both at a low sun and at midday.
## User args: --sunset-tag=<name>, --sunset-decks=a,b+c (CloudDeck presets, "+" stacks them),
## --sunset-alts=8,3,0,-2, --sunset-date=MM-DD, --sunset-only-shots.

const DECKS := ["ac", "ac+fair_cu", "fair_cu", "sc_overcast", "ci"]
const S_VIEWS := ["sunset", "up60", "horizon_anti"]


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var tag := "world"
	var decks: Array = DECKS
	var alts: Array = [6.0, 2.0, 0.0, -2.0, -4.0]
	var md := [2, 10]
	var baseline := ""
	var only_shots := false
	for arg in OS.get_cmdline_user_args():
		var a := str(arg)
		if a.begins_with("--sunset-tag="):
			tag = a.substr(13)
		elif a.begins_with("--sunset-decks="):
			decks = Array(a.substr(15).split(",", false))
		elif a.begins_with("--sunset-alts="):
			alts = Array(a.substr(14).split(",", false)).map(func(x): return float(x))
		elif a.begins_with("--sunset-date="):
			var p := a.substr(14).split("-")
			md = [int(p[0]), int(p[1])]
		elif a.begins_with("--sunset-baseline-shader="):
			baseline = a.substr(25)
		elif a == "--sunset-only-shots":
			only_shots = true
	_out = "user://screenshots/sunset/%s" % tag
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	var drv: Node = main.get_node_or_null("CloudSky")
	var mat: ShaderMaterial = main.call("_sky_material") as ShaderMaterial
	var solar: Node = main.find_child("SolarUI", true, false)
	var clock: Object = main.get("clock")
	_ok(drv != null and mat != null and solar != null and clock != null, "the driver, the sky material, SolarUI and the clock are there")
	if not _fails.is_empty():
		return {"ok": false, "failures": _fails}
	var vp := main.get_viewport()
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("month", int(md[0]))
	main.set("day", int(md[1]))
	vp.use_taa = false
	solar.set_process(false)
	main.set("horizon_inputs_override", {"rh": 0.3, "rain_mmh": 0.0})
	main.call("set_cloud_detail", 2)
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

	var cell := Vector2i(640, 360)
	var hours := []
	for alt in alts:
		hours.append(_hour_for_altitude(main, clock, float(alt), true))
	for nm in decks:
		var sheet := Image.create(S_VIEWS.size() * cell.x, alts.size() * cell.y, false, Image.FORMAT_RGB8)
		await _force(tree, main, drv, solar, stacked(str(nm)))
		for r in alts.size():
			if not is_finite(float(hours[r])):
				continue
			main.set("day_time", float(hours[r]))
			await _frames(tree, 24)
			var s := _to_sun(clock)
			for c in S_VIEWS.size():
				_aim2(cam, eye, s, str(S_VIEWS[c]))
				await _frames(tree, SETTLE_FRAMES)
				var img: Image = await _grab(main)
				img.resize(cell.x, cell.y, Image.INTERPOLATE_LANCZOS)
				sheet.blit_rect(img, Rect2i(Vector2i.ZERO, cell), Vector2i(c * cell.x, r * cell.y))
		sheet.save_png("%s/%s.png" % [_out, str(nm).replace("+", "_")])
		print("sunset-look: wrote %s/%s.png, rows sun %s deg" % [_out, str(nm).replace("+", "_"), str(alts)])

	if not only_shots:
		# ---- Orange and slate in one frame, and none of it by day -------------------
		await _force(tree, main, drv, solar, CloudDeck.preset("ac"))
		_set_hour(main, _hour_for_altitude(main, clock, -1.0, true))
		await _frames(tree, 30)
		var lo := await _colours(tree, main, drv, solar, cam, eye, clock)
		_ok(float(lo[0]) > 0.03, "sun 1 degree down: part of the altocumulus is lit orange", "%.1f %% of its pixels" % (100.0 * float(lo[0])))
		_ok(float(lo[1]) > 0.03, "and part of it is dark slate blue", "%.1f %%" % (100.0 * float(lo[1])))
		main.set("month", 6)
		main.set("day_time", 12.5)
		await _frames(tree, 30)
		var hi := await _colours(tree, main, drv, solar, cam, eye, clock)
		_ok(float(hi[0]) < 0.005, "with the sun high nothing is orange", "%.2f %%" % (100.0 * float(hi[0])))

		# ---- Waves change the picture of the same deck ----------------------------------
		_aim2(cam, eye, _to_sun(clock), "up60")
		var wd := CloudDeck.preset("ac_waves")
		await _force(tree, main, drv, solar, wd)
		await _frames(tree, 24)
		var wi: Image = await _grab(main)
		(wd["layers"][0] as Dictionary)["org"] = CloudDeck.Org.CELLS
		await _force(tree, main, drv, solar, wd)
		await _frames(tree, 24)
		var pi: Image = await _grab(main)
		wi.resize(160, 90)
		pi.resize(160, 90)
		var diff := 0.0
		for y in 90:
			for x in 160:
				diff += absf(wi.get_pixel(x, y).get_luminance() - pi.get_pixel(x, y).get_luminance()) / 14400.0
		_ok(diff > 0.01, "altocumulus in waves is another picture than in cells", "mean difference %.3f" % diff)

		# ---- The halo: high sun yes, low sun no --------------------------------------
		for probe in [["the sun high", 40.0, true], ["the sun 5 degrees up", 5.0, false]]:
			_set_hour(main, _hour_for_altitude(main, clock, float(probe[1]), true))
			await _force(tree, main, drv, solar, CloudDeck.preset("cs_halo"))
			await _frames(tree, 24)
			var ex := await _ring_excess(tree, main, cam, eye, _to_sun(clock), str(probe[0]).replace(" ", "_"))
			if bool(probe[2]):
				_ok(ex > HALO_MARGIN, "cirrostratus with %s has a 22 degree ring" % probe[0], "%+.4f" % ex)
			else:
				_ok(ex < HALO_MARGIN, "cirrostratus with %s has none" % probe[0], "%+.4f" % ex)
		await _moon(tree, main, drv, solar, cam, eye, clock)

		# ---- What it costs -------------------------------------------------------------
		if not baseline.is_empty():
			var old := Shader.new()
			old.code = FileAccess.get_file_as_string(baseline)
			var ship := mat.shader
			var rid := vp.get_viewport_rid()
			RenderingServer.viewport_set_measure_render_time(rid, true)
			main.set("month", int(md[0]))
			main.set("day", int(md[1]))
			# The old shader draws a deck in waves as one without.
			for run in [[0.0, false], [20.0, false], [0.0, true], [20.0, true]]:
				var alt := float(run[0])
				var dk := three_layer_deck()
				if bool(run[1]):
					for l in dk["layers"]:
						if CloudDeck.WAVE_SHARE.has(int((l as Dictionary)["genus"])):
							(l as Dictionary)["org"] = CloudDeck.Org.WAVES
				await _force(tree, main, drv, solar, dk)
				var hr := _hour_for_altitude(main, clock, float(alt), true)
				if not is_finite(hr):
					continue
				main.set("day_time", hr)
				await _frames(tree, 30)
				_aim2(cam, eye, _to_sun(clock), "up60")
				var ms := [0.0, 0.0]
				for _rep in 4:
					for k in 2:
						mat.shader = old if k == 0 else ship
						await _frames(tree, 20)
						ms[k] = float(ms[k]) + 0.25 * float(await _gpu_ms(tree, rid, 1.2))
				print("sunset-look: GPU, Sc + Ac + Ci%s, 60 degrees up, sun %.0f deg: before %.2f ms, now %.2f ms (%+.2f)" % [
					" in waves" if bool(run[1]) else "", alt, float(ms[0]), float(ms[1]), float(ms[1]) - float(ms[0])])
			mat.shader = ship

	RenderStylePrefs.set_style(style0)
	drv.call("clear_forced")
	main.set("horizon_inputs_override", {})
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	solar.set_process(true)
	await _frames(tree, 4)
	print("sunset-look %s (%d failures)" % ["PASS" if _fails.is_empty() else "FAIL", _fails.size()])
	return {"ok": _fails.is_empty(), "failures": _fails}


## A NAN hour (the sun never gets there on this date) in the clock hangs the whole game.
func _set_hour(main: Node, hour: float) -> void:
	_ok(is_finite(hour), "the sun gets to that height on this date")
	if is_finite(hour):
		main.set("day_time", hour)


## A preset, or presets stacked into one deck: "ac+fair_cu".
static func stacked(names: String) -> Dictionary:
	var deck: Dictionary = {}
	for part in names.split("+", false):
		var d: Dictionary = CloudDeck.preset(part).duplicate(true)
		if deck.is_empty():
			deck = d
		else:
			(deck["layers"] as Array).append_array(d["layers"] as Array)
			deck["total_cover"] = 1.0 - (1.0 - float(deck.get("total_cover", 0.0))) * (1.0 - float(d.get("total_cover", 0.0)))
	var layers: Array = deck["layers"]
	layers.sort_custom(func(a, b): return float(a["base_m"]) < float(b["base_m"]))
	layers.resize(mini(layers.size(), CloudDeck.MAX_LAYERS))
	return deck


func _aim2(cam: Camera3D, eye: Vector3, to_sun: Vector3, view: String) -> void:
	if view != "sunset":
		_aim(cam, eye, to_sun, view)
		return
	var b := Vector3(to_sun.x, 0.0, to_sun.z).normalized()
	cam.fov = 70.0
	cam.global_position = eye
	cam.look_at(eye + b * cos(deg_to_rad(20.0)) + Vector3.UP * sin(deg_to_rad(20.0)), Vector3.UP)


## The shares of the CLOUD pixels (those that differ from a clear sky) overhead toward the sun
## that are orange, and that are darker than the sky and bluish.
func _colours(tree: SceneTree, main: Node, drv: Node, solar: Node, cam: Camera3D, eye: Vector3, clock: Object) -> Array:
	var s := _to_sun(clock)
	var b := Vector3(s.x, 0.0, s.z).normalized()
	cam.fov = 75.0
	cam.global_position = eye
	cam.look_at(eye + b * cos(deg_to_rad(50.0)) + Vector3.UP * sin(deg_to_rad(50.0)), Vector3.UP)
	await _force(tree, main, drv, solar, CloudDeck.preset("ac"))
	await _frames(tree, SETTLE_FRAMES)
	var a: Image = await _grab(main)
	await _force_clear(tree, drv)
	await _frames(tree, SETTLE_FRAMES)
	var clear_img: Image = await _grab(main)
	var da := a.get_data()
	var dc := clear_img.get_data()
	var w := a.get_width()
	var n := 0
	var orange := 0
	var slate := 0
	for y in range(0, int(a.get_height() * 0.8), 3):
		for x in range(0, w, 3):
			var i := (y * w + x) * 3
			if not _differs(da, dc, i):
				continue
			n += 1
			if int(da[i]) > int(da[i + 2]) + 40 and int(da[i]) > 110:
				orange += 1
			elif _lum_at(da, i) < 0.8 * _lum_at(dc, i) and da[i + 2] >= da[i]:
				slate += 1
	return [float(orange) / maxf(n, 1.0), float(slate) / maxf(n, 1.0), n]


func _ring_excess(tree: SceneTree, main: Node, cam: Camera3D, eye: Vector3, dir: Vector3, label: String) -> float:
	cam.fov = 70.0
	cam.global_position = eye
	cam.look_at(eye + dir * 100.0, Vector3.UP if absf(dir.y) < 0.98 else Vector3.FORWARD)
	await _frames(tree, SETTLE_FRAMES)
	var img: Image = await _grab(main)
	img.save_png("%s/halo_%s.png" % [_out, label])
	var r18 := _ring_lum(img, cam, eye, dir, 18.0)
	var r22 := _ring_lum(img, cam, eye, dir, 22.0)
	var r26 := _ring_lum(img, cam, eye, dir, 26.0)
	if not is_finite(r18) or not is_finite(r22) or not is_finite(r26):
		return 0.0
	return r22 - 0.5 * (r18 + r26)


## A night with a bright, high moon: the date and hour are searched on the clock's own moon.
func _moon(tree: SceneTree, main: Node, drv: Node, solar: Node, cam: Camera3D, eye: Vector3, clock: Object) -> void:
	var moon_light: Node3D = main.get("moon") as Node3D
	if moon_light == null:
		print("sunset-look: the moon halo is NOT CHECKED (no moon light)")
		return
	main.set("month", 12)
	for d in range(1, 29):
		main.set("day", d)
		for h in [0.5, 22.5]:
			main.set("day_time", h)
			await _frames(tree, 3)
			var m: Vector3 = moon_light.global_transform.basis.z.normalized()
			var s := _to_sun(clock)
			if m.y > sin(deg_to_rad(45.0)) and m.dot(s) < -0.94:
				await _force(tree, main, drv, solar, CloudDeck.preset("cs_halo"))
				await tree.create_timer(1.0).timeout
				m = moon_light.global_transform.basis.z.normalized()
				var ex := await _ring_excess(tree, main, cam, eye, m, "moon")
				_ok(ex > 0.002, "cirrostratus under a high bright moon has a ring", "%+.4f on 12-%02d %.1f h, moon %.0f deg up" % [
					ex, d, h, rad_to_deg(asin(m.y))])
				return
	print("sunset-look: the moon halo is NOT CHECKED (no high bright moon found)")
