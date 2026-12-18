extends SceneTree

## Plans the wiring and plumbing of a placed house from a world's placed-prop file,
## with nothing running: prints what was planned and writes it as JSON for
## house_autowire_draw.py. Reads only.
##   Godot --headless --path . --script tools/diag/house_autowire_probe.gd -- --props=<placed_props.json> --house=<prop id> --out=<json>


func _initialize() -> void:
	var o := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			o[a.get_slice("=", 0).substr(2)] = a.substr(a.find("=") + 1)
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(str(o.get("props", ""))))
	var props: Array = (raw as Dictionary).get("props", []) if raw is Dictionary else []
	var hid := str(o.get("house", ""))
	var spec := {}
	for p: Dictionary in props:
		if str(p.get("id", "")) == hid or (hid == "" and p.get("building_spec") is Dictionary \
				and HouseSync.has_plan(p["building_spec"])):
			spec = p["building_spec"]
			hid = str(p["id"])
	if spec.is_empty():
		print("no such house")
		quit(1)
		return
	var doc := HouseDoc.normalize((spec["plan"] as Dictionary).duplicate(true))
	var items: Array = []
	for p: Dictionary in props:
		var link: Dictionary = p["mount_host"] if p.get("mount_host") is Dictionary else {}
		if str(link.get("id", "")) != hid or not (link.get("local") is Array):
			continue
		var pose := HouseRooms.plan_pose(PlacedPropHosts.xf_from_array(link["local"]))
		var key := str(p.get("house_room", ""))
		if key != "" and p.get("space_spec") is Dictionary:
			for f in SpaceDesign.normalize(p["space_spec"])["fixtures"]:
				items.append(HouseRooms.fixture_item(key, str(p["id"]), pose["p"], HouseRooms.storey_of_key(key), f))
		elif str(p.get("house_module", "")) != "":
			var mid := str(p["house_module"])
			var s3 := HomeFurniture.size_of(p[HomeFurniture.KEY]) if p.get(HomeFurniture.KEY) is Dictionary else Vector3.ZERO
			items.append(HouseRooms.module_item(str(p["id"]), mid, str(HouseModuleCatalog.row(mid).get("label", mid)),
				HouseRooms.storey_at_y(doc, float(pose["y"])), pose["p"], float(pose["yaw"]), false, s3))
	print("house %s: %d things in it" % [hid, items.size()])
	if o.has("gas"):
		doc["services"] = {"stove": "gas", "heater": "gas"}
	var t0 := Time.get_ticks_usec()
	var r := HouseAutowire.plan(doc, items, {"foundation": str(spec.get("foundation", "slab")),
		"roof_y": HouseZones.roof_fn_for(spec, doc)})
	print("planned in %.0f ms" % (float(Time.get_ticks_usec() - t0) / 1000.0))
	print(JSON.stringify(r["stats"]))
	for n in r["notes"]:
		print(" - ", n)
	var d: Dictionary = r["doc"]
	for e: Dictionary in HouseFixtures.of_kind(d, "panel"):
		for c: Dictionary in (e["fx"] as Dictionary)["circuits"]:
			print("  %s  %sA %sV  %s (%d)" % [c["id"], c["amps"], c.get("volts", 120), c["name"],
				HouseFixtures.all(d).filter(func(q: Dictionary) -> bool: return str((q["fx"] as Dictionary).get("circuit", "")) == str(c["id"])).size()])
	for x: Dictionary in r["doc"]["runs"]:
		if str(x["svc"]) != "power":
			print("  ", x["key"], " ", x.get("size", ""), "in  ", "%.1f m" % HouseRunRouter.length(HouseAutowire.path_of(x)))
	var fx: Array = []
	for e: Dictionary in HouseFixtures.all(d):
		var ps := HouseFixtures.pose(d, int(e["storey"]), e["fx"])
		fx.append({"kind": e["fx"]["kind"], "id": e["fx"]["id"], "p": [ps["pos"].x, ps["pos"].y, ps["pos"].z],
			"name": e["fx"].get("name", ""), "auto": e["fx"].get("auto", false)})
	var its: Array = []
	for it: Dictionary in items:
		its.append({"c": [it["centre"].x, it["centre"].y], "s": [it["size"].x, it["size"].y], "yaw": it["yaw"], "label": it["label"], "si": it["storey"]})
	FileAccess.open(str(o.get("out", "user://autowire.json")), FileAccess.WRITE).store_string(JSON.stringify(
		{"doc": d, "fixtures": fx, "items": its}))
	quit()
