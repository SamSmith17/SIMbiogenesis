extends RefCounted

## The first arrival, end to end (F-041 P3, sandbox):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/first_arrival_check.gd -Label first_arrival_walton -Timeout 3600
##   tools\harness.ps1 -World w6ad922917357 -RunScript res://tools/checks/first_arrival_check.gd -Label first_arrival_bombay -Timeout 3600
## Also run: -Capture worlds (save / reload), flow_step_bench, dc_energy_pin and
## fidelity_pin (the packed_3d gate must change nothing when no item carries it).
##
## 1. FirstArrival.begin (force): ok, three vehicles, every crate packed and
##    stowed in a truck, the controller and bank gated (packed_3d), DEPLOY
##    after ARRIVE, real rules on;
## 2. before the ARRIVE the convoy is away; the clock runs; all three park;
## 3. the DEPLOY fires: the StarShade is built piece by piece on its crew site
##    (seen part built), the crates come out of the truck;
## 4. done: every kit unpacked and out of the truck, the frame deployed, its
##    graph array no longer stowed, the controller no longer gated;
## 5. scrubbed into the build it replays, and out at the end every kit is as
##    it was; scrubbed back before the ARRIVE: every vehicle away, every kit
##    packed and stowed again.
## P4, the objective card: after the opening it shows four open goals and no
## nudge, a REAL click hides it to a "Goals" button and another brings it back,
## it never overlaps the needs strip (UiAudit and a rectangle test); with the
## camp standing, "unload" and "power" are ticked; a greenhouse ticks its goal;
## a week on, the week goal is ticked exactly when people are still here, and
## open again scrubbed back. Run it at 720 too:
##   ... -Label first_arrival_goals -UserArgs @("--window-size=1280x720")
## Restores nothing: run it on the sandbox only.

const PREFIX := "first-arrival"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("%s %s: %s" % [PREFIX, "PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(tree: SceneTree, secs: float) -> void:
	await tree.create_timer(secs, true, false, true).timeout


func _now(main: Node) -> float:
	return float(main.call("get_absolute_hours"))


func _rec(main: Node, pid: String) -> Dictionary:
	return PlacedPropService.get_prop_record(main, pid)


func _vehicle_states(main: Node, ids: Array) -> Dictionary:
	var out := {}
	var now := _now(main)
	for vid in ids:
		var st := str(VehicleDrive.pose_of(_rec(main, str(vid)), now)["state"])
		out[st] = int(out.get(st, 0)) + 1
	return out


func _here_count(main: Node, ids: Array) -> int:
	var n := 0
	var now := _now(main)
	for vid in ids:
		var r := _rec(main, str(vid))
		var arr: Variant = r.get("arrival")
		if VehicleDrive.parked_at(r, now) or (arr is Dictionary and VehicleDrive.at_dropoff(arr as Dictionary, now)):
			n += 1
	return n


## {pid: "packed|stowed_in|x|z"} for every kit.
func _kit_states(main: Node, kits: Array) -> Dictionary:
	var out := {}
	for k in kits:
		var pid := str((k as Dictionary)["pid"])
		var r := _rec(main, pid)
		out[pid] = "%s|%s|%.1f|%.1f" % [str(bool(r.get("packed", false))), str(r.get("stowed_in", "")),
			float(r.get("x", 0.0)), float(r.get("z", 0.0))]
	return out


func _item_specs(sgv: Node, iid: String) -> Dictionary:
	if iid.is_empty():
		return {}
	var model: Variant = sgv.get("model")
	if model == null:
		return {}
	return ((model as Object).call("get_item", iid) as Dictionary).get("specs", {}) as Dictionary


func _array_stowed(sgv: Node, frame_pid: String) -> Variant:
	var model: Variant = sgv.get("model")
	if model == null:
		return null
	var tag := PlacedPropService.linkage_array_tag(frame_pid)
	for it in (model as Object).get("items"):
		var sp: Dictionary = (it as Dictionary).get("specs", {})
		if bool(sp.get("osm_import", false)) and str(sp.get("osm_tag", "")) == tag:
			return bool(sp.get("array_stowed", false))
	return null


## Built pieces / all pieces on the frame's crew site; {} when no site runs.
func _build_census(main: Node, pid: String) -> Dictionary:
	var prop := PlacedPropService._find_prop_node(main, pid)
	if prop == null:
		return {}
	var site := prop.get_node_or_null(PalletRackBuildSite.NODE_NAME) as PalletRackBuildSite
	if site == null or not site.is_running():
		return {}
	var units: Dictionary = site.last_state().get("units", {})
	var built := 0
	for id in units:
		var s: Dictionary = units[id]
		if float(s["g"]) <= 0.001 and (s["xf"] as Transform3D).is_equal_approx(Transform3D()):
			built += 1
	return {"built": built, "total": units.size()}


var _harness_node: Node = null


## Engine errors the harness has logged so far (a phase print says where they start).
func _errs(tag: String) -> void:
	var rep: Variant = _harness_node.get("_report") if _harness_node != null else null
	var n := ((rep as Object).get("engine_errors") as Array).size() if rep != null else -1
	print("%s: engine errors after %s: %d" % [PREFIX, tag, n])


func run(main: Node, _harness: Node) -> Dictionary:
	_harness_node = _harness
	var tree := main.get_tree()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var sgv := ServiceLocator.graph()
	if loader == null or sgv == null:
		_ok(false, "a loader and the graph view exist")
		return {"ok": false}
	var t0 := Time.get_ticks_msec()
	while not bool(loader.get("load_completed")) and Time.get_ticks_msec() - t0 < 600000:
		await _wait(tree, 1.0)

	# ---- 1. the opening ---------------------------------------------------
	var res: Dictionary = await FirstArrival.begin(main, {"season": "spring", "force": true})
	_ok(bool(res.get("ok", false)), "begin succeeded (%s)" % str(res.get("reason", "")))
	if not bool(res.get("ok", false)):
		return {"ok": false}
	var arrive_h := float(res.get("arrive_h", 0.0))
	var deploy_h := float(res.get("deploy_h", 0.0))
	var kits: Array = res.get("kits", [])
	var vehicles: Array = res.get("vehicles", [])
	_ok(vehicles.size() == 3, "three vehicles in the convoy (%d)" % vehicles.size())
	_ok(deploy_h > arrive_h, "DEPLOY is after ARRIVE")
	_ok(str(FirstArrival.read_state().get("state", "")) == FirstArrival.STATE_RUNNING, "the world records a running arrival")
	_ok(PopTestPrefs.real_rules(), "real rules are locked on")
	_ok(int(res.get("stowed", 0)) == kits.size() and kits.size() > 0,
		"every crate is stowed in a truck (%d of %d)" % [int(res.get("stowed", 0)), kits.size()])
	var frame_pid := ""
	var packed_all := true
	for k in kits:
		var r := _rec(main, str((k as Dictionary)["pid"]))
		if not bool(r.get("packed", false)) or str(r.get("stowed_in", "")).is_empty():
			packed_all = false
		if str(r.get("model_id", "")) == LinkageStructureBuilder.MODEL_ID:
			frame_pid = str(r.get("id", ""))
	_ok(packed_all, "every kit starts packed and stowed")
	_ok(not frame_pid.is_empty(), "the StarShade frame is one of the kits")
	var ctrl := str(res.get("controller", ""))
	_ok(bool(_item_specs(sgv, ctrl).get("packed_3d", false)),
		"the controller's node is gated while its crate is packed")
	var states := _vehicle_states(main, vehicles)
	_ok(int(states.get(VehicleDrive.STATE_PARKED, 0)) == 0, "before the ARRIVE no vehicle is parked (%s)" % str(states))

	await _goals_start(main, tree)
	_errs("the opening")
	# ---- 2. the convoy comes in ---------------------------------------------
	main.set("time_scale", 0.02)
	# Here = parked in its spot, or (a city: F-041 P8) standing at the kerb
	# to drop off, which it leaves for its street slot once unloaded.
	var parked := false
	for i in 1200:
		await _wait(tree, 0.25)
		if _here_count(main, vehicles) == 3:
			parked = true
			break
	_ok(parked, "all three vehicles are here, parked or dropping off (%s)" % str(_vehicle_states(main, vehicles)))
	_ok(_now(main) <= deploy_h + 0.05, "they are here before the DEPLOY")

	_errs("the drive in")
	# ---- 3. the build -------------------------------------------------------
	var sd: SiteDeployDirector = sgv.call("site_deploy")
	main.set("time_scale", 0.2)
	var part_built := false
	var seen_site := false
	var done := false
	for i in 7200:
		await _wait(tree, 0.25)
		var c := _build_census(main, frame_pid)
		if not c.is_empty():
			seen_site = true
			if int(c["built"]) > 0 and int(c["built"]) < int(c["total"]):
				part_built = true
		if str(FirstArrival.read_state().get("state", "")) == FirstArrival.STATE_DONE:
			done = true
			break
	_ok(seen_site, "the StarShade frame got a crew build site")
	_ok(part_built, "the frame was seen part built (piece by piece)")
	_ok(done, "the arrival finished (state done)")

	_errs("the build")
	# ---- 4. the camp stands ---------------------------------------------------
	# The frame's site plays the opening sweep after its last piece.
	for i in 240:
		var fr := _rec(main, frame_pid)
		if bool(fr.get("linkage_deployed", false)) and not (fr.get(PalletRackBuildSite.RECORD_KEY) is Dictionary):
			break
		await _wait(tree, 0.5)
	await _wait(tree, 2.0)
	var unpacked := true
	var out_of_truck := true
	for k in kits:
		var r := _rec(main, str((k as Dictionary)["pid"]))
		if bool(r.get("packed", false)):
			unpacked = false
		if not str(r.get("stowed_in", "")).is_empty():
			out_of_truck = false
	_ok(unpacked, "every kit is unpacked")
	_ok(out_of_truck, "every crate is out of the truck")
	_ok(bool(_rec(main, frame_pid).get("linkage_deployed", false)), "the StarShade frame is deployed")
	_ok(_array_stowed(sgv, frame_pid) == false, "its graph array is no longer stowed (%s)" % str(_array_stowed(sgv, frame_pid)))
	_ok(not bool(_item_specs(sgv, ctrl).get("packed_3d", false)), "the controller's node is no longer gated")
	if sd != null:
		_ok(not bool((sd.status() as Dictionary).get("active", false)), "the deploy director is idle")
	var end_h := _now(main)
	var after := _kit_states(main, kits)
	await _goals_camp(main, tree, frame_pid, end_h)

	_errs("the camp standing")
	# ---- 5. scrub through the build and back out, then before the ARRIVE ----
	main.set("time_scale", 0.0)
	var done_h := NAN
	if sd != null:
		for ev in sd.events():
			var e := ev as Dictionary
			if str(e.get("action", "")) == SiteDeploySchedule.ACTION_DEPLOY:
				done_h = float(SiteDeploySchedule.fired_info(sd.record(), str(e.get("id", ""))).get("done_h", NAN))
	_ok(not is_nan(done_h) and done_h > deploy_h, "the DEPLOY's stamp records when it was done")
	if not is_nan(done_h):
		main.call("set_absolute_hours", lerpf(deploy_h, done_h, 0.5))
		await _wait(tree, 4.0)
		_ok(bool((sd.status() as Dictionary).get("replaying", false)),
			"scrubbed into the build: it replays (%s)" % str(sd.status().get("line", "")))
		main.call("set_absolute_hours", end_h)
		await _wait(tree, 6.0)
		var again := _kit_states(main, kits)
		var differ := 0
		for pid in after:
			if str(after[pid]) != str(again.get(pid, "")):
				differ += 1
				print("%s: %s after %s, again %s" % [PREFIX, pid, str(after[pid]), str(again.get(pid, ""))])
		_ok(differ == 0, "out of the replay at the end again: every kit as it was (%d differ)" % differ)
		_ok(bool(_rec(main, frame_pid).get("linkage_deployed", false)), "and the frame stands deployed")
	# Before the ARRIVE the DEPLOY is undone; crossing it again re-fires it
	# with a crew (deploy_roundtrip_check pins that), so only the undo is
	# checked here.
	main.call("set_absolute_hours", arrive_h - 0.1)
	await _wait(tree, 4.0)
	var back := _vehicle_states(main, vehicles)
	_ok(int(back.get(VehicleDrive.STATE_PARKED, 0)) == 0, "scrubbed back before the ARRIVE: no vehicle is parked (%s)" % str(back))
	var restowed := true
	for k in kits:
		var r := _rec(main, str((k as Dictionary)["pid"]))
		if not bool(r.get("packed", false)) or str(r.get("stowed_in", "")).is_empty():
			restowed = false
	_ok(restowed, "scrubbed back: every kit is packed and in its truck again")
	_errs("the scrubs")
	return {"ok": _fails.is_empty(), "fails": _fails}


# --- P4: the objective card ---------------------------------------------------------

func _runtime(main: Node) -> Node:
	return main.get_node_or_null("FirstArrivalRuntime")


func _refresh_goals(main: Node, tree: SceneTree) -> Dictionary:
	var rt := _runtime(main)
	if rt == null:
		return {}
	rt.call("refresh_goals")
	await _wait(tree, 0.3)
	var card: Node = rt.call("goals_card")
	return card.call("view") if card != null else {}


func _goal_done(v: Dictionary, id: String) -> bool:
	for r in v.get("rows", []):
		if str((r as Dictionary).get("id", "")) == id:
			return bool((r as Dictionary).get("done", false))
	return false


func _shown(c: Control) -> bool:
	return c != null and is_instance_valid(c) and c.is_visible_in_tree()


func _goals_start(main: Node, tree: SceneTree) -> void:
	var rt := _runtime(main)
	_ok(rt != null, "goals: the arrival runtime is up")
	if rt == null:
		return
	var v := await _refresh_goals(main, tree)
	var card: Control = rt.call("goals_card")
	_ok(card != null and _shown(card), "goals: the objective card is shown")
	if card == null:
		return
	_ok((v.get("rows", []) as Array).size() == 4, "goals: four goals listed")
	_ok(int(v.get("done_n", -1)) == 0, "goals: none ticked before the convoy arrives")
	_ok((v.get("nudge", {}) as Dictionary).is_empty(), "goals: no nudge before the arrival")
	var vp := main.get_viewport()
	# The player frees the cursor (Esc) to click the HUD.
	CursorController.set_paused(true)
	var hide_btn := card.find_child("goals_hide", true, false) as Control
	var show_btn := card.find_child("goals_show", true, false) as Control
	await _wait(tree, 0.5)
	print("%s: goals card form %s in %s at %s" % [PREFIX, str(card.call("form")), str(card.call("region")),
		str(card.get_global_rect())])
	_audit(main, card)
	if str(card.call("form")) == "button":
		# A short screen: only the button fits. Clicking it opens the card.
		_ok(str(show_btn.tooltip_text).contains("Watch them unload"), "goals: the Goals button's tooltip lists the goals")
		await HarnessInput.click(vp, HarnessInput.center_of(show_btn))
		await _wait(tree, 0.5)
		_ok(_shown(hide_btn), "goals: a REAL click on the Goals button opens the card")
	if hide_btn != null:
		await HarnessInput.click(vp, HarnessInput.center_of(hide_btn))
		await _wait(tree, 0.5)
	_ok(_shown(show_btn) and not _shown(hide_btn), "goals: a REAL click hides the card to its Goals button")
	_ok(bool(FirstArrival.read_state().get("dismissed", false)), "goals: hidden is kept in the world's record")
	if _shown(show_btn):
		await HarnessInput.click(vp, HarnessInput.center_of(show_btn))
		await _wait(tree, 0.5)
	_ok(_shown(hide_btn), "goals: a REAL click on the Goals button brings the card back")
	_ok(not bool(FirstArrival.read_state().get("dismissed", true)), "goals: shown again in the record")
	# The pointer leaves: a peek ends and the card fits its room again.
	HarnessInput.mouse_move(vp, vp.get_visible_rect().size * 0.5)
	await _wait(tree, 2.5)
	_ok(not bool(card.call("is_peeking")), "goals: with the pointer away the card fits its room again")
	_audit(main, card)
	CursorController.set_paused(false)


## The card never overlaps the needs strip, and UiAudit names nothing of it.
func _audit(main: Node, card: Control) -> void:
	var audit := UiAudit.run(main.get_viewport())
	var mine := 0
	for f in audit.get("findings", []):
		var fd: Dictionary = f
		if str(fd.get("severity", "")) == "error" and str(fd).contains("ArrivalObjectiveCard"):
			mine += 1
			print("%s: audit %s" % [PREFIX, str(fd)])
	_ok(mine == 0, "goals: UiAudit finds no error on the card (%s)" % UiAudit.summary_line(audit))
	var strip := main.find_child("NeedsStrip", true, false) as Control
	if strip != null and strip.is_visible_in_tree():
		_ok(not card.get_global_rect().intersects(strip.get_global_rect()),
			"goals: the card does not overlap the needs strip")


func _goals_camp(main: Node, tree: SceneTree, frame_pid: String, end_h: float) -> void:
	var v := await _refresh_goals(main, tree)
	if v.is_empty():
		_ok(false, "goals: the card has a view with the camp standing")
		return
	var rt := _runtime(main)
	var ctx: Dictionary = rt.call("goals_context")
	_ok(_goal_done(v, ArrivalGoals.UNLOAD), "goals: 'Watch them unload' is ticked (%d crates, %d stowed)" % [
		int(ctx.get("crates", 0)), int(ctx.get("crates_stowed", 0))])
	_ok(_goal_done(v, ArrivalGoals.POWER), "goals: 'See your power' is ticked (frame up %s, AC %s)" % [
		str(ctx.get("frame_up", false)), str(ctx.get("ac_on", false))])
	_ok(not _goal_done(v, ArrivalGoals.GREENHOUSE), "goals: no greenhouse yet")
	var fr := _rec(main, frame_pid)
	var pid := PlacedPropService.place_prepped_at(main, GreenhouseBuilder.MODEL_ID,
		{"record_extra": {GreenhouseSpec.KEY: GreenhouseSpec.to_json_safe(
			GreenhousePresets.builtin("gable_pc")["spec"])}},
		float(fr.get("x", 0.0)) + 45.0, float(fr.get("z", 0.0)), 0.0)
	await _wait(tree, 2.0)
	v = await _refresh_goals(main, tree)
	_ok(not pid.is_empty() and _goal_done(v, ArrivalGoals.GREENHOUSE), "goals: a placed greenhouse ticks its goal")
	_ok(int(v.get("done_n", 0)) >= 3, "goals: three of four ticked (%d)" % int(v.get("done_n", 0)))
	var started := float(FirstArrival.read_state().get("started_abs_h", end_h))
	main.call("set_absolute_hours", started + ArrivalGoals.WEEK_H + 2.0)
	await _wait(tree, 4.0)
	v = await _refresh_goals(main, tree)
	ctx = rt.call("goals_context")
	var here := int(ctx.get("people", 0))
	_ok(_goal_done(v, ArrivalGoals.WEEK) == (here > 0),
		"goals: a week on, 'Keep them fed a week' is ticked exactly when people are here (%d here)" % here)
	main.call("set_absolute_hours", end_h)
	await _wait(tree, 4.0)
	v = await _refresh_goals(main, tree)
	_ok(not _goal_done(v, ArrivalGoals.WEEK), "goals: scrubbed back, the week goal is open again")
	_ok(_goal_done(v, ArrivalGoals.UNLOAD), "goals: and the unload goal is still ticked")
