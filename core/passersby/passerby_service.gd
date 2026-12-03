class_name PasserbyService
extends RefCounted

## Owns a site's passers-by stream (F-041 P11): builds the walk graph from the
## loader's OSM roads on a worker thread, makes the PasserbyStream once it is
## ready and hands it to CrowdRenderer. The population bridge keeps one of
## these (`passersby_service()`); it never gives a walker to a population
## engine, a demand override or the graph. Duck-typed on the loader so a
## selftest can feed it a stub.

var _task := -1
var _out: Dictionary = {}
var _key := ""
var _graph: RoadGraph = null
var _stream: PasserbyStream = null
var _stream_key := ""
var graph_stats: Dictionary = {}


## The mode in force: the world's own (`passersby: {mode}` in world.json) when
## it has one, else the player's display pref.
static func effective_mode(world_rec: Dictionary, pref: String) -> String:
	var p: Variant = world_rec.get("passersby", null)
	if p is Dictionary and (p as Dictionary).has("mode"):
		return PasserbyRates.valid_mode(str((p as Dictionary)["mode"]))
	return PasserbyRates.valid_mode(pref)


## A seed from the world's identity (stable between runs of one world).
static func seed_for(world_id: String, lat: float, lon: float) -> int:
	var s := world_id if not world_id.is_empty() else "%.4f,%.4f" % [lat, lon]
	return s.hash() & PasserbyStream.M32


## The stream for `mode`, or null (off, no roads, graph still building).
## `loader` needs get_osm_roads() and a site centre (SiteCentre.xz).
func update(loader: Node, mode: String, world_id: String = "") -> PasserbyStream:
	var scale := PasserbyRates.mode_scale(mode)
	if scale <= 0.0 or loader == null or not loader.has_method("get_osm_roads"):
		_drop()
		return null
	var roads: Array = loader.call("get_osm_roads")
	if roads.is_empty():
		return null
	var centre: Vector2 = SiteCentre.xz(loader)
	var key := "%s|%d,%d" % [RoadGraph.payload_signature(roads), roundi(centre.x), roundi(centre.y)]
	if _graph == null or key != _key:
		if _task < 0:
			_start(roads, centre, key)
		if _task >= 0:
			if not WorkerThreadPool.is_task_completed(_task):
				return null
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1
			var g: Variant = _out.get("graph")
			if g is RoadGraph:
				_graph = g
				_key = str(_out.get("key", ""))
				graph_stats = {"nodes": _graph.node_count(), "edges": _graph.edge_count(),
					"ms": float(_out.get("ms", 0.0))}
				_stream = null
		if _graph == null or _key != key:
			return null
	var lat := float(loader.get("_lat")) if loader.get("_lat") != null else 0.0
	var lon := float(loader.get("_lon")) if loader.get("_lon") != null else 0.0
	var sk := "%s|%s|%d" % [key, mode, seed_for(world_id, lat, lon)]
	if _stream == null or sk != _stream_key:
		_stream = PasserbyStream.new(_graph, {"seed": seed_for(world_id, lat, lon), "scale": scale})
		_stream_key = sk
	return _stream


func _start(roads: Array, centre: Vector2, key: String) -> void:
	_out = {}
	_task = WorkerThreadPool.add_task(_build_job.bind(_out, roads, centre, key), false, "walk graph")


static func _build_job(out: Dictionary, roads: Array, centre: Vector2, key: String) -> void:
	var t0 := Time.get_ticks_usec()
	out["graph"] = WalkGraph.build(roads, centre)
	out["key"] = key
	out["ms"] = float(Time.get_ticks_usec() - t0) / 1000.0


func _drop() -> void:
	_stream = null
	_stream_key = ""


## Finish a build still running (the service dies with its owner).
func wait() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
