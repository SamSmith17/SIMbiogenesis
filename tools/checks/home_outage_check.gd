extends RefCounted

## A power cut put on the clock, with REAL input (F-061 P6, sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_outage_check.gd -Label home_outage -Timeout 1500
## and at 720 (-UserArgs @("--window-size=1280x720")).
##  1. a house with its own service (Services: gear, interlock, wiring, the service on);
##  2. extreme weather OFF; the deploy chip's "Power cut at the playhead": a band on the timeline;
##  3. a REAL right-click on the band, its menu: a length of 12 h, renamed through its dialog;
##  4. the town's lights (grid_power) and the house go dark at the start minute and come back at the
##     end minute, scrubbing forward and then backward;
##  5. Remove from the menu: the lights and the house stay up.
## Never prints the house's address, its OSM tags or its building_spec.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")
const MIN := 1.0 / 60.0
var _fails: Array = []
var _dir := ""
var _pid := ""


func _ok(cond: bool, what: String) -> void:
	print("outage %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _click(tree: SceneTree, vp: Viewport, b: Control) -> void:
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await _frames(tree, 4)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _frames(tree, 6)


func _right_click(vp: Viewport, at: Vector2) -> void:
	await HarnessInput.mouse_move(vp, at)
	await HarnessInput.mouse_press(vp, at, true, false, false, false, MOUSE_BUTTON_RIGHT)
	await HarnessInput.mouse_press(vp, at, false, false, false, false, MOUSE_BUTTON_RIGHT)


func _house_of(main: Node) -> String:
	var best := ""
	var n := 2
	for r: Dictionary in PlacedPropService._layer_for_main(main).props:
		if r.get("building_spec") is Dictionary and HouseSync.has_plan(r["building_spec"]):
			var k := HouseSpaces.items(main, str(r["id"]), HouseSpaces.house_doc(main, str(r["id"]))).size()
			if k > n:
				n = k
				best = str(r["id"])
	return best


func _demo(main: Node) -> String:
	var p := (main.get_node("Player") as Node3D).global_position
	var at := HouseCheckSpot.free_spot(main, Vector2(p.x, p.z))
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), HouseDemo.doc())
	spec["foundation"] = "stem"
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, at.x, at.y, 0.0)
	await _frames(main.get_tree(), 30)
	return pid


## The house's service on, through the Services panel (as the furnace check does).
func _service_on(main: Node, tree: SceneTree, vp: Viewport) -> String:
	DesignerRegistry.open("building", tree, {"prop_id": _pid})
	await _frames(tree, 30)
	var ui := main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
	if ui == null:
		return ""
	var shell := ui.shell()
	var folded := shell.is_folded()
	if folded:
		shell.show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button("services")))
	if folded:
		shell.hide_left_popup()
	await _frames(tree, 10)
	var sp: HouseServicesPanel = ui.get("_svc")
	if not bool((HouseBackupParts.of(ui.doc())["generator"] as Dictionary)["placed"]):
		sp.place_for_me()
		await _secs(tree, 1.0)
	sp.call("_on_transfer", "interlock")
	await _frames(tree, 6)
	var wire := ui.find_child("svc_auto", true, false) as Button
	if wire != null and not wire.disabled:
		await _click(tree, vp, wire)
		await _secs(tree, 2.0)
	sp = ui.get("_svc")
	var tog := ui.find_child("svc_service_on", true, false) as CheckButton
	if tog != null and not tog.button_pressed:
		await _click(tree, vp, tog)
		await _frames(tree, 10)
		var dlg := sp.service_confirm()
		if dlg != null:
			await HarnessInput.click(vp, HarnessInput.center_of(dlg.get_ok_button()))
			await _frames(tree, 10)
			if not sp.service_on():
				dlg.get_ok_button().pressed.emit()
				await _frames(tree, 10)
	var gid := sp.group_id() if sp.service_on() else ""
	ui.apply()
	ui.close()
	await _frames(tree, 10)
	return gid


## The clock to `h`, the house ticked to it and the director given time to push the lights.
func _at(main: Node, view: Node, h: float) -> void:
	main.call("set_absolute_hours", h)
	for _i in 200:
		view.call("_tick_house_power", h)
		var tl: HousePowerTimeline = view.call("house_power_timeline", str(view.call("house_power_group", _pid)))
		if tl == null or tl.end_h() >= h - 1e-6:
			break
		await main.get_tree().process_frame
	await _secs(main.get_tree(), 0.6)


## The house's lit windows and lamps: {glass, lamps, glass_names, lamp_paths} (a few of each named).
func _lit_count(main: Node) -> Dictionary:
	var out := {"glass": 0, "lamps": 0, "where": []}
	var node := PlacedPropRuntime.find_by_prop_id(main, _pid)
	if node == null:
		return out
	var stack: Array = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is MeshInstance3D and n.has_meta("bld_glass"):
			var mo: Material = (n as MeshInstance3D).material_override
			var on := false
			if mo is ShaderMaterial:
				on = float((mo as ShaderMaterial).get_shader_parameter("lit")) > 0.5
			elif mo is StandardMaterial3D:
				on = (mo as StandardMaterial3D).emission_enabled
			if on:
				out["glass"] = int(out["glass"]) + 1
				if (out["where"] as Array).size() < 6:
					(out["where"] as Array).append("glass:" + str(node.get_path_to(n)))
		elif n is Light3D and (n as Light3D).visible and (n as Light3D).light_energy > 0.05 \
				and not str(n.get_parent().name).begins_with("HearthFire"):   # a wood fire burns with no power
			out["lamps"] = int(out["lamps"]) + 1
			if (out["where"] as Array).size() < 6:
				(out["where"] as Array).append("light:" + str(node.get_path_to(n)))
	return out


func _house_up(view: Node, gid: String) -> bool:
	return bool(((view.call("house_power_now", gid) as Dictionary).get("sample", {}) as Dictionary).get("u", true))


func _lights(xw: Node) -> float:
	return float(xw.call("grid_power_pushed"))


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	main.set("time_scale", 0.0)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	var xw := tree.root.get_node_or_null("ExtremeWeather")
	var view := HouseServices.view(main)
	var tlui := main.get_node_or_null("UILayer/TimelineUI")
	_ok(xw != null and view != null and tlui != null, "the weather director, the graph and the timeline are there")
	if xw == null or view == null or tlui == null:
		return {"ok": false, "fails": _fails}
	_pid = _house_of(main)
	if _pid == "":
		_pid = await _demo(main)
	var gid := await _service_on(main, tree, vp)
	_ok(gid != "", "the house runs on its own service")
	if gid == "":
		return {"ok": false, "fails": _fails}
	if toasts != null:
		toasts.set("visible", false)

	# --- 2. disasters off; a cut at the playhead from the deploy chip's menu
	var rules := tree.root.get_node_or_null("GameplayRules")
	if rules != null:
		rules.set("extreme_weather_enabled", false)
	xw.call("set_outages", [])
	var t0 := floorf(float(main.call("get_absolute_hours"))) + 1.0
	await _at(main, view, t0)
	_ok(_lights(xw) > 0.99 and _house_up(view, gid), "before the cut: the lights and the house are up")
	tlui.call("_on_deploy_menu", 40)
	await _frames(tree, 6)
	var cuts: Array = xw.call("outages")
	_ok(cuts.size() == 1 and absf(float(cuts[0]["from_h"]) - t0) < 1e-6, "a cut at the playhead")
	if cuts.is_empty():
		return {"ok": false, "fails": _fails}
	var cid := str(cuts[0]["id"])
	_ok(absf(float(cuts[0]["to_h"]) - float(cuts[0]["from_h"]) - OutageEvent.DEFAULT_H) < 1e-6, "for %s" % UiText.duration(OutageEvent.DEFAULT_H))

	# --- 3. a REAL right-click on its band; 12 h; renamed
	var track: Control = tlui.get("_track")
	tlui.set("_storm_ms", -10000)
	track.queue_redraw()
	await _frames(tree, 4)
	var hit: Dictionary = {}
	for h: Dictionary in (tlui.get("_storm_hits") as Array):
		if str(h["id"]) == cid:
			hit = h
	_ok(not hit.is_empty(), "its band is drawn on the timeline")
	if hit.is_empty():
		return {"ok": false, "fails": _fails}
	await _shot(vp, "01_band")
	var at := track.get_global_transform() * Vector2((float(hit["x0"]) + float(hit["x1"])) * 0.5, (float(hit["y0"]) + float(hit["y1"])) * 0.5)
	await HarnessInput.mouse_move(vp, at)
	await _frames(tree, 3)
	await _right_click(vp, at)
	await _frames(tree, 8)
	var menu: PopupMenu = tlui.get("_deploy_menu")
	_ok(menu != null and menu.visible, "a right-click opens its menu")
	if menu == null:
		return {"ok": false, "fails": _fails}
	var k12 := OutageEvent.LENGTHS_H.find(12.0)
	_ok(menu.get_item_index(20 + k12) >= 0 and menu.get_item_index(13) >= 0, "with lengths and Rename")
	menu.id_pressed.emit(20 + k12)
	menu.hide()
	await _frames(tree, 6)
	cuts = xw.call("outages")
	var t1 := float(cuts[0]["to_h"])
	_ok(absf(t1 - t0 - 12.0) < 1e-6, "it lasts 12 h now")
	tlui.call("_rename_outage", cid)
	await _frames(tree, 6)
	var dlg: ConfirmationDialog = tlui.get("_rename_dialog")
	var le := dlg.get_node("outage_name") as LineEdit if dlg != null else null
	_ok(le != null and dlg.visible, "Rename opens a dialog")
	if le != null:
		le.text = "Ice storm night"
		await HarnessInput.click(vp, HarnessInput.center_of(dlg.get_ok_button()))
		await _frames(tree, 6)
		if dlg.visible:
			dlg.get_ok_button().pressed.emit()
			await _frames(tree, 6)
	_ok(str((xw.call("outages") as Array)[0]["label"]) == "Ice storm night", "renamed")

	# --- 4. forward, then back
	var steps := [
		[t0 - MIN, true, "the minute before"], [t0, false, "the start minute"],
		[t0 + 6.0, false, "in the middle"], [t1 - MIN, false, "the last minute"], [t1, true, "the end minute"],
		[t1 - MIN, false, "back: the last minute"], [t0 + 6.0, false, "back: the middle"],
		[t0, false, "back: the start minute"], [t0 - MIN, true, "back: the minute before"]]
	for s: Array in steps:
		await _at(main, view, float(s[0]))
		var up := bool(s[1])
		_ok((_lights(xw) > 0.99) == up and _house_up(view, gid) == up and bool(view.call("house_dark", _pid)) != up,
			"%s: lights %.2f, the house %s (want %s)" % [str(s[2]), _lights(xw), "up" if _house_up(view, gid) else "down", "up" if up else "down"])
	await _at(main, view, t0 + 6.0)
	await _secs(tree, 1.5)
	var lit := _lit_count(main)
	print("outage: lit in the cut: %s" % str(lit))
	_ok(int(lit["glass"]) == 0 and int(lit["lamps"]) == 0, "in the cut the house's windows and lamps are dark (%s)" % str(lit))
	await _shot(vp, "02_cut_on")

	# --- 5. removed
	await _at(main, view, t0 + 3.0)
	tlui.set("_storm_ms", -10000)
	track.queue_redraw()
	await _frames(tree, 4)
	for h: Dictionary in (tlui.get("_storm_hits") as Array):
		if str(h["id"]) == cid:
			hit = h
	at = track.get_global_transform() * Vector2((float(hit["x0"]) + float(hit["x1"])) * 0.5, (float(hit["y0"]) + float(hit["y1"])) * 0.5)
	await HarnessInput.mouse_move(vp, at)
	await _right_click(vp, at)
	await _frames(tree, 8)
	menu.id_pressed.emit(12)
	menu.hide()
	await _frames(tree, 6)
	await _at(main, view, t0 + 3.0)
	_ok((xw.call("outages") as Array).is_empty(), "Remove takes it off")
	_ok(_lights(xw) > 0.99 and _house_up(view, gid), "and the lights and the house are up again")
	var audit := UiAudit.run(vp)
	_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors (%s)" % UiAudit.summary_line(audit))
	print("outage: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
