extends RefCounted

## F-021 Phase 0: how much does the missing inverter DC side matter?
##
## Runs the world's own year (SimkitYear: SolarUI's pure solar, GraphAcLoad,
## the flow engine, automations) once, and beside it steps SHADOW batteries
## off the same per-step inputs (SimkitYear.on_step), each with its own SOC
## and SolarUI's AC hysteresis:
##   base  — exactly the main run's battery (a sanity row: must equal it)
##   idle  — + the site inverters' idle draw while AC is on
##   inv   — + idle + the inverter's conversion loss (AC ÷ eff − AC)
##   full  — inv, and solar no longer carries the 0.93 inverter factor but
##           the charge controller's MPPT efficiency (decision D2)
## The shadows share the main run's loads (machines switch on the MAIN
## battery's AC state), so they are a first-order answer, not a re-sim.
##
## Sandbox, read-only:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/dc_energy_measure.gd -Label dc_measure -Timeout 3400
## Env: DCM_DAYS (365), DCM_YEAR (2025), DCM_STEP_MIN (6), DCM_EFF (0.93,
## the inverter efficiency at load when the preset has none), DCM_IDLE_W
## (override the presets' idle sum).
## Prints `dcmeasure …` lines; ends with one `dcmeasure result …` per variant.

const Site := preload("res://core/simkit/simkit_site.gd")
const Year := preload("res://core/simkit/simkit_year.gd")
const PV_SIDE_INVERTER_EFF := 0.93    # SolarUI.INVERTER_EFFICIENCY today
const MPPT_DEFAULT := 0.98             # estimate when a preset has none

var _sh: Dictionary = {}
var _cap := 1.0
var _ceff := 0.95
var _deff := 0.95
var _floor := 0.1
var _shut := 0.1
var _res := 0.2
var _idle_kw := 0.0
var _eff := 0.93
var _mppt := 0.98


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await tree.process_frame
	var sgv: Node = main.find_child("SystemGraphView", true, false)
	var solar: Node = main.find_child("SolarUI", true, false)
	if sgv == null or solar == null:
		print("dcmeasure: FAIL — no graph view / SolarUI")
		return {"ok": false}
	if bool(sgv.get("visible")) and sgv.has_method("close_graph_view"):
		sgv.call("close_graph_view")
	await _wait(tree, 1.0)
	var model: GraphModel = sgv.get("model")

	# The site's inverters (controllers on the site's own power system).
	var idle_w := 0.0
	var rated_w := 0.0
	var mppt := 0.0
	var eff_w := 0.0
	var n_ctrl := 0
	for it in GraphSystems.walk_site_power(model):
		if not (it is Dictionary) or str((it as Dictionary).get("type", "")) != "controller":
			continue
		var sp: Dictionary = (it as Dictionary).get("specs", {})
		n_ctrl += 1
		var r := float(sp.get("overload_watts", sp.get("max_ac_watts", 0.0)))
		idle_w += float(sp.get("idle_w", 0.0))
		rated_w += r
		mppt = maxf(mppt, float(sp.get("mppt_efficiency", 0.0)))
		eff_w += float(sp.get("inverter_efficiency", 0.0)) * r
		print("dcmeasure controller %s: name=%s preset=%s idle_w=%s rated_w=%.0f mppt=%s inv_eff=%s" % [
			str((it as Dictionary).get("id", "")), str(sp.get("name", "")), str(sp.get("controller_preset", "")),
			str(sp.get("idle_w", "—")), r, str(sp.get("mppt_efficiency", "—")), str(sp.get("inverter_efficiency", "—"))])
	if not OS.get_environment("DCM_IDLE_W").is_empty():
		idle_w = float(OS.get_environment("DCM_IDLE_W"))
	_idle_kw = idle_w / 1000.0
	_eff = (eff_w / rated_w) if eff_w > 0.0 and rated_w > 0.0 else float(OS.get_environment("DCM_EFF") if not OS.get_environment("DCM_EFF").is_empty() else "0.93")
	_mppt = mppt if mppt > 0.0 else MPPT_DEFAULT
	print("dcmeasure: %d site controllers; idle %.1f W, rated %.0f W, inverter eff %.3f%s, MPPT %.3f%s" % [
		n_ctrl, idle_w, rated_w, _eff, "" if eff_w > 0.0 else " (assumed)", _mppt, "" if mppt > 0.0 else " (assumed)"])

	var days := float(OS.get_environment("DCM_DAYS")) if not OS.get_environment("DCM_DAYS").is_empty() else 365.0
	var year := int(OS.get_environment("DCM_YEAR")) if not OS.get_environment("DCM_YEAR").is_empty() else 2025
	var step_min := float(OS.get_environment("DCM_STEP_MIN")) if not OS.get_environment("DCM_STEP_MIN").is_empty() else 6.0
	var start_abs := _abs_of(main, year, 1, 1, 0.0)
	await Site.ensure_weather(main, start_abs)
	var host: Node = sgv.get_node_or_null("GraphSimLoadHost")
	if host != null and host.has_method("refresh"):
		host.call("refresh")

	var y := Year.new()
	var err: String = y.begin(main, sgv, {"start_abs": start_abs, "days": days, "step_min": step_min, "start_soc": 0.8})
	if not err.is_empty():
		print("dcmeasure: FAIL — ", err)
		return {"ok": false}
	_cap = y.cap_kwh
	_ceff = y.ceff
	_deff = y.deff
	_floor = y.floor_kwh
	_shut = y.shutdown_kwh
	_res = y.resume_kwh
	for v in ["base", "idle", "inv", "full"]:
		_sh[v] = {"soc": y.soc, "ac_on": y.soc > _shut + 1e-6, "ac_off_h": 0.0, "events": 0,
			"min_pct": 100.0, "extra_kwh": 0.0, "load_kwh": 0.0, "solar_kwh": 0.0, "unserved_kwh": 0.0,
			"night_extra_kwh": 0.0}
	y.on_step = _on_step
	var d0: Dictionary = main.get("clock").call("abs_hours_to_date", start_abs)
	y.mark_weather_year(int(d0.get("year", 0)))
	print("dcmeasure: %.0f days from %04d-01-01, %.0f-min steps, battery %.2f kWh (floor %.2f, AC off %.2f / back %.2f)" % [
		days, year, step_min, _cap, _floor, _shut, _res])
	var t_wall := Time.get_ticks_msec()
	var last := 0.0
	while not y.done():
		var wy := y.weather_year_due()
		if wy != 0:
			await Site.ensure_weather(main, y.cursor + y.step_h)
			y.mark_weather_year(wy)
		y.step_chunk(240)
		await tree.process_frame
		if y.progress() - last >= 0.1:
			last = y.progress()
			print("dcmeasure: %3.0f %%  (%.0f s)  main %.0f %%  base %.0f %%  full %.0f %%" % [
				y.progress() * 100.0, (Time.get_ticks_msec() - t_wall) / 1000.0, 100.0 * y.soc / _cap,
				100.0 * float(_sh["base"]["soc"]) / _cap, 100.0 * float(_sh["full"]["soc"]) / _cap])
	y.finish()
	var main_soc := y.soc
	var main_off := float(y.energy["ac_off_h"])
	y.release()

	var ok := absf(float(_sh["base"]["soc"]) - main_soc) < 1e-3 \
		and absf(float(_sh["base"]["ac_off_h"]) - main_off) < 1e-3
	print("dcmeasure sanity: base shadow == main run (soc %.4f vs %.4f, AC off %.2f h vs %.2f h): %s" % [
		float(_sh["base"]["soc"]), main_soc, float(_sh["base"]["ac_off_h"]), main_off, "PASS" if ok else "FAIL"])
	var base: Dictionary = _sh["base"]
	var rows := {}
	for v in ["base", "idle", "inv", "full"]:
		var s: Dictionary = _sh[v]
		var row := {"battery_extra_kwh": s["extra_kwh"], "night_extra_kwh": s["night_extra_kwh"],
			"ac_off_h": s["ac_off_h"], "d_ac_off_h": float(s["ac_off_h"]) - float(base["ac_off_h"]),
			"ac_off_events": s["events"], "min_soc_pct": s["min_pct"],
			"load_served_kwh": s["load_kwh"], "solar_used_kwh": s["solar_kwh"],
			"unserved_kwh": s["unserved_kwh"], "end_soc_pct": 100.0 * float(s["soc"]) / _cap}
		rows[v] = row
		print("dcmeasure result %-4s: extra drawn %.1f kWh (%.1f at night) · AC off %.1f h (%+.1f h, %d times) · min %.1f %% · served %.0f kWh · unserved %.1f kWh · solar used %.0f kWh" % [
			v, float(row["battery_extra_kwh"]), float(row["night_extra_kwh"]), float(row["ac_off_h"]),
			float(row["d_ac_off_h"]), int(row["ac_off_events"]), float(row["min_soc_pct"]),
			float(row["load_served_kwh"]), float(row["unserved_kwh"]), float(row["solar_used_kwh"])])
	var label := str(harness.get("_shots_label")) if harness != null else "dc_measure"
	var dir := "user://screenshots/%s" % label
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var f := FileAccess.open("%s/dc_measure.json" % dir, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"idle_w": idle_w, "rated_w": rated_w, "eff": _eff, "mppt": _mppt,
			"days": days, "year": year, "cap_kwh": _cap, "rows": rows}, "  "))
		f.close()
	return {"ok": ok, "rows": rows}


## One step of every shadow battery, from the main run's inputs.
func _on_step(e: Dictionary) -> void:
	var dt := float(e["dt"])
	var solar0 := float(e["solar_kw"])
	var demand := float(e["demand_kw"])
	var aux := float(e["aux_kw"])
	var night := solar0 <= 1e-6
	for v in _sh.keys():
		var s: Dictionary = _sh[v]
		var on: bool = s["ac_on"]
		var ac := demand if on else 0.0
		var extra := 0.0
		var solar := solar0
		if on and v != "base":
			extra = _idle_kw
			if v == "inv" or v == "full":
				extra += ac / maxf(_eff, 0.05) - ac
		if v == "full":
			solar = solar0 * _mppt / PV_SIDE_INVERTER_EFF
		var load := ac + extra
		var soc := float(s["soc"])
		var headroom := maxf(_cap - soc, 0.0) / maxf(dt * _ceff, 1e-9)
		var used := minf(solar, maxf(load - aux + headroom, 0.0))
		soc = EnergyTimeline.step_soc(soc, used, aux, load, dt, _cap, _ceff, _deff, _floor)
		s["soc"] = soc
		s["extra_kwh"] = float(s["extra_kwh"]) + extra * dt
		if night:
			s["night_extra_kwh"] = float(s["night_extra_kwh"]) + extra * dt
		s["load_kwh"] = float(s["load_kwh"]) + ac * dt
		s["solar_kwh"] = float(s["solar_kwh"]) + used * dt
		if not on:
			s["ac_off_h"] = float(s["ac_off_h"]) + dt
			s["unserved_kwh"] = float(s["unserved_kwh"]) + demand * dt
		s["min_pct"] = minf(float(s["min_pct"]), 100.0 * soc / _cap)
		if on and soc <= _shut + 1e-6:
			s["ac_on"] = false
			s["events"] = int(s["events"]) + 1
		elif not on and soc >= _res - 1e-6:
			s["ac_on"] = true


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
