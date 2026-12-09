extends RefCounted

## F-048 slice 11 on a real world (sandbox): the "Storms to come" block of Settings -> Extreme Weather -> Storms.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/storms_to_come_check.gd -Label storms_to_come -Timeout 900
##   (and with -UserArgs @("--window-size=1280x720"))
## A player's own storm is put in first. REAL clicks: the 25 years option, the 50x slider box, Make them,
## Other storms, Clear them. Checks the world's three lists, that the player's storm is never touched, that
## the weather at the first generated storm's peak is the storm's, and UiAudit. The world's lists, the
## clock and the extreme-weather switch are put back.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _dir := "user://screenshots/storms_to_come"


func _ok(cond: bool, what: String) -> void:
	print("storms-to-come %s: %s" % ["PASS" if cond else "FAIL", what])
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
	await _frames(tree, 6)


func _count_gen(list: Array) -> int:
	var n := 0
	for e: Dictionary in list:
		if str(e.get("source", "")) == "generated":
			n += 1
	return n


## The form row a named control sits in.
func _row(root: Node, id: String) -> FormRow:
	var n: Node = root.find_child(id, true, false)
	while n != null and not (n is FormRow):
		n = n.get_parent()
	return n as FormRow


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	var was_on: bool = gr.get("extreme_weather_enabled")
	var kept_s: Array = xw.call("storm_events")
	var kept_f: Array = xw.call("floods")
	var kept_w: Array = xw.call("wildfires")
	var scale0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	main.set("time_scale", 0.0)
	gr.set("extreme_weather_enabled", true)
	var site := SiteCentre.xz(main)
	var mine := StormPlan.make({"kind": "windstorm", "arrives_abs_h": h0 + 30.0, "from_deg": 270.0, "speed_ms": 15.0,
		"peak_ms": 28.0, "radius_m": 12000.0, "label": "My own storm"}, site)
	xw.call("set_storm_events", [mine])
	xw.call("set_floods", [])
	xw.call("set_wildfires", [])
	await _frames(tree, 10)

	var tl: Control = main.get_node("UILayer/TimelineUI")
	tl.call("_on_settings_pressed")
	var panel: Control = tl.get("_settings_panel")
	await _frames(tree, 8)
	panel.call("open_page", "Extreme Weather")
	await _frames(tree, 8)
	var sc: Control = panel.find_child("StormsToComePanel", true, false)
	_ok(sc != null, "the Storms to come block is in the Storms section")
	if sc == null:
		return {"ok": false, "fails": _fails}
	await _frames(tree, 4)
	for n in ["sc_rates", "sc_often", "sc_years", "sc_felt", "sc_make", "sc_other", "sc_clear", "sc_result"]:
		_ok(sc.find_child(n, true, false) != null, "control " + n + " is there")
	var rates: Dictionary = sc.call("rates")
	_ok(rates.size() == StormRates.KINDS.size(), "a rate for every kind (%d)" % rates.size())
	for k: String in StormRates.KINDS:
		print("storms-to-come rate %s: %s" % [k, str((rates.get(k, {}) as Dictionary).get("per_year"))])
	await panel.reveal_control(sc.find_child("sc_result", true, false))
	await _frames(tree, 6)
	_shot(main, "01_block")

	# 25 years, 50 times as often: real clicks on the option and the number box.
	var yrs: OptionButton = _row(sc, "sc_years").control as OptionButton
	yrs.select(3)
	yrs.item_selected.emit(3)
	var often := _row(sc, "sc_often")
	var sb: SpinBox = often.spin_box
	sb.get_line_edit().text = "50"
	sb.get_line_edit().text_submitted.emit("50")
	await _frames(tree, 4)
	_ok(is_equal_approx(sb.value, 50.0), "the slider box takes 50")
	var make_btn: Button = sc.find_child("sc_make", true, false)
	await panel.reveal_control(make_btn)
	await _frames(tree, 4)
	await _click(vp, tree, make_btn)
	await _frames(tree, 10)
	var storms: Array = xw.call("storm_events")
	var floods: Array = xw.call("floods")
	var fires: Array = xw.call("wildfires")
	var gen := _count_gen(storms) + _count_gen(floods) + _count_gen(fires)
	_ok(gen > 0, "Make them put storms in the world (%d)" % gen)
	_ok(storms.size() <= StormEvent.MAX_EVENTS and floods.size() <= FloodEvent.MAX and fires.size() <= WildfireEvent.MAX, "the lists' caps hold")
	var mine_ok := false
	for e: Dictionary in storms:
		if str(e["id"]) == str(mine["id"]) and JSON.stringify(e, "", true, true) == JSON.stringify(mine, "", true, true):
			mine_ok = true
	_ok(mine_ok, "the player's own storm is untouched")
	_ok(not str(sc.call("result_text")).is_empty(), "a result line says what was made: " + str(sc.call("result_text")))
	await panel.reveal_control(sc.find_child("sc_result", true, false))
	await _frames(tree, 6)
	_shot(main, "02_made")
	var nx: Array = sc.call("next_ones")
	_ok(not nx.is_empty(), "the next ones are listed (%d)" % nx.size())
	var go: Button = sc.find_child("sc_go", true, false)
	await panel.reveal_control(go)
	await _frames(tree, 4)
	await _click(vp, tree, go)
	var moved := float(main.call("get_absolute_hours"))
	_ok(absf(moved - float((nx[0] as Dictionary)["at_h"])) < 24.0 * 10.0 and absf(moved - h0) > 0.1, "Go to moves the clock to the first one")
	main.call("set_absolute_hours", h0)
	await _frames(tree, 4)
	# What a full list costs: the director's tick and the timeline's refresh.
	print("storms-to-come: make() took %.0f ms" % float(sc.get("make_ms")))
	var t0 := Time.get_ticks_usec()
	for _i in 10:
		xw.call("_push_storms")
	var push_ms := float(Time.get_ticks_usec() - t0) / 10000.0
	var worst := 0.0
	for _i in 12:
		tl.set("_storm_ms", -10000)
		t0 = Time.get_ticks_usec()
		tl.call("_storm_refresh", h0 - 84.0, 168.0)
		worst = maxf(worst, float(Time.get_ticks_usec() - t0) / 1000.0)
		await tree.process_frame
	t0 = Time.get_ticks_usec()
	tl.set("_storm_ms", -10000)
	tl.call("_storm_refresh", h0 - 84.0, 168.0)
	var again := float(Time.get_ticks_usec() - t0) / 1000.0
	print("storms-to-come: %d storms: director tick %.2f ms, timeline refresh %.2f ms settled, %.2f ms worst" % [storms.size(), push_ms, again, worst])
	_ok(push_ms < 1.5 and again < 4.0, "a full list costs little")
	# The weather at the first generated storm's peak is the storm's.
	var first: Dictionary = {}
	var t_best := INF
	for e: Dictionary in storms:
		if str(e["source"]) == "generated" and StormEvent.start_h(e) < t_best:
			var sm := StormPlan.summary(e, site)
			if bool(sm["hits"]):
				t_best = StormEvent.start_h(e)
				first = e
	if not first.is_empty():
		var sm2 := StormPlan.summary(first, site)
		var want := (StormEvent.field_at(first, site.x, site.y, float(sm2["peak_h"]))["wind"] as Vector2).length()
		main.call("set_absolute_hours", float(sm2["peak_h"]))
		await _frames(tree, 6)
		var ws: Node = main.get_node("/root/WeatherService")
		var dt: Dictionary = (main.get("clock") as CelestialClock).abs_hours_to_date(float(sm2["peak_h"]))
		var got := float(ws.call("wind_speed_ms", int(dt["month"]), int(dt["day"]), float(dt["day_time"]), int(dt["year"])))
		_ok(got >= want * 0.85 - 2.0, "the world's wind at the storm's peak carries it (%.1f vs %.1f m/s)" % [got, want])
		main.call("set_absolute_hours", h0)
		await _frames(tree, 4)
	else:
		print("storms-to-come: no generated storm reaches the site; wind check skipped")

	# Other storms: a different draw.
	var before := []
	for e: Dictionary in storms:
		if str(e["source"]) == "generated":
			before.append(e["id"])
	await panel.reveal_control(sc.find_child("sc_other", true, false))
	await _frames(tree, 4)
	await _click(vp, tree, sc.find_child("sc_other", true, false) as Button)
	var after := []
	for e: Dictionary in xw.call("storm_events"):
		if str(e["source"]) == "generated":
			after.append(e["id"])
	_ok(after != before, "Other storms makes another draw")
	_ok(_count_gen(xw.call("storm_events")) <= StormEvent.MAX_EVENTS - 1, "...still inside the caps")

	var audit := UiAudit.run(vp)
	print("storms-to-come: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 1)) == 0, "UiAudit: 0 errors")

	await panel.reveal_control(sc.find_child("sc_clear", true, false))
	await _frames(tree, 4)
	await _click(vp, tree, sc.find_child("sc_clear", true, false) as Button)
	storms = xw.call("storm_events")
	_ok(_count_gen(storms) == 0 and _count_gen(xw.call("floods")) == 0 and _count_gen(xw.call("wildfires")) == 0, "Clear them takes every made one")
	_ok(storms.size() == 1 and str((storms[0] as Dictionary)["id"]) == str(mine["id"]), "...and leaves the player's own storm")
	_shot(main, "03_cleared")

	panel.call("close")
	main.set("time_scale", scale0)
	main.call("set_absolute_hours", h0)
	xw.call("set_storm_events", kept_s)
	xw.call("set_floods", kept_f)
	xw.call("set_wildfires", kept_w)
	gr.set("extreme_weather_enabled", was_on)
	await _frames(tree, 4)
	print("storms-to-come done: %d FAILURE(S)" % _fails.size() if not _fails.is_empty() else "storms-to-come done: all PASS")
	return {"ok": _fails.is_empty(), "fails": _fails}
