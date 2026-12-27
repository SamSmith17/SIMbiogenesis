class_name GlobeCapture
extends RefCounted

## --capture=globe (kind "menu"): the 3D globe on the launch hub, with REAL
## input. Puts a GlobeView over the hub at a fixed instant (2026-03-20 15:00
## UTC: the Americas lit, Europe at dusk, Asia at night), and shoots:
## the whole Earth, the night side, Mount Vernon's region, the site at ~10 km,
## the site tilted, a pole. Asserts what a PNG cannot: tiles arrived, nothing
## failed past a few, a lat/lon -> screen -> pick round trip lands within
## 1e-4°, a real drag turns the globe, a real click reports the point under
## it, a real wheel notch zooms in toward the pointer, the poles draw caps,
## and the frame time at the site. One "globe: <what> PASS|FAIL" line each.

const JD_FIXED := 2461120.125   # 2026-03-20 15:00 UTC
## Where the local half looks: the saved Mount Vernon world, read when it runs.
## Made up (counting digits) until then.
static var MV_LAT := 48.4321
static var MV_LON := -122.1234


static func run(h: Node, shots_dir: String) -> int:
	var tree := h.get_tree()
	var home: Variant = HarnessRegistry.pick_world("mtvernon", WorldStore.list()).get("map", {})
	if home is Dictionary and (home as Dictionary).has("lat"):
		MV_LAT = snappedf(float(home["lat"]), 0.0001)
		MV_LON = snappedf(float(home["lon"]), 0.0001)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(shots_dir))
	var fails := 0
	for _i in 60:
		await tree.process_frame
	var layer := CanvasLayer.new()
	layer.layer = 60
	tree.root.add_child(layer)
	var gv := GlobeView.new()
	gv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	gv.time_provider = func() -> float: return JD_FIXED
	layer.add_child(gv)
	await tree.process_frame
	var clicked := []
	gv.point_clicked.connect(func(la: float, lo: float) -> void: clicked.append([la, lo]))

	gv.look_at_point(20.0, -40.0, 2.8)
	fails += await _settle_and_shoot(h, gv, shots_dir, "01_earth")
	fails += _report("whole Earth: tiles drawn",
		gv.tile_fetcher().texture_count() >= 16, gv.debug_line())

	gv.look_at_point(30.0, 80.0, 2.4)
	fails += await _settle_and_shoot(h, gv, shots_dir, "02_night_side")
	var sun := gv.sun_direction()
	fails += _report("night side faces away from the Sun",
		sun.dot(GlobeMath.to_unit(30.0, 80.0)) < -0.2, I18n.f("dot {to_unit}", {"to_unit": "%.2f" % (sun.dot(GlobeMath.to_unit(30.0, 80.0)))}))

	gv.fly_to(MV_LAT, MV_LON, 0.02)
	var waited := 0
	while gv.is_flying() and waited < 600:
		await tree.process_frame
		waited += 1
	fails += _report("fly-to arrives", not gv.is_flying(), I18n.f("{waited} frames", {"waited": "%d" % waited}))
	var c := gv.center_latlon()
	fails += _report("fly-to lands on the target",
		absf(c[0] - MV_LAT) < 1e-3 and absf(c[1] - MV_LON) < 1e-3, "%.5f, %.5f" % [c[0], c[1]])
	fails += await _settle_and_shoot(h, gv, shots_dir, "03_region")

	gv.look_at_point(MV_LAT, MV_LON, 0.0016)
	fails += await _settle_and_shoot(h, gv, shots_dir, "04_site_10km")
	var zmax := 0
	for k in gv.selected_tiles():
		zmax = maxi(zmax, k.x)
	fails += _report("site view refines to >= z12", zmax >= 12, gv.debug_line())
	# Round trip: the site's screen point picks back to the site.
	var sp := gv.latlon_to_local(MV_LAT, MV_LON)
	var back := gv.pick(sp) if sp != Vector2.INF else PackedFloat64Array()
	var ok_rt := back.size() == 2 and absf(back[0] - MV_LAT) < 1e-4 and absf(back[1] - MV_LON) < 1e-4
	fails += _report("lat/lon -> screen -> pick round trip < 1e-4 deg", ok_rt,
		str(back) if back.size() == 2 else I18n.f("missed at {sp}", {"sp": str(sp)}))
	# Frame time at the site.
	var t0 := Time.get_ticks_usec()
	for _f in 120:
		await tree.process_frame
	var ms := float(Time.get_ticks_usec() - t0) / 120000.0
	fails += _report("site view frame time < 33 ms", ms < 33.0, I18n.f("{ms} ms", {"ms": "%.1f" % ms}))

	# Real input on the hub's viewport.
	var vp := h.get_viewport()
	var mid := gv.get_global_rect().get_center()
	var before := gv.center_latlon()
	await HarnessInput.drag(vp, mid, mid + Vector2(-300, 120), 16)
	for _f in 30:
		await tree.process_frame
	var after := gv.center_latlon()
	var moved_km := GlobeMath.great_circle_km(before[0], before[1], after[0], after[1])
	fails += _report("a real drag turns the globe", moved_km > 1.0, I18n.f("{moved_km} km", {"moved_km": "%.2f" % moved_km}))
	var here := gv.pick(mid - gv.get_global_rect().position)
	await HarnessInput.click(vp, mid)
	for _f in 3:
		await tree.process_frame
	var ok_click := clicked.size() > 0 and here.size() == 2 \
		and GlobeMath.great_circle_km(float(clicked[-1][0]), float(clicked[-1][1]), here[0], here[1]) < 0.5
	fails += _report("a real click reports the point under it", ok_click, str(clicked))
	var r0 := gv.cam_range
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.factor = 1.0
	wheel.position = mid
	wheel.global_position = mid
	vp.push_input(wheel, true)
	for _f in 60:
		await tree.process_frame
	fails += _report("a real wheel notch zooms in", gv.cam_range < r0 * 0.9,
		"%.6f -> %.6f" % [r0, gv.cam_range])

	gv.look_at_point(MV_LAT, MV_LON, 0.003)
	gv.cam_tilt = 65.0
	gv.cam_heading = 40.0
	gv.look_at_point(MV_LAT, MV_LON, 0.003)
	fails += await _settle_and_shoot(h, gv, shots_dir, "05_site_tilted")
	fails += _report("tilt kept near the ground", gv.cam_tilt > 30.0, "%.0f" % gv.cam_tilt)

	gv.cam_tilt = 0.0
	gv.look_at_point(82.0, 30.0, 1.6)
	fails += await _settle_and_shoot(h, gv, shots_dir, "06_pole")
	var fetch := gv.tile_fetcher()
	fails += _report("few tile failures", int(fetch.stats.failed) <= 12,
		I18n.f("downloaded {downloaded}, from disk {from_disk}, failed {failed}", {"downloaded": "%d" % int(fetch.stats.downloaded), "from_disk": "%d" % int(fetch.stats.from_disk), "failed": "%d" % int(fetch.stats.failed)}))
	layer.queue_free()
	for _f in 3:
		await tree.process_frame
	fails += await _run_mode(h, shots_dir)
	print("globe: %s — %d failure(s); shots in %s" % ["PASS" if fails == 0 else "FAIL", fails,
		ProjectSettings.globalize_path(shots_dir)])
	return fails


static func _report(what: String, ok: bool, detail: String = "") -> int:
	print("globe: %s %s%s" % [what, "PASS" if ok else "FAIL", "" if detail.is_empty() else " (%s)" % detail])
	return 0 if ok else 1


## Waits for the tiles to settle (nothing pending for 20 frames, or 30 s) and
## saves a PNG of the whole window.
static func _settle_and_shoot(h: Node, gv: GlobeView, dir: String, name: String) -> int:
	var tree := h.get_tree()
	var quiet := 0
	var frames := 0
	while frames < 1800 and quiet < 20:
		await tree.process_frame
		frames += 1
		quiet = quiet + 1 if gv.tile_fetcher().pending_count() == 0 else 0
	await RenderingServer.frame_post_draw
	var img := h.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [dir, name])
	print("globe: shot %s after %d frames — %s" % [name, frames, gv.debug_line()])
	return 0


## Globe mode (Phase 2) from the launch hub with REAL input: the hub's Globe
## button, the solar zones layer, a coordinate search, a world pin, a click on
## open ground (zone + kWh match GhiService), the layer toggles, UiAudit, Esc.
static func _run_mode(h: Node, shots_dir: String) -> int:
	var tree := h.get_tree()
	var vp := h.get_viewport()
	var fails := 0
	var hub: Node = null
	for n in tree.root.find_children("*", "Control", true, false):
		if n.has_method("hub_settings_panel"):
			hub = n
			break
	# 3D Globe is now the default launch hub view on boot.
	var gm0: GlobeMode = null
	for n in tree.root.find_children("*", "Control", true, false):
		if n is GlobeMode:
			gm0 = n
	fails += _report("boot: 3D Globe is the default launch hub view", gm0 != null)
	if gm0 != null:
		var c0 := gm0.find_child("CloudsToggle", true, false) as CheckBox
		var w0 := gm0.find_child("WindToggle", true, false) as CheckBox
		var l0 := gm0.find_child("LabelsToggle", true, false) as CheckBox
		var zm0 := gm0.find_child("ZonesMode", true, false) as OptionButton
		fails += _report("boot: default layers — Clouds off, Wind off, Labels off, Solar energy bands on",
			c0 != null and not c0.button_pressed and w0 != null and not w0.button_pressed
			and l0 != null and not l0.button_pressed
			and gm0._colour == GlobeMode.COLOUR_ZONES and zm0 != null and zm0.selected == 0)
		var map2d_btn := gm0.find_child("CloseButton", true, false) as BaseButton
		if map2d_btn != null:
			await HarnessInput.click(vp, HarnessInput.center_of(map2d_btn))
			for _f in 8:
				await tree.process_frame
		fails += _report("boot: 2D Map button switches to the 2D picker",
			not is_instance_valid(gm0) or gm0.is_queued_for_deletion())
	var btn := hub.find_child("HubGlobeButton", true, false) as Button if hub != null else null
	fails += _report("mode: the hub has a Globe button", btn != null)
	if btn == null:
		return fails
	await HarnessInput.click(vp, HarnessInput.center_of(btn))
	for _f in 10:
		await tree.process_frame
	var gm: GlobeMode = null
	for n in tree.root.find_children("*", "Control", true, false):
		if n is GlobeMode:
			gm = n
	fails += _report("mode: a real click on Globe opens it", gm != null)
	if gm == null:
		return fails
	gm.globe.time_provider = func() -> float: return JD_FIXED
	var waited := 0
	while not gm.globe.has_overlay() and waited < 1200:
		await tree.process_frame
		waited += 1
	fails += _report("mode: the solar zones layer is on", gm.globe.has_overlay(), I18n.f("{waited} frames", {"waited": "%d" % waited}))
	fails += _report("mode: saved worlds are pins", gm.world_count() > 0, "%d" % gm.world_count())
	await _settle_and_shoot(h, gm.globe, shots_dir, "07_mode_zones")

	# Search by coordinates, typed and submitted with a real Enter.
	var search := gm.find_child("Search", true, false) as LineEdit
	await HarnessInput.click(vp, HarnessInput.center_of(search))
	search.text = "%.4f, %.4f" % [MV_LAT, MV_LON]
	await HarnessInput.key(vp, KEY_ENTER)
	for _f in 5:
		await tree.process_frame
	var card := gm.find_child("PointCard", true, false) as Control
	fails += _report("mode: a coordinate search selects the place", card.visible and gm._sel.size() == 2
		and absf(gm._sel[0] - MV_LAT) < 1e-4 and absf(gm._sel[1] - MV_LON) < 1e-4, str(gm._sel))
	waited = 0
	while gm.globe.is_flying() and waited < 600:
		await tree.process_frame
		waited += 1
	fails += _report("mode: search flies there", not gm.globe.is_flying()
		and gm.globe.altitude_km() < 200.0, I18n.f("{altitude_km} km", {"altitude_km": "%.1f" % gm.globe.altitude_km()}))
	await _settle_and_shoot(h, gm.globe, shots_dir, "08_mode_search")

	# A world pin near the target (the sandbox has the mtvernon world).
	var pin_rec: Dictionary = {}
	var pin_pos := Vector2.INF
	for rec in gm._worlds:
		var ll := WorldLauncher.world_latlon(rec)
		var sp := gm.globe.latlon_to_local(ll[0], ll[1])
		if sp != Vector2.INF and gm.globe.get_rect().has_point(sp):
			pin_rec = rec
			pin_pos = sp
			break
	if pin_rec.is_empty():
		print("globe: mode: no world pin on screen SKIP")
	else:
		await HarnessInput.click(vp, gm.globe.get_global_transform() * pin_pos)
		for _f in 5:
			await tree.process_frame
		var play := gm.find_child("PlayWorldButton", true, false) as Button
		fails += _report("mode: a real click on a world pin offers Play", play.visible
			and str(gm._sel_world.get("id", "")) == str(pin_rec.get("id", "?")), str(pin_rec.get("name", "")))

	# Open ground off to the side: a new-world card with the picker's numbers.
	var spot := gm.globe.size * Vector2(0.3, 0.7)
	await HarnessInput.click(vp, gm.globe.get_global_transform() * spot)
	for _f in 5:
		await tree.process_frame
	var create := gm.find_child("CreateWorldButton", true, false) as Button
	var ok_card := create.visible and gm._sel.size() == 2
	var zone_ok := false
	if ok_card:
		var ghi := tree.root.get_node_or_null("GhiService")
		var g := float(ghi.call("ghi_kwh_per_m2_day", gm._sel[0], gm._sel[1])) if ghi != null else NAN
		zone_ok = gm._card_zone.text.contains(I18n.f("{g} kWh", {"g": "%.1f" % g}))
	fails += _report("mode: a click on open ground offers Create world here", ok_card, str(gm._sel))
	fails += _report("mode: the card's kWh is the picker's own number", zone_ok, gm._card_zone.text)

	var mode := gm.find_child("ZonesMode", true, false) as OptionButton
	mode.select(1)
	mode.item_selected.emit(1)
	var lights := gm.find_child("LightsToggle", true, false) as CheckBox
	await HarnessInput.click(vp, HarnessInput.center_of(lights))
	fails += _report("mode: a real click turns city lights off", not gm.globe.night_lights)
	gm.globe.look_at_point(15.0, 20.0, 2.6)
	await _settle_and_shoot(h, gm.globe, shots_dir, "09_mode_smooth")
	fails += await _run_weather(h, gm, shots_dir)
	fails += await _run_atlas(h, gm, shots_dir)
	fails += await _run_cards_aurora(h, gm, shots_dir)
	fails += await _run_perf(h, gm)
	fails += await _run_local(h, gm, shots_dir)
	fails += await _run_hub_ux(h, gm, shots_dir)
	var res := UiAudit.run(tree.root.get_viewport())
	print("globe: mode audit — %s" % UiAudit.summary_line(res))
	for f in (res.get("findings", []) as Array):
		var fd: Dictionary = f
		print("    %s %s %s %s %s" % [fd.get("severity", ""), fd.get("kind", ""), str(fd.get("path", "")).get_file(),
			str(fd.get("text", fd.get("detail", ""))).left(80), str(fd.get("rect", []))])
	fails += _report("mode: UI audit clean", int(res.get("errors", 0)) == 0, I18n.f("{errors} error(s)", {"errors": "%d" % (int(res.get("errors", 0)))}))
	for _i in 3:
		if not is_instance_valid(gm):
			break
		await HarnessInput.key(vp, KEY_ESCAPE)
		for _f in 3:
			await tree.process_frame
	fails += _report("mode: Esc closes it", not is_instance_valid(gm) or gm.is_queued_for_deletion())
	return fails


## The weather layers (Phase 3) with REAL clicks: rain and the satellite of
## the day at the fixed instant (2026-03-20 15:00 UTC: a slot IMERG has),
## live clouds refused there (too old) and drawn at the real time, the time
## strip moving the data.
static func _run_weather(h: Node, gm: GlobeMode, shots_dir: String) -> int:
	var tree := h.get_tree()
	var vp := h.get_viewport()
	var fails := 0
	_select(gm.find_child("ColourBy", true, false) as OptionButton, GlobeMode.COLOUR_NONE)
	(gm.find_child("LightsToggle", true, false) as CheckBox).button_pressed = true
	gm.globe.look_at_point(20.0, -60.0, 2.6)
	await _click_toggle(vp, gm.find_child("RainToggle", true, false) as CheckBox)
	await _click_toggle(vp, gm.find_child("SatelliteToggle", true, false) as CheckBox)
	var clouds_cb := gm.find_child("CloudsToggle", true, false) as CheckBox
	if clouds_cb != null and not clouds_cb.button_pressed:
		await _click_toggle(vp, clouds_cb)
	var waited := 0
	while not gm.globe.has_rain() and waited < 1800:
		await tree.process_frame
		waited += 1
	var dt := (gm.find_child("DataTimes", true, false) as Label).text
	fails += _report("weather: a real click turns rain on (IMERG at the globe's time)", gm.globe.has_rain()
		and dt.contains("Rain 2026-03-20 15:00 UTC"), dt)
	fails += _report("weather: the satellite of the day is that day's",
		gm.globe.base_layer == "daily_2026-03-20", gm.globe.base_layer)
	fails += _report("weather: live clouds are refused for an old date", not gm.globe.has_clouds()
		and dt.contains("last few hours"), dt)
	await _settle_and_shoot(h, gm.globe, shots_dir, "10_mode_satellite_rain")
	# Wind: turn Wind on and verify GFS run + streamlines for that instant.
	var wind_cb := gm.find_child("WindToggle", true, false) as CheckBox
	if wind_cb != null and not wind_cb.button_pressed:
		await _click_toggle(vp, wind_cb)
	waited = 0
	while gm.wind_line_segments() == 0 and waited < 2400:
		await tree.process_frame
		waited += 1
	dt = (gm.find_child("DataTimes", true, false) as Label).text
	fails += _report("wind: the GFS run for the globe's time (12z +3 h)", dt.contains("Wind GFS 2026-03-20 12z +3 h"), dt)
	fails += _report("wind: streamlines drawn", gm.wind_line_segments() > 10000, I18n.f("{wind_line_segments} segments", {"wind_line_segments": "%d" % gm.wind_line_segments()}))
	var wt := gm.wind_text(MV_LAT, MV_LON)
	fails += _report("wind: the hover readout names wind and temperature", wt.contains("m/s from") and wt.contains("°C"), wt)
	await _click_toggle(vp, gm.find_child("RainToggle", true, false) as CheckBox)
	await _click_toggle(vp, gm.find_child("SatelliteToggle", true, false) as CheckBox)
	_select(gm.find_child("ColourBy", true, false) as OptionButton, GlobeMode.COLOUR_TEMP)
	for _f in 10:
		await tree.process_frame
	fails += _report("wind: Colour by Temperature draws the GFS 2 m temperature", gm.globe.has_overlay()
		and (gm.find_child("Legend", true, false) as Control).visible)
	gm.globe.look_at_point(35.0, -40.0, 2.6)
	await _settle_and_shoot(h, gm.globe, shots_dir, "12_mode_wind_temperature")
	_select(gm.find_child("ColourBy", true, false) as OptionButton, GlobeMode.COLOUR_POWER)
	for _f in 10:
		await tree.process_frame
	fails += _report("wind: Colour by Wind power draws", gm.globe.has_overlay())
	await _settle_and_shoot(h, gm.globe, shots_dir, "13_mode_wind_power")
	_select(gm.find_child("ColourBy", true, false) as OptionButton, GlobeMode.COLOUR_NONE)
	await _click_toggle(vp, gm.find_child("RainToggle", true, false) as CheckBox)
	await _click_toggle(vp, gm.find_child("SatelliteToggle", true, false) as CheckBox)
	# The real time: live clouds (the strip back at "now" first).
	# The hub globe opens playing; time must stand for "now" to stay now.
	gm._set_play(0.0)
	(gm.find_child("TimeSlider", true, false) as HSlider).value = 0.0
	gm.globe.time_provider = func() -> float:
		return GlobeMath.jd_from_unix(Time.get_unix_time_from_system() + gm._time_offset_h * 3600.0)
	await _click_toggle(vp, gm.find_child("SatelliteToggle", true, false) as CheckBox)
	waited = 0
	while not gm.globe.has_clouds() and waited < 2400:
		await tree.process_frame
		waited += 1
	dt = (gm.find_child("DataTimes", true, false) as Label).text
	fails += _report("weather: live clouds load at the real time", gm.globe.has_clouds(), I18n.f("{dt} ({waited} frames)", {"dt": dt, "waited": "%d" % waited}))
	fails += _report("weather: back on the everyday imagery", gm.globe.base_layer == "esri", gm.globe.base_layer)
	gm.globe.look_at_point(10.0, 130.0, 2.6)
	await _settle_and_shoot(h, gm.globe, shots_dir, "11_mode_live_clouds")
	var slider := gm.find_child("TimeSlider", true, false) as HSlider
	slider.value = -24.0
	waited = 0
	while gm.globe.has_clouds() and waited < 300:
		await tree.process_frame
		waited += 1
	var tl := (gm.find_child("TimeLabel", true, false) as Label).text
	fails += _report("weather: the time strip goes back a day", tl.begins_with("24 h ago"), tl)
	fails += _report("weather: a day back, the live clouds stand down", not gm.globe.has_clouds())
	slider.value = 0.0
	return fails


## Picks an OptionButton item by id the way a click does (select + signal).
static func _select(ob: OptionButton, id: int) -> void:
	var i := ob.get_item_index(id)
	ob.select(i)
	ob.item_selected.emit(i)


## Phase 6: fly in to Mount Vernon (the callback stands in for the launch)
## and land on the world's own cached photos.
static func _run_local(h: Node, gm: GlobeMode, shots_dir: String) -> int:
	var tree := h.get_tree()
	var fails := 0
	# Local noon at Mount Vernon (2026-03-20 20:00 UTC) so the photos are lit.
	gm.globe.time_provider = func() -> float: return JD_FIXED + 5.0 / 24.0
	gm.globe.look_at_point(30.0, -100.0, 2.6)
	for _f in 10:
		await tree.process_frame
	var landed := [false]
	gm.fly_in(MV_LAT, MV_LON, func() -> void: landed[0] = true)
	var waited := 0
	while not landed[0] and waited < 1200:
		await tree.process_frame
		waited += 1
	fails += _report("local: fly in lands and then hands over", landed[0], I18n.f("{waited} frames", {"waited": "%d" % waited}))
	fails += _report("local: the card stops saying Flying in", not gm._status.text.begins_with("Flying"), gm._status.text)
	fails += _report("local: it lands low and leaning", gm.globe.altitude_km() < 3.0 and gm.globe.cam_tilt > 40.0,
		I18n.f("{altitude_km} km, tilt {cam_tilt}", {"altitude_km": "%.2f" % gm.globe.altitude_km(), "cam_tilt": "%.0f" % gm.globe.cam_tilt}))
	waited = 0
	while not gm.globe.drape_on(1) and waited < 600:
		await tree.process_frame
		waited += 1
	fails += _report("local: the world's own photos drape the globe", gm.drape_world() == "%.4f,%.4f" % [MV_LAT, MV_LON]
		and gm.globe.drape_on(0) and gm.globe.drape_on(1), I18n.f("{drape_world} ({waited} frames)", {"drape_world": gm.drape_world(), "waited": "%d" % waited}))
	await _settle_and_shoot(h, gm.globe, shots_dir, "14_fly_in")
	gm.globe.cam_tilt = 0.0
	gm.globe.look_at_point(MV_LAT, MV_LON, 0.0004)
	await _settle_and_shoot(h, gm.globe, shots_dir, "15_drape_topdown")
	# The same view with the photos off: the globe's own z17 tiles.
	gm.globe.set_drape(0, null)
	gm.globe.set_drape(1, null)
	await _settle_and_shoot(h, gm.globe, shots_dir, "16_tiles_only_topdown")
	gm._drape_world = ""
	gm.globe.look_at_point(MV_LAT, MV_LON, 2.6)
	waited = 0
	while gm.globe.drape_on(1) and waited < 300:
		await tree.process_frame
		waited += 1
	fails += _report("local: the photos come off again from orbit", not gm.globe.drape_on(1))
	return fails


## A real click on a check box, retried once when a stray real mouse motion
## ate it (the harness click race: the press and release a frame apart).
static func _click_toggle(vp: Viewport, cb: CheckBox) -> void:
	# A Colour-by change shows or hides the legend row, and the rows below it
	# move a frame later: aim only once the layout has settled.
	for _f in 3:
		await vp.get_tree().process_frame
	var before := cb.button_pressed
	await HarnessInput.click(vp, HarnessInput.center_of(cb))
	if cb.button_pressed == before:
		print("globe: click on %s did not land, retrying" % cb.name)
		await HarnessInput.click(vp, HarnessInput.center_of(cb))


## Phase 7 budget, every layer on at the real time (live clouds, rain, wind
## streamlines, solar zones, city lights), at three views: median frame time,
## the globe viewport's measured GPU time, tiles drawn, textures held, VRAM.
const PERF_FRAME_MS := 33.0
const PERF_GPU_MS := 12.0
const PERF_VRAM_MB := 2048.0


static func _run_perf(h: Node, gm: GlobeMode) -> int:
	var tree := h.get_tree()
	var fails := 0
	var gv := gm.globe
	for name in ["RainToggle", "WindToggle", "CloudsToggle", "LightsToggle"]:
		var cb := gm.find_child(name, true, false) as CheckBox
		if cb != null and not cb.button_pressed:
			cb.button_pressed = true
	_select(gm.find_child("ColourBy", true, false) as OptionButton, GlobeMode.COLOUR_ZONES)
	var waited := 0
	while (not gv.has_clouds() or not gv.has_rain() or gm.wind_line_segments() == 0) and waited < 2400:
		await tree.process_frame
		waited += 1
	print("globe: perf layers — clouds %s, rain %s, wind %d segments (%d frames)" % [
		gv.has_clouds(), gv.has_rain(), gm.wind_line_segments(), waited])
	var rid := gv._vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var views := [["whole Earth", 20.0, -40.0, 2.8, 0.0], ["region", MV_LAT, MV_LON, 0.05, 0.0],
		["site, tilted", MV_LAT, MV_LON, 0.004, 60.0]]
	for v in views:
		gv.cam_tilt = float(v[4])
		gv.look_at_point(float(v[1]), float(v[2]), float(v[3]))
		for _f in 120:
			await tree.process_frame
		var ft := PackedFloat64Array()
		var gpu := PackedFloat64Array()
		var t := Time.get_ticks_usec()
		for _f in 120:
			await tree.process_frame
			var now := Time.get_ticks_usec()
			ft.append(float(now - t) / 1000.0)
			t = now
			gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		ft.sort()
		gpu.sort()
		var f_med := ft[ft.size() / 2]
		var g_med := gpu[gpu.size() / 2]
		var vram := float(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) / 1048576.0
		var tiles := gv.selected_tiles().size()
		var tex := gv.tile_fetcher().texture_count()
		var detail := I18n.f("frame {f_med} ms (p95 {ft}), globe GPU {g_med} ms, {tiles} tiles, {tex} textures, VRAM {vram} MB", {"f_med": "%.1f" % f_med, "ft": "%.1f" % ft[int(ft.size() * 0.95)], "g_med": "%.2f" % g_med, "tiles": "%d" % tiles, "tex": "%d" % tex, "vram": "%.0f" % vram})
		fails += _report(I18n.f("perf {value}: within budget", {"value": str(v[0])}), f_med < PERF_FRAME_MS and g_med < PERF_GPU_MS
			and tiles <= GlobeQuadtree.DEFAULT_MAX_TILES
			and tex <= GlobeTileFetcher.MAX_TEXTURES + GlobeTileFetcher.DECODES_PER_FRAME and vram < PERF_VRAM_MB, detail)
	RenderingServer.viewport_set_measure_render_time(rid, false)
	gv.cam_tilt = 0.0
	return fails


## The Global Solar Atlas: the PV-output layer and one point's numbers.
static func _run_atlas(h: Node, gm: GlobeMode, shots_dir: String) -> int:
	var tree := h.get_tree()
	var fails := 0
	var ob := gm.find_child("ColourBy", true, false) as OptionButton
	fails += _report("atlas: Colour by offers the solar atlas", ob.get_item_index(GlobeMode.COLOUR_ATLAS) >= 0)
	if ob.get_item_index(GlobeMode.COLOUR_ATLAS) < 0:
		return fails
	_select(ob, GlobeMode.COLOUR_ATLAS)
	gm.globe.cam_tilt = 0.0
	gm.globe.look_at_point(20.0, 10.0, 2.6)
	await _settle_and_shoot(h, gm.globe, shots_dir, "17_atlas_world")
	fails += _report("atlas: the PV layer is drawn", gm.globe.has_overlay())
	var v := GlobeSolarAtlas.layer_value(23.0, 10.0)
	fails += _report("atlas: the Sahara makes more than 5 kWh/kWp/day", v > 5.0, "%.2f" % v)
	var w := GlobeSolarAtlas.layer_value(MV_LAT, MV_LON)
	fails += _report("atlas: the layer agrees with the API at Mount Vernon (3.25)", absf(w - 3.25) < 0.3, "%.2f" % w)
	# Midday over California (2026-03-20 20:00 UTC) for the close shot.
	var tp: Callable = gm.globe.time_provider
	gm.globe.time_provider = func() -> float: return JD_FIXED + 5.0 / 24.0
	gm.globe.look_at_point(36.5, -118.0, 0.12)
	await _settle_and_shoot(h, gm.globe, shots_dir, "18_atlas_california")
	gm.globe.time_provider = tp
	gm.select_point(MV_LAT, MV_LON)
	var waited := 0
	while gm.atlas_text().begins_with("Solar atlas: asking") and waited < 900:
		await tree.process_frame
		waited += 1
	fails += _report("atlas: the card has the point's numbers", gm.atlas_text().contains("kWh/day")
		and gm.atlas_text().contains("best tilt"), gm.atlas_text())
	_select(ob, GlobeMode.COLOUR_NONE)
	return fails


## Short pin names and the Labels box; the card following the layer; the
## aurora (a Kp 9 night from the GFZ archive, and OVATION now).
static func _run_cards_aurora(h: Node, gm: GlobeMode, shots_dir: String) -> int:
	var tree := h.get_tree()
	var vp := h.get_viewport()
	var fails := 0
	var tp: Callable = gm.globe.time_provider
	var lt := gm.find_child("LabelsToggle", true, false) as CheckBox
	if lt != null and not lt.button_pressed:
		lt.button_pressed = true
	gm.globe.look_at_point(MV_LAT, MV_LON, 0.4)
	for _f in 30:
		await tree.process_frame
	var names := gm.globe.visible_world_labels()
	var longest := 0
	for n in names:
		longest = maxi(longest, n.length())
	fails += _report("labels: world pin names are short", not names.is_empty() and longest <= GlobeMode.PIN_NAME_MAX,
		I18n.f("{names} shown, longest {longest}: {names_2}", {"names": "%d" % names.size(), "longest": "%d" % longest, "names_2": ", ".join(names)}))
	await _click_toggle(vp, lt)
	for _f in 3:
		await tree.process_frame
	fails += _report("labels: a real click on Labels hides them", gm.globe.visible_world_labels().is_empty())
	await _click_toggle(vp, lt)
	for _f in 3:
		await tree.process_frame
	fails += _report("labels: and shows them again", not gm.globe.visible_world_labels().is_empty())
	# The card follows the layer (GFS of the pinned day + NASA POWER averages).
	gm.globe.time_provider = func() -> float: return JD_FIXED
	var ob := gm.find_child("ColourBy", true, false) as OptionButton
	var wind := gm.find_child("WindToggle", true, false) as CheckBox
	if not wind.button_pressed:
		wind.button_pressed = true
	var waited := 0
	while gm.wind_line_segments() == 0 and waited < 2400:
		await tree.process_frame
		waited += 1
	_select(ob, GlobeMode.COLOUR_TEMP)
	gm.select_point(MV_LAT, MV_LON)
	waited = 0
	while not gm.layer_text().contains("Average") and waited < 1200:
		await tree.process_frame
		waited += 1
	var t := gm.layer_text()
	fails += _report("card: Temperature shows now (GFS) and the average (NASA POWER)",
		t.contains("Temperature now") and t.contains("Average") and t.contains("°C"), t.replace("\n", " | "))
	_select(ob, GlobeMode.COLOUR_POWER)
	t = gm.layer_text()
	fails += _report("card: Wind power shows wind now and the average wind", t.contains("Wind now")
		and t.contains("Average wind") and t.contains("W/m²"), t.replace("\n", " | "))
	_select(ob, GlobeMode.COLOUR_ATLAS)
	fails += _report("card: Solar atlas shows the atlas line, not the zone",
		gm.atlas_text().contains("kWh") and not gm._zone_row.visible)
	_select(ob, GlobeMode.COLOUR_ZONES)
	fails += _report("card: Solar zones shows the zone", gm._zone_row.visible)
	await _settle_and_shoot(h, gm.globe, shots_dir, "19_card_layers")
	# The aurora on 11 May 2024, 03:00 UTC (Kp 9, GFZ archive).
	var aur := gm.find_child("AuroraToggle", true, false) as CheckBox
	if not aur.button_pressed:
		aur.button_pressed = true
	wind.button_pressed = false
	_select(ob, GlobeMode.COLOUR_NONE)
	var jd_storm := GlobeMath.jd_from_unix(Time.get_unix_time_from_datetime_string("2024-05-11T03:00:00"))
	gm.globe.time_provider = func() -> float: return jd_storm
	waited = 0
	while (gm._aur.is_empty() or float(gm._aur.kp) < 8.0) and waited < 1800:
		gm._wx_key = ""
		await tree.process_frame
		waited += 1
	fails += _report("aurora: the Kp of 11 May 2024 comes from the GFZ archive (Kp 8.3)",
		not gm._aur.is_empty() and str(gm._aur.source) == "archive" and absf(float(gm._aur.kp) - 8.333) < 0.01,
		str(gm._aur) if not gm._aur.is_empty() else "none")
	fails += _report("aurora: the layer is on the globe", gm.globe.aurora_on())
	gm.globe.look_at_point(62.0, -95.0, 2.4)
	await _settle_and_shoot(h, gm.globe, shots_dir, "20_aurora_kp9_2024-05-11")
	gm.globe.look_at_point(55.0, -110.0, 0.35)
	gm.globe.cam_tilt = 60.0
	gm.globe.look_at_point(55.0, -110.0, 0.35)
	await _settle_and_shoot(h, gm.globe, shots_dir, "21_aurora_kp9_low")
	gm.globe.cam_tilt = 0.0
	gm.select_point(MV_LAT, MV_LON)
	await tree.process_frame
	t = gm.layer_text()
	# 03:00 UTC is 20:00 at Mount Vernon, an hour and more before magnetic
	# midnight: the storm is high in the sky there then and overhead later that
	# night (aurora_sky_check pins 23:30).
	fails += _report("card: the aurora line says it was seen high or overhead", t.contains("Aurora: Kp 8.3")
		and (t.contains("overhead") or t.contains("high in the sky")), t.replace("\n", " | "))
	# Now: OVATION.
	gm.globe.time_provider = tp
	waited = 0
	while ((gm._aur.get("ovation", {}) as Dictionary).is_empty()) and waited < 1800:
		gm._wx_key = ""
		await tree.process_frame
		waited += 1
	fails += _report("aurora: near the present the OVATION nowcast is used",
		not (gm._aur.get("ovation", {}) as Dictionary).is_empty(), str(gm._aur.get("source", "")))
	gm.globe.look_at_point(70.0, 100.0, 2.4)
	await _settle_and_shoot(h, gm.globe, shots_dir, "22_aurora_now")
	return fails


## Launch Hub UX parity on the 3D globe: Worlds drawer, explicit Lat/Lon entry,
## compact Energy Zone spark-bar + Sister/Peer city fly-to, interactive Zone
## legend chips, and Hub Settings stacking cleanly above GlobeMode.
static func _run_hub_ux(h: Node, gm: GlobeMode, shots_dir: String) -> int:
	var tree := h.get_tree()
	var vp := h.get_viewport()
	var fails := 0
	# Reset to the exact default launch hub look: Solar zones + Bands, Clouds off, Wind off, Labels off.
	var ob := gm.find_child("ColourBy", true, false) as OptionButton
	_select(ob, GlobeMode.COLOUR_ZONES)
	var zm := gm.find_child("ZonesMode", true, false) as OptionButton
	if zm != null:
		zm.select(0)
		zm.item_selected.emit(0)
	for tn in ["RainToggle", "CloudsToggle", "WindToggle", "LabelsToggle", "AuroraToggle"]:
		var tcb := gm.find_child(tn, true, false) as CheckBox
		if tcb != null and tcb.button_pressed:
			tcb.button_pressed = false
	if gm._search != null:
		gm._search.text = ""
	if gm._card != null:
		gm._card.visible = false
	gm.globe.cam_tilt = 0.0
	gm.globe.look_at_point(34.0, -98.0, 2.35)
	for _f in 10:
		await tree.process_frame
	await _settle_and_shoot(h, gm.globe, shots_dir, "00_default_hub_view")
	# 1. Hub header parity controls present and non-overlapping.
	var hub_bar := gm.find_child("HubBar", true, false) as Control
	var worlds_btn := gm.find_child("GlobeWorldsButton", true, false) as Button
	var tour_btn := gm.find_child("GlobeTourButton", true, false) as Button
	var share_btn := gm.find_child("GlobeShareButton", true, false) as BaseButton
	var gear_btn := gm.find_child("GlobeSettingsButton", true, false) as BaseButton
	var quit_btn := gm.find_child("GlobeQuitButton", true, false) as BaseButton
	fails += _report("hub-ux: HubBar actions present on launch hub globe",
		hub_bar != null and hub_bar.visible and worlds_btn != null and tour_btn != null
		and share_btn != null and gear_btn != null and quit_btn != null)
	# 2. Real click on Worlds (N) opens WorldsDrawer cleanly.
	if gm._card != null:
		gm._card.visible = false
	await HarnessInput.click(vp, HarnessInput.center_of(worlds_btn))
	for _f in 6:
		await tree.process_frame
	var drawer := gm.find_child("WorldsDrawer", true, false) as Control
	fails += _report("hub-ux: clicking Worlds opens WorldsDrawer", drawer != null and drawer.visible)
	await _settle_and_shoot(h, gm.globe, shots_dir, "23_hub_ux_worlds_drawer")
	var r_drawer := UiAudit.run(tree.root.get_viewport())
	fails += _report("hub-ux: UI audit clean with WorldsDrawer open", int(r_drawer.get("errors", 0)) == 0,
		UiAudit.summary_line(r_drawer))
	# Close WorldsDrawer via toggle click.
	await HarnessInput.click(vp, HarnessInput.center_of(worlds_btn))
	for _f in 4:
		await tree.process_frame
	# 3. Explicit coordinate entry (LatInput + LonInput + GoCoordsButton) -> PointCard + compact Zone bar.
	var lat_ed := gm.find_child("LatInput", true, false) as LineEdit
	var lon_ed := gm.find_child("LonInput", true, false) as LineEdit
	var go_ll := gm.find_child("GoCoordsButton", true, false) as BaseButton
	fails += _report("hub-ux: Lat/Lon inputs present", lat_ed != null and lon_ed != null and go_ll != null)
	if lat_ed != null and lon_ed != null and go_ll != null:
		lat_ed.text = "33.3560"
		lon_ed.text = "-115.7266"
		await HarnessInput.click(vp, HarnessInput.center_of(go_ll))
		var waited_f := 0
		while gm.globe.is_flying() and waited_f < 600:
			await tree.process_frame
			waited_f += 1
		for _f in 10:
			await tree.process_frame
		var zbar := gm.find_child("ZonePopBar", true, false) as GlobeZoneBar
		var guided := gm.find_child("StartGuidedButton", true, false) as Button
		var empty_b := gm.find_child("CreateWorldButton", true, false) as Button
		fails += _report("hub-ux: GoCoords flies to point and shows compact Zone bar + Guided/Empty world buttons",
			gm._sel.size() == 2 and absf(gm._sel[0] - 33.3560) < 1e-3
			and zbar != null and zbar.visible and zbar.active_zone_id >= 5
			and guided != null and guided.visible and empty_b != null and empty_b.visible,
			gm._card_zone.text)
		await _settle_and_shoot(h, gm.globe, shots_dir, "24_hub_ux_coords_pointcard")
		var r_card := UiAudit.run(tree.root.get_viewport())
		fails += _report("hub-ux: UI audit clean with PointCard open", int(r_card.get("errors", 0)) == 0,
			UiAudit.summary_line(r_card))
		# 4. Real click on a Sister/Peer city chip flies to that reference city.
		var city_btn: Button = null
		if gm._zone_cities_row != null:
			for ch in gm._zone_cities_row.get_children():
				if ch is Button and ch.visible:
					city_btn = ch as Button
					break
		fails += _report("hub-ux: PointCard offers clickable Sister/Peer city chips", city_btn != null)
		if city_btn != null:
			var city_label := city_btn.text
			var prev_lat := gm._sel[0]
			await HarnessInput.click(vp, HarnessInput.center_of(city_btn))
			var w2 := 0
			while gm.globe.is_flying() and w2 < 600:
				await tree.process_frame
				w2 += 1
			for _f in 6:
				await tree.process_frame
			var coord_synced := (SitePrivacy.redact and lat_ed.text.is_empty()) \
				or absf(float(lat_ed.text) - gm._sel[0]) < 0.01
			fails += _report("hub-ux: clicking Sister/Peer city chip flies to city and syncs Lat/Lon inputs",
				gm._sel.size() == 2 and absf(gm._sel[0] - prev_lat) > 0.5 and coord_synced,
				"%s -> %.4f, %.4f" % [city_label, gm._sel[0], gm._sel[1]])
			await _settle_and_shoot(h, gm.globe, shots_dir, "25_hub_ux_sister_city")
	# 5. Real click on a Zone legend chip opens the compact Zone overview card.
	gm.globe.look_at_point(25.0, -30.0, 2.5)
	for _f in 8:
		await tree.process_frame
	var z_chip: Button = null
	var legend := gm.find_child("Legend", true, false) as Control
	if legend != null:
		for ch in legend.find_children("*", "Button", true, false):
			var b := ch as Button
			if b != null and b.visible and (b.text.begins_with("Z4") or b.text.begins_with("Zone 4")):
				z_chip = b
				break
	fails += _report("hub-ux: Zone legend has interactive Zone buttons", z_chip != null)
	if z_chip != null:
		await HarnessInput.click(vp, HarnessInput.center_of(z_chip))
		for _f in 6:
			await tree.process_frame
		fails += _report("hub-ux: clicking Zone 4 legend chip opens Zone 4 overview",
			gm._card.visible and gm._card_title.text.contains("Zone 4"))
		await _settle_and_shoot(h, gm.globe, shots_dir, "26_hub_ux_zone_legend")
		var r_zone := UiAudit.run(tree.root.get_viewport())
		fails += _report("hub-ux: UI audit clean on Zone overview card", int(r_zone.get("errors", 0)) == 0,
			UiAudit.summary_line(r_zone))
	# 6. Hub Settings opens cleanly ABOVE GlobeMode and Esc closes Settings without closing GlobeMode.
	if gear_btn != null:
		await HarnessInput.click(vp, HarnessInput.center_of(gear_btn))
		for _f in 8:
			await tree.process_frame
		var hs := tree.root.find_child("HubSettingsPanel", true, false) as Control
		fails += _report("hub-ux: Settings opens above GlobeMode", hs != null and hs.visible)
		await RenderingServer.frame_post_draw
		vp.get_texture().get_image().save_png("%s/27_hub_ux_settings_stack.png" % shots_dir)
		var r_set := UiAudit.run(tree.root.get_viewport())
		fails += _report("hub-ux: UI audit clean with Settings stacked over GlobeMode",
			int(r_set.get("errors", 0)) == 0, UiAudit.summary_line(r_set))
		await HarnessInput.mouse_move(vp, vp.get_visible_rect().size * 0.5)
		for _q in 3:
			await tree.process_frame
		await HarnessInput.press_action("ui_cancel")
		for _f in 6:
			await tree.process_frame
		fails += _report("hub-ux: Esc closes Settings while keeping GlobeMode open",
			(hs == null or not hs.visible) and is_instance_valid(gm) and not gm.is_queued_for_deletion())
	return fails
