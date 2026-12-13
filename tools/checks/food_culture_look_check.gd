extends RefCounted

## Culture surface look (F-054 slice 10b), Mount Vernon, sandbox:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/food_culture_look_check.gd -Label food_culture -Timeout 900
##
## One flat quad. Empty cover is water. Full cover is an opaque mat, one
## colour per culture. The quad is removed. Nothing is saved.
##
## Pictures, under user://screenshots/food_culture/:
##   empty, chlorella, spirulina, azolla, duckweed.

const DIR := "user://screenshots/food_culture"
const TAG := "food_culture_look_check"
const SHADER := "res://vegetation/culture_surface.gdshader"
const CAM_M := 3.6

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
			var cam := c + Vector2(-CAM_M, 0.4)
			if bool(excluded.call(c)) or bool(excluded.call(cam)):
				continue
			var n := int(loader.call("forest_trees_within", c.x, c.y, 14.0))
			var slope := absf(_gy(loader, c) - _gy(loader, cam))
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


func _plant_count(n: Node) -> int:
	var k := 0
	if n is MultiMeshInstance3D:
		var mm := (n as MultiMeshInstance3D).multimesh
		k += mm.instance_count if mm != null else 1
	for c in n.get_children():
		k += _plant_count(c)
	return k


func _density(mi: MeshInstance3D) -> float:
	var mat := mi.material_override as ShaderMaterial
	if mat == null:
		return -1.0
	var v: Variant = mat.get_shader_parameter("density")
	return float(v) if v != null else -1.0


func _kind(mi: MeshInstance3D) -> float:
	var mat := mi.material_override as ShaderMaterial
	if mat == null:
		return -1.0
	var v: Variant = mat.get_shader_parameter("culture_kind")
	return float(v) if v != null else -1.0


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
	var holder: Node = MeshInstance3D.new()
	holder.name = "CultureSurface"
	var mi := holder as MeshInstance3D
	mi.mesh = CultureSurface.mesh(5.0, 3.5)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	loader.add_child(mi)
	mi.global_position = Vector3(spot.x, gy + 0.12, spot.y)
	_ok(not (holder is MultiMeshInstance3D) and mi.mesh != null
		and mi.mesh.get_surface_count() == 1 and mi.mesh.surface_get_array_len(0) == 4,
		"one quad, four corners")
	_ok(_plant_count(mi) == 0, "no instanced plants on the surface")
	CultureSurface.apply(mi, {"culture": "chlorella", "established_pct": 0})
	var shader_path := ""
	if mi.material_override is ShaderMaterial:
		var sh: Shader = (mi.material_override as ShaderMaterial).shader
		shader_path = sh.resource_path if sh != null else ""
	_ok(shader_path == SHADER, "the surface uses the culture shader (%s)" % shader_path)
	_ok(is_equal_approx(_density(mi), 0.0), "empty cover writes density 0 (got %.2f)" % _density(mi))
	var at := Vector3(spot.x, gy + 0.12, spot.y)
	await _look(tree, loader, player, spot + Vector2(-CAM_M, 0.4), at)
	await _shot(main, "empty")
	var cultures := ["chlorella", "spirulina", "azolla", "duckweed"]
	for name in cultures:
		CultureSurface.apply(mi, {"culture": name, "established_pct": 100})
		await _frames(tree, 6)
		_ok(is_equal_approx(_density(mi), 1.0), "%s full cover writes density 1" % name)
		_ok(is_equal_approx(_kind(mi), CultureSurface.kind_of(name)),
			"%s pattern index matches" % name)
		await _shot(main, name)
	_ok(_plant_count(mi) == 0, "full cover still has no instanced plants")
	_ok(is_equal_approx(CultureSurface.PICTURE_KG_H, 0.02), "the picture scale is unchanged")
	var tw := CultureSurface.tint_of("duckweed")
	var ta := CultureSurface.tint_of("azolla")
	_ok(tw.g > ta.g and tw.r < ta.r, "duckweed stays greener than azolla")
	mi.free()
	player.velocity = Vector3.ZERO
	player.global_transform = xf0
	main.set("day_time", hour0)
	main.set("time_scale", ts0)
	if _misses.is_empty():
		print("%s PASS" % TAG)
		return {"ok": true}
	print("%s FAIL: %s" % [TAG, "; ".join(PackedStringArray(_misses))])
	return {"ok": false, "misses": _misses}
