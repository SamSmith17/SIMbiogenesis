class_name BuildingStylePacks
extends RefCounted

## Street styles for the merged OSM building mesh (F-023). A pack is what the
## one-mesh street can draw: wall materials (and a second one above the first
## storey or in the gables), wall / roof / trim / shutter colours, a mix of
## roof shapes and roof materials for houses OSM says nothing about, the eave
## overhang, chimneys, the window grammar the wall shader paints
## (building_wall.gdshader grammar()) and how many houses have a light on at
## night. One pack per world; each house hashes its own picks inside it. OSM
## tags always win (material, colour, roof:shape, height). A look, not a
## match to the real building.

## Window grammars, mirrored by building_wall.gdshader's grammar() table.
## 0 = no shader windows (a hero building with real openings).
const GRAMMAR_NONE := 0
const GRAMMAR_CRAFTSMAN := 1
const GRAMMAR_RANCH := 2
const GRAMMAR_ADOBE := 3
const GRAMMAR_COTTAGE := 4
const GRAMMAR_INDUSTRIAL := 5
const GRAMMAR_TRAILER := 6
const GRAMMAR_BLOCK := 7
const GRAMMAR_VICTORIAN := 8
const GRAMMAR_MODERN := 9
const GRAMMAR_COLONIAL := 10
const GRAMMAR_FARMHOUSE := 11
const GRAMMAR_MISSION := 12

## Trim and shutter colours by index, mirrored by the wall shader's
## trim_color(). The wall's COLOR.a carries the trim index.
const TRIM := [
	Color(0.93, 0.93, 0.90),  # 0 white
	Color(0.88, 0.84, 0.72),  # 1 cream
	Color(0.20, 0.21, 0.22),  # 2 charcoal
	Color(0.30, 0.21, 0.14),  # 3 dark brown
	Color(0.16, 0.27, 0.19),  # 4 forest green
	Color(0.15, 0.20, 0.32),  # 5 navy
	Color(0.46, 0.14, 0.12),  # 6 barn red
	Color(0.58, 0.42, 0.28),  # 7 natural wood
]

## Roof materials: name -> COLOR.a on the roof surface (building_roof.gdshader).
const ROOF_MAT_ALPHA := {"flat": 0.0, "fascia": 0.25, "tile": 0.5, "metal": 0.75, "shingle": 1.0}
const TILE_PALETTE := [[0.62, 0.30, 0.20], [0.70, 0.38, 0.24], [0.55, 0.27, 0.19], [0.66, 0.44, 0.30]]
const METAL_PALETTE := [[0.30, 0.32, 0.34], [0.62, 0.64, 0.66], [0.36, 0.16, 0.14],
	[0.20, 0.26, 0.22], [0.18, 0.19, 0.20]]

const DEFAULT_ID := "auto"

## Wall mode ints are BuildingBuilder.WallMode values, written as literals so
## this table loads with a stale class cache (LAP 0, TRAILER 1, CORRUGATED 2,
## PLYWOOD 3, STUCCO 4, BRICK 5, BATTEN 6, SHINGLE 7). An upper mode of -1 is
## one material all the way up. Weighted lists are [value, weight].
const PACKS := {
	"auto": {
		"label": "Mixed (as mapped)",
		"blurb": "A varied mix: siding, brick, board-and-batten and stucco, mostly gables, some hips.",
		"wall_modes": [],          # empty = BuildingBuilder.resolve_wall_mode
		"upper_modes": [[-1, 7], [7, 2], [0, 1]],
		"palette": [],             # empty = BuildingBuilder.WALL_PALETTE
		"roof_palette": [],
		"roof_mix": [["gabled", 6], ["hipped", 3], ["pyramidal", 1]],
		"roof_mats": [["shingle", 9], ["metal", 1]],
		"pitch_deg": 28.0, "pitch_jitter": 6.0,
		"trim_set": [0, 0, 0, 1, 2, 3], "shutters": 0.2, "shutter_set": [2, 4, 5, 6],
		"chimney": 0.35, "overhang_m": 0.35,
		"grammar": GRAMMAR_CRAFTSMAN,
		"grammar_mix": [[GRAMMAR_CRAFTSMAN, 4], [GRAMMAR_COTTAGE, 2], [GRAMMAR_COLONIAL, 2],
			[GRAMMAR_RANCH, 2], [GRAMMAR_FARMHOUSE, 1]],
		"lit": 0.55,
	},
	"craftsman": {
		"label": "Craftsman",
		"blurb": "Lap siding with shingled gables in earthy greens and browns, low gables, deep eaves.",
		"wall_modes": [[0, 6], [7, 2], [6, 1], [5, 1]],
		"upper_modes": [[-1, 4], [7, 5], [6, 1]],
		"palette": [[0.55, 0.58, 0.46], [0.48, 0.40, 0.31], [0.80, 0.74, 0.60],
			[0.42, 0.47, 0.44], [0.62, 0.50, 0.38], [0.86, 0.82, 0.72]],
		"roof_palette": [[0.20, 0.18, 0.16], [0.26, 0.22, 0.19], [0.17, 0.18, 0.19]],
		"roof_mix": [["gabled", 8], ["hipped", 2]],
		"roof_mats": [["shingle", 1]],
		"pitch_deg": 24.0, "pitch_jitter": 3.0,
		"trim_set": [1, 3, 7, 0], "shutters": 0.0, "shutter_set": [],
		"chimney": 0.5, "overhang_m": 0.6, "grammar": GRAMMAR_CRAFTSMAN, "lit": 0.6,
	},
	"ranch": {
		"label": "Ranch",
		"blurb": "Long single-storey houses in siding, stucco or brick, low hipped roofs, wide windows.",
		"wall_modes": [[0, 4], [4, 3], [5, 3]],
		"upper_modes": [[-1, 1]],
		"palette": [[0.80, 0.72, 0.60], [0.70, 0.56, 0.46], [0.86, 0.84, 0.78],
			[0.60, 0.62, 0.60], [0.74, 0.66, 0.52]],
		"roof_palette": [[0.24, 0.22, 0.20], [0.30, 0.26, 0.22], [0.18, 0.19, 0.20]],
		"roof_mix": [["hipped", 7], ["gabled", 3]],
		"roof_mats": [["shingle", 1]],
		"pitch_deg": 20.0, "pitch_jitter": 3.0,
		"trim_set": [0, 1, 3], "shutters": 0.3, "shutter_set": [2, 5, 4],
		"chimney": 0.3, "overhang_m": 0.5, "grammar": GRAMMAR_RANCH, "lit": 0.55,
	},
	"adobe": {
		"label": "Adobe",
		"blurb": "Stucco in earth tones, flat roofs, small deep-set windows.",
		"wall_modes": [[4, 1]],
		"upper_modes": [[-1, 1]],
		"palette": [[0.76, 0.60, 0.44], [0.82, 0.68, 0.52], [0.70, 0.52, 0.38],
			[0.86, 0.76, 0.62], [0.66, 0.46, 0.34]],
		"roof_palette": [[0.62, 0.52, 0.42], [0.56, 0.46, 0.36]],
		"roof_mix": [["flat", 1]],
		"roof_mats": [["flat", 1]],
		"pitch_deg": 0.0, "pitch_jitter": 0.0,
		"trim_set": [3], "shutters": 0.0, "shutter_set": [],
		"chimney": 0.0, "overhang_m": 0.0, "grammar": GRAMMAR_ADOBE, "lit": 0.5,
	},
	"mission": {
		"label": "Mission / Spanish",
		"blurb": "White and sand stucco, clay tile roofs, arched windows.",
		"wall_modes": [[4, 1]],
		"upper_modes": [[-1, 1]],
		"palette": [[0.94, 0.92, 0.86], [0.90, 0.84, 0.72], [0.86, 0.76, 0.62],
			[0.92, 0.88, 0.80]],
		"roof_palette": [],
		"roof_mix": [["hipped", 6], ["gabled", 3], ["flat", 1]],
		"roof_mats": [["tile", 9], ["shingle", 1]],
		"pitch_deg": 22.0, "pitch_jitter": 3.0,
		"trim_set": [3, 7], "shutters": 0.3, "shutter_set": [3, 4],
		"chimney": 0.2, "overhang_m": 0.4, "grammar": GRAMMAR_MISSION, "lit": 0.55,
	},
	"cottage": {
		"label": "Cottage",
		"blurb": "White and pastel siding with shingled gables, steep roofs, paned windows, shutters.",
		"wall_modes": [[0, 6], [7, 3], [6, 1]],
		"upper_modes": [[-1, 6], [7, 4]],
		"palette": [[0.92, 0.91, 0.88], [0.80, 0.86, 0.88], [0.90, 0.84, 0.70],
			[0.84, 0.88, 0.80], [0.88, 0.80, 0.80]],
		"roof_palette": [[0.22, 0.23, 0.26], [0.34, 0.24, 0.20], [0.16, 0.17, 0.19]],
		"roof_mix": [["gabled", 1]],
		"roof_mats": [["shingle", 8], ["metal", 2]],
		"pitch_deg": 40.0, "pitch_jitter": 5.0,
		"trim_set": [0, 0, 1], "shutters": 0.6, "shutter_set": [4, 5, 6, 2],
		"chimney": 0.55, "overhang_m": 0.25, "grammar": GRAMMAR_COTTAGE, "lit": 0.6,
	},
	"colonial": {
		"label": "Colonial",
		"blurb": "Brick or white clapboard, two storeys, paned windows with shutters, chimneys.",
		"wall_modes": [[5, 5], [0, 5]],
		"upper_modes": [[-1, 1]],
		"palette": [[0.92, 0.91, 0.87], [0.86, 0.84, 0.78], [0.72, 0.76, 0.78],
			[0.88, 0.82, 0.68]],
		"roof_palette": [[0.16, 0.17, 0.18], [0.22, 0.22, 0.24], [0.26, 0.20, 0.18]],
		"roof_mix": [["gabled", 7], ["hipped", 3]],
		"roof_mats": [["shingle", 1]],
		"pitch_deg": 35.0, "pitch_jitter": 3.0,
		"trim_set": [0], "shutters": 0.85, "shutter_set": [2, 4, 5],
		"chimney": 0.8, "overhang_m": 0.3, "grammar": GRAMMAR_COLONIAL, "lit": 0.6,
		"two_storey": true,
	},
	"victorian": {
		"label": "Victorian",
		"blurb": "Steep gables, fish-scale shingles up top, bold colours, tall narrow windows.",
		"wall_modes": [[0, 7], [7, 3]],
		"upper_modes": [[7, 7], [-1, 3]],
		"palette": [[0.32, 0.50, 0.50], [0.48, 0.30, 0.40], [0.78, 0.64, 0.30],
			[0.56, 0.62, 0.46], [0.74, 0.50, 0.50], [0.36, 0.42, 0.56]],
		"roof_palette": [[0.18, 0.18, 0.20], [0.26, 0.20, 0.22], [0.20, 0.26, 0.22]],
		"roof_mix": [["gabled", 7], ["hipped", 2], ["pyramidal", 1]],
		"roof_mats": [["shingle", 7], ["metal", 3]],
		"pitch_deg": 45.0, "pitch_jitter": 5.0,
		"trim_set": [0, 1, 6, 4], "shutters": 0.2, "shutter_set": [2, 4, 6],
		"chimney": 0.7, "overhang_m": 0.45, "grammar": GRAMMAR_VICTORIAN, "lit": 0.6,
		"two_storey": true,
	},
	"farmhouse": {
		"label": "Farmhouse",
		"blurb": "White board-and-batten, metal roofs, steep gables, simple paned windows.",
		"wall_modes": [[6, 6], [0, 4]],
		"upper_modes": [[-1, 1]],
		"palette": [[0.94, 0.94, 0.92], [0.90, 0.89, 0.85], [0.62, 0.64, 0.64],
			[0.55, 0.24, 0.20], [0.30, 0.31, 0.32]],
		"roof_palette": [[0.20, 0.21, 0.22]],
		"roof_mix": [["gabled", 1]],
		"roof_mats": [["metal", 7], ["shingle", 3]],
		"pitch_deg": 35.0, "pitch_jitter": 4.0,
		"trim_set": [0, 2], "shutters": 0.15, "shutter_set": [2],
		"chimney": 0.4, "overhang_m": 0.5, "grammar": GRAMMAR_FARMHOUSE, "lit": 0.55,
	},
	"modern": {
		"label": "Modern",
		"blurb": "Dark board-and-batten and white render, flat and mono-pitch roofs, big glass.",
		"wall_modes": [[6, 4], [4, 4], [2, 2]],
		"upper_modes": [[-1, 6], [6, 4]],
		"palette": [[0.20, 0.21, 0.22], [0.92, 0.92, 0.90], [0.56, 0.44, 0.32],
			[0.42, 0.44, 0.44]],
		"roof_palette": [[0.24, 0.25, 0.26]],
		"roof_mix": [["flat", 6], ["skillion", 4]],
		"roof_mats": [["metal", 1]],
		"pitch_deg": 8.0, "pitch_jitter": 2.0,
		"trim_set": [2, 7], "shutters": 0.0, "shutter_set": [],
		"chimney": 0.0, "overhang_m": 0.5, "grammar": GRAMMAR_MODERN, "lit": 0.65,
	},
	"industrial": {
		"label": "Industrial",
		"blurb": "Corrugated steel, block and brick, low roofs, high strip windows.",
		"wall_modes": [[2, 6], [4, 2], [5, 2]],
		"upper_modes": [[-1, 1]],
		"palette": [[0.62, 0.64, 0.66], [0.50, 0.54, 0.56], [0.70, 0.68, 0.62],
			[0.44, 0.48, 0.46]],
		"roof_palette": [[0.48, 0.50, 0.52], [0.40, 0.42, 0.44]],
		"roof_mix": [["skillion", 6], ["flat", 4]],
		"roof_mats": [["metal", 1]],
		"pitch_deg": 6.0, "pitch_jitter": 2.0,
		"trim_set": [2], "shutters": 0.0, "shutter_set": [],
		"chimney": 0.0, "overhang_m": 0.2, "grammar": GRAMMAR_INDUSTRIAL, "lit": 0.35,
	},
	"trailer": {
		"label": "Trailer park",
		"blurb": "Mobile homes and plywood shacks, faded paint, low roofs.",
		"wall_modes": [[1, 6], [3, 3], [2, 1]],
		"upper_modes": [[-1, 1]],
		"palette": [[0.88, 0.88, 0.84], [0.80, 0.84, 0.86], [0.86, 0.82, 0.70],
			[0.74, 0.76, 0.70], [0.82, 0.74, 0.70]],
		"roof_palette": [[0.60, 0.60, 0.58], [0.48, 0.48, 0.46]],
		"roof_mix": [["gabled", 1]],
		"roof_mats": [["metal", 6], ["shingle", 4]],
		"pitch_deg": 10.0, "pitch_jitter": 2.0,
		"trim_set": [0, 0, 2], "shutters": 0.1, "shutter_set": [2, 5],
		"chimney": 0.0, "overhang_m": 0.15, "grammar": GRAMMAR_TRAILER, "lit": 0.5,
	},
}

const ORDER := ["auto", "craftsman", "ranch", "colonial", "victorian", "cottage",
	"farmhouse", "modern", "mission", "adobe", "industrial", "trailer"]


static func ids() -> Array:
	return ORDER.duplicate()


static func has(id: String) -> bool:
	return PACKS.has(id)


static func get_pack(id: String) -> Dictionary:
	return PACKS.get(id, PACKS[DEFAULT_ID])


static func label(id: String) -> String:
	return str(get_pack(id).get("label", id))


static func _col(v: Variant) -> Color:
	var a: Array = v
	return Color(float(a[0]), float(a[1]), float(a[2]))


## Weighted pick from [[value, weight], ...]; `fallback` when the list is empty.
static func weighted(list: Array, h: int, fallback: Variant) -> Variant:
	if list.is_empty():
		return fallback
	var total := 0
	for m in list:
		total += int(m[1])
	var r := absi(h) % maxi(total, 1)
	for m in list:
		r -= int(m[1])
		if r < 0:
			return m[0]
	return list[0][0]


## Weighted wall mode for a house with no material tag; -1 = use the builder's
## own size/type rule ("auto").
static func pick_wall_mode(pack: Dictionary, h: int) -> int:
	return int(weighted(pack.get("wall_modes", []), h, -1))


## The material above the first storey (or in the gables); -1 = none.
static func pick_upper_mode(pack: Dictionary, h: int, lower: int) -> int:
	var m := int(weighted(pack.get("upper_modes", []), h, -1))
	return -1 if m == lower else m


## Wall colour for a house with no colour tag; returns `fallback` for auto.
static func pick_wall_color(pack: Dictionary, h: int, fallback: Color) -> Color:
	var pal: Array = pack.get("palette", [])
	if pal.is_empty():
		return fallback
	var c := _col(pal[absi(h / 3) % pal.size()])
	var j := 0.93 + 0.14 * float(absi(h) % 89) / 89.0
	return Color(c.r * j, c.g * j, c.b * j)


## Roof colour for its material; returns `fallback` (the builder's grey
## shingle) when the pack has no palette for it.
static func pick_roof_color(pack: Dictionary, h: int, fallback: Color, mat: String = "shingle") -> Color:
	var pal: Array = pack.get("roof_palette", [])
	if mat == "tile":
		pal = TILE_PALETTE
	elif mat == "metal" and not pack.has("metal_palette"):
		pal = METAL_PALETTE if pal.is_empty() or pack.get("roof_mats", []).size() > 1 else pal
	if pal.is_empty():
		return fallback
	var c := _col(pal[absi(h / 11) % pal.size()])
	var j := 0.94 + 0.12 * float(absi(h / 5) % 83) / 83.0
	return Color(c.r * j, c.g * j, c.b * j)


static func pick_roof_shape(pack: Dictionary, h: int) -> String:
	return str(weighted(pack.get("roof_mix", []), h, ""))


static func pick_roof_mat(pack: Dictionary, h: int) -> String:
	return str(weighted(pack.get("roof_mats", []), h, "shingle"))


static func pick_pitch(pack: Dictionary, h: int) -> float:
	var base := float(pack.get("pitch_deg", 28.0))
	var jit := float(pack.get("pitch_jitter", 0.0))
	return base + jit * (float(absi(h) % 201) / 100.0 - 1.0)


static func pick_trim(pack: Dictionary, h: int) -> int:
	var set_a: Array = pack.get("trim_set", [0])
	if set_a.is_empty():
		return 0
	return int(set_a[absi(h / 7) % set_a.size()])


## Shutter colour index, or -1 for no shutters.
static func pick_shutters(pack: Dictionary, h: int) -> int:
	var set_a: Array = pack.get("shutter_set", [])
	if set_a.is_empty():
		return -1
	if float(absi(h / 13) % 1000) / 1000.0 >= float(pack.get("shutters", 0.0)):
		return -1
	return int(set_a[absi(h / 17) % set_a.size()])


static func has_chimney(pack: Dictionary, h: int) -> bool:
	return float(absi(h / 19) % 1000) / 1000.0 < float(pack.get("chimney", 0.0))


## Window grammar by building type: apartments, offices and shops get the
## block grammar whatever the pack; warehouses the industrial strip.
static func grammar_for(pack: Dictionary, btype: String, h: int = 0) -> int:
	if btype in ["apartments", "office", "hotel", "commercial", "retail",
			"school", "hospital", "university", "college", "civic", "government",
			"public", "dormitory"]:
		return GRAMMAR_BLOCK
	if btype in ["industrial", "warehouse", "hangar", "service"]:
		return GRAMMAR_INDUSTRIAL
	if btype in ["garage", "garages", "shed", "roof", "parking", "carport"]:
		return GRAMMAR_NONE
	return int(weighted(pack.get("grammar_mix", []), h, int(pack.get("grammar", GRAMMAR_CRAFTSMAN))))
