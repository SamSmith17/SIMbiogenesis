class_name FoodPreserve
extends RefCounted

## F-054 slice 4: fresh crop → stored food (dry, hull, thresh, cure). Pure: no
## Node, no autoload, no randomness. Fruit loses most mass as water (not stored);
## nuts, grain and roots lose the rest as biomass (hulls, chaff, trim). Kcal
## scalars live in dictionaries, never in Vector2.

## Person-hours per tonne of fresh crop inlet processed. est: hand sorting,
## drying racks and tarp threshing sit well below orchard picking (~40 h/t).
const HOURS_PER_TONNE := 8.0
const MIN_HOURS := 0.1
const EPS := 1.0e-9

const RECIPE_FRUIT := "fruit"
const RECIPE_NUT := "nut"
const RECIPE_GRAIN := "grain"
const RECIPE_ROOT := "root"

## Share of inlet kcal that lands in the food (all recipes est; see FAO 2011 band
## for cereals, USDA moisture for fruit drying, in-shell walnut kernel ratios).
const _KEEP := {
	RECIPE_FRUIT: 0.85,
	RECIPE_NUT: 0.90,
	RECIPE_GRAIN: 0.90,
	RECIPE_ROOT: 0.90,
}
## Food mass as a fraction of inlet mass (est).
const _FOOD_FRAC := {
	RECIPE_FRUIT: 0.20,
	RECIPE_NUT: 0.45,
	RECIPE_GRAIN: 0.88,
	RECIPE_ROOT: 0.92,
}
## Peel / core only for fruit (est); other recipes use inlet − food.
const FRUIT_BIOMASS_FRAC := 0.05

const _FRUIT_SPECIES := {
	"apple": true, "pear": true, "orange": true, "avocado": true, "olive": true,
	"mango": true, "banana": true, "ficus": true, "prickly_pear": true, "date_palm": true,
}
const _NUT_SPECIES := {"walnut": true, "chestnut": true, "coconut_palm": true}
const _GRAIN_SPECIES := {
	"maize": true, "wheat": true, "barley": true, "rye": true, "rice": true,
	"sorghum": true, "beans": true,
}
const _ROOT_SPECIES := {
	"potato": true, "sweet_potato": true, "taro": true, "carrot": true, "beet": true,
	"cassava": true,
}


static func chore_key(node_id: String) -> String:
	return "preserve|%s" % node_id


static func chore_label(what: String) -> String:
	return I18n.f("Dry and store {what}", {"what": what})


static func hours_for(kg: float) -> float:
	return maxf(HOURS_PER_TONNE * maxf(kg, 0.0) / 1000.0, MIN_HOURS)


## The heaviest lot row, or {} when empty.
static func dominant_lot(lots: Array) -> Dictionary:
	var best: Dictionary = {}
	var best_kg := 0.0
	for l in lots:
		var d: Dictionary = l
		var m := maxf(float(d.get("kg", 0.0)), 0.0)
		if m > best_kg:
			best_kg = m
			best = d
	return best


## `override` = node spec preserve_recipe when fruit|nut|grain|root; else auto.
static func recipe_for(species: String, override: String = "") -> String:
	var ov := override.strip_edges().to_lower()
	if ov in [RECIPE_FRUIT, RECIPE_NUT, RECIPE_GRAIN, RECIPE_ROOT]:
		return ov
	var sp := species.strip_edges()
	if _NUT_SPECIES.has(sp):
		return RECIPE_NUT
	if _GRAIN_SPECIES.has(sp):
		return RECIPE_GRAIN
	if _ROOT_SPECIES.has(sp):
		return RECIPE_ROOT
	return RECIPE_FRUIT


## One inlet mass → food, biomass and (fruit only) evaporated water kg.
static func convert(inlet_kg: float, inlet_kcal_per_kg: float, species: String,
		override: String = "") -> Dictionary:
	var inlet := maxf(inlet_kg, 0.0)
	if inlet <= EPS:
		return {"food_kg": 0.0, "food_kcal_per_kg": 0.0, "biomass_kg": 0.0, "water_kg": 0.0,
			"recipe": recipe_for(species, override), "species": species}
	var recipe := recipe_for(species, override)
	var food_kg := inlet * float(_FOOD_FRAC[recipe])
	var biomass_kg := 0.0
	var water_kg := 0.0
	if recipe == RECIPE_FRUIT:
		biomass_kg = inlet * FRUIT_BIOMASS_FRAC
		water_kg = maxf(inlet - food_kg - biomass_kg, 0.0)
	else:
		biomass_kg = maxf(inlet - food_kg, 0.0)
	var keep := float(_KEEP[recipe])
	var food_kcal := 0.0
	if food_kg > EPS:
		food_kcal = keep * maxf(inlet_kcal_per_kg, 0.0) * inlet / food_kg
	return {"food_kg": food_kg, "food_kcal_per_kg": food_kcal, "biomass_kg": biomass_kg,
		"water_kg": water_kg, "recipe": recipe, "species": species}


## `progress` 0..1 of `base_kg` inlet; `applied_frac` stops double counting.
static func process_since(available_kg: float, base_kg: float, applied_frac: float,
		progress: float, max_kg: float) -> Dictionary:
	var avail := maxf(available_kg, 0.0)
	var applied := clampf(applied_frac, 0.0, 1.0)
	if base_kg <= EPS:
		return {"processed_kg": 0.0, "applied_frac": applied}
	var want := maxf(base_kg * (clampf(progress, 0.0, 1.0) - applied), 0.0)
	var take := clampf(minf(want, maxf(max_kg, 0.0)), 0.0, avail)
	return {"processed_kg": take,
		"applied_frac": minf(applied + take / base_kg, 1.0)}


static func chore_lot_gone(chore: Dictionary, lots: Array, species: String) -> bool:
	var sp := str(chore.get("preserve_species", species))
	if sp.is_empty():
		return false
	for l in lots:
		var d: Dictionary = l
		if str(d.get("species", "")) == sp:
			return float(d.get("kg", 0.0)) <= EPS
	return true