extends RefCounted

## Sea ice on the globe, end to end (F-050 slice 2b; sandbox, any world):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/sea_ice_check.gd -Label sea_ice
## Opens Globe mode, pins the globe's clock to 15 March and 15 September 2012
## (the hub's +-366-day strip cannot reach 2012) and 15 February 2012, and reads
## NUMBERS: the month pair the textures hold and its weight, the concentration
## read back from the image uploaded to the GPU (GlobeSeaIce.image_sample is the
## shader's twin, line for line), then the screen: the pixels at 80 N, 150 E with
## the layer on and off. Then Satellite (no ice), the toggle's pref round trip,
## the hover words and the attribution line. It writes nothing into the world;
## ui_prefs.cfg [globe] sea_ice is put back as it was. Shots under
## screenshots\sea_ice\ (01_mar2012_n, 02_sep2012_n, 03_sep2012_s).
##
## The shader itself can only be proven windowed: the pixel step is the one
## that fails if the surface shader did not compile or does not draw.

var _fails := 0
var _dir := "user://screenshots/sea_ice"
var _jd := [0.0]


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("sea-ice %s: %s%s" % ["PASS" if cond else "FAIL", what,
		"" if detail.is_empty() else " (%s)" % detail])
	if not cond:
		_fails += 1


func _frames(tree: SceneTree, n: int) -> void:
	for _f in n:
		await tree.process_frame


func _shoot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := main.get_viewport().get_texture().get_image()
	if img != null:
		img.save_png("%s/%s.png" % [_dir, name])


func _jd_of(iso: String) -> float:
	return GlobeMath.jd_from_unix(float(Time.get_unix_time_from_datetime_string(iso)))


## Pins the globe's clock to a UTC time and lets the sun tick run.
func _set_clock(gm: GlobeMode, iso: String, tree: SceneTree) -> void:
	_jd[0] = _jd_of(iso)
	gm.globe.refresh_sun()
	await _frames(tree, 6)


## Mean brightness (0..1) of a small square round a lat / lon on the SCREEN
## (the main window, with the globe's SubViewport drawn into it); -1 off screen.
func _screen_luma(main: Node, gm: GlobeMode, lat: float, lon: float) -> float:
	await RenderingServer.frame_post_draw
	var img := main.get_viewport().get_texture().get_image()
	var local := gm.globe.latlon_to_local(lat, lon)
	if img == null or local == Vector2.INF:
		return -1.0
	var k := Vector2(img.get_size()) / main.get_viewport().get_visible_rect().size
	var p := (gm.globe.global_position + local) * k
	var sum := 0.0
	var n := 0
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			var x := int(p.x) + dx
			var y := int(p.y) + dy
			if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
				var c := img.get_pixel(x, y)
				sum += (c.r + c.g + c.b) / 3.0
				n += 1
	return sum / float(n) if n > 0 else -1.0


## Concentration 0..1 at a point read back from the image the globe uploaded
## for a pole, mixed by the weight the shader has; NAN where it draws nothing.
func _uploaded(gm: GlobeMode, pole: int, lat: float, lon: float) -> float:
	var img := gm.globe.sea_ice_image(pole)
	if img == null:
		return NAN
	return GlobeSeaIce.image_sample(pole, img, 5.0, lat, lon, gm.globe.sea_ice_weight())


## The first latitude going north along a meridian (from `from_lat`) where the
## uploaded ice is at least 15 %; 90 when there is none. NAN cells are skipped.
func _edge_lat(gm: GlobeMode, lon: float, from_lat: float) -> float:
	var lat := from_lat
	while lat <= 89.0:
		var c := _uploaded(gm, 0, lat, lon)
		if not is_nan(c) and c >= GlobeSeaIce.ICE_MIN:
			return lat
		lat += 0.25
	return 90.0


func _pref_now() -> Variant:
	var cf := ConfigFile.new()
	if cf.load("user://ui_prefs.cfg") != OK:
		return null
	# A null default still prints an engine error when the key is absent.
	if not cf.has_section_key("globe", "sea_ice"):
		return null
	return cf.get_value("globe", "sea_ice")


func _attribution_has(gm: GlobeMode, needle: String) -> bool:
	for c in gm.globe.get_children():
		if c is Label and (c as Label).text.contains(needle):
			return true
	return false


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_ok(GlobeSeaIce.has_data(), "the sea-ice data is shipped")
	var gm: GlobeMode = main.call("open_globe_mode")
	await _frames(tree, 20)
	_ok(gm != null and main.call("globe_mode_open"), "the globe opens")
	if gm == null:
		return {"ok": false}
	var pref0: Variant = _pref_now()
	var ice := gm.find_child("SeaIceToggle", true, false) as CheckBox
	var sat := gm.find_child("SatelliteToggle", true, false) as CheckBox
	_ok(ice != null and sat != null, "the Weather row has a Sea ice check beside Satellite")
	if ice == null or sat == null:
		return {"ok": false}
	_ok(ice.tooltip_text.contains("NSIDC") and ice.tooltip_text.contains("1979")
		and ice.tooltip_text.contains("typical month"), "its tooltip names NSIDC, 1979 and the typical month")
	var old_provider := gm.globe.time_provider
	gm.globe.time_provider = func() -> float: return _jd[0]
	sat.button_pressed = false
	ice.button_pressed = true
	await _frames(tree, 4)
	_ok(gm.globe.sea_ice_on(), "Sea ice on, Satellite off: the globe draws the layer")

	# -- March 2012 -----------------------------------------------------------
	# 150 E at noon: 02:00 UTC.
	await _set_clock(gm, "2012-03-15T02:00:00", tree)
	var mar := GlobeSeaIce.month_pair(_jd[0])
	_ok(gm.globe.sea_ice_key() == "2012-02|2012-03", "15 March 2012 holds the Feb | Mar pair", gm.globe.sea_ice_key())
	_ok(absf(gm.globe.sea_ice_weight() - float(mar.w)) < 0.05, "and its weight is 0.95 +- 0.05",
		"%.3f" % gm.globe.sea_ice_weight())
	var ni := gm.globe.sea_ice_image(0)
	_ok(ni != null and ni.get_width() == 3 * 304 and ni.get_height() == 448,
		"the uploaded north image is three 304 x 448 grids")
	var pole_mar := _uploaded(gm, 0, 89.5, 0.0)
	_ok(pole_mar >= 0.9, "from the uploaded image: the north pole is >= 90 % in March", "%.2f" % pole_mar)
	var sib_mar := _uploaded(gm, 0, 76.5, 160.0)
	var edge_mar := _edge_lat(gm, 35.0, 72.0)
	_ok(is_nan(_uploaded(gm, 0, 72.0, -40.0)), "Greenland is empty in the uploaded image (land is masked)")
	gm.globe.look_at_point(80.0, 150.0, 1.35)
	await _frames(tree, 40)
	var luma_on_mar := await _screen_luma(main, gm, 80.0, 150.0)
	await _shoot(main, "01_mar2012_n")
	gm.globe.set_sea_ice(false)
	await _frames(tree, 6)
	_ok(not gm.globe.sea_ice_shader_on(), "the layer off: the shader's has_ice is false")
	var luma_off_mar := await _screen_luma(main, gm, 80.0, 150.0)
	gm.globe.set_sea_ice(true)
	await _frames(tree, 6)
	_ok(luma_on_mar > 0.0 and luma_off_mar > 0.0 and luma_on_mar / maxf(luma_off_mar, 1e-4) > 1.25,
		"the shader draws: 80 N 150 E is > 1.25x brighter with the ice on in March",
		"on %.3f off %.3f" % [luma_on_mar, luma_off_mar])
	var hov_mar := gm.sea_ice_text(89.0, 0.0)
	_ok(hov_mar.begins_with(" · sea ice ") and hov_mar.ends_with("% (Mar 2012)"),
		"the hover over the pole reads the month", hov_mar)

	# -- September 2012 -------------------------------------------------------
	await _set_clock(gm, "2012-09-15T02:00:00", tree)
	_ok(gm.globe.sea_ice_key() == "2012-08|2012-09", "15 September 2012 holds the Aug | Sep pair", gm.globe.sea_ice_key())
	_ok(absf(gm.globe.sea_ice_weight() - float(GlobeSeaIce.month_pair(_jd[0]).w)) < 0.05,
		"and its weight is 0.97 +- 0.05", "%.3f" % gm.globe.sea_ice_weight())
	var sib_sep := _uploaded(gm, 0, 76.5, 160.0)
	_ok(sib_mar - sib_sep >= 0.6, "(76.5 N, 160 E, open East Siberian Sea) holds at least 60 points less ice in September than in March",
		"%.2f -> %.2f" % [sib_mar, sib_sep])
	var edge_sep := _edge_lat(gm, 35.0, 72.0)
	_ok(edge_sep - edge_mar >= 3.0, "the Barents edge along 35 E is >= 3 degrees further north in September",
		"%.2f -> %.2f N" % [edge_mar, edge_sep])
	gm.globe.look_at_point(80.0, 150.0, 1.35)
	await _frames(tree, 40)
	var luma_on_sep := await _screen_luma(main, gm, 80.0, 150.0)
	await _shoot(main, "02_sep2012_n")
	gm.globe.set_sea_ice(false)
	await _frames(tree, 6)
	var luma_off_sep := await _screen_luma(main, gm, 80.0, 150.0)
	gm.globe.set_sea_ice(true)
	await _frames(tree, 6)
	_ok(luma_on_sep > 0.0 and luma_off_sep > 0.0 and absf(luma_on_sep - luma_off_sep) < 0.03,
		"open water at 80 N 150 E is unchanged in September 2012 (< 0.03)",
		"on %.3f off %.3f" % [luma_on_sep, luma_off_sep])
	var wed_sep := _uploaded(gm, 1, -72.0, -40.0)
	gm.globe.look_at_point(-72.0, -40.0, 1.5)
	await _frames(tree, 40)
	await _shoot(main, "03_sep2012_s")
	await _set_clock(gm, "2012-02-15T12:00:00", tree)
	var wed_feb := _uploaded(gm, 1, -72.0, -40.0)
	_ok(wed_sep > wed_feb, "the Weddell Sea holds more ice in September than in February",
		"%.2f vs %.2f" % [wed_sep, wed_feb])

	# -- Satellite, the toggle, the hover, the credit ------------------------
	await _set_clock(gm, "2012-03-15T02:00:00", tree)
	_ok(gm.globe.sea_ice_shader_on() and _attribution_has(gm, "Sea Ice Index"),
		"on: has_ice is true and the credit line names the NSIDC Sea Ice Index")
	sat.button_pressed = true
	await _frames(tree, 90)
	_ok(not gm.globe.sea_ice_shader_on() and not gm.globe.sea_ice_on(),
		"Satellite on clears has_ice (the MODIS day shows the ice)")
	_ok(gm.sea_ice_text(89.0, 0.0).is_empty(), "and the hover has no ice words")
	_ok(not _attribution_has(gm, "Sea Ice Index"), "and the credit line drops it")
	sat.button_pressed = false
	await _frames(tree, 90)
	_ok(gm.globe.sea_ice_shader_on(), "Satellite off again: the ice is back")
	ice.button_pressed = false
	await _frames(tree, 4)
	_ok(_pref_now() == false and not gm.globe.sea_ice_shader_on() and gm.sea_ice_text(89.0, 0.0).is_empty(),
		"toggled off: ui_prefs.cfg [globe] sea_ice is false, no ice drawn, no ice words")
	ice.button_pressed = true
	await _frames(tree, 4)
	_ok(_pref_now() == true and gm.globe.sea_ice_shader_on(),
		"toggled on: the pref is true and the ice is drawn")
	_ok(gm.sea_ice_text(50.0, -30.0).is_empty() and gm.sea_ice_text(72.0, -40.0).is_empty(),
		"open water and Greenland carry no ice words")

	# -- put it all back -----------------------------------------------------
	var cf := ConfigFile.new()
	cf.load("user://ui_prefs.cfg")
	if pref0 == null:
		if cf.has_section_key("globe", "sea_ice"):
			cf.erase_section_key("globe", "sea_ice")
	else:
		cf.set_value("globe", "sea_ice", pref0)
	cf.save("user://ui_prefs.cfg")
	gm.globe.time_provider = old_provider
	return {"ok": _fails == 0}
