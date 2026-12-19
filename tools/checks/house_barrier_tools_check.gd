extends RefCounted

## The House designer's fence, gate and retaining wall tools with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_barrier_tools_check.gd -Label house_barriers -Timeout 900
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   A 10 x 8 m placed house with a plan.
##   1. Outside tool, a REAL click on Fence, REAL clicks along a line, a double click ends it:
##      a fence, one undo step, its card. A REAL click on Gate and on the fence: a gate.
##   2. Edit: a REAL drag of a fence point; style and curve from its card.
##   3. A REAL click on Retaining wall, two clicks and Enter: a wall, its card, Swap the high side.
##   4. Apply: the record carries both, the ground steps at the wall, the built house draws them.
##   5. UiAudit. Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("housebarrier %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _click_named(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String) -> bool:
	var b := ui.find_child(name, true, false) as Button
	_ok(b != null, "the %s button is there" % name)
	if b == null:
		return false
	var p: Node = b.get_parent()
	while p != null and p != ui:
		if p is FoldableContainer and (p as FoldableContainer).folded:
			(p as FoldableContainer).folded = false
		p = p.get_parent()
	await _frames(tree, 6)
	var sc: Node = b.get_parent()
	while sc != null and not (sc is ScrollContainer):
		sc = sc.get_parent()
	if sc != null:
		(sc as ScrollContainer).ensure_control_visible(b)
		await _frames(tree, 4)
	if not b.is_visible_in_tree():
		print("housebarrier: %s is not on screen" % name)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _frames(tree, 10)
	return true


## Fits the plan with room for the yard: x -8..16, z -8..10 (house-local metres).
func _frame_yard(cv: HousePlanCanvas) -> void:
	var room := cv.size - Vector2(60, 60)
	var z := minf(room.x / 24.0, room.y / 18.0)
	cv.zoom = z
	cv.pan = Vector2(30, 30) + Vector2(8.0, 8.0) * z
	cv.queue_redraw()


func _first_of(ui: HomeDesignerModal, kind: String) -> Dictionary:
	for o: Dictionary in HouseBarriers.list(ui.doc()):
		if str(o["kind"]) == kind:
			return o
	return {}


func _pieces(ui: HomeDesignerModal, kind: String) -> int:
	var n := 0
	var v: Variant = ui.spec().get("roof_pieces", [])
	if v is Array:
		for pc: Dictionary in v:
			if str(pc.get("kind", "")) == kind:
				n += 1
	return n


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
	var spec0 := BuildingPresets.cottage()
	spec0["elements"] = []
	spec0["roof_shape"] = "gabled"
	spec0 = HouseSync.apply_plan(spec0, doc0)
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec0, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	await _frames(tree, 30)
	_ok(not pid.is_empty(), "a two-storey house with a plan placed")
	var ui := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui != null and ui.is_open(), "the designer opens on it")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()

	await _click_tool(ui, tree, vp, "outside")
	_frame_yard(cv)
	await _frames(tree, 6)

	# --- 1. a fence, clicked out
	var undo0 := ui.undo_depth()
	await _click_named(ui, tree, vp, "out_sub_fence")
	for p: Vector2 in [Vector2(-7.0, 6.0), Vector2(2.0, 6.0), Vector2(2.0, 9.5)]:
		await HarnessInput.click(vp, _scr(cv, p))
		await _frames(tree, 4)
	await _shot(vp, "01_fence_draft")
	await HarnessInput.click(vp, _scr(cv, Vector2(2.0, 9.5)), true)
	await _frames(tree, 12)
	var fence := _first_of(ui, "fence")
	_ok(not fence.is_empty(), "clicks and a double click drew a fence (%s)" % ui.status_text())
	if fence.is_empty():
		return {"ok": false, "fails": _fails}
	var fid := str(fence["id"])
	_ok(HouseBarriers.pts_of(fence).size() == 3, "it has the three points clicked (%d)" % HouseBarriers.pts_of(fence).size())
	_ok(ui.undo_depth() == undo0 + 1, "the fence is one undo step")
	_ok(fence.get("g") is Array and (fence["g"] as Array).size() == 3, "it read the ground at each point")
	for row: String in ["fence_style", "fence_h", "fence_color", "barrier_curved", "fence_add_gate", "fence_follow_ground", "out_delete"]:
		_ok(ui.find_child(row, true, false) != null, "the fence's %s row shows" % row)
	await _click_named(ui, tree, vp, "out_sub_gate")
	await HarnessInput.click(vp, _scr(cv, Vector2(-3.0, 6.0)))
	await _frames(tree, 12)
	fence = HouseBarriers.find(ui.doc(), fid)
	_ok((fence.get("gates", []) as Array).size() == 1, "a click on the fence with the Gate tool put a gate there")
	if (fence.get("gates", []) as Array).size() == 1:
		_ok(absf(float(((fence["gates"] as Array)[0] as Dictionary)["at_m"]) - 4.0) < 0.3, "where it was clicked")
	_ok(ui.find_child("gate_w", true, false) != null, "the gate's width row shows")

	# --- 2. editing it
	await _click_named(ui, tree, vp, "out_sub_edit")
	await HarnessInput.drag(vp, _scr(cv, Vector2(2.0, 9.5)), _scr(cv, Vector2(4.0, 9.5)), 12)
	await _frames(tree, 12)
	fence = HouseBarriers.find(ui.doc(), fid)
	_ok(HouseBarriers.pts_of(fence)[2].distance_to(Vector2(4.0, 9.5)) < 0.2, "a drag moved its last point (%s)" % str(HouseBarriers.pts_of(fence)[2]))
	var st := ui.find_child("fence_style", true, false)
	var ob := (st.get("control") if st != null and st.get("control") != null else st) as OptionButton
	_ok(ob != null, "the style list")
	if ob != null:
		for i in ob.item_count:
			if str(ob.get_item_metadata(i)) == "privacy":
				ob.select(i)
				ob.item_selected.emit(i)
		await _frames(tree, 10)
		fence = HouseBarriers.find(ui.doc(), fid)
		_ok(str(fence["style"]) == "privacy" and absf(float(fence["h_m"]) - 1.8) < 0.01, "Privacy boards, at their own height")
	await _click_named(ui, tree, vp, "barrier_curved")
	fence = HouseBarriers.find(ui.doc(), fid)
	_ok(bool(fence.get("curved", false)), "a REAL click on Curved bends it")
	await _shot(vp, "02_fence_plan")

	# --- 3. a retaining wall
	var undo1 := ui.undo_depth()
	await _click_named(ui, tree, vp, "out_sub_retwall")
	for p2: Vector2 in [Vector2(9.0, -6.0), Vector2(9.0, 8.0)]:
		await HarnessInput.click(vp, _scr(cv, p2))
		await _frames(tree, 4)
	await HarnessInput.key(vp, KEY_ENTER)
	await _frames(tree, 12)
	var wall := _first_of(ui, "retwall")
	_ok(not wall.is_empty(), "two clicks and Enter drew a retaining wall (%s)" % ui.status_text())
	if wall.is_empty():
		return {"ok": false, "fails": _fails}
	var wid := str(wall["id"])
	_ok(ui.undo_depth() == undo1 + 1, "the wall is one undo step")
	_ok(wall.has("low_m"), "it set itself in the ground where it was drawn")
	for row2: String in ["wall_material", "wall_h", "wall_low", "wall_swap", "wall_on_ground", "wall_cap", "wall_thick", "wall_fill", "wall_cut", "wall_backfill"]:
		_ok(ui.find_child(row2, true, false) != null, "the wall's %s row shows" % row2)
	var side0 := str(wall["high"])
	await _click_named(ui, tree, vp, "wall_swap")
	wall = HouseBarriers.find(ui.doc(), wid)
	_ok(str(wall["high"]) != side0, "a REAL click on Swap puts the high ground on the other side")
	HouseBarriers.set_keys(ui.doc(), wid, {"h_m": 1.2, "high": "left", "material": "stone"})
	await _shot(vp, "03_wall_plan")
	var audit := UiAudit.run(vp)
	print("housebarrier: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit: no errors")

	# --- 4. apply
	var res := ui.apply()
	await _frames(tree, 60)
	_ok(bool(res.get("ok", true)), "Apply")
	var rec: Dictionary = (loader.call("get_prop_record", pid) as Dictionary).duplicate(true)
	var bs: Dictionary = rec.get("building_spec", {})
	var plan: Dictionary = bs.get("plan", {})
	_ok(HouseBarriers.list(plan).size() == 2, "the record carries the fence and the wall")
	_ok(StructureEarthworks.is_on(rec), "the placed house has earthworks for the wall")
	# the wall runs along x = 9 heading +z, so its left is +x: high ground there
	var hi := float(loader.call("_ground_height_at", spot.x + 9.0 + 4.2, spot.y + 1.0))
	var lo := float(loader.call("_ground_height_at", spot.x + 9.0 - 1.6, spot.y + 1.0))
	_ok(absf((hi - lo) - 1.2) < 0.4, "the ground behind the wall is about 1.2 m over the ground before it (%.2f)" % (hi - lo))
	var node := PlacedPropRuntime.find_by_prop_id(main, pid)
	var om := node.find_child("Outdoor", true, false) as MeshInstance3D if node != null else null
	_ok(om != null and om.mesh != null and om.mesh.get_surface_count() > 0, "the built house draws them")
	if ui.is_open():
		ui.close()
	await _frames(tree, 10)

	var cam := Camera3D.new()
	cam.fov = 50.0
	cam.far = 600.0
	(main as Node3D).add_child(cam)
	var gy := float(loader.call("_ground_height_at", spot.x, spot.y))
	var c := Vector3(spot.x, gy, spot.y)
	for k: Array in [["fence", Vector3(-2, 4, 20), Vector3(-1, 0.8, 7)], ["gate", Vector3(-3, 1.7, 11), Vector3(-3, 0.8, 6)],
			["wall", Vector3(1, 3.5, 1), Vector3(9, 0.5, 1)], ["wall_end", Vector3(7, 5, 18), Vector3(9, 0.5, 2)],
			["over", Vector3(4, 26, 16), Vector3(3, 0, 2)]]:
		cam.global_position = c + (k[1] as Vector3)
		cam.look_at(c + (k[2] as Vector3), Vector3.UP)
		cam.make_current()
		await _frames(tree, 20)
		await _shot(vp, "04_built_%s" % str(k[0]))
	cam.clear_current()
	cam.queue_free()
	loader.call("delete_prop_by_id", pid)
	await _frames(tree, 20)
	return {"ok": _fails.is_empty(), "fails": _fails}
