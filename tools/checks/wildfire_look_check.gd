extends RefCounted

## The wildfire you can SEE on a real world (sandbox; F-048 slices 8b, 8c):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/wildfire_look_check.gd -Label wildfire_look -Timeout 900
## Extreme weather on IN MEMORY, an August 2024 afternoon, a red-flag fire added through the Storms
## panel's Wildfire block (as wildfire_check.gd). Asserts: WildfireVfx is made beside the runtime; no
## plume and no burnt ground before the ignition; a plume over the burning cells while it burns (and the
## terrain's fire_ground global on); the plume gone once only smouldering is left; scrubbing back gives
## the same plume and ground; removing the fire clears the global. Shots under
## screenshots\wildfire_look\: the plume from 8 km and 20 km, the flame line at 300 m by day and by
## night, the scar from above. Prints the GPU ms with the fire drawn and hidden (8 km and 300 m).

const CLAIM := "wildfire_look_check"
const OUT := "user://screenshots/wildfire_look"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("wildfire-look %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame


func _layers() -> Array:
	var out: Array = []
	for n in (Engine.get_main_loop() as SceneTree).root.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			out.append(n)
	return out


func _go(main: Node, h: float, wait_s: float = 1.6) -> void:
	main.call("set_absolute_hours", h)
	await main.get_tree().create_timer(wait_s).timeout
	await _frames(main.get_tree(), 4)


func _cam(main: Node, vp: Viewport, eye: Vector3, target: Vector3, fov: float) -> Camera3D:
	var pc := vp.get_camera_3d()
	var cam := Camera3D.new()
	cam.far = 90000.0
	cam.near = 0.5
	cam.fov = fov
	if pc != null:
		cam.environment = pc.environment
		cam.attributes = pc.attributes
		cam.cull_mask = pc.cull_mask
	main.add_child(cam)
	cam.global_position = eye
	cam.look_at(target, Vector3.UP if absf((target - eye).normalized().y) < 0.98 else Vector3(0.0, 0.0, -1.0))
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	return cam


func _drop_cam(main: Node, cam: Camera3D) -> void:
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()


func _shoot(main: Node, vp: Viewport, eye: Vector3, target: Vector3, fov: float, file: String) -> void:
	var cam := _cam(main, vp, eye, target, fov)
	var hidden := _layers()
	for cl in hidden:
		(cl as CanvasLayer).visible = false
	await main.get_tree().create_timer(1.2).timeout
	await _frames(main.get_tree(), 20)
	var path := "%s/%s.png" % [OUT, file]
	vp.get_texture().get_image().save_png(path)
	print("wildfire-look shot: %s" % ProjectSettings.globalize_path(path))
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true
	_drop_cam(main, cam)


## Median GPU ms with the fire drawn and hidden, from one view.
func _gpu(main: Node, vp: Viewport, vfx: WildfireVfx, eye: Vector3, target: Vector3, label: String) -> void:
	var tree := main.get_tree()
	var cam := _cam(main, vp, eye, target, 60.0)
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var on_ms: Array = []
	var off_ms: Array = []
	for rep in 6:
		for st: bool in [true, false]:
			vfx.visible = st
			WildfireGround.set_enabled(st)
			await _frames(tree, 8)
			var acc := 0.0
			for _f in 12:
				await tree.process_frame
				acc += RenderingServer.viewport_get_measured_render_time_gpu(rid)
			(on_ms if st else off_ms).append(acc / 12.0)
	vfx.visible = true
	WildfireGround.set_enabled(true)
	on_ms.sort()
	off_ms.sort()
	print("wildfire-look gpu %s: on %.3f off %.3f (+%.3f) ms at %dx%d" % [label, float(on_ms[2]), float(off_ms[2]),
		float(on_ms[2]) - float(off_ms[2]), vp.get_visible_rect().size.x, vp.get_visible_rect().size.y])
	_drop_cam(main, cam)


func _ground_y(main: Node, x: float, z: float) -> float:
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader != null and loader.has_method("_ground_height_at"):
		var y := float(loader.call("_ground_height_at", x, z))
		if is_finite(y):
			return y
	return 0.0


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var was: bool = gr.get("extreme_weather_enabled")
	var kept: Array = xw.call("wildfires")
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var vp := main.get_viewport()
	main.set("time_scale", 0.0)
	main.set("year", 2024)
	main.set("month", 8)
	main.set("day", 14)
	main.set("day_time", 13.0)
	await tree.create_timer(3.0).timeout
	gr.set("extreme_weather_enabled", true)
	xw.call("set_wildfires", [])
	await tree.create_timer(1.5).timeout
	_ok(not WildfireGround.is_on(), "no burnt ground with no fire")

	var panel := (load("res://scenes/ui/storm_panel.gd") as GDScript).new() as Control
	var ui := CanvasLayer.new()
	main.add_child(ui)
	ui.add_child(panel)
	await _frames(tree, 3)
	var wf: Node = panel.find_child("WildfirePanel", true, false)
	var add_btn := wf.find_child("wf_add", true, false) as Button if wf != null else null
	_ok(add_btn != null, "the Storms panel's Wildfire block has Add")
	if add_btn == null:
		return {"ok": false, "fails": _fails}
	add_btn.pressed.emit()
	await _frames(tree, 3)
	var ids: Array = wf.call("fire_ids")
	var id := str(ids[0]) if not ids.is_empty() else ""
	var rt := WildfireRuntime.find(main)
	var vfx := WildfireVfx.find(main)
	_ok(rt != null and vfx != null, "the runtime and WildfireVfx are Main children")
	if rt == null or vfx == null or id == "":
		return {"ok": false, "fails": _fails}
	var t0 := Time.get_ticks_msec()
	while str(rt.state(id)["status"]) != "ready" and Time.get_ticks_msec() - t0 < 120000:
		await tree.process_frame
	var map := rt.map_of(id)
	var ev := rt.ev_of(id)
	_ok(not map.is_empty(), "the arrival map is worked out")
	if map.is_empty():
		return {"ok": false, "fails": _fails}
	var ign_h := float(map["ignite_h"])

	# Before the ignition: nothing.
	await _go(main, ign_h - 0.5)
	var s0 := vfx.state()
	_ok((s0.get("burning", []) as Array).is_empty() and int(s0["views"]) == 0, "no plume before the ignition")
	_ok(not WildfireGround.is_on(), "no burnt ground before the ignition (%s)" % str(WildfireGround.last))
	_ok(not bool(s0["processing"]), "WildfireVfx does not process before the ignition")

	# While it burns: the hour the plume is biggest in the first 8 h.
	var best_h := ign_h + 2.0
	var best_q := 0.0
	for k in 32:
		var h := ign_h + 0.25 * float(k + 1)
		var lk := WildfireLook.plume(ev, map, h)
		if bool(lk.get("on", false)) and float(lk["q"]) > best_q:
			best_q = float(lk["q"])
			best_h = h
	await _go(main, best_h)
	var s1 := vfx.state()
	var view := vfx.view_of(id)
	_ok(view != null and view.visible, "a plume while it burns (q %.0f, %.1f h after ignition)" % [best_q, best_h - ign_h])
	var lk1 := WildfireLook.plume(ev, map, best_h)
	var fr := WildfireLook.front(map, best_h, WildfireLook.ACTIVE_H)
	if view != null and int(fr.get("n", 0)) > 0:
		var at: Vector2 = fr["at"]
		var d := Vector2(view.global_position.x - at.x, view.global_position.z - at.y).length()
		var reach := float(fr.get("half_len", 0.0)) + 500.0
		_ok(d < reach, "the plume stands over the burning cells (%.0f m from the front's middle, %.0f allowed)" % [d, reach])
	_ok(WildfireGround.is_on() and bool(WildfireGround.last.get("on", false)), "the terrain global is on while it burns")
	_ok(bool(s1["processing"]), "WildfireVfx processes while it burns")
	print("wildfire-look: plume %s" % str({"h_top": lk1.get("h_top"), "h_c": lk1.get("h_c"), "cap": lk1.get("cap"),
		"r0": lk1.get("r0"), "flaming_ha": lk1.get("flaming_ha")}))

	# Scrubbing: forward then back gives the same plume and ground.
	var hs := [ign_h + 1.0, best_h, ign_h + 6.0]
	var fwd: Array = []
	for h: float in hs:
		await _go(main, h, 1.3)
		fwd.append([hash(WildfireLook.plume(ev, map, h)), hash(WildfireGround.last), (vfx.view_of(id) != null)])
	var bwd: Array = []
	for h: float in [hs[2], hs[1], hs[0]]:
		await _go(main, h, 1.3)
		bwd.append([hash(WildfireLook.plume(ev, map, h)), hash(WildfireGround.last), (vfx.view_of(id) != null)])
	bwd.reverse()
	_ok(fwd == bwd, "scrubbing back gives the same plume and ground")

	# Once only smouldering is left, no plume.
	var off_h := NAN
	for k in 200:
		var h := best_h + 0.5 * float(k + 1)
		if not bool(WildfireLook.plume(ev, map, h).get("on", false)):
			off_h = h
			break
	if is_finite(off_h):
		await _go(main, off_h)
		_ok(vfx.view_of(id) == null and (vfx.state()["burning"] as Array).is_empty(),
			"no plume once it is out (%.1f h after ignition)" % (off_h - ign_h))
		_ok(WildfireGround.is_on(), "the scar stays after it is out")
	else:
		_ok(false, "the plume never goes out within 100 h")

	# Shots and GPU, in daylight: the biggest plume between 11:00 and 17:00.
	var day_h := best_h
	var day_q := 0.0
	for k in 192:
		var h := ign_h + 0.25 * float(k + 1)
		var hod := fmod(h, 24.0)
		if hod < 11.0 or hod > 17.0:
			continue
		var lkd := WildfireLook.plume(ev, map, h)
		if bool(lkd.get("on", false)) and float(lkd["q"]) > day_q:
			day_q = float(lkd["q"])
			day_h = h
	best_h = day_h
	lk1 = WildfireLook.plume(ev, map, best_h)
	print("wildfire-look: shots at %.1f h after ignition (%.1f h of the day), q %.0f" % [best_h - ign_h, fmod(best_h, 24.0), day_q])
	await _go(main, best_h)
	view = vfx.view_of(id)
	var px := view.global_position if view != null else Vector3.ZERO
	var down: Vector2 = lk1.get("down", Vector2(1.0, 0.0))
	var side := Vector2(-down.y, down.x)
	var gy := _ground_y(main, px.x + side.x * 8000.0, px.z + side.y * 8000.0)
	var aim := px + Vector3(0.0, float(lk1.get("h_c", 2000.0)) * 0.8, 0.0)
	var e8 := Vector3(px.x + side.x * 8000.0, gy + 300.0, px.z + side.y * 8000.0)
	await _shoot(main, vp, e8, aim, 70.0, "look_a_plume_8km")
	var e20 := Vector3(px.x + side.x * 20000.0, _ground_y(main, px.x + side.x * 20000.0, px.z + side.y * 20000.0) + 300.0, px.z + side.y * 20000.0)
	await _shoot(main, vp, e20, aim, 50.0, "look_b_plume_20km")
	await _gpu(main, vp, vfx, e8, aim, "8km")
	# The flame line from 300 m: the burning cell nearest the front's middle, seen from unburnt ground.
	var fl := WildfireLook.flames(map, best_h, px.x, px.z, 8000.0, 400)
	if not fl.is_empty():
		var f0: Array = fl[0]
		var fp := Vector2(float(f0[0]), float(f0[1]))
		var ign: Vector2 = map["ign"]
		var out := (fp - ign).normalized() if (fp - ign).length() > 1.0 else Vector2(1.0, 0.0)
		var ep := fp + out * 300.0
		var eye := Vector3(ep.x, _ground_y(main, ep.x, ep.y) + 25.0, ep.y)
		var tgt := Vector3(fp.x, _ground_y(main, fp.x, fp.y) + 4.0, fp.y)
		await _shoot(main, vp, eye, tgt, 60.0, "look_c_flames_300m_day")
		await _gpu(main, vp, vfx, eye, tgt, "300m")
		print("wildfire-look: %d flame cards near the camera" % int(vfx.state()["flames"]))
		_ok(int(vfx.state()["flames"]) > 0, "flame cards drawn near the camera (%d)" % int(vfx.state()["flames"]))
		# The same at night: the first burning hour after 22:00.
		var night_h := NAN
		for k in 96:
			var h := best_h + 0.25 * float(k)
			var hod := fmod(h, 24.0)
			if hod >= 22.0 or hod < 3.0:
				if not WildfireLook.flames(map, h, fp.x, fp.y, 4000.0, 10).is_empty():
					night_h = h
					break
		if is_finite(night_h):
			await _go(main, night_h)
			var fn := WildfireLook.flames(map, night_h, fp.x, fp.y, 6000.0, 50)
			if not fn.is_empty():
				var fq := Vector2(float((fn[0] as Array)[0]), float((fn[0] as Array)[1]))
				var on2 := (fq - ign).normalized() if (fq - ign).length() > 1.0 else out
				var eq := fq + on2 * 300.0
				await _shoot(main, vp, Vector3(eq.x, _ground_y(main, eq.x, eq.y) + 25.0, eq.y),
					Vector3(fq.x, _ground_y(main, fq.x, fq.y) + 4.0, fq.y), 60.0, "look_d_flames_300m_night")
		else:
			print("wildfire-look: no flames at night within a day: no night shot")
	# The scar from above, after it is out.
	if is_finite(off_h):
		# A day later at noon, the smoke gone.
		var scar_h := off_h + 24.0
		scar_h += fmod(12.0 - fmod(scar_h, 24.0) + 24.0, 24.0)
		await _go(main, scar_h)
		var c2: Vector2 = map["centre"]
		await _shoot(main, vp, Vector3(c2.x, _ground_y(main, c2.x, c2.y) + 700.0, c2.y + 900.0),
			Vector3(c2.x, _ground_y(main, c2.x, c2.y), c2.y), 70.0, "look_e_scar_above")

	# Taken away: the global is cleared.
	wf.call("remove", id)
	await _frames(tree, 3)
	await tree.create_timer(2.0).timeout
	_ok(not WildfireGround.is_on(), "removing the fire clears the terrain global")
	_ok(vfx.view_of(id) == null, "and the plume")

	ui.queue_free()
	xw.call("set_wildfires", kept)
	gr.set("extreme_weather_enabled", was)
	RenderStylePrefs.set_style(style0)
	print("wildfire-look done: %s" % ("all PASS" if _fails.is_empty() else "%d FAILURE(S)" % _fails.size()))
	return {"ok": _fails.is_empty(), "fails": _fails}
