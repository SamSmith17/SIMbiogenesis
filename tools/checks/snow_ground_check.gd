extends RefCounted

## Depth on the ground, the snow skin (F-051 Phase 3), on a REAL world (sandbox, windowed, about two minutes):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/snow_ground_check.gd -Label snow_ground -Timeout 900
## Run it on a mountain world too. UI hidden, a clear sky, the realistic style, the clock held on the date with
## the deepest snow (SGC_DATE=Y-M-D names one; with under 0.3 m on every date a blizzard is previewed instead,
## which lifts the skin 0.35 m at most). A crate and four posts are stood on open ground near by. It asserts:
##   - both skin shaders compile, and the skin is there with its window round the camera;
##   - every vertex of the window stands on the drawn ground: the published ground height against a ray straight
##     down onto the ground's own meshes (hi-res patch, edited tiles, the far ground), within 5 cm, and the lift
##     is never over 0.9 m; the middles of its squares are reported too;
##   - standing still makes no new window, a small step none, a 12 m step exactly one;
##   - the main thread's share of a window step (reading the ground, the upload), and the worker's;
##   - GPU ms with the skin drawn against not drawn, in alternated pairs;
##   - the worst frames while walking 90 m, skin on against off, alternated;
##   - switched off: no mesh, nothing published; in July (no snow here) the same.
## Shots under user://screenshots/snow_ground/: eye level with the posts and crate, the same with the skin off,
## a building's wall edge when a house is near, the skin's rim from 30 m up, the same with the skin off.
## Prints one `snow-ground PASS|FAIL: ...` line per assertion.

const SHADERS := ["res://core/snow/snow_skin.gdshader", "res://core/snow/snow_skin_no_sdfgi.gdshader"]
const DATES := ["2024-4-10", "2019-2-26", "2021-2-13", "2022-12-3", "2024-1-14"]
const DIR := "user://screenshots/snow_ground"
const CLAIM := "snow_ground_check"
const G := preload("res://core/snow/snow_ground.gd")
const GROUND_TOL_M := 0.05
const MAIN_STEP_MAX_MS := 6.0
## The frame the snow first appears in (its grid and shader come with it).
const FIRST_MAX_MS := 10.0
const GPU_MAX_MS := 1.5
const WALK_M := 90.0
const WALK_MPS := 6.0
const WALK_TAIL_MAX_MS := 8.0

var _fails: Array = []
## What the skin's first windows cost (state()["steps"] keeps only the newest).
var _first_steps: Array = []


func _ok(cond: bool, what: String) -> void:
	print("snow-ground %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _date(main: Node, ds: String) -> void:
	var p := ds.split("-")
	main.set("year", int(p[0]))
	main.set("month", int(p[1]))
	main.set("day", int(p[2]))
	main.set("day_time", 12.5)


## The snow's depth at world height `y`, as the skin's own sleep rule reads it.
func _depth(main: Node, snow: Node, y: float) -> float:
	var bands: Node = snow.get("bands")
	if bands != null and bool(bands.call("on")):
		return float(bands.call("depth_at_y", y))
	return float(main.call("get_snow_depth_m"))


## Until the skin's window is round the camera and nothing waits.
func _settle(tree: SceneTree, skin: SnowSkin) -> bool:
	await _secs(tree, 0.7)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 20000:
		if skin.settled() and float((skin.state()["rect"] as Vector4).w) > 0.5:
			return true
		await tree.process_frame
	return false


func _look(cam: Camera3D, from: Vector3, to: Vector3) -> void:
	cam.global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)


func _shot(tree: SceneTree, main: Node, name: String) -> void:
	await _secs(tree, 1.0)
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [DIR, name])


func _gy(loader: Node, p: Vector2) -> float:
	return float(loader.call("ground_height_at", p.x, p.y))


## Open, level ground where the whole skin may lie: the middle of a 16 m square near `eye`.
func _open_ground(loader: Node, snow: Node, skin: SnowSkin, eye: Vector2) -> Vector2:
	var cover: SnowCoverMap = snow.get("cover")
	var mask := skin.clear_mask()
	var o: Vector2 = skin.state()["origin"]
	for k in range(4, 200):
		var at := eye + Vector2.from_angle(float(k) * 2.39996) * 4.0 * sqrt(float(k))
		if absf(at.x - (o.x + 120.0)) > 60.0 or absf(at.y - (o.y + 120.0)) > 60.0:
			continue
		var lo := INF
		var hi := -INF
		var free := true
		for i in 25:
			var p := at + Vector2(float(i % 5) - 2.0, float(i / 5) - 2.0) * 4.0
			var y := _gy(loader, p)
			lo = minf(lo, y)
			hi = maxf(hi, y)
			free = free and G.allowed_at(mask, o, p.x, p.y) > 0.99 and G.allowed_at(mask, o, p.x, p.y, 1) > 0.99
			if cover != null and float((cover.state()["rect"] as Vector4).w) > 0.5:
				free = free and cover.top_at(p.x, p.y) <= SnowCoverMap.NONE
		if free and hi - lo < 1.0:
			return at
	return Vector2.INF


## Four posts and a crate, standing in the snow.
func _things(main: Node, loader: Node, at: Vector2) -> Node3D:
	var terrain := main.get_node("Terrain")
	var props := terrain.get_node_or_null("PlacedProps")
	if props == null:
		props = Node3D.new()
		props.name = "PlacedProps"
		terrain.add_child(props)
	var root := Node3D.new()
	root.name = "SnowGroundCheckThings"
	props.add_child(root)
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.42, 0.30, 0.20)
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(0.70, 0.16, 0.12)
	for k in 5:
		var mi := MeshInstance3D.new()
		var b := BoxMesh.new()
		b.size = Vector3(1.0, 1.0, 1.0) if k == 4 else Vector3(0.14, 2.2, 0.14)
		mi.mesh = b
		mi.material_override = red if k == 4 else wood
		root.add_child(mi)
		var p := at + (Vector2(2.4, 1.0) if k == 4 else Vector2(float(k) * 1.6 - 2.4, -1.0 + 0.5 * float(k % 2)))
		mi.global_position = Vector3(p.x, _gy(loader, p) + b.size.y * 0.5 - 0.05, p.y)
	return root


func _gpu_ms(tree: SceneTree, rid: RID, frames: int) -> float:
	var v: Array = []
	for i in frames:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


## The ground's own meshes a window touches, as [TriangleMesh, inverse transform, is the far ground].
func _ground_meshes(main: Node, o: Vector2) -> Array:
	var out: Array = []
	var terrain := main.get_node("Terrain")
	var win := AABB(Vector3(o.x, -20000.0, o.y), Vector3(G.SPAN_M, 40000.0, G.SPAN_M))
	var list: Array = []
	for nm: String in ["DetailGround", "Ground"]:
		var n := terrain.get_node_or_null(nm) as MeshInstance3D
		if n != null:
			list.append(n)
	var field := terrain.get_node_or_null("HeightField")
	if field != null:
		list.append_array(field.find_children("*", "MeshInstance3D", true, false))
	for mi: MeshInstance3D in list:
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		if not (mi.global_transform * mi.get_aabb()).intersects(win):
			continue
		var tm := mi.mesh.generate_triangle_mesh()
		if tm != null:
			out.append([tm, mi.global_transform.affine_inverse(), mi.name == "Ground", mi.global_transform])
	return out


## The highest drawn ground straight under (x, z); NAN where none is. The far ground counts only outside the
## hi-res patch (inside it, it is hidden under the patch).
func _drawn(meshes: Array, x: float, z: float, in_patch: bool) -> float:
	var best := NAN
	for m: Array in meshes:
		if bool(m[2]) and in_patch:
			continue
		var inv: Transform3D = m[1]
		var hit: Dictionary = (m[0] as TriangleMesh).intersect_ray(inv * Vector3(x, 9000.0, z), inv.basis * Vector3.DOWN)
		if hit.is_empty():
			continue
		var y := ((m[3] as Transform3D) * (hit["position"] as Vector3)).y
		if is_nan(best) or y > best:
			best = y
	return best


## Frame times (ms) while the camera walks WALK_M at WALK_MPS, eye height over the ground.
func _walk(tree: SceneTree, loader: Node, cam: Camera3D, from: Vector2, dir: Vector2) -> Array:
	var out: Array = []
	var t0 := Time.get_ticks_usec()
	var last := t0
	while true:
		await tree.process_frame
		var now := Time.get_ticks_usec()
		out.append(float(now - last) / 1000.0)
		last = now
		var s := float(now - t0) / 1e6 * WALK_MPS
		if s >= WALK_M:
			break
		var p := from + dir * s
		_look(cam, Vector3(p.x, _gy(loader, p) + 1.7, p.y), Vector3(p.x + dir.x * 20.0, _gy(loader, p) + 1.2, p.y + dir.y * 20.0))
	out.sort()
	return out


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var snow: Node = loader.call("snow") if loader != null and loader.has_method("snow") else null
	var skin: SnowSkin = snow.get("skin") if snow != null else null
	_ok(skin != null, "this is a TerrainLoader map with a snow skin")
	if skin == null:
		return {"ok": false, "fails": _fails}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var broken: Array = []
	for path: String in SHADERS:
		var s := load(path) as Shader
		if s == null or RenderingServer.get_shader_parameter_list(s.get_rid()).size() < 6:
			broken.append(path.get_file())
	_ok(broken.is_empty(), "both skin shaders compile (%s)" % str(broken))

	var ts0 := float(main.get("time_scale"))
	var style0 := RenderStylePrefs.style()
	var was := "%d-%d-%d" % [int(main.get("year")), int(main.get("month")), int(main.get("day"))]
	var hour := float(main.get("day_time"))
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var sky: Node = main.find_child("CloudSky", true, false)
	if sky != null:
		sky.call("force_clear")
	main.call("push_clock_claim", CLAIM, {"time_scale": 0.0}, true)
	var src: Camera3D = main.get_viewport().get_camera_3d()
	var eye := src.global_position
	var cam := Camera3D.new()
	cam.fov = 70.0
	cam.far = src.far
	cam.near = src.near
	main.add_child(cam)
	cam.global_transform = src.global_transform
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var vsync := DisplayServer.window_get_vsync_mode()
	var xw: Node = main.get_node_or_null("/root/ExtremeWeather")
	var rid := main.get_viewport().get_viewport_rid()
	var things: Array = []

	await _checks(tree, main, loader, snow, skin, cam, eye, xw, rid, things)

	for t: Node in things:
		if is_instance_valid(t):
			t.queue_free()
	RenderingServer.viewport_set_measure_render_time(rid, false)
	skin.set_shown(true)
	skin.set_enabled(true)
	if xw != null:
		xw.call("clear_forced")
	DisplayServer.window_set_vsync_mode(vsync)
	main.call("pop_clock_claim", CLAIM)
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	if sky != null:
		sky.call("clear_forced")
	_date(main, was)
	main.set("day_time", hour)
	main.set("time_scale", ts0)
	RenderStylePrefs.set_style(style0)
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	print("snow-ground: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


func _checks(tree: SceneTree, main: Node, loader: Node, snow: Node, skin: SnowSkin, cam: Camera3D, eye: Vector3,
		xw: Node, rid: RID, things: Array) -> void:
	var ground_y := _gy(loader, Vector2(eye.x, eye.z))
	_look(cam, Vector3(eye.x, ground_y + 1.7, eye.z), Vector3(eye.x, ground_y + 1.2, eye.z - 20.0))

	# --- the date with the deepest snow here ------------------------------------------------------------------
	var named := OS.get_environment("SGC_DATE")
	var best := ""
	var best_d := 0.0
	for ds: String in ([named] if named != "" else DATES):
		_date(main, ds)
		await _secs(tree, 2.5)
		var d := _depth(main, snow, ground_y)
		print("snow-ground   %s: %.2f m of snow here" % [ds, d])
		if d > best_d:
			best_d = d
			best = ds
		if d >= 0.6:
			break
	var preview := best_d < 0.3
	if best != "":
		_date(main, best)
	if preview:
		print("snow-ground   under 0.3 m on every date: a blizzard is previewed (the skin lifts 0.35 m at most)")
		if xw != null:
			xw.call("force_hazard", "blizzard", 1.0, 6.0)
	await _secs(tree, 2.5)

	# --- the skin is there ------------------------------------------------------------------------------------------
	var made := await _settle(tree, skin)
	var st := skin.state()
	_first_steps = (st["steps"] as Array).duplicate(true)
	print("snow-ground   %s" % str(st))
	_ok(made and bool(st["on"]) and skin.mesh_instance() != null, "with snow lying, the skin has its window (%d made)" % int(st["builds"]))
	if not made:
		return
	var o: Vector2 = st["origin"]
	_ok(o == G.origin_for(Vector2(eye.x, eye.z)), "round the camera, on whole 12 m steps")
	var mi := skin.mesh_instance()
	_ok(mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF and mi.find_children("*", "CollisionObject3D", true, false).is_empty(),
			"it casts no shadow and has no collider")

	# --- every vertex stands on the drawn ground ---------------------------------------------------------------------
	var t0 := Time.get_ticks_msec()
	var meshes := _ground_meshes(main, o)
	var half := float(loader.get("_detail_half_extent")) if not (loader.get("_detail_surface_grid") as PackedFloat32Array).is_empty() else -1.0
	var ground := skin.ground()
	var worst_under := 0.0
	var worst_over := 0.0
	var bad := 0
	var seen := 0
	for j in G.VERTS:
		for i in G.VERTS:
			var x := o.x + float(i) * G.STEP_M
			var z := o.y + float(j) * G.STEP_M
			var real := _drawn(meshes, x, z, absf(x) < half - 0.01 and absf(z) < half - 0.01)
			if is_nan(real):
				continue
			seen += 1
			var d := ground[(j * G.VERTS + i) * 4] - real
			worst_under = minf(worst_under, d)
			worst_over = maxf(worst_over, d)
			bad += 1 if absf(d) > GROUND_TOL_M else 0
		if j % 40 == 0:
			await tree.process_frame
	var mid_under := 0.0
	for j in range(0, G.CELLS, 4):
		for i in range(0, G.CELLS, 4):
			var x := o.x + (float(i) + 0.5) * G.STEP_M
			var z := o.y + (float(j) + 0.5) * G.STEP_M
			var real := _drawn(meshes, x, z, absf(x) < half - 0.01 and absf(z) < half - 0.01)
			if is_nan(real):
				continue
			var k := j * G.VERTS + i
			var mean := (ground[k * 4] + ground[(k + 1) * 4] + ground[(k + G.VERTS) * 4] + ground[(k + G.VERTS + 1) * 4]) * 0.25
			mid_under = minf(mid_under, mean - real)
	print("snow-ground   %d ground meshes, %d of %d vertices over drawn ground, scanned in %d ms; a square's middle is at most %.2f m under the ground it spans" % [
			meshes.size(), seen, G.VERTS * G.VERTS, Time.get_ticks_msec() - t0, -mid_under])
	_ok(seen > G.VERTS * G.VERTS / 2 and bad == 0, "no vertex is under the drawn ground or over it: %.3f m under, %.3f m over at worst, %d of %d past %.0f cm" % [
			-worst_under, worst_over, bad, seen, GROUND_TOL_M * 100.0])
	_ok(G.lift_m(100.0) <= 0.9, "and the lift is never over 0.9 m (%.2f for any depth)" % G.lift_m(100.0))

	# --- posts and a crate in the snow; a wall; the rim ----------------------------------------------------------
	var at := _open_ground(loader, snow, skin, Vector2(eye.x, eye.z))
	_ok(at.is_finite(), "open ground for the posts near by")
	if not at.is_finite():
		at = Vector2(eye.x, eye.z)
	things.append(_things(main, loader, at))
	var gy := _gy(loader, at)
	print("snow-ground   %.2f m of snow at the posts: a lift of %.2f m" % [_depth(main, snow, gy), G.lift_m(_depth(main, snow, gy))])
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var from := Vector3(at.x, gy + 1.7, at.y + 7.0)
	_look(cam, from, Vector3(at.x, gy + 0.5, at.y))
	await _settle(tree, skin)
	await _shot(tree, main, "01_eye_posts")
	skin.set_shown(false)
	await _shot(tree, main, "02_eye_posts_skin_off")
	skin.set_shown(true)

	# GPU: drawn against not drawn, in alternated pairs.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	await _secs(tree, 0.5)
	var on_ms: Array = []
	var off_ms: Array = []
	for i in 6:
		skin.set_shown(true)
		await _gpu_ms(tree, rid, 8)
		on_ms.append(await _gpu_ms(tree, rid, 30))
		skin.set_shown(false)
		await _gpu_ms(tree, rid, 8)
		off_ms.append(await _gpu_ms(tree, rid, 30))
	skin.set_shown(true)
	var diffs: Array = []
	for i in on_ms.size():
		diffs.append(float(on_ms[i]) - float(off_ms[i]))
	diffs.sort()
	var gpu := (float(diffs[2]) + float(diffs[3])) * 0.5
	on_ms.sort()
	off_ms.sort()
	_ok(gpu <= GPU_MAX_MS, "GPU at eye level: %+.2f ms with the skin (median of 6 pairs, %.1f allowed; %.2f on, %.2f off; pairs %+.2f to %+.2f)" % [
			gpu, GPU_MAX_MS, on_ms[3], off_ms[3], diffs[0], diffs[-1]])

	var wall := _nearest_wall(loader, Vector2(at.x, at.y))
	if wall.is_empty():
		print("snow-ground   no house within 100 m: the wall picture is left out")
	else:
		var mid: Vector2 = wall["mid"]
		var out: Vector2 = wall["out"]
		var along := Vector2(-out.y, out.x)
		var stand := mid + out * 5.0 + along * 3.5
		_look(cam, Vector3(stand.x, _gy(loader, stand) + 1.6, stand.y), Vector3(mid.x, _gy(loader, mid) + 0.3, mid.y))
		await _settle(tree, skin)
		var o2: Vector2 = skin.state()["origin"]
		var inside := mid - out * 1.5
		_ok(G.allowed_at(skin.clear_mask(), o2, inside.x, inside.y) < 0.05 and G.allowed_at(skin.clear_mask(), o2, (mid + out * 1.5).x, (mid + out * 1.5).y) > 0.1,
				"no skin inside the nearest house's wall, skin outside it")
		await _shot(tree, main, "03_wall_edge")

	var up := Vector3(at.x, gy + 30.0, at.y + 30.0)
	_look(cam, up, Vector3(at.x, gy, at.y - 60.0))
	await _settle(tree, skin)
	await _shot(tree, main, "04_rim_30m")
	skin.set_shown(false)
	await _shot(tree, main, "05_rim_30m_skin_off")
	skin.set_shown(true)

	# --- standing still, a small step, a 12 m step ----------------------------------------------------------------
	var centre := G.origin_for(Vector2(at.x, at.y)) + Vector2.ONE * G.SPAN_M * 0.5
	_look(cam, Vector3(centre.x, _gy(loader, centre) + 1.7, centre.y), Vector3(centre.x, _gy(loader, centre) + 1.2, centre.y - 20.0))
	await _settle(tree, skin)
	var n0 := int(skin.state()["builds"])
	await _secs(tree, 3.0)
	_ok(int(skin.state()["builds"]) == n0, "standing still makes no new window")
	cam.global_position += Vector3(4.0, 0.0, 0.0)
	await _secs(tree, 2.0)
	_ok(int(skin.state()["builds"]) == n0, "nor does a step of 4 m")
	cam.global_position += Vector3(8.0, 0.0, 0.0)
	await _settle(tree, skin)
	await _secs(tree, 1.5)
	_ok(int(skin.state()["builds"]) == n0 + 1, "a step of 12 m makes exactly one (%d)" % (int(skin.state()["builds"]) - n0))

	# --- what its first appearance costs, and its return ---------------------------------------------------------------
	var first_ms := 0.0
	for s: Dictionary in _first_steps:
		first_ms = maxf(first_ms, float(s["upload_ms"]))
	skin.set_enabled(false)
	await _secs(tree, 1.0)
	skin.set_enabled(true)
	await _settle(tree, skin)
	var back: Array = skin.state()["steps"]
	var back_ms := float((back[-1] as Dictionary)["upload_ms"]) if not back.is_empty() else 0.0
	_ok(first_ms <= FIRST_MAX_MS and back_ms <= FIRST_MAX_MS, "snow appearing takes %.1f ms of the main thread the first time, %.1f when it comes back (%.0f allowed)" % [first_ms, back_ms, FIRST_MAX_MS])

	# --- what a window step costs --------------------------------------------------------------------------------------
	for k in 6:
		cam.global_position += Vector3(0.0, 0.0, -12.0)
		await _settle(tree, skin)
	var main_ms := 0.0
	var read_ms := 0.0
	var up_ms := 0.0
	var work_ms := 0.0
	var src_ms := 0.0
	var steps: Array = skin.state()["steps"]
	for s: Dictionary in steps.slice(maxi(steps.size() - 6, 0)):
		main_ms = maxf(main_ms, float(s["gather_ms"]) + float(s["upload_ms"]))
		read_ms = maxf(read_ms, float(s["gather_ms"]))
		up_ms = maxf(up_ms, float(s["upload_ms"]))
		work_ms = maxf(work_ms, float(s["build_ms"]))
	for s: Dictionary in steps:
		src_ms = maxf(src_ms, float(s["sources_ms"]))
	_ok(main_ms <= MAIN_STEP_MAX_MS, "a window step takes %.2f ms of the main thread at worst (reading the ground %.2f, the upload %.2f; %.0f allowed), %.0f ms on a worker" % [
			main_ms, read_ms, up_ms, MAIN_STEP_MAX_MS, work_ms])
	print("snow-ground   listing what stands on the ground took %.1f ms (only when it changes)" % src_ms)

	# --- walking -------------------------------------------------------------------------------------------------------------
	var p0 := Vector2(cam.global_position.x, cam.global_position.z)
	var runs := {true: [], false: []}
	for k in 4:
		var drawn := k % 2 == 0
		skin.set_enabled(drawn)
		_look(cam, Vector3(p0.x, _gy(loader, p0) + 1.7, p0.y), Vector3(p0.x + 20.0, _gy(loader, p0) + 1.2, p0.y))
		await _secs(tree, 2.0)
		var dir := Vector2(1.0, 0.0) if k < 2 else Vector2(-1.0, 0.0)
		var ms := await _walk(tree, loader, cam, p0 if k < 2 else p0 + Vector2(WALK_M, 0.0), dir)
		(runs[drawn] as Array).append([ms[ms.size() / 2], ms[int(float(ms.size()) * 0.99)], ms[-1]])
	skin.set_enabled(true)
	var tail := 0.0
	for k in 2:
		var a: Array = runs[true][k]
		var b: Array = runs[false][k]
		tail = maxf(tail, float(a[1]) - float(b[1]))
		print("snow-ground   walk %d: median %.1f / %.1f ms, slowest hundredth %.1f / %.1f, worst frame %.1f / %.1f (skin on / off)" % [k + 1, a[0], b[0], a[1], b[1], a[2], b[2]])
	_ok(tail < WALK_TAIL_MAX_MS, "walking 90 m: the slowest hundredth of frames is %+.1f ms with the skin (under %.0f)" % [tail, WALK_TAIL_MAX_MS])

	# --- off, and no snow ----------------------------------------------------------------------------------------------------
	skin.set_enabled(false)
	await _secs(tree, 1.5)
	var off := skin.state()
	_ok(skin.mesh_instance() == null and (off["rect"] as Vector4).w == 0.0 and not bool(off["busy"]), "switched off: no mesh, nothing published, nothing working")
	skin.set_enabled(true)
	if xw != null:
		xw.call("clear_forced")
	_date(main, "2023-7-20")
	await _secs(tree, 4.0)
	var summer := _depth(main, snow, _gy(loader, p0) + 300.0)
	if summer < 0.1 and not bool(snow.get("force_on")):
		var n1 := int(skin.state()["builds"])
		await _secs(tree, 2.0)
		_ok(skin.mesh_instance() == null and int(skin.state()["builds"]) == n1, "in July, with no snow: no mesh and no work")
	else:
		print("snow-ground   snow lies here in July (%.2f m): the no-snow check is left out" % summer)


## The wall of the nearest mapped house: {mid, out (unit, away from the house)}; {} with none within 100 m.
func _nearest_wall(loader: Node, at: Vector2) -> Dictionary:
	var best := {}
	var best_d := 100.0
	for b: Variant in (loader.call("get_osm_buildings") as Array):
		if not (b is Dictionary) or not ((b as Dictionary).get("points") is PackedVector2Array):
			continue
		var pts: PackedVector2Array = (b as Dictionary)["points"]
		if pts.size() < 3:
			continue
		var c := Vector2.ZERO
		for p in pts:
			c += p
		c /= float(pts.size())
		if c.distance_to(at) >= best_d:
			continue
		var edge := -1
		var edge_d := INF
		for k in pts.size():
			var m := (pts[k] + pts[(k + 1) % pts.size()]) * 0.5
			if pts[k].distance_to(pts[(k + 1) % pts.size()]) > 3.0 and m.distance_to(at) < edge_d:
				edge_d = m.distance_to(at)
				edge = k
		if edge < 0:
			continue
		var mid := (pts[edge] + pts[(edge + 1) % pts.size()]) * 0.5
		best_d = c.distance_to(at)
		best = {"mid": mid, "out": (mid - c).normalized()}
	return best
