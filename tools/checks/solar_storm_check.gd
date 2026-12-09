extends RefCounted

## F-048 slice 13 on a real world (sandbox): the Solar storm block of Settings -> Extreme Weather -> Storms.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/solar_storm_check.gd -Label solar_storm -Timeout 900
##   (and with -UserArgs @("--window-size=1280x720"))
## Extreme weather is switched on IN MEMORY and the clock held at 21:00. REAL clicks add a G5 storm that
## arrives in 2 h. At its peak (night): the aurora's Kp is the event's (source "event"), the blackout hazard
## is active, and the grid_power the director pushed (read through its getter) is 0, with shots of the OSM
## houses at night with the grid up and down and of the sky. Go to / Watch work; the Gannon storm "On its
## real day" moves the clock to 2024-05-10 where the archive Kp is 8 or more (skipped with a note when the
## Kp record is not reachable); remove gives the day back. UiAudit 0 errors. The extreme-weather switch, the
## clock and the world's solar storm list are put back. NOT run by the author of this file.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _dir := "user://screenshots/solar_storm"


func _ok(cond: bool, what: String, _d: Variant = null) -> void:
	print("solar-storm %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _slider_of(n: Node) -> HSlider:
	if n is HSlider:
		return n as HSlider
	var l := n.find_children("*", "HSlider", true, false)
	return l[0] as HSlider if not l.is_empty() else null


## ScrollContainer.ensure_control_visible stops short on the zoomed settings page: scroll on until the
## control's middle is inside its scroll area (a player would scroll with the wheel).
func _into_view(tree: SceneTree, c: Control) -> void:
	var p: Node = c.get_parent()
	while p != null and not (p is ScrollContainer):
		p = p.get_parent()
	if p == null:
		return
	var scr := p as ScrollContainer
	for _i in 8:
		var cy := c.get_global_rect().get_center().y
		var r := scr.get_global_rect()
		if cy > r.position.y + 20.0 and cy < r.end.y - 20.0:
			return
		var k := maxf(scr.get_global_transform().get_scale().y, 0.01)
		scr.scroll_vertical += int((cy - r.get_center().y) / k)
		await _frames(tree, 3)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var xw := main.get_node("/root/ExtremeWeather")
	var gr := main.get_node("/root/GameplayRules")
	var was_on: bool = gr.get("extreme_weather_enabled")
	var kept: Array = xw.call("solar_storms")
	var scale0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	main.set("time_scale", 0.0)
	xw.call("set_solar_storms", [])
	gr.set("extreme_weather_enabled", true)
	# 21:00 of the clock's day: the storm's peak then falls in the night.
	var night0 := floorf(h0 / 24.0) * 24.0 + 21.0
	main.call("set_absolute_hours", night0)
	await _frames(tree, 10)

	var tl: Control = main.get_node("UILayer/TimelineUI")
	tl.call("_on_settings_pressed")
	var panel: Control = tl.get("_settings_panel")
	await _frames(tree, 8)
	panel.call("open_page", "Extreme Weather")
	await _frames(tree, 8)
	var ss: Control = panel.find_child("SolarStormPanel", true, false)
	_ok(ss != null, "the Solar storm block is in the Storms section")
	if ss == null:
		return {"ok": false, "fails": _fails}
	for n in ["ss_now", "ss_g", "ss_in", "ss_hours", "ss_summary", "ss_add", "ss_add_watch", "ss_famous", "ss_add_real", "ss_add_here"]:
		_ok(ss.find_child(n, true, false) != null, "control " + n + " is there")
	_ok(not str(ss.call("now_kp").get("text", "")).is_empty(), "it says the Kp now: " + str(ss.call("now_kp").get("text", "")))

	# G5, in 2 h, by real clicks.
	var g_opt := ss.find_child("ss_g", true, false) as OptionButton
	await panel.reveal_control(g_opt)
	g_opt.select(4)
	g_opt.item_selected.emit(4)
	var in_s := _slider_of(ss.find_child("ss_in", true, false))
	if in_s != null:
		in_s.value = 2.0
	await _frames(tree, 3)
	var add_b: Button = ss.find_child("ss_add", true, false)
	await panel.reveal_control(add_b)
	await _click(vp, tree, add_b)
	var evs: Array = xw.call("solar_storms")
	_ok(evs.size() == 1 and float((evs[0] as Dictionary)["peak_kp"]) == 9.0, "a click adds a G5 storm to the world's list")
	if evs.size() != 1:
		gr.set("extreme_weather_enabled", was_on)
		return {"ok": false, "fails": _fails}
	var ev: Dictionary = evs[0]
	_ok(absf(SolarStormEvent.start_h(ev) - (night0 + 2.0)) < 0.1, "it arrives in 2 h")
	_ok(not SolarStormEvent.blackout_window(ev).is_empty(), "a G5 carries a grid failure")
	var id := str(ev["id"])
	_ok(ss.find_child("ss_row_" + id, true, false) != null, "the world's list shows it")
	var bar_before := (tl.get("_storm_events") as Array).size()
	await _frames(tree, 30)
	_ok((tl.get("_storm_events") as Array).size() > 0 or bar_before > 0, "the timeline has its band")

	# Before the storm: the grid is up. Shoot the houses.
	main.call("set_absolute_hours", night0)
	await _frames(tree, 30)
	_ok(float(xw.call("grid_power_pushed")) == 1.0, "before it the grid_power pushed is 1")
	_shot(main, "01_grid_up")

	# At the peak: Kp, the aurora, the hazard, the grid.
	var peak := SolarStormEvent.peak_h(ev)
	main.call("set_absolute_hours", peak)
	await get_timer(tree, 1.5)
	var au: Node = main.get_node_or_null("AuroraSky")
	if au != null:
		au.call("push_now")
		await _frames(tree, 4)
		var st: Dictionary = au.call("state")
		_ok(str(st.get("source", "")) == "event" and float(st.get("kp", 0.0)) >= 8.9, "the aurora's Kp is the event's", st)
	var mid_blk := SolarStormEvent.blackout_window(ev)
	main.call("set_absolute_hours", (float(mid_blk[0]) + float(mid_blk[1])) * 0.5)
	await get_timer(tree, 1.5)
	var cur: Dictionary = xw.call("resolve_at", (float(mid_blk[0]) + float(mid_blk[1])) * 0.5)
	_ok(float(xw.call("grid_down_at", (float(mid_blk[0]) + float(mid_blk[1])) * 0.5)) > 0.99, "the grid is down in the middle of the failure")
	_ok(float(xw.call("grid_power_pushed")) == 0.0, "the grid_power the director pushed is 0")
	_ok(cur != null, "the hazard resolves there")
	_shot(main, "02_grid_down")
	main.call("set_absolute_hours", peak)
	await get_timer(tree, 1.0)
	_shot(main, "03_aurora_peak")
	var audit := UiAudit.run(vp)
	print("solar-storm: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 1)) == 0, "UiAudit: 0 errors")

	# After it: the grid is back.
	main.call("set_absolute_hours", SolarStormEvent.end_h(ev) + 40.0)
	await get_timer(tree, 1.5)
	_ok(float(xw.call("grid_power_pushed")) == 1.0, "long after it the grid is back")

	# Go to and Watch.
	var go_b: Button = ss.find_child("ss_goto_" + id, true, false)
	if go_b != null:
		await panel.reveal_control(go_b)
		await _click(vp, tree, go_b)
		_ok(absf(float(main.call("get_absolute_hours")) - (SolarStormEvent.start_h(ev) - SolarStormPlan.WATCH_LEAD_H)) < 0.2, "Go to puts the clock just before it")
	var w_b: Button = ss.find_child("ss_watch_" + id, true, false)
	if w_b != null:
		await panel.reveal_control(w_b)
		await _click(vp, tree, w_b)
		await _frames(tree, 10)
		var sw_node := StormWatch.find(main)
		_ok(sw_node != null and sw_node.is_running(), "Watch started (it holds the clock)")
		if sw_node != null:
			sw_node.stop()

	# Gannon, on its real day (the archive Kp: needs the network the first time).
	# Watch closed Settings so the storm can be seen: open it again.
	if not panel.is_visible_in_tree():
		tl.call("_on_settings_pressed")
		await _frames(tree, 8)
		panel = tl.get("_settings_panel")
		panel.call("open_page", "Extreme Weather")
		await _frames(tree, 8)
		ss = panel.find_child("SolarStormPanel", true, false)
	var fam: ItemList = ss.find_child("ss_famous", true, false)
	await panel.reveal_control(fam)
	fam.select(0)
	fam.item_selected.emit(0)
	await _frames(tree, 4)
	var real_b: Button = ss.find_child("ss_add_real", true, false)
	await panel.reveal_control(real_b)
	await _frames(tree, 4)
	await _into_view(tree, real_b)
	await _click(vp, tree, real_b)
	await _frames(tree, 6)
	var dd: Dictionary = (main.get("clock") as CelestialClock).abs_hours_to_date(float(main.call("get_absolute_hours")))
	_ok(int(dd["year"]) == 2024 and int(dd["month"]) == 5 and int(dd["day"]) in [9, 10], "'On its real day' moved the clock to 10 May 2024: %s" % str(dd))
	var sw: Node = main.get_node_or_null("/root/SpaceWeather")
	var got := false
	if sw != null:
		for _i in 40:
			var t_unix := float(SiteTime.site_abs_to_unix(main.get("clock"), SolarStormFamous.start_h(SolarStormFamous.get_row("gannon_2024"), main.get("clock")) + 8.0))
			var r: Dictionary = sw.call("kp_at", t_unix, false)
			if str(r.get("source", "")) == "archive" and float(r.get("kp", 0.0)) >= 8.0:
				got = true
				break
			if not bool(r.get("loading", false)) and str(r.get("source", "")) != "archive":
				break
			await tree.create_timer(0.5).timeout
	if got:
		_ok(true, "the archive Kp on 10 May 2024 is 8 or more")
	else:
		print("solar-storm: the Kp record did not answer (offline?): the archive Kp check is skipped")

	# Remove.
	xw.call("set_solar_storms", [])
	await _frames(tree, 20)
	_ok((xw.call("solar_storms") as Array).is_empty() and float(xw.call("grid_power_pushed")) == 1.0, "removing gives the day back")
	panel.call("close")
	await _look_shots(tree, main, xw, h0)
	main.call("set_absolute_hours", h0)
	main.set("time_scale", scale0)
	xw.call("set_solar_storms", kept)
	gr.set("extreme_weather_enabled", was_on)
	await _frames(tree, 4)
	print("solar-storm done: %d FAILURE(S)" % _fails.size() if not _fails.is_empty() else "solar-storm done: all PASS")
	return {"ok": _fails.is_empty(), "fails": _fails}


## The town at the same night hour with the grid up and down, and the sky looking north at the peak.
## A storm of its own: its outage set over that night so the shots are always taken in the dark.
func _look_shots(tree: SceneTree, main: Node, xw: Node, h0: float) -> void:
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var c := _houses_near(loader)
	if c == Vector2.INF:
		print("solar-storm: no houses near the site: the town shots are skipped")
		return
	var day := floorf(h0 / 24.0) * 24.0 + 72.0
	xw.call("set_solar_storms", [SolarStormEvent.clean({"id": "solar_shot", "label": "Shot storm", "source": "directed",
		"start_h": day + 19.0, "peak_kp": 9.0, "rise_h": 2.0, "hold_h": 6.0, "fall_h": 18.0, "seed": 7,
		"blackout": {"on": true, "from_h": day + 21.0, "to_h": day + 30.0}})])
	var hidden: Array = []
	for n in main.get_children():
		if n is CanvasLayer and (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.fov = 60.0
	main.add_child(cam)
	main.call("push_camera_claim", "solar_storm_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var gy := TerrainSurfaceQuery.ground_height_at(main, c.x, c.y)
	var from := Vector2(c.x + 34.0, c.y + 24.0)
	var fy := TerrainSurfaceQuery.ground_height_at(main, from.x, from.y)
	cam.global_position = Vector3(from.x, fy + 1.7, from.y)
	cam.look_at(Vector3(c.x, gy + 3.0, c.y), Vector3.UP)
	for t in [[day + 23.0 - 24.0, "01_town_grid_up", 1.0], [day + 23.0, "02_town_grid_down", 0.0]]:
		main.call("set_absolute_hours", float(t[0]))
		await get_timer(tree, 2.5)
		_ok(float(xw.call("grid_power_pushed")) == float(t[2]), "%s: grid_power %s" % [str(t[1]), str(t[2])])
		_shot(main, str(t[1]))
	# The sky: north (-Z), 25 degrees up, at the peak.
	main.call("set_absolute_hours", day + 23.0)
	var au: Node = main.get_node_or_null("AuroraSky")
	if au != null:
		au.call("push_now")
	cam.global_position = Vector3(from.x, fy + 1.7, from.y)
	cam.look_at(cam.global_position + Vector3(0.0, 0.47, -1.0), Vector3.UP)
	await get_timer(tree, 2.5)
	_shot(main, "03_aurora_north")
	main.call("pop_camera_claim", "solar_storm_check")
	cam.queue_free()
	for n in hidden:
		(n as CanvasLayer).visible = true
	xw.call("set_solar_storms", [])
	await _frames(tree, 6)


## The middle of the 150 m cell with the most OSM buildings within 1.4 km of the site; INF with none.
func _houses_near(loader: Node) -> Vector2:
	if loader == null:
		return Vector2.INF
	var data: Variant = loader.get("_buildings_data")
	if not (data is Array):
		return Vector2.INF
	var cells := {}
	for d in data as Array:
		if not (d is Dictionary):
			continue
		var pts: Variant = (d as Dictionary).get("points", null)
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		var cc := Vector2.ZERO
		for q in (pts as PackedVector2Array):
			cc += q
		cc /= float((pts as PackedVector2Array).size())
		if cc.length() > 1400.0:
			continue
		var key := Vector2i(floori(cc.x / 150.0), floori(cc.y / 150.0))
		var e: Array = cells.get(key, [0, Vector2.ZERO])
		cells[key] = [int(e[0]) + 1, (e[1] as Vector2) + cc]
	var best_n := 0
	var best := Vector2.INF
	for k in cells:
		var e: Array = cells[k]
		if int(e[0]) > best_n:
			best_n = int(e[0])
			best = (e[1] as Vector2) / float(e[0])
	return best


func get_timer(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout
	await _frames(tree, 3)
