extends SceneTree

## The element lens, ElementHistory and the cycle Sankey (resource
## composition plan Phase 4). Offline:
##   Godot --headless --path . --script core/composition/element_cycles_selftest.gd
## Carries EXPECTED_CHECKS.

const EXPECTED_CHECKS := 37

var _checks := 0
var _fails := 0
var _m: GraphModel


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if cond:
		print("  ok   ", name)
	else:
		_fails += 1
		print("  FAIL ", name, ("  (" + detail + ")") if not detail.is_empty() else "")


func _near(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol


func _tank(id: String, kind: String, cap: float, level: float) -> void:
	_m.add_item({"id": id, "type": "resource", "specs": {"name": id, "resource_kind": kind,
		"capacity_qty": cap, "level": level}})


func _wire(src: String, tgt: String, kind: String, rate: float) -> void:
	var c := {"source_item_id": src, "source_handle_id": "res_out_0", "target_item_id": tgt,
		"target_handle_id": "res_in_0", "polarity": "resource", "resource_type": kind}
	_m.add_connection(c)
	c["flow_rate"] = rate


func _initialize() -> void:
	_test_lens()
	_m = GraphModel.new()
	_tank("drink", "water", 1000.0, 0.5)
	_tank("pantry", "food", 100.0, 0.5)
	_tank("grey", "greywater", 500.0, 0.1)
	_tank("pee", "urine", 100.0, 0.1)
	_m.add_item({"id": "person", "type": "processor", "specs": {"name": "person", "role": "habitat"}})
	_wire("drink", "person", "water", 2.0)
	_wire("pantry", "person", "food", 0.05)
	_wire("person", "grey", "greywater", 1.6)
	_wire("person", "pee", "urine", 0.06)
	var led := ElementLedger.compute(_m, "root")
	_check("the ledger lists its material wires as edges", (led["edges"] as Array).size() == 4,
		"%d" % (led["edges"] as Array).size())
	_test_history(led)
	_test_sankey(led)
	_test_tracks()
	_test_struvite_cycle()
	_test_n_fixers()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: check count drifted — expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _fails == 0:
		print("ELEMENT CYCLES SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("ELEMENT CYCLES SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(0 if _fails == 0 else 1)


func _test_lens() -> void:
	var urine_n := ElementLens.amount_of("urine", 1.0, "N")
	_check("lens N of 1 L urine = its N per kg × 1.02 kg", _near(urine_n,
		float(CompositionCatalog.elements_of("urine")["N"]) * CompositionCatalog.kg_per_unit("urine"), 1e-9),
		"%.6f" % urine_n)
	_check("lens water of 1 L water ≈ 1 kg", _near(ElementLens.amount_of("water", 1.0, "water"), 1.0, 0.01))
	_check("lens energy of 1 kg biomass = its LHV", _near(ElementLens.amount_of("biomass", 1.0, "energy"),
		CompositionCatalog.lhv_mj_per_kg("biomass"), 0.05))
	_check("electricity carries no element", ElementLens.amount_of("electric", 5.0, "C") == 0.0)
	_check("rate words: 0.25 kg N/h", ElementLens.fmt_rate(0.25, "N") == "250 g N/h",
		ElementLens.fmt_rate(0.25, "N"))
	_check("energy per hour reads as power", ElementLens.fmt_rate(3.6, "energy").ends_with("kW"),
		ElementLens.fmt_rate(3.6, "energy"))
	_check("width grows with flux, never past the max", ElementLens.width_for(0.1, 1.0) < ElementLens.width_for(0.5, 1.0)
		and _near(ElementLens.width_for(1.0, 1.0), ElementLens.WIDTH_MAX, 1e-6)
		and ElementLens.width_for(0.0, 1.0) == 0.0)


func _test_history(led: Dictionary) -> void:
	var water_rate := ElementLens.amount_of("water", 2.0, "water")
	var key := "drink>person|water"
	var h := ElementHistory.new()
	h.record(100.0, led)
	h.record(101.5, led)
	h.record(102.0, led)
	var w := h.window(100.0, 102.0)
	_check("two sim hours counted", _near(float(w["hours"]), 2.0, 1e-9), "%.4f" % float(w["hours"]))
	var wv: PackedFloat64Array = (w["edges"] as Dictionary).get(key, PackedFloat64Array())
	_check("an edge's water over two hours = rate × 2", wv.size() == ElementLens.SIZE
		and _near(wv[int(ElementLens.INDEX["water"])], water_rate * 2.0, 1e-6))
	_check("the window splits across hour bins", h.bin_count() == 2, "%d" % h.bin_count())
	h.record(101.0, led)
	var w2 := h.window(100.0, 102.0)
	_check("a scrub back drops what came after", _near(float(w2["hours"]), 1.0, 1e-9), "%.4f" % float(w2["hours"]))
	h.record(120.0, led)
	_check("a jump of more than 6 h counts nothing", _near(float(h.window(100.0, 130.0)["hours"]), 1.0, 1e-9))
	var person_air: Dictionary = w["node_air_out"]
	_check("the person's breath is booked to the air", person_air.has("person")
		and (person_air["person"] as PackedFloat64Array)[int(ElementLens.INDEX["water"])] > 0.0)
	var now := ElementHistory.from_ledger(led)
	_check("NOW is one hour of the rates", _near(float(now["hours"]), 1.0, 1e-9)
		and _near(float((now["edges"][key] as PackedFloat64Array)[int(ElementLens.INDEX["water"])]), water_rate, 1e-6))
	var ser: Array = h.recovery_series()
	_check("recovery series: one point per bin with used water", (ser[0] as PackedFloat64Array).size() == 1
		and float((ser[1] as PackedFloat32Array)[0]) == 0.0)
	_check("names come from the ledger", str(h.names.get("person", "")) == "person"
		and str(h.names.get("drink", "")) == "drink")


## F-053 slice 1: the phosphorus a Struvite Settler takes out of urine shows
## up on the wire into the Struvite Store, and the Sankey draws it.
func _test_struvite_cycle() -> void:
	var sp := ComponentPresets.find_preset_by_label("Struvite Settler (urine)")
	_check("the Struvite Settler (urine) preset exists", not sp.is_empty())
	if sp.is_empty():
		for _i in 3:
			_check("(skipped: no preset)", false)
		return
	_m = GraphModel.new()
	_tank("pee", "urine", 100.0, 0.5)
	_tank("mgo", "magnesia", 25.0, 0.5)
	_tank("stv", "struvite", 100.0, 0.0)
	_tank("liq", "urine", 100.0, 0.0)
	_m.add_item({"id": "set", "type": "processor", "specs": (sp["specs"] as Dictionary).duplicate(true)})
	var wires := [["pee", "res_out_0", "set", "res_in_0", "urine", 1.0], ["mgo", "res_out_0", "set", "res_in_1", "magnesia", 0.001],
		["set", "res_out_0", "stv", "res_in_0", "struvite", 0.0044], ["set", "res_out_1", "liq", "res_in_0", "urine", 1.0]]
	for w in wires:
		var c := {"source_item_id": w[0], "source_handle_id": w[1], "target_item_id": w[2],
			"target_handle_id": w[3], "polarity": "resource", "resource_type": w[4]}
		_m.add_connection(c)
		c["flow_rate"] = w[5]
	var led := ElementLedger.compute(_m, "root")
	var now := ElementHistory.from_ledger(led)
	var pi := int(ElementLens.INDEX["P"])
	var p_in := float((now["edges"]["pee>set|urine"] as PackedFloat64Array)[pi]) if (now["edges"] as Dictionary).has("pee>set|urine") else 0.0
	var p_stv := float((now["edges"]["set>stv|struvite"] as PackedFloat64Array)[pi]) if (now["edges"] as Dictionary).has("set>stv|struvite") else 0.0
	_check("the urine carries P in and the struvite wire carries most of it out (85-100 %)",
		p_in > 0.0 and p_stv / p_in >= 0.85 and p_stv / p_in <= 1.0, "in %s out %s" % [p_in, p_stv])
	var nm := {"set": "Settler", "stv": "Struvite Store"}
	var sk := ElementSankey.build(now, "P", led["nodes"], nm)
	_check("the P Sankey draws the settler into the struvite store", _has_link(sk, "M:set", "R:stv"),
		str((sk["links"] as Array).map(func(l): return "%s>%s" % [l["a"], l["b"]])))
	var n_stv := ElementLens.amount_of("struvite", 0.0044, "N")
	var struvite_n := 0.0044 * float(CompositionCatalog.elements_of("struvite")["N"])
	_check("the struvite wire's N is its kg × 5.71 %", _near(n_stv, struvite_n, 1e-9), "%s vs %s" % [n_stv, struvite_n])


func _test_sankey(led: Dictionary) -> void:
	var now := ElementHistory.from_ledger(led)
	var sk := ElementSankey.build(now, "N", led["nodes"], {"person": "The camp", "pantry": "Pantry"})
	var by_id: Dictionary = {}
	for n in sk["nodes"]:
		by_id[str(n["id"])] = n
	_check("the person is in the middle", by_id.has("M:person") and int(by_id["M:person"]["col"]) == 1)
	_check("the pantry feeds them (left)", by_id.has("L:pantry") and str(by_id["L:pantry"]["label"]) == "Pantry")
	_check("their urine goes right", by_id.has("R:pee"))
	var nin := 0.0
	var nout := 0.0
	for l in sk["links"]:
		if str(l["b"]) == "M:person":
			nin += float(l["value"])
		if str(l["a"]) == "M:person":
			nout += float(l["value"])
	_check("N entering the person shows on the left", nin > 0.0, "%.5f" % nin)
	_check("water's Sankey sends breath to the air", _has_link(ElementSankey.build(now, "water",
		led["nodes"], {}), "M:person", "R:air"))
	var sk_c := ElementSankey.build(now, "C", led["nodes"], {})
	_check("the carbon the person breathes out goes to the air", _has_link(sk_c, "M:person", "R:air"))
	_check("links are biggest first", (sk["links"] as Array).size() < 2
		or float(sk["links"][0]["value"]) >= float(sk["links"][1]["value"]))


func _has_link(sk: Dictionary, a: String, b: String) -> bool:
	for l in sk["links"]:
		if str(l["a"]) == a and str(l["b"]) == b and float(l["value"]) > 0.0:
			return true
	return false


func _test_tracks() -> void:
	var items: Array = [
		{"id": "a", "type": "resource", "specs": {"resource_kind": "water", "capacity_qty": 100.0}},
		{"id": "b", "type": "resource", "specs": {"resource_kind": "urine", "capacity_qty": 10.0}},
		{"id": "c", "type": "resource", "specs": {"resource_kind": "water", "capacity_qty": 1.0, "unlimited_capacity": true}},
	]
	var usable := TimelineCompositionChannels.stock_terms(items, "water_usable")
	var bound := TimelineCompositionChannels.stock_terms(items, "water_bound")
	_check("usable water counts clean stores only, never an unlimited supply", usable.size() == 1
		and str(usable[0]["id"]) == "a", str(usable))
	_check("bound water counts the urine store", bound.size() == 1 and str(bound[0]["id"]) == "b")
	var lv := func(id: String, _t: float) -> float: return 0.5 if id == "a" else NAN
	var bins := TimelineCompositionChannels.stock_bins(usable, lv, 1.0, 100, 4)
	_check("a stock bin = level × capacity × its make-up", _near(float((bins["mean"] as PackedFloat32Array)[0]),
		50.0 * CompositionCatalog.water_fraction("water") * CompositionCatalog.kg_per_unit("water"), 0.01),
		"%.3f" % float((bins["mean"] as PackedFloat32Array)[0]))
	var ser := [PackedFloat64Array([100.0, 101.0]), PackedFloat32Array([0.25, 0.5])]
	var rb := TimelineCompositionChannels.recovery_bins(ser, 1.0, 100, 2, 102.0)
	_check("recovery reads in % per bin", _near(float((rb["mean"] as PackedFloat32Array)[0]), 25.0, 1e-4)
		and _near(float((rb["mean"] as PackedFloat32Array)[1]), 50.0, 1e-4))


## F-053 slice 4: the nitrogen a clover bed or an Azolla pond fixes enters the
## ledger from the AIR (N2 on air.in), not from a new fertilizer sack. Both beds
## are wired like any bed: water, the existing nutrient bag at plant_io's rate and
## make-up, the crop out. The Garden Plot, wired the same, takes its N from the bag.
func _bed_ledger(label: String, bio_rate: float) -> Dictionary:
	var pr := ComponentPresets.find_preset_by_label(label)
	var res := {"ok": not pr.is_empty()}
	if pr.is_empty():
		return res
	var specs: Dictionary = (pr["specs"] as Dictionary).duplicate(true)
	var io := MassBalance.plant_io(specs)
	_m = GraphModel.new()
	_tank("w", "water", 1000.0, 0.5)
	_tank("nut", "nutrients", 100.0, 0.5)
	_m.add_item({"id": "bed", "type": "plant", "specs": specs})
	var ins: Array = io[0]
	var outs: Array = io[1]
	var wires: Array = [["w", "bed", "water", float((ins[0] as Dictionary)["rate"]) * bio_rate, {}],
		["nut", "bed", "nutrients", float((ins[1] as Dictionary)["rate"]) * bio_rate, (ins[1] as Dictionary).get("make_up", {})]]
	var oi := 0
	for o in outs:
		var ok := str((o as Dictionary)["kind"])
		_tank("out%d" % oi, ok, 1000.0, 0.0)
		wires.append(["bed", "out%d" % oi, ok, float((o as Dictionary)["rate"]) * bio_rate, {}])
		oi += 1
	for w in wires:
		var c := {"source_item_id": w[0], "source_handle_id": "res_out_0", "target_item_id": w[1],
			"target_handle_id": "res_in_0", "polarity": "resource", "resource_type": w[2]}
		if not (w[4] as Dictionary).is_empty():
			c["make_up"] = (w[4] as Dictionary).duplicate()
		_m.add_connection(c)
		c["flow_rate"] = w[3]
	var led := ElementLedger.compute(_m, "root")
	var now := ElementHistory.from_ledger(led)
	var ni := int(ElementLens.INDEX["N"])
	var key := "nut>bed|nutrients"
	res["led"] = led
	res["n2"] = float(((led["air"] as Dictionary)["gases"] as Dictionary).get("N2", 0.0))
	res["n_wire"] = float((now["edges"][key] as PackedFloat64Array)[ni]) if (now["edges"] as Dictionary).has(key) else -1.0
	var sacks := 0
	for it in _m.items:
		if str((it as Dictionary).get("type", "")) == "resource" and str(((it as Dictionary).get("specs", {}) as Dictionary).get("resource_kind", "")) == "nutrients":
			sacks += 1
	res["sacks"] = sacks
	return res


func _test_n_fixers() -> void:
	var clo := _bed_ledger("Clover Ley (50 m²)", 1.0)
	var azo := _bed_ledger("Azolla Pond (10 m²)", 1.0)
	var gar := _bed_ledger("Garden Plot (50 m²)", 1.0)
	_check("the clover, Azolla and Garden Plot presets exist", bool(clo["ok"]) and bool(azo["ok"]) and bool(gar["ok"]))
	if not (bool(clo["ok"]) and bool(azo["ok"]) and bool(gar["ok"])):
		for _i in 3:
			_check("(skipped: no preset)", false)
		return
	_check("clover brings N in from the air: N2 on the air's IN side (negative), not out",
		float(clo["n2"]) < -1e-6, "N2 %s" % clo["n2"])
	# The ledger judges a node from wire flows summed BY KIND, so it reads the nutrient
	# wire at the bag's default N share, not the per-wire make-up its edge shows (a known
	# limit, left as is). The Azolla pond is therefore pinned on its wire: the bag carries
	# a tenth of the N its crop holds, the rest has no sack to come from but the air.
	var biomass_n := float(CompositionCatalog.elements_of("biomass")["N"])
	_check("Azolla's nutrient wire carries under half the N its biomass holds (the rest is the air's, no extra sack)",
		float(azo["n_wire"]) >= 0.0 and float(azo["n_wire"]) < 0.5 * biomass_n and int(azo["sacks"]) == 1,
		"wire %s biomass %s" % [azo["n_wire"], biomass_n])
	_check("the Garden Plot wired the same fixes nothing: its N2 is not an intake (it sheds or balances)",
		float(gar["n2"]) >= float(clo["n2"]) and float(gar["n2"]) > -1e-6, "N2 %s vs clover %s" % [gar["n2"], clo["n2"]])
	_check("clover's nutrient wire carries less N per kg grown than the Garden Plot's, with the same one nutrient store (no new sack)",
		float(clo["n_wire"]) >= 0.0 and float(clo["n_wire"]) < float(gar["n_wire"]) and int(clo["sacks"]) == 1 and int(gar["sacks"]) == 1,
		"clover %s garden %s sacks %s/%s" % [clo["n_wire"], gar["n_wire"], clo["sacks"], gar["sacks"]])
