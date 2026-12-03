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
##    P10 (the look; run with -Label boarding_look for the shots to review):
##    a walker carries a bag, the vehicle's door opens ahead of them, they
##    step up into the doorway, the door shuts after; then the camera watches
##    the crew board and the convoy go (board, pull out, chase, watch, outro)
##    and hands the view and the clock back. Shots boarding_01 ... boarding_08.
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


## The site's hour of the day (absolute hours count from local midnight).
func _hour(main: Node) -> float:
	return fposmod(_now(main), 24.0)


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
	# The boarding look is judged on the picture alone: the panels are hidden
	# for those shots (two frames, so the grab is a frame drawn without them).
	var hidden: Array = []
	if name.begins_with("boarding_"):
		for n in main.get_tree().root.find_children("*", "CanvasLayer", true, false):
			var cl := n as CanvasLayer
			if cl.visible:
				cl.visible = false
				hidden.append(cl)
		await main.get_tree().process_frame
		await main.get_tree().process_frame
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [shots, name])
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true


## The look shots are taken without fog: the valley fog (Microclimate) and
## the scene's own fog switched off for the run (nothing is saved).
func _clear_fog(main: Node) -> void:
	var mc := main.get_node_or_null("/root/Microclimate")
	if mc != null and mc.has_method("set_enabled"):
		mc.call("set_enabled", false)
	if main.has_method("set_fog_amount"):
		main.call("set_fog_amount", 0.0)
	if main.has_method("set_volumetric_fog_enabled"):
		main.call("set_volumetric_fog_enabled", false)
	if main.has_method("_apply_advanced_rendering_toggles"):
		main.call("_apply_advanced_rendering_toggles")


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


## A check camera of its own (P10 shots): looks from `eye` at `target` until
## `_cam_off`. The exodus shot is not running while this is used.
var _check_cam: Camera3D = null


func _cam_on(main: Node, eye: Vector3, target: Vector3) -> void:
	if _check_cam == null or not is_instance_valid(_check_cam):
		_check_cam = Camera3D.new()
		_check_cam.name = "BoardingCheckCam"
		_check_cam.fov = 50.0
		main.add_child(_check_cam)
		main.call("push_camera_claim", "boarding_check", {"camera_id": _check_cam.get_instance_id()})
	_check_cam.global_transform = ArrivalCamera.look(eye, target)


func _cam_off(main: Node) -> void:
	if _check_cam != null and is_instance_valid(_check_cam):
		main.call("pop_camera_claim", "boarding_check")
		_check_cam.queue_free()
	_check_cam = null


## A camera spot beside ground point `p`, `back` metres off toward `from`.
func _beside(main: Node, p: Vector2, from: Vector2, back: float, up: float) -> Array:
	var dir := (from - p).normalized() if from.distance_to(p) > 0.1 else Vector2(1, 0)
	# Over the shoulder first, then turned round and pulled in until no house
	# or tree stands between the camera and what it watches.
	return _clear_view(main, p, (dir * 0.5 + Vector2(-dir.y, dir.x)).normalized(), back * 1.12, up)


## A camera on the doorway at `door`, looking out from the vehicle's middle `vc`.
func _door_view(main: Node, door: Vector2, vc: Vector2) -> Array:
	var out := (door - vc).normalized() if door.distance_to(vc) > 0.1 else Vector2(1, 0)
	return _clear_view(main, door, out, 5.0, 1.9)


## The first camera `back` m from `p` along `dir` (turned up to 120 degrees
## either way, then pulled in) that sees `p` past every building and tree.
func _clear_view(main: Node, p: Vector2, dir: Vector2, back: float, up: float) -> Array:
	var ld := main.find_child("TerrainLoader", true, false)
	var sight := ArrivalCamera.sight_fn(ld)
	var gy := TerrainSurfaceQuery.ground_height_at(main, p.x, p.y)
	gy = 0.0 if is_nan(gy) else gy
	var target := Vector3(p.x, gy + 1.0, p.y)
	var first: Array = []
	for f in [1.0, 0.7, 0.5]:
		for a in [0.0, 40.0, -40.0, 80.0, -80.0, 120.0, -120.0]:
			var e2: Vector2 = p + dir.rotated(deg_to_rad(float(a))) * back * float(f)
			var ey := TerrainSurfaceQuery.ground_height_at(main, e2.x, e2.y)
			var eye := Vector3(e2.x, (gy if is_nan(ey) else maxf(ey, gy)) + up, e2.y)
			if first.is_empty():
				first = [eye, target]
			if not bool(sight.call(eye, target)):
				continue
			if _veg_blocks(ld, eye, target):
				continue
			# Nor inside or behind a vehicle's body (props collide; houses do not).
			var hit := main.get_viewport().get_world_3d().direct_space_state.intersect_ray(
				PhysicsRayQueryParameters3D.create(target, eye))
			if not hit.is_empty():
				continue
			return [eye, target]
	return first


func _veg_blocks(ld: Node, eye: Vector3, target: Vector3) -> bool:
	if ld == null or not ld.has_method("veg_block_between"):
		return false
	return not (ld.call("veg_block_between", eye, target) as Dictionary).is_empty()


## The leaver of camp `hab` still walking at `now` who boards soonest but
## still `ahead_s` or more away ({} = none walking); else the soonest.
func _next_walker(bridge: NpcPopulationBridge, hab: String, now: float, ahead_s: float = 0.0,
		before_h: float = INF) -> Dictionary:
	var best := {}
	var soonest := {}
	for r in bridge.leavers(hab):
		var rec := r as Dictionary
		if str(NpcBoarding.state_at(rec, now)["state"]) != "walking":
			continue
		var bh := float(rec["board_h"])
		if soonest.is_empty() or bh < float(soonest["board_h"]):
			soonest = rec
		if bh >= now + ahead_s / 3600.0 and bh <= before_h and (best.is_empty() or bh < float(best["board_h"])):
			best = rec
	return best if not best.is_empty() else soonest


## P10: the look of one person boarding, at 1x. Walks with a bag, the door
## opens ahead of them, they step up into the doorway, the door shuts after.
func _boarding_look(main: Node, harness: Node, bridge: NpcPopulationBridge, hab: String) -> void:
	var tree := main.get_tree()
	var host := main.find_child("NpcPopulationHost", true, false)
	# Far enough off to see them walk with the bag before the door's lead.
	# And boarding before the exodus camera starts: its film-speed hold is
	# only taken when the player's clock is faster, and this leg runs at film
	# speed.
	var ex_h := bridge.exodus_h(hab)
	var before_h := ex_h - (ArrivalCamera.BOARD_LEAD_S + 10.0) / 3600.0 if is_finite(ex_h) else INF
	var rec := _next_walker(bridge, hab, _now(main), NpcBoarding.DOOR_LEAD_S + 30.0, before_h)
	_ok(not rec.is_empty() and host != null, "boarding: a walker and the people's host exist")
	if rec.is_empty() or host == null:
		return
	var id := str(rec["id"])
	var vid := str(rec["vehicle"])
	var door := NpcBoarding.as_v2(rec["door"])
	var board_h := float(rec["board_h"])
	var lead_h := NpcBoarding.DOOR_LEAD_S / 3600.0
	var step_h := NpcBoarding.STEP_IN_S / 3600.0
	# Too close to the door already: take them as they are.
	var dot := {}
	for d in bridge.leaver_dots(_now(main)):
		if str((d as Dictionary).get("id", "")) == id:
			dot = d
	_ok(str(dot.get("work_tool", "")) == NpcBoarding.BAG_TOOL and bool(dot.get("leaving", false)),
		"boarding: the walker's dot carries a bag (%s)" % str(dot.get("work_tool", "")))
	var walk_in := PlacedPropRuntime.find_by_prop_id(main, vid)
	var wi: Node = walk_in.get_node_or_null("VehicleWalkIn") if walk_in != null else null
	var doors: Dictionary = bridge.boarding_doors(_now(main))
	var gap := int((doors.get(vid, {}) as Dictionary).get("gap", -1))
	_ok(wi != null and gap >= 0, "boarding: the vehicle has a door to open (door %d)" % gap)
	# 1. On the walk, before the door's lead: bag in hand, door shut.
	if _now(main) < board_h - lead_h - 4.0 / 3600.0:
		var st := NpcBoarding.state_at(rec, _now(main))
		var view := _beside(main, st["pos"], door, 4.5, 1.7)
		_cam_on(main, view[0], view[1])
		await _wait(tree, 1.6)
		var st2 := NpcBoarding.state_at(rec, _now(main))
		view = _beside(main, st2["pos"], door, 4.5, 1.7)
		_cam_on(main, view[0], view[1])
		await _wait(tree, 0.4)
		# The bag walk, once any walk-start transition is over (sampled a few times).
		var clip := ""
		var av: Variant = null
		for k in 6:
			av = (host.get("_avatars") as Dictionary).get(id)
			clip = str(av.call("pose_clip")) if av != null and is_instance_valid(av) else ""
			if clip == NpcRig.CLIP_WALK_BAG:
				break
			await _wait(tree, 0.25)
		var tool_id := str(av.call("work_tool")) if av != null and is_instance_valid(av) else ""
		print("%s: boarding walker %s clip '%s' tool '%s' style %s" % [PREFIX, id, clip, tool_id, NpcDisplayPrefs.style()])
		_ok(clip == NpcRig.CLIP_WALK_BAG, "boarding: the walker's body plays the bag walk (%s)" % clip)
		if NpcDisplayPrefs.style() == NpcDisplayPrefs.STYLE_SIMPLE or not NpcRig.available():
			_ok(tool_id == NpcBoarding.BAG_TOOL, "boarding: the stick figure holds the bag (%s)" % tool_id)
		# (Earlier boarders can keep the door open: judged on this walker alone.)
		_ok(not NpcBoarding.door_open_at([rec], vid, _now(main)) or _now(main) >= board_h - lead_h,
			"boarding: the door is not due open while the walker is far off")
		await _shoot(main, harness, "boarding_01_walker_with_bag")
	# 2. The door opens ahead of them; the camera on the doorway. Watched at
	# film speed, as the exodus camera shows it: at 120x the door's 7.5 s
	# window passes in a few frames and the 5 Hz door sync may skip it.
	var door_ts := float(main.get("time_scale"))
	main.set("time_scale", ArrivalCamera.FILM_SPEED_X / 3600.0)
	# From outside the doorway (the door point stands out from the wall): the
	# walker's own side can have the vehicle between the camera and the door.
	var vrec := PlacedPropService.get_prop_record(main, vid)
	var vc := Vector2(float(vrec.get("x", door.x)), float(vrec.get("z", door.y)))
	var dview := _door_view(main, door, vc)
	_cam_on(main, dview[0], dview[1])
	var opened := false
	var stepped := false
	var max_elev := 0.0
	var shot_open := false
	var shot_step := false
	var guard := 0
	while _now(main) < board_h and guard < 20000:
		guard += 1
		await tree.process_frame
		var now := _now(main)
		if now >= board_h - lead_h + 0.5 / 3600.0 and wi != null and bool(wi.call("is_open", gap)):
			if not opened:
				opened = true
				_ok(NpcBoarding.door_open_at(bridge.leavers(hab), vid, now)
					and (host.call("boarding_doors_open") as Array).has(vid),
					"boarding: the door opened %.1f s before they board, held by the host" % ((board_h - now) * 3600.0))
			if not shot_open and float(wi.call("open_fraction", gap)) > 0.95:
				shot_open = true
				await _shoot(main, harness, "boarding_02_door_open")
		var v := NpcBoarding.view_at(rec, now, bridge.call("_door_look", vid))
		if float(v["step"]) > 0.0:
			stepped = true
			max_elev = maxf(max_elev, float(v["elev"]))
			if not shot_step and float(v["step"]) > 0.45:
				shot_step = true
				await _shoot(main, harness, "boarding_03_stepping_in")
	# The exodus camera may have started meanwhile (this walker was among the
	# last): the clock is then already at film speed, the runtime takes no hold
	# of its own, and putting the old speed back would run the shot at 120x.
	var rt_door: Node = main.get_node_or_null("FirstArrivalRuntime")
	if rt_door == null or not bool(rt_door.call("is_following")):
		main.set("time_scale", door_ts)
	_ok(opened, "boarding: the door was open before they reached it")
	_ok(stepped and max_elev > 0.15, "boarding: they stepped up into the doorway (%.2f m)" % max_elev)
	_ok(not bridge.leaver_dots(_now(main)).any(func(dd): return str(dd.get("id", "")) == id),
		"boarding: aboard, they are no longer drawn")
	# 3. The door shuts once nobody else is due.
	var shut := false
	for i in 200:
		await _wait(tree, 0.1)
		var now2 := _now(main)
		# Any camp's leavers (other camps can board the same vehicle).
		if bool((bridge.boarding_doors(now2).get(vid, {}) as Dictionary).get("open", false)):
			continue
		await _wait(tree, 1.2)
		shut = wi != null and not bool(wi.call("is_open", gap)) and float(wi.call("open_fraction", gap)) < 0.05 \
			and not (host.call("boarding_doors_open") as Array).has(vid)
		if shut or not bool((bridge.boarding_doors(_now(main)).get(vid, {}) as Dictionary).get("open", false)):
			break
	_ok(shut, "boarding: the door shut after the last one due was in")
	await _shoot(main, harness, "boarding_04_door_shut")
	var w := NpcBoarding.door_window(bridge.leavers(hab), vid)
	_ok(w.size() == 2 and float(w[0]) < board_h and float(w[1]) > board_h,
		"boarding: the door's window brackets the boarding (%.1f s before, %.1f s after)" % [
			(board_h - float(w[0])) * 3600.0 if w.size() == 2 else 0.0, (float(w[1]) - board_h) * 3600.0 if w.size() == 2 else 0.0])
	_cam_off(main)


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
	# The crew gives up in daylight, so the boarding look can be judged. When
	# they give up on their own varies by hours between runs (16:12 and 21:35
	# with the same setup), so late in the morning everyone is made to leave
	# (bridge.everyone_leaves: the path P6 takes at the collapse floor). The
	# water is still cut, so the cause and the needs alarm are the real ones.
	_clear_fog(main)
	var cut_h := _now(main)
	main.set("time_scale", 0.4)
	var warned := false
	var first_leaver := false
	var sent := false
	for i in 2400:
		await _wait(tree, 0.25)
		rt.call("refresh_goals")
		if str(rt.call("outcome_phase")) in ["warning", "leaving", "gone"]:
			warned = true
		if not bridge.leavers(hab).is_empty():
			first_leaver = true
			if sent or _hour(main) >= 8.5 and _hour(main) <= 14.0:
				break
		var hr := _hour(main)
		if not sent and _now(main) - cut_h >= 2.5 and hr >= 9.5 and hr <= 13.0:
			print("%s: everyone leaves at %.2f h (%.1f h after the cut)" % [PREFIX, hr, _now(main) - cut_h])
			main.set("time_scale", 0.02)
			bridge.everyone_leaves(hab)
			sent = true
	if sent:
		# Let the departure pass run and the outcome phase catch up.
		for i in 40:
			await _wait(tree, 0.25)
			rt.call("refresh_goals")
			if str(rt.call("outcome_phase")) in ["warning", "leaving", "gone"]:
				warned = true
			if not bridge.leavers(hab).is_empty() and warned:
				break
		first_leaver = not bridge.leavers(hab).is_empty()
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
	# P10: one person's boarding seen close up, at 1x.
	await _boarding_look(main, harness, bridge, hab)
	# Fast until the crew is two above the collapse floor, then slow enough
	# for the exodus shot to start in time (it starts 25 sim-s before the last
	# one boards; the runtime then holds the clock at film speed itself). Never
	# while the camera already follows: that would be the player's speed change.
	if not bool(rt.call("is_following")):
		main.set("time_scale", 0.4)
	var floor_n := int(ceil(float(start) * NpcPopulationEngine.COLLAPSE_FLOOR_FRAC))
	var gone := false
	var cam_phases: Array = []
	var film_held := false
	var followed := false
	var shot_names := {ArrivalCamera.PHASE_BOARD: "boarding_05_camera_board", ArrivalCamera.PHASE_PULLOUT: "boarding_06_camera_pullout",
		ArrivalCamera.PHASE_CHASE: "boarding_07_camera_chase", ArrivalCamera.PHASE_WATCH: "boarding_08_camera_watch"}
	var phase_age := 0.0
	var phase_t0 := 0
	var shot_done := {}
	var slowed := false
	for i in 12000:
		await _wait(tree, 0.1)
		if i % 3 == 0:
			rt.call("refresh_goals")
		var left := int((bridge.summary_for(hab) as Dictionary).get("count", start))
		if not slowed and left <= floor_n + 2:
			slowed = true
			if not bool(rt.call("is_following")):
				main.set("time_scale", 1.0 / 30.0)
		if bool(rt.call("is_following")):
			followed = true
			var at_film := absf(float(main.get("time_scale")) - ArrivalCamera.FILM_SPEED_X / 3600.0) < 1e-9
			film_held = film_held or bool(rt.call("film_speed_held")) or at_film
			var cp := str(rt.call("camera_phase"))
			if cam_phases.is_empty() or str(cam_phases[cam_phases.size() - 1]) != cp:
				cam_phases.append(cp)
				phase_t0 = Time.get_ticks_msec()
				print("%s: exodus camera %s at poll %d, %.1f h" % [PREFIX, cp, i, fposmod(_now(main), 24.0)])
			# Real seconds in the phase (a poll can take longer than 0.1 s).
			phase_age = float(Time.get_ticks_msec() - phase_t0) / 1000.0
			# A shot a moment into each phase (the watch: once the convoy is in view).
			if shot_names.has(cp) and not shot_done.has(cp) and phase_age >= (2.5 if cp == ArrivalCamera.PHASE_WATCH else 0.0):
				shot_done[cp] = true
				await _shoot(main, harness, str(shot_names[cp]))
		if str(rt.call("outcome_phase")) == "gone" and not bool(rt.call("is_following")):
			gone = true
			break
	# The camera (P10): board, pull out, (chase,) watch, then handed back.
	var seen: Array = rt.call("exodus_phases")
	print("%s: exodus camera phases %s (polled %s)" % [PREFIX, str(seen), str(cam_phases)])
	_ok(followed, "boarding: the camera watched the crew leave")
	var order_ok := true
	var last_i := -1
	for ph in seen:
		var k := [ArrivalCamera.PHASE_BOARD, ArrivalCamera.PHASE_PULLOUT, ArrivalCamera.PHASE_CHASE,
			ArrivalCamera.PHASE_WATCH, ArrivalCamera.PHASE_OUTRO, ArrivalCamera.PHASE_DONE].find(str(ph))
		if k < last_i:
			order_ok = false
		last_i = maxi(last_i, k)
	_ok(order_ok and seen.has(ArrivalCamera.PHASE_BOARD) and seen.has(ArrivalCamera.PHASE_PULLOUT)
		and (seen.has(ArrivalCamera.PHASE_WATCH) or seen.has(ArrivalCamera.PHASE_CHASE))
		and seen.has(ArrivalCamera.PHASE_OUTRO),
		"boarding: the camera's phases came in order, board to outro (%s)" % str(seen))
	_ok(film_held, "boarding: the clock was held at film speed while the camera followed")
	_ok(not bool(rt.call("is_following")) and vp.get_camera_3d() != rt.call("camera")
		and not bool(rt.call("film_speed_held")),
		"boarding: the view and the clock were handed back")
	var host2 := main.find_child("NpcPopulationHost", true, false)
	_ok(host2 == null or (host2.call("boarding_doors_open") as Array).is_empty(),
		"boarding: no door is left held open")
	var lv_ev: Dictionary = (sgv.call("site_deploy") as SiteDeployDirector).event_of(SiteDeploySchedule.ACTION_LEAVE)
	_ok(absf(float(lv_ev.get("spacing_h", 0.0)) - FirstArrival.CONVOY_HEADWAY_H) < 1e-9,
		"boarding: the convoy pulls out close together (%.0f s apart)" % (float(lv_ev.get("spacing_h", 0.0)) * 3600.0))
	var out_order: Array = []
	for vid in rt.call("exodus_vehicles"):
		out_order.append([VehicleDrive.leave_h(PlacedPropService.get_prop_record(main, str(vid))), str(vid)])
	out_order.sort()
	# A LEAVE takes every living vehicle on site in one queue, so another
	# camp's vehicle can pull out between two of the crew's: a gap is a whole
	# number of headways.
	var spaced := out_order.size() >= 1
	var gaps: Array = []
	for k in range(1, out_order.size()):
		var gap_s := (float(out_order[k][0]) - float(out_order[k - 1][0])) * 3600.0
		gaps.append(snappedf(gap_s, 0.1))
		var hw := FirstArrival.CONVOY_HEADWAY_H * 3600.0
		var m := roundf(gap_s / hw)
		if m < 1.0 or absf(gap_s - m * hw) > 2.0:
			spaced = false
	_ok(spaced, "boarding: the boarded vehicles leave one after another (%d, gaps %s s)" % [out_order.size(), str(gaps)])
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
