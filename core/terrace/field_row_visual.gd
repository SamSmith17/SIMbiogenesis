class_name FieldRowVisual
extends RefCounted

## Pure picture plan for flat-field crops (F-054 slices 9 and 7a).
## `layout` and `scatter` do not spawn nodes. `FieldRowRuntime` instances the
## MultiMeshes and the one far canopy sheet from this API.

const _ROOT := ["potato", "carrot", "sweet_potato", "taro", "beet", "cassava"]
const _STALK := ["maize", "sorghum", "reed", "rice", "beans"]
const _CEREAL := ["wheat", "barley", "rye"]
## Look-only blade heights in metres (not the TerraceField rows' heights).
const _CEREAL_H := {"wheat": 0.9, "barley": 0.8, "rye": 1.2}
## Growth at which a cereal starts to ripen.
const CEREAL_RIPEN_FROM := 0.78
## The cereal carpet's top as a share of the blade height: the ears of the
## clumps stand above it.
const CEREAL_SHEET_FRAC := 0.8


static func picture_of(crop: String) -> String:
	if _ROOT.has(crop):
		return "root"
	if _STALK.has(crop):
		return "stalk"
	if _CEREAL.has(crop):
		return "cereal"
	return "bare"


static func mesh_id(crop: String) -> String:
	if picture_of(crop) == "bare":
		return ""
	if picture_of(crop) == "cereal":
		return crop
	if crop == "maize":
		return "maize"
	var m := str(TerraceField.crop_info(crop).get("mesh", ""))
	return m if not m.is_empty() else ""


static func layout(area_m2: float, crop: String) -> Dictionary:
	var pic := picture_of(crop)
	if pic == "bare":
		return {"picture": "bare", "mesh": "", "spacing": 0.0, "count": 0, "canopy": false}
	var row := TerraceField.crop_info(crop)
	if pic == "cereal":
		# Clumps of tillers stand in a carpet sheet a little lower than the
		# ears (CEREAL_SHEET_FRAC): the sheet is always drawn, near and far,
		# and the clumps give the field its stalks and ears up close.
		var c_mid := mesh_id(crop)
		var c_spacing := maxf(GardenCrops.spacing(c_mid), sqrt(maxf(area_m2, 0.0) / float(TerraceRuntime.MAX_TUFTS)))
		return {
			"picture": "cereal", "mesh": c_mid, "spacing": c_spacing,
			"count": mini(int(floor(area_m2 / (c_spacing * c_spacing))), TerraceRuntime.MAX_TUFTS),
			"canopy": false,
			"surfaces": 1,
			"blade_h": float(_CEREAL_H.get(crop, 0.9)),
			"cycle": float(row["cycle_d"]),
			"young": row["young"],
			"ripe": row["ripe"],
			"food": float(row.get("food", 0.0)),
		}
	var mid := mesh_id(crop)
	var plant_spacing := GardenCrops.spacing(mid) if not mid.is_empty() else 0.5
	var spacing := maxf(plant_spacing, sqrt(maxf(area_m2, 0.0) / float(TerraceRuntime.MAX_TUFTS)))
	var count := 0
	if spacing > 0.0:
		count = mini(int(floor(area_m2 / (spacing * spacing))), TerraceRuntime.MAX_TUFTS)
	return {
		"picture": pic,
		"mesh": mid,
		"spacing": spacing,
		"count": count,
		"canopy": true,
		"height_m": float(row["height"]),
		"cycle": float(row["cycle_d"]),
		"young": row["young"],
		"ripe": row["ripe"],
		"food": float(row.get("food", 0.0)),
	}


## The canopy's `fixed_f`. `crop_pct` is FieldCrop's 0..100, or -1 when nothing
## is growing. -1 leaves the shader on its own clock.
static func fixed_f(crop_pct: float) -> float:
	if crop_pct < 0.0:
		return -1.0
	return clampf(crop_pct / 100.0, 0.0, 1.0)


## 0 wheat, 1 barley, 2 rye. Anything else is wheat's form and draws no cereal.
static func cereal_form(crop: String) -> int:
	if crop == "barley":
		return 1
	if crop == "rye":
		return 2
	return 0


## The cereal sheet's `growth` and `ripe` (0..1) from the farm stage and
## FieldCrop's crop_pct. Nothing stands outside grow / harvest; ripening starts
## at CEREAL_RIPEN_FROM and reaches 1 at full growth.
static func cereal_phase(stage: String, crop_pct: float) -> Dictionary:
	var growth := 0.0
	if stage == "grow":
		if crop_pct >= 0.0:
			growth = clampf(crop_pct / 100.0, 0.0, 1.0)
	elif stage == "harvest":
		growth = 1.0
	var ripe := 0.0
	if growth >= CEREAL_RIPEN_FROM:
		ripe = clampf((growth - CEREAL_RIPEN_FROM) / (1.0 - CEREAL_RIPEN_FROM), 0.0, 1.0)
	return {"growth": growth, "ripe": ripe}


## A stable seed from the area tag. No randf(), and no new save key.
static func seed_of(tag: String) -> int:
	var h := 2166136261
	for i in tag.length():
		h = int((h ^ tag.unicode_at(i)) * 16777619) & 0x7fffffff
	return h if h != 0 else 1


## Points inside `poly`, at most `plan.count`, on a grid of `plan.spacing`
## jittered by `seed`. The same seed returns the same points.
static func scatter(poly: PackedVector2Array, plan: Dictionary, seed: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	var spacing := float(plan.get("spacing", 0.0))
	var count := int(plan.get("count", 0))
	if spacing <= 0.0 or count <= 0 or poly.size() < 3:
		return out
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var x := lo.x
	while x <= hi.x + 0.001 and out.size() < count:
		var z := lo.y
		while z <= hi.y + 0.001 and out.size() < count:
			var q := Vector2(x, z) + Vector2(rng.randf_range(-0.35, 0.35), rng.randf_range(-0.35, 0.35)) * spacing
			if Geometry2D.is_point_in_polygon(q, poly):
				out.append(q)
			z += spacing
		x += spacing
	return out
