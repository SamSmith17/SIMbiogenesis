extends RefCounted

## F-021 Phase 2 on a real world (sandbox, edits the graph in memory): loads
## that run off the battery bank on DC.
##  1. A 12 V router on a DC-DC converter (87 %) from the site bank and LED
##     lights on a charge controller's load output (cut at 30 %, back at 50 %)
##     reach SolarUI as DcLedger's numbers.
##  2. A REAL click on the inspector's "Runs on DC" box gives the site's
##     Custom Load DC terminals; wired only to AC it stays an AC load; wiring
##     its DC + / − to the bank takes it out of the AC sum (counted once).
##  3. With the inverter switched off at night, an hour drains the bank by
##     exactly the DC loads ÷ the discharge efficiency, the timeline's dc
##     channel holds them, and the router's stand-in stays on.
##  4. The load output's cut: at 30 % off, at 45 % still off, at 50 % on.
##  5. A 6 h render carries the DC loads; the dashboard's projection counts
##     them; the Site balance card has a "DC loads" row.
##  6. user_rev does not move while the cut-off flips (a sim write).
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/dc_loads_check.gd -Label dc_loads

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _passes := 0


func _ok(cond: bool, what: String) -> void:
	print("dcloads-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if cond:
		_passes += 1
	else:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _wire(model: GraphModel, a: String, ah: String, b: String, bh: String, pol: String) -> void:
	model.add_connection({"scope_id": "root", "polarity": pol,
		"source_item_id": a, "source_handle_id": ah, "target_item_id": b, "target_handle_id": bh})


func _add(model: GraphModel, id: String, type: String, x: float, specs: Dictionary) -> void:
	model.add_item({"id": id, "type": type, "x": x, "y": 600.0, "width": 160.0, "height": 110.0,
		"scope_id": "root", "specs": specs})


## SolarUI's DC loads after the view's 4 Hz sync has run.
func _sync(tree: SceneTree, sgv: Node) -> void:
	await _frames(tree, 2)
	sgv.call("_sync_dc_loads_to_solar")
	await _frames(tree, 2)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await _frames(tree, 2)
	var sgv: Node = ServiceLocator.graph()
	var su: Node = main.find_child("SolarUI", true, false)
	if sgv == null or su == null:
		print("dcloads-check FAIL: no graph / SolarUI")
		return {"ok": false}
	if bool(sgv.get("visible")) and sgv.has_method("close_graph_view"):
		sgv.call("close_graph_view")
	main.set("time_scale", 0.0)
	# The world as saved may be below the load output's 30 % cut-off.
	su.call("reanchor_live_battery", float(su.get("BATTERY_CAPACITY_KWH")) * 0.9)
	var model: GraphModel = sgv.get("model")
	var bat_id := ""
	var custom_id := ""
	for it in GraphNesting.walk_items(model, "root"):
		var d: Dictionary = it
		if str(d.get("type", "")) == "battery" and bat_id.is_empty():
			bat_id = str(d.get("id", ""))
		if str(d.get("type", "")) == "appliance" and str((d.get("specs", {}) as Dictionary).get("name", "")) == "Custom Load":
			custom_id = str(d.get("id", ""))
	_ok(not bat_id.is_empty() and not custom_id.is_empty(), "the world has its bank (%s) and Custom Load (%s)" % [bat_id, custom_id])
	if bat_id.is_empty() or custom_id.is_empty():
		return {"ok": false}

	# 1. A router on a converter, lights on a controller's load output.
	_add(model, "dcl_conv", "controller", 600.0, {"name": "Orion 12/12-30", "kind": "dc_dc",
		"conversion_efficiency": 0.87, "system_voltage": 12, "max_charge_amps": 30.0, "max_voc": 0.0, "max_pv_watts": 0.0})
	_add(model, "dcl_router", "appliance", 800.0, {"name": "12 V Router", "avg_watts": 12.0, "max_watts": 15.0,
		"requested_state": "on", "dc_in": true, "dc_v": 12.0})
	_add(model, "dcl_rover", "controller", 1000.0, {"name": "Rover 40A", "max_load_amps": 20.0,
		"lvd_soc_pct": 30.0, "lvr_soc_pct": 50.0, "max_voc": 100.0, "max_charge_amps": 40.0, "max_pv_watts": 1040.0})
	_add(model, "dcl_lights", "appliance", 1200.0, {"name": "12 V LED Lights", "avg_watts": 10.0, "max_watts": 12.0,
		"requested_state": "on", "dc_in": true, "dc_v": 12.0})
	_wire(model, "dcl_conv", "batteryPositive", bat_id, "positive", "positive")
	_wire(model, "dcl_conv", "batteryNegative", bat_id, "negative", "negative")
	_wire(model, "dcl_router", "dcPositive", "dcl_conv", "loadPositive", "positive")
	_wire(model, "dcl_router", "dcNegative", "dcl_conv", "loadNegative", "negative")
	_wire(model, "dcl_rover", "batteryPositive", bat_id, "positive", "positive")
	_wire(model, "dcl_rover", "batteryNegative", bat_id, "negative", "negative")
	_wire(model, "dcl_lights", "dcPositive", "dcl_rover", "loadPositive", "positive")
	_wire(model, "dcl_lights", "dcNegative", "dcl_rover", "loadNegative", "negative")
	await _frames(tree, 6)
	await _sync(tree, sgv)
	var dcl: Dictionary = su.get("dc_loads")
	var want_direct := 0.012 / 0.87
	_ok(absf(float(dcl.get("direct_kw", 0.0)) - want_direct) < 1e-6,
		"the router through the converter: 12 W ÷ 0.87 = %.2f W (%.2f W)" % [want_direct * 1000.0, float(dcl.get("direct_kw", 0.0)) * 1000.0])
	var terms: Array = dcl.get("terminals", []) as Array
	_ok(terms.size() == 1 and absf(float((terms[0] as Dictionary).get("kw", 0.0)) - 0.010) < 1e-6,
		"the lights on the controller's load output: 10 W")
	var rsp: Dictionary = model.get_item("dcl_router").get("specs", {}) as Dictionary
	var csp: Dictionary = model.get_item("dcl_conv").get("specs", {}) as Dictionary
	_ok(str(rsp.get("dc_fed", "")) == "converter" and absf(float(csp.get("dcdc_out_w", 0.0)) - 12.0) < 0.02,
		"the cards: the router fed by the converter, the converter giving 12 W")
	# Phase 3: the wires carry their currents at their own voltages.
	var r_plus: Dictionary = {}
	var c_plus: Dictionary = {}
	for c in model.connections:
		var cd: Dictionary = c
		if str(cd.get("source_item_id", "")) == "dcl_router" and str(cd.get("source_handle_id", "")) == "dcPositive":
			r_plus = cd
		if str(cd.get("source_item_id", "")) == "dcl_conv" and str(cd.get("source_handle_id", "")) == "batteryPositive":
			c_plus = cd
	var v_bank := GraphDcLoad.bank_voltage(model, bat_id)
	_ok(absf(float(r_plus.get("dc_amps", 0.0)) - 1.0) < 1e-6,
		"the router's + wire: 12 W at 12 V = 1 A (%.3f A)" % float(r_plus.get("dc_amps", 0.0)))
	_ok(absf(float(c_plus.get("dc_amps", 0.0)) - want_direct * 1000.0 / v_bank) < 1e-6,
		"the converter's bank wire: %.2f W at the %.1f V bank = %.3f A" % [want_direct * 1000.0, v_bank, float(c_plus.get("dc_amps", 0.0))])
	# A typed 30 m run of 10 AWG with losses on: 1 A² × 3.3 mΩ/m × 30 m = 0.099 W.
	r_plus["conduit_type"] = "dc_solar"
	r_plus["route_length_m"] = 30.0
	var lossy := GraphDcLoad.compute(model, tree, null, 1)
	var lw := float(((lossy["wires"] as Dictionary).get(str(r_plus.get("id", "")), {}) as Dictionary).get("loss_w", -1.0))
	_ok(absf(lw - 0.099) < 1e-6, "a 30 m 10 AWG run loses 0.099 W at 1 A (%.4f W)" % lw)
	r_plus.erase("conduit_type")
	r_plus.erase("route_length_m")
	GraphDcLoad.compute(model, tree, null, 0)

	# 2. A real click on "Runs on DC" for the Custom Load.
	var ac0 := GraphAcLoad.compute_watts_offline(model, false)
	sgv.call("open_graph_view")
	await _frames(tree, 8)
	if not bool(sgv.get("_sidebar_r_open")):
		sgv.call("_on_right_toggle")
	sgv.call("select_item_by_id", custom_id)
	await _frames(tree, 10)
	var insp: Node = sgv.get("_inspector_panel")
	var cb: CheckBox = insp.find_child("dc_in", true, false) as CheckBox if insp != null else null
	_ok(cb != null, "the inspector has the Runs on DC box")
	if cb != null:
		var sc: ScrollContainer = null
		var p: Node = cb.get_parent()
		while p != null and sc == null:
			if p is ScrollContainer:
				sc = p as ScrollContainer
			p = p.get_parent()
		if sc != null:
			sc.ensure_control_visible(cb)
		await _frames(tree, 4)
		await HI.click(main.get_viewport(), HI.center_of(cb))
		await _frames(tree, 6)
	var cust: Dictionary = model.get_item(custom_id)
	_ok(bool((cust.get("specs", {}) as Dictionary).get("dc_in", false)), "a real click turned Runs on DC on")
	_shot(main, harness, "01_inspector_runs_on_dc")
	var hs: Array = GraphPortService.resolved_handles(cust, preload("res://system_graph/graph_canvas.gd").HANDLES)
	_ok(hs.any(func(h): return str((h as Dictionary).get("id", "")) == "dcPositive"), "it now has DC + / − terminals")
	_ok(absf(GraphAcLoad.compute_watts_offline(model, false) - ac0) < 1e-6, "wired only to AC it stays in the AC sum")
	var cust_w := GraphAcLoad.dc_item_watts(model, cust, null)
	_wire(model, custom_id, "dcPositive", bat_id, "positive", "positive")
	_wire(model, custom_id, "dcNegative", bat_id, "negative", "negative")
	await _frames(tree, 4)
	var ac1 := GraphAcLoad.compute_watts_offline(model, false)
	_ok(absf((ac0 - ac1) - cust_w) < 1e-6, "wired to the bank on DC it leaves the AC sum (%.0f W → %.0f W)" % [ac0, ac1])
	await _sync(tree, sgv)
	_ok(absf(float((su.get("dc_loads") as Dictionary).get("direct_kw", 0.0)) - (want_direct + cust_w / 1000.0)) < 1e-6,
		"and the DC side counts it once")
	# Back to AC only (keeps the night small).
	for c in model.connections.duplicate():
		var cd: Dictionary = c
		if str(cd.get("source_item_id", "")) == custom_id and str(cd.get("source_handle_id", "")).begins_with("dc"):
			model.remove_connection(str(cd.get("id", "")))
	sgv.call("close_graph_view")
	await _frames(tree, 6)
	await _sync(tree, sgv)

	# 3. A night hour with the inverter off. The site's hydro charges the bank
	# all night: switched off for the measurement (as a double-click does).
	for it in GraphNesting.walk_items(model, "root"):
		var d: Dictionary = it
		if str((d.get("specs", {}) as Dictionary).get("role", "")) == "siphon_hydro":
			sgv.call("set_hydro_turbine_off", str(d.get("id", "")), true, false)
	main.set("day_time", 23.5)
	await _frames(tree, 4)
	su.call("set_inverter_switched_on", false)
	var cap := float(su.get("BATTERY_CAPACITY_KWH"))
	su.call("reanchor_live_battery", cap * 0.9)
	(su.get("energy_spans") as Object).call("clear")
	await _sync(tree, sgv)
	var h0 := float(main.call("get_absolute_hours"))
	var s0 := float(su.get("battery_kwh_stored"))
	model.set("trace_user_rev", true)
	var rev0 := int(model.get("user_rev"))
	main.set("time_scale", 0.5)
	await tree.create_timer(2.0).timeout
	main.set("time_scale", 0.0)
	await _frames(tree, 3)
	var h1 := float(main.call("get_absolute_hours"))
	var hours := h1 - h0
	var drop := s0 - float(su.get("battery_kwh_stored"))
	var dc_kw := want_direct + 0.010
	var deff := float(su.get("DISCHARGE_EFFICIENCY"))
	var expect := dc_kw * hours / deff
	print("dcloads-check: %.3f h, drop %.5f kWh, expected %.5f (DC %.2f W, discharge eff %.2f), solar %.3f kW, aux %.3f kW, AC %.3f kW" % [
		hours, drop, expect, dc_kw * 1000.0, deff, float(su.get("current_solar_kw")),
		float(su.get("current_aux_generation_kw")) + float(su.get("current_graph_dc_kw")), float(su.get("current_load_kw"))])
	_ok(hours > 0.3 and absf(drop - expect) <= maxf(expect * 0.03, 2e-4),
		"inverter off at night: the bank drains by the DC loads ÷ %.2f" % deff)
	var et: Object = su.get("energy_timeline")
	var dc_kwh := float(et.call("integrate_channel", h0, h1, "dc"))
	_ok(absf(dc_kwh - dc_kw * hours) <= dc_kw * hours * 0.03 + 1e-5, "the timeline's dc channel holds them (%.5f kWh)" % dc_kwh)
	var host: Node = sgv.get("_sim_load_host")
	_ok(host != null and bool(host.call("is_load_on", "dcl_router")), "the router's stand-in stays on with the inverter off")

	# 4. The load output's cut.
	su.call("reanchor_live_battery", cap * 0.30)
	await _frames(tree, 4)
	main.set("time_scale", 0.05)
	await _frames(tree, 6)
	main.set("time_scale", 0.0)
	await _sync(tree, sgv)
	_ok(bool(su.call("load_terminal_cut", "dcl_rover")), "at 30 % the load output cuts off")
	_ok(absf(float(su.get("current_dc_load_kw")) - want_direct) < 1e-6, "only the router draws then")
	_ok(host != null and not bool(host.call("is_load_on", "dcl_lights")), "the lights' stand-in is off")
	_ok(bool((model.get_item("dcl_rover").get("specs", {}) as Dictionary).get("load_cut", false))
		and str((model.get_item("dcl_lights").get("specs", {}) as Dictionary).get("dc_fed", "")) == "cut",
		"the cards say the load output is cut off")
	su.call("reanchor_live_battery", cap * 0.45)
	main.set("time_scale", 0.05)
	await _frames(tree, 6)
	main.set("time_scale", 0.0)
	_ok(bool(su.call("load_terminal_cut", "dcl_rover")), "at 45 % it stays off (the reconnect band)")
	su.call("reanchor_live_battery", cap * 0.50)
	main.set("time_scale", 0.05)
	await _frames(tree, 6)
	main.set("time_scale", 0.0)
	await _sync(tree, sgv)
	_ok(not bool(su.call("load_terminal_cut", "dcl_rover")), "at 50 % it is back on")
	_ok(host != null and bool(host.call("is_load_on", "dcl_lights")), "and the lights' stand-in with it")
	_ok(int(model.get("user_rev")) == rev0, "user_rev unmoved while the cut flipped (%d → %d)" % [rev0, int(model.get("user_rev"))])

	# 5. Render, projection, balance.
	su.call("reanchor_live_battery", cap * 0.9)
	await _frames(tree, 4)
	var sr: Node = sgv.call("sim_renderer")
	var play := float(main.call("get_absolute_hours"))
	var res: Dictionary = sr.call("start", play + 6.0)
	_ok(bool(res.get("ok", false)), "a 6 h render starts")
	var t0 := Time.get_ticks_msec()
	while bool(sr.call("is_active")) and Time.get_ticks_msec() - t0 < 120000:
		await tree.create_timer(0.1).timeout
	var r_dc := float(et.call("integrate_channel", play, play + 6.0, "dc"))
	_ok(absf(r_dc - dc_kw * 6.0) < dc_kw * 6.0 * 0.03, "the render carries them (%.4f kWh over 6 h, want %.4f)" % [r_dc, dc_kw * 6.0])
	var night := func(_h: float) -> Dictionary:
		return {"solar_kw": 0.0, "aux_kw": 0.0, "load_kw": 0.0}
	var p := SiteProjection.project(play, 24.0, 1.0, night, cap, cap * 0.9, 0.95, 0.95, 10.0, 20.0,
		su.call("ledger_inverter"), su.get("dc_loads"))
	_ok(absf(float(p["dc_loads_kwh"]) - dc_kw * 24.0) < 1e-6, "the projection counts them (%.3f kWh a day)" % float(p["dc_loads_kwh"]))
	var b := SiteBalance.compute(GraphNesting.walk_items(model, "root"), {"solar_kw": 0.0, "load_kw": 0.0,
		"inv_dc_kw": float(su.get("current_dc_kw")), "dc_load_kw": float(su.get("current_dc_load_kw")),
		"cap_kwh": cap, "stored_kwh": cap * 0.5})
	var row := ""
	for r in SiteBalance.rows(b):
		if str((r as Dictionary).get("k", "")) == "DC loads":
			row = str((r as Dictionary).get("v", ""))
	print("dcloads-check: balance row '%s'" % row)
	_ok(not row.is_empty(), "the Site balance card has a DC loads row")

	# A DC breaker in the router's + (the Process lens's Breaker tool) trips
	# on the live breaker tick when the router's current is over twice its
	# rating, and takes the router off the bank.
	su.call("set_inverter_switched_on", true)
	var rplus := ""
	for c in model.connections:
		if str(c.get("source_item_id", "")) == "dcl_router" and str(c.get("source_handle_id", "")) == "dcPositive":
			rplus = str(c["id"])
	var spl := ProcessEdit.split_power(model, rplus, 15.0)
	var brid := str(spl.get("id", ""))
	_ok(bool(spl.get("ok", false)) and BreakerTrip.is_dc_breaker(model.get_item(brid)), "a DC breaker goes in the router's + wire")
	await _frames(tree, 2)
	await _sync(tree, sgv)
	_ok(GraphDcLoad.is_dc_path(model, "dcl_router"), "closed, the router still runs on the bank through it")
	var bsp: Dictionary = (model.get_item(brid)["specs"] as Dictionary).duplicate()
	bsp["rating_a"] = 0.4   # the router's 1 A is over twice that: an instant trip
	model.update_item(brid, {"specs": bsp})
	await _sync(tree, sgv)
	var tripped := false
	main.set("time_scale", 1.0 / 3600.0)
	var tw := Time.get_ticks_msec()
	while Time.get_ticks_msec() - tw < 3000 and not tripped:
		await tree.process_frame
		tripped = bool((model.get_item(brid)["specs"] as Dictionary).get("tripped", false))
	main.set("time_scale", 0.0)
	await _sync(tree, sgv)
	_ok(tripped, "the live breaker tick tripped it on the router's DC current")
	_ok(not GraphDcLoad.is_dc_path(model, "dcl_router"), "and the router is off the bank")
	_shot(main, harness, "07_dc_breaker_tripped")

	su.call("set_inverter_switched_on", true)
	print("HARNESS dcloads-check: %d passed, %d failed" % [_passes, _fails.size()])
	if not _fails.is_empty():
		print("dcloads-check FAILURES: %s" % ", ".join(_fails))
	return {"ok": _fails.is_empty()}


func _shot(main: Node, harness: Node, name: String) -> void:
	var label := str(harness.get("_shots_label")) if harness != null else "dc_loads"
	var dir := "user://screenshots/%s" % label
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])
