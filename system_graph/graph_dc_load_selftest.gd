extends SceneTree

## Offline self-test for DC loads (F-021 Phase 2): GraphDcLoad's wiring rule
## (straight to the bank, through a DC-DC converter, through a controller's
## load output, off the bank), AC and DC counted once, the low-voltage cut
## (DcLedger.lvd_step, OCV thresholds on LFP and AGM), and the battery
## integrators that take DC loads (SiteProjection, ExperimentEnergyRun's
## input key, DcLedger.dc_loads_kw).
##   Godot --headless --path . --script system_graph/graph_dc_load_selftest.gd

const GraphModelScript := preload("res://system_graph/data/graph_model.gd")
const EXPECTED_CHECKS := 77

var _n := 0
var _fails := 0


func _ok(cond: bool, what: String) -> void:
	_n += 1
	if not cond:
		_fails += 1
		push_error("FAIL: " + what)
		print("  FAIL: " + what)


func _initialize() -> void:
	_test_direct()
	_test_not_wired_is_ac()
	_test_converter()
	_test_terminal()
	_test_chain_and_breaker()
	_test_off_bank()
	_test_off_and_packed()
	_test_lvd_step()
	_test_thresholds()
	_test_integrators()
	_test_handles()
	_test_cards()
	_test_wire_currents()
	_test_wire_losses()
	_test_islands()
	_test_camp_power_dc()
	_test_dc_breaker()
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("  FAIL: ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("graph_dc_load_selftest: %d checks, %d failed — %s" % [_n, _fails, "PASS" if _fails == 0 else "FAIL"])
	quit(0 if _fails == 0 else 1)


# ------------------------------------------------------------------ helpers

func _model() -> GraphModel:
	return GraphModelScript.new()


func _battery(m: GraphModel, id: String, v: float = 12.8, chem: String = "LiFePO4") -> void:
	m.add_item({"id": id, "type": "battery", "x": 0.0, "y": 300.0, "width": 110.0, "height": 80.0,
		"scope_id": "root", "specs": {"name": "%s battery" % chem, "voltage": v, "kwh": 1.28, "soc": 0.8}})


func _load(m: GraphModel, id: String, w: float, dc: bool = true, extra: Dictionary = {}) -> void:
	var sp := {"name": id, "avg_watts": w, "max_watts": w, "requested_state": "on", "dc_in": dc, "dc_v": 12.0}
	sp.merge(extra, true)
	m.add_item({"id": id, "type": "appliance", "x": 300.0, "y": 0.0, "width": 160.0, "height": 104.0,
		"scope_id": "root", "specs": sp})


func _ctrl(m: GraphModel, id: String, specs: Dictionary) -> void:
	m.add_item({"id": id, "type": "controller", "x": 200.0, "y": 0.0, "width": 140.0, "height": 120.0,
		"scope_id": "root", "specs": specs})


func _wire(m: GraphModel, a: String, ah: String, b: String, bh: String, pol: String = "") -> void:
	if pol.is_empty():
		pol = "negative" if ah.to_lower().contains("neg") else "positive"
	m.add_connection({"scope_id": "root", "polarity": pol,
		"source_item_id": a, "source_handle_id": ah, "target_item_id": b, "target_handle_id": bh})


func _pair(m: GraphModel, a: String, ap: String, an: String, b: String, bp: String, bn: String) -> void:
	_wire(m, a, ap, b, bp, "positive")
	_wire(m, a, an, b, bn, "negative")


# ------------------------------------------------------------------- tests

func _test_direct() -> void:
	var m := _model()
	_battery(m, "bat")
	_load(m, "fridge", 20.0)
	_pair(m, "fridge", "dcPositive", "dcNegative", "bat", "positive", "negative")
	var d := GraphDcLoad.compute(m)
	_ok(GraphDcLoad.is_dc_path(m, "fridge"), "a load wired + / − to the battery runs on DC")
	_ok(absf(float(d["direct_kw"]) - 0.020) < 1e-9, "straight to the bank: its 20 W (%.4f kW)" % float(d["direct_kw"]))
	_ok((d["terminals"] as Array).is_empty(), "no load terminal on the way")
	_ok(str(((d["by_item"] as Dictionary)["fridge"] as Dictionary)["via"]) == "bank", "via the bank")
	_ok(absf(DcLedger.dc_loads_kw(d, {}) - 0.020) < 1e-12, "dc_loads_kw = 20 W")


func _test_not_wired_is_ac() -> void:
	var m := _model()
	_battery(m, "bat")
	_ctrl(m, "inv", {"overload_watts": 3000.0})
	_load(m, "lamp", 40.0, true)
	_wire(m, "inv", "acOutput", "lamp", "input", "ac")
	_ok(not GraphDcLoad.is_dc_path(m, "lamp"), "a DC-capable load wired only to AC stays AC")
	_ok(absf(GraphAcLoad.compute_watts_offline(m, false) - 40.0) < 1e-9, "and counts in the AC sum")
	_ok(str((GraphDcLoad.compute(m)["off_bank"] as Dictionary).get("lamp", "")) == "", "no DC + wire: not reported off-bank")
	# Wire its DC too: it leaves the AC sum (counted once, on DC).
	_pair(m, "lamp", "dcPositive", "dcNegative", "bat", "positive", "negative")
	_ok(GraphDcLoad.is_dc_path(m, "lamp"), "both wired: DC wins")
	_ok(GraphAcLoad.compute_watts_offline(m, false) == 0.0, "and the AC sum drops it (counted once)")
	_ok(absf(float(GraphDcLoad.compute(m)["direct_kw"]) - 0.040) < 1e-9, "the DC side has it")
	_ok(GraphAcLoad.demand_watts(m) == 0.0, "AC demand drops it too")


func _test_converter() -> void:
	var m := _model()
	_battery(m, "bat", 25.6)
	_ctrl(m, "orion", {"kind": "dc_dc", "conversion_efficiency": 0.87})
	_load(m, "router", 10.0)
	_pair(m, "orion", "batteryPositive", "batteryNegative", "bat", "positive", "negative")
	_pair(m, "router", "dcPositive", "dcNegative", "orion", "loadPositive", "loadNegative")
	var d := GraphDcLoad.compute(m)
	_ok(absf(float(d["direct_kw"]) - 0.010 / 0.87) < 1e-9, "through a converter: 10 W ÷ 0.87 (%.5f kW)" % float(d["direct_kw"]))
	_ok(absf(float(d["conv_loss_kw"]) - (0.010 / 0.87 - 0.010)) < 1e-9, "the converter's loss is reported")
	_ok(str(((d["by_item"] as Dictionary)["router"] as Dictionary)["via"]) == "converter", "via the converter")
	# The inspector's percent field wins over the 0..1 key.
	var sp: Dictionary = (m.get_item("orion")["specs"] as Dictionary).duplicate()
	sp["conversion_efficiency_pct"] = 95.0
	m.update_item("orion", {"specs": sp})
	_ok(absf(float(GraphDcLoad.compute(m)["direct_kw"]) - 0.010 / 0.95) < 1e-9, "a percent typed in the inspector is used")


func _test_terminal() -> void:
	var m := _model()
	_battery(m, "bat")
	_ctrl(m, "rover", {"max_load_amps": 20.0, "lvd_soc_pct": 25.0, "lvr_soc_pct": 50.0})
	_load(m, "lights", 10.0)
	_pair(m, "rover", "batteryPositive", "batteryNegative", "bat", "positive", "negative")
	_pair(m, "lights", "dcPositive", "dcNegative", "rover", "loadPositive", "loadNegative")
	var d := GraphDcLoad.compute(m)
	_ok(float(d["direct_kw"]) == 0.0, "a load-output load is not in the direct part")
	var terms: Array = d["terminals"]
	_ok(terms.size() == 1 and str((terms[0] as Dictionary)["id"]) == "rover", "it is listed under the controller")
	_ok(absf(float((terms[0] as Dictionary)["lvd"]) - 0.25) < 1e-9 and absf(float((terms[0] as Dictionary)["lvr"]) - 0.50) < 1e-9,
		"the controller's own cut-off and reconnect")
	_ok(absf(DcLedger.dc_loads_kw(d, {}) - 0.010) < 1e-12, "on: 10 W")
	_ok(DcLedger.dc_loads_kw(d, {"rover": true}) == 0.0, "cut: 0 W")


func _test_chain_and_breaker() -> void:
	var m := _model()
	_battery(m, "bat")
	m.add_item({"id": "fuse", "type": "breaker", "x": 0.0, "y": 0.0, "width": 80.0, "height": 60.0,
		"scope_id": "root", "specs": {"closed": true}})
	_load(m, "a", 5.0)
	_load(m, "b", 7.0)
	_wire(m, "bat", "positive", "fuse", "input")
	_wire(m, "fuse", "output", "a", "dcPositive")
	_wire(m, "a", "dcPositive", "b", "dcPositive")
	_wire(m, "a", "dcNegative", "bat", "negative")
	_wire(m, "b", "dcNegative", "bat", "negative")
	_ok(GraphDcLoad.is_dc_path(m, "a") and GraphDcLoad.is_dc_path(m, "b"),
		"loads sharing one + feed through a DC breaker both reach the bank")
	_ok(absf(float(GraphDcLoad.compute(m)["direct_kw"]) - 0.012) < 1e-9, "5 W + 7 W")
	var sp: Dictionary = (m.get_item("fuse")["specs"] as Dictionary).duplicate()
	sp["closed"] = false
	m.update_item("fuse", {"specs": sp})
	_ok(not GraphDcLoad.is_dc_path(m, "a"), "an open breaker cuts them off the bank")


func _wire_amps(d: Dictionary, m: GraphModel, a: String, ah: String) -> float:
	for c in m.connections:
		if str(c.get("source_item_id", "")) == a and str(c.get("source_handle_id", "")) == ah:
			return float(((d["wires"] as Dictionary).get(str(c["id"]), {}) as Dictionary).get("amps", -1.0))
	return -1.0


func _test_wire_currents() -> void:
	var m := _model()
	_battery(m, "bat", 12.8)
	_load(m, "fridge", 25.6, true, {"dc_v": 0.0})
	_pair(m, "fridge", "dcPositive", "dcNegative", "bat", "positive", "negative")
	var d := GraphDcLoad.compute(m, null, null, 0)
	_ok(absf(_wire_amps(d, m, "fridge", "dcPositive") - 2.0) < 1e-6, "25.6 W at the 12.8 V bank: 2 A on the +")
	_ok(absf(_wire_amps(d, m, "fridge", "dcNegative") - 2.0) < 1e-6, "and 2 A back on the −")
	# Same watts behind a converter on a 51.2 V bank: the load side at 12 V,
	# the bank side at the bank's voltage, carrying the converter's loss too.
	var m2 := _model()
	_battery(m2, "bat", 51.2)
	_ctrl(m2, "orion", {"kind": "dc_dc", "conversion_efficiency": 0.8, "system_voltage": 12.0})
	_load(m2, "router", 24.0, true, {"dc_v": 0.0})
	_pair(m2, "orion", "batteryPositive", "batteryNegative", "bat", "positive", "negative")
	_pair(m2, "router", "dcPositive", "dcNegative", "orion", "loadPositive", "loadNegative")
	var d2 := GraphDcLoad.compute(m2, null, null, 0)
	_ok(absf(_wire_amps(d2, m2, "router", "dcPositive") - 2.0) < 1e-6, "load side: 24 W at the converter's 12 V = 2 A")
	_ok(absf(_wire_amps(d2, m2, "orion", "batteryPositive") - 30.0 / 51.2) < 1e-6,
		"bank side: 30 W (24 ÷ 0.8) at 51.2 V = %.3f A" % _wire_amps(d2, m2, "orion", "batteryPositive"))
	var e: Dictionary = (d2["by_item"] as Dictionary)["router"]
	_ok(absf(float(e["volts"]) - 12.0) < 1e-9 and absf(float(e["amps"]) - 2.0) < 1e-9, "the load reads 2 A at 12 V")
	_ok(float(d2["wire_loss_kw"]) == 0.0, "losses off: nothing added")
	# The wiring sheet's fuse on a DC load's wire: the load's most at its voltage.
	var c_load: Dictionary = m2.connections[2]
	_ok(absf(WireSheet._insert_amps(m2, c_load) - 2.0) < 1e-6 and WireSheet._insert_volts(m2, "router", "orion") == 12.0,
		"wire sheet: the router's wire carries 2 A at 12 V (%.2f A)" % WireSheet._insert_amps(m2, c_load))
	var c_bank: Dictionary = m2.connections[0]
	_ok(absf(WireSheet._insert_amps(m2, c_bank) - 30.0 / 51.2) < 1e-6,
		"and the converter's bank wire what was measured on it")


func _test_wire_losses() -> void:
	var m := _model()
	_battery(m, "bat", 12.0)
	_load(m, "pump", 120.0, true, {"dc_v": 0.0})
	_pair(m, "pump", "dcPositive", "dcNegative", "bat", "positive", "negative")
	for c in m.connections:
		c["route_length_m"] = 20.0
		c["conduit_type"] = "dc_solar"
	var off := GraphDcLoad.compute(m, null, null, 0)
	var on := GraphDcLoad.compute(m, null, null, 1)
	var loss := float(on["wire_loss_kw"])
	_ok(loss > 0.0, "losses on: a 20 m run at 10 A loses something (%.1f W)" % (loss * 1000.0))
	_ok(absf(float(on["direct_kw"]) - float(off["direct_kw"]) - loss) < 1e-12, "and the battery pays it")
	var c0: Dictionary = m.connections[0]
	var a := float(c0.get("dc_amps", 0.0))
	_ok(absf(a - 10.0) < 1e-6, "the wire carries its current as telemetry (%.2f A)" % a)
	_ok(float(c0.get("drop_pct", 0.0)) > 0.0 and float(c0.get("loss_w", 0.0)) > 0.0, "and its drop and loss")
	# 10 AWG: 6.6 mΩ/m loop = 3.3 mΩ/m a conductor; 10 A over 20 m on two legs = 13.2 W.
	_ok(absf(loss * 1000.0 - 13.2) < 1e-6, "by hand: 2 × 10² × 0.0033 × 20 = 13.2 W")
	# Twice the length, twice the loss (I²R).
	for c in m.connections:
		c["route_length_m"] = 40.0
	var on2 := GraphDcLoad.compute(m, null, null, 1)
	_ok(absf(float(on2["wire_loss_kw"]) - 2.0 * loss) < loss * 1e-6, "twice the run: twice the loss")


func _test_islands() -> void:
	var m := _model()
	_battery(m, "site_bat", 51.2)
	m.add_item({"id": "van", "type": "compound", "x": 0.0, "y": 0.0, "width": 200.0, "height": 120.0,
		"scope_id": "root", "child_scope_id": "van_in", "specs": {"name": "Van", "vehicle_prop_id": "p1"}})
	m.add_item({"id": "van_bat", "type": "battery", "x": 0.0, "y": 0.0, "width": 110.0, "height": 80.0,
		"scope_id": "van_in", "specs": {"name": "House battery", "voltage": 12.8, "kwh": 2.56, "soc": 0.8}})
	m.add_item({"id": "van_fridge", "type": "appliance", "x": 0.0, "y": 0.0, "width": 160.0, "height": 104.0,
		"scope_id": "van_in", "specs": {"name": "Fridge", "avg_watts": 45.0, "max_watts": 45.0,
			"requested_state": "on", "dc_in": true, "dc_v": 12.0}})
	m.add_connection({"scope_id": "van_in", "polarity": "positive", "source_item_id": "van_fridge",
		"source_handle_id": "dcPositive", "target_item_id": "van_bat", "target_handle_id": "positive"})
	m.add_connection({"scope_id": "van_in", "polarity": "negative", "source_item_id": "van_fridge",
		"source_handle_id": "dcNegative", "target_item_id": "van_bat", "target_handle_id": "negative"})
	var topo := GraphDcLoad.topology(m)
	var d := GraphDcLoad.compute(m)
	_ok((topo["island_loads"] as Dictionary).has("van_fridge"), "a vehicle's fridge on its own battery is an island load")
	_ok(float(d["direct_kw"]) == 0.0, "and never the site battery's")
	_ok(not GraphAcLoad.compute_watts_offline(m, false) > 0.0, "nor the site's AC")


func _test_camp_power_dc() -> void:
	var spec := {"battery_kwh": 2.0, "pv_wp": 0.0, "base_load_w": 0.0, "inverter_w": 1000.0}
	var st := {"soc_kwh": 1.0}
	CampPowerModel.step(spec, st, 0, 12.0, 0.0, 1.0, 0.0)
	var base := float(st["soc_kwh"])
	var spec2 := spec.duplicate()
	spec2["dc_load_w"] = 50.0
	var st2 := {"soc_kwh": 1.0}
	CampPowerModel.step(spec2, st2, 0, 12.0, 0.0, 1.0, 0.0)
	_ok(absf((base - float(st2["soc_kwh"])) - 0.050 / CampPowerModel.DISCHARGE_EFF) < 1e-9,
		"an island's 50 W DC load drains its battery 50 Wh ÷ discharge eff in an hour")
	_ok(absf(float(st2["dc_load_kw"]) - 0.050) < 1e-12 and absf(float(st2["inverter_kw"]) - float(st["inverter_kw"])) < 1e-12,
		"reported as DC loads, not as inverter draw")


## The Process lens's Breaker tool on a DC line: it goes in the + (even when
## the − of the pair was clicked), the load still reaches the bank through it
## closed, and tripped it does not.
func _test_dc_breaker() -> void:
	var m := _model()
	_battery(m, "bat", 12.8)
	_load(m, "pump", 120.0)
	_pair(m, "pump", "dcPositive", "dcNegative", "bat", "positive", "negative")
	GraphDcLoad.compute(m, null, null, 0)   # stamps dc_volts on the wires
	var neg_id := ""
	for c in m.connections:
		if str(c.get("polarity", "")) == "negative":
			neg_id = str(c["id"])
	var r := ProcessEdit.split_power(m, neg_id, 15.0)
	var br := m.get_item(str(r.get("id", "")))
	_ok(bool(r.get("ok", false)) and BreakerTrip.is_dc_breaker(br), "a DC breaker goes into the line")
	var on_plus := false
	for c in m.connections:
		if str(c.get("target_item_id", "")) == str(br.get("id", "")) or str(c.get("source_item_id", "")) == str(br.get("id", "")):
			on_plus = on_plus or str(c.get("polarity", "")) == "positive"
	_ok(on_plus, "in the + wire, though the − was clicked")
	_ok(absf(float((br["specs"] as Dictionary).get("volts", 0.0)) - 12.0) < 1e-6, "at the line's 12 V (the load's)")
	_ok(GraphDcLoad.is_dc_path(m, "pump") and absf(float(GraphDcLoad.compute(m, null, null, 0)["direct_kw"]) - 0.12) < 1e-9,
		"closed, the pump still runs on the bank")
	# 10 A on a 15 A breaker holds; 32 A (over 2 × rating) trips at once.
	var bs: Dictionary = br["specs"]
	_ok(not BreakerTrip.step(bs, 10.0 * 12.0, 1.0).has("closed"), "10 A on 15 A holds")
	var trip := BreakerTrip.step(bs, 32.0 * 12.0, 1.0)
	var bs2 := bs.duplicate()
	bs2.merge(trip, true)
	m.update_item(str(br["id"]), {"specs": bs2})
	GraphDcLoad.invalidate()
	_ok(bool(trip.get("tripped", false)) and not GraphDcLoad.is_dc_path(m, "pump"), "32 A trips it, and the pump is off the bank")


func _test_off_bank() -> void:
	var m := _model()
	_load(m, "lonely", 10.0)
	m.add_item({"id": "x", "type": "appliance", "x": 0.0, "y": 0.0, "width": 10.0, "height": 10.0,
		"scope_id": "root", "specs": {}})
	_wire(m, "lonely", "dcPositive", "x", "input")
	var d := GraphDcLoad.compute(m)
	_ok(not GraphDcLoad.is_dc_path(m, "lonely"), "a + leg to no battery is not on the bank")
	_ok(str((d["off_bank"] as Dictionary).get("lonely", "")).contains("no battery"), "and says why")
	_ok(DcLedger.dc_loads_kw(d, {}) == 0.0, "it costs the site battery nothing")


func _test_off_and_packed() -> void:
	var m := _model()
	_battery(m, "bat")
	_load(m, "fan", 30.0, true, {"requested_state": "off"})
	_pair(m, "fan", "dcPositive", "dcNegative", "bat", "positive", "negative")
	_ok(GraphDcLoad.is_dc_path(m, "fan") and float(GraphDcLoad.compute(m)["direct_kw"]) == 0.0,
		"a DC load switched off draws nothing")
	var bs: Dictionary = (m.get_item("bat")["specs"] as Dictionary).duplicate()
	bs["packed_3d"] = true
	m.update_item("bat", {"specs": bs})
	_ok(not GraphDcLoad.is_dc_path(m, "fan"), "a crated battery is no bank")


func _test_lvd_step() -> void:
	var terms := [{"id": "c", "lvd": 0.2, "lvr": 0.4}]
	var cut := DcLedger.lvd_step({}, 0.5, terms)
	_ok(cut.is_empty(), "above the cut-off: on")
	cut = DcLedger.lvd_step(cut, 0.2, terms)
	_ok(bool(cut.get("c", false)), "at the cut-off: off")
	cut = DcLedger.lvd_step(cut, 0.3, terms)
	_ok(bool(cut.get("c", false)), "between: stays off (the reconnect band)")
	cut = DcLedger.lvd_step(cut, 0.4, terms)
	_ok(cut.is_empty(), "at the reconnect level: back on")
	cut = DcLedger.lvd_step(cut, 0.3, terms)
	_ok(cut.is_empty(), "between, coming down: stays on")
	_ok(DcLedger.dc_loads_kw({}, {}) == 0.0, "no DC loads: exactly 0")


func _test_thresholds() -> void:
	var m := _model()
	_battery(m, "lfp", 12.8, "LiFePO4")
	_battery(m, "agm", 12.0, "AGM")
	var def := GraphDcLoad.lvd_thresholds(m, {"specs": {}}, "lfp")
	_ok(bool(def["estimate"]) and absf(float(def["lvd"]) - 0.2) < 1e-9, "no setting: the flagged 20 % / 40 %")
	# AGM, 6 cells: 12.0 V at rest = 2.0 V a cell. Hand: the AGM OCV table puts
	# 2.0 V where BattChem.soc_from_ocv says; the threshold is that SOC.
	var agm := GraphDcLoad.lvd_thresholds(m, {"specs": {"lvd_v": 12.0, "lvr_v": 12.6}}, "agm")
	var want := BattChem.soc_from_ocv("AGM", 2.0)
	_ok(not bool(agm["estimate"]) and absf(float(agm["lvd"]) - maxf(want, 0.05)) < 1e-9,
		"AGM 12.0 V = %.2f SOC (OCV per cell)" % float(agm["lvd"]))
	_ok(float(agm["lvr"]) > float(agm["lvd"]), "its reconnect is above it")
	# LFP, 4 cells: a 12.0 V setting is 3.0 V a cell, below the resting
	# curve's first point, so the floor applies (a loaded voltage reads low).
	var lfp := GraphDcLoad.lvd_thresholds(m, {"specs": {"lvd_v": 12.0}}, "lfp")
	_ok(absf(float(lfp["lvd"]) - maxf(BattChem.soc_from_ocv("LFP", 3.0), 0.05)) < 1e-9,
		"LFP 12.0 V: floored at 5 %% (got %.3f)" % float(lfp["lvd"]))


func _test_integrators() -> void:
	# SiteProjection: 4 h of night, a 100 W load output cut at 50 %: the bank
	# starts at 52 %. The cut is checked before each 0.25 h step, so the first
	# step still runs (0.025 kWh, down to 49.5 %) and the rest are cut.
	var dc := {"direct_kw": 0.0, "terminals": [{"id": "c", "kw": 0.1, "lvd": 0.5, "lvr": 0.8}]}
	var night := func(_h: float) -> Dictionary:
		return {"solar_kw": 0.0, "aux_kw": 0.0, "load_kw": 0.0}
	var p := SiteProjection.project(0.0, 4.0, 0.25, night, 1.0, 0.52, 1.0, 1.0, 10.0, 20.0, {}, dc)
	_ok(absf(float(p["dc_loads_kwh"]) - 0.025) < 1e-6, "projection: 0.025 kWh then cut (%.4f)" % float(p["dc_loads_kwh"]))
	_ok(absf(float(p["dc_cut_h"]) - 3.75) < 1e-6, "cut for the other 3.75 h")
	_ok(absf(float(p["soc_end"]) - 0.495) < 1e-6, "and the bank stays at 49.5 %")
	# Without DC loads, the old answer.
	var p0 := SiteProjection.project(0.0, 4.0, 0.25, night, 1.0, 0.52, 1.0, 1.0, 10.0, 20.0)
	_ok(float(p0["soc_end"]) == 0.52 and float(p0["dc_loads_kwh"]) == 0.0, "no DC loads: unchanged")
	# Direct loads run with the inverter shed.
	var dc2 := {"direct_kw": 0.05, "terminals": []}
	var p2 := SiteProjection.project(0.0, 2.0, 1.0, night, 1.0, 0.05, 1.0, 1.0, 10.0, 20.0, {}, dc2)
	_ok(float(p2["dc_loads_kwh"]) > 0.0, "direct DC loads draw even with the AC shed")


func _test_handles() -> void:
	var hs := GraphPortService.resolved_handles({"type": "appliance", "specs": {"dc_in": true}},
		preload("res://system_graph/graph_canvas.gd").HANDLES)
	var ids := hs.map(func(h): return str((h as Dictionary)["id"]))
	_ok(ids.has("input") and ids.has("dcPositive") and ids.has("dcNegative"), "a DC load has its AC input and + / −")
	var plain := GraphPortService.resolved_handles({"type": "controller", "specs": {}},
		preload("res://system_graph/graph_canvas.gd").HANDLES)
	_ok(not plain.any(func(h): return str((h as Dictionary)["id"]).begins_with("load")),
		"a controller with no load output shows no load terminals")


func _test_cards() -> void:
	var conv := GraphCardSpecs.for_item({"type": "controller", "specs": {"kind": "dc_dc", "dcdc_out_w": 12.0,
		"dcdc_in_w": 13.79, "conversion_efficiency": 0.87, "max_charge_amps": 30.0, "system_voltage": 12}}, {})
	_ok(str(conv.get("chip", "")) == "DC-DC" and str(conv.get("hero", "")).begins_with("12"),
		"a converter's card shows what it delivers (%s, %s)" % [str(conv.get("chip", "")), str(conv.get("hero", ""))])
	_ok(str(conv.get("footer", "")).contains("87"), "and its efficiency")
	var cut := GraphCardSpecs.for_item({"type": "appliance", "specs": {"avg_watts": 10.0, "requested_state": "on",
		"current_state": "off", "dc_fed": "cut"}}, {})
	_ok(str(cut.get("footer", "")).contains("battery low"), "a DC load cut off says so, not \"Waiting for AC\"")
	var on := GraphCardSpecs.for_item({"type": "appliance", "specs": {"avg_watts": 10.0, "requested_state": "on",
		"current_state": "on", "dc_fed": "bank"}}, {})
	_ok(str(on.get("footer", "")) == "On the battery (DC)", "a running DC load says it is on the battery")
	var on2 := GraphCardSpecs.for_item({"type": "appliance", "specs": {"avg_watts": 24.0, "requested_state": "on",
		"current_state": "on", "dc_fed": "converter", "dc_amps": 2.0, "dc_bus_v": 12.0}}, {})
	_ok(str(on2.get("footer", "")).contains("2") and str(on2.get("footer", "")).contains("12"),
		"with its current: %s" % str(on2.get("footer", "")))
	var conv2 := GraphCardSpecs.for_item({"type": "controller", "specs": {"kind": "dc_dc", "dcdc_out_w": 24.0,
		"dcdc_out_a": 2.0, "conversion_efficiency": 0.87, "system_voltage": 12}}, {})
	_ok(str(conv2.get("footer", "")).begins_with("2") and str(conv2.get("footer", "")).contains("87"),
		"a converter's output current beside its efficiency: %s" % str(conv2.get("footer", "")))
