extends RefCounted

## F-048 slice 3 on a real world (sandbox): the Storms section of Settings ->
## Extreme Weather, the band on the timeline, "Watch it".
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/storm_panel_check.gd -Label storm_panel -Timeout 900
##   (and with -UserArgs @("--window-size=1280x720"))
## REAL clicks add a storm, watch it and remove it. The extreme-weather switch,
## the clock, its speed and the world's storm list are put back.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _dir := "user://screenshots/storm_panel"


func _ok(cond: bool, what: String) -> void:
	print("storm-panel %s: %s" % ["PASS" if cond else "FAIL", what])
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
	gr.set("extreme_weather_enabled", false)
	await _frames(tree, 10)

	var tl: Control = main.get_node("UILayer/TimelineUI")
	tl.call("_on_settings_pressed")
	var panel: Control = tl.get("_settings_panel")
	await _frames(tree, 8)
	panel.call("open_page", "Extreme Weather")
	await _frames(tree, 8)
	var sp: Control = panel.find_child("StormPanel", true, false)
	_ok(sp != null, "the Storms section is on the Extreme Weather page")
	if sp == null:
		return {"ok": false, "fails": _fails}

	# Off: it says so and offers the switch.
	var banner: Control = sp.find_child("storm_off_banner", true, false)
	var en: Button = sp.find_child("storm_enable", true, false)
	_ok(banner != null and banner.visible and en.visible, "extreme weather off: the banner and the switch show")
	await panel.reveal_control(en)
	await _click(vp, tree, en)
	_ok(bool(gr.get("extreme_weather_enabled")) and not en.visible, "a click on the switch turns it on")

	# Choices and the sentence.
	var from_row: Node = sp.find_child("storm_from", true, false)
	var peak_row: Node = sp.find_child("storm_peak", true, false)
	_ok(from_row != null and peak_row != null and sp.find_child("storm_arrive", true, false) != null
		and sp.find_child("storm_kind", true, false) != null, "the kind and its choices are there")
	(from_row as HSlider).value = 270.0
	(sp.find_child("storm_arrive", true, false) as HSlider).value = 3.0
	await _frames(tree, 3)
	var sent := str(sp.call("summary_text"))
	_ok(sent.contains("From the west") and sent.contains("Over the site"), "the sentence says when it is over the site: " + sent)
	var before := str(sp.call("summary_text"))
	(peak_row as HSlider).value = (peak_row as HSlider).value + 10.0
	await _frames(tree, 3)
	_ok(str(sp.call("summary_text")) != before, "a different peak wind changes the sentence")
	_shot(main, "01_panel")

	# Add by a real click.
	var add: Button = sp.find_child("storm_add", true, false)
	await panel.reveal_control(add)
	await _click(vp, tree, add)
	var ids: Array = sp.call("storm_ids")
	_ok(ids.size() == 1 and (xw.call("storm_events") as Array).size() == 1, "Add this storm puts it on the world's list")
	var id := str(ids[0]) if not ids.is_empty() else ""
	var row := sp.find_child("storm_row_" + id, true, false)
	_ok(row != null and sp.find_child("storm_watch_" + id, true, false) != null
		and sp.find_child("storm_goto_" + id, true, false) != null
		and sp.find_child("storm_remove_" + id, true, false) != null, "its row has Watch, Go to and Remove")
	_shot(main, "02_list")
	var audit := UiAudit.run(vp)
	print("storm-panel: ui audit — %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 1)) == 0, "UiAudit: 0 errors")

	# The band on the timeline, with the right hours.
	var ev: Dictionary = (xw.call("storm_events") as Array)[0]
	var site := SiteCentre.xz(main)
	var sm := StormPlan.summary(ev, site)
	panel.call("close")
	await _frames(tree, 4)
	main.call("set_absolute_hours", h0)
	tl.set("_storm_ms", -10000)
	(tl.get("_track") as Control).queue_redraw()
	await _frames(tree, 6)
	var hits: Array = tl.get("_storm_hits")
	_ok(hits.size() == 1 and str((hits[0] as Dictionary)["id"]) == id, "the storm is drawn on the timeline")
	var win: PackedFloat64Array = tl.call("_track_window")
	var tw := float((tl.get("_track") as Control).size.x)
	if hits.size() == 1:
		var hh: Dictionary = hits[0]
		var a := win[0] + float(hh["x0"]) / tw * win[1]
		var b := win[0] + float(hh["x1"]) / tw * win[1]
		_ok(absf(a - float(sm["first_h"])) < win[1] / tw * 7.0 and absf(b - float(sm["last_h"])) < win[1] / tw * 7.0,
			"its band runs from %.2f to %.2f h" % [a, b])
		_shot(main, "03_timeline")
		var track := tl.get("_track") as Control
		var local := Vector2((float(hh["x0"]) + float(hh["x1"])) * 0.5, (float(hh["y0"]) + float(hh["y1"])) * 0.5)
		var scr := track.get_global_transform() * local
		HI.mouse_move(vp, scr)
		await _frames(tree, 3)
		_ok(track.tooltip_text.contains("From the west"), "hovering it shows the sentence")
		HI.click(vp, scr)
		await _frames(tree, 4)
		var w := StormPlan.watch(ev, site)
		_ok(absf(float(main.call("get_absolute_hours")) - float(w["start_h"])) < 0.05,
			"a click on the band moves the clock to just before the storm")

	# Watch it by a real click.
	tl.call("_on_settings_pressed")
	await _frames(tree, 6)
	panel.call("open_page", "Extreme Weather")
	await _frames(tree, 6)
	var wb: Button = panel.find_child("storm_watch_" + id, true, false)
	main.set("time_scale", scale0 if scale0 > 0.0 else 0.01)
	var base0 := float(main.get("time_scale"))
	await panel.reveal_control(wb)
	await _click(vp, tree, wb)
	var watcher: Node = main.get_node_or_null("StormWatch")
	_ok(watcher != null and bool(watcher.call("is_running")), "Watch starts the watcher")
	_ok(not panel.visible, "and closes Settings")
	var wplan := StormPlan.watch(ev, site)
	_ok(absf(float(main.get("time_scale")) - float(wplan["time_scale"])) < 1e-6, "the clock runs at the watch speed")
	_ok(absf(float(main.call("get_absolute_hours")) - float(wplan["start_h"])) < 0.2, "from just before the storm")
	await _frames(tree, 30)
	_ok(float(main.call("get_absolute_hours")) > float(wplan["start_h"]), "and it is running")
	main.set("time_scale", 0.5)
	await _frames(tree, 4)
	_ok(not bool(watcher.call("is_running")), "picking a speed ends the watch")
	_ok(absf(float(main.get("time_scale")) - 0.5) < 1e-6, "and the player's speed stands")
	main.set("time_scale", base0)
	var why := StormWatch.start(main, ev, site)
	_ok(why.is_empty() and bool(watcher.call("is_running")), "watch again")
	main.call("set_absolute_hours", float(main.call("get_absolute_hours")) - 5.0)
	await _frames(tree, 4)
	_ok(not bool(watcher.call("is_running")) and absf(float(main.get("time_scale")) - base0) < 1e-6,
		"scrubbing ends it and hands the speed back")
	_ok(str(main.get("clock").get("claims").call("owner_of", "time_scale")) != "storm_watch", "no claim is left on the clock")

	# Remove by a real click.
	tl.call("_on_settings_pressed")
	await _frames(tree, 6)
	panel.call("open_page", "Extreme Weather")
	await _frames(tree, 6)
	var rm: Button = panel.find_child("storm_remove_" + id, true, false)
	await panel.reveal_control(rm)
	await _click(vp, tree, rm)
	_ok((xw.call("storm_events") as Array).is_empty(), "Remove takes it off the list")
	tl.set("_storm_ms", -10000)
	(tl.get("_track") as Control).queue_redraw()
	await _frames(tree, 6)
	_ok((tl.get("_storm_hits") as Array).is_empty(), "and off the timeline")
	panel.call("close")

	main.set("time_scale", scale0)
	main.call("set_absolute_hours", h0)
	xw.call("set_storm_events", kept)
	gr.set("extreme_weather_enabled", was_on)
	await _frames(tree, 4)
	print("storm-panel done: %d FAILURE(S)" % _fails.size() if not _fails.is_empty() else "storm-panel done: all PASS")
	return {"ok": _fails.is_empty(), "fails": _fails}
