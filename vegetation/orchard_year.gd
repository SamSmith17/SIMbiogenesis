class_name OrchardYear
extends RefCounted

## An orchard's year (F-054 phase 1). Pure static math over a food-forest
## node's `specs` dict, so it runs offline and the flow engine only calls it.
##
## The rule: ONCE A GROWTH-YEAR the node's potential crop is recomputed from the
## trees standing now (VegFoodYield.summarize, handed in as `ctx.stand`), then
## scaled by the year's factors:
##
##   fruit_kg  = potential_kg × pollinator_factor × water_factor × nutrient_factor
##   litter_kg = potential_litter_kg × water_factor        (no pollinator term)
##
## Rain sets the year; irrigation and nutrients can only raise it, and never
## above potential × pollinator. The edible crop is HELD on the tree through the
## harvest window (`crop_held_kg`, written to no tank); whatever is still
## unpicked when the window closes falls as BIOMASS. Fallen fruit is never food.
## Litter is biomass either way. Nothing here picks fruit or touches a food store.
##
## Keys written on the node's specs (all optional on load; an old node loads
## with pollinator 1, crop_held 0, and its stamped food_kg_per_year read as the
## potential until a real stand overwrites it):
##   food_kg_per_year        the year's FRUIT cache (what the window delivers)
##   food_potential_kg_per_year   the stand's potential before the factors
##   litter_potential_kg_per_year the stand's litter before the water factor
##   yield_growth_year       the growth-year index the figures were settled for
##   yield_stand_sig         signature of the stand they were settled from
##   litter_kg_year, water_factor, pollinator_factor,
##   rain_mm_year, need_mm_year, irrigation_mm_year   (the totals the year used)
##   crop_held_kg, litter_dropped_kg, crop_fallen_kg

## Yield response factor, (1 − Ya/Ym) = Ky × (1 − ETa/ETm). est 1.0
## (Doorenbos & Kassam 1979, FAO-33 gives a range by crop; 1.0 until a species
## value is looked up).
const KY := 1.0
## Crop coefficient, mid-season. Apple 0.95: Allen et al. 1998, FAO-56, Table
## 12. Other food trees use 0.90 (est) until a species Kc is looked up.
const KC_APPLE := 0.95
const KC_DEFAULT := 0.90
## A wired, tracked nutrient store the mix cannot feed still gives this share
## of the year: nutrients never zero an orchard. est.
const NUTRIENT_FLOOR := 0.6
const HOURS_PER_YEAR := 8766.0   # 365.25 × 24, as VegetationGrowth
## A window this long never closes inside a year, so the unpicked crop falls
## when the growth-year rolls over instead.
const YEAR_ROUND_DAYS := 360
## The ledger counts as a year's water only after this many simulated hours
## (one season, est).
const MIN_LEDGER_HOURS := 2160.0


## Crop coefficient for the stand's dominant species.
static func kc_for(species: String) -> float:
	return KC_APPLE if species == "apple" else KC_DEFAULT


## Water-limited share of the potential, 0..1. `rain_mm` + `irrigation_mm`
## against `need_mm` (Σ ET0 × Kc over the growth-year): the ratio is capped at
## 1 and passed through the response (1 − Ya/Ym) = Ky × (1 − ETa/ETm). A zero
## rain year is 0 (with Ky 1), a wet year is 1. No recorded need = no stress.
static func water_factor(rain_mm: float, irrigation_mm: float, need_mm: float,
		ky: float = KY) -> float:
	if need_mm <= 0.0:
		return 1.0
	var ratio := clampf((maxf(rain_mm, 0.0) + maxf(irrigation_mm, 0.0)) / need_mm, 0.0, 1.0)
	return clampf(1.0 - ky * (1.0 - ratio), 0.0, 1.0)


## Nutrient share. `mix_factor` is NutrientMix.factor of a WIRED, STOCKED,
## TRACKED store; NAN (unwired, empty, or untracked) is 1.0. It sits between
## NUTRIENT_FLOOR and 1, so nutrients lower a year at most to the floor and
## never lift it past the water-limited amount.
static func nutrient_factor(mix_factor: float) -> float:
	if is_nan(mix_factor):
		return 1.0
	return lerpf(NUTRIENT_FLOOR, 1.0, clampf(mix_factor, 0.0, 1.0))


## Litres on `area_m2` as millimetres (1 mm over 1 m² is 1 L).
static func litres_to_mm(litres: float, area_m2: float) -> float:
	return maxf(litres, 0.0) / maxf(area_m2, 1.0)


## A stand's identity for "the same stand": tree count, species counts, bearing
## trees and the potential, rounded. Ages that move the potential change it.
static func stand_signature(stand: Dictionary) -> String:
	var parts: Array = []
	var counts: Dictionary = stand.get("species_counts", {}) as Dictionary
	var keys := counts.keys()
	keys.sort()
	for k in keys:
		parts.append("%s:%d" % [str(k), int(counts[k])])
	return "%d|%d|%s|%.3f|%.3f" % [int(stand.get("trees", 0)),
			int(stand.get("bearing_trees", 0)), ",".join(parts),
			float(stand.get("kg_per_year", 0.0)), float(stand.get("litter_kg_per_year", 0.0))]


## True when the node's figures are not settled for growth-year `year`.
## `stand_dirty` lets a caller that knows the trees changed force a recompute.
static func needs_settle(specs: Dictionary, year: int, stand_dirty: bool = false) -> bool:
	if stand_dirty or not specs.has("yield_growth_year"):
		return true
	return int(specs["yield_growth_year"]) != year


## Pollinator factor on the node (a later hive sets this key); default 1.
static func pollinator_factor(specs: Dictionary) -> float:
	return clampf(float(specs.get("pollinator_factor", 1.0)), 0.0, 1.0)


## Add one step's rain, need and irrigation (all mm) to the running ledger the
## NEXT settle reads (the year just lived through).
static func accrue(specs: Dictionary, rain_mm: float, need_mm: float,
		irrigation_mm: float, dt_hours: float = 0.0) -> void:
	specs["ledger_hours"] = float(specs.get("ledger_hours", 0.0)) + maxf(dt_hours, 0.0)
	specs["ledger_rain_mm"] = float(specs.get("ledger_rain_mm", 0.0)) + maxf(rain_mm, 0.0)
	specs["ledger_need_mm"] = float(specs.get("ledger_need_mm", 0.0)) + maxf(need_mm, 0.0)
	specs["ledger_irrigation_mm"] = float(specs.get("ledger_irrigation_mm", 0.0)) \
			+ maxf(irrigation_mm, 0.0)


## The ledger as a settle context ({rain_mm, need_mm, irrigation_mm}); reset it
## with `clear_ledger` once a settle has used it. A ledger shorter than
## MIN_LEDGER_HOURS (a node just placed: its first hour may be dry) is no
## evidence of a dry YEAR, so it reads as no recorded need (no stress).
static func ledger_totals(specs: Dictionary) -> Dictionary:
	if float(specs.get("ledger_hours", 0.0)) < MIN_LEDGER_HOURS:
		return {"rain_mm": 0.0, "need_mm": 0.0, "irrigation_mm": 0.0}
	return {"rain_mm": float(specs.get("ledger_rain_mm", 0.0)),
			"need_mm": float(specs.get("ledger_need_mm", 0.0)),
			"irrigation_mm": float(specs.get("ledger_irrigation_mm", 0.0))}


static func clear_ledger(specs: Dictionary) -> void:
	specs["ledger_hours"] = 0.0
	specs["ledger_rain_mm"] = 0.0
	specs["ledger_need_mm"] = 0.0
	specs["ledger_irrigation_mm"] = 0.0


## Settle the node's year. `ctx`:
##   year               growth-year index (int, required)
##   stand              VegFoodYield.summarize shape (optional). A given stand
##                      ALWAYS wins over the stamped figures, even one with zero
##                      food trees (the yield becomes 0). Absent: the stamped
##                      potential is reused for this one settle (rain and
##                      pollinator still apply).
##   rain_mm, need_mm, irrigation_mm   the growth-year's totals (default 0)
##   nutrient_mix_factor   NAN (default) = unwired / empty / untracked
## A second settle in the same yield_growth_year with the same stand changes
## nothing. Returns {changed, fruit_kg, litter_kg, water_factor, fall_kg};
## `fall_kg` is crop that must move to biomass NOW (a year-round window's
## unpicked remainder at the roll-over, or held crop above the new year's
## yield) and the caller credits it like any fallen fruit.
static func settle(specs: Dictionary, ctx: Dictionary) -> Dictionary:
	var year := int(ctx.get("year", 0))
	var stand_v: Variant = ctx.get("stand", null)
	var has_stand := stand_v is Dictionary
	var sig := stand_signature(stand_v as Dictionary) if has_stand else ""
	if specs.has("yield_growth_year") and int(specs["yield_growth_year"]) == year \
			and (not has_stand or str(specs.get("yield_stand_sig", "")) == sig):
		return {"changed": false, "fruit_kg": float(specs.get("food_kg_per_year", 0.0)),
				"litter_kg": float(specs.get("litter_kg_year", 0.0)),
				"water_factor": float(specs.get("water_factor", 1.0)), "fall_kg": 0.0}

	var potential := 0.0
	var litter_pot := 0.0
	if has_stand:
		var stand: Dictionary = stand_v
		potential = maxf(float(stand.get("kg_per_year", 0.0)), 0.0)
		litter_pot = maxf(float(stand.get("litter_kg_per_year", 0.0)), 0.0)
		specs["food_trees"] = int(stand.get("trees", 0))
		specs["food_species"] = (stand.get("species_counts", {}) as Dictionary).duplicate()
		if not str(stand.get("dominant", "")).is_empty():
			specs["food_dominant"] = str(stand["dominant"])
			specs["harvest_start_doy"] = int(stand.get("harvest_start_doy", 1))
			specs["harvest_end_doy"] = int(stand.get("harvest_end_doy", 365))
		specs["food_kcal_per_kg"] = float(stand.get("kcal_per_kg", 0.0))
	else:
		# Last-known potential: the figure a previous settle kept, else the
		# stamped figure on an old / synthetic node.
		potential = maxf(float(specs.get("food_potential_kg_per_year",
				specs.get("food_kg_per_year", 0.0))), 0.0)
		if specs.has("litter_potential_kg_per_year"):
			litter_pot = maxf(float(specs["litter_potential_kg_per_year"]), 0.0)
		else:
			litter_pot = float(specs.get("food_trees", 0)) \
					* VegFoodYield.litter_per_tree(str(specs.get("food_dominant", "")))

	var rain := float(ctx.get("rain_mm", 0.0))
	var need := float(ctx.get("need_mm", 0.0))
	var irr := float(ctx.get("irrigation_mm", 0.0))
	var wf := water_factor(rain, irr, need)
	var nf := nutrient_factor(float(ctx.get("nutrient_mix_factor", NAN)))
	var pf := pollinator_factor(specs)
	var fruit := potential * pf * wf * nf
	var litter := litter_pot * wf

	var fall := 0.0
	var held := maxf(float(specs.get("crop_held_kg", 0.0)), 0.0)
	var wd := VegFoodYield.window_days(int(specs.get("harvest_start_doy", 1)),
			int(specs.get("harvest_end_doy", 365)))
	if held > 0.0 and wd >= YEAR_ROUND_DAYS:
		fall += held
		held = 0.0
	elif held > fruit:
		fall += held - fruit
		held = fruit
	specs["crop_held_kg"] = held
	if fall > 0.0:
		specs["crop_fallen_kg"] = float(specs.get("crop_fallen_kg", 0.0)) + fall

	specs["food_potential_kg_per_year"] = potential
	specs["litter_potential_kg_per_year"] = litter_pot
	specs["food_kg_per_year"] = fruit
	specs["food_kcal_per_year"] = fruit * float(specs.get("food_kcal_per_kg", 0.0))
	specs["litter_kg_year"] = litter
	specs["water_factor"] = wf
	specs["pollinator_factor"] = pf
	specs["rain_mm_year"] = rain
	specs["need_mm_year"] = need
	specs["irrigation_mm_year"] = irr
	specs["yield_growth_year"] = year
	specs["yield_stand_sig"] = sig
	return {"changed": true, "fruit_kg": fruit, "litter_kg": litter,
			"water_factor": wf, "fall_kg": fall}


## Fruit on the tree as three 0..1 shader uniforms (F-054 slice 5a), a pure
## function of the calendar and the crop held. `species` supplies its OWN
## harvest window (VegSpeciesRegistry.food; windows may wrap the new year).
##   show   1 inside the window, else 0
##   swell  0 on the first day, 1 from the midpoint to the last day, times ratio
##   drop   1 - ratio inside the window, else 0
## where ratio = clamp(held_kg / fruit_kg, 0, 1) (1 when fruit_kg <= 0). A species
## with no food block is all zeros. The yield is not touched; this only reads it.
static func fruit_uniforms(species: String, doy: int, held_kg: float,
		fruit_kg: float) -> Dictionary:
	var out := {"show": 0.0, "swell": 0.0, "drop": 0.0}
	var fd := VegSpeciesRegistry.food(species)
	if fd.is_empty():
		return out
	var start_doy := int(fd.get("harvest_start_doy", 1))
	var end_doy := int(fd.get("harvest_end_doy", 365))
	if not VegFoodYield.in_window(doy, start_doy, end_doy):
		return out
	var ratio := 1.0
	if fruit_kg > 0.0:
		ratio = clampf(held_kg / fruit_kg, 0.0, 1.0)
	var days := VegFoodYield.window_days(start_doy, end_doy)
	var pos := doy - start_doy
	if pos < 0:
		pos += 365   # wrapped past the new year: count forward from the start
	var swell_t := clampf(float(pos) / maxf(float(days) * 0.5, 1.0), 0.0, 1.0)
	out["show"] = 1.0
	out["swell"] = swell_t * ratio
	out["drop"] = 1.0 - ratio
	return out


## How a species' fruit is drawn (F-054 slice 5b, look only). The forms are the
## CPU twin of the VEG_FRUIT_FORM_* constants in veg_fruit.gdshaderinc (the
## selftest parses them as text):
##   0 none    no food block: nothing is drawn
##   1 pomme   round fruit scattered over the outer crown
##   2 husk    lumpy, spiky green-brown husks (walnut, chestnut)
##   3 bunch   a long bunch low in the crown (banana, dates, coconuts)
##   4 pad     fruit sitting on the body (prickly pear)
const FRUIT_FORM_NONE := 0
const FRUIT_FORM_POMME := 1
const FRUIT_FORM_HUSK := 2
const FRUIT_FORM_BUNCH := 3
const FRUIT_FORM_PAD := 4

## species -> [r, g, b, form, hang, size]. The colour is LINEAR albedo (the
## shader's vec3 has no source_color hint, so nothing converts it). hang: 0 = in
## the crown, 1 = hanging under it. size scales the drawn fruit (1 = an apple).
const FRUIT_LOOK := {
	"apple": [0.62, 0.05, 0.04, FRUIT_FORM_POMME, 0.0, 1.0],
	"pear": [0.50, 0.56, 0.08, FRUIT_FORM_POMME, 0.0, 1.0],
	"orange": [0.88, 0.27, 0.02, FRUIT_FORM_POMME, 0.0, 1.0],
	"olive": [0.035, 0.03, 0.05, FRUIT_FORM_POMME, 0.0, 0.5],
	"ficus": [0.16, 0.03, 0.19, FRUIT_FORM_POMME, 0.0, 0.8],
	"mango": [0.90, 0.46, 0.04, FRUIT_FORM_POMME, 0.0, 1.3],
	"avocado": [0.03, 0.07, 0.015, FRUIT_FORM_POMME, 0.0, 1.2],
	"walnut": [0.20, 0.29, 0.07, FRUIT_FORM_HUSK, 0.0, 1.0],
	"chestnut": [0.34, 0.36, 0.08, FRUIT_FORM_HUSK, 0.0, 1.1],
	"banana": [0.88, 0.70, 0.05, FRUIT_FORM_BUNCH, 1.0, 1.0],
	"date_palm": [0.42, 0.16, 0.03, FRUIT_FORM_BUNCH, 1.0, 1.0],
	"coconut_palm": [0.14, 0.27, 0.04, FRUIT_FORM_BUNCH, 0.75, 1.3],
	"prickly_pear": [0.60, 0.03, 0.22, FRUIT_FORM_PAD, 0.0, 1.0],
}
## A food species with no row of its own: a plain round fruit.
const FRUIT_LOOK_DEFAULT := [0.78, 0.22, 0.10, FRUIT_FORM_POMME, 0.0, 1.0]


## The look of `species`' fruit: {r, g, b, form, hang, size}. Pure. A species
## with no food block is form 0 with a black colour, so its material draws
## nothing whatever the calendar says. No yield number is read or changed.
static func fruit_look(species: String) -> Dictionary:
	var out := {"r": 0.0, "g": 0.0, "b": 0.0, "form": FRUIT_FORM_NONE,
			"hang": 0.0, "size": 1.0}
	if VegSpeciesRegistry.food(species).is_empty():
		return out
	var row: Array = FRUIT_LOOK.get(species, FRUIT_LOOK_DEFAULT) as Array
	out["r"] = float(row[0])
	out["g"] = float(row[1])
	out["b"] = float(row[2])
	out["form"] = int(row[3])
	out["hang"] = float(row[4])
	out["size"] = float(row[5])
	return out


## One hourly step of the year: the crop held on the tree rises linearly from 0
## to the year's fruit across the window (a pure function of the clock steps,
## never written to a tank) and the litter drops at a steady rate. At the first
## step with the window closed, crop still held falls. Returns
## {litter_kg, fall_kg, in_window}; the caller credits litter + fall to biomass
## and counts what it could not place as litter_dropped_kg. A step of no time
## does nothing.
static func advance(specs: Dictionary, dt_hours: float, doy: int) -> Dictionary:
	var start_doy := int(specs.get("harvest_start_doy", 1))
	var end_doy := int(specs.get("harvest_end_doy", 365))
	var in_win := VegFoodYield.in_window(doy, start_doy, end_doy)
	if dt_hours <= 1.0e-6:
		return {"litter_kg": 0.0, "fall_kg": 0.0, "in_window": in_win}
	var fruit := maxf(float(specs.get("food_kg_per_year", 0.0)), 0.0)
	var held := maxf(float(specs.get("crop_held_kg", 0.0)), 0.0)
	var fall := 0.0
	if in_win and fruit > 0.0:
		held = minf(held + VegFoodYield.harvest_rate_kg_per_hour(fruit, start_doy, end_doy)
				* dt_hours, fruit)
	elif held > 0.0:
		fall = held
		held = 0.0
		specs["crop_fallen_kg"] = float(specs.get("crop_fallen_kg", 0.0)) + fall
	specs["crop_held_kg"] = held
	var litter := maxf(float(specs.get("litter_kg_year", 0.0)), 0.0) / HOURS_PER_YEAR * dt_hours
	return {"litter_kg": litter, "fall_kg": fall, "in_window": in_win}
