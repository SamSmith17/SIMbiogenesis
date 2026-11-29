class_name SpaceHosts
extends RefCounted

## Places the machines and lab units a room's `space_spec.hosts` names.
## Each child is a normal prop with `mount_host.owned`, so it follows the
## room and is deleted with it. A missing child is not put back (the player
## deleted it). A crusher row has no model and places nothing.
## Seeders already return the existing graph id when `graph_item_id` is set.


## Place the room at xz, then any host that has never been placed.
static func place_room(main: Node, spec: Dictionary, x: float, z: float) -> Dictionary:
	var s := SpaceDesign.normalize(spec)
	var res: Dictionary = PlacedPropService.place_model_at_xz(main, SpaceRoomBuilder.MODEL_ID,
		x, z, {"space_spec": s, "yaw": 0.0})
	return res


## Mount hosts on an existing room. Returns the child prop ids placed now.
static func mount_missing(main: Node, room_id: String) -> Array:
	if main == null or room_id.is_empty():
		return []
	var rec := PlacedPropService.get_prop_record(main, room_id)
	if rec.is_empty():
		return []
	var spec: Dictionary = SpaceDesign.normalize(rec.get("space_spec", {}) if rec.get("space_spec") is Dictionary else {})
	var host_xf := PlacedPropHosts.record_frame(main, rec)
	var host_yaw := float(rec.get("yaw", 0.0))
	var placed: Array = []
	var changed := false
	for i in (spec["hosts"] as Array).size():
		var h: Dictionary = (spec["hosts"] as Array)[i]
		var model_id := str(h["model_id"])
		if model_id.is_empty():
			continue
		var pid := str(h["prop_id"])
		if not pid.is_empty():
			continue
		var world := host_xf * SpaceDesign.host_local(h)
		var extra := _record_extra(h)
		extra["yaw"] = host_yaw + float(h["yaw_deg"])
		var res: Dictionary = PlacedPropService.place_model_at_xz(main, model_id,
			world.origin.x, world.origin.z, extra)
		if not bool(res.get("ok", false)):
			continue
		var cid := str(res.get("prop_id", ""))
		_seed(main, model_id, cid)
		PlacedPropHosts.attach(main, cid, room_id, true)
		h["prop_id"] = cid
		(spec["hosts"] as Array)[i] = h
		placed.append(cid)
		changed = true
	if changed:
		PlacedPropService.update_prop_record(main, room_id, {"space_spec": SpaceDesign.normalize(spec)}, false)
	return placed


static func _seed(main: Node, model_id: String, prop_id: String) -> void:
	match model_id:
		"gantry_machine":
			PlacedPropService.seed_gantry_graph(main, prop_id)
		"waste_bin":
			PlacedPropService.seed_waste_bin(main, prop_id)
		"ctrllab_unit":
			PlacedPropService.seed_controller(main, prop_id)
		"batterylab_bank":
			PlacedPropService.seed_battery_bank(main, prop_id)
		"netlab_device", "netlab_cabinet":
			PlacedPropService.seed_netgear(main, prop_id)


static func _record_extra(h: Dictionary) -> Dictionary:
	var model_id := str(h["model_id"])
	var params: Dictionary = h.get("params", {})
	match model_id:
		"waste_bin":
			var bin: Dictionary = params.duplicate(true)
			if str(bin.get("kind", "")).is_empty():
				bin["kind"] = "pet_waste"
			return {"bin_spec": bin}
		"gantry_machine":
			var g: Dictionary = params if not params.is_empty() else GantryLabSpec.default_spec()
			return {"gantry_spec": g}
		"ctrllab_unit":
			var cid := str(h.get("library_id", ""))
			if cid.is_empty():
				cid = "generic_mppt_150_50"
			return {"controller_spec": CtrlPresets.builtin(cid)}
		"batterylab_bank":
			var bid := str(h.get("library_id", ""))
			if bid.is_empty():
				bid = "rack_48v_105"
			return {"battery_bank_spec": BankSpec.of_pack(BattPresets.builtin(bid), 1, 2)}
		"netlab_device":
			var model := str(params.get("model", "ui_usw_lite_8_poe"))
			var uid := str(params.get("uid", "sp_%s" % str(h.get("id", "dev"))))
			return {"net_device_spec": {"model": model, "uid": uid, "design": "net",
				"label": str(params.get("label", "Switch"))}}
		"netlab_cabinet":
			if params.has("uids"):
				return {"net_cabinet_spec": params.duplicate(true)}
			var uid := "sp_%s" % str(h.get("id", "cab"))
			return {"net_cabinet_spec": {
				"uids": [uid], "models": {uid: "ui_usw_lite_8_poe"},
				"labels": {uid: "Switch"}, "design": "net", "form": "wall_box",
			}}
		_:
			return {}


## Sit a room in another prop's frame (`shell` host). `owned` stays false:
## deleting the room leaves the prop, and deleting the prop sets the room
## down. No socket name — the frame is the whole prop. A room with no host,
## or a host that is not placed, is left where it stands.
static func mount_on_prop(main: Node, room_id: String) -> bool:
	if main == null or room_id.is_empty():
		return false
	var rec := PlacedPropService.get_prop_record(main, room_id)
	if rec.is_empty() or not (rec.get("space_spec") is Dictionary):
		return false
	var spec: Dictionary = SpaceDesign.normalize(rec["space_spec"])
	if str(spec["shell"]) != "host":
		if PlacedPropHosts.host_of(rec) != "" and not PlacedPropHosts.is_owned(rec):
			PlacedPropHosts.detach(main, room_id)
		return false
	var hid := str(spec["host_prop_id"])
	if hid.is_empty() or hid == room_id:
		return false
	var href := PlacedPropService.get_prop_record(main, hid)
	if href.is_empty():
		return false
	var world := PlacedPropHosts.record_frame(main, href) * SpaceDesign.host_offset_xf(spec)
	var gy := TerrainSurfaceQuery.ground_height_at(main, world.origin.x, world.origin.z)
	var patch := PlacedPropHosts.patch_from(world, gy, PlacedPropHosts.foot_ws(rec))
	PlacedPropService.update_prop_record(main, room_id, patch, true)
	return PlacedPropHosts.attach(main, room_id, hid, false)
