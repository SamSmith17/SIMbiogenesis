class_name NetPlace
extends RefCounted
## Network gear in the world (plans/NETWORK_DESIGNER_PLAN.md Phase 3): the
## geometry of a placed device or comms cabinet, the jacks a cable lands on,
## the records a placement writes and which data wires become routed 3D
## cables. Pure: NetBuilder draws from these numbers, ConnectionPortDefs
## turns the jacks into conduit ports, the seed in PlacedPropService binds
## the graph, and the selftest checks all of it with no scene.
##
## Prop frame: metres, y up, origin on the ground under the middle, the
## device's front toward +Z (its jacks face +Z).
##
## Records:
##   net_device_spec  = {model, uid, label, opts, design}
##   net_cabinet_spec = {uids: [uid…], models: {uid: model}, labels: {uid: …},
##                       design, form: "wall_box" | "rack_6u"}

const DEVICE_MODEL_ID := "netlab_device"
const CABINET_MODEL_ID := "netlab_cabinet"
## A desk device stands on a small table; a pole device at the top of a mast.
const TABLE_H := 0.72
const TABLE_W := 0.5
const TABLE_D := 0.4
const MAST_H := 2.4
const MAST_R := 0.024
const BASE := Vector3(0.5, 0.08, 0.5)
const JACK_PITCH := 0.016
const JACK_Y := 0.008
## A cabinet: a box on a post, devices stacked inside behind an open door.
const CAB_W := 0.5
const CAB_D := 0.3
const CAB_POST_H := 0.9
const CAB_PAD := 0.03
const CAB_GAP := 0.025
## Devices in one cabinet are joined by short patch leads that are not routed.
const PATCH_M := 0.5


## How a device stands: "mast" (pole / roof gear, Starlink) or "table".
static func mount_of(row: Dictionary, opts: Dictionary = {}) -> String:
	var m := str(opts.get("mount", ""))
	if m in ["mast", "table"]:
		return m
	var mounts: Array = row.get("mount", []) as Array
	var first := str(mounts[0]) if not mounts.is_empty() else "desk"
	if first in ["pole", "roof"] or str((row.get("look", {}) as Dictionary).get("antenna", "")) in ["starlink", "dish", "sector", "panel"]:
		return "mast"
	return "table"


## The device's box, [w, h, d] in metres (size_mm stands on a desk).
static func size_of(row: Dictionary) -> Vector3:
	var s: Array = row.get("size_mm", [150, 30, 100]) as Array
	return Vector3(maxf(float(s[0]), 30.0), maxf(float(s[1]), 15.0), maxf(float(s[2]), 25.0)) / 1000.0


## Jack positions on a device whose box is centred at `centre`, front +Z.
static func jacks_at(row: Dictionary, centre: Vector3) -> Dictionary:
	var sz := size_of(row)
	var ports: Array = row.get("ports", []) as Array
	var n := ports.size()
	var out := {}
	var pitch := minf(JACK_PITCH, (sz.x - 0.02) / maxf(float(n), 1.0))
	for i in n:
		var pp := ports[i] as Dictionary
		var jx := -pitch * float(n - 1) * 0.5 + pitch * float(i)
		out[str(pp["id"])] = centre + Vector3(jx, -sz.y * 0.5 + JACK_Y, sz.z * 0.5 + 0.004)
	return out


## A lone device: {mount, centre, size, jacks, bounds}.
static func device_geom(row: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var sz := size_of(row)
	var mount := mount_of(row, opts)
	var centre: Vector3
	if mount == "mast":
		centre = Vector3(0.0, MAST_H - sz.y * 0.5 - 0.1, MAST_R + sz.z * 0.5 + 0.01)
	else:
		centre = Vector3(0.0, TABLE_H + sz.y * 0.5, 0.0)
	var lo := Vector3(-maxf(sz.x * 0.5, BASE.x * 0.5), 0.0, -maxf(sz.z * 0.5, BASE.z * 0.5))
	var hi := Vector3(maxf(sz.x * 0.5, BASE.x * 0.5), maxf(centre.y + sz.y * 0.5, MAST_H if mount == "mast" else 0.0), maxf(centre.z + sz.z * 0.5, BASE.z * 0.5))
	if mount == "table":
		lo = Vector3(-maxf(TABLE_W * 0.5, sz.x * 0.5), 0.0, -maxf(TABLE_D * 0.5, sz.z * 0.5))
		hi = Vector3(maxf(TABLE_W * 0.5, sz.x * 0.5), centre.y + sz.y * 0.5, maxf(TABLE_D * 0.5, sz.z * 0.5))
	return {"mount": mount, "centre": centre, "size": sz, "jacks": jacks_at(row, centre),
		"bounds": AABB(lo, hi - lo)}


## A cabinet holding `models` ({uid: model id}, in `uids` order): devices
## stacked from the top down, each centred, its jacks facing the open front.
## {size, box_y0, devices: {uid: {centre, size, jacks}}, bounds}.
static func cabinet_geom(uids: Array, models: Dictionary) -> Dictionary:
	var inner_h := CAB_PAD
	var widest := 0.0
	var deepest := 0.0
	for u in uids:
		var sz := size_of(NetCatalog.row(str(models.get(u, ""))))
		inner_h += sz.y + CAB_GAP
		widest = maxf(widest, sz.x)
		deepest = maxf(deepest, sz.z)
	var w := maxf(CAB_W, widest + 2.0 * CAB_PAD)
	var d := maxf(CAB_D, deepest + 2.0 * CAB_PAD)
	var h := maxf(0.35, inner_h + CAB_PAD)
	var y0 := CAB_POST_H
	var y := y0 + h - CAB_PAD
	var out := {}
	for u in uids:
		var row := NetCatalog.row(str(models.get(u, "")))
		var sz := size_of(row)
		y -= sz.y
		var c := Vector3(0.0, y + sz.y * 0.5, d * 0.5 - sz.z * 0.5 - CAB_PAD)
		out[str(u)] = {"centre": c, "size": sz, "jacks": jacks_at(row, c)}
		y -= CAB_GAP
	return {"size": Vector3(w, h, d), "box_y0": y0, "devices": out,
		"bounds": AABB(Vector3(-w * 0.5, 0.0, -d * 0.5), Vector3(w, y0 + h, d))}


## Connection ports for ConduitManager: one per catalog port (handle = the
## port id), plus "wifi" / "wlan" / "air" at the device's top for radio links.
## `filter_uid` keeps one device of a cabinet.
static func connection_ports(rec: Dictionary, filter_uid: String = "") -> Array:
	var out: Array = []
	var devs := {}   ## uid -> {row, centre, size, jacks}
	if rec.get("net_device_spec") is Dictionary:
		var s: Dictionary = rec["net_device_spec"]
		var row := NetCatalog.row(str(s.get("model", "")))
		var g := device_geom(row, s.get("opts", {}) as Dictionary)
		devs[str(s.get("uid", ""))] = {"row": row, "centre": g["centre"], "size": g["size"], "jacks": g["jacks"]}
	elif rec.get("net_cabinet_spec") is Dictionary:
		var cs: Dictionary = rec["net_cabinet_spec"]
		var models: Dictionary = cs.get("models", {}) as Dictionary
		var cg := cabinet_geom(cs.get("uids", []) as Array, models)
		for u in cg["devices"]:
			var dd: Dictionary = cg["devices"][u]
			devs[u] = {"row": NetCatalog.row(str(models.get(u, ""))), "centre": dd["centre"], "size": dd["size"], "jacks": dd["jacks"]}
	for u in devs:
		if filter_uid != "" and str(u) != filter_uid:
			continue
		var dv: Dictionary = devs[u]
		var jk: Dictionary = dv["jacks"]
		for pid in jk:
			out.append({"id": "net_%s_%s" % [u, pid], "label": GraphPortLabels.port_name(str(pid)), "handle_id": str(pid),
				"polarity": ScadaNet.POLARITY, "resource_kind": "data", "x": (jk[pid] as Vector3).x,
				"y": (jk[pid] as Vector3).y, "z": (jk[pid] as Vector3).z, "nx": 0.0, "ny": 0.0, "nz": 1.0,
				"approach_m": 0.12, "preferred_conduit_type": "ethernet"})
		var top: Vector3 = (dv["centre"] as Vector3) + Vector3(0.0, (dv["size"] as Vector3).y * 0.5, 0.0)
		for h in ["wifi", "wlan", "air", "usb"]:
			out.append({"id": "net_%s_%s" % [u, h], "label": GraphPortLabels.port_name(h), "handle_id": h,
				"polarity": ScadaNet.POLARITY, "resource_kind": "data", "x": top.x, "y": top.y, "z": top.z,
				"nx": 0.0, "ny": 1.0, "nz": 0.0, "approach_m": 0.1})
	return out


## The record a "Place in world" writes for one device of a design.
static func device_record(spec: Dictionary, uid: String) -> Dictionary:
	var dv := NetSpec.device(spec, uid)
	if dv.is_empty():
		return {}
	return {"model": str(dv.get("model", "")), "uid": uid, "label": str(dv.get("label", "")),
		"opts": ((dv.get("opts", {}) as Dictionary)).duplicate(true), "design": str(spec.get("id", "net"))}


## The record for a cabinet of several devices of a design (indoor gear only;
## mast gear stands on its own).
static func cabinet_record(spec: Dictionary, uids: Array) -> Dictionary:
	var keep: Array = []
	var models := {}
	var labels := {}
	for u in uids:
		var dv := NetSpec.device(spec, str(u))
		if dv.is_empty():
			continue
		var row := NetCatalog.row(str(dv.get("model", "")))
		if mount_of(row, dv.get("opts", {}) as Dictionary) == "mast":
			continue
		keep.append(str(u))
		models[str(u)] = str(dv["model"])
		labels[str(u)] = str(dv.get("label", ""))
	if keep.is_empty():
		return {}
	return {"uids": keep, "models": models, "labels": labels, "design": str(spec.get("id", "net")), "form": "wall_box"}


## The uids a record holds.
static func uids_of(rec: Dictionary) -> Array:
	if rec.get("net_device_spec") is Dictionary:
		return [str((rec["net_device_spec"] as Dictionary).get("uid", ""))]
	if rec.get("net_cabinet_spec") is Dictionary:
		return ((rec["net_cabinet_spec"] as Dictionary).get("uids", []) as Array).duplicate()
	return []


## Which data wires should be drawn in 3D now: an Ethernet / fiber wire whose
## two ends are both bound to props. Returns {route: [conn id], patch: [conn
## id]} — `patch` = both ends in the same prop (a cabinet's patch leads, not
## routed). `prop_of(item_id) -> String` is the bound prop of a graph item.
static func wires_to_route(conns: Array, prop_of: Callable) -> Dictionary:
	var route: Array = []
	var patch: Array = []
	for c in conns:
		var cd := c as Dictionary
		if not ScadaNet.is_data(cd):
			continue
		if ScadaNet.kind_of(cd) in ["wireless", "ptp"]:
			continue
		var pa := str(prop_of.call(str(cd.get("source_item_id", ""))))
		var pb := str(prop_of.call(str(cd.get("target_item_id", ""))))
		if pa == "" or pb == "":
			continue
		if pa == pb:
			patch.append(str(cd["id"]))
		else:
			route.append(str(cd["id"]))
	return {"route": route, "patch": patch}


## A placed device's packed size: the device boxed, plus a mast or a table.
static func packed_spec(rec: Dictionary) -> Dictionary:
	if rec.get("net_cabinet_spec") is Dictionary:
		var cs: Dictionary = rec["net_cabinet_spec"]
		var cg := cabinet_geom(cs.get("uids", []) as Array, cs.get("models", {}) as Dictionary)
		var sz: Vector3 = cg["size"]
		var kg := 6.0
		for u in cs.get("uids", []) as Array:
			kg += float(NetCatalog.row(str((cs.get("models", {}) as Dictionary).get(u, ""))).get("mass_kg", 0.3))
		return {"w_m": sz.x + 0.05, "d_m": sz.z + 0.05, "h_m": sz.y + 0.05, "mass_kg": kg, "form": "crate", "source": "computed"}
	var s: Dictionary = rec.get("net_device_spec", {}) as Dictionary
	var row := NetCatalog.row(str(s.get("model", "")))
	var sz2 := size_of(row)
	var kg2 := float(row.get("mass_kg", 0.3))
	if mount_of(row, s.get("opts", {}) as Dictionary) == "mast":
		return {"w_m": maxf(sz2.x, 0.12) + 0.05, "d_m": maxf(sz2.z, 0.12) + 0.05, "h_m": MAST_H, "mass_kg": kg2 + 9.0,
			"form": "bundle", "source": "computed"}
	return {"w_m": sz2.x + 0.05, "d_m": sz2.z + 0.05, "h_m": sz2.y + 0.05, "mass_kg": kg2 + 0.2, "form": "crate", "source": "computed"}
