extends RefCounted

## F-057 Phase 4 on a REAL world (sandbox): decks, porches and pergolas, with real input.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_outdoor_check.gd -Label house_outdoor -Timeout 1800
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   An 8 x 6 m placed house with a plan, a back door on its south wall, no wall features.
##   1. A REAL click on the Outside tool button (no key: D6).
##   2. A REAL drag of a 4 x 3 m deck against the back wall; a REAL click on its far edge
##      with the Stair tool; a REAL click on a side edge with the Rail tool.
##   3. A REAL drag of a porch from the front wall and of a pergola in the yard.
##   4. Five undo steps; Ctrl+Z back to nothing and Ctrl+Y forward; Apply.
##   5. A held move_forward walks from the yard up the deck stair (the player rises by the
##      deck's height over the ground), across the deck and in at the back door; ten seconds
##      standing there without falling.
##   6. Under the porch roof Shelter.probe reads covered.
##   7. An old house with a porch element and a plan: the migration status line shows, and
##      Apply leaves plan.outdoor and no porch or steps element.
##   8. Shots by day and night from four sides; UiAudit.
## Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("houseoutdoor %s: %s" % ["PASS" if cond else "FAIL", what])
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


## A sub-tool button of the Outside tool (they are in the tool options box).
func _click_sub(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String) -> void:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		b = HarnessInput.find_button_revealing(ui, name)
	_ok(b != null, "the %s button is there" % name)
	if b == null:
		return
	await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _frames(tree, 8)


## Fits the plan with room for the yard: x -6..12, z -7..9.5 (house-local metres).
func _frame_yard(cv: HousePlanCanvas) -> void:
	var room := cv.size - Vector2(60, 60)
	var z := minf(room.x / 18.0, room.y / 16.5)
	cv.zoom = z
	cv.pan = Vector2(30, 30) + Vector2(6.0, 7.0) * z
	cv.queue_redraw()


func _objects(ui: HomeDesignerModal) -> Array:
	return HouseOutdoor.list(ui.doc())


func _kind_count(ui: HomeDesignerModal, kind: String) -> int:
	var n := 0
	for o: Dictionary in _objects(ui):
		if str(o["kind"]) == kind:
			n += 1
	return n


func _first_of(ui: HomeDesignerModal, kind: String) -> Dictionary:
	for o: Dictionary in _objects(ui):
		if str(o["kind"]) == kind:
			return o
	return {}


func _face(player: CharacterBody3D, at: Vector3) -> void:
	var cam := player.get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
	var dir := at - eye
	player.rotation.y = atan2(-dir.x, -dir.z)


func _four_sides(main: Node, vp: Viewport, loader: Node, tree: SceneTree, c: Vector3, tag: String) -> void:
	var cam := Camera3D.new()
	cam.fov = 50.0
	cam.far = 600.0
	(main as Node3D).add_child(cam)
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", true)
	# The crosshair's focus follows the current camera: aimed at the house it
	# picks it as a prop and paints it with the focus highlight. Stand it down.
	var player := main.get_node_or_null("Player")
	var focus: Node = player.get_node_or_null("InteractionFocus") if player != null else null
	if focus != null:
		focus.set_process(false)
		focus.set_physics_process(false)
		if focus.has_method("clear_focus"):
			focus.call("clear_focus")
	var sides := {"north": Vector3(0, 0, -1), "east": Vector3(1, 0, 0),
		"south": Vector3(0, 0, 1), "west": Vector3(-1, 0, 0)}
	for k: String in ["north", "east", "south", "west"]:
		cam.global_position = c + (sides[k] as Vector3) * 16.0 + Vector3(0, 7.0, 0)
		cam.look_at(c + Vector3(0, 1.0, 0), Vector3.UP)
		cam.make_current()
		await _frames(tree, 20)
		await _shot(vp, "%s_%s" % [tag, k])
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", false)
	if focus != null:
		focus.set_process(true)
		focus.set_physics_process(true)
	cam.clear_current()
	cam.queue_free()


func _rect_poly(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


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
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var p0 := player.global_position
	var placed: Array = []

	# --- the house: 8 x 6 m, a back door in the middle of the south wall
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
	_ok(south != "", "the footprint has a south wall (centre line z %.2f, outer face z 3.00)" % south_y)
	if south == "":
		return {"ok": false, "fails": _fails}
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
	_ok(not pid.is_empty(), "a house with a plan placed")
	var ui := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui != null and ui.is_open(), "the designer opens on it")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()
	_ok(_objects(ui).is_empty(), "no outdoor objects yet")
	var undo0 := ui.undo_depth()

	# --- 1. the Outside tool has no key
	var ob := ui.tool_button("outside")
	_ok(ob != null and not ob.text.contains("("), "the Outside button shows no key hint")
	await _click_tool(ui, tree, vp, "outside")
	_ok(ui.tool_id() == "outside" and cv.tool == "outside", "a click on Outside arms it")
	_frame_yard(cv)
	await _frames(tree, 6)

	# --- 2. a deck against the back wall, a stair on its far edge, a rail toggled
	await _click_sub(ui, tree, vp, "out_sub_deck")
	await HarnessInput.drag(vp, _scr(cv, Vector2(-2.0, 3.1)), _scr(cv, Vector2(2.0, 6.0)), 12)
	await _frames(tree, 10)
	var deck := _first_of(ui, "deck")
	_ok(not deck.is_empty(), "a drag drew a deck")
	if deck.is_empty():
		ui.close()
		return {"ok": false, "fails": _fails}
	var dbb := HouseGeo.bounds(HouseOutdoor.poly_of(deck))
	_ok(absf(dbb.size.x - 4.0) < 0.25 and absf(dbb.size.y - 3.0) < 0.15, "it is about 4 x 3 m (%.2f x %.2f)" % [dbb.size.x, dbb.size.y])
	_ok(absf(dbb.position.y - 3.0) < 0.01, "its edge stuck to the wall (z %.3f)" % dbb.position.y)
	_ok(ui.undo_depth() == undo0 + 1, "the deck is one undo step")
	var did := str(deck["id"])
	var far_i := -1
	for i in HouseOutdoor.edge_count(deck):
		if not HouseOutdoor.touches_house(ui.doc(), deck, i) and (HouseOutdoor.edge_frame(deck, i)["out"] as Vector2).y > 0.9:
			far_i = i
	_ok(far_i >= 0, "the deck has a far edge")
	var ff := HouseOutdoor.edge_frame(deck, far_i)
	await _click_sub(ui, tree, vp, "out_sub_stair")
	var far_mid: Vector2 = ((ff["p0"] as Vector2) + (ff["p1"] as Vector2)) * 0.5
	await HarnessInput.click(vp, _scr(cv, far_mid))
	await _frames(tree, 10)
	deck = HouseOutdoor.find(ui.doc(), did)
	_ok((deck["stairs"] as Array).size() == 1, "a click on the far edge added a stair")
	_ok(ui.undo_depth() == undo0 + 2, "the stair is the second undo step")
	var sol := HouseOutdoor.stair_solved(ui.doc(), ui.spec(), did, str(deck["stairs"][0]["id"]))
	_ok(not sol.is_empty() and float(sol["riser"]) <= 0.196, "the stair's riser is at most 0.196 m")
	# a rail off on one side edge
	var side_i := -1
	for i in HouseOutdoor.edge_count(deck):
		if not HouseOutdoor.touches_house(ui.doc(), deck, i) and i != far_i:
			side_i = i
			break
	var rails0 := HouseOutdoor.rails_of(ui.doc(), fs, deck)
	var sf := HouseOutdoor.edge_frame(deck, side_i)
	await _click_sub(ui, tree, vp, "out_sub_rail")
	await HarnessInput.click(vp, _scr(cv, ((sf["p0"] as Vector2) + (sf["p1"] as Vector2)) * 0.5))
	await _frames(tree, 10)
	deck = HouseOutdoor.find(ui.doc(), did)
	var rails1 := HouseOutdoor.rails_of(ui.doc(), fs, deck)
	_ok(bool(rails0[side_i]) and not bool(rails1[side_i]), "the rail tool took the side rail away")
	_ok(ui.undo_depth() == undo0 + 3, "the rail is the third undo step")
	await HarnessInput.click(vp, _scr(cv, ((sf["p0"] as Vector2) + (sf["p1"] as Vector2)) * 0.5))
	await _frames(tree, 10)
	_ok(bool(HouseOutdoor.rails_of(ui.doc(), fs, HouseOutdoor.find(ui.doc(), did))[side_i]), "a second click puts it back")
	ui.undo()
	await _frames(tree, 4)

	# --- 3. a porch on the front wall and a pergola in the yard
	await _click_sub(ui, tree, vp, "out_sub_porch")
	await HarnessInput.drag(vp, _scr(cv, Vector2(-2.0, -3.1)), _scr(cv, Vector2(2.0, -5.0)), 12)
	await _frames(tree, 10)
	_ok(_kind_count(ui, "porch") == 1, "a drag drew a porch")
	var porch := _first_of(ui, "porch")
	var pbb := HouseGeo.bounds(HouseOutdoor.poly_of(porch))
	_ok(absf(pbb.end.y + 3.0) < 0.01, "the porch stands against the front wall (z %.3f)" % pbb.end.y)
	await _click_sub(ui, tree, vp, "out_sub_pergola")
	await HarnessInput.drag(vp, _scr(cv, Vector2(5.5, -2.0)), _scr(cv, Vector2(9.5, 1.5)), 12)
	await _frames(tree, 10)
	_ok(_kind_count(ui, "pergola") == 1, "a drag drew a pergola")
	var perg := _first_of(ui, "pergola")
	_ok(HouseOutdoor.posts(ui.doc(), perg).size() >= 4, "the pergola has posts (%d)" % HouseOutdoor.posts(ui.doc(), perg).size())
	_ok(ui.undo_depth() == undo0 + 5, "five edits so far (%d)" % (ui.undo_depth() - undo0))
	await _frames(tree, 6)
	await _shot(vp, "01_outside_plan")

	# --- 4. undo and redo, with a real Ctrl+Z
	var objs_all := var_to_str(_objects(ui))
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 6)
	_ok(_kind_count(ui, "pergola") == 0, "Ctrl+Z took the pergola away")
	for _i in 4:
		ui.undo()
		await _frames(tree, 4)
	_ok(_objects(ui).is_empty(), "five undos bring back the plain house")
	for _i in 5:
		ui.redo()
		await _frames(tree, 4)
	_ok(var_to_str(_objects(ui)) == objs_all, "five redos bring the outside back as it was")
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 4)
	await HarnessInput.key(vp, KEY_Y, true)
	await _frames(tree, 4)
	_ok(_kind_count(ui, "pergola") == 1, "Ctrl+Y brings the pergola back")
	var audit := UiAudit.run(vp)
	print("houseoutdoor: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0 if audit is Dictionary else true, "UiAudit: no errors")

	# --- Apply
	ui.apply()
	await _frames(tree, 60)
	var saved: Dictionary = PlacedPropService.get_prop_record(main, pid).get("building_spec", {})
	var sp: Dictionary = saved.get("plan", {})
	_ok(HouseOutdoor.list(sp).size() == 3, "Apply writes the three objects into the plan (%d)" % HouseOutdoor.list(sp).size())
	var has_porch_piece := false
	for pc: Dictionary in saved.get("roof_pieces", []):
		if str(pc.get("kind", "")) == "porch":
			has_porch_piece = true
	_ok(has_porch_piece, "and the porch's roof piece")
	var tprop := PlacedPropRuntime.find_by_prop_id(main, pid)
	_ok(tprop != null, "the placed house is rebuilt")
	var rec: Dictionary = PlacedPropService.get_prop_record(main, pid)
	var c3 := Vector2(float(rec["x"]), float(rec["z"]))
	var yaw := deg_to_rad(float(rec.get("yaw", 0.0)))
	var to_world := func(q: Vector2) -> Vector2: return c3 + q.rotated(-yaw)
	ui.close()
	await _frames(tree, 20)
	var spec_now: Dictionary = saved

	# --- 5. walk up the stair, across the deck and in at the back door
	var deck_s := _first_in(sp, "deck")
	var st0: Dictionary = (deck_s["stairs"] as Array)[0]
	var wsol := HouseOutdoor.stair_solved(sp, spec_now, str(deck_s["id"]), str(st0["id"]))
	var foot3: Vector3 = (wsol["walk"] as Array)[0]
	var start_pl := Vector2(foot3.x, foot3.z) + Vector2(0, 1.8)
	var door_in := Vector2(0.0, 1.2)
	var start_w: Vector2 = to_world.call(start_pl)
	var in_w: Vector2 = to_world.call(door_in)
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
		if pl_local.y < 5.0 and pl_local.y > 3.4:
			y_deck = maxf(y_deck, pp.y)
		if Vector2(pp.x, pp.z).distance_to(in_w) < 0.5:
			walked = true
			break
	Input.action_release("move_forward")
	var pe := player.global_position
	_ok(walked, "a held Forward walked from the yard up the stair, over the deck and in at the back door")
	_ok(y_deck > -INF and absf((y_deck - y_start) - (fs + 0.0)) <= 0.2,
		"the player rose by the deck's height over the ground (rise %.2f, deck %.2f)" % [y_deck - y_start, fs])
	var inside_pl := (Vector2(pe.x, pe.z) - c3).rotated(yaw)
	_ok(inside_pl.y < 2.7 and absf(inside_pl.x) < 3.9, "the player is inside the house (%.2f, %.2f)" % [inside_pl.x, inside_pl.y])
	await _shot(vp, "02_inside_after_walk")
	var y_in := player.global_position.y
	for _i in 600:
		await tree.physics_frame
	_ok(absf(player.global_position.y - y_in) < 0.15 and player.is_on_floor(), "ten seconds standing inside without falling (%.2f)" % (player.global_position.y - y_in))

	# --- 6. under the porch roof it reads covered
	var porch_s := _first_in(sp, "porch")
	var pb2 := HouseGeo.bounds(HouseOutdoor.poly_of(porch_s))
	var under_pl := pb2.get_center()
	var under_w: Vector2 = to_world.call(under_pl)
	var gp := float(loader.call("_ground_height_at", under_w.x, under_w.y))
	var pr := Shelter.probe(main as Node3D, Vector3(under_w.x, gp + fs + 1.3, under_w.y))
	_ok(float(pr.get("covered", 0.0)) > 0.5, "under the porch roof Shelter.probe reads covered (%s)" % str(pr.get("covered", "-")))
	var open_w: Vector2 = to_world.call(Vector2(7.5, 6.5))
	var go := float(loader.call("_ground_height_at", open_w.x, open_w.y))
	var po := Shelter.probe(main as Node3D, Vector3(open_w.x, go + 1.3, open_w.y))
	_ok(float(po.get("covered", 0.0)) < 0.5, "and in the open yard it does not")

	# --- 8. shots by day and night
	var centre := Vector3(c3.x, gp + 1.0, c3.y)
	await _four_sides(main, vp, loader, tree, centre, "day")
	main.set("day_time", 22.0)
	await _frames(tree, 40)
	await _four_sides(main, vp, loader, tree, centre, "night")
	main.set("day_time", 11.0)
	player.global_position = p0
	player.velocity = Vector3.ZERO

	# --- 7. an old house with a porch element: it migrates on opening
	var spot2 := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z) + Vector2(30.0, 0.0), 12.0)
	var spec2 := BuildingPresets.cottage()
	var doc2 := HouseDoc.from_footprint(BuildingFeatures.footprint_of(spec2), 1)
	spec2 = HouseSync.apply_plan(spec2, doc2)
	var has_old := false
	for e: Dictionary in spec2.get("elements", []):
		if BuildingFeatures.element_type(e) == "porch":
			has_old = true
	_ok(has_old, "the old house has a porch element and a plan")
	var pid2 := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec2, "collision_enabled": true}}, spot2.x, spot2.y, 0.0)
	placed.append(pid2)
	await _frames(tree, 30)
	var ui2 := HomeDesignerModal.open_for(tree, {"prop_id": pid2, "loader": loader})
	await _frames(tree, 30)
	_ok(ui2 != null and ui2.is_open(), "the designer opens on the old house")
	if ui2 != null and ui2.is_open():
		_ok(ui2.status_text().to_lower().contains("porch"), "the migration status line shows (%s)" % ui2.status_text())
		_ok(HouseOutdoor.list(ui2.doc()).size() >= 1 and not HouseOutdoor.needs_migration(ui2.spec()), "the porch is a plan object now")
		_ok(ui2.undo_depth() >= 1, "the migration is an undo step")
		ui2.apply()
		await _frames(tree, 40)
		var saved2: Dictionary = PlacedPropService.get_prop_record(main, pid2).get("building_spec", {})
		var old_left := 0
		for e: Dictionary in saved2.get("elements", []):
			if ["porch", "steps"].has(BuildingFeatures.element_type(e)):
				old_left += 1
		_ok(HouseOutdoor.list(saved2.get("plan", {})).size() >= 1, "Apply leaves plan.outdoor")
		_ok(old_left == 0, "and no porch or steps element")
		ui2.close()
		await _frames(tree, 10)

	for id: String in placed:
		if loader.has_method("delete_prop_by_id"):
			loader.call("delete_prop_by_id", id)
	await _frames(tree, 20)
	RenderStylePrefs.set_style(style0)
	player.global_position = p0
	player.velocity = Vector3.ZERO
	if toasts != null:
		toasts.set("visible", true)
	print("houseoutdoor: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


func _first_in(plan_doc: Dictionary, kind: String) -> Dictionary:
	for o: Dictionary in HouseOutdoor.list(plan_doc):
		if str(o["kind"]) == kind:
			return o
	return {}
