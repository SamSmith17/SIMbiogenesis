extends RefCounted

## F-057 Phase 7 LOOK sheet on a real world (sandbox): one L-shaped house with roof
## pieces, a dormer, a porch, a raised deck with a stair and rails, and a pergola, on
## clear ground. It shoots the whole house from four corners and close-ups of the
## eave, ridge, valley, porch ceiling, deck, deck underside, stair and pergola, then
## the designer's roof plan and 3D handles, and logs GPU ms with the house shown and
## hidden (outside, and first person on the deck).
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/house_look7_check.gd -Label house_look7 -Timeout 1800
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
## Env: HL7_TAG=<prefix for the shot names>, HL7_UI=0 skips the designer shots,
## HL7_GPU=0 skips the GPU samples. Removes what it placed.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

var _fails: Array = []
var _dir := ""
var _tag := ""


func _ok(cond: bool, what: String) -> void:
	print("houselook7 %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s%s.png" % [_dir, _tag, name])


static func l_poly() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-6, -3), Vector2(6, -3), Vector2(6, 1),
		Vector2(-2, 1), Vector2(-2, 6), Vector2(-6, 6)])


## The wall of `plan` whose middle is nearest `at`.
static func _wall_near(plan: Dictionary, at: Vector2) -> String:
	var best := ""
	var bd := INF
	for wid: String in plan["walls"]:
		var wa := HousePlan.pos(plan, str(plan["walls"][wid]["a"]))
		var wb := HousePlan.pos(plan, str(plan["walls"][wid]["b"]))
		var d := ((wa + wb) * 0.5).distance_to(at)
		if d < bd:
			bd = d
			best = wid
	return best


## The look house: an L with two gables, a dormer, a porch on the front (north),
## a deck 0.9 m up in the L's south-west with a stair, a pergola in the yard.
static func look_spec() -> Dictionary:
	var doc := HouseDoc.from_footprint(l_poly(), 1)
	var plan := HouseDoc.storey(doc, 0)
	var north := _wall_near(plan, Vector2(0, -3))
	var south_w := _wall_near(plan, Vector2(-4, 6))
	var east_in := _wall_near(plan, Vector2(2, 1))
	var east := _wall_near(plan, Vector2(6, -1))
	var west := _wall_near(plan, Vector2(-6, 1.5))
	HousePlan.add_opening(plan, north, HousePlan.wall_len(plan, north) * 0.5, 0.9, {"type": "door"})
	HousePlan.add_opening(plan, north, 2.2, 1.2, {"type": "window"})
	HousePlan.add_opening(plan, north, HousePlan.wall_len(plan, north) - 2.2, 1.2, {"type": "window"})
	HousePlan.add_opening(plan, south_w, HousePlan.wall_len(plan, south_w) * 0.5, 0.9, {"type": "door"})
	HousePlan.add_opening(plan, east_in, HousePlan.wall_len(plan, east_in) * 0.5, 1.4, {"type": "window"})
	HousePlan.add_opening(plan, east, HousePlan.wall_len(plan, east) * 0.5, 1.2, {"type": "window"})
	HousePlan.add_opening(plan, west, HousePlan.wall_len(plan, west) * 0.35, 1.2, {"type": "window"})
	var spec := BuildingPresets.cottage()
	spec["elements"] = []
	spec["roof_shape"] = "gabled"
	spec["skirt_m"] = 0.9
	spec["chimney"] = true
	spec = HouseSync.apply_plan(spec, doc)
	var pieces := HouseSync.auto_pieces(spec, doc)
	if pieces.size() >= 2:
		spec["roof_pieces"] = pieces
		var top := HouseDoc.wall_top_m(doc)
		for at: Vector2 in [Vector2(3.6, -1.9), Vector2(3.6, -2.2), Vector2(3.6, 0.0), Vector2(-4.0, 3.5)]:
			var res := HouseRoofEdit.add_dormer(pieces, at, {"wall_top": top})
			if bool(res["ok"]):
				spec["roof_pieces"] = res["pieces"]
				break
			print("houselook7 dormer at %s refused: %s" % [str(at), str(res["error"])])
	# outside: a porch at the front door, a deck off the wing's south door, a pergola
	HouseOutdoor.add(doc, "porch", PackedVector2Array([Vector2(-2.2, -5.2), Vector2(2.2, -5.2),
		Vector2(2.2, -3.0), Vector2(-2.2, -3.0)]), {})
	var did := HouseOutdoor.add(doc, "deck", PackedVector2Array([Vector2(-6.0, 6.0), Vector2(-2.0, 6.0),
		Vector2(-2.0, 9.2), Vector2(-6.0, 9.2)]), {})
	var deck := HouseOutdoor.find(doc, did)
	for i in HouseOutdoor.edge_count(deck):
		if not HouseOutdoor.touches_house(doc, deck, i) and (HouseOutdoor.edge_frame(deck, i)["out"] as Vector2).y > 0.9:
			HouseOutdoor.add_stair(doc, did, i)
	HouseOutdoor.add(doc, "pergola", PackedVector2Array([Vector2(0.2, 3.0), Vector2(4.6, 3.0),
		Vector2(4.6, 6.6), Vector2(0.2, 6.6)]), {"shade": "cloth"})
	return HouseSync.apply_plan(spec, doc)


func _gpu(tree: SceneTree, rid: RID, ms: int = 1500) -> float:
	var gpu: Array = []
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		await tree.process_frame
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	gpu.sort()
	return float(gpu[gpu.size() / 2]) if not gpu.is_empty() else 0.0


## GPU ms with the house shown and hidden, alternated `rounds` times; prints the medians.
func _gpu_pair(tree: SceneTree, vp: Viewport, prop: Node3D, what: String, rounds: int = 4) -> void:
	var rid := vp.get_viewport_rid()
	var on: Array = []
	var off: Array = []
	for _r in rounds:
		prop.visible = true
		await _frames(tree, 20)
		on.append(await _gpu(tree, rid))
		prop.visible = false
		await _frames(tree, 20)
		off.append(await _gpu(tree, rid))
	prop.visible = true
	on.sort()
	off.sort()
	var a := float(on[on.size() / 2])
	var b := float(off[off.size() / 2])
	print("houselook7 gpu %s: house on %.2f ms, off %.2f ms, cost %+.2f ms (%s)" % [what, a, b, a - b,
		str(vp.get_visible_rect().size)])


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	_tag = OS.get_environment("HL7_TAG")
	DirAccess.make_dir_recursive_absolute(_dir)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	main.set("day_time", 14.5)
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
	var spot := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z), 13.0)
	var spec := look_spec()
	var n_pieces := (spec.get("roof_pieces", []) as Array).size()
	_ok(n_pieces >= 3, "the look house has two wings and a porch roof (%d pieces)" % n_pieces)
	var t0 := Time.get_ticks_usec()
	var probe := BuildingBuilder.build_node(spec)
	var build_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var surf_line := ""
	var tris := 0
	for c: Node in probe.get_children():
		if c is MeshInstance3D and (c as MeshInstance3D).mesh != null:
			var mm := (c as MeshInstance3D).mesh
			surf_line += " %s=%d" % [c.name, mm.get_surface_count()]
			for s in mm.get_surface_count():
				tris += (mm.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	print("houselook7 build: %.1f ms cold, %d triangles, surfaces%s" % [build_ms, tris, surf_line])
	probe.free()
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, spot.x, spot.y, 0.0)
	await _frames(tree, 40)
	_ok(not pid.is_empty(), "the look house placed")
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid) as Node3D
	var root := HouseView.find_root(prop) as Node3D
	_ok(root != null, "its built root is there")
	if root == null:
		return {"ok": false, "fails": _fails}
	var xf := root.global_transform

	var focus: Node = player.get_node_or_null("InteractionFocus")
	if focus != null:
		focus.set_process(false)
		focus.set_physics_process(false)
		if focus.has_method("clear_focus"):
			focus.call("clear_focus")
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", true)
	var cam := Camera3D.new()
	cam.fov = 50.0
	cam.far = 800.0
	cam.near = 0.05
	(main as Node3D).add_child(cam)
	cam.make_current()
	# [name, eye (house-local), look-at (house-local), fov]
	var views := [
		["01_ne", Vector3(15, 8, -15), Vector3(0, 2.2, 0), 50.0],
		["02_nw", Vector3(-15, 8, -14), Vector3(0, 2.2, 0), 50.0],
		["03_sw", Vector3(-15, 8, 17), Vector3(-1, 2.0, 2), 50.0],
		["04_se", Vector3(15, 8, 16), Vector3(0, 2.0, 2), 50.0],
		["05_top", Vector3(1.5, 22, 4.0), Vector3(0, 3.0, 1.0), 50.0],
		["06_eave_corner", Vector3(9.8, 3.6, -6.8), Vector3(5.8, 2.9, -3.0), 40.0],
		["07_eave_under", Vector3(7.6, 0.6, -5.2), Vector3(4.6, 3.1, -3.1), 55.0],
		["21_downspout", Vector3(9.5, 1.2, -7.5), Vector3(6.0, 1.4, -3.2), 45.0],
		["22_ridge_close", Vector3(1.5, 6.4, 4.0), Vector3(-0.5, 4.4, -1.0), 35.0],
		["08_ridge_valley", Vector3(2.5, 8.5, 6.5), Vector3(-3.0, 4.6, 0.0), 45.0],
		["09_valley_close", Vector3(0.6, 6.2, 4.2), Vector3(-2.6, 4.2, 0.4), 40.0],
		["10_dormer", Vector3(4.5, 6.0, -7.5), Vector3(2.5, 4.3, -1.5), 40.0],
		["11_porch_front", Vector3(0.0, 1.4, -10.0), Vector3(0, 1.8, -3.0), 45.0],
		["12_porch_ceiling", Vector3(1.4, 0.5, -4.9), Vector3(-0.6, 2.6, -3.6), 65.0],
		["13_deck_eye", Vector3(-9.5, 1.6, 11.5), Vector3(-4.0, 0.6, 7.4), 45.0],
		["14_deck_on", Vector3(-2.6, 1.7, 8.8), Vector3(-5.4, 0.6, 6.6), 60.0],
		["15_deck_under", Vector3(-7.6, -0.25, 10.4), Vector3(-4.0, 0.8, 7.4), 60.0],
		["16_deck_stair", Vector3(-1.6, 0.5, 11.6), Vector3(-4.0, 0.0, 9.6), 45.0],
		["17_rail_close", Vector3(-7.4, 1.3, 8.0), Vector3(-6.0, 0.5, 7.4), 40.0],
		["18_pergola", Vector3(8.2, 2.0, 9.8), Vector3(2.4, 1.8, 4.8), 45.0],
		["19_pergola_under", Vector3(2.4, 0.9, 6.0), Vector3(2.4, 2.6, 4.2), 65.0],
		["20_gable_end", Vector3(-11.5, 3.0, 1.5), Vector3(-6.0, 3.4, 1.5), 45.0],
	]
	# the HUD off for the pictures of the house
	var hidden_layers: Array = []
	for c in main.get_children():
		if c is CanvasLayer and (c as CanvasLayer).visible:
			(c as CanvasLayer).visible = false
			hidden_layers.append(c)
	for v: Array in views:
		cam.fov = float(v[3])
		cam.global_position = xf * (v[1] as Vector3)
		cam.look_at(xf * (v[2] as Vector3), Vector3.UP)
		await _frames(tree, 24)
		await _shot(vp, str(v[0]))

	if OS.get_environment("HL7_GPU") != "0":
		RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
		cam.fov = 50.0
		cam.global_position = xf * Vector3(15, 8, -15)
		cam.look_at(xf * Vector3(0, 2.2, 0), Vector3.UP)
		await _gpu_pair(tree, vp, prop, "outside, walls up")
		cam.fov = 75.0
		cam.global_position = xf * Vector3(-3.0, 1.7, 8.6)
		cam.look_at(xf * Vector3(-4.6, 1.5, 5.0), Vector3.UP)
		await _gpu_pair(tree, vp, prop, "first person on the deck")

	for c: CanvasLayer in hidden_layers:
		c.visible = true
	cam.clear_current()
	cam.queue_free()
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", false)
	if focus != null:
		focus.set_process(true)
		focus.set_physics_process(true)

	# --- the designer: the roof plan and the 3D handles
	if OS.get_environment("HL7_UI") != "0":
		var ui := HomeDesignerModal.open_for(tree, {"prop_id": pid, "loader": loader})
		await _frames(tree, 40)
		_ok(ui != null and ui.is_open(), "the designer opens on the look house")
		if ui != null and ui.is_open():
			var shell := ui.shell()
			if shell.is_folded():
				shell.show_left_popup()
				await _frames(tree, 6)
			await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button("roof")))
			if shell.is_folded():
				shell.hide_left_popup()
			await _frames(tree, 20)
			await _shot(vp, "30_roof_plan")
			var cv := ui.canvas()
			var pcs: Array = ui.spec().get("roof_pieces", [])
			if not pcs.is_empty():
				var p: Dictionary = pcs[0]
				var mid := (Vector2(p["a"][0], p["a"][1]) + Vector2(p["b"][0], p["b"][1])) * 0.5
				await HarnessInput.click(vp, cv.get_global_transform() * cv.to_screen(mid + Vector2(0, 1.2)))
				await _frames(tree, 16)
				await _shot(vp, "31_roof_plan_selected")
			var tab := ui.find_child("tab_3d", true, false) as Button
			if tab != null:
				await HarnessInput.click(vp, HarnessInput.center_of(tab))
				await _frames(tree, 50)
				await _shot(vp, "32_3d")
				# what stands at the studio's top right corner
				var st := ui.find_child("house_3d", true, false) as Control
				if st != null:
					var probe_at := st.get_global_rect().position + Vector2(st.get_global_rect().size.x - 50.0, 22.0)
					var stack: Array = [ui]
					while not stack.is_empty():
						var nd: Node = stack.pop_back()
						if nd is Control and (nd as Control).is_visible_in_tree() and (nd as Control).get_global_rect().has_point(probe_at) \
								and (nd as Control).get_global_rect().size.x < 300.0:
							print("houselook7 corner: %s %s %s" % [nd.get_path(), nd.get_class(), str((nd as Control).get_global_rect())])
						for ch in nd.get_children():
							stack.append(ch)
				for o: Dictionary in HouseOutdoor.list(ui.doc()):
					if str(o["kind"]) == "deck":
						ui.select({"kind": "outdoor", "id": str(o["id"]), "storey": 0})
				await _frames(tree, 20)
				await _shot(vp, "33_3d_deck_handles")
				if not pcs.is_empty():
					ui.select({"kind": "roof", "id": str((pcs[0] as Dictionary)["id"]), "storey": 0})
					await _frames(tree, 20)
					await _shot(vp, "34_3d_roof_handles")
				print("houselook7: ui audit - %s" % UiAudit.summary_line(UiAudit.run(vp)))
			ui.close()
			await _frames(tree, 10)

	if loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", pid)
	await _frames(tree, 10)
	RenderStylePrefs.set_style(style0)
	player.global_position = p0
	return {"ok": _fails.is_empty(), "fails": _fails}
