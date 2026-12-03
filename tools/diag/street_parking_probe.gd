extends RefCounted

## What a site's streets offer for parking (F-041 P8). A -RunScript probe:
## the car edges near the site centre with their class and parking tags, the
## foot-only ways, and the buildings near the convoy's spots. Read-only.
##   tools\harness.ps1 -World berlin -RunScript res://tools/diag/street_parking_probe.gd


func run(main: Node, _harness: Node) -> Dictionary:
	var ld: Node = main.find_child("TerrainLoader", true, false)
	if ld == null:
		return {"ok": false, "reason": "no loader"}
	var g: RoadGraph = ld.call("road_graph", true)
	var c := SiteCentre.xz(main)
	print("spprobe centre %.1f, %.1f  nodes %d edges %d" % [c.x, c.y, g.node_count(), g.e_a.size()])
	var seen := {}
	var rows: Array = []
	for e in g.e_a.size():
		var a := g.nodes[g.e_a[e]]
		var b := g.nodes[g.e_b[e]]
		var q := Geometry2D.get_closest_point_to_segment(c, a, b)
		var d := q.distance_to(c)
		if d > 160.0:
			continue
		var wi := g.e_way[e]
		if seen.has(wi):
			continue
		seen[wi] = true
		var w := g.way_of(e)
		rows.append([d, "%6.1f m  %-14s ow %2d  half %.1f  %s  %s" % [d, str(w.get("cls", "")), int(w.get("ow", 0)),
			float(g.e_half[e]), str(w.get("name", "")), str(w.get("park", {}))]])
	rows.sort_custom(func(p: Array, q2: Array) -> bool: return float(p[0]) < float(q2[0]))
	for r in rows.slice(0, 40):
		print("spprobe car  " + str(r[1]))
	var roads: Array = ld.call("get_osm_roads") if ld.has_method("get_osm_roads") else []
	var foot := 0
	for rd in roads:
		var tags: Dictionary = (rd as Dictionary).get("tags", {})
		if RoadRules.allowed(tags, "car"):
			continue
		var pts: PackedVector2Array = (rd as Dictionary).get("points", PackedVector2Array())
		var best := INF
		for i in pts.size() - 1:
			best = minf(best, Geometry2D.get_closest_point_to_segment(c, pts[i], pts[i + 1]).distance_to(c))
		if best < 120.0:
			foot += 1
			if foot <= 15:
				print("spprobe foot %6.1f m  %s  %s" % [best, str(tags.get("highway", "")), str(tags.get("name", ""))])
	var bld: Array = ld.call("get_osm_buildings") if ld.has_method("get_osm_buildings") else []
	var near_b := 0
	for bd in bld:
		var poly: PackedVector2Array = (bd as Dictionary).get("points", (bd as Dictionary).get("footprint", PackedVector2Array()))
		if poly.size() < 3:
			continue
		if poly[0].distance_to(c) < 140.0:
			near_b += 1
			if Geometry2D.is_point_in_polygon(c, poly):
				print("spprobe the centre is inside a building")
	print("spprobe buildings within 140 m: %d of %d, foot ways within 120 m: %d" % [near_b, bld.size(), foot])
	return {"ok": true}
