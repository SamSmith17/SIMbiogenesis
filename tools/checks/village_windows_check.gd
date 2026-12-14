extends RefCounted

## The village's charter and chronicle windows with REAL clicks (F-056, sandbox):
##   tools\harness.ps1 -World "Radial Ten Year One" -RunScript res://tools/checks/village_windows_check.gd -Label village_windows
##   ... -Label village_windows_720 -UserArgs @("--window-size=1280x720")
##
## Needs a world with a village (tools/fixes/closed_loop_world.gd with a design
## that has a charter, e.g. bombay_ten_v14).
## 1. The village is loaded from the world, day 0 has run, project kits are held;
## 2. the HUD pill opens the charter by a REAL click; every tab; UiAudit;
## 3. Agenda: Hold and Allow on a planned project, Order now, by REAL clicks;
## 4. Charter: a goal's target typed, Apply by a REAL click -> saved;
## 5. the clock jumps 3 days forward: 3 days lived, a scrub back lives none;
## 6. the saved file read back gives the same agenda;
## 7. the chronicle by its footer button, its months, Export; UiAudit.

const PREFIX := "village_windows"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("%s %s: %s" % [PREFIX, "PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(tree: SceneTree, secs: float) -> void:
	await tree.create_timer(secs, true, false, true).timeout


func _click(vp: Viewport, tree: SceneTree, c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
			break
		p = p.get_parent()
	await tree.process_frame
	await tree.process_frame
	HarnessInput.click(vp, HarnessInput.center_of(c))
	await tree.process_frame
	await tree.process_frame


func _audit(vp: Viewport, what: String) -> void:
	var res := UiAudit.run(vp)
	print("%s: audit %s: %s" % [PREFIX, what, UiAudit.summary_line(res)])
	for f in (res.get("findings", []) as Array):
		if str((f as Dictionary).get("severity", "")) == "error":
			print("%s:   %s" % [PREFIX, str(f)])
	_ok(int(res.get("errors", 0)) == 0, "UiAudit 0 errors on %s" % what)


func _shot(vp: Viewport, harness: Node, name: String) -> void:
	var lbl: Variant = harness.get("_shots_label") if harness != null else null
	var dir := "user://screenshots/" + (str(lbl) if lbl != null and str(lbl) != "" else PREFIX)
	DirAccess.make_dir_recursive_absolute(dir)
	vp.get_texture().get_image().save_png("%s/%s.png" % [dir, name])


func _find(root: Node, n: String) -> Control:
	return root.find_child(n, true, false) as Control


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	main.set("time_scale", 0.0)
	CursorController.set_paused(true)
	await _wait(tree, 2.0)
	# World toasts draw over modals and take clicks (the AI-inbox toast lands
	# a few seconds after a load): out of the way for the whole check.
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	var rt: Node = main.call("village") if main.has_method("village") else null
	_ok(rt != null, "Main made the village runtime")
	if rt == null:
		return {"ok": false, "fails": _fails}
	_ok(bool(rt.call("active")), "the world has a village")
	if not bool(rt.call("active")):
		return {"ok": false, "fails": _fails}
	await _wait(tree, 1.0)
	var host: VillageHost = rt.get("host")
	_ok(host.agenda.last_day() >= 0, "day 0 has run (last day %d)" % host.agenda.last_day())
	var held := 0
	for r in (main.find_child("TerrainLoader", true, false).call("placed_prop_records") as Array):
		if bool((r as Dictionary).get("village_hold", false)):
			held += 1
	_ok(held > 0, "%d project kits held back from the deploy" % held)

	# 2. The pill and the charter.
	var pill := main.get_node_or_null("UILayer/VillagePill") as Button
	_ok(pill != null and pill.visible, "the HUD pill shows: \"%s\"" % (pill.text if pill != null else ""))
	if pill != null and pill.visible:
		await _click(vp, tree, pill)
		await _wait(tree, 0.5)
	var win: Node = main.get("_village_window")
	_ok(win != null and bool(win.call("is_open")), "a REAL click on the pill opened the charter")
	if win == null or not bool(win.call("is_open")):
		return {"ok": false, "fails": _fails}
	var fr: ModalFrame = win.call("frame")
	_ok(_find(fr, "goal_0") != null, "the charter tab lists the goals")
	await _wait(tree, 0.4)
	_shot(vp, harness, "01_charter")
	_audit(vp, "the charter tab")

	# 3. The agenda.
	await _click(vp, tree, _find(fr, "tab_agenda"))
	await _wait(tree, 0.4)
	_ok(str(win.call("tab")) == "agenda", "a REAL click on Agenda")
	var planned := ""
	for p: Dictionary in host.agenda.projects:
		if str(p["state"]) == "proposed" and host.agenda.waiting_on(str(p["id"])).is_empty() \
				and float(p["usd"]) < host.agenda.ledger.cash * 0.5:
			planned = str(p["id"])
			break
	_ok(not planned.is_empty(), "a planned project to try (%s)" % planned)
	if not planned.is_empty():
		var hb := _find(fr, "hold_" + planned)
		_ok(hb != null, "its Hold button")
		if hb != null:
			await _click(vp, tree, hb)
			_ok(str(host.agenda.project(planned)["state"]) == "held", "a REAL click on Hold holds it")
		await _wait(tree, 0.3)
		var ab := _find(fr, "allow_" + planned)
		if ab != null:
			await _click(vp, tree, ab)
		_ok(str(host.agenda.project(planned)["state"]) == "proposed", "a REAL click on Allow puts it back")
		var cash0 := host.agenda.ledger.cash
		await _wait(tree, 0.3)
		var ob := _find(fr, "order_" + planned)
		if ob != null:
			await _click(vp, tree, ob)
		if str(host.agenda.project(planned)["state"]) != "ordered":
			print("%s: Order now did not order it (waiting on: %s, fund $%d)" % [PREFIX,
				str(host.agenda.waiting_on(planned)), roundi(host.agenda.ledger.cash)])
		_ok(str(host.agenda.project(planned)["state"]) == "ordered" and host.agenda.ledger.cash < cash0,
			"a REAL click on Order now buys it ($%d left)" % roundi(host.agenda.ledger.cash))
	await _wait(tree, 0.4)
	_shot(vp, harness, "02_agenda")
	_audit(vp, "the agenda tab")
	await _click(vp, tree, _find(fr, "tab_money"))
	await _wait(tree, 0.4)
	_ok(_find(fr, "money_tiles") != null and _find(fr, "months") != null, "the money tab: tiles and months")
	_shot(vp, harness, "03_money")
	_audit(vp, "the money tab")

	# 4. Edit a goal and Apply.
	await _click(vp, tree, _find(fr, "tab_charter"))
	await _wait(tree, 0.3)
	var tgt := _find(fr, "g0_target") as SpinBox
	_ok(tgt != null, "the first goal's target field")
	var want := -1.0
	if tgt != null:
		want = float(tgt.value) + 5.0 if float(tgt.value) < 900.0 else float(tgt.value) - 5.0
		var le := tgt.get_line_edit()
		await _click(vp, tree, le)
		le.select_all()
		le.text = str(int(want))
		le.text_submitted.emit(le.text)
		await tree.process_frame
	var ap := _find(fr, "apply") as Button
	_ok(ap != null and not ap.disabled, "Apply is on after an edit")
	if ap != null:
		await _click(vp, tree, ap)
	var g0: Dictionary = (host.agenda.charter["goals"] as Array)[0]
	_ok(absf(float(g0["target"]) - want) < 0.01, "a REAL click on Apply saved the goal (%.0f)" % float(g0["target"]))

	# 5. Days go forward only.
	var d0 := host.agenda.last_day()
	var t0 := float(main.call("get_absolute_hours"))
	main.call("set_absolute_hours", t0 + 72.0)
	await _wait(tree, 1.5)
	_ok(host.agenda.last_day() == d0 + 3, "3 days later, 3 days lived (%d -> %d)" % [d0, host.agenda.last_day()])
	main.call("set_absolute_hours", t0 + 12.0)
	await _wait(tree, 1.2)
	_ok(host.agenda.last_day() == d0 + 3, "a scrub back lives no day")
	main.call("set_absolute_hours", t0)

	# 6. Read back what was saved.
	rt.call("save")
	var path := str(rt.get("_path"))
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	_ok(data is Dictionary, "the world's village file reads back (%s)" % path)
	if data is Dictionary:
		var h2 := VillageHost.new()
		h2.from_state((data as Dictionary).get("host", {}) as Dictionary)
		_ok(JSON.stringify(h2.agenda.to_dict()) == JSON.stringify(host.agenda.to_dict()), "the saved agenda is the live one")

	# 7. The chronicle.
	await _click(vp, tree, _find(fr, "to_chronicle"))
	await _wait(tree, 0.5)
	var cw: Node = main.get("_village_chronicle")
	_ok(cw != null and bool(cw.call("is_open")) and not bool(win.call("is_open")), "a REAL click on Chronicle… swaps the windows")
	if cw != null and bool(cw.call("is_open")):
		_ok(int(cw.call("months_shown")) >= 1, "the chronicle shows %d month(s)" % int(cw.call("months_shown")))
		_shot(vp, harness, "04_chronicle")
		_audit(vp, "the chronicle")
		var cfr: ModalFrame = cw.call("frame")
		await _click(vp, tree, _find(cfr, "export"))
		var ex := str(cw.call("last_export"))
		_ok(not ex.is_empty() and FileAccess.file_exists(ex), "a REAL click on Export wrote %s" % ex)
		if not ex.is_empty():
			print("%s: chronicle head:\n%s" % [PREFIX, FileAccess.get_file_as_string(ex).substr(0, 900)])
		await _click(vp, tree, _find(cfr, "close"))
		_ok(not bool(cw.call("is_open")), "Close")
	return {"ok": _fails.is_empty(), "fails": _fails}
