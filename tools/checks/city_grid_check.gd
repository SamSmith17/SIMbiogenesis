extends RefCounted

## The town's power on a real world (F-058 slice 6, sandbox):
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/city_grid_check.gd -Label city_grid -Timeout 900
## and -World cordes (mapped poles, high-voltage lines, a substation).
## The balance adds up and follows the clock; REAL clicks open "The grid here…", cut the
## biggest feeder and join it again; its lamps, glow and windows go dark and the others
## stay; light runs along the wires only when asked for, and stands still with the clock;
## the cut is saved. Shots go to the run's folder.
## Env: CGC_GPU=1 adds what the moving light costs (CGC_ROUNDS, 6).

const HI := preload("res://core/terrain/harness/harness_input.gd")
const WAIT_S := 300.0
const STEP_MS := 3.0
const FLOW_MS := 0.2

var _fails: Array = []
var _dir := "user://screenshots/city_grid"
var _tree: SceneTree
var _loader: Node
var _main: Node
var _cam: Camera3D
var _rt: CityRuntime
var _p: CityPoles
var _g: GridRuntime


func _ok(cond: bool, what: String) -> void:
	print("citygrid %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


func _grab(name: String) -> Image:
	await RenderingServer.frame_post_draw
	var img := _tree.root.get_texture().get_image()
	if not name.is_empty():
		img.save_png("%s/%s.png" % [_dir, name])
	return img


func _ground(p: Vector2) -> float:
	return float(_loader.call("ground_height_at", p.x, p.y))


func _look(from: Vector2, h: float, to: Vector2, to_h: float) -> void:
	_cam.global_position = Vector3(from.x, _ground(from) + h, from.y)
	_cam.look_at(Vector3(to.x, _ground(to) + to_h, to.y), Vector3.UP)


func _night_hour() -> float:
	var clock: Object = _main.get("clock")
	var out := 23.5
	var h := 17.0
	while h < 23.9:
		_main.set("day_time", h)
		if (clock.call("get_sun_direction") as Vector3).y < -0.3:
			out = h
			break
		h += 0.1
	return out


## How bright a patch of the picture round a world spot is.
func _bright(img: Image, at: Vector3, r: int) -> float:
	if _cam.is_position_behind(at):
		return NAN
	var c := _cam.unproject_position(at) * Vector2(img.get_size()) / _cam.get_viewport().get_visible_rect().size
	if not Rect2(Vector2(r, r), Vector2(img.get_size()) - Vector2(r, r) * 2.0).has_point(c):
		return NAN
	var best := 0.0
	for y in range(-r, r + 1):
		for x in range(-r, r + 1):
			best = maxf(best, img.get_pixel(int(c.x) + x, int(c.y) + y).get_luminance())
	return best


## Share of pixels that differ by more than a little.
func _moved(a: Image, b: Image) -> float:
	var n := 0
	var all := 0
	for y in range(0, a.get_height(), 2):
		for x in range(0, a.get_width(), 2):
			all += 1
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			n += 1 if absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b) > 0.12 else 0
	return float(n) / float(all)


func _med(v: Array) -> float:
	var s := v.duplicate()
	s.sort()
	return float(s[s.size() / 2])


func run(main: Node, harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	var label := str(harness.get("_shots_label")).strip_edges() if harness != null and harness.get("_shots_label") != null else ""
	for arg in OS.get_cmdline_user_args():
		if label.is_empty() and arg.begins_with("--shots-dir="):
			label = arg.get_slice("=", 1).strip_edges()
	if not label.is_empty():
		_dir = "user://screenshots/%s" % label.validate_filename()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_loader = main.get_node_or_null("TerrainLoader")
	var vp := main.get_viewport()
	_rt = _loader.call("city")
	if not _rt.streets_on():
		_rt.set_streets(true)
	_p = _rt.poles()
	for w: String in [CityLayer.POLES, CityLayer.LIGHTS]:
		_rt.set_derived(w, true)
	var st := _rt.streets()
	var tw := _rt.towers()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(WAIT_S * 1000.0):
		if st.is_ready() and st.is_settled() and _p.state == "ready" and _p.is_settled() and tw.is_settled():
			break
		await _tree.process_frame
	_g = _rt.grid()
	await _wait(1.5)
	while not _g.is_settled() and Time.get_ticks_msec() - t0 < int(WAIT_S * 1000.0):
		await _tree.process_frame
	await _wait(0.6)
	_ok(not _g.now.is_empty(), "the town's power is worked out (%.0f s)" % (float(Time.get_ticks_msec() - t0) / 1000.0))
	if _g.now.is_empty():
		print("citygrid: poles %s, %d feeders, country %d, mix %s" % [_p.state, _g.feeders.size(), _g.country, not _g.mix.is_empty()])
		return {"ok": false, "failures": _fails}
	_g.join_all()

	# ---- the numbers -----------------------------------------------------------------
	var n := _g.now
	var homes := 0
	var works := 0
	for f: int in _g.feeders:
		homes += int(_g.feeders[f]["homes"])
		works += int(_g.feeders[f]["works"])
	print("citygrid: %d feeders, %d homes, %d workplaces, %.0f kW now, mix: %s (%s), underground %d homes" % [
		_g.feeders.size(), homes, works, n["load"], _g.mix["name"], _g.mix["source"], int(_g.feeders[0]["homes"])])
	var made := 0.0
	for k: String in n["by"]:
		made += float(n["by"][k])
	_ok(absf(made - float(n["need"])) < float(n["need"]) * 0.001, "what is made is what is needed (%.1f of %.1f kW)" % [made, n["need"]])
	_ok(absf(float(n["load"]) + float(n["lost_lines"]) + float(n["lost_town"]) - float(n["need"])) < 0.1, "used and lost add up to it")
	var rows := _g.day(n["abs_h"])
	var kwh := 0.0
	var noon := 0.0
	var midnight := 0.0
	for r: Dictionary in rows:
		kwh += float(r["load"])
	noon = rows[12]["by"]["solar"]
	midnight = rows[0]["by"]["solar"]
	_ok(rows.size() == 24 and midnight == 0.0 and noon > 0.0, "the sun makes power at noon (%.0f kW) and none at midnight" % noon)
	var per_home := kwh * 365.0 / maxf(float(homes), 1.0)
	print("citygrid: %.0f kWh today, %.0f kWh a home and year if every day were like it (workplaces included)" % [kwh, per_home])
	_ok(per_home > 2000.0 and per_home < 60000.0, "a day's use is of a real town's size")
	_ok(float(_g.stats.get("worst_tick", 0.0)) <= STEP_MS and float(_p.stats.get("worst_grid", 0.0)) <= STEP_MS,
		"no step of it holds a frame longer than 3 ms (tick %.2f, plan %.2f)" % [_g.stats.get("worst_tick", 0.0), _p.stats.get("worst_grid", 0.0)])
	var bad := 0
	for s: Dictionary in _p.plan["spans"]:
		var a: Dictionary = _p.plan["poles"][s["a"]]
		var b: Dictionary = _p.plan["poles"][s["b"]]
		bad += 1 if (float(b["along"]) - float(a["along"])) * float(s["dir"]) < -0.01 else 0
	_ok(bad == 0, "every wire's power runs away from where its feeder is fed")

	# ---- the stage --------------------------------------------------------------------
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var ts0 := float(main.get("time_scale"))
	var hour0 := float(main.get("day_time"))
	main.set("time_scale", 0.0)
	_cam = Camera3D.new()
	_cam.fov = 65.0
	_cam.far = 8000.0
	main.add_child(_cam)
	main.call("push_camera_claim", "city_grid_check", {"camera_id": _cam.get_instance_id(), "hide_player_mesh": true})
	main.set("day_time", _night_hour())
	await _wait(1.0)

	# The biggest feeder that has a head: the one to cut.
	var big := -1
	for f: int in _g.feeders:
		if _g.feeders[f].has("head") and (big < 0 or int(_g.feeders[f]["homes"]) + int(_g.feeders[f]["lights"]) > int(_g.feeders[big]["homes"]) + int(_g.feeders[big]["lights"])):
			big = f
	_ok(big > 0, "there is a feeder to cut (%d: %d homes, %d lights)" % [big, int(_g.feeders[big]["homes"]) if big > 0 else 0, int(_g.feeders[big]["lights"]) if big > 0 else 0])
	if big <= 0:
		return {"ok": false, "failures": _fails}
	# Stand where one of its lamps and, if there is one, another feeder's lamp are close.
	var mine: Array = []
	var other: Array = []
	for l: Dictionary in _p.plan["lights"]:
		(mine if int(l["feeder"]) == big else other).append(l)
	var at: Vector2 = _g.feeders[big]["at"]
	if not mine.is_empty():
		at = mine[mine.size() / 2]["pos"]
	var hidden: Array = []

	# ---- the window, clicked ----------------------------------------------------------
	if is_instance_valid(CursorController):
		CursorController.set_paused(true)
	main.call("open_settings_page", "Terrain")
	await _wait(0.6)
	var settings: Node = null
	for q in main.find_children("*", "", true, false):
		if q.has_method("reveal_control") and q.has_method("open_page"):
			settings = q
			break
	var open_b := (main.find_child("CityPanel", true, false) as Control).find_child("city_grid", true, false) as Button
	await settings.call("reveal_control", open_b)
	await _wait(0.3)
	await HI.click(vp, HI.center_of(open_b))
	await _wait(0.6)
	var view: Control = _tree.root.find_child("grid_view", true, false)
	_ok(view != null, "a click on \"The grid here…\" opens it")
	if view == null:
		return {"ok": false, "failures": _fails}
	await _grab("01_window")
	var audit := UiAudit.run(vp)
	print("citygrid: %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the window passes the layout audit")
	var chart: Control = view.find_child("grid_day", true, false)
	await HI.mouse_move(vp, chart.get_global_transform_with_canvas() * (chart.call("column_middle", 12) as Vector2))
	await _wait(0.2)
	var said := (view.find_child("grid_readout", true, false) as Label).text
	_ok(said.begins_with("12:00") and said.contains("solar"), "pointing at noon says what made its power")
	await _grab("02_window_noon")
	var scroll := view.get_parent().get_parent() as ScrollContainer
	var cut_b := view.find_child("cut_%d" % big, true, false) as Button
	scroll.ensure_control_visible(cut_b)
	await _wait(0.3)
	await HI.click(vp, HI.center_of(cut_b))
	await _wait(0.8)
	_ok(_g.is_cut(big) and _g.cut_count() == 1, "a click on Cut takes that feeder down")
	_ok(float(_g.now["feeders"].get(big, 0.0)) == 0.0, "and it uses nothing now")
	await _grab("03_window_cut")
	_ok(((_rt.layer.get_extra(GridRuntime.KEEP_CUT, []) as Array) as Array).has(str(_g.feeders[big]["head"])), "the cut is in the world's city file, by its pole")
	CursorController.pop_top_modal()
	CursorController.pop_top_modal()
	await _wait(0.5)
	for q in main.find_children("*", "CanvasLayer", true, false):
		if (q as CanvasLayer).visible:
			(q as CanvasLayer).visible = false
			hidden.append(q)

	# ---- dark or lit --------------------------------------------------------------------
	var t1 := Time.get_ticks_msec()
	while not _g.is_settled() and Time.get_ticks_msec() - t1 < 5000:
		await _tree.process_frame
	_look(at + Vector2(-140, 110), 95.0, at, 0.0)
	await _wait(2.5)
	var dark := await _grab("04_feeder_cut")
	_g.set_cut(big, false)
	while not _g.is_settled():
		await _tree.process_frame
	await _wait(2.5)
	var lit := await _grab("05_feeder_on")
	var lost := 0
	var seen := 0
	for l: Dictionary in mine:
		var b1 := _bright(lit, l["at"], 3)
		var b0 := _bright(dark, l["at"], 3)
		if is_finite(b1) and is_finite(b0) and b1 > 0.35:
			seen += 1
			lost += 1 if b0 < b1 * 0.6 else 0
	print("citygrid: %d of the feeder's lamps in the picture, %d of them dark while it was cut" % [seen, lost])
	_ok(seen == 0 or lost == seen, "its street lights went dark (%d of %d)" % [lost, seen])
	var kept_n := 0
	var kept_ok := 0
	for l: Dictionary in other:
		var b1 := _bright(lit, l["at"], 3)
		var b0 := _bright(dark, l["at"], 3)
		if is_finite(b1) and is_finite(b0) and b1 > 0.35:
			kept_n += 1
			kept_ok += 1 if b0 > b1 * 0.7 else 0
	_ok(kept_n == 0 or kept_ok == kept_n, "the other feeders' stayed on (%d of %d in the picture)" % [kept_ok, kept_n])
	# Windows: what is bright round a house that hangs on the feeder, and round the others.
	var of: PackedInt32Array = _g._of
	var blds: Array = _loader.get("_buildings_data")
	var w := {true: [0, 0], false: [0, 0]}   # [bright while on, of them gone dark]
	for i in mini(of.size(), blds.size()):
		if of[i] < 0:
			continue
		var c := Vector2.ZERO
		var poly: PackedVector2Array = blds[i]["points"]
		for p in poly:
			c += p / float(poly.size())
		var b1 := _bright(lit, Vector3(c.x, _ground(c) + 2.0, c.y), 9)
		var b0 := _bright(dark, Vector3(c.x, _ground(c) + 2.0, c.y), 9)
		if is_finite(b1) and is_finite(b0) and b1 > 0.35:
			w[of[i] == big][0] += 1
			w[of[i] == big][1] += 1 if b0 < b1 * 0.6 else 0
	print("citygrid: windows: %d of its %d bright houses went dark, %d of %d on other feeders" % [w[true][1], w[true][0], w[false][1], w[false][0]])
	_ok(w[true][0] > 0 and w[true][1] >= ceili(0.8 * float(w[true][0])), "its houses' windows went dark (%d of %d)" % [w[true][1], w[true][0]])
	_ok(float(w[false][1]) <= 0.2 * float(w[false][0]), "the other feeders' houses kept theirs (%d of %d went dark)" % [w[false][1], w[false][0]])
	print("citygrid: %.2f %% of the picture changed" % (_moved(dark, lit) * 100.0))

	# ---- power moving ------------------------------------------------------------------
	var best := -1
	for i in (_p.plan["spans"] as Array).size():
		var s: Dictionary = _p.plan["spans"][i]
		if int(s["feeder"]) == big and (best < 0 or float(s["carry"]) > float(_p.plan["spans"][best]["carry"])):
			best = i
	if best >= 0:
		var s: Dictionary = _p.plan["spans"][best]
		var a: Vector2 = _p.plan["poles"][s["a"]]["pos"]
		var b: Vector2 = _p.plan["poles"][s["b"]]["pos"]
		var side := (b - a).normalized().orthogonal()
		_look(a - (b - a).normalized() * 12.0 + side * 9.0, 3.5, b, 7.0)
	else:
		_look(at + Vector2(-30, 20), 4.0, at, 7.0)
	for hour: float in [_night_hour(), 12.5]:
		main.set("day_time", hour)
		var tag := "day" if hour == 12.5 else "night"
		_g.set_shows_flow(false)
		await _wait(2.0)
		var off := await _grab("06_flow_off_" + tag)
		_g.set_shows_flow(true)
		await _wait(0.6)
		var on1 := await _grab("07_flow_on_" + tag)
		_ok(_moved(off, on1) > 0.0004, "by %s: switched on, light shows on the wires (%.2f %% of the picture)" % [tag, _moved(off, on1) * 100.0])
		await _wait(0.5)
		var on2 := await _grab("")
		var still := _wire_change(on1, on2)
		main.set("time_scale", 1.0 / 3600.0)
		await _wait(0.9)
		var on3 := await _grab("08_flow_moved_" + tag)
		main.set("time_scale", 0.0)
		var ran := _wire_change(on2, on3)
		print("citygrid: %s: change with the clock held %.4f %%, running %.4f %%" % [tag, still * 100.0, ran * 100.0])
		_ok(ran > still * 1.5 + 0.0001, "by %s: it runs with the clock and stands still without it" % tag)
	main.set("day_time", _night_hour())
	_look(at + Vector2(-260, 240), 180.0, at, 0.0)
	await _wait(2.0)
	await _grab("09_flow_town_night")
	main.set("day_time", 12.5)
	await _wait(1.5)
	await _grab("10_flow_town_day")
	var towers: Array = tw.plan.get("towers", [])
	if not towers.is_empty():
		var near := 0
		for i in towers.size():
			if (towers[i]["pos"] as Vector2).distance_squared_to(at) < (towers[near]["pos"] as Vector2).distance_squared_to(at):
				near = i
		var tp: Vector2 = towers[near]["pos"]
		_look(tp + (at - tp).normalized().rotated(0.6) * 90.0, 14.0, tp, 22.0)
		await _wait(2.0)
		await _grab("11_flow_line_day")
	if OS.get_environment("CGC_GPU") == "1":
		await _gpu(at)
	_g.set_shows_flow(false)

	# ---- back as it was ------------------------------------------------------------------
	for q: CanvasLayer in hidden:
		if is_instance_valid(q):
			q.visible = true
	RenderStylePrefs.set_style(style0)
	main.call("pop_camera_claim", "city_grid_check")
	_cam.queue_free()
	main.set("day_time", hour0)
	main.set("time_scale", ts0)
	print("citygrid: %d failed" % _fails.size())
	return {"ok": _fails.is_empty(), "failures": _fails}


## Change in the warm light alone: leaves and noise move too.
func _wire_change(a: Image, b: Image) -> float:
	var n := 0
	var all := 0
	for y in range(0, a.get_height(), 2):
		for x in range(0, a.get_width(), 2):
			all += 1
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			n += 1 if absf((p.r - p.b) - (q.r - q.b)) > 0.14 else 0
	return float(n) / float(all)


func _sample(vp: Viewport) -> float:
	await _wait(0.5)
	var v: Array = []
	for i in 30:
		await _tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()))
	return _med(v)


func _gpu(at: Vector2) -> void:
	var vp := _main.get_viewport()
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	_look(at + Vector2(-60, 50), 25.0, at, 5.0)
	await _wait(4.0)
	var a: Array = []
	var b: Array = []
	var order := [true, false]
	for i in maxi(int(OS.get_environment("CGC_ROUNDS")), 6):
		for on: bool in order:
			_g.set_shows_flow(on)
			(a if on else b).append(await _sample(vp))
		order.reverse()
	var d := _med(a) - _med(b)
	print("citygrid gpu: %.2f ms without, %+.2f ms with the moving light" % [_med(b), d])
	_ok(d <= FLOW_MS, "the moving light costs at most %.1f ms of GPU (%+.2f)" % [FLOW_MS, d])
