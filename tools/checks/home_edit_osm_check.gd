extends RefCounted

## "Edit this house" on a map building, with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_edit_osm_check.gd -Label home_edit_osm -Timeout 900
## Also with -UserArgs @("--window-size=1280x720").
## Aim at an OSM house, press Interact (the House designer opens on the street house), click
## Draw the floor plan twice. The resolved look matches before and after, the prop
## exists, the street mesh lost the house (still two surfaces a block), the plan editor
## opens on the footprint with the seeded windows and a front door, the aerial
## photo is under the plan, a picture is loaded and scaled with two real clicks
## and a typed length, the house is walked into by the front door, and
## Put the map's house back (two clicks) restores the building.

const LOOK_KEYS := ["wall_mode", "wall_code", "upper_wall_mode", "shutters", "trim",
	"roof_material", "chimney", "overhang_m", "foundation", "lit", "wall_seed", "grammar",
	"street_style"]

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("homeedit %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _face(player: CharacterBody3D, at: Vector3, pitch: bool = true) -> void:
	var cam := player.get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
	var dir := at - eye
	player.rotation.y = atan2(-dir.x, -dir.z)
	if cam != null and pitch:
		cam.rotation.x = atan2(dir.y, Vector2(dir.x, dir.z).length())


## The most surfaces any street block has, and the vertices of them all.
func _surfaces(root: Node) -> Dictionary:
	var n := 0
	var verts := 0
	for m in BuildingBuilder.block_meshes(root.get_node_or_null("Terrain/Buildings")):
		n = maxi(n, m.mesh.get_surface_count())
		for s in m.mesh.get_surface_count():
			verts += (m.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	return {"surfaces": n, "verts": verts}


func _pick_house(loader: Node, p0: Vector3) -> Dictionary:
	var best := {}
	var best_d := INF
	for item: Variant in loader.call("get_osm_buildings"):
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var pts: PackedVector2Array = d.get("points", PackedVector2Array())
		if pts.size() < 4:
			continue
		var area := BuildingBuilder.footprint_area_m2(pts)
		var glo := INF
		var ghi := -INF
		var cc := Vector2.ZERO
		for p in pts:
			cc += p
		cc /= float(pts.size())
		var samples: Array = [cc]
		for k in pts.size():
			var e0 := pts[k]
			var e1 := pts[(k + 1) % pts.size()]
			for t in 6:
				samples.append(e0.lerp(e1, float(t) / 6.0))
		for sp: Vector2 in samples:
			var gh := float(loader.call("_ground_height_at", sp.x, sp.y))
			glo = minf(glo, gh)
			ghi = maxf(ghi, gh)
		if ghi - glo > 0.3:
			continue
		var idx := int(d.get("idx", -1))
		if area < 45.0 or area > 220.0 or idx < 0:
			continue
		if bool(loader.call("is_building_replaced", idx)):
			continue
		if not (loader.call("get_building_style", idx) as Dictionary).is_empty():
			continue
		var c := Vector2.ZERO
		for p in pts:
			c += p
		c /= float(pts.size())
		var dist := c.distance_to(Vector2(p0.x, p0.z))
		if dist < best_d:
			best_d = dist
			best = d
	return best


func _type_digits(vp: Viewport, tree: SceneTree, text: String) -> void:
	for i in text.length():
		var ch := text[i]
		for pressed in [true, false]:
			var ev := InputEventKey.new()
			ev.unicode = ch.unicode_at(0)
			ev.keycode = (KEY_0 + int(ch)) if ch >= "0" and ch <= "9" else KEY_PERIOD
			ev.physical_keycode = ev.keycode
			ev.pressed = pressed
			vp.push_input(ev, true)
		await _frames(tree, 1)


func _canvas_pt(ui: HomeDesignerModal, p: Vector2) -> Vector2:
	var cv := ui.canvas()
	return cv.get_global_transform() * cv.to_screen(p)


func _click_btn(vp: Viewport, tree: SceneTree, ui: HomeDesignerModal, name: String) -> void:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		return
	var shell := ui.shell()
	var folded := shell.is_folded() and b.name != &"apply"
	if folded:
		shell.show_left_popup()
		await _frames(tree, 6)
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await _frames(tree, 3)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	if folded:
		shell.hide_left_popup()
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
	var p0 := player.global_position
	var d := _pick_house(loader, p0)
	_ok(not d.is_empty(), "an unstyled map house of 45 to 220 square metres")
	if d.is_empty():
		return {"ok": false, "fails": _fails}
	var idx := int(d["idx"])
	var pts: PackedVector2Array = d["points"]
	var cen := Vector2.ZERO
	for p in pts:
		cen += p
	cen /= float(pts.size())
	var street := str(loader.call("get_street_style"))
	var style: Dictionary = loader.call("get_building_style", idx)
	var before := BuildingBuilder.resolve_building_params(d, style, street)
	var street_before := _surfaces(main)
	var hs := []
	for p in pts:
		hs.append(snappedf(float(loader.call("_ground_height_at", p.x, p.y)), 0.01))
	print("homeedit: ground at the corners before: %s centre %.2f" % [str(hs), float(loader.call("_ground_height_at", cen.x, cen.y))])
	print("homeedit: house idx %d, %.0f m2, %d corners; street mesh %s" % [idx,
		BuildingBuilder.footprint_area_m2(pts), pts.size(), str(street_before)])
	# Aim at it from the south, ground height under the crosshair.
	var gy := float(loader.call("_ground_height_at", cen.x, cen.y))
	player.global_position = Vector3(cen.x, gy + 0.5, cen.y + 16.0)
	player.velocity = Vector3.ZERO
	await _frames(tree, 40)
	_face(player, Vector3(cen.x, gy, cen.y))
	var focused := false
	for _i in 60:
		await HarnessInput.mouse_move(vp, vp.get_visible_rect().size * 0.5, true)
		await tree.physics_frame
		if int(loader.call("get_building_focus_idx")) == idx:
			focused = true
			break
	_ok(focused, "the crosshair is on the house")
	if not focused:
		var cam := player.get_viewport().get_camera_3d()
		print("homeedit: debug focus=%d pick=%s cam=%s player=%s house=%s gy=%.2f" % [int(loader.call("get_building_focus_idx")), str(loader.call("pick_building_at_world", cen.x, cen.y)), str(cam.global_position), str(player.global_position), str(cen), gy])
		print("homeedit: ground pick ", str(loader.call("terrain_pick_ray", vp.get_visible_rect().size * 0.5)))
	HarnessInput.press_action("interact")
	await _frames(tree, 30)
	var layer0 := main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui0 := layer0.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer0 != null else null
	_ok(ui0 != null and ui0.is_open() and str(ui0.target().get("kind", "")) == "osm",
		"Interact opens the House designer on the street house")
	if ui0 == null or not ui0.is_open():
		return {"ok": false, "fails": _fails}
	_ok(ui0.studio() != null and ui0.studio().visible, "it opens on the 3D tab")
	await HarnessInput.click(vp, HarnessInput.center_of(ui0.find_child("tab_plan", true, false) as Button))
	await _frames(tree, 6)
	var edit := ui0.find_child("draw_floor_plan", true, false) as Button
	_ok(edit != null and edit.is_visible_in_tree(), "the Plan tab offers Draw the floor plan")
	if edit == null:
		return {"ok": false, "fails": _fails}
	await HarnessInput.click(vp, HarnessInput.center_of(edit))
	await _frames(tree, 6)
	_ok(edit.text.begins_with("Yes"), "the first click asks first")
	await HarnessInput.click(vp, HarnessInput.center_of(edit))
	await _frames(tree, 40)
	# The prop.
	var pid := str(loader.call("extract_house_prop_of", idx))
	_ok(pid != "", "the house is a placed prop now")
	var rec := (loader.get("_placed_prop_layer") as PlacedPropLayer).find_by_id(pid)
	var spec: Dictionary = rec.get("building_spec", {})
	hs = []
	for p in pts:
		hs.append(snappedf(float(loader.call("_ground_height_at", p.x, p.y)), 0.01))
	print("homeedit: ground at the corners after: %s centre %.2f prop y %s" % [str(hs), float(loader.call("_ground_height_at", cen.x, cen.y)), str(rec.get("y_offset"))])
	_ok(spec.has("plan") and spec.has("osm"), "the prop has a plan and remembers the map house")
	var after := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(spec), spec)
	var same := true
	for key: String in LOOK_KEYS:
		if str(before[key]) != str(after[key]):
			same = false
			print("homeedit: %s differs: %s vs %s" % [key, str(before[key]), str(after[key])])
	_ok(same, "the resolved look matches before and after")
	_ok((before["colors"] as Dictionary)["wall"].is_equal_approx((after["colors"] as Dictionary)["wall"]), "the wall colour is the same")
	var after_street := _surfaces(main)
	_ok(int(after_street["verts"]) < int(street_before["verts"]), "the street mesh lost the house (%d -> %d vertices)" % [street_before["verts"], after_street["verts"]])
	_ok(int(after_street["surfaces"]) <= 2, "the street is still two surfaces a block (%d)" % after_street["surfaces"])
	# The designer.
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui := layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer != null else null
	_ok(ui != null and ui.is_open() and ui.prop_id() == pid and str(ui.target().get("kind", "")) == "prop",
		"the designer is now on the prop")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	await _frames(tree, 20)
	var doc := ui.doc()
	var loop := HouseDoc.footprint(doc)
	var local: PackedVector2Array = BuildingFeatures.footprint_of(spec)
	_ok(loop.size() >= 3 and absf(BuildingBuilder.footprint_area_m2(loop) - BuildingBuilder.footprint_area_m2(local)) < 0.05 * BuildingBuilder.footprint_area_m2(local),
		"the plan's outer walls are the footprint")
	var plan0 := HouseDoc.storey(doc, 0)
	var doors := 0
	var wins := 0
	var door_id := ""
	for oid: String in plan0["openings"]:
		match str((plan0["openings"][oid] as Dictionary).get("type", "")):
			"door":
				doors += 1
				door_id = oid
			"window":
				wins += 1
	_ok(doors >= 1, "a front door was seeded (%d)" % doors)
	print("homeedit: %d windows seeded" % wins)
	var grammar := int(before["grammar"])
	_ok(wins >= 1 or grammar == 0, "windows were seeded where the map painted them")
	var ul := ui.underlay_record()
	_ok(str(ul.get("kind", "")) == "aerial" or not bool(loader.call("house_aerial_underlay", pid).get("ok", false)),
		"the aerial photo is the default underlay (%s)" % str(ul.get("kind", "none")))
	await _shot(vp, "plan_aerial")
	# A picture of the player's own.
	var img := Image.create(240, 160, false, Image.FORMAT_RGB8)
	img.fill(Color(0.85, 0.82, 0.7))
	for x in 240:
		img.set_pixel(x, 20, Color(0.1, 0.1, 0.1))
		img.set_pixel(x, 140, Color(0.1, 0.1, 0.1))
	var png := "user://home_edit_test_plan.png"
	img.save_png(png)
	_ok(ui.load_underlay_file(png), "a picture file loads")
	await _frames(tree, 10)
	var rec1 := ui.underlay_record()
	_ok(str(rec1.get("kind", "")) == "picture" and str(rec1.get("file", "")) != "", "it is the storey's picture")
	_ok(FileAccess.file_exists(HouseDoc.underlay_path(str(rec1.get("file", "")))), "the copy is in user://house_underlays")
	await _shot(vp, "plan_picture")
	# Two real clicks on a wall, then the typed length.
	await _click_btn(vp, tree, ui, "underlay_scale")
	var a := loop[0]
	var b := loop[1]
	var wall_len := a.distance_to(b)
	var old_m := float((rec1["xf"] as Array)[3])
	var px_d := wall_len / old_m
	print("homeedit: scale mode %s tex %s a %s b %s canvas rect %s" % [ui.canvas().ul_mode, str(ui.canvas().ul_tex != null), str(_canvas_pt(ui, a)), str(_canvas_pt(ui, b)), str(ui.canvas().get_global_rect())])
	await HarnessInput.click(vp, _canvas_pt(ui, a))
	print("homeedit: after one click picks %d" % ui.canvas().ul_picks.size())
	await HarnessInput.click(vp, _canvas_pt(ui, b))
	await _frames(tree, 4)
	_ok(ui.canvas().ul_picks.size() == 2, "two clicks were taken")
	var lenf := ui.find_child("underlay_len", true, false) as LineEdit
	_ok(lenf != null and lenf.visible, "the length field is up")
	if lenf != null:
		var lshell := ui.shell()
		var lfold := lshell.is_folded()
		if lfold:
			lshell.show_left_popup()
			await _frames(tree, 6)
		var sp2 := lenf.get_parent()
		while sp2 != null:
			if sp2 is ScrollContainer:
				(sp2 as ScrollContainer).ensure_control_visible(lenf)
			sp2 = sp2.get_parent()
		await _frames(tree, 4)
		await HarnessInput.click(vp, HarnessInput.center_of(lenf))
		await _type_digits(vp, tree, "%.1f" % (wall_len * 2.0))
		print("homeedit: len text [%s] focus %s" % [lenf.text, str(vp.gui_get_focus_owner())])
		await HarnessInput.key(vp, KEY_ENTER)
		await _frames(tree, 10)
		if lfold:
			lshell.hide_left_popup()
	var rec2 := ui.underlay_record()
	var new_m := float((rec2["xf"] as Array)[3])
	var want := float("%.1f" % (wall_len * 2.0)) / px_d
	_ok(absf(new_m - want) / want < 0.01, "the scale follows the typed length (%.5f of %.5f m/px)" % [new_m, want])
	await _shot(vp, "plan_scaled")
	# Undo takes the scale back.
	ui.undo()
	await _frames(tree, 6)
	_ok(absf(float((ui.underlay_record()["xf"] as Array)[3]) - old_m) < 1e-9, "Ctrl+Z puts the old scale back")
	var audit := UiAudit.run(vp)
	print("homeedit: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the designer audits clean with the picture tools")
	# Apply, close, walk in at the front door.
	await _click_btn(vp, tree, ui, "apply")
	await _frames(tree, 30)
	ui.close()
	await _frames(tree, 20)
	var rec3 := (loader.get("_placed_prop_layer") as PlacedPropLayer).find_by_id(pid)
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	_ok(prop != null, "the house prop is in the world")
	var door_ok := false
	if prop != null and door_id != "":
		var dpos := HousePlan.opening_pos(plan0, door_id)
		var ow := HousePlan.outer_walls(plan0)
		var dn := Vector2.ZERO
		var wid := str((plan0["openings"][door_id] as Dictionary)["wall"])
		var wa := HousePlan.pos(plan0, str(plan0["walls"][wid]["a"]))
		var wb := HousePlan.pos(plan0, str(plan0["walls"][wid]["b"]))
		dn = (wb - wa).normalized().rotated(PI * 0.5)
		if dn.dot(dpos) < 0.0:
			dn = -dn
		var yaw := deg_to_rad(float(rec3.get("yaw", 0.0)))
		var c3 := Vector2(float(rec3["x"]), float(rec3["z"]))
		var out_w := c3 + (dpos + dn * 3.0).rotated(-yaw)
		var in_w := c3 + (dpos - dn * 1.8).rotated(-yaw)
		var door_w := c3 + dpos.rotated(-yaw)
		var g2 := float(loader.call("_ground_height_at", out_w.x, out_w.y))
		player.global_position = Vector3(out_w.x, g2 + 0.6, out_w.y)
		player.velocity = Vector3.ZERO
		for _w in 200:
			await tree.physics_frame
			if _w > 30 and player.is_on_floor():
				break
		_face(player, Vector3(in_w.x, player.global_position.y + 1.2, in_w.y), false)
		Input.action_press("move_forward")
		for _i in 400:
			await tree.physics_frame
			var pp := player.global_position
			_face(player, Vector3(in_w.x, pp.y + 1.2, in_w.y), false)
			if Vector2(pp.x, pp.z).distance_to(in_w) < 0.5:
				door_ok = true
				break
		Input.action_release("move_forward")
		var pp2 := player.global_position
		var local_p := (Vector2(pp2.x, pp2.z) - c3).rotated(yaw)
		print("homeedit: prop y %.3f ground at door %.3f ground at out %.3f player y %.3f spec foundation %s y_offset %s" % [prop.global_position.y, float(loader.call("_ground_height_at", door_w.x, door_w.y)), g2, pp2.y, str(rec3["building_spec"].get("foundation")), str(rec3.get("y_offset"))])
		print("homeedit: walk end %s want %s door %s house %s yaw %.1f coll %s" % [str(pp2), str(in_w), str(door_w), str(c3), rad_to_deg(yaw), str(rec3.get("collision_enabled"))])
		_ok(door_ok and Geometry2D.is_point_in_polygon(local_p, loop), "Forward walks in through the front door (%s)" % str(door_ok))
		await _frames(tree, 10)
		await _shot(vp, "inside")
		var sp := Shelter.probe(prop, player.global_position + Vector3(0, 1.0, 0))
		_ok(float(sp["covered"]) > 0.5, "inside shelters (covered %.2f)" % float(sp["covered"]))
	# Put the map's house back, with two real clicks.
	HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 30)
	var ui2 := layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal
	var reset := ui2.find_child("reset_osm", true, false) as Button if ui2 != null else null
	_ok(reset != null and reset.is_visible_in_tree(), "Put the map's house back is offered")
	if reset != null:
		await HarnessInput.click(vp, HarnessInput.center_of(reset))
		await _frames(tree, 6)
		_ok(ui2.is_open(), "the first click only asks")
		await HarnessInput.click(vp, HarnessInput.center_of(reset))
		await _frames(tree, 40)
	_ok(str(loader.call("extract_house_prop_of", idx)) == "", "the prop is gone")
	_ok(not bool(loader.call("is_building_replaced", idx)), "the map's building is back")
	var back := _surfaces(main)
	_ok(int(back["verts"]) == int(street_before["verts"]), "the street mesh is as it was (%d vertices)" % back["verts"])
	player.global_position = p0
	player.velocity = Vector3.ZERO
	print("homeedit: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
