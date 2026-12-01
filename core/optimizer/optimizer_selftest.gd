extends SceneTree

## Headless self-test for the optimizer's pure core (core/optimizer/, F-008
## Phase 1): the vocabulary + catalog, templates compiled to graph
## automations and switching at the right times at any step, patches that
## never touch their input, the guard, the seeded tuner, the objective and
## its hard constraints, the robust judgement, the diagnosis, the gate, the
## windows and the store / journal files; then a whole round on a small graph
## through the real ExperimentWorld (per-load accounting included).
## Run (--import first so the class_names register):
##   Godot.exe.exe --headless --path . --script core/optimizer/optimizer_selftest.gd
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test
## function while the suite still prints PASS.

const EXPECTED_CHECKS := 77

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_test_catalog()
	_test_compile()
	_test_patch()
	_test_guard()
	_test_tuner()
	_test_score()
	_test_diagnose()
	_test_gate()
	_test_windows()
	_test_files()
	_test_round_trip_in_world()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: check count %d != EXPECTED_CHECKS %d (a runtime error aborted a test?)" % [
			_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("OPTIMIZER SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("OPTIMIZER SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


## Controller, a fridge (critical by name), a 1.5 kW heater with an
## on-at-18 / off-at-23 pair, a 2 kW pump processor, a pop-driven habitat,
## and a water tank.
func _graph() -> Dictionary:
	var m := GraphModel.new()
	m.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Ctrl"}})
	m.add_item({"id": "heater", "type": "appliance", "specs": {"name": "Heater", "avg_watts": 1500.0,
		"requested_state": "off", "current_state": "off", "graph_automations": [
			{"id": "on18", "alias": "Heater on at 18", "enabled": true,
				"triggers": [{"kind": "time", "at_hour": 18.0}], "conditions": [],
				"actions": [{"kind": "scene_node", "command": "turn_on"}]},
			{"id": "off23", "alias": "Heater off at 23", "enabled": true,
				"triggers": [{"kind": "time", "at_hour": 23.0}], "conditions": [],
				"actions": [{"kind": "scene_node", "command": "turn_off"}]}]}})
	m.add_item({"id": "fridge", "type": "appliance", "specs": {"name": "Fridge", "avg_watts": 100.0,
		"requested_state": "on", "current_state": "on"}})
	m.add_item({"id": "pump", "type": "processor", "specs": {"name": "Pump", "watts": 2000.0,
		"requested_state": "off"}})
	m.add_item({"id": "camp", "type": "processor", "specs": {"name": "The Camp", "watts": 50.0, "pop_driven": true}})
	m.add_item({"id": "tank", "type": "resource", "specs": {"name": "Cistern", "resource_kind": "water",
		"capacity_qty": 1000.0, "level": 0.5}})
	for id in ["heater", "fridge"]:
		m.add_connection({"id": "c_" + id, "polarity": "ac", "source_item_id": "ctrl",
			"source_handle_id": "acOutput", "target_item_id": id, "target_handle_id": "power_in"})
	return m.serialize()


func _test_catalog() -> void:
	var g := _graph()
	var goals := OptimizerGoals.defaults()
	var cat := OptimizerVocab.catalog_for(g, goals)
	var names := {}
	for t in cat["targets"]:
		names[str(t["name"])] = str(t["alias"])
	_check("catalog: fridge is critical, never a target", not names.has("Fridge"))
	_check("catalog: a pop-driven camp is never a target", not names.has("The Camp"))
	_check("catalog: biggest load first (pump 2 kW = L1, heater = L2)",
		names.get("Pump", "") == "L1" and names.get("Heater", "") == "L2", str(names))
	_check("catalog: the tank is T1", (cat["tanks"] as Array).size() == 1 and str(cat["tanks"][0]["alias"]) == "T1")
	_check("catalog: two existing rules R1, R2", (cat["rules"] as Array).size() == 2)
	var locked := OptimizerVocab.catalog_for(g, goals, {"heater": true})
	var has_heater := false
	for t in locked["targets"]:
		has_heater = has_heater or str(t["id"]) == "heater"
	_check("catalog: a padlocked load is left out", not has_heater)
	_check("catalog: a hydro turbine is never a load to shed", not OptimizerVocab.is_switchable(
		{"id": "t", "type": "processor", "specs": {"role": "siphon_hydro", "watts": 700.0}}))
	_check("catalog: a turbine kind marks a generator", not OptimizerVocab.is_switchable(
		{"id": "t", "type": "processor", "specs": {"turbine_kind": "powerspout_pelton"}}))
	var roles := OptimizerGoals.with_preset({"roles": {"fridge": "flexible"}}, "bold")
	_check("goals: a player's role overrides the name rule",
		OptimizerGoals.role_of(roles, {"id": "fridge", "specs": {"name": "Fridge"}}) == "flexible")
	_check("goals: a preset keeps the roles", str((roles["roles"] as Dictionary).get("fridge", "")) == "flexible"
		and str(roles["preset"]) == "bold")


## Switches an AutomationSim makes over one day at `step` (hours).
func _switches(specs: Array, step: float, numeric_fn: Callable = Callable()) -> Array:
	var sim := AutomationSim.from_specs(specs, "x")
	var t0 := 24.0 * 739000.0
	var t := t0
	var out: Array = []
	while t < t0 + 24.0 - 1e-9:
		var ctx := {"numeric": numeric_fn.call(t + step) if numeric_fn.is_valid() else {}, "states": {}, "weekday": 1}
		sim.step(t, t + step, ctx, func(_iid: String, cmd: String) -> void:
			out.append([cmd, snappedf(fposmod(t + step, 24.0), 0.001)]))
		t += step
	return out


func _test_compile() -> void:
	var cat := OptimizerVocab.catalog_for(_graph(), OptimizerGoals.defaults())
	var idea := {"template": "time_window", "target": "L2", "params": {"on_at": 11.0, "off_at": 15.0, "weekdays": []}}
	var c := OptimizerRule.compile(idea, cat)
	_check("compile: a time window is two rules on the heater", c.size() == 2 and str(c[0]["item_id"]) == "heater")
	_check("compile: ids are stable and marked as the optimizer's",
		str(c[0]["spec"]["id"]) == str(OptimizerRule.compile(idea, cat)[0]["spec"]["id"])
		and str((c[0]["spec"]["origin"] as Dictionary)["by"]) == "optimizer")
	var specs: Array = [c[0]["spec"], c[1]["spec"]]
	var a := _switches(specs, 1.0 / 60.0)
	var b := _switches(specs, 0.25)
	# A switch is seen at the end of the step that crossed its time.
	_check("compile: on at 11:00, off at 15:00 (1-min steps)",
		a.size() == 2 and str(a[0][0]) == "turn_on" and absf(float(a[0][1]) - 11.0) <= 1.0 / 60.0 + 0.002
		and str(a[1][0]) == "turn_off" and absf(float(a[1][1]) - 15.0) <= 1.0 / 60.0 + 0.002, str(a))
	_check("compile: the same switches at 15-min steps",
		b.size() == 2 and absf(float(b[0][1]) - 11.0) <= 0.25 + 0.002 and absf(float(b[1][1]) - 15.0) <= 0.25 + 0.002, str(b))
	var draw := OptimizerRule.compile({"template": "tank_band", "target": "L1",
		"params": {"tank": "T1", "direction": "draw", "low_pct": 20.0, "high_pct": 80.0}}, cat)
	var lvl := func(t: float) -> Dictionary:
		# Tank rises 0 → 100 % over the day.
		return {"tank.tank.level": 100.0 * fposmod(t, 24.0) / 24.0}
	var sw := _switches([draw[0]["spec"], draw[1]["spec"]], 0.25, lvl)
	# (A band already in range at the first step sets its state then.)
	var first_on := -1.0
	for e in sw:
		if str(e[0]) == "turn_on":
			first_on = float(e[1])
			break
	_check("compile: a DRAW band turns on when the tank is high, not when it is low",
		first_on > 19.0, str(sw))
	var fill := OptimizerRule.compile({"template": "tank_band", "target": "L1",
		"params": {"tank": "T1", "direction": "fill", "low_pct": 20.0, "high_pct": 80.0}}, cat)
	var sw2 := _switches([fill[0]["spec"], fill[1]["spec"]], 0.25, lvl)
	_check("compile: a FILL band turns on low, off high",
		sw2.size() >= 2 and str(sw2[0][0]) == "turn_on" and float(sw2[0][1]) < 1.0 and str(sw2[1][0]) == "turn_off", str(sw2))
	var words := OptimizerRule.describe(idea, cat)
	_check("describe: plain words with the load's name and times, no ids",
		words.contains("Heater") and words.contains("11:00") and not words.contains("heater") and not words.contains("L2"), words)


func _test_patch() -> void:
	var g := _graph()
	var before := JSON.stringify(g)
	var cat := OptimizerVocab.catalog_for(g, OptimizerGoals.defaults())
	var p := OptimizerRule.patch_for_idea({"template": "soc_shed", "target": "L2",
		"params": {"off_below_pct": 30.0, "on_above_pct": 60.0, "for_min": 10.0}}, cat)
	var g2 := OptimizerRule.apply_patch(g, p)
	_check("patch: the input graph is not changed", JSON.stringify(g) == before)
	_check("patch: two rules added to the heater", ExperimentStore.automation_count(g2) == 4)
	var subj := {"kind": "rule", "item_id": "heater", "auto_id": "on18"}
	var tun := OptimizerRule.tunables(subj, g)
	_check("tunables: the rule's hour", tun.size() == 1 and float(tun[0]["value"]) == 18.0, str(tun))
	var vals := {str(tun[0]["key"]): 17.5}
	var g3 := OptimizerRule.apply_patch(g, OptimizerRule.subject_patch(subj, vals, cat))
	var moved := 0.0
	for it in g3["items"]:
		if str(it["id"]) == "heater":
			moved = float(it["specs"]["graph_automations"][0]["triggers"][0]["at_hour"])
	_check("patch: a set moves the rule's hour to 17:30", moved == 17.5)
	var ds := OptimizerRule.describe_set(subj, vals, g)
	_check("describe_set: names the load and says from and to",
		ds.contains("Heater") and ds.contains("18:00") and ds.contains("17:30"), ds)
	var dis := OptimizerRule.patch_for_idea({"template": "disable_rule", "target": "", "params": {"rule": "R2"}}, cat)
	var g4 := OptimizerRule.apply_patch(g, dis)
	var en := true
	for it in g4["items"]:
		if str(it["id"]) == "heater":
			en = bool(it["specs"]["graph_automations"][1]["enabled"])
	_check("patch: disable_rule switches the rule off", not en)
	_check("needs_flow: the pump (a processor) needs the resource sim, the heater not",
		OptimizerRule.needs_flow(g, {"add": [{"item_id": "pump", "spec": {}}]})
		and not OptimizerRule.needs_flow(g, p))


func _test_guard() -> void:
	var g := _graph()
	var cat := OptimizerVocab.catalog_for(g, OptimizerGoals.defaults())
	var ok := OptimizerGuard.validate({"template": "time_window", "target": "L2",
		"params": {"on_at": 11.1, "off_at": 15.0, "weekdays": [3, 1, 1]}}, cat, g)
	_check("guard: a good idea passes, snapped to the quarter hour, days cleaned",
		bool(ok["ok"]) and float(ok["cleaned"]["params"]["on_at"]) == 11.0
		and ok["cleaned"]["params"]["weekdays"] == [1, 3], str(ok))
	var bad := [
		[{"template": "time_window", "target": "L2", "params": {"on_at": 30.0, "off_at": 15.0}}, "out of range"],
		[{"template": "time_window", "target": "L9", "params": {"on_at": 1.0, "off_at": 2.0}}, "unknown target"],
		[{"template": "soc_shed", "target": "L2", "params": {"off_below_pct": 50.0, "on_above_pct": 52.0}}, "incoherent band"],
		[{"template": "tank_band", "target": "L1", "params": {"tank": "T5", "direction": "fill", "low_pct": 20.0, "high_pct": 80.0}}, "unknown tank"],
		[{"template": "tank_band", "target": "L1", "params": {"tank": "T1", "direction": "sideways", "low_pct": 20.0, "high_pct": 80.0}}, "no direction"],
		[{"template": "launch_rocket", "target": "L1", "params": {}}, "unknown template"],
		[{"template": "temp_gate", "target": "L2", "params": {"on_above_c": 30.0, "off_below_c": 29.5}}, "temperatures too close"],
	]
	for b in bad:
		_check("guard: refuses %s" % str(b[1]), not bool(OptimizerGuard.validate(b[0], cat, g)["ok"]))
	var locked := OptimizerVocab.catalog_for(g, OptimizerGoals.defaults(), {"pump": true})
	# With the pump locked the heater is L1; "L2" is gone.
	_check("guard: a padlocked load cannot be named",
		not bool(OptimizerGuard.validate({"template": "time_window", "target": "L2",
			"params": {"on_at": 1.0, "off_at": 2.0}}, locked, g)["ok"]))
	# Heater already has 2; a temp gate with a window adds 3 → 5 ≤ 6, then 5 + 2 > 6.
	var g5 := OptimizerRule.apply_patch(g, OptimizerRule.patch_for_idea({"template": "temp_gate", "target": "L2",
		"params": {"on_above_c": 30.0, "off_below_c": 26.0, "after": 10.0, "before": 18.0}}, cat))
	_check("guard: no more than six rules on one load",
		not bool(OptimizerGuard.validate({"template": "time_window", "target": "L2",
			"params": {"on_at": 1.0, "off_at": 2.0}}, OptimizerVocab.catalog_for(g5, OptimizerGoals.defaults()), g5)["ok"]))


func _test_tuner() -> void:
	var tun := [{"key": "h", "lo": 0.0, "hi": 23.75, "step": 0.25, "value": 18.0},
		{"key": "p", "lo": 10.0, "hi": 90.0, "step": 5.0, "value": 50.0}]
	var a := OptimizerTuner.start(tun, "world|rule")
	var b := OptimizerTuner.start(tun, "world|rule")
	var pa := OptimizerTuner.propose(a, tun, 4)
	var pb := OptimizerTuner.propose(b, tun, 4)
	_check("tuner: the same seed proposes the same numbers", JSON.stringify(pa) == JSON.stringify(pb))
	_check("tuner: round 0 includes the numbers as they are", pa.size() == 4 and float(pa[0]["h"]) == 18.0)
	var in_range := true
	# Minimise (h − 12)² + (p − 30)²: the tuner should walk there and stop.
	var st := OptimizerTuner.start(tun, "seed")
	var guard := 0
	while not bool(st["done"]) and guard < 50:
		guard += 1
		var props := OptimizerTuner.propose(st, tun, 4)
		var res: Array = []
		for v in props:
			in_range = in_range and float(v["h"]) >= 0.0 and float(v["h"]) <= 23.75 and fmod(float(v["h"]), 0.25) == 0.0 \
				and float(v["p"]) >= 10.0 and float(v["p"]) <= 90.0
			res.append({"values": v, "j": pow(float(v["h"]) - 12.0, 2.0) + pow(float(v["p"]) - 30.0, 2.0)})
		OptimizerTuner.report(st, res)
	_check("tuner: every proposal in range and on its step", in_range)
	_check("tuner: stops on its own", bool(st["done"]) and guard <= OptimizerTuner.MAX_ROUNDS)
	_check("tuner: moves toward the best (closer than it started)",
		float(st["best_j"]) < pow(18.0 - 12.0, 2.0) + pow(50.0 - 30.0, 2.0), str(st["values"]))


func _win(id: String, unserved: float, off_h: float, soc_min: float, loads: Dictionary, holdout := false) -> Dictionary:
	return {"id": id, "holdout": holdout, "energy": {"unserved_kwh": unserved, "ac_off_h": off_h,
		"curtailed_kwh": 0.0, "soc_min_pct": soc_min, "machine_down_h": 0.0, "cycles": 1.0}, "loads": loads}


func _test_score() -> void:
	var goals := OptimizerGoals.defaults()
	var roles := {"fridge": "critical", "heater": "flexible", "pump": "sheddable"}
	var bl := {"fridge": {"name": "Fridge", "kwh": 2.4}, "heater": {"name": "Heater", "kwh": 10.0},
		"pump": {"name": "Pump", "kwh": 8.0}}
	var base := [_win("a", 6.0, 3.0, 10.0, bl), _win("b", 4.0, 2.0, 10.0, bl), _win("h", 5.0, 2.0, 10.0, bl, true)]
	var shed_fridge := bl.duplicate(true)
	shed_fridge["fridge"]["kwh"] = 1.0
	var c1 := [_win("a", 1.0, 0.5, 20.0, shed_fridge), _win("b", 1.0, 0.5, 20.0, shed_fridge), _win("h", 1.0, 0.5, 20.0, shed_fridge, true)]
	var j1 := OptimizerScore.judge(base, c1, goals, roles)
	_check("score: shedding a critical load is invalid however much better", not bool(j1["valid"]) and not bool(j1["keep"]))
	var cut_heater := bl.duplicate(true)
	cut_heater["heater"]["kwh"] = 2.0
	var j2 := OptimizerScore.judge(base, [_win("a", 0.0, 0.0, 30.0, cut_heater), _win("b", 0.0, 0.0, 30.0, cut_heater),
		_win("h", 0.0, 0.0, 30.0, cut_heater, true)], goals, roles)
	_check("score: \"turn the flexible heater off\" breaks its energy limit", not bool(j2["valid"]))
	var cut_pump := bl.duplicate(true)
	cut_pump["pump"]["kwh"] = 2.0
	var good := [_win("a", 2.0, 1.0, 15.0, cut_pump), _win("b", 2.0, 1.0, 15.0, cut_pump), _win("h", 2.0, 1.0, 15.0, cut_pump, true)]
	var j3 := OptimizerScore.judge(base, good, goals, roles)
	_check("score: shedding a sheddable pump to cut outages is kept", bool(j3["keep"]) and float(j3["gain_pct"]) > 0.0, str(j3))
	var lucky := [_win("a", 0.0, 0.0, 15.0, bl), _win("b", 9.0, 5.0, 10.0, bl), _win("h", 2.0, 1.0, 10.0, bl, true)]
	_check("score: better on average but worse in one window is discarded",
		not bool(OptimizerScore.judge(base, lucky, goals, roles)["keep"]))
	var veto := [_win("a", 2.0, 1.0, 15.0, cut_pump), _win("b", 2.0, 1.0, 15.0, cut_pump), _win("h", 9.0, 5.0, 10.0, cut_pump, true)]
	_check("score: the hold-out window vetoes", not bool(OptimizerScore.judge(base, veto, goals, roles)["keep"]))
	var same := OptimizerScore.judge(base, base, goals, roles)
	_check("score: the baseline against itself is no gain", not bool(same["keep"]) and bool(same["valid"]))
	var low := bl.duplicate(true)
	_check("score: a lower battery than before (no floor set) is invalid",
		not bool(OptimizerScore.judge([_win("a", 1.0, 0.0, 40.0, bl)], [_win("a", 0.5, 0.0, 30.0, low)], goals, roles)["valid"]))


func _test_diagnose() -> void:
	var s := ExperimentSeries.new()
	var t0 := 24.0 * 739000.0
	s.setup(t0, 0.25, 96 * 2)   # two days at 15 min
	s.capacity_kwh = 20.0
	for i in s.size():
		var h := fposmod(s.time_of(i), 24.0)
		var off := h >= 2.0 and h < 5.0
		s.put("ac", i, 0.0 if off else 1.0)
		s.put("raw_kw", i, 3.0 if h >= 11.0 and h < 14.0 else 0.0)
		s.put("solar_kw", i, 1.0 if h >= 11.0 and h < 14.0 else 0.0)
		s.put("soc_kwh", i, 2.0 if off else 10.0)
	var en := ExperimentScore.energy(s)
	var log: Array = []
	for k in 30:
		log.append({"t": t0 + k, "item_id": "pump", "alias": "Pump band", "command": "turn_on"})
	var spots := OptimizerDiagnose.run({"id": "next", "series": s, "energy": en,
		"resources": {"machines": {"m1": {"kind": "processor", "name": "Digester", "blocked_h": 30.0,
			"starved_h": 0.0, "running_h": 18.0, "reasons": {"tank full": 30.0}}},
			"tanks": {"g": {"name": "Grey", "resource": "greywater", "feeds": true, "empty_h": 48.0, "min_pct": 0.0},
				"w": {"name": "Drinking water", "resource": "water", "feeds": true, "empty_h": 12.0, "min_pct": 0.0}}},
		"loads": {"heater": {"name": "Heater", "kwh": 5.0, "wanted_h": 6.0, "on_h": 10.0}}, "log": log})
	var kinds := {}
	for sp in spots:
		kinds[str(sp["kind"])] = sp
	_check("diagnose: one outage record, 3 h a day, 02:00 to 05:00",
		kinds.has("ac_off") and absf(float(kinds["ac_off"]["evidence"]["per_day_h"]) - 3.0) < 0.01
		and str(kinds["ac_off"]["words"]).contains("02:00") and str(kinds["ac_off"]["words"]).contains("05:00"),
		str(kinds.get("ac_off", {}).get("words", "")))
	_check("diagnose: the outage names the load that wanted power", (kinds.get("ac_off", {}).get("items", []) as Array).has("heater"))
	_check("diagnose: wasted sun, between 11:00 and 14:00",
		kinds.has("curtailed") and str(kinds["curtailed"]["words"]).contains("11:00"), str(kinds.get("curtailed", {}).get("words", "")))
	_check("diagnose: a blocked machine with its reason",
		kinds.has("machine_down") and str(kinds["machine_down"]["words"]).contains("tank full"))
	var grey := false
	var water := false
	for sp in spots:
		if str(sp["kind"]) == "tank_empty":
			grey = grey or (sp["items"] as Array).has("g")
			water = water or (sp["items"] as Array).has("w")
	_check("diagnose: an empty WASTE tank is not a weak spot, an empty water tank is", not grey and water)
	_check("diagnose: a rule switching 15 times a day is chatter", kinds.has("rule_chatter"))
	_check("diagnose: most severe first, ids ws_1…",
		str(spots[0]["id"]) == "ws_1" and float(spots[0]["severity"]) >= float(spots[spots.size() - 1]["severity"]))


func _test_gate() -> void:
	var base := {"enabled": true, "frame_ms": 18.0, "modal_open": false, "focused": true, "player_idle_s": 0.0, "world_taken": ""}
	var r := OptimizerGate.decide(base)
	_check("gate: awake → runs at the awake budget", bool(r["run"]) and float(r["budget_ms"]) == OptimizerGate.BUDGET_AWAKE_MS)
	var m := base.duplicate()
	m["modal_open"] = true
	_check("gate: a modal pauses it", not bool(OptimizerGate.decide(m)["run"]))
	var s := base.duplicate()
	s["frame_ms"] = 40.0
	_check("gate: slow frames pause it while awake", not bool(OptimizerGate.decide(s)["run"]))
	var u := s.duplicate()
	u["focused"] = false
	var ru := OptimizerGate.decide(u)
	_check("gate: unfocused = dreaming, the big budget, even with slow frames",
		bool(ru["run"]) and bool(ru["dreaming"]) and float(ru["budget_ms"]) == OptimizerGate.BUDGET_DREAM_MS)
	var w := base.duplicate()
	w["world_taken"] = "a render or a challenge has the world"
	_check("gate: a world taken by something else waits, with the reason",
		not bool(OptimizerGate.decide(w)["run"]) and str(OptimizerGate.decide(w)["reason"]).contains("render"))
	var p := base.duplicate()
	p["paused_by_player"] = true
	_check("gate: the player's pause wins", not bool(OptimizerGate.decide(p)["run"]))


func _test_windows() -> void:
	var now := 24.0 * 739000.0 + 13.6
	var ws := OptimizerWindows.build(now, 3.0)
	_check("windows: next, next from low, last (hold-out)", ws.size() == 3
		and not bool(ws[0]["holdout"]) and bool(ws[2]["holdout"])
		and float(ws[2]["end_abs"]) == float(ws[0]["start_abs"]) and float(ws[0]["end_abs"]) - float(ws[0]["start_abs"]) == 72.0)
	_check("windows: the low start is 30 %", absf(OptimizerWindows.soc0_kwh(ws[1], 18.0, 20.0) - 6.0) < 1e-6
		and absf(OptimizerWindows.soc0_kwh(ws[0], 18.0, 20.0) - 18.0) < 1e-6)
	OptimizerWindows.register_provider("test", func(n: float, _d: float) -> Array:
		return [{"id": "worst", "start_abs": n - 500.0, "end_abs": n - 400.0, "holdout": false}])
	_check("windows: a provider adds windows", OptimizerWindows.build(now, 3.0).size() == 4)
	OptimizerWindows.unregister_provider("test")


func _test_files() -> void:
	var dir := OS.get_user_data_dir().path_join("optimizer_selftest_tmp")
	DirAccess.make_dir_recursive_absolute(dir)
	var p := dir.path_join("optimizer.json")
	var st := OptimizerStore.new()
	st.goals = OptimizerGoals.with_preset({"roles": {"pump": "sheddable"}}, "cautious")
	st.set_padlock("heater", true)
	var id := st.add_idea({"key": "k1", "words": "Run the Pump at noon.", "gain_pct": 4.5, "patch": {"add": []}})
	st.add_idea({"key": "k1", "words": "Run the Pump at 12:15.", "gain_pct": 5.0})
	_check("store: the same idea refreshes, not doubles", st.ideas.size() == 1 and str(st.get_idea(id)["words"]).contains("12:15"))
	_check("store: saves", st.save_to(p))
	var back := OptimizerStore.load_from(p)
	_check("store: round trip (goals, roles, padlock, idea)", str(back.goals["preset"]) == "cautious"
		and str((back.goals["roles"] as Dictionary).get("pump", "")) == "sheddable"
		and bool(back.padlocks.get("heater", false)) and back.waiting().size() == 1)
	for i in OptimizerStore.MAX_IDEAS + 5:
		back.add_idea({"key": "x%d" % i, "gain_pct": float(i)})
	_check("store: at most MAX_IDEAS", back.ideas.size() == OptimizerStore.MAX_IDEAS)
	var j := OptimizerJournal.new()
	var t := 1_000_000
	j.add("baseline", "Things as they are", NAN, NAN, "", t)
	for k in 5:
		j.add("tried", "x", 1.0, NAN, "", t + k)
	j.add("kept", "Run the pump at noon", 1.0, 6.2, "k", t + 9)
	_check("journal: briefing counts what was tried and kept",
		j.briefing(t).contains("5 ideas") and j.briefing(t).contains("6.2"), j.briefing(t))
	var jp := dir.path_join("journal.json")
	_check("journal: saves without NaN in the file", j.save_to(jp) and not FileAccess.get_file_as_string(jp).contains("nan"))
	_check("journal: round trip", OptimizerJournal.load_from(jp).entries.size() == 7)
	for k in OptimizerJournal.MAX_ENTRIES + 10:
		j.add("tried", "x")
	_check("journal: capped", j.entries.size() == OptimizerJournal.MAX_ENTRIES)
	DirAccess.remove_absolute(p)
	DirAccess.remove_absolute(jp)
	DirAccess.remove_absolute(dir)


## A whole round through the real ExperimentWorld: the heater at night on a
## small battery with no sun runs the bank flat; shifting it to the evening
## only or shedding it at low battery cuts the outage, and per-load
## accounting sees which load drew what.
func _test_round_trip_in_world() -> void:
	var g := _graph()
	# 16 kWh = ExperimentEvaluator.battery_of(null), the size the copy's own
	# battery-level sensor assumes with no SolarUI.
	var bat := {"cap_kwh": 16.0, "ceff": 0.95, "deff": 0.95, "floor_pct": 10.0, "resume_pct": 20.0}
	var day0 := 24.0 * 739000.0
	var run := func(graph: Dictionary) -> Dictionary:
		var w := ExperimentWorld.from_graph(graph, null, null)
		w.track_loads = true
		var r := AbExperiment.make_run(w, bat, day0, day0 + 48.0, 0.25, 16.0)
		r.step_chunk(1000000)
		var e := AbExperiment.sim_entry("x", "x", r, w, PackedFloat64Array([day0, day0 + 48.0]))
		return {"id": "next", "holdout": false, "energy": e["energy"], "loads": w.load_summary(),
			"series": e["series"], "log": e["automation_log"], "resources": e["resources"]}
	var base: Dictionary = run.call(g)
	var loads: Dictionary = base["loads"]
	_check("world: per-load accounting sees the heater and the fridge",
		loads.has("heater") and loads.has("fridge") and float(loads["fridge"]["kwh"]) > 0.0, str(loads.keys()))
	_check("world: the heater wanted power while the AC was off",
		float(loads.get("heater", {}).get("wanted_h", 0.0)) > 0.0 and float(base["energy"]["ac_off_h"]) > 0.0,
		str(base["energy"]["ac_off_h"]))
	var cat := OptimizerVocab.catalog_for(g, OptimizerGoals.defaults())
	var spots := OptimizerDiagnose.run(base)
	_check("world: the diagnosis finds the outage", not spots.is_empty() and str(spots[0]["kind"]) == "ac_off")
	var goals := OptimizerGoals.with_preset({"roles": {"heater": "sheddable"}}, "balanced")
	var roles := {"heater": "sheddable", "fridge": "critical"}
	var idea := OptimizerGuard.validate({"template": "soc_shed", "target": "L2",
		"params": {"off_below_pct": 40.0, "on_above_pct": 70.0, "for_min": 0.0}}, cat, g)
	_check("world: the shed idea passes the guard", bool(idea["ok"]))
	var cand: Dictionary = run.call(OptimizerRule.apply_patch(g, OptimizerRule.patch_for_idea(idea["cleaned"], cat)))
	var jr := OptimizerScore.judge([base], [cand], goals, roles)
	_check("world: shedding the heater at 40 % cuts the outage and is kept",
		float(cand["energy"]["ac_off_h"]) < float(base["energy"]["ac_off_h"]) and bool(jr["keep"]), str(jr))
	_check("world: the fridge never got less", float(cand["loads"]["fridge"]["kwh"]) >= float(loads["fridge"]["kwh"]) - 0.01)
	var again: Dictionary = run.call(g)
	_check("world: the same world twice gives the same energy (deterministic)",
		JSON.stringify(again["energy"]) == JSON.stringify(base["energy"]))
