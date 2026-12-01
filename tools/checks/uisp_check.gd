extends RefCounted

## Network Designer Phase 5 on a real world (sandbox): UISP against
## UispFakeServer on 127.0.0.1 (nothing reaches a real UISP; the names in the
## shots are fixture names).
##   1. Settings → Network monitoring filled with REAL clicks and typing: the
##      address and token, Save and connect → CONNECTED, every step green.
##   2. The Network Designer lists "From UISP": it imports 6 devices / 4 links.
##   3. A design of our own applied to the site, then a REAL click on Bind to
##      UISP: two bound (by name, by model), one to pick; picking it on its
##      card and applying again puts uisp_device_id on the graph nodes.
##   4. UiAudit on the settings page and the designer.
##
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/uisp_check.gd -Label uisp -Timeout 900

const TOKEN := "0123456789abcdef-check-token-0000"
const CFG := "user://uisp_check_settings.cfg"

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("uisp_check %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _until(tree: SceneTree, cond: Callable, timeout_s: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()):
		if (Time.get_ticks_msec() - t0) / 1000.0 > timeout_s:
			return false
		await tree.process_frame
	return true


func _shot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _click(tree: SceneTree, vp: Viewport, c: Control) -> void:
	var n: Node = c.get_parent()
	while n != null and not (n is ScrollContainer):
		n = n.get_parent()
	if n != null:
		(n as ScrollContainer).ensure_control_visible(c)
	await _settle(tree, 2)
	await HarnessInput.click(vp, HarnessInput.center_of(c))
	await _settle(tree, 3)


## Type into the focused control, one key at a time.
func _type(tree: SceneTree, vp: Viewport, text: String) -> void:
	for i in text.length():
		for pressed in [true, false]:
			var ev := InputEventKey.new()
			ev.pressed = pressed
			ev.unicode = text.unicode_at(i)
			vp.push_input(ev, true)
		await tree.process_frame


func _find_script(root: Node, tail: String) -> Node:
	if root.get_script() != null and str((root.get_script() as Script).resource_path).ends_with(tail):
		return root
	for c in root.get_children():
		var r := _find_script(c, tail)
		if r != null:
			return r
	return null


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	DirAccess.remove_absolute(CFG)
	var svc := UispService.find()
	_ok(svc != null, "Main owns the UISP service")
	if svc == null:
		return {"ok": false, "failures": _fails}
	svc.profiles_path = CFG
	var srv := UispFakeServer.new()
	srv.token = TOKEN
	srv.load_fixture()
	main.add_child(srv)
	_ok(srv.start(39700 + randi() % 200) > 0, "fake UISP on 127.0.0.1:%d" % srv.port)

	# 1. The settings page with real clicks and typing.
	main.call("open_settings_page", "Network monitoring")
	await _settle(tree, 20)
	var tab := _find_script(tree.root, "uisp_settings_tab.gd") as Control
	_ok(tab != null and tab.is_visible_in_tree(), "Settings → Network monitoring is open")
	if tab == null:
		return _finish(main, srv, svc)
	tab.set("profiles_path", CFG)
	tab.call("_load_profiles")
	await _settle(tree, 3)
	var url_ed := tab.find_child("uisp_url", true, false) as LineEdit
	var tok_ed := tab.find_child("uisp_token", true, false) as LineEdit
	await _click(tree, vp, url_ed)
	await _type(tree, vp, "http://127.0.0.1:%d" % srv.port)
	await _click(tree, vp, tok_ed)
	await _type(tree, vp, TOKEN)
	await _settle(tree, 3)
	var prev := tab.get("_url_preview") as Label
	_ok(prev.text.contains("http://127.0.0.1:%d/nms/api/v2.1" % srv.port), "the address preview (%s)" % prev.text)
	var btn := tab.find_child("uisp_connect", true, false) as Button
	_ok(btn != null and not btn.disabled, "Save and connect is enabled")
	await _click(tree, vp, btn)
	var up := await _until(tree, func() -> bool: return svc.is_connected_uisp() and svc.polls >= 2, 10.0)
	_ok(up, "a real click connects and polls (%d devices, %d links)" % [svc.device_rows.size(), svc.link_rows.size()])
	await _settle(tree, 70)
	var steps: Array = tab.get("_steps")
	var green := 0
	for l in steps:
		if (l as Label).text.begins_with("✓"):
			green += 1
	_ok(green == 4, "all four steps green (%d)" % green)
	_ok(UispProfiles.active(CFG).get("token", "") == TOKEN, "the profile is saved (in the sandbox's file)")
	var a1 := UiAudit.run(vp)
	_ok(int(a1.get("errors", 0)) == 0, "the settings page audits clean (%s)" % UiAudit.summary_line(a1))
	await _shot(main, "01_settings_connected")
	var tl := ServiceLocator.timeline_ui()
	var panel: Variant = tl.get("_settings_panel") if tl != null else null
	if panel != null and (panel as Object).has_method("close"):
		panel.call("close")
	await _settle(tree, 6)

	# 2. Import.
	var ui: Control = main.call("open_netlab", {})
	await _settle(tree, 10)
	var entries: Array = ui.get("_entries")
	var has_uisp := false
	for e in entries:
		if str(e.get("kind", "")) == "uisp":
			has_uisp = true
	_ok(has_uisp, "the Designs list offers From UISP")
	_ok(bool(ui.call("import_from_uisp")), "From UISP opens")
	await _settle(tree, 6)
	var sp: Dictionary = ui.call("spec")
	_ok((sp["devices"] as Array).size() == 6 and (sp["links"] as Array).size() == 4,
		"it imports 6 devices and 4 links (%d, %d)" % [(sp["devices"] as Array).size(), (sp["links"] as Array).size()])
	await _shot(main, "02_imported")

	# 3. Bind a design of our own, applied to the site.
	var mine := NetSpec.empty("Bind test")
	mine["id"] = "uisp_bind_test"
	var u1 := NetSpec.add_device(mine, "ui_er_x", "Edge router")
	var u2 := NetSpec.add_device(mine, "ui_u6_lite", "Shed AP")
	var u3 := NetSpec.add_device(mine, "ui_lbe_5ac_gen2", "Bridge")
	NetSpec.connect_devices(mine, u1, u2)
	ui.call("open", {"spec": mine})
	await _settle(tree, 8)
	ui.call("apply")
	await _settle(tree, 6)
	var bind_btn := ui.find_child("uisp_bind", true, false) as Button
	_ok(bind_btn != null, "Bind to UISP is offered")
	# At 720 the Designs column is a header flyout: open it as a player would.
	var shell: Variant = ui.call("shell")
	var folded := shell != null and bool(shell.call("is_folded"))
	if folded and not bool(shell.call("left_popup_shown")):
		shell.call("show_left_popup")
		await _settle(tree, 4)
	if bind_btn != null:
		await _click(tree, vp, bind_btn)
	if folded and bool(shell.call("left_popup_shown")):
		shell.call("hide_left_popup")
		await _settle(tree, 4)
	var res: Dictionary = ui.get("uisp_bind_result")
	_ok(str((res.get("bound", {}) as Dictionary).get(u1, "")) == "dev-er", "a real click binds the router by name")
	_ok(str((res.get("bound", {}) as Dictionary).get(u2, "")) == "dev-ap", "and the AP by its model")
	_ok((res.get("ambiguous", []) as Array).size() == 1, "the radio has two candidates")
	ui.call("select_device", u3)
	await _settle(tree, 4)
	var opt := ui.find_child("card_uisp", true, false) as OptionButton
	_ok(opt != null, "its card offers the UISP device")
	if opt != null:
		var idx := -1
		for i in opt.item_count:
			if str(opt.get_item_metadata(i)) == "dev-ptp-b":
				idx = i
		opt.select(idx)
		opt.item_selected.emit(idx)
		await _settle(tree, 3)
	ui.call("apply")
	await _settle(tree, 6)
	var gm: Variant = ServiceLocator.graph().get("model")
	var on_graph := {}
	for it in gm.get("items"):
		var s2: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
		if str(s2.get("net_design", "")) == "uisp_bind_test":
			on_graph[str(s2.get("net_uid", ""))] = str(s2.get("uisp_device_id", ""))
	_ok(on_graph.get(u1, "") == "dev-er" and on_graph.get(u2, "") == "dev-ap" and on_graph.get(u3, "") == "dev-ptp-b",
		"the graph nodes carry their UISP ids (%s)" % str(on_graph))
	var a2 := UiAudit.run(vp)
	_ok(int(a2.get("errors", 0)) == 0, "the designer audits clean (%s)" % UiAudit.summary_line(a2))
	await _shot(main, "03_bound")
	ui.call("close")
	return _finish(main, srv, svc)


func _finish(main: Node, srv: UispFakeServer, svc: UispService) -> Dictionary:
	svc.disconnect_uisp()
	svc.profiles_path = UispProfiles.PATH
	srv.stop()
	srv.queue_free()
	DirAccess.remove_absolute(CFG)
	print("uisp_check: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "failures": _fails}
