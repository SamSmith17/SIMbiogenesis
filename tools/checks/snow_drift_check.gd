extends RefCounted

## Drifts and the melt look (F-051 Phase 5) on a REAL world (sandbox, windowed, about two to three minutes):
##   tools\harness.ps1 -World <one with deep snow> -RunScript res://tools/checks/snow_drift_check.gd -Label snow_drift -Timeout 400
## Walton has no snow on its dates. UI hidden, a clear sky, the realistic style, the clock held on the date with
## the deepest snow (SDC_DATE=Y-M-D names one). A block the size of a container (8 x 2.4 x 2.5 m) is stood on open ground,
## running north to south, and a wind and a melt are FORCED through SnowBandRuntime.set_look_override (the weather's own
## are put back at the end). It asserts:
##   - the two skin shaders and the two ground shaders compile (they all changed);
##   - a forced west wind reaches the shaders' table, and by the CPU's twin of the skin's rule the drift lies
##     east of the wall and none west of it, with the scoured strip on the west side;
##   - the picture east of the wall changes with the drift on against off, by more than two off pictures differ;
##   - no wind: no drift; the cover map switched off, or in its plain mode: no drift and nothing breaks;
##   - a forced melt reaches the table and the snow in the picture is darker than dry snow;
##   - the bands switched off: no wetness, no drift;
##   - the same date read again after another date gives the same wetness and drift (it scrubs);
##   - a ploughed edge near by has its bank (left out with no road in the window);
##   - GPU ms with a wind and a melt forced against none, in alternated pairs.
## Shots under user://screenshots/snow_drift/: the wall with the drift on, off, dry snow, wet snow, a ploughed edge.
## Prints one `snow-drift PASS|FAIL: ...` line per assertion.
## NOT covered: how good the drift, the wet snow and the bank LOOK (the pictures are for that), slush on a road
## (no assertion, only the ploughed-edge picture with the melt on), the far hold map's lean.

const SHADERS := ["res://core/snow/snow_skin.gdshader", "res://core/snow/snow_skin_no_sdfgi.gdshader",
		"res://core/terrain/terrain_detail.gdshader", "res://core/terrain/terrain_detail_no_sdfgi.gdshader"]
const DATES := ["2024-1-14", "2019-2-26", "2021-2-13", "2022-12-3", "2024-4-10"]
const DIR := "user://screenshots/snow_drift"
const CLAIM := "snow_drift_check"
const G := preload("res://core/snow/snow_ground.gd")
const WALL_LEN_M := 8.0
const WALL_H_M := 2.5
## As wide as a shipping container: the cover map drops anything one texel (0.5 m) thin, so a thin wall makes no drift.
const WALL_T_M := 2.4
const GPU_MAX_MS := 0.5

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("snow-drift %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _gy(loader: Node, p: Vector2) -> float:
	return float(loader.call("ground_height_at", p.x, p.y))


func _look(cam: Camera3D, from: Vector3, to: Vector3) -> void:
	cam.global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)


func _shot(tree: SceneTree, main: Node, name: String) -> Image:
	await _secs(tree, 1.2)
	var img := main.get_viewport().get_texture().get_image()
	if name != "":
		img.save_png("%s/%s.png" % [DIR, name])
	return img


## Until the skin's window is round the camera and nothing waits.
func _settle(tree: SceneTree, skin: SnowSkin, cover: SnowCoverMap) -> bool:
	await _secs(tree, 0.8)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 25000:
		if skin.settled() and float((skin.state()["rect"] as Vector4).w) > 0.5 and (cover == null or cover.settled()):
			return true
		await tree.process_frame
	return false


## Open, level ground where the whole skin may lie, near `eye`.
func _open_ground(loader: Node, skin: SnowSkin, cover: SnowCoverMap, eye: Vector2) -> Vector2:
	var mask := skin.clear_mask()
	var o: Vector2 = skin.state()["origin"]
	for k in range(4, 220):
		var at := eye + Vector2.from_angle(float(k) * 2.39996) * 4.0 * sqrt(float(k))
		if absf(at.x - (o.x + 120.0)) > 55.0 or absf(at.y - (o.y + 120.0)) > 55.0:
			continue
		var lo := INF
		var hi := -INF
		var free := true
		for i in 49:
			var p := at + Vector2(float(i % 7) - 3.0, float(i / 7) - 3.0) * 3.0
			var y := _gy(loader, p)
			lo = minf(lo, y)
			hi = maxf(hi, y)
			free = free and G.allowed_at(mask, o, p.x, p.y) > 0.99 and G.allowed_at(mask, o, p.x, p.y, 1) > 0.99
			if cover != null and float((cover.state()["rect"] as Vector4).w) > 0.5:
				free = free and cover.top_at(p.x, p.y) <= SnowCoverMap.NONE
		if free and hi - lo < 0.8:
			return at
	return Vector2.INF


## A wall running north to south, its middle at `at`.
func _wall(main: Node, loader: Node, at: Vector2) -> Node3D:
	var terrain := main.get_node("Terrain")
	var props := terrain.get_node_or_null("PlacedProps")
	if props == null:
		props = Node3D.new()
		props.name = "PlacedProps"
		terrain.add_child(props)
	var root := Node3D.new()
	root.name = "SnowDriftCheckWall"
	props.add_child(root)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.45, 0.33, 0.24)
	var mi := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = Vector3(WALL_T_M, WALL_H_M + 0.3, WALL_LEN_M)
	mi.mesh = b
	mi.material_override = mat
	root.add_child(mi)
	mi.global_position = Vector3(at.x, _gy(loader, at) + WALL_H_M * 0.5 - 0.15, at.y)
	return root


## Mean difference of two pictures in a box round where a world point is seen, 0..1.
func _diff_at(a: Image, b: Image, cam: Camera3D, p: Vector3, half_px: int) -> float:
	var v := cam.get_viewport().get_visible_rect().size
	var c := Vector2i(cam.unproject_position(p) / v * Vector2(a.get_size()))
	var sum := 0.0
	var n := 0
	for y in range(-half_px, half_px + 1, 2):
		for x in range(-half_px, half_px + 1, 2):
			var q := c + Vector2i(x, y)
			if q.x >= 0 and q.y >= 0 and q.x < a.get_width() and q.y < a.get_height() and q.x < b.get_width() and q.y < b.get_height():
				sum += absf(a.get_pixelv(q).get_luminance() - b.get_pixelv(q).get_luminance())
				n += 1
	return sum / float(maxi(n, 1))


## Mean brightness of the middle of a picture, 0..1.
func _luma_mid(img: Image) -> float:
	var sum := 0.0
	var n := 0
	for y in range(img.get_height() * 3 / 8, img.get_height() * 5 / 8, 4):
		for x in range(img.get_width() * 3 / 8, img.get_width() * 5 / 8, 4):
			sum += img.get_pixel(x, y).get_luminance()
			n += 1
	return sum / float(maxi(n, 1))


func _gpu_ms(tree: SceneTree, rid: RID, frames: int) -> float:
	var v: Array = []
	for i in frames:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


## The highest thing over (x, z) as the skin's shader may use it: the drawn cover map only.
func _top_fn(cover: SnowCoverMap) -> Callable:
	return func(x: float, z: float) -> float:
		if cover == null or absf(float((cover.state()["rect"] as Vector4).w) - 1.0) > 0.5:
			return SnowCoverMap.NONE
		return cover.top_at(x, z)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var snow: Node = loader.call("snow") if loader != null and loader.has_method("snow") else null
	var skin: SnowSkin = snow.get("skin") if snow != null else null
	var bands: SnowBandRuntime = snow.get("bands") if snow != null else null
	var cover: SnowCoverMap = snow.get("cover") if snow != null else null
	_ok(skin != null and bands != null, "this is a TerrainLoader map with a snow skin and bands")
	if skin == null or bands == null:
		return {"ok": false, "fails": _fails}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var broken: Array = []
	for path: String in SHADERS:
		var s := load(path) as Shader
		if s == null or RenderingServer.get_shader_parameter_list(s.get_rid()).size() < 6:
			broken.append(path.get_file())
	_ok(broken.is_empty(), "the skin's and the ground's shaders compile (%s)" % str(broken))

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
	var rid := main.get_viewport().get_viewport_rid()
	var things: Array = []

	# The forest is laid out again when the date moves: other trees between two pictures would be measured.
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", true)
	await _checks(tree, main, loader, snow, skin, bands, cover, cam, eye, rid, things)
	if loader.has_method("set_vegetation_hidden_transient"):
		loader.call("set_vegetation_hidden_transient", false)

	for t: Node in things:
		if is_instance_valid(t):
			t.queue_free()
	RenderingServer.viewport_set_measure_render_time(rid, false)
	bands.set_look_override({})
	snow.call("set_bands_enabled", true)
	if cover != null:
		cover.mode_override = ""
		cover.set_enabled(true)
	skin.set_shown(true)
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
	print("snow-drift: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


func _checks(tree: SceneTree, main: Node, loader: Node, snow: Node, skin: SnowSkin, bands: SnowBandRuntime,
		cover: SnowCoverMap, cam: Camera3D, eye: Vector3, rid: RID, things: Array) -> void:
	var ground_y := _gy(loader, Vector2(eye.x, eye.z))
	_look(cam, Vector3(eye.x, ground_y + 1.7, eye.z), Vector3(eye.x, ground_y + 1.2, eye.z - 20.0))

	# --- the date with the deepest snow here ------------------------------------------------------------------
	var named := OS.get_environment("SDC_DATE")
	var best := ""
	var best_d := 0.0
	for ds: String in ([named] if named != "" else DATES):
		_date(main, ds)
		await _secs(tree, 2.5)
		var d := bands.depth_at_y(ground_y) if bands.on() else 0.0
		print("snow-drift   %s: %.2f m of snow here by the bands" % [ds, d])
		if d > best_d:
			best_d = d
			best = ds
		if d >= 0.6:
			break
	_ok(best != "" and best_d >= 0.35, "a date with the bands on and at least 0.35 m of snow here (%s, %.2f m); name one with SDC_DATE" % [best, best_d])
	if best == "" or best_d < 0.35:
		return
	_date(main, best)
	await _secs(tree, 2.0)
	var made := await _settle(tree, skin, cover)
	_ok(made and skin.mesh_instance() != null, "the skin has its window")
	if not made:
		return

	# --- the same date again gives the same wetness and drift ----------------------------------------------------
	var a0: Dictionary = bands.state()
	_date(main, DATES[1] if best != DATES[1] else DATES[0])
	await _secs(tree, 2.0)
	_date(main, best)
	await _secs(tree, 2.0)
	var a1: Dictionary = bands.state()
	_ok((a0["wet"] as PackedFloat32Array) == (a1["wet"] as PackedFloat32Array) and (a0["drift"] as PackedFloat32Array) == (a1["drift"] as PackedFloat32Array)
			and (a0["wet"] as PackedFloat32Array).size() == 48, "another date and back: the same wetness and drift")
	print("snow-drift   the weather's own here: wetness %.2f, drift %s" % [bands.wet_at_y(ground_y), str(bands.drift_at_y(ground_y))])

	# --- a wall, and a forced west wind ----------------------------------------------------------------------------
	var at := _open_ground(loader, skin, cover, Vector2(eye.x, eye.z))
	_ok(at.is_finite(), "open ground for the wall near by")
	if not at.is_finite():
		return
	things.append(_wall(main, loader, at))
	var gy := _gy(loader, at)
	var from := Vector3(at.x + 4.5, gy + 2.6, at.y + WALL_LEN_M * 0.5 + 6.0)
	_look(cam, from, Vector3(at.x + 1.5, gy + 0.3, at.y))
	if cover != null:
		cover.redraw_now()
	await _settle(tree, skin, cover)
	var drawn := cover != null and absf(float((cover.state()["rect"] as Vector4).w) - 1.0) < 0.5
	if cover != null:
		print("snow-drift   the block stands %.2f m over the ground in the cover map" % (cover.top_at(at.x, at.y) - gy))
	print("snow-drift   the cover map is %s" % (str(cover.state()["mode"]) if cover != null else "not there"))
	var half := WALL_T_M * 0.5
	var east := Vector3(at.x + half + 1.0, gy, at.y)
	var west := Vector3(at.x - half - 2.2, gy, at.y)
	var top := _top_fn(cover)

	bands.set_look_override({"wet": 0.0, "drift": Vector2.ZERO})
	await _secs(tree, 0.6)
	_ok(bands.drift_at_y(gy).length() < 0.001 and G.drift_at(top, east.x, east.z, gy, bands.drift_at_y(gy)) == Vector2.ZERO,
			"no wind: no drift")
	var off_a := await _shot(tree, main, "02_wall_drift_off")
	var off_b := await _shot(tree, main, "")
	bands.set_look_override({"wet": 0.0, "drift": Vector2(1.0, 0.0)})
	await _secs(tree, 0.6)
	var dv := bands.drift_at_y(gy)
	_ok(dv.distance_to(Vector2(1.0, 0.0)) < 0.01, "a forced west wind is in the table (%s)" % str(dv))
	var on_a := await _shot(tree, main, "01_wall_drift_on")
	if drawn:
		var de := G.drift_at(top, east.x, east.z, gy, dv)
		var dw := G.drift_at(top, west.x, west.z, gy, dv)
		var ds := G.drift_at(top, at.x - half - 0.4, at.y, gy, dv)
		_ok(de.x > 0.2 and dw.x == 0.0, "the drift lies east of the wall (%.2f m deeper) and none west of it (%.2f)" % [de.x, dw.x])
		_ok(ds.y > 0.5 and de.y == 0.0, "the scoured strip is on the west side (%.2f there, %.2f east)" % [ds.y, de.y])
		# Where the snow meets the block's east face: snow against snow hardly shows.
		var foot := Vector3(at.x + half + 0.02, gy + 0.75, at.y + 2.0)
		var noise := _diff_at(off_a, off_b, cam, foot, 40)
		var seen := _diff_at(on_a, off_a, cam, foot, 40)
		_ok(seen > noise * 2.0 + 0.002, "east of the wall the picture changes with the drift (%.4f against %.4f between two pictures without)" % [seen, noise])
	else:
		print("snow-drift   the cover map is not drawn from above here: the skin makes no drift (as it should); the drift pictures show none")
		_ok(G.drift_at(top, east.x, east.z, gy, dv) == Vector2.ZERO, "with no drawn cover map there is no drift")

	# --- the cover map off, then its plain mode: no drift, nothing breaks ---------------------------------------------
	if cover != null:
		cover.set_enabled(false)
		await _secs(tree, 1.5)
		_ok(float((cover.state()["rect"] as Vector4).w) < 0.5 and G.drift_at(top, east.x, east.z, gy, dv) == Vector2.ZERO
				and skin.mesh_instance() != null, "the cover map switched off: no drift, the skin still stands")
		cover.set_enabled(true)
		cover.mode_override = "cpu"
		cover.redraw_now()
		await _settle(tree, skin, cover)
		_ok(G.drift_at(top, east.x, east.z, gy, dv) == Vector2.ZERO and skin.mesh_instance() != null,
				"the plain cover map (%s, w %.0f): no drift, the skin still stands" % [str(cover.state()["mode"]), float((cover.state()["rect"] as Vector4).w)])
		cover.mode_override = ""
		cover.redraw_now()
		await _settle(tree, skin, cover)

	# --- dry snow against wet snow ------------------------------------------------------------------------------------------
	var open := Vector2(at.x + 9.0, at.y)
	var oy := _gy(loader, open)
	_look(cam, Vector3(open.x, oy + 6.0, open.y + 6.0), Vector3(open.x, oy, open.y))
	bands.set_look_override({"wet": 0.0, "drift": Vector2.ZERO})
	await _settle(tree, skin, cover)
	var dry := await _shot(tree, main, "03_dry_snow")
	bands.set_look_override({"wet": 1.0, "drift": Vector2.ZERO})
	await _secs(tree, 0.6)
	_ok(absf(bands.wet_at_y(oy) - 1.0) < 0.01, "a forced melt is in the table (%.2f)" % bands.wet_at_y(oy))
	var wet := await _shot(tree, main, "04_wet_snow")
	var ld := _luma_mid(dry)
	var lw := _luma_mid(wet)
	_ok(lw < ld * 0.985, "wet snow is darker in the picture than dry snow (%.3f against %.3f)" % [lw, ld])

	# --- a ploughed edge --------------------------------------------------------------------------------------------------------
	var mask := skin.clear_mask()
	var o: Vector2 = skin.state()["origin"]
	var edge := Vector2.INF
	var edge_d := INF
	for j in range(8, G.VERTS - 8):
		for i in range(8, G.VERTS - 8):
			var p := o + Vector2(float(i), float(j)) * G.STEP_M
			if p.distance_to(open) < edge_d and G.bank_at(mask, o, p.x, p.y) >= 0.6:
				edge_d = p.distance_to(open)
				edge = p
	if edge.is_finite() and edge_d < 90.0:
		var ey := _gy(loader, edge)
		_ok(G.bank_at(mask, o, edge.x, edge.y) >= 0.6 and G.allowed_at(mask, o, edge.x, edge.y) > 0.9,
				"a ploughed edge %.0f m off has its bank (%.2f)" % [edge_d, G.bank_at(mask, o, edge.x, edge.y)])
		_look(cam, Vector3(edge.x + 5.0, ey + 2.2, edge.y + 5.0), Vector3(edge.x, ey + 0.2, edge.y))
		await _settle(tree, skin, cover)
		await _shot(tree, main, "05_ploughed_edge_wet")
		bands.set_look_override({"wet": 0.0, "drift": Vector2.ZERO})
		await _shot(tree, main, "06_ploughed_edge_dry")
	else:
		print("snow-drift   no ploughed road within 90 m in the skin's window: the bank is left out")

	# --- the bands off: nothing of it ----------------------------------------------------------------------------------------
	bands.set_look_override({"wet": 1.0, "drift": Vector2(1.0, 0.0)})
	snow.call("set_bands_enabled", false)
	await _secs(tree, 1.0)
	_ok(not bands.on() and bands.wet_at_y(oy) == 0.0 and bands.drift_at_y(oy) == Vector2.ZERO, "the bands switched off: no wetness, no drift")
	snow.call("set_bands_enabled", true)
	await _secs(tree, 1.0)

	# --- what it costs --------------------------------------------------------------------------------------------------------------
	_look(cam, from, Vector3(at.x + 1.5, gy + 0.3, at.y))
	await _settle(tree, skin, cover)
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var with: Array = []
	var without: Array = []
	var diffs: Array = []
	for k in 6:
		for half_i in 2:
			var on := (half_i == 0) == (k % 2 == 0)
			bands.set_look_override({"wet": 1.0 if on else 0.0, "drift": Vector2(1.0, 0.0) if on else Vector2.ZERO})
			await _secs(tree, 0.5)
			(with if on else without).append(snappedf(await _gpu_ms(tree, rid, 40), 0.01))
		diffs.append(float(with[k]) - float(without[k]))
	diffs.sort()
	var more := (float(diffs[2]) + float(diffs[3])) * 0.5
	print("snow-drift   GPU ms with a wind and a melt %s, with none %s" % [str(with), str(without)])
	_ok(more < GPU_MAX_MS, "a wind and a melt cost %.2f ms of GPU more than none (under %.1f; the plan's budget is 0.15)" % [more, GPU_MAX_MS])
