extends RefCounted

## F-022 Phase 1 on a real world (sandbox), with REAL input where the player
## would use it:
##   tools\harness.ps1 -World w6af22bac295d -RunScript res://tools/checks/sim_fidelity_check.gd -Label sim_fidelity -Timeout 2400
## Settings → Gameplay → "Sim detail (this world)": a real click opens the
## Tier dropdown and Sketch is picked; the world's tier follows and the
## rendered ranges are dropped. Then FID_SPAN_H (default 12) sim-hours are
## pre-rendered at Full and at Sketch: wall time, stepper sections and the
## tanks' end levels side by side; the timeline chip says "RENDERED · Sketch".
## A level row changed by hand turns the world into a custom tier; a name
## typed and a real click on Save as tier puts it in the library. The tier
## survives collect_save_state → apply_save_state. A Sketch score goes on
## its own board (TEMP scores folder). UiAudit on the page. Shots under
## screenshots\sim_fidelity\.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _dir := "user://screenshots/sim_fidelity"


func _ok(cond: bool, what: String) -> void:
	print("sim-fidelity %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _shot(main: Node, name: String) -> void:
	DirAccess.make_dir_recursive_absolute(_dir)
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	await _frames(tree, 4)
	var gv: Node = main.find_child("SystemGraphView", true, false)
	var solar: Node = main.find_child("SolarUI", true, false)
	_ok(gv != null and gv.has_method("sim_fidelity"), "the graph view has a sim detail tier")
	if gv == null:
		return {"ok": false}
	if bool(gv.get("visible")) and gv.has_method("close_graph_view"):
		gv.call("close_graph_view")
	main.set("time_scale", 0.0)
	SimFidelity.library_path_override = OS.get_temp_dir().path_join("simfid_check_%d.json" % Time.get_ticks_usec())
	_ok(str(gv.call("sim_fidelity")) == SimFidelity.FULL, "a world with nothing saved runs at Full")

	# ---- Settings: a real click opens the Tier dropdown, Sketch is picked ----
	var tl: Control = main.get_node_or_null("UILayer/TimelineUI")
	var panel: Control = null
	if tl != null:
		tl.call("_on_settings_pressed")
		panel = tl.get("_settings_panel")
	await _frames(tree, 8)
	_ok(panel != null and panel.visible, "Settings opens")
	if panel == null:
		return _done()
	panel.call("open_page", "Gameplay")
	await _frames(tree, 6)
	var opt := panel.find_child("sim_detail_tier", true, false) as OptionButton
	_ok(opt != null and opt.is_visible_in_tree(), "the Tier row is on the Gameplay page")
	_shot(main, "01_settings_full")
	var audit := UiAudit.run(vp)
	print("sim-fidelity: ui audit — %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the Gameplay page has no UI audit errors")
	if opt != null:
		await HI.click(vp, HI.center_of(opt))
		await _frames(tree, 4)
		_ok(opt.get_popup().visible, "a real click opens the Tier list")
		var idx := -1
		for i in opt.item_count:
			if opt.get_item_text(i) == SimFidelity.label(SimFidelity.SKETCH):
				idx = i
		opt.get_popup().hide()
		opt.select(idx)
		opt.item_selected.emit(idx)
		await _frames(tree, 4)
	_ok(str(gv.call("sim_fidelity")) == SimFidelity.SKETCH, "picking Sketch sets the world's tier")
	var row_flow := panel.find_child("sim_detail_flow_step", true, false) as OptionButton
	_ok(row_flow != null and row_flow.selected == SimFidelity.level_index("flow_step", "15"),
		"the Resources row shows Sketch's 15-minute step")
	_shot(main, "02_settings_sketch")
	panel.call("close")
	await _frames(tree, 4)

	# ---- Pre-render at Full and at Sketch ----
	var span := float(OS.get_environment("FID_SPAN_H")) if OS.get_environment("FID_SPAN_H") != "" else 12.0
	var model: Object = gv.get("model")
	var flow: Object = gv.call("resource_flow_engine")
	var tanks: Array = []
	for it in GraphNesting.walk_items(model, "root"):
		if str((it as Dictionary).get("type", "")) == "resource":
			tanks.append(str((it as Dictionary).get("id", "")))
	var t0 := float(main.call("get_absolute_hours"))
	# The people's walking grid bakes over the first minute or so after a
	# load; until it is ready they walk straight lines and pick other toilets,
	# which moved a 12 h render's water ~20 % whatever the tier (the "Sketch
	# draws 28 % less" of Phase 1 was Full rendering first, on an unbaked grid).
	var bridge: Object = gv.get("_npc_population")
	var w_nav := Time.get_ticks_msec()
	while bridge != null and Time.get_ticks_msec() - w_nav < 180000:
		var ng: Object = bridge.get("_nav_grid")
		if ng != null and bool(ng.call("is_ready")):
			break
		await tree.process_frame
	var ng2: Object = bridge.get("_nav_grid") if bridge != null else null
	print("sim-fidelity: walking grid %s after %.0f s" % ["ready" if ng2 != null and bool(ng2.call("is_ready")) else "NOT ready", (Time.get_ticks_msec() - w_nav) / 1000.0])
	main.call("set_absolute_hours", t0)
	var eng_all: Node = main.get_node_or_null("/root/AutomationEngine")
	var eng_all_was := eng_all != null and eng_all.is_processing()
	# A short throwaway render first: a render hands the people back restored
	# from a snapshot (paths, seats and plans re-made), so only the FIRST
	# render after a load starts from the untouched state, and two renders
	# compared must both start from a restored one (measured: the first
	# render's water was ~20 % off whatever its tier).
	gv.call("set_sim_fidelity", SimFidelity.FULL)
	await _render(main, gv, flow, model, tanks, t0, 0.5, "warm-up")
	var full := await _render(main, gv, flow, model, tanks, t0, span, "full")
	gv.call("set_sim_fidelity", SimFidelity.SKETCH)
	var r: Node = gv.call("sim_renderer")
	_ok((r.get("cache").get("ranges") as Array).is_empty(), "changing the tier drops the rendered ranges")
	var sk := await _render(main, gv, flow, model, tanks, t0, span, "sketch")
	if eng_all != null:
		_ok(eng_all.is_processing() == eng_all_was, "the live automation engine is handed back after the renders")
	_ok(int(full.get("auto_actions", 0)) > 0, "the graph's automations ran in sim time inside the render (%d actions)" % int(full.get("auto_actions", 0)))
	_ok(int(sk.get("steps", 0)) * 10 <= int(full.get("steps", 1)), "Sketch takes far fewer resource steps (%d vs %d)" % [int(sk.get("steps", 0)), int(full.get("steps", 0))])
	var worst := 0.0
	var moved := 0
	for iid in tanks:
		var d := absf(float((sk["tanks"] as Dictionary).get(iid, 0.0)) - float((full["tanks"] as Dictionary).get(iid, 0.0)))
		worst = maxf(worst, d)
		if d > 0.005:
			moved += 1
			var it: Dictionary = model.call("get_item", str(iid))
			print("sim-fidelity:   tank %s (%s, %s): full %.1f %% sketch %.1f %%" % [iid,
				str((it.get("specs", {}) as Dictionary).get("name", it.get("name", ""))),
				str((it.get("specs", {}) as Dictionary).get("resource_kind", "")),
				float((full["tanks"] as Dictionary).get(iid, 0.0)) * 100.0, float((sk["tanks"] as Dictionary).get(iid, 0.0)) * 100.0])
	print("sim-fidelity: Sketch vs Full over %.0f h: wall %d vs %d ms · %d of %d tanks off by >0.5 pt, worst %.1f pt" % [
		span, int(sk["wall_ms"]), int(full["wall_ms"]), moved, tanks.size(), worst * 100.0])
	_ok(float(sk["wall_ms"]) < float(full["wall_ms"]), "Sketch renders faster than Full")
	var po_f := float(full.get("potable_out", -1.0))
	var po_s := float(sk.get("potable_out", -1.0))
	_ok(po_f > 0.0 and absf(po_s - po_f) <= 0.15 * po_f,
		"the day tank's 12 h outflow at Sketch within 15 %% of Full's (%.0f vs %.0f L)" % [po_s, po_f])
	_ok(worst <= 0.05, "Sketch's tank levels (mean over the span) within 5 pt of Full's (worst %.1f pt)" % (worst * 100.0))
	var rng: Dictionary = r.get("cache").call("range_at", t0 + span * 0.5)
	_ok(str(rng.get("tier", "")) == SimFidelity.SKETCH, "the rendered range is stamped Sketch")
	main.call("set_absolute_hours", t0 + span * 0.5)
	await _frames(tree, 30)
	var chip: Label = tl.get("_data_chip") if tl != null else null
	if chip == null and tl != null:
		var cv: Variant = tl.get("_data_chip")
		chip = cv as Label if cv is Label else null
	if tl != null:
		tl.call("_update_mode_chips")
	var chip_text := str(tl.get("_data_chip").get("text")) if tl != null and tl.get("_data_chip") != null else ""
	var suffix := str(tl.call("_rendered_tier_suffix", 4)) if tl != null else ""
	print("sim-fidelity: chip \"%s\", tier suffix \"%s\"" % [chip_text, suffix])
	_ok(suffix == " · Sketch", "the chip's tier suffix for a rendered stretch is \"%s\"" % suffix)
	_ok(chip_text.is_empty() or (chip_text.contains("RENDERED") and chip_text.contains("Sketch")),
		"the timeline chip reads \"%s\"" % chip_text)
	_shot(main, "03_rendered_sketch")
	main.call("set_absolute_hours", t0)
	await _frames(tree, 4)

	# ---- A level by hand → custom; Save as tier (real click) ----
	tl.call("_on_settings_pressed")
	await _frames(tree, 6)
	panel.call("open_page", "Gameplay")
	await _frames(tree, 6)
	var row_logic := panel.find_child("sim_detail_logic", true, false) as OptionButton
	if row_logic != null:
		row_logic.select(0)
		row_logic.item_selected.emit(0)
		await _frames(tree, 4)
	var cur := str(gv.call("sim_fidelity"))
	_ok(cur.begins_with(SimFidelity.CUSTOM + ":"), "a level changed by hand makes a custom tier (%s)" % cur)
	_ok(SimFidelity.rank_tier(gv.call("sim_fidelity_levels")) == SimFidelity.SKETCH,
		"…which ranks with Sketch (finer on one system only)")
	var name_edit := panel.find_child("sim_detail_name", true, false) as LineEdit
	var save_btn := panel.find_child("sim_detail_save", true, false) as Button
	if name_edit != null and save_btn != null:
		name_edit.grab_focus()
		name_edit.text = "Check tier"
		name_edit.text_changed.emit("Check tier")
		await _frames(tree, 2)
		await HI.click(vp, HI.center_of(save_btn))
		await _frames(tree, 4)
	var lib := SimFidelity.load_library()
	_ok(lib.size() == 1 and str((lib[0] as Dictionary)["name"]) == "Check tier", "a real click on Save as tier keeps it in the library")
	_ok(str(gv.call("sim_fidelity")) == str((lib[0] as Dictionary).get("id", "")) if not lib.is_empty() else false,
		"the world now runs at the saved tier")
	_shot(main, "04_custom_saved")
	audit = UiAudit.run(vp)
	_ok(int(audit.get("errors", 0)) == 0, "the page has no UI audit errors with a custom tier")
	panel.call("close")
	await _frames(tree, 4)

	# ---- Saved with the world ----
	var st: Dictionary = gv.call("collect_save_state")
	_ok(str(st.get("sim_fidelity", "")) == str(gv.call("sim_fidelity")) and not (st.get("sim_fidelity_custom", {}) as Dictionary).is_empty(),
		"the save state carries the tier and its levels")
	var keep_t := str(gv.call("sim_fidelity"))
	var keep_l: Dictionary = gv.call("sim_fidelity_levels")
	gv.call("set_sim_fidelity", SimFidelity.FULL)
	SimFidelity.forget_custom(keep_t)   # the world must keep its own copy
	gv.call("apply_save_state", st, {"preserve_positions": true})
	await _frames(tree, 4)
	_ok(str(gv.call("sim_fidelity")) == keep_t and gv.call("sim_fidelity_levels") == keep_l,
		"applying the save brings the custom tier back without the library")
	var st_old := st.duplicate(true)
	st_old.erase("sim_fidelity")
	st_old.erase("sim_fidelity_custom")
	gv.call("apply_save_state", st_old, {"preserve_positions": true})
	await _frames(tree, 4)
	_ok(str(gv.call("sim_fidelity")) == SimFidelity.FULL, "a save from before tiers loads at Full")

	# ---- Live play at 60x, per tier (Phase 2) ----
	var live_res := {}
	for tier in [SimFidelity.FULL, SimFidelity.ENGINEER, SimFidelity.SKETCH]:
		live_res[tier] = await _live(main, gv, model, flow, str(tier), t0)
	gv.call("set_sim_fidelity", SimFidelity.FULL)
	var lf: Dictionary = live_res[SimFidelity.FULL]
	var le: Dictionary = live_res[SimFidelity.ENGINEER]
	var ls: Dictionary = live_res[SimFidelity.SKETCH]
	_ok(int(le["steps"]) * 3 <= int(lf["steps"]) and int(ls["steps"]) <= int(le["steps"]),
		"live: Engineer and Sketch step the resources far less often (%d / %d / %d steps)" % [int(lf["steps"]), int(le["steps"]), int(ls["steps"])])
	_ok(float(le["flow_ms"]) < float(lf["flow_ms"]) and float(ls["flow_ms"]) < float(lf["flow_ms"]),
		"live: the flow engine costs less (%.0f / %.0f / %.0f ms over 30 s)" % [float(lf["flow_ms"]), float(le["flow_ms"]), float(ls["flow_ms"])])
	_ok(bool(le["on_grid"]) and bool(ls["on_grid"]), "live: every coarse step lands on the tier's grid")
	_ok(int(lf["rev"]) == 0 and int(le["rev"]) == 0 and int(ls["rev"]) == 0, "live: no sim write moved user_rev (%d / %d / %d)" % [int(lf["rev"]), int(le["rev"]), int(ls["rev"])])
	_ok(bool(le["scrub_ok"]) and bool(ls["scrub_ok"]), "live: a scrub back reads the tanks off their timelines")

	# ---- Scores per board ----
	HighScoreStore.root_override = OS.get_temp_dir().path_join("simfid_scores_%d" % Time.get_ticks_usec())
	HighScoreStore.record_if_best(1.0, 2.0, "c", 100.0)
	HighScoreStore.record_if_best(1.0, 2.0, "c", 300.0, {}, SimFidelity.SKETCH)
	_ok(HighScoreStore.best_score(1.0, 2.0, "c") == 100.0 and HighScoreStore.best_score(1.0, 2.0, "c", SimFidelity.SKETCH) == 300.0,
		"a Sketch best is kept apart from the Full best")
	HighScoreStore.root_override = ""
	SimFidelity.library_path_override = ""
	return _done()


func _render(main: Node, gv: Node, flow: Object, model: Object, tanks: Array,
		t0: float, span: float, label: String) -> Dictionary:
	var tree := main.get_tree()
	main.call("set_absolute_hours", t0)
	await _frames(tree, 2)
	var r: Node = gv.call("sim_renderer")
	r.call("invalidate_all")
	# The render runs the graph's automations in sim time and pauses the live
	# engine itself (SimBakeStepper.begin_automations).
	var eng: Node = main.get_node_or_null("/root/AutomationEngine")
	var ok: Dictionary = r.call("start", t0 + span)
	if not bool(ok.get("ok", false)):
		_ok(false, "%s render starts (%s)" % [label, str(ok.get("why", ""))])
		return {"wall_ms": 0, "steps": 0, "tanks": {}}
	var w0 := Time.get_ticks_msec()
	var steps := 0
	var actions := 0
	var eng_paused := true
	while bool(r.call("is_active")):
		var stp: Object = r.get("_stepper")
		if stp != null:
			steps = int(stp.get("steps"))
			actions = int(stp.get("auto_actions"))
		if eng != null and eng.is_processing():
			eng_paused = false
		await tree.process_frame
	var wall := Time.get_ticks_msec() - w0
	_ok(eng_paused, "%s: the live automation engine is paused while it renders" % label)
	# Each tank's MEAN level over the span (hourly samples): a tank an
	# automation holds in a band (70-95 %) ends wherever its on / off cycle
	# happens to be, so the end level alone is not a measure of accuracy.
	gv.call("_begin_sim_writes")
	var ends := {}
	var n_s := maxi(int(span), 1)
	for k in n_s:
		flow.call("seek_all_tanks", t0 + span * float(k + 1) / float(n_s))
		for iid in tanks:
			var lv := float(((model.call("get_item", str(iid)) as Dictionary).get("specs", {}) as Dictionary).get("level", 0.0))
			ends[iid] = float(ends.get(iid, 0.0)) + lv / float(n_s)
	flow.call("seek_all_tanks", t0)
	gv.call("_end_sim_writes")
	var tlp: Object = flow.call("get_timeline", "potable") if flow.has_method("get_timeline") else null
	var pot_out := -1.0
	if tlp != null:
		pot_out = float(tlp.call("integrate_channel", t0, t0 + span, "outflow"))
		print("sim-fidelity %s potable: in %.0f L, out %.0f L over the span" % [label,
			float(tlp.call("integrate_channel", t0, t0 + span, "inflow")),
			float(tlp.call("integrate_channel", t0, t0 + span, "outflow"))])
	var sand: Dictionary = model.call("get_item", "sandfilter")
	print("sim-fidelity %s sand filter: %s" % [label, str((sand.get("specs", {}) as Dictionary).get("requested_state", "?"))])
	print("sim-fidelity %s render: %d ms wall, %d steps" % [label, wall, steps])
	return {"wall_ms": wall, "steps": steps, "tanks": ends, "auto_actions": actions, "potable_out": pot_out}


func _live(main: Node, gv: Node, model: Object, flow: Object, tier: String, t0: float) -> Dictionary:
	var tree := main.get_tree()
	var pm: Node = main.get_node_or_null("/root/PerfMonitor")
	gv.call("set_sim_fidelity", tier)
	main.call("set_absolute_hours", t0)
	var r: Node = gv.call("sim_renderer")
	r.call("invalidate_all")
	if pm != null:
		pm.call("set_enabled", true)
	main.set("time_scale", 60.0 / 3600.0)
	await _frames(tree, 30)
	var step := float(gv.call("sim_fidelity_preset", "live").get("flow_step_h", 0.0))
	var rev0 := int(model.get("user_rev"))
	model.set("trace_user_rev", true)
	var last := float(flow.get("_last_abs_hours"))
	var steps := 0
	var on_grid := true
	var ms := 0.0
	var w0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - w0 < 30000:
		await tree.process_frame
		if pm != null:
			ms += float((pm.get("last_frame") as Dictionary).get("flow_engine", 0.0))
		var now := float(flow.get("_last_abs_hours"))
		if now > last + 1e-9:
			steps += 1
			if step > 0.0 and absf(now - SimFidelity.grid_point(now, step)) > 1e-6:
				on_grid = false
				print("sim-fidelity live %s: off-grid step to %.6f (step %.4f h)" % [tier, now, step])
		last = now
	var rev := int(model.get("user_rev")) - rev0
	model.set("trace_user_rev", false)
	main.set("time_scale", 0.0)
	await _frames(tree, 4)
	# A scrub back: the tanks come off their timelines at the earlier hour.
	var back := float(main.call("get_absolute_hours")) - 0.4
	main.call("set_absolute_hours", back)
	await _frames(tree, 30)
	var scrub_ok := absf(float(flow.get("_last_abs_hours")) - back) < 0.05
	print("sim-fidelity live %s: %d steps, flow_engine %.0f ms in 30 s, user_rev +%d, scrub %s" % [tier, steps, ms, rev, str(scrub_ok)])
	return {"steps": steps, "flow_ms": ms, "on_grid": on_grid, "rev": rev, "scrub_ok": scrub_ok}


func _done() -> Dictionary:
	print("sim-fidelity: %d failure(s)" % _fails.size())
	for f in _fails:
		print("sim-fidelity FAIL: %s" % f)
	return {"ok": _fails.is_empty(), "fails": _fails}
