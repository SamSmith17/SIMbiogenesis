extends RefCounted

## The Site Report on a real world, with REAL clicks (sandbox; at 720 too with
## -UserArgs @("--window-size=1280x720")):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/site_report_check.gd -Label site_report -Timeout 900
## The timeline's button opens it; the year is worked out; all four sources are
## rated; the site view draws the world itself with the wind rose over it and
## the game's own 3D stands down; the layer chips, a month button and a rating
## card are clicked; the terrain reading has relief and (where the map has
## them) streams; the packing and time-use cards are gone; UiAudit; closing
## hands the 3D back. Shots under screenshots\site_report\.

const NAME := "sitereport"

var _fails: Array = []
var _n := 0
var _dir := ""
var _tree: SceneTree
var _vp: Viewport


func _ok(cond: bool, what: String) -> bool:
	_n += 1
	print("%s %s: %s" % [NAME, "PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)
	return cond


func _frames(k: int) -> void:
	for _i in k:
		await _tree.process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	_vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _mid(c: Control) -> Vector2:
	return c.get_global_transform_with_canvas() * (c.size * 0.5)


func _click(c: Control) -> void:
	var p := _mid(c)
	await HarnessInput.mouse_move(_vp, p)
	await _frames(3)
	await HarnessInput.click(_vp, p)
	await _frames(6)


func run(main: Node, _harness: Node) -> Dictionary:
	_tree = main.get_tree()
	_vp = main.get_viewport()
	_dir = ProjectSettings.globalize_path("user://screenshots/site_report")
	DirAccess.make_dir_recursive_absolute(_dir)
	main.set("day_time", 13.0)
	await _frames(30)
	var tl: Node = main.get_node_or_null("UILayer/TimelineUI")
	if not _ok(tl != null, "the timeline is there"):
		return _done()
	var was_3d_off := _tree.root.disable_3d
	tl.call("_on_site_report_pressed")
	var panel: Control = tl.get("_site_report_panel")
	if not _ok(panel != null and bool(panel.call("is_open")), "the report opens"):
		return _done()

	# --- the year is worked out
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 240000:
		await _tree.create_timer(0.5, true, false, true).timeout
		if panel.get("_data") != null and not (panel.get("_progress_overlay") as Control).visible:
			break
	var d: SiteReportData = panel.get("_data")
	if not _ok(d != null, "the report is worked out (%.0f s)" % ((Time.get_ticks_msec() - t0) / 1000.0)):
		return _done()
	await _frames(100)

	# --- ratings
	var ratings: Dictionary = panel.call("ratings")
	_ok(ratings.size() == 4, "four sources are rated")
	for id in SitePotential.SOURCES:
		var r: Dictionary = ratings.get(id, {})
		print("%s: %s = %s (%s %s) %s" % [NAME, id, r.get("word", "?"), r.get("shown", "?"), r.get("unit", ""), r.get("line", "")])
		_ok(int(r.get("rating", -1)) >= 0, "%s has a rating: %s" % [id, r.get("word", "?")])
	_ok(d.solar_kwh_per_kwp > 300.0 and d.solar_kwh_per_kwp < 2600.0, "solar is in kWh per kW installed (%.0f)" % d.solar_kwh_per_kwp)
	_ok(d.wind_ref_kwh_per_kw.size() == 3 and d.wind_ref_kwh_per_kw[2] >= d.wind_ref_kwh_per_kw[0]
		and (d.wind_ref_kwh_per_kw[1] > 0.0 or d.wind_mean_speed_ms < 1.5),
		"wind is in kWh per kW, a taller tower no worse %s" % str(d.wind_ref_kwh_per_kw))
	_ok(d.windrose_monthly_freq.size() == 12 * d.windrose_sectors, "a wind rose per month")

	# --- the terrain reading
	var survey: Dictionary = panel.call("survey")
	var hydro: Dictionary = panel.call("hydro_result")
	_ok(bool(survey.get("known", false)) and float(survey.get("relief_m", 0.0)) > 0.5,
		"the land is read: %.0f m of relief in %.0f m" % [float(survey.get("relief_m", 0.0)), float(survey.get("radius_m", 0.0))])
	_ok((survey.get("profile", PackedVector2Array()) as PackedVector2Array).size() > 10, "a profile from the high point to the low")
	print("%s: streams %d, water bodies above %d, stream %.0f W, runoff %.0f W, stored %.0f kWh" % [NAME,
		(hydro.get("streams", []) as Array).size(), (hydro.get("bodies", []) as Array).size(),
		float(hydro.get("stream_w", 0.0)), float(hydro.get("runoff_w", 0.0)), float(hydro.get("stored_kwh", 0.0))])
	_ok(bool(hydro.get("known", false)) and float(hydro.get("power_w", -1.0)) >= 0.0, "hydro is assessed with no turbine placed")

	# --- the site view
	var view: Control = panel.call("site_view")
	var st: Dictionary = view.call("state")
	_ok(bool(st["active"]) and bool(st["has_world"]), "the site view draws the world (%s)" % str(st["viewport_size"]))
	_ok(str(st["layer"]) == "wind", "it opens on the wind rose")
	_ok(_tree.root.disable_3d, "the game's own 3D is not drawn under the report")
	await _frames(20)
	# The view's picture is not one flat colour.
	var world_vp := view.find_child("SiteReportWorld", true, false) as SubViewport
	if _ok(world_vp != null, "the view has its own viewport"):
		await RenderingServer.frame_post_draw
		var img := world_vp.get_texture().get_image()
		var lo := 1.0
		var hi := 0.0
		for i in 400:
			var c := img.get_pixel((i * 37) % img.get_width(), (i * 53) % img.get_height())
			lo = minf(lo, c.get_luminance())
			hi = maxf(hi, c.get_luminance())
		_ok(hi - lo > 0.05, "the world is in the picture (brightness %.2f to %.2f)" % [lo, hi])
	await _shot("01_wind")

	for l in ["sun", "water", "systems"]:
		var chip := view.find_child("layer_%s" % l, true, false) as Control
		if _ok(chip != null and chip.is_visible_in_tree(), "the %s chip is there" % l):
			await _click(chip)
			_ok(str((view.call("state") as Dictionary)["layer"]) == l, "a click shows the %s layer" % l)
			await _frames(30)
			await _shot("02_%s" % l)
	_ok(int((view.call("state") as Dictionary)["sun_paths"]) > 0, "the sun's paths are worked out")

	# A month.
	var wind_chip := view.find_child("layer_wind", true, false) as Control
	await _click(wind_chip)
	var mb := view.find_child("month_6", true, false) as Control
	if _ok(mb != null and mb.is_visible_in_tree(), "the month buttons are there"):
		await _click(mb)
		_ok(int((view.call("state") as Dictionary)["month"]) == 6, "a click picks July")
		_ok(int(panel.get("_sel_month")) == 6, "the charts follow the month")
		await _frames(40)
		await _shot("03_wind_july")
		var yb := view.find_child("month_-1", true, false) as Control
		if yb != null:
			await _click(yb)

	# Drag turns the view.
	var yaw0 := float((view.call("state") as Dictionary)["yaw"])
	var c0 := _mid(view)
	await HarnessInput.drag(_vp, c0, c0 + Vector2(140, 0))
	await _frames(4)
	_ok(absf(float((view.call("state") as Dictionary)["yaw"]) - yaw0) > 0.05, "a drag turns the view")

	# --- what is gone, what is there
	_ok(panel.find_child("TimeUseCard", true, false) == null, "no time-use card")
	_ok(panel.get("_packing_stat") == null, "no packing card")
	for sec in ["solar", "wind", "hydro", "biomass", "climate", "built"]:
		_ok(panel.find_child("section_%s" % sec, true, false) != null, "the %s section is there" % sec)

	await _frames(10)
	var audit := UiAudit.run(_vp)
	print("%s: audit top: %s" % [NAME, UiAudit.summary_line(audit)])
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit: no errors at the top")

	# --- a rating card scrolls to its section and switches the view
	var card := panel.find_child("rating_hydro", true, false) as Control
	var scroll: ScrollContainer = panel.get("_scroll")
	if _ok(card != null and card.is_visible_in_tree(), "the hydro rating is there"):
		await _click(card)
		await _tree.create_timer(0.8, true, false, true).timeout
		_ok(str((view.call("state") as Dictionary)["layer"]) == "water", "the hydro rating shows the water layer")
		_ok(scroll.scroll_vertical > 100, "and scrolls to its section (%d)" % scroll.scroll_vertical)
		await _shot("04_hydro_section")
		audit = UiAudit.run(_vp)
		print("%s: audit hydro: %s" % [NAME, UiAudit.summary_line(audit)])
		_ok(int(audit.get("errors", 0)) == 0, "UiAudit: no errors at the hydro section")
	for step in [["solar", "05_sun_section"], ["wind", "06_wind_section"], ["biomass", "07_biomass_climate"], ["built", "08_built"]]:
		panel.call("scroll_to_section", step[0])
		await _tree.create_timer(0.7, true, false, true).timeout
		await _shot(step[1])
	audit = UiAudit.run(_vp)
	print("%s: audit bottom: %s" % [NAME, UiAudit.summary_line(audit)])
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit: no errors at the bottom")

	# --- closing hands the world back
	await HarnessInput.key(_vp, KEY_ESCAPE)
	await _frames(6)
	_ok(not bool(panel.call("is_open")), "Esc closes it")
	_ok(_tree.root.disable_3d == was_3d_off, "the game's 3D is back as it was")
	_ok(not bool((view.call("state") as Dictionary)["has_world"]), "the view's viewport is freed")
	return _done()


func _done() -> Dictionary:
	for f in _fails:
		print("%s: failed: %s" % [NAME, f])
	return {"ok": _fails.is_empty(), "passed": _n - _fails.size(), "failed": _fails.size()}
