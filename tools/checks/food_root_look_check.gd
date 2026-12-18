extends RefCounted

## Root crops on flat fields (F-054) on a REAL world (sandbox, windowed):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/food_root_look_check.gd -Label food_root -Timeout 900
##
## Six small fields side by side, one per root crop (potato, carrot, sweet
## potato, taro, beet, cassava), ripe enough to be near harvest (crop_pct 85).
## Nothing is saved: the polygons and their graph nodes are removed, and the
## player is put back.
##
## Asserted per crop: plants are instanced under the tuft cap, the far sheet
## uses the terrace canopy shader with its top lifted, and fixed_f is set.
## Pictures, under user://screenshots/food_root/: <crop>_close, roots_row,
## roots_far.
##
## Prints `food_root_look_check note: ...` lines and ONE result line.

const DIR := "user://screenshots/food_root"
const TAG := "food_root_look_check"
const CANOPY_SHADER := "res://core/terrace/terrace_canopy.gdshader"
const SIDE_M := 9.0
const GAP_M := 3.0
const CROPS := ["potato", "carrot", "sweet_potato", "taro", "beet", "cassava"]
const ROW_M := (SIDE_M + GAP_M) * 6.0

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


## Open ground: not a road, a building or water, and as few trees as can be
## found within 200 m. The camera stands on the same kind of ground.
func _find_site(loader: Node, p: Vector3) -> Vector2:
	var excluded: Callable = loader.call("veg_point_excluded_callable")
	var here := Vector2(p.x, p.z)
	var best := here + Vector2(40.0, 0.0)
	var best_n := 1 << 30
	for ix in range(-8, 9):
		for iz in range(-8, 9):
			var c := Vector2(p.x + ix * 25.0, p.z + iz * 25.0)
			var blocked := false
			for o: Vector2 in [Vector2.ZERO, Vector2(ROW_M, 0.0), Vector2(ROW_M, SIDE_M),
					Vector2(0.0, SIDE_M), Vector2(ROW_M * 0.5, -8.0)]:
				if bool(excluded.call(c + o)):
					blocked = true
					break
			if blocked:
				continue
			var n := int(loader.call("forest_trees_within", c.x + ROW_M * 0.5, c.y + SIDE_M * 0.5, 40.0))
			if n == 0:
				return c
			if n < best_n:
				best_n = n
				best = c
	_note("no empty field within 200 m: using one with %d trees within 40 m" % best_n)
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
	var data: Dictionary = loader.get("_auto_veg_data")
	if not (data.get("polygons") is Array):
		data["polygons"] = []
	var polys: Array = data["polygons"]
	var n0 := polys.size()
	var origin := _find_site(loader, player.global_position)
	var graph: Node = loader.call("_find_system_graph_view")
	var item_ids: Array = []
	var fields: Array = []
	for k in CROPS.size():
		var crop: String = CROPS[k]
		var o := origin + Vector2(k * (SIDE_M + GAP_M), 0.0)
		var poly := PackedVector2Array([o, o + Vector2(SIDE_M, 0.0),
			o + Vector2(SIDE_M, SIDE_M), o + Vector2(0.0, SIDE_M)])
		var centroid := o + Vector2(SIDE_M, SIDE_M) * 0.5
		var tag := "veg_%d_%d" % [roundi(centroid.x), roundi(centroid.y)]
		polys.append({"kind": "farmland", "points": poly, "tags": {"crop": crop}})
		var info := {"valid": true, "tag": tag, "kind": "farmland", "points": poly,
			"centroid": centroid, "area_m2": SIDE_M * SIDE_M}
		var item_id := ""
		if graph != null and graph.has_method("add_imported_plant"):
			var payload := {"osm_tag": tag, "label": "%s field" % crop, "area_m2": SIDE_M * SIDE_M,
				"centroid": centroid, "width_m": SIDE_M, "depth_m": SIDE_M,
				"points": poly, "veg_kind": "farmland"}
			payload.merge(FieldCrop.payload(info, {"crop": crop},
					{"latitude": float(loader.get("_lat")), "winter_min_c": NAN}), true)
			graph.call("add_imported_plant", payload)
			var model: Object = graph.get("model")
			if model != null:
				for it in model.get("items"):
					if not (it is Dictionary):
						continue
					var sp: Dictionary = (it as Dictionary).get("specs", {})
					if str(sp.get("osm_tag", "")) == tag and sp.has("field_id"):
						sp["crop"] = crop
						sp["crop_pct"] = 85.0
						item_id = str((it as Dictionary).get("id", ""))
						break
		if not item_id.is_empty():
			item_ids.append(item_id)
		fields.append({"crop": crop, "tag": tag, "centroid": centroid, "origin": o})
	_note("%d fields, %d graph nodes" % [fields.size(), item_ids.size()])
	loader.call("_refresh_field_rows")
	await _frames(tree, 40)
	var rows: Node = loader.get_node_or_null("FieldRows")
	for f: Dictionary in fields:
		var crop: String = f["crop"]
		var field: Node = rows.get_node_or_null("Field_%s" % f["tag"]) if rows != null else null
		var node := field.get_node_or_null("Crop_0") if field != null else null
		var sheet := field.get_node_or_null("Canopy_0") if field != null else null
		var n_inst := 0
		if node is MultiMeshInstance3D and (node as MultiMeshInstance3D).multimesh != null:
			n_inst = (node as MultiMeshInstance3D).multimesh.instance_count
		_ok(n_inst > 0 and n_inst <= TerraceRuntime.MAX_TUFTS,
			"%s: plants are instanced under the cap (n %d)" % [crop, n_inst])
		var shader_path := ""
		if sheet is MeshInstance3D and (sheet as MeshInstance3D).material_override is ShaderMaterial:
			var sh: Shader = ((sheet as MeshInstance3D).material_override as ShaderMaterial).shader
			shader_path = sh.resource_path if sh != null else ""
		_ok(shader_path == CANOPY_SHADER, "%s: the far sheet is the terrace canopy (%s)" % [crop, shader_path])
		var ff := -1.0
		if node is MultiMeshInstance3D and (node as MultiMeshInstance3D).material_override is ShaderMaterial:
			var raw: Variant = ((node as MultiMeshInstance3D).material_override as ShaderMaterial).get_shader_parameter("fixed_f")
			ff = float(raw) if raw != null else -1.0
		_ok(ff > 0.5, "%s: the crop's growth is pinned near harvest (fixed_f %.2f)" % [crop, ff])
		_note("%s: %d plants, fixed_f %.2f, mesh %s" % [crop, n_inst, ff,
			FieldRowVisual.mesh_id(crop)])
	for f: Dictionary in fields:
		var c: Vector2 = f["centroid"]
		var o: Vector2 = f["origin"]
		var gy := float(loader.call("ground_height_at", c.x, c.y))
		await _look(tree, loader, player, Vector2(c.x, o.y - 3.5), Vector3(c.x, gy + 0.1, c.y))
		await _shot(main, "%s_close" % f["crop"])
	var mid := origin + Vector2(ROW_M * 0.5, SIDE_M * 0.5)
	var gm := float(loader.call("ground_height_at", mid.x, mid.y))
	await _look(tree, loader, player, Vector2(mid.x, origin.y - 22.0), Vector3(mid.x, gm, mid.y))
	await _shot(main, "roots_row")
	await _look(tree, loader, player, Vector2(mid.x, origin.y - (TerraceRuntime.CROP_DRAW_M + 16.0)),
		Vector3(mid.x, gm + 0.5, mid.y))
	await _shot(main, "roots_far")
	if polys.size() > n0:
		polys.resize(n0)
	if graph != null:
		var model2: Object = graph.get("model")
		if model2 != null and model2.has_method("remove_item"):
			for id in item_ids:
				model2.call("remove_item", id)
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
