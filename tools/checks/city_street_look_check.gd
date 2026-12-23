extends RefCounted

## The look of the mapped streets on a real world (F-058 phase 3b, sandbox):
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/city_street_look_check.gd -Label city_street_look -Timeout 1200
## and -World cordes (a motorway junction, painted roads).
## Switches the streets on and waits for them; asserts the street shader compiled
## and has the look's inputs; then, with every panel hidden, the realistic style
## and its own camera, shoots a painted road from 2 m, 12 m, 60 m and 200 m at
## noon, and at dusk, wet, in snow, 60 years ruined, under a painted cover, at a
## junction, and as the plain phase 3a ribbon. Measures how much the picture
## flickers in a slow pan against the plain ribbon, and row 5's worst step.
## PNGs go to the run's shots folder. Everything is put back.
## Env: CSL_GPU=1 adds the GPU cost of the look against the plain ribbon
## (city_streets_bench's method; run that on -World berlin), CSL_ROUNDS (4).

const WAIT_S := 300.0
const ROW5_MS := 3.0
const GPU_OVER_MS := 0.6        # seen from 12 m up and higher
const GPU_OVER_ROAD_MS := 0.9   # standing on the road, dry or wet (the user's word, 2026-12-22)
const SETTLE_S := 0.6
const SAMPLE_FRAMES := 30

var _fails: Array = []
const SHOT_FOV := 65.0
var _dir := "user://screenshots/city_street_look"
var _tree: SceneTree
var _loader: Node
var _main: Node
var _cam: Camera3D
var _st: CityStreets


func _ok(cond: bool, what: String) -> void:
	print("streetlook %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


func _grab(name: String) -> Image:
	await RenderingServer.frame_post_draw
	var img := _tree.root.get_texture().get_image()
	if not name.is_empty():
		img.save_png("%s/%s.png" % [_dir, name])
	return img


func _ground(p: Vector2) -> float:
	return float(_loader.call("ground_height_at", p.x, p.y))


## Looks along the street at `at` from `h` metres up.
func _view(at: Vector2, dir: Vector2, h: float) -> void:
	var gy := _ground(at)
	var back := 2.0 + h * 0.9
	var ahead := 7.0 + h * 0.35
	if h >= 150.0:
		back = h * 0.25
		ahead = 0.0
	var eye := at - dir * back
	_cam.global_position = Vector3(eye.x, maxf(gy, _ground(eye)) + h, eye.y)
	var to := at + dir * ahead
	_cam.look_at(Vector3(to.x, gy, to.y), Vector3.UP)


func _shots(tag: String, at: Vector2, dir: Vector2, heights: Array) -> void:
	for h: float in heights:
		_view(at, dir, h)
		await _wait(0.7)
		await _grab("%s_%dm" % [tag, int(h)])


## The spots to look at, from the street mesh's own strips:
## {painted: [at, dir], bare: [at, dir], junction: [at, dir], marked: [at, dir] or []}.
func _spots() -> Dictionary:
	var g: StreetGrader = _st.get("_grader")
	var c := SiteCentre.xz(_loader)
	var out := {}
	if g == null or g.quads.is_empty():
		return out
	var best := {"painted": INF, "bare": INF, "dirt": INF}
	var cells := {}
	for q: Array in g.quads:
		if q.size() < 16:
			continue
		var a: Vector2 = q[0]
		var b: Vector2 = q[1]
		var m := (a + b) * 0.5
		var d := m.distance_to(c)
		var cell := Vector2i((m / 14.0).floor())
		if not cells.has(cell):
			cells[cell] = {}
		cells[cell][int(q[11])] = true
		if a.distance_to(b) < 6.0:
			continue
		var paint := int(q[14])
		var surf := int(q[13])
		var key := "painted" if paint != 0 else ("dirt" if surf >= StreetLook.SURF_DIRT else "bare")
		# A painted road with a centre line is the better picture.
		var score := d - (400.0 if paint % 4 != 0 else 0.0)
		if score < float(best[key]):
			best[key] = score
			out[key] = [m, (b - a).normalized()]
	var jbest := INF
	for cell: Vector2i in cells:
		if (cells[cell] as Dictionary).size() >= 3:
			var m := (Vector2(cell) + Vector2(0.5, 0.5)) * 14.0
			if m.distance_to(c) < jbest:
				jbest = m.distance_to(c)
				out["junction"] = [m, Vector2(0.7071, -0.7071)]
	return out


## A stop line or a crossing near the site, from the mesh's own flags: [at, dir] or [].
func _marked() -> Array:
	var root: Node3D = _st.call("_street_root")
	if root == null:
		return []
	var c := SiteCentre.xz(_loader)
	var best := INF
	var out: Array = []
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var mesh := (mi as MeshInstance3D).mesh as ArrayMesh
		if mesh == null or mesh.get_surface_count() == 0:
			continue
		# A read back from the graphics card: slow, fine in a check, never in the game.
		var arr := mesh.surface_get_arrays(0)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var col: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		var uv2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2]
		for i in range(0, v.size() - 2, 3):
			if roundi(col[i].a * 255.0) % 4 == 0 or absf(uv[i].x - uv2[i].y) > 3.0 or absf(uv[i].y) > 1.0:
				continue
			var p := Vector2(v[i].x, v[i].z)
			if p.distance_to(c) < best:
				best = p.distance_to(c)
				var along := Vector2(v[i + 1].x - v[i].x, v[i + 1].z - v[i].z)
				var ds := uv[i + 1].x - uv[i].x
				if absf(ds) < 0.05:
					along = Vector2(v[i + 2].x - v[i].x, v[i + 2].z - v[i].z)
					ds = uv[i + 2].x - uv[i].x
				out = [p, (along * signf(ds)).normalized() if along.length() > 0.01 else Vector2.RIGHT]
		if best < 60.0:
			break
	return out


func _hour_for_altitude(want_deg: float, evening: bool) -> float:
	var clock: Object = _main.get("clock")
	var keep := float(_main.get("day_time"))
	var best_h := 18.0 if evening else 6.0
	var best := INF
	var h := 12.0 if evening else 3.0
	var end := 23.5 if evening else 12.0
	while h <= end:
		_main.set("day_time", h)
		var alt := rad_to_deg(asin(clampf((clock.call("get_sun_direction") as Vector3).y, -1.0, 1.0)))
		if absf(alt - want_deg) < best:
			best = absf(alt - want_deg)
			best_h = h
		h += 0.05
	_main.set("day_time", keep)
	return best_h


func _rect(c: Vector2, half: Vector2, dir: Vector2) -> PackedVector2Array:
	var n := dir.orthogonal()
	return PackedVector2Array([c - dir * half.x - n * half.y, c + dir * half.x - n * half.y,
		c + dir * half.x + n * half.y, c - dir * half.x + n * half.y])


## Mean brightness and its spread over the lower middle of a picture (the road).
func _stats(img: Image) -> Vector2:
	var w := img.get_width()
	var h := img.get_height()
	var sum := 0.0
	var sq := 0.0
	var n := 0
	for y in range(h * 6 / 10, h * 9 / 10, 4):
		for x in range(w * 3 / 10, w * 7 / 10, 4):
			var l := img.get_pixel(x, y).get_luminance()
			sum += l
			sq += l * l
			n += 1
	var mean := sum / float(maxi(n, 1))
	return Vector2(mean, sqrt(maxf(sq / float(maxi(n, 1)) - mean * mean, 0.0)))


func _diff(a: Image, b: Image) -> float:
	var w := a.get_width()
	var h := a.get_height()
	var sum := 0.0
	var n := 0
	for y in range(h * 5 / 10, h * 9 / 10, 4):
		for x in range(w * 2 / 10, w * 8 / 10, 4):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			sum += absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b)
			n += 1
	return sum / float(maxi(n, 1)) / 3.0 * 255.0


## How much the picture FLICKERS in a slow pan, in levels of 255. Seven frames,
## each a third of a pixel sideways from the last (the step is sized from the
## camera's height, so it is the same on screen at 2 m and at 12 m). Detail that
## merely moves by a third of a pixel is, at each pixel, close to the mean of
## the frame before and the frame after; what is left over is flicker (sparkle,
## crawling edges). The first version stepped 4 cm along the road: at 2 m that
## is over ten pixels, so it measured how much DETAIL the street has, not aliasing.
func _shimmer(at: Vector2, dir: Vector2, h: float) -> float:
	var frames: Array = []
	var side := Vector2(-dir.y, dir.x)
	var vp_h := float(_main.get_viewport().get_visible_rect().size.y)
	# The road in the lower half of the picture is about 1.5 x the height away; a pixel there:
	var px_m := 1.5 * h * 2.0 * tan(deg_to_rad(SHOT_FOV * 0.5)) / maxf(vp_h, 1.0)
	for i in 7:
		_view(at + side * (float(i) * px_m / 3.0), dir, h)
		await _tree.process_frame
		await _tree.process_frame
		frames.append(await _grab(""))
	var w: int = (frames[0] as Image).get_width()
	var hh: int = (frames[0] as Image).get_height()
	var sum := 0.0
	var n := 0
	for k in range(1, 6):
		var a: Image = frames[k - 1]
		var b: Image = frames[k]
		var c: Image = frames[k + 1]
		for y in range(hh * 5 / 10, hh * 9 / 10, 3):
			for x in range(w * 3 / 10, w * 7 / 10, 3):
				var l := b.get_pixel(x, y).get_luminance()
				sum += absf(l - 0.5 * (a.get_pixel(x, y).get_luminance() + c.get_pixel(x, y).get_luminance()))
				n += 1
	return sum / float(maxi(n, 1)) * 255.0


func run(main: Node, harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	# The harness's --shots-dir label names the folder, so one run never writes over another's.
	var label := ""
	if harness != null and harness.get("_shots_label") != null:
		label = str(harness.get("_shots_label")).strip_edges()
	if label.is_empty():
		for arg in OS.get_cmdline_user_args():
			if arg.begins_with("--shots-dir="):
				label = arg.get_slice("=", 1).strip_edges()
	if not label.is_empty():
		_dir = "user://screenshots/%s" % label.validate_filename()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_loader = main.get_node_or_null("TerrainLoader")
	if _loader == null:
		_ok(false, "the terrain is up")
		return {"ok": false, "failures": _fails}
	var rt: CityRuntime = _loader.call("city")
	var was_on := rt.streets_on()
	_st = rt.streets()
	if not was_on:
		rt.set_streets(true)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(WAIT_S * 1000.0):
		if _st.is_ready() and _st.is_settled():
			break
		await _tree.process_frame
	_ok(_st.is_ready(), "the streets are graded and drawn (state %s, %.0f s)" % [_st.state, float(Time.get_ticks_msec() - t0) / 1000.0])
	if not _st.is_ready():
		return {"ok": false, "failures": _fails}
	print("streetlook: stats %s" % _st.stats)

	# ---- the shader ------------------------------------------------------------------
	var mat := CityStreets.warm_material()
	var names := {}
	if mat != null and mat.shader != null:
		for par in RenderingServer.get_shader_parameter_list(mat.shader.get_rid()):
			names[str((par as Dictionary).get("name", ""))] = true
	_ok(not names.is_empty(), "the street shader compiled (%d parameters)" % names.size())
	var missing: Array = []
	for u: String in ["street_wet", "street_plain", "street_dust", "street_centre_color", "street_tint_paved", "street_tint_dirt", "street_noise_tex",
			"snow_amount", "snow_depth_m", "ground_cover_receive", "ruin_ground_receive", "wx_look_receive", "snow_map_receive",
			"cloud_shadow_receive"]:
		if not names.has(u):
			missing.append(u)
	_ok(missing.is_empty(), "it has the look's inputs %s" % str(missing))
	if names.is_empty():
		return {"ok": false, "failures": _fails}
	await _wait(1.5)
	var ls: Dictionary = _st.look_state()
	print("streetlook: look %s" % ls)
	print("streetlook: %s marks, %s shoulder pieces" % [_st.stats.get("marks", 0), _st.stats.get("shoulders", 0)])

	var spots := _spots()
	var main_spot: Array = spots.get("painted", spots.get("bare", spots.get("dirt", [])))
	_ok(not main_spot.is_empty(), "a street near the site to look at (%s)" % str(spots.keys()))
	if main_spot.is_empty():
		return {"ok": false, "failures": _fails}
	print("streetlook: painted road %s, a junction %s" % [spots.has("painted"), spots.has("junction")])

	# ---- the stage: no panels, the realistic style, our own camera, a held clock ------
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var ts0 := float(main.get("time_scale"))
	var hour0 := float(main.get("day_time"))
	main.set("time_scale", 0.0)
	main.set("day_time", 12.5)
	_cam = Camera3D.new()
	_cam.fov = SHOT_FOV
	_cam.far = 6000.0
	main.add_child(_cam)
	main.call("push_camera_claim", "city_street_look", {"camera_id": _cam.get_instance_id(), "hide_player_mesh": true})
	var at: Vector2 = main_spot[0]
	var dir: Vector2 = main_spot[1]
	var dry := {"wet": 0.0, "pool": 0.0, "snow": 0.0, "depth": 0.0}
	_st.set_look_override(dry)
	await _wait(2.0)

	# ---- noon, dry: the main road from four heights -----------------------------------
	await _shots("01_noon", at, dir, [2.0, 12.0, 60.0, 200.0])
	for key: String in ["bare", "dirt"]:
		if spots.has(key) and spots[key] != main_spot:
			await _shots("02_noon_%s" % key, spots[key][0], spots[key][1], [2.0, 12.0])

	# ---- the plain ribbon of phase 3a, same views --------------------------------------
	_view(at, dir, 12.0)
	await _wait(0.6)
	var look12 := await _grab("")
	var plain := dry.duplicate()
	plain["plain"] = true
	_st.set_look_override(plain)
	await _shots("03_plain_3a", at, dir, [2.0, 12.0])
	var plain12 := await _grab("")
	var d_plain := _diff(look12, plain12)
	_ok(d_plain > 0.8, "the look differs from the plain ribbon (%.2f of 255)" % d_plain)
	var sh_plain := await _shimmer(at, dir, 12.0)
	var sh_plain2 := await _shimmer(at, dir, 2.0)
	_st.set_look_override(dry)
	await _wait(0.4)
	var sh_look := await _shimmer(at, dir, 12.0)
	var sh_look2 := await _shimmer(at, dir, 2.0)
	print("streetlook: slow-pan flicker at 12 m: look %.3f, plain ribbon %.3f; at 2 m: look %.3f, plain %.3f (levels of 255)"
		% [sh_look, sh_plain, sh_look2, sh_plain2])
	_ok(sh_look <= sh_plain + 0.3 and sh_look2 <= sh_plain2 + 0.3, "no more flicker in a slow pan than the plain ribbon (+0.3 allowed, third-of-a-pixel steps)")

	# ---- identity: with every look at zero two grabs are the same street ---------------
	_view(at, dir, 12.0)
	await _wait(0.6)
	var a0 := await _grab("")
	var a1 := await _grab("")
	var noise := _diff(a0, a1)

	# ---- a junction, and a stop line or crossing ----------------------------------------
	if spots.has("junction"):
		await _shots("04_junction", spots["junction"][0], spots["junction"][1], [2.0, 12.0, 60.0])
	var mk := _marked()
	print("streetlook: a painted stop line or crossing near the site: %s" % (not mk.is_empty()))
	if not mk.is_empty():
		await _shots("05_mark", mk[0], mk[1], [2.0, 12.0])

	# ---- dusk ----------------------------------------------------------------------------
	main.set("day_time", _hour_for_altitude(4.0, true))
	await _wait(1.5)
	await _shots("06_dusk", at, dir, [2.0, 12.0])
	main.set("day_time", 12.5)
	await _wait(1.0)

	# ---- wet -----------------------------------------------------------------------------
	_st.set_look_override({"wet": 1.0, "pool": 0.7, "snow": 0.0, "depth": 0.0})
	await _wait(0.5)
	_view(at, dir, 12.0)
	await _wait(0.6)
	var wet12 := await _grab("")
	await _shots("07_wet", at, dir, [2.0, 12.0, 60.0])
	_ok(_stats(wet12).x < _stats(a0).x * 0.97 or _diff(wet12, a0) > noise * 2.0 + 1.0,
		"a wet road is darker than a dry one (%.3f against %.3f)" % [_stats(wet12).x, _stats(a0).x])
	_st.set_look_override({"wet": 0.6, "pool": 0.0, "snow": 0.0, "depth": 0.0})
	await _shots("07b_damp", at, dir, [2.0])

	# ---- snow ----------------------------------------------------------------------------
	_st.set_look_override({"wet": 0.0, "pool": 0.0, "snow": 1.0, "depth": 0.3})
	await _wait(0.5)
	_view(at, dir, 12.0)
	await _wait(0.6)
	var snow12 := await _grab("")
	await _shots("08_snow_street_only", at, dir, [2.0, 12.0])
	_ok(_stats(snow12).y > 0.0 and _diff(snow12, a0) > noise * 2.0 + 1.0, "snow shows on the street (%.2f of 255)" % _diff(snow12, a0))
	# Dry, wet and snowed, dry again, all inside two seconds, so the sky and the far
	# ground have no time to drift between the two dry pictures.
	_st.set_look_override(dry)
	await _wait(0.5)
	var d1 := await _grab("")
	var d1b := await _grab("")
	_st.set_look_override({"wet": 1.0, "pool": 0.7, "snow": 1.0, "depth": 0.3})
	await _wait(0.3)
	var mid := await _grab("")
	_st.set_look_override(dry)
	await _wait(0.3)
	var b0 := await _grab("")
	var near := _diff(d1, d1b)
	_ok(_diff(mid, d1) > near * 2.0 + 1.0 and _diff(b0, d1) <= near * 2.0 + 0.6,
		"with wet and snow back at nothing it is the dry street again (%.2f; wet and snowed %.2f; two grabs alike %.2f)"
		% [_diff(b0, d1), _diff(mid, d1), near])

	# ---- 60 years of ruin ----------------------------------------------------------------
	var ruins: RuinRuntime = _loader.call("ruins") if _loader.has_method("ruins") else null
	if ruins != null and ruins.layer != null:
		var world0: Dictionary = ruins.layer.world.duplicate(true)
		ruins.layer.set_world({"on": true, "mode": "years", "years": 60.0, "verdancy": 0.6})
		var tr := Time.get_ticks_msec()
		await _wait(1.0)
		while ruins.ground() != null and ruins.ground().is_busy() and Time.get_ticks_msec() - tr < 25000:
			await _tree.process_frame
		await _wait(1.0)
		print("streetlook: ruin ground built %s after %.1f s" % [ruins.ground() != null and ruins.ground().is_built(), float(Time.get_ticks_msec() - tr) / 1000.0])
		await _shots("09_ruin_60y", at, dir, [2.0, 12.0])
		ruins.layer.set_world(world0)
		await _wait(1.5)
	else:
		print("streetlook: no ruins runtime here: the ruin shots are skipped")

	# ---- a painted cover over the street -------------------------------------------------
	if _loader.has_method("paint_ground_cover"):
		var painted := 0
		var kinds := ["pavers", "concrete", "gravel"]
		for i in kinds.size():
			var pc := at + dir * (4.0 + float(i) * 7.0)
			if bool(_loader.call("paint_ground_cover", _rect(pc, Vector2(3.0, 9.0), dir), kinds[i])):
				painted += 1
		_ok(painted == kinds.size(), "three covers painted across the street")
		await _wait(3.0)
		_view(at, dir, 12.0)
		await _wait(0.8)
		var cov12 := await _grab("")
		await _shots("10_cover_pavers_concrete_gravel", at, dir, [2.0, 12.0])
		_ok(_diff(cov12, a0) > noise * 2.0 + 1.0, "pavers and concrete show over the street (%.2f of 255)" % _diff(cov12, a0))
		for i in painted:
			_loader.call("undo_ground_cover")
		await _wait(2.0)

	# ---- row 5 ---------------------------------------------------------------------------
	var own := 0.0
	var own_k := ""
	for k: String in _st.stats:
		if k.begins_with("worst_") and k != "worst_move_m" and k != "worst_block_tris" and float(_st.stats[k]) > own:
			own = float(_st.stats[k])
			own_k = k
	print("streetlook: look step worst %.2f ms, covers hand-over worst %.2f ms" % [float(_st.stats.get("worst_look", 0.0)), float(_st.stats.get("worst_covers", 0.0))])
	_ok(own <= ROW5_MS, "row 5: the streets add at most 3 ms to any frame (worst %.2f ms, %s)" % [own, own_k])

	if OS.get_environment("CSL_GPU") == "1":
		await _gpu(at, dir)

	# ---- put everything back -------------------------------------------------------------
	_st.set_look_override({})
	main.call("pop_camera_claim", "city_street_look")
	_cam.queue_free()
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true
	RenderStylePrefs.set_style(style0)
	main.set("day_time", hour0)
	main.set("time_scale", ts0)
	if not was_on:
		rt.set_streets(false)
		await _wait(2.0)
	print("streetlook: %d failed; shots in %s" % [_fails.size(), ProjectSettings.globalize_path(_dir)])
	return {"ok": _fails.is_empty(), "failures": _fails}


func _sample(vp: Viewport) -> float:
	await _wait(SETTLE_S)
	var v: Array = []
	for i in SAMPLE_FRAMES:
		await _tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()))
	v.sort()
	return float(v[v.size() / 2])


func _med(v: Array) -> float:
	var s := v.duplicate()
	s.sort()
	return float(s[s.size() / 2]) if not s.is_empty() else 0.0


## The look against the plain phase 3a ribbon on the GPU, switched back and forth.
func _gpu(at: Vector2, dir: Vector2) -> void:
	var vp := _main.get_viewport()
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	var rounds := maxi(int(OS.get_environment("CSL_ROUNDS")), 4)
	var worst := -INF        # standing on the road
	var worst_up := -INF     # from higher
	for h: float in [1.7, 12.0, 60.0]:
		_view(at, dir, h)
		await _wait(3.0)
		var look: Array = []
		var plain: Array = []
		var order := [true, false]
		for i in rounds:
			for full: bool in order:
				_st.set_look_override({"wet": 0.0, "pool": 0.0, "snow": 0.0, "depth": 0.0, "plain": not full})
				var gpu := await _sample(vp)
				(look if full else plain).append(gpu)
			order.reverse()
		var d := _med(look) - _med(plain)
		if h < 5.0:
			worst = maxf(worst, d)
		else:
			worst_up = maxf(worst_up, d)
		print("streetlook gpu %d m: plain ribbon %.2f ms, the look %+.2f ms" % [int(h), _med(plain), d])
	# Wet with puddles is the dearest state.
	_view(at, dir, 1.7)
	var wet: Array = []
	var base: Array = []
	# Each goes first as often as the other, as above: in one fixed order the second read lower by itself.
	var wet_order := [true, false]
	for i in rounds:
		for full: bool in wet_order:
			_st.set_look_override({"wet": 1.0 if full else 0.0, "pool": 0.7 if full else 0.0, "snow": 0.0, "depth": 0.0, "plain": not full})
			var gpu := await _sample(vp)
			(wet if full else base).append(gpu)
		wet_order.reverse()
	print("streetlook gpu 2 m wet: %+.2f ms over the plain ribbon" % (_med(wet) - _med(base)))
	worst = maxf(worst, _med(wet) - _med(base))
	_ok(worst <= GPU_OVER_ROAD_MS, "standing on the road the look costs at most %.1f ms of GPU over the plain ribbon (%+.2f)" % [GPU_OVER_ROAD_MS, worst])
	_ok(worst_up <= GPU_OVER_MS, "from 12 m up and higher it costs at most %.1f ms (%+.2f)" % [GPU_OVER_MS, worst_up])
	_st.set_look_override({"wet": 0.0, "pool": 0.0, "snow": 0.0, "depth": 0.0})
