class_name FloodRuntime
extends Node
## The floods of a world, worked out (F-048 slice 9): Main child "Floods", made by the ExtremeWeather
## director while a flood is in force. It waits for the water network's drainage grid, reads the ground
## on it and builds the land (HAND, segments, rating curves) on ONE WorkerThreadPool task (shared by
## every flood), then each record's stage tables and mesh arrays on another. Tasks are always waited
## on. Memoised by the record and the drainage grid (WaterNetwork's generation and revision), so
## changed ground works it out again.
##
## It never moves anything on the clock: the queries read FloodStage's tables, and the drawn water
## (FloodSurface) follows the clock itself.

signal map_ready(id: String)

const NODE_NAME := "Floods"
## Water this deep stops a person, m (an ESTIMATE: ankle to shin; NWS "turn around, don't drown" is 6 in).
const WALK_STOP_M := 0.15
## A flood is worked out only while the clock is within this many hours of it, or it is asked for
## (want()): a world with many generated floods years apart must not solve them all at load.
const IN_PLAY_H := 72.0

class Job extends RefCounted:
	var result := {}
	var ms := 0.0

var _floods := {}
var _main: Node = null
var _wanted := {}
var _land := {}
var _land_sig := ""
var _land_task := -1
var _land_job: Job = null
var _land_ms := 0.0
var _sampler: Object = null
var _lines: Array = []
var _areas: Array = []
var _drain: Dictionary = {}
var _fetch_wait := 0.0
var _hooked := false
## The drainage changed since the land was made: look again once the network is idle.
var _stale := false
## Main-thread ms of the last hand-over to the worker and of the last surface (for checks).
var prep_ms := 0.0
var surf_ms := 0.0


static func find(main: Node) -> FloodRuntime:
	return main.get_node_or_null(NODE_NAME) as FloodRuntime if main != null else null


func _ready() -> void:
	set_process(false)


## Hands it the world's list (the director does, only while extreme weather is on).
func set_events(list: Array, main: Node) -> void:
	_main = main
	var keep := {}
	for e: Variant in list:
		var ev := e as Dictionary
		var id := str(ev.get("id", ""))
		keep[id] = true
		var sig := hash([ev, SiteCentre.xz(main).snapped(Vector2(50.0, 50.0))])
		if _floods.has(id) and int((_floods[id] as Dictionary)["sig"]) == sig:
			continue
		_drop(id)
		_floods[id] = {"ev": ev.duplicate(true), "sig": sig, "status": "waiting", "job": null, "task": -1,
			"map": {}, "surface": null, "t_solve": 0.0, "t0": 0.0, "land_sig": ""}
	for id: String in _floods.keys():
		if not keep.has(id):
			_drop(id)
	set_process(_busy())


## Asks for one to be worked out whatever the clock says (the panel's Watch).
func want(id: String) -> void:
	if _floods.has(id):
		_wanted[id] = true
		set_process(true)


func _in_play(ev: Dictionary, id: String) -> bool:
	var now_h := _now_h()
	if _wanted.has(id) or not is_finite(now_h):
		return true
	return now_h >= FloodEvent.start_h(ev) - IN_PLAY_H and now_h <= FloodEvent.end_h(ev) + IN_PLAY_H


func _drop(id: String) -> void:
	if not _floods.has(id):
		return
	var f: Dictionary = _floods[id]
	if int(f["task"]) >= 0:
		WorkerThreadPool.wait_for_task_completion(int(f["task"]))
	var sf: Variant = f["surface"]
	if sf is Node and is_instance_valid(sf):
		(sf as Node).get_parent().remove_child(sf as Node)
		(sf as Node).queue_free()
	_floods.erase(id)
	_wanted.erase(id)


func _busy() -> bool:
	if _land_task >= 0 or (_stale and not _floods.is_empty()):
		return true
	for id: String in _floods:
		if str((_floods[id] as Dictionary)["status"]) not in ["ready", "no_streams"]:
			return true
	return false


func ids() -> Array:
	return _floods.keys()


func ev_of(id: String) -> Dictionary:
	return (_floods[id] as Dictionary)["ev"] if _floods.has(id) else {}


func map_of(id: String) -> Dictionary:
	return (_floods[id] as Dictionary)["map"] if _floods.has(id) and str((_floods[id] as Dictionary)["status"]) == "ready" else {}


func surface_of(id: String) -> FloodSurface:
	if not _floods.has(id):
		return null
	var s: Variant = (_floods[id] as Dictionary)["surface"]
	return s as FloodSurface if s is FloodSurface and is_instance_valid(s) else null


## {status: none | waiting | land | solving | ready | no_streams, land_s, solve_s, segments, river_mapped}.
func state(id: String) -> Dictionary:
	if not _floods.has(id):
		return {"status": "none"}
	var f: Dictionary = _floods[id]
	var out := {"status": str(f["status"]), "land_s": _land_ms / 1000.0, "solve_s": float(f["t_solve"]),
		"segments": int(_land.get("ns", 0)), "river_mapped": bool(_land.get("river_mapped", false))}
	return out


func land() -> Dictionary:
	return _land


func _now_h() -> float:
	return float(_main.call("get_absolute_hours")) if _main != null and is_instance_valid(_main) else NAN


func _process(delta: float) -> void:
	_start_land(delta)
	_poll_land()
	for id: String in _floods.keys():
		var f: Dictionary = _floods[id]
		match str(f["status"]):
			"waiting":
				if _land.is_empty() or not _in_play(f["ev"], id):
					continue
				if int(_land.get("ns", 0)) == 0:
					f["status"] = "no_streams"
					continue
				var job := Job.new()
				f["job"] = job
				f["land_sig"] = _land_sig
				f["t0"] = Time.get_ticks_usec()
				f["task"] = WorkerThreadPool.add_task(_solve.bind(job, f["ev"], _land, SiteCentre.xz(_main)))
				f["status"] = "solving"
			"solving":
				if WorkerThreadPool.is_task_completed(int(f["task"])):
					WorkerThreadPool.wait_for_task_completion(int(f["task"]))
					f["task"] = -1
					f["map"] = (f["job"] as Job).result
					f["t_solve"] = (Time.get_ticks_usec() - float(f["t0"])) / 1.0e6
					f["job"] = null
					var ts := Time.get_ticks_usec()
					var sf := FloodSurface.new()
					add_child(sf)
					sf.begin(_main, id, f["map"])
					f["surface"] = sf
					surf_ms = float(Time.get_ticks_usec() - ts) / 1000.0
					f["status"] = "ready"
					map_ready.emit(id)
	set_process(_busy())


static func _solve(job: Job, ev: Dictionary, land: Dictionary, site: Vector2) -> void:
	var map := FloodStage.solve(ev, land, site)
	map["chunks"] = FloodSurface.chunk_arrays(map)
	job.result = map


func _on_drainage_changed() -> void:
	_stale = true
	set_process(true)


## Starts the land when the drainage is there and none is made (or it is stale).
func _start_land(delta: float) -> void:
	if _land_task >= 0 or _main == null or not is_instance_valid(_main) or _floods.is_empty():
		return
	var any := false
	for fid: String in _floods:
		any = any or _in_play((_floods[fid] as Dictionary)["ev"], fid)
	if not any:
		return
	_fetch_wait += delta
	if _fetch_wait < 0.25:
		return
	_fetch_wait = 0.0
	var ld := TerrainSurfaceQuery.find_terrain_loader(_main)
	if ld == null or not ld.has_method("water_network"):
		return
	var wn := ld.call("water_network") as WaterNetwork
	if wn == null or wn.drainage_busy():
		return
	if not _hooked:
		_hooked = true
		wn.drainage_changed.connect(_on_drainage_changed)
	var drain := wn.drainage()
	if drain.is_empty():
		return
	_stale = false
	var sig := "%d|%d|%d|%d" % [int(drain["n"]), int(float(drain["cell_m"]) * 100.0), int(wn.get("_drain_gen")), int(wn.get("_rev"))]
	if sig == _land_sig and not _land.is_empty():
		return
	_land_sig = sig
	_land = {}
	for id: String in _floods:
		var f: Dictionary = _floods[id]
		if str(f["status"]) in ["ready", "no_streams", "solving"]:
			if int(f["task"]) >= 0:
				WorkerThreadPool.wait_for_task_completion(int(f["task"]))
				f["task"] = -1
			f["status"] = "waiting"
			var sf: Variant = f["surface"]
			if sf is Node and is_instance_valid(sf):
				(sf as Node).get_parent().remove_child(sf as Node)
				(sf as Node).queue_free()
			f["surface"] = null
			f["map"] = {}
	# The sampler and the lines are read here, on the main thread; the worker only reads its copies.
	var tp := Time.get_ticks_usec()
	var sampler: WaterGroundSampler = ld.call("make_water_ground_sampler")
	if sampler == null:
		_land_sig = ""
		return
	if ld.has_method("tile_layers_snapshot"):
		sampler.layers = ld.call("tile_layers_snapshot")
	var lines: Array = []
	for f_v in wn.features():
		var fd: Dictionary = f_v
		var kind := str(fd.get("kind", "stream"))
		if kind in ["river", "stream", "canal"]:
			lines.append({"pts": fd["points"], "river": kind == "river"})
	var areas: Array = []
	if ld.has_method("drawn_water_areas"):
		for a_v in ld.call("drawn_water_areas"):
			var a: Dictionary = a_v
			if (a.get("ys", PackedFloat32Array()) as PackedFloat32Array).is_empty() and not (a.get("grid", {}) as Dictionary).is_empty():
				areas.append(a["points"])
	var job := Job.new()
	_land_job = job
	_land_ms = Time.get_ticks_msec()
	_land_task = WorkerThreadPool.add_task(_build_land.bind(job, sampler, drain, lines, areas), false, "Flood land")
	prep_ms = float(Time.get_ticks_usec() - tp) / 1000.0


static func _build_land(job: Job, sampler: Object, drain: Dictionary, lines: Array, areas: Array) -> void:
	var ground := FloodLand.sample_ground(sampler, drain)
	var mapped := FloodLand.rasterize(lines, areas, int(drain["n"]), float(drain["cell_m"]), float(drain["half_m"]))
	var cut := FloodLand.drain_cut(ground, mapped, int(drain["n"]), float(drain["cell_m"]), float(drain["half_m"]))
	job.result = FloodLand.build(cut, ground, {"mapped": mapped})


func _poll_land() -> void:
	if _land_task < 0 or not WorkerThreadPool.is_task_completed(_land_task):
		return
	WorkerThreadPool.wait_for_task_completion(_land_task)
	_land_task = -1
	_land = _land_job.result
	_land_job = null
	_land_ms = Time.get_ticks_msec() - _land_ms


## --- queries (for the weather, the people, the panel) ------------------------------------------

## The worked-out maps now in force.
func ready_maps() -> Array:
	var out: Array = []
	for id: String in _floods:
		if str((_floods[id] as Dictionary)["status"]) == "ready":
			out.append((_floods[id] as Dictionary)["map"])
	return out


## The deepest water over the site now (m), NAN when no flood is worked out.
func site_depth(abs_h: float) -> float:
	var best := NAN
	for m_v in ready_maps():
		var d := FloodStage.site_depth(m_v, abs_h)
		best = d if is_nan(best) else maxf(best, d)
	return best


## Distance (m) to the nearest flooded ground within FloodStage.NEAR_SCAN_M of the site (INF none);
## NAN when no flood is worked out.
func site_near(abs_h: float) -> float:
	var best := NAN
	for m_v in ready_maps():
		var d := FloodStage.site_near_m(m_v, abs_h)
		best = d if is_nan(best) else minf(best, d)
	return best


## Water deep enough to stop a person stands at (x, z) now.
func wet_now(x: float, z: float) -> bool:
	var h := _now_h()
	if not is_finite(h):
		return false
	for m_v in ready_maps():
		if FloodStage.depth_at(m_v, x, z, h) > WALK_STOP_M:
			return true
	return false


func _exit_tree() -> void:
	if _land_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_land_task)
		_land_task = -1
	for id: String in _floods.keys():
		var t := int((_floods[id] as Dictionary)["task"])
		if t >= 0:
			WorkerThreadPool.wait_for_task_completion(t)
			(_floods[id] as Dictionary)["task"] = -1
