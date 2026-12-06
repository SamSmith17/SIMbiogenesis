extends RefCounted

## The look of the cloud deck (F-042 slice 3b) on a REAL world (sandbox, read-only):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/cloud_types_look_check.gd -Label cloud_types -Timeout 1500
## Run it on an open site (Walton): trees hide Mount Vernon's horizon.
##
## Forces each CloudDeck preset through the CloudSky driver, holds SolarUI's
## cloud cover at the preset's total (so the old uniforms, the star blocking
## and the radiance cubemap agree), and shoots it from four views at cloud
## detail 0 (the old flat sky) and 1 (layers at their real height). Four
## presets are also shot at dawn (sun +3 degrees), dusk (-2) and night (-25).
## PNGs: user://screenshots/cloud_types/<tag>/<preset>_<view>_t<tier>.png and
## <preset>_<view>_<dawn|dusk|night>_t1.png.
##
## Asserts what a PNG cannot:
##   - the sky material's cloud_layers_a is CloudDeck.to_uniforms(preset);
##   - TIER-0 IDENTITY: with --cloud-baseline-shader=<absolute path of the sky
##     shader as it was before this slice>, the tier-0 sky drawn by the shipped
##     shader and by that file differ by no more than two grabs of the same
##     shader do (the scene itself moves ~0.7 / 255 between grabs; fair_cu and
##     sc_overcast, the sky part of the wide view). Skipped with a note when
##     the argument is absent. Make the file with
##       git show <commit before 3b>:core/env/sky.gdshader > <path>
##   - tier 1 really draws something else than tier 0 (fair_cu);
##   - the clear preset shows no cloud at tier 1;
##   - nimbostratus is darker overhead than stratocumulus and than fair cumulus;
##   - the 22 degree halo: under cirrostratus the sky 22 degrees from the sun is
##     brighter than at 18 and at 26 degrees; under cumulus it is not;
##   - cirrus at dusk is warm (red over blue) where it differs from a clear sky.
## Slice 4b adds the convective towers: `tcu` and `cb_anvil` at cloud detail 0 to 3
## (<preset>_tower_t<tier>.png, <preset>_alone_t<tier>.png with the cells and nothing else,
## and dawn / dusk / night versions at detail 1 and 2). It asserts the tower is drawn at
## every level, the towering cumulus's top within 10 % of the angle its height gives, the
## anvil wider than its tower, and that a day with no cells looks and costs the same at
## detail 1 and 2; it prints what the cumulonimbus preset costs at each level.
## It prints the renderer's GPU ms for tier 0 against tier 1 with a three-layer
## deck (the cost gate is tools/bench/sky_cost_bench.gd).
##
## User args: --cloud-look-tag=<name> (folder, default "world"),
## --cloud-baseline-shader=<path>, --cloud-look-date=MM-DD (default 03-20),
## --cloud-look-lift=<metres above the player's eye, default 0>,
## --cloud-look-only=<preset,preset> (shoot fewer presets; the asserts that
## need a missing preset are skipped).
## It puts back the clock, the date, the clock's speed, TAA, the cloud detail
## tier and its follow flag, the forced deck, SolarUI's cover override, the
## clear-sky override, the camera and the HUD.

const CLAIM := "cloud_look"
const PRESETS := ["clear", "fair_cu", "sc_overcast", "ns_rain", "tcu", "cb_anvil", "ac", "as", "cs_halo", "ci"]
const VIEWS := ["up60", "horizon_sun", "horizon_anti", "wide"]
const TWILIGHT_PRESETS := ["fair_cu", "sc_overcast", "cs_halo", "ci"]
const TWILIGHT_VIEWS := ["wide", "horizon_sun"]
const TOWER_PRESETS := ["tcu", "cb_anvil"]
const NOON_HOUR := 13.0
## The share of the wide view's rows, from the top, that is sky on an open site
## (the frame runs from 75 degrees up at the top to 25 degrees down at the bottom).
const SKY_ROWS := 0.55
const SETTLE_FRAMES := 10
const HALO_MARGIN := 0.006

var _fails: Array = []
var _out := "user://screenshots/cloud_types/world"
var _fov0 := 75.0


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("cloud-look %s: %s%s" % ["PASS" if cond else "FAIL", what, "" if detail.is_empty() else " (%s)" % detail])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var tag := "world"
	var baseline_path := ""
	var date_md := [3, 20]
	var lift := 0.0
	var only: Array = []
	for arg in OS.get_cmdline_user_args():
		var a := str(arg)
		if a.begins_with("--cloud-look-tag="):
			tag = a.substr(17)
		elif a.begins_with("--cloud-baseline-shader="):
			baseline_path = a.substr(24)
		elif a.begins_with("--cloud-look-date="):
			var md := a.substr(18).split("-")
			if md.size() == 2:
				date_md = [clampi(int(md[0]), 1, 12), clampi(int(md[1]), 1, 28)]
		elif a.begins_with("--cloud-look-lift="):
			lift = float(a.substr(18))
		elif a.begins_with("--cloud-look-only="):
			only = Array(a.substr(18).split(",", false))
	_out = "user://screenshots/cloud_types/%s" % tag
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	print("cloud-look: shots in %s" % ProjectSettings.globalize_path(_out))

	var drv: Node = main.get_node_or_null("CloudSky")
	var mat: ShaderMaterial = main.call("_sky_material") as ShaderMaterial
	var solar: Node = main.find_child("SolarUI", true, false)
	var clock: Object = main.get("clock")
	_ok(drv != null and mat != null and solar != null and clock != null,
		"the CloudSky driver, the sky material, SolarUI and the clock are there")
	if drv == null or mat == null or solar == null or clock == null:
		return {"ok": false}
	var sgv: Node = main.find_child("SystemGraphView", true, false)
	if sgv != null and bool(sgv.get("visible")) and sgv.has_method("close_graph_view"):
		sgv.call("close_graph_view")

	# ---- What is put back at the end --------------------------------------------
	var vp := main.get_viewport()
	var ts0 := float(main.get("time_scale"))
	var date0 := [int(main.get("year")), int(main.get("month")), int(main.get("day")), float(main.get("day_time"))]
	var taa0 := vp.use_taa
	var det0 := int(main.get("cloud_detail"))
	var follow0 := bool(main.get("cloud_detail_follows_preset"))
	var clear0 := bool(main.get("clear_sky_override"))
	var manual0 := bool(solar.get("_user_weather_manual_override"))
	var wxsim0 := bool(solar.get("_wx_sim_enabled"))
	var base0 := float(solar.get("_base_cloud_cover"))
	var ship: Shader = mat.shader

	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("month", int(date_md[0]))
	main.set("day", int(date_md[1]))
	main.set("day_time", NOON_HOUR)
	vp.use_taa = false
	# SolarUI is held still: wherever a weather dataset covers the site it writes the real
	# cover over the forced one every tick (_force sets the old sky's uniforms itself).
	var solar_proc0 := solar.is_processing()
	solar.set_process(false)
	# The horizon follows the weather (HorizonModel): hold the air dry and rainless, so every
	# look is judged in the same air and a clear sky is the same sky at every cloud detail.
	main.set("horizon_inputs_override", {"rh": 0.3, "rain_mmh": 0.0})
	var hidden := _hide_ui(main)
	await _frames(tree, 30)

	var pc := vp.get_camera_3d()
	var eye := (pc.global_position if pc != null else Vector3(0.0, 2.0, 0.0)) + Vector3(0.0, lift, 0.0)
	_fov0 = pc.fov if pc != null else 75.0
	var cam := Camera3D.new()
	cam.name = "CloudLookCam"
	cam.fov = _fov0
	cam.far = pc.far if pc != null else 4000.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})

	var presets: Array = []
	for nm in PRESETS:
		if only.is_empty() or only.has(nm):
			presets.append(nm)
	var to_sun := _to_sun(clock)
	# The new camera, the moved clock and the held weather light settle over a second or
	# two of real time: the first preset's two tiers must be shot in the same light.
	_aim(cam, eye, to_sun, "wide")
	await tree.create_timer(3.0).timeout
	print("cloud-look: %02d-%02d %.1f h, sun altitude %.1f deg, window %s, cloud detail was %d, eye %s" % [
		int(date_md[0]), int(date_md[1]), NOON_HOUR, rad_to_deg(asin(clampf(to_sun.y, -1.0, 1.0))),
		str(vp.size), det0, str(eye)])

	# ---- Every preset at 13:00, four views, tiers 0 and 1 ------------------------
	var kept := {}      # "<preset>|<view>|<tier>" -> Image, for the asserts
	var uniforms_ok := true
	var uniforms_bad := PackedStringArray()
	for nm: String in presets:
		var deck := CloudDeck.preset(nm)
		await _force(tree, main, drv, solar, deck)
		var st: Dictionary = drv.call("state")
		var want: Dictionary = CloudDeck.to_uniforms(deck, float(st.get("ground_y", 0.0)))
		var got: Variant = mat.get_shader_parameter("cloud_layers_a")
		if not (got is PackedVector4Array) or (got as PackedVector4Array) != (want["cloud_layers_a"] as PackedVector4Array):
			uniforms_ok = false
			uniforms_bad.append(nm)
		for tier: int in [0, 1]:
			main.call("set_cloud_detail", tier)
			for view: String in VIEWS:
				_aim(cam, eye, to_sun, view)
				await _frames(tree, SETTLE_FRAMES)
				var img: Image = await _grab(main)
				img.save_png("%s/%s_%s_t%d.png" % [_out, nm, view, tier])
				if view == "wide" or view == "up60":
					kept["%s|%s|%d" % [nm, view, tier]] = img
	_ok(uniforms_ok, "the sky material's cloud_layers_a is to_uniforms(preset) for every preset", ", ".join(uniforms_bad))

	# ---- Tier 1 is drawn, clear is clear, Ns is the darkest ----------------------
	if kept.has("fair_cu|wide|0") and kept.has("fair_cu|wide|1"):
		var d01 := _mean_abs_diff(kept["fair_cu|wide|0"], kept["fair_cu|wide|1"], SKY_ROWS)
		_ok(d01 > 2.0, "fair_cu: cloud detail 1 draws another sky than detail 0", "mean difference %.2f / 255" % d01)
	if kept.has("clear|wide|0") and kept.has("clear|wide|1"):
		var dc := _mean_abs_diff(kept["clear|wide|0"], kept["clear|wide|1"], SKY_ROWS)
		_ok(dc < 1.5, "clear: no cloud at cloud detail 1", "mean difference from detail 0 %.2f / 255" % dc)
	if kept.has("ns_rain|up60|1") and kept.has("sc_overcast|up60|1") and kept.has("fair_cu|up60|1"):
		var l_ns := _centre_lum(kept["ns_rain|up60|1"])
		var l_sc := _centre_lum(kept["sc_overcast|up60|1"])
		# A fair-weather sky is mostly blue, which is darker than a grey deck: the rain deck
		# is held against the cumulus CLOUDS (the brightest tenth of that frame).
		var l_cu := _bright_lum(kept["fair_cu|up60|1"])
		var l_cl := _centre_lum(kept["clear|up60|1"]) if kept.has("clear|up60|1") else NAN
		print("cloud-look: luminance 60 degrees up, detail 1: Ns %.3f, Sc %.3f, fair Cu's clouds %.3f, clear %.3f" % [l_ns, l_sc, l_cu, l_cl])
		_ok(l_ns < l_sc, "nimbostratus is darker overhead than stratocumulus", "%.3f vs %.3f" % [l_ns, l_sc])
		_ok(l_ns < l_cu, "nimbostratus is darker overhead than fair-weather cumulus clouds", "%.3f vs %.3f" % [l_ns, l_cu])
	kept.clear()

	# ---- Tier-0 identity against the shader as it was ----------------------------
	if baseline_path.is_empty():
		print("cloud-look: tier-0 identity NOT CHECKED (no --cloud-baseline-shader=<path>)")
	else:
		var code := FileAccess.get_file_as_string(baseline_path)
		_ok(not code.is_empty() and code.contains("void sky()"), "the baseline sky shader was read", baseline_path)
		if not code.is_empty() and code.contains("void sky()"):
			var base_shader := Shader.new()
			base_shader.code = code
			main.call("set_cloud_detail", 0)
			_aim(cam, eye, to_sun, "wide")
			for nm: String in ["fair_cu", "sc_overcast"]:
				await _force(tree, main, drv, solar, CloudDeck.preset(nm))
				mat.shader = ship
				await _frames(tree, SETTLE_FRAMES)
				var a: Image = await _grab(main)
				mat.shader = base_shader
				await _frames(tree, SETTLE_FRAMES)
				var b: Image = await _grab(main)
				mat.shader = ship
				await _frames(tree, SETTLE_FRAMES)
				var a2: Image = await _grab(main)
				var d := _mean_abs_diff(a, b, SKY_ROWS)
				# The same shader twice: what the scene itself changes between two frames.
				var noise := _mean_abs_diff(a, a2, SKY_ROWS)
				_ok(d < maxf(0.5, noise * 1.2 + 0.1), "%s at cloud detail 0 is the sky as it was before this slice" % nm,
					"mean difference %.3f / 255 (the same shader twice: %.3f)" % [d, noise])
			mat.shader = ship

	# ---- The 22 degree halo ------------------------------------------------------
	main.call("set_cloud_detail", 1)
	cam.fov = 70.0
	cam.global_position = eye
	cam.look_at(eye + to_sun * 100.0, Vector3.UP)
	if to_sun.y < sin(deg_to_rad(20.0)):
		print("cloud-look: the halo is NOT CHECKED (the sun is under 20 degrees at %.1f h on this date)" % NOON_HOUR)
	else:
		var halo_of := {}
		for nm: String in ["cs_halo", "fair_cu"]:
			await _force(tree, main, drv, solar, CloudDeck.preset(nm))
			await _frames(tree, SETTLE_FRAMES)
			var img: Image = await _grab(main)
			img.save_png("%s/%s_sun_t1.png" % [_out, nm])
			halo_of[nm] = [_ring_lum(img, cam, eye, to_sun, 18.0), _ring_lum(img, cam, eye, to_sun, 22.0),
				_ring_lum(img, cam, eye, to_sun, 26.0)]
		var hc: Array = halo_of["cs_halo"]
		var hf: Array = halo_of["fair_cu"]
		print("cloud-look: luminance 18 / 22 / 26 degrees from the sun: Cs %.4f %.4f %.4f (ring excess %+.4f), Cu %.4f %.4f %.4f (%+.4f)" % [
			float(hc[0]), float(hc[1]), float(hc[2]), float(hc[1]) - 0.5 * (float(hc[0]) + float(hc[2])),
			float(hf[0]), float(hf[1]), float(hf[2]), float(hf[1]) - 0.5 * (float(hf[0]) + float(hf[2]))])
		var measured := is_finite(float(hc[0])) and is_finite(float(hc[1])) and is_finite(float(hc[2]))
		_ok(measured, "the three rings round the sun are on screen and above the horizon")
		if measured:
			_ok(float(hc[1]) > float(hc[0]) + HALO_MARGIN and float(hc[1]) > float(hc[2]) + HALO_MARGIN,
				"cirrostratus: the sky 22 degrees from the sun is brighter than at 18 and at 26",
				"%.4f against %.4f and %.4f" % [float(hc[1]), float(hc[0]), float(hc[2])])
			_ok(not (float(hf[1]) > float(hf[0]) + HALO_MARGIN and float(hf[1]) > float(hf[2]) + HALO_MARGIN),
				"cumulus: no halo", "%.4f against %.4f and %.4f" % [float(hf[1]), float(hf[0]), float(hf[2])])
	cam.fov = _fov0

	# ---- The convective towers (slice 4b), cloud detail 0 to 3 -------------------
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	await _towers(tree, main, drv, solar, cam, eye, to_sun, rid, only)

	# ---- GPU cost, tier 0 against tier 1, three layers ---------------------------
	await _force(tree, main, drv, solar, three_layer_deck())
	_aim(cam, eye, to_sun, "up60")
	var gpu := [0.0, 0.0]
	for _rep in 2:
		for tier: int in [0, 1]:
			main.call("set_cloud_detail", tier)
			await _frames(tree, 20)
			var ms: float = await _gpu_ms(tree, rid, 1.2)
			gpu[tier] = float(gpu[tier]) + 0.5 * ms
	main.call("set_cloud_detail", 1)
	await _frames(tree, SETTLE_FRAMES)
	var three: Image = await _grab(main)
	three.save_png("%s/three_layers_up60_t1.png" % _out)
	print("cloud-look: GPU 60 degrees up, Sc + Ac + Ci: detail 0 %.2f ms, detail 1 %.2f ms (%+.2f)" % [
		float(gpu[0]), float(gpu[1]), float(gpu[1]) - float(gpu[0])])
	RenderingServer.viewport_set_measure_render_time(rid, false)

	# ---- Dawn, dusk and night ----------------------------------------------------
	var moments := [["dawn", _hour_for_altitude(main, clock, 3.0, false)], ["dusk", _hour_for_altitude(main, clock, -2.0, true)],
		["night", _hour_for_altitude(main, clock, -25.0, true)]]
	for m: Array in moments:
		var label := str(m[0])
		var hour := float(m[1])
		if not is_finite(hour):
			if label != "night":
				print("cloud-look: %s NOT SHOT (the sun does not get there on this date)" % label)
				continue
			hour = 0.5
		main.set("day_time", hour)
		await _frames(tree, 20)
		var s := _to_sun(clock)
		print("cloud-look: %s at %.2f h, sun altitude %.1f deg" % [label, hour, rad_to_deg(asin(clampf(s.y, -1.0, 1.0)))])
		var dusk_clear: Image = null
		if label == "dusk":
			await _force(tree, main, drv, solar, CloudDeck.preset("clear"))
			_aim(cam, eye, s, "horizon_sun")
			await _frames(tree, SETTLE_FRAMES)
			dusk_clear = await _grab(main)
			dusk_clear.save_png("%s/clear_horizon_sun_dusk_t1.png" % _out)
		for nm: String in TWILIGHT_PRESETS:
			if not (only.is_empty() or only.has(nm)):
				continue
			await _force(tree, main, drv, solar, CloudDeck.preset(nm))
			for view: String in TWILIGHT_VIEWS:
				_aim(cam, eye, s, view)
				await _frames(tree, SETTLE_FRAMES)
				var img: Image = await _grab(main)
				img.save_png("%s/%s_%s_%s_t1.png" % [_out, nm, view, label])
				if label == "dusk" and nm == "ci" and view == "horizon_sun" and dusk_clear != null:
					var rb := _cloud_red_blue(img, dusk_clear)
					_ok(int(rb[2]) > 50, "cirrus shows against the dusk sky toward the sun", "%d pixels differ from a clear sky" % int(rb[2]))
					if int(rb[2]) > 50:
						_ok(float(rb[0]) > float(rb[1]), "cirrus at dusk is warm: red over blue",
							"mean red %.3f, blue %.3f" % [float(rb[0]), float(rb[1])])
		# The towers at this hour, flat (detail 1) and marched (detail 2).
		for nm: String in TOWER_PRESETS:
			if not (only.is_empty() or only.has(nm)):
				continue
			var tdeck := CloudDeck.preset(nm)
			await _force(tree, main, drv, solar, tdeck)
			var cell: Dictionary = (tdeck["cells"] as Array)[0]
			_aim_cell(cam, eye, cell, 75.0, 0.55)
			for tier: int in [1, 2]:
				main.call("set_cloud_detail", tier)
				await _frames(tree, SETTLE_FRAMES)
				var timg: Image = await _grab(main)
				timg.save_png("%s/%s_tower_%s_t%d.png" % [_out, nm, label, tier])
				if label == "dusk" and nm == "cb_anvil" and tier == 2:
					await _force_clear(tree, drv)
					await _frames(tree, SETTLE_FRAMES)
					var tclear: Image = await _grab(main)
					var px := _diff_count(timg, tclear, 0.6)
					_ok(px > 400, "the cumulonimbus shows against the dusk sky", "%d pixels differ from a clear sky" % px)
					await _force(tree, main, drv, solar, tdeck)
			main.call("set_cloud_detail", 1)

	# ---- Put everything back -----------------------------------------------------
	mat.shader = ship
	drv.call("clear_forced")
	main.set("clear_sky_override", clear0)
	solar.set("_base_cloud_cover", base0)
	solar.set("_user_weather_manual_override", manual0)
	solar.set("_wx_sim_enabled", wxsim0)
	main.call("set_cloud_detail", det0)
	if follow0:
		main.call("set_cloud_detail_follows_preset", true)
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	vp.use_taa = taa0
	solar.set_process(solar_proc0)
	main.set("horizon_inputs_override", {})
	main.set("year", int(date0[0]))
	main.set("month", int(date0[1]))
	main.set("day", int(date0[2]))
	main.set("day_time", float(date0[3]))
	main.set("time_scale", ts0)
	await _frames(tree, 4)
	var ok := _fails.is_empty()
	print("cloud-look %s (%d failures)" % ["PASS" if ok else "FAIL", _fails.size()])
	return {"ok": ok, "failures": _fails}


## The convective towers: every cloud detail level draws them (0 and 1 as a slice of the shape
## with a painted light, 2 and 3 as a traced surface; all in the half-resolution pass). Shots of
## both tower presets at every level; the top of the towering cumulus where the geometry puts
## it; the anvil wider than its tower; no change between levels 1 and 2 on a day with no
## cells; the GPU cost of each level.
func _towers(tree: SceneTree, main: Node, drv: Node, solar: Node, cam: Camera3D, eye: Vector3,
		to_sun: Vector3, rid: RID, only: Array) -> void:
	var vp := main.get_viewport()
	# 1. Shots: the whole preset, each level, looking at its first cell.
	for nm: String in TOWER_PRESETS:
		if not (only.is_empty() or only.has(nm)):
			continue
		var deck := CloudDeck.preset(nm)
		await _force(tree, main, drv, solar, deck)
		_aim_cell(cam, eye, (deck["cells"] as Array)[0], 75.0, 0.55)
		for tier: int in [0, 1, 2, 3]:
			main.call("set_cloud_detail", tier)
			await _frames(tree, SETTLE_FRAMES)
			var img: Image = await _grab(main)
			img.save_png("%s/%s_tower_t%d.png" % [_out, nm, tier])
	# 2. The cells alone ( no deck in front of them ), against a clear sky.
	var st: Dictionary = drv.call("state")
	var gy := float(st.get("ground_y", 0.0))
	for nm: String in TOWER_PRESETS:
		if not (only.is_empty() or only.has(nm)):
			continue
		var cells: Array = CloudDeck.preset(nm)["cells"]
		var cell: Dictionary = cells[0]
		var alone := {"layers": [], "cells": [cell], "source": "forced", "inferred": false, "total_cover": 0.0}
		var is_cb := float(cell.get("anvil_radius_m", 0.0)) > 0.0
		_aim_cell(cam, eye, cell, 100.0 if is_cb else 75.0, 0.6)
		await _force(tree, main, drv, solar, alone)
		var off := Vector2(float(cell["x_m"]) - eye.x, float(cell["z_m"]) - eye.z)
		var dist := off.length()
		var drop := dist * dist / (2.0 * 6371000.0)
		var top_deg := rad_to_deg(atan2(gy + float(cell["top_m"]) - drop - eye.y, dist))
		var base_deg := rad_to_deg(atan2(gy + float(cell["base_m"]) - drop - eye.y, dist))
		for tier: int in [0, 1, 2, 3]:
			main.call("set_cloud_detail", tier)
			# The clear frame is taken at this level, right before the tower's and under the same
			# cover and storm settings, so only the tower differs ( the sky drifts by a few
			# levels of 255 over a minute; level 0 has the old flat sky behind the tower ).
			await _force_clear(tree, drv)
			await _frames(tree, SETTLE_FRAMES)
			var clear_img: Image = await _grab(main)
			await _force(tree, main, drv, solar, alone)
			await _frames(tree, SETTLE_FRAMES)
			var img: Image = await _grab(main)
			img.save_png("%s/%s_alone_t%d.png" % [_out, nm, tier])
			var px := _diff_count(img, clear_img, 0.75)
			_ok(px > 300, "%s: the tower is drawn at cloud detail %d" % [nm, tier], "%d pixels differ from a clear sky" % px)
			if not is_cb:
				var got := _top_elevation_deg(img, clear_img, cam, vp)
				_ok(is_finite(got) and absf(got - top_deg) <= 0.1 * top_deg + 0.5,
					"%s: the tower's top stands where its height puts it, cloud detail %d" % [nm, tier],
					"measured %.1f deg, computed %.1f deg (base %.1f)" % [got, top_deg, base_deg])
			else:
				# The anvil spreads at the top: wider there than the tower is half-way up.
				var w_top := _row_width(img, clear_img, cam, vp, top_deg * 0.93)
				var w_mid := _row_width(img, clear_img, cam, vp, 0.5 * (top_deg + base_deg) * 0.8)
				_ok(w_top > 1.5 * float(maxi(w_mid, 1)), "%s: the anvil is wider than the tower, cloud detail %d" % [nm, tier],
					"%d px across near the top, %d px across the tower" % [w_top, w_mid])
	# 3. A day with no cells: levels 1 and 2 are the same sky, at the same cost.
	await _force(tree, main, drv, solar, CloudDeck.preset("fair_cu"))
	_aim(cam, eye, to_sun, "wide")
	var pair: Array = []
	var cost: Array = []
	for tier: int in [1, 2, 1]:
		main.call("set_cloud_detail", tier)
		await _frames(tree, 20)
		pair.append(await _grab(main))
		cost.append(await _gpu_ms(tree, rid, 1.2))
	var d12 := _mean_abs_diff(pair[0], pair[1], SKY_ROWS)
	var d11 := _mean_abs_diff(pair[0], pair[2], SKY_ROWS)
	_ok(d12 < maxf(0.5, d11 * 1.2 + 0.1), "fair_cu (no cells): cloud detail 2 is the same sky as detail 1",
		"mean difference %.3f / 255 (detail 1 twice: %.3f)" % [d12, d11])
	var c1 := 0.5 * (float(cost[0]) + float(cost[2]))
	print("cloud-look: GPU with no cells: detail 1 %.2f ms, detail 2 %.2f ms (%+.2f)" % [c1, float(cost[1]), float(cost[1]) - c1])
	_ok(absf(float(cost[1]) - c1) < 0.4, "fair_cu (no cells): cloud detail 2 costs what detail 1 does",
		"%.2f ms against %.2f ms" % [float(cost[1]), c1])
	# 4. What the towers cost: the cumulonimbus preset, two views, each level against detail 1
	#    with the cells taken away.
	var cb := CloudDeck.preset("cb_anvil")
	var no_cells := cb.duplicate(true)
	no_cells["cells"] = []
	for view: String in ["tower", "horizon_sun"]:
		var ms := {}
		for _rep in 2:
			for key: String in ["none", "t0", "t1", "t2", "t3"]:
				await _force(tree, main, drv, solar, no_cells if key == "none" else cb)
				main.call("set_cloud_detail", 1 if key == "none" else int(key.substr(1)))
				if view == "tower":
					_aim_cell(cam, eye, (cb["cells"] as Array)[0], 75.0, 0.55)
				else:
					_aim(cam, eye, to_sun, view)
				await _frames(tree, 20)
				ms[key] = float(ms.get(key, 0.0)) + 0.5 * float(await _gpu_ms(tree, rid, 1.0))
		print("cloud-look: GPU, cumulonimbus preset, %s view, window %s: no cells (detail 1) %.2f ms; with cells detail 0 %.2f, 1 %.2f (%+.2f), 2 %.2f (%+.2f), 3 %.2f (%+.2f)" % [
			view, str(vp.size), float(ms["none"]), float(ms["t0"]), float(ms["t1"]), float(ms["t1"]) - float(ms["none"]),
			float(ms["t2"]), float(ms["t2"]) - float(ms["none"]), float(ms["t3"]), float(ms["t3"]) - float(ms["none"])])
	main.call("set_cloud_detail", 1)
	cam.fov = _fov0


## No cloud at all ( the comparison frame ).
func _force_clear(tree: SceneTree, drv: Node) -> void:
	drv.call("force_clear")
	await _frames(tree, 6)


## Looks at a convective cell: toward its axis, pitched `share` of the way up to its top.
func _aim_cell(cam: Camera3D, eye: Vector3, cell: Dictionary, fov: float, share: float) -> void:
	var off := Vector3(float(cell.get("x_m", 0.0)) - eye.x, 0.0, float(cell.get("z_m", -10000.0)) - eye.z)
	var dist := maxf(off.length(), 1.0)
	var pitch := rad_to_deg(atan2(float(cell.get("top_m", 5000.0)), dist)) * share
	var d := (off / dist * cos(deg_to_rad(pitch)) + Vector3.UP * sin(deg_to_rad(pitch))).normalized()
	cam.fov = fov
	cam.global_position = eye
	cam.look_at(eye + d * 100.0, Vector3.UP)


## Whether pixel i of two RGB8 frames differs by more than 8 / 255 on any channel.
func _differs(a: PackedByteArray, b: PackedByteArray, i: int) -> bool:
	return absi(int(a[i]) - int(b[i])) > 8 or absi(int(a[i + 1]) - int(b[i + 1])) > 8 or absi(int(a[i + 2]) - int(b[i + 2])) > 8


## How many pixels of the top `rows` share of two frames differ (every second pixel).
func _diff_count(a: Image, b: Image, rows: float) -> int:
	if a.get_size() != b.get_size():
		return 0
	var da := a.get_data()
	var db := b.get_data()
	var w := a.get_width()
	var n := 0
	for y in range(0, int(float(a.get_height()) * rows), 2):
		for x in range(0, w, 2):
			if _differs(da, db, (y * w + x) * 3):
				n += 1
	return n


## The elevation, in degrees, of the highest row where the middle fifth of the frame differs
## from the clear frame in at least four pixels. NAN when nothing differs.
func _top_elevation_deg(img: Image, clear_img: Image, cam: Camera3D, vp: Viewport) -> float:
	if img.get_size() != clear_img.get_size():
		return NAN
	var da := img.get_data()
	var db := clear_img.get_data()
	var w := img.get_width()
	var h := img.get_height()
	for y in h:
		var n := 0
		for x in range(int(float(w) * 0.4), int(float(w) * 0.6)):
			if _differs(da, db, (y * w + x) * 3):
				n += 1
		if n >= 4:
			var ray := cam.project_ray_normal(Vector2(float(vp.size.x) * 0.5, (float(y) + 0.5) * float(vp.size.y) / float(h)))
			return rad_to_deg(asin(clampf(ray.y, -1.0, 1.0)))
	return NAN


## How many pixels differ from the clear frame along the row at `elev_deg` up the frame's
## middle column.
func _row_width(img: Image, clear_img: Image, cam: Camera3D, vp: Viewport, elev_deg: float) -> int:
	if img.get_size() != clear_img.get_size():
		return 0
	var w := img.get_width()
	var h := img.get_height()
	var best_y := -1
	var best := 1.0e9
	for y in range(0, h, 2):
		var ray := cam.project_ray_normal(Vector2(float(vp.size.x) * 0.5, (float(y) + 0.5) * float(vp.size.y) / float(h)))
		var e := absf(rad_to_deg(asin(clampf(ray.y, -1.0, 1.0))) - elev_deg)
		if e < best:
			best = e
			best_y = y
	if best_y < 0:
		return 0
	var da := img.get_data()
	var db := clear_img.get_data()
	var n := 0
	for x in w:
		if _differs(da, db, (best_y * w + x) * 3):
			n += 1
	return n


## Sc (half cover, so the decks above show) + Ac + Ci from the presets' own
## layers: the deck the cost is measured with. Sorted by base, as the driver's are.
static func three_layer_deck() -> Dictionary:
	var layers: Array = []
	var covers := {"sc_overcast": 0.5, "ac": 0.4, "ci": 0.4}
	var clear := 1.0
	for nm: String in ["sc_overcast", "ac", "ci"]:
		var l: Dictionary = ((CloudDeck.preset(nm)["layers"] as Array)[0] as Dictionary).duplicate()
		l["cover"] = float(covers[nm])
		clear *= 1.0 - float(covers[nm])
		layers.append(l)
	return {"layers": layers, "cells": [], "source": "forced", "inferred": false, "total_cover": 1.0 - clear}


## Forces a deck and holds SolarUI's cover at its total, then lets Main push it.
func _force(tree: SceneTree, main: Node, drv: Node, solar: Node, deck: Dictionary) -> void:
	var total := clampf(float(deck.get("total_cover", 0.0)), 0.0, 1.0)
	solar.call("set_cloud_cover_from_slider", total)
	# Real weather overrides the slider wherever a dataset covers the site, so SolarUI is
	# held still for the run (see run()) and the old sky's three uniforms are set here.
	var stormy := false
	for l in deck.get("layers", []):
		var g := int((l as Dictionary).get("genus", 0))
		if g == CloudDeck.Genus.NS or g == CloudDeck.Genus.CB:
			stormy = true
	main.set("clouds_cutoff", 1.0 - total)
	main.set("clouds_weight", 0.5 if stormy else 0.0)
	main.set("cirrus_amount", smoothstep(0.0, 0.55, total) * 0.6 * (1.0 - smoothstep(0.6, 0.95, total)))
	drv.call("force_deck", deck)
	await _frames(tree, 6)


func _hide_ui(main: Node) -> Array:
	var out: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			out.append(n)
	return out


## The unit vector toward the sun at the clock's instant.
func _to_sun(clock: Object) -> Vector3:
	var d: Vector3 = clock.call("get_sun_direction") as Vector3
	return d.normalized() if d.length() > 0.001 else Vector3(0.0, 0.7, 0.7).normalized()


## The clock hour at which the sun stands at `alt_deg`: in the morning (rising)
## or the evening (setting), by bisection on the clock's own sun direction. NAN
## when the sun does not get there. Leaves day_time at the last probe.
func _hour_for_altitude(main: Node, clock: Object, alt_deg: float, evening: bool) -> float:
	var target := sin(deg_to_rad(alt_deg))
	var lo := 12.5 if evening else 1.0
	var hi := 23.9 if evening else 12.5
	main.set("day_time", lo)
	var f_lo: float = (clock.call("get_sun_direction") as Vector3).y - target
	main.set("day_time", hi)
	var f_hi: float = (clock.call("get_sun_direction") as Vector3).y - target
	# Morning: below the target at lo, above at hi. Evening: the other way round.
	if (not evening and (f_lo > 0.0 or f_hi < 0.0)) or (evening and (f_lo < 0.0 or f_hi > 0.0)):
		return NAN
	for _i in 40:
		var mid := 0.5 * (lo + hi)
		main.set("day_time", mid)
		var fm: float = (clock.call("get_sun_direction") as Vector3).y - target
		if (fm < 0.0) != evening:
			lo = mid
		else:
			hi = mid
	return 0.5 * (lo + hi)


## up60: 60 degrees up, 90 degrees off the sun's bearing. horizon_sun / _anti:
## 8 degrees up toward / away from the sun. wide: 25 degrees up, 45 degrees off
## the sun, a 100 degree lens (horizon to high sky).
func _aim(cam: Camera3D, eye: Vector3, to_sun: Vector3, view: String) -> void:
	var bearing := Vector3(to_sun.x, 0.0, to_sun.z)
	bearing = bearing.normalized() if bearing.length() > 0.01 else Vector3(0.0, 0.0, 1.0)
	var side := bearing.cross(Vector3.UP).normalized()
	var dir := side
	var pitch := 60.0
	var fov := _fov0
	match view:
		"horizon_sun":
			dir = bearing
			pitch = 8.0
		"horizon_anti":
			dir = -bearing
			pitch = 8.0
		"wide":
			dir = (bearing + side).normalized()
			pitch = 25.0
			fov = 100.0
	cam.fov = fov
	var d := (dir * cos(deg_to_rad(pitch)) + Vector3.UP * sin(deg_to_rad(pitch))).normalized()
	cam.global_position = eye
	cam.look_at(eye + d * 100.0, Vector3.UP)


## The frame on screen, as RGB8.
func _grab(main: Node) -> Image:
	await RenderingServer.frame_post_draw
	var img := main.get_viewport().get_texture().get_image()
	if img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGB8)
	return img


## Mean absolute difference per channel, 0..255, over the top `rows` share of
## two frames (every third pixel of every third row).
func _mean_abs_diff(a: Image, b: Image, rows: float) -> float:
	if a.get_size() != b.get_size():
		return 255.0
	var w := a.get_width()
	var h := int(float(a.get_height()) * clampf(rows, 0.0, 1.0))
	var da := a.get_data()
	var db := b.get_data()
	var sum := 0.0
	var n := 0
	var y := 0
	while y < h:
		var x := 0
		while x < w:
			var i := (y * w + x) * 3
			sum += absf(float(da[i]) - float(db[i])) + absf(float(da[i + 1]) - float(db[i + 1])) \
				+ absf(float(da[i + 2]) - float(db[i + 2]))
			n += 3
			x += 3
		y += 3
	return sum / float(maxi(n, 1))


func _lum_at(data: PackedByteArray, i: int) -> float:
	return (0.299 * float(data[i]) + 0.587 * float(data[i + 1]) + 0.114 * float(data[i + 2])) / 255.0


## Mean luminance, 0..1, of the middle fifth of the frame (both ways).
func _centre_lum(img: Image) -> float:
	var w := img.get_width()
	var h := img.get_height()
	var data := img.get_data()
	var sum := 0.0
	var n := 0
	for y in range(int(float(h) * 0.4), int(float(h) * 0.6), 2):
		for x in range(int(float(w) * 0.4), int(float(w) * 0.6), 2):
			sum += _lum_at(data, (y * w + x) * 3)
			n += 1
	return sum / float(maxi(n, 1))


## Mean luminance, 0..1, of the brightest tenth of the frame (every 4th pixel).
func _bright_lum(img: Image) -> float:
	var w := img.get_width()
	var h := img.get_height()
	var data := img.get_data()
	var lums := PackedFloat32Array()
	for y in range(0, h, 4):
		for x in range(0, w, 4):
			lums.append(_lum_at(data, (y * w + x) * 3))
	lums.sort()
	var n := lums.size()
	var from := int(float(n) * 0.9)
	var sum := 0.0
	for i in range(from, n):
		sum += lums[i]
	return sum / float(maxi(n - from, 1))


## Mean luminance, 0..1, on the ring `deg` degrees from the sun: 72 points round
## it, each a 3 x 3 patch, skipping points under 10 degrees of elevation, behind
## the camera or off the frame. NAN with fewer than 12 points.
func _ring_lum(img: Image, cam: Camera3D, eye: Vector3, to_sun: Vector3, deg: float) -> float:
	var w := img.get_width()
	var h := img.get_height()
	var data := img.get_data()
	var vis := cam.get_viewport().get_visible_rect().size
	if vis.x <= 0.0 or vis.y <= 0.0:
		return NAN
	var s := to_sun.normalized()
	var ax := s.cross(Vector3.UP)
	ax = ax.normalized() if ax.length() > 0.01 else Vector3.RIGHT
	var bx := s.cross(ax).normalized()
	var th := deg_to_rad(deg)
	var min_y := sin(deg_to_rad(10.0))
	var sum := 0.0
	var n := 0
	for k in 72:
		var phi := TAU * float(k) / 72.0
		var dir := (s * cos(th) + (ax * cos(phi) + bx * sin(phi)) * sin(th)).normalized()
		if dir.y < min_y:
			continue
		var wp := eye + dir * 100.0
		if cam.is_position_behind(wp):
			continue
		var sp := cam.unproject_position(wp)
		var px := int(sp.x / vis.x * float(w))
		var py := int(sp.y / vis.y * float(h))
		if px < 2 or py < 2 or px >= w - 2 or py >= h - 2:
			continue
		var acc := 0.0
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				acc += _lum_at(data, ((py + oy) * w + (px + ox)) * 3)
		sum += acc / 9.0
		n += 1
	return sum / float(n) if n >= 12 else NAN


## Where `img` differs from the same view of a clear sky (the cloud), in the
## sky part of the frame: [mean red, mean blue, pixel count], colours 0..1.
func _cloud_red_blue(img: Image, clear_img: Image) -> Array:
	if img.get_size() != clear_img.get_size():
		return [0.0, 0.0, 0]
	var w := img.get_width()
	var h := int(float(img.get_height()) * 0.6)
	var da := img.get_data()
	var db := clear_img.get_data()
	var r := 0.0
	var b := 0.0
	var n := 0
	var y := 0
	while y < h:
		var x := 0
		while x < w:
			var i := (y * w + x) * 3
			var diff := absi(int(da[i]) - int(db[i])) + absi(int(da[i + 1]) - int(db[i + 1])) + absi(int(da[i + 2]) - int(db[i + 2]))
			if diff > 12:
				r += float(da[i]) / 255.0
				b += float(da[i + 2]) / 255.0
				n += 1
			x += 3
		y += 3
	return [r / float(maxi(n, 1)), b / float(maxi(n, 1)), n]


## The renderer's measured GPU time, median over `seconds`.
func _gpu_ms(tree: SceneTree, rid: RID, seconds: float) -> float:
	var samples: Array = []
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(seconds * 1000.0):
		await tree.process_frame
		samples.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	samples.sort()
	return float(samples[samples.size() / 2]) if not samples.is_empty() else 0.0
