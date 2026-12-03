extends RefCounted

## Checkpoints end to end (F-041 P5, sandbox):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/checkpoints_check.gd -Label checkpoints
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/checkpoints_check.gd -Label checkpoints_720 -UserArgs @("--window-size=1280x720")
##
## 1. Two checkpoints taken the way the arrival runtime takes them (save_now
##    on its own frame, then the copy on a worker thread): the frame time of
##    every frame of the copy is measured, and each copy is hidden from the
##    world list and listed on the world;
## 2. the World panel's Checkpoints button and the window, by REAL clicks;
##    UiAudit on the window;
## 3. Go back to the FIRST checkpoint by two REAL clicks: the scene switches
##    to a fresh run whose WorldSession.fingerprint equals the one taken when
##    the checkpoint was made; the run it left is in the world trash with its
##    files as they were, and the run lists only the first checkpoint.
## Restores nothing: run it on the sandbox only.

const PREFIX := "checkpoints"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("%s %s: %s" % [PREFIX, "PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(tree: SceneTree, secs: float) -> void:
	await tree.create_timer(secs, true, false, true).timeout


## Take one checkpoint as the runtime does and measure the frames it costs.
## `fp` gets the world's fingerprint on the frame it is saved.
func _take(main: Node, tree: SceneTree, meta: Dictionary, fp: Dictionary = {}) -> Dictionary:
	# As the runtime does it: the flush on one frame, the snapshot on the next.
	var t0 := Time.get_ticks_usec()
	WorldSession.flush(main)
	var flush_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	await tree.process_frame
	var t1 := Time.get_ticks_usec()
	var saved := WorldSession.save_snapshot_now(main)
	var save_ms := float(Time.get_ticks_usec() - t1) / 1000.0
	fp.merge(WorldSession.fingerprint(main), true)
	var job := WorldCheckpoints.begin_copy(WorldSession.active_id(), meta)
	if not saved or job == null:
		return {}
	var frames := 0
	var worst_step := 0.0
	var worst_frame := 0.0
	job.start_async()
	var last := Time.get_ticks_usec()
	while true:
		await tree.process_frame
		var now := Time.get_ticks_usec()
		var fms := float(now - last) / 1000.0
		worst_frame = maxf(worst_frame, fms)
		if fms > 100.0:
			# Name what a slow frame spent its time on (F3 sections).
			var pm := main.get_node_or_null("/root/PerfMonitor")
			var secs: Dictionary = pm.get("last_frame") if pm != null and pm.get("last_frame") is Dictionary else {}
			var top: Array = []
			for k in secs:
				top.append([float(secs[k]), str(k)])
			top.sort_custom(func(x, y): return x[0] > y[0])
			print("%s: slow copy frame %d: %.0f ms, sections %s" % [PREFIX, frames, fms, str(top.slice(0, 6))])
		var s0 := Time.get_ticks_usec()
		var done := job.poll()
		worst_step = maxf(worst_step, float(Time.get_ticks_usec() - s0) / 1000.0)
		last = Time.get_ticks_usec()
		frames += 1
		if done:
			break
	var entry := WorldCheckpoints.finish(job)
	print("%s: %s — flush %.1f ms, snapshot %.1f ms, %d copy frames, worst copy step %.1f ms, worst frame %.1f ms, %d bytes" % [
		PREFIX, str(meta.get("label", "")), flush_ms, save_ms, frames, worst_step, worst_frame, int(entry.get("bytes", 0))])
	entry["save_ms"] = save_ms
	entry["worst_step_ms"] = worst_step
	return entry


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var wid := WorldSession.active_id()
	_ok(not wid.is_empty(), "a world is active (%s)" % wid)
	if wid.is_empty():
		return {"ok": false, "fails": _fails}
	main.set("time_scale", 0.0)
	# The cursor free from the start: a captured mouse turns the view between
	# the save and the fingerprint.
	CursorController.set_paused(true)
	await _wait(tree, 1.0)

	# Wait for the load's own work to settle: the water network's drainage pass
	# lands seconds after the load and then finds the stream basins on the main
	# thread (a 1.8 s frame on Walton), which is the world's cost, not a
	# checkpoint's.
	var wn := main.find_child("WaterNetwork", true, false)
	var settle := 0
	while wn != null and settle < 1200 and (bool(wn.call("is_busy")) or bool(wn.call("drainage_busy"))):
		await tree.process_frame
		settle += 1
	await _wait(tree, 1.0)
	print("%s: waited %d frames for the water network to settle" % [PREFIX, settle])
	# The world's own worst frame, to read the copy's frames against.
	var base_worst := 0.0
	var bl := Time.get_ticks_usec()
	for i in 60:
		await tree.process_frame
		var bn := Time.get_ticks_usec()
		base_worst = maxf(base_worst, float(bn - bl) / 1000.0)
		bl = bn
	print("%s: the world's worst frame over 60 frames with no checkpoint: %.1f ms" % [PREFIX, base_worst])

	# ---- 1. two checkpoints ---------------------------------------------------
	var fp1 := {}
	var now_h := float(main.call("get_absolute_hours"))
	var e1 := await _take(main, tree, {"key": "dawn_1", "kind": "dawn", "label": "Day 1, dawn", "at_abs_h": now_h}, fp1)
	_ok(not e1.is_empty(), "the first checkpoint was taken")
	_ok(float(e1.get("worst_step_ms", 99.0)) < 2.0, "the copy costs the main thread under 2 ms a frame (%.1f)" % float(e1.get("worst_step_ms", 0.0)))
	_ok(float(e1.get("save_ms", 99.0)) < 20.0, "the snapshot half of the save is under 20 ms (%.1f)" % float(e1.get("save_ms", 0.0)))
	main.call("set_absolute_hours", now_h + 5.0)
	await _wait(tree, 2.0)
	var e2 := await _take(main, tree, {"key": "arrived", "kind": "arrived", "label": "Arrived", "at_abs_h": now_h + 5.0})
	_ok(not e2.is_empty(), "the second checkpoint was taken")
	var listed := WorldCheckpoints.list(wid)
	_ok(listed.size() == 2, "two checkpoints listed on the world (%d)" % listed.size())
	var visible_ids := WorldStore.list().map(func(r): return str(r["id"]))
	_ok(not visible_ids.has(str(e1.get("id", ""))), "checkpoints are hidden from the world list")

	# ---- 2. the World panel and the window, by REAL clicks ---------------------
	CursorController.set_paused(true)
	var ui := main.get_node_or_null("UILayer")
	var wp := ui.get_node_or_null("WorldPanel") if ui != null else null
	if wp == null and ui != null:
		wp = load("res://scenes/ui/world_panel.gd").new()
		wp.name = "WorldPanel"
		ui.add_child(wp)
	wp.call("show_panel")
	await _wait(tree, 0.6)
	var btn := wp.find_child("checkpoints_btn", true, false) as Button
	_ok(btn != null and btn.is_visible_in_tree() and btn.text.contains("2"),
		"the World panel shows Checkpoints (2) (%s)" % (btn.text if btn != null else "missing"))
	if btn != null:
		await HarnessInput.click(vp, HarnessInput.center_of(btn))
		await _wait(tree, 0.8)
	var win: Node = null
	for n in tree.root.find_children("*", "ModalFrame", true, false):
		if str((n as ModalFrame).modal_name) == "checkpoints_window" and (n as ModalFrame).is_open():
			win = n
	_ok(win != null, "a REAL click opens the Checkpoints window")
	if win == null:
		return {"ok": false, "fails": _fails}
	var shots := "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(shots))
	main.get_viewport().get_texture().get_image().save_png(shots + "/window.png")
	var audit := UiAudit.run(vp)
	print("%s: ui audit — %s" % [PREFIX, UiAudit.summary_line(audit)])
	_ok(int(audit.get("errors", 0)) == 0, "the window has no UI audit errors")
	var go := win.find_child("cp_go_dawn_1", true, false) as Button
	_ok(go != null and win.find_child("cp_go_arrived", true, false) != null, "both checkpoints have a Go back button")
	if go == null:
		return {"ok": false, "fails": _fails}

	# ---- 3. Go back to the first ---------------------------------------------------
	var props_before := FileAccess.get_file_as_string(WorldStore.world_dir(wid) + "/placed_props.json")
	var scene_id := tree.current_scene.get_instance_id()
	await HarnessInput.click(vp, HarnessInput.center_of(go))
	await _wait(tree, 0.3)
	_ok(go.text.begins_with("Sure"), "the first click asks again (%s)" % go.text)
	await HarnessInput.click(vp, HarnessInput.center_of(go))
	var main2: Node = await harness.call("_await_world_scene", scene_id)
	_ok(main2 != null, "Go back switched to a new world")
	if main2 == null:
		return {"ok": false, "fails": _fails}
	await _wait(tree, 3.0)
	main2.set("time_scale", 0.0)
	var rid := WorldSession.active_id()
	_ok(rid != wid and rid != str(e1.get("id", "")), "it is a fresh run (%s)" % rid)
	var fp2 := WorldSession.fingerprint(main2)
	var diff := WorldSession.fingerprint_diff(fp1, fp2)
	for d in diff:
		print("%s: differs %s" % [PREFIX, str(d)])
	_ok(diff.is_empty(), "the run's fingerprint equals the one taken at the checkpoint (%d differ)" % diff.size())
	_ok(WorldStore.get_world(wid).is_empty(), "the run it left is gone from the world list")
	var trashed := ""
	var td := DirAccess.open(WorldPaths.WORLDS_DIR + "/" + WorldStore.TRASH_DIR)
	if td != null:
		for sub in td.get_directories():
			if sub.begins_with(wid + "_"):
				trashed = WorldPaths.WORLDS_DIR + "/" + WorldStore.TRASH_DIR + "/" + sub + "/world"
	_ok(not trashed.is_empty() and FileAccess.get_file_as_string(trashed + "/placed_props.json") == props_before,
		"it is in the world trash with its files as they were")
	var run_list := WorldCheckpoints.list(rid).map(func(e): return str(e["key"]))
	_ok(run_list == ["dawn_1"], "the run lists only the first checkpoint (%s)" % str(run_list))
	_ok(WorldStore.get_world(str(e2.get("id", ""))).is_empty(), "the later checkpoint went with the run it left")
	CursorController.set_paused(false)
	return {"ok": _fails.is_empty(), "fails": _fails}
