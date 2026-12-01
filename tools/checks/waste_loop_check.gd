extends RefCounted

## The typed packaging-waste loop LIVE in a world (plans/
## FOOD_WASTE_REALISM_PLAN.md Phase 9). Sandbox:
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/waste_loop_check.gd -Label waste_loop -Timeout 1200
## Builds the v12 chain on the live graph — Supply Stores (whose preset
## manifest seeds REAL items) → Unpack & Sort → typed bins → Can Crusher /
## Glass Crusher / Cardboard Shredder → scrap / cullet / biomass — runs the
## world clock with the graph CLOSED, and asserts: the manifest seeded the
## ledger, the unpack sorts ITEMS into the bins, the bin-level automations
## switch the crushers on past 70 % and off again under 5 %, and the
## products grow. Bins are shrunk so the thresholds arrive in sim-hours.

var _fails: Array = []


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("waste-loop %s: %s%s" % ["PASS" if cond else "FAIL", what,
		"" if detail.is_empty() else " (%s)" % detail])
	if not cond:
		_fails.append(what)


func _add(model, id: String, label: String, set_specs: Dictionary = {}) -> void:
	var pre: Dictionary = ComponentPresets.find_preset_by_label(label)
	var specs: Dictionary = (pre.get("specs", {}) as Dictionary).duplicate(true)
	specs.merge(set_specs, true)
	model.add_item({"id": id, "type": str(pre.get("type", "resource")), "scope_id": "root",
		"x": 100.0 + 90.0 * float(model.items.size() % 8), "y": 100.0 + 110.0 * float(model.items.size() / 8),
		"width": float(pre.get("width", 90.0)), "height": float(pre.get("height", 100.0)),
		"specs": specs})


func _wire(model, a: String, ah: String, b: String, bh: String) -> void:
	model.add_connection({"id": "wl_%s_%s" % [a, b.right(6) + bh], "scope_id": "root",
		"polarity": "resource", "source_item_id": a, "source_handle_id": ah,
		"target_item_id": b, "target_handle_id": bh, "waypoints": [], "route_3d": []})


func _lvl(model, id: String) -> float:
	return float(((model.get_item(id) as Dictionary).get("specs", {}) as Dictionary).get("level", 0.0))


func _kg(model, id: String) -> float:
	var sp: Dictionary = (model.get_item(id) as Dictionary).get("specs", {})
	return clampf(float(sp.get("level", 0.0)), 0.0, 1.0) * float(sp.get("capacity_qty", 0.0))


## "running" / "blocked:output_full" / "ready" — lowercase on purpose (the
## harness counts literal PASS/FAIL tokens).
func _state(model, id: String) -> String:
	var sp: Dictionary = (model.get_item(id) as Dictionary).get("specs", {})
	var s := str(sp.get("node_state", "?")).to_lower()
	var r := str(sp.get("node_state_reason", "")).to_lower()
	var req := str(sp.get("requested_state", ""))
	return s + ("" if r.is_empty() else ":" + r) + ("" if req.is_empty() else "/" + req)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var gv := ServiceLocator.graph()
	var model = gv.get("model")
	var engine = gv.get("_resource_flow")
	_ok(gv != null and engine != null, "graph view + engine")
	main.set("time_scale", 0.0)
	main.set("day_time", 12.0)   # noon: the site's AC is up
	var h0 := float(main.call("get_absolute_hours"))

	# -- the v12 chain, on the live graph ------------------------------------
	# A check-sized basket, 12 kg in all. The unpack draws MIXED (take_mixed:
	# every product in its basket ratio), so all four waste streams arrive
	# from the first sim-hour and every bin's rule can fire within the run.
	# Pasta boxes are 30 g each, so the card stream needs plenty of pasta
	# for the card bin's 70 % rule to reach its threshold in-run.
	_add(model, "wl_sup", "Supply Stores (packaged food)",
		{"capacity_qty": 100.0, "level": 0.12, "manifest": {
			"5000157024671": 11, "3017624010701": 5, "8076802085738": 12, "0028400090896": 5}})
	_add(model, "wl_pan", "Food Store (50 kg)", {"level": 0.0})
	_add(model, "wl_unpack", "Unpack & Sort Supplies", {"requested_state": "on"})
	_add(model, "wl_plastic", "Waste Plastic Bin", {"level": 0.0, "capacity_qty": 2.0})
	_add(model, "wl_pack", "Packaging Waste Bin", {"level": 0.0})
	_add(model, "wl_cans", "Steel Cans Bin", {"capacity_qty": 0.4})
	_add(model, "wl_glass", "Glass Bin", {"capacity_qty": 0.5})
	_add(model, "wl_card", "Cardboard Bin", {"capacity_qty": 0.3})
	_add(model, "wl_crusher", "Can Crusher & Baler", {"requested_state": "off"})
	_add(model, "wl_gcrush", "Glass Crusher", {"requested_state": "off"})
	_add(model, "wl_shred", "Cardboard Shredder", {"requested_state": "off"})
	_add(model, "wl_scrap", "Scrap Metal Store")
	_add(model, "wl_cullet", "Cullet Store")
	_add(model, "wl_bio", "Biomass Store", {"level": 0.0})
	# Unpack output port order: food 0, pet 1, hdpe 2, film 3, mixed 4,
	# alu 5, steel 6, glass 7, card 8, paper 9, plastic 10, packaging 11.
	_wire(model, "wl_sup", "output", "wl_unpack", "res_in_0")
	_wire(model, "wl_unpack", "res_out_0", "wl_pan", "input")
	for p in [1, 2, 3, 4, 10]:
		_wire(model, "wl_unpack", "res_out_%d" % p, "wl_plastic", "input")
	_wire(model, "wl_unpack", "res_out_5", "wl_cans", "input")
	_wire(model, "wl_unpack", "res_out_6", "wl_cans", "input")
	_wire(model, "wl_unpack", "res_out_7", "wl_glass", "input")
	_wire(model, "wl_unpack", "res_out_8", "wl_card", "input")
	_wire(model, "wl_unpack", "res_out_9", "wl_card", "input")
	_wire(model, "wl_unpack", "res_out_11", "wl_pack", "input")
	_wire(model, "wl_cans", "output", "wl_crusher", "res_in_0")
	_wire(model, "wl_cans", "output", "wl_crusher", "res_in_1")
	_wire(model, "wl_crusher", "res_out_0", "wl_scrap", "input")
	_wire(model, "wl_glass", "output", "wl_gcrush", "res_in_0")
	_wire(model, "wl_gcrush", "res_out_0", "wl_cullet", "input")
	_wire(model, "wl_card", "output", "wl_shred", "res_in_0")
	_wire(model, "wl_card", "output", "wl_shred", "res_in_1")
	_wire(model, "wl_shred", "res_out_0", "wl_bio", "input")
	# An AC machine needs a wire on power_in (_processor_has_power's
	# _has_ac_power_wire rule) — the site's own controller feeds them, as the
	# simkit builder's auto-wiring does in the kernel.
	var ctrl_id := ""
	for it: Dictionary in model.items_of_type("controller"):
		ctrl_id = str(it.get("id", ""))
		break
	_ok(not ctrl_id.is_empty(), "the site has a controller to power the machines")
	for mid0 in ["wl_unpack", "wl_crusher", "wl_gcrush", "wl_shred"]:
		model.add_connection({"id": "wl_ac_%s" % mid0, "scope_id": "root",
			"polarity": "ac", "source_item_id": ctrl_id, "source_handle_id": "acOutput",
			"target_item_id": str(mid0), "target_handle_id": "power_in",
			"waypoints": [], "route_3d": []})
	# The v12 automations, on the LIVE ids: crush past 70 %, stop under 5 %.
	for m in [["wl_crusher", "wl_cans"], ["wl_gcrush", "wl_glass"], ["wl_shred", "wl_card"]]:
		var mid := str(m[0])
		var bid := str(m[1])
		var sp: Dictionary = ((model.get_item(mid) as Dictionary).get("specs", {}) as Dictionary).duplicate(true)
		sp["graph_automations"] = [
			{"id": "%s_on" % mid, "alias": "Crush when the bin fills", "enabled": true,
				"triggers": [{"kind": "numeric", "entity_id": "tank.%s.level" % bid, "above": 70.0}],
				"conditions": [], "actions": [{"kind": "scene_node", "command": "turn_on"}]},
			{"id": "%s_off" % mid, "alias": "Stop once it is nearly empty", "enabled": true,
				"triggers": [{"kind": "numeric", "entity_id": "tank.%s.level" % bid, "below": 5.0}],
				"conditions": [], "actions": [{"kind": "scene_node", "command": "turn_off"}]},
		]
		model.update_item(mid, {"specs": sp})
	var insp: Variant = gv.get("_inspector_panel")
	if insp != null:
		insp.call("sync_all_load_automations", model)
	await tree.process_frame
	await tree.process_frame

	# -- the manifest seeded real items ---------------------------------------
	var led = engine.call("ensure_item_ledger", "wl_sup")
	_ok(led != null and int(led.call("total_count_at", h0)) > 0,
		"the manifest seeded the supply store's ledger",
		str(led.call("counts_at", h0)) if led != null else "null")
	var kg0: float = float(led.call("kg_at", h0)) if led != null else 0.0
	_ok(absf(kg0 - 12.0) < 0.7, "…scaled to the store's own 12 kg", "%.2f" % kg0)

	# -- live for ~8 sim hours with the graph closed ---------------------------
	main.set("time_scale", 450.0 / 3600.0)
	var crusher_fired := {"wl_crusher": false, "wl_gcrush": false, "wl_shred": false}
	var bins_peaked := {"wl_cans": 0.0, "wl_glass": 0.0, "wl_card": 0.0}
	# Peak ITEM counts, latched mid-run: a working loop CRUSHES the bins
	# empty (the drain reconcile takes the items with the kg), so the end
	# state is rightly bare.
	var jars_peak := 0
	var cans_peak := 0
	var deadline := Time.get_ticks_msec() + 180000
	var tick := 0
	while float(main.call("get_absolute_hours")) < h0 + 8.0 and Time.get_ticks_msec() < deadline:
		await tree.create_timer(0.5).timeout
		for mid in crusher_fired:
			if str(((model.get_item(mid) as Dictionary).get("specs", {}) as Dictionary).get("requested_state", "")) == "on":
				crusher_fired[mid] = true
		for bid in bins_peaked:
			bins_peaked[bid] = maxf(float(bins_peaked[bid]), _lvl(model, str(bid)))
		var now_h := float(main.call("get_absolute_hours"))
		var gl0 = engine.call("item_ledger", "wl_glass")
		if gl0 != null:
			jars_peak = maxi(jars_peak, int(gl0.call("counts_at", now_h).get("glass_jar_400", 0)))
		var cl0 = engine.call("item_ledger", "wl_cans")
		if cl0 != null:
			cans_peak = maxi(cans_peak, int(cl0.call("counts_at", now_h).get("steel_can_400", 0)))
		tick += 1
		if tick % 6 == 0:
			print("waste-loop t=+%.2fh  unpack=%s  crusher=%s  gcrush=%s  shred=%s" % [
				float(main.call("get_absolute_hours")) - h0,
				_state(model, "wl_unpack"), _state(model, "wl_crusher"),
				_state(model, "wl_gcrush"), _state(model, "wl_shred")])
			print("  bins: cans %.2f glass %.2f card %.2f plastic %.2f  out: scrap %.3f cullet %.3f bio %.3f  sup %.2f" % [
				_lvl(model, "wl_cans"), _lvl(model, "wl_glass"), _lvl(model, "wl_card"),
				_lvl(model, "wl_plastic"), _kg(model, "wl_scrap"), _kg(model, "wl_cullet"),
				_kg(model, "wl_bio"), _lvl(model, "wl_sup")])
	main.set("time_scale", 0.0)
	var h1 := float(main.call("get_absolute_hours"))
	print("waste-loop: lived %.2f sim h  bins peaked %s" % [h1 - h0, str(bins_peaked)])

	_ok(_kg(model, "wl_pan") > 1.0, "the pantry got food", "%.2f kg" % _kg(model, "wl_pan"))
	_ok(float(bins_peaked["wl_glass"]) > 0.5, "the glass bin filled past half",
		"%.2f" % float(bins_peaked["wl_glass"]))
	_ok(float(bins_peaked["wl_cans"]) > 0.5, "the cans bin filled past half",
		"%.2f" % float(bins_peaked["wl_cans"]))
	_ok(jars_peak > 0, "the glass bin held real JARS (items, not just kg)",
		"peak %d" % jars_peak)
	_ok(cans_peak > 0, "the cans bin held real CANS", "peak %d" % cans_peak)
	_ok(bool(crusher_fired["wl_gcrush"]), "the glass crusher's >70 % rule fired")
	_ok(bool(crusher_fired["wl_crusher"]), "the can crusher's >70 % rule fired")
	_ok(bool(crusher_fired["wl_shred"]), "the card shredder's >70 % rule fired")
	_ok(_kg(model, "wl_cullet") > 0.05, "cullet was made", "%.3f kg" % _kg(model, "wl_cullet"))
	_ok(_kg(model, "wl_scrap") > 0.05, "scrap metal was made", "%.3f kg" % _kg(model, "wl_scrap"))
	_ok(_kg(model, "wl_bio") > 0.05, "shredded fibre reached the biomass store",
		"%.3f kg" % _kg(model, "wl_bio"))
	# The off rule: a drained bin switched its machine back off.
	var g_off := str(((model.get_item("wl_gcrush") as Dictionary).get("specs", {}) as Dictionary).get("requested_state", "")) == "off"
	_ok(g_off and _lvl(model, "wl_glass") < 0.2, "…and stopped again once the bin drained",
		"state %s level %.2f" % [str(((model.get_item("wl_gcrush") as Dictionary).get("specs", {}) as Dictionary).get("requested_state", "")), _lvl(model, "wl_glass")])

	# -- clean up --------------------------------------------------------------
	for iid in ["wl_sup", "wl_pan", "wl_unpack", "wl_plastic", "wl_pack", "wl_cans", "wl_glass",
			"wl_card", "wl_crusher", "wl_gcrush", "wl_shred", "wl_scrap", "wl_cullet", "wl_bio"]:
		model.remove_item(iid)
	await tree.process_frame
	print("waste-loop: %s" % ("all checks passed" if _fails.is_empty() else "%d failure(s)" % _fails.size()))
	return {"ok": _fails.is_empty(), "fails": _fails}
