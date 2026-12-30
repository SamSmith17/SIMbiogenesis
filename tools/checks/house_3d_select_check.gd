extends RefCounted

## F-057 Phase 5 on a REAL world (sandbox): selecting and moving things in the House
## designer's 3D tab, with real clicks and drags on the studio.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_3d_select_check.gd -Label house_3d_select -Timeout 1800
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   An 8 x 6 m placed house, two storeys, a partition at x 0, a south door and window, a
##   chair and a table in the west room, a deck on the east side.
##   1. Walls up: a click on the window selects the opening (the inspector and the Plan's
##      canvas.sel agree); a click on empty space deselects; no armed tool eats it.
##   2. A drag of the window 0.8 m along its wall: one undo step, the interior rebuilt once
##      (and not during the drag); Ctrl+Z puts it back.
##   3. A drag of the chair 1 m across the floor; Ctrl+Z.
##   4. Walls down: a drag of the partition 0.5 m changes the rooms' areas; Ctrl+Z.
##   5. A click on a storey-2 wall (walls up) selects it and makes storey 2 the one edited;
##      the same after a REAL click on the storey-up chevron in the cutaway.
##   6. Cutaway: a click aimed over a cut wall selects the table behind it.
##   7. A drag of the deck 1 m; Ctrl+Z.
##   8. A drag that starts on nothing still orbits (the studio's yaw changes); a right drag
##      orbits too.
##   9. Delete in 3D removes the selected furniture; Ctrl+Z brings it back.
##  10. UiAudit.
## Coordinates: the house root is the studio's subject; a house-local point's container
## position = camera.unproject_position(house.to_global(p)) * (container size / viewport size),
## and the screen position is studio.screen_pos(container position).
## Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("house3dselect %s: %s" % ["PASS" if cond else "FAIL", what])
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


## A house-local point as a container position of the studio.
func _cpos(ui: HomeDesignerModal, p: Vector3) -> Vector2:
	var st := ui.studio()
	var vpx := st.camera.unproject_position(ui.house_3d().to_global(p))
	return vpx * (st.container.size / Vector2(st.viewport.size))


func _scr(ui: HomeDesignerModal, cp: Vector2) -> Vector2:
	return ui.studio().screen_pos(cp)


func _inside(ui: HomeDesignerModal, cp: Vector2) -> bool:
	return Rect2(Vector2(8, 8), ui.studio().container.size - Vector2(16, 16)).has_point(cp)


## Turns the studio camera until `target` (house-local) is under a position whose pick is
## `kind` / `id`; returns that container position, or (-1, -1).
func _aim(ui: HomeDesignerModal, tree: SceneTree, target: Vector3, kind: String, id: String,
		pitch: float = 0.55) -> Vector2:
	var st := ui.studio()
	var y0 := 0.8
	for k in 16:
		st.yaw = y0 + float(k) * 0.4
		st.pitch = pitch
		st.update_camera()
		await _frames(tree, 3)
		var cp := _cpos(ui, target)
		if not _inside(ui, cp):
			continue
		var pk := ui.pick_3d(cp)
		if str(pk.get("kind", "")) == kind and (id == "" or str(pk.get("id", "")) == id):
			return cp
	return Vector2(-1, -1)


func _undo_key(vp: Viewport, tree: SceneTree) -> void:
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 8)


func _click_tab(ui: HomeDesignerModal, vp: Viewport, tree: SceneTree, name: String) -> void:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		b = HarnessInput.find_button_revealing(ui, name)
	_ok(b != null, "the %s button is there" % name)
	if b != null:
		await HarnessInput.click(vp, HarnessInput.center_of(b))
		await _frames(tree, 10)


## A slow drag with real events: press, motions, release. Returns the interior builds seen
## BEFORE the release (so the check can say nothing was rebuilt while it moved).
func _drag(ui: HomeDesignerModal, vp: Viewport, tree: SceneTree, a: Vector2, b: Vector2) -> int:
	await HarnessInput.mouse_move(vp, a)
	await HarnessInput.mouse_press(vp, a, true)
	var builds0 := HouseInteriorBuilder.stat_builds
	for i in range(1, 11):
		await HarnessInput.mouse_move(vp, a.lerp(b, float(i) / 10.0), false, false, true)
	await _frames(tree, 25)       # longer than the rebuild debounce: a drag must not trigger one
	var mid := HouseInteriorBuilder.stat_builds - builds0
	HarnessInput._push_motion(vp, b, false, false, true)
	await HarnessInput.mouse_press(vp, b, false)
	await _frames(tree, 40)
	return mid


func _opening_id(ui: HomeDesignerModal, wall_pos: Vector2) -> String:
	var plan := HouseDoc.storey(ui.doc(), 0)
	var best := ""
	var bd := 1e9
	for oid: String in plan["openings"]:
		var o: Dictionary = plan["openings"][oid]
		var w: Dictionary = plan["walls"][str(o["wall"])]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var p := a + (b - a).normalized() * float(o["at"])
		if p.distance_to(wall_pos) < bd:
			bd = p.distance_to(wall_pos)
			best = oid
	return best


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
	HousePlan.tag_room(plan0, Vector2(-2.0, 0.0), "West", "living")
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
	# furniture: a chair and a table in the west room
	var chair_id := ""
	var table_id := ""
	for mid: String in HouseModuleCatalog.ids():
		if chair_id == "" and mid.contains("chair"):
			chair_id = mid
		if table_id == "" and mid.contains("table"):
			table_id = mid
	ui.call("_on_furnish_place", "module:" + table_id, Vector2(-2.2, 0.4), 0.0)
	await _frames(tree, 20)
	ui.call("_on_furnish_place", "module:" + chair_id, Vector2(-2.2, -1.6), 0.0)
	await _frames(tree, 20)
	_ok(ui.furniture().size() >= 2, "the table and the chair stand in the house (%d items)" % ui.furniture().size())
	var chair_uid := ""
	var table_uid := ""
	for it: Dictionary in ui.furniture():
		if str(it.get("module", "")) == chair_id:
			chair_uid = str(it["uid"])
		if str(it.get("module", "")) == table_id:
			table_uid = str(it["uid"])
	# a deck on the east side
	ui.call("_push_undo")
	var deck_id := HouseOutdoor.add(ui.doc(), "deck", PackedVector2Array([Vector2(4.2, -1.5), Vector2(7.0, -1.5),
		Vector2(7.0, 1.5), Vector2(4.2, 1.5)]), {"top_m": 0.2})
	_ok(deck_id != "", "a deck beside the house")
	ui.call("_after_edit")
	await _frames(tree, 10)

	# --- the 3D tab, by a REAL click
	await _click_tab(ui, vp, tree, "tab_3d")
	await _frames(tree, 40)
	var st := ui.studio()
	_ok(st != null and st.visible and ui.house_3d() != null, "the 3D tab shows the house")
	_ok(ui.edit3d() != null and ui.furnish_preview() != null and ui.furnish_preview().item_count() >= 2, "the furniture is drawn in the studio (%d)" % (ui.furnish_preview().item_count() if ui.furnish_preview() != null else -1))
	var sel_none := ui.pick_3d(Vector2(4, 4))
	_ok(sel_none.is_empty(), "a corner of the studio picks nothing")
	var plan := HouseDoc.storey(ui.doc(), 0)
	var sw: Dictionary = plan["walls"][south]
	var sa := HousePlan.pos(plan, str(sw["a"]))
	var sb := HousePlan.pos(plan, str(sw["b"]))
	var sdir := (sb - sa).normalized()
	var win_id := ""
	var door_id := ""
	for oid: String in plan["openings"]:
		if str(plan["openings"][oid]["type"]) == "window":
			win_id = oid
		else:
			door_id = oid
	var wo: Dictionary = plan["openings"][win_id]
	var wpos := sa + sdir * float(wo["at"])
	var win_mid := Vector3(wpos.x, HouseDoc.storey_y(ui.doc(), 0) + float(wo["sill"]) + float(wo["h"]) * 0.5, wpos.y)

	# --- 1. click the window (walls up)
	ui.set_view_mode(HouseCut.UP)
	await _frames(tree, 10)
	var cp := await _aim(ui, tree, win_mid, "opening", win_id)
	_ok(cp.x >= 0.0, "some view puts a pick on the window (%s)" % str(cp))
	await HarnessInput.click(vp, _scr(ui, cp))
	await _frames(tree, 12)
	var s := ui.selection()
	_ok(str(s.get("kind", "")) == "opening" and str(s.get("id", "")) == win_id, "a click on the window selects the opening (%s)" % str(s))
	_ok(str(ui.canvas().sel.get("kind", "")) == "opening" and str(ui.canvas().sel.get("id", "")) == win_id, "the Plan's selection is the same one")
	_ok(ui.inspector().get_child_count() > 0, "the inspector shows the opening")
	await _shot(vp, "01_window_selected")
	await HarnessInput.click(vp, _scr(ui, Vector2(6, 6)))
	await _frames(tree, 10)
	_ok(ui.selection().is_empty(), "a click on nothing deselects")

	# --- 2. drag the window 0.8 m along the wall
	var at0 := float(HouseDoc.storey(ui.doc(), 0)["openings"][win_id]["at"])
	var undo0 := ui.undo_depth()
	cp = await _aim(ui, tree, win_mid, "opening", win_id)
	var cp2 := _cpos(ui, win_mid + Vector3(sdir.x, 0, sdir.y) * 0.8)
	# a drag moves only what is selected (an unselected thing lets the view orbit)
	await HarnessInput.click(vp, _scr(ui, cp))
	await _frames(tree, 10)
	var b0 := HouseInteriorBuilder.stat_builds
	var mid_builds := await _drag(ui, vp, tree, _scr(ui, cp), _scr(ui, cp2))
	var at1 := float(HouseDoc.storey(ui.doc(), 0)["openings"][win_id]["at"])
	_ok(absf(absf(at1 - at0) - 0.8) < 0.08, "the window moved 0.8 m along its wall (%.3f -> %.3f)" % [at0, at1])
	_ok(ui.undo_depth() == undo0 + 1, "one undo step (%d)" % (ui.undo_depth() - undo0))
	_ok(mid_builds == 0, "nothing was rebuilt while the pointer was moving (%d)" % mid_builds)
	_ok(HouseInteriorBuilder.stat_builds - b0 == 1, "the interior was rebuilt once for the drag (%d)" % (HouseInteriorBuilder.stat_builds - b0))
	await _undo_key(vp, tree)
	_ok(absf(float(HouseDoc.storey(ui.doc(), 0)["openings"][win_id]["at"]) - at0) < 1e-6, "Ctrl+Z puts the window back")

	# --- 3. drag the chair 1 m (walls down: with the walls up the chair stands inside a
	# closed house, and nothing that cannot be seen is picked)
	ui.set_view_mode(HouseCut.DOWN)
	await _frames(tree, 20)
	var chair := ui.canvas().furn_item(chair_uid)
	var cc: Vector2 = chair["centre"]
	var chair_top := Vector3(cc.x, HouseDoc.storey_y(ui.doc(), 0) + HousePick3D.item_height(chair) * 0.5, cc.y)
	cp = await _aim(ui, tree, chair_top, "furn", chair_uid, 0.9)
	_ok(cp.x >= 0.0, "some view puts a pick on the chair")
	if cp.x >= 0.0:
		var ray := st.pick_ray_local(ui.house_3d(), cp)
		var pk := ui.pick_3d(cp)
		var plane := HousePick3D.drag_plane(pk, ui.doc(), ui.furniture(), ui.pick_spec())
		var h0: Variant = HousePick3D.plane_hit(plane, ray["origin"], ray["dir"])
		var to_c := _cpos(ui, (h0 as Vector3) + Vector3(1.0, 0, 0))
		await HarnessInput.click(vp, _scr(ui, cp))
		await _frames(tree, 10)
		undo0 = ui.undo_depth()
		await _drag(ui, vp, tree, _scr(ui, cp), _scr(ui, to_c))
		var c1: Vector2 = ui.canvas().furn_item(chair_uid)["centre"]
		_ok(absf(c1.x - cc.x - 1.0) < 0.15 and absf(c1.y - cc.y) < 0.15, "the chair moved 1 m across the floor (%s -> %s)" % [str(cc), str(c1)])
		_ok(ui.undo_depth() == undo0 + 1, "one undo step for the chair")
		await _undo_key(vp, tree)
		var c2: Vector2 = ui.canvas().furn_item(chair_uid)["centre"]
		_ok(c2.distance_to(cc) < 0.05, "Ctrl+Z puts the chair back")
	await _shot(vp, "02_chair")

	# --- 4. walls down: the partition 0.5 m
	ui.set_view_mode(HouseCut.DOWN)
	await _frames(tree, 20)
	var part_id := ""
	for wid: String in plan["walls"]:
		var wa2 := HousePlan.pos(plan, str(plan["walls"][wid]["a"]))
		var wb2 := HousePlan.pos(plan, str(plan["walls"][wid]["b"]))
		if absf(wa2.x) < 0.01 and absf(wb2.x) < 0.01:
			part_id = wid
	_ok(part_id != "", "the partition is found")
	var areas0: Array = []
	for r: Dictionary in HousePlan.rooms(plan):
		areas0.append(snappedf(float(r["area"]), 0.01))
	var ptop := Vector3(0.0, HouseDoc.storey_y(ui.doc(), 0) + HouseCut.KNEE_M * 0.5, 1.8)
	cp = await _aim(ui, tree, ptop, "wall", part_id, 0.9)
	_ok(cp.x >= 0.0, "walls down: a pick lands on the partition")
	if cp.x >= 0.0:
		var ray2 := st.pick_ray_local(ui.house_3d(), cp)
		var pk2 := ui.pick_3d(cp)
		var plane2 := HousePick3D.drag_plane(pk2, ui.doc(), ui.furniture(), ui.pick_spec())
		var g0: Variant = HousePick3D.plane_hit(plane2, ray2["origin"], ray2["dir"])
		var to2 := _cpos(ui, (g0 as Vector3) + Vector3(0.5, 0, 0))
		await HarnessInput.click(vp, _scr(ui, cp))
		await _frames(tree, 10)
		undo0 = ui.undo_depth()
		await _drag(ui, vp, tree, _scr(ui, cp), _scr(ui, to2))
		var areas1: Array = []
		for r2: Dictionary in HousePlan.rooms(HouseDoc.storey(ui.doc(), 0)):
			areas1.append(snappedf(float(r2["area"]), 0.01))
		_ok(var_to_str(areas0) != var_to_str(areas1), "the rooms' areas changed (%s -> %s)" % [str(areas0), str(areas1)])
		_ok(ui.undo_depth() == undo0 + 1, "one undo step for the partition")
		await _undo_key(vp, tree)
		var areas2: Array = []
		for r3: Dictionary in HousePlan.rooms(HouseDoc.storey(ui.doc(), 0)):
			areas2.append(snappedf(float(r3["area"]), 0.01))
		_ok(var_to_str(areas2) == var_to_str(areas0), "Ctrl+Z puts the partition back")
	await _shot(vp, "03_walls_down")

	# --- 5. a storey-2 wall
	ui.set_view_mode(HouseCut.UP)
	await _frames(tree, 20)
	ui.set_storey(0)
	await _frames(tree, 10)
	var plan1 := HouseDoc.storey(ui.doc(), 1)
	var n_wall := ""
	var n_best := -INF
	for wid: String in plan1["walls"]:
		var wa3 := HousePlan.pos(plan1, str(plan1["walls"][wid]["a"]))
		var wb3 := HousePlan.pos(plan1, str(plan1["walls"][wid]["b"]))
		if absf(wa3.x - wb3.x) > 1.0 and (wa3.y + wb3.y) * 0.5 > n_best:
			n_best = (wa3.y + wb3.y) * 0.5
			n_wall = wid
	var w1: Dictionary = plan1["walls"][n_wall]
	var a1 := HousePlan.pos(plan1, str(w1["a"]))
	var b1 := HousePlan.pos(plan1, str(w1["b"]))
	var m1 := (a1 + b1) * 0.5 + (a1 - b1).normalized() * 1.2
	var up_target := Vector3(m1.x, HouseDoc.storey_y(ui.doc(), 1) + 1.0, m1.y)
	cp = await _aim(ui, tree, up_target, "wall", n_wall)
	_ok(cp.x >= 0.0, "walls up: a pick lands on a storey-2 wall")
	if cp.x >= 0.0:
		await HarnessInput.click(vp, _scr(ui, cp))
		await _frames(tree, 12)
		var s5 := ui.selection()
		_ok(str(s5.get("kind", "")) == "wall" and int(s5.get("storey", -1)) == 1 and ui.canvas().si == 1, "the click selected a storey-2 wall and made it the storey (si %d)" % ui.canvas().si)
	ui.set_storey(0)
	ui.set_view_mode(HouseCut.CUT)
	await _frames(tree, 20)
	var up_btn := ui.find_child("view_storey_up", true, false) as Button
	_ok(up_btn != null, "the storey-up chevron is there")
	if up_btn != null:
		await HarnessInput.click(vp, HarnessInput.center_of(up_btn))
		await _frames(tree, 15)
	_ok(ui.canvas().si == 1, "a REAL click on the chevron looks into storey 2")
	ui.canvas().select({})
	cp = await _aim(ui, tree, up_target, "wall", n_wall)
	if cp.x < 0.0:
		# the cut may have taken that wall down: any storey-2 wall will do
		for wid: String in plan1["walls"]:
			var wq: Dictionary = plan1["walls"][wid]
			var aq := HousePlan.pos(plan1, str(wq["a"]))
			var bq := HousePlan.pos(plan1, str(wq["b"]))
			var mq := (aq + bq) * 0.5
			cp = await _aim(ui, tree, Vector3(mq.x, HouseDoc.storey_y(ui.doc(), 1) + 0.4, mq.y), "wall", wid)
			if cp.x >= 0.0:
				break
	_ok(cp.x >= 0.0, "cutaway on storey 2: a pick lands on a wall of it")
	if cp.x >= 0.0:
		await HarnessInput.click(vp, _scr(ui, cp))
		await _frames(tree, 10)
		var s5b := ui.selection()
		_ok(str(s5b.get("kind", "")) == "wall" and int(s5b.get("storey", -1)) == 1, "and selects it (%s)" % str(s5b))
	ui.set_storey(0)
	ui.canvas().select({})
	await _frames(tree, 10)

	# --- 6. cutaway: a click over a cut wall reaches the table behind it
	ui.set_view_mode(HouseCut.CUT)
	await _frames(tree, 20)
	var table := ui.canvas().furn_item(table_uid)
	var tc: Vector2 = table["centre"]
	var table_pt := Vector3(tc.x, HouseDoc.storey_y(ui.doc(), 0) + HousePick3D.item_height(table) * 0.5, tc.y)
	var found := Vector2(-1, -1)
	for k in 16:
		st.yaw = 0.8 + float(k) * 0.4
		st.pitch = 0.5
		st.update_camera()
		await _frames(tree, 4)
		var cp6 := _cpos(ui, table_pt)
		if not _inside(ui, cp6):
			continue
		var pv := ui.pick_view()
		var cutl: Array = HouseCut.walls_to_cut(ui.doc(), 0, pv["view_dir"], HouseCut.CUT)
		var ray6 := st.pick_ray_local(ui.house_3d(), cp6)
		var o6: Vector3 = ray6["origin"]
		var d6: Vector3 = ray6["dir"]
		var over := false
		for wid: String in cutl:
			var wq2: Dictionary = plan["walls"][wid]
			var aq2 := HousePlan.pos(plan, str(wq2["a"]))
			var bq2 := HousePlan.pos(plan, str(wq2["b"]))
			var hit2: Variant = Geometry2D.segment_intersects_segment(Vector2(o6.x, o6.z), Vector2(o6.x, o6.z) + Vector2(d6.x, d6.z).normalized() * 40.0, aq2, bq2)
			if hit2 != null:
				var tt := (hit2 as Vector2).distance_to(Vector2(o6.x, o6.z)) / maxf(Vector2(d6.x, d6.z).length(), 1e-6)
				if o6.y + d6.y * tt > HouseCut.KNEE_M + 0.15 and o6.y + d6.y * tt < 3.0:
					over = true
		var pk6 := ui.pick_3d(cp6)
		if over and str(pk6.get("kind", "")) == "furn":
			found = cp6
			break
	_ok(found.x >= 0.0, "a view exists where the table is picked over a cut wall")
	if found.x >= 0.0:
		await HarnessInput.click(vp, _scr(ui, found))
		await _frames(tree, 10)
		_ok(str(ui.selection().get("kind", "")) == "furn" and str(ui.selection().get("id", "")) == table_uid, "the click went over the wall onto the table (%s)" % str(ui.selection()))
		await _shot(vp, "04_table_in_cutaway")
		# --- 9. Delete in 3D takes the table away; Ctrl+Z brings it back
		var n_items := ui.furniture().size()
		await HarnessInput.key(vp, KEY_DELETE)
		await _frames(tree, 20)
		_ok(ui.furniture().size() == n_items - 1, "Delete in the 3D tab removed the table (%d -> %d)" % [n_items, ui.furniture().size()])
		await _undo_key(vp, tree)
		await _frames(tree, 20)
		_ok(ui.furniture().size() == n_items, "Ctrl+Z brought it back")
	ui.canvas().select_furn("")

	# --- 7. the deck 1 m
	ui.set_view_mode(HouseCut.UP)
	await _frames(tree, 20)
	var deck := HouseOutdoor.find(ui.doc(), deck_id)
	var dbb := HouseGeo.bounds(HouseOutdoor.poly_of(deck))
	var spec_now := ui.pick_spec()
	var dtop := HouseOutdoor.top_y(deck, HouseOutdoor.floor_step(spec_now))
	cp = await _aim(ui, tree, Vector3(dbb.get_center().x + 0.6, dtop, dbb.get_center().y), "outdoor", deck_id, 0.9)
	_ok(cp.x >= 0.0, "a pick lands on the deck")
	if cp.x >= 0.0:
		var ray7 := st.pick_ray_local(ui.house_3d(), cp)
		var pk7 := ui.pick_3d(cp)
		var plane7 := HousePick3D.drag_plane(pk7, ui.doc(), ui.furniture(), spec_now)
		var f0: Variant = HousePick3D.plane_hit(plane7, ray7["origin"], ray7["dir"])
		var to7 := _cpos(ui, (f0 as Vector3) + Vector3(1.0, 0, 0))
		await HarnessInput.click(vp, _scr(ui, cp))
		await _frames(tree, 10)
		undo0 = ui.undo_depth()
		await _drag(ui, vp, tree, _scr(ui, cp), _scr(ui, to7))
		var dbb1 := HouseGeo.bounds(HouseOutdoor.poly_of(HouseOutdoor.find(ui.doc(), deck_id)))
		_ok(absf(dbb1.position.x - dbb.position.x - 1.0) < 0.12, "the deck moved 1 m (%.3f -> %.3f)" % [dbb.position.x, dbb1.position.x])
		_ok(ui.undo_depth() == undo0 + 1, "one undo step for the deck")
		await _undo_key(vp, tree)
		var dbb2 := HouseGeo.bounds(HouseOutdoor.poly_of(HouseOutdoor.find(ui.doc(), deck_id)))
		_ok(absf(dbb2.position.x - dbb.position.x) < 0.01, "Ctrl+Z puts the deck back")
	await _shot(vp, "05_deck")

	# --- 8. a drag from nothing orbits
	await HarnessInput.mouse_move(vp, _scr(ui, Vector2(8, 8)))
	var yaw0 := st.yaw
	await HarnessInput.drag(vp, _scr(ui, Vector2(8, 8)), _scr(ui, Vector2(120, 40)), 10)
	await _frames(tree, 6)
	_ok(absf(st.yaw - yaw0) > 0.02, "a left drag from empty space orbits (yaw %.3f -> %.3f)" % [yaw0, st.yaw])
	var yaw1 := st.yaw
	var tgt1: Vector3 = st.target
	await HarnessInput.mouse_move(vp, _scr(ui, st.container.size * 0.5))
	await HarnessInput.mouse_press(vp, _scr(ui, st.container.size * 0.5), true, false, false, false, MOUSE_BUTTON_RIGHT)
	for i in range(1, 8):
		HarnessInput._push_motion(vp, _scr(ui, st.container.size * 0.5 + Vector2(float(i) * 12.0, 0)), false, false, false)
		await _frames(tree, 1)
	await HarnessInput.mouse_press(vp, _scr(ui, st.container.size * 0.5 + Vector2(84, 0)), false, false, false, false, MOUSE_BUTTON_RIGHT)
	await _frames(tree, 4)
	_ok(absf(st.yaw - yaw1) < 0.001 and st.target.distance_to(tgt1) > 0.05, "a right drag pans the view (%s -> %s)" % [str(tgt1), str(st.target)])

	var audit := UiAudit.run(vp)
	print("house3dselect: ui audit - %s" % UiAudit.summary_line(audit))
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
	print("house3dselect: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
