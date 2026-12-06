extends Node

## Observed cloud reports for the sky (F-042 slice 5, plans/CLOUD_TYPES_PLAN.md
## Phase 5): METARs from the Iowa Environmental Mesonet's ASOS archive, one
## station month at a time, cached under user://weather_cache/metar/.
##
## An autoload (a global data source, docs/ARCHITECTURE.md). The pure halves
## (MetarParse, MetarStations) have class_names; this script has none, so
## callers find it at /root/MetarService.
##
## Lookups are a pure function of the absolute sim hour once a month is loaded:
## `observation_at` reads the parsed month, never the clock, so the deck scrubs.
## THE SIM NEVER READS THIS. Only the sky driver does.
##
## The request carries the station id and the dates, nothing else: no site
## coordinates, no user detail. One month a request, never a future date; the
## current month is refetched at most once an hour. Gated by
## SimkitMode.blocks("metar").

signal metar_ready(icao: String, year: int, month: int)

const RETRY_AFTER_S := 3600.0
## Parsing is spread over frames: this many microseconds a frame at most.
const PARSE_BUDGET_US := 2000
const LINES_PER_STEP := 120

var _http: HTTPRequest = null
## key "ICAO_YYYY_MM" -> {t: PackedFloat64Array, obs: Array, station: String}
var _months: Dictionary = {}
## Parsing in progress: {key, lines: PackedStringArray, i, t, obs, icao, year, month}.
var _parse_job: Dictionary = {}
var _queue: Array = []              # [{key, icao, iem, year, month}]
var _inflight: Dictionary = {}
var _failed: Dictionary = {}        # key -> unix time of the failure
var _loaded_at: Dictionary = {}     # key -> unix time its data was fetched / written
var _waited := 0
var _last_station: Dictionary = {}
var _last_station_lat := NAN
var _last_station_lon := NAN


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://weather_cache/metar"))
	_ensure_http()


func _ensure_http() -> void:
	if _http != null and is_instance_valid(_http):
		return
	_http = HTTPRequest.new()
	_http.timeout = 30.0
	add_child(_http)
	_http.request_completed.connect(_on_completed)


# --------------------------------------------------------------------------
# Public API
# --------------------------------------------------------------------------

## The station that reports for this site: the NWS zone service's own ICAO where
## it has one and the bundled table knows it, else the nearest table row.
## {icao, iem_id, lat, lon, elev_m, dist_km} or {}.
func station_for(lat: float, lon: float) -> Dictionary:
	# "No station in reach" is an answer too: searched again on every call it
	# cost a scan of the whole table several times a second at a remote site.
	if is_finite(_last_station_lat) and _last_station_lat == lat and _last_station_lon == lon:
		return _last_station
	var rows := MetarStations.table()
	var row := {}
	var nws := get_node_or_null("/root/NwsZoneService")
	if nws != null and nws.has_method("get_station_icao"):
		var icao := str(nws.call("get_station_icao", lat, lon))
		if not icao.is_empty():
			row = MetarStations.by_icao(icao, rows)
			if not row.is_empty():
				row = row.duplicate()
				row["dist_km"] = MetarStations.distance_km(lat, lon, float(row["lat"]), float(row["lon"]))
	if row.is_empty():
		row = MetarStations.nearest(lat, lon, rows)
	_last_station = row
	_last_station_lat = lat
	_last_station_lon = lon
	return row


## Makes sure the month(s) round `utc_unix` for the site's station are loaded or
## on their way. Cheap to call every tick.
func ensure(lat: float, lon: float, utc_unix: float) -> void:
	if SimkitMode.blocks("metar") or not is_finite(utc_unix):
		return
	var st := station_for(lat, lon)
	if st.is_empty() or MetarStations.spatial_weight(float(st["dist_km"])) <= 0.0:
		return
	var now := Time.get_unix_time_from_system()
	if utc_unix > now + 3600.0:
		return   # a forecast day: the inferred deck stands
	for t in [utc_unix, utc_unix - MetarParse.MAX_H * 3600.0, utc_unix + MetarParse.MAX_H * 3600.0]:
		if t > now:
			continue
		var dt := Time.get_datetime_dict_from_unix_time(int(t))
		_want(str(st["icao"]), str(st["iem_id"]), int(dt["year"]), int(dt["month"]))


## The observation for this site at `utc_unix`, or {}: {obs (a MetarParse dict
## blended in time), station, dist_km, w_space, w_time, obs_unix}.
func observation_at(lat: float, lon: float, utc_unix: float) -> Dictionary:
	var st := station_for(lat, lon)
	if st.is_empty():
		return {}
	var ws := MetarStations.spatial_weight(float(st["dist_km"]))
	if ws <= 0.0:
		return {}
	var t0 := _records_around(str(st["icao"]), utc_unix)
	if t0.is_empty():
		return {}
	var o := MetarParse.at_time(t0["t"], t0["obs"], utc_unix)
	if o.is_empty():
		return {}
	return {"obs": o, "station": str(st["icao"]), "dist_km": float(st["dist_km"]),
		"w_space": ws, "w_time": float(o.get("w_time", 1.0)), "obs_unix": float(o.get("obs_unix", utc_unix))}


## Puts a canned month (IEM CSV text) in place of the real one, parsed at once and
## never written to the cache. For harness checks that need a known report.
func inject_month(icao: String, year: int, month: int, csv_text: String) -> void:
	var rec := MetarParse.parse_csv(csv_text)
	var k := _key(icao, year, month)
	_months[k] = {"t": rec["t"], "obs": rec["obs"]}
	_loaded_at[k] = INF
	metar_ready.emit(icao.to_upper(), year, month)


func is_loaded(icao: String, year: int, month: int) -> bool:
	return _months.has(_key(icao, year, month))


func pending() -> int:
	return _queue.size() + (1 if not _inflight.is_empty() else 0) + (1 if not _parse_job.is_empty() else 0)


# --------------------------------------------------------------------------
# Loading
# --------------------------------------------------------------------------

func _key(icao: String, year: int, month: int) -> String:
	return "%s_%04d_%02d" % [icao.to_upper(), year, month]


## The loaded months round a time joined into one sorted run (at most three).
func _records_around(icao: String, t: float) -> Dictionary:
	var seen: Dictionary = {}
	for off in [-MetarParse.MAX_H * 3600.0, 0.0, MetarParse.MAX_H * 3600.0]:
		var dt := Time.get_datetime_dict_from_unix_time(int(t + off))
		var k := _key(icao, int(dt["year"]), int(dt["month"]))
		if _months.has(k):
			seen[k] = true
	if seen.is_empty():
		return {}
	var keys: Array = seen.keys()
	keys.sort()
	var times := PackedFloat64Array()
	var obs: Array = []
	for k2 in keys:
		var m: Dictionary = _months[k2]
		times.append_array(m["t"])
		obs.append_array(m["obs"])
	return {"t": times, "obs": obs}


func _want(icao: String, iem: String, year: int, month: int) -> void:
	var k := _key(icao, year, month)
	if _inflight.get("key", "") == k or _parse_job.get("key", "") == k:
		return
	for q in _queue:
		if (q as Dictionary)["key"] == k:
			return
	var now := Time.get_unix_time_from_system()
	var nd := Time.get_datetime_dict_from_unix_time(int(now))
	if _months.has(k):
		# Loaded: only the current month is ever asked for again (once an hour).
		if not MetarParse.cache_is_stale(year, month, int(nd["year"]), int(nd["month"]),
				float(_loaded_at.get(k, now)), now):
			return
	else:
		var path := MetarParse.cache_path(icao, year, month)
		if FileAccess.file_exists(path):
			var mtime := float(FileAccess.get_modified_time(path))
			var f := FileAccess.open(path, FileAccess.READ)
			if f != null:
				_begin_parse({"key": k, "icao": icao, "year": year, "month": month}, f.get_as_text())
				_loaded_at[k] = mtime
				if not MetarParse.cache_is_stale(year, month, int(nd["year"]), int(nd["month"]), mtime, now):
					return
	if _failed.has(k) and now - float(_failed[k]) < RETRY_AFTER_S:
		return
	_queue.append({"key": k, "icao": icao, "iem": iem, "year": year, "month": month})
	_pump()


func _pump() -> void:
	if not _inflight.is_empty() or _queue.is_empty():
		return
	if SimkitMode.blocks("metar"):
		_queue.clear()
		return
	_ensure_http()
	var job: Dictionary = _queue.pop_front()
	var url := MetarParse.request_url(str(job["iem"]), int(job["year"]), int(job["month"]),
		Time.get_unix_time_from_system())
	var err := _http.request(url, PackedStringArray(["User-Agent: SIMbiogenesis"]))
	if err != OK:
		_failed[job["key"]] = Time.get_unix_time_from_system()
		_pump()
		return
	_inflight = job


func _on_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var job := _inflight
	_inflight = {}
	if not job.is_empty():
		var text := body.get_string_from_utf8()
		if result == HTTPRequest.RESULT_SUCCESS and code == 200 and text.begins_with("station,valid,metar"):
			var path := MetarParse.cache_path(str(job["icao"]), int(job["year"]), int(job["month"]))
			var f := FileAccess.open(path, FileAccess.WRITE)
			if f != null:
				f.store_string(text)
				f.close()
			_loaded_at[job["key"]] = Time.get_unix_time_from_system()
			_begin_parse(job, text)
		else:
			# 429 and its kind: ask again in an hour (a stale file already loaded stands).
			_failed[job["key"]] = Time.get_unix_time_from_system()
	_pump()


func _begin_parse(job: Dictionary, text: String) -> void:
	if not _parse_job.is_empty():
		# One parse at a time: finish the running one at once, cheaply, then start.
		_finish_parse_now()
	_parse_job = {"key": job["key"], "icao": job["icao"], "year": job["year"], "month": job["month"],
		"lines": text.split("\n", false), "i": 0, "t": PackedFloat64Array(), "obs": []}


func _process(_delta: float) -> void:
	if _parse_job.is_empty():
		return
	if not FramePacer.claim("metar_parse", _waited):
		_waited += 1
		return
	_waited = 0
	_step_parse()


func _step_parse() -> void:
	if _parse_job.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var lines: PackedStringArray = _parse_job["lines"]
	var i: int = _parse_job["i"]
	var times: PackedFloat64Array = _parse_job["t"]
	var obs: Array = _parse_job["obs"]
	while i < lines.size() and Time.get_ticks_usec() - t0 < PARSE_BUDGET_US:
		var n := mini(i + LINES_PER_STEP, lines.size())
		while i < n:
			var rec := MetarParse.parse_csv_line(lines[i])
			i += 1
			if not rec.is_empty():
				times.append(float(rec["t"]))
				obs.append(rec["obs"])
	_parse_job["i"] = i
	_parse_job["t"] = times
	if i >= lines.size():
		_done_parse()


func _finish_parse_now() -> void:
	while not _parse_job.is_empty():
		_step_parse()


func _done_parse() -> void:
	var job := _parse_job
	_parse_job = {}
	var rec := MetarParse.sort_records({"t": job["t"], "obs": job["obs"]})
	_months[job["key"]] = {"t": rec["t"], "obs": rec["obs"]}
	metar_ready.emit(str(job["icao"]), int(job["year"]), int(job["month"]))
