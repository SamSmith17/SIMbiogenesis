extends RefCounted

## F-043 Phase 4 on a REAL world (sandbox): the cutaway views and the x-ray look.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_cutaway_check.gd -Label home_cutaway -Timeout 1500
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   1. A two-storey house with a plan stands in the world. From a camera outside:
##      walls up hides a room's floor, cutaway and walls down show it (pixels);
##      the cut set changes only when the view crosses a sector; the roof and the
##      storey above go in a cut view; leaving the view puts every material and
##      node back (no view node, no own materials, skins hidden).
##   2. The street's merged building mesh keeps its material.
##   3. The designer's 3D tab: REAL clicks on Walls up / Cutaway / Walls down /
##      X-ray and the storey arrows, a REAL orbit drag that changes the cut set,
##      the same pixel test in the studio, UiAudit.
##   4. X-ray: a furnished demo house with service runs; the held key ghosts the
##      walls near the player and a run shows through a wall pixel; the designer's
##      X-ray view draws the runs; released, every overlay is gone.
##   5. GPU frame time with each view logged.
## Removes what it placed.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("homecutaway %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _grab(vp: Viewport) -> Image:
	await RenderingServer.frame_post_draw
	return vp.get_texture().get_image()


func _shot(vp: Viewport, name: String) -> void:
	(await _grab(vp)).save_png("%s/%s.png" % [_dir, name])


## The mean colour of a 7 x 7 patch (image pixels).
func _patch(img: Image, at: Vector2) -> Color:
	var r := 0.0
	var g := 0.0
	var b := 0.0
	var n := 0
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			var x := clampi(int(at.x) + dx, 0, img.get_width() - 1)
			var y := clampi(int(at.y) + dy, 0, img.get_height() - 1)
			var c := img.get_pixel(x, y)
			r += c.r
			g += c.g
			b += c.b
			n += 1
	return Color(r / n, g / n, b / n)


func _cdist(a: Color, b: Color) -> float:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()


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


## Two storeys, three rooms downstairs (living west, kitchen north-east, hall
## south-east with the front door on the south wall), a U stair.
func _house() -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9)), 2.45, 0.9, {"type": "door"})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(0, 0), Vector2(0, 3.9)), 1.95, 0.9, {"type": "door", "swing": "l"})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(0, 0), Vector2(4.9, 0)), 2.4, 0.9, {"type": "door"})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(4.9, -3.9), Vector2(4.9, 0)), 2.0, 1.2, {"type": "window"})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(-4.9, 3.9), Vector2(0, 3.9)), 2.4, 1.6, {"type": "window"})
	HousePlan.tag_room(plan, Vector2(-2.5, 0.0), "Living", "living")
	HousePlan.tag_room(plan, Vector2(2.5, -2.0), "Kitchen", "kitchen")
	HousePlan.tag_room(plan, Vector2(2.5, 2.0), "Hall", "hall")
	HouseDoc.copy_up(doc, 0)
	HouseDoc.add_stair(doc, 0, {"shape": "u", "at": Vector2(-4.5, -3.0), "yaw_deg": 0.0, "turn": "right"})
	return HouseDoc.normalize(doc)


func _clear_spot(main: Node, loader: Node, p0: Vector3, taken: Array) -> Vector2:
	var space := (main as Node3D).get_world_3d().direct_space_state
	var box := BoxShape3D.new()
	box.size = Vector3(15.0, 4.5, 13.0)
	for ring in range(10, 320, 6):
		for k in 16:
			var a := TAU * float(k) / 16.0
			var c := Vector2(p0.x, p0.z) + Vector2.from_angle(a) * float(ring)
			var near := false
			for t: Vector2 in taken:
				if t.distance_to(c) < 26.0:
					near = true
			if near:
				continue
			var lo := INF
			var hi := -INF
			for off: Vector2 in [Vector2(0, 0), Vector2(-7, -6), Vector2(7, -6), Vector2(-7, 6), Vector2(7, 6), Vector2(0, 9)]:
				var gy := float(loader.call("_ground_height_at", c.x + off.x, c.y + off.y))
				lo = minf(lo, gy)
				hi = maxf(hi, gy)
			if hi - lo > 1.0:
				continue
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = box
			q.transform = Transform3D(Basis.IDENTITY, Vector3(c.x, hi + 0.6 + 2.25, c.y))
			if space.intersect_shape(q, 1).is_empty():
				return c
	return Vector2.INF


## Draw calls a house makes: visible mesh surfaces under it.
func _draws(node: Node) -> int:
	var n := 0
	var stack: Array = [node]
	while not stack.is_empty():
		var c := stack.pop_back() as Node
		if c is Node3D and not (c as Node3D).visible:
			continue
		if c is MeshInstance3D and (c as MeshInstance3D).mesh != null:
			n += (c as MeshInstance3D).mesh.get_surface_count()
		for k: Node in c.get_children():
			stack.append(k)
	return n


func _gpu_ms(tree: SceneTree, vp: Viewport, frames: int = 50) -> float:
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	await _frames(tree, 12)
	var t := 0.0
	for _i in frames:
		await tree.process_frame
		t += RenderingServer.viewport_get_measured_render_time_gpu(rid)
	return t / float(frames)


func _all_shared(root: Node3D) -> bool:
	var inner := root.get_node_or_null("Interior")
	if inner == null:
		return false
	for c: Node in inner.get_children():
		var mi := c as MeshInstance3D
		if mi == null:
			continue
		if mi.has_meta("house_skin"):
			if mi.visible:
				return false
			continue
		if not mi.visible:
			return false
		var names: Array = mi.get_meta("surfaces", [])
		for s in names.size():
			if mi.get_surface_override_material(s) != HouseInteriorBuilder.shared_material("glass" if str(names[s]) == "glass" else "opaque"):
				return false
	return true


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
	if bool(player.get("is_riding")) and player.has_method("_dismount_vehicle"):
		player.call("_dismount_vehicle")
		await _frames(tree, 30)
	if player.has_method("_apply_camera_mode"):
		player.call("_apply_camera_mode", false)
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var ui_layer := main.get_node_or_null("UILayer") as CanvasLayer
	var p0 := player.global_position
	var mgr := main.get_node_or_null("ConduitManager") as ConduitManager
	var xr := main.get_node_or_null("HouseXray") as HouseXray

	# The street's merged mesh, before anything.
	var street_blocks := BuildingBuilder.block_meshes(main.get_node_or_null("Terrain/Buildings"))
	var street: MeshInstance3D = street_blocks[0] if not street_blocks.is_empty() else null
	var street_rids: Array = []
	if street != null and street.mesh != null:
		for s in street.mesh.get_surface_count():
			var sm := street.get_active_material(s)
			street_rids.append(sm.get_rid() if sm != null else RID())

	# --- 1. The house in the world.
	var doc := _house()
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), doc)
	var taken: Array = []
	var spot := _clear_spot(main, loader, p0, taken)
	_ok(spot != Vector2.INF, "open, level ground for the house")
	if spot == Vector2.INF:
		return {"ok": false, "fails": _fails}
	taken.append(spot)
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	_ok(not pid.is_empty(), "a two-storey house with a plan placed")
	await _frames(tree, 30)
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var root := HouseView.find_root(prop)
	_ok(root != null and HouseView.top_storey(prop) == 1, "it has an interior on two storeys")
	if root == null:
		return {"ok": false, "fails": _fails}
	var xf := root.global_transform
	_ok(HouseView.of(prop) == null and _all_shared(root), "as built: no view node, shared materials, skins hidden")
	var draws0 := _draws(root)

	var cam := Camera3D.new()
	cam.fov = 50.0
	cam.far = 600.0
	(main as Node3D).add_child(cam)
	cam.global_position = xf * Vector3(11.0, 13.0, 13.0)
	cam.look_at(xf * Vector3(0.0, 1.0, 0.0), Vector3.UP)
	cam.make_current()
	if ui_layer != null:
		ui_layer.visible = false
	# Mount Vernon is a forest: the trees stand between any outside camera and the house.
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", true)
	await _frames(tree, 20)
	# A point on the kitchen floor (ground storey) and one on the upper floor.
	var upper_y := HouseDoc.storey_y(doc, 1)
	var floor_pt := xf * Vector3(2.5, upper_y + 0.02, -2.0)
	var px := cam.unproject_position(floor_pt) * (Vector2(vp.get_texture().get_size()) / vp.get_visible_rect().size)
	var img_up := await _grab(vp)
	img_up.save_png("%s/01_world_up.png" % _dir)
	var c_up := _patch(img_up, px)
	var gpu_up := await _gpu_ms(tree, vp)

	var hv := HouseView.set_mode(prop, HouseCut.CUT, 1)
	_ok(hv != null and hv.mode() == HouseCut.CUT, "cutaway: the house has its view node")
	if hv != null:
		hv.update_from_camera(cam)
	await _frames(tree, 12)
	var img_cut := await _grab(vp)
	img_cut.save_png("%s/02_world_cut.png" % _dir)
	var c_cut := _patch(img_cut, px)
	var gpu_cut := await _gpu_ms(tree, vp)
	var shell := root.get_node_or_null("Mesh") as MeshInstance3D
	_ok(shell != null and not shell.visible, "cutaway hides the shell and its roof")
	var skin1 := root.get_node_or_null("Interior/S1_skin") as MeshInstance3D
	_ok(skin1 != null and skin1.visible, "...and the storey's own outer skin stands in for it")
	var view_local := HouseCut.view_in_house(xf, -cam.global_transform.basis.z)
	var cut_ids := HouseCut.walls_to_cut(doc, 1, view_local, HouseCut.CUT)
	var all_ids := (HouseDoc.storey(doc, 1)["walls"] as Dictionary).size()
	_ok(cut_ids.size() >= 2 and cut_ids.size() < all_ids, "the cut rule drops %d of %d walls from this side" % [cut_ids.size(), all_ids])
	# a small turn stays in the sector, a quarter turn does not
	var before := hv.view() if hv != null else Vector2.ZERO
	cam.global_position = xf * Vector3(12.0, 13.0, 12.0)
	cam.look_at(xf * Vector3(0.0, 1.0, 0.0), Vector3.UP)
	_ok(hv != null and not hv.update_from_camera(cam) and hv.view().is_equal_approx(before), "a small turn of the camera changes nothing")
	cam.global_position = xf * Vector3(-11.0, 13.0, 13.0)
	cam.look_at(xf * Vector3(0.0, 1.0, 0.0), Vector3.UP)
	_ok(hv != null and hv.update_from_camera(cam), "a quarter turn crosses a sector: the cut set follows")
	await _frames(tree, 10)
	await _shot(vp, "03_world_cut_west")
	cam.global_position = xf * Vector3(11.0, 13.0, 13.0)
	cam.look_at(xf * Vector3(0.0, 1.0, 0.0), Vector3.UP)
	if hv != null:
		hv.update_from_camera(cam)

	HouseView.set_mode(prop, HouseCut.DOWN, 1)
	await _frames(tree, 12)
	var img_down := await _grab(vp)
	img_down.save_png("%s/04_world_down.png" % _dir)
	var c_down := _patch(img_down, px)
	var gpu_down := await _gpu_ms(tree, vp)
	_ok(_cdist(c_up, c_down) > 0.08, "walls up hides the upstairs floor (roof there), walls down shows it (%.2f apart)" % _cdist(c_up, c_down))
	_ok(_cdist(c_cut, c_down) < 0.07, "cutaway shows the same floor as walls down (%.2f apart)" % _cdist(c_cut, c_down))

	HouseView.set_mode(prop, HouseCut.CUT, 0)
	if HouseView.of(prop) != null:
		HouseView.of(prop).update_from_camera(cam)
	await _frames(tree, 12)
	var s1 := root.get_node_or_null("Interior/S1") as MeshInstance3D
	_ok(s1 != null and not s1.visible, "looking into the ground storey hides the storey above")
	await _shot(vp, "05_world_cut_ground")
	HouseView.set_mode(prop, HouseCut.DOWN, 0)
	await _frames(tree, 12)
	await _shot(vp, "06_world_down_ground")

	HouseView.clear(prop)
	await _frames(tree, 8)
	_ok(HouseView.of(prop) == null or HouseView.of(prop).is_queued_for_deletion(), "walls up again: the view node is gone")
	_ok(_all_shared(root) and shell != null and shell.visible, "...every surface wears the shared material again, the shell is back")
	_ok(_draws(root) == draws0, "...and the house makes the draw calls it made before (%d)" % draws0)
	var img_back := await _grab(vp)
	_ok(_cdist(_patch(img_back, px), c_up) < 0.05, "...and looks as it did")
	print("homecutaway: GPU ms from outside: walls up %.2f, cutaway %.2f, walls down %.2f" % [gpu_up, gpu_cut, gpu_down])

	# --- 2. The street mesh is untouched.
	var same := true
	if street != null and street.mesh != null:
		for s in street.mesh.get_surface_count():
			var sm2 := street.get_active_material(s)
			same = same and (sm2.get_rid() if sm2 != null else RID()) == street_rids[s]
	_ok(same, "2. the street's merged building mesh keeps its materials (%d surfaces)" % street_rids.size())

	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", false)
	cam.clear_current()
	cam.queue_free()
	if ui_layer != null:
		ui_layer.visible = true
	await _frames(tree, 10)

	# --- 3. The designer's 3D tab.
	var ui := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui != null and ui.is_open(), "3. the home designer is open on the house")
	if ui != null and ui.is_open():
		var tab := ui.find_child("tab_3d", true, false) as Button
		await HarnessInput.click(vp, HarnessInput.center_of(tab))
		await _frames(tree, 40)
		var st := ui.studio()
		_ok(st != null and st.visible and ui.house_3d() != null, "the 3D tab shows the house")
		var chips := {}
		for id in HouseCut.MODE_IDS:
			chips[id] = ui.find_child("view_%s" % id, true, false) as Button
		_ok(chips["up"] != null and chips["cut"] != null and chips["down"] != null and chips["xray"] != null, "it has the four view chips")
		if st != null and chips["cut"] != null:
			# storey 2 (the top) so the same upstairs floor point is looked at
			ui.set_storey(1)
			await _frames(tree, 30)
			var h3 := ui.house_3d()
			var sp := st.camera.unproject_position(h3.global_transform * Vector3(2.5, upper_y + 0.02, -2.0))
			var s_up := _patch(await _grab(st.viewport), sp)
			await _shot(vp, "10_designer_up")
			await HarnessInput.click(vp, HarnessInput.center_of(chips["cut"]))
			await _frames(tree, 12)
			_ok(ui.view_mode() == HouseCut.CUT and HouseView.of(ui.house_3d()) != null, "a click on Cutaway cuts the house")
			var s_cut := _patch(await _grab(st.viewport), sp)
			await _shot(vp, "11_designer_cut")
			var view0 := HouseView.of(ui.house_3d()).view()
			# a real orbit drag: half a turn
			var mid := st.screen_pos(st.container.size * 0.5)
			var yaw0 := st.yaw
			# from empty space (a press on the house is a move since F-057 phase 5) and the house must not change
			var doc_json0 := JSON.stringify(ui.doc())
			var undo_n0 := ui.undo_depth()
			var corner := st.screen_pos(Vector2(10, 10))
			await HarnessInput.drag(vp, corner, corner + Vector2(300, 0), 14)
			await _frames(tree, 12)
			_ok(JSON.stringify(ui.doc()) == doc_json0 and ui.undo_depth() == undo_n0, "...and an orbit leaves the house as it was")
			_ok(absf(st.yaw - yaw0) > 0.4, "a real drag orbits the view (%.2f rad)" % absf(st.yaw - yaw0))
			var hv3 := HouseView.of(ui.house_3d())
			_ok(hv3 != null and not hv3.view().is_equal_approx(view0), "...and the cut set follows the view across a sector")
			await _shot(vp, "12_designer_cut_turned")
			st.set_orbit(yaw0, st.pitch)
			await _frames(tree, 6)
			await HarnessInput.click(vp, HarnessInput.center_of(chips["down"]))
			await _frames(tree, 12)
			var s_down := _patch(await _grab(st.viewport), sp)
			await _shot(vp, "13_designer_down")
			_ok(ui.view_mode() == HouseCut.DOWN, "a click on Walls down")
			_ok(_cdist(s_up, s_down) > 0.08, "in the studio walls up hides the floor, walls down shows it (%.2f apart)" % _cdist(s_up, s_down))
			_ok(_cdist(s_cut, s_down) < 0.07, "...and cutaway shows the same floor (%.2f apart)" % _cdist(s_cut, s_down))
			var dn := ui.find_child("view_storey_down", true, false) as Button
			var upb := ui.find_child("view_storey_up", true, false) as Button
			_ok(dn != null and upb != null, "it has the storey arrows")
			if dn != null:
				await HarnessInput.click(vp, HarnessInput.center_of(dn))
				await _frames(tree, 30)
				_ok(ui.storey() == 0, "a click on the down arrow looks into the ground storey")
				var u1 := ui.house_3d().get_node_or_null("Interior/S1") as MeshInstance3D
				_ok(u1 != null and not u1.visible, "...the storey above is hidden")
				await _shot(vp, "14_designer_down_ground")
				await HarnessInput.click(vp, HarnessInput.center_of(chips["cut"]))
				await _frames(tree, 12)
				await _shot(vp, "15_designer_cut_ground")
			await HarnessInput.click(vp, HarnessInput.center_of(chips["xray"]))
			await _frames(tree, 12)
			_ok(ui.view_mode() == HouseCut.XRAY, "a click on X-ray")
			await _shot(vp, "16_designer_xray")
			var audit := UiAudit.run(vp)
			print("homecutaway: ui audit (3D tab) - %s" % UiAudit.summary_line(audit))
			_ok(int(audit.get("errors", 0)) == 0, "the 3D tab with its view chips has no UI audit errors")
			await HarnessInput.click(vp, HarnessInput.center_of(chips["up"]))
			await _frames(tree, 12)
			_ok(ui.view_mode() == HouseCut.UP and HouseView.of(ui.house_3d()) == null, "a click on Walls up puts the house back as built")
		ui.close()
		await _frames(tree, 10)
	loader.call("delete_prop_by_id", str(pid))
	await _frames(tree, 20)

	# --- 4. X-ray on a house with services.
	_ok(mgr != null and xr != null, "4. a conduit manager and the x-ray node")
	var spot2 := _clear_spot(main, loader, p0, taken)
	var made: Dictionary = HouseDemo.place(main, spot2.x, spot2.y) if spot2 != Vector2.INF and mgr != null else {}
	_ok(not made.is_empty(), "the furnished demo house with its runs is placed")
	if not made.is_empty() and xr != null:
		var pid2 := str(made["prop_id"])
		await _frames(tree, 40)
		mgr.set_global_visibility(false)
		var prop2 := PlacedPropRuntime.find_by_prop_id(main, pid2)
		var root2 := HouseView.find_root(prop2)
		var xf2 := root2.global_transform
		var model := HouseServices.model_of(main)
		var runs: Array = []
		var run_conns: Array = []
		for cid: Variant in mgr.get("_instances").keys():
			var conn := model.get_connection(str(cid))
			if str((conn.get("conduit_style", {}) as Dictionary).get("house", "")) == pid2:
				runs.append(mgr.get("_instances")[cid])
				run_conns.append(conn)
		_ok(runs.size() >= 3, "the house has service runs (%d)" % runs.size())
		# Stand in the office looking at the plumbing wall (entry -> tap run inside it).
		player.global_position = xf2 * Vector3(-2.2, 0.8, -1.6)
		player.velocity = Vector3.ZERO
		var pcam := player.get_node_or_null("CameraArm/Camera3D") as Camera3D
		await _frames(tree, 10)
		var eye := pcam.global_position if pcam != null else player.global_position + Vector3.UP * 1.6
		var aim := xf2 * Vector3(-4.7, 0.8, -2.2) - eye
		player.rotation.y = atan2(-aim.x, -aim.z)
		if pcam != null:
			pcam.rotation.x = atan2(aim.y, Vector2(aim.x, aim.z).length())
		if ui_layer != null:
			ui_layer.visible = false
		await _frames(tree, 25)
		var img_off := await _grab(vp)
		img_off.save_png("%s/20_xray_off.png" % _dir)
		var gpu_off := await _gpu_ms(tree, vp)
		_ok(HarnessInput.action_key("xray_peek", true), "the x-ray key goes down (a real key event)")
		await _frames(tree, 10)
		_ok(xr.is_peeking() and xr.house_id() == pid2, "holding it turns the x-ray on for this house")
		var over := 0
		for inst: Variant in runs:
			if ConduitManager.is_house_xray_overlay((inst as MeshInstance3D).material_overlay):
				over += 1
		_ok(over >= 1, "%d of %d runs wear the x-ray overlay (those within reach)" % [over, runs.size()])
		_ok(xr.ghosted_count() >= 1 and xr.ghost_material() != null, "the storey's walls wear the ghost material")
		_ok(not xr.is_processing(), "the x-ray node still does not process")
		var img_on := await _grab(vp)
		img_on.save_png("%s/21_xray_held.png" % _dir)
		var gpu_on := await _gpu_ms(tree, vp)
		# Pixels that moved toward a run's service colour when the key went down:
		# with the x-ray held there are many (the runs inside the walls and under
		# the floor). Counted over the whole picture, not at projected points: the
		# camera's pixel mapping differs with the UI scale. Grey runs (drains) are
		# left out: a ghosted wall is grey too.
		var cols: Array = []
		for rc: Variant in run_conns:
			var c0 := ServicePalette.color_for(rc)
			var seen := c0.s < 0.4
			for c1: Color in cols:
				seen = seen or _cdist(c0, c1) < 0.05
			if not seen:
				cols.append(c0)
		var n_run := 0
		for y in range(0, img_on.get_height(), 2):
			for x in range(0, img_on.get_width(), 2):
				var p_on := img_on.get_pixel(x, y)
				var p_off := img_off.get_pixel(x, y)
				for c2: Color in cols:
					var d_on := _cdist(p_on, c2)
					if d_on < 0.45 and _cdist(p_off, c2) - d_on > 0.15:
						n_run += 1
						break
		var need := int(float(img_on.get_width() * img_on.get_height()) / 4.0 * 0.0015)
		_ok(not cols.is_empty() and n_run >= need, "runs inside the walls show through in their service colours (%d px took a run's colour, need %d)" % [n_run, need])
		print("homecutaway: GPU ms in first person: x-ray off %.2f, held %.2f" % [gpu_off, gpu_on])
		# from outside, 2 m off a wall
		HarnessInput.action_key("xray_peek", false)
		await _frames(tree, 6)
		player.global_position = xf2 * Vector3(-7.4, 0.9, -1.0)
		player.velocity = Vector3.ZERO
		await _frames(tree, 6)
		eye = pcam.global_position if pcam != null else player.global_position + Vector3.UP * 1.6
		aim = xf2 * Vector3(-4.7, 1.0, -1.6) - eye
		player.rotation.y = atan2(-aim.x, -aim.z)
		if pcam != null:
			pcam.rotation.x = atan2(aim.y, Vector2(aim.x, aim.z).length())
		await _frames(tree, 20)
		HarnessInput.action_key("xray_peek", true)
		await _frames(tree, 10)
		_ok(xr.is_peeking(), "from outside the wall the key works too")
		await _shot(vp, "22_xray_outside")
		HarnessInput.action_key("xray_peek", false)
		await _frames(tree, 6)
		var left := 0
		for inst: Variant in runs:
			if (inst as MeshInstance3D).material_overlay != null:
				left += 1
		_ok(not xr.is_peeking() and left == 0 and xr.ghosted_count() == 0 and mgr.house_xray_state().is_empty(),
			"released: no overlay on any run, nothing ghosted")
		_ok(_all_shared(root2), "...and the house wears its shared materials again")
		if ui_layer != null:
			ui_layer.visible = true
		player.global_position = p0
		player.velocity = Vector3.ZERO
		await _frames(tree, 10)
		# the designer's X-ray view draws the runs
		var ui2 := HomeDesignerModal.open_for(tree, {"prop_id": pid2, "loader": loader})
		await _frames(tree, 30)
		if ui2 != null and ui2.is_open():
			await HarnessInput.click(vp, HarnessInput.center_of(ui2.find_child("tab_3d", true, false) as Button))
			await _frames(tree, 40)
			await HarnessInput.click(vp, HarnessInput.center_of(ui2.find_child("view_xray", true, false) as Button))
			await _frames(tree, 15)
			var xr_runs := ui2.house_3d().get_node_or_null("XrayRuns") as MeshInstance3D if ui2.house_3d() != null else null
			_ok(xr_runs != null and xr_runs.mesh != null and xr_runs.mesh.get_surface_count() > 0, "the designer's X-ray view draws the house's runs")
			await _shot(vp, "23_designer_xray_services")
			await HarnessInput.click(vp, HarnessInput.center_of(ui2.find_child("view_cut", true, false) as Button))
			await _frames(tree, 15)
			await _shot(vp, "24_designer_cut_services")
			ui2.close()
			await _frames(tree, 10)
		HouseServices.remove_all(main, pid2)
		loader.call("delete_prop_by_id", pid2)
		await _frames(tree, 20)

	RenderStylePrefs.set_style(style0)
	player.global_position = p0
	player.velocity = Vector3.ZERO
	if toasts != null:
		toasts.set("visible", true)
	print("homecutaway: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
