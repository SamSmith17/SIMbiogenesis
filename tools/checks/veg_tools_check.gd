extends RefCounted

## The V toolbar's Place shape, Select (click / drag / double-click) and the
## three-click rectangle, with REAL clicks through the viewport (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/veg_tools_check.gd -Label veg_tools -Timeout 600
## Looks down on ground near the player. Paint + Place: one click sets one
## plant of the chosen species exactly under the pointer. Select: a click
## selects it and opens nothing, a drag moves it, Ctrl+Z puts it back, a double
## click opens Tune look for it. Rect: three clicks fill a rectangle that is
## not lined up with the map. Shots under screenshots\veg_tools\.

const HarnessInputScript := preload("res://core/terrain/harness/harness_input.gd")
const GestureScript := preload("res://scenes/ui/toolbar/shape_gesture_controller.gd")

var _fails: Array = []
var _dir := "user://screenshots/veg_tools"


func _ok(cond: bool, what: String) -> void:
	print("veg-tools %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _xz(v: Variant) -> Vector2:
	return Vector2((v as Vector3).x, (v as Vector3).z)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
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
	main.call("push_camera_claim", "veg_tools_check", {"camera_id": cam.get_instance_id()})
	await _frames(tree, 10)
	var layer: Object = loader.get("_vegetation_layer")
	_ok(layer != null, "the world has a painted vegetation layer")
	if layer == null:
		return {"ok": false}
	# Clear what stands there, so every plant found below is this check's.
	loader.call("clear_vegetation_in_polygon", VegetationPaint.circle_polygon(c, 60.0, 32))
	await _frames(tree, 5)
	var vp := main.get_viewport()
	var size := vp.get_visible_rect().size
	var st: Object = tb.get("_state")
	tb.call("open_with_section", "veg")
	await _frames(tree, 3)
	_ok((st.call("tool_def", "veg_place") as Dictionary).is_empty(), "there is no separate Place tool")

	# --- Paint + Place: one plant of the chosen species, exactly there -------
	tb.call("_set_active_tool", "veg_paint")
	st.call("set_veg_family", "deciduous")
	st.call("set_veg_species", "maple")
	tb.call("_set_shape", "point")
	await _frames(tree, 3)
	_ok(str(st.call("shape_for", "veg_paint")) == "point", "Paint is on its Place shape")
	var spots := [Vector2(size.x * 0.42, size.y * 0.55), Vector2(size.x * 0.55, size.y * 0.47)]
	var placed_at: Array = []
	for sp: Vector2 in spots:
		var want: Variant = tb.call("_pick_at", sp)
		if not (want is Vector3):
			_ok(false, "the click spot hits the ground")
			continue
		var before: int = ((layer.get("bulk") as Dictionary).get("maple", []) as Array).size()
		await HarnessInputScript.click(vp, sp)
		await _frames(tree, 6)
		var after: int = ((layer.get("bulk") as Dictionary).get("maple", []) as Array).size()
		_ok(after == before + 1, "one click placed exactly one maple (%d -> %d)" % [before, after])
		var d: Dictionary = layer.call("nearest_plant", _xz(want), 2.0)
		var off := INF if d.is_empty() else Vector2(float(d["x"]), float(d["z"])).distance_to(_xz(want))
		# One screen pixel is about 5 cm of ground from this camera.
		_ok(off < 0.12, "it stands under the pointer (%.3f m off)" % off)
		_ok(str(d.get("species", "")) == "maple", "it is the chosen species (%s)" % str(d.get("species", "")))
		placed_at.append(_xz(want))
	st.call("set_veg_species", "douglas_fir")
	st.call("set_veg_family", "pine")
	st.call("set_veg_species", "douglas_fir")
	var sp3 := Vector2(size.x * 0.62, size.y * 0.6)
	var want3: Variant = tb.call("_pick_at", sp3)
	await HarnessInputScript.click(vp, sp3)
	await _frames(tree, 6)
	var d3: Dictionary = layer.call("nearest_plant", _xz(want3), 0.5) if want3 is Vector3 else {}
	_ok(str(d3.get("species", "")) == "douglas_fir", "another species places that species (%s)" % str(d3.get("species", "")))
	await _frames(tree, 20)
	vp.get_texture().get_image().save_png("%s/placed.png" % _dir)
	if placed_at.is_empty():
		return {"ok": false}

	# --- Select: click, drag, undo, double-click ---------------------------
	tb.call("_set_active_tool", "veg_select")
	await _frames(tree, 3)
	var tree_xz: Vector2 = placed_at[0]
	var ty := float(loader.call("ground_height_at", tree_xz.x, tree_xz.y))
	var on_tree := cam.unproject_position(Vector3(tree_xz.x, ty + 3.0, tree_xz.y))
	var tune: Control = loader.get("_vegetation_preview_ui")
	await HarnessInputScript.click(vp, on_tree)
	await _frames(tree, 6)
	var picked: Dictionary = tb.get("_picked_plant")
	_ok(not picked.is_empty() and Vector2(float(picked.get("x", 1e9)), float(picked.get("z", 1e9))).distance_to(tree_xz) < 0.1,
		"a click selects the plant under the pointer")
	_ok(tune == null or not tune.visible, "a single click opens nothing")
	var marker: Node3D = loader.get("_veg_hover_marker")
	_ok(marker != null and marker.visible, "the selected plant is ringed")
	vp.get_texture().get_image().save_png("%s/selected.png" % _dir)
	var drop := Vector2(size.x * 0.3, size.y * 0.42)
	var drop_w: Variant = tb.call("_pick_at", drop)
	await HarnessInputScript.drag(vp, on_tree, drop, 14)
	await _frames(tree, 8)
	var moved: Dictionary = layer.call("nearest_plant", _xz(drop_w), 1.0) if drop_w is Vector3 else {}
	var moff := INF if moved.is_empty() else Vector2(float(moved["x"]), float(moved["z"])).distance_to(_xz(drop_w))
	_ok(moff < 0.12 and str(moved.get("species", "")) == "maple", "a drag sets the plant down under the pointer (%.3f m off)" % moff)
	_ok((layer.call("nearest_plant", tree_xz, 0.5) as Dictionary).is_empty(), "nothing is left where it stood")
	_ok(tune == null or not tune.visible, "a drag opens nothing")
	vp.get_texture().get_image().save_png("%s/moved.png" % _dir)
	await HarnessInputScript.key(vp, KEY_Z, true)
	await _frames(tree, 8)
	var back: Dictionary = layer.call("nearest_plant", tree_xz, 0.15)
	if back.is_empty():
		print("veg-tools: after Ctrl+Z: can undo %s, plant near the drop %s, near the start %s" % [
			str(loader.call("can_undo_vegetation")), str(layer.call("nearest_plant", _xz(drop_w), 1.0)),
			str(layer.call("nearest_plant", tree_xz, 3.0))])
	_ok(not back.is_empty(), "Ctrl+Z puts it back")
	# Double click: a plain click, then the double press.
	await HarnessInputScript.click(vp, on_tree)
	await _frames(tree, 2)
	await HarnessInputScript.click(vp, on_tree, true)
	await _frames(tree, 20)
	_ok(tune != null and tune.visible and bool(tune.call("is_instance_mode")), "a double click opens Tune look for that plant")
	vp.get_texture().get_image().save_png("%s/tune.png" % _dir)
	if tune != null and tune.visible:
		tune.call("close")
	await _frames(tree, 5)

	# --- Rect: three clicks, at an angle to the map ------------------------
	tb.call("_set_active_tool", "veg_paint")
	st.call("set_veg_family", "shrub")
	tb.call("_set_shape", "rect")
	st.call("set_tool_param", "veg_paint", "density", 2.0)
	await _frames(tree, 3)
	var ra := Vector2(size.x * 0.40, size.y * 0.72)
	var rb := Vector2(size.x * 0.62, size.y * 0.84)
	var rc := Vector2(size.x * 0.70, size.y * 0.70)
	var wa: Variant = tb.call("_pick_at", ra)
	var wb: Variant = tb.call("_pick_at", rb)
	var wc: Variant = tb.call("_pick_at", rc)
	_ok(wa is Vector3 and wb is Vector3 and wc is Vector3, "the three corners hit the ground")
	if wa is Vector3 and wb is Vector3 and wc is Vector3:
		var rect: PackedVector2Array = GestureScript.rect_from(_xz(wa), _xz(wb), _xz(wc))
		var side := _xz(wb) - _xz(wa)
		var ang := absf(rad_to_deg(atan2(side.y, side.x)))
		_ok(fmod(ang, 90.0) > 10.0 and fmod(ang, 90.0) < 80.0, "the first side is at an angle to the map (%.0f degrees)" % ang)
		var count := func() -> int:
			var n := 0
			var bulk: Dictionary = layer.get("bulk")
			for k in bulk.keys():
				for r in (bulk[k] as Array):
					if Geometry2D.is_point_in_polygon(Vector2(float(r["x"]), float(r["z"])), rect):
						n += 1
			return n
		var outside := func() -> int:
			var big := Geometry2D.offset_polygon(rect, 1.0)
			var n := 0
			var bulk: Dictionary = layer.get("bulk")
			for k in ["shrub", "salal", "blackberry", "sword_fern", "bracken"]:
				for r in (bulk.get(k, []) as Array):
					var q := Vector2(float(r["x"]), float(r["z"]))
					if q.distance_to(c) < 55.0 and (big.is_empty() or not Geometry2D.is_point_in_polygon(q, big[0])):
						n += 1
			return n
		var n0 := int(count.call())
		await HarnessInputScript.click(vp, ra)
		await _frames(tree, 3)
		var g: Object = tb.get("_gesture")
		_ok((g.call("rect_points") as PackedVector2Array).size() == 1 and int(count.call()) == n0, "the first click sets a corner and plants nothing")
		await HarnessInputScript.click(vp, rb)
		await _frames(tree, 3)
		_ok((g.call("rect_points") as PackedVector2Array).size() == 2 and int(count.call()) == n0, "the second click sets the side and plants nothing")
		await HarnessInputScript.mouse_move(vp, rc)
		await _frames(tree, 4)
		_ok((g.call("preview_world") as PackedVector2Array).size() == 4, "the rectangle follows the pointer")
		vp.get_texture().get_image().save_png("%s/rect_preview.png" % _dir)
		await HarnessInputScript.click(vp, rc)
		await _frames(tree, 12)
		var n1 := int(count.call())
		_ok(n1 > n0 + 3, "the third click fills the rectangle (%d plants)" % (n1 - n0))
		_ok(int(outside.call()) == 0, "nothing is planted outside it (%d)" % int(outside.call()))
		_ok(not bool(g.call("has_pending")), "the rectangle is finished")
		await _frames(tree, 20)
		vp.get_texture().get_image().save_png("%s/rect_filled.png" % _dir)
		# Esc steps back a corner.
		await HarnessInputScript.click(vp, ra)
		await HarnessInputScript.click(vp, rb)
		await _frames(tree, 2)
		tb.call("_escape_step")
		_ok((g.call("rect_points") as PackedVector2Array).size() == 1, "Esc steps back one corner")
		tb.call("_escape_step")
		_ok(not bool(g.call("has_pending")), "Esc again drops the rectangle")

	tb.call("_exit_mode")
	main.call("pop_camera_claim", "veg_tools_check")
	cam.queue_free()
	print("veg-tools: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "failures": _fails}
