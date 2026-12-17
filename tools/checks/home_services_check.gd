extends RefCounted

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")

## The Home designer's Services mode on a REAL world with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/home_services_check.gd -Label home_services -Timeout 1500
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
## A 10 x 8 m house of four rooms on a crawl space is placed and opened in the
## designer. The Services tool and its palette are CLICKED:
##   1. three outlets, a light, a switch and a panel go on the walls, the Circuit
##      tool makes a breaker and the runs, and the runs lie in the zones;
##   2. 4 kW on the circuit trips it (the faceplate's Reset works);
##   3. a tap, the water entry, a floor drain and the stack: the drain falls
##      2.08 % or more and ProcessChecks says nothing about it;
##   4. two vents and a duct: the rule-of-thumb label shows;
##   5. the house is moved and turned: the runs follow, their local corners the same;
##   6. in first person the runs are hidden by the walls (a pixel test) and the
##      x-ray hook shows them;
##   7. UiAudit at the size the run uses.
## Removes what it placed.

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("homeservices %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(vp: Viewport, name: String) -> void:
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _rect(w: float, d: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])


func _house() -> Dictionary:
	var doc := HouseDoc.from_footprint(_rect(10.0, 8.0), 1)
	var plan := HouseDoc.storey(doc, 0)
	HousePlan.add_wall(plan, Vector2(0, -3.9), Vector2(0, 3.9), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(0, 0), Vector2(4.9, 0), {"t": 0.12})
	HousePlan.add_wall(plan, Vector2(-4.9, 0), Vector2(0, 0), {"t": 0.12})
	HousePlan.tag_room(plan, Vector2(-2.5, 2.0), "Living", "living")
	HousePlan.tag_room(plan, Vector2(-2.5, -2.0), "Office", "office")
	HousePlan.tag_room(plan, Vector2(2.5, -2.0), "Kitchen", "kitchen")
	HousePlan.tag_room(plan, Vector2(2.5, 2.0), "Bedroom", "bedroom")
	return HouseDoc.normalize(doc)


func _pt(ui: HomeDesignerModal, p: Vector2) -> Vector2:
	var cv := ui.canvas()
	return cv.get_global_transform() * cv.to_screen(p)


func _click_btn(tree: SceneTree, vp: Viewport, b: Button) -> void:
	var p := b.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(b)
		p = p.get_parent()
	await _frames(tree, 3)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _frames(tree, 8)


func _click_tool(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, id: String) -> void:
	var shell := ui.shell()
	var folded := shell.is_folded()
	if folded:
		shell.show_left_popup()
		await _frames(tree, 6)
	await HarnessInput.click(vp, HarnessInput.center_of(ui.tool_button(id)))
	if folded:
		shell.hide_left_popup()
	await _frames(tree, 8)


func _pal(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String) -> bool:
	var b := ui.find_child(name, true, false) as Button
	if b == null:
		print("homeservices debug: no button %s" % name)
		return false
	await _click_btn(tree, vp, b)
	return true


## F-057 Phase 8: a fixture card is DRAGGED from the palette onto the plan at `p` (no armed pick).
func _put(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, name: String, p: Vector2) -> void:
	var pb := ui.find_child(name, true, false) as Button
	if pb == null:
		print("homeservices debug: no card %s" % name)
		return
	var q := pb.get_parent()
	while q != null:
		if q is ScrollContainer:
			(q as ScrollContainer).ensure_control_visible(pb)
		q = q.get_parent()
	await _frames(tree, 3)
	var a := HarnessInput.center_of(pb)
	var to := _pt(ui, p)
	await HarnessInput.mouse_move(vp, a)
	await HarnessInput.mouse_press(vp, a, true)
	for i in range(1, 15):
		await HarnessInput.mouse_move(vp, a.lerp(to, float(i) / 14.0), false, false, true)
	await _frames(tree, 3)
	HarnessInput._push_motion(vp, to, false, false, true)
	await HarnessInput.mouse_press(vp, to, false)
	await _frames(tree, 10)


func _fid_at(ui: HomeDesignerModal, p: Vector2) -> String:
	return HouseFixtures.pick(ui.doc(), ui.canvas().si, p, 0.5)


func _click_fx(ui: HomeDesignerModal, tree: SceneTree, vp: Viewport, p: Vector2) -> void:
	await HarnessInput.click(vp, _pt(ui, p))
	await _frames(tree, 8)


func _runs_of(model: GraphModel, pid: String) -> Array:
	return HouseServices.connections_of(model, pid)


func _magenta(img: Image) -> int:
	var n := 0
	for j in range(0, img.get_height(), 2):
		for i in range(0, img.get_width(), 2):
			var c := img.get_pixel(i, j)
			# Pure magenta comes out near (0.78, 0, 0.75) after tone mapping.
			if c.r > 0.6 and c.b > 0.6 and c.g < 0.2:
				n += 1
	return n


func _mean_diff(a: Image, b: Image) -> float:
	var x := a.duplicate() as Image
	var y := b.duplicate() as Image
	x.resize(160, 90)
	y.resize(160, 90)
	var s := 0.0
	for j in 90:
		for i in 160:
			var c1 := x.get_pixel(i, j)
			var c2 := y.get_pixel(i, j)
			s += absf(c1.r - c2.r) + absf(c1.g - c2.g) + absf(c1.b - c2.b)
	return s / (160.0 * 90.0 * 3.0)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	main.set("time_scale", 0.0)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var player := main.get_node_or_null("Player") as CharacterBody3D
	_ok(loader != null and player != null, "a TerrainLoader world with a player")
	if loader == null or player == null:
		return {"ok": false, "fails": _fails}
	if main.has_method("settlement_view_open") and bool(main.call("settlement_view_open")):
		(main.get("settlement_view") as Node).call("close")
		await _frames(tree, 20)
	var mgr := main.get_node_or_null("ConduitManager") as ConduitManager
	var model := HouseServices.model_of(main)
	_ok(mgr != null and model != null, "a conduit manager and a graph model")
	if mgr == null or model == null:
		return {"ok": false, "fails": _fails}

	# --- The house, on a crawl space, opened in the designer.
	var p0 := player.global_position
	var at := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z))
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), _house())
	spec["foundation"] = "stem"
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, at.x, at.y, 0.0)
	_ok(not pid.is_empty(), "a house with a plan placed")
	await _frames(tree, 20)
	var err := DesignerRegistry.open("building", tree, {"prop_id": pid})
	await _frames(tree, 25)
	var layer := main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui := layer.get_node_or_null("HomeDesignerModal") as HomeDesignerModal if layer != null else null
	_ok(err == "" and ui != null and ui.is_open(), "the registry opens the home designer on it (%s)" % err)
	if ui == null or not ui.is_open():
		return {"ok": false, "fails": _fails}
	var cv := ui.canvas()
	cv.fit()
	await _frames(tree, 6)
	await _click_tool(ui, tree, vp, "services")
	_ok(cv.tool == "services", "the Services tool is armed by a click")
	for n: String in ["svc_outlet", "svc_light", "svc_panel", "svc_tap", "svc_drain", "svc_stack", "svc_vent", "svc_circuit", "svc_run_drain", "svc_run_duct"]:
		_ok(ui.find_child(n, true, false) != null, "the palette has %s" % n)
	var audit := UiAudit.run(vp)
	print("homeservices: ui audit (palette) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "7. the Services palette has no UI audit errors")

	# --- 1. Outlets, a light, a switch and a panel; a circuit.
	var o1 := Vector2(-4.7, 2.0)
	var o2 := Vector2(-4.7, 3.0)
	var o3 := Vector2(-2.5, 3.7)
	var lt := Vector2(-2.5, 1.2)
	var sw := Vector2(-0.2, 2.6)
	var pn := Vector2(4.7, -2.0)
	await _put(ui, tree, vp, "svc_panel", pn)
	for p: Vector2 in [o1, o2, o3]:
		await _put(ui, tree, vp, "svc_outlet", p)
	await _put(ui, tree, vp, "svc_light", lt)
	await _put(ui, tree, vp, "svc_switch", sw)
	var f_panel := _fid_at(ui, pn)
	var f_o1 := _fid_at(ui, o1)
	var f_o2 := _fid_at(ui, o2)
	var f_o3 := _fid_at(ui, o3)
	var f_lt := _fid_at(ui, lt)
	var f_sw := _fid_at(ui, sw)
	_ok(f_panel != "" and f_o1 != "" and f_o2 != "" and f_o3 != "" and f_lt != "" and f_sw != "",
		"three outlets, a light, a switch and a panel stand in the plan")
	await _pal(ui, tree, vp, "svc_circuit")
	for p: Vector2 in [pn, o1, o2, o3, sw, lt]:
		await _click_fx(ui, tree, vp, p)
	await _pal(ui, tree, vp, "svc_circuit_make")
	await _frames(tree, 40)
	var idx := HouseServices.index(model, pid)
	_ok((idx["fixtures"] as Dictionary).size() == 6, "every fixture is a graph item (%d)" % (idx["fixtures"] as Dictionary).size())
	_ok((idx["circuits"] as Dictionary).size() == 1, "the circuit has its breaker")
	var cid := str((idx["circuits"] as Dictionary).keys()[0]) if not (idx["circuits"] as Dictionary).is_empty() else ""
	var brk := str((idx["circuits"] as Dictionary).get(cid, ""))
	var bitem := model.get_item(brk)
	_ok(str(bitem.get("type", "")) == "acbreaker" and float((bitem.get("specs", {}) as Dictionary).get("rating_a", 0.0)) == 15.0, "an in-line 15 A breaker")
	var grp := HouseServices.group_of(model, pid)
	_ok(not grp.is_empty() and str(bitem.get("scope_id", "")) == HouseServices.scope_of(pid), "inside one graph group for the house")
	var runs: Array = []
	for c: Dictionary in _runs_of(model, pid):
		if bool(c.get("visible_3d", false)):
			runs.append(c)
	_ok(runs.size() >= 5, "the circuit's wires are drawn as runs (%d)" % runs.size())
	var ctx := mgr.house_ctx(pid)
	_ok(not ctx.is_empty() and not (ctx["zones"] as Array).is_empty(), "the manager has the house's zones")
	var worst := 1.0
	var in_zone_n := 0
	for c: Dictionary in runs:
		var info := mgr.run_info(str(c["id"]))
		if not info.has("house_local"):
			continue
		in_zone_n += 1
		worst = minf(worst, HouseZones.share_inside(info["house_local"], ctx["zones"], 0.06))
	_ok(in_zone_n == runs.size() and worst >= 0.85, "every run lies in the zones (worst %.2f inside, %d of %d solved)" % [worst, in_zone_n, runs.size()])
	var seat_ok := 0
	for c: Dictionary in runs:
		var info := mgr.run_info(str(c["id"]))
		if info.has("corners") and (info["corners"] as PackedVector3Array).size() >= 2:
			seat_ok += 1
	_ok(seat_ok == runs.size(), "each run has corners from faceplate to faceplate")
	await _shot(vp, "01_services_plan")

	# --- 2. 4 kW on the circuit: the breaker trips; Reset works.
	var ctrl_id := ""
	for it_v: Variant in model.items:
		var it: Dictionary = it_v
		if str(it.get("type", "")) == "controller" and str(it.get("scope_id", "root")) == "root":
			ctrl_id = str(it["id"])
			break
	var ac_ok := PlacedLightPower.ac_available(main)
	if ctrl_id != "" and not grp.is_empty():
		model.add_connection({"polarity": "ac", "scope_id": "root", "source_item_id": ctrl_id, "source_handle_id": "acOutput",
			"target_item_id": str(grp["id"]), "target_handle_id": "ac_in"})
	_ok(ctrl_id != "", "the site has a controller to feed the house (%s)" % ctrl_id)
	await _pal(ui, tree, vp, "svc_circuit")
	ui.canvas().set_svc_pick("")
	await _click_fx(ui, tree, vp, o1)
	_ok(ui.canvas().svc_sel == f_o1, "a click on an outlet selects it")
	var tl := ui.find_child("svc_test_load", true, false) as Button
	_ok(tl != null, "its card has a test-load button")
	if tl != null:
		await _click_btn(tree, vp, tl)
	await _frames(tree, 90)
	var bs: Dictionary = model.get_item(brk).get("specs", {})
	var oitem := model.get_item(str((HouseServices.index(model, pid)["fixtures"] as Dictionary).get(f_o1, "")))
	print("homeservices: outlet specs %s" % str(oitem.get("specs", {})))
	for c_dbg: Dictionary in model.connections:
		if str(c_dbg.get("target_item_id", "")) == str(oitem.get("id", "")) or str(c_dbg.get("source_item_id", "")) == brk:
			print("homeservices: conn %s -> %s (%s)" % [str(c_dbg.get("source_item_id", "")), str(c_dbg.get("target_item_id", "")), str(c_dbg.get("polarity", ""))])
	var ixd: Dictionary = GraphAcLoad.delivered_index(model, tree)
	for c_dbg2: Dictionary in model.connections:
		if str(c_dbg2.get("source_item_id", "")) == brk:
			print("homeservices: delivered %s -> %s = %.1f W" % [str(c_dbg2.get("source_item_id", "")), str(c_dbg2.get("target_item_id", "")), GraphAcLoad.delivered_watts_indexed(model, ixd, c_dbg2)])
			print("homeservices: target %s" % str(model.get_item(str(c_dbg2.get("target_item_id", "")))))
	print("homeservices: breaker specs %s time_scale %s" % [str(model.get_item(brk).get("specs", {})), str(main.get("time_scale"))])
	print("homeservices: breaker reads %s (AC %s)" % [BreakerTrip.state_words(bs), "up" if ac_ok else "DOWN"])
	if ac_ok and ctrl_id != "":
		_ok(bool(bs.get("tripped", false)) and not BreakerTrip.is_closed(bs), "2. 4 kW on the 15 A circuit trips the breaker (%s)" % BreakerTrip.state_words(bs))
		HouseServices.set_test_load(main, pid, f_o1, 0.0)
		await _click_fx(ui, tree, vp, f_panel_point(ui, f_panel))
		var rs := ui.find_child("svc_reset_%s" % cid.replace(".", "_"), true, false) as Button
		_ok(rs != null and not rs.disabled, "the panel's card offers Reset")
		if rs != null and not rs.disabled:
			await _click_btn(tree, vp, rs)
			await _frames(tree, 40)
		bs = model.get_item(brk).get("specs", {})
		_ok(BreakerTrip.is_closed(bs) and not bool(bs.get("tripped", false)), "Reset closes it again (%s)" % BreakerTrip.state_words(bs))
	else:
		print("homeservices: site AC is down: the trip checks are skipped")

	# --- 3. A tap, the water entry, a drain and the stack.
	var en := Vector2(-4.7, -3.2)
	var tp := Vector2(-4.7, -1.2)
	var dr := Vector2(-3.0, -2.2)
	var sk := Vector2(-0.2, -3.2)
	await _put(ui, tree, vp, "svc_entry", en)
	await _put(ui, tree, vp, "svc_tap", tp)
	await _put(ui, tree, vp, "svc_drain", dr)
	await _put(ui, tree, vp, "svc_stack", sk)
	var f_en := _fid_at(ui, en)
	var f_tp := _fid_at(ui, tp)
	var f_dr := _fid_at(ui, dr)
	var f_sk := _fid_at(ui, sk)
	_ok(f_en != "" and f_tp != "" and f_dr != "" and f_sk != "", "an entry, a tap, a drain and a stack stand in the plan")
	await _pal(ui, tree, vp, "svc_run_water")
	await _click_fx(ui, tree, vp, en)
	await _click_fx(ui, tree, vp, tp)
	await _pal(ui, tree, vp, "svc_run_drain")
	await _click_fx(ui, tree, vp, dr)
	await _click_fx(ui, tree, vp, sk)
	await _frames(tree, 60)
	idx = HouseServices.index(model, pid)
	var drain_conn: Dictionary = {}
	var water_conn: Dictionary = {}
	for c: Dictionary in HouseServices.runs_of(model, pid):
		if str(c.get("house_service", "")) == "drain":
			drain_conn = c
		if str(c.get("house_service", "")) == "water":
			water_conn = c
	_ok(not water_conn.is_empty() and str(water_conn.get("conduit_type", "")) == "pex_blue", "the entry-to-tap run is a PEX pipe")
	_ok(not drain_conn.is_empty() and str(drain_conn.get("conduit_type", "")) == "abs_dwv", "the drain-to-stack run is ABS DWV")
	if not drain_conn.is_empty():
		var di := mgr.run_info(str(drain_conn["id"]))
		var loc: PackedVector3Array = di.get("house_local", PackedVector3Array())
		var legs_ok := loc.size() >= 2
		var worst_fall := INF
		for i in range(1, loc.size()):
			var lh := Vector2(loc[i].x - loc[i - 1].x, loc[i].z - loc[i - 1].z).length()
			if lh > 0.05:
				worst_fall = minf(worst_fall, (loc[i - 1].y - loc[i].y) / lh)
		legs_ok = legs_ok and worst_fall >= HouseZones.DRAIN_SLOPE - 1e-4
		_ok(legs_ok, "3. the drain falls at least 2.08 %% on every leg (worst %.2f %%)" % (worst_fall * 100.0))
		var conn := model.get_connection(str(drain_conn["id"]))
		var slope := (float(conn.get("invert_in_m", 0.0)) - float(conn.get("invert_out_m", 0.0))) / maxf(float(conn.get("route_length_m", 1.0)), 0.01)
		_ok(slope >= ProcessChecks.DRAIN_SLOPE_MIN, "and over its whole length (%.2f %%)" % (slope * 100.0))
		var bad := false
		for ch: Dictionary in ProcessChecks.run(model.items, model.connections):
			if (ch.get("ids", []) as Array).has(str(drain_conn["id"])):
				bad = true
				print("homeservices: check on the drain: %s" % str(ch["text"]))
		_ok(not bad, "ProcessChecks has no warning about the drain")
	await _shot(vp, "02_drain")

	# --- 4. A duct between two vents.
	var v1 := Vector2(-2.5, 2.8)
	var v2 := Vector2(-1.2, 2.8)
	await _put(ui, tree, vp, "svc_vent", v1)
	await _put(ui, tree, vp, "svc_vent", v2)
	var f_v1 := _fid_at(ui, v1)
	var f_v2 := _fid_at(ui, v2)
	await _pal(ui, tree, vp, "svc_run_duct")
	await _click_fx(ui, tree, vp, v1)
	await _click_fx(ui, tree, vp, v2)
	await _frames(tree, 40)
	var duct_conn: Dictionary = {}
	for c: Dictionary in HouseServices.runs_of(model, pid):
		if str(c.get("house_service", "")) == "duct":
			duct_conn = c
	_ok(not duct_conn.is_empty() and str(duct_conn.get("conduit_type", "")) == "ducting", "two vents make a duct run")
	_ok(str(duct_conn.get("duct_note", "")) == HouseZones.DUCT_NOTE, "4. the duct carries the rule-of-thumb note")
	ui.canvas().set_svc_pick("")
	await _click_fx(ui, tree, vp, v1)
	var note := ui.find_child("svc_duct_note", true, false) as Label
	_ok(note != null and note.text.contains("rule of thumb"), "and the card shows it (\"%s\")" % (note.text if note != null else ""))
	var eb := ui.find_child("svc_edit_route_%s" % str(duct_conn.get("id", "")), true, false)
	var pb := ui.find_child("svc_open_process_%s" % str(duct_conn.get("id", "")), true, false)
	_ok(eb != null and pb != null, "a run's card has Edit route and Open in Process")
	await _shot(vp, "03_duct")
	audit = UiAudit.run(vp)
	print("homeservices: ui audit (card) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "7. the run's card has no UI audit errors")

	# --- 5. Move and turn the house: the runs follow.
	var probe_cid := str(runs[0]["id"]) if not runs.is_empty() else ""
	var l0: PackedVector3Array = mgr.run_info(probe_cid).get("house_local", PackedVector3Array())
	var w0: PackedVector3Array = mgr.run_info(probe_cid).get("corners", PackedVector3Array())
	var hits0 := ConduitRunSolver.memo_hits
	var rec := PlacedPropService.get_prop_record(main, pid)
	PlacedPropService.update_prop_record(main, pid, {"x": float(rec.get("x", at.x)) + 6.0, "z": float(rec.get("z", at.y)) - 3.0,
		"yaw": 40.0}, true)
	await _frames(tree, 90)
	var l1: PackedVector3Array = mgr.run_info(probe_cid).get("house_local", PackedVector3Array())
	var w1: PackedVector3Array = mgr.run_info(probe_cid).get("corners", PackedVector3Array())
	_ok(l0.size() > 1 and l0 == l1, "5. the same local corners after the house moved and turned (%d points)" % l0.size())
	_ok(w1.size() > 1 and w0.size() > 1 and w1[0].distance_to(w0[0]) > 3.0, "the world corners followed it (%.1f m)" % (w1[0].distance_to(w0[0]) if w1.size() > 0 and w0.size() > 0 else -1.0))
	_ok(ConduitRunSolver.memo_hits > hits0, "and the solves were memo hits (%d more)" % (ConduitRunSolver.memo_hits - hits0))
	await _shot(vp, "04_moved")
	ui.close()
	await _frames(tree, 20)

	# --- 6. First person: the walls hide the runs; the x-ray hook shows them.
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var mr := prop.get_node_or_null("ModelRoot") as Node3D if prop != null else null
	_ok(mr != null, "the placed house has a model root")
	if mr != null:
		var xf := mr.global_transform
		mgr.set_global_visibility(true)
		await _frames(tree, 30)
		var eye_local := Vector3(-2.0, 0.15, 2.0)
		player.global_position = xf * eye_local
		player.velocity = Vector3.ZERO
		await _frames(tree, 20)
		var cam := player.get_viewport().get_camera_3d()
		var target := xf * Vector3(-4.9, 1.0, 2.5)
		# Look at the nearest drawn run instead of a fixed wall: the picture then holds
		# runs at any window size.
		var best_d := INF
		for cid_t in mgr._instances.keys():
			var inst_t := mgr._instances[cid_t] as MeshInstance3D
			var conn_t := model.get_connection(str(cid_t))
			if inst_t == null or inst_t.mesh == null or str((conn_t.get("conduit_style", {}) as Dictionary).get("house", "")) != pid:
				continue
			var ctr := inst_t.global_transform * inst_t.mesh.get_aabb().get_center()
			var dd := ctr.distance_to(player.global_position + Vector3(0, 1.5, 0))
			if dd > 1.2 and dd < best_d:
				best_d = dd
				target = ctr
		var eye := cam.global_position if cam != null else player.global_position + Vector3(0, 1.7, 0)
		var dir := target - eye
		player.rotation.y = atan2(-dir.x, -dir.z)
		if cam != null:
			cam.rotation.x = atan2(dir.y, Vector2(dir.x, dir.z).length())
		await _frames(tree, 20)
		for hud in [main.get_node_or_null("UILayer")]:
			if hud is CanvasLayer:
				(hud as CanvasLayer).visible = false
		await _frames(tree, 6)
		await RenderingServer.frame_post_draw
		var insts: Array = []
		for cid2 in mgr._instances.keys():
			var inst := mgr._instances[cid2] as MeshInstance3D
			var conn2 := model.get_connection(str(cid2))
			if inst != null and str((conn2.get("conduit_style", {}) as Dictionary).get("house", "")) == pid:
				insts.append(inst)
		_ok(not insts.is_empty(), "there are house runs to look for (%d)" % insts.size())
		# Every house run is painted pure magenta (an unshaded material, depth-tested the
		# way the house's own is), so its pixels can be counted whatever the lighting does.
		var saved: Array = []
		var mag := StandardMaterial3D.new()
		mag.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mag.albedo_color = Color(1, 0, 1)
		mag.no_depth_test = false
		var mag_x := mag.duplicate() as StandardMaterial3D
		mag_x.no_depth_test = true
		for inst: MeshInstance3D in insts:
			saved.append([inst.material_override, inst.material_overlay])
			inst.material_override = mag
			inst.material_overlay = null
		await _frames(tree, 6)
		await RenderingServer.frame_post_draw
		var n_depth := _magenta(vp.get_texture().get_image())
		for inst: MeshInstance3D in insts:
			inst.material_override = mag_x
		await _frames(tree, 6)
		await RenderingServer.frame_post_draw
		var n_free := _magenta(vp.get_texture().get_image())
		vp.get_texture().get_image().save_png("%s/05_runs_nodepth.png" % _dir)
		_ok(n_free >= 40, "the runs are in the picture when drawn through everything (%d magenta pixels)" % n_free)
		_ok(n_depth * 5 <= n_free, "6. in first person the walls hide the runs: %d magenta pixels with depth, %d without" % [n_depth, n_free])
		for i in insts.size():
			(insts[i] as MeshInstance3D).material_override = (saved[i] as Array)[0]
			(insts[i] as MeshInstance3D).material_overlay = (saved[i] as Array)[1]
		# The x-ray hook puts a no-depth overlay on them; the run's own material stays depth-tested.
		mgr.set_house_xray(pid, xf.origin, 40.0)
		await _frames(tree, 4)
		var over := 0
		var own_ok := true
		for inst: MeshInstance3D in insts:
			if ConduitManager.is_house_xray_overlay(inst.material_overlay):
				over += 1
			var base := (inst.material_override if inst.material_override != null else inst.get_active_material(0)) as StandardMaterial3D
			if base != null and base.no_depth_test:
				own_ok = false
		_ok(over > 0 and over == insts.size(), "the x-ray hook puts a no-depth overlay on the runs (%d of %d)" % [over, insts.size()])
		_ok(own_ok, "and a run's own material is depth-tested")
		mgr.set_house_xray("", Vector3.ZERO, 0.0)
		(main.get_node_or_null("UILayer") as CanvasLayer).visible = true
		mgr.set_global_visibility(false)

	# --- Tidy up.
	HouseServices.remove_all(main, pid)
	loader.call("delete_prop_by_id", pid)
	await _frames(tree, 10)
	_ok(HouseServices.group_of(model, pid).is_empty(), "deleting the house takes its services off the graph")
	print("homeservices: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


func f_panel_point(ui: HomeDesignerModal, fid: String) -> Vector2:
	var e := HouseFixtures.find(ui.doc(), fid)
	if e.is_empty():
		return Vector2.ZERO
	return HouseFixtures.plan_point(ui.doc(), int(e["storey"]), e["fx"])
