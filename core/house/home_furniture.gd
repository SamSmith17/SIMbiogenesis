class_name HomeFurniture
extends RefCounted

## Ordinary house furniture and bathroom fixtures (beds, sofas, toilets, a
## shower, desks…), drawn by HomeFurnitureBuilder at any size inside its
## row's range. Pure data: the House designer's Furnish palette lists these
## beside the flat-pack furniture, and a placed piece's record carries
## `furniture_spec` = {kind, size [w, d, h] metres, color [r, g, b] (optional)}.
##
## Frame (as every House designer module): origin on the floor under the
## middle, front toward +Z, back (against a wall) toward -Z; w along X, d along
## Z, h up. Sizes are ordinary catalogue sizes (a queen bed 1.52 x 2.03 m);
## the ranges are what a sensible piece of that kind spans, estimates.
##
## `hang` (metres) is the underside of a piece that hangs on the wall: its frame stays on
## the floor under it like every other piece's, and its height is where its top is.
##
## `spots` says how people use it: "lie" (a bed: one sleeper per 0.75 m of
## width), "sit" (a seat per 0.6 m), "toilet", "shower". The builder turns that
## into the model's `seat_spots` meta; a bathroom or bedroom in the house hands
## those spots to its spaces (NpcPopulationBridge).

const MODEL_ID := "home_furniture"
const KEY := "furniture_spec"

const GROUPS: Array = [
	["bath", "Bathroom"], ["bed", "Bedroom"], ["living", "Living room"],
	["office", "Office and storage"], ["kitchen", "Kitchen and dining"],
]

const WOOD := [0.55, 0.40, 0.27]
const WHITE := [0.93, 0.93, 0.91]
const FABRIC := [0.42, 0.47, 0.53]
const CABINET := [0.45, 0.32, 0.18]   ## a room's own counters (SpaceRoomBuilder.WOOD)

const ROWS: Array[Dictionary] = [
	# --- bathroom ---
	{"id": "toilet", "label": "Toilet", "group": "bath", "look": "toilet", "icon": "box",
		"size": [0.38, 0.70, 0.78], "min": [0.34, 0.60, 0.70], "max": [0.50, 0.85, 0.85],
		"color": WHITE, "spots": "toilet",
		"tip": "A flush toilet. In a bathroom, people use it."},
	{"id": "shower", "label": "Shower", "group": "bath", "look": "shower", "icon": "waves",
		"size": [0.90, 0.90, 2.00], "min": [0.75, 0.75, 1.90], "max": [1.80, 1.60, 2.40],
		"color": WHITE, "spots": "shower",
		"tip": "A shower stall with a glass front. In a bathroom, people shower in it."},
	{"id": "bathtub", "label": "Bathtub", "group": "bath", "look": "tub", "icon": "waves",
		"size": [0.76, 1.60, 0.55], "min": [0.65, 1.20, 0.45], "max": [1.00, 2.00, 0.65],
		"color": WHITE,
		"tip": "A bathtub. Turn it to stand along a wall."},
	{"id": "vanity", "label": "Vanity sink", "group": "bath", "look": "vanity", "icon": "box",
		"size": [0.80, 0.50, 0.85], "min": [0.45, 0.38, 0.75], "max": [2.40, 0.65, 0.95],
		"color": WOOD,
		"tip": "A sink on a cabinet with a mirror over it. Widen it for a double vanity."},
	{"id": "pedestal_sink", "label": "Pedestal sink", "group": "bath", "look": "pedestal", "icon": "box",
		"size": [0.55, 0.45, 0.85], "min": [0.40, 0.35, 0.75], "max": [0.75, 0.55, 0.95],
		"color": WHITE,
		"tip": "A wash basin on a pedestal."},
	# --- bedroom ---
	{"id": "bed", "label": "Bed", "group": "bed", "look": "bed", "icon": "box",
		"size": [1.52, 2.03, 0.55], "min": [0.90, 1.80, 0.35], "max": [2.10, 2.30, 0.75],
		"color": [0.36, 0.45, 0.58], "spots": "lie",
		"presets": [["Twin", [0.97, 1.91]], ["Full", [1.37, 1.91]], ["Queen", [1.52, 2.03]],
			["King", [1.93, 2.03]]],
		"tip": "A bed. Pick twin, full, queen or king, or pull its sides. People sleep in it."},
	{"id": "bunk_bed", "label": "Bunk bed", "group": "bed", "look": "bunk", "icon": "box",
		"size": [0.97, 1.95, 1.60], "min": [0.90, 1.85, 1.40], "max": [1.45, 2.10, 1.85],
		"color": WOOD, "spots": "lie",
		"tip": "Two beds, one over the other. Two people sleep in it."},
	{"id": "nightstand", "label": "Nightstand", "group": "bed", "look": "drawers", "icon": "box",
		"size": [0.45, 0.40, 0.55], "min": [0.30, 0.30, 0.40], "max": [0.70, 0.55, 0.75],
		"color": WOOD, "tip": "A bedside table with a drawer."},
	{"id": "dresser", "label": "Dresser", "group": "bed", "look": "drawers", "icon": "box",
		"size": [1.20, 0.50, 0.85], "min": [0.60, 0.40, 0.70], "max": [2.00, 0.60, 1.30],
		"color": WOOD, "tip": "A chest of drawers."},
	{"id": "wardrobe", "label": "Wardrobe", "group": "bed", "look": "wardrobe", "icon": "box",
		"size": [1.00, 0.60, 2.00], "min": [0.50, 0.45, 1.60], "max": [2.40, 0.70, 2.40],
		"color": WOOD, "tip": "A tall cupboard for clothes."},
	# --- living room ---
	{"id": "sofa", "label": "Sofa", "group": "living", "look": "sofa", "icon": "box",
		"size": [2.00, 0.90, 0.85], "min": [1.20, 0.75, 0.70], "max": [3.40, 1.10, 1.00],
		"color": FABRIC, "spots": "sit",
		"tip": "An upholstered sofa. Widen it for more seats."},
	{"id": "armchair", "label": "Armchair", "group": "living", "look": "sofa", "icon": "box",
		"size": [0.85, 0.85, 0.85], "min": [0.70, 0.70, 0.70], "max": [1.10, 1.10, 1.05],
		"color": FABRIC, "spots": "sit", "tip": "One upholstered seat."},
	{"id": "coffee_table", "label": "Coffee table", "group": "living", "look": "table", "icon": "box",
		"size": [1.10, 0.60, 0.42], "min": [0.50, 0.40, 0.30], "max": [1.80, 1.10, 0.55],
		"color": WOOD, "tip": "A low table."},
	{"id": "side_table", "label": "Side table", "group": "living", "look": "table", "icon": "box",
		"size": [0.50, 0.50, 0.55], "min": [0.30, 0.30, 0.40], "max": [0.80, 0.80, 0.75],
		"color": WOOD, "tip": "A small table."},
	{"id": "dining_table", "label": "Table", "group": "living", "look": "table", "icon": "box",
		"size": [1.60, 0.90, 0.75], "min": [0.60, 0.60, 0.65], "max": [3.60, 1.40, 0.80],
		"color": WOOD, "tip": "A table for any room (a dining room's own table counts as its dining table)."},
	{"id": "chair", "label": "Chair", "group": "living", "look": "chair", "icon": "box",
		"size": [0.45, 0.50, 0.90], "min": [0.38, 0.40, 0.80], "max": [0.60, 0.60, 1.05],
		"color": WOOD, "spots": "sit", "tip": "A wooden chair."},
	{"id": "tv_stand", "label": "TV stand", "group": "living", "look": "tv", "icon": "monitor",
		"size": [1.60, 0.45, 0.55], "min": [0.80, 0.35, 0.40], "max": [2.60, 0.60, 0.80],
		"color": [0.20, 0.20, 0.22], "tip": "A low cabinet with a TV on it."},
	{"id": "bookshelf", "label": "Bookshelf", "group": "living", "look": "shelf", "icon": "box",
		"size": [0.90, 0.32, 1.80], "min": [0.40, 0.25, 0.80], "max": [2.40, 0.45, 2.40],
		"color": WOOD, "tip": "Shelves of books."},
	{"id": "rug", "label": "Rug", "group": "living", "look": "rug", "icon": "box",
		"size": [2.00, 1.40, 0.012], "min": [0.60, 0.60, 0.012], "max": [4.00, 4.00, 0.012],
		"color": [0.62, 0.34, 0.27], "tip": "A rug on the floor."},
	{"id": "floor_lamp", "label": "Floor lamp", "group": "living", "look": "lamp", "icon": "sun",
		"size": [0.35, 0.35, 1.60], "min": [0.25, 0.25, 1.20], "max": [0.55, 0.55, 1.90],
		"color": [0.92, 0.88, 0.78], "tip": "A standing lamp."},
	# --- office and storage ---
	{"id": "desk", "label": "Desk", "group": "office", "look": "desk", "icon": "box",
		"size": [1.40, 0.70, 0.75], "min": [0.80, 0.50, 0.65], "max": [2.40, 1.00, 0.80],
		"color": WOOD, "tip": "A desk with a drawer block."},
	{"id": "office_chair", "label": "Office chair", "group": "office", "look": "office_chair", "icon": "box",
		"size": [0.60, 0.60, 1.00], "min": [0.50, 0.50, 0.85], "max": [0.75, 0.75, 1.25],
		"color": [0.18, 0.18, 0.20], "spots": "sit", "tip": "A swivel chair."},
	{"id": "filing_cabinet", "label": "Filing cabinet", "group": "office", "look": "drawers", "icon": "box",
		"size": [0.45, 0.60, 1.30], "min": [0.35, 0.45, 0.50], "max": [0.90, 0.70, 1.50],
		"color": [0.55, 0.57, 0.60], "tip": "A steel cabinet of drawers."},
	{"id": "shelving", "label": "Storage shelves", "group": "office", "look": "rack", "icon": "package",
		"size": [1.20, 0.45, 1.80], "min": [0.50, 0.30, 0.80], "max": [3.00, 0.80, 2.40],
		"color": [0.50, 0.52, 0.55], "tip": "Open steel shelving with boxes on it."},
	# --- kitchen and dining ---
	{"id": "kitchen_island", "label": "Kitchen island", "group": "kitchen", "look": "island", "icon": "box",
		"size": [1.50, 0.80, 0.92], "min": [0.80, 0.50, 0.80], "max": [3.20, 1.40, 1.05],
		"color": [0.20, 0.17, 0.15], "tip": "A work island: a butcher-block top on a base with open shelves."},
	{"id": "dishwasher", "label": "Dishwasher", "group": "kitchen", "look": "dishwasher", "icon": "box",
		"size": [0.60, 0.62, 0.86], "min": [0.45, 0.55, 0.80], "max": [0.62, 0.66, 0.92],
		"color": [0.72, 0.73, 0.75], "tip": "A built-under dishwasher with a steel front. It stands in a run of counters."},
	{"id": "hutch", "label": "Hutch", "group": "kitchen", "look": "hutch", "icon": "box",
		"size": [1.20, 0.48, 2.00], "min": [0.70, 0.38, 1.50], "max": [2.20, 0.60, 2.40],
		"color": [0.27, 0.17, 0.11], "tip": "A cupboard with doors below and glazed shelves of dishes above."},
	{"id": "base_cabinet", "label": "Base cabinet", "group": "kitchen", "look": "base_cabinet", "icon": "box",
		"size": [1.20, 0.60, 0.90], "min": [0.30, 0.40, 0.75], "max": [4.00, 0.80, 1.00],
		"color": CABINET, "tip": "A counter on cupboards: a drawer over a door every half metre."},
	{"id": "wall_cabinet", "label": "Wall cabinet", "group": "kitchen", "look": "wall_cabinet", "icon": "box",
		"size": [1.00, 0.33, 2.20], "min": [0.30, 0.25, 1.80], "max": [4.00, 0.45, 2.60], "hang": 1.40,
		"color": CABINET, "tip": "Cupboards on the wall over a counter. Height is where their top is."},
]


static func row(kind: String) -> Dictionary:
	for r in ROWS:
		if str(r["id"]) == kind:
			return r
	return {}


## How high the underside of a hung piece is over the floor (0 = it stands on it).
static func hang_of(kind: String) -> float:
	return float(row(kind).get("hang", 0.0))


static func kinds() -> Array:
	var out: Array = []
	for r in ROWS:
		out.append(str(r["id"]))
	return out


static func rows_in(group: String) -> Array:
	var out: Array = []
	for r in ROWS:
		if str(r["group"]) == group:
			out.append(r)
	return out


static func _v3(a: Variant, fallback: Vector3) -> Vector3:
	if a is Array and (a as Array).size() >= 3:
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	if a is Vector3:
		return a
	return fallback


## The row's default [w, d, h].
static func default_size(kind: String) -> Vector3:
	return _v3(row(kind).get("size"), Vector3(0.6, 0.6, 0.6))


## `size` held inside the row's range.
static func clamp_size(kind: String, size: Vector3) -> Vector3:
	var r := row(kind)
	var lo := _v3(r.get("min"), Vector3(0.05, 0.005, 0.005))
	var hi := _v3(r.get("max"), Vector3(6.0, 6.0, 3.0))
	return Vector3(clampf(size.x, lo.x, hi.x), clampf(size.y, lo.y, hi.y), clampf(size.z, lo.z, hi.z))


## Which sides may be pulled, as SpaceFixtureCatalog's `resizable`:
## {"w": [min, max], "d": [...], "h": [...]} (an axis with no span is left out).
static func ranges(kind: String) -> Dictionary:
	var r := row(kind)
	if r.is_empty():
		return {}
	var lo := _v3(r.get("min"), default_size(kind))
	var hi := _v3(r.get("max"), default_size(kind))
	var out := {}
	if hi.x > lo.x + 0.001:
		out["w"] = [lo.x, hi.x]
	if hi.y > lo.y + 0.001:
		out["d"] = [lo.y, hi.y]
	if hi.z > lo.z + 0.001:
		out["h"] = [lo.z, hi.z]
	return out


## A record's spec with every key filled and clamped: {kind, size [w, d, h], color [r, g, b]}.
static func resolve(spec: Dictionary) -> Dictionary:
	var kind := str(spec.get("kind", "sofa"))
	if row(kind).is_empty():
		kind = "sofa"
	var size := clamp_size(kind, _v3(spec.get("size"), default_size(kind)))
	var col: Array = row(kind).get("color", WOOD)
	if spec.get("color") is Array and (spec["color"] as Array).size() >= 3:
		col = spec["color"]
	return {"kind": kind, "size": [snappedf(size.x, 0.001), snappedf(size.y, 0.001), snappedf(size.z, 0.001)],
		"color": [clampf(float(col[0]), 0.0, 1.0), clampf(float(col[1]), 0.0, 1.0), clampf(float(col[2]), 0.0, 1.0)]}


static func size_of(spec: Dictionary) -> Vector3:
	return _v3(resolve(spec)["size"], Vector3.ONE)


static func color_of(spec: Dictionary) -> Color:
	var c: Array = resolve(spec)["color"]
	return Color(float(c[0]), float(c[1]), float(c[2]))


## How many people a piece takes ("lie" one per 0.75 m of width, "sit" one per 0.6 m).
static func places(spec: Dictionary) -> int:
	var r := spec if spec.has("size") else resolve(spec)
	var kind := str(r.get("kind", ""))
	var sz := size_of(r)
	match str(row(kind).get("spots", "")):
		"lie":
			return 2 if kind == "bunk_bed" else clampi(int(floor(sz.x / 0.75)), 1, 3)
		"sit":
			var inner := sz.x - (0.3 if str(row(kind).get("look", "")) == "sofa" else 0.0)
			return clampi(int(floor(inner / 0.6)), 1, 6)
		"toilet", "shower":
			return 1
	return 0


## The named sizes a row offers (beds): [[label, [w, d]], ...].
static func presets(kind: String) -> Array:
	return row(kind).get("presets", []) as Array


## The preset a size matches ("" = none).
static func preset_of(kind: String, size: Vector3) -> String:
	for p in presets(kind):
		var wd: Array = p[1]
		if absf(size.x - float(wd[0])) < 0.015 and absf(size.y - float(wd[1])) < 0.015:
			return str(p[0])
	return ""


## The House designer's module id for a kind.
static func module_id(kind: String) -> String:
	return "hf_%s" % kind


static func kind_of_module(module: String) -> String:
	return module.substr(3) if module.begins_with("hf_") else ""
