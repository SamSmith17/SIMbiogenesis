extends RefCounted

## Walking into a house's furniture does not climb it, and no step ends with the
## head in a ceiling (sandbox, the Forward action held):
##   tools\harness.ps1 -World <a world with a furnished house> -RunScript res://tools/checks/furniture_climb_check.gd -Label furniture_climb -Timeout 500
## Every counter, table and tall piece on the ground floor is walked into from its
## clearest side for a second; then a step onto a crate under a low slab,
## and one onto the same crate in the open, which must still work.

var _fails := 0
var _main: Node
var _p: CharacterBody3D
var _tree: SceneTree


func _ok(c: bool, what: String) -> void:
	print("furnclimb %s: %s" % ["PASS" if c else "FAIL", what])
	if not c:
		_fails += 1


## Holds Forward from `feet` toward `at`; the highest the feet got, over the start.
func _walk(feet: Vector3, at: Vector3, ticks: int = 60) -> float:
	_p.velocity = Vector3.ZERO
	_p.global_position = feet
	var d := at - feet
	_p.rotation.y = atan2(-d.x, -d.z)
	for _i in 6:
		await _tree.physics_frame
	var y0 := _p.global_position.y
	var top := y0
	Input.action_press("move_forward")
	for _i in ticks:
		await _tree.physics_frame
		top = maxf(top, _p.global_position.y)
	Input.action_release("move_forward")
	for _i in 4:
		await _tree.physics_frame
	return top - y0


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	_p = main.get_node("Player") as CharacterBody3D
	var saved := _p.global_position
	main.set("time_scale", 0.0)
	print("furnclimb: the body fits where it was saved: %s" % str(_p.call("_body_fits", saved)))
	if bool(_p.get("is_fpv_drone_mode")):
		_p.call("toggle_remote_drone_view")
	for _i in 20:
		await _tree.process_frame
	if not bool(_p.call("_body_fits", saved)):
		await _walk(saved, saved + Vector3(0, 0, -1), 90)
		_ok(bool(_p.call("_body_fits", _p.global_position)), "a body saved inside a ceiling gets free by walking (%.2f m away)" % _p.global_position.distance_to(saved))
	var hid := ""
	var items: Array = []
	for r: Dictionary in (main.get_node("TerrainLoader").call("placed_prop_records") as Array):
		if str(r.get("model_id", "")) != "parametric_building":
			continue
		var its := HouseSpaces.items(main, str(r["id"]), HouseSpaces.house_doc(main, str(r["id"])))
		if its.size() > items.size():
			items = its
			hid = str(r["id"])
	_ok(not items.is_empty(), "a furnished house (%d pieces)" % items.size())
	if items.is_empty():
		return {"ok": false}
	var doc := HouseSpaces.house_doc(main, hid)
	var xf := HouseSpaces.house_frame(main, PlacedPropService.get_prop_record(main, hid))
	var fy := HouseDoc.storey_y(doc, 0)
	var walked := 0
	var climbed := 0
	var could := 0
	for it: Dictionary in items:
		var h := HousePick3D.item_height(it)
		if int(it["storey"]) != 0 or h < 0.55 or bool(it.get("wall", false)) \
				or HomeFurniture.hang_of(str(it.get("furniture_kind", ""))) > 0.0:
			continue
		var c: Vector2 = it["centre"]
		var from := Vector3.INF
		for k in 8:
			var q := c + Vector2.from_angle(TAU * float(k) / 8.0) * ((it["size"] as Vector2).length() * 0.5 + 0.55)
			var f := xf * Vector3(q.x, fy + 0.06, q.y)
			if HouseRooms.room_at(doc, 0, q).is_empty() or not bool(_p.call("_body_fits", f)):
				continue
			var ray := PhysicsRayQueryParameters3D.create(f + Vector3.UP * 0.2, f - Vector3.UP * 0.3)
			ray.exclude = [_p.get_rid()]
			if not _tree.root.world_3d.direct_space_state.intersect_ray(ray).is_empty():
				from = f
				break
		if from == Vector3.INF:
			continue
		var at := xf * Vector3(c.x, fy, c.y)
		walked += 1
		var rise := await _walk(from, at)
		if rise > 0.5:
			climbed += 1
			print("furnclimb: climbed %.2f m on %s (%.2f m tall)" % [rise, str(it["label"]), h])
		if not bool(_p.call("_body_fits", _p.global_position)):
			_ok(false, "the body is not inside anything after %s" % str(it["label"]))
		if could < 1 and h <= 1.0:   # the old rule, on the same pieces
			_p.set("furniture_step_height", 1.1)
			var old := await _walk(from, at)
			print("furnclimb: the old rule on %s (%.2f m): up %.2f m" % [str(it["label"]), h, old])
			if old > 0.5:
				could += 1
			_p.set("furniture_step_height", 0.45)
	_ok(walked >= 3 and climbed == 0, "%d pieces walked into, %d climbed" % [walked, climbed])
	_ok(could > 0, "the old rule climbs one of them (the test can fail)")

	# a 0.8 m crate high over the site: in the open it is a step, under a slab it is not
	var base := saved + Vector3(0, 60, 0)
	var made: Array = []
	for b: Array in [[Vector3(0, -0.1, 0), Vector3(12, 0.2, 12)], [Vector3(0, 0.4, -2.5), Vector3(3, 0.8, 2)],
			[Vector3(0, 2.6, 0), Vector3(12, 0.2, 12)]]:
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = b[1]
		cs.shape = box
		body.add_child(cs)
		main.add_child(body)
		body.global_position = base + (b[0] as Vector3)
		made.append(body)
	var start := base + Vector3(0, 0.05, 0)
	var under := await _walk(start, base + Vector3(0, 0, -5))
	_ok(under < 0.1 and bool(_p.call("_body_fits", _p.global_position)), "no step up where the head has no room (%.2f m)" % under)
	(made[2] as Node).queue_free()
	await _tree.physics_frame
	await _tree.physics_frame
	var open := await _walk(start, base + Vector3(0, 0, -5), 40)
	_ok(open > 0.7, "the same crate in the open is still a step (%.2f m)" % open)
	(made[0] as Node).queue_free()
	(made[1] as Node).queue_free()
	_p.global_position = saved
	print("furnclimb: %d failed" % _fails)
	return {"ok": _fails == 0}
