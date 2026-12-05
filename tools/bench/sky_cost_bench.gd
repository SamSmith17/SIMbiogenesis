extends RefCounted

## Sandbox, read-only: what the SKY costs on the GPU, and how much of that is
## the clouds (F-042 Phase 0a; plans/CLOUD_TYPES_PLAN.md). The sky shader runs
## for every sky pixel every frame, so the numbers depend on how much sky is
## on screen: four views from the player's eye (the saved view, 60 degrees up,
## 5 degrees up toward the sun, 5 degrees up away from it).
##
## Per view, the renderer's measured GPU time with:
##   half       the shader as shipped, cloud cover held at 0.5
##   overcast   cloud cover held at 1.0
##   clouds_off Main.clear_sky_override (no cumulus, no cirrus)
##   sky_const  a sky() that writes one colour (the floor: no sky work at all)
##   no_qres    the shipped shader with its reduced-resolution pass taken OUT
##              (a quarter-resolution pass in slice 4a, the half-resolution
##              pass since slice 4b, empty on a day with no convective cell):
##              `half` minus this is what the empty pass costs
## then `half` against `no_qres` again with the clock running at 60x (the
## sky radiance is re-rendered as the sun moves, the reduced pass included).
## Variants are built at run time; nothing is saved. Alternates twice so
## drift averages out.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/bench/sky_cost_bench.gd -UserArgs @("--window-size=1920x1080") -Timeout 900
## Prints `skybench …` lines.
## F-042 Phase 2: also the shipped sky (`half` cover) at each cloud detail
## tier 0-3 on up60 and horizon_sun, rows keyed `up60 tier N|half`; the
## player's tier and follow flag are restored at the end.
## F-042 slice 3b: those tier rows run with a THREE-LAYER deck forced through
## the CloudSky driver (Sc at half cover + Ac + Ci, from the presets' layers),
## so tier 0 is the old flat sky at that total cover and tier 1 and up the
## layered sky with every slot in use; the forced deck is cleared afterwards.
## F-042 slice 4b: the convective towers. The cumulonimbus preset on two views
## (toward its first cell, and 5 degrees up toward the sun): rows `Cb towers`
## at cloud detail 0 to 3 against the same preset with no cells.

const SETTLE_S := 1.2
const SAMPLE_S := 2.5
const PARK_HOUR := 13.0
const CLAIM := "sky_cost_bench"
const VIEWS := ["player", "up60", "horizon_sun", "horizon_anti"]
const VARIANTS := ["half", "overcast", "clouds_off", "sky_const", "no_qres"]


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var sgv: Node = main.find_child("SystemGraphView", true, false)
	if sgv != null and bool(sgv.get("visible")) and sgv.has_method("close_graph_view"):
		sgv.call("close_graph_view")
	for _i in 240:
		await tree.process_frame
	var we = main.get("environment")
	var env: Environment = (we as WorldEnvironment).environment if we is WorldEnvironment else null
	if env == null or env.sky == null or not (env.sky.sky_material is ShaderMaterial):
		return {"ok": false, "why": "no sky shader material"}
	var solar: Node = main.find_child("SolarUI", true, false)
	if solar == null or not solar.has_method("set_cloud_cover_from_slider"):
		return {"ok": false, "why": "no SolarUI cloud slider hook"}
	var mat := env.sky.sky_material as ShaderMaterial
	var ship: Shader = mat.shader
	var shaders := {"ship": ship, "sky_const": _const_shader(), "no_qres": _no_qres_shader(ship.code)}
	if shaders["no_qres"] == null:
		return {"ok": false, "why": "could not build the variant without the half-resolution pass (the shipped sky has no `render_mode use_half_res_pass;`)"}

	var vp := main.get_viewport()
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var clock: Object = main.get("clock")
	var ts0 := float(main.get("time_scale"))
	var dt0 := float(clock.get("day_time")) if clock != null else PARK_HOUR
	var manual0 := bool(solar.get("_user_weather_manual_override"))
	var wxsim0 := bool(solar.get("_wx_sim_enabled"))
	var base0 := float(solar.get("_base_cloud_cover"))
	main.set("time_scale", 0.0)
	if clock != null:
		clock.set("day_time", PARK_HOUR)
	await _wait(tree, 2.0)

	var pc := vp.get_camera_3d()
	var eye := pc.global_position if pc != null else Vector3(0.0, 2.0, 0.0)
	var cam := Camera3D.new()
	cam.fov = pc.fov if pc != null else 75.0
	cam.far = pc.far if pc != null else 4000.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	var sun_node = main.get("sun")
	var to_sun := Vector3(0.0, 0.7, 0.7)
	if sun_node is Node3D:
		to_sun = (sun_node as Node3D).global_transform.basis.z
	var bearing := Vector3(to_sun.x, 0.0, to_sun.z)
	bearing = bearing.normalized() if bearing.length() > 0.01 else Vector3(0.0, 0.0, 1.0)
	var side := bearing.cross(Vector3.UP).normalized()
	print("skybench: window %s · scale_3d %.2f · msaa %d · taa %s · sky process mode %d · radiance %d · sun altitude %.1f deg" % [
		str(vp.size), vp.scaling_3d_scale, int(vp.msaa_3d), str(vp.use_taa),
		int(env.sky.process_mode), int(env.sky.radiance_size),
		rad_to_deg(asin(clampf(to_sun.normalized().y, -1.0, 1.0)))])

	var det0 := int(main.get("cloud_detail"))
	var follow0 := bool(main.get("cloud_detail_follows_preset"))
	var rows := {}
	for view in VIEWS:
		if view == "player":
			main.call("pop_camera_claim", CLAIM)
		else:
			var dir := side
			var pitch := 60.0
			if view == "horizon_sun":
				dir = bearing
				pitch = 5.0
			elif view == "horizon_anti":
				dir = -bearing
				pitch = 5.0
			var d := (dir * cos(deg_to_rad(pitch)) + Vector3.UP * sin(deg_to_rad(pitch))).normalized()
			cam.global_position = eye
			cam.look_at(eye + d * 100.0, Vector3.UP)
			main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id()})
		for rep in 2:
			for variant in VARIANTS:
				_apply(main, solar, mat, shaders, variant)
				await _wait(tree, SETTLE_S)
				var s := await _sample(tree, rid)
				_note(rows, "%s|%s" % [view, variant], s)
				if rep == 0:
					print("skybench:   %-12s %-10s cutoff %.2f weight %.2f cirrus %.2f" % [view, variant,
						float(main.get("clouds_cutoff")), float(main.get("clouds_weight")), float(main.get("cirrus_amount"))])
		_apply(main, solar, mat, shaders, "half")

	# F-042 Phase 2: the shipped sky at each cloud detail tier (camera left on
	# horizon_anti above; re-aimed here). Slice 3b: with three cloud layers
	# forced, so the layered tiers pay for a full deck; SolarUI's cover is held
	# at the deck's total, so tier 0 draws the old sky at the same cover.
	var drv: Node = main.get_node_or_null("CloudSky")
	var deck := _three_layer_deck()
	if drv != null and drv.has_method("force_deck"):
		drv.call("force_deck", deck)
	print("skybench: tier rows use a forced deck: %s (total cover %.2f)" % [
		CloudDeck.describe(deck), float(deck["total_cover"])])
	for tier in 4:
		main.call("set_cloud_detail", tier)
		for view in ["up60", "horizon_sun"]:
			var pitch := 60.0 if view == "up60" else 5.0
			var dir := side if view == "up60" else bearing
			var d := (dir * cos(deg_to_rad(pitch)) + Vector3.UP * sin(deg_to_rad(pitch))).normalized()
			cam.global_position = eye
			cam.look_at(eye + d * 100.0, Vector3.UP)
			_apply(main, solar, mat, shaders, "half")
			solar.call("set_cloud_cover_from_slider", float(deck["total_cover"]))
			await _wait(tree, SETTLE_S)
			var s := await _sample(tree, rid)
			_note(rows, "%s tier %d|half" % [view, tier], s)
	# F-042 slice 4b: what the convective towers cost. The cumulonimbus preset, looking at its
	# first cell and 5 degrees up toward the sun; `none` is the preset with its cells taken away
	# at cloud detail 1, the other rows are the whole preset at cloud detail 0 to 3. Three
	# alternations, so drift averages out.
	var cb := CloudDeck.preset("cb_anvil")
	var cb_bare := cb.duplicate(true)
	cb_bare["cells"] = []
	var cell: Dictionary = (cb["cells"] as Array)[0]
	if drv != null and drv.has_method("force_deck"):
		for view in ["tower", "horizon_sun"]:
			var d := (bearing * cos(deg_to_rad(5.0)) + Vector3.UP * sin(deg_to_rad(5.0))).normalized()
			if view == "tower":
				var off := Vector3(float(cell["x_m"]) - eye.x, 0.0, float(cell["z_m"]) - eye.z)
				var pitch := rad_to_deg(atan2(float(cell["top_m"]), off.length())) * 0.55
				d = (off.normalized() * cos(deg_to_rad(pitch)) + Vector3.UP * sin(deg_to_rad(pitch))).normalized()
			cam.global_position = eye
			cam.look_at(eye + d * 100.0, Vector3.UP)
			for rep in 3:
				for key in ["none", "t0", "t1", "t2", "t3"]:
					_apply(main, solar, mat, shaders, "half")
					solar.call("set_cloud_cover_from_slider", float(cb["total_cover"]))
					drv.call("force_deck", cb_bare if key == "none" else cb)
					main.call("set_cloud_detail", 1 if key == "none" else int(str(key).substr(1)))
					await _wait(tree, SETTLE_S)
					var s := await _sample(tree, rid)
					_note(rows, "%s towers|%s" % [view, key], s)
	if drv != null and drv.has_method("clear_forced"):
		drv.call("clear_forced")

	# The clock running: the sky radiance follows the sun, so the reduced pass
	# (if on) is paid in the cubemap update too.
	cam.global_position = eye
	cam.look_at(eye + (side * 0.5 + Vector3.UP * 0.866).normalized() * 100.0, Vector3.UP)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id()})
	for rep in 2:
		for variant in ["half", "no_qres"]:
			_apply(main, solar, mat, shaders, variant)
			if clock != null:
				clock.set("day_time", PARK_HOUR)
			main.set("time_scale", 60.0 / 3600.0)
			await _wait(tree, SETTLE_S)
			var s := await _sample(tree, rid)
			_note(rows, "up60 at 60x|%s" % variant, s)
	main.set("time_scale", 0.0)

	# Put everything back.
	mat.shader = ship
	main.set("clear_sky_override", false)
	solar.set("_base_cloud_cover", base0)
	solar.set("_user_weather_manual_override", manual0)
	solar.set("_wx_sim_enabled", wxsim0)
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	if clock != null:
		clock.set("day_time", dt0)
	main.set("time_scale", ts0)
	main.call("set_cloud_detail", det0)
	if follow0:
		main.call("set_cloud_detail_follows_preset", true)

	var out := {"ok": true}
	for view in VIEWS + ["up60 at 60x"]:
		var ref := _mean(rows.get("%s|half" % view, []), "gpu")
		for variant in VARIANTS:
			var key := "%s|%s" % [view, variant]
			if not rows.has(key):
				continue
			var g := _mean(rows[key], "gpu")
			print("skybench %-13s %-10s GPU %6.2f ms (p90 %6.2f, vs half %+6.2f)" % [
				view, variant, g, _mean(rows[key], "p90"), g - ref])
			out[key] = snappedf(g, 0.01)
	for tier in 4:
		for view in ["up60", "horizon_sun"]:
			var tkey := "%s tier %d|half" % [view, tier]
			if rows.has(tkey):
				var tg := _mean(rows[tkey], "gpu")
				print("skybench %-13s 3 layers   GPU %6.2f ms (cloud detail tier %d)" % [view, tg, tier])
				out[tkey] = snappedf(tg, 0.01)
	for view in ["tower", "horizon_sun"]:
		var none_key := "%s towers|none" % view
		if not rows.has(none_key):
			continue
		var base := _mean(rows[none_key], "gpu")
		print("skybench %-13s Cb preset  GPU %6.2f ms with no cells (cloud detail 1)" % [view, base])
		for tier in 4:
			var wkey := "%s towers|t%d" % [view, tier]
			if rows.has(wkey):
				var wg := _mean(rows[wkey], "gpu")
				print("skybench %-13s Cb towers  GPU %6.2f ms (cloud detail tier %d, %+6.2f)" % [view, wg, tier, wg - base])
				out[wkey] = snappedf(wg, 0.01)
	return out


func _apply(main: Node, solar: Node, mat: ShaderMaterial, shaders: Dictionary, variant: String) -> void:
	mat.shader = shaders[variant] if shaders.has(variant) else shaders["ship"]
	main.set("clear_sky_override", variant == "clouds_off")
	solar.call("set_cloud_cover_from_slider", 1.0 if variant == "overcast" else 0.5)


## Sc (half cover, so the decks above show) + Ac + Ci from the presets' own
## layers, sorted by base as the driver's decks are: every layer slot in use.
func _three_layer_deck() -> Dictionary:
	var layers: Array = []
	var covers := {"sc_overcast": 0.5, "ac": 0.4, "ci": 0.4}
	var clear := 1.0
	for nm: String in ["sc_overcast", "ac", "ci"]:
		var l: Dictionary = ((CloudDeck.preset(nm)["layers"] as Array)[0] as Dictionary).duplicate()
		l["cover"] = float(covers[nm])
		clear *= 1.0 - float(covers[nm])
		layers.append(l)
	return {"layers": layers, "cells": [], "source": "forced", "inferred": false, "total_cover": 1.0 - clear}


func _const_shader() -> Shader:
	var s := Shader.new()
	s.code = "shader_type sky;\nvoid sky() {\n\tCOLOR = vec3( 0.25, 0.45, 0.80 );\n}\n"
	return s


## The shipped shader WITHOUT the half-resolution pass (F-042 slice 4b draws the towers in
## it): `render_mode use_half_res_pass;` taken out, AT_HALF_RES_PASS read as false and
## HALF_RES_COLOR as nothing. `half` against this is what the empty pass costs. Null when the
## source has no `render_mode use_half_res_pass;` to take out. A variant that fails to compile draws NO sky
## (and reads cheaper than the real one): check the run's log for "Shader compilation failed"
## before reading its row.
func _no_qres_shader(code: String) -> Shader:
	var mode := "render_mode use_half_res_pass;"
	if not code.contains(mode):
		return null
	var patched := code.replace(mode, "")
	patched = patched.replace("AT_HALF_RES_PASS", "false")
	patched = patched.replace("HALF_RES_COLOR", "vec4( 0.0 )")
	var s := Shader.new()
	s.code = patched
	return s


func _note(rows: Dictionary, key: String, s: Dictionary) -> void:
	var a: Array = rows.get(key, [])
	a.append(s)
	rows[key] = a


func _mean(a: Array, field: String) -> float:
	if a.is_empty():
		return 0.0
	var m := 0.0
	for s in a:
		m += float((s as Dictionary).get(field, 0.0))
	return m / float(a.size())


func _sample(tree: SceneTree, rid: RID) -> Dictionary:
	var gpu: Array = []
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(SAMPLE_S * 1000.0):
		await tree.process_frame
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	gpu.sort()
	return {"gpu": float(gpu[gpu.size() / 2]), "p90": float(gpu[int(gpu.size() * 0.9)])}


func _wait(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s, true, false, true).timeout
