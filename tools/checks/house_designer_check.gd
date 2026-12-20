extends RefCounted

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

## F-057 slice 1 on a REAL world (sandbox): one window for a street, a placed or a
## new house. REAL clicks and keys through HarnessInput.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_designer_check.gd -Label house_designer -Timeout 900
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   1. A street house: the crosshair on it, a REAL B key opens the designer on
##      the osm target (3D tab). A style and a roof pitch, two Ctrl+Z, Apply:
##      the style layer holds them and the street is still two surfaces a block and
##      leaves the house out. Reset to the map clears the entry.
##   2. People: the space type goes to SpaceRegistry, never to the style layer.
##   3. Photos: the tab says something (thumbnails, or why there are none).
##   4. Swap for a model: the house becomes a model prop; deleting it brings the
##      house back.
##   5. A cottage with no plan is placed and opened through DesignerRegistry
##      (straight into the House designer, on its 3D tab, no Building Builder).
##      The Plan tab offers Draw the floor plan: a REAL click gives four walls.
##      A wall is drawn with two clicks, the wall colour changed, then Ctrl+Z
##      undoes the colour then the wall, Ctrl+Y brings both back, Apply once:
##      the record has the plan and the colour.
##   6. A new design from the Library path: the Farmhouse style from the look
##      rows, Apply puts the placement ghost up, cancel puts it away.
##   UiAudit at every stop (0 errors). Removes what it placed.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("housedesigner %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _pt(ui: HomeDesignerModal, p: Vector2) -> Vector2:
	var cv := ui.canvas()
	return cv.get_global_transform() * cv.to_screen(p)


func _click(vp: Viewport, tree: SceneTree, c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
		p = p.get_parent()
	await _frames(tree, 3)
	await HarnessInput.click(vp, HarnessInput.center_of(c))
	await _frames(tree, 5)


func _audit(vp: Viewport, what: String) -> void:
	var audit := UiAudit.run(vp)
	print("housedesigner: ui audit (%s) - %s" % [what, UiAudit.summary_line(audit)])
	_ok(int(audit.get("errors", 0)) == 0, "%s has no UI audit errors" % what)


func _ui(main: Node) -> HomeDesignerModal:
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	return layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer != null else null


## Picks an item of an option by its meta (the popup's rows are not clicked).
func _pick(tree: SceneTree, ob: OptionButton, meta: Variant) -> void:
	for i in ob.item_count:
		if ob.get_item_metadata(i) == meta:
			ob.select(i)
			ob.item_selected.emit(i)
	await _frames(tree, 3)


func _face(player: CharacterBody3D, at: Vector3) -> void:
	var cam := player.get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
	var dir := at - eye
	player.rotation.y = atan2(-dir.x, -dir.z)
	if cam != null:
		cam.rotation.x = atan2(dir.y, Vector2(dir.x, dir.z).length())


## The most surfaces any street block has, and the vertices of them all.
func _surfaces(root: Node) -> Dictionary:
	var n := 0
	var verts := 0
	for m in BuildingBuilder.block_meshes(root.get_node_or_null("Terrain/Buildings")):
		n = maxi(n, m.mesh.get_surface_count())
		for k in m.mesh.get_surface_count():
			verts += (m.mesh.surface_get_arrays(k)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	return {"surfaces": n, "verts": verts}


## The nearest unstyled, unreplaced map house of 45 to 220 square metres.
func _pick_street_house(loader: Node, p0: Vector3) -> Dictionary:
	var best := {}
	var best_d := INF
	for item: Variant in loader.call("get_osm_buildings"):
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var pts: PackedVector2Array = d.get("points", PackedVector2Array())
		var idx := int(d.get("idx", -1))
		if pts.size() < 4 or idx < 0:
			continue
		var area := BuildingBuilder.footprint_area_m2(pts)
		if area < 45.0 or area > 220.0 or bool(loader.call("is_building_replaced", idx)):
			continue
		if not (loader.call("get_building_style", idx) as Dictionary).is_empty():
			continue
		var c := Vector2.ZERO
		for q in pts:
			c += q
		c /= float(pts.size())
		var dist := c.distance_to(Vector2(p0.x, p0.z))
		if dist < best_d:
			best_d = dist
			best = {"idx": idx, "centre": c}
	return best


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	main.set("time_scale", 0.0)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var player := main.get_node_or_null("Player") as CharacterBody3D
	_ok(loader != null and player != null, "a TerrainLoader world with a player")
	if loader == null or player == null:
		return {"ok": false, "fails": _fails}
	if main.has_method("settlement_view_open") and bool(main.call("settlement_view_open")):
		(main.get("settlement_view") as Node).call("close")
		await _frames(tree, 20)

	await _street_steps(main, loader, player, vp, tree)

	# --- 5. A placed cottage with no plan.
	var p0 := player.global_position
	var cottage := BuildingPresets.cottage()
	var _spot := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z))
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": cottage, "collision_enabled": true}}, _spot.x, _spot.y, 0.0)
	_ok(not pid.is_empty(), "a cottage placed")
	await _frames(tree, 20)
	var err := DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 25)
	_ok(err == "", "the registry opens the building designer (%s)" % err)
	var ui := _ui(main)
	_ok(ui != null and ui.is_open(), "the House designer is open on the placed cottage")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	_ok(str(ui.target().get("kind", "")) == "prop" and str(ui.target().get("prop_id", "")) == pid, "its target is that prop")
	_ok(not ui.has_plan(), "the cottage has no floor plan")
	_ok(ui.find_child("exterior_look", true, false) == null, "there is no Exterior look button any more")
	_ok(ui.studio() != null and ui.studio().visible, "it opens on the 3D tab")
	await _shot(vp, "10_open_3d")
	await _audit(vp, "the 3D tab of an unplanned house")
	var look := ui.look_panel()
	_ok(look != null and look.row("wall_color") != null and look.row("roof_material") != null, "the Look rows are in the right column")
	_ok(look.row("width") != null and look.row("width").visible, "an unplanned house shows its Width row")
	var tools_btn := ui.facade_tool().tool_button("door")
	_ok(tools_btn != null and tools_btn.visible, "the door tool is offered without a plan")

	# Draw the floor plan: a real click on the Plan tab, then on its button.
	await _click(vp, tree, ui.find_child("tab_plan", true, false) as Button)
	var draw_btn := ui.find_child("draw_floor_plan", true, false) as Button
	_ok(draw_btn != null and draw_btn.is_visible_in_tree(), "the Plan tab offers Draw the floor plan")
	if draw_btn == null:
		return {"ok": false, "fails": _fails}
	var undo0 := ui.undo_depth()
	await _click(vp, tree, draw_btn)
	await _frames(tree, 20)
	_ok(ui.has_plan() and ui.canvas().visible, "Draw the floor plan gives it a plan")
	_ok(ui.undo_depth() == undo0 + 1, "and is one undo step")
	var plan0 := HouseDoc.storey(ui.doc(), 0)
	_ok((plan0["walls"] as Dictionary).size() == 4 and HousePlan.rooms(plan0).size() == 1, "four walls, one room")
	_ok(not ui.look_panel().row("width").visible, "a house with a plan has no Width row")
	ui.canvas().fit()
	await _frames(tree, 6)
	await _shot(vp, "11_plan_drawn")
	await _audit(vp, "the drawn plan")

	# A wall by two clicks.
	var shell := ui.shell()
	var folded := shell.is_folded()
	if folded:
		shell.show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button("wall")))
	if folded:
		shell.hide_left_popup()
	await _frames(tree, 4)
	var before_wall := ui.undo_depth()
	await HarnessInput.click(vp, _pt(ui, Vector2(0.0, -2.9)))
	await HarnessInput.click(vp, _pt(ui, Vector2(0.0, 2.9)))
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _frames(tree, 6)
	var walls_now := (HouseDoc.storey(ui.doc(), 0)["walls"] as Dictionary).size()
	_ok(walls_now > 4, "a wall drawn with two clicks (%d walls; it splits the walls it meets)" % walls_now)
	_ok(ui.undo_depth() > before_wall, "the wall is an undo step")

	# The wall colour, through the Look rows (the colour popup is not driven).
	var picker := look.reveal("wall_color") as ColorPickerButton
	_ok(picker != null, "the Wall colour row is a colour picker")
	if picker == null:
		return {"ok": false, "fails": _fails}
	await _frames(tree, 3)
	var old_wall: Variant = ui.spec().get("wall_color")
	var red := Color(0.8, 0.2, 0.2)
	picker.color = red
	picker.color_changed.emit(red)
	await _frames(tree, 4)
	_ok(ui.spec().get("wall_color") is Color and (ui.spec()["wall_color"] as Color).is_equal_approx(red), "the wall colour is in the spec")

	# One undo stack: the colour goes first, then the wall.
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 6)
	_ok(not (ui.spec().get("wall_color") is Color), "Ctrl+Z takes the colour back")
	_ok((HouseDoc.storey(ui.doc(), 0)["walls"] as Dictionary).size() == walls_now, "and the wall is still there")
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 6)
	_ok((HouseDoc.storey(ui.doc(), 0)["walls"] as Dictionary).size() == 4, "the second Ctrl+Z takes the wall back")
	_ok(ui.spec().get("wall_color") == old_wall, "the original wall colour is back")
	await HarnessInput.key(vp, KEY_Y, true)
	await _frames(tree, 6)
	await HarnessInput.key(vp, KEY_Y, true)
	await _frames(tree, 6)
	_ok((HouseDoc.storey(ui.doc(), 0)["walls"] as Dictionary).size() == walls_now, "Ctrl+Y brings the wall back")
	_ok(ui.spec().get("wall_color") is Color, "and the colour")

	# Apply once.
	await _click(vp, tree, ui.find_child("apply", true, false) as Button)
	await _frames(tree, 10)
	var rec := PlacedPropService.get_prop_record(main, pid)
	var bs: Dictionary = rec.get("building_spec", {}) if rec.get("building_spec") is Dictionary else {}
	_ok(HouseSync.has_plan(bs), "Apply wrote the plan into the record")
	_ok(bs.get("wall_color") is Color and (bs["wall_color"] as Color).is_equal_approx(red), "and the wall colour")
	_ok((HouseDoc.storey(bs["plan"], 0)["walls"] as Dictionary).size() == walls_now, "and the new wall")
	await _audit(vp, "the applied house")
	ui.close()
	await _frames(tree, 6)

	# --- 6. A new design.
	var err2 := DesignerRegistry.open("building", tree, {})
	await _frames(tree, 25)
	_ok(err2 == "", "the registry opens a new design (%s)" % err2)
	ui = _ui(main)
	_ok(ui != null and ui.is_open() and str(ui.target().get("kind", "")) == "new", "the House designer is open on a new design")
	if ui == null or not ui.is_open():
		loader.call("delete_prop_by_id", pid)
		return {"ok": false, "fails": _fails}
	_ok(ui.has_plan(), "a new design starts with a plan")
	_ok(ui.shell().find_child("start_cottage", true, false) != null, "Start from lists the built-in houses")
	look = ui.look_panel()
	var style := look.reveal("street_style") as OptionButton
	await _frames(tree, 3)
	await _pick(tree, style, "farmhouse")
	_ok(str(ui.spec().get("street_style", "")) == "farmhouse", "the Farmhouse style is picked")
	_ok(style.get_item_text(style.selected) == BuildingStylePacks.label("farmhouse"), "the row reads %s" % BuildingStylePacks.label("farmhouse"))
	await _shot(vp, "20_new_farmhouse")
	await _audit(vp, "a new design")
	await _click(vp, tree, ui.find_child("apply", true, false) as Button)
	await _frames(tree, 15)
	_ok(not ui.is_open(), "Apply closes the designer on a new design")
	var ghost: Variant = PlacedPropService._ghost_node
	_ok(ghost is Node3D and is_instance_valid(ghost), "the placement ghost is up")
	await _shot(vp, "21_ghost")
	PlacedPropService.cancel_placement()
	await _frames(tree, 5)
	var ghost2: Variant = PlacedPropService._ghost_node
	_ok(not (ghost2 is Node3D and is_instance_valid(ghost2)), "cancelling puts the ghost away")

	loader.call("delete_prop_by_id", pid)
	await _frames(tree, 5)
	return {"ok": _fails.is_empty(), "fails": _fails}


## Steps 1 to 4: a street house.
func _street_steps(main: Node, loader: Node, player: CharacterBody3D, vp: Viewport, tree: SceneTree) -> void:
	var house := _pick_street_house(loader, player.global_position)
	_ok(not house.is_empty(), "an unstyled map house of 45 to 220 square metres")
	if house.is_empty():
		return
	var idx := int(house["idx"])
	var cen: Vector2 = house["centre"]
	var street_before := _surfaces(main)
	var gy := float(loader.call("_ground_height_at", cen.x, cen.y))
	player.global_position = Vector3(cen.x, gy + 0.5, cen.y + 16.0)
	player.velocity = Vector3.ZERO
	await _frames(tree, 40)
	_face(player, Vector3(cen.x, gy, cen.y))
	var focused := false
	for _i in 60:
		await HarnessInput.mouse_move(vp, vp.get_visible_rect().size * 0.5, true)
		await tree.physics_frame
		if int(loader.call("get_building_focus_idx")) == idx:
			focused = true
			break
	_ok(focused, "the crosshair is on the street house")
	if not focused:
		return
	# 1. The real B key.
	HarnessInput.action_key("building_builder", true)
	await _frames(tree, 2)
	HarnessInput.action_key("building_builder", false)
	await _frames(tree, 30)
	var ui := _ui(main)
	_ok(ui != null and ui.is_open() and str(ui.target().get("kind", "")) == "osm" and int(ui.target().get("building_idx", -1)) == idx,
		"B opens the House designer on the street house")
	if ui == null or not ui.is_open():
		return
	_ok(ui.studio() != null and ui.studio().visible, "it opens on the live 3D tab")
	_ok(not ui.has_plan() and ui.find_child("reset_map", true, false) != null, "no plan, and a Reset to the map button")
	await _shot(vp, "01_street_open")
	await _audit(vp, "a street house")
	var look := ui.look_panel()
	var style := look.reveal("street_style") as OptionButton
	await _frames(tree, 3)
	var depth0 := ui.undo_depth()
	await _pick(tree, style, "craftsman")
	var pitch := look.reveal("roof_pitch") as HSlider
	pitch.drag_started.emit()
	pitch.value = 41.0
	pitch.drag_ended.emit(true)
	await _frames(tree, 4)
	_ok(str(ui.spec().get("street_style", "")) == "craftsman" and is_equal_approx(float(ui.spec().get("roof_pitch_deg", 0.0)), 41.0),
		"the style and the pitch are in the spec")
	_ok(ui.undo_depth() == depth0 + 2, "each is one undo step")
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 4)
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 4)
	_ok(not ui.spec().has("roof_pitch_deg") and not ui.spec().has("street_style"), "two Ctrl+Z put both back")
	await HarnessInput.key(vp, KEY_Y, true)
	await _frames(tree, 4)
	await HarnessInput.key(vp, KEY_Y, true)
	await _frames(tree, 4)
	await _click(vp, tree, ui.find_child("apply", true, false) as Button)
	await _frames(tree, 30)
	var written: Dictionary = loader.call("get_building_style", idx)
	_ok(str(written.get("street_style", "")) == "craftsman" and is_equal_approx(float(written.get("roof_pitch_deg", 0.0)), 41.0),
		"Apply wrote the style and the pitch to the style layer")
	_ok(not written.has("plan") and not written.has("footprint"), "and no plan or outline")
	var after := _surfaces(main)
	_ok(int(after["verts"]) < int(street_before["verts"]) and int(after["surfaces"]) <= 2,
		"the street mesh lost the house and is still two surfaces a block (%d -> %d vertices)" % [street_before["verts"], after["verts"]])
	await _shot(vp, "02_street_applied")
	# Reset to the map.
	await _click(vp, tree, ui.find_child("reset_map", true, false) as Button)
	await _frames(tree, 20)
	_ok((loader.call("get_building_style", idx) as Dictionary).is_empty(), "Reset to the map clears the style entry")
	# 2. People: SpaceRegistry, not the style layer.
	var space := look.reveal("npc_space") as OptionButton
	await _frames(tree, 4)
	print("housedesigner: people usable %s, kind %s" % [str(look.people_usable()), str(ui.target().get("kind", ""))])
	_ok(space != null and space.is_visible_in_tree(), "the People row is there")
	if space != null:
		await _frames(tree, 3)
		await _pick(tree, space, "kitchen")
		var reg := loader.get("npc_spaces") as SpaceRegistry
		var tag := str(loader.call("get_building_tag", idx))
		var rec := reg.space_for_target({"kind": "building", "building_tag": tag}) if reg != null else {}
		_ok(not rec.is_empty() and str(rec.get("space_type", "")) == "kitchen", "the building is a kitchen space in the registry")
		_ok((loader.call("get_building_style", idx) as Dictionary).is_empty(), "and the style layer was not written (no de-merge)")
		await _pick(tree, space, "")
		_ok(reg == null or reg.space_for_target({"kind": "building", "building_tag": tag}).is_empty(), "None takes the tag off")
	# 3. Photos.
	await _click(vp, tree, ui.find_child("tab_photos", true, false) as Button)
	await _frames(tree, 10)
	_ok(ui.photos_panel().visible and ui.photos_panel().status_text() != "", "the Photos tab says what it has: %s" % ui.photos_panel().status_text().get_slice("\n", 0))
	await _audit(vp, "the Photos tab")
	await _click(vp, tree, ui.find_child("tab_3d", true, false) as Button)
	# 4. Swap for a model.
	var model := look.reveal("swap_model") as OptionButton
	_ok(model != null and look.swap_model_id() != "", "the Swap row lists a model (%s)" % look.swap_model_id())
	if model != null and look.swap_model_id() != "":
		await _frames(tree, 3)
		await _click(vp, tree, look.reveal("swap_do") as Button)
		await _frames(tree, 20)
		var swapped := str(loader.call("extract_house_prop_of", idx))
		_ok(swapped != "", "the street house was swapped for a model prop")
		_ok(not ui.is_open(), "and the designer closed")
		if swapped != "":
			loader.call("delete_prop_by_id", swapped)
			await _frames(tree, 10)
			_ok(str(loader.call("extract_house_prop_of", idx)) == "", "deleting the model brings the house back")
	if ui.is_open():
		ui.close()
	await _frames(tree, 6)
