extends RefCounted

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

## The Home designer's Furnish mode on a REAL world with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_furnish_check.gd -Label home_furnish -Timeout 1200
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
## A 10 x 8 m house (living room, kitchen, bedroom) is placed with a plan and
## opened in the designer. The Furnish tool and the palette are CLICKED; a
## stove, fridge, sink and counter go into the kitchen (backs on the wall,
## every piece mounted owned on the house), a battery bank, an inverter on a
## wall, a water heater and a daybed go in other rooms (graph nodes bound),
## a piece is dragged, turned with R and taken out with Delete, a chair in a
## door's swing and an inverter hanging in the middle of a room are
## complained about, the house is moved and everything follows, a room that is
## renamed loses its prop, and the kitchen is a space the people can choose.
## Then (sandbox only) a camp is seeded near the house and the run looks for
## somebody eating in the house kitchen. Removes what it placed.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("homefurnish %s: %s" % ["PASS" if cond else "FAIL", what])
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


## Living room west; kitchen north-east (door to the living room); bedroom south-east.
func _house() -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9)), 2.45, 0.9, {"type": "door"})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(0, -3.9), Vector2(0, 0)), 1.95, 0.9, {"type": "door"})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(4.9, -3.9), Vector2(4.9, 0)), 2.0, 1.2, {"type": "window"})
	HousePlan.tag_room(plan, Vector2(-2.5, 0.0), "Living", "living")
	HousePlan.tag_room(plan, Vector2(2.5, -2.0), "Kitchen", "kitchen")
	HousePlan.tag_room(plan, Vector2(2.5, 2.0), "Bedroom", "bedroom")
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


## F-057 Phase 8: a palette card is DRAGGED into the plan (no armed pick). Returns false when the
## card is not on the palette.
func _place(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String, at: Vector2, free: bool = false) -> bool:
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


func _item(ui: HomeDesignerModal, catalog: String) -> Dictionary:
	for it: Dictionary in ui.furniture():
		if str(it.get("catalog", it.get("module", ""))) == catalog:
			return it
	return {}


func _children(main: Node, pid: String) -> Array:
	return HouseSpaces.children(main, pid)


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

	# --- The house, with a plan, opened in the designer.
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
	_ok(err == "" and ui != null and ui.is_open(), "the registry opens the home designer on it (%s)" % err)
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()
	cv.fit()
	await _frames(tree, 6)

	# --- 1. Furnish, by a real click on the tool.
	await _click_tool(ui, tree, vp, "furnish")
	_ok(cv.tool == "furnish", "the Furnish tool is armed by a click")
	var stove_btn := ui.find_child("fx_stove", true, false) as Button
	var battery_btn := ui.find_child("mod_battery_bank", true, false) as Button
	_ok(stove_btn != null and battery_btn != null, "the palette lists the stove and the battery bank")
	var audit := UiAudit.run(vp)
	print("homefurnish: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the Furnish palette has no UI audit errors")
	await _shot(vp, "01_palette")

	# --- 2. A stove against the kitchen's north wall.
	_ok(await _place(ui, tree, vp, "fx_stove", Vector2(2.6, -3.55)), "dragging Stove into the kitchen")
	var stove := _item(ui, "stove")
	_ok(not stove.is_empty(), "the stove is in the house")
	if not stove.is_empty():
		var plan0 := HouseDoc.storey(ui.doc(), 0)
		var gap := HouseRooms.wall_gap(plan0, stove["centre"], stove["size"], float(stove["yaw"]), stove["back"])
		_ok(gap < 0.02, "its back is on the wall (gap %.3f m)" % gap)
		_ok(absf(wrapf(float(stove["yaw"]), -180.0, 180.0)) < 1.0, "it faces into the room (yaw %.1f)" % float(stove["yaw"]))
	var rooms_made := HouseSpaces.room_props(main, pid)
	_ok(rooms_made.size() == 2, "the kitchen and the bedroom are props of the house (%d)" % rooms_made.size())
	var kitchen_rec: Dictionary = {}
	for k: String in rooms_made:
		if str((rooms_made[k] as Dictionary).get("space_spec", {}).get("type", "")) == "kitchen":
			kitchen_rec = rooms_made[k]
	_ok(not kitchen_rec.is_empty(), "the kitchen is a space_room prop")
	var link := PlacedPropHosts.link_of(kitchen_rec)
	_ok(str(link.get("id", "")) == pid and bool(link.get("owned", false)), "mounted on the house, owned")

	# --- 3. More kitchen pieces by clicks.
	for spot in [["fx_fridge", Vector2(4.3, -3.4)], ["fx_sink", Vector2(1.3, -3.55)], ["fx_counter_prep", Vector2(3.5, -3.55)]]:
		_ok(await _place(ui, tree, vp, str(spot[0]), spot[1] as Vector2), "%s dragged in" % str(spot[0]))
	var kitchen_items := 0
	for it: Dictionary in ui.furniture():
		if str(it["kind"]) == "fixture":
			kitchen_items += 1
	_ok(kitchen_items == 4, "four fixtures stand in the kitchen (%d)" % kitchen_items)
	var ks := SpaceDesign.normalize(HouseSpaces.room_props(main, pid).values().filter(
		func(r): return str(r.get("space_spec", {}).get("type", "")) == "kitchen")[0].get("space_spec", {}))
	var stations: Dictionary = SpaceDesign.derive(ks).get("stations", {})
	_ok(stations.has("stove") and stations.has("prep") and stations.has("wash"),
		"the kitchen has a stove, a prep counter and a sink as stations (%s)" % str(stations.keys()))
	var kitchen_sp: Dictionary = {}
	var reg: SpaceRegistry = loader.get("npc_spaces") as SpaceRegistry
	if reg != null:
		for s in reg.spaces_of_type("kitchen"):
			var tgt: Dictionary = (s as Dictionary).get("target", {}) as Dictionary
			if str(tgt.get("prop_id", "")) == str(kitchen_rec.get("id", "")):
				kitchen_sp = s
	_ok(not kitchen_sp.is_empty(), "the kitchen is a tagged space the people can choose")
	await _shot(vp, "02_kitchen")

	# --- 4. A fixture in a room of the wrong kind says why.
	var stoves0 := 0
	for it0: Dictionary in ui.furniture():
		if str(it0.get("catalog", "")) == "stove":
			stoves0 += 1
	_ok(await _place(ui, tree, vp, "fx_stove", Vector2(-2.5, -1.0)), "a stove dragged into the living room")
	_ok(ui.status_text().find("kitchen") >= 0, "it is refused in words (%s)" % ui.status_text())
	var stoves1 := 0
	for it1: Dictionary in ui.furniture():
		if str(it1.get("catalog", "")) == "stove":
			stoves1 += 1
	_ok(stoves1 == stoves0, "and not placed")

	# --- 5. Equipment: a battery bank, a water heater, an inverter on a wall.
	_ok(await _place(ui, tree, vp, "mod_battery_bank", Vector2(-4.2, 3.0)), "Battery bank dragged in")
	var bank := _item(ui, "battery_bank")
	_ok(not bank.is_empty(), "the battery bank is in the house")
	var bank_rec := PlacedPropService.get_prop_record(main, str(bank.get("id", "")))
	_ok(str(PlacedPropHosts.link_of(bank_rec).get("id", "")) == pid and bool(PlacedPropHosts.link_of(bank_rec).get("owned", false)),
		"mounted on the house, owned")
	_ok(not str(bank_rec.get("graph_item_id", "")).is_empty(), "it is a battery on the graph (%s)" % str(bank_rec.get("graph_item_id", "")))
	_ok(await _place(ui, tree, vp, "mod_water_heater", Vector2(-4.2, 0.9)), "Water heater dragged in")
	var heater := _item(ui, "water_heater")
	_ok(not heater.is_empty(), "the water heater is in the house")
	var heater_rec := PlacedPropService.get_prop_record(main, str(heater.get("id", "")))
	_ok(not str(heater_rec.get("graph_item_id", "")).is_empty(), "it is a water heater on the graph")
	_ok(await _place(ui, tree, vp, "mod_controller", Vector2(-2.5, -3.6)), "Inverter dragged in")
	var inv := _item(ui, "controller")
	_ok(not inv.is_empty(), "the inverter is in the house")
	if not inv.is_empty():
		var inv_rec := PlacedPropService.get_prop_record(main, str(inv["id"]))
		_ok(float(inv_rec.get("y_offset", 0.0)) > 0.9 or float(inv_rec.get("y", 0.0)) > 0.0, "it hangs at wall height")
		_ok(not str(inv_rec.get("graph_item_id", "")).is_empty(), "it is a controller on the graph")
	await _shot(vp, "03_equipment")

	# --- 6. Furniture: a daybed in the bedroom.
	_ok(await _place(ui, tree, vp, "mod_flat_daybed", Vector2(3.0, 3.3)), "Daybed dragged in")
	var bed := _item(ui, "flat_daybed")
	_ok(not bed.is_empty(), "the daybed is in the house")
	_ok(cv.tool == "furnish" and cv.drop_view.is_empty(), "a piece put down leaves no outline")

	# --- 7. Select, drag, turn, delete.
	await HarnessInput.click(vp, _pt(ui, bank["centre"]))
	await _frames(tree, 6)
	_ok(cv.furn_sel == str(bank["uid"]), "a click selects the battery bank")
	var from_c: Vector2 = bank["centre"]
	await HarnessInput.drag(vp, _pt(ui, from_c), _pt(ui, from_c + Vector2(0.0, -1.3)))
	await _frames(tree, 20)
	var bank2 := _item(ui, "battery_bank")
	_ok(not bank2.is_empty() and (bank2["centre"] as Vector2).distance_to(from_c) > 0.5,
		"dragging moves it (%s -> %s)" % [str(from_c), str(bank2.get("centre", ""))])
	var yaw0 := float(bank2["yaw"])
	await HarnessInput.key(vp, KEY_R)
	await _frames(tree, 20)
	var bank3 := _item(ui, "battery_bank")
	_ok(absf(wrapf(float(bank3["yaw"]) - yaw0, -180.0, 180.0)) > 80.0, "R turns it a quarter (%.0f -> %.0f)" % [yaw0, float(bank3["yaw"])])
	var rec3 := PlacedPropService.get_prop_record(main, str(bank3["id"]))
	_ok(str(PlacedPropHosts.link_of(rec3).get("id", "")) == pid, "it is still mounted on the house")

	# --- 8. Complaints: a chair in the kitchen door's swing, an inverter hanging on nothing.
	_ok(await _place(ui, tree, vp, "fx_chair", Vector2(0.45, -1.95)), "a chair (needs a dining room) dragged by the kitchen door: refused here")
	_ok(cv.tool == "furnish" and cv.drop_view.is_empty(), "the refusal leaves the tool and no outline")
	_ok(await _place(ui, tree, vp, "mod_flat_chair", Vector2(0.55, -1.95)), "the flat-pack chair dragged in")
	await _frames(tree, 10)
	var chair := _item(ui, "flat_chair")
	_ok(not chair.is_empty(), "a chair stands by the kitchen door")
	var swing_problem := false
	for ch: Dictionary in ui.furniture_problems():
		if str(ch["text"]).find("door") >= 0:
			swing_problem = true
	_ok(swing_problem, "the checks say it is in the way of a door")
	# Alt skips the wall snap: the controller then hangs where it was dropped (the drop reads Alt from the keyboard,
	# which a pushed event cannot hold, so a dropped inverter far from every wall is what shows the complaint)
	_ok(await _place(ui, tree, vp, "mod_controller", Vector2(-2.3, 2.2)), "Inverter dragged away from the walls")
	await _frames(tree, 10)
	var hung := false
	for ch2: Dictionary in ui.furniture_problems():
		if str(ch2["text"]).find("hangs on nothing") >= 0:
			hung = true
	_ok(hung, "an inverter hung where no wall is, is complained about")
	await _shot(vp, "04_complaints")

	# Delete the extra inverter (the one that hangs on nothing) with the key.
	var extra_inv := {}
	for it: Dictionary in ui.furniture():
		if str(it.get("module", "")) == "controller" and bool(it["wall"]) and (it["centre"] as Vector2).distance_to(Vector2(-2.3, 2.2)) < 1.2:
			extra_inv = it
	if not extra_inv.is_empty():
		await HarnessInput.click(vp, _pt(ui, extra_inv["centre"]))
		await _frames(tree, 6)
		var n0 := ui.furniture().size()
		await HarnessInput.key(vp, KEY_DELETE)
		await _frames(tree, 20)
		_ok(ui.furniture().size() == n0 - 1, "Delete takes the selected piece out (%d -> %d)" % [n0, ui.furniture().size()])
		_ok(PlacedPropService.get_prop_record(main, str(extra_inv["id"])).is_empty(), "and its prop is gone")

	# --- 8b. F-057 Phase 0: furniture is in the plan's undo.
	var chair2 := _item(ui, "flat_chair")
	if not chair2.is_empty():
		var c0: Vector2 = chair2["centre"]
		await HarnessInput.click(vp, _pt(ui, c0))
		await _frames(tree, 6)
		await HarnessInput.drag(vp, _pt(ui, c0), _pt(ui, c0 + Vector2(1.2, 0.9)))
		await _frames(tree, 20)
		var c1: Vector2 = _item(ui, "flat_chair").get("centre", c0)
		_ok(c1.distance_to(c0) > 0.5, "a dragged chair moved (%s -> %s)" % [str(c0), str(c1)])
		await HarnessInput.key(vp, KEY_Z, true)
		await _frames(tree, 20)
		var c2: Vector2 = _item(ui, "flat_chair").get("centre", Vector2.INF)
		_ok(c2.distance_to(c0) < 0.01, "Ctrl+Z puts the chair back within 1 cm (%.3f m off)" % c2.distance_to(c0))
		await HarnessInput.key(vp, KEY_Y, true)
		await _frames(tree, 20)
		var c3: Vector2 = _item(ui, "flat_chair").get("centre", Vector2.INF)
		_ok(c3.distance_to(c1) < 0.01, "Ctrl+Y moves it again (%.3f m off)" % c3.distance_to(c1))
	var banks0 := 0
	for it: Dictionary in ui.furniture():
		if str(it.get("module", "")) == "battery_bank":
			banks0 += 1
	_ok(await _place(ui, tree, vp, "mod_battery_bank", Vector2(-4.2, 3.3)), "Battery bank dragged in for the undo check")
	await _frames(tree, 6)
	var banks1 := 0
	for it: Dictionary in ui.furniture():
		if str(it.get("module", "")) == "battery_bank":
			banks1 += 1
	_ok(banks1 == banks0 + 1, "a second battery bank is placed (%d -> %d)" % [banks0, banks1])
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 20)
	var banks2 := 0
	for it: Dictionary in ui.furniture():
		if str(it.get("module", "")) == "battery_bank":
			banks2 += 1
	_ok(banks2 == banks0, "Ctrl+Z takes the placed battery bank away (%d)" % banks2)
	var sink := _item(ui, "sink")
	if not sink.is_empty():
		var fx_n := 0
		for it: Dictionary in ui.furniture():
			if str(it["kind"]) == "fixture":
				fx_n += 1
		await HarnessInput.click(vp, _pt(ui, sink["centre"]))
		await _frames(tree, 6)
		await HarnessInput.key(vp, KEY_DELETE)
		await _frames(tree, 20)
		var fx_n2 := 0
		for it: Dictionary in ui.furniture():
			if str(it["kind"]) == "fixture":
				fx_n2 += 1
		_ok(fx_n2 == fx_n - 1, "Delete takes the sink out (%d -> %d)" % [fx_n, fx_n2])
		await HarnessInput.key(vp, KEY_Z, true)
		await _frames(tree, 20)
		_ok(not _item(ui, "sink").is_empty(), "Ctrl+Z brings the sink back")

	# --- 9. The house moves: everything stands where it did in the house.
	var before: Dictionary = {}
	for it: Dictionary in ui.furniture():
		before[str(it["uid"])] = it["centre"]
	var hrec := PlacedPropService.get_prop_record(main, pid)
	var hx0 := float(hrec.get("x", 0.0))
	var hz0 := float(hrec.get("z", 0.0))
	var bank_before := PlacedPropService.get_prop_record(main, str(bank["id"])).duplicate(true)
	PlacedPropService.move_prop_at(main, pid, hx0 + 4.0, hz0 + 2.0)
	await _frames(tree, 20)
	var bank_now := PlacedPropService.get_prop_record(main, str(bank["id"]))
	var bank_world_dx := float(bank_now.get("x", 0.0)) - float(bank_before.get("x", 0.0))
	_ok(absf(bank_world_dx - 4.0) < 0.05, "moving the house carries the battery bank (dx %.2f m)" % bank_world_dx)
	ui.flush()
	var after := HouseSpaces.items(main, pid, ui.doc())
	var same := after.size() == before.size()
	for it2: Dictionary in after:
		if before.has(str(it2["uid"])) and (before[str(it2["uid"])] as Vector2).distance_to(it2["centre"]) > 0.05:
			same = false
	_ok(same, "every piece is where it was in the house plan")
	PlacedPropService.move_prop_at(main, pid, hx0, hz0)
	await _frames(tree, 20)

	# --- 10. Apply, rename the bedroom: its prop goes; the kitchen stays.
	var apply_btn := ui.shell().find_child("apply", true, false) as Button
	await _click_btn(tree, vp, apply_btn)
	await _frames(tree, 20)
	var rp := HouseSpaces.room_props(main, pid)
	_ok(rp.size() == 2, "Apply keeps both room props (%d)" % rp.size())
	await _click_tool(ui, tree, vp, "name")
	var ty := ui.find_child("name_type", true, false) as OptionButton
	if ty != null:
		for i in ty.item_count:
			if str(ty.get_item_metadata(i)) == "storage":
				ty.select(i)
				ty.item_selected.emit(i)
	await _frames(tree, 3)
	await HarnessInput.click(vp, _pt(ui, Vector2(2.5, 2.8)))
	await _frames(tree, 6)
	await _click_btn(tree, vp, apply_btn)
	await _frames(tree, 20)
	var rp2 := HouseSpaces.room_props(main, pid)
	_ok(rp2.size() == 1, "a bedroom made a storage room: its prop went (%d left)" % rp2.size())

	# --- 11. Audit with furniture up, then clean up the designer.
	await _click_tool(ui, tree, vp, "furnish")
	var audit2 := UiAudit.run(vp)
	print("homefurnish: ui audit - %s" % UiAudit.summary_line(audit2))
	_ok(int(audit2.get("errors", 0)) == 0, "no UI audit errors with furniture in the house")
	await _shot(vp, "05_furnished")

	# --- 12. The people: is the kitchen one they pick? (sandbox only)
	var note := await _people(main, tree, loader, pid, at, kitchen_sp, reg)
	print("homefurnish: people - %s" % note)

	ui.close()
	await _frames(tree, 5)
	var kids := _children(main, pid)
	var kid_ids: Array = []
	for r: Dictionary in kids:
		kid_ids.append(str(r["id"]))
	if loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", pid)
	await _frames(tree, 10)
	var leftover := 0
	for kid_id in kid_ids:
		if not PlacedPropService.get_prop_record(main, str(kid_id)).is_empty():
			leftover += 1
	_ok(leftover == 0, "deleting the house takes its furniture and rooms with it (%d left)" % leftover)
	var ok := _fails.is_empty()
	print("homefurnish %s" % ("PASS" if ok else "FAIL"))
	return {"ok": ok, "fails": _fails}


## The kitchen as the people see it. Cheap: the nearest hunger space to a spot in
## the house is the kitchen. Dear: a camp seeded beside the house, the clock run
## through a lunch hour, a look for a hungry person standing at the kitchen.
func _people(main: Node, tree: SceneTree, loader: Node, pid: String, at: Vector2,
		kitchen_sp: Dictionary, reg: SpaceRegistry) -> String:
	if reg == null or kitchen_sp.is_empty():
		_ok(false, "the house kitchen is a space to look at")
		return "no kitchen space"
	var main_ref := main
	var pos_of := func(sp2: Dictionary) -> Variant:
		var tg: Dictionary = sp2.get("target", {}) as Dictionary
		if str(tg.get("kind", "")) != "prop":
			return null
		var rec := PlacedPropService.get_prop_record(main_ref, str(tg.get("prop_id", "")))
		if rec.is_empty():
			return null
		return SpaceRegistry.prop_point(rec, tg.get("anchor"))
	var kp: Variant = pos_of.call(kitchen_sp)
	var near := reg.nearest_for_need("hunger", kp as Vector2, pos_of, false) if kp is Vector2 else {}
	var chosen := str(near.get("id", "")) == str(kitchen_sp.get("id", ""))
	_ok(chosen, "the house kitchen is the nearest place to eat from inside the house")
	var view: Node = ServiceLocator.graph()
	var bridge: Object = view.get("_npc_population") if view != null else null
	if view == null or bridge == null:
		return "kitchen space tagged (%s); no population bridge to run" % str(kitchen_sp.get("id", ""))
	var model = view.get("model")
	var preset: Dictionary = {}
	for p in ComponentPresets.HABITATS:
		if str((p as Dictionary).get("label", "")) == "Population":
			preset = (p as Dictionary).duplicate(true)
	if preset.is_empty():
		return "no Population preset"
	preset["scope_id"] = "root"
	preset["x"] = 0.0
	preset["y"] = 0.0
	var sp: Dictionary = preset["specs"]
	sp["occupants"] = 6.0
	sp["pop_driven"] = true
	sp["home_x"] = at.x
	sp["home_z"] = at.y
	model.add_item(preset)
	var hid := str(preset["id"])
	view.call("provision_habitat", hid, "week")
	PopTestPrefs.set_easy_override(false)
	var was := {"time_scale": main.get("time_scale"), "day_time": main.get("day_time")}
	main.set("day_time", 11.5)
	main.set("time_scale", 0.05)
	var seen := 0
	var best := INF
	for _i in 2600:
		await tree.process_frame
		var dots: Array = bridge.call("agent_dots")
		for d in dots:
			var dot: Dictionary = d
			var act := str(dot.get("activity", ""))
			if act != "hunger":
				continue
			var q: Variant = dot.get("pos")
			if q is Vector2 and kp is Vector2:
				var dist := (q as Vector2).distance_to(kp as Vector2)
				best = minf(best, dist)
				if dist < 6.0:
					seen += 1
		if seen > 3:
			break
	main.set("time_scale", float(was["time_scale"]))
	main.set("day_time", float(was["day_time"]))
	model.remove_item(hid)
	return "people eating at the house kitchen: %d samples (closest hungry person %.1f m)" % [seen, best]
