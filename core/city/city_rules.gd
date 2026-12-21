class_name CityRules
extends RefCounted

## The rules of the city work (F-058), pure. Phase 1: how mapped ramps join the
## roads the rest of the game reads. Numbers marked "estimate" are ours.

## Moves when a rule here changes what the roads come out as.
const VERSION := 1
## A US freeway lane is 12 ft; the shoulders of a ramp are an estimate.
const RAMP_LANE_M := 3.66
const RAMP_SHOULDERS_M := 3.0


## A road's stable name: its OSM id when it is known, else made from its ends,
## its vertex count and its class (the v6 cache keeps no ids).
static func road_id(road: Dictionary) -> String:
	if int(road.get("id", 0)) != 0:
		return "w%d" % int(road["id"])
	return "g%08x" % shape_key(road).hash()


## A road by its shape alone: both ends to 10 cm, its vertex count, its class.
static func shape_key(road: Dictionary) -> Array:
	var pts: PackedVector2Array = road.get("points", PackedVector2Array())
	if pts.is_empty():
		return []
	return [Vector2i((pts[0] * 10.0).round()), Vector2i((pts[pts.size() - 1] * 10.0).round()),
		pts.size(), str(road.get("highway_type", ""))]


## Half the paved width of a ramp: its own `width`, else its lanes.
static func ramp_half_width(tags: Dictionary) -> float:
	if tags.has("width"):
		return TerrainRoadFlatten.highway_half_width(tags)
	return (clampf(float(str(tags.get("lanes", "1")).to_int()), 1.0, 6.0) * RAMP_LANE_M + RAMP_SHOULDERS_M) * 0.5


## The ramps as road records, the shape BuildingService gives a road, plus `id`.
static func ramp_roads(links: Array) -> Array:
	var out: Array = []
	for l: Variant in links:
		if not (l is Dictionary):
			continue
		var tags: Dictionary = l.get("tags", {})
		out.append({"points": l.get("points", PackedVector2Array()), "half_width_m": ramp_half_width(tags),
			"highway_type": str(tags.get("highway", "")), "tags": tags, "id": int(l.get("id", 0)), "ramp": true})
	return out


## `raw` (BuildingService's payload) with the ramps after its roads. With nothing
## to add it IS `raw`. A ramp the payload already has (by id or shape) is left out.
static func with_ramps(raw: Dictionary, ramps: Array) -> Dictionary:
	if ramps.is_empty() or raw.is_empty():
		return raw
	var roads: Array = raw.get("roads", [])
	var have := {}
	for r: Variant in roads:
		if r is Dictionary and str((r as Dictionary).get("highway_type", "")).ends_with("_link"):
			have[road_id(r)] = true
			have[shape_key(r)] = true
	var add: Array = []
	for r: Dictionary in ramps:
		var id := road_id(r)
		if have.has(id) or have.has(shape_key(r)):
			continue
		have[id] = true
		add.append(r)
	if add.is_empty():
		return raw
	var out := raw.duplicate(false)
	out["roads"] = roads + add
	return out


## The roads the old road flattening may level: never the ramps, which often stand
## above the ground, and which must not make a world's ground differ with them on.
static func without_ramps(roads: Array) -> Array:
	return roads.filter(func(r: Variant) -> bool: return not (r is Dictionary and bool((r as Dictionary).get("ramp", false))))


## A short name for a set of ramps: moves with any shape, width, tag or rule.
static func ramps_rev(ramps: Array) -> String:
	if ramps.is_empty():
		return ""
	var h: Array = [VERSION, CityOsmParse.VERSIONS[CityOsmParse.STREETS]]
	for r: Dictionary in ramps:
		h.append([r["id"], r["points"], snappedf(float(r["half_width_m"]), 0.01), r["tags"]])
	return "%08x" % h.hash()
