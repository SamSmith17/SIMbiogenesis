class_name GridRuntime
extends Node
## The town's power, hour by hour (F-058 slice 6), a CityRuntime child: what each feeder
## asks for now, what makes it, and which feeders are cut. A picture to learn from: it
## reads the clock and the weather, and nothing in the energy, water or people simulation
## reads it. What the wires, lamps and windows need goes out as shader globals.

signal changed

const NODE_NAME := "Grid"
const TICK_S := 0.5
const STEP_H := 0.1          # the clock moves this far before the balance is worked out again
const KEEP_CUT := "cut"      # the city file: ids of the poles the cut feeders are fed at
const KEEP_FLOW := "show_flow"

var now := {}                # GridBalance.hour's answer for this moment, with "at" and "h"
var mix := {}
var country := -1
var feeders := {}            # {number: {home, work, homes, works, lights, at, head, on}}
var stats := {}

var _runtime: Node = null
var _loader: Node = null
var _of := PackedInt32Array()
var _t := 0.0
var _last := NAN
var _last_rev := -1
var _last_grid := -1.0
var _tex: ImageTexture = null
var _data := PackedByteArray()
var _lines := 0.0             # how loaded the high-voltage lines are, 0..1
var _dark_tex: ImageTexture = null
var _task := -1
var _job := {}
var _dark_want := false
var _place_task := -1
var _place := {}
static var _clock: CelestialClock = null


func setup(runtime: Node, loader: Node) -> void:
	_runtime = runtime
	_loader = loader


func _ready() -> void:
	var lat := float(_runtime.get("_lat"))
	var lon := float(_runtime.get("_lon"))
	_place = {"lat": lat, "lon": lon}
	_place_task = WorkerThreadPool.add_task(_place_job.bind(_place), false, "Grid country")
	_push_flags()


func _exit_tree() -> void:
	for t: int in [_task, _place_task]:
		if t >= 0:
			WorkerThreadPool.wait_for_task_completion(t)
	_task = -1
	_place_task = -1
	# Globals outlive the scene.
	RenderingServer.global_shader_parameter_set("city_grid", Vector4.ZERO)
	RenderingServer.global_shader_parameter_set("city_dark_rect", Vector4.ZERO)


static func _place_job(o: Dictionary) -> void:
	o["country"] = GridPlace.country_at(o["lat"], o["lon"])


## Where the town's power comes in: the mapped substation nearest its middle, else the
## nearest high-voltage line, INF when neither is mapped.
static func source_of(pack: Dictionary, centre: Vector2) -> Vector2:
	var p := _nearest_of(pack.get("substations", []), centre, true)
	return p if p.is_finite() else _nearest_of(pack.get("lines", []), centre, false)


static func _nearest_of(list: Array, centre: Vector2, whole: bool) -> Vector2:
	var best := Vector2.INF
	var bd := INF
	for s: Dictionary in list:
		var pts: PackedVector2Array = s.get("points", PackedVector2Array())
		if pts.is_empty():
			continue
		if whole:
			var m := Vector2.ZERO
			for p in pts:
				m += p
			pts = PackedVector2Array([m / float(pts.size())])
		for p in pts:
			var d := p.distance_squared_to(centre)
			if d < bd:
				bd = d
				best = p
	return best


## The poles were planned: `plan` is CityPoles' with "grid" (GridTown.assign's answer).
func set_plan(plan: Dictionary) -> void:
	var g: Dictionary = plan.get("grid", {})
	feeders = (g.get("feeders", {}) as Dictionary).duplicate(true)
	_of = g.get("of", PackedInt32Array())
	for p: Dictionary in plan.get("poles", []):
		var f := int(p["feeder"])
		if feeders.has(f) and float(p.get("along", 1.0)) == 0.0 and not (feeders[f] as Dictionary).has("head"):
			feeders[f]["head"] = str(p["id"])
			feeders[f]["at"] = p["pos"]
	var cut := _cut_heads()
	for f: int in feeders:
		feeders[f]["on"] = not cut.has(str(feeders[f].get("head", "")))
	_last = NAN
	_dark_want = true
	_dim_lamps()
	_tick()


func clear() -> void:
	feeders = {}
	_of = PackedInt32Array()
	now = {}
	_last = NAN
	_dark_want = false
	RenderingServer.global_shader_parameter_set("city_dark_rect", Vector4.ZERO)
	_push_flags()
	changed.emit()


func is_us() -> bool:
	return country == GridMix.ID_US or country == GridMix.ID_PR


func _cut_heads() -> Dictionary:
	var out := {}
	var kept: Variant = (_runtime.get("layer") as CityLayer).get_extra(KEEP_CUT, [])
	if kept is Array:
		for id: Variant in kept:
			out[str(id)] = true
	return out


func is_cut(feeder: int) -> bool:
	return feeders.has(feeder) and not bool(feeders[feeder].get("on", true))


func cut_count() -> int:
	var n := 0
	for f: int in feeders:
		n += 0 if bool(feeders[f].get("on", true)) else 1
	return n


## Cut a feeder, or join it again. Feeder 0 has no wire to cut.
func set_cut(feeder: int, cut: bool) -> void:
	if feeder <= 0 or not feeders.has(feeder) or not (feeders[feeder] as Dictionary).has("head") or is_cut(feeder) == cut:
		return
	feeders[feeder]["on"] = not cut
	var heads := _cut_heads()
	var id := str(feeders[feeder]["head"])
	if cut:
		heads[id] = true
	else:
		heads.erase(id)
	var list: Array = heads.keys()
	list.sort()
	(_runtime.get("layer") as CityLayer).set_extra(KEEP_CUT, list)
	_after_cut()


func join_all() -> void:
	for f: int in feeders:
		feeders[f]["on"] = true
	(_runtime.get("layer") as CityLayer).set_extra(KEEP_CUT, [])
	_after_cut()


func _dim_lamps() -> void:
	var poles: Node = _runtime.call("poles") if _runtime.has_method("poles") else null
	if poles != null:
		poles.call("lights").apply_cuts(self)


func _after_cut() -> void:
	_dim_lamps()
	_dark_want = true
	_last = NAN
	_tick()


func shows_flow() -> bool:
	return (_runtime.get("layer") as CityLayer).get_extra(KEEP_FLOW, false) == true


func set_shows_flow(on: bool) -> void:
	(_runtime.get("layer") as CityLayer).set_extra(KEEP_FLOW, on)
	_push_flags()
	changed.emit()


## Whether a feeder has power, 0..1, whatever the wider grid does.
func feeder_power(feeder: int) -> float:
	return 0.0 if is_cut(feeder) else 1.0


func _grid_up() -> float:
	var xw := get_node_or_null("/root/ExtremeWeather") if is_inside_tree() else null
	return clampf(float(xw.call("grid_power_pushed")), 0.0, 1.0) if xw != null else 1.0


func _push_flags() -> void:
	RenderingServer.global_shader_parameter_set("city_grid",
		Vector4(1.0 if _tex != null and not feeders.is_empty() else 0.0, 1.0 if shows_flow() else 0.0, _lines, 0.0))


func _process(delta: float) -> void:
	if _place_task >= 0 and WorkerThreadPool.is_task_completed(_place_task):
		WorkerThreadPool.wait_for_task_completion(_place_task)
		_place_task = -1
		country = int(_place["country"])
		mix = GridMix.mix_for(country, _place["lat"], _place["lon"])
		_last = NAN
	if _task >= 0:
		if WorkerThreadPool.is_task_completed(_task):
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1
			_take_dark()
	elif _dark_want:
		_start_dark()
	_t += delta
	if _t >= TICK_S:
		_t = 0.0
		_tick()


func _tick() -> void:
	if feeders.is_empty() or mix.is_empty():
		return
	var clock := _live_clock()
	if clock == null:
		return
	var h := clock.get_absolute_hours()
	var ws := get_node_or_null("/root/WeatherService")
	var rev := int(ws.get("data_rev")) if ws != null else 0
	var up := _grid_up()
	if is_finite(_last) and absf(h - _last) < STEP_H and rev == _last_rev and absf(up - _last_grid) < 0.01:
		return
	var t := Time.get_ticks_usec()
	_last = h
	_last_rev = rev
	_last_grid = up
	now = balance_at(h)
	_push_loads(up)
	stats["worst_tick"] = snappedf(maxf(float(stats.get("worst_tick", 0.0)), float(Time.get_ticks_usec() - t) / 1000.0), 0.01)
	changed.emit()


func _live_clock() -> CelestialClock:
	var main: Variant = _loader.get("_main") if _loader != null else null
	return (main as Node).get("clock") as CelestialClock if main is Node else null


## The weather and the sun at an instant of the site's clock, as GridBalance reads them:
## {h, temp, night, sun, wind, guess (no weather data: sun and wind are estimates)}.
func conditions(abs_h: float) -> Dictionary:
	var live := _live_clock()
	if _clock == null:
		_clock = CelestialClock.new()
	_clock.latitude = live.latitude
	_clock.longitude = live.longitude
	_clock.auto_dst = live.auto_dst
	_clock.manual_dst = live.manual_dst
	_clock.set_absolute_hours(abs_h)
	var hod := _clock.day_time
	var sp := SolarPosition.get_position(_clock.latitude, _clock.longitude, _clock.get_julian_day_utc())
	var alt := sin(deg_to_rad(float(sp.get("elevation_deg", 0.0))))
	var night := smoothstep(StreetLightRuntime.ON_FROM, StreetLightRuntime.ON_FULL, DaylightModel.night_amount(alt))
	var temp := NAN
	var sun := NAN
	var wind := NAN
	var ws := get_node_or_null("/root/WeatherService")
	if ws != null and bool(ws.call("has_data")):
		var a := [_clock.month, _clock.day, hod, _clock.year]
		temp = float(ws.callv("temperature_c", a))
		sun = float(ws.callv("solar_radiation_wm2", a)) / 1000.0
		# Wind farms are spread over a region, so they follow this spot's wind only in part.
		wind = clampf(pow(maxf(float(ws.callv("wind_speed_ms", a)), 0.0) / 4.5, 1.5), 0.3, 2.0)
	var guess := not is_finite(sun) or not is_finite(wind)
	return {"h": hod, "temp": temp, "night": night, "wind": wind if is_finite(wind) else 1.0, "guess": guess,
		"sun": sun if is_finite(sun) else maxf(alt, 0.0) * 0.7}


func balance_at(abs_h: float) -> Dictionary:
	var at := conditions(abs_h)
	var out := GridBalance.hour(feeders, at, mix["mix"], is_us())
	out["at"] = at
	out["abs_h"] = abs_h
	return out


## The 24 hours of the day `abs_h` is in, one balance an hour.
func day(abs_h: float) -> Array:
	var out: Array = []
	if feeders.is_empty() or mix.is_empty() or _live_clock() == null:
		return out
	var d0 := floorf(abs_h / 24.0) * 24.0
	for i in 24:
		out.append(balance_at(d0 + float(i) + 0.5))
	return out


## Every wire's load as a picture: a feeder against its own usual peak, the high-voltage
## lines with the town as a whole.
func _push_loads(up: float) -> void:
	var img := {}
	var us := is_us()
	for f: int in feeders:
		var peak := GridBalance.mean_kw({f: feeders[f]}, us) * 1.6
		img[f] = {"on": bool(feeders[f].get("on", true)),
			"load": clampf(float(now["feeders"].get(f, 0.0)) / peak, 0.0, 1.0) * up if peak > 0.0 else 0.0}
	var mean := GridBalance.mean_kw(feeders, us)
	var share := clampf(float(now["need"]) / (mean * 1.6), 0.0, 1.0) * up if mean > 0.0 else 0.4 * up
	var lines := maxf(share, 0.15 * up)
	if absf(lines - _lines) > 0.01:
		_lines = lines
		_push_flags()
	var im := GridFlow.image(img)
	var data := im.get_data()
	if data == _data:
		return
	_data = data
	if _tex == null:
		_tex = ImageTexture.create_from_image(im)
		RenderingServer.global_shader_parameter_set("city_feeders", _tex)
	else:
		_tex.update(im)
	_push_flags()


# ---- the dark part of town ----------------------------------------------------------

func _start_dark() -> void:
	_dark_want = false
	var cut := {}
	for f: int in feeders:
		if f > 0 and is_cut(f):
			cut[f] = true
	if cut.is_empty() or _loader == null:
		RenderingServer.global_shader_parameter_set("city_dark_rect", Vector4.ZERO)
		return
	_job = {"blds": (_loader.get("_buildings_data") as Array).duplicate(), "of": _of, "cut": cut}
	_task = WorkerThreadPool.add_task(_dark_job.bind(_job), false, "Grid outage")


static func _dark_job(job: Dictionary) -> void:
	job["out"] = GridTown.dark_map(job["blds"], job["of"], job["cut"])


func _take_dark() -> void:
	var o: Dictionary = _job.get("out", {})
	_job = {}
	if _dark_want:
		return   # another cut came in meanwhile
	if o.is_empty():
		RenderingServer.global_shader_parameter_set("city_dark_rect", Vector4.ZERO)
		return
	_dark_tex = ImageTexture.create_from_image(o["image"])
	RenderingServer.global_shader_parameter_set("city_dark_tex", _dark_tex)
	RenderingServer.global_shader_parameter_set("city_dark_rect", o["rect"])


func is_settled() -> bool:
	return _task < 0 and not _dark_want and _place_task < 0
