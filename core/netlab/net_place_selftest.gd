extends SceneTree

## Network Designer Phase 3 (offline): network gear in the world — how a
## device stands (table / mast), a comms cabinet's stack, the jacks a conduit
## lands on (and that the drawn jacks are those), the records a placement
## writes, which wires become routed cables, packing.
## plans/NETWORK_DESIGNER_PLAN.md §6.
##
## Carries EXPECTED_CHECKS; --import first.
##   godot --headless --path . --script core/netlab/net_place_selftest.gd

const EXPECTED_CHECKS := 28

var _checks := 0
var _fails := 0


func _init() -> void:
	_test_mounts()
	_test_cabinet()
	_test_ports_and_builder()
	_test_records()
	_test_routing()
	_test_packing()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [_checks, EXPECTED_CHECKS])
	print("NET PLACE SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("  FAIL " + what)


func _test_mounts() -> void:
	_ok(NetPlace.mount_of(NetCatalog.row("ui_usw_lite_8_poe")) == "table", "a switch stands on a table")
	_ok(NetPlace.mount_of(NetCatalog.row("gen_starlink_std")) == "mast", "Starlink goes up a mast")
	var pole := ""
	for r in NetCatalog.all():
		if "pole" in ((r as Dictionary).get("mount", []) as Array) and str((r as Dictionary)["mount"][0]) == "pole":
			pole = str((r as Dictionary)["id"])
			break
	_ok(pole != "" and NetPlace.mount_of(NetCatalog.row(pole)) == "mast", "pole gear goes up a mast (%s)" % pole)
	_ok(NetPlace.mount_of(NetCatalog.row("gen_starlink_std"), {"mount": "table"}) == "table", "an option overrides the mount")
	var g := NetPlace.device_geom(NetCatalog.row("gen_starlink_std"))
	_ok((g["centre"] as Vector3).y > 1.5, "mast gear sits near the top (%.2f m)" % (g["centre"] as Vector3).y)
	var t := NetPlace.device_geom(NetCatalog.row("ui_usw_lite_8_poe"))
	var tc: Vector3 = t["centre"]
	var ts: Vector3 = t["size"]
	_ok(absf(tc.y - ts.y * 0.5 - NetPlace.TABLE_H) < 1e-4, "table gear sits on the table top")
	_ok((t["bounds"] as AABB).has_point(tc), "the bounds hold the device")


func _test_cabinet() -> void:
	var uids := ["a", "b", "c"]
	var models := {"a": "ui_ucg_ultra", "b": "ui_usw_lite_8_poe", "c": "gen_mini_pc_n100"}
	var cg := NetPlace.cabinet_geom(uids, models)
	var devs: Dictionary = cg["devices"]
	_ok(devs.size() == 3, "every device is in the cabinet")
	var y_a: float = (devs["a"]["centre"] as Vector3).y
	var y_c: float = (devs["c"]["centre"] as Vector3).y
	_ok(y_a > y_c, "the first device is at the top")
	var overlap := false
	for i in uids.size():
		for j in range(i + 1, uids.size()):
			var a: Dictionary = devs[uids[i]]
			var b: Dictionary = devs[uids[j]]
			var ab := AABB((a["centre"] as Vector3) - (a["size"] as Vector3) * 0.5, a["size"])
			var bb := AABB((b["centre"] as Vector3) - (b["size"] as Vector3) * 0.5, b["size"])
			if ab.grow(-0.001).intersects(bb.grow(-0.001)):
				overlap = true
	_ok(not overlap, "devices in a cabinet do not overlap")
	var sz: Vector3 = cg["size"]
	var inside := true
	for u in uids:
		var c: Vector3 = devs[u]["centre"]
		var s: Vector3 = devs[u]["size"]
		if c.y - s.y * 0.5 < float(cg["box_y0"]) or c.y + s.y * 0.5 > float(cg["box_y0"]) + sz.y or s.x > sz.x:
			inside = false
	_ok(inside, "every device fits inside the box")


func _test_ports_and_builder() -> void:
	var rec := {"model_id": NetPlace.DEVICE_MODEL_ID, "net_device_spec": {"model": "ui_usw_lite_8_poe", "uid": "d1", "design": "net"}}
	var ports := NetPlace.connection_ports(rec)
	var by := {}
	for p in ports:
		by[str(p["handle_id"])] = p
	_ok(by.has("p1") and by.has("p8"), "a port per catalog port (%d)" % ports.size())
	_ok(str((by["p1"] as Dictionary).get("preferred_conduit_type", "")) == "ethernet", "jacks want an Ethernet cable")
	var b := NetBuilder.build_device_node(rec["net_device_spec"])
	var jp: Vector3 = b.jack_pos("d1", "p1")
	var pp := Vector3(float(by["p1"]["x"]), float(by["p1"]["y"]), float(by["p1"]["z"]))
	_ok(jp.distance_to(pp) < 0.002, "the drawn jack is the conduit port (%.4f m)" % jp.distance_to(pp))
	_ok(b.get_node_or_null("TableTop") != null, "a switch is drawn on its table")
	b.free()
	var cab := {"model_id": NetPlace.CABINET_MODEL_ID, "net_cabinet_spec": {"uids": ["r", "s"],
		"models": {"r": "ui_ucg_ultra", "s": "ui_usw_lite_8_poe"}, "design": "net"}}
	var only_s := NetPlace.connection_ports(cab, "s")
	var all_c := NetPlace.connection_ports(cab)
	_ok(only_s.size() > 0 and only_s.size() < all_c.size(), "a cabinet's ports can be kept to one device")
	var cb := NetBuilder.build_cabinet_node(cab["net_cabinet_spec"])
	_ok(cb.get_node_or_null("CabBack") != null and cb.get_node_or_null("Dev_r") != null and cb.get_node_or_null("Dev_s") != null,
		"the cabinet is drawn with both devices")
	cb.free()
	var mb := NetBuilder.build_device_node({"model": "gen_starlink_std", "uid": "u"})
	_ok(mb.get_node_or_null("Mast") != null and mb.get_node_or_null("GroundClamp") != null, "mast gear gets a mast and a ground clamp")
	mb.free()


func _test_records() -> void:
	var spec := NetSpec.empty("T")
	var r := NetSpec.add_device(spec, "ui_ucg_ultra")
	var sw := NetSpec.add_device(spec, "ui_usw_lite_8_poe")
	var up := NetSpec.add_device(spec, "gen_starlink_std")
	var dr := NetPlace.device_record(spec, sw)
	_ok(str(dr["model"]) == "ui_usw_lite_8_poe" and str(dr["uid"]) == sw and str(dr["design"]) == "net", "a device record names its model, uid and design")
	var cr := NetPlace.cabinet_record(spec, [r, sw, up])
	_ok((cr["uids"] as Array) == [r, sw], "a cabinet keeps the indoor gear and leaves the mast gear out")
	_ok(NetPlace.uids_of({"net_cabinet_spec": cr}) == [r, sw], "uids_of reads a cabinet")
	var cleaned := NetPack.clean({"devices": [{"uid": "x", "model": "ui_ucg_ultra", "opts": {"mount": "mast"}}], "links": []})
	_ok(str((cleaned["devices"][0] as Dictionary)["opts"].get("mount", "")) == "mast", "a share code keeps a chosen mount")


func _test_routing() -> void:
	var conns := [
		{"id": "c1", "polarity": "data", "source_item_id": "a", "target_item_id": "b"},
		{"id": "c2", "polarity": "data", "source_item_id": "a", "target_item_id": "c"},
		{"id": "c3", "polarity": "data", "data_kind": "wifi", "source_item_id": "a", "target_item_id": "d"},
		{"id": "c4", "polarity": "data", "source_item_id": "a", "target_item_id": "e"},
		{"id": "c5", "polarity": "ac", "source_item_id": "a", "target_item_id": "b"},
	]
	var props := {"a": "P1", "b": "P2", "c": "P1", "d": "P3", "e": ""}
	var w := NetPlace.wires_to_route(conns, func(i: String) -> String: return str(props.get(i, "")))
	_ok(w["route"] == ["c1"], "an Ethernet wire between two placed props is routed")
	_ok(w["patch"] == ["c2"], "one inside a cabinet is a patch lead")
	_ok(not ("c3" in w["route"]) and not ("c4" in w["route"]) and not ("c5" in w["route"]),
		"Wi-Fi, an unplaced end and power wires are left alone")


func _test_packing() -> void:
	var dev := NetPlace.packed_spec({"net_device_spec": {"model": "gen_starlink_std"}})
	_ok(float(dev["h_m"]) >= NetPlace.MAST_H - 0.01, "mast gear packs with its mast")
	var cab := NetPlace.packed_spec({"net_cabinet_spec": {"uids": ["a"], "models": {"a": "ui_ucg_ultra"}}})
	_ok(float(cab["mass_kg"]) > 6.0 and str(cab["form"]) == "crate", "a cabinet packs as a crate with its gear")
	_ok(PackedSpec.model_packing_known(NetPlace.DEVICE_MODEL_ID) and PackedSpec.model_packing_known(NetPlace.CABINET_MODEL_ID),
		"both models have a packing decision")
