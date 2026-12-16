extends RefCounted

## F-057 Phase 2 on a REAL world (sandbox): roof pieces.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_roof_check.gd -Label house_roof -Timeout 1500
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
##   1. An L-shaped placed house with a plan: opened in the designer it is seeded
##      with two roof pieces (one undo step); REAL clicks on One ridge and Fit to
##      the wings; Ctrl+Z brings the pieces back; the Roof section says how many.
##   2. The built house has two gables (walls rise above the eave in two places),
##      no vertex above the highest ridge, the same walls as before the pieces.
##   3. A rectangular house is left alone (no pieces seeded, its roof as it was).
##   4. Moving an outline node of the L keeps the automatic pieces in step;
##      an edited piece (not `auto`) is never touched again.
##   5. Apply writes the pieces and the new height to the record; the placed node
##      is rebuilt with them. UiAudit on the 3D tab.
##   6. A T-shaped plan house too, opened through DesignerRegistry.open("building"):
##      the status says 2 pieces, Ctrl+Z gives one ridge, Ctrl+Y the pieces back, Apply.
##   7. On the built meshes: more roof vertices than the one-ridge build, roof_plane_at
##      (the query a placed house's roof answers through) within 1e-3 of
##      RoofPieces.height_at at ~50 points inside the outline, and a REAL held
##      move_forward walks the T in through its front door.
##   8. Shots of the L and the T from the north, east, south and west
##      (`<house>_<side>.png`); the roof's build ms and triangle count are printed
##      for both houses.
##   9. The street's merged building mesh (vertex count, material RIDs) is the
##      same before the test houses are placed and after they are removed.
## Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("houseroof %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _rect(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


func _spec_for(poly: PackedVector2Array, storeys: int = 1) -> Dictionary:
	var doc := HouseDoc.from_footprint(poly, storeys)
	var spec := BuildingPresets.cottage()
	spec["roof_shape"] = "gabled"
	spec["roof_pitch_deg"] = 30.0
	return HouseSync.apply_plan(spec, doc)


## Wall vertices above the eave, as plan points rounded to a metre: one entry
## per gable-triangle apex region.
func _gable_points(root: Node3D, eave_y: float) -> Dictionary:
	var out := {}
	var mi := root.get_node_or_null("Mesh") as MeshInstance3D
	if mi == null or mi.mesh == null:
		return out
	for v: Vector3 in mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
		if v.y > eave_y + 0.3:
			out["%d,%d" % [roundi(v.x), roundi(v.z)]] = v
	return out


func _top_of(root: Node3D) -> float:
	var top := -INF
	var mi := root.get_node_or_null("Mesh") as MeshInstance3D
	if mi == null or mi.mesh == null:
		return top
	for s in mi.mesh.get_surface_count():
		for v: Vector3 in mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
			top = maxf(top, v.y)
	return top


func _t_poly() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-6, -3), Vector2(6, -3), Vector2(6, 1), Vector2(2, 1),
		Vector2(2, 7), Vector2(-2, 7), Vector2(-2, 1), Vector2(-6, 1)])


## The T house's doc with a front door on the outer wall farthest to +z.
func _t_fixture() -> Dictionary:
	var doc := HouseDoc.from_footprint(_t_poly(), 1)
	var plan := HouseDoc.storey(doc, 0)
	var best := ""
	var best_z := -INF
	for wid in HousePlan.outer_walls(plan):
		var w: Dictionary = plan["walls"][str(wid)]
		var m := (HousePlan.pos(plan, str(w["a"])) + HousePlan.pos(plan, str(w["b"]))) * 0.5
		if m.y > best_z:
			best_z = m.y
			best = str(wid)
	var w2: Dictionary = plan["walls"][best]
	var len := HousePlan.pos(plan, str(w2["a"])).distance_to(HousePlan.pos(plan, str(w2["b"])))
	var door := HousePlan.add_opening(plan, best, len * 0.5, 0.9, {"type": "door"})
	var spec := BuildingPresets.cottage()
	spec["roof_shape"] = "gabled"
	spec["roof_pitch_deg"] = 30.0
	return {"doc": doc, "spec": HouseSync.apply_plan(spec, doc), "door": str(door)}


func _street_state(main: Node) -> Array:
	var street := main.find_child("BuildingMeshes", true, false) as MeshInstance3D
	var verts := 0
	var mesh_rid := RID()
	if street != null and street.mesh != null:
		mesh_rid = street.mesh.get_rid()
		for s in street.mesh.get_surface_count():
			verts += (street.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	# The mesh, not its materials: the roof and wall materials are re-pointed
	# whenever an aerial drape lands, which says nothing about a rebuild.
	return [verts, mesh_rid]


## {tris, verts, ms} of the roof surface of a one-node build of `spec`.
func _roof_build(spec: Dictionary) -> Dictionary:
	var elev := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var t := Time.get_ticks_usec()
	var mi := BuildingBuilder.build_single_building(BuildingFeatures.record_for(spec), spec, elev, 2, 400.0, 0.0)
	var ms := float(Time.get_ticks_usec() - t) / 1000.0
	if mi == null or mi.mesh == null:
		return {"tris": 0, "verts": 0, "ms": ms}
	# Surface 1 is the roof planes (0 walls; the facade and trim come after).
	var n := (mi.mesh.surface_get_arrays(1)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() if mi.mesh.get_surface_count() > 1 else 0
	mi.free()
	return {"tris": n / 3, "verts": n, "ms": ms}


## Max |roof_plane_at - RoofPieces.height_at| over a grid inside the outline.
func _roof_query_err(spec: Dictionary) -> Array:
	var params := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(spec), spec)
	var poly: PackedVector2Array = params["poly"]
	var roof: Dictionary = params["roof"]
	var pcs: Array = roof.get("pieces", [])
	if pcs.is_empty():
		return [INF, 0]
	var wall_m := float(roof["wall_m"])
	var m := RoofPieces.model(pcs, {-1: wall_m}, 0.0)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q in poly:
		lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
		hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	var worst := 0.0
	var n := 0
	var step := maxf((hi.x - lo.x), (hi.y - lo.y)) / 14.0
	var x := lo.x + step * 0.37
	while x < hi.x:
		var z := lo.y + step * 0.41
		while z < hi.y:
			var p := Vector2(x, z)
			if Geometry2D.is_point_in_polygon(p, poly) and RoofPieces.is_covered(m, p):
				var rp := BuildingBuilder.roof_plane_at(poly, roof, float(params["height_m"]), 0.0, p)
				worst = maxf(worst, absf(float(rp.get("y", NAN)) - RoofPieces.height_at(m, p)))
				n += 1
			z += step
		x += step
	return [worst, n]


## One shot a side: N (-z), E (+x), S (+z), W (-x).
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


## The wing pieces of a list: the cottage fixture's porch is migrated onto the plan on
## opening (F-057 phase 4) and brings its own derived roof piece (kind porch), which is
## not a wing. The checks count wings; the porch piece is asserted on its own.
func _wing_list(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for p: Variant in v:
			if not (p is Dictionary and str((p as Dictionary).get("kind", "main")) == "porch"):
				out.append(p)
	return out


func _wings(ui: HomeDesignerModal) -> Array:
	return _wing_list(ui.spec().get("roof_pieces", []))


func _face(player: CharacterBody3D, at: Vector3) -> void:
	var cam := player.get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
	var dir := at - eye
	player.rotation.y = atan2(-dir.x, -dir.z)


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
	var street0 := _street_state(main)

	# --- 1. an L house, opened in the designer
	var from := Vector2(p0.x, p0.z)
	var spot := HouseCheckSpot.free_spot(main, from, 10.0)
	var lspec := _spec_for(_l_poly(), 1)
	var lpid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": lspec, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	placed.append(lpid)
	await _frames(tree, 30)
	_ok(not lpid.is_empty(), "an L-shaped house with a plan placed")
	var prop0 := PlacedPropRuntime.find_by_prop_id(main, lpid)
	var root0 := HouseView.find_root(prop0)
	var eave := float(lspec["wall_top_m"])
	var one_ridge_top := _top_of(root0) if root0 != null else NAN
	var ui := HomeDesignerModal.open_for(tree, {"prop_id": lpid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui != null and ui.is_open(), "the designer opens on it")
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var pcs: Array = _wings(ui)
	var porch_pieces := 0
	for pp: Dictionary in ui.spec().get("roof_pieces", []):
		if str(pp.get("kind", "")) == "porch":
			porch_pieces += 1
	_ok(porch_pieces == 1, "the fixture's migrated porch has its own roof piece (%d)" % porch_pieces)
	_ok(pcs.size() == 2 and RoofPieces.all_auto(pcs), "opening the L seeds two automatic roof pieces (%d)" % pcs.size())
	var tab := ui.find_child("tab_3d", true, false) as Button
	await HarnessInput.click(vp, HarnessInput.center_of(tab))
	await _frames(tree, 40)
	var info := ui.find_child("roof_pieces_info", true, false) as Label
	_ok(info != null and info.text.contains("2 pieces"), "the Roof section says so (%s)" % (info.text if info != null else "-"))
	await _shot(vp, "01_designer_l_two_gables")
	var issues := RoofPieces.check(_wings(ui), _l_poly())
	_ok(issues.is_empty(), "the pieces cover the L (no roof problem)")

	var one := HarnessInput.find_button_revealing(ui, "One ridge")
	_ok(one != null, "a One ridge button")
	if one != null:
		# The fold opens on the next layout: settle before aiming the click.
		await _frames(tree, 6)
		await HarnessInput.click(vp, HarnessInput.center_of(one))
		await _frames(tree, 30)
		_ok((_wings(ui) as Array).is_empty() and str(ui.spec().get("roof_fit", "")) == "one",
			"One ridge takes the pieces away")
		await _shot(vp, "02_designer_l_one_ridge")
		ui.undo()
		await _frames(tree, 20)
		_ok((_wings(ui) as Array).size() == 2, "Ctrl+Z brings the two pieces back")
		var one2 := HarnessInput.find_button_revealing(ui, "One ridge")
		await _frames(tree, 6)
		await HarnessInput.click(vp, HarnessInput.center_of(one2))
		await _frames(tree, 20)
		var fit := HarnessInput.find_button_revealing(ui, "Fit to the wings")
		await _frames(tree, 6)
		await HarnessInput.click(vp, HarnessInput.center_of(fit))
		await _frames(tree, 30)
		_ok((_wings(ui) as Array).size() == 2, "Fit to the wings lays them out again")

	# --- 4. the outline moves, the pieces follow; an edited piece is left alone
	# The main wing's east end: every outline corner at the largest x. The plan
	# may be recentred on its own middle, so the L's corners are not at (6, -3).
	var plan := HouseDoc.storey(ui.doc(), 0)
	var ends: Array = []
	var max_x := -INF
	for nid: String in HousePlan.outer_nodes(plan):
		max_x = maxf(max_x, HousePlan.pos(plan, nid).x)
	for nid: String in HousePlan.outer_nodes(plan):
		var q := HousePlan.pos(plan, nid)
		if q.x > max_x - 0.05:
			ends.append(q)
	print("houseroof: east end corners %s" % str(ends))
	var moved := ends.size() == 2
	for q: Vector2 in ends:
		moved = HouseDoc.move_outer_node(ui.doc(), 0, q, q + Vector2(2.0, 0.0)) and moved
	_ok(moved, "the main wing's east end moved 2 m (%d corners)" % ends.size())
	ui.call("_all_changed")
	await _frames(tree, 20)
	var after: Array = _wings(ui)
	var main_b := 0.0
	for p: Dictionary in after:
		main_b = maxf(main_b, maxf(float(p["a"][0]), float(p["b"][0])))
	_ok(after.size() == 2 and main_b > max_x + 1.0, "the automatic pieces follow the outline (%d pieces)" % after.size())
	var edited: Array = (ui.spec()["roof_pieces"] as Array).duplicate(true)
	edited[0]["auto"] = false
	edited[0]["pitch"] = [45.0, 45.0]
	ui.spec()["roof_pieces"] = edited
	ui.call("_roof_follow", true)
	_ok(float(ui.spec()["roof_pieces"][0]["pitch"][0]) == 45.0, "an edited piece is never reseeded")

	# --- 5. Apply
	var rec := ui.apply()
	await _frames(tree, 40)
	var saved: Dictionary = PlacedPropService.get_prop_record(main, lpid)
	var bs: Dictionary = saved.get("building_spec", {})
	_ok(bs.get("roof_pieces") is Array and _wing_list(bs["roof_pieces"]).size() == 2, "Apply writes the pieces to the record")
	var prop1 := PlacedPropRuntime.find_by_prop_id(main, lpid)
	var root1 := HouseView.find_root(prop1)
	_ok(root1 != null, "the placed house is rebuilt")
	if root1 != null:
		var top := _top_of(root1)
		var want := float(bs["wall_top_m"]) + RoofPieces.max_rise(bs["roof_pieces"])
		_ok(absf(top - want) < 0.05 + float(bs.get("overhang_m", 0.0)) * 0.0, "no vertex above the highest ridge (%.2f vs %.2f)" % [top, want])
		_ok(absf(float(bs["height_m"]) - want) < 0.02, "the record's height is the wall top plus the highest ridge")
		# 2. two gables: wall vertices above the eave in two separate places
		var g := _gable_points(root1, float(bs["wall_top_m"]))
		var groups := {}
		for k: String in g:
			var v: Vector3 = g[k]
			groups["%d,%d" % [roundi(v.x / 6.0), roundi(v.z / 6.0)]] = true
		_ok(groups.size() >= 2, "walls rise above the eave in at least two places (%d)" % groups.size())
	print("houseroof: one-ridge top %.2f m, L top with pieces %.2f m, eave %.2f m" % [one_ridge_top,
		_top_of(root1) if root1 != null else NAN, eave])
	var audit := UiAudit.run(vp)
	print("houseroof: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0 if audit is Dictionary else true, "UiAudit: no errors")
	ui.close()
	await _frames(tree, 10)

	# --- 3. a rectangle is left alone
	var spot2 := HouseCheckSpot.free_spot(main, spot + Vector2(40.0, 0.0), 10.0)
	var rspec := _spec_for(_rect(10.0, 7.0), 1)
	var rpid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": rspec, "collision_enabled": true}}, spot2.x, spot2.y, 0.0)
	placed.append(rpid)
	await _frames(tree, 30)
	var ui2 := HomeDesignerModal.open_for(tree, {"prop_id": rpid, "loader": loader})
	await _frames(tree, 30)
	_ok(ui2 != null and ui2.is_open() and (_wings(ui2) as Array).is_empty(),
		"a rectangle is not given roof pieces")
	var ru := HouseView.find_root(PlacedPropRuntime.find_by_prop_id(main, rpid))
	_ok(ru != null, "and still builds")
	ui2.close()
	await _frames(tree, 10)

	# --- 6. a T-shaped house through the registry
	var tfx := _t_fixture()
	var tspec: Dictionary = tfx["spec"]
	var spot3 := HouseCheckSpot.free_spot(main, spot + Vector2(-40.0, 0.0), 10.0)
	var tpid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": tspec, "collision_enabled": true}}, spot3.x, spot3.y, 0.0)
	placed.append(tpid)
	await _frames(tree, 30)
	_ok(not tpid.is_empty(), "a T-shaped house with a plan placed")
	var err := DesignerRegistry.open("building", tree, {"prop_id": tpid, "loader": loader})
	await _frames(tree, 30)
	var ui3 := main.find_child("HomeDesignerModal", true, false) as HomeDesignerModal
	_ok(err == "" and ui3 != null and ui3.is_open(), "DesignerRegistry.open opens the house designer on it (%s)" % err)
	var t_pieces := 0
	if ui3 != null and ui3.is_open():
		t_pieces = (_wings(ui3) as Array).size()
		_ok(t_pieces == 2, "the T is seeded with two roof pieces (%d)" % t_pieces)
		_ok(ui3.status_text().contains("2 pieces"), "the status says 2 pieces (%s)" % ui3.status_text())
		ui3.undo()
		await _frames(tree, 10)
		_ok((_wings(ui3) as Array).is_empty(), "Ctrl+Z gives one ridge")
		ui3.redo()
		await _frames(tree, 10)
		_ok((_wings(ui3) as Array).size() == 2, "Ctrl+Y gives the pieces back")
		ui3.apply()
		await _frames(tree, 40)
		ui3.close()
		await _frames(tree, 10)
	var tsaved: Dictionary = PlacedPropService.get_prop_record(main, tpid).get("building_spec", {})
	_ok(tsaved.get("roof_pieces") is Array and _wing_list(tsaved["roof_pieces"]).size() == 2, "Apply wrote the T's pieces")

	# --- 7. the built meshes
	var lrec: Dictionary = PlacedPropService.get_prop_record(main, lpid).get("building_spec", {})
	for pair: Array in [["L", lrec], ["T", tsaved]]:
		var sp: Dictionary = pair[1]
		var bare := sp.duplicate(true)
		bare.erase("roof_pieces")
		var with := _roof_build(sp)
		var without := _roof_build(bare)
		print("houseroof: %s roof: %d triangles, %.2f ms build with pieces (one ridge: %d triangles, %.2f ms)" % [
			pair[0], int(with["tris"]), float(with["ms"]), int(without["tris"]), float(without["ms"])])
		_ok(int(with["verts"]) > int(without["verts"]), "%s: more roof vertices than the one-ridge build (%d vs %d)" % [
			pair[0], int(with["verts"]), int(without["verts"])])
		var q := _roof_query_err(sp)
		_ok(int(q[1]) >= 30 and float(q[0]) < 1e-3, "%s: roof_plane_at equals RoofPieces.height_at at %d points (worst %f)" % [
			pair[0], int(q[1]), float(q[0])])

	# walk in at the T's front door with a held move_forward
	var trec := (loader.get("_placed_prop_layer") as PlacedPropLayer).find_by_id(tpid)
	var tprop := PlacedPropRuntime.find_by_prop_id(main, tpid)
	var troot := HouseView.find_root(tprop)
	_ok(tprop != null and troot != null, "the T house is in the world")
	if tprop != null and troot != null:
		var tplan := HouseDoc.storey(tfx["doc"], 0)
		var did := str(tfx["door"])
		var dpos := HousePlan.opening_pos(tplan, did)
		var wid := str((tplan["openings"][did] as Dictionary)["wall"])
		var wa := HousePlan.pos(tplan, str(tplan["walls"][wid]["a"]))
		var wb := HousePlan.pos(tplan, str(tplan["walls"][wid]["b"]))
		var dn := (wb - wa).normalized().rotated(PI * 0.5)
		var loop := BuildingFeatures.footprint_of(tsaved)
		if Geometry2D.is_point_in_polygon(dpos + dn * 0.3, loop):
			dn = -dn
		var yaw := deg_to_rad(float(trec.get("yaw", 0.0)))
		var c3 := Vector2(float(trec["x"]), float(trec["z"]))
		var out_w := c3 + (dpos + dn * 3.0).rotated(-yaw)
		var in_w := c3 + (dpos - dn * 1.8).rotated(-yaw)
		var g2 := float(loader.call("_ground_height_at", out_w.x, out_w.y))
		player.global_position = Vector3(out_w.x, g2 + 0.6, out_w.y)
		player.velocity = Vector3.ZERO
		for _w in 200:
			await tree.physics_frame
			if _w > 30 and player.is_on_floor():
				break
		_face(player, Vector3(in_w.x, player.global_position.y + 1.2, in_w.y))
		var walked := false
		Input.action_press("move_forward")
		for _i in 400:
			await tree.physics_frame
			var pp := player.global_position
			_face(player, Vector3(in_w.x, pp.y + 1.2, in_w.y))
			if Vector2(pp.x, pp.z).distance_to(in_w) < 0.5:
				walked = true
				break
		Input.action_release("move_forward")
		var pe := player.global_position
		var local_p := (Vector2(pe.x, pe.z) - c3).rotated(yaw)
		_ok(walked and Geometry2D.is_point_in_polygon(local_p, loop), "a held Forward walks in through the T's front door (%s)" % str(walked))
		await _shot(vp, "t_inside")
		player.global_position = p0
		player.velocity = Vector3.ZERO

	# --- 8. four sides of each
	if root1 != null:
		await _four_sides(main, vp, loader, tree, root1, "l_house")
	if troot != null:
		await _four_sides(main, vp, loader, tree, troot, "t_house")

	# The houses were placed, seeded, applied and rebuilt: the street's own mesh
	# must be the same object (pieces never reach the merged mesh).
	var street_mid := _street_state(main)
	_ok(street0[1] == street_mid[1] and int(street0[0]) == int(street_mid[0]),
		"placing and applying the pieced houses leaves the street mesh alone (%d vertices)" % int(street_mid[0]))
	for pid: String in placed:
		if loader.has_method("delete_prop_by_id"):
			loader.call("delete_prop_by_id", pid)
	await _frames(tree, 20)
	# --- 9. the street's merged mesh is as it was
	var street1 := _street_state(main)
	# Deleting a placed prop re-attaches the street (for replaced OSM houses),
	# so after it only the street's contents are compared.
	_ok(int(street0[0]) == int(street1[0]),
		"after the test houses are removed the street has its %d vertices" % int(street0[0]))
	RenderStylePrefs.set_style(style0)
	player.global_position = p0
	player.velocity = Vector3.ZERO
	if toasts != null:
		toasts.set("visible", true)
	print("houseroof: %d failure(s) (spec %s)" % [_fails.size(), str(rec.get("height_m", ""))])
	return {"ok": _fails.is_empty(), "fails": _fails}
