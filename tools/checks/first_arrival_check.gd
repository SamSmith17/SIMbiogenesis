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
## 3. the DEPLOY fires: the StarShade goes up hex by hex on its crew site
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
	# The Constellation goes up hex by hex (LinkageDeploySequence): a hex
	# home counts as built.
	if site.is_sequence():
		var hs: Array = site.last_state().get("hexes", [])
		var home := 0
		for h in hs:
			if str((h as Dictionary).get("state", "")) == "placed":
				home += 1
		return {"built": home, "total": hs.size()}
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
	_dir = "user://screenshots/%s" % str(_harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	# P9: the camera follows the lead in; a REAL Esc mid-follow gives the view
	# back. Then the clock goes back before the ARRIVE and the shot runs whole.
	await _camera_esc(main, tree, arrive_h)
	# Here = parked in its spot, or (a city: F-041 P8) standing at the kerb
	# to drop off, which it leaves for its street slot once unloaded.
	var parked := false
	for i in 1200:
		await _wait(tree, 0.25)
		await _camera_watch(main, vehicles)
		if _here_count(main, vehicles) == 3:
			parked = true
			break
	_ok(parked, "all three vehicles are here, parked or dropping off (%s)" % str(_vehicle_states(main, vehicles)))
	_ok(_now(main) <= deploy_h + 0.05, "they are here before the DEPLOY")
	# Where they will stand once parked: never two on one patch.
	var spots: Array = []
	for vid in vehicles:
		var vr := PlacedPropService.get_prop_record(main, str(vid))
		spots.append(Vector2(float(vr.get("x", 0.0)), float(vr.get("z", 0.0))))
	var closest := INF
	for i in spots.size():
		for j in range(i + 1, spots.size()):
			closest = minf(closest, (spots[i] as Vector2).distance_to(spots[j]))
	_ok(closest > 2.5, "no two vehicles park on one patch (closest %.1f m apart)" % closest)
	await _camera_end(main, tree, vehicles)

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
	_ok(part_built, "the frame was seen part built (hex by hex)")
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
	# ---- 4b. growth (P14): a thriving camp draws a vehicle of new people ----
	await _growth_leg(main, tree)
	main.call("set_absolute_hours", end_h)
	await _wait(tree, 4.0)
	_errs("growth")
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


# --- P14: camp growth ------------------------------------------------------------------

func _growth_leg(main: Node, tree: SceneTree) -> void:
	var rt := _runtime(main)
	var sgv := ServiceLocator.graph()
	var bridge: Object = sgv.call("npc_population_bridge") if sgv != null else null
	var st := FirstArrival.read_state()
	var hab := str(st.get("hab", ""))
	if rt == null or bridge == null or hab.is_empty():
		_ok(false, "growth: the runtime, the bridge and the crew's camp exist")
		return
	var roster0 := int(bridge.call("roster_of", hab))
	var n0 := (st.get("growth", []) as Array).size() if st.get("growth") is Array else 0
	# A thriving camp a day after the convoy parked (the clock is not moved).
	rt.set("growth_override", {"now_h": float(st.get("last_park", 0.0)) + 30.0, "morale": 0.95,
		"free_beds": 4, "days_remaining": 9.0, "phase": "ok"})
	main.set("time_scale", 0.02)
	var entry := {}
	for i in 80:
		await _wait(tree, 0.25)
		var g: Variant = FirstArrival.read_state().get("growth", [])
		if g is Array and (g as Array).size() > n0:
			entry = (g as Array)[(g as Array).size() - 1]
			break
	rt.set("growth_override", {})
	_ok(not entry.is_empty(), "growth: a vehicle of new people is sent (%s)" % str(rt.get("growth_verdict")))
	if entry.is_empty():
		return
	var vid := str(entry.get("vehicle_id", ""))
	var vr := _rec(main, vid)
	_ok(vr.get("arrival") is Dictionary, "growth: the vehicle has its own drive in")
	var others_ok := true
	for v in _rec_vehicle_ids(main):
		if str(v) == vid:
			continue
		var ar: Variant = _rec(main, str(v)).get("arrival")
		if ar is Dictionary and float(VehicleDrive.here_h(ar)) > _now(main):
			others_ok = false
	_ok(others_ok, "growth: the convoy's own drives are left as they were")
	var park_h := float(entry.get("park_h", INF))
	_ok(park_h > _now(main), "growth: it is not here yet (parks in %.1f min)" % ((park_h - _now(main)) * 60.0))
	main.set("time_scale", 0.1)
	var shot := false
	for i in 1200:
		await _wait(tree, 0.25)
		var stv := VehicleDrive.pose_of(_rec(main, vid), _now(main))
		if not shot and str(stv.get("state", "")) == VehicleDrive.STATE_DRIVING:
			shot = true
			var p: Variant = stv.get("pos", Vector2.ZERO)
			print("%s growth vehicle driving at %s" % [PREFIX, str(p)])
		if _now(main) >= park_h + 0.02:
			break
	await _wait(tree, 3.0)
	var g2: Array = FirstArrival.read_state().get("growth", [])
	var last: Dictionary = g2[g2.size() - 1] if not g2.is_empty() else {}
	_ok(shot, "growth: the vehicle was seen driving in")
	_ok(bool(last.get("added", false)), "growth: once it is here its people join (%s)" % str(last))
	var roster1 := int(bridge.call("roster_of", hab))
	_ok(roster1 == roster0 + int(entry.get("k", 0)), "growth: the roster grew by %d (%d -> %d)" % [
		int(entry.get("k", 0)), roster0, roster1])
	main.set("time_scale", 0.0)


func _rec_vehicle_ids(main: Node) -> Array:
	var out: Array = []
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	for r in loader.call("placed_prop_records"):
		if VehicleBuilder.handles(str((r as Dictionary).get("model_id", ""))):
			out.append(str((r as Dictionary).get("id", "")))
	return out


# --- P9: the arrival camera ----------------------------------------------------------

var _dir := ""
var _cam_seen: Array = []          # phases in the order first seen
var _cam_frames: Dictionary = {}   # phase -> looks spent in it
var _cam_shot: Dictionary = {}     # phase -> shot taken
var _cam_chase_y := NAN            # the eye's height over the lead in the chase
var _cam_top_y := -INF             # the highest the eye got over the lead's stop
var _cam_settle_looks := 0         # settle looks judged for a clear sight line
var _cam_settle_blocked := 0       # of them, a building between the eye and the lead
var _cam_door := false             # a cargo door stood open during the settle
var _cam_lead_lost := 0            # looks where the lead was behind the camera
var _cam_lights := 0               # most vehicles seen with their lights on


func _shot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])
	print("%s: shot %s" % [PREFIX, name])


func _view_is_convoy_cam(main: Node) -> bool:
	var rt := _runtime(main)
	return rt != null and main.get_viewport().get_camera_3d() == rt.call("camera")


## The lead vehicle's ground point now, Vector3.INF when nobody drives.
func _lead_point(main: Node) -> Vector3:
	var ld := TerrainSurfaceQuery.find_terrain_loader(main)
	var lead := FirstArrival.lead_driving(ld.call("placed_prop_records"), _now(main))
	if lead.is_empty():
		return Vector3.INF
	var node := PlacedPropRuntime.find_by_prop_id(main, str(lead["id"])) as Node3D
	var p: Vector2 = lead["pos"]
	return Vector3(p.x, node.global_position.y if node != null else 0.0, p.y)


## The first follow: the camera takes the view behind the lead at film speed,
## a real Esc hands the view and the clock back at once, and no new shot
## starts while the convoy is still on the road. Then back before the ARRIVE.
func _camera_esc(main: Node, tree: SceneTree, arrive_h: float) -> void:
	var rt := _runtime(main)
	if rt == null:
		_ok(false, "camera: the arrival runtime is up")
		return
	var following := false
	for i in 960:
		await _wait(tree, 0.25)
		if bool(rt.call("is_following")):
			following = true
			break
	_ok(following, "camera: it follows the convoy once the lead sets off")
	if not following:
		return
	await _wait(tree, 1.0)
	_ok(_view_is_convoy_cam(main), "camera: the view is the convoy camera")
	_ok(str(rt.call("camera_phase")) == ArrivalCamera.PHASE_CHASE,
		"camera: it opens on the chase (%s)" % str(rt.call("camera_phase")))
	var film := ArrivalCamera.FILM_SPEED_X / 3600.0
	_ok(bool(rt.call("film_speed_held")) and absf(float(main.get("time_scale")) - film) < 1e-6,
		"camera: the clock runs at film speed while it follows (%.5f)" % float(main.get("time_scale")))
	var cam: Camera3D = rt.call("camera")
	var lp := _lead_point(main)
	if lp != Vector3.INF:
		var to := lp - cam.global_position
		_ok(to.length() < 24.0 and (-cam.global_transform.basis.z).dot(to.normalized()) > 0.6,
			"camera: the lead is in front of it, close (%.1f m)" % to.length())
		_ok(cam.global_position.y - lp.y < 6.0, "camera: the chase is low (%.1f m over the lead)" % (cam.global_position.y - lp.y))
	await _shot(main, "arrival_cam_0_chase_before_esc")
	# A real Esc, through the input pipeline.
	await HarnessInput.press_action("ui_cancel")
	await _wait(tree, 0.4)
	_ok(not bool(rt.call("is_following")), "camera: a REAL Esc mid-follow ends the follow")
	_ok(not _view_is_convoy_cam(main), "camera: and the view is the player's again")
	# (Esc may also pause the game: only the film-speed hold is judged here.)
	_ok(not bool(rt.call("film_speed_held")) and absf(float(main.get("time_scale")) - film) > 1e-6,
		"camera: and the clock is the player's again (%.5f)" % float(main.get("time_scale")))
	await _shot(main, "arrival_cam_1_after_esc")
	await _wait(tree, 1.0)
	_ok(not bool(rt.call("is_following")), "camera: it does not take the view again while the convoy drives")
	# Esc also frees the cursor: put the play state back.
	CursorController.set_paused(false)
	main.set("time_scale", 0.02)
	# Back before the ARRIVE: the road is empty, so the next drive-in is followed.
	main.call("set_absolute_hours", arrive_h - 20.0 / 3600.0)
	await _wait(tree, 1.5)


## One look at the running shot (called four times a second).
func _camera_watch(main: Node, vehicles: Array) -> void:
	var rt := _runtime(main)
	if rt == null:
		return
	var ph := str(rt.call("camera_phase"))
	if ph.is_empty():
		return
	if not _cam_seen.has(ph):
		_cam_seen.append(ph)
	_cam_frames[ph] = int(_cam_frames.get(ph, 0)) + 1
	var cam: Camera3D = rt.call("camera")
	var lp := _lead_point(main)
	if ph == ArrivalCamera.PHASE_CHASE and lp != Vector3.INF:
		_cam_chase_y = cam.global_position.y - lp.y
		if (-cam.global_transform.basis.z).dot((lp - cam.global_position).normalized()) < 0.3:
			_cam_lead_lost += 1
	if ph in [ArrivalCamera.PHASE_CRANE, ArrivalCamera.PHASE_SETTLE] and lp != Vector3.INF:
		_cam_top_y = maxf(_cam_top_y, cam.global_position.y - lp.y)
	# The settle is judged on the shot's own lead: lead_driving is by then
	# the next vehicle, still round a corner behind the buildings.
	var sn := PlacedPropRuntime.find_by_prop_id(main, str(rt.call("camera_lead_id"))) as Node3D
	if ph == ArrivalCamera.PHASE_SETTLE and sn != null:
		lp = sn.global_position
		var sight := ArrivalCamera.sight_fn(main.find_child("TerrainLoader", true, false))
		_cam_settle_looks += 1
		if not bool(sight.call(cam.global_position, lp + Vector3.UP * 1.2)):
			_cam_settle_blocked += 1
			if _cam_settle_blocked <= 3:
				var ld := main.find_child("TerrainLoader", true, false)
				var tg := lp + Vector3.UP * 1.2
				var dv := cam.global_position - tg
				var hit: Dictionary = ld.call("roof_ray", tg, dv.normalized(), dv.length())
				print("%s: settle sight blocked: eye %s lead %s dist %.1f hit t %.2f at %s idx %d; roof at lead %s" % [PREFIX,
					str(cam.global_position), str(lp), dv.length(), float(hit.get("t", -1.0)),
					str(hit.get("position", Vector3.ZERO)), int(hit.get("building_idx", -1)),
					str(ld.call("roof_surface_at", lp.x, lp.z))])
	var lit := 0
	for vid in vehicles:
		var prop := PlacedPropRuntime.find_by_prop_id(main, str(vid))
		if prop == null:
			continue
		if ph == ArrivalCamera.PHASE_SETTLE and CargoDoors.is_open(prop):
			_cam_door = true
		var lights := prop.find_child(VehicleDriveLights.NODE_NAME, true, false) as Node3D
		if lights != null and lights.is_visible_in_tree():
			lit += 1
	_cam_lights = maxi(_cam_lights, lit)
	# One shot a phase, a moment into it (the settle twice: early and late).
	var need := {ArrivalCamera.PHASE_CHASE: 6, ArrivalCamera.PHASE_CRANE: 2,
		ArrivalCamera.PHASE_SETTLE: 6, ArrivalCamera.PHASE_OUTRO: 2}
	if need.has(ph) and not _cam_shot.has(ph) and int(_cam_frames[ph]) >= int(need[ph]):
		_cam_shot[ph] = true
		await _shot(main, "arrival_cam_%d_%s" % [2 + _cam_shot.size(), ph])
	if ph == ArrivalCamera.PHASE_SETTLE and not _cam_shot.has("settle_late") and int(_cam_frames[ph]) >= 20:
		_cam_shot["settle_late"] = true
		await _shot(main, "arrival_cam_%d_settle_late" % [2 + _cam_shot.size()])


## The shot ends by itself: watched to its end, then judged.
func _camera_end(main: Node, tree: SceneTree, vehicles: Array) -> void:
	var rt := _runtime(main)
	if rt == null:
		return
	var handed := false
	for i in 400:
		if not bool(rt.call("is_following")):
			handed = true
			break
		await _camera_watch(main, vehicles)
		await _wait(tree, 0.25)
	print("%s: camera phases %s, looks %s, chase %.1f m up, top %.1f m up, lights on %d" % [PREFIX,
		str(_cam_seen), str(_cam_frames), _cam_chase_y, _cam_top_y, _cam_lights])
	var order := [ArrivalCamera.PHASE_CHASE, ArrivalCamera.PHASE_CRANE, ArrivalCamera.PHASE_SETTLE]
	var in_order := true
	var at := -1
	for ph in order:
		var k := _cam_seen.find(ph)
		if k <= at:
			in_order = false
		at = k
	_ok(in_order, "camera: chase, then crane, then settle (%s)" % str(_cam_seen))
	_ok(_cam_lead_lost == 0, "camera: the lead never left the chase's view (%d looks)" % _cam_lead_lost)
	_ok(_cam_top_y > _cam_chase_y + 3.0, "camera: the crane rises well over the chase (%.1f m against %.1f m)" % [
		_cam_top_y, _cam_chase_y])
	_ok(_cam_settle_looks > 0 and _cam_settle_blocked == 0,
		"camera: no building stands between the settle and the lead (%d of %d looks blocked)" % [
		_cam_settle_blocked, _cam_settle_looks])
	_ok(_cam_door, "camera: a cargo door stands open during the settle")
	_ok(_cam_lights >= 1, "camera: the convoy drives with its lights on at dawn (%d seen lit)" % _cam_lights)
	_ok(handed, "camera: the shot ends by itself and hands the view back")
	_ok(not _view_is_convoy_cam(main), "camera: the view is the player's own camera")
	_ok(not bool(rt.call("film_speed_held")) and absf(float(main.get("time_scale")) - 0.02) < 1e-6,
		"camera: the clock is back at the player's speed (%.5f)" % float(main.get("time_scale")))
	await _wait(tree, 1.0)
	_ok(not bool(rt.call("is_following")), "camera: it does not start again on the vehicles still moving")
	await _shot(main, "arrival_cam_9_handed_back")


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


func _bottom_left(main: Node) -> Array:
	var h := HudLayout.get_hud()
	if h == null:
		return []
	var out: Array = []
	var snap: Dictionary = h.call("snapshot")
	var dbg: Dictionary = h.call("debug_state")
	for k in snap:
		var d: Dictionary = snap[k] if snap[k] is Dictionary else {}
		if bool((dbg.get(k, {}) as Dictionary).get("in_tree_visible", false)):
			out.append("%s %s" % [k, str(d.get("rect", d.get("state", "")))])
	return out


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
		HarnessInput.mouse_move(vp, HarnessInput.center_of(hide_btn))
		await _wait(tree, 0.2)
		var hov: Control = vp.gui_get_hovered_control()
		print("%s: goals hide at %s, hovered %s, card %s form %s peek %s; bottom_left %s" % [PREFIX,
			str(HarnessInput.center_of(hide_btn)), str(hov.get_path()) if hov != null else "none",
			str(card.get_global_rect()), str(card.call("form")), str(card.call("is_peeking")),
			str(_bottom_left(main))])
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
	print("%s: goals after the pointer left: peek %s, mouse %s, card %s, paused %s, processing %s" % [PREFIX,
		str(card.call("is_peeking")), str(card.get_global_mouse_position()), str(card.get_global_rect()),
		str(tree.paused), str(card.is_processing())])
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
