class_name OptimizerBatch
extends RefCounted

## Simulates several versions of the world (patches on one base graph) over
## several windows, a slice at a time: `step(budget_ms)` is called once a
## frame by the optimizer loop with the gate's budget and returns true when
## everything is done. Each run is an ExperimentWorld copy stepped by an
## ExperimentEnergyRun (AbExperiment.make_run), with per-load accounting, and
## with the copy's resource flow only when `flow` (Phase 0: the flow engine
## is ~99 % of the cost, so electrical-only candidates are screened without).
## Copies are built one per slice (a 280-node graph takes ~16 ms to copy).
## Nothing live is touched.
##
## result(): [{id, label, patch, windows: [{id, holdout, energy, loads,
## resources, log, series}]}] in the variants' order.

var variants: Array = []      # [{id, label, patch}]
var windows: Array = []       # OptimizerWindows
var step_h := 0.25
var flow := false
var _base: Dictionary = {}
var _su: Node = null
var _clock: Object = null
var _host: Node = null
var _bat: Dictionary = {}
var _now_kwh := 0.0
var _runs: Array = []         # [{vi, wi, world, run}] built so far
var _todo: Array = []         # [[vi, wi]] still to build
var _built_us := 0
var _step_us := 0


func setup(base_graph: Dictionary, variants_in: Array, windows_in: Array, step_hours: float,
		with_flow: bool, su: Node, clock: Object, host: Node, bat: Dictionary, now_kwh: float) -> void:
	_base = base_graph
	variants = variants_in
	windows = windows_in
	step_h = step_hours
	flow = with_flow
	_su = su
	_clock = clock
	_host = host
	_bat = bat
	_now_kwh = now_kwh
	_runs.clear()
	_todo.clear()
	for vi in variants.size():
		for wi in windows.size():
			_todo.append([vi, wi])


func total() -> int:
	return variants.size() * windows.size()


func is_done() -> bool:
	if not _todo.is_empty():
		return false
	for r in _runs:
		if not (r["run"] as ExperimentEnergyRun).is_done():
			return false
	return true


func progress() -> float:
	var n := total()
	if n == 0:
		return 1.0
	var f := 0.0
	for r in _runs:
		f += (r["run"] as ExperimentEnergyRun).progress()
	return f / float(n)


## Work for up to `budget_ms`. Returns is_done().
func step(budget_ms: float) -> bool:
	var t0 := Time.get_ticks_usec()
	var limit := int(maxf(budget_ms, 0.5) * 1000.0)
	while Time.get_ticks_usec() - t0 < limit:
		if not _todo.is_empty():
			_build_one()
			continue
		var any := false
		for r in _runs:
			var run: ExperimentEnergyRun = r["run"]
			if run.is_done():
				continue
			any = true
			var s0 := Time.get_ticks_usec()
			run.step_chunk(4 if flow else 60)
			_step_us += Time.get_ticks_usec() - s0
			if Time.get_ticks_usec() - t0 >= limit:
				break
		if not any:
			break
	return is_done()


func _build_one() -> void:
	var pair: Array = _todo.pop_front()
	var v: Dictionary = variants[int(pair[0])]
	var w: Dictionary = windows[int(pair[1])]
	var s0 := Time.get_ticks_usec()
	var g := OptimizerRule.apply_patch(_base, v.get("patch", {}))
	var world := ExperimentWorld.from_graph(g, _su, _clock)
	world.track_loads = true
	if flow:
		world.enable_flow(_host)
	var cap := float(_bat.get("cap_kwh", 16.0))
	var soc0 := OptimizerWindows.soc0_kwh(w, _now_kwh, cap)
	var run := AbExperiment.make_run(world, _bat, float(w["start_abs"]), float(w["end_abs"]), step_h, soc0)
	_runs.append({"vi": int(pair[0]), "wi": int(pair[1]), "world": world, "run": run})
	_built_us += Time.get_ticks_usec() - s0


func cpu_ms() -> float:
	return float(_built_us + _step_us) / 1000.0


func result() -> Array:
	var out: Array = []
	for v in variants:
		out.append({"id": str(v.get("id", "")), "label": str(v.get("label", "")),
			"patch": v.get("patch", {}), "windows": []})
	for wi in windows.size():
		for r in _runs:
			if int(r["wi"]) != wi:
				continue
			var w: Dictionary = windows[wi]
			var run: ExperimentEnergyRun = r["run"]
			var world: ExperimentWorld = r["world"]
			var e := AbExperiment.sim_entry(str(out[int(r["vi"])]["id"]), str(out[int(r["vi"])]["label"]), run, world,
				PackedFloat64Array([float(w["start_abs"]), float(w["end_abs"])]))
			(out[int(r["vi"])]["windows"] as Array).append({"id": str(w["id"]), "holdout": bool(w.get("holdout", false)),
				"energy": e["energy"], "loads": world.load_summary(), "resources": e["resources"],
				"log": e["automation_log"], "series": e["series"]})
	return out
