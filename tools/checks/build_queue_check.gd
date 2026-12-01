extends RefCounted

## The swarm build queue on a real festival world (F-041 P2, sandbox):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/build_queue_check.gd -Label build_queue -Timeout 1800
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/build_queue_check.gd -Label build_queue_720 -UserArgs @("--window-size=1280x720") -Timeout 1800
##
## 1. festival mode at a small target; the biggest camp is the crew; six packed
##    kits are set down near it and a DEPLOY fires;
## 2. once a minute of sim time the structures each crew has in progress are
##    summed by their crews (SiteDeployPlanner.crew_for): never over its roster;
##    some kits wait, and one carries the "next" mark in the world;
## 3. Site Projects lists the waiting kits as a build order; REAL clicks on the
##    up button of the last one put it first, and the next project to start is
##    that kit;
## 4. the same for a PACK-UP (its order is the deploy order reversed);
## 5. UiAudit on the panel.
## Restores what it changed (the event stamps, the placed kits, the festival
## target and mode). Writes only the sandbox.

const KITS := 12
const SCALE_SLOW := 0.005
const SCALE_FAST := 0.2

var _fails: Array = []
var _violations := 0
var _samples := 0
var _last_sample_h := -1.0


func _ok(cond: bool, what: String) -> void:
	print("build-queue %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(tree: SceneTree, secs: float) -> void:
	await tree.create_timer(secs, true, false, true).timeout


func _until(tree: SceneTree, secs: float, pred: Callable) -> bool:
	var t := 0.0
	while t < secs:
		if bool(pred.call()):
			return true
		await _wait(tree, 0.25)
		t += 0.25
	return bool(pred.call())


func _now(main: Node) -> float:
	return float(main.call("get_absolute_hours"))


## Once per sim minute: no crew has more in progress than its hands allow.
func _sample(sd: SiteDeployDirector, bridge, action: String, h: float) -> void:
	if _last_sample_h >= 0.0 and h - _last_sample_h < 1.0 / 60.0:
		return
	_last_sample_h = h
	var rosters := {}
	for c in bridge.call("crew_summary"):
		rosters[str((c as Dictionary).get("iid", ""))] = int((c as Dictionary).get("roster", 0))
	var ip: Dictionary = sd._in_progress_by_crew(sd._collect_runs())
	for iid in ip:
		var roster := int(rosters.get(iid, 0))
		var hands := 0
		for it in ip[iid]:
			hands += SiteDeployPlanner.crew_for(it as Dictionary, roster, action)
		_samples += 1
		if hands > roster:
			_violations += 1
			print("build-queue over-committed: crew %s roster %d hands %d" % [str(iid).right(6), roster, hands])


func _projects_started(sd: SiteDeployDirector) -> Array:
	var out: Array = []
	for run in sd._collect_runs():
		for p in ((run as Array)[1] as Dictionary).get("projects", []):
			out.append(str(((p as Dictionary).get("item", {}) as Dictionary).get("id", "")))
	return out


## Drive the clock for `secs` real seconds, sampling; returns when `pred` holds.
func _run_until(main: Node, tree: SceneTree, sd: SiteDeployDirector, bridge, action: String,
		secs: float, pred: Callable) -> bool:
	var t := 0.0
	while t < secs:
		_sample(sd, bridge, action, _now(main))
		if bool(pred.call()):
			return true
		await _wait(tree, 0.25)
		t += 0.25
	return bool(pred.call())


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var sgv := ServiceLocator.graph()
	if loader == null or sgv == null:
		_ok(false, "a loader and the graph view exist")
		return {"ok": false}
	var t0 := Time.get_ticks_msec()
	while not bool(loader.get("load_completed")) and Time.get_ticks_msec() - t0 < 600000:
		await _wait(tree, 1.0)
	var prev_target := PopTestPrefs.festival_target_people()
	var people := int(OS.get_environment("BQ_PEOPLE")) if not OS.get_environment("BQ_PEOPLE").is_empty() else 20
	PopTestPrefs.set_festival_target_people(people)
	main.call("open_festival_mode")
	for _i in 900:
		await tree.process_frame
		if bool(main.call("festival_mode_active")):
			break
	await _wait(tree, 2.0)
	if main.has_method("close_settlement_view"):
		main.call("close_settlement_view")
	var sd: SiteDeployDirector = sgv.call("site_deploy")
	var bridge = sgv.call("npc_population_bridge")
	sd.clear()
	NpcDisplayPrefs.set_build_labels(BuildLabels.MODE_PCT)

	# The crew: the biggest camp. Kits are set down on open ground beside it.
	var crews: Array = bridge.call("crew_summary")
	crews.sort_custom(func(a, b) -> bool:
		return int((a as Dictionary).get("roster", 0)) > int((b as Dictionary).get("roster", 0)))
	_ok(not crews.is_empty(), "there are camps to crew it")
	if crews.is_empty():
		return {"ok": false}
	var crew: Dictionary = crews[0]
	var roster := int(crew.get("roster", 0))
	var home: Vector2 = crew.get("home", Vector2.ZERO)
	print("build-queue: crew %s has %d people (target %d)" % [str(crew.get("iid", "")).right(6), roster, people])
	_ok(roster >= 4, "the crew is at least 4 people (got %d; raise BQ_PEOPLE)" % roster)
	var per := maxi(roster / SiteDeployPlanner.MIN_PIECE_CREW, 1)
	# Enough kits that the crews' hands run out and some must wait: every
	# camp that can field a kit takes one per MIN_PIECE_CREW people.
	var cap := 0
	for c in crews:
		var r := int((c as Dictionary).get("roster", 0))
		if r >= SiteDeployPlanner.MIN_PIECE_CREW:
			cap += r / SiteDeployPlanner.MIN_PIECE_CREW
	# The estimate runs low (small camps still field a reduced crew), so
	# place twice as many: some must wait.
	var kits := clampi(cap * 2 + 6, KITS, 48)
	print("build-queue: the camps can take %d kits at once; placing %d" % [cap, kits])

	main.set("time_scale", 0.0001)
	main.call("set_absolute_hours", floor(_now(main) / 24.0) * 24.0 + 11.0)
	var placed: Array = []
	for k in kits:
		var at := home + Vector2(12.0 + 7.0 * float(k % 3), 12.0 + 7.0 * float(k / 3))
		var res: Dictionary = PlacedPropService.place_model_at_xz(main, "shiftpod", at.x, at.y,
			{"packed": true, "yaw": 15.0 * float(k)})
		if bool(res.get("ok", false)):
			placed.append(str(res["prop_id"]))
	_ok(placed.size() == kits, "%d packed kits placed" % kits)
	await _wait(tree, 2.0)

	# ---- DEPLOY ---------------------------------------------------------------
	var ev := sd.add_event(SiteDeploySchedule.ACTION_DEPLOY, _now(main) + 0.02)
	main.set("time_scale", SCALE_SLOW)
	var started := await _run_until(main, tree, sd, bridge, SiteDeploySchedule.ACTION_DEPLOY, 120.0,
		func() -> bool: return not _projects_started(sd).is_empty() and not sd.queue_view().is_empty())
	_ok(started, "the deploy fired, some kits started and some wait")
	if not started:
		return _finish(main, sd, loader, placed, prev_target, false)
	var view: Array = sd.queue_view()
	var first_batch := _projects_started(sd)
	_ok(first_batch.size() <= per * crews.size() or first_batch.size() <= per + (crews.size() - 1) * per,
		"no more started than the crews' hands allow (%d)" % first_batch.size())
	_ok(not view.is_empty() and bool((view[0] as Dictionary).get("next_up", false)), "the first waiting kit is next up")
	await _wait(tree, 1.0)
	var nxt_id := str((view[0] as Dictionary).get("id", ""))
	_ok(NextUpMark.mark(nxt_id) != null, "the next kit carries the 'next' mark in the world")

	# ---- reorder with real clicks ---------------------------------------------
	main.set("time_scale", 0.0001)   # hold the clock while the panel is used
	sgv.call("open_site_projects")
	await _wait(tree, 1.5)
	var panel: Control = sgv.get("_site_project_panel")
	var vp := main.get_viewport()
	await _reorder_once(main, tree, sd, bridge, panel, vp, SiteDeploySchedule.ACTION_DEPLOY, "")
	var audit: Dictionary = UiAudit.run(vp)
	print("build-queue uiaudit Site Projects: %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit: 0 errors on Site Projects")
	main.set("time_scale", SCALE_FAST)
	var done := await _run_until(main, tree, sd, bridge, SiteDeploySchedule.ACTION_DEPLOY, 900.0,
		func() -> bool: return bool(SiteDeploySchedule.fired_info(sd.record(), ev).get("done", false)))
	_ok(done, "the deploy finished: every kit was started in the end")
	var all_up := true
	for pid in placed:
		var rec := PlacedPropService.get_prop_record(main, str(pid))
		if bool(rec.get("packed", true)):
			all_up = false
	_ok(all_up, "all %d kits are standing" % kits)
	_ok(_samples > 0 and _violations == 0, "never over-committed in %d once-a-minute samples (%d bad)" % [_samples, _violations])

	# ---- PACK-UP --------------------------------------------------------------
	_violations = 0
	_samples = 0
	_last_sample_h = -1.0
	main.set("time_scale", SCALE_SLOW)
	var ev2 := sd.add_event(SiteDeploySchedule.ACTION_PACKUP, _now(main) + 0.02)
	var up_started := await _run_until(main, tree, sd, bridge, SiteDeploySchedule.ACTION_PACKUP, 120.0,
		func() -> bool: return not _projects_started(sd).is_empty() and not sd.queue_view().is_empty())
	_ok(up_started, "the pack-up fired, some structures started and some wait")
	if up_started:
		await _reorder_once(main, tree, sd, bridge, panel, vp, SiteDeploySchedule.ACTION_PACKUP, "pack-up: ")
		main.set("time_scale", SCALE_FAST)
		var done2 := await _run_until(main, tree, sd, bridge, SiteDeploySchedule.ACTION_PACKUP, 900.0,
			func() -> bool: return bool(SiteDeploySchedule.fired_info(sd.record(), ev2).get("done", false)))
		_ok(done2, "the pack-up finished")
	_ok(_violations == 0, "pack-up never over-committed (%d samples, %d bad)" % [_samples, _violations])
	return _finish(main, sd, loader, placed, prev_target, true)


func _finish(main: Node, sd: SiteDeployDirector, loader: Node, placed: Array, prev_target: int, _ran: bool) -> Dictionary:
	main.set("time_scale", 0.0001)
	var sgv := ServiceLocator.graph()
	var panel: Variant = sgv.get("_site_project_panel") if sgv != null else null
	if panel != null and is_instance_valid(panel):
		(panel as Control).call("close")
	sd.clear()
	NextUpMark.clear()
	for pid in placed:
		loader.call("delete_prop_by_id", str(pid))
	PopTestPrefs.set_festival_target_people(prev_target)
	if main.has_method("close_festival_mode"):
		main.call("close_festival_mode")
	print("build-queue %s (%d failed)" % ["PASS" if _fails.is_empty() else "FAIL", _fails.size()])
	return {"ok": _fails.is_empty(), "failures": _fails}


## Let the queue release what hands allow, then one REAL click moves the
## second waiting item up: it is then first in the order (or already
## started) and among the next starts.
func _reorder_once(main: Node, tree: SceneTree, sd: SiteDeployDirector, bridge, panel: Control,
		vp: Viewport, action: String, pre: String) -> void:
	# Just over RETRY_EVERY_H of sim time (0.2 h/s x 0.35 s = 0.07 h): the
	# queue releases what hands allow, and no kit has time to finish.
	main.set("time_scale", SCALE_FAST)
	await _wait(tree, 0.35)
	main.set("time_scale", 0.0001)
	await _wait(tree, 1.0)
	var q: Array = sd.queue_view()
	_ok(q.size() >= 2, "%sat least two wait once the hands are full (%s)" % [pre, str(_waiting_ids(sd))])
	if q.size() < 2:
		return
	var chosen := str((q[1] as Dictionary).get("id", ""))
	var was_first := str((q[0] as Dictionary).get("id", ""))
	var before := _projects_started(sd)
	var btn := panel.find_child("order_up_%s" % chosen, true, false) as Button
	_ok(btn != null and btn.is_visible_in_tree(), "%sthe second waiting item has an 'up' button" % pre)
	if btn == null:
		return
	await HarnessInput.click(vp, HarnessInput.center_of(btn))
	await _wait(tree, 1.2)
	if _first_waiting(sd) != chosen and not _projects_started(sd).has(chosen):
		# The panel rebuilds once a second; a click that landed during a
		# rebuild hit nothing. Find the button again and click once more.
		print("build-queue note: the first click did not move it; clicking the rebuilt button")
		btn = panel.find_child("order_up_%s" % chosen, true, false) as Button
		if btn != null and btn.is_visible_in_tree():
			await HarnessInput.click(vp, HarnessInput.center_of(btn))
			await _wait(tree, 1.2)
	var started_now := _projects_started(sd)
	var chosen_started := started_now.has(chosen) and not before.has(chosen)
	_ok(_first_waiting(sd) == chosen or chosen_started,
		"%sa REAL click on 'up' moved %s ahead of %s (%s)" % [pre, chosen, was_first, str(_waiting_ids(sd))])
	if not chosen_started:
		var q2: Array = sd.queue_view()
		_ok(not q2.is_empty() and bool((q2[0] as Dictionary).get("next_up", false)), "%sand it is now marked next up" % pre)
		main.set("time_scale", SCALE_FAST)
		var jumped := [false]   # the old first started while the moved one still waited
		var grew := await _run_until(main, tree, sd, bridge, action, 240.0,
			func() -> bool:
				var st := _projects_started(sd)
				if st.has(was_first) and not st.has(chosen):
					jumped[0] = true
				return st.has(chosen) or bool(jumped[0]))
		_ok(grew and not bool(jumped[0]), "%sthe item moved up starts before the old first" % pre)


func _waiting_ids(sd: SiteDeployDirector) -> Array:
	var out: Array = []
	for v in sd.queue_view():
		out.append(str((v as Dictionary).get("id", "")))
	return out


func _first_waiting(sd: SiteDeployDirector) -> String:
	var q: Array = sd.queue_view()
	return str((q[0] as Dictionary).get("id", "")) if not q.is_empty() else ""
