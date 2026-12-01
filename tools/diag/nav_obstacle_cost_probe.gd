extends RefCounted
## What building the people's nav obstacles costs on a dense map (F-041 P0,
## the Berlin festival-mode freeze). RunScript, sandbox only, read-only:
##   tools\harness.ps1 -World berlin -RunScript res://tools/diag/nav_obstacle_cost_probe.gd -Label nav_obstacles
## Prints the OSM building / road / segment counts, the time of
## BuildingBuilder.resolve_building_params and NpcBuildingNav.nearest_road_point
## per building (sampled), the whole-map estimate, and — for the bridge's
## real obstacle collection — its time with the current code.

var _tree: SceneTree


func _wait(secs: float) -> void:
	await _tree.create_timer(secs, true, false, true).timeout


func run(main: Node, _harness: Node) -> Dictionary:
	_tree = main.get_tree()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader == null:
		print("navobst: no loader")
		return {"ok": false}
	var t0 := Time.get_ticks_msec()
	while not bool(loader.get("load_completed")) and Time.get_ticks_msec() - t0 < 600000:
		await _wait(1.0)
	var buildings: Array = loader.call("get_osm_buildings")
	var roads: Array = loader.call("get_osm_roads")
	var segs := 0
	for r in roads:
		var pts: Variant = (r as Dictionary).get("points", PackedVector2Array())
		if pts is PackedVector2Array:
			segs += maxi((pts as PackedVector2Array).size() - 1, 0)
	print("navobst: %d buildings, %d roads, %d road segments" % [buildings.size(), roads.size(), segs])
	var n := mini(buildings.size(), 40)
	var t_res := 0
	var t_near := 0
	var t_idx := 0
	var idx_built := Time.get_ticks_usec()
	var index := NpcBuildingNav.road_index(roads)
	idx_built = Time.get_ticks_usec() - idx_built
	var agree := 0
	for k in n:
		var rec: Dictionary = buildings[k * maxi(buildings.size() / maxi(n, 1), 1)]
		var a := Time.get_ticks_usec()
		var params := BuildingBuilder.resolve_building_params(rec, {})
		t_res += Time.get_ticks_usec() - a
		var poly: PackedVector2Array = params.get("poly", PackedVector2Array())
		if poly.size() < 3:
			continue
		var mid := NpcBuildingNav.centroid(poly)
		a = Time.get_ticks_usec()
		var p1: Variant = NpcBuildingNav.nearest_road_point(roads, mid)
		t_near += Time.get_ticks_usec() - a
		a = Time.get_ticks_usec()
		var p2: Variant = NpcBuildingNav.nearest_road_point_indexed(index, mid)
		t_idx += Time.get_ticks_usec() - a
		if (p1 == null and p2 == null) or (p1 is Vector2 and p2 is Vector2 and (p1 as Vector2).distance_to(p2) < 1e-3):
			agree += 1
	var per_res := float(t_res) / maxf(n, 1) / 1000.0
	var per_near := float(t_near) / maxf(n, 1) / 1000.0
	var per_idx := float(t_idx) / maxf(n, 1) / 1000.0
	print("navobst: per building resolve %.2f ms, nearest road (scan) %.2f ms, (indexed) %.3f ms; index built in %.0f ms; %d of %d agree"
		% [per_res, per_near, per_idx, idx_built / 1000.0, agree, n])
	print("navobst: whole map with the scan ≈ %.0f s; with the index ≈ %.1f s"
		% [buildings.size() * (per_res + per_near) / 1000.0, buildings.size() * (per_res + per_idx) / 1000.0])
	# Where the bridge's collection spends its time, phase by phase.
	var c := Vector2.ZERO
	var reach := 300.0 + NpcPopulationBridge.NAV_OBSTACLE_PAD_M
	var tf := Time.get_ticks_usec()
	var near: Array = []
	for item in buildings:
		if NpcPopulationBridge._points_near_square((item as Dictionary).get("points"), c, reach):
			near.append(item)
	tf = Time.get_ticks_usec() - tf
	var ts := 0
	var tr := 0
	var te := 0
	for item in near:
		var rec: Dictionary = item
		var a3 := Time.get_ticks_usec()
		var st: Dictionary = loader.call("get_building_style_for", rec)
		ts += Time.get_ticks_usec() - a3
		a3 = Time.get_ticks_usec()
		var pr := BuildingBuilder.resolve_building_params(rec, st)
		tr += Time.get_ticks_usec() - a3
		var poly: PackedVector2Array = pr.get("poly", PackedVector2Array())
		if poly.size() < 3:
			continue
		a3 = Time.get_ticks_usec()
		var mid := NpcBuildingNav.centroid(poly)
		var att: Variant = NpcBuildingNav.nearest_road_point_indexed(index, mid)
		NpcBuildingNav.nav_entry(poly, pr.get("elements", []) as Array,
			att if att is Vector2 else Vector2.ZERO, true, false)
		te += Time.get_ticks_usec() - a3
	var tw := Time.get_ticks_usec()
	var water: Array = loader.call("get_still_water_polygons")
	tw = Time.get_ticks_usec() - tw
	var tp := Time.get_ticks_usec()
	var solids: Array = loader.call("nav_solid_footprints", {})
	tp = Time.get_ticks_usec() - tp
	print("navobst: phases ms — filter %d (%d near), style %d, resolve %d, door+walls %d, water %d (%d), solids %d (%d)"
		% [tf / 1000, near.size(), ts / 1000, tr / 1000, te / 1000, tw / 1000, water.size(), tp / 1000, solids.size()])
	var sgv := ServiceLocator.graph()
	var bridge = sgv.call("npc_population_bridge") if sgv != null else null
	if bridge != null and bridge.has_method("_collect_nav_obstacles"):
		var a2 := Time.get_ticks_msec()
		var reg = bridge.call("registry_for", main)
		var obs: Array = bridge.call("_collect_nav_obstacles", main, reg, Vector2(0, 0), 300.0)
		print("navobst: bridge collection for a 300 m region round the origin: %d obstacles in %d ms"
			% [obs.size(), Time.get_ticks_msec() - a2])
	return {"ok": agree == n}
