extends RefCounted

## Wind you can see (F-048 slice 4, VegWindLook) on a REAL world (sandbox, windowed):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/wind_look_check.gd -Label wind_look -Timeout 900
## At 14:00 (Mount Vernon's valley is foggy in the morning), UI hidden, realistic style, with the
## wind set through VegetationWindDriver.set_override (from the west, gusts 1.4 x the mean):
##   - an eye-level view from OPEN ground of a forest edge 40 to 60 m off, side-on to the wind
##     (no tree within 12 m of the camera), and a low drone view over its canopy, at
##     2 / 10 / 20 / 32 m/s;
##   - a gust strip at 20 m/s: six canopy frames 0.7 s apart and three from straight above,
##     each with an amplified difference image against the frame before (what moved);
##   - the near mesh / far card handoff seen across the wind and along it;
##   - a damaging-winds preview (ExtremeWeather.force_hazard) on the day's own wind;
##   - asserts on the shaders compiling, what the driver pushed, what a vegetation material
##     holds, whether the debris emits, the gust drift moving at the wind's pace (timed over
##     frames with nothing else going on) and standing still while paused, the batches' cull
##     margin, and GPU ms: 2 against 32 m/s alternated six times, with and without the debris.
## Prints one `wind-look` line per assertion. Shots under user://screenshots/wind_look/.
## It puts the clock, the style, the override, the hazard and the camera back.

const SPEEDS := [2.0, 10.0, 20.0, 32.0]
const GUST_X := 1.4
## Wind from the west: it blows toward +X, left to right for a camera looking north.
const FROM_DEG := 270.0
const WIND_DIR := Vector2(1.0, 0.0)
const SHADERS := ["bark", "foliage", "leaf_canopy", "grass", "veg_impostor", "veg_wind_debris"]
const GPU_PAIRS := 6
const GPU_BUDGET_MS := 1.0

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("wind-look %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _grab(main: Node) -> Image:
	return main.get_viewport().get_texture().get_image()


func _save(img: Image, name: String) -> void:
	if img == null:
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://screenshots/wind_look"))
	img.save_png("user://screenshots/wind_look/%s.png" % name)


func _shot(main: Node, name: String) -> void:
	_save(_grab(main), name)


## What moved between two frames, as a grey picture: |a - b| x gain at half size.
## Returns {image, mean} (mean = the average difference, 0..255, before the gain).
func _difference(a: Image, b: Image, gain: float) -> Dictionary:
	if a == null or b == null:
		return {}
	var w := maxi(a.get_width() / 2, 1)
	var h := maxi(a.get_height() / 2, 1)
	var ia := a.duplicate() as Image
	var ib := b.duplicate() as Image
	ia.resize(w, h, Image.INTERPOLATE_BILINEAR)
	ib.resize(w, h, Image.INTERPOLATE_BILINEAR)
	ia.convert(Image.FORMAT_L8)
	ib.convert(Image.FORMAT_L8)
	var da := ia.get_data()
	var db := ib.get_data()
	var out := PackedByteArray()
	out.resize(da.size())
	var total := 0
	for i in da.size():
		var d := absi(int(da[i]) - int(db[i]))
		total += d
		out[i] = mini(int(float(d) * gain), 255)
	return {"image": Image.create_from_data(w, h, false, Image.FORMAT_L8, out),
		"mean": float(total) / float(maxi(da.size(), 1))}


func _place(cam: Camera3D, from: Vector3, to: Vector3, up: Vector3 = Vector3.UP) -> void:
	cam.global_transform = Transform3D(Basis.looking_at(to - from, up), from)


## An eye-level view for judging wind: stand on OPEN ground (no tree within 12 m, few within
## 35 m) and look at the thickest stand of trees 40 to 60 m off, across the wind where the
## site allows. {} when the site has no such spot.
## {eye: Vector3, target: Vector2, trees, near, clear_m, across}
func _open_view(loader: Node, p: Vector3) -> Dictionary:
	var open: Array = []
	for ix in range(-12, 13):
		for iz in range(-12, 13):
			var x := p.x + ix * 20.0
			var z := p.z + iz * 20.0
			if int(loader.call("forest_trees_within", x, z, 12.0)) > 0:
				continue
			var near := int(loader.call("forest_trees_within", x, z, 35.0))
			if near > 3:
				continue
			open.append({"x": x, "z": z, "near": near, "d": Vector2(ix, iz).length()})
	# Nearest the player first: a spot the player could walk to.
	open.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["d"]) < float(b["d"]))
	var best := {}
	var best_score := 0.0
	var tried := 0
	for o: Dictionary in open:
		if tried >= 60:
			break
		tried += 1
		var ex := float(o["x"])
		var ez := float(o["z"])
		var eye := Vector3(ex, float(loader.call("ground_height_at", ex, ez)) + 1.7, ez)
		for k in 16:
			var ang := TAU * float(k) / 16.0
			var dir := Vector2(cos(ang), sin(ang))
			var t := Vector2(ex, ez) + dir * 50.0
			var trees := int(loader.call("forest_trees_within", t.x, t.y, 22.0))
			if trees < 6:
				continue
			var ty := float(loader.call("ground_height_at", t.x, t.y))
			var hit: Dictionary = loader.call("veg_block_between", eye, Vector3(t.x, ty + 8.0, t.y))
			var clear_m := float(hit.get("t", 50.0)) if not hit.is_empty() else 50.0
			if clear_m < 20.0:
				continue
			# Looking across the wind shows the lean side-on.
			var across := 1.0 - absf(dir.dot(WIND_DIR))
			var score := float(mini(trees, 40)) * (0.4 + 0.6 * across) - float(o["near"]) * 2.0
			if score > best_score:
				best_score = score
				best = {"eye": eye, "target": t, "trees": trees, "near": int(o["near"]),
					"clear_m": clear_m, "across": across}
	return best


## The first vegetation batch found under Terrain, and a wind material on it.
func _a_batch(main: Node) -> Dictionary:
	var terrain := main.get_node_or_null("Terrain")
	if terrain == null:
		return {}
	for root_name in ["AutoVegetation", "Vegetation"]:
		var r := terrain.get_node_or_null(root_name)
		if r == null:
			continue
		for c in r.get_children():
			var mi := c as MultiMeshInstance3D
			if mi == null or mi.multimesh == null or mi.multimesh.mesh == null:
				continue
			var mesh := mi.multimesh.mesh
			for si in mesh.get_surface_count():
				var m := mesh.surface_get_material(si) as ShaderMaterial
				if m != null and m.get_shader_parameter("wind_speed_ms") != null:
					return {"mi": mi, "mat": m}
	return {}


func _gpu_ms(tree: SceneTree, rid: RID, frames: int) -> float:
	var v: Array = []
	for i in frames:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


## 2 against 32 m/s, alternated GPU_PAIRS times from one view: the median of the pair
## differences (ms), and the medians at each speed. {diff, calm, storm, diffs}
func _gpu_pairs(tree: SceneTree, drv: Node, debris: Node, rid: RID) -> Dictionary:
	var diffs: Array = []
	var calm: Array = []
	var storm: Array = []
	for k in GPU_PAIRS:
		var pair := {}
		for sp: float in [2.0, 32.0]:
			drv.call("set_override", {"speed": sp, "gust": sp * GUST_X, "from_deg": FROM_DEG})
			if debris != null:
				debris.call("check_now")
			# The debris eases in over about a second.
			await _secs(tree, 2.2)
			pair[sp] = await _gpu_ms(tree, rid, 45)
		calm.append(float(pair[2.0]))
		storm.append(float(pair[32.0]))
		diffs.append(float(pair[32.0]) - float(pair[2.0]))
	var sorted_d := diffs.duplicate()
	sorted_d.sort()
	calm.sort()
	storm.sort()
	return {
		"diff": (float(sorted_d[GPU_PAIRS / 2 - 1]) + float(sorted_d[GPU_PAIRS / 2])) * 0.5,
		"calm": float(calm[GPU_PAIRS / 2]), "storm": float(storm[GPU_PAIRS / 2]), "diffs": diffs,
	}


## `n` frames `gap_s` apart, grabbed first and saved afterwards (a save takes half a second
## and would stretch the gaps), each with its difference from the frame before.
func _strip(tree: SceneTree, main: Node, name: String, n: int, gap_s: float) -> float:
	var frames: Array = []
	for k in n:
		await tree.process_frame
		frames.append(_grab(main))
		if k < n - 1:
			await _secs(tree, gap_s)
	var mean := 0.0
	for k in n:
		_save(frames[k], "%s_%d" % [name, k])
		if k > 0:
			var d := _difference(frames[k - 1], frames[k], 8.0)
			if not d.is_empty():
				_save(d["image"], "%s_%d_moved" % [name, k])
				mean += float(d["mean"]) / float(n - 1)
	return mean


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var drv: Node = main.get_node_or_null("/root/VegetationWindDriver")
	var loader: Node = main.get_node_or_null("TerrainLoader")
	var xw: Node = main.get_node_or_null("/root/ExtremeWeather")
	_ok(drv != null and drv.has_method("set_override") and drv.has_method("state"),
		"the wind driver has an override and a read-back")
	_ok(loader != null and loader.has_method("wind_debris"), "the loader has the wind debris")
	if drv == null or loader == null or not drv.has_method("set_override"):
		return {"ok": false, "fails": _fails}
	var debris: Node = loader.call("wind_debris")
	_ok(debris != null, "VegWindDebris exists on this map")
	_ok(bool(loader.call("show_vegetation")), "vegetation is shown (the check needs it)")

	# A shader that does not compile draws nothing or a stand-in and raises no script error.
	for sh: String in SHADERS:
		var s := load("res://vegetation/%s.gdshader" % sh) as Shader
		var n_par := RenderingServer.get_shader_parameter_list(s.get_rid()).size() if s != null else 0
		_ok(n_par > 5, "%s.gdshader compiles (%d parameters)" % [sh, n_par])

	var ts0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	if xw != null:
		xw.call("clear_forced")
	# The clock RUNS at 1x (a paused world holds the gusts and the debris still).
	main.set("day_time", 14.0)
	main.set("time_scale", 1.0 / 3600.0)

	var player := main.get_node_or_null("Player") as Node3D
	var p := player.global_position if player != null else Vector3.ZERO
	var view := _open_view(loader, p)
	_ok(not view.is_empty(), "an open spot looking at a forest edge was found near the player")
	var eye := p + Vector3(0.0, 1.7, 0.0)
	var target := Vector2(p.x, p.z - 50.0)
	if not view.is_empty():
		eye = view["eye"]
		target = view["target"]
		print("wind-look   eye view: %d trees 50 m off, %d within 35 m of the camera, %.0f m of clear view, %.0f %% across the wind" % [
			int(view["trees"]), int(view["near"]), float(view["clear_m"]), float(view["across"]) * 100.0])
	_ok(int(loader.call("forest_trees_within", eye.x, eye.z, 12.0)) == 0,
		"no tree stands within 12 m of the eye-level camera")
	var gy := float(loader.call("ground_height_at", target.x, target.y))
	var centre := Vector3(target.x, gy, target.y)

	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.fov = 60.0
	main.add_child(cam)
	main.call("push_camera_claim", "wind_look_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var eye_to := centre + Vector3(0.0, 8.0, 0.0)
	# A low drone 70 m south and 45 m up, looking down across the canopy (the wind crosses it).
	var drone := centre + Vector3(0.0, 45.0, 70.0)
	var drone_to := centre + Vector3(0.0, 6.0, -20.0)
	# Straight above, north up: the wind blows left to right, fronts run top to bottom.
	var top := centre + Vector3(0.0, 170.0, 0.0)
	var vp_rid := main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp_rid, true)

	for sp: float in SPEEDS:
		drv.call("set_override", {"speed": sp, "gust": sp * GUST_X, "from_deg": FROM_DEG})
		_place(cam, eye, eye_to)
		await _secs(tree, 1.5)
		if debris != null:
			debris.call("check_now")
		await _secs(tree, 2.0)
		var st: Dictionary = drv.call("state")
		_ok(absf(float(st["speed_ms"]) - sp) < 0.01 and bool(st["override"]),
			"%d m/s: the driver pushed the override (speed %.2f, gust x%.2f)" % [int(sp), float(st["speed_ms"]), 1.0 + float(st["gust_intensity"])])
		var dir: Vector2 = st["direction"]
		_ok(dir.dot(WIND_DIR) > 0.99, "%d m/s: a west wind blows toward +X (%s)" % [int(sp), str(dir)])
		var b := _a_batch(main)
		if not b.is_empty():
			var m: ShaderMaterial = b["mat"]
			_ok(absf(float(m.get_shader_parameter("wind_speed_ms")) - sp) < 0.01,
				"%d m/s: a vegetation material holds the speed" % int(sp))
		var lean_deg := rad_to_deg(VegWindLook.lean_rad(sp))
		print("wind-look   %d m/s: mean lean %.1f deg, in a gust %.1f deg, a 30 m top moves %.1f m" % [
			int(sp), lean_deg, rad_to_deg(VegWindLook.lean_rad(sp * GUST_X)),
			VegWindLook.lean_offset_m(30.0, VegWindLook.lean_rad(sp))])
		if debris != null and bool(debris.call("state").get("enabled", false)):
			var ds: Dictionary = debris.call("state")
			# Under 14 m/s even in the gusts: nothing, and the node sleeps.
			if sp * GUST_X <= VegWindLook.DEBRIS_FROM_MS + 0.01:
				_ok(not bool(ds["emitting"]) and not bool(ds["processing"]),
					"%d m/s: no debris, and the debris node does not process (%s)" % [int(sp), str(ds)])
			elif sp >= 20.0:
				_ok(bool(ds["emitting"]) and int(ds["trees"]) > 0,
					"%d m/s: leaves and twigs are in the air (%s)" % [int(sp), str(ds)])
		else:
			print("wind-look   debris is off at this graphics tier: not checked")
		_shot(main, "eye_%02d" % int(sp))
		_place(cam, drone, drone_to)
		await _secs(tree, 1.0)
		_shot(main, "canopy_%02d" % int(sp))

	# GPU: 2 against 32 m/s from the eye view, alternated, with the debris and without it.
	_place(cam, eye, eye_to)
	var debris_on := debris != null and bool(debris.call("state").get("enabled", false))
	var with_d: Dictionary = await _gpu_pairs(tree, drv, debris, vp_rid)
	_ok(float(with_d["diff"]) < GPU_BUDGET_MS,
		"GPU with the debris%s: 32 m/s costs %.2f ms more than 2 m/s (median of %d pairs; %.2f against %.2f ms; pairs %s)" % [
			"" if debris_on else " (off at this tier)", float(with_d["diff"]), GPU_PAIRS,
			float(with_d["storm"]), float(with_d["calm"]), str(with_d["diffs"])])
	if debris_on:
		debris.call("set_enabled", false)
		var without_d: Dictionary = await _gpu_pairs(tree, drv, debris, vp_rid)
		debris.call("set_enabled", true)
		_ok(float(without_d["diff"]) < GPU_BUDGET_MS,
			"GPU without the debris: 32 m/s costs %.2f ms more than 2 m/s (median of %d pairs; %.2f against %.2f ms; pairs %s)" % [
				float(without_d["diff"]), GPU_PAIRS, float(without_d["storm"]), float(without_d["calm"]),
				str(without_d["diffs"])])
		print("wind-look   the debris alone costs about %.2f ms at 32 m/s" % (float(with_d["storm"]) - float(without_d["storm"])))

	# The gust strip at 20 m/s: the canopy six times 0.7 s apart, then from straight above.
	drv.call("set_override", {"speed": 20.0, "gust": 28.0, "from_deg": FROM_DEG})
	_place(cam, drone, drone_to)
	await _secs(tree, 1.5)
	var moved_canopy: float = await _strip(tree, main, "gust_canopy", 6, 0.7)
	_place(cam, top, centre, Vector3(0.0, 0.0, -1.0))
	await _secs(tree, 1.5)
	var moved_top: float = await _strip(tree, main, "gust_top", 3, 1.4)
	# The same views in a steady 20 m/s (no gusts): what moves there is the sway alone.
	drv.call("set_override", {"speed": 20.0, "gust": 20.0, "from_deg": FROM_DEG})
	await _secs(tree, 1.5)
	var steady_top: float = await _strip(tree, main, "steady_top", 2, 1.4)
	print("wind-look   mean change between frames (0..255): canopy %.2f, from above %.2f gusty against %.2f steady" % [
		moved_canopy, moved_top, steady_top])
	_ok(moved_top > steady_top, "gusts change the picture from above more than a steady wind does (%.2f against %.2f)" % [moved_top, steady_top])

	# The field's pace, over frames with nothing else going on (no shots, no saves).
	drv.call("set_override", {"speed": 20.0, "gust": 28.0, "from_deg": FROM_DEG})
	await _secs(tree, 0.5)
	for k in 3:
		await tree.process_frame
		var d0: Vector2 = drv.call("state")["drift"]
		var t0 := Time.get_ticks_usec()
		await _secs(tree, 1.0)
		await tree.process_frame
		var d1: Vector2 = drv.call("state")["drift"]
		var dt := float(Time.get_ticks_usec() - t0) / 1000000.0
		var moved := fposmod(d1.x - d0.x, VegWindLook.GUST_PERIOD_M)
		var want := 20.0 * VegWindLook.GUST_TRAVEL * dt
		_ok(absf(moved - want) < want * 0.1 + 0.5 and d1.y == 0.0,
			"the gust field moved downwind at the wind's pace (%.1f m in %.2f s, expected %.1f)" % [moved, dt, want])

	# Paused: the gusts stand still (and so does the debris).
	main.set("time_scale", 0.0)
	await _secs(tree, 0.4)
	var d_hold: Vector2 = drv.call("state")["drift"]
	await _secs(tree, 0.8)
	_ok((drv.call("state")["drift"] as Vector2).is_equal_approx(d_hold) and bool(drv.call("state")["paused"]),
		"paused: the gust field holds still")
	main.set("time_scale", 1.0 / 3600.0)

	# The handoff from mesh to far card, at 26 m/s: across the wind (looking north from 120 m
	# south), then with the wind blowing along the view (from 120 m west, looking east).
	drv.call("set_override", {"speed": 26.0, "gust": 34.0, "from_deg": FROM_DEG})
	_place(cam, centre + Vector3(0.0, 12.0, 120.0), centre + Vector3(0.0, 10.0, 0.0))
	await _secs(tree, 2.0)
	_shot(main, "lod_across_wind")
	_place(cam, centre + Vector3(-120.0, 12.0, 0.0), centre + Vector3(0.0, 10.0, 0.0))
	await _secs(tree, 2.0)
	_shot(main, "lod_along_wind")
	var b2 := _a_batch(main)
	if not b2.is_empty():
		var mi: MultiMeshInstance3D = b2["mi"]
		_ok(mi.extra_cull_margin >= 2.0 + VegWindLook.cull_margin_for(mi.multimesh) - 0.01,
			"batches keep room for a bent crown (margin %.1f m on %s)" % [mi.extra_cull_margin, mi.name])

	# Back to the day's own wind, then a damaging-winds preview on it.
	drv.call("set_override", {})
	_place(cam, eye, eye_to)
	await _secs(tree, 6.0)
	var calm: Dictionary = drv.call("state")
	_ok(not bool(calm["override"]), "override handed back (the day's wind: %.1f m/s)" % float(calm["speed_ms"]))
	_shot(main, "day_wind")
	if xw != null and xw.has_method("force_hazard"):
		xw.call("force_hazard", "damaging_winds", 1.0, 6.0)
		await _secs(tree, 8.0)
		var hz: Dictionary = xw.call("current")
		var floor_ms := float(hz.get("wind_look_floor_ms", 0.0))
		var storm: Dictionary = drv.call("state")
		_ok(floor_ms > 10.0, "the forced damaging winds carry a look floor (%.1f m/s, severity %.2f)" % [floor_ms, float(hz.get("severity", 0.0))])
		_ok(float(storm["speed_ms"]) >= floor_ms * 0.9 and float(storm["speed_ms"]) >= float(calm["speed_ms"]),
			"the preview reaches the trees as a storm (%.1f m/s pushed; the day's wind was %.1f)" % [float(storm["speed_ms"]), float(calm["speed_ms"])])
		_shot(main, "hazard_preview_eye")
		_place(cam, drone, drone_to)
		await _secs(tree, 1.0)
		_shot(main, "hazard_preview_canopy")
		xw.call("clear_forced")
		await _secs(tree, 8.0)
		var after: Dictionary = drv.call("state")
		_ok(float(after["speed_ms"]) < float(calm["speed_ms"]) + 1.5 or float(after["speed_ms"]) < floor_ms * 0.5,
			"the preview cleared: the wind is the day's again (%.1f m/s)" % float(after["speed_ms"]))

	# Put back what was there.
	drv.call("set_override", {})
	RenderingServer.viewport_set_measure_render_time(vp_rid, false)
	main.call("pop_camera_claim", "wind_look_check")
	cam.queue_free()
	main.call("set_absolute_hours", h0)
	main.set("time_scale", ts0)
	RenderStylePrefs.set_style(style0)
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	await _secs(tree, 0.5)
	if debris != null:
		debris.call("check_now")
	_ok(not bool((drv.call("state") as Dictionary)["override"]), "everything handed back")
	print("wind-look: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
