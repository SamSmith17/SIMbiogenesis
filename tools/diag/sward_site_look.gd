extends RefCounted

## The grass of a world AS SAVED, photographed (sandbox, windowed; not a check):
##   tools\harness.ps1 -World <world> -RunScript res://tools/diag/sward_site_look.gd -Label sward_site -Timeout 600
## Shots from the player's own saved view, lower, looking down, and 6 / 20 m
## up, on the dates in SSL_DATES ("6-20,9-5" by default) at 13:00, under
## user://screenshots/sward_site/<tag>_<date>_<view>.png (SSL_TAG).
## Prints the grass state, the blade counts and the GPU cost at the eye view.


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _shot(main: Node, name: String) -> void:
	var img := main.get_viewport().get_texture().get_image()
	if img == null:
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://screenshots/sward_site"))
	img.save_png("user://screenshots/sward_site/%s.png" % name)


func _gpu_ms(tree: SceneTree, rid: RID, frames: int) -> float:
	var v: Array = []
	for i in frames:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader := main.find_child("TerrainLoader", true, false)
	if loader == null:
		return {"ok": false, "error": "no TerrainLoader"}
	var sw: Node = loader.call("sward")
	if sw == null:
		return {"ok": false, "error": "no grass runtime"}
	var tag := OS.get_environment("SSL_TAG")
	if tag.is_empty():
		tag = "now"
	var dates := OS.get_environment("SSL_DATES")
	if dates.is_empty():
		dates = "6-20,9-5"
	var src: Camera3D = main.get_viewport().get_camera_3d()
	var eye := src.global_transform
	var cam := Camera3D.new()
	cam.fov = src.fov
	cam.far = src.far
	cam.near = src.near
	main.add_child(cam)
	cam.global_transform = eye
	main.call("push_camera_claim", "sward_site_look", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	# The HUD off for the pictures.
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var fwd := -eye.basis.z
	var flat := Vector3(fwd.x, 0.0, fwd.z).normalized()
	var gy := float(loader.call("ground_height_at", eye.origin.x, eye.origin.z))
	var views := {
		"eye": [eye.origin, eye.origin + fwd * 10.0],
		"level": [Vector3(eye.origin.x, gy + 1.7, eye.origin.z), Vector3(eye.origin.x, gy + 1.2, eye.origin.z) + flat * 12.0],
		"down": [Vector3(eye.origin.x, gy + 1.7, eye.origin.z), Vector3(eye.origin.x, gy, eye.origin.z) + flat * 4.0],
		"low": [Vector3(eye.origin.x, gy + 0.45, eye.origin.z), Vector3(eye.origin.x, gy + 0.35, eye.origin.z) + flat * 6.0],
		"up6": [Vector3(eye.origin.x, gy + 6.0, eye.origin.z) - flat * 4.0, Vector3(eye.origin.x, gy, eye.origin.z) + flat * 14.0],
		"up20": [Vector3(eye.origin.x, gy + 20.0, eye.origin.z) - flat * 10.0, Vector3(eye.origin.x, gy, eye.origin.z) + flat * 25.0],
	}
	# The first mapped grass area (a field): from its edge, inside it, over it.
	var areas: Array = loader.call("sward_areas") if loader.has_method("sward_areas") else []
	if not areas.is_empty():
		var poly: PackedVector2Array = (areas[0] as Dictionary)["poly"]
		var cen := Vector2.ZERO
		for q in poly:
			cen += q
		cen /= float(poly.size())
		var e2 := Vector2(eye.origin.x, eye.origin.z)
		var near := poly[0]
		for q in poly:
			if q.distance_to(e2) < near.distance_to(e2):
				near = q
		var dir := (cen - near).normalized()
		var p_edge := near - dir * 5.0
		var p_in := near + dir * 22.0
		var y_e := float(loader.call("ground_height_at", p_edge.x, p_edge.y))
		var y_i := float(loader.call("ground_height_at", p_in.x, p_in.y))
		var y_c := float(loader.call("ground_height_at", cen.x, cen.y))
		views["field_edge"] = [Vector3(p_edge.x, y_e + 1.7, p_edge.y), Vector3(cen.x, y_c + 0.5, cen.y)]
		views["field_in"] = [Vector3(p_in.x, y_i + 1.7, p_in.y), Vector3(cen.x, y_c + 0.8, cen.y)]
		views["field_up"] = [Vector3(p_edge.x, y_e + 9.0, p_edge.y), Vector3(p_in.x, y_i, p_in.y)]
	var only := OS.get_environment("SSL_VIEWS")
	main.set("time_scale", 0.0)
	for ds in dates.split(","):
		var md := ds.split("-")
		if md.size() != 2:
			continue
		main.set("month", int(md[0]))
		main.set("day", int(md[1]))
		main.set("day_time", 13.0)
		await _secs(tree, 2.5)
		var st: Dictionary = sw.call("state") if sw.has_method("state") else {}
		print("sward-site %s: %s" % [ds, str(st)])
		for vn in views:
			if not only.is_empty() and not (vn in only.split(",")):
				continue
			var a: Vector3 = views[vn][0]
			var b: Vector3 = views[vn][1]
			cam.global_transform = Transform3D(Basis.looking_at(b - a, Vector3.UP), a)
			await _secs(tree, 2.2)
			_shot(main, "%s_%s_%s" % [tag, ds, vn])
	# Cost at the eye view.
	cam.global_transform = eye
	await _secs(tree, 2.0)
	var rid := main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var on_v: Array = []
	var off_v: Array = []
	for k in 4:
		sw.set("visible", true)
		await _secs(tree, 0.3)
		on_v.append(await _gpu_ms(tree, rid, 40))
		sw.set("visible", false)
		await _secs(tree, 0.3)
		off_v.append(await _gpu_ms(tree, rid, 40))
	sw.set("visible", true)
	on_v.sort()
	off_v.sort()
	print("sward-site GPU eye: on %.2f ms, off %.2f ms, cost %.2f ms" % [float(on_v[2]), float(off_v[2]), float(on_v[2]) - float(off_v[2])])
	if sw.has_method("stats"):
		print("sward-site stats: %s" % str(sw.call("stats")))
	for n in hidden:
		(n as CanvasLayer).visible = true
	main.call("pop_camera_claim", "sward_site_look")
	cam.queue_free()
	return {"ok": true}
