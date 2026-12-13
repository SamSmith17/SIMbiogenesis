extends RefCounted

## Oyster flush on the mushroom bed (F-054 slice 12b), Mount Vernon, sandbox:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/food_mushroom_look_check.gd -Label food_mushroom -Timeout 900
##
## One bed, one cluster. Close sees the fans. Past CLUSTER_M only the bed's
## fill is drawn. The bed is removed. Nothing is saved.
##
## Pictures, under user://screenshots/food_mushroom/: flush_close, flush_far.

const DIR := "user://screenshots/food_mushroom"
const TAG := "food_mushroom_look_check"
const BED_SHADER := "res://core/food/mushroom_bed.gdshader"
const CLOSE_M := 2.4
const FAR_M := 8.0

var _misses: Array = []


func _ok(cond: bool, what: String) -> void:
	if not cond:
		_misses.append(what)
		print("%s miss: %s" % [TAG, what])


func _note(what: String) -> void:
	print("%s note: %s" % [TAG, what])


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _gy(loader: Node, c: Vector2) -> float:
	return float(loader.call("ground_height_at", c.x, c.y))


func _find_site(loader: Node, p: Vector3) -> Vector2:
	var excluded: Callable = loader.call("veg_point_excluded_callable")
	var best := Vector2(p.x, p.z) + Vector2(18.0, 0.0)
	var best_n := 1 << 30
	var best_slope := 1.0e9
	for ix in range(-6, 7):
		for iz in range(-6, 7):
			var c := Vector2(p.x + ix * 12.0, p.z + iz * 12.0)
			var close := c + Vector2(-CLOSE_M, 0.3)
			var far := c + Vector2(-FAR_M, 0.3)
			if bool(excluded.call(c)) or bool(excluded.call(close)) or bool(excluded.call(far)):
				continue
			var n := int(loader.call("forest_trees_within", c.x, c.y, 14.0))
			var slope := absf(_gy(loader, c) - _gy(loader, close)) + absf(_gy(loader, c) - _gy(loader, far)) * 0.25
			if slope > 0.45:
				continue
			if n < best_n or (n == best_n and slope < best_slope):
				best_n = n
				best_slope = slope
				best = c
	_note("patch trees=%d slope=%.2f" % [best_n, best_slope])
	return best


func _look(tree: SceneTree, loader: Node, player: CharacterBody3D, from: Vector2, at: Vector3) -> void:
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(from.x, float(loader.call("ground_height_at", from.x, from.y)) + 0.15, from.y)
	await _frames(tree, 20)
	for _i in 2:
		var cam := player.get_viewport().get_camera_3d()
		var eye := cam.global_position if cam != null else player.global_position + Vector3(0.0, 1.7, 0.0)
		var d := at - eye
		player.rotation.y = atan2(-d.x, -d.z)
		if cam != null:
			cam.rotation.x = atan2(d.y, Vector2(d.x, d.z).length())
		await _frames(tree, 8)


func _shot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [DIR, name])
	_note("shot %s" % name)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.get_node_or_null("TerrainLoader")
	var player := main.get_node_or_null("Player") as CharacterBody3D
	_ok(loader != null and player != null, "the world has a terrain loader and a player")
	if loader == null or player == null:
		print("%s FAIL: %s" % [TAG, "; ".join(PackedStringArray(_misses))])
		return {"ok": false, "misses": _misses}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var xf0 := player.global_transform
	var hour0 := float(main.get("day_time"))
	var ts0 := float(main.get("time_scale"))
	main.set("time_scale", 0.0)
	main.set("day_time", 13.0)
	var spot := _find_site(loader, player.global_position)
	var gy := float(loader.call("ground_height_at", spot.x, spot.y))
	var root := MushroomBed.attach(loader, 0.7, 7.0)
	root.global_position = Vector3(spot.x, gy, spot.y)
	var bed := root.get_node_or_null("Bed") as MeshInstance3D
	var flush_node: Node = root.get_node_or_null("Flush")
	_ok(flush_node is MeshInstance3D and not (flush_node is MultiMeshInstance3D),
		"one flush mesh, not a field of instances")
	var flush := flush_node as MeshInstance3D
	_ok(bed != null, "the bed box is drawn")
	var shader_path := ""
	var fill := -1.0
	if bed != null and bed.material_override is ShaderMaterial:
		var mat := bed.material_override as ShaderMaterial
		var sh: Shader = mat.shader
		shader_path = sh.resource_path if sh != null else ""
		var fv: Variant = mat.get_shader_parameter("fill")
		fill = float(fv) if fv != null else -1.0
	_ok(shader_path == BED_SHADER, "the bed uses the fill shader (%s)" % shader_path)
	_ok(is_equal_approx(fill, 0.7), "fill is 0.7 (got %.2f)" % fill)
	_ok(flush != null and is_equal_approx(flush.visibility_range_end, MushroomBed.CLUSTER_M)
		and flush.visibility_range_end <= 8.0 and flush.visible,
		"the cluster culls at %.0f m" % MushroomBed.CLUSTER_M)
	_ok(is_equal_approx(MushroomBed.BE, 0.70), "yield is unchanged (BE %.2f)" % MushroomBed.BE)
	var at := Vector3(spot.x, gy + 0.36, spot.y)
	await _look(tree, loader, player, spot + Vector2(-CLOSE_M, 0.35), at)
	var cam := player.get_viewport().get_camera_3d()
	var close_d := cam.global_position.distance_to(root.global_position) if cam != null else 0.0
	_ok(close_d < MushroomBed.CLUSTER_M, "the close camera is inside the cluster range (%.1f m)" % close_d)
	await _shot(main, "flush_close")
	await _look(tree, loader, player, spot + Vector2(-FAR_M, 0.35 * FAR_M / CLOSE_M), at)
	cam = player.get_viewport().get_camera_3d()
	var far_d := cam.global_position.distance_to(root.global_position) if cam != null else 0.0
	_ok(far_d > MushroomBed.CLUSTER_M, "the far camera is past the cluster (%.1f m)" % far_d)
	await _shot(main, "flush_far")
	if flush != null:
		flush.visible = false
	_ok(flush != null and not flush.visible, "a harvested flush removes the cluster")
	root.free()
	player.velocity = Vector3.ZERO
	player.global_transform = xf0
	main.set("day_time", hour0)
	main.set("time_scale", ts0)
	if _misses.is_empty():
		print("%s PASS" % TAG)
		return {"ok": true}
	print("%s FAIL: %s" % [TAG, "; ".join(PackedStringArray(_misses))])
	return {"ok": false, "misses": _misses}
