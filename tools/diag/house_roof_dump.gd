extends SceneTree
## The roof of a saved placed house as numbers: its pieces, outline and edge runs.
##   Godot --headless --path . --script tools/diag/house_roof_dump.gd -- --file=<placed_props.json> --id=<prop id>

func _initialize() -> void:
	var path := ""
	var id := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--file="):
			path = a.substr(7)
		if a.begins_with("--id="):
			id = a.substr(5)
	_run(path, id)
	quit()


func _run(path: String, id: String) -> void:
	var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var recs: Array = j.get("props", j.get("records", [])) if j is Dictionary else j
	for r: Variant in recs:
		if not (r is Dictionary) or str(r.get("id", "")) != id:
			continue
		var rec: Dictionary = r
		if OS.get_cmdline_user_args().has("--pass2"):
			rec = (load("res://tools/fixes/house_hillside_pass2.gd") as GDScript).new().call("patched", r, Callable())
		var spec: Dictionary = rec["building_spec"]
		var doc: Dictionary = spec["plan"]
		var top := HouseDoc.wall_top_m(doc)
		var pcs := RoofPieces.normalize(spec.get("roof_pieces", []))
		var m := RoofPieces.model(pcs, {-1: top}, 0.0)
		for pm: Dictionary in m["pieces"]:
			print("piece ", pm["id"], " ", pm["kind"], " eave_y %.2f apex %.2f corners " % [pm["eave_y"], pm["apex"]], pm["corners"])
		var geo := RoofPieces.dormer_geometry(m)
		var kinds := {}
		for f: Dictionary in geo["faces"]:
			var k := "%s/%s" % [f["piece"], f["kind"]]
			var e: Array = kinds.get(k, [0, INF, -INF, f["out"]])
			e[0] = int(e[0]) + 1
			for v: Vector3 in (f["tri"] as Array):
				e[1] = minf(e[1], v.y)
				e[2] = maxf(e[2], v.y)
			kinds[k] = e
		print("faces ", kinds)
		for w: Dictionary in geo["windows"]:
			print("window ", w)
		var fp := HouseDoc.storey_footprint(doc, HouseDoc.count(doc) - 1)
		var ol := RoofPieces.outline_of(m, fp)
		print("outline fallback=", ol["fallback"], " ", ol["poly"])
		for s: Dictionary in RoofTrim._edge_segments(m, ol["poly"]):
			print("  edge ", s)
