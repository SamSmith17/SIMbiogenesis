extends RefCounted

## F-048 slice 10 on a real world (sandbox): the Real storms block of Settings -> Extreme Weather -> Storms.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/real_storms_check.gd -Label real_storms -Timeout 900
##   (and with -UserArgs @("--window-size=1280x720"))
## REAL clicks pick Hurricane Michael from the Famous list and move it over the site, then (when the
## archive has a real storm near the site) add the best near one on its real day. The wind at the site
## at the closest hour is read from the weather and compared with the record. Nothing is destroyed. The
## extreme-weather switch, the clock and the world's storm list are put back.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _dir := "user://screenshots/real_storms"


func _ok(cond: bool, what: String) -> void:
	print("real-storms %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _shot(main: Node, name: String) -> void:
	DirAccess.make_dir_recursive_absolute(_dir)
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _click(vp: Viewport, tree: SceneTree, c: Control) -> void:
	HI.mouse_move(vp, HI.center_of(c))
	await _frames(tree, 3)
	HI.click(vp, HI.center_of(c))
	await _frames(tree, 4)


## A real click on row `i` of an ItemList.
func _click_row(vp: Viewport, tree: SceneTree, l: ItemList, i: int) -> void:
	await _frames(tree, 6)
	var r := l.get_item_rect(i)
	var scr := l.get_global_transform() * (r.position + r.size * 0.5)
	HI.mouse_move(vp, scr)
	await _frames(tree, 3)
	HI.click(vp, scr)
	await _frames(tree, 4)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	var was_on: bool = gr.get("extreme_weather_enabled")
	var kept: Array = xw.call("storm_events")
	var scale0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	main.set("time_scale", 0.0)
	xw.call("set_storm_events", [])
	gr.set("extreme_weather_enabled", true)
	await _frames(tree, 10)

	var tl: Control = main.get_node("UILayer/TimelineUI")
	tl.call("_on_settings_pressed")
	var panel: Control = tl.get("_settings_panel")
	await _frames(tree, 8)
	panel.call("open_page", "Extreme Weather")
	await _frames(tree, 8)
	var rs: Control = panel.find_child("RealStormsPanel", true, false)
	_ok(rs != null, "the Real storms block is in the Storms section")
	if rs == null:
		return {"ok": false, "fails": _fails}
	_ok(StormArchive.available(), "the shipped index loads")
	await _frames(tree, 4)
	for n in ["rs_search", "rs_near", "rs_famous", "rs_summary", "rs_add_real", "rs_add_here", "rs_in_h"]:
		_ok(rs.find_child(n, true, false) != null, "control " + n + " is there")
	var famous: ItemList = rs.find_child("rs_famous", true, false)
	var near: ItemList = rs.find_child("rs_near", true, false)
	var empty: Label = rs.find_child("rs_empty", true, false)
	var near_rows: Array = rs.call("near_rows")
	if near_rows.is_empty():
		_ok(empty.visible and empty.text.contains("No tornado or tropical storm"), "nothing real near here: it says so plainly")
	else:
		_ok(near.item_count > 0, "the Near here list has rows (%d)" % near_rows.size())

	# Search narrows both lists.
	var search: LineEdit = rs.find_child("rs_search", true, false)
	await panel.reveal_control(search)
	var all_n := famous.item_count
	search.text = "michael"
	search.text_changed.emit("michael")
	await _frames(tree, 3)
	_ok(famous.item_count == 1 and all_n > 1, "searching 'michael' leaves one famous storm (of %d)" % all_n)

	# Pick Michael by a real click.
	await panel.reveal_control(famous)
	await _click_row(vp, tree, famous, 0)
	var sel: Dictionary = rs.call("selection")
	_ok(str(sel.get("id", "")) == "tc:AL142018", "a click selects Hurricane Michael")
	var text := str(rs.call("summary_text"))
	_ok(text.length() > 20 and text.contains("best-track"), "its sentence names the source: " + text.left(120))
	_shot(main, "01_michael")
	var real_b: Button = rs.find_child("rs_add_real", true, false)
	_ok(real_b.disabled, "'On its real day' is off for a storm that did not come here")

	# Move it here, in 6 hours.
	var inh := rs.find_child("rs_in_h", true, false)
	var slider := inh as HSlider
	if slider == null:
		slider = inh.find_children("*", "HSlider", true, false)[0] as HSlider
	if slider != null:
		slider.value = 6.0
	await _frames(tree, 3)
	var here_b: Button = rs.find_child("rs_add_here", true, false)
	await panel.reveal_control(here_b)
	await _click(vp, tree, here_b)
	var evs: Array = xw.call("storm_events")
	_ok(evs.size() == 1 and str((evs[0] as Dictionary)["kind"]) == "hurricane", "a click adds a hurricane to the world's list")
	var site := SiteCentre.xz(main)
	if evs.size() == 1:
		var ev: Dictionary = evs[0]
		var arrive := h0 + 6.0
		_ok(ev.has("life") and str(ev["source"]) == "transplant", "it carries Michael's life and says it was moved")
		var st := StormEvent.state_at(ev, arrive)
		_ok(Vector2(float(st["x"]) - site.x, float(st["z"]) - site.y).length() < 2000.0,
			"at the hour asked its landfall point is over the site")
		# The weather at the site at the closest hour agrees with the record.
		var sm := StormPlan.summary(ev, site)
		var fld := StormEvent.field_at(ev, site.x, site.y, float(sm["peak_h"]))
		var want := (fld["wind"] as Vector2).length()
		main.call("set_absolute_hours", float(sm["peak_h"]))
		await _frames(tree, 6)
		var ws: Node = main.get_node("/root/WeatherService")
		var dt: Dictionary = (main.get("clock") as CelestialClock).abs_hours_to_date(float(sm["peak_h"]))
		var got := float(ws.call("wind_speed_ms", int(dt["month"]), int(dt["day"]), float(dt["day_time"]), int(dt["year"])))
		_ok(absf(got - want) < maxf(2.0, want * 0.15), "the world's wind at the closest hour is the record's (%.1f vs %.1f m/s)" % [got, want])
		_shot(main, "02_at_peak")
		main.call("set_absolute_hours", h0)
	var audit := UiAudit.run(vp)
	print("real-storms: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 1)) == 0, "UiAudit: 0 errors")

	# A real one near the site, on its real day.
	xw.call("set_storm_events", [])
	search.text = ""
	search.text_changed.emit("")
	await _frames(tree, 3)
	near_rows = rs.call("near_rows")
	if near_rows.is_empty():
		print("real-storms: nothing in the archive passed near this site: the real-day case is skipped")
	else:
		var best: Dictionary = near_rows[0]
		await panel.reveal_control(near)
		await _click_row(vp, tree, near, 0)
		_ok(str((rs.call("selection") as Dictionary).get("id", "")) == str(best["id"]), "the best near storm is selected: " + str(best["name"]))
		_ok(not real_b.disabled, "'On its real day' is on for it")
		await panel.reveal_control(real_b)
		await _click(vp, tree, real_b)
		evs = xw.call("storm_events")
		_ok(evs.size() == 1 and str((evs[0] as Dictionary)["source"]) == "replay", "it is added as a replay")
		var goto_b: Button = rs.find_child("rs_goto", true, false)
		_ok(goto_b.visible, "Go to it shows")
		await panel.reveal_control(goto_b)
		await _click(vp, tree, goto_b)
		if evs.size() == 1:
			var sm2 := StormPlan.summary(evs[0], SiteCentre.xz(main))
			var target := float(sm2["first_h"]) if bool(sm2["hits"]) else StormEvent.start_h(evs[0])
			_ok(absf(float(main.call("get_absolute_hours")) - target) < StormPlan.WATCH_LEAD_H + 1.0, "the clock moved to just before it")
		_shot(main, "03_real_day")

	# The gauge's real floods (needs the network; skipped with a note without it).
	var fp: Node = panel.find_child("FloodPanel", true, false)
	fp.set("_kind", "flood")
	fp.call("_show_rows")
	fp.call("_ask_peaks")
	for _i in 60:
		if not (fp.call("peaks") as Array).is_empty():
			break
		await tree.create_timer(0.5).timeout
	var pk: Array = fp.call("peaks")
	if pk.is_empty():
		print("real-storms: no gauge answered here: the real floods are skipped")
	else:
		print("real-storms: the gauge's biggest flood %s, %.1f ft" % [str((pk[0] as Dictionary)["date"]), float((pk[0] as Dictionary)["stage_ft"])])
		fp.call("pick_peak", 0)
		for _i in 60:
			if not (fp.call("preview") as Dictionary).is_empty():
				break
			await tree.create_timer(0.5).timeout
		var fev: Dictionary = fp.call("preview")
		_ok(not fev.is_empty() and str(fev["kind"]) == "gauge", "picking it gives a flood: " + str(fp.call("summary_text")))
		await panel.reveal_control(fp.find_child("fl_peaks_box", true, false))
		await _frames(tree, 6)
		_shot(main, "04_real_flood")
		_ok(int(UiAudit.run(vp).get("errors", 1)) == 0, "UiAudit with the floods: 0 errors")
	panel.call("close")
	main.set("time_scale", scale0)
	main.call("set_absolute_hours", h0)
	xw.call("set_storm_events", kept)
	gr.set("extreme_weather_enabled", was_on)
	await _frames(tree, 4)
	print("real-storms done: %d FAILURE(S)" % _fails.size() if not _fails.is_empty() else "real-storms done: all PASS")
	return {"ok": _fails.is_empty(), "fails": _fails}
