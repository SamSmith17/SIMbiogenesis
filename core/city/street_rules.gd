class_name StreetRules
extends RefCounted

## How a mapped street is graded and drawn (F-058 phase 3a), pure. Numbers marked
## "estimate" are ours; the lane widths have sources in the plan (section 4).

## Moves when a rule here changes the streets' widths, heights or edges. Part of
## the roads' name (CityRuntime.roads_rev) and of the street tile cache key.
const VERSION := 1

## Half the paved width when a way has no `width` or `lanes` tag (m). Residential,
## unclassified, service and track keep the widths the game has always used.
const HALF := {"motorway": 5.8, "motorway_link": 3.5, "trunk_link": 3.5, "primary_link": 3.5,
	"secondary_link": 3.5, "tertiary_link": 3.5, "trunk": 4.5, "primary": 4.5, "secondary": 4.0,
	"tertiary": 4.0, "residential": 4.0, "unclassified": 4.5, "living_street": 3.5, "service": 3.0,
	"track": 2.5}
## A lane's width by class (m): 12 ft on a freeway (TxDOT), estimates elsewhere.
const LANE_MOTORWAY := 3.66
const LANE_ARTERIAL := 3.5
const LANE_LOCAL := 3.2

## Steepest grade a street is graded to, by class; anything else 12 % (estimate).
const GRADE := {"motorway": 0.06, "trunk": 0.08, "primary": 0.08, "secondary": 0.08, "tertiary": 0.08}
const GRADE_LOCAL := 0.12
## How far along a street its height is smoothed (m, estimate).
const WINDOW := {"motorway": 80.0, "motorway_link": 50.0, "trunk": 60.0, "primary": 50.0,
	"secondary": 40.0, "tertiary": 32.0}
const WINDOW_LOCAL := 24.0
## Steepest tilt across a street (estimate).
const MAX_TILT := 0.03

## Kerb height and sidewalk width (m, estimate).
const KERB_H := 0.15
const SIDEWALK_M := 1.5
## Building cover in a 100 m cell above which an untagged town street has kerbs.
const COVER_FOR_KERB := 0.12
const COVER_CELL_M := 100.0
const DIRT := ["dirt", "earth", "sand", "gravel", "ground", "unpaved", "compacted", "fine_gravel",
	"grass", "mud", "pebblestone", "rock"]
const TOWN := ["residential", "living_street", "unclassified", "tertiary", "secondary", "primary",
	"trunk", "tertiary_link", "secondary_link", "primary_link"]


## Half the paved width (m): a sane `width` tag, else lanes x lane width + shoulders,
## else the class's.
static func half_width(tags: Dictionary, cls: String) -> float:
	if tags.has("width"):
		var v := str(tags["width"]).to_lower().trim_suffix("m").strip_edges().to_float()
		if v >= 2.0 and v <= 40.0:
			return v * 0.5
	if tags.has("lanes"):
		var l := str(tags["lanes"]).to_int()
		if l >= 1 and l <= 10:
			var lw := LANE_MOTORWAY if cls.begins_with("motorway") else (LANE_ARTERIAL if cls in ["trunk", "primary"] else LANE_LOCAL)
			return float(l) * lw * 0.5 + (2.1 if cls == "motorway" else 0.6)
	return float(HALF.get(cls, 4.0))


## The steepest grade a street keeps to. A ramp follows its design speed
## (TxDOT: 7 % at 25 to 30 mph, 6 % at 35 to 40, 5 % from 45).
static func grade_limit(cls: String, tags: Dictionary = {}) -> float:
	if cls.ends_with("_link"):
		var mph := RoadRules.parse_maxspeed(str(tags.get("maxspeed", ""))) / 1.609344 if tags.has("maxspeed") else 40.0
		if is_nan(mph):
			mph = 40.0
		return 0.07 if mph <= 30.0 else (0.06 if mph <= 40.0 else 0.05)
	return float(GRADE.get(cls, GRADE_LOCAL))


static func window_m(cls: String) -> float:
	return float(WINDOW.get(cls, WINDOW_LOCAL))


## What lines a street's edges: {kerb_l, kerb_r, dirt}. Left and right are as seen
## going along the way. `cover` = building cover where it is (0..1).
static func edge(tags: Dictionary, cls: String, cover: float) -> Dictionary:
	var out := {"kerb_l": false, "kerb_r": false, "dirt": false}
	var surface := str(tags.get("surface", "")).to_lower()
	if cls == "track" or DIRT.has(surface):
		out["dirt"] = true
		return out
	var sw := str(tags.get("sidewalk", tags.get("sidewalk:both", ""))).to_lower()
	var l := str(tags.get("sidewalk:left", "")).to_lower()
	var r := str(tags.get("sidewalk:right", "")).to_lower()
	if sw in ["both", "yes"]:
		out["kerb_l"] = true
		out["kerb_r"] = true
	elif sw == "left":
		out["kerb_l"] = true
	elif sw == "right":
		out["kerb_r"] = true
	if l == "yes":
		out["kerb_l"] = true
	if r == "yes":
		out["kerb_r"] = true
	if out["kerb_l"] or out["kerb_r"]:
		return out
	if sw in ["no", "none", "separate"] or l in ["no", "separate"] or r in ["no", "separate"]:
		return out
	if tags.has("kerb") and str(tags["kerb"]).to_lower() not in ["no", "none", "flush"]:
		out["kerb_l"] = true
		out["kerb_r"] = true
		return out
	if TOWN.has(cls) and cover > COVER_FOR_KERB and not cls.begins_with("motorway"):
		out["kerb_l"] = true
		out["kerb_r"] = true
	return out


## A way the streets draw: anything a car may use (private ones too: a driveway is
## a street), never a tunnel.
static func drawn(tags: Dictionary) -> bool:
	var t := tags.duplicate()
	for k in ["access", "motor_vehicle", "vehicle", "motorcar"]:
		t.erase(k)
	return RoadRules.allowed(t, "car") and not RoadRules.is_tunnel(tags)


## Building cover per 100 m cell: {Vector2i: share 0..1} from footprints [{points}].
static func cover_grid(buildings: Array) -> Dictionary:
	var area := {}
	for b: Variant in buildings:
		if not (b is Dictionary):
			continue
		var pts: Variant = (b as Dictionary).get("points")
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		var poly: PackedVector2Array = pts
		var a := 0.0
		var c := Vector2.ZERO
		for i in poly.size():
			var p := poly[i]
			var q := poly[(i + 1) % poly.size()]
			a += p.cross(q)
			c += p
		c /= float(poly.size())
		var k := Vector2i(floori(c.x / COVER_CELL_M), floori(c.y / COVER_CELL_M))
		area[k] = float(area.get(k, 0.0)) + absf(a) * 0.5
	var out := {}
	for k: Vector2i in area:
		out[k] = minf(float(area[k]) / (COVER_CELL_M * COVER_CELL_M), 1.0)
	return out


static func cover_at(grid: Dictionary, p: Vector2) -> float:
	return float(grid.get(Vector2i(floori(p.x / COVER_CELL_M), floori(p.y / COVER_CELL_M)), 0.0))
