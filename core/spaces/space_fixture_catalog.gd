class_name SpaceFixtureCatalog
extends RefCounted

## Parametric fixtures a space layout can drop in. A row either emits a
## station kind the meal planner already knows, or it is scenery (`emits`
## empty). `primary` false (a blender on the prep kind) does not satisfy
## that kind. Watts are estimates and are not written onto a graph node.
## Laundry rows have no sim: they emit nothing and bill nothing.

const ROWS: Array[Dictionary] = [
	{"id": "counter_store", "type": "kitchen", "label": "Store", "emits": "store",
		"primary": true, "watts": 0.0, "uses": []},
	{"id": "counter_prep", "type": "kitchen", "label": "Prep counter", "emits": "prep",
		"primary": true, "watts": 0.0, "uses": []},
	{"id": "stove", "type": "kitchen", "label": "Stove", "emits": "stove",
		"primary": true, "watts": 0.0, "uses": ["power"]},
	{"id": "sink", "type": "kitchen", "label": "Sink", "emits": "wash",
		"primary": true, "watts": 0.0, "uses": ["water", "waste"]},
	{"id": "serve_table", "type": "kitchen", "label": "Serving table", "emits": "serve",
		"primary": true, "watts": 0.0, "uses": []},
	{"id": "blender", "type": "kitchen", "label": "Blender", "emits": "prep",
		"primary": false, "watts": 400.0, "uses": ["power"]},
	{"id": "rice_cooker", "type": "kitchen", "label": "Rice cooker", "emits": "prep",
		"primary": false, "watts": 500.0, "uses": ["power"]},
	{"id": "coffee_maker", "type": "kitchen", "label": "Coffee maker", "emits": "prep",
		"primary": false, "watts": 900.0, "uses": ["power"]},
	{"id": "microwave", "type": "kitchen", "label": "Microwave", "emits": "prep",
		"primary": false, "watts": 1000.0, "uses": ["power"]},
	{"id": "washer", "type": "laundry", "label": "Washer", "emits": "",
		"primary": false, "watts": 500.0, "uses": ["power", "water", "waste"]},
	{"id": "dryer", "type": "laundry", "label": "Dryer", "emits": "",
		"primary": false, "watts": 2000.0, "uses": ["power"]},
	{"id": "folding_table", "type": "laundry", "label": "Folding table", "emits": "",
		"primary": false, "watts": 0.0, "uses": []},
	{"id": "chair", "type": "dining", "label": "Chair", "emits": "seat",
		"primary": true, "watts": 0.0, "uses": []},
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
