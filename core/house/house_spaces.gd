class_name HouseSpaces
extends RefCounted

## A placed house's rooms as spaces, and the furniture and modules mounted in it
## (F-043 Phase 6). The scene half of HouseRooms.
##
## Every named room of a kind that is a space (kitchen, dining, bathroom,
## bedroom) or holds fixtures (laundry) gets ONE `space_room` prop:
##   space_spec: shell "host", host_prop_id = the house, the room's catalog
##               fixtures;
##   mount_host: owned by the house, at the room's stand-on point and its
##               storey's floor height;
##   house_room: "<storey>:<tag id>".
## The prop is registered as the room's space(s): the SpaceRegistry holds
## {kind: prop, prop_id}, with the room's own point as the anchor, so people
## walk to the room even after it is reshaped. The plan tag stores
## `space_prop_id`. A ZONE (a space drawn inside a room, no walls) is a room here:
## a kitchen zone in an open-plan living room gets its own kitchen prop.
##
## Equipment and furniture (a battery bank, an inverter, a network cabinet, a
## water heater, flat-pack beds and tables) are props mounted owned on the
## house at the storey's height (a wall unit at its hanging height), carrying
## `house_module` = the HouseModuleCatalog id. Their graph nodes come from
## PlacedPropService._after_place as for any placed prop. Everything follows
## the house when it moves and goes with it when it is deleted.

const KEY_ROOM := "house_room"
const KEY_MODULE := "house_module"
const NO_ROLE_WORDS := ["", "dining", "shower"]


# --- reading ---------------------------------------------------------------------

static func house_doc(main: Node, house_id: String) -> Dictionary:
	var rec := PlacedPropService.get_prop_record(main, house_id)
	var bs: Variant = rec.get("building_spec")
	if not (bs is Dictionary) or not HouseSync.has_plan(bs as Dictionary):
		return {}
	return HouseDoc.normalize(((bs as Dictionary)["plan"] as Dictionary).duplicate(true))


## The frame the house's plan stands in (storey 0's floor at y = 0).
static func house_frame(main: Node, hrec: Dictionary) -> Transform3D:
	var bs: Variant = hrec.get("building_spec")
	return HouseInteriorBuilder.plan_xf(PlacedPropHosts.record_frame(main, hrec), bs as Dictionary if bs is Dictionary else {})


static func children(main: Node, house_id: String) -> Array:
	var layer := PlacedPropService._layer_for_main(main)
	if layer == null:
		return []
	return PlacedPropHosts.children_of(layer, house_id)


## Room key -> the room prop's record.
static func room_props(main: Node, house_id: String) -> Dictionary:
	var out := {}
	for rec: Dictionary in children(main, house_id):
		var k := str(rec.get(KEY_ROOM, ""))
		if k != "":
			out[k] = rec
	return out


## The module props: [record].
static func module_props(main: Node, house_id: String) -> Array:
	var out: Array = []
	for rec: Dictionary in children(main, house_id):
		if str(rec.get(KEY_MODULE, "")) != "":
			out.append(rec)
	return out


## The room prop's plan point (where its frame stands in the house).
static func prop_origin(rec: Dictionary) -> Vector2:
	var link := PlacedPropHosts.link_of(rec)
	if not (link.get("local") is Array):
		return Vector2.ZERO
	return HouseRooms.plan_pose(PlacedPropHosts.xf_from_array(link["local"]))["p"]


## Room key -> its space_spec (for HouseRooms.checks).
static func room_specs(main: Node, house_id: String) -> Dictionary:
	var out := {}
	var rp := room_props(main, house_id)
	for k: String in rp:
		var sp: Variant = (rp[k] as Dictionary).get("space_spec")
		if sp is Dictionary:
			out[k] = sp
	return out


## Every piece of furniture and equipment in the house as plan items.
static func items(main: Node, house_id: String, doc: Dictionary) -> Array:
	var out: Array = []
	for rec: Dictionary in children(main, house_id):
		var link := PlacedPropHosts.link_of(rec)
		if not (link.get("local") is Array):
			continue
		var pose := HouseRooms.plan_pose(PlacedPropHosts.xf_from_array(link["local"]))
		var key := str(rec.get(KEY_ROOM, ""))
		if key != "":
			var si := HouseRooms.storey_of_key(key)
			var spec := SpaceDesign.normalize(rec.get("space_spec", {}) as Dictionary if rec.get("space_spec") is Dictionary else {})
			for f in spec["fixtures"]:
				out.append(HouseRooms.fixture_item(key, str(rec["id"]), pose["p"], si, f))
			continue
		var mid := str(rec.get(KEY_MODULE, ""))
		if mid != "":
			var row := HouseModuleCatalog.row(mid)
			if row.is_empty():
				continue
			var s3 := Vector3.ZERO
			if rec.get(HomeFurniture.KEY) is Dictionary:
				s3 = HomeFurniture.size_of(rec[HomeFurniture.KEY] as Dictionary)
			var fcat := str(row.get("fixture", ""))
			if fcat != "":
				s3 = SpaceFixtureCatalog.size_for(_own_fixture(rec, fcat))
			var mit := HouseRooms.module_item(str(rec["id"]), mid, str(row["label"]),
				HouseRooms.storey_at_y(doc, float(pose["y"])), pose["p"], float(pose["yaw"]), bool(row.get("wall", false)), s3)
			if rec.get(HomeFurniture.KEY) is Dictionary:
				mit["furniture_spec"] = HomeFurniture.resolve(rec[HomeFurniture.KEY] as Dictionary)
			if fcat != "":
				mit["catalog"] = fcat          # its size ranges are the catalog row's
				mit["back"] = HouseRooms.back_local(fcat)
			out.append(mit)
	return out


# --- rooms -> props -----------------------------------------------------------------

## Brings the house's room props in line with its plan: one for every room
## that is a space or takes fixtures, none for the rest. Tags every room's
## spaces. `doc` is the plan to use (the designer's, which may be a step ahead
## of the record's); empty = the record's. Writes `space_prop_id` into the
## record's plan tags. -> {created, removed, moved, tags {room key: prop id}}.
static func sync(main: Node, house_id: String, doc_in: Dictionary = {}) -> Dictionary:
	var out := {"created": [], "removed": [], "moved": 0, "tags": {}}
	var layer := PlacedPropService._layer_for_main(main)
	if layer == null or house_id.is_empty():
		return out
	var hrec := layer.find_by_id(house_id)
	if hrec.is_empty():
		return out
	var doc := doc_in if not doc_in.is_empty() else house_doc(main, house_id)
	if doc.is_empty():
		return out
	var wanted := {}
	for r: Dictionary in HouseRooms.space_rooms(doc):
		wanted[str(r["key"])] = r
	var have := room_props(main, house_id)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	# Props of rooms that are gone, retyped to something else, or of another kind.
	var gone: Array = []
	for key: String in have:
		var rec: Dictionary = have[key]
		var keep := wanted.has(key)
		if keep:
			var sp: Dictionary = rec.get("space_spec", {}) as Dictionary if rec.get("space_spec") is Dictionary else {}
			keep = str(sp.get("type", "")) == HouseRooms.spec_type(str((wanted[key] as Dictionary)["type"]))
		if not keep:
			gone.append(str(rec["id"]))
	for i in gone.size():
		_untag(main, str(gone[i]))
		if loader != null and loader.has_method("delete_prop_by_id"):
			loader.call("delete_prop_by_id", str(gone[i]), i == gone.size() - 1)
		out["removed"].append(str(gone[i]))
	if not gone.is_empty():
		have = room_props(main, house_id)
		hrec = layer.find_by_id(house_id)
	var host_xf := house_frame(main, hrec)
	for key: String in wanted:
		var r: Dictionary = wanted[key]
		var si := int(r["storey"])
		if have.has(key):
			var rec2: Dictionary = have[key]
			var spec := SpaceDesign.normalize(rec2.get("space_spec", {}) as Dictionary if rec2.get("space_spec") is Dictionary else {})
			if str(spec["name"]) != str(r["name"]):
				spec["name"] = str(r["name"])
				PlacedPropService.update_prop_record(main, str(rec2["id"]), {"space_spec": spec}, false)
			_tag_spaces(main, str(rec2["id"]), r, prop_origin(rec2), spec)
			out["tags"][key] = str(rec2["id"])
			continue
		var origin: Vector2 = r["point"]
		var spec2 := SpaceDesign.normalize({"type": HouseRooms.spec_type(str(r["type"])), "shell": "host",
			"name": str(r["name"]), "host_prop_id": house_id, "host_x": origin.x,
			"host_y": HouseDoc.storey_y(doc, si), "host_z": origin.y, "host_yaw_deg": 0.0})
		var world := host_xf * HouseRooms.local_frame(doc, si, origin, 0.0)
		var extra := PlacedPropHosts.child_patch(main, {"model_id": SpaceRoomBuilder.MODEL_ID}, world)
		extra["space_spec"] = spec2
		extra[KEY_ROOM] = key
		extra["collision_enabled"] = true
		var res: Dictionary = PlacedPropService.place_model_at_xz(main, SpaceRoomBuilder.MODEL_ID,
			float(extra["x"]), float(extra["z"]), extra)
		if not bool(res.get("ok", false)):
			continue
		var pid := str(res["prop_id"])
		PlacedPropHosts.attach(main, pid, house_id, true)
		_tag_spaces(main, pid, r, origin, spec2)
		out["tags"][key] = pid
		out["created"].append(pid)
	_write_tag_ids(main, house_id, out["tags"])
	return out


## The plan's tags remember their room prop (`space_prop_id`).
static func _write_tag_ids(main: Node, house_id: String, tags: Dictionary) -> void:
	var rec := PlacedPropService.get_prop_record(main, house_id)
	var bs: Variant = rec.get("building_spec")
	if not (bs is Dictionary) or not HouseSync.has_plan(bs as Dictionary):
		return
	var spec: Dictionary = (bs as Dictionary).duplicate(true)
	var changed := false
	var storeys: Array = (spec["plan"] as Dictionary)["storeys"]
	for si in storeys.size():
		for t_v in ((storeys[si] as Dictionary).get("tags", []) as Array) + ((storeys[si] as Dictionary).get("zones", []) as Array):
			var t: Dictionary = t_v
			var k := HouseRooms.key_of(si, str(t.get("id", "")))
			var want := str(tags.get(k, ""))
			if str(t.get("space_prop_id", "")) != want:
				if want == "":
					t.erase("space_prop_id")
				else:
					t["space_prop_id"] = want
				changed = true
	if changed:
		PlacedPropService.update_prop_record(main, house_id, {"building_spec": spec}, false)


## Registers the room prop as the room's spaces and drops the roles it no
## longer has.
static func _tag_spaces(main: Node, prop_id: String, room: Dictionary, origin: Vector2, spec: Dictionary) -> void:
	var defs := HouseRooms.space_defs(str(room["type"]))
	var anchor := (room["point"] as Vector2) - origin
	var live := {}
	for d: Dictionary in defs:
		var role := str(d["role"])
		live[role] = true
		var target := {"kind": "prop", "prop_id": prop_id, "anchor": [snappedf(anchor.x, 0.001), snappedf(anchor.y, 0.001)]}
		if role != "":
			target["role"] = role
		var nm := str(room["name"])
		var label := nm if nm != "" else str(d["label"])
		if defs.size() > 1:
			label = "%s %s" % [nm if nm != "" else "Bathroom", str(d["label"]).to_lower()]
		PlacedPropService._tag_target(main, target, str(d["space_type"]), _capacity(str(d["space_type"]), spec), label)
	for role: String in NO_ROLE_WORDS:
		if live.has(role):
			continue
		var t2 := {"kind": "prop", "prop_id": prop_id}
		if role != "":
			t2["role"] = role
		PlacedPropService._tag_target(main, t2, "", 0, "")


static func _capacity(space_type: String, spec: Dictionary) -> int:
	match space_type:
		"kitchen":
			return SpaceRegistry.CAPACITY_AUTO
		"dining":
			return maxi((SpaceDesign.derive(spec)["seats"] as Array).size(), 1)
		"sleep":
			return HouseRooms.SLEEPERS
	return 1


## Takes every space of a prop out of the registry.
static func _untag(main: Node, prop_id: String) -> void:
	for role: String in NO_ROLE_WORDS:
		var t := {"kind": "prop", "prop_id": prop_id}
		if role != "":
			t["role"] = role
		PlacedPropService._tag_target(main, t, "", 0, "")


# --- furniture -----------------------------------------------------------------------

static func _err(text: String) -> Dictionary:
	return {"ok": false, "error": text}


## A catalog fixture (a counter, a fridge, a chair) in the room at `centre`.
static func place_fixture(main: Node, house_id: String, doc: Dictionary, catalog: String,
		centre: Vector2, yaw_deg: float, storey: int) -> Dictionary:
	var room := HouseRooms.room_at(doc, storey, centre)
	if room.is_empty():
		# an unnamed room, or open floor: a piece of its own
		if SpaceFixtureCatalog.row(catalog).is_empty():
			return _err("That is not something the room can hold")
		return place_module(main, house_id, doc, HouseModuleCatalog.fixture_module_id(catalog), centre, yaw_deg, storey)
	var rtype := str(room["type"])
	var ftype := HouseRooms.fixture_type(rtype)
	var row := SpaceFixtureCatalog.row(catalog)
	if row.is_empty():
		return _err("That is not something the room can hold")
	if ftype == "" or str(row["type"]) != ftype:
		# Not a room of its kind (a fridge in the living room): it stands as a piece of its own.
		return place_module(main, house_id, doc, HouseModuleCatalog.fixture_module_id(catalog), centre, yaw_deg, storey)
	var key := str(room["key"])
	var rp := room_props(main, house_id)
	if not rp.has(key):
		sync(main, house_id, doc)
		rp = room_props(main, house_id)
	if not rp.has(key):
		return _err("The room could not be made")
	var rec: Dictionary = rp[key]
	var spec := SpaceDesign.normalize(rec.get("space_spec", {}) as Dictionary if rec.get("space_spec") is Dictionary else {})
	var res := HouseRooms.add_fixture_at(spec, catalog, prop_origin(rec), centre, yaw_deg)
	if str(res["id"]) == "":
		return _err("That could not be added")
	PlacedPropService.update_prop_record(main, str(rec["id"]), {"space_spec": res["spec"]}, true)
	sync(main, house_id, doc)
	return {"ok": true, "uid": "%s/%s" % [str(rec["id"]), str(res["id"])], "room_prop": str(rec["id"]),
		"fixture": str(res["id"]), "room_key": key}


## A piece of equipment or furniture on the house at `centre` on `storey`.
## `extra_over` is laid over the row's record keys (a furniture piece's own
## `furniture_spec`, its size).
static func place_module(main: Node, house_id: String, doc: Dictionary, module_id: String,
		centre: Vector2, yaw_deg: float, storey: int, extra_over: Dictionary = {}) -> Dictionary:
	var row := HouseModuleCatalog.row(module_id)
	if row.is_empty():
		return _err("That is not on the list")
	var up := float(row.get("mount_y", 0.0)) if bool(row.get("wall", false)) else 0.0
	return _place_module_local(main, house_id, module_id, HouseRooms.local_frame(doc, storey, centre, yaw_deg, up),
		extra_over)


## Puts a module on the house at a frame given in the house's own frame.
static func _place_module_local(main: Node, house_id: String, module_id: String, local: Transform3D,
		extra_over: Dictionary = {}) -> Dictionary:
	var row := HouseModuleCatalog.row(module_id)
	if row.is_empty():
		return _err("That is not on the list")
	var hrec := PlacedPropService.get_prop_record(main, house_id)
	if hrec.is_empty():
		return _err("The house is not placed")
	var world := house_frame(main, hrec) * local
	var model_id := str(row["model_id"])
	var extra := PlacedPropHosts.child_patch(main, {"model_id": model_id}, world)
	extra.merge(HouseModuleCatalog.record_extra(module_id), true)
	extra.merge(extra_over, true)
	extra[KEY_MODULE] = module_id
	extra["collision_enabled"] = true
	var res: Dictionary = PlacedPropService.place_model_at_xz(main, model_id, float(extra["x"]), float(extra["z"]), extra)
	if not bool(res.get("ok", false)):
		return _err("It could not be placed")
	var pid := str(res["prop_id"])
	PlacedPropHosts.attach(main, pid, house_id, true)
	if str(row.get("graph_preset", "")) != "":
		seed_graph(main, pid, row)
	return {"ok": true, "uid": pid, "prop_id": pid}


## The graph node of a module that no builder seeds (the water heater): its
## library preset, bound to the prop.
static func seed_graph(main: Node, prop_id: String, row: Dictionary) -> String:
	var rec := PlacedPropService.get_prop_record(main, prop_id)
	if rec.is_empty() or not str(rec.get("graph_item_id", "")).is_empty():
		return str(rec.get("graph_item_id", ""))
	var preset := ComponentPresets.find_preset_by_label(str(row.get("graph_preset", "")))
	if preset.is_empty():
		return ""
	var gid: String = PlacedPropService._create_bound_graph_node(main, prop_id, {
		"node_type": str(preset.get("type", "processor")), "width": float(preset.get("width", 130.0)),
		"height": float(preset.get("height", 120.0)), "specs": (preset.get("specs", {}) as Dictionary).duplicate(true)})
	if not gid.is_empty():
		PlacedPropService.update_prop_record(main, prop_id, {"graph_item_id": gid}, false)
	return gid


## Moves or turns one item. A room fixture carried out of its room becomes a piece of
## its own there (and one of a room's kind carried into such a room joins it): the
## result then has `uid`, the piece's new name.
static func move_item(main: Node, house_id: String, doc: Dictionary, item: Dictionary,
		centre: Vector2, yaw_deg: float) -> Dictionary:
	var si := int(item["storey"])
	if str(item["kind"]) == "fixture":
		var room := HouseRooms.room_at(doc, si, centre)
		if room.is_empty() or str(room["key"]) != str(item["room_key"]):
			return _rehome(main, house_id, doc, item, centre, yaw_deg, si)
		var rec := PlacedPropService.get_prop_record(main, str(item["room_prop"]))
		if rec.is_empty():
			return _err("That room is gone")
		var spec := HouseRooms.move_fixture_to(rec.get("space_spec", {}) as Dictionary, str(item["id"]),
			prop_origin(rec), centre, yaw_deg)
		PlacedPropService.update_prop_record(main, str(rec["id"]), {"space_spec": spec}, true)
		return {"ok": true}
	var rec2 := PlacedPropService.get_prop_record(main, str(item["id"]))
	var hrec := PlacedPropService.get_prop_record(main, house_id)
	if rec2.is_empty() or hrec.is_empty():
		return _err("That is gone")
	var row := HouseModuleCatalog.row(str(item["module"]))
	# a loose stove carried into a kitchen joins the kitchen
	if str(item["module"]).begins_with(HouseModuleCatalog.FIXTURE_PREFIX) and str(row.get("fixture", "")) != "":
		var room2 := HouseRooms.room_at(doc, si, centre)
		var frow := SpaceFixtureCatalog.row(str(row["fixture"]))
		if not room2.is_empty() and HouseRooms.fixture_type(str(room2["type"])) == str(frow.get("type", "?")):
			return _rehome(main, house_id, doc, item, centre, yaw_deg, si)
	var up := float(row.get("mount_y", 0.0)) if bool(row.get("wall", false)) else 0.0
	var world := house_frame(main, hrec) * HouseRooms.local_frame(doc, si, centre, yaw_deg, up)
	PlacedPropService.update_prop_record(main, str(rec2["id"]), PlacedPropHosts.child_patch(main, rec2, world), true)
	PlacedPropHosts.attach(main, str(rec2["id"]), house_id, true)
	return {"ok": true}


## A fixture record of a one-fixture prop (a loose fridge, the water heater).
static func _own_fixture(rec: Dictionary, catalog: String) -> Dictionary:
	var sp: Variant = rec.get("space_spec")
	if sp is Dictionary:
		for f in (sp as Dictionary).get("fixtures", []):
			if f is Dictionary and str((f as Dictionary).get("catalog", "")) == catalog:
				return f
	return {"catalog": catalog}


## Takes a piece out of where it is recorded and puts it down again at `centre`, keeping
## its size: a room's fixture <-> a piece of its own. -> place result (+ `moved_uid`).
static func _rehome(main: Node, house_id: String, doc: Dictionary, item: Dictionary,
		centre: Vector2, yaw_deg: float, storey: int) -> Dictionary:
	var cat := str(item.get("catalog", ""))
	if SpaceFixtureCatalog.row(cat).is_empty():
		return _err("That cannot be moved there")
	var size: Vector2 = item.get("size", Vector2.ZERO)
	var h := float(item.get("height", -1.0))
	var res := place_fixture(main, house_id, doc, cat, centre, yaw_deg, storey)
	if not bool(res.get("ok", false)):
		return res
	remove_item(main, house_id, item, doc)
	if not SpaceFixtureCatalog.resizable_of(cat).is_empty() and size.x > 0.0:
		for it2: Dictionary in items(main, house_id, doc):
			if str(it2["uid"]) == str(res["uid"]):
				resize_item(main, house_id, doc, it2, size, centre, h)
				break
	res["moved_uid"] = str(res["uid"])
	return res


## Resizes a fixture whose catalog row allows it (counters, tables, a bench, a
## clothes line) to `size` (w, d), clamped, with its body's middle at `centre`
## (plan). A fixture stays in its own room record. -> {ok, size} or {ok false, error}.
static func resize_item(main: Node, house_id: String, doc: Dictionary, item: Dictionary,
		size: Vector2, centre: Vector2, height: float = -1.0) -> Dictionary:
	if str(item.get("kind", "")) == "module":
		return _resize_module(main, house_id, doc, item, size, centre, height)
	if str(item.get("kind", "")) != "fixture":
		return _err("That keeps its size")
	var cat := str(item.get("catalog", ""))
	if SpaceFixtureCatalog.resizable_of(cat).is_empty():
		return _err("That keeps its size")
	var rec := PlacedPropService.get_prop_record(main, str(item.get("room_prop", "")))
	if rec.is_empty():
		return _err("That room is gone")
	var spec: Dictionary = rec.get("space_spec", {}) as Dictionary if rec.get("space_spec") is Dictionary else {}
	spec = SpaceDesign.set_item_size(spec, str(item["id"]), Vector3(size.x, size.y, height))
	spec = HouseRooms.move_fixture_to(spec, str(item["id"]), prop_origin(rec), centre, float(item.get("yaw", 0.0)))
	PlacedPropService.update_prop_record(main, str(rec["id"]), {"space_spec": spec}, true)
	var fsz := SpaceFixtureCatalog.size_for(SpaceDesign.item_by_id(spec, str(item["id"])))
	return {"ok": true, "size": Vector2(fsz.x, fsz.y), "height": fsz.z}


## A HomeFurniture piece to `size` (w, d) and `height` (< 0 = as it is),
## clamped to its kind's range, its middle at `centre`.
static func _resize_module(main: Node, house_id: String, doc: Dictionary, item: Dictionary,
		size: Vector2, centre: Vector2, height: float) -> Dictionary:
	var rec := PlacedPropService.get_prop_record(main, str(item.get("id", "")))
	if rec.is_empty():
		return _err("That is gone")
	var frow := HouseModuleCatalog.row(str(item.get("module", "")))
	var fcat := str(frow.get("fixture", ""))
	if fcat != "" and rec.get("space_spec") is Dictionary:
		if SpaceFixtureCatalog.resizable_of(fcat).is_empty():
			return _err("That keeps its size")
		var fid := str(_own_fixture(rec, fcat).get("id", "fx_%s" % fcat))
		var fspec := SpaceDesign.set_item_size(rec["space_spec"] as Dictionary, fid, Vector3(size.x, size.y, height))
		fspec = SpaceDesign.set_item_pose(fspec, fid, 0.0, 0.0, 0.0)
		var fpatch := {"space_spec": fspec}
		var hrec0 := PlacedPropService.get_prop_record(main, house_id)
		if not hrec0.is_empty():
			var world0 := house_frame(main, hrec0) * HouseRooms.local_frame(doc, int(item.get("storey", 0)), centre,
				float(item.get("yaw", 0.0)), 0.0)
			fpatch.merge(PlacedPropHosts.child_patch(main, rec, world0), true)
		PlacedPropService.update_prop_record(main, str(rec["id"]), fpatch, true)
		PlacedPropHosts.attach(main, str(rec["id"]), house_id, true)
		var fsz := SpaceFixtureCatalog.size_for(SpaceDesign.item_by_id(fspec, fid))
		return {"ok": true, "size": Vector2(fsz.x, fsz.y), "height": fsz.z}
	if not (rec.get(HomeFurniture.KEY) is Dictionary):
		return _err("That keeps its size")
	var spec := HomeFurniture.resolve(rec[HomeFurniture.KEY] as Dictionary)
	var cur := HomeFurniture.size_of(spec)
	var want := Vector3(size.x if size.x > 0.0 else cur.x, size.y if size.y > 0.0 else cur.y,
		height if height > 0.0 else cur.z)
	spec["size"] = [want.x, want.y, want.z]
	spec = HomeFurniture.resolve(spec)
	var patch := {HomeFurniture.KEY: spec}
	var hrec := PlacedPropService.get_prop_record(main, house_id)
	if not hrec.is_empty():
		var si := int(item.get("storey", 0))
		var world := house_frame(main, hrec) * HouseRooms.local_frame(doc, si, centre,
			float(item.get("yaw", 0.0)), 0.0)
		patch.merge(PlacedPropHosts.child_patch(main, rec, world), true)
	PlacedPropService.update_prop_record(main, str(rec["id"]), patch, true)
	PlacedPropHosts.attach(main, str(rec["id"]), house_id, true)
	PlacedPropService.tag_home_furniture_space(main, str(rec["id"]))
	var got := HomeFurniture.size_of(spec)
	return {"ok": true, "size": Vector2(got.x, got.y), "height": got.z}


## Sets a HomeFurniture piece's colour.
static func set_item_color(main: Node, item: Dictionary, col: Color) -> bool:
	var rec := PlacedPropService.get_prop_record(main, str(item.get("id", "")))
	if rec.is_empty() or not (rec.get(HomeFurniture.KEY) is Dictionary):
		return false
	var spec := HomeFurniture.resolve(rec[HomeFurniture.KEY] as Dictionary)
	spec["color"] = [col.r, col.g, col.b]
	PlacedPropService.update_prop_record(main, str(rec["id"]), {HomeFurniture.KEY: HomeFurniture.resolve(spec)}, true)
	return true


static func remove_item(main: Node, house_id: String, item: Dictionary, doc: Dictionary = {}) -> bool:
	if str(item["kind"]) == "fixture":
		var rec := PlacedPropService.get_prop_record(main, str(item["room_prop"]))
		if rec.is_empty():
			return false
		var spec := SpaceDesign.remove_item(rec.get("space_spec", {}) as Dictionary, str(item["id"]))
		PlacedPropService.update_prop_record(main, str(rec["id"]), {"space_spec": spec}, true)
		sync(main, house_id, doc)
		return true
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader == null or not loader.has_method("delete_prop_by_id"):
		return false
	return bool(loader.call("delete_prop_by_id", str(item["id"])))


## Furniture and equipment of the house now (the checks' input).
static func problems(main: Node, house_id: String, doc: Dictionary) -> Array:
	return HouseRooms.checks(doc, items(main, house_id, doc), room_specs(main, house_id))


# --- undo: the furniture half of one step ---------------------------------------------

## What the house's furniture is now, for the designer's undo:
## {rooms: {room prop id: space_spec copy},
##  modules: {prop id: {model_id, house_module, local: [x, y, z, yaw_deg], extra}}}.
## `local` is the module's pose in the house's frame. `extra` is reserved (empty).
static func snapshot(main: Node, house_id: String) -> Dictionary:
	var rooms := {}
	var mods := {}
	for rec: Dictionary in children(main, house_id):
		var pid := str(rec.get("id", ""))
		if str(rec.get(KEY_ROOM, "")) != "":
			var sp: Variant = rec.get("space_spec")
			rooms[pid] = (sp as Dictionary).duplicate(true) if sp is Dictionary else {}
			continue
		var mid := str(rec.get(KEY_MODULE, ""))
		if mid == "":
			continue
		var link := PlacedPropHosts.link_of(rec)
		if not (link.get("local") is Array):
			continue
		var xf := PlacedPropHosts.xf_from_array(link["local"])
		var yaw := rad_to_deg(xf.basis.orthonormalized().get_euler(EULER_ORDER_YXZ).y)
		var ex := {}
		if rec.get(HomeFurniture.KEY) is Dictionary:
			ex[HomeFurniture.KEY] = (rec[HomeFurniture.KEY] as Dictionary).duplicate(true)
		if rec.get("space_spec") is Dictionary:       # a loose fixture's own size
			ex["space_spec"] = (rec["space_spec"] as Dictionary).duplicate(true)
		mods[pid] = {"model_id": str(rec.get("model_id", "")), "house_module": mid,
			"local": [xf.origin.x, xf.origin.y, xf.origin.z, yaw], "extra": ex}
	return {"rooms": rooms, "modules": mods}


## Brings the live props back to `snap`: room props get their space_spec back,
## modules go back to their pose, extra modules are deleted, missing ones are
## placed again (a NEW prop id and graph node; its wires are not restored).
## -> {moved, placed, removed}.
static func restore(main: Node, house_id: String, doc: Dictionary, snap: Dictionary) -> Dictionary:
	var out := {"moved": 0, "placed": 0, "removed": 0}
	var rooms: Dictionary = snap.get("rooms", {})
	var mods: Dictionary = snap.get("modules", {})
	var rooms_changed := false
	var live := {}
	for rec: Dictionary in children(main, house_id):
		live[str(rec.get("id", ""))] = rec
	for pid: String in rooms:
		if not live.has(pid):
			continue
		var cur: Variant = (live[pid] as Dictionary).get("space_spec")
		if not (cur is Dictionary) or (cur as Dictionary).hash() != (rooms[pid] as Dictionary).hash():
			PlacedPropService.update_prop_record(main, pid, {"space_spec": (rooms[pid] as Dictionary).duplicate(true)}, true)
			out["moved"] = int(out["moved"]) + 1
			rooms_changed = true
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	for rec: Dictionary in module_props(main, house_id):
		var pid2 := str(rec.get("id", ""))
		if mods.has(pid2):
			continue
		if loader != null and loader.has_method("delete_prop_by_id") and bool(loader.call("delete_prop_by_id", pid2)):
			out["removed"] = int(out["removed"]) + 1
	var hrec := PlacedPropService.get_prop_record(main, house_id)
	for pid3: String in mods:
		var m: Dictionary = mods[pid3]
		var loc: Array = m["local"]
		var xf := Transform3D(Basis(Vector3.UP, deg_to_rad(float(loc[3]))), Vector3(float(loc[0]), float(loc[1]), float(loc[2])))
		var rec3 := PlacedPropService.get_prop_record(main, pid3)
		if rec3.is_empty() or PlacedPropHosts.host_of(rec3) != house_id:
			var res := _place_module_local(main, house_id, str(m["house_module"]), xf,
				m.get("extra", {}) as Dictionary)
			if bool(res.get("ok", false)):
				out["placed"] = int(out["placed"]) + 1
			continue
		var ex3: Dictionary = m.get("extra", {}) as Dictionary
		if ex3.has(HomeFurniture.KEY) and rec3.get(HomeFurniture.KEY) is Dictionary \
				and (rec3[HomeFurniture.KEY] as Dictionary).hash() != (ex3[HomeFurniture.KEY] as Dictionary).hash():
			PlacedPropService.update_prop_record(main, pid3, {HomeFurniture.KEY: (ex3[HomeFurniture.KEY] as Dictionary).duplicate(true)}, true)
			out["moved"] = int(out["moved"]) + 1
		if ex3.has("space_spec") and rec3.get("space_spec") is Dictionary \
				and (rec3["space_spec"] as Dictionary).hash() != (ex3["space_spec"] as Dictionary).hash():
			PlacedPropService.update_prop_record(main, pid3, {"space_spec": (ex3["space_spec"] as Dictionary).duplicate(true)}, true)
			out["moved"] = int(out["moved"]) + 1
		var link := PlacedPropHosts.link_of(rec3)
		var cur_xf := PlacedPropHosts.xf_from_array(link.get("local"))
		if cur_xf.origin.distance_to(xf.origin) < 0.001 and absf(angle_difference(
				cur_xf.basis.orthonormalized().get_euler(EULER_ORDER_YXZ).y, deg_to_rad(float(loc[3])))) < 0.001:
			continue
		if hrec.is_empty():
			continue
		var world := house_frame(main, hrec) * xf
		PlacedPropService.update_prop_record(main, pid3, PlacedPropHosts.child_patch(main, rec3, world), true)
		PlacedPropHosts.attach(main, pid3, house_id, true)
		out["moved"] = int(out["moved"]) + 1
	if rooms_changed:
		sync(main, house_id, doc)
	return out
