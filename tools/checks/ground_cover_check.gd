extends RefCounted

## Ground detail near the camera (grass ground + painted covers, drawn by the
## terrain shader) on a REAL world (sandbox, windowed):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/ground_cover_check.gd -Label ground_cover -Timeout 900
## Paints a round lawn and a kidney-shaped meadow on open ground (in memory),
## lays every cover kind in a row, a diagonal asphalt path and a round gravel
## pad, then:
##   - the terrain and sheet shaders compile;
##   - the masks hold the covers, the window is on, erase and undo work;
##   - the Ground tool lays a cover with three REAL clicks (a turned rectangle);
##   - shots from eye height, low at the edges, close over each cover, and from
##     8 / 15 / 25 / 40 / 70 m up;
##   - from 70 m up the picture with the ground detail is the photo (the same
##     pixels as with it off); at eye height it is not;
##   - GPU ms with the ground detail on and off, alternated.
## Prints one `ground-cover` line per assertion. Shots under
## user://screenshots/ground_cover/.

const HarnessInputScript := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("ground-cover %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _grab(main: Node) -> Image:
	return main.get_viewport().get_texture().get_image()


func _shot(main: Node, name: String) -> Image:
	var img := _grab(main)
	if img == null:
		return null
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://screenshots/ground_cover"))
	img.save_png("user://screenshots/ground_cover/%s.png" % name)
	return img


func _place(cam: Camera3D, from: Vector3, to: Vector3) -> void:
	var up := Vector3.UP
	if absf((to - from).normalized().dot(Vector3.UP)) > 0.98:
		up = Vector3(0, 0, -1)
	cam.global_transform = Transform3D(Basis.looking_at(to - from, up), from)


## Mean absolute difference of two pictures, 0..255, over a coarse grid.
func _diff(a: Image, b: Image) -> float:
	if a == null or b == null or a.get_size() != b.get_size():
		return 255.0
	var sum := 0.0
	var n := 0
	for y in range(8, a.get_height() - 8, 6):
		for x in range(8, a.get_width() - 8, 6):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			sum += (absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b)) / 3.0
			n += 1
	return sum / float(maxi(n, 1)) * 255.0


func _gpu_ms(tree: SceneTree, rid: RID, frames: int) -> float:
	var v: Array = []
	for i in frames:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


func _open_spot(loader: Node, p: Vector3) -> Vector2:
	var best := Vector2(p.x, p.z)
	var best_score := 1e9
	for iz in range(-6, 7):
		for ix in range(-6, 7):
			var x := p.x + float(ix) * 40.0
			var z := p.z + float(iz) * 40.0
			var trees := int(loader.call("forest_trees_within", x, z, 55.0))
			var y0 := float(loader.call("ground_height_at", x, z))
			var slope := absf(float(loader.call("ground_height_at", x + 30.0, z)) - y0) \
				+ absf(float(loader.call("ground_height_at", x, z + 30.0)) - y0)
			var score := float(trees) * 6.0 + slope * 4.0 + Vector2(ix, iz).length()
			if score < best_score:
				best_score = score
				best = Vector2(x, z)
	return best


## Grass records on a hex grid wherever `inside` says so.
func _paint_shape(layer: Object, species: String, box: Rect2, step: float, inside: Callable) -> int:
	var bulk: Dictionary = layer.get("bulk")
	if not (bulk.get(species) is Array):
		bulk[species] = []
	var arr: Array = bulk[species]
	var n := 0
	var row := 0
	var z := box.position.y
	while z <= box.end.y:
		var x := box.position.x + (step * 0.5 if row % 2 == 1 else 0.0)
		while x <= box.end.x:
			if bool(inside.call(Vector2(x, z))):
				arr.append({"x": x, "z": z, "yaw": 0.0, "scale": 1.0})
				n += 1
			x += step
		z += step * 0.866
		row += 1
	return n


func _rect(c: Vector2, half: Vector2, deg: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var a := deg_to_rad(deg)
	for q in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		out.append(c + (q * half).rotated(a))
	return out


func _circle(c: Vector2, r: float, n: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n:
		out.append(c + Vector2.from_angle(TAU * float(i) / float(n)) * r)
	return out


func _settle(tree: SceneTree, sw: Node, s: float) -> void:
	await _secs(tree, 0.3)
	var guard := 0
	while bool(sw.call("is_busy")) and guard < 600:
		await tree.process_frame
		guard += 1
	await _secs(tree, s)


func _window_on(on: bool, sw: Node) -> void:
	var ws: Dictionary = sw.call("window_state")
	var o: Vector2 = ws["origin"]
	RenderingServer.global_shader_parameter_set(&"ground_cover_rect",
		Vector4(o.x, o.y, float(ws["size_m"]), 1.0 if on else 0.0))


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.get_node_or_null("TerrainLoader")
	_ok(loader != null and loader.has_method("paint_ground_cover"), "the loader has ground covers")
	if loader == null or not loader.has_method("paint_ground_cover"):
		return {"ok": false, "fails": _fails}
	for path: String in ["res://core/terrain/terrain_detail.gdshader", "res://core/terrain/terrain_detail_no_sdfgi.gdshader",
			"res://vegetation/sward/sward_carpet.gdshader", "res://vegetation/sward/sward_blade.gdshader"]:
		if not ResourceLoader.exists(path):
			continue
		var s := load(path) as Shader
		var n_par := RenderingServer.get_shader_parameter_list(s.get_rid()).size() if s != null else 0
		_ok(n_par > 5, "%s compiles (%d parameters)" % [path.get_file(), n_par])

	var layer: Object = loader.get("_vegetation_layer")
	if layer == null:
		_ok(false, "the world has a painted vegetation layer")
		return {"ok": false, "fails": _fails}
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var ts0 := float(main.get("time_scale"))
	main.set("time_scale", 0.0)
	main.set("month", 6)
	main.set("day", 20)
	main.set("day_time", 13.0)

	var player := main.get_node_or_null("Player") as Node3D
	var p := player.global_position if player != null else Vector3.ZERO
	var c := _open_spot(loader, p)
	print("ground-cover   test ground at %.0f, %.0f" % [c.x, c.y])
	var gh := func(x: float, z: float) -> float: return float(loader.call("ground_height_at", x, z))

	# A round lawn (west) and a kidney-shaped meadow (east).
	var lawn_c := c + Vector2(-20.0, 0.0)
	var n_lawn := _paint_shape(layer, "grass_lawn", Rect2(lawn_c - Vector2(16, 16), Vector2(32, 32)), 0.7,
		func(q: Vector2) -> bool: return q.distance_to(lawn_c) < 14.0)
	var mead_c := c + Vector2(22.0, 0.0)
	var n_mead := _paint_shape(layer, "grass_field", Rect2(mead_c - Vector2(22, 20), Vector2(44, 40)), 0.8,
		func(q: Vector2) -> bool:
			var d := q - mead_c
			var ang := atan2(d.y, d.x)
			return d.length() < 13.0 + 5.0 * sin(ang * 2.0 + 0.6) + 2.0 * sin(ang * 5.0))
	print("ground-cover   painted %d lawn and %d meadow records" % [n_lawn, n_mead])
	loader.call("_ensure_sward")
	var sw: Node3D = loader.call("sward")
	_ok(sw != null, "the ground renderer exists")
	if sw == null:
		return {"ok": false, "fails": _fails}
	sw.call("invalidate")

	# Every cover in a row south of the grass; a path across the lawn; a pad.
	var kinds: Array = ["gravel", "asphalt", "concrete", "pavers", "sand", "dirt", "woodchips", "pebbles"]
	var row_z := c.y + 26.0
	var centres := {}
	for i in kinds.size():
		var pc := Vector2(c.x - 24.5 + float(i) * 7.0, row_z)
		centres[kinds[i]] = pc
		_ok(bool(loader.call("paint_ground_cover", _rect(pc, Vector2(3.0, 3.0), 0.0), kinds[i])), "laid %s" % kinds[i])
	_ok(bool(loader.call("paint_ground_cover", _rect(lawn_c + Vector2(2.0, 0.0), Vector2(19.0, 1.1), 33.0), "asphalt")),
		"laid a diagonal asphalt path across the lawn")
	_ok(bool(loader.call("paint_ground_cover", _circle(c + Vector2(0.0, -20.0), 5.0, 28), "gravel")), "laid a round gravel pad")
	_ok(bool(loader.call("paint_ground_cover", _circle(mead_c + Vector2(-2.0, 3.0), 2.6, 20), "woodchips")),
		"laid a woodchip circle in the meadow")

	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.fov = 60.0
	main.add_child(cam)
	main.call("push_camera_claim", "ground_cover_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var mid := Vector3(c.x, float(gh.call(c.x, c.y)), c.y)
	_place(cam, mid + Vector3(0.0, 1.7, 10.0), mid + Vector3(0.0, 0.0, 26.0))
	await _settle(tree, sw, 1.0)

	var ws: Dictionary = sw.call("window_state")
	_ok(bool(ws["on"]), "the terrain's window is on (origin %s)" % str(ws["origin"]))
	for k: String in kinds:
		var pc: Vector2 = centres[k]
		_ok(int(sw.call("cover_kind_at", pc.x, pc.y)) == GroundCoverLayer.kind_id(k),
			"the mask holds %s where it was laid (%d)" % [k, int(sw.call("cover_kind_at", pc.x, pc.y))])
	_ok(str(loader.call("ground_cover_at", lawn_c.x + 2.0, lawn_c.y)) == "asphalt", "the path reads as asphalt")
	_ok(float(sw.call("cover_at", lawn_c.x + 2.0, lawn_c.y, "lawn")) < 0.1, "no lawn under the path")
	_ok(float(sw.call("cover_at", lawn_c.x - 6.0, lawn_c.y + 6.0, "lawn")) > 0.7, "lawn beside it")
	_ok(float(sw.call("cover_at", lawn_c.x + 20.0, lawn_c.y + 20.0, "lawn")) < 0.1, "no lawn outside the round outline")

	# Erase and undo.
	var gc: Vector2 = centres["gravel"]
	_ok(bool(loader.call("paint_ground_cover", _rect(gc, Vector2(1.5, 1.5), 0.0), "none")), "erased a square out of the gravel")
	await _settle(tree, sw, 0.3)
	_ok(int(sw.call("cover_kind_at", gc.x, gc.y)) == 0 and str(loader.call("ground_cover_at", gc.x, gc.y)) == "",
		"the erased middle has no cover")
	_ok(int(sw.call("cover_kind_at", gc.x + 2.5, gc.y)) == GroundCoverLayer.kind_id("gravel"), "the rest is still gravel")
	_ok(bool(loader.call("undo_ground_cover")), "undo")
	await _settle(tree, sw, 0.3)
	_ok(int(sw.call("cover_kind_at", gc.x, gc.y)) == GroundCoverLayer.kind_id("gravel"), "the gravel is whole again")

	# The Ground tool: a turned rectangle with three real clicks.
	var tb: Node = loader.get("_edit_toolbar") if loader.get("_edit_toolbar") != null else null
	if tb == null:
		tb = main.find_child("EditToolbarUI", true, false)
	if tb == null:
		print("ground-cover   NOTE: no edit toolbar found: the tool was not clicked")
	else:
		for cl in hidden:
			(cl as CanvasLayer).visible = true
		var tool_c := c + Vector2(0.0, 40.0)
		var ty := float(gh.call(tool_c.x, tool_c.y))
		_place(cam, Vector3(tool_c.x, ty + 22.0, tool_c.y + 10.0), Vector3(tool_c.x, ty, tool_c.y))
		await _secs(tree, 0.5)
		tb.call("open_with_section", "terrain")
		await _secs(tree, 0.3)
		tb.call("_set_active_tool", "ground")
		tb.call("_set_shape", "rect")
		tb.call("set_ground_kind", "sand")
		await _secs(tree, 0.3)
		var vp := main.get_viewport()
		var r3 := _rect(tool_c, Vector2(5.0, 2.5), 28.0)
		for i in 3:
			var w := Vector3(r3[i].x, float(gh.call(r3[i].x, r3[i].y)), r3[i].y)
			var sp := cam.unproject_position(w)
			await HarnessInputScript.mouse_move(vp, sp)
			await _secs(tree, 0.15)
			await HarnessInputScript.click(vp, sp)
			await _secs(tree, 0.25)
		await _settle(tree, sw, 0.3)
		_ok(str(loader.call("ground_cover_at", tool_c.x, tool_c.y)) == "sand", "three clicks with the Ground tool laid sand (%s)"
			% str(loader.call("ground_cover_at", tool_c.x, tool_c.y)))
		var off := tool_c + Vector2(5.5, -2.0).rotated(deg_to_rad(28.0) + PI * 0.5) * 0.0 + Vector2(6.0, -4.5)
		_ok(str(loader.call("ground_cover_at", off.x, off.y)) == "", "and none beside the turned rectangle")
		_shot(main, "tool_sand_rect")
		await HarnessInputScript.key(vp, KEY_Z, true)
		await _secs(tree, 0.4)
		_ok(str(loader.call("ground_cover_at", tool_c.x, tool_c.y)) == "", "Ctrl+Z takes it back")
		tb.call("_exit_mode")
		for cl in hidden:
			(cl as CanvasLayer).visible = false
		await _secs(tree, 0.3)

	# Shots.
	var views := {
		"eye_lawn_edge": [Vector3(lawn_c.x - 4.0, 0, lawn_c.y + 22.0), Vector3(lawn_c.x, -1.2, lawn_c.y + 6.0), 1.7],
		"eye_path": [Vector3(lawn_c.x - 8.0, 0, lawn_c.y - 9.0), Vector3(lawn_c.x + 6.0, -1.5, lawn_c.y + 3.0), 1.7],
		"low_lawn_edge": [Vector3(lawn_c.x + 1.0, 0, lawn_c.y + 17.0), Vector3(lawn_c.x - 3.0, -0.3, lawn_c.y + 11.0), 0.5],
		"eye_meadow_edge": [Vector3(mead_c.x - 6.0, 0, mead_c.y + 24.0), Vector3(mead_c.x, -1.0, mead_c.y + 6.0), 1.7],
		"low_meadow_edge": [Vector3(mead_c.x + 2.0, 0, mead_c.y + 21.0), Vector3(mead_c.x, -0.2, mead_c.y + 12.0), 0.6],
		"eye_between": [Vector3(c.x - 1.0, 0, c.y + 14.0), Vector3(c.x + 2.0, -1.4, c.y - 6.0), 1.7],
		"eye_covers": [Vector3(c.x, 0, row_z + 9.0), Vector3(c.x, -1.6, row_z), 1.7],
		"eye_pad": [Vector3(c.x + 3.0, 0, c.y - 11.0), Vector3(c.x, -1.5, c.y - 20.0), 1.7],
	}
	for k: String in kinds:
		var pc: Vector2 = centres[k]
		views["close_%s" % k] = [Vector3(pc.x, 0, pc.y + 2.6), Vector3(pc.x, -1.5, pc.y - 0.2), 1.5]
	var eye_img: Image = null
	for vn: String in views.keys():
		var v: Array = views[vn]
		var from: Vector3 = v[0]
		from.y = float(gh.call(from.x, from.z)) + float(v[2])
		var to: Vector3 = v[1]
		to.y = from.y + to.y
		_place(cam, from, to)
		await _settle(tree, sw, 0.9)
		var img := _shot(main, vn)
		if vn == "eye_between":
			eye_img = img
			_window_on(false, sw)
			await _secs(tree, 0.5)
			var bare := _shot(main, "eye_between_off")
			_window_on(true, sw)
			var dd := _diff(eye_img, bare)
			_ok(dd > 1.5, "at eye height the ground detail changes the picture (mean difference %.1f / 255)" % dd)

	# From above: the detail fades to the photo.
	var alt_fade: Vector2 = (sw.call("window_state") as Dictionary)["alt_fade"]
	print("ground-cover   height fade: full under %.0f m, the photo from %.0f m" % [alt_fade.x, alt_fade.y])
	var diffs := {}
	for h: float in [8.0, 15.0, 25.0, 40.0, 70.0]:
		_place(cam, mid + Vector3(0.0, h, h * 0.55 + 6.0), mid + Vector3(0.0, 0.0, 2.0))
		await _settle(tree, sw, 1.0)
		var on_img := _shot(main, "up_%02d" % int(h))
		_window_on(false, sw)
		await _secs(tree, 0.5)
		var off_img := _shot(main, "up_%02d_off" % int(h))
		_window_on(true, sw)
		diffs[h] = _diff(on_img, off_img)
		print("ground-cover   %.0f m up: mean difference with the detail off %.2f / 255" % [h, float(diffs[h])])
	_ok(float(diffs[8.0]) > 1.5, "8 m up the detail still shows (%.2f)" % float(diffs[8.0]))
	_ok(float(diffs[70.0]) < 0.6, "70 m up the picture is the photo (%.2f)" % float(diffs[70.0]))
	_ok(float(diffs[40.0]) < float(diffs[25.0]) and float(diffs[25.0]) < float(diffs[15.0]), "it fades on the way up (%.2f at 15 m, %.2f at 25 m, %.2f at 40 m)" % [float(diffs[15.0]), float(diffs[25.0]), float(diffs[40.0])])
	_place(cam, mid + Vector3(0.0, 120.0, 0.1), mid)
	await _settle(tree, sw, 0.8)
	_shot(main, "up_120_plan")

	# Cost.
	var from_c := Vector3(c.x, float(gh.call(c.x, row_z + 9.0)) + 1.7, row_z + 9.0)
	_place(cam, from_c, Vector3(c.x, from_c.y - 1.0, c.y))
	await _settle(tree, sw, 1.0)
	var rid := main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var on_v: Array = []
	var off_v: Array = []
	for i in 5:
		_window_on(true, sw)
		await _secs(tree, 0.3)
		on_v.append(await _gpu_ms(tree, rid, 40))
		_window_on(false, sw)
		await _secs(tree, 0.3)
		off_v.append(await _gpu_ms(tree, rid, 40))
	_window_on(true, sw)
	on_v.sort()
	off_v.sort()
	var cost := float(on_v[2]) - float(off_v[2])
	print("ground-cover   GPU at eye height over the covers: %.2f ms with the ground detail, %.2f ms without (%+.2f ms)" % [
		float(on_v[2]), float(off_v[2]), cost])
	_ok(cost < 1.5, "the ground detail costs under 1.5 ms of GPU (%+.2f ms)" % cost)

	main.call("pop_camera_claim", "ground_cover_check")
	cam.queue_free()
	for cl in hidden:
		(cl as CanvasLayer).visible = true
	RenderStylePrefs.set_style(style0)
	main.set("time_scale", ts0)
	return {"ok": _fails.is_empty(), "fails": _fails}
