extends RefCounted

## Every piece in a house: its box against what is drawn, and the floor you
## stand on at its spot (RunScript, read only).

func run(main: Node, _h: Node) -> Dictionary:
	var layer := PlacedPropService._layer_for_main(main)
	for rec: Dictionary in layer.props:
		if not (rec.get("building_spec") is Dictionary) or PlacedPropHosts.children_of(layer, str(rec["id"])).is_empty():
			continue
		var hid := str(rec["id"])
		var doc := HouseSpaces.house_doc(main, hid)
		var hxf := HouseSpaces.house_frame(main, rec)
		print("hitems house %s storeys %d floors %s" % [hid, HouseDoc.count(doc), HouseDoc.storey_y(doc, 1)])
		for it: Dictionary in HouseSpaces.items(main, hid, doc):
			var pid := str(it["room_prop"]) if str(it["kind"]) == "fixture" else str(it["id"])
			var n := PlacedPropRuntime.find_by_prop_id(main, pid)
			var lo := INF
			var hi := -INF
			var vis := 0
			for m: Node in n.find_children("*", "MeshInstance3D", true, false):
				var mi := m as MeshInstance3D
				if mi.is_visible_in_tree() and mi.mesh != null:
					vis += 1
					var b := (hxf.affine_inverse() * mi.global_transform) * mi.mesh.get_aabb()
					lo = minf(lo, b.position.y)
					hi = maxf(hi, b.end.y)
			var sy := HouseDoc.storey_y(doc, int(it["storey"]))
			var c: Vector2 = it["centre"]
			var a := hxf * Vector3(c.x, sy + 1.9, c.y)
			var q := PhysicsRayQueryParameters3D.create(a, a - Vector3(0, 6, 0))
			var ex: Array[RID] = []
			var floor_y := NAN
			for _i in 6:
				q.exclude = ex
				var r := main.get_viewport().get_camera_3d().get_world_3d().direct_space_state.intersect_ray(q)
				if r.is_empty():
					break
				if hid in str((r["collider"] as Node).get_path()):
					floor_y = (hxf.affine_inverse() * (r["position"] as Vector3)).y
					break
				ex.append(r["rid"])
			print("hitems %-18s %s s%d size %s h %.2f centre (%.2f, %.2f) sy %.2f drawn y %.2f..%.2f (%d meshes) floor hit %.2f %s" % [it["label"], it["kind"],
				it["storey"], it["size"], HousePick3D.item_height(it), c.x, c.y, sy, lo - sy, hi - sy, vis, floor_y - sy, PlacedPropService.get_prop_record(main, pid).get("flatpack_spec", {}).get("type", "")])
	return {"ok": true}
