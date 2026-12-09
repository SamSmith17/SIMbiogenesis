extends RefCounted

## The storm's dark base in the sky on a REAL world (NOT a check; sandbox): a tornado (or, with
## -UserArgs @("--probe-squall"), a squall line) near the site at a July noon; prints the sky's hazard /
## air uniforms, the fog and the published footprint, and shoots the sky with the base ON and OFF
## (CloudSkyDriver.override_base) under screenshots\<the -Label>\.
##   tools\harness.ps1 -World walton -RunScript res://tools/diag/storm_base_world_probe.gd -Label storm_base_probe -Timeout 900

const CLAIM := "storm_base_probe"
const OUT_DEFAULT := "tornado_look"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("storm-base %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame


func _go(main: Node, drv: Node, h: float, wait_s: float = 1.2) -> void:
	main.call("set_absolute_hours", h)
	await main.get_tree().create_timer(wait_s).timeout
	if drv != null:
		drv.call("push_now")
	await _frames(main.get_tree(), 6)


func _ground(main: Node, x: float, z: float) -> float:
	var loader := main.get_node_or_null("TerrainLoader")
	if loader != null and loader.has_method("_ground_height_at"):
		var y := float(loader.call("_ground_height_at", x, z))
		if is_finite(y):
			return y
	return 0.0


func _layers() -> Array:
	var out: Array = []
	for n in (Engine.get_main_loop() as SceneTree).root.find_children("*", "CanvasLayer", true, false):
		var cl := n as CanvasLayer
		if cl.visible:
			out.append(cl)
	return out


func _cam(main: Node, eye: Vector3, target: Vector3) -> Camera3D:
	var vp := main.get_viewport()
	var pc := vp.get_camera_3d()
	var cam := Camera3D.new()
	cam.far = 20000.0
	cam.fov = 55.0
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	cam.global_position = eye
	cam.look_at(target, Vector3.UP)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	return cam


func _drop_cam(main: Node, cam: Camera3D) -> void:
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()


func _gpu(vp: Viewport, tree: SceneTree, n: int) -> float:
	var vals: Array = []
	for i in n:
		await tree.process_frame
		vals.append(RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()))
	vals.sort()
	return float(vals[vals.size() / 2])


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	var drv: Node = main.get_node_or_null("CloudSky")
	var OUT := "user://screenshots/storm_base_probe"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots-dir=") and a.length() > 12:
			OUT = "user://screenshots/" + a.substr(12).validate_filename()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var was: bool = gr.get("extreme_weather_enabled")
	var kept: Array = xw.call("storm_events")
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var vp := main.get_viewport()
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("year", 2024)
	main.set("month", 7)
	main.set("day", 10)
	main.set("day_time", 12.0)
	main.call("set_cloud_detail", 2)
	gr.set("extreme_weather_enabled", true)
	xw.call("set_storm_events", [])
	await tree.create_timer(2.0).timeout
	var noon := float(main.call("get_absolute_hours"))
	var site := SiteCentre.xz(main)
	var kind := "tornado"
	for a in OS.get_cmdline_user_args():
		if a == "--probe-squall":
			kind = "squall_line"
	var ev := StormPlan.make({"kind": kind, "arrives_abs_h": noon + 1.0, "from_deg": 225.0 if kind == "tornado" else 270.0,
		"miss_m": -100.0 if kind == "tornado" else 0.0, "lat": float(main.get("latitude")), "label": "Probe"}, site)
	xw.call("add_storm_event", ev)
	var t0 := float(StormPlan.summary(ev, site)["closest_h"])
	var hidden := _layers()
	for cl in hidden:
		(cl as CanvasLayer).visible = false
	var mins: Array = [-18.0, -3.0] if kind == "tornado" else [-12.0, -4.0]
	for mn: float in mins:
		var tm := t0 + mn / 60.0
		await _go(main, drv, tm)
		var pos := Vector3(site.x, _ground(main, site.x, site.y), site.y)
		if kind == "tornado":
			var sa := StormEvent.state_at(ev, tm)
			pos = Vector3(float(sa["x"]), _ground(main, float(sa["x"]), float(sa["z"])), float(sa["z"]))
		var mat: ShaderMaterial = drv.call("_sky_material", main)
		for p: String in ["hazard_haze", "hazard_veil", "hazard_storm", "hazard_veil_color", "weather_air", "weather_air_color",
				"clouds_weight", "clouds_cutoff", "cloud_layers_a", "cloud_layers_b", "cloud_cell_count", "cloud_detail", "horizon_haze"]:
			print("storm-base probe %s = %s" % [p, str(mat.get_shader_parameter(p))])
		var pc0 := vp.get_camera_3d()
		var env: Environment = pc0.environment if pc0 != null and pc0.environment != null else vp.find_world_3d().environment
		if env != null:
			print("storm-base probe fog: on %s density %.6f sky_affect %.2f aerial %.2f vol %s vol_density %.5f vol_sky %.2f" % [
				env.fog_enabled, env.fog_density, env.fog_sky_affect, env.fog_aerial_perspective, env.volumetric_fog_enabled,
				env.volumetric_fog_density, env.volumetric_fog_sky_affect])
		print("storm-base probe state: %s" % str((drv.call("state") as Dictionary).get("storm_base", {})))
		var toward := Vector2(site.x - pos.x, site.y - pos.z)
		toward = toward.normalized() if toward.length() > 1.0 else Vector2(-0.7, 0.7)
		var views: Array = [[3000.0, 0.3, 120.0], [8000.0, 0.1, 250.0]] if kind == "tornado" else [[0.0, 0.0, 60.0]]
		if kind == "tornado" and mn < -10.0:
			views = [[Vector2(site.x - pos.x, site.y - pos.z).length(), 0.06, 150.0]]
		for vw: Array in views:
			var d := float(vw[0])
			var eye := Vector3(pos.x + toward.x * d, 0.0, pos.z + toward.y * d)
			eye.y = maxf(_ground(main, eye.x, eye.z), pos.y) + float(vw[2])
			var tgt := Vector3(pos.x, pos.y + d * float(vw[1]), pos.z)
			if kind != "tornado":
				tgt = eye + Vector3(-1000.0, 180.0, 0.0)
			var cam := _cam(main, eye, tgt)
			cam.far = 30000.0
			for mode: String in ["on", "off"]:
				drv.set("override_base", null if mode == "on" else {})
				drv.call("push_now")
				await _frames(tree, 25)
				var file := "%s/%s_m%d_%dm_%s.png" % [OUT, kind, int(absf(mn)), int(d), mode]
				vp.get_texture().get_image().save_png(file)
				print("storm-base shot: %s" % ProjectSettings.globalize_path(file))
			drv.set("override_base", null)
			_drop_cam(main, cam)
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true
	xw.call("set_storm_events", kept)
	gr.set("extreme_weather_enabled", was)
	RenderStylePrefs.set_style(style0)
	return {"ok": true, "fails": []}
