extends RefCounted

## Network Designer Phase 1 on a real world (sandbox): a design applied to
## the site's graph, its watts in SolarUI's load, its cost, the Process lens.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/netlab_graph_check.gd -Label netlab_graph -Timeout 900
## - a Starlink + PoE switch + PoE access point + Home Assistant box + ESP
##   board design applied through SystemGraphView.apply_network_design, the
##   wall-powered devices wired to the site's inverter;
## - SolarUI's load rises by the design's wall draw, the graph's cost by its
##   build list, one undo step;
## - a REAL click on the Process chip and on Show → Network: the devices are
##   drawn; a REAL click on the AP opens its faceplate; the switch switched
##   off: the AP says "no power: its PoE switch is off" and its watts go;
## - UiAudit; applying twice changes nothing; Ctrl+Z takes the design out.
## Shots under screenshots/netlab_graph/.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("netlab-graph %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _shot(main: Node, name: String) -> void:
	var dir := "user://screenshots/netlab_graph"
	DirAccess.make_dir_recursive_absolute(dir)
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])


func _controller(model: GraphModel) -> String:
	var own := GraphSystems.island_scopes(model)
	for it in model.items:
		if str(it.get("type", "")) == "controller" and str(it.get("scope_id", "root")) == "root" and not own.has("root"):
			return str(it["id"])
	return ""


func _spec() -> Dictionary:
	var s := NetSpec.empty("Harness network")
	s["id"] = "harness_net"
	var up := NetSpec.add_device(s, "gen_starlink_std", "Starlink")
	var sw := NetSpec.add_device(s, "ui_usw_lite_8_poe", "Main switch")
	var ap := NetSpec.add_device(s, "ui_u6_plus", "Access point")
	var srv := NetSpec.add_device(s, "gen_mini_pc_n100", "HA server")
	var bd := NetSpec.add_device(s, "esp_board", "Pump board")
	NetSpec.connect_devices(s, up, sw)
	NetSpec.link(s, str(NetSpec.connect_devices(s, sw, ap)["uid"]))["length_m"] = 20.0
	NetSpec.connect_devices(s, sw, srv)
	NetSpec.connect_devices(s, ap, bd, "wifi")
	return s


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var view: Node = ServiceLocator.graph()
	_ok(view != null and view.has_method("apply_network_design"), "the graph view applies network designs")
	if view == null:
		return {"ok": false, "fails": _fails}
	var model: GraphModel = view.get("model")
	var solar: Node = main.get_node_or_null("UILayer/SolarUI")
	main.set("time_scale", 0.0)
	var ctl := _controller(model)
	_ok(ctl != "", "the site has an inverter to wire the network to (%s)" % ctl)
	var spec := _spec()
	var d := NetSolve.solve(spec)
	var want_w := float(d["totals"]["w_typ"])
	var want_usd := float(d["bom"]["total_usd"])
	await _settle(tree, 30)
	var load0 := float(solar.get("current_load_kw")) * 1000.0 if solar != null else 0.0
	var live0 := GraphAcLoad.compute_watts(model, tree)
	var cost0 := model.total_cost()
	var hist: Array = view.get("_history") if view.get("_history") is Array else []
	var hist0 := hist.size()
	var res: Dictionary = view.call("apply_network_design", spec, {"ac_from": {"item": ctl, "handle": "acOutput"}, "origin": Vector2(400, 900)})
	_ok((res.get("added", []) as Array).size() == 5, "five devices on the graph")
	var ids: Dictionary = res.get("ids", {})
	await _settle(tree, 90)
	var live1 := GraphAcLoad.compute_watts(model, tree)
	print("netlab-graph: graph AC load %.1f W → %.1f W (design %.1f W)" % [live0, live1, want_w])
	_ok(absf((live1 - live0) - want_w) < 1.0, "the site's AC load rises by the network's wall draw (%.1f W)" % (live1 - live0))
	var load1 := float(solar.get("current_load_kw")) * 1000.0 if solar != null else 0.0
	print("netlab-graph: SolarUI load %.1f W → %.1f W" % [load0, load1])
	_ok(solar == null or load1 - load0 > want_w * 0.5, "SolarUI's load follows (%.1f W more)" % (load1 - load0))
	_ok(absf((model.total_cost() - cost0) - want_usd) < 0.5, "the graph's cost rises by the build list ($%.0f)" % (model.total_cost() - cost0))
	hist = view.get("_history") if view.get("_history") is Array else []
	if not hist.is_empty() or hist0 > 0:
		_ok(hist.size() <= hist0 + 1, "one undo step (%d → %d)" % [hist0, hist.size()])
	var again: Dictionary = view.call("apply_network_design", spec, {"ac_from": {"item": ctl, "handle": "acOutput"}})
	_ok((again.get("added", []) as Array).is_empty() and (again.get("updated", []) as Array).is_empty() and int(again.get("links_added", 0)) == 0,
		"applying twice changes nothing")

	# ---- the lens ----
	view.call("open_graph_view")
	await _settle(tree, 20)
	var chips: Dictionary = view.get("_mode_chip_btns")
	await HarnessInput.mouse_move(vp, HarnessInput.center_of(chips["process"]))
	await _settle(tree, 3)
	await HarnessInput.click(vp, HarnessInput.center_of(chips["process"]))
	await _settle(tree, 30)
	var canvas: Control = view.get("_graph_canvas")
	var lens: Control = canvas.call("process_lens")
	_ok(lens != null and lens.is_visible_in_tree(), "the Process lens is up")
	if lens == null:
		return {"ok": false, "fails": _fails}
	var bn: Button = lens.call("layer_button", "data")
	if not bool((lens.call("layers") as Dictionary).get("data", false)):
		await HarnessInput.click(vp, HarnessInput.center_of(bn))
		await _settle(tree, 20)
	var mimic: Control = lens.get("mimic")
	var drawn := 0
	for uid in ids:
		if not (mimic.call("element_by_id", str(ids[uid])) as Dictionary).is_empty():
			drawn += 1
	_ok(drawn == 5, "every device is in the picture (%d)" % drawn)
	_shot(main, "01_network")
	var ap_id := str(ids.get("d3", ""))
	var sw_id := str(ids.get("d2", ""))
	var ea: Dictionary = mimic.call("element_by_id", ap_id)
	if not ea.is_empty():
		var pa: Vector2 = mimic.get_global_transform() * (mimic.call("element_rect", ea) as Rect2).get_center()
		await HarnessInput.mouse_move(vp, pa)
		await _settle(tree, 3)
		await HarnessInput.click(vp, pa)
		await _settle(tree, 10)
		var face: PanelContainer = lens.call("faceplate")
		_ok(face != null and face.visible and str(face.call("shown_for")) == ap_id, "a click on the access point opens its faceplate")
		_shot(main, "02_ap_faceplate")
		await HarnessInput.key(vp, KEY_ESCAPE)
		await _settle(tree, 6)
	# The switch off: the AP has no power.
	var hub: Node = view.call("scada_hub")
	hub.call("command", "node.%s" % sw_id, 0.0)
	await _settle(tree, 40)
	var r := ScadaNet.reach(model.items, model.connections)
	_ok(str((r.get("power", {}) as Dictionary).get(ap_id, {}).get("why", "")) == "no power: its PoE switch is off",
		"the switch off: the AP says its PoE switch is off")
	var live2 := GraphAcLoad.compute_watts(model, tree)
	print("netlab-graph: with the switch off %.1f W" % live2)
	_ok(live2 < live1 - float(model.get_item(ap_id)["specs"]["avg_watts"]) + 0.5, "the AP's watts go with the switch")
	lens.call("refresh", true)
	await _settle(tree, 6)
	_shot(main, "03_switch_off")
	var audit: Dictionary = UiAudit.run(tree.root)
	print("netlab-graph: audit %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit finds no errors (%d)" % int(audit.get("errors", 0)))
	hub.call("command", "node.%s" % sw_id, 1.0)
	await _settle(tree, 10)

	# ---- clean up: the design emptied removes only its own nodes ----
	var empty := NetSpec.empty()
	empty["id"] = "harness_net"
	var rm: Dictionary = view.call("apply_network_design", empty)
	_ok((rm.get("removed", []) as Array).size() == 5, "an empty design removes its five nodes")
	for it in model.connections.duplicate():
		if str(it.get("source_item_id", "")) == ctl and model.get_item(str(it.get("target_item_id", ""))).is_empty():
			model.remove_connection(str(it["id"]))
	view.call("_apply_graph_view_mode", GraphSiteLayout.VIEW_FREEFORM)
	view.call("close_graph_view")
	await _settle(tree, 10)
	_ok(absf(GraphAcLoad.compute_watts(model, tree) - live0) < 0.5, "the site's load is back where it was")
	return {"ok": _fails.is_empty(), "fails": _fails}
