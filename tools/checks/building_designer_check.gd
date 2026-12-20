extends RefCounted

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

## House designer on a street house, Mount Vernon (sandbox). Opens a real OSM
## house, places a door and a porch, changes a width, undoes it, places a window
## with a real click, applies, then places a cottage and shoots it at night with
## the windows lit. A planned house shows only the tools the plan leaves.
##
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/building_designer_check.gd -Label building_designer

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("buildingdesigner %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _shot(vp: Viewport, path: String) -> void:
	var img := vp.get_texture().get_image()
	if img == null:
		_ok(false, "shot %s" % path.get_file())
		return
	img.save_png(path)
	_ok(img.get_width() > 8, "shot %s" % path.get_file())


func _ui(main: Node) -> HomeDesignerModal:
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	return layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer != null else null


func _elements(ui: HomeDesignerModal) -> Array:
	var v: Variant = ui.spec().get("elements", [])
	return v as Array if v is Array else []


func _aim(main: Node, at: Vector3) -> void:
	var cam := main.get_viewport().get_camera_3d()
	if cam == null:
		return
	cam.global_position = at + Vector3(14.0, 7.0, 16.0)
	cam.look_at(at + Vector3.UP * 2.0, Vector3.UP)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var label := str(harness.get("_shots_label"))
	if label.is_empty():
		label = "building_designer"
	var dir := "user://screenshots/%s" % label
	DirAccess.make_dir_recursive_absolute(dir)
	var loader := main.find_child("TerrainLoader", true, false)
	_ok(loader != null, "the world has a terrain loader")
	if loader == null:
		print("buildingdesigner %s" % ("PASS" if _fails.is_empty() else "FAIL"))
		return {"ok": _fails.is_empty()}
	var data: Variant = loader.get("_buildings_data")
	var idx := -1
	var centre := Vector2.ZERO
	if data is Array:
		for b in data:
			if not (b is Dictionary):
				continue
			var pts: Variant = (b as Dictionary).get("points", PackedVector2Array())
			if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
				continue
			var c := Vector2.ZERO
			for q in pts:
				c += q
			c /= float((pts as PackedVector2Array).size())
			idx = int((b as Dictionary).get("idx", -1))
			centre = c
			break
	_ok(idx >= 0, "an OSM building is on the map")
	if idx < 0:
		print("buildingdesigner FAIL")
		return {"ok": false}
	var saved: Dictionary = loader.call("get_building_style", idx)
	var hour := float(main.get("day_time"))
	var player := main.find_child("Player", true, false)
	if player != null:
		player.set_process(false)
		player.set_physics_process(false)
	loader.call("open_building_builder", idx)
	await _settle(tree, 25)
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui := layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer != null else null
	_ok(ui != null and ui.is_open() and str(ui.target().get("kind", "")) == "osm",
		"the House designer opened on the street house")
	if ui == null or not ui.is_open():
		print("buildingdesigner FAIL")
		return {"ok": false}
	var ft := ui.facade_tool()
	var before := _elements(ui).size()
	var elems: Array = []
	ft.place_feature("door", 0, 2.0)
	elems = _elements(ui)
	if elems.size() < before + 1:
		for trial in [1.2, 3.4, 5.5, 8.0, 11.0, 15.0]:
			ft.place_feature("door", 0, float(trial))
			elems = _elements(ui)
			if elems.size() >= before + 1:
				break
	ft.place_feature("porch", 0, 4.0)
	elems = _elements(ui)
	_ok(elems.size() >= before + 2, "a door and a porch landed on the wall")
	ft.set_selected_width(1.2)
	elems = _elements(ui)
	var widened := false
	if elems.size() > 0 and elems[elems.size() - 1] is Dictionary:
		widened = is_equal_approx(float((elems[elems.size() - 1] as Dictionary).get("w_m", 0.0)), 1.2)
	_ok(widened, "the selected width changed")
	ui.undo()
	elems = _elements(ui)
	var restored := true
	if elems.size() > 0 and elems[elems.size() - 1] is Dictionary:
		restored = not is_equal_approx(float((elems[elems.size() - 1] as Dictionary).get("w_m", -1.0)), 1.2)
	_ok(restored, "undo put the width back")
	# One REAL click on the wall with the window tool armed.
	await _settle(tree, 20)
	var studio := ui.studio()
	var n_before := _elements(ui).size()
	ft.arm("window")
	var params := BuildingBuilder.resolve_building_params(ui.osm_record(), ui.view_spec())
	var poly: PackedVector2Array = params["poly"]
	var mid := (poly[0] + poly[1]) * 0.5
	var at := Vector3(mid.x, float(params["base_offset_m"]) + 1.5, mid.y)
	var click_at := studio.screen_pos(studio.camera.unproject_position(at))
	await HarnessInput.click(main.get_viewport(), click_at)
	await _settle(tree, 6)
	_ok(_elements(ui).size() == n_before + 1, "a real click on the wall placed a window")
	ft.arm("")
	if studio != null and studio.image() != null:
		studio.image().save_png("%s/studio.png" % dir)
	ui.apply()
	await _settle(tree, 30)
	var applied: Dictionary = loader.call("get_building_style", idx)
	var applied_n: int = (applied.get("elements", []) as Array).size() if applied.get("elements", []) is Array else 0
	_ok(applied_n == _elements(ui).size() and applied_n >= before + 3, "Apply wrote the doors, porch and window to the style layer")
	_ok(not applied.has("plan") and not applied.has("footprint"), "and no plan or outline")
	ui.close()
	var gy := float(loader.call("ground_height_at", centre.x, centre.y))
	var house_at := Vector3(centre.x, gy, centre.y)
	_aim(main, house_at)
	await _settle(tree, 8)
	_shot(main.get_viewport(), "%s/world.png" % dir)
	var spec: Dictionary = BuildingPresets.cottage()
	var lights: Array = spec.get("elements", [])
	lights.append({"type": "light", "style": "sconce", "edge": 0, "u_m": 5.4,
		"v_m": 1.8, "lit": "on", "energy": 1.2})
	spec["elements"] = lights
	var _spot := HouseCheckSpot.free_spot(main, centre)
	var px := _spot.x
	var pz := _spot.y
	var prop_id := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID, {
		"record_extra": {"building_spec": spec},
	}, px, pz, 0.0)
	_ok(not prop_id.is_empty(), "the cottage placed in the world")
	main.set("day_time", 22.0)
	await _settle(tree, 40)
	var py := float(loader.call("ground_height_at", px, pz))
	_aim(main, Vector3(px, py, pz))
	await _settle(tree, 8)
	_shot(main.get_viewport(), "%s/night.png" % dir)
	var glowing := false
	if not prop_id.is_empty():
		var prop := PlacedPropRuntime.find_by_prop_id(main, prop_id) if PlacedPropRuntime else null
		var root: Node = prop if prop != null else null
		if root != null:
			var mi := root.find_child("Mesh", true, false) as MeshInstance3D
			if mi != null:
				for ch in mi.get_children():
					if ch is MeshInstance3D and bool(ch.get_meta("bld_glass", false)):
						var mat := (ch as MeshInstance3D).material_override as ShaderMaterial
						if mat != null and float(mat.get_shader_parameter("lit")) > 0.5:
							glowing = true
							break
	_ok(glowing, "the cottage windows glow at night")
	# F-057 Phase 0: on a planned house only Door and Window leave the builder;
	# the porch tool stays, and Width / Depth / Height / Stories are hidden.
	var planned_spec := HouseSync.apply_plan(BuildingPresets.cottage(),
		HouseDoc.from_footprint(PackedVector2Array([Vector2(-4, -3), Vector2(4, -3), Vector2(4, 3), Vector2(-4, 3)]), 1))
	var _spot_b := HouseCheckSpot.free_spot(main, _spot)
	var plan_id := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID, {
		"record_extra": {"building_spec": planned_spec},
	}, _spot_b.x, _spot_b.y, 0.0)
	_ok(not plan_id.is_empty(), "a house with a floor plan placed")
	await _settle(tree, 20)
	if not plan_id.is_empty():
		loader.call("open_building_builder_for_prop", plan_id)
		await _settle(tree, 25)
		var pui := _ui(main)
		_ok(pui != null and pui.is_open() and pui.has_plan(), "the House designer opened on the planned house")
		var ptool := pui.facade_tool().tool_button("porch") if pui != null else null
		var dtool := pui.facade_tool().tool_button("door") if pui != null else null
		_ok(ptool != null and ptool.visible, "on a planned house the Porch tool is visible")
		_ok(dtool != null and not dtool.visible, "and the Door tool is hidden")
		var wrow := pui.look_panel().row("width") if pui != null else null
		_ok(wrow != null and not wrow.visible, "the Width row is hidden")
		var srow := pui.look_panel().row("stories") if pui != null else null
		_ok(srow != null and not srow.visible, "and so is Stories")
		if pui != null:
			pui.close()
		if loader.has_method("delete_prop_by_id"):
			loader.call("delete_prop_by_id", plan_id)
	if not prop_id.is_empty() and loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", prop_id)
	if saved.is_empty() and loader.has_method("clear_building_style"):
		loader.call("clear_building_style", idx)
	else:
		loader.call("apply_building_style", idx, saved)
	main.set("day_time", hour)
	if player != null:
		player.set_process(true)
		player.set_physics_process(true)
	var ok := _fails.is_empty()
	print("buildingdesigner %s" % ("PASS" if ok else "FAIL"))
	return {"ok": ok}
