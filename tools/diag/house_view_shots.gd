extends RefCounted
## Pictures of a placed house from cameras given in its own frame (ModelRoot: x east,
## y up from its base, z south at yaw 0). RunScript, sandbox.
##   HVS_ID   prop id (default: the first parametric building with a plan)
##   HVS_CAMS "name:x,y,z>tx,ty,tz;name2:..."  eye > target
##   HVS_FOV  degrees (default 75), HVS_HOUR sim hour (default 12)
## Shots land in screenshots/<label>/<name>.png.

func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var dir := "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(dir)
	for _i in 30:
		await tree.process_frame
	var hour := OS.get_environment("HVS_HOUR")
	main.set("day_time", float(hour) if hour != "" else 12.0)
	main.set("time_scale", 0.0)
	for cl: Node in main.get_children():
		if cl is CanvasLayer:
			(cl as CanvasLayer).visible = false
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var id := OS.get_environment("HVS_ID")
	if id.is_empty():
		for rec: Dictionary in loader.call("placed_prop_records"):
			var bs: Variant = rec.get("building_spec", null)
			if bs is Dictionary and (bs as Dictionary).has("plan"):
				id = str(rec["id"])
				break
	var prop := PlacedPropRuntime.find_by_prop_id(main, id)
	if prop == null:
		print("hvs: no prop %s" % id)
		return {"ok": false}
	var root := prop.find_child("ModelRoot", true, false) as Node3D
	var inner := prop.find_child("Interior", true, false) as Node3D
	if inner != null:
		print("hvs: Interior at %s in the model frame" % str((root.global_transform.affine_inverse() * inner.global_transform).origin))
	var cam := Camera3D.new()
	var fov := OS.get_environment("HVS_FOV")
	cam.fov = float(fov) if fov != "" else 75.0
	cam.near = 0.05
	cam.far = 800.0
	(main as Node3D).add_child(cam)
	for part: String in OS.get_environment("HVS_CAMS").split(";", false):
		var nv := part.split(":")
		var et := nv[1].split(">")
		var e := et[0].split_floats(",")
		var t := et[1].split_floats(",")
		cam.global_position = root.global_transform * Vector3(e[0], e[1], e[2])
		var tgt := root.global_transform * Vector3(t[0], t[1], t[2])
		var up := Vector3.UP if absf((tgt - cam.global_position).normalized().y) < 0.98 else Vector3.FORWARD
		cam.look_at(tgt, up)
		cam.make_current()
		for _i in 25:
			await tree.process_frame
		await RenderingServer.frame_post_draw
		vp.get_texture().get_image().save_png("%s/%s.png" % [dir, nv[0]])
		print("hvs: shot %s" % nv[0])
	cam.clear_current()
	cam.queue_free()
	return {"ok": true}
