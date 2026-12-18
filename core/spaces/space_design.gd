class_name SpaceDesign
extends RefCounted

## One room layout (F-031). Fixtures emit meal stations or they are scenery.
## Hosts are machines and lab units that already exist; they are not a need.
## The site graph is not written here. `serviceable` is stored and unread
## by anything under core/population/: a later chore may send someone to
## reset a breaker. Do not add that chore here.
##
## Library file shape: {version: 1, designs: [{id, name, spec}]}. Callers
## pass a path. The player's user://spaces_library.json is not touched
## unless something asks for that path.

const VERSION := 1
const DINING_MAX_SEATS := 120
const LIBRARY_PATH := "user://spaces_library.json"
const PORT_IDS: Array[String] = ["power_in", "water_in", "waste_out"]
const PORT_KINDS: Dictionary = {"power_in": "power", "water_in": "water", "waste_out": "waste"}

## Shown in the kitchen designer. The two-prep preset is a test fixture.
const GALLERY_IDS: Array[String] = ["camp_kitchen"]

const GALLERY_BY_TYPE: Dictionary = {
	"kitchen": ["camp_kitchen", "camp_kitchen_two_prep", "camp_kitchen_full"],
	"dining": ["dining_4", "dining_12", "dining_benches", "dining_hall"],
	"laundry": ["laundry_pair"],
	"shower": ["camp_4", "two_stall", "tin_6", "festival_8", "festival_12"],
	"restroom": ["porta_4", "compost_4"],
	"workshop": ["workshop_bay"],
	"recycling": ["recycling_floor"],
	"power": ["power_room"],
	"server": ["server_room"],
}

## Machines a workshop or a recycling floor may own. Closed list.
const MACHINE_HOSTS: Array[String] = [
	"gantry_machine", "trash_printer", "mud_printer", "pp_shredder",
	"pp_beam_extruder", "pp_sheet_press", "waste_bin",
]
const POWER_HOSTS: Array[String] = ["ctrllab_unit", "batterylab_bank"]
const SERVER_HOSTS: Array[String] = ["netlab_device", "netlab_cabinet"]

## Crushers have no placed mesh. The row stores the graph preset label and
## places nothing. The player adds that preset on the graph.
const CRUSHERS: Array[Dictionary] = [
	{"id": "can_crusher", "label": "Can crusher", "graph_preset_id": "Can Crusher & Baler"},
	{"id": "glass_crusher", "label": "Glass crusher", "graph_preset_id": "Glass Crusher"},
	{"id": "card_shredder", "label": "Cardboard shredder", "graph_preset_id": "Cardboard Shredder"},
]

## Ports a hosted model draws a designer run for. Not a graph wire.
const HOST_USES: Dictionary = {
	"gantry_machine": ["power"], "trash_printer": ["power"], "mud_printer": ["power"],
	"pp_shredder": ["power"], "pp_beam_extruder": ["power"], "pp_sheet_press": ["power"],
	"waste_bin": [], "ctrllab_unit": ["power"], "batterylab_bank": ["power"],
	"netlab_device": ["power"], "netlab_cabinet": ["power"],
}

## The shower designer's built-in specs, echoed as param views (not fixtures).
const SHOWER_BUILTINS: Dictionary = {
	"camp_4": {"name": "4-stall timber shower house",
		"params": {"stalls": 4, "rows": 1, "style": "timber", "heater": "solar", "color": 0, "stall_lights": true}},
	"two_stall": {"name": "2-stall homestead shower",
		"params": {"stalls": 2, "rows": 1, "style": "timber", "heater": "solar", "color": 2, "stall_lights": true}},
	"tin_6": {"name": "6-stall corrugated tin house",
		"params": {"stalls": 6, "rows": 1, "style": "tin", "heater": "solar", "color": 1, "stall_lights": true}},
	"festival_8": {"name": "8-stall back-to-back bank",
		"params": {"stalls": 8, "rows": 2, "style": "timber", "heater": "solar", "color": 3, "stall_lights": true}},
	"festival_12": {"name": "12-stall festival bathhouse",
		"params": {"stalls": 12, "rows": 2, "style": "tin", "heater": "solar", "color": 4, "stall_lights": true}},
}


static func gallery_for(room_type: String) -> Array:
	return (GALLERY_BY_TYPE.get(room_type, GALLERY_IDS) as Array).duplicate()


static func preset(id: String) -> Dictionary:
	match id:
		"camp_kitchen":
			return _kitchen_preset("Camp kitchen", false)
		"camp_kitchen_two_prep":
			return _kitchen_preset("Camp kitchen, two prep counters", true)
		"dining_4":
			return _dining("Table for four", 4, "none", 4)
		"dining_12":
			return _dining("Two tables, twelve seats", 12, "none", 6)
		"dining_hall":
			return _dining("Mess hall for 32", 32, "shed", 8)
		"dining_benches":
			return _picnic("Picnic benches for 12", 2)
		"camp_kitchen_full":
			return _kitchen_full()
		"laundry_pair":
			return _laundry()
		"porta_4":
			return _param_room("restroom", "4-stall portable toilets",
				{"stalls": 4, "rows": 1, "style": "porta", "wash": true, "color": 0})
		"compost_4":
			return _param_room("restroom", "4-stall composting toilets",
				{"stalls": 4, "rows": 1, "style": "compost", "wash": true, "color": 0})
		"workshop_bay":
			return _host_room("workshop", "Workshop", "shed", [])
		"recycling_floor":
			return _host_room("recycling", "Recycling floor", "shed", _crusher_hosts())
		"power_room":
			return _host_room("power", "Power room", "shed", [
				_host("ctl", "ctrllab_unit", -1.2, "generic_mppt_150_50", WALL_MOUNT_Y, -1.8),
				_host("bank", "batterylab_bank", 1.0, "rack_48v_105", 0.0, -0.85),
			])
		"server_room":
			return _host_room("server", "Server room", "shed", [
				_host("cab", "netlab_cabinet", 0.0, ""),
			])
		_:
			if SHOWER_BUILTINS.has(id):
				var row: Dictionary = SHOWER_BUILTINS[id]
				return _param_room("shower", str(row["name"]), (row["params"] as Dictionary).duplicate(true))
			return {}


static func _kitchen_preset(name: String, two_prep: bool) -> Dictionary:
	var st := MealJobPlan.default_stations()
	var rows: Array = [
		["fx_store", "counter_store", "store"],
		["fx_prep", "counter_prep", "prep"],
		["fx_stove", "stove", "stove"],
		["fx_wash", "sink", "wash"],
		["fx_serve", "serve_table", "serve"],
	]
	var fixtures: Array = []
	for row in rows:
		var p: Vector3 = (st[str(row[2])] as Dictionary)["pos"]
		fixtures.append(_fixture(str(row[0]), str(row[1]), p))
	if two_prep:
		var prep: Vector3 = (st["prep"] as Dictionary)["pos"]
		fixtures.append(_fixture("fx_prep2", "counter_prep", prep + Vector3(-2.6, 0.0, 0.0)))
	return normalize({
		"version": VERSION, "type": "kitchen", "shell": "none", "name": name,
		"fixtures": fixtures, "hosts": [],
	})


## Tables in a grid, chairs down both long sides (and one at each end of an
## eight-seat table), every chair facing its table. `per_table` is 4, 6 or 8.
## The last table takes the remainder. A seat's yaw turns -Z onto the way
## the sitter faces (the seat_spots convention every body reads).
static func _dining(name: String, seats: int, shell: String, per_table: int = 6) -> Dictionary:
	var n := clampi(seats, 1, DINING_MAX_SEATS)
	var per := 6
	if per_table <= 4:
		per = 4
	elif per_table >= 8:
		per = 8
	var tables := int(ceil(float(n) / float(per)))
	var cols := int(ceil(sqrt(float(tables))))
	var rows := int(ceil(float(tables) / float(cols)))
	var pitch_x := (3.6 if per == 8 else 3.0)
	var pitch_z := 3.0
	var fixtures: Array = []
	var left := n
	for t in tables:
		var cx := (float(t % cols) - float(cols - 1) * 0.5) * pitch_x
		var cz := (float(t / cols) - float(rows - 1) * 0.5) * pitch_z
		fixtures.append(_fixture("table_%d" % t, "table", Vector3(cx, 0.0, cz)))
		var here := mini(left, per)
		left -= here
		var spots := _table_spots(per)
		for k in here:
			var sp: Array = spots[k]
			var fx := _fixture("seat_%d_%d" % [t, k], "chair", Vector3(cx + float(sp[0]), 0.0, cz + float(sp[1])))
			fx["yaw_deg"] = float(sp[2])
			fixtures.append(fx)
	return normalize({
		"version": VERSION, "type": "dining", "shell": shell, "name": name,
		"params": {"seats": n, "per_table": per}, "fixtures": fixtures, "hosts": [],
	})


## Chair places round one 1.8 x 0.8 m table: [dx, dz, yaw_deg], filled in an
## order that seats people opposite each other first.
static func _table_spots(per: int) -> Array:
	var near := 0.72
	var side: Array = [-0.6, 0.0, 0.6] if per >= 6 else [-0.4, 0.4]
	var out: Array = []
	for dx in side:
		out.append([dx, near, 0.0])
		out.append([dx, -near, 180.0])
	if per >= 8:
		out.append([-1.25, 0.0, -90.0])
		out.append([1.25, 0.0, 90.0])
	return out


static func _laundry() -> Dictionary:
	return normalize({
		"version": VERSION, "type": "laundry", "shell": "none", "name": "Washer and dryer",
		"fixtures": [
			_fixture("wash", "washer", Vector3(-0.7, 0.0, 0.0)),
			_fixture("dry", "dryer", Vector3(0.7, 0.0, 0.0)),
			_fixture("fold", "folding_table", Vector3(0.0, 0.0, 1.15)),
		],
		"hosts": [],
	})


static func _picnic(name: String, tables: int) -> Dictionary:
	var fixtures: Array = []
	for t in tables:
		var cx := (float(t) - float(tables - 1) * 0.5) * 2.6
		fixtures.append(_fixture("table_%d" % t, "table", Vector3(cx, 0.0, 0.0)))
		var a := _fixture("bench_%d_a" % t, "bench", Vector3(cx, 0.0, 0.68))
		var b := _fixture("bench_%d_b" % t, "bench", Vector3(cx, 0.0, -0.68))
		b["yaw_deg"] = 180.0
		fixtures.append(a)
		fixtures.append(b)
	return normalize({
		"version": VERSION, "type": "dining", "shell": "none", "name": name,
		"params": {}, "fixtures": fixtures, "hosts": [],
	})


## A camp kitchen for a big crew: two prep counters, a fridge and a coffee
## maker beside the standard five.
static func _kitchen_full() -> Dictionary:
	var spec := _kitchen_preset("Crew kitchen, two prep counters and a fridge", true)
	var fixtures: Array = spec["fixtures"]
	var st := MealJobPlan.default_stations()
	var wash: Vector3 = (st["wash"] as Dictionary)["pos"]
	fixtures.append(_fixture("fx_coffee", "coffee_maker", wash + Vector3(1.0, 0.0, 0.0)))
	fixtures.append(_fixture("fx_fridge", "fridge", Vector3(-4.7, 0.0, -0.6)))
	spec["fixtures"] = fixtures
	return normalize(spec)


static func _host_room(room_type: String, name: String, shell: String, hosts: Array) -> Dictionary:
	return normalize({
		"version": VERSION, "type": room_type, "shell": shell, "name": name,
		"fixtures": [], "hosts": hosts,
	})


static func _crusher_hosts() -> Array:
	var out: Array = []
	var i := 0
	for row in CRUSHERS:
		var rd: Dictionary = row
		out.append({
			"id": str(rd["id"]), "model_id": "", "graph_preset_id": str(rd["graph_preset_id"]),
			"library_id": "", "prop_id": "", "label": str(rd["label"]),
			"x": -1.6 + float(i) * 1.6, "y": 0.0, "z": 0.0, "yaw_deg": 0.0,
			"serviceable": true, "params": {},
		})
		i += 1
	return out


## A controller hangs on the wall at chest height, not on the floor.
const WALL_MOUNT_Y := 1.1


static func _host(id: String, model_id: String, x: float, library_id: String,
		y: float = 0.0, z: float = 0.0) -> Dictionary:
	return {
		"id": id, "model_id": model_id, "graph_preset_id": "", "library_id": library_id,
		"prop_id": "", "x": x, "y": y, "z": z, "yaw_deg": 0.0,
		"serviceable": true, "params": {},
	}


static func _param_room(room_type: String, name: String, params: Dictionary) -> Dictionary:
	return normalize({
		"version": VERSION, "type": room_type, "shell": "none", "name": name,
		"params": params, "fixtures": [], "hosts": [],
	})


static func _fixture(id: String, catalog: String, at: Vector3) -> Dictionary:
	return {"id": id, "catalog": catalog, "x": at.x, "y": at.y, "z": at.z,
		"yaw_deg": 0.0, "params": {}, "serviceable": false}


static func normalize(spec: Dictionary) -> Dictionary:
	var fixtures: Array = []
	for f in spec.get("fixtures", []):
		if not (f is Dictionary):
			continue
		var fd: Dictionary = f
		var params: Dictionary = {}
		if fd.has("params") and fd["params"] is Dictionary:
			params = (fd["params"] as Dictionary).duplicate(true)
		var fx := {
			"id": str(fd.get("id", "fx%d" % fixtures.size())),
			"catalog": str(fd.get("catalog", "")),
			"x": float(fd.get("x", 0.0)),
			"y": float(fd.get("y", 0.0)),
			"z": float(fd.get("z", 0.0)),
			"yaw_deg": float(fd.get("yaw_deg", 0.0)),
			"params": params,
			"serviceable": bool(fd.get("serviceable", false)),
		}
		# `size` [w, d, h] only on a resizable row, only when the record has one (F-057 phase 6).
		if fd.get("size") is Array and (fd["size"] as Array).size() >= 2 \
				and not SpaceFixtureCatalog.resizable_of(str(fx["catalog"])).is_empty():
			var sz := SpaceFixtureCatalog.size_for(fd)
			fx["size"] = [sz.x, sz.y, sz.z]
		fixtures.append(fx)
	var hosts: Array = []
	if spec.has("hosts") and spec["hosts"] is Array:
		for h in spec["hosts"]:
			if h is Dictionary:
				hosts.append(_normalize_host(h))
	var params: Dictionary = {}
	if spec.has("params") and spec["params"] is Dictionary:
		params = (spec["params"] as Dictionary).duplicate(true)
	var layout := str(spec.get("layout", ""))
	if layout == "fixtures":
		layout = ""
	var shell := str(spec.get("shell", "none"))
	if shell not in ["none", "shed", "area", "host"]:
		shell = "none"
	return {
		"version": VERSION,
		"type": str(spec.get("type", "kitchen")),
		"shell": shell,
		"name": str(spec.get("name", "")),
		"layout": layout,
		"params": params,
		"fixtures": fixtures,
		"hosts": hosts,
		"extra_w_applied": bool(spec.get("extra_w_applied", false)),
		"host_prop_id": str(spec.get("host_prop_id", "")),
		"host_x": float(spec.get("host_x", 0.0)),
		"host_y": float(spec.get("host_y", 0.0)),
		"host_z": float(spec.get("host_z", 0.0)),
		"host_yaw_deg": float(spec.get("host_yaw_deg", 0.0)),
	}


static func _normalize_host(h: Dictionary) -> Dictionary:
	var params: Dictionary = {}
	if h.has("params") and h["params"] is Dictionary:
		params = (h["params"] as Dictionary).duplicate(true)
	return {
		"id": str(h.get("id", "host")),
		"model_id": str(h.get("model_id", "")),
		"graph_preset_id": str(h.get("graph_preset_id", "")),
		"library_id": str(h.get("library_id", "")),
		"prop_id": str(h.get("prop_id", "")),
		"label": str(h.get("label", "")),
		"x": float(h.get("x", 0.0)),
		"y": float(h.get("y", 0.0)),
		"z": float(h.get("z", 0.0)),
		"yaw_deg": float(h.get("yaw_deg", 0.0)),
		"serviceable": bool(h.get("serviceable", false)),
		"params": params,
	}


static func to_json(spec: Dictionary) -> String:
	return JSON.stringify(normalize(spec))


static func from_json(text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return normalize(parsed)
	return normalize({})


## Stations for a placed prop. No space_spec → the camp kitchen's poses.
static func stations_for_record(rec: Dictionary) -> Dictionary:
	var spec: Variant = rec.get("space_spec", {})
	if spec is Dictionary and not (spec as Dictionary).is_empty():
		return derive(spec)["stations"]
	return MealJobPlan.default_stations()


## {stations, extra_w, ports, fixtures, seats, issues}. extra_w sums
## non-primary watts. It is not a graph field. Seats are dining chairs, not
## meal stations. A param-view shower or restroom contributes no stations;
## the stall builder owns those spots. `issues` is plain text. A host shell
## with no prop is one issue. This never looks up a prop and never throws.
static func derive(spec: Dictionary) -> Dictionary:
	var s := normalize(spec)
	var by := {}
	var seats: Array = []
	var extra_w := 0.0
	var used := {"power": false, "water": false, "waste": false}
	for f in s["fixtures"]:
		var fd: Dictionary = f
		var row := SpaceFixtureCatalog.row(str(fd["catalog"]))
		if row.is_empty():
			continue
		for u in row.get("uses", []):
			used[str(u)] = true
		var primary := bool(row.get("primary", false))
		if not primary:
			extra_w += float(row.get("watts", 0.0))
		var emits := str(row.get("emits", ""))
		if emits.is_empty():
			continue
		if emits == "seat":
			# A bench seats several, side by side along its length.
			var places := maxi(int(row.get("seats", 1)), 1)
			var yaw := deg_to_rad(float(fd["yaw_deg"]))
			var along := Basis(Vector3.UP, yaw) * Vector3.RIGHT
			var span := SpaceFixtureCatalog.size_for(fd).x
			for k in places:
				var off := (float(k) - float(places - 1) * 0.5) * (span / float(places))
				seats.append({
					"pos": Vector3(float(fd["x"]), SEAT_H, float(fd["z"])) + along * off,
					"yaw": yaw,
					"kind": "sit",
				})
			continue
		if not by.has(emits):
			by[emits] = []
		(by[emits] as Array).append(_pose_for(fd, emits, primary))
	if str(s["type"]) == "shower":
		used["power"] = true
		used["water"] = true
		used["waste"] = true
	elif str(s["type"]) == "restroom":
		used["water"] = true
		used["waste"] = true
	var ports: Array = []
	for pid in PORT_IDS:
		var kind := str(PORT_KINDS[pid])
		ports.append({"id": pid, "kind": kind, "used": bool(used.get(kind, false))})
	var issues: Array = []
	if str(s["shell"]) == "host" and str(s["host_prop_id"]).is_empty():
		issues.append("Pick a prop for this room to sit in.")
	return {"stations": MealJobPlan.expand_stations(by), "extra_w": extra_w,
		"ports": ports, "fixtures": s["fixtures"], "seats": seats, "issues": issues}


const SEAT_H := 0.45

## What the designer shows under Checks: [{level error|warn|info, text, ids}].
## A kitchen names every meal step a missing counter stops. Overlapping
## fixtures and seats nobody can pull out are warnings.
static func checks(spec: Dictionary) -> Array:
	var s := normalize(spec)
	var d := derive(s)
	var out: Array = []
	for issue in d["issues"]:
		out.append({"level": "error", "text": str(issue), "ids": []})
	var ty := str(s["type"])
	if ty == "kitchen":
		var words := {"store": "store shelves", "prep": "prep counter", "stove": "stove",
			"wash": "sink", "serve": "serving table"}
		var steps := {MealJobPlan.STEP_PREP: "Prep", MealJobPlan.STEP_COOK: "Cooking",
			MealJobPlan.STEP_SERVE: "Serving"}
		var gone := {}
		for step in [MealJobPlan.STEP_PREP, MealJobPlan.STEP_COOK, MealJobPlan.STEP_SERVE]:
			for kind in MealJobPlan.missing_primary(str(step), d["stations"]):
				if not gone.has(kind):
					gone[kind] = []
				(gone[kind] as Array).append(str(steps[step]))
		for kind in gone.keys():
			out.append({"level": "error", "ids": [],
				"text": "No %s: %s will not run." % [str(words.get(kind, kind)),
					" and ".join(PackedStringArray(gone[kind])).to_lower().capitalize()]})
	elif ty == "dining":
		if (d["seats"] as Array).is_empty():
			out.append({"level": "error", "text": "No seats: nobody can eat here.", "ids": []})
	elif ty == "power":
		var has_ctl := false
		var has_bank := false
		for h in s["hosts"]:
			has_ctl = has_ctl or str((h as Dictionary)["model_id"]) == "ctrllab_unit"
			has_bank = has_bank or str((h as Dictionary)["model_id"]) == "batterylab_bank"
		if not has_ctl:
			out.append({"level": "warn", "text": "No controller or inverter in the room.", "ids": []})
		if not has_bank:
			out.append({"level": "warn", "text": "No battery bank in the room.", "ids": []})
	elif is_host_room(ty) and (s["hosts"] as Array).is_empty():
		out.append({"level": "info", "text": "The room is empty. Add a machine.", "ids": []})
	var boxes := item_boxes(s)
	# Something standing where a cook has to stand.
	for f in s["fixtures"]:
		var fd: Dictionary = f
		var row := SpaceFixtureCatalog.row(str(fd["catalog"]))
		if not bool(row.get("stand", false)):
			continue
		var at := Vector3(float(fd["x"]), 0.0, float(fd["z"]))
		for box in boxes:
			if str((box as Dictionary)["id"]) == str(fd["id"]):
				continue
			if _point_in_box(at, box, 0.1):
				out.append({"level": "warn", "ids": [str((box as Dictionary)["id"]), str(fd["id"])],
					"text": "%s stands where the cook at the %s has to stand." % [
						str((box as Dictionary)["label"]), str(row.get("label", "counter")).to_lower()]})
	# Two things on one patch of floor.
	for i in boxes.size():
		for j in range(i + 1, boxes.size()):
			var a: Dictionary = boxes[i]
			var b: Dictionary = boxes[j]
			if _boxes_overlap(a, b):
				out.append({"level": "warn", "ids": [str(a["id"]), str(b["id"])],
					"text": "%s and %s stand on the same spot." % [str(a["label"]), str(b["label"])]})
				if out.size() > 12:
					return out
	return out


## Every fixture and host as a floor box: {id, kind fixture|host, label,
## centre (Vector3, room frame), size (Vector3), yaw (radians)}. The
## designer picks, drags and outlines with these, and the shed is sized
## round them.
static func item_boxes(spec: Dictionary) -> Array:
	var s := normalize(spec)
	var out: Array = []
	for f in s["fixtures"]:
		var fd: Dictionary = f
		var row := SpaceFixtureCatalog.row(str(fd["catalog"]))
		if row.is_empty():
			continue
		out.append({"id": str(fd["id"]), "kind": "fixture", "label": str(row.get("label", fd["catalog"])),
			"centre": SpaceFixtureCatalog.body_centre(fd),
			"size": SpaceFixtureCatalog.size_for(fd),
			"yaw": deg_to_rad(float(fd["yaw_deg"]))})
	for h in s["hosts"]:
		var hd: Dictionary = h
		out.append({"id": str(hd["id"]), "kind": "host", "label": host_label(hd),
			"centre": Vector3(float(hd["x"]), 0.0, float(hd["z"])),
			"size": host_size(hd), "yaw": deg_to_rad(float(hd["yaw_deg"])),
			"wall": float(hd["y"]) > 0.5})
	return out


## Rough floor boxes of the machines a room can own, in metres (estimates,
## for the designer's layout only; the placed model is the real size).
const HOST_SIZES: Dictionary = {
	"gantry_machine": [0.9, 0.9, 0.9], "trash_printer": [0.9, 0.7, 1.15],
	"mud_printer": [2.6, 2.6, 2.4], "pp_shredder": [0.7, 0.7, 1.05],
	"pp_beam_extruder": [1.3, 0.6, 1.1], "pp_sheet_press": [1.3, 1.3, 1.25],
	"waste_bin": [0.6, 0.75, 1.1], "ctrllab_unit": [0.6, 0.35, 1.5],
	"batterylab_bank": [0.7, 0.9, 1.3], "netlab_device": [0.9, 0.7, 0.9],
	"netlab_cabinet": [0.7, 0.5, 1.7],
}


static func host_size(h: Dictionary) -> Vector3:
	var a: Array = HOST_SIZES.get(str(h.get("model_id", "")), [0.8, 0.8, 1.0])
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


static func host_label(h: Dictionary) -> String:
	var label := str(h.get("label", ""))
	if not label.is_empty():
		return label
	var mid := str(h.get("model_id", ""))
	var cat: Dictionary = ModelCatalog.find(mid)
	return str(cat.get("label", mid))


## Where the cooks stand: each kitchen fixture's recorded spot.
static func _stand_points(spec: Dictionary) -> Array:
	var out: Array = []
	for f in spec.get("fixtures", []):
		var fd: Dictionary = f
		if bool(SpaceFixtureCatalog.row(str(fd.get("catalog", ""))).get("stand", false)):
			out.append(Vector3(float(fd.get("x", 0.0)), 0.0, float(fd.get("z", 0.0))))
	return out


static func _point_in_box(p: Vector3, box: Dictionary, grow: float) -> bool:
	var c: Vector3 = box["centre"]
	var size: Vector3 = box["size"]
	var local := Basis(Vector3.UP, -float(box["yaw"])) * (Vector3(p.x, 0.0, p.z) - Vector3(c.x, 0.0, c.z))
	return absf(local.x) <= size.x * 0.5 + grow and absf(local.z) <= size.y * 0.5 + grow


static func _boxes_overlap(a: Dictionary, b: Dictionary) -> bool:
	var ca := _box_corners(a, 0.04)
	var cb := _box_corners(b, 0.04)
	return not Geometry2D.intersect_polygons(ca, cb).is_empty()


static func _box_corners(box: Dictionary, shrink: float = 0.0) -> PackedVector2Array:
	var c: Vector3 = box["centre"]
	var size: Vector3 = box["size"]
	var hx := maxf(size.x * 0.5 - shrink, 0.02)
	var hz := maxf(size.y * 0.5 - shrink, 0.02)
	var rot := Basis(Vector3.UP, float(box["yaw"]))
	var out := PackedVector2Array()
	for corner in [Vector3(-hx, 0, -hz), Vector3(hx, 0, -hz), Vector3(hx, 0, hz), Vector3(-hx, 0, hz)]:
		var w: Vector3 = c + rot * corner
		out.append(Vector2(w.x, w.z))
	return out


## The floor rectangle everything stands in (room frame, centred on the
## origin so the door stays on +Z): Vector2(width, depth), never smaller
## than the standard shed.
static func room_size(spec: Dictionary) -> Vector2:
	var hx := SpaceRoomBuilder.SHED_W * 0.5
	var hz := SpaceRoomBuilder.SHED_D * 0.5
	for box in item_boxes(spec):
		# A wall unit hangs ON the wall: no walking room behind it.
		var margin := 0.03 if bool((box as Dictionary).get("wall", false)) else SHED_MARGIN
		for p in _box_corners(box):
			hx = maxf(hx, absf(p.x) + margin)
			hz = maxf(hz, absf(p.y) + margin)
	return Vector2(snappedf(hx * 2.0, 0.2), snappedf(hz * 2.0, 0.2))


const SHED_MARGIN := 0.7


## The item under a ray in the room frame: {id, kind, t} or {}. Boxes are
## the fixtures' own, floor to top.
static func pick(spec: Dictionary, origin: Vector3, dir: Vector3) -> Dictionary:
	var best := {}
	var best_t := INF
	for box in item_boxes(spec):
		var c: Vector3 = box["centre"]
		var size: Vector3 = box["size"]
		var inv := Basis(Vector3.UP, -float(box["yaw"]))
		var o := inv * (origin - c)
		var d := inv * dir
		var half := Vector3(maxf(size.x, 0.3) * 0.5, maxf(size.z, 0.3) * 0.5, maxf(size.y, 0.3) * 0.5)
		var bb := AABB(Vector3(-half.x, 0.0, -half.z), Vector3(half.x * 2.0, half.y * 2.0, half.z * 2.0))
		var hit: Variant = bb.intersects_ray(o, d)
		if hit == null:
			continue
		var t := ((hit as Vector3) - o).length()
		if t < best_t:
			best_t = t
			best = {"id": str(box["id"]), "kind": str(box["kind"]), "t": t}
	return best


# --- editing (each returns the normalized spec) ---------------------------------

## Add a catalog fixture in the first free spot along the room's front.
static func add_fixture(spec: Dictionary, catalog: String) -> Dictionary:
	var s := normalize(spec)
	var row := SpaceFixtureCatalog.row(catalog)
	if row.is_empty():
		return s
	var used := {}
	for f in s["fixtures"]:
		used[str((f as Dictionary)["id"])] = true
	var n := 0
	while used.has("fx_%s_%d" % [catalog, n]):
		n += 1
	var fx := _fixture("fx_%s_%d" % [catalog, n], catalog, Vector3.ZERO)
	var at := _free_spot(s, fx)
	fx["x"] = at.x
	fx["z"] = at.z
	(s["fixtures"] as Array).append(fx)
	return normalize(s)


## The first place a new item does not overlap anything: a row along the
## standing line, then rows behind it.
static func _free_spot(spec: Dictionary, fx: Dictionary) -> Vector3:
	var boxes := item_boxes(spec)
	var size := SpaceFixtureCatalog.size_of(str(fx["catalog"]))
	var stand := bool(SpaceFixtureCatalog.row(str(fx["catalog"])).get("stand", false))
	var z0 := MealJobPlan.COOK_Z if stand else 0.0
	# A fridge joins the counter row; it does not stand where the cooks walk.
	if not stand and str(spec.get("type", "")) == "kitchen":
		z0 = MealJobPlan.COUNTER_Z
	for ring in 6:
		for step in 40:
			var sx := float((step + 1) / 2) * 0.4 * (1.0 if step % 2 == 0 else -1.0)
			var z := z0 + float(ring) * 1.6
			var probe := fx.duplicate()
			probe["x"] = sx
			probe["z"] = z
			var box := {"centre": SpaceFixtureCatalog.body_centre(probe), "size": size, "yaw": 0.0}
			var clear := true
			for other in boxes:
				if _boxes_overlap(box, other):
					clear = false
					break
			# Nor on the spot a cook stands at.
			for sp in _stand_points(spec):
				if _point_in_box(sp, box, 0.25):
					clear = false
					break
			if clear:
				return Vector3(sx, 0.0, z)
	return Vector3(0.0, 0.0, z0 + 9.6)


static func remove_item(spec: Dictionary, id: String) -> Dictionary:
	var s := normalize(spec)
	for key in ["fixtures", "hosts"]:
		var keep: Array = []
		for it in s[key]:
			if str((it as Dictionary)["id"]) != id:
				keep.append(it)
		s[key] = keep
	return s


## Move or turn one fixture or host. x / z are where its BODY should stand
## (a kitchen fixture's record is the cook's spot, half a metre back).
static func set_item_pose(spec: Dictionary, id: String, body_x: float, body_z: float,
		yaw_deg: float) -> Dictionary:
	var s := normalize(spec)
	for key in ["fixtures", "hosts"]:
		for it in s[key]:
			var d: Dictionary = it
			if str(d["id"]) != id:
				continue
			d["yaw_deg"] = wrapf(yaw_deg, -180.0, 180.0)
			d["x"] = body_x
			d["z"] = body_z
			if key == "fixtures":
				var off := SpaceFixtureCatalog.body_centre(d) - Vector3(body_x, 0.0, body_z)
				d["x"] = body_x - off.x
				d["z"] = body_z - off.z
			return s
	return s


## Sets a resizable fixture's size [w, d] (metres), clamped to its row's ranges.
## A size equal to the row's own is not kept (the record is as it was). Fixed rows
## and hosts are left as they are. Returns the normalized spec.
static func set_item_size(spec: Dictionary, id: String, size: Variant) -> Dictionary:
	var s := normalize(spec)
	for it in s["fixtures"]:
		var d: Dictionary = it
		if str(d["id"]) != id:
			continue
		var cat := str(d["catalog"])
		if SpaceFixtureCatalog.resizable_of(cat).is_empty():
			return s
		var want := Vector3.ZERO
		if size is Vector2:
			want = Vector3((size as Vector2).x, (size as Vector2).y, 0.0)
		elif size is Vector3:
			want = size
		elif size is Array and (size as Array).size() >= 2:
			want = Vector3(float(size[0]), float(size[1]), 0.0)
		else:
			return s
		if size is Array and (size as Array).size() >= 3:
			want.z = float(size[2])
		if want.z <= 0.0:
			want.z = SpaceFixtureCatalog.size_for(d).z
		var sz := SpaceFixtureCatalog.clamp_size(cat, want)
		var base := SpaceFixtureCatalog.size_of(cat)
		if absf(sz.x - base.x) < 1e-6 and absf(sz.y - base.y) < 1e-6 and absf(sz.z - base.z) < 1e-6:
			d.erase("size")
		else:
			d["size"] = [sz.x, sz.y, sz.z]
		return s
	return s


static func item_by_id(spec: Dictionary, id: String) -> Dictionary:
	for key in ["fixtures", "hosts"]:
		for it in spec.get(key, []):
			if str((it as Dictionary).get("id", "")) == id:
				var d: Dictionary = (it as Dictionary).duplicate(true)
				d["_kind"] = "fixture" if key == "fixtures" else "host"
				return d
	return {}


## A dining room rebuilt for `seats` seats at tables of `per_table`.
static func set_dining(spec: Dictionary, seats: int, per_table: int) -> Dictionary:
	var s := normalize(spec)
	return _dining(str(s["name"]), seats, str(s["shell"]), per_table)


## The room's frame in the host prop's frame. The host is the whole prop.
static func host_offset_xf(spec: Dictionary) -> Transform3D:
	var s := normalize(spec)
	var yaw := deg_to_rad(float(s["host_yaw_deg"]))
	return Transform3D(Basis.from_euler(Vector3(0.0, yaw, 0.0)),
		Vector3(float(s["host_x"]), float(s["host_y"]), float(s["host_z"])))


## A fixture standing where default_stations already stands keeps that pose,
## face and side included, so the camp-kitchen preset string-matches it.
static func _pose_for(fix: Dictionary, emits: String, primary: bool) -> Dictionary:
	var pos := Vector3(float(fix["x"]), float(fix["y"]), float(fix["z"]))
	var base := MealJobPlan.default_stations()
	if base.has(emits):
		var bp: Vector3 = (base[emits] as Dictionary)["pos"]
		if bp.distance_to(pos) < 1e-4 and absf(float(fix.get("yaw_deg", 0.0))) < 0.01:
			var copy: Dictionary = (base[emits] as Dictionary).duplicate()
			if not primary:
				copy["primary"] = false
			return copy
	# The cook faces the fixture, whichever way it was turned.
	var dir := SpaceFixtureCatalog.facing(fix)
	var yaw := deg_to_rad(float(fix.get("yaw_deg", 0.0)))
	var pose := {"pos": pos, "face": Vector3(pos.x, 0.0, pos.z) + dir * 1.5,
		"side": (Basis(Vector3.UP, yaw) * Vector3.RIGHT).normalized()}
	if not primary:
		pose["primary"] = false
	return pose


## The stall or seat patch Match writes into the open spec. It does not
## touch a placed prop. Restroom stalls come from restroom_slots, shower
## stalls from shower_slots, dining seats from kitchen_seats.
static func match_counts(room_type: String, requirements: Dictionary) -> Dictionary:
	match room_type:
		"restroom":
			return {"stalls": clampi(int(requirements.get("restroom_slots", 1)), 1, ToiletBankBuilder.MAX_STALLS)}
		"shower":
			return {"stalls": clampi(int(requirements.get("shower_slots", 1)), 1, ShowerHouseBuilder.MAX_STALLS)}
		"dining":
			return {"seats": maxi(int(requirements.get("kitchen_seats", 1)), 1)}
		_:
			return {}


## Apply a match_counts patch to an open spec. Stall counts land in params.
## A dining seat count rebuilds the chair ring.
static func apply_match(spec: Dictionary, patch: Dictionary) -> Dictionary:
	var s := normalize(spec)
	if patch.has("stalls") and (str(s["type"]) == "shower" or str(s["type"]) == "restroom"):
		(s["params"] as Dictionary)["stalls"] = int(patch["stalls"])
		return normalize(s)
	if patch.has("seats") and str(s["type"]) == "dining":
		return _dining(str(s["name"]), int(patch["seats"]), str(s["shell"]),
			int((s["params"] as Dictionary).get("per_table", 6)))
	return s


## Shower or restroom params the existing builder resolves. Empty for a
## fixture room. layout is never "fixtures" in this phase, so the mesh
## prefers this dict over space_spec.
static func builder_spec(spec: Dictionary) -> Dictionary:
	var s := normalize(spec)
	if str(s["type"]) != "shower" and str(s["type"]) != "restroom":
		return {}
	return (s["params"] as Dictionary).duplicate(true)


## People the room should be sized for. A camp record's headcount wins when
## the point lies in that camp and the value is above 0. A festival lot
## whose camp record is 0 keeps its count on the lot assignment. Otherwise
## the nearest pop-driven habitat's live roster (its occupant count when
## the roster has not been stepped yet).
static func headcount_at(main: Node, xz: Vector2) -> int:
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader != null:
		var camps: Variant = loader.get("camp_areas")
		if camps != null and camps.has_method("area_at"):
			var cid := str(camps.call("area_at", xz))
			if not cid.is_empty() and camps.has_method("get_area"):
				var rec: Dictionary = camps.call("get_area", cid)
				var n := int(rec.get("headcount", 0))
				if n > 0:
					return n
		var place: Variant = loader.get("placement")
		if place != null and place.has_method("lot_at"):
			var lid := str(place.call("lot_at", xz))
			if not lid.is_empty():
				for lot in place.get("lots"):
					if str((lot as Dictionary).get("lot_id", "")) != lid:
						continue
					var ac: Dictionary = (lot as Dictionary).get("assigned_camp", {})
					var hn := int(ac.get("headcount", 0))
					if hn > 0:
						return hn
	return _nearest_roster(main, xz)


static func _nearest_roster(main: Node, xz: Vector2) -> int:
	var sgv := ServiceLocator.graph()
	if sgv == null or sgv.get("model") == null:
		return 0
	var best := 1.0e12
	var count := 0
	var bridge: Variant = sgv.call("npc_population_bridge") if sgv.has_method("npc_population_bridge") else null
	for item in GraphNesting.walk_items(sgv.model, "root"):
		var d: Dictionary = item
		if str(d.get("type", "")) != "processor":
			continue
		var specs: Dictionary = d.get("specs", {})
		if str(specs.get("role", "")) != "habitat" or not bool(specs.get("pop_driven", false)):
			continue
		var home := Vector2(float(specs.get("home_x", xz.x)), float(specs.get("home_z", xz.y)))
		if not specs.has("home_x"):
			var pid := str(specs.get("bound_prop_id", ""))
			if not pid.is_empty():
				var rec := PlacedPropService.get_prop_record(main, pid)
				if not rec.is_empty():
					home = Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
		var dist := home.distance_to(xz)
		if dist >= best:
			continue
		best = dist
		count = int(float(specs.get("occupants", 0.0)))
		var iid := str(d.get("id", ""))
		if bridge != null and (bridge as Object).get("_engines") is Dictionary:
			var engines: Dictionary = (bridge as Object).get("_engines")
			if engines.has(iid) and engines[iid] != null:
				var agents: Variant = (engines[iid] as Object).get("agents")
				if agents is Array:
					count = (agents as Array).size()
	return maxi(count, 0)


static func is_host_room(room_type: String) -> bool:
	return room_type in ["workshop", "recycling", "power", "server"]


## Model ids the Add list offers for this room. Crushers are not in it;
## `crusher_choices` is the recycling note list.
static func host_models(room_type: String) -> Array:
	match room_type:
		"workshop", "recycling":
			return MACHINE_HOSTS.duplicate()
		"power":
			return POWER_HOSTS.duplicate()
		"server":
			return SERVER_HOSTS.duplicate()
		_:
			return []


static func crusher_by_id(id: String) -> Dictionary:
	for row in CRUSHERS:
		if str((row as Dictionary)["id"]) == id:
			return (row as Dictionary).duplicate(true)
	return {}


## Append a machine or a crusher note. A machine the room's list does not
## offer is ignored. Returns the normalized spec.
static func add_host(spec: Dictionary, which: String) -> Dictionary:
	var s := normalize(spec)
	var room := str(s["type"])
	var entry := {}
	var crusher := crusher_by_id(which)
	if not crusher.is_empty():
		if room != "recycling":
			return s
		entry = {
			"id": str(crusher["id"]), "model_id": "", "graph_preset_id": str(crusher["graph_preset_id"]),
			"label": str(crusher["label"]), "serviceable": true,
		}
	elif which in host_models(room):
		var lib := ""
		if which == "ctrllab_unit":
			lib = "generic_mppt_150_50"
		elif which == "batterylab_bank":
			lib = "rack_48v_105"
		entry = {"id": "h%d" % (s["hosts"] as Array).size(), "model_id": which,
			"library_id": lib, "serviceable": true,
			"y": WALL_MOUNT_Y if which == "ctrllab_unit" else 0.0}
	else:
		return s
	var used := {}
	for h in s["hosts"]:
		used[str((h as Dictionary)["id"])] = true
	var n := 0
	var base := str(entry["id"])
	while used.has(str(entry["id"])):
		n += 1
		entry["id"] = "%s_%d" % [base, n]
	var size := host_size(entry)
	var boxes := item_boxes(s)
	var at := Vector3(0.0, 0.0, 0.4)
	var found := false
	for ring in 5:
		for step in 30:
			var sx := float((step + 1) / 2) * 0.5 * (1.0 if step % 2 == 0 else -1.0)
			var probe := {"centre": Vector3(sx, 0.0, -0.6 + float(ring) * 1.8), "size": size, "yaw": 0.0}
			var clear := true
			for other in boxes:
				if _boxes_overlap(probe, other):
					clear = false
					break
			if clear:
				at = probe["centre"]
				found = true
				break
		if found:
			break
	entry["x"] = at.x
	entry["z"] = at.z
	(s["hosts"] as Array).append(entry)
	return normalize(s)


## The child's frame in the room frame.
static func host_local(entry: Dictionary) -> Transform3D:
	var h := _normalize_host(entry)
	var yaw := deg_to_rad(float(h["yaw_deg"]))
	return Transform3D(Basis.from_euler(Vector3(0.0, yaw, 0.0)),
		Vector3(float(h["x"]), float(h["y"]), float(h["z"])))


## Doorway in the room frame. A shed's door is on +Z; an open room uses the
## same marker so a run still has an end.
static func door_point(spec: Dictionary) -> Vector3:
	var s := normalize(spec)
	var z := room_size(s).y * 0.5 if str(s["shell"]) == "shed" else 2.0
	return Vector3(0.0, 0.15, z)


## Designer-only runs. Not saved, not meshed in the world, not graph wires.
## One segment per port a fixture or a placed host uses, ending at the door.
static func runs(spec: Dictionary) -> Array:
	var s := normalize(spec)
	var door := door_point(s)
	var out: Array = []
	for f in s["fixtures"]:
		var fd: Dictionary = f
		var row := SpaceFixtureCatalog.row(str(fd["catalog"]))
		var at := SpaceFixtureCatalog.body_centre(fd) + Vector3(0.0, 0.05, 0.0)
		for u in row.get("uses", []):
			out.append({"from": str(fd["id"]), "to": "door", "kind": str(u), "a": at, "b": door})
	for h in s["hosts"]:
		var hd: Dictionary = h
		if str(hd["model_id"]).is_empty():
			continue
		var uses: Array = HOST_USES.get(str(hd["model_id"]), [])
		var at := Vector3(float(hd["x"]), float(hd["y"]), float(hd["z"]))
		for u in uses:
			out.append({"from": str(hd["id"]), "to": "door", "kind": str(u), "a": at, "b": door})
	return out


## Add extra_w onto a kitchen's watts once. A second call leaves both alone.
static func apply_kitchen_load(spec: Dictionary, watts: float) -> Dictionary:
	var s := normalize(spec)
	var extra := float(derive(s)["extra_w"])
	if bool(s["extra_w_applied"]):
		return {"spec": s, "watts": watts, "changed": false}
	s["extra_w_applied"] = true
	return {"spec": normalize(s), "watts": watts + extra, "changed": true}


static func save_library(path: String, designs: Array) -> bool:
	var rows: Array = []
	for d in designs:
		if not (d is Dictionary):
			continue
		var dd: Dictionary = d
		rows.append({
			"id": str(dd.get("id", "")),
			"name": str(dd.get("name", "")),
			"spec": normalize(dd.get("spec", {}) if dd.get("spec") is Dictionary else {}),
		})
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify({"version": VERSION, "designs": rows}))
	return true


static func load_library(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		return []
	var out: Array = []
	for d in (parsed as Dictionary).get("designs", []):
		if not (d is Dictionary):
			continue
		var dd: Dictionary = d
		out.append({
			"id": str(dd.get("id", "")),
			"name": str(dd.get("name", "")),
			"spec": normalize(dd.get("spec", {}) if dd.get("spec") is Dictionary else {}),
		})
	return out
