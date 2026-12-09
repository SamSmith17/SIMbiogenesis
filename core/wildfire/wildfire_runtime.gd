class_name WildfireRuntime
extends Node
## The wildfires of a world, worked out (F-048 slice 8a): Main child "Wildfires", made by the
## ExtremeWeather director while a fire is in force. For each record it builds the land in slices on
## the main thread (3 ms a frame), then solves the arrival map on a WorkerThreadPool task (always
## waited on). Memoised by the record and the site; a change of either works it out again.

signal map_ready(id: String)

const NODE_NAME := "Wildfires"
const LAND_BUDGET_US := 3000
## A fire is worked out only while the clock is within this many hours of it (before its start or after
## its end), or it is asked for (want()): a world with many generated fires years apart must not solve
## them all at load (seconds of worker time and a slice of the main thread each).
const IN_PLAY_H := 72.0

class Job extends RefCounted:
	var result := {}
	var ms := 0.0

var _fires := {}
var _main: Node = null
var _wanted := {}


static func find(main: Node) -> WildfireRuntime:
	return main.get_node_or_null(NODE_NAME) as WildfireRuntime if main != null else null


func _ready() -> void:
	set_process(false)


## Hands it the world's list (the director does, only while extreme weather is on).
func set_events(list: Array, main: Node) -> void:
	_main = main
	var site := SiteCentre.xz(main)
	var keep := {}
	for e: Variant in list:
		var ev := e as Dictionary
		var id := str(ev.get("id", ""))
		keep[id] = true
		var sig := hash([ev, roundi(site.x / 50.0), roundi(site.y / 50.0)])
		if _fires.has(id) and int((_fires[id] as Dictionary)["sig"]) == sig:
			continue
		_drop(id)
		_fires[id] = {"ev": ev.duplicate(true), "sig": sig, "status": "waiting", "land": null, "job": null,
			"task": -1, "map": {}, "t_land": 0.0, "t_solve": 0.0, "t0": 0.0}
	for id: String in _fires.keys():
		if not keep.has(id):
			_drop(id)
	set_process(_busy())


## Asks for one to be worked out whatever the clock says (the panel's Watch).
func want(id: String) -> void:
	if _fires.has(id):
		_wanted[id] = true
		set_process(true)


## True when the fire is asked for or the clock is near it.
func _in_play(ev: Dictionary, id: String, now_h: float) -> bool:
	if _wanted.has(id) or not is_finite(now_h):
		return true
	return now_h >= WildfireEvent.start_h(ev) - IN_PLAY_H and now_h <= WildfireEvent.end_h(ev) + IN_PLAY_H


func _drop(id: String) -> void:
	if not _fires.has(id):
		return
	var f: Dictionary = _fires[id]
	if int(f["task"]) >= 0:
		WorkerThreadPool.wait_for_task_completion(int(f["task"]))
	_fires.erase(id)
	_wanted.erase(id)


func _busy() -> bool:
	for id: String in _fires:
		if str((_fires[id] as Dictionary)["status"]) != "ready":
			return true
	return false


func ids() -> Array:
	return _fires.keys()


func ev_of(id: String) -> Dictionary:
	return (_fires[id] as Dictionary)["ev"] if _fires.has(id) else {}


func map_of(id: String) -> Dictionary:
	return (_fires[id] as Dictionary)["map"] if _fires.has(id) and str((_fires[id] as Dictionary)["status"]) == "ready" else {}


## {status: none | waiting | land | solving | ready, area_ha_now, land_s, solve_s, burned_n}.
func state(id: String) -> Dictionary:
	if not _fires.has(id):
		return {"status": "none"}
	var f: Dictionary = _fires[id]
	var out := {"status": str(f["status"]), "land_s": float(f["t_land"]), "solve_s": float(f["t_solve"]),
		"area_ha_now": 0.0, "burned_n": 0}
	if str(f["status"]) == "ready":
		var map: Dictionary = f["map"]
		out["burned_n"] = int(map["burned_n"])
		if _main != null and is_instance_valid(_main):
			out["area_ha_now"] = WildfireSpread.area_ha_abs(map, float(_main.call("get_absolute_hours")))
	return out


func _process(_delta: float) -> void:
	var now_h := float(_main.call("get_absolute_hours")) if _main != null and is_instance_valid(_main) else NAN
	var land_busy := false
	for id2: String in _fires:
		land_busy = land_busy or str((_fires[id2] as Dictionary)["status"]) == "land"
	for id: String in _fires.keys():
		var f: Dictionary = _fires[id]
		match str(f["status"]):
			"waiting":
				# One land at a time (each takes LAND_BUDGET_US a frame), and only for a fire in play.
				if land_busy or not _in_play(f["ev"], id, now_h):
					continue
				var ld := TerrainSurfaceQuery.find_terrain_loader(_main) if _main != null else null
				if ld == null:
					continue
				land_busy = true
				var src := WildfireLand.gather(ld, _annual_rain_mm())
				var ev: Dictionary = f["ev"]
				f["land"] = WildfireLand.new(src, Vector2(float(ev["x"]), float(ev["z"])), SiteCentre.xz(_main))
				f["t0"] = Time.get_ticks_usec()
				f["status"] = "land"
			"land":
				var land: WildfireLand = f["land"]
				if land.step(LAND_BUDGET_US):
					f["t_land"] = (Time.get_ticks_usec() - float(f["t0"])) / 1.0e6
					var job := Job.new()
					f["job"] = job
					f["task"] = WorkerThreadPool.add_task(_solve.bind(job, f["ev"], land.result(), SiteCentre.xz(_main)))
					f["t0"] = Time.get_ticks_usec()
					f["status"] = "solving"
			"solving":
				if WorkerThreadPool.is_task_completed(int(f["task"])):
					WorkerThreadPool.wait_for_task_completion(int(f["task"]))
					f["task"] = -1
					f["map"] = (f["job"] as Job).result
					f["t_solve"] = (Time.get_ticks_usec() - float(f["t0"])) / 1.0e6
					f["land"] = null
					f["status"] = "ready"
					map_ready.emit(id)
	set_process(_busy())


static func _solve(job: Job, ev: Dictionary, land: Dictionary, site: Vector2) -> void:
	job.result = WildfireSpread.solve(ev, land, {"site": site})


## The year's rain (mm) when the weather is loaded, else -1 (unknown: continuous grass).
func _annual_rain_mm() -> float:
	var ws := get_node_or_null("/root/WeatherService")
	if ws == null or not ws.has_method("monthly_precip_mm") or not bool(ws.call("has_data")):
		return -1.0
	var t := 0.0
	for v: Variant in ws.call("monthly_precip_mm") as Array:
		t += float(v)
	return t if t > 0.0 else -1.0


## Smoke 0..1 at the site (max over the fires that are worked out); NAN when none is.
func smoke_at_site(abs_h: float) -> float:
	var best := NAN
	for id: String in _fires:
		var f: Dictionary = _fires[id]
		if str(f["status"]) != "ready":
			continue
		var map: Dictionary = f["map"]
		var s: Vector2 = map["site"]
		var v := WildfireSpread.smoke_at(map, f["ev"], s.x, s.y, abs_h)
		best = v if is_nan(best) else maxf(best, v)
	return best


## Metres to the nearest burning cell from the site (INF none burning); NAN when no fire is worked out.
func near_front_at_site(abs_h: float) -> float:
	var best := NAN
	for id: String in _fires:
		var f: Dictionary = _fires[id]
		if str(f["status"]) != "ready":
			continue
		var v := WildfireSpread.near_front_site_m(f["map"], abs_h)
		best = v if is_nan(best) else minf(best, v)
	return best


func _exit_tree() -> void:
	for id: String in _fires.keys():
		var t := int((_fires[id] as Dictionary)["task"])
		if t >= 0:
			WorkerThreadPool.wait_for_task_completion(t)
			(_fires[id] as Dictionary)["task"] = -1
