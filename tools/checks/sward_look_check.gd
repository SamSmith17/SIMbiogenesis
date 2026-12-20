extends RefCounted

## Lawns and meadows (SwardRuntime) on a REAL world (sandbox, windowed):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/sward_look_check.gd -Label sward_look -Timeout 900
## Paints a 36 x 28 m lawn beside a 44 x 36 m wild meadow on open ground near
## the player (in memory: nothing is saved), then:
##   - every sward shader compiles;
##   - the renderer has blades near the camera and coverage where painted;
##   - shots from eye level, from the lawn's edge low down, a drone and far off,
##     in June, late August and January;
##   - the lawn's height follows the mowing calendar; a lawn node on the graph
##     is given clippings;
##   - an OSM area's ground cover can be set to wheat, to meadow and back;
##   - GPU ms with the grass shown and hidden, alternated.
## Prints one `sward-look` line per assertion. Shots under
## user://screenshots/sward_look/.

const SHADERS := ["sward_blade", "sward_flower", "sward_carpet"]

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("sward-look %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _shot(main: Node, name: String) -> void:
	var img := main.get_viewport().get_texture().get_image()
	if img == null:
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://screenshots/sward_look"))
	img.save_png("user://screenshots/sward_look/%s.png" % name)


func _place(cam: Camera3D, from: Vector3, to: Vector3) -> void:
	cam.global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)


func _gpu_ms(tree: SceneTree, rid: RID, frames: int) -> float:
	var v: Array = []
	for i in frames:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


## Open, fairly level ground near `p`: few trees within 45 m.
func _open_spot(loader: Node, p: Vector3) -> Vector2:
	var best := Vector2(p.x, p.z)
	var best_score := 1e9
	for iz in range(-6, 7):
		for ix in range(-6, 7):
			var x := p.x + float(ix) * 40.0
			var z := p.z + float(iz) * 40.0
			var trees := int(loader.call("forest_trees_within", x, z, 45.0))
			var y0 := float(loader.call("ground_height_at", x, z))
			var slope := absf(float(loader.call("ground_height_at", x + 30.0, z)) - y0) \
				+ absf(float(loader.call("ground_height_at", x, z + 30.0)) - y0)
			var score := float(trees) * 6.0 + slope * 4.0 + Vector2(ix, iz).length()
			if score < best_score:
				best_score = score
				best = Vector2(x, z)
	return best


func _paint(layer: Object, species: String, x0: float, z0: float, w: float, d: float, step: float) -> int:
	var bulk: Dictionary = layer.get("bulk")
	if not (bulk.get(species) is Array):
		bulk[species] = []
	var arr: Array = bulk[species]
	var n := 0
	var row := 0
	var z := z0
	while z <= z0 + d:
		var x := x0 + (step * 0.5 if row % 2 == 1 else 0.0)
		while x <= x0 + w:
			arr.append({"x": x, "z": z, "yaw": 0.0, "scale": 1.0})
			n += 1
			x += step
		z += step * 0.866
		row += 1
	return n


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.get_node_or_null("TerrainLoader")
	_ok(loader != null and loader.has_method("sward"), "the loader has the grass renderer")
	if loader == null or not loader.has_method("sward"):
		return {"ok": false, "fails": _fails}
	for sh: String in SHADERS:
		var s := load("res://vegetation/sward/%s.gdshader" % sh) as Shader
		var n_par := RenderingServer.get_shader_parameter_list(s.get_rid()).size() if s != null else 0
		_ok(n_par > 5, "%s.gdshader compiles (%d parameters)" % [sh, n_par])

	var layer: Object = loader.get("_vegetation_layer")
	_ok(layer != null, "the world has a painted vegetation layer")
	if layer == null:
		return {"ok": false, "fails": _fails}

	var ts0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	main.set("time_scale", 0.0)

	var player := main.get_node_or_null("Player") as Node3D
	var p := player.global_position if player != null else Vector3.ZERO
	var c := _open_spot(loader, p)
	print("sward-look   test ground at %.0f, %.0f (%d trees within 45 m)" % [c.x, c.y,
		int(loader.call("forest_trees_within", c.x, c.y, 45.0))])
	# Lawn to the west, meadow to the east, sharing an edge at x = c.x.
	var n_lawn := _paint(layer, "grass_lawn", c.x - 36.0, c.y - 14.0, 36.0, 28.0, 0.7)
	var n_mead := _paint(layer, "grass_field", c.x + 0.5, c.y - 18.0, 44.0, 36.0, 0.8)
	print("sward-look   painted %d lawn and %d meadow records" % [n_lawn, n_mead])
	loader.call("_ensure_sward")
	var sw: Node3D = loader.call("sward")
	_ok(sw != null, "SwardRuntime exists under Terrain")
	if sw == null:
		return {"ok": false, "fails": _fails}
	sw.call("invalidate")

	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.fov = 60.0
	main.add_child(cam)
	main.call("push_camera_claim", "sward_look_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var gy := float(loader.call("ground_height_at", c.x, c.y))
	var mid := Vector3(c.x, gy, c.y)
	var views := {
		# On the lawn, looking east into the meadow.
		"eye": [Vector3(c.x - 12.0, float(loader.call("ground_height_at", c.x - 12.0, c.y)) + 1.7, c.y), mid + Vector3(14.0, 0.6, 2.0)],
		# Low at the lawn's edge.
		"low": [Vector3(c.x - 3.0, float(loader.call("ground_height_at", c.x - 3.0, c.y + 3.0)) + 0.45, c.y + 3.0), mid + Vector3(6.0, 0.4, -2.0)],
		# Standing in the meadow.
		"in_meadow": [Vector3(c.x + 20.0, float(loader.call("ground_height_at", c.x + 20.0, c.y)) + 1.7, c.y), mid + Vector3(40.0, 0.5, -8.0)],
		# Looking down the lawn.
		"lawn": [Vector3(c.x - 34.0, float(loader.call("ground_height_at", c.x - 34.0, c.y - 10.0)) + 1.7, c.y - 10.0), mid + Vector3(-6.0, 0.0, 6.0)],
		"drone": [mid + Vector3(-10.0, 28.0, 46.0), mid + Vector3(4.0, 0.0, 0.0)],
		"far": [mid + Vector3(-60.0, 60.0, 170.0), mid],
	}

	var seasons := [["june", 6, 20, 13.0], ["august", 8, 28, 16.0], ["january", 1, 15, 13.0]]
	var lawn_heights := {}
	for se in seasons:
		main.set("month", int(se[1]))
		main.set("day", int(se[2]))
		main.set("day_time", float(se[3]))
		for vn in views.keys():
			_place(cam, views[vn][0], views[vn][1])
			await _secs(tree, 0.4)
			var guard := 0
			while bool(sw.call("is_busy")) and guard < 400:
				await tree.process_frame
				guard += 1
			await _secs(tree, 1.2)
			_shot(main, "%s_%s" % [se[0], vn])
			if str(se[0]) == "june" and vn == "eye":
				var st: Dictionary = sw.call("state")
				print("sward-look   state: %s" % str(st))
				_ok(int(st.get("tufts", 0)) > 500, "blades stand near the camera (%d tufts, %d triangles)" % [
					int(st.get("tufts", 0)), int(st.get("tris", 0))])
				_ok(int(st.get("tris", 0)) < 900000, "under 900k blade triangles (%d)" % int(st.get("tris", 0)))
				_ok(float(sw.call("cover_at", c.x - 10.0, c.y, "lawn")) > 0.7, "lawn where it was painted")
				_ok(float(sw.call("cover_at", c.x + 20.0, c.y, "meadow")) > 0.7, "meadow where it was painted")
				_ok(float(sw.call("cover_at", c.x + 20.0, c.y + 60.0, "meadow")) < 0.1, "none where nothing was painted")
		var lat := float(main.get("latitude"))
		var style: Dictionary = loader.call("get_vegetation_style")
		var now_h := float(main.call("get_absolute_hours"))
		var lk := GrassSward.state_at("lawn", style, lat, now_h)
		var mk := GrassSward.state_at("meadow", style, lat, now_h)
		lawn_heights[se[0]] = float(lk["height_m"])
		print("sward-look   %s: lawn %.1f cm (%.0f days since mown), meadow %.0f cm, cure %.2f, flowers %.2f" % [
			se[0], float(lk["height_m"]) * 100.0, float(lk["since_cut_d"]), float(mk["height_m"]) * 100.0,
			float(mk["cure"]), float(mk["flower"])])
	_ok(float(lawn_heights["june"]) < 0.13, "a June lawn is kept short (%.1f cm)" % (float(lawn_heights["june"]) * 100.0))

	# The old mats are gone.
	var terrain := main.get_node_or_null("Terrain")
	var old_mats := 0
	for root_name in ["Vegetation", "AutoVegetation"]:
		var r := terrain.get_node_or_null(root_name) if terrain != null else null
		if r == null:
			continue
		for ch in r.get_children():
			if str(ch.name).contains("grass_"):
				old_mats += 1
	loader.call("_rebuild_vegetation")
	await _secs(tree, 1.0)
	for root_name in ["Vegetation", "AutoVegetation"]:
		var r2 := terrain.get_node_or_null(root_name) if terrain != null else null
		if r2 == null:
			continue
		for ch in r2.get_children():
			if str(ch.name).contains("grass_") and not ch.is_queued_for_deletion():
				old_mats += 1
	_ok(old_mats == 0, "no old grass mats are drawn (%d)" % old_mats)

	# GPU cost: grass shown against hidden, from the eye view in June.
	main.set("month", 6)
	main.set("day", 20)
	main.set("day_time", 13.0)
	var rid := main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for vn in ["eye", "in_meadow", "drone"]:
		_place(cam, views[vn][0], views[vn][1])
		await _secs(tree, 2.0)
		var on_v: Array = []
		var off_v: Array = []
		for k in 4:
			sw.visible = true
			await _secs(tree, 0.3)
			on_v.append(await _gpu_ms(tree, rid, 40))
			sw.visible = false
			await _secs(tree, 0.3)
			off_v.append(await _gpu_ms(tree, rid, 40))
		sw.visible = true
		on_v.sort()
		off_v.sort()
		var cost := float(on_v[2]) - float(off_v[2])
		print("sward-look   GPU %s: grass on %.2f ms, off %.2f ms, cost %.2f ms" % [vn, float(on_v[2]), float(off_v[2]), cost])
		_ok(cost < 4.0, "%s view: the grass costs under 4 ms of GPU (%.2f)" % [vn, cost])

	# Graph: painted lawn as a node that gives clippings.
	if loader.has_method("add_painted_grass_to_graph"):
		var listed: Array = loader.call("grass_not_on_graph")
		_ok(listed.size() >= 2, "painted lawn and meadow are offered to the graph (%d rows)" % listed.size())
		_ok(bool(loader.call("add_painted_grass_to_graph", "lawn")), "the painted lawn became a graph node")
		var graph: Node = loader.call("_find_system_graph_view")
		var model: Object = graph.get("model") if graph != null else null
		var node := {}
		if model != null:
			for it in model.get("items"):
				if it is Dictionary and str(((it as Dictionary).get("specs", {}) as Dictionary).get("osm_tag", "")) == "painted_lawn":
					node = it
		_ok(not node.is_empty() and (node.get("specs", {}) as Dictionary).has("sward_id"), "the node is a lawn (sward_id)")
		if not node.is_empty():
			print("sward-look   lawn node: %.0f m2" % float((node["specs"] as Dictionary).get("area_m2", 0.0)))
			main.set("time_scale", 2.0)  # 2 sim-h a second
			await _secs(tree, 9.0)
			main.set("time_scale", 0.0)
			var specs: Dictionary = {}
			for it in model.get("items"):
				if it is Dictionary and str((it as Dictionary).get("id", "")) == str(node.get("id", "")):
					specs = (it as Dictionary).get("specs", {})
			print("sward-look   lawn node after a while: %s | left %.2f kg, standing %.1f kg, height %.3f m" % [
				str(specs.get("display_value", "")), float(specs.get("clippings_left_kg", 0.0)),
				float(specs.get("standing_kg", 0.0)), float(specs.get("sward_height_m", 0.0))])
			_ok(float(specs.get("standing_kg", 0.0)) > 0.0, "the lawn node reports its standing biomass")

	# Field tool: an OSM area's cover.
	var polys: Variant = (loader.get("_auto_veg_data") as Dictionary).get("polygons", [])
	var idx := -1
	if polys is Array:
		for i in (polys as Array).size():
			var k := str(((polys as Array)[i] as Dictionary).get("kind", ""))
			if k in ["grass_field", "grass_lawn", "farmland"]:
				idx = i
				break
	if idx < 0:
		print("sward-look   NOTE: this map has no grass or farmland area: the cover picker was not tested")
	else:
		var choices: Array = loader.call("area_cover_choices")
		var has_wheat := false
		for ch in choices:
			if str(ch[0]) == "wheat":
				has_wheat = true
		_ok(has_wheat, "the cover choices offer wheat (%d choices)" % choices.size())
		var was := str(loader.call("area_cover", idx))
		_ok(bool(loader.call("set_area_cover", idx, "wheat")), "an area can be set to wheat")
		_ok(str(loader.call("area_cover", idx)) == "wheat", "it reads back as wheat (%s)" % str(loader.call("area_cover", idx)))
		_ok(bool(loader.call("set_area_cover", idx, "meadow")), "and to a wild meadow")
		_ok(str(loader.call("area_cover", idx)) == "meadow" and (loader.call("sward_areas") as Array).size() >= 1,
			"it is a meadow the renderer draws")
		loader.call("set_area_cover", idx, was if was in ["lawn", "meadow", "hay"] else "")

	# Put it back.
	main.call("pop_camera_claim", "sward_look_check")
	cam.queue_free()
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	RenderStylePrefs.set_style(style0)
	main.call("set_absolute_hours", h0)
	main.set("time_scale", ts0)
	return {"ok": _fails.is_empty(), "fails": _fails}
