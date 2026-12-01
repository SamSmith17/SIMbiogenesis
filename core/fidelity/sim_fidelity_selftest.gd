extends SceneTree

## Headless self-test for SimFidelity (F-022 Phase 1): the tier registry,
## per-system levels, custom tiers, the one grid rule and the rank a custom
## tier's results take. Run --import first.
##   godot --headless --path . --script core/fidelity/sim_fidelity_selftest.gd

const EXPECTED_CHECKS := 73

var _failures := 0
var _checks := 0


func _init() -> void:
	_test_full_is_today()
	_test_levels()
	_test_parsing()
	_test_rank()
	_test_grid()
	_test_library()
	_test_live_presets()
	_test_live_engine()
	_test_people_budget()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("SIM FIDELITY SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("SIM FIDELITY SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


## Full must reproduce what each runner did before tiers: its preset asks for
## nothing, so step_for returns the runner's own step exactly.
func _test_full_is_today() -> void:
	var full := SimFidelity.levels_of(SimFidelity.FULL)
	for ctx in ["render", "challenge", "experiment", "simkit", "live"]:
		var p := SimFidelity.preset(full, ctx)
		_check("full asks no coarser flow step (%s)" % ctx, float(p["flow_step_h"]) == 0.0)
		_check("full runs logic every step (%s)" % ctx, float(p["logic_step_h"]) == 0.0)
	var stepper := SimBakeStepper.new()
	var fp := SimFidelity.preset(full, "render")
	_check("full = the stepper's own 1-minute step", SimFidelity.step_for(stepper.step_h, fp) == stepper.step_h)
	for span in [24.0, 720.0, 8760.0]:
		var today := ChallengeBakeEngine.step_hours_for(span)
		_check("full = the challenge bake's own step (%d h)" % int(span),
			SimFidelity.step_for(today, SimFidelity.preset(full, "challenge")) == today)
	_check("full = simkit's 6-minute default", SimFidelity.step_for(0.1, SimFidelity.preset(full, "simkit")) == 0.1)
	_check("full leaves live play as it was", float(SimFidelity.preset(full, "live")["flow_step_h"]) == 0.0
		and float(SimFidelity.preset(full, "live")["gh_cadence_h"]) == 0.0
		and int(SimFidelity.preset(full, "live")["people_max_full"]) == -1)
	_check("every full level is the system's first", _all_first(full))


func _all_first(lv: Dictionary) -> bool:
	for sid in SimFidelity.system_ids():
		if SimFidelity.level_index(sid, str(lv[sid])) != 0:
			return false
	return true


func _test_levels() -> void:
	var f := SimFidelity.preset(SimFidelity.levels_of(SimFidelity.FULL), "render")
	var e := SimFidelity.preset(SimFidelity.levels_of(SimFidelity.ENGINEER), "render")
	var s := SimFidelity.preset(SimFidelity.levels_of(SimFidelity.SKETCH), "render")
	_check("engineer steps 5 min offline", absf(float(e["flow_step_h"]) - 5.0 / 60.0) < 1e-12)
	_check("sketch steps 15 min offline", absf(float(s["flow_step_h"]) - 0.25) < 1e-12)
	_check("steps are monotone sketch ≥ engineer ≥ full",
		float(s["flow_step_h"]) >= float(e["flow_step_h"]) and float(e["flow_step_h"]) >= float(f["flow_step_h"]))
	_check("engineer runs logic every minute", absf(float(e["logic_step_h"]) - 1.0 / 60.0) < 1e-12)
	_check("a runner never steps finer than before", SimFidelity.step_for(0.4, s) == 0.4)
	_check("every built-in tier is a valid assignment",
		SimFidelity.clean_levels(SimFidelity.TIERS[SimFidelity.ENGINEER]) == SimFidelity.levels_of(SimFidelity.ENGINEER)
		and SimFidelity.clean_levels(SimFidelity.TIERS[SimFidelity.SKETCH]) == SimFidelity.levels_of(SimFidelity.SKETCH))
	var partial := SimFidelity.clean_levels({"flow_step": "60", "nonsense": "x"})
	_check("a missing level falls back to full's", str(partial["logic"]) == "every_step"
		and str(partial["greenhouse"]) == "live")
	_check("an unknown system is dropped", not partial.has("nonsense"))
	_check("an unknown level falls back to full's", str(SimFidelity.clean_levels({"flow_step": "7"})["flow_step"]) == "1")
	_check("people stay full in every built-in tier until Phase 2",
		str(SimFidelity.levels_of(SimFidelity.SKETCH)["people"]) == "full")
	_check("the same levels hash the same, named or custom",
		SimFidelity.levels_hash(SimFidelity.levels_of(SimFidelity.ENGINEER))
		== SimFidelity.levels_hash(SimFidelity.levels_of("custom:x", {"levels": SimFidelity.TIERS[SimFidelity.ENGINEER]})))
	_check("different levels hash apart",
		SimFidelity.levels_hash(SimFidelity.levels_of(SimFidelity.ENGINEER))
		!= SimFidelity.levels_hash(SimFidelity.levels_of(SimFidelity.SKETCH)))


func _test_parsing() -> void:
	_check("absent reads full", SimFidelity.from_string(null) == SimFidelity.FULL)
	_check("empty reads full", SimFidelity.from_string("") == SimFidelity.FULL)
	_check("garbage reads full", SimFidelity.from_string("ultra") == SimFidelity.FULL)
	_check("case and spaces", SimFidelity.from_string(" Sketch ") == SimFidelity.SKETCH)
	_check("a custom id is kept", SimFidelity.from_string("custom:abc") == "custom:abc")
	_check("a bare custom: reads full", SimFidelity.from_string("custom:") == SimFidelity.FULL)
	_check("a custom tier with no levels runs full", SimFidelity.levels_of("custom:abc") == SimFidelity.levels_of(SimFidelity.FULL))
	_check("labels in words", SimFidelity.label(SimFidelity.FULL) == "Full detail"
		and SimFidelity.label("custom:x", {"name": "Laptop"}) == "Laptop")
	var st := SimFidelity.stamp(SimFidelity.ENGINEER)
	_check("a stamp carries tier, rank and levels", str(st["tier"]) == "engineer" and str(st["rank"]) == "engineer"
		and (st["levels"] as Dictionary).size() == SimFidelity.system_ids().size())


func _test_rank() -> void:
	for t in SimFidelity.NAMED:
		_check("%s ranks as itself" % t, SimFidelity.rank_tier(SimFidelity.levels_of(str(t))) == str(t))
	var eng_plus := SimFidelity.levels_of(SimFidelity.ENGINEER)
	eng_plus["flow_step"] = "1"
	_check("finer than engineer on one system ranks engineer", SimFidelity.rank_tier(eng_plus) == SimFidelity.ENGINEER)
	var mix := SimFidelity.levels_of(SimFidelity.FULL)
	mix["flow_step"] = "15"
	_check("coarser than engineer on one system ranks sketch", SimFidelity.rank_tier(mix) == SimFidelity.SKETCH)
	var below := SimFidelity.levels_of(SimFidelity.SKETCH)
	below["flow_step"] = "60"
	_check("coarser than sketch anywhere is custom", SimFidelity.rank_tier(below) == SimFidelity.CUSTOM)
	var people_light := SimFidelity.levels_of(SimFidelity.FULL)
	people_light["people"] = "light"
	_check("light people (coarser than every built-in) is custom", SimFidelity.rank_tier(people_light) == SimFidelity.CUSTOM)


func _test_grid() -> void:
	var step := 5.0 / 60.0
	# The same instants whatever the start: offsets 0, 7.3 and 59 min.
	var seqs: Array = []
	for off_min in [0.0, 7.3, 59.0]:
		var base := 1000.0 + float(off_min) / 60.0
		var last := base
		var due: Array = []
		var t := base
		for i in 240:
			t += 15.0 / 3600.0   # 15 sim-seconds, a live tick at 60x
			if SimFidelity.flow_due(t, last, step):
				due.append(snappedf(SimFidelity.grid_point(t, step), 1e-6))
				last = t
		seqs.append(due)
	var common := true
	for a in seqs[0]:
		if (seqs[1] as Array).has(a) == false and float(a) > 1000.0 + 59.0 / 60.0 + step:
			common = false
	_check("flow_due lands on the same grid from any start", common)
	_check("a zero step is always due", SimFidelity.flow_due(1.0, 1.0, 0.0))
	_check("inside one step: not due", not SimFidelity.flow_due(10.04, 10.01, 0.25))
	_check("crossing a step: due", SimFidelity.flow_due(10.26, 10.24, 0.25))
	_check("grid_point floors", absf(SimFidelity.grid_point(10.37, 0.25) - 10.25) < 1e-9)
	# At real absolute hours (~1.8e7) a grid instant must read as itself.
	var bad := 0
	var st5 := 5.0 / 60.0
	for k in 2000:
		var g := (212836000.0 + float(k)) * st5
		if SimFidelity.grid_point(g, st5) != g or SimFidelity.flow_due(g, g - st5 * 0.5, st5) == false:
			bad += 1
	_check("grid instants at real absolute hours read as themselves (%d of 2000 off)" % bad, bad == 0)
	var pts := SimFidelity.grid_points(10.0, 10.25, 1.0 / 60.0)
	_check("grid_points: every minute inside a 15-min step", pts.size() == 15
		and absf(pts[0] - (10.0 + 1.0 / 60.0)) < 1e-9 and absf(pts[pts.size() - 1] - 10.25) < 1e-9)
	var odd := SimFidelity.grid_points(10.005, 10.03, 1.0 / 60.0)
	_check("grid_points always ends at b", absf(odd[odd.size() - 1] - 10.03) < 1e-9)
	_check("grid_points with no step = just b", SimFidelity.grid_points(1.0, 2.0, 0.0).size() == 1)


func _test_live_presets() -> void:
	var e := SimFidelity.levels_of(SimFidelity.ENGINEER)
	var s := SimFidelity.levels_of(SimFidelity.SKETCH)
	_check("engineer steps live play every 5 min", absf(float(SimFidelity.preset(e, "live")["flow_step_h"]) - 5.0 / 60.0) < 1e-12)
	_check("sketch steps live play every 15 min", absf(float(SimFidelity.preset(s, "live")["flow_step_h"]) - 0.25) < 1e-12)
	_check("engineer solves greenhouses every 15 min, live and offline",
		float(SimFidelity.preset(e, "live")["gh_cadence_h"]) == 0.25 and float(SimFidelity.preset(e, "render")["gh_cadence_h"]) == 0.25)
	var lp := SimFidelity.levels_of(SimFidelity.FULL)
	lp["people"] = "light"
	_check("light people: a full-tier budget of 0 live", int(SimFidelity.preset(lp, "live")["people_max_full"]) == 0)
	_check("an A/B world has no people level (it simulates none)", int(SimFidelity.preset(lp, "experiment")["people_max_full"]) == -1)
	lp["people"] = "budgeted"
	_check("budgeted people: 60 in full", int(SimFidelity.preset(lp, "live")["people_max_full"]) == 60)


func _stub(src: String) -> Node:
	var gs := GDScript.new()
	gs.source_code = src
	gs.reload()
	var n := Node.new()
	n.set_script(gs)
	return n


## store A -> valve -> store B (FlowCtl): the live tick at Engineer steps only
## on the 5-minute grid, holds the tanks between, and lands where render_step
## at the same grid lands.
func _line_model() -> GraphModel:
	var model := GraphModel.new()
	model.add_item({"id": "a", "type": "resource", "x": 0.0, "y": 0.0,
		"specs": {"name": "A", "resource_kind": "water", "capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.8}})
	model.add_item({"id": "b", "type": "resource", "x": 400.0, "y": 0.0,
		"specs": {"name": "B", "resource_kind": "water", "capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.1}})
	model.add_item({"id": "c", "type": "processor", "x": 200.0, "y": 0.0,
		"specs": FlowCtl.make_specs("Valve", FlowCtl.KIND_VALVE, "water", 120.0)})
	model.add_connection({"id": "w1", "polarity": "resource", "resource_type": "water",
		"source_item_id": "a", "source_handle_id": "hub_out", "target_item_id": "c", "target_handle_id": "res_in_0"})
	model.add_connection({"id": "w2", "polarity": "resource", "resource_type": "water",
		"source_item_id": "c", "source_handle_id": "res_out_0", "target_item_id": "b", "target_handle_id": "hub_in"})
	return model


## A host outside the scene tree: fixed weather so the engine never asks it.
func _quiet(e: ResourceFlowEngine) -> void:
	e.power_available_override = 1
	e.wind_speed_override_ms = 2.0
	e.wind_temp_override_c = 15.0
	e.wind_humidity_override_pct = 60.0
	e.wind_cloud_override = 0.1
	e.sun_ghi_override_wm2 = 0.0
	e.sun_cloud_override = 0.1
	e.rain_rate_override_mmh = 0.0


## B's level as the engine holds it: its timeline's last sample (the spec
## copy is only rewritten past a small threshold).
func _b_level(e: ResourceFlowEngine) -> float:
	var tl: Object = (e._timelines as Dictionary).get("b", null)
	if tl == null:
		return -1.0
	return float(tl.call("level_at", float(tl.call("time_of_step", int(tl.call("last_step"))))))


func _test_live_engine() -> void:
	var main := _stub("extends Node\nvar h := 1000.0\nfunc get_absolute_hours() -> float:\n\treturn h\n")
	var host := _stub("extends Node\nvar m: Node\nfunc _get_scene_main_node() -> Node:\n\treturn m\n")
	host.set("m", main)
	var step := 5.0 / 60.0
	var m1 := _line_model()
	var live := ResourceFlowEngine.new()
	live.setup(m1, host)
	_quiet(live)
	live.live_min_step_h = step
	var m2 := _line_model()
	var ref := ResourceFlowEngine.new()
	ref.setup(m2, null)
	_quiet(ref)
	ref.render_step(1000.0, 0.0, true)
	var held_ok := true
	var changes := 0
	var prev := -1.0
	main.set("h", 1000.0)
	live.tick(0.3)
	for i in 480:   # 2 h of 15-sim-second ticks (60x)
		main.set("h", 1000.0 + float(i + 1) * 15.0 / 3600.0)
		live.tick(0.3)
		var lv := _b_level(live)
		if prev >= 0.0 and absf(lv - prev) > 1e-12:
			changes += 1
			var t := float(main.get("h"))
			if absf(t - SimFidelity.grid_point(t, step)) > 15.0 / 3600.0 + 1e-9:
				held_ok = false
		prev = lv
	for k in 24:
		ref.render_step(1000.0 + float(k + 1) * step, step, true)
	_check("live at Engineer: B moves only on the 5-min grid (%d moves in 2 h)" % changes, changes == 24 and held_ok)
	_check("live at Engineer lands where render_step at 5 min lands (%.9f vs %.9f)" % [_b_level(live), _b_level(ref)],
		absf(_b_level(live) - _b_level(ref)) < 1e-6)
	main.set("h", 1000.5)
	live.tick(0.3)
	ref.seek_all_tanks(1000.5)
	_check("a scrub back reads the timeline as before", absf(_b_level(live) - _b_level(ref)) < 1e-6)
	# Full (0): every tick steps.
	var m3 := _line_model()
	var full := ResourceFlowEngine.new()
	full.setup(m3, host)
	_quiet(full)
	main.set("h", 2000.0)
	full.tick(0.3)
	var p3 := _b_level(full)
	var moves := 0
	for i in 20:
		main.set("h", 2000.0 + float(i + 1) * 15.0 / 3600.0)
		full.tick(0.3)
		if absf(_b_level(full) - p3) > 1e-12:
			moves += 1
		p3 = _b_level(full)
	_check("Full steps every tick, as before: B moves each minute of its timeline (%d in 5 min)" % moves, moves == 5)
	main.free()
	host.free()


func _test_people_budget() -> void:
	var camps := [{"id": "near", "home": Vector2(10, 0), "count": 12}, {"id": "far", "home": Vector2(900, 0), "count": 12}]
	var none := CrowdFocus.decide(camps, Vector2.ZERO, "", {}, {}, 10.0, 0)
	_check("a budget of 0: every camp a light crowd", str(none["near"]) == CrowdFocus.TIER_LIGHT and str(none["far"]) == CrowdFocus.TIER_LIGHT)
	var watched := CrowdFocus.decide(camps, Vector2.ZERO, "far", {}, {}, 10.0, 0)
	_check("…but the camp you watch stays in full", str(watched["far"]) == CrowdFocus.TIER_FULL)
	var dflt := CrowdFocus.decide(camps, Vector2.ZERO, "", {}, {}, 10.0)
	_check("the default budget keeps a small site in full", str(dflt["near"]) == CrowdFocus.TIER_FULL and str(dflt["far"]) == CrowdFocus.TIER_FULL)


func _test_library() -> void:
	var tmp := OS.get_temp_dir().path_join("simfid_test_%d.json" % Time.get_ticks_usec())
	SimFidelity.library_path_override = tmp
	_check("an empty library", SimFidelity.load_library().is_empty())
	var lv := SimFidelity.levels_of(SimFidelity.SKETCH)
	lv["flow_step"] = "60"
	var t := SimFidelity.save_custom("Laptop", lv)
	_check("a saved tier gets a custom id", str(t["id"]).begins_with("custom:"))
	_check("it reads back", SimFidelity.find_custom(str(t["id"])).get("levels", {}) == SimFidelity.clean_levels(lv))
	SimFidelity.save_custom("Laptop 2", lv, str(t["id"]))
	_check("saving by id replaces", SimFidelity.load_library().size() == 1
		and str(SimFidelity.find_custom(str(t["id"]))["name"]) == "Laptop 2")
	SimFidelity.forget_custom(str(t["id"]))
	_check("forget removes it", SimFidelity.load_library().is_empty())
	if FileAccess.file_exists(tmp):
		DirAccess.remove_absolute(tmp)
	SimFidelity.library_path_override = ""
	_check("the test never touched the player's library path", not tmp.begins_with(ProjectSettings.globalize_path(SimFidelity.LIBRARY_PATH)))
