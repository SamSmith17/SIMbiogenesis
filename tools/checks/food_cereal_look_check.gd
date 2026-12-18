extends RefCounted

## Wheat, barley and rye (F-054 slice 8b) on a REAL world (sandbox, windowed):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/food_cereal_look_check.gd -Label food_cereal -Timeout 900
##
## One ripe field, swapped across the three crops so they share the light.
## field_stage harvest is what lifts the
## sheet; a crop tag alone leaves growth at 0 and the sheet under the ground.
## Nothing is saved.
##
## Pictures, under user://screenshots/food_cereal/: wheat, wheat_far, wheat_edge, barley, rye.
## Prints `food_cereal_look_check note: ...` lines and ONE result line.

const DIR := "user://screenshots/food_cereal"
const TAG := "food_cereal_look_check"
const CEREAL_SHADER := "res://vegetation/cereal_field.gdshader"
const SIDE_M := 12.0
const CROPS := ["wheat", "barley", "rye"]
const BLADE_H := [0.9, 0.8, 1.2]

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


func _find_site(loader: Node, p: Vector3) -> Vector2:
	var excluded: Callable = loader.call("veg_point_excluded_callable")
	var here := Vector2(p.x, p.z)
	var best := here + Vector2(40.0, 0.0)
	var best_n := 1 << 30
	for ix in range(-8, 9):
		for iz in range(-8, 9):
			var c := Vector2(p.x + ix * 25.0, p.z + iz * 25.0)
			var blocked := false
			for o: Vector2 in [Vector2.ZERO, Vector2(SIDE_M, 0.0), Vector2(SIDE_M, SIDE_M),
					Vector2(0.0, SIDE_M), Vector2(-8.0, SIDE_M * 0.5)]:
				if bool(excluded.call(c + o)):
					blocked = true
					break
			if blocked:
				continue
			var n := int(loader.call("forest_trees_within", c.x + SIDE_M * 0.5, c.y + SIDE_M * 0.5, 16.0))
			if n == 0:
				return c
			if n < best_n:
				best_n = n
				best = c
	_note("no empty row within 200 m: using one with %d trees within 16 m" % best_n)
	return best


func _grass_in(loader: Node, poly: PackedVector2Array) -> int:
	var n := 0
	for key in ["_auto_veg_layer", "_vegetation_layer"]:
		var layer: Object = loader.get(key)
		if layer == null:
			continue
		var bulk: Dictionary = layer.get("bulk")
		for sp in ["grass_field", "grass_lawn"]:
			for rec in bulk.get(sp, []):
				if not (rec is Dictionary):
					continue
				var xz := Vector2(float((rec as Dictionary).get("x", 0.0)), float((rec as Dictionary).get("z", 0.0)))
				if Geometry2D.is_point_in_polygon(xz, poly):
					n += 1
	return n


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
	var data: Dictionary = loader.get("_auto_veg_data")
	if not (data.get("polygons") is Array):
		data["polygons"] = []
	var polys: Array = data["polygons"]
	var n0 := polys.size()
	var origin := _find_site(loader, player.global_position)
	var graph: Node = loader.call("_find_system_graph_view")
	var poly := PackedVector2Array([
		origin, origin + Vector2(SIDE_M, 0.0),
		origin + Vector2(SIDE_M, SIDE_M), origin + Vector2(0.0, SIDE_M)])
	var centroid := origin + Vector2(SIDE_M, SIDE_M) * 0.5
	var tag := "veg_%d_%d" % [roundi(centroid.x), roundi(centroid.y)]
	var before := _grass_in(loader, poly)
	var poly_rec := {"kind": "farmland", "points": poly, "tags": {"crop": "wheat"}}
	polys.append(poly_rec)
	var info := {
		"valid": true, "tag": tag, "kind": "farmland", "points": poly,
		"centroid": centroid, "area_m2": SIDE_M * SIDE_M,
	}
	var item_id := ""
	var specs: Dictionary = {}
	if graph != null and graph.has_method("add_imported_plant"):
		var payload := {
			"osm_tag": tag, "label": "Cereal field", "area_m2": SIDE_M * SIDE_M,
			"centroid": centroid, "width_m": SIDE_M, "depth_m": SIDE_M,
			"points": poly, "veg_kind": "farmland",
		}
		payload.merge(FieldCrop.payload(info, {"crop": "wheat"},
				{"latitude": float(loader.get("_lat")), "winter_min_c": NAN}), true)
		graph.call("add_imported_plant", payload)
		var model: Object = graph.get("model")
		if model != null:
			for it in model.get("items"):
				if not (it is Dictionary):
					continue
				var sp: Dictionary = (it as Dictionary).get("specs", {})
				if str(sp.get("osm_tag", "")) == tag and sp.has("field_id"):
					specs = sp
					item_id = str((it as Dictionary).get("id", ""))
					break
	_note("field %s grass_before=%d node=%s" % [tag, before, item_id])
	var rows: Node = loader.get_node_or_null("FieldRows")
	for i in CROPS.size():
		var crop := str(CROPS[i])
		_ok(FieldRowVisual.picture_of(crop) == "cereal", "%s is a cereal" % crop)
		specs["crop"] = crop
		specs["crop_pct"] = 100.0
		specs["field_stage"] = "harvest"
		(poly_rec["tags"] as Dictionary)["crop"] = crop
		loader.call("_refresh_field_rows")
		await _frames(tree, 20)
		rows = loader.get_node_or_null("FieldRows")
		var after := _grass_in(loader, poly)
		_ok(after <= before, "%s added no grass (before %d, after %d)" % [crop, before, after])
		var field: Node = rows.get_node_or_null("Field_%s" % tag) if rows != null else null
		var sheet := field.get_node_or_null("Cereal_0") if field != null else null
		var mm := field.get_node_or_null("Crop_0") if field != null else null
		var clumps := 0
		if mm is MultiMeshInstance3D and (mm as MultiMeshInstance3D).multimesh != null:
			clumps = (mm as MultiMeshInstance3D).multimesh.instance_count
		_ok(clumps > 100, "%s stands as clumps of tillers (%d)" % [crop, clumps])
		var ff := -1.0
		if mm is MultiMeshInstance3D and (mm as MultiMeshInstance3D).material_override is ShaderMaterial:
			var fv: Variant = ((mm as MultiMeshInstance3D).material_override as ShaderMaterial).get_shader_parameter("fixed_f")
			ff = float(fv) if fv != null else -1.0
		_ok(ff > 0.9, "%s clumps are ripe (fixed_f %.2f)" % [crop, ff])
		var shader_path := ""
		var growth := -1.0
		var form := -1.0
		var blade := -1.0
		if sheet is MeshInstance3D and (sheet as MeshInstance3D).material_override is ShaderMaterial:
			var mat := (sheet as MeshInstance3D).material_override as ShaderMaterial
			var sh: Shader = mat.shader
			shader_path = sh.resource_path if sh != null else ""
			var g: Variant = mat.get_shader_parameter("growth")
			var f: Variant = mat.get_shader_parameter("cereal_form")
			var b: Variant = mat.get_shader_parameter("blade_h")
			growth = float(g) if g != null else -1.0
			form = float(f) if f != null else -1.0
			blade = float(b) if b != null else -1.0
		_ok(shader_path == CEREAL_SHADER, "%s uses the cereal shader (%s)" % [crop, shader_path])
		_ok(growth > 0.9, "%s is standing (growth %.2f)" % [crop, growth])
		_ok(is_equal_approx(form, float(i)), "%s form is %d (got %.0f)" % [crop, i, form])
		_ok(is_equal_approx(blade, float(BLADE_H[i]) * FieldRowVisual.CEREAL_SHEET_FRAC),
			"%s height is %.1f m (got %.2f)" % [crop, float(BLADE_H[i]), blade])
		var gy := float(loader.call("ground_height_at", centroid.x, centroid.y))
		var at := Vector3(centroid.x, gy + float(BLADE_H[i]) * 0.6, centroid.y)
		await _look(tree, loader, player, origin + Vector2(-8.0, SIDE_M * 0.5), at)
		await _shot(main, crop)
		if i == 0:
			# From further off: the carpet alone, past the clumps' range.
			await _look(tree, loader, player, origin + Vector2(-(TerraceRuntime.CROP_DRAW_M + 16.0), SIDE_M * 0.5), at)
			await _shot(main, "wheat_far")
			await _look(tree, loader, player, origin + Vector2(-3.0, -3.0), at)
			await _shot(main, "wheat_edge")
	if polys.size() > n0:
		polys.resize(n0)
	if graph != null and not item_id.is_empty():
		var model2: Object = graph.get("model")
		if model2 != null and model2.has_method("remove_item"):
			model2.call("remove_item", item_id)
	loader.call("_refresh_field_rows")
	player.velocity = Vector3.ZERO
	player.global_transform = xf0
	main.set("day_time", hour0)
	main.set("time_scale", ts0)
	if _misses.is_empty():
		print("%s PASS" % TAG)
		return {"ok": true}
	print("%s FAIL: %s" % [TAG, "; ".join(PackedStringArray(_misses))])
	return {"ok": false, "misses": _misses}
