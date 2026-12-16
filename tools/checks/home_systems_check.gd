extends RefCounted

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

## F-043 Phase 8 on a REAL world (sandbox): the systems view scoped to one house
## and the first-person x-ray key.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_systems_check.gd -Label home_systems -Timeout 1500
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   1. A demo house (panel, outlets, light, switch, circuit, water + drain runs) is
##      placed; a waste bin is MOUNTED on it, a second bin stands far off, and a
##      free tank is on the graph. The scope holds the house's fixtures and the
##      mounted bin's store, not the far bin or the tank, not the group's own card.
##   2. The designer's Systems button (a REAL click) opens the graph on the Process
##      lens with only the house; Whole site brings everything back.
##   3. The designer's As built button shows it in the true isometric, framed on the
##      house (smaller than the whole site's picture), every element in the scope.
##   4. The x-ray key is HELD (a real key event): the overlay goes on the runs, the
##      interior of the storey is ghosted; release puts everything back. The node
##      never processes. Far from the house the key does nothing.
##   5. UiAudit on the designer and the scoped lens.
## Removes what it placed.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("homesystems %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _doc_ids(lens: Node) -> Array:
	var out: Array = []
	var d: Dictionary = lens.get("_doc")
	for e: Dictionary in d.get("elements", []):
		out.append(str(e["id"]))
	return out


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
	var mgr := main.get_node_or_null("ConduitManager") as ConduitManager
	var model := HouseServices.model_of(main)
	var view := HouseServices.view(main)
	var xr := main.get_node_or_null("HouseXray") as HouseXray
	_ok(mgr != null and model != null and view != null, "a conduit manager, a graph model and the graph view")
	_ok(xr != null, "Main made the HouseXray node")
	if mgr == null or model == null or view == null or xr == null:
		return {"ok": false, "fails": _fails}
	_ok(InputMap.has_action("xray_peek") and HarnessInput.first_event("xray_peek") != null, "the xray_peek action has a real key (%s)" % HarnessInput.action_label("xray_peek"))
	_ok(not xr.is_processing() and not xr.is_physics_processing(), "idle: the x-ray node does not process")

	# --- 1. The house, a mounted bin, a far bin, a free tank.
	var p0 := player.global_position
	var at := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z), 14.0)
	var made := HouseDemo.place(main, at.x, at.y)
	_ok(not made.is_empty(), "the demo house is placed")
	if made.is_empty():
		return {"ok": false, "fails": _fails}
	var pid := str(made["prop_id"])
	await _frames(tree, 25)
	var bin_in := PlacedPropService.place_prepped_at(main, "waste_bin", {}, at.x + 7.0, at.y, 0.0)
	var bin_far := PlacedPropService.place_prepped_at(main, "waste_bin", {}, at.x + 90.0, at.y + 60.0, 0.0)
	await _frames(tree, 20)
	var attached := PlacedPropHosts.attach(main, bin_in, pid, false)
	_ok(bin_in != "" and bin_far != "" and attached, "a bin mounted on the house, another far away")
	var tank := {"type": "resource", "scope_id": "root", "x": 900.0, "y": 900.0, "width": 120.0, "height": 120.0,
		"specs": {"name": "Free tank", "resource_kind": "water", "capacity_qty": 100.0, "level_qty": 50.0}}
	model.add_item(tank)
	var tank_id := str(tank.get("id", ""))
	await _frames(tree, 10)
	var scope := HouseServices.scope_ids(main, pid)
	var idx := HouseServices.index(model, pid)
	var fx_n := (idx["fixtures"] as Dictionary).size()
	_ok(fx_n >= 9 and (scope.size() >= fx_n), "the scope holds the house's %d fixtures (%d items)" % [fx_n, scope.size()])
	var all_fx := true
	for fid: String in idx["fixtures"]:
		all_fx = all_fx and scope.has(str(idx["fixtures"][fid]))
	_ok(all_fx, "every fixture is in the scope")
	_ok(not scope.has(tank_id), "a free tank on the site is not")
	var grp := HouseServices.group_of(model, pid)
	_ok(not grp.is_empty() and not scope.has(str(grp["id"])), "the group's own card is not (its contents are)")
	var in_item := ""
	var far_item := ""
	for it_v: Variant in model.items:
		var it: Dictionary = it_v
		var b := str((it.get("specs", {}) as Dictionary).get("bound_prop_id", ""))
		if b == bin_in:
			in_item = str(it["id"])
		elif b == bin_far:
			far_item = str(it["id"])
	_ok(in_item != "" and scope.has(in_item), "the mounted bin's store is in the scope (%s)" % in_item)
	_ok(far_item != "" and not scope.has(far_item), "the far bin's store is not (%s)" % far_item)

	# --- 2. The designer's Systems button, a REAL click.
	var err := DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 25)
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui := layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer != null else null
	_ok(err == "" and ui != null and ui.is_open(), "the home designer opens on the house (%s)" % err)
	if ui == null:
		return {"ok": false, "fails": _fails}
	var sys_b := ui.find_child("house_systems", true, false) as Button
	var built_b := ui.find_child("house_as_built", true, false) as Button
	_ok(sys_b != null and sys_b.is_visible_in_tree() and built_b != null and built_b.is_visible_in_tree(), "the designer has Systems and As built buttons")
	var audit := UiAudit.run(vp)
	print("homesystems: ui audit (designer) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "5. the designer with its new buttons has no UI audit errors")
	await HarnessInput.click(vp, HarnessInput.center_of(sys_b))
	await _frames(tree, 40)
	_ok(not ui.is_open(), "the click applied the plan and closed the designer")
	var canvas: Node = view.get("_graph_canvas")
	var lens: Node = canvas.call("process_lens") if canvas != null else null
	_ok(lens != null and bool(lens.call("scope_active")) and bool(lens.call("is_active")), "the Process lens is up and scoped")
	if lens == null:
		return {"ok": false, "fails": _fails}
	await _frames(tree, 30)
	var ids := _doc_ids(lens)
	var inside := true
	var any_fx := false
	for i: String in ids:
		if i.begins_with("ins:") or i.begins_with("sig:"):
			continue
		inside = inside and scope.has(i)
	for i: String in ids:
		any_fx = any_fx or scope.has(i)
	_ok(not ids.is_empty() and any_fx and inside, "2. the scoped Process lens shows only the house's items (%d elements)" % ids.size())
	_ok(not ids.has(tank_id) and not ids.has(far_item), "...not the free tank or the far bin")
	var sc_pipes := ((lens.get("_doc") as Dictionary).get("pipes", []) as Array).size()
	_ok(sc_pipes >= 3, "...and its wires and pipes (%d lines)" % sc_pipes)
	await _shot(vp, "01_scoped_process")
	# The graph's own toast ("nodes auto-arranged") stands over the palette for a few seconds.
	await tree.create_timer(5.5).timeout
	audit = UiAudit.run(vp)
	print("homesystems: ui audit (scoped lens) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "5. the scoped Process lens has no UI audit errors")
	var clear_b := lens.find_child("scope_clear", true, false) as Button
	_ok(clear_b != null and clear_b.is_visible_in_tree(), "a Whole site button is on the palette")
	if clear_b != null:
		await HarnessInput.click(vp, HarnessInput.center_of(clear_b))
		await _frames(tree, 30)
	_ok(not bool(lens.call("scope_active")), "Whole site leaves the one-house view")
	var whole_ids := _doc_ids(lens)
	var fx_seen := false
	for fid: String in idx["fixtures"]:
		fx_seen = fx_seen or whole_ids.has(str(idx["fixtures"][fid]))
	_ok(not whole_ids.is_empty() and not fx_seen, "...and the graph's own scope is back (the house's fixtures sit in its group)")
	# Whole-site built bounds, for the framing comparison.
	lens.call("set_built", true)
	await _frames(tree, 40)
	var whole_b := (lens.get("_doc") as Dictionary).get("bounds", Rect2()) as Rect2
	lens.call("set_built", false)
	view.call("close_graph_view")
	await _frames(tree, 10)

	# --- 3. As built, scoped, from the designer's button.
	err = DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 25)
	ui = layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal
	built_b = ui.find_child("house_as_built", true, false) as Button if ui != null else null
	if built_b != null:
		await HarnessInput.click(vp, HarnessInput.center_of(built_b))
		await _frames(tree, 50)
	lens = (view.get("_graph_canvas") as Node).call("process_lens")
	_ok(lens != null and bool(lens.call("scope_active")) and bool(lens.call("built")), "3. As built opens scoped")
	var bdoc: Dictionary = lens.get("_doc")
	_ok(bool(bdoc.get("built", false)), "...the doc is As built")
	var far_ok := true
	var placed_n := 0
	var origin := Vector3(at.x, 0.0, at.y)
	for e: Dictionary in bdoc.get("elements", []):
		if e.has("world"):
			placed_n += 1
			var w: Vector3 = e["world"]
			far_ok = far_ok and Vector2(w.x - origin.x, w.z - origin.z).length() < 15.0
	_ok(placed_n >= 5 and far_ok, "every placed thing stands in or by the house (%d placed)" % placed_n)
	var b_rect := bdoc.get("bounds", Rect2()) as Rect2
	_ok(b_rect.size.x > 1.0 and (whole_b.size.x <= 1.0 or b_rect.size.x < whole_b.size.x or b_rect.size.y < whole_b.size.y),
		"...framed on the house: %.0f x %.0f against the whole site's %.0f x %.0f" % [b_rect.size.x, b_rect.size.y, whole_b.size.x, whole_b.size.y])
	await _shot(vp, "02_scoped_as_built")
	audit = UiAudit.run(vp)
	print("homesystems: ui audit (as built) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "5. the scoped As built has no UI audit errors")
	view.call("close_process_scoped")
	lens.call("set_built", false)
	view.call("close_graph_view")
	await _frames(tree, 10)

	# --- 4. The x-ray key, held.
	mgr.set_global_visibility(false)
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var mr := prop.get_node_or_null("ModelRoot") as Node3D if prop != null else null
	var xf := mr.global_transform if mr != null else Transform3D(Basis.IDENTITY, Vector3(at.x, 0, at.y))
	var gy := float(loader.call("ground_height_at", at.x, at.y))
	var inside_pt := xf * Vector3(-2.2, 0.8, 1.0)
	player.global_position = inside_pt
	player.velocity = Vector3.ZERO
	# Look at the plumbing wall (tap, entry, drain).
	var cam := player.get_node_or_null("CameraArm/Camera3D") as Camera3D
	var eye := cam.global_position if cam != null else inside_pt + Vector3.UP * 1.6
	var aim := xf * Vector3(-4.7, 0.9, -2.0) - eye
	player.rotation.y = atan2(-aim.x, -aim.z)
	if cam != null:
		cam.rotation.x = atan2(aim.y, Vector2(aim.x, aim.z).length())
	await _frames(tree, 20)
	var runs: Array = []
	for cid: Variant in mgr.get("_instances").keys():
		var conn := model.get_connection(str(cid))
		if str((conn.get("conduit_style", {}) as Dictionary).get("house", "")) == pid:
			runs.append(mgr.get("_instances")[cid])
	_ok(runs.size() >= 3, "the house has runs on show (%d)" % runs.size())
	var inter := mr.get_node_or_null("Interior") if mr != null else null
	var s0 := inter.get_node_or_null("S0") as MeshInstance3D if inter != null else null
	_ok(s0 != null, "the house has its interior (S0)")
	var t0 := s0.transparency if s0 != null else 0.0
	_ok(not xr.is_peeking() and mgr.house_xray_state().is_empty(), "before the key: no overlay, nothing ghosted")
	_ok(HarnessInput.action_key("xray_peek", true), "the key goes down (a real key event)")
	await _frames(tree, 6)
	_ok(xr.is_peeking() and xr.house_id() == pid, "4. holding the key turns the x-ray on for this house")
	_ok(str(mgr.house_xray_state().get("house", "")) == pid, "...the conduit manager shows its runs through the walls")
	var over := 0
	for inst: Variant in runs:
		if ConduitManager.is_house_xray_overlay((inst as MeshInstance3D).material_overlay):
			over += 1
	_ok(over > 0, "...%d of %d runs carry the no-depth overlay" % [over, runs.size()])
	var ghost_n := 0
	if s0 != null:
		for gs in s0.mesh.get_surface_count():
			if s0.get_surface_override_material(gs) == xr.ghost_material():
				ghost_n += 1
	_ok(s0 != null and ghost_n >= 1 and xr.ghosted_count() >= 1, "...the storey's walls wear the ghost material (%d surfaces)" % ghost_n)
	_ok(not xr.is_processing() and not xr.is_physics_processing(), "...and the node still does not process")
	await _shot(vp, "03_xray_held")
	await _frames(tree, 30)
	_ok(xr.is_peeking(), "it stays on while the key is held")
	HarnessInput.action_key("xray_peek", false)
	await _frames(tree, 6)
	_ok(not xr.is_peeking() and mgr.house_xray_state().is_empty(), "releasing the key turns it all off")
	var over2 := 0
	for inst: Variant in runs:
		if (inst as MeshInstance3D).material_overlay != null:
			over2 += 1
	var ghost_left := 0
	if s0 != null:
		for gs2 in s0.mesh.get_surface_count():
			if s0.get_surface_override_material(gs2) != HouseInteriorBuilder.shared_material("glass" if str((s0.get_meta("surfaces", []) as Array)[gs2]) == "glass" else "opaque"):
				ghost_left += 1
	_ok(over2 == 0 and xr.ghosted_count() == 0 and ghost_left == 0 and (s0 == null or absf(s0.transparency - t0) < 0.001), "...the overlays and the ghosting are put back")
	_ok(not xr.is_processing(), "idle again: no processing")
	# Far from the house the key does nothing.
	player.global_position = Vector3(at.x + 60.0, gy + 1.0, at.y + 60.0)
	await _frames(tree, 10)
	HarnessInput.action_key("xray_peek", true)
	await _frames(tree, 6)
	_ok(not xr.is_peeking(), "60 m away the key does nothing")
	HarnessInput.action_key("xray_peek", false)
	await _frames(tree, 4)
	# Next to the house (outside, 2 m off the wall) it works.
	player.global_position = xf * Vector3(-7.0, 0.8, 0.0)
	await _frames(tree, 10)
	HarnessInput.action_key("xray_peek", true)
	await _frames(tree, 6)
	_ok(xr.is_peeking(), "two metres outside a wall counts as next to it")
	HarnessInput.action_key("xray_peek", false)
	await _frames(tree, 4)
	_ok(not xr.is_peeking(), "and it lets go again")
	mgr.set_global_visibility(true)

	# --- Tidy up.
	player.global_position = p0
	HouseServices.remove_all(main, pid)
	loader.call("delete_prop_by_id", bin_in)
	loader.call("delete_prop_by_id", bin_far)
	loader.call("delete_prop_by_id", pid)
	model.remove_item(tank_id)
	await _frames(tree, 10)
	_ok(HouseServices.group_of(model, pid).is_empty(), "deleting the house takes its services off the graph")
	print("homesystems: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
