extends RefCounted

## How the cloud deck MOVES, and that it is in the video (sandbox, WINDOWED; an open site):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/cloud_motion_check.gd -Label cloud_motion -Timeout 900
##   -UserArgs @("--cloud-motion-tag=before")   names the shots' folder
##
## Plays the video preview (the export's own sky director) over a day of real weather at two
## speeds, one video frame at a time, the camera looking up at the sky, and reads:
##   - the clouds are there: the sky with the deck differs from the sky with "None";
##   - they drift while the preview plays (the clock is HELD by it);
##   - no pop: the largest change between two neighbouring frames against the usual one;
##   - no type or height jump: the uniforms between two neighbouring frames;
##   - the day's cloudiest hour still shows at Max (easing must not average it away).
## Then the game itself at Max for five seconds (no video).
## Then a short real export through ffmpeg: its frames hold moving clouds too.
## Shots under screenshots\cloud_motion\<tag>\.

const LABEL := "cloud_motion"
const FPS := 30
const FRAMES := 150

var _fails: Array = []
var _tag := "now"
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("cloud-motion %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _mat(main: Node) -> ShaderMaterial:
	return main.call("_sky_material") as ShaderMaterial


func _opts(start: float, hours: float, hps: float, clouds: bool) -> Dictionary:
	var o := ClimelapseExportOptions.defaults()
	o["start_abs"] = start
	o["end_abs"] = start + hours
	o["hours_per_second"] = hps
	o["fps"] = FPS
	o["clouds"] = clouds
	o["width"] = 640
	o["height"] = 360
	o["settle_frames"] = 1
	o["timecode"] = false
	return ClimelapseExportOptions.normalize(o)


## The sky part of the window, small, as grey floats.
func _grab(main: Node, keep: String = "") -> PackedFloat32Array:
	await RenderingServer.frame_post_draw
	var img := main.get_viewport().get_texture().get_image()
	if not keep.is_empty():
		img.save_png(_dir.path_join(keep + ".png"))
	return _grey(img)


static func _grey(img: Image) -> PackedFloat32Array:
	var w := img.get_width()
	var h := img.get_height()
	# Under the preview's own bar, over the ground.
	var part := img.get_region(Rect2i(0, int(h * 0.2), w, int(h * 0.5)))
	part.resize(192, 54, Image.INTERPOLATE_BILINEAR)
	part.convert(Image.FORMAT_L8)
	var b := part.get_data()
	var out := PackedFloat32Array()
	out.resize(b.size())
	for i in b.size():
		out[i] = float(b[i]) / 255.0
	return out


static func _diff(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var s := 0.0
	var n := mini(a.size(), b.size())
	for i in n:
		s += absf(a[i] - b[i])
	return s / maxf(float(n), 1.0)


static func _pct(v: Array, p: float) -> float:
	if v.is_empty():
		return 0.0
	var s := v.duplicate()
	s.sort()
	return float(s[clampi(int(p * float(s.size() - 1)), 0, s.size() - 1)])


## The share of the sky a deck's layers close together.
static func _closed(deck: Dictionary) -> float:
	var open := 1.0
	for l in deck.get("layers", []):
		open *= 1.0 - clampf(float(l.get("cover", 0.0)), 0.0, 1.0)
	return 1.0 - open


## One run of the preview: {diffs, drift_m, jump_h (largest base change a frame, m), jump_c}.
func _play(main: Node, loader: Node, start: float, hps: float, name: String) -> Dictionary:
	var tree := main.get_tree()
	var hours := hps * float(FRAMES) / float(FPS)
	var ok := bool(loader.call("start_climelapse_preview", _opts(start, hours, hps, true), NAN, true))
	_ok(ok, "%s: the preview starts" % name)
	if not ok:
		return {}
	var pv: Node = loader.get("_clim_preview")
	pv.call("seek", 0.0)
	await _frames(tree, 20)
	var drift0: PackedVector2Array = (main.get("_cloud_drift_m") as PackedVector2Array).duplicate()
	var prev := await _grab(main, name + "_000")
	var prev_la: PackedVector4Array = _mat(main).get_shader_parameter("cloud_layers_a")
	var diffs: Array = []
	var jump_h := 0.0
	var jump_c := 0.0
	var genera := {}
	var asked := 0.0
	var seen := 0.0
	var drv: Node = main.get_node("CloudSky")
	for i in range(1, FRAMES):
		pv.call("seek", float(i) / float(FPS))
		await tree.process_frame
		var g := await _grab(main, "%s_%03d" % [name, i] if i % 10 == 0 else "")
		diffs.append(_diff(prev, g))
		prev = g
		var la: PackedVector4Array = _mat(main).get_shader_parameter("cloud_layers_a")
		for s in 3:
			genera[int(la[s].x)] = true
			# The layer it was a frame ago = the nearest of its type (two decks can share one).
			if la[s].w <= 0.05:
				continue
			var near := -1
			for q in 3:
				if int(prev_la[q].x) == int(la[s].x) and prev_la[q].w > 0.0 						and (near < 0 or absf(la[s].y - prev_la[q].y) < absf(la[s].y - prev_la[near].y)):
					near = q
			if near >= 0:
				jump_h = maxf(jump_h, absf(la[s].y - prev_la[near].y))
				jump_c = maxf(jump_c, absf(la[s].w - prev_la[near].w))
		prev_la = la.duplicate()
		asked = maxf(asked, _closed(drv.call("target_deck")))
		if i % 30 == 1:
			print("cloud-motion %s %.1f h: asked %s" % [name, float(i) / FPS * hps, str(drv.call("target_deck").get("layers", []))])
		seen = maxf(seen, _closed((drv.call("state") as Dictionary)["deck"]))
	var drift1: PackedVector2Array = (main.get("_cloud_drift_m") as PackedVector2Array).duplicate()
	loader.call("stop_climelapse_preview")
	await _frames(tree, 6)
	var d := drift0[0].distance_to(drift1[0])
	var out := {"diffs": diffs, "drift_m": d, "jump_h": jump_h, "jump_c": jump_c, "asked": asked, "seen": seen}
	print("cloud-motion %s: frame change median %.4f p95 %.4f max %.4f (max / median %.1f) | low drift %.0f m | largest base step %.0f m, cover step %.3f a frame | most cover asked for %.2f, shown %.2f | genera %s" % [
		name, _pct(diffs, 0.5), _pct(diffs, 0.95), _pct(diffs, 1.0), _pct(diffs, 1.0) / maxf(_pct(diffs, 0.5), 1e-5),
		d, jump_h, jump_c, asked, seen, str(genera.keys())])
	return out


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	for a in OS.get_cmdline_user_args():
		if str(a).begins_with("--cloud-motion-tag="):
			_tag = str(a).trim_prefix("--cloud-motion-tag=")
	_dir = ProjectSettings.globalize_path("user://screenshots").path_join(LABEL).path_join(_tag)
	DirAccess.make_dir_recursive_absolute(_dir)
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var drv: Node = main.get_node_or_null("CloudSky")
	var ws: Node = main.get_node_or_null("/root/WeatherService")
	_ok(loader != null and drv != null and _mat(main) != null and ws != null, "loader, CloudSky, the sky and the weather are there")
	if loader == null or drv == null or ws == null:
		return {"ok": false}
	var h0 := float(main.call("get_absolute_hours"))
	var ts0 := float(main.get("time_scale"))
	main.set("time_scale", 0.0)
	# The painted styles flatten light; layers of UI are not the sky.
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style("realistic")

	# A day whose daytime cover moves: between a clear and a closed sky.
	var clock: CelestialClock = main.get("clock")
	var day0 := floorf(h0 / 24.0) * 24.0
	var best := day0
	var best_v := -1.0
	for k in range(-20, 8):
		var d := day0 + 24.0 * float(k)
		var lo := 1.0
		var hi := 0.0
		for hh in range(8, 19):
			var dd: Dictionary = clock.abs_hours_to_date(d + float(hh))
			var c := float(ws.call("cloud_cover_frac", int(dd["month"]), int(dd["day"]), float(dd["day_time"])))
			if is_finite(c):
				lo = minf(lo, c)
				hi = maxf(hi, c)
		if hi - lo > best_v:
			best_v = hi - lo
			best = d
	print("cloud-motion: day %+d from the world's, cover range over the day %.2f" % [int((best - day0) / 24.0), best_v])

	# Look up at the sky: no keyframes, so the preview holds this view.
	var keys: ClimelapseKeyframes = loader.call("climelapse_keys")
	keys.clear()
	var cam := main.get_viewport().get_camera_3d()
	var keep := cam.global_transform
	# Over the trees, under every deck (a camera above a low deck does not see it).
	var eye := Vector3(keep.origin.x, float(main.get("cloud_ground_y")) + 60.0, keep.origin.z)
	keys.set_key(best + 8.0, Transform3D(Basis.from_euler(Vector3(deg_to_rad(28.0), deg_to_rad(20.0), 0.0)), eye), 75.0)

	# 1. The clouds are in the preview.
	for on in [true, false]:
		loader.call("start_climelapse_preview", _opts(best + 12.0, 1.0, 1.0, on), NAN, true)
		await _frames(tree, 40)
		var g := await _grab(main, "noon_%s" % ("clouds" if on else "none"))
		if on:
			prev_clouds = g
		else:
			var dd := _diff(prev_clouds, g)
			_ok(dd > 0.01, "the preview's sky holds the clouds: %.4f from the clear sky" % dd)
		loader.call("stop_climelapse_preview")
		await _frames(tree, 6)

	# 2. Time-lapse: Max (2 h a second) and the slow end (10 min a second).
	var fast := await _play(main, loader, best + 8.0, 2.0, "max")
	var slow := await _play(main, loader, best + 10.0, 1.0 / 6.0, "slow")
	for r in [["max", fast], ["slow", slow]]:
		var rr: Dictionary = r[1]
		if rr.is_empty():
			continue
		_ok(float(rr["drift_m"]) > 50.0, "%s: the low clouds drift in the preview (%.0f m)" % [r[0], float(rr["drift_m"])])
		_ok(float(rr["jump_h"]) < 60.0, "%s: no height jump (largest %.0f m a frame)" % [r[0], float(rr["jump_h"])])
		_ok(float(rr["jump_c"]) < 0.06, "%s: no cover jump (largest %.3f a frame)" % [r[0], float(rr["jump_c"])])
		_ok(float(rr["seen"]) > 0.6 * float(rr["asked"]), "%s: the day's cloudiest hour still shows (%.2f of %.2f)" % [r[0], float(rr["seen"]), float(rr["asked"])])
		var dfs: Array = rr["diffs"]
		_ok(_pct(dfs, 1.0) < 0.02 + 5.0 * _pct(dfs, 0.5), "%s: no pop (max frame change %.4f, median %.4f)" % [r[0], _pct(dfs, 1.0), _pct(dfs, 0.5)])

	# 2b. The game itself at Max, no video: the same rules on the deck on screen.
	main.call("set_absolute_hours", best + 8.0)
	await _frames(tree, 30)
	main.set("time_scale", 2.0)
	var live0: PackedVector2Array = (main.get("_cloud_drift_m") as PackedVector2Array).duplicate()
	var last: PackedVector4Array = (_mat(main).get_shader_parameter("cloud_layers_a") as PackedVector4Array).duplicate()
	var rate_h := 0.0
	var rate_c := 0.0
	var t_last := Time.get_ticks_usec()
	var t_end := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < t_end:
		await tree.process_frame
		var la: PackedVector4Array = _mat(main).get_shader_parameter("cloud_layers_a")
		if la == last:
			continue
		var dt := maxf(float(Time.get_ticks_usec() - t_last) * 1e-6, 0.02)
		t_last = Time.get_ticks_usec()
		for s in 3:
			for q in 3:
				# One layer a frame ago and now: the same slot's height within 100 m.
				if la[s].w > 0.1 and last[q].w > 0.1 and absf(la[s].y - last[q].y) < 100.0:
					rate_h = maxf(rate_h, absf(la[s].y - last[q].y) / dt)
					rate_c = maxf(rate_c, absf(la[s].w - last[q].w) / dt)
		last = la.duplicate()
	main.set("time_scale", 0.0)
	var live1: PackedVector2Array = main.get("_cloud_drift_m")
	var gone := live0[0].distance_to(live1[0])
	print("cloud-motion live at Max, 5 s: low drift %.0f m, a layer climbs at most %.0f m/s and closes %.2f of the sky a second" % [gone, rate_h, rate_c])
	_ok(gone > 50.0, "live: the low clouds drift (%.0f m)" % gone)
	_ok(rate_h < 60.0, "live: no layer climbs faster than its drift hides (%.0f m/s)" % rate_h)
	_ok(rate_c < 2.5, "live: no cover jump (%.2f a second)" % rate_c)

	# 3. A real export: the same clouds, moving.
	var ffmpeg := ClimelapseVideoEncoder.find_ffmpeg()
	if ffmpeg.is_empty():
		print("cloud-motion: no ffmpeg, the export is not tested")
	else:
		for on in [true, false]:
			var o := _opts(best + 12.0, 2.0, 1.0, on)
			o["folder"] = _dir
			o["file_name"] = "export_%s.mp4" % ("clouds" if on else "none")
			_ok(bool(loader.call("start_climelapse_export_with", o)), "export (%s) starts" % o["file_name"])
			var guard := 0
			while bool(loader.call("is_climelapse_exporting")) and guard < 20000:
				await tree.process_frame
				guard += 1
			await _frames(tree, 6)
		var pics := {}
		for spec in [["clouds", 0], ["clouds", 30], ["clouds", 59], ["none", 30]]:
			var png := _dir.path_join("export_%s_%02d.png" % spec)
			OS.execute(ffmpeg, ["-v", "error", "-y", "-i", _dir.path_join("export_%s.mp4" % spec[0]),
				"-vf", "select=eq(n\\,%d)" % int(spec[1]), "-frames:v", "1", png], [])
			var img := Image.load_from_file(png) if FileAccess.file_exists(png) else null
			if img != null:
				pics["%s%d" % spec] = _grey(img)
		_ok(pics.size() == 4, "four frames came back out of the videos")
		if pics.size() == 4:
			_ok(_diff(pics["clouds30"], pics["none30"]) > 0.01, "the exported video holds the clouds: %.4f from the clear one" % _diff(pics["clouds30"], pics["none30"]))
			_ok(_diff(pics["clouds0"], pics["clouds30"]) > 0.004, "they move in it: %.4f over a second of video" % _diff(pics["clouds0"], pics["clouds30"]))

	# Put back.
	keys.clear()
	RenderStylePrefs.set_style(style0)
	main.call("set_absolute_hours", h0)
	main.set("time_scale", ts0)
	await _frames(tree, 4)
	print("cloud-motion: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


var prev_clouds := PackedFloat32Array()
