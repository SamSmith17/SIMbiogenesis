extends SceneTree

## Headless self-test for ClosureMetrics + HighScoreStore.
## Run:
##   Godot.exe.exe --headless --path . --script system_graph/closure_metrics_selftest.gd
## Carries EXPECTED_CHECKS (a runtime error aborts a test function while the
## suite still prints PASS). F-053 3a added the seal / well / endurance pins.

const EXPECTED_CHECKS := 86

const ClosureMetricsScript := preload("res://system_graph/closure_metrics.gd")
const ResourceTimelineScript := preload("res://core/resource_timeline.gd")


## A flow engine stand-in: only get_timeline, which is all ClosureMetrics reads.
class FakeFlow extends RefCounted:
	var tls: Dictionary = {}

	func get_timeline(id: String) -> RefCounted:
		return tls.get(id, null)
const HighScoreStoreScript := preload("res://core/high_score_store.gd")
const GraphModelScript := preload("res://system_graph/data/graph_model.gd")
const ResourceFlowEngineScript := preload("res://system_graph/resource_flow_engine.gd")
const EnergyTimelineScript := preload("res://core/energy_timeline.gd")

var _failures: int = 0
var _checks: int = 0


func _initialize() -> void:
	_test_idle_no_habitat()
	_test_habitat_water_autonomy()
	_test_import_lowers_closure()
	_test_score_formula()
	_test_high_score_store()
	_test_resource_timeline_integrate()
	_test_energy_round_trip_efficiency()
	_test_unsealed_unchanged()
	_test_sealed_channel()
	_test_well_recharge()
	_test_rain_and_endurance()
	_test_stepped_seal()
	_test_supply_refinements()
	_test_archive_climate()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		push_error("FAIL: check count drifted — expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _failures == 0:
		print("CLOSURE SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("CLOSURE SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _test_idle_no_habitat() -> void:
	var model := GraphModelScript.new()
	var m: Dictionary = ClosureMetricsScript.compute(model, null, null, 100.0)
	var ch: Dictionary = m.get("channels", {}) as Dictionary
	_check("idle energy", str((ch.get("energy", {}) as Dictionary).get("status", "")) == "idle"
			or not bool((ch.get("energy", {}) as Dictionary).get("active", true)))
	_check("idle water", str((ch.get("water", {}) as Dictionary).get("status", "")) == "idle")
	_check("idle food", str((ch.get("food", {}) as Dictionary).get("status", "")) == "idle")


func _test_habitat_water_autonomy() -> void:
	var model := GraphModelScript.new()
	model.add_item({
		"id": "hab", "type": "processor", "x": 0.0, "y": 0.0,
		"specs": {
			"role": "habitat", "occupants": 1, "watts": 0.0, "energy_source": "",
			"inputs": [
				{"kind": "water", "rate": 2.083, "unit": "L/h"},
				{"kind": "food", "rate": 0.0625, "unit": "kg/h"},
			],
			"outputs": [],
		},
	})
	model.add_item({
		"id": "wt", "type": "resource", "x": 0.0, "y": 0.0,
		"specs": {
			"resource_kind": "water", "capacity_qty": 100.0, "capacity_unit": "L",
			"level": 1.0,
		},
	})
	model.add_item({
		"id": "ft", "type": "resource", "x": 0.0, "y": 0.0,
		"specs": {
			"resource_kind": "food", "capacity_qty": 10.0, "capacity_unit": "kg",
			"level": 1.0,
		},
	})
	var m: Dictionary = ClosureMetricsScript.compute(model, null, null, 48.0)
	var water: Dictionary = (m.get("channels", {}) as Dictionary).get("water", {}) as Dictionary
	_check("water active", bool(water.get("active", false)))
	# 100 L / (2.083*24) ≈ 2.0 days
	var days: float = float(water.get("autonomy_days", 0.0))
	_check("water autonomy ~2d", days > 1.8 and days < 2.3, "days=%.3f" % days)
	_check("occupants=1", int(m.get("occupants", 0)) == 1)


func _test_import_lowers_closure() -> void:
	var model := GraphModelScript.new()
	model.add_item({
		"id": "hab", "type": "processor", "x": 0.0, "y": 0.0,
		"specs": {
			"role": "habitat", "occupants": 1, "watts": 0.0, "energy_source": "",
			"inputs": [{"kind": "water", "rate": 2.083, "unit": "L/h"}],
			"outputs": [],
		},
	})
	model.add_item({
		"id": "wt", "type": "resource", "x": 0.0, "y": 0.0,
		"specs": {"resource_kind": "water", "capacity_qty": 200.0, "level": 0.5},
	})
	model.add_item({
		"id": "truck", "type": "processor", "x": 0.0, "y": 0.0,
		"specs": {
			"role": "import", "counts_as_import": true, "import_kind": "water",
			"watts": 0.0, "energy_source": "",
			"outputs": [{"kind": "water", "rate": 50.0, "unit": "L/h"}],
		},
	})
	# Fake tank inflow via ResourceFlowEngine timeline so supply_local can be reduced by import.
	var flow := ResourceFlowEngineScript.new()
	flow.setup(model, null)
	# Seed timeline with inflow that includes import-like rate.
	var tl = flow.get_timeline("wt")
	if tl == null:
		flow.simulate_step_for_test(0.0, 0.0)
		tl = flow.get_timeline("wt")
	if tl != null:
		tl.clear()
		tl.init_anchor(0.0, 0.5)
		# Record 24h of 50 L/h inflow (all from truck) — local supply after import subtract = 0.
		for h in range(1, 25):
			tl.record_step(float(h), 50.0, 50.0, 0.0)
	var m: Dictionary = ClosureMetricsScript.compute(model, flow, null, 24.0)
	var water: Dictionary = (m.get("channels", {}) as Dictionary).get("water", {}) as Dictionary
	_check("import counted", float(water.get("supply_import", 0.0)) > 10.0,
			"import=%.2f" % float(water.get("supply_import", 0.0)))
	_check("import lowers local supply", float(water.get("supply_local", 99.0)) < 1.0,
			"local=%.2f" % float(water.get("supply_local", -1.0)))
	_check("import closure low", float(water.get("closure_pct", 1.0)) < 0.1,
			"closure=%.2f" % float(water.get("closure_pct", -1.0)))


func _test_score_formula() -> void:
	var model := GraphModelScript.new()
	model.add_item({
		"id": "hab", "type": "processor", "x": 0.0, "y": 0.0,
		"specs": {
			"role": "habitat", "occupants": 2, "watts": 0.0, "energy_source": "",
			"inputs": [
				{"kind": "water", "rate": 2.083, "unit": "L/h"},
				{"kind": "food", "rate": 0.0625, "unit": "kg/h"},
			],
			"outputs": [],
		},
	})
	model.add_item({
		"id": "wt", "type": "resource", "x": 0.0, "y": 0.0,
		"specs": {"resource_kind": "water", "capacity_qty": 500.0, "level": 1.0},
	})
	model.add_item({
		"id": "ft", "type": "resource", "x": 0.0, "y": 0.0,
		"specs": {"resource_kind": "food", "capacity_qty": 50.0, "level": 1.0},
	})
	var m: Dictionary = ClosureMetricsScript.compute(model, null, null, 24.0)
	var expected := float(m.get("autonomy_person_days", 0.0)) * ClosureMetricsScript.SCORE_AUTONOMY_WEIGHT \
			+ float(m.get("mean_closure_pct", 0.0)) * ClosureMetricsScript.SCORE_CLOSURE_WEIGHT
	_check("score formula", absf(float(m.get("score", 0.0)) - expected) < 0.01,
			"score=%.2f expected=%.2f" % [float(m.get("score", 0.0)), expected])
	_check("occupants=2", int(m.get("occupants", 0)) == 2)


func _test_high_score_store() -> void:
	var lat := 33.123456
	var lon := -115.654321
	# A TEMP folder: this test used to write into the player's user://scores.
	HighScoreStoreScript.root_override = OS.get_temp_dir().path_join("hs_selftest_%d" % Time.get_ticks_usec())
	var path := HighScoreStoreScript.path_for(lat, lon)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var a: float = HighScoreStoreScript.record_if_best(lat, lon, "test", 100.0)
	_check("first score recorded", a == 100.0, "a=%.1f" % a)
	var b: float = HighScoreStoreScript.record_if_best(lat, lon, "test", 50.0)
	_check("lower score ignored", b == 0.0, "b=%.1f" % b)
	var c: float = HighScoreStoreScript.record_if_best(lat, lon, "test", 150.0)
	_check("higher score recorded", c == 150.0, "c=%.1f" % c)
	_check("best is 150", HighScoreStoreScript.best_score(lat, lon, "test") == 150.0)
	# F-022: each sim detail board keeps its own best; Full is the plain key.
	var sk: float = HighScoreStoreScript.record_if_best(lat, lon, "test", 90.0, {}, "sketch")
	_check("a sketch score goes on its own board", sk == 90.0 and HighScoreStoreScript.best_score(lat, lon, "test", "sketch") == 90.0)
	_check("a sketch score leaves the full best alone", HighScoreStoreScript.best_score(lat, lon, "test") == 150.0
		and HighScoreStoreScript.best_score(lat, lon, "test", "full") == 150.0)
	_check("a full score never shows on the engineer board", HighScoreStoreScript.best_score(lat, lon, "test", "engineer") == 0.0)
	_check("board keys", HighScoreStoreScript.entry_key("", "full") == "freeplay"
		and HighScoreStoreScript.entry_key("x", "custom") == "x@custom")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(HighScoreStoreScript.root_override)
	HighScoreStoreScript.root_override = ""


func _test_energy_round_trip_efficiency() -> void:
	# Battery 10 kWh full, steady 0.2 kW load over 24 h (light enough that the
	# timeline SOC stays positive). Autonomy must use USABLE stock (timeline SOC
	# × 0.95 charge × 0.95 discharge), while "stock" stays undiscounted for UI.
	var model := GraphModelScript.new()
	model.add_item({
		"id": "bat", "type": "battery", "x": 0.0, "y": 0.0,
		"specs": {"kwh": 10.0, "soc": 1.0, "voltage": 48.0},
	})
	var et := EnergyTimelineScript.new()
	et.configure(10.0, 0.95, 0.95, 0.0)
	et.init_anchor(0.0, 10.0, 0.0, 0.0, 0.2)
	et.record_step(24.0, 0.0, 0.0, 0.2)
	var m: Dictionary = ClosureMetricsScript.compute(model, null, et, 24.0)
	var energy: Dictionary = (m.get("channels", {}) as Dictionary).get("energy", {}) as Dictionary
	var usable := float(energy.get("stock_usable", 0.0))
	var stock := float(energy.get("stock", 0.0))
	var soc_now := et.soc_at(24.0)
	_check("stock reports timeline SOC", absf(stock - soc_now) < 0.05,
			"stock=%.3f soc=%.3f" % [stock, soc_now])
	_check("stock_usable = stock × 0.9025",
			absf(usable - stock * ClosureMetricsScript.BATTERY_ROUND_TRIP_EFF) < 0.001,
			"usable=%.4f stock=%.4f" % [usable, stock])
	# demand ≈ 4.8 kWh over the 24 h window → daily demand 4.8 → autonomy = usable/4.8.
	var days := float(energy.get("autonomy_days", -1.0))
	var demand := float(energy.get("demand", 0.0))
	var expected_days := usable / maxf(demand * (24.0 / 24.0), 0.001)
	_check("autonomy uses usable stock", absf(days - expected_days) < 0.005,
			"days=%.4f expected=%.4f" % [days, expected_days])
	# Ideal-battery override restores nameplate autonomy.
	var m2: Dictionary = ClosureMetricsScript.compute(model, null, et, 24.0,
			ClosureMetricsScript.WINDOW_HOURS, 1.0)
	var energy2: Dictionary = (m2.get("channels", {}) as Dictionary).get("energy", {}) as Dictionary
	_check("efficiency override 1.0 → usable == stock",
			absf(float(energy2.get("stock_usable", 0.0)) - float(energy2.get("stock", -1.0))) < 0.001)


func _test_resource_timeline_integrate() -> void:
	var tl := preload("res://core/resource_timeline.gd").new()
	tl.configure(100.0)
	tl.init_anchor(0.0, 0.0)
	tl.record_step(1.0, 10.0, 10.0, 0.0)
	tl.record_step(2.0, 10.0, 10.0, 0.0)
	var infl: float = tl.integrate_channel(0.0, 2.0, "inflow")
	_check("resource integrate inflow ~20", infl > 18.0 and infl < 22.0, "infl=%.2f" % infl)


# --- F-053 3a ---------------------------------------------------------------------

## One person, a water tank fed 10 L/h for 24 h, a food tank with no inflow,
## and (optionally) a keyless Well Pump. By hand: water closure 1 (240 L in
## vs 50 L used), food 0, waste 0 (nothing recycled), energy idle -> the mean
## is 1/3. That is what this fixture scored before 3a.
func _fixture(with_well: bool, habitat_scope: String = "") -> Array:
	var model := GraphModelScript.new()
	var hab := {
		"id": "hab", "type": "processor", "x": 0.0, "y": 0.0,
		"specs": {
			"role": "habitat", "occupants": 1, "watts": 0.0, "energy_source": "",
			"inputs": [
				{"kind": "water", "rate": 2.083, "unit": "L/h"},
				{"kind": "food", "rate": 0.0625, "unit": "kg/h"},
			],
			"outputs": [],
		},
	}
	if not habitat_scope.is_empty():
		hab["scope_id"] = habitat_scope
	model.add_item(hab)
	model.add_item({"id": "wt", "type": "resource", "x": 0.0, "y": 0.0,
		"specs": {"resource_kind": "water", "capacity_qty": 1000.0, "level": 0.5}})
	model.add_item({"id": "ft", "type": "resource", "x": 0.0, "y": 0.0,
		"specs": {"resource_kind": "food", "capacity_qty": 30.0, "level": 1.0}})
	if with_well:
		model.add_item({"id": "well", "type": "processor", "x": 0.0, "y": 0.0,
			"specs": {"name": "Well Pump", "inputs": [], "energy_source": "ac", "watts": 1500.0,
				"outputs": [{"kind": "water", "rate": 150.0, "unit": "L/h"}]}})
	var flow := FakeFlow.new()
	var tl := ResourceTimelineScript.new()
	tl.configure(1000.0)
	tl.init_anchor(0.0, 0.5)
	for h in range(1, 25):
		tl.record_step(float(h), 10.0, 10.0, 0.0)
	flow.tls["wt"] = tl
	return [model, flow]


func _water(m: Dictionary) -> Dictionary:
	return (m["channels"] as Dictionary)["water"] as Dictionary


func _test_unsealed_unchanged() -> void:
	var fx := _fixture(true)
	var model: GraphModel = fx[0]
	var flow: RefCounted = fx[1]
	var legacy: Dictionary = ClosureMetricsScript.compute(model, flow, null, 24.0)
	var empty: Dictionary = ClosureMetricsScript.compute(model, flow, null, 24.0,
			ClosureMetricsScript.WINDOW_HOURS, ClosureMetricsScript.BATTERY_ROUND_TRIP_EFF, {})
	var with_bw: Dictionary = ClosureMetricsScript.compute(model, flow, null, 24.0,
			ClosureMetricsScript.WINDOW_HOURS, ClosureMetricsScript.BATTERY_ROUND_TRIP_EFF,
			{"bad_week": {"sun_frac": 0.3, "rain_frac": 0.0, "wind_frac": 0.3}, "energy_import_allowed": true})
	_check("no seal -> no atmosphere key", not (legacy["channels"] as Dictionary).has("atmosphere"))
	_check("the pre-3a mean, by hand: 1/3", absf(float(legacy["mean_closure_pct"]) - 1.0 / 3.0) < 1e-12,
		"mean=%.6f" % float(legacy["mean_closure_pct"]))
	_check("water closure 1 with the keyless well dormant", float(_water(legacy)["closure_pct"]) == 1.0
		and float(legacy["supply_drawdown"]) == 0.0)
	_check("empty opts == no opts", float(empty["mean_closure_pct"]) == float(legacy["mean_closure_pct"])
		and float(empty["score"]) == float(legacy["score"]))
	var same := true
	for key in ["energy", "water", "food", "waste"]:
		var a: Dictionary = (legacy["channels"] as Dictionary)[key]
		var b: Dictionary = (with_bw["channels"] as Dictionary)[key]
		for f in ["demand", "supply_local", "supply_import", "stock", "closure_pct", "autonomy_days", "status"]:
			if a.get(f) != b.get(f):
				same = false
	_check("a bad week and the energy flag change no channel number", same)
	_check("...nor the score", float(with_bw["score"]) == float(legacy["score"]))
	_check("score stays the legacy formula", absf(float(legacy["score"]) - (float(legacy["autonomy_person_days"])
		* ClosureMetricsScript.SCORE_AUTONOMY_WEIGHT + float(legacy["mean_closure_pct"]) * ClosureMetricsScript.SCORE_CLOSURE_WEIGHT)) < 1e-9)
	_check("endurance fields present", legacy.has("endurance_days") and legacy.has("endurance_indefinite")
		and legacy.has("endurance_person_days") and legacy.has("endurance_limiting"))
	# Food has 30 kg and no supply: 30 / 1.5 = 20 days binds (water is fed).
	_check("endurance: imports-only food binds at stock / demand", absf(float(legacy["endurance_days"]) - 20.0) < 1e-6
		and str(legacy["endurance_limiting"]) == "food", "days=%s lim=%s" % [str(legacy["endurance_days"]), str(legacy["endurance_limiting"])])
	var open_cmp := GraphModelScript.new()
	open_cmp.add_item({"id": "c", "type": "compound", "child_scope_id": "s_c",
		"specs": {"compound_kind": "", "sealed_atmosphere": {"sealed": false}}})
	_check("an unsealed seal compound grows no atmosphere key",
		not (ClosureMetricsScript.compute(open_cmp, null, null, 24.0)["channels"] as Dictionary).has("atmosphere"))


func _add_seal(model: GraphModel, o2_kg: float, co2_kg: float) -> void:
	model.add_item({"id": "seal", "type": "compound", "x": 0.0, "y": 0.0, "child_scope_id": "s_seal",
		"specs": {"compound_kind": "", "sealed_atmosphere": {"sealed": true, "volume_m3": 1000.0}}})
	model.add_item({"id": "o2", "type": "resource", "scope_id": "s_seal",
		"specs": {"resource_kind": "oxygen", "capacity_qty": 1000.0, "level": o2_kg / 1000.0}})
	model.add_item({"id": "co2", "type": "resource", "scope_id": "s_seal",
		"specs": {"resource_kind": "carbon_dioxide", "capacity_qty": 100.0, "level": co2_kg / 100.0}})


func _test_sealed_channel() -> void:
	var seal := CabinAir.seal_spec({"sealed": true, "volume_m3": 1000.0})
	var o2_kg := CabinAir.outside_kg(seal, "O2")
	var co2_kg := CabinAir.outside_kg(seal, "CO2")
	var open_fx := _fixture(false)
	var sealed_fx := _fixture(false, "s_seal")
	_add_seal(sealed_fx[0], o2_kg, co2_kg)
	var rates := {"seal": {"o2_use_kgph": 0.0162421, "co2_prod_kgph": 0.0181670, "n2_kgph": 0.0}}
	var opts := {"atmosphere": rates}
	var open_m: Dictionary = ClosureMetricsScript.compute(open_fx[0], open_fx[1], null, 24.0)
	var m: Dictionary = ClosureMetricsScript.compute(sealed_fx[0], sealed_fx[1], null, 24.0,
			ClosureMetricsScript.WINDOW_HOURS, ClosureMetricsScript.BATTERY_ROUND_TRIP_EFF, opts)
	var ch: Dictionary = m["channels"]
	_check("a seal -> the atmosphere channel", ch.has("atmosphere"))
	var at: Dictionary = ch.get("atmosphere", {})
	_check("the mean skips it: same as the graph unsealed",
		float(m["mean_closure_pct"]) == float(open_m["mean_closure_pct"]))
	_check("the score and min autonomy are unchanged", float(m["score"]) == float(open_m["score"])
		and float(m["min_autonomy_days"]) == float(open_m["min_autonomy_days"]))
	_check("O2 % and CO2 ppm from the stores", absf(float(at.get("o2_pct", 0.0)) - 20.946) < 1e-6
		and absf(float(at.get("co2_ppm", 0.0)) - 420.0) < 1e-6)
	_check("demand = O2 used over the window", absf(float(at.get("demand", 0.0)) - 0.0162421 * 24.0) < 1e-9)
	_check("stock = O2 above the floor", absf(float(at.get("stock", 0.0)) - CabinAir.o2_above_floor(o2_kg, seal)) < 1e-9)
	var a_o2 := CabinAir.o2_above_floor(o2_kg, seal) / (0.0162421 * 24.0)
	var a_co2 := CabinAir.co2_headroom(co2_kg, seal) / (0.0181670 * 24.0)
	_check("autonomy = min(O2 to floor, CO2 to ceiling)", absf(float(at.get("autonomy_days", 0.0)) - minf(a_o2, a_co2)) < 1e-9)
	_check("no O2 production in a seal reads CRIT", str(at.get("status", "")) == ClosureMetricsScript.STATUS_CRITICAL)
	_check("no leak at outside air", absf(float(at.get("supply_import", -1.0))) < 1e-12)
	var lim := str(m["endurance_limiting"])
	_check("endurance carries the seal", ((m["endurance"] as Dictionary)["per_channel"] as Dictionary).has("atmosphere.o2@seal"))
	_check("energy is open under a default seal (B2), closed without one",
		bool(m["endurance_energy_open"]) and not bool(open_m["endurance_energy_open"]))
	_check("the limiting channel is a survival channel", ["food", "water", "atmosphere", "energy"].has(lim), lim)
	# The 3b telemetry path: rates on the compound, no opts.
	var tel_fx := _fixture(false, "s_seal")
	_add_seal(tel_fx[0], o2_kg - 5.0, co2_kg)
	var seal_item: Dictionary = (tel_fx[0] as GraphModel).get_item("seal")
	(seal_item["specs"] as Dictionary)["seal_o2_use_kgph"] = 0.02
	var tm: Dictionary = ClosureMetricsScript.compute(tel_fx[0], tel_fx[1], null, 24.0)
	var tat: Dictionary = (tm["channels"] as Dictionary)["atmosphere"]
	_check("seal telemetry read without opts", absf(float(tat["demand"]) - 0.48) < 1e-9)
	_check("O2 under outside leaks in: an import", float(tat["supply_import"]) > 0.0)
	# Hypoxia: the flag 3b writes.
	((tel_fx[0] as GraphModel).get_item("hab")["specs"] as Dictionary)["seal_hypoxic"] = true
	var hm: Dictionary = ClosureMetricsScript.compute(tel_fx[0], tel_fx[1], null, 24.0)
	_check("seal_hypoxic -> any_starved", bool(hm["any_starved"]))
	_check("seal_hypoxic -> the atmosphere channel is starved", bool((hm["channels"] as Dictionary)["atmosphere"]["starved"]))
	# A seal with no stores reads its volume at outside air.
	var bare := GraphModelScript.new()
	bare.add_item({"id": "s2", "type": "compound", "child_scope_id": "s_s2",
		"specs": {"compound_kind": "", "sealed_atmosphere": {"sealed": true, "volume_m3": 50.0}}})
	var bm: Dictionary = ClosureMetricsScript.compute(bare, null, null, 24.0)
	_check("a storeless seal reads outside air", absf(float((bm["channels"] as Dictionary)["atmosphere"]["o2_pct"]) - 20.946) < 1e-9)


func _test_well_recharge() -> void:
	var fx := _fixture(true)
	var model: GraphModel = fx[0]
	var flow: RefCounted = fx[1]
	var base: Dictionary = ClosureMetricsScript.compute(model, flow, null, 24.0)
	# Test site (48.4321, -122.1234 style, made up): 1 ha, 300 mm/yr, semi-arid
	# -> 10.27 L/h of recharge against a 150 L/h pump.
	var site := {"area_m2": 10000.0, "precip_mm_yr": 300.0, "aridity": "semi_arid"}
	var over: Dictionary = ClosureMetricsScript.compute(model, flow, null, 24.0,
			ClosureMetricsScript.WINDOW_HOURS, ClosureMetricsScript.BATTERY_ROUND_TRIP_EFF, {"site": site})
	var expect_dd := (150.0 - 10000.0 * 300.0 * 0.03 / 8766.0) * 24.0
	_check("over recharge: drawdown counted", absf(float(over["supply_drawdown"]) - expect_dd) < 1e-6,
		"dd=%.3f" % float(over["supply_drawdown"]))
	_check("over recharge: water closure lower", float(_water(over)["closure_pct"]) < float(_water(base)["closure_pct"]))
	_check("over recharge: the mean falls with it", float(over["mean_closure_pct"]) < float(base["mean_closure_pct"]))
	_check("over recharge: endurance excludes the drawdown",
		float(((over["endurance"] as Dictionary)["per_channel"] as Dictionary)["water"]["excluded"]) > 0.0)
	var wet := {"area_m2": 100000.0, "precip_mm_yr": 1200.0, "aridity_index": 1.1}
	var under: Dictionary = ClosureMetricsScript.compute(model, flow, null, 24.0,
			ClosureMetricsScript.WINDOW_HOURS, ClosureMetricsScript.BATTERY_ROUND_TRIP_EFF, {"site": wet})
	_check("under recharge (2,738 L/h humid): unchanged", float(under["supply_drawdown"]) == 0.0
		and float(_water(under)["closure_pct"]) == float(_water(base)["closure_pct"])
		and float(under["mean_closure_pct"]) == float(base["mean_closure_pct"]))
	var well: Dictionary = model.get_item("well")
	(well["specs"] as Dictionary)["recharge_lph"] = 200.0
	var keyed_ok: Dictionary = ClosureMetricsScript.compute(model, flow, null, 24.0)
	_check("a well's own recharge_lph above its output: unchanged", float(keyed_ok["supply_drawdown"]) == 0.0
		and float(_water(keyed_ok)["closure_pct"]) == 1.0)
	(well["specs"] as Dictionary)["recharge_lph"] = 5.0
	var keyed_over: Dictionary = ClosureMetricsScript.compute(model, flow, null, 24.0)
	_check("recharge_lph live without site facts", absf(float(keyed_over["supply_drawdown"]) - 145.0 * 24.0) < 1e-6)
	(well["specs"] as Dictionary)["recharge_lph"] = 140.0
	(well["specs"] as Dictionary)["live_output_lph"] = 148.0
	var live: Dictionary = ClosureMetricsScript.compute(model, flow, null, 24.0)
	# ~240 L in, 8 L/h x 24 = 192 drawn down -> ~48 L local vs 49.99 L demand.
	var local_after := float(_water(base)["supply_local"]) - 192.0
	_check("the live output (3b) is used over the nameplate", absf(float(live["supply_drawdown"]) - 192.0) < 1e-6
		and absf(float(_water(live)["supply_local"]) - local_after) < 1e-9
		and absf(float(_water(live)["closure_pct"]) - local_after / (2.083 * 24.0)) < 1e-9,
		"dd=%.4f local=%.4f closure=%.6f" % [float(live["supply_drawdown"]), float(_water(live)["supply_local"]),
			float(_water(live)["closure_pct"])])


func _test_rain_and_endurance() -> void:
	var fx := _fixture(false)
	var model: GraphModel = fx[0]
	model.add_item({"id": "roof", "type": "catchment", "x": 0.0, "y": 0.0,
		"specs": {"name": "Roof Catchment (50 m²)", "catchment_kind": "rain", "area_m2": 50.0}})
	var site := {"area_m2": 10000.0, "precip_mm_yr": 300.0, "aridity": "semi_arid"}
	var base: Dictionary = ClosureMetricsScript.compute(model, fx[1], null, 24.0)
	var with_site: Dictionary = ClosureMetricsScript.compute(model, fx[1], null, 24.0,
			ClosureMetricsScript.WINDOW_HOURS, ClosureMetricsScript.BATTERY_ROUND_TRIP_EFF, {"site": site})
	_check("rain catchment water stays renewable (no drawdown)", float(with_site["supply_drawdown"]) == 0.0
		and float(_water(with_site)["closure_pct"]) == float(_water(base)["closure_pct"]))
	_check("a catchment is renewable", EnduranceGrade.supply_class_of(model.get_item("roof")) == EnduranceGrade.RENEWABLE)
	# Feed the food tank from the beds' side too: the site lives on its flows.
	var ftl := ResourceTimelineScript.new()
	ftl.configure(30.0)
	ftl.init_anchor(0.0, 1.0)
	for h in range(1, 25):
		ftl.record_step(float(h), 0.1, 0.1, 0.0)
	(fx[1] as FakeFlow).tls["ft"] = ftl
	var wet_week := {"sun_frac": 0.5, "rain_frac": 0.5, "wind_frac": 0.5}
	var open_site: Dictionary = ClosureMetricsScript.compute(model, fx[1], null, 24.0,
			ClosureMetricsScript.WINDOW_HOURS, ClosureMetricsScript.BATTERY_ROUND_TRIP_EFF, {"bad_week": wet_week})
	_check("an open site on rain and beds endures indefinitely", bool(open_site["endurance_indefinite"]),
		"days=%s lim=%s" % [str(open_site["endurance_days"]), str(open_site["endurance_limiting"])])
	_check("indefinite is INF, never a fake number in the score", float(open_site["endurance_days"]) == INF
		and is_finite(float(open_site["score"])))
	_check("an open site has no air channel to fail", not (open_site["channels"] as Dictionary).has("atmosphere"))
	_check("no archive -> the grade is est", bool(base["endurance_est"]) and not bool(open_site["endurance_est"]))


# --- F-053 3b ---------------------------------------------------------------------


## A real engine with the cabin-air delegate: one person (Population, 1 occupant)
## inside a default seal, stepped a day. The seal reports itself on its compound;
## ClosureMetrics reads that. `sealed` false is the same graph with the seal off.
func _stepped_graph(sealed: bool) -> Array:
	PopTestPrefs.reset_defaults()
	var model := GraphModelScript.new()
	var seal := CabinAir.seal_spec({"sealed": true})
	var caps := CabinAir.store_caps(seal)
	var ini := CabinAir.initial_kg(seal)
	model.add_item({"id": "seal", "type": "compound", "child_scope_id": "s_seal",
		"specs": {"name": "Sealed Atmosphere", "compound_kind": "", "sealed_atmosphere": {"sealed": sealed}}})
	for k in ["oxygen", "carbon_dioxide", "cabin_humidity"]:
		model.add_item({"id": k, "type": "resource", "scope_id": "s_seal",
			"specs": {"name": k, "resource_kind": k, "capacity_qty": caps[k], "capacity_unit": "kg",
				"level": float(ini[k]) / float(caps[k])}})
	var hp := ComponentPresets.find_preset_by_label("Population")
	var hs: Dictionary = (hp.get("specs", {}) as Dictionary).duplicate(true)
	hs["occupants"] = 1
	model.add_item({"id": "hab", "type": "processor", "scope_id": "s_seal", "specs": hs})
	var eng := ResourceFlowEngineScript.new()
	eng.setup(model, null)
	var delegate := SealedAtmosphere.attach_to(eng)
	model.sim_writing = true
	eng.simulate_step_for_test(0.0, 0.0)
	var t := 0.0
	for i in 96:
		t += 0.25
		eng.simulate_step_for_test(t, 0.25)
	return [model, eng, delegate, t]


func _test_stepped_seal() -> void:
	var sealed_fx := _stepped_graph(true)
	var open_fx := _stepped_graph(false)
	var sm: Dictionary = ClosureMetricsScript.compute(sealed_fx[0], sealed_fx[1], null, float(sealed_fx[3]))
	var om: Dictionary = ClosureMetricsScript.compute(open_fx[0], open_fx[1], null, float(open_fx[3]))
	var ch: Dictionary = sm["channels"]
	_check("a stepped seal reports a live atmosphere channel", ch.has("atmosphere")
		and not (om["channels"] as Dictionary).has("atmosphere"))
	var at: Dictionary = ch.get("atmosphere", {})
	_check("a day of one person: O2 fell below 20.946 and CO2 rose above 420",
		float(at.get("o2_pct", 99.0)) < 20.946 and float(at.get("co2_ppm", 0.0)) > 420.0,
		"o2=%s co2=%s" % [str(at.get("o2_pct")), str(at.get("co2_ppm"))])
	var spec: Dictionary = (sealed_fx[0] as GraphModel).get_item("seal")["specs"]
	_check("the seal reports the Population's O2 use (0.6117 kg/day) from telemetry",
		absf(float(spec.get("seal_o2_use_kgph", 0.0)) * 24.0 - 0.611686) < 2e-3,
		str(float(spec.get("seal_o2_use_kgph", 0.0)) * 24.0))
	_check("the atmosphere demand is that use over the window", float(at.get("demand", 0.0)) > 0.0)
	_check("the mean closure is unchanged against the unsealed graph",
		absf(float(sm["mean_closure_pct"]) - float(om["mean_closure_pct"])) < 1e-9)
	_check("...and so is the score", absf(float(sm["score"]) - float(om["score"])) < 1e-9)
	_check("the endurance grade carries the seal's air",
		((sm["endurance"] as Dictionary)["per_channel"] as Dictionary).has("atmosphere.o2@seal"))
	_check("the atmosphere channel is live, not the outside-air fallback", float(at.get("o2_pct", 0.0)) != 20.946)


func _test_supply_refinements() -> void:
	# Energy: the aux kWh split by the sources' live output.
	var m := GraphModelScript.new()
	m.add_item({"id": "w1", "type": "wind", "specs": {"current_output_kw": 1.0}})
	m.add_item({"id": "g1", "type": "processor", "specs": {"name": "Woodgas DC Generator",
		"inputs": [{"kind": "woodgas", "rate": 3.0, "unit": "m³/h"}],
		"outputs": [{"kind": "dc_electricity", "rate": 3.0, "unit": "kW"}], "current_output_kw": 2.0}})
	m.add_item({"id": "imp", "type": "processor", "specs": {"counts_as_import": true, "import_kind": "woodgas",
		"outputs": [{"kind": "woodgas", "rate": 3.0, "unit": "m³/h"}]}})
	var en := {"supply_aux": 3.0, "supply_solar": 0.0}
	var sup := {EnduranceGrade.RENEWABLE: 3.0, EnduranceGrade.RELIANCE: 0.0, "mix": {"sun": 0.0, "wind": 3.0}}
	var own := sup.duplicate(true)
	ClosureMetricsScript._refine_energy_supply(own, en, m, 1.0)
	_check("a generator on its own fuel is steady, wind stays wind",
		absf(float((own["mix"] as Dictionary)["steady"]) - 2.0) < 1e-9
		and absf(float((own["mix"] as Dictionary)["wind"]) - 1.0) < 1e-9
		and float(own[EnduranceGrade.RELIANCE]) == 0.0)
	m.add_connection({"source_item_id": "imp", "target_item_id": "g1"})
	var fed := sup.duplicate(true)
	ClosureMetricsScript._refine_energy_supply(fed, en, m, 1.0)
	_check("a generator on imported fuel is reliance (2 of the 3 kWh)",
		absf(float(fed[EnduranceGrade.RELIANCE]) - 2.0) < 1e-9 and absf(float(fed[EnduranceGrade.RENEWABLE]) - 1.0) < 1e-9)
	var bare := GraphModelScript.new()
	bare.add_item({"id": "w2", "type": "wind", "specs": {}})
	var none := sup.duplicate(true)
	ClosureMetricsScript._refine_energy_supply(none, en, bare, 1.0)
	_check("no source reports its output: nothing changes", none == sup)
	# Water: wells steady, catchments rain, the rest recycling (steady).
	var wm := GraphModelScript.new()
	wm.add_item({"id": "roof", "type": "catchment", "specs": {"name": "Roof Catchment", "area_m2": 50.0, "runoff_coeff": 0.85}})
	var site := {"area_m2": 1000.0, "precip_mm_yr": 876.6, "aridity_index": 0.8}
	var mix0 := {"steady": 20.0, "rain": 130.0}
	var mix1: Dictionary = ClosureMetricsScript._refine_water_mix(wm, {"site": site}, 150.0, 20.0, mix0)
	# 50 m2 x 0.85 x 876.6 mm / 8766 h = 4.25 L/h = 102 L/day.
	_check("rain = what the roof catches; the rest of the renewable is recycling",
		absf(float(mix1["rain"]) - 102.0) < 1e-6 and absf(float(mix1["steady"]) - 48.0) < 1e-6,
		str(mix1))
	_check("without site facts the old mix stands", ClosureMetricsScript._refine_water_mix(wm, {}, 150.0, 20.0, mix0) == mix0)


func _test_archive_climate() -> void:
	var rain := PackedFloat32Array()
	rain.resize(8760)
	for d in 365:
		rain[d * 24] = 0.5 if (d >= 100 and d <= 106) else 2.0
	var total_r := 358.0 * 2.0 + 7.0 * 0.5
	var sun := PackedFloat32Array()
	sun.resize(8760)
	sun.fill(100.0)
	for h in range(2400, 2400 + 168):
		sun[h] = 25.0
	var wind := PackedFloat32Array()
	wind.resize(8760)
	wind.fill(4.0)
	for h in range(5000, 5000 + 168):
		wind[h] = 2.0
	var temp := PackedFloat32Array()
	temp.resize(8760)
	temp.fill(10.0)
	var series := {"precipitation": rain, "shortwave_radiation": sun, "wind_speed_10m": wind, "temperature_2m": temp}
	var bw := ArchiveClimate.bad_week(series)
	var mean_r := total_r / 8760.0 * 168.0
	_check("rain_frac = driest week / the mean week", absf(float(bw["rain_frac"]) - 3.5 / mean_r) < 1e-6, str(bw))
	var sun_total := 8760.0 * 100.0 - 168.0 * 75.0
	_check("sun_frac = darkest week / the mean week",
		absf(float(bw["sun_frac"]) - 168.0 * 25.0 / (sun_total / 8760.0 * 168.0)) < 1e-6)
	var wind_total := (8760.0 - 168.0) * 64.0 + 168.0 * 8.0
	_check("wind_frac is on v cubed (a turbine's power)",
		absf(float(bw["wind_frac"]) - 168.0 * 8.0 / (wind_total / 8760.0 * 168.0)) < 1e-6)
	_check("a full archive is not an estimate", not bool(bw["est"]))
	var part := ArchiveClimate.bad_week({"precipitation": rain})
	_check("a partial archive keeps the defaults for the rest and says est",
		bool(part["est"]) and float(part["sun_frac"]) == float(EnduranceGrade.BAD_WEEK_EST["sun_frac"]))
	_check("no archive: no bad week, never invented", ArchiveClimate.bad_week({}).is_empty()
		and ArchiveClimate.bad_week({"precipitation": rain.slice(0, 100)}).is_empty())
	var facts := ArchiveClimate.site_facts(series, 12345.0)
	var pet := TerraceField.et0_mm_day(10.0) * 365.25
	var precip := total_r * 8766.0 / 8760.0
	_check("site facts: annual precipitation, PET and the aridity index",
		absf(float(facts["precip_mm_yr"]) - precip) < 1e-4 and absf(float(facts["pet_mm_yr"]) - pet) < 1e-6
		and absf(float(facts["aridity_index"]) - precip / pet) < 1e-9 and float(facts["area_m2"]) == 12345.0, str(facts))
	_check("no area, a short year or no temperature: no facts", ArchiveClimate.site_facts(series, 0.0).is_empty()
		and ArchiveClimate.site_facts({"precipitation": rain.slice(0, 100), "temperature_2m": temp}, 1.0).is_empty()
		and ArchiveClimate.site_facts({"precipitation": rain}, 1.0).is_empty())
