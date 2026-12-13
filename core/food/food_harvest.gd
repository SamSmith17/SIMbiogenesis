class_name FoodHarvest
extends RefCounted

## F-054 phase 3: the pure half of the harvest chore. A crew picks what phase 1
## holds on the tree (`crop_held_kg`) and what phase 6 holds on a flat field
## (`fresh_held_kg`) and carries it to ONE Fresh Crop Store (FreshCrop). This
## phase does not dry, hull or thresh, and it never writes kind `food`.
##
## What lives here: the hours a pick takes, the labour a node asks for, the
## per-species kcal of the flat-field crops, the line a crew works down, and
## the reading of a posted chore's progress. What does not: the chore board
## (the ONE registration site is TerrainLoader._fresh_pick_progress, handed to
## the flow engine as a Callable) and the engine's credit (ResourceFlowEngine.
## _fresh_pick). Pure: no Node, no autoload, no randomness.

## Hours of hand picking per tonne picked. est: orchard fruit by hand runs
## ~25 to 60 person-hours per tonne depending on the crop and the trees; 40
## sits in the middle. No machine harvest in this phase.
const HOURS_PER_TONNE := 40.0
## The shortest chore a pick posts (h).
const MIN_HOURS := 0.1
## A hold under this is not worth a chore (kg).
const MIN_PICK_KG := 0.01

const LABOUR_FREE := "free"
const LABOUR_PEOPLE := "people"
## `mode_of` for any other labour (machines): the crop stays where it is.
const LABOUR_NONE := "none"

## Edible kcal per kg of the fresh flat-field crops. est: USDA FoodData Central
## typical edible values (cereals as the dry grain, roots and beans as eaten),
## rounded. A crop with no row has NO figure (kcal_per_kg returns 0 and the kg
## is still stored): reed, willow and fallow have no edible kcal. Tree kcal is
## NOT here: it is the catalog's (VegSpeciesRegistry.food).
const KCAL_PER_KG := {
	"maize": 3650.0, "wheat": 3390.0, "barley": 3540.0, "rye": 3380.0,
	"rice": 3650.0, "sorghum": 3290.0, "potato": 770.0, "sweet_potato": 860.0,
	"taro": 1120.0, "beans": 3470.0, "carrot": 410.0, "beet": 430.0,
	"cassava": 1600.0,
}


## Kcal per kg of a flat-field crop id, 0 when the table has no row.
static func kcal_per_kg(crop: String) -> float:
	return float(KCAL_PER_KG.get(crop, 0.0))


## Person-hours to pick `kg` by hand.
static func hours_for(kg: float) -> float:
	return maxf(HOURS_PER_TONNE * maxf(kg, 0.0) / 1000.0, MIN_HOURS)


## Who picks: `labour` on the node. A node with none asks for "free" (the
## field's default, and the sandbox). "free" credits at once, "people" posts a
## chore, anything else leaves the crop where it is.
static func mode_of(specs: Dictionary) -> String:
	var l := str(specs.get("labour", LABOUR_FREE)).strip_edges().to_lower()
	if l.is_empty() or l == LABOUR_FREE:
		return LABOUR_FREE
	if l == LABOUR_PEOPLE:
		return LABOUR_PEOPLE
	return LABOUR_NONE


## The key of a node's one chore on the board.
static func chore_key(node_id: String) -> String:
	return "fresh|%s" % node_id


## The chore's title, `what` already a display name.
static func chore_label(what: String) -> String:
	return I18n.f("Pick {what}", {"what": what})


## A chore's progress, 0..1: progress_h over its hours, 1 once it is done.
static func chore_progress(chore: Dictionary) -> float:
	if int(chore.get("done_day", -1)) >= 0:
		return 1.0
	var h := maxf(float(chore.get("chore_hours", 1.0)), 0.001)
	return clampf(float(chore.get("progress_h", 0.0)) / h, 0.0, 1.0)


## True when a posted chore was made for another hold than `base_kg` (a new
## hold after the last was picked): it is replaced, never stretched.
static func chore_is_stale(chore: Dictionary, base_kg: float) -> bool:
	return absf(float(chore.get("fresh_base", -1.0)) - base_kg) > 1.0e-6


## The line a crew is lined up along (NpcRowWork) for a polygon of world
## metres: its principal axis through the footprint, two points at 40 % of the
## length either side of the middle, and a half width of a third of the depth
## (1..20 m). {spine: Array of Vector2, half_w}; {} spine for under 3 points.
static func spine_for(poly: PackedVector2Array) -> Dictionary:
	if poly.size() < 3:
		return {"spine": [], "half_w": 0.0}
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= float(poly.size())
	var sxx := 0.0
	var syy := 0.0
	var sxy := 0.0
	for p in poly:
		var d := p - c
		sxx += d.x * d.x
		syy += d.y * d.y
		sxy += d.x * d.y
	var ang := 0.5 * atan2(2.0 * sxy, sxx - syy)
	var ax := Vector2(cos(ang), sin(ang))
	var pp := Vector2(-ax.y, ax.x)
	var u0 := INF
	var u1 := -INF
	var v0 := INF
	var v1 := -INF
	for p in poly:
		var d2 := p - c
		var u := d2.dot(ax)
		var v := d2.dot(pp)
		u0 = minf(u0, u)
		u1 = maxf(u1, u)
		v0 = minf(v0, v)
		v1 = maxf(v1, v)
	var mid := c + ax * (u0 + u1) * 0.5 + pp * (v0 + v1) * 0.5
	var half_len := (u1 - u0) * 0.4
	return {"spine": [mid - ax * half_len, mid + ax * half_len],
		"half_w": clampf((v1 - v0) / 3.0, 1.0, 20.0)}
