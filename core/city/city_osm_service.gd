extends Node

## CityOsmService (autoload): downloads and keeps the city packs (F-058,
## CityOsmParse) beside the v6 vector cache, which it never touches. One request
## at a time to the public Overpass server; reading, parsing and writing are on a
## worker. A download that fails leaves the older file where it was.
## Prints counts, never coordinates.

signal pack_ready(kind: String, key: String, pack: Dictionary)
## `reason`: busy | network | timeout | unreadable | refused | offline | none
## (none = asked for the saved copy only, and there is none).
signal pack_failed(kind: String, key: String, reason: String)

const OVERPASS_URL := "https://overpass-api.de/api/interpreter"
const CACHE_DIR := "user://terrain_cache/city"
const REQUEST_TIMEOUT := 120.0
const MAX_RETRIES := 3
const MAX_CACHE_BYTES := 32 * 1024 * 1024

## Checks: every download fails (the saved copies still load).
var offline_for_test := false
var retry_backoff_s := 4.0
## Checks print it: {<kind>: {ms, bytes, from}} of the last read or parse.
var stats := {}

var _http: HTTPRequest = null
var _queue: Array = []
var _job := {}
var _task := -1


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


static func key_for(kind: String, lat: float, lon: float, half_m: float) -> String:
	return "city_%s_v%d_%.4f_%.4f_%d" % [kind, int(CityOsmParse.VERSIONS.get(kind, 0)), lat, lon, int(half_m)]


static func path_for(key: String) -> String:
	return "%s/%s.pack" % [CACHE_DIR, key]


## The saved copy, else a download. `force` downloads anyway; `saved_only` never does.
func request_pack(kind: String, lat: float, lon: float, half_m: float, force := false,
		saved_only := false) -> void:
	var key := key_for(kind, lat, lon, half_m)
	for q: Dictionary in _queue:
		if q["key"] == key and q["saved_only"] == saved_only:
			q["force"] = bool(q["force"]) or force
			return
	_queue.append({"kind": kind, "key": key, "lat": lat, "lon": lon, "half": half_m, "force": force,
		"saved_only": saved_only, "tries": 0})
	_next()


func is_busy() -> bool:
	return not _job.is_empty() or not _queue.is_empty()


func _next() -> void:
	if not _job.is_empty() or _queue.is_empty():
		return
	_job = _queue.pop_front()
	var path := path_for(_job["key"])
	if not bool(_job["force"]) and TerrainCacheSettings.cache_enabled() and FileAccess.file_exists(path):
		_run(_read_file.bind(path, str(_job["kind"])), _on_read)
	elif bool(_job["saved_only"]):
		_fail.call_deferred("none")
	else:
		_post()


## Runs `work` on a worker and hands its answer to `then` on the main thread.
func _run(work: Callable, then: Callable) -> void:
	_task = WorkerThreadPool.add_task(func() -> void:
		_done.call_deferred(work.call(), then), false, "city map data")


func _done(out: Dictionary, then: Callable) -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if not _job.is_empty():
		then.call(out)


static func _read_file(path: String, kind: String) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null or f.get_length() > MAX_CACHE_BYTES * 4:
		return {"ok": false}
	var v: Variant = f.get_var(false)   # never objects
	return {"ok": CityOsmParse.is_pack(v, kind), "pack": v,
		"ms": float(Time.get_ticks_usec() - t0) / 1000.0}


func _on_read(out: Dictionary) -> void:
	if bool(out.get("ok", false)):
		stats[_job["kind"]] = {"ms": out["ms"], "from": "disk"}
		_finish(out["pack"])
	elif bool(_job["saved_only"]):
		_fail("none")
	else:
		_post()   # an unreadable file is replaced by a fresh download


func _post() -> void:
	if SimkitMode.blocks("osm"):
		_fail.call_deferred("offline")
		return
	if offline_for_test:
		_retry_or_fail.call_deferred("network")
		return
	if _http == null:
		_http = HTTPRequest.new()
		_http.timeout = REQUEST_TIMEOUT
		_http.use_threads = true
		add_child(_http)
		_http.request_completed.connect(_on_reply)
	var q := CityOsmParse.query(_job["kind"], GeoMath.bbox_for(_job["lat"], _job["lon"], _job["half"]))
	var err := _http.request(OVERPASS_URL, PackedStringArray([
		"Content-Type: application/x-www-form-urlencoded", "User-Agent: SIMbiogenesis-Terrain/1.0"]),
		HTTPClient.METHOD_POST, "data=%s" % q.uri_encode())
	if err != OK:
		_retry_or_fail.call_deferred("network")


func _on_reply(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if _job.is_empty():
		return
	if result != HTTPRequest.RESULT_SUCCESS:
		_retry_or_fail("network")
	elif code == 429 or code >= 500:
		_retry_or_fail("busy")
	elif code != 200:
		_fail("refused")
	else:
		var save := path_for(_job["key"]) if TerrainCacheSettings.cache_enabled() else ""
		_run(_read_reply.bind(body, _job["kind"], _job["lat"], _job["lon"], save), _on_parsed)


static func _read_reply(body: PackedByteArray, kind: String, lat: float, lon: float, save: String) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var out := CityOsmParse.parse(kind, JSON.parse_string(body.get_string_from_utf8()), lat, lon)
	if bool(out["ok"]):
		out["pack"]["unix"] = int(Time.get_unix_time_from_system())
		if not save.is_empty():
			_write_file(save, out["pack"])
	out["ms"] = float(Time.get_ticks_usec() - t0) / 1000.0
	out["bytes"] = body.size()
	return out


## Written beside and then swapped in, so a crash half way keeps the older copy.
static func _write_file(path: String, pack: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var tmp := path + ".tmp"
	var f := FileAccess.open_compressed(tmp, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return
	f.store_var(pack, false)
	f.close()
	DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))


func _on_parsed(out: Dictionary) -> void:
	if not bool(out["ok"]):
		_retry_or_fail(str(out["reason"]))
		return
	stats[_job["kind"]] = {"ms": out["ms"], "bytes": out["bytes"], "from": "download"}
	_finish(out["pack"])


func _finish(pack: Dictionary) -> void:
	var j := _job
	_job = {}
	print("CityOsmService: %s: %s" % [j["kind"], CityOsmParse.summary(pack)])
	pack_ready.emit(j["kind"], j["key"], pack)
	_next()


func _retry_or_fail(reason: String) -> void:
	if _job.is_empty():
		return
	_job["tries"] = int(_job["tries"]) + 1
	if int(_job["tries"]) > MAX_RETRIES or not is_inside_tree():
		_fail(reason)
		return
	var key := str(_job["key"])
	get_tree().create_timer(retry_backoff_s * float(_job["tries"])).timeout.connect(_post_again.bind(key),
		CONNECT_ONE_SHOT)


func _post_again(key: String) -> void:
	if str(_job.get("key", "")) == key:
		_post()


func _fail(reason: String) -> void:
	if _job.is_empty():
		return
	var j := _job
	_job = {}
	if reason != "none":
		print("CityOsmService: %s not downloaded (%s)" % [j["kind"], reason])
	pack_failed.emit(j["kind"], j["key"], reason)
	_next()
