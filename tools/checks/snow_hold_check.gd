extends RefCounted

## Where snow can lie (F-051 Phase 1, the hold map) on a REAL world (sandbox, windowed):
##   tools\harness.ps1 -World <world> -RunScript res://tools/checks/snow_hold_check.gd -Label snow_hold -Timeout 900
## Run it on a mountain world (the plan's is a high-latitude one with a 512 x 512 detail DEM) and on mtvernon.
## UI hidden, a clear dry sky, the realistic style, the clock held. It puts a snowy date on the clock
## (2024-4-10 on the mountain world, 2022-12-3 on mtvernon; `--snow-hold-date=Y-M-D` names another),
## waits for the far layer's tiles (the first run downloads them; every later one reads the cache) and asserts:
##   - the terrain shaders compile;
##   - both layers are made and published (the far one from Terrarium tiles, `dem`, unless the base grid is
##     already finer than a tile pixel or `--snow-hold-grid-ok` says a stand-in will do), the near one from
##     the detail DEM;
##   - the cleaning drops under 5 % of the land pixels (printed);
##   - no far texel is more than 90 % bare where the base grid is flat (under 3 degrees) for 500 m round,
##     bar the coast;
##   - the far mountains read right: with the map on, more of the mountain picture is dark rock than with it
##     off, from two peaks and a gully;
##   - the same July view with the map on and off is the same picture, within the frame's own noise;
##   - GPU ms, alternated pairs, with the map on and off.
## Prints one `snow-hold PASS|FAIL: ...` line per assertion. Shots under user://screenshots/snow_hold/.
## It puts the clock, the style, the sky, the camera and the map's switch back.

const SHADERS := [
	"res://core/terrain/terrain_detail.gdshader",
	"res://core/terrain/terrain_detail_no_sdfgi.gdshader",
]
const DIR := "user://screenshots/snow_hold"
const GPU_PAIRS := 6
const GPU_BUDGET_MS := 1.0
const DROPPED_MAX := 0.05
## The longest the first fetch is waited for (seconds); later runs read the cache.
const FLAT_ROCK_MAX := 0.0005
const TILE_WAIT_S := 200.0
const SETTLE_S := 3.0
const DATES := ["2024-4-10", "2022-12-3"]
const SUMMER := "2024-7-15"
const DATE_ARG := "--snow-hold-date="
const GRID_OK_ARG := "--snow-hold-grid-ok"
## `--snow-look` only shoots the look set (F-051 1b) and asserts nothing more: eye height, 30, 200 and
## 1000 m up, two peaks and a gully, at noon and with the sun about LOOK_LOW_DEG up, to
## user://screenshots/snow_look/<tag>_<view>_<noon|low>.png (`--snow-look-tag=`, default "look").
const LOOK_ARG := "--snow-look"
const LOOK_TAG_ARG := "--snow-look-tag="
const LOOK_DIR := "user://screenshots/snow_look"
const LOOK_LOW_DEG := 6.0
const LOOK_SETTLE_S := 1.6

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("snow-hold %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _h(loader: Node, x: float, z: float) -> float:
	return float(loader.call("ground_height_at", x, z))


func _arg(prefix: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.trim_prefix(prefix)
	return ""


func _has_flag(flag: String) -> bool:
	return OS.get_cmdline_user_args().has(flag)


func _grab(main: Node) -> Image:
	return main.get_viewport().get_texture().get_image()


func _save(img: Image, name: String) -> void:
	if img == null:
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	img.save_png("%s/%s.png" % [DIR, name])


func _luma(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722


## The share of the lower 70 % of the frame that is dark rock: luma under 0.42 and not blue sky.
func _dark_share(img: Image) -> float:
	if img == null:
		return 0.0
	var small := img.duplicate() as Image
	small.resize(160, 90, Image.INTERPOLATE_BILINEAR)
	var dark := 0
	var n := 0
	for y in range(27, 90):
		for x in 160:
			var c := small.get_pixel(x, y)
			n += 1
			if _luma(c) < 0.42:
				dark += 1
	return float(dark) / float(maxi(n, 1))


## Mean difference between two frames, 0..255.
func _diff(a: Image, b: Image) -> float:
	if a == null or b == null:
		return 255.0
	var ia := a.duplicate() as Image
	var ib := b.duplicate() as Image
	ia.resize(240, 135, Image.INTERPOLATE_BILINEAR)
	ib.resize(240, 135, Image.INTERPOLATE_BILINEAR)
	ia.convert(Image.FORMAT_L8)
	ib.convert(Image.FORMAT_L8)
	var da := ia.get_data()
	var db := ib.get_data()
	var total := 0
	for i in da.size():
		total += absi(int(da[i]) - int(db[i]))
	return float(total) / float(maxi(da.size(), 1))


func _gpu_ms(tree: SceneTree, rid: RID, frames: int) -> float:
	var v: Array = []
	for i in frames:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


## The highest ground on a coarse grid, and the highest at least 8 km from it.
func _peaks(loader: Node, half: float, eye: Vector3) -> Array:
	var pts: Array = []
	var n := 60
	for j in n:
		for i in n:
			var x := lerpf(-half, half, (i + 0.5) / n) * 0.92
			var z := lerpf(-half, half, (j + 0.5) / n) * 0.92
			if Vector2(x - eye.x, z - eye.z).length() > 25000.0:
				continue
			pts.append(Vector3(x, _h(loader, x, z), z))
	pts.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.y > b.y)
	if pts.is_empty():
		return []
	var out: Array = [pts[0]]
	for p: Vector3 in pts:
		if Vector2(p.x - out[0].x, p.z - out[0].z).length() > 8000.0:
			out.append(p)
			break
	return out


## The far texels a flat base grid says should hold snow: base vertices whose slope and whose eight
## neighbours' slopes are under 3 degrees, above 5 m and with no neighbour under 5 m (the coast), and
## how many of those the far layer calls more than 90 % bare.
func _flat_rock(loader: Node, snow: Node) -> Dictionary:
	var g: PackedFloat32Array = loader.get("_elev_grid")
	var cols := int(loader.get("_elev_cols"))
	var rows := int(loader.get("_elev_rows"))
	var half := float(loader.get("_half_extent"))
	var rgba: PackedByteArray = snow.hold.far_rgba()
	var px := int(snow.hold.far_image()["px"])
	if g.size() != cols * rows or cols < 8 or rgba.is_empty():
		return {"flat": 0, "rock": 0}
	var sp := 2.0 * half / float(cols - 1)
	var slope := PackedFloat32Array()
	slope.resize(cols * rows)
	for r in range(1, rows - 1):
		for c in range(1, cols - 1):
			var gx := (g[r * cols + c + 1] - g[r * cols + c - 1]) / (2.0 * sp)
			var gy := (g[(r + 1) * cols + c] - g[(r - 1) * cols + c]) / (2.0 * sp)
			slope[r * cols + c] = rad_to_deg(atan(sqrt(gx * gx + gy * gy)))
	var flat := 0
	var rock := 0
	for r in range(2, rows - 2):
		for c in range(2, cols - 2):
			var okay := true
			for dr in range(-1, 2):
				for dc in range(-1, 2):
					var k := (r + dr) * cols + c + dc
					if slope[k] >= 3.0 or g[k] <= 5.0:
						okay = false
			if not okay:
				continue
			flat += 1
			var tx := clampi(int((float(c) / float(cols - 1)) * float(px)), 0, px - 1)
			var ty := clampi(int((float(r) / float(rows - 1)) * float(px)), 0, px - 1)
			var i := (ty * px + tx) * 4
			if rgba[i + 3] > 0 and float(rgba[i]) / float(rgba[i + 3]) > 0.9:
				rock += 1
				if rock <= 12:
					print("snow-hold   flat but bare at x %.0f z %.0f, base %.0f m" % [
						lerpf(-half, half, float(c) / float(cols - 1)), lerpf(-half, half, float(r) / float(rows - 1)), g[r * cols + c]])
	return {"flat": flat, "rock": rock}


func _wait_for_hold(tree: SceneTree, snow: Node, want_dem: bool) -> void:
	var t0 := Time.get_ticks_msec()
	while float(Time.get_ticks_msec() - t0) < TILE_WAIT_S * 1000.0:
		var st: Dictionary = snow.hold.state()
		var far_ok := str(st["far"]) == "dem" or (not want_dem and str(st["far"]) == "grid")
		if far_ok and not bool(st["busy"]) and int(snow.published["far"]) > 0 and bool(snow.call("noise_ready")):
			return
		await _secs(tree, 1.0)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.find_child("TerrainLoader", true, false)
	_ok(loader != null and loader.has_method("snow"), "this is a TerrainLoader map with a snow runtime")
	if loader == null or not loader.has_method("snow"):
		return {"ok": false, "fails": _fails}
	var snow: Node = loader.call("snow")

	# A shader that does not compile draws nothing and raises no script error.
	for path: String in SHADERS:
		var s := load(path) as Shader
		var n_par := RenderingServer.get_shader_parameter_list(s.get_rid()).size() if s != null else 0
		_ok(n_par > 10, "%s compiles (%d parameters)" % [path.get_file(), n_par])

	var ts0 := float(main.get("time_scale"))
	var style0 := RenderStylePrefs.style()
	var y0 := int(main.get("year"))
	var m0 := int(main.get("month"))
	var d0 := int(main.get("day"))
	var t0h := float(main.get("day_time"))
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var sky: Node = main.find_child("CloudSky", true, false)
	if sky != null:
		sky.call("force_clear")
	main.set("horizon_inputs_override", {"rh": 0.3, "rain_mmh": 0.0})
	# A claim, not the player's own speed: that one can be written back by the world.
	main.call("push_clock_claim", "snow_hold_check", {"time_scale": 0.0}, true)
	var src: Camera3D = main.get_viewport().get_camera_3d()
	var eye := src.global_position
	var cam := Camera3D.new()
	cam.fov = src.fov
	cam.far = maxf(src.far, 60000.0)
	cam.near = src.near
	main.add_child(cam)
	main.call("push_camera_claim", "snow_hold_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var vp_rid := main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp_rid, true)

	# A date with snow on the ground.
	var dates: Array = DATES.duplicate()
	var named := _arg(DATE_ARG)
	if not named.is_empty():
		dates = [named]
	var snowy := ""
	for ds: String in dates:
		var p := ds.split("-")
		main.set("year", int(p[0]))
		main.set("month", int(p[1]))
		main.set("day", int(p[2]))
		main.set("day_time", 13.0)
		var tw := Time.get_ticks_msec()
		while float(main.call("get_snow_depth_m")) < 0.1 and Time.get_ticks_msec() - tw < 30000:
			await _secs(tree, 0.5)
		if float(main.call("get_snow_depth_m")) >= 0.1:
			snowy = ds
			break
	_ok(not snowy.is_empty(), "a date with snow on the ground in this world's weather (%s)" % snowy)
	if snowy.is_empty():
		_restore(main, loader, snow, cam, hidden, sky, style0, ts0, [y0, m0, d0, t0h], vp_rid)
		return {"ok": false, "fails": _fails}
	print("snow-hold   %s: depth %.2f m" % [snowy, float(main.call("get_snow_depth_m"))])

	if _has_flag(LOOK_ARG):
		await _look(main, loader, snow, cam, eye)
		_restore(main, loader, snow, cam, hidden, sky, style0, ts0, [y0, m0, d0, t0h], vp_rid)
		await _secs(tree, 1.0)
		print("snow-hold: %d failure(s)" % _fails.size())
		return {"ok": _fails.is_empty(), "fails": _fails}

	# The layers.
	var base_cols := int(loader.get("_elev_cols"))
	var half := float(loader.get("_half_extent"))
	var base_sp := 2.0 * half / float(maxi(base_cols - 1, 1))
	var plan := SnowHold.plan(float(loader.get("_lat")), float(loader.get("_lon")), half, SnowHold.FAR_PX_M, SnowHold.FAR_MAX_TILES)
	var tiles_expected := base_sp > float(plan["px_m"]) * 1.05
	var grid_ok := _has_flag(GRID_OK_ARG) or not tiles_expected
	print("snow-hold   base grid %d x %d, %.0f m a vertex; a Terrarium pixel there is %.1f m (%s)" % [
		base_cols, base_cols, base_sp, float(plan["px_m"]), "tiles expected" if tiles_expected else "the grid is already finer"])
	await _wait_for_hold(tree, snow, not grid_ok)
	var st: Dictionary = snow.hold.state()
	print("snow-hold   state %s" % str(st))
	_ok(bool(snow.call("noise_ready")), "the look's noise texture is made and published")
	_ok(int(snow.published["far"]) > 0 and snow.hold.has_far(), "the far layer is made and published (%s)" % str(st["far"]))
	_ok(grid_ok or str(st["far"]) == "dem", "the far layer is cleaned Terrarium tiles, not the base grid's stand-in (%s, %d of %d tiles)" % [
		str(st["far"]), int(st["tiles_done"]), int(st["tiles"])])
	var det_res := int((snow.get("_detail") as Dictionary).get("res", 0))
	_ok(str(st["near"]) == "dem" or det_res < SnowHoldService.NEAR_MIN_RES,
		"the near layer comes from the detail DEM (%s; its grid was %d wide)" % [str(st["near"]), det_res])
	if str(st["far"]) == "dem":
		_ok(float(st["dropped_share"]) < DROPPED_MAX, "the cleaning drops %.2f %% of the land pixels (under %.0f %%)" % [
			float(st["dropped_share"]) * 100.0, DROPPED_MAX * 100.0])
		var fr := _flat_rock(loader, snow)
		# Not none: a gorge a pixel or two wide does not show in a base grid 200 to 350 m a vertex.
		_ok(float(fr["rock"]) <= FLAT_ROCK_MAX * float(fr["flat"]), "hardly a far texel is over 90 %% bare where the base grid is flat for 500 m round (%d of %d flat vertices, at most %.2f %%)" % [
			int(fr["rock"]), int(fr["flat"]), FLAT_ROCK_MAX * 100.0])
	_ok(bool(snow.hold.far_image()["image"].has_mipmaps()), "the far texture has its mipmaps")

	# The far mountains, map on against off.
	var gy := _h(loader, eye.x, eye.z)
	var tops := _peaks(loader, float(loader.get("_built_extent")) * 0.5, eye)
	if tops.size() < 2:
		_ok(false, "high ground to look at")
	else:
		var t0: Vector3 = tops[0]
		var t1: Vector3 = tops[1]
		var to0 := Vector3(t0.x - eye.x, 0.0, t0.z - eye.z).normalized()
		var to1 := Vector3(t1.x - eye.x, 0.0, t1.z - eye.z).normalized()
		var at := func(p: Vector3, up: float) -> Vector3: return Vector3(p.x, maxf(_h(loader, p.x, p.z), gy) + up, p.z)
		var views := {
			"peak": [at.call(t0 - to0 * 5000.0, 350.0), t0],
			"peak2": [at.call(t1 - to1 * 5000.0, 350.0), t1],
			"gully": [at.call(t0 - to0 * 1800.0, 150.0), t0],
			"eye": [Vector3(eye.x, gy + 1.7, eye.z), t0],
		}
		var rose := 0
		var fell := 0
		var best := 0.0
		for vn: String in ["peak", "peak2", "gully"]:
			var a: Vector3 = views[vn][0]
			var b: Vector3 = views[vn][1]
			cam.global_transform = Transform3D(Basis.looking_at(b - a, Vector3.UP), a)
			snow.call("set_hold_enabled", true)
			await _secs(tree, SETTLE_S)
			var on := _grab(main)
			snow.call("set_hold_enabled", false)
			await _secs(tree, SETTLE_S)
			var off := _grab(main)
			snow.call("set_hold_enabled", true)
			var d_on := _dark_share(on)
			var d_off := _dark_share(off)
			print("snow-hold   %s: dark rock %.1f %% with the map, %.1f %% without" % [vn, d_on * 100.0, d_off * 100.0])
			_save(on, "%s_on" % vn)
			_save(off, "%s_off" % vn)
			if d_on > d_off + 0.01:
				rose += 1
			if d_on < d_off - 0.01:
				fell += 1
			best = maxf(best, d_on - d_off)
		_ok(rose >= 1 and fell == 0, "the far mountains show more dark rock with the map (%d of 3 views darker, %d lighter, best +%.1f %%)" % [
			rose, fell, best * 100.0])

		# Midsummer: no snow at the site, so the map must change nothing. The snowline is switched
		# off for this part (the hills may carry snow in July) and put back after.
		var had_bands := bool(snow.call("bands_enabled"))
		snow.call("set_bands_enabled", false)
		var sp := SUMMER.split("-")
		main.set("year", int(sp[0]))
		main.set("month", int(sp[1]))
		main.set("day", int(sp[2]))
		main.set("day_time", 13.0)
		var tw := Time.get_ticks_msec()
		while float(main.call("get_snow_depth_m")) > 0.0 and Time.get_ticks_msec() - tw < 30000:
			await _secs(tree, 0.5)
		var a2: Vector3 = views["peak"][0]
		var b2: Vector3 = views["peak"][1]
		cam.global_transform = Transform3D(Basis.looking_at(b2 - a2, Vector3.UP), a2)
		snow.call("set_hold_enabled", true)
		await _secs(tree, SETTLE_S)
		# On, off, on with the same gaps: water and grass move, so the noise is what the same
		# setting differs by over TWICE the gap that on and off are apart.
		var s_on := _grab(main)
		snow.call("set_hold_enabled", false)
		await _secs(tree, SETTLE_S)
		var s_off := _grab(main)
		snow.call("set_hold_enabled", true)
		await _secs(tree, SETTLE_S)
		var s_on2 := _grab(main)
		_save(s_on, "summer_on")
		_save(s_off, "summer_off")
		var noise := _diff(s_on, s_on2)
		var delta := _diff(s_on, s_off)
		print("snow-hold   %s (snow %.3f m): on against off differs %.3f, two of the same, twice as far apart, %.3f" % [
			SUMMER, float(main.call("get_snow_depth_m")), delta, noise])
		_ok(float(main.call("get_snow_depth_m")) > 0.0 or delta <= noise + 0.25,
			"with no snow the map changes nothing (%.3f against noise %.3f)" % [delta, noise])
		snow.call("set_bands_enabled", had_bands)

		# GPU: the snowy view, alternated.
		var ps := snowy.split("-")
		main.set("year", int(ps[0]))
		main.set("month", int(ps[1]))
		main.set("day", int(ps[2]))
		main.set("day_time", 13.0)
		await _secs(tree, SETTLE_S)
		var a3: Vector3 = views["peak"][0]
		var b3: Vector3 = views["peak"][1]
		cam.global_transform = Transform3D(Basis.looking_at(b3 - a3, Vector3.UP), a3)
		var diffs: Array = []
		var on_ms: Array = []
		var off_ms: Array = []
		for k in GPU_PAIRS:
			snow.call("set_hold_enabled", false)
			await _secs(tree, 1.0)
			var g0: float = await _gpu_ms(tree, vp_rid, 45)
			snow.call("set_hold_enabled", true)
			await _secs(tree, 1.0)
			var g1: float = await _gpu_ms(tree, vp_rid, 45)
			off_ms.append(g0)
			on_ms.append(g1)
			diffs.append(g1 - g0)
		var sorted_d := diffs.duplicate()
		sorted_d.sort()
		on_ms.sort()
		off_ms.sort()
		var med := (float(sorted_d[GPU_PAIRS / 2 - 1]) + float(sorted_d[GPU_PAIRS / 2])) * 0.5
		_ok(med < GPU_BUDGET_MS, "GPU: the hold map costs %.2f ms (median of %d pairs; %.2f on against %.2f off; pairs %s)" % [
			med, GPU_PAIRS, float(on_ms[GPU_PAIRS / 2]), float(off_ms[GPU_PAIRS / 2]), str(diffs)])

	_restore(main, loader, snow, cam, hidden, sky, style0, ts0, [y0, m0, d0, t0h], vp_rid)
	await _secs(tree, 1.0)
	_ok(bool(snow.call("hold_enabled")), "everything handed back")
	print("snow-hold: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


func _sun_alt_deg(main: Node, hour: float) -> float:
	main.set("day_time", hour)
	var sun: Vector3 = main.get("clock").call("get_sun_direction")
	return rad_to_deg(asin(clampf(sun.normalized().y, -1.0, 1.0)))


## The look set. The date is already on the clock and the clock is held.
func _look(main: Node, loader: Node, snow: Node, cam: Camera3D, eye: Vector3) -> void:
	var tree := main.get_tree()
	var tag := _arg(LOOK_TAG_ARG)
	if tag.is_empty():
		tag = "look"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(LOOK_DIR))
	await _wait_for_hold(tree, snow, false)
	var st: Dictionary = snow.hold.state()
	print("snow-look   layers: far %s, near %s (hold v%d)" % [str(st["far"]), str(st["near"]), SnowHold.VERSION])
	# Noon = the sun's highest hour; low = the first hour after it with the sun LOOK_LOW_DEG up.
	var noon := 12.0
	var best := -90.0
	var h := 9.0
	while h <= 16.0:
		var a := _sun_alt_deg(main, h)
		if a > best:
			best = a
			noon = h
		h += 0.1
	var low := noon
	var low_alt := best
	h = noon
	while h < 23.9:
		var a2 := _sun_alt_deg(main, h)
		if absf(a2 - LOOK_LOW_DEG) < absf(low_alt - LOOK_LOW_DEG):
			low_alt = a2
			low = h
		if a2 < LOOK_LOW_DEG:
			break
		h += 0.05
	var gy := _h(loader, eye.x, eye.z)
	var tops := _peaks(loader, float(loader.get("_built_extent")) * 0.5, eye)
	_ok(tops.size() >= 2, "high ground to look at")
	if tops.size() < 2:
		return
	var t0: Vector3 = tops[0]
	var t1: Vector3 = tops[1]
	var to0 := Vector3(t0.x - eye.x, 0.0, t0.z - eye.z).normalized()
	var to1 := Vector3(t1.x - eye.x, 0.0, t1.z - eye.z).normalized()
	var at := func(p: Vector3, up: float) -> Vector3: return Vector3(p.x, maxf(_h(loader, p.x, p.z), gy) + up, p.z)
	var views := {
		"eye": [Vector3(eye.x, gy + 1.7, eye.z), t0],
		"up30": [Vector3(eye.x, gy + 30.0, eye.z), t0],
		"up200": [Vector3(eye.x, gy + 200.0, eye.z), Vector3(t0.x, t0.y * 0.5, t0.z)],
		"up1000": [Vector3(eye.x, gy + 1000.0, eye.z), Vector3(t0.x, 0.0, t0.z)],
		"peak": [at.call(t0 - to0 * 5000.0, 350.0), t0],
		"peak2": [at.call(t1 - to1 * 5000.0, 350.0), t1],
		"gully": [at.call(t0 - to0 * 1800.0, 150.0), t0],
	}
	var shot := 0
	for sun: Array in [["noon", noon], ["low", low]]:
		var alt := _sun_alt_deg(main, float(sun[1]))
		await _secs(tree, 3.0)
		print("snow-look   %s: %.2f h, sun %.1f deg up, snow %.2f m" % [str(sun[0]), float(sun[1]), alt, float(main.call("get_snow_depth_m"))])
		for vn: String in views:
			var a3: Vector3 = views[vn][0]
			var b3: Vector3 = views[vn][1]
			cam.global_transform = Transform3D(Basis.looking_at(b3 - a3, Vector3.UP), a3)
			await _secs(tree, LOOK_SETTLE_S)
			var img := _grab(main)
			if img != null:
				img.save_png("%s/%s_%s_%s.png" % [LOOK_DIR, tag, vn, str(sun[0])])
				shot += 1
	_ok(shot == views.size() * 2, "the look set is shot (%d pictures under %s, tag %s)" % [shot, LOOK_DIR, tag])


func _restore(main: Node, _loader: Node, snow: Node, cam: Camera3D, hidden: Array, sky: Node, style0: String,
		ts0: float, date: Array, vp_rid: RID) -> void:
	snow.call("set_hold_enabled", true)
	RenderingServer.viewport_set_measure_render_time(vp_rid, false)
	main.call("pop_clock_claim", "snow_hold_check")
	main.call("pop_camera_claim", "snow_hold_check")
	cam.queue_free()
	if sky != null:
		sky.call("clear_forced")
	main.set("horizon_inputs_override", {})
	main.set("year", date[0])
	main.set("month", date[1])
	main.set("day", date[2])
	main.set("day_time", date[3])
	main.set("time_scale", ts0)
	RenderStylePrefs.set_style(style0)
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
