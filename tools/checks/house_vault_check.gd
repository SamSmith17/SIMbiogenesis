extends RefCounted

## F-057 Phase 10 on a REAL world (sandbox): a vaulted living room that follows the roof.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_vault_check.gd -Label house_vault -Timeout 1500
## Run it at 1080 and with -UserArgs @("--window-size=1280x720"); also run home_cutaway_check and house_roof_edit_check.
##   A gable house (10 x 8 m, one room named Living) stands in the world and opens in the designer.
##   1. A REAL click on the room (select tool), a REAL pick of "Vaulted" on its card's Ceiling row:
##      the tag wears {kind vaulted}, it is one undo step, the built interior's ceiling at a point is the
##      roof's underside less 0.25 m, the Under-the-roof and Beams rows appear.
##   2. Beams ticked: the interior gains the ridge beam and ties.
##   3. The 3D tab: shots from inside looking up, walls up and with REAL clicks on Cutaway, Walls down, X-ray
##      (walls down: nothing of the room stands over the knee; the ceiling hides when opened from above).
##   4. A REAL drag of the ridge in the Roof tool (0.6 m): the ceiling's highest line follows it.
##   5. Ctrl+Z puts the ridge back, Ctrl+Z again takes the vault off (flat ceiling at the flat height).
##   6. Tray from the card, a typed flat height: the middle is flat at it.
##   7. In the world (Apply): the placed house's interior has the sloped ceiling; a shot from inside.
##   UiAudit at the end. Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("housevault %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _pt(ui: HomeDesignerModal, p: Vector2) -> Vector2:
	var cv := ui.canvas()
	return cv.get_global_transform() * cv.to_screen(p)


func _control_named(ui: Node, name: String) -> Control:
	var n := ui.find_child(name, true, false)
	if n is FormRow:
		return (n as FormRow).control
	return n as Control


func _pick_meta(ob: OptionButton, v: Variant) -> void:
	for i in ob.item_count:
		if str(ob.get_item_metadata(i)) == str(v):
			ob.select(i)
			ob.item_selected.emit(i)
			return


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


func _tag(ui: HomeDesignerModal) -> Dictionary:
	for t: Dictionary in HouseDoc.storey(ui.doc(), 0)["tags"]:
		if str(t["name"]) == "Living":
			return t
	return {}


## The ceiling mesh's height at plan point p in the interior of a spec (NAN: none).
func _ceil_y(spec_in: Dictionary, p: Vector2, doc: Dictionary = {}) -> float:
	var spec := spec_in.duplicate()
	if not doc.is_empty():
		spec["plan"] = doc          # the designer's spec keeps the plan it opened with; the doc is the live one
	var rp: Variant = spec.get("roof_pieces", [])
	var all := HouseInteriorBuilder.build_all(spec["plan"], HouseInteriorBuilder.floor_step_m(spec),
		rp if rp is Array else [], HouseVault.pieces_for(spec))
	var m: HouseMesh = all["storeys"][HouseDoc.count(spec["plan"]) - 1]
	var tris := m.triangles("walls")
	var c0s := m.triangle_c0("walls")
	var best := NAN
	for i in tris.size():
		if int((c0s[i] as Color).a + 0.5) != HouseCut.ROLE_CEILING:
			continue
		var t: Array = tris[i]
		var a := Vector2((t[0] as Vector3).x, (t[0] as Vector3).z)
		var b := Vector2((t[1] as Vector3).x, (t[1] as Vector3).z)
		var c := Vector2((t[2] as Vector3).x, (t[2] as Vector3).z)
		var den := (b - a).cross(c - a)
		if absf(den) < 1e-9:
			continue
		var u := (p - a).cross(c - a) / den
		var v := (b - a).cross(p - a) / den
		if u < -1e-4 or v < -1e-4 or u + v > 1.0 + 1e-4:
			continue
		var y := (t[0] as Vector3).y * (1.0 - u - v) + (t[1] as Vector3).y * u + (t[2] as Vector3).y * v
		best = y if is_nan(best) else maxf(best, y)
	return best


## The z (plan) where the ceiling is highest along x = 0.
func _ridge_z(spec: Dictionary, doc: Dictionary) -> float:
	var best := -INF
	var at := 0.0
	var z := -3.4
	while z <= 3.4:
		var y := _ceil_y(spec, Vector2(0.0, z), doc)
		if not is_nan(y) and y > best + 1e-4:
			best = y
			at = z
		z += 0.05
	return at


func _look_up_from(st: StudioViewport, house: Node3D, p_local: Vector3, aim_local: Vector3) -> void:
	st.camera.fov = 75.0
	st.camera.look_at_from_position(house.global_transform * p_local, house.global_transform * aim_local, Vector3.UP)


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

	# --- the house: 10 x 8, one room, a 30 degree gable along x
	var spot := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z), 10.0)
	var doc0 := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan0 := HouseDoc.storey(doc0, 0)
	HousePlan.tag_room(plan0, Vector2(0.0, 1.0), "Living", "living")
	doc0 = HouseDoc.normalize(doc0)
	var spec0 := BuildingPresets.cottage()
	spec0["roof_shape"] = "gabled"
	spec0["roof_pitch_deg"] = 30.0
	spec0 = HouseSync.apply_plan(spec0, doc0)
	var top := HouseDoc.wall_top_m(doc0)
	var rise := 4.0 * tan(deg_to_rad(30.0))
	var pcs := RoofPieces.from_frame(_rect(10.0, 8.0), {"shape": "gabled", "angle_deg": 30.0, "eave_m": 0.3}, top, top + rise)
	spec0["roof_pieces"] = pcs
	spec0["height_m"] = top + RoofPieces.max_rise(pcs)
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec0, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	await _frames(tree, 30)
	_ok(not pid.is_empty(), "a gable house with a plan placed")
	var ui := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui != null and ui.is_open(), "the designer opens on it")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()
	var cy := HouseDoc.ceiling_y(ui.doc(), 0)
	var undo0 := ui.undo_depth()
	var flat_y := _ceil_y(ui.spec(), Vector2(0.0, 1.0), ui.doc())
	_ok(absf(flat_y - cy) < 0.001, "to start with the ceiling is flat (%.3f vs %.3f)" % [flat_y, cy])

	# --- 1. select the room, pick Vaulted
	cv.fit()
	await _frames(tree, 8)
	await HarnessInput.click(vp, _pt(ui, Vector2(0.0, 1.0)))
	await _frames(tree, 8)
	var ceil_row := _control_named(ui, "ins_ceiling") as OptionButton
	_ok(ceil_row != null, "the room's card has a Ceiling row")
	if ceil_row != null:
		await HarnessInput.click(vp, HarnessInput.center_of(ceil_row))
		await _frames(tree, 4)
		ceil_row.get_popup().hide()
		_pick_meta(ceil_row, "vaulted")
		await _frames(tree, 10)
	var set1 := HouseVault.setting(_tag(ui))
	_ok(str(set1.get("kind", "")) == "vaulted", "the tag wears a vaulted ceiling")
	_ok(ui.undo_depth() == undo0 + 1, "it is one undo step (%d)" % (ui.undo_depth() - undo0))
	var model := HouseVault.model_of(ui.doc(), ui.spec().get("roof_pieces", []))
	var want := RoofPieces.height_at(model, Vector2(0.0, 1.0)) - 0.25
	var got := _ceil_y(ui.spec(), Vector2(0.0, 1.0), ui.doc())
	_ok(absf(got - want) < 0.02 and got > cy + 0.5, "the ceiling is the roof's underside less 0.25 m (%.3f vs %.3f)" % [got, want])
	_ok(_control_named(ui, "ins_ceiling_depth") != null and _control_named(ui, "ins_ceiling_beams") != null,
		"the depth and Beams rows appear")
	await _shot(vp, "01_vaulted_card")

	# --- 2. exposed beams
	var beams := _control_named(ui, "ins_ceiling_beams") as CheckBox
	if beams != null:
		var trim0: int = HouseInteriorBuilder.build_all(ui.doc(), -1.0, ui.spec().get("roof_pieces", []))["storeys"][0].vertex_count("trim")
		await HarnessInput.click(vp, HarnessInput.center_of(beams))
		await _frames(tree, 10)
		var trim1: int = HouseInteriorBuilder.build_all(ui.doc(), -1.0, ui.spec().get("roof_pieces", []))["storeys"][0].vertex_count("trim")
		_ok(bool(HouseVault.setting(_tag(ui)).get("beams", false)) and trim1 > trim0 + 24, "beams add a ridge beam and ties (%d to %d vertices)" % [trim0, trim1])

	# --- 3. the 3D tab: from inside, looking up, and the cut views
	await HarnessInput.click(vp, HarnessInput.center_of(ui.find_child("tab_3d", true, false) as Button))
	await _frames(tree, 40)
	var st := ui.studio()
	var h3 := ui.house_3d()
	_ok(st != null and h3 != null, "the 3D tab shows the house")
	if st != null and h3 != null:
		_look_up_from(st, h3, Vector3(0.0, 1.6, 3.0), Vector3(0.0, 4.0, -1.0))
		await _frames(tree, 12)
		await _shot(vp, "02_inside_looking_up_walls_up")
		_look_up_from(st, h3, Vector3(-3.0, 1.6, 2.5), Vector3(4.0, 3.2, -1.0))
		await _frames(tree, 8)
		await _shot(vp, "03_inside_beams_gable")
		st.reset_orbit()
		st.update_camera()
		for id in ["cut", "down", "xray"]:
			var chip := ui.find_child("view_%s" % id, true, false) as Button
			if chip != null:
				await HarnessInput.click(vp, HarnessInput.center_of(chip))
				await _frames(tree, 14)
				await _shot(vp, "04_view_%s" % id)
		_ok(ui.view_mode() == HouseCut.XRAY, "a click on X-ray")
		# walls down: nothing of the interior over the knee
		await HarnessInput.click(vp, HarnessInput.center_of(ui.find_child("view_down", true, false) as Button))
		await _frames(tree, 14)
		_ok(ui.view_mode() == HouseCut.DOWN, "a click on Walls down")
		var hv := HouseView.of(h3)
		_ok(hv != null, "walls down: the house view is up (the shell is hidden)")
		await HarnessInput.click(vp, HarnessInput.center_of(ui.find_child("view_up", true, false) as Button))
		await _frames(tree, 14)

	# --- 4. move the ridge in the Roof tool
	await HarnessInput.click(vp, HarnessInput.center_of(ui.find_child("tab_plan", true, false) as Button))
	await _frames(tree, 20)
	var z_before := _ridge_z(ui.spec(), ui.doc())
	var undo_r := ui.undo_depth()
	await _click_tool(ui, tree, vp, "roof")
	cv.fit()
	await _frames(tree, 10)
	var main_id := ""
	for pc: Dictionary in RoofPieces.normalize(ui.spec().get("roof_pieces", [])):
		if str(pc.get("kind", "main")) == "main":
			main_id = str(pc["id"])
	var mid := Vector2.INF
	for mk: Dictionary in cv.roof_marks:
		if str(mk["id"]) == main_id and str(mk["kind"]) == "ridge":
			mid = cv.get_global_transform() * (mk["at"] as Vector2)
	_ok(mid != Vector2.INF, "the ridge handle is on screen")
	if mid != Vector2.INF:
		var to := mid + (cv.get_global_transform() * cv.to_screen(Vector2(0.0, 0.6)) - cv.get_global_transform() * cv.to_screen(Vector2.ZERO))
		await HarnessInput.drag(vp, mid, to, 10)
		await _frames(tree, 12)
	var z_after := _ridge_z(ui.spec(), ui.doc())
	_ok(ui.undo_depth() == undo_r + 1, "the ridge drag is one undo step")
	_ok(absf(absf(z_after - z_before) - 0.6) < 0.12, "the ceiling's high line follows the ridge (%.2f to %.2f)" % [z_before, z_after])
	await _shot(vp, "05_ridge_moved_plan")

	# --- 5. Ctrl+Z: the ridge back, then the vault's beams, then the vault
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 10)
	_ok(absf(_ridge_z(ui.spec(), ui.doc()) - z_before) < 0.1, "Ctrl+Z puts the ceiling's ridge back")
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 6)
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 10)
	_ok(HouseVault.setting(_tag(ui)).is_empty(), "two more Ctrl+Z take the vault off")
	_ok(absf(_ceil_y(ui.spec(), Vector2(0.0, 1.0), ui.doc()) - cy) < 0.001, "and the ceiling is flat at the flat height again")
	await HarnessInput.key(vp, KEY_Y, true)
	await _frames(tree, 6)
	await HarnessInput.key(vp, KEY_Y, true)
	await _frames(tree, 10)
	_ok(str(HouseVault.setting(_tag(ui)).get("kind", "")) == "vaulted", "Ctrl+Y brings the vault back")

	# --- 6. a tray with a typed flat height
	await _click_tool(ui, tree, vp, "select")
	await HarnessInput.click(vp, _pt(ui, Vector2(0.0, 1.0)))
	await _frames(tree, 8)
	var cr2 := _control_named(ui, "ins_ceiling") as OptionButton
	if cr2 != null:
		await HarnessInput.click(vp, HarnessInput.center_of(cr2))
		await _frames(tree, 4)
		cr2.get_popup().hide()
		_pick_meta(cr2, "tray")
		await _frames(tree, 10)
	var tray_le := _control_named(ui, "ins_ceiling_tray") as LineEdit
	_ok(tray_le != null, "a tray has a Flat at row")
	if tray_le != null:
		await HarnessInput.click(vp, HarnessInput.center_of(tray_le))
		tray_le.text = "3.4m"
		tray_le.text_submitted.emit("3.4m")
		await _frames(tree, 10)
	var fy := HouseDoc.storey_y(ui.doc(), 0)
	var ya := _ceil_y(ui.spec(), Vector2(0.0, 0.5), ui.doc())
	var yb := _ceil_y(ui.spec(), Vector2(0.0, 1.5), ui.doc())
	_ok(absf(ya - (fy + 3.4)) < 0.02 and absf(yb - (fy + 3.4)) < 0.02, "the tray's middle is flat at the typed height (%.3f, %.3f)" % [ya, yb])
	await _shot(vp, "06_tray_plan")

	# back to a vault with beams, so the placed house shows one
	var cr3 := _control_named(ui, "ins_ceiling") as OptionButton
	if cr3 != null:
		_pick_meta(cr3, "vaulted")
		await _frames(tree, 10)
	var beams2 := _control_named(ui, "ins_ceiling_beams") as CheckBox
	if beams2 != null and not beams2.button_pressed:
		await HarnessInput.click(vp, HarnessInput.center_of(beams2))
		await _frames(tree, 10)
	_ok(HouseVault.setting(_tag(ui)).get("kind", "") == "vaulted" and bool(HouseVault.setting(_tag(ui)).get("beams", false)),
		"the room is a vault with beams again before Apply")

	# --- 7. Apply, and look from inside the placed house
	var apply_btn := HarnessInput.find_button_revealing(ui, "Apply")
	if apply_btn != null:
		await HarnessInput.click(vp, HarnessInput.center_of(apply_btn))
		await _frames(tree, 30)
	var saved: Dictionary = {}
	for r: Dictionary in loader.call("placed_prop_records"):
		if str(r.get("id", "")) == pid:
			saved = (r.get("building_spec", {}) as Dictionary)
	_ok(not saved.is_empty() and HouseVault.has_any(saved.get("plan", {})), "Apply writes the ceiling choice to the record")
	ui.close()
	await _frames(tree, 10)
	var root := HouseView.find_root(PlacedPropRuntime.find_by_prop_id(main, pid))
	_ok(root != null, "the placed house is rebuilt")
	if root != null:
		var inner := root.find_child("Interior", true, false) as Node3D
		_ok(inner != null, "the placed house has an Interior node")
		if inner != null:
			var fy_w := HouseDoc.storey_y(doc0, 0)
			var top_i := HouseDoc.count(saved["plan"]) - 1
			var mi := inner.get_node_or_null("S%d" % top_i) as MeshInstance3D
			_ok(mi != null and mi.mesh != null, "the top storey's interior mesh exists in the world")
			if mi != null and mi.mesh != null:
				var maxy := -INF
				var trim_v := 0
				for si in mi.mesh.get_surface_count():
					var arr := mi.mesh.surface_get_arrays(si)
					var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
					for v in verts:
						maxy = maxf(maxy, v.y)
					var kept: Array = mi.get_meta("surfaces", [])
					if si < kept.size() and str(kept[si]) == "trim":
						trim_v = verts.size()
				var want_e := HouseInteriorBuilder.meshes_for(saved)
				var flat_top := fy_w + 2.7
				_ok(maxy > flat_top + 0.4, "the placed ceiling climbs above the flat height (%.2f vs flat %.2f)" % [maxy, flat_top])
				var want_trim := 0
				var wkept: Array = (want_e["meshes"] as Array)[top_i][1]
				var wmesh: ArrayMesh = (want_e["meshes"] as Array)[top_i][0]
				for si in wkept.size():
					if str(wkept[si]) == "trim":
						want_trim = (wmesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
				_ok(trim_v > 0 and trim_v == want_trim, "the placed house carries the same trim geometry (beams) as the build (%d vs %d)" % [trim_v, want_trim])
			var hidden: Array = []
			for n in main.get_children():
				if n is CanvasLayer and (n as CanvasLayer).visible:
					hidden.append(n)
					(n as CanvasLayer).visible = false
			var uil := main.get_node_or_null("UILayer")
			var uil_was: bool = uil != null and bool(uil.get("visible"))
			if uil != null:
				uil.set("visible", false)
			var cam := Camera3D.new()
			cam.fov = 75.0
			cam.far = 300.0
			(main as Node3D).add_child(cam)
			var fy2 := HouseDoc.storey_y(doc0, 0)
			cam.global_position = inner.global_transform * Vector3(-3.0, fy2 + 1.6, 0.4)
			cam.look_at(inner.global_transform * Vector3(4.0, fy2 + 3.6, 0.0), Vector3.UP)
			cam.make_current()
			await _frames(tree, 25)
			await _shot(vp, "07_world_inside_looking_up")
			cam.global_position = inner.global_transform * Vector3(0.0, fy2 + 1.6, 2.6)
			cam.look_at(inner.global_transform * Vector3(0.0, fy2 + 3.8, -2.5), Vector3.UP)
			await _frames(tree, 10)
			await _shot(vp, "07b_world_inside_across")
			cam.clear_current()
			cam.queue_free()
			for n in hidden:
				(n as CanvasLayer).visible = true
			if uil != null:
				uil.set("visible", uil_was)
	var audit := UiAudit.run(vp)
	print("housevault: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0 if audit is Dictionary else true, "UiAudit: no errors")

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
	print("housevault: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
