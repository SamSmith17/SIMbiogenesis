extends RefCounted

## F-023 houses that read as houses, on a real world (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/street_houses_check.gd -Label street_houses
## Finds the densest block of mapped houses, then:
##   - the merged mesh carries the window channel (CUSTOM0) and a glow
##     MultiMesh with about the lit share of the houses;
##   - untagged houses stand at storey height (most under 7.5 m to the ridge);
##   - shots from the street and from the air, by day and at night;
##   - the house style switched to Adobe and Cottage through the loader (the
##     mesh rebuilds, the style is saved), shot again, and put back;
##   - GPU ms of the street at night with the windows on and off.
## Shots under screenshots\street_houses\.

var _fails: Array = []
var _dir := "user://screenshots/street_houses"


func _ok(cond: bool, what: String) -> void:
	print("street-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var loader: Node = main.get_node_or_null("TerrainLoader")
	_ok(loader != null, "TerrainLoader is up")
	if loader == null:
		return {"ok": false, "failures": _fails}
	main.set("time_scale", 0.0)
	var ui := main.get_node_or_null("UILayer")
	if ui is CanvasLayer:
		(ui as CanvasLayer).visible = false
	var player := main.get_node_or_null("Player") as Node3D
	if player != null:
		player.process_mode = Node.PROCESS_MODE_DISABLED
	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.fov = 60.0
	main.add_child(cam)
	main.call("push_camera_claim", "street_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})

	var block := _densest_block(loader)
	_ok(int(block.get("n", 0)) >= 4, "found a block of houses (%d in it)" % int(block.get("n", 0)))
	var c: Vector2 = block.get("c", Vector2.ZERO)
	_check_mesh(loader)

	for hour in [14.0, 22.5]:
		main.set("day_time", hour)
		var tag := "day" if hour < 20.0 else "night"
		await _street_shot(tree, main, cam, c, "%s_street" % tag)
		await _air_shot(tree, main, cam, c, "%s_air" % tag)

	# Windows on vs off at night, the street view.
	main.set("day_time", 22.5)
	_aim_street(main, cam, c)
	var mat := _wall_material(loader)
	var on_ms := await _gpu_ms(tree, main)
	if mat != null:
		mat.set_shader_parameter("window_strength", 0.0)
	var off_ms := await _gpu_ms(tree, main)
	if mat != null:
		mat.set_shader_parameter("window_strength", 1.0)
	print("street-check: GPU at night, windows on %.2f ms, off %.2f ms" % [on_ms, off_ms])
	_ok(on_ms - off_ms < 1.5, "the shader windows cost under 1.5 ms (%.2f)" % (on_ms - off_ms))

	var before := str(loader.call("get_street_style"))
	var styles := ["adobe", "cottage"]
	var only := OS.get_environment("SHC_STYLES")
	if only != "":
		styles = Array(only.split(","))
	for sid in styles:
		_ok(bool(loader.call("set_street_style", sid)), "house style %s applied" % sid)
		_ok(str(loader.call("get_street_style")) == sid, "loader reads %s back" % sid)
		await tree.process_frame
		_check_mesh(loader)
		main.set("day_time", 14.0)
		await _street_shot(tree, main, cam, c, "style_%s_day" % sid)
		await _close_shot(tree, main, cam, loader, c, "style_%s_close" % sid)
		if OS.get_environment("SHC_NIGHT") != "0":
			main.set("day_time", 22.5)
			await _street_shot(tree, main, cam, c, "style_%s_night" % sid)
	loader.call("set_street_style", before)
	_ok(str(loader.call("get_street_style")) == before, "style put back to %s" % before)

	main.call("pop_camera_claim", "street_check")
	cam.queue_free()
	if ui is CanvasLayer:
		(ui as CanvasLayer).visible = true
	return {"ok": _fails.is_empty(), "failures": _fails}


func _check_mesh(loader: Node) -> void:
	var root: Node = loader.get("_buildings_root")
	_ok(root != null and is_instance_valid(root), "the merged building mesh exists")
	if root == null or not is_instance_valid(root):
		return
	var blocks := BuildingBuilder.block_meshes(root)
	_ok(not blocks.is_empty(), "the street is merged in blocks (%d)" % blocks.size())
	var mi: MeshInstance3D = blocks[0] if not blocks.is_empty() else null
	var cust: Variant = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_CUSTOM0] if mi != null else null
	_ok(cust is PackedFloat32Array and (cust as PackedFloat32Array).size() > 0, "walls carry the window channel")
	var glow := root.get_node_or_null("BuildingGlow") as MultiMeshInstance3D
	_ok(glow != null and int(glow.get_meta("glow_count", 0)) > 0,
		"night light chips (%d)" % (int(glow.get_meta("glow_count", 0)) if glow != null else 0))
	if mi != null:
		var n_roof := 0
		for b in blocks:
			n_roof += (b.mesh as ArrayMesh).surface_get_array_len(1)
		print("street-check: roof verts %d, glow %s" % [n_roof,
			str(glow.get_meta("glow_count", 0)) if glow != null else "none"])


func _wall_material(loader: Node) -> ShaderMaterial:
	var root: Node = loader.get("_buildings_root")
	if root == null or not is_instance_valid(root):
		return null
	var blocks := BuildingBuilder.block_meshes(root)
	return blocks[0].get_surface_override_material(0) as ShaderMaterial if not blocks.is_empty() else null


## The 150 m cell with the most untagged houses; reports their ridge heights.
func _densest_block(loader: Node) -> Dictionary:
	var data: Array = loader.get("_buildings_data")
	var cells := {}
	var low := 0
	var n_h := 0
	for d in data:
		if not (d is Dictionary):
			continue
		var tags: Dictionary = (d as Dictionary).get("tags", {})
		var pts: Variant = (d as Dictionary).get("points", null)
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		if BuildingBuilder.height_is_tagged(tags):
			continue
		if BuildingBuilder.auto_storeys(tags, pts) <= 0:
			continue
		var p := BuildingBuilder.resolve_building_params(d, {})
		n_h += 1
		if float(p["height_m"]) < 7.5:
			low += 1
		var cc := Vector2.ZERO
		for q in (pts as PackedVector2Array):
			cc += q
		cc /= float((pts as PackedVector2Array).size())
		if cc.length() > 1400.0:
			continue
		var key := Vector2i(floori(cc.x / 150.0), floori(cc.y / 150.0))
		var e: Array = cells.get(key, [0, Vector2.ZERO])
		cells[key] = [int(e[0]) + 1, (e[1] as Vector2) + cc]
	if n_h > 0:
		_ok(float(low) / float(n_h) > 0.6,
			"most untagged houses under 7.5 m to the ridge (%d of %d)" % [low, n_h])
	var best := {}
	for k in cells:
		var e: Array = cells[k]
		if best.is_empty() or int(e[0]) > int(best["n"]):
			best = {"n": int(e[0]), "c": (e[1] as Vector2) / float(e[0])}
	return best


func _aim_street(main: Node, cam: Camera3D, c: Vector2) -> void:
	var gy := TerrainSurfaceQuery.ground_height_at(main, c.x, c.y)
	var from := Vector2(c.x + 32.0, c.y + 22.0)
	var fy := TerrainSurfaceQuery.ground_height_at(main, from.x, from.y)
	cam.global_position = Vector3(from.x, fy + 1.7, from.y)
	cam.look_at(Vector3(c.x, gy + 3.0, c.y), Vector3.UP)


func _street_shot(tree: SceneTree, main: Node, cam: Camera3D, c: Vector2, name: String) -> void:
	_aim_street(main, cam, c)
	await tree.create_timer(2.5).timeout
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


## 11 m from the nearest house to the block centre, looking at its long wall.
func _close_shot(tree: SceneTree, main: Node, cam: Camera3D, loader: Node, c: Vector2, name: String) -> void:
	var data: Array = loader.get("_buildings_data")
	var best := PackedVector2Array()
	var bd := INF
	for d in data:
		if not (d is Dictionary):
			continue
		var pts: Variant = (d as Dictionary).get("points", null)
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 4:
			continue
		var cc := Vector2.ZERO
		for q in (pts as PackedVector2Array):
			cc += q
		cc /= float((pts as PackedVector2Array).size())
		var area := BuildingBuilder.footprint_area_m2(pts)
		if area < 60.0 or area > 300.0:
			continue
		if cc.distance_to(c) < bd:
			bd = cc.distance_to(c)
			best = pts
	if best.is_empty():
		return
	var n := best.size()
	# The longest wall facing the sun side (+Z is south here), so the shot is lit.
	var cc0 := Vector2.ZERO
	for q in best:
		cc0 += q
	cc0 /= float(n)
	var li := -1
	var bl := -1.0
	for i in n:
		var m := (best[i] + best[(i + 1) % n]) * 0.5
		var ln := best[i].distance_to(best[(i + 1) % n])
		if (m - cc0).y > 0.0 and ln > bl:
			bl = ln
			li = i
	if li < 0:
		li = 0
	var a: Vector2 = best[li]
	var b: Vector2 = best[(li + 1) % n]
	var cc2 := Vector2.ZERO
	for q in best:
		cc2 += q
	cc2 /= float(n)
	var mid := (a + b) * 0.5
	var out := (mid - cc2).normalized()
	var at := mid + out * 11.0 + (b - a).normalized() * 3.0
	var gy := TerrainSurfaceQuery.ground_height_at(main, mid.x, mid.y)
	cam.global_position = Vector3(at.x, TerrainSurfaceQuery.ground_height_at(main, at.x, at.y) + 1.7, at.y)
	cam.look_at(Vector3(mid.x, gy + 2.8, mid.y), Vector3.UP)
	await tree.create_timer(2.0).timeout
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _air_shot(tree: SceneTree, main: Node, cam: Camera3D, c: Vector2, name: String) -> void:
	var gy := TerrainSurfaceQuery.ground_height_at(main, c.x, c.y)
	cam.global_position = Vector3(c.x + 260.0, gy + 140.0, c.y + 180.0)
	cam.look_at(Vector3(c.x, gy, c.y), Vector3.UP)
	await tree.create_timer(2.5).timeout
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _gpu_ms(tree: SceneTree, main: Node) -> float:
	var vp := main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	await tree.create_timer(1.0).timeout
	var sum := 0.0
	for i in 90:
		await tree.process_frame
		sum += RenderingServer.viewport_get_measured_render_time_gpu(vp)
	return sum / 90.0
