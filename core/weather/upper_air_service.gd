class_name UpperAirService
extends Node

## Fetches the upper air (UpperAir) for the sky: the live window (two weeks back, ten days ahead)
## and, for an hour further back, its month. One request at a time, on demand, cached under
## user://weather_cache/upper/. A child of CloudSkyDriver, which is all that reads it.
##
## The request carries coordinates rounded to 0.01 degrees and dates, nothing else. Gated by
## SimkitMode.blocks("upper_air"). With no data the wave clouds fall back on chance.

signal upper_air_ready()

const DIR := "user://weather_cache/upper"
const LIVE_KEY := "live"
const LIVE_MAX_AGE_S := 6.0 * 3600.0
const RETRY_AFTER_S := 1800.0

var _http: HTTPRequest = null
var _series: Dictionary = {}     # key -> {s: series, at: unix fetched}
var _failed: Dictionary = {}     # key -> unix of the failure
var _looked: Dictionary = {}     # key -> its cache file was read
var _queue: Array = []
var _inflight: Dictionary = {}
var _loc := ""
## Checks: a column for every hour, in place of the data.
var forced_column: Array = []


static func cache_path(loc: String, key: String) -> String:
	return "%s/ua_v1_%s_%s.json" % [DIR, loc, key]


static func key_for(unix: float, now: float) -> String:
	if unix >= now - (float(UpperAir.LIVE_PAST_DAYS) - 1.0) * 86400.0:
		return LIVE_KEY if unix <= now + (float(UpperAir.LIVE_AHEAD_DAYS) - 1.0) * 86400.0 else ""
	var d := Time.get_datetime_dict_from_unix_time(int(unix))
	return "%04d_%02d" % [int(d["year"]), int(d["month"])] if int(d["year"]) >= UpperAir.FIRST_YEAR else ""


## The air over the site at `unix`, or [] while it is not known (it is asked for then).
func column_at(lat: float, lon: float, unix: float, ground_asl_m: float = 0.0) -> Array:
	if not forced_column.is_empty():
		return forced_column
	if not is_finite(unix) or not is_finite(lat) or not is_finite(lon):
		return []
	var loc := "%.2f_%.2f" % [lat, lon]
	if loc != _loc:
		_loc = loc
		_series.clear()
		_failed.clear()
		_looked.clear()
		_queue.clear()
	var now := Time.get_unix_time_from_system()
	var key := key_for(unix, now)
	if key.is_empty():
		return []
	_want(key, lat, lon, now)
	var e: Dictionary = _series.get(key, {})
	return UpperAir.column_at(e.get("s", {}), unix, ground_asl_m)


func pending() -> int:
	return _queue.size() + (0 if _inflight.is_empty() else 1)


func _want(key: String, lat: float, lon: float, now: float) -> void:
	if not _looked.has(key):
		_looked[key] = true
		_read_cache(key)
	if _series.has(key) and (key != LIVE_KEY or now - float((_series[key] as Dictionary)["at"]) < LIVE_MAX_AGE_S):
		return
	if SimkitMode.blocks("upper_air") or not is_inside_tree():
		return
	if str(_inflight.get("key", "")) == key and str(_inflight.get("loc", "")) == _loc:
		return
	if now - float(_failed.get(key, 0.0)) < RETRY_AFTER_S:
		return
	for q in _queue:
		if str((q as Dictionary)["key"]) == key:
			return
	# A clock run through the months wants the one it is in, not all it passed.
	while _queue.size() >= 2:
		_queue.pop_front()
	_queue.append({"key": key, "lat": lat, "lon": lon, "loc": _loc})
	_pump()


func _read_cache(key: String) -> void:
	var path := cache_path(_loc, key)
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var s := UpperAir.parse(f.get_as_text())
	if not s.is_empty():
		_series[key] = {"s": s, "at": float(FileAccess.get_modified_time(path))}


func _pump() -> void:
	if not _inflight.is_empty() or _queue.is_empty():
		return
	if _http == null:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
		_http = HTTPRequest.new()
		# The past months can take a minute to answer.
		_http.timeout = 120.0
		add_child(_http)
		_http.request_completed.connect(_on_completed)
	var job: Dictionary = _queue.pop_front()
	var url := UpperAir.live_url(float(job["lat"]), float(job["lon"]))
	if str(job["key"]) != LIVE_KEY:
		var ym := str(job["key"]).split("_")
		url = UpperAir.month_url(float(job["lat"]), float(job["lon"]), int(ym[0]), int(ym[1]))
	if _http.request(url) != OK:
		_failed[job["key"]] = Time.get_unix_time_from_system()
		return
	_inflight = job


func _on_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var job := _inflight
	_inflight = {}
	if not job.is_empty():
		var text := body.get_string_from_utf8() if result == HTTPRequest.RESULT_SUCCESS and code == 200 else ""
		var s := UpperAir.parse(text) if not text.is_empty() else {}
		var now := Time.get_unix_time_from_system()
		if not s.is_empty():
			var f := FileAccess.open(cache_path(str(job["loc"]), str(job["key"])), FileAccess.WRITE)
			if f != null:
				f.store_string(text)
				f.close()
		# The site may have changed while it was out.
		if str(job["loc"]) == _loc:
			if s.is_empty():
				_failed[job["key"]] = now
			else:
				_series[job["key"]] = {"s": s, "at": now}
				upper_air_ready.emit()
	_pump()
