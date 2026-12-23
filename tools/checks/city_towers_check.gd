extends RefCounted

## High-voltage lines and towers on a real world (F-058 phase 4b, sandbox):
##   tools\harness.ps1 -World cordes -RunScript res://tools/checks/city_towers_check.gd -Label city_towers -Timeout 900
## and -World w6ad922917357, -World berlin. Towers over the whole map with their feet
## on the ground a ray finds; the wires clear it; no slow step; shots from 100 m, 1 km
## and 5 km, from the ground under a line, and from the air over its real corridor;
## Streets off and nothing is left. Env: CTC_MIN (least mapped towers, 50),
## CTC_GPU=1 (what it costs; CTC_ROUNDS, 4).

const WAIT_S := 300.0
const STEP_MS := 3.0
const GPU_MS := 0.3
const FOV := 65.0

var _fails: Array = []
var _dir := "user://screenshots/city_towers"
var _tree: SceneTree
var _loader: Node
var _cam: Camera3D


func _ok(cond: bool, what: String) -> void:
	print("citytowers %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


func _grab(name: String) -> void:
	await _wait(0.5)
	await RenderingServer.frame_post_draw
	_tree.root.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _hit(p: Vector2) -> float:
	var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, 6000.0, p.y), Vector3(p.x, -6000.0, p.y))
	var r := _cam.get_world_3d().direct_space_state.intersect_ray(q)
	return (r["position"] as Vector3).y if not r.is_empty() else NAN


func _aim(at: Vector3, away: Vector2, dist: float, up: float, look_up: float) -> void:
	var xz := Vector2(at.x, at.z) + away * dist
	var g := _hit(xz)
	_cam.global_position = Vector3(xz.x, (g if is_finite(g) else at.y) + up, xz.y)
	_cam.look_at(at + Vector3(0, look_up, 0), Vector3.UP)


func run(main: Node, harness: Node) -> Dictionary:
	_tree = main.get_tree()
	var label := str(harness.get("_shots_label")).strip_edges() if harness != null and harness.get("_shots_label") != null else ""
	for arg in OS.get_cmdline_user_args():
		if label.is_empty() and arg.begins_with("--shots-dir="):
			label = arg.get_slice("=", 1).strip_edges()
	if not label.is_empty():
		_dir = "user://screenshots/%s" % label.validate_filename()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_loader = main.get_node_or_null("TerrainLoader")
	var rt: CityRuntime = _loader.call("city")
	if not rt.streets_on():
		rt.set_streets(true)
	var tw := rt.towers()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(WAIT_S * 1000.0):
		if tw.state == "ready" and tw.is_settled() and rt.streets().is_settled() and rt.poles().is_settled():
			break
		await _tree.process_frame
	_ok(tw.state == "ready", "the lines stand (%.0f s)" % (float(Time.get_ticks_msec() - t0) / 1000.0))
	if tw.state != "ready":
		return {"ok": false, "failures": _fails}
	print("citytowers: %s" % tw.stats)
	var least := int(OS.get_environment("CTC_MIN")) if not OS.get_environment("CTC_MIN").is_empty() else 50
	_ok(int(tw.stats["mapped"]) >= least, "%d mapped towers, %d estimated, on %d km of line" % [tw.stats["mapped"], tw.stats["derived"], tw.stats["km"]])
	for k: String in TransmissionRuntime.materials():
		var m: ShaderMaterial = TransmissionRuntime.materials()[k]
		_ok(not RenderingServer.get_shader_parameter_list(m.shader.get_rid()).is_empty(), "the %s shader compiled" % k)
	var step := 0.0
	var step_k := ""
	for k: String in tw.stats:
		if k.begins_with("worst_") and float(tw.stats[k]) > step:
			step = tw.stats[k]
			step_k = k
	_ok(step <= STEP_MS, "no step holds a frame longer than 3 ms (worst %.2f ms, %s)" % [step, step_k])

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
	main.set("day_time", 11.0)
	_cam = Camera3D.new()
	_cam.fov = FOV
	_cam.far = 20000.0
	main.add_child(_cam)
	main.call("push_camera_claim", "city_towers_check", {"camera_id": _cam.get_instance_id(), "hide_player_mesh": true})
	await _tree.physics_frame
	await _tree.physics_frame

	# ---- feet on the ground -------------------------------------------------------------
	var towers: Array = tw.plan["towers"]
	var specs: Dictionary = tw.plan["specs"]
	var off := 0
	var seen := 0
	var worst := 0.0
	for i in range(0, towers.size(), maxi(1, towers.size() / 100)):
		var t: Dictionary = towers[i]
		var g := _hit(t["pos"])
		if not is_finite(g):
			continue
		seen += 1
		var d := absf(g - float(t["y"]))
		worst = maxf(worst, d)
		off += 1 if d > 1.0 else 0
	_ok(seen >= 40 and off * 50 <= seen, "%d of %d towers stand on the ground a ray finds (worst %.2f m)" % [seen - off, seen, worst])
	var low := 0
	for s: Dictionary in tw.plan["spans"]:
		low += 1 if float(s["short"]) > 0.5 else 0
	_ok(low * 50 <= (tw.plan["spans"] as Array).size(), "%d of %d spans hang lower than they should" % [low, (tw.plan["spans"] as Array).size()])

	# ---- the pictures ---------------------------------------------------------------------
	var site := SiteCentre.xz(_loader)
	var best: Dictionary = towers[0]
	var score := INF
	for t: Dictionary in towers:
		# The biggest one near the site, in the middle of its line.
		var s := (t["pos"] as Vector2).distance_to(site) - float(specs[t["key"]]["h"]) * 60.0
		if (t["to"] as Array).size() == 2 and t["src"] == "mapped" and s < score:
			score = s
			best = t
	var at := Vector3(best["pos"].x, best["y"], best["pos"].y)
	var dir: Vector2 = best["dir"]
	var side := Vector2(-dir.y, dir.x)
	var h: float = specs[best["key"]]["h"]
	print("citytowers: looking at a %s, %.0f km from the site" % [best["key"], (best["pos"] as Vector2).distance_to(site) / 1000.0])
	_aim(at, (side * 0.8 + dir * 0.6), 60.0, 1.7, h * 0.55)
	await _grab("01_close")
	_aim(at, (side * 0.5 + dir * 0.85), 140.0, 1.7, h * 0.4)
	await _grab("02_140m")
	_aim(at, dir, 60.0, 1.7, h * 0.6)
	await _grab("03_under")
	_aim(at, side, 1000.0, 60.0, h * 0.4)
	await _grab("04_1km")
	_aim(at, (side * 0.9 + dir * 0.4), 5000.0, 120.0, 0.0)
	await _grab("05_5km")
	_aim(at, (side * 0.3 + dir), 900.0, 500.0, 0.0)
	await _grab("06_air")
	_cam.global_position = at + Vector3(0, 2600.0, 0)
	_cam.look_at(at, Vector3(dir.x, 0, dir.y))
	await _grab("07_corridor")
	# The nearest one to the site, as the town sees it.
	var near: Dictionary = towers[0]
	for t: Dictionary in towers:
		if (t["pos"] as Vector2).distance_to(site) < (near["pos"] as Vector2).distance_to(site):
			near = t
	var nat := Vector3(near["pos"].x, near["y"], near["pos"].y)
	print("citytowers: the nearest is a %s, %.1f km from the site" % [near["key"], (near["pos"] as Vector2).distance_to(site) / 1000.0])
	_aim(nat, (site - (near["pos"] as Vector2)).normalized(), 150.0, 1.7, 9.0)
	await _grab("08_nearest")
	main.set("day_time", 18.2)
	await _wait(1.5)
	_aim(at, (side * 0.8 + dir * 0.6), 400.0, 3.0, h * 0.4)
	await _grab("09_evening")
	main.set("day_time", 11.0)
	await _wait(1.0)

	if OS.get_environment("CTC_GPU") == "1":
		await _gpu(main, tw, at, dir, side, h)

	# ---- off --------------------------------------------------------------------------------
	rt.set_streets(false)
	await _wait(1.0)
	_ok(tw.state == "off" and tw.root.get_child_count() <= TransmissionRuntime.BODY_COUNT, "Streets off, and no line is left")
	main.call("pop_camera_claim", "city_towers_check")
	_cam.queue_free()
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true
	RenderStylePrefs.set_style(style0)
	main.set("day_time", hour0)
	main.set("time_scale", ts0)
	print("citytowers: %d failed; shots in %s" % [_fails.size(), ProjectSettings.globalize_path(_dir)])
	return {"ok": _fails.is_empty(), "failures": _fails}


func _sample(vp: Viewport) -> float:
	await _wait(0.4)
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


func _gpu(main: Node, tw: TransmissionRuntime, at: Vector3, dir: Vector2, side: Vector2, h: float) -> void:
	var vp := main.get_viewport()
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	var rounds := maxi(int(OS.get_environment("CTC_ROUNDS")), 4)
	var worst := -INF
	for v: Array in [["under", dir, 60.0, 1.7, h * 0.6], ["1km", side, 1000.0, 12.0, h * 0.4], ["air", side, 6000.0, 1500.0, 0.0]]:
		_aim(at, v[1], v[2], v[3], v[4])
		await _wait(2.0)
		var a: Array = []
		var b: Array = []
		var order := [true, false]
		for i in rounds:
			for show: bool in order:
				tw.root.visible = show
				(a if show else b).append(await _sample(vp))
			order.reverse()
		var d := _med(a) - _med(b)
		worst = maxf(worst, d)
		print("citytowers gpu %s: %.2f ms without, %+.2f ms with" % [v[0], _med(b), d])
	tw.root.visible = true
	_ok(worst <= GPU_MS, "it costs at most %.1f ms of GPU (%+.2f)" % [GPU_MS, worst])
