extends RefCounted
## The V toolbar's Select tool on GRASS, with REAL clicks (sandbox): a lawn
## patch is painted in open ground near the player; a click on it selects the
## whole patch (outline, its rows in the options bar), the kind picker turns it
## into a meadow, Ctrl+Z turns it back, a drag slides it, Delete removes it.
## The "Blade distance" setting is also checked against the blade rings.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/grass_select_check.gd -Label grass_select -Timeout 600

const HarnessInputScript := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("grass-select %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _count(loader: Node, species: String) -> int:
	var layer: Object = loader.get("_vegetation_layer")
	var bulk: Dictionary = layer.get("bulk")
	return (bulk[species] as Array).size() if bulk.get(species) is Array else 0


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var tb: Control = main.find_child("EditToolbarUI", true, false)
	_ok(loader != null and tb != null, "loader + toolbar")
	if loader == null or tb == null:
		return {"ok": false}
	main.set("time_scale", 0.0)
	main.set("day_time", 14.0)
	var player := main.get_node("Player") as Node3D
	var c := Vector2(player.global_position.x, player.global_position.z - 40.0)
	var gy := float(loader.call("ground_height_at", c.x, c.y))
	var cam := Camera3D.new()
	cam.far = 3000.0
	main.add_child(cam)
	cam.global_position = Vector3(c.x, gy + 60.0, c.y + 30.0)
	cam.look_at(Vector3(c.x, gy, c.y), Vector3.UP)
	main.call("push_camera_claim", "grass_select_check", {"camera_id": cam.get_instance_id()})
	await _frames(tree, 10)
	loader.call("clear_vegetation_in_polygon", VegetationPaint.circle_polygon(c, 60.0, 32))
	var lawn0 := _count(loader, "grass_lawn")
	var field0 := _count(loader, "grass_field")
	loader.call("populate_vegetation", VegetationPaint.circle_polygon(c, 9.0, 24),
		{"preset": int(VegetationPaint.Preset.GRASS_LAWN), "spacing_m": 0.8, "density": 1.0})
	await _frames(tree, 20)
	var n := _count(loader, "grass_lawn") - lawn0
	_ok(n > 50, "a lawn patch was painted (%d records)" % n)
	var vp := main.get_viewport()
	tb.call("open_with_section", "veg")
	await _frames(tree, 3)
	tb.call("_set_active_tool", "veg_select")
	await _frames(tree, 3)
	var on := cam.unproject_position(Vector3(c.x, gy, c.y))
	await HarnessInputScript.mouse_move(vp, on)
	await _frames(tree, 4)
	await HarnessInputScript.click(vp, on)
	await _frames(tree, 6)
	var g: Dictionary = tb.call("picked_grass")
	_ok(not g.is_empty() and str(g.get("kind", "")) == "lawn" and int(g.get("count", 0)) == n,
		"a click on the lawn selects the whole patch (%s of %d)" % [str(g.get("count", 0)), n])
	_ok(float(g.get("area_m2", 0.0)) > 100.0, "its area is told (%.0f m2)" % float(g.get("area_m2", 0.0)))
	var hl: Node = main.find_child("GrassPatchHighlight", true, false)
	_ok(hl != null and (hl as Node3D).visible, "the patch is outlined on the ground")
	_ok(tb.find_child("grass_kind", true, false) != null and tb.find_child("grass_tune", true, false) != null,
		"the options bar shows its kind, Tune look and Delete")
	# Kind: lawn -> meadow, then undo.
	tb.call("set_picked_grass_kind", "meadow")
	await _frames(tree, 8)
	_ok(_count(loader, "grass_lawn") == lawn0 and _count(loader, "grass_field") == field0 + n,
		"the kind picker turns the patch into a meadow")
	_ok(str((tb.call("picked_grass") as Dictionary).get("kind", "")) == "meadow", "and it stays selected as a meadow")
	await HarnessInputScript.key(vp, KEY_Z, true)
	await _frames(tree, 10)
	_ok(_count(loader, "grass_lawn") == lawn0 + n and _count(loader, "grass_field") == field0, "Ctrl+Z turns it back into a lawn")
	# Drag: the whole patch slides.
	await HarnessInputScript.click(vp, on)
	await _frames(tree, 6)
	var drop := cam.unproject_position(Vector3(c.x + 14.0, gy, c.y))
	await HarnessInputScript.drag(vp, on, drop, 14)
	await _frames(tree, 10)
	var moved: Dictionary = tb.call("picked_grass")
	_ok(not moved.is_empty() and absf(float(moved.get("cx", 0.0)) - float(g.get("cx", 0.0)) - 14.0) < 2.0,
		"a drag slides the patch (%.1f m east)" % (float(moved.get("cx", 0.0)) - float(g.get("cx", 0.0))))
	_ok(int(moved.get("count", 0)) == n, "with every record")
	# Delete.
	await HarnessInputScript.key(vp, KEY_DELETE)
	await _frames(tree, 10)
	_ok(_count(loader, "grass_lawn") == lawn0, "Delete removes the patch")
	_ok((tb.call("picked_grass") as Dictionary).is_empty(), "and nothing is selected")
	await HarnessInputScript.key(vp, KEY_Z, true)
	await _frames(tree, 10)
	_ok(_count(loader, "grass_lawn") == lawn0 + n, "Ctrl+Z brings it back")
	# Blade distance.
	var sw: Node = loader.call("sward") if loader.has_method("sward") else null
	if sw != null:
		var a := float(sw.call("_fs"))
		var style: Dictionary = (loader.call("get_vegetation_style") as Dictionary).duplicate(true)
		style["sward_blade_reach"] = 2.0
		loader.call("set_vegetation_style", style, false, false)
		sw.call("invalidate")
		await _frames(tree, 40)
		var b := float(sw.call("_fs"))
		_ok(absf(b - a * 2.0) < 0.01 or absf(b - 2.0) < 0.01, "Blade distance 2 doubles how far blades are drawn (%.2f -> %.2f)" % [a, b])
	loader.call("clear_vegetation_in_polygon", VegetationPaint.circle_polygon(c, 60.0, 32))
	main.call("pop_camera_claim", "grass_select_check")
	cam.queue_free()
	return {"ok": _fails.is_empty(), "failed": _fails}
