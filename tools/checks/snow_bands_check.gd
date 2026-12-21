extends RefCounted

## The snowline (F-051 Phase 2, snow by height) on a REAL world (sandbox, windowed, about two minutes):
##   tools\harness.ps1 -World <world> -RunScript res://tools/checks/snow_bands_check.gd -Label snow_bands -Timeout 900
## Run it on a world with mountains in its map and full years of weather. UI hidden, a clear dry sky, the
## realistic style, the clock held by a claim. It asserts:
##   - every shader that takes the bands compiles;
##   - a water year is read and worked out, and no frame of it is much longer than the ones round it;
##   - Main.get_snow_depth_m is the same number on 12 dates with the bands on and off (look only);
##   - the flat ground at the weather's own height carries exactly that depth, on those dates;
##   - with the site bare and the hills white, the picture of the hills changes with the bands and the
##     ground at the site does not;
##   - a scrub to midsummer and back gives the same 48 depths and the same picture, within the frame's noise;
##   - a blizzard previewed on 15 July still whitens the low ground with the bands on;
##   - GPU ms of the snowline itself (`--snow-bands-cost` does only that); all the snow
##     on the hills against bare ones is printed, not judged.
## It prints the snowline by month for two years, the days snow lies at each height, and the largest step
## on the first day between two water years. Shots under user://screenshots/snow_bands/.
## Prints one `snow-bands PASS|FAIL: ...` line per assertion and puts everything back.

const SHADERS := [
	"res://core/terrain/terrain_detail.gdshader",
	"res://core/terrain/terrain_detail_no_sdfgi.gdshader",
	"res://core/terrain/building_roof.gdshader",
	"res://core/terrain/building_wall.gdshader",
	"res://vegetation/bark.gdshader",
	"res://vegetation/foliage.gdshader",
	"res://vegetation/leaf_canopy.gdshader",
	"res://vegetation/grass.gdshader",
	"res://vegetation/veg_impostor.gdshader",
	"res://vegetation/sward/sward_blade.gdshader",
	"res://vegetation/sward/sward_carpet.gdshader",
	"res://vegetation/sward/sward_flower.gdshader",
	"res://vegetation/ruins/ruin_tuft.gdshader",
]
const DIR := "user://screenshots/snow_bands"
const CLAIM := "snow_bands_check"
## The two years whose snowlines are printed; the shots are in the water year that ends in the first.
const YEARS := [2024, 2025]
const SHOT_DAYS := [60, 101, 150, 196, 260]
const YEAR_WAIT_S := 45.0
const SETTLE_S := 1.6
const GPU_PAIRS := 6
## The snowline itself, measured where the ground is white with it on and off. The plan hoped for 0.1 ms. Thin snow
## (under 0.25 m) below deeper snow is drawn in patches, and those read three more noise scales: 0.5 to 1.2 ms was
## measured where they fill the picture (Mount Vernon, 0.11 m), about 0.2 under a deep pack. The limit only catches it
## getting worse.
const OWN_PAIRS := 16
const OWN_PLAN_MS := 0.1
const OWN_LIMIT_MS := 1.5
## Only that measurement (about a minute).
const COST_ARG := "--snow-bands-cost"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("snow-bands %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _grab(main: Node) -> Image:
	return main.get_viewport().get_texture().get_image()


func _save(img: Image, name: String) -> void:
	if img != null:
		img.save_png("%s/%s.png" % [DIR, name])


## Mean difference between two frames, 0..255, over the whole picture.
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


## The share of the picture that changed by more than a few levels.
func _changed(a: Image, b: Image) -> float:
	if a == null or b == null:
		return 0.0
	var ia := a.duplicate() as Image
	var ib := b.duplicate() as Image
	for im: Image in [ia, ib]:
		im.resize(240, 135, Image.INTERPOLATE_BILINEAR)
		im.convert(Image.FORMAT_L8)
	var da := ia.get_data()
	var db := ib.get_data()
	var n := 0
	for i in da.size():
		n += 1 if absi(int(da[i]) - int(db[i])) > 6 else 0
	return float(n) / float(maxi(da.size(), 1))


func _luma(img: Image) -> float:
	if img == null:
		return 0.0
	var small := img.duplicate() as Image
	small.resize(64, 36, Image.INTERPOLATE_BILINEAR)
	small.convert(Image.FORMAT_L8)
	var total := 0
	for v in small.get_data():
		total += v
	return float(total) / (64.0 * 36.0 * 255.0)


func _gpu_ms(tree: SceneTree, rid: RID, frames: int) -> float:
	var v: Array = []
	for i in frames:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


func _set_date(main: Node, y: int, m: int, d: int, h: float = 13.0) -> void:
	main.set("year", y)
	main.set("month", m)
	main.set("day", d)
	main.set("day_time", h)


## Until the table of the clock's water year is this dataset's own. The longest frame meanwhile, ms.
func _wait_year(tree: SceneTree, bands: Node) -> float:
	var t0 := Time.get_ticks_msec()
	var worst := 0.0
	var quiet := 0
	while float(Time.get_ticks_msec() - t0) < YEAR_WAIT_S * 1000.0:
		var a := Time.get_ticks_usec()
		await tree.process_frame
		worst = maxf(worst, float(Time.get_ticks_usec() - a) / 1000.0)
		var st: Dictionary = bands.call("state")
		quiet = quiet + 1 if bool(st["fresh"]) and not bool(st["busy"]) else 0
		if quiet >= 20:
			break
	return worst


func _worst_frame(tree: SceneTree, frames: int) -> float:
	var worst := 0.0
	for i in frames:
		var a := Time.get_ticks_usec()
		await tree.process_frame
		worst = maxf(worst, float(Time.get_ticks_usec() - a) / 1000.0)
	return worst


## The highest ground of the base grid within 25 km of the eye, world space.
func _peak(loader: Node, eye: Vector3) -> Vector3:
	var g: PackedFloat32Array = loader.get("_elev_grid")
	var cols := int(loader.get("_elev_cols"))
	var rows := int(loader.get("_elev_rows"))
	var half := float(loader.get("_half_extent")) * 0.92
	var best := Vector3(eye.x + 4000.0, -INF, eye.z)
	for r in range(0, rows, 2):
		for c in range(0, cols, 2):
			var x := lerpf(-half / 0.92, half / 0.92, float(c) / float(cols - 1))
			var z := lerpf(-half / 0.92, half / 0.92, float(r) / float(rows - 1))
			if absf(x) > half or absf(z) > half or Vector2(x - eye.x, z - eye.z).length() > 25000.0:
				continue
			var y := g[r * cols + c]
			if y > best.y:
				best = Vector3(x, y, z)
	best.y = float(loader.call("ground_height_at", best.x, best.z))
	return best


func _place(cam: Camera3D, from: Vector3, to: Vector3) -> void:
	var up := Vector3.UP if absf((to - from).normalized().y) < 0.98 else Vector3.FORWARD
	cam.global_transform = Transform3D(Basis.looking_at(to - from, up), from)


func _line_text(d: PackedFloat32Array, lv: PackedFloat32Array) -> String:
	var z := SnowBands.snowline_m(d, lv)
	if is_nan(z):
		return "none"
	return "all" if z <= lv[0] else "%.0f" % z


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var snow: Node = loader.call("snow") if loader != null and loader.has_method("snow") else null
	var bands: Node = snow.get("bands") if snow != null else null
	_ok(bands != null, "this is a TerrainLoader map with snow bands")
	if bands == null:
		return {"ok": false, "fails": _fails}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))

	# A shader that does not compile draws nothing and raises no script error.
	var broken: Array = []
	for path: String in SHADERS:
		var s := load(path) as Shader
		if s == null or RenderingServer.get_shader_parameter_list(s.get_rid()).size() < 6:
			broken.append(path.get_file())
	_ok(broken.is_empty(), "all %d shaders that take the bands compile (%s)" % [SHADERS.size(), str(broken)])

	var ts0 := float(main.get("time_scale"))
	var style0 := RenderStylePrefs.style()
	var was := [int(main.get("year")), int(main.get("month")), int(main.get("day")), float(main.get("day_time"))]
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
	main.call("push_clock_claim", CLAIM, {"time_scale": 0.0}, true)
	var src: Camera3D = main.get_viewport().get_camera_3d()
	var eye := src.global_position
	var cam := Camera3D.new()
	cam.fov = src.fov
	cam.far = maxf(src.far, 60000.0)
	cam.near = src.near
	main.add_child(cam)
	main.call("push_camera_claim", CLAIM, {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var rid := main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var xw: Node = main.get_node_or_null("/root/ExtremeWeather")
	if xw != null:
		xw.call("clear_forced")

	await _checks(main, loader, snow, bands, cam, eye, rid, xw)

	snow.call("set_bands_enabled", true)
	if xw != null:
		xw.call("clear_forced")
	RenderingServer.viewport_set_measure_render_time(rid, false)
	main.call("pop_clock_claim", CLAIM)
	main.call("pop_camera_claim", CLAIM)
	cam.queue_free()
	if sky != null:
		sky.call("clear_forced")
	main.set("horizon_inputs_override", {})
	_set_date(main, was[0], was[1], was[2], was[3])
	main.set("time_scale", ts0)
	RenderStylePrefs.set_style(style0)
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	await _secs(tree, 0.5)
	_ok(bool(snow.call("bands_enabled")), "everything handed back")
	print("snow-bands: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


## What the snowline costs by itself: mid winter, over the site, where everything carries snow whether the bands
## are on or off, so both sides shade the same amount of it. The order of each pair is turned round every time.
func _own_cost(main: Node, loader: Node, snow: Node, bands: Node, cam: Camera3D, eye: Vector3, rid: RID) -> void:
	var tree := main.get_tree()
	var gy := float(loader.call("ground_height_at", eye.x, eye.z))
	_place(cam, Vector3(eye.x, gy + 60.0, eye.z), Vector3(eye.x + 200.0, gy, eye.z))
	_set_date(main, YEARS[0], 1, 15)
	await _secs(tree, SETTLE_S)
	await _wait_year(tree, bands)
	var here := float(main.call("get_snow_depth_m"))
	if here <= 0.05:
		print("snow-bands   only %.2f m of snow at the site in January: the snowline's own cost is not measured here" % here)
		return
	loader.call("set_vegetation_hidden_transient", true)
	await _secs(tree, 1.0)
	var bare := await _own_pairs(tree, snow, rid)
	loader.call("set_vegetation_hidden_transient", false)
	await _secs(tree, 1.5)
	var whole := await _own_pairs(tree, snow, rid)
	print("snow-bands   the snowline itself, %.2f m of snow at the site: %.3f ms with the plants hidden (middle half %.3f to %.3f), %.3f with them (%.3f to %.3f)" % [
		here, bare[0], bare[1], bare[2], whole[0], whole[1], whole[2]])
	_ok(maxf(whole[0], bare[0]) <= OWN_LIMIT_MS, "GPU: the snowline itself costs %.3f ms at worst where all is white (limit %.1f; the plan hoped for %.1f)" % [
		maxf(whole[0], bare[0]), OWN_LIMIT_MS, OWN_PLAN_MS])


## [median, lower quarter, upper quarter] of on - off, ms.
func _own_pairs(tree: SceneTree, snow: Node, rid: RID) -> PackedFloat64Array:
	var gaps: Array = []
	for k in OWN_PAIRS:
		var first_on := k % 2 == 0
		snow.call("set_bands_enabled", first_on)
		await _secs(tree, 0.35)
		var a: float = await _gpu_ms(tree, rid, 30)
		snow.call("set_bands_enabled", not first_on)
		await _secs(tree, 0.35)
		var b: float = await _gpu_ms(tree, rid, 30)
		gaps.append((a - b) if first_on else (b - a))
	snow.call("set_bands_enabled", true)
	gaps.sort()
	return PackedFloat64Array([(float(gaps[OWN_PAIRS / 2 - 1]) + float(gaps[OWN_PAIRS / 2])) * 0.5, float(gaps[OWN_PAIRS / 4]), float(gaps[OWN_PAIRS * 3 / 4])])


func _checks(main: Node, loader: Node, snow: Node, bands: Node, cam: Camera3D, eye: Vector3, rid: RID, xw: Node) -> void:
	var tree := main.get_tree()
	var lat := float(loader.get("_lat"))
	var gy := float(loader.call("ground_height_at", eye.x, eye.z))
	var peak := _peak(loader, eye)
	var hill_from := Vector3(eye.x, gy + 300.0, eye.z)
	_place(cam, hill_from, peak)
	if COST_ARG in OS.get_cmdline_user_args():
		await _own_cost(main, loader, snow, bands, cam, eye, rid)
		return

	# --- a year read and worked out, and what it costs the frames ---------------------------------------
	_set_date(main, YEARS[0], 2, 1)
	await _wait_year(tree, bands)
	await _secs(tree, 2.0)
	var quiet: float = await _worst_frame(tree, 120)
	bands.call("invalidate")
	var t0 := Time.get_ticks_msec()
	var worst: float = await _wait_year(tree, bands)
	var took := float(Time.get_ticks_msec() - t0) / 1000.0
	var st: Dictionary = bands.call("state")
	var made := bool(st["fresh"]) and (st["levels"] as PackedFloat32Array).size() == SnowBands.N
	_ok(made, "the water year is read and worked out (%.1f s, reading %.0f ms in all, bands %.0f ms on the worker)" % [
		took, float(st["stats"]["forcing_ms"]), float(st["stats"]["build_ms"])])
	if not made:
		return
	_ok(worst < quiet + 25.0, "the slowest frame meanwhile is %.1f ms (%.1f ms with nothing to do)" % [worst, quiet])
	var lv: PackedFloat32Array = st["levels"]
	var z_ref := float(st["z_ref"])
	print("snow-bands   heights %.0f to %.0f m, %.0f m apart; the weather stands for %.0f m; the ground here is at %.0f m" % [
		lv[0], lv[15], lv[1] - lv[0], z_ref, gy + float(loader.get("_built_center_elev"))])

	# --- 12 dates: the site's own depth is untouched, and the bands meet it ----------------------------------
	var same := 0
	var met := 0
	var bare: Array = []
	for m in range(1, 13):
		snow.call("set_bands_enabled", true)
		_set_date(main, YEARS[0], m, 15)
		await _secs(tree, 0.4)
		if not bool((bands.call("state") as Dictionary)["fresh"]):
			await _wait_year(tree, bands)
			await _secs(tree, 0.4)
		var on := float(main.call("get_snow_depth_m"))
		var s: Dictionary = bands.call("state")
		snow.call("set_bands_enabled", false)
		await _secs(tree, 0.2)
		if float(main.call("get_snow_depth_m")) == on:
			same += 1
		var wy := SnowBands.water_year_of(YEARS[0], m, 15, lat)
		var tab: Dictionary = bands.call("table", wy.x)
		if tab.is_empty():
			print("snow-bands   %d-%02d: no table" % [YEARS[0], m])
			continue
		var d := SnowBands.anchor(tab, float(wy.y) + 13.0 / 24.0, on, z_ref)
		if absf(SnowBands.depth_at(d, lv, z_ref, 0.0, 1.0) - on) < 0.002 or z_ref < lv[0] or z_ref > lv[15]:
			met += 1
		if on <= 0.0 and d[SnowBands.ROW_FLAT * SnowBands.N + 15] > 0.2:
			bare.append(m)
		print("snow-bands   %d-%02d-15: %.2f m at the site, snowline %s m, %.2f m on the top (shown: %s)" % [
			YEARS[0], m, on, _line_text(d, lv), d[SnowBands.ROW_FLAT * SnowBands.N + 15], "on" if bool(s["on"]) else "off"])
	snow.call("set_bands_enabled", true)
	_ok(same == 12, "the snow depth the game reads is the same with the bands on and off (%d of 12 dates)" % same)
	_ok(met == 12, "flat ground at the weather's own height carries exactly that depth (%d of 12)" % met)

	# --- the days snow lies at each height, and the seam between two years --------------------------------------
	var first_wy := SnowBands.water_year_of(YEARS[0], 2, 1, lat).x
	_print_days(bands.call("table", first_wy), lv, first_wy)
	_set_date(main, YEARS[1], 2, 1)
	await _wait_year(tree, bands)
	var second: Dictionary = bands.call("table", first_wy + 1)
	var line := ""
	for i in range(0, SnowBands.water_year_days(first_wy + 1), 30):
		if second.is_empty():
			break
		var dt := SnowBands.date_of(first_wy + 1, i, lat)
		var row := SnowBands.sample(second, float(i))
		line += " %d-%02d:%s" % [dt.x, dt.y, _line_text(row.slice(0, 48), second["levels"])]
	print("snow-bands   water year %d by its own weather, before the site's snow is laid over it, snowline m:%s" % [first_wy + 1, line])
	_print_days(second, second.get("levels", PackedFloat32Array()), first_wy + 1)
	var before: Dictionary = bands.call("table", first_wy)
	if not before.is_empty() and not second.is_empty():
		var a := SnowBands.sample(before, float(int(before["days"])))
		var b := SnowBands.sample(second, 0.0)
		var step := 0.0
		var at := 0
		for k in SnowBands.N:
			var gap := absf(a[SnowBands.N + k] - b[SnowBands.N + k])
			if gap > step:
				step = gap
				at = k
		print("snow-bands   the largest step on the first day of the new water year: %.2f m at %.0f m" % [step, lv[at]])

	# --- the shots -----------------------------------------------------------------------------------------------
	for day: int in SHOT_DAYS:
		var dt := SnowBands.date_of(first_wy, day, lat)
		_set_date(main, dt.x, dt.y, dt.z)
		await _secs(tree, SETTLE_S)
		await _wait_year(tree, bands)
		_save(_grab(main), "day%03d_%02d%02d" % [day, dt.y, dt.z])

	# --- bare site, white hills ------------------------------------------------------------------------------------
	if bare.is_empty():
		print("snow-bands   no month of %d has a bare site under white hills: that part is skipped" % YEARS[0])
	else:
		# The first one: later in the summer the line stands over all the ground in view.
		var pick := int(bare[0])
		# From close by: from the valley the high ground is a thin strip in the haze.
		var away := Vector2(eye.x - peak.x, eye.z - peak.z).normalized() * 1500.0
		var near := Vector3(peak.x + away.x, 0.0, peak.z + away.y)
		near.y = maxf(float(loader.call("ground_height_at", near.x, near.z)), peak.y) + 250.0
		_place(cam, near, peak)
		_set_date(main, YEARS[0], pick, 15)
		await _secs(tree, SETTLE_S)
		await _wait_year(tree, bands)
		await _secs(tree, SETTLE_S)
		var h_on := _grab(main)
		var d_on: PackedFloat32Array = ((bands.call("state") as Dictionary)["depths"] as PackedFloat32Array).duplicate()
		snow.call("set_bands_enabled", false)
		await _secs(tree, SETTLE_S)
		var h_off := _grab(main)
		snow.call("set_bands_enabled", true)
		await _secs(tree, SETTLE_S)
		var h_on2 := _grab(main)
		_save(h_on, "hills_%02d_on" % pick)
		_save(h_off, "hills_%02d_off" % pick)
		var noise := _diff(h_on, h_on2)
		var turned := _changed(h_on, h_off)
		var still := _changed(h_on, h_on2)
		_ok(turned > still + 0.05, "month %d, bare here and white up there: %.1f %% of the picture of the high ground changes with the bands (%.1f %% by itself)" % [
			pick, turned * 100.0, still * 100.0])
		_ok(_luma(h_on) > _luma(h_off), "and they are brighter (%.3f against %.3f)" % [_luma(h_on), _luma(h_off)])
		# Straight down at the site.
		_place(cam, Vector3(eye.x, gy + 40.0, eye.z), Vector3(eye.x + 1.0, gy, eye.z))
		await _secs(tree, SETTLE_S)
		var g_on := _grab(main)
		snow.call("set_bands_enabled", false)
		await _secs(tree, SETTLE_S)
		var g_off := _grab(main)
		snow.call("set_bands_enabled", true)
		await _secs(tree, SETTLE_S)
		var g_on2 := _grab(main)
		_save(g_on, "ground_%02d_on" % pick)
		_ok(_diff(g_on, g_off) <= _diff(g_on, g_on2) + 0.5, "the ground at the site stays as it was (%.2f, noise %.2f)" % [
			_diff(g_on, g_off), _diff(g_on, g_on2)])
		# There and back.
		_place(cam, near, peak)
		await _secs(tree, SETTLE_S)
		_set_date(main, YEARS[0], 1, 20)
		await _secs(tree, 1.0)
		_set_date(main, YEARS[0], pick, 15)
		await _secs(tree, SETTLE_S)
		await _wait_year(tree, bands)
		await _secs(tree, SETTLE_S)
		var d_back: PackedFloat32Array = (bands.call("state") as Dictionary)["depths"]
		_ok(d_back == d_on, "a scrub away and back gives the same 48 depths")
		_ok(_diff(h_on, _grab(main)) <= noise + 1.0, "and the same picture (%.2f, noise %.2f)" % [_diff(h_on, _grab(main)), noise])

		# --- what it costs -------------------------------------------------------------------------------
		var gaps: Array = []
		for k in GPU_PAIRS:
			snow.call("set_bands_enabled", false)
			await _secs(tree, 0.6)
			var g0: float = await _gpu_ms(tree, rid, 30)
			snow.call("set_bands_enabled", true)
			await _secs(tree, 0.6)
			var g1: float = await _gpu_ms(tree, rid, 30)
			gaps.append(g1 - g0)
		gaps.sort()
		# With the bands off these hills have no snow to shade at all: this is the snow's cost, not the lookup's.
		print("snow-bands   GPU: all the snow on those hills costs %.2f ms against bare ones (pairs %s)" % [float(gaps[GPU_PAIRS / 2]), str(gaps)])
	await _own_cost(main, loader, snow, bands, cam, eye, rid)

	# --- a blizzard in July -----------------------------------------------------------------------------------------
	if xw == null:
		print("snow-bands   no hazard director: the blizzard is skipped")
		return
	_place(cam, Vector3(eye.x, gy + 40.0, eye.z), Vector3(eye.x + 1.0, gy, eye.z))
	_set_date(main, YEARS[0], 7, 15)
	await _secs(tree, SETTLE_S)
	await _wait_year(tree, bands)
	var warm := _grab(main)
	xw.call("force_hazard", "blizzard", 1.0, 6.0)
	await _secs(tree, 3.0)
	var white := _grab(main)
	snow.call("set_bands_enabled", false)
	await _secs(tree, SETTLE_S)
	var white_off := _grab(main)
	snow.call("set_bands_enabled", true)
	_save(warm, "july_clear")
	_save(white, "july_blizzard")
	_ok(_luma(white) > _luma(warm) + 0.05, "a blizzard previewed on 15 July whitens the low ground (%.3f against %.3f)" % [_luma(white), _luma(warm)])
	_ok(_luma(white) > _luma(white_off) - 0.04, "as much as with the bands off (%.3f against %.3f)" % [_luma(white), _luma(white_off)])


func _print_days(tab: Dictionary, lv: PackedFloat32Array, water_year: int) -> void:
	if tab.is_empty():
		print("snow-bands   water year %d: no table" % water_year)
		return
	var out := ""
	var days := int(tab["days"])
	var depth: PackedFloat32Array = tab["depth"]
	for b in range(0, SnowBands.N, 3):
		var lying := 0
		for i in days:
			if depth[(i + 1) * SnowBands.N * SnowBands.ROWS + SnowBands.ROW_FLAT * SnowBands.N + b] > 0.02:
				lying += 1
		out += "  %.0f m: %d" % [lv[b], lying]
	print("snow-bands   water year %d, days snow lies on flat ground at each height (degree-day factor %.1f):%s" % [water_year, SnowBands.DDF, out])
