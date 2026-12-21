extends RefCounted

## The House designer's Condition rows (ruins, F-045 phase 8), with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/ruins_house_ui_check.gd -Label ruins_house_ui -Timeout 900
## Also with -UserArgs @("--window-size=1280x720").
## Aim at a mapped house and press Interact (the designer opens on the street house),
## a REAL click picks "Long abandoned, 70 years, bare" in Condition, a REAL click on
## the years slider moves it: only that house's own record changes, only its block of
## the street is built again, no style record is made, the studio draws the look;
## "Same as the area" takes the record away again. UiAudit with no errors.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("ruinshouse %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _face(player: CharacterBody3D, at: Vector3) -> void:
	var cam := player.get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
	var dir := at - eye
	player.rotation.y = atan2(-dir.x, -dir.z)
	if cam != null:
		cam.rotation.x = atan2(dir.y, Vector2(dir.x, dir.z).length())


## An unstyled flat map house of 45 to 220 m2 near the player.
func _pick_house(loader: Node, p0: Vector3) -> Dictionary:
	var best := {}
	var best_d := INF
	for item: Variant in loader.call("get_osm_buildings"):
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var pts: PackedVector2Array = d.get("points", PackedVector2Array())
		var idx := int(d.get("idx", -1))
		if pts.size() < 4 or idx < 0:
			continue
		var area := BuildingBuilder.footprint_area_m2(pts)
		if area < 45.0 or area > 220.0 or bool(loader.call("is_building_replaced", idx)):
			continue
		if not (loader.call("get_building_style", idx) as Dictionary).is_empty():
			continue
		var c := BuildingBuilder.poly_centroid(pts)
		var glo := INF
		var ghi := -INF
		for p in pts:
			var gh := float(loader.call("_ground_height_at", p.x, p.y))
			glo = minf(glo, gh)
			ghi = maxf(ghi, gh)
		if ghi - glo > 0.4:
			continue
		var dist := c.distance_to(Vector2(p0.x, p0.z))
		if dist < best_d:
			best_d = dist
			best = d
	return best


## A REAL click opens the dropdown, a REAL click on its row (the signal only if
## the click missed, and the run says so).
func _pick(tree: SceneTree, vp: Viewport, opt: OptionButton, idx: int) -> bool:
	var pop := opt.get_popup()
	for _try in 2:
		if pop.visible:
			break
		await HI.click(vp, HI.center_of(opt))
		await _frames(tree, 6)
	if pop.visible and pop.item_count > idx:
		var sb := pop.get_theme_stylebox("panel")
		var top := sb.get_margin(SIDE_TOP) if sb != null else 0.0
		var bot := sb.get_margin(SIDE_BOTTOM) if sb != null else 0.0
		var row_h := (float(pop.size.y) - top - bot) / float(pop.item_count)
		var p := Vector2(pop.position) + Vector2(float(pop.size.x) * 0.5, top + row_h * (float(idx) + 0.5))
		await HI.click(vp, p)
		await _frames(tree, 6)
	if opt.selected == idx:
		return true
	print("ruinshouse note: the click missed row %d, selecting it through the signal" % idx)
	if pop.visible:
		pop.hide()
	opt.select(idx)
	opt.item_selected.emit(idx)
	await _frames(tree, 4)
	return false


func _index_of(opt: OptionButton, meta: String) -> int:
	for i in opt.item_count:
		if str(opt.get_item_metadata(i)) == meta:
			return i
	return -1


func _scroll_to(c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
		p = p.get_parent()


func _settle(tree: SceneTree, rt: RuinRuntime) -> void:
	for _i in 240:
		await tree.process_frame
		if not rt.is_busy():
			break
	await _frames(tree, 6)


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
	_ok(loader != null and player != null, "a map with a player")
	if loader == null or player == null:
		return {"ok": false, "fails": _fails}
	if bool(player.get("is_riding")) and player.has_method("_dismount_vehicle"):
		player.call("_dismount_vehicle")
		await _frames(tree, 30)
	if player.has_method("_apply_camera_mode"):
		player.call("_apply_camera_mode", false)
	var rt: RuinRuntime = loader.call("ruins")
	var layer := rt.layer
	var world_before := layer.world.duplicate(true)
	var houses_before := layer.buildings.duplicate(true)
	var styles: Variant = loader.get("_building_style_layer")
	var n_styles := (styles.get("styles") as Dictionary).size() if styles != null else -1
	var d := _pick_house(loader, player.global_position)
	_ok(not d.is_empty(), "an unstyled flat map house of 45 to 220 square metres")
	if d.is_empty():
		return {"ok": false, "fails": _fails}
	var idx := int(d["idx"])
	var pts: PackedVector2Array = d["points"]
	var cen := BuildingBuilder.poly_centroid(pts)
	var tag := str(loader.call("get_building_tag", idx))
	_ok(not houses_before.has(tag), "the house has no record of its own to start with")
	var gy := float(loader.call("_ground_height_at", cen.x, cen.y))
	player.global_position = Vector3(cen.x, gy + 0.5, cen.y + 16.0)
	player.velocity = Vector3.ZERO
	await _frames(tree, 40)
	_face(player, Vector3(cen.x, gy, cen.y))
	var focused := false
	for _i in 60:
		await HI.mouse_move(vp, vp.get_visible_rect().size * 0.5, true)
		await tree.physics_frame
		if int(loader.call("get_building_focus_idx")) == idx:
			focused = true
			break
	_ok(focused, "the crosshair is on the house")
	HI.press_action("interact")
	await _frames(tree, 30)
	var lay := main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui := lay.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if lay != null else null
	_ok(ui != null and ui.is_open() and str(ui.target().get("kind", "")) == "osm",
		"Interact opens the House designer on the street house")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	await _frames(tree, 20)
	var panel := ui.look_panel()
	var opt := panel.reveal("ruin_choice") as OptionButton
	await _frames(tree, 4)
	if opt != null:
		_scroll_to(opt)
	await _frames(tree, 6)
	_ok(opt != null and opt.is_visible_in_tree(), "the Condition section shows for a street house")
	if opt == null:
		return {"ok": false, "fails": _fails}
	_ok(str(opt.get_item_metadata(opt.selected)) == RuinModel.HOUSE_SAME, "it starts on Same as the area")

	# --- a preset by a real click
	var rebuilt0 := rt.blocks_rebuilt
	var want_blocks := RuinRuntime.blocks_of_tags(PackedStringArray([tag])).size()
	var bleak := _index_of(opt, "long_abandoned_bleak")
	var clicked := await _pick(tree, vp, opt, bleak)
	_ok(clicked, "a real click picks Long abandoned, bare")
	await _settle(tree, rt)
	var own: Dictionary = layer.buildings.get(tag, {})
	_ok(is_equal_approx(float(own.get("years", -1.0)), 70.0) and is_equal_approx(float(own.get("verdancy", -1.0)), 0.05),
		"the house's own record is 70 years, bare (%s)" % str(own))
	var others_same := true
	for t: String in layer.buildings:
		if t != tag and layer.buildings[t] != houses_before.get(t, {}):
			others_same = false
	for t: String in houses_before:
		if not layer.buildings.has(t):
			others_same = false
	_ok(others_same and layer.buildings.size() == houses_before.size() + 1, "only that house's record changed")
	_ok(layer.world == RuinModel.clean_world(world_before), "the world record is untouched")
	var built := rt.blocks_rebuilt - rebuilt0
	_ok(built >= 1 and built <= maxi(want_blocks, 1), "only its block was built again (%d of %d)" % [built, want_blocks])
	_ok(styles != null and (styles.get("styles") as Dictionary).size() == n_styles
		and (loader.call("get_building_style", idx) as Dictionary).is_empty(), "no style record was made")
	var studio := ui.studio()
	var mi: MeshInstance3D = null
	if studio != null:
		for c in studio.holder.get_children():
			if c is MeshInstance3D:
				mi = c
	_ok(mi != null and BuildingBuilder.has_ruin_look(mi.get_surface_override_material(0)),
		"the studio's house takes the ruined look")
	var note := ui.find_child("ruin_note", true, false) as Label
	_ok(note != null and note.text.begins_with("This house"), "the note says what the house is (%s)" % (note.text if note else ""))
	await _shot(vp, "01_bleak_70")

	# --- the years slider by a real click
	var yr := panel.reveal("ruin_years") as HSlider
	_ok(yr != null and yr.is_visible_in_tree(), "the years slider shows")
	if yr != null:
		_scroll_to(yr)
		await _frames(tree, 6)
		var r := yr.get_global_rect()
		var at := Vector2(r.position.x + r.size.x * 0.85, r.position.y + r.size.y * 0.5)
		await HI.click(vp, at)
		await _settle(tree, rt)
		own = layer.buildings.get(tag, {})
		_ok(float(own.get("years", 0.0)) > 150.0, "a click on the slider moves the house's years (%s)" % str(own.get("years")))
		_ok(str(opt.get_item_metadata(opt.selected)) == RuinModel.HOUSE_OWN, "the choice reads Its own")
	await _frames(tree, 20)
	await _shot(vp, "02_own_years")
	var audit := UiAudit.run(vp)
	print("ruinshouse: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the designer with Condition open has no UI audit errors")

	# --- Same as the area takes it away
	_scroll_to(opt)
	await _frames(tree, 6)
	await _pick(tree, vp, opt, _index_of(opt, RuinModel.HOUSE_SAME))
	await _settle(tree, rt)
	_ok(not layer.buildings.has(tag), "Same as the area removes the house's record")
	_ok(layer.buildings == houses_before, "the records are as they were")
	_ok((loader.call("get_building_style", idx) as Dictionary).is_empty(), "still no style record")
	await _shot(vp, "03_same_as_area")
	ui.close()
	await _frames(tree, 10)
	# Put the sandbox back the way it was.
	layer.set_building(tag, {})
	layer.set_world(world_before)
	return {"ok": _fails.is_empty(), "fails": _fails}
