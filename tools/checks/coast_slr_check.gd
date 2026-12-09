extends RefCounted

## Sea-level rise on a real world (sandbox; F-005 Phase 5) at South Beach OR:
## the gauge's NOAA trend and 2022 scenarios are read; the trend is a term
## of the level and the 3 January 2022 king tide still replays the gauge
## exactly with it (the measured surge hours carry the rise already); a
## scenario changes nothing before 2020 and the replay still holds; a REAL
## click on "Year: follow the clock" shows today's tide on the sea of 2100
## (the level moves by the scenario's rise, the plane with it); NOAA High in
## 2150 moves the shoreline inland; the mean-sea-level lane rises; the panel
## says it; Globe mode's "Sea-level rise" layer floods the Mekong delta at
## +1.98 m and not at +0.5 m, with the Dead Sea dry; UiAudit with Terrain
## options open. Shots under screenshots\coast_slr\.
##
##   tools\harness.ps1 -World newport -RunScript res://tools/checks/coast_slr_check.gd -Label coast_slr -Timeout 1500

const OBS_M := 2.254   # NOAA 9435380 hourly height, 2022-01-03 20:00 UTC, about MSL

var _dir := "user://screenshots/coast_slr"
var _pass := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
		print("coast-slr: PASS ", what)
	else:
		_fail += 1
		print("coast-slr: FAIL ", what)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var loader := main.get_node_or_null("TerrainLoader")
	if loader == null:
		_ok(false, "a TerrainLoader")
		return {"ok": false}
	main.set("time_scale", 0.0)
	var clock: Object = main.get("clock")
	var event_h := _abs_h(2022, 1, 3, 12.0)
	clock.call("set_absolute_hours", event_h)
	var svc: SeaLevelService = loader.call("coast")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 240000:
		var s0 := svc.status()
		var have22 := false
		for y_v in (s0["surge"] as Dictionary).get("years", []):
			have22 = have22 or int((y_v as Dictionary)["year"]) == 2022
		if bool(s0["active"]) and bool(s0["spill_ready"]) and have22 and not ((s0["slr"] as Dictionary)["trend"] as Dictionary).is_empty():
			break
		await tree.process_frame
	var st := svc.status()
	var slr: Dictionary = st["slr"]
	var tr: Dictionary = slr["trend"]
	print("coast-slr: trend ", JSON.stringify(tr), ", NOAA scenarios here ", slr["noaa"])
	_ok(not tr.is_empty() and absf(float(tr["mm_yr"]) - 1.75) < 0.3, "South Beach's NOAA trend is read (%.2f mm/yr)" % float(tr.get("mm_yr", NAN)))
	_ok(bool(slr["noaa"]) and svc.slr_options().size() == 12, "NOAA's 2022 scenarios at the gauge are offered beside AR6's")
	var model := svc.model()
	var parts: Dictionary = model.breakdown_at(event_h)["parts"]
	var y22 := SeaLevelScenarios.year_of_j2000_h(model.to_utc(event_h))
	_ok(absf(float(parts.get("trend", NAN)) - float(tr["mm_yr"]) * 0.001 * (y22 - 1992.0)) < 1e-4,
		"the trend is a term of the level (%+.3f m in Jan 2022)" % float(parts.get("trend", NAN)))
	var msl := float((st["levels"] as Dictionary)["msl"])
	var at := model.level_at(event_h) - msl
	_ok(absf(at - OBS_M) < 0.02, "with the trend on the king tide still replays the gauge (%.3f vs %.3f m)" % [at, OBS_M])

	# A scenario: nothing before 2020, the replay still exact.
	svc.set_slr("noaa:Intermediate")
	await _settle(tree)
	model = svc.model()
	var at2 := model.level_at(event_h) - msl
	_ok(absf(at2 - OBS_M) < 0.02, "with NOAA Intermediate on the replay still holds (%.3f m)" % at2)
	_ok(model.tier() != "measured", "a scenario lowers the tier (%s)" % model.tier())

	# A REAL click on "Year: follow the clock": today's tide on 2100's sea.
	var calm_h := _abs_h(2022, 7, 10, 8.0)
	clock.call("set_absolute_hours", calm_h)
	await _settle(tree)
	var lv_now := svc.level_at(calm_h)
	var topt := main.find_child("TerrainOptionsUI", true, false)
	var tl_node := main.find_child("TimelineUI", true, false)
	var tl_settings: Variant = tl_node.get("_settings_panel") if tl_node != null else null
	if tl_settings is Node and (tl_settings as Node).has_method("open_page"):
		(tl_settings as Node).call("open")
		(tl_settings as Node).call("open_page", "Terrain")
	var panel := main.find_child("CoastPanel", true, false)
	var follow: CheckBox = panel.get("_slr_follow") if panel != null else null
	if follow != null:
		var sc := _scroll_of(follow)
		if sc != null:
			sc.ensure_control_visible(follow)
		await _settle(tree)
		var at_pt := HarnessInput.center_of(follow)
		print("coast-slr: follow box visible %s rect %s click %s viewport %s scroll %s" % [follow.is_visible_in_tree(),
			str(follow.get_global_rect()), str(at_pt), str(vp.get_visible_rect().size), str(sc.get_global_rect() if sc != null else Rect2())])
		await HarnessInput.mouse_move(vp, at_pt)
		await _settle(tree)
		var under := vp.gui_get_hovered_control()
		print("coast-slr: under the pointer: ", under.get_path() if under != null else "nothing")
		await HarnessInput.click(vp, at_pt)
		await _settle(tree)
	_ok(svc.slr_year() == 2100, "a real click on Year: follow the clock shows the sea of 2100 (%d)" % svc.slr_year())
	var lv_2100 := svc.level_at(calm_h)
	var y_calm := SeaLevelScenarios.year_of_j2000_h(svc.model().to_utc(calm_h))
	var want := float(svc.rise_in_year(2100.5)["total_m"]) - float(svc.rise_in_year(y_calm)["total_m"])
	print("coast-slr: 10 Jul 2022 08:00 %.3f m today, %.3f m on 2100's sea (+%.3f, want +%.3f)" % [lv_now, lv_2100, lv_2100 - lv_now, want])
	_ok(absf((lv_2100 - lv_now) - want) < 0.01 and want > 0.7, "the level moves by the scenario's rise (+%.2f m)" % want)
	var plane := svc.get("_plane") as MeshInstance3D
	var py := svc.level_at(calm_h) - float(loader.get("_built_center_elev")) + WaterBuilder.SURFACE_OFFSET_M
	_ok(plane != null and absf(plane.position.y - py) < 0.01, "the sea plane stands on it")
	var txt := str((panel.get("_slr_lbl") as Label).text) if panel != null else ""
	print("coast-slr: panel says: ", txt)
	_ok(txt.find("Trend at this gauge") >= 0 and txt.find("2100") >= 0 and txt.find("NOAA 2022 Intermediate") >= 0,
		"the panel reads the trend, the year and the scenario")

	# The shoreline moves inland under NOAA High in 2150.
	svc.set_slr("")
	svc.set_slr_year(0)
	await _settle(tree)
	var wet_now := _wet_count(svc)
	svc.set_slr("noaa:High")
	svc.set_slr_year(2150)
	await _settle(tree)
	var wet_2150 := _wet_count(svc)
	print("coast-slr: wet ground in the 6 km square: %.2f km2 today, %.2f km2 in 2150 (NOAA High)" % [wet_now, wet_2150])
	_ok(wet_2150 > wet_now + 0.05, "NOAA High in 2150 puts more ground under the sea (+%.2f km2)" % (wet_2150 - wet_now))

	# The mean-sea-level lane over the century rises.
	svc.set_slr_year(0)
	await _settle(tree)
	var b := TimelineSeaChannels.bins_exact("sea_msl", svc.model(), 24.0 * 365.0, int(floor(_abs_h(2000, 1, 1, 0.0) / (24.0 * 365.0))), 150)
	var mean: PackedFloat32Array = b["mean"]
	_ok(mean.size() == 150 and is_finite(mean[0]) and is_finite(mean[-1]) and mean[-1] - mean[0] > 2.5,
		"the mean-sea-level lane rises %.2f m over 150 years" % (mean[-1] - mean[0] if mean.size() > 0 else NAN))

	# Shots: the beach today and in 2150 (NOAA High), fog off in memory.
	var mc := tree.root.get_node_or_null("Microclimate")
	var mc_was := bool(mc.get("enabled")) if mc != null else true
	if mc != null:
		mc.call("set_enabled", false)
	var ui := main.get_node_or_null("UILayer")
	var cam := Camera3D.new()
	cam.far = 40000.0
	main.add_child(cam)
	cam.make_current()
	clock.call("set_absolute_hours", _abs_h(2022, 7, 10, 14.0))
	for pair in [["today", 0], ["2150_high", 2150]]:
		svc.set_slr_year(int(pair[1]))
		await _settle(tree)
		var ex := _wet_edge(svc)
		var g := float(loader.call("_ground_height_at", ex + 250.0, 0.0))
		if ui is CanvasLayer:
			(ui as CanvasLayer).visible = false
		cam.global_position = Vector3(ex + 250.0, g + 30.0, 120.0)
		cam.look_at(Vector3(ex - 150.0, g - 8.0, -40.0), Vector3.UP)
		for _f in 30:
			await tree.process_frame
		vp.get_texture().get_image().save_png("%s/beach_%s.png" % [_dir, str(pair[0])])
		if ui is CanvasLayer:
			(ui as CanvasLayer).visible = true
	cam.queue_free()
	if mc != null:
		mc.call("set_enabled", mc_was)
	svc.set_slr("")
	svc.set_slr_year(0)

	# Globe mode: the sea-level-rise layer.
	await HarnessInput.key(vp, KEY_L, false, true)
	for _f in 20:
		await tree.process_frame
	var gm: GlobeMode = main.get("_globe_mode")
	if gm != null:
		var cb: OptionButton = gm.get("_colour_by")
		var idx := cb.get_item_index(GlobeMode.COLOUR_SEA_RISE)
		_ok(idx >= 0, "Globe mode offers the Sea-level rise layer")
		if idx >= 0:
			cb.select(idx)
			cb.item_selected.emit(idx)
		gm.set_sea_rise("ssp119", 2050)
		var lvl0 := float((gm.globe.get("_overlay") as Dictionary).get("overlay_level", NAN))
		var low := gm.sea_rise_text(10.2, 106.0)
		gm.set_sea_rise("ssp585_lc", 2150)
		var lvl1 := float((gm.globe.get("_overlay") as Dictionary).get("overlay_level", NAN))
		var high := gm.sea_rise_text(10.2, 106.0)
		print("coast-slr: globe level %.2f -> %.2f m; Mekong: '%s' / '%s'; Dead Sea: '%s'" % [lvl0, lvl1, low, high, gm.sea_rise_text(31.5, 35.5)])
		_ok(absf(lvl0 - 0.18) < 1e-6 and absf(lvl1 - 1.98) < 1e-6, "the layer's water level follows the scenario and year")
		_ok(low.find("dry") >= 0 and high.find("under") >= 0, "the Mekong delta is dry at +0.18 m and under water at +1.98 m")
		_ok(gm.sea_rise_text(31.5, 35.5) != " · sea", "the Dead Sea is not joined to the ocean")
		gm.globe.look_at_point(29.8, -91.5, 0.22)
		var t2 := Time.get_ticks_msec()
		while gm.globe.is_flying() and Time.get_ticks_msec() - t2 < 8000:
			await tree.process_frame
		for _f in 60:
			await tree.process_frame
		vp.get_texture().get_image().save_png("%s/globe_sea_rise.png" % _dir)
		var au_g := UiAudit.run(vp)
		print("coast-slr: Globe UiAudit ", UiAudit.summary_line(au_g))
		_ok(int(au_g.get("errors", 0)) == 0, "Globe mode UiAudit: no errors")
		await HarnessInput.key(vp, KEY_L, false, true)
		for _f in 20:
			await tree.process_frame
	else:
		_ok(false, "Shift+L opens Globe mode")

	# UiAudit with Terrain options open.
	if topt != null:
		topt.call("_set_expanded", true)
	await _settle(tree)
	var au := UiAudit.run(vp)
	print("coast-slr: UiAudit ", UiAudit.summary_line(au))
	for f_v in au.get("findings", []):
		var f: Dictionary = f_v
		if str(f.get("severity", "")) == "error":
			print("coast-slr: UiAudit error %s %s / %s" % [str(f.get("kind", "")), str(f.get("path", "")), str(f.get("other", ""))])
	_ok(int(au.get("errors", 0)) == 0, "UiAudit: no errors")
	print("coast-slr: %d passed, %d failed — %s" % [_pass, _fail, "PASS" if _fail == 0 else "FAIL"])
	return {"ok": _fail == 0}


func _scroll_of(c: Node) -> ScrollContainer:
	var n := c.get_parent()
	while n != null:
		if n is ScrollContainer:
			return n
		n = n.get_parent()
	return null


func _settle(tree: SceneTree) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 600:
		await tree.process_frame


## Wet area (km2) over a 6 km square round the site, 25 m samples.
func _wet_count(svc: SeaLevelService) -> float:
	var n := 0
	var z := -3000.0
	while z <= 3000.0:
		var x := -3000.0
		while x <= 3000.0:
			if svc.wet_at(x, z):
				n += 1
			x += 25.0
		z += 25.0
	return float(n) * 25.0 * 25.0 / 1.0e6


## The first x going west from the site along z = 0 where the sea stands now.
func _wet_edge(svc: SeaLevelService) -> float:
	var x := 0.0
	while x > -6000.0:
		if svc.wet_at(x, 0.0):
			return x
		x -= 2.0
	return -6000.0


func _abs_h(y: int, m: int, d: int, hour: float) -> float:
	var dim := [31, 29 if (y % 4 == 0 and y % 100 != 0) or y % 400 == 0 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	var doy := d
	for k in m - 1:
		doy += int(dim[k])
	var yy := y - 1
	var days := 365 * yy + yy / 4 - yy / 100 + yy / 400 + doy - 1
	return float(days) * 24.0 + hour
