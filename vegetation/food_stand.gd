class_name FoodStand
extends RefCounted

## F-054 phase 2: the ONE builder of a food stand's food-forest spec keys, and
## the pure part of "mark or plant a food stand".
##
## A food stand is an existing vegetation polygon (an OSM grove, orchard or
## meadow) that holds food-species trees. Where the stand comes from does not
## matter: the OSM import, the drawer's Mark and the drawer's Plant all build the
## graph node's keys here and hand them to `add_imported_plant`, which only
## merges what this file computed. No yield maths lives here: every number is
## VegFoodYield.summarize's (bearing age, litter), so a seedling stand reports
## 0 kg and still a food forest.
##
## Pure: no Node, no autoload, no randomness (positions are a row grid, yaw and
## size come from VegGrowthModel.seed01), so it loads under `--script`.

## Orchard spacing, the same rows an OSM orchard is scattered at.
const ROW_SPACING_M := AutoVegetationGenerator.ORCHARD_ROW_SPACING_M
const IN_ROW_M := AutoVegetationGenerator.ORCHARD_IN_ROW_M
## A planted seedling keeps this far from a tree already standing (m).
const MIN_GAP_M := 2.0
## One Plant action never appends more than this many trees.
const MAX_PLANTED := 2000


## Join two layers' species -> [records] dicts (the auto and the hand-painted
## veg layer) into one, record arrays concatenated; neither input is changed.
static func merge_bulk(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := {}
	for k in a:
		out[k] = (a[k] as Array).duplicate() if a[k] is Array else []
	for k in b:
		if not (b[k] is Array):
			continue
		if out.has(k):
			(out[k] as Array).append_array(b[k] as Array)
		else:
			out[k] = (b[k] as Array).duplicate()
	return out


## The food-forest keys for the trees of `bulk` standing inside `poly`.
## `bulk` is species -> [records] (callers join both veg layers first, see
## merge_bulk). With no food trees the result has NO food block: `osm_tag` and
## `label` only, so the caller makes no graph node.
static func payload(poly: PackedVector2Array, bulk: Dictionary,
		growth_settings: Dictionary, label: String, tag: String) -> Dictionary:
	return payload_from_summary(VegFoodYield.summarize(bulk, poly, growth_settings), label, tag)


## Same as `payload`, from a summary already made (the loader's two-layer
## `VegFoodYield.merge` result, the shape the flow engine's stand provider also
## reads, so a node's stamp and its yearly settle agree).
static func payload_from_summary(summary: Dictionary, label: String, tag: String) -> Dictionary:
	var out := {"osm_tag": tag, "label": label}
	var trees := int(summary.get("trees", 0))
	if trees <= 0:
		return out
	out["food_forest"] = true
	out["food_trees"] = trees
	out["food_kg_per_year"] = float(summary.get("kg_per_year", 0.0))
	out["food_kcal_per_kg"] = float(summary.get("kcal_per_kg", 0.0))
	out["food_kcal_per_year"] = float(summary.get("kcal_per_year", 0.0))
	out["harvest_start_doy"] = int(summary.get("harvest_start_doy", 1))
	out["harvest_end_doy"] = int(summary.get("harvest_end_doy", 365))
	out["food_dominant"] = str(summary.get("dominant", ""))
	var sc: Variant = summary.get("species_counts", {})
	out["food_species"] = (sc as Dictionary).duplicate() if sc is Dictionary else {}
	if summary.has("litter_kg_per_year"):
		out["litter_kg_per_year"] = float(summary["litter_kg_per_year"])
	return out


## True when `payload` holds a food stand (so a graph node should exist).
static func has_stand(p: Dictionary) -> bool:
	return bool(p.get("food_forest", false))


## Stable id of one planted tree: the same stand, species and spot give the same
## string, so two records never share one and an undo names exactly its own.
static func plant_id(tag: String, species: String, x: float, z: float) -> String:
	var h := hash("%s|%s|%d|%d" % [tag, species, roundi(x * 100.0), roundi(z * 100.0)])
	h = (h ^ (h >> 16)) * 0x45d9f3b
	h = h ^ (h >> 16)
	return "fs_%08x" % (h & 0xFFFFFFFF)


## Orchard grid inside `poly`: rows `row_spacing` apart, trees `in_row` apart,
## every other row's walk reversed (the `_scatter_row_crop_polygon` pattern),
## inset half a step from the bounds so no tree sits on the outline. Spots within
## `min_gap` of a point in `existing` are skipped. Deterministic; at most `cap`.
static func spots(poly: PackedVector2Array, existing: PackedVector2Array = PackedVector2Array(),
		row_spacing: float = ROW_SPACING_M, in_row: float = IN_ROW_M,
		min_gap: float = MIN_GAP_M, cap: int = MAX_PLANTED) -> PackedVector2Array:
	var out := PackedVector2Array()
	if poly.size() < 3 or row_spacing <= 0.0 or in_row <= 0.0:
		return out
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var gap2 := min_gap * min_gap
	var z := lo.y + row_spacing * 0.5
	var flip := false
	while z <= hi.y:
		var x := lo.x + in_row * 0.5 if not flip else hi.x - in_row * 0.5
		var step := in_row if not flip else -in_row
		while (not flip and x <= hi.x) or (flip and x >= lo.x):
			var pt := Vector2(x, z)
			if Geometry2D.is_point_in_polygon(pt, poly) and not _near(pt, existing, gap2):
				out.append(pt)
				if out.size() >= cap:
					return out
			x += step
		z += row_spacing
		flip = not flip
	return out


static func _near(pt: Vector2, pts: PackedVector2Array, gap2: float) -> bool:
	if gap2 <= 0.0:
		return false
	for q in pts:
		if pt.distance_squared_to(q) < gap2:
			return true
	return false


## The seedling records for one Plant action: a normal veg record per spot
## ({x, z, yaw, scale} as the layer's add_bulk writes) stamped young at `t_now`
## (VegetationGrowth.stamp_young, so phase 1 yields 0 kg until bearing age) and
## carrying its `plant_id`. Yaw and size come from VegGrowthModel.seed01.
static func seedling_records(poly: PackedVector2Array, species: String, t_now: float,
		tag: String, existing: PackedVector2Array = PackedVector2Array(),
		cap: int = MAX_PLANTED) -> Array:
	var recs: Array = []
	for pt in spots(poly, existing, ROW_SPACING_M, IN_ROW_M, MIN_GAP_M, cap):
		var s := VegGrowthModel.seed01(species, pt.x, pt.y)
		var rec := {
			"x": pt.x, "z": pt.y,
			"yaw": s * TAU,
			"scale": lerpf(0.9, 1.1, VegGrowthModel.sub_seed(s, 2)),
		}
		VegetationGrowth.stamp_young(rec, t_now)
		rec["plant_id"] = plant_id(tag, species, pt.x, pt.y)
		recs.append(rec)
	return recs


## Drop every record whose `plant_id` is in `ids` from a species -> [records]
## dict, and only those. Returns how many went.
static func remove_planted(bulk: Dictionary, ids: Array) -> int:
	if ids.is_empty():
		return 0
	var want := {}
	for i in ids:
		want[str(i)] = true
	var removed := 0
	for slot in bulk.keys():
		var arr: Variant = bulk[slot]
		if not (arr is Array):
			continue
		var kept: Array = []
		for item in arr as Array:
			if item is Dictionary and want.has(str((item as Dictionary).get("plant_id", ""))):
				removed += 1
			else:
				kept.append(item)
		if kept.size() != (arr as Array).size():
			bulk[slot] = kept
	return removed
