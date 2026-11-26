extends SceneTree

## Network Designer Phase 1 (offline): a design applied to a real GraphModel
## (nodes, data wires, PoE, AC wiring, cost), idempotent applies, removing a
## device, the graph read back as a design, older network nodes and placed
## boards bound rather than copied, the PoE path through GraphAcLoad and
## ScadaNet, hand-drawn cables, library presets.
## plans/NETWORK_DESIGNER_PLAN.md §4.
##
## Carries EXPECTED_CHECKS; --import first.
##   godot --headless --path . --script core/netlab/net_graph_selftest.gd

const EXPECTED_CHECKS := 50

const STATICS := {"appliance": [{"id": "input", "polarity": "load", "rx": 0.5, "ry": 0.0},
	{"id": "inputBottom", "polarity": "load", "rx": 0.5, "ry": 1.0}]}

var _checks := 0
var _fails := 0


func _init() -> void:
	_test_apply()
	_test_legacy_and_hand_wired()
	_test_presets()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [_checks, EXPECTED_CHECKS])
	print("NET GRAPH SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("  FAIL " + what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.4f vs %.4f)" % [what, a, b])


func _model_with_controller() -> GraphModel:
	var m := GraphModel.new()
	m.add_item({"id": "ctl", "type": "controller", "x": 0.0, "y": 0.0, "specs": {"name": "Inverter"}})
	return m


func _spec() -> Dictionary:
	var s := NetSpec.empty("Camp")
	s["id"] = "camp"
	var up := NetSpec.add_device(s, "gen_starlink_std", "Starlink")
	var sw := NetSpec.add_device(s, "ui_usw_lite_8_poe", "Main switch")
	var ap := NetSpec.add_device(s, "ui_u6_plus", "AP")
	var srv := NetSpec.add_device(s, "gen_mini_pc_n100", "HA server")
	var bd := NetSpec.add_device(s, "esp_board", "Pump board")
	NetSpec.connect_devices(s, up, sw)
	NetSpec.link(s, str(NetSpec.connect_devices(s, sw, ap)["uid"]))["length_m"] = 20.0
	NetSpec.connect_devices(s, sw, srv)
	NetSpec.connect_devices(s, ap, bd, "wifi")
	return s


func _data_wires(m: GraphModel) -> Array:
	var out: Array = []
	for c in m.connections:
		if ScadaNet.is_data(c):
			out.append(c)
	return out


func _ac_wires(m: GraphModel) -> int:
	var n := 0
	for c in m.connections:
		if str((c as Dictionary).get("polarity", "")) == "ac":
			n += 1
	return n


func _test_apply() -> void:
	var m := _model_with_controller()
	var s := _spec()
	var res := NetGraph.apply(m, s, {"ac_from": {"item": "ctl", "handle": "acOutput"}})
	_ok((res["added"] as Array).size() == 5, "five nodes added (%d)" % (res["added"] as Array).size())
	_ok(_data_wires(m).size() == 4, "four data wires (%d)" % _data_wires(m).size())
	_ok(_ac_wires(m) == 4, "AC to the four wall-powered devices, not the PoE AP (%d)" % _ac_wires(m))
	var ids: Dictionary = res["ids"]
	var sw := m.get_item(str(ids["d2"]))
	var ap := m.get_item(str(ids["d3"]))
	var hs := GraphPortService.resolved_handles(sw, STATICS)
	var hid: Array = []
	for h in hs:
		hid.append(str(h["id"]))
	_ok("p1" in hid and "p8" in hid and "input" in hid, "the switch has its catalog ports and its power input %s" % str(hid))
	var ah: Array = []
	for h in GraphPortService.resolved_handles(ap, STATICS):
		ah.append(str(h["id"]))
	_ok("eth0" in ah and "wifi" in ah, "the AP has eth0 and wifi %s" % str(ah))
	var poe_wire := {}
	for c in _data_wires(m):
		if (c as Dictionary).has("poe"):
			poe_wire = c
	_ok(not poe_wire.is_empty() and str(poe_wire["poe_from"]) == str(sw["id"]) and str(poe_wire["poe"]["std"]) == "at", "the AP's wire carries PoE+ from the switch")
	_ok(NetPower.powers(poe_wire, sw, ap), "NetPower sees the AP powered by its own ports")
	var d := NetSolve.solve(s)
	var sum := 0.0
	for gid in ids.values():
		sum += float((m.get_item(str(gid))["specs"] as Dictionary)["avg_watts"])
	_near(sum, float(d["totals"]["w_typ"]), 0.05, "the nodes' watts add up to the design's wall draw")
	var reached := GraphAcLoad._reachable_ac_load_ids(m)
	_ok(reached.has(str(ap["id"])), "the AP is a load, reached through its PoE switch")
	var w_on := GraphAcLoad.compute_watts_offline(m, false)
	_near(w_on, sum, 0.05, "GraphAcLoad counts the whole network")
	var r := ScadaNet.reach(m.items, m.connections)
	var bd_id := str(ids["d5"])
	_ok(bool(r["enforced"]) and bool(r["nodes"][bd_id]["ok"]), "the board is heard through the AP and switch")
	_ok(bool(r["internet"][bd_id]), "the board reaches the internet")
	_near(m.total_cost(), float(d["bom"]["total_usd"]), 0.05, "the graph's cost is the build list")
	# Idempotent.
	var again := NetGraph.apply(m, s, {"ac_from": {"item": "ctl", "handle": "acOutput"}})
	_ok((again["added"] as Array).is_empty() and (again["updated"] as Array).is_empty() and (again["removed"] as Array).is_empty(),
		"applying the same design twice changes nothing %s" % str(again))
	_ok(int(again["links_added"]) == 0 and int(again["links_removed"]) == 0 and int(again["links_kept"]) == 4, "wires kept")
	_ok(_ac_wires(m) == 4, "no second AC wire")
	# The switch off: its AP has no power, so the board goes quiet.
	var sws: Dictionary = (sw["specs"] as Dictionary).duplicate()
	sws["requested_state"] = "off"
	sws["current_state"] = "off"
	m.update_item(str(sw["id"]), {"specs": sws})
	reached = GraphAcLoad._reachable_ac_load_ids(m)
	_ok(not reached.has(str(ap["id"])), "a switch that is off powers no AP")
	var w_off := GraphAcLoad.compute_watts_offline(m, false)
	_ok(w_off < w_on - float(ap["specs"]["avg_watts"]) + 0.01, "the AP's watts go with the switch (%.2f → %.2f)" % [w_on, w_off])
	r = ScadaNet.reach(m.items, m.connections)
	_ok(str(r["nodes"][str(ap["id"])]["why"]) == "no power: its PoE switch is off", "the AP says why: %s" % str(r["nodes"][str(ap["id"])]["why"]))
	_ok(not bool(r["nodes"][bd_id]["ok"]), "the board is not heard")
	sws["requested_state"] = "on"
	sws["current_state"] = "on"
	m.update_item(str(sw["id"]), {"specs": sws})
	# Read back and apply again: nothing changes.
	var back := NetGraph.from_graph(m, "root", "camp")
	_ok((back["devices"] as Array).size() == 5 and (back["links"] as Array).size() == 4, "the graph reads back as the design")
	_ok(NetSpec.key_of(back) == NetSpec.key_of(s), "the read-back design solves the same")
	var rt := NetGraph.apply(m, back)
	_ok((rt["added"] as Array).is_empty() and (rt["removed"] as Array).is_empty() and int(rt["links_added"]) == 0,
		"read back + apply is a no-op %s" % str(rt))
	# Removing the AP removes its node and its two wires, nothing else.
	var s2 := NetSpec.resolve(s)
	NetSpec.remove_device(s2, "d3")
	var n_items := m.items.size()
	var rm := NetGraph.apply(m, s2)
	_ok((rm["removed"] as Array).size() == 1 and m.get_item(str(ap["id"])).is_empty(), "the AP's node is gone")
	_ok(m.items.size() == n_items - 1, "only one node removed")
	_ok(_data_wires(m).size() == 2, "its wires went with it (%d left)" % _data_wires(m).size())
	_ok(not m.get_item(bd_id).is_empty(), "the board stays")


func _test_legacy_and_hand_wired() -> void:
	# An older site: the four generic Network presets and a placed ESP board.
	var m := GraphModel.new()
	m.add_item({"id": "srv", "type": "appliance", "specs": ScadaNet.make_specs("server", "HA", 15.0)})
	m.add_item({"id": "sw", "type": "appliance", "specs": ScadaNet.make_specs("switch", "Switch", 4.0, {"ports": 5})})
	m.add_item({"id": "ap", "type": "appliance", "specs": ScadaNet.make_specs("ap", "AP", 8.0)})
	var bs := {"name": "Tank board", "model_id": "esplab_board", "avg_watts": 0.9, "requested_state": "on", "current_state": "on"}
	m.add_item({"id": "bd", "type": "appliance", "specs": bs})
	for c in [["srv", "data", "sw", "data_0"], ["sw", "data_1", "ap", "data"], ["ap", "wifi", "bd", "data"]]:
		m.add_connection({"polarity": "data", "source_item_id": c[0], "source_handle_id": c[1],
			"target_item_id": c[2], "target_handle_id": c[3]})
	var spec := NetGraph.from_graph(m)
	var models: Array = []
	for dv in spec["devices"] as Array:
		models.append(str(dv["model"]))
	models.sort()
	_ok(models == ["esp_board", "gen_ap_wifi6", "gen_mini_pc_n100", "gen_switch"], "older nodes read back as generics %s" % str(models))
	_ok((spec["links"] as Array).size() == 3, "their wires too")
	var wifi := 0
	for l in spec["links"] as Array:
		if str(l["kind"]) == "wifi":
			wifi += 1
	_ok(wifi == 1, "the board's Wi-Fi link is a Wi-Fi link")
	var n0 := m.items.size()
	var res := NetGraph.apply(m, spec)
	_ok(m.items.size() == n0 and (res["added"] as Array).is_empty(), "applying binds the existing nodes, makes none")
	var b2: Dictionary = m.get_item("bd")["specs"]
	_ok(str(b2["name"]) == "Tank board" and is_equal_approx(float(b2["avg_watts"]), 0.9) and str(b2.get("net_uid", "")) != "",
		"the placed board keeps its name and watts and joins the design")
	_ok(_data_wires(m).size() == 3, "three data wires after (%d)" % _data_wires(m).size())
	var r := ScadaNet.reach(m.items, m.connections)
	_ok(bool(r["nodes"]["bd"]["ok"]), "the board is still heard after the upgrade")
	var sw_h: Array = []
	for h in GraphPortService.resolved_handles(m.get_item("sw"), STATICS):
		sw_h.append(str(h["id"]))
	_ok("p1" in sw_h and not ("data_0" in sw_h), "the switch now has catalog ports %s" % str(sw_h))
	# A cable drawn by hand from a PoE switch to a PoE access point powers it.
	var m2 := _model_with_controller()
	var swp: Dictionary = NetGraph.preset("ui_usw_lite_8_poe")
	var app: Dictionary = NetGraph.preset("ui_u6_plus")
	m2.add_item({"id": "sw", "type": "appliance", "specs": (swp["specs"] as Dictionary).duplicate(true)})
	m2.add_item({"id": "ap", "type": "appliance", "specs": (app["specs"] as Dictionary).duplicate(true)})
	m2.add_connection({"polarity": "ac", "source_item_id": "ctl", "source_handle_id": "acOutput", "target_item_id": "sw", "target_handle_id": "input"})
	var hof := func(it: Dictionary) -> Array: return GraphPortService.resolved_handles(it, STATICS)
	var lr := ProcessEdit.link_data(m2, "sw", "ap", hof)
	_ok(bool(lr["ok"]), "the Cable tool joins two designed devices: %s" % str(lr.get("why", "")))
	var c2 := m2.get_connection(str(lr["id"]))
	_ok(str(c2["source_handle_id"]) == "p1" and str(c2["target_handle_id"]) == "eth0", "on a PoE port and the AP's eth0")
	_ok(NetPower.pd_source(m2.get_item("ap"), m2.connections, {"sw": m2.get_item("sw"), "ap": m2.get_item("ap")}) == "sw",
		"the hand-drawn cable powers the AP")
	_ok(GraphAcLoad._reachable_ac_load_ids(m2).has("ap"), "and the AP counts as a load")
	var m3 := GraphModel.new()
	m3.add_item({"id": "sw", "type": "appliance", "specs": (swp["specs"] as Dictionary).duplicate(true)})
	m3.add_item({"id": "ap", "type": "appliance", "specs": (app["specs"] as Dictionary).duplicate(true)})
	m3.add_connection({"polarity": "data", "source_item_id": "sw", "source_handle_id": "p5", "target_item_id": "ap", "target_handle_id": "eth0"})
	_ok(NetPower.pd_source(m3.get_item("ap"), m3.connections, {"sw": m3.get_item("sw"), "ap": m3.get_item("ap")}) == "",
		"a plain port powers nothing")
	var r3 := ScadaNet.reach(m3.items, m3.connections)
	_ok(str((r3["power"] as Dictionary)["ap"]["why"]) == "no power: it is not on a PoE port", "and the AP says so")


func _test_presets() -> void:
	var ps := NetGraph.library_presets()
	_ok(ps.size() >= 38, "library presets for the catalog (%d)" % ps.size())
	_ok(ComponentPresets.presets_for_category("network_devices").size() == ps.size(), "the library's Network devices category")
	var ap := NetGraph.preset("ui_u6_plus")
	_ok(str(ap["specs"]["power_via"]) == "poe" and str(ap["specs"]["poe_port"]) == "eth0", "a PoE AP preset says how it is powered")
	var sw := NetGraph.preset("ui_usw_lite_8_poe")
	_ok((sw["specs"]["net_ports"] as Array).size() == 8 and float(sw["specs"]["poe_budget_w"]) == 52.0, "a PoE switch preset carries its ports and budget")
	_ok(not (sw["specs"] as Dictionary).has("net_uid"), "a preset belongs to no design")
	var er := NetGraph.preset("ui_er_x")
	_ok(str(er["specs"]["power_via"]) == "dc_barrel" and str(er["specs"]["net_role"]) == "router", "the EdgeRouter X: a router on its DC adapter (an AC load through it for now)")
	_ok(float(er["specs"]["avg_watts"]) > 4.0, "its watts include the adapter's loss (%.2f)" % float(er["specs"]["avg_watts"]))
	var lb := NetGraph.preset("ui_lbe_5ac_gen2")
	_ok(str(lb["specs"]["net_role"]) == "bridge" and bool(lb["specs"]["radio_link"]), "a LiteBeam is a radio bridge")
	var hs: Array = []
	for h in ScadaNet.data_handles("bridge", lb["specs"]):
		hs.append(str(h["id"]))
	_ok(hs == ["eth0", "air"], "with eth0 and its radio side %s" % str(hs))
