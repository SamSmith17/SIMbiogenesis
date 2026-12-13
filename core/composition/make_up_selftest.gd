extends SceneTree

## What is in a tank as it really is (resource composition plan Phase 10):
## MakeUp's mix and derivation, CompositionTrack, water grades, and the flow
## engine mixing a tracked tank, deriving a machine's outputs and rewinding.
## Offline:
##   Godot --headless --path . --script core/composition/make_up_selftest.gd
## Carries EXPECTED_CHECKS.

const EXPECTED_CHECKS := 33
const EngineScript := preload("res://system_graph/resource_flow_engine.gd")

var _checks := 0
var _fails := 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("  FAIL ", name, ("  (" + detail + ")") if not detail.is_empty() else "")


func _initialize() -> void:
	_test_kind_and_mix()
	_test_derive()
	_test_track()
	_test_grades()
	_test_engine()
	_test_nutrient_solution()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: check count drifted — expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _fails == 0:
		print("MAKE UP SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("MAKE UP SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(0 if _fails == 0 else 1)


func _test_kind_and_mix() -> void:
	var u := MakeUp.of_kind("urine")
	_check("urine: 7.27 g N per kg (Rose 2015)", absf(float(u["N"]) - 0.00727) < 0.0005, str(u))
	var w := MakeUp.of_kind("water")
	var m := MakeUp.mix(u, 1.0, w, 3.0)
	_check("mix: a quarter urine in water has a quarter of its N", absf(float(m["N"]) - float(u["N"]) * 0.25) < 1e-9)
	_check("mix: nothing into nothing keeps what it was", MakeUp.same(MakeUp.mix(u, 0.0, w, 0.0), u))


## Every element out is what came in, for every preset the static check
## lets off (the shared make-up does not fit their feed).
func _test_derive() -> void:
	var bad: Array = []
	for label in PresetBalance.EXCEPTIONS.keys():
		var p := ComponentPresets.find_preset_by_label(str(label))
		var sp: Dictionary = p.get("specs", {})
		var ins: Array = []
		var outs: Array = []
		for i in sp.get("inputs", []):
			var k := str((i as Dictionary)["kind"])
			if CompositionCatalog.is_material(k):
				ins.append({"kind": k, "kg_h": float(i["rate"]) * CompositionCatalog.kg_per_unit(k), "make_up": {}})
		for o in sp.get("outputs", []):
			var k2 := str((o as Dictionary)["kind"])
			outs.append({"kind": k2, "kg_h": float(o["rate"]) * CompositionCatalog.kg_per_unit(k2) if CompositionCatalog.is_material(k2) else 0.0})
		var res := MakeUp.derive_outputs(ins, outs)
		for e in MakeUp.ELEMENTS:
			var a := 0.0
			for r in ins:
				a += float(r["kg_h"]) * float(MakeUp.of_kind(str(r["kind"]))[e])
			var b := 0.0
			for j in outs.size():
				b += float(outs[j]["kg_h"]) * float(res[j][e])
			if b > a * (1.0 + 1e-6) + 1e-12:
				bad.append("%s %s in %.5f out %.5f" % [label, e, a, b])
	_check("tracked: every excepted preset's outputs carry no more of an element than came in",
		bad.is_empty() and not PresetBalance.EXCEPTIONS.is_empty(), str(bad))
	# A feed half as rich in N gives outputs half as rich in N.
	var u := MakeUp.of_kind("urine")
	var poor := u.duplicate()
	poor["N"] = float(u["N"]) * 0.5
	var ins2 := [{"kind": "urine", "kg_h": 1.0, "make_up": poor}]
	var outs2 := [{"kind": "nutrients", "kg_h": 0.0085}, {"kind": "irrigation_water", "kg_h": 0.95}]
	var r_static := MakeUp.derive_outputs([{"kind": "urine", "kg_h": 1.0, "make_up": {}}], outs2)
	var r_poor := MakeUp.derive_outputs(ins2, outs2)
	_check("derive: half the N in, half the N out", absf(float(r_poor[0]["N"]) - float(r_static[0]["N"]) * 0.5) < 1e-9,
		"%s vs %s" % [r_poor[0]["N"], r_static[0]["N"]])
	_check("derive: fractions stay within a kg", float(MakeUp.derive_outputs(
		[{"kind": "urine", "kg_h": 1.0, "make_up": {"water": 0.9, "N": 0.5, "C": 0, "P": 0, "K": 0}}], outs2)[0]["N"]) <= 1.0)


func _test_track() -> void:
	var tr := CompositionTrack.new()
	tr.record(10.0, {"water": 0.9, "N": 0.01})
	tr.record(10.1, {"water": 0.8, "N": 0.02})
	tr.record(10.5, {"water": 0.7, "N": 0.03})
	_check("track: one sample per 15-minute bucket, the last write wins", tr.size() == 2
		and absf(float(tr.at(10.2)["water"]) - 0.8) < 1e-6)
	_check("track: before the first sample reads the first", absf(float(tr.at(5.0)["water"]) - 0.8) < 1e-6)
	tr.truncate_after(10.3)
	_check("track: truncated after 10.3 h keeps one", tr.size() == 1 and absf(float(tr.at(11.0)["N"]) - 0.02) < 1e-6)
	var rt := CompositionTrack.from_dict(tr.to_dict())
	_check("track: round trip", rt.size() == 1 and absf(float(rt.at(10.0)["N"]) - 0.02) < 1e-6)


func _test_grades() -> void:
	_check("grades: distilled water feeds a drinking-water input", MakeUp.grade_ok("distilled_water", "water"))
	_check("grades: greywater does not", not MakeUp.grade_ok("greywater", "water")
		and MakeUp.grade_warning("greywater", "water").contains("grade 2"))
	_check("grades: not water is not a grade question", MakeUp.grade_ok("biomass", "water") and MakeUp.grade_ok("urine", "nutrients"))
	_check("ports: distilled water fits a water port; greywater and raw rain are amber (unusual)",
		ResourceKinds.kinds_compatible("distilled_water", "water") and not ResourceKinds.kinds_compatible("greywater", "water")
		and not ResourceKinds.kinds_compatible("rainwater", "water") and ResourceKinds.kinds_compatible("rainwater", "wash_water"))
	_check("rain catchments make rainwater", PbiBiomass.catchment_output_kind({"catchment_kind": "rain"}) == "rainwater")


func _tank(m: GraphModel, id: String, kind: String, cap: float, level: float, tracked: bool) -> void:
	m.add_item({"id": id, "type": "resource", "specs": {"name": id, "resource_kind": kind, "capacity_qty": cap,
		"capacity_unit": "L", "level": level, "track_composition": tracked}})


func _wire(m: GraphModel, s: String, sh: String, t: String, th: String, k: String) -> void:
	m.add_connection({"polarity": "resource", "resource_type": k, "source_item_id": s, "source_handle_id": sh,
		"target_item_id": t, "target_handle_id": th})


func _test_engine() -> void:
	var m := GraphModel.new()
	_tank(m, "ur", "urine", 200.0, 0.5, true)
	_tank(m, "nut", "nutrients", 100.0, 0.0, true)
	_tank(m, "irr", "irrigation_water", 1000.0, 0.0, true)
	_tank(m, "br", "brine", 100.0, 0.0, false)
	var u := MakeUp.of_kind("urine")
	var poor := u.duplicate()
	poor["N"] = float(u["N"]) * 0.5
	var usp: Dictionary = (m.get_item("ur")["specs"] as Dictionary).duplicate()
	usp["make_up"] = poor
	m.update_item("ur", {"specs": usp})
	var p := ComponentPresets.find_preset_by_label("Urine Nutrient Recovery")
	var psp: Dictionary = (p["specs"] as Dictionary).duplicate(true)
	psp["requested_state"] = "on"
	m.add_item({"id": "unr", "type": "processor", "specs": psp})
	_wire(m, "ur", "output", "unr", "res_in_0", "urine")
	_wire(m, "unr", "res_out_0", "nut", "input", "nutrients")
	_wire(m, "unr", "res_out_1", "irr", "input", "irrigation_water")
	_wire(m, "unr", "res_out_2", "br", "input", "brine")
	m.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Controller"}})
	m.add_connection({"polarity": "ac", "resource_type": "electric", "source_item_id": "ctrl", "source_handle_id": "acOutput",
		"target_item_id": "unr", "target_handle_id": "power_in"})
	var e = EngineScript.new()
	e.setup(m, null)
	e.power_available_override = 1
	e.simulate_step_for_test(0.0, 0.0)
	for h in range(1, 7):
		e.simulate_step_for_test(float(h), 1.0)
	var st := str((m.get_item("unr").get("specs", {}) as Dictionary).get("node_state", ""))
	_check("engine: the machine runs on the tracked urine", st == GraphNodeState.RUNNING,
		"%s %s %s" % [st, str((m.get_item("unr")["specs"] as Dictionary).get("node_state_reason", "")),
		str((m.get_item("unr")["specs"] as Dictionary).get("node_state_kinds", []))])
	var nmu: Dictionary = (m.get_item("nut")["specs"] as Dictionary).get("make_up", {})
	var stat := MakeUp.of_kind("nutrients")
	_check("engine: nutrients from N-poor urine are N-poor (about half)",
		not nmu.is_empty() and absf(float(nmu["N"]) / float(stat["N"]) - 0.5) < 0.05, "%s vs %s" % [str(nmu.get("N", "")), str(stat["N"])])
	var w_in := false
	for c in m.connections:
		if str((c as Dictionary).get("source_item_id", "")) == "unr" and (c as Dictionary).has("make_up"):
			w_in = true
	_check("engine: the machine's wires carry the derived make-up", w_in)
	var tr: CompositionTrack = e.call("composition_track", "nut")
	_check("engine: the tank keeps its make-up over time", tr != null and tr.size() >= 5)
	# Scrub back: the make-up rewinds with the level.
	var spn: Dictionary = (m.get_item("nut")["specs"] as Dictionary).duplicate()
	spn["make_up"] = MakeUp.of_kind("water")
	m.update_item("nut", {"specs": spn})
	e.seek_all_tanks(3.0)
	var back: Dictionary = (m.get_item("nut")["specs"] as Dictionary).get("make_up", {})
	_check("engine: scrubbing back reads the make-up it had then", MakeUp.same(back, tr.at(3.0), 1e-4), str(back))
	e.truncate_timelines_after(3.0)
	_check("engine: an edit truncates the make-up history too", tr.at(6.0).is_empty() or absf(tr.times[tr.size() - 1] - 3.0) < 1e-6)


# --- F-053 slice 2: a nutrient solution that carries its own N:P:K ---------------

func _kgs(kind: String, kg_h: float, mu: Dictionary = {}) -> Dictionary:
	return {"kind": kind, "kg_h": kg_h, "make_up": mu}


## The three feeders' derived nutrients, as {mu, kg_h} rows (the preset's own rates).
func _feeders() -> Dictionary:
	var settler := MakeUp.derive_outputs([_kgs("urine", 1.02), _kgs("magnesia", 0.001)],
		[{"kind": "struvite", "kg_h": 0.0044}, {"kind": "urine", "kg_h": 1.02}])
	var liquor: Dictionary = settler[1]
	var unr := MakeUp.derive_outputs([_kgs("urine", 1.02, liquor)],
		[{"kind": "nutrients", "kg_h": 0.0085}, {"kind": "irrigation_water", "kg_h": 0.95}, {"kind": "brine", "kg_h": 0.044}])
	var dis := MakeUp.derive_outputs([_kgs("struvite", 0.0044), _kgs("irrigation_water", 26.0)],
		[{"kind": "nutrients", "kg_h": 0.009}, {"kind": "irrigation_water", "kg_h": 25.9954}])
	var leach := MakeUp.derive_outputs([_kgs("biochar", 0.5), _kgs("irrigation_water", 0.5)],
		[{"kind": "nutrients", "kg_h": 0.1}, {"kind": "soil", "kg_h": 0.9}])
	return {"liquor": liquor, "unr": {"mu": unr[0], "kg_h": 0.0085}, "dis": {"mu": dis[0], "kg_h": 0.009},
		"leach": {"mu": leach[0], "kg_h": 0.1}}


func _npk(mu: Dictionary) -> Dictionary:
	return NutrientMix.share(mu)


## Mass-weighted mix of {mu, kg_h} rows (what one tank holds after they all run for a while).
func _mixed(rows: Array) -> Dictionary:
	var mu: Dictionary = {}
	var kg := 0.0
	for r in rows:
		mu = MakeUp.mix(mu, kg, (r as Dictionary)["mu"], float((r as Dictionary)["kg_h"]))
		kg += float((r as Dictionary)["kg_h"])
	return mu


## Settler-behind-UNR, dissolver and leach barrel, in one tracked nutrient tank
## (the machines named in `which`: "unr", "dis", "leach"), run 8 hours.
func _nut_rig(which: Array, feeders: Dictionary) -> Dictionary:
	var m := GraphModel.new()
	_tank(m, "nut", "nutrients", 100.0, 0.0, true)
	_tank(m, "irr", "irrigation_water", 5000.0, 1.0, true)
	m.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Controller"}})
	var n := 0
	for w in which:
		var label := {"unr": "Urine Nutrient Recovery", "dis": "Struvite Dissolver", "leach": "Char Leach Barrel"}[w] as String
		var psp: Dictionary = (ComponentPresets.find_preset_by_label(label)["specs"] as Dictionary).duplicate(true)
		psp["requested_state"] = "on"
		var pid := "p_" + str(w)
		m.add_item({"id": pid, "type": "processor", "specs": psp})
		n += 1
		match w:
			"unr":
				_tank(m, "liq", "urine", 200.0, 0.5, true)
				var lsp: Dictionary = (m.get_item("liq")["specs"] as Dictionary).duplicate()
				lsp["make_up"] = feeders["liquor"]
				m.update_item("liq", {"specs": lsp})
				_wire(m, "liq", "output", pid, "res_in_0", "urine")
				_tank(m, "unr_w", "irrigation_water", 1000.0, 0.0, false)
				_tank(m, "unr_b", "brine", 100.0, 0.0, false)
				_wire(m, pid, "res_out_0", "nut", "input", "nutrients")
				_wire(m, pid, "res_out_1", "unr_w", "input", "irrigation_water")
				_wire(m, pid, "res_out_2", "unr_b", "input", "brine")
			"dis":
				_tank(m, "stv", "struvite", 10.0, 1.0, true)
				_tank(m, "dis_w", "irrigation_water", 5000.0, 0.0, false)
				_wire(m, "stv", "output", pid, "res_in_0", "struvite")
				_wire(m, "irr", "output", pid, "res_in_1", "irrigation_water")
				_wire(m, pid, "res_out_0", "nut", "input", "nutrients")
				_wire(m, pid, "res_out_1", "dis_w", "input", "irrigation_water")
			"leach":
				_tank(m, "char", "biochar", 10.0, 1.0, true)
				_tank(m, "soil", "soil", 100.0, 0.0, false)
				_wire(m, "char", "output", pid, "res_in_0", "biochar")
				_wire(m, "irr", "output", pid, "res_in_1", "irrigation_water")
				_wire(m, pid, "res_out_0", "nut", "input", "nutrients")
				_wire(m, pid, "res_out_1", "soil", "input", "soil")
		if str(psp.get("energy_source", "")) == "ac":
			m.add_connection({"polarity": "ac", "resource_type": "electric", "source_item_id": "ctrl", "source_handle_id": "acOutput",
				"target_item_id": pid, "target_handle_id": "power_in"})
	var e = EngineScript.new()
	e.setup(m, null)
	e.power_available_override = 1
	e.simulate_step_for_test(0.0, 0.0)
	for h in range(1, 9):
		e.simulate_step_for_test(float(h), 1.0)
	return {"model": m, "engine": e, "mu": (m.get_item("nut")["specs"] as Dictionary).get("make_up", {}),
		"level": float((m.get_item("nut")["specs"] as Dictionary).get("level", 0.0))}


func _rel(a: float, b: float) -> float:
	return absf(a - b) / maxf(maxf(absf(a), absf(b)), 1e-12)


func _test_nutrient_solution() -> void:
	var f := _feeders()
	var dem := NutrientMix.demand_of({"nutrient_kg_per_kg": 0.02})
	var dflt := NutrientMix.default_share()
	# The dissolver: all the struvite's phosphorus, and never any it was not fed.
	var d_mu: Dictionary = (f["dis"] as Dictionary)["mu"]
	var p_in := 0.0044 * float(MakeUp.of_kind("struvite")["P"])
	var p_out := 0.009 * float(d_mu["P"])
	_check("dissolver: the struvite's phosphorus all comes out as nutrients (4.4 g/h struvite = 0.555 g/h P)",
		_rel(p_out, p_in) < 0.001, "in %.7f out %.7f" % [p_in, p_out])
	var none := MakeUp.derive_outputs([_kgs("struvite", 0.0), _kgs("irrigation_water", 26.0)],
		[{"kind": "nutrients", "kg_h": 0.009}, {"kind": "irrigation_water", "kg_h": 26.0}])
	var half := MakeUp.derive_outputs([_kgs("struvite", 0.0022), _kgs("irrigation_water", 26.0)],
		[{"kind": "nutrients", "kg_h": 0.009}, {"kind": "irrigation_water", "kg_h": 26.0}])
	var poor_s := MakeUp.of_kind("struvite")
	poor_s["P"] = float(poor_s["P"]) * 0.5
	var poor := MakeUp.derive_outputs([_kgs("struvite", 0.0044, poor_s), _kgs("irrigation_water", 26.0)],
		[{"kind": "nutrients", "kg_h": 0.009}, {"kind": "irrigation_water", "kg_h": 25.9954}])
	var over := MakeUp.derive_outputs([_kgs("struvite", 5.0), _kgs("irrigation_water", 26.0)],
		[{"kind": "nutrients", "kg_h": 0.009}, {"kind": "irrigation_water", "kg_h": 25.9954}])
	_check("dissolver: derive_outputs invents no P: none fed = none out; half fed = half out; a P-poor struvite gives half",
		float(none[0]["P"]) == 0.0 and _rel(float(half[0]["P"]) * 0.009, p_in * 0.5) < 0.002
		and _rel(float(poor[0]["P"]) * 0.009, p_in * 0.5) < 0.002,
		"none %s half %.7f poor %.7f" % [none[0]["P"], float(half[0]["P"]) * 0.009, float(poor[0]["P"]) * 0.009])
	_check("dissolver: over-fed with struvite it still passes no more P than the listed nutrients could carry (0.009 kg/h × the kind's 6.19 %)",
		float(over[0]["P"]) * 0.009 <= 0.009 * float(MakeUp.of_kind("nutrients")["P"]) + 1e-12)
	# Behind a settler the urine nutrient recovery's product is P-poor by derivation.
	var plain := MakeUp.derive_outputs([_kgs("urine", 1.02)],
		[{"kind": "nutrients", "kg_h": 0.0085}, {"kind": "irrigation_water", "kg_h": 0.95}, {"kind": "brine", "kg_h": 0.044}])
	var u_mu: Dictionary = (f["unr"] as Dictionary)["mu"]
	_check("UNR behind a settler: its nutrients carry less P than the urine ratio",
		float(_npk(u_mu)["P"]) < float(dflt["P"]) * 0.9, "%.4f vs the kind's %.4f" % [float(_npk(u_mu)["P"]), float(dflt["P"])])
	_check("… and less than the same UNR on untreated urine", float(_npk(u_mu)["P"]) < float(_npk(plain[0])["P"]) * 0.9,
		"%.4f vs %.4f" % [float(_npk(u_mu)["P"]), float(_npk(plain[0])["P"])])
	# The leach barrel: K-rich, and no more of any element than the char held.
	var l_mu: Dictionary = (f["leach"] as Dictionary)["mu"]
	var lk := 0.1 * float(l_mu["K"])
	var char_k := 0.5 * float(MakeUp.of_kind("biochar")["K"])
	_check("leach barrel: K is the largest share of its nutrients",
		float(_npk(l_mu)["K"]) > float(_npk(l_mu)["N"]) and float(_npk(l_mu)["K"]) > float(_npk(l_mu)["P"]) * 2.0, str(_npk(l_mu)))
	_check("leach barrel: about 60 % of the char's K comes out (est), never more than it held",
		lk <= char_k * (1.0 + 1e-9) and absf(lk / char_k - 0.6) < 0.05, "%.4f of the char's K" % (lk / char_k))
	# In the engine: a P-poor solution limits a bed and names P; the dissolver puts P back.
	var r1 := _nut_rig(["unr"], f)
	var r2 := _nut_rig(["unr", "dis"], f)
	var r3 := _nut_rig(["unr", "dis", "leach"], f)
	var mu1: Dictionary = r1["mu"]
	var mu2: Dictionary = r2["mu"]
	var mu3: Dictionary = r3["mu"]
	var f1 := NutrientMix.factor(mu1, dem)
	var f2 := NutrientMix.factor(mu2, dem)
	_check("engine: UNR behind a settler alone gives a P-poor tracked solution that limits a crop (names P)",
		not mu1.is_empty() and NutrientMix.limiting(mu1, dem) == "P" and f1 < 0.95, "%s factor %.3f" % [NutrientMix.limiting(mu1, dem), f1])
	_check("engine: the struvite dissolver moves the mix toward the demand ratio (the factor rises)",
		not mu2.is_empty() and f2 > f1 + 0.1 and float(_npk(mu2)["P"]) > float(_npk(mu1)["P"]) * 1.5,
		"%.3f -> %.3f, P share %.4f -> %.4f" % [f1, f2, float(_npk(mu1)["P"]), float(_npk(mu2)["P"])])
	var want := _mixed([f["unr"], f["dis"], f["leach"]])
	var got_s := _npk(mu3)
	var want_s := _npk(want)
	var within := true
	for e in NutrientMix.ELEMENTS:
		if _rel(float(got_s[e]), float(want_s[e])) > 0.01:
			within = false
	_check("engine: a tracked tank fed by the dissolver, the UNR and the leach barrel reaches the expected N:P:K within 1 %",
		within and not mu3.is_empty(), "got %s want %s" % [str(got_s), str(want_s)])
	var wire_ok := false
	for c in (r3["model"] as GraphModel).connections:
		if str((c as Dictionary).get("source_item_id", "")) == "p_dis" and str((c as Dictionary).get("source_handle_id", "")) == "res_out_0" \
				and (c as Dictionary).get("make_up") is Dictionary and float(((c as Dictionary)["make_up"] as Dictionary).get("P", 0.0)) > 0.0:
			wire_ok = true
	_check("engine: the dissolver's nutrients wire carries phosphorus", wire_ok)
	var ts := ComponentPresets.find_preset_by_label("Nutrient Solution Tank (200 L)")
	var tsp: Dictionary = ts.get("specs", {})
	_check("the Nutrient Solution Tank preset is a tracked 200-unit store of nutrients",
		not ts.is_empty() and str(tsp.get("resource_kind", "")) == "nutrients" and bool(tsp.get("track_composition", false))
		and absf(float(tsp.get("capacity_qty", 0.0)) - 200.0) < 1e-9 and not bool((ComponentPresets.find_preset_by_label("Nutrient Store")["specs"] as Dictionary).get("track_composition", false)))
