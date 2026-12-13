extends SceneTree

## CabinAir (F-053 phase 3a, the cabin-air contract): the gas maths, floors and
## caps, the leak, condensation, the CO2 growth factor, gas routing, the
## Population preset measured against NASA BVAD, a 10 m3 seal with one person,
## and seal discovery. Pure, offline. Run `--import` first (a new class_name):
##   Godot --headless --path . --script core/composition/cabin_air_selftest.gd
## Carries EXPECTED_CHECKS (a runtime error aborts a test function while the
## suite still prints PASS).

const EXPECTED_CHECKS := 78

## What the Population preset breathes through MassBalance, per person-day,
## measured 2026-12-12 (3b, after the scraps make-up was corrected: the
## biomass scraps now carry the food's own water and carbon, so the carbon
## that leaves as scraps is counted once instead of the 0.32 kg C/day the old
## make-up invented). NASA BVAD (Anderson, Ewert & Keener 2018,
## NASA/TP-2015-218570/REV1) is 0.82 kg O2 and 1.04 kg CO2: the preset is
## 74.6 % and 71.3 % of it, just outside +-25 %. The remaining gap is the
## food kind's carbon (0.276 vs about 0.32 kg C/day of a BVAD diet); closing it
## would mean inventing carbon, so it is recorded, not hidden. This pin moves
## only when the preset's food or rates change.
const POP_O2_KG_DAY := 0.611686
const POP_CO2_KG_DAY := 0.741170
const BVAD_O2_KG_DAY := 0.82
const BVAD_CO2_KG_DAY := 1.04

var _checks := 0
var _fails := 0


func _initialize() -> void:
	_test_densities()
	_test_round_trips()
	_test_floors_caps()
	_test_leak()
	_test_humidity()
	_test_growth_factor()
	_test_routing()
	_test_bvad()
	_test_small_seal()
	_test_seals_of()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: check count drifted — expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _fails == 0:
		print("CABIN AIR SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("CABIN AIR SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(0 if _fails == 0 else 1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("  FAIL: %s  %s" % [label, detail])


func _test_densities() -> void:
	var o2 := CabinAir.partial_density("O2", CabinAir.OUTSIDE_O2_FRAC)
	_check("outside O2 is 0.2786 kg/m3 at 20 C", absf(o2 - 0.2786) < 5e-4, "%.6f" % o2)
	var co2 := CabinAir.partial_density("CO2", CabinAir.OUTSIDE_CO2_FRAC)
	_check("420 ppm CO2 is 7.68e-4 kg/m3", absf(co2 - 7.68e-4) < 5e-6, str(co2))
	_check("air is 1.204 kg/m3 at 20 C", absf(CabinAir.air_density() - 1.204) < 1e-3, "%.5f" % CabinAir.air_density())
	_check("Buck 1981 e_w at 20 C ~ 2337 Pa", absf(CabinAir.saturation_vapour_pa(20.0) - 2337.0) < 2.0,
		"%.2f" % CabinAir.saturation_vapour_pa(20.0))
	_check("saturation vapour density 17.3 g/m3 at 20 C", absf(CabinAir.saturation_kg_m3(20.0) - 0.0173) < 1e-4,
		"%.6f" % CabinAir.saturation_kg_m3(20.0))
	_check("saturation rises with temperature", CabinAir.saturation_kg_m3(30.0) > CabinAir.saturation_kg_m3(20.0))
	_check("warmer air holds less O2 per m3", CabinAir.partial_density("O2", 0.2, 30.0) < CabinAir.partial_density("O2", 0.2, 20.0))


func _test_round_trips() -> void:
	for vol in [10.0, 1000.0, 180000.0]:
		var kg := CabinAir.kg_from_volume(vol, "O2", 0.20946)
		_check("O2 kg -> pct round trip (%.0f m3)" % vol, absf(CabinAir.o2_pct(kg, vol) - 20.946) < 1e-9)
		var kc := CabinAir.kg_from_volume(vol, "CO2", 420e-6)
		_check("CO2 kg -> ppm round trip (%.0f m3)" % vol, absf(CabinAir.co2_ppm(kc, vol) - 420.0) < 1e-9)
	var f := CabinAir.frac_from_kg(CabinAir.kg_from_volume(55.5, "H2O", 0.0123, 25.0), 55.5, "H2O", 25.0)
	_check("vapour frac round trip at 25 C", absf(f - 0.0123) < 1e-12)
	_check("a zero volume reads zero, not NaN", CabinAir.o2_pct(1.0, 0.0) == 0.0)


func _test_floors_caps() -> void:
	var seal := CabinAir.seal_spec({"sealed": true, "volume_m3": 1000.0})
	_check("defaults: floor 19.5 %, ceiling 5000 ppm, leak 0.10, energy open, 20 C",
		float(seal["o2_floor_pct"]) == 19.5 and float(seal["co2_ceiling_ppm"]) == 5000.0
		and float(seal["leak_frac_per_year"]) == 0.10 and bool(seal["energy_open"]) and float(seal["t_c"]) == 20.0)
	_check("a bad volume falls back to the default", float(CabinAir.seal_spec({"volume_m3": -3.0})["volume_m3"]) == CabinAir.DEFAULT_VOLUME_M3)
	_check("no spec is not sealed", not bool(CabinAir.seal_spec(null)["sealed"]))
	var fl := CabinAir.o2_floor_kg(seal)
	_check("the O2 floor reads 19.5 %", absf(CabinAir.o2_pct(fl, 1000.0) - 19.5) < 1e-9)
	var ce := CabinAir.co2_ceiling_kg(seal)
	_check("the CO2 ceiling reads 5000 ppm", absf(CabinAir.co2_ppm(ce, 1000.0) - 5000.0) < 1e-9)
	var seal18 := CabinAir.seal_spec({"volume_m3": 1000.0, "o2_floor_pct": 18.0, "co2_ceiling_ppm": 2000.0})
	_check("the floor is user-editable", CabinAir.o2_floor_kg(seal18) < fl)
	_check("the ceiling is user-editable", CabinAir.co2_ceiling_kg(seal18) < ce)
	_check("O2 above the floor", absf(CabinAir.o2_above_floor(fl + 2.5, seal) - 2.5) < 1e-9
		and CabinAir.o2_above_floor(fl - 1.0, seal) == 0.0)
	_check("CO2 headroom", absf(CabinAir.co2_headroom(ce - 0.7, seal) - 0.7) < 1e-9
		and CabinAir.co2_headroom(ce + 1.0, seal) == 0.0)
	var caps := CabinAir.store_caps(seal)
	_check("O2 store holds 30 %", absf(CabinAir.o2_pct(float(caps["oxygen"]), 1000.0) - 30.0) < 1e-9)
	_check("CO2 store holds 5 % (above IDLH)", absf(CabinAir.co2_ppm(float(caps["carbon_dioxide"]), 1000.0) - 50000.0) < 1e-6)
	_check("humidity store holds saturation", absf(CabinAir.rh(float(caps["cabin_humidity"]), 1000.0) - 1.0) < 1e-12)
	var init := CabinAir.initial_kg(seal)
	_check("a new seal starts at outside air, 50 % RH",
		absf(CabinAir.o2_pct(float(init["oxygen"]), 1000.0) - 20.946) < 1e-9
		and absf(CabinAir.co2_ppm(float(init["carbon_dioxide"]), 1000.0) - 420.0) < 1e-9
		and absf(CabinAir.rh(float(init["cabin_humidity"]), 1000.0) - 0.5) < 1e-12)


func _test_leak() -> void:
	var seal := CabinAir.seal_spec({"sealed": true, "volume_m3": 1000.0})
	var out_o2 := CabinAir.outside_kg(seal, "O2")
	_check("no leak at outside concentration", absf(CabinAir.leak_kgph(out_o2, "O2", seal)) < 1e-15)
	var low := out_o2 - 10.0
	var r := CabinAir.leak_kgph(low, "O2", seal)
	_check("O2 below outside leaks IN (negative)", r < 0.0)
	_check("leak size = 0.10 / 8766 h x the difference", absf(r - (-10.0 * 0.10 / 8766.0)) < 1e-15, str(r))
	var hi_co2 := CabinAir.outside_kg(seal, "CO2") + 3.0
	_check("CO2 above outside leaks OUT", CabinAir.leak_kgph(hi_co2, "CO2", seal) > 0.0)
	var sp := CabinAir.leak_split(r)
	_check("leak split: in only", absf(float(sp["in"]) + r) < 1e-15 and float(sp["out"]) == 0.0)
	var tight := CabinAir.seal_spec({"sealed": true, "volume_m3": 1000.0, "leak_frac_per_year": 0.0})
	_check("a tight seal does not leak", CabinAir.leak_kgph(low, "O2", tight) == 0.0)


func _test_humidity() -> void:
	var seal := CabinAir.seal_spec({"sealed": true, "volume_m3": 100.0})
	var cap := CabinAir.humidity_capacity_kg(100.0)
	var a := CabinAir.humidity_overflow(cap * 0.6, seal)
	_check("under saturation nothing condenses", float(a["condensed"]) == 0.0 and absf(float(a["kept"]) - cap * 0.6) < 1e-12)
	var b := CabinAir.humidity_overflow(cap + 0.25, seal)
	_check("the excess condenses", absf(float(b["condensed"]) - 0.25) < 1e-12 and absf(float(b["kept"]) - cap) < 1e-12)
	_check("no glazing tank: back to the soil (in-seal)", str(b["to"]) == CabinAir.CONDENSATE_TO_SOIL)
	_check("with a glazing tank: to the tank", str(CabinAir.humidity_overflow(cap + 0.25, seal, true)["to"]) == CabinAir.CONDENSATE_TO_TANK)
	_check("a Glazing condensate irrigation tank is recognised", CabinAir.is_glazing_tank(
		{"type": "resource", "label": "Glazing condensate", "specs": {"resource_kind": "irrigation_water"}}))
	_check("a plain water tank is not", not CabinAir.is_glazing_tank(
		{"type": "resource", "label": "Glazing condensate", "specs": {"resource_kind": "water"}}))


func _test_growth_factor() -> void:
	_check("0 at the compensation point", CabinAir.co2_growth_factor(CabinAir.CO2_COMPENSATION_PPM) == 0.0)
	_check("0 below it", CabinAir.co2_growth_factor(10.0) == 0.0 and CabinAir.co2_growth_factor(0.0) == 0.0)
	_check("1 at ambient 420 ppm", absf(CabinAir.co2_growth_factor(420.0) - 1.0) < 1e-12)
	var g550 := CabinAir.co2_growth_factor(550.0)
	_check("550 ppm gives the FACE +13 %", absf(g550 - 1.13) < 0.005, "%.4f" % g550)
	var mono := true
	var concave := true
	var prev := -1.0
	var prev_step := INF
	var ppm := 40.0
	while ppm <= 900.0:
		var g := CabinAir.co2_growth_factor(ppm)
		if g < prev:
			mono = false
		if prev >= 0.0 and g > 0.0 and prev > 0.0:
			var step := g - prev
			if step > prev_step + 1e-12:
				concave = false
			prev_step = step
		prev = g
		ppm += 10.0
	_check("monotone", mono)
	_check("saturating (steps shrink)", concave)
	_check("capped", CabinAir.co2_growth_factor(1.0e6) == CabinAir.CO2_FACTOR_MAX
		and CabinAir.co2_growth_factor(3000.0) <= CabinAir.CO2_FACTOR_MAX)
	_check("NaN reads 0", CabinAir.co2_growth_factor(NAN) == 0.0)


func _test_routing() -> void:
	var g := CabinAir.route_gases({"O2": -0.5, "CO2": 0.6, "H2O": 0.2, "N2": 0.01, "NH3": 0.003, "CH4": 0.002})
	_check("O2 -> oxygen (signed)", float(g["oxygen"]) == -0.5)
	_check("CO2 -> carbon_dioxide", float(g["carbon_dioxide"]) == 0.6)
	_check("H2O -> cabin_humidity", float(g["cabin_humidity"]) == 0.2)
	_check("N2 reported", float(g["n2"]) == 0.01)
	_check("NH3 and CH4 are vented trace", (g["trace"] as Dictionary).size() == 2
		and float((g["trace"] as Dictionary)["NH3"]) == 0.003)
	var no_wind := true
	for k in CabinAir.STORE_OF_GAS.values():
		if ResourceKinds.normalize_kind(str(k)) != str(k):
			no_wind = false
	_check("the store kinds never normalize to wind (air / atmosphere are wind aliases)", no_wind)
	var bed: Dictionary = {}
	for p in ComponentPresets.PLANTS:
		bed = {"type": "plant", "specs": ((p as Dictionary)["specs"] as Dictionary).duplicate(true)}
		break
	var u := CabinAir.unit_gases(bed)
	_check("a bed is per kg of crop", str(u["basis"]) == "kg_crop")
	_check("a bed gives O2 off and takes CO2 in", float((u["gases"] as Dictionary)["oxygen"]) > 0.0
		and float((u["gases"] as Dictionary)["carbon_dioxide"]) < 0.0)
	var mb := MassBalance.of_item(bed)
	_check("the same balance ElementLedger judges", absf(float((mb["air"] as Dictionary)["CO2"])
		- float((u["air"] as Dictionary)["CO2"])) < 1e-12)


func _population() -> Dictionary:
	for p in ComponentPresets.HABITATS:
		if str((p as Dictionary).get("label", "")) == "Population":
			return {"type": "processor", "specs": ((p as Dictionary)["specs"] as Dictionary).duplicate(true)}
	return {}


func _test_bvad() -> void:
	var pop := _population()
	_check("the Population preset exists", not pop.is_empty())
	var u := CabinAir.unit_gases(pop)
	_check("a habitat is per occupant", str(u["basis"]) == "occupant")
	var g: Dictionary = u["gases"]
	var o2_day := -float(g["oxygen"]) * 24.0
	var co2_day := float(g["carbon_dioxide"]) * 24.0
	print("  Population through MassBalance: O2 %.6f kg/d (BVAD %.2f, %.0f pct), CO2 %.6f kg/d (BVAD %.2f, %.0f pct)" % [
		o2_day, BVAD_O2_KG_DAY, 100.0 * o2_day / BVAD_O2_KG_DAY, co2_day, BVAD_CO2_KG_DAY, 100.0 * co2_day / BVAD_CO2_KG_DAY])
	_check("measured O2 use pinned", absf(o2_day - POP_O2_KG_DAY) < 5e-5, "%.6f" % o2_day)
	_check("measured CO2 output pinned", absf(co2_day - POP_CO2_KG_DAY) < 5e-5, "%.6f" % co2_day)
	# The gap the contract records for 3b: OUTSIDE the +-25 % band. If the
	# preset's food is fixed this flips: update the pins and the contract.
	_check("O2 is outside BVAD +-25 % (the recorded input gap)", o2_day / BVAD_O2_KG_DAY < 0.75)
	_check("CO2 is outside BVAD +-25 % (the recorded input gap)", co2_day / BVAD_CO2_KG_DAY < 0.75)
	_check("people breathe out water vapour", float(g["cabin_humidity"]) > 0.0)
	var k1 := CabinAir.unit_cache_key(pop)
	_check("the cache key is stable", k1 == CabinAir.unit_cache_key(pop.duplicate(true)))
	var mu := {"water": 0.6, "C": 0.2, "N": 0.01, "P": 0.001, "K": 0.002}
	_check("an input make-up changes the key", k1 != CabinAir.unit_cache_key(pop, {"food": mu}))
	_check("make-up key order does not", CabinAir.unit_cache_key(pop, {"food": mu, "water": {"water": 1.0}})
		== CabinAir.unit_cache_key(pop, {"water": {"water": 1.0}, "food": mu}))


## One person, no plants, a 10 m3 tight seal: the hand numbers, the closed
## form and a stepped integration agree. CO2 reaches its ceiling first.
func _test_small_seal() -> void:
	var seal := CabinAir.seal_spec({"sealed": true, "volume_m3": 10.0, "leak_frac_per_year": 0.0})
	var o2_kgph := POP_O2_KG_DAY / 24.0
	var co2_kgph := POP_CO2_KG_DAY / 24.0
	# By hand: P M / (R T) at 20 C.
	var o2_per_frac := 101325.0 * 0.0319988 / (8.314462618 * 293.15)
	var co2_per_frac := 101325.0 * 0.0440095 / (8.314462618 * 293.15)
	var hand_o2_h := (0.20946 - 0.195) * o2_per_frac * 10.0 / o2_kgph
	var hand_co2_h := (5000.0e-6 - 420.0e-6) * co2_per_frac * 10.0 / co2_kgph
	# Recomputed in 3b with the corrected scraps make-up (0.611686 kg O2 and
	# 0.741170 kg CO2 a day; was 0.389810 / 0.436009 -> 11.84 h / 4.61 h):
	# 0.01446 x 1.33018 kg/m3 x 10 m3 / 0.0254869 kg/h = 7.547 h, and
	# 0.00458 x 1.82953 x 10 / 0.0308821 = 2.713 h. CO2 still binds first.
	_check("hand O2 time ~7.547 h", absf(hand_o2_h - 7.547) < 0.01, "%.4f" % hand_o2_h)
	_check("hand CO2 time ~2.713 h", absf(hand_co2_h - 2.713) < 0.01, "%.4f" % hand_co2_h)
	var o2 := CabinAir.outside_kg(seal, "O2")
	var co2 := CabinAir.outside_kg(seal, "CO2")
	var lim := CabinAir.hours_to_limits(o2, co2, o2_kgph, co2_kgph, seal)
	_check("closed form O2 time = hand", absf(float(lim["o2_h"]) - hand_o2_h) < 1e-9)
	_check("closed form CO2 time = hand", absf(float(lim["co2_h"]) - hand_co2_h) < 1e-9)
	_check("CO2 binds first in a small seal", str(lim["limit"]) == "co2")
	var dt := 0.001
	var t := 0.0
	while CabinAir.o2_pct(o2, 10.0) > 19.5 and t < 100.0:
		o2 -= o2_kgph * dt
		t += dt
	_check("stepped: the O2 floor at the hand time", absf(t - hand_o2_h) < 2.0 * dt, "t=%.4f" % t)
	# A deliberately bad seal (20 volumes a year) so the leak-in is visible.
	var leaky := CabinAir.seal_spec({"sealed": true, "volume_m3": 10.0, "leak_frac_per_year": 20.0})
	o2 = CabinAir.outside_kg(leaky, "O2")
	var t2 := 0.0
	while CabinAir.o2_pct(o2, 10.0) > 19.5 and t2 < 100.0:
		o2 -= (o2_kgph + CabinAir.leak_kgph(o2, "O2", leaky)) * dt
		t2 += dt
	_check("a leak-in buys time, and only a little", t2 > t + 0.05 and t2 < t * 1.1, "t=%.4f t2=%.4f" % [t, t2])


func _test_seals_of() -> void:
	var m := GraphModel.new()
	m.add_item({"id": "outer", "type": "compound", "child_scope_id": "s_outer",
		"specs": {"compound_kind": "", "sealed_atmosphere": {"sealed": true, "volume_m3": 500.0}}})
	m.add_item({"id": "hab", "type": "processor", "scope_id": "s_outer", "specs": {"role": "habitat"}})
	m.add_item({"id": "group", "type": "compound", "scope_id": "s_outer", "child_scope_id": "s_group",
		"specs": {"compound_kind": ""}})
	m.add_item({"id": "bed", "type": "plant", "scope_id": "s_group", "specs": {}})
	m.add_item({"id": "inner", "type": "compound", "scope_id": "s_outer", "child_scope_id": "s_inner",
		"specs": {"compound_kind": "", "sealed_atmosphere": {"sealed": true, "volume_m3": 20.0}}})
	m.add_item({"id": "hab2", "type": "processor", "scope_id": "s_inner", "specs": {"role": "habitat"}})
	m.add_item({"id": "open", "type": "compound", "child_scope_id": "s_open",
		"specs": {"compound_kind": "", "sealed_atmosphere": {"sealed": false}}})
	m.add_item({"id": "hab3", "type": "processor", "scope_id": "s_open", "specs": {"role": "habitat"}})
	var seals := CabinAir.seals_of(m)
	_check("two active seals (sealed false is not one)", seals.size() == 2)
	var by_id: Dictionary = {}
	for s: Dictionary in seals:
		var ids: Array = []
		for it: Dictionary in s["members"]:
			ids.append(str(it["id"]))
		by_id[str(s["id"])] = ids
	_check("outer: its habitat and the bed through a plain group",
		(by_id.get("outer", []) as Array).has("hab") and (by_id.get("outer", []) as Array).has("bed"))
	_check("the innermost seal wins", not (by_id.get("outer", []) as Array).has("hab2")
		and (by_id.get("inner", []) as Array) == ["hab2"])
	_check("no seals on a plain graph", CabinAir.seals_of(GraphModel.new()).is_empty())
