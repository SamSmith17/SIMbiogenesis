class_name RoadGraphCache
extends RefCounted

## The road graph kept on disk (F-041 P7), beside the OSM cache it is made
## from: user://terrain_cache/road_graph/rg_v1_<lat>_<lon>_<osm half>_<region>.json,
## with the OSM payload's signature inside, so a re-fetched payload rebuilds
## it. The OSM cache itself is never touched. `build_cached` is safe to run
## on a worker thread (pure graph + file I/O).

const DIR := "user://terrain_cache/road_graph/"


static func path_for(lat: float, lon: float, osm_half: float, region_half: float,
		centre: Vector2) -> String:
	return "%srg_v%d_%.4f_%.4f_%d_%d_%d_%d.json" % [DIR, RoadGraph.VERSION, lat, lon,
		roundi(osm_half), roundi(region_half), roundi(centre.x / 100.0), roundi(centre.y / 100.0)]


static func load_graph(path: String, sig: String) -> RoadGraph:
	if not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary) or str((parsed as Dictionary).get("sig", "")) != sig:
		return null
	var gd: Variant = (parsed as Dictionary).get("graph")
	return RoadGraph.from_dict(gd) if gd is Dictionary else null


static func save_graph(path: String, sig: String, g: RoadGraph) -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"sig": sig, "graph": g.to_dict()}))
	f.close()


## The graph from disk when its signature matches, else built and saved.
## {graph, from_cache, ms}.
static func build_cached(path: String, roads: Array, opts: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var sig := RoadGraph.payload_signature(roads)
	var g := load_graph(path, sig)
	var cached := g != null
	if g == null:
		g = RoadGraph.build(roads, opts)
		save_graph(path, sig, g)
	return {"graph": g, "from_cache": cached, "ms": float(Time.get_ticks_usec() - t0) / 1000.0}
