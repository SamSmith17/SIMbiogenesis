extends RefCounted

## Stills of a video's opening zoom without encoding one (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/diag/clim_zoom_frames_probe.gd -Label clim_zoom_frames -Timeout 1200
## PNGs under screenshots\clim_zoom_frames\. env: CZF_T = moments of the zoom,
## 0..1, CZF_W / CZF_H, CZF_HOUR, CZF_HIDE = "0.55" shoots that moment once more
## with each child of Terrain hidden and prints how much the picture changed.


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	for _i in 30:
		await tree.process_frame
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var out := ProjectSettings.globalize_path("user://screenshots/clim_zoom_frames").replace("\\", "/")
	DirAccess.make_dir_recursive_absolute(out)
	main.call("push_clock_claim", "clim_zoom_probe", {"time_scale": 0.0})
	main.call("set_absolute_hours", floorf(float(main.call("get_absolute_hours")) / 24.0) * 24.0 + float(_env("CZF_HOUR", "10")))
	for _i in 30:
		await tree.process_frame
	var rig := ClimelapseCameraRig.snapshot_from_tree(tree)
	var size := Vector2i(int(_env("CZF_W", "1280")), int(_env("CZF_H", "720")))
	var stage := ClimelapseZoomStage.new()
	loader.add_child(stage)
	var opts := ClimelapseExportOptions.normalize({"zoom_in": true, "width": size.x, "height": size.y})
	stage.set_clock(main, opts, float(main.call("get_absolute_hours")))
	if not stage.setup(main, loader, rig, {"xform": rig.global_xform, "fov": rig.fov}, size, opts):
		return {"ok": false}
	print("clim-zoom-frames: %d far tree batches reach out" % stage.far_tree_batches())
	var ends := {}
	for n in main.get_node("Terrain/Vegetation").find_children("*", "MultiMeshInstance3D", true, false):
		var k := "%d..%d" % [int((n as GeometryInstance3D).visibility_range_begin), int((n as GeometryInstance3D).visibility_range_end)]
		ends[k] = int(ends.get(k, 0)) + 1
	print("clim-zoom-frames: tree bands ", ends, " far tier ", loader.call("_impostor_reach_m"), " way in ", stage.get("_approach"))
	var t0 := Time.get_ticks_msec()
	while stage.ground_loading() and Time.get_ticks_msec() - t0 < 900000:
		await tree.process_frame
	print("clim-zoom-frames: ground photos after %.1f s" % (float(Time.get_ticks_msec() - t0) / 1000.0))
	for part in _env("CZF_T", "0.36,0.42,0.47,0.5,0.53,0.56,0.6,0.64,0.66,0.68,0.72,0.76,0.8,0.84,0.88,0.94").split(","):
		var t := float(part)
		var img: Image = await _shoot(tree, stage, t, 24)
		img.save_png(out.path_join("t_%03d.png" % int(round(t * 1000.0))))
		print("clim-zoom-frames: t %.3f, %.0f m to go" % [t, stage.distance_m()])
	var hide_t := _env("CZF_HIDE", "")
	if not hide_t.is_empty():
		var base: Image = await _shoot(tree, stage, float(hide_t), 30)
		base.save_png(out.path_join("hide_base.png"))
		for c in main.get_node("Terrain").get_children():
			if not (c is Node3D) or not (c as Node3D).visible:
				continue
			(c as Node3D).visible = false
			var img: Image = await _shoot(tree, stage, float(hide_t), 10)
			(c as Node3D).visible = true
			var d := _bright_lost(base, img)
			print("clim-zoom-frames: without %s, %d bright pixels go" % [c.name, d])
			if d > 60:
				img.save_png(out.path_join("hide_%s.png" % str(c.name).validate_filename()))
	stage.end()
	stage.queue_free()
	main.call("pop_clock_claim", "clim_zoom_probe")
	await tree.process_frame
	return {"ok": true}


func _shoot(tree: SceneTree, stage: ClimelapseZoomStage, t: float, warm: int) -> Image:
	stage.pose(t)
	await tree.process_frame
	var t0 := Time.get_ticks_msec()
	while not stage.settled() and Time.get_ticks_msec() - t0 < 60000:
		await tree.process_frame
	for _i in warm:
		await tree.process_frame
	await RenderingServer.frame_post_draw
	return stage.texture().get_image()


## Pixels much brighter in `a` than in `b`.
static func _bright_lost(a: Image, b: Image) -> int:
	var n := 0
	for y in range(0, a.get_height(), 2):
		for x in range(0, a.get_width(), 2):
			if a.get_pixel(x, y).get_luminance() - b.get_pixel(x, y).get_luminance() > 0.12:
				n += 1
	return n


static func _env(k: String, d: String) -> String:
	var v := OS.get_environment(k)
	return d if v.is_empty() else v
