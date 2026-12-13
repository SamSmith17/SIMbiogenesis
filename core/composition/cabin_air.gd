class_name CabinAir
extends RefCounted

## A sealed compound's shared atmosphere (F-053 phase 3a, "Cabin air contract"
## in plans/BIOSPHERE_CLOSURE_PLAN.md). Pure, float64: no engine, view or
## autoload. Phase 3b's SealedAtmosphere delegate and ClosureMetrics both read
## the seal, the stores and the member gases through this file only.
##
## Gas amounts are ideal-gas partial densities at a FIXED total pressure
## (101.325 kPa) and the seal's set temperature: a "fraction" is the gas's
## partial pressure over 101.325 kPa, what a sea-level O2 meter reads. Taking
## O2 out does not renormalise the other gases. Lungs and pressure swings are
## out of scope.

const P_STD_PA := 101325.0
## CODATA 2018.
const R_J_MOL_K := 8.314462618
const T0_K := 273.15
const DEFAULT_T_C := 20.0
## Molar masses, kg/mol (IUPAC standard atomic weights; air = U.S. Standard
## Atmosphere 1976 sea-level mean molecular weight 28.9644).
const M_KG_MOL := {
	"O2": 0.0319988, "CO2": 0.0440095, "H2O": 0.01801528, "N2": 0.0280134,
	"air": 0.0289644,
}

## Outside air the leak pulls toward. O2 0.20946 mole fraction (Picard et al.
## 2008, Metrologia 45:149, CIPM-2007; U.S. Standard Atmosphere 1976 lists
## 0.209476). CO2 420 ppm (NOAA GML global mean: 419.3 ppm 2023, 422.8 ppm 2024).
const OUTSIDE_O2_FRAC := 0.20946
const OUTSIDE_CO2_FRAC := 420.0e-6
## Outside relative humidity for the humidity leak and a new seal's start: est.
const OUTSIDE_RH := 0.5

## O2 deficiency below 19.5 % (OSHA 29 CFR 1910.146 "oxygen deficient
## atmosphere"). Biosphere 2's 14.2 % (Severinghaus et al. 1994, Eos 75(3):33)
## is a historical low, never a default.
const O2_FLOOR_PCT := 19.5
## CO2 8-hour PEL 5,000 ppm (OSHA 29 CFR 1910.1000 Table Z-1).
const CO2_CEILING_PPM := 5000.0
## Store capacities, so the timeline never clips a real state: O2 at 30 % by
## volume (headroom for a plant-heavy seal; a plant can only add the O2 of the
## CO2 it fixes); CO2 at 5 % (above the NIOSH IDLH of 40,000 ppm).
const O2_CAP_FRAC := 0.30
const CO2_CAP_FRAC := 0.05

const HOURS_PER_YEAR := 8766.0
## Biosphere 2's measured exchange with the outside, inward and outward
## together: "less than 10 percent per year" (Dempster 1994, Adv. Space Res.
## 14(11):331; Dempster 1999, Ecol. Eng. 13:31 restates it as about 10 %/yr
## by two independent methods). 0.10 is that bound.
const DEFAULT_LEAK_FRAC_PER_YEAR := 0.10
## A new Sealed Atmosphere's volume (est: a large greenhouse; Biosphere 2 was
## about 180,000 m3).
const DEFAULT_VOLUME_M3 := 1000.0

## MassBalance gas -> the seal store kind it lands in (3b registers the kinds;
## never name one `air` / `atmosphere`, those are wind aliases).
const STORE_OF_GAS := {"O2": "oxygen", "CO2": "carbon_dioxide", "H2O": "cabin_humidity"}
## N2 is reported, never stored or limiting. Any other gas (NH3, CH4, H2 ...)
## is "vented trace": reported only, a seal never fails on it.
const REPORTED_GAS := "N2"

## C3 growth response to CO2, a rectangular hyperbola on (ppm - compensation),
## normalised to 1 at the outside 420 ppm so a seal at ambient grows exactly
## as an unsealed bed does today.
## Compensation point ~50 ppm for C3 leaves at 20-25 C (Long et al. 2004,
## Annu. Rev. Plant Biol. 55:591, Fig. 1 / the Farquhar model they use).
const CO2_COMPENSATION_PPM := 50.0
## Half-saturation fitted so 550 ppm gives +13 % over ambient, the FACE crop
## yield response (Long et al. 2006, Science 312:1918). est (a fit, not a
## measured constant).
const CO2_HALF_SAT_PPM := 300.0
## Cap on the enrichment gain: est (greenhouse enrichment to ~1,000 ppm gives
## crops roughly +30-40 %).
const CO2_FACTOR_MAX := 1.4

## The label that routes condensate to a wired irrigation_water tank.
const GLAZING_CONDENSATE_LABEL := "Glazing condensate"
const CONDENSATE_TO_TANK := "glazing_condensate"
const CONDENSATE_TO_SOIL := "soil"


# --- gas maths ------------------------------------------------------------------

## Kilograms per cubic metre of `gas` at mole fraction `frac`.
static func partial_density(gas: String, frac: float, t_c: float = DEFAULT_T_C) -> float:
	var m := float(M_KG_MOL.get(gas, 0.0))
	return frac * P_STD_PA * m / (R_J_MOL_K * (t_c + T0_K))


static func air_density(t_c: float = DEFAULT_T_C) -> float:
	return partial_density("air", 1.0, t_c)


static func kg_from_volume(volume_m3: float, gas: String, frac: float,
		t_c: float = DEFAULT_T_C) -> float:
	return maxf(volume_m3, 0.0) * partial_density(gas, frac, t_c)


## The mole fraction `kg` of `gas` makes in `volume_m3`.
static func frac_from_kg(kg: float, volume_m3: float, gas: String,
		t_c: float = DEFAULT_T_C) -> float:
	var per := kg_from_volume(volume_m3, gas, 1.0, t_c)
	return kg / per if per > 0.0 else 0.0


static func o2_pct(kg: float, volume_m3: float, t_c: float = DEFAULT_T_C) -> float:
	return 100.0 * frac_from_kg(kg, volume_m3, "O2", t_c)


static func co2_ppm(kg: float, volume_m3: float, t_c: float = DEFAULT_T_C) -> float:
	return 1.0e6 * frac_from_kg(kg, volume_m3, "CO2", t_c)


## Saturation vapour pressure over water, Pa (Buck 1981, J. Appl. Meteorol.
## 20:1527, e_w1: 6.1121 exp(17.502 T / (240.97 + T)) hPa, no enhancement
## factor). 20 C -> 2337 Pa.
static func saturation_vapour_pa(t_c: float = DEFAULT_T_C) -> float:
	return 611.21 * exp(17.502 * t_c / (240.97 + t_c))


## Saturation vapour density, kg/m3 (20 C -> 0.01727).
static func saturation_kg_m3(t_c: float = DEFAULT_T_C) -> float:
	return saturation_vapour_pa(t_c) * float(M_KG_MOL["H2O"]) / (R_J_MOL_K * (t_c + T0_K))


static func humidity_capacity_kg(volume_m3: float, t_c: float = DEFAULT_T_C) -> float:
	return maxf(volume_m3, 0.0) * saturation_kg_m3(t_c)


static func rh(kg: float, volume_m3: float, t_c: float = DEFAULT_T_C) -> float:
	var cap := humidity_capacity_kg(volume_m3, t_c)
	return kg / cap if cap > 0.0 else 0.0


# --- the seal -------------------------------------------------------------------

## `specs.sealed_atmosphere` with every default filled and clamped. Keys:
## sealed, volume_m3, leak_frac_per_year, energy_open, t_c, o2_floor_pct,
## co2_ceiling_ppm (the last two user-editable).
static func seal_spec(raw: Variant) -> Dictionary:
	var d: Dictionary = raw if raw is Dictionary else {}
	var vol := float(d.get("volume_m3", DEFAULT_VOLUME_M3))
	if not is_finite(vol) or vol <= 0.0:
		vol = DEFAULT_VOLUME_M3
	var t := float(d.get("t_c", DEFAULT_T_C))
	if not is_finite(t):
		t = DEFAULT_T_C
	return {
		"sealed": bool(d.get("sealed", false)),
		"volume_m3": vol,
		"leak_frac_per_year": clampf(float(d.get("leak_frac_per_year", DEFAULT_LEAK_FRAC_PER_YEAR)), 0.0, 100.0),
		"energy_open": bool(d.get("energy_open", true)),
		"t_c": clampf(t, -40.0, 60.0),
		"o2_floor_pct": clampf(float(d.get("o2_floor_pct", O2_FLOOR_PCT)), 0.0, 100.0 * O2_CAP_FRAC),
		"co2_ceiling_ppm": clampf(float(d.get("co2_ceiling_ppm", CO2_CEILING_PPM)), 0.0, 1.0e6 * CO2_CAP_FRAC),
	}


## A compound item is an ACTIVE seal: `specs.sealed_atmosphere.sealed` true.
static func is_seal(item: Dictionary) -> bool:
	if str(item.get("type", "")) != "compound":
		return false
	var sa: Variant = (item.get("specs", {}) as Dictionary).get("sealed_atmosphere", null)
	return sa is Dictionary and bool((sa as Dictionary).get("sealed", false))


## Every active seal: [{id, seal (seal_spec), members [item dicts]}]. Members
## are the processors, plants and resources under the compound at any depth
## (through transparent compounds); a nested seal's subtree belongs to the
## nested seal only (the innermost wins). One pass over the model's items.
static func seals_of(model: GraphModel) -> Array:
	var out: Array = []
	if model == null:
		return out
	var by_scope: Dictionary = {}
	for item: Dictionary in model.items:
		if not is_seal(item):
			continue
		if by_scope.is_empty():
			by_scope = model.scope_index_cached()
		var members: Array = []
		_walk_seal(by_scope, str(item.get("child_scope_id", "")), members, {})
		out.append({"id": str(item.get("id", "")), "item": item,
			"seal": seal_spec((item.get("specs", {}) as Dictionary).get("sealed_atmosphere", {})),
			"members": members})
	return out


static func _walk_seal(by_scope: Dictionary, scope_id: String, out: Array, seen: Dictionary) -> void:
	if scope_id.is_empty() or seen.has(scope_id):
		return
	seen[scope_id] = true
	for item_v in by_scope.get(scope_id, []):
		var item := item_v as Dictionary
		if is_seal(item):
			continue
		if GraphNesting.is_transparent_compound(item):
			_walk_seal(by_scope, str(item.get("child_scope_id", "")), out, seen)
			continue
		out.append(item)


## Store capacities in kg: {oxygen, carbon_dioxide, cabin_humidity}.
static func store_caps(seal: Dictionary) -> Dictionary:
	var v := float(seal["volume_m3"])
	var t := float(seal["t_c"])
	return {
		"oxygen": kg_from_volume(v, "O2", O2_CAP_FRAC, t),
		"carbon_dioxide": kg_from_volume(v, "CO2", CO2_CAP_FRAC, t),
		"cabin_humidity": humidity_capacity_kg(v, t),
	}


## A new seal's store contents: outside air at OUTSIDE_RH.
static func initial_kg(seal: Dictionary) -> Dictionary:
	return {
		"oxygen": outside_kg(seal, "O2"),
		"carbon_dioxide": outside_kg(seal, "CO2"),
		"cabin_humidity": outside_kg(seal, "H2O"),
	}


## The mass of `gas` the seal's volume would hold at outside concentration.
static func outside_kg(seal: Dictionary, gas: String) -> float:
	var v := float(seal["volume_m3"])
	var t := float(seal["t_c"])
	match gas:
		"O2":
			return kg_from_volume(v, "O2", OUTSIDE_O2_FRAC, t)
		"CO2":
			return kg_from_volume(v, "CO2", OUTSIDE_CO2_FRAC, t)
		"H2O":
			return OUTSIDE_RH * humidity_capacity_kg(v, t)
	return 0.0


static func o2_floor_kg(seal: Dictionary) -> float:
	return kg_from_volume(float(seal["volume_m3"]), "O2", float(seal["o2_floor_pct"]) / 100.0, float(seal["t_c"]))


static func co2_ceiling_kg(seal: Dictionary) -> float:
	return kg_from_volume(float(seal["volume_m3"]), "CO2", float(seal["co2_ceiling_ppm"]) * 1.0e-6, float(seal["t_c"]))


## The O2 stock the atmosphere channel counts: what is above the floor.
static func o2_above_floor(o2_kg: float, seal: Dictionary) -> float:
	return maxf(o2_kg - o2_floor_kg(seal), 0.0)


## The CO2 "stock": the headroom left under the ceiling.
static func co2_headroom(co2_kg: float, seal: Dictionary) -> float:
	return maxf(co2_ceiling_kg(seal) - co2_kg, 0.0)


## Hours until O2 falls to the floor and CO2 rises to the ceiling at constant
## net rates (kg/h; o2_net = use - production, co2_net = production - uptake).
## INF where the net rate is <= 0.
static func hours_to_limits(o2_kg: float, co2_kg: float, o2_net_kgph: float,
		co2_net_kgph: float, seal: Dictionary) -> Dictionary:
	var to_o2 := o2_above_floor(o2_kg, seal) / o2_net_kgph if o2_net_kgph > 0.0 else INF
	var to_co2 := co2_headroom(co2_kg, seal) / co2_net_kgph if co2_net_kgph > 0.0 else INF
	return {"o2_h": to_o2, "co2_h": to_co2, "hours": minf(to_o2, to_co2),
		"limit": "co2" if to_co2 < to_o2 else "o2"}


# --- leak, condensation, growth -------------------------------------------------

## Net leak of `gas`, kg/h, + = out of the seal. Exchange model: the seal
## swaps leak_frac_per_year of its volume a year with outside air, so the net
## flow of each gas is that rate times (inside - outside equivalent mass).
## Leak-IN of O2 is reliance; leak-OUT of O2 is a loss; CO2 leaking OUT is
## the sky scrubbing for the seal, which is reliance too (see the contract).
static func leak_kgph(inside_kg: float, gas: String, seal: Dictionary) -> float:
	var k := float(seal["leak_frac_per_year"]) / HOURS_PER_YEAR
	return k * (inside_kg - outside_kg(seal, gas))


## {in, out} both >= 0 from a signed leak rate.
static func leak_split(rate_kgph: float) -> Dictionary:
	return {"in": maxf(-rate_kgph, 0.0), "out": maxf(rate_kgph, 0.0)}


## Vapour above saturation condenses on the glazing and stays in the seal:
## {kept, condensed, to}. `to` is CONDENSATE_TO_TANK when the seal has a
## wired irrigation_water tank labelled GLAZING_CONDENSATE_LABEL, else
## CONDENSATE_TO_SOIL (returned to the beds' soil; in-seal, never a loss).
static func humidity_overflow(vapour_kg: float, seal: Dictionary,
		has_glazing_tank: bool = false) -> Dictionary:
	var cap := humidity_capacity_kg(float(seal["volume_m3"]), float(seal["t_c"]))
	var kept := clampf(vapour_kg, 0.0, cap)
	return {"kept": kept, "condensed": maxf(vapour_kg - cap, 0.0),
		"to": CONDENSATE_TO_TANK if has_glazing_tank else CONDENSATE_TO_SOIL}


## True for an irrigation_water tank that collects the glazing condensate.
static func is_glazing_tank(item: Dictionary) -> bool:
	if str(item.get("type", "")) != "resource":
		return false
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var kind := str(specs.get("resource_kind", ""))
	var label := str(item.get("label", specs.get("name", "")))
	return kind == "irrigation_water" and label.begins_with(GLAZING_CONDENSATE_LABEL)


static func _co2_hyperbola(ppm: float) -> float:
	var x := ppm - CO2_COMPENSATION_PPM
	return x / (x + CO2_HALF_SAT_PPM) if x > 0.0 else 0.0


## Plant growth multiplier inside a seal: 0 at or below the compensation
## point, 1 at 420 ppm, rising and saturating to CO2_FACTOR_MAX. 3b reads it
## from the PREVIOUS step's CO2 store (a one-step lag) and clamps its change
## per step so a fast-forward tick cannot ring.
static func co2_growth_factor(ppm: float) -> float:
	if not is_finite(ppm):
		return 0.0
	var ref := _co2_hyperbola(OUTSIDE_CO2_FRAC * 1.0e6)
	return minf(_co2_hyperbola(ppm) / ref, CO2_FACTOR_MAX)


# --- member exchange ------------------------------------------------------------

## A MassBalance `air` dict ({gas: kg, + = given off}) routed to the stores:
## {oxygen, carbon_dioxide, cabin_humidity (signed kg, + = into the cabin),
## n2 (reported), trace {gas: kg} (vented trace, reported)}.
static func route_gases(air: Dictionary) -> Dictionary:
	var out := {"oxygen": 0.0, "carbon_dioxide": 0.0, "cabin_humidity": 0.0, "n2": 0.0, "trace": {}}
	for gas_v in air.keys():
		var gas := str(gas_v)
		var kg := float(air[gas_v])
		if STORE_OF_GAS.has(gas):
			var k: String = STORE_OF_GAS[gas]
			out[k] = float(out[k]) + kg
		elif gas == REPORTED_GAS:
			out["n2"] = float(out["n2"]) + kg
		else:
			(out["trace"] as Dictionary)[gas] = float((out["trace"] as Dictionary).get(gas, 0.0)) + kg
	return out


## How a member's unit gas vector scales each step (3b multiplies):
##   habitat   -> per OCCUPANT present (people breathe whether or not they ate)
##   plant     -> per kg of crop grown (biomass_kg_h)
##   processor -> per unit of run (live throughput / nameplate)
static func basis_of(item: Dictionary) -> String:
	if str(item.get("type", "")) == "plant":
		return "kg_crop"
	if str((item.get("specs", {}) as Dictionary).get("role", "")) == "habitat":
		return "occupant"
	return "run"


## A member's gases per unit of its basis, from the SAME MassBalance.check
## ElementLedger runs (air_for + retain_for; plants through plant_io). The
## live make-up of a wired input replaces the kind's default: `input_make_ups`
## maps an input kind to a MakeUp dict. Returns {basis, verdict, gases
## (route_gases), air (raw MassBalance air)}. Linear in the run rate, so 3b
## caches it under unit_cache_key and multiplies.
static func unit_gases(item: Dictionary, input_make_ups: Dictionary = {}) -> Dictionary:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var basis := basis_of(item)
	var ins: Array
	var outs: Array
	var emis: Array = specs.get("emissions", []) as Array
	var upts: Array = specs.get("uptakes", []) as Array
	if basis == "kg_crop":
		var io := MassBalance.plant_io(specs)
		ins = io[0]
		outs = io[1]
	else:
		ins = specs.get("inputs", []) as Array
		outs = specs.get("outputs", []) as Array
	if not input_make_ups.is_empty():
		var ins2: Array = []
		for e in ins:
			var d: Dictionary = (e as Dictionary).duplicate()
			var mu: Variant = input_make_ups.get(str(d.get("kind", "")), null)
			if mu is Dictionary and not (mu as Dictionary).is_empty():
				d["make_up"] = mu
			ins2.append(d)
		ins = ins2
	var r := MassBalance.check(ins, outs, emis, upts, MassBalance.DEFAULT_TOL,
		MassBalance.air_for(item), {"retain": MassBalance.retain_for(item)})
	var air: Dictionary = r.get("air", {}) as Dictionary
	return {"basis": basis, "verdict": str(r.get("verdict", "")), "gases": route_gases(air), "air": air}


## The cache key for unit_gases: everything the balance reads (type, role,
## name, air, retain, io lists, fixed emissions / uptakes, the plant's own
## rates) plus the input make-ups, keys sorted. 3b computes it when the model
## revision or an input tank's make-up changes, never per step.
static func unit_cache_key(item: Dictionary, input_make_ups: Dictionary = {}) -> String:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var parts: Array = [str(item.get("type", "")), str(specs.get("role", "")),
		str(specs.get("name", "")), var_to_str(MassBalance.air_for(item)),
		var_to_str(MassBalance.retain_for(item))]
	for k in ["inputs", "outputs", "emissions", "uptakes", "food_fraction", "water_l_per_kg",
			"nutrient_kg_per_kg", "npk_demand", "n_fixed_share"]:
		parts.append(var_to_str(specs.get(k, null)))
	var mk: Array = input_make_ups.keys()
	mk.sort()
	for k2 in mk:
		parts.append(str(k2) + "=" + var_to_str(input_make_ups[k2]))
	return "|".join(PackedStringArray(parts)).md5_text()
