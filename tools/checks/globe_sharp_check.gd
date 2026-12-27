extends RefCounted

## The globe's 2026-12 pass (sandbox, any world; network):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/globe_sharp_check.gd -Label globe_sharp
## SHARP_PARTS = sat,rain,lights,solar,snow,perf picks parts (default all).
## Satellite days with their orbit gaps filled, rain and clouds and city lights
## coming down through the heights where they used to turn into blocks, the
## solar zones round the Arctic, and the snow through a year and between two
## winters. Shots under screenshots\globe_sharp\. ui_prefs.cfg is put back.

var _fails := 0
var _dir := "user://screenshots/globe_sharp"
var _jd := [0.0]
var _hidden: Array[CanvasItem] = []


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("globe-sharp %s: %s%s" % ["PASS" if cond else "FAIL", what,
		"" if detail.is_empty() else " (%s)" % detail])
	if not cond:
		_fails += 1


func _frames(tree: SceneTree, n: int) -> void:
	for _f in n:
		await tree.process_frame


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


func _tiles_in(gm: GlobeMode) -> bool:
	var g := gm.globe
	for k in g._selected:
		var own := GlobeMath.ancestor(k, mini(k.x, g._fetcher.max_zoom(g.base_layer)))
		if g._fetcher.get_texture(g.base_layer, own) == null and not g._fetcher.has_failed(g.base_layer, own):
			return false
	return not g._selected.is_empty()


func _view(gm: GlobeMode, tree: SceneTree, lat: float, lon: float, range_r: float) -> void:
	gm.globe.look_at_point(lat, lon, range_r)
	await _frames(tree, 20)
	await _until(tree, func() -> bool: return _tiles_in(gm), 25.0)
	await _until(tree, func() -> bool: return not gm.globe.ocean_on() or gm.globe.ocean_settled(), 10.0)
	await _frames(tree, 3)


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


func _cb(gm: GlobeMode, n: String, on: bool) -> void:
	var c := gm.find_child(n, true, false) as CheckBox
	if c != null:
		c.button_pressed = on


func _lights_in(gm: GlobeMode, tree: SceneTree) -> void:
	await _until(tree, func() -> bool:
		return gm.globe.cam_range >= GlobeView.NEAR_LIGHTS_DIST or gm.globe._near_have >= 20, 15.0)
	await _frames(tree, 40)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var parts := OS.get_environment("SHARP_PARTS")
	if parts.is_empty():
		parts = "sat,rain,lights,solar,snow,perf"
	var keys := ["ocean", "aurora", "sea_ice", "snow", "color_by", "colour"]
	var prefs := {}
	for k in keys:
		prefs[k] = _pref_now(k)
	var gm: GlobeMode = main.call("open_globe_mode")
	if gm == null:
		return {"ok": false}
	await _until(tree, func() -> bool: return gm.globe.ocean_ready(), 30.0)
	gm.globe.time_provider = func() -> float: return _jd[0]
	for n in ["CloudsToggle", "RainToggle", "SatelliteToggle", "WindToggle", "AuroraToggle"]:
		_cb(gm, n, false)
	for n in ["OceanToggle", "SeaIceToggle", "SnowToggle"]:
		_cb(gm, n, true)
	gm._set_play(0.0)
	gm._set_colour(GlobeMode.COLOUR_NONE)
	_ok(gm.find_child("SnowToggle", true, false) != null, "the Weather row has a Snow check")
	await _set_clock(gm, "2026-06-21T12:00:00", tree)
	for p: String in ["snow", "solar", "lights", "sat", "rain", "look", "sky", "perf"]:
		if parts.split(",").has(p):
			if p != "perf":
				_hide_panels(gm)
			var t0 := Time.get_ticks_msec()
			await call("_" + p, main, gm, tree)
			print("globe-sharp: %s took %.0f s" % [p, float(Time.get_ticks_msec() - t0) / 1000.0])
	for k in keys:
		_pref_back(k, prefs[k])
	return {"ok": _fails == 0}


func _snow(main: Node, gm: GlobeMode, tree: SceneTree) -> void:
	# Noon over Siberia, then North America.
	for t in [["2012-01-16", "jan"], ["2012-04-16", "apr"], ["2012-07-16", "jul"], ["2012-10-16", "oct"]]:
		await _set_clock(gm, t[0] + "T06:00:00", tree)
		await _view(gm, tree, 62.0, 80.0, 2.4)
		await _shoot(main, "snow_%s" % t[1])
		if t[1] == "apr" or t[1] == "jul":
			var c := _rgb(main, gm, await _image(main), 67.0, 110.0)
			var white := minf(c.r, minf(c.g, c.b))
			_ok(white > 0.55 if t[1] == "apr" else white < 0.45, "central Siberia is %s" % ("white in April" if t[1] == "apr" else "bare in July"), str(c))
	for y in ["2010", "2012"]:
		await _set_clock(gm, y + "-02-15T18:30:00", tree)
		await _view(gm, tree, 45.0, -98.0, 1.2)
		await _shoot(main, "snow_usa_%s" % y)
	_ok(gm.globe.snow_on() and gm.globe.snow_key() == "2012-01|2012-02" or gm.globe.snow_key() == "2012-02|2012-03", "the snow is that month's", gm.globe.snow_key())
	await _set_clock(gm, "2012-03-05T10:00:00", tree)
	for r in [[0.35, "a"], [0.12, "b"], [0.04, "c"]]:
		await _view(gm, tree, 61.0, 9.0, r[0])
		await _shoot(main, "snow_norway_%s" % r[1])
	await _set_clock(gm, "2012-06-25T18:00:00", tree)
	await _view(gm, tree, 80.0, -60.0, 1.6)
	await _shoot(main, "snow_pole_june")
	_cb(gm, "SatelliteToggle", true)
	await _until(tree, func() -> bool: return not gm.globe.snow_on(), 4.0)
	_ok(not gm.globe.snow_on(), "Satellite on: no snow layer")
	_cb(gm, "SatelliteToggle", false)
	await _until(tree, func() -> bool: return gm.globe.snow_on(), 4.0)
	_ok(gm.globe.snow_on(), "Satellite off: the snow is back")


func _solar(main: Node, gm: GlobeMode, tree: SceneTree) -> void:
	await _set_clock(gm, "2026-06-21T07:00:00", tree)
	gm._set_colour(GlobeMode.COLOUR_ZONES)
	await _frames(tree, 120)
	await _view(gm, tree, 72.0, 95.0, 1.8)
	await _shoot(main, "solar_arctic")
	await _view(gm, tree, 72.0, 100.0, 0.5)
	await _shoot(main, "solar_taymyr")
	gm._set_colour(GlobeMode.COLOUR_NONE)


func _lights(main: Node, gm: GlobeMode, tree: SceneTree) -> void:
	await _set_clock(gm, "2026-01-15T23:30:00", tree)
	var i := 0
	for r in [1.2, 0.8, 0.18, 0.06, 0.04, 0.025, 0.012, 0.005]:
		await _view(gm, tree, 51.45, 6.9, r)
		await _lights_in(gm, tree)
		await _shoot(main, "lights_%d" % i)
		if r == 0.025:
			_ok(gm.globe._near_have >= 20, "the lamps near the ground have their pictures", str(gm.globe._near_have))
		i += 1


func _sat(main: Node, gm: GlobeMode, tree: SceneTree) -> void:
	_cb(gm, "SatelliteToggle", true)
	for t in [["2005-03-20", "2005"], ["2024-06-20", "2024"]]:
		await _set_clock(gm, t[0] + "T12:00:00", tree)
		await _frames(tree, 30)
		await _view(gm, tree, 5.0, 0.0, 2.6)
		await _until(tree, func() -> bool: return _tiles_in(gm), 40.0)
		await _frames(tree, 10)
		var img := await _image(main)
		var black := 0
		var n := 0
		for la in range(-45, 50, 3):
			for lo in range(-50, 51, 2):
				var c := _rgb(main, gm, img, float(la), float(lo))
				if c.a > 0.0:
					n += 1
					black += int(maxf(c.r, maxf(c.g, c.b)) < 0.03)
		_ok(n > 800 and black < n / 100, "%s: no dark gaps between the orbits" % t[1], "%d of %d dark" % [black, n])
		await _shoot(main, "sat_%s" % t[1])
	await _set_clock(gm, "2024-06-20T12:00:00", tree)
	await _view(gm, tree, 78.0, 0.0, 1.8)
	await _until(tree, func() -> bool: return _tiles_in(gm), 20.0)
	await _shoot(main, "sat_pole")
	_cb(gm, "SatelliteToggle", false)
	await _frames(tree, 10)


func _rain(main: Node, gm: GlobeMode, tree: SceneTree) -> void:
	var now := Time.get_unix_time_from_system()
	_jd[0] = GlobeMath.jd_from_unix(now - 6.0 * 3600.0)
	gm.globe.refresh_sun()
	_cb(gm, "RainToggle", true)
	gm._wx_key = ""
	await _until(tree, func() -> bool: return str(gm._wx_text.rain).begins_with("Rain") and not str(gm._wx_text.rain).contains("oading"), 60.0)
	print("globe-sharp: ", gm._wx_text.rain)
	var i := 0
	for r in [2.4, 0.6, 0.2, 0.08, 0.035]:
		await _view(gm, tree, 6.0, 118.0, r)
		await _shoot(main, "rain_%d" % i)
		i += 1
	_cb(gm, "RainToggle", false)
	_jd[0] = GlobeMath.jd_from_unix(now - 2.0 * 3600.0)
	gm.globe.refresh_sun()
	_cb(gm, "CloudsToggle", true)
	gm._wx_key = ""
	await _until(tree, func() -> bool: return str(gm._wx_text.clouds).begins_with("Clouds") and not str(gm._wx_text.clouds).contains("oading"), 60.0)
	print("globe-sharp: ", gm._wx_text.clouds)
	i = 0
	for r in [2.4, 0.3, 0.1]:
		await _view(gm, tree, 20.0, -75.0, r)
		await _shoot(main, "cloud_%d" % i)
		i += 1
	_cb(gm, "CloudsToggle", false)


# The whole look, no network beyond the tiles: noon, both terminators, the
# night side, the limb, a glint in an enclosed sea, the lights' hand-over.
func _look(main: Node, gm: GlobeMode, tree: SceneTree) -> void:
	await _set_clock(gm, "2026-03-20T12:00:00", tree)
	await _view(gm, tree, 10.0, 5.0, 2.8)
	await _shoot(main, "look_noon")
	await _view(gm, tree, 25.0, 80.0, 2.8)
	await _shoot(main, "look_term_land")
	await _view(gm, tree, 20.0, 110.0, 1.0)
	await _shoot(main, "look_dusk_close")
	await _view(gm, tree, 0.0, -150.0, 2.8)
	await _shoot(main, "look_night")
	await _view(gm, tree, -10.0, -95.0, 2.8)
	await _shoot(main, "look_term_sea")
	await _set_clock(gm, "2012-01-16T06:00:00", tree)
	await _view(gm, tree, 62.0, 80.0, 2.4)
	await _shoot(main, "look_snow_jan")
	await _view(gm, tree, 60.0, 95.0, 0.45)
	await _shoot(main, "look_snow_woods")
	await _set_clock(gm, "2012-01-16T18:00:00", tree)
	await _view(gm, tree, 75.0, -40.0, 2.0)
	await _shoot(main, "look_polar_night")
	await _set_clock(gm, "2010-02-15T18:30:00", tree)
	await _view(gm, tree, 45.0, -98.0, 1.2)
	await _shoot(main, "look_gulf")
	await _view(gm, tree, 25.0, -90.0, 0.6)
	await _shoot(main, "look_gulf_close")
	await _set_clock(gm, "2026-06-21T12:00:00", tree)
	gm.globe.look_at_point(30.0, 10.0, 0.15)
	gm.globe.cam_tilt = 62.0
	await _view(gm, tree, 30.0, 10.0, 0.15)
	await _shoot(main, "look_limb")
	gm.globe.cam_tilt = 0.0
	await _set_clock(gm, "2026-01-15T23:30:00", tree)
	for r in [0.9, 0.7, 0.6, 0.45]:
		await _view(gm, tree, 51.45, 6.9, r)
		await _lights_in(gm, tree)
		await _shoot(main, "look_lights_%s" % str(r).replace(".", "_"))


# Clouds as they are now (network): by day, at dusk, at night.
func _sky(main: Node, gm: GlobeMode, tree: SceneTree) -> void:
	var now := Time.get_unix_time_from_system()
	_jd[0] = GlobeMath.jd_from_unix(now - 2.0 * 3600.0)
	gm.globe.refresh_sun()
	_cb(gm, "CloudsToggle", true)
	gm._wx_key = ""
	await _until(tree, func() -> bool: return str(gm._wx_text.clouds).begins_with("Clouds") and not str(gm._wx_text.clouds).contains("oading"), 60.0)
	await _frames(tree, 10)
	var sd := gm.globe.sun_direction()
	var slon := rad_to_deg(atan2(sd.x, sd.z))
	var slat := rad_to_deg(asin(clampf(sd.y, -1.0, 1.0)))
	for v in [["day", 0.0, 2.8], ["day_close", 20.0, 0.5], ["dusk", 80.0, 2.0], ["dusk_close", 88.0, 0.5], ["night", 150.0, 2.8]]:
		await _view(gm, tree, slat + 15.0, wrapf(slon + float(v[1]), -180.0, 180.0), v[2])
		await _shoot(main, "sky_%s" % v[0])
	_cb(gm, "CloudsToggle", false)


func _perf(_main: Node, gm: GlobeMode, tree: SceneTree) -> void:
	var rid := gm.globe._vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for v in [["snow, whole Earth", "2012-01-16T06:00:00", 62.0, 80.0, 2.4], ["snow, close", "2012-01-16T06:00:00", 62.0, 80.0, 0.2],
			["lamps", "2026-01-15T23:30:00", 51.45, 6.9, 0.03]]:
		await _set_clock(gm, v[1], tree)
		await _view(gm, tree, v[2], v[3], v[4])
		await _lights_in(gm, tree)
		var med := []
		for on in [false, true, false, true]:
			if str(v[0]).begins_with("snow"):
				gm.globe.set_snow(on)
			else:
				for m: ShaderMaterial in gm.globe._all_surface_materials():
					m.set_shader_parameter("has_near_lights", on)
			await _frames(tree, 12)
			var gpu := PackedFloat64Array()
			for _f in 60:
				await tree.process_frame
				gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
			gpu.sort()
			med.append(gpu[30])
		print("globe-sharp: perf %s: GPU %.2f / %.2f ms off, %.2f / %.2f ms on" % [v[0], med[0], med[2], med[1], med[3]])
	RenderingServer.viewport_set_measure_render_time(rid, false)
