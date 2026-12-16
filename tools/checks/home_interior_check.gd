extends RefCounted

## Walking into a house drawn in the Home designer (sandbox, REAL input):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_interior_check.gd -Label home_interior -Timeout 1200
## Also with -UserArgs @("--window-size=1280x720").
## A two-storey plan house with a U stair is placed; holding Forward walks the
## player in at the front door, then through the doorway in the partition, then
## up the U stair (the player's height rises by a storey). A second house with a
## spiral stair is climbed the same way. Inside, the house shelters
## (Shelter.probe), the player does not fall through for 10 s, and the designer's
## 3D tab shows the house. Shots outside, in each room, on the stair and on the
## upper floor, by day and at night. Removes what it placed.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("homeinterior %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _face(player: CharacterBody3D, at: Vector3, pitch: bool = true) -> void:
	var cam := player.get_viewport().get_camera_3d()
	var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
	var dir := at - eye
	player.rotation.y = atan2(-dir.x, -dir.z)
	if cam != null and pitch:
		cam.rotation.x = atan2(dir.y, Vector2(dir.x, dir.z).length())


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


func _house(shape: String) -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(4.9, 3.9), Vector2(0, 3.9)), 2.45, 0.9, {"type": "door"})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(0, 0), Vector2(0, 3.9)), 1.95, 0.9, {"type": "door", "swing": "l"})
	HousePlan.add_opening(plan, _wall_between(plan, Vector2(4.9, -3.9), Vector2(4.9, 0)), 2.0, 1.2, {"type": "window"})
	HousePlan.tag_room(plan, Vector2(-2.5, 0.0), "Living", "living")
	HousePlan.tag_room(plan, Vector2(2.5, -2.0), "Kitchen", "kitchen")
	HouseDoc.copy_up(doc, 0)
	var opts := {"shape": shape, "at": Vector2(-4.5, -3.0), "yaw_deg": 0.0, "turn": "right"}
	if shape == "spiral":
		opts = {"shape": "spiral", "at": Vector2(-3.4, -2.6), "turn": "right"}
	HouseDoc.add_stair(doc, 0, opts)
	return HouseDoc.normalize(doc)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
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
	var placed: Array = []
	var k := 0
	var taken: Array = []
	for shape in ["u", "spiral"]:
		var doc := _house(shape)
		var spec := HouseSync.apply_plan(BuildingPresets.cottage(), doc)
		var spot := _clear_spot(main, loader, p0, taken)
		_ok(spot != Vector2.INF, "%s: found open, level ground for a 14 x 12 m house" % shape)
		if spot == Vector2.INF:
			continue
		taken.append(spot)
		var hx := spot.x
		var hz := spot.y
		k += 1
		var t0 := Time.get_ticks_usec()
		var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
			{"record_extra": {"building_spec": spec, "collision_enabled": true}}, hx, hz, 0.0)
		print("homeinterior: placed %s house in %.0f ms" % [shape, float(Time.get_ticks_usec() - t0) / 1000.0])
		_ok(not pid.is_empty(), "%s: a house with a plan placed" % shape)
		if pid.is_empty():
			continue
		placed.append(pid)
		await _frames(tree, 30)
		await _one(main, tree, player, doc, str(shape), pid)
		loader.call("delete_prop_by_id", str(pid))
		placed.erase(pid)
		taken.clear()
		player.global_position = p0
		player.velocity = Vector3.ZERO
		await _frames(tree, 40)
	for pid in placed:
		loader.call("delete_prop_by_id", str(pid))
	player.global_position = p0
	player.velocity = Vector3.ZERO
	await _frames(tree, 10)
	await _designer_tab(main, tree, loader, p0)
	print("homeinterior: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


## An open, level spot near `p0` (nothing solid in the house's box, ground within
## 0.7 m over it): trees and placed props on this site stand in the way.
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
				if t.distance_to(c) < 22.0:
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


func _count(node: Node) -> Dictionary:
	var tris := 0
	var draws := 0
	var lights := 0
	for mi: Node in node.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or not m.is_visible_in_tree():
			continue
		for s in m.mesh.get_surface_count():
			draws += 1
			var arr := m.mesh.surface_get_arrays(s)
			var idx = arr[Mesh.ARRAY_INDEX]
			tris += (idx as PackedInt32Array).size() / 3 if idx != null and (idx as PackedInt32Array).size() > 0 \
				else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	lights = node.find_children("*", "OmniLight3D", true, false).size()
	return {"tris": tris, "draws": draws, "lights": lights}


## Walks the player along `pts` (world points), holding Forward, steering at a
## point about 0.9 m ahead. Returns the highest y reached.
func _walk_path(tree: SceneTree, player: CharacterBody3D, pts: Array, max_frames: int) -> float:
	var best := player.global_position.y
	var i := 0
	Input.action_press("move_forward")
	for _f in max_frames:
		await tree.physics_frame
		var pp := player.global_position
		best = maxf(best, pp.y)
		while i < pts.size() - 1 and Vector2(pp.x - (pts[i] as Vector3).x, pp.z - (pts[i] as Vector3).z).length() < 0.45:
			i += 1
		var tgt: Vector3 = pts[i]
		_face(player, Vector3(tgt.x, pp.y + 1.2, tgt.z), false)
		if i >= pts.size() - 1 and Vector2(pp.x - tgt.x, pp.z - tgt.z).length() < 0.5:
			break
	Input.action_release("move_forward")
	return best


func _one(main: Node, tree: SceneTree, player: CharacterBody3D, doc: Dictionary, shape: String, pid: String) -> void:
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	_ok(prop != null, "%s: the prop is in the world" % shape)
	if prop == null:
		return
	var o := prop.global_position
	var rec_ms := Time.get_ticks_usec()
	HouseInteriorBuilder.build_all(doc)
	print("homeinterior: %s interior builds in %.1f ms" % [shape, float(Time.get_ticks_usec() - rec_ms) / 1000.0])
	var cnt := _count(prop)
	print("homeinterior: %s house: %d triangles, %d draw calls, %d lights" % [shape, cnt["tris"], cnt["draws"], cnt["lights"]])
	_ok(prop.get_node_or_null("ModelRoot/Interior") != null or prop.find_child("Interior", true, false) != null, "%s: the interior is in the prop" % shape)
	_ok(int(cnt["lights"]) <= 8, "%s: no more than eight room lights" % shape)
	# Outside, facing the front door.
	var door := Vector3(o.x + 2.45, o.y, o.z + 3.9)
	for _try in 5:
		player.global_position = Vector3(door.x, door.y + 0.5, door.z + 4.0)
		player.velocity = Vector3.ZERO
		await _frames(tree, 6)
		if player.global_position.distance_to(Vector3(door.x, door.y, door.z + 4.0)) < 3.0:
			break
	for _w in 300:
		await tree.physics_frame
		if _w > 40 and player.is_on_floor():
			break
	await _frames(tree, 10)
	var ground_y := player.global_position.y
	_face(player, Vector3(door.x, ground_y + 1.2, door.z))
	await _frames(tree, 10)
	if shape == "u":
		await _shot(main, "%s_1_outside" % shape)
	# In at the front door: forward along -z.
	player.rotation.y = 0.0
	var inside := false
	Input.action_press("move_forward")
	for _i in 260:
		await tree.physics_frame
		var pp := player.global_position
		if pp.z < o.z + 2.4:
			inside = true
			break
	Input.action_release("move_forward")
	var pp := player.global_position
	_ok(inside and absf(pp.x - (o.x + 2.45)) < 1.0, "%s: Forward walks in at the front door (at %.2f, %.2f; abs %s, house %s, start y %.2f, floor %s)" % [shape, pp.x - o.x, pp.z - o.z, str(pp), str(o), ground_y, str(player.is_on_floor())])
	await _frames(tree, 10)
	var sp := Shelter.probe(prop, player.global_position + Vector3(0, 1.0, 0))
	_ok(float(sp["covered"]) > 0.5 and float(sp["enclosed"]) > 0.6, "%s: inside shelters (covered %.2f, enclosed %.2f)" % [shape, float(sp["covered"]), float(sp["enclosed"])])
	_face(player, Vector3(o.x - 3.0, ground_y + 1.5, o.z + 1.9))
	await _frames(tree, 10)
	await _shot(main, "%s_2_kitchen" % shape)
	if shape == "u":
		# F-057 Phase 0: from inside, a window is a hole with glass, not a solid
		# panel in WINDOW_COLOR. Stand in the kitchen facing the east window.
		player.global_position = Vector3(o.x + 2.2, o.y + 0.05, o.z - 1.9)
		player.velocity = Vector3.ZERO
		await _frames(tree, 10)
		_face(player, Vector3(o.x + 5.0, o.y + 1.5, o.z - 1.9))
		await _frames(tree, 10)
		await RenderingServer.frame_post_draw
		var img := main.get_viewport().get_texture().get_image()
		var want := BuildingBuilder.WINDOW_COLOR
		var hits := 0
		var box := Rect2i(Vector2i(img.get_width() * 3 / 8, img.get_height() * 3 / 8),
			Vector2i(img.get_width() / 4, img.get_height() / 4))
		for yy in range(box.position.y, box.end.y):
			for xx in range(box.position.x, box.end.x):
				var c := img.get_pixel(xx, yy)
				if absf(c.r - want.r) < 0.04 and absf(c.g - want.g) < 0.04 and absf(c.b - want.b) < 0.04:
					hits += 1
		_ok(hits == 0, "%s: no solid window panel seen from inside (%d pixels of WINDOW_COLOR)" % [shape, hits])
		await _shot(main, "%s_2b_window_inside" % shape)
	# Through the doorway in the partition (z = 1.95, from x 2.45 to -2.5): face west.
	player.global_position = Vector3(o.x + 2.5, o.y + 0.05, o.z + 1.95)
	player.velocity = Vector3.ZERO
	await _frames(tree, 10)
	player.rotation.y = PI * 0.5
	Input.action_press("move_forward")
	var through := false
	for _i in 300:
		await tree.physics_frame
		_face(player, Vector3(o.x - 3.0, o.y + 1.0, o.z + 1.95), false)
		if player.global_position.x < o.x - 1.2:
			through = true
			break
	Input.action_release("move_forward")
	var pq := player.global_position - o
	_ok(through, "%s: Forward walks through the doorway in the partition (at %s)" % [shape, str(pq.snapped(Vector3(0.01, 0.01, 0.01)))])
	_face(player, Vector3(o.x - 4.0, o.y + 1.5, o.z - 2.5))
	await _frames(tree, 10)
	await _shot(main, "%s_3_living" % shape)
	# Up the stair, following its walk path.
	var path: Array = HouseDoc.stair_path(doc, "s1")
	var pts: Array = []
	for p: Vector3 in path:
		pts.append(Vector3(o.x + p.x, o.y + p.y, o.z + p.z))
	var start: Vector3 = pts[0]
	player.global_position = Vector3(start.x, start.y + 0.1, start.z)
	player.velocity = Vector3.ZERO
	await _frames(tree, 10)
	var level := (path[path.size() - 1] as Vector3).y - (path[0] as Vector3).y
	await _shot(main, "%s_4_stair_foot" % shape)
	await _walk_path(tree, player, pts, 900)
	var gained := player.global_position.y - o.y
	_ok(gained > level - 0.35, "%s: Forward climbs the stair a storey (%.2f of %.2f m)" % [shape, gained, level])
	await _frames(tree, 20)
	await _shot(main, "%s_5_upstairs" % shape)
	# No fall through for 10 s up there.
	var y0 := player.global_position.y
	await _frames(tree, 600)
	_ok(absf(player.global_position.y - y0) < 0.3, "%s: standing upstairs for 10 s, no fall (%.2f -> %.2f)" % [shape, y0, player.global_position.y])
	_face(player, Vector3(o.x + 3.0, y0 + 1.5, o.z))
	await _frames(tree, 6)
	await _shot(main, "%s_6_upper_room" % shape)
	# Night.
	main.set("day_time", 22.0)
	await _frames(tree, 30)
	await _shot(main, "%s_7_night" % shape)
	main.set("day_time", 11.0)
	await _frames(tree, 10)


func _designer_tab(main: Node, tree: SceneTree, loader: Node, p0: Vector3) -> void:
	var vp := main.get_viewport()
	var doc := _house("u")
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), doc)
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, p0.x + 14.0, p0.z + 30.0, 0.0)
	await _frames(tree, 20)
	DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 25)
	var builder := loader.get("_building_builder_ui") as Control
	var fp := builder.find_child("floor_plan", true, false) as Button if builder != null else null
	_ok(fp != null, "the Building Builder offers Floor plan…")
	if fp != null:
		await HarnessInput.click(vp, HarnessInput.center_of(fp))
		await _frames(tree, 30)
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui := layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer != null else null
	_ok(ui != null and ui.is_open(), "the home designer is open")
	if ui != null and ui.is_open():
		var tab := ui.find_child("tab_3d", true, false) as Button
		_ok(tab != null, "it has a 3D tab")
		if tab != null:
			if ui.shell().is_folded():
				pass
			await HarnessInput.click(vp, HarnessInput.center_of(tab))
			await _frames(tree, 40)
			var st := ui.studio()
			_ok(st != null and st.visible and st.holder.get_child_count() > 0, "the 3D tab shows the house")
			if st != null:
				var c := _count(st.holder)
				print("homeinterior: designer 3D tab: %d triangles, %d draw calls" % [c["tris"], c["draws"]])
			await _shot(main, "designer_3d")
			var audit := UiAudit.run(vp)
			print("homeinterior: ui audit - %s" % UiAudit.summary_line(audit))
			_ok(int(audit.get("errors", 0)) == 0, "the modal audits clean on the 3D tab")
			var plan_tab := ui.find_child("tab_plan", true, false) as Button
			if plan_tab != null:
				await HarnessInput.click(vp, HarnessInput.center_of(plan_tab))
				await _frames(tree, 10)
				_ok(ui.canvas().visible, "the Plan tab brings the plan back")
		ui.close()
		await _frames(tree, 10)
	loader.call("delete_prop_by_id", str(pid))
