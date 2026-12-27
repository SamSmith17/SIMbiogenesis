extends RefCounted

## The sea as water on the globe (F-059 slices 1 and 2; sandbox, any world; network):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/globe_ocean_check.gd -Label globe_ocean
## OCEAN_PARTS = state,look,perf picks parts (default all). The globe's clock is
## pinned to 20 March 2026 22:40 UTC (noon over the east Pacific), weather off
## unless said. State: the toggle and its pref, Satellite, a quiet wind failure
## offline, Wind turned on after a quiet fetch. Look: shots 01..13 under
## screenshots\globe_ocean\ with numbers read off the screen (the glint's core
## and width, a limb that is not white, a warm glint on a crescent, shelves). Perf: the globe's
## GPU ms with the sea off and on. It writes nothing into the world;
## ui_prefs.cfg [globe] ocean / aurora / sea_ice are put back.

const T0 := "2026-03-20T22:40:00"

var _fails := 0
var _dir := "user://screenshots/globe_ocean"
var _jd := [0.0]
var _hidden: Array[CanvasItem] = []


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("globe-ocean %s: %s%s" % ["PASS" if cond else "FAIL", what,
		"" if detail.is_empty() else " (%s)" % detail])
	if not cond:
		_fails += 1


func _frames(tree: SceneTree, n: int) -> void:
	for _f in n:
		await tree.process_frame


## Waits until cond is true, at most max_s real seconds. False on time out.
func _until(tree: SceneTree, cond: Callable, max_s: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()):
		if float(Time.get_ticks_msec() - t0) > max_s * 1000.0:
			return false
		await tree.process_frame
	return true


func _image(main: Node) -> Image:
	await RenderingServer.frame_post_draw
	return main.get_viewport().get_texture().get_image()


func _shoot(main: Node, name: String) -> void:
	var img := await _image(main)
	if img != null:
		img.save_png("%s/%s.png" % [_dir, name])


func _jd_of(iso: String) -> float:
	return GlobeMath.jd_from_unix(float(Time.get_unix_time_from_datetime_string(iso)))


func _set_clock(gm: GlobeMode, iso: String, tree: SceneTree) -> void:
	_jd[0] = _jd_of(iso)
	gm.globe.refresh_sun()
	gm._wx_key = ""
	gm._wx_poll = 0.0
	await _frames(tree, 4)


## Every ground tile in view has its own photo (city lights are not waited for).
func _tiles_in(gm: GlobeMode) -> bool:
	var g := gm.globe
	for k in g._selected:
		var own := GlobeMath.ancestor(k, mini(k.x, g._fetcher.max_zoom(g.base_layer)))
		if g._fetcher.get_texture(g.base_layer, own) == null and not g._fetcher.has_failed(g.base_layer, own):
			return false
	return not g._selected.is_empty()


## The longest of the frames until cond is true (at least n of them), in ms.
func _longest_frame(tree: SceneTree, cond: Callable, n: int) -> float:
	var longest := 0.0
	var last := Time.get_ticks_usec()
	var t0 := Time.get_ticks_msec()
	var i := 0
	while (i < n or not bool(cond.call())) and Time.get_ticks_msec() - t0 < 30000:
		await tree.process_frame
		var now := Time.get_ticks_usec()
		longest = maxf(longest, float(now - last) / 1000.0)
		last = now
		i += 1
	return longest


## Looks somewhere and waits for that view's tiles.
func _view(gm: GlobeMode, tree: SceneTree, lat: float, lon: float, range_r: float) -> void:
	gm.globe.look_at_point(lat, lon, range_r)
	await _frames(tree, 20)
	await _until(tree, func() -> bool: return _tiles_in(gm), 25.0)
	await _until(tree, func() -> bool: return not gm.globe.ocean_on() or gm.globe.ocean_settled(), 10.0)
	await _frames(tree, 3)


## Mean linear brightness of a 5 x 5 square on a screen image at a lat / lon,
## and its brightest channel; [-1, -1] when the point is not on screen.
func _sample(main: Node, gm: GlobeMode, img: Image, lat: float, lon: float) -> PackedFloat64Array:
	var local := gm.globe.latlon_to_local(lat, lon)
	if img == null or local == Vector2.INF:
		return PackedFloat64Array([-1.0, -1.0])
	var k := Vector2(img.get_size()) / main.get_viewport().get_visible_rect().size
	var p := (gm.globe.global_position + local) * k
	var sum := 0.0
	var top := 0.0
	var n := 0
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var x := int(p.x) + dx
			var y := int(p.y) + dy
			if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
				var c := img.get_pixel(x, y)
				top = maxf(top, maxf(c.r, maxf(c.g, c.b)))
				var l := c.srgb_to_linear()
				sum += (l.r + l.g + l.b) / 3.0
				n += 1
	if n == 0:
		return PackedFloat64Array([-1.0, -1.0])
	return PackedFloat64Array([sum / float(n), top])


## The mean screen colour (as shown, 0..1) of a 5 x 5 square at a lat / lon;
## alpha 0 when the point is not on screen.
func _rgb(main: Node, gm: GlobeMode, img: Image, lat: float, lon: float) -> Color:
	var local := gm.globe.latlon_to_local(lat, lon)
	if img == null or local == Vector2.INF:
		return Color(0, 0, 0, 0)
	var k := Vector2(img.get_size()) / main.get_viewport().get_visible_rect().size
	var p := (gm.globe.global_position + local) * k
	var sum := Vector3.ZERO
	var n := 0
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var x := int(p.x) + dx
			var y := int(p.y) + dy
			if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
				var c := img.get_pixel(x, y)
				sum += Vector3(c.r, c.g, c.b)
				n += 1
	if n == 0:
		return Color(0, 0, 0, 0)
	return Color(sum.x / float(n), sum.y / float(n), sum.z / float(n), 1.0)


## Screen images with the glint and the sky's reflection at gain 0 and gain 1.
func _pair(main: Node, gm: GlobeMode, tree: SceneTree) -> Array:
	gm.globe.set_ocean_glint_gain(0.0)
	await _frames(tree, 3)
	var off := await _image(main)
	gm.globe.set_ocean_glint_gain(1.0)
	await _frames(tree, 3)
	var on := await _image(main)
	return [off, on]


## The worst screen difference between two images at some points; -1 when
## none of them is on screen.
func _worst(main: Node, gm: GlobeMode, a: Image, b: Image, points: Array) -> float:
	var worst := -1.0
	for p in points:
		var va := _sample(main, gm, a, p[0], p[1])
		var vb := _sample(main, gm, b, p[0], p[1])
		if va[0] >= 0.0 and vb[0] >= 0.0:
			worst = maxf(worst, absf(va[0] - vb[0]))
	return worst


## How many degrees of longitude round the glint are over half its peak.
func _glint_width(main: Node, gm: GlobeMode, imgs: Array, lat: float, lon: float) -> int:
	var d := PackedFloat64Array()
	var peak := 0.0
	for i in range(-40, 41):
		var a := _sample(main, gm, imgs[0], lat, lon + float(i))
		var b := _sample(main, gm, imgs[1], lat, lon + float(i))
		var v := maxf(b[0] - a[0], 0.0) if a[0] >= 0.0 else 0.0
		d.append(v)
		peak = maxf(peak, v)
	var n := 0
	for v in d:
		if peak > 0.002 and v > peak * 0.5:
			n += 1
	return n


func _wind_image(ms: float) -> Image:
	var img := Image.create(360, 180, false, Image.FORMAT_R8)
	var t := roundf(ms / GlobeOcean.WIND_SCALE * 255.0) / 255.0
	img.fill(Color(t, t, t))
	return img


func _pref_now(key: String) -> Variant:
	var cf := ConfigFile.new()
	if cf.load("user://ui_prefs.cfg") != OK or not cf.has_section_key("globe", key):
		return null
	return cf.get_value("globe", key)


func _pref_back(key: String, v: Variant) -> void:
	var cf := ConfigFile.new()
	cf.load("user://ui_prefs.cfg")
	if v == null:
		if cf.has_section_key("globe", key):
			cf.erase_section_key("globe", key)
	else:
		cf.set_value("globe", key, v)
	cf.save("user://ui_prefs.cfg")


func _hide_panels(gm: GlobeMode) -> void:
	for c in gm.get_children():
		var ci := c as CanvasItem
		if ci != null and ci != gm.globe and ci.visible:
			ci.visible = false
			_hidden.append(ci)


func _show_panels() -> void:
	for ci in _hidden:
		if is_instance_valid(ci):
			ci.visible = true
	_hidden.clear()


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var parts := OS.get_environment("OCEAN_PARTS")
	if parts.is_empty():
		parts = "state,look,perf"
	_ok(GlobeOcean.has_data(), "the ocean mask is shipped")
	var keys := ["ocean", "aurora", "sea_ice"]
	var prefs := {}
	for k in keys:
		prefs[k] = _pref_now(k)

	var gm: GlobeMode = main.call("open_globe_mode")
	_ok(gm != null and main.call("globe_mode_open"), "the globe opens")
	if gm == null:
		return {"ok": false}
	var ocean := gm.find_child("OceanToggle", true, false) as CheckBox
	var sat := gm.find_child("SatelliteToggle", true, false) as CheckBox
	var wind := gm.find_child("WindToggle", true, false) as CheckBox
	_ok(ocean != null and sat != null and wind != null, "the Weather row has an Ocean check")
	if ocean == null or sat == null or wind == null:
		return {"ok": false}
	ocean.button_pressed = true
	await _frames(tree, 3)
	await _until(tree, func() -> bool: return gm.globe.ocean_ready(), 30.0)
	_ok(gm.globe.ocean_ready(), "the mask is loaded")

	var old_provider := gm.globe.time_provider
	gm.globe.time_provider = func() -> float: return _jd[0]
	for n in ["CloudsToggle", "RainToggle", "SatelliteToggle", "WindToggle", "AuroraToggle"]:
		var cb := gm.find_child(n, true, false) as CheckBox
		if cb != null:
			cb.button_pressed = false
	gm._set_play(0.0)
	gm._set_colour(GlobeMode.COLOUR_NONE)
	await _set_clock(gm, T0, tree)

	# The mask read again on a settled view, against the same view without it.
	await _view(gm, tree, 0.0, -160.0, 2.8)
	gm.globe.set_ocean(false)
	GlobeOcean._tex = null
	await _frames(tree, 30)
	var base := await _longest_frame(tree, func() -> bool: return true, 60)
	gm.globe.set_ocean(true)
	var load_ms := await _longest_frame(tree, func() -> bool: return gm.globe.ocean_ready(), 60)
	print("globe-ocean: longest frame %.1f ms while the mask loads, %.1f ms without" % [load_ms, base])

	if parts.contains("state"):
		await _state(main, gm, tree, ocean, sat, wind)
	if parts.contains("look"):
		_hide_panels(gm)
		await _look(main, gm, tree, sat)
		_show_panels()
	if parts.contains("perf"):
		await _perf(gm, tree)

	# -- put it all back -----------------------------------------------------
	for k in keys:
		_pref_back(k, prefs[k])
	gm.globe.time_provider = old_provider
	return {"ok": _fails == 0}


func _state(main: Node, gm: GlobeMode, tree: SceneTree, ocean: CheckBox, sat: CheckBox, wind: CheckBox) -> void:
	_ok(ocean.tooltip_text.contains("NOAA GFS") and ocean.tooltip_text.contains("7 m/s"),
		"its tooltip names the wind and the 7 m/s fallback")
	var bar := gm.find_child("LayerBar", true, false) as Control
	_ok(bar != null and bar.get_global_rect().end.x <= main.get_viewport().get_visible_rect().size.x + 0.5,
		"the layer bar fits the window", "" if bar == null else "%.0f px" % bar.get_global_rect().end.x)
	_ok(gm.globe.ocean_on() and gm.globe.ocean_shader_on(), "Ocean on: the ground's shader has has_ocean")
	ocean.button_pressed = false
	await _frames(tree, 4)
	_ok(_pref_now("ocean") == false and not gm.globe.ocean_shader_on(),
		"toggled off: ui_prefs.cfg [globe] ocean is false and no water is drawn")
	ocean.button_pressed = true
	await _frames(tree, 4)
	_ok(_pref_now("ocean") == true and gm.globe.ocean_shader_on(), "toggled on: the pref is true and the water is back")
	sat.button_pressed = true
	await _until(tree, func() -> bool: return not gm.globe.ocean_shader_on(), 3.0)
	_ok(not gm.globe.ocean_shader_on() and not gm.globe.ocean_on(), "Satellite on: no water")
	sat.button_pressed = false
	await _until(tree, func() -> bool: return gm.globe.ocean_shader_on(), 3.0)
	_ok(gm.globe.ocean_shader_on(), "Satellite off again: the water is back")

	# A quiet fetch that fails says nothing. A GFS hour nothing else asks for.
	await _until(tree, func() -> bool: return not gm._weather._busy, 90.0)
	gm._ocean_wind_at = -1.0
	gm._ocean_wind_fail_at = -1.0
	gm._weather.forget("wind")
	GlobeTileFetcher.offline_for_test = true
	await _set_clock(gm, "2021-07-13T09:00:00", tree)
	await _until(tree, func() -> bool: return gm._ocean_wind_fail_at >= 0.0, 5.0)
	GlobeTileFetcher.offline_for_test = false
	await _frames(tree, 4)
	var data := gm.find_child("DataTimes", true, false) as Label
	_ok(gm._ocean_wind_fail_at >= 0.0 and str(gm._wx_text.wind).is_empty()
		and not data.text.contains("Wind unavailable"),
		"offline: the quiet fetch fails without a Wind text", "text '%s'" % str(gm._wx_text.wind))

	# Wind asked for after a quiet fetch of the same run draws its lines.
	gm._ocean_wind_at = -1.0
	gm._ocean_wind_fail_at = -1.0
	gm._wind_quiet = {}
	gm._weather.forget("wind")
	await _set_clock(gm, T0, tree)
	await _until(tree, func() -> bool: return not gm._wind_quiet.is_empty(), 90.0)
	_ok(not gm._wind_quiet.is_empty() and gm.globe.ocean_has_wind() and str(gm._wx_text.wind).is_empty()
		and gm.wind_line_segments() == 0, "a quiet fetch gives the sea its wind: no lines, no Wind text")
	wind.button_pressed = true
	await _until(tree, func() -> bool: return gm.wind_line_segments() > 0, 90.0)
	_ok(gm.wind_line_segments() > 0 and str(gm._wx_text.wind).begins_with("Wind"),
		"Wind turned on after it: lines and the Wind text", "%d segments" % gm.wind_line_segments())
	wind.button_pressed = false
	await _frames(tree, 6)


func _look(main: Node, gm: GlobeMode, tree: SceneTree, sat: CheckBox) -> void:
	await _set_clock(gm, T0, tree)
	var sub := GlobeMath.subsolar_point(_jd[0])
	var la: float = sub[0]
	var lo: float = sub[1]
	gm.globe.set_ocean_wind(null)

	await _view(gm, tree, la, lo, 2.8)
	var img := await _image(main)
	var a := _sample(main, gm, img, la, lo)
	var b := _sample(main, gm, img, la, lo + 30.0)
	_ok(a[0] > b[0] and b[0] >= 0.0, "01: brighter over the subsolar point than 30 degrees away",
		"%.4f vs %.4f" % [a[0], b[0]])
	# Slice 1's grey disc read 0.137 here.
	# Now a soft peak: about 0.63 at 7 m/s, 0.46 at 15 m/s, never a white ball.
	_ok(a[0] > 0.30 and a[0] < 0.85, "01: the glint has a clear, soft peak", "mean linear %.3f" % a[0])
	# Open sea 60 to 70 degrees from the middle of the disc: blue, not white.
	var white := 0
	var rims := 0
	var rim_txt := ""
	for pt in [[-50.0, lo + 60.0], [-50.0, lo - 55.0], [-60.0, lo]]:
		var c := _rgb(main, gm, img, pt[0], pt[1])
		if c.a > 0.0:
			rims += 1
			rim_txt += " (%d %d %d)" % [roundi(c.r * 255.0), roundi(c.g * 255.0), roundi(c.b * 255.0)]
			if maxf(c.r, maxf(c.g, c.b)) > 0.97 or c.r >= c.b:
				white += 1
	_ok(rims == 3 and white == 0, "01: the sea toward the limb is blue, not white", rim_txt.strip_edges())
	await _shoot(main, "01_pacific_noon")

	var widths := []
	for pr in [[2.0, "02_calm"], [15.0, "03_windy"]]:
		gm.globe.set_ocean_wind(_wind_image(pr[0]))
		await _until(tree, func() -> bool: return gm.globe.ocean_settled(), 10.0)
		var imgs := await _pair(main, gm, tree)
		widths.append(_glint_width(main, gm, imgs, la, lo))
		await _shoot(main, pr[1])
	_ok(int(widths[0]) > 0 and float(widths[1]) >= 1.8 * float(widths[0]),
		"02 / 03: the glint is >= 1.8 x wider at 15 m/s than at 2 m/s", "%s degrees" % str(widths))
	gm.globe.set_ocean_wind(null)

	await _view(gm, tree, la, lo + 90.0, 2.8)
	await _shoot(main, "04_terminator")

	# A crescent: the Sun low behind the sea, its glint warm, not white or blue.
	await _view(gm, tree, la, lo + 140.0, 2.8)
	img = await _image(main)
	var warm := 0
	var warm_txt := ""
	for pt in [[la - 1.0, lo + 76.0], [la - 3.0, lo + 76.0], [la - 2.0, lo + 74.0]]:
		var c := _rgb(main, gm, img, pt[0], pt[1])
		if c.a > 0.0:
			warm_txt += " (%d %d %d)" % [roundi(c.r * 255.0), roundi(c.g * 255.0), roundi(c.b * 255.0)]
			if c.r > c.b + 0.04 and c.r > 0.35:
				warm += 1
	_ok(warm >= 1, "04b: the glint under a low Sun is warm", warm_txt.strip_edges())
	await _shoot(main, "04b_crescent")

	await _view(gm, tree, la, lo + 75.0, 2.8)
	img = await _image(main)
	var black := 0
	var seen := 0
	for yi in range(-12, 13):
		for xi in range(-20, 21):
			# Only the day side: the night side is nearly black by design.
			var s := _sample(main, gm, img, float(yi) * 5.0, lo + 30.0 + float(xi) * 3.0)
			if s[0] >= 0.0:
				seen += 1
				if s[1] < 0.01:
					black += 1
	_ok(seen > 100 and black == 0, "05: no NaN or black pixels toward the limb", "%d black of %d" % [black, seen])
	await _shoot(main, "05_limb")

	await _view(gm, tree, -20.0, -10.0, 2.8)
	var night := await _pair(main, gm, tree)
	var d := _worst(main, gm, night[0], night[1], [[-20.0, -10.0], [-30.0, -20.0], [-10.0, 0.0], [-35.0, -10.0]])
	_ok(d >= 0.0 and d < 0.01, "06: the night side has no glint", "%.4f" % d)
	await _shoot(main, "06_night")

	await _view(gm, tree, 72.0, -170.0, 1.0)
	await _shoot(main, "07_ice_edge")

	await _view(gm, tree, -81.0, -175.0, 1.0)
	var with_sea := await _image(main)
	gm.globe.set_ocean(false)
	await _frames(tree, 4)
	var without := await _image(main)
	gm.globe.set_ocean(true)
	await _until(tree, func() -> bool: return gm.globe.ocean_settled(), 10.0)
	d = _worst(main, gm, with_sea, without, [[-81.0, -175.0], [-81.0, -170.0], [-80.5, -178.0]])
	_ok(d >= 0.0 and d < 0.02, "08: the Ross ice shelf is the same with the sea on and off", "%.4f" % d)
	await _shoot(main, "08_antarctica")

	for place in [["09_coast", 52.5, 4.5, "2026-03-20T12:00:00"], ["10_islands", 20.5, -156.5, T0]]:
		await _set_clock(gm, place[3], tree)
		for r in [0.35, 0.2, 0.1]:
			await _view(gm, tree, place[1], place[2], r)
			await _shoot(main, "%s_%d" % [place[0], int(round(float(r) * 100.0))])

	# Shelves: the Patagonian shelf at its noon is lighter than the deep sea
	# beside it, and the deep sea is not black.
	await _set_clock(gm, "2026-03-20T16:00:00", tree)
	await _view(gm, tree, -45.0, -58.0, 1.2)
	img = await _image(main)
	var shelf := _sample(main, gm, img, -45.0, -64.0)
	var deep := _sample(main, gm, img, -45.0, -50.0)
	_ok(shelf[0] > deep[0] * 1.15 and deep[1] > 0.2, "13: shelves are lighter than the deep sea, which is not black",
		"shelf %.4f, deep %.4f (brightest channel %.2f)" % [shelf[0], deep[0], deep[1]])
	await _shoot(main, "13_shelf")

	gm._set_colour(GlobeMode.COLOUR_TEMP)
	await _set_clock(gm, T0, tree)
	await _until(tree, func() -> bool: return gm._temp_tex != null, 90.0)
	await _view(gm, tree, la, lo, 2.8)
	var temp := await _pair(main, gm, tree)
	d = _worst(main, gm, temp[0], temp[1], [[la, lo], [la + 10.0, lo], [la, lo - 10.0]])
	_ok(gm._temp_tex != null and d >= 0.0 and d < 0.02, "11: a data layer covers the glint", "%.4f" % d)
	await _shoot(main, "11_temperature")
	gm._set_colour(GlobeMode.COLOUR_NONE)

	sat.button_pressed = true
	await _view(gm, tree, la, lo, 2.8)
	_ok(not gm.globe.ocean_shader_on(), "12: Satellite draws no water")
	await _shoot(main, "12_satellite")
	sat.button_pressed = false
	await _frames(tree, 6)


func _perf(gm: GlobeMode, tree: SceneTree) -> void:
	await _set_clock(gm, T0, tree)
	var sub := GlobeMath.subsolar_point(_jd[0])
	var rid := gm.globe._vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for r in [2.8, 0.5]:
		var med := []
		for on in [false, true]:
			gm.globe.set_ocean(on)
			await _view(gm, tree, sub[0], sub[1], r)
			await _frames(tree, 30)
			var gpu := PackedFloat64Array()
			for _f in 90:
				await tree.process_frame
				gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
			gpu.sort()
			med.append(gpu[gpu.size() / 2])
		print("globe-ocean: perf range %.1f, globe GPU median %.2f ms off, %.2f ms on (%+.2f)"
			% [r, med[0], med[1], float(med[1]) - float(med[0])])
	RenderingServer.viewport_set_measure_render_time(rid, false)
	gm.globe.set_ocean(gm.ocean_active())
