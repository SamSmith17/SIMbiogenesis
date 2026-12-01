extends RefCounted

## F-021 energy accuracy pin: the battery side of the simulation, hashed.
##
## flow_step_bench's pin covers tanks, wires and telemetry; it never steps
## the battery. This one does, from a fixed clock and a fixed state of
## charge, through the three paths the dashboard and the timeline read:
##   1. a 24 h sim pre-render (SystemGraphView.sim_renderer(), the Render
##      button's path), hashed over the live EnergyTimeline's soc / solar /
##      aux / load / raw channels minute by minute;
##   2. SiteProjection.project over 72 h with SolarUI's pure solar
##      evaluator and the loads' demand (the dashboard's "Ahead" lines);
##   3. SiteBalance.compute on a fixed snapshot (the Site balance card).
## Every F-021 phase must reproduce these hashes with the feature off, and
## with it on but neutral (idle 0, efficiency 1, PV factor as today).
##
## Sandbox, read-only:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/bench/dc_energy_pin.gd
## Env DCPIN_TAG names the run in the printed line (e.g. "off", "neutral").
## Prints `dcpin …` lines; the last is `dcpin hash <h> tag=<tag> …`.

const PIN_YEAR := 2026
const PIN_MONTH := 7
const PIN_DAY := 15
const PIN_HOUR := 10.0
const RENDER_H := 24.0
const PROJECT_H := 72.0
const START_SOC_FRAC := 0.5
const TIMEOUT_S := 300.0


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await tree.process_frame
	var sgv: Node = main.find_child("SystemGraphView", true, false)
	var solar: Node = main.find_child("SolarUI", true, false)
	if sgv == null or solar == null:
		print("dcpin: FAIL — no graph view / SolarUI")
		return {"ok": false}
	if bool(sgv.get("visible")) and sgv.has_method("close_graph_view"):
		sgv.call("close_graph_view")
	var ws: Node = main.get_node_or_null("/root/WeatherService")
	var t_wx := Time.get_ticks_msec()
	while ws != null and not bool(ws.call("has_data")) and Time.get_ticks_msec() - t_wx < 20000:
		await _wait(tree, 0.25)
	main.set("time_scale", 0.0)
	var start := _abs_of(main, PIN_YEAR, PIN_MONTH, PIN_DAY, PIN_HOUR)
	main.call("set_absolute_hours", start)
	await _wait(tree, 1.0)
	var model: GraphModel = sgv.get("model")
	var cap := float(solar.get("BATTERY_CAPACITY_KWH"))
	solar.call("reanchor_live_battery", cap * START_SOC_FRAC)
	await _wait(tree, 0.5)
	# The live tick may have moved the clock a sub-step; pin it again.
	main.call("set_absolute_hours", start)
	solar.call("reanchor_live_battery", cap * START_SOC_FRAC)
	await tree.process_frame
	var tag := OS.get_environment("DCPIN_TAG")
	if tag.is_empty():
		tag = "default"
	# DCPIN_DC: "" = the world as saved; "on" = the DC path on; "neutral" =
	# on but with no inverter cost and the old PV factor (must equal "off").
	var mode := OS.get_environment("DCPIN_DC")
	if mode == "on" or mode == "neutral" or mode == "off":
		solar.set("dc_neutral_for_test", mode == "neutral")
		solar.call("set_energy_dc_path", mode != "off")
		if sgv.has_method("_sync_solar_ui_from_graph"):
			sgv.call("_sync_solar_ui_from_graph")
		main.call("set_absolute_hours", start)
		solar.call("reanchor_live_battery", cap * START_SOC_FRAC)
		await tree.process_frame
	print("dcpin mode: dc path %s, neutral %s, inverter %s" % [str(solar.get("energy_dc_path")),
		str(solar.get("dc_neutral_for_test")), JSON.stringify(solar.call("ledger_inverter"))])

	# 1. The pre-render.
	var sr: Node = sgv.call("sim_renderer")
	var res: Dictionary = sr.call("start", start + RENDER_H)
	if not bool(res.get("ok", false)):
		print("dcpin: FAIL — render refused: %s" % str(res.get("why", "")))
		return {"ok": false}
	var t0 := Time.get_ticks_msec()
	while bool(sr.call("is_active")):
		await _wait(tree, 0.1)
		if float(Time.get_ticks_msec() - t0) / 1000.0 > TIMEOUT_S:
			sr.call("cancel")
			print("dcpin: FAIL — render did not finish")
			return {"ok": false}
	var et: Object = solar.get("energy_timeline")
	var r_start := float(res.get("start", start))
	var parts: PackedStringArray = []
	var e_load := 0.0
	var e_solar := 0.0
	var e_aux := 0.0
	var n := int(RENDER_H * 60.0)
	for i in n + 1:
		var s: Dictionary = et.call("sample_at", r_start + float(i) / 60.0)
		parts.append("%.6f|%.6f|%.6f|%.6f|%.6f" % [float(s.get("soc_kwh", 0.0)), float(s.get("solar_kw", 0.0)),
			float(s.get("aux_kw", 0.0)), float(s.get("load_kw", 0.0)), float(s.get("raw_kw", 0.0))])
	e_load = float(et.call("integrate_channel", r_start, r_start + RENDER_H, "load"))
	e_solar = float(et.call("integrate_channel", r_start, r_start + RENDER_H, "solar"))
	e_aux = float(et.call("integrate_channel", r_start, r_start + RENDER_H, "aux"))
	var e_dc := float(et.call("integrate_channel", r_start, r_start + RENDER_H, "dc"))
	print("dcpin render dc: inverter %.3f kWh over the render" % e_dc)
	var soc_end := float((et.call("sample_at", r_start + RENDER_H) as Dictionary).get("soc_kwh", NAN))
	var h_render := "\n".join(parts).sha256_text().substr(0, 16)
	print("dcpin render: %.0f h from abs_h %.4f in %.1f s; solar %.3f kWh, aux %.3f kWh, load %.3f kWh, soc %.3f -> %.3f kWh; hash %s" % [
		RENDER_H, r_start, float(Time.get_ticks_msec() - t0) / 1000.0, e_solar, e_aux, e_load,
		cap * START_SOC_FRAC, soc_end, h_render])

	# 2. The forward projection, the dashboard's inputs.
	var demand := GraphAcLoad.demand_watts(model) / 1000.0
	var aux := float(solar.get("current_graph_dc_kw")) + float(solar.get("current_aux_generation_kw"))
	var fn := func(abs_h: float) -> Dictionary:
		return {"solar_kw": float(solar.call("evaluate_solar_at", abs_h)), "aux_kw": aux, "load_kw": demand}
	var sd := float(solar.get("battery_soc_shutdown_pct"))
	var rs := float(solar.get("battery_soc_resume_pct"))
	var p := SiteProjection.project(start, PROJECT_H, 1.0, fn, cap, cap * START_SOC_FRAC, 0.95, 0.95, sd, rs,
		solar.call("ledger_inverter"), solar.get("dc_loads"))
	var proj_txt := "%.6f|%.6f|%.6f|%.6f|%.6f|%.6f|%.4f|%.4f" % [float(p["soc_end"]), float(p["soc_min"]),
		float(p["solar_kwh"]), float(p["aux_kwh"]), float(p["served_kwh"]), float(p["unserved_kwh"]),
		float(p["ac_off_h"]), float(p["full_h"])]
	var h_proj := proj_txt.sha256_text().substr(0, 16)
	print("dcpin projection: %.0f h, demand %.3f kW, aux %.3f kW: soc end %.3f, min %.3f, served %.2f kWh, unserved %.2f kWh, AC off %.1f h; hash %s" % [
		PROJECT_H, demand, aux, float(p["soc_end"]), float(p["soc_min"]), float(p["served_kwh"]),
		float(p["unserved_kwh"]), float(p["ac_off_h"]), h_proj])

	# 3. Site balance on a fixed snapshot (the render's first minute).
	var s0: Dictionary = et.call("sample_at", r_start)
	var snap := {"solar_kw": float(s0.get("solar_kw", 0.0)), "graph_dc_kw": 0.0,
		"aux_kw": float(s0.get("aux_kw", 0.0)), "load_kw": float(s0.get("load_kw", 0.0)),
		"stored_kwh": cap * START_SOC_FRAC, "cap_kwh": cap, "floor_pct": sd, "demand_kw": demand,
		"inv_dc_kw": float(s0.get("dc_kw", 0.0))}
	var bal := SiteBalance.compute(GraphNesting.walk_items(model, "root"), snap)
	var h_bal := JSON.stringify(SiteBalance.lines(bal)).sha256_text().substr(0, 16)
	print("dcpin balance: %d lines; hash %s" % [SiteBalance.lines(bal).size(), h_bal])

	var h := (h_render + h_proj + h_bal).sha256_text().substr(0, 16)
	print("dcpin hash %s tag=%s render=%s projection=%s balance=%s" % [h, tag, h_render, h_proj, h_bal])
	return {"ok": true, "hash": h, "render": h_render, "projection": h_proj, "balance": h_bal}


## Absolute hours of a calendar instant, through the clock's own conversion.
func _abs_of(main: Node, yr: int, mo: int, dy: int, hr: float) -> float:
	var clock: Object = main.get("clock")
	var cur := float(main.call("get_absolute_hours"))
	var lo := cur - 24.0 * 800.0
	var hi := cur + 24.0 * 800.0
	var want := yr * 10000 + mo * 100 + dy
	for i in 64:
		var mid := (lo + hi) * 0.5
		var d: Dictionary = clock.call("abs_hours_to_date", mid)
		var key := int(d.get("year", 0)) * 10000 + int(d.get("month", 0)) * 100 + int(d.get("day", 0))
		if key < want or (key == want and float(d.get("day_time", 0.0)) < hr):
			lo = mid
		else:
			hi = mid
	return snappedf(hi, 1.0 / 3600.0)


func _wait(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s, true, false, true).timeout
