extends SceneTree

## Headless self-test for reversible resource timelines + habitat demand.
## Run with:
##   Godot.exe.exe --headless --path . --script power_system/sources/resource_flow_selftest.gd

const ResourceTimelineScript := preload("res://core/resource_timeline.gd")
const ResourceKindsScript := preload("res://system_graph/data/resource_kinds.gd")
const ResourceFlowEngineScript := preload("res://system_graph/resource_flow_engine.gd")
const GraphModelScript := preload("res://system_graph/data/graph_model.gd")
const PbiBiomassScript := preload("res://system_graph/pbi_biomass.gd")
const DcPowerWiringScript := preload("res://system_graph/dc_power_wiring.gd")
const GraphHubPortsScript := preload("res://system_graph/graph_hub_ports.gd")
const GraphPortServiceScript := preload("res://system_graph/graph_port_service.gd")
const ComponentPresetsScript := preload("res://system_graph/data/component_presets.gd")
const SimRenderCacheScript := preload("res://core/sim/sim_render_cache.gd")

var _failures: int = 0
var _checks: int = 0


func _initialize() -> void:
	# Every scope lookup is checked against a fresh scan (GraphModel's cache).
	GraphModel.scope_cache_check = true
	# A player's saved testing switches (user://pop_testing.cfg — "ideal
	# supply" never starves a habitat) must not leak into the starvation pins.
	PopTestPrefs.reset_defaults()
	_test_step_level()
	_test_reversible_timeline()
	_test_timeline_high_speed_lod()
	_test_processor_migration()
	_test_resource_migration()
	_test_habitat_24h_depletion()
	_test_habitat_waste_mass_balance()
	_test_habitat_full_waste_tank_overflows()
	_test_habitat_starvation()
	_test_habitat_occupants_scale()
	_test_habitat_scrub_rewind()
	_test_habitat_pop_demand_override()
	_test_habitat_pop_starvation()
	_test_home_grown_food_kcal()
	_test_food_machine_switch_and_wires()
	_test_habitat_pop_waste_uncapped()
	_test_biomass_catchment_manual_area()
	_test_biodigester_resource_kinds()
	_test_step_overflow_qty()
	_test_tank_overflow_tracking()
	_test_unlimited_capacity_sink()
	_test_allow_negative_deficit_supply()
	_test_rain_catchment_pbi_gate()
	_test_rain_catchment_full_tank_stops()
	_test_catchment_direct_to_turbine()
	_test_pond_budget_stage_rain_spill()
	_test_site_balance()
	_test_pv_array_and_projection()
	_test_jit_tank_transfer()
	_test_processor_power_gating()
	_test_ac_power_wire_bidirectional()
	_test_ac_power_through_compound()
	_test_unconnected_output_flagged()
	_test_optional_output_drains()
	_test_node_state_reasons()
	_test_habitat_node_state()
	_test_gift_station()
	_test_render_step_determinism()
	_test_model_revisions()
	_test_replay_truncate_and_snapshots()
	_test_sim_render_cache()
	_test_biochar_electric_input_fix()
	_test_processor_ready_idle()
	_test_graph_ac_load_running_draws()
	_test_dc_electricity_port_topology()
	_test_dc_generator_gas_lhv()
	_test_dc_generator_output_telemetry()
	_test_dc_power_wiring_trace()
	_test_dc_direct_charge_migration()
	_test_graph_wind_hydro_dc_aggregation()
	_test_gravity_jit_gate()
	_test_site_layout_seed_and_clamp()
	_test_jit_conduit_derate()
	_test_jit_severed_conduit()
	_test_lab_sim_inflow_realtime_paused()
	_test_spec_driven_hydro()
	_test_stream_intake_supply()
	_test_penstock_wins_inlet_and_no_phantom_power()
	_test_penstock_conn_authority()
	_test_no_head_zero_flow()
	_test_isru_catalog_kinds()
	_test_ro_purifier_mass_balance()
	_test_soil_blender_passive()
	_test_urine_diversion()
	_test_grown_share()
	_test_establish_ramp()
	_test_loop_presets()
	_test_f053_biosphere_presets()
	_test_f053_nutrient_bed()
	_test_f053_sealed_atmosphere()
	_test_f053_sunlit_beds()
	_test_unpack_items()
	_test_manifest_seed()
	_test_ledger_drain_reconcile()
	if _failures == 0:
		print("RESOURCE SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("RESOURCE SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _preset_specs(label: String) -> Dictionary:
	for preset: Dictionary in ComponentPresetsScript.PROCESSORS:
		if str(preset.get("label", "")) == label:
			return (preset.get("specs", {}) as Dictionary).duplicate(true)
	return {}


## ISRU catalog integrity: every processor preset's port kinds must be
## registered in ResourceKinds — a typo'd kind ships a processor whose port
## can never legally wire, and nothing else checks the catalog as a whole.
func _test_isru_catalog_kinds() -> void:
	for preset: Dictionary in ComponentPresetsScript.PROCESSORS:
		var label := str(preset.get("label", "?"))
		var specs: Dictionary = preset.get("specs", {}) as Dictionary
		for io_key: String in ["inputs", "outputs"]:
			for io: Variant in (specs.get(io_key, []) as Array):
				var kind := str((io as Dictionary).get("kind", ""))
				_check("preset '%s' %s kind '%s' registered" % [label, io_key, kind],
					ResourceKindsScript.has_kind(kind), "unregistered resource kind")
	_check("soil kind registered", ResourceKindsScript.has_kind("soil"))
	_check("soil alias growing_medium",
		ResourceKindsScript.kinds_compatible("soil", "growing_medium"))
	_check("soil/biomass distinct",
		not ResourceKindsScript.kinds_compatible("soil", "biomass"))
	_check("soil/mud distinct",
		not ResourceKindsScript.kinds_compatible("soil", "mud"))
	# The new water/greenhouse/materials presets exist and opted into absolute
	# port rates where their ports differ (the min+proportion path would
	# squash them — see _process_processor's io_absolute comment).
	for label2: String in ["RO Purifier", "Water Distiller", "Greenhouse Grow Bed",
			"PP Injection Molder", "Soil Blender", "Greywater Filter"]:
		var s := _preset_specs(label2)
		_check("preset '%s' exists" % label2, not s.is_empty())
		_check("preset '%s' io_absolute" % label2, bool(s.get("io_absolute", false)))
	_check("preset 'Atmospheric Water Gen' exists",
		not _preset_specs("Atmospheric Water Gen").is_empty())


## RO Purifier (io_absolute, AC-powered): each port moves its EXACT authored
## rate — the 10 L/h concentrate must not min-squash the 30 L/h permeate —
## and the mass balances: 40 L feed = 30 L permeate + 10 L to greywater.
func _test_ro_purifier_mass_balance() -> void:
	var specs := _preset_specs("RO Purifier")
	if specs.is_empty():
		_check("RO preset exists", false)
		return
	specs["current_state"] = "on"
	var model = GraphModelScript.new()
	model.add_item({"id": "feed", "type": "resource", "specs": {
		"name": "Feed Tank", "resource_kind": "water",
		"capacity_qty": 1000.0, "capacity_unit": "L", "level": 1.0}})
	model.add_item({"id": "ro", "type": "processor", "specs": specs})
	model.add_item({"id": "perm", "type": "resource", "specs": {
		"name": "Permeate", "resource_kind": "water",
		"capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.0}})
	model.add_item({"id": "conc", "type": "resource", "specs": {
		"name": "Concentrate", "resource_kind": "greywater",
		"capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.0}})
	model.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Controller"}})
	model.add_connection({"id": "c0", "polarity": "resource", "resource_type": "water",
		"source_item_id": "feed", "source_handle_id": "output",
		"target_item_id": "ro", "target_handle_id": "res_in_0"})
	model.add_connection({"id": "c1", "polarity": "resource", "resource_type": "water",
		"source_item_id": "ro", "source_handle_id": "res_out_0",
		"target_item_id": "perm", "target_handle_id": "input"})
	model.add_connection({"id": "c2", "polarity": "resource", "resource_type": "greywater",
		"source_item_id": "ro", "source_handle_id": "res_out_1",
		"target_item_id": "conc", "target_handle_id": "input"})
	model.add_connection({"id": "c_pwr", "polarity": "ac",
		"source_item_id": "ctrl", "source_handle_id": "acOutput",
		"target_item_id": "ro", "target_handle_id": "power_in"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var feed := _tank_level(model, "feed")
	var perm := _tank_level(model, "perm")
	var conc := _tank_level(model, "conc")
	_check("RO 1h: feed -40 L", absf(feed - 0.96) < 0.005, "feed=%.4f" % feed)
	_check("RO 1h: permeate +30 L", absf(perm - 0.03) < 0.005, "perm=%.4f" % perm)
	_check("RO 1h: concentrate +10 L", absf(conc - 0.01) < 0.005, "conc=%.4f" % conc)
	# Mass conservation across the membrane (in L; all three are water-dimension).
	var moved_in := (1.0 - feed) * 1000.0
	var moved_out := perm * 1000.0 + conc * 1000.0
	_check("RO 1h: mass conserved", absf(moved_in - moved_out) < 0.5,
		"in=%.2f out=%.2f" % [moved_in, moved_out])


## An OPTIONAL output (the Greywater Filter's backwash) left unwired drains on
## site: it must not borrow the node's other output tank. With that fallback
## the filter's 3 L/h backwash capped the whole filter at 3 L/h (min-squash)
## and its litres landed in the reclaimed-water tank. The filter is
## io_absolute (each port its own rate), so one filter for one hour treats
## 20 × 0.85 = 17 L of greywater and makes 17 × 0.85 = 14.45 L of water; the
## backwash (2.55 L) drains unwired, and with a tank on its port it lands
## there without squashing the filter.
func _test_optional_output_drains() -> void:
	var specs := _preset_specs("Greywater Filter")
	if specs.is_empty():
		_check("Greywater Filter preset exists", false)
		return
	specs["current_state"] = "on"
	var model = GraphModelScript.new()
	model.add_item({"id": "grey", "type": "resource", "specs": {
		"name": "Greywater", "resource_kind": "greywater",
		"capacity_qty": 1000.0, "capacity_unit": "L", "level": 1.0}})
	model.add_item({"id": "gf", "type": "processor", "specs": specs})
	model.add_item({"id": "clean", "type": "resource", "specs": {
		"name": "Reclaimed", "resource_kind": "water",
		"capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.0}})
	model.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Controller"}})
	model.add_connection({"id": "c0", "polarity": "resource", "resource_type": "greywater",
		"source_item_id": "grey", "source_handle_id": "output",
		"target_item_id": "gf", "target_handle_id": "res_in_0"})
	model.add_connection({"id": "c1", "polarity": "resource", "resource_type": "water",
		"source_item_id": "gf", "source_handle_id": "res_out_0",
		"target_item_id": "clean", "target_handle_id": "input"})
	model.add_connection({"id": "c_pwr", "polarity": "ac",
		"source_item_id": "ctrl", "source_handle_id": "acOutput",
		"target_item_id": "gf", "target_handle_id": "power_in"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var grey_l := (1.0 - _tank_level(model, "grey")) * 1000.0
	var clean_l := _tank_level(model, "clean") * 1000.0
	_check("greywater filter 1h: treats 17 L, not the 3 L/h backwash",
		absf(grey_l - 17.0) < 0.5, "treated=%.2f L" % grey_l)
	_check("greywater filter 1h: 14.45 L of water out", absf(clean_l - 14.45) < 0.5,
		"out=%.2f L" % clean_l)
	_check("greywater filter 1h: backwash did not land in the water tank",
		clean_l < grey_l - 1.0, "in=%.2f out=%.2f" % [grey_l, clean_l])
	# The backwash wired to its own tank: the filter still treats 17 L/h.
	model.add_item({"id": "bw", "type": "resource", "specs": {
		"name": "Backwash", "resource_kind": "greywater",
		"capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.0}})
	model.add_connection({"id": "c2", "polarity": "resource", "resource_type": "greywater",
		"source_item_id": "gf", "source_handle_id": "res_out_1",
		"target_item_id": "bw", "target_handle_id": "input"})
	var engine2 = ResourceFlowEngineScript.new()
	engine2.setup(model, null)
	engine2.power_available_override = 1
	engine2.simulate_step_for_test(1.0, 1.0)
	var grey0 := _tank_level(model, "grey") * 1000.0
	var clean0 := _tank_level(model, "clean") * 1000.0
	engine2.simulate_step_for_test(2.0, 2.0)
	var grey2 := (_tank_level(model, "grey") * 1000.0)
	var bw_l := _tank_level(model, "bw") * 1000.0
	_check("greywater filter, backwash wired: still treats 17 L/h",
		absf((grey0 - grey2) - 17.0) < 0.5, "treated=%.2f L" % (grey0 - grey2))
	_check("greywater filter, backwash wired: 2.55 L/h to the backwash tank",
		absf(bw_l - 2.55) < 0.3, "backwash=%.2f L" % bw_l)
	_check("greywater filter, backwash wired: water out unchanged",
		absf((_tank_level(model, "clean") * 1000.0 - clean0) - 14.45) < 0.5,
		"out=%.2f L" % (_tank_level(model, "clean") * 1000.0 - clean0))


## Soil Blender (passive, io_absolute): runs with no power wire at all, and
## the blend is mass-exact — 0.5 kg biochar + 4.5 kg nutrients → 5.0 kg soil.
func _test_soil_blender_passive() -> void:
	var specs := _preset_specs("Soil Blender")
	if specs.is_empty():
		_check("Soil Blender preset exists", false)
		return
	specs["current_state"] = "on"
	var model = GraphModelScript.new()
	model.add_item({"id": "char", "type": "resource", "specs": {
		"name": "Biochar Store", "resource_kind": "biochar",
		"capacity_qty": 50.0, "capacity_unit": "kg", "level": 1.0}})
	model.add_item({"id": "nutr", "type": "resource", "specs": {
		"name": "Nutrient Store", "resource_kind": "nutrients",
		"capacity_qty": 50.0, "capacity_unit": "kg", "level": 1.0}})
	model.add_item({"id": "blend", "type": "processor", "specs": specs})
	model.add_item({"id": "soil", "type": "resource", "specs": {
		"name": "Soil Bin", "resource_kind": "soil",
		"capacity_qty": 50.0, "capacity_unit": "kg", "level": 0.0}})
	model.add_connection({"id": "c0", "polarity": "resource", "resource_type": "biochar",
		"source_item_id": "char", "source_handle_id": "output",
		"target_item_id": "blend", "target_handle_id": "res_in_0"})
	model.add_connection({"id": "c1", "polarity": "resource", "resource_type": "nutrients",
		"source_item_id": "nutr", "source_handle_id": "output",
		"target_item_id": "blend", "target_handle_id": "res_in_1"})
	model.add_connection({"id": "c2", "polarity": "resource", "resource_type": "soil",
		"source_item_id": "blend", "source_handle_id": "res_out_0",
		"target_item_id": "soil", "target_handle_id": "input"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	# Headless fail-closed gate: _processor_has_power bails with no host even
	# for passive machines. The passive contract under test is "no AC WIRE
	# required" — note the graph above has no controller and no power_in wire.
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var char_l := _tank_level(model, "char")
	var nutr_l := _tank_level(model, "nutr")
	var soil_l := _tank_level(model, "soil")
	_check("blend 1h: biochar -0.5 kg", absf(char_l - 0.99) < 0.002, "char=%.4f" % char_l)
	_check("blend 1h: nutrients -4.5 kg", absf(nutr_l - 0.91) < 0.002, "nutr=%.4f" % nutr_l)
	_check("blend 1h: soil +5.0 kg", absf(soil_l - 0.10) < 0.002, "soil=%.4f" % soil_l)
	var mass_in := (1.0 - char_l) * 50.0 + (1.0 - nutr_l) * 50.0
	var mass_out := soil_l * 50.0
	_check("blend 1h: mass exact", absf(mass_in - mass_out) < 0.05,
		"in=%.3f out=%.3f" % [mass_in, mass_out])


## A habitat with a urine port (urine-diverting toilets): the urine leaves
## through its own port, the blackwater carries only the rest, and the two
## add up to what one flush toilet would send (the water balance is the same).
func _test_urine_diversion() -> void:
	var g := _build_habitat_graph(10, 1.0, 0.8)
	var model = g["model"]
	var engine = g["engine"]
	var hab: Dictionary = model.get_item("hab")
	var sp: Dictionary = (hab["specs"] as Dictionary).duplicate(true)
	(sp["outputs"] as Array).append({"kind": "urine", "rate": 0.047, "unit": "L/h"})
	model.update_item("hab", {"specs": sp})
	model.add_item({"id": "urine", "type": "resource", "specs": {
		"name": "Urine", "resource_kind": "urine", "capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.0}})
	model.add_connection({"id": "c_ur", "polarity": "resource", "resource_type": "urine",
		"source_item_id": "hab", "source_handle_id": "res_out_3",
		"target_item_id": "urine", "target_handle_id": "input"})
	engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	var b0 := _tank_level(model, "black")
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var urine_l := _tank_level(model, "urine") * 1000.0
	var black_l := (_tank_level(model, "black") - b0) * float((model.get_item("black")["specs"] as Dictionary).get("capacity_qty", 1.0))
	var water_lph := 2.083 * 10.0
	var want_u := water_lph * ResourceFlowEngineScript.HABITAT_URINE_YIELD * ResourceFlowEngineScript.HABITAT_URINE_DIVERSION
	_check("urine-diverting habitat: urine on its own port", absf(urine_l - want_u) < 0.02,
		"urine=%.4f want %.4f" % [urine_l, want_u])
	_check("urine-diverting habitat: urine + brownwater = the flush toilet's blackwater",
		absf(urine_l + black_l - water_lph * ResourceFlowEngineScript.HABITAT_BLACKWATER_YIELD) < 0.05,
		"urine %.3f + black %.3f vs %.3f" % [urine_l, black_l, water_lph * ResourceFlowEngineScript.HABITAT_BLACKWATER_YIELD])
	_check("urine is about 1.1 L a person a day", absf(want_u / 10.0 * 24.0 - 1.14) < 0.05,
		"%.3f L/p/d" % (want_u / 10.0 * 24.0))


## A store's grown share: what a grower credits mixes in at 1, what is unpacked
## from bought supplies at 0; food_on_hand weighs every food store by kcal and
## counts a fresh-crop store as grown; a full store keeps its share.
func _test_grown_share() -> void:
	var model := GraphModelScript.new()
	model.add_item({"id": "pantry", "type": "resource", "specs": {"name": "Pantry", "resource_kind": "food",
		"capacity_qty": 100.0, "capacity_unit": "kg", "level": 0.5, "kcal_per_kg": 2000.0}})
	model.add_item({"id": "fresh", "type": "resource", "specs": {"name": "Fresh", "resource_kind": "fresh_crop",
		"capacity_qty": 10.0, "capacity_unit": "kg", "level": 1.0, "kcal_per_kg": 500.0}})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.simulate_step_for_test(0.0, 0.0)
	var fh: Dictionary = engine.food_on_hand(0.0)
	_check("grown share: an opening store with none is bought food, fresh crop all grown",
		absf(float(fh["share"]) - 5000.0 / 105000.0) < 1e-3 and absf(float(fh["kcal"]) - 105000.0) < 1.0, str(fh))
	engine._mix_grown_share("pantry", 50.0, 50.0, 1.0)
	_check("grown share: 50 kg grown into 50 kg bought is half",
		absf(float((model.get_item("pantry")["specs"] as Dictionary).get("grown_share", -1.0)) - 0.5) < 1e-4)
	engine._mix_grown_share("pantry", 100.0, 100.0, 0.0)
	_check("grown share: as much bought again halves it",
		absf(float((model.get_item("pantry")["specs"] as Dictionary).get("grown_share", -1.0)) - 0.25) < 1e-4)
	fh = engine.food_on_hand(0.0)
	var want := (100000.0 * 0.25 + 5000.0) / 105000.0
	_check("grown share: food on hand weighs the stores by kcal",
		absf(float(fh["share"]) - want) < 0.01, "%.4f want %.4f" % [float(fh["share"]), want])


## establish_factor: 1 with no planting stamp, -1 before the planting hour,
## the share of the establishment period after it; a planted bed yields
## that share and draws at least the seedling floor.
func _test_establish_ramp() -> void:
	var E = ResourceFlowEngineScript
	_check("establish: no planting stamp = established", E.establish_factor({"establish_days": 45.0}, 100.0) == 1.0)
	_check("establish: no establish_days = established", E.establish_factor({"planted_abs_h": 50.0}, 10.0) == 1.0)
	var s := {"establish_days": 10.0, "planted_abs_h": 100.0}
	_check("establish: before planting = -1", E.establish_factor(s, 99.0) == -1.0)
	_check("establish: half way", absf(E.establish_factor(s, 100.0 + 120.0) - 0.5) < 1e-6)
	_check("establish: full after the period", E.establish_factor(s, 100.0 + 500.0) == 1.0)
	var specs := _preset_specs("Greenhouse Grow Bed")
	_check("greenhouse bed carries establish_days", float(specs.get("establish_days", 0.0)) > 0.0)
	specs["current_state"] = "on"
	specs["establish_days"] = 10.0
	specs["planted_abs_h"] = 0.0
	var model = GraphModelScript.new()
	model.add_item({"id": "w", "type": "resource", "specs": {"name": "W", "resource_kind": "water",
		"capacity_qty": 1000.0, "capacity_unit": "L", "level": 1.0}})
	model.add_item({"id": "n", "type": "resource", "specs": {"name": "N", "resource_kind": "nutrients",
		"capacity_qty": 10.0, "capacity_unit": "kg", "level": 1.0}})
	model.add_item({"id": "gh", "type": "processor", "specs": specs})
	model.add_item({"id": "f", "type": "resource", "specs": {"name": "F", "resource_kind": "food",
		"capacity_qty": 100.0, "capacity_unit": "kg", "level": 0.0}})
	model.add_connection({"id": "c0", "polarity": "resource", "source_item_id": "w", "source_handle_id": "output",
		"target_item_id": "gh", "target_handle_id": "res_in_0"})
	model.add_connection({"id": "c1", "polarity": "resource", "source_item_id": "n", "source_handle_id": "output",
		"target_item_id": "gh", "target_handle_id": "res_in_1"})
	model.add_connection({"id": "c2", "polarity": "resource", "source_item_id": "gh", "source_handle_id": "res_out_0",
		"target_item_id": "f", "target_handle_id": "input"})
	model.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Controller"}})
	model.add_connection({"id": "c_pwr", "polarity": "ac", "source_item_id": "ctrl", "source_handle_id": "acOutput",
		"target_item_id": "gh", "target_handle_id": "power_in"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	# Day 5 of a 10-day establishment: half the yield, (0.25 + 0.75 × 0.5) of the draw.
	engine.simulate_step_for_test(120.0, 0.0)
	engine.simulate_step_for_test(121.0, 1.0)
	var food_kg := _tank_level(model, "f") * 100.0
	var water_l := (1.0 - _tank_level(model, "w")) * 1000.0
	_check("establish: half-established bed yields half", absf(food_kg - 0.05) < 0.003, "food=%.4f" % food_kg)
	_check("establish: and draws 62.5 % of its water", absf(water_l - 2.0 * 0.625) < 0.05, "water=%.3f" % water_l)


## The nutrient-loop and supply presets: every port's kind is real, the
## mass balances close, and nothing makes water from nothing.
func _test_loop_presets() -> void:
	var unr := _preset_specs("Urine Nutrient Recovery")
	_check("Urine Nutrient Recovery exists + io_absolute", bool(unr.get("io_absolute", false)))
	var out_l := 0.0
	for o: Dictionary in (unr.get("outputs", []) as Array):
		out_l += float(o.get("rate", 0.0))
	_check("Urine Nutrient Recovery: 1 L in, ~1 L out", absf(out_l - 1.0) < 0.01, "%.4f" % out_l)
	var dig := _preset_specs("Brownwater Digester (3 m³)")
	_check("Brownwater Digester takes brownwater (the urine-diverting toilet's flush)",
		str(((dig.get("inputs", []) as Array)[0] as Dictionary).get("kind", "")) == "brownwater")
	var flt := _preset_specs("Digestate Nitrification Filter")
	var f_in := float(((flt.get("inputs", []) as Array)[0] as Dictionary).get("rate", 0.0))
	var f_water := 0.0
	for o2: Dictionary in (flt.get("outputs", []) as Array):
		if str(o2.get("kind", "")) == "irrigation_water":
			f_water = float(o2.get("rate", 0.0))
	_check("Digestate filter: water out below water in", f_water > 0.0 and f_water < f_in)
	var up := _preset_specs("Unpack & Sort Supplies")
	var food_out := 0.0
	var plastic := 0.0  # all plastic kinds: the typed ones + the legacy umbrella
	var out_sum := 0.0
	for o3: Dictionary in (up.get("outputs", []) as Array):
		var ok3 := str(o3.get("kind", ""))
		out_sum += float(o3.get("rate", 0.0))
		if ok3 == "food":
			food_out = float(o3.get("rate", 0.0))
		elif ok3 in ["plastic_waste", "pet_waste", "hdpe_waste", "film_waste", "mixed_plastic_waste"]:
			plastic += float(o3.get("rate", 0.0))
	_check("Unpack: all the food comes out", absf(food_out - 3.0) < 1e-6)
	var packed_in := float(((up.get("inputs", []) as Array)[0] as Dictionary).get("rate", 0.0))
	_check("Unpack v2 is a sorter now", str(up.get("role", "")) == "unpack")
	_check("Unpack: the display rates are mass-exact", absf(out_sum - packed_in) < 1e-6,
		"%.4f vs %.4f" % [out_sum, packed_in])
	_check("Unpack: ~2 % of the packed supplies is plastic (catalog basket share)",
		packed_in > 0.0 and absf(plastic / packed_in - 0.021) < 0.005,
		"%.4f" % (plastic / maxf(packed_in, 1e-9)))
	var imp := _preset_specs("Plastic Collection Run")
	_check("Plastic Collection Run is a material import",
		bool(imp.get("counts_as_import", false)) and bool(imp.get("material_import", false)))
	var gh := _preset_specs("Greenhouse Grow Bed")
	var n_rate := 0.0
	for i2: Dictionary in (gh.get("inputs", []) as Array):
		if str(i2.get("kind", "")) == "nutrients":
			n_rate = float(i2.get("rate", 0.0))
	_check("Greenhouse bed takes about 1 % of its food in N+P+K", absf(n_rate / 0.1 - 0.01) < 0.004,
		"%.4f kg/kg" % (n_rate / 0.1))
	var found_habitat := false
	for h: Dictionary in ComponentPresetsScript.HABITATS:
		if str(h.get("label", "")) == "Population (urine-diverting toilets)":
			found_habitat = true
	_check("urine-diverting Population preset exists", found_habitat)
	for k: String in ["urine", "brine", "irrigation_water", "packaged_food"]:
		_check("kind %s registered" % k, ResourceKindsScript.has_kind(k))


## One processor preset between tanks, run one hour: `ins` / `outs` are
## [[id, kind, capacity, level 0..1, port]], `powered` wires a controller.
## Returns {model, engine}.
func _f053_rig(label: String, ins: Array, outs: Array, powered: bool, abs_h: float = 1.0,
		patch: Dictionary = {}) -> Dictionary:
	var specs := _preset_specs(label)
	specs["current_state"] = "on"
	specs.merge(patch, true)
	var model = GraphModelScript.new()
	model.add_item({"id": "p", "type": "processor", "specs": specs})
	for t in ins:
		model.add_item({"id": str(t[0]), "type": "resource", "specs": {"name": str(t[0]), "resource_kind": str(t[1]),
			"capacity_qty": float(t[2]), "capacity_unit": "kg", "level": float(t[3])}})
		model.add_connection({"id": "ci_" + str(t[0]), "polarity": "resource", "resource_type": str(t[1]),
			"source_item_id": str(t[0]), "source_handle_id": "output",
			"target_item_id": "p", "target_handle_id": "res_in_%d" % int(t[4])})
	for t2 in outs:
		model.add_item({"id": str(t2[0]), "type": "resource", "specs": {"name": str(t2[0]), "resource_kind": str(t2[1]),
			"capacity_qty": float(t2[2]), "capacity_unit": "kg", "level": float(t2[3])}})
		model.add_connection({"id": "co_" + str(t2[0]), "polarity": "resource", "resource_type": str(t2[1]),
			"source_item_id": "p", "source_handle_id": "res_out_%d" % int(t2[4]),
			"target_item_id": str(t2[0]), "target_handle_id": "input"})
	if powered:
		model.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Controller"}})
		model.add_connection({"id": "c_pwr", "polarity": "ac", "source_item_id": "ctrl",
			"source_handle_id": "acOutput", "target_item_id": "p", "target_handle_id": "power_in"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(abs_h - 1.0, 0.0)
	engine.simulate_step_for_test(abs_h, 1.0)
	return {"model": model, "engine": engine}


func _f053_taken(g: Dictionary, id: String, cap: float, from_level: float) -> float:
	return (from_level - _tank_level(g["model"], id)) * cap


## F-053 slice 1: the struvite settler, crystallizer, salicornia beds, the
## magnesia import and the nitrification filter's air mode, run in the engine.
func _test_f053_biosphere_presets() -> void:
	# Struvite Settler (urine): 1 L urine + 1 g MgO + 10 W -> 4.4 g struvite + 1 L liquor.
	var g := _f053_rig("Struvite Settler (urine)", [["pee", "urine", 100.0, 1.0, 0], ["mgo", "magnesia", 1.0, 1.0, 1]],
		[["stv", "struvite", 1.0, 0.0, 0], ["liq", "urine", 100.0, 0.0, 1]], true)
	_check("settler: 4.4 g/h of struvite lands in the store", absf(_tank_level(g["model"], "stv") * 1.0 - 0.0044) < 0.0003,
		"%.5f kg" % _tank_level(g["model"], "stv"))
	_check("settler: takes 1 L/h of urine and 1 g/h of magnesia",
		absf(_f053_taken(g, "pee", 100.0, 1.0) - 1.0) < 0.05 and absf(_f053_taken(g, "mgo", 1.0, 1.0) - 0.001) < 0.0001,
		"urine %.3f mgo %.5f" % [_f053_taken(g, "pee", 100.0, 1.0), _f053_taken(g, "mgo", 1.0, 1.0)])
	_check("settler: the P-depleted liquor leaves as urine, 1 L/h", absf(_tank_level(g["model"], "liq") * 100.0 - 1.0) < 0.05,
		"%.3f L" % (_tank_level(g["model"], "liq") * 100.0))
	var dry := _f053_rig("Struvite Settler (urine)", [["pee", "urine", 100.0, 1.0, 0], ["mgo", "magnesia", 1.0, 0.0, 1]],
		[["stv", "struvite", 1.0, 0.0, 0], ["liq", "urine", 100.0, 0.0, 1]], true)
	_check("settler: with no magnesia in the sack it makes nothing",
		_tank_level(dry["model"], "stv") < 1e-6, "%.6f" % _tank_level(dry["model"], "stv"))
	# Digestate settler.
	var gd := _f053_rig("Struvite Settler (digestate)", [["dg", "liquid_fertilizer", 100.0, 1.0, 0], ["mgo", "magnesia", 1.0, 1.0, 1]],
		[["stv", "struvite", 1.0, 0.0, 0], ["liq", "liquid_fertilizer", 100.0, 0.0, 1]], true)
	_check("digestate settler: 2.8 g/h of struvite", absf(_tank_level(gd["model"], "stv") - 0.0028) < 0.0003,
		"%.5f" % _tank_level(gd["model"], "stv"))
	# Solar Crystallizer: no power, the brine goes in, salt comes out; the
	# distilled water and the bittern are optional and drain when unwired.
	var gc := _f053_rig("Solar Crystallizer (covered pan)", [["br", "brine", 100.0, 1.0, 0]],
		[["salt", "salt", 10.0, 0.0, 0]], false)
	_check("crystallizer: 4.5 g/h of salt with nothing else wired and no power",
		absf(_tank_level(gc["model"], "salt") * 10.0 - 0.0045) < 0.0003, "%.5f kg" % (_tank_level(gc["model"], "salt") * 10.0))
	_check("crystallizer: eats 0.04 L/h of brine", absf(_f053_taken(gc, "br", 100.0, 1.0) - 0.04) < 0.005,
		"%.4f" % _f053_taken(gc, "br", 100.0, 1.0))
	var gc0 := _f053_rig("Solar Crystallizer (covered pan)", [["br", "brine", 100.0, 0.0, 0]],
		[["salt", "salt", 10.0, 0.0, 0]], false)
	_check("crystallizer: an empty brine tank makes no salt", _tank_level(gc0["model"], "salt") < 1e-6)
	# Salicornia beds, established (planted 100 days before).
	var late := 2400.0
	var gb := _f053_rig("Salicornia Bed (50 m², brine + reclaimed water)",
		[["br", "brine", 100.0, 1.0, 0], ["rw", "irrigation_water", 1000.0, 1.0, 1]],
		[["fd", "food", 10.0, 0.0, 0], ["bm", "biomass", 10.0, 0.0, 1]], true, late, {"planted_abs_h": 0.0})
	_check("brine bed: 13 g/h of glasswort tips and 6.1 g/h of stems once established",
		absf(_tank_level(gb["model"], "fd") * 10.0 - 0.013) < 0.001 and absf(_tank_level(gb["model"], "bm") * 10.0 - 0.0061) < 0.0006,
		"food %.5f biomass %.5f" % [_tank_level(gb["model"], "fd") * 10.0, _tank_level(gb["model"], "bm") * 10.0])
	_check("brine bed: draws its 13.7 L/h of reclaimed water and 0.02 L/h of brine",
		absf(_f053_taken(gb, "rw", 1000.0, 1.0) - 13.7) < 0.5 and absf(_f053_taken(gb, "br", 100.0, 1.0) - 0.02) < 0.003,
		"water %.3f brine %.4f" % [_f053_taken(gb, "rw", 1000.0, 1.0), _f053_taken(gb, "br", 100.0, 1.0)])
	var gh := _f053_rig("Salicornia Bed (50 m², brine + reclaimed water)",
		[["br", "brine", 100.0, 1.0, 0], ["rw", "irrigation_water", 1000.0, 1.0, 1]],
		[["fd", "food", 10.0, 0.0, 0], ["bm", "biomass", 10.0, 0.0, 1]], true, late, {"planted_abs_h": late - 30.0 * 24.0})
	_check("brine bed: half established (30 of 60 days) yields half",
		absf(_tank_level(gh["model"], "fd") * 10.0 - 0.0065) < 0.0012, "%.5f" % (_tank_level(gh["model"], "fd") * 10.0))
	var gs := _f053_rig("Salicornia Bed (50 m², seawater)", [["sw", "seawater", 1000.0, 1.0, 0]],
		[["fd", "food", 10.0, 0.0, 0], ["bm", "biomass", 10.0, 0.0, 1]], true, late, {"planted_abs_h": 0.0})
	_check("seawater bed: the same yield on 13.7 L/h of seawater",
		absf(_tank_level(gs["model"], "fd") * 10.0 - 0.013) < 0.001 and absf(_f053_taken(gs, "sw", 1000.0, 1.0) - 13.7) < 0.5,
		"food %.5f seawater %.3f" % [_tank_level(gs["model"], "fd") * 10.0, _f053_taken(gs, "sw", 1000.0, 1.0)])
	# Magnesia Delivery: an import with no inputs, 10 g/h into a sack.
	var gi := _f053_rig("Magnesia Delivery", [], [["sack", "magnesia", 25.0, 0.0, 0]], false)
	_check("magnesia delivery: 10 g/h into the sacks", absf(_tank_level(gi["model"], "sack") * 25.0 - 0.01) < 0.0008,
		"%.5f kg" % (_tank_level(gi["model"], "sack") * 25.0))
	# The stores hold their kind and the right size.
	var store_ok := true
	for pair in [["Struvite Store", "struvite", 100.0], ["Salt Store (crystal)", "salt", 100.0], ["Magnesia Sacks (25 kg)", "magnesia", 25.0]]:
		var sp := ComponentPresetsScript.find_preset_by_label(str(pair[0]))
		var ss: Dictionary = sp.get("specs", {})
		if sp.is_empty() or str(ss.get("resource_kind", "")) != str(pair[1]) or absf(float(ss.get("capacity_qty", 0.0)) - float(pair[2])) > 0.01:
			store_ok = false
	_check("the three stores hold struvite, salt and magnesia at 100, 100 and 25 kg", store_ok)
	# The nitrification filter: oxidises NH3 now; an old saved node keeps denitrify.
	var flt := _preset_specs("Digestate Nitrification Filter")
	_check("filter preset: air mode oxidize_nh3", str(flt.get("air", "")) == "oxidize_nh3", str(flt.get("air", "")))
	var old_node := {"type": "processor", "specs": {"name": "Digestate Nitrification Filter", "air": "denitrify"}}
	_check("an old saved filter node keeps its own denitrify air", str(MassBalance.air_for(old_node)) == "denitrify")


## A plant bed on a nutrient store, run one sunny hour: `store` is the nutrient
## tank's extra specs (track_composition, make_up), or null for no nutrient wire.
## Returns the bed's specs and the nutrient tank's level change.
func _f053_bed(store: Variant, bed_patch: Dictionary = {}) -> Dictionary:
	var model = GraphModelScript.new()
	var bed := {"name": "Bed", "area_m2": 10.0, "lue_g_per_mj": 2.0, "water_l_per_kg": 50.0,
		"nutrient_kg_per_kg": 0.02, "sunlight_factor": 1.0}
	bed.merge(bed_patch, true)
	model.add_item({"id": "bed", "type": "plant", "specs": bed})
	model.add_item({"id": "water", "type": "resource", "specs": {"name": "Water", "resource_kind": "water",
		"capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.8, "allow_negative": true}})
	model.add_item({"id": "bio", "type": "resource", "specs": {"name": "Biomass", "resource_kind": "biomass",
		"capacity_qty": 100.0, "capacity_unit": "kg", "level": 0.1, "unlimited_capacity": true}})
	model.add_connection({"id": "c_w", "polarity": "resource", "resource_type": "water",
		"source_item_id": "water", "source_handle_id": "output", "target_item_id": "bed", "target_handle_id": "water_in"})
	model.add_connection({"id": "c_b", "polarity": "resource", "resource_type": "biomass",
		"source_item_id": "bed", "source_handle_id": "biomass_out", "target_item_id": "bio", "target_handle_id": "input"})
	if store != null:
		var ns := {"name": "Nutrient solution", "resource_kind": "nutrients", "capacity_qty": 100.0,
			"capacity_unit": "kg", "level": 0.8}
		ns.merge(store as Dictionary, true)
		model.add_item({"id": "nut", "type": "resource", "specs": ns})
		model.add_connection({"id": "c_n", "polarity": "resource", "resource_type": "nutrients",
			"source_item_id": "nut", "source_handle_id": "output", "target_item_id": "bed", "target_handle_id": "nutrients_in"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.sun_ghi_override_wm2 = 800.0
	engine.soi_area_override_m2 = 1000.0
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	return {"specs": model.get_item("bed").get("specs", {}) as Dictionary,
		"taken": (0.8 - _tank_level(model, "nut")) * 100.0 if store != null else 0.0}


## F-053 slice 2: a bed on a tracked nutrient store grows by its scarcest
## element (NutrientMix, Liebig); a bed on an untracked store is exactly what it was.
func _test_f053_nutrient_bed() -> void:
	var sh := NutrientMix.default_share()
	var dem := NutrientMix.demand_of({"nutrient_kg_per_kg": 0.02})
	var unwired := _f053_bed(null)
	var untracked := _f053_bed({})
	var r_un := float((unwired["specs"] as Dictionary).get("biomass_kg_h", 0.0))
	var r_ut := float((untracked["specs"] as Dictionary).get("biomass_kg_h", 0.0))
	_check("a bed grows in the sun at all (the pin below is not 0 = 0)", r_un > 1e-4, "%.6f" % r_un)
	_check("a bed on an UNTRACKED nutrient store grows exactly as one with no nutrient wire (1e-9), as it always did",
		absf(r_ut - r_un) < 1e-9, "%.12f vs %.12f" % [r_ut, r_un])
	_check("… and writes no limiting_nutrient and no phrase on its display",
		not (untracked["specs"] as Dictionary).has("limiting_nutrient") and not str((untracked["specs"] as Dictionary).get("display_value", "")).contains("limited"))
	# An untracked store holding a P-poor make-up is still ignored (the flag is the switch).
	var ignored := _f053_bed({"make_up": {"water": 0.0, "C": 0.0, "N": float(sh["N"]), "P": float(sh["P"]) * 0.1, "K": float(sh["K"])}})
	_check("a make-up on an untracked store changes nothing (1e-9)",
		absf(float((ignored["specs"] as Dictionary).get("biomass_kg_h", 0.0)) - r_un) < 1e-9)
	# Tracked, make-up at the default ratio: factor 1, the same rate.
	var even := _f053_bed({"track_composition": true})
	_check("a tracked store at the urine ratio does not limit (rate within 1e-9, no phrase)",
		absf(float((even["specs"] as Dictionary).get("biomass_kg_h", 0.0)) - r_un) < 1e-9
		and str((even["specs"] as Dictionary).get("limiting_nutrient", "x")) == "" and not str((even["specs"] as Dictionary).get("display_value", "")).contains("limited"),
		str((even["specs"] as Dictionary).get("limiting_nutrient", "x")))
	# Tracked, P at 40 % of its share: the bed grows at the Liebig factor and says P.
	var mu := {"water": 0.0, "C": 0.0, "N": float(sh["N"]), "P": float(sh["P"]) * 0.4, "K": float(sh["K"])}
	var want := NutrientMix.factor(mu, dem)
	var by_hand := (float(sh["P"]) * 0.4 / (float(sh["N"]) + float(sh["P"]) * 0.4 + float(sh["K"]))) / float(sh["P"])
	var poor := _f053_bed({"track_composition": true, "make_up": mu})
	var ps: Dictionary = poor["specs"]
	var r_p := float(ps.get("biomass_kg_h", 0.0))
	_check("a bed on a P-poor tracked store grows at the Liebig factor (1e-9 of the untracked rate × factor)",
		absf(r_p - r_un * want) < 1e-9 and absf(want - by_hand) < 1e-12 and want < 0.5, "%.12f vs %.12f (factor %.4f)" % [r_p, r_un * want, want])
	_check("the display names the limiting element: \"P-limited\"", str(ps.get("display_value", "")).contains("P-limited")
		and str(ps.get("limiting_nutrient", "")) == "P", str(ps.get("display_value", "")))
	_check("it draws less solution too (the surplus stays in the store): the bed's nutrient draw scales with the growth",
		absf(float(ps.get("nutrient_kgph", 0.0)) - float((untracked["specs"] as Dictionary).get("nutrient_kgph", 0.0)) * want) < 1e-9,
		"%.9f vs %.9f" % [float(ps.get("nutrient_kgph", 0.0)), float((untracked["specs"] as Dictionary).get("nutrient_kgph", 0.0)) * want])
	var k_poor := _f053_bed({"track_composition": true, "make_up": {"water": 0.0, "C": 0.0, "N": float(sh["N"]), "P": float(sh["P"]), "K": float(sh["K"]) * 0.3}})
	_check("a K-poor store names K", str((k_poor["specs"] as Dictionary).get("display_value", "")).contains("K-limited"))
	# A bed with its own demand ratio is held against that ratio.
	var own := _f053_bed({"track_composition": true, "make_up": mu}, {"npk_demand": {"N": 0.004, "P": 0.012, "K": 0.004}})
	_check("a bed with its own npk_demand (P-hungry) is more limited by the same P-poor store",
		float((own["specs"] as Dictionary).get("biomass_kg_h", 1.0)) < r_p - 1e-9 and str((own["specs"] as Dictionary).get("limiting_nutrient", "")) == "P")


## ---- F-053 slice 3b: the cabin-air delegate (SealedAtmosphere) ----------------------

## A seal's graph on a real engine. `o`: volume_m3 (10), occupants (0), bed (false),
## sealed (true), enclosed (false = the same members at the root, no compound),
## delegate (true), o2_scale / co2_scale (start contents against outside air),
## seal ({} merged into the seal record, e.g. leak_frac_per_year), bed_m2 (10).
func _seal_fixture(o: Dictionary = {}) -> Dictionary:
	PopTestPrefs.reset_defaults()
	var model = GraphModelScript.new()
	var seal_raw := {"sealed": true, "volume_m3": float(o.get("volume_m3", 10.0))}
	seal_raw.merge(o.get("seal", {}) as Dictionary, true)
	var seal := CabinAir.seal_spec(seal_raw)
	var caps := CabinAir.store_caps(seal)
	var ini := CabinAir.initial_kg(seal)
	var enclosed := bool(o.get("enclosed", true))
	var sc := "s_seal" if enclosed else "root"
	if enclosed:
		var rec := seal_raw.duplicate(true)
		rec["sealed"] = bool(o.get("sealed", true))
		model.add_item({"id": "seal", "type": "compound", "child_scope_id": sc,
			"specs": {"name": "Sealed Atmosphere", "compound_kind": "", "sealed_atmosphere": rec}})
		var scale := {"oxygen": float(o.get("o2_scale", 1.0)), "carbon_dioxide": float(o.get("co2_scale", 1.0)),
			"cabin_humidity": 1.0}
		for k in caps.keys():
			model.add_item({"id": k, "type": "resource", "scope_id": sc,
				"specs": {"name": k, "resource_kind": k, "capacity_qty": caps[k], "capacity_unit": "kg",
					"level": float(ini[k]) * float(scale[k]) / float(caps[k])}})
	var occ := int(o.get("occupants", 0))
	if occ > 0:
		var hs: Dictionary = (ComponentPresetsScript.find_preset_by_label("Population").get("specs", {}) as Dictionary).duplicate(true)
		hs["occupants"] = occ
		model.add_item(_in_scope({"id": "hab", "type": "processor", "specs": hs}, sc))
	if bool(o.get("bed", false)):
		var bed_specs := {"name": "Bed",
			"area_m2": float(o.get("bed_m2", 10.0)), "lue_g_per_mj": 2.0, "water_l_per_kg": 50.0,
			"nutrient_kg_per_kg": 0.02, "sunlight_factor": 1.0}
		var bio_kind := "biomass"
		if o.has("bed_specs"):
			# A library preset's own specs (F-053 slice 4): its output tank holds what it makes.
			bed_specs = (o["bed_specs"] as Dictionary).duplicate(true)
			bed_specs["area_m2"] = float(o.get("bed_m2", bed_specs.get("area_m2", 10.0)))
			if float(bed_specs.get("food_fraction", 0.0)) > 0.0:
				bio_kind = "food"
		model.add_item(_in_scope({"id": "bed", "type": "plant", "specs": bed_specs}, sc))
		model.add_item(_in_scope({"id": "water", "type": "resource", "specs": {"name": "Water",
			"resource_kind": "water", "capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.8,
			"allow_negative": true}}, sc))
		model.add_item(_in_scope({"id": "bio", "type": "resource", "specs": {"name": "Biomass",
			"resource_kind": bio_kind, "capacity_qty": 100.0, "capacity_unit": "kg", "level": 0.1,
			"unlimited_capacity": true}}, sc))
		model.add_connection(_in_scope({"id": "c_w", "polarity": "resource", "resource_type": "water",
			"source_item_id": "water", "source_handle_id": "output", "target_item_id": "bed",
			"target_handle_id": "water_in"}, sc))
		model.add_connection(_in_scope({"id": "c_b", "polarity": "resource", "resource_type": bio_kind,
			"source_item_id": "bed", "source_handle_id": "biomass_out", "target_item_id": "bio",
			"target_handle_id": "input"}, sc))
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.sun_ghi_override_wm2 = 800.0
	engine.soi_area_override_m2 = 1000.0
	engine.power_available_override = 1   # headless: no host, so say the (zero-watt) bottle is powered
	var sa: SealedAtmosphere = SealedAtmosphere.attach_to(engine) if bool(o.get("delegate", true)) else null
	model.sim_writing = true
	engine.simulate_step_for_test(0.0, 0.0)
	return {"model": model, "engine": engine, "sa": sa, "t": 0.0, "caps": caps, "ini": ini}


func _in_scope(d: Dictionary, sc: String) -> Dictionary:
	if sc != "root":
		d["scope_id"] = sc
	return d


func _seal_run(g: Dictionary, hours: float, dt: float, each: Callable = Callable()) -> void:
	var n := int(round(hours / dt))
	for i in n:
		g["t"] = float(g["t"]) + dt
		(g["engine"] as ResourceFlowEngine).simulate_step_for_test(float(g["t"]), dt)
		if each.is_valid():
			each.call(g)


func _seal_specs(g: Dictionary) -> Dictionary:
	return (g["model"] as GraphModel).get_item("seal").get("specs", {}) as Dictionary


func _store_kg(g: Dictionary, kind: String) -> float:
	var sp: Dictionary = (g["model"] as GraphModel).get_item(kind).get("specs", {}) as Dictionary
	return float(sp.get("level", 0.0)) * float(sp.get("capacity_qty", 0.0))


## a and b hold the same numbers, ignoring the seal's own seal_* telemetry.
func _specs_same(a: Dictionary, b: Dictionary, tol: float = 1.0e-9) -> bool:
	for src in [a, b]:
		for k in (src as Dictionary).keys():
			if str(k).begins_with("seal_"):
				continue
			if not a.has(k) or not b.has(k):
				return false
			var x: Variant = a[k]
			var y: Variant = b[k]
			if (x is float or x is int) and (y is float or y is int):
				if absf(float(x) - float(y)) > tol:
					return false
			elif x != y:
				return false
	return true


func _test_f053_sealed_atmosphere() -> void:
	# 1. One person, no plants: the air is used at the Population's own rates.
	var g := _seal_fixture({"occupants": 1})
	var sa := g["sa"] as SealedAtmosphere
	var o2_0 := _store_kg(g, "oxygen")
	var co2_0 := _store_kg(g, "carbon_dioxide")
	_seal_run(g, 6.0, 0.25)
	var o2_1 := _store_kg(g, "oxygen")
	var co2_1 := _store_kg(g, "carbon_dioxide")
	var sp := _seal_specs(g)
	_check("a sealed person: O2 falls and CO2 rises", o2_1 < o2_0 and co2_1 > co2_0,
		"o2 %.4f -> %.4f, co2 %.4f -> %.4f" % [o2_0, o2_1, co2_0, co2_1])
	_check("the O2 use is the Population's 0.611686 kg/person-day (3b scraps make-up)",
		absf(float(sp["seal_o2_use_kgph"]) * 24.0 - 0.611686) < 2.0e-3, str(float(sp["seal_o2_use_kgph"]) * 24.0))
	_check("the CO2 made is the Population's 0.741170 kg/person-day",
		absf(float(sp["seal_co2_prod_kgph"]) * 24.0 - 0.741170) < 2.0e-3, str(float(sp["seal_co2_prod_kgph"]) * 24.0))
	_check("six hours of CO2 in the store is the rate x 6 h (leak aside)",
		absf((co2_1 - co2_0) - float(sp["seal_co2_prod_kgph"]) * 6.0) < 0.02 * float(sp["seal_co2_prod_kgph"]) * 6.0 + 1.0e-4,
		"%.5f vs %.5f" % [co2_1 - co2_0, float(sp["seal_co2_prod_kgph"]) * 6.0])
	_check("the seal wrote its telemetry (O2 %, CO2 ppm, RH, display)", float(sp["seal_o2_pct"]) < 20.946
		and float(sp["seal_co2_ppm"]) > 420.0 and float(sp["seal_rh"]) > 0.0
		and str(sp["display_value"]).contains("ppm CO2"), str(sp.get("display_value", "")))
	_check("the index was built once, not every step (the one-flag-check path)",
		int(sa.stats["rebuilds"]) <= 2, str(sa.stats))

	# 2. The trip at 19.5 % and the clear at 19.7 %, then bottled oxygen as an import.
	var h := _seal_fixture({"occupants": 1})
	var st := {"trip": -1.0, "clear": -1.0, "latched": false, "bad": 0, "prev": false, "hab_flag": true}
	var watch := func(gg: Dictionary) -> void:
		var s := _seal_specs(gg)
		var pct := float(s.get("seal_o2_pct", 99.0))
		var on := bool(s.get("seal_hypoxic", false))
		var hab_on := bool(((gg["model"] as GraphModel).get_item("hab")["specs"] as Dictionary).get("seal_hypoxic", false))
		if hab_on != on:
			st["hab_flag"] = false
		if pct < 19.498 and not on:
			st["bad"] += 1
		elif pct > 19.702 and on:
			st["bad"] += 1
		elif pct >= 19.502 and pct <= 19.698 and on != bool(st["prev"]):
			st["bad"] += 1
		if on and pct >= 19.502 and pct <= 19.698:
			st["latched"] = true
		if on and not bool(st["prev"]) and float(st["trip"]) < 0.0:
			st["trip"] = float(gg["t"])
		if not on and bool(st["prev"]):
			st["clear"] = float(gg["t"])
		st["prev"] = on
	_seal_run(h, 9.0, 0.05, watch)
	_check("seal_hypoxic trips at 19.5 % (a person in 10 m3 at about 7.5 h)",
		float(st["trip"]) > 7.0 and float(st["trip"]) < 8.3, str(st["trip"]))
	_check("it sits on the member habitat too", bool(st["hab_flag"]))
	var bm := (h["model"] as GraphModel)
	var bs := _preset_specs("Bottled Oxygen Delivery")
	(bs["outputs"] as Array)[0]["rate"] = 0.04
	bs["current_state"] = "on"
	bm.add_item({"id": "bottle", "type": "processor", "scope_id": "s_seal", "specs": bs})
	bm.add_connection({"id": "c_bottle", "polarity": "resource", "resource_type": "oxygen", "scope_id": "s_seal",
		"source_item_id": "bottle", "source_handle_id": "res_out_0", "target_item_id": "oxygen",
		"target_handle_id": "input"})
	_seal_run(h, 6.0, 0.05, watch)
	_check("it holds between 19.5 and 19.7 (hysteresis), then clears at 19.7 %",
		bool(st["latched"]) and float(st["clear"]) > float(st["trip"]), "latched %s clear %s" % [st["latched"], st["clear"]])
	_check("the flag never disagreed with the O2 reading", int(st["bad"]) == 0, str(st["bad"]))
	var hsp := _seal_specs(h)
	_check("bottled oxygen reaches the seal as an import (0.04 kg/h)",
		absf(float(hsp.get("seal_o2_import_kgph", 0.0)) - 0.04) < 1.0e-6, str(hsp.get("seal_o2_import_kgph")))
	var cm: Dictionary = ClosureMetrics.compute(bm, h["engine"], null, float(h["t"]))
	var atm: Dictionary = (cm["channels"] as Dictionary).get("atmosphere", {})
	_check("... and ClosureMetrics counts it as an atmosphere import", float(atm.get("supply_import", 0.0)) > 0.0,
		str(atm))

	# 3. A bed: O2 offsets the person's use, CO2 drawdown slows the bed, CO2 does not hit zero.
	var base := _seal_fixture({"occupants": 1, "volume_m3": 100.0})
	_seal_run(base, 48.0, 0.25)
	var plant := _seal_fixture({"occupants": 1, "bed": true, "volume_m3": 100.0})
	var rates: Array = []
	var f_first := [-1.0]
	var track := func(gg: Dictionary) -> void:
		var r := float(((gg["model"] as GraphModel).get_item("bed")["specs"] as Dictionary).get("biomass_kg_h", 0.0))
		rates.append(r)
	_seal_run(plant, 48.0, 0.25, track)
	var free := _seal_fixture({"enclosed": false, "bed": true, "volume_m3": 100.0, "delegate": false})
	_seal_run(free, 1.0, 0.25)
	var r_free := float(((free["model"] as GraphModel).get_item("bed")["specs"] as Dictionary).get("biomass_kg_h", 0.0))
	var psp := _seal_specs(plant)
	_check("a bed offsets the person's O2 (more O2 left than with no bed)",
		_store_kg(plant, "oxygen") > _store_kg(base, "oxygen"), "%.3f vs %.3f" % [_store_kg(plant, "oxygen"), _store_kg(base, "oxygen")])
	_check("a bed takes CO2 down (less than with no bed)",
		_store_kg(plant, "carbon_dioxide") < _store_kg(base, "carbon_dioxide"))
	_check("the bed grows at the unsealed rate while the air is at 420 ppm (first step, 1e-6)",
		absf(float(rates[0]) - r_free) < 1.0e-6 * maxf(r_free, 1.0), "%.8f vs %.8f" % [float(rates[0]), r_free])
	_check("... and slower once the CO2 is drawn down (the modifier)",
		float(rates[rates.size() - 1]) < float(rates[0]) * 0.95, "%.6f -> %.6f" % [float(rates[0]), float(rates[rates.size() - 1])])
	_check("CO2 does not run to zero: above the compensation point",
		float(psp["seal_co2_ppm"]) > CabinAir.CO2_COMPENSATION_PPM * 0.9 and _store_kg(plant, "carbon_dioxide") > 0.0,
		str(psp["seal_co2_ppm"]))
	_check("the growth factor is published on the seal", float(psp["seal_growth_factor"]) < 0.99
		and float(psp["seal_growth_factor"]) >= 0.0, str(psp["seal_growth_factor"]))

	# 4. sealed:false = untouched stores, rates identical (1e-9) to a graph with no seal at all.
	var off := _seal_fixture({"occupants": 1, "bed": true, "sealed": false})
	var none := _seal_fixture({"occupants": 1, "bed": true, "enclosed": false, "delegate": false})
	var ini := off["ini"] as Dictionary
	_seal_run(off, 12.0, 0.25)
	_seal_run(none, 12.0, 0.25)
	var untouched := true
	for k in ["oxygen", "carbon_dioxide", "cabin_humidity"]:
		if absf(_store_kg(off, k) - float(ini[k])) > 1.0e-12:
			untouched = false
	_check("sealed:false leaves the three stores untouched", untouched)
	_check("... and the bed's numbers equal a graph with no seal (1e-9)",
		_specs_same((off["model"] as GraphModel).get_item("bed")["specs"], (none["model"] as GraphModel).get_item("bed")["specs"]))
	_check("... and the habitat's",
		_specs_same((off["model"] as GraphModel).get_item("hab")["specs"], (none["model"] as GraphModel).get_item("hab")["specs"]))
	_check("... and the tanks'",
		absf(_tank_level(off["model"], "water") - _tank_level(none["model"], "water")) < 1.0e-9
		and absf(_tank_level(off["model"], "bio") - _tank_level(none["model"], "bio")) < 1.0e-9)
	_check("a graph with no active seal never built an index past the first look",
		int((off["sa"] as SealedAtmosphere).stats["rebuilds"]) <= 2 and not (off["sa"] as SealedAtmosphere).has_seals())

	# 5. Scrub back: the stores read their earlier timeline levels.
	var sg := _seal_fixture({"occupants": 1, "bed": true, "volume_m3": 100.0})
	var snap := {}
	var take := func(gg: Dictionary) -> void:
		if absf(float(gg["t"]) - 6.0) < 1.0e-9:
			for k in ["oxygen", "carbon_dioxide", "cabin_humidity"]:
				snap[k] = _store_kg(gg, k)
	var start := {}
	for k in ["oxygen", "carbon_dioxide", "cabin_humidity"]:
		start[k] = _store_kg(sg, k)
	_seal_run(sg, 12.0, 0.25, take)
	# The engine writes a store's level to its specs only when it moved by 0.0005
	# of capacity (_apply_tank_sample's EPS), so the 6 h reading is the TIMELINE's:
	# each store's timeline holds the 6 h level the step wrote then, to that EPS.
	var back6 := true
	var distinct := false
	for k in snap.keys():
		var cap_k := float((sg["caps"] as Dictionary)[k])
		var tl6: ResourceTimeline = (sg["engine"] as ResourceFlowEngine).get_timeline(k)
		if absf(tl6.level_at(6.0) - float(snap[k]) / cap_k) > 1.0e-3:
			back6 = false
		if absf(tl6.level_at(6.0) - tl6.level_at(12.0)) > 1.0e-4 or absf(tl6.level_at(6.0) - float(start[k]) / cap_k) > 1.0e-4:
			distinct = true
	(sg["engine"] as ResourceFlowEngine)._read_all_tanks_at(6.0)
	var o2_cap := float((sg["caps"] as Dictionary)["oxygen"])
	var moved := distinct and absf(_store_kg(sg, "oxygen") - float(snap["oxygen"])) < 1.0e-3 * o2_cap
	(sg["engine"] as ResourceFlowEngine)._read_all_tanks_at(0.0)
	var back0 := true
	for k in start.keys():
		if absf(_store_kg(sg, k) - float(start[k])) > 1.0e-6 * float((sg["caps"] as Dictionary)[k]):
			back0 = false
	_check("scrub back to 6 h: the three stores read their 6 h timeline levels", moved and back6)
	_check("scrub back to 0 h: the three stores read their start", back0)

	# 6. The leak pulls O2 toward the outside air.
	var lk := _seal_fixture({"o2_scale": 0.8, "seal": {"leak_frac_per_year": 100.0}})
	var out_o2 := float((lk["ini"] as Dictionary)["oxygen"])
	var lo0 := _store_kg(lk, "oxygen")
	_seal_run(lk, 24.0, 0.25)
	var lo1 := _store_kg(lk, "oxygen")
	var lsp := _seal_specs(lk)
	_check("the leak pulls O2 up toward 20.946 % (and not past it)", lo1 > lo0 and lo1 < out_o2,
		"%.4f -> %.4f (outside %.4f)" % [lo0, lo1, out_o2])
	_check("... at the leak rate CabinAir gives", absf((lo1 - lo0) / 24.0 + float(lsp["seal_leak_o2_kgph"])) < 0.15 * absf(float(lsp["seal_leak_o2_kgph"])),
		"%.5f vs %.5f" % [(lo1 - lo0) / 24.0, float(lsp["seal_leak_o2_kgph"])])

	# 7. A pop-driven habitat costs by the member, not by the headcount.
	var one := _seal_fixture({"occupants": 1})
	var many := _seal_fixture({"occupants": 500})
	var us_one := _seal_step_us(one)
	var us_many := _seal_step_us(many)
	var sp_many := _seal_specs(many)
	_check("500 people are 500x the gas of one, from one cached unit",
		absf(float(sp_many["seal_o2_use_kgph"]) / maxf(float(_seal_specs(one)["seal_o2_use_kgph"]), 1.0e-12) - 500.0) < 0.5)
	_check("... for one unit solve each", int((one["sa"] as SealedAtmosphere).stats["unit_solves"])
		== int((many["sa"] as SealedAtmosphere).stats["unit_solves"]))
	_check("... at about the same cost per step (x%.2f)" % (us_many / maxf(us_one, 1.0e-6)), us_many < us_one * 3.0 + 5.0,
		"%.1f vs %.1f us" % [us_many, us_one])
	var crowd := _seal_fixture({"occupants": 1, "bed": true})
	var cm_model := crowd["model"] as GraphModel
	for i in 29:
		cm_model.add_item({"id": "bed_%d" % i, "type": "plant", "scope_id": "s_seal",
			"specs": {"name": "Bed", "area_m2": 4.0, "biomass_kg_h": 0.01, "lue_g_per_mj": 2.0}})
	var us_30 := _seal_step_us(crowd)
	print("    seal delegate: 1 person %.1f us/step, 500 people %.1f us/step, 31 members %.1f us/step (target 200 us)" % [us_one, us_many, us_30])
	_check("a 31-member seal's delegate step is inside the 0.2 ms target (or timed: %.1f us)" % us_30, us_30 < 200.0)

	# 8. A fast-forward tick (0.5 h): the CO2 growth factor settles, it does not ring.
	var ff := _seal_fixture({"occupants": 1, "bed": true, "volume_m3": 100.0})
	var fs: Array = []
	var fcap := func(gg: Dictionary) -> void:
		fs.append((gg["sa"] as SealedAtmosphere).growth_factor_of("seal"))
	_seal_run(ff, 120.0, ResourceFlowEngine.TICK_INTERVAL_HIGH_SPEED, fcap)
	var reversals := 0
	var worst := 0.0
	var last_d := 0.0
	for i in range(fs.size() - 60, fs.size()):
		var d := float(fs[i]) - float(fs[i - 1])
		worst = maxf(worst, absf(d))
		if absf(d) > 1.0e-4 and absf(last_d) > 1.0e-4 and (d > 0.0) != (last_d > 0.0):
			reversals += 1
		if absf(d) > 1.0e-4:
			last_d = d
	_check("the factor moves at most the slew per step", worst <= SealedAtmosphere.GROWTH_SLEW_PER_STEP + 1.0e-9, str(worst))
	_check("the last 60 high-speed steps do not oscillate (reversals %d)" % reversals, reversals <= 2,
		"f %.4f .. %.4f" % [float(fs[fs.size() - 60]), float(fs[fs.size() - 1])])


## ---- F-053 slice 4: sunlit algae panels, clover and Azolla beds ---------------------

## The fixture site (a made-up coordinate, never a real property).
const F4_LAT := 48.4321
const F4_LON := -122.1234
## Chisti 2007 (Biotechnol. Adv. 25:294): 1.83 kg CO2 fixed per kg of algal dry matter,
## so 1.83 x 32/44 = 1.331 kg O2 given off.
const F4_O2_PER_KG_DM := 1.83 * 32.0 / 44.0

var _f4_ghi_cache: Dictionary = {}


## Mean clear-sky GHI at the fixture site over a year (12 mid-month days, quarter-hour
## samples), plain and weighted by the engine's own month curve (PlantGrowth.season_factor),
## which is what a bed without protected_season really grows with. The engine's own
## SolarIrradiance, no weather: nothing here is invented.
func _f4_site_mean_ghi() -> Dictionary:
	var plain := 0.0
	var seasonal := 0.0
	for m in range(1, 13):
		var s := 0.0
		for q in 96:
			s += SolarIrradiance.ghi_wm2_at_calendar(F4_LAT, F4_LON, m, 15, (float(q) + 0.5) * 0.25, {}, 2026)
		plain += s / 96.0
		seasonal += s / 96.0 * PlantGrowth.season_factor(m)
	return {"plain": plain / 12.0, "seasonal": seasonal / 12.0}


## The clear-sky GHI the engine would see at sim hour t of June 2026 (day 1 at t = 0), cached.
func _f4_ghi_at(t_mid: float) -> float:
	var key := int(floor(t_mid / 0.25))
	if not _f4_ghi_cache.has(key):
		var day := 1 + int(floor(t_mid / 24.0))
		var hod := fposmod(float(key) * 0.25 + 0.125, 24.0)
		_f4_ghi_cache[key] = SolarIrradiance.ghi_wm2_at_calendar(F4_LAT, F4_LON, 6, day, hod, {}, 2026)
	return float(_f4_ghi_cache[key])


## `_seal_run` with the fixture site's June sun fed to the engine each step.
func _f4_run(g: Dictionary, hours: float, dt: float, each: Callable = Callable()) -> void:
	var n := int(round(hours / dt))
	for i in n:
		g["t"] = float(g["t"]) + dt
		var eng := g["engine"] as ResourceFlowEngine
		eng.sun_ghi_override_wm2 = _f4_ghi_at(float(g["t"]) - dt * 0.5)
		eng.simulate_step_for_test(float(g["t"]), dt)
		if each.is_valid():
			each.call(g)


## kg of O2 one kg of what the bed GROWS gives off, from the balance (CabinAir's unit gases).
## biomass_kg_h is the food rate for a food crop, so the unit is per kg of food out.
func _f4_o2_per_kg_grown(specs: Dictionary) -> float:
	var u := CabinAir.unit_gases({"type": "plant", "specs": specs}, {})
	var ff := float(specs.get("food_fraction", 0.0))
	return float((u["gases"] as Dictionary)["oxygen"]) * (ff if ff > 0.0 else 1.0)


## Kg of dry matter in what plant_io says one unit of the crop is (water of each kind off).
func _f4_dry_matter_per_unit(specs: Dictionary) -> float:
	var dm := 0.0
	for o in (MassBalance.plant_io(specs)[1] as Array):
		var od: Dictionary = o
		dm += float(od["rate"]) * (1.0 - float(MakeUp.of_kind(str(od["kind"]))["water"]))
	return dm


## m² of panel one person's oxygen needs at a mean GHI: O2 use / (O2 per kg grown x kg grown per m² per day).
func _f4_m2_per_person(specs: Dictionary, o2_kg_day: float, mean_ghi: float) -> float:
	var par := SolarIrradiance.par_wm2_from_ghi(mean_ghi)
	var grown_kg_m2_day := par * 86400.0 / 1.0e6 * float(specs["lue_g_per_mj"]) / 1000.0 * float(specs["sunlight_factor"])
	return o2_kg_day / (_f4_o2_per_kg_grown(specs) * grown_kg_m2_day)


## a and b hold the same numbers (recursive, floats to tol).
func _f4_same(a: Variant, b: Variant, tol: float = 1.0e-9) -> bool:
	if a is Dictionary and b is Dictionary:
		var da := a as Dictionary
		var db := b as Dictionary
		if da.size() != db.size():
			return false
		for k in da.keys():
			if not db.has(k) or not _f4_same(da[k], db[k], tol):
				return false
		return true
	if (a is float or a is int) and (b is float or b is int):
		return absf(float(a) - float(b)) <= tol * maxf(1.0, absf(float(a)))
	return a == b


func _test_f053_sunlit_beds() -> void:
	var chl: Dictionary = (ComponentPresetsScript.find_preset_by_label("Chlorella Photobioreactor Panel (10 m²)").get("specs", {}) as Dictionary).duplicate(true)
	var spi: Dictionary = (ComponentPresetsScript.find_preset_by_label("Spirulina Raceway Panel (10 m²)").get("specs", {}) as Dictionary).duplicate(true)
	var clo: Dictionary = (ComponentPresetsScript.find_preset_by_label("Clover Ley (50 m²)").get("specs", {}) as Dictionary).duplicate(true)
	var azo: Dictionary = (ComponentPresetsScript.find_preset_by_label("Azolla Pond (10 m²)").get("specs", {}) as Dictionary).duplicate(true)
	var gar: Dictionary = (ComponentPresetsScript.find_preset_by_label("Garden Plot (50 m²)").get("specs", {}) as Dictionary).duplicate(true)
	_check("the four slice-4 presets and the Garden Plot exist as plants",
		not chl.is_empty() and not spi.is_empty() and not clo.is_empty() and not azo.is_empty() and not gar.is_empty())
	if chl.is_empty() or spi.is_empty() or clo.is_empty() or azo.is_empty() or gar.is_empty():
		return
	_check("clover copies the Garden Plot's LUE, water, nutrient rate and light, with food_fraction 0 and n_fixed_share 0.75",
		clo["lue_g_per_mj"] == gar["lue_g_per_mj"] and clo["water_l_per_kg"] == gar["water_l_per_kg"]
		and clo["nutrient_kg_per_kg"] == gar["nutrient_kg_per_kg"] and clo["sunlight_factor"] == gar["sunlight_factor"]
		and clo["area_m2"] == gar["area_m2"] and float(clo["food_fraction"]) == 0.0 and absf(float(clo["n_fixed_share"]) - 0.75) < 1e-12)
	_check("Azolla fixes 0.9 of its N and is water-heavy (20x the Garden Plot's litres per kg)",
		absf(float(azo["n_fixed_share"]) - 0.9) < 1e-12 and float(azo["water_l_per_kg"]) >= 20.0 * float(gar["water_l_per_kg"]))
	# The LUE sits in Tredici's band (2010, Biofuels 1(1):143): 1.5-3 % of TOTAL sunlight,
	# at ~21 MJ per kg of dry matter; PAR is 0.45 of the total.
	var in_band := true
	for sp in [chl, spi]:
		var share_total := float((sp as Dictionary)["lue_g_per_mj"]) * 0.021 * SolarIrradiance.PAR_FRACTION
		if share_total < 0.015 or share_total > 0.03:
			in_band = false
	_check("both panels' LUE converts 1.5-3 %% of total sunlight (Tredici 2010): %.2f %% and %.2f %%" % [
		float(chl["lue_g_per_mj"]) * 2.1 * SolarIrradiance.PAR_FRACTION, float(spi["lue_g_per_mj"]) * 2.1 * SolarIrradiance.PAR_FRACTION], in_band)
	_check("each panel's npk_demand adds up to its nutrient_kg_per_kg and is N-heavy",
		absf(float((chl["npk_demand"] as Dictionary)["N"]) + float((chl["npk_demand"] as Dictionary)["P"]) + float((chl["npk_demand"] as Dictionary)["K"]) - float(chl["nutrient_kg_per_kg"])) < 1e-9
		and absf(float((spi["npk_demand"] as Dictionary)["N"]) + float((spi["npk_demand"] as Dictionary)["P"]) + float((spi["npk_demand"] as Dictionary)["K"]) - float(spi["nutrient_kg_per_kg"])) < 1e-9
		and float((chl["npk_demand"] as Dictionary)["N"]) > 0.5 * float(chl["nutrient_kg_per_kg"])
		and float((spi["npk_demand"] as Dictionary)["N"]) > 0.5 * float(spi["nutrient_kg_per_kg"]))
	_check("the algae's daily note carries the BIOS-3 diet warning", str(chl["daily_note"]).contains("BIOS-3") and str(spi["daily_note"]).contains("BIOS-3"))

	# Honesty pin 1: O2 per kg of algal dry matter against Chisti 2007 (1.83 kg CO2 -> 1.331 kg O2).
	var ok_o2 := true
	var o2_txt := ""
	for sp2 in [chl, spi]:
		var u := CabinAir.unit_gases({"type": "plant", "specs": sp2}, {})
		var per_dm := float((u["gases"] as Dictionary)["oxygen"]) / _f4_dry_matter_per_unit(sp2)
		o2_txt += "%.3f " % per_dm
		if absf(per_dm / F4_O2_PER_KG_DM - 1.0) > 0.15:
			ok_o2 = false
	_check("O2 per kg of algal dry matter is within 15 %% of Chisti's 1.83 x 32/44 = %.3f kg (derived: %s)" % [F4_O2_PER_KG_DM, o2_txt], ok_o2)

	# Honesty pin 2: m² of sunlit panel per person against the Population's own O2 use.
	var pop := (ComponentPresetsScript.find_preset_by_label("Population").get("specs", {}) as Dictionary).duplicate(true)
	var pu := CabinAir.unit_gases({"type": "processor", "specs": pop}, {})
	var o2_day := -float((pu["gases"] as Dictionary)["oxygen"]) * 24.0
	var ghi := _f4_site_mean_ghi()
	var area_c := _f4_m2_per_person(chl, o2_day, float(ghi["seasonal"]))
	var area_c_plain := _f4_m2_per_person(chl, o2_day, float(ghi["plain"]))
	var area_s := _f4_m2_per_person(spi, o2_day, float(ghi["seasonal"]))
	var area_c_nasa := _f4_m2_per_person(chl, 0.82, float(ghi["seasonal"]))
	print("    sunlit panel per person at (%.4f, %.4f): mean GHI %.1f W/m2 plain, %.1f with the month curve (PAR %.1f W/m2)" % [
		F4_LAT, F4_LON, float(ghi["plain"]), float(ghi["seasonal"]), SolarIrradiance.par_wm2_from_ghi(float(ghi["seasonal"]))])
	print("    Chlorella %.1f m2 per person at %.3f kg O2/day (%.1f with no month curve, %.1f at NASA's 0.82 kg/day); Spirulina %.1f m2" % [
		area_c, o2_day, area_c_plain, area_c_nasa, area_s])
	_check("the Population breathes 0.612 kg O2 per person-day (the 3b figure the pin is against)", absf(o2_day - 0.611686) < 2.0e-3, str(o2_day))
	_check("a sunlit panel needs at least 20 m2 per person, not BIOS-3's 8 m2 under xenon lamps (Gitelson 2003): %.1f / %.1f m2" % [area_c, area_s],
		area_c >= 20.0 and area_s >= 20.0 and area_c_plain >= 20.0 and area_c_nasa >= area_c)
	_check("the measured chlorella area is pinned (45.8 m2 per person, 1 m2)", absf(area_c - 45.8) < 1.0, "%.2f" % area_c)

	# Honesty pin 3: Azolla's design target, 1.1 kg N per hectare per day (Wagner 1997), in dry matter.
	var par_az := SolarIrradiance.par_wm2_from_ghi(float(ghi["seasonal"]))
	var az_grown_g := par_az * 86.4 / 1000.0 * float(azo["lue_g_per_mj"]) * 1.0   # g of the biomass kind per m2 per day
	var az_dm_g := az_grown_g * (1.0 - float(MakeUp.of_kind("biomass")["water"]))
	var az_n_kg_ha := az_dm_g * 0.037 * 10.0
	print("    Azolla: %.2f g of biomass (%.2f g dry) per m2 per day, %.2f kg N per ha per day at 3.7 %% N" % [az_grown_g, az_dm_g, az_n_kg_ha])
	_check("Azolla fixes about 1.1 kg N per ha per day at the mean PAR (0.8-1.4)", az_n_kg_ha >= 0.8 and az_n_kg_ha <= 1.4, "%.3f" % az_n_kg_ha)

	# A sealed person + the panel, 30 sim-days at the fixture site's June sun, in 1000 m3
	# of cabin (CabinAir's default volume). The panel is the annual-mean area, so June runs
	# it with more light than that mean and the CO2 growth modifier is what limits it.
	var n_m2 := ceilf(area_c)
	var seal_o := {"occupants": 1, "bed": true, "volume_m3": 1000.0, "bed_specs": chl, "bed_m2": n_m2}
	var panel := _seal_fixture(seal_o)
	var o2_start := float(_seal_specs(panel).get("seal_o2_pct", 20.946))
	var st := {"min_o2": 99.0, "max_o2": 0.0, "max_co2": 0.0, "min_co2": 1.0e9, "hypoxic": false, "min_f": 9.0,
		"first_week_peak": 0.0, "last_week_peak": 0.0, "ever_grew": false}
	var watch := func(gg: Dictionary) -> void:
		var s := _seal_specs(gg)
		var ppm := float(s.get("seal_co2_ppm", 0.0))
		st["min_o2"] = minf(float(st["min_o2"]), float(s.get("seal_o2_pct", 99.0)))
		st["max_o2"] = maxf(float(st["max_o2"]), float(s.get("seal_o2_pct", 0.0)))
		st["max_co2"] = maxf(float(st["max_co2"]), ppm)
		st["min_co2"] = minf(float(st["min_co2"]), ppm)
		st["min_f"] = minf(float(st["min_f"]), float(s.get("seal_growth_factor", 9.0)))
		if float(gg["t"]) <= 7.0 * 24.0:
			st["first_week_peak"] = maxf(float(st["first_week_peak"]), ppm)
		if float(gg["t"]) > 23.0 * 24.0:
			st["last_week_peak"] = maxf(float(st["last_week_peak"]), ppm)
		if float(((gg["model"] as GraphModel).get_item("bed")["specs"] as Dictionary).get("biomass_kg_h", 0.0)) > 0.0:
			st["ever_grew"] = true
		if bool(s.get("seal_hypoxic", false)):
			st["hypoxic"] = true
	_f4_run(panel, 30.0 * 24.0, 0.25, watch)
	var psp := _seal_specs(panel)
	print("    sealed person + %.0f m2 chlorella in 1000 m3, 30 days: O2 %.3f %% start, min %.3f, max %.3f, final %.3f; CO2 min %.0f, max %.0f, final %.0f ppm (first week peak %.0f, last week peak %.0f); growth factor min %.3f" % [
		n_m2, o2_start, float(st["min_o2"]), float(st["max_o2"]), float(psp["seal_o2_pct"]), float(st["min_co2"]),
		float(st["max_co2"]), float(psp["seal_co2_ppm"]), float(st["first_week_peak"]), float(st["last_week_peak"]), float(st["min_f"])])
	_check("one person + %.0f m2 of chlorella panel holds O2 at or above the 19.5 %% floor for 30 days (min %.2f %%)" % [n_m2, float(st["min_o2"])],
		bool(st["ever_grew"]) and float(st["min_o2"]) >= CabinAir.O2_FLOOR_PCT and not bool(st["hypoxic"]))
	_check("... CO2 does not run away upward (max %.0f ppm, last week's peak %.0f vs first week's %.0f; ambient 420)" % [
		float(st["max_co2"]), float(st["last_week_peak"]), float(st["first_week_peak"])],
		float(st["max_co2"]) < 1000.0 and float(st["last_week_peak"]) <= float(st["first_week_peak"]) + 50.0)
	# The cabin's own 420 ppm of CO2 is worth +0.045 points of O2 if fixed whole (0.77 kg
	# CO2 x 0.78 kg O2 per kg CO2 of 278 kg O2 x 20.946 %); anything above that is O2 from nowhere.
	_check("... the panel makes no oxygen out of nothing: CO2 never emptied (min %.0f ppm) and O2 never passed its start by more than the cabin's own CO2 is worth (max %.3f %% vs %.3f %%)" % [
		float(st["min_co2"]), float(st["max_o2"]), o2_start],
		float(st["min_co2"]) > CabinAir.CO2_COMPENSATION_PPM * 0.5 and float(st["max_o2"]) <= o2_start + 0.06)
	var bare := _seal_fixture({"occupants": 1, "volume_m3": 100.0})
	var bare_st := {"hypoxic": false}
	var bare_watch := func(gg: Dictionary) -> void:
		if bool(_seal_specs(gg).get("seal_hypoxic", false)):
			bare_st["hypoxic"] = true
	_f4_run(bare, 30.0 * 24.0, 0.25, bare_watch)
	_check("the same seal with no panel goes hypoxic inside the 30 days (the panel is what holds it)", bool(bare_st["hypoxic"]),
		"o2 %.2f %%" % float(_seal_specs(bare)["seal_o2_pct"]))

	# Unsealed: the panel changes no closure channel against a graph with no seal at all.
	var open_o := {"occupants": 1, "bed": true, "bed_specs": chl, "bed_m2": n_m2}
	var off := _seal_fixture(_f4_merge(open_o, {"sealed": false}))
	var none := _seal_fixture(_f4_merge(open_o, {"enclosed": false, "delegate": false}))
	var grew := {"off": 0.0, "none": 0.0}
	var grow_off := func(gg: Dictionary) -> void:
		grew["off"] = maxf(float(grew["off"]), float(((gg["model"] as GraphModel).get_item("bed")["specs"] as Dictionary).get("biomass_kg_h", 0.0)))
	var grow_none := func(gg: Dictionary) -> void:
		grew["none"] = maxf(float(grew["none"]), float(((gg["model"] as GraphModel).get_item("bed")["specs"] as Dictionary).get("biomass_kg_h", 0.0)))
	_f4_run(off, 48.0, 0.25, grow_off)
	_f4_run(none, 48.0, 0.25, grow_none)
	var cm_off: Dictionary = ClosureMetrics.compute(off["model"], off["engine"], null, float(off["t"]))
	var cm_none: Dictionary = ClosureMetrics.compute(none["model"], none["engine"], null, float(none["t"]))
	_check("the unsealed panel grows (the comparison is not 0 = 0): %.4f kg/h at its best" % float(grew["off"]),
		float(grew["off"]) > 1.0e-3 and absf(float(grew["off"]) - float(grew["none"])) < 1.0e-9)
	_check("the same panel unsealed: every closure channel equals a graph with no seal (1e-9), and no atmosphere channel",
		_f4_same(cm_off["channels"], cm_none["channels"]) and not (cm_off["channels"] as Dictionary).has("atmosphere")
		and absf(float(cm_off["score"]) - float(cm_none["score"])) < 1.0e-9)
	_check("... and the panel's own numbers equal (1e-9)",
		_specs_same((off["model"] as GraphModel).get_item("bed")["specs"], (none["model"] as GraphModel).get_item("bed")["specs"]))

	# Clover vs a Garden Plot of equal growth, one sunny hour on an untracked bag.
	var g_clo := _f053_bed({}, clo)
	var g_gar := _f053_bed({}, gar)
	var cs: Dictionary = g_clo["specs"]
	var gs2: Dictionary = g_gar["specs"]
	var r_clo := float(cs.get("biomass_kg_h", 0.0))
	var r_gar := float(gs2.get("biomass_kg_h", 0.0))
	_check("clover and the Garden Plot grow equally (same area, LUE, light): %.6f kg/h" % r_gar,
		r_gar > 1.0e-4 and absf(r_clo - r_gar) < 1.0e-12)
	_check("the bag withdrawal is the same for both, to the last digit (nutrient_kgph, kg/h): the bed draws well-mixed solution",
		float(cs.get("nutrient_kgph", -1.0)) == float(gs2.get("nutrient_kgph", -2.0)) and float(cs.get("nutrient_kgph", 0.0)) > 0.0
		and absf(float(gs2.get("nutrient_kgph", 0.0)) - 0.02 * r_gar) < 1.0e-15)
	var n_clo := _f4_balance_n_kgph(clo, r_clo)
	var n_gar := _f4_balance_n_kgph(gar, r_gar)
	_check("the N the BALANCE attributes to the nutrient input (plant_io rate x make-up N x growth) is a quarter for clover: %.6f vs %.6f kg N/h" % [n_clo, n_gar],
		n_gar > 0.0 and n_clo < n_gar * 0.3 and n_clo > n_gar * 0.2)
	var air_clo := (CabinAir.unit_gases({"type": "plant", "specs": clo}, {})["air"] as Dictionary)
	var air_gar := (CabinAir.unit_gases({"type": "plant", "specs": gar}, {})["air"] as Dictionary)
	_check("... and the rest arrives as N2 from the air (taken in, so negative) where the Garden Plot gives N2 off",
		float(air_clo.get("N2", 0.0)) < 0.0 and float(air_gar.get("N2", 0.0)) > 0.0, "%s vs %s" % [air_clo.get("N2"), air_gar.get("N2")])


## kg of N per hour the balance attributes to the nutrient input of a bed growing `rate` kg/h.
func _f4_balance_n_kgph(specs: Dictionary, rate: float) -> float:
	var nut: Dictionary = (MassBalance.plant_io(specs)[0] as Array)[1]
	var emb := MakeUp.embodied("nutrients", float(nut["rate"]), nut.get("make_up", {}) as Dictionary)
	return float((emb["elements"] as Dictionary).get("N", 0.0)) * rate


func _f4_merge(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := a.duplicate(true)
	out.merge(b, true)
	return out


## Microseconds per delegate step with nothing else running (the post-node pass
## alone: a fresh net_rates and an empty conn_flow, so only its own work is timed).
func _seal_step_us(g: Dictionary) -> float:
	var sa := g["sa"] as SealedAtmosphere
	var model := g["model"] as GraphModel
	sa._step(model, {}, {}, 0.25, float(g["t"]) + 0.25)   # builds the index outside the timing
	var n := 1000
	var t0 := Time.get_ticks_usec()
	for i in n:
		sa._step(model, {}, {}, 0.25, float(g["t"]) + 0.25)
	return float(Time.get_ticks_usec() - t0) / float(n)


func _test_step_level() -> void:
	var l0 := ResourceTimelineScript.step_level(0.5, 10.0, 100.0, 1.0)
	_check("step_level forward", absf(l0 - 0.6) < 0.001, "got %.3f" % l0)
	var back := ResourceTimelineScript.unstep_level(l0, 10.0, 100.0, 1.0)
	_check("unstep_level roundtrip", absf(back - 0.5) < 0.001, "got %.3f" % back)


func _test_reversible_timeline() -> void:
	var tl := ResourceTimelineScript.new()
	tl.configure(100.0)
	tl.init_anchor(0.0, 0.5)
	tl.record_step(1.0, 50.0, 50.0, 0.0)
	tl.record_step(2.0, 50.0, 50.0, 0.0)
	var fwd := tl.level_at(2.0)
	_check("timeline forward level > start", fwd > 0.5, "fwd=%.3f" % fwd)
	var rew := tl.seek(0.0)
	_check("timeline rewind to anchor", absf(float(rew.get("level", -1.0)) - 0.5) < 0.02,
		"rew=%.3f" % float(rew.get("level", -1.0)))


func _test_timeline_high_speed_lod() -> void:
	# Large dt uses strided fill; endpoint + overflow must match closed-form.
	var cap := 100.0
	var net := 40.0
	var start := 0.25
	var dt_h := 0.5  # 30 sim-minutes → coarse path
	var expect_lvl := ResourceTimelineScript.step_level(start, net, cap, dt_h)
	var expect_ov := ResourceTimelineScript.step_overflow_qty(start, net, cap, dt_h)
	var tl := ResourceTimelineScript.new()
	tl.configure(cap)
	tl.init_anchor(0.0, start)
	tl.record_step(dt_h, net, net, 0.0)
	_check("coarse timeline endpoint matches closed-form",
		absf(tl.level_at(dt_h) - expect_lvl) < 0.001,
		"got=%.4f expect=%.4f" % [tl.level_at(dt_h), expect_lvl])
	_check("coarse timeline overflow matches closed-form",
		absf(tl.total_overflow_qty - expect_ov) < 0.05,
		"got=%.3f expect=%.3f" % [tl.total_overflow_qty, expect_ov])
	_check("coarse timeline still samples mid-span",
		tl.level_at(dt_h * 0.5) >= start - 0.001)

	# Overflow-heavy jump near full.
	var start2 := 0.95
	var net2 := 200.0
	var dt2 := 1.0
	var expect_lvl2 := ResourceTimelineScript.step_level(start2, net2, cap, dt2)
	var expect_ov2 := ResourceTimelineScript.step_overflow_qty(start2, net2, cap, dt2)
	var tl2 := ResourceTimelineScript.new()
	tl2.configure(cap)
	tl2.init_anchor(10.0, start2)
	tl2.record_step(10.0 + dt2, net2, net2, 0.0)
	_check("coarse overflow jump pins full",
		absf(tl2.level_at(10.0 + dt2) - expect_lvl2) < 0.001)
	_check("coarse overflow jump qty",
		absf(tl2.total_overflow_qty - expect_ov2) < 0.05,
		"got=%.3f expect=%.3f" % [tl2.total_overflow_qty, expect_ov2])

	# Dense path (small gap) matches minute-stepped reference.
	var tl_dense := ResourceTimelineScript.new()
	tl_dense.configure(cap)
	tl_dense.init_anchor(0.0, 0.1)
	tl_dense.record_step(5.0 / 60.0, 60.0, 60.0, 0.0)  # 5 minutes
	var ref := 0.1
	for _i in 5:
		ref = ResourceTimelineScript.step_level(ref, 60.0, cap, 1.0 / 60.0)
	_check("dense timeline matches per-minute steps",
		absf(tl_dense.level_at(5.0 / 60.0) - ref) < 0.001,
		"got=%.4f ref=%.4f" % [tl_dense.level_at(5.0 / 60.0), ref])


func _test_processor_migration() -> void:
	var specs := {"name": "Pump", "watts": 500.0, "output_rate": "50 L/h"}
	ResourceKindsScript.new().migrate_processor_specs(specs)
	_check("processor inputs array", specs.has("inputs"))
	_check("processor outputs array", (specs.get("outputs", []) as Array).size() > 0)


func _test_resource_migration() -> void:
	var specs := {"name": "Water Tank", "capacity": "50 gal", "level": 0.5}
	ResourceKindsScript.new().migrate_resource_specs(specs)
	_check("resource kind", specs.get("resource_kind", "") == "water")
	_check("resource capacity_qty", float(specs.get("capacity_qty", 0.0)) > 0.0)


## Build a minimal habitat graph: water + food in, grey/black/biomass out.
func _build_habitat_graph(occupants: int = 1, water_level: float = 1.0,
		food_level: float = 0.8, black_level: float = 0.0) -> Dictionary:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "hab", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 150.0,
		"specs": {
			"name": "Habitat", "role": "habitat", "occupants": occupants,
			"watts": 0.0, "energy_source": "", "efficiency": 1.0,
			"inputs": [
				{"kind": "water", "rate": 2.083, "unit": "L/h"},
				{"kind": "food", "rate": 0.0625, "unit": "kg/h"},
			],
			"outputs": [
				{"kind": "greywater", "rate": 1.666, "unit": "L/h"},
				{"kind": "blackwater", "rate": 0.417, "unit": "L/h"},
				{"kind": "biomass", "rate": 0.0125, "unit": "kg/h"},
			],
		},
	})
	model.add_item({
		"id": "water", "type": "resource", "x": -200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Water", "resource_kind": "water",
			"capacity_qty": 100.0, "capacity_unit": "L", "level": water_level,
		},
	})
	model.add_item({
		"id": "food", "type": "resource", "x": -200.0, "y": 120.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Food", "resource_kind": "food",
			"capacity_qty": 50.0, "capacity_unit": "kg", "level": food_level,
		},
	})
	model.add_item({
		"id": "grey", "type": "resource", "x": 200.0, "y": -40.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Grey", "resource_kind": "greywater",
			"capacity_qty": 200.0, "capacity_unit": "L", "level": 0.0,
		},
	})
	model.add_item({
		"id": "black", "type": "resource", "x": 200.0, "y": 60.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Black", "resource_kind": "blackwater",
			"capacity_qty": 100.0, "capacity_unit": "L", "level": black_level,
		},
	})
	model.add_item({
		"id": "bio", "type": "resource", "x": 200.0, "y": 160.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Bio", "resource_kind": "biomass",
			"capacity_qty": 50.0, "capacity_unit": "kg", "level": 0.0,
		},
	})
	model.add_connection({
		"id": "c_w", "polarity": "resource", "resource_type": "water",
		"source_item_id": "water", "source_handle_id": "output",
		"target_item_id": "hab", "target_handle_id": "res_in_0",
	})
	model.add_connection({
		"id": "c_f", "polarity": "resource", "resource_type": "food",
		"source_item_id": "food", "source_handle_id": "output",
		"target_item_id": "hab", "target_handle_id": "res_in_1",
	})
	model.add_connection({
		"id": "c_g", "polarity": "resource", "resource_type": "greywater",
		"source_item_id": "hab", "source_handle_id": "res_out_0",
		"target_item_id": "grey", "target_handle_id": "input",
	})
	model.add_connection({
		"id": "c_b", "polarity": "resource", "resource_type": "blackwater",
		"source_item_id": "hab", "source_handle_id": "res_out_1",
		"target_item_id": "black", "target_handle_id": "input",
	})
	model.add_connection({
		"id": "c_bio", "polarity": "resource", "resource_type": "biomass",
		"source_item_id": "hab", "source_handle_id": "res_out_2",
		"target_item_id": "bio", "target_handle_id": "input",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	return {"model": model, "engine": engine}


func _tank_level(model, id: String) -> float:
	var item: Dictionary = model.get_item(id)
	return float((item.get("specs", {}) as Dictionary).get("level", -1.0))


func _test_habitat_24h_depletion() -> void:
	var g := _build_habitat_graph(1, 1.0, 0.8)
	var model = g["model"]
	var engine = g["engine"]
	# 1 person × 2.083 L/h × 24 h = 50 L from 100 L → level 0.50
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(24.0, 24.0)
	var wl := _tank_level(model, "water")
	_check("habitat 24h water ~0.50", absf(wl - 0.50) < 0.02, "water=%.3f" % wl)
	# Food: 0.0625 kg/h × 24 = 1.5 kg from 40 kg (0.8×50) → 38.5/50 = 0.77
	var fl := _tank_level(model, "food")
	_check("habitat 24h food ~0.77", absf(fl - 0.77) < 0.02, "food=%.3f" % fl)
	var hab: Dictionary = model.get_item("hab")
	var starved: Array = (hab.get("specs", {}) as Dictionary).get("starved_kinds", []) as Array
	_check("habitat not starved when supplied", starved.is_empty(), "starved=%s" % str(starved))


func _test_habitat_waste_mass_balance() -> void:
	var g := _build_habitat_graph(1, 1.0, 0.8)
	var model = g["model"]
	var engine = g["engine"]
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(24.0, 24.0)
	# Water consumed 50 L → grey 40 L (0.8) + black 10 L (0.2)
	var grey_l := _tank_level(model, "grey") * 200.0
	var black_l := _tank_level(model, "black") * 100.0
	_check("greywater ≤ water consumed", grey_l <= 50.0 + 0.5, "grey=%.2f" % grey_l)
	_check("blackwater ≤ water consumed", black_l <= 50.0 + 0.5, "black=%.2f" % black_l)
	_check("grey+black ≈ water consumed", absf(grey_l + black_l - 50.0) < 1.0,
		"sum=%.2f" % (grey_l + black_l))
	_check("grey ≈ 80% of water", absf(grey_l - 40.0) < 1.0, "grey=%.2f" % grey_l)
	_check("black ≈ 20% of water", absf(black_l - 10.0) < 1.0, "black=%.2f" % black_l)
	# Food scraps: 1.5 kg × 0.20 = 0.3 kg biomass
	var bio_kg := _tank_level(model, "bio") * 50.0
	_check("biomass scraps ≤ food consumed", bio_kg <= 1.5 + 0.05, "bio=%.3f" % bio_kg)
	_check("biomass ≈ 20% of food", absf(bio_kg - 0.3) < 0.05, "bio=%.3f" % bio_kg)


## A full waste tank overflows: the people keep flushing and the tank's
## timeline books what spilled. It used to vanish unrecorded, so "no waste
## overflowed" passed on a site whose toilet tank sat full for weeks.
func _test_habitat_full_waste_tank_overflows() -> void:
	var g := _build_habitat_graph(1, 1.0, 0.8, 1.0)
	var model = g["model"]
	var engine = g["engine"]
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(24.0, 24.0)
	var sp: Dictionary = model.get_item("black").get("specs", {}) as Dictionary
	var spilled := float(sp.get("overflow_qty", 0.0))
	_check("full blackwater tank stays full", _tank_level(model, "black") > 0.99,
		"level=%.3f" % _tank_level(model, "black"))
	_check("full blackwater tank books the overflow (~10 L in 24 h)",
		absf(spilled - 10.0) < 1.0, "overflow=%.2f" % spilled)


func _test_habitat_starvation() -> void:
	var g := _build_habitat_graph(1, 0.0, 0.8)
	var model = g["model"]
	var engine = g["engine"]
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var hab: Dictionary = model.get_item("hab")
	var specs: Dictionary = hab.get("specs", {}) as Dictionary
	var starved: Array = specs.get("starved_kinds", []) as Array
	_check("empty water → starved water", starved.has("water"), "starved=%s" % str(starved))
	_check("empty water → no grey invent", _tank_level(model, "grey") < 0.001,
		"grey=%.4f" % _tank_level(model, "grey"))
	# Food still available → food should still be consumed
	var fl := _tank_level(model, "food")
	_check("food still drains when water starved", fl < 0.8 - 0.001, "food=%.3f" % fl)


func _test_habitat_occupants_scale() -> void:
	var g1 := _build_habitat_graph(1, 1.0, 0.8)
	g1["engine"].simulate_step_for_test(0.0, 0.0)
	g1["engine"].simulate_step_for_test(12.0, 12.0)
	var w1 := _tank_level(g1["model"], "water")

	var g2 := _build_habitat_graph(2, 1.0, 0.8)
	g2["engine"].simulate_step_for_test(0.0, 0.0)
	g2["engine"].simulate_step_for_test(12.0, 12.0)
	var w2 := _tank_level(g2["model"], "water")

	# 2 occupants should consume ~2× → remaining level lower by ~same delta×2
	var d1 := 1.0 - w1
	var d2 := 1.0 - w2
	_check("2 occupants ≈ 2× water drain", absf(d2 - 2.0 * d1) < 0.03,
		"d1=%.3f d2=%.3f" % [d1, d2])


func _test_habitat_scrub_rewind() -> void:
	var g := _build_habitat_graph(1, 1.0, 0.8)
	var model = g["model"]
	var engine = g["engine"]
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(24.0, 24.0)
	var mid_water := _tank_level(model, "water")
	_check("scrub prep: water depleted", mid_water < 0.99, "water=%.3f" % mid_water)
	# Scrub back via timeline seek (engine read path)
	engine._read_all_tanks_at(0.0)
	var rew := _tank_level(model, "water")
	_check("scrub rewind restores water", absf(rew - 1.0) < 0.02, "rew=%.3f" % rew)
	var rew_grey := _tank_level(model, "grey")
	_check("scrub rewind clears greywater", rew_grey < 0.02, "grey=%.3f" % rew_grey)


## NPC population demand override: habitat channels draw at the live agent
## rates instead of preset rate × occupants; zero demand = zero draw.
func _test_habitat_pop_demand_override() -> void:
	var g := _build_habitat_graph(4, 1.0, 0.8)  # occupants deliberately ≠ demand
	var model = g["model"]
	var engine = g["engine"]
	engine.set_habitat_demand("hab", {"water": 10.0, "food": 0.5})
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(2.0, 2.0)
	# 10 L/h × 2 h = 20 L from 100 L → 0.80 (occupants multiplier must NOT apply)
	var wl := _tank_level(model, "water")
	_check("pop override water drain", absf(wl - 0.80) < 0.01, "water=%.3f" % wl)
	# 0.5 kg/h × 2 h = 1 kg from 40 kg → 39/50 = 0.78
	var fl := _tank_level(model, "food")
	_check("pop override food drain", absf(fl - 0.78) < 0.01, "food=%.3f" % fl)
	# Waste still stoichiometric from ACTUAL pop-driven consumption: 20 L → 16 grey + 4 black
	var grey_l := _tank_level(model, "grey") * 200.0
	var black_l := _tank_level(model, "black") * 100.0
	_check("pop waste grey 80%", absf(grey_l - 16.0) < 0.5, "grey=%.2f" % grey_l)
	_check("pop waste black 20%", absf(black_l - 4.0) < 0.5, "black=%.2f" % black_l)
	# Nobody consuming → zero draw (constant preset rates must stay off).
	engine.set_habitat_demand("hab", {})
	engine.simulate_step_for_test(4.0, 2.0)
	_check("pop zero demand zero drain", absf(_tank_level(model, "water") - wl) < 0.001)
	# clear_habitat_demand → classic constant-rate model returns (4 occupants).
	engine.clear_habitat_demand("hab")
	engine.simulate_step_for_test(6.0, 2.0)
	var wl2 := _tank_level(model, "water")
	# 4 × 2.083 L/h × 2 h = 16.664 L → −0.1666 level
	_check("clear override restores preset", absf((wl - wl2) - 0.1666) < 0.01, "Δ=%.4f" % (wl - wl2))


func _test_habitat_pop_starvation() -> void:
	var g := _build_habitat_graph(1, 0.0, 0.8)  # water empty
	var model = g["model"]
	var engine = g["engine"]
	engine.set_habitat_demand("hab", {"water": 7.5})
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var specs: Dictionary = (model.get_item("hab").get("specs", {}) as Dictionary)
	var starved: Array = specs.get("starved_kinds", []) as Array
	_check("pop demand vs empty tank → starved", starved.has("water"), "starved=%s" % str(starved))
	_check("pop starved invents no grey", _tank_level(model, "grey") < 0.001)
	# The starved people stop drinking, so the next tick's water demand is 0.
	# The tank is still dry: the flag must HOLD (it used to clear here, and on
	# Walton the starved flag flipped every tick or two after a water cut).
	engine.set_habitat_demand("hab", {"food": 0.3})
	engine.simulate_step_for_test(2.0, 1.0)
	var starved2: Array = ((model.get_item("hab").get("specs", {}) as Dictionary)
		.get("starved_kinds", []) as Array)
	_check("pop starved holds while the tank stays dry, even with no demand that tick",
		starved2.has("water"), "starved=%s" % str(starved2))
	# A full food tank with no food demand is not starved.
	_check("a stocked channel with no demand is not starved", not starved2.has("food"),
		"starved=%s" % str(starved2))
	# The feedback loop closes agent-side: NpcPopulationBridge feeds
	# starved_kinds back into the engine so the eating/drinking activity aborts
	# (covered in core/population/npc_population_selftest.gd).


## Bursty pop rates must not be clipped by the steady-state preset waste caps
## (that would silently destroy mass).
func _test_habitat_pop_waste_uncapped() -> void:
	var g := _build_habitat_graph(1, 1.0, 0.8)
	var model = g["model"]
	var engine = g["engine"]
	engine.set_habitat_demand("hab", {"water": 40.0})  # one agent flushing
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(0.15, 0.15)
	# 40 L/h × 0.15 h = 6 L consumed → black 1.2 L (preset cap 0.417 L/h would
	# have clipped it to ~0.063 L)
	var black_l := _tank_level(model, "black") * 100.0
	_check("pop burst black uncapped", absf(black_l - 1.2) < 0.05, "black=%.3f" % black_l)
	var grey_l := _tank_level(model, "grey") * 200.0
	_check("pop burst grey uncapped", absf(grey_l - 4.8) < 0.1, "grey=%.3f" % grey_l)


func _test_biomass_catchment_manual_area() -> void:
	var model = GraphModelScript.new()
	var area_m2 := 10000.0
	model.add_item({
		"id": "pbi", "type": "catchment", "x": 0.0, "y": 0.0,
		"width": 110.0, "height": 90.0,
		"specs": {
			"name": "Biomass PBI", "catchment_kind": "biomass",
			"use_soi_area": false, "area_m2": area_m2,
		},
	})
	model.add_item({
		"id": "bio", "type": "resource", "x": 200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Biomass", "resource_kind": "biomass",
			"capacity_qty": 500.0, "capacity_unit": "kg", "level": 0.0,
		},
	})
	model.add_connection({
		"id": "c_pbi", "polarity": "resource", "resource_type": "biomass",
		"source_item_id": "pbi", "source_handle_id": "output",
		"target_item_id": "bio", "target_handle_id": "input",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	var kg_h := PbiBiomassScript.biomass_kg_per_hour(area_m2, 6)
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(24.0, 24.0)
	var level := _tank_level(model, "bio")
	var expected_level := (kg_h * 24.0) / 500.0
	_check("biomass catchment fills tank", level > 0.001, "level=%.4f" % level)
	_check("biomass catchment rate ~PBI formula", absf(level - expected_level) < 0.02,
		"level=%.4f expected=%.4f" % [level, expected_level])


func _test_step_overflow_qty() -> void:
	# raw = 0.95 + 10/100 = 1.05 → 0.05 × 100 L = 5 L lost this step.
	var q := ResourceTimelineScript.step_overflow_qty(0.95, 10.0, 100.0, 1.0)
	_check("step_overflow_qty math", absf(q - 5.0) < 0.001, "got %.3f" % q)
	_check("step_overflow_qty no-op below full",
		ResourceTimelineScript.step_overflow_qty(0.2, 10.0, 100.0, 1.0) == 0.0)
	_check("step_overflow_qty invalid capacity",
		ResourceTimelineScript.step_overflow_qty(0.95, 10.0, 0.0, 1.0) == 0.0)


func _test_tank_overflow_tracking() -> void:
	# Direct timeline: capacity 10, start 0.9 full, +10 qty/h for 2 h → input 20,
	# absorbable 1.0 → 19 lost to the clamp.
	var tl = ResourceTimelineScript.new()
	tl.configure(10.0)
	tl.init_anchor(0.0, 0.9)
	tl.record_step(2.0, 10.0, 10.0, 0.0)
	_check("overflow qty accumulated", absf(tl.total_overflow_qty - 19.0) < 0.1,
		"lost=%.2f" % tl.total_overflow_qty)
	_check("is_overflowing_at end", tl.is_overflowing_at(2.0))
	tl.seek(0.0)
	_check("overflow clears on scrub-back", not tl.is_overflowing_at(0.0))

	# Engine path: unconstrained processor import dumping into a tiny near-full
	# tank still surfaces overflow (catchments are capacity-aware and no longer
	# toast-overfill by design).
	var model = GraphModelScript.new()
	model.add_item({
		"id": "truck", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 110.0, "height": 90.0,
		"specs": {
			"name": "Dump", "role": "import", "counts_as_import": true,
			"requested_state": "on", "current_state": "on", "watts": 0.0,
			"inputs": [],
			"outputs": [{"kind": "biomass", "rate": 50.0, "unit": "kg/h"}],
		},
	})
	model.add_item({
		"id": "bio", "type": "resource", "x": 200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Tiny Bio", "resource_kind": "biomass",
			"capacity_qty": 0.5, "capacity_unit": "kg", "level": 0.9,
		},
	})
	model.add_connection({
		"id": "c_over", "polarity": "resource", "resource_type": "biomass",
		"source_item_id": "truck", "source_handle_id": "res_out_0",
		"target_item_id": "bio", "target_handle_id": "input",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(24.0, 24.0)
	var specs: Dictionary = (model.get_item("bio").get("specs", {}) as Dictionary)
	_check("engine surfaces tank overflowing", bool(specs.get("overflowing", false)))
	_check("engine surfaces overflow_qty", float(specs.get("overflow_qty", 0.0)) > 0.0,
		"qty=%.3f" % float(specs.get("overflow_qty", 0.0)))
	engine._read_all_tanks_at(0.0)
	specs = model.get_item("bio").get("specs", {}) as Dictionary
	_check("engine overflow flag clears on scrub",
		not bool(specs.get("overflowing", true)))


func _test_unlimited_capacity_sink() -> void:
	# Unlimited sink must never block a processor as OUTPUT_FULL and never overflow.
	var model = GraphModelScript.new()
	model.add_item({
		"id": "truck", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 110.0, "height": 90.0,
		"specs": {
			"name": "Dump", "role": "import", "counts_as_import": true,
			"requested_state": "on", "current_state": "on", "watts": 0.0,
			"inputs": [],
			"outputs": [{"kind": "water", "rate": 200.0, "unit": "L/h"}],
		},
	})
	model.add_item({
		"id": "sink", "type": "resource", "x": 200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "∞ Water", "resource_kind": "water",
			"capacity_qty": 100.0, "capacity_unit": "L", "level": 0.99,
			"unlimited_capacity": true,
		},
	})
	model.add_connection({
		"id": "c1", "polarity": "resource", "resource_type": "water",
		"source_item_id": "truck", "source_handle_id": "res_out_0",
		"target_item_id": "sink", "target_handle_id": "input",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(10.0, 10.0)
	var proc_specs: Dictionary = model.get_item("truck").get("specs", {}) as Dictionary
	_check("unlimited sink does not OUTPUT_FULL block",
		str(proc_specs.get("node_state", "")) != "blocked"
		and str(proc_specs.get("node_state_reason", "")) != "output_full",
		"state=%s reason=%s" % [proc_specs.get("node_state", ""), proc_specs.get("node_state_reason", "")])
	var sink_specs: Dictionary = model.get_item("sink").get("specs", {}) as Dictionary
	_check("unlimited sink never overflows", not bool(sink_specs.get("overflowing", false)))
	var mig := {"name": "Tank"}
	ResourceKindsScript.new().migrate_resource_specs(mig)
	_check("migrate scale_with_fill default", bool(mig.get("scale_with_fill", false)) == true)
	_check("migrate jit_outflow default", bool(mig.get("jit_outflow", true)) == false)


func _test_allow_negative_deficit_supply() -> void:
	# Deficit tanks never starve consumers; stock goes negative and stays visible.
	var model = GraphModelScript.new()
	model.add_item({
		"id": "tank", "type": "resource", "x": 0.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Water Supply", "resource_kind": "water",
			"capacity_qty": 100.0, "capacity_unit": "L", "level": 0.0,
			"allow_negative": true, "unlimited_capacity": false,
		},
	})
	model.add_item({
		"id": "pump", "type": "processor", "x": 200.0, "y": 0.0,
		"width": 110.0, "height": 90.0,
		"specs": {
			"name": "Pump", "role": "generic", "requested_state": "on",
			"current_state": "on", "watts": 0.0,
			"inputs": [{"kind": "water", "rate": 50.0, "unit": "L/h"}],
			"outputs": [],
		},
	})
	model.add_connection({
		"id": "c1", "polarity": "resource", "resource_type": "water",
		"source_item_id": "tank", "source_handle_id": "output",
		"target_item_id": "pump", "target_handle_id": "res_in_0",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(2.0, 2.0)
	var tank_specs: Dictionary = model.get_item("tank").get("specs", {}) as Dictionary
	var stock := ResourceKindsScript.tank_stock_qty(tank_specs)
	_check("deficit tank stock goes negative", stock < -1.0,
		"stock=%.3f level=%.4f" % [stock, float(tank_specs.get("level", 0.0))])
	_check("deficit_qty tracks backorder",
		float(tank_specs.get("deficit_qty", 0.0)) > 1.0)
	var proc_specs: Dictionary = model.get_item("pump").get("specs", {}) as Dictionary
	_check("deficit tank does not starve consumer",
		str(proc_specs.get("node_state_reason", "")) != "input_starved"
		and str(proc_specs.get("node_state", "")) != "blocked",
		"state=%s reason=%s" % [proc_specs.get("node_state", ""),
			proc_specs.get("node_state_reason", "")])
	_check("format_tank_stock shows signed qty",
		ResourceKindsScript.format_tank_stock(tank_specs).begins_with("-"))
	var mig := {"name": "Tank"}
	ResourceKindsScript.new().migrate_resource_specs(mig)
	_check("migrate allow_negative default false",
		bool(mig.get("allow_negative", true)) == false)


func _test_rain_catchment_pbi_gate() -> void:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "pbi_rain", "type": "pbi", "x": -200.0, "y": 0.0,
		"width": 100.0, "height": 100.0,
		"specs": {"name": "Rain", "resource_kind": "water"},
	})
	model.add_item({
		"id": "catch", "type": "catchment", "x": 0.0, "y": 0.0,
		"width": 110.0, "height": 90.0,
		"specs": {
			"name": "Roof", "catchment_kind": "rain",
			"use_soi_area": false, "area_m2": 100.0, "runoff_coeff": 1.0,
		},
	})
	model.add_item({
		"id": "tank", "type": "resource", "x": 200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Water", "resource_kind": "water",
			"capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.0,
		},
	})
	model.add_connection({
		"id": "c_out", "polarity": "resource", "resource_type": "water",
		"source_item_id": "catch", "source_handle_id": "output",
		"target_item_id": "tank", "target_handle_id": "input",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.rain_rate_override_mmh = 2.0  # 100 m² × 2 mm/h = 200 L/h
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	_check("rain unwired to PBI captures nothing", _tank_level(model, "tank") < 0.001,
		"level=%.4f" % _tank_level(model, "tank"))
	model.add_connection({
		"id": "c_pbi", "polarity": "resource", "resource_type": "water",
		"source_item_id": "pbi_rain", "source_handle_id": "output",
		"target_item_id": "catch", "target_handle_id": "input",
	})
	engine.clear_timelines()
	# Reset tank level after gate failure case.
	var tspecs: Dictionary = (model.get_item("tank").get("specs", {}) as Dictionary).duplicate(true)
	tspecs["level"] = 0.0
	model.update_item("tank", {"specs": tspecs})
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var level := _tank_level(model, "tank")
	# 200 L into 1000 L = 0.20
	_check("rain PBI→catchment→tank fills", absf(level - 0.20) < 0.02,
		"level=%.4f" % level)
	var ch_handles := GraphPortServiceScript.resolved_handles(
		model.get_item("catch"), {})
	var has_in := false
	for h: Variant in ch_handles:
		if h is Dictionary and str((h as Dictionary).get("id", "")) == "input":
			has_in = true
	_check("catchment default handles include input", has_in)


func _test_rain_catchment_full_tank_stops() -> void:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "pbi_rain", "type": "pbi", "x": -200.0, "y": 0.0,
		"width": 100.0, "height": 100.0,
		"specs": {"name": "Rain", "resource_kind": "water"},
	})
	model.add_item({
		"id": "catch", "type": "catchment", "x": 0.0, "y": 0.0,
		"width": 110.0, "height": 90.0,
		"specs": {
			"name": "Roof", "catchment_kind": "rain",
			"use_soi_area": false, "area_m2": 100.0, "runoff_coeff": 1.0,
		},
	})
	model.add_item({
		"id": "tank", "type": "resource", "x": 200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Water", "resource_kind": "water",
			"capacity_qty": 100.0, "capacity_unit": "L", "level": 0.999,
		},
	})
	model.add_connection({
		"id": "c_pbi", "polarity": "resource", "resource_type": "water",
		"source_item_id": "pbi_rain", "source_handle_id": "output",
		"target_item_id": "catch", "target_handle_id": "input",
	})
	model.add_connection({
		"id": "c_out", "polarity": "resource", "resource_type": "water",
		"source_item_id": "catch", "source_handle_id": "output",
		"target_item_id": "tank", "target_handle_id": "input",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.rain_rate_override_mmh = 5.0
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(5.0, 5.0)
	var specs: Dictionary = model.get_item("tank").get("specs", {}) as Dictionary
	_check("full tank does not overflow from rain catchment",
		not bool(specs.get("overflowing", false)))
	_check("full tank overflow_qty stays zero", float(specs.get("overflow_qty", 0.0)) < 0.01,
		"qty=%.3f" % float(specs.get("overflow_qty", 0.0)))


## A pond's own budget (Mt Vernon): its level reads off the basin's stage
## curve (one authority with the 3D water), rain falls on its open surface
## with no catchment node, and what it cannot hold SPILLS to its outlet —
## measured, never silently dropped.
func _test_pond_budget_stage_rain_spill() -> void:
	# A basin that is 10 m² at the bottom metre and 40 m² above it.
	var curve := [[0.0, -80.0], [10000.0, -79.0], [50000.0, -78.0]]
	_check("stage curve: level for stock interpolates",
		absf(ResourceFlowEngineScript.stage_level_for_stock(curve, 30000.0) - (-78.5)) < 1e-6)
	_check("stage curve: open area is dV/dh",
		absf(ResourceFlowEngineScript.stage_area_at_level(curve, -78.4) - 40.0) < 1e-6,
		"area=%.2f" % ResourceFlowEngineScript.stage_area_at_level(curve, -78.4))
	var model = GraphModelScript.new()
	model.add_item({"id": "pond", "type": "resource", "specs": {
		"name": "Pond", "resource_kind": "water", "pond_storage": true,
		"fill_mode": "auto", "capacity_qty": 50000.0, "capacity_unit": "L",
		"level": 0.6, "stock_l": 30000.0, "floor_m": -80.0, "rim_m": -78.0,
		"stage_curve": curve, "spill_outlet_id": "spill",
	}})
	model.add_item({"id": "spill", "type": "resource", "specs": {
		"name": "Spillway", "resource_kind": "water", "outlet_sink": true,
		"unlimited_capacity": true, "capacity_qty": 1.0e12, "level": 0.0, "cumulative_l": 0.0,
	}})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.rain_rate_override_mmh = 10.0
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var sp: Dictionary = model.get_item("pond").get("specs", {}) as Dictionary
	# 10 mm/h on 40 m² = 400 L/h of rain straight on the pond.
	_check("rain on the pond surface with no catchment node",
		absf(float(sp.get("stock_l", 0.0)) - 30400.0) < 2.0,
		"stock=%.1f" % float(sp.get("stock_l", 0.0)))
	_check("pond budget books the surface rain",
		absf(float(sp.get("budget_rain_lph", 0.0)) - 400.0) < 2.0,
		"rain=%.1f" % float(sp.get("budget_rain_lph", 0.0)))
	_check("pond level_m comes from the stage curve, not linear floor→rim",
		absf(float(sp.get("level_m", 0.0)) - ResourceFlowEngineScript.stage_level_for_stock(curve, float(sp.get("stock_l", 0.0)))) < 1e-4,
		"level_m=%.4f" % float(sp.get("level_m", 0.0)))
	# Nearly full: the next hour's rain mostly spills to the outlet.
	var model2 = GraphModelScript.new()
	model2.add_item({"id": "pond", "type": "resource", "specs": {
		"name": "Pond", "resource_kind": "water", "pond_storage": true,
		"fill_mode": "auto", "capacity_qty": 50000.0, "capacity_unit": "L",
		"level": 0.999, "stock_l": 49950.0, "floor_m": -80.0, "rim_m": -78.0,
		"stage_curve": curve, "spill_outlet_id": "spill",
	}})
	model2.add_item({"id": "spill", "type": "resource", "specs": {
		"name": "Spillway", "resource_kind": "water", "outlet_sink": true,
		"unlimited_capacity": true, "capacity_qty": 1.0e12, "level": 0.0, "cumulative_l": 0.0,
	}})
	var engine2 = ResourceFlowEngineScript.new()
	engine2.setup(model2, null)
	engine2.rain_rate_override_mmh = 10.0
	engine2.simulate_step_for_test(0.0, 0.0)
	engine2.simulate_step_for_test(1.0, 1.0)
	model = model2
	var sp3: Dictionary = model.get_item("pond").get("specs", {}) as Dictionary
	var sink: Dictionary = model.get_item("spill").get("specs", {}) as Dictionary
	_check("a full pond holds at its ceiling",
		float(sp3.get("level", 0.0)) <= 1.0 + 1e-6 and float(sp3.get("level", 0.0)) > 0.998,
		"level=%.5f" % float(sp3.get("level", 0.0)))
	_check("the surplus is booked as spill",
		absf(float(sp3.get("budget_spill_lph", 0.0)) - 350.0) < 5.0,
		"spill=%.1f" % float(sp3.get("budget_spill_lph", 0.0)))
	_check("the spill reaches the pond's outlet",
		absf(float(sink.get("cumulative_l", 0.0)) - 350.0) < 5.0,
		"cum=%.1f" % float(sink.get("cumulative_l", 0.0)))


## SiteBalance (the dashboard's SITE BALANCE card) over a Mt Vernon-shaped
## fixture: generators by name, make vs use, the battery's time left, the pond's
## inflow breakdown and its time to full.
func _test_site_balance() -> void:
	var items := [
		{"id": "ps", "type": "processor", "specs": {"name": "PowerSpout", "role": "siphon_hydro",
			"current_output_kw": 0.288, "live_q_lps": 1.5, "live_regime": "spec"}},
		{"id": "sy", "type": "processor", "specs": {"name": "Siphon", "role": "siphon_hydro",
			"current_output_kw": 0.0, "live_regime": "broken"}},
		{"id": "pond", "type": "resource", "specs": {"name": "Pond", "pond_storage": true,
			"capacity_qty": 2000000.0, "stock_l": 1500000.0, "level_m": -79.0,
			"budget_rain_lph": 6000.0, "budget_stream_lph": 175000.0, "budget_spill_lph": 0.0,
			"inflow_rate": 181000.0, "outflow_rate": 0.0}},
	]
	var b := SiteBalance.compute(items, {"solar_kw": 0.0, "graph_dc_kw": 0.288,
		"load_kw": 0.6, "stored_kwh": 1.0, "cap_kwh": 5.12, "floor_pct": 10.0})
	var e: Dictionary = b["energy"]
	_check("site balance: hydro summed by generator", absf(float(e["hydro_kw"]) - 0.288) < 1e-6)
	_check("site balance: net = make − use", absf(float(e["net_kw"]) - (0.288 - 0.6)) < 1e-6)
	_check("site balance: a load bigger than generation is flagged", bool(e["load_uncovered"]))
	# (1.0 − 0.512 kWh above the floor) / 0.312 kW
	_check("site balance: battery hours to the floor",
		absf(float(e["hours_to_empty"]) - (1.0 - 0.512) / 0.312) < 1e-4, "%.4f" % float(e["hours_to_empty"]))
	var p: Dictionary = (b["ponds"] as Array)[0]
	_check("site balance: pond time to full from its net inflow",
		absf(float(p["hours_to_full"]) - 500000.0 / 181000.0) < 1e-4)
	var e2: Dictionary = SiteBalance.compute(items, {"graph_dc_kw": 0.0, "load_kw": 0.0})["energy"]
	_check("site balance: hydro not reaching the bank is called out",
		absf(float(e2["unwired_kw"]) - 0.288) < 1e-6)
	var any_warn := false
	for r_v in SiteBalance.lines(b):
		if str((r_v as Dictionary).get("tone", "")) == "warn":
			any_warn = true
	_check("site balance: the uncovered load reads as a warning line", any_warn)
	# Cost: the graph's own total + the placed structures', with the unpriced
	# ones counted, as one Cost section of the rows.
	var bc := SiteBalance.compute(items, {"graph_dc_kw": 0.0}, {"graph_usd": 1200.0, "placed_usd": 3450.0,
		"placed_priced": 2, "placed_unpriced": 1})
	_check("site balance: cost total = graph + placed", absf(float(bc["cost"]["total_usd"]) - 4650.0) < 1e-6)
	var cost_rows := 0
	for r2 in SiteBalance.rows(bc):
		var rd: Dictionary = r2
		if str(rd.get("k", "")) in ["Graph components", "Placed structures", "Site total"]:
			cost_rows += 1
		if str(rd.get("k", "")) == "Placed structures":
			_check("site balance: unpriced structures are named", str(rd.get("v", "")).find("1 structure unpriced") >= 0, str(rd.get("v", "")))
	_check("site balance: three cost rows", cost_rows == 3)
	_check("site balance: no cost rows without the extra", (SiteBalance.compute(items, {})["cost"] as Dictionary).is_empty())
	# Food spend (Phase 7): order_food_delivery stamps food_spend_usd on the
	# store, and the balance sums it into a "Food & supplies" row — with or
	# without the dashboard's extra.
	var items_f := items.duplicate()
	items_f.append({"id": "sup", "type": "resource", "specs": {"name": "Supply Stores",
		"resource_kind": "packaged_food", "food_spend_usd": 123.45}})
	var bf := SiteBalance.compute(items_f, {"graph_dc_kw": 0.0})
	_check("site balance: food spend summed off the stores",
		absf(float((bf["cost"] as Dictionary).get("food_usd", 0.0)) - 123.45) < 1e-6)
	var food_row := false
	for r3 in SiteBalance.rows(bf):
		if str((r3 as Dictionary).get("k", "")) == "Food & supplies":
			food_row = true
	_check("site balance: the Food & supplies row shows", food_row)
	# SiteCost: a record with no design is unpriced; the sum counts both.
	var pt := SiteCost.placed_total([{"id": "a", "model_id": "shiftpod"}, {"id": "b", "model_id": "x"}])
	_check("site cost: records with no bill of materials are unpriced", int(pt["unpriced"]) == 2 and float(pt["usd"]) == 0.0)


## Placed PV array: its facing IS the plane of array (yaw 0 faces south,
## turning it 90° faces east), the inverse round-trips, the layout centres
## on the origin; and SiteProjection runs SolarUI's battery + low-SOC
## hysteresis forward over fixture inputs.
func _test_pv_array_and_projection() -> void:
	var o0 := PvArrayBuilder.orientation_for(0.0, 35.0)
	_check("pv array: yaw 0 faces due south", absf(float(o0["azimuth_deg"]) - 180.0) < 1e-3,
		"az=%.3f" % float(o0["azimuth_deg"]))
	var o90 := PvArrayBuilder.orientation_for(90.0, 35.0)
	_check("pv array: yaw +90 faces east", absf(float(o90["azimuth_deg"]) - 90.0) < 1e-3,
		"az=%.3f" % float(o90["azimuth_deg"]))
	_check("pv array: tilt carried", absf(float(o0["tilt_deg"]) - 35.0) < 1e-6)
	for az in [0.0, 45.0, 135.0, 200.0, 315.0]:
		var back := PvArrayBuilder.orientation_for(PvArrayBuilder.yaw_for_azimuth(az), 20.0)
		_check("pv array: yaw_for_azimuth(%.0f) round-trips" % az,
			absf(fposmod(float(back["azimuth_deg"]) - az + 180.0, 360.0) - 180.0) < 1e-3)
	var lay := PvArrayBuilder.layout({"count": 9})
	var cx := 0.0
	for p_v in lay:
		cx += float((p_v as Dictionary)["x"])
	_check("pv array: 9 modules laid out, centred", lay.size() == 9 and absf(cx) < 1e-4,
		"n=%d cx=%.4f" % [lay.size(), cx])
	# Projection: 1 kW solar for 12 h then dark, 0.5 kW demand, 10 kWh bank at 50 %.
	var fn := func(abs_h: float) -> Dictionary:
		var hod := fposmod(abs_h, 24.0)
		return {"solar_kw": 1.0 if hod < 12.0 else 0.0, "aux_kw": 0.0, "load_kw": 0.5}
	var p := SiteProjection.project(0.0, 48.0, 1.0, fn, 10.0, 5.0, 1.0, 1.0, 10.0, 20.0)
	_check("projection: daytime surplus charges (+0.5 kW × 12 h)", absf(float(p["soc_max"]) - 10.0) < 1e-6,
		"max=%.3f" % float(p["soc_max"]))
	_check("projection: solar energy integrates", absf(float(p["solar_kwh"]) - 24.0) < 1e-6)
	_check("projection: a sustainable site never sheds AC", float(p["ac_off_h"]) < 1e-6)
	var fn_dark := func(_abs_h: float) -> Dictionary:
		return {"solar_kw": 0.0, "aux_kw": 0.288, "load_kw": 0.6}
	var p2 := SiteProjection.project(0.0, 24.0, 1.0, fn_dark, 5.12, 1.0, 1.0, 1.0, 10.0, 20.0)
	_check("projection: a 600 W load on 288 W of hydro sheds AC", float(p2["ac_off_h"]) > 0.0
		and float(p2["first_ac_off_h"]) < 24.0, "off=%.1f h" % float(p2["ac_off_h"]))
	_check("projection: the floor holds", float(p2["soc_min"]) >= 0.512 - 1e-6,
		"min=%.3f" % float(p2["soc_min"]))
	_check("projection: it cycles back up while shed (hydro charges the bank)",
		float(p2["soc_max"]) >= 1.0 - 1e-6 and float(p2["served_kwh"]) > 0.0)


func _test_jit_tank_transfer() -> void:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "up", "type": "resource", "x": 0.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Upstream", "resource_kind": "water",
			"capacity_qty": 100.0, "capacity_unit": "L", "level": 1.0,
			"jit_outflow": true,
		},
	})
	model.add_item({
		"id": "down", "type": "resource", "x": 200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Downstream", "resource_kind": "water",
			"capacity_qty": 50.0, "capacity_unit": "L", "level": 0.0,
		},
	})
	model.add_connection({
		"id": "c_jit", "polarity": "resource", "resource_type": "water",
		"source_item_id": "up", "source_handle_id": "output",
		"target_item_id": "down", "target_handle_id": "input",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var up_l := _tank_level(model, "up")
	var down_l := _tank_level(model, "down")
	_check("JIT fills downstream", down_l > 0.9, "down=%.3f" % down_l)
	_check("JIT drains upstream", up_l < 0.6, "up=%.3f" % up_l)
	_check("JIT no downstream overflow",
		not bool((model.get_item("down").get("specs", {}) as Dictionary).get("overflowing", false)))
	# Further time with downstream full: no overflow, levels stable-ish.
	engine.simulate_step_for_test(2.0, 1.0)
	_check("JIT stops when downstream full",
		not bool((model.get_item("down").get("specs", {}) as Dictionary).get("overflowing", false)))
	_check("JIT downstream stays ~full", _tank_level(model, "down") >= 0.99,
		"down=%.3f" % _tank_level(model, "down"))


## Wave 8: shared builder for JIT conduit tests — big upstream, thirsty
## downstream, one water connection with optional conduit fields.
func _build_jit_conduit_graph(conn_extra: Dictionary) -> GraphModel:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "up", "type": "resource", "x": 0.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Upstream", "resource_kind": "water",
			"capacity_qty": 10000.0, "capacity_unit": "L", "level": 1.0,
			"jit_outflow": true,
		},
	})
	# Small downstream tank keeps the commanded JIT rate modest (~7 L/min) so
	# a 200 m hose derates partially rather than clamping to zero.
	model.add_item({
		"id": "down", "type": "resource", "x": 200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Downstream", "resource_kind": "water",
			"capacity_qty": 100.0, "capacity_unit": "L", "level": 0.0,
		},
	})
	var conn := {
		"id": "c_jit", "polarity": "resource", "resource_type": "water",
		"source_item_id": "up", "source_handle_id": "output",
		"target_item_id": "down", "target_handle_id": "input",
	}
	conn.merge(conn_extra, true)
	model.add_connection(conn)
	return model


func _test_jit_conduit_derate() -> void:
	# 200 m garden hose at full-bore JIT flow: Hazen-Williams friction must
	# derate the transfer, so the lossy downstream fills SLOWER than lossless.
	var free_model := _build_jit_conduit_graph({"route_length_m": 200.0})
	var free_engine = ResourceFlowEngineScript.new()
	free_engine.setup(free_model, null)
	free_engine.connector_losses_override = 0
	free_engine.simulate_step_for_test(0.0, 0.0)
	free_engine.simulate_step_for_test(0.25, 0.25)
	var free_down := _tank_level(free_model, "down")

	var lossy_model := _build_jit_conduit_graph({"route_length_m": 200.0})
	var lossy_engine = ResourceFlowEngineScript.new()
	lossy_engine.setup(lossy_model, null)
	lossy_engine.connector_losses_override = 1
	lossy_engine.simulate_step_for_test(0.0, 0.0)
	lossy_engine.simulate_step_for_test(0.25, 0.25)
	var lossy_down := _tank_level(lossy_model, "down")

	_check("derate slows JIT fill", lossy_down < free_down,
		"lossy=%.4f free=%.4f" % [lossy_down, free_down])
	_check("derate still delivers some", lossy_down > 0.0, "lossy=%.4f" % lossy_down)
	var conn := lossy_model.get_connection("c_jit")
	_check("pressure drop written", float(conn.get("pressure_drop_psi", 0.0)) > 0.0)
	_check("flow_derate < 1", float(conn.get("flow_derate", 1.0)) < 1.0,
		"derate=%.3f" % float(conn.get("flow_derate", 1.0)))


func _test_jit_severed_conduit() -> void:
	var model := _build_jit_conduit_graph({"severed": true})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.connector_losses_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	_check("severed conduit carries nothing", _tank_level(model, "down") < 0.001,
		"down=%.4f" % _tank_level(model, "down"))
	_check("severed upstream keeps water", _tank_level(model, "up") > 0.99,
		"up=%.4f" % _tank_level(model, "up"))


## Water tank → AC pump → out tank, with a controller wired into power_in.
func _build_pump_graph(wire_output: bool = true) -> Dictionary:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "src", "type": "resource", "x": -200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Source", "resource_kind": "water",
			"capacity_qty": 1000.0, "capacity_unit": "L", "level": 1.0,
		},
	})
	model.add_item({
		"id": "pump", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 120.0,
		"specs": {
			"name": "Pump", "watts": 500.0, "energy_source": "ac",
			"efficiency": 1.0, "current_state": "on",
			"inputs": [{"kind": "water", "rate": 10.0, "unit": "L/h"}],
			"outputs": [{"kind": "water", "rate": 10.0, "unit": "L/h"}],
		},
	})
	model.add_item({
		"id": "dst", "type": "resource", "x": 200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Dest", "resource_kind": "water",
			"capacity_qty": 500.0, "capacity_unit": "L", "level": 0.0,
		},
	})
	model.add_item({
		"id": "ctrl", "type": "controller", "x": 0.0, "y": -200.0,
		"width": 190.0, "height": 160.0,
		"specs": {"name": "Controller"},
	})
	model.add_connection({
		"id": "c_in", "polarity": "resource", "resource_type": "water",
		"source_item_id": "src", "source_handle_id": "output",
		"target_item_id": "pump", "target_handle_id": "res_in_0",
	})
	if wire_output:
		model.add_connection({
			"id": "c_out", "polarity": "resource", "resource_type": "water",
			"source_item_id": "pump", "source_handle_id": "res_out_0",
			"target_item_id": "dst", "target_handle_id": "input",
		})
	model.add_connection({
		"id": "c_pwr", "polarity": "ac",
		"source_item_id": "ctrl", "source_handle_id": "acOutput",
		"target_item_id": "pump", "target_handle_id": "power_in",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	return {"model": model, "engine": engine}


## F-041 P13: the gift station draws water and food and a kettle's watts for
## the gifts stamped on it, from its own wired stores (never a habitat).
func _test_gift_station() -> void:
	var model = GraphModelScript.new()
	model.add_item({"id": "w", "type": "resource", "x": 0.0, "y": 0.0, "width": 90.0, "height": 100.0,
		"specs": {"name": "Water", "resource_kind": "water", "capacity_qty": 100.0,
			"capacity_unit": "L", "level": 1.0}})
	model.add_item({"id": "f", "type": "resource", "x": 0.0, "y": 150.0, "width": 90.0, "height": 100.0,
		"specs": {"name": "Food", "resource_kind": "food", "capacity_qty": 10.0,
			"capacity_unit": "kg", "level": 1.0}})
	var preset := ComponentPresets.find_preset_by_label("Gift station (kettle + urn)")
	var gspecs: Dictionary = (preset.get("specs", {}) as Dictionary).duplicate(true)
	gspecs["gift_water_lph"] = 5.0
	gspecs["gift_food_kgph"] = 0.5
	gspecs["gift_watts"] = 900.0
	model.add_item({"id": "g", "type": "processor", "x": 200.0, "y": 0.0, "width": 150.0, "height": 120.0,
		"specs": gspecs})
	model.add_connection({"id": "c1", "polarity": "resource", "resource_type": "water",
		"source_item_id": "w", "source_handle_id": "output",
		"target_item_id": "g", "target_handle_id": "res_in_0"})
	model.add_connection({"id": "c2", "polarity": "resource", "resource_type": "food",
		"source_item_id": "f", "source_handle_id": "output",
		"target_item_id": "g", "target_handle_id": "res_in_1"})
	model.add_item({"id": "ctrl", "type": "controller", "x": 0.0, "y": -200.0, "width": 190.0,
		"height": 160.0, "specs": {"name": "Controller"}})
	model.add_connection({"id": "c3", "polarity": "ac", "source_item_id": "ctrl",
		"source_handle_id": "acOutput", "target_item_id": "g", "target_handle_id": "power_in"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	_check("gift station: its stores read as stock on its input ports",
		absf(engine.stock_at_input("g", 0, 0.0) - 100.0) < 0.01 and absf(engine.stock_at_input("g", 1, 0.0) - 10.0) < 0.01
		and engine.stock_at_input("g", 5, 0.0) < 0.0, "%.2f %.2f %.2f" % [engine.stock_at_input("g", 0, 0.0), engine.stock_at_input("g", 1, 0.0), engine.stock_at_input("g", 5, 0.0)])
	for i in 4:
		engine.simulate_step_for_test(0.25 * float(i + 1), 0.25)
	var water_used := (1.0 - _tank_level(model, "w")) * 100.0
	var food_used := (1.0 - _tank_level(model, "f")) * 10.0
	_check("gift station: an hour of gifts takes exactly the stamped water and food from its stores",
		absf(water_used - 5.0) < 0.05 and absf(food_used - 0.5) < 0.005, "%.3f L %.4f kg" % [water_used, food_used])
	var gs: Dictionary = model.get_item("g").get("specs", {}) as Dictionary
	_check("gift station: the kettle is RUNNING and draws the stamped watts",
		str(gs.get("node_state", "")) == GraphNodeState.RUNNING and absf(float(gs.get("live_watts", 0.0)) - 900.0) < 1.0)
	var ac := GraphAcLoad.compute_watts_offline(model, false)
	_check("gift station: the AC load reads the kettle's watts", absf(float(ac) - 900.0) < 1.0, str(ac))
	gs["gift_water_lph"] = 0.0
	gs["gift_food_kgph"] = 0.0
	gs["gift_watts"] = 0.0
	model.update_item("g", {"specs": gs})
	var w0 := _tank_level(model, "w")
	engine.simulate_step_for_test(1.25, 0.25)
	_check("gift station: no gifts, no draw", absf(_tank_level(model, "w") - w0) < 1e-6)


func _test_processor_power_gating() -> void:
	# Force unpowered → nothing moves.
	var g0 := _build_pump_graph(true)
	g0["engine"].power_available_override = 0
	g0["engine"].simulate_step_for_test(0.0, 0.0)
	g0["engine"].simulate_step_for_test(24.0, 24.0)
	_check("override 0: pump idle", _tank_level(g0["model"], "dst") < 0.001,
		"dst=%.4f" % _tank_level(g0["model"], "dst"))

	# Force powered → 10 L/h × 24 h = 240 L into 500 L → 0.48.
	var g1 := _build_pump_graph(true)
	g1["engine"].power_available_override = 1
	g1["engine"].simulate_step_for_test(0.0, 0.0)
	g1["engine"].simulate_step_for_test(24.0, 24.0)
	var lvl := _tank_level(g1["model"], "dst")
	_check("override 1: pump fills dest ~0.48", absf(lvl - 0.48) < 0.02, "dst=%.4f" % lvl)

	# Default auto with no host/SolarUI → FAIL CLOSED (the audited bug).
	var g2 := _build_pump_graph(true)
	g2["engine"].simulate_step_for_test(0.0, 0.0)
	g2["engine"].simulate_step_for_test(24.0, 24.0)
	_check("no power authority: fail closed", _tank_level(g2["model"], "dst") < 0.001,
		"dst=%.4f" % _tank_level(g2["model"], "dst"))


## AC wires stored load→source (common with top/bottom compound ports) must
## still power the processor — presence is undirected after flatten.
func _test_ac_power_wire_bidirectional() -> void:
	var g := _build_pump_graph(true)
	# Flip the AC edge so power_in is the SOURCE (reverse drag).
	g["model"].remove_connection("c_pwr")
	g["model"].add_connection({
		"id": "c_pwr_rev", "polarity": "ac",
		"source_item_id": "pump", "source_handle_id": "power_in",
		"target_item_id": "ctrl", "target_handle_id": "acOutput",
	})
	g["engine"].power_available_override = 1
	g["engine"].simulate_step_for_test(0.0, 0.0)
	g["engine"].simulate_step_for_test(24.0, 24.0)
	var lvl := _tank_level(g["model"], "dst")
	_check("reverse AC wire: pump still runs", absf(lvl - 0.48) < 0.02, "dst=%.4f" % lvl)
	var s: Dictionary = g["model"].get_item("pump").get("specs", {}) as Dictionary
	_check("reverse AC wire: not NO_POWER",
		str(s.get("node_state_reason", "")) != GraphNodeState.REASON_NO_POWER,
		"state=%s reason=%s" % [str(s.get("node_state", "")), str(s.get("node_state_reason", ""))])


## Compound AC out port → processor power_in (both orientations) after portal flatten.
func _test_ac_power_through_compound() -> void:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "src", "type": "resource", "scope_id": "root",
		"specs": {"resource_kind": "water", "capacity_qty": 1000.0, "level": 1.0},
	})
	model.add_item({
		"id": "dst", "type": "resource", "scope_id": "root",
		"specs": {"resource_kind": "water", "capacity_qty": 500.0, "level": 0.0},
	})
	model.add_item({
		"id": "inv", "type": "controller", "scope_id": "root",
		"specs": {"name": "Inverter"},
	})
	model.add_item({
		"id": "pump", "type": "processor", "scope_id": "root",
		"specs": {
			"name": "Pump", "watts": 500.0, "energy_source": "ac",
			"current_state": "on", "requested_state": "on",
			"inputs": [{"kind": "water", "rate": 10.0, "unit": "L/h"}],
			"outputs": [{"kind": "water", "rate": 10.0, "unit": "L/h"}],
		},
	})
	# Wrap inverter in a transparent compound with promoted ac_out → acOutput.
	model.add_item({
		"id": "grp", "type": "compound", "scope_id": "root",
		"child_scope_id": "scope_grp",
		"specs": {
			"compound_kind": "",
			"exposed_ports": [{
				"handle_id": "ac_out", "child_item_id": "inv",
				"child_handle_id": "acOutput", "direction": "out",
				"polarity": "ac", "kind": "",
			}],
		},
		"handles": [{"id": "ac_out", "polarity": "ac", "direction": "out", "rx": 0.5, "ry": 1.0}],
	})
	model.ensure_scope("scope_grp", "root", "grp", "grp")
	model.update_item("inv", {"scope_id": "scope_grp", "parent_compound_id": "grp"})

	model.add_connection({
		"id": "c_in", "polarity": "resource", "resource_type": "water", "scope_id": "root",
		"source_item_id": "src", "source_handle_id": "output",
		"target_item_id": "pump", "target_handle_id": "res_in_0",
	})
	model.add_connection({
		"id": "c_out", "polarity": "resource", "resource_type": "water", "scope_id": "root",
		"source_item_id": "pump", "source_handle_id": "res_out_0",
		"target_item_id": "dst", "target_handle_id": "input",
	})
	# Boundary wire: compound.ac_out → pump.power_in
	model.add_connection({
		"id": "c_pwr", "polarity": "ac", "scope_id": "root",
		"source_item_id": "grp", "source_handle_id": "ac_out",
		"target_item_id": "pump", "target_handle_id": "power_in",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(24.0, 24.0)
	var lvl := _tank_level(model, "dst")
	_check("compound AC out → pump runs", absf(lvl - 0.48) < 0.02, "dst=%.4f" % lvl)

	# Reverse orientation through the same portal.
	model.remove_connection("c_pwr")
	model.add_connection({
		"id": "c_pwr_rev", "polarity": "ac", "scope_id": "root",
		"source_item_id": "pump", "source_handle_id": "power_in",
		"target_item_id": "grp", "target_handle_id": "ac_out",
	})
	# Reset tanks + re-setup so the connection index rebuilds.
	var sp_src: Dictionary = (model.get_item("src").get("specs", {}) as Dictionary).duplicate(true)
	sp_src["level"] = 1.0
	model.update_item("src", {"specs": sp_src})
	var sp_dst: Dictionary = (model.get_item("dst").get("specs", {}) as Dictionary).duplicate(true)
	sp_dst["level"] = 0.0
	model.update_item("dst", {"specs": sp_dst})
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(24.0, 24.0)
	var lvl2 := _tank_level(model, "dst")
	_check("compound AC reverse wire → pump runs", absf(lvl2 - 0.48) < 0.02, "dst=%.4f" % lvl2)


func _test_unconnected_output_flagged() -> void:
	var g := _build_pump_graph(false)  # output port unwired
	g["engine"].power_available_override = 1
	g["engine"].simulate_step_for_test(0.0, 0.0)
	g["engine"].simulate_step_for_test(2.0, 2.0)
	var specs: Dictionary = g["model"].get_item("pump").get("specs", {}) as Dictionary
	var flagged: Array = specs.get("output_unconnected_kinds", []) as Array
	_check("unwired output flagged", flagged.has("water"), "flagged=%s" % str(flagged))
	_check("unwired output blocks flow", _tank_level(g["model"], "src") > 0.999,
		"src=%.4f" % _tank_level(g["model"], "src"))

	var g2 := _build_pump_graph(true)
	g2["engine"].power_available_override = 1
	g2["engine"].simulate_step_for_test(0.0, 0.0)
	g2["engine"].simulate_step_for_test(2.0, 2.0)
	var specs2: Dictionary = g2["model"].get_item("pump").get("specs", {}) as Dictionary
	var flagged2: Array = specs2.get("output_unconnected_kinds", []) as Array
	_check("wired output not flagged", flagged2.is_empty(), "flagged=%s" % str(flagged2))


## Continuous processors must now surface a concrete blocked state + reason
## instead of silently idling (the audited "silent return" bug).
func _test_node_state_reasons() -> void:
	# Unpowered pump → BLOCKED / no_power.
	var g0 := _build_pump_graph(true)
	g0["engine"].power_available_override = 0
	g0["engine"].simulate_step_for_test(0.0, 0.0)
	g0["engine"].simulate_step_for_test(1.0, 1.0)
	var s0: Dictionary = g0["model"].get_item("pump").get("specs", {}) as Dictionary
	_check("unpowered pump → BLOCKED", str(s0.get("node_state", "")) == GraphNodeState.BLOCKED,
		"state=%s" % str(s0.get("node_state", "")))
	_check("unpowered pump reason → no_power",
		str(s0.get("node_state_reason", "")) == GraphNodeState.REASON_NO_POWER,
		"reason=%s" % str(s0.get("node_state_reason", "")))

	# Powered + wired pump with a full source → RUNNING.
	var g1 := _build_pump_graph(true)
	g1["engine"].power_available_override = 1
	g1["engine"].simulate_step_for_test(0.0, 0.0)
	g1["engine"].simulate_step_for_test(1.0, 1.0)
	var s1: Dictionary = g1["model"].get_item("pump").get("specs", {}) as Dictionary
	_check("powered pump → RUNNING", str(s1.get("node_state", "")) == GraphNodeState.RUNNING,
		"state=%s" % str(s1.get("node_state", "")))

	# Unwired output → BLOCKED / output_unwired.
	var g2 := _build_pump_graph(false)
	g2["engine"].power_available_override = 1
	g2["engine"].simulate_step_for_test(0.0, 0.0)
	g2["engine"].simulate_step_for_test(1.0, 1.0)
	var s2: Dictionary = g2["model"].get_item("pump").get("specs", {}) as Dictionary
	_check("unwired output → BLOCKED", str(s2.get("node_state", "")) == GraphNodeState.BLOCKED,
		"state=%s" % str(s2.get("node_state", "")))
	_check("unwired output reason → output_unwired",
		str(s2.get("node_state_reason", "")) == GraphNodeState.REASON_OUTPUT_UNWIRED,
		"reason=%s" % str(s2.get("node_state_reason", "")))


func _test_habitat_node_state() -> void:
	# Empty water habitat → STARVED (unified state), still lists starved_kinds.
	var g := _build_habitat_graph(1, 0.0, 0.8)
	g["engine"].simulate_step_for_test(0.0, 0.0)
	g["engine"].simulate_step_for_test(1.0, 1.0)
	var s: Dictionary = g["model"].get_item("hab").get("specs", {}) as Dictionary
	_check("starved habitat → STARVED state",
		str(s.get("node_state", "")) == GraphNodeState.STARVED,
		"state=%s" % str(s.get("node_state", "")))

	# Fully-fed habitat → RUNNING.
	var g2 := _build_habitat_graph(1, 1.0, 0.8)
	g2["engine"].simulate_step_for_test(0.0, 0.0)
	g2["engine"].simulate_step_for_test(1.0, 1.0)
	var s2: Dictionary = g2["model"].get_item("hab").get("specs", {}) as Dictionary
	_check("fed habitat → RUNNING state",
		str(s2.get("node_state", "")) == GraphNodeState.RUNNING,
		"state=%s" % str(s2.get("node_state", "")))


## Phase 3: render_step is a pure function of time + injected AC availability,
## so a pre-render reproduces the live curve and gates on AC exactly.
func _test_render_step_determinism() -> void:
	# AC available across the render → same fill as the powered live run (~0.48).
	var g := _build_pump_graph(true)
	var eng = g["engine"]
	var steps := 24
	var dt := 1.0
	eng.render_step(0.0, 0.0, true)
	for i in range(1, steps + 1):
		eng.render_step(float(i) * dt, dt, true)
	var lvl := _tank_level(g["model"], "dst")
	_check("render_step AC-on fills dest ~0.48", absf(lvl - 0.48) < 0.03, "dst=%.4f" % lvl)

	# Same render with AC forced OFF → nothing moves (pump blocked).
	var g2 := _build_pump_graph(true)
	var eng2 = g2["engine"]
	eng2.render_step(0.0, 0.0, false)
	for i in range(1, steps + 1):
		eng2.render_step(float(i) * dt, dt, false)
	_check("render_step AC-off blocks fill", _tank_level(g2["model"], "dst") < 0.001,
		"dst=%.4f" % _tank_level(g2["model"], "dst"))

	# Determinism: a second identical render on a fresh graph matches the first.
	var g3 := _build_pump_graph(true)
	var eng3 = g3["engine"]
	eng3.render_step(0.0, 0.0, true)
	for i in range(1, steps + 1):
		eng3.render_step(float(i) * dt, dt, true)
	_check("render_step deterministic (repeatable)",
		absf(_tank_level(g3["model"], "dst") - lvl) < 1e-4,
		"a=%.5f b=%.5f" % [lvl, _tank_level(g3["model"], "dst")])

	# Scrub read: after rendering forward, seeking back reads a lower level.
	var mid := _tank_level_via_seek(eng, g["model"], 12.0, "dst")
	_check("seek_all_tanks reads mid-render level", mid > 0.001 and mid < lvl,
		"mid=%.4f full=%.4f" % [mid, lvl])


## GraphModel.struct_rev / user_rev / sim_writing — the keys the pre-render
## cache and the topology caches are valid against (CLAUDE.md "Sim pre-render
## + playback"). The property that matters: a whole simulated day of telemetry
## writes inside the sim-write bracket moves NEITHER counter, while one player
## edit outside it moves user_rev, and only a topology edit moves struct_rev.
func _test_model_revisions() -> void:
	var g := _build_pump_graph(true)
	var model = g["model"]
	var eng = g["engine"]
	var reasons: Array = []
	model.changed.connect(func(r: String) -> void: reasons.append(r))
	var u0 := int(model.user_rev)
	var s0 := int(model.struct_rev)
	model.sim_writing = true
	eng.render_step(0.0, 0.0, true)
	for i in range(1, 25):
		eng.render_step(float(i), 1.0, true)
	model.sim_writing = false
	_check("24 h of sim writes leave user_rev alone", int(model.user_rev) == u0,
		"%d -> %d" % [u0, int(model.user_rev)])
	_check("24 h of sim writes leave struct_rev alone", int(model.struct_rev) == s0,
		"%d -> %d" % [s0, int(model.struct_rev)])
	_check("sim writes did reach the model", reasons.has("update_item"))
	# A spec edit by the player: user_rev moves, struct_rev does not.
	var pump_id := "pump" if not model.get_item("pump").is_empty() else str((model.items[0] as Dictionary).get("id", ""))
	var sp: Dictionary = (model.get_item(pump_id).get("specs", {}) as Dictionary).duplicate(true)
	sp["name"] = "Renamed by the player"
	model.update_item(pump_id, {"specs": sp})
	_check("player spec edit bumps user_rev by one", int(model.user_rev) == u0 + 1,
		"%d" % int(model.user_rev))
	_check("player spec edit leaves struct_rev", int(model.struct_rev) == s0)
	# A scope move IS topology.
	model.update_item(pump_id, {"scope_id": "root"})
	_check("scope_id write bumps struct_rev", int(model.struct_rev) == s0 + 1)
	# Wiring: both.
	var u1 := int(model.user_rev)
	var s1 := int(model.struct_rev)
	model.add_connection({"scope_id": "root", "polarity": "resource", "resource_type": "water",
		"source_item_id": "src", "source_handle_id": "output",
		"target_item_id": "dst", "target_handle_id": "input", "id": "rev_probe_wire"})
	_check("add_connection bumps both", int(model.user_rev) == u1 + 1 and int(model.struct_rev) == s1 + 1,
		"u %d->%d s %d->%d" % [u1, int(model.user_rev), s1, int(model.struct_rev)])
	# Telemetry on a wire: never moves a counter, its own reason, value lands.
	var u2 := int(model.user_rev)
	var s2 := int(model.struct_rev)
	reasons.clear()
	model.stamp_connection_telemetry("rev_probe_wire", {"live_q_lps": 1.25, "needs_pump": true})
	_check("stamp_connection_telemetry moves no counter",
		int(model.user_rev) == u2 and int(model.struct_rev) == s2)
	_check("stamp_connection_telemetry emits conn_telemetry only",
		reasons == ["conn_telemetry"], str(reasons))
	_check("stamp_connection_telemetry wrote the value",
		absf(float(model.get_connection("rev_probe_wire").get("live_q_lps", 0.0)) - 1.25) < 1e-9
		and bool(model.get_connection("rev_probe_wire").get("needs_pump", false)))
	# update_connection: a telemetry-ish key is a user edit (user_rev only);
	# `severed` is topology.
	model.update_connection("rev_probe_wire", {"conduit_type": "hose"})
	_check("update_connection style key bumps user_rev only",
		int(model.user_rev) == u2 + 1 and int(model.struct_rev) == s2)
	model.update_connection("rev_probe_wire", {"severed": true})
	_check("update_connection severed bumps struct_rev", int(model.struct_rev) == s2 + 1)
	model.remove_connection("rev_probe_wire")
	_check("remove_connection bumps struct_rev", int(model.struct_rev) == s2 + 2)
	# The engine's own conn stamps are change-gated: a second identical step
	# at the same state writes nothing new.
	reasons.clear()
	var u3 := int(model.user_rev)
	model.sim_writing = true
	eng.render_step(25.0, 1.0, true)
	model.sim_writing = false
	_check("sim step under the bracket still leaves user_rev", int(model.user_rev) == u3,
		"%d -> %d" % [u3, int(model.user_rev)])


## The replay substrate (Phase 2 of the pre-render plan): a truncated tank
## cache resumes from the cut, replay_at reads what the render wrote, and the
## engine's between-step state round-trips through its snapshot.
func _test_replay_truncate_and_snapshots() -> void:
	var g := _build_pump_graph(true)
	var eng = g["engine"]
	var model = g["model"]
	eng.render_step(0.0, 0.0, true)
	for i in range(1, 25):
		eng.render_step(float(i), 1.0, true)
	var at_12 := _tank_level_via_seek(eng, model, 12.0, "dst")
	var at_24 := _tank_level_via_seek(eng, model, 24.0, "dst")
	_check("render filled dst by 24 h", at_24 > at_12 + 0.05, "12h=%.4f 24h=%.4f" % [at_12, at_24])
	# replay_at == seek (plus the hydro refresh, a no-op on this graph).
	eng.replay_at(12.0)
	_check("replay_at reads the 12 h level exactly", _tank_level(model, "dst") == at_12,
		"replay=%.6f seek=%.6f" % [_tank_level(model, "dst"), at_12])
	# Truncate at 12 h: the timeline's last sample is the 12 h step, and a
	# seek past it extrapolates from there instead of reading the old 24 h.
	eng.truncate_timelines_after(12.0)
	var tl: ResourceTimeline = eng.get_timeline("dst")
	_check("truncate_timelines_after cut at 12 h", tl.last_step() == tl.step_of(12.0),
		"last=%d step12=%d" % [tl.last_step(), tl.step_of(12.0)])
	_check("level at the cut unchanged", tl.level_at(12.0) == at_12)
	# Live stepping resumes from the cut and lands where the render did (the
	# same deterministic step), so a dropped range costs nothing but time.
	eng.render_step(12.0, 0.0, true)
	for i in range(13, 25):
		eng.render_step(float(i), 1.0, true)
	_check("re-render from the cut reproduces 24 h", absf(_tank_level(model, "dst") - at_24) < 1e-6,
		"again=%.6f first=%.6f" % [_tank_level(model, "dst"), at_24])
	# Internal state snapshot round trip.
	eng.set_habitat_demand("probe_hab", {"water": 3.0})
	eng.set_scope_ac_available("camp_1", false)
	var snap: Dictionary = eng.internal_state_snapshot()
	eng.set_habitat_demand("probe_hab", {"water": 9.0})
	eng.set_scope_ac_available("camp_1", true)
	eng.restore_internal_state(snap)
	var hd: Dictionary = eng._habitat_demand
	_check("internal snapshot restores habitat demand",
		absf(float((hd.get("probe_hab", {}) as Dictionary).get("water", 0.0)) - 3.0) < 1e-9, str(hd))
	_check("internal snapshot restores scope AC", eng._scope_ac_available.get("camp_1", true) == false)
	# Conn-flow snapshot round trip drives the wire animation on replay.
	var flows: Dictionary = eng.conn_flow_snapshot()
	var any_active := false
	for cid in flows:
		if bool((flows[cid] as Dictionary).get("active", false)):
			any_active = true
	_check("pump graph has an active wire flow to snapshot", any_active, str(flows))
	eng.apply_conn_flow_snapshot({})
	var cleared := true
	for cid in flows:
		if bool(eng.get_connection_flow(str(cid)).get("active", false)):
			cleared = false
	_check("empty conn snapshot clears the flows", cleared)
	eng.apply_conn_flow_snapshot(flows)
	var same := true
	for cid in flows:
		var a: Dictionary = flows[cid]
		var b: Dictionary = eng.get_connection_flow(str(cid))
		if absf(float(a.get("rate", 0.0)) - float(b.get("rate", 0.0))) > 1e-9 \
				or bool(a.get("active", false)) != bool(b.get("active", false)):
			same = false
	_check("conn snapshot round-trips", same)


## SimRenderCache: ranges, keyframes (full then sparse), composed apply,
## truncation at the playhead, the energy-timeline guard.
func _test_sim_render_cache() -> void:
	var cache = SimRenderCacheScript.new()
	var g := _build_pump_graph(true)
	var eng = g["engine"]
	var model = g["model"]
	_check("cache starts empty", cache.is_empty() and not cache.covers(0.0))
	cache.begin_range(0.0, 7, 5.0)
	eng.render_step(0.0, 0.0, true)
	cache.capture(model, eng.conn_flow_snapshot(), 0.0)
	_check("first keyframe is full", bool((cache.keyframes[0] as Dictionary)["full"]))
	var pump0: Dictionary = model.get_item("pump").get("specs", {}) as Dictionary
	_check("pump has no node_state before the first step", not pump0.has("node_state")
		or str(pump0.get("node_state", "")).is_empty())
	# Keyframe 1: the engine's own node_state write ("running") plus a probe
	# key the engine never touches. Keyframe 2: the probe moves on.
	var sp: Dictionary = (model.get_item("pump").get("specs", {}) as Dictionary).duplicate(true)
	sp["probe_flag"] = 1
	model.update_item("pump", {"specs": sp})
	eng.render_step(1.0, 1.0, true)
	cache.capture(model, eng.conn_flow_snapshot(), 1.0)
	var kf1: Dictionary = cache.keyframes[1]
	_check("second keyframe is sparse", not bool(kf1["full"]))
	var kf1_pump: Dictionary = (kf1["items"] as Dictionary).get("pump", {}) as Dictionary
	_check("sparse keyframe carries the changed keys only",
		kf1_pump.has("probe_flag") and kf1_pump.has("node_state") and not kf1_pump.has("name"),
		str(kf1["items"]))
	var state_1 := str((model.get_item("pump").get("specs", {}) as Dictionary).get("node_state", ""))
	_check("engine wrote a node_state at step 1", not state_1.is_empty())
	sp = (model.get_item("pump").get("specs", {}) as Dictionary).duplicate(true)
	sp["probe_flag"] = 2
	model.update_item("pump", {"specs": sp})
	eng.render_step(2.0, 1.0, true)
	cache.capture(model, eng.conn_flow_snapshot(), 2.0)
	_check("range grew with the captures", cache.covers(2.0) and not cache.covers(2.5),
		str(cache.ranges))
	# Apply backwards: at 0.5 the probe is gone AND the node_state the engine
	# only started writing at step 1 is gone too (the erase rule).
	cache.apply_at(model, eng, 0.5)
	var at_half: Dictionary = model.get_item("pump").get("specs", {}) as Dictionary
	_check("apply_at 0.5 erases keys the range introduced later",
		not at_half.has("probe_flag") and not at_half.has("node_state"), str(at_half.keys()))
	cache.apply_at(model, eng, 1.5)
	var at_15: Dictionary = model.get_item("pump").get("specs", {}) as Dictionary
	_check("apply_at 1.5 composes through keyframe 1",
		int(at_15.get("probe_flag", 0)) == 1 and str(at_15.get("node_state", "")) == state_1,
		str(at_15.get("probe_flag")) + " " + str(at_15.get("node_state")))
	cache.apply_at(model, eng, 2.0)
	_check("apply_at 2.0 reaches keyframe 2 (incremental)",
		int((model.get_item("pump").get("specs", {}) as Dictionary).get("probe_flag", 0)) == 2)
	# Timeline tanks are NOT in keyframes (the seek owns them); deficit tanks are.
	var kf0_items: Dictionary = (cache.keyframes[0] as Dictionary)["items"]
	_check("timeline tank level stays out of keyframes",
		not (kf0_items.get("dst", {}) as Dictionary).has("level"), str(kf0_items.get("dst", {})))
	_check("keyframe key rule: live_* excluded, node_state kept, tank level excluded on timeline tanks",
		not SimRenderCacheScript.keyframe_key("live_q_lps", false)
		and SimRenderCacheScript.keyframe_key("node_state", false)
		and not SimRenderCacheScript.keyframe_key("level", true)
		and SimRenderCacheScript.keyframe_key("level", false))
	# Truncate at 1.2: keyframe 2 goes, the range ends at 1.2.
	_check("truncate_after reports a change", cache.truncate_after(1.2))
	_check("truncate dropped keyframes past the cut", cache.keyframe_count() == 2)
	_check("range ends at the cut", cache.covers(1.2) and not cache.covers(1.5))
	# A range starting after the cut is dropped whole.
	cache.begin_range(5.0, 8, 4.0)
	cache.extend_range(6.0)
	_check("two ranges", cache.ranges.size() == 2)
	cache.truncate_after(3.0)
	_check("later range dropped whole, earlier kept", cache.ranges.size() == 1 and cache.covers(1.0))
	# Energy-timeline guard: a re-anchored timeline drops the cache.
	var et := EnergyTimeline.new()
	et.configure(16.0, 0.95, 0.95, 1.6)
	et.init_anchor(0.0, 5.0, 0.0, 0.0, 0.0)
	cache.begin_range(0.0, 9, 5.0)
	cache.extend_range(1.0)
	_check("guard passes while the anchor SOC holds", not cache.verify_energy_timeline(et) and cache.covers(0.5))
	et.clear()
	et.init_anchor(0.0, 9.0, 0.0, 0.0, 0.0)
	_check("guard drops the cache when the timeline was re-anchored",
		cache.verify_energy_timeline(et) and cache.is_empty())


func _tank_level_via_seek(engine, model, abs_h: float, tank_id: String) -> float:
	engine.seek_all_tanks(abs_h)
	return _tank_level(model, tank_id)


## Powered processors must NOT carry a phantom "electric" resource input (which
## created a 3rd input port and shifted the real resource ports). Auto-inserted
## electric inputs are stripped and saved wires remapped on load.
## A switched-OFF processor is never "blocked": READY when powered + fed
## ("plugged in, ready"), IDLE otherwise. Only RUNNING moves resources.
func _test_processor_ready_idle() -> void:
	# OFF + powered + fed → READY, moves nothing.
	var g := _build_pump_graph(true)
	g["engine"].power_available_override = 1
	var sp: Dictionary = (g["model"].get_item("pump").get("specs", {}) as Dictionary).duplicate(true)
	sp["requested_state"] = "off"
	g["model"].update_item("pump", {"specs": sp})
	g["engine"].simulate_step_for_test(0.0, 0.0)
	g["engine"].simulate_step_for_test(1.0, 1.0)
	var s: Dictionary = g["model"].get_item("pump").get("specs", {})
	_check("off + powered + fed → READY", str(s.get("node_state", "")) == GraphNodeState.READY,
		"state=%s" % str(s.get("node_state", "")))
	_check("READY moves nothing", _tank_level(g["model"], "dst") < 0.001,
		"dst=%.4f" % _tank_level(g["model"], "dst"))

	# OFF + unpowered → IDLE (not blocked — it isn't trying to run).
	var g2 := _build_pump_graph(true)
	g2["engine"].power_available_override = 0
	var sp2: Dictionary = (g2["model"].get_item("pump").get("specs", {}) as Dictionary).duplicate(true)
	sp2["requested_state"] = "off"
	g2["model"].update_item("pump", {"specs": sp2})
	g2["engine"].simulate_step_for_test(0.0, 0.0)
	g2["engine"].simulate_step_for_test(1.0, 1.0)
	var s2: Dictionary = g2["model"].get_item("pump").get("specs", {})
	_check("off + unpowered → IDLE", str(s2.get("node_state", "")) == GraphNodeState.IDLE,
		"state=%s" % str(s2.get("node_state", "")))


## A RUNNING processor draws its watts into the AC load total (→ battery drains);
## anything else draws 0. This is the coupling that was missing (continuous
## processors previously always returned 0 W).
func _test_graph_ac_load_running_draws() -> void:
	var model = GraphModelScript.new()
	model.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Ctrl"}})
	model.add_item({"id": "proc", "type": "processor", "specs": {
		"name": "Reactor", "watts": 1200.0, "energy_source": "ac",
		"node_state": GraphNodeState.RUNNING,
	}})
	model.add_connection({
		"id": "c_pwr", "polarity": "ac",
		"source_item_id": "ctrl", "source_handle_id": "acOutput",
		"target_item_id": "proc", "target_handle_id": "power_in",
	})
	var w := GraphAcLoad.compute_watts(model, self)
	_check("RUNNING processor draws its watts", absf(w - 1200.0) < 1.0, "w=%.1f" % w)

	var sp := (model.get_item("proc").get("specs", {}) as Dictionary).duplicate(true)
	sp["node_state"] = GraphNodeState.READY
	model.update_item("proc", {"specs": sp})
	_check("READY processor draws 0", GraphAcLoad.compute_watts(model, self) < 1.0,
		"w=%.1f" % GraphAcLoad.compute_watts(model, self))

	sp = (model.get_item("proc").get("specs", {}) as Dictionary).duplicate(true)
	sp["node_state"] = GraphNodeState.RUNNING
	sp["watts"] = 36.0
	sp["live_watts"] = 50.0
	sp["energy_curve"] = "cold_water"
	model.update_item("proc", {"specs": sp})
	var cold_w := GraphAcLoad.compute_watts(model, self)
	_check("RUNNING live_watts replaces the nameplate", absf(cold_w - 50.0) < 1.0, "w=%.1f" % cold_w)
	var at_25 := ComponentPresetsScript.specific_energy_at_temp(1.2, 25.0, 0.0)
	var at_5 := ComponentPresetsScript.specific_energy_at_temp(1.2, 5.0, 0.0)
	_check("RO nameplate at 25 C", absf(at_25 - 1.2) < 0.001, "wh=%.3f" % at_25)
	_check("colder feed costs more", at_5 > at_25 + 0.1, "wh=%.3f" % at_5)
	var floored := ComponentPresetsScript.specific_energy_at_temp(1.0, -40.0, 5.0)
	_check("the curve respects the floor", absf(floored - 5.0) < 0.001, "wh=%.3f" % floored)


func _test_biochar_electric_input_fix() -> void:
	var model = GraphModelScript.new()
	# A SAVED graph where the old migration inserted electric(W) at index 0 and
	# biomass was therefore wired to res_in_1.
	var data := {
		"version": 5,
		"items": [
			{"id": "biomass_src", "type": "resource",
				"specs": {"resource_kind": "biomass", "capacity_qty": 100.0, "level": 1.0}},
			{"id": "reactor", "type": "processor", "specs": {
				"name": "Biochar Reactor", "watts": 1200.0, "energy_source": "ac",
				"inputs": [
					{"kind": "electric", "rate": 1200.0, "unit": "W", "mode": "continuous"},
					{"kind": "biomass", "rate": 8.0, "unit": "kg/h"},
				],
				"outputs": [{"kind": "biochar", "rate": 2.5, "unit": "kg/h"}],
			}},
		],
		"connections": [
			{"id": "c_bio", "polarity": "resource", "resource_type": "biomass",
				"source_item_id": "biomass_src", "source_handle_id": "output",
				"target_item_id": "reactor", "target_handle_id": "res_in_1"},
		],
	}
	model.deserialize(data)
	var ins: Array = (model.get_item("reactor").get("specs", {}) as Dictionary).get("inputs", []) as Array
	var has_electric := false
	for inp: Variant in ins:
		if str((inp as Dictionary).get("kind", "")) == "electric":
			has_electric = true
	_check("biochar: electric input stripped", not has_electric, "inputs=%s" % str(ins))
	_check("biochar: biomass is sole input at index 0",
		ins.size() == 1 and str((ins[0] as Dictionary).get("kind", "")) == "biomass",
		"inputs=%s" % str(ins))
	var conn := model.get_connection("c_bio")
	_check("biochar: saved biomass wire remapped res_in_1 → res_in_0",
		str(conn.get("target_handle_id", "")) == "res_in_0",
		"handle=%s" % str(conn.get("target_handle_id", "")))


func _test_biodigester_resource_kinds() -> void:
	_check("biogas kind registered", ResourceKindsScript.has_kind("biogas"))
	_check("liquid_fertilizer kind registered", ResourceKindsScript.has_kind("liquid_fertilizer"))
	_check("food_waste kind registered", ResourceKindsScript.has_kind("food_waste"))
	_check("manure kind registered", ResourceKindsScript.has_kind("manure"))
	_check("biogas wire compat", ResourceKindsScript.kinds_compatible("biogas", "biogas"))
	_check("liquid fertilizer compat",
			ResourceKindsScript.kinds_compatible("liquid_fertilizer", "fertilizer_effluent"))
	_check("biomass/blackwater distinct",
			not ResourceKindsScript.kinds_compatible("biomass", "blackwater"))
	_check("food_waste/manure distinct",
			not ResourceKindsScript.kinds_compatible("food_waste", "manure"))
	_check("food_waste alias kitchen_waste",
			ResourceKindsScript.kinds_compatible("food_waste", "kitchen_waste"))


## Woodgas fuel tank → DC generator processor (dc_electricity output, kW
## derived from fuel throughput) → battery, wired via the +/- ports straight
## to the battery's positive/negative handles. `fuel_qty` is the fuel tank's
## total capacity (kept small in the depletion test so a 1h step drains it).
func _build_dc_generator_graph(fuel_qty: float = 1000.0, wire_dc: bool = true) -> Dictionary:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "fuel", "type": "resource", "x": -200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Woodgas", "resource_kind": "woodgas",
			"capacity_qty": fuel_qty, "capacity_unit": "m³", "level": 1.0,
		},
	})
	model.add_item({
		"id": "gen", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 140.0,
		"specs": {
			"name": "Woodgas DC Generator", "watts": 0.0, "energy_source": "",
			"efficiency": 0.85, "energy_wh_per_unit": 1000.0,
			"current_output_kw": 0.0, "requested_state": "on",
			"inputs": [{"kind": "woodgas", "rate": 3.0, "unit": "m³/h"}],
			"outputs": [{"kind": "dc_electricity", "rate": 3.0, "unit": "kW"}],
		},
	})
	model.add_item({
		"id": "batt", "type": "battery", "x": 200.0, "y": 0.0,
		"width": 128.0, "height": 172.0,
		"specs": {"name": "Battery", "kwh": 10.0, "soc": 0.5},
	})
	model.add_connection({
		"id": "c_fuel", "polarity": "resource", "resource_type": "woodgas",
		"source_item_id": "fuel", "source_handle_id": "output",
		"target_item_id": "gen", "target_handle_id": "res_in_0",
	})
	if wire_dc:
		model.add_connection({
			"id": "c_pos", "polarity": "positive",
			"source_item_id": "gen", "source_handle_id": "res_out_0_pos",
			"target_item_id": "batt", "target_handle_id": "positive",
		})
		model.add_connection({
			"id": "c_neg", "polarity": "negative",
			"source_item_id": "gen", "source_handle_id": "res_out_0_neg",
			"target_item_id": "batt", "target_handle_id": "negative",
		})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	# Passive processors still hit the generic host==null power gate in
	# _processor_has_power — force it powered like the AC pump tests do.
	engine.power_available_override = 1
	return {"model": model, "engine": engine}


func _test_dc_electricity_port_topology() -> void:
	var handles: Array = GraphHubPortsScript.default_resource_handles("dc_electricity")
	_check("dc_electricity tank has 2 ports", handles.size() == 2, "got %d" % handles.size())
	var pols: Array = []
	for h: Dictionary in handles:
		pols.append(str(h.get("polarity", "")))
	_check("dc_electricity ports are positive/negative",
		pols.has("positive") and pols.has("negative"), "pols=%s" % str(pols))
	_check("water tank still gets the generic in/out pair",
		GraphHubPortsScript.default_resource_handles("water").size() == 2)
	var water_handles: Array = GraphHubPortsScript.default_resource_handles("water")
	var water_pols: Array = []
	for h2: Dictionary in water_handles:
		water_pols.append(str(h2.get("polarity", "")))
	_check("water tank ports stay polarity=resource",
		water_pols == ["resource", "resource"], "pols=%s" % str(water_pols))

	var gen_item := {
		"type": "processor",
		"specs": {
			"energy_source": "", "watts": 0.0,
			"inputs": [], "outputs": [{"kind": "dc_electricity", "rate": 3.0}],
		},
	}
	var resolved: Array = GraphPortServiceScript.resolved_handles(gen_item, {})
	var dc_ids: Array = []
	for h3: Dictionary in resolved:
		dc_ids.append(str(h3.get("id", "")))
	_check("processor dc_electricity output → 2 ports (pos/neg)",
		dc_ids.has("res_out_0_pos") and dc_ids.has("res_out_0_neg") and not dc_ids.has("res_out_0"),
		"ids=%s" % str(dc_ids))


func _test_dc_generator_output_telemetry() -> void:
	# Small fuel tank (== one hour's post-efficiency consumption) so the
	# second step finds it empty.
	var g := _build_dc_generator_graph(2.55, true)
	var model = g["model"]
	var engine = g["engine"]
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var gen_specs: Dictionary = model.get_item("gen").get("specs", {}) as Dictionary
	# 3.0 m³/h fuel × 0.85 efficiency × 1000 Wh/m³ / 1000 = 2.55 kW.
	_check("dc generator current_output_kw ~2.55 while fed",
		absf(float(gen_specs.get("current_output_kw", 0.0)) - 2.55) < 0.02,
		"kw=%.3f" % float(gen_specs.get("current_output_kw", 0.0)))
	_check("dc generator RUNNING while fed",
		str(gen_specs.get("node_state", "")) == GraphNodeState.RUNNING,
		"state=%s" % str(gen_specs.get("node_state", "")))

	# Second step: fuel tank now empty → BLOCKED, telemetry drops to 0.
	engine.simulate_step_for_test(2.0, 1.0)
	var gen_specs2: Dictionary = model.get_item("gen").get("specs", {}) as Dictionary
	_check("dc generator current_output_kw → 0 once fuel runs out",
		float(gen_specs2.get("current_output_kw", 0.0)) < 0.001,
		"kw=%.3f" % float(gen_specs2.get("current_output_kw", 0.0)))
	_check("dc generator BLOCKED once fuel runs out",
		str(gen_specs2.get("node_state", "")) == GraphNodeState.BLOCKED,
		"state=%s" % str(gen_specs2.get("node_state", "")))


## A reactor that stamped its gas's heating value (a TC Process Lab run's
## summary) runs the generator by it: 10 MJ/Nm³ pyrolysis gas against the
## 5 MJ/Nm³ producer gas the preset's 1000 Wh/m³ was set for → twice the kW,
## looking through the woodgas tank between them.
func _test_dc_generator_gas_lhv() -> void:
	var g := _build_dc_generator_graph(1000.0, true)
	var model = g["model"]
	var engine = g["engine"]
	model.add_item({"id": "reactor", "type": "processor", "x": -400.0, "y": 0.0, "width": 150.0, "height": 140.0,
		"specs": {"name": "Biochar Reactor", "gas_lhv_mj_nm3": 10.0, "requested_state": "off",
			"inputs": [], "outputs": [{"kind": "woodgas", "rate": 0.0, "unit": "m³/h"}]}})
	model.add_connection({"id": "c_gas", "polarity": "resource", "resource_type": "woodgas",
		"source_item_id": "reactor", "source_handle_id": "res_out_0",
		"target_item_id": "fuel", "target_handle_id": "input"})
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var kw := float((model.get_item("gen").get("specs", {}) as Dictionary).get("current_output_kw", 0.0))
	_check("the generator runs by the wired gas's heating value (10 MJ/Nm³ → 5.1 kW)", absf(kw - 5.1) < 0.05, "kw=%.3f" % kw)


func _test_dc_power_wiring_trace() -> void:
	# Directly wired to the battery.
	var g := _build_dc_generator_graph(1000.0, true)
	g["engine"].simulate_step_for_test(0.0, 0.0)
	g["engine"].simulate_step_for_test(1.0, 1.0)
	var kw := DcPowerWiringScript.sum_graph_dc_generation_kw(g["model"])
	_check("wired dc generator counted in graph aggregation",
		absf(kw - 2.55) < 0.02, "kw=%.3f" % kw)

	# Same generator, DC ports left unwired: telemetry still computes (fuel
	# gating doesn't care about downstream wiring), but the aggregator must
	# gate on "actually reaches a battery" and report 0.
	var g2 := _build_dc_generator_graph(1000.0, false)
	g2["engine"].simulate_step_for_test(0.0, 0.0)
	g2["engine"].simulate_step_for_test(1.0, 1.0)
	var kw2 := DcPowerWiringScript.sum_graph_dc_generation_kw(g2["model"])
	_check("unwired dc generator not counted", kw2 < 0.001, "kw=%.3f" % kw2)

	# One-hop through a controller's pvPositive/pvNegative → batteryPositive/
	# batteryNegative, mirroring how a real charge controller passes PV
	# power through to the battery side.
	var model3 = GraphModelScript.new()
	model3.add_item({"id": "gen", "type": "processor", "specs": {
		"energy_source": "", "current_output_kw": 1.8,
		"outputs": [{"kind": "dc_electricity", "rate": 3.0}],
	}})
	model3.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Ctrl"}})
	model3.add_item({"id": "batt", "type": "battery", "specs": {"name": "Battery", "kwh": 10.0}})
	model3.add_connection({
		"id": "c1", "polarity": "positive",
		"source_item_id": "gen", "source_handle_id": "res_out_0_pos",
		"target_item_id": "ctrl", "target_handle_id": "pvPositive",
	})
	model3.add_connection({
		"id": "c2", "polarity": "negative",
		"source_item_id": "gen", "source_handle_id": "res_out_0_neg",
		"target_item_id": "ctrl", "target_handle_id": "pvNegative",
	})
	model3.add_connection({
		"id": "c3", "polarity": "positive",
		"source_item_id": "ctrl", "source_handle_id": "batteryPositive",
		"target_item_id": "batt", "target_handle_id": "positive",
	})
	model3.add_connection({
		"id": "c4", "polarity": "negative",
		"source_item_id": "ctrl", "source_handle_id": "batteryNegative",
		"target_item_id": "batt", "target_handle_id": "negative",
	})
	var kw3 := DcPowerWiringScript.sum_graph_dc_generation_kw(model3)
	_check("dc generator through a controller counted",
		absf(kw3 - 1.8) < 0.001, "kw=%.3f" % kw3)

	# A turbine wired to the controller's BATTERY terminal (the bank bus — the
	# Mt Vernon PowerSpout + siphon wiring): the batteries share that terminal,
	# so the generation reaches them. This dead-ended before, and the battery
	# never charged from hydro.
	var model3b = GraphModelScript.new()
	model3b.add_item({"id": "gen", "type": "processor", "specs": {
		"energy_source": "", "current_output_kw": 0.288,
		"outputs": [{"kind": "water", "rate": 0.0}, {"kind": "dc_electricity", "rate": 0.288}],
	}})
	model3b.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Ctrl"}})
	model3b.add_item({"id": "batt", "type": "battery", "specs": {"name": "Battery", "kwh": 2.56}})
	model3b.add_connection({"id": "b1", "polarity": "positive",
		"source_item_id": "gen", "source_handle_id": "res_out_1_pos",
		"target_item_id": "ctrl", "target_handle_id": "batteryPositive"})
	model3b.add_connection({"id": "b2", "polarity": "negative",
		"source_item_id": "gen", "source_handle_id": "res_out_1_neg",
		"target_item_id": "ctrl", "target_handle_id": "batteryNegative"})
	model3b.add_connection({"id": "b3", "polarity": "positive",
		"source_item_id": "batt", "source_handle_id": "positive",
		"target_item_id": "ctrl", "target_handle_id": "batteryPositive"})
	model3b.add_connection({"id": "b4", "polarity": "negative",
		"source_item_id": "batt", "source_handle_id": "negative",
		"target_item_id": "ctrl", "target_handle_id": "batteryNegative"})
	var kw3b := DcPowerWiringScript.sum_graph_dc_generation_kw(model3b)
	_check("dc generator on a controller's battery terminal reaches the bank",
		absf(kw3b - 0.288) < 0.001, "kw=%.3f" % kw3b)
	# Same wiring with no battery on that terminal: still nothing to charge.
	model3b.remove_connection("b3")
	model3b.remove_connection("b4")
	var kw3c := DcPowerWiringScript.sum_graph_dc_generation_kw(model3b)
	_check("controller battery terminal with no bank counts nothing",
		kw3c < 0.001, "kw=%.3f" % kw3c)

	# One-hop through a dc_electricity-kind DC bus/combiner tank (fan-out —
	# continues from the tank's other port).
	var model4 = GraphModelScript.new()
	model4.add_item({"id": "gen", "type": "processor", "specs": {
		"energy_source": "", "current_output_kw": 0.9,
		"outputs": [{"kind": "dc_electricity", "rate": 3.0}],
	}})
	model4.add_item({"id": "bus", "type": "resource", "specs": {
		"name": "DC Bus", "resource_kind": "dc_electricity",
	}})
	model4.add_item({"id": "batt", "type": "battery", "specs": {"name": "Battery", "kwh": 10.0}})
	model4.add_connection({
		"id": "c1", "polarity": "positive",
		"source_item_id": "gen", "source_handle_id": "res_out_0_pos",
		"target_item_id": "bus", "target_handle_id": "positive",
	})
	model4.add_connection({
		"id": "c2", "polarity": "negative",
		"source_item_id": "gen", "source_handle_id": "res_out_0_neg",
		"target_item_id": "bus", "target_handle_id": "negative",
	})
	model4.add_connection({
		"id": "c3", "polarity": "positive",
		"source_item_id": "bus", "source_handle_id": "positive",
		"target_item_id": "batt", "target_handle_id": "positive",
	})
	model4.add_connection({
		"id": "c4", "polarity": "negative",
		"source_item_id": "bus", "source_handle_id": "negative",
		"target_item_id": "batt", "target_handle_id": "negative",
	})
	var kw4 := DcPowerWiringScript.sum_graph_dc_generation_kw(model4)
	_check("dc generator through a dc_electricity bus tank counted",
		absf(kw4 - 0.9) < 0.001, "kw=%.3f" % kw4)


func _test_dc_direct_charge_migration() -> void:
	# Old-format save: dc_direct_charge/dc_output_kw flat mechanism, no
	# dc_electricity output entry yet.
	var specs := {
		"name": "48VDC Generator", "watts": 0.0, "energy_source": "",
		"efficiency": 0.85, "energy_wh_per_unit": 0.0,
		"dc_direct_charge": true, "dc_output_kw": 3.0,
		"inputs": [{"kind": "woodgas", "rate": 3.0, "unit": "m³/h"}],
		"outputs": [],
	}
	ResourceKindsScript.new().migrate_processor_specs(specs)
	_check("migration clears dc_direct_charge", not bool(specs.get("dc_direct_charge", false)))
	_check("migration removes dc_output_kw", not specs.has("dc_output_kw"))
	var outs: Array = specs.get("outputs", []) as Array
	var dc_out: Dictionary = {}
	for o: Variant in outs:
		if o is Dictionary and str((o as Dictionary).get("kind", "")) == "dc_electricity":
			dc_out = o as Dictionary
	_check("migration adds a dc_electricity output entry", not dc_out.is_empty(),
		"outputs=%s" % str(outs))
	# Legacy peak = dc_output_kw * efficiency = 3.0 * 0.85 = 2.55 kW. New
	# formula = fuel_rate * efficiency * energy_wh_per_unit/1000, so
	# energy_wh_per_unit should back-derive to exactly 1000 Wh/m³.
	_check("migration back-derives energy_wh_per_unit to preserve peak kW",
		absf(float(specs.get("energy_wh_per_unit", 0.0)) - 1000.0) < 0.01,
		"wh_per_unit=%.2f" % float(specs.get("energy_wh_per_unit", 0.0)))

	# Idempotent: migrating an already-migrated spec doesn't double the output.
	ResourceKindsScript.new().migrate_processor_specs(specs)
	var outs2: Array = specs.get("outputs", []) as Array
	var dc_count := 0
	for o2: Variant in outs2:
		if o2 is Dictionary and str((o2 as Dictionary).get("kind", "")) == "dc_electricity":
			dc_count += 1
	_check("migration is idempotent (one dc_electricity entry)", dc_count == 1,
		"count=%d" % dc_count)

	# End-to-end: the migrated spec, run through the real engine, reproduces
	# the exact legacy peak.
	var model = GraphModelScript.new()
	model.add_item({
		"id": "fuel", "type": "resource",
		"specs": {"resource_kind": "woodgas", "capacity_qty": 1000.0, "level": 1.0},
	})
	var gen_specs3: Dictionary = specs.duplicate(true)
	gen_specs3["requested_state"] = "on"
	model.add_item({"id": "gen", "type": "processor", "specs": gen_specs3})
	model.add_connection({
		"id": "c_fuel", "polarity": "resource", "resource_type": "woodgas",
		"source_item_id": "fuel", "source_handle_id": "output",
		"target_item_id": "gen", "target_handle_id": "res_in_0",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var migrated_kw := float((model.get_item("gen").get("specs", {}) as Dictionary).get("current_output_kw", 0.0))
	_check("migrated generator reproduces legacy 2.55kW peak",
		absf(migrated_kw - 2.55) < 0.02, "kw=%.3f" % migrated_kw)


func _test_graph_wind_hydro_dc_aggregation() -> void:
	# Graph-only wind item (no scene_device_path) wired straight to a
	# battery's +/- ports, like a panel/wind item already does.
	var model = GraphModelScript.new()
	model.add_item({"id": "turbine", "type": "wind", "specs": {
		"name": "Turbine", "current_output_kw": 1.2,
	}})
	model.add_item({"id": "batt", "type": "battery", "specs": {"name": "Battery", "kwh": 10.0}})
	model.add_connection({
		"id": "c1", "polarity": "positive",
		"source_item_id": "turbine", "source_handle_id": "positive",
		"target_item_id": "batt", "target_handle_id": "positive",
	})
	model.add_connection({
		"id": "c2", "polarity": "negative",
		"source_item_id": "turbine", "source_handle_id": "negative",
		"target_item_id": "batt", "target_handle_id": "negative",
	})
	var kw := DcPowerWiringScript.sum_graph_dc_generation_kw(model)
	_check("graph-only wind wired to battery is counted",
		absf(kw - 1.2) < 0.001, "kw=%.3f" % kw)

	# Same turbine, but scene/HA-mirrored (scene_device_path set) — already
	# counted via SolarUI's real energy_sources group, so it must be excluded
	# here to avoid double-counting.
	var turbine_specs: Dictionary = (model.get_item("turbine").get("specs", {}) as Dictionary).duplicate(true)
	turbine_specs["scene_device_path"] = "/root/Main/SomeTurbine"
	model.update_item("turbine", {"specs": turbine_specs})
	var kw2 := DcPowerWiringScript.sum_graph_dc_generation_kw(model)
	_check("scene-mirrored wind excluded (double-count guard)", kw2 < 0.001, "kw=%.3f" % kw2)


func _test_gravity_jit_gate() -> void:
	# Uphill JIT without pump must block; with pump must flow.
	var model = GraphModelScript.new()
	model.add_item({
		"id": "hi", "type": "resource",
		"elevation_m": 10.0,
		"specs": {
			"resource_kind": "water", "capacity_qty": 100.0, "level": 1.0,
			"jit_outflow": true, "output_valve_open": true,
		},
	})
	model.add_item({
		"id": "lo", "type": "resource",
		"elevation_m": 20.0, # higher = uphill from hi
		"specs": {
			"resource_kind": "water", "capacity_qty": 100.0, "level": 0.0,
			"input_valve_open": true,
		},
	})
	model.add_connection({
		"id": "c1", "polarity": "resource", "resource_type": "water",
		"source_item_id": "hi", "source_handle_id": "output",
		"target_item_id": "lo", "target_handle_id": "input",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var lo1: Dictionary = model.get_item("lo").get("specs", {}) as Dictionary
	_check("gravity: uphill JIT without pump does not fill",
		float(lo1.get("level", 0.0)) < 0.001, "lvl=%.4f" % float(lo1.get("level", 0.0)))
	var conn1: Dictionary = model.get_connection("c1")
	_check("gravity: needs_pump flagged", bool(conn1.get("needs_pump", false)))

	# Same topology with pump on the connection.
	var model2 = GraphModelScript.new()
	model2.add_item({
		"id": "hi", "type": "resource",
		"elevation_m": 10.0,
		"specs": {
			"resource_kind": "water", "capacity_qty": 100.0, "level": 1.0,
			"jit_outflow": true, "output_valve_open": true,
		},
	})
	model2.add_item({
		"id": "lo", "type": "resource",
		"elevation_m": 20.0,
		"specs": {
			"resource_kind": "water", "capacity_qty": 100.0, "level": 0.0,
			"input_valve_open": true,
		},
	})
	model2.add_connection({
		"id": "c1", "polarity": "resource", "resource_type": "water",
		"source_item_id": "hi", "source_handle_id": "output",
		"target_item_id": "lo", "target_handle_id": "input",
		"pump": true,
	})
	var engine2 = ResourceFlowEngineScript.new()
	engine2.setup(model2, null)
	engine2.simulate_step_for_test(0.0, 0.0)
	engine2.simulate_step_for_test(1.0, 1.0)
	var lo2: Dictionary = model2.get_item("lo").get("specs", {}) as Dictionary
	_check("gravity: uphill JIT with pump does fill",
		float(lo2.get("level", 0.0)) > 0.01, "lvl=%.4f" % float(lo2.get("level", 0.0)))

	# Downhill without pump flows.
	var model3 = GraphModelScript.new()
	model3.add_item({
		"id": "hi", "type": "resource",
		"elevation_m": 30.0,
		"specs": {
			"resource_kind": "water", "capacity_qty": 100.0, "level": 1.0,
			"jit_outflow": true, "output_valve_open": true,
		},
	})
	model3.add_item({
		"id": "lo", "type": "resource",
		"elevation_m": 10.0,
		"specs": {
			"resource_kind": "water", "capacity_qty": 100.0, "level": 0.0,
			"input_valve_open": true,
		},
	})
	model3.add_connection({
		"id": "c1", "polarity": "resource", "resource_type": "water",
		"source_item_id": "hi", "source_handle_id": "output",
		"target_item_id": "lo", "target_handle_id": "input",
	})
	var engine3 = ResourceFlowEngineScript.new()
	engine3.setup(model3, null)
	engine3.simulate_step_for_test(0.0, 0.0)
	engine3.simulate_step_for_test(1.0, 1.0)
	var lo3: Dictionary = model3.get_item("lo").get("specs", {}) as Dictionary
	_check("gravity: downhill JIT free-flows",
		float(lo3.get("level", 0.0)) > 0.01, "lvl=%.4f" % float(lo3.get("level", 0.0)))


func _test_site_layout_seed_and_clamp() -> void:
	const GraphSiteLayoutScript := preload("res://system_graph/graph_site_layout.gd")
	var items: Array = [
		{"id": "a", "type": "panel", "x": 0.0, "y": 0.0, "specs": {"wmp": 400.0}},
		{"id": "b", "type": "resource", "x": 200.0, "y": 100.0, "specs": {"capacity_qty": 200.0}},
	]
	var n: int = GraphSiteLayoutScript.seed_site_from_freeform(items, 100.0)
	_check("site seed places unplaced items", n == 2, "n=%d" % n)
	_check("site seed wrote coords on a", GraphSiteLayoutScript.has_site_coords(items[0]))
	_check("site seed wrote coords on b", GraphSiteLayoutScript.has_site_coords(items[1]))
	var clamped: Vector2 = GraphSiteLayoutScript.clamp_to_soi(Vector2(500.0, 0.0), 100.0)
	_check("site clamp length ≈ radius", absf(clamped.length() - 100.0) < 0.01,
		"len=%.3f" % clamped.length())
	var fp: Vector2 = GraphSiteLayoutScript.physical_footprint_m(items[0])
	_check("panel footprint positive", fp.x > 0.1 and fp.y > 0.1, "fp=%s" % str(fp))
	# Screen size must grow with zoom-in / shrink with zoom-out (map-locked).
	# Use a large enough footprint that MIN_CHIP_PX doesn't floor both ends.
	var placed := {
		"id": "p", "type": "panel",
		"site_x_m": 0.0, "site_z_m": 0.0,
		"specs": {"footprint_w_m": 12.0, "footprint_d_m": 8.0},
	}
	var sz_out: Vector2 = GraphSiteLayoutScript.site_item_screen_size(placed, 1.0)
	var sz_in: Vector2 = GraphSiteLayoutScript.site_item_screen_size(placed, 4.0)
	_check("site screen size grows with zoom-in",
		sz_in.x > sz_out.x * 3.5 and sz_in.y > sz_out.y * 3.5,
		"out=%s in=%s" % [str(sz_out), str(sz_in)])
	var expect_in := 12.0 * GraphSiteLayoutScript.SOI_PX_PER_M * 4.0
	_check("site screen size = metres × 4 px/m × zoom",
		absf(sz_in.x - expect_in) < 0.01, "sz.x=%.3f expect=%.3f" % [sz_in.x, expect_in])
	var tiny := {
		"id": "t", "type": "panel",
		"site_x_m": 0.0, "site_z_m": 0.0,
		"specs": {"footprint_w_m": 0.4, "footprint_d_m": 0.2},
	}
	var hit_out: Vector2 = GraphSiteLayoutScript.site_item_hit_size(tiny, 0.05)
	_check("site hit size floors when draw tiny",
		hit_out.x >= GraphSiteLayoutScript.MIN_SITE_HIT_PX - 0.01,
		"hit=%s" % str(hit_out))
	var true_tiny: Vector2 = GraphSiteLayoutScript.true_footprint_screen_size(tiny, 0.05)
	_check("true footprint stays below hit floor when tiny",
		true_tiny.x < GraphSiteLayoutScript.MIN_SITE_HIT_PX,
		"true=%s" % str(true_tiny))
	var arr := {
		"id": "arr", "type": "compound",
		"specs": {
			"compound_kind": "array",
			"array_series": 4, "array_parallel": 2, "array_panel_units": 8,
		},
	}
	var arr_fp: Vector2 = GraphSiteLayoutScript.physical_footprint_m(arr)
	_check("array compound footprint scales with panel grid",
		arr_fp.x > 5.0 and arr_fp.y > 1.5, "fp=%s" % str(arr_fp))
	_check("array compound uses rectangular plan chip (elevation/default)",
		not GraphSiteLayoutScript.uses_circular_plan_chip(arr))
	_check("array compound uses circular magnifier in Site Plan",
		GraphSiteLayoutScript.uses_circular_plan_chip(arr, "site"))
	_check("resource always circular plan chip",
		GraphSiteLayoutScript.uses_circular_plan_chip({
			"type": "resource", "specs": {},
		}))
	# Hydro head derivation via elevation delta (pure math check).
	var intake_e := 120.0
	var turbine_e := 95.0
	var head := maxf(intake_e - turbine_e, 0.0)
	_check("hydro head from elevation delta", absf(head - 25.0) < 0.001, "head=%.2f" % head)


## Lab Test Inflow must raise pond stock while the world clock is frozen
## (Elev noon-lock / pause) — wall seconds × LAB_PAUSE_FILL_SCALE.
func _test_lab_sim_inflow_realtime_paused() -> void:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "pond", "type": "resource", "x": 0.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Pond", "resource_kind": "water", "pond_storage": true,
			"capacity_qty": 100000.0, "capacity_unit": "L",
			"level": 0.10, "stock_l": 10000.0,
			"floor_m": 0.0, "rim_m": 4.0, "level_m": 0.4,
			"fill_mode": "auto",
		},
	})
	model.add_item({
		"id": "siphon", "type": "processor", "x": 120.0, "y": 0.0,
		"width": 140.0, "height": 120.0,
		"specs": {
			"role": "siphon_hydro", "turbine_kind": "siphon",
			"name": "Siphon",
			"module_elev_m": 0.5, "outlet_invert_m": -8.0,
			"siphon_start_m": 0.55, "siphon_break_m": 0.15,
			"intake_diameter_mm": 150.0, "outlet_diameter_mm": 200.0,
			"barrel_length_m": 40.0, "manning_n": 0.012,
			"lab_sim_inflow_enabled": true, "lab_sim_inflow_lps": 500.0,
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h"}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
		},
	})
	model.add_connection({
		"id": "c_in", "polarity": "resource", "resource_type": "water",
		"source_item_id": "pond", "source_handle_id": "output",
		"target_item_id": "siphon", "target_handle_id": "res_in_0",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	_check("lab inflow active flag", bool(engine.call("_lab_sim_inflow_active")))
	# 1 wall-second × 60 scale × 500 L/s = 30_000 L → level 0.10 → 0.40
	engine.call("_apply_lab_sim_inflow_realtime", 1.0)
	var pond: Dictionary = model.get_item("pond")
	var ps: Dictionary = pond.get("specs", {}) as Dictionary
	var level := float(ps.get("level", -1.0))
	var stock := float(ps.get("stock_l", -1.0))
	_check("lab pause fill raises stock ~30 kL",
			absf(stock - 40000.0) < 500.0, "stock=%.1f" % stock)
	_check("lab pause fill raises level ~0.40",
			absf(level - 0.40) < 0.01, "level=%.3f" % level)
	var level_m := float(ps.get("level_m", NAN))
	_check("lab pause fill updates level_m",
			not is_nan(level_m) and absf(level_m - 1.6) < 0.05,
			"level_m=%.3f" % level_m)


## Phase B (hydro unification): spec-driven hydro output. A penstock turbine
## with NO pond bound produces power from authored gross_head_m/design_flow_lps
## (the legacy type=="hydro" estimator physics, now inside the engine), a
## streaming kind (run_of_river, pond_drawdown false) NEVER drains a bound
## pond, and a pond-less siphon still idles at zero (no estimator hijack).
## The play loop this whole arc exists for: a stream intake above a PowerSpout,
## joined by a routed contour penstock. Before this the turbine took the
## spec-driven branch, which forced the water output rate to 0 and took no
## net_rates at all — so nothing ever flowed, no sink accumulated, and the
## penstock never animated, which is precisely the "I can't get water to flow
## through the turbine" report.
func _test_stream_intake_supply() -> void:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "spring", "type": "resource", "x": -200.0, "y": 0.0,
		"width": 90.0, "height": 100.0, "elevation_m": 30.0,
		"specs": {
			"name": "Stream Intake", "resource_kind": "water",
			"pond_storage": false, "stream_source": true,
			"unlimited_capacity": true, "capacity_qty": 1000.0, "level": 1.0,
			"stock_l": 500.0,
			"base_flow_lps": 3.0, "rain_lps_per_tenth_in_h": 0.0,
			"max_flow_lps": 0.0, "recession_tau_h": 0.0,
		},
	})
	model.add_item({
		"id": "ps", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 130.0, "elevation_m": 10.0,
		"specs": {
			"name": "PowerSpout", "role": "siphon_hydro",
			"turbine_kind": "powerspout_pelton",
			"penstock_length_m": 90.0, "penstock_diameter_mm": 37.53,
			"pipe_roughness_mm": 0.0015, "generator_efficiency": 0.85,
			"nozzle_count": 1, "nozzle_diameter_mm": 10.0,
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h"}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
		},
	})
	model.add_item({
		"id": "tail", "type": "resource", "x": 200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Tailrace", "resource_kind": "water",
			"outlet_sink": true, "unlimited_capacity": true,
			"capacity_qty": 1000.0, "level": 0.0, "cumulative_l": 0.0,
		},
	})
	# The contour-routed penstock IS the authority for run / bore / head.
	model.add_connection({
		"id": "c_pen", "polarity": "resource", "resource_type": "water",
		"source_item_id": "spring", "source_handle_id": "output",
		"target_item_id": "ps", "target_handle_id": "res_in_0",
		"conduit_type": "poly_penstock",
		"conduit_style": {"route_mode": "contour", "pipe_size_in": 1.5},
		"route_length_m": 90.0, "invert_in_m": 30.0, "invert_out_m": 10.0,
	})
	model.add_connection({
		"id": "c_tail", "polarity": "resource", "resource_type": "water",
		"source_item_id": "ps", "source_handle_id": "res_out_0",
		"target_item_id": "tail", "target_handle_id": "input",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var sp: Dictionary = (model.get_item("ps").get("specs", {}) as Dictionary)
	_check("stream intake: turbine produces from a levelless spring",
			float(sp.get("current_output_kw", 0.0)) > 0.0,
			"kw=%.4f" % float(sp.get("current_output_kw", 0.0)))
	_check("stream intake: routed penstock supplies the 20 m head",
			absf(float(sp.get("gross_head_m", 0.0)) - 20.0) < 0.01,
			"head=%.2f" % float(sp.get("gross_head_m", 0.0)))
	# Q is the nozzle op point capped by the 3 L/s spring.
	var want_q: float = HydroSource.operating_flow_lps_from_graph_specs(sp, 6, [])
	var q := float(sp.get("live_q_lps", 0.0))
	_check("stream intake: flow == min(nozzle op point, supply)",
			absf(q - want_q) < 1e-6 and q > 0.0, "q=%.4f want=%.4f" % [q, want_q])
	# The water actually MOVES — this is the reported bug.
	var out_rate := 0.0
	for od_v: Variant in (sp.get("outputs", []) as Array):
		if str((od_v as Dictionary).get("kind", "")) == "water":
			out_rate = float((od_v as Dictionary).get("rate", 0.0))
	_check("stream intake: water output port carries the real rate",
			absf(out_rate - q * 3600.0) < 1e-3, "rate=%.2f L/h" % out_rate)
	var tail_sp: Dictionary = (model.get_item("tail").get("specs", {}) as Dictionary)
	_check("stream intake: tailrace accumulated exactly q x dt",
			absf(float(tail_sp.get("cumulative_l", 0.0)) - q * 3600.0) < 0.5,
			"cum=%.2f L" % float(tail_sp.get("cumulative_l", 0.0)))
	# A spring is not a stock the player can empty.
	var spring_sp: Dictionary = (model.get_item("spring").get("specs", {}) as Dictionary)
	_check("stream intake: an unlimited spring is never debited",
			absf(float(spring_sp.get("stock_l", 0.0)) - 500.0) < 0.01,
			"stock=%.2f" % float(spring_sp.get("stock_l", 0.0)))
	_check("stream intake: live supply telemetry lands on the intake",
			absf(float(spring_sp.get("live_supply_lps", 0.0)) - 3.0) < 1e-6,
			"%.3f" % float(spring_sp.get("live_supply_lps", 0.0)))

	# The Hydro Lab's test flow overrides the spring's own rate.
	var lab_sp: Dictionary = sp.duplicate(true)
	lab_sp["lab_sim_inflow_enabled"] = true
	lab_sp["lab_sim_inflow_lps"] = 0.4
	model.update_item("ps", {"specs": lab_sp})
	engine.simulate_step_for_test(2.0, 1.0)
	var sp2: Dictionary = (model.get_item("ps").get("specs", {}) as Dictionary)
	_check("stream intake: Lab test flow overrides the supply",
			absf(float(sp2.get("live_q_lps", 0.0)) - 0.4) < 1e-6,
			"q=%.4f" % float(sp2.get("live_q_lps", 0.0)))
	_check("stream intake: an oversized nozzle on a small test flow makes less power",
			float(sp2.get("current_output_kw", 0.0))
				< float(sp.get("current_output_kw", 0.0)),
			"%.4f vs %.4f" % [float(sp2.get("current_output_kw", 0.0)),
				float(sp.get("current_output_kw", 0.0))])
	var spring_sp2: Dictionary = (model.get_item("spring").get("specs", {}) as Dictionary)
	_check("stream intake: the intake flags the Lab override",
			bool(spring_sp2.get("supply_override", false)))


## Mt Vernon regression: a stray tank wired into the SAME inlet as the routed
## penstock (an empty 100 L tank carrying a copied pond level) used to win the
## inlet, run the pond-drawdown path against the fake level, and report the
## nozzle's full power while 0 L moved. The penstock must decide, and a turbine
## fed only by an empty tank must make nothing.
func _test_penstock_wins_inlet_and_no_phantom_power() -> void:
	var model = GraphModelScript.new()
	model.add_item({"id": "stray", "type": "resource", "elevation_m": 0.0, "specs": {
		"name": "Potable Water Supply", "resource_kind": "water",
		"capacity_qty": 100.0, "level": 0.0, "stock_l": 0.0,
		"level_m": 30.0, "rim_m": 31.0, "floor_m": 26.0, "allow_negative": false,
	}})
	model.add_item({"id": "spring", "type": "resource", "elevation_m": 30.0, "specs": {
		"name": "Stream Intake", "resource_kind": "water", "stream_source": true,
		"unlimited_capacity": true, "capacity_qty": 1000.0, "level": 1.0,
		"base_flow_lps": 3.0, "rain_lps_per_tenth_in_h": 0.0,
		# Stale pond fields copied onto an intake must not make it a reservoir.
		"level_m": 30.0, "rim_m": 31.0, "floor_m": 26.0,
	}})
	model.add_item({"id": "ps", "type": "processor", "elevation_m": 10.0, "specs": {
		"name": "Micro Pelton", "role": "siphon_hydro", "turbine_kind": "micro_pelton",
		"penstock_length_m": 90.0, "penstock_diameter_mm": 46.9,
		"pipe_roughness_mm": 0.0015, "generator_efficiency": 0.85,
		"nozzle_count": 1, "nozzle_diameter_mm": 8.5,
		"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h"}],
		"outputs": [{"kind": "water", "rate": 0.0, "unit": "L/h"},
			{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"}],
	}})
	# The stray wire comes FIRST (it was first in the save).
	model.add_connection({"id": "c_stray", "polarity": "resource", "resource_type": "water",
		"source_item_id": "stray", "source_handle_id": "output",
		"target_item_id": "ps", "target_handle_id": "res_in_0"})
	model.add_connection({"id": "c_pen", "polarity": "resource", "resource_type": "water",
		"source_item_id": "spring", "source_handle_id": "output",
		"target_item_id": "ps", "target_handle_id": "res_in_0",
		"conduit_type": "poly_penstock",
		"conduit_style": {"route_mode": "contour", "pipe_size_in": 2.0},
		"route_length_m": 90.0, "invert_in_m": 30.0, "invert_out_m": 10.0})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var sp: Dictionary = model.get_item("ps").get("specs", {}) as Dictionary
	_check("penstock beats a stray tank on the same inlet (stream path)",
			str(sp.get("live_regime", "")) == "spec", "regime=%s" % str(sp.get("live_regime", "")))
	var w_out := 0.0
	for od_v: Variant in (sp.get("outputs", []) as Array):
		if str((od_v as Dictionary).get("kind", "")) == "water":
			w_out = float((od_v as Dictionary).get("rate", 0.0))
	_check("penstock-fed turbine moves real water while it makes power",
			float(sp.get("current_output_kw", 0.0)) > 0.0 and w_out > 0.0,
			"kw=%.4f water=%.1f L/h" % [float(sp.get("current_output_kw", 0.0)), w_out])

	# Switched off (double-click in the graph): no watts, no water, every port
	# at rest; switched back on, it runs again from the next tick.
	var sp_off: Dictionary = sp.duplicate(true)
	sp_off[HydroSource.SPEC_OFF] = true
	model.update_item("ps", {"specs": sp_off})
	engine.simulate_step_for_test(1.3, 0.3)
	var so: Dictionary = model.get_item("ps").get("specs", {}) as Dictionary
	var off_port_sum := 0.0
	for key in ["inputs", "outputs"]:
		for od_off: Variant in (so.get(key, []) as Array):
			off_port_sum += absf(float((od_off as Dictionary).get("rate", 0.0)))
	_check("a switched-off turbine makes nothing and moves no water",
			float(so.get("current_output_kw", 0.0)) < 1e-9 and float(so.get("live_q_lps", 0.0)) < 1e-9
				and off_port_sum < 1e-9 and str(so.get("node_state", "")) == GraphNodeState.IDLE,
			"kw=%.4f q=%.3f ports=%.3f state=%s" % [float(so.get("current_output_kw", 0.0)),
				float(so.get("live_q_lps", 0.0)), off_port_sum, str(so.get("node_state", ""))])
	_check("...and is not counted as DC generation",
			DcPowerWiring.sum_graph_dc_generation_kw(model) < 1e-9)
	var sp_on: Dictionary = so.duplicate(true)
	sp_on.erase(HydroSource.SPEC_OFF)
	model.update_item("ps", {"specs": sp_on})
	engine.simulate_step_for_test(1.6, 0.3)
	_check("switched back on, it makes power again",
			float((model.get_item("ps").get("specs", {}) as Dictionary).get("current_output_kw", 0.0)) > 0.0)

	# The empty tank alone: a level says "primed", but there is no water.
	model.remove_connection("c_pen")
	var sp_s: Dictionary = (model.get_item("ps").get("specs", {}) as Dictionary).duplicate(true)
	sp_s["turbine_kind"] = "siphon"
	sp_s["intake_diameter_mm"] = 203.0
	sp_s["outlet_diameter_mm"] = 203.0
	sp_s["barrel_length_m"] = 20.0
	sp_s["dip_tube_length_m"] = 1.5
	sp_s["module_elev_m"] = 30.5
	sp_s["outlet_invert_m"] = 20.0
	sp_s["siphon_primed"] = true
	model.update_item("ps", {"specs": sp_s})
	var st: Dictionary = (model.get_item("stray").get("specs", {}) as Dictionary).duplicate(true)
	st["pond_storage"] = true
	model.update_item("stray", {"specs": st})
	engine.simulate_step_for_test(2.0, 1.0)
	var sp2: Dictionary = model.get_item("ps").get("specs", {}) as Dictionary
	_check("a turbine fed by an EMPTY tank makes no power (no phantom watts)",
			float(sp2.get("current_output_kw", 0.0)) < 1e-6,
			"kw=%.4f regime=%s" % [float(sp2.get("current_output_kw", 0.0)), str(sp2.get("live_regime", ""))])
	var dc_rate := 0.0
	for od_v2: Variant in (sp2.get("outputs", []) as Array):
		if str((od_v2 as Dictionary).get("kind", "")) == "dc_electricity":
			dc_rate = float((od_v2 as Dictionary).get("rate", 0.0))
	_check("its DC output port carries nothing either", dc_rate < 1e-6, "dc=%.4f" % dc_rate)


## A rain catchment wired straight into a siphon's water-in (Push 2 #9): the
## turbine must say WHY it makes nothing — BLOCKED with its own reason code,
## which the chip names and an education card explains — rather than idling
## with a free-text reason nothing surfaced.
func _test_catchment_direct_to_turbine() -> void:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "cat", "type": "catchment", "x": -200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {"name": "Roof", "catchment_kind": "rain", "area_m2": 50.0,
			"outputs": [{"kind": "water", "rate": 0.0, "unit": "L/h"}]},
	})
	model.add_item({
		"id": "sip", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Siphon", "role": "siphon_hydro", "turbine_kind": "siphon",
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
		},
	})
	model.add_connection({
		"polarity": "resource", "resource_type": "water",
		"source_item_id": "cat", "source_handle_id": "output",
		"target_item_id": "sip", "target_handle_id": "res_in_0",
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var sp: Dictionary = (model.get_item("sip").get("specs", {}) as Dictionary)
	_check("catchment → turbine: BLOCKED", str(sp.get("node_state", "")) == GraphNodeState.BLOCKED,
			str(sp.get("node_state", "")))
	_check("catchment → turbine: its own reason code",
			str(sp.get("node_state_reason", "")) == GraphNodeState.REASON_CATCHMENT_DIRECT,
			str(sp.get("node_state_reason", "")))
	_check("catchment → turbine: makes nothing", float(sp.get("current_output_kw", 0.0)) < 1e-9)
	_check("catchment → turbine: the chip names it",
			GraphNodeState.chip_text(GraphNodeState.BLOCKED, GraphNodeState.REASON_CATCHMENT_DIRECT, ["water"]) == "Needs a pond")
	var card: Dictionary = GraphEducationCards.card_for_fault(GraphNodeState.REASON_CATCHMENT_DIRECT)
	_check("catchment → turbine: an education card explains it",
			not card.is_empty() and str(card.get("body", "")).contains("Pond storage"))


func _test_spec_driven_hydro() -> void:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "pel", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Pelton", "role": "siphon_hydro", "turbine_kind": "pelton",
			"gross_head_m": 25.0, "design_flow_lps": 3.0,
			"penstock_length_m": 60.0, "penstock_diameter_mm": 63.0,
			"pipe_roughness_mm": 0.0015,
			"turbine_efficiency": 0.0, "generator_efficiency": 0.85,
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
		},
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	var sp: Dictionary = (model.get_item("pel").get("specs", {}) as Dictionary)
	var kw := float(sp.get("current_output_kw", 0.0))
	# Null host → _sim_month() month 6, no weather multipliers: exactly the
	# closed-form estimator value.
	var want := HydroSource.power_kw_from_graph_specs(sp, 6, [])
	_check("spec-driven pelton produces without a pond", kw > 0.1, "kw=%.3f" % kw)
	_check("spec-driven kW == estimator closed form", absf(kw - want) < 1e-6,
			"kw=%.4f want=%.4f" % [kw, want])
	_check("spec-driven regime stamped", str(sp.get("live_regime", "")) == "spec")
	_check("spec-driven flow telemetry", float(sp.get("live_q_lps", 0.0)) > 0.1,
			"q=%.3f" % float(sp.get("live_q_lps", 0.0)))

	# Run-of-river with a BOUND pond: streams (kw > 0) but never drains storage.
	var model2 = GraphModelScript.new()
	model2.add_item({
		"id": "pond", "type": "resource", "x": -200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Pond", "resource_kind": "water", "pond_storage": true,
			"capacity_qty": 100000.0, "capacity_unit": "L", "level": 0.5,
			"stock_l": 50000.0, "floor_m": 0.0, "rim_m": 4.0, "level_m": 2.0,
		},
	})
	model2.add_item({
		"id": "ror", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "RoR", "role": "siphon_hydro", "turbine_kind": "run_of_river",
			"gross_head_m": 3.0, "design_flow_lps": 20.0,
			"penstock_length_m": 10.0, "penstock_diameter_mm": 160.0,
			"pipe_roughness_mm": 0.0015,
			"turbine_efficiency": 0.0, "generator_efficiency": 0.85,
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
		},
	})
	model2.add_connection({
		"id": "c_ror", "polarity": "resource", "resource_type": "water",
		"source_item_id": "pond", "source_handle_id": "output",
		"target_item_id": "ror", "target_handle_id": "res_in_0",
	})
	var engine2 = ResourceFlowEngineScript.new()
	engine2.setup(model2, null)
	engine2.simulate_step_for_test(0.0, 0.0)
	engine2.simulate_step_for_test(24.0, 24.0)
	var ror_sp: Dictionary = (model2.get_item("ror").get("specs", {}) as Dictionary)
	_check("run-of-river streams power", float(ror_sp.get("current_output_kw", 0.0)) > 0.05,
			"kw=%.3f" % float(ror_sp.get("current_output_kw", 0.0)))
	var pond_sp: Dictionary = (model2.get_item("pond").get("specs", {}) as Dictionary)
	_check("run-of-river never drains the pond",
			absf(float(pond_sp.get("stock_l", 0.0)) - 50000.0) < 1.0,
			"stock=%.1f" % float(pond_sp.get("stock_l", 0.0)))

	# A pond-less SIPHON has no head spec — it must stay idle at zero, not
	# borrow the estimator path.
	var model3 = GraphModelScript.new()
	model3.add_item({
		"id": "sip", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 130.0,
		"specs": {
			"name": "Siphon", "role": "siphon_hydro", "turbine_kind": "siphon",
			"intake_diameter_mm": 203.0, "outlet_diameter_mm": 203.0,
			"barrel_length_m": 20.0, "manning_n": 0.012,
			"hydraulic_efficiency": 0.6, "generator_efficiency": 0.7,
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
		},
	})
	var engine3 = ResourceFlowEngineScript.new()
	engine3.setup(model3, null)
	engine3.simulate_step_for_test(0.0, 0.0)
	engine3.simulate_step_for_test(1.0, 1.0)
	var sip_sp: Dictionary = (model3.get_item("sip").get("specs", {}) as Dictionary)
	_check("pond-less siphon stays at zero",
			float(sip_sp.get("current_output_kw", 0.0)) < 1e-9,
			"kw=%.4f" % float(sip_sp.get("current_output_kw", 0.0)))


## Phase C: a routed contour penstock is the AUTHORITY for penstock geometry —
## measured run length replaces the typed estimate, the styled pipe size drives
## the hydraulic diameter, the turbine-end invert sets outlet_invert_m — and
## contour conns are EXEMPT from the generic Hazen-Williams derate (HydroReach
## owns their friction; a second loss would double-count).
func _test_penstock_conn_authority() -> void:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "pond", "type": "resource", "x": -200.0, "y": 0.0,
		"width": 90.0, "height": 100.0,
		"specs": {
			"name": "Pond", "resource_kind": "water", "pond_storage": true,
			"capacity_qty": 100000.0, "capacity_unit": "L", "level": 0.75,
			"stock_l": 75000.0, "floor_m": 28.0, "rim_m": 32.0, "level_m": 31.0,
		},
	})
	model.add_item({
		"id": "pel", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 130.0, "elevation_m": 5.0,
		"specs": {
			"name": "Pelton", "role": "siphon_hydro", "turbine_kind": "pelton",
			"penstock_length_m": 60.0, "penstock_diameter_mm": 63.0,
			"pipe_roughness_mm": 0.0015, "design_flow_lps": 3.0,
			"turbine_efficiency": 0.0, "generator_efficiency": 0.85,
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
		},
	})
	model.add_connection({
		"id": "c_pen", "polarity": "resource", "resource_type": "water",
		"source_item_id": "pond", "source_handle_id": "output",
		"target_item_id": "pel", "target_handle_id": "res_in_0",
		"conduit_type": "poly_penstock",
		"conduit_style": {"pipe_size_in": 2.0},
		"route_length_m": 87.3,
		"invert_in_m": 31.5, "invert_out_m": 5.2,
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(0.1, 0.1)
	var sp: Dictionary = (model.get_item("pel").get("specs", {}) as Dictionary)
	_check("penstock conn: measured run wins",
			absf(float(sp.get("penstock_length_m", 0.0)) - 87.3) < 0.01,
			"len=%.2f" % float(sp.get("penstock_length_m", 0.0)))
	_check("penstock conn: styled 2in SDR-9 ID wins",
			absf(float(sp.get("penstock_diameter_mm", 0.0)) - 46.92) < 0.1,
			"d=%.2f" % float(sp.get("penstock_diameter_mm", 0.0)))
	_check("penstock conn: turbine-end invert wins",
			absf(float(sp.get("outlet_invert_m", 0.0)) - 5.2) < 0.01,
			"inv=%.2f" % float(sp.get("outlet_invert_m", 0.0)))
	# Gross head 31 - 5.2 = 25.8 m: the turbine actually generates from it.
	_check("penstock conn: turbine produces from routed head",
			float(sp.get("current_output_kw", 0.0)) > 0.05,
			"kw=%.3f" % float(sp.get("current_output_kw", 0.0)))
	# Derate exemption: forced-on losses still pass a contour conn untouched.
	engine.connector_losses_override = 1
	var conn := model.get_connection("c_pen")
	var passed: float = engine.call("_apply_conduit_derate", conn, 3600.0)
	_check("contour conn exempt from generic derate",
			absf(passed - 3600.0) < 0.001
			and absf(float(conn.get("flow_derate", 0.0)) - 1.0) < 0.001,
			"passed=%.1f derate=%.3f" % [passed, float(conn.get("flow_derate", 0.0))])
	# A plain hose is still derated (the exemption is contour-only).
	model.add_connection({
		"id": "c_hose", "polarity": "resource", "resource_type": "water",
		"source_item_id": "pond", "source_handle_id": "output",
		"target_item_id": "pel", "target_handle_id": "res_in_0",
		"conduit_type": "garden_hose", "route_length_m": 60.0,
	})
	var hose := model.get_connection("c_hose")
	var hose_passed: float = engine.call("_apply_conduit_derate", hose, 3600.0)
	_check("hose still derated (exemption is contour-only)",
			hose_passed < 3600.0 - 0.001, "passed=%.1f" % hose_passed)


## Round 3: honest telemetry. A penstock whose intake sits BELOW the turbine
## has no head — it must read ZERO flow and zero power (stale live_q_lps here
## kept the tailwater jet running forever), and a PRODUCING PowerSpout must
## report its real nozzle operating flow (its design_flow_lps is 0 — the old
## display read 0 L/s while making 500 W).
func _test_no_head_zero_flow() -> void:
	var model = GraphModelScript.new()
	model.add_item({
		"id": "psp", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 130.0, "elevation_m": 30.0,
		"specs": {
			"name": "PowerSpout", "role": "siphon_hydro",
			"turbine_kind": "powerspout_pelton",
			"penstock_length_m": 40.0, "penstock_diameter_mm": 37.53,
			"pipe_roughness_mm": 0.0015, "nozzle_count": 1,
			"nozzle_diameter_mm": 10.0, "design_flow_lps": 0.0,
			"generator_efficiency": 0.85,
			"live_q_lps": 3.3, "current_output_kw": 0.4,  # stale, must be zeroed
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
		},
	})
	# Routed penstock whose SOURCE end is 12 m BELOW the turbine.
	model.add_connection({
		"id": "c_down", "polarity": "resource", "resource_type": "water",
		"source_item_id": "nowhere_intake", "source_handle_id": "output",
		"target_item_id": "psp", "target_handle_id": "res_in_0",
		"conduit_type": "poly_penstock",
		"route_length_m": 44.0, "invert_in_m": 18.0, "invert_out_m": 30.0,
	})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(0.5, 0.5)
	var sp: Dictionary = (model.get_item("psp").get("specs", {}) as Dictionary)
	_check("downhill intake: zero power",
			float(sp.get("current_output_kw", 1.0)) < 1e-9,
			"kw=%.4f" % float(sp.get("current_output_kw", 0.0)))
	_check("downhill intake: zero FLOW (stale telemetry zeroed — tailwater off)",
			float(sp.get("live_q_lps", 1.0)) < 1e-9,
			"q=%.3f" % float(sp.get("live_q_lps", 0.0)))
	_check("downhill intake: head adopted as zero",
			float(sp.get("gross_head_m", 1.0)) < 1e-6,
			"h=%.3f" % float(sp.get("gross_head_m", 0.0)))

	# The same turbine with the intake ABOVE it flows its NOZZLE rate.
	var model2 = GraphModelScript.new()
	model2.add_item({
		"id": "psp2", "type": "processor", "x": 0.0, "y": 0.0,
		"width": 150.0, "height": 130.0, "elevation_m": 10.0,
		"specs": {
			"name": "PowerSpout", "role": "siphon_hydro",
			"turbine_kind": "powerspout_pelton",
			"penstock_length_m": 100.0, "penstock_diameter_mm": 37.53,
			"pipe_roughness_mm": 0.0015, "nozzle_count": 1,
			"nozzle_diameter_mm": 10.0, "design_flow_lps": 0.0,
			"generator_efficiency": 0.85,
			"inputs": [{"kind": "water", "rate": 0.0, "unit": "L/h", "direct_intake": true}],
			"outputs": [
				{"kind": "water", "rate": 0.0, "unit": "L/h"},
				{"kind": "dc_electricity", "rate": 0.0, "unit": "kW"},
			],
		},
	})
	model2.add_connection({
		"id": "c_up", "polarity": "resource", "resource_type": "water",
		"source_item_id": "high_intake", "source_handle_id": "output",
		"target_item_id": "psp2", "target_handle_id": "res_in_0",
		"conduit_type": "poly_penstock",
		"route_length_m": 100.0, "invert_in_m": 30.0, "invert_out_m": 10.0,
	})
	var engine2 = ResourceFlowEngineScript.new()
	engine2.setup(model2, null)
	engine2.simulate_step_for_test(0.0, 0.0)
	engine2.simulate_step_for_test(0.5, 0.5)
	var sp2: Dictionary = (model2.get_item("psp2").get("specs", {}) as Dictionary)
	_check("uphill intake: produces", float(sp2.get("current_output_kw", 0.0)) > 0.05,
			"kw=%.3f" % float(sp2.get("current_output_kw", 0.0)))
	# 20 m gross / 100 m of 1.5in SDR-9 / 1x10 mm nozzle: op point ~1.34 L/s.
	var q2 := float(sp2.get("live_q_lps", 0.0))
	_check("uphill intake: reports the NOZZLE operating flow (~1.34 L/s)",
			q2 > 1.2 and q2 < 1.5, "q=%.3f" % q2)


## Unpack & Sort v2 (food/waste realism pass, Phase 5): whole products drawn
## FIFO from the supply store's item ledger, real net food + typed waste
## ITEMS out, kcal density on the pantry, all hand-pinned; then a scrub back
## and an identical re-run (the ledger truncates with the timelines).
## Items: 2x Coca-Cola 1 L (gross 1.038, net 1.0, pet_bottle_1l 38 g) and
## 4x Heinz Beanz (gross 0.470, net 0.415, steel_can_400 55 g).
func _test_unpack_items() -> void:
	var model = GraphModel.new()
	model.add_item({"id": "sup", "type": "resource", "specs": {"name": "Supplies",
		"resource_kind": "packaged_food", "capacity_qty": 100.0, "capacity_unit": "kg",
		"level": 0.03956}})
	model.add_item({"id": "pan", "type": "resource", "specs": {"name": "Pantry",
		"resource_kind": "food", "capacity_qty": 100.0, "capacity_unit": "kg", "level": 0.0}})
	model.add_item({"id": "petbin", "type": "resource", "specs": {"name": "PET Bin",
		"resource_kind": "pet_waste", "capacity_qty": 40.0, "capacity_unit": "kg", "level": 0.0}})
	model.add_item({"id": "steelbin", "type": "resource", "specs": {"name": "Steel Cans Bin",
		"resource_kind": "steel_waste", "capacity_qty": 80.0, "capacity_unit": "kg", "level": 0.0}})
	var up_specs := _preset_specs("Unpack & Sort Supplies")
	up_specs["requested_state"] = "on"
	model.add_item({"id": "up", "type": "processor", "specs": up_specs})
	model.add_connection({"id": "u0", "polarity": "resource", "source_item_id": "sup",
		"source_handle_id": "output", "target_item_id": "up", "target_handle_id": "res_in_0"})
	model.add_connection({"id": "u1", "polarity": "resource", "source_item_id": "up",
		"source_handle_id": "res_out_0", "target_item_id": "pan", "target_handle_id": "input"})
	model.add_connection({"id": "u2", "polarity": "resource", "source_item_id": "up",
		"source_handle_id": "res_out_1", "target_item_id": "petbin", "target_handle_id": "input"})
	model.add_connection({"id": "u3", "polarity": "resource", "source_item_id": "up",
		"source_handle_id": "res_out_6", "target_item_id": "steelbin", "target_handle_id": "input"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	engine.simulate_step_for_test(0.0, 0.0)
	var kg_added: float = engine.ledger_add_items("sup", {"5449000054227": 2, "5000157024671": 4}, 0.0)
	_check("unpack: the manifest's gross kg", absf(kg_added - 3.956) < 1e-6, "%.4f" % kg_added)

	# Hour 1: 3.41 kg allowance takes both bottles then two cans (the third
	# does not fit) = 3.016 kg gross.
	engine.simulate_step_for_test(1.0, 1.0)
	_check("unpack: pantry got the net food", absf(_tank_level(model, "pan") * 100.0 - 2.83) < 1e-3,
		"%.4f" % (_tank_level(model, "pan") * 100.0))
	_check("unpack: supplies shrank by the gross", absf(_tank_level(model, "sup") * 100.0 - 0.94) < 1e-3,
		"%.4f" % (_tank_level(model, "sup") * 100.0))
	_check("unpack: PET bin got two bottles' mass", absf(_tank_level(model, "petbin") * 40.0 - 0.076) < 1e-4)
	_check("unpack: steel bin got two cans' mass", absf(_tank_level(model, "steelbin") * 80.0 - 0.110) < 1e-4)
	_check("unpack: two cans still packed", engine.item_ledger("sup").counts_at(1.5).get("5000157024671", 0) == 2)
	_check("unpack: the bottles are ITEMS in the PET bin",
		engine.item_ledger("petbin").counts_at(1.5).get("pet_bottle_1l", 0) == 2)
	_check("unpack: the cans are ITEMS in the steel bin",
		engine.item_ledger("steelbin").counts_at(1.5).get("steel_can_400", 0) == 2)
	# Pantry kcal density: (2x1.0x420 + 2x0.415x810) / 2.83 = 534.38 kcal/kg.
	var d1: float = engine.item_ledger("pan").density_at(1.5, 1666.0)
	_check("unpack: pantry kcal density from the real products", absf(d1 - 534.3816) < 0.01, "%.3f" % d1)

	# Hour 2: the carried 0.394 + 3.41 allowance, but only 0.94 kg remains.
	engine.simulate_step_for_test(2.0, 1.0)
	_check("unpack: the last two cans unpack", absf(_tank_level(model, "pan") * 100.0 - 3.66) < 1e-3)
	_check("unpack: steel bin holds four cans", absf(_tank_level(model, "steelbin") * 80.0 - 0.22) < 1e-4
		and engine.item_ledger("steelbin").counts_at(2.5).get("steel_can_400", 0) == 4)
	_check("unpack: the supply store emptied", engine.item_ledger("sup").total_count_at(2.5) == 0)
	# Mass exact: pantry + bins == everything that came in.
	var total: float = _tank_level(model, "pan") * 100.0 + _tank_level(model, "petbin") * 40.0 \
		+ _tank_level(model, "steelbin") * 80.0
	_check("unpack: mass exact (net + packaging == gross)", absf(total - 3.956) < 1e-6, "%.6f" % total)
	# The pantry's stamped density follows the mix: (2.83x534.38 + 0.83x810)/3.66.
	var pan_specs: Dictionary = model.get_item("pan").get("specs", {})
	_check("unpack: pantry specs carry kcal_per_kg", absf(float(pan_specs.get("kcal_per_kg", 0.0)) - 596.885) < 0.05,
		"%.3f" % float(pan_specs.get("kcal_per_kg", 0.0)))

	# Scrub back: the ledger truncates with the timelines, and the SAME step
	# re-runs identically (the banked allowance resets with the cut). The cut
	# lands on a STEP BOUNDARY: inside a step the tank timelines interpolate
	# linearly while item events are discrete at the step's end, so a
	# mid-step cut leaves the tank mid-ramp with the items whole — a
	# bounded, self-correcting drift (the stock cap floors the next draw),
	# not an equality to pin.
	engine.truncate_timelines_after(0.0)
	_check("scrub: the packed items are back", engine.item_ledger("sup").counts_at(2.5).get("5449000054227", 0) == 2
		and engine.item_ledger("sup").counts_at(2.5).get("5000157024671", 0) == 4)
	# The real invalidation path replays the playhead before the next live
	# step (SimRenderer.invalidate_from) — mirror it.
	engine.replay_at(0.0)
	engine.simulate_step_for_test(1.0, 1.0)
	_check("scrub: re-running the hour lands the same pantry",
		absf(_tank_level(model, "pan") * 100.0 - 2.83) < 1e-3,
		"pan=%.4f sup=%.4f carry?" % [_tank_level(model, "pan") * 100.0, _tank_level(model, "sup") * 100.0])
	_check("scrub: and the same PET bin",
		engine.item_ledger("petbin").counts_at(1.5).get("pet_bottle_1l", 0) == 2)


## A packaged store placed with a default STAPLES manifest seeds its item
## ledger from it, SCALED to the store's own kg (Phase 9): a fresh Supply
## Stores unpacks real products, never the bulk split.
func _test_manifest_seed() -> void:
	var model = GraphModel.new()
	model.add_item({"id": "ms", "type": "resource", "specs": {"name": "Supplies",
		"resource_kind": "packaged_food", "capacity_qty": 20.0, "capacity_unit": "kg",
		"level": 0.5, "manifest": {"8076802085738": 4, "5000157024671": 2}}})
	model.add_item({"id": "mw", "type": "resource", "specs": {"name": "A bin",
		"resource_kind": "steel_waste", "capacity_qty": 40.0, "capacity_unit": "kg",
		"level": 0.5, "manifest": {"5000157024671": 2}}})
	model.add_item({"id": "mp", "type": "resource", "specs": {"name": "Persisted",
		"resource_kind": "packaged_food", "capacity_qty": 20.0, "capacity_unit": "kg",
		"level": 0.5, "manifest": {"8076802085738": 4},
		"item_ledger": {"t": 0.0, "counts": {"5449000054227": 3}, "kg": 3.0}}})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	var led = engine.ensure_item_ledger("ms")
	var counts: Dictionary = led.counts_at(0.0)
	_check("manifest: a fresh packaged store seeds from its manifest",
		int(counts.get("8076802085738", 0)) > 0 and int(counts.get("5000157024671", 0)) > 0, str(counts))
	_check("manifest: the basket's ratio is kept (2 pasta per can)",
		absi(int(counts.get("8076802085738", 0)) - 2 * int(counts.get("5000157024671", 0))) <= 1, str(counts))
	# Scaled to the tank's 10 kg within the largest unit's rounding.
	var unit_max := 0.0
	for pid in ["8076802085738", "5000157024671"]:
		unit_max = maxf(unit_max, FoodProducts.gross_g(FoodProducts.product(pid)) / 1000.0)
	_check("manifest: scaled to the store's own kg", absf(led.kg_at(0.0) - 10.0) <= unit_max,
		"%.3f" % led.kg_at(0.0))
	_check("manifest: the baseline is timeless (a scrub cannot empty it)",
		led.counts_at(-1000.0).hash() == counts.hash())
	_check("manifest: a persisted ledger wins over the manifest",
		engine.ensure_item_ledger("mp").counts_at(0.0).get("5449000054227", 0) == 3)
	_check("manifest: a non-packaged store seeds nothing",
		engine.ensure_item_ledger("mw") == null or engine.ensure_item_ledger("mw").is_empty())


## A machine draining a ledgered bin through net_rates (the can crusher on a
## commingled cans bin) takes whole ITEMS with the kg — the reconcile pass
## after tank integration (Phase 9). The unpack keeps its own stores' events;
## this covers every OTHER consumer, which knows nothing of items. A
## near-empty tank shows an EMPTY bin (the <5 % off-rule must not leave
## stray cans drawn on a drained pile).
func _test_ledger_drain_reconcile() -> void:
	var specs := _preset_specs("Can Crusher & Baler")
	specs["requested_state"] = "on"
	var model = GraphModelScript.new()
	model.add_item({"id": "bin", "type": "resource", "specs": {
		"name": "Cans Bin", "resource_kind": "steel_waste",
		"capacity_qty": 80.0, "capacity_unit": "kg", "level": 0.44 / 80.0}})
	model.add_item({"id": "cr", "type": "processor", "specs": specs})
	model.add_item({"id": "scrap", "type": "resource", "specs": {
		"name": "Scrap", "resource_kind": "scrap_metal",
		"capacity_qty": 500.0, "capacity_unit": "kg", "level": 0.0}})
	model.add_item({"id": "ctrl", "type": "controller", "specs": {"name": "Controller"}})
	# BOTH metal ports off the ONE commingled bin — the v12 wiring.
	model.add_connection({"id": "r0", "polarity": "resource", "resource_type": "alu_waste",
		"source_item_id": "bin", "source_handle_id": "output",
		"target_item_id": "cr", "target_handle_id": "res_in_0"})
	model.add_connection({"id": "r1", "polarity": "resource", "resource_type": "steel_waste",
		"source_item_id": "bin", "source_handle_id": "output",
		"target_item_id": "cr", "target_handle_id": "res_in_1"})
	model.add_connection({"id": "r2", "polarity": "resource", "resource_type": "scrap_metal",
		"source_item_id": "cr", "source_handle_id": "res_out_0",
		"target_item_id": "scrap", "target_handle_id": "input"})
	model.add_connection({"id": "r_pwr", "polarity": "ac",
		"source_item_id": "ctrl", "source_handle_id": "acOutput",
		"target_item_id": "cr", "target_handle_id": "power_in"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.power_available_override = 1
	var led = engine.ensure_item_ledger("bin")
	led.record(0.0, "steel_can_400", 8, 0.44)
	engine.simulate_step_for_test(0.0, 0.0)
	engine.simulate_step_for_test(0.5, 0.5)  # the crusher draws 0.225 kg
	var c1: Dictionary = led.counts_at(0.5)
	_check("drain reconcile: half an hour of crushing took 4 whole cans",
		int(c1.get("steel_can_400", 0)) == 4, str(c1))
	_check("drain reconcile: the commingled two-port machine RAN",
		_tank_level(model, "scrap") > 0.0, "%.6f" % _tank_level(model, "scrap"))
	engine.simulate_step_for_test(1.5, 1.0)  # drains the rest
	_check("drain reconcile: a drained bin holds no items",
		led.total_count_at(1.5) == 0, str(led.counts_at(1.5)))
	_check("drain reconcile: the scrap store got the metal",
		_tank_level(model, "scrap") * 500.0 > 0.4,
		"%.3f kg" % (_tank_level(model, "scrap") * 500.0))


## Home-grown food carries the calories of what made it (2026-12-13): a
## vegetable bed's dry matter mixes into the pantry at 3,200 kcal/kg, so the
## store's density moves off the fallback toward the bed's, the engine counts
## the bed's kcal, and a kitchen fed from that pantry serves meals priced from
## it (ProcessRecipe.kcal_per_meal with the store's density).
func _test_home_grown_food_kcal() -> void:
	var model := GraphModel.new()
	var bed: Dictionary = (ComponentPresetsScript.find_preset_by_label("Vegetable Bed (10 m²)").get("specs", {}) as Dictionary).duplicate(true)
	_check("the Vegetable Bed preset names its food's kcal", float(bed.get("food_kcal_per_kg", 0.0)) == 3200.0)
	bed["area_m2"] = 200.0
	model.add_item({"id": "bed", "type": "plant", "specs": bed})
	model.add_item({"id": "water", "type": "resource", "specs": {"name": "Water", "resource_kind": "water",
		"capacity_qty": 1000.0, "capacity_unit": "L", "level": 0.8, "allow_negative": true}})
	model.add_item({"id": "pantry", "type": "resource", "specs": {"name": "Pantry", "resource_kind": "food",
		"capacity_qty": 1000.0, "capacity_unit": "kg", "level": 0.01}})
	model.add_connection({"id": "c_w", "polarity": "resource", "resource_type": "water",
		"source_item_id": "water", "source_handle_id": "output", "target_item_id": "bed", "target_handle_id": "water_in"})
	model.add_connection({"id": "c_f", "polarity": "resource", "resource_type": "food",
		"source_item_id": "bed", "source_handle_id": "biomass_out", "target_item_id": "pantry", "target_handle_id": "input"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	engine.sun_ghi_override_wm2 = 800.0
	model.sim_writing = true
	engine.simulate_step_for_test(0.0, 0.0)
	for i in 48:
		engine.simulate_step_for_test(float(i + 1), 1.0)
	var d := float((model.get_item("pantry").get("specs", {}) as Dictionary).get("kcal_per_kg", 0.0))
	_check("the pantry's density moved off the fallback toward the bed's 3,200 kcal/kg",
		d > FoodProducts.FALLBACK_KCAL_PER_KG + 100.0 and d <= 3200.0 + 1e-6, "%.0f kcal/kg" % d)
	_check("the engine counted the bed's kcal", float((engine.food_kcal_made as Dictionary).get("bed", 0.0)) > 0.0)
	_check("food_kcal_for reads a vine's crop", absf(ResourceFlowEngineScript.food_kcal_for({"vine_crop": "grape"}) - 690.0) < 1e-6)
	_check("food_kcal_for says not known with no figure", ResourceFlowEngineScript.food_kcal_for({}) < 0.0)
	var rec := {"inputs": [{"kind": "food", "qty": 4.8}], "outputs": [{"kind": "meal", "qty": 8.0}]}
	var plain := ProcessRecipe.kcal_per_meal(rec)
	var dense := ProcessRecipe.kcal_per_meal(rec, {"food": 3200.0})
	_check("a meal is priced from the kitchen's pantry density",
		absf(dense - 4.8 * 3200.0 / 8.0) < 0.5 and absf(plain - dense) > 100.0, "%.0f vs %.0f" % [plain, dense])


## The food machines that credit their own stores (insect bin here) obey an
## explicit OFF and stamp their wires (2026-12-13): an automation could not
## stop them, and a year run's per-wire ledger missed what they moved.
func _test_food_machine_switch_and_wires() -> void:
	var model := GraphModel.new()
	var bin: Dictionary = (ComponentPresetsScript.find_preset_by_label("Insect Bin").get("specs", {}) as Dictionary).duplicate(true)
	bin["recipe"] = "mealworm"
	bin["inputs"] = [{"kind": "biomass", "rate": 1.0, "unit": "kg/h"}]
	model.add_item({"id": "bio", "type": "resource", "specs": {"name": "Biomass", "resource_kind": "biomass",
		"capacity_qty": 100.0, "capacity_unit": "kg", "level": 0.5}})
	model.add_item({"id": "bin", "type": "processor", "specs": bin})
	model.add_item({"id": "pantry", "type": "resource", "specs": {"name": "Pantry", "resource_kind": "food",
		"capacity_qty": 100.0, "capacity_unit": "kg", "level": 0.0}})
	model.add_item({"id": "frass", "type": "resource", "specs": {"name": "Frass", "resource_kind": "compost",
		"capacity_qty": 100.0, "capacity_unit": "kg", "level": 0.0}})
	model.add_connection({"id": "c_in", "polarity": "resource", "resource_type": "biomass",
		"source_item_id": "bio", "source_handle_id": "output", "target_item_id": "bin", "target_handle_id": "res_in_0"})
	model.add_connection({"id": "c_food", "polarity": "resource", "resource_type": "food",
		"source_item_id": "bin", "source_handle_id": "res_out_0", "target_item_id": "pantry", "target_handle_id": "input"})
	model.add_connection({"id": "c_frass", "polarity": "resource", "resource_type": "compost",
		"source_item_id": "bin", "source_handle_id": "res_out_1", "target_item_id": "frass", "target_handle_id": "input"})
	var engine = ResourceFlowEngineScript.new()
	engine.setup(model, null)
	model.sim_writing = true
	var sp: Dictionary = (model.get_item("bin").get("specs", {}) as Dictionary).duplicate(true)
	sp["requested_state"] = "off"
	model.update_item("bin", {"specs": sp})
	engine.simulate_step_for_test(0.0, 0.0)
	for i in 4:
		engine.simulate_step_for_test(float(i + 1), 1.0)
	var lvl := func(id: String) -> float: return float((model.get_item(id).get("specs", {}) as Dictionary).get("level", 0.0))
	_check("an insect bin switched off eats nothing", absf(float(lvl.call("bio")) - 0.5) < 1e-6,
		"biomass level %.4f" % float(lvl.call("bio")))
	sp = (model.get_item("bin").get("specs", {}) as Dictionary).duplicate(true)
	sp["requested_state"] = "on"
	model.update_item("bin", {"specs": sp})
	engine.simulate_step_for_test(5.0, 1.0)
	var flows: Dictionary = engine.get("_conn_flow")
	_check("switched on, it eats biomass", float(lvl.call("bio")) < 0.5 - 1e-4)
	_check("its in, food and frass wires carry the flow",
		float((flows.get("c_in", {}) as Dictionary).get("rate", 0.0)) > 0.0
		and float((flows.get("c_food", {}) as Dictionary).get("rate", 0.0)) > 0.0
		and float((flows.get("c_frass", {}) as Dictionary).get("rate", 0.0)) > 0.0, str(flows))
