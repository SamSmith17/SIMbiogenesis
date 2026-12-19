class_name HouseLook
extends RefCounted

## The look half of a house's building_spec (F-057 slice 1): the keys the House
## designer's Look section edits, apart from the keys the plan owns. Pure and
## autoload-free: the selftest builds it under --script.
##
## A spec is three kinds of key:
##   look    - style, roof, walls, trim, foundation, basement, facade texture
##   massing - width_m, depth_m, wing, height_m (a plan overwrites these)
##   rest    - everything else (elements, footprint, plan, osm_tags, ...)
##
## Every key here already resolves in BuildingBuilder.resolve_building_params.

const LOOK_KEYS := [
	"street_style",
	"roof_shape", "roof_pitch_deg", "roof_color", "roof_material", "ridge_axis",
	"skillion_flip", "chimney", "chimney_material", "chimney_at", "chimney_w_m", "chimney_d_m",
	"chimney_h_m", "trim", "overhang_m",
	"wall_color", "wall_mode", "upper_wall_mode", "shutters",
	"light_windows", "corner_trim", "foundation", "foundation_color",
	"basement", "hillside",
	"wall_texture", "wall_tex_w_m", "wall_tex_h_m",
	"window_grammar", "base_y_offset_m",
]
const MASSING_KEYS := ["width_m", "depth_m", "wing", "height_m"]

## Targets (the designer's `target.kind`).
const KIND_PROP := "prop"
const KIND_OSM := "osm"
const KIND_NEW := "new"

const COMMON_ROWS := [
	"street_style",
	"roof_shape", "roof_pitch", "roof_eave", "roof_color", "roof_material",
	"ridge_across", "skillion_flip", "chimney", "chimney_material", "chimney_x", "chimney_z",
	"chimney_w", "trim",
	"wall_color", "wall_mode", "upper_wall_mode", "shutters",
	"facade_tex", "tile_w", "tile_h", "light_windows", "corner_trim",
	"foundation", "basement_depth", "basement_entry", "basement_edge",
	"hillside_side", "hillside_sink", "hillside_fit", "roof_solar",
]
const OSM_ROWS := ["street_style_all", "height", "raise", "npc_space", "npc_capacity", "swap_model", "swap_do"]
const SIZE_ROWS := ["width", "depth", "wing", "stories"]

## The styles' own words for the colour index that trim / shutters carry.
const TRIM_NAMES := ["White", "Cream", "Charcoal", "Dark brown", "Forest green", "Navy", "Barn red", "Natural wood"]

## Keys a style pick clears so the style shows through (sliders fine-tune after).
const STYLE_CLEARS := ["wall_mode", "wall_color", "roof_color", "roof_shape", "roof_pitch_deg",
	"overhang_m", "window_grammar"]


## {look, massing, rest} of a spec (each a copy).
static func split(spec: Dictionary) -> Dictionary:
	var look := {}
	var massing := {}
	var rest := {}
	for k: Variant in spec.keys():
		var key := str(k)
		var v: Variant = spec[k]
		if v is Dictionary or v is Array:
			v = v.duplicate(true)
		if LOOK_KEYS.has(key):
			look[key] = v
		elif MASSING_KEYS.has(key):
			massing[key] = v
		else:
			rest[key] = v
	return {"look": look, "massing": massing, "rest": rest}


## The spec with its look replaced by `look` (a look key it lacks is erased).
static func with_look(spec: Dictionary, look: Dictionary) -> Dictionary:
	var out := spec.duplicate(true)
	for key: String in LOOK_KEYS:
		out.erase(key)
	for k: Variant in look.keys():
		if LOOK_KEYS.has(str(k)):
			var v: Variant = look[k]
			out[str(k)] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	return out


## Which Look rows a target shows (ids, in order). `planned` = a plan exists.
static func rows_for(target_kind: String, planned: bool) -> Array:
	var rows: Array = COMMON_ROWS.duplicate()
	if target_kind == KIND_OSM:
		rows.append_array(OSM_ROWS)
	elif not planned:
		rows.append_array(SIZE_ROWS)
	return rows


## True when two specs have the same look.
static func equal_look(a: Dictionary, b: Dictionary) -> bool:
	var la: Dictionary = split(a)["look"]
	var lb: Dictionary = split(b)["look"]
	if la.size() != lb.size():
		return false
	for k: Variant in la.keys():
		if not lb.has(k) or not _same(la[k], lb[k]):
			return false
	return true


static func _same(a: Variant, b: Variant) -> bool:
	if a is Dictionary and b is Dictionary:
		var da: Dictionary = a
		var db: Dictionary = b
		if da.size() != db.size():
			return false
		for k: Variant in da.keys():
			if not db.has(k) or not _same(da[k], db[k]):
				return false
		return true
	if a is Array and b is Array:
		var xa: Array = a
		var xb: Array = b
		if xa.size() != xb.size():
			return false
		for i in xa.size():
			if not _same(xa[i], xb[i]):
				return false
		return true
	if (a is float or a is int) and (b is float or b is int):
		return is_equal_approx(float(a), float(b))
	return typeof(a) == typeof(b) and a == b


## What a street (OSM) house stores in the style layer: the spec the way
## BuildingFeatures.public_style gives it, never a plan or an outline.
static func osm_style(spec: Dictionary) -> Dictionary:
	var out := BuildingFeatures.public_style(spec)
	out.erase("plan")
	out.erase("footprint")
	return out


## Picks a street style for a house: the keys the style sets are cleared so it
## shows; a designed house (no OSM roof to defer to) takes the style's roof.
## Returns a new spec.
static func pick_style(spec: Dictionary, id: String, designed: bool) -> Dictionary:
	var out := spec.duplicate(true)
	for key: String in STYLE_CLEARS:
		out.erase(key)
	out["street_style"] = id
	var pack := BuildingStylePacks.get_pack(id)
	var shape := str(pack.get("roof_shape", ""))
	if shape != "" and designed:
		out["roof_shape"] = shape
		if shape != "flat":
			out["roof_pitch_deg"] = float(pack.get("pitch_deg", 28.0))
	if designed:
		out["overhang_m"] = float(pack.get("overhang_m", 0.0)) if shape != "flat" else 0.0
	return out


## Writes one Look row's value: `value` null erases the key.
static func set_key(spec: Dictionary, key: String, value: Variant) -> void:
	if value == null:
		spec.erase(key)
	else:
		spec[key] = value
