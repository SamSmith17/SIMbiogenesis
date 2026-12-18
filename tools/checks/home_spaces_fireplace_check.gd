extends RefCounted

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

## Spaces and fireplaces in the Home designer on a REAL world with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_spaces_fireplace_check.gd -Label home_spaces -Timeout 1200
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
## An open-plan house (one walled room, "Living") is placed and opened. The Space tool
## is CLICKED and a kitchen space DRAGGED out in one corner of the room: no wall is
## added, the room list has it, and a stove dragged into it is taken (the living room
## beside it refuses one). Apply makes it a kitchen the people can choose. Then the
## Fireplace tool is clicked and a click inside the west wall puts a fireplace in it,
## open into the room: no doorway, no facade door, a fire node in the 3D house, the
## inspector's rows and "Put the chimney over it". Removes what it placed.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("homespaces %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _rect(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


func _wall_between(plan: Dictionary, p: Vector2, q: Vector2) -> String:
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		if (a.distance_to(p) < 0.01 and b.distance_to(q) < 0.01) or (a.distance_to(q) < 0.01 and b.distance_to(p) < 0.01):
			return wid
	return ""


## One open room: 10 x 8 m, a front door on the south wall, one window east.
func _house() -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(5.0, 4.0), Vector2(-5.0, 4.0)), 2.0, 0.9, {"type": "door"})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(5.0, -4.0), Vector2(5.0, 4.0)), 4.0, 1.2, {"type": "window"})
	HousePlan.tag_room(plan, Vector2(-2.0, 1.0), "Living", "living")
	return HouseDoc.normalize(doc)


func _pt(ui: HomeDesignerModal, p: Vector2) -> Vector2:
	var cv := ui.canvas()
	return cv.get_global_transform() * cv.to_screen(p)


func _click_btn(tree: SceneTree, vp: Viewport, b: Button) -> void:
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await _frames(tree, 3)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _frames(tree, 6)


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


func _place(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String, at: Vector2) -> bool:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		return false
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await _frames(tree, 3)
	var a := HarnessInput.center_of(b)
	var to := _pt(ui, at)
	await HarnessInput.mouse_move(vp, a)
	await HarnessInput.mouse_press(vp, a, true)
	for i in range(1, 15):
		await HarnessInput.mouse_move(vp, a.lerp(to, float(i) / 14.0), false, false, true)
	await _frames(tree, 3)
	HarnessInput._push_motion(vp, to, false, false, true)
	await HarnessInput.mouse_press(vp, to, false)
	await _frames(tree, 14)
	return true


func _count(ui: HomeDesignerModal, catalog: String) -> int:
	var n := 0
	for it: Dictionary in ui.furniture():
		if str(it.get("catalog", it.get("module", ""))) == catalog:
			n += 1
	return n


func _select_meta(ob: OptionButton, meta: String) -> void:
	if ob == null:
		return
	for i in ob.item_count:
		if str(ob.get_item_metadata(i)) == meta:
			ob.select(i)
			ob.item_selected.emit(i)
			return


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

	var p0 := player.global_position
	var at := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z))
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), _house())
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, at.x, at.y, 0.0)
	_ok(not pid.is_empty(), "an open-plan house placed")
	await _frames(tree, 20)
	var err := DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 25)
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui := layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer != null else null
	_ok(err == "" and ui != null and ui.is_open(), "the home designer opens on it (%s)" % err)
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()
	cv.fit()
	await _frames(tree, 6)
	var walls0 := (HouseDoc.storey(ui.doc(), 0)["walls"] as Dictionary).size()

	# --- 1. A kitchen space dragged out in the room's north-east corner.
	await _click_tool(ui, tree, vp, "zone")
	_ok(cv.tool == "zone", "the Space tool is armed by a click")
	_select_meta(ui.find_child("zone_type", true, false) as OptionButton, "kitchen")
	await _frames(tree, 3)
	await HarnessInput.drag(vp, _pt(ui, Vector2(1.0, -3.85)), _pt(ui, Vector2(4.85, -0.8)), 14)
	await _frames(tree, 10)
	var plan := HouseDoc.storey(ui.doc(), 0)
	var zs: Array = plan.get("zones", [])
	_ok(zs.size() == 1, "one space drawn (%d)" % zs.size())
	_ok((plan["walls"] as Dictionary).size() == walls0, "it added no walls")
	var zid := str((zs[0] as Dictionary)["id"]) if not zs.is_empty() else ""
	_ok(not zs.is_empty() and str((zs[0] as Dictionary).get("type", "")) == "kitchen", "it is a kitchen")
	var kz := HouseRooms.room_at(ui.doc(), 0, Vector2(3.0, -2.0))
	_ok(bool(kz.get("zone", false)) and str(kz.get("type", "")) == "kitchen", "the kitchen corner is the kitchen, not the living room")
	var lv := HouseRooms.room_at(ui.doc(), 0, Vector2(-2.0, 1.0))
	_ok(str(lv.get("type", "")) == "living", "the rest is still the living room")
	var audit := UiAudit.run(vp)
	print("homespaces: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the Space tool has no UI audit errors")
	await _shot(vp, "01_space")

	# --- 2. A stove in the kitchen space is taken; one in the living room is not.
	await _click_tool(ui, tree, vp, "furnish")
	_ok(await _place(ui, tree, vp, "fx_stove", Vector2(3.0, -3.55)), "a stove dragged into the kitchen space")
	_ok(_count(ui, "stove") == 1, "it is in the house (%s)" % ui.status_text())
	_ok(await _place(ui, tree, vp, "fx_stove", Vector2(-3.0, 2.0)), "a stove dragged into the living room")
	_ok(_count(ui, "stove") == 1 and ui.status_text().find("kitchen") >= 0, "it is refused there in words (%s)" % ui.status_text())

	# --- 3. Select the space: its inspector.
	await _click_tool(ui, tree, vp, "select")
	await HarnessInput.click(vp, _pt(ui, Vector2(2.0, -1.4)))
	await _frames(tree, 30)          # the inspector rebuilds after a short settle
	_ok(str(ui.selection().get("kind", "")) == "zone", "a click in the space selects it (%s)" % str(ui.selection()))
	_ok(ui.find_child("ins_zone_type", true, false) != null, "its inspector has a Use row")
	_select_meta(ui.find_child("ins_zone_floor", true, false) as OptionButton, "tile")
	await _frames(tree, 30)
	_ok(str(HousePlan.zone(HouseDoc.storey(ui.doc(), 0), zid).get("floor", "")) == "tile", "its own floor (tile) from the inspector")

	# --- 4. A fireplace in the west wall, opening into the room.
	await _click_tool(ui, tree, vp, "fireplace")
	_ok(cv.tool == "fireplace", "the Fireplace tool is armed by a click")
	await HarnessInput.click(vp, _pt(ui, Vector2(-4.75, 0.5)))
	await _frames(tree, 10)
	plan = HouseDoc.storey(ui.doc(), 0)
	var fid := ""
	for oid: String in plan["openings"]:
		if HouseFireplace.is_fireplace(plan["openings"][oid]):
			fid = oid
	_ok(fid != "", "a click on the west wall puts a fireplace in it")
	if fid != "":
		var mk := HouseFireplace.plan_marks(plan, fid)
		var outer := HousePlan.outer_poly(plan)
		_ok(Geometry2D.is_point_in_polygon(mk["fire"], outer), "it opens into the house, not outside")
		_ok(str(ui.selection().get("kind", "")) == "opening", "the new fireplace is selected")
		_ok(ui.find_child("ins_fire_sides", true, false) != null and ui.find_child("ins_fire_chimney", true, false) != null,
			"its inspector has Open on and Put the chimney over it")
		var is_gap := false
		for g: Dictionary in HouseInteriorBuilder.door_gaps(ui.doc(), 0):
			is_gap = is_gap or str(g["opening"]) == fid
		_ok(not is_gap, "it is no doorway")
		await _click_btn(tree, vp, ui.find_child("ins_fire_chimney", true, false) as Button)
		_ok(bool(ui.spec().get("chimney", false)) and ui.spec().get("chimney_at") is Array, "the chimney stands over it")
	await _shot(vp, "02_fireplace_plan")

	# --- 5. Apply: the kitchen is a space for the people; the fire burns in 3D.
	var apply_btn := ui.shell().find_child("apply", true, false) as Button
	await _click_btn(tree, vp, apply_btn)
	await _frames(tree, 25)
	var rp := HouseSpaces.room_props(main, pid)
	var kitchen_prop := ""
	for k: String in rp:
		if str((rp[k] as Dictionary).get("space_spec", {}).get("type", "")) == "kitchen":
			kitchen_prop = str((rp[k] as Dictionary).get("id", ""))
	_ok(kitchen_prop != "", "Apply makes the kitchen space a kitchen prop of the house (%d room props)" % rp.size())
	var reg: SpaceRegistry = loader.get("npc_spaces") as SpaceRegistry
	var tagged := false
	if reg != null:
		for s in reg.spaces_of_type("kitchen"):
			if str(((s as Dictionary).get("target", {}) as Dictionary).get("prop_id", "")) == kitchen_prop:
				tagged = true
	_ok(tagged, "it is a kitchen the people can choose")
	var rec := PlacedPropService.get_prop_record(main, pid)
	var elems: Array = (rec.get("building_spec", {}) as Dictionary).get("elements", [])
	var as_door := false
	for e: Variant in elems:
		if e is Dictionary and str((e as Dictionary).get("id", "")).ends_with("_" + fid):
			as_door = true
	_ok(not as_door, "the fireplace is no door in the facade")
	var node := PlacedPropRuntime.find_by_prop_id(main, pid) as Node
	var fire: Node = null
	if node != null:
		for n in node.find_children("HearthFire_*", "", true, false):
			fire = n
	_ok(fire != null, "the placed house has a fire in its fireplace")
	ui.set_tab(1)
	await _frames(tree, 20)
	ui.set_view_mode(HouseCut.DOWN)
	await _frames(tree, 20)
	var studio_fire := ui.house_3d().find_children("HearthFire_*", "", true, false) if ui.house_3d() != null else []
	_ok(not studio_fire.is_empty(), "and so does the designer's 3D view")
	await _shot(vp, "03_fireplace_3d")
	var audit2 := UiAudit.run(vp)
	print("homespaces: ui audit 3D - %s" % UiAudit.summary_line(audit2))
	_ok(int(audit2.get("errors", 0)) == 0, "no UI audit errors on the 3D tab")
	# a close look at the fireplace in the world
	if node != null and fid != "":
		var mk2 := HouseFireplace.plan_marks(HouseDoc.storey(ui.doc(), 0), fid)
		ui.close()
		await _frames(tree, 10)
		var nf: Vector3 = (node as Node3D).global_transform * Vector3((mk2["fire"] as Vector2).x, 0.0, (mk2["fire"] as Vector2).y)
		var cam := Camera3D.new()
		main.add_child(cam)
		cam.global_position = nf + Vector3(3.2, 1.5, 0.6)
		cam.look_at(nf + Vector3(0, 0.6, 0), Vector3.UP)
		main.call("push_camera_claim", "homespaces", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
		main.set("day_time", 21.0)
		await _frames(tree, 40)
		await _shot(vp, "04_fireplace_world")
		main.call("pop_camera_claim", "homespaces")
		cam.queue_free()
		await _frames(tree, 5)
	else:
		ui.close()
	if loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", pid)
	await _frames(tree, 10)
	var ok := _fails.is_empty()
	print("homespaces %s" % ("PASS" if ok else "FAIL"))
	return {"ok": ok, "fails": _fails}
