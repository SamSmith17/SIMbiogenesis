class_name StreamGaugeFetch
extends Node
## Asks NWIS for the nearest stream gauge and its stage over a window (F-048 slice 9). One request at
## a time, Godot's own User-Agent, cached under user://terrain_cache/stream_gauge/ (the gauge list for
## a place for good, a window's readings for good: a past window never changes). Every request asks
## SimkitMode.blocks("stream_gauge") and ImageryService.offline_for_test first; a failure is a plain
## sentence, never an exception.
##
## fetch(lat, lon, start_date, end_date, cb): cb(result) with {ok, error, site, readings}.

const CACHE_DIR := "user://terrain_cache/stream_gauge"
const _IMAGERY := preload("res://core/terrain/imagery_service.gd")

## How many gauges are asked for their floods, and how many floods are enough.
const PEAK_TRIES := 6
const PEAK_ENOUGH := 4

var _http: HTTPRequest = null
var _queue: Array = []
var _busy := false


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.timeout = 25.0
	add_child(_http)
	_http.request_completed.connect(_on_done)


static func cache_path(name: String) -> String:
	return "%s/%s" % [CACHE_DIR, name]


func fetch(lat: float, lon: float, start_date: String, end_date: String, cb: Callable) -> void:
	if SimkitMode.blocks("stream_gauge") or _IMAGERY.offline_for_test:
		cb.call({"ok": false, "error": "No network: the gauge cannot be asked."})
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
	var key := "sites_%.2f_%.2f.rdb" % [lat, lon]
	var cached := _read(key)
	if not cached.is_empty():
		_with_sites(StreamGauge.parse_sites(cached), lat, lon, start_date, end_date, cb)
		return
	_http_get(StreamGauge.site_search_url(lat, lon), func(ok: bool, code: int, body: PackedByteArray) -> void:
		if not ok or code != 200:
			cb.call({"ok": false, "error": "The gauge list could not be reached."})
			return
		var text := body.get_string_from_utf8()
		_write(key, text)
		_with_sites(StreamGauge.parse_sites(text), lat, lon, start_date, end_date, cb))


## The biggest floods the nearest gauge with a good record has seen since its 15-minute record begins:
## cb({ok, error, site, floods: [{date, time, stage_ft}] highest first}). Requests carry only the
## gauge's number. The peaks file is kept 30 days.
func fetch_peaks(lat: float, lon: float, cb: Callable) -> void:
	if SimkitMode.blocks("stream_gauge") or _IMAGERY.offline_for_test:
		cb.call({"ok": false, "error": "No network: the gauge cannot be asked."})
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
	var key := "sites_%.2f_%.2f.rdb" % [lat, lon]
	var cached := _read(key)
	if not cached.is_empty():
		_peaks_for(StreamGauge.nearest(StreamGauge.parse_sites(cached), lat, lon, PEAK_TRIES), cb)
		return
	_http_get(StreamGauge.site_search_url(lat, lon), func(ok: bool, code: int, body: PackedByteArray) -> void:
		if not ok or code != 200:
			cb.call({"ok": false, "error": "The gauge list could not be reached."})
			return
		var text := body.get_string_from_utf8()
		_write(key, text)
		_peaks_for(StreamGauge.nearest(StreamGauge.parse_sites(text), lat, lon, PEAK_TRIES), cb))


## Asks the gauges one after another until one has PEAK_ENOUGH floods on record.
func _peaks_for(gauges: Array, cb: Callable) -> void:
	if gauges.is_empty():
		cb.call({"ok": false, "error": "No stream gauge within %d km of here has a long enough record." % int(StreamGauge.SEARCH_RADIUS_KM)})
		return
	var site: Dictionary = gauges[0]
	var rest := gauges.slice(1)
	var key := "peaks_%s.rdb" % str(site["id"])
	var p := cache_path(key)
	if FileAccess.file_exists(p) and Time.get_unix_time_from_system() - float(FileAccess.get_modified_time(p)) < 30.0 * 86400.0:
		_peaks_done(site, _read(key), rest, cb)
		return
	_http_get(StreamGauge.peaks_url(str(site["id"])), func(ok: bool, code: int, body: PackedByteArray) -> void:
		var text := body.get_string_from_utf8() if ok and code == 200 else ""
		if not text.is_empty():
			_write(key, text)
		_peaks_done(site, text, rest, cb))


func _peaks_done(site: Dictionary, text: String, rest: Array, cb: Callable) -> void:
	var floods := StreamGauge.biggest(StreamGauge.parse_peaks(text), str(site.get("begin", "")))
	if floods.size() >= PEAK_ENOUGH:
		cb.call({"ok": true, "site": site, "floods": floods})
	elif not rest.is_empty():
		_peaks_for(rest, cb)
	else:
		cb.call({"ok": false, "error": "The stream gauges near here have no floods on record, or did not answer."})


## The readings of a gauge already picked (one of fetch_peaks' site) for the days of a flood.
func fetch_window(site: Dictionary, start_date: String, end_date: String, cb: Callable) -> void:
	if SimkitMode.blocks("stream_gauge") or _IMAGERY.offline_for_test:
		cb.call({"ok": false, "error": "No network: the gauge cannot be asked."})
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
	_with_site(site, start_date, end_date, cb)


func _with_sites(sites: Array, lat: float, lon: float, start_date: String, end_date: String, cb: Callable) -> void:
	var site := StreamGauge.pick(sites, lat, lon, start_date, end_date)
	if site.is_empty():
		cb.call({"ok": false, "error": "There is no stream gauge within %d km of here." % int(StreamGauge.SEARCH_RADIUS_KM)})
		return
	_with_site(site, start_date, end_date, cb)


func _with_site(site: Dictionary, start_date: String, end_date: String, cb: Callable) -> void:
	var key := "iv_%s_%s_%s.json" % [str(site["id"]), start_date, end_date]
	var cached := _read(key)
	if not cached.is_empty():
		cb.call({"ok": true, "site": site, "readings": StreamGauge.parse_iv(cached)})
		return
	_http_get(StreamGauge.iv_url(str(site["id"]), start_date, end_date), func(ok: bool, code: int, body: PackedByteArray) -> void:
		if not ok or code != 200:
			cb.call({"ok": false, "error": "The gauge (%s) did not answer." % str(site.get("name", ""))})
			return
		var text := body.get_string_from_utf8()
		var rows := StreamGauge.parse_iv(text)
		if rows.is_empty():
			cb.call({"ok": false, "site": site, "error": "The gauge has no readings for those days."})
			return
		_write(key, text)
		cb.call({"ok": true, "site": site, "readings": rows}))


func _read(name: String) -> String:
	var p := cache_path(name)
	return FileAccess.get_file_as_string(p) if FileAccess.file_exists(p) else ""


func _write(name: String, text: String) -> void:
	var f := FileAccess.open(cache_path(name), FileAccess.WRITE)
	if f != null:
		f.store_string(text)


func _http_get(url: String, cb: Callable) -> void:
	_queue.append({"url": url, "cb": cb})
	_pump()


func _pump() -> void:
	if _busy or _queue.is_empty() or _http == null or not is_inside_tree():
		return
	_busy = true
	var err := _http.request(str((_queue[0] as Dictionary)["url"]))
	if err != OK:
		_busy = false
		var job: Dictionary = _queue.pop_front()
		(job["cb"] as Callable).call(false, 0, PackedByteArray())
		_pump()


func _on_done(result: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
	_busy = false
	if _queue.is_empty():
		return
	var job: Dictionary = _queue.pop_front()
	(job["cb"] as Callable).call(result == HTTPRequest.RESULT_SUCCESS, code, body)
	_pump()
