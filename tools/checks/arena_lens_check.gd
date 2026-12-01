extends RefCounted

## Arenas lens on Mount Vernon (sandbox, read-only):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/arena_lens_check.gd -UserArgs @("--window-size=1280x720")
## The flag opens, a tap focuses a ring, Esc returns, Structure shows no
## percent, a flow row opens the existing faceplate, and the graph save does
## not record the lens.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("arena-lens %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var gv: Node = main.find_child("SystemGraphView", true, false)
	_ok(gv != null, "graph view exists")
	if gv == null:
		return {"ok": false}
	var scale_before := Engine.time_scale
	gv.call("open_graph_view")
	await _settle(tree, 20)
	# Sample after the graph is open. Opening restores the saved lens, so a
	# reading taken before open_graph_view is the closed-graph default.
	var side_l := bool(gv.get("_sidebar_l_open"))
	var side_r := bool(gv.get("_sidebar_r_open"))
	var mode_before := str(gv.get("_graph_view_mode"))
	gv.call("_on_mode_chip_pressed", "arenas")
	await _settle(tree, 8)
	_ok(str(gv.get("_graph_view_mode")) == "arenas", "lens is arenas")
	_ok(not bool(gv.get("_sidebar_l_open")) and not bool(gv.get("_sidebar_r_open")),
			"sidebars folded")
	_ok(not bool(gv.call("operator_mode")), "operator mode stays off")
	_ok(is_equal_approx(Engine.time_scale, scale_before), "time scale unchanged")
	var flag: Node = gv.find_child("ArenaFlag", true, false)
	_ok(flag != null and flag.visible, "flag is up")
	if flag == null:
		return {"ok": false}
	await _settle(tree, 4)
	_ok(flag.size.y > 200.0, "flag has a size (%s)" % str(flag.size))
	var chip: Node = (gv.get("_mode_chip_btns") as Dictionary).get("arenas")
	if chip is Control:
		var vr := tree.root.get_visible_rect()
		var cr := (chip as Control).get_global_rect()
		_ok(vr.encloses(cr), "Arenas chip sits in the window %s" % str(cr))
	var saved: Dictionary = gv.call("collect_save_state")
	_ok(str(saved.get("view_mode", "")) == mode_before,
			"save keeps the previous lens (%s)" % str(saved.get("view_mode", "")))
	_ok(bool(saved.get("sidebar_l_open", false)) == side_l
			and bool(saved.get("sidebar_r_open", false)) == side_r,
			"save keeps the previous sidebars")
	var cams: Dictionary = saved.get("canvas_view_cams", {}) as Dictionary
	_ok(not cams.has("arenas"), "canvas cameras have no arenas key")
	var hit := str(flag.call("press_at", flag.call("ring_center", "water")))
	_ok(hit == "water", "a tap on the water ring focuses it (%s)" % hit)
	await _settle(tree, 30)
	var station: Node = flag.find_child("ArenaStation", true, false)
	_ok(station != null and station.visible, "water station is open")
	if station == null:
		return {"ok": false}
	var closure: Dictionary = gv.call("compute_closure_metrics")
	var water: Dictionary = (closure.get("channels", {}) as Dictionary).get("water", {}) as Dictionary
	var pct := int(round(float(water.get("closure_pct", 0.0)) * 100.0))
	var body := str(station.call("body_text"))
	_ok(body.contains("%d%% closed" % pct) or body.contains("%d%%" % pct),
			"headline matches water closure %d (%s)" % [pct, body.replace("\n", " | ")])
	_ok(body.contains("On hand") and body.contains("Made here"),
			"water station shows the supply")
	var items: Array = gv.call("arena_items")
	var worst: Dictionary = ArenaBoard.worst("water", items)
	_ok(str(station.call("worst_id")) == str(worst.get("id", "")),
			"worst row is the board's pick")
	if not str(worst.get("id", "")).is_empty():
		var btn: Button = station.find_child("Worst", true, false) as Button
		_ok(btn != null and btn.visible, "worst row is shown")
		if btn != null:
			btn.pressed.emit()
			await _settle(tree, 3)
			var face := station.find_child("ArenaFaceplate", true, false)
			_ok(face != null and face.visible, "faceplate opens")
			_ok(str(gv.get("_graph_view_mode")) == "arenas", "faceplate stays on the flag")
			var lens: Node = gv.get("_graph_canvas")
			var proc: Node = lens.call("process_lens") if lens != null and lens.has_method("process_lens") else null
			_ok(proc == null or not bool(proc.call("is_active")), "process lens is not the mode")
	var focus := tree.root.gui_get_focus_owner()
	if focus != null:
		focus.release_focus()
	var ev := InputEventKey.new()
	ev.keycode = KEY_ESCAPE
	ev.pressed = true
	gv.call("_input", ev)
	await _settle(tree, 2)
	_ok(str(flag.call("focused_id")).is_empty() or station.find_child("ArenaFaceplate", true, false) == null
			or not (station.find_child("ArenaFaceplate", true, false) as CanvasItem).visible,
			"Esc puts away the top layer")
	if not str(flag.call("focused_id")).is_empty():
		gv.call("_input", ev)
		await _settle(tree, 2)
	_ok(str(flag.call("focused_id")).is_empty(), "Esc returns to the whole flag")
	flag.call("press_at", flag.call("ring_center", "structure"))
	await _settle(tree, 4)
	var struct_body := str(station.call("body_text"))
	_ok(struct_body.contains("Not closed yet"), "structure says it is not closed")
	_ok(struct_body.contains("Present"), "structure says it is present")
	_ok(not struct_body.contains("%"), "structure shows no percent (%s)" % struct_body.replace("\n", " | "))
	_ok(struct_body.contains("Beds and shelter"), "structure says what is missing")
	flag.call("press_at", flag.call("ring_center", "information"))
	await _settle(tree, 4)
	var info_body := str(station.call("body_text"))
	_ok(info_body.contains("Not closed yet") and not info_body.contains("%"),
			"information is present and not closed")
	var audit := UiAudit.run(tree.root)
	var station_errors := 0
	for f in audit.get("findings", []):
		if str(f.get("severity", "")) != "error":
			continue
		if str(f.get("path", "")).contains("ArenaFlag") or str(f.get("path", "")).contains("ArenaStation"):
			station_errors += 1
			print("arena-lens audit: %s" % str(f))
	_ok(station_errors == 0, "station UiAudit has 0 errors")
	gv.call("_on_mode_chip_pressed", "freeform")
	await _settle(tree, 4)
	var canvas: Node = gv.get("_graph_canvas")
	_ok(str(gv.get("_graph_view_mode")) == "freeform" and canvas != null and canvas.visible,
			"freeform still edits")
	_ok(not bool(gv.call("operator_mode")), "leaving the flag does not lock edits")
	return {"ok": _fails.is_empty()}
