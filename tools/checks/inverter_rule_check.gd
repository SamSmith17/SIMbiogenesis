extends RefCounted

## F-021 D4, the live engine (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/inverter_rule_check.gd -Label inverter_rule
## Gives the world's AC controller two inspector-style rules (inverter off at
## T, on at T + 1 h) a little ahead of the clock, runs the clock at 2 sim-hours
## a second, and checks: the inspector offers automations on a controller,
## both rules fired once, SolarUI's inverter switch followed (off: no AC out),
## and the switch node is what they drove. Restores the controller's specs
## and leaves the inverter on.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("inv-rule %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var gv := ServiceLocator.graph()
	var model: GraphModel = gv.get("model") if gv != null else null
	var eng: Node = tree.root.get_node_or_null("AutomationEngine")
	var su: Node = main.get_node_or_null("UILayer/SolarUI")
	_ok(model != null and eng != null and su != null, "graph, AutomationEngine and SolarUI")
	if model == null or eng == null or su == null:
		return {"ok": false, "fails": _fails}
	var ctrl_id := ""
	for c in model.connections:
		for side in ["source", "target"]:
			if str(c.get(side + "_handle_id", "")).begins_with("acOutput"):
				var it := model.get_item(str(c.get(side + "_item_id", "")))
				if str(it.get("type", "")) == "controller" and ctrl_id.is_empty():
					ctrl_id = str(it["id"])
	_ok(not ctrl_id.is_empty(), "the world has an AC controller (%s)" % ctrl_id)
	if ctrl_id.is_empty():
		return {"ok": false, "fails": _fails}
	var sw: Node = gv.get_node_or_null("InverterSwitch")
	_ok(sw != null and sw.has_method("turn_off"), "the inverter switch node is there")
	var insp: Variant = gv.get("_inspector_panel")
	_ok(insp != null and bool(insp.call("_item_supports_automation", model.get_item(ctrl_id))),
		"the inspector offers automations on a controller")
	var specs0: Dictionary = (model.get_item(ctrl_id)["specs"] as Dictionary).duplicate(true)
	var ts0 := float(main.get("time_scale"))
	main.set("time_scale", 0.0)
	su.call("set_inverter_switched_on", true)
	await _settle(tree, 3)
	var now := float(main.get("day_time"))
	var t_off := fposmod(now + 0.5, 24.0)
	var t_on := fposmod(now + 1.5, 24.0)
	var specs := specs0.duplicate(true)
	specs["graph_automations"] = [
		{"id": "inv_probe_off", "alias": "Inverter off", "enabled": true,
			"triggers": [{"kind": "time", "at_hour": t_off}], "conditions": [],
			"actions": [{"kind": "scene_node", "command": "turn_off"}]},
		{"id": "inv_probe_on", "alias": "Inverter on", "enabled": true,
			"triggers": [{"kind": "time", "at_hour": t_on}], "conditions": [],
			"actions": [{"kind": "scene_node", "command": "turn_on"}]},
	]
	model.update_item(ctrl_id, {"specs": specs})
	if insp != null:
		insp.call("sync_all_load_automations", model)
	var aut: Variant = eng.call("get_automation", "inv_probe_off") if eng.has_method("get_automation") else null
	var path_ok := false
	if aut != null:
		for a in (aut.get("actions") as Array):
			if a is SceneNodeAction:
				path_ok = str((a as SceneNodeAction).node_path) == str(sw.get_path())
	_ok(path_ok, "the rule's action points at the inverter switch")
	var fired: Array = []
	var cb := func(aid: String) -> void:
		if aid.begins_with("inv_probe_"):
			fired.append([aid, float(main.get("day_time"))])
	eng.connect("automation_triggered", cb)
	var states: Array = []
	var ac_seen_off := false
	main.set("time_scale", 2.0)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 1400:
		await tree.process_frame
		var on := bool(su.get("inverter_switched_on"))
		if states.is_empty() or states[states.size() - 1] != on:
			states.append(on)
		if not on and not bool(su.call("is_ac_output_enabled")):
			ac_seen_off = true
	main.set("time_scale", 0.0)
	eng.disconnect("automation_triggered", cb)
	print("inv-rule: fired %s, inverter states %s" % [str(fired), str(states)])
	_ok(fired.filter(func(e: Array) -> bool: return e[0] == "inv_probe_off").size() == 1, "the off rule fired once")
	_ok(fired.filter(func(e: Array) -> bool: return e[0] == "inv_probe_on").size() == 1, "the on rule fired once")
	_ok(states.has(false) and bool(states[states.size() - 1]), "the inverter went off, then on again")
	_ok(ac_seen_off, "while off there was no AC out")
	# Restore.
	for aid in ["inv_probe_off", "inv_probe_on"]:
		eng.call("unregister_automation", aid)
	model.update_item(ctrl_id, {"specs": specs0})
	if insp != null:
		insp.call("sync_all_load_automations", model)
	su.call("set_inverter_switched_on", true)
	main.set("time_scale", ts0)
	return {"ok": _fails.is_empty(), "fails": _fails}
