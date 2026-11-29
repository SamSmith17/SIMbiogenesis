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
const PORT_IDS: Array[String] = ["power_in", "water_in", "waste_out"]
const PORT_KINDS: Dictionary = {"power_in": "power", "water_in": "water", "waste_out": "waste"}

## Shown in the kitchen designer. The two-prep preset is a test fixture.
const GALLERY_IDS: Array[String] = ["camp_kitchen"]

const GALLERY_BY_TYPE: Dictionary = {
	"kitchen": ["camp_kitchen"],
	"dining": ["dining_4"],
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
			return _dining("Dining for four", 4, "none")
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
				_host("ctl", "ctrllab_unit", -1.2, "generic_mppt_150_50"),
				_host("bank", "batterylab_bank", 1.2, "rack_48v_105"),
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
		fixtures.append(_fixture("fx_prep2", "counter_prep", prep + Vector3(-1.6, 0.0, 0.0)))
	return normalize({
		"version": VERSION, "type": "kitchen", "shell": "none", "name": name,
		"fixtures": fixtures, "hosts": [],
	})


static func _dining(name: String, seats: int, shell: String) -> Dictionary:
	var n := maxi(seats, 1)
	var fixtures: Array = []
	for i in n:
		var ang := TAU * float(i) / float(n)
		var at := Vector3(sin(ang) * 0.9, 0.0, cos(ang) * 0.9)
		var yaw := rad_to_deg(atan2(-sin(ang), -cos(ang)))
		var fx := _fixture("seat_%d" % i, "chair", at)
		fx["yaw_deg"] = yaw
		fixtures.append(fx)
	return normalize({
		"version": VERSION, "type": "dining", "shell": shell, "name": name,
		"params": {"seats": n}, "fixtures": fixtures, "hosts": [],
	})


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


static func _host(id: String, model_id: String, x: float, library_id: String) -> Dictionary:
	return {
		"id": id, "model_id": model_id, "graph_preset_id": "", "library_id": library_id,
		"prop_id": "", "x": x, "y": 0.0, "z": 0.0, "yaw_deg": 0.0,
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
		fixtures.append({
			"id": str(fd.get("id", "fx%d" % fixtures.size())),
			"catalog": str(fd.get("catalog", "")),
			"x": float(fd.get("x", 0.0)),
			"y": float(fd.get("y", 0.0)),
			"z": float(fd.get("z", 0.0)),
			"yaw_deg": float(fd.get("yaw_deg", 0.0)),
			"params": params,
			"serviceable": bool(fd.get("serviceable", false)),
		})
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
			seats.append({
				"pos": Vector3(float(fd["x"]), 0.45, float(fd["z"])),
				"yaw": deg_to_rad(float(fd["yaw_deg"])),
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
		if bp.distance_to(pos) < 1e-4:
			var copy: Dictionary = (base[emits] as Dictionary).duplicate()
			if not primary:
				copy["primary"] = false
			return copy
	var face := Vector3(pos.x, 0.0, MealJobPlan.COUNTER_Z - 1.0)
	if emits == "serve":
		face = Vector3(pos.x, 0.0, MealJobPlan.SERVER_Z + 1.0)
	var pose := {"pos": pos, "face": face, "side": Vector3.RIGHT}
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
		return _dining(str(s["name"]), int(patch["seats"]), str(s["shell"]))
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
			"library_id": lib, "serviceable": true}
	else:
		return s
	var n := (s["hosts"] as Array).size()
	entry["x"] = -1.6 + float(n) * 1.4
	entry["z"] = 0.4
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
	var z := SpaceRoomBuilder.SHED_D * 0.5 if str(s["shell"]) == "shed" else 2.0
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
		var at := Vector3(float(fd["x"]), float(fd["y"]), float(fd["z"]))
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
