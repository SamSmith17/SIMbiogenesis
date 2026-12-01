extends RefCounted

## F-005 Phase 0.1 spike (console + shots, read-only): what a coastal site
## looks like today. Per DEM layer (base, detail): the source served, share of
## cells exactly 0 / below 0 / under 1 m, and the "DEM sea" (10th percentile
## of the low component touching the grid border). Shots look out to sea.
##
##   tools\harness.ps1 -World newport -RunScript res://tools/checks/coast_probe.gd -Label coast_probe

var _dir := "user://screenshots/coast_probe"


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var loader := main.get_node_or_null("TerrainLoader")
	if loader == null:
		loader = main.find_child("TerrainLoader", true, false)
	if loader == null:
		print("coast-probe: FAIL no TerrainLoader")
		return {"ok": false}
	var lat := float(loader.get("_lat"))
	var lon := float(loader.get("_lon"))
	var half := float(loader.get("_half_extent"))
	var dhalf := float(loader.get("_detail_half_extent"))
	var centre := float(loader.get("_built_center_elev"))
	print("coast-probe: site %.4f, %.4f  base half %.0f m  detail half %.0f m  centre elev %.2f" % [
		lat, lon, half, dhalf, centre])
	var out := {"lat": lat, "lon": lon, "centre_elev": centre}
	out["base"] = _layer("base", loader.get("_elev_grid"), int(loader.get("_elev_cols")),
		int(loader.get("_elev_rows")), ElevationService.cached_dem_source(lat, lon, "base", half), half)
	out["detail"] = _layer("detail", loader.get("_detail_elev_grid"), int(loader.get("_detail_elev_cols")),
		int(loader.get("_detail_elev_rows")), ElevationService.cached_dem_source(lat, lon, "detail", dhalf), dhalf)

	# Ground along a west transect (the ocean side at Newport).
	var line := []
	for i in 16:
		var x := -250.0 * float(i)
		line.append("%.0f:%.2f" % [x, float(loader.call("_ground_height_at", x, 0.0)) + centre])
	print("coast-probe: ground west of centre (m: elev) ", ", ".join(PackedStringArray(line)))
	out["transect_w"] = line

	# Shots: drone-style views to the west and south-west.
	main.set("time_scale", 0.0)
	main.set("day_time", 13.0)
	var ui := main.get_node_or_null("UILayer")
	if ui is CanvasLayer:
		(ui as CanvasLayer).visible = false
	var cam := Camera3D.new()
	cam.far = 40000.0
	main.add_child(cam)
	cam.make_current()
	var gy := float(loader.call("_ground_height_at", 0.0, 0.0))
	var views := [
		["00_beach_eye", Vector3(-2200, float(loader.call("_ground_height_at", -2200.0, 0.0)) + 1.7, 0), Vector3(-4000, float(loader.call("_ground_height_at", -2200.0, 0.0)) + 1.0, 0)],
		["01_west_low", Vector3(300, gy + 40, 0), Vector3(-1500, gy, 0)],
		["02_west_high", Vector3(800, gy + 400, 0), Vector3(-3000, gy, 0)],
		["03_sw_aerial", Vector3(1500, gy + 1500, 1500), Vector3(-1500, gy, -500)],
		["04_far_ocean", Vector3(0, gy + 3000, 4000), Vector3(-10000, gy, -2000)],
	]
	for v in views:
		cam.global_position = v[1]
		cam.look_at(v[2], Vector3.UP)
		for _f in 20:
			await tree.process_frame
		var img := main.get_viewport().get_texture().get_image()
		img.save_png("%s/%s.png" % [_dir, v[0]])
		print("coast-probe: shot ", v[0])
	cam.queue_free()
	var f := FileAccess.open("%s/coast_probe.json" % _dir, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(out, "  "))
	print("coast-probe: PASS done")
	return {"ok": true}


func _layer(tag: String, grid_v: Variant, cols: int, rows: int, source: String, half: float) -> Dictionary:
	var grid: PackedFloat32Array = grid_v if grid_v is PackedFloat32Array else PackedFloat32Array()
	var n := grid.size()
	if n == 0 or cols * rows != n:
		print("coast-probe: %s: no grid (%d cells, %dx%d)" % [tag, n, cols, rows])
		return {"cells": n}
	var zero := 0
	var neg := 0
	var nan := 0
	var low1 := 0
	var mn := INF
	var mx := -INF
	for v in grid:
		if is_nan(v):
			nan += 1
			continue
		if v == 0.0:
			zero += 1
		if v < 0.0:
			neg += 1
		if v < 1.0:
			low1 += 1
		mn = minf(mn, v)
		mx = maxf(mx, v)
	# Border-connected low component (cells <= 1.0 m), 4-connected.
	var seen := PackedByteArray()
	seen.resize(n)
	var q := PackedInt32Array()
	for c in cols:
		for r in [0, rows - 1]:
			q.append(r * cols + c)
	for r in rows:
		for c in [0, cols - 1]:
			q.append(r * cols + c)
	var comp := PackedFloat32Array()
	var head := 0
	while head < q.size():
		var i := q[head]
		head += 1
		if i < 0 or i >= n or seen[i] == 1:
			continue
		var v := grid[i]
		if is_nan(v) or v > 1.0:
			continue
		seen[i] = 1
		comp.append(v)
		var r := i / cols
		var c := i % cols
		if c > 0: q.append(i - 1)
		if c < cols - 1: q.append(i + 1)
		if r > 0: q.append(i - cols)
		if r < rows - 1: q.append(i + cols)
	var sea := NAN
	var cmin := NAN
	var cmax := NAN
	if comp.size() > 0:
		var arr := Array(comp)
		arr.sort()
		sea = float(arr[int(arr.size() * 0.1)])
		cmin = float(arr[0])
		cmax = float(arr[arr.size() - 1])
	var cell_m := 2.0 * half / float(maxi(cols - 1, 1))
	print("coast-probe: %s [%s] %dx%d (%.1f m/cell)  zero %.1f%%  <0 %.1f%%  NaN %.1f%%  <1m %.1f%%  min %.2f max %.1f  border-sea %d cells (%.1f%%) p10 %.2f min %.2f max %.2f" % [
		tag, source, cols, rows, cell_m, 100.0 * zero / n, 100.0 * neg / n, 100.0 * nan / n,
		100.0 * low1 / n, mn, mx, comp.size(), 100.0 * comp.size() / n, sea, cmin, cmax])
	return {"source": source, "cols": cols, "rows": rows, "cell_m": cell_m,
		"zero": zero, "neg": neg, "nan": nan, "low1": low1, "min": mn, "max": mx,
		"sea_cells": comp.size(), "sea_p10": sea, "sea_min": cmin, "sea_max": cmax}
