extends Node

## The site's daily climate record since 1940 (ClimateDaily), downloaded from
## Open-Meteo's archive a DECADE at a time and kept on disk, and single days
## hour by hour for replaying a record.
##
## An autoload ("ClimateArchive"; no class_name, callers find it at
## /root/ClimateArchive). The pure halves are ClimateDaily and ClimateStats.
##
## Why decades: until 2026-12-19 the Climate Record Book asked for all 86
## years in one request. That took 30 to 60 s, timed out at 60 s on a slow
## day, and the retry inside the same minute was refused (HTTP 429: one such
## request is more than a minute's allowance), so the book stayed empty for
## five minutes or for good. A decade is a few seconds and a third of a
## minute's allowance; each one is saved as it lands, newest first, so a
## download cut short carries on where it stopped and the window fills as it
## goes. Past decades never change and are never fetched again.
##
## THE SIM NEVER READS THIS: records, charts and the replay of a day only.
## Requests carry the site's coordinates and dates, as the weather archive's
## do. Gated by SimkitMode.blocks("climate_records").

signal chunk_ready(lat: float, lon: float, done: int, total: int)
signal archive_ready(lat: float, lon: float)
signal archive_failed(lat: float, lon: float, reason: String)
signal day_ready(key: String)
signal day_failed(key: String, reason: String)

const ARCHIVE_URL := "https://archive-api.open-meteo.com/v1/archive"
const CACHE_DIR := "user://weather_cache/climate_daily"
const CACHE_VERSION := "v1"
const SITE_EPS_DEG := 0.05
## Seconds between two decade requests (three a minute stay inside the
## service's per-minute allowance).
const SPACING_S := 20.0
const LIMITED_WAIT_S := 70.0
const RETRY_FIRST_S := 15.0
const RETRY_MAX_S := 300.0
const OPEN_CHUNK_STALE_S := 3.0 * 86400.0
## The archive runs a few days behind: never ask past this many days ago.
const LAG_DAYS := 2
const DAY_HOURLY_VARS := "temperature_2m,precipitation,snowfall,wind_speed_10m,wind_gusts_10m,wind_direction_10m,cloud_cover"

var _http: HTTPRequest = null
var _http_day: HTTPRequest = null
var _lat := NAN
var _lon := NAN
var _cd: ClimateDaily = null
var _todo: Array = []           # chunks still to load (cache first, then network)
var _total := 0
var _done := 0
var _inflight: Dictionary = {}
var _next_ms := 0
var _fails := 0
var _last_reason := ""
var _complete := false
var _stats: Dictionary = {}
var _stats_key := ""
var _days: Dictionary = {}       # key -> hourly dict
var _day_queue: Array = []
var _day_inflight := ""

## Checks: a canned ClimateDaily for a site, served with no network.
var injected: ClimateDaily = null


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
	set_process(false)


func _ensure_http() -> void:
	if _http == null or not is_instance_valid(_http):
		_http = HTTPRequest.new()
		_http.timeout = 90.0
		_http.use_threads = true
		add_child(_http)
		_http.request_completed.connect(_on_chunk_completed)
	if _http_day == null or not is_instance_valid(_http_day):
		_http_day = HTTPRequest.new()
		_http_day.timeout = 45.0
		add_child(_http_day)
		_http_day.request_completed.connect(_on_day_completed)


static func _near(a_lat: float, a_lon: float, b_lat: float, b_lon: float) -> bool:
	if not is_finite(b_lat) or not is_finite(b_lon):
		return false
	return absf(a_lat - b_lat) <= SITE_EPS_DEG and absf(wrapf(a_lon - b_lon, -180.0, 180.0)) <= SITE_EPS_DEG


static func today_for_archive() -> Array:
	var d := Time.get_date_dict_from_unix_time(int(Time.get_unix_time_from_system()) - LAG_DAYS * 86400)
	return [int(d["year"]), int(d["month"]), int(d["day"])]


static func chunk_path(lat: float, lon: float, y0: int) -> String:
	return "%s/cd_%s_%.2f_%.2f_%d.json" % [CACHE_DIR, CACHE_VERSION, lat, lon, y0]


static func chunk_url(lat: float, lon: float, start: String, end: String) -> String:
	var names: Array = []
	for k in ClimateDaily.KEYS:
		names.append(str(ClimateDaily.VARS[k]))
	return "%s?latitude=%.4f&longitude=%.4f&start_date=%s&end_date=%s&daily=%s&wind_speed_unit=ms&timezone=auto" % [
		ARCHIVE_URL, lat, lon, start, end, ",".join(names)]


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Start (or carry on) loading this site's record. Safe to call often.
func request(lat: float, lon: float) -> void:
	if not is_finite(lat) or not is_finite(lon):
		return
	if _near(lat, lon, _lat, _lon) and _cd != null:
		if _complete:
			archive_ready.emit.call_deferred(_lat, _lon)
		elif not _todo.is_empty() or not _inflight.is_empty():
			set_process(true)
		return
	# Another place: drop the old record and its downloads.
	_lat = lat
	_lon = lon
	_cd = ClimateDaily.new()
	_stats = {}
	_stats_key = ""
	_days = {}
	_day_queue = []
	_complete = false
	_fails = 0
	_last_reason = ""
	_next_ms = 0
	if _http != null and is_instance_valid(_http) and not _inflight.is_empty():
		_http.cancel_request()
	_inflight = {}
	if injected != null:
		_cd = injected
		_todo = []
		_total = 1
		_done = 1
		_complete = true
		chunk_ready.emit.call_deferred(_lat, _lon, 1, 1)
		archive_ready.emit.call_deferred(_lat, _lon)
		return
	_todo = ClimateDaily.chunks(today_for_archive())
	_total = _todo.size()
	_done = 0
	set_process(true)


## The record for this place, or null when another place (or nothing) is loaded.
func daily_for(lat: float, lon: float) -> ClimateDaily:
	return _cd if _cd != null and _near(lat, lon, _lat, _lon) else null


func has_data(lat: float, lon: float) -> bool:
	var cd := daily_for(lat, lon)
	return cd != null and cd.size() > 0


func is_complete(lat: float, lon: float) -> bool:
	return _complete and _near(lat, lon, _lat, _lon)


## {done, total, complete, fetching, waiting_s, fails, reason, words}.
func progress() -> Dictionary:
	var wait_s := maxf(float(_next_ms - Time.get_ticks_msec()) / 1000.0, 0.0)
	var words := ""
	if _cd == null:
		words = ""
	elif _complete:
		words = "Climate record loaded"
	elif _fails > 0 and wait_s > 1.0:
		words = "Climate record: %d of %d decades. %s; trying again in %.0f s" % [_done, _total, _last_reason, wait_s]
	else:
		words = "Loading the climate record: %d of %d decades" % [_done, _total]
	return {"done": _done, "total": _total, "complete": _complete, "fetching": not _inflight.is_empty(),
		"waiting_s": wait_s, "fails": _fails, "reason": _last_reason, "words": words}


## ClimateStats.superlatives for this place, worked out once per data change.
func superlatives(lat: float, lon: float, year: int = 0) -> Dictionary:
	var cd := daily_for(lat, lon)
	if cd == null or cd.size() == 0:
		return {"ok": false, "ever": [], "year_list": [], "annual": []}
	var key := "%d|%d" % [cd.rev, year]
	if key != _stats_key:
		_stats_key = key
		_stats = ClimateStats.superlatives(cd, year)
	return _stats


# ---------------------------------------------------------------------------
# Decades
# ---------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if _cd == null or (_todo.is_empty() and _inflight.is_empty() and _day_queue.is_empty() and _day_inflight.is_empty()):
		set_process(false)
		return
	_pump_days()
	if not _inflight.is_empty() or _todo.is_empty():
		return
	# Whatever is on disk first, one file a frame.
	for i in _todo.size():
		var c: Dictionary = _todo[i]
		if bool(c.get("tried_cache", false)):
			continue
		c["tried_cache"] = true
		if _load_chunk_from_disk(c):
			_todo.remove_at(i)
			_chunk_done()
		return
	if Time.get_ticks_msec() < _next_ms:
		return
	_start_chunk(_todo[0])


func _load_chunk_from_disk(c: Dictionary) -> bool:
	var path := chunk_path(_lat, _lon, int(c["y0"]))
	if not FileAccess.file_exists(path):
		return false
	if bool(c["open"]):
		var age := float(Time.get_unix_time_from_system()) - float(FileAccess.get_modified_time(path))
		if age > OPEN_CHUNK_STALE_S:
			# Show the old copy now and fetch a fresh one behind it.
			var old := FileAccess.get_file_as_string(path)
			_cd.merge_json(old)
			return false
	var text := FileAccess.get_file_as_string(path)
	return bool(_cd.merge_json(text).get("ok", false))


func _start_chunk(c: Dictionary) -> void:
	if SimkitMode.blocks("climate_records"):
		_fail("offline", 0)
		return
	_ensure_http()
	var err := _http.request(chunk_url(_lat, _lon, str(c["start"]), str(c["end"])))
	if err != OK:
		_fail("request error %d" % err, 0)
		return
	_inflight = {"chunk": c, "lat": _lat, "lon": _lon}


func _on_chunk_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var job := _inflight
	_inflight = {}
	if job.is_empty() or not _near(float(job["lat"]), float(job["lon"]), _lat, _lon):
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		if code == 429:
			_fail("the weather service is busy", code)
		elif result == HTTPRequest.RESULT_TIMEOUT:
			_fail("the download timed out", code)
		elif result != HTTPRequest.RESULT_SUCCESS:
			_fail("no connection", code)
		else:
			_fail("the weather service answered %d" % code, code)
		return
	var text := body.get_string_from_utf8()
	var c: Dictionary = job["chunk"]
	var res := _cd.merge_json(text)
	if not bool(res.get("ok", false)):
		# No values for a decade is an answer (a place with no reanalysis):
		# do not ask again this session.
		_todo.erase(c)
		_last_reason = "no data for %d" % int(c["y0"])
		_chunk_done()
		return
	var f := FileAccess.open(chunk_path(_lat, _lon, int(c["y0"])), FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
	_todo.erase(c)
	_fails = 0
	_last_reason = ""
	_next_ms = Time.get_ticks_msec() + int(SPACING_S * 1000.0)
	_chunk_done()


func _fail(reason: String, code: int) -> void:
	_fails += 1
	_last_reason = reason
	var wait := LIMITED_WAIT_S if code == 429 else minf(RETRY_FIRST_S * pow(2.0, float(mini(_fails - 1, 6))), RETRY_MAX_S)
	_next_ms = Time.get_ticks_msec() + int(wait * 1000.0)
	archive_failed.emit(_lat, _lon, reason)


func _chunk_done() -> void:
	_done = _total - _todo.size()
	_complete = _todo.is_empty()
	chunk_ready.emit(_lat, _lon, _done, _total)
	if _complete:
		archive_ready.emit(_lat, _lon)


# ---------------------------------------------------------------------------
# One day, hour by hour
# ---------------------------------------------------------------------------

static func day_key(date: Array) -> String:
	return "%04d%02d%02d" % [int(date[0]), int(date[1]), int(date[2])]


func _day_path(key: String) -> String:
	return "%s/cdh_%s_%.2f_%.2f_%s.json" % [CACHE_DIR, CACHE_VERSION, _lat, _lon, key]


## The 24 hours of a recorded day at this site: {temp, precip, snow, wind,
## gust, wdir, cloud} (arrays of 24) or {} until `day_ready(key)`.
func day_hourly(date: Array) -> Dictionary:
	return _days.get(day_key(date), {})


func request_day(date: Array) -> void:
	if date.size() < 3 or _cd == null:
		return
	var key := day_key(date)
	if _days.has(key):
		day_ready.emit.call_deferred(key)
		return
	var path := _day_path(key)
	if FileAccess.file_exists(path):
		var h := parse_day_json(FileAccess.get_file_as_string(path))
		if not h.is_empty():
			_days[key] = h
			day_ready.emit.call_deferred(key)
			return
	if key != _day_inflight and not _day_queue.has(key):
		_day_queue.append(key)
	set_process(true)


func _pump_days() -> void:
	if not _day_inflight.is_empty() or _day_queue.is_empty():
		return
	var key := str(_day_queue.pop_front())
	if SimkitMode.blocks("climate_records"):
		day_failed.emit(key, "offline")
		return
	_ensure_http()
	var ds := "%s-%s-%s" % [key.substr(0, 4), key.substr(4, 2), key.substr(6, 2)]
	var url := "%s?latitude=%.4f&longitude=%.4f&start_date=%s&end_date=%s&hourly=%s&wind_speed_unit=ms&timezone=auto" % [
		ARCHIVE_URL, _lat, _lon, ds, ds, DAY_HOURLY_VARS]
	if _http_day.request(url) != OK:
		day_failed.emit(key, "request error")
		return
	_day_inflight = key


func _on_day_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var key := _day_inflight
	_day_inflight = ""
	if key.is_empty():
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		day_failed.emit(key, "http %d" % code)
		return
	var text := body.get_string_from_utf8()
	var h := parse_day_json(text)
	if h.is_empty():
		day_failed.emit(key, "no hours")
		return
	_days[key] = h
	var f := FileAccess.open(_day_path(key), FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
	day_ready.emit(key)


## Pure: one day's hourly response -> {temp, precip, snow, wind, gust, wdir,
## cloud}, 24 floats each (NAN where missing), or {}.
static func parse_day_json(text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {}
	var hv: Variant = (parsed as Dictionary).get("hourly", null)
	if not (hv is Dictionary):
		return {}
	var hourly: Dictionary = hv
	var names := {"temp": "temperature_2m", "precip": "precipitation", "snow": "snowfall",
		"wind": "wind_speed_10m", "gust": "wind_gusts_10m", "wdir": "wind_direction_10m", "cloud": "cloud_cover"}
	var out := {}
	var any := false
	for k in names:
		var a := PackedFloat32Array()
		a.resize(24)
		a.fill(NAN)
		var src_v: Variant = hourly.get(str(names[k]), null)
		if src_v is Array:
			var src: Array = src_v
			for i in mini(src.size(), 24):
				if src[i] is float or src[i] is int:
					a[i] = float(src[i])
					any = true
		out[k] = a
	return out if any else {}
