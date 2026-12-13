extends SceneTree

## Offline selftest for F-054 phase 3: the Fresh Crop Store's blend and credit
## (FreshCrop), the harvest chore's pure half (FoodHarvest), the new kind and its
## ports, and the flow engine's pick (ResourceFlowEngine._fresh_pick) on a food
## forest and a flat field, with a stub standing in for the chore board.
##
## Pinned: 10 kg apple at 520 + 10 kg walnut at 6540 = 3530 kcal/kg; progress
## 0.5 of a 100 kg hold moves 50 and leaves 50, and the same 0.5 again moves
## nothing; a store's headroom caps the credit; the remainder is returned as
## still held; a `food` destination takes 0; free labour credits all that fits;
## the species id is kept; species coalesce (two species, two lots).
##
## Carries EXPECTED_CHECKS (a runtime error aborts a test function while PASS
## still prints). Run --import first, then:
##   Godot.exe.exe --headless --path . --script core/food/food_selftest.gd

const EXPECTED_CHECKS := 142

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_blend()
	_test_credit()
	_test_since()
	_test_lots()
	_test_harvest()
	_test_kind_and_ports()
	_test_engine_free()
	_test_engine_refusals()
	_test_engine_people()
	_test_engine_field()
	_test_preserve_convert()
	_test_preserve_draw()
	_test_engine_preserve()
	_test_insect_bin()
	_test_insect_engine()
	_test_mushroom_bed()
	_test_mushroom_engine()
	_test_culture_surface()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		print("FAIL check count %d, expected %d (a test function stopped early?)" % [total, EXPECTED_CHECKS])
		_fail += 1
	print("food_selftest: %d passed, %d failed — %s (EXPECTED_CHECKS %d)"
			% [_pass, _fail, "PASS" if _fail == 0 else "FAIL", EXPECTED_CHECKS])
	quit(0 if _fail == 0 else 1)


func _ok(c: bool, what: String) -> void:
	if c:
		_pass += 1
	else:
		_fail += 1
		print("  FAILED: ", what)


func _near(a: float, b: float, eps: float = 1.0e-6) -> bool:
	return absf(a - b) <= eps


# ---------------------------------------------------------------------------
# FreshCrop: blend, credit, lots
# ---------------------------------------------------------------------------

func _test_blend() -> void:
	var lots: Array = FreshCrop.add_lot([], "apple", 10.0, 520.0)
	lots = FreshCrop.add_lot(lots, "walnut", 10.0, 6540.0)
	_ok(_near(FreshCrop.kcal_per_kg(lots), 3530.0), "10 kg apple at 520 + 10 kg walnut at 6540 blend to 3530 (%f)" % FreshCrop.kcal_per_kg(lots))
	var more := FreshCrop.add_lot(lots, "apple", 10.0, 520.0)
	_ok(_near(FreshCrop.kcal_per_kg(more), (20.0 * 520.0 + 10.0 * 6540.0) / 30.0) and FreshCrop.kcal_per_kg(more) < 3530.0,
		"a second apple deposit moves the tank mean (%f)" % FreshCrop.kcal_per_kg(more))
	_ok(_near(FreshCrop.total_kg(lots), 20.0) and lots.size() == 2, "the input lots are not changed by a deposit")
	var dearer := FreshCrop.add_lot(lots, "apple", 10.0, 620.0)
	var apple_kcal := 0.0
	for l in dearer:
		if str((l as Dictionary)["species"]) == "apple":
			apple_kcal = float((l as Dictionary)["kcal_per_kg"])
	_ok(_near(apple_kcal, 570.0), "an apple lot's kcal is the mass-weighted mean of what was added (%f)" % apple_kcal)
	_ok(FreshCrop.kcal_per_kg([]) == 0.0, "an empty store has no kcal figure")


func _test_credit() -> void:
	var r := FreshCrop.credit(100.0, 0.5, 1000.0)
	_ok(_near(float(r["taken_kg"]), 50.0) and _near(float(r["left_kg"]), 50.0),
		"progress 0.5 of a 100 kg hold moves 50 and leaves 50")
	var cap := FreshCrop.credit(100.0, 1.0, 30.0)
	_ok(_near(float(cap["taken_kg"]), 30.0), "the store's headroom caps the credit (30 of 100)")
	_ok(_near(float(cap["left_kg"]), 70.0) and not cap.has("kind") and not cap.has("food_kg"),
		"the remainder is returned as still held, not as food")
	var food := FreshCrop.credit(100.0, 1.0, 1000.0, "food")
	_ok(float(food["taken_kg"]) == 0.0 and _near(float(food["left_kg"]), 100.0),
		"asking to deposit into kind food takes 0")
	var free := FreshCrop.credit(40.0, 1.0, 1000.0)
	_ok(_near(float(free["taken_kg"]), 40.0), "free labour (progress 1) credits all that fits")
	var free_cap := FreshCrop.credit(40.0, 1.0, 25.0)
	_ok(_near(float(free_cap["taken_kg"]), 25.0) and _near(float(free_cap["left_kg"]), 15.0),
		"free labour into a store with room for 25 takes 25")
	_ok(float(FreshCrop.credit(100.0, 0.5, 0.0)["taken_kg"]) == 0.0, "a full store (no headroom) takes 0")
	_ok(float(FreshCrop.credit(100.0, 0.5, 1000.0, "water")["taken_kg"]) == 0.0, "any other kind takes 0")


func _test_since() -> void:
	var a := FreshCrop.credit_since(100.0, 100.0, 0.0, 0.5, 1000.0)
	_ok(_near(float(a["taken_kg"]), 50.0) and _near(float(a["applied_frac"]), 0.5), "the first 0.5 moves 50")
	var b := FreshCrop.credit_since(float(a["left_kg"]), 100.0, float(a["applied_frac"]), 0.5, 1000.0)
	_ok(float(b["taken_kg"]) == 0.0, "applying the same 0.5 again does not take another 25")
	var c := FreshCrop.credit_since(float(b["left_kg"]), 100.0, float(b["applied_frac"]), 1.0, 1000.0)
	_ok(_near(float(c["taken_kg"]), 50.0) and _near(float(c["applied_frac"]), 1.0), "0.5 then 0.5 more in total moves 100, not 125")
	var full := FreshCrop.credit_since(100.0, 100.0, 0.0, 1.0, 10.0)
	_ok(_near(float(full["taken_kg"]), 10.0) and _near(float(full["applied_frac"]), 0.1),
		"a full store advances the applied share by what went in only")
	var later := FreshCrop.credit_since(float(full["left_kg"]), 100.0, float(full["applied_frac"]), 1.0, 1000.0)
	_ok(_near(float(later["taken_kg"]), 90.0), "a later tick with room catches up the rest")
	_ok(float(FreshCrop.credit_since(100.0, 100.0, 0.0, 1.0, 1000.0, "food")["taken_kg"]) == 0.0,
		"the incremental credit refuses kind food too")


func _test_lots() -> void:
	var lots: Array = []
	for i in 200:
		lots = FreshCrop.add_lot(lots, "apple" if i % 2 == 0 else "walnut", 0.5, 520.0 if i % 2 == 0 else 6540.0)
	_ok(lots.size() == 2, "two species coalesce to two lots, not one row per call (%d rows)" % lots.size())
	var names: Array = []
	for l in lots:
		names.append(str((l as Dictionary)["species"]))
	_ok(names.has("apple") and names.has("walnut"), "the species id is kept on the lot")
	_ok(_near(FreshCrop.total_kg(lots), 100.0), "no mass is lost in the coalescing")
	var many: Array = []
	for i in 80:
		many = FreshCrop.add_lot(many, "crop_%d" % i, 1.0 + float(i), 100.0 + float(i))
	var mass := 0.0
	for i in 80:
		mass += 1.0 + float(i)
	_ok(many.size() <= FreshCrop.MAX_LOTS and _near(FreshCrop.total_kg(many), mass, 1.0e-6),
		"the list is capped by merging the smallest, mass kept (%d rows)" % many.size())
	var trimmed := FreshCrop.trim_to_stock(lots, 50.0)
	_ok(_near(FreshCrop.total_kg(trimmed), 50.0) and _near(FreshCrop.kcal_per_kg(trimmed), FreshCrop.kcal_per_kg(lots)),
		"lots scale down to what the store really holds, the mean unchanged")
	_ok(_near(FreshCrop.total_kg(FreshCrop.trim_to_stock(lots, 500.0)), 100.0), "lots never scale up")


# ---------------------------------------------------------------------------
# FoodHarvest and the kind
# ---------------------------------------------------------------------------

func _test_harvest() -> void:
	_ok(FoodHarvest.kcal_per_kg("maize") == 3650.0 and FoodHarvest.kcal_per_kg("potato") == 770.0
		and FoodHarvest.kcal_per_kg("cassava") == 1600.0, "the flat-field kcal table is pinned")
	_ok(FoodHarvest.kcal_per_kg("reed") == 0.0 and FoodHarvest.kcal_per_kg("fallow") == 0.0
		and FoodHarvest.kcal_per_kg("willow") == 0.0, "reed, willow and fallow have no edible kcal")
	var every := true
	for id in FoodHarvest.KCAL_PER_KG:
		every = every and FieldCrop.is_crop(str(id))
	_ok(every, "every kcal row names a real crop")
	_ok(_near(FoodHarvest.hours_for(1000.0), 40.0) and _near(FoodHarvest.hours_for(250.0), 10.0),
		"40 hours a tonne")
	_ok(_near(FoodHarvest.hours_for(0.5), FoodHarvest.MIN_HOURS), "a tiny pick still takes the minimum")
	_ok(FoodHarvest.mode_of({}) == "free" and FoodHarvest.mode_of({"labour": "people"}) == "people"
		and FoodHarvest.mode_of({"labour": "machines"}) == "none", "labour: missing is free, people is a chore, machines is none")
	var line := FoodHarvest.spine_for(PackedVector2Array([Vector2(0, 0), Vector2(100, 0), Vector2(100, 40), Vector2(0, 40)]))
	var sp: Array = line["spine"]
	_ok(sp.size() == 2 and _near((sp[0] as Vector2).distance_to(sp[1]), 80.0, 1.0e-3)
		and _near(((sp[0] as Vector2) + (sp[1] as Vector2)).x * 0.5, 50.0, 1.0e-3), "a 100 x 40 field's line runs its long way through the middle")
	_ok(FoodHarvest.spine_for(PackedVector2Array()).get("spine", [1]).is_empty(), "no polygon, no line")
	_ok(_near(FoodHarvest.chore_progress({"progress_h": 1.0, "chore_hours": 4.0}), 0.25)
		and FoodHarvest.chore_progress({"progress_h": 1.0, "chore_hours": 4.0, "done_day": 3}) == 1.0, "a chore's progress is progress_h over its hours, 1 when done")


func _test_kind_and_ports() -> void:
	_ok(ResourceKinds.normalize_kind("fresh_crop") == "fresh_crop" and ResourceKinds.normalize_kind("fresh_crop") != "food"
		and str((ResourceKinds.BUILTIN["fresh_crop"] as Dictionary)["unit"]) == "kg", "fresh_crop is its own kind in kg, not an alias of food")
	_ok(ResourceKinds.infer_kind_from_name("Fresh Crop Store") == "fresh_crop"
		and ResourceKinds.infer_kind_from_name("Food Store") == "food", "the name guesser knows a Fresh Crop Store and still reads a Food Store")
	var preset := ComponentPresets.find_preset_by_label("Fresh Crop Store (50 kg)")
	var ps: Dictionary = preset.get("specs", {})
	_ok(str(ps.get("resource_kind", "")) == "fresh_crop" and float(ps.get("capacity_qty", 0.0)) == 50.0
		and float(ps.get("level", 1.0)) == 0.0, "the preset is a 50 kg fresh_crop store, empty")
	_ok(CompositionData.KINDS.has("fresh_crop") and CompositionData.KINDS.has("food")
		and not (CompositionData.KINDS["fresh_crop"] as Dictionary).has("food_mj_kg")
		and bool((CompositionData.KINDS["fresh_crop"] as Dictionary).get("est", false)), "a fresh_crop composition row carries no kcal and is est")
	var statics := {"plant": [{"id": "biomass_out", "polarity": "resource", "resource_kind": "biomass"}]}
	var forest_ids := _handle_ids({"type": "plant", "specs": {"food_forest": true}}, statics)
	var field_ids := _handle_ids({"type": "plant", "specs": {"field_id": "fld_t"}}, statics)
	_ok(forest_ids.has("fresh_out") and forest_ids.has("biomass_out") and field_ids.has("fresh_out")
		and field_ids.has("residue_out") and not field_ids.has("harvest_out") and not field_ids.has("biomass_out"),
		"a food forest and a field both have fresh_out; biomass_out / residue_out are unchanged")
	var kinds_ok := true
	for hd in GraphPortService.resolved_handles({"type": "plant", "specs": {"field_id": "fld_t"}}, statics):
		if str((hd as Dictionary)["id"]) == "fresh_out":
			kinds_ok = kinds_ok and str((hd as Dictionary)["resource_kind"]) == "fresh_crop"
		if str((hd as Dictionary)["id"]) == "residue_out":
			kinds_ok = kinds_ok and str((hd as Dictionary)["resource_kind"]) == "biomass"
	_ok(kinds_ok, "fresh_out carries fresh_crop, residue_out still carries biomass")


func _handle_ids(item: Dictionary, statics: Dictionary) -> Array:
	var ids: Array = []
	for hd in GraphPortService.resolved_handles(item, statics):
		ids.append(str((hd as Dictionary).get("id", "")))
	return ids


# ---------------------------------------------------------------------------
# The engine
# ---------------------------------------------------------------------------

## A stand-in for the chore board: the progress the test wants back, -1 = no crew.
class StubCrew extends RefCounted:
	var progress := -1.0
	var calls: Array = []

	func pick(req: Dictionary) -> float:
		calls.append(req.duplicate())
		return progress if bool(req.get("want", false)) else -1.0


func _forest(extra: Dictionary = {}) -> Dictionary:
	var s := {"name": "Orchard", "food_forest": true, "osm_tag": "veg_t", "area_m2": 4000.0,
		"food_trees": 50, "food_kg_per_year": 1000.0, "food_potential_kg_per_year": 1000.0,
		"food_kcal_per_kg": 520.0, "food_dominant": "apple", "harvest_start_doy": 150,
		"harvest_end_doy": 200, "litter_kg_year": 0.0, "litter_potential_kg_per_year": 0.0}
	s.merge(extra, true)
	return s


func _store(id: String, kind: String, cap: float, extra: Dictionary = {}) -> Dictionary:
	var sp := {"name": id, "resource_kind": kind, "capacity_qty": cap, "capacity_unit": "kg", "level": 0.0}
	sp.merge(extra, true)
	return {"id": id, "type": "resource", "x": 0.0, "y": 300.0, "width": 90.0, "height": 100.0, "specs": sp}


func _world(node_id: String, node_specs: Dictionary, stores: Array, wires: Array) -> Array:
	var model = load("res://system_graph/data/graph_model.gd").new()
	model.add_item({"id": node_id, "type": "plant", "x": 100.0, "y": 150.0, "width": 160.0,
		"height": 130.0, "specs": node_specs})
	for s in stores:
		model.add_item(s)
	for w in wires:
		model.add_connection({"polarity": "resource", "resource_type": str(w[2]), "source_item_id": node_id,
			"source_handle_id": str(w[0]), "target_item_id": str(w[1]), "target_handle_id": "input"})
	var eng = load("res://system_graph/resource_flow_engine.gd").new()
	eng.setup(model, null)
	eng.rain_rate_override_mmh = 0.0
	eng.sun_ghi_override_wm2 = 400.0
	eng.wind_temp_override_c = 20.0
	return [model, eng]


func _steps(eng, from_h: float, n: int) -> void:
	for i in n:
		eng.simulate_step_for_test(from_h + float(i), 1.0)


## Seconds-free reading of a store: the TIMELINE's level after the last step (the
## spec's `level` is only rewritten past a threshold), times its capacity.
var _dt := 1.0


func _kg(w: Array, id: String) -> float:
	var tl: ResourceTimeline = w[1]._timelines.get(id) as ResourceTimeline
	var cap := float(w[0].get_item(id).get("specs", {}).get("capacity_qty", 0.0))
	return tl.level_at(float(w[1]._last_abs_hours) + _dt) * cap if tl != null else 0.0


func _specs(model, id: String) -> Dictionary:
	return model.get_item(id).get("specs", {}) as Dictionary


func _test_engine_free() -> void:
	var w := _world("orch", _forest(), [_store("fresh", "fresh_crop", 100000.0),
		_store("food", "food", 100000.0), _store("bio", "biomass", 100000.0)],
		[["fresh_out", "fresh", "fresh_crop"], ["biomass_out", "bio", "biomass"]])
	var model = w[0]
	var eng = w[1]
	eng.simulate_step_for_test(0.0, 0.0)
	_steps(eng, 1.0, 48)
	var node := _specs(model, "orch")
	var fresh := _specs(model, "fresh")
	var picked := float(node.get("fresh_picked_kg", 0.0))
	_ok(picked > 20.0 and _near(_kg(w, "fresh"), picked, 0.01),
		"free labour picks into the connected store as the fruit comes (%.1f kg picked, %.1f in the store)" % [picked, _kg(w, "fresh")])
	_ok(float(node.get("crop_held_kg", 1.0)) < 0.5, "the tree holds almost nothing: a pick takes exactly what it holds (%.3f kg)" % float(node.get("crop_held_kg", 0.0)))
	var lots: Array = fresh.get("lots", [])
	_ok(lots.size() == 1 and str((lots[0] as Dictionary)["species"]) == "apple" and float(fresh.get("kcal_per_kg", 0.0)) == 520.0
		and _near(float((lots[0] as Dictionary)["kg"]), picked, 0.01), "one apple lot at 520 kcal/kg after 48 ticks, not a row per tick")
	_ok(_kg(w, "food") == 0.0 and _specs(model, "food").get("lots", null) == null,
		"the food store is unchanged by a pick")
	# Close the window: whatever is still held falls as biomass.
	var bio_before := _kg(w, "bio")
	var node2 := _specs(model, "orch")
	node2["crop_held_kg"] = 40.0
	node2["harvest_end_doy"] = 160   # today is day 166: the window is shut
	_steps(eng, 49.0, 3)
	_ok(_kg(w, "bio") - bio_before > 39.0 and float(_specs(model, "orch").get("crop_held_kg", 1.0)) == 0.0
		and _near(_kg(w, "fresh"), picked, 0.01), "outside the window the unpicked fruit falls as biomass and nothing more is picked")


func _test_engine_refusals() -> void:
	# A food store on fresh_out, and an unwired node: the kg stay on the tree.
	var w := _world("orch", _forest(), [_store("food", "food", 100000.0)], [["fresh_out", "food", "food"]])
	w[1].simulate_step_for_test(0.0, 0.0)
	_steps(w[1], 1.0, 12)
	_ok(_kg(w, "food") == 0.0 and float(_specs(w[0], "orch").get("crop_held_kg", 0.0)) > 5.0
		and float(_specs(w[0], "orch").get("fresh_picked_kg", 0.0)) == 0.0,
		"a food store on fresh_out takes nothing: the fruit stays on the tree")
	var u := _world("orch", _forest(), [], [])
	u[1].simulate_step_for_test(0.0, 0.0)
	_steps(u[1], 1.0, 12)
	_ok(float(_specs(u[0], "orch").get("crop_held_kg", 0.0)) > 5.0 and float(_specs(u[0], "orch").get("fresh_picked_kg", 0.0)) == 0.0,
		"free labour does not credit when nothing is connected")
	# A 5 kg store fills; the rest stays held, then falls at the window's end.
	var f := _world("orch", _forest(), [_store("fresh", "fresh_crop", 5.0), _store("bio", "biomass", 100000.0)],
		[["fresh_out", "fresh", "fresh_crop"], ["biomass_out", "bio", "biomass"]])
	f[1].simulate_step_for_test(0.0, 0.0)
	_steps(f[1], 1.0, 24)
	var fresh_kg := _kg(f, "fresh")
	_ok(fresh_kg <= 5.0 * 0.999 and fresh_kg > 4.0 and float(_specs(f[0], "orch").get("crop_held_kg", 0.0)) > 5.0,
		"headroom caps the pick: a 5 kg store holds %.2f kg and the rest stays on the tree" % fresh_kg)
	var held_open := float(_specs(f[0], "orch").get("crop_held_kg", 0.0))
	_specs(f[0], "orch")["harvest_end_doy"] = 160
	_steps(f[1], 25.0, 2)
	_ok(_kg(f, "bio") >= held_open - 0.01 and float(_specs(f[0], "orch").get("crop_held_kg", 1.0)) == 0.0,
		"what a full store left on the tree falls as biomass at the window's end (%.1f kg)" % _kg(f, "bio"))
	# A store added after the fall does not bring the fruit back.
	_ok(_kg(f, "fresh") <= 5.0 * 0.999 + 1.0e-6, "a closed window picks nothing more")


func _test_engine_people() -> void:
	var crew := StubCrew.new()
	var w := _world("orch", _forest({"labour": "people", "crop_held_kg": 100.0}),
		[_store("fresh", "fresh_crop", 100000.0)], [["fresh_out", "fresh", "fresh_crop"]])
	var model = w[0]
	var eng = w[1]
	eng.simulate_step_for_test(0.0, 0.0)
	# No board registered: the crop stays where it is.
	_steps(eng, 1.0, 2)
	_ok(_kg(w, "fresh") == 0.0, "people with no crew leave the crop on the tree")
	eng.register_fresh_pick_provider(Callable(crew, "pick"))
	crew.progress = -1.0
	_steps(eng, 3.0, 2)
	_ok(_kg(w, "fresh") == 0.0, "a crew that cannot take the chore picks nothing")
	crew.progress = 0.5
	_steps(eng, 5.0, 1)
	var base := float(_specs(model, "orch").get("fresh_pick_base", 0.0))
	var first := _kg(w, "fresh")
	_ok(first > 0.0 and _near(first, base * 0.5, 0.01), "a chore half done moves half its base (%.2f of %.2f)" % [first, base])
	_steps(eng, 6.0, 3)
	_ok(_near(_kg(w, "fresh"), first, 0.01), "the same 0.5 applied again does not move it twice")
	var req: Dictionary = crew.calls[crew.calls.size() - 1]
	_ok(_near(float(req["hours"]), FoodHarvest.hours_for(base), 1.0e-9) and str(req["tag"]) == "veg_t" and bool(req["want"]),
		"the engine asks for a chore of hours_for(base), with the node's tag")
	crew.progress = 1.0
	_steps(eng, 9.0, 1)
	_ok(_near(_kg(w, "fresh"), base, 0.01), "the finished chore has moved the whole base, no more")
	var lots: Array = _specs(model, "fresh").get("lots", [])
	_ok(lots.size() == 1 and str((lots[0] as Dictionary)["species"]) == "apple", "the crew's pick is an apple lot")
	_specs(model, "orch")["harvest_end_doy"] = 160
	crew.calls.clear()
	_steps(eng, 10.0, 1)
	_ok(not bool(_specs(model, "orch").get("fresh_chore_on", true)) and not crew.calls.is_empty()
		and not bool((crew.calls[0] as Dictionary)["want"]), "the chore is taken off the board when the window closes")


func _test_engine_field() -> void:
	_dt = 24.0
	var w := _world("fld", {"name": "Maize field", "field_id": "fld_t", "crop": "maize", "area_m2": 1000.0,
			"labour": "free", "climate_factor": 1.0, "flooded": false, "osm_tag": "veg_f",
			"fresh_held_kg": 0.0},
		[_store("fresh", "fresh_crop", 1000000.0), _store("straw", "biomass", 1000000.0),
			_store("food", "food", 1000000.0)],
		[["fresh_out", "fresh", "fresh_crop"], ["residue_out", "straw", "biomass"]])
	var model = w[0]
	var eng = w[1]
	eng.rain_rate_override_mmh = 0.3
	eng.simulate_step_for_test(0.0, 0.0)
	var h := 0.0
	while h < 160.0 * 24.0:
		h += 24.0
		eng.simulate_step_for_test(h, 24.0)
	var fresh := _specs(model, "fresh")
	var lots: Array = fresh.get("lots", [])
	_ok(_kg(w, "fresh") > 1.0 and lots.size() == 1 and str((lots[0] as Dictionary)["species"]) == "maize"
		and float(fresh.get("kcal_per_kg", 0.0)) == 3650.0, "a maize field's harvest lands in the store as maize at 3650 kcal/kg (%.1f kg)" % _kg(w, "fresh"))
	_ok(float(_specs(model, "fld").get("fresh_held_kg", 1.0)) < 0.01 and _kg(w, "food") == 0.0,
		"the field is emptied and the food store is untouched")
	# A field with nothing wired holds its crop, as before.
	var u := _world("fld", {"name": "Maize field", "field_id": "fld_t", "crop": "maize", "area_m2": 1000.0,
			"labour": "free", "climate_factor": 1.0, "flooded": false, "osm_tag": "veg_f", "fresh_held_kg": 0.0},
		[], [])
	u[1].rain_rate_override_mmh = 0.3
	u[1].simulate_step_for_test(0.0, 0.0)
	h = 0.0
	while h < 160.0 * 24.0:
		h += 24.0
		u[1].simulate_step_for_test(h, 24.0)
	_ok(float(_specs(u[0], "fld").get("fresh_held_kg", 0.0)) > 1.0, "an unconnected field keeps its crop fresh on the node")


# ---------------------------------------------------------------------------
# F-054 slice 4: FoodPreserve + engine crop_preserve
# ---------------------------------------------------------------------------

func _pin_convert(species: String, inlet_kg: float, inlet_kcal: float, override: String = "") -> Dictionary:
	return FoodPreserve.convert(inlet_kg, inlet_kcal, species, override)


func _test_preserve_convert() -> void:
	var apple := _pin_convert("apple", 100.0, 520.0)
	_ok(_near(float(apple["food_kg"]), 20.0) and _near(float(apple["biomass_kg"]), 5.0)
		and _near(float(apple["water_kg"]), 75.0),
		"fruit: 20 kg food, 5 kg peel, 75 kg water (not biomass)")
	_ok(_near(float(apple["food_kcal_per_kg"]), 0.85 * 520.0 / 0.20, 0.1),
		"fruit keeps 85 percent of kcal in the dried food (%f)" % float(apple["food_kcal_per_kg"]))
	var walnut := _pin_convert("walnut", 100.0, 6540.0)
	_ok(_near(float(walnut["food_kg"]), 45.0) and _near(float(walnut["biomass_kg"]), 55.0)
		and float(walnut["water_kg"]) == 0.0, "nut: food 45 kg, shells 55 kg")
	_ok(_near(float(walnut["food_kcal_per_kg"]), 0.90 * 6540.0 / 0.45, 0.5),
		"nut keeps 90 percent of kcal")
	var wheat := _pin_convert("wheat", 100.0, 3390.0)
	_ok(_near(float(wheat["food_kg"]), 88.0) and _near(float(wheat["biomass_kg"]), 12.0),
		"grain: food 88 kg, chaff 12 kg")
	_ok(_near(float(wheat["food_kcal_per_kg"]), 0.90 * 3390.0 / 0.88, 0.5),
		"grain keeps 90 percent of kcal")
	var potato := _pin_convert("potato", 100.0, 770.0)
	_ok(_near(float(potato["food_kg"]), 92.0) and _near(float(potato["biomass_kg"]), 8.0),
		"root: food 92 kg, trim 8 kg")
	_ok(_near(float(potato["food_kcal_per_kg"]), 0.90 * 770.0 / 0.92, 0.5),
		"root keeps 90 percent of kcal")
	_ok(FoodPreserve.recipe_for("apple") == FoodPreserve.RECIPE_FRUIT
		and FoodPreserve.recipe_for("walnut") == FoodPreserve.RECIPE_NUT
		and FoodPreserve.recipe_for("wheat") == FoodPreserve.RECIPE_GRAIN
		and FoodPreserve.recipe_for("potato") == FoodPreserve.RECIPE_ROOT,
		"auto recipe from species")
	_ok(FoodPreserve.recipe_for("apple", "grain") == FoodPreserve.RECIPE_GRAIN
		and _near(float(_pin_convert("apple", 10.0, 520.0, "grain")["food_kg"]), 8.8, 1.0e-6),
		"preserve_recipe override beats species")
	var coalesced: Array = FreshCrop.add_lot([], "maize", 5.0, 3650.0)
	coalesced = FreshCrop.add_lot(coalesced, "maize", 3.0, 3650.0)
	_ok(coalesced.size() == 1 and _near(float((coalesced[0] as Dictionary)["kg"]), 8.0),
		"second deposit of the same species coalesces to one food lot")
	_ok(ResourceKinds.normalize_kind("fresh_crop") != "food",
		"fresh_crop is still not food before preserve")
	_ok(_near(FoodPreserve.hours_for(1000.0), 8.0) and _near(FoodPreserve.hours_for(0.05), FoodPreserve.MIN_HOURS),
		"preserve labour 8 h per tonne inlet")


func _test_preserve_draw() -> void:
	var lots: Array = FreshCrop.add_lot([], "apple", 30.0, 520.0)
	lots = FreshCrop.draw_lot(lots, "apple", 12.0)
	_ok(_near(FreshCrop.total_kg(lots), 18.0), "draw_lot subtracts the species row")
	lots = FreshCrop.draw_lot(lots, "apple", 20.0)
	_ok(lots.is_empty(), "draw_lot drops an emptied lot")


func _preserve_proc_specs(extra: Dictionary = {}) -> Dictionary:
	var s := {
		"name": "Crop Preserve", "role": "crop_preserve", "labour": "free",
		"inputs": [{"kind": "fresh_crop", "rate": 10.0, "unit": "kg/h"}],
		"outputs": [
			{"kind": "food", "rate": 2.0, "unit": "kg/h"},
			{"kind": "biomass", "rate": 0.5, "unit": "kg/h"},
		],
		"preserve_recipe": "",
	}
	s.merge(extra, true)
	return s


func _proc_world(proc_id: String, proc_specs: Dictionary, stores: Array, wires: Array) -> Array:
	var model = load("res://system_graph/data/graph_model.gd").new()
	model.add_item({"id": proc_id, "type": "processor", "x": 100.0, "y": 150.0, "width": 150.0,
		"height": 130.0, "specs": proc_specs})
	for s in stores:
		model.add_item(s)
	for w in wires:
		model.add_connection({"polarity": "resource", "resource_type": str(w[2]),
			"source_item_id": str(w[0]), "source_handle_id": str(w[1]),
			"target_item_id": str(w[3]), "target_handle_id": str(w[4])})
	var eng = load("res://system_graph/resource_flow_engine.gd").new()
	eng.setup(model, null)
	return [model, eng]


func _test_engine_preserve() -> void:
	_dt = 1.0
	var fresh_lots: Array = FreshCrop.add_lot([], "apple", 50.0, 520.0)
	var w := _proc_world("dry", _preserve_proc_specs(), [
			_store("fresh", "fresh_crop", 1000.0, {"lots": fresh_lots, "kcal_per_kg": 520.0,
				"level": 0.05}),
			_store("food", "food", 100000.0),
			_store("bio", "biomass", 100000.0),
		], [
			["fresh", "output", "fresh_crop", "dry", "res_in_0"],
			["dry", "res_out_0", "food", "food", "input"],
			["dry", "res_out_1", "biomass", "bio", "input"],
		])
	var eng = w[1]
	eng.simulate_step_for_test(0.0, 0.0)
	eng.simulate_step_for_test(1.0, 1.0)
	_ok(_kg(w, "fresh") < 1.0 and _kg(w, "food") > 9.0,
		"free preserve moves apple fresh_crop into the food store (%.1f kg food)" % _kg(w, "food"))
	var fsp := _specs(w[0], "food")
	var flots: Array = fsp.get("lots", [])
	_ok(flots.size() == 1 and str((flots[0] as Dictionary)["species"]) == "apple"
		and _near(float(fsp.get("kcal_per_kg", 0.0)), 0.85 * 520.0 / 0.20, 0.5),
		"food lot is apple with dried kcal/kg")
	_ok(_kg(w, "bio") > 2.0 and _kg(w, "bio") < 3.0,
		"peel biomass lands on the wired bin (%.2f kg)" % _kg(w, "bio"))
	_ok(ResourceKinds.normalize_kind(str(_specs(w[0], "fresh").get("resource_kind", ""))) == "fresh_crop",
		"the inlet stays kind fresh_crop (only the outlet is food)")


# ---------------------------------------------------------------------------
# F-054 slice 11: InsectBin
# ---------------------------------------------------------------------------

const BIG := 1.0e9


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f != null else ""


func _test_insect_bin() -> void:
	for rc in InsectBin.recipes():
		var r := InsectBin.step(rc, 1.0, BIG, BIG)
		var food := float(r["food_kg"])
		var comp := float(r["compost_kg"])
		_ok(bool(r["ok"]) and food < 1.0 and comp > 0.0 and food + comp < 1.0
			and _near(float(r["consumed_kg"]), 1.0) and _near(float(r["loss_kg"]), 1.0 - food - comp),
			"%s: food %.3f < 1, compost %.3f > 0, food + compost < inlet, loss is the rest" % [rc, food, comp])
	_ok(not InsectBin.accepts(InsectBin.RECIPE_CRICKET, "food_waste")
		and not InsectBin.accepts(InsectBin.RECIPE_MEALWORM, "food_waste")
		and not InsectBin.accepts(InsectBin.RECIPE_CRICKET, "kitchen_waste"),
		"cricket and mealworm refuse food_waste")
	_ok(InsectBin.accepts(InsectBin.RECIPE_BSFL, "food_waste") and not InsectBin.accepts(InsectBin.RECIPE_BSFL, "biomass")
		and InsectBin.accepts(InsectBin.RECIPE_MEALWORM, "biomass") and InsectBin.accepts(InsectBin.RECIPE_CRICKET, "biomass")
		and not InsectBin.accepts("grasshopper", "biomass"),
		"bsfl takes food_waste and refuses biomass; mealworm and cricket take biomass; an unknown recipe takes nothing")
	var nofood := InsectBin.step("bsfl", 1.0, 0.0, BIG)
	_ok(float(nofood["food_kg"]) == 0.0 and float(nofood["compost_kg"]) == 0.0 and float(nofood["consumed_kg"]) == 0.0
		and not bool(nofood["ok"]) and float(nofood["fill"]) == 0.0,
		"a food room of 0 stops the bin: no food, no compost, nothing consumed")
	var full := InsectBin.step("bsfl", 1.0, BIG, BIG)
	var half := InsectBin.step("bsfl", 1.0, float(full["food_kg"]) * 0.5, BIG)
	_ok(_near(float(half["food_kg"]), float(full["food_kg"]) * 0.5) and _near(float(half["compost_kg"]), float(full["compost_kg"]) * 0.5)
		and _near(float(half["consumed_kg"]), 0.5) and _near(float(half["fill"]), 0.5),
		"a food room for half the food gives half the compost too, half the inlet used, fill 0.5")
	var nocomp := InsectBin.step("bsfl", 1.0, BIG, 0.0)
	var halfc := InsectBin.step("bsfl", 1.0, BIG, float(full["compost_kg"]) * 0.5)
	_ok(float(nocomp["food_kg"]) == 0.0 and not bool(nocomp["ok"])
		and _near(float(halfc["food_kg"]), float(full["food_kg"]) * 0.5),
		"a full compost outlet stops the bin too; half the room halves the food")
	_ok(float(full["fill"]) == 1.0 and float(InsectBin.step("bsfl", 0.0, BIG, BIG)["fill"]) == 0.0,
		"fill is 1 when the whole offer is taken, 0 when nothing is offered")
	var a := InsectBin.step("cricket", 3.7, 0.5, 0.9)
	var b := InsectBin.step("cricket", 3.7, 0.5, 0.9)
	_ok(a == b, "two identical steps match (no RNG)")
	var kcal_ok := true
	var detail := ""
	for rc in InsectBin.recipes():
		var r2 := InsectBin.step(rc, 1.0, BIG, BIG)
		var kin := InsectBin.inlet_kcal_per_kg(InsectBin.inlet_kind(rc))
		var kout := float(r2["food_kg"]) * float(r2["kcal_per_kg"])
		kcal_ok = kcal_ok and kout < kin and kout > 0.0 and float(r2["kcal_per_kg"]) == 4000.0
		detail += " %s %.0f<%.0f" % [rc, kout, kin]
	_ok(kcal_ok, "food kcal < inlet kcal for 1 kg of each recipe:" + detail)
	_ok(_near(InsectBin.inlet_kcal_per_kg("biomass"), 13.51 * 1000.0 / 4.184, 1.0e-6)
		and _near(InsectBin.inlet_kcal_per_kg("food_waste"), 930.0, 1.0e-6),
		"inlet kcal: biomass from lhv_mj_kg, food_waste by Atwater (930 kcal/kg)")
	_ok(float((CompositionData.KINDS["food"] as Dictionary)["food_mj_kg"]) == 6.97,
		"the generic food composition row is unchanged (food_mj_kg 6.97)")
	_ok(_near(InsectBin.hours_for("bsfl", 1000.0), 2.0) and _near(InsectBin.hours_for("mealworm", 1000.0), 8.0)
		and _near(InsectBin.hours_for("cricket", 1000.0), 10.0) and InsectBin.hours_for("nope", 1000.0) == 0.0,
		"labour: bsfl 2, mealworm 8, cricket 10 person-hours per tonne of inlet")
	_ok(InsectBin.recipe_of({}) == "bsfl" and InsectBin.recipe_of({"recipe": "Cricket"}) == "cricket"
		and InsectBin.recipe_of({"recipe": "locust"}) == "" and not bool(InsectBin.step("", 1.0, BIG, BIG)["ok"]),
		"recipe_of defaults to bsfl; an unknown recipe is refused by step")
	_ok(_near(InsectBin.fill_of(25.0, 100.0), 0.25) and InsectBin.fill_of(5.0, 0.0) == 0.0 and InsectBin.fill_of(500.0, 100.0) == 1.0,
		"fill_of is held over capacity, clamped")
	var preset := ComponentPresets.find_preset_by_label("Insect Bin")
	var ps: Dictionary = preset.get("specs", {})
	_ok(str(preset.get("type", "")) == "processor" and str(ps.get("role", "")) == "insect_bin" and str(ps.get("recipe", "")) == "bsfl"
		and str(ps.get("air", "")) == "oxidize" and float(ps.get("watts", 1.0)) == 0.0
		and ResourceKinds.normalize_kind(str((ps["inputs"] as Array)[0]["kind"])) == "food_waste"
		and _near(float((ps["outputs"] as Array)[0]["rate"]), 0.15) and _near(float((ps["outputs"] as Array)[1]["rate"]), 0.25)
		and PresetBalance.EXCEPTIONS.has("Insect Bin"),
		"the Insect Bin preset: bsfl, oxidize, 1 kg/h in, 0.15 food + 0.25 compost out, an EXCEPTIONS entry")
	_ok(InsectBin.mesh().get_surface_count() == 1, "the bin mesh is one box surface")
	var eng_text := _read_text("res://system_graph/resource_flow_engine.gd")
	var at_role := eng_text.find("\"role\", \"\")) == \"insect_bin\"")
	var at_generic := eng_text.find("var proc_role := str(specs.get(\"role\", \"\"))")
	var ret := eng_text.find("return", at_role)
	_ok(at_role > 0 and at_generic > at_role and ret > at_role and ret < at_generic
		and eng_text.find("_process_insect_bin(item, specs, net_rates, _dt, abs_h)") > 0,
		"the engine tests role insect_bin and returns before the generic processor")
	var sh := _read_text("res://core/food/insect_bin.gdshader")
	_ok(sh.contains("uniform float fill") and not sh.to_lower().contains("particles") and not sh.contains("instance uniform"),
		"the shader has uniform float fill, no particles, no instance uniform")


func _insect_specs(extra: Dictionary = {}) -> Dictionary:
	var s := {
		"name": "Insect Bin", "role": "insect_bin", "recipe": "bsfl", "labour": "free",
		"inputs": [{"kind": "food_waste", "rate": 10.0, "unit": "kg/h"}],
		"outputs": [
			{"kind": "food", "rate": 1.5, "unit": "kg/h"},
			{"kind": "compost", "rate": 2.5, "unit": "kg/h"},
		],
	}
	s.merge(extra, true)
	return s


func _insect_world(proc_specs: Dictionary, in_kind: String, in_level: float, food_cap: float = 1000.0) -> Array:
	return _proc_world("bin", proc_specs, [
			_store("src", in_kind, 1000.0, {"level": in_level}),
			_store("food", "food", food_cap),
			_store("comp", "compost", 1000.0),
		], [
			["src", "output", in_kind, "bin", "res_in_0"],
			["bin", "res_out_0", "food", "food", "input"],
			["bin", "res_out_1", "compost", "comp", "input"],
		])


func _test_insect_engine() -> void:
	_dt = 1.0
	var w := _insect_world(_insect_specs(), "food_waste", 0.05)
	w[1].simulate_step_for_test(0.0, 0.0)
	w[1].simulate_step_for_test(1.0, 1.0)
	var fsp := _specs(w[0], "food")
	var flots: Array = fsp.get("lots", [])
	_ok(_near(_kg(w, "food"), 1.5, 0.01) and _near(_kg(w, "comp"), 2.5, 0.01) and _near(_kg(w, "src"), 40.0, 0.01),
		"bsfl turns 10 kg of food waste into 1.5 food + 2.5 compost, 6 kg gone (%.2f / %.2f / %.2f)" % [_kg(w, "food"), _kg(w, "comp"), _kg(w, "src")])
	_ok(flots.size() == 1 and str((flots[0] as Dictionary)["species"]) == "bsfl" and float(fsp.get("kcal_per_kg", 0.0)) == 4000.0,
		"the food lot is bsfl at 4000 kcal/kg")
	var node := _specs(w[0], "bin")
	_ok(_near(float(node.get("insect_fill", -1.0)), 0.05, 1.0e-6), "insect_fill is the inlet's held share")
	var capped := _insect_world(_insect_specs(), "food_waste", 0.05, 10.0)
	capped[1].simulate_step_for_test(0.0, 0.0)
	capped[1].simulate_step_for_test(1.0, 1.0)
	_ok(_kg(capped, "food") <= 10.0 * 0.999 and _kg(capped, "food") >= 0.0,
		"a tiny food store is never overfilled")
	var wrong := _insect_world(_insect_specs(), "biomass", 0.05)
	wrong[1].simulate_step_for_test(0.0, 0.0)
	wrong[1].simulate_step_for_test(1.0, 1.0)
	_ok(_kg(wrong, "food") == 0.0 and _kg(wrong, "comp") == 0.0 and _near(_kg(wrong, "src"), 50.0, 0.01),
		"a bsfl bin on a biomass tank moves nothing")
	var none := _insect_world(_insect_specs({"labour": "machines"}), "food_waste", 0.05)
	none[1].simulate_step_for_test(0.0, 0.0)
	none[1].simulate_step_for_test(1.0, 1.0)
	_ok(_kg(none, "food") == 0.0 and _near(_kg(none, "src"), 50.0, 0.01), "labour none moves nothing")
	var mw := _insect_world(_insect_specs({"recipe": "mealworm"}), "biomass", 0.05)
	mw[1].simulate_step_for_test(0.0, 0.0)
	mw[1].simulate_step_for_test(1.0, 1.0)
	_ok(_near(_kg(mw, "food"), 2.5, 0.01) and _near(_kg(mw, "comp"), 4.0, 0.01),
		"mealworm turns 10 kg of biomass into 2.5 food + 4 compost")
	var mwfw := _insect_world(_insect_specs({"recipe": "mealworm"}), "food_waste", 0.05)
	mwfw[1].simulate_step_for_test(0.0, 0.0)
	mwfw[1].simulate_step_for_test(1.0, 1.0)
	_ok(_kg(mwfw, "food") == 0.0, "a mealworm bin refuses a food_waste tank")


# ---------------------------------------------------------------------------
# F-054 slice 12a: MushroomBed
# ---------------------------------------------------------------------------

func _test_mushroom_bed() -> void:
	var full := MushroomBed.step(10.0, BIG)
	_ok(bool(full["ok"]) and _near(float(full["flush_kg"]), 7.0) and float(full["compost_kg"]) > 0.0
		and _near(float(full["water_kg"]), 1.0) and _near(float(full["consumed_kg"]), 10.0)
		and _near(MushroomBed.BE, 0.70) and MushroomBed.FLUSHES == 1.0 and MushroomBed.CYCLE_DAYS == 21.0,
		"10 kg straw → 7 kg flush, compost > 0, 1 kg of water taken up, one flush, 21-day label")
	var stopped := MushroomBed.step(10.0, 0.0)
	_ok(float(stopped["flush_kg"]) == 0.0 and float(stopped["consumed_kg"]) == 0.0 and not bool(stopped["ok"]),
		"a compost room of 0 stops the bed")
	var half := MushroomBed.step(10.0, float(full["compost_kg"]) * 0.5)
	_ok(_near(float(half["flush_kg"]), 3.5) and _near(float(half["compost_kg"]), 2.0) and _near(float(half["consumed_kg"]), 5.0),
		"half the compost room halves the flush too")
	var kin := MushroomBed.substrate_kcal_per_kg()
	_ok(7.0 * MushroomBed.KCAL_PER_KG < 10.0 * kin and MushroomBed.KCAL_PER_KG == 330.0 and kin > 3000.0,
		"7 kg of flush at 330 kcal/kg is less than 10 kg of biomass (%.0f)" % kin)
	_ok(float((CompositionData.KINDS["food"] as Dictionary)["food_mj_kg"]) == 6.97,
		"the generic food composition row is unchanged (food_mj_kg 6.97)")
	var young := MushroomBed.fall(7.0, 0.0, 119.0)
	var old := MushroomBed.fall(7.0, 0.0, 120.0)
	_ok(_near(float(young["held_kg"]), 7.0) and float(young["biomass_kg"]) == 0.0
		and float(old["held_kg"]) == 0.0 and _near(float(old["biomass_kg"]), 7.0)
		and float(old["ready_h"]) == -1.0 and not old.has("food_kg"),
		"a hold is intact at 119 h and is all biomass, not food, at 120 h")
	var picked := MushroomBed.pick(7.0, 1.0, 100.0, "fresh_crop")
	var refused := MushroomBed.pick(7.0, 1.0, 100.0, "food")
	var partial := MushroomBed.pick(7.0, 1.0, 2.0, "fresh_crop")
	_ok(float(picked["left_kg"]) == 0.0 and _near(float(picked["taken_kg"]), 7.0)
		and float(refused["taken_kg"]) == 0.0 and _near(float(refused["left_kg"]), 7.0)
		and _near(float(partial["left_kg"]), 5.0),
		"a pick into fresh_crop leaves the hold; kind food takes nothing; a full store leaves the rest")
	_ok(MushroomBed.step(4.0, 3.0) == MushroomBed.step(4.0, 3.0)
		and MushroomBed.fall(3.0, 0.0, 120.0) == MushroomBed.fall(3.0, 0.0, 120.0),
		"two identical steps and falls match")
	_ok(_near(MushroomBed.fill_of(25.0, 100.0), 0.25) and MushroomBed.fill_of(5.0, 0.0) == 0.0
		and MushroomBed.accepts("biomass") and not MushroomBed.accepts("food_waste"),
		"fill_of is held over capacity; the bed takes biomass and refuses food_waste")
	var preset := ComponentPresets.find_preset_by_label("Mushroom Bed")
	var ps: Dictionary = preset.get("specs", {})
	_ok(str(preset.get("type", "")) == "processor" and str(ps.get("role", "")) == "mushroom_bed"
		and str(ps.get("species", "")) == "oyster" and str(ps.get("air", "")) == "oxidize"
		and _near(float((ps["outputs"] as Array)[0]["rate"]), 0.70)
		and _near(float((ps["outputs"] as Array)[1]["rate"]), 0.40)
		and PresetBalance.EXCEPTIONS.has("Mushroom Bed"),
		"the Mushroom Bed preset: oyster, oxidize, 0.70 fresh + 0.40 compost, an EXCEPTIONS entry")
	_ok(MushroomBed.mesh().get_surface_count() == 1, "the bed mesh is one box surface")
	var eng_text := _read_text("res://system_graph/resource_flow_engine.gd")
	var at_role := eng_text.find("\"role\", \"\")) == \"mushroom_bed\"")
	var at_generic := eng_text.find("var proc_role := str(specs.get(\"role\", \"\"))")
	var ret := eng_text.find("return", at_role)
	_ok(at_role > 0 and at_generic > at_role and ret > at_role and ret < at_generic
		and eng_text.find("_process_mushroom_bed(item, specs, net_rates, _dt, abs_h)") > 0,
		"the engine tests role mushroom_bed and returns before the generic processor")
	var sh := _read_text("res://core/food/mushroom_bed.gdshader")
	_ok(sh.contains("uniform float fill") and not sh.to_lower().contains("particles") and not sh.contains("instance uniform"),
		"the shader has uniform float fill, no particles, no instance uniform")


func _mushroom_specs(extra: Dictionary = {}) -> Dictionary:
	var s := {
		"name": "Mushroom Bed", "role": "mushroom_bed", "labour": "free",
		"inputs": [{"kind": "biomass", "rate": 10.0, "unit": "kg/h"}],
		"outputs": [
			{"kind": "fresh_crop", "rate": 7.0, "unit": "kg/h"},
			{"kind": "compost", "rate": 4.0, "unit": "kg/h"},
		],
	}
	s.merge(extra, true)
	return s


func _mushroom_world(proc_specs: Dictionary, in_kind: String, in_level: float, in_cap: float, with_fresh: bool) -> Array:
	var stores: Array = [
		_store("src", in_kind, in_cap, {"level": in_level}),
		_store("comp", "compost", 1000.0),
		_store("food", "food", 1000.0),
	]
	var wires: Array = [
		["src", "output", in_kind, "bed", "res_in_0"],
		["bed", "res_out_1", "compost", "comp", "input"],
	]
	if with_fresh:
		stores.append(_store("fresh", "fresh_crop", 1000.0))
		wires.append(["bed", "res_out_0", "fresh_crop", "fresh", "input"])
	return _proc_world("bed", proc_specs, stores, wires)


func _test_mushroom_engine() -> void:
	_dt = 1.0
	var w := _mushroom_world(_mushroom_specs(), "biomass", 0.05, 1000.0, true)
	w[1].simulate_step_for_test(0.0, 0.0)
	w[1].simulate_step_for_test(1.0, 1.0)
	var fsp := _specs(w[0], "fresh")
	var flots: Array = fsp.get("lots", [])
	_ok(_near(_kg(w, "fresh"), 7.0, 0.05) and _near(_kg(w, "comp"), 4.0, 0.05)
		and _near(_kg(w, "src"), 40.0, 0.05) and _kg(w, "food") == 0.0,
		"10 kg of straw becomes 7 fresh + 4 compost, and the food store stays empty (%.2f / %.2f / %.2f)" % [_kg(w, "fresh"), _kg(w, "comp"), _kg(w, "src")])
	_ok(flots.size() == 1 and str((flots[0] as Dictionary)["species"]) == "oyster"
		and float(fsp.get("kcal_per_kg", 0.0)) == 330.0,
		"the fresh lot is oyster at 330 kcal/kg")
	var node := _specs(w[0], "bed")
	_ok(_near(float(node.get("flush_held_kg", -1.0)), 0.0) and _near(float(node.get("fill", -1.0)), 0.05),
		"a picked flush leaves the hold; fill is the inlet's held share")
	var held := _mushroom_world(_mushroom_specs(), "biomass", 1.0, 10.0, false)
	held[1].simulate_step_for_test(0.0, 0.0)
	held[1].simulate_step_for_test(0.0, 1.0)
	var mid := _specs(held[0], "bed")
	_ok(_near(float(mid.get("flush_held_kg", 0.0)), 7.0, 0.05) and float(mid.get("mushroom_fallen_kg", 0.0)) == 0.0
		and _kg(held, "food") == 0.0,
		"with no fresh store the flush stays on the bed")
	var inputs: Array = mid.get("inputs", [])
	(inputs[0] as Dictionary)["rate"] = 0.0
	held[1].simulate_step_for_test(120.0, 1.0)
	var late := _specs(held[0], "bed")
	_ok(_near(float(late.get("flush_held_kg", -1.0)), 0.0) and _near(float(late.get("mushroom_fallen_kg", 0.0)), 7.0, 0.05)
		and _kg(held, "food") == 0.0,
		"after 5 days the unharvested flush is biomass, not food")
	var none := _mushroom_world(_mushroom_specs({"labour": "machines"}), "biomass", 0.05, 1000.0, true)
	none[1].simulate_step_for_test(0.0, 0.0)
	none[1].simulate_step_for_test(0.0, 1.0)
	_ok(_kg(none, "fresh") == 0.0 and _near(_kg(none, "src"), 50.0, 0.05)
		and float(_specs(none[0], "bed").get("flush_held_kg", -1.0)) == 0.0,
		"labour none converts nothing")
	var waste := _mushroom_world(_mushroom_specs(), "food_waste", 0.05, 1000.0, true)
	waste[1].simulate_step_for_test(0.0, 0.0)
	waste[1].simulate_step_for_test(0.0, 1.0)
	_ok(_kg(waste, "fresh") == 0.0 and _near(_kg(waste, "src"), 50.0, 0.05),
		"a bed on a food_waste tank moves nothing")


# ---------------------------------------------------------------------------
# F-054 slice 10a: CultureSurface (the pond / panel picture). No rate is tested
# here beyond the three presets' lue_g_per_mj staying put.
# ---------------------------------------------------------------------------

func _test_culture_surface() -> void:
	_ok(CultureSurface.density_of({}) == 0.0
		and CultureSurface.density_of({"name": "x", "lue_g_per_mj": 2.0}) == 0.0,
		"no established_pct and no biomass_kg_h: density 0")
	_ok(_near(CultureSurface.density_of({"established_pct": 40.0}), 0.4)
		and CultureSurface.density_of({"established_pct": 0.0}) == 0.0
		and CultureSurface.density_of({"established_pct": 150.0}) == 1.0,
		"established_pct 40 -> 0.4, 0 -> 0, 150 -> 1")
	_ok(_near(CultureSurface.density_of({"established_pct": 40.0, "biomass_kg_h": 0.02}), 0.4)
		and CultureSurface.density_of({"established_pct": 0.0, "biomass_kg_h": 5.0}) == 0.0,
		"established_pct wins over biomass_kg_h")
	_ok(_near(CultureSurface.density_of({"biomass_kg_h": 0.01}), 0.5)
		and CultureSurface.density_of({"biomass_kg_h": 1.0e9}) == 1.0
		and CultureSurface.density_of({"biomass_kg_h": -3.0}) == 0.0
		and _near(CultureSurface.PICTURE_KG_H, 0.02),
		"biomass_kg_h over PICTURE_KG_H 0.02: 0.01 -> 0.5, huge -> 1, negative -> 0")
	var dw := {"culture": "duckweed", "established_pct": 63.0}
	var az := {"culture": "azolla", "established_pct": 63.0}
	_ok(CultureSurface.density_of(dw) == CultureSurface.density_of(az)
		and CultureSurface.density_of({"culture": "duckweed", "biomass_kg_h": 0.007})
			== CultureSurface.density_of({"culture": "azolla", "biomass_kg_h": 0.007}),
		"duckweed and azolla with the same specs share one density")
	var tw := CultureSurface.tint_of("duckweed")
	var ta := CultureSurface.tint_of("azolla")
	_ok(tw.g > ta.g and tw.r < ta.r, "duckweed is greener than azolla (higher g, lower r)")
	_ok(CultureSurface.culture_of({"culture": "frogbit"}) == "azolla"
		and CultureSurface.culture_of({"culture": "clover"}) == "azolla"
		and CultureSurface.culture_of({}) == "azolla"
		and CultureSurface.culture_of({"culture": "chlorella"}) == "chlorella"
		and CultureSurface.culture_of({"culture": "spirulina"}) == "spirulina"
		and CultureSurface.culture_of({"culture": "duckweed"}) == "duckweed"
		and CultureSurface.tint_of("nonsense") == ta,
		"culture_of: unknown, clover and missing are azolla; the four names pass; unknown tint is azolla's")
	var sh := _read_text("res://vegetation/culture_surface.gdshader").to_lower()
	_ok(sh.contains("uniform float density") and sh.contains("uniform vec4 water_color")
		and sh.contains("uniform vec4 culture_color"),
		"the shader has density, water_color and culture_color uniforms")
	_ok(not sh.contains("frond") and not sh.contains("particles") and not sh.contains("instance uniform"),
		"the shader has no frond, no particles, no instance uniform")
	_ok(CultureSurface.mesh().get_surface_count() == 1
		and CultureSurface.mesh().surface_get_array_len(0) == 4,
		"the surface mesh is one flat quad")
	var want := {
		"Chlorella Photobioreactor Panel (10 m²)": ["chlorella", 2.0],
		"Spirulina Raceway Panel (10 m²)": ["spirulina", 1.8],
		"Azolla Pond (10 m²)": ["azolla", 0.45],
	}
	for label in want.keys():
		var specs: Dictionary = ComponentPresets.find_preset_by_label(label).get("specs", {})
		_ok(bool(specs.get("culture_surface", false)) and str(specs.get("culture", "")) == want[label][0]
			and _near(float(specs.get("lue_g_per_mj", -1.0)), float(want[label][1])),
			"%s: culture_surface with culture %s, lue_g_per_mj still %.2f" % [label, want[label][0], want[label][1]])
	var clover: Dictionary = ComponentPresets.find_preset_by_label("Clover Ley (50 m²)").get("specs", {})
	_ok(clover.size() > 0 and not clover.has("culture_surface"),
		"Clover Ley has no culture_surface")
