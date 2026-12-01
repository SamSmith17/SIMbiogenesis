extends RefCounted

## The SITE SCRUB AUDIT (F-041 slice 0): every contract that has to hold when
## the clock is dragged back and forth over a built-up site, measured on a
## real world (sandbox):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/site_scrub_audit.gd -Label scrub_audit_walton -Timeout 2400
##   tools\harness.ps1 -World berlin -RunScript res://tools/checks/site_scrub_audit.gd -Label scrub_audit_berlin -Timeout 2400
##
## It seeds its own scenario (Berlin has 1 prop and no people): a gate, a box
## truck with a packed shiftpod stowed in its bay (the pod's home recorded), a
## festival camp of about ten people, and ARRIVE / DEPLOY / PACKUP events (the
## pack-up adds LEAVE). It runs FORWARD through them recording a tape of
## fingerprints (props, tank levels, battery), then scrubs back through the
## settled states and the replay windows in reverse order (with one REAL mouse
## drag of the timeline track per step), then, with the crew events taken off
## the timeline, in a hash-shuffled order over the pure contracts, then the
## sim pre-render and a burning prop.
##
## Output: one `scrubaudit PASS|FAIL: <contract>` line per contract (the
## harness counts those tokens; per-probe lines say "ok" / "MISMATCH" so they
## never count), a table in user://screenshots/<label>/scrub_audit.json, and
## findings worth keeping are for plans/SCRUB_AUDIT.md.
## Writes only the sandbox; everything it seeds is removed again.

const SCALE_RUN := 0.2          # 0.2 sim-hours per real second
const SCALE_HOLD := 0.0001      # the clock all but stands still while probing
const SETTLE_S := 2.0
const TAPE_EVERY_S := 0.4
const STABLE_N := 4
const POP_TOL_M := 2.0          # the clock still creeps at SCALE_HOLD
const JUMP_TOL_M := 2.0
const REPLAY_TOL := 0.03
const FWD_BACK_H := 0.2         # tank / battery are read this far behind the clock

const CONTRACTS := ["deploy_undo_replay", "build_site_replay", "vehicle_drives", "cargo_rewind",
	"population", "tanks", "battery", "sim_prerender", "fire", "real_drag"]

var _main: Node
var _tree: SceneTree
var _loader: Node
var _sgv: Node
var _sd: SiteDeployDirector
var _bridge: Variant = null
var _solar: Node
var _flow: Object
var _shots := ""
var _results := {}
var _tape: Array = []
var _pod := ""
var _vid := ""
var _tanks: Array = []
var _drag_tries := 0
var _drag_hits := 0
var _last_dots := {}


# --- bookkeeping ---------------------------------------------------------------

func _chk(contract: String, ok: bool, detail: String) -> void:
	if not _results.has(contract):
		_results[contract] = {"n": 0, "bad": []}
	var c: Dictionary = _results[contract]
	c["n"] = int(c["n"]) + 1
	if not ok:
		(c["bad"] as Array).append(detail)
	print("scrubaudit probe %s: %s — %s" % [contract, "ok" if ok else "MISMATCH", detail])


func _info(text: String) -> void:
	print("scrubaudit info: %s" % text)


func _now() -> float:
	return float(_main.call("get_absolute_hours"))


func _wait(secs: float) -> void:
	await _tree.create_timer(secs, true, false, true).timeout


func _frames(n: int) -> void:
	for _i in n:
		await _tree.process_frame


func _rec(pid: String) -> Dictionary:
	return PlacedPropService.get_prop_record(_main, pid)


func _xz(rec: Dictionary) -> Vector2:
	return Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))


# --- fingerprints ----------------------------------------------------------------

## What a scrub must put back exactly, for the kit: packed, under construction,
## stowed where, and (when it stands free) where.
func _fp() -> Dictionary:
	var r := _rec(_pod)
	var out := {"packed": bool(r.get("packed", false)),
		"build": r.get("build_state") is Dictionary,
		"stowed_in": str(r.get("stowed_in", ""))}
	if str(out["stowed_in"]).is_empty():
		out["x"] = snappedf(float(r.get("x", 0.0)), 0.1)
		out["z"] = snappedf(float(r.get("z", 0.0)), 0.1)
	return out


func _fp_diff(want: Dictionary, got: Dictionary) -> String:
	var bad := PackedStringArray()
	for k in ["packed", "build", "stowed_in"]:
		if want.get(k) != got.get(k):
			bad.append("%s %s vs %s" % [k, str(want.get(k)), str(got.get(k))])
	if want.has("x") and got.has("x"):
		var d := Vector2(float(want["x"]), float(want["z"])).distance_to(Vector2(float(got["x"]), float(got["z"])))
		if d > 0.15:
			bad.append("moved %.2f m" % d)
	elif want.has("x") != got.has("x"):
		bad.append("stowed state differs")
	return ", ".join(bad)


func _capture() -> void:
	var h := _now()
	var rs: Dictionary = _sd.record()
	var fired := 0
	var settled := PackedStringArray()
	for ev in SiteDeploySchedule.crew_events(rs):
		var info := SiteDeploySchedule.fired_info(rs, str((ev as Dictionary).get("id", "")))
		if info.is_empty():
			continue
		fired += 1
		if bool(info.get("done", false)) and not bool(info.get("after_pending", false)) and info.has("after"):
			settled.append(str((ev as Dictionary).get("action", "")))
	var st: Dictionary = _sd.status()
	var vstate := str(VehicleDrive.pose_of(_rec(_vid), h).get("state", ""))
	var hp := h - FWD_BACK_H
	var e := {"h": h, "hp": hp, "fired": fired, "settled": settled, "active": bool(st.get("active", false)),
		"van": vstate, "fp": _fp(), "tanks": {}, "soc": NAN}
	for tid in _tanks:
		var tl: Object = _flow.call("get_timeline", str(tid))
		if tl != null:
			(e["tanks"] as Dictionary)[str(tid)] = float(tl.call("level_at", hp))
	var et: Object = _solar.get("energy_timeline")
	if et != null:
		e["soc"] = float(et.call("soc_at", hp))
	_tape.append(e)


func _run_forward(pred: Callable, timeout_s: float) -> bool:
	var t := 0.0
	var t0 := Time.get_ticks_msec()
	var beat := 0
	while t < timeout_s:
		if bool(pred.call()):
			return true
		await _wait(TAPE_EVERY_S)
		t += TAPE_EVERY_S
		_capture()
		var real_s := (Time.get_ticks_msec() - t0) / 1000.0
		if int(real_s / 30.0) > beat:
			beat = int(real_s / 30.0)
			_info("waiting %.0f s real (%.1f s counted), clock %.3f h, %d fps, %s" % [real_s, t, _now(),
				Engine.get_frames_per_second(), str(_sd.status().get("line", ""))])
	return bool(pred.call())


func _stable_at(i: int) -> bool:
	if i < STABLE_N - 1:
		return false
	var key := JSON.stringify(_tape[i]["fp"])
	for k in range(1, STABLE_N):
		var o: Dictionary = _tape[i - k]
		if JSON.stringify(o["fp"]) != key or int(o["fired"]) != int(_tape[i]["fired"]) \
				or str(o["van"]) != str(_tape[i]["van"]) or bool(o["active"]):
			return false
	return true


## The latest settled tape entry a predicate accepts, {} when none.
func _pick(pred: Callable) -> Dictionary:
	var best := {}
	for i in _tape.size():
		var e: Dictionary = _tape[i]
		if bool(pred.call(e)) and _stable_at(i):
			best = e
	return best


# --- moving the clock ---------------------------------------------------------------

## What a person is doing, for a mismatch line: " — <id>: <state> <activity>".
func _who(id: String) -> String:
	if id.is_empty() or _bridge == null:
		return ""
	for d in _bridge.call("agent_dots"):
		var dd := d as Dictionary
		if str(dd.get("id", "")) == id:
			return " — %s: %s %s, tier %s" % [id, str(dd.get("state", "?")), str(dd.get("activity", "?")), str(dd.get("tier", "full"))]
	return " — %s" % id


## `frozen_only`: leave out light-tier people on a walk. Their drawn place is
## their segment read at the clock's hour (CrowdRenderer / CrowdCohort.pos_at),
## so a scrub back slides them back along it by design; only the full tier
## and the light tier standing still must not move across a backward scrub.
func _dots(frozen_only: bool = false) -> Dictionary:
	var out := {}
	if _bridge == null:
		return out
	var arr: Array = _bridge.call("agent_dots")
	for d in arr:
		var dd := d as Dictionary
		if frozen_only and str(dd.get("tier", "")) == "light" and int(dd.get("state", 0)) in [1, 4]:   # S_TRAVEL, S_CIRCLE
			continue
		var p: Variant = dd.get("pos", null)
		var v := Vector2.INF
		if p is Vector2:
			v = p
		elif p is Vector3:
			v = Vector2((p as Vector3).x, (p as Vector3).z)
		if v != Vector2.INF:
			out[str(dd.get("id", ""))] = v
			_tier_of[str(dd.get("id", ""))] = str(dd.get("tier", "full"))
	return out


## Each person's tier at the last _dots() read. A camp switching tiers
## re-places its people (NpcTierConvert); that is not a scrub move.
var _tier_of := {}


func _host() -> Object:
	var h: Variant = _sgv.get("_npc_host")
	return h if h != null and is_instance_valid(h) else null


## Jump the clock with the script and let everything settle. With `watch` the
## drawn position of up to 12 people is followed frame by frame; returns the
## biggest one-frame move (a catch-up teleport shows here).
func _goto(h: float, watch: bool = false) -> float:
	var ids: Array = []
	var last := {}
	var host := _host() if watch else null
	if host != null:
		for id in _dots():
			ids.append(id)
			if ids.size() >= 12:
				break
		for id in ids:
			var p: Variant = host.call("drawn_position", str(id))
			if p is Vector3:
				last[id] = Vector2((p as Vector3).x, (p as Vector3).z)
	_main.call("set_absolute_hours", h)
	var worst := 0.0
	for _f in 24:
		await _tree.process_frame
		if host != null and is_instance_valid(host):
			for id in ids:
				var p2: Variant = host.call("drawn_position", str(id))
				if p2 is Vector3:
					var v := Vector2((p2 as Vector3).x, (p2 as Vector3).z)
					if last.has(id):
						worst = maxf(worst, (last[id] as Vector2).distance_to(v))
					last[id] = v
	await _wait(SETTLE_S)
	await _frames(4)
	return worst


## The REAL way a player scrubs: press on the timeline track, drag across it.
var _skip_said := {}


func _drag_skip(why: String) -> void:
	if not _skip_said.has(why):
		_skip_said[why] = true
		_info("real drag skipped: " + why)


## Returns true when a drag was possible and the playhead moved toward the
## target (the caller then sets the exact hour).
func _drag_to(h_from: float, h_to: float) -> bool:
	var tl: Node = _main.get_node_or_null("UILayer/TimelineUI")
	if tl == null:
		return false
	if int(tl.call("get_bar_mode")) != 0:
		tl.call("set_bar_mode", 0, false)
		await _frames(4)
	var track := tl.get("_track") as Control
	if track == null or not track.is_visible_in_tree() or track.size.x < 100.0:
		_drag_skip("the track is hidden or too narrow (%s)" % ("missing" if track == null else "%.0f px, visible %s" % [track.size.x, str(track.is_visible_in_tree())]))
		return false
	# A window that holds both hours with a margin (the default follows the
	# playhead and may not reach the target).
	var tv: Object = tl.get("_track_view")
	if tv != null:
		var lo := minf(h_from, h_to)
		var hi := maxf(h_from, h_to)
		var span := maxf((hi - lo) * 1.6, 2.0)
		tv.call("set_span", span)
		tv.set("follow_playhead", false)
		tv.set("start", lo - (span - (hi - lo)) * 0.5)
		track.queue_redraw()
		await _frames(2)
	var win: PackedFloat64Array = tl.call("_track_window")
	if win.size() < 2 or win[1] <= 0.0:
		_drag_skip("no track window")
		return false
	var w := track.size.x
	# Pressing on the playhead's pixel can set the clock up to a pixel on.
	_last_drag_px_s = win[1] / maxf(w, 1.0) * 3600.0
	var fx := (h_from - win[0]) / win[1] * w
	var tx := (h_to - win[0]) / win[1] * w
	if fx < 6.0 or fx > w - 6.0 or tx < 6.0 or tx > w - 6.0 or absf(fx - tx) < 4.0:
		_drag_skip("an hour off the track (from x %.0f, to x %.0f of %.0f)" % [fx, tx, w])
		return false
	var xf := track.get_global_transform_with_canvas()
	var layout: Variant = tl.get("_track_layout")
	var y := -1.0
	for frac in [0.35, 0.5, 0.2, 0.65, 0.8]:
		var yy: float = track.size.y * float(frac)
		var flag := str(tl.call("_deploy_flag_at", Vector2(fx, yy)))
		var edge := layout != null and int(layout.call("resize_hit_at", yy)) >= 0
		if flag.is_empty() and not edge:
			y = yy
			break
	if y < 0.0:
		_drag_skip("no free row on the track (flags or resize edges everywhere)")
		return false
	_drag_tries += 1
	var before := _now()
	await HarnessInput.drag(_main.get_viewport(), xf * Vector2(fx, y), xf * Vector2(tx, y), 14)
	await _frames(4)
	var after := _now()
	var moved := absf(after - before) > 1e-4
	if moved:
		_drag_hits += 1
	return moved


## Move to `h`: a real drag first when asked and possible, then the exact hour.
## Sim seconds the last _go moved the clock FORWARD after its drag (a drag
## lands on a pixel; setting the exact hour afterwards can be a step on).
var _last_forward_s := 0.0
## A walker may cover this much ground per forward sim second (full tier).
const WALK_TOL_MPS := 1.6


## One timeline pixel in sim seconds on the last drag.
var _last_drag_px_s := 0.0


## `_last_forward_s` ADDS UP over every _go until the people check reads and
## clears it (window probes drag between two people checks).
func _go(h: float, use_drag: bool, watch: bool = false) -> float:
	if use_drag:
		_last_drag_px_s = 0.0
		await _drag_to(_now(), h)
		_last_forward_s += maxf(0.0, (h - _now()) * 3600.0) + _last_drag_px_s
	return await _goto(h, watch)


# --- checks that read the world ---------------------------------------------------------

func _check_vehicle(_h: float, label: String) -> void:
	# The clock creeps at SCALE_HOLD while the probe settles (~0.7 sim-s over
	# 2 s): compare with the hour it is at NOW, not the hour it was set to.
	var h := _now()
	var vrec := _rec(_vid)
	var pose: Dictionary = VehicleDrive.pose_of(vrec, h)
	var st := str(pose.get("state", ""))
	var node := PlacedPropRuntime.find_by_prop_id(_main, _vid) as Node3D
	if node == null:
		_chk("vehicle_drives", false, "%s: no prop node" % label)
		return
	var bad := PackedStringArray()
	var busy := node.has_meta("vehicle_driving_in")
	if busy != (st != "parked"):
		bad.append("busy=%s but state %s" % [str(busy), st])
	if st == "away":
		if node.visible:
			bad.append("visible while away")
	else:
		if not node.visible:
			bad.append("hidden while %s" % st)
		var p: Vector2 = pose["pos"]
		var d := Vector2(node.global_position.x, node.global_position.z).distance_to(p)
		if d > 0.05:
			bad.append("%.2f m off the pose" % d)
		if st == "driving":
			var mr := node.get_node_or_null("ModelRoot") as Node3D
			if mr != null:
				var dy := absf(rad_to_deg(angle_difference(mr.rotation.y, float(pose["yaw"]))))
				if dy > 1.0:
					bad.append("%.1f deg off the pose yaw" % dy)
	_chk("vehicle_drives", bad.is_empty(), "%s (%s): %s" % [label, st, ", ".join(bad) if not bad.is_empty() else "matches"])
	# The people follow the vehicle: away before it parks and after it is gone.
	var arr := {}
	for a in _loader.call("vehicle_arrivals"):
		if str((a as Dictionary).get("id", "")) == _vid:
			arr = a
	if arr.is_empty() or _bridge == null or (_bridge.call("crew_summary") as Array).is_empty():
		return
	var want_away := h < float(arr.get("park_h", -INF)) or h >= float(arr.get("gone_h", INF))
	var is_away := not (_bridge.call("away_camps") as Dictionary).is_empty()
	_chk("vehicle_drives", is_away == want_away, "%s: camps away=%s, expected %s" % [label, str(is_away), str(want_away)])


func _check_cargo(h: float, label: String, want_stowed: bool) -> void:
	var r := _rec(_pod)
	var in_host := str(r.get("stowed_in", "")) == _vid
	var bad := PackedStringArray()
	if in_host != want_stowed:
		bad.append("stowed_in=%s, expected %s" % [str(in_host), str(want_stowed)])
	if in_host:
		var node := PlacedPropRuntime.find_by_prop_id(_main, _pod) as Node3D
		var vnode := PlacedPropRuntime.find_by_prop_id(_main, _vid) as Node3D
		var st := str(VehicleDrive.pose_of(_rec(_vid), h).get("state", ""))
		if node != null and vnode != null and st != "away":
			var d := Vector2(node.global_position.x, node.global_position.z).distance_to(
				Vector2(vnode.global_position.x, vnode.global_position.z))
			if d > 10.0:
				bad.append("crate %.1f m from its truck" % d)
	_chk("cargo_rewind", bad.is_empty(), "%s: %s" % [label, ", ".join(bad) if not bad.is_empty() else "stowed as expected"])


func _check_entry(e: Dictionary, label: String) -> void:
	var hp: float = float(e["hp"])
	for tid in (e["tanks"] as Dictionary):
		var tl: Object = _flow.call("get_timeline", str(tid))
		if tl == null:
			continue
		var got := float(tl.call("level_at", hp))
		var want := float((e["tanks"] as Dictionary)[tid])
		_chk("tanks", absf(got - want) <= 1e-6, "%s tank %s: %.6f vs %.6f" % [label, str(tid), got, want])
	var et: Object = _solar.get("energy_timeline")
	if et != null and not is_nan(float(e["soc"])):
		var soc := float(et.call("soc_at", hp))
		_chk("battery", absf(soc - float(e["soc"])) <= 1e-6, "%s soc %.6f vs %.6f kWh" % [label, soc, float(e["soc"])])


## Inside a finished event's window: the director replays, the site's replay
## fraction follows the project's trace, and the fraction only grows with time.
func _replay_probe(ev_id: String, label: String, use_drag: bool) -> void:
	var info := SiteDeploySchedule.fired_info(_sd.record(), ev_id)
	if info.is_empty() or not info.has("done_h"):
		_chk("build_site_replay", false, "%s: the event has no finished stamp" % label)
		return
	var at := float(info.get("at", 0.0))
	var done_h := float(info["done_h"])
	var trace: Array = []
	for p in info.get("projects", []):
		if str(((p as Dictionary).get("item", {}) as Dictionary).get("id", "")) == _pod:
			trace = (p as Dictionary).get("trace", [])
	if trace.is_empty() or done_h - at < 0.05:
		_info("%s: window %.3f h with %d trace points — too short to probe" % [label, done_h - at, trace.size()])
		return
	var pairs: Array = []
	for frac in [0.9, 0.7, 0.5, 0.3, 0.1]:
		var h := at + (done_h - at) * float(frac)
		await _go(h, use_drag)
		var st: Dictionary = _sd.status()
		var run: Variant = _rec(_pod).get(PalletRackBuildSite.RECORD_KEY)
		var got := float((run as Dictionary).get("replay_frac", -1.0)) if run is Dictionary else -1.0
		var want := SiteDeploySchedule.trace_frac(trace, h)
		_chk("deploy_undo_replay", bool(st.get("replaying", false)), "%s at %.0f %%: replaying=%s" % [label, float(frac) * 100.0, str(st.get("replaying", false))])
		_chk("build_site_replay", got >= 0.0 and absf(got - want) <= REPLAY_TOL,
			"%s at %.0f %%: site %.3f vs trace %.3f" % [label, float(frac) * 100.0, got, want])
		pairs.append([h, got])
	pairs.sort_custom(func(a, b) -> bool: return float(a[0]) < float(b[0]))
	var mono := true
	for i in range(1, pairs.size()):
		if float(pairs[i][1]) < float(pairs[i - 1][1]) - 0.02:
			mono = false
	_chk("build_site_replay", mono, "%s: replay fraction grows with time %s" % [label, str(pairs.map(func(p): return snappedf(float(p[1]), 0.01)))])


# --- the run --------------------------------------------------------------------------------

func run(main: Node, harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	_shots = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_shots))
	await _frames(20)
	_loader = TerrainSurfaceQuery.find_terrain_loader(main)
	_sgv = ServiceLocator.graph()
	if _loader == null or _sgv == null:
		print("scrubaudit FAIL: no terrain loader / graph view on this world")
		return {"ok": false}
	# Berlin's OSM is 62 MB: wait for the loader to be fully built.
	var t_load := Time.get_ticks_msec()
	while not bool(_loader.get("load_completed")) and Time.get_ticks_msec() - t_load < 900000:
		await _wait(1.0)
	await _wait(2.0)
	var world_label := str(_loader.get("_lat")) + "," + str(_loader.get("_lon"))
	_info("loader built after %.0f s (site %s)" % [float(Time.get_ticks_msec() - t_load) / 1000.0, world_label])
	_sd = _sgv.call("site_deploy")
	_solar = main.find_child("SolarUI", true, false)
	_flow = _sgv.call("resource_flow_engine")
	var prev_target := PopTestPrefs.festival_target_people()

	await _setup_scenario()
	if _pod.is_empty() or _vid.is_empty():
		print("scrubaudit FAIL: the scenario could not be placed")
		return {"ok": false}
	var model: Object = _sgv.get("model")
	for it in (model.get("items") as Array):
		if it is Dictionary and str((it as Dictionary).get("type", "")) == "resource" and _tanks.size() < 6:
			if _flow.call("get_timeline", str((it as Dictionary).get("id", ""))) != null:
				_tanks.append(str((it as Dictionary).get("id", "")))
	_info("%d tanks on the graph, bridge %s" % [_tanks.size(), "up" if _bridge != null else "absent"])

	# --- forward: the whole scenario, taping as it goes ----------------------------------
	var now0 := _now()
	var ev_arr: String = _sd.add_event(SiteDeploySchedule.ACTION_ARRIVE, now0 + 0.5)
	var ev_dep: String = _sd.add_event(SiteDeploySchedule.ACTION_DEPLOY, now0 + 1.6)
	_main.set("time_scale", SCALE_RUN)
	_capture()
	var fired_dep := await _run_forward(func() -> bool: return _sd.is_fired(ev_dep), 120.0)
	var done_dep := await _run_forward(func() -> bool:
		var i := SiteDeploySchedule.fired_info(_sd.record(), ev_dep)
		return not i.is_empty() and bool(i.get("done", false)) and i.has("after"), 900.0)
	_chk("deploy_undo_replay", fired_dep and done_dep, "forward: the deploy fired and finished (%s)" % str(_sd.status().get("line", "")))
	await _run_forward(func() -> bool: return false, 2.4)   # a few settled entries
	var ev_pk: String = _sd.add_event(SiteDeploySchedule.ACTION_PACKUP, _now() + 0.05)
	var fired_pk := await _run_forward(func() -> bool: return _sd.is_fired(ev_pk), 120.0)
	var done_pk := await _run_forward(func() -> bool:
		var i := SiteDeploySchedule.fired_info(_sd.record(), ev_pk)
		return not i.is_empty() and bool(i.get("done", false)) and i.has("after"), 1200.0)
	_chk("deploy_undo_replay", fired_pk and done_pk, "forward: the pack-up fired and finished (%s)" % str(_sd.status().get("line", "")))
	await _run_forward(func() -> bool: return false, 2.4)
	var vrec := _rec(_vid)
	var gone_h := VehicleDrive.gone_h(vrec)
	if gone_h < INF:
		await _run_forward(func() -> bool: return _now() > gone_h + 0.3, 300.0)
	else:
		_info("no departure was scheduled for the truck (no LEAVE event?)")
	await _run_forward(func() -> bool: return false, 2.0)
	_main.set("time_scale", SCALE_HOLD)
	_info("tape: %d entries over %.2f sim-h" % [_tape.size(), float(_tape[_tape.size() - 1]["h"]) - float(_tape[0]["h"])])

	# --- the probes, picked from the tape -------------------------------------------------
	var arr_rec := {}
	for a in _loader.call("vehicle_arrivals"):
		if str((a as Dictionary).get("id", "")) == _vid:
			arr_rec = a
	var park_h := float(arr_rec.get("park_h", now0 + 0.7))
	var start_h := float(arr_rec.get("start_h", now0 + 0.5))
	var info_dep := SiteDeploySchedule.fired_info(_sd.record(), ev_dep)
	var dep_at := float(info_dep.get("at", now0 + 1.6))
	var p_pre := _pick(func(e: Dictionary) -> bool: return int(e["fired"]) == 0 and str(e["van"]) == "away" and float(e["h"]) < start_h)
	var p_arrived := _pick(func(e: Dictionary) -> bool:
		return int(e["fired"]) == 0 and str(e["van"]) == "parked" and float(e["h"]) > park_h + 0.1 and float(e["h"]) < dep_at - 0.1)
	var p_after_dep := _pick(func(e: Dictionary) -> bool:
		return int(e["fired"]) == 1 and (e["settled"] as PackedStringArray).has("deploy") and str(e["van"]) == "parked")
	var p_after_pk := _pick(func(e: Dictionary) -> bool:
		return int(e["fired"]) == 2 and (e["settled"] as PackedStringArray).has("packup") and str(e["van"]) == "parked")
	var p_after_leave := _pick(func(e: Dictionary) -> bool:
		return int(e["fired"]) == 2 and str(e["van"]) == "away" and float(e["h"]) > gone_h + 0.05)
	for pair in [["pre-arrival", p_pre], ["arrived", p_arrived], ["after deploy", p_after_dep],
			["after pack-up", p_after_pk], ["after leave", p_after_leave]]:
		if (pair[1] as Dictionary).is_empty():
			_info("no settled tape entry for '%s' — that probe is skipped" % str(pair[0]))

	# --- reverse pass: settled states and replay windows, backward only -------------------
	# Every step moves BACK (a crew event crossed forward again would run the real
	# crew), the first leg of each with a real drag of the timeline track.
	var before := _dots(true)
	var before_tier := _tier_of.duplicate()
	_last_forward_s = 0.0
	var steps: Array = [
		["after leave", p_after_leave, "settled", false],
		["after pack-up", p_after_pk, "settled", true],
		["pack-up window", {"ev": ev_pk}, "window", true],
		["after deploy", p_after_dep, "settled", true],
		["deploy window", {"ev": ev_dep}, "window", true],
		["arrived", p_arrived, "settled", true],
		["mid drive", {"h": (start_h + park_h) * 0.5}, "pure", true],
		["pre-arrival", p_pre, "settled", true],
	]
	for s in steps:
		var label := str(s[0])
		var target: Dictionary = s[1]
		var kind := str(s[2])
		var drag := bool(s[3])
		if target.is_empty():
			continue
		if kind == "window":
			await _replay_probe(str(target["ev"]), label, drag)
			_check_vehicle(_now(), label)
			continue
		var h: float = float(target["hp"]) if kind == "settled" else float(target["h"])
		var jump := await _go(h, drag, true)
		_chk("population", jump <= JUMP_TOL_M, "%s: biggest one-frame move of a drawn person %.2f m" % [label, jump])
		var after := _dots(true)
		var worst := 0.0
		var worst_id := ""
		var common := 0
		var switched := 0
		for id in after:
			if before.has(id) and str(before_tier.get(id, "")) != str(_tier_of.get(id, "")):
				switched += 1
				continue
			if before.has(id):
				common += 1
				var dm := (before[id] as Vector2).distance_to(after[id] as Vector2)
				if dm > worst:
					worst = dm
					worst_id = str(id)
		if common > 0:
			var tol := POP_TOL_M + WALK_TOL_MPS * _last_forward_s
			_chk("population", worst <= tol, "%s: %d people, worst move %.2f m across a backward scrub (frozen; %.1f m allowed for %.0f s the drag left the clock short)%s" % [label, common, worst, tol, _last_forward_s, _who(worst_id)])
		else:
			_info("%s: no people on both sides of the scrub" % label)
		_last_forward_s = 0.0
		if switched > 0:
			_info("%s: %d people changed tier across the scrub (not compared)" % [label, switched])
		before = after
		before_tier = _tier_of.duplicate()
		_check_vehicle(h, label)
		if kind == "settled":
			var diff := _fp_diff(target["fp"] as Dictionary, _fp())
			_chk("deploy_undo_replay", diff.is_empty(), "%s: %s" % [label, diff if not diff.is_empty() else "kit state equals the forward value"])
			_check_entry(target, label)
			if label == "pre-arrival" or label == "arrived":
				_check_cargo(h, label, true)
			elif label == "after deploy":
				_check_cargo(h, label, false)
		else:
			_check_cargo(h, label, true)

	# --- the shuffled pass: pure contracts, any order, the crew events off the timeline ---
	_sd.remove_event(ev_dep)
	_sd.remove_event(ev_pk)
	await _wait(1.0)
	var picks: Array = []
	var stride := maxi(int(float(_tape.size()) / 8.0), 1)
	var i := 0
	while i < _tape.size():
		picks.append({"label": "tape %d" % i, "h": float(_tape[i]["hp"]), "entry": _tape[i]})
		i += stride
	picks.append({"label": "mid drive", "h": (start_h + park_h) * 0.5, "entry": {}})
	if gone_h < INF:
		picks.append({"label": "after leave", "h": gone_h + 0.2, "entry": {}})
	picks.sort_custom(func(a, b) -> bool: return hash(str(a["label"]) + "scrub") < hash(str(b["label"]) + "scrub"))
	var idx := 0
	for pk in picks:
		await _go(float(pk["h"]), idx % 2 == 1)
		idx += 1
		_check_vehicle(float(pk["h"]), "shuffled " + str(pk["label"]))
		_check_cargo(float(pk["h"]), "shuffled " + str(pk["label"]), true)
		if not (pk["entry"] as Dictionary).is_empty():
			_check_entry(pk["entry"] as Dictionary, "shuffled " + str(pk["label"]))

	# A small forward step after a rebase: no catch-up burst (the specs agree with the timelines).
	var h_pre := float(p_pre["hp"]) if not p_pre.is_empty() else now0
	await _goto(h_pre)
	await _goto(h_pre + 0.03)
	for tid in _tanks:
		var tl2: Object = _flow.call("get_timeline", str(tid))
		var it2: Variant = null
		for it in (model.get("items") as Array):
			if it is Dictionary and str((it as Dictionary).get("id", "")) == str(tid):
				it2 = it
		if tl2 != null and it2 != null:
			var spec_level := float(((it2 as Dictionary).get("specs", {}) as Dictionary).get("level", 0.0))
			var cap := maxf(float(((it2 as Dictionary).get("specs", {}) as Dictionary).get("capacity", 1.0)), 1.0)
			var want := float(tl2.call("level_at", h_pre + 0.03))
			_chk("tanks", absf(spec_level - want) <= 0.02 * cap, "no catch-up burst after a rebase: tank %s %.3f vs timeline %.3f" % [str(tid), spec_level, want])

	await _stage_prerender()
	await _stage_fire()

	# --- real drag, summed up -------------------------------------------------------------------
	_chk("real_drag", _drag_tries > 0 and _drag_hits == _drag_tries,
		"%d of %d real timeline drags moved the playhead (0 tries = the track was never reachable)" % [_drag_hits, _drag_tries])

	# --- clean up -------------------------------------------------------------------------------------
	for pid in [_pod, _vid]:
		if not str(pid).is_empty():
			_loader.call("delete_prop_by_id", str(pid))
	_sd.clear()
	_loader.call("clear_vehicle_arrivals")
	_loader.call("clear_vehicle_departures")
	PopTestPrefs.set_festival_target_people(prev_target)
	_main.set("time_scale", 0.001)
	return _finish()


func _finish() -> Dictionary:
	var table := {}
	var all_ok := true
	for cname in CONTRACTS:
		if not _results.has(cname):
			print("scrubaudit SKIP: %s — nothing measured on this world" % cname)
			table[cname] = {"status": "SKIP", "probes": 0, "mismatches": []}
			continue
		var c: Dictionary = _results[cname]
		var bad: Array = c["bad"]
		var ok := bad.is_empty()
		all_ok = all_ok and ok
		print("scrubaudit %s: %s (%d probes, %d mismatches)%s" % ["PASS" if ok else "FAIL", cname, int(c["n"]), bad.size(),
			"" if ok else " first: " + str(bad[0])])
		table[cname] = {"status": "PASS" if ok else "FAIL", "probes": int(c["n"]), "mismatches": bad}
	var f := FileAccess.open("%s/scrub_audit.json" % _shots, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"contracts": table, "tape_entries": _tape.size()}, "\t"))
		f.close()
	return {"ok": all_ok, "contracts": table}


# --- the scenario ---------------------------------------------------------------------------------------

func _setup_scenario() -> void:
	_sd.clear()
	_loader.call("clear_vehicle_arrivals")
	_loader.call("clear_vehicle_departures")
	_main.set("time_scale", SCALE_HOLD)
	var day0: float = floor(_now() / 24.0) * 24.0
	_main.call("set_absolute_hours", day0 + 9.0)
	await _frames(5)
	var player := _main.find_child("Player", true, false) as Node3D
	var px := player.global_position.x if player != null else 0.0
	var pz := player.global_position.z if player != null else 0.0
	# A camp of about ten, through festival mode's own easy supplies.
	PopTestPrefs.set_festival_target_people(10)
	_main.call("open_festival_mode")
	for _i in 900:
		await _tree.process_frame
		if bool(_main.call("festival_mode_active")):
			break
	await _frames(30)
	if _main.has_method("close_settlement_view"):
		_main.call("close_settlement_view")
	await _frames(10)
	_bridge = _sgv.call("npc_population_bridge")
	# The gate where the player stands, the truck beside, the pod's home near both.
	var pose: Dictionary = SiteGateBuilder.pose_from_player(_main)
	_loader.call("set_site_gate_here", float(pose["x"]), float(pose["z"]), float(pose["yaw_deg"]))
	await _frames(5)
	var home := Vector2(px + 8.0, pz + 6.0)
	var spec := VehicleSpec.to_json_safe(VehiclePresets.builtin("box_truck"))
	_vid = PlacedPropService.place_prepped_at(_main, VehicleBuilder.MODEL_ID,
		{"record_extra": {"vehicle_spec": spec, "collision_enabled": true}}, px + 16.0, pz, 0.0)
	var r: Dictionary = PlacedPropService.place_model_at_xz(_main, "shiftpod", home.x, home.y, {"packed": true, "yaw": 37.0})
	_pod = str(r.get("prop_id", ""))
	await _frames(10)
	if _pod.is_empty() or _vid.is_empty():
		return
	# The kit rides in the truck's bay and remembers where it belongs.
	PlacedPropService.update_prop_record(_main, _pod, {"deploy_home": {"x": home.x, "z": home.y,
		"yaw": 37.0, "y_offset": 0.0}}, false)
	var stowed := bool(_loader.call("stow_prop_in", _pod, _vid))
	_info("pod %s %s the truck %s" % [_pod, "stowed in" if stowed else "NOT stowed in", _vid])
	await _frames(10)


# --- sim pre-render --------------------------------------------------------------------------------------------

func _stage_prerender() -> void:
	var sr: Node = _sgv.call("sim_renderer")
	if sr == null:
		_info("no sim renderer")
		return
	var ws: Node = _main.get_node_or_null("/root/WeatherService")
	var t0 := Time.get_ticks_msec()
	while ws != null and ws.has_method("has_data") and not bool(ws.call("has_data")) and Time.get_ticks_msec() - t0 < 20000:
		await _wait(0.25)
	# Everything a render depends on outside the graph must hold still first.
	var sig := str(_sgv.call("_weather_sig"))
	var still := Time.get_ticks_msec()
	while Time.get_ticks_msec() - still < 3000 and Time.get_ticks_msec() - t0 < 60000:
		await _wait(0.25)
		var s2 := str(_sgv.call("_weather_sig"))
		if s2 != sig:
			sig = s2
			still = Time.get_ticks_msec()
	var play := _now()
	var res: Dictionary = sr.call("start", play + 2.0)
	if not bool(res.get("ok", false)):
		_info("the render was refused (%s) — the sim pre-render contract is not measured here" % str(res.get("why", "?")))
		return
	var tr := Time.get_ticks_msec()
	while bool(sr.call("is_active")) and Time.get_ticks_msec() - tr < 120000:
		await _wait(0.25)
	var cache: Object = sr.get("cache")
	var et: Object = _solar.get("energy_timeline")
	var soc_mid := float(et.call("soc_at", play + 1.0)) if et != null else NAN
	_chk("sim_prerender", bool(cache.call("covers", play + 1.0)) and not bool(cache.call("covers", play + 2.6)),
		"the cache covers the rendered range and not past it")
	await _goto(play + 1.0)
	_chk("sim_prerender", bool(_sgv.call("is_replaying")), "scrubbed into the range the ambient tick replays")
	var bat := float(_solar.call("get_battery_kwh_stored"))
	_chk("sim_prerender", is_nan(soc_mid) or absf(bat - soc_mid) < 0.05, "ambient battery %.3f kWh equals the cache %.3f" % [bat, soc_mid])
	if not (is_nan(soc_mid) or absf(bat - soc_mid) < 0.05):
		var et2: Object = _solar.get("energy_timeline")
		var now_h := _now()
		_info("prerender diag: now %.4f (play+1 %.4f), tape [%.4f, %.4f] covers %s, soc_at(now) %.3f, soc_at(play+1) now %.3f, cap %.2f, rendered %s, cache covers now %s, replaying %s, user_rev moves since render? see trace"
			% [now_h, play + 1.0, float(et2.call("start_abs_hours")), float(et2.call("end_abs_hours")),
			str(_solar.call("_tape_covers", now_h)), float(et2.call("soc_at", now_h)), float(et2.call("soc_at", play + 1.0)),
			float(_solar.get("BATTERY_CAPACITY_KWH")), str(_solar.call("_in_rendered_range", now_h)),
			str(bool((sr.get("cache") as Object).call("covers", now_h))), str(bool(_sgv.call("is_replaying")))])
	await _goto(play + 2.6)
	_chk("sim_prerender", not bool(_sgv.call("is_replaying")), "past the end of the range it integrates again")
	# A render after a scrub starts at the playhead.
	var play2 := play - 0.5
	await _goto(play2)
	var res2: Dictionary = sr.call("start", play2 + 1.0)
	if bool(res2.get("ok", false)):
		var tr2 := Time.get_ticks_msec()
		while bool(sr.call("is_active")) and Time.get_ticks_msec() - tr2 < 120000:
			await _wait(0.25)
		var c2: Object = sr.get("cache")
		_chk("sim_prerender", bool(c2.call("covers", play2 + 0.2)) and not bool(c2.call("covers", play2 - 0.3)),
			"a render after a scrub back starts at the playhead")
	else:
		_info("the second render was refused (%s)" % str(res2.get("why", "?")))


# --- fire ------------------------------------------------------------------------------------------------------------

func _find_fire(pid: String) -> Node:
	var prop := PlacedPropRuntime.find_by_prop_id(_main, pid)
	var pools: Array = [_main, _loader]
	if prop != null:
		pools.append(prop)
	for root in pools:
		for ch in (root as Node).get_children():
			if ch is FireNode and str(ch.get("prop_id")) == pid:
				return ch
	if prop != null:
		for d in prop.find_children("*", "Node", true, false):
			if d is FireNode:
				return d
	return null


func _stage_fire() -> void:
	var player := _main.find_child("Player", true, false) as Node3D
	var px := player.global_position.x if player != null else 0.0
	var pz := player.global_position.z if player != null else 0.0
	var r: Dictionary = PlacedPropService.place_model_at_xz(_main, "ez_up", px - 10.0, pz + 8.0, {})
	var fid := str(r.get("prop_id", ""))
	if fid.is_empty():
		_info("no burnable prop could be placed")
		return
	await _frames(10)
	PlacedPropService.update_prop_record(_main, fid, {"fire_plan": {"preroll_h": 0.0, "climb_h": 0.4,
		"bonfire_h": 0.3, "ember_h": 0.2}}, false)
	var ignite := _now() + 0.2
	if not bool(_loader.call("schedule_prop_burn", fid, ignite)):
		_info("the burn could not be scheduled")
		_loader.call("delete_prop_by_id", fid)
		return
	_main.set("time_scale", SCALE_RUN)
	await _wait(6.0)    # past ignition + the whole climb
	_main.set("time_scale", SCALE_HOLD)
	var hours := [0.05, 0.2, 0.35, 0.5, 0.7, 0.95, -0.1]
	hours.sort_custom(func(a, b) -> bool: return hash("fire%s" % str(a)) < hash("fire%s" % str(b)))
	for off in hours:
		var h := ignite + float(off)
		await _goto(h)
		var burn: Variant = _rec(fid).get("burn")
		if not (burn is Dictionary) or not FireTimeline.is_record(burn):
			_chk("fire", false, "offset %+.2f h: the prop has no burn record" % float(off))
			continue
		var want := float(FireTimeline.state_at(burn as Dictionary, h)["progress"])
		var node := _find_fire(fid)
		var got := float(node.get("burn_progress")) if node != null else 0.0
		_chk("fire", absf(got - want) <= 0.05 or (node == null and want <= 0.001),
			"offset %+.2f h: runtime %.3f vs timeline %.3f%s" % [float(off), got, want, "" if node != null else " (no fire node)"])
	_loader.call("cancel_prop_burn", fid)
	_loader.call("delete_prop_by_id", fid)
