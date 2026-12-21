extends RefCounted

## What the mapped streets cost on a big town (F-058 phase 3a, sandbox):
##   tools\harness.ps1 -World berlin -RunScript res://tools/checks/city_streets_bench.gd -Label city_streets_bench -Timeout 1800
## Streets off, then on: the time to ready, every main-thread step's worst (row 5:
## at most 3 ms), the memory they add (row 7: at most 300 MB), and the GPU the
## drawn street costs at street level and from 60 m up (row 2: at most 1.5 ms),
## and the network + profile + street mesh on a worker (row 4: at most 10 s).
## Env: CSB_ROUNDS (4), CSB_GPU=0 skips the GPU part.

const WAIT_S := 600.0
const ROW5_MS := 3.0
const ROW7_MB := 300.0
const ROW2_MS := 1.5
const ROW4_MS := 10000.0
const SETTLE_S := 0.6
const SAMPLE_FRAMES := 30

var _fails: Array = []
var _tree: SceneTree
var _loader: Node
var _main: Node


func _ok(cond: bool, what: String) -> void:
	print("citybench %s: %s" % ["PASS" if cond else "OVER", what])
	if not cond:
		_fails.append(what)


func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


func _mem_mb() -> float:
	return (float(OS.get_static_memory_usage())
		+ float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED))) / 1048576.0


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	_loader = main.get_node_or_null("TerrainLoader")
	if _loader == null:
		_ok(false, "the terrain is up")
		return {"ok": false, "failures": _fails}
	var rt: CityRuntime = _loader.call("city")
	if rt.streets_on():
		rt.set_streets(false)
		await _wait(3.0)
	var st: CityStreets = rt.streets()
	await _wait(4.0)
	var mem0 := _mem_mb()

	var t0 := Time.get_ticks_msec()
	rt.set_streets(true)
	while Time.get_ticks_msec() - t0 < int(WAIT_S * 1000.0):
		if st.is_ready() and st.is_settled():
			break
		await _tree.process_frame
	var ready_s := float(Time.get_ticks_msec() - t0) / 1000.0
	if not st.is_ready():
		_ok(false, "the streets are ready (state %s after %.0f s)" % [st.state, ready_s])
		return {"ok": false, "failures": _fails}
	print("citybench: stats %s" % st.stats)
	print("citybench: commit %s" % _loader.get("city_commit_ms"))
	print("citybench: ready in %.1f s, %d tiles" % [ready_s, st.tile_count()])

	var own := 0.0
	var own_k := ""
	for k: String in st.stats:
		if k.begins_with("worst_") and k != "worst_move_m" and k != "worst_block_tris" and float(st.stats[k]) > own:
			own = float(st.stats[k])
			own_k = k
	_ok(own <= ROW5_MS, "row 5: the streets add at most 3 ms to any frame (worst %.2f ms, %s)" % [own, own_k])

	# Row 4 as the trial measured it: the network, its heights and the street mesh.
	var solve := float(st.stats.get("solve_ms", 0.0))
	_ok(solve <= ROW4_MS, "row 4: network, profile and street mesh on a worker %.1f s (then grading %.1f s and tile meshes %.1f s on workers)"
		% [solve / 1000.0, float(st.stats.get("grade_ms", 0.0)) / 1000.0, float(st.stats.get("mesh_tiles_ms", 0.0)) / 1000.0])
	print("citybench: graphics tier %s, tile budget %d" % [str(_main.get("graphics_quality")), CityStreets.max_tiles_for(int(_main.get("graphics_quality")))])

	await _wait(4.0)
	var added := _mem_mb() - mem0
	_ok(added <= ROW7_MB, "row 7: the streets add %.0f MB (static + graphics)" % added)

	if OS.get_environment("CSB_GPU") != "0":
		await _gpu(st)
	print("citybench: %d over" % _fails.size())
	return {"ok": _fails.is_empty(), "failures": _fails}


func _gpu(st: CityStreets) -> void:
	var vp := _main.get_viewport()
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	var root: Node3D = st.call("_street_root")
	var cam := Camera3D.new()
	cam.fov = 70.0
	_main.add_child(cam)
	_main.call("push_camera_claim", "city_bench", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var c := SiteCentre.xz(_loader)
	var g: StreetGrader = st.get("_grader")
	var at := c
	if g != null and not g.quads.is_empty():
		var best := INF
		for q: Array in g.quads:
			var m: Vector2 = ((q[0] as Vector2) + (q[1] as Vector2)) * 0.5
			var d := m.distance_to(c)
			if d < best:
				best = d
				at = m
	var gy := float(_loader.call("ground_height_at", at.x, at.y))
	var views := {
		"street": [Vector3(at.x, gy + 1.7, at.y + 2.0), Vector3(at.x + 40.0, gy + 1.0, at.y - 60.0)],
		"air60": [Vector3(at.x - 40.0, gy + 60.0, at.y + 60.0), Vector3(at.x + 30.0, gy, at.y - 30.0)],
	}
	var rounds := maxi(int(OS.get_environment("CSB_ROUNDS")), 4)
	var worst := -INF
	for nm: String in views:
		var v: Array = views[nm]
		cam.global_position = v[0]
		cam.look_at(v[1], Vector3.UP)
		await _wait(3.0)
		var on: Array = []
		var off: Array = []
		var order := [true, false]
		for i in rounds:
			for shown: bool in order:
				root.visible = shown
				var gpu := await _sample(vp)
				(on if shown else off).append(gpu)
			order.reverse()
		root.visible = true
		var d := _med(on) - _med(off)
		worst = maxf(worst, d)
		print("citybench %s: GPU without the street %.2f ms, with %+.2f ms" % [nm, _med(off), d])
	_ok(worst <= ROW2_MS, "row 2: the drawn street adds %.2f ms of GPU at worst" % worst)
	_main.call("pop_camera_claim", "city_bench")
	cam.queue_free()


func _sample(vp: Viewport) -> float:
	await _wait(SETTLE_S)
	var a: Array = []
	for i in SAMPLE_FRAMES:
		await _tree.process_frame
		a.append(RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()))
	return _med(a)


func _med(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var b := a.duplicate()
	b.sort()
	return float(b[b.size() / 2])
