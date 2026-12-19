extends RefCounted
## Where a placed house stands on its ground (NOT a check): for each placed
## house, the ground round it against its lower floor, and every mapped solar
## array near it in the house's own frame with how its panels were laid.
##   tools\harness.ps1 -World <world> -RunScript res://tools/diag/house_site_probe.gd -Label house_site


func run(main: Node, _harness: Node) -> Dictionary:
	var loader := main.find_child("TerrainLoader", true, false)
	if loader == null:
		return {"ok": false, "note": "no terrain"}
	for rec_v: Variant in loader.call("placed_prop_records"):
		var rec: Dictionary = rec_v
		if str(rec.get("model_id", "")) != "parametric_building":
			continue
		var spec: Dictionary = rec.get("building_spec", {})
		var o := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
		var yaw := float(rec.get("yaw", 0.0))
		var xf := HouseSpaces.house_frame(main, rec)
		print("house %s: floor at y %.2f, yaw %.1f, y_offset %.2f" % [str(rec.get("id", "")), xf.origin.y, yaw, float(rec.get("y_offset", 0.0))])
		for z: float in [-9.0, -7.0, -5.5, 0.0, 5.5, 7.0, 9.0, 12.0]:
			var row := ""
			for x: float in [-15.0, -13.0, -8.0, 0.0, 8.0, 13.0, 15.0, 18.0, 22.0]:
				var w := StructureEarthworks.to_world(Vector2(x, z), o, yaw)
				row += "%7.2f" % (float(loader.call("ground_without_structures", w.x, w.y)) - xf.origin.y)
			print("  ground over floor, z %5.1f:%s   (x -15 -13 -8 0 8 13 15 18 22)" % [z, row])
		var inv := xf.affine_inverse()
		var n := int(loader.get("_solar_arrays").size())
		for i in n:
			var a: Dictionary = loader.get("_solar_arrays")[i]
			var poly: PackedVector2Array = a["poly"]
			var c := SolarArrayBuilder.centroid(poly)
			if c.distance_to(o) > 60.0:
				continue
			var s := ""
			for q in poly:
				var l: Vector3 = inv * Vector3(q.x, xf.origin.y, q.y)
				s += "(%.2f, %.2f) " % [l.x, l.z]
			print("  solar %d: on_roof %s, %d drawn of %d, tilt %.1f az %.0f, outline in the house frame: %s" % [i,
				str(a.get("on_roof", false)), int(a.get("drawn_count", 0)), int(a.get("panel_count", 0)),
				float(a.get("tilt", 0.0)), float(a.get("azimuth", 0.0)), s])
	return {"ok": true}
