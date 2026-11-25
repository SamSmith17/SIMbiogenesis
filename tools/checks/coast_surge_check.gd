extends RefCounted

## Storm surge replayed on a real world (sandbox; F-005 Phase 3): the 3
## January 2022 king tide at South Beach OR, 2.254 m above MSL at 20:00 UTC
## (local noon PST) with ~0.4 m of surge on the predicted tide. The service
## reads the gauge's 2022 record from NOAA, the sea replays it to the
## centimetre, NOAA's flood band is named, the storm-surge hazard rises, the
## flood chip shows, chores at a wet spot would wait, the surge lane has bins
## and the Sea and tides panel says it; switching surge off lowers the sea
## by the surge. Shots with and without surge under screenshots\coast_surge\.
##
##   tools\harness.ps1 -World newport -RunScript res://tools/checks/coast_surge_check.gd -Label coast_surge -Timeout 1500

const OBS_M := 2.254   # NOAA 9435380 hourly height, 2022-01-03 20:00 UTC, about MSL

var _dir := "user://screenshots/coast_surge"
var _pass := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
		print("coast-surge: PASS ", what)
	else:
		_fail += 1
		print("coast-surge: FAIL ", what)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var loader := main.get_node_or_null("TerrainLoader")
	if loader == null:
		_ok(false, "a TerrainLoader")
		return {"ok": false}
	main.set("time_scale", 0.0)
	var clock: Object = main.get("clock")
	# Local noon PST on 3 January 2022 (the clock's zone: UTC−8 in winter).
	var event_h := _abs_h(2022, 1, 3, 12.0)
	clock.call("set_absolute_hours", event_h)
	var svc: SeaLevelService = loader.call("coast")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 240000:
		var st0 := svc.status()
		var ys: Array = (st0["surge"] as Dictionary).get("years", [])
		var have := false
		for y_v in ys:
			if int((y_v as Dictionary)["year"]) == 2022:
				have = true
		if bool(st0["active"]) and bool(st0["spill_ready"]) and have \
				and str((st0["levels"] as Dictionary).get("flood_source", "")) != "estimated":
			break
		await tree.process_frame
	var st := svc.status()
	print("coast-surge: status ", JSON.stringify(st["surge"]), " levels ", JSON.stringify(st["levels"]))
	_ok(bool(st["active"]), "the sea is drawn")
	var y22 := {}
	for y_v in (st["surge"] as Dictionary).get("years", []):
		if int((y_v as Dictionary)["year"]) == 2022:
			y22 = y_v
	_ok(not y22.is_empty() and int(y22["obs"]) > 8000, "2022's gauge record is read (%s observed hours)" % str(y22.get("obs", 0)))
	_ok(str(y22.get("tier", "")) == "measured", "the surge is measured")
	var lv: Dictionary = st["levels"]
	_ok(str(lv.get("flood_source", "")) == "NOS", "NOAA's flood levels (%s)" % str(lv.get("flood_source", "")))
	var model := svc.model()
	var msl := float(lv["msl"])
	var at := model.level_at(event_h) - msl
	print("coast-surge: sea at the event %.3f m about MSL (gauge %.3f), surge %+.3f m" % [at, OBS_M, svc.surge_at(event_h)])
	_ok(absf(at - OBS_M) < 0.02, "the sea replays the gauge (%.3f vs %.3f m)" % [at, OBS_M])
	_ok(svc.surge_at(event_h) > 0.3, "about 0.4 m of surge on the tide (%.2f m)" % svc.surge_at(event_h))
	var band := svc.flood_band_at(event_h)
	_ok(band in ["minor", "moderate", "major"], "a NOAA flood band is named (%s)" % band)

	# The hazard (extreme weather on, in memory).
	var gr := GameplayRulesImpl.from_tree(tree)
	var gr_was := gr.extreme_weather_enabled if gr != null else false
	if gr != null:
		gr.extreme_weather_enabled = true
	var ew := tree.root.get_node_or_null("ExtremeWeather")
	# The player's own hazard switches may have storm surge off (in memory only).
	var surge_pref_was := ExtremeWeatherPrefs.is_enabled("storm_surge")
	ExtremeWeatherPrefs.set_enabled("storm_surge", true)
	if ew != null:
		ew.call("invalidate")
		var smp: Dictionary = ew.call("_sample_at", event_h)
		print("coast-surge: hazard inputs twl %s minor %s (pref was %s, enabled %s)" % [
			str(smp.get("twl_m", "none")), str(smp.get("flood_minor_m", "none")), str(surge_pref_was),
			str(ew.call("is_enabled"))])
		var hz: Dictionary = ew.call("resolve_at", event_h)
		print("coast-surge: hazard ", str(hz.get("id", "")), " severity %.2f" % float(hz.get("severity", 0.0)))
		_ok(float(hz.get("severity", 0.0)) >= 0.35, "the storm-surge hazard is on (%.2f)" % float(hz.get("severity", 0.0)))
		var calm: Dictionary = ew.call("resolve_at", _abs_h(2022, 1, 7, 9.0))
		var surge_calm := svc.flood_band_at(_abs_h(2022, 1, 7, 9.0)).is_empty()
		_ok(surge_calm, "a calm hour four days later has no flood band")
		print("coast-surge: calm-hour severity %.2f" % float(calm.get("severity", 0.0)))

	# The plane at the level; the chip.
	await _settle(tree)
	var plane := svc.get("_plane") as MeshInstance3D
	var want := svc.level_at(event_h) - float(loader.get("_built_center_elev")) + WaterBuilder.SURFACE_OFFSET_M
	_ok(plane != null and absf(plane.position.y - want) < 0.01, "the plane stands at the surge level")
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 4000 and (svc.flood_chip() == null or str(svc.flood_chip().call("text")).is_empty()):
		await tree.process_frame
	var chip := svc.flood_chip()
	var chip_txt := str(chip.call("text")) if chip != null else ""
	print("coast-surge: chip says: ", chip_txt)
	_ok(chip_txt.find("flooding") >= 0, "the flood chip names the flooding")

	# Wet ground at the event: a chore there would wait.
	var wet_x := NAN
	var x := 0.0
	while x > -6000.0:
		if svc.wet_at(x, 0.0):
			wet_x = x
			break
		x -= 5.0
	_ok(not is_nan(wet_x) and svc.submersion_m(wet_x, 0.0, float(loader.call("_ground_height_at", wet_x, 0.0))) > 0.0,
		"seawater stands over the ground at the shore")
	var bridge_fn := Callable()
	var view := main.find_child("SystemGraphView", true, false)
	var bridge: Object = view.call("npc_population_bridge") if view != null and view.has_method("npc_population_bridge") else null
	if bridge != null and bridge.has_method("_sea_wet_fn"):
		bridge_fn = bridge.call("_sea_wet_fn", main)
	_ok(bridge_fn.is_valid() and bool(bridge_fn.call(wet_x, 0.0)), "the people's chore gate sees the wet spot")

	# The surge lane and the panel.
	var b := TimelineSeaChannels.bins_exact("sea_surge", model, 1.0, int(floor(event_h)) - 12, 24)
	var finite := 0
	for v in (b["mean"] as PackedFloat32Array):
		if is_finite(v):
			finite += 1
	_ok(finite == 24, "a day of surge-lane bins")
	var panel := main.find_child("CoastPanel", true, false)
	if panel != null:
		panel.call("bind", loader)
		panel.call("_refresh_labels")
		var txt := str((panel.get("_surge_lbl") as Label).text)
		print("coast-surge: panel says: ", txt.replace("\n", " | "))
		_ok(txt.find("Storm surge now") >= 0 and txt.find("Flood levels") >= 0, "the panel reads the surge and flood levels")
	else:
		_ok(false, "the Sea and tides panel")

	# Shots, then surge off.
	var ui := main.get_node_or_null("UILayer")
	var cam := Camera3D.new()
	cam.far = 40000.0
	main.add_child(cam)
	cam.make_current()
	var gy := float(loader.call("_ground_height_at", wet_x + 80.0, 0.0))
	cam.global_position = Vector3(wet_x + 420.0, gy + 160.0, 260.0)
	cam.look_at(Vector3(wet_x - 200.0, gy - 5.0, -80.0), Vector3.UP)
	await _shot(tree, main, "surge_on")
	if ui is CanvasLayer:
		(ui as CanvasLayer).visible = false
	await _shot(tree, main, "surge_on_clean")
	svc.set_surge(false)
	await _settle(tree)
	var off := svc.model().level_at(event_h) - msl
	print("coast-surge: surge off, sea %.3f m about MSL" % off)
	_ok(at - off > 0.3, "surge off lowers the sea by the surge (%.2f m)" % (at - off))
	await _shot(tree, main, "surge_off_clean")
	svc.set_surge(true)
	if ui is CanvasLayer:
		(ui as CanvasLayer).visible = true
	cam.queue_free()
	if gr != null:
		gr.extreme_weather_enabled = gr_was
	ExtremeWeatherPrefs.set_enabled("storm_surge", surge_pref_was)
	if ew != null:
		ew.call("invalidate")
	print("coast-surge: %d passed, %d failed — %s" % [_pass, _fail, "PASS" if _fail == 0 else "FAIL"])
	return {"ok": _fail == 0}


func _shot(tree: SceneTree, main: Node, name: String) -> void:
	await _settle(tree)
	for _f in 20:
		await tree.process_frame
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _settle(tree: SceneTree) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 300:
		await tree.process_frame


func _abs_h(y: int, m: int, d: int, hour: float) -> float:
	var dim := [31, 29 if (y % 4 == 0 and y % 100 != 0) or y % 400 == 0 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	var doy := d
	for k in m - 1:
		doy += int(dim[k])
	var yy := y - 1
	var days := 365 * yy + yy / 4 - yy / 100 + yy / 400 + doy - 1
	return float(days) * 24.0 + hour
