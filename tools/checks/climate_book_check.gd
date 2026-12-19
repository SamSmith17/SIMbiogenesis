extends RefCounted

## The Climate Record Book on a real world, with REAL clicks (sandbox, network
## the first time; at 720 too with -UserArgs @("--window-size=1280x720")):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/climate_book_check.gd -Label climate_book -Timeout 900
## The book opens and its numbers LOAD (the bug of 2026-12-19: one 86-year
## request that timed out); record tiles, the warming stripes, rain and snow,
## hot and frosty days and the typical year are filled; a hover reads a year;
## the old record-breaking days chart still has its bars; UiAudit; a real
## click on a record tile opens the Site Report playing that day. Shots under
## screenshots\climate_book\.

const NAME := "climatebook"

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


func _wait(secs: float) -> void:
	await _tree.create_timer(secs, true, false, true).timeout


func _mid(c: Control) -> Vector2:
	return c.get_global_transform_with_canvas() * (c.size * 0.5)


func run(main: Node, _harness: Node) -> Dictionary:
	_tree = main.get_tree()
	_vp = main.get_viewport()
	_dir = ProjectSettings.globalize_path("user://screenshots/climate_book")
	DirAccess.make_dir_recursive_absolute(_dir)
	await _frames(30)
	var tl: Node = main.get_node_or_null("UILayer/TimelineUI")
	if not _ok(tl != null, "the timeline is there"):
		return _done()
	var h0 := float(main.call("get_absolute_hours"))
	var ts0 := float(main.get("time_scale"))
	main.set("time_scale", 0.0)
	tl.call("_on_record_book_pressed")
	var book: Control = tl.get("_record_book_panel")
	if not _ok(book != null and bool(book.call("is_open")), "the book opens"):
		return _done()
	var ws := main.get_node_or_null("/root/WeatherService")
	var ca := main.get_node_or_null("/root/ClimateArchive")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 120000 and not bool(ws.call("has_records")):
		await _wait(0.5)
	_ok(bool(ws.call("has_records")), "the records load (%.0f s)" % ((Time.get_ticks_msec() - t0) / 1000.0))
	await _shot("01_loading")
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 300000 and not bool((ca.call("progress") as Dictionary).get("complete", false)):
		await _wait(1.0)
	_ok(bool((ca.call("progress") as Dictionary).get("complete", false)), "every decade arrives (%.0f s)" % ((Time.get_ticks_msec() - t0) / 1000.0))
	await _frames(20)
	var cs: Dictionary = book.call("climate_state")
	print("%s: %s" % [NAME, str(cs["summary"])])
	_ok(int(cs["rows"]) >= 80, "a row for every year since 1940 (%d)" % int(cs["rows"]))
	_ok(bool((cs["trend"] as Dictionary).get("ok", false)), "a temperature trend (%.2f °C a decade)" % float((cs["trend"] as Dictionary).get("per_decade", 0.0)))
	_ok(int(cs["tiles"]) >= 5, "record tiles (%d that can be shown)" % int(cs["tiles"]))
	_ok(int(cs["normals_years"]) == 30, "the typical year is 1991 to 2020 (%d years)" % int(cs["normals_years"]))
	_ok(str(cs["summary"]).length() > 40, "the summary has words")
	_ok(not str(cs["status"]).begins_with("Loading"), "the loading line is gone")
	var yb: Dictionary = ws.call("compute_yearbook")
	_ok(yb.size() >= 80, "the record-breaking days chart has its years (%d)" % yb.size())
	await _shot("02_top")
	var audit := UiAudit.run(_vp)
	print("%s: audit: %s" % [NAME, UiAudit.summary_line(audit)])
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit: no errors")
	# A hover on the stripes reads a year.
	var stripes: Control = book.find_child("chart_stripes", true, false)
	if _ok(stripes != null, "the stripes chart is there"):
		await HarnessInput.mouse_move(_vp, _mid(stripes))
		await _frames(6)
		_ok((book.get("_clim_hover") as Dictionary).has("stripes"), "a hover on the stripes is taken")
		await _shot("03_hover")
	var page: ScrollContainer = book.get("_page")
	page.scroll_vertical = 100000
	await _frames(10)
	await _shot("04_bottom")
	page.scroll_vertical = 0
	await _frames(6)

	# A real click on the hottest day: the Site Report opens and plays it.
	var tile: Button = book.call("climate_tile", "hot_ever")
	if _ok(tile != null and tile.is_visible_in_tree(), "the hottest-day tile is on screen"):
		var p := _mid(tile)
		await HarnessInput.mouse_move(_vp, p)
		await _frames(3)
		await HarnessInput.click(_vp, p)
		await _frames(10)
		_ok(not bool(book.call("is_open")), "the book closes")
		var sr: Control = tl.get("_site_report_panel")
		_ok(sr != null and bool(sr.call("is_open")), "the Site Report opens")
		var view: Control = sr.call("site_view") if sr != null else null
		t0 = Time.get_ticks_msec()
		while view != null and Time.get_ticks_msec() - t0 < 240000 and str((view.call("event_state") as Dictionary)["id"]) != "hot_ever":
			await _wait(0.5)
		_ok(view != null and str((view.call("event_state") as Dictionary)["id"]) == "hot_ever", "and plays the hottest day")
		await _wait(2.0)
		await _shot("05_played_in_site_report")
		if sr != null:
			sr.call("close")
		await _frames(10)
	_ok(absf(float(main.call("get_absolute_hours")) - h0) < 0.01, "the clock is where it was")
	main.set("time_scale", ts0)
	return _done()


func _done() -> Dictionary:
	for f in _fails:
		print("%s: failed: %s" % [NAME, f])
	return {"ok": _fails.is_empty(), "passed": _n - _fails.size(), "failed": _fails.size()}
