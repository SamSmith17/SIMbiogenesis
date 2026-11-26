extends RefCounted

## F-008 Phase 0 (plans/LOCAL_AI_OPTIMIZER_PLAN.md): M1 batch cost, M4
## diagnose-by-hand, M6 processor switch in a copy. Read-only (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/bench/optimizer_batch_bench.gd -Label opt_bench -Timeout 1800
##
## M1: 1 baseline + 4 copies of the live graph (ExperimentWorld.from_graph +
## enable_flow, AbExperiment.make_run) over the next 7 days at 5-min and
## 15-min steps, with and without the copy's flow engine. Prints ms per
## step, ms per sim-day per variant, and the wall clock a 6 ms / 20 ms frame
## budget would need for the batch. OPTB_DAYS (default 7), OPTB_N (5).
## M4: weak spots of the baseline run, as a diagnose step would list them.
## M6: one processor switched off in a copy vs on: its run hours, demand.

const FRAME_MS := 16.7


func _now_abs(main: Node) -> float:
	return floorf(float(main.call("get_absolute_hours")))


func _worlds(graph: Dictionary, su: Node, clock: Object, host: Node, n: int, flow: bool) -> Array:
	var out: Array = []
	for _i in n:
		var w := ExperimentWorld.from_graph(graph, su, clock)
		if flow:
			w.enable_flow(host)
		out.append(w)
	return out


func _run_batch(tree: SceneTree, worlds: Array, bat: Dictionary, a: float, b: float,
		step: float, soc0: float) -> Dictionary:
	var runs: Array = []
	for w in worlds:
		runs.append(AbExperiment.make_run(w, bat, a, b, step, soc0))
	var per: Array = []
	for _r in runs:
		per.append(0.0)
	var total_us := 0
	var slice_t0 := Time.get_ticks_msec()
	var all_done := false
	while not all_done:
		all_done = true
		for i in runs.size():
			var r: ExperimentEnergyRun = runs[i]
			if r.is_done():
				continue
			var t0 := Time.get_ticks_usec()
			r.step_chunk(60)
			var d := Time.get_ticks_usec() - t0
			per[i] = float(per[i]) + d
			total_us += d
			all_done = all_done and r.is_done()
		if Time.get_ticks_msec() - slice_t0 > 200:
			await tree.process_frame
			slice_t0 = Time.get_ticks_msec()
	return {"runs": runs, "per_us": per, "total_us": total_us,
		"steps": (runs[0] as ExperimentEnergyRun).series.size()}


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var gv := main.find_child("SystemGraphView", true, false)
	var model: GraphModel = gv.get("model") if gv != null else null
	var su := CalibrationExperiment._find_solar_ui(main)
	var clock: Object = main.get("clock")
	if model == null or su == null or clock == null:
		print("optbench FAIL: no graph / solar / clock")
		return {"ok": false}
	# Let weather and forecast land.
	for _i in 120:
		await tree.process_frame
	var days := float(OS.get_environment("OPTB_DAYS")) if OS.get_environment("OPTB_DAYS") != "" else 7.0
	var n := int(OS.get_environment("OPTB_N")) if OS.get_environment("OPTB_N") != "" else 5
	var graph := model.serialize()
	var bat := ExperimentEvaluator.battery_of(su)
	var soc0 := float(su.get("battery_kwh_stored")) if su.get("battery_kwh_stored") != null else 0.5 * float(bat["cap_kwh"])
	var a := _now_abs(main)
	var b := a + 24.0 * days
	print("optbench: world items %d, conns %d, battery %.1f kWh at %.0f %%, span %.0f d, %d variants" % [
		model.items.size(), model.connections.size(), float(bat["cap_kwh"]),
		100.0 * soc0 / maxf(float(bat["cap_kwh"]), 1e-6), days, n])
	var baseline: Dictionary = {}
	var only := OS.get_environment("OPTB_ONLY")
	for step_min in ([] if only == "m6" else [5.0, 15.0]):
		for flow in [true, false]:
			var t_build := Time.get_ticks_usec()
			var worlds := _worlds(graph, su, clock, gv, n, flow)
			var build_ms := float(Time.get_ticks_usec() - t_build) / 1000.0
			var res: Dictionary = await _run_batch(tree, worlds, bat, a, b, step_min / 60.0, soc0)
			var total_ms := float(res["total_us"]) / 1000.0
			var steps := int(res["steps"])
			var per_variant_ms := total_ms / float(n)
			var ms_per_step := per_variant_ms / maxf(float(steps), 1.0)
			var ms_per_day := per_variant_ms / days
			var wall6 := total_ms / 6.0 * FRAME_MS / 1000.0
			var wall20 := total_ms / 20.0 * FRAME_MS / 1000.0
			print("optbench M1: step %2d min flow %-5s | build %.0f ms (%d worlds) | %d steps/variant | %.3f ms/step | %.0f ms per sim-day per variant | batch CPU %.1f s | wall @6ms %.0f s, @20ms %.0f s" % [
				int(step_min), str(flow), build_ms, n, steps, ms_per_step, ms_per_day,
				total_ms / 1000.0, wall6, wall20])
			if step_min == 5.0 and flow:
				var r0: ExperimentEnergyRun = res["runs"][0]
				var w0: ExperimentWorld = worlds[0]
				var en := ExperimentScore.energy(r0.series)
				en.merge(w0.resource_summary().get("totals", {}), true)
				baseline = {"series": r0.series, "energy": en, "resources": w0.resource_summary(),
					"log": w0.automations.log if w0.automations != null else []}
				# Spread: do the 5 identical copies agree? (determinism)
				var ends: Array = []
				for r in res["runs"]:
					ends.append("%.4f" % (r as ExperimentEnergyRun).end_soc_kwh())
				print("optbench M1: identical copies end SOC %s" % ", ".join(PackedStringArray(ends)))
	_diagnose(baseline)
	await _m6(tree, graph, su, clock, gv, bat, a, soc0)
	return {"ok": true}


## M4: what a diagnose step would list from one finished run.
func _diagnose(base: Dictionary) -> void:
	if base.is_empty():
		return
	var en: Dictionary = base["energy"]
	print("optbench M4: energy %s" % JSON.stringify({
		"demand_kwh": snappedf(float(en["demand_kwh"]), 0.01), "served_kwh": snappedf(float(en["served_kwh"]), 0.01),
		"unserved_kwh": snappedf(float(en["unserved_kwh"]), 0.01), "ac_off_h": snappedf(float(en["ac_off_h"]), 0.01),
		"curtailed_kwh": snappedf(float(en["curtailed_kwh"]), 0.01), "solar_kwh": snappedf(float(en["solar_kwh"]), 0.01),
		"soc_min_pct": snappedf(float(en["soc_min_pct"]), 0.1), "soc_end_pct": snappedf(float(en["soc_end_pct"]), 0.1),
		"cycles": snappedf(float(en["cycles"]), 0.01), "tank_empty_h": snappedf(float(en.get("tank_empty_h", 0.0)), 0.01),
		"machine_down_h": snappedf(float(en.get("machine_down_h", 0.0)), 0.01)}))
	var s: ExperimentSeries = base["series"]
	# AC-off spans and curtailed hours.
	var spans: Array = []
	var off_from := NAN
	var curt_h := 0.0
	var lo_i := -1
	var lo := INF
	for i in s.size():
		var ac := s.value("ac", i)
		var t := s.time_of(i)
		if ac < 0.5 and is_nan(off_from):
			off_from = t
		elif ac >= 0.5 and not is_nan(off_from):
			spans.append([off_from, t])
			off_from = NAN
		if s.value("raw_kw", i) - s.value("solar_kw", i) > 0.05:
			curt_h += s.step_h
		var soc := s.value("soc_kwh", i)
		if soc < lo:
			lo = soc
			lo_i = i
	if not is_nan(off_from):
		spans.append([off_from, s.time_of(s.size() - 1)])
	for sp in spans.slice(0, 10):
		var h0 := fmod(float(sp[0]), 24.0)
		print("optbench M4: AC off from day %.0f %02d:%02d for %.1f h" % [
			floorf((float(sp[0]) - s.start_abs) / 24.0), int(h0), int(fmod(h0, 1.0) * 60.0), float(sp[1]) - float(sp[0])])
	print("optbench M4: %d AC-off spans, %.1f h curtailed, lowest battery at +%.1f h" % [
		spans.size(), curt_h, s.time_of(maxi(lo_i, 0)) - s.start_abs])
	var res: Dictionary = base["resources"]
	for iid in res.get("tanks", {}):
		var tk: Dictionary = res["tanks"][iid]
		if float(tk["empty_h"]) > 0.0 or float(tk["min_pct"]) < 10.0:
			print("optbench M4: tank %s (%s) min %.0f %% empty %.1f h end %.0f %%" % [
				tk["name"], tk["resource"], float(tk["min_pct"]), float(tk["empty_h"]), float(tk["end_pct"])])
	for iid in res.get("machines", {}):
		var m: Dictionary = res["machines"][iid]
		if float(m["blocked_h"]) + float(m["starved_h"]) > 0.0:
			print("optbench M4: machine %s blocked %.1f h starved %.1f h running %.1f h" % [
				m["name"], float(m["blocked_h"]), float(m["starved_h"]), float(m["running_h"])])
	print("optbench M4: automation switches in the run: %d" % (base["log"] as Array).size())
	print("optbench M4: per-load energy available: no (series carries the site load only)")


## M6: a processor switched off in a copy stops its flow (and watts).
func _m6(tree: SceneTree, graph: Dictionary, su: Node, clock: Object, host: Node, bat: Dictionary,
		a: float, soc0: float) -> void:
	# OPTB_M6_ID names the machine; else the first switched-on processor that
	# draws power and is not a population (habitat-like) node.
	var pid := OS.get_environment("OPTB_M6_ID")
	var pname := pid
	for it in graph.get("items", []):
		var sp: Dictionary = (it as Dictionary).get("specs", {})
		if not pid.is_empty():
			if str(it.get("id", "")) == pid:
				pname = str(sp.get("name", pid))
			continue
		if str(it.get("type", "")) == "processor" and not FlowCtl.is_flowctl(it) \
				and not bool(sp.get("pop_driven", false)) \
				and float(sp.get("watts", sp.get("power_w", 0.0))) > 0.0 \
				and str(sp.get("requested_state", "on")).to_lower() != "off":
			pid = str(it["id"])
			pname = str(sp.get("name", pid))
			break
	if pid.is_empty():
		print("optbench M6: SKIP no switched-on processor on this world")
		return
	var off_graph: Dictionary = graph.duplicate(true)
	for it in off_graph["items"]:
		if str(it["id"]) == pid:
			it["specs"]["requested_state"] = "off"
	var w_on := ExperimentWorld.from_graph(graph, su, clock)
	w_on.enable_flow(host)
	var w_off := ExperimentWorld.from_graph(off_graph, su, clock)
	w_off.enable_flow(host)
	var res: Dictionary = await _run_batch(tree, [w_on, w_off], bat, a, a + 24.0, 5.0 / 60.0, soc0)
	var out: Array = []
	for i in 2:
		var w: ExperimentWorld = [w_on, w_off][i]
		var r: ExperimentEnergyRun = res["runs"][i]
		var m: Dictionary = w.resource_summary().get("machines", {}).get(pid, {})
		var en := ExperimentScore.energy(r.series)
		out.append({"run_h": float(m.get("running_h", 0.0)), "demand": float(en["demand_kwh"])})
	var ok: bool = float(out[1]["run_h"]) < 0.01 and float(out[0]["run_h"]) > float(out[1]["run_h"])
	print("optbench M6 %s: '%s' on: ran %.1f h, demand %.2f kWh | off: ran %.1f h, demand %.2f kWh" % [
		"PASS" if ok else "NOTE", pname, float(out[0]["run_h"]), float(out[0]["demand"]),
		float(out[1]["run_h"]), float(out[1]["demand"])])
