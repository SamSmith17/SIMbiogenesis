class_name InsectBin
extends RefCounted

## F-054 slice 11: the insect bin. ONE processor bin, three recipes. It turns a
## waste or dry-feed stream into food at a LOSS, and the insects' droppings
## (frass) leave as the existing kind `compost`. It is not a plant node, there are
## no animals to keep and no resource kind for air or frass.
##
## Pure: no Node, no autoload, no randomness (two calls with the same numbers
## match). Mass ratios and cycle times are ESTIMATES, except where a source is
## named below. Water and CO2 the larvae breathe out and the moisture that leaves
## the substrate are NOT stored: `loss_kg` reports them, nothing keeps them.
##
## Sources for the ratio table (all rows est):
##   bsfl      Dortmans, Diener, Verstappen and Zurbrügg 2017 (FAO, "Black Soldier
##             Fly Biowaste Processing"): fresh larvae often 10-20 % of the wet
##             waste fed, so 0.15 sits inside the band; residue (frass) 0.25 is
##             an est inside the same handbook's wide residue range.
##   mealworm  est. Dry plant feed (kind biomass), not food waste.
##   cricket   est. Lundy and Parrella 2015: crickets do poorly on low-quality
##             waste, so this recipe stays on dry feed (kind biomass) and refuses
##             food_waste.
##
## Inlet energy: biomass uses its composition row's lhv_mj_kg (MJ x 1000 / 4.184);
## food_waste has no lhv, so it is the Atwater sum over its mix (carbohydrate 4,
## protein 4, lipid 9, fibre 2 kcal per gram). The food OUT carries
## OUT_KCAL_PER_KG (est, dried-insect order of magnitude), stamped on its lot. The
## generic `food` composition row (food_mj_kg 6.97) is NOT changed by this.

const RECIPE_BSFL := "bsfl"
const RECIPE_MEALWORM := "mealworm"
const RECIPE_CRICKET := "cricket"
const DEFAULT_RECIPE := RECIPE_BSFL

const KIND_FOOD := "food"
const KIND_COMPOST := "compost"
const KIND_FOOD_WASTE := "food_waste"
const KIND_BIOMASS := "biomass"

## Kcal per kg of the insect food out (est, dried-insect order of magnitude).
const OUT_KCAL_PER_KG := 4000.0
const KCAL_PER_MJ := 1000.0 / 4.184
const EPS := 1.0e-9

## Per recipe: inlet kind, food and compost kg per kg of inlet, days a batch
## takes (a cycle label; the engine converts as the inlet arrives), and
## person-hours per TONNE of inlet. The remainder (1 - food - compost) is water
## and CO2 and is not stored.
const _RECIPES := {
	RECIPE_BSFL: {"inlet": KIND_FOOD_WASTE, "food": 0.15, "compost": 0.25,
		"cycle_days": 14.0, "hours_per_tonne": 2.0},
	RECIPE_MEALWORM: {"inlet": KIND_BIOMASS, "food": 0.25, "compost": 0.40,
		"cycle_days": 60.0, "hours_per_tonne": 8.0},
	RECIPE_CRICKET: {"inlet": KIND_BIOMASS, "food": 0.20, "compost": 0.30,
		"cycle_days": 45.0, "hours_per_tonne": 10.0},
}

## Atwater general factors, kcal per gram of the fraction.
const _ATWATER := {"carbohydrate": 4.0, "protein": 4.0, "lipid": 9.0, "fibre": 2.0}


static func recipes() -> Array:
	return [RECIPE_BSFL, RECIPE_MEALWORM, RECIPE_CRICKET]


## The recipe a node asks for (`specs.recipe`): missing or empty is bsfl. An
## unknown name returns "" and every other call refuses it.
static func recipe_of(specs: Dictionary) -> String:
	var r := str(specs.get("recipe", "")).strip_edges().to_lower()
	if r.is_empty():
		return DEFAULT_RECIPE
	return r if _RECIPES.has(r) else ""


static func inlet_kind(recipe: String) -> String:
	return str((_RECIPES.get(recipe, {}) as Dictionary).get("inlet", ""))


static func cycle_days(recipe: String) -> float:
	return float((_RECIPES.get(recipe, {}) as Dictionary).get("cycle_days", 0.0))


## Does this recipe take a tank of `kind`?
static func accepts(recipe: String, kind: String) -> bool:
	if not _RECIPES.has(recipe):
		return false
	return inlet_kind(recipe) == ResourceKinds.normalize_kind(kind.strip_edges())


## Person-hours to tend `inlet_kg` of inlet (est). 0 for an unknown recipe.
static func hours_for(recipe: String, inlet_kg: float) -> float:
	if not _RECIPES.has(recipe):
		return 0.0
	return float((_RECIPES[recipe] as Dictionary)["hours_per_tonne"]) * maxf(inlet_kg, 0.0) / 1000.0


## Kcal in one kg of the inlet kind: biomass from its lhv_mj_kg, food_waste by
## Atwater over its mix, anything else 0.
static func inlet_kcal_per_kg(kind: String) -> float:
	var row: Dictionary = CompositionData.KINDS.get(kind, {})
	if row.is_empty():
		return 0.0
	if row.has("lhv_mj_kg"):
		return float(row["lhv_mj_kg"]) * KCAL_PER_MJ
	var mix: Dictionary = row.get("mix", {})
	var kcal := 0.0
	for comp in _ATWATER:
		kcal += float(mix.get(comp, 0.0)) * 1000.0 * float(_ATWATER[comp])
	return kcal * float(row.get("kg_per_unit", 1.0))


## What a step of `inlet_kg` would convert, capped by the outlets' room.
##
## The WHOLE conversion scales down together: a full food outlet stops the bin
## (food_kg 0, compost_kg 0, consumed_kg 0) and a compost outlet that fits half
## the compost gives half the food too. Returns {ok, food_kg, compost_kg,
## loss_kg, consumed_kg, kcal_per_kg, fill}:
##   consumed_kg  the inlet actually used (<= inlet_kg)
##   loss_kg      consumed - food - compost: water and CO2, NOT stored
##   kcal_per_kg  OUT_KCAL_PER_KG (stamp it on the food lot), 0 when nothing ran
##   fill         the outlet-limited batch against what was offered:
##                consumed_kg / inlet_kg, 1 when the whole offer was taken, less
##                when capped, 0 when nothing was offered or nothing ran. (The
##                working-substrate level a node shows is `fill_of`.)
## An unknown recipe, no inlet, or no room returns ok false with zeros.
static func step(recipe: String, inlet_kg: float, food_room_kg: float,
		compost_room_kg: float) -> Dictionary:
	var out := {"ok": false, "food_kg": 0.0, "compost_kg": 0.0, "loss_kg": 0.0,
		"consumed_kg": 0.0, "kcal_per_kg": 0.0, "fill": 0.0}
	if not _RECIPES.has(recipe) or inlet_kg <= EPS:
		return out
	var r: Dictionary = _RECIPES[recipe]
	var f := float(r["food"])
	var c := float(r["compost"])
	var scale := 1.0
	scale = minf(scale, maxf(food_room_kg, 0.0) / (inlet_kg * f))
	scale = minf(scale, maxf(compost_room_kg, 0.0) / (inlet_kg * c))
	scale = clampf(scale, 0.0, 1.0)
	if scale <= EPS:
		return out
	var consumed := inlet_kg * scale
	out["ok"] = true
	out["consumed_kg"] = consumed
	out["food_kg"] = consumed * f
	out["compost_kg"] = consumed * c
	out["loss_kg"] = consumed - consumed * f - consumed * c
	out["kcal_per_kg"] = OUT_KCAL_PER_KG
	out["fill"] = clampf(consumed / inlet_kg, 0.0, 1.0)
	return out


## The working-substrate level of a bin, 0..1: what the inlet tank holds over its
## capacity. The node's `insect_fill` and the shader's `fill`.
static func fill_of(held_kg: float, capacity_kg: float) -> float:
	if capacity_kg <= EPS:
		return 0.0
	return clampf(held_kg / capacity_kg, 0.0, 1.0)


## A plain box bin, 1.0 x 0.6 x 0.6 m, base on y = 0. UV.y runs 0 at the base to 1
## at the rim on every face, which is what insect_bin.gdshader raises `fill` against.
static func mesh() -> ArrayMesh:
	var hx := 0.5
	var hz := 0.3
	var h := 0.6
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	var faces := [
		[Vector3(0, 0, 1), Vector3(-hx, 0, hz), Vector3(hx, 0, hz), Vector3(hx, h, hz), Vector3(-hx, h, hz)],
		[Vector3(0, 0, -1), Vector3(hx, 0, -hz), Vector3(-hx, 0, -hz), Vector3(-hx, h, -hz), Vector3(hx, h, -hz)],
		[Vector3(1, 0, 0), Vector3(hx, 0, hz), Vector3(hx, 0, -hz), Vector3(hx, h, -hz), Vector3(hx, h, hz)],
		[Vector3(-1, 0, 0), Vector3(-hx, 0, -hz), Vector3(-hx, 0, hz), Vector3(-hx, h, hz), Vector3(-hx, h, -hz)],
		[Vector3(0, 1, 0), Vector3(-hx, h, hz), Vector3(hx, h, hz), Vector3(hx, h, -hz), Vector3(-hx, h, -hz)],
		[Vector3(0, -1, 0), Vector3(-hx, 0, -hz), Vector3(hx, 0, -hz), Vector3(hx, 0, hz), Vector3(-hx, 0, hz)],
	]
	for fc in faces:
		var base := v.size()
		for i in 4:
			v.append(fc[i + 1])
			n.append(fc[0])
		var up: bool = (fc[0] as Vector3).y != 0.0
		var y_lo := 1.0 if up and (fc[0] as Vector3).y > 0.0 else 0.0
		uv.append_array(PackedVector2Array([Vector2(0, y_lo), Vector2(1, y_lo),
			Vector2(1, 1.0 if not up else y_lo), Vector2(0, 1.0 if not up else y_lo)]))
		# Godot's front face is clockwise.
		idx.append_array(PackedInt32Array([base, base + 2, base + 1, base, base + 3, base + 2]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = n
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m
