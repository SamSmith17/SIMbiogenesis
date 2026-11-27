extends RefCounted

## F-022 slice 1 measurement: what each EXISTING simple / complex switch costs
## and how much it changes the answer. Not a selftest.
##
## Part A, the pre-render (SimRenderer, the same stepper the challenge bake
## uses) over FID_SPAN_H sim-hours from the world's playhead, once per variant:
##   base      the world as saved
##   no_shade  the placed panels' per-instant shade rays switched off
##   rates     every pop-driven habitat billed at its preset rates (no people)
## Per variant: wall ms and the stepper's solar / population / resources ms,
## then the answer: battery min / end %, solar and load kWh, hours with AC off,
## every tank's end level.
##
## Part B, the flow engine alone at 1 / 5 / 15 / 60-minute steps over the same
## span (render_step), each against the 1-minute run's tank ends.
##
## Part C, the live tick: PerfMonitor sections for 8 s at 60x with SolarUI's
## high-accuracy switch off and on (the render path above always uses the
## accurate model; this switch only touches the live first-person tick).
##
## Sandbox only:
##   tools\harness.ps1 -World walton -RunScript res://tools/diag/fidelity_measure.gd -Timeout 2400
## Env: FID_SPAN_H (default 48), FID_SKIP=A,B,C to skip parts.
## Prints `fidmeasure …` lines.

const SECTIONS := ["flow_engine", "npc_population", "crowd_sim", "crowd_render",
	"npc_host", "solar_ui", "sui_solar", "gv_dc_throttle", "water_poll", "gv_elements",
	"scada_hub", "camp_power"]


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await tree.process_frame
	var gv: Node = main.find_child("SystemGraphView", true, false)
	var solar: Node = main.find_child("SolarUI", true, false)
	if gv == null or solar == null:
		return {"ok": false, "why": "no graph view / SolarUI"}
	if bool(gv.get("visible")) and gv.has_method("close_graph_view"):
		gv.call("close_graph_view")
	main.set("time_scale", 0.0)
	await _wait(tree, 1.0)
	var span := float(OS.get_environment("FID_SPAN_H")) if OS.get_environment("FID_SPAN_H") != "" else 48.0
	var skip := OS.get_environment("FID_SKIP").split(",")
	if OS.get_environment("FID_FESTIVAL") == "1" and main.has_method("open_festival_mode"):
		main.call("open_festival_mode")
		# Let the camps stamp, people spawn and the tiers settle.
		main.set("time_scale", 60.0 / 3600.0)
		await _wait(tree, 20.0)
		main.set("time_scale", 0.0)
		await _wait(tree, 1.0)
		print("fidmeasure: festival mode on")
	var model: Object = gv.get("model")
	var flow: Object = gv.call("resource_flow_engine")
	var t0_abs := float(main.call("get_absolute_hours"))
	var tanks := _tank_ids(model)
	var habs := _pop_habitats(model)
	print("fidmeasure: %d items, %d tanks, %d pop-driven habitats, span %.0f h from abs %.2f" % [
		(model.get("items") as Array).size(), tanks.size(), habs.size(), span, t0_abs])

	var results := {}
	if not ("A" in skip):
		var base := await _render_variant(main, gv, solar, flow, model, tanks, t0_abs, span, "base")
		results["base"] = base
		# no_shade
		var recv: Array = (solar.get("_pv_shade_receivers") as Array).duplicate(true)
		var wmp := float(solar.get("_pv_shade_total_wmp"))
		if not recv.is_empty():
			solar.call("set_graph_pv_shade", [], 0.0)
			results["no_shade"] = await _render_variant(main, gv, solar, flow, model, tanks, t0_abs, span, "no_shade")
			solar.call("set_graph_pv_shade", recv, wmp)
		else:
			print("fidmeasure no_shade: skipped (no placed panels are shade receivers)")
		# light: everyone in the light crowd tier (Part D)
		if not habs.is_empty() and not ("D" in skip):
			var bridge_d: Object = gv.call("npc_population_bridge")
			var before := _tier_counts(bridge_d)
			var keep := NpcDisplayPrefs.full_sim()
			NpcDisplayPrefs.set_full_sim(1)
			main.set("time_scale", 60.0 / 3600.0)
			await _wait(tree, 6.0)
			main.set("time_scale", 0.0)
			await _wait(tree, 0.5)
			var after := _tier_counts(bridge_d)
			print("fidmeasure light: camps full/light before %s, after %s" % [str(before), str(after)])
			results["light"] = await _render_variant(main, gv, solar, flow, model, tanks, t0_abs, span, "light")
			NpcDisplayPrefs.set_full_sim(keep)
			main.set("time_scale", 60.0 / 3600.0)
			await _wait(tree, 6.0)
			main.set("time_scale", 0.0)
			await _wait(tree, 0.5)
		# rates
		if not habs.is_empty():
			for h in habs:
				((h as Dictionary)["specs"] as Dictionary)["pop_driven"] = false
			var bridge: Object = gv.call("npc_population_bridge")
			results["rates"] = await _render_variant(main, gv, solar, flow, model, tanks, t0_abs, span, "rates")
			for h in habs:
				((h as Dictionary)["specs"] as Dictionary)["pop_driven"] = true
			if bridge != null and bridge.has_method("notify_world_changed"):
				bridge.call("notify_world_changed")
		for k in results.keys():
			if k != "base":
				_compare(str(k), base, results[k], tanks, model)

	if not ("C" in skip):
		await _live(main, solar, tree, false)
		await _live(main, solar, tree, true)
		await _live(main, solar, tree, bool(solar.get("_high_accuracy_physics")))

	if not ("E" in skip):
		_greenhouse_cadence(main, model)
	if not ("G" in skip):
		_logic_cost(gv, t0_abs)
	if not ("B" in skip):
		_flow_steps(main, gv, flow, model, tanks, t0_abs, span)
	return {"ok": true}


func _tier_counts(bridge: Object) -> Dictionary:
	var out := {"full": 0, "light": 0}
	if bridge == null:
		return out
	var t_v: Variant = bridge.get("_tiers")
	if t_v is Dictionary:
		for k in (t_v as Dictionary).keys():
			var v := str((t_v as Dictionary)[k])
			if v == str(CrowdFocus.TIER_FULL):
				out["full"] = int(out["full"]) + 1
			else:
				out["light"] = int(out["light"]) + 1
	return out


## Part E: the greenhouse climate at coarser cadences, pure (GreenhouseClimate
## over the site's weather table), against a 1-minute reference: four weeks,
## one per season. Also how a call splits between the sun gains and the air.
func _greenhouse_cadence(main: Node, model: Object) -> void:
	var d: Dictionary = {}
	var yaw := 0.0
	for it in model.get("items") as Array:
		var sp: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
		if sp.get("gh_spec", null) is Dictionary:
			d = GreenhouseDesign.solve(sp["gh_spec"])
			yaw = float(sp.get("gh_yaw", 0.0))
			break
	if d.is_empty():
		print("fidmeasure greenhouse: skipped (no greenhouse on this world)")
		return
	var lat := float(main.get("latitude"))
	var lon := float(main.get("longitude"))
	var ws: Object = main.get_node_or_null("/root/WeatherService")
	var tbl: Dictionary = GreenhouseYear.weather_table(lat, lon, ws)
	var m := GreenhouseClimate.model(d, {"yaw_deg": yaw, "monthly_c": tbl["monthly_c"]})
	var data: PackedFloat32Array = tbl["data"]
	var cols := int(GreenhouseYear.COLS)
	var clk := CelestialClock.new()
	clk.latitude = lat
	clk.longitude = lon
	var year := int(tbl.get("year", GreenhouseYear.DEFAULT_YEAR))
	var weeks := [14, 105, 196, 287]   # mid Jan / Apr / Jul / Oct (day of year, 0-based)
	var cadences := [1.0, 5.0, 15.0, 60.0]
	# per cadence: [t_air hourly arrays per week], power kWh, vent h, ms
	var res := {}
	for cad in cadences:
		var h: float = float(cad) / 60.0
		var series_all: Array = []
		var kwh := 0.0
		var vent_h := 0.0
		var calls := 0
		var us0 := Time.get_ticks_usec()
		for w0 in weeks:
			var st := GreenhouseClimate.initial_state(m, data[int(w0) * 24 * cols], data[int(w0) * 24 * cols + 1], float(w0))
			var hourly := PackedFloat32Array()
			var n := int(round(7.0 * 24.0 / h))
			var t := 0.0
			for k in n:
				t += h
				var dd := int(w0) + int(floor((t - 1e-9) / 24.0))
				var hr := fmod(t - 1e-9, 24.0)
				var hi := clampi(int(hr), 0, 23)
				var i0 := (dd * 24 + hi) * cols
				var md := GreenhouseYear.month_day(dd)
				var jd := clk._julian_day_utc_for(year, md.x, md.y, hr)
				var sp := SolarPosition.get_position(lat, lon, jd)
				var el := float(sp.get("elevation_deg", -10.0))
				var real := data[i0 + 6] > 0.5
				var cloud := data[i0 + 4]
				var ghi := float(data[i0 + 3]) if real else SolarIrradiance._clear_sky_ghi_wm2(el, cloud, SolarIrradiance.AOD_BASELINE)
				if el < SolarIrradiance.HORIZON_CUTOFF_DEG:
					ghi = 0.0
				var inp := {"t_out": data[i0], "rh_out": data[i0 + 1], "wind": data[i0 + 2], "ghi": ghi,
					"cloud": cloud, "sun_az": float(sp.get("azimuth_deg", 180.0)), "sun_el": el,
					"rain_mmh": data[i0 + 5], "doy": float(dd), "hour": hr, "abs_h": float(dd) * 24.0 + hr,
					"has_real": real, "lai": GreenhouseCrops.LAI_FULL}
				var o := GreenhouseClimate.step(m, st, inp, h)
				calls += 1
				kwh += float(o["power_w"]) * h / 1000.0
				if float(o["vent"]) > 0.02:
					vent_h += h
				# sample on whole hours
				if absf(fmod(t + 1e-6, 1.0)) < h * 0.5 + 1e-6:
					hourly.append(float(o["t_air"]))
			series_all.append(hourly)
		var ms := (Time.get_ticks_usec() - us0) / 1000.0
		res[cad] = {"series": series_all, "kwh": kwh, "vent_h": vent_h, "ms": ms, "calls": calls}
	var ref: Dictionary = res[1.0]
	for cad in cadences:
		var r: Dictionary = res[cad]
		var se := 0.0
		var worst := 0.0
		var n_pts := 0
		var worst_week := 0
		for wi in weeks.size():
			var a: PackedFloat32Array = (ref["series"] as Array)[wi]
			var b: PackedFloat32Array = (r["series"] as Array)[wi]
			for k in mini(a.size(), b.size()):
				var e := float(b[k]) - float(a[k])
				se += e * e
				n_pts += 1
				if absf(e) > worst:
					worst = absf(e)
					worst_week = wi
		var rmse := sqrt(se / maxf(float(n_pts), 1.0))
		print("fidmeasure greenhouse %2.0f min: %d calls in %.0f ms (%.3f ms/call) · t_air RMSE %.2f °C worst %.2f °C (week %d) · power %.1f kWh (%+.1f %%) · vent %.0f h (%+.0f h)" % [
			float(cad), int(r["calls"]), float(r["ms"]), float(r["ms"]) / maxf(float(r["calls"]), 1.0),
			rmse, worst, worst_week, float(r["kwh"]), _pct(float(r["kwh"]), float(ref["kwh"])),
			float(r["vent_h"]), float(r["vent_h"]) - float(ref["vent_h"])])
	# Where one call goes: the sun gains (one PvLabShading.poa per glazing bin) vs the rest.
	var st2 := GreenhouseClimate.initial_state(m, 20.0, 50.0, 180.0)
	var inp_sun := {"t_out": 25.0, "rh_out": 40.0, "wind": 2.0, "ghi": 800.0, "cloud": 0.1, "sun_az": 180.0,
		"sun_el": 60.0, "rain_mmh": 0.0, "doy": 180.0, "hour": 12.0, "abs_h": 4332.0, "has_real": true, "lai": 3.0}
	var inp_dark := inp_sun.duplicate()
	inp_dark["ghi"] = 0.0
	inp_dark["sun_el"] = -20.0
	var n_t := 400
	var u0 := Time.get_ticks_usec()
	for i in n_t:
		GreenhouseClimate.step(m, st2, inp_sun, 1.0 / 60.0)
	var t_sun := (Time.get_ticks_usec() - u0) / 1000.0 / n_t
	u0 = Time.get_ticks_usec()
	for i in n_t:
		GreenhouseClimate.step(m, st2, inp_dark, 1.0 / 60.0)
	var t_dark := (Time.get_ticks_usec() - u0) / 1000.0 / n_t
	print("fidmeasure greenhouse call: %.3f ms in sun, %.3f ms in the dark (sun gains ~%.3f ms, %d glazing bins)" % [
		t_sun, t_dark, t_sun - t_dark, (m["bins"] as Array).size()])


## Part G: what one control-logic pass costs.
func _logic_cost(gv: Node, t0: float) -> void:
	if not gv.has_method("scada_logic_step"):
		return
	var n := 200
	gv.call("_begin_sim_writes")
	var u0 := Time.get_ticks_usec()
	for i in n:
		gv.call("scada_logic_step", t0 + float(i) / 60.0)
	var ms := (Time.get_ticks_usec() - u0) / 1000.0
	gv.call("_end_sim_writes")
	var hub: Object = gv.call("scada_hub") if gv.has_method("scada_hub") else null
	var nb := (hub.call("logic_blocks") as Array).size() if hub != null and hub.has_method("logic_blocks") else -1
	print("fidmeasure logic: %d blocks · %.4f ms per scada_logic_step" % [nb, ms / n])


func _render_variant(main: Node, gv: Node, solar: Node, flow: Object, model: Object,
		tanks: Array, t0: float, span: float, label: String) -> Dictionary:
	var tree := main.get_tree()
	main.call("set_absolute_hours", t0)
	await tree.process_frame
	var r: Node = gv.call("sim_renderer")
	if r.has_method("invalidate_all"):
		r.call("invalidate_all")
	await tree.process_frame
	var ok: Dictionary = r.call("start", t0 + span)
	if not bool(ok.get("ok", false)):
		print("fidmeasure %s: render refused: %s" % [label, str(ok.get("why", ""))])
		return {}
	var w0 := Time.get_ticks_msec()
	var times := {}
	while bool(r.call("is_active")):
		var st: Object = r.get("_stepper")
		if st != null:
			times = {"solar": float(st.get("t_solar_us")) / 1000.0,
				"pop": float(st.get("t_pop_us")) / 1000.0,
				"flow": float(st.get("t_flow_us")) / 1000.0, "steps": int(st.get("steps"))}
		await tree.process_frame
	var wall := Time.get_ticks_msec() - w0
	var tl: Object = solar.get("energy_timeline")
	var cap := float(solar.get("BATTERY_CAPACITY_KWH"))
	var soc_min := INF
	var solar_kwh := 0.0
	var load_kwh := 0.0
	var ac_off_h := 0.0
	var dt := 0.25
	var t := t0 + dt
	var soc_end := 0.0
	var sd_v: Variant = solar.get("battery_soc_shutdown_pct")
	var sd := float(sd_v) if sd_v != null else 10.0
	while t <= t0 + span + 1e-6:
		var s: Dictionary = tl.call("sample_at", t)
		var soc := float(s.get("soc_kwh", 0.0)) / maxf(cap, 1e-9) * 100.0
		soc_min = minf(soc_min, soc)
		soc_end = soc
		solar_kwh += float(s.get("solar_kw", 0.0)) * dt
		load_kwh += float(s.get("load_kw", 0.0)) * dt
		if soc <= sd + 0.5:
			ac_off_h += dt
		t += dt
	# tank ends: seek the live tank timelines to the render's end, read, back.
	gv.call("_begin_sim_writes")
	flow.call("seek_all_tanks", t0 + span)
	var ends := {}
	for iid in tanks:
		var it: Dictionary = model.call("get_item", str(iid))
		ends[iid] = float((it.get("specs", {}) as Dictionary).get("level", 0.0))
	flow.call("seek_all_tanks", t0)
	gv.call("_end_sim_writes")
	var out := {"wall_ms": wall, "times": times, "soc_min": soc_min, "soc_end": soc_end,
		"solar_kwh": solar_kwh, "load_kwh": load_kwh, "ac_off_h": ac_off_h, "tanks": ends}
	print("fidmeasure %s: wall %d ms · %d steps · solar %.0f ms · people %.0f ms · resources %.0f ms" % [
		label, wall, int(times.get("steps", 0)), float(times.get("solar", 0.0)),
		float(times.get("pop", 0.0)), float(times.get("flow", 0.0))])
	print("fidmeasure %s: battery min %.1f %% end %.1f %% · solar %.1f kWh · load %.1f kWh · AC off ~%.1f h" % [
		label, soc_min, soc_end, solar_kwh, load_kwh, ac_off_h])
	return out


func _compare(label: String, a: Dictionary, b: Dictionary, tanks: Array, model: Object) -> void:
	if a.is_empty() or b.is_empty():
		return
	var worst := 0.0
	var worst_id := ""
	var moved := 0
	for iid in tanks:
		var d := absf(float((b["tanks"] as Dictionary).get(iid, 0.0)) - float((a["tanks"] as Dictionary).get(iid, 0.0)))
		if d > 0.005:
			moved += 1
		if d > worst:
			worst = d
			worst_id = str(iid)
	var name := str((model.call("get_item", worst_id) as Dictionary).get("name", worst_id)) if worst_id != "" else ""
	print("fidmeasure %s vs base: wall %+.0f %% · battery min %+.1f pt end %+.1f pt · solar %+.1f %% · load %+.1f %% · AC off %+.1f h · %d of %d tanks moved >0.5 pt, worst %.1f pt (%s)" % [
		label, _pct(float(b["wall_ms"]), float(a["wall_ms"])),
		float(b["soc_min"]) - float(a["soc_min"]), float(b["soc_end"]) - float(a["soc_end"]),
		_pct(float(b["solar_kwh"]), float(a["solar_kwh"])), _pct(float(b["load_kwh"]), float(a["load_kwh"])),
		float(b["ac_off_h"]) - float(a["ac_off_h"]), moved, tanks.size(), worst * 100.0, name])


func _flow_steps(main: Node, gv: Node, flow: Object, model: Object, tanks: Array,
		t0: float, span: float) -> void:
	var ref := {}
	gv.set("_history_suppress", true)
	gv.set("_sim_bulk_update", true)
	gv.call("set_ambient_flow_suspended", true)
	var start_specs := {}
	for iid in tanks:
		start_specs[iid] = ((model.call("get_item", str(iid)) as Dictionary).get("specs", {}) as Dictionary).duplicate(true)
	for step_min in [1.0, 5.0, 15.0, 60.0]:
		for iid in tanks:
			model.call("update_item", str(iid), {"specs": (start_specs[iid] as Dictionary).duplicate(true)})
		main.call("set_absolute_hours", t0)
		if flow.has_method("clear_timelines"):
			flow.call("clear_timelines")
		var h: float = step_min / 60.0
		var n := int(round(span / h))
		var us0 := Time.get_ticks_usec()
		var t := t0
		for i in n:
			t += h
			flow.call("render_step", t, h, true)
		var ms := (Time.get_ticks_usec() - us0) / 1000.0
		var ends := {}
		for iid in tanks:
			ends[iid] = float(((model.call("get_item", str(iid)) as Dictionary).get("specs", {}) as Dictionary).get("level", 0.0))
		if step_min == 1.0:
			ref = ends
			print("fidmeasure flow %2.0f min: %d steps in %.0f ms (%.2f ms/step)" % [step_min, n, ms, ms / n])
		else:
			var worst := 0.0
			var moved := 0
			for iid in tanks:
				var d := absf(float(ends[iid]) - float(ref.get(iid, 0.0)))
				worst = maxf(worst, d)
				if d > 0.005:
					moved += 1
			print("fidmeasure flow %2.0f min: %d steps in %.0f ms (%.2f ms/step) · %d of %d tanks off the 1-min run by >0.5 pt, worst %.1f pt" % [
				step_min, n, ms, ms / n, moved, tanks.size(), worst * 100.0])
	gv.set("_history_suppress", false)
	gv.set("_sim_bulk_update", false)
	gv.call("set_ambient_flow_suspended", false)


func _live(main: Node, solar: Node, tree: SceneTree, high: bool) -> void:
	var pm: Node = main.get_node_or_null("/root/PerfMonitor")
	if pm == null:
		return
	solar.set("_high_accuracy_physics", high)
	pm.call("set_enabled", true)
	main.set("time_scale", 60.0 / 3600.0)
	await _wait(tree, 2.0)
	var acc := {}
	var frames: Array = []
	var n := 80
	for i in n:
		await _wait(tree, 0.1)
		var snap: Dictionary = pm.call("snapshot")
		var sec: Dictionary = snap.get("sections_ms", {}) as Dictionary
		for k in sec.keys():
			acc[str(k)] = float(acc.get(str(k), 0.0)) + float(sec[k])
		frames.append(float(snap.get("frame_ms", 0.0)))
	main.set("time_scale", 0.0)
	frames.sort()
	var parts: PackedStringArray = []
	for k in SECTIONS:
		if acc.has(k):
			parts.append("%s %.2f" % [k, float(acc[k]) / n])
	print("fidmeasure live 60x high_accuracy=%s: frame median %.1f ms · %s" % [
		str(high), float(frames[frames.size() / 2]), " · ".join(parts)])


func _tank_ids(model: Object) -> Array:
	var out: Array = []
	for it in GraphNesting.walk_items(model, "root"):
		if str((it as Dictionary).get("type", "")) == "resource":
			out.append(str((it as Dictionary).get("id", "")))
	return out


func _pop_habitats(model: Object) -> Array:
	var out: Array = []
	for it in GraphNesting.walk_items(model, "root"):
		var sp: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
		if bool(sp.get("pop_driven", false)):
			out.append(it)
	return out


func _pct(b: float, a: float) -> float:
	return (b - a) / absf(a) * 100.0 if absf(a) > 1e-9 else 0.0


func _wait(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s, true, false, true).timeout
