extends RefCounted

## Look pass shots of the hillside house world: the house from the lawn, close on its walls and roof,
## and wide, at several hours, in the player's own render settings (nothing forced but the clock).
##   tools\harness.ps1 -World w6b24f99c4545 -RunScript res://tools/checks/house_realism_look.gd -Label house_realism -Timeout 900
## Env: LOOK_TAG prefixes the shots, LOOK_HOURS "9,13,18.5" picks the hours, LOOK_VIEWS "lawn,wall" the
## views, LOOK_GPU=1 prints the renderer's GPU ms per view. Shots under user://screenshots/<label>/.
## Not a pass / fail check: it reports ok when the shots were written.

const PROP_ID := "prop_1797585446_344624"

var _dir := ""
var _tag := ""


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s%s.png" % [_dir, _tag, name])


func _hide_layers(main: Node, hide: bool, kept: Array) -> void:
	for c in main.find_children("*", "CanvasLayer", true, false):
		var l := c as CanvasLayer
		if hide:
			if l.visible:
				kept.append(l)
				l.visible = false
		else:
			for k in kept:
				if is_instance_valid(k):
					(k as CanvasLayer).visible = true


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	_tag = OS.get_environment("LOOK_TAG")
	DirAccess.make_dir_recursive_absolute(_dir)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var rec: Dictionary = PlacedPropService.get_prop_record(main, PROP_ID)
	if rec.is_empty() or loader == null:
		print("look FAIL: the house record is not in this world")
		return {"ok": false}
	var hours: Array = [9.0, 13.0, 18.6]
	if OS.get_environment("LOOK_HOURS") != "":
		hours = []
		for s in OS.get_environment("LOOK_HOURS").split(","):
			hours.append(float(s))
	var only := OS.get_environment("LOOK_VIEWS").split(",", false)
	var ts0: float = float(main.get("time_scale"))
	var t0: float = float(main.get("day_time"))
	main.set("time_scale", 0.0)
	var c := Vector2(float(rec["x"]), float(rec["z"]))
	var yaw := deg_to_rad(float(rec.get("yaw", 0.0)))
	var to_world := func(q: Vector2) -> Vector2: return c + q.rotated(-yaw)
	var gh := func(q: Vector2) -> float:
		var w: Vector2 = to_world.call(q)
		return float(loader.call("_ground_height_at", w.x, w.y))
	var g0 := float(gh.call(Vector2.ZERO))
	var kept: Array = []
	_hide_layers(main, true, kept)
	var player := main.get_node_or_null("Player")
	var focus: Node = player.get_node_or_null("InteractionFocus") if player != null else null
	if focus != null:
		focus.set_process(false)
		focus.set_physics_process(false)
	var cam := Camera3D.new()
	cam.far = 4000.0
	(main as Node3D).add_child(cam)
	# plan frame: +z the downhill (lawn) side, +x the pool end, -z uphill.
	# [name, eye xz, eye height over its ground, target xz, target height over the house's ground, fov]
	var views := [
		["lawn", Vector2(2.0, 34.0), 1.7, Vector2(2.0, 4.0), 3.0, 55.0],
		["lawn_west", Vector2(-20.0, 26.0), 1.7, Vector2(0.0, 3.0), 3.0, 60.0],
		["wall", Vector2(-3.0, 11.5), 1.7, Vector2(-1.0, 5.6), 2.2, 55.0],
		["wall_close", Vector2(-4.5, 8.2), 1.6, Vector2(-3.0, 5.6), 1.6, 50.0],
		["roof", Vector2(6.0, 24.0), 14.0, Vector2(3.0, 1.0), 6.0, 45.0],
		["deck", Vector2(22.0, 16.0), 4.5, Vector2(11.0, 5.0), 3.2, 55.0],
		["uphill", Vector2(-3.0, -26.0), 4.0, Vector2(0.0, -4.0), 3.5, 55.0],
		["wide", Vector2(-30.0, 60.0), 22.0, Vector2(0.0, 0.0), 2.0, 50.0],
		["sky", Vector2(-10.0, 44.0), 1.7, Vector2(0.0, 0.0), 14.0, 70.0],
	]
	# LOOK_SKY=fair: a sunny day of fair cumulus whatever the weather says (the sun's weather dimming held at 1).
	var sky := OS.get_environment("LOOK_SKY")
	var solar := main.get_node_or_null("UILayer/SolarUI")
	var drv := main.get_node_or_null("CloudSky")
	if sky != "" and drv != null:
		if solar != null:
			solar.set_process(false)
		main.set("weather_light_factor", 1.0)
		drv.call("force_deck", CloudDeck.preset("fair_cu" if sky == "fair" else sky))
	# LOOK_PLAIN=1: the look pass's surface detail switched off (age, relief, grass, ground skylight) and
	# the exposure fixed, for a before / after picture and a GPU cost comparison on the same build.
	if OS.get_environment("LOOK_PLAIN") == "1":
		main.set("exposure_follows_light", 0.0)
		var n_plain := _plain(main)
		print("look plain: %d materials switched" % n_plain)

	for h: float in hours:
		main.set("day_time", h)
		await _frames(tree, 40)
		var env: Environment = (main.get("environment") as WorldEnvironment).environment
		var sun := main.get("sun") as DirectionalLight3D
		print("look state h%.1f: weather light %.3f, sun energy %.3f, ambient %.4f (sky share %.2f), sdfgi %s energy %.3f, exposure %.2f, deck %s" % [
			h, float(main.get("weather_light_factor")), sun.light_energy if sun != null else -1.0, env.ambient_light_energy,
			env.ambient_light_sky_contribution, str(env.sdfgi_enabled), env.sdfgi_energy, env.tonemap_exposure,
			str(drv.call("describe")) if drv != null else "?"])
		for v: Array in views:
			if not only.is_empty() and not only.has(str(v[0])):
				continue
			var e: Vector2 = to_world.call(v[1])
			var t: Vector2 = to_world.call(v[3])
			cam.fov = float(v[5])
			cam.global_position = Vector3(e.x, float(gh.call(v[1])) + float(v[2]), e.y)
			cam.look_at(Vector3(t.x, g0 + float(v[4]), t.y), Vector3.UP)
			cam.make_current()
			await _frames(tree, 45)
			if OS.get_environment("LOOK_GPU") == "1":
				RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
				var acc := 0.0
				for _i in 30:
					await tree.process_frame
					acc += RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid())
				print("look gpu %s h%.1f: %.2f ms" % [str(v[0]), h, acc / 30.0])
			await _shot(vp, "h%04.1f_%s" % [h, str(v[0])])
	cam.clear_current()
	cam.queue_free()
	if focus != null:
		focus.set_process(true)
		focus.set_physics_process(true)
	_hide_layers(main, false, kept)
	if sky != "" and drv != null:
		drv.call("clear_forced")
		if solar != null:
			solar.set_process(true)
	main.set("day_time", t0)
	main.set("time_scale", ts0)
	print("look PASS: shots written to %s" % _dir)
	return {"ok": true}


func _plain(root: Node) -> int:
	var keys := ["wall_age", "wall_relief", "roof_age", "roof_relief", "ground_veg_detail", "ground_sky_fill", "sky_fill_gain", "sky_reflect"]
	var seen := {}
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mats: Array = []
		if n is GeometryInstance3D:
			mats.append((n as GeometryInstance3D).material_override)
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			var mi := n as MeshInstance3D
			for i in mi.mesh.get_surface_count():
				mats.append(mi.get_active_material(i))
		for m: Variant in mats:
			if m is ShaderMaterial and not seen.has(m):
				seen[m] = true
				for k: String in keys:
					(m as ShaderMaterial).set_shader_parameter(k, 0.0)
	return seen.size()
