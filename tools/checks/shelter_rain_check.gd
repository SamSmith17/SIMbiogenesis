extends RefCounted

## Shelter from rain (F-007), on a real world (sandbox, read-only):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/shelter_rain_check.gd -Label shelter_rain
## Forces heavy rain, then:
##   - open ground reads open, and the bed hears full rain and wind;
##   - inside an OSM building reads a room: the fog is cleared inside, the
##     rain and wind heard are quieter;
##   - under a test carport (a roof on posts) reads covered, not a room;
##   - with walls added it reads a room;
##   - shots from under the carport and from inside the room looking out,
##     with the roof heightfield on and off (the drops stop at the roof);
##   - the GPU cost of the heightfield, on vs off, with the camera walking.
## Removes what it built. Nothing is saved.

var _fails: Array = []
var _dir := "user://screenshots/shelter_rain"


func _ok(cond: bool, what: String) -> void:
	print("shelter-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var pv := main.get_node_or_null("PrecipitationVfx") as PrecipitationVfx
	var sf := main.get_node_or_null("ShelterFx") as ShelterFx
	var bed: Node = main.get_node_or_null("AmbientBed")
	var loader: Node = main.get_node_or_null("TerrainLoader")
	_ok(pv != null and sf != null and loader != null, "PrecipitationVfx, ShelterFx and TerrainLoader are up")
	if pv == null or sf == null or loader == null:
		return {"ok": false, "failures": _fails}
	main.set("time_scale", 0.0)
	main.set("day_time", 13.0)
	var ui := main.get_node_or_null("UILayer")
	if ui is CanvasLayer:
		(ui as CanvasLayer).visible = false
	pv.force_kind = "rain"
	pv.force_rate = 20.0
	var player := main.get_node_or_null("Player") as Node3D
	if player != null:
		player.process_mode = Node.PROCESS_MODE_DISABLED
	var cam := Camera3D.new()
	cam.far = 4000.0
	main.add_child(cam)
	main.call("push_camera_claim", "shelter_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})

	# --- open ground: a spot 25 m from the player, nothing overhead.
	var base := player.global_position if player != null else Vector3.ZERO
	var open_xz := _open_spot(main, loader, base)
	var gy := TerrainSurfaceQuery.ground_height_at(main, open_xz.x, open_xz.y)
	cam.global_position = Vector3(open_xz.x, gy + 1.6, open_xz.y)
	await _settle(tree, 1.5)
	var st := sf.state()
	_ok(float(st["covered"]) < 0.05, "open ground reads open (covered %.2f)" % float(st["covered"]))
	var out_lv := _heard(bed)

	# --- inside an OSM building.
	var b := _a_building(loader, base)
	if b.is_empty():
		print("shelter-check: no OSM building near the player; skipping that part")
	else:
		var c: Vector2 = b["centroid"]
		var floor_y := TerrainSurfaceQuery.ground_height_at(main, c.x, c.y)
		cam.global_position = Vector3(c.x, floor_y + 1.6, c.y)
		await _settle(tree, 2.0)
		st = sf.state()
		_ok(float(st["enclosed"]) > 0.9 and str(st["source"]) == "building",
			"inside an OSM building reads a room (enclosed %.2f, %s)" % [float(st["enclosed"]), st["source"]])
		var clear := sf.get_node_or_null("IndoorClear") as FogVolume
		_ok(clear != null and clear.visible and (clear.material as FogMaterial).density < -10.0,
			"the fog is cleared inside the building")
		if bed != null and not out_lv.is_empty():
			var in_lv := _heard(bed)
			_ok(float(in_lv["rain"]) < float(out_lv["rain"]) and float(in_lv["wind"]) < float(out_lv["wind"]),
				"indoors the rain and wind are quieter (rain %.2f -> %.2f, wind %.2f -> %.2f)" % [
					float(out_lv["rain"]), float(in_lv["rain"]), float(out_lv["wind"]), float(in_lv["wind"])])
		await _ruined_roof(tree, main, loader, sf, cam, base)

	# --- a test carport on the open spot.
	var site := Vector3(open_xz.x, gy, open_xz.y)
	var shed := Node3D.new()
	shed.name = "ShelterCheckShed"
	main.add_child(shed)
	_box(shed, site + Vector3(0, 2.8, 0), Vector3(6, 0.15, 6))
	for dx in [-2.8, 2.8]:
		for dz in [-2.8, 2.8]:
			_box(shed, site + Vector3(dx, 1.4, dz), Vector3(0.15, 2.8, 0.15))
	# The rain volume and the roof field follow the PLAYER's eye: stand them
	# in the shed.
	if player != null:
		player.global_position = site + Vector3(-1.5, 0.05, 0)
	cam.global_position = site + Vector3(-2.2, 1.7, 0)
	cam.look_at(site + Vector3(6.0, 0.6, 0), Vector3.UP)
	await _settle(tree, 2.0)
	st = sf.state()
	_ok(float(st["covered"]) > 0.9 and float(st["enclosed"]) < 0.1,
		"under a carport: covered %.2f, not a room (enclosed %.2f)" % [float(st["covered"]), float(st["enclosed"])])
	await _shots(tree, main, pv, "carport")

	# --- walls on three sides and half the fourth: a room with a doorway.
	_box(shed, site + Vector3(0, 1.4, -3.0), Vector3(6, 2.8, 0.15))
	_box(shed, site + Vector3(0, 1.4, 3.0), Vector3(6, 2.8, 0.15))
	_box(shed, site + Vector3(-3.0, 1.4, 0), Vector3(0.15, 2.8, 6))
	_box(shed, site + Vector3(3.0, 1.4, -2.0), Vector3(0.15, 2.8, 2.0))
	_box(shed, site + Vector3(3.0, 1.4, 2.0), Vector3(0.15, 2.8, 2.0))
	await _settle(tree, 2.0)
	st = sf.state()
	_ok(float(st["enclosed"]) > 0.5, "with walls and a doorway it reads a room (enclosed %.2f)" % float(st["enclosed"]))
	var clear2 := sf.get_node_or_null("IndoorClear") as FogVolume
	_ok(clear2 != null and clear2.visible, "the fog is cleared inside the room")
	await _shots(tree, main, pv, "room")

	# --- GPU cost of the heightfield while walking.
	var on_ms := await _gpu_ms(tree, main, cam, site, true)
	var off_ms := await _gpu_ms(tree, main, cam, site, false)
	print("shelter-check: GPU %.2f ms with the roof field, %.2f ms without (+%.2f)" % [on_ms, off_ms, on_ms - off_ms])
	_ok(on_ms - off_ms < 2.0, "the roof field costs under 2 ms GPU (%.2f)" % (on_ms - off_ms))

	PrecipitationVfx.roofs_stop_precip = true
	pv.force_kind = ""
	shed.queue_free()
	main.call("pop_camera_claim", "shelter_check")
	cam.queue_free()
	if player != null:
		player.process_mode = Node.PROCESS_MODE_INHERIT
	if ui is CanvasLayer:
		(ui as CanvasLayer).visible = true
	var ok := _fails.is_empty()
	print("shelter-check %s (%d failures)" % ["PASS" if ok else "FAIL", _fails.size()])
	return {"ok": ok, "failures": _fails}


## What the bed would play with the listener's shelter as it reads it now
## (the check's own camera is not first person, which mutes the bed).
func _heard(bed: Node) -> Dictionary:
	if bed == null:
		return {}
	var inp: Dictionary = (bed.call("inputs") as Dictionary).duplicate()
	inp["first_person"] = true
	inp["paused"] = false
	inp["volume"] = 1.0
	inp["rain_mmh"] = 20.0
	inp["wind_ms"] = 8.0
	return AmbientMix.levels(inp)


## Nothing within 10 m sideways (so the test shed stands on its own).
func _clear_round(main: Node, pos: Vector3) -> bool:
	var space := (main as Node3D).get_world_3d().direct_space_state
	for i in 16:
		var a := TAU * float(i) / 16.0
		var q := PhysicsRayQueryParameters3D.create(pos, pos + Vector3(cos(a), 0, sin(a)) * 10.0)
		var h := space.intersect_ray(q)
		if not h.is_empty() and (h["normal"] as Vector3).y < 0.5:
			return false
	return true


func _settle(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _shots(tree: SceneTree, main: Node, pv: PrecipitationVfx, tag: String) -> void:
	for on in [true, false]:
		PrecipitationVfx.roofs_stop_precip = on
		await tree.create_timer(5.0).timeout
		main.get_viewport().get_texture().get_image().save_png("%s/%s_%s.png" % [_dir, tag, "roof_on" if on else "roof_off"])
	PrecipitationVfx.roofs_stop_precip = true


func _gpu_ms(tree: SceneTree, main: Node, cam: Camera3D, site: Vector3, on: bool) -> float:
	PrecipitationVfx.roofs_stop_precip = on
	var vp := main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	await tree.create_timer(1.0).timeout
	var sum := 0.0
	var n := 0
	for i in 120:
		# Walk 0.2 m a frame so the field keeps re-rendering.
		cam.global_position = site + Vector3(-12.0 + 0.2 * float(i), 1.6, 8.0)
		await tree.process_frame
		sum += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		n += 1
	return sum / float(maxi(n, 1))


func _box(parent: Node3D, centre: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	body.add_child(mi)
	parent.add_child(body)
	body.global_position = centre


## A spot near `base` with nothing overhead and no building.
func _open_spot(main: Node, loader: Node, base: Vector3) -> Vector2:
	for r in [25.0, 40.0, 60.0, 90.0]:
		for k in 12:
			var a := TAU * float(k) / 12.0
			var p := Vector2(base.x + cos(a) * r, base.z + sin(a) * r)
			var gy := TerrainSurfaceQuery.ground_height_at(main, p.x, p.y)
			var eye := Vector3(p.x, gy + 1.6, p.y)
			var pr := Shelter.probe(main as Node3D, eye)
			if float(pr["covered"]) < 0.01 and _clear_round(main, eye):
				return p
	return Vector2(base.x + 25.0, base.z)


## The nearest OSM building to `base` big enough to stand in.
## F-045 phase 7: ruin the house to 300 years. "Ruined roofs let the rain in"
## off = still a room; on = open; off again = a room. Restores the record.
func _ruined_roof(tree: SceneTree, main: Node, loader: Node, sf: ShelterFx, cam: Camera3D, base: Vector3) -> void:
	if not loader.has_method("ruins"):
		_ok(false, "the loader has ruins")
		return
	# A mapped house with nothing else overhead (a tree or a placed prop over it
	# would rightly keep the rain off).
	var c := Vector2.INF
	var at := Vector3.ZERO
	var space := (main as Node3D).get_world_3d().direct_space_state
	for b: Dictionary in _buildings_by_distance(loader, base, 12):
		var bc: Vector2 = b["centroid"]
		var fy := TerrainSurfaceQuery.ground_height_at(main, bc.x, bc.y)
		var p0 := Vector3(bc.x, fy + 1.6, bc.y)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p0, p0 + Vector3.UP * Shelter.UP_RAY_M))
		if hit.is_empty():
			c = bc
			at = p0
			break
		print("shelter-check: house at (%.0f, %.0f) has %s overhead; next" % [bc.x, bc.y, str(hit.get("collider"))])
	if not is_finite(c.x):
		print("shelter-check: no mapped house with nothing else overhead; skipping the ruined-roof part")
		return
	cam.global_position = at
	var layer: RuinLayer = (loader.call("ruins") as RuinRuntime).layer
	var rs: Dictionary = loader.call("roof_surface_at", c.x, c.y)
	var tag := str(rs.get("tag", ""))
	var had: Dictionary = layer.buildings.get(tag, {}).duplicate(true)
	var was_on := layer.consequence_on("shelter")
	layer.set_building(tag, {"years": 300.0})
	var st0: Dictionary = layer.state_at(tag, (loader.call("ruins") as RuinRuntime).now_y(), c)
	print("shelter-check: ruined %s to 300 years: roof_loss %.2f" % [tag, float(st0.get("roof_loss", 0.0))])
	for step: Array in [[false, true], [true, false], [false, true]]:
		layer.set_consequence("shelter", step[0])
		await _settle(tree, 1.5)
		var p := Shelter.probe(main as Node3D, at)
		var st := sf.state()
		var cov: bool = step[1]
		_ok((float(p["covered"]) > 0.95) == cov and (float(st["covered"]) > 0.5) == cov,
			"300-year ruin, \"ruined roofs let the rain in\" %s: %s (probe %.2f, fx %.2f, %s)" % [
				"on" if step[0] else "off", "covered" if cov else "not covered", float(p["covered"]),
				float(st["covered"]), str(p["source"])])
	layer.set_building(tag, had)
	layer.set_consequence("shelter", was_on)


func _buildings_by_distance(loader: Node, base: Vector3, n: int) -> Array:
	var out: Array = []
	var data: Array = loader.get("_buildings_data")
	for i in data.size():
		var d: Variant = data[i]
		if not (d is Dictionary):
			continue
		var pts: Variant = (d as Dictionary).get("points", null)
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		var c := Vector2.ZERO
		for p in (pts as PackedVector2Array):
			c += p
		c /= float((pts as PackedVector2Array).size())
		if not Geometry2D.is_point_in_polygon(c, pts):
			continue
		var pick: Dictionary = loader.call("pick_building_at_world", c.x, c.y)
		if not bool(pick.get("valid", false)) or float(pick.get("area_m2", 0.0)) < 40.0:
			continue
		out.append({"centroid": c, "d": c.distance_to(Vector2(base.x, base.z))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["d"]) < float(b["d"]))
	return out.slice(0, n)


func _a_building(loader: Node, base: Vector3) -> Dictionary:
	var best := {}
	var best_d := 1e9
	var data: Array = loader.get("_buildings_data")
	for i in data.size():
		var d: Variant = data[i]
		if not (d is Dictionary):
			continue
		var pts: Variant = (d as Dictionary).get("points", null)
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		var c := Vector2.ZERO
		for p in (pts as PackedVector2Array):
			c += p
		c /= float((pts as PackedVector2Array).size())
		if not Geometry2D.is_point_in_polygon(c, pts):
			continue
		var pick: Dictionary = loader.call("pick_building_at_world", c.x, c.y)
		if not bool(pick.get("valid", false)) or float(pick.get("area_m2", 0.0)) < 40.0:
			continue
		var dist := c.distance_to(Vector2(base.x, base.z))
		if dist < best_d:
			best_d = dist
			best = {"centroid": c, "area": float(pick["area_m2"])}
	return best
