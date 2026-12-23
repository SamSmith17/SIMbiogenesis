class_name SpaceFixtureCatalog
extends RefCounted

## Parametric fixtures a space layout can drop in. A row either emits a
## station kind the meal planner already knows, a seat, or it is scenery
## (`emits` empty). `primary` false (a blender on the prep kind) does not
## satisfy that kind. Watts are estimates and are not written onto a graph
## node. Laundry rows have no sim: they emit nothing and bill nothing.
##
## `size` is [width, depth, height] in metres, the fixture's own footprint
## with its front on -Z (a cook stands on the fixture's +Z side). The room
## builders, the designer's picking and the layout checks all read it.
## `look` names how it is drawn (SpaceRoomBuilder.draw_fixture).
##
## `resizable` ({"w": [min, max], "d": [min, max]}, metres; a missing axis is
## fixed) says which sides the House designer's 3D handles may pull. A fixture
## record then carries `size` [w, d, h]; absent = the row's own size, so a room
## saved before changes nothing. Appliances and chairs have none.
##
## A kitchen fixture's x/z is where the COOK stands; its counter is drawn
## half a metre in front of them (`stand` true). Every other fixture's x/z
## is its own middle.

const ROWS: Array[Dictionary] = [
	{"id": "counter_store", "type": "kitchen", "label": "Store shelves", "emits": "store",
		"primary": true, "watts": 0.0, "uses": [], "size": [1.0, 0.6, 0.9],
		"resizable": {"w": [0.6, 3.0], "d": [0.4, 1.2]},
		"look": "store", "stand": true, "icon": "package",
		"tip": "Where the cooks fetch produce. Prep cannot start without one."},
	{"id": "counter_prep", "type": "kitchen", "label": "Prep counter", "emits": "prep",
		"primary": true, "watts": 0.0, "uses": [], "size": [1.5, 0.6, 0.9],
		"resizable": {"w": [0.6, 4.0], "d": [0.4, 1.2]},
		"look": "counter", "stand": true, "icon": "box",
		"tip": "Chopping happens here. A second counter lets two cooks chop side by side."},
	{"id": "stove", "type": "kitchen", "label": "Stove", "emits": "stove",
		"primary": true, "watts": 0.0, "uses": ["power"], "size": [1.0, 0.6, 0.9],
		"resizable": {"w": [0.5, 1.5], "d": [0.5, 0.8], "h": [0.85, 0.95]},
		"look": "stove", "stand": true, "icon": "flame",
		"tip": "No stove, no cooking: every meal step needs one."},
	{"id": "sink", "type": "kitchen", "label": "Sink", "emits": "wash",
		"primary": true, "watts": 0.0, "uses": ["water", "waste"], "size": [1.0, 0.6, 0.9],
		"resizable": {"w": [0.5, 2.4], "d": [0.45, 0.8], "h": [0.8, 0.95]},
		"look": "sink", "stand": true, "icon": "waves",
		"tip": "Washing up after serving happens here."},
	{"id": "serve_table", "type": "kitchen", "label": "Serving table", "emits": "serve",
		"primary": true, "watts": 0.0, "uses": [], "size": [2.0, 0.7, 0.8],
		"resizable": {"w": [1.0, 4.0], "d": [0.5, 1.2]},
		"look": "table", "stand": true, "icon": "box",
		"tip": "Servers stand behind it and plate up toward the diners."},
	{"id": "blender", "type": "kitchen", "label": "Blender", "emits": "prep",
		"primary": false, "watts": 400.0, "uses": ["power"], "size": [0.45, 0.6, 0.9],
		"resizable": {"w": [0.3, 1.0], "d": [0.4, 0.8]},
		"look": "appliance", "stand": true, "icon": "sun"},
	{"id": "rice_cooker", "type": "kitchen", "label": "Rice cooker", "emits": "prep",
		"primary": false, "watts": 500.0, "uses": ["power"], "size": [0.45, 0.6, 0.9],
		"resizable": {"w": [0.3, 1.0], "d": [0.4, 0.8]},
		"look": "appliance", "stand": true, "icon": "sun"},
	{"id": "coffee_maker", "type": "kitchen", "label": "Coffee maker", "emits": "prep",
		"primary": false, "watts": 900.0, "uses": ["power"], "size": [0.45, 0.6, 0.9],
		"resizable": {"w": [0.3, 1.0], "d": [0.4, 0.8]},
		"look": "appliance", "stand": true, "icon": "sun"},
	{"id": "microwave", "type": "kitchen", "label": "Microwave", "emits": "prep",
		"primary": false, "watts": 1000.0, "uses": ["power"], "size": [0.45, 0.6, 0.9],
		"resizable": {"w": [0.3, 1.0], "d": [0.4, 0.8]},
		"look": "appliance", "stand": true, "icon": "sun"},
	{"id": "fridge", "type": "kitchen", "label": "Fridge", "emits": "",
		"primary": false, "watts": 150.0, "uses": ["power"], "size": [0.7, 0.7, 1.8],
		"resizable": {"w": [0.5, 1.2], "d": [0.55, 0.85], "h": [0.8, 2.1]},
		"look": "fridge", "icon": "box"},
	{"id": "washer", "type": "laundry", "label": "Washer", "emits": "",
		"primary": false, "watts": 500.0, "uses": ["power", "water", "waste"],
		"size": [0.6, 0.62, 0.85], "look": "washer",
		"resizable": {"w": [0.55, 0.75], "d": [0.55, 0.85], "h": [0.8, 1.1]}, "icon": "waves"},
	{"id": "dryer", "type": "laundry", "label": "Dryer", "emits": "",
		"primary": false, "watts": 2000.0, "uses": ["power"], "size": [0.6, 0.62, 0.85],
		"resizable": {"w": [0.55, 0.75], "d": [0.55, 0.85], "h": [0.8, 1.1]},
		"look": "dryer", "icon": "sun"},
	{"id": "folding_table", "type": "laundry", "label": "Folding table", "emits": "",
		"primary": false, "watts": 0.0, "uses": [], "size": [1.2, 0.6, 0.76],
		"resizable": {"w": [0.6, 2.4], "d": [0.4, 1.2]},
		"look": "table", "icon": "box"},
	{"id": "clothes_line", "type": "laundry", "label": "Clothes line", "emits": "",
		"primary": false, "watts": 0.0, "uses": [], "size": [2.4, 0.3, 1.8],
		"resizable": {"w": [1.2, 5.0]},
		"look": "line", "icon": "box"},
	{"id": "chair", "type": "dining", "label": "Chair", "emits": "seat",
		"primary": true, "watts": 0.0, "uses": [], "size": [0.44, 0.44, 0.9],
		"look": "chair", "icon": "box"},
	{"id": "bench", "type": "dining", "label": "Bench (seats 3)", "emits": "seat",
		"primary": true, "watts": 0.0, "uses": [], "size": [1.8, 0.36, 0.45],
		"resizable": {"w": [0.9, 3.0]},
		"look": "bench", "seats": 3, "icon": "box"},
	{"id": "table", "type": "dining", "label": "Table", "emits": "",
		"primary": false, "watts": 0.0, "uses": [], "size": [1.8, 0.8, 0.75],
		"resizable": {"w": [0.6, 3.6], "d": [0.5, 1.4]},
		"look": "table", "icon": "box"},
	# Not a room's fixture in the Spaces designer (no room type lists "utility"):
	# the Home designer's water heater is one of these on its own prop.
	{"id": "water_heater", "type": "utility", "label": "Water heater", "emits": "",
		"primary": false, "watts": 4500.0, "uses": ["power", "water"], "size": [0.55, 0.55, 1.5],
		"look": "heater", "icon": "flame"},
	# The Home designer's gas furnace (F-061 P5): 60,000 Btu/h, a 600 W blower [E].
	{"id": "furnace", "type": "utility", "label": "Furnace", "emits": "",
		"primary": false, "watts": 600.0, "uses": ["power", "gas"], "size": [0.5, 0.74, 1.15],
		"look": "furnace", "icon": "flame"},
]


static func row(id: String) -> Dictionary:
	for row in ROWS:
		if str(row["id"]) == id:
			return row
	return {}


static func watts(id: String) -> float:
	return float(row(id).get("watts", 0.0))


static func rows_for(room_type: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row in ROWS:
		if str(row["type"]) == room_type:
			out.append(row)
	return out


## [width, depth, height] of a catalog row, a 0.6 m cube when unknown.
static func size_of(id: String) -> Vector3:
	var s: Array = row(id).get("size", [0.6, 0.6, 0.6])
	return Vector3(float(s[0]), float(s[1]), float(s[2]))


## The size ranges of a resizable row ({} = fixed).
static func resizable_of(id: String) -> Dictionary:
	var r: Variant = row(id).get("resizable", {})
	return r if r is Dictionary else {}


## `size` clamped to the row's ranges (an axis the row does not list keeps the row's size).
static func clamp_size(id: String, size: Vector3) -> Vector3:
	var base := size_of(id)
	var rz := resizable_of(id)
	var out := base
	if rz.has("w"):
		out.x = clampf(size.x, float((rz["w"] as Array)[0]), float((rz["w"] as Array)[1]))
	if rz.has("d"):
		out.y = clampf(size.y, float((rz["d"] as Array)[0]), float((rz["d"] as Array)[1]))
	if rz.has("h") and size.z > 0.0:
		out.z = clampf(size.z, float((rz["h"] as Array)[0]), float((rz["h"] as Array)[1]))
	return out


## The size a fixture RECORD stands at: its own `size` [w, d, h] when the row is
## resizable and the record has one (clamped), else the row's. The room builder,
## the picking, the checks and the House designer's items all read this.
static func size_for(fix: Dictionary) -> Vector3:
	var id := str(fix.get("catalog", ""))
	var base := size_of(id)
	var sz: Variant = fix.get("size")
	if not (sz is Array) or (sz as Array).size() < 2 or resizable_of(id).is_empty():
		return base
	var a: Array = sz
	return clamp_size(id, Vector3(float(a[0]), float(a[1]), float(a[2]) if a.size() >= 3 else base.z))


## Where a fixture's own middle is in the room, from its record. A kitchen
## fixture is recorded where the cook stands; its body is half a metre on,
## the way the cook faces (the serving table: toward the diners, +Z).
static func body_centre(fix: Dictionary) -> Vector3:
	var at := Vector3(float(fix.get("x", 0.0)), 0.0, float(fix.get("z", 0.0)))
	var r := row(str(fix.get("catalog", "")))
	if not bool(r.get("stand", false)):
		return at
	return at + facing(fix) * 0.5


## The way a person using the fixture faces (unit, in the room frame).
static func facing(fix: Dictionary) -> Vector3:
	var r := row(str(fix.get("catalog", "")))
	var yaw := deg_to_rad(float(fix.get("yaw_deg", 0.0)))
	var fwd := Vector3(0, 0, 1) if str(r.get("emits", "")) == "serve" else Vector3(0, 0, -1)
	return (Basis(Vector3.UP, yaw) * fwd).normalized()
