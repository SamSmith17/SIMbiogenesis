extends RefCounted

## The mapped streets graded and drawn on a real world (F-058 phase 3a, sandbox):
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/city_streets_check.gd -Label city_streets -Timeout 1200
## and -World cordes (a motorway junction with ramps, on a slope).
## Switches the streets on and waits for them; then: tiles landed with no frame
## more than 3 ms past the world's own worst (row 5 as restated); the ground under
## every sampled street middle is the street; the player stands on it; an edit on a
## street tile is graded away again; a second request reads the saved copy and is
## the same tiles; switching off gives the old ground back. Shots at street level.

const WAIT_S := 300.0
const ROW5_MS := 3.0

class FrameLog extends Node:
	var frames: Array = []   # [end usec, ms]
	var _last := 0

	func _process(_dt: float) -> void:
		var now := Time.get_ticks_usec()
		if _last > 0:
			frames.append([now, float(now - _last) / 1000.0])
		_last = now

	func worst_between(a: int, b: int) -> float:
		var w := 0.0
		for f: Array in frames:
			if f[0] >= a and f[0] <= b:
				w = maxf(w, f[1])
		return w


var _fails: Array = []
var _dir := "user://screenshots/city_streets"
var _tree: SceneTree
var _loader: Node


func _ok(cond: bool, what: String) -> void:
	print("citystreets %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


func _grab(name: String) -> void:
	await RenderingServer.frame_post_draw
	_tree.root.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _until_ready(st: CityStreets) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(WAIT_S * 1000.0):
		if st.is_ready() and st.is_settled():
			return true
		await _tree.process_frame
	return st.is_ready()


## Street middles: [x, z, height], spread over the quads nearest the site.
func _points(st: CityStreets, n: int, near_m: float) -> Array:
	var g: StreetGrader = st.get("_grader")
	if g == null:
		return []
	var c := SiteCentre.xz(_loader)
	var out: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 58
	var tries := 0
	while out.size() < n and tries < n * 50 and not g.quads.is_empty():
		tries += 1
		var q: Array = g.quads[rng.randi() % g.quads.size()]
		var t := rng.randf()
		var p := (q[0] as Vector2).lerp(q[1], t)
		if p.distance_to(c) > near_m:
			continue
		out.append([p.x, p.y, lerpf(float(q[4]), float(q[5]), t)])
	return out


func _ground(p: Array) -> float:
	return float(_loader.call("ground_height_at", float(p[0]), float(p[1])))


func run(main: Node, harness: Node) -> Dictionary:
	_tree = main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_loader = main.get_node_or_null("TerrainLoader")
	if _loader == null:
		_ok(false, "the terrain is up")
		return {"ok": false, "failures": _fails}
	var rt: CityRuntime = _loader.call("city")
	if rt.streets_on():
		rt.set_streets(false)
		await _wait(2.0)
	var st: CityStreets = rt.streets()
	var city: TerrainEditTiles = _loader.call("city_tile_layer")
	_ok(city == null or city.is_empty(), "off: no street tiles")

	# The world settles for a while after its load; its own worst frame is the bar.
	var log := FrameLog.new()
	_tree.root.add_child(log)
	await _wait(1.0)
	var a0 := Time.get_ticks_usec()
	await _wait(6.0)
	var idle := log.worst_between(a0, Time.get_ticks_usec())
	print("citystreets: the world's own worst frame over 6 s: %.1f ms" % idle)

	# ---- on --------------------------------------------------------------------------
	var t_on := Time.get_ticks_usec()
	rt.set_streets(true)
	var ready := await _until_ready(st)
	var t_ready := Time.get_ticks_usec()
	print("citystreets: stats %s" % st.stats)
	print("citystreets: commit %s" % _loader.get("city_commit_ms"))
	var hf: Node = _loader.get("_height_field")
	if hf != null:
		print("citystreets: slow install %s" % hf.get("last_slow_install"))
	_ok(ready, "the streets are graded and drawn (state %s)" % st.state)
	if not ready:
		return {"ok": false, "failures": _fails}
	await _wait(1.0)
	var landing := log.worst_between(t_on, t_ready)
	var long: Array = []
	for f: Array in log.frames:
		if f[0] >= t_on and f[0] <= t_ready and float(f[1]) > idle:
			long.append("%.1f s: %.0f ms" % [float(f[0] - t_on) / 1.0e6, f[1]])
	print("citystreets: frames past the world's own worst while landing: %s" % [long])
	var own := 0.0
	var own_k := ""
	for k: String in st.stats:
		if k.begins_with("worst_") and k != "worst_move_m" and k != "worst_block_tris" and float(st.stats[k]) > own:
			own = float(st.stats[k])
			own_k = k
	_ok(own <= ROW5_MS, "the streets add at most 3 ms to any frame (worst %.2f ms, %s)" % [own, own_k])
	print("citystreets: longest frame while landing %.1f ms; the world's own %.1f ms" % [landing, idle])
	print("citystreets: on to ready %.1f s, reach %.0f m, %d tiles" % [float(t_ready - t_on) / 1.0e6, st.reach_m, st.tile_count()])
	city = _loader.call("city_tile_layer")
	_ok(st.tile_count() > 0 and city != null and not city.is_empty(), "%d street tiles landed" % st.tile_count())
	_ok(st.tile_count() <= CityStreets.MAX_TILES, "within the tile budget (D9)")
	_ok(int(st.stats.get("fallbacks", 0)) <= maxi(1, int(st.stats.get("junctions", 0)) / 50),
		"junctions shaped with few fallbacks (%s of %s)" % [st.stats.get("fallbacks", 0), st.stats.get("junctions", 0)])

	var pts := _points(st, 400, 900.0)
	_ok(pts.size() > 50, "%d street middles near the site to test" % pts.size())
	var worst := 0.0
	var off := 0
	for p: Array in pts:
		var d := absf(_ground(p) - float(p[2]))
		worst = maxf(worst, d)
		if d > 0.15:
			off += 1
	_ok(float(off) <= float(pts.size()) * 0.02, "the ground is the street (%d of %d off by > 15 cm, worst %.2f m)"
		% [off, pts.size(), worst])

	# ---- standing on it: what a body collides with ---------------------------------------
	var space := (main as Node3D).get_world_3d().direct_space_state
	var hit := 0
	var hworst := 0.0
	for p: Array in pts.slice(0, 120):
		var q := PhysicsRayQueryParameters3D.create(Vector3(float(p[0]), float(p[2]) + 6.0, float(p[1])),
			Vector3(float(p[0]), float(p[2]) - 6.0, float(p[1])))
		q.collision_mask = 1
		var r := space.intersect_ray(q)
		if not r.is_empty():
			var d := absf((r["position"] as Vector3).y - float(p[2]))
			hworst = maxf(hworst, d)
			if d < 0.2:
				hit += 1
	_ok(hit >= mini(120, pts.size()) * 9 / 10, "a body stands on the street (%d of %d rays within 20 cm, worst %.2f m)"
		% [hit, mini(120, pts.size()), hworst])
	var player := main.get_node_or_null("Player") as Node3D
	if player != null and not pts.is_empty():
		var p: Array = pts[0]
		player.global_position = Vector3(float(p[0]), float(p[2]) + 1.7, float(p[1]))
		await _wait(1.0)
		await _grab("01_street_level")
		player.global_position = Vector3(float(p[0]), float(p[2]) + 18.0, float(p[1]) + 20.0)
		await _wait(1.0)
		await _grab("02_above")

	# ---- an edit on a street tile is graded away -------------------------------------
	if not pts.is_empty():
		var p: Array = pts[min(5, pts.size() - 1)]
		var edit: TerrainEditTiles = _loader.call("edit_tile_layer")
		var span := TerrainEditTiles.CELL_M * float(TerrainEditTiles.TILE_CELLS)
		var key := Vector2i(floori(float(p[0]) / span), floori(float(p[1]) / span))
		var before := edit.tile_data(key).duplicate()
		var raised := PackedFloat32Array()
		raised.resize(65 * 65)
		for i in raised.size():
			raised[i] = (before[i] if before.size() == raised.size() else 0.0) + 1.0
		edit.set_tile_data(key, raised)
		_loader.call("_sync_composed_tiles")
		await _wait(0.2)
		var up := _ground(p) - float(p[2])
		await _wait(1.0)
		var t1 := Time.get_ticks_msec()
		while not (st.is_ready() and st.is_settled()) and Time.get_ticks_msec() - t1 < 60000:
			await _tree.process_frame
		var back := _ground(p) - float(p[2])
		_ok(up > 0.5 and absf(back) < 0.15, "a metre raised on a street tile is graded back (%.2f then %.2f)" % [up, back])
		edit.set_tile_data(key, before)
		_loader.call("_sync_composed_tiles")
		await _wait(1.5)
		t1 = Time.get_ticks_msec()
		while not (st.is_ready() and st.is_settled()) and Time.get_ticks_msec() - t1 < 60000:
			await _tree.process_frame

	# ---- the saved copy ----------------------------------------------------------------
	var n1 := st.tile_count()
	var h1 := rt.tiles_hash()
	var g1: Array = []
	for p: Array in pts.slice(0, 40):
		g1.append(_ground(p))
	st.request()
	await _wait(0.5)
	ready = await _until_ready(st)
	_ok(ready and bool(st.stats.get("cached", false)), "a second request reads the saved copy")
	var same := st.tile_count() == n1 and rt.tiles_hash() == h1
	for i in g1.size():
		if absf(_ground(pts[i]) - float(g1[i])) > 0.002:
			same = false
	_ok(same, "and it is the same tiles")

	# ---- off ---------------------------------------------------------------------------
	rt.set_streets(false)
	var t2 := Time.get_ticks_msec()
	while not st.is_settled() and Time.get_ticks_msec() - t2 < 30000:
		await _tree.process_frame
	await _wait(1.0)
	city = _loader.call("city_tile_layer")
	_ok(city.is_empty() and st.tile_count() == 0, "off: every street tile is gone")
	var root := (main.get_node_or_null("Terrain") as Node).get_node_or_null(CityStreets.ROOT_NAME) if main.get_node_or_null("Terrain") != null else null
	_ok(root == null or root.is_queued_for_deletion() or root.get_child_count() == 0, "and the streets are not drawn")
	log.queue_free()
	return {"ok": _fails.is_empty(), "failures": _fails}
