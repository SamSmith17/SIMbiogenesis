extends RefCounted

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

## Bathroom, bedroom and ordinary furniture in the Home designer, with REAL input
## (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_bath_bed_check.gd -Label home_bath_bed -Timeout 1200
## Run it with -UserArgs @("--window-size=1280x720") too.
## A 10 x 8 m house (living room, kitchen, bathroom, bedroom) is opened in the
## designer. A toilet, a shower and a vanity are dragged into the bathroom, a bed
## into the bedroom, a sofa into the living room and a fridge into the kitchen;
## each stands on the house at its default size. The bed is clicked, a width is
## typed (1.0 m), the King button is clicked, a height typed; the fridge's height
## is typed. The bed is a sleep space for two, the toilet a restroom, the sofa
## seats; Ctrl+Z puts the bed's size back. UiAudit on the palette and the cards.
## Shots of the plan and the 3D view. Removes the house.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("homebath %s: %s" % ["PASS" if cond else "FAIL", what])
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


## Living room west; on the east a kitchen (north), a bathroom (middle), a bedroom (south).
func _house() -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, -1.2), Vector2(4.9, -1.2), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 1.2), Vector2(4.9, 1.2), {"t": 0.12})
	HousePlan.tag_room(plan, Vector2(-2.5, 0.0), "Living", "living")
	HousePlan.tag_room(plan, Vector2(2.5, -2.5), "Kitchen", "kitchen")
	HousePlan.tag_room(plan, Vector2(2.5, 0.0), "Bathroom", "bathroom")
	HousePlan.tag_room(plan, Vector2(2.5, 2.5), "Bedroom", "bedroom")
	return HouseDoc.normalize(doc)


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
	await _frames(tree, 6)


func _reveal(c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
		p = p.get_parent()


func _place(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String, at: Vector2) -> bool:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		return false
	_reveal(b)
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


func _item(ui: HomeDesignerModal, module: String) -> Dictionary:
	for it: Dictionary in ui.furniture():
		if str(it.get("catalog", it.get("module", ""))) == module:
			return it
	return {}


## Types `text` into the inspector's length field `id` with real clicks and keys.
func _type(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, id: String, text: String) -> bool:
	var e := ui.find_child(id, true, false) as LineEdit
	if e == null:
		return false
	_reveal(e)
	await _frames(tree, 3)
	await HarnessInput.click(vp, HarnessInput.center_of(e))
	await _frames(tree, 3)
	e.select_all()
	for ch in text:
		var ev := InputEventKey.new()
		ev.pressed = true
		ev.unicode = ch.unicode_at(0)
		ev.keycode = KEY_NONE
		vp.push_input(ev)
		var up := ev.duplicate() as InputEventKey
		up.pressed = false
		vp.push_input(up)
		await tree.process_frame
	await HarnessInput.key(vp, KEY_ENTER)
	await _frames(tree, 20)
	return true


func _space_of(reg: SpaceRegistry, prop_id: String) -> Dictionary:
	if reg == null:
		return {}
	for s in reg.spaces:
		var tgt: Dictionary = (s as Dictionary).get("target", {}) as Dictionary
		if str(tgt.get("kind", "")) == "prop" and str(tgt.get("prop_id", "")) == prop_id:
			return s
	return {}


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
	_ok(not pid.is_empty(), "a house with a plan placed")
	await _frames(tree, 20)
	var err := DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 25)
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui := layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer != null else null
	_ok(err == "" and ui != null and ui.is_open(), "the home designer opens on it")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()
	cv.fit()
	await _frames(tree, 6)
	await _click_tool(ui, tree, vp, "furnish")
	_ok(cv.tool == "furnish", "the Furnish tool is armed by a click")
	for name in ["mod_hf_toilet", "mod_hf_shower", "mod_hf_vanity", "mod_hf_bed", "mod_hf_sofa", "mod_hf_desk"]:
		_ok(ui.find_child(name, true, false) is Button, "the palette lists %s" % name)
	var audit := UiAudit.run(vp)
	print("homebath: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the Furnish palette has no UI audit errors")
	await _shot(vp, "01_palette")

	# --- Into the rooms.
	for spot in [["mod_hf_toilet", Vector2(4.3, -0.7)], ["mod_hf_shower", Vector2(1.0, 0.0)],
			["mod_hf_vanity", Vector2(3.0, 0.75)], ["mod_hf_bed", Vector2(2.5, 3.0)],
			["mod_hf_sofa", Vector2(-2.5, 3.3)], ["fx_fridge", Vector2(4.3, -3.4)]]:
		_ok(await _place(ui, tree, vp, str(spot[0]), spot[1] as Vector2), "%s dragged in" % str(spot[0]))
	var reg: SpaceRegistry = loader.get("npc_spaces") as SpaceRegistry
	for k in ["toilet", "shower", "vanity", "bed", "sofa"]:
		var it := _item(ui, "hf_%s" % k)
		_ok(not it.is_empty(), "the %s is in the house" % k)
		if it.is_empty():
			continue
		var rec := PlacedPropService.get_prop_record(main, str(it["id"]))
		_ok(str(PlacedPropHosts.link_of(rec).get("id", "")) == pid, "the %s is mounted on the house" % k)
		var want := HomeFurniture.default_size(k)
		_ok((it["size"] as Vector2).is_equal_approx(Vector2(want.x, want.y)), "the %s stands at its own size %s" % [k, str(it["size"])])
		var room := HouseRooms.room_at(ui.doc(), 0, it["centre"])
		print("homebath: %s in %s" % [k, str(room.get("name", "?"))])
	var toilet := _item(ui, "hf_toilet")
	var t_sp := _space_of(reg, str(toilet.get("id", "")))
	_ok(str(t_sp.get("space_type", "")) == "restroom", "the toilet is a restroom (%s)" % str(t_sp.get("space_type", "")))
	var sofa := _item(ui, "hf_sofa")
	_ok(str(_space_of(reg, str(sofa.get("id", ""))).get("space_type", "")) == "quiet", "the sofa is a place to sit")
	var bed := _item(ui, "hf_bed")
	var b_sp := _space_of(reg, str(bed.get("id", "")))
	_ok(str(b_sp.get("space_type", "")) == "sleep" and int(b_sp.get("capacity", 0)) == 2,
		"a queen bed sleeps two (%s, %s)" % [str(b_sp.get("space_type", "")), str(b_sp.get("capacity", ""))])
	await _shot(vp, "02_placed")

	# --- The bed: select, type a width, then King, then a height.
	await HarnessInput.click(vp, _pt(ui, bed["centre"]))
	await _frames(tree, 10)
	_ok(cv.furn_sel == str(bed["uid"]), "a click selects the bed")
	_ok(ui.find_child("furn_w", true, false) is LineEdit and ui.find_child("furn_h", true, false) is LineEdit,
		"its card has width and height fields")
	var aud2 := UiAudit.run(vp)
	_ok(int(aud2.get("errors", 0)) == 0, "the bed's card has no UI audit errors (%s)" % UiAudit.summary_line(aud2))
	await _shot(vp, "03_bed_card")
	_ok(await _type(ui, tree, vp, "furn_w", "1.0m"), "a width typed")
	var bed2 := _item(ui, "hf_bed")
	_ok(absf((bed2["size"] as Vector2).x - 1.0) < 0.01, "the bed is 1.0 m wide (%s)" % str(bed2["size"]))
	b_sp = _space_of(reg, str(bed2.get("id", "")))
	_ok(int(b_sp.get("capacity", 0)) == 1, "a narrow bed sleeps one (%s)" % str(b_sp.get("capacity", "")))
	var king := ui.find_child("furn_size_king", true, false) as Button
	_ok(king != null, "the card offers King")
	if king != null:
		_reveal(king)
		await _frames(tree, 3)
		await HarnessInput.click(vp, HarnessInput.center_of(king))
		await _frames(tree, 20)
		var bed3 := _item(ui, "hf_bed")
		_ok((bed3["size"] as Vector2).is_equal_approx(Vector2(1.93, 2.03)), "King makes it 1.93 x 2.03 (%s)" % str(bed3["size"]))
	_ok(await _type(ui, tree, vp, "furn_h", "0.7m"), "a height typed")
	var bed4 := _item(ui, "hf_bed")
	_ok(absf(float(bed4.get("height", 0.0)) - 0.7) < 0.01, "the bed is 0.7 m high (%.2f)" % float(bed4.get("height", 0.0)))
	var rec4 := PlacedPropService.get_prop_record(main, str(bed4["id"]))
	var fs: Array = (rec4.get(HomeFurniture.KEY, {}) as Dictionary).get("size", [])
	_ok(fs.size() == 3 and absf(float(fs[2]) - 0.7) < 0.01 and absf(float(fs[0]) - 1.93) < 0.01,
		"the record says 1.93 x 2.03 x 0.7 (%s)" % str(fs))
	vp.gui_release_focus()  # a focused field takes Ctrl+Z for its own text
	await _frames(tree, 3)
	var undo_n := (ui.get("_undo") as Array).size()
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 25)
	print("homebath: undo steps %d -> %d, focus %s" % [undo_n, (ui.get("_undo") as Array).size(), str(vp.gui_get_focus_owner())])
	var bed5 := _item(ui, "hf_bed")
	_ok(absf(float(bed5.get("height", 0.0)) - 0.55) < 0.01, "Ctrl+Z puts the height back (%.2f)" % float(bed5.get("height", 0.0)))

	# --- The fridge: a typed height.
	var fridge := _item(ui, "fridge")
	_ok(not fridge.is_empty(), "the fridge is in the kitchen")
	if not fridge.is_empty():
		await HarnessInput.click(vp, _pt(ui, fridge["centre"]))
		await _frames(tree, 10)
		_ok(await _type(ui, tree, vp, "furn_h", "2.0m"), "the fridge's height typed")
		var f2 := _item(ui, "fridge")
		_ok(absf(float(f2.get("height", 0.0)) - 2.0) < 0.01, "the fridge is 2.0 m high (%.2f)" % float(f2.get("height", 0.0)))
		_ok(await _type(ui, tree, vp, "furn_w", "0.9m"), "the fridge's width typed")
		var f3 := _item(ui, "fridge")
		_ok(absf((f3["size"] as Vector2).x - 0.9) < 0.01 and absf(float(f3.get("height", 0.0)) - 2.0) < 0.01,
			"0.9 m wide and still 2.0 m high")
	await _shot(vp, "04_resized")

	# --- The 3D view.
	ui.set_tab(1)
	await _frames(tree, 40)
	var h3d: Variant = ui.call("house_3d") if ui.has_method("house_3d") else null
	print("homebath: 3D view open (%s)" % str(h3d != null))
	await _shot(vp, "05_3d")
	if ui.has_method("set_view_mode"):
		ui.call("set_view_mode", 2)
		await _frames(tree, 30)
		await _shot(vp, "06_walls_down")
	var aud3 := UiAudit.run(vp)
	_ok(int(aud3.get("errors", 0)) == 0, "the 3D tab has no UI audit errors (%s)" % UiAudit.summary_line(aud3))
	ui.set_tab(0)
	await _frames(tree, 6)

	ui.close()
	await _frames(tree, 5)
	if loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", pid)
	await _frames(tree, 10)
	var ok := _fails.is_empty()
	print("homebath %s" % ("PASS" if ok else "FAIL"))
	return {"ok": ok, "fails": _fails}
