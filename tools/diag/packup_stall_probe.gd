extends RefCounted
## Why a whole-site pack-up stalls (F-041 P0). RunScript, sandbox only:
##   tools\harness.ps1 -World walton -RunScript res://tools/diag/packup_stall_probe.gd -Label packup_stall -Timeout 900
## Opens festival mode at PSP_PEOPLE people (default 10, the scrub audit's
## setting), fires a PACKUP, runs the clock at 0.2 sim-h/s and every 20 real
## seconds prints the run's pending count and, per active project, its camp's
## roster, progress, and each open chore's quorum vs the workers on it.
## Nothing is persisted.

const SCALE_RUN := 0.2
const RUN_S := 240.0

var _main: Node
var _tree: SceneTree
var _bridge = null


func _wait(secs: float) -> void:
	await _tree.create_timer(secs, true, false, true).timeout


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var sgv := ServiceLocator.graph()
	if loader == null or sgv == null:
		print("packupstall: no loader / graph view")
		return {"ok": false}
	var t0 := Time.get_ticks_msec()
	while not bool(loader.get("load_completed")) and Time.get_ticks_msec() - t0 < 600000:
		await _wait(1.0)
	var people := int(OS.get_environment("PSP_PEOPLE")) if not OS.get_environment("PSP_PEOPLE").is_empty() else 10
	PopTestPrefs.set_festival_target_people(people)
	main.call("open_festival_mode")
	for _i in 900:
		await _tree.process_frame
		if bool(main.call("festival_mode_active")):
			break
	await _wait(2.0)
	if main.has_method("close_settlement_view"):
		main.call("close_settlement_view")
	var sd: SiteDeployDirector = sgv.call("site_deploy")
	var bridge = sgv.call("npc_population_bridge")
	sd.clear()
	# PSP_MODE=deploy1: one packed shiftpod beside the player, deployed (the
	# packup_stuck_repro "plain" case); default: pack up the whole site.
	var action := SiteDeploySchedule.ACTION_PACKUP
	if OS.get_environment("PSP_MODE") == "deploy1":
		action = SiteDeploySchedule.ACTION_DEPLOY
		main.set("time_scale", 0.0001)
		main.call("set_absolute_hours", floor(float(main.call("get_absolute_hours")) / 24.0) * 24.0 + 11.0)
		var player := main.find_child("Player", true, false) as Node3D
		var at := Vector2(player.global_position.x + 13.0, player.global_position.z + 6.0) if player != null else Vector2.ZERO
		var r: Dictionary = PlacedPropService.place_model_at_xz(main, "shiftpod", at.x, at.y, {"packed": true, "yaw": 20.0})
		print("packupstall: pod %s at %s" % [str(r.get("prop_id", "")), str(at)])
		await _wait(2.0)
	_bridge = bridge
	var ev: String = sd.add_event(action, float(main.call("get_absolute_hours")) + 0.05)
	main.set("time_scale", SCALE_RUN)
	var crews: Array = bridge.call("crew_summary")
	var hist := {}
	for c in crews:
		var r := int((c as Dictionary).get("roster", 0))
		hist[r] = int(hist.get(r, 0)) + 1
	print("packupstall: target %d people, %d camps, roster histogram %s" % [people, crews.size(), str(hist)])
	var t := 0.0
	while t < RUN_S:
		await _wait(20.0)
		t += 20.0
		_dump(sd, bridge, ev, t)
	main.set("time_scale", 0.0001)
	print("packupstall: done")
	return {"ok": true}


func _dump(sd: SiteDeployDirector, bridge, ev: String, t: float) -> void:
	var info := SiteDeploySchedule.fired_info(sd.record(), ev)
	print("packupstall @%.0fs: %s · pending %d · projects %d" % [t, str(sd.status().get("line", "")),
		(info.get("pending", []) as Array).size(), (info.get("projects", []) as Array).size()])
	var rosters := {}
	for c in bridge.call("crew_summary"):
		rosters[str((c as Dictionary).get("iid", ""))] = int((c as Dictionary).get("roster", 0))
	for p in info.get("projects", []):
		var pd := p as Dictionary
		var iid := str(pd.get("iid", ""))
		var store = bridge.call("project_store_for", iid)
		var rec: Dictionary = store.find(str(pd.get("pid", ""))) if store != null else {}
		var state := str(rec.get("state", "cancelled"))
		if state == "done":
			continue
		var board = bridge.call("chore_board_for", iid)
		var open := PackedStringArray()
		for task in rec.get("tasks", []):
			var td := task as Dictionary
			if str(td.get("status", "")) in ["done", "skipped"]:
				continue
			var ch: Dictionary = board.find(str(td.get("chore_id", ""))) if board != null else {}
			open.append("%s q%d/%d w%d %.1f/%.1fh%s" % [str(td.get("label", "?")).left(24),
				int(ch.get("min_workers", 0)), int(ch.get("max_workers", 0)),
				(ch.get("workers", []) as Array).size(), float(ch.get("progress_h", 0.0)),
				float(ch.get("chore_hours", 0.0)), " HELD" if bool(ch.get("held", false)) else ""])
			if open.size() >= 3:
				break
		print("  %s [%s] camp %s roster %d: %s" % [str((pd.get("item", {}) as Dictionary).get("label", "?")).left(28),
			state, iid.right(6), int(rosters.get(iid, -1)), " | ".join(open)])
		if (info.get("projects", []) as Array).size() <= 3 or t >= 200.0:
			print("    crew: %s" % _crew_line(iid))


## What a camp's people are doing (full tier): "state/activity xN, …", away,
## all hands, tier.
func _crew_line(iid: String) -> String:
	var engines: Variant = _bridge.get("_engines")
	var parked: Variant = _bridge.get("_parked")
	var tiers: Variant = _bridge.get("_tiers")
	var eng: Variant = (engines as Dictionary).get(iid) if engines is Dictionary else null
	var counts := {}
	if eng != null:
		for a in eng.get("agents"):
			var k := "%s/%s" % [str(a.get("state")), str(a.get("activity"))]
			counts[k] = int(counts.get(k, 0)) + 1
	return "%s, all_hands %s, away %s, tier %s, in _engines %s, in _parked %s" % [str(counts),
		str(_bridge.call("is_all_hands", iid)),
		str(_bridge.call("is_away", iid)) if _bridge.has_method("is_away") else "?",
		str((tiers as Dictionary).get(iid, "?")) if tiers is Dictionary else "?",
		str(eng != null), str(parked is Dictionary and (parked as Dictionary).has(iid))]
