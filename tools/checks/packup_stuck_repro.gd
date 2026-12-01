extends RefCounted

## The STUCK PACK-UP repro (F-041 slice 0), on a real festival world (sandbox):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/packup_stuck_repro.gd -Label packup_stuck -Timeout 2400
##
## "Pack-up sometimes gets stuck" - the crew starts, then nothing finishes and
## the structure stays half built. This script tries each way the code says it
## can happen (SiteDeployDirector, the four suspects) and reports which one
## sticks. A variant is STUCK when, after its pack-up has had time to finish,
## `stuck_count() > 0`, work is still pending / active, or a structure is not
## packed. One `packupstuck PASS|FAIL: <variant>` line per variant (PASS = it
## finished cleanly); every other line is info and carries no verdict token.
##
##   plain          control: a deploy, then a pack-up, nothing odd
##   replay_window  suspect 2: the pack-up is set INSIDE the finished deploy's
##                  replay window (the items sit under construction)
##   scrub_refire   suspect 1: the pack-up is under way, the clock goes back
##                  past it (undo) and forward over it again
##   two_runs       suspect 1: an event's run and a one-structure (manual) run
##                  pending together
##   host_away      suspect 4: the load-out host (a truck) is away when the
##                  crate is carried to it
##   linkage        suspect 3: a deployed Linkage frame must fold first
##                  (_stow_then_stamp awaits the fold runtime)
## Seeds and removes its own props; writes only the sandbox.

var _fails: Array = []
var _stuck: Array = []
var _tree: SceneTree
var _main: Node
var _loader: Node
var _sgv: Node
var _sd: SiteDeployDirector
var _px := 0.0
var _pz := 0.0
var _spot_n := 0


func _verdict(variant: String, ok: bool, detail: String) -> void:
	print("packupstuck %s: %s — %s" % ["PASS" if ok else "FAIL", variant, detail])
	if not ok:
		_fails.append(variant)
		_stuck.append(variant)


func _info(text: String) -> void:
	print("packupstuck info: %s" % text)


func _now() -> float:
	return float(_main.call("get_absolute_hours"))


func _wait(secs: float) -> void:
	await _tree.create_timer(secs, true, false, true).timeout


func _frames(n: int) -> void:
	for _i in n:
		await _tree.process_frame


func _until(secs: float, pred: Callable) -> bool:
	var t := 0.0
	while t < secs:
		if bool(pred.call()):
			return true
		await _wait(0.25)
		t += 0.25
	return bool(pred.call())


func _rec(pid: String) -> Dictionary:
	return PlacedPropService.get_prop_record(_main, pid)


func _spot() -> Vector2:
	_spot_n += 1
	return Vector2(_px + 6.0 + 7.0 * float(_spot_n % 5), _pz + 6.0 + 7.0 * float(int(_spot_n / 5.0)))


func _pod() -> String:
	var at := _spot()
	var r: Dictionary = PlacedPropService.place_model_at_xz(_main, "shiftpod", at.x, at.y, {"packed": true, "yaw": 20.0})
	return str(r.get("prop_id", ""))


func _info_of(ev_id: String) -> Dictionary:
	return SiteDeploySchedule.fired_info(_sd.record(), ev_id)


func _event_done(ev_id: String) -> bool:
	var i := _info_of(ev_id)
	return not i.is_empty() and bool(i.get("done", false)) and i.has("after")


## Run the clock (0.2 sim-h per real second) until `pred`, then hold it.
func _run_clock(secs: float, pred: Callable) -> bool:
	_main.set("time_scale", 0.2)
	var ok := await _until(secs, pred)
	_main.set("time_scale", 0.0001)
	return ok


func _cleanup(pids: Array) -> void:
	_sd.clear()
	_loader.call("clear_vehicle_arrivals")
	_loader.call("clear_vehicle_departures")
	for pid in pids:
		if not str(pid).is_empty():
			_loader.call("delete_prop_by_id", str(pid))
	await _frames(10)


## Everything that says "stuck": returns "" when clean, else why.
func _stuck_why(pods: Array, want_packed: bool) -> String:
	var why := PackedStringArray()
	var st: Dictionary = _sd.status()
	if bool(st.get("active", false)):
		why.append("still active: %s" % str(st.get("line", "")))
	if int(st.get("pending", 0)) > 0:
		why.append("%d items still pending" % int(st.get("pending", 0)))
	if _sd.stuck_count() > 0:
		why.append("%d stuck build(s)" % _sd.stuck_count())
	for pid in pods:
		var r := _rec(str(pid))
		if not r.is_empty() and bool(r.get("packed", false)) != want_packed:
			why.append("%s is %s" % [str(pid), "standing" if want_packed else "still packed"])
	return ", ".join(why)


func _deploy_pods(pods: Array) -> bool:
	var ev: String = _sd.add_event(SiteDeploySchedule.ACTION_DEPLOY, _now() + 0.05)
	var ok := await _run_clock(900.0, func() -> bool: return _event_done(ev))
	await _wait(2.0)
	return ok


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	await _frames(20)
	_loader = TerrainSurfaceQuery.find_terrain_loader(main)
	_sgv = ServiceLocator.graph()
	if _loader == null or _sgv == null:
		print("packupstuck FAIL: no terrain loader / graph view")
		return {"ok": false}
	var t_load := Time.get_ticks_msec()
	while not bool(_loader.get("load_completed")) and Time.get_ticks_msec() - t_load < 900000:
		await _wait(1.0)
	_sd = _sgv.call("site_deploy")
	_sd.clear()
	main.set("time_scale", 0.0001)
	var day0: float = floor(_now() / 24.0) * 24.0
	main.call("set_absolute_hours", day0 + 11.0)
	var player := main.find_child("Player", true, false) as Node3D
	_px = player.global_position.x if player != null else 0.0
	_pz = player.global_position.z if player != null else 0.0
	PopTestPrefs.set_festival_target_people(0)
	main.call("open_festival_mode")
	for _i in 900:
		await _tree.process_frame
		if bool(main.call("festival_mode_active")):
			break
	await _frames(30)
	if _loader.has_method("apply_festival_population_target"):
		_loader.call("apply_festival_population_target")
	if main.has_method("close_settlement_view"):
		main.call("close_settlement_view")
	await _run_clock(4.0, func() -> bool: return false)   # the camps get their boards
	var bridge: Variant = _sgv.call("npc_population_bridge")
	var crews: Array = bridge.call("crew_summary") if bridge != null else []
	_info("%d crews on the site" % crews.size())
	if crews.is_empty():
		print("packupstuck FAIL: nobody on the site to build or pack anything")
		return {"ok": false}

	await _v_plain()
	await _v_replay_window()
	await _v_scrub_refire()
	await _v_two_runs()
	await _v_host_away()
	await _v_linkage()

	_info("stuck variants: %s" % (", ".join(PackedStringArray(_stuck)) if not _stuck.is_empty() else "none"))
	_sd.clear()
	main.set("time_scale", 0.001)
	return {"ok": _fails.is_empty(), "stuck": _stuck}


# --- the variants -----------------------------------------------------------------------------

func _v_plain() -> void:
	var pod := _pod()
	await _frames(5)
	var deployed := await _deploy_pods([pod])
	var ev: String = _sd.add_event(SiteDeploySchedule.ACTION_PACKUP, _now() + 0.05)
	var ok := await _run_clock(900.0, func() -> bool: return _event_done(ev))
	await _wait(3.0)
	var why := _stuck_why([pod], true)
	_verdict("plain", deployed and ok and why.is_empty(), "deployed %s, pack-up done %s%s" % [str(deployed), str(ok), (" — " + why) if not why.is_empty() else ""])
	await _cleanup([pod])


func _v_replay_window() -> void:
	var pod := _pod()
	await _frames(5)
	var ev_d: String = _sd.add_event(SiteDeploySchedule.ACTION_DEPLOY, _now() + 0.05)
	var deployed := await _run_clock(900.0, func() -> bool: return _event_done(ev_d))
	await _wait(2.0)
	var info := _info_of(ev_d)
	var at := float(info.get("at", _now()))
	var done_h := float(info.get("done_h", _now()))
	var mid := (at + done_h) * 0.5
	_main.call("set_absolute_hours", mid)
	var replaying := await _until(20.0, func() -> bool: return bool(_sd.status().get("replaying", false)))
	_info("inside the deploy window [%.3f, %.3f] at %.3f: replaying=%s" % [at, done_h, mid, str(replaying)])
	var ev_p: String = _sd.add_event(SiteDeploySchedule.ACTION_PACKUP, mid + minf(0.02, (done_h - mid) * 0.5))
	var fired := await _run_clock(120.0, func() -> bool: return _sd.is_fired(ev_p))
	var ok := await _run_clock(900.0, func() -> bool: return _event_done(ev_p))
	await _wait(3.0)
	var packed := bool(_rec(pod).get("packed", false))
	var why := _stuck_why([pod], true)
	_verdict("replay_window", deployed and replaying and fired and ok and packed and why.is_empty(),
		"fired %s, finished %s, packed %s%s" % [str(fired), str(ok), str(packed), (" — " + why) if not why.is_empty() else ""])
	await _cleanup([pod])


func _v_scrub_refire() -> void:
	var pod := _pod()
	await _frames(5)
	var deployed := await _deploy_pods([pod])
	var ev: String = _sd.add_event(SiteDeploySchedule.ACTION_PACKUP, _now() + 0.05)
	var fired := await _run_clock(120.0, func() -> bool: return _sd.is_fired(ev))
	await _wait(1.0)
	var at := float(_info_of(ev).get("at", _now()))
	# The crew is mid-work: go back past the event (undo), then forward over it again.
	_main.call("set_absolute_hours", at - 0.4)
	var undone := await _until(20.0, func() -> bool: return not _sd.is_fired(ev))
	await _wait(2.0)
	var refired := await _run_clock(120.0, func() -> bool: return _sd.is_fired(ev))
	var ok := await _run_clock(900.0, func() -> bool: return _event_done(ev))
	await _wait(3.0)
	var why := _stuck_why([pod], true)
	_verdict("scrub_refire", deployed and fired and undone and refired and ok and why.is_empty(),
		"undone %s, fired again %s, finished %s%s" % [str(undone), str(refired), str(ok), (" — " + why) if not why.is_empty() else ""])
	await _cleanup([pod])


func _v_two_runs() -> void:
	var a := _pod()
	var b := _pod()
	await _frames(5)
	var ev: String = _sd.add_event(SiteDeploySchedule.ACTION_DEPLOY, _now() + 0.05)
	# A second run: one structure handed to a crew by hand while the event runs.
	var q: Dictionary = _sd.queue_item("prop", b, SiteDeploySchedule.ACTION_DEPLOY)
	_info("manual queue: %s" % str(q))
	var ok := await _run_clock(900.0, func() -> bool:
		return _event_done(ev) and not bool(_sd.status().get("active", false)))
	await _wait(3.0)
	var why := _stuck_why([a, b], false)
	_verdict("two_runs", ok and why.is_empty(), "both runs finished %s%s" % [str(ok), (" — " + why) if not why.is_empty() else ""])
	await _cleanup([a, b])


func _v_host_away() -> void:
	var pod := _pod()
	await _frames(5)
	var deployed := await _deploy_pods([pod])
	# A truck beside the pod that has not arrived yet: its door is not a load-out point.
	var spec := VehicleSpec.to_json_safe(VehiclePresets.builtin("box_truck"))
	var vid: String = PlacedPropService.place_prepped_at(_main, VehicleBuilder.MODEL_ID,
		{"record_extra": {"vehicle_spec": spec, "collision_enabled": true}}, _px + 20.0, _pz, 0.0)
	await _frames(10)
	var gate: Dictionary = _loader.call("site_gate")
	var vrec := _rec(vid)
	var arr := VehicleDrive.make(gate["pos"], _xz(vrec), float(vrec.get("yaw", 0.0)), _now() + 50.0, [], gate["entry"])
	PlacedPropService.update_prop_record(_main, vid, {"arrival": arr}, false)
	await _wait(1.5)
	var ev: String = _sd.add_event(SiteDeploySchedule.ACTION_PACKUP, _now() + 0.05)
	var ok := await _run_clock(900.0, func() -> bool: return _event_done(ev))
	await _wait(3.0)
	var stowed := not str(_rec(pod).get("stowed_in", "")).is_empty()
	var why := _stuck_why([pod], true)
	_verdict("host_away", deployed and ok and why.is_empty(),
		"finished %s with the truck away (crate stowed: %s, expected false)%s" % [str(ok), str(stowed), (" — " + why) if not why.is_empty() else ""])
	await _cleanup([pod, vid])


func _xz(rec: Dictionary) -> Vector2:
	return Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))


func _v_linkage() -> void:
	var cfg: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/linkage/presets/starshade_default.json"))
	if not (cfg is Dictionary):
		_info("no StarShade preset - the linkage variant is skipped")
		return
	var at := _spot()
	var r: Dictionary = PlacedPropService.place_model_at_xz(_main, LinkageStructureBuilder.MODEL_ID, at.x, at.y,
		{"linkage_spec": cfg, "packed": true})
	var pid := str(r.get("prop_id", ""))
	if pid.is_empty():
		_info("the linkage kit could not be placed - the variant is skipped")
		return
	await _frames(10)
	_sd.apply_instant(SiteDeploySchedule.ACTION_DEPLOY)
	await _until(60.0, func() -> bool: return not bool(_rec(pid).get("packed", true)))
	await _wait(8.0)   # the unpack's fold sweep
	var ev: String = _sd.add_event(SiteDeploySchedule.ACTION_PACKUP, _now() + 0.05)
	var ok := await _run_clock(1500.0, func() -> bool: return _event_done(ev))
	await _wait(4.0)
	var why := _stuck_why([pid], true)
	_verdict("linkage", ok and why.is_empty(), "finished %s%s" % [str(ok), (" — " + why) if not why.is_empty() else ""])
	await _cleanup([pid])
