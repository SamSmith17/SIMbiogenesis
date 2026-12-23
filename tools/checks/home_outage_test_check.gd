extends RefCounted

## The outage test with REAL clicks (F-061 P8, sandbox). The house is the world's own placed
## one with the most things in it, else a demo house:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_outage_test_check.gd -Label home_outage_test -Timeout 1500
## and at 720 (-UserArgs @("--window-size=1280x720")).
##  1. backup gear placed, an interlock, the house wired, its own service on;
##  2. a real click on Outage test…, the coldest week (or the estimate), a real click on Run:
##     progress moves, three results come back (no backup, a generator, a battery), each with a
##     week of temperatures; the live house is unchanged (its hash); UiAudit; a shot;
##  3. no backup is colder than the generator; the generator burned fuel; the cancel button stops
##     a second run;
##  4. Save sheet: the Markdown and HTML exist, carry "Ask your electrician" and the sources, and
##     never the world's name, its place label or its coordinates.
## Never prints the house's address, its OSM tags or its building_spec.

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")
var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("outage-test %s: %s" % ["PASS" if cond else "FAIL", what])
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


func _click_tool(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, id: String) -> void:
	var shell := ui.shell()
	var folded := shell.is_folded()
	if folded:
		shell.show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button(id)))
	if folded:
		shell.hide_left_popup()
	await _frames(tree, 6)


func _pt(ui: HomeDesignerModal, p: Vector2) -> Vector2:
	var cv := ui.canvas()
	return cv.get_global_transform() * cv.to_screen(p)


## Drags a palette button onto a plan point, as the furnish check does.
func _place(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String, at: Vector2) -> bool:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		return false
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await _frames(tree, 3)
	var a := HarnessInput.center_of(b)
	var to := _pt(ui, at)
	await HarnessInput.mouse_move(vp, a)
	await HarnessInput.mouse_press(vp, a, true)
	for i in range(1, 15):
		await HarnessInput.mouse_move(vp, a.lerp(to, float(i) / 14.0), false, false, true)
	await _frames(tree, 3)
	HarnessInput._push_motion(vp, to, false, false, true)
	await HarnessInput.mouse_press(vp, to, false)
	await _frames(tree, 14)
	return true


func _furnace(ui: HomeDesignerModal) -> Dictionary:
	for it: Dictionary in ui.furniture():
		if str(it.get("module", it.get("catalog", ""))) == "furnace":
			return it
	return {}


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
	var d := HouseDemo.doc()
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), d)
	spec["foundation"] = "stem"
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, at.x, at.y, 0.0)
	await _frames(main.get_tree(), 30)
	return pid


## Words the sheet must never hold: the world's name, its place label's identifying parts,
## its coordinates at 3 dp. Never printed.
func _private_words() -> Array:
	var out: Array = []
	var rec := WorldSession.active_record()
	var nm := str(rec.get("name", "")).strip_edges()
	if nm.length() >= 4:
		out.append(nm)
	var map: Dictionary = rec.get("map", {}) if rec.get("map", {}) is Dictionary else {}
	var label := str(map.get("label", ""))
	var parts := label.split(",")
	var i := 0
	for p: String in parts:
		var t := p.strip_edges()
		var has_digit := RegEx.create_from_string("[0-9]").search(t) != null
		if t.length() >= 4 and (has_digit or i < 2):
			out.append(t)
		i += 1
	if map.has("lat"):
		out.append("%.3f" % float(map["lat"]))
		out.append("%.3f" % float(map["lon"]))
	return out


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	main.set("time_scale", 0.0)
	main.set("day_time", 12.0)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	var model := HouseServices.model_of(main)
	var view := HouseServices.view(main)
	var pid := _house_of(main)
	if pid == "":
		pid = await _demo(main)
	DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 30)
	var ui := main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
	_ok(ui != null and ui.is_open() and view != null, "the house designer opens on the house")
	if ui == null or view == null:
		return {"ok": false, "fails": _fails}
	if ui.shell().is_folded():
		ui.shell().show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button("services")))
	ui.shell().hide_left_popup()
	await _frames(tree, 10)
	var sp: HouseServicesPanel = ui.get("_svc")

	# --- 1. gear, an interlock, wired, the service on
	if not bool((HouseBackupParts.of(ui.doc())["generator"] as Dictionary)["placed"]):
		sp.place_for_me()
		await _secs(tree, 1.0)
	sp.call("_on_transfer", "interlock")
	await _frames(tree, 6)
	# the test is about the heat: a house with no furnace gets one, as the furnace check does
	if _furnace(ui).is_empty():
		await _click_tool(ui, tree, vp, "furnish")
		var spots: Array = []
		for r: Dictionary in HouseRooms.rooms(ui.doc()):
			if int(r.get("storey", 0)) == 0 and not bool(r.get("zone", false)):
				spots.append(r["point"])
		spots.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.length() < b.length())
		for at: Vector2 in spots.slice(0, 6):
			await _place(ui, tree, vp, "mod_furnace", at)
			if not _furnace(ui).is_empty():
				break
		await _click_tool(ui, tree, vp, "services")
		sp = ui.get("_svc")
	_ok(not _furnace(ui).is_empty(), "the house has a furnace")
	var wire := ui.find_child("svc_auto", true, false) as Button
	if wire != null and not wire.disabled:
		await _click(tree, vp, wire)
		await _secs(tree, 2.0)
	var tog := ui.find_child("svc_service_on", true, false) as CheckButton
	if tog != null and not tog.button_pressed:
		await _click(tree, vp, tog)
		await _frames(tree, 10)
		var dlg := sp.service_confirm()
		if dlg != null and dlg.visible:
			dlg.get_ok_button().pressed.emit()
			await _frames(tree, 10)
	_ok(sp.service_on(), "the house has its own service")
	sp = ui.get("_svc")
	view.call("_tick_house_power", float(main.call("get_absolute_hours")))
	await _frames(tree, 6)

	# --- 2. the window, a real click on Run
	var ot := ui.find_child("svc_outage_test", true, false) as Button
	_ok(ot != null, "the Home power card has Outage test…")
	if ot == null:
		return {"ok": false, "fails": _fails}
	await _click(tree, vp, ot)
	await _frames(tree, 10)
	var win := ui.find_child("HouseOutageWindow", true, false)
	_ok(win != null, "the outage test window opens")
	if win == null:
		return {"ok": false, "fails": _fails}
	var week := win.find_child("out_week", true, false) as OptionButton
	print("outage-test: week choice '%s'" % (str(week.get_item_metadata(week.selected)) if week != null else "?"))
	var h0 := int(win.call("live_hash"))
	var run_b := win.find_child("out_run", true, false) as Button
	var prog := win.find_child("out_progress", true, false) as ProgressBar
	var t_start := Time.get_ticks_msec()
	await _click(tree, vp, run_b)
	_ok(bool(win.call("is_running")), "a real click on Run starts the test on a worker")
	var saw_mid := false
	for _i in 600:
		await tree.process_frame
		if prog != null and prog.value > 0.02 and prog.value < 0.98:
			saw_mid = true
		if not bool(win.call("is_running")):
			break
	var ms := Time.get_ticks_msec() - t_start
	var res: Array = win.call("results")
	print("outage-test: ran in %d ms" % ms)
	_ok(not bool(win.call("is_running")) and res.size() == 3, "three results come back (%d)" % res.size())
	_ok(saw_mid, "the progress bar moved while it ran")
	if res.size() != 3:
		return {"ok": false, "fails": _fails}
	for r: Dictionary in res:
		print("outage-test: %s min %.2f C, below15 %.1f h, no heat %.1f h, fuel %.1f L, refuels %d, overloads %d, stayed on %d"
			% [str(r["id"]), float(r["min_c"]), float(r["below15_h"]), float(r["no_heat_h"]), float(r["fuel_l"]),
				int(r["refuels"]), (r["overloads"] as Array).size(), (r["stayed_on"] as Array).size()])
		_ok((r["temps"] as PackedFloat32Array).size() == HouseOutageTest.WEEK_H + 1, "%s has a week of temperatures" % str(r["id"]))
	_ok(int(win.call("live_hash")) == h0, "the live house is unchanged by the test")
	_ok(win.find_child("out_cell_0_0", true, false) != null, "the results table is filled in")
	var audit := UiAudit.run(vp)
	print("outage-test: ui audit - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "no UI audit errors with the window open")
	await _shot(vp, "01_outage_test")

	# --- 3. what it says
	var by := {}
	for r: Dictionary in res:
		by[str(r["id"])] = r
	_ok(float(by["none"]["min_c"]) < float(by["generator"]["min_c"]), "no backup is colder than the generator")
	_ok(float(by["generator"]["fuel_l"]) > 0.0, "the generator burned fuel")
	_ok(float(by["none"]["no_heat_h"]) > 1.0, "no backup has hours without heat")
	# cancel a second run
	await _click(tree, vp, run_b)
	var cancel_b := win.find_child("out_cancel", true, false) as Button
	await _click(tree, vp, cancel_b)
	for _i in 600:
		await tree.process_frame
		if not bool(win.call("is_running")):
			break
	_ok(not bool(win.call("is_running")), "Cancel stops a run")
	if (win.call("results") as Array).is_empty():
		win.call("run_now")

	# --- 4. the sheet
	var out_dir := "user://house_backup_sheets_check"
	var paths: Array = win.call("save_sheet", out_dir)
	_ok(paths.size() == 2 and FileAccess.file_exists(str(paths[0])) and FileAccess.file_exists(str(paths[1])), "Save sheet writes Markdown and HTML")
	if paths.size() == 2:
		var md := FileAccess.get_file_as_string(str(paths[0]))
		var ht := FileAccess.get_file_as_string(str(paths[1]))
		_ok(md.contains("Ask your electrician") and md.contains("(estimate)") and md.contains("Outage test"), "the sheet has its sections")
		var leaked := 0
		for w: String in _private_words():
			if md.contains(w) or ht.contains(w):
				leaked += 1
		_ok(leaked == 0, "the sheet never holds the world's name, place or coordinates (%d leaked)" % leaked)
		print("outage-test: sheet %d lines" % md.split("\n").size())
		for p: Variant in paths:
			DirAccess.remove_absolute(str(p))
	(win.get("_frame") as ModalFrame).close()
	ui.close()
	await _frames(tree, 10)
	print("outage-test: %d failures" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
