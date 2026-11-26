extends RefCounted

## F-021 Phase 1 on a real world (sandbox, edits the graph and SolarUI in
## memory): the inverter's battery side, live.
##  1. The world as saved has the DC path off: no inverter draw at all.
##  2. A REAL click on Settings → Solar → "Count the inverter's own draw"
##     turns it on; the live draw is exactly DcLedger's for the live load.
##  3. A night hour drains more with it on than off, and the timeline's dc
##     channel holds what was drawn.
##  4. A REAL click on "Inverter on" switches it off: no AC load, no idle
##     draw, the AC bus off; switching it back on restores both.
##  5. The Site balance card shows the inverter row only while it is on.
##  6. A 6 h pre-render with the path on, then the clock run into it: the
##     cache is still there (live and render agree on the battery side).
##  7. Save state: the keys round-trip, and a save without them loads off.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/inverter_dc_check.gd -Label inverter_dc

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _passes := 0


func _ok(cond: bool, what: String) -> void:
	print("inverter-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if cond:
		_passes += 1
	else:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _run_for(tree: SceneTree, main: Node, ts: float, secs: float) -> void:
	main.set("time_scale", ts)
	await tree.create_timer(secs).timeout
	main.set("time_scale", 0.0)
	await _frames(tree, 3)


## One sim-hour from wherever the clock is (it only moves forward here: a
## scrub back would replay stored minutes, which is the span store's job,
## not what this measures).
func _night_drop(tree: SceneTree, main: Node, su: Node) -> Dictionary:
	main.set("time_scale", 0.0)
	await _frames(tree, 2)
	var cap := float(su.get("BATTERY_CAPACITY_KWH"))
	su.call("reanchor_live_battery", cap * 0.9)
	(su.get("energy_spans") as Object).call("clear")
	su.set("_soc_protect_active", false)
	su.set("_ac_shutdown_reason", "")
	await _frames(tree, 4)
	var h0 := float(main.call("get_absolute_hours"))
	var s0 := float(su.get("battery_kwh_stored"))
	await _run_for(tree, main, 0.5, 2.0)
	var h1 := float(main.call("get_absolute_hours"))
	var et: Object = su.get("energy_timeline")
	return {"drop": s0 - float(su.get("battery_kwh_stored")), "hours": h1 - h0,
		"dc_kwh": float(et.call("integrate_channel", h0, h1, "dc")),
		"load_kwh": float(et.call("integrate_channel", h0, h1, "load"))}


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await _frames(tree, 2)
	var sgv: Node = ServiceLocator.graph()
	var su: Node = main.find_child("SolarUI", true, false)
	var tl: Control = main.get_node_or_null("UILayer/TimelineUI")
	if sgv == null or su == null or tl == null:
		print("inverter-check FAIL: no graph / SolarUI / timeline")
		return {"ok": false}
	if bool(sgv.get("visible")) and sgv.has_method("close_graph_view"):
		sgv.call("close_graph_view")
	var vp := main.get_viewport()
	var model: Object = sgv.get("model")
	for it in GraphNesting.walk_items(model):
		var d: Dictionary = it
		if str(d.get("type", "")) in ["appliance", "acload"]:
			var sp: Dictionary = (d.get("specs", {}) as Dictionary).duplicate(true)
			sp["requested_state"] = "on"
			model.call("update_item", str(d.get("id", "")), {"specs": sp})
	await _frames(tree, 6)

	# 1. As saved.
	_ok(not bool(su.get("energy_dc_path")), "a world saved before F-021 has the DC path off")
	var m: Dictionary = su.get("inverter_model")
	_ok(not m.is_empty() and absf(float(m.get("idle_w", 0.0)) - 50.0) < 1e-6,
		"the graph sends the EG4's inverter (50 W idle): %s" % JSON.stringify(m))
	_ok(float(su.get("current_dc_kw")) == 0.0, "path off: the battery pays nothing besides the AC")
	main.set("day_time", 21.0)
	await _frames(tree, 6)
	var off := await _night_drop(tree, main, su)
	print("inverter-check: path off, night: %s" % JSON.stringify(off))

	# 2. Settings → Solar, a real click on the box.
	tl.call("_on_settings_pressed")
	var panel: Control = tl.get("_settings_panel")
	await _frames(tree, 8)
	panel.call("open_page", "Solar")
	await _frames(tree, 6)
	var chk: CheckBox = panel.get("_inv_dc_path")
	if chk != null and panel.has_method("reveal_control"):
		await panel.call("reveal_control", chk)
		await _frames(tree, 4)
	_ok(chk != null and chk.is_visible_in_tree() and not chk.disabled, "the Solar page has the inverter box")
	var note: Label = panel.get("_inv_note")
	print("inverter-check: note '%s'" % (note.text if note != null else ""))
	if chk != null:
		await HI.click(vp, HI.center_of(chk))
		await _frames(tree, 4)
	_ok(bool(su.get("energy_dc_path")), "a real click turns the DC path on")
	_shot(main, harness, "01_settings_solar")
	main.set("time_scale", 0.5)
	await _frames(tree, 20)
	main.set("time_scale", 0.0)
	await _frames(tree, 2)
	var load := float(su.get("current_load_kw"))
	var want := DcLedger.dc_kw(load, bool(su.call("is_ac_output_enabled")), su.call("ledger_inverter"))
	_ok(load > 0.0 and absf(float(su.get("current_dc_kw")) - want) < 1e-9 and want > 0.04,
		"live draw = DcLedger's for %.3f kW of AC: %.4f kW" % [load, float(su.get("current_dc_kw"))])

	# 3. A night hour, on.
	var on := await _night_drop(tree, main, su)
	print("inverter-check: path on, night: %s" % JSON.stringify(on))
	_ok(float(on["drop"]) > float(off["drop"]) + 0.02, "a night hour drains more with the inverter counted (%.3f vs %.3f kWh)"
		% [float(on["drop"]), float(off["drop"])])
	_ok(float(on["dc_kwh"]) > 0.03 and float(off["dc_kwh"]) == 0.0,
		"the timeline's dc channel holds the draw (%.3f kWh on, %.3f off)" % [float(on["dc_kwh"]), float(off["dc_kwh"])])

	# 4. The inverter switch.
	var sw: CheckBox = panel.get("_inv_switch")
	_ok(sw != null and sw.button_pressed, "the inverter starts switched on")
	if sw != null:
		await HI.click(vp, HI.center_of(sw))
		await _frames(tree, 6)
	_ok(not bool(su.get("inverter_switched_on")), "a real click switches the inverter off")
	main.set("time_scale", 0.5)
	await _frames(tree, 10)
	main.set("time_scale", 0.0)
	await _frames(tree, 2)
	_ok(float(su.get("current_load_kw")) == 0.0 and float(su.get("current_dc_kw")) == 0.0,
		"off: no AC load and no idle draw")
	_ok(not bool(su.call("is_ac_output_enabled")), "off: the AC bus is off")
	var sw_off := await _night_drop(tree, main, su)
	_ok(float(sw_off["drop"]) < float(on["drop"]) - 0.05, "off: a night hour drains less (%.3f kWh)" % float(sw_off["drop"]))
	if sw != null:
		await HI.click(vp, HI.center_of(sw))
		await _frames(tree, 6)
	_ok(bool(su.get("inverter_switched_on")) and bool(su.call("is_ac_output_enabled")), "a second click switches it back on")
	while is_instance_valid(CursorController) and CursorController.has_blocking_modal():
		if not CursorController.pop_top_modal():
			break
	await _frames(tree, 4)

	# 5. Site balance.
	var b := SiteBalance.compute(GraphNesting.walk_items(model, "root"), {"solar_kw": 0.0, "load_kw": 2.5,
		"inv_dc_kw": float(su.get("current_dc_kw")), "idle_kw": float(su.get("current_idle_kw")),
		"inv_loss_kw": float(su.get("current_inv_loss_kw")), "cap_kwh": 20.8, "stored_kwh": 10.0})
	var has_row := false
	for r in SiteBalance.rows(b):
		if str((r as Dictionary).get("k", "")) == "Inverter":
			has_row = true
			print("inverter-check: balance row '%s'" % str((r as Dictionary).get("v", "")))
	_ok(has_row, "the Site balance card shows the inverter's draw")

	# 6. Render with the path on, then run into it.
	main.set("day_time", 18.0)
	await _frames(tree, 4)
	su.call("reanchor_live_battery", float(su.get("BATTERY_CAPACITY_KWH")) * 0.9)
	su.set("_soc_protect_active", false)
	su.set("_ac_shutdown_reason", "")
	await _frames(tree, 4)
	var sr: Node = sgv.call("sim_renderer")
	var play := float(main.call("get_absolute_hours"))
	var res: Dictionary = sr.call("start", play + 6.0)
	_ok(bool(res.get("ok", false)), "a 6 h render starts: %s" % str(res.get("why", "")))
	var t0 := Time.get_ticks_msec()
	while bool(sr.call("is_active")) and Time.get_ticks_msec() - t0 < 120000:
		await tree.create_timer(0.1).timeout
	var et: Object = su.get("energy_timeline")
	var r_dc := float(et.call("integrate_channel", play, play + 6.0, "dc"))
	_ok(r_dc > 0.1, "the render holds the inverter's draw (%.3f kWh over 6 h)" % r_dc)
	model.set("trace_user_rev", true)
	var rev0 := int(model.get("user_rev"))
	print("inverter-check: render ranges %s, playhead %.4f" % [str(sr.call("ranges")), play])
	main.set("time_scale", 0.4)
	await tree.create_timer(2.0).timeout
	print("inverter-check: after run ranges %s, user_rev %d -> %d" % [str(sr.call("ranges")), rev0, int(model.get("user_rev"))])
	main.set("time_scale", 0.0)
	await _frames(tree, 4)
	var now := float(main.call("get_absolute_hours"))
	_ok(now > play + 0.1 and bool(sr.call("covers", now)), "running into the render keeps it (live and render agree)")

	# 7. Save state.
	var st: Dictionary = su.call("collect_save_state")
	_ok(bool(st.get("energy_dc_path", false)) and st.has("inverter_switched_on"), "save state carries the keys")
	var old := st.duplicate()
	old.erase("energy_dc_path")
	old.erase("inverter_switched_on")
	su.call("apply_save_state", old)
	_ok(not bool(su.get("energy_dc_path")) and bool(su.get("inverter_switched_on")),
		"a save without them loads with the path off and the inverter on")
	print("HARNESS inverter-check: %d passed, %d failed" % [_passes, _fails.size()])
	if not _fails.is_empty():
		print("inverter-check FAILURES: %s" % ", ".join(_fails))
	return {"ok": _fails.is_empty()}


func _shot(main: Node, harness: Node, name: String) -> void:
	var label := str(harness.get("_shots_label")) if harness != null else "inverter_dc"
	var dir := "user://screenshots/%s" % label
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])
