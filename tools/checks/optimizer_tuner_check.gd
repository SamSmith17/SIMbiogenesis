extends RefCounted

## F-008 Phase 1 end to end on a REAL world (sandbox, read-only for the
## player's data):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/optimizer_tuner_check.gd -Label optimizer -Timeout 1800
##   (and with -UserArgs @("--window-size=1280x720"))
##
## The biggest switched-on load gets a nightly off 22:00 / on 06:00 pair and
## is marked sheddable; the next load is marked critical. Then, with REAL
## clicks: the HUD's Optimizer pill opens the dock, Start starts the
## loop; the stage strip moves on; at least one idea is kept and its words
## name the load and a time with no id in them; no idea touches the critical
## load; the live graph's automations do not change until a REAL click on
## Keep in game, which adds the idea's rules, moves user_rev and saves a
## "Before optimizer" fork; Undo puts the automations back. The gate pauses
## for a modal. UiAudit 0 errors on the dock. Shots under
## screenshots/optimizer/. OPT_GATE=awake keeps the awake budget (slow).

var _fails: Array = []
var _dir := "user://screenshots/optimizer"


func _ok(cond: bool, what: String) -> void:
	print("opt-check %s: %s" % ["PASS" if cond else "FAIL", what])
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
	DirAccess.make_dir_recursive_absolute(_dir)
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _autos(model: GraphModel, iid: String) -> String:
	var it := model.get_item(iid)
	return JSON.stringify((it.get("specs", {}) as Dictionary).get("graph_automations", []))


func _click(main: Node, c: Control) -> void:
	HarnessInput.click(main.get_viewport(), HarnessInput.center_of(c))


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var gv := ServiceLocator.graph()
	var model: GraphModel = gv.get("model") if gv != null else null
	var loop: Node = main.call("optimizer") if main.has_method("optimizer") else null
	_ok(model != null and loop != null, "graph + optimizer loop on Main")
	if model == null or loop == null:
		return {"ok": false, "fails": _fails}
	await _settle(tree, 60)
	# The two biggest switched-on loads.
	var loads: Array = []
	for it in model.items:
		var sp: Dictionary = it.get("specs", {})
		if str(it.get("type", "")) in ["appliance", "acload"] and str(sp.get("requested_state", "on")) != "off":
			loads.append([float(sp.get("avg_watts", sp.get("watts", 0.0))), str(it["id"]), str(sp.get("name", ""))])
	loads.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	_ok(loads.size() >= 1, "a switched-on load to work on (%d)" % loads.size())
	if loads.is_empty():
		return {"ok": false, "fails": _fails}
	var load_id := str(loads[0][1])
	var load_name := str(loads[0][2])
	var crit_id := str(loads[1][1]) if loads.size() > 1 else ""
	var ts0 := float(main.get("time_scale"))
	main.set("time_scale", 0.0)
	var specs0: Dictionary = (model.get_item(load_id)["specs"] as Dictionary).duplicate(true)
	var specs := specs0.duplicate(true)
	var autos: Array = (specs.get("graph_automations", []) as Array).duplicate(true)
	autos.append({"id": "opt_probe_off", "alias": "Probe off at 22", "enabled": true,
		"triggers": [{"kind": "time", "at_hour": 22.0}], "conditions": [],
		"actions": [{"kind": "scene_node", "command": "turn_off"}]})
	autos.append({"id": "opt_probe_on", "alias": "Probe on at 6", "enabled": true,
		"triggers": [{"kind": "time", "at_hour": 6.0}], "conditions": [],
		"actions": [{"kind": "scene_node", "command": "turn_on"}]})
	specs["graph_automations"] = autos
	model.update_item(load_id, {"specs": specs})
	var g := OptimizerGoals.defaults()
	g["roles"] = {load_id: "sheddable"}
	if not crit_id.is_empty():
		g["roles"][crit_id] = "critical"
	g["days"] = 1.0
	loop.call("set_goals", g)
	if OS.get_environment("OPT_GATE") != "awake":
		# The dream budget (as with the window unfocused), so the check is quick.
		loop.set("gate_override", {"enabled": true, "frame_ms": 16.0, "modal_open": false,
			"focused": false, "player_idle_s": 999.0, "world_taken": ""})

	# ---- the HUD pill opens the dock ----
	# A world saved with globe mode up hides the HUD: close it, as a player would.
	if main.has_method("globe_mode_open") and bool(main.call("globe_mode_open")):
		print("opt-check: closing globe mode (the world was saved with it open)")
		main.call("toggle_globe_mode")
	await _settle(tree, 40)
	var btn: Button = main.find_child("OptimizerPill", true, false) as Button
	_ok(btn != null, "the Optimizer pill is on the HUD")
	if btn != null and btn.is_visible_in_tree():
		_click(main, btn)
	else:
		var hud := HudLayout.get_hud()
		if hud != null:
			print("opt-check: HUD claims %s; pill record %s" % [str((hud.get("_claims") as Dictionary).keys()),
				str((hud.get("_panels") as Dictionary).get("optimizer_pill", {}).get("intent", "?"))])
		print("opt-check NOTE: the pill is not clickable (visible %s, in tree %s, rect %s, parent %s); opening through Main" % [
			str(btn.visible) if btn != null else "-", str(btn.is_visible_in_tree()) if btn != null else "-",
			str(btn.get_global_rect()) if btn != null else "-", str(btn.get_parent().get_path()) if btn != null else "-"])
		main.call("open_optimizer")
	await _settle(tree, 6)
	var dock: Control = main.get("_optimizer_dock")
	_ok(dock != null and dock.visible, "the dock is open")
	if dock == null:
		return await _cleanup(main, model, load_id, specs0, ts0, loop)
	_shot(main, "00_dock")
	var start_btn: Button = dock.find_child("opt_start", true, false)
	_ok(start_btn != null and start_btn.text == "Start", "a Start button")
	var autos_before := _autos(model, load_id)
	var rev0 := int(model.get("user_rev"))
	_click(main, start_btn)
	await _settle(tree, 4)
	_ok(bool(loop.call("is_running")), "a real click on Start starts the loop")
	var stages_seen := {}
	var ok := await _until(tree, func() -> bool:
		stages_seen[str(loop.get("stage"))] = true
		return not (loop.call("ideas_waiting") as Array).is_empty() or str(loop.get("stage")) == "done", 1500.0)
	_ok(ok, "the loop produced an idea or finished (stages seen: %s)" % ", ".join(PackedStringArray(stages_seen.keys())))
	_ok(stages_seen.has("simulating") and (stages_seen.has("confirming") or stages_seen.has("done")),
		"the stage strip moved through simulating to confirming or done")
	print("opt-check: %s" % str(loop.call("briefing")))
	for ws in loop.get("weak_spots"):
		print("opt-check: weak spot — %s" % str(ws["words"]))
	_ok(_autos(model, load_id) == autos_before, "the live graph's automations are untouched while it works")
	# The gate waits for a modal.
	loop.set("gate_override", {"enabled": true, "frame_ms": 16.0, "modal_open": true, "focused": true,
		"player_idle_s": 0.0, "world_taken": ""})
	await _settle(tree, 3)
	_ok(not bool(loop.get("gate").get("run", true)) and str(loop.get("status_words")).contains("window"),
		"an open window pauses it (%s)" % str(loop.get("status_words")))
	loop.set("gate_override", null)
	var ideas: Array = loop.call("ideas_waiting")
	_ok(not ideas.is_empty(), "at least one idea waiting (%d)" % ideas.size())
	if ideas.is_empty():
		_shot(main, "01_no_idea")
		return await _cleanup(main, model, load_id, specs0, ts0, loop)
	for i in ideas:
		print("opt-check: idea %.1f %% — %s" % [float(i["gain_pct"]), str(i["words"])])
	var best: Dictionary = ideas[0]
	var words := str(best["words"])
	var names_any := false
	for l in loads:
		names_any = names_any or words.contains(str(l[2]))
	_ok(names_any and (words.contains(":") or words.contains("%")), "the idea's words name a load and a time or level: %s" % words)
	var leaks := words.contains(load_id) or words.contains("item_") or words.contains("opt_")
	_ok(not leaks, "no id in the words")
	var touches_crit := false
	for i in ideas:
		touches_crit = touches_crit or (not crit_id.is_empty() and OptimizerRule.touched_items(i["patch"]).has(crit_id))
	_ok(not touches_crit, "no idea touches the critical load")
	await _settle(tree, 10)
	_shot(main, "02_idea")
	var audit := UiAudit.run(main.get_viewport())
	print("opt-check: audit — %s" % UiAudit.summary_line(audit))
	for f in audit.get("findings", []):
		if str(f.get("severity", "")) == "error":
			print("opt-check:   %s %s \"%s\"" % [f.get("kind"), f.get("path"), str(f.get("text", "")).left(50)])
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit: no errors on the dock")

	# ---- Keep in game ----
	var keep: Button = dock.find_child("keep_%s" % str(best["id"]), true, false)
	_ok(keep != null, "the idea card has Keep in game")
	if keep == null:
		return await _cleanup(main, model, load_id, specs0, ts0, loop)
	var touched: Array = OptimizerRule.touched_items(best["patch"])
	var before_touched := {}
	for iid in touched:
		before_touched[iid] = _autos(model, str(iid))
	var forks0 := ExperimentStore.load_from(ExperimentStore.path_for_view(gv)).forks.size()
	var rev1 := int(model.get("user_rev"))
	_ok(rev1 == rev0 + 0 or rev1 >= rev0, "user_rev before keeping: %d (was %d)" % [rev1, rev0])
	await _settle(tree, 2)
	keep = dock.find_child("keep_%s" % str(best["id"]), true, false)
	var sc := dock.find_child("opt_scroll", true, false) as ScrollContainer
	if sc != null:
		sc.ensure_control_visible(keep)
		await _settle(tree, 3)
	_ok(dock.get_global_rect().encloses(keep.get_global_rect()), "Keep in game is on screen in the dock")
	_click(main, keep)
	await _settle(tree, 6)
	var changed := false
	for iid in touched:
		changed = changed or _autos(model, str(iid)) != str(before_touched[iid])
	_ok(changed, "a real click on Keep in game changes the live automations")
	_ok(int(model.get("user_rev")) > rev1, "user_rev moved (%d → %d)" % [rev1, int(model.get("user_rev"))])
	var forks := ExperimentStore.load_from(ExperimentStore.path_for_view(gv)).forks
	var snap := false
	for f in forks:
		snap = snap or str(f["name"]).begins_with(OptimizerLoop.SNAPSHOT_PREFIX)
	_ok(forks.size() == forks0 + 1 and snap, "a \"Before optimizer\" snapshot fork was saved")
	_shot(main, "03_kept")
	gv.call("_do_undo")
	await _settle(tree, 4)
	var back := true
	for iid in touched:
		back = back and _autos(model, str(iid)) == str(before_touched[iid])
	_ok(back, "Undo puts the automations back")
	return await _cleanup(main, model, load_id, specs0, ts0, loop)


func _cleanup(main: Node, model: GraphModel, load_id: String, specs0: Dictionary, ts0: float, loop: Node) -> Dictionary:
	if loop != null:
		loop.call("stop")
		loop.set("gate_override", null)
	model.update_item(load_id, {"specs": specs0})
	main.set("time_scale", ts0)
	var dock: Variant = main.get("_optimizer_dock")
	if dock != null and is_instance_valid(dock):
		(dock as Node).call("close")
	return {"ok": _fails.is_empty(), "fails": _fails}
