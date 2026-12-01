extends RefCounted

## The Coast on a real world (sandbox, read-only; F-005 Phase 1 + 1b):
## the sea service finds the ocean and a NOAA station, the seabed sits under
## the DEM's flat sea, the plane stands at TwlModel.level_at at six instants
## of a spring-tide day, the wet edge on a beach transect moves seaward from
## high water to low, scrubbing back puts the level back, a sea lane has bins,
## the Terrain options "Sea and tides" panel reads the station; shots at
## higher high water and lower low water under screenshots\coast\.
##
##   tools\harness.ps1 -World newport -RunScript res://tools/checks/coast_check.gd -Label coast -Timeout 1500

var _dir := "user://screenshots/coast"
var _pass := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
		print("coast-check: PASS ", what)
	else:
		_fail += 1
		print("coast-check: FAIL ", what)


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
	var svc: SeaLevelService = loader.call("coast")
	_ok(svc != null, "the coast service exists")
	# Wait for the tide and the reach mask (network the first time).
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 180000:
		var st0 := svc.status()
		if bool(st0["active"]) and bool(st0["spill_ready"]) and str(st0["status"]) != "loading":
			break
		await tree.process_frame
	var st := svc.status()
	print("coast-check: status ", JSON.stringify(st))
	_ok(bool(st["sea"]), "the ocean mask found sea")
	_ok(bool(st["active"]), "the sea is drawn")
	_ok(str(st["source"]) == "coops", "the tide comes from a NOAA station (%s)" % str(st["source"]))
	_ok(str((st["station"] as Dictionary).get("id", "")) == "9435380", "South Beach is the station")
	_ok(bool(st["seabed"]), "a seabed under the DEM's flat sea")
	_ok(bool(st["spill_ready"]), "the reach mask is ready")
	var centre := float(loader.get("_built_center_elev"))
	# The seabed: well below MLLW a kilometre off the beach.
	var lv: Dictionary = st["levels"]
	var g_off := float(loader.call("_ground_height_at", -3500.0, 0.0)) + centre
	_ok(g_off < float(lv.get("mllw", 0.0)) - 1.0, "ground 3.5 km west is under lower low water (%.2f m)" % g_off)
	var plane := svc.get("_plane") as MeshInstance3D
	_ok(plane != null and is_instance_valid(plane) and plane.visible, "the sea plane stands")

	# A spring-tide day: 2026-06-15 (new moon).
	var clock: Object = main.get("clock")
	clock.call("set_absolute_hours", _abs_h(2026, 6, 15, 0.0))
	await tree.process_frame
	var model := svc.model()
	var day0 := _abs_h(2026, 6, 15, 0.0)
	var hi_h := NAN
	var hi_m := -INF
	var lo_h := NAN
	var lo_m := INF
	var h := day0
	while h < day0 + 24.0:
		var v := model.level_at(h)
		if v > hi_m:
			hi_m = v
			hi_h = h
		if v < lo_m:
			lo_m = v
			lo_h = h
		h += 0.1
	print("coast-check: spring day higher high %.2f m at %.1f h, lower low %.2f m at %.1f h" % [
		hi_m, hi_h - day0, lo_m, lo_h - day0])
	_ok(hi_m - lo_m > 2.0, "a spring range over 2 m (%.2f m)" % (hi_m - lo_m))
	var worst := 0.0
	for k in 6:
		var at := day0 + 4.0 * float(k) + 1.3
		clock.call("set_absolute_hours", at)
		await _settle(tree)
		var want := svc.level_at(at) - centre + WaterBuilder.SURFACE_OFFSET_M
		worst = maxf(worst, absf(plane.position.y - want))
	_ok(worst < 0.01, "the plane follows level_at at six instants (worst %.3f m)" % worst)

	# The wet edge on a transect west from the site.
	var edge_hi := _wet_edge(svc, loader, hi_m)
	var edge_lo := _wet_edge(svc, loader, lo_m)
	print("coast-check: wet edge at higher high %.0f m, at lower low %.0f m" % [edge_hi, edge_lo])
	_ok(not is_nan(edge_hi) and not is_nan(edge_lo), "the transect meets the sea")
	_ok(edge_lo < edge_hi - 2.0, "the water edge moves seaward from high to low (%.0f m)" % (edge_hi - edge_lo))

	# Scrub: back to the high, then the low.
	clock.call("set_absolute_hours", lo_h)
	await _settle(tree)
	var y_lo := plane.position.y
	clock.call("set_absolute_hours", hi_h)
	await _settle(tree)
	_ok(plane.position.y - y_lo > 2.0, "scrubbing back raises the sea again")

	# The sea lane.
	var b := TimelineSeaChannels.bins_exact("sea_twl", model, 0.5, int(floor(day0 / 0.5)), 48)
	var mean: PackedFloat32Array = b["mean"]
	var finite := 0
	for v in mean:
		if is_finite(v):
			finite += 1
	_ok(finite == 48, "a day of sea-lane bins")

	# The Terrain options panel.
	var panel := main.find_child("CoastPanel", true, false)
	_ok(panel != null, "Terrain options has a Sea and tides block")
	if panel != null:
		panel.call("bind", loader)
		panel.call("_refresh_labels")
		var txt := str((panel.get("_status_lbl") as Label).text)
		print("coast-check: panel says: ", txt)
		_ok(txt.find("9435380") >= 0, "the panel names the station")

	# Shots: the beach from eye height looking west, and an aerial.
	var ui := main.get_node_or_null("UILayer")
	if ui is CanvasLayer:
		(ui as CanvasLayer).visible = false
	var cam := Camera3D.new()
	cam.far = 40000.0
	main.add_child(cam)
	cam.make_current()
	# Shots in daylight: the day's highest and lowest water between 08 and 19 h.
	var dhi := day0 + 8.0
	var dlo := day0 + 8.0
	var hh := day0 + 8.0
	while hh < day0 + 19.0:
		if model.level_at(hh) > model.level_at(dhi):
			dhi = hh
		if model.level_at(hh) < model.level_at(dlo):
			dlo = hh
		hh += 0.1
	print("coast-check: daylight high %.2f m at %.1f h, low %.2f m at %.1f h" % [
		model.level_at(dhi), dhi - day0, model.level_at(dlo), dlo - day0])
	for pair in [["high", dhi], ["low", dlo]]:
		clock.call("set_absolute_hours", float(pair[1]))
		await _settle(tree)
		var ex := edge_hi
		var gy := float(loader.call("_ground_height_at", ex + 60.0, 0.0))
		for view in [["eye", Vector3(ex + 60.0, gy + 1.7, 0.0), Vector3(ex - 400.0, gy, 0.0)],
				["aerial", Vector3(ex + 500.0, gy + 260.0, 300.0), Vector3(ex - 300.0, gy - 5.0, -100.0)]]:
			cam.global_position = view[1]
			cam.look_at(view[2], Vector3.UP)
			for _f in 24:
				await tree.process_frame
			var img := main.get_viewport().get_texture().get_image()
			img.save_png("%s/%s_%s.png" % [_dir, str(pair[0]), str(view[0])])
	cam.queue_free()
	if ui is CanvasLayer:
		(ui as CanvasLayer).visible = true
	print("coast-check: %d passed, %d failed — %s" % [_pass, _fail, "PASS" if _fail == 0 else "FAIL"])
	return {"ok": _fail == 0}


## The plane is moved on a 0.1 s tick: wait a little real time.
func _settle(tree: SceneTree) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 250:
		await tree.process_frame


## The first x (m, going west from the site along z = 0) where the sea stands
## at `level`; NAN when none within 6 km.
func _wet_edge(svc: SeaLevelService, _loader: Node, level: float) -> float:
	var x := 0.0
	while x > -6000.0:
		if svc.wet_at_level(x, 0.0, level):
			return x
		x -= 5.0
	return NAN


func _abs_h(y: int, m: int, d: int, hour: float) -> float:
	var dim := [31, 29 if (y % 4 == 0 and y % 100 != 0) or y % 400 == 0 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	var doy := d
	for k in m - 1:
		doy += int(dim[k])
	var yy := y - 1
	var days := 365 * yy + yy / 4 - yy / 100 + yy / 400 + doy - 1
	return float(days) * 24.0 + hour
