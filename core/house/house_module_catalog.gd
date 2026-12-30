class_name HouseModuleCatalog
extends RefCounted

## What the Furnish tool can put in a house besides the room fixtures:
## equipment that already has a designer (battery bank, inverter, network
## cabinet), a water heater (no model of its own: a one-fixture room prop),
## and the flat-pack furniture (beds, sofas, tables, chairs).
##
## Ordinary furniture and bathroom fixtures (HomeFurniture: beds, toilets,
## a shower, sofas, desks) are rows `hf_<kind>` in group `hf_<HomeFurniture
## group>`, drawn at a size the player can change (`furniture_spec.size`).
##
## Every row is {id, label, group, model_id, size [w, d, h] metres, wall
## (hangs on a wall at `mount_y`), tip, icon}. `size` is the footprint the
## plan draws; the placed model is the real size. Equipment sizes are the
## Spaces designer's estimates (SpaceDesign.HOST_SIZES). Pure data except
## `flat_rows`, which asks FlatpackDesign for each piece's assembled size.

const GROUP_EQUIPMENT := "equipment"
const GROUP_FURNITURE := "furniture"

const ROWS: Array[Dictionary] = [
	{"id": "battery_bank", "label": "Battery bank", "group": "equipment",
		"model_id": "batterylab_bank", "library_id": "rack_48v_105", "size": [0.7, 0.9, 1.3],
		"wall": false, "icon": "battery",
		"tip": "A battery bank. It joins the graph as a battery."},
	{"id": "controller", "label": "Inverter", "group": "equipment",
		"model_id": "ctrllab_unit", "library_id": "generic_mppt_150_50", "size": [0.6, 0.35, 1.5],
		"wall": true, "mount_y": 1.1, "icon": "zap",
		"tip": "A charge controller and inverter, hung on a wall. It joins the graph."},
	{"id": "net_cabinet", "label": "Network cabinet", "group": "equipment",
		"model_id": "netlab_cabinet", "size": [0.7, 0.5, 1.7],
		"wall": false, "icon": "network",
		"tip": "A comms cabinet with a switch in it. It joins the graph."},
	{"id": "water_heater", "label": "Water heater", "group": "equipment",
		"model_id": "space_room", "fixture": "water_heater", "size": [0.55, 0.55, 1.5],
		"wall": false, "icon": "flame", "graph_preset": "Water Heater",
		"tip": "An electric tank, 4500 W. It joins the graph as a water heater."},
	{"id": "furnace", "label": "Furnace", "group": "equipment",
		"model_id": "space_room", "fixture": "furnace", "size": [0.5, 0.74, 1.15],
		"wall": false, "icon": "flame",
		"tip": "A gas furnace. Its blower needs a 15 A circuit and it needs gas: with either one off, no heat."},
]

## The flat-pack designs offered as furniture: [preset id, label].
const FLAT_PICKS: Array = [
	["daybed", "Daybed"], ["loveseat", "Loveseat"], ["table", "Table"],
	["chair", "Chair"], ["bench", "Bench"], ["coffee", "Coffee table"],
]

static var _flat_cache: Dictionary = {}


static func row(id: String) -> Dictionary:
	for r in ROWS:
		if str(r["id"]) == id:
			return r
	if id.begins_with("flat_"):
		for r in flat_rows():
			if str((r as Dictionary)["id"]) == id:
				return r
	if id.begins_with("hf_"):
		return home_row(HomeFurniture.kind_of_module(id))
	if id.begins_with(FIXTURE_PREFIX):
		return fixture_row(id.substr(FIXTURE_PREFIX.length()))
	return {}


## A room fixture (a fridge, a stove, a chair) standing on its own, outside a room of
## its kind: a one-fixture room prop, like the water heater. `fx_<catalog id>`.
const FIXTURE_PREFIX := "fx_"


static func fixture_module_id(catalog: String) -> String:
	return FIXTURE_PREFIX + catalog


static func fixture_row(catalog: String) -> Dictionary:
	var fr := SpaceFixtureCatalog.row(catalog)
	if fr.is_empty():
		return {}
	return {"id": fixture_module_id(catalog), "label": str(fr["label"]), "group": "fixture",
		"model_id": "space_room", "fixture": catalog, "size": (fr["size"] as Array).duplicate(),
		"wall": false, "icon": str(fr.get("icon", "box")), "tip": str(fr.get("tip", "")),
		"resizable": not SpaceFixtureCatalog.resizable_of(catalog).is_empty()}


## A HomeFurniture kind as a module row ({} when unknown).
static func home_row(kind: String) -> Dictionary:
	var hr := HomeFurniture.row(kind)
	if hr.is_empty():
		return {}
	return {"id": HomeFurniture.module_id(kind), "label": str(hr["label"]),
		"group": "hf_%s" % str(hr["group"]), "model_id": HomeFurniture.MODEL_ID, "kind": kind,
		"size": (hr["size"] as Array).duplicate(), "wall": false, "icon": str(hr.get("icon", "box")),
		"tip": str(hr.get("tip", "")), "resizable": true}


## Every HomeFurniture kind in one HomeFurniture group, as module rows.
static func home_rows(group: String) -> Array:
	var out: Array = []
	for hr in HomeFurniture.rows_in(group):
		out.append(home_row(str((hr as Dictionary)["id"])))
	return out


static func ids() -> Array:
	var out: Array = []
	for r in ROWS:
		out.append(str(r["id"]))
	for r in flat_rows():
		out.append(str((r as Dictionary)["id"]))
	for k in HomeFurniture.kinds():
		out.append(HomeFurniture.module_id(str(k)))
	return out


## [width, depth] on the floor.
static func size_of(id: String) -> Vector2:
	var s: Array = row(id).get("size", [0.6, 0.6, 0.6])
	return Vector2(float(s[0]), float(s[1]))


static func height_of(id: String) -> float:
	var s: Array = row(id).get("size", [0.6, 0.6, 0.6])
	return float(s[2])


## Flat-pack furniture as rows. The size is the design's assembled box in its
## default pose (inches to metres), so a plan outline matches the model.
static func flat_rows() -> Array:
	var out: Array = []
	for pick in FLAT_PICKS:
		var pid := str(pick[0])
		if not _flat_cache.has(pid):
			var preset := FlatpackPresets.builtin(pid)
			var spec: Dictionary = preset.get("spec", {}) as Dictionary
			if spec.is_empty():
				continue
			var d := FlatpackDesign.solve(spec)
			var sz: Vector3 = d.get("size", Vector3(48, 30, 24))
			_flat_cache[pid] = {"id": "flat_%s" % pid, "label": str(pick[1]), "group": GROUP_FURNITURE,
				"model_id": "flatpack_furniture", "preset": pid,
				"size": [snappedf(sz.x * 0.0254, 0.01), snappedf(sz.z * 0.0254, 0.01), snappedf(sz.y * 0.0254, 0.01)],
				"wall": false, "icon": "package",
				"tip": "A flat-pack %s. People sit or lie on it." % str(pick[1]).to_lower()}
		out.append(_flat_cache[pid])
	return out


## Every module row, equipment first.
static func all_rows() -> Array:
	var out: Array = []
	for r in ROWS:
		out.append(r)
	out.append_array(flat_rows())
	for g in HomeFurniture.GROUPS:
		out.append_array(home_rows(str(g[0])))
	return out


## The record keys a placed module needs, apart from where it stands: its
## own spec key, so the model builds what the row says (the same keys the
## Spaces designer's hosts use).
static func record_extra(id: String) -> Dictionary:
	var r := row(id)
	if r.is_empty():
		return {}
	var model_id := str(r["model_id"])
	match model_id:
		"batterylab_bank", "ctrllab_unit", "netlab_cabinet":
			return SpaceHosts._record_extra({"model_id": model_id, "id": "hm_%s" % id,
				"library_id": str(r.get("library_id", "")), "params": {}})
		"space_room":
			# the BODY at the prop's own point (a kitchen fixture's record is the cook's spot)
			var fid := "fx_%s" % str(r["fixture"])
			return {"space_spec": SpaceDesign.set_item_pose(SpaceDesign.normalize({"type": "utility", "shell": "none",
				"name": str(r["label"]),
				"fixtures": [{"id": fid, "catalog": str(r["fixture"]), "x": 0.0, "z": 0.0}]}), fid, 0.0, 0.0, 0.0)}
		HomeFurniture.MODEL_ID:
			var k := str(r.get("kind", ""))
			return {HomeFurniture.KEY: HomeFurniture.resolve({"kind": k}), "collision_enabled": true}
		"flatpack_furniture":
			var preset := FlatpackPresets.builtin(str(r.get("preset", "")))
			return {"flatpack_spec": FlatpackSpec.to_json_safe(preset.get("spec", {}) as Dictionary),
				"collision_enabled": true}
	return {}
