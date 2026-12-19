extends RefCounted

## The House designer's spiral stair rows, 3D opening handles, copy / paste style and
## "Open to above" areas, with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_detail_tools_check.gd -Label house_detail_tools -Timeout 900
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   A 10 x 8 m two-storey placed house with a spiral stair and three windows.
##   1. The spiral's own rows: Turns through 180, a top landing, R turns where it starts;
##      each changes the solved stair. The floor above opens over about half the circle.
##   2. Copy style on one window, Paste on another (one undo step), then Paint: a REAL
##      click on a third window gives it the style.
##   3. Open to above: refused on the lower storey; a REAL drag on the top storey makes
##      an area; its rows show; the ceiling there is higher than beside it.
##   4. 3D: a REAL drag of a window's middle handle moves it along the wall and up; a
##      REAL drag of a corner resizes it. One undo step each.
##   5. UiAudit. Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("housedetail %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _reveal(ui: HomeDesignerModal, tree: SceneTree, c: Control) -> void:
	var p: Node = c.get_parent()
	while p != null and p != ui:
		if p is FoldableContainer and (p as FoldableContainer).folded:
			(p as FoldableContainer).folded = false
		p = p.get_parent()
	await _frames(tree, 6)
	var sc: Node = c.get_parent()
	while sc != null and not (sc is ScrollContainer):
		sc = sc.get_parent()
	if sc != null:
		(sc as ScrollContainer).ensure_control_visible(c)
		await _frames(tree, 4)


func _click_named(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String) -> bool:
	var b := ui.find_child(name, true, false) as Control
	_ok(b != null, "the %s control is there" % name)
	if b == null:
		return false
	await _reveal(ui, tree, b)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _frames(tree, 12)
	return true


## Sets a spin row as the player's typing does (the row's own value_changed).
func _spin(ui: HomeDesignerModal, tree: SceneTree, name: String, v: float) -> bool:
	var sb := ui.find_child(name, true, false) as SpinBox
	_ok(sb != null, "the %s row is there" % name)
	if sb == null:
		return false
	sb.value = v
	await _frames(tree, 12)
	return true


func _cpos(ui: HomeDesignerModal, p: Vector3) -> Vector2:
	var st := ui.studio()
	var vpx := st.camera.unproject_position(ui.house_3d().to_global(p))
	return vpx * (st.container.size / Vector2(st.viewport.size))


func _inside(ui: HomeDesignerModal, cp: Vector2) -> bool:
	return Rect2(Vector2(10, 10), ui.studio().container.size - Vector2(20, 20)).has_point(cp)


## Drags handle `id` by `off` (house-local metres) with real events, from a view that
## shows it. False when no view does.
func _pull(ui: HomeDesignerModal, vp: Viewport, tree: SceneTree, id: String, off: Vector3) -> bool:
	var st := ui.studio()
	for pitch: float in [0.35, 0.6, 0.2]:
		for k in 16:
			st.yaw = 0.3 + float(k) * 0.4
			st.pitch = pitch
			st.update_camera()
			await _frames(tree, 4)
			var hp := ui.handles().handle_pos(id)
			if hp.x < 0.0:
				continue
			var h := HouseHandles.find(ui.handles().all_handles(), id)
			# face on enough that the wall's plane is not seen edge-on
			var u: Vector3 = h.get("u", Vector3.RIGHT)
			var nrm := (ui.house_3d().global_transform.basis * u.cross(Vector3.UP)).normalized()
			var view := (st.camera.global_position - ui.house_3d().to_global(h["at"])).normalized()
			if absf(view.dot(nrm)) < 0.45:
				continue
			var to := _cpos(ui, (h["at"] as Vector3) + off)
			if not _inside(ui, to):
				continue
			var a := st.screen_pos(hp)
			var b := st.screen_pos(to)
			await HarnessInput.mouse_move(vp, a)
			await HarnessInput.mouse_press(vp, a, true)
			for i in range(1, 11):
				await HarnessInput.mouse_move(vp, a.lerp(b, float(i) / 10.0), false, false, true)
			await _frames(tree, 6)
			await HarnessInput.mouse_press(vp, b, false)
			await _frames(tree, 25)
			return true
	return false


func _opening(ui: HomeDesignerModal, si: int, oid: String) -> Dictionary:
	return (HouseDoc.storey(ui.doc(), si)["openings"][oid] as Dictionary).duplicate(true)


func _wall_between(plan: Dictionary, a: Vector2, b: Vector2) -> String:
	for wid: String in plan["walls"]:
		var w: Dictionary = plan["walls"][wid]
		var pa := HousePlan.pos(plan, str(w["a"]))
		var pb := HousePlan.pos(plan, str(w["b"]))
		if (pa.distance_to(a) < 0.3 and pb.distance_to(b) < 0.3) or (pa.distance_to(b) < 0.3 and pb.distance_to(a) < 0.3):
			return wid
	return ""


func _ceil_top(ui: HomeDesignerModal, box: Rect2) -> float:
	# the highest interior vertex inside plan rectangle `box` (house-local), from the built 3D house
	var top := -INF
	var root := ui.house_3d()
	if root == null:
		return top
	var inner := root.find_child("Interior", true, false)
	if inner == null:
		print("housedetail: no Interior node under %s (%s)" % [root.name, str(root.get_children())])
		return top
	for mi_v: Node in inner.get_children():
		var mi := mi_v as MeshInstance3D
		if mi == null or mi.mesh == null or str(mi.name).ends_with("_skin"):
			continue
		for s in mi.mesh.get_surface_count():
			var arr: Array = mi.mesh.surface_get_arrays(s)
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for v: Vector3 in vs:
				var q: Vector3 = inner.transform * (mi.transform * v) if inner is Node3D else v
				if box.has_point(Vector2(q.x, q.z)):
					top = maxf(top, q.y)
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
	var p0 := player.global_position
	var spot := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z), 16.0)
	var doc0 := HouseDoc.from_footprint(PackedVector2Array([Vector2(-5, -4), Vector2(5, -4), Vector2(5, 4), Vector2(-5, 4)]), 1)
	var pl0 := HouseDoc.storey(doc0, 0)
	var south := _wall_between(pl0, Vector2(-5, 4), Vector2(5, 4))
	var wl := HousePlan.wall_len(pl0, south)
	var ids: Array = []
	for f: float in [0.2, 0.5, 0.8]:
		ids.append(HousePlan.add_opening(pl0, south, wl * f, 1.0, {"type": "window"}))
	HouseDoc.copy_up(doc0, 0)
	var sid := HousePlanEdit.place_stair(doc0, 0, Vector2(-2.5, -1.5), {"shape": "spiral", "turn": "left", "radius_m": 1.2})
	var spec0 := BuildingPresets.cottage()
	spec0["elements"] = []
	spec0["roof_shape"] = "gabled"
	spec0 = HouseSync.apply_plan(spec0, doc0)
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec0, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	await _frames(tree, 30)
	_ok(not pid.is_empty() and sid != "" and not ids.has(""), "a two-storey house with a spiral stair and three windows placed")
	var ui := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui != null and ui.is_open(), "the designer opens on it")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()

	# --- 1. the spiral stair's own rows
	ui.select({"kind": "stair", "id": sid, "storey": 0})
	await _frames(tree, 12)
	_ok(ui.find_child("ins_width", true, false) == null and ui.find_child("ins_yaw", true, false) == null,
		"a spiral shows no Width or Direction row (they do nothing to it)")
	var sol0 := HouseDoc.stair_solved(ui.doc(), sid)
	var well0 := HouseGeo.area(sol0["well"][0])
	var u0 := ui.undo_depth()
	await _spin(ui, tree, "ins_sweep", 180.0)
	var sol1 := HouseDoc.stair_solved(ui.doc(), sid)
	_ok(absf(float(sol1["spiral"]["sweep_deg"]) - 180.0) < 0.01, "Turns through 180: the stair goes half way round (%.1f)" % float(sol1["spiral"]["sweep_deg"]))
	_ok(ui.undo_depth() == u0 + 1, "one undo step")
	var well1 := HouseGeo.area(sol1["well"][0])
	_ok(well1 < well0 * 0.7, "the floor above opens over about half the circle (%.2f -> %.2f m2)" % [well0, well1])
	await _spin(ui, tree, "ins_landing", 40.0)
	var sol2 := HouseDoc.stair_solved(ui.doc(), sid)
	var treads: Array = sol2["spiral"]["treads"]
	_ok(bool((treads.back() as Dictionary).get("landing", false)), "Top landing 40: the last piece is a landing")
	_ok(absf(float((treads.back() as Dictionary)["y"]) - float(sol2["riser"]) * float(sol2["n"])) < 0.01, "level with the floor above")
	var start0 := float(HouseDoc.stair(ui.doc(), sid).get("start_deg", 0.0))
	var top0: Vector2 = sol2["top"]
	await HarnessInput.mouse_move(vp, _scr(cv, Vector2(2.0, 0.0)))
	await HarnessInput.key(vp, KEY_R)
	await _frames(tree, 12)
	var start1 := float(HouseDoc.stair(ui.doc(), sid).get("start_deg", 0.0))
	_ok(absf(fposmod(start1 - start0, 360.0) - 90.0) < 0.01, "R turns where the stair starts a quarter turn (%.0f -> %.0f)" % [start0, start1])
	_ok((HouseDoc.stair_solved(ui.doc(), sid)["top"] as Vector2).distance_to(top0) > 0.5, "and its top moves round the post")
	# steps, the straight top landing, railings
	ui.select({"kind": "stair", "id": sid, "storey": 0})
	await _frames(tree, 12)
	var steps0 := int(HouseDoc.stair_solved(ui.doc(), sid)["n"])
	await _spin(ui, tree, "ins_steps", float(steps0 + 3))
	var sols3 := HouseDoc.stair_solved(ui.doc(), sid)
	_ok(int(sols3["n"]) == steps0 + 3, "Steps %d: the stair climbs in that many (%d)" % [steps0 + 3, int(sols3["n"])])
	var tops3: Vector2 = sols3["top"]
	var run_e := ui.find_child("ins_landing_run", true, false) as LineEdit
	_ok(run_e != null, "a spiral has a Landing reaches row")
	if run_e != null:
		run_e.text = "1.2m"
		run_e.text_submitted.emit("1.2m")
		await _frames(tree, 12)
	var sols4 := HouseDoc.stair_solved(ui.doc(), sid)
	_ok(not ((sols4["spiral"] as Dictionary).get("run", {}) as Dictionary).is_empty()
		and absf((sols4["top"] as Vector2).distance_to(tops3) - 1.2) < 0.01, "Landing reaches 1.2 m: the top moves out by it")
	var rail := ui.find_child("ins_rail", true, false) as OptionButton
	_ok(rail != null and rail.item_count == HouseRails.STYLES.size(), "a stair has a Railing row with every style")
	if rail != null:
		for i in rail.item_count:
			if str(rail.get_item_metadata(i)) == "glass":
				rail.select(i)
				rail.item_selected.emit(i)
		await _frames(tree, 12)
	_ok(str(HouseDoc.stair(ui.doc(), sid).get("rail", "")) == "glass", "choosing Glass panels sets the stair's railing")
	await _shot(vp, "01_spiral_plan")

	# --- 2. copy, paste and paint a style
	var pl := HouseDoc.storey(ui.doc(), 0)
	HousePlanEdit.set_opening(pl, str(ids[0]), {"grid": "2x2", "h": 1.5})
	var grid_a := str(pl["openings"][str(ids[0])].get("grid", ""))
	ui.select({"kind": "opening", "id": str(ids[0]), "storey": 0})
	await _frames(tree, 12)
	await _click_named(ui, tree, vp, "ins_copy_style")
	ui.select({"kind": "opening", "id": str(ids[1]), "storey": 0})
	await _frames(tree, 12)
	var u1 := ui.undo_depth()
	await _click_named(ui, tree, vp, "ins_paste_style")
	_ok(str(_opening(ui, 0, str(ids[1])).get("grid", "")) == grid_a and grid_a != "", "Paste gives the second window the first one's look (%s)" % grid_a)
	_ok(absf(float(_opening(ui, 0, str(ids[1]))["h"]) - 1.5) > 0.01, "and leaves its size (Paste the size too is off)")
	_ok(ui.undo_depth() == u1 + 1, "one undo step")
	await HarnessInput.key(vp, KEY_Z, true)
	await _frames(tree, 10)
	_ok(str(_opening(ui, 0, str(ids[1])).get("grid", "")) != grid_a, "Ctrl+Z takes it back")
	# paint: with the size too
	ui.select({"kind": "opening", "id": str(ids[0]), "storey": 0})
	await _frames(tree, 12)
	await _click_named(ui, tree, vp, "ins_style_size")
	await _click_named(ui, tree, vp, "ins_style_paint")
	_ok(ui.style_paint_on(), "Paint is on")
	var o3 := _opening(ui, 0, str(ids[2]))
	var w3: Dictionary = pl["walls"][str(o3["wall"])]
	var a3 := HousePlan.pos(pl, str(w3["a"]))
	var d3 := (HousePlan.pos(pl, str(w3["b"])) - a3).normalized()
	await HarnessInput.click(vp, _scr(cv, a3 + d3 * float(o3["at"])))
	await _frames(tree, 20)
	var o3b := _opening(ui, 0, str(ids[2]))
	_ok(str(o3b.get("grid", "")) == grid_a, "a click on the third window paints the look on it")
	_ok(absf(float(o3b["h"]) - 1.5) < 0.01, "and the size (%.2f)" % float(o3b["h"]))
	_ok(absf(float(o3b["at"]) - float(o3["at"])) < 1e-4, "it keeps its place")
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _frames(tree, 8)
	_ok(not ui.style_paint_on() and ui.is_open(), "Esc ends Paint and leaves the designer open")
	await _shot(vp, "02_style")

	# --- 3. open to above
	ui.select({})
	await _click_tool(ui, tree, vp, "vault")
	var n0 := (HouseDoc.storey(ui.doc(), 0)["voids"] as Array).size()
	await HarnessInput.drag(vp, _scr(cv, Vector2(1.0, -3.0)), _scr(cv, Vector2(4.0, 3.0)), 10)
	await _frames(tree, 10)
	_ok((HouseDoc.storey(ui.doc(), 0)["voids"] as Array).size() == n0, "on the lower storey the tool draws nothing (%s)" % ui.status_text())
	ui.set_storey(1)
	await _frames(tree, 12)
	await _click_tool(ui, tree, vp, "vault")
	var u2 := ui.undo_depth()
	await HarnessInput.drag(vp, _scr(cv, Vector2(0.5, -3.5)), _scr(cv, Vector2(4.5, 3.5)), 10)
	await _frames(tree, 14)
	var ars := HouseVault.areas(ui.doc())
	_ok(ars.size() == 1, "a drag on the top storey makes an open-to-above area (%d)" % ars.size())
	_ok(ui.undo_depth() == u2 + 1, "one undo step")
	_ok(HousePlan.void_polys(HouseDoc.storey(ui.doc(), 1)).is_empty(), "the floor is not cut")
	if ars.size() == 1:
		ui.select({"kind": "void", "id": str(ars[0]["id"]), "storey": 1})
		await _frames(tree, 12)
		_ok(ui.find_child("ins_vault_depth", true, false) != null and ui.find_child("ins_vault_beams", true, false) != null,
			"its Under the roof and Beams rows show")
	await _shot(vp, "03_vault_plan")
	var audit := UiAudit.run(vp)
	print("housedetail: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit: no errors")

	# --- 4. 3D
	var tab := ui.find_child("tab_3d", true, false) as Button
	if tab == null:
		tab = HarnessInput.find_button_revealing(ui, "tab_3d")
	_ok(tab != null, "the 3D tab button is there")
	if tab != null:
		await HarnessInput.click(vp, HarnessInput.center_of(tab))
	await _frames(tree, 50)
	_ok(ui.house_3d() != null and ui.handles() != null, "the 3D tab shows the house")
	if ui.house_3d() != null:
		var cy := HouseDoc.ceiling_y(ui.doc(), 1)
		var in_top := _ceil_top(ui, Rect2(0.4, -3.6, 4.2, 7.2))
		var out_top := _ceil_top(ui, Rect2(-5.2, -4.2, 5.4, 8.4))
		print("housedetail: ceiling y %.2f; highest inside the area %.2f, beside it %.2f" % [cy, in_top, out_top])
		_ok(in_top > cy + 0.3, "under the area the interior rises over the flat ceiling (%.2f vs %.2f)" % [in_top, cy])
		_ok(out_top < cy + 0.05, "beside it the ceiling stays flat (%.2f)" % out_top)
		ui.set_view_mode(HouseCut.CUT)
		ui.studio().yaw = 0.6
		ui.studio().pitch = 0.75
		ui.studio().update_camera()
		await _frames(tree, 30)
		await _shot(vp, "04_vault_3d")
		ui.set_view_mode(HouseCut.UP)
		await _frames(tree, 10)
		# the window's middle handle
		var wid := str(ids[1])
		ui.select({"kind": "opening", "id": wid, "storey": 0})
		await _frames(tree, 12)
		var names := {}
		for h: Dictionary in ui.handles().all_handles():
			names[str(h["id"])] = true
		_ok(names.has("move") and names.has("c_rt") and names.has("c_lb") and names.has("left") and names.has("top"),
			"a window has a middle, edge and corner handles (%s)" % str(names.keys()))
		var b0 := _opening(ui, 0, wid)
		var wd := Vector3(d3.x, 0.0, d3.y)
		var u3 := ui.undo_depth()
		var ok1 := await _pull(ui, vp, tree, "move", wd * 0.4 + Vector3.UP * 0.25)
		_ok(ok1, "a view shows the window's middle handle")
		var b1 := _opening(ui, 0, wid)
		if ok1:
			_ok(absf(float(b1["at"]) - float(b0["at"]) - 0.4) < 0.1, "dragging the middle moves it 0.4 m along the wall (%.2f -> %.2f)" % [float(b0["at"]), float(b1["at"])])
			_ok(absf(float(b1["sill"]) - float(b0["sill"]) - 0.25) < 0.1, "and 0.25 m up (%.2f -> %.2f)" % [float(b0["sill"]), float(b1["sill"])])
			_ok(absf(float(b1["w"]) - float(b0["w"])) < 1e-4 and absf(float(b1["h"]) - float(b0["h"])) < 1e-4, "its size is kept")
			_ok(ui.undo_depth() == u3 + 1, "one undo step")
		await _shot(vp, "05_window_moved")
		var u4 := ui.undo_depth()
		var ok2 := await _pull(ui, vp, tree, "c_rt", wd * 0.3 + Vector3.DOWN * 0.2)
		_ok(ok2, "a view shows the window's top right corner handle")
		var b2 := _opening(ui, 0, wid)
		if ok2:
			_ok(absf(float(b2["w"]) - float(b1["w"]) - 0.3) < 0.1, "dragging the corner makes it 0.3 m wider (%.2f -> %.2f)" % [float(b1["w"]), float(b2["w"])])
			_ok(absf(float(b2["h"]) - float(b1["h"]) + 0.2) < 0.1, "and 0.2 m shorter (%.2f -> %.2f)" % [float(b1["h"]), float(b2["h"])])
			_ok(absf((float(b2["at"]) - float(b2["w"]) * 0.5) - (float(b1["at"]) - float(b1["w"]) * 0.5)) < 0.02, "the left jamb stays")
			_ok(absf(float(b2["sill"]) - float(b1["sill"])) < 1e-4, "and the sill")
			_ok(ui.undo_depth() == u4 + 1, "one undo step")
			await HarnessInput.key(vp, KEY_Z, true)
			await _frames(tree, 12)
			_ok(absf(float(_opening(ui, 0, wid)["w"]) - float(b1["w"])) < 1e-4, "Ctrl+Z puts the size back")
		await _shot(vp, "06_window_resized")
		var audit2 := UiAudit.run(vp)
		print("housedetail: ui audit (3D) - %s" % UiAudit.summary_line(audit2))
		_ok(int(audit2.get("errors", 0)) == 0, "UiAudit on the 3D tab: no errors")

	var res := ui.apply()
	await _frames(tree, 40)
	_ok(bool(res.get("ok", true)), "Apply")
	var rec: Dictionary = (loader.call("get_prop_record", pid) as Dictionary).duplicate(true)
	var plan_saved: Dictionary = (rec.get("building_spec", {}) as Dictionary).get("plan", {})
	_ok(HouseVault.areas(plan_saved).size() == 1, "the record keeps the open-to-above area")
	var st_saved := HouseDoc.stair(plan_saved, sid)
	_ok(absf(float(st_saved.get("sweep_deg", 0.0)) - 180.0) < 0.01 and absf(float(st_saved.get("landing_deg", 0.0)) - 40.0) < 0.01,
		"and the stair's half turn and landing")
	if ui.is_open():
		ui.close()
	await _frames(tree, 10)
	# a look from inside the upper storey: the flat ceiling on the left, the vault on the right
	var node := PlacedPropRuntime.find_by_prop_id(main, pid)
	var inner := node.find_child("Interior", true, false) as Node3D if node != null else null
	_ok(inner != null, "the placed house has its interior")
	if inner != null:
		var fy1 := HouseDoc.storey_y(plan_saved, 1)
		var cam := Camera3D.new()
		cam.fov = 75.0
		(main as Node3D).add_child(cam)
		for k: Array in [["a", Vector3(-4.2, 1.6, 3.0), Vector3(3.0, 2.6, -1.0)], ["b", Vector3(-1.0, 1.5, -3.2), Vector3(3.5, 3.2, 2.0)]]:
			cam.global_position = inner.global_transform * ((k[1] as Vector3) + Vector3(0, fy1, 0))
			cam.look_at(inner.global_transform * ((k[2] as Vector3) + Vector3(0, fy1, 0)), Vector3.UP)
			cam.make_current()
			await _frames(tree, 20)
			await _shot(vp, "07_vault_inside_%s" % str(k[0]))
		cam.clear_current()
		cam.queue_free()
	loader.call("delete_prop_by_id", pid)
	await _frames(tree, 20)
	# --- roof solar: the Look section's block (a test house has no mapped array)
	_ok(ui.find_child("roof_solar_add", true, false) is Button and ui.find_child("roof_solar_edit", true, false) is Button,
		"the Look section has the Roof solar buttons")
	_ok(ui.has_method("add_roof_solar_to_graph") and ui.roof_solar_arrays().is_empty()
		and (ui.find_child("roof_solar_add", true, false) as Button).disabled, "with no array mapped on the roof, Add is greyed out")
	return {"ok": _fails.is_empty(), "fails": _fails}
