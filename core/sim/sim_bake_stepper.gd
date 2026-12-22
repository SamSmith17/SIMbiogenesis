class_name SimBakeStepper
extends RefCounted

## ONE deterministic simulation step, shared by ChallengeBakeEngine (the
## pre-baked challenges) and SimRenderer (the timeline's Render button). It is
## the loop that used to live inside ChallengeBakeEngine._bake_chunk:
##
##   1. energy  — fill the EnergyTimeline up to the cursor through its
##                evaluator (a pure function of time), read SOC and net;
##   2. people  — NpcPopulationBridge.tick_at in substeps well under its 6 h
##                stochastic catch-up threshold;
##   3. camps   — the view's per-camp power integrator (the challenge bake
##                never ran it, so a camp's processors baked unpowered);
##   4. water   — ResourceFlowEngine.render_step with the AC availability the
##                battery just gave;
##   5. the NEXT step's inputs for the sim-render evaluator: hydro into the
##                battery (the flow engine's graph DC output, one-step lag like
##                the live 0.25 s sync) and whether the inverter serves the
##                loads (SolarUI's floor / resume hysteresis, pure);
##   6. a cache keyframe when one is due.
##
## Everything it touches is handed in (duck-typed), so a headless selftest can
## drive it with a stub SolarUI. The caller owns the clock claim and the
## view's sim-write bracket around a chunk of steps.

enum AcRule {
	FLOOR,       ## the bake's rule: AC while SOC is above the hard floor
	HYSTERESIS,  ## SolarUI's live rule: off at shutdown %, back at resume %
}

var solar: Object = null    ## SolarUI (or a stub with the same surface)
var flow: Object = null     ## ResourceFlowEngine
var bridge: Object = null   ## NpcPopulationBridge, or null
var gv: Object = null       ## SystemGraphView (camp power), or null
var main: Object = null
var model: Object = null
var series: Object = null   ## EnergyTimeline, anchored, evaluator set
var cache: Object = null    ## SimRenderCache, optional

var step_h := 1.0 / 60.0
var pop_substep_h := 0.1
## F-022: control logic on its own grid inside a coarse step (0 = once per
## step, as before tiers). At 1 min a "for 5 min" timer behaves the same at
## every tier.
var logic_step_h := 0.0
## The tier this stepper runs at (SimFidelity.stamp), carried on its results.
var fidelity: Dictionary = {}
var camp_power := true
## The graph's own automations run in SIM time inside a render or bake
## (AutomationSim, as simkit and the A/B worlds do). The live
## AutomationEngine works on the wall clock, so it is paused while a
## stepper owns the world (begin_automations / end_automations).
var automations: AutomationSim = null
## A controller's rule switches the site inverter; inside a render that is
## this flag (the player's own switch is never touched).
var auto_inverter_on := true
var auto_actions: int = 0
## Diagnostics: called after each step's flow step with (cursor, step_h).
var on_step: Callable = Callable()
## Diagnostics: called after each people tick with (t, sub_h).
var on_people_tick: Callable = Callable()
var _live_engine: Node = null
var _live_engine_was := false
## Feed the flow engine's DC generation back into the battery for the next
## step (SimRenderer: yes; the challenge bake keeps its constant aux).
var couple_dc_aux := false
var ac_rule: int = AcRule.FLOOR

## Cost instrumentation, read by the owners' one-line reports.
var pot_solar_kwh := 0.0
var t_solar_us: int = 0
var t_pop_us: int = 0
var t_flow_us: int = 0
var steps: int = 0

var _ac_on := true
var _ac_init := false

const DcPowerWiringScript := preload("res://system_graph/dc_power_wiring.gd")


## Advance everything to `cursor` (one step past the previous call).
## Returns {soc, net, floor_kwh, ac} for failure detection and progress.
func step(cursor: float) -> Dictionary:
	steps += 1
	var t_solar0 := Time.get_ticks_usec()
	series.call("fill_forward_chunk", int(series.call("step_of", cursor)), 1 << 30)
	var s: Dictionary = series.call("sample_at", cursor)
	var soc := float(s.get("soc_kwh", 0.0))
	var net := float(s.get("solar_kw", 0.0)) + float(s.get("aux_kw", 0.0)) \
			- float(s.get("load_kw", 0.0)) - float(s.get("dc_kw", 0.0))
	var floor_kwh := float(solar.call("min_battery_kwh"))
	var ac := _ac_for(soc, floor_kwh)
	# The player's inverter switch (F-021 D4): switched off, nothing on AC.
	var inv_on_v: Variant = solar.get("inverter_switched_on")
	if inv_on_v != null and not bool(inv_on_v):
		ac = false
	if not auto_inverter_on:
		ac = false
	# F-021 Phase 2: the controller load terminals' low-voltage cut, stepped
	# on the same SOC (the evaluator reads it for the next step).
	var dcl_v: Variant = solar.get("dc_loads")
	if dcl_v is Dictionary and not ((dcl_v as Dictionary).get("terminals", []) as Array).is_empty():
		var cap_v: Variant = solar.get("BATTERY_CAPACITY_KWH")
		var cap := maxf(float(cap_v) if cap_v != null else 16.0, 1e-9)
		var cut_v: Variant = solar.get("render_lvd_cut")
		var cut: Dictionary = cut_v as Dictionary if cut_v is Dictionary else {}
		solar.set("render_lvd_cut", DcLedger.lvd_step(cut, soc / cap,
			(dcl_v as Dictionary)["terminals"] as Array))
	pot_solar_kwh += float(solar.call("evaluate_potential_solar_at", cursor)) * step_h
	t_solar_us += Time.get_ticks_usec() - t_solar0

	var t_pop0 := Time.get_ticks_usec()
	if bridge != null and bool(bridge.call("has_pop_driven")):
		var t := cursor - step_h
		# F-022: a step longer than one people substep bills the people's
		# demand AVERAGED over its substeps (each tick sets the habitat's
		# demand; the last one alone would leave most of the step's drinking
		# unbilled). One substep per step (Full's 1 minute) = as before.
		var multi := step_h > pop_substep_h + 1e-9
		var acc := {}
		while t < cursor - 1e-9:
			var sub := minf(pop_substep_h, cursor - t)
			t += sub
			bridge.call("tick_at", model, flow, main, t)
			if on_people_tick.is_valid():
				on_people_tick.call(t, sub)
			if multi:
				_accumulate_demand(acc, sub)
		if multi:
			_apply_mean_demand(acc, step_h)
	t_pop_us += Time.get_ticks_usec() - t_pop0

	if camp_power and gv != null and gv.has_method("_tick_camp_power"):
		gv.call("_tick_camp_power", cursor)
	# Living vehicles run their own house batteries (GraphSystems islands):
	# a render steps them too, so a replayed range carries their SOC.
	if camp_power and gv != null and gv.has_method("_tick_vehicle_power"):
		gv.call("_tick_vehicle_power", cursor)
	# F-061: a house with its own service (its timeline is a function of the clock; a
	# world with no such house returns at once).
	if camp_power and gv != null and gv.has_method("_tick_house_power"):
		gv.call("_tick_house_power", cursor)

	# The graph's automations over (cursor - step, cursor], in sim time.
	if automations != null and not automations.is_empty():
		_step_automations(cursor - step_h, cursor, s)

	var t_flow0 := Time.get_ticks_usec()
	# Control logic at this instant, before the resources move.
	if gv != null and gv.has_method("scada_logic_step"):
		if logic_step_h > 0.0 and logic_step_h < step_h - 1e-9:
			for tl in SimFidelity.grid_points(cursor - step_h, cursor, logic_step_h):
				gv.call("scada_logic_step", tl)
		else:
			gv.call("scada_logic_step", cursor)
	flow.call("render_step", cursor, step_h, ac)
	t_flow_us += Time.get_ticks_usec() - t_flow0
	if on_step.is_valid():
		on_step.call(cursor, step_h)

	if couple_dc_aux:
		var dc_kw := 0.0
		if model != null:
			dc_kw = float(DcPowerWiringScript.sum_graph_dc_generation_kw(model))
		var scene_aux_v: Variant = solar.get("current_aux_generation_kw")
		var scene_aux := float(scene_aux_v) if scene_aux_v != null else 0.0
		solar.set("render_aux_kw", maxf(scene_aux, 0.0) + maxf(dc_kw, 0.0))
		solar.set("render_ac_on", ac)

	if cache != null and bool(cache.call("capture_due", cursor)):
		var internal: Dictionary = flow.call("internal_state_snapshot") \
			if flow.has_method("internal_state_snapshot") else {}
		cache.call("capture", model, flow.call("conn_flow_snapshot"), cursor, internal)
	return {"soc": soc, "net": net, "floor_kwh": floor_kwh, "ac": ac,
		"tier": str(fidelity.get("tier", SimFidelity.FULL))}


## Build the graph's automations for a render / bake and pause the live
## engine (it would switch loads on the wall clock while sim time races).
func begin_automations() -> void:
	automations = AutomationSim.from_model(model) if model != null else null
	auto_inverter_on = true
	auto_actions = 0
	var tree: SceneTree = (main as Node).get_tree() if main is Node else null
	_live_engine = tree.root.get_node_or_null("AutomationEngine") if tree != null else null
	if _live_engine != null:
		_live_engine_was = _live_engine.is_processing()
		_live_engine.set_process(false)


func end_automations() -> void:
	if _live_engine != null and is_instance_valid(_live_engine):
		_live_engine.set_process(_live_engine_was)
	_live_engine = null


## The same context simkit builds (core/simkit/simkit_year.gd step 4).
func automation_context(t1: float, s: Dictionary) -> Dictionary:
	var numeric := {}
	var states := {}
	for it: Dictionary in model.get("items"):
		var ity := str(it.get("type", ""))
		var iid := str(it.get("id", ""))
		var sp: Dictionary = it.get("specs", {})
		var nm := str(sp.get("name", "")).strip_edges().to_lower().replace(" ", "_")
		if ity == "resource":
			var pct := clampf(float(sp.get("level", 0.0)), 0.0, 1.0) * 100.0
			numeric["tank.%s.level" % iid] = pct
			if not nm.is_empty():
				numeric["tank.%s.level" % nm] = pct
		elif ity in ["processor", "appliance", "acload"]:
			var v := "on" if str(sp.get("requested_state", sp.get("current_state", "off"))).to_lower() == "on" else "off"
			states["node.%s" % iid] = v
	var cap_v: Variant = solar.get("BATTERY_CAPACITY_KWH")
	var cap := maxf(float(cap_v) if cap_v != null else 16.0, 1e-9)
	var load_w := float(s.get("load_kw", 0.0)) * 1000.0
	numeric["sensor.battery_level"] = 100.0 * float(s.get("soc_kwh", 0.0)) / cap
	numeric["sensor.solar_power"] = float(s.get("solar_kw", 0.0)) * 1000.0
	numeric["sensor.load_power"] = load_w
	numeric["sensor.total_ac_load"] = load_w
	var t_out := AutomationSim.outdoor_temp_c(main.get("clock") as Object, t1)
	if is_finite(t_out):
		numeric[AutomationSim.OUTDOOR_TEMP_KEY] = t_out
	return {"numeric": numeric, "states": states,
		"sun": Vector2(6.0, 18.0), "weekday": AutomationSim.weekday_of(t1)}


func _step_automations(t0: float, t1: float, s: Dictionary) -> void:
	auto_actions += automations.step(t0, t1, automation_context(t1, s), _apply_auto)


## Spec writes only: the render puts every item's specs back at the end and
## the load proxies are left alone, so nothing a render did reaches play.
func _apply_auto(item_id: String, command: Variant) -> void:
	var it: Dictionary = model.call("get_item", item_id)
	if it.is_empty():
		return
	if str(it.get("type", "")) == "controller":
		match str(command):
			"turn_on": auto_inverter_on = true
			"turn_off": auto_inverter_on = false
			"toggle": auto_inverter_on = not auto_inverter_on
		return
	var sp: Dictionary = it.get("specs", {})
	var on := str(sp.get("requested_state", sp.get("current_state", "off"))).to_lower() == "on"
	match str(command):
		"turn_on": on = true
		"turn_off": on = false
		"toggle": on = not on
	sp["requested_state"] = "on" if on else "off"
	sp["current_state"] = sp["requested_state"]


func _accumulate_demand(acc: Dictionary, sub: float) -> void:
	var hd: Variant = flow.get("_habitat_demand")
	if not (hd is Dictionary):
		return
	for iid in (hd as Dictionary).keys():
		var rates: Variant = (hd as Dictionary)[iid]
		if not (rates is Dictionary):
			continue
		var a: Dictionary = acc.get(iid, {})
		for k in (rates as Dictionary).keys():
			var v: Variant = (rates as Dictionary)[k]
			if v is float or v is int:
				a[k] = float(a.get(k, 0.0)) + float(v) * sub
		acc[iid] = a


func _apply_mean_demand(acc: Dictionary, span: float) -> void:
	if span <= 0.0:
		return
	for iid in acc.keys():
		var hd: Dictionary = flow.get("_habitat_demand")
		var last: Dictionary = (hd.get(iid, {}) as Dictionary).duplicate()
		var a: Dictionary = acc[iid]
		for k in a.keys():
			last[k] = float(a[k]) / span
		flow.call("set_habitat_demand", str(iid), last)


## Pure form of SolarUI._apply_soc_hysteresis (the same thresholds SiteProjection
## uses): off once SOC reaches the shutdown %, on again at the resume %.
func _ac_for(soc: float, floor_kwh: float) -> bool:
	if ac_rule == AcRule.FLOOR:
		return soc > floor_kwh + 1e-4
	var cap_v: Variant = solar.get("BATTERY_CAPACITY_KWH")
	var cap := float(cap_v) if cap_v != null else 16.0
	var sd_v: Variant = solar.get("battery_soc_shutdown_pct")
	var rs_v: Variant = solar.get("battery_soc_resume_pct")
	var shutdown_kwh := cap * (float(sd_v) if sd_v != null else 10.0) / 100.0
	var resume_kwh := cap * (float(rs_v) if rs_v != null else 20.0) / 100.0
	if not _ac_init:
		var protect_v: Variant = solar.get("_soc_protect_active")
		_ac_on = not bool(protect_v) if protect_v != null else soc > shutdown_kwh + 1e-6
		_ac_init = true
	elif _ac_on and soc <= shutdown_kwh + 1e-6:
		_ac_on = false
	elif not _ac_on and soc >= resume_kwh - 1e-6:
		_ac_on = true
	return _ac_on


func report_line(label: String, span_h: float) -> String:
	return (I18n.f("{label}: {steps} steps over {span_h} h (solar {t_solar_us} ms, population {t_pop_us} ms, resources {t_flow_us} ms)", {"label": label, "steps": "%d" % steps, "span_h": "%.1f" % span_h, "t_solar_us": "%.0f" % (t_solar_us / 1000.0), "t_pop_us": "%.0f" % (t_pop_us / 1000.0), "t_flow_us": "%.0f" % (t_flow_us / 1000.0)}))
