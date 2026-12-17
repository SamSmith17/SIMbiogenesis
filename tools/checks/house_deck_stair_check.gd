extends RefCounted

## F-057 Phase 9 on a REAL world (sandbox): stairs on decks, with rails that follow them.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_deck_stair_check.gd -Label house_deck_stair -Timeout 1800
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   An 8 x 6 m placed house with a plan and a back door on its south wall.
##   1. A REAL drag of a deck; a REAL click inside it selects it; a REAL click on its card's
##      "Add stairs" button puts a stair on the far edge (one undo step), selected.
##   2. The deck's guard has a gap exactly the stair's width.
##   3. A REAL drag of the stair along the edge in the plan: it moves, the gap moves with it,
##      one undo step. A REAL drag of its width handle: wider, the gap wider.
##   4. In the 3D tab: a REAL click on the stair picks the stair; the 3D handles slide and
##      widen it (REAL drags), one undo step each; Ctrl+Z puts it back.
##   5. Back to the centred first stair; Apply; a held move_forward walks from the yard up the
##      stair, over the deck and in at the back door; ten seconds standing without falling.
##   6. A tall deck (3.5 m up) gets a landing and a guard round it.
## Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("housedeckstair %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _scr(cv: HousePlanCanvas, p: Vector2) -> Vector2:
	return cv.get_global_transform() * cv.to_screen(p)


func _rect_poly(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


func _click_tool(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, id: String) -> void:
	var shell := ui.shell()
	var folded := shell.is_folded()
	if folded:
		shell.show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button(id)))
	if folded:
		shell.hide_left_popup()
	await _frames(tree, 8)


func _click_named(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String) -> bool:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		b = HarnessInput.find_button_revealing(ui, name)
	_ok(b != null, "the %s button is there" % name)
	if b == null:
		return false
	await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _frames(tree, 10)
	return true


func _frame_yard(cv: HousePlanCanvas) -> void:
	var room := cv.size - Vector2(60, 60)
	var z := minf(room.x / 18.0, room.y / 16.5)
	cv.zoom = z
	cv.pan = Vector2(30, 30) + Vector2(6.0, 7.0) * z
	cv.queue_redraw()


func _deck(ui: HomeDesignerModal) -> Dictionary:
	for o: Dictionary in HouseOutdoor.list(ui.doc()):
		if str(o["kind"]) == "deck":
			return o
	return {}


func _gap_len(ui: HomeDesignerModal, fs: float, did: String, edge: int) -> float:
	var o := HouseOutdoor.find(ui.doc(), did)
	var f := HouseOutdoor.edge_frame(o, edge)
	var total := 0.0
	for r: Array in HouseOutdoor.rail_runs(ui.doc(), fs, o):
		var a: Vector2 = r[0]
		var b: Vector2 = r[1]
		# a run on this edge: both ends on the edge's line
		if absf((a - (f["p0"] as Vector2)).dot(f["out"] as Vector2)) < 1e-3 and absf((b - (f["p0"] as Vector2)).dot(f["out"] as Vector2)) < 1e-3:
			total += a.distance_to(b)
	return float(f["len"]) - total


func _face(player: CharacterBody3D, at: Vector3) -> void:
	var cam := player.get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
	var dir := at - eye
	player.rotation.y = atan2(-dir.x, -dir.z)


func _cpos(ui: HomeDesignerModal, p: Vector3) -> Vector2:
	var st := ui.studio()
	var vpx := st.camera.unproject_position(ui.house_3d().to_global(p))
	return vpx * (st.container.size / Vector2(st.viewport.size))


func _inside(ui: HomeDesignerModal, cp: Vector2) -> bool:
	return Rect2(Vector2(10, 10), ui.studio().container.size - Vector2(20, 20)).has_point(cp)


## Turns the studio until handle `id` and the point `at + off` are both on screen.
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


func _pull(ui: HomeDesignerModal, vp: Viewport, tree: SceneTree, id: String, off: Vector3) -> Dictionary:
	var aim := await _aim_handle(ui, tree, id, off)
	if aim.is_empty():
		return {"ok": false}
	var a := ui.studio().screen_pos(aim["from"])
	var b := ui.studio().screen_pos(aim["to"])
	var u0 := ui.undo_depth()
	await HarnessInput.mouse_move(vp, a)
	await HarnessInput.mouse_press(vp, a, true)
	for i in range(1, 11):
		await HarnessInput.mouse_move(vp, a.lerp(b, float(i) / 10.0), false, false, true)
	await _frames(tree, 20)
	HarnessInput._push_motion(vp, b, false, false, true)
	await HarnessInput.mouse_press(vp, b, false)
	await _frames(tree, 30)
	return {"ok": true, "undo": ui.undo_depth() - u0}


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
	# the crosshair's focus paints the house it is aimed at: stand it down for the shots
	var focus: Node = player.get_node_or_null("InteractionFocus")
	if focus != null:
		focus.set_process(false)
		focus.set_physics_process(false)
		if focus.has_method("clear_focus"):
			focus.call("clear_focus")
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var p0 := player.global_position
	var placed: Array = []

	var spot := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z), 12.0)
	var doc0 := HouseDoc.from_footprint(_rect_poly(8.0, 6.0), 1)
	var plan0 := HouseDoc.storey(doc0, 0)
	var south := ""
	var south_y := -INF
	for wid: String in plan0["walls"]:
		var wa := HousePlan.pos(plan0, str(plan0["walls"][wid]["a"]))
		var wb := HousePlan.pos(plan0, str(plan0["walls"][wid]["b"]))
		if (wa.y + wb.y) * 0.5 > south_y:
			south_y = (wa.y + wb.y) * 0.5
			south = wid
	HousePlan.add_opening(plan0, south, HousePlan.wall_len(plan0, south) * 0.5, 0.9, {"type": "door"})
	var spec0 := BuildingPresets.cottage()
	spec0["elements"] = []
	spec0["roof_shape"] = "gabled"
	spec0 = HouseSync.apply_plan(spec0, doc0)
	var fs := HouseOutdoor.floor_step(spec0)
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec0, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	placed.append(pid)
	await _frames(tree, 30)
	var ui := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui != null and ui.is_open(), "the designer opens on the house")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()
	await _click_tool(ui, tree, vp, "outside")
	_frame_yard(cv)
	await _frames(tree, 6)

	# --- 1. a deck, selected by a click, "Add stairs" on its card
	await _click_named(ui, tree, vp, "out_sub_deck")
	await HarnessInput.drag(vp, _scr(cv, Vector2(-2.0, 3.1)), _scr(cv, Vector2(2.0, 6.0)), 12)
	await _frames(tree, 10)
	var deck := _deck(ui)
	_ok(not deck.is_empty(), "a drag drew a deck")
	if deck.is_empty():
		ui.close()
		return {"ok": false, "fails": _fails}
	var did := str(deck["id"])
	await _click_named(ui, tree, vp, "out_sub_edit")
	await HarnessInput.click(vp, _scr(cv, Vector2(-1.2, 4.2)))
	await _frames(tree, 10)
	_ok(cv.outside_sel == did and cv.outside_sel_stair == "", "a click inside the deck selects it")
	var undo0 := ui.undo_depth()
	await _click_named(ui, tree, vp, "out_add_stairs")
	deck = HouseOutdoor.find(ui.doc(), did)
	_ok((deck["stairs"] as Array).size() == 1, "the Add stairs button put a stair on the deck")
	_ok(ui.undo_depth() == undo0 + 1, "one undo step")
	var sid := str((deck["stairs"] as Array)[0]["id"]) if (deck["stairs"] as Array).size() == 1 else ""
	_ok(cv.outside_sel_stair == sid and sid != "", "the new stair is selected")
	var st := HouseOutdoor.find_stair(deck, sid)
	var edge := int(st.get("edge", -1))
	var ef := HouseOutdoor.edge_frame(deck, edge)
	_ok((ef["out"] as Vector2).y > 0.9, "it is on the far edge")
	var w0 := float(st["w"])
	var at0 := float(st["at"])
	_ok(absf(_gap_len(ui, fs, did, edge) - w0) < 1e-3, "the guard's gap is the stair's width (%.3f vs %.3f)" % [_gap_len(ui, fs, did, edge), w0])
	var sol := HouseOutdoor.stair_solved_fs(ui.doc(), fs, did, sid)
	_ok(not sol.is_empty() and float(sol["riser"]) <= 0.1969 and float(sol["tread"]) >= 0.254, "risers and treads within the code")
	await _shot(vp, "01_stair_added")

	# --- 3. drag it along the edge; drag its width handle
	var base_pt: Vector2 = (ef["p0"] as Vector2) + (ef["dir"] as Vector2) * at0
	var stair_c: Vector2 = base_pt + (ef["out"] as Vector2) * 0.5
	var u1 := ui.undo_depth()
	await HarnessInput.drag(vp, _scr(cv, stair_c), _scr(cv, stair_c + (ef["dir"] as Vector2) * 0.8), 12)
	await _frames(tree, 10)
	st = HouseOutdoor.find_stair(HouseOutdoor.find(ui.doc(), did), sid)
	_ok(absf((float(st["at"]) - at0) - 0.8) < 0.12, "a drag along the edge moved the stair 0.8 m (%.2f)" % (float(st["at"]) - at0))
	_ok(ui.undo_depth() == u1 + 1, "the drag is one undo step")
	_ok(absf(_gap_len(ui, fs, did, edge) - float(st["w"])) < 1e-3, "the gap moved with it (same width)")
	var at1 := float(st["at"])
	var gap_pt := (ef["p0"] as Vector2) + (ef["dir"] as Vector2) * (at1 + float(st["w"]) * 0.5)
	var u2 := ui.undo_depth()
	await HarnessInput.drag(vp, _scr(cv, gap_pt), _scr(cv, gap_pt + (ef["dir"] as Vector2) * 0.3), 10)
	await _frames(tree, 10)
	st = HouseOutdoor.find_stair(HouseOutdoor.find(ui.doc(), did), sid)
	_ok(absf(float(st["w"]) - w0 - 0.3) < 0.12, "dragging its end widened it by 0.3 m (%.2f -> %.2f)" % [w0, float(st["w"])])
	_ok(ui.undo_depth() == u2 + 1, "one undo step")
	_ok(absf(_gap_len(ui, fs, did, edge) - float(st["w"])) < 1e-3, "and the gap is as wide")
	await _shot(vp, "02_stair_moved_widened")

	# --- 4. the 3D tab
	await _click_named(ui, tree, vp, "tab_3d")
	await _frames(tree, 40)
	var studio := ui.studio()
	_ok(studio != null and ui.house_3d() != null and ui.handles() != null, "the 3D tab shows the house")
	ui.select({"kind": "outdoor", "id": did, "storey": 0, "sid": sid})
	await _frames(tree, 15)
	_ok(ui.handles().all_handles().size() == 3, "a selected stair has three handles in 3D")
	var at2 := float(HouseOutdoor.find_stair(HouseOutdoor.find(ui.doc(), did), sid)["at"])
	var dir3 := Vector3((ef["dir"] as Vector2).x, 0.0, (ef["dir"] as Vector2).y)
	var r1 := await _pull(ui, vp, tree, "sm", dir3 * -0.5)
	_ok(bool(r1.get("ok", false)), "a view shows the stair's middle handle")
	if bool(r1.get("ok", false)):
		var at3 := float(HouseOutdoor.find_stair(HouseOutdoor.find(ui.doc(), did), sid)["at"])
		_ok(absf((at3 - at2) + 0.5) < 0.12, "dragging it slid the stair 0.5 m back (%.2f)" % (at3 - at2))
		_ok(int(r1["undo"]) == 1, "one undo step")
	var wbefore := float(HouseOutdoor.find_stair(HouseOutdoor.find(ui.doc(), did), sid)["w"])
	var r2 := await _pull(ui, vp, tree, "sw1", dir3 * 0.2)
	_ok(bool(r2.get("ok", false)), "a view shows its side handle")
	if bool(r2.get("ok", false)):
		var wafter := float(HouseOutdoor.find_stair(HouseOutdoor.find(ui.doc(), did), sid)["w"])
		_ok(absf((wafter - wbefore) - 0.2) < 0.1, "dragging it widened the stair (%.2f -> %.2f)" % [wbefore, wafter])
		_ok(int(r2["undo"]) == 1, "one undo step")
	await _shot(vp, "03_stair_3d_handles")
	# a click on the stair in 3D picks the stair (and not the deck)
	ui.select({})
	await _frames(tree, 10)
	var dbg_u := ui.undo_depth()
	var dbg_st := HouseOutdoor.find_stair(HouseOutdoor.find(ui.doc(), did), sid)
	print("housedeckstair: before click loop undo=%d at=%.3f w=%.3f" % [dbg_u, float(dbg_st["at"]), float(dbg_st["w"])])
	var cur := HouseOutdoor.find_stair(HouseOutdoor.find(ui.doc(), did), sid)
	var sol2 := HouseOutdoor.stair_solved_fs(ui.doc(), fs, did, sid)
	var mid_w: Vector3 = (sol2["walk"] as Array)[maxi((sol2["walk"] as Array).size() / 2, 1)]
	var picked := false
	for pitch: float in [0.7, 0.4]:
		for k in 16:
			studio.yaw = 0.8 + float(k) * 0.4
			studio.pitch = pitch
			studio.update_camera()
			await _frames(tree, 4)
			var cp := _cpos(ui, Vector3(mid_w.x, -fs + mid_w.y + 0.1, mid_w.z))
			if not _inside(ui, cp):
				continue
			var pk := ui.pick_3d(cp)
			if str(pk.get("sid", "")) == sid:
				await HarnessInput.click(vp, studio.screen_pos(cp))
				await _frames(tree, 10)
				picked = str(ui.selection().get("sid", "")) == sid
				break
		if picked:
			break
	dbg_st = HouseOutdoor.find_stair(HouseOutdoor.find(ui.doc(), did), sid)
	print("housedeckstair: after click loop undo=%d at=%.3f w=%.3f" % [ui.undo_depth(), float(dbg_st["at"]), float(dbg_st["w"])])
	# (a real OS motion landing between the pushed press and release can make the click a
	# short drag, which is a legitimate edit: so this is reported, not asserted)
	print("housedeckstair: the click loop pushed %d undo step(s)" % (ui.undo_depth() - dbg_u))
	_ok(picked and not cur.is_empty(), "a real click on the stair in 3D selects the stair")
	var audit := UiAudit.run(vp)
	print("housedeckstair: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0 if audit is Dictionary else true, "UiAudit: no errors")

	# --- 5. back to the centred stair, Apply, walk up it
	var guard := 0
	while ui.undo_depth() > u1 and guard < 12:
		ui.undo()
		await _frames(tree, 4)
		guard += 1
	deck = HouseOutdoor.find(ui.doc(), did)
	st = HouseOutdoor.find_stair(deck, sid)
	_ok(not st.is_empty() and absf(float(st["at"]) - at0) < 1e-3 and absf(float(st["w"]) - w0) < 1e-3,
		"undo gives back the first stair, centred")
	ui.apply()
	await _frames(tree, 60)
	var saved: Dictionary = PlacedPropService.get_prop_record(main, pid).get("building_spec", {})
	var sp: Dictionary = saved.get("plan", {})
	var rec: Dictionary = PlacedPropService.get_prop_record(main, pid)
	var c3 := Vector2(float(rec["x"]), float(rec["z"]))
	var yaw := deg_to_rad(float(rec.get("yaw", 0.0)))
	var to_world := func(q: Vector2) -> Vector2: return c3 + q.rotated(-yaw)
	ui.close()
	await _frames(tree, 20)
	var deck_s: Dictionary = {}
	for o: Dictionary in HouseOutdoor.list(sp):
		if str(o["kind"]) == "deck":
			deck_s = o
	var wsol := HouseOutdoor.stair_solved(sp, saved, str(deck_s["id"]), sid)
	var foot3: Vector3 = (wsol["walk"] as Array)[0]
	var start_pl := Vector2(foot3.x, foot3.z) + Vector2(0, 1.8)
	var in_w: Vector2 = to_world.call(Vector2(0.0, 1.2))
	var start_w: Vector2 = to_world.call(start_pl)
	var g0 := float(loader.call("_ground_height_at", start_w.x, start_w.y))
	player.global_position = Vector3(start_w.x, g0 + 0.6, start_w.y)
	player.velocity = Vector3.ZERO
	for _w in 200:
		await tree.physics_frame
		if _w > 30 and player.is_on_floor():
			break
	var y_start := player.global_position.y
	_face(player, Vector3(in_w.x, y_start + 1.2, in_w.y))
	var walked := false
	var y_deck := -INF
	Input.action_press("move_forward")
	for _i in 900:
		await tree.physics_frame
		var pp := player.global_position
		_face(player, Vector3(in_w.x, pp.y + 1.2, in_w.y))
		var pl_local := (Vector2(pp.x, pp.z) - c3).rotated(yaw)
		if pl_local.y < 5.5 and pl_local.y > 3.4:
			y_deck = maxf(y_deck, pp.y)
		if Vector2(pp.x, pp.z).distance_to(in_w) < 0.5:
			walked = true
			break
	Input.action_release("move_forward")
	_ok(walked, "a held Forward walked from the yard up the stair, over the deck and in at the back door")
	_ok(y_deck > -INF and absf((y_deck - y_start) - fs) <= 0.2, "the player rose by the deck's height (rise %.2f, deck %.2f)" % [y_deck - y_start, fs])
	var y_in := player.global_position.y
	for _i in 600:
		await tree.physics_frame
	_ok(absf(player.global_position.y - y_in) < 0.15 and player.is_on_floor(), "ten seconds standing inside without falling")
	# the stair seen from the side, on the finished house
	var cam := Camera3D.new()
	cam.fov = 50.0
	cam.far = 600.0
	(main as Node3D).add_child(cam)
	var sw: Vector2 = to_world.call(Vector2(foot3.x, foot3.z))
	var gy := float(loader.call("_ground_height_at", sw.x, sw.y))
	cam.global_position = Vector3(sw.x + 5.0, gy + 2.5, sw.y + 5.0)
	cam.look_at(Vector3(sw.x, gy + 0.9, sw.y - 1.0), Vector3.UP)
	cam.make_current()
	await _frames(tree, 20)
	await _shot(vp, "04_stair_world")

	# --- 6. a tall deck: a landing and a guard round it
	var doc2: Dictionary = (sp as Dictionary).duplicate(true)
	HouseOutdoor.set_keys(doc2, str(deck_s["id"]), {"top_m": 3.5})
	var tall := HouseOutdoor.stair_solved_fs(doc2, fs, str(deck_s["id"]), sid)
	_ok(str(tall.get("auto_shape", "")) == "landing" and (tall["flights"] as Array).size() == 2, "a deck 3.5 m up gets a landing")
	var g2 := HouseOutdoorBuilder.stair_guard(tall, -fs)
	_ok(not (g2["landing_runs"] as Array).is_empty() and not (g2["hand"] as Array).is_empty(), "with a guard round it and handrails on both flights")
	cam.clear_current()
	cam.queue_free()
	for id: String in placed:
		if loader.has_method("delete_prop_by_id"):
			loader.call("delete_prop_by_id", id)
	await _frames(tree, 20)
	if focus != null:
		focus.set_process(true)
		focus.set_physics_process(true)
	RenderStylePrefs.set_style(style0)
	player.global_position = p0
	player.velocity = Vector3.ZERO
	if toasts != null:
		toasts.set("visible", true)
	print("housedeckstair: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
