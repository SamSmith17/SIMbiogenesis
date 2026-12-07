extends Node

## ImageryService — fetches satellite imagery for a location as a single draped
## texture for the generated terrain (ROADMAP Pillar 1, the recognizable-place
## requirement).
##
## Source: ESRI World Imagery XYZ tiles (JPEG, which Godot decodes natively — raw
## Sentinel-2 JP2 is intentionally avoided in v1). Tiles covering the bounding box
## are fetched at a zoom chosen from the extent, stitched into one image, then
## cropped to the exact bbox so UV 0..1 aligns with the terrain mesh.
##   https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer
##   Free for use with attribution (see attribution()).
##
## HTTP + cache + deferred-signal pattern mirrors core/weather_service.gd. Stitched
## results cache as PNG under user://terrain_cache/imagery/. Offline / on failure:
## emits a neutral texture so the world still loads.

## `tag` distinguishes concurrent layers for one site, e.g. "base" (the full ~30 km
## drape) vs "detail" (the high-res centre patch). Callers connecting older 2-arg
## handlers still work — Godot drops the extra arg.
signal imagery_ready(key: String, texture: ImageTexture, tag: String)
signal imagery_failed(reason: String, tag: String)
signal imagery_progress(done: int, total: int)

const TILE_URL := "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/%d/%d/%d"
const CACHE_DIR := "user://terrain_cache/imagery"
## v3: exact geographic bbox crop (Mercator-linear pixels). Mesh sampling
## corrects Mercator↔equirect in the terrain shader. v2 centre-bias crops broke
## OSM registration (shifted buildings south); do not reuse those files.
const CACHE_VERSION := "v3"
const TILE_PX := 256
const ATTRIBUTION := "Imagery © Esri, Maxar, Earthstar Geographics, and the GIS User Community"
## Polite spacing between tiles, and backoff when a tile server throttles us.
## Pause of one download slot between its tiles.
const TILE_DELAY := 0.05
## Tiles fetched at once (as the globe does from the same server). One at a time, a
## 6 km square at z17 (~800 tiles) took longer than the load's 180 s wait.
const SLOTS := 6
## Finished tiles of a layer still being downloaded, one folder a layer key, so a
## download cut short (the world closed, a test ended) carries on where it stopped.
## The folder goes when the layer is done.
const PARTIAL_DIR := "user://terrain_cache/imagery_partial"
const RETRY_BACKOFF := 3.0
const MAX_RETRIES := 4

## The download slots: [{http, i (tile index, -1 idle), src_i, retries}].
var _slots: Array = []
## Attribution per layer tag for the mosaic that tag last received (the
## sources its tiles actually came from — see ImagerySources).
var _attrib_by_tag: Dictionary = {}
## Drape compression tasks in flight (sequence number → WorkerThreadPool
## task id). Keyed by a sequence number, not the layer: a second request for
## the same layer before the first finished would otherwise overwrite the id,
## and that task was never waited on (an un-waited task crashed on quit).
var _hq_tasks: Dictionary = {}
var _task_seq := 0
## Pre-decoded & GPU-compressed cached drapes warmed during Globe fly-in:
## key -> {img: Image, from: String, z: int, chain: Array}.
var _warm_images: Dictionary = {}
## Keys currently decoding in a prewarm worker -> Array of waiting [tag, fetch_args].
var _prewarm_inflight: Dictionary = {}
var _busy: bool = false
var _job: Dictionary = {}
## Pending jobs (one layer downloads at a time, over SLOTS connections).
var _pending: Array[Dictionary] = []
## Bumped per job and per reset_session: a retry timer or a stale HTTP reply
## only acts while the job it was armed for is still the current one.
var _job_seq := 0


## Test switch: every download fails as a dropped connection does (cached
## layers still load). Set by checks, or `--imagery-offline` after "--".
static var offline_for_test := false


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PARTIAL_DIR))
	_ensure_slots()
	if "--imagery-offline" in OS.get_cmdline_user_args():
		offline_for_test = true
		print("ImageryService: --imagery-offline — every download will fail")


func _ensure_slots() -> void:
	while _slots.size() < SLOTS:
		var http := HTTPRequest.new()
		http.timeout = 60.0
		# Off the frame loop: at 10 fps during a load, a request polled once a
		# frame takes a second.
		http.use_threads = true
		add_child(http)
		var n := _slots.size()
		_slots.append({"http": http, "i": -1, "src_i": 0, "retries": 0, "open": false})
		http.request_completed.connect(_on_request_completed.bind(n))


func _cancel_slots() -> void:
	for s_v in _slots:
		var s: Dictionary = s_v
		if bool(s["open"]):
			(s["http"] as HTTPRequest).cancel_request()
		s["open"] = false
		s["i"] = -1


func attribution() -> String:
	var extra: Array = []
	for a in _attrib_by_tag.values():
		if str(a) != ATTRIBUTION and not extra.has(a):
			extra.append(a)
	if extra.is_empty():
		return ATTRIBUTION
	return ATTRIBUTION + " · " + " · ".join(PackedStringArray(extra))


## Drop every queued and in-flight layer (a new map load). This service is an
## autoload and outlives the scene: without this the previous load's hyper /
## site / detail jobs kept downloading ahead of the new load's base drape (the
## base phase then timed out on a slow 8k site patch) and their results were
## taken by the new loader. BC7 tasks already running finish and emit; the
## loader drops results whose key is not its own (TerrainExtents.key_matches).
func reset_session() -> void:
	_cancel_slots()
	_job_seq += 1
	_busy = false
	_job = {}
	_pending.clear()


## Drop the queued and in-flight jobs of these layer tags (a drape switch:
## ShorelineHistory moving to another archived capture must not wait behind
## the previous capture's 600-tile hyper download). Other tags keep going.
func cancel_tags(tags: Array) -> void:
	var keep: Array[Dictionary] = []
	for j in _pending:
		if not tags.has(str(j.get("tag", ""))):
			keep.append(j)
	_pending = keep
	if _busy and not _job.is_empty() and tags.has(str(_job.get("tag", ""))):
		_cancel_slots()
		_job_seq += 1
		_busy = false
		_job = {}
		_start_next()


## Attribution for one layer ("hyper", "site", …): the sources its tiles came from.
func attribution_for(tag: String) -> String:
	return str(_attrib_by_tag.get(tag, ATTRIBUTION))


## Fetch (or load from cache) draped imagery for the square of side
## (2*half_extent_m) centred on (lat, lon). Emits imagery_ready when done.
## `tag` labels the layer ("base", "detail", …) and is echoed back in the signals;
## `max_zoom` caps the zoom pick (raise it for a small high-res centre patch).
## Multiple requests run one after another, so base + detail can be
## fired together without colliding.
##
## `sources` is a per-tile fallback chain of ImagerySources ids (empty = plain
## ESRI, byte-identical to before): each tile is taken from the first source
## that holds it. `hq` compresses the GPU copy to BC7 on a worker thread
## instead of DXT1 — for the sharpest layer, where DXT1's two-colour 4×4
## blocks read as pixelation at walking height.
func request_imagery(lat: float, lon: float, half_extent_m: float,
		target_px: int = 2048, tag: String = "base", max_zoom: int = 17,
		force_refetch: bool = false, sources: Array = [], hq: bool = false) -> void:
	var bbox := GeoMath.bbox_for(lat, lon, half_extent_m)
	var z := GeoMath.pick_zoom(bbox, target_px, max_zoom)
	var chain: Array = sources.duplicate() if not sources.is_empty() else ImagerySources.default_chain()
	var key := layer_key(lat, lon, half_extent_m, target_px, max_zoom, sources)
	if not force_refetch and TerrainCacheSettings.cache_enabled():
		if _warm_images.has(key):
			var w: Dictionary = _warm_images[key]
			_warm_images.erase(key)
			_deliver_warm_cached.call_deferred(key, w["img"] as Image, tag,
				str(w["from"]), int(w["z"]), w["chain"] as Array)
			return
		var fargs := [lat, lon, half_extent_m, target_px, tag, max_zoom, true, sources, hq]
		if _prewarm_inflight.has(key):
			(_prewarm_inflight[key] as Array).append([tag, fargs])
			return
		var cands := PackedStringArray()
		for cand in cache_candidates(key):
			if FileAccess.file_exists(cand):
				cands.append(cand)
		if not cands.is_empty():
			# Decoded and compressed on a worker (a 7556² detail PNG was ~0.75 s
			# to decode and ~0.4 s to mip + DXT1, all on the main thread).
			_load_cached_async(key, cands, tag, z, chain, hq, fargs)
			return
	print("ImageryService: '%s' layer not cached — fetching z%d tiles …" % [tag, z])

	var rng := GeoMath.tile_range_for_bbox(bbox, z)
	var cols := int(rng["max_x"]) - int(rng["min_x"]) + 1
	var rows := int(rng["max_y"]) - int(rng["min_y"]) + 1
	var tiles := []
	for ty in range(int(rng["min_y"]), int(rng["max_y"]) + 1):
		for tx in range(int(rng["min_x"]), int(rng["max_x"]) + 1):
			tiles.append(Vector2i(tx, ty))
	var partial := ""
	if TerrainCacheSettings.cache_enabled():
		partial = PARTIAL_DIR.path_join(key)
		if force_refetch:
			_drop_partial(partial)
	var stitched := Image.create(cols * TILE_PX, rows * TILE_PX, false, Image.FORMAT_RGB8)
	_pending.append({
		"key": key,
		"tag": tag,
		"z": z,
		"bbox": bbox,
		"min_x": int(rng["min_x"]),
		"min_y": int(rng["min_y"]),
		"cols": cols,
		"rows": rows,
		"tiles": tiles,
		"next": 0,
		"done": 0,
		"img": stitched,
		"partial": partial,
		"have": {},
		"chain": chain,
		"used": {},
		"hq": hq,
	})
	_start_next()


## Begin the next queued job if idle.
func _start_next() -> void:
	if _busy or _pending.is_empty():
		return
	_job = _pending.pop_front()
	_job_seq += 1
	_job["seq"] = _job_seq
	_busy = true
	if offline_for_test:
		_fail.call_deferred("offline (test)")
		return
	_ensure_slots()
	_job["have"] = _partial_tiles(str(_job["partial"]))
	if not (_job["have"] as Dictionary).is_empty():
		print("ImageryService: '%s' layer: %d of %d tiles were already downloaded" % [
			_job["tag"], (_job["have"] as Dictionary).size(), (_job["tiles"] as Array).size()])
	var seq := int(_job["seq"])
	for n in _slots.size():
		# A slot that fails at once drops the job.
		if int(_job.get("seq", -1)) != seq:
			return
		_next_tile(n)


## Gives slot `n` the next tile of the job (nothing left: it goes idle).
func _next_tile(n: int) -> void:
	var s: Dictionary = _slots[n]
	var i := int(_job["next"])
	if i >= (_job["tiles"] as Array).size():
		s["i"] = -1
		return
	_job["next"] = i + 1
	s["i"] = i
	s["src_i"] = 0
	s["retries"] = 0
	_fire_tile(n)


func _fire_tile(n: int) -> void:
	var s: Dictionary = _slots[n]
	var t: Vector2i = (_job["tiles"] as Array)[int(s["i"])]
	var have: Dictionary = _job["have"]
	if have.has(t):
		var saved: Array = have[t]
		have.erase(t)
		var img := _decode_tile(FileAccess.get_file_as_bytes(str(saved[0])))
		if img != null:
			s["src_i"] = int(saved[1])
			_place_tile(n, img, true)
			return
	var chain: Array = _job["chain"]
	var src := str(chain[clampi(int(s["src_i"]), 0, chain.size() - 1)])
	var url := ImagerySources.tile_url(src, int(_job["z"]), t.x, t.y)
	var err := ERR_UNAVAILABLE if SimkitMode.blocks("terrain") else (s["http"] as HTTPRequest).request(url)
	if err != OK:
		_fail("HTTPRequest error %d" % err)
		return
	s["open"] = true


func _on_request_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray, n: int) -> void:
	var s: Dictionary = _slots[n]
	# A reply the job it belonged to did not wait for.
	if not bool(s["open"]):
		return
	s["open"] = false
	if _job.is_empty() or int(s["i"]) < 0:
		return
	if result != HTTPRequest.RESULT_SUCCESS:
		if _next_source(n):
			return
		_fail("fetch failed (result %d, HTTP %d)" % [result, response_code])
		return
	if response_code == 429 or response_code >= 500:
		var retries := int(s["retries"]) + 1
		s["retries"] = retries
		if retries > MAX_RETRIES:
			if _next_source(n):
				return
			_fail("rate limited (HTTP %d) after %d retries" % [response_code, MAX_RETRIES])
			return
		_after(RETRY_BACKOFF * float(retries), _fire_tile.bind(n))
		return
	if response_code != 200:
		if _next_source(n):
			return
		_fail("fetch failed (result %d, HTTP %d)" % [result, response_code])
		return
	var tile_img := _decode_tile(body)
	if tile_img == null:
		if _next_source(n):
			return
		_fail("tile decode failed")
		return
	# A source that does not hold this tile (an empty cache tile, ESRI's
	# placeholder): try the next one in the chain. The LAST source's tile is
	# kept whatever it holds — the whole-mosaic placeholder test in _finish
	# still rejects a layer that is nothing but placeholders.
	var chain: Array = _job["chain"]
	if int(s["src_i"]) < chain.size() - 1 and ImagerySources.is_blank_tile(tile_img):
		if _next_source(n):
			return
	_save_partial(n, body)
	_place_tile(n, tile_img, false)


## ESRI World Imagery serves JPEG; ArcGIS image caches mix JPEG and PNG.
static func _decode_tile(body: PackedByteArray) -> Image:
	if body.size() < 8:
		return null
	var img := Image.new()
	var err := ERR_INVALID_DATA
	if body[0] == 0xFF and body[1] == 0xD8:
		err = img.load_jpg_from_buffer(body)
	elif body[0] == 0x89 and body[1] == 0x50:
		err = img.load_png_from_buffer(body)
	return img if err == OK else null


## Slot `n`'s tile goes into the mosaic, and the slot takes the next one.
func _place_tile(n: int, tile_img: Image, from_disk: bool) -> void:
	var s: Dictionary = _slots[n]
	var chain: Array = _job["chain"]
	var used: Dictionary = _job["used"]
	var src_id := str(chain[clampi(int(s["src_i"]), 0, chain.size() - 1)])
	used[src_id] = int(used.get(src_id, 0)) + 1
	if tile_img.get_format() != Image.FORMAT_RGB8:
		tile_img.convert(Image.FORMAT_RGB8)
	var tiles: Array = _job["tiles"]
	var t: Vector2i = tiles[int(s["i"])]
	var px := (t.x - int(_job["min_x"])) * TILE_PX
	var py := (t.y - int(_job["min_y"])) * TILE_PX
	(_job["img"] as Image).blit_rect(tile_img, Rect2i(0, 0, TILE_PX, TILE_PX), Vector2i(px, py))
	s["i"] = -1
	var done := int(_job["done"]) + 1
	_job["done"] = done
	var seq := int(_job["seq"])
	imagery_progress.emit(done, tiles.size())
	# A listener may have dropped the job.
	if int(_job.get("seq", -1)) != seq:
		return
	if done >= tiles.size():
		_finish()
	else:
		_after(0.0 if from_disk else TILE_DELAY, _next_tile.bind(n))


## Move slot `n`'s tile on to the next source in the chain; false at the end.
func _next_source(n: int) -> bool:
	var s: Dictionary = _slots[n]
	if int(s["src_i"]) + 1 >= (_job["chain"] as Array).size():
		return false
	s["src_i"] = int(s["src_i"]) + 1
	s["retries"] = 0
	_after(TILE_DELAY, _fire_tile.bind(n))
	return true


func _save_partial(n: int, body: PackedByteArray) -> void:
	var dir := str(_job["partial"])
	if dir.is_empty():
		return
	var s: Dictionary = _slots[n]
	var t: Vector2i = (_job["tiles"] as Array)[int(s["i"])]
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open("%s/%d_%d_%d.tile" % [dir, t.x, t.y, int(s["src_i"])], FileAccess.WRITE)
	if f != null:
		f.store_buffer(body)


## The tiles an earlier download of this layer left: {Vector2i: [path, source index]}.
static func _partial_tiles(dir: String) -> Dictionary:
	var out := {}
	if dir.is_empty() or not DirAccess.dir_exists_absolute(dir):
		return out
	for f in DirAccess.get_files_at(dir):
		var b := f.get_basename().split("_")
		if f.get_extension() == "tile" and b.size() == 3:
			out[Vector2i(int(b[0]), int(b[1]))] = [dir.path_join(f), int(b[2])]
	return out


static func _drop_partial(dir: String) -> void:
	if not dir.begins_with(PARTIAL_DIR + "/") or not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		if f.get_extension() == "tile":
			DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)


func _after(delay: float, cb: Callable) -> void:
	var seq := int(_job.get("seq", -1))
	var fire := func() -> void:
		if _busy and not _job.is_empty() and int(_job.get("seq", -2)) == seq:
			cb.call()
	get_tree().create_timer(delay).timeout.connect(fire, CONNECT_ONE_SHOT)


func _finish() -> void:
	var stitched: Image = _job["img"]
	var z := int(_job["z"])
	var bbox: Dictionary = _job["bbox"]
	# Exact geographic bbox crop — UV 0..1 corners match GeoMath.bbox_for.
	# Mercator nonlinearity vs the tangent-plane mesh is corrected in the
	# terrain shader (equirect_to_mercator_uv), not by shifting this crop.
	var crop := mercator_bbox_crop_rect(
		stitched.get_width(), stitched.get_height(),
		int(_job["min_x"]), int(_job["min_y"]), z, bbox)
	var region := stitched.get_region(crop)

	# ESRI returns HTTP-200 "Map data not yet available" placeholder tiles at
	# zooms it doesn't cover for a region (rural z20+). A mosaic of them is
	# near-uniform light grey — caching/serving that poisons drapes and roof
	# orthos, so treat it as a failed layer instead.
	if _region_is_placeholder(region):
		var bad_tag := str(_job.get("tag", "base"))
		var bad_z := int(_job["z"])
		_drop_partial(str(_job["partial"]))
		_busy = false
		_job = {}
		imagery_failed.emit(
			I18n.f("zoom {bad_z} not covered here (placeholder tiles)", {"bad_z": "%d" % bad_z}), bad_tag)
		_start_next()
		return

	var key := str(_job["key"])
	var tag := str(_job.get("tag", "base"))
	var used: Dictionary = _job.get("used", {})
	var hq := bool(_job.get("hq", false))
	if TerrainCacheSettings.cache_enabled():
		region.save_png("%s/%s.png" % [CACHE_DIR, key])
		if used.size() > 1 or (used.size() == 1 and not used.has("esri")):
			_save_sources_sidecar(key, used)
	_drop_partial(str(_job["partial"]))
	var used_ids: Array = used.keys()
	_attrib_by_tag[tag] = ImagerySources.attribution_for(used_ids if not used_ids.is_empty() else ["esri"])
	if used.size() > 1 or (used.size() == 1 and not used.has("esri")):
		print("ImageryService: '%s' layer tiles by source %s" % [tag, JSON.stringify(used)])
	_busy = false
	_job = {}
	if hq:
		_emit_hq_async(key, region, tag)
	else:
		_emit_drape(key, region, tag, false)
	_start_next()


## BC7 the GPU copy on a worker thread (about 4 s for a 5k² drape — too long
## for the main thread), then emit on the main thread. Falls back to DXT1 if
## BC7 is unavailable on this platform.
func _emit_hq_async(key: String, img: Image, tag: String) -> void:
	var work := img.duplicate() as Image
	_task_seq += 1
	var seq := _task_seq
	var task := func() -> void:
		if not work.has_mipmaps():
			work.generate_mipmaps()
		if can_compress_bc() and work.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_SRGB) != OK:
			work.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)
		_emit_hq_done.call_deferred(key, work, tag, seq)
	_hq_tasks[seq] = WorkerThreadPool.add_task(task, false, "imagery_bc7_%s" % tag)


## A cached layer: the first of `cands` that decodes is mipped and
## compressed on a worker thread (BC7 for an HQ layer, else DXT1 as
## _make_drape_texture does), then _cached_done reports it on the main thread
## exactly as the synchronous path did. If none decodes, the layer is
## downloaded (`fetch_args` = this request_imagery call with force_refetch),
## as when the old loop found no loadable file.
func _load_cached_async(key: String, cands: PackedStringArray, tag: String, z: int,
		chain: Array, hq: bool, fetch_args: Array) -> void:
	_task_seq += 1
	var seq := _task_seq
	var task := func() -> void:
		var img := Image.new()
		var from := ""
		for cand in cands:
			if img.load(cand) == OK:
				from = cand
				break
		if from.is_empty():
			_cached_done.call_deferred(key, null, tag, seq, "", z, chain, fetch_args)
			return
		if hq:
			if not img.has_mipmaps():
				img.generate_mipmaps()
			if can_compress_bc() and img.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_SRGB) != OK:
				img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)
		else:
			_compress_drape(img)
		_cached_done.call_deferred(key, img, tag, seq, from, z, chain, fetch_args)
	_hq_tasks[seq] = WorkerThreadPool.add_task(task, false, "imagery_cache_%s" % tag)


func _cached_done(key: String, img: Variant, tag: String, seq: int, from: String, z: int,
		chain: Array, fetch_args: Array) -> void:
	if _hq_tasks.has(seq):
		WorkerThreadPool.wait_for_task_completion(int(_hq_tasks[seq]))
		_hq_tasks.erase(seq)
	if not (img is Image):
		callv("request_imagery", fetch_args)
		return
	var pk := plain_key(key)
	var plain := not pk.is_empty() and (from == cache_path_for(pk)
		or from == cache_path_for(pk).replace("img_v3_", "img_v1_"))
	if from != cache_path_for(key):
		print("ImageryService: '%s' layer from an older cache file (%s)" % [tag, from.get_file()])
	print("ImageryService: '%s' layer served from cache (%s, z%d) — no download" % [tag, key, z])
	# A pre-source-chain file is a plain ESRI mosaic.
	_attrib_by_tag[tag] = ImagerySources.attribution_for(["esri"] if plain else _cached_sources(key, chain))
	imagery_ready.emit(key, ImageTexture.create_from_image(img as Image), tag)


func _deliver_warm_cached(key: String, img: Image, tag: String, from: String,
		z: int, chain: Array) -> void:
	var pk := plain_key(key)
	var plain := not pk.is_empty() and (from == cache_path_for(pk)
		or from == cache_path_for(pk).replace("img_v3_", "img_v1_"))
	print("ImageryService: '%s' layer served from prewarmed cache (%s, z%d) — no download" % [tag, key, z])
	_attrib_by_tag[tag] = ImagerySources.attribution_for(["esri"] if plain else _cached_sources(key, chain))
	imagery_ready.emit(key, ImageTexture.create_from_image(img), tag)


## Background pre-decode + mip + S3TC/BC7 compression of an on-disk drape
## during Globe fly-in so the texture is ready in memory before TerrainLoader
## asks for it. No-op when the layer is not cached on disk.
func prewarm_imagery(lat: float, lon: float, half_extent_m: float,
		target_px: int = 2048, tag: String = "base", max_zoom: int = 17,
		sources: Array = [], hq: bool = false) -> void:
	if not TerrainCacheSettings.cache_enabled():
		return
	var bbox := GeoMath.bbox_for(lat, lon, half_extent_m)
	var z := GeoMath.pick_zoom(bbox, target_px, max_zoom)
	var chain: Array = sources.duplicate() if not sources.is_empty() else ImagerySources.default_chain()
	var key := layer_key(lat, lon, half_extent_m, target_px, max_zoom, sources)
	if _warm_images.has(key) or _prewarm_inflight.has(key):
		return
	var cands := PackedStringArray()
	for cand in cache_candidates(key):
		if FileAccess.file_exists(cand):
			cands.append(cand)
	if cands.is_empty():
		return
	_prewarm_inflight[key] = []
	_task_seq += 1
	var seq := _task_seq
	var task := func() -> void:
		var img := Image.new()
		var from := ""
		for cand in cands:
			if img.load(cand) == OK:
				from = cand
				break
		if from.is_empty():
			_on_prewarm_done.call_deferred(key, null, seq, "", z, chain)
			return
		if hq:
			if not img.has_mipmaps():
				img.generate_mipmaps()
			if can_compress_bc() and img.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_SRGB) != OK:
				img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)
		else:
			_compress_drape(img)
		_on_prewarm_done.call_deferred(key, img, seq, from, z, chain)
	_hq_tasks[seq] = WorkerThreadPool.add_task(task, false, "imagery_prewarm_%s" % tag)


func _on_prewarm_done(key: String, img: Variant, seq: int, from: String,
		z: int, chain: Array) -> void:
	if _hq_tasks.has(seq):
		WorkerThreadPool.wait_for_task_completion(int(_hq_tasks[seq]))
		_hq_tasks.erase(seq)
	var waiters: Array = _prewarm_inflight.get(key, []) as Array
	_prewarm_inflight.erase(key)
	if not (img is Image):
		for w in waiters:
			var pair: Array = w
			callv("request_imagery", pair[1] as Array)
		return
	if not waiters.is_empty():
		for w in waiters:
			var pair: Array = w
			_deliver_warm_cached(key, img as Image, str(pair[0]), from, z, chain)
		return
	if _warm_images.size() >= 4:
		_warm_images.erase(_warm_images.keys()[0])
	_warm_images[key] = {"img": img, "from": from, "z": z, "chain": chain}


## A plain (DXT1) drape: the mipmaps and the compression on a worker thread
## when the image is big enough to be compressed (a 7556² detail layer took
## ~0.5 s of the main thread), then the texture is made on the main thread
## exactly as _make_drape_texture makes it. The image is handed over: the
## callers never touch it again. Smaller images stay synchronous.
func _emit_drape(key: String, img: Image, tag: String, deferred: bool) -> void:
	if img.get_width() < DRAPE_COMPRESS_MIN_PX:
		if deferred:
			imagery_ready.emit.call_deferred(key, _make_drape_texture(img), tag)
		else:
			imagery_ready.emit(key, _make_drape_texture(img), tag)
		return
	_task_seq += 1
	var seq := _task_seq
	var task := func() -> void:
		_compress_drape(img)
		_emit_hq_done.call_deferred(key, img, tag, seq)
	_hq_tasks[seq] = WorkerThreadPool.add_task(task, false, "imagery_dxt_%s" % tag)


func _emit_hq_done(key: String, img: Image, tag: String, seq: int) -> void:
	# Every WorkerThreadPool task must be waited on; an un-waited one crashed
	# the engine on quit (0xC0000005). The task is at its last line here.
	if _hq_tasks.has(seq):
		WorkerThreadPool.wait_for_task_completion(int(_hq_tasks[seq]))
		_hq_tasks.erase(seq)
	imagery_ready.emit(key, ImageTexture.create_from_image(img), tag)


func _exit_tree() -> void:
	for id in _hq_tasks.values():
		WorkerThreadPool.wait_for_task_completion(int(id))
	_hq_tasks.clear()


## The sources a cached mosaic was stitched from (a JSON sidecar beside the
## PNG); a plain-ESRI cache has none.
func _cached_sources(key: String, chain: Array) -> Array:
	var p := "%s/%s.sources.json" % [CACHE_DIR, key]
	if FileAccess.file_exists(p):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
		if parsed is Dictionary and not (parsed as Dictionary).is_empty():
			return (parsed as Dictionary).keys()
	return ["esri"] if ImagerySources.chain_key(chain).is_empty() else [str(chain[0])]


func _save_sources_sidecar(key: String, used: Dictionary) -> void:
	var f := FileAccess.open("%s/%s.sources.json" % [CACHE_DIR, key], FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(used))


## Pixel rect inside a tile mosaic covering `bbox` exactly (no centre shift).
static func mercator_bbox_crop_rect(stitched_w: int, stitched_h: int,
		min_x: int, min_y: int, z: int, bbox: Dictionary) -> Rect2i:
	var f_nw := GeoMath.lonlat_to_tile_f(bbox["west"], bbox["north"], z)
	var f_se := GeoMath.lonlat_to_tile_f(bbox["east"], bbox["south"], z)
	var x0 := int(round((f_nw.x - float(min_x)) * TILE_PX))
	var y0 := int(round((f_nw.y - float(min_y)) * TILE_PX))
	var x1 := int(round((f_se.x - float(min_x)) * TILE_PX))
	var y1 := int(round((f_se.y - float(min_y)) * TILE_PX))
	x0 = clampi(x0, 0, maxi(stitched_w - 1, 0))
	y0 = clampi(y0, 0, maxi(stitched_h - 1, 0))
	var rw := clampi(x1 - x0, 1, stitched_w - x0)
	var rh := clampi(y1 - y0, 1, stitched_h - y0)
	return Rect2i(x0, y0, rw, rh)


## True when the stitched result is a near-uniform image (ESRI "Map data not
## yet available" placeholders): sample a coarse grid and measure luminance
## spread. Real satellite imagery of ANY landscape has far more variance.
static func _region_is_placeholder(img: Image) -> bool:
	var w := img.get_width()
	var h := img.get_height()
	if w < 8 or h < 8:
		return false
	var lo := 1.0
	var hi := 0.0
	for sy in 8:
		for sx in 8:
			var c := img.get_pixel(w * (2 * sx + 1) / 16, h * (2 * sy + 1) / 16)
			var lum := (c.r + c.g + c.b) / 3.0
			lo = minf(lo, lum)
			hi = maxf(hi, lum)
	return hi - lo < 0.04


## Builds the GPU texture for a drape image: mipmaps + S3TC/DXT compression.
## A 4096² RGBA8 drape with mips is ~89 MB of VRAM; DXT brings it to ~11-22 MB —
## real headroom on the 2 GB shared-memory iGPUs this runs on (and VRAM pressure
## is a contributor to the Vulkan device-lost crashes seen when the editor and
## game share the GPU). CPU-side consumers that call get_image() on the drape
## (landcover gate, scatter samplers, camp scatter) decompress on read.
## Disk cache stays PNG — only the GPU copy is compressed, so cache files and
## every existing code path that loads them are unchanged.
static func _make_drape_texture(img: Image) -> ImageTexture:
	_compress_drape(img)
	return ImageTexture.create_from_image(img)


const DRAPE_COMPRESS_MIN_PX := 1024


## Mipmaps + DXT1 in place for a drape of DRAPE_COMPRESS_MIN_PX or more
## (thread-safe: touches only `img`).
static func _compress_drape(img: Image) -> void:
	if img.get_width() >= DRAPE_COMPRESS_MIN_PX:
		if not img.has_mipmaps():
			img.generate_mipmaps()
		if can_compress_bc():
			img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)


## Godot's BC compressors (cvtt / betsy) are editor-only modules: an exported
## game has none, and Image.compress() then logs an engine error and leaves
## the image as RGBA8. Releases therefore upload drapes uncompressed (about 4x
## the VRAM of DXT1); asking first keeps the error out of every load.
static func can_compress_bc() -> bool:
	return not OS.has_feature("template")


func _fail(reason: String) -> void:
	var tag := str(_job.get("tag", "base"))
	_cancel_slots()
	_busy = false
	_job = {}
	imagery_failed.emit(reason, tag)
	_start_next()


## The cache key request_imagery() uses for these arguments — the one place
## it is computed, so TerrainImageryPlan's "is this layer cached?" can never
## disagree with the request it predicts.
static func layer_key(lat: float, lon: float, half_extent_m: float, target_px: int,
		max_zoom: int, sources: Array = []) -> String:
	var z := GeoMath.pick_zoom(GeoMath.bbox_for(lat, lon, half_extent_m), target_px, max_zoom)
	var chain: Array = sources if not sources.is_empty() else ImagerySources.default_chain()
	var key := _cache_key(lat, lon, half_extent_m, z)
	var ck := ImagerySources.chain_key(chain)
	if not ck.is_empty():
		key += "_" + ck
	return key


static func cache_path_for(key: String) -> String:
	return "%s/%s.png" % [CACHE_DIR, key]


## The files a layer may already be cached as, best first:
##   1. its own name;
##   2. the pre-v3 name (img_v1_…, exact-bbox crops the shader still corrects);
##   3. for a layer fetched through a source chain (hyper, site: the key ends
##      "_esri_clarity" or a regional source id), the name it had BEFORE source
##      chains existed — the same square at the same zoom, as a plain ESRI
##      mosaic. Every chain ends in ESRI, so that is the chain's last resort
##      anyway, and it keeps caches (and shared packs) made before the chains
##      from being ignored and downloaded again.
static func cache_candidates(key: String) -> PackedStringArray:
	var out := PackedStringArray()
	var p := cache_path_for(key)
	out.append(p)
	out.append(p.replace("img_v3_", "img_v1_"))
	var pk := plain_key(key)
	# A Wayback (archived) layer is a photo of ANOTHER YEAR: today's plain
	# mosaic of the same square is not a stand-in for it.
	if not pk.is_empty() and key.find("_" + ImagerySources.WAYBACK_PREFIX) < 0:
		var pp := cache_path_for(pk)
		out.append(pp)
		out.append(pp.replace("img_v3_", "img_v1_"))
	return out


## The first file in cache_candidates() that exists, "" when none.
static func cached_file_for_key(key: String) -> String:
	for c in cache_candidates(key):
		if FileAccess.file_exists(c):
			return c
	return ""


## A chained layer's key without its source suffix ("img_v3_…_z18_esri_clarity"
## -> "img_v3_…_z18"); "" for a key that has none.
static func plain_key(key: String) -> String:
	var at := key.rfind("_z")
	if at < 0:
		return ""
	var rest := key.substr(at + 2)
	var digits := 0
	while digits < rest.length() and rest[digits] >= "0" and rest[digits] <= "9":
		digits += 1
	if digits == 0 or digits >= rest.length() or rest[digits] != "_":
		return ""
	return key.substr(0, at + 2 + digits)


static func _cache_key(lat: float, lon: float, half_extent_m: float, z: int) -> String:
	return "img_%s_%.4f_%.4f_%d_z%d" % [CACHE_VERSION, lat, lon, int(half_extent_m), z]
