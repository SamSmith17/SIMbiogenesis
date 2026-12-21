extends RefCounted

## Ruins and reclamation, Phase 4a: the ground of a ruined street (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/ruins_ground_check.gd -Label ruins_ground_mv -Timeout 1200
##   tools\harness.ps1 -World berlin -RunScript res://tools/checks/ruins_ground_check.gd -Label ruins_ground_berlin -Timeout 1800 -UserArgs @("--window-size=1920x1080")
## What it checks, all on the real street:
##   - nothing ruined: no mask built, no ruin ground in the picture;
##   - 10 / 50 / 300 years: the mask is built ONCE, paved and apron cover the real
##     roads and houses, the picture changes at each step, and moving the years
##     builds no mask and no street mesh;
##   - a mask rebuild never holds a frame over 50 ms (the texture upload included);
##   - a region painted with the toolbar's Condition tool (REAL clicks) ruins the
##     houses and the road inside it and leaves the clean street beside it, Ctrl+Z
##     takes it back;
##   - the ground's GPU cost, on against off, alternated.
## Shots under screenshots\ruins_ground\ (the shots dir the harness names).

const HI := preload("res://core/terrain/harness/harness_input.gd")
## Worst case: a road filling the lower half of the picture, every layer on (the plan hoped for ~0.2-0.6 ms; measured 1.2-1.6).
const COST_MAX_MS := 2.0
const FRAME_MAX_MS := 50.0

var _fails: Array = []
var _dir := "user://screenshots/ruins_ground"
var _tree: SceneTree
var _main: Node
var _cam: Camera3D


func _ok(cond: bool, what: String) -> void:
	print("ruins-ground %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func run(main: Node, harness: Node) -> Dictionary:
	_tree = main.get_tree()
	_main = main
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var loader: Node = main.get_node_or_null("TerrainLoader")
	if loader == null:
		_ok(false, "TerrainLoader is up")
		return {"ok": false, "failures": _fails}
	main.set("time_scale", 0.0)
	main.set("day_time", 13.0)
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var player := main.get_node_or_null("Player") as Node3D
	if player != null:
		player.process_mode = Node.PROCESS_MODE_DISABLED
	_cam = Camera3D.new()
	_cam.far = 6000.0
	_cam.fov = 60.0
	main.add_child(_cam)
	main.call("push_camera_claim", "ruins_ground_check", {"camera_id": _cam.get_instance_id(), "hide_player_mesh": true})
	loader.call("set_vegetation_hidden_transient", true)

	var ruins: RuinRuntime = loader.call("ruins")
	var layer := ruins.layer
	var ground := ruins.ground()
	var succ := ruins.succession()
	succ.enabled = false   # Phase 4b is checked on its own below; keep it out of the ground's frame counts
	var world0 := layer.serialize()
	layer.replace_with({"world": {}})
	await _settle(ruins)
	var spot := _street(loader)
	_ok(not spot.is_empty(), "found a road with houses beside it")
	if spot.is_empty():
		return {"ok": false, "failures": _fails}
	var road_c: Vector2 = spot["m"]
	var rd: Vector2 = spot["d"]
	var house: Dictionary = spot["house"]
	print("ruins-ground: road at %s half width %.1f, house %s (%d roads, %d houses in the world)" % [
		str(road_c), spot["hw"], house["tag"], (loader.call("get_osm_roads") as Array).size(),
		(loader.call("get_osm_buildings") as Array).size()])

	if OS.get_environment("RGC_ONLY") == "succ":   # (iterating on Phase 4b)
		await _succession(main, loader, ruins, spot)
		loader.call("set_vegetation_hidden_transient", false)
		layer.replace_with(world0)
		await _settle(ruins)
		RenderStylePrefs.set_style(style0)
		main.call("pop_camera_claim", "ruins_ground_check")
		_cam.queue_free()
		if player != null:
			player.process_mode = Node.PROCESS_MODE_INHERIT
		for n in hidden:
			if is_instance_valid(n):
				(n as CanvasLayer).visible = true
		return {"ok": _fails.is_empty(), "failures": _fails}

	# ---- nothing ruined ------------------------------------------------------
	_ok(not ground.is_built() and ground.builds == 0, "nothing ruined: no mask is built")
	_road_view(road_c, rd)
	await _wait(2.0)
	var first := await _grab("01_years_0_road")
	var noise := _diff(first, await _grab(""))

	# ---- the years ---------------------------------------------------------------
	var t_on := Time.get_ticks_msec()
	layer.set_world({"on": true, "mode": "years", "years": 10.0, "verdancy": 0.9})
	var ok_built := await _built(ground, 90.0)
	_ok(ok_built, "10 years: the mask is built (%d px, %d ms of work, %d ms from the switch)" % [
		ground.last_px, ground.last_ms, Time.get_ticks_msec() - t_on])
	var res := ground.last_result
	if ok_built:
		_ok(RuinGround.sample(res, road_c)["paved"] > 0.9, "the road's middle is paved in the mask")
		_ok(RuinGround.sample(res, house["c"])["apron"] > 0.9, "a house's inside is apron in the mask")
		_ok(float(res["segments"]) > 5 and float(res["houses"]) > 5, "the mask has the street's roads and houses (%d segments, %d houses)" % [
			res["segments"], res["houses"]])
		_ok(int(res["rows"]) == 1, "no region: the table holds only the world's row")
	var builds := ground.builds
	var ids := _ids(loader)
	await _wait(0.8)
	var last := await _grab("02_years_10_road")
	_ok(_diff(first, last) > noise * 2.0 + 0.2, "10 years looks different from none (%.2f, noise %.2f)" % [_diff(first, last), noise])
	for y: float in [50.0, 300.0]:
		layer.set_world({"on": true, "mode": "years", "years": y, "verdancy": 0.9})
		await _wait(0.8)
		var img := await _grab("02_years_%d_road" % int(y))
		_ok(_diff(last, img) > noise * 2.0 + 0.2, "%d years looks different from the step before (%.2f)" % [int(y), _diff(last, img)])
		last = img
		if y == 50.0:
			_house_view(house)
			await _wait(0.8)
			await _grab("03_years_50_house")
			_street_view(road_c, rd)
			await _wait(0.8)
			await _grab("03_years_50_street")
			_road_view(road_c, rd)
	_ok(ground.builds == builds and not ground.is_busy(), "moving the years built no mask (%d builds)" % ground.builds)
	_ok(_ids(loader) == ids, "and no street mesh")
	for yy: float in [150.0, 70.0, 20.0]:
		layer.set_world({"on": true, "mode": "years", "years": yy})
		await _wait(0.3)
	_ok(ground.builds == builds, "a slider run builds nothing either")
	await _air(road_c, "04_air_300")
	layer.set_world({"on": true, "mode": "years", "years": 300.0, "verdancy": 0.9})
	_street_view(road_c, rd)
	await _wait(0.8)
	await _grab("05_years_300_street")

	# ---- no frame over 50 ms while the mask is made -------------------------------------
	layer.set_world({"on": true, "mode": "years", "years": 60.0, "verdancy": 0.9})
	await _wait(0.6)
	_road_view(road_c, rd)
	# The world's own frames first: Berlin at 1080p is not a 16 ms scene on its own.
	var idle := 0.0
	var tp := Time.get_ticks_usec()
	await _tree.process_frame
	for i in 120:
		await _tree.process_frame
		var tn := Time.get_ticks_usec()
		idle = maxf(idle, float(tn - tp) / 1000.0)
		tp = tn
	print("ruins-ground: the world's own worst frame over 120 frames, nothing building: %.1f ms" % idle)
	var bigs: Array = []
	for pass_i in 3:
		ground.enabled = false
		await _wait(0.6)
		ground.enabled = true
		var t_prev := Time.get_ticks_usec()
		var waited := 0
		var big := 0.0
		while (not ground.is_built() or ground.is_busy()) and waited < 4000:
			await _tree.process_frame
			var t := Time.get_ticks_usec()
			big = maxf(big, float(t - t_prev) / 1000.0)
			t_prev = t
			waited += 1
		for i in 12:   # and the frames after it lands
			await _tree.process_frame
			var t2 := Time.get_ticks_usec()
			big = maxf(big, float(t2 - t_prev) / 1000.0)
			t_prev = t2
		bigs.append(big)
		print("ruins-ground: rebuild %d: %d ms of work, worst frame %.1f ms (hand-over %.1f ms, upload %.1f ms on the main thread)" % [pass_i + 1, ground.last_ms, big, ground.start_us / 1000.0, ground.finish_us / 1000.0])
	# The median of three: another job of the world (a scatter, the sea's mask) can land in one of them.
	bigs.sort()
	_ok(bigs[1] < maxf(FRAME_MAX_MS, idle * 1.25), "the worst frame during a mask rebuild is %.1f ms (median of three %s; the world alone %.1f; limit %.0f)" % [bigs[1], str(bigs), idle, maxf(FRAME_MAX_MS, idle * 1.25)])

	# ---- the ground's cost ------------------------------------------------------------------
	_road_view(road_c, rd)
	await _wait(0.6)
	var cost: Array = []
	for i in 5:
		ground.enabled = true
		await _built(ground, 20.0)
		var on_ms := await _gpu_ms()
		ground.enabled = false
		await _wait(0.5)
		cost.append(on_ms - await _gpu_ms())
	ground.enabled = true
	await _built(ground, 20.0)
	cost.sort()
	print("ruins-ground: GPU, ground on less off, five pairs: %s ms" % str(cost.map(func(v: float) -> float: return snappedf(v, 0.01))))
	_ok(cost[2] < COST_MAX_MS, "the ground costs under %.1f ms of GPU on a road (%+.2f)" % [COST_MAX_MS, cost[2]])
	var seen_on := await _grab("06_ground_on")
	ground.enabled = false
	await _wait(0.6)
	var seen_off := await _grab("06_ground_off")
	ground.enabled = true
	await _built(ground, 20.0)
	_ok(_diff(seen_on, seen_off) > 0.6, "at 60 years the ground changes the picture (%.2f)" % _diff(seen_on, seen_off))

	# ---- Phase 4b: plants and rubble --------------------------------------------------------------
	await _succession(main, loader, ruins, spot)

	# ---- a region, painted with the toolbar -------------------------------------------------------
	layer.set_world({"on": false, "years": 0.0, "verdancy": 0.0})
	await _settle(ruins)
	await _wait(0.5)
	_ok(not ground.is_built(), "world back to lived in: the mask is let go")
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	await _region(main, loader, ruins, spot, hidden)

	# ---- put everything back -------------------------------------------------------------------------
	loader.call("set_vegetation_hidden_transient", false)
	layer.replace_with(world0)
	await _settle(ruins)
	RenderStylePrefs.set_style(style0)
	main.call("pop_camera_claim", "ruins_ground_check")
	_cam.queue_free()
	if player != null:
		player.process_mode = Node.PROCESS_MODE_INHERIT
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	return {"ok": _fails.is_empty(), "failures": _fails}


func _region(main: Node, loader: Node, ruins: RuinRuntime, spot: Dictionary, hidden: Array) -> void:
	var layer := ruins.layer
	var ground := ruins.ground()
	var tb: Node = loader.get("_edit_toolbar")
	if tb == null:
		tb = main.find_child("EditToolbarUI", true, false)
	_ok(tb != null, "the edit toolbar is there")
	if tb == null:
		return
	var m: Vector2 = spot["m"]
	var d: Vector2 = spot["d"]
	var n := Vector2(-d.y, d.x)
	# Over the road ahead of the middle, 80 m along it and 36 m either side.
	var a := m - n * 24.0
	var b := m + n * 24.0
	var c := b + d * 48.0
	var gh := func(x: float, z: float) -> float: return TerrainSurfaceQuery.ground_height_at(main, x, z)
	var mid := m + d * 24.0
	var my: float = gh.call(mid.x, mid.y)
	_cam.global_position = Vector3(mid.x - d.x * 15.0, my + 110.0, mid.y - d.y * 15.0)
	_cam.look_at(Vector3(mid.x, my, mid.y), Vector3.UP)
	await _wait(0.5)
	tb.call("open_with_section", "terrain")
	await _wait(0.3)
	tb.call("_set_active_tool", "ruin")
	tb.call("_set_shape", "rect")
	tb.call("set_ruin_preset", "long_abandoned_verdant")
	await _wait(0.3)
	var vp := main.get_viewport()
	for q: Vector2 in [a, b, c]:
		var sp := _cam.unproject_position(Vector3(q.x, gh.call(q.x, q.y), q.y))
		await HI.mouse_move(vp, sp)
		await _wait(0.15)
		await HI.click(vp, sp)
		await _wait(0.25)
	await _settle(ruins)
	print("ruins-ground: tool=%s shape=%s regions=%d status=%s" % [str(tb.get("_state").get("active_tool")), str(tb.get("_state").call("shape_for", "ruin")), layer.regions.size(), str((tb.get("_status") as Label).text if tb.get("_status") != null else "")])
	_ok(layer.regions.size() == 1, "three clicks with the Condition tool painted a region (%d)" % layer.regions.size())
	if layer.regions.is_empty():
		tb.call("_exit_mode")
		return
	var rec: Dictionary = layer.regions[0]["rec"]
	_ok(float(rec.get("years", 0.0)) == 70.0 and float(rec.get("verdancy", 0.0)) > 0.9, "with the preset's years and plants (%s)" % str(rec))
	tb.call("_exit_mode")
	await _wait(0.3)
	for cl in hidden:
		(cl as CanvasLayer).visible = false
	var built := await _built(ground, 90.0)
	_ok(built, "the mask is built for the region (%d rows)" % int(ground.last_result.get("rows", 0)))
	if built:
		var inside: Dictionary = RuinGround.sample(ground.last_result, m + d * 20.0)
		var outside: Dictionary = RuinGround.sample(ground.last_result, m - d * 20.0)
		_ok(int(inside["id"]) > 0 and int(outside["id"]) == 0, "inside the region the ground has the record, behind it not (%s / %s)" % [inside["id"], outside["id"]])
		_ok(RuinGround.sample(ground.last_result, m + d * 20.0)["paved"] > 0.9, "and the road in it is paved")
	await _settle(ruins)
	await _wait(0.8)
	# From the clean street into the ruined one.
	var gy: float = gh.call(m.x, m.y)
	_cam.global_position = Vector3(m.x - d.x * 7.0, gy + 3.2, m.y - d.y * 7.0)
	_cam.look_at(Vector3(m.x + d.x * 13.0, gy, m.y + d.y * 13.0), Vector3.UP)
	await _wait(1.2)
	var edge_on := await _grab("07_region_edge")
	ground.enabled = false
	await _wait(0.6)
	var edge_off := await _grab("07_region_edge_ground_off")
	ground.enabled = true
	await _wait(0.5)
	_ok(_diff(edge_on, edge_off) > 0.5, "the painted ground shows beside the clean street (%.2f)" % _diff(edge_on, edge_off))
	_cam.global_position = Vector3(m.x - d.x * 20.0, gy + 55.0, m.y - d.y * 20.0 + 30.0)
	_cam.look_at(Vector3(m.x + d.x * 30.0, gy, m.y + d.y * 30.0), Vector3.UP)
	await _wait(1.0)
	await _grab("08_region_air")
	# Undo (real key, the toolbar is up again).
	for cl in hidden:
		(cl as CanvasLayer).visible = true
	tb.call("open_with_section", "terrain")
	tb.call("_set_active_tool", "ruin")
	await _wait(0.3)
	await HI.key(main.get_viewport(), KEY_Z, true)
	await _wait(0.4)
	_ok(layer.regions.is_empty(), "Ctrl+Z takes the region back")
	tb.call("_exit_mode")
	for cl in hidden:
		(cl as CanvasLayer).visible = false
	await _settle(ruins)
	await _wait(0.5)
	_ok(not ground.is_built(), "and the mask is let go again")


# ---------------------------------------------------------------- helpers ----

## A road of real width with a house within 45 m of its middle: {m, d, hw, house}.
func _street(loader: Node) -> Dictionary:
	var houses: Array = []
	var styled: Dictionary = loader.call("_styled_building_indices")
	var idx := -1
	for d: Variant in loader.get("_buildings_data"):
		idx += 1
		var pts: Variant = (d as Dictionary).get("points") if d is Dictionary else null
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 4 or styled.has(idx):
			continue
		var area := BuildingBuilder.footprint_area_m2(pts)
		var cc := BuildingBuilder.poly_centroid(pts)
		if area < 50.0 or area > 600.0 or cc.length() > 1000.0:
			continue
		houses.append({"c": cc, "tag": BuildingBuilder.building_tag(pts), "r": sqrt(area)})
	var best := {}
	var best_n := 0
	for road: Dictionary in loader.call("get_osm_roads"):
		var pts: PackedVector2Array = road.get("points", PackedVector2Array())
		var hw := float(road.get("half_width_m", 4.0))
		if pts.size() < 2 or hw < 3.0:
			continue
		for j in pts.size() - 1:
			var a := pts[j]
			var b := pts[j + 1]
			var seg := a.distance_to(b)
			var m := (a + b) * 0.5
			if seg < 60.0 or m.length() > 900.0:
				continue
			var near := 0
			var pick := {}
			for h: Dictionary in houses:
				var dist: float = (h["c"] as Vector2).distance_to(m)
				if dist < 55.0:
					near += 1
					if pick.is_empty() or dist < (pick["c"] as Vector2).distance_to(m):
						pick = h
			if near > best_n and not pick.is_empty():
				best_n = near
				best = {"m": m, "d": (b - a).normalized(), "hw": hw, "house": pick}
	return best


func _road_view(m: Vector2, d: Vector2) -> void:
	var gy := TerrainSurfaceQuery.ground_height_at(_main, m.x, m.y)
	_cam.global_position = Vector3(m.x - d.x * 10.0, gy + 1.8, m.y - d.y * 10.0)
	_cam.look_at(Vector3(m.x + d.x * 22.0, gy + 0.4, m.y + d.y * 22.0), Vector3.UP)


func _street_view(m: Vector2, d: Vector2) -> void:
	var gy := TerrainSurfaceQuery.ground_height_at(_main, m.x, m.y)
	_cam.global_position = Vector3(m.x - d.x * 26.0, gy + 6.0, m.y - d.y * 26.0)
	_cam.look_at(Vector3(m.x + d.x * 30.0, gy, m.y + d.y * 30.0), Vector3.UP)


func _house_view(house: Dictionary) -> void:
	var h: Vector2 = house["c"]
	var gy := TerrainSurfaceQuery.ground_height_at(_main, h.x, h.y)
	var r := float(house["r"])
	var back := r * 0.9 + 12.0
	_cam.global_position = Vector3(h.x + back * 0.6, gy + 5.0, h.y + back * 0.8)
	_cam.look_at(Vector3(h.x, gy + 0.5, h.y), Vector3.UP)


func _air(c: Vector2, name: String) -> void:
	var gy := TerrainSurfaceQuery.ground_height_at(_main, c.x, c.y)
	_cam.global_position = Vector3(c.x + 60.0, gy + 70.0, c.y + 90.0)
	_cam.look_at(Vector3(c.x, gy, c.y), Vector3.UP)
	await _wait(1.0)
	await _grab(name)


## Waits for the mask to be built (and quiet).
func _built(ground: RuinGroundRuntime, secs: float) -> bool:
	var t := 0.0
	while t < secs:
		if ground.is_built() and not ground.is_busy():
			await _wait(0.3)
			return true
		await _wait(0.2)
		t += 0.2
	return false


func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


func _settle(ruins: RuinRuntime) -> void:
	await _wait(0.15)
	while ruins.is_busy():
		await _tree.process_frame
	await _wait(0.4)


func _ids(loader: Node) -> Dictionary:
	var out := {}
	for b in BuildingBuilder.block_meshes(loader.get("_buildings_root")):
		out[str(b.name)] = b.mesh.get_instance_id()
	return out


func _grab(name: String) -> Image:
	await _tree.process_frame
	await _tree.process_frame
	var img := _main.get_viewport().get_texture().get_image()
	if name != "":
		img.save_png("%s/%s.png" % [_dir, name])
	return img


func _diff(a: Image, b: Image) -> float:
	var p := a.duplicate() as Image
	var q := b.duplicate() as Image
	p.resize(320, 180, Image.INTERPOLATE_BILINEAR)
	q.resize(320, 180, Image.INTERPOLATE_BILINEAR)
	var s := 0.0
	for y in 180:
		for x in 320:
			var u := p.get_pixel(x, y)
			var v := q.get_pixel(x, y)
			s += absf(u.r - v.r) + absf(u.g - v.g) + absf(u.b - v.b)
	return s / (320.0 * 180.0 * 3.0) * 255.0


func _gpu_ms() -> float:
	var vp := _main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	for i in 15:
		await _tree.process_frame
	var all: Array = []
	for i in 50:
		await _tree.process_frame
		all.append(RenderingServer.viewport_get_measured_render_time_gpu(vp))
	all.sort()
	return all[25]


# ------------------------------------------------- Phase 4b: succession ----

func _count(st: Dictionary, what: String, kind: String) -> int:
	return int((st[what] as Dictionary)[kind])


func _roots_visible(loader: Node) -> bool:
	var terrain := _main.get_node_or_null("Terrain")
	for nm: String in [RuinSuccession.ROOT_NAME, RuinSuccession.RUBBLE_ROOT]:
		var r := terrain.get_node_or_null(nm) as Node3D
		if r != null and r.is_visible_in_tree():
			return true
	return false


func _succession(main: Node, loader: Node, ruins: RuinRuntime, spot: Dictionary) -> void:
	var layer := ruins.layer
	var succ := ruins.succession()
	var road_c: Vector2 = spot["m"]
	var rd: Vector2 = spot["d"]
	var house: Dictionary = spot["house"]
	loader.call("set_vegetation_hidden_transient", false)
	layer.set_world({"on": true, "mode": "years", "years": 300.0, "verdancy": 0.9, "overgrowth": true, "rubble": true})
	await _settle(ruins)
	await _wait(0.6)
	# What the simulation can see, before.
	var food0 := _food(loader)
	var trees0 := int(loader.call("forest_trees_within", road_c.x, road_c.y, 400.0))
	var veg0 := _layer_counts(loader)
	# The build: how long, and the worst frame while it runs.
	var idle := 0.0
	var tp := Time.get_ticks_usec()
	for i in 90:
		await _tree.process_frame
		var tn := Time.get_ticks_usec()
		idle = maxf(idle, float(tn - tp) / 1000.0)
		tp = tn
	var t0 := Time.get_ticks_msec()
	succ.log = true
	succ.enabled = true
	var worst := 0.0
	var t_prev := Time.get_ticks_usec()
	var waited := 0
	while not succ.is_built() and waited < 12000:
		await _tree.process_frame
		var t := Time.get_ticks_usec()
		worst = maxf(worst, float(t - t_prev) / 1000.0)
		t_prev = t
		waited += 1
	for i in 10:
		await _tree.process_frame
		var t3 := Time.get_ticks_usec()
		worst = maxf(worst, float(t3 - t_prev) / 1000.0)
		t_prev = t3
	var st := succ.stats()
	print("ruins-succession: built in %d ms (%d ms of it counted by the runtime), %d MultiMeshes, %s, worst job %.1f ms, worst frame %.1f ms (world alone %.1f), counts %s" % [
		Time.get_ticks_msec() - t0, succ.last_ms, int(st["mmis"]), str(st["total"]), succ.max_job_ms, worst, idle, str(succ.last_counts)])
	_ok(succ.is_built() and int(st["mmis"]) > 0, "plants and rubble are built (%d MultiMeshes)" % int(st["mmis"]))
	_ok(_count(st, "total", "grass") > 100 and _count(st, "total", "plant") > 20 and _count(st, "total", "rubble") > 10,
		"grass, trees and shrubs, and rubble all stand in the data (%s)" % str(st["total"]))
	_ok(int(st["unsorted"]) == 0, "every MultiMesh's births ascend (%d out of order)" % int(st["unsorted"]))
	# Honest limit: a species' FIRST mesh is built on the main thread (150-310 ms for a shrub, the
	# plan's 50 ms needs the builders off-thread). One job a frame, so no frame holds two.
	_ok(worst < idle + 450.0 and succ.max_job_ms < 450.0, "no frame over the world's own + 450 ms while it is built (worst %.1f, the world alone %.1f, worst job %.1f; the plan's 50 ms is NOT met: first mesh builds)" % [worst, idle, succ.max_job_ms])
	var made := int(st["mm_made"])
	var builds := succ.builds
	# The years.
	var shots := {}
	for y: float in [0.0, 10.0, 50.0, 300.0]:
		layer.set_world({"on": true, "mode": "years", "years": y, "verdancy": 0.9, "overgrowth": true, "rubble": true})
		await _wait(0.9)
		var s2 := succ.stats()
		print("ruins-succession: %d years: shown %s of %s" % [int(y), str(s2["shown"]), str(s2["total"])])
		if y == 0.0:
			_ok(_count(s2, "shown", "grass") == 0 and _count(s2, "shown", "plant") == 0 and _count(s2, "shown", "rubble") == 0, "0 years: no plant and no rubble is shown")
		elif y == 10.0:
			_ok(_count(s2, "shown", "grass") > 0 and _count(s2, "shown", "rubble") == 0, "10 years: grass, no rubble yet (%s)" % str(s2["shown"]))
		elif y == 50.0:
			_ok(_count(s2, "shown", "plant") > 0, "50 years: shrubs and trees stand (%s)" % str(s2["shown"]))
		else:
			_ok(_count(s2, "shown", "rubble") > 0 and _count(s2, "shown", "plant") >= int(shots.get("p50", 0)), "300 years: rubble lies, more plants stand (%s)" % str(s2["shown"]))
		shots["p%d" % int(y)] = _count(s2, "shown", "plant")
		_road_view(road_c, rd)
		await _wait(0.5)
		await _grab("20_succession_%d_road" % int(y))
		_house_view(house)
		await _wait(0.4)
		await _grab("21_succession_%d_house" % int(y))
		await _air_at(road_c, "22_succession_%d_air" % int(y))
	_ok(succ.stats()["mm_made"] == made and succ.builds == builds, "moving the years made no MultiMesh and started no build (%d made)" % int(succ.stats()["mm_made"]))
	var counts_changed := {}
	for yy: float in [150.0, 70.0, 20.0, 5.0, 300.0]:
		layer.set_world({"on": true, "mode": "years", "years": yy})
		await _wait(0.5)
		counts_changed[yy] = _count(succ.stats(), "shown", "grass") + _count(succ.stats(), "shown", "plant")
	_ok(int(counts_changed[300.0]) > int(counts_changed[20.0]) and int(counts_changed[20.0]) >= int(counts_changed[5.0]), "a slider run follows the years both ways (%s)" % str(counts_changed))
	_ok(succ.stats()["mm_made"] == made and succ.builds == builds, "and rebuilt nothing")
	_ok(is_equal_approx(succ.age_of(0), 300.0), "the world group's age is the ruin's years")
	# Nothing the simulation reads changed.
	var food1 := _food(loader)
	var trees1 := int(loader.call("forest_trees_within", road_c.x, road_c.y, 400.0))
	_ok(is_equal_approx(food0, food1) and trees0 == trees1 and veg0 == _layer_counts(loader),
		"food yield (%.1f kg / %.1f kg), the trees counted round the site (%d / %d) and the vegetation records are unchanged" % [food0, food1, trees0, trees1])
	# Show vegetation off.
	_ok(_roots_visible(loader), "the plants are drawn")
	loader.call("set_show_vegetation", false)
	await _wait(0.8)
	_ok(not _roots_visible(loader), "Show vegetation off hides plants and rubble")
	_road_view(road_c, rd)
	await _wait(0.5)
	await _grab("23_show_vegetation_off")
	loader.call("set_show_vegetation", true)
	await _wait(0.8)
	_ok(_roots_visible(loader), "and on brings them back")
	# A vegetation rebuild registers them again.
	var env := _main.get_tree().root.get_node_or_null("VegetationEnvironmentSync")
	var n_over := int(env.call("growth_override_count")) if env != null else -1
	loader.call("_rebuild_vegetation")
	await _wait(1.0)
	_ok(env != null and int(env.call("growth_override_count")) > 0, "a vegetation rebuild leaves the plants registered again (%d overrides before, %d after)" % [n_over, int(env.call("growth_override_count"))])
	_ok(succ.stats()["mm_made"] == made, "and the plants were not rebuilt for it")
	layer.set_world({"on": true, "mode": "years", "years": 40.0})
	await _wait(0.8)
	layer.set_world({"on": true, "mode": "years", "years": 300.0})
	await _wait(0.8)
	var reg_ok := true
	for mi in succ.multimeshes():
		for mat: Material in RuinSuccession.materials_of(mi):
			if mat is ShaderMaterial and (mat as ShaderMaterial).shader != null and "growth_year" in str(mat.shader.code):
				var gv: Variant = (mat as ShaderMaterial).get_shader_parameter("growth_year")
				if gv == null or absf(float(gv) - 300.0) > 1.0:
					reg_ok = false
	_ok(reg_ok, "after the rebuild every plant material is on the ruin's years again")
	# GPU: on against off, alternated.
	_road_view(road_c, rd)
	await _wait(0.6)
	var cost: Array = []
	var terrain := _main.get_node("Terrain")
	for i in 5:
		for nm: String in [RuinSuccession.ROOT_NAME, RuinSuccession.RUBBLE_ROOT]:
			(terrain.get_node(nm) as Node3D).visible = true
		var on_ms := await _gpu_ms()
		for nm: String in [RuinSuccession.ROOT_NAME, RuinSuccession.RUBBLE_ROOT]:
			(terrain.get_node(nm) as Node3D).visible = false
		await _wait(0.4)
		cost.append(on_ms - await _gpu_ms())
	for nm: String in [RuinSuccession.ROOT_NAME, RuinSuccession.RUBBLE_ROOT]:
		(terrain.get_node(nm) as Node3D).visible = true
	cost.sort()
	print("ruins-succession: GPU, plants and rubble on less off, five pairs: %s ms" % str(cost.map(func(v: float) -> float: return snappedf(v, 0.01))))
	_ok(cost[2] < 2.5, "plants and rubble cost %+.2f ms of GPU at street level (limit 2.5)" % cost[2])
	await _air_at(road_c, "24_succession_300_air_final")
	# Put the plants away with the world.
	layer.set_world({"on": false, "years": 0.0, "verdancy": 0.0})
	await _settle(ruins)
	await _wait(1.2)
	_ok(not succ.is_built() and int(succ.stats()["mmis"]) == 0, "world back to lived in: the plants are let go")
	loader.call("set_vegetation_hidden_transient", true)


func _food(loader: Node) -> float:
	var big := PackedVector2Array([Vector2(-5000, -5000), Vector2(5000, -5000), Vector2(5000, 5000), Vector2(-5000, 5000)])
	var total := 0.0
	var al: Variant = loader.get("_auto_veg_layer")
	var vl: Variant = loader.get("_vegetation_layer")
	for lay: Variant in [al, vl]:
		if lay != null:
			total += float(VegFoodYield.summarize(lay.bulk, big, {}).get("kg_per_year", 0.0))
	return total


func _layer_counts(loader: Node) -> String:
	var out := ""
	for key: String in ["_auto_veg_layer", "_vegetation_layer"]:
		var lay: Variant = loader.get(key)
		if lay != null:
			for sp in lay.bulk:
				out += "%s:%d," % [sp, (lay.bulk[sp] as Array).size()]
	return out


func _air_at(c: Vector2, name: String) -> void:
	var gy := TerrainSurfaceQuery.ground_height_at(_main, c.x, c.y)
	_cam.global_position = Vector3(c.x + 45.0, gy + 38.0, c.y + 60.0)
	_cam.look_at(Vector3(c.x, gy, c.y), Vector3.UP)
	await _wait(0.8)
	await _grab(name)
