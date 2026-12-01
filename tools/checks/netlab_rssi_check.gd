extends RefCounted

## Network Designer Phase 4 on a real world (sandbox; nothing persisted):
## a placed ESP board's REAL Wi-Fi signal, played by HaFakeServer on
## 127.0.0.1 under the entity id the board's design predicts.
##   1. -58 dBm: the hub's snapshot, the 3D label and ring, the Network
##      Designer's badge all say Strong.
##   2. -79 dBm (five readings, the median): Weak, amber everywhere; the
##      Site Plan pin wears the ring.
##   3. a REAL click on the device card's Add signal track makes a lane.
##   4. Suggest alarms adds "signal weak" for the board; -81 dBm raises it
##      after its delay.
##   5. unavailable: Offline.
##   6. UiAudit on the designer.
##
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/netlab_rssi_check.gd -Label netlab_rssi -Timeout 900

var _fails: Array = []
var _dir := ""


func _ok(cond: bool, what: String) -> void:
	print("netlab_rssi %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _until(tree: SceneTree, cond: Callable, timeout_s: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()):
		if (Time.get_ticks_msec() - t0) / 1000.0 > timeout_s:
			return false
		await tree.process_frame
	return true


func _shot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _find(ui: Node, name: String) -> Control:
	return ui.find_child(name, true, false) as Control


func _click(tree: SceneTree, vp: Viewport, c: Control) -> void:
	var n: Node = c.get_parent()
	while n != null and not (n is ScrollContainer):
		n = n.get_parent()
	if n != null:
		(n as ScrollContainer).ensure_control_visible(c)
	await _settle(tree, 2)
	await HarnessInput.click(vp, HarnessInput.center_of(c))
	await _settle(tree, 3)


## Push `n` readings round `v` (a real board's jitter; the median is of the
## last five, so the middle one is `v`).
func _push(tree: SceneTree, srv: HaFakeServer, hub: Node, eid: String, v: String, n: int) -> void:
	var jit := [0.0, 1.0, -1.0, 0.5, -0.5]
	for i in n:
		var st := v if not v.is_valid_float() else str(v.to_float() + float(jit[i % jit.size()]))
		srv.push_state(eid, st, {"unit_of_measurement": "dBm", "friendly_name": "Rssi board WiFi Signal"})
		await tree.create_timer(0.15).timeout
		hub.call("refresh")
	await _settle(tree, 2)


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	_dir = "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(_dir)
	var svc: Node = tree.root.get_node_or_null("HomeAssistant")
	var gv := ServiceLocator.graph()
	_ok(svc != null and gv != null, "Home Assistant and the graph are up")
	if svc == null or gv == null:
		return {"ok": false, "failures": _fails}
	var hub: Node = gv.call("scada_hub")

	# A placed board a few metres ahead.
	var spec := {"name": "Rssi board", "board": "esp32_devkit_v1", "parts": [{"part": "bme280"}]}
	var pl := main.get_node_or_null("Player") as Node3D
	var at := Vector3.ZERO
	if pl != null:
		at = pl.global_position - pl.global_transform.basis.z * 4.0
	var r: Dictionary = PlacedPropService.place_model_at_xz(main, EspBuilder.MODEL_ID, at.x, at.z, {"esp_spec": spec})
	var pid := str(r.get("prop_id", ""))
	_ok(pid != "", "the board is placed")
	await _settle(tree, 20)
	var rec := PlacedPropService.get_prop_record(main, pid)
	var gid := str(rec.get("graph_item_id", ""))
	var eid := NetMeasure.predicted_entity(EspDesign.solve(rec.get("esp_spec", spec)))
	_ok(gid != "" and eid == "sensor.rssi_board_wifi_signal", "its graph node and predicted entity (%s)" % eid)
	var prop := PlacedPropRuntime.find_by_prop_id(main, pid)
	var rt: EspLabRuntime = EspLabRuntime.of(prop) if prop != null else null
	_ok(rt != null, "the board's runtime is attached")

	# The fake Home Assistant with the board's signal sensor.
	var tok := "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJuZXRsYWJyc3NpMDEyMzQ1Njc4OWFiYyIsImlhdCI6MTcwMDAwMDAwMH0.rssirssirssirssirssirssirssirssirssirss_-xy"
	var srv := HaFakeServer.new()
	srv.token = tok
	srv.set_entity(eid, "-60", {"unit_of_measurement": "dBm", "friendly_name": "Rssi board WiFi Signal"})
	srv.history[eid] = []
	main.add_child(srv)
	srv.start(39200 + randi() % 300)
	svc.call("connect_with", srv.url(), tok, "RSSI probe", false)
	var authed := await _until(tree, func() -> bool: return bool(svc.call("is_authed")), 8.0)
	_ok(authed, "connected to the fake Home Assistant")
	await _until(tree, func() -> bool: return int(svc.call("catalog_size")) >= 1, 4.0)
	hub.call("refresh")
	await _settle(tree, 4)

	# 1. Strong.
	await _push(tree, srv, hub, eid, "-58", 5)
	var e: Dictionary = (hub.call("net_observed") as Dictionary).get(gid, {})
	_ok(str(e.get("entity", "")) == eid, "the hub follows the board's signal sensor")
	_ok(str(e.get("band", "")) == NetMeasure.B_GOOD, "-58 dBm is Strong (%s)" % str(e.get("band", "")))
	_ok(bool(svc.call("is_tracked", eid)), "the entity is tracked (history + every reading)")
	await tree.create_timer(1.2).timeout
	_ok(rt != null and str(rt.signal_line).contains("-58 dBm") and rt.signal_key == "ok", "the 3D label reads -58 dBm, ring green (%s)" % (rt.signal_line if rt != null else ""))
	_ok(rt != null and (rt.readings_label().text as String).contains("Strong"), "the label text says Strong")
	_ok(rt != null and is_equal_approx(float(rt.probe().rssi_dbm), float(e.get("dbm", NAN))) and rt.probe().note_of("diag.rssi") == "measured", "the twin's Wi-Fi follows the measured value")
	var ui: Control = main.call("open_netlab", {})
	await _settle(tree, 10)
	var uid := ""
	for dv in (ui.call("spec") as Dictionary).get("devices", []):
		if str(((dv as Dictionary).get("place", {}) as Dictionary).get("graph_item_id", "")) == gid:
			uid = str(dv["uid"])
	_ok(uid != "", "the designer opens on the site with the board in it")
	await tree.create_timer(1.3).timeout
	await _settle(tree, 3)
	var dg: Control = ui.call("diagram")
	var ds: Vector2 = dg.call("device_screen", uid)
	_ok(Rect2(Vector2.ZERO, dg.size).has_point(ds), "the board's card is in view (%s in %s)" % [str(ds), str(dg.size)])
	var badges: Dictionary = ui.call("diagram").get("badges")
	_ok(str(badges.get(uid, "")).contains("-58 dBm · Strong"), "the diagram badge says -58 dBm · Strong (%s)" % str(badges.get(uid, "")))
	await _shot(main, "01_strong")

	# 2. Weak.
	await _push(tree, srv, hub, eid, "-79", 5)
	e = (hub.call("net_observed") as Dictionary).get(gid, {})
	_ok(str(e.get("band", "")) == NetMeasure.B_POOR and str(e.get("color_key", "")) == "warn", "-79 dBm is Weak, amber")
	await tree.create_timer(1.3).timeout
	await _settle(tree, 3)
	badges = ui.call("diagram").get("badges")
	_ok(str(badges.get(uid, "")).contains("Weak"), "the badge follows (%s)" % str(badges.get(uid, "")))
	_ok(rt != null and rt.signal_key == "warn", "the 3D ring turns amber")
	ui.call("select_device", uid)
	await _settle(tree, 4)
	var sig := _find(ui, "card_signal")
	_ok(sig != null and sig.is_visible_in_tree(), "the device card has a Measured section")
	await _shot(main, "02_weak_card")

	# 3. Add signal track.
	var btn := _find(ui, "card_signal_track") as Button
	_ok(btn != null and not btn.disabled, "Add signal track is offered")
	if btn != null:
		await _click(tree, vp, btn)
	var tl := ServiceLocator.timeline_ui()
	var lay: Variant = tl.get("_track_layout") if tl != null else null
	var lane := false
	if lay != null:
		for t in lay.get("tracks"):
			if t is TimelineTrackDef and (t as TimelineTrackDef).source == "ha_entity" and (t as TimelineTrackDef).channel == eid:
				lane = true
	_ok(lane, "a real click made the signal's timeline lane")
	var audit := UiAudit.run(vp)
	_ok(int(audit.get("errors", 0)) == 0, "the designer audits clean (%s)" % UiAudit.summary_line(audit))
	ui.call("close")
	await _settle(tree, 4)

	# The Site Plan pin wears the ring.
	gv.call("open_graph_view")
	await _settle(tree, 6)
	gv.call("_on_mode_chip_pressed", GraphSiteLayout.VIEW_SITE)
	var canvas: Control = gv.get("_graph_canvas")
	await _settle(tree, 6)
	canvas.call("frame_site_items", [gid], 25.0)
	await tree.create_timer(1.5).timeout
	canvas.queue_redraw()
	await _settle(tree, 6)
	var rings: Dictionary = canvas.get("pin_signal_rings")
	var it: Dictionary = gv.get("model").call("get_item", gid)
	print("netlab_rssi: pins %d, board has site coords %s, view %s, pins mode %s" % [
		(canvas.get("_globe_pin_px") as Dictionary).size(), str(GraphSiteLayout.has_site_coords(it)),
		str(canvas.get("view_mode")), str(canvas.get("phys_pins_mode"))])
	_ok(str(rings.get(gid, "")) == "warn", "the Site Plan pin's ring is amber (drawn %s)" % str(rings.get(gid, "-")))
	await _shot(main, "03_site_plan")
	gv.call("close_graph_view")
	await _settle(tree, 4)

	# 4. Alarm.
	var had: Array = (hub.call("alarm_rules") as Array).duplicate(true)
	hub.call("suggest_alarms")
	var rule := {}
	for ar in hub.call("alarm_rules"):
		if str((ar as Dictionary).get("tag", "")) == "net.%s.signal_dbm" % gid:
			rule = (ar as Dictionary).duplicate()
	_ok(not rule.is_empty() and is_equal_approx(float(rule.get("limit", 0.0)), -80.0), "Suggest adds the board's signal alarm at -80 dBm")
	if not rule.is_empty():
		var rules: Array = (hub.call("alarm_rules") as Array).duplicate(true)
		for i in rules.size():
			if str(rules[i]["id"]) == str(rule["id"]):
				rules[i]["delay_s"] = 30.0
		hub.call("set_alarm_rules", rules)
		var ts0 := float(main.get("time_scale"))
		main.set("time_scale", 0.05)
		await _push(tree, srv, hub, eid, "-81", 5)
		var raised := await _until(tree, func() -> bool:
			hub.call("refresh")
			return bool(((hub.call("alarm_status") as Dictionary).get(str(rule["id"]), {}) as Dictionary).get("active", false)), 20.0)
		_ok(raised, "-81 dBm raises it after its delay")
		main.set("time_scale", ts0)
	hub.call("set_alarm_rules", had)

	# 5. Offline.
	await _push(tree, srv, hub, eid, "unavailable", 1)
	e = (hub.call("net_observed") as Dictionary).get(gid, {})
	_ok(bool(e.get("offline", false)) and str(e.get("word", "")) == "Offline", "unavailable reads Offline")
	await tree.create_timer(1.2).timeout
	_ok(rt != null and rt.signal_line.contains("Offline"), "and the 3D label says so")

	# Clean up.
	svc.call("disconnect_ha")
	srv.stop()
	srv.queue_free()
	var loader := ServiceLocator.terrain_loader()
	if loader != null and pid != "":
		loader.call("delete_prop_by_id", pid)
	print("netlab_rssi: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "failures": _fails}
