extends SceneTree

## What WaterAreaMesh makes of saved OSM caches (read only, headless): per site the
## bodies the builder would draw, each one's cell, grid nodes, vertices and solve
## time, then the whole build_water_node() on a synthetic ground (a gentle fall to
## the south-east with a shallow trough along every waterway line, since a headless
## run has no DEM). Nothing is written.
## Run (point APPDATA at a scratch folder so the engine writes its logs there):
##   Godot --headless --path . --script tools/diag/water_area_probe.gd -- --dir=<osm_vectors folder> [--only=<substring>]
## e.g. --only=52.5154 (Berlin), --only=45.5588, --only=43.7983.

const BuildingServiceScript := preload("res://core/terrain/building_service.gd")


func _initialize() -> void:
	var dir_path := ""
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--dir="):
			dir_path = a.substr(6)
		elif a.begins_with("--only="):
			only = a.substr(7)
	var da := DirAccess.open(dir_path)
	if da == null:
		print("water_area_probe: cannot open '%s'" % dir_path)
		quit(1)
		return
	var names: Array = []
	for f in da.get_files():
		if f.begins_with("osm_v6_") and f.ends_with(".json") and (only.is_empty() or f.contains(only)):
			names.append(f)
	names.sort()
	for n in names:
		_site(dir_path.path_join(n), n)
	quit(0)


func _site(path: String, name: String) -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		return
	var pay := BuildingServiceScript.deserialize_payload(parsed as Dictionary)
	var water: Array = pay["water"]
	if water.is_empty():
		print("%s: no water" % name)
		return
	var still: Array = []
	var lines: Array = []
	for item in water:
		if item is Dictionary and (item as Dictionary).has("centerline"):
			var cl: Variant = (item as Dictionary)["centerline"]
			if cl is PackedVector2Array:
				lines.append(cl)
			continue
		still.append(item)
	var line_pts: Array = []
	for l_v in lines:
		line_pts.append(l_v)
	var ground := func(x: float, z: float) -> float:
		var d := 1.0e9
		for l_v in line_pts:
			var l: PackedVector2Array = l_v
			for i in l.size() - 1:
				if absf(x - l[i].x) > 400.0 and absf(x - l[i + 1].x) > 400.0:
					continue
				var cp := Geometry2D.get_closest_point_to_segment(Vector2(x, z), l[i], l[i + 1])
				d = minf(d, Vector2(x, z).distance_to(cp))
		var trough := 0.0
		if d < 1.0e8:
			trough = -2.0 * exp(-d / 60.0) + 0.0
		return 20.0 - 0.0004 * (x + z) + trough + 0.6 * sin(x * 0.011) * cos(z * 0.013)
	print("== %s: %d water items (%d waterway lines)" % [name, water.size(), lines.size()])
	var drawn := OsmWaterClean.draw_list(still, Vector2.ZERO, 200)
	print("%-10s %6s %7s %8s %9s %8s %7s" % ["kind", "pts", "cell", "nodes", "vertices", "solve", "area_ha"])
	var tot_ms := 0.0
	var tot_v := 0
	var shown := 0
	for item in drawn:
		if not (item is Dictionary):
			continue
		var poly: PackedVector2Array = (item as Dictionary).get("points", PackedVector2Array())
		if poly.size() < 3:
			continue
		var ring := WaterAreaMesh.open_ring(poly)
		var area := WaterAreaMesh.ring_area(ring)
		if area < 200.0:
			continue
		var kind := str((item as Dictionary).get("kind", "water"))
		var flowing := WaterBuilder._is_flowing(kind)
		var cell := WaterAreaMesh.fit_cell(ring, WaterAreaMesh.cell_for(ring, flowing, Vector2.ZERO))
		var t0 := Time.get_ticks_usec()
		var res: Dictionary
		if flowing:
			var near: Array = []
			var lo := ring[0]
			var hi := ring[0]
			for p in ring:
				lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
				hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
			var box := Rect2(lo, hi - lo)
			for l_v in lines:
				var l2: PackedVector2Array = l_v
				var b := Rect2(l2[0], Vector2.ZERO)
				for q in l2:
					b = b.expand(q)
				if b.intersects(box):
					near.append(l2)
			res = WaterAreaMesh.solve_river(ring, cell, near, ground)
		else:
			res = WaterAreaMesh.solve_lake(ring, cell)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		var nodes := WaterAreaMesh.est_nodes(ring, cell)
		var verts := int(res.get("verts", 0))
		tot_ms += ms
		tot_v += verts
		shown += 1
		if shown <= 25 or flowing:
			print("%-10s %6d %6.1fm %8d %9d %6.0fms %7.2f%s" % [kind, ring.size(), cell, nodes, verts, ms,
				area / 10000.0, "" if not res.is_empty() else "   (fallback)"])
	print("bodies %d  solve total %.0f ms  vertices %d" % [shown, tot_ms, tot_v])
	WaterAreaMesh.memo_clear()
	var elev := PackedFloat32Array([20.0, 20.0, 20.0, 20.0])
	var t1 := Time.get_ticks_usec()
	var node := WaterBuilder.build_water_node(still, elev, 2, 8000.0, 20.0, PackedFloat32Array(), 0, 0.0, 0.0,
		Vector2.ZERO, {"lines": lines, "height_fn": ground})
	var ms_all := float(Time.get_ticks_usec() - t1) / 1000.0
	var meshes := 0
	var verts_all := 0
	if node != null:
		for c in node.get_children():
			if c is MeshInstance3D and (c as MeshInstance3D).mesh != null:
				meshes += 1
				var m := (c as MeshInstance3D).mesh
				for si in m.get_surface_count():
					var arr := m.surface_get_arrays(si)
					verts_all += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		node.free()
	print("build_water_node (synchronous, cold memo): %.0f ms, %d meshes, %d vertices, memo %s" % [
		ms_all, meshes, verts_all, str(WaterAreaMesh.memo_stats())])
	var t2 := Time.get_ticks_usec()
	var node2 := WaterBuilder.build_water_node(still, elev, 2, 8000.0, 20.0, PackedFloat32Array(), 0, 0.0, 0.0,
		Vector2.ZERO, {"lines": lines, "height_fn": ground})
	print("build_water_node again (memo warm): %.0f ms" % (float(Time.get_ticks_usec() - t2) / 1000.0))
	if node2 != null:
		node2.free()
	WaterAreaMesh.memo_clear()
