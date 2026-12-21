class_name SnowBandRuntime
extends Node

## The snowline in a running world (F-051 Phase 2): a child of SnowRuntime ("Bands"). It reads the water
## year's weather a little a frame (SnowForcing, main thread), has the bands worked out on a worker
## (SnowBands.build), and as the clock moves looks the day up, anchors it to the snow the game says lies at
## the site and hands 48 depths to the shaders (snow_band.gdshaderinc). A moment is a lookup in a finished
## table, so the clock may run or be scrubbed either way.
##
## Off (params w 0, every reader as before) until a first table is ready, with too little weather to
## make one, and whenever no snow lies at any height.
## Phase 5: the same texture also carries how wet the snow is (G) and which way the wind has drifted it
## (B, A: x east and z south, times a strength 0..1), from the same table.
## LOOK ONLY: it reads Main.get_snow_depth_m and writes nothing back.

const TICK_S := 0.25
## Weather reading a frame, ms, on a turn from FramePacer.
const FORCING_MS := 1.5
## Start on the next water year when the running one has this many days left.
const NEXT_WITHIN_DAYS := 60
## Finished years kept (the clock scrubs back and forth over their ends).
const KEEP := 3
## A change smaller than this in every band is not sent (metres).
const PUSH_EPS_M := 0.001
## The same for the wetness and the drift (both 0..1).
const PUSH_EPS_LOOK := 0.01
## Ground lower than this is taken as sea floor: the lowest band stands no deeper.
const SEA_M := -10.0
const OFF := Vector4(0.0, 0.0, 1.0, 0.0)

var _loader: Node
var _main: Node
var _weather: Node
var _forcing := SnowForcing.new()
var _waited := 0
var _acc := TICK_S
## water year -> {key, ok, tab, any}
var _tables: Dictionary = {}
var _task := -1
## What the worker works on and gives back: {year, key, t, p, z_ref, lv} -> + {ok, tab, any}.
var _job: Dictionary = {}
var _grid_sig := 0
var _lo_m := NAN
var _hi_m := NAN
var _ground_m := NAN

var _tex: ImageTexture = null
var _shown := PackedFloat32Array()
## The wetness (48) and the drift (16 pairs) the shaders have now.
var _wet := PackedFloat32Array()
var _drift := PackedFloat32Array()
## For checks: {"wet": 0..1, "drift": Vector2} shown at every height in place of the table's; {} = the table's.
var _look_override: Dictionary = {}
var _params := OFF
var _params_sent := false
var _enabled := true
var _last := [NAN, NAN, ""]
## Counts for checks.
var stats := {"built": 0, "pushed": 0, "forcing_ms": 0.0, "build_ms": 0.0}


func setup(loader: Node, main: Node) -> void:
	_loader = loader
	_main = main


func _ready() -> void:
	_push_params(OFF)


func _exit_tree() -> void:
	_join()
	_push_params(OFF)
	_tex = null


func _process(delta: float) -> void:
	if not _world_ready():
		return
	_acc += delta
	var now := _now()
	if _acc >= TICK_S:
		_acc = 0.0
		_plan(now)
	_poll_worker()
	if _forcing.active():
		if FramePacer.claim("snow_forcing", _waited):
			_waited = 0
			var t0 := Time.get_ticks_usec()
			PerfSpan.begin("snow_forcing")
			_forcing.tick(FORCING_MS)
			PerfSpan.end("snow_forcing")
			stats["forcing_ms"] = float(stats["forcing_ms"]) + float(Time.get_ticks_usec() - t0) / 1000.0
		else:
			_waited += 1
	if _forcing.done() and _task < 0 and not _fresh(_forcing.water_year, _forcing.key):
		_start_worker()
	_show(now, false)


# --- what the world says ------------------------------------------------------------------------------

func _world_ready() -> bool:
	return _loader != null and is_instance_valid(_loader) and _main != null and is_instance_valid(_main) \
			and bool(_loader.get("load_completed"))


## {year, wy, day (index in the water year), day_f, lat, lon, live}
func _now() -> Dictionary:
	var lat := float(_loader.get("_lat"))
	var y := int(_main.get("year"))
	var wy := SnowBands.water_year_of(y, int(_main.get("month")), int(_main.get("day")), lat)
	return {"wy": wy.x, "day": wy.y, "day_f": float(wy.y) + clampf(float(_main.get("day_time")) / 24.0, 0.0, 1.0),
			"lat": lat, "lon": float(_loader.get("_lon")), "live": float(_main.call("get_snow_depth_m"))}


func _service() -> Node:
	if _weather == null or not is_instance_valid(_weather):
		_weather = get_node_or_null("/root/WeatherService")
		_forcing.set_weather(_weather)
	return _weather


## The map's lowest and highest ground and the ground at its middle, metres above sea level.
func _read_heights() -> bool:
	var g: PackedFloat32Array = _loader.get("_elev_grid")
	var cols := int(_loader.get("_elev_cols"))
	var rows := int(_loader.get("_elev_rows"))
	if cols < 8 or rows < 8 or g.size() != cols * rows:
		return false
	var sig := hash([cols, rows, g[0], g[g.size() / 2], g[g.size() - 1]])
	if sig == _grid_sig:
		return is_finite(_lo_m)
	_grid_sig = sig
	var lo := INF
	var hi := -INF
	for v in g:
		if is_finite(v) and v >= SEA_M:
			lo = minf(lo, v)
			hi = maxf(hi, v)
	if not is_finite(lo):
		for v in g:
			if is_finite(v):
				lo = minf(lo, v)
				hi = maxf(hi, v)
	_lo_m = lo if is_finite(lo) else NAN
	_hi_m = hi if is_finite(hi) else NAN
	_ground_m = g[(rows / 2) * cols + cols / 2]
	return is_finite(_lo_m)


## The height the weather (and so the site's own snow) is for: the weather cell's, else the site's ground.
func _z_ref() -> float:
	var ws := _service()
	if ws != null and ws.has_method("cell_elevation_m"):
		var z := float(ws.call("cell_elevation_m"))
		if is_finite(z):
			return z
	return _ground_m if is_finite(_ground_m) else 0.0


func _key_of(water_year: int, now: Dictionary) -> String:
	return "%d|%d|%.4f|%.4f|%.1f|%d" % [water_year, int(_weather.get("data_rev")), float(now["lat"]),
			float(now["lon"]), _z_ref(), _grid_sig]


# --- the years -------------------------------------------------------------------------------------------

func _fresh(water_year: int, key: String) -> bool:
	return _tables.has(water_year) and str((_tables[water_year] as Dictionary)["key"]) == key


## Which year to read next: the running one, then the next as its end comes near.
func _plan(now: Dictionary) -> void:
	if _service() == null or not _read_heights():
		return
	var wy := int(now["wy"])
	for y: int in [wy, wy + 1]:
		if y > wy and SnowBands.water_year_days(wy) - int(now["day"]) > NEXT_WITHIN_DAYS:
			break
		var key := _key_of(y, now)
		if _fresh(y, key):
			continue
		if _task >= 0 and str(_job.get("key", "")) == key:
			return
		_forcing.want(y, float(now["lat"]), key)
		return


func _new_job() -> Dictionary:
	var z := _z_ref()
	return {"year": _forcing.water_year, "key": _forcing.key, "t": _forcing.t.duplicate(), "p": _forcing.p.duplicate(),
			"wx": _forcing.wx.duplicate(), "wz": _forcing.wz.duplicate(), "z_ref": z, "lv": SnowBands.levels(_lo_m, _hi_m, z)}


func _start_worker() -> void:
	_job = _new_job()
	_task = WorkerThreadPool.add_task(_work.bind(_job), false, "snow bands")


## On a worker: only its own job, nothing of the node's.
static func _work(job: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var f := SnowBands.fill_gaps(job["t"], job["p"])
	job["ok"] = bool(f["ok"])
	job["any"] = false
	job["tab"] = {}
	if bool(f["ok"]):
		var tab := SnowBands.build(f["t"], f["p"], float(job["z_ref"]), job["lv"], job["wx"], job["wz"])
		job["tab"] = tab
		var d: PackedFloat32Array = tab["depth"]
		for v in d:
			if v > 0.0:
				job["any"] = true
				break
	job["ms"] = float(Time.get_ticks_usec() - t0) / 1000.0


func _poll_worker() -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_join()
		_take(_job)


func _join() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _take(job: Dictionary) -> void:
	_tables[int(job["year"])] = {"key": job["key"], "ok": job["ok"], "tab": job["tab"], "any": job["any"]}
	stats["built"] = int(stats["built"]) + 1
	stats["build_ms"] = float(job["ms"])
	while _tables.size() > KEEP:
		var far := int(job["year"])
		for y: int in _tables.keys():
			if absi(y - int(job["year"])) > absi(far - int(job["year"])):
				far = y
		if far == int(job["year"]):
			break
		_tables.erase(far)
	_last = [NAN, NAN, ""]


## The table to show for a water year: its own, else the nearest year's (the same day of it, anchored to the
## snow lying now), so a jump of the clock never shows bare hills while the year is read.
func _table_for(water_year: int) -> Dictionary:
	var best := {}
	var gap := 1 << 30
	for y: int in _tables.keys():
		var e: Dictionary = _tables[y]
		if bool(e["ok"]) and absi(y - water_year) < gap:
			gap = absi(y - water_year)
			best = e
	return best


# --- what the shaders get ------------------------------------------------------------------------------------

func _show(now: Dictionary, force: bool) -> void:
	var e := _table_for(int(now["wy"]))
	if e.is_empty() or not _enabled:
		_push_params(OFF)
		return
	var live := float(now["live"])
	if not bool(e["any"]) and live <= 0.0:
		_shown = PackedFloat32Array()
		_push_params(OFF)
		return
	var day_f := float(now["day_f"])
	if not force and str(_last[2]) == str(e["key"]) and absf(day_f - float(_last[0])) < 0.004 and absf(live - float(_last[1])) < 0.0002:
		return
	_last = [day_f, live, str(e["key"])]
	var tab: Dictionary = e["tab"]
	var d := SnowBands.anchor(tab, day_f, live, float(tab["z_ref"]))
	var top := 0.0
	var moved := 0.0
	for i in d.size():
		top = maxf(top, d[i])
		moved = maxf(moved, absf(d[i] - (_shown[i] if _shown.size() == d.size() else -1.0)))
	if top <= 0.0005:
		_shown = PackedFloat32Array()
		_push_params(OFF)
		return
	var lk := SnowBands.look(tab, day_f)
	var wet: PackedFloat32Array = lk["wet"]
	var drift: PackedFloat32Array = lk["drift"]
	if not _look_override.is_empty():
		wet.fill(clampf(float(_look_override.get("wet", 0.0)), 0.0, 1.0))
		var v: Vector2 = (_look_override.get("drift", Vector2.ZERO) as Vector2).limit_length(1.0)
		for b in SnowBands.N:
			drift[b * 2] = v.x
			drift[b * 2 + 1] = v.y
	var turned := 0.0
	for i in wet.size():
		turned = maxf(turned, absf(wet[i] - (_wet[i] if _wet.size() == wet.size() else -1.0)))
	for i in drift.size():
		turned = maxf(turned, absf(drift[i] - (_drift[i] if _drift.size() == drift.size() else -9.0)))
	if moved >= PUSH_EPS_M or turned >= PUSH_EPS_LOOK or _tex == null:
		_push_texture(d, wet, drift)
	var lv: PackedFloat32Array = tab["levels"]
	_push_params(Vector4(lv[0] - float(_loader.get("_built_center_elev")),
			1.0 / maxf(lv[SnowBands.N - 1] - lv[0], 1.0), SnowBands.sun_side(float(now["lat"])), 1.0))


## R the depth, G the wetness, B and A the band's drift (the same in the three rows).
func _push_texture(d: PackedFloat32Array, wet: PackedFloat32Array, drift: PackedFloat32Array) -> void:
	_shown = d
	_wet = wet
	_drift = drift
	var px := PackedFloat32Array()
	px.resize(d.size() * 4)
	for i in d.size():
		var b := i % SnowBands.N
		px[i * 4] = d[i]
		px[i * 4 + 1] = wet[i]
		px[i * 4 + 2] = drift[b * 2]
		px[i * 4 + 3] = drift[b * 2 + 1]
	var img := Image.create_from_data(SnowBands.N, SnowBands.ROWS, false, Image.FORMAT_RGBAF, px.to_byte_array())
	if _tex == null:
		_tex = ImageTexture.create_from_image(img)
		RenderingServer.global_shader_parameter_set("snow_band_tex", _tex)
	else:
		_tex.update(img)
	stats["pushed"] = int(stats["pushed"]) + 1


func _push_params(v: Vector4) -> void:
	if v == _params and _params_sent:
		return
	_params = v
	_params_sent = true
	RenderingServer.global_shader_parameter_set("snow_band_params", v)


# --- for others --------------------------------------------------------------------------------------------------

## Snow lies somewhere on the map by the bands (the hold map is wanted then, though the site is bare).
func on() -> bool:
	return _params.w > 0.5


## The deepest snow at world height `y`, over the slopes facing the sun, away from it and flat; 0 when off.
func depth_at_y(y: float) -> float:
	if not on() or _shown.size() != SnowBands.N * SnowBands.ROWS:
		return 0.0
	var t := clampf((y - _params.x) * _params.y, 0.0, 1.0) * float(SnowBands.N - 1)
	var b := mini(int(t), SnowBands.N - 2)
	var deep := 0.0
	for r in SnowBands.ROWS:
		deep = maxf(deep, lerpf(_shown[r * SnowBands.N + b], _shown[r * SnowBands.N + b + 1], t - float(b)))
	return deep


func _band_t(y: float) -> float:
	return clampf((y - _params.x) * _params.y, 0.0, 1.0) * float(SnowBands.N - 1)


## How wet the snow on flat ground at world height `y` is, 0..1; 0 when off.
func wet_at_y(y: float) -> float:
	if not on() or _wet.size() != SnowBands.N * SnowBands.ROWS:
		return 0.0
	var t := _band_t(y)
	var b := mini(int(t), SnowBands.N - 2)
	var o := SnowBands.ROW_FLAT * SnowBands.N + b
	return lerpf(_wet[o], _wet[o + 1], t - float(b))


## The drift at world height `y`: the way the wind blew (x east, z south) times its strength; none when off.
func drift_at_y(y: float) -> Vector2:
	if not on() or _drift.size() != SnowBands.N * 2:
		return Vector2.ZERO
	var t := _band_t(y)
	var b := mini(int(t), SnowBands.N - 2)
	return Vector2(_drift[b * 2], _drift[b * 2 + 1]).lerp(Vector2(_drift[b * 2 + 2], _drift[b * 2 + 3]), t - float(b))


## For checks: force a melt and a wind at every height ({"wet": 0..1, "drift": Vector2}); {} hands back
## the weather's own. Nothing is shown while the bands are off.
func set_look_override(look: Dictionary) -> void:
	_look_override = look.duplicate()
	_last = [NAN, NAN, ""]
	if _world_ready():
		_show(_now(), true)


func look_override() -> Dictionary:
	return _look_override.duplicate()


## For a video frame: this date's year read and worked out now if it is not there yet, and shown.
func ensure_now() -> void:
	if not _world_ready() or _service() == null or not _read_heights():
		return
	var now := _now()
	var key := _key_of(int(now["wy"]), now)
	if not _fresh(int(now["wy"]), key):
		if _task >= 0:
			_join()
			_take(_job)
	if not _fresh(int(now["wy"]), key):
		_forcing.want(int(now["wy"]), float(now["lat"]), key)
		_forcing.finish()
		_job = _new_job()
		_work(_job)
		_take(_job)
	_show(now, true)


## Off: every reader has the site's own snow at every height, as before the bands. For checks.
func set_enabled(value: bool) -> void:
	_enabled = value
	_last = [NAN, NAN, ""]
	if _world_ready():
		_show(_now(), true)


func enabled() -> bool:
	return _enabled


func busy() -> bool:
	return _task >= 0 or _forcing.active()


## Everything worked out is dropped (new terrain): it is read again as it is wanted.
func invalidate() -> void:
	_join()
	_tables.clear()
	_forcing.cancel()
	_grid_sig = 0
	_lo_m = NAN
	_shown = PackedFloat32Array()
	_last = [NAN, NAN, ""]
	_push_params(OFF)


## {on, params, depths (48), wet (48), drift (16 pairs), override, levels, z_ref, years, fresh, stats}
func state() -> Dictionary:
	var out := {"on": on(), "enabled": _enabled, "params": _params, "depths": _shown, "wet": _wet, "drift": _drift,
			"override": not _look_override.is_empty(), "levels": PackedFloat32Array(),
			"z_ref": NAN, "years": _tables.keys(), "fresh": false, "busy": busy(), "stats": stats.duplicate()}
	if _world_ready() and _service() != null:
		var now := _now()
		out["fresh"] = _fresh(int(now["wy"]), _key_of(int(now["wy"]), now))
		var e := _table_for(int(now["wy"]))
		if not e.is_empty():
			out["levels"] = (e["tab"] as Dictionary)["levels"]
			out["z_ref"] = float((e["tab"] as Dictionary)["z_ref"])
	return out


## The finished table of a water year ({} when there is none); for checks.
func table(water_year: int) -> Dictionary:
	return (_tables[water_year] as Dictionary)["tab"] if _tables.has(water_year) else {}
