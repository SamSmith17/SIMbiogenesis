class_name SunwardSkyService
extends Node

## Fetches the sky toward the sunrise and the sunset (SunwardSky): the live window, or the month the clock
## is in. One request at a time, on demand, cached under user://weather_cache/sunward/. A child of SunPath,
## which is all that reads it. The request carries places 75 km and more from the site, to a quarter of a
## degree, and dates. Gated by SimkitMode.blocks("sunward_sky"). With no data the way is taken as open.

signal sunward_ready()

const DIR := "user://weather_cache/sunward"
const LIVE_KEY := "live"
const LIVE_MAX_AGE_S := 6.0 * 3600.0
## A month that was not over when it was fetched is asked for again after a day.
const PART_MAX_AGE_S := 86400.0

var _http: HTTPRequest = null
var _series: Dictionary = {}     # key -> {s, at}
var _failed: Dictionary = {}     # key -> [when, how many times in a row]
var _looked: Dictionary = {}
var _queue: Array = []
var _inflight: Dictionary = {}
var _loc := ""


static func cache_path(loc: String, key: String) -> String:
	return "%s/sw_v1_%s_%s.json" % [DIR, loc, key]


static func key_for(unix: float, now: float) -> String:
	if unix >= now - (float(SunwardSky.LIVE_PAST_DAYS) - 1.0) * 86400.0:
		return LIVE_KEY if unix <= now + (float(SunwardSky.LIVE_AHEAD_DAYS) - 1.0) * 86400.0 else ""
	var d := Time.get_datetime_dict_from_unix_time(int(unix))
	return "%04d_%02d" % [int(d["year"]), int(d["month"])] if int(d["year"]) >= SunwardSky.FIRST_YEAR else ""


## Is what was fetched at `at` still good at `now`?
static func is_fresh(key: String, at: float, now: float) -> bool:
	if key == LIVE_KEY:
		return now - at < LIVE_MAX_AGE_S
	var ym := key.split("_")
	var over := Time.get_unix_time_from_datetime_dict({"year": int(ym[0]), "month": int(ym[1]),
		"day": UpperAir.days_in(int(ym[0]), int(ym[1])), "hour": 23, "minute": 59, "second": 59})
	return at > over + (SunwardSky.PAST_LAG_DAYS + 1) * 86400.0 or now - at < PART_MAX_AGE_S


## The way to the sun at `unix` (SunwardSky.way_at), or [] while it is not known (it is asked for then).
func way_at(lat: float, lon: float, unix: float, side: int) -> Array:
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
	return SunwardSky.way_at((_series.get(key, {}) as Dictionary).get("s", {}), unix, side)


func pending() -> int:
	return _queue.size() + (0 if _inflight.is_empty() else 1)


func _want(key: String, lat: float, lon: float, now: float) -> void:
	if not _looked.has(key):
		_looked[key] = true
		_read_cache(key)
	if _series.has(key) and is_fresh(key, float((_series[key] as Dictionary)["at"]), now):
		return
	if SimkitMode.blocks("sunward_sky") or not is_inside_tree():
		return
	if str(_inflight.get("key", "")) == key and str(_inflight.get("loc", "")) == _loc:
		return
	var bad: Array = _failed.get(key, [0.0, 0])
	if now - float(bad[0]) < FarTerrain.retry_s(int(bad[1])):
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
	var s := SunwardSky.parse(FileAccess.get_file_as_string(path))
	if not s.is_empty():
		_series[key] = {"s": s, "at": float(FileAccess.get_modified_time(path))}


static func url_for(key: String, lat: float, lon: float, now: float) -> String:
	if key == LIVE_KEY:
		var d := Time.get_date_dict_from_unix_time(int(now))
		return SunwardSky.live_url(SunwardSky.places(lat, lon, (int(d["month"]) - 1) * 30.4 + int(d["day"])))
	var ym := key.split("_")
	return SunwardSky.month_url(SunwardSky.places(lat, lon, (int(ym[1]) - 0.5) * 30.4), int(ym[0]), int(ym[1]), now)


func _pump() -> void:
	if not _inflight.is_empty() or _queue.is_empty():
		return
	if _http == null:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
		_http = HTTPRequest.new()
		_http.timeout = 120.0
		add_child(_http)
		_http.request_completed.connect(_on_completed)
	var job: Dictionary = _queue.pop_front()
	if _http.request(url_for(str(job["key"]), float(job["lat"]), float(job["lon"]), Time.get_unix_time_from_system())) != OK:
		_note_failure(str(job["key"]))
		return
	_inflight = job


func _note_failure(key: String) -> void:
	_failed[key] = [Time.get_unix_time_from_system(), int((_failed.get(key, [0.0, 0]) as Array)[1]) + 1]


func _on_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var job := _inflight
	_inflight = {}
	if not job.is_empty():
		var text := body.get_string_from_utf8() if result == HTTPRequest.RESULT_SUCCESS and code == 200 else ""
		var s := SunwardSky.parse(text) if not text.is_empty() else {}
		var now := Time.get_unix_time_from_system()
		if not s.is_empty():
			var f := FileAccess.open(cache_path(str(job["loc"]), str(job["key"])), FileAccess.WRITE)
			if f != null:
				f.store_string(text)
				f.close()
		if str(job["loc"]) == _loc:
			if s.is_empty():
				_note_failure(str(job["key"]))
			else:
				_failed.erase(job["key"])
				_series[job["key"]] = {"s": s, "at": now}
				sunward_ready.emit()
	_pump()
