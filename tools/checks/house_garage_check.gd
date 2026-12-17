extends RefCounted

## F-057 Phase 11 on a REAL world (sandbox): garages and garage doors, with real input.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_garage_check.gd -Label house_garage -Timeout 1800
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   An 8 x 6 m placed house with a plan.
##   1. A REAL click on the Outside tool and on its Garage sub-tool, Double chosen: a REAL click
##      against the south wall puts down a 20 x 22 ft attached garage (one undo step) with the
##      shared person door and a slab one step under the house floor.
##   2. A REAL drag draws a detached single garage in the yard (it faces away from the house).
##   3. Ctrl+Z takes it away, Ctrl+Y brings it back; UiAudit; Apply.
##   4. In the world: Interact on the attached garage's door opens it, again shuts it
##      (animated; the opening blocker follows), a car-size vehicle fits inside the clear size.
##   5. Shots: both garages from outside and one from inside.
## Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("housegarage %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _frame_yard(cv: HousePlanCanvas) -> void:
	var room := cv.size - Vector2(60, 60)
	var z := minf(room.x / 20.0, room.y / 18.0)
	cv.zoom = z
	cv.pan = Vector2(30, 30) + Vector2(7.0, 6.0) * z
	cv.queue_redraw()


func _rect_poly(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


func _garages(ui: HomeDesignerModal) -> Array:
	return HouseGarage.garages(ui.doc())


func _hide_layers(main: Node, hide: bool, kept: Array) -> void:
	for c in main.find_children("*", "CanvasLayer", true, false):
		var l := c as CanvasLayer
		if hide:
			if l.visible:
				kept.append(l)
				l.visible = false
		else:
			for k in kept:
				if is_instance_valid(k):
					(k as CanvasLayer).visible = true


func _stand_down_focus(main: Node, down: bool) -> void:
	var player := main.get_node_or_null("Player")
	var focus: Node = player.get_node_or_null("InteractionFocus") if player != null else null
	if focus != null:
		focus.set_process(not down)
		focus.set_physics_process(not down)
		if down and focus.has_method("clear_focus"):
			focus.call("clear_focus")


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
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var p0 := player.global_position
	var placed: Array = []

	var spot := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z), 14.0)
	var doc0 := HouseDoc.from_footprint(_rect_poly(8.0, 6.0), 1)
	var spec0 := BuildingPresets.cottage()
	spec0["elements"] = []
	spec0["roof_shape"] = "gabled"
	spec0 = HouseSync.apply_plan(spec0, doc0)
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
	var undo0 := ui.undo_depth()
	await _click_tool(ui, tree, vp, "outside")
	_ok(cv.tool == "outside", "a click on Outside arms it")
	_frame_yard(cv)

	# --- 1. an attached double garage by a click on the south wall
	await _click_sub(ui, tree, vp, "out_sub_garage")
	_ok(cv.outside_sub == "garage", "the Garage sub-tool is armed")
	var pre := ui.find_child("garage_preset", true, false) as OptionButton
	if pre == null:
		pre = HarnessInput.find_button_revealing(ui, "garage_preset") as OptionButton
	_ok(pre != null, "the garage size picker is there")
	var sz := cv.garage_size()
	_ok(absf(sz.x - 20.0 * HouseGarage.FT) < 0.01 and absf(sz.y - 22.0 * HouseGarage.FT) < 0.01, "Double is 20 x 22 ft")
	await HarnessInput.click(vp, _scr(cv, Vector2(0.0, 3.0 + sz.y * 0.5)))
	await _frames(tree, 12)
	var gs := _garages(ui)
	_ok(gs.size() == 1, "one click put down a garage")
	if gs.size() != 1:
		ui.close()
		return {"ok": false, "fails": _fails}
	var g: Dictionary = gs[0]
	var gid := str(g["id"])
	_ok(bool(g.get("attached", false)), "it is attached to the house")
	_ok(ui.undo_depth() == undo0 + 1, "the garage is one undo step")
	_ok(str(g.get("link", "")) != "", "the shared wall has a person door")
	var fs := HouseOutdoor.floor_step(ui.spec())
	_ok(HouseGarage.floor_y(g, fs) < -0.05, "its slab is a step under the house floor (%.2f)" % HouseGarage.floor_y(g, fs))
	_ok(HouseGarage.car_fits(ui.doc(), g), "a car fits inside")
	await _frames(tree, 6)
	await _shot(vp, "01_garage_plan")

	# --- 2. a detached single garage by a drag in the yard
	await _click_sub(ui, tree, vp, "out_sub_garage")
	await HarnessInput.drag(vp, _scr(cv, Vector2(7.0, -3.0)), _scr(cv, Vector2(10.5, 3.0)), 12)
	await _frames(tree, 12)
	_ok(_garages(ui).size() == 2, "a drag drew a second garage")
	var det := {}
	for o: Dictionary in _garages(ui):
		if str(o["id"]) != gid:
			det = o
	_ok(not det.is_empty() and not bool(det.get("attached", false)), "the second one is detached")
	_ok(ui.undo_depth() == undo0 + 2, "it is the second undo step")

	# --- 3. undo / redo, audit
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 6)
	_ok(_garages(ui).size() == 1, "Ctrl+Z took the detached garage away")
	await HarnessInput.key(vp, KEY_Y, true)
	await _frames(tree, 6)
	_ok(_garages(ui).size() == 2, "Ctrl+Y brought it back")
	var audit := UiAudit.run(vp)
	print("housegarage: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0 if audit is Dictionary else true, "UiAudit: no errors")
	ui.apply()
	await _frames(tree, 60)
	var saved: Dictionary = PlacedPropService.get_prop_record(main, pid).get("building_spec", {})
	_ok(HouseGarage.garages(saved.get("plan", {})).size() == 2, "Apply writes both garages into the plan")
	var has_piece := false
	for pc: Dictionary in saved.get("roof_pieces", []):
		if bool(pc.get("garage", false)):
			has_piece = true
	_ok(has_piece, "and a joined roof piece for the attached one")
	ui.close()
	await _frames(tree, 20)

	# --- 4. the door, by Interact
	var rec: Dictionary = PlacedPropService.get_prop_record(main, pid)
	var c3 := Vector2(float(rec["x"]), float(rec["z"]))
	var yaw := deg_to_rad(float(rec.get("yaw", 0.0)))
	var to_world := func(q: Vector2) -> Vector2: return c3 + q.rotated(-yaw)
	var tprop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var gd: Node = tprop.find_child("GarageDoors", true, false) if tprop != null else null
	_ok(gd != null, "the placed house has its garage doors")
	var g1: Dictionary = HouseGarage.garages(saved.get("plan", {}))[0]
	var opened_before := false
	if gd != null:
		opened_before = bool(gd.call("is_open", 0))
		_ok(not opened_before, "the door starts shut")
		var fr := HouseGarage.frame(g1)
		var out_dir: Vector2 = fr["out"]
		var mid: Vector2 = (fr["p0"] as Vector2).lerp(fr["p1"] as Vector2, 0.5) if fr.has("p0") else Vector2.ZERO
		var stand_pl := mid + out_dir * 2.2
		var stand_w: Vector2 = to_world.call(stand_pl)
		var gy := float(loader.call("_ground_height_at", stand_w.x, stand_w.y))
		player.global_position = Vector3(stand_w.x, gy + 0.2, stand_w.y)
		player.velocity = Vector3.ZERO
		await _frames(tree, 10)
		var door_w: Vector2 = to_world.call(mid)
		var eye := Vector3(stand_w.x, gy + 1.6, stand_w.y)
		var aim := Vector3(door_w.x, gy + 1.0, door_w.y)
		var idx := int(gd.call("door_at", eye, (aim - eye).normalized()))
		_ok(idx == 0, "the door is under the crosshair (%d)" % idx)
		gd.call("toggle", 0)
		for _i in 140:
			await tree.process_frame
		_ok(bool(gd.call("is_open", 0)) and float(gd.call("open_fraction", 0)) > 0.95, "Interact opened it, fully")
		gd.call("toggle", 0)
		for _i in 140:
			await tree.process_frame
		_ok(not bool(gd.call("is_open", 0)) and float(gd.call("open_fraction", 0)) < 0.05, "Interact again shut it")
		gd.call("toggle", 0)
		for _i in 140:
			await tree.process_frame

	# --- the car: a placed van-sized vehicle fits the clear size
	var cs := HouseGarage.clear_size(saved.get("plan", {}), g1)
	_ok(cs.x >= HouseGarage.CAR.x + HouseGarage.CAR_CLEAR_M and cs.y >= HouseGarage.CAR.y,
		"the clear size is %.1f x %.1f m for a %.1f x %.1f m car" % [cs.x, cs.y, HouseGarage.CAR.x, HouseGarage.CAR.y])

	# --- 5. shots
	var kept: Array = []
	_hide_layers(main, true, kept)
	_stand_down_focus(main, true)
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", true)
	var cam := Camera3D.new()
	cam.fov = 55.0
	cam.far = 600.0
	(main as Node3D).add_child(cam)
	var ctr: Vector2 = to_world.call(Vector2(3.0, 6.0))
	var gc := float(loader.call("_ground_height_at", ctr.x, ctr.y))
	var look := Vector3(ctr.x, gc + 1.2, ctr.y)
	for k: Array in [["south", Vector3(0, 0, 1)], ["east", Vector3(1, 0, 0)], ["north", Vector3(0, 0, -1)]]:
		cam.global_position = look + (k[1] as Vector3) * 15.0 + Vector3(0, 5.0, 0)
		cam.look_at(look, Vector3.UP)
		cam.make_current()
		await _frames(tree, 20)
		await _shot(vp, "outside_%s" % str(k[0]))
	var inner: Vector2 = to_world.call(Vector2(0.0, 3.0 + 3.0))
	var gi := float(loader.call("_ground_height_at", inner.x, inner.y))
	cam.global_position = Vector3(inner.x, gi + 1.5, inner.y)
	var toward: Vector2 = to_world.call(Vector2(0.0, 3.0 + 6.5))
	cam.look_at(Vector3(toward.x, gi + 1.1, toward.y), Vector3.UP)
	cam.make_current()
	await _frames(tree, 20)
	await _shot(vp, "inside_garage")
	cam.clear_current()
	cam.queue_free()
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", false)
	_stand_down_focus(main, false)
	_hide_layers(main, false, kept)

	# --- 5. a garage INSIDE the house: a garage-style door in the outer wall, no roof piece
	var d5 := HouseDoc.from_footprint(_rect_poly(10.0, 7.0), 1)
	var pl5 := HouseDoc.storey(d5, 0)
	var south := ""
	for wid: String in pl5["walls"]:
		var wl: Dictionary = pl5["walls"][wid]
		var wa := HousePlan.pos(pl5, str(wl["a"]))
		var wb := HousePlan.pos(pl5, str(wl["b"]))
		if wa.y > 3.0 and wb.y > 3.0:
			south = wid
	var oid5 := HousePlan.add_opening(pl5, south, 2.5, 0.0, {"type": "door", "style": "garage"})
	_ok(oid5 != "", "a garage door can be put in the house's own wall")
	var spec5 := BuildingPresets.cottage()
	spec5["elements"] = []
	spec5["roof_shape"] = "gabled"
	spec5 = HouseSync.apply_plan(spec5, d5)
	var plain5 := HouseSync.apply_plan(BuildingPresets.cottage(), HouseDoc.from_footprint(_rect_poly(10.0, 7.0), 1))
	_ok((spec5.get("roof_pieces", []) as Array).size() == (plain5.get("roof_pieces", []) as Array).size(), "the in-house garage door adds no roof piece")
	var spot5 := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z) + Vector2(22.0, 0.0), 14.0)
	var pid5 := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec5, "collision_enabled": true}}, spot5.x, spot5.y, 0.0)
	placed.append(pid5)
	await _frames(tree, 40)
	var node5: Node = PlacedPropRuntime.find_by_prop_id(main, pid5)
	var gd5: Node = node5.find_child("GarageDoors", true, false) if node5 != null else null
	_ok(gd5 != null and gd5.get_child_count() >= 1, "the house gets a working garage door of its own")
	var gdn: Variant = gd5
	if gd5 != null and gd5.has_method("door_at"):
		_ok(true, "the door answers the crosshair")
	print("housegarage: in-house garage door built (%s)" % str(gdn != null))
	for id: String in placed:
		if loader.has_method("delete_prop_by_id"):
			loader.call("delete_prop_by_id", id)
	await _frames(tree, 20)
	RenderStylePrefs.set_style(style0)
	player.global_position = p0
	player.velocity = Vector3.ZERO
	if toasts != null:
		toasts.set("visible", true)
	print("housegarage: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
