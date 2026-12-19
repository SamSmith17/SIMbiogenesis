extends RefCounted

## The Site Report's records and their replay, with REAL clicks (sandbox,
## network the first time for the climate record; at 720 too with
## -UserArgs @("--window-size=1280x720")):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/site_records_check.gd -Label site_records -Timeout 900
## The climate record loads decade by decade; the records section fills with
## cards for this year and since 1940; a real click on a card replays that day
## in the site view (the clock held on that day, a sky, the wind, the caption,
## the hours of the day); "Back to today" and closing the report hand the
## clock, the sky and the wind back exactly; UiAudit. Shots under
## screenshots\site_records\.

const NAME := "siterecords"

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


func _wait(secs: float) -> void:
	await _tree.create_timer(secs, true, false, true).timeout


func run(main: Node, _harness: Node) -> Dictionary:
	_tree = main.get_tree()
	_vp = main.get_viewport()
	_dir = ProjectSettings.globalize_path("user://screenshots/site_records")
	DirAccess.make_dir_recursive_absolute(_dir)
	main.set("day_time", 13.0)
	await _frames(30)
	var tl: Node = main.get_node_or_null("UILayer/TimelineUI")
	if not _ok(tl != null, "the timeline is there"):
		return _done()
	var ts0 := float(main.get("time_scale"))
	main.set("time_scale", 0.0)
	var h0 := float(main.call("get_absolute_hours"))
	tl.call("_on_site_report_pressed")
	var panel: Control = tl.get("_site_report_panel")
	if not _ok(panel != null and bool(panel.call("is_open")), "the report opens"):
		return _done()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 240000:
		await _wait(0.5)
		if panel.get("_data") != null and not (panel.get("_progress_overlay") as Control).visible:
			break

	# --- the climate record arrives
	var ca := main.get_node_or_null("/root/ClimateArchive")
	if not _ok(ca != null, "the climate archive service is there"):
		return _done()
	t0 = Time.get_ticks_msec()
	var st: Dictionary = {}
	while Time.get_ticks_msec() - t0 < 120000:
		await _wait(0.5)
		st = panel.call("records")
		if bool(st.get("ok", false)):
			break
	if not _ok(bool(st.get("ok", false)), "records show within %.0f s (%s)" % [(Time.get_ticks_msec() - t0) / 1000.0, str((ca.call("progress") as Dictionary).get("words", ""))]):
		return _done()
	# Let the rest of the decades land (cached after the first run).
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 300000 and not bool((ca.call("progress") as Dictionary).get("complete", false)):
		await _wait(1.0)
	var pr: Dictionary = ca.call("progress")
	_ok(bool(pr.get("complete", false)), "the whole record loads (%d of %d decades, %.0f s)" % [int(pr.get("done", 0)), int(pr.get("total", 0)), (Time.get_ticks_msec() - t0) / 1000.0])
	await _frames(10)
	st = panel.call("records")
	var ever: Array = st.get("ever", [])
	var ylist: Array = st.get("year_list", [])
	_ok(int(st.get("first_year", 0)) == 1940 if bool(pr.get("complete", false)) else true, "the record starts in 1940 (%d)" % int(st.get("first_year", 0)))
	var kinds := {}
	for e_v in ever:
		kinds[str((e_v as Dictionary)["kind"])] = e_v
		print("%s   ever %-18s %-12s %s %s" % [NAME, str(e_v["title"]), str(e_v["shown"]), str(e_v["when"]), str(e_v["note"])])
	for e_v in ylist:
		print("%s   year %-18s %-12s %s %s" % [NAME, str(e_v["title"]), str(e_v["shown"]), str(e_v["when"]), str(e_v["note"])])
	_ok(kinds.has("hot") and kinds.has("cold") and kinds.has("rain") and (kinds.has("gust") or kinds.has("wind")), "hottest, coldest, wettest and windiest are there (%d ever, %d this year)" % [ever.size(), ylist.size()])
	_ok(ylist.size() >= 4, "this year's list has entries")
	if kinds.has("hot") and kinds.has("cold"):
		_ok(float(kinds["hot"]["value"]) > float(kinds["cold"]["value"]) + 15.0, "the hottest day is far above the coldest night")
	var sec: Control = panel.find_child("section_records", true, false)
	_ok(sec != null, "the Records section is in the report")
	panel.call("scroll_to_section", "records")
	await _wait(0.6)
	await _shot("01_records")

	# --- replay: a real click on the hottest day
	var view: Control = panel.call("site_view")
	var sky := main.get_node_or_null("CloudSky")
	var wind := main.get_node_or_null("/root/VegetationWindDriver")
	var order := ["hot_ever", "rain_ever", "gust_ever", "wind_ever", "snow_ever", "cold_ever"]
	var shot_i := 2
	for id in order:
		var b: Button = panel.call("record_button", id)
		if b == null:
			continue
		panel.call("scroll_to_section", "records")
		await _wait(0.5)
		(panel.get("_scroll") as ScrollContainer).ensure_control_visible(b)
		await _frames(4)
		await _click(b)
		await _wait(1.2)
		var es: Dictionary = view.call("event_state")
		_ok(str(es["id"]) == id, "a click on %s replays it" % id)
		_ok(bool(es["claimed"]), "%s: the clock is held for the replay" % id)
		_ok(bool(es["bar"]), "%s: the caption shows" % id)
		var e: Dictionary = {}
		for e_v in ever:
			if str((e_v as Dictionary)["id"]) == id:
				e = e_v
		# The clock stands on that day of the year.
		var date: Array = e.get("date", [])
		if date.size() == 3:
			_ok(int(main.get("month")) == int(date[1]) and (int(main.get("day")) == int(date[2]) or int(date[1]) == 2), "%s: the clock is on %d/%d (%d/%d)" % [id, int(date[1]), int(date[2]), int(main.get("month")), int(main.get("day"))])
		if sky != null:
			_ok(bool(sky.call("is_forced")), "%s: the sky is set for the day" % id)
		if wind != null:
			_ok(bool((wind.call("state") as Dictionary).get("override", false)), "%s: the wind is set for the day" % id)
		# The hours of the day arrive.
		var th := Time.get_ticks_msec()
		while Time.get_ticks_msec() - th < 30000 and not bool((view.call("event_state") as Dictionary)["hourly"]):
			await _wait(0.5)
		_ok(bool((view.call("event_state") as Dictionary)["hourly"]), "%s: the day's hours load" % id)
		var hour_a := float((view.call("event_state") as Dictionary)["hour"])
		await _wait(3.0)
		var hour_b := float((view.call("event_state") as Dictionary)["hour"])
		_ok(absf(hour_b - hour_a) > 0.2, "%s: the day moves (%.1f h to %.1f h)" % [id, hour_a, hour_b])
		await _shot("%02d_replay_%s" % [shot_i, id])
		shot_i += 1
		if id == "hot_ever":
			var audit := UiAudit.run(_vp)
			print("%s: audit: %s" % [NAME, UiAudit.summary_line(audit)])
			_ok(int(audit.get("errors", 0)) == 0, "UiAudit while a record plays")

	# --- back to today
	var stop: Button = view.find_child("event_stop", true, false)
	if _ok(stop != null and stop.is_visible_in_tree(), "Back to today is on screen"):
		await _click(stop)
		await _wait(0.5)
	var es2: Dictionary = view.call("event_state")
	_ok(str(es2["id"]) == "" and not bool(es2["claimed"]), "the replay ends")
	_ok(absf(float(main.call("get_absolute_hours")) - h0) < 0.01, "the clock is back where it was (%.3f h off)" % absf(float(main.call("get_absolute_hours")) - h0))
	if sky != null:
		_ok(not bool(sky.call("is_forced")), "the sky is handed back")
	if wind != null:
		_ok(not bool((wind.call("state") as Dictionary).get("override", false)), "the wind is handed back")
	var xw := main.get_node_or_null("/root/ExtremeWeather")
	if xw != null:
		_ok(not bool(xw.call("has_forced")), "no weather preview is left on")
	_ok(str(main.call("clock_hold_owner")) == "" if main.has_method("clock_hold_owner") else true, "nothing holds the clock")

	# --- closing mid-replay also hands everything back
	var b2: Button = panel.call("record_button", "hot_ever")
	if b2 != null:
		panel.call("play_record", "hot_ever")
		await _wait(1.0)
		panel.call("close")
		await _frames(10)
		_ok(absf(float(main.call("get_absolute_hours")) - h0) < 0.01, "closing the report mid-replay puts the clock back")
		_ok(sky == null or not bool(sky.call("is_forced")), "and the sky")
	else:
		panel.call("close")
	main.set("time_scale", ts0)
	await _frames(10)
	return _done()


func _done() -> Dictionary:
	for f in _fails:
		print("%s: failed: %s" % [NAME, f])
	return {"ok": _fails.is_empty(), "passed": _n - _fails.size(), "failed": _fails.size()}
