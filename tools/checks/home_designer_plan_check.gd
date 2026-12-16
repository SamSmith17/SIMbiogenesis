extends RefCounted

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

## The Home designer's plan editor on a REAL world with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_designer_plan_check.gd -Label home_plan -Timeout 900
## Run it at 1080 and with -UserArgs @("--window-size=1280x720") (the left
## column folds; the check opens it to click the tools).
## A cottage is placed and opened through DesignerRegistry (the House designer,
## straight on an unplanned house), Draw the floor plan is clicked, and then everything is drawn with real clicks,
## drags and keys: an interior wall in 2 clicks, typed lengths (3.2m and
## 10'6"), a dragged corner with Ctrl+Z, a door and a window dropped on walls,
## a named room, the tape measure, a stair and an open-to-below void on a copied
## storey, Apply, reopen, and an outer corner dragged 0.5 m. Shots under
## screenshots\<label>\. Removes what it placed.

var _fails: Array = []
var _dir := ""
var _measured := -1.0


func _ok(cond: bool, what: String) -> void:
	print("homeplan %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _click_tool(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, id: String) -> void:
	var shell := ui.shell()
	var folded := shell.is_folded()
	if folded:
		shell.show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button(id)))
	if folded:
		shell.hide_left_popup()
	await _frames(tree, 4)


## Picks a style in a tool's dropdown by its id (the popup's rows are not clicked).
func _pick_style(_ui: HomeDesignerModal, tree: SceneTree, _vp: Viewport, ob: OptionButton, id: String) -> void:
	for i in ob.item_count:
		if str(ob.get_item_metadata(i)) == id:
			ob.select(i)
			ob.item_selected.emit(i)
	await _frames(tree, 2)


func _click_btn(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, b: Button) -> void:
	var shell = ui.shell() if ui != null else null
	var in_left: bool = shell != null and shell.is_folded() and b.name in [&"add_storey", &"remove_storey"]
	if in_left:
		shell.show_left_popup()
		await _frames(tree, 6)
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await _frames(tree, 3)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	if in_left:
		shell.hide_left_popup()
	await _frames(tree, 6)


## Types text as real key events (with their characters).
func _type(vp: Viewport, tree: SceneTree, text: String) -> void:
	for i in text.length():
		var ch := text[i]
		for pressed in [true, false]:
			var ev := InputEventKey.new()
			ev.unicode = ch.unicode_at(0)
			ev.keycode = _keycode_of(ch)
			ev.physical_keycode = ev.keycode
			ev.pressed = pressed
			vp.push_input(ev, true)
			await tree.process_frame


func _keycode_of(ch: String) -> Key:
	if ch >= "0" and ch <= "9":
		return (KEY_0 + int(ch)) as Key
	match ch:
		".":
			return KEY_PERIOD
		"'":
			return KEY_APOSTROPHE
		"\"":
			return KEY_APOSTROPHE
		"m":
			return KEY_M
		" ":
			return KEY_SPACE
		"x":
			return KEY_X
	return KEY_NONE


func _areas(plan: Dictionary) -> Array:
	var out: Array = []
	for r: Dictionary in HousePlan.rooms(plan):
		out.append(snappedf(float(r["net_area"]), 0.001))
	out.sort()
	return out


func _find_wall_by_inside(plan: Dictionary, want: float) -> String:
	for wid: String in plan["walls"]:
		if absf(HousePlanEdit.wall_inside_len(plan, wid) - want) < 0.0015 \
				and not bool((plan["walls"][wid] as Dictionary).get("ext", false)):
			return wid
	return ""


func _open_designer(main: Node, tree: SceneTree, pid: String) -> HomeDesignerModal:
	var err := DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 20)
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	if layer == null:
		return null
	return layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if err == "" else null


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

	# --- A cottage, opened through the registry: straight into the House designer.
	var p0 := player.global_position
	var at := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z))
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": BuildingPresets.cottage(), "collision_enabled": true}}, at.x, at.y, 0.0)
	_ok(not pid.is_empty(), "a cottage placed")
	await _frames(tree, 20)
	var err := DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 25)
	_ok(err == "", "the registry opens the house designer (%s)" % err)
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui := layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer != null else null
	_ok(ui != null and ui.is_open(), "it opens on an unplanned cottage")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	_ok(not ui.has_plan() and str(ui.target().get("kind", "")) == "prop", "the cottage has no floor plan yet")

	# --- 1. Draw the floor plan: a real click on its button on the Plan tab.
	await HarnessInput.click(vp, HarnessInput.center_of(ui.shell().find_child("tab_plan", true, false) as Button))
	await _frames(tree, 6)
	var draw_btn := ui.find_child("draw_floor_plan", true, false) as Button
	_ok(draw_btn != null and draw_btn.is_visible_in_tree(), "the Plan tab offers Draw the floor plan")
	if draw_btn == null:
		return {"ok": false, "fails": _fails}
	await _click_btn(null, tree, vp, draw_btn)
	await _frames(tree, 25)
	_ok(ui.has_plan(), "Draw the floor plan gives the house a plan")
	var shell := ui.shell()
	var cv := ui.canvas()
	cv.fit()
	await _frames(tree, 6)
	var doc := ui.doc()
	var fp0 := HouseDoc.footprint(doc)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q in fp0:
		lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
		hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	_ok(absf((hi.x - lo.x) - 8.0) < 0.001 and absf((hi.y - lo.y) - 6.0) < 0.001, "the plan is the cottage's 8 x 6 m outline")
	var plan := HouseDoc.storey(doc, 0)
	_ok((plan["walls"] as Dictionary).size() == 4 and HousePlan.rooms(plan).size() == 1, "four walls, one room")
	await _shot(vp, "01_open")
	var audit := UiAudit.run(vp)
	print("homeplan: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the open designer has no UI audit errors")
	if shell.is_folded():
		shell.show_left_popup()
		await _frames(tree, 6)
		var a2 := UiAudit.run(vp)
		_ok(int(a2.get("errors", 0)) == 0, "the folded left column's flyout has no UI audit errors")
		await _shot(vp, "01b_flyout")
		shell.hide_left_popup()
		await _frames(tree, 4)

	# --- 2. An interior wall in two clicks.
	var undo0 := ui.undo_depth()
	await _click_tool(ui, tree, vp, "wall")
	_ok(cv.tool == "wall", "the Wall tool is armed by a click")
	await HarnessInput.click(vp, _pt(ui, Vector2(0.0, -2.9)))
	await HarnessInput.click(vp, _pt(ui, Vector2(0.0, 2.9)))
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _frames(tree, 4)
	plan = HouseDoc.storey(ui.doc(), 0)
	_ok(HousePlan.rooms(plan).size() == 2, "two clicks make a partition: 1 room becomes 2 (%d)" % HousePlan.rooms(plan).size())
	_ok(cv.tool == "wall" and not cv.draft_active(), "Esc ended the chain, the tool stays armed")
	_ok(ui.undo_depth() == undo0 + 1, "one undo step for the wall")

	# --- 3. Typed lengths.
	await HarnessInput.click(vp, _pt(ui, Vector2(0.0, 0.0)))
	await HarnessInput.mouse_move(vp, _pt(ui, Vector2(2.0, 0.0)))
	await _type(vp, tree, "3.2m")
	_ok(cv.typed() == "3.2m", "typing fills the length box (%s)" % cv.typed())
	await _shot(vp, "02_typing")
	await HarnessInput.key(vp, KEY_ENTER)
	await _frames(tree, 4)
	plan = HouseDoc.storey(ui.doc(), 0)
	var w32 := _find_wall_by_inside(plan, 3.2)
	_ok(w32 != "", "3.2m Enter draws a wall whose inside length is 3.2 m (within 1.5 mm)")
	await HarnessInput.key(vp, KEY_ESCAPE)
	await HarnessInput.click(vp, _pt(ui, Vector2(0.0, 1.2)))
	await HarnessInput.mouse_move(vp, _pt(ui, Vector2(-2.0, 1.2)))
	await _type(vp, tree, "10'6\"")
	await HarnessInput.key(vp, KEY_ENTER)
	await _frames(tree, 4)
	plan = HouseDoc.storey(ui.doc(), 0)
	_ok(_find_wall_by_inside(plan, 3.2004) != "", "10'6\" Enter draws 3.2004 m")
	await HarnessInput.key(vp, KEY_ESCAPE)
	await HarnessInput.key(vp, KEY_ESCAPE)
	_ok(cv.tool == "select", "Esc with nothing under way puts the tool down")

	# --- 4. Drag a node: areas change, Ctrl+Z restores.
	var before := _areas(plan)
	var nid := ""
	for n: String in plan["nodes"]:
		if HousePlan.pos(plan, n).is_equal_approx(Vector2(0.0, 2.9)):
			nid = n
	_ok(nid != "", "found the partition's end node")
	await HarnessInput.drag(vp, _pt(ui, Vector2(0.0, 2.9)), _pt(ui, Vector2(0.6, 2.9)))
	await _frames(tree, 4)
	plan = HouseDoc.storey(ui.doc(), 0)
	var after := _areas(plan)
	_ok(after != before, "dragging the corner changes the room areas (%s -> %s)" % [str(before), str(after)])
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 4)
	plan = HouseDoc.storey(ui.doc(), 0)
	_ok(_areas(plan) == before, "Ctrl+Z puts them back")
	await HarnessInput.key(vp, KEY_Y, true)
	await _frames(tree, 4)
	_ok(_areas(HouseDoc.storey(ui.doc(), 0)) == after, "Ctrl+Y does it again")
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 4)

	# --- 5. A door onto the partition, a window onto an outer wall.
	await _click_tool(ui, tree, vp, "door")
	await HarnessInput.drag(vp, _pt(ui, Vector2(1.0, -1.8)), _pt(ui, Vector2(0.0, -1.8)))
	await _frames(tree, 4)
	plan = HouseDoc.storey(ui.doc(), 0)
	var door_id := ""
	for oid: String in plan["openings"]:
		if str(plan["openings"][oid]["type"]) == "door":
			door_id = oid
	_ok(door_id != "", "a door dragged onto the partition lands there")
	var dp := HousePlan.opening_pos(plan, door_id) if door_id != "" else Vector2.INF
	_ok(absf(dp.x) < 0.01 and absf(dp.y + 1.8) < 0.06, "at the drop point (%.2f, %.2f)" % [dp.x, dp.y])
	await _click_tool(ui, tree, vp, "window")
	await HarnessInput.click(vp, _pt(ui, Vector2(2.0, -2.9)))
	await _frames(tree, 4)
	plan = HouseDoc.storey(ui.doc(), 0)
	var win_on_outer := false
	for oid2: String in plan["openings"]:
		if str(plan["openings"][oid2]["type"]) == "window" and bool((plan["walls"][str(plan["openings"][oid2]["wall"])] as Dictionary).get("ext", false)):
			win_on_outer = true
	_ok(win_on_outer, "a window clicked onto an outer wall")
	await _shot(vp, "03_door_window")

	# --- 5b. F-057 Phase 0: the door ghost draws the tool's own style.
	await _click_tool(ui, tree, vp, "door")
	var style_opt := ui.find_child("new_style", true, false) as OptionButton
	_ok(style_opt != null, "the Door tool offers a Style")
	if style_opt != null:
		await _pick_style(ui, tree, vp, style_opt, "sliding")
		await HarnessInput.mouse_move(vp, _pt(ui, Vector2(-2.6, -2.88)))
		await HarnessInput.mouse_move(vp, _pt(ui, Vector2(-2.58, -2.9)))
		await _frames(tree, 4)
		_ok(cv.ghost_marks == ["track"], "Sliding: the ghost draws a track and no swing (%s)" % str(cv.ghost_marks))
		await _pick_style(ui, tree, vp, style_opt, "single")
		await HarnessInput.mouse_move(vp, _pt(ui, Vector2(-2.6, -2.88)))
		await HarnessInput.mouse_move(vp, _pt(ui, Vector2(-2.58, -2.9)))
		await _frames(tree, 4)
		_ok(cv.ghost_marks == ["leaf", "arc"], "Single: the ghost draws a leaf and an arc (%s)" % str(cv.ghost_marks))
		await _pick_style(ui, tree, vp, style_opt, "pocket")
		await HarnessInput.click(vp, _pt(ui, Vector2(-2.58, -2.9)))
		await _frames(tree, 4)
		var pocket_n := 0
		var plan_p := HouseDoc.storey(ui.doc(), 0)
		for oid_p: String in plan_p["openings"]:
			if str(plan_p["openings"][oid_p]["style"]) == "pocket":
				pocket_n += 1
		_ok(pocket_n == 1, "a pocket door is placed with its own style")
		await HarnessInput.key(vp, KEY_ESCAPE)

	# --- 6. Name a room (Name tool + the kind and name fields).
	await _click_tool(ui, tree, vp, "name")
	var nm := ui.find_child("name_text", true, false) as LineEdit
	var ty := ui.find_child("name_type", true, false) as OptionButton
	_ok(nm != null and ty != null, "the Name tool shows the name and kind fields")
	nm.text = "Kitchen"
	nm.text_changed.emit("Kitchen")
	for i in ty.item_count:
		if str(ty.get_item_metadata(i)) == "kitchen":
			ty.select(i)
			ty.item_selected.emit(i)
	await HarnessInput.click(vp, _pt(ui, Vector2(-2.0, -1.8)))
	await _frames(tree, 4)
	plan = HouseDoc.storey(ui.doc(), 0)
	var kitchen := false
	for r: Dictionary in HousePlan.rooms(plan):
		if str(r["name"]) == "Kitchen" and str(r["type"]) == "kitchen":
			kitchen = true
	_ok(kitchen, "the room is the Kitchen (kind kitchen)")

	# --- 7. Measure face to face.
	await _click_tool(ui, tree, vp, "measure")
	cv.measured.connect(func(l: float) -> void: _measured = l)
	await HarnessInput.click(vp, _pt(ui, Vector2(-3.79, -1.0)))
	await HarnessInput.click(vp, _pt(ui, Vector2(-0.07, -1.0)))
	await _frames(tree, 3)
	_ok(absf(_measured - 3.74) < 0.012, "the tape reads face to face: %.3f m (3.74)" % _measured)
	await _shot(vp, "04_measure")
	await HarnessInput.key(vp, KEY_ESCAPE)
	await HarnessInput.key(vp, KEY_ESCAPE)

	# --- 8. Storeys: Add storey (copy up), a stair, a void.
	var add := ui.find_child("add_storey", true, false) as Button
	await _click_btn(ui, tree, vp, add)
	_ok(HouseDoc.count(ui.doc()) == 2 and ui.storey() == 1, "Add storey copies up: 2 storeys, the new one shown")
	var up := HouseDoc.storey(ui.doc(), 1)
	_ok((up["walls"] as Dictionary).size() == (HouseDoc.storey(ui.doc(), 0)["walls"] as Dictionary).size(), "it starts as a copy of the one below")
	await HarnessInput.key(vp, KEY_PAGEDOWN)
	await _frames(tree, 4)
	_ok(ui.storey() == 0, "PgDn goes down a storey")
	await _click_tool(ui, tree, vp, "stair")
	for oid3 in ["new_shape", "new_turn"]:
		var ob := ui.find_child(oid3, true, false) as OptionButton
		_ok(ob != null, "the Stair tool offers %s" % oid3)
		if ob != null:
			for i2 in ob.item_count:
				if str(ob.get_item_metadata(i2)) == ("u" if oid3 == "new_shape" else "right"):
					ob.select(i2)
					ob.item_selected.emit(i2)
	await HarnessInput.click(vp, _pt(ui, Vector2(1.1, -2.2)))
	await _frames(tree, 4)
	_ok((ui.doc()["stairs"] as Array).size() == 1, "a click with the Stair tool places a stair")
	var sid := str(((ui.doc()["stairs"] as Array)[0] as Dictionary)["id"])
	_ok(not HouseDoc.voids(ui.doc(), 1).is_empty(), "the floor above opens over it (a stairwell)")
	await HarnessInput.key(vp, KEY_PAGEUP)
	await _frames(tree, 4)
	await _click_tool(ui, tree, vp, "void")
	await HarnessInput.drag(vp, _pt(ui, Vector2(-3.2, 0.5)), _pt(ui, Vector2(-1.6, 2.2)))
	await _frames(tree, 4)
	_ok(((HouseDoc.storey(ui.doc(), 1)["voids"]) as Array).size() == 1, "a void dragged on the upper storey")
	await _shot(vp, "05_upper_storey")
	await HarnessInput.key(vp, KEY_ESCAPE)
	ui.set_storey(0)
	await _frames(tree, 4)
	await _shot(vp, "06_ground_storey")
	var checks_all := ui.checks()
	var errs := 0
	for c in checks_all:
		if str((c as Dictionary)["level"]) == "error":
			errs += 1
	print("homeplan: checks - %d (errors %d)" % [checks_all.size(), errs])
	for c2 in checks_all:
		print("homeplan:   %s: %s" % [str((c2 as Dictionary)["level"]), str((c2 as Dictionary)["text"])])
	_ok(errs == 0, "the doc has no check errors")

	# --- 9. Apply: the record has the plan and the height follows two storeys.
	var spec_before := (PlacedPropService.get_prop_record(main, pid).get("building_spec") as Dictionary).duplicate(true)
	var apply_btn := shell.find_child("apply", true, false) as Button
	await _click_btn(ui, tree, vp, apply_btn)
	await _frames(tree, 20)
	var rec := PlacedPropService.get_prop_record(main, pid)
	var spec: Dictionary = rec.get("building_spec", {})
	_ok(HouseSync.has_plan(spec) and spec.has("footprint"), "Apply: the record has plan and footprint")
	_ok(float(spec.get("height_m", 0.0)) > 5.6, "its height follows 2 storeys (%.2f m)" % float(spec.get("height_m", 0.0)))
	_ok(not HouseSync.has_plan(spec_before), "(it had no plan before)")
	_ok(float(spec.get("wall_top_m", 0.0)) > 5.6, "wall_top_m is written")
	var pocket_el := false
	for el: Dictionary in spec.get("elements", []):
		if bool(el.get("from_plan", false)) and str(el.get("style", "")) == "pocket":
			pocket_el = true
	_ok(pocket_el, "the pocket door's element style is pocket after Apply")
	var node := PlacedPropRuntime.find_by_prop_id(main, pid)
	_ok(node != null and is_instance_valid(node), "the prop was rebuilt")

	# --- 10. Reopen: the same doc.
	var plan_json := JSON.stringify(spec["plan"])
	ui.close()
	await _frames(tree, 10)
	var ui2 := await _open_designer(main, tree, pid)
	_ok(ui2 != null and ui2.is_open(), "DesignerRegistry now opens the home designer for it")
	if ui2 == null:
		return {"ok": false, "fails": _fails}
	_ok(JSON.stringify(ui2.doc()) == plan_json, "reopened: the same document")
	_ok(ui2.undo_depth() == 0, "with a fresh undo history")

	# --- 11. Drag an outer corner 0.5 m, Apply: the footprint follows.
	ui2.set_storey(0)
	ui2.canvas().fit()
	await _frames(tree, 6)
	var pl2 := HouseDoc.storey(ui2.doc(), 0)
	var corner := Vector2.INF
	var best := -INF
	for n2: String in pl2["nodes"]:
		var q := HousePlan.pos(pl2, n2)
		if q.x + q.y > best:
			best = q.x + q.y
			corner = q
	await HarnessInput.drag(vp, _pt(ui2, corner), _pt(ui2, corner + Vector2(0.5, 0.0)))
	await _frames(tree, 4)
	var apply2 := ui2.shell().find_child("apply", true, false) as Button
	await _click_btn(ui2, tree, vp, apply2)
	await _frames(tree, 20)
	var spec2: Dictionary = PlacedPropService.get_prop_record(main, pid).get("building_spec", {})
	var fp2 := BuildingFeatures.footprint_of(spec2)
	var max_x := -INF
	for q2 in fp2:
		max_x = maxf(max_x, q2.x)
	var max_x0 := -INF
	for q3 in BuildingFeatures.footprint_of(spec):
		max_x0 = maxf(max_x0, q3.x)
	_ok(absf(max_x - max_x0 - 0.5) < 0.02, "the footprint's east edge moved 0.5 m (%.3f -> %.3f)" % [max_x0, max_x])
	_ok(PlacedPropRuntime.find_by_prop_id(main, pid) != null, "the shell was rebuilt")
	await _shot(vp, "07_after_drag")
	var audit2 := UiAudit.run(vp)
	_ok(int(audit2.get("errors", 0)) == 0, "no UI audit errors after editing")

	# --- clean up.
	ui2.close()
	await _frames(tree, 5)
	if loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", pid)
	var ok := _fails.is_empty()
	print("homeplan %s" % ("PASS" if ok else "FAIL"))
	return {"ok": ok, "fails": _fails}
