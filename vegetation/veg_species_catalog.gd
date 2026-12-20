class_name VegSpeciesCatalog
extends RefCounted

## Named vegetation sub-species used by the card factory, OSM→species chooser,
## and local-mix weights. Each id maps to a mesh family (procedural builder) so
## players can select distinct species without unique artwork per variant.

## Phase 5: "palm" and "cactus" are REAL builder families now (dedicated
## procedural meshes in VegetationCardFactory), no longer aliased onto
## deciduous/shrub. BASE_FAMILIES stays the VegetationLayer slot list.
const BASE_FAMILIES: Array[String] = [
	"pine", "deciduous", "shrub", "grass_lawn", "grass_field",
]
const MESH_FAMILIES: Array[String] = [
	"pine", "deciduous", "shrub", "palm", "cactus", "grass_lawn", "grass_field",
]

## species_id → mesh family used by VegetationCardFactory builders.
## New ids belong in vegetation/species/species_catalog.json (the registry) —
## mesh_family() consults it before this legacy table.
const MESH_FAMILY := {
	# Conifers (pine builder)
	"spruce": "pine",
	"cedar": "pine",
	"fir": "pine",
	"redwood": "pine",
	"hemlock": "pine",
	"douglas_fir": "pine",
	"pine": "pine",
	"white_pine": "pine",
	"eastern_hemlock": "pine",
	"pitch_pine": "pine",
	"red_cedar": "pine",
	"norway_spruce": "pine",
	"conifer": "pine",
	"taiga": "pine",
	# Deciduous (deciduous builder)
	"chestnut": "deciduous",
	"maple": "deciduous",
	"alder": "deciduous",
	"oak": "deciduous",
	"cottonwood": "deciduous",
	"aspen": "deciduous",
	"birch": "deciduous",
	"beech": "deciduous",
	"walnut": "deciduous",
	"apple": "deciduous",
	"pear": "deciduous",
	"orange": "deciduous",
	"avocado": "deciduous",
	"olive": "deciduous",
	"mango": "deciduous",
	"banana": "deciduous",
	"ficus": "deciduous",
	"acacia": "deciduous",
	"red_oak": "deciduous",
	"black_oak": "deciduous",
	"white_oak": "deciduous",
	"red_maple": "deciduous",
	"sugar_maple": "deciduous",
	"norway_maple": "deciduous",
	"black_birch": "deciduous",
	"yellow_birch": "deciduous",
	"hickory": "deciduous",
	"white_ash": "deciduous",
	"black_cherry": "deciduous",
	"black_locust": "deciduous",
	"horse_chestnut": "deciduous",
	"elm": "deciduous",
	"basswood": "deciduous",
	"tupelo": "deciduous",
	"sassafras": "deciduous",
	"broadleaf": "deciduous",
	"deciduous": "deciduous",
	# Palms (palm builder — Phase 5)
	"palm": "palm",
	"coconut_palm": "palm",
	"date_palm": "palm",
	"fan_palm": "palm",
	"sword_fern": "palm",
	"bracken": "palm",
	"hay_scented_fern": "palm",
	"christmas_fern": "palm",
	"cinnamon_fern": "palm",
	# Desert (cactus builder — Phase 5)
	"cactus": "cactus",
	"saguaro": "cactus",
	"prickly_pear": "cactus",
	"joshua_tree": "cactus",
	# Shrub
	"scrub": "shrub",
	"shrub": "shrub",
	"blackberry": "shrub",
	"salal": "shrub",
	"highbush_blueberry": "shrub",
	"lowbush_blueberry": "shrub",
	"mountain_laurel": "shrub",
	"rhododendron": "shrub",
	"winterberry": "shrub",
	"witch_hazel": "shrub",
	"spicebush": "shrub",
	"sweet_pepperbush": "shrub",
	"viburnum": "shrub",
	"multiflora_rose": "shrub",
	"barberry": "shrub",
	"burning_bush": "shrub",
	"buckthorn": "shrub",
	"sumac": "shrub",
	"lilac": "shrub",
	"forsythia": "shrub",
	"hydrangea": "shrub",
	"boxwood": "shrub",
	"yew": "shrub",
	"privet": "shrub",
	"hedge_boxwood": "shrub",
	"hedge_yew": "shrub",
	"hedge_privet": "shrub",
	"hedge_arborvitae": "shrub",
	"hedge_hemlock": "shrub",
	"hedge_beech": "shrub",
	"hedge_mixed": "shrub",
	# Crops (field-grass builder — tall herbaceous stands)
	"corn": "grass_field",
	"wheat": "grass_field",
	"barley": "grass_field",
	"beans": "grass_field",
	"quinoa": "grass_field",
	"squash": "grass_field",
	"tomatoes": "grass_field",
	"potatoes": "grass_field",
	"brassicas": "grass_field",
	"lettuce": "grass_field",
	"grass_lawn": "grass_lawn",
	"grass_field": "grass_field",
}

const CONIFER_IDS: Array[String] = ["spruce", "cedar", "pine", "fir", "douglas_fir",
	"redwood", "hemlock",
	"white_pine", "eastern_hemlock", "pitch_pine", "red_cedar", "norway_spruce"]
const DECIDUOUS_IDS: Array[String] = [
	"chestnut", "maple", "alder", "oak", "cottonwood", "aspen", "birch", "beech", "walnut",
	"apple", "pear", "orange", "avocado", "olive",
	"mango", "banana", "ficus", "acacia",
	"red_oak", "black_oak", "white_oak", "red_maple", "sugar_maple",
	"norway_maple", "black_birch", "yellow_birch", "hickory", "white_ash",
	"black_cherry", "black_locust", "horse_chestnut", "elm", "basswood",
	"tupelo", "sassafras",
]
const PALM_IDS: Array[String] = ["palm", "coconut_palm", "date_palm", "fan_palm"]
const DESERT_IDS: Array[String] = ["cactus", "saguaro", "prickly_pear", "joshua_tree"]
## Forest-floor plants (under the Shrub button): the fern rides the palm
## builder, the bramble the shrub builder.
const UNDERSTORY_IDS: Array[String] = ["sword_fern", "bracken", "salal", "blackberry",
	"hay_scented_fern", "christmas_fern", "cinnamon_fern", "lowbush_blueberry"]
## Named shrubs (VegShrubBuilder), by how they are found: wild, then garden.
const SHRUB_IDS: Array[String] = [
	"highbush_blueberry", "mountain_laurel", "rhododendron", "winterberry", "witch_hazel",
	"spicebush", "sweet_pepperbush", "viburnum", "multiflora_rose", "barberry",
	"burning_bush", "buckthorn", "sumac", "lilac", "forsythia",
	"hydrangea", "boxwood", "yew", "privet",
]
## Hedges: a record is one SECTION of hedge along its own X axis
## (VegShrubBuilder.HEDGE_SECTION_M long), laid end to end by the toolbar.
const HEDGE_IDS: Array[String] = [
	"hedge_boxwood", "hedge_yew", "hedge_privet", "hedge_arborvitae", "hedge_hemlock",
	"hedge_beech", "hedge_mixed",
]
## Trees that carry a real tree's own size and habit in SPECS.
const OWN_SIZE_TREES: Array[String] = [
	"red_oak", "black_oak", "white_oak", "red_maple", "sugar_maple", "norway_maple",
	"black_birch", "yellow_birch", "hickory", "white_ash", "black_cherry", "black_locust",
	"horse_chestnut", "elm", "basswood", "tupelo", "sassafras", "white_pine",
	"eastern_hemlock", "pitch_pine", "red_cedar", "norway_spruce",
]
const CROP_IDS: Array[String] = [
	"corn", "wheat", "barley", "beans", "quinoa", "squash",
	"tomatoes", "potatoes", "brassicas", "lettuce",
]

## Human labels for OSM / local-mix pickers (id → title).
const LABELS := {
	"auto": "Auto (biome)",
	"pine": "Pine",
	"deciduous": "Deciduous",
	"shrub": "Shrub",
	"mixed": "Mixed (local blend)",
	"spruce": "Spruce",
	"cedar": "Cedar",
	"fir": "Fir",
	"redwood": "Redwood",
	"hemlock": "Hemlock",
	"douglas_fir": "Douglas-fir",
	"bracken": "Bracken",
	"salal": "Salal",
	"alder": "Alder",
	"oak": "Oregon white oak",
	"sword_fern": "Sword fern",
	"blackberry": "Blackberry",
	"white_pine": "Eastern white pine",
	"eastern_hemlock": "Eastern hemlock",
	"pitch_pine": "Pitch pine",
	"red_cedar": "Eastern red cedar",
	"norway_spruce": "Norway spruce",
	"red_oak": "Northern red oak",
	"black_oak": "Black oak",
	"white_oak": "White oak",
	"red_maple": "Red maple",
	"sugar_maple": "Sugar maple",
	"norway_maple": "Norway maple",
	"black_birch": "Black birch",
	"yellow_birch": "Yellow birch",
	"hickory": "Shagbark hickory",
	"white_ash": "White ash",
	"black_cherry": "Black cherry",
	"black_locust": "Black locust",
	"horse_chestnut": "Horse chestnut",
	"elm": "American elm",
	"basswood": "Basswood",
	"tupelo": "Tupelo (black gum)",
	"sassafras": "Sassafras",
	"highbush_blueberry": "Highbush blueberry",
	"lowbush_blueberry": "Lowbush blueberry",
	"mountain_laurel": "Mountain laurel",
	"rhododendron": "Rhododendron",
	"winterberry": "Winterberry",
	"witch_hazel": "Witch hazel",
	"spicebush": "Spicebush",
	"sweet_pepperbush": "Sweet pepperbush",
	"viburnum": "Arrowwood viburnum",
	"multiflora_rose": "Multiflora rose",
	"barberry": "Japanese barberry",
	"burning_bush": "Burning bush",
	"buckthorn": "Glossy buckthorn",
	"sumac": "Staghorn sumac",
	"lilac": "Lilac",
	"forsythia": "Forsythia",
	"hydrangea": "Hydrangea",
	"boxwood": "Boxwood",
	"yew": "Yew",
	"privet": "Privet",
	"hedge_boxwood": "Hedge: boxwood",
	"hedge_yew": "Hedge: yew",
	"hedge_privet": "Hedge: privet",
	"hedge_arborvitae": "Hedge: arborvitae",
	"hedge_hemlock": "Hedge: hemlock",
	"hedge_beech": "Hedge: beech",
	"hedge_mixed": "Hedgerow (mixed, unclipped)",
	"hay_scented_fern": "Hay-scented fern",
	"christmas_fern": "Christmas fern",
	"cinnamon_fern": "Cinnamon fern",
	"chestnut": "Chestnut",
	"maple": "Maple",
	"cottonwood": "Cottonwood",
	"aspen": "Aspen",
	"birch": "Birch",
	"beech": "Beech",
	"apple": "Apple",
	"pear": "Pear",
	"orange": "Orange",
	"avocado": "Avocado",
	"cactus": "Cactus",
	"joshua_tree": "Joshua tree",
	"corn": "Corn",
	"wheat": "Wheat",
	"barley": "Barley",
	"beans": "Beans",
	"quinoa": "Quinoa",
	"squash": "Squash",
	"tomatoes": "Tomatoes",
	"potatoes": "Potatoes",
	"brassicas": "Brassicas",
	"lettuce": "Lettuce",
}

## Default structural growth years (trees) or days (crops when flagged).
## Crops use growth_days via VegetationGrowth.growth_span_hours.
const DEFAULT_GROWTH_YEARS := {
	"pine": 20.0, "spruce": 25.0, "cedar": 30.0, "fir": 22.0, "redwood": 80.0,
	"hemlock": 28.0, "alder": 10.0, "oak": 40.0, "douglas_fir": 30.0,
	"deciduous": 12.0, "chestnut": 25.0, "maple": 18.0, "cottonwood": 15.0,
	"aspen": 12.0, "birch": 14.0, "beech": 40.0,
	"apple": 8.0, "pear": 8.0, "orange": 6.0, "avocado": 10.0,
	"shrub": 5.0, "cactus": 15.0, "joshua_tree": 40.0,
	"white_pine": 28.0,
	"eastern_hemlock": 35.0,
	"pitch_pine": 25.0,
	"red_cedar": 25.0,
	"norway_spruce": 28.0,
	"red_oak": 35.0,
	"black_oak": 35.0,
	"white_oak": 45.0,
	"red_maple": 18.0,
	"sugar_maple": 30.0,
	"norway_maple": 20.0,
	"black_birch": 20.0,
	"yellow_birch": 25.0,
	"hickory": 40.0,
	"white_ash": 25.0,
	"black_cherry": 20.0,
	"black_locust": 15.0,
	"horse_chestnut": 25.0,
	"elm": 22.0,
	"basswood": 22.0,
	"tupelo": 30.0,
	"sassafras": 12.0,
	"highbush_blueberry": 8.0,
	"lowbush_blueberry": 4.0,
	"mountain_laurel": 12.0,
	"rhododendron": 12.0,
	"winterberry": 7.0,
	"witch_hazel": 10.0,
	"spicebush": 8.0,
	"sweet_pepperbush": 5.0,
	"viburnum": 7.0,
	"multiflora_rose": 3.0,
	"barberry": 5.0,
	"burning_bush": 7.0,
	"buckthorn": 5.0,
	"sumac": 5.0,
	"lilac": 8.0,
	"forsythia": 5.0,
	"hydrangea": 5.0,
	"boxwood": 12.0,
	"yew": 12.0,
	"privet": 5.0,
	"hedge_boxwood": 12.0,
	"hedge_yew": 12.0,
	"hedge_privet": 5.0,
	"hedge_arborvitae": 8.0,
	"hedge_hemlock": 10.0,
	"hedge_beech": 10.0,
	"hedge_mixed": 8.0,
	"hay_scented_fern": 3.0,
	"christmas_fern": 4.0,
	"cinnamon_fern": 4.0,
}

const DEFAULT_GROWTH_DAYS := {
	"corn": 100.0, "wheat": 120.0, "barley": 90.0, "beans": 75.0,
	"quinoa": 110.0, "squash": 90.0, "tomatoes": 80.0, "potatoes": 90.0,
	"brassicas": 70.0, "lettuce": 90.0,
}

## Years (or days for crops) after maturity before scale fades to senescent.
const DEFAULT_SENESCENCE := {
	"pine": 40.0, "spruce": 50.0, "cedar": 60.0, "fir": 45.0, "redwood": 200.0,
	"deciduous": 25.0, "chestnut": 40.0, "maple": 30.0, "cottonwood": 20.0,
	"aspen": 18.0, "birch": 20.0, "beech": 60.0,
	"apple": 30.0, "pear": 30.0, "orange": 25.0, "avocado": 35.0,
	"shrub": 8.0, "cactus": 30.0, "joshua_tree": 80.0,
	"white_pine": 60.0,
	"eastern_hemlock": 80.0,
	"pitch_pine": 45.0,
	"red_cedar": 60.0,
	"norway_spruce": 50.0,
	"red_oak": 60.0,
	"black_oak": 50.0,
	"white_oak": 80.0,
	"red_maple": 35.0,
	"sugar_maple": 60.0,
	"norway_maple": 40.0,
	"black_birch": 35.0,
	"yellow_birch": 45.0,
	"hickory": 60.0,
	"white_ash": 45.0,
	"black_cherry": 30.0,
	"black_locust": 25.0,
	"horse_chestnut": 50.0,
	"elm": 40.0,
	"basswood": 40.0,
	"tupelo": 60.0,
	"sassafras": 20.0,
	"highbush_blueberry": 20.0,
	"lowbush_blueberry": 12.0,
	"mountain_laurel": 30.0,
	"rhododendron": 30.0,
	"winterberry": 15.0,
	"witch_hazel": 20.0,
	"spicebush": 15.0,
	"sweet_pepperbush": 12.0,
	"viburnum": 15.0,
	"multiflora_rose": 10.0,
	"barberry": 12.0,
	"burning_bush": 15.0,
	"buckthorn": 12.0,
	"sumac": 10.0,
	"lilac": 30.0,
	"forsythia": 15.0,
	"hydrangea": 15.0,
	"boxwood": 40.0,
	"yew": 50.0,
	"privet": 15.0,
	"hedge_boxwood": 40.0,
	"hedge_yew": 50.0,
	"hedge_privet": 15.0,
	"hedge_arborvitae": 30.0,
	"hedge_hemlock": 40.0,
	"hedge_beech": 40.0,
	"hedge_mixed": 25.0,
	"hay_scented_fern": 10.0,
	"christmas_fern": 15.0,
	"cinnamon_fern": 15.0,
	"corn": 20.0, "wheat": 25.0, "barley": 20.0, "beans": 15.0,
	"quinoa": 20.0, "squash": 20.0, "tomatoes": 15.0, "potatoes": 15.0,
	"brassicas": 15.0, "lettuce": 15.0,
}


static func mesh_family(species: String) -> String:
	if MESH_FAMILY.has(species):
		return str(MESH_FAMILY[species])
	if species in BASE_FAMILIES:
		return species
	# Registry-defined species (Phase 5): family comes from the JSON catalog.
	var reg_fam := VegSpeciesRegistry.family(species)
	if not reg_fam.is_empty() and reg_fam in MESH_FAMILIES:
		return reg_fam
	return "deciduous"


static func is_crop(species: String) -> bool:
	return species in CROP_IDS


static func is_hedge(species: String) -> bool:
	return species.begins_with("hedge_")


static func is_tree_family(species: String) -> bool:
	var fam := mesh_family(species)
	return fam == "pine" or fam == "deciduous"


static func all_selectable_ids() -> Array[String]:
	var out: Array[String] = []
	out.append_array(CONIFER_IDS)
	out.append_array(DECIDUOUS_IDS)
	out.append_array(PALM_IDS)
	out.append_array(DESERT_IDS)
	out.append_array(CROP_IDS)
	# Any registry-only species (added via JSON without touching this file).
	for id in VegSpeciesRegistry.all_ids():
		if id not in out and id not in BASE_FAMILIES:
			out.append(id)
	return out


static func label_for(id: String) -> String:
	if LABELS.has(id):
		return str(LABELS[id])
	if VegSpeciesRegistry.has_species(id):
		return VegSpeciesRegistry.label(id)
	return id.capitalize()


## Flat dim key per family the SPECS geometry maps onto. Tree families use the
## v3 real-world dims (Vegetation Overhaul v2); the archetype id rides along as
## a non-numeric dim (ratio scaling below skips non-floats).
const _FAMILY_DIM_KEYS := {
	"pine": {"height_m": "height_m", "crown_width_m": "crown_m",
		"trunk_diameter_cm": "trunk_cm", "crown_base_pct": "crown_base_pct",
		"archetype": "archetype"},
	"deciduous": {"height_m": "height_m", "crown_width_m": "crown_m",
		"trunk_diameter_cm": "trunk_cm", "crown_base_pct": "crown_base_pct",
		"archetype": "archetype"},
	"shrub": {"card_w": "width", "card_h": "height"},
	"palm": {"card_w": "width", "card_h": "height", "trunk_w": "trunk_w"},
	"cactus": {"card_w": "width", "card_h": "height"},
	"grass_lawn": {"card_w": "width", "card_h": "height"},
	"grass_field": {"card_w": "width", "card_h": "height"},
}


## Side channel written by settings_with_variant: the pre-resolution value of
## every key it rewrote (RESOLVE_ABSENT = the key was not there), so a second
## resolution starts from the original dict.
const KEY_RESOLVE_RAW := "_resolve_raw"
const RESOLVE_ABSENT := "<absent>"

## ONE tree's own look (the V toolbar's Select → Tune look → "This tree"):
## unprefixed keys in the species-override form (height_m, albedo_tint, …),
## riding the record's card_settings. The STRONGEST layer: it beats the
## species override, user family edits and SPECS, and is never gated by the
## generic-family rule below — a tree the player tuned by hand looks exactly
## as tuned.
const KEY_INSTANCE_OVERRIDE := "_instance_over"


## Resolve the FLAT settings dict a builder sees for one species, with the
## Phase 2 precedence: per-species user override > user family edit > catalog
## SPECS variant > family default. The old version only filled ABSENT family
## keys — and the merged style always carries every family key, so a variant's
## SPECS dims/colors NEVER applied: spruce == cedar == fir, every deciduous
## variant byte-identical ("all subspecies are placeholders").
##
## User-edit provenance comes from the VegStyleStore side channels riding the
## settings dict: _user_family_keys (flat family keys the player explicitly
## set) and _species_overrides (unprefixed per-species values).
## True when a family-wide tuning ("every shrub 3.5x") does not touch this plant:
## it keeps the size and habit in SPECS until it is tuned itself. A shrub family
## runs from 20 cm to 5 m, and tuning saved for the old card shrubs would blow the
## new ones up; the trees are drawn to their real species' numbers.
static func keeps_own_size(species: String, settings: Dictionary = {}) -> bool:
	if species in OWN_SIZE_TREES or species in ["hay_scented_fern", "christmas_fern", "cinnamon_fern"]:
		return true
	return mesh_family(species) == "shrub" and species != "shrub" and species != "scrub" \
		and VegetationCardFactory.shrub_builder_on(settings)


## The family edits this plant ignores: all of them when it keeps its own size;
## for the plain shrub, "Bulk x" (a slider only the old cards had) and the sinking
## that made up for it.
static func _ignored_family_keys(species: String, family: String, settings: Dictionary,
		user_family: Array) -> Array:
	var out: Array = []
	var prefix := family + "_"
	if keeps_own_size(species, settings):
		for k in user_family:
			if str(k).begins_with(prefix) and str(k) != "shrub_builder":
				out.append(str(k))
	elif family == "shrub" and "shrub_bulk_scale" in user_family \
			and VegetationCardFactory.shrub_builder_on(settings):
		for k in ["shrub_bulk_scale", "shrub_vertical_offset_m"]:
			if k in user_family:
				out.append(k)
	return out


static func settings_with_variant(species: String, settings: Dictionary,
		specs: Dictionary) -> Dictionary:
	var family := mesh_family(species)
	var out := settings.duplicate(true)
	# IDEMPOTENT: a dict that was already resolved (the world resolves a batch
	# and the mesh builder resolves again; the preview resolved once) gets its
	# original values back first. Without this a family-wide size edit was
	# ratio-scaled twice in the world and once in Tune look — "what I see is
	# not what I get" (a 75 cm Pine-family trunk made a 400 cm Douglas-fir).
	var raw: Dictionary = {}
	if out.get(KEY_RESOLVE_RAW) is Dictionary:
		var prev: Dictionary = out[KEY_RESOLVE_RAW]
		for k in prev:
			if prev[k] is String and str(prev[k]) == RESOLVE_ABSENT:
				out.erase(k)
			else:
				out[k] = prev[k]
		out.erase(KEY_RESOLVE_RAW)
	# Every write below goes through put(), which remembers the value it
	# replaced (Dictionaries are shared by the lambda, so raw fills in place).
	var put := func(k: String, v: Variant) -> void:
		if not raw.has(k):
			raw[k] = out[k] if out.has(k) else RESOLVE_ABSENT
		out[k] = v
	var spec: Dictionary = specs.get(species, specs.get(family, {}))
	out["_variant_species"] = species
	var inst: Dictionary = out[KEY_INSTANCE_OVERRIDE] \
		if out.get(KEY_INSTANCE_OVERRIDE) is Dictionary else {}
	if spec.is_empty():
		_put_instance_keys(inst, family, out, put, [])
		out[KEY_RESOLVE_RAW] = raw
		return out
	var user_family: Array = out.get(VegStyleStore.KEY_USER_FAMILY, [])
	var overrides_all: Dictionary = out.get(VegStyleStore.KEY_SPECIES_OVERRIDES, {})
	var over: Dictionary = overrides_all.get(species, {}) if overrides_all.get(species) is Dictionary else {}
	var named_variant := species != family and specs.has(species)
	# A species-layer entry for the GENERIC family id ("Save as species default"
	# on plain Deciduous) is the WEAKEST user layer: it yields to any user
	# family edit — per-map tuning or a family-wide Apply. Un-gated it outranked
	# per-map family values forever ("my per-map tuning does nothing").
	# Exception: an entry THIS MAP wrote (Select → "All of these in this
	# world") is the player naming that species on this map, so it wins.
	var map_species: Array = out[VegStyleStore.KEY_MAP_SPECIES] \
		if out.get(VegStyleStore.KEY_MAP_SPECIES) is Array else []
	var generic_self := species == family and species not in map_species
	# Provenance out-channel: species-override values count as EXPLICIT user
	# edits downstream (the v3 macro system derives Advanced values unless the
	# player explicitly set them — see VegetationCardFactory._derived_or_user).
	var explicit_out: Array = (user_family as Array).duplicate()
	# Geometry dims.
	var dims: Dictionary = _FAMILY_DIM_KEYS.get(family, {})
	var fam_defaults: Dictionary = VegetationStyleConfig.defaults()
	var ignored := _ignored_family_keys(species, family, out, user_family)
	if not ignored.is_empty():
		user_family = user_family.filter(func(k: Variant) -> bool: return str(k) not in ignored)
		explicit_out = user_family.duplicate()
		for k: String in ignored:
			if fam_defaults.has(k):
				put.call(k, fam_defaults[k])
			elif out.has(k):
				put.call(k, null)
				out.erase(k)
	for dim in dims:
		var flat_key := "%s_%s" % [family, dim]
		var spec_key := str(dims[dim])
		var is_string_dim: bool = spec.get(spec_key) is String \
			or over.get(dim) is String or out.get(flat_key) is String
		if over.has(dim) and not (generic_self and flat_key in user_family):
			put.call(flat_key, over[dim] if is_string_dim else float(over[dim]))
			if flat_key not in explicit_out:
				explicit_out.append(flat_key)
		elif named_variant and spec.has(spec_key):
			if is_string_dim:
				# Categorical dim (archetype): SPECS applies unless the player
				# picked one family-wide (no ratio concept for enums).
				if flat_key not in user_family:
					put.call(flat_key, spec[spec_key])
			else:
				var specs_val := float(spec[spec_key])
				if flat_key in user_family:
					# A user family edit SCALES every subspecies dim instead of
					# replacing it: "make deciduous trees taller" must not turn
					# birch, beech and chestnut into byte-identical clones —
					# which is exactly what any fully-tuned map did when family
					# edits flat-out beat SPECS ("all subspecies are
					# placeholders" back through the per-map door). Ratio over
					# the family DEFAULT, bounded so an extreme tune can't
					# explode a variant (0.15–8 also lifts the old 4× cap that
					# stopped players growing big subspecies pines).
					var base_val := float(fam_defaults.get(flat_key, 0.0))
					if absf(base_val) > 0.0001:
						var ratio := clampf(float(out.get(flat_key, base_val)) / base_val,
							0.15, 8.0)
						put.call(flat_key, specs_val * ratio)
					# else: keep the user's absolute value (no baseline).
				else:
					put.call(flat_key, specs_val)
		# else: keep the flat value (user family edit, or family default for
		# the generic family species itself).
	# Non-dim per-species overrides (fur/whorl fine keys, offsets, bark_tint …)
	# apply onto the family keys directly.
	for k in over:
		var key := str(k)
		if dims.has(key) or key == "albedo_tint" or key == "highlight_tint":
			continue
		var flat_over := "%s_%s" % [family, key]
		if generic_self and flat_over in user_family:
			continue
		put.call(flat_over, over[k])
		if flat_over not in explicit_out:
			explicit_out.append(flat_over)
	# The one tree's own look last: it beats everything above.
	_put_instance_keys(inst, family, out, put, explicit_out)
	put.call(VegStyleStore.KEY_USER_FAMILY, explicit_out)
	# Colors: same ladder. SPECS carry real per-variant palettes (birch/aspen
	# white bark, maple's orange highlight) that were previously unreachable.
	var family_albedo := "%s_albedo_tint" % family
	var family_hi := "%s_highlight_tint" % family
	var albedo_key := "%s_albedo_tint" % species
	var hi_key := "%s_highlight_tint" % species
	if inst.get("albedo_tint") is Color:
		put.call(family_albedo, inst["albedo_tint"])
	elif over.has("albedo_tint") and not (generic_self and family_albedo in user_family):
		put.call(family_albedo, over["albedo_tint"])
	elif out.has(albedo_key) and species != family:
		put.call(family_albedo, out[albedo_key])
	elif named_variant and spec.has("top") and family_albedo not in user_family:
		put.call(family_albedo, spec["top"])
	if inst.get("highlight_tint") is Color:
		put.call(family_hi, inst["highlight_tint"])
	elif over.has("highlight_tint") and not (generic_self and family_hi in user_family):
		put.call(family_hi, over["highlight_tint"])
	elif out.has(hi_key) and species != family:
		put.call(family_hi, out[hi_key])
	elif named_variant and spec.has("highlight") and family_hi not in user_family:
		put.call(family_hi, spec["highlight"])
	# Bark color (birch/aspen white trunks). bark_albedo_tint is not in
	# defaults(), so its presence means an explicit user/global choice — only
	# fill from SPECS when unset.
	if named_variant and spec.has("bark") and not out.has("bark_albedo_tint"):
		put.call("bark_albedo_tint", VegetationCardFactory.bark_paint_color(spec["bark"]))
	out[KEY_RESOLVE_RAW] = raw
	return out


## Write a per-tree override onto the family flat keys. Dims and every other
## key alike (no SPECS ratio: the values ARE this tree's numbers); albedo and
## highlight tints go through the colour ladder in the caller.
static func _put_instance_keys(inst: Dictionary, family: String, out: Dictionary,
		put: Callable, explicit_out: Array) -> void:
	if inst.is_empty():
		return
	var dims: Dictionary = _FAMILY_DIM_KEYS.get(family, {})
	for k in inst:
		var key := str(k)
		if key == "albedo_tint" or key == "highlight_tint" or key.begins_with("_"):
			continue
		var flat_key := "%s_%s" % [family, key]
		var v: Variant = inst[k]
		if dims.has(key) and (v is float or v is int):
			v = float(v)
		put.call(flat_key, v)
		if flat_key not in explicit_out:
			explicit_out.append(flat_key)


## Subspecies ids under a paint-dock family button (Pine / Decid / Shrub / grass).
## Palms ride the Decid button and cacti the Shrub button until the Phase 8
## dock redesign gives exotics their own picker.
## Species that turn before the rest of the wood: [first day, day all the way
## there, how far]. Days are northern ones. Horse chestnuts brown in late summer
## from leaf blotch; the others are just the first to colour.
const EARLY_AUTUMN := {
	"horse_chestnut": [205.0, 250.0, 0.92],
	"tupelo": [242.0, 278.0, 1.0],
	"sumac": [248.0, 280.0, 1.0],
	"red_maple": [255.0, 285.0, 1.0],
	"burning_bush": [258.0, 288.0, 1.0],
}


## The autumn amount a species shows when the wood as a whole shows `autumn`
## (0..1) on northern day `doy`. `seasonal` = how seasonal the place is (0 in
## the tropics).
static func early_autumn(species: String, doy: float, autumn: float, seasonal: float = 1.0) -> float:
	if species == "hedge_beech":
		# Clipped beech holds its dead copper leaves until the spring buds.
		var held := maxf(smoothstep(288.0, 312.0, doy), 1.0 - smoothstep(104.0, 122.0, doy))
		return maxf(autumn, held * clampf(seasonal, 0.0, 1.0))
	if not EARLY_AUTUMN.has(species) or doy > 345.0:
		return autumn
	var e: Array = EARLY_AUTUMN[species]
	return maxf(autumn, smoothstep(float(e[0]), float(e[1]), doy) * float(e[2]) * clampf(seasonal, 0.0, 1.0))


static func subspecies_for_family(family: String) -> Array[String]:
	match family:
		"pine":
			return CONIFER_IDS.duplicate()
		"deciduous":
			var d: Array[String] = DECIDUOUS_IDS.duplicate()
			d.append("deciduous")
			d.append_array(PALM_IDS)
			return d
		"palm":
			return PALM_IDS.duplicate()
		"cactus":
			return DESERT_IDS.duplicate()
		"shrub":
			var s: Array[String] = ["shrub"]
			s.append_array(UNDERSTORY_IDS)
			s.append_array(SHRUB_IDS)
			s.append_array(HEDGE_IDS)
			s.append_array(DESERT_IDS)
			return s
		"grass_lawn":
			return ["grass_lawn"] as Array[String]
		"grass_field":
			var g: Array[String] = ["grass_field"]
			g.append_array(CROP_IDS)
			return g
		_:
			return [family] as Array[String]


## True when species can be painted / stored in the manual vegetation layer.
static func is_paintable(species: String) -> bool:
	return MESH_FAMILY.has(species) or species in BASE_FAMILIES \
		or VegSpeciesRegistry.has_species(species)
