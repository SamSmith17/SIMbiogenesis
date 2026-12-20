extends RefCounted

## What merging the map's houses per 400 m block (BuildingBuilder.BLOCK_M) saves
## against one mesh for the whole map. The "one" side is joined here out of the
## blocks, so both sides are the same triangles and the same two materials, taken
## turn about from the same views. Also: the same picture both ways, the time a
## street rebuild takes, and the cable aim on a house wall.
##   tools\harness.ps1 -World berlin -RunScript res://tools/bench/street_blocks_bench.gd -Label street_blocks -Timeout 1500 -UserArgs @("--window-size=1920x1080")
## Env: SBB_ROUNDS (default 6). Pictures under screenshots\street_blocks\<world>\.

const SETTLE_FRAMES := 25
const SAMPLE_FRAMES := 60

var _main: Node
var _tree: SceneTree
var _loader: Node
var _cam: Camera3D
var _dir := ""
var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("streetblocks %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(n: int) -> void:
	for i in n:
		await _tree.process_frame


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	_loader = main.get_node_or_null("TerrainLoader")
	_dir = "user://screenshots/street_blocks/%s" % WorldPaths.active_world_id()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	main.set("time_scale", 0.0)
	main.set("month", 6)
	main.set("day", 21)
	main.set("day_time", 15.0)
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	for n in main.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	var player := main.get_node_or_null("Player") as Node3D
	if player != null:
		player.process_mode = Node.PROCESS_MODE_DISABLED
	_cam = Camera3D.new()
	_cam.far = 6000.0
	_cam.fov = 60.0
	main.add_child(_cam)
	main.call("push_camera_claim", "street_blocks", {"camera_id": _cam.get_instance_id(), "hide_player_mesh": true})
	var sky := main.get_node_or_null("CloudSky")
	if sky != null and sky.has_method("force_clear"):
		sky.call("force_clear")
	_loader.call("set_vegetation_hidden_transient", true)
	await _wait(300)
	var wn: Node = _loader.call("water_network") if _loader.has_method("water_network") else null
	var t0 := Time.get_ticks_msec()
	while wn != null and (bool(wn.call("is_busy")) or bool(wn.call("drainage_busy"))) and Time.get_ticks_msec() - t0 < 120000:
		await _tree.process_frame
	await _wait(60)

	var ms: Array = []
	for i in 3:
		var t := Time.get_ticks_usec()
		_loader.call("_attach_buildings")
		ms.append(snappedf(float(Time.get_ticks_usec() - t) / 1000.0, 1.0))
		await _wait(10)
	ms.sort()
	var root := _loader.get("_buildings_root") as Node3D
	var blocks := BuildingBuilder.block_meshes(root)
	_ok(not blocks.is_empty(), "the street is in blocks (%d)" % blocks.size())
	if blocks.is_empty():
		return {"ok": false, "failures": _fails}
	print("streetblocks: %d blocks, rebuild %s ms, median %.0f" % [blocks.size(), str(ms), ms[1]])
	var one := _join(blocks)
	root.add_child(one)
	var vp := main.get_viewport()
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	print("streetblocks: window %s, 3D scale %.2f, quality %s, shadows %s" % [str(vp.get_visible_rect().size),
		vp.scaling_3d_scale, str(main.get("graphics_quality")), str(blocks[0].cast_shadow)])

	var c := _densest()
	var g := _ground(c)
	var views := {
		"street": [Vector3(c.x - 45.0, _ground(c + Vector2(-45, -30)) + 6.0, c.y - 30.0), Vector3(c.x, g + 3.0, c.y)],
		"air": [Vector3(c.x - 90.0, g + 110.0, c.y - 90.0), Vector3(c.x, g, c.y)],
		"wide": [Vector3(c.x - 500.0, g + 350.0, c.y - 500.0), Vector3(c.x + 200.0, g, c.y + 200.0)],
		"out": [Vector3(c.x, g + 60.0, c.y), Vector3(c.x * 3.0 + 400.0, g, c.y * 3.0 + 400.0)],
	}
	var rounds := maxi(int(OS.get_environment("SBB_ROUNDS")), 6)
	for vname: String in views:
		_cam.global_position = views[vname][0]
		_cam.look_at(views[vname][1], Vector3.UP)
		await _wait(60)
		var pics: Array = []
		for use_one in [true, false, true]:
			_use(blocks, one, use_one)
			await _wait(50)
			pics.append(await _grab())
			pics.back().save_png("%s/%s_%s.png" % [_dir, vname, "one" if use_one else "blocks"])
		var noise := _diff(pics[0], pics[2])
		var d := _diff(pics[0], pics[1])
		var r := {true: [[], [], []], false: [[], [], []]}
		for i in rounds:
			for use_one in ([true, false] if i % 2 == 0 else [false, true]):
				_use(blocks, one, use_one)
				var s := await _sample(vp)
				for k in 3:
					r[use_one][k].append(s[k])
		var line := "streetblocks %s:" % vname
		for use_one in [true, false]:
			line += " %s GPU %.2f CPU %.2f draws %d |" % ["one" if use_one else "blocks", _med(r[use_one][0]), _med(r[use_one][1]), int(_med(r[use_one][2]))]
		print("%s GPU saved %.2f ms | picture differs %.2f/255, %.3f %% over 20 (same setup twice: %.2f, %.3f %%)" % [line,
			_med(r[true][0]) - _med(r[false][0]), d.x, d.y, noise.x, noise.y])
		_ok(d.x < noise.x + 0.6 and d.y < noise.y + 0.1, "%s: the same picture" % vname)
		_ok(_med(r[false][0]) < _med(r[true][0]) + 0.5, "%s: blocks cost no more GPU" % vname)
	_use(blocks, one, false)
	one.free()
	_aim_check(blocks)
	_loader.call("set_vegetation_hidden_transient", false)
	main.call("pop_camera_claim", "street_blocks")
	_cam.queue_free()
	return {"ok": _fails.is_empty(), "failures": _fails}


func _use(blocks: Array[MeshInstance3D], one: MeshInstance3D, use_one: bool) -> void:
	one.visible = use_one
	for b in blocks:
		b.visible = not use_one


func _join(blocks: Array[MeshInstance3D]) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	for s in 2:
		var v := PackedVector3Array()
		var n := PackedVector3Array()
		var col := PackedColorArray()
		var uv := PackedVector2Array()
		var uv2 := PackedVector2Array()
		var cust := PackedFloat32Array()
		for b in blocks:
			var a := b.mesh.surface_get_arrays(s)
			v.append_array(a[Mesh.ARRAY_VERTEX])
			n.append_array(a[Mesh.ARRAY_NORMAL])
			col.append_array(a[Mesh.ARRAY_COLOR])
			uv.append_array(a[Mesh.ARRAY_TEX_UV])
			uv2.append_array(a[Mesh.ARRAY_TEX_UV2])
			if s == 0:
				cust.append_array(a[Mesh.ARRAY_CUSTOM0])
		var arr: Array = []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_NORMAL] = n
		arr[Mesh.ARRAY_COLOR] = col
		arr[Mesh.ARRAY_TEX_UV] = uv
		arr[Mesh.ARRAY_TEX_UV2] = uv2
		var fmt := 0
		if s == 0:
			arr[Mesh.ARRAY_CUSTOM0] = cust
			fmt = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, fmt)
	var mi := MeshInstance3D.new()
	mi.name = "Joined"
	mi.mesh = mesh
	mi.cast_shadow = blocks[0].cast_shadow
	for s in 2:
		mi.set_surface_override_material(s, blocks[0].get_surface_override_material(s))
	mi.visible = false
	return mi


func _grab() -> Image:
	await RenderingServer.frame_post_draw
	var img := _main.get_viewport().get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	return img


## (mean difference, % of pixels more than 20 off) over every fourth pixel.
func _diff(a: Image, b: Image) -> Vector2:
	var da := a.get_data()
	var db := b.get_data()
	var sum := 0.0
	var big := 0
	var n := 0
	for i in range(0, mini(da.size(), db.size()) - 2, 12):
		var d := maxi(absi(da[i] - db[i]), maxi(absi(da[i + 1] - db[i + 1]), absi(da[i + 2] - db[i + 2])))
		sum += d
		big += int(d > 20)
		n += 1
	return Vector2(sum / maxf(n, 1.0), 100.0 * float(big) / maxf(n, 1.0))


func _sample(vp: Viewport) -> Array:
	await _wait(SETTLE_FRAMES)
	var gpu: Array = []
	var cpu: Array = []
	for i in SAMPLE_FRAMES:
		await _tree.process_frame
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()))
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(vp.get_viewport_rid()))
	return [_med(gpu), _med(cpu), float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))]


func _med(a: Array) -> float:
	var b := a.duplicate()
	b.sort()
	return float(b[b.size() / 2])


func _ground(p: Vector2) -> float:
	return TerrainSurfaceQuery.ground_height_at(_main, p.x, p.y)


func _densest() -> Vector2:
	var cells := {}
	for d in (_loader.get("_buildings_data") as Array):
		var pts: Variant = (d as Dictionary).get("points", null)
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).is_empty():
			continue
		var p: Vector2 = (pts as PackedVector2Array)[0]
		if p.length() > 1100.0:
			continue
		var k := Vector2i(floori(p.x / 150.0), floori(p.y / 150.0))
		var e: Array = cells.get(k, [0, Vector2.ZERO])
		cells[k] = [e[0] + 1, e[1] + p]
	var best := [0, Vector2.ZERO]
	for k in cells:
		if cells[k][0] > best[0]:
			best = cells[k]
	return best[1] / maxf(float(best[0]), 1.0)


## A wall of the street is hit where it stands. Ten walls: a level ray from 12 m
## out; what is in front of one is not this check's business, so a ray another
## collider stops first is passed over.
func _aim_check(blocks: Array[MeshInstance3D]) -> void:
	var tried := 0
	var good := 0
	var times: Array = []
	for b in blocks:
		if tried >= 10:
			break
		var a := b.mesh.surface_get_arrays(0)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var nn: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
		for i in range(0, v.size() - 2, 3):
			var n := nn[i]
			var area := (v[i + 1] - v[i]).cross(v[i + 2] - v[i]).length() * 0.5
			if absf(n.y) > 0.1 or area < 12.0:
				continue
			var mid := (v[i] + v[i + 1] + v[i + 2]) / 3.0
			ConduitSurfaceAim.clear_caches()
			var t := Time.get_ticks_usec()
			var h := ConduitSurfaceAim.pick_ray(_main, mid + n * 12.0, -n)
			times.append(float(Time.get_ticks_usec() - t) / 1000.0)
			if str(h.get("source", "")) == "physics":
				continue
			tried += 1
			# A nearer wall may stand between; never further than the wall asked for.
			if str(h.get("source", "")) == "mesh" and float(h.get("distance", INF)) < 12.05:
				good += 1
			break
	print("streetblocks: aim ms, each block's first ray: %s" % str(times.map(func(x: float) -> float: return snappedf(x, 0.1))))
	ConduitSurfaceAim.clear_caches()
	_ok(tried > 0 and good == tried, "aiming at a house wall lands on it (%d of %d)" % [good, tried])
