extends RefCounted

## What a New England wood costs to stand in (GPU ms of the main view, several
## rounds): everything, then with the new trees, their far cards, the shrubs
## and ferns, or all vegetation hidden in turn.
##   tools\harness.ps1 -World walton -RunScript res://tools/bench/new_england_bench.gd -Timeout 1200

var _main: Node


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	var ld: Node = main.find_child("TerrainLoader", true, false)
	main.set("time_scale", 0.0)
	main.set("month", 6)
	main.set("day_time", 13.0)
	var p := (main.get_node("Player") as Node3D).global_position
	var c := Vector2(p.x, p.z) + Vector2(0.0, -150.0)
	var cam := Camera3D.new()
	main.add_child(cam)
	cam.far = 4000.0
	main.call("push_camera_claim", "ne_bench", {"camera_id": cam.get_instance_id()})
	_look(ld, cam, c)
	await _wait(120)
	print("nebench before planting: ", await _gpu())
	var mix := VegMix.preset("new_england")
	ld.call("set_paint_mix", mix)
	var n := int(ld.call("populate_vegetation", VegetationPaint.circle_polygon(c, 60.0, 40), {"mix": mix, "seed": 3, "density": 1.0}))
	# Until the far pictures are baked the wood is redrawn now and then.
	await _settle()
	print("nebench planted ", n)
	for round_i in 2:
		print("nebench round %d all %s" % [round_i, await _gpu()])
		for what: String in ["new trees near", "new trees far", "shrubs and ferns", "every plant"]:
			var hid := _hide(ld, what)
			await _wait(20)
			print("nebench   without %s (%d batches) %s" % [what, hid.size(), await _gpu()])
			for m: Variant in hid:
				if is_instance_valid(m):
					m.visible = true
			await _wait(10)
	main.call("pop_camera_claim", "ne_bench")
	return {"ok": true}


func _look(ld: Node, cam: Camera3D, c: Vector2) -> void:
	var y := float(ld.call("_ground_height_at", c.x, c.y))
	cam.global_position = Vector3(c.x, y + 1.7, c.y)
	cam.look_at(Vector3(c.x - 9.0, y + 2.5, c.y - 14.0))


func _hide(_ld: Node, what: String) -> Array:
	var out: Array = []
	for n in _main.get_tree().root.find_children("Bulk_*", "MultiMeshInstance3D", true, false):
		var mi := n as MultiMeshInstance3D
		if not mi.visible:
			continue
		var sp := str(mi.get_meta("veg_species", ""))
		var mine := sp in VegSpeciesCatalog.OWN_SIZE_TREES or sp == "beech"
		var far := mi.visibility_range_begin > 1.0
		var hit := what == "every plant"
		if what == "new trees near": hit = mine and not far
		if what == "new trees far": hit = mine and far
		if what == "shrubs and ferns": hit = sp in VegSpeciesCatalog.SHRUB_IDS or sp in VegSpeciesCatalog.UNDERSTORY_IDS
		if hit:
			mi.visible = false
			out.append(mi)
	return out


## Waits until the same batches have stood for 30 s (at most 8 minutes).
func _settle() -> void:
	var last := 0
	var still_since := Time.get_ticks_msec()
	var t0 := still_since
	var redraws := 0
	while Time.get_ticks_msec() - t0 < 480000:
		await _wait(5)
		var b := _main.get_tree().root.find_child("Bulk_*", true, false)
		var id := b.get_instance_id() if b != null else 0
		if id != last:
			redraws += 1
			last = id
			still_since = Time.get_ticks_msec()
		elif Time.get_ticks_msec() - still_since > 30000:
			break
	print("nebench settled after %d s, %d redraws" % [(Time.get_ticks_msec() - t0) / 1000, redraws])


func _wait(n: int) -> void:
	for i in n:
		await _main.get_tree().process_frame


func _gpu() -> String:
	var vp := _main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	await _wait(10)
	var g: Array[float] = []
	var f: Array[float] = []
	for i in 40:
		var t := Time.get_ticks_usec()
		await _main.get_tree().process_frame
		f.append(float(Time.get_ticks_usec() - t) / 1000.0)
		g.append(RenderingServer.viewport_get_measured_render_time_gpu(vp))
	g.sort()
	f.sort()
	return "gpu %.1f ms, frame %.1f ms, %d draws, %.2f M triangles" % [g[20], f[20],
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)) / 1e6]
