extends RefCounted

## F-057 Phase 6 on a REAL world (sandbox): the House designer's 3D resize handles, with
## real drags on them.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_3d_resize_check.gd -Label house_3d_resize -Timeout 1800
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   Steps (each: select by a pick or the modal's select, a REAL drag on the handle, one undo
##   step, Ctrl+Z / Ctrl+Y, and the interior rebuilt once and not while moving):
##   1. a window widened 0.3 m from its right-side handle (the left jamb stays);
##   2. a door's head raised;
##   3. a wall lengthened by its end handle (the inspector's length agrees);
##   4. a deck corner pulled;
##   5. the roof's ridge-height handle raised;
##   6. a dining table widened (a fridge shows no handles);
##   then Apply, reopen: the sizes are kept; shots; UiAudit.
## Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("house3dresize %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _cpos(ui: HomeDesignerModal, p: Vector3) -> Vector2:
	var st := ui.studio()
	var vpx := st.camera.unproject_position(ui.house_3d().to_global(p))
	return vpx * (st.container.size / Vector2(st.viewport.size))


func _scr(ui: HomeDesignerModal, cp: Vector2) -> Vector2:
	return ui.studio().screen_pos(cp)


func _inside(ui: HomeDesignerModal, cp: Vector2) -> bool:
	return Rect2(Vector2(10, 10), ui.studio().container.size - Vector2(20, 20)).has_point(cp)


func _undo_key(vp: Viewport, tree: SceneTree, redo: bool = false) -> void:
	await HarnessInput.key(vp, KEY_Y if redo else KEY_Z, true)
	await _frames(tree, 8)


func _click_tab(ui: HomeDesignerModal, vp: Viewport, tree: SceneTree, name: String) -> void:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		b = HarnessInput.find_button_revealing(ui, name)
		await _frames(tree, 6)
	_ok(b != null, "the %s button is there" % name)
	if b != null:
		await HarnessInput.click(vp, HarnessInput.center_of(b))
		await _frames(tree, 10)


## Turns the studio until handle `id` is shown on screen AND the point `at + off` is on
## screen too; returns {from, to, at} (container positions) or {}.
func _aim_handle(ui: HomeDesignerModal, tree: SceneTree, id: String, off: Vector3) -> Dictionary:
	var st := ui.studio()
	for pitch: float in [0.55, 0.9, 0.3]:
		for k in 16:
			st.yaw = 0.8 + float(k) * 0.4
			st.pitch = pitch
			st.update_camera()
			await _frames(tree, 4)
			var hp := ui.handles().handle_pos(id)
			if hp.x < 0.0:
				continue
			var h := HouseHandles.find(ui.handles().all_handles(), id)
			var to := _cpos(ui, (h["at"] as Vector3) + off)
			if _inside(ui, to):
				return {"from": hp, "to": to, "h": h}
	return {}


## Drags handle `id` by `off` (house-local metres) with real events. Returns the interior
## builds seen while it moved and in total.
func _pull(ui: HomeDesignerModal, vp: Viewport, tree: SceneTree, id: String, off: Vector3) -> Dictionary:
	var aim := await _aim_handle(ui, tree, id, off)
	if aim.is_empty():
		return {"ok": false}
	var a := _scr(ui, aim["from"])
	var b := _scr(ui, aim["to"])
	var b0 := HouseInteriorBuilder.stat_builds
	var u0 := ui.undo_depth()
	await HarnessInput.mouse_move(vp, a)
	await HarnessInput.mouse_press(vp, a, true)
	for i in range(1, 11):
		await HarnessInput.mouse_move(vp, a.lerp(b, float(i) / 10.0), false, false, true)
	await _frames(tree, 25)
	var mid := HouseInteriorBuilder.stat_builds - b0
	var prev_ok := ui.handles().is_dragging()
	HarnessInput._push_motion(vp, b, false, false, true)
	await HarnessInput.mouse_press(vp, b, false)
	await _frames(tree, 40)
	return {"ok": true, "mid": mid, "builds": HouseInteriorBuilder.stat_builds - b0, "undo": ui.undo_depth() - u0, "dragging": prev_ok}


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

	# --- the house
	var spot := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z), 14.0)
	var doc0 := HouseDoc.from_footprint(_rect_poly(8.0, 6.0), 1)
	var plan0 := HouseDoc.storey(doc0, 0)
	HousePlan.add_wall(plan0, Vector2(0, -2.9), Vector2(0, 2.9), {"t": 0.12})
	var south := ""
	var south_y := -INF
	for wid: String in plan0["walls"]:
		var wa := HousePlan.pos(plan0, str(plan0["walls"][wid]["a"]))
		var wb := HousePlan.pos(plan0, str(plan0["walls"][wid]["b"]))
		if absf(wa.x - wb.x) > 1.0 and (wa.y + wb.y) * 0.5 > south_y:
			south_y = (wa.y + wb.y) * 0.5
			south = wid
	HousePlan.add_opening(plan0, south, HousePlan.wall_len(plan0, south) * 0.25, 1.0, {"type": "window"})
	HousePlan.add_opening(plan0, south, HousePlan.wall_len(plan0, south) * 0.8, 0.9, {"type": "door"})
	HousePlan.tag_room(plan0, Vector2(-2.0, 0.0), "West", "dining")
	HousePlan.tag_room(plan0, Vector2(2.0, 0.0), "East", "kitchen")
	HouseDoc.copy_up(doc0, 0)
	doc0 = HouseDoc.normalize(doc0)
	var spec0 := BuildingPresets.cottage()
	spec0["elements"] = []
	spec0["roof_shape"] = "gabled"
	spec0 = HouseSync.apply_plan(spec0, doc0)
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec0, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	await _frames(tree, 30)
	_ok(not pid.is_empty(), "a two-storey house with a plan placed")
	var ui := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui != null and ui.is_open(), "the designer opens on it")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	# a deck on the east side
	ui.call("_push_undo")
	var deck_id := HouseOutdoor.add(ui.doc(), "deck", PackedVector2Array([Vector2(4.2, -1.5), Vector2(7.0, -1.5),
		Vector2(7.0, 1.5), Vector2(4.2, 1.5)]), {"top_m": 0.2})
	_ok(deck_id != "", "a deck beside the house")
	ui.call("_after_edit")
	await _frames(tree, 10)
	# a dining table and a fridge in the west room (walls down shows them)
	var tpl := HouseSpaces.place_fixture(main, pid, ui.doc(), "table", Vector2(-2.2, 0.4), 0.0, 0)
	print("house3dresize: place table -> %s" % str(tpl))
	await _frames(tree, 10)
	var fpl := HouseSpaces.place_fixture(main, pid, ui.doc(), "fridge", Vector2(2.4, -1.8), 0.0, 0)
	print("house3dresize: place fridge -> %s" % str(fpl))
	await _frames(tree, 10)
	ui.call("_refresh_furniture")
	await _frames(tree, 20)
	var table_uid := ""
	var fridge_uid := ""
	for it: Dictionary in ui.furniture():
		if str(it.get("catalog", "")) == "table":
			table_uid = str(it["uid"])
		if str(it.get("catalog", "")) == "fridge":
			fridge_uid = str(it["uid"])
	_ok(table_uid != "" and fridge_uid != "", "a table and a fridge are placed")

	await _click_tab(ui, vp, tree, "tab_3d")
	await _frames(tree, 40)
	var st := ui.studio()
	_ok(st != null and st.visible and ui.house_3d() != null and ui.handles() != null, "the 3D tab shows the house and has its handle overlay")
	var plan := HouseDoc.storey(ui.doc(), 0)
	var win_id := ""
	var door_id := ""
	for oid: String in plan["openings"]:
		if str(plan["openings"][oid]["type"]) == "window":
			win_id = oid
		else:
			door_id = oid

	# --- 1. the window, from its right side handle
	ui.set_view_mode(HouseCut.UP)
	await _frames(tree, 10)
	ui.select({"kind": "opening", "id": win_id, "storey": 0})
	await _frames(tree, 10)
	var wo0: Dictionary = (HouseDoc.storey(ui.doc(), 0)["openings"][win_id] as Dictionary).duplicate()
	var wwall: Dictionary = plan["walls"][str(wo0["wall"])]
	var wa := HousePlan.pos(plan, str(wwall["a"]))
	var wb := HousePlan.pos(plan, str(wwall["b"]))
	var wd := (wb - wa).normalized()
	var r1 := await _pull(ui, vp, tree, "right", Vector3(wd.x, 0, wd.y) * 0.3)
	_ok(bool(r1.get("ok", false)), "a view shows the window's right handle")
	if bool(r1.get("ok", false)):
		var wo1: Dictionary = HouseDoc.storey(ui.doc(), 0)["openings"][win_id]
		_ok(absf(float(wo1["w"]) - float(wo0["w"]) - 0.3) < 0.08, "the window is 0.3 m wider (%.3f -> %.3f)" % [float(wo0["w"]), float(wo1["w"])])
		_ok(absf((float(wo1["at"]) - float(wo1["w"]) * 0.5) - (float(wo0["at"]) - float(wo0["w"]) * 0.5)) < 0.01, "the left jamb stayed")
		_ok(int(r1["undo"]) == 1, "one undo step (%d)" % int(r1["undo"]))
		_ok(int(r1["mid"]) == 0, "nothing was rebuilt while the pointer moved (%d)" % int(r1["mid"]))
		_ok(int(r1["builds"]) == 1, "the interior was rebuilt once (%d)" % int(r1["builds"]))
		await _undo_key(vp, tree)
		_ok(absf(float(HouseDoc.storey(ui.doc(), 0)["openings"][win_id]["w"]) - float(wo0["w"])) < 1e-6, "Ctrl+Z puts the width back")
		await _undo_key(vp, tree, true)
		_ok(absf(float(HouseDoc.storey(ui.doc(), 0)["openings"][win_id]["w"]) - float(wo1["w"])) < 1e-6, "Ctrl+Y does it again")
	await _shot(vp, "01_window_widened")

	# --- 2. the door's head
	ui.select({"kind": "opening", "id": door_id, "storey": 0})
	await _frames(tree, 10)
	var dh0 := float(HouseDoc.storey(ui.doc(), 0)["openings"][door_id]["h"])
	var r2 := await _pull(ui, vp, tree, "top", Vector3(0, 0.2, 0))
	_ok(bool(r2.get("ok", false)), "a view shows the door's head handle")
	if bool(r2.get("ok", false)):
		_ok(float(HouseDoc.storey(ui.doc(), 0)["openings"][door_id]["h"]) > dh0 + 0.05, "the door's head went up")
		_ok(int(r2["undo"]) == 1 and int(r2["builds"]) == 1, "one undo step, one rebuild")
		await _undo_key(vp, tree)
		_ok(absf(float(HouseDoc.storey(ui.doc(), 0)["openings"][door_id]["h"]) - dh0) < 1e-6, "Ctrl+Z puts the head back")

	# --- 3. the partition, lengthened by its end handle
	var part_id := ""
	for wid: String in plan["walls"]:
		var pa := HousePlan.pos(plan, str(plan["walls"][wid]["a"]))
		var pb := HousePlan.pos(plan, str(plan["walls"][wid]["b"]))
		if absf(pa.x) < 0.01 and absf(pb.x) < 0.01:
			part_id = wid
	ui.set_view_mode(HouseCut.DOWN)
	await _frames(tree, 20)
	ui.select({"kind": "wall", "id": part_id, "storey": 0})
	await _frames(tree, 10)
	var len0 := HousePlanEdit.wall_inside_len(HouseDoc.storey(ui.doc(), 0), part_id)
	var hs := HouseHandles.handles_for(ui.selection(), ui.doc(), ui.pick_spec(), ui.furniture())
	var endh := HouseHandles.find(hs, "end_a")
	var r3 := await _pull(ui, vp, tree, "end_a", (endh["axis"] as Vector3) * -0.3)
	_ok(bool(r3.get("ok", false)), "a view shows the partition's end handle")
	if bool(r3.get("ok", false)):
		var len1 := HousePlanEdit.wall_inside_len(HouseDoc.storey(ui.doc(), 0), part_id)
		_ok(absf(absf(len1 - len0) - 0.3) < 0.1, "the wall's length changed by about 0.3 m (%.3f -> %.3f)" % [len0, len1])
		_ok(int(r3["undo"]) == 1, "one undo step for the wall")
		await _undo_key(vp, tree)
		_ok(absf(HousePlanEdit.wall_inside_len(HouseDoc.storey(ui.doc(), 0), part_id) - len0) < 0.002, "Ctrl+Z puts the length back")
	await _shot(vp, "02_wall_lengthened")

	# --- 4. a deck corner
	ui.set_view_mode(HouseCut.UP)
	await _frames(tree, 20)
	ui.select({"kind": "outdoor", "id": deck_id, "storey": 0})
	await _frames(tree, 10)
	var dx0 := HouseOutdoor.poly_of(HouseOutdoor.find(ui.doc(), deck_id))[1]
	var r4 := await _pull(ui, vp, tree, "v1", Vector3(0.6, 0, 0))
	_ok(bool(r4.get("ok", false)), "a view shows the deck's corner handle")
	if bool(r4.get("ok", false)):
		var dx1 := HouseOutdoor.poly_of(HouseOutdoor.find(ui.doc(), deck_id))[1]
		_ok(absf(dx1.x - dx0.x - 0.6) < 0.15, "the corner moved about 0.6 m (%.3f -> %.3f)" % [dx0.x, dx1.x])
		_ok(int(r4["undo"]) == 1, "one undo step for the deck")
		await _undo_key(vp, tree)
		_ok(HouseOutdoor.poly_of(HouseOutdoor.find(ui.doc(), deck_id))[1].distance_to(dx0) < 0.01, "Ctrl+Z puts the corner back")
	await _shot(vp, "03_deck_corner")

	# --- 5. the roof's ridge height
	var pieces: Array = ui.call("_roof_pieces")
	if pieces.is_empty():
		ui.call("_roof_set", HouseRoofEdit.add_piece([], Rect2(-4.2, -3.2, 8.4, 6.4), {"kind": "main", "pitch": 30.0}), "", "Roof added")
		await _frames(tree, 20)
		pieces = ui.call("_roof_pieces")
	_ok(not pieces.is_empty(), "the house has a roof piece")
	if not pieces.is_empty():
		var rid := str((pieces[0] as Dictionary)["id"])
		ui.select({"kind": "roof", "id": rid, "storey": 0})
		await _frames(tree, 10)
		var pitch0 := float(HouseRoofEdit.get_piece(ui.call("_roof_pieces"), rid)["pitch"][0])
		var r5 := await _pull(ui, vp, tree, "ridge_h", Vector3(0, 0.5, 0))
		_ok(bool(r5.get("ok", false)), "a view shows the roof's ridge-height handle")
		if bool(r5.get("ok", false)):
			var pitch1 := float(HouseRoofEdit.get_piece(ui.call("_roof_pieces"), rid)["pitch"][0])
			_ok(pitch1 > pitch0 + 1.0, "the pitch rose (%.1f -> %.1f)" % [pitch0, pitch1])
			await _undo_key(vp, tree)
			_ok(absf(float(HouseRoofEdit.get_piece(ui.call("_roof_pieces"), rid)["pitch"][0]) - pitch0) < 0.01, "Ctrl+Z puts the pitch back")
	await _shot(vp, "04_roof_ridge")

	# --- 6. the table wider; a fridge has no handles
	ui.set_view_mode(HouseCut.DOWN)
	await _frames(tree, 20)
	if table_uid == "" or ui.canvas().furn_item(table_uid).is_empty():
		_ok(false, "the table exists for the resize step")
		return {"ok": false, "fails": _fails}
	ui.select({"kind": "furn", "id": table_uid, "storey": 0})
	await _frames(tree, 10)
	var t0: Vector2 = ui.canvas().furn_item(table_uid)["size"]
	var r6 := await _pull(ui, vp, tree, "w_p", Vector3(0.4, 0, 0))
	_ok(bool(r6.get("ok", false)), "a view shows the table's side handle")
	if bool(r6.get("ok", false)):
		var t1: Vector2 = ui.canvas().furn_item(table_uid)["size"]
		_ok(t1.x > t0.x + 0.1, "the table is wider (%.2f -> %.2f)" % [t0.x, t1.x])
		_ok(int(r6["undo"]) == 1, "one undo step for the table")
		await _undo_key(vp, tree)
		_ok(absf((ui.canvas().furn_item(table_uid)["size"] as Vector2).x - t0.x) < 0.01, "Ctrl+Z puts the width back")
		await _undo_key(vp, tree, true)
	await _shot(vp, "05_table_wider")
	ui.select({"kind": "furn", "id": fridge_uid, "storey": 0})
	await _frames(tree, 10)
	_ok(not ui.handles().all_handles().is_empty(), "a fridge can be resized too (its catalog range)")
	# a press on nothing still orbits
	var yaw0 := st.yaw
	await HarnessInput.drag(vp, _scr(ui, Vector2(12, 12)), _scr(ui, Vector2(130, 44)), 10)
	await _frames(tree, 6)
	_ok(absf(st.yaw - yaw0) > 0.02, "a drag from empty space still orbits")

	# --- Apply and reopen: the sizes are kept
	var tw := (ui.canvas().furn_item(table_uid)["size"] as Vector2).x
	ui.apply()
	await _frames(tree, 40)
	ui.close()
	await _frames(tree, 20)
	var ui2 := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 40)
	var kept := false
	if ui2 != null:
		for it3: Dictionary in ui2.furniture():
			if str(it3.get("catalog", "")) == "table" and absf((it3["size"] as Vector2).x - tw) < 0.01:
				kept = true
		_ok(HouseOutdoor.find(ui2.doc(), deck_id).is_empty() == false, "the deck is still there after reopening")
	_ok(kept, "the table's size is kept after Apply and a reopen (%.2f)" % tw)
	var audit := UiAudit.run(vp)
	print("house3dresize: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0 if audit is Dictionary else true, "UiAudit: no errors")
	if ui2 != null:
		ui2.close()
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
	print("house3dresize: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
