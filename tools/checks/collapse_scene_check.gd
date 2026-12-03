extends RefCounted

## The collapse scene end to end (F-041 P6, sandbox):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/collapse_scene_check.gd -Label collapse_scene -Timeout 3600
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/collapse_scene_check.gd -Label collapse_scene_720 -Timeout 3600 -UserArgs @("--window-size=1280x720")
##
## 1. A first arrival (real rules); the convoy parks.
## 2. The crew's water is cut to nothing: the red warning chip shows with the
##    cause, and the needs strip raises its water chip.
## 3. People leave: each walks to a vehicle door (closer every second at 1x)
##    and boards; at the collapse floor the rest go too; once the camp is
##    empty and aboard a LEAVE event "by collapse" is written and the convoy
##    drives out; the phase reaches "gone".
## 4. The card: why they left, the restock line; UiAudit 0 errors; a REAL
##    click on "Restock and call them back": the stores full again, the LEAVE
##    gone, an ARRIVE a few minutes on, the vehicles drive in, the crew is
##    home again.
## 5. The card again, a REAL click on "Go back to a checkpoint…", the
##    Checkpoints window, two REAL clicks on Go back: another world launches.
## Restores nothing: run it on the sandbox only.

const PREFIX := "collapse"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("%s %s: %s" % [PREFIX, "PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(tree: SceneTree, secs: float) -> void:
	await tree.create_timer(secs, true, false, true).timeout


func _now(main: Node) -> float:
	return float(main.call("get_absolute_hours"))


func _parked(main: Node, ids: Array) -> int:
	var n := 0
	for vid in ids:
		var r := PlacedPropService.get_prop_record(main, str(vid))
		if str(VehicleDrive.pose_of(r, _now(main))["state"]) == VehicleDrive.STATE_PARKED:
			n += 1
	return n


func _shoot(main: Node, harness: Node, name: String) -> void:
	var shots := "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(shots))
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [shots, name])


## The crew's water tanks: water stores wired into the habitat.
func _water_tanks(model: GraphModel, hab: String) -> Array:
	var out: Array = []
	for c in model.connections:
		var cd := c as Dictionary
		if str(cd.get("target_item_id", "")) != hab:
			continue
		var it: Dictionary = model.get_item(str(cd.get("source_item_id", "")))
		if str(it.get("type", "")) == "resource" \
				and str((it.get("specs", {}) as Dictionary).get("resource_kind", "")) == "water":
			out.append(str(it["id"]))
	return out


func _cut_water(sgv: Node, model: GraphModel, tanks: Array) -> void:
	for tid in tanks:
		var sp: Dictionary = ((model.get_item(str(tid)) as Dictionary).get("specs", {}) as Dictionary).duplicate(true)
		sp["level"] = 0.0
		model.update_item(str(tid), {"specs": sp})
	var flow: Variant = sgv.get("_resource_flow")
	if flow != null and flow.has_method("clear_timelines"):
		flow.call("clear_timelines")


func _open_modal(tree: SceneTree, name: String) -> ModalFrame:
	for n in tree.root.find_children("*", "ModalFrame", true, false):
		var m := n as ModalFrame
		if str(m.modal_name) == name and m.is_open():
			return m
	return null


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var sgv := ServiceLocator.graph()
	if loader == null or sgv == null:
		_ok(false, "a loader and the graph view exist")
		return {"ok": false}
	var t0 := Time.get_ticks_msec()
	while not bool(loader.get("load_completed")) and Time.get_ticks_msec() - t0 < 600000:
		await _wait(tree, 1.0)
	CursorController.set_paused(true)

	# ---- 1. the arrival ------------------------------------------------------
	var res: Dictionary = await FirstArrival.begin(main, {"season": "spring", "force": true})
	_ok(bool(res.get("ok", false)), "begin succeeded (%s)" % str(res.get("reason", "")))
	if not bool(res.get("ok", false)):
		return {"ok": false, "fails": _fails}
	var hab := str(res.get("hab", ""))
	var vehicles: Array = res.get("vehicles", [])
	var model: GraphModel = sgv.get("model")
	var bridge: NpcPopulationBridge = sgv.call("npc_population_bridge")
	var rt: Node = main.get_node_or_null("FirstArrivalRuntime")
	_ok(rt != null and bridge != null and not hab.is_empty(), "the runtime, the bridge and the crew's camp exist")
	if rt == null or bridge == null:
		return {"ok": false, "fails": _fails}
	main.set("time_scale", 0.02)
	for i in 1200:
		await _wait(tree, 0.25)
		if _parked(main, vehicles) == vehicles.size():
			break
	_ok(_parked(main, vehicles) == vehicles.size(), "the convoy parks (%d of %d)" % [_parked(main, vehicles), vehicles.size()])
	var start := int(((model.get_item(hab) as Dictionary).get("specs", {}) as Dictionary).get("occupants", 0))
	_ok(bridge.camp_doors(hab, _now(main)).size() > 0, "the camp's vehicles have doors (%d)" % bridge.camp_doors(hab, _now(main)).size())

	# ---- 2. the water runs out: the warning ------------------------------------
	var tanks := _water_tanks(model, hab)
	_ok(not tanks.is_empty(), "the crew has water tanks (%d)" % tanks.size())
	_cut_water(sgv, model, tanks)
	main.set("time_scale", 0.4)
	var warned := false
	var first_leaver := false
	for i in 1200:
		await _wait(tree, 0.25)
		rt.call("refresh_goals")
		if str(rt.call("outcome_phase")) in ["warning", "leaving", "gone"]:
			warned = true
		if not bridge.leavers(hab).is_empty():
			first_leaver = true
			break
	var chip := rt.get("_warn_chip") as Button
	_ok(warned and chip != null and chip.visible, "the red warning chip shows (%s)" % (chip.text if chip != null else "none"))
	var tl := main.get_node_or_null("UILayer/TimelineUI")
	var alarm: Dictionary = tl.call("needs_alarm") if tl != null else {}
	_ok(not alarm.is_empty(), "the needs strip raised an alarm (%s)" % str(alarm.keys()))
	_shoot(main, harness, "01_warning")
	_ok(first_leaver, "someone left and has a seat in a vehicle")

	# ---- 3. walking to the doors, boarding, the convoy leaving -------------------
	main.set("time_scale", 1.0 / 3600.0)
	var walking_dots := bridge.leaver_dots(_now(main))
	var closer := true
	var seen_walk := false
	var prev := {}
	for k in 6:
		var now := _now(main)
		for r in bridge.leavers(hab):
			var rec := r as Dictionary
			var st := NpcBoarding.state_at(rec, now)
			if str(st["state"]) != "walking":
				continue
			seen_walk = true
			var d := (st["pos"] as Vector2).distance_to(NpcBoarding.as_v2(rec["door"]))
			var id := str(rec["id"])
			if prev.has(id) and d > float(prev[id]) + 0.01:
				closer = false
			prev[id] = d
		await _wait(tree, 1.0)
	_ok(seen_walk or not walking_dots.is_empty(), "a leaver was seen walking to a door")
	_ok(closer, "every walker got closer to their door each second")
	_ok(bridge.leaver_dots(_now(main)).all(func(dd): return bool(dd.get("leaving", false))),
		"the walkers are drawn as leaving people")
	_shoot(main, harness, "02_walking")
	main.set("time_scale", 0.4)
	var gone := false
	for i in 2400:
		await _wait(tree, 0.25)
		rt.call("refresh_goals")
		if str(rt.call("outcome_phase")) == "gone":
			gone = true
			break
	_ok(bridge.camp_deserted(hab), "the camp is empty")
	var bc := bridge.boarded_count(hab, _now(main))
	_ok(bc.y > 0 and bc.x == bc.y, "everyone who had a seat is aboard (%d of %d)" % [bc.x, bc.y])
	var sd: SiteDeployDirector = sgv.call("site_deploy")
	var lv: Dictionary = sd.event_of(SiteDeploySchedule.ACTION_LEAVE)
	_ok(str(lv.get("by", "")) == "collapse", "a LEAVE event by collapse was written (%s)" % str(lv))
	_ok(gone, "the convoy drove away and the phase is gone (%s, %d parked)" % [str(rt.call("outcome_phase")), _parked(main, vehicles)])
	main.set("time_scale", 0.0)

	# ---- 4. the card, Restock and call them back ---------------------------------
	await _wait(tree, 1.0)
	var card := _open_modal(tree, ArrivalOutcomeCard.MODAL_NAME)
	_ok(card != null, "the outcome card opened")
	if card == null:
		return {"ok": false, "fails": _fails}
	_shoot(main, harness, "03_card")
	var audit := UiAudit.run(vp)
	print("%s: ui audit — %s" % [PREFIX, UiAudit.summary_line(audit)])
	var hud := HudLayout.get_hud()
	if hud != null and int(audit.get("errors", 0)) > 0:
		print("%s: hud %s" % [PREFIX, str(hud.snapshot())])
	for fd in audit.get("findings", []):
		if str((fd as Dictionary).get("severity", "")) == "error":
			print("%s:   %s %s (%s) %s %s" % [PREFIX, str(fd.get("kind", "")), str(fd.get("path", "")),
				str(fd.get("owner", "")), str(fd.get("text", "")), str(fd.get("rect", []))])
	_ok(int(audit.get("errors", 0)) == 0, "the card has no UI audit errors")
	var restock := card.find_child("outcome_restock", true, false) as Button
	_ok(restock != null, "the card has Restock and call them back")
	var before_h := _now(main)
	await HarnessInput.click(vp, HarnessInput.center_of(restock))
	await _wait(tree, 1.0)
	_ok(_open_modal(tree, ArrivalOutcomeCard.MODAL_NAME) == null, "a REAL click on Restock closes the card")
	var full := true
	for tid in tanks:
		var sp: Dictionary = (model.get_item(str(tid)) as Dictionary).get("specs", {})
		if float(sp.get("level", 0.0)) < 0.9:
			full = false
	_ok(full, "the crew's water is full again")
	_ok(sd.event_of(SiteDeploySchedule.ACTION_LEAVE).is_empty(), "the collapse LEAVE is gone")
	var arr := sd.event_of(SiteDeploySchedule.ACTION_ARRIVE)
	_ok(float(arr.get("at_h", 0.0)) > before_h and float(arr.get("at_h", 0.0)) < before_h + 0.2,
		"an ARRIVE a few minutes on (%.3f h)" % (float(arr.get("at_h", 0.0)) - before_h))
	main.set("time_scale", 0.02)
	var home := false
	for i in 1600:
		await _wait(tree, 0.25)
		var sp: Dictionary = (model.get_item(hab) as Dictionary).get("specs", {})
		if _parked(main, vehicles) == vehicles.size() and not bridge.is_away(hab) \
				and int(sp.get("pop_present", 0)) == start:
			home = true
			break
	_ok(home, "the vehicles drive back in and the crew is home (%d parked, away %s)" % [
		_parked(main, vehicles), str(bridge.is_away(hab))])
	rt.call("refresh_goals")
	_ok(str(rt.call("outcome_phase")) == "ok", "the phase is ok again (%s)" % str(rt.call("outcome_phase")))
	_ok(bridge.leavers(hab).is_empty(), "the walk records were cleared")
	main.set("time_scale", 0.0)
	_shoot(main, harness, "04_back")

	# ---- 5. Go back to a checkpoint ----------------------------------------------
	var card2: ModalFrame = rt.call("open_outcome_card")
	await _wait(tree, 0.6)
	var back := card2.find_child("outcome_back", true, false) as Button if card2 != null else null
	_ok(back != null and not back.disabled, "the card offers Go back (the world has checkpoints)")
	if back == null or back.disabled:
		return {"ok": _fails.is_empty(), "fails": _fails}
	await HarnessInput.click(vp, HarnessInput.center_of(back))
	await _wait(tree, 0.8)
	var win := _open_modal(tree, "checkpoints_window")
	_ok(win != null, "a REAL click opens the Checkpoints window")
	if win == null:
		return {"ok": false, "fails": _fails}
	var go: Button = null
	for b in win.find_children("cp_go_*", "Button", true, false):
		go = b as Button
		break
	_ok(go != null, "the window lists a checkpoint")
	if go == null:
		return {"ok": false, "fails": _fails}
	var wid := WorldSession.active_id()
	var scene_id := tree.current_scene.get_instance_id()
	await HarnessInput.click(vp, HarnessInput.center_of(go))
	await _wait(tree, 0.3)
	await HarnessInput.click(vp, HarnessInput.center_of(go))
	var main2: Node = await harness.call("_await_world_scene", scene_id)
	_ok(main2 != null and WorldSession.active_id() != wid, "Go back launched another world (%s)" % WorldSession.active_id())
	CursorController.set_paused(false)
	return {"ok": _fails.is_empty(), "fails": _fails}
