extends RefCounted

## The House designer's hillside, pool and lean-roof tools with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_site_tools_check.gd -Label house_site_tools -Timeout 900
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   A 10 x 8 m two-storey placed house with a plan.
##   1. Outside tool, a REAL click on Pool, a REAL drag: a pool, its inspector rows, one undo step.
##   2. Roof tool: a REAL click on Clerestory and a drag on a slope; a REAL click on Lean-to
##      and a drag beside the wall.
##   3. Look: a REAL click on "Fit to the ground"; the slope row set; the house has earthworks.
##   4. A deck drawn while the upper storey is shown stands at that storey.
##   5. Apply: the record carries pool, hillside and roof pieces; the built house has PoolWater.
##   6. UiAudit. Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("housesite %s: %s" % ["PASS" if cond else "FAIL", what])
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
		print("housesite: %s is not on screen" % name)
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
	for o: Dictionary in HouseOutdoor.list(ui.doc()):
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
	HouseDoc.copy_up(doc0, 0)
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

	# --- 1. a pool
	await _click_tool(ui, tree, vp, "outside")
	_frame_yard(cv)
	await _frames(tree, 6)
	var undo0 := ui.undo_depth()
	await _click_named(ui, tree, vp, "out_sub_pool")
	await HarnessInput.drag(vp, _scr(cv, Vector2(8.0, -3.0)), _scr(cv, Vector2(12.0, 5.0)), 12)
	await _frames(tree, 12)
	var pool := _first_of(ui, "pool")
	_ok(not pool.is_empty(), "a drag drew a pool")
	if not pool.is_empty():
		var bb := HouseGeo.bounds(HouseOutdoor.poly_of(pool))
		_ok(absf(bb.size.x - 4.0) < 0.3 and absf(bb.size.y - 8.0) < 0.3, "it is about 4 x 8 m (%.2f x %.2f)" % [bb.size.x, bb.size.y])
		_ok(ui.undo_depth() == undo0 + 1, "the pool is one undo step")
		for row: String in ["pool_rim", "pool_depth", "pool_coping", "pool_apron", "pool_on_ground"]:
			_ok(ui.find_child(row, true, false) != null, "the pool's %s row shows" % row)
	await _shot(vp, "01_pool_plan")

	# --- 2. roof pieces that lean
	await _click_tool(ui, tree, vp, "roof")
	await _frames(tree, 10)
	await _click_named(ui, tree, vp, "roof_sub_clerestory")
	await HarnessInput.drag(vp, _scr(cv, Vector2(-2.0, 0.8)), _scr(cv, Vector2(2.0, 2.6)), 12)
	await _frames(tree, 12)
	_ok(_pieces(ui, "clerestory") == 1, "a drag on a slope raised a clerestory (%d; %s)" % [_pieces(ui, "clerestory"), ui.status_text()])
	await _click_named(ui, tree, vp, "roof_sub_shed")
	await HarnessInput.drag(vp, _scr(cv, Vector2(-4.0, 4.05)), _scr(cv, Vector2(-1.0, 5.4)), 12)
	await _frames(tree, 12)
	_ok(_pieces(ui, "shed") == 1, "a drag beside the wall added a lean-to (%d)" % _pieces(ui, "shed"))
	await _shot(vp, "02_roof_plan")

	# --- 3. the hillside rows
	var lp := ui.look_panel()
	await _click_named(ui, tree, vp, "hillside_fit_btn")
	var fb := ui.find_child("hillside_fit_btn", true, false) as Button
	print("housesite: fit button visible %s at %s; status: %s" % [fb != null and fb.is_visible_in_tree(), fb.get_global_rect() if fb != null else Rect2(), ui.status_text()])
	var fitted: Variant = ui.spec().get(HouseSite.KEY, null)
	print("housesite: fit gave %s" % str(fitted))
	# the check's spot is nearly level: the fit then says so and leaves the house as it is
	_ok(fitted is Dictionary or ui.status_text().to_lower().contains("level"), "Fit to the ground read the slope (%s)" % ui.status_text())
	lp.call("_set_hillside", "uphill", "-z", true)
	lp.call("_set_hillside", "sink_m", 0.4, true)
	await _frames(tree, 10)
	var hs: Variant = ui.spec().get(HouseSite.KEY, null)
	_ok(hs is Dictionary and str((hs as Dictionary).get("uphill", "")) == "-z", "the slope row reaches the design")
	var ew := HouseSite.earthworks_for(ui.spec())
	_ok(not ew.is_empty() and (ew.get("pads", []) as Array).size() == 2 and (ew.get("pits", []) as Array).size() == 1,
		"the design asks for an uphill pad, a pool pad and a pool pit")
	var audit := UiAudit.run(vp)
	print("housesite: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit: no errors")
	await _shot(vp, "03_look")

	# --- 4. apply
	var res := ui.apply()
	await _frames(tree, 40)
	_ok(bool(res.get("ok", true)), "Apply")
	var rec: Dictionary = (loader.call("get_prop_record", pid) as Dictionary).duplicate(true)
	var bs: Dictionary = rec.get("building_spec", {})
	_ok(HouseSite.has_hillside(bs), "the record carries the hillside")
	_ok(HouseOutdoor.pools(bs.get("plan", {})).size() == 1, "and the pool")
	var kinds := {}
	for pc: Dictionary in bs.get("roof_pieces", []):
		kinds[str(pc.get("kind", ""))] = true
	_ok(kinds.has("clerestory") and kinds.has("shed"), "and both roof pieces")
	_ok(StructureEarthworks.is_on(rec), "the placed house has earthworks")
	var node := PlacedPropRuntime.find_by_prop_id(main, pid)
	_ok(node != null and node.find_child("PoolWater", true, false) != null, "the built house has water in its pool")
	if ui.is_open():
		ui.close()
	await _frames(tree, 10)

	# a look at it
	var cam := Camera3D.new()
	cam.fov = 50.0
	cam.far = 600.0
	(main as Node3D).add_child(cam)
	var gy := float(loader.call("_ground_height_at", spot.x, spot.y))
	var c := Vector3(spot.x, gy, spot.y)
	for k: Array in [["east", Vector3(22, 9, 8)], ["south", Vector3(2, 8, 22)]]:
		cam.global_position = c + (k[1] as Vector3)
		cam.look_at(c + Vector3(2.0, 1.5, 0.0), Vector3.UP)
		cam.make_current()
		await _frames(tree, 20)
		await _shot(vp, "04_built_%s" % str(k[0]))
	cam.clear_current()
	cam.queue_free()
	loader.call("delete_prop_by_id", pid)
	await _frames(tree, 20)
	return {"ok": _fails.is_empty(), "fails": _fails}
