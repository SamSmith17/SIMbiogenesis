extends RefCounted
## Plants, boulders and logs beside new streets, as DRAWN: before, on, rebuilt, off (sandbox).

var _loader: Node
var _tree: SceneTree
var _fails: Array = []


func _ok(c: bool, what: String) -> void:
	print("cityplants %s: %s" % ["PASS" if c else "FAIL", what])
	if not c:
		_fails.append(what)


func _until(fn: Callable, s: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(s * 1000.0):
		if fn.call():
			return true
		await _tree.process_frame
	return false


func _g(x: float, z: float) -> float:
	return float(_loader.call("ground_height_at", x, z))


## {root: {[x, z] in cm: [height over the ground, ground, x, z, shrunk]}}
func _drawn() -> Dictionary:
	var out := {}
	for r: String in CityPlants.ROOTS:
		var d := {}
		var root: Node = (_loader.call("city_plant_terrain") as Node).get_node_or_null(r)
		if root != null:
			for c in root.get_children():
				if c is MultiMeshInstance3D and not c.is_queued_for_deletion():
					var mm: MultiMesh = c.multimesh
					for i in mm.instance_count:
						var t := mm.get_instance_transform(i)
						var k := Vector2i(roundi(t.origin.x * 100.0), roundi(t.origin.z * 100.0))
						if not d.has(k):
							var g := _g(t.origin.x, t.origin.z)
							var h := t.origin.y - g
							if str(c.name).begins_with("Logs_"):   # a log lies on the ground under its ends
								var e := Vector2(t.basis.x.x, t.basis.x.z).normalized() * t.basis.x.length() * 0.5
								h = t.origin.y - CityPlants.lay_log(t, _g(t.origin.x - e.x, t.origin.z - e.y), _g(t.origin.x + e.x, t.origin.z + e.y), g).origin.y
							elif str(c.name).begins_with("Rocks_") or str(c.name).begins_with("Stumps_"):   # on the lowest ground under its foot
								var ft := t.basis.y.length() * (0.6 if str(c.name).begins_with("Rocks_") else mm.mesh.get_aabb().size.x * 0.35)
								h = t.origin.y - minf(minf(minf(g, _g(t.origin.x + ft, t.origin.z)), minf(_g(t.origin.x - ft, t.origin.z), _g(t.origin.x, t.origin.z + ft))), _g(t.origin.x, t.origin.z - ft))
							d[k] = [h, g, t.origin.x, t.origin.z, t.basis.y.length() < 0.02 * 1.0 and t.basis.x.length() < 0.02]
				elif str(c.name) == CityPlants.HEROES:
					for h: Node3D in c.get_children():
						var g := _g(h.position.x, h.position.z)
						d[Vector2i(roundi(h.position.x * 100.0), roundi(h.position.z * 100.0))] = [h.position.y - g, g, h.position.x, h.position.z, not h.visible]
		out[r] = d
	return out


func _compare(a: Dictionary, b: Dictionary, what: String, want_hidden: bool) -> Array:
	var spots: Array = []
	for r: String in a:
		var n := 0
		var lost := 0
		var off := 0
		var worst := 0.0
		var hid := 0
		var moved := 0
		for k: Vector2i in a[r]:
			var p: Array = a[r][k]
			if not b[r].has(k):
				lost += 1
				continue
			var q: Array = b[r][k]
			n += 1
			hid += int(q[4]) - int(p[4])
			moved += 1 if absf(float(q[1]) - float(p[1])) > 0.3 else 0
			var dy := float(q[0]) - float(p[0])
			if absf(dy) > 0.05:
				off += 1
				if off <= 4:
					print("cityplants:    %s: %+.2f m against its ground, which moved %+.2f m" % [r, dy, float(q[1]) - float(p[1])])
			worst = dy if absf(dy) > absf(worst) else worst
			spots.append([absf(float(q[1]) - float(p[1])), Vector2(p[2], p[3]), bool(q[4]), r])
		print("cityplants: %s, %s: %d drawn, ground moved > 0.3 m under %d, %d hidden, %d not found" % [what, r, n, moved, hid, lost])
		_ok(off <= n / 1000, "%s: %s stand on the ground as before (%d of %d off by over 5 cm, most %+.2f m)" % [what, r, off, n, worst])
		_ok(lost <= n / 200, "%s: %s are all still there (%d not found)" % [what, r, lost])
		if not want_hidden:
			_ok(hid == 0, "%s: %s none left hidden" % [what, r])
	return spots


func run(main: Node, harness: Node) -> Dictionary:
	_tree = main.get_tree()
	_loader = main.get_node_or_null("TerrainLoader")
	var dir := "user://screenshots/%s" % str(harness.get("_shots_label")).validate_filename()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var rt: CityRuntime = _loader.call("city")
	await _until(func() -> bool: return not _loader.call("water_network").is_busy() and not _loader.call("water_network").drainage_busy(), 60.0)
	main.set("time_scale", 0.0)
	main.set("day_time", 11.0)
	var a := _drawn()
	var t0 := Time.get_ticks_msec()
	rt.set_streets(true)
	rt.set_derived(CityLayer.POLES, true)
	rt.set_derived(CityLayer.LIGHTS, true)
	var ready := func() -> bool: return rt.streets().is_ready() and rt.streets().is_settled() and rt.poles().is_settled() and rt.plants().is_settled()
	_ok(await _until(ready, 300.0), "streets are up")
	await _tree.create_timer(10.0).timeout
	await _until(ready, 60.0)
	print("cityplants: %.0f s; steps %s" % [float(Time.get_ticks_msec() - t0) / 1000.0, rt.streets().stats.keys().filter(func(k: String) -> bool: return k.contains("plants")).map(func(k: String) -> String: return "%s %.2f" % [k, float(rt.streets().stats[k])])])
	_ok(float(rt.streets().stats.get("worst_plants", 0.0)) <= 3.0, "no plant step over 3 ms (%.2f)" % float(rt.streets().stats.get("worst_plants", 0.0)))
	var b := _drawn()
	var spots := _compare(a, b, "streets on", true)
	print("cityplants: %d hidden on the roadway" % rt.plants().hidden_count())
	# ---- pictures: where the ground moved most, and where a plant was taken off the road
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var layers: Array = main.find_children("*", "CanvasLayer", true, false)
	for n: CanvasLayer in layers:
		n.visible = false
	var cam := Camera3D.new()
	cam.fov = 60.0
	cam.far = 6000.0
	main.add_child(cam)
	main.call("push_camera_claim", "city_plants", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	spots.sort_custom(func(x: Array, y: Array) -> bool: return x[0] > y[0])
	var used: Array = []
	for pick: Array in [["moved", false, 3], ["road", true, 2]]:
		var left := int(pick[2])
		for s: Array in spots:
			if left == 0:
				break
			var p: Vector2 = s[1]
			if bool(s[2]) != bool(pick[1]) or used.any(func(u: Vector2) -> bool: return u.distance_to(p) < 40.0):
				continue
			used.append(p)
			left -= 1
			for v: int in 2:
				var e := p + Vector2(14.0, 0.0).rotated(0.9 + v * PI * 0.5)
				cam.global_position = Vector3(e.x, maxf(_g(e.x, e.y), _g(p.x, p.y)) + 3.0, e.y)
				cam.look_at(Vector3(p.x, _g(p.x, p.y) + 1.0, p.y))
				await _tree.create_timer(0.7).timeout
				await RenderingServer.frame_post_draw
				_tree.root.get_texture().get_image().save_png("%s/%s_%d_%d.png" % [dir, pick[0], left, v])
	main.call("pop_camera_claim", "city_plants")
	# ---- a full rebuild of the painted plants, with the streets there
	_loader.call("_rebuild_vegetation")
	await _until(ready, 60.0)
	await _tree.create_timer(1.0).timeout
	_compare(a, _drawn(), "rebuilt", true)
	print("cityplants: %d hidden after the rebuild" % rt.plants().hidden_count())
	# ---- off
	rt.set_streets(false)
	await _until(func() -> bool: return rt.streets().is_settled() and rt.plants().is_settled(), 60.0)
	await _tree.create_timer(5.0).timeout
	await _until(func() -> bool: return rt.streets().is_settled() and rt.plants().is_settled(), 60.0)
	_compare(a, _drawn(), "off again", false)
	_ok(rt.plants().hidden_count() == 0, "nothing hidden with streets off")
	return {"ok": _fails.is_empty(), "failures": _fails}
