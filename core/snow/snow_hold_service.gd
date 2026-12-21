class_name SnowHoldService
extends Node

## Makes the snow HOLD MAP (F-051 Phase 1, see SnowHold) for one map and keeps it on disk.
##   FAR  the whole map. A stand-in from the base height grid at once (`grid`), then, where the grid
##        is coarser than a Terrarium pixel, the cleaned Terrarium tiles (`dem`). Cached.
##   NEAR the detail DEM at its full size, straight from the grid the loader fetched (`dem`), or none
##        when that grid is too small to say anything.
## Only a child of the runtime that owns it; it does nothing until `ensure`. Nothing here runs per
## frame: tiles come over four HTTP requests, the decoding, cleaning and summing are on at most two
## worker tasks, and the main thread only moves results around (a few assignments a step).
## The sim never reads any of it.

signal hold_ready(which: String)

## The autoload's own script, for its static tile maths and the offline flag (a name does not compile under --script).
const ELEV := preload("res://core/terrain/elevation_service.gd")
const IMG := preload("res://core/terrain/imagery_service.gd")
const DIR := "user://terrain_cache/snow"
const HTTP_SLOTS := 4
const MAX_TASKS := 2
## A decoded tile waits for a worker; do not fetch past this many waiting.
const MAX_QUEUED := 6
const MAX_FAILS := 3
## A tile that fails is tried again after this long, twice as long each time, up to RETRY_MAX_S.
const RETRY_FIRST_S := 15.0
const RETRY_MAX_S := 1800.0
const FAR_CAP_LOW := 1024
const FAR_CAP_HIGH := 2048
const NEAR_CAP := 512
## A detail grid smaller than this says nothing the base grid does not.
const NEAR_MIN_RES := 128

var _lat := 0.0
var _lon := 0.0
var _world_half := 0.0
var _detail_half := 0.0
var _tier := 2
var _key := ""
var _base: Dictionary = {}
var _detail: Dictionary = {}

var _far_img: Image = null          # RGBA8 with its mipmaps, made on a worker
var _far_px := 0
var _far_kind := "none"
var _near_img: Image = null
var _near_px := 0
var _near_kind := "none"
var _far_rev := 0
var _near_rev := 0

var _want_fetch := false
var _plan: Dictionary = {}
var _tiles: Array = []
var _https: Array = []
var _http_free: Array = []
var _acc: SnowHold.Acc = null
var _acc_mutex := Mutex.new()
var _samples := PackedFloat32Array()
var _offset := NAN
var _held: Dictionary = {}          # tile index -> decoded heights waiting for the offset
var _jobs: Array = []               # [{name, callable}] waiting for a worker
var _running: Dictionary = {}       # task id -> name
var _results: Array = []
var _results_mutex := Mutex.new()
var _finishing := false
var _fetch_done := false
var _bytes := 0
var _ms := 0
var _far_ms := 0                    # the last job of the far layer, on its worker
var _dropped_share := 0.0
var _complete := true
var _zoom := 0


func _exit_tree() -> void:
	_stop()


# --------------------------------------------------------------------------
# The cache file
# --------------------------------------------------------------------------

static func cache_path(lat: float, lon: float, half_m: float, px: int) -> String:
	return "%s/hold_v%d_%.4f_%.4f_%d_%d.bin" % [DIR, SnowHold.VERSION, lat, lon, int(round(half_m)), px]


## Deletes every hold file of one site; the number removed.
static func delete_for_site(lat: float, lon: float) -> int:
	var n := 0
	var d := DirAccess.open(DIR)
	if d == null:
		return 0
	var tok := "_%.4f_%.4f_" % [lat, lon]
	for f in d.get_files():
		if f.begins_with("hold_") and f.contains(tok):
			if d.remove(f) == OK:
				n += 1
	return n


# --------------------------------------------------------------------------
# API
# --------------------------------------------------------------------------

## The grids the loader already has: `base` {grid, cols, rows, half_m, lat, lon}, `detail` {grid, res, half_m}
## (the raw detail DEM, before the loader resamples it). Either may be {}.
func set_grids(base: Dictionary, detail: Dictionary) -> void:
	_base = base
	_detail = detail


func has_far() -> bool:
	return _far_px > 0 and _far_img != null


func has_near() -> bool:
	return _near_px > 0 and _near_img != null


## {px, image (RGBA8 with mipmaps: hand it to ImageTexture.create_from_image), kind, rev}.
func far_image() -> Dictionary:
	return {"px": _far_px, "image": _far_img, "kind": _far_kind, "rev": _far_rev}


func near_image() -> Dictionary:
	return {"px": _near_px, "image": _near_img, "kind": _near_kind, "rev": _near_rev}


## The base level's bytes (checks).
func far_rgba() -> PackedByteArray:
	return _level0(_far_img, _far_px)


func near_rgba() -> PackedByteArray:
	return _level0(_near_img, _near_px)


static func _level0(img: Image, px: int) -> PackedByteArray:
	return img.get_data().slice(0, px * px * 4) if img != null else PackedByteArray()


## An image with its mipmaps from RGBA8 bytes; on a worker.
static func make_image(rgba: PackedByteArray, px: int) -> Image:
	var im := Image.create_from_data(px, px, false, Image.FORMAT_RGBA8, rgba)
	im.generate_mipmaps()
	return im


func busy() -> bool:
	return not _jobs.is_empty() or not _running.is_empty() or _fetching()


func _fetching() -> bool:
	for t: Dictionary in _tiles:
		if int(t["state"]) <= 1:
			return true
	return false


func state() -> Dictionary:
	var done := 0
	for t: Dictionary in _tiles:
		if int(t["state"]) == 3:
			done += 1
	return {"far": _far_kind, "near": _near_kind, "tiles_done": done, "tiles": _tiles.size(),
			"bytes": _bytes, "ms": _ms, "finish_ms": _far_ms, "dropped_share": _dropped_share, "px_far": _far_px, "px_near": _near_px,
			"zoom": _zoom, "offset": _offset, "complete": _complete, "busy": busy()}


## Starts (or carries on with) the work for this map. Idempotent for one map; a different map or grid starts afresh.
func ensure(lat: float, lon: float, world_half_m: float, detail_half_m: float, tier: int) -> void:
	if not is_finite(lat) or not is_finite(lon) or world_half_m <= 0.0:
		return
	# The heights themselves are part of the key: a re-downloaded grid of the same size starts afresh.
	var key := "%.4f_%.4f_%d_%d_%d_%d_%d" % [lat, lon, int(world_half_m), int(detail_half_m), tier,
			hash(_base.get("grid", PackedFloat32Array())), hash(_detail.get("grid", PackedFloat32Array()))]
	if key == _key:
		return
	_stop()
	_reset()
	_key = key
	_lat = lat
	_lon = lon
	_world_half = world_half_m
	_detail_half = detail_half_m
	_tier = tier
	var t0 := Time.get_ticks_msec()
	var far_cap := FAR_CAP_HIGH if tier >= 2 else FAR_CAP_LOW
	# NEAR: the detail DEM at its own size.
	var res := int(_detail.get("res", 0))
	if res >= NEAR_MIN_RES and not (_detail.get("grid", PackedFloat32Array()) as PackedFloat32Array).is_empty() \
			and detail_half_m > 0.0:
		var px := mini(res, NEAR_CAP)
		px += px & 1
		_near_px = px
		_queue("near", _job_near.bind(_detail["grid"], res, 2.0 * detail_half_m, px))
	# FAR.
	var cols := int(_base.get("cols", 0))
	var base_ok := cols >= 8 and int(_base.get("rows", 0)) == cols \
			and not (_base.get("grid", PackedFloat32Array()) as PackedFloat32Array).is_empty()
	if not base_ok:
		_ms = Time.get_ticks_msec() - t0
		return
	var base_sp := 2.0 * world_half_m / float(cols - 1)
	_plan = SnowHold.plan(lat, lon, world_half_m, SnowHold.FAR_PX_M, SnowHold.FAR_MAX_TILES)
	var tiles_help := base_sp > float(_plan["px_m"]) * 1.05
	var px_m := float(_plan["px_m"]) if tiles_help else base_sp
	var side := SnowHold.side_for(2.0 * world_half_m, px_m, far_cap)
	_far_px = side
	_zoom = int(_plan["z"]) if tiles_help else 0
	_want_fetch = tiles_help
	# The cache first (read and unpacked on a worker; the fetch waits for what it says).
	if tiles_help and TerrainCacheSettings.cache_enabled():
		var path := cache_path(lat, lon, world_half_m, side)
		if FileAccess.file_exists(path):
			_queue("far_cache", _job_far_cache.bind(path, side))
			_ms = Time.get_ticks_msec() - t0
			set_process(true)
			return
	_after_cache(false)
	_ms = Time.get_ticks_msec() - t0
	set_process(true)


func _after_cache(have_whole: bool) -> void:
	if have_whole:
		return
	if _far_kind != "dem":
		_queue("far_grid", _job_far_grid.bind(_base["grid"], int(_base["cols"]), 2.0 * _world_half, _far_px))
	if _want_fetch:
		_start_fetch()


## Throws away what was made (the files stay: TerrainCacheSettings and `delete_for_site` remove those).
func invalidate() -> void:
	_stop()
	_reset()
	_key = ""
	hold_ready.emit("far")
	hold_ready.emit("near")


# --------------------------------------------------------------------------
# State
# --------------------------------------------------------------------------

func _reset() -> void:
	_far_img = null
	_far_px = 0
	_far_kind = "none"
	_near_img = null
	_near_px = 0
	_want_fetch = false
	_near_kind = "none"
	_far_rev += 1
	_near_rev += 1
	_plan = {}
	_tiles = []
	_acc = null
	_samples = PackedFloat32Array()
	_offset = NAN
	_held = {}
	_jobs = []
	_results = []
	_finishing = false
	_fetch_done = false
	_far_ms = 0
	_bytes = 0
	_ms = 0
	_dropped_share = 0.0
	_complete = true
	_zoom = 0


func _stop() -> void:
	set_process(false)
	for h: HTTPRequest in _https:
		if is_instance_valid(h):
			h.cancel_request()
	_http_free = []
	for id: int in _running.keys():
		WorkerThreadPool.wait_for_task_completion(id)
	_running = {}
	_jobs = []
	_results_mutex.lock()
	_results = []
	_results_mutex.unlock()


func _blocked() -> bool:
	return IMG.offline_for_test or SimkitMode.blocks("terrain") or not is_inside_tree()


# --------------------------------------------------------------------------
# Workers
# --------------------------------------------------------------------------

func _queue(name: String, c: Callable) -> void:
	_jobs.append({"name": name, "call": c})
	set_process(true)


func _launch() -> void:
	while _running.size() < MAX_TASKS and not _jobs.is_empty():
		var j: Dictionary = _jobs.pop_front()
		var id := WorkerThreadPool.add_task(_run_job.bind(j["name"], j["call"]), false, "snow_hold_" + str(j["name"]))
		_running[id] = j["name"]


## Runs on a worker: the job's answer goes in the results list.
func _run_job(name: String, c: Callable) -> void:
	var out: Dictionary = c.call()
	out["name"] = name
	_results_mutex.lock()
	_results.append(out)
	_results_mutex.unlock()


func _job_near(grid: PackedFloat32Array, res: int, extent_m: float, px: int) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	return {"image": make_image(SnowHold.from_grid(grid, res, extent_m, px), px), "px": px, "ms": Time.get_ticks_msec() - t0}


func _job_far_grid(grid: PackedFloat32Array, res: int, extent_m: float, px: int) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	return {"image": make_image(SnowHold.from_grid(grid, res, extent_m, px), px), "px": px, "ms": Time.get_ticks_msec() - t0}


func _job_far_cache(path: String, px: int) -> Dictionary:
	var c := SnowHold.decode_cache(FileAccess.get_file_as_bytes(path))
	if c.is_empty() or int(c["px"]) != px:
		return {"ok": false}
	return {"ok": true, "image": make_image(c["rgba"], px), "px": px, "complete": bool(c["complete"])}


## A tile's PNG: decode, sample the offset, and (once the offset is known) clean and add it to the sums.
func _job_decode(idx: int, tile: Vector2i, body: PackedByteArray, offset: float) -> Dictionary:
	var h := ELEV.decode_terrarium_png(body)
	if h.size() != SnowHold.TILE_PX * SnowHold.TILE_PX:
		return {"idx": idx, "ok": false}
	var base := _base_ref()
	var samples := SnowHold.offset_samples(h, tile, int(_plan["z"]), base)
	if is_finite(offset):
		_add_tile(h, tile, offset, base)
		return {"idx": idx, "ok": true, "done": true, "samples": samples}
	return {"idx": idx, "ok": true, "done": false, "samples": samples, "heights": h}


func _job_process(idx: int, tile: Vector2i, h: PackedFloat32Array, offset: float) -> Dictionary:
	_add_tile(h, tile, offset, _base_ref())
	return {"idx": idx, "ok": true, "done": true, "samples": PackedFloat32Array()}


func _add_tile(h: PackedFloat32Array, tile: Vector2i, offset: float, base: Dictionary) -> void:
	var z := int(_plan["z"])
	var use := SnowHold.clean(h, tile, z, base, offset)
	var part := SnowHold.tile_partial(h, tile, z, _lat, _lon, _world_half, _far_px, use)
	_acc_mutex.lock()
	_acc.add(part)
	_acc_mutex.unlock()


func _base_ref() -> Dictionary:
	return {"grid": _base["grid"], "cols": _base["cols"], "rows": _base["rows"], "half_m": _world_half,
			"lat": _lat, "lon": _lon}


func _job_finish(complete: bool) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	_acc_mutex.lock()
	var rgba := _acc.rgba(_world_half)
	var img := make_image(rgba, _far_px)
	var land := _acc.land
	var dropped := _acc.dropped
	_acc_mutex.unlock()
	if TerrainCacheSettings.cache_enabled():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
		var f := FileAccess.open(cache_path(_lat, _lon, _world_half, _far_px), FileAccess.WRITE)
		if f != null:
			f.store_buffer(SnowHold.encode_cache(rgba, _far_px, int(_plan["z"]), complete, 0))
	return {"image": img, "px": _far_px, "ms": Time.get_ticks_msec() - t0, "complete": complete,
			"dropped": float(dropped) / float(maxi(land, 1))}


# --------------------------------------------------------------------------
# Tiles
# --------------------------------------------------------------------------

func _start_fetch() -> void:
	if _blocked():
		return
	_acc = SnowHold.Acc.new(_far_px)
	var list: Array = _plan["tiles"]
	# Nearest the site first.
	var mid := Vector2((float(_plan["x0"]) + float(_plan["ntx"]) * 0.5), (float(_plan["y0"]) + float(_plan["nty"]) * 0.5))
	var order := list.duplicate()
	order.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (Vector2(a) + Vector2(0.5, 0.5) - mid).length_squared() < (Vector2(b) + Vector2(0.5, 0.5) - mid).length_squared())
	for t: Vector2i in order:
		# state 0 waiting, 1 fetching, 2 decoding, 3 done, 4 gave up
		_tiles.append({"t": t, "state": 0, "fails": 0, "retry_at": 0.0})
	while _https.size() < HTTP_SLOTS:
		var h := HTTPRequest.new()
		h.timeout = 30.0
		add_child(h)
		h.request_completed.connect(_on_tile.bind(_https.size()))
		_https.append(h)
	_http_free = range(_https.size())


func _next_tile() -> int:
	var now := Time.get_unix_time_from_system()
	for i in _tiles.size():
		var t: Dictionary = _tiles[i]
		if int(t["state"]) == 0 and float(t["retry_at"]) <= now:
			return i
	return -1


func _fetch_more() -> void:
	if _tiles.is_empty() or _blocked():
		return
	while not _http_free.is_empty() and _queued_decodes() < MAX_QUEUED:
		var i := _next_tile()
		if i < 0:
			return
		var slot: int = _http_free.pop_back()
		var tile: Vector2i = _tiles[i]["t"]
		_tiles[i]["state"] = 1
		_tiles[i]["slot"] = slot
		var err := (_https[slot] as HTTPRequest).request(ELEV.TERRARIUM_URL % [int(_plan["z"]), tile.x, tile.y])
		if err != OK:
			_http_free.append(slot)
			_tile_failed(i)


func _queued_decodes() -> int:
	var n := 0
	for j: Dictionary in _jobs:
		if str(j["name"]) == "decode":
			n += 1
	return n


func _on_tile(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, slot: int) -> void:
	_http_free.append(slot)
	var idx := -1
	for i in _tiles.size():
		if int(_tiles[i]["state"]) == 1 and int(_tiles[i].get("slot", -1)) == slot:
			idx = i
			break
	if idx < 0:
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200 or body.is_empty():
		# A 4xx other than 429 is a tile that is not there: no use asking again.
		var permanent := result == HTTPRequest.RESULT_SUCCESS and code >= 400 and code < 500 and code != 429
		if permanent:
			_tiles[idx]["fails"] = MAX_FAILS
		_tile_failed(idx)
		return
	_bytes += body.size()
	_tiles[idx]["state"] = 2
	_queue("decode", _job_decode.bind(idx, _tiles[idx]["t"], body, _offset))


func _tile_failed(idx: int) -> void:
	var n := int(_tiles[idx]["fails"]) + 1
	_tiles[idx]["fails"] = n
	if n >= MAX_FAILS:
		_tiles[idx]["state"] = 4
		_complete = false
	else:
		_tiles[idx]["state"] = 0
		_tiles[idx]["retry_at"] = Time.get_unix_time_from_system() + minf(RETRY_FIRST_S * pow(2.0, n - 1), RETRY_MAX_S)


# --------------------------------------------------------------------------
# The step
# --------------------------------------------------------------------------

func _process(_delta: float) -> void:
	_drain()
	_launch()
	_fetch_more()
	_maybe_offset()
	_maybe_finish()
	if _jobs.is_empty() and _running.is_empty() and not _fetching() and not _has_results():
		set_process(false)


func _has_results() -> bool:
	_results_mutex.lock()
	var n := _results.size()
	_results_mutex.unlock()
	return n > 0


func _drain() -> void:
	for id: int in _running.keys():
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			_running.erase(id)
	_results_mutex.lock()
	var got := _results
	_results = []
	_results_mutex.unlock()
	for r: Dictionary in got:
		match str(r["name"]):
			"near":
				_near_img = r["image"]
				_near_px = int(r["px"])
				_near_kind = "dem"
				_near_rev += 1
				hold_ready.emit("near")
			"far_grid":
				# The real tiles win if they got here first.
				if _far_kind != "dem":
					_far_img = r["image"]
					_far_px = int(r["px"])
					_far_kind = "grid"
					_far_rev += 1
					hold_ready.emit("far")
			"decode", "process":
				_tile_result(r)
			"far_cache":
				if bool(r["ok"]):
					_far_img = r["image"]
					_far_px = int(r["px"])
					_far_kind = "dem"
					_far_rev += 1
					_complete = bool(r["complete"])
					hold_ready.emit("far")
				_after_cache(bool(r["ok"]) and _complete)
			"finish":
				_far_img = r["image"]
				_far_px = int(r["px"])
				_far_kind = "dem"
				_far_rev += 1
				_dropped_share = float(r["dropped"])
				_finishing = false
				# Once: without this the same tiles were summed into the same map for ever.
				_fetch_done = true
				_acc = null
				_far_ms = int(r["ms"])
				hold_ready.emit("far")


func _tile_result(r: Dictionary) -> void:
	var idx := int(r["idx"])
	if idx < 0 or idx >= _tiles.size():
		return
	if not bool(r["ok"]):
		_tile_failed(idx)
		return
	_samples.append_array(r["samples"])
	if bool(r["done"]):
		_tiles[idx]["state"] = 3
	else:
		_tiles[idx]["state"] = 2
		if is_finite(_offset):
			# It was decoded before the offset was fixed: clean it now.
			_queue("process", _job_process.bind(idx, _tiles[idx]["t"], r["heights"], _offset))
		else:
			_held[idx] = r["heights"]


## The datum offset is the median over all the tiles; once a third have been looked at (or every one has)
## it is fixed, and the tiles held back are cleaned and summed.
func _maybe_offset() -> void:
	if is_finite(_offset) or _tiles.is_empty():
		return
	var looked := 0
	var open := 0
	for i in _tiles.size():
		var st := int((_tiles[i] as Dictionary)["state"])
		if st == 3 or (st == 2 and _held.has(i)):
			looked += 1
		if st <= 2:
			open += 1
	if looked * 3 < _tiles.size() and open > 0:
		return
	var off := SnowHold.robust_offset(_samples)
	if not is_finite(off):
		if open > 0:
			return
		off = 0.0
	_offset = off
	for idx: int in _held.keys():
		_queue("process", _job_process.bind(idx, _tiles[idx]["t"], _held[idx], _offset))
	_held = {}


func _maybe_finish() -> void:
	if _fetch_done or _finishing or _tiles.is_empty() or _acc == null or not is_finite(_offset):
		return
	for t: Dictionary in _tiles:
		if int(t["state"]) < 3:
			return
	if not _jobs.is_empty() or not _running.is_empty() or _has_results():
		return
	if _acc.tiles == 0:
		_fetch_done = true   # nothing came: the stand-in stays
		return
	_finishing = true
	_queue("finish", _job_finish.bind(_complete))
