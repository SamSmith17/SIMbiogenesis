extends RefCounted

## F-057 Phase 8 on a REAL world (sandbox): furniture, appliances and outlets are DRAGGED from the palette
## into the plan or the 3D view; no armed pick, no "Esc puts it away". REAL mouse drags through HarnessInput.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_furnish_drag_check.gd -Label house_furnish_drag -Timeout 1800
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   Steps:
##   1. a loveseat dragged from its card into the plan: placed where it was released (a wall may take its back),
##      ONE undo step, selected, Ctrl+Z takes it back;
##   2. a bed dragged into the 3D view (walls down): placed near the floor point under the pointer, one undo step;
##   3. a drag released over the palette places nothing and leaves nothing behind (no drop outline, no drag);
##   4. a fridge dragged into a room that is not a kitchen: refused with the reason, "Make this room a kitchen"
##      names the room and places it as ONE undo step;
##   5. a click on a card puts the piece in a free spot inside a room and selects it;
##   6. an outlet dragged onto a wall in the plan;
##   7. the draw tools' Esc: with the 3D view shown, and with a text field focused.
## Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("housefurndrag %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _rect_poly(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


func _pt(ui: HomeDesignerModal, p: Vector2) -> Vector2:
	var cv := ui.canvas()
	return cv.get_global_transform() * cv.to_screen(p)


func _cpos(ui: HomeDesignerModal, p: Vector3) -> Vector2:
	var st := ui.studio()
	var vpx := st.camera.unproject_position(ui.house_3d().to_global(p))
	return vpx * (st.container.size / Vector2(st.viewport.size))


func _item(ui: HomeDesignerModal, key: String) -> Dictionary:
	for it: Dictionary in ui.furniture():
		if str(it.get("catalog", it.get("module", ""))) == key:
			return it
	return {}


func _count(ui: HomeDesignerModal, key: String) -> int:
	var n := 0
	for it: Dictionary in ui.furniture():
		if str(it.get("catalog", it.get("module", ""))) == key:
			n += 1
	return n


func _click_tool(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, id: String) -> void:
	var shell := ui.shell()
	var folded := shell.is_folded()
	if folded:
		shell.show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button(id)))
	if folded:
		shell.hide_left_popup()
	await _frames(tree, 6)


func _click_tab(ui: HomeDesignerModal, vp: Viewport, tree: SceneTree, name: String) -> void:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		b = HarnessInput.find_button_revealing(ui, name)
		await _frames(tree, 6)
	if b != null:
		await HarnessInput.click(vp, HarnessInput.center_of(b))
		await _frames(tree, 10)


## The card named `name`, scrolled into view (the folded left column is a flyout: opened first).
func _card(ui: HomeDesignerModal, tree: SceneTree, name: String) -> Button:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		return null
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await _frames(tree, 3)
	return b


## A real drag of a card to a screen point. Returns the number of drop outlines seen on the way.
func _drag_card(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String, to: Vector2, in_3d: bool = false) -> Dictionary:
	var b := await _card(ui, tree, name)
	if b == null:
		return {"ok": false}
	var a := HarnessInput.center_of(b)
	await HarnessInput.mouse_move(vp, a)
	await HarnessInput.mouse_press(vp, a, true)
	var seen := 0
	for i in range(1, 15):
		await HarnessInput.mouse_move(vp, a.lerp(to, float(i) / 14.0), false, false, true)
	await _frames(tree, 3)
	if not in_3d and not ui.canvas().drop_view.is_empty():
		seen += 1
	if in_3d and ui.drop_ctl().dragging:
		seen += 1
	HarnessInput._push_motion(vp, to, false, false, true)
	await HarnessInput.mouse_press(vp, to, false)
	await _frames(tree, 30)
	return {"ok": true, "seen": seen}


func _undo_key(vp: Viewport, tree: SceneTree) -> void:
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 10)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	main.set("day_time", 11.0)
	main.set("time_scale", 0.0)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var player := main.get_node_or_null("Player") as CharacterBody3D
	_ok(loader != null and player != null, "a TerrainLoader world with a player")
	if loader == null or player == null:
		return {"ok": false, "fails": _fails}
	if main.has_method("settlement_view_open") and bool(main.call("settlement_view_open")):
		(main.get("settlement_view") as Node).call("close")
		await _frames(tree, 20)
	var focus := player.get_node_or_null("InteractionFocus")
	if focus != null:
		focus.set_process(false)
		focus.set_physics_process(false)
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var p0 := player.global_position

	# --- the house: 8 x 6, a partition at x = 0, the east room a kitchen, the west one not named
	var spot := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z), 14.0)
	var doc0 := HouseDoc.from_footprint(_rect_poly(8.0, 6.0), 1)
	var plan0 := HouseDoc.storey(doc0, 0)
	HousePlan.add_wall(plan0, Vector2(0, -2.9), Vector2(0, 2.9), {"t": 0.12})
	HousePlan.tag_room(plan0, Vector2(2.0, 0.0), "East", "kitchen")
	doc0 = HouseDoc.normalize(doc0)
	var spec0 := BuildingPresets.cottage()
	spec0["elements"] = []
	spec0["roof_shape"] = "gabled"
	spec0 = HouseSync.apply_plan(spec0, doc0)
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec0, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	await _frames(tree, 30)
	_ok(not pid.is_empty(), "a house with a plan placed")
	var ui := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui != null and ui.is_open() and ui.drop_ctl() != null, "the designer opens with its drop controller")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()
	await _click_tool(ui, tree, vp, "furnish")
	_ok(cv.tool == "furnish", "the Furnish tool is on")
	var drop := ui.drop_ctl()

	# --- 1. a loveseat dragged into the plan
	var u0 := ui.undo_depth()
	var target := Vector2(2.2, 0.6)
	var r1 := await _drag_card(ui, tree, vp, "mod_flat_loveseat", _pt(ui, target))
	_ok(bool(r1.get("ok", false)), "the loveseat card is on the palette")
	_ok(int(r1.get("seen", 0)) > 0, "an outline followed the pointer over the plan")
	var seat := _item(ui, "flat_loveseat")
	_ok(not seat.is_empty(), "the loveseat is in the house")
	if not seat.is_empty():
		_ok((seat["centre"] as Vector2).distance_to(target) < 1.0, "placed near where it was released (%s for %s)" % [str(seat["centre"]), str(target)])
		_ok(cv.furn_sel == str(seat["uid"]), "it is selected after the drop")
	_ok(ui.undo_depth() == u0 + 1, "one undo step")
	_ok(cv.get("furn_pick") == null, "the canvas has no armed pick any more")
	_ok(cv.drop_view.is_empty() and not vp.gui_is_dragging(), "no outline and no drag are left")
	await _shot(vp, "01_dropped_in_plan")
	await _undo_key(vp, tree)
	_ok(_count(ui, "flat_loveseat") == 0, "Ctrl+Z takes it back")

	# --- 3. released over the palette: nothing
	var n_drops := drop.stat_drops
	var u1 := ui.undo_depth()
	var over := await _card(ui, tree, "mod_battery_bank")
	var r3 := await _drag_card(ui, tree, vp, "mod_flat_daybed", HarnessInput.center_of(over) if over != null else Vector2(40, 400))
	_ok(bool(r3.get("ok", false)), "the daybed card is on the palette")
	_ok(_count(ui, "flat_daybed") == 0 and ui.undo_depth() == u1 and drop.stat_drops == n_drops, "released over the palette: nothing placed")
	_ok(cv.drop_view.is_empty() and not vp.gui_is_dragging() and cv.tool == "furnish", "and no outline, drag or mode is left behind")
	var r3b := await _drag_card(ui, tree, vp, "mod_flat_daybed", Vector2(2.0, 2.0))
	_ok(bool(r3b.get("ok", false)) and _count(ui, "flat_daybed") == 0, "released off every view: nothing placed")

	# --- 4. a fridge into a room that is not a kitchen
	var u2 := ui.undo_depth()
	var west := Vector2(-2.0, 0.4)
	await _drag_card(ui, tree, vp, "fx_fridge", _pt(ui, west))
	_ok(_count(ui, "fridge") == 0, "a fridge in an unnamed room is refused")
	var offer := ui.find_child("drop_make_room", true, false) as Button
	_ok(offer != null and offer.visible and offer.text.to_lower().find("kitchen") >= 0, "the one-click fix is offered: %s" % (offer.text if offer != null else "none"))
	_ok(ui.undo_depth() == u2, "the refusal changed nothing")
	await _shot(vp, "02_make_room_offer")
	if offer != null and offer.visible:
		await HarnessInput.click(vp, HarnessInput.center_of(offer))
		await _frames(tree, 30)
	_ok(_count(ui, "fridge") == 1, "after Make this room a kitchen the fridge is placed")
	var rm := HousePlan.room_at(HouseDoc.storey(ui.doc(), 0), west)
	_ok(str(rm.get("type", "")) == "kitchen", "the room is a kitchen now")
	_ok(ui.undo_depth() == u2 + 1, "naming the room and placing the fridge is ONE undo step")
	await _undo_key(vp, tree)
	_ok(_count(ui, "fridge") == 0 and str(HousePlan.room_at(HouseDoc.storey(ui.doc(), 0), west).get("type", "")) != "kitchen",
		"Ctrl+Z takes back both")

	# --- 5. a click on a card: a free spot
	var u3 := ui.undo_depth()
	var cardc := await _card(ui, tree, "mod_flat_chair")
	if cardc != null:
		await HarnessInput.click(vp, HarnessInput.center_of(cardc))
		await _frames(tree, 30)
	var chair := _item(ui, "flat_chair")
	_ok(not chair.is_empty(), "a click on the chair card puts a chair in the house")
	if not chair.is_empty():
		var inside := false
		var fp := HouseDoc.storey_footprint(ui.doc(), 0)
		inside = Geometry2D.is_point_in_polygon(chair["centre"], fp)
		_ok(inside, "inside the house (%s)" % str(chair["centre"]))
		_ok(cv.furn_sel == str(chair["uid"]), "and selected")
	_ok(ui.undo_depth() == u3 + 1, "one undo step")

	# --- 2. a bed dragged into the 3D view
	await _click_tab(ui, vp, tree, "tab_3d")
	await _frames(tree, 30)
	ui.set_view_mode(HouseCut.DOWN)
	await _frames(tree, 30)
	var st := ui.studio()
	_ok(st != null and st.visible, "the 3D tab is up")
	st.yaw = 0.8
	st.pitch = 0.9
	st.update_camera()
	await _frames(tree, 10)
	var floor_pt := Vector2(2.4, -1.4)
	var cp := _cpos(ui, Vector3(floor_pt.x, 0.05, floor_pt.y))
	var sp := st.screen_pos(cp)
	_ok(Rect2(Vector2(10, 10), st.container.size - Vector2(20, 20)).has_point(cp), "the target floor point is in the view")
	var u4 := ui.undo_depth()
	var r2 := await _drag_card(ui, tree, vp, "mod_flat_daybed", sp, true)
	_ok(bool(r2.get("ok", false)), "the daybed card is on the palette (3D tab)")
	var bed := _item(ui, "flat_daybed")
	_ok(not bed.is_empty(), "the bed is in the house")
	if not bed.is_empty():
		_ok((bed["centre"] as Vector2).distance_to(floor_pt) < 1.3, "near the floor point under the pointer (%s for %s)" % [str(bed["centre"]), str(floor_pt)])
	_ok(ui.undo_depth() == u4 + 1, "one undo step")
	_ok(ui.drop_ctl().dragging == false and not vp.gui_is_dragging(), "no drag state is left in the 3D view")
	await _shot(vp, "03_dropped_in_3d")
	await _undo_key(vp, tree)
	_ok(_count(ui, "flat_daybed") == 0, "Ctrl+Z takes it back")
	# released over the palette from the 3D tab
	var u5 := ui.undo_depth()
	var over2 := await _card(ui, tree, "mod_battery_bank")
	await _drag_card(ui, tree, vp, "mod_flat_daybed", HarnessInput.center_of(over2) if over2 != null else Vector2(40, 400), true)
	_ok(_count(ui, "flat_daybed") == 0 and ui.undo_depth() == u5, "3D: released over the palette places nothing")

	# --- 7. Esc on a draw tool with the 3D view shown, and with a field focused
	await _click_tool(ui, tree, vp, "wall")
	_ok(cv.tool == "wall", "the Wall tool is on")
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _frames(tree, 6)
	_ok(cv.tool == "select", "Esc in the 3D view stops the Wall tool")
	await _click_tool(ui, tree, vp, "room")
	var field: LineEdit = null
	for n in ui.find_children("*", "LineEdit", true, false):
		if (n as LineEdit).is_visible_in_tree():
			field = n as LineEdit
			break
	if field != null:
		field.grab_focus()
		await _frames(tree, 4)
		_ok(vp.gui_get_focus_owner() == field, "a text field has the focus")
		await HarnessInput.key(vp, KEY_ESCAPE)
		await _frames(tree, 6)
		_ok(cv.tool == "select", "Esc with a text field focused stops the Room tool")
	else:
		print("housefurndrag note: no visible text field in the 3D tab to focus; skipped")
	# in the plan too, from a button's focus
	await _click_tab(ui, vp, tree, "tab_plan")
	await _frames(tree, 20)
	await _click_tool(ui, tree, vp, "door")
	_ok(cv.tool == "door", "the Door tool is on")
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _frames(tree, 6)
	_ok(cv.tool == "select", "Esc stops the Door tool in the plan")

	# --- 6. an outlet dragged onto a wall
	await _click_tool(ui, tree, vp, "services")
	var fx0 := HouseFixtures.list(ui.doc(), 0).size()
	var u6 := ui.undo_depth()
	var wall_pt := Vector2(2.4, -2.7)
	var r6 := await _drag_card(ui, tree, vp, "svc_outlet", _pt(ui, wall_pt))
	_ok(bool(r6.get("ok", false)), "the outlet card is on the Services palette")
	_ok(HouseFixtures.list(ui.doc(), 0).size() == fx0 + 1, "an outlet is on the wall")
	_ok(ui.undo_depth() == u6 + 1, "one undo step")
	var u7 := ui.undo_depth()
	await _drag_card(ui, tree, vp, "svc_outlet", _pt(ui, Vector2(2.0, 0.0)))
	_ok(HouseFixtures.list(ui.doc(), 0).size() == fx0 + 1 and ui.undo_depth() == u7, "an outlet dropped in the middle of a room is refused")
	await _shot(vp, "04_services")

	var audit := UiAudit.run(vp)
	print("housefurndrag: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0 if audit is Dictionary else true, "UiAudit: no errors")
	ui.close()
	await _frames(tree, 20)
	if loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", pid)
	await _frames(tree, 20)
	if focus != null:
		focus.set_process(true)
		focus.set_physics_process(true)
	RenderStylePrefs.set_style(style0)
	player.global_position = p0
	player.velocity = Vector3.ZERO
	if toasts != null:
		toasts.set("visible", true)
	print("housefurndrag: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
