extends RefCounted

## What each water tier costs and looks like (Settings -> Lighting -> Water, F-044):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/bench/water_quality_bench.gd -Label water_quality -Timeout 900 -UserArgs @("--window-size=1920x1080")
## Two views filled with water: along a stream and over the nearest mapped water area.
## At each, the renderer's measured GPU ms with the water hidden and at tiers 0-3,
## `ROUNDS` times over so a drift of the scene shows, as one `waterq` line a view, and a
## picture per tier under screenshots\water_quality\. FAILs if Simple and Clear draw the
## same stream (the global does not reach the shaders). Puts the tier back.
## WQB_TREES=1 keeps the vegetation (it is hidden: a forest hides the water).

const ROUNDS := 4
const OUT := "user://screenshots/water_quality"

var _tree: SceneTree


func _wait(n: int) -> void:
	for _i in n:
		await _tree.process_frame


func _gpu(vp: RID) -> float:
	await _wait(12)
	var a: Array = []
	for _i in 24:
		await _tree.process_frame
		a.append(RenderingServer.viewport_get_measured_render_time_gpu(vp))
	a.sort()
	return float(a[a.size() / 2])


static func _mean(a: Array) -> float:
	var s := 0.0
	for v in a:
		s += float(v)
	return s / maxf(float(a.size()), 1.0)


func _shot(main: Node, name: String) -> Image:
	await _wait(20)
	await RenderingServer.frame_post_draw
	var img := main.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [OUT, name])
	return img


func run(main: Node, _harness: Node) -> Dictionary:
	_tree = main.get_tree()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var wn: Node = loader.call("water_network")
	var q0: int = int(main.call("get_water_quality"))
	var follow0: bool = bool(main.call("get_water_quality_follows_preset"))
	main.set("time_scale", 0.0)
	main.set("day_time", 13.0)
	await _wait(300)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 120000 and (bool(wn.call("is_busy")) or bool(wn.call("drainage_busy"))
			or bool(wn.call("sim_busy")) or bool(loader.call("water_areas_busy"))):
		await _tree.process_frame
	if OS.get_environment("WQB_TREES") != "1":
		loader.call("set_vegetation_hidden_transient", true)
	var hidden_layers: Array = []
	for c in _tree.root.find_children("*", "CanvasLayer", true, false):
		if (c as CanvasLayer).visible:
			(c as CanvasLayer).visible = false
			hidden_layers.append(c)
	var cam := Camera3D.new()
	cam.fov = 65.0
	cam.far = 40000.0
	main.add_child(cam)
	main.call("push_camera_claim", "water_quality_bench", {"camera_id": cam.get_instance_id()})
	var vp: RID = main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	var tag := str(main.get("latitude")).substr(0, 5).replace(".", "_")
	var views: Array = _views(loader, wn)
	var ok := not views.is_empty()
	if not ok:
		print("waterq FAIL: no stream and no water area on this world")
	var tier_imgs := {}
	for v_v in views:
		var v: Dictionary = v_v
		cam.global_position = v["from"]
		cam.look_at(v["to"])
		await _wait(60)
		var nodes: Array = []
		for n in [wn.get("_streams_root"), loader.get("_water_root")]:
			if n is Node3D and is_instance_valid(n) and (n as Node3D).visible:
				nodes.append(n)
		for n in nodes:
			(n as Node3D).visible = false
		var dry: Image = await _shot(main, "%s_%s_hidden" % [tag, v["name"]])
		for n in nodes:
			(n as Node3D).visible = true
		var ms := {"hidden": [], "0": [], "1": [], "2": [], "3": []}
		for _r in ROUNDS:
			for n in nodes:
				(n as Node3D).visible = false
			(ms["hidden"] as Array).append(await _gpu(vp))
			for n in nodes:
				(n as Node3D).visible = true
			for q in 4:
				main.call("set_water_quality", q)
				(ms[str(q)] as Array).append(await _gpu(vp))
		var base := _mean(ms["hidden"])
		var parts: Array = []
		for q in 4:
			parts.append("%s +%.2f" % [RenderProfile.water_quality_name(q), _mean(ms[str(q)]) - base])
		print("waterq %s %s: hidden %.2f ms, %s (GPU, mean of %d)" % [tag, v["name"], base, ", ".join(PackedStringArray(parts)), ROUNDS])
		for q in 4:
			main.call("set_water_quality", q)
			tier_imgs["%s_%d" % [v["name"], q]] = await _shot(main, "%s_%s_%d" % [tag, v["name"], q])
		var seen := _diff(dry, tier_imgs[v["name"] + "_1"])
		print("waterq %s %s: water on %.1f %% of the picture" % [tag, v["name"], seen])
		if v["name"] == "stream" and seen < 2.0:
			print("waterq %s: no stream in view, tiers not compared" % tag)
			tier_imgs.erase("stream_0")
	if tier_imgs.has("stream_0"):
		var d := _diff(tier_imgs["stream_0"], tier_imgs["stream_1"])
		print("waterq %s: Simple and Clear draw the stream differently (%.2f %% of pixels)" % ["PASS" if d > 0.5 else "FAIL", d])
		ok = ok and d > 0.5
	main.call("pop_camera_claim", "water_quality_bench")
	cam.queue_free()
	for c in hidden_layers:
		if is_instance_valid(c):
			(c as CanvasLayer).visible = true
	loader.call("set_vegetation_hidden_transient", false)
	if follow0:
		main.call("set_water_quality_follows_preset", true)
	else:
		main.call("set_water_quality", q0)
	return {"ok": ok}


## Share of pixels (%) that moved by more than 8 of 255.
static func _diff(a: Image, b: Image) -> float:
	var x := a.duplicate() as Image
	var y := b.duplicate() as Image
	x.resize(480, 270)
	y.resize(480, 270)
	var n := 0
	for j in 270:
		for i in 480:
			var p := x.get_pixel(i, j)
			var q := y.get_pixel(i, j)
			if absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b) > 24.0 / 255.0:
				n += 1
	return 100.0 * float(n) / (480.0 * 270.0)


## [{name, from, to}]: along the longest stream near the world's middle, and over the
## nearest mapped water area.
static func _views(loader: Node, wn: Node) -> Array:
	var out: Array = []
	var best_len := 0.0
	var best := ""
	for f in wn.call("features"):
		var prof: Dictionary = wn.call("profile", str(f["id"]))
		var s: PackedFloat32Array = prof.get("s", PackedFloat32Array())
		if not bool(f.get("covered", false)) and s.size() > 24 and s[s.size() - 1] > best_len:
			best_len = s[s.size() - 1]
			best = str(f["id"])
	if best != "":
		var prof2: Dictionary = wn.call("profile", best)
		var pts: PackedVector2Array = prof2["points"]
		var bed: PackedFloat32Array = prof2["bed"]
		var i := -1
		var near := INF
		for j in range(6, pts.size() - 12):
			var sf: Dictionary = wn.call("stream_surface_at", best, j)
			# A stretch whose water stands over the ground (a city stream can run under it).
			if bool(sf.get("wet", false)) and pts[j].length() < near 					and float(sf["level"]) > float(loader.call("ground_height_at", pts[j].x, pts[j].y)) - 0.02:
				near = pts[j].length()
				i = j
		if i >= 0:
			var dir := (pts[i + 8] - pts[i]).normalized()
			var e: Vector2 = pts[i] - dir * 5.0
			var a: Vector2 = pts[i] + dir * 12.0
			var ey := maxf(bed[i], float(loader.call("ground_height_at", e.x, e.y))) + 2.4
			out.append({"name": "stream", "from": Vector3(e.x, ey, e.y), "to": Vector3(a.x, bed[i], a.y)})
	# The nearest mapped area over 1500 m2, from its bank across the water.
	var near2 := INF
	var bank := Vector2.ZERO
	var ring := PackedVector2Array()
	for it in loader.get("_water_data"):
		var d: Dictionary = it
		if d.has("centerline") or BuildingBuilder.footprint_area_m2(d["points"]) < 1500.0:
			continue
		for p in (d["points"] as PackedVector2Array):
			if p.length() < near2:
				near2 = p.length()
				bank = p
				ring = d["points"]
	for r: float in [15.0, 30.0, 60.0, 8.0]:
		if ring.is_empty():
			break
		var dir2 := Vector2.ZERO
		for k in 16:
			var q := Vector2.from_angle(TAU * float(k) / 16.0)
			if Geometry2D.is_point_in_polygon(bank + q * r, ring):
				dir2 = q
				break
		if dir2 != Vector2.ZERO:
			var gy := float(loader.call("ground_height_at", bank.x, bank.y))
			var eye := bank - dir2 * 6.0
			var look := bank + dir2 * 40.0
			out.append({"name": "area", "from": Vector3(eye.x, gy + 4.0, eye.y), "to": Vector3(look.x, gy, look.y)})
			break
	return out
