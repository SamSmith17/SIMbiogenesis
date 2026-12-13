class_name VegFoodYield
extends RefCounted

## Food-forest yield from the trees actually standing in a polygon (veg overhaul
## Phase 10; F-054 phase 1: bearing age + litter).
##
## The graph's `plant` node models an annual crop: photosynthesis → biomass every
## hour, gated on a water tank. A food forest is a different thing — perennials
## that are rain-fed and give a crop only inside a harvest window — so rather
## than pretending an orchard is a lettuce bed, this summarises the REAL
## instances inside an OSM area into one bed node's yield.
##
## Pure static math over layer records + the species registry, so it is
## testable offline and the same numbers can be shown in a UI, baked, or
## integrated by the flow engine. The year's water / pollinator / nutrient
## factors and the crop held on the tree are OrchardYear's, not this file's.

## Litter (leaf, twig, spent flower mass) per MATURE tree, kg dry matter / year,
## when a species' food block has no `litter_kg_per_year`. Both are est:
## temperate fruit-tree leaf fall of roughly 10-20 kg DM per tree-year (an
## orchard-floor litter range, not a measurement of one species); a palm or
## cactus food species drops less (est 10).
const LITTER_TEMPERATE_KG := 15.0
const LITTER_PALM_CACTUS_KG := 10.0

## Bearing age used when a food block has no `bearing_years` (est, years).
const BEARING_YEARS_FALLBACK := 4.0


## Age in growth-years before any crop. The catalog's `bearing_years` values are
## est (horticultural ranges, not measurements): Westwood, Temperate-Zone
## Pomology (1993), for a grafted apple / pear start; walnut's first commercial
## crop is often years 7-10; a banana's first bunch comes inside a year.
static func bearing_years(species: String) -> float:
	var fd := VegSpeciesRegistry.food(species)
	return maxf(float(fd.get("bearing_years", BEARING_YEARS_FALLBACK)), 0.0)


## Yield fraction 0..1 for a tree of `age` growth-years that reaches full size
## at `growth_years`. Nothing before `bearing`, a linear ramp from there to
## full at `growth_years`, full after. A tree AT `bearing` yields 0 on that
## birthday and ramps after. `growth_years <= 0` means growth is off (every
## tree stands full size): full yield.
static func bearing_fraction(age: float, bearing: float, growth_years: float) -> float:
	if growth_years <= 0.0:
		return 1.0
	if age < bearing:
		return 0.0
	if age >= growth_years:
		return 1.0
	return clampf((age - bearing) / maxf(growth_years - bearing, 0.001), 0.0, 1.0)


## Litter, kg DM / year, of one MATURE tree of `species`.
static func litter_per_tree(species: String) -> float:
	var fd := VegSpeciesRegistry.food(species)
	if fd.has("litter_kg_per_year"):
		return maxf(float(fd["litter_kg_per_year"]), 0.0)
	var fam := str(VegSpeciesRegistry.entry(species).get("family", ""))
	if fam == "palm" or fam == "cactus":
		return LITTER_PALM_CACTUS_KG
	return LITTER_TEMPERATE_KG


## Summarise every food-bearing plant inside `poly`.
##
## `bulk` is a layer's species → [records] dict; `growth_settings` is what
## VegetationGrowth reads (growth_year + the *_growth_years keys), so an
## immature stand reports a smaller crop. Age comes from
## VegetationGrowth.plant_state(...)["age"], never from the drawn height.
## With no `growth_year` (or growth frozen / off) every tree stands full size.
## Returns:
##   trees            food-bearing instances counted
##   bearing_trees    of those, how many yield something now
##   species_counts   species id → count
##   ages             species id → {count, mean, min, max} in growth-years
##                    (empty while growth is off)
##   kg_per_year      Σ per-tree yield × bearing fraction (POTENTIAL, before
##                    water / pollinator / nutrients)
##   litter_kg_per_year   Σ per-tree litter × bearing fraction (biomass either way)
##   kcal_per_kg      yield-weighted mean energy density
##   kcal_per_year    kg_per_year × kcal_per_kg
##   harvest_start_doy / harvest_end_doy   the dominant species' window
##   dominant         species id contributing the most mass (most numerous when
##                    nothing bears yet, so the window is still the right one)
static func summarize(bulk: Dictionary, poly: PackedVector2Array,
		growth_settings: Dictionary = {}) -> Dictionary:
	var out := {
		"trees": 0, "bearing_trees": 0, "species_counts": {}, "ages": {},
		"kg_per_year": 0.0, "litter_kg_per_year": 0.0,
		"kcal_per_kg": 0.0, "kcal_per_year": 0.0,
		"harvest_start_doy": 1, "harvest_end_doy": 365, "dominant": "",
	}
	if bulk.is_empty() or poly.size() < 3:
		return out
	var per_species_kg := {}
	var counts := {}
	var age_stats := {}
	var total_kg := 0.0
	var total_kcal := 0.0
	var total_litter := 0.0
	var trees := 0
	var bearing_trees := 0
	var has_now := growth_settings.has(VegetationGrowth.KEY_NOW)
	for slot in bulk:
		var species := str(slot)
		var food := VegSpeciesRegistry.food(species)
		if food.is_empty():
			continue
		var per_tree := float(food.get("yield_kg_per_year", 0.0))
		if per_tree <= 0.0:
			continue
		var kcal_kg := float(food.get("kcal_per_kg", 0.0))
		var records: Variant = bulk[slot]
		if not (records is Array):
			continue
		var by := bearing_years(species)
		var litter_tree := litter_per_tree(species)
		# Maturity (years to full size) resolved once per species; 0 = growth
		# off or frozen, where the growth facade is the identity.
		var gy := float(VegetationGrowth.batch_params(species, growth_settings)["maturity"]) \
				if has_now else 0.0
		for item in records as Array:
			if not (item is Dictionary):
				continue
			var d: Dictionary = item
			var pt := Vector2(float(d.get("x", 0.0)), float(d.get("z", 0.0)))
			if not Geometry2D.is_point_in_polygon(pt, poly):
				continue
			trees += 1
			counts[species] = int(counts.get(species, 0)) + 1
			var frac := 1.0
			if gy > 0.0:
				var age := float(VegetationGrowth.plant_state(
						species, d, growth_settings)["age"])
				frac = bearing_fraction(age, by, gy)
				var st: Dictionary = age_stats.get(species, {
						"count": 0, "sum": 0.0, "min": INF, "max": -INF})
				st["count"] = int(st["count"]) + 1
				st["sum"] = float(st["sum"]) + age
				st["min"] = minf(float(st["min"]), age)
				st["max"] = maxf(float(st["max"]), age)
				age_stats[species] = st
			if frac > 0.0:
				bearing_trees += 1
			var kg := per_tree * frac
			per_species_kg[species] = float(per_species_kg.get(species, 0.0)) + kg
			total_kg += kg
			total_kcal += kg * kcal_kg
			total_litter += litter_tree * frac
	var ages := {}
	for k in age_stats:
		var st2: Dictionary = age_stats[k]
		ages[k] = {"count": int(st2["count"]),
				"mean": float(st2["sum"]) / maxf(float(st2["count"]), 1.0),
				"min": float(st2["min"]), "max": float(st2["max"])}
	out["trees"] = trees
	out["bearing_trees"] = bearing_trees
	out["species_counts"] = counts
	out["ages"] = ages
	out["kg_per_year"] = total_kg
	out["litter_kg_per_year"] = total_litter
	out["kcal_per_year"] = total_kcal
	out["kcal_per_kg"] = (total_kcal / total_kg) if total_kg > 0.0 else 0.0
	# The harvest window comes from whichever species contributes the most MASS.
	# Blending windows across species would invent a season no tree here has;
	# a mixed orchard's dominant crop is the honest single answer for one node.
	var best := ""
	var best_kg := 0.0
	for k in per_species_kg:
		if float(per_species_kg[k]) > best_kg:
			best_kg = float(per_species_kg[k])
			best = str(k)
	if best.is_empty():
		# Nothing bears yet: the most numerous species still names the window,
		# so a young orchard's node shows the right season when it comes in.
		var best_n := 0
		for k in counts:
			if int(counts[k]) > best_n:
				best_n = int(counts[k])
				best = str(k)
	if not best.is_empty():
		var fd := VegSpeciesRegistry.food(best)
		out["dominant"] = best
		out["harvest_start_doy"] = int(fd.get("harvest_start_doy", 1))
		out["harvest_end_doy"] = int(fd.get("harvest_end_doy", 365))
	return out


## Merge two summaries of the same area from two layers (the auto and the
## hand-painted veg layer): masses add, the dominant species (and so the harvest
## window) is whichever layer contributes more.
static func merge(a: Dictionary, b: Dictionary) -> Dictionary:
	if int(b.get("trees", 0)) <= 0:
		return a
	if int(a.get("trees", 0)) <= 0:
		return b
	var m := a.duplicate(true)
	m["trees"] = int(a["trees"]) + int(b["trees"])
	m["bearing_trees"] = int(a.get("bearing_trees", 0)) + int(b.get("bearing_trees", 0))
	m["kg_per_year"] = float(a["kg_per_year"]) + float(b["kg_per_year"])
	m["litter_kg_per_year"] = float(a.get("litter_kg_per_year", 0.0)) \
			+ float(b.get("litter_kg_per_year", 0.0))
	m["kcal_per_year"] = float(a["kcal_per_year"]) + float(b["kcal_per_year"])
	m["kcal_per_kg"] = float(m["kcal_per_year"]) / maxf(float(m["kg_per_year"]), 0.001)
	var counts: Dictionary = (a.get("species_counts", {}) as Dictionary).duplicate()
	for k in (b.get("species_counts", {}) as Dictionary):
		counts[k] = int(counts.get(k, 0)) + int((b["species_counts"] as Dictionary)[k])
	m["species_counts"] = counts
	var ages: Dictionary = (a.get("ages", {}) as Dictionary).duplicate(true)
	for k in (b.get("ages", {}) as Dictionary):
		var bs: Dictionary = (b["ages"] as Dictionary)[k]
		if not ages.has(k):
			ages[k] = bs.duplicate()
			continue
		var as_: Dictionary = ages[k]
		var n := int(as_["count"]) + int(bs["count"])
		as_["mean"] = (float(as_["mean"]) * float(as_["count"])
				+ float(bs["mean"]) * float(bs["count"])) / maxf(float(n), 1.0)
		as_["min"] = minf(float(as_["min"]), float(bs["min"]))
		as_["max"] = maxf(float(as_["max"]), float(bs["max"]))
		as_["count"] = n
	m["ages"] = ages
	if float(b.get("kg_per_year", 0.0)) > float(a.get("kg_per_year", 0.0)):
		m["dominant"] = b.get("dominant", "")
		m["harvest_start_doy"] = b.get("harvest_start_doy", 1)
		m["harvest_end_doy"] = b.get("harvest_end_doy", 365)
	return m


## True when `doy` is inside a (possibly year-wrapping) harvest window.
static func in_window(doy: int, start_doy: int, end_doy: int) -> bool:
	if start_doy <= end_doy:
		return doy >= start_doy and doy <= end_doy
	return doy >= start_doy or doy <= end_doy


## Length of a harvest window in days (wrapping windows included).
static func window_days(start_doy: int, end_doy: int) -> int:
	if start_doy <= end_doy:
		return end_doy - start_doy + 1
	return (365 - start_doy + 1) + end_doy


## The harvest rate that delivers a whole year's crop over its window. A year's
## yield lands during the harvest, not spread across the calendar — that is
## what makes a food forest a seasonal event rather than a trickle.
static func harvest_rate_kg_per_hour(kg_per_year: float, start_doy: int,
		end_doy: int) -> float:
	var days := window_days(start_doy, end_doy)
	if days <= 0 or kg_per_year <= 0.0:
		return 0.0
	return kg_per_year / (float(days) * 24.0)


## Days until the window opens (0 while it is open) — the "next harvest" readout.
static func days_until_harvest(doy: int, start_doy: int, end_doy: int) -> int:
	if in_window(doy, start_doy, end_doy):
		return 0
	var d := start_doy - doy
	if d < 0:
		d += 365
	return d
