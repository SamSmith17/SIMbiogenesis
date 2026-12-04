extends RefCounted

## Site blueprints end to end (F-041 P15, sandbox):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/blueprint_check.gd -Label blueprint -Timeout 1800
##   tools\harness.ps1 -World berlin -RunScript res://tools/checks/blueprint_check.gd -Label blueprint_berlin -Timeout 1800
##   (also with -UserArgs @("--window-size=1280x720"))
##
## 1. Library → Blueprints → Closed Loop Ten (v12) → the picker, by REAL
##    clicks; UiAudit on the picker; "Beside the site", "The crew builds it",
##    Choose the spot. The ghost (P16): Ring by a REAL click, a REAL drag of
##    the ghost, R to turn it, UiAudit, Place here; the record keeps both, the
##    15 domes stand on one ring and wait in the build order.
## 2. The world's graph untouched, the blueprint's nodes prefixed bp1_ beside
##    it; every kit packed where it stands with its build part; the site's
##    build order takes them power first; the crew took some; the people's
##    spaces round the origin; the standing chores on the new camp's board;
##    the world's record of it.
## 3. Build it now by a REAL click: every kit stands, no build left on it.
## 4. A second add straight to "now": prefix bp2_, nothing packed.
## Restores nothing: run it on the sandbox only.

const PREFIX := "blueprint"
const LABEL := "Closed Loop Ten (v12)"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("%s %s: %s" % [PREFIX, "PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(tree: SceneTree, secs: float) -> void:
	await tree.create_timer(secs, true, false, true).timeout


func _shot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := main.get_viewport().get_texture().get_image()
	var dir := "user://screenshots/%s" % PREFIX
	DirAccess.make_dir_recursive_absolute(dir)
	img.save_png("%s/%s.png" % [dir, name])


func _picker(tree: SceneTree) -> ModalFrame:
	for n in tree.root.find_children("*", "ModalFrame", true, false):
		var m := n as ModalFrame
		if m != null and m.modal_name == "blueprint_picker" and m.is_open():
			return m
	return null


func _open_picker(main: Node, tree: SceneTree, vp: Viewport) -> ModalFrame:
	main.call("open_unified_library", "Blueprints")
	await _wait(tree, 0.6)
	var lib: Node = main.get("unified_library_ui")
	var card: Control = lib.call("card_for", LABEL) if lib != null else null
	if card == null:
		return null
	var verb := card.find_child("verb", true, false) as Button
	if verb == null:
		return null
	await HarnessInput.click(vp, HarnessInput.center_of(verb))
	await _wait(tree, 0.6)
	return _picker(tree)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	await _wait(tree, 3.0)
	var sgv: Node = ServiceLocator.graph()
	var loader: Node = main.find_child("TerrainLoader", true, false)
	if sgv == null or loader == null:
		_ok(false, "a graph view and a terrain loader")
		return {"ok": false}
	var model: GraphModel = sgv.get("model")
	var world_ids := {}
	for it: Dictionary in model.items:
		world_ids[str(it.get("id", ""))] = (it.get("specs", {}) as Dictionary).duplicate(true)
	var props_before := (loader.call("placed_prop_records") as Array).size()
	# An earlier run in this sandbox would have its own records.
	var file := str(loader.call("site_blueprints_path"))
	if FileAccess.file_exists(file):
		DirAccess.remove_absolute(file)

	# ---- 1. the picker, by REAL clicks ---------------------------------------
	var pk := await _open_picker(main, tree, vp)
	_ok(pk != null, "Library → Blueprints → %s opens the picker" % LABEL)
	if pk == null:
		return {"ok": false, "fails": _fails}
	var audit := UiAudit.run(vp)
	print("%s: ui audit — %s" % [PREFIX, UiAudit.summary_line(audit)])
	_ok(int(audit.get("errors", 0)) == 0, "the picker passes UiAudit")
	await _shot(main, "01_picker")
	var beside := pk.find_child("bp_where_beside", true, false) as Button
	var crew := pk.find_child("bp_mode_crew", true, false) as Button
	var add := pk.find_child("bp_add", true, false) as Button
	_ok(beside != null and crew != null and add != null, "the picker's buttons")
	if add == null:
		return {"ok": false, "fails": _fails}
	await HarnessInput.click(vp, HarnessInput.center_of(beside))
	await HarnessInput.click(vp, HarnessInput.center_of(crew))
	_ok(beside.button_pressed and crew.button_pressed, "Beside the site and The crew builds it are chosen")
	await HarnessInput.click(vp, HarnessInput.center_of(add))
	await _wait(tree, 1.0)

	# ---- 1b. the ghost (P16): Ring, a REAL drag, R to turn, Place here --------
	var ghost: Node = main.get_node_or_null("BlueprintGhost")
	_ok(ghost != null, "Choose the spot opens the ghost")
	if ghost == null:
		return {"ok": false, "fails": _fails}
	var gpanel := tree.root.find_child("blueprint_ghost_panel", true, false) as Control
	var ring_btn := gpanel.find_child("bp_layout_radial", true, false) as Button if gpanel != null else null
	var place_btn := gpanel.find_child("bp_ghost_place", true, false) as Button if gpanel != null else null
	_ok(ring_btn != null and place_btn != null, "the ghost's panel has Ring and Place here")
	if place_btn == null:
		return {"ok": false, "fails": _fails}
	await HarnessInput.click(vp, HarnessInput.center_of(ring_btn))
	await _wait(tree, 0.4)
	var gs: Dictionary = ghost.call("state")
	_ok(str((gs["layout"] as Dictionary)["kind"]) == BlueprintLayout.KIND_RADIAL, "a REAL click on Ring lays the greenhouses on a ring")
	var gaudit := UiAudit.run(vp)
	print("%s: ghost ui audit — %s" % [PREFIX, UiAudit.summary_line(gaudit)])
	for fd in (gaudit.get("findings", []) as Array):
		if str((fd as Dictionary).get("severity", "")) == "error":
			print("%s:   %s" % [PREFIX, str(fd)])
	_ok(int(gaudit.get("errors", 0)) == 0, "the ghost passes UiAudit")
	await _shot(main, "01b_ghost_ring")
	var o0: Vector2 = gs["origin"]
	var a: Vector2 = ghost.call("origin_screen")
	var b2 := a + Vector2(140, 60)
	var t_drag := Time.get_ticks_msec()
	await HarnessInput.drag(vp, a, b2, 16)
	var drag_ms := Time.get_ticks_msec() - t_drag
	await _wait(tree, 0.3)
	gs = ghost.call("state")
	var o1: Vector2 = gs["origin"]
	var screen_now: Vector2 = ghost.call("origin_screen")
	_ok(o1.distance_to(o0) > 5.0 and screen_now.distance_to(b2) < 12.0,
		"a REAL drag moves the ghost with the pointer (%.1f m, %.0f px off)" % [o1.distance_to(o0), screen_now.distance_to(b2)])
	print("%s: ghost drag of 16 steps took %d ms" % [PREFIX, drag_ms])
	await HarnessInput.key(vp, KEY_R)
	await _wait(tree, 0.3)
	gs = ghost.call("state")
	_ok(absf(float(gs["turn_deg"]) - 15.0) < 0.01, "R turns it 15° (%.1f)" % float(gs["turn_deg"]))
	print("%s: ghost blocked shapes %d of %d" % [PREFIX, int(gs["blocked"]), int(gs["shapes"])])
	await _shot(main, "01c_ghost_moved_turned")
	var t0 := Time.get_ticks_msec()
	await HarnessInput.click(vp, HarnessInput.center_of(place_btn))
	var recs: Array = []
	for i in 2400:
		await tree.process_frame
		recs = SiteBlueprint.load_records(file)
		if not recs.is_empty():
			break
	print("%s: add took %.1f s" % [PREFIX, float(Time.get_ticks_msec() - t0) / 1000.0])
	_ok(recs.size() == 1, "the world lists one blueprint")
	var add_s := float(Time.get_ticks_msec() - t0) / 1000.0
	_ok(add_s < 120.0, "the add takes under two minutes on this site (%.1f s)" % add_s)
	if recs.is_empty():
		return {"ok": false, "fails": _fails}
	await _wait(tree, 1.0)
	var rec: Dictionary = recs[0]
	_ok(str(rec["prefix"]) == "bp1_" and str(rec["mode"]) == SiteBlueprint.MODE_CREW, "prefix bp1_, crew")
	_ok(str((rec["layout"] as Dictionary).get("kind", "")) == BlueprintLayout.KIND_RADIAL and absf(float(rec["yaw"]) - 15.0) < 0.01,
		"the record keeps the ring and the turn")
	var ro: Array = rec["origin"]
	_ok(Vector2(float(ro[0]), float(ro[1])).distance_to(o1) < 0.01, "it was added where the ghost was dragged")
	# The greenhouses on one ring round the origin, one per bed, none overlapping,
	# and waiting in the build order rather than all started at once.
	var domes: Array = []
	for pid0 in (rec["prop_ids"] as Array):
		var pr0 := PlacedPropService.get_prop_record(main, str(pid0))
		if not str(pr0.get("greenhouse_for", "")).is_empty():
			domes.append(pr0)
	var ring_r: Array = []
	var dome_pts: Array = []
	var dome_building := 0
	for pr1 in domes:
		var dp := Vector2(float((pr1 as Dictionary).get("x", 0.0)), float((pr1 as Dictionary).get("z", 0.0)))
		ring_r.append(dp.distance_to(o1))
		dome_pts.append({"pos": dp})
		var bsd: Variant = (pr1 as Dictionary).get("build_state")
		if bsd is Dictionary and not (bsd as Dictionary).is_empty():
			dome_building += 1
	var rmin := 1e9
	var rmax := 0.0
	for rv in ring_r:
		rmin = minf(rmin, float(rv))
		rmax = maxf(rmax, float(rv))
	_ok(domes.size() == 15, "a dome over each of the 15 beds (%d)" % domes.size())
	_ok(not ring_r.is_empty() and rmax - rmin < 31.0, "the domes stand on one ring (%.1f to %.1f m out)" % [rmin, rmax])
	_ok(BlueprintLayout.overlaps(dome_pts, 2.0 * BlueprintLayout.DOME_REACH_M - 0.5) == 0, "no two domes overlap")
	_ok(dome_building <= 3, "the domes go up a few at a time as the crew frees up (%d under way)" % dome_building)

	# ---- 2. what it added ----------------------------------------------------
	var untouched := true
	for iid in world_ids:
		var it := model.get_item(str(iid))
		if it.is_empty():
			untouched = false
			print("%s: world item %s is gone" % [PREFIX, iid])
	_ok(untouched, "every item the world had is still there (%d)" % world_ids.size())
	var mine := 0
	for it: Dictionary in model.items:
		if str(it.get("id", "")).begins_with("bp1_"):
			mine += 1
	_ok(mine > 30, "the blueprint's nodes are on the graph, prefixed (%d)" % mine)
	var pids: Array = rec["prop_ids"]
	_ok(pids.size() >= 40, "its kits are placed (%d)" % pids.size())
	var packed_or_building := 0
	var has_cat := 0
	for pid in pids:
		var pr := PlacedPropService.get_prop_record(main, str(pid))
		var bs: Variant = pr.get("build_state")
		if bool(pr.get("packed", false)) or (bs is Dictionary and not (bs as Dictionary).is_empty()):
			packed_or_building += 1
		if SiteBuildQueue.CATEGORIES.has(str(pr.get("build_category", ""))):
			has_cat += 1
	_ok(packed_or_building == pids.size(), "every kit is packed or under construction (%d of %d)" % [packed_or_building, pids.size()])
	_ok(has_cat == pids.size(), "every kit carries its build part")
	var sd: Object = sgv.call("site_deploy")
	var order: Array = SiteDeploySchedule.build_order(sd.get("_rec"))
	var ranks: Array = []
	for id in order:
		if pids.has(str(id)):
			var pr2 := PlacedPropService.get_prop_record(main, str(id))
			ranks.append(SiteBuildQueue.CATEGORIES.find(str(pr2.get("build_category", "other"))))
	var sorted := ranks.duplicate()
	sorted.sort()
	_ok(ranks.size() == pids.size(), "every kit is in the site's build order (%d)" % ranks.size())
	_ok(ranks == sorted and not ranks.is_empty() and int(ranks[0]) == 0, "the build order takes power first (%s)" % str(ranks.slice(0, 8)))
	var working := 0
	for pid in pids:
		var bs2: Variant = PlacedPropService.get_prop_record(main, str(pid)).get("build_state")
		if bs2 is Dictionary and not (bs2 as Dictionary).is_empty():
			working += 1
	var view: Array = sd.call("queue_view") if sd.has_method("queue_view") else []
	_ok(working > 0 or not view.is_empty(), "the crew has the kits (%d under way, %d waiting)" % [working, view.size()])
	var reg: Object = loader.get("npc_spaces")
	var o: Array = rec["origin"]
	var origin := Vector2(float(o[0]), float(o[1]))
	var near_sleep := false
	if reg != null:
		for s in (reg.get("spaces") as Array):
			var sd2: Dictionary = s
			if str(sd2.get("space_type", "")) == "sleep" and (sd2.get("target", {}) as Dictionary).get("poly") is Array:
				var poly: Array = (sd2["target"] as Dictionary)["poly"]
				var c := Vector2(float((poly[0] as Array)[0]), float((poly[0] as Array)[1]))
				if c.distance_to(origin) < 40.0:
					near_sleep = true
	_ok(near_sleep, "the people's sleep area is round the blueprint's origin")
	var bridge: Object = sgv.call("npc_population_bridge")
	var board: Object = bridge.call("chore_board_for", "bp1_hab") if bridge != null else null
	var tend := false
	if board != null:
		for ch in (board.get("chores") as Array):
			if str((ch as Dictionary).get("label", "")).begins_with("Tend greenhouse"):
				tend = true
	if not tend and bridge != null:
		print("%s: no board for bp1_hab — away %s, tier %s, roster %d" % [PREFIX,
			str(bridge.call("is_away", "bp1_hab")) if bridge.has_method("is_away") else "?",
			str((bridge.get("_tiers") as Dictionary).get("bp1_hab", "none")),
			int(bridge.call("roster_size_for", "bp1_hab"))])
	_ok(tend, "the standing chores are on the new camp's board")
	_ok((loader.call("placed_prop_records") as Array).size() >= props_before + pids.size(), "the world's own props are all still placed")
	# A look from above the origin.
	var cam := Camera3D.new()
	main.add_child(cam)
	var gy := TerrainSurfaceQuery.ground_height_at(main, origin.x, origin.y)
	cam.global_position = Vector3(origin.x, gy + 70.0, origin.y + 80.0)
	cam.look_at(Vector3(origin.x, gy, origin.y), Vector3.UP)
	main.call("push_camera_claim", "blueprint_check", {"camera_id": cam.get_instance_id()})
	await _wait(tree, 1.2)
	await _shot(main, "02_kits_queued")

	# ---- 3. Build it now, by a REAL click -------------------------------------
	pk = await _open_picker(main, tree, vp)
	var fin := pk.find_child("bp_finish_bp1", true, false) as Button if pk != null else null
	_ok(fin != null, "the picker lists the blueprint with Build it now")
	if fin != null:
		await HarnessInput.click(vp, HarnessInput.center_of(fin))
		await _wait(tree, 2.0)
		var standing := 0
		for pid in pids:
			var pr3 := PlacedPropService.get_prop_record(main, str(pid))
			var bs3: Variant = pr3.get("build_state")
			if not pr3.is_empty() and not bool(pr3.get("packed", false)) and not (bs3 is Dictionary and not (bs3 as Dictionary).is_empty()):
				standing += 1
		_ok(standing == pids.size(), "Build it now: every kit stands (%d of %d)" % [standing, pids.size()])
		_ok(str((SiteBlueprint.load_records(file)[0] as Dictionary)["mode"]) == SiteBlueprint.MODE_INSTANT, "the record says it stands")
		pk.close()
	await _wait(tree, 1.5)
	await _shot(main, "03_built")

	# ---- 4. a second add, straight up -----------------------------------------
	var ap := SiteBlueprintApplier.new()
	ap.setup(main, "blueprint_part")
	var res: Dictionary = await ap.add_blueprint("closed_loop_v12", origin + Vector2(0, 260), SiteBlueprint.MODE_INSTANT)
	_ok(bool(res.get("ok", false)), "a second add (%s)" % str(res.get("error", "")))
	print("%s: second add timings %s" % [PREFIX, str(res.get("timings", {}))])
	var r2: Dictionary = res.get("record", {})
	_ok(str(r2.get("prefix", "")) == "bp2_", "the second gets bp2_")
	var any_packed := false
	for pid in (r2.get("prop_ids", []) as Array):
		if bool(PlacedPropService.get_prop_record(main, str(pid)).get("packed", false)):
			any_packed = true
	_ok(not any_packed and int(res.get("queued", -1)) == 0, "instant: nothing packed, nothing queued")
	main.call("pop_camera_claim", "blueprint_check")
	cam.queue_free()
	for n in (res.get("notes", []) as Array):
		print("%s: note: %s" % [PREFIX, str(n)])
	print("%s: %s" % [PREFIX, "ALL PASS" if _fails.is_empty() else "%d FAILED" % _fails.size()])
	return {"ok": _fails.is_empty(), "fails": _fails}
