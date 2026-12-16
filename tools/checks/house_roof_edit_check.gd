extends RefCounted

## F-057 Phase 3 on a REAL world (sandbox): the Roof tool, with real input.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_roof_edit_check.gd -Label house_roof_edit -Timeout 1500
## Run it at 1080 and with -UserArgs @("--window-size=1280x720"); also run house_roof_check.
##   An L-shaped placed house opened in the designer (two automatic roof pieces).
##   1. A REAL click on the Roof tool button (no key: D6) arms it.
##   2. A REAL drag of the wing's ridge end onto the main ridge: it snaps (within 1 mm).
##   3. A REAL drag of the main ridge 0.6 m: a saltbox (the eave lines and the ridge height stay).
##   4. End B of the main piece set to hip, a left pitch of 35 typed, Level the eaves
##      (a REAL click), a dormer added by a REAL click on Add dormer and on the front
##      slope, metal on the wing: seven undo steps.
##   5. Ctrl+Z through all seven brings the first pieces back, Ctrl+Y returns the last.
##   6. Apply writes the pieces (with the dormer and the material) to the record.
##   7. Shots of the roof plan and of the built house from four sides; UiAudit.
## Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("houseroofedit %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _l_poly() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-6, -3), Vector2(6, -3), Vector2(6, 1), Vector2(-2, 1),
		Vector2(-2, 6), Vector2(-6, 6)])


func _pieces(ui: HomeDesignerModal) -> Array:
	var v: Variant = ui.spec().get("roof_pieces", [])
	var out: Array = []
	if v is Array:        # a migrated porch's roof piece (kind porch) is not one of the roof's own
		for p: Variant in v:
			if not (p is Dictionary and str((p as Dictionary).get("kind", "main")) == "porch"):
				out.append((p as Dictionary).duplicate(true))
	return out


func _main_id(ps: Array) -> String:
	var best := ""
	var best_len := -1.0
	for p: Dictionary in ps:
		var l := Vector2(float(p["a"][0]), float(p["a"][1])).distance_to(Vector2(float(p["b"][0]), float(p["b"][1])))
		if str(p.get("kind", "main")) != "dormer" and l > best_len:
			best_len = l
			best = str(p["id"])
	return best


func _wing_id(ps: Array, main_id: String) -> String:
	for p: Dictionary in ps:
		if str(p["id"]) != main_id and str(p.get("kind", "main")) != "dormer":
			return str(p["id"])
	return ""


## Where a handle of a piece is on the screen (canvas marks are canvas-local).
func _mark(ui: HomeDesignerModal, id: String, kind: String) -> Vector2:
	var cv := ui.canvas()
	for m: Dictionary in cv.roof_marks:
		if str(m["id"]) == id and str(m["kind"]) == kind:
			return cv.get_global_transform() * (m["at"] as Vector2)
	return Vector2.INF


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


func _pick_meta(ob: OptionButton, v: Variant) -> void:
	for i in ob.item_count:
		if ob.get_item_metadata(i) == v or str(ob.get_item_metadata(i)) == str(v):
			ob.select(i)
			ob.item_selected.emit(i)
			return


func _control_named(ui: Node, name: String) -> Control:
	var n := ui.find_child(name, true, false)
	if n is FormRow:
		return (n as FormRow).control
	return n as Control


func _click_button(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, text: String) -> bool:
	var b := HarnessInput.find_button_revealing(ui, text)
	if b == null:
		return false
	await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _frames(tree, 10)
	return true


func _four_sides(main: Node, vp: Viewport, loader: Node, tree: SceneTree, root: Node3D, tag: String) -> void:
	var cam := Camera3D.new()
	cam.fov = 50.0
	cam.far = 600.0
	(main as Node3D).add_child(cam)
	var c := root.global_position
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", true)
	var sides := {"north": Vector3(0, 0, -1), "east": Vector3(1, 0, 0),
		"south": Vector3(0, 0, 1), "west": Vector3(-1, 0, 0)}
	for k: String in ["north", "east", "south", "west"]:
		cam.global_position = c + (sides[k] as Vector3) * 21.0 + Vector3(0, 10.0, 0)
		cam.look_at(c + Vector3(0, 2.5, 0), Vector3.UP)
		cam.make_current()
		await _frames(tree, 20)
		await _shot(vp, "%s_%s" % [tag, k])
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", false)
	cam.clear_current()
	cam.queue_free()


func _top_of(root: Node3D) -> float:
	var top := -INF
	var mi := root.get_node_or_null("Mesh") as MeshInstance3D
	if mi == null or mi.mesh == null:
		return top
	for s in mi.mesh.get_surface_count():
		for v: Vector3 in mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
			top = maxf(top, v.y)
	return top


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

	var spot := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z), 10.0)
	var doc0 := HouseDoc.from_footprint(_l_poly(), 1)
	var spec0 := BuildingPresets.cottage()
	spec0["roof_shape"] = "gabled"
	spec0["roof_pitch_deg"] = 30.0
	spec0 = HouseSync.apply_plan(spec0, doc0)
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec0, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	placed.append(pid)
	await _frames(tree, 30)
	_ok(not pid.is_empty(), "an L-shaped house with a plan placed")
	var ui := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui != null and ui.is_open(), "the designer opens on it")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()
	var first := _pieces(ui)
	_ok(first.size() == 2, "the L has two automatic roof pieces (%d)" % first.size())
	var main_id := _main_id(first)
	var wing_id := _wing_id(first, main_id)
	_ok(main_id != "" and wing_id != "", "a main piece and a wing")
	var undo0 := ui.undo_depth()

	# --- 1. the Roof tool has no key; its button arms it
	var roof_btn := ui.tool_button("roof")
	_ok(roof_btn != null and not roof_btn.text.contains("("), "the Roof button shows no key hint (%s)" % (roof_btn.text if roof_btn != null else "-"))
	await _click_tool(ui, tree, vp, "roof")
	_ok(ui.tool_id() == "roof" and cv.tool == "roof", "a click on the Roof button arms the roof tool")
	cv.fit()
	await _frames(tree, 10)
	await _shot(vp, "01_roof_plan")

	# --- 2. drag the wing's ridge end onto the main ridge
	var wing0 := _pieces(ui)
	var wp: Dictionary = {}
	var mp: Dictionary = {}
	for p: Dictionary in wing0:
		if str(p["id"]) == wing_id:
			wp = p
		elif str(p["id"]) == main_id:
			mp = p
	var wa := Vector2(float(wp["a"][0]), float(wp["a"][1]))
	var wb := Vector2(float(wp["b"][0]), float(wp["b"][1]))
	var ma := Vector2(float(mp["a"][0]), float(mp["a"][1]))
	var mb := Vector2(float(mp["b"][0]), float(mp["b"][1]))
	# the end of the wing nearer the main ridge
	var near_kind := "ridge_a" if Geometry2D.get_closest_point_to_segment(wa, ma, mb).distance_to(wa) < Geometry2D.get_closest_point_to_segment(wb, ma, mb).distance_to(wb) else "ridge_b"
	var from := _mark(ui, wing_id, near_kind)
	var near_pt := wa if near_kind == "ridge_a" else wb
	var target_plan := Geometry2D.get_closest_point_to_segment(near_pt, ma, mb)
	# aim a little off the ridge line, along the wing's own ridge: the snap pulls
	# it on. Its reach is a few pixels in plan metres, so it shrinks with zoom.
	var off := minf(0.12, 0.5 * float(cv.call("_tol")))
	var wdir := (wb - wa).normalized()
	var aim := target_plan + wdir * (off if near_kind == "ridge_b" else -off) * -1.0
	var to := cv.get_global_transform() * cv.to_screen(aim)
	_ok(from != Vector2.INF, "the wing's ridge-end handle is on screen")
	await HarnessInput.drag(vp, from, to, 10)
	await _frames(tree, 10)
	var s2 := _pieces(ui)
	var wing2 := {}
	for p: Dictionary in s2:
		if str(p["id"]) == wing_id:
			wing2 = p
	var moved_end := Vector2(float(wing2["a"][0]), float(wing2["a"][1])) if near_kind == "ridge_a" else Vector2(float(wing2["b"][0]), float(wing2["b"][1]))
	var d_line := Geometry2D.get_closest_point_to_segment(moved_end, ma, mb).distance_to(moved_end)
	_ok(d_line < 0.001, "the wing's ridge end snapped onto the main ridge (%.4f m off)" % d_line)
	_ok(not bool(wing2.get("auto", true)), "the drag cleared `auto` on the wing")
	_ok(ui.undo_depth() == undo0 + 1, "the drag is one undo step (%d)" % (ui.undo_depth() - undo0))
	var before_salt := _pieces(ui)

	# --- 3. drag the main ridge 0.6 m: a saltbox
	var mid := _mark(ui, main_id, "ridge")
	var mdir := (mb - ma).normalized()
	var nrm := Vector2(-mdir.y, mdir.x)
	var cur_mid := (ma + mb) * 0.5
	var mid_to := cv.get_global_transform() * cv.to_screen(cur_mid - nrm * 0.6)
	await HarnessInput.drag(vp, mid, mid_to, 10)
	await _frames(tree, 10)
	var after_salt := _pieces(ui)
	var mb4: Dictionary = {}
	var mb3: Dictionary = {}
	for p: Dictionary in after_salt:
		if str(p["id"]) == main_id:
			mb4 = p
	for p: Dictionary in before_salt:
		if str(p["id"]) == main_id:
			mb3 = p
	var shift := float(mb3["w"][0]) - float(mb4["w"][0])
	_ok(absf(absf(shift) - 0.6) < 0.06, "the ridge moved 0.6 m (left w changed by %.3f)" % shift)
	var eaves := HouseRoofEdit.eaves_for(ui.doc())
	_ok(absf(HouseRoofEdit.ridge_height(mb4, eaves) - HouseRoofEdit.ridge_height(mb3, eaves)) < 0.001,
		"the ridge kept its height")
	for side in ["l", "r"]:
		var l0 := HouseRoofEdit.eave_line(mb3, side)
		var l1 := HouseRoofEdit.eave_line(mb4, side)
		_ok((l0[0] as Vector2).distance_to(l1[0]) < 0.001 and (l0[1] as Vector2).distance_to(l1[1]) < 0.001,
			"the %s eave line did not move" % side)
	_ok(ui.undo_depth() == undo0 + 2, "the ridge drag is a second undo step")
	await _shot(vp, "02_roof_plan_saltbox")

	# --- 4. end B hip, pitch 35, Level the eaves, a dormer, metal on the wing
	await _frames(tree, 6)
	var end_b := _control_named(ui, "roof_end_b") as OptionButton
	_ok(end_b != null, "the inspector has End B")
	if end_b != null:
		await HarnessInput.click(vp, HarnessInput.center_of(end_b))
		await _frames(tree, 4)
		end_b.get_popup().hide()
		_pick_meta(end_b, "hip")
		await _frames(tree, 10)
	var after_hip := _pieces(ui)
	var mh := {}
	for p: Dictionary in after_hip:
		if str(p["id"]) == main_id:
			mh = p
	_ok(str(mh["ends"][1]) == "hip", "end B is a hip")
	_ok(ui.undo_depth() == undo0 + 3, "end B is a third undo step")
	var pl := _control_named(ui, "roof_pitch_l") as LineEdit
	_ok(pl != null, "the inspector has a left pitch")
	if pl != null:
		await HarnessInput.click(vp, HarnessInput.center_of(pl))
		pl.text = "35"
		pl.text_submitted.emit("35")
		await _frames(tree, 10)
	var mp5 := {}
	for p: Dictionary in _pieces(ui):
		if str(p["id"]) == main_id:
			mp5 = p
	_ok(absf(float(mp5["pitch"][0]) - 35.0) < 0.01, "the left pitch is 35 (%.2f)" % float(mp5["pitch"][0]))
	_ok(ui.undo_depth() == undo0 + 4, "the pitch is a fourth undo step")
	_ok(await _click_button(ui, tree, vp, "Level the eaves"), "Level the eaves is clicked")
	var mp6 := {}
	for p: Dictionary in _pieces(ui):
		if str(p["id"]) == main_id:
			mp6 = p
	var lt := float(mp6["w"][0]) * tan(deg_to_rad(float(mp6["pitch"][0])))
	var rt := float(mp6["w"][1]) * tan(deg_to_rad(float(mp6["pitch"][1])))
	_ok(absf(lt - rt) < 0.001, "both eaves sit at the base: the slopes meet within 1 mm (%.4f vs %.4f)" % [lt, rt])
	_ok(ui.undo_depth() == undo0 + 5, "Level the eaves is a fifth undo step")
	# a dormer on the wider slope, at the ridge's middle
	_ok(await _click_button(ui, tree, vp, "Add dormer"), "Add dormer is clicked")
	var wl := float(mp6["w"][0])
	var wr := float(mp6["w"][1])
	var m6a := Vector2(float(mp6["a"][0]), float(mp6["a"][1]))
	var m6b := Vector2(float(mp6["b"][0]), float(mp6["b"][1]))
	var d6 := (m6b - m6a).normalized()
	var n6 := Vector2(-d6.y, d6.x)
	var side_sign := 1.0 if wl >= wr else -1.0
	var best_pt := Vector2.INF
	var pieces6 := _pieces(ui)
	for k in [0.0, -1.5, 1.5, -2.5, 2.5]:
		for f in [0.55, 0.45, 0.65]:
			var cand := (m6a + m6b) * 0.5 + d6 * float(k) + n6 * side_sign * maxf(wl, wr) * float(f)
			if bool(HouseRoofEdit.add_dormer(pieces6, cand, {"wall_top": HouseDoc.wall_top_m(ui.doc()), "eaves": eaves})["ok"]):
				best_pt = cand
				break
		if best_pt != Vector2.INF:
			break
	_ok(best_pt != Vector2.INF, "the front slope has room for a dormer")
	if best_pt != Vector2.INF:
		await HarnessInput.click(vp, cv.get_global_transform() * cv.to_screen(best_pt))
		await _frames(tree, 10)
	var dormers := 0
	for p: Dictionary in _pieces(ui):
		if str(p.get("kind", "")) == "dormer":
			dormers += 1
	_ok(dormers == 1, "a click on the slope added a dormer (%d)" % dormers)
	_ok(ui.undo_depth() == undo0 + 6, "the dormer is a sixth undo step")
	# metal on the wing: select it by its ridge handle, then the material
	cv.fit()
	await _frames(tree, 6)
	await HarnessInput.click(vp, _mark(ui, wing_id, "ridge"))
	await _frames(tree, 10)
	var mat := _control_named(ui, "roof_material_piece") as OptionButton
	_ok(mat != null and cv.roof_sel == wing_id, "the wing is selected and shows its material")
	if mat != null:
		await HarnessInput.click(vp, HarnessInput.center_of(mat))
		await _frames(tree, 4)
		mat.get_popup().hide()
		_pick_meta(mat, "metal")
		await _frames(tree, 10)
	var wing_end := {}
	for p: Dictionary in _pieces(ui):
		if str(p["id"]) == wing_id:
			wing_end = p
	_ok(str(wing_end.get("material", "")) == "metal", "the wing is metal")
	_ok(ui.undo_depth() == undo0 + 7, "metal is the seventh undo step (%d)" % (ui.undo_depth() - undo0))
	var final_pieces := _pieces(ui)
	await _shot(vp, "03_roof_plan_edited")
	var tab := ui.find_child("tab_3d", true, false) as Button
	await HarnessInput.click(vp, HarnessInput.center_of(tab))
	await _frames(tree, 40)
	await _shot(vp, "04_designer_3d_edited")

	# --- 5. Ctrl+Z through all seven, Ctrl+Y back
	var start := var_to_str(first)
	for _i in 7:
		ui.undo()
		await _frames(tree, 4)
	_ok(var_to_str(_pieces(ui)) == start, "seven Ctrl+Z bring the first two pieces back")
	for _i in 7:
		ui.redo()
		await _frames(tree, 4)
	_ok(var_to_str(_pieces(ui)) == var_to_str(final_pieces), "seven Ctrl+Y bring the edited roof back")

	# --- 6. Apply
	var rec := ui.apply()
	await _frames(tree, 40)
	var saved: Dictionary = PlacedPropService.get_prop_record(main, pid).get("building_spec", {})
	var sp: Array = []
	var has_porch := false
	for pc: Dictionary in saved.get("roof_pieces", []):
		if str(pc.get("kind", "")) == "porch":
			has_porch = true
		else:
			sp.append(pc)
	_ok(has_porch, "Apply also writes the migrated porch's own roof piece")
	var has_dormer := false
	var has_metal := false
	for p: Dictionary in sp:
		if str(p.get("kind", "")) == "dormer":
			has_dormer = true
		if str(p.get("material", "")) == "metal":
			has_metal = true
	_ok(sp.size() == 3 and has_dormer and has_metal, "Apply writes three pieces with the dormer and the metal wing (%d)" % sp.size())
	var root := HouseView.find_root(PlacedPropRuntime.find_by_prop_id(main, pid))
	_ok(root != null, "the placed house is rebuilt")
	if root != null:
		var top := _top_of(root)
		print("houseroofedit: rebuilt house top %.2f m (record height %s)" % [top, str(saved.get("height_m", ""))])
		_ok(top <= float(saved.get("height_m", 0.0)) + 0.05, "no vertex above the record's height")
	var elev := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var best_ms := INF
	for _i in 5:
		var t := Time.get_ticks_usec()
		var mi := BuildingBuilder.build_single_building(BuildingFeatures.record_for(saved), saved, elev, 2, 400.0, 0.0)
		best_ms = minf(best_ms, float(Time.get_ticks_usec() - t) / 1000.0)
		if mi != null:
			mi.free()
	print("houseroofedit: house build with a dormer: %.2f ms (best of 5)" % best_ms)

	# --- 7. shots and the audit
	await _click_tool(ui, tree, vp, "roof")
	await _frames(tree, 10)
	await _shot(vp, "05_roof_plan_after_apply")
	var audit := UiAudit.run(vp)
	print("houseroofedit: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0 if audit is Dictionary else true, "UiAudit: no errors")
	ui.close()
	await _frames(tree, 10)
	if root != null:
		await _four_sides(main, vp, loader, tree, root, "house")

	for id: String in placed:
		if loader.has_method("delete_prop_by_id"):
			loader.call("delete_prop_by_id", id)
	await _frames(tree, 20)
	RenderStylePrefs.set_style(style0)
	player.global_position = p0
	player.velocity = Vector3.ZERO
	if toasts != null:
		toasts.set("visible", true)
	print("houseroofedit: %d failure(s) (%s)" % [_fails.size(), str(rec.get("height_m", ""))])
	return {"ok": _fails.is_empty(), "fails": _fails}
