extends RefCounted

## Power poles, wires and street lights on a real world (F-058 phase 4a, sandbox):
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/city_poles_check.gd -Label city_poles -Timeout 1200
## and -World cordes (some mapped poles), -World berlin (mapped lamps, no poles).
## REAL clicks on both switches in Settings > Terrain; the shaders compile; nothing
## stands in a road or a house; wires keep their height; dusk to night with the
## lights coming on; a power cut puts them out with the houses; walking into a pole
## stops you; a video's camera takes the lights along. Shots go to the run's folder.
## Env: CPC_GPU=1 adds what it all costs on the GPU, by day and at night (CPC_ROUNDS, 4).

const HI := preload("res://core/terrain/harness/harness_input.gd")
const WAIT_S := 300.0
const STEP_MS := 3.0
const DAY_MS := 0.5
const NIGHT_MS := 1.0
const FOV := 65.0

var _fails: Array = []
var _dir := "user://screenshots/city_poles"
var _tree: SceneTree
var _loader: Node
var _main: Node
var _cam: Camera3D
var _rt: CityRuntime
var _p: CityPoles


func _ok(cond: bool, what: String) -> void:
	print("citypoles %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


func _grab(name: String) -> Image:
	await RenderingServer.frame_post_draw
	var img := _tree.root.get_texture().get_image()
	if not name.is_empty():
		img.save_png("%s/%s.png" % [_dir, name])
	return img


func _ground(p: Vector2) -> float:
	return float(_loader.call("ground_height_at", p.x, p.y))


func _look(from: Vector2, h: float, to: Vector2, to_h: float) -> void:
	_cam.global_position = Vector3(from.x, _ground(from) + h, from.y)
	_cam.look_at(Vector3(to.x, _ground(to) + to_h, to.y), Vector3.UP)


func _settle() -> void:
	var t0 := Time.get_ticks_msec()
	await _wait(0.2)
	while not _p.is_settled() and Time.get_ticks_msec() - t0 < 60000:
		await _tree.process_frame


func _count(list: String, src: String) -> int:
	var n := 0
	for d: Dictionary in _p.plan.get(list, []):
		n += 1 if d["src"] == src else 0
	return n


func _mean(img: Image) -> float:
	var s := 0.0
	var n := 0
	for y in range(0, img.get_height(), 6):
		for x in range(0, img.get_width(), 6):
			s += img.get_pixel(x, y).get_luminance()
			n += 1
	return s / float(n) * 255.0


func _hour_for(want_deg: float) -> float:
	var clock: Object = _main.get("clock")
	var best := INF
	var out := 20.0
	var h := 12.0
	while h < 23.9:
		_main.set("day_time", h)
		var alt := rad_to_deg(asin(clampf((clock.call("get_sun_direction") as Vector3).y, -1.0, 1.0)))
		if absf(alt - want_deg) < best:
			best = absf(alt - want_deg)
			out = h
		h += 0.05
	return out


func run(main: Node, harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	var label := str(harness.get("_shots_label")).strip_edges() if harness != null and harness.get("_shots_label") != null else ""
	for arg in OS.get_cmdline_user_args():
		if label.is_empty() and arg.begins_with("--shots-dir="):
			label = arg.get_slice("=", 1).strip_edges()
	if not label.is_empty():
		_dir = "user://screenshots/%s" % label.validate_filename()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_loader = main.get_node_or_null("TerrainLoader")
	var vp := main.get_viewport()
	_rt = _loader.call("city")
	if not _rt.streets_on():
		_rt.set_streets(true)
	_p = _rt.poles()
	for w: String in [CityLayer.POLES, CityLayer.LIGHTS]:
		_rt.set_derived(w, false)
	var st := _rt.streets()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(WAIT_S * 1000.0):
		if st.is_ready() and st.is_settled() and _p.state == "ready" and _p.is_settled():
			break
		await _tree.process_frame
	_ok(_p.state == "ready", "poles and lights are worked out (%.0f s)" % (float(Time.get_ticks_msec() - t0) / 1000.0))
	if _p.state != "ready":
		return {"ok": false, "failures": _fails}
	_ok(_count("poles", "derived") == 0 and _count("lights", "derived") == 0,
		"both switches off: only mapped ones (%d poles, %d lights)" % [_count("poles", "mapped"), _count("lights", "mapped")])

	# ---- the switches, clicked -------------------------------------------------------
	if is_instance_valid(CursorController):
		CursorController.set_paused(true)
	main.call("open_settings_page", "Terrain")
	await _wait(0.6)
	var settings: Node = null
	for n in main.find_children("*", "", true, false):
		if n.has_method("reveal_control") and n.has_method("open_page"):
			settings = n
			break
	var panel := main.find_child("CityPanel", true, false) as Control
	for id: String in ["city_poles", "city_lights"]:
		var c := panel.find_child(id, true, false) as CheckBox
		await settings.call("reveal_control", c)
		await _wait(0.3)
		await HI.click(vp, HI.center_of(c))
		await _wait(0.1)
		_ok(c.button_pressed and _rt.layer.is_on(CityLayer.POLES if id == "city_poles" else CityLayer.LIGHTS), "a click on \"%s\" switches it on" % c.text)
	await _grab("01_settings")
	var audit := UiAudit.run(vp)
	print("citypoles: %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the settings page passes the layout audit")
	CursorController.pop_top_modal()
	await _settle()
	await _wait(0.5)
	print("citypoles: %s" % _p.stats)
	var poles: Array = _p.plan["poles"]
	var lights: Array = _p.plan["lights"]
	print("citypoles: %d poles (%d guessed), %d spans, %d house lines, %d lights (%d guessed)" % [poles.size(),
		_count("poles", "derived"), (_p.plan["spans"] as Array).size(), (_p.plan["drops"] as Array).size(), lights.size(), _count("lights", "derived")])
	_ok(poles.size() + lights.size() > 0, "there is something to see")

	# ---- the shaders -----------------------------------------------------------------
	for k: String in CityPoles.materials():
		var m: ShaderMaterial = CityPoles.materials()[k]
		_ok(not RenderingServer.get_shader_parameter_list(m.shader.get_rid()).is_empty(), "the %s shader compiled" % k)

	# ---- where they stand --------------------------------------------------------------
	var pl := PoleLayout.new()
	pl._centre = SiteCentre.xz(_loader)
	pl._reach = st.reach_m
	var inp: Dictionary = _loader.call("city_pole_inputs")
	pl._index_buildings(inp["buildings"])
	pl._index_roads(inp["roads"])
	var inside := 0
	var guessed := 0
	for d: Dictionary in poles + lights:
		if d["src"] == "derived":
			guessed += 1
			inside += 0 if pl.clear(d["pos"]) else 1
	_ok(inside == 0, "none of the %d guessed poles and lights stands in a road or a house (%d do)" % [guessed, inside])
	var low := 0
	var worst := INF
	for s: Dictionary in _p.plan["spans"]:
		var a: Dictionary = poles[s["a"]]
		var b: Dictionary = poles[s["b"]]
		var ya: float = float(a["y"]) + float(a["raise"]) + (PoleBuilder.ties(a["kind"])["s"] as Vector3).y
		var yb: float = float(b["y"]) + float(b["raise"]) + (PoleBuilder.ties(b["kind"])["s"] as Vector3).y
		for i in range(1, 10):
			var t := float(i) / 10.0
			var over := WireBuilder.y_at(ya, yb, s["sag"], t) - _ground((a["pos"] as Vector2).lerp(b["pos"], t))
			worst = minf(worst, over)
			low += 1 if over < 4.5 else 0
	_ok(low == 0, "every wire hangs at least 4.5 m over the ground (lowest %.1f m)" % (worst if worst < INF else 0.0))
	var step := 0.0
	var step_k := ""
	for k: String in _p.stats:
		if k.begins_with("worst_") and float(_p.stats[k]) > step:
			step = _p.stats[k]
			step_k = k
	_ok(step <= STEP_MS, "no step holds a frame longer than 3 ms (worst %.2f ms, %s)" % [step, step_k])
	_rt.rebuild_near(Rect2(pl._centre, Vector2(10, 10)))
	await _settle()
	_ok(int(_p.stats["rebuilt"]) == 0, "working it out again changes no block (%d rebuilt)" % int(_p.stats["rebuilt"]))

	# ---- the stage --------------------------------------------------------------------
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var ts0 := float(main.get("time_scale"))
	var hour0 := float(main.get("day_time"))
	main.set("time_scale", 0.0)
	_cam = Camera3D.new()
	_cam.fov = FOV
	_cam.far = 6000.0
	main.add_child(_cam)
	main.call("push_camera_claim", "city_poles_check", {"camera_id": _cam.get_instance_id(), "hide_player_mesh": true})
	# The densest spot near the middle, and the way its street runs.
	var spot := pl._centre
	var dir := Vector2.RIGHT
	var best := -INF
	for d: Dictionary in (lights if not lights.is_empty() else poles):
		var at: Vector2 = d["pos"]
		var near := 0
		for e: Dictionary in poles + lights:
			near += 1 if at.distance_to(e["pos"]) < 90.0 else 0
		var score := float(near) - at.distance_to(pl._centre) / 60.0
		if score > best:
			best = score
			spot = at
	var r := pl.near_road(spot, 30.0, true)
	var on_road := spot
	if not r.is_empty():
		dir = r["dir"]
		on_road = r["p"]
	var views := {"eye": [on_road - dir * 32.0, 1.7, on_road + dir * 25.0, 3.5], "pole": [on_road - dir * 13.0, 1.7, spot, 7.0],
		"roofs": [on_road - dir * 70.0, 14.0, on_road + dir * 30.0, 2.0], "air": [on_road - dir * 260.0, 150.0, on_road + dir * 80.0, 0.0]}
	main.set("day_time", 12.5)
	await _wait(2.0)
	for v: String in views:
		_look(views[v][0], views[v][1], views[v][2], views[v][3])
		await _wait(0.5)
		await _grab("02_noon_%s" % v)
	var sl := _p.lights()
	_ok(sl.level() < 0.01 and sl.lights_in_use() == 0, "by day the lights are off")

	# ---- dusk to night ----------------------------------------------------------------
	var levels: Array = []
	_look(views["eye"][0], views["eye"][1], views["eye"][2], views["eye"][3])
	for alt: float in [4.0, -2.0, -5.0, -9.0, -18.0]:
		main.set("day_time", _hour_for(alt))
		await _wait(1.0)
		levels.append(snappedf(sl.level(), 0.01))
		await _grab("03_sun_%d" % int(alt))
	var up := true
	for i in range(1, levels.size()):
		up = up and levels[i] >= levels[i - 1]
	_ok(up and levels[0] < 0.1 and levels[-1] > 0.9, "they come on as it gets dark %s" % str(levels))
	await _wait(2.5)
	var used := sl.lights_in_use()
	_ok(lights.is_empty() or sl.pool_size() == 0 or used > 0, "%d of %d real lights in use" % [used, sl.pool_size()])
	for v: String in views:
		_look(views[v][0], views[v][1], views[v][2], views[v][3])
		await _wait(3.0)
		await _grab("04_night_%s" % v)
	_look(views["eye"][0], views["eye"][1], views["eye"][2], views["eye"][3])
	await _wait(3.0)
	var lit := _mean(await _grab(""))

	# ---- a power cut -------------------------------------------------------------------
	var xw := _tree.root.get_node("ExtremeWeather")
	var cuts0: Array = xw.call("outages")
	var now := float(main.call("get_absolute_hours"))
	xw.call("set_outages", [OutageEvent.make(now - 0.5, 4.0, "check")])
	await _wait(5.0)
	var dark := _mean(await _grab("05_power_cut_eye"))
	_ok(sl.level() < 0.01 and sl.lights_in_use() == 0, "a power cut puts them out")
	_ok(lights.is_empty() or dark < lit, "and the street is darker (%.1f to %.1f of 255)" % [lit, dark])
	_look(views["air"][0], views["air"][1], views["air"][2], views["air"][3])
	await _wait(0.6)
	await _grab("05_power_cut_air")
	xw.call("set_outages", cuts0)
	_look(views["eye"][0], views["eye"][1], views["eye"][2], views["eye"][3])
	await _wait(5.0)
	_ok(sl.level() > 0.9 and absi(sl.lights_in_use() - used) <= 1, "and back on after it (%d lights)" % sl.lights_in_use())

	# ---- a video's own camera -----------------------------------------------------------
	if not lights.is_empty() and sl.pool_size() > 0:
		var away: Dictionary = lights[0]
		for l: Dictionary in lights:
			if (l["pos"] as Vector2).distance_to(on_road) > (away["pos"] as Vector2).distance_to(on_road):
				away = l
		var sv := SubViewport.new()
		sv.size = Vector2i(960, 540)
		sv.world_3d = vp.world_3d
		sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		main.add_child(sv)
		var vc := Camera3D.new()
		vc.environment = _cam.environment
		sv.add_child(vc)
		var ap: Vector2 = away["pos"]
		var eye := ap + (away["dir"] as Vector2) * 16.0
		vc.global_position = Vector3(eye.x, _ground(eye) + 2.0, eye.y)
		vc.look_at(Vector3(ap.x, _ground(ap) + 3.0, ap.y), Vector3.UP)
		var sky := ClimelapseSkyDirector.new()
		sky.place_shadows(main, vc)
		await _tree.process_frame
		await RenderingServer.frame_post_draw
		sv.get_texture().get_image().save_png("%s/06_video_frame.png" % _dir)
		var close := INF
		for l: OmniLight3D in sl._pool._lights:
			if l.visible:
				close = minf(close, l.global_position.distance_to(away["at"]))
		_ok(close < 1.0, "a video's camera has the lights round it in its first frame")
		_loader.call("street_lights_camera", null)
		sv.queue_free()

	# ---- walking into one ----------------------------------------------------------------
	main.set("day_time", 12.5)
	if CursorController.has_method("set_paused"):
		CursorController.set_paused(false)
	var player := main.get("player") as Node3D if main.get("player") is Node3D else main.get_node("Player") as Node3D
	var body: Vector2 = spot
	for f in _p._foot:
		if Vector2(f.x, f.z).distance_to(on_road) < 40.0:
			body = Vector2(f.x, f.z)
			break
	# However the world was left: out of the watching view, out of the vehicle, the drone home.
	while CursorController.has_blocking_modal() and CursorController.pop_top_modal():
		await _wait(0.2)
	if bool(player.get("is_fpv_drone_mode")):
		player.call("toggle_remote_drone_view")
	if bool(player.get("is_riding")):
		player.call("_dismount_vehicle")
	await _wait(0.5)
	var keep := player.global_transform
	var toward := dir
	var from := body - toward * 4.0
	player.global_position = Vector3(from.x, _ground(from) + 0.2, from.y)
	player.global_rotation = Vector3(0, atan2(-toward.x, -toward.y), 0)
	await _wait(1.2)
	# A window that never got the focus holds no mouse, and then nothing walks: the tools'
	# overlay lets the feet move with a free pointer.
	if not CursorController.should_capture_look() or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		CursorController.request_tool_overlay("city_poles_check")
	print("citypoles: riding %s, drone %s, modal \"%s\", on the floor %s" % [player.get("is_riding"), player.get("is_fpv_drone_mode"), CursorController.top_modal(), (player as CharacterBody3D).is_on_floor()])
	Input.action_press("move_forward")
	var pass_m := -INF
	var miss := INF
	for i in 150:
		await _tree.process_frame
		var pp := Vector2(player.global_position.x, player.global_position.z)
		miss = minf(miss, pp.distance_to(body))
		pass_m = maxf(pass_m, (pp - from).dot(toward))
	Input.action_release("move_forward")
	CursorController.release_tool_overlay("city_poles_check")
	_ok(pass_m > 1.5, "the player walks up to a pole (%.1f m)" % pass_m)
	_ok(miss > 0.3, "and does not walk through it (nearest %.2f m)" % miss)
	player.global_transform = keep

	if OS.get_environment("CPC_GPU") == "1":
		await _gpu(views)

	# ---- off again ---------------------------------------------------------------------
	_rt.set_derived(CityLayer.POLES, false)
	_rt.set_derived(CityLayer.LIGHTS, false)
	await _settle()
	_ok(_count("poles", "derived") == 0 and _count("lights", "derived") == 0 and _count("lights", "mapped") > -1, "switched off, the guessed ones are gone")
	main.call("pop_camera_claim", "city_poles_check")
	_cam.queue_free()
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true
	RenderStylePrefs.set_style(style0)
	main.set("day_time", hour0)
	main.set("time_scale", ts0)
	print("citypoles: %d failed; shots in %s" % [_fails.size(), ProjectSettings.globalize_path(_dir)])
	return {"ok": _fails.is_empty(), "failures": _fails}


func _sample(vp: Viewport) -> float:
	await _wait(0.6)
	var v: Array = []
	for i in 30:
		await _tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()))
	v.sort()
	return float(v[15])


func _med(v: Array) -> float:
	var s := v.duplicate()
	s.sort()
	return float(s[s.size() / 2])


## Everything of this slice shown against hidden, by day and at night.
func _gpu(views: Dictionary) -> void:
	var vp := _main.get_viewport()
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	var rounds := maxi(int(OS.get_environment("CPC_ROUNDS")), 4)
	var pool := _p.lights()._pool
	for night: bool in [false, true]:
		_main.set("day_time", _hour_for(-18.0) if night else 12.5)
		var worst := -INF
		for v: String in ["eye", "roofs", "air"]:
			_look(views[v][0], views[v][1], views[v][2], views[v][3])
			await _wait(4.0)
			var a: Array = []
			var b: Array = []
			var order := [true, false]
			for i in rounds:
				for show: bool in order:
					_p.root.visible = show
					pool.visible = show
					(a if show else b).append(await _sample(vp))
				order.reverse()
			var d := _med(a) - _med(b)
			worst = maxf(worst, d)
			print("citypoles gpu %s %s: %.2f ms without, %+.2f ms with" % ["night" if night else "day", v, _med(b), d])
		_p.root.visible = true
		pool.visible = true
		var lim := NIGHT_MS if night else DAY_MS
		_ok(worst <= lim, "%s it costs at most %.1f ms of GPU (%+.2f)" % ["at night" if night else "by day", lim, worst])
