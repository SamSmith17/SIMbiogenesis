extends Node

## WeatherService — the weather of the active place, from Open-Meteo.
##
## API: https://open-meteo.com/ — no key required, CC BY 4.0. Four kinds of
## data, all hourly, each stamped with the place it is for:
##
##   the FORECAST window    14 days back, 16 ahead, refetched every few hours
##   this year's ARCHIVE    1 January to today, refetched once a day
##   a full year's ARCHIVE  the sim year, or the latest complete year as a
##                          stand-in for a year that has none (effective_year)
##   GENERATED years        made by the stochastic generator, on request
##
## Which one answers for an instant is decided in ONE place, _read(), in
## absolute time (the year counts, so a date across New Year is right):
##
##   1. an hour still ahead of now: the forecast (over generated weather only
##      for FORECAST_OVERRIDE_DAYS), then generated weather
##   2. an hour gone by: the archive of its own year once it has SETTLED. The
##      archive's newest days are themselves model output, replaced by the
##      reanalysis days later, so until then the live feed's analysis is used
##   3. the forecast window's analysis of the past days, then whatever the
##      archive has
##   4. another year's archive as a stand-in, and it says so ("archive_substitute")
##
## So a predicted hour becomes the analysis of it, and then the reanalysis,
## without anyone asking. A dataset of another place never answers: they are
## dropped when the place changes (_note_site).
##
## Offline behavior: every accessor returns NAN when data is unavailable;
## consumers must keep their synthetic fallbacks.

signal weather_data_ready(latitude: float, longitude: float, year: int)
## The current calendar year's partial archive landed (see ensure_current_year_archive).
signal current_year_archive_ready(latitude: float, longitude: float, year: int)
signal weather_fetch_failed(reason: String)
## Emitted when a fresh forecast window is available for the current location.
signal forecast_data_ready(latitude: float, longitude: float)
signal forecast_fetch_failed(reason: String)
## Emitted when the per-day-of-year temperature record book is ready.
signal records_ready(latitude: float, longitude: float)
## Emitted when a records fetch failed (HTTP, network, or unparseable body).
signal records_failed(latitude: float, longitude: float, http_code: int, reason: String)
signal generation_progress(year: int, month: int, frac: float)
signal generation_complete(years: Array)
signal training_archives_ready(latitude: float, longitude: float)
signal training_fetch_failed(reason: String)
signal training_archives_progress(loaded: int, total: int)
## A sky-sidecar month (F-042) has just been fetched and stored.
signal sky_weather_ready(year: int, month: int)
signal generation_training_started()

const ARCHIVE_URL := "https://archive-api.open-meteo.com/v1/archive"
const FORECAST_URL := "https://api.open-meteo.com/v1/forecast"
const HOURLY_VARS := "shortwave_radiation,diffuse_radiation,wind_speed_10m,windgusts_10m,wind_direction_10m,temperature_2m,relative_humidity_2m,precipitation,cloud_cover,snowfall,snow_depth,dew_point_2m,cloud_cover_low"
## Forecast-only extras (archive API returns null for 80 m / 180 m fields and
## for `visibility`). Visibility is the model's own fog diagnosis — over CONUS
## the forecast feed is HRRR, whose visibility caught the Walton valley fog
## (100–500 m) while its T/RH stayed 3–4 °C off saturation.
## surface_pressure (hPa at the ground) is for the ESP board designer's
## twin (a BME280 reads station pressure). Forecast only, so the archive
## caches keep their version; a forecast cached before it reads NAN until the
## next daily fetch and the twin falls back to the standard atmosphere.
## F-042 (clouds by type) adds mid / high cover, CAPE, lifted index, freezing
## level, the WMO weather code and showers. They are real in the forecast
## model only: the ERA5 archive returns CAPE, lifted index and freezing level
## as null and `showers` as 0.0, and its weather code never carries shower or
## thunder codes (measured 2026-12-04). The archive's own sky variables come
## from the SKY SIDECAR below, so HOURLY_VARS and CACHE_VERSION stay put.
const FORECAST_EXTRA_VARS := "wind_direction_80m,wind_direction_180m,wind_speed_80m,wind_speed_180m,visibility,surface_pressure,cloud_cover_mid,cloud_cover_high,cape,lifted_index,freezing_level_height,weather_code,showers"
const FORECAST_HOURLY_VARS := HOURLY_VARS + "," + FORECAST_EXTRA_VARS
## Daily variables fetched for the 1940-present record book (separate request).
const RECORDS_DAILY_VARS := "temperature_2m_max,temperature_2m_min,precipitation_sum"
## Bump when RECORDS_DAILY_VARS changes so old record caches are retired.
const RECORDS_CACHE_VERSION := "v2"
const CACHE_DIR := "user://weather_cache"
## Reject / delete cache blobs larger than this (guards corrupt or foreign files).
const MAX_CACHE_BYTES := 25 * 1024 * 1024
## Bump this suffix when HOURLY_VARS changes so old cached responses are retired.
## v4 = added snowfall + snow_depth for seasonal snow visuals.
## v5 = added dew_point_2m + cloud_cover_low (microclimate fog diagnosis — ERA5
## reports radiation fog as 100 % LOW cloud at RH 100 %).
const CACHE_VERSION := "v5"
## Bump when forecast cache envelope changes (stored Open-Meteo JSON + metadata).
## v3 = added dew_point_2m, cloud_cover_low, visibility; past_days 5 → 14.
## v4 = added the F-042 sky variables (mid / high cover, CAPE, LI, freezing
## level, weather code, showers).
const FORECAST_CACHE_VERSION := "v4"
## The SKY SIDECAR: the archive variables the cloud deck needs, fetched per
## MONTH on demand into their own cache files (omsky_v1_<lat>_<lon>_<Y>_<MM>),
## so no physics cache is touched. Only these three are real in the archive;
## CAPE / LI / freezing level are null there (see FORECAST_EXTRA_VARS).
const SKY_ARCHIVE_VARS := "cloud_cover_mid,cloud_cover_high,weather_code"
const SKY_CACHE_VERSION := "v1"
## A failed sidecar month is not asked again for this long.
const SKY_RETRY_SEC := 600
## Re-fetch the live forecast when older than this (the short-range models
## update hourly, the global ones every six hours).
const FORECAST_MAX_AGE_SEC := 3 * 3600
## Bump when the generation schema/output changes. v11 = selectable engine
## (parametric vs block-bootstrap resampler) recorded in the cache key + payload.
const GEN_CACHE_VERSION := "v11"
## Synthesis engines (Phase 7). PARAMETRIC = StochasticWeatherGenerator (WGEN-style);
## RESAMPLER = WeatherResampler (k-NN / block bootstrap of real archive days).
enum GenEngine { PARAMETRIC, RESAMPLER }
## Persisted user default engine choice (gitignored user pref).
const ENGINE_CONFIG_PATH := "user://weather_gen_engine.cfg"
## Archive years used to train the stochastic generator baseline.
const TRAINING_YEAR_COUNT := 5
## Forecast window: 14 past days + 16 future days (~30-day sliding window). The
## past days keep the forecast model's analysis (incl. its `visibility`) for
## recent nights — the archive has no visibility at all.
const FORECAST_PAST_DAYS := 14
const FORECAST_FUTURE_DAYS := 16
## Generated weather yields to real forecast for this many hours ahead of now.
const FORECAST_OVERRIDE_DAYS := 10
## The current calendar year's PARTIAL archive (Jan 1 → today) is refetched
## once a day. Without it a 2026 date outside the forecast window silently
## showed 2025's weather, because effective_year() maps the current year to the
## last complete one.
const CURRENT_YEAR_MAX_AGE_SEC := 24 * 3600
## An archive hour counts as settled once the file was fetched this long after
## it. ERA5 runs ~5 days behind; Open-Meteo fills the gap with forecast-model
## hours and returns no nulls, so a file cannot be told by its holes
## (measured 2026-12-07 at Bedford MA: those hours were further from the
## airport's readings than the live feed's).
const ARCHIVE_SETTLE_SEC := 6 * 86400
## An unsettled archive hour still beats a forecast fetched this much earlier.
const ARCHIVE_NEWER_SEC := 12 * 3600
## Waits between automatic tries after a failed fetch: doubling, up to the top.
const RETRY_FIRST_SEC := 15.0
const RETRY_MAX_SEC := 900.0
## "Too many requests" waits at least this long.
const RETRY_LIMITED_SEC := 300.0
## Full years of this place kept in memory beside the loaded one, so a clock
## crossing New Year (or a look back over it) still reads the year before.
const KEEP_YEARS := 2
## Means or sums over the hour BEFORE their timestamp (Open-Meteo's docs): the
## value stamped 13:00 is 12:00-13:00, so at an instant t the reading is taken
## half an hour on. Read as instants they ran half an hour late.
const PRECEDING_HOUR_VARS := {"shortwave_radiation": true, "diffuse_radiation": true,
	"precipitation": true, "snowfall": true, "showers": true, "windgusts_10m": true}
## Compass bearings: interpolated the short way round (350° to 10° is 0°).
const BEARING_VARS := {"wind_direction_10m": true, "wind_direction_80m": true,
	"wind_direction_180m": true}

## Locations within this many degrees of the loaded dataset count as covered
## (~5.5 km N-S). Archive resolution is ~11 km, so this is conservative.
const COVERAGE_EPSILON_DEG := 0.05

## How often to check whether the sim location/year drifted from the loaded
## dataset (location picker writes straight to Main's lat/lon).
const LOCATION_POLL_INTERVAL := 3.0

## Cumulative days before each month, common year. Never index an hourly
## series with this directly: go through day_of_year0 / hour_index, which know
## the series' own layout (an Open-Meteo leap-year archive has 8784 hours, and
## reading it with this table put every date after Feb 29 one day early).
const _DAYS_BEFORE_MONTH: Array[int] = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]
## Hours in a common / leap year — the two lengths a full archive can have.
const HOURS_COMMON_YEAR := 8760
const HOURS_LEAP_YEAR := 8784
## First hour of Feb 29 in a leap-year layout (31 + 28 days).
const FEB29_HOUR := 59 * 24

var _http: HTTPRequest = null
var _fetching: bool = false

## Loaded dataset descriptor + per-variable hour-of-year arrays (8760 floats,
## 8784 for a leap-year archive; missing samples are NAN).
var _data_lat: float = NAN
var _data_lon: float = NAN
var _data_year: int = 0
var _series: Dictionary = {}  # var name -> PackedFloat32Array
## Fixed UTC offset (hours) the archive's timestamps are in. Open-Meteo's
## `timezone=auto` stamps the WHOLE series with the offset in force when it
## was fetched (no DST changes inside it: measured 2026-10-21, Bombay Beach
## 2024 cached at a constant UTC-7). NAN = unknown (treated as the clock's).
var _data_utc_off_h: float = NAN
## Height above sea level the archive's values are for, metres (Open-Meteo's
## `elevation`); NAN = unknown.
var _data_elev_m: float = NAN
## When the loaded year was fetched (unix), 0 = unknown: taken as settled.
var _data_fetched_unix: int = 0
## Other full years of the SAME place: year -> {series, off, fetched, lat, lon}.
var _kept_years: Dictionary = {}
## Moves whenever a dataset is loaded, replaced or dropped. Anything that keeps
## what it worked out from the weather compares this (several loads, cache hits
## above all, emit no signal).
var data_rev := 0

## The place the datasets above and below are for (see _note_site).
var _site_lat: float = NAN
var _site_lon: float = NAN
## channel -> {n: failures in a row, at_ms: next automatic try}.
var _retry: Dictionary = {}
## The world the generated years were made in (WorldPaths id).
var _gen_world: String = ""

## What the last _read() used (get_sample_source / sample_info).
var _src: String = ""
var _src_year: int = 0
var _src_fetched: int = 0
## How much of the last _read() was a storm's own number (0 = none).
var _storm_w: float = 0.0
## _pick_year's answer: the archive of one year.
var _ds_series: Dictionary = {}
var _ds_off: float = NAN
var _ds_fetched: int = 0
var _ds_partial: bool = false

## Partial archive for the CURRENT calendar year (see CURRENT_YEAR_MAX_AGE_SEC).
## Same hour-of-year layout as _series; hours not yet published are NAN.
var _http_cy: HTTPRequest = null
var _fetching_cy: bool = false
var _cy_series: Dictionary = {}
var _cy_year: int = 0
var _cy_lat: float = NAN
var _cy_lon: float = NAN
var _cy_fetched_unix: int = 0
var _cy_utc_off_h: float = NAN

## Forecast window — separate HTTPRequest, separate series.
## --- the sky sidecar (see SKY_ARCHIVE_VARS) ---
## year * 100 + month -> {vars: {name: PackedFloat32Array}, off: utc offset h,
## fetched_unix}. One location at a time (_sky_loc_key, "%.2f_%.2f" like the
## cache file names); a new location drops everything.
var _sky_series: Dictionary = {}
var _sky_loc_key: String = ""
var _sky_tried: Dictionary = {}       # key -> true once the cache file was read
var _sky_fail_unix: Dictionary = {}   # key -> time of the last failed fetch
var _sky_queue: Array = []
var _sky_inflight: Dictionary = {}
var _http_sky: HTTPRequest = null

var _http_forecast: HTTPRequest = null
var _fetching_forecast: bool = false
## Per-variable arrays for the forecast window (length = FORECAST_PAST_DAYS +
## FORECAST_FUTURE_DAYS days × 24 h ≈ 504 entries).
var _forecast_series: Dictionary = {}
## Hour-of-year (0–8783) of the first forecast entry; -1 = no data.
var _forecast_start_hoy: int = -1
## Calendar year the forecast window starts in (for Dec→Jan wrapping).
var _forecast_start_year: int = 0
var _forecast_lat: float = NAN
var _forecast_lon: float = NAN
var _forecast_utc_off_h: float = NAN
## "YYYY-MM-DD" of the day this forecast was fetched; triggers daily refresh.
var _forecast_fetched_date: String = ""
## Unix time of last successful forecast load (network or cache).
var _forecast_fetched_unix: int = 0
## Raw sim year tracked from Main (before effective_year substitution).
var _sim_year: int = 0

## Temperature record book (Phase 4). Keyed "MM-DD" → { high, high_year, low, low_year }.
## Covers 1940–present; refreshed once per calendar year (current year accumulates).
var _http_records: HTTPRequest = null
var _fetching_records: bool = false
var _records: Dictionary = {}
var _records_lat: float = NAN
var _records_lon: float = NAN
var _records_fetch_year: int = 0   # calendar year at last successful fetch
var _records_want_lat: float = NAN
var _records_want_lon: float = NAN
## True after a successful HTTP body that contained no usable daily rows.
var _records_no_data: bool = false
var _records_no_data_lat: float = NAN
var _records_no_data_lon: float = NAN

var _main_node:   Node  = null
var _poll_acc:    float = 0.0
var _climate_svc: Node  = null  # cached ClimateProjectionService reference

## Stochastic generated future years (year int -> var -> PackedFloat32Array 8760).
var _generated: Dictionary = {}
## Future-column yearbook counts derived from hourly generated weather (Phase 8).
var _generated_yearbook: Dictionary = {}
## Untyped so it can hold either StochasticWeatherGenerator or WeatherResampler;
## both expose the same train/begin_year/generate_month/set_* contract.
var _gen_engine = null
var _gen_active: bool = false
var _gen_seed: int = 0
var _gen_scenario: int = 0
## Engine kind of the active generation run + the persisted user default.
var _gen_engine_kind: int = GenEngine.PARAMETRIC
var _default_engine_kind: int = GenEngine.PARAMETRIC
var _gen_lat: float = NAN
var _gen_lon: float = NAN
var _gen_start_year: int = 0
var _gen_num_years: int = 1
var _gen_cur_year: int = 0
var _gen_cur_month: int = 1
var _gen_working: Dictionary = {}
var _gen_years_queue: Array[int] = []
var _gen_years_done: Array[int] = []
## year int → Vector2i(first_month, last_month) generation span.
var _gen_year_plan: Dictionary = {}
var _gen_start_month: int = 1
## Hour-of-year (0–8783) when generated data takes over on the first tranche year.
var _gen_effective_hoy: int = 0

## Multi-year training archives for the stochastic generator.
var _http_training: HTTPRequest = null
var _fetching_training: bool = false
var _training_lat: float = NAN
var _training_lon: float = NAN
var _training_series: Dictionary = {}  # year int -> var -> PackedFloat32Array
var _training_fetch_queue: Array[int] = []
var _training_load_queue: Array[int] = []
var _training_load_active: bool = false
var _pending_generation: Dictionary = {}
var _gen_force_refresh: bool = false
var _gen_total_months: int = 0
var _gen_months_done: int = 0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
	_load_engine_pref()
	_ensure_http()
	set_process(true)
	call_deferred("_bootstrap_weather_from_main")


## One-shot after the Main scene is in-tree (covers default scene coords that
## never went through apply_location, e.g. built-in maps without saved prefs).
func _bootstrap_weather_from_main() -> void:
	_resolve_main()
	if _main_node == null:
		return
	var lat_v: Variant = _main_node.get("latitude")
	var lon_v: Variant = _main_node.get("longitude")
	if lat_v == null or lon_v == null:
		return
	notify_location_changed(float(lat_v), float(lon_v))


## Persisted synthesis-engine default (Phase 7b).
func get_default_engine() -> int:
	return _default_engine_kind


func set_default_engine(kind: int) -> void:
	_default_engine_kind = clampi(kind, 0, GenEngine.size() - 1)
	var cfg := ConfigFile.new()
	cfg.set_value("weather_gen", "engine", _default_engine_kind)
	cfg.save(ENGINE_CONFIG_PATH)


func _load_engine_pref() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(ENGINE_CONFIG_PATH) != OK:
		return
	_default_engine_kind = clampi(int(cfg.get_value("weather_gen", "engine", GenEngine.PARAMETRIC)),
		0, GenEngine.size() - 1)


## Construct a fresh synthesis engine instance for the given kind.
func _make_engine(kind: int):
	if kind == GenEngine.RESAMPLER:
		return WeatherResampler.new()
	return StochasticWeatherGenerator.new()


## Short, stable filename tag distinguishing engine caches.
static func _engine_tag(kind: int) -> String:
	return "r" if kind == GenEngine.RESAMPLER else "p"


## Lazily create the HTTPRequest child so request_weather works even when
## called before _ready (e.g. from a SceneTree --script context).
func _ensure_http() -> void:
	if _http != null and is_instance_valid(_http):
		return
	_http = HTTPRequest.new()
	_http.timeout = 30.0
	add_child(_http)
	_http.request_completed.connect(_on_request_completed)


func _ensure_http_forecast() -> void:
	if _http_forecast != null and is_instance_valid(_http_forecast):
		return
	_http_forecast = HTTPRequest.new()
	_http_forecast.timeout = 30.0
	add_child(_http_forecast)
	_http_forecast.request_completed.connect(_on_forecast_request_completed)


func _ensure_http_records() -> void:
	if _http_records != null and is_instance_valid(_http_records):
		return
	_http_records = HTTPRequest.new()
	_http_records.timeout = 60.0   # large response (~1-2 MB), allow extra time
	add_child(_http_records)
	_http_records.request_completed.connect(_on_records_request_completed)


func _process(delta: float) -> void:
	_poll_acc += delta
	if _poll_acc < LOCATION_POLL_INTERVAL:
		return
	_poll_acc = 0.0
	_resolve_main()
	if _main_node == null:
		return
	var lat: Variant = _main_node.get("latitude")
	var lon: Variant = _main_node.get("longitude")
	var yr: Variant = _main_node.get("year")
	if lat == null or lon == null:
		return
	_refresh_weather_datasets(float(lat), float(lon), int(yr) if yr != null else _current_calendar_year())


## Called from Main.apply_location() so forecast/archive refresh immediately on
## map load or location change instead of waiting for the next poll tick.
func notify_location_changed(lat: float, lon: float) -> void:
	_resolve_main()
	var yr := int(_main_node.get("year")) if _main_node != null and _main_node.get("year") != null \
		else _current_calendar_year()
	_refresh_weather_datasets(lat, lon, yr)


func _refresh_weather_datasets(lat: float, lon: float, raw_year: int) -> void:
	_sim_year = raw_year
	_note_site(lat, lon)

	# Archive fetch (historical, effective_year substitution for current/future).
	var want_year := effective_year(raw_year)
	var here := not _series.is_empty() and _data_year == want_year and _near(lat, lon, _data_lat, _data_lon)
	if not here:
		if _may_try("archive"):
			request_weather(lat, lon, want_year)
	elif year_is_provisional(want_year, _data_fetched_unix) and _may_try("archive") \
			and _now_unix() - _data_fetched_unix > CURRENT_YEAR_MAX_AGE_SEC:
		# Fetched before its last days had settled: ask again, keep using it.
		_fetch_year(lat, lon, want_year)

	# Live forecast and this year's archive: while the clock is near the present.
	if _clock_near_present(raw_year):
		ensure_forecast_fresh(lat, lon)
		ensure_current_year_archive(lat, lon)
	_try_fetch_records()


## True in the current calendar year, and within the forecast window's reach of
## it on either side of New Year.
func _clock_near_present(raw_year: int) -> bool:
	var this_year := _current_calendar_year()
	if raw_year == this_year:
		return true
	if absi(raw_year - this_year) != 1 or _main_node == null or not is_instance_valid(_main_node):
		return false
	var mo_v: Variant = _main_node.get("month")
	var d_v: Variant = _main_node.get("day")
	if mo_v == null or d_v == null:
		return false
	return absf(_abs_local_h(raw_year, int(mo_v), int(d_v), 12.0) - _now_utc_h()) < 40.0 * 24.0


static func _near(lat: float, lon: float, lat2: float, lon2: float) -> bool:
	if not is_finite(lat2) or not is_finite(lon2):
		return false
	return absf(lat - lat2) <= COVERAGE_EPSILON_DEG \
		and absf(wrapf(lon - lon2, -180.0, 180.0)) <= COVERAGE_EPSILON_DEG


## The place the game is at. This service outlives a world, so a change of
## place drops every dataset of the old one and stops its downloads: until
## 2026-12-07 a year generated for a world in Portugal stayed loaded, said the
## next world in Massachusetts was not covered, and the sim there ran on
## made-up weather. Generated years also belong to the world they were made in.
func _note_site(lat: float, lon: float) -> void:
	if (has_generated() or _gen_active or not _pending_generation.is_empty()) \
			and (_gen_world != WorldPaths.active_world_id() \
				or (is_finite(_gen_lat) and not _near(lat, lon, _gen_lat, _gen_lon) and not _gen_active)):
		_drop_generated()
	if _near(lat, lon, _site_lat, _site_lon):
		return
	var first := not is_finite(_site_lat)
	_site_lat = lat
	_site_lon = lon
	data_rev += 1
	_retry.clear()
	if not _near(lat, lon, _data_lat, _data_lon):
		_series = {}
		_data_year = 0
		_data_lat = NAN
		_data_lon = NAN
		_data_utc_off_h = NAN
		_data_elev_m = NAN
		_data_fetched_unix = 0
		_kept_years.clear()
	if not _near(lat, lon, _cy_lat, _cy_lon):
		_cy_series = {}
		_cy_year = 0
		_cy_lat = NAN
		_cy_lon = NAN
		_cy_fetched_unix = 0
	if not _near(lat, lon, _forecast_lat, _forecast_lon):
		_forecast_series = {}
		_forecast_start_hoy = -1
		_forecast_lat = NAN
		_forecast_lon = NAN
		_forecast_fetched_unix = 0
		_forecast_fetched_date = ""
	if not _near(lat, lon, _records_lat, _records_lon):
		_records = {}
		_records_lat = NAN
		_records_lon = NAN
		_records_want_lat = NAN
		_records_want_lon = NAN
		_records_no_data = false
		_records_no_data_lat = NAN
		_records_no_data_lon = NAN
	if first:
		return
	if not _near(lat, lon, _gen_lat, _gen_lon):
		_drop_generated()
	_fetching = _keep_request(_http, _fetching, "pending", lat, lon)
	_fetching_forecast = _keep_request(_http_forecast, _fetching_forecast, "pending_forecast", lat, lon)
	_fetching_cy = _keep_request(_http_cy, _fetching_cy, "pending_cy", lat, lon)
	_fetching_records = _keep_request(_http_records, _fetching_records, "pending_records", lat, lon)


## A request already out is kept only if it is for this place.
func _keep_request(http: HTTPRequest, busy: bool, meta: String, lat: float, lon: float) -> bool:
	if not busy:
		return false
	var p: Dictionary = get_meta(meta, {})
	if _near(lat, lon, float(p.get("lat", NAN)), float(p.get("lon", NAN))):
		return true
	if http != null and is_instance_valid(http):
		http.cancel_request()
	return false


## True when a reply for (lat, lon) is for the place the game is at now. With
## no world (selftests, tools) any place is.
func _is_for_site(lat: float, lon: float) -> bool:
	_sync_site()
	return not is_finite(_site_lat) or _near(lat, lon, _site_lat, _site_lon)


## _note_site from Main's own coordinates (they can be set without a notice).
func _sync_site() -> void:
	if not is_inside_tree():
		return
	_resolve_main()
	if _main_node == null:
		return
	var lat: Variant = _main_node.get("latitude")
	var lon: Variant = _main_node.get("longitude")
	if lat != null and lon != null:
		_note_site(float(lat), float(lon))


## --- retries: an automatic fetch that failed waits, doubling each time ---

func _may_try(channel: String) -> bool:
	return Time.get_ticks_msec() >= int((_retry.get(channel, {}) as Dictionary).get("at_ms", 0))


func _note_failed(channel: String, http_code: int = 0) -> void:
	var n := int((_retry.get(channel, {}) as Dictionary).get("n", 0)) + 1
	_retry[channel] = {"n": n, "at_ms": Time.get_ticks_msec() + int(retry_wait_s(n, http_code) * 1000.0)}


func _note_worked(channel: String) -> void:
	_retry.erase(channel)


## Seconds to wait after the n-th failure in a row. Pure.
static func retry_wait_s(n: int, http_code: int) -> float:
	var w := minf(RETRY_FIRST_SEC * pow(2.0, float(clampi(n - 1, 0, 10))), RETRY_MAX_SEC)
	return maxf(w, RETRY_LIMITED_SEC) if http_code == 429 else w


## Load cached forecast if needed and request a network refresh when stale.
func ensure_forecast_fresh(lat: float, lon: float, force: bool = false) -> void:
	if not has_forecast() or _forecast_location_mismatch(lat, lon):
		_try_load_forecast_cache(lat, lon)
	if force or _forecast_is_stale(lat, lon):
		if not _fetching_forecast and (force or _may_try("forecast")):
			request_forecast(lat, lon)


func _forecast_location_mismatch(lat: float, lon: float) -> bool:
	return not _near(lat, lon, _forecast_lat, _forecast_lon)


func _forecast_is_stale(lat: float, lon: float) -> bool:
	if not has_forecast():
		return true
	if _forecast_location_mismatch(lat, lon):
		return true
	if _forecast_fetched_unix <= 0:
		return true
	return _now_unix() - _forecast_fetched_unix > FORECAST_MAX_AGE_SEC


static func _forecast_cache_path(lat: float, lon: float) -> String:
	return "%s/forecast_%s_%.4f_%.4f.json" % [CACHE_DIR, FORECAST_CACHE_VERSION, lat, lon]


func _try_load_forecast_cache(lat: float, lon: float) -> bool:
	var text := _read_cache_text(_forecast_cache_path(lat, lon))
	if text.is_empty():
		return false
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return false
	var d := parsed as Dictionary
	if str(d.get("cache_version", "")) != FORECAST_CACHE_VERSION:
		return false
	if absf(float(d.get("lat", 999.0)) - lat) > COVERAGE_EPSILON_DEG \
			or absf(float(d.get("lon", 999.0)) - lon) > COVERAGE_EPSILON_DEG:
		return false
	var body_v: Variant = d.get("response_text", "")
	if str(body_v).is_empty():
		return false
	var fetched_date := str(d.get("fetched_date", ""))
	var fetched_unix := int(d.get("fetched_unix", 0))
	return parse_forecast_json(str(body_v), lat, lon, fetched_date, fetched_unix)


func _write_forecast_cache(response_text: String, lat: float, lon: float) -> void:
	var payload := {
		"cache_version": FORECAST_CACHE_VERSION,
		"fetched_date": _forecast_fetched_date,
		"fetched_unix": _forecast_fetched_unix,
		"lat": lat,
		"lon": lon,
		"response_text": response_text,
	}
	var f := FileAccess.open(_forecast_cache_path(lat, lon), FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(payload))
	f.close()


func _resolve_main() -> void:
	if _main_node != null and is_instance_valid(_main_node):
		return
	_main_node = null
	var root := get_tree().root
	for child in root.get_children():
		if "day_time" in child and "sun" in child:
			_main_node = child
			return
	var scene := get_tree().current_scene
	if scene and "day_time" in scene:
		_main_node = scene


static func _current_calendar_year() -> int:
	_read_system_date()
	return _sys_year


## The computer's date and hour, read from the OS at most every
## SYS_DATE_TTL_MS. sample() asked for them up to five times a call (a
## Dictionary each), and the water network's rain history makes ~330 samples
## in one go. They only decide which dataset a date reads from (the forecast
## window, the current year's archive), which follows the wall clock anyway.
const SYS_DATE_TTL_MS := 200
static var _sys_ms := -1
static var _sys_year := 0
static var _sys_month := 1
static var _sys_day := 1
static var _sys_hour := 0


## The wall clock, for checks and selftests: >= 0 stands in for the real time.
static var now_unix_override := -1.0


static func _now_unix() -> int:
	return int(now_unix_override) if now_unix_override >= 0.0 else int(Time.get_unix_time_from_system())


## Now in hours since 1970 UTC (the axis of _abs_local_h).
static func _now_utc_h() -> float:
	_read_system_date()
	return _sys_utc_h


static var _sys_utc_h := 0.0
## The computer's own offset from UTC, in hours: only for a run with no clock.
static var _sys_bias_h := 0.0


static func _read_system_date() -> void:
	var ms := Time.get_ticks_msec()
	if _sys_ms >= 0 and ms - _sys_ms < SYS_DATE_TTL_MS and now_unix_override < 0.0:
		return
	var d: Dictionary
	if now_unix_override >= 0.0:
		d = Time.get_datetime_dict_from_unix_time(int(now_unix_override))
		_sys_utc_h = now_unix_override / 3600.0
		_sys_bias_h = 0.0
		_sys_ms = -1
	else:
		d = Time.get_datetime_dict_from_system()
		_sys_utc_h = Time.get_unix_time_from_system() / 3600.0
		_sys_bias_h = float(int(Time.get_time_zone_from_system().get("bias", 0))) / 60.0
		_sys_ms = ms
	_sys_year = int(d["year"])
	_sys_month = int(d["month"])
	_sys_day = int(d["day"])
	_sys_hour = int(d["hour"])


static func _today_date_str() -> String:
	_read_system_date()
	return "%d-%02d-%02d" % [_sys_year, _sys_month, _sys_day]


## Today in UTC: the archive refuses an end_date past it, and a computer east of
## Greenwich is a day ahead for part of every day.
static func _today_utc_str() -> String:
	var d := Time.get_datetime_dict_from_unix_time(_now_unix())
	return "%d-%02d-%02d" % [int(d["year"]), int(d["month"]), int(d["day"])]


## The calendar year actually fetched for a requested sim year: any year
## without complete coverage maps to the latest complete year.
static func effective_year(sim_year: int) -> int:
	var latest_complete: int = _current_calendar_year() - 1
	if sim_year >= 1940 and sim_year <= latest_complete:
		return sim_year
	return latest_complete


## A year file fetched before its last days had settled (it is refetched once a
## day until then). 0 = fetch time unknown: not provisional.
static func year_is_provisional(year: int, fetched_unix: int) -> bool:
	if fetched_unix <= 0:
		return false
	return fetched_unix < int(_year_start_h(year + 1) * 3600.0) + ARCHIVE_SETTLE_SEC + 86400


## ---------------------------------------------------------------------------
## Fetch + cache
## ---------------------------------------------------------------------------

func _read_cache_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var nbytes := f.get_length()
	if nbytes <= 0 or nbytes > MAX_CACHE_BYTES:
		f.close()
		_delete_cache_file(path)
		return ""
	var text := f.get_as_text()
	f.close()
	return text


func _delete_cache_file(path: String) -> void:
	var global_path := ProjectSettings.globalize_path(path)
	if global_path.is_empty():
		return
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(global_path)


func request_weather(lat: float, lon: float, year: int) -> void:
	_sync_site()
	if _fetching:
		var p: Dictionary = get_meta("pending", {})
		if int(p.get("year", 0)) == year and _near(lat, lon, float(p.get("lat", NAN)), float(p.get("lon", NAN))):
			return
		_http.cancel_request()
		_fetching = false
	# In memory already? (Emits are deferred so the timing matches the network
	# path: a consumer that connects right after request_weather() never misses
	# a notification.)
	if not _series.is_empty() and _data_year == year and _near(lat, lon, _data_lat, _data_lon) \
			and _is_for_site(lat, lon):
		weather_data_ready.emit.call_deferred(lat, lon, year)
		return
	if _use_kept_year(lat, lon, year):
		weather_data_ready.emit.call_deferred(lat, lon, year)
		return
	# Cache hit?
	var cache_path := _cache_path(lat, lon, year)
	var text := _read_cache_text(cache_path)
	if not text.is_empty():
		if parse_archive_json(text, lat, lon, year, fetch_time_of(text, cache_path)):
			weather_data_ready.emit.call_deferred(lat, lon, year)
			return
		# Corrupt cache — refetch below.
		_delete_cache_file(cache_path)
	_fetch_year(lat, lon, year)


func _fetch_year(lat: float, lon: float, year: int) -> void:
	if _fetching:
		return
	_ensure_http()
	var url := "%s?latitude=%.4f&longitude=%.4f&start_date=%d-01-01&end_date=%d-12-31&hourly=%s&timezone=auto" \
		% [ARCHIVE_URL, lat, lon, year, year, HOURLY_VARS]
	var err := ERR_UNAVAILABLE if SimkitMode.blocks("weather") else _http.request(url)
	if err != OK:
		_note_failed("archive")
		# Deferred so callers that connect right after request_weather()
		# still receive the failure.
		weather_fetch_failed.emit.call_deferred("HTTPRequest error %d" % err)
		return
	_fetching = true
	# Stash what we asked for; applied on completion.
	set_meta("pending", {"lat": lat, "lon": lon, "year": year})


func _on_request_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	_fetching = false
	var pending: Dictionary = get_meta("pending", {})
	var lat := float(pending.get("lat", 0.0))
	var lon := float(pending.get("lon", 0.0))
	var year := int(pending.get("year", 0))
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		_note_failed("archive", response_code)
		weather_fetch_failed.emit("fetch failed (result %d, HTTP %d)" % [result, response_code])
		return
	var now := _now_unix()
	var text := stamp_fetch_time(body.get_string_from_utf8(), now)
	# A reply for a place the game has left is kept on disk, never shown.
	var here := _is_for_site(lat, lon)
	if (here and not parse_archive_json(text, lat, lon, year, now)) \
			or (not here and parse_archive_json_to_series(text).is_empty()):
		_note_failed("archive")
		weather_fetch_failed.emit("unparseable archive response")
		return
	_note_worked("archive")
	# Persist raw response for next time.
	var f := FileAccess.open(_cache_path(lat, lon, year), FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
	_try_fetch_records()
	if here:
		weather_data_ready.emit(lat, lon, year)


const FETCH_KEY := "\"_fetched_unix\":"


## The response with its fetch time written in as the first key (the file is
## the API's own JSON; every reader takes only the keys it knows). Pure.
static func stamp_fetch_time(text: String, unix: int) -> String:
	if not text.begins_with("{") or text.substr(0, 40).contains(FETCH_KEY):
		return text
	return "{%s%d,%s" % [FETCH_KEY, unix, text.substr(1)]


## When a cached year was fetched: its own stamp, else the file's date.
static func fetch_time_of(text: String, path: String) -> int:
	var head := text.substr(0, 60)
	var at := head.find(FETCH_KEY)
	if at >= 0:
		return int(head.substr(at + FETCH_KEY.length()).get_slice(",", 0))
	return int(FileAccess.get_modified_time(path)) if not path.is_empty() else 0


static func _cache_path(lat: float, lon: float, year: int) -> String:
	return "%s/om_%s_%.2f_%.2f_%d.json" % [CACHE_DIR, CACHE_VERSION, lat, lon, year]


## ---------------------------------------------------------------------------
## Forecast fetch
## ---------------------------------------------------------------------------

func request_forecast(lat: float, lon: float) -> void:
	if _fetching_forecast:
		return
	_ensure_http_forecast()
	var url := "%s?latitude=%.4f&longitude=%.4f&hourly=%s&forecast_days=%d&past_days=%d&timezone=auto" \
		% [FORECAST_URL, lat, lon, FORECAST_HOURLY_VARS, FORECAST_FUTURE_DAYS, FORECAST_PAST_DAYS]
	var err := ERR_UNAVAILABLE if SimkitMode.blocks("forecast") else _http_forecast.request(url)
	if err != OK:
		_note_failed("forecast")
		forecast_fetch_failed.emit.call_deferred("HTTPRequest error %d" % err)
		return
	_fetching_forecast = true
	set_meta("pending_forecast", {"lat": lat, "lon": lon})


func _on_forecast_request_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	_fetching_forecast = false
	var pending: Dictionary = get_meta("pending_forecast", {})
	var lat := float(pending.get("lat", 0.0))
	var lon := float(pending.get("lon", 0.0))
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		_note_failed("forecast", response_code)
		forecast_fetch_failed.emit("fetch failed (result %d, HTTP %d)" % [result, response_code])
		return
	if not _is_for_site(lat, lon):
		return
	var text := body.get_string_from_utf8()
	if not parse_forecast_json(text, lat, lon):
		_note_failed("forecast")
		forecast_fetch_failed.emit("unparseable forecast response")
		return
	_note_worked("forecast")
	_write_forecast_cache(text, lat, lon)
	forecast_data_ready.emit(lat, lon)
	_try_fetch_records()


## Parse an Open-Meteo forecast response (hourly, timezone=auto) into the
## sliding forecast window. Public so smoke tests can feed canned JSON.
## Stores hour-of-year of the first entry as _forecast_start_hoy so sample()
## can compute array offsets by pure calendar arithmetic (no UTC conversion).
func parse_forecast_json(text: String, lat: float, lon: float,
		fetched_date: String = "", fetched_unix: int = -1) -> bool:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return false
	var hourly: Dictionary = (parsed as Dictionary).get("hourly", {}) as Dictionary
	if hourly.is_empty():
		return false
	var times: Array = hourly.get("time", []) as Array
	if times.is_empty():
		return false
	# Parse first timestamp "YYYY-MM-DDTHH:MM" to get start position.
	var first_ts := str(times[0])
	var t_parts := first_ts.split("T")
	if t_parts.size() < 2:
		return false
	var d_parts := t_parts[0].split("-")
	var h_parts := t_parts[1].split(":")
	if d_parts.size() < 3 or h_parts.is_empty():
		return false
	var start_year := int(d_parts[0])
	var start_month := clampi(int(d_parts[1]), 1, 12)
	var start_day := clampi(int(d_parts[2]), 1, 31)
	var start_hour := clampi(int(h_parts[0]), 0, 23)
	var start_doy := day_of_year0(start_month, start_day, is_leap_year(start_year))
	var start_hoy := start_doy * 24 + start_hour
	# Parse per-variable arrays.
	var new_series: Dictionary = {}
	for var_name in FORECAST_HOURLY_VARS.split(","):
		var raw: Array = hourly.get(var_name, []) as Array
		if raw.is_empty():
			continue
		var arr := PackedFloat32Array()
		arr.resize(raw.size())
		for i in raw.size():
			var v: Variant = raw[i]
			arr[i] = float(v) if (v is float or v is int) else NAN
		new_series[var_name] = arr
	if new_series.is_empty():
		return false
	_forecast_series = new_series
	data_rev += 1
	_forecast_utc_off_h = float(int((parsed as Dictionary).get("utc_offset_seconds", 0))) / 3600.0 \
		if (parsed as Dictionary).has("utc_offset_seconds") else NAN
	_forecast_start_hoy = start_hoy
	_forecast_start_year = start_year
	_forecast_lat = lat
	_forecast_lon = lon
	_forecast_fetched_date = fetched_date if not fetched_date.is_empty() else _today_date_str()
	_forecast_fetched_unix = fetched_unix if fetched_unix > 0 \
		else _now_unix()
	return true


## Array index into _forecast_series for the given calendar position, or -1 if
## outside the loaded window. With no year the window's own years are tried.
## Uses calendar arithmetic — no UTC conversion.
func _forecast_hour_idx(month: int, day: int, hour: float, year: int = 0) -> int:
	if not has_forecast():
		return -1
	var farr: PackedFloat32Array = _forecast_series.get("cloud_cover", PackedFloat32Array())
	if farr.is_empty():
		return -1
	var start := _forecast_start_h()
	for y in ([year] if year > 0 else [_forecast_start_year, _forecast_start_year + 1]):
		var i := int(floorf(_abs_local_h(int(y), month, day, hour) - start))
		if i >= 0 and i < farr.size():
			return i
	return -1


## The window's first hour on _abs_local_h's axis (in the file's own offset).
func _forecast_start_h() -> float:
	return _year_start_h(_forecast_start_year) + float(_forecast_start_hoy)


## True when a forecast window has been loaded for the current location.
func has_forecast() -> bool:
	return not _forecast_series.is_empty() and _forecast_start_hoy >= 0


## True when the given calendar date falls inside the loaded forecast window.
func is_forecast_date(month: int, day: int, year: int = 0) -> bool:
	return _forecast_hour_idx(month, day, 12.0, _year_or_sim(year)) >= 0


## When the loaded forecast was fetched (unix), 0 with none.
func forecast_fetched_unix() -> int:
	return _forecast_fetched_unix if has_forecast() else 0


## Hour of year in the COMMON layout: it is compared with _gen_effective_hoy,
## an index into the generated (always 8760-hour) years.
func _calendar_hoy(month: int, day: int, hour: float) -> int:
	return day_of_year0(month, day, false) * 24 + clampi(int(hour), 0, 23)


func _current_calendar_hoy() -> int:
	_read_system_date()
	return _calendar_hoy(_sys_month, _sys_day, float(_sys_hour))


func _recompute_gen_effective_hoy() -> void:
	var now := _current_calendar_hoy()
	if has_forecast():
		_gen_effective_hoy = now + FORECAST_OVERRIDE_DAYS * 24
	else:
		_gen_effective_hoy = now
	var month_start_hoy := _DAYS_BEFORE_MONTH[_gen_start_month - 1] * 24
	_gen_effective_hoy = maxi(_gen_effective_hoy, month_start_hoy)


## The generated years hold this instant (whether it is USED is _read's call).
func _generated_covers_date(month: int, day: int, hour: float, year: int = 0) -> bool:
	var yr := _year_or_sim(year)
	if not _generated.has(yr):
		return false
	var plan: Vector2i = _gen_year_plan.get(yr, Vector2i(1, 12))
	if month < plan.x or month > plan.y:
		return false
	if yr > _gen_start_year:
		return true
	return _calendar_hoy(month, day, hour) >= _gen_effective_hoy


## Where the weather at a calendar position comes from: "forecast", "generated",
## "archive_current" (this year's archive), "archive" (the year's own),
## "archive_substitute" (another year standing in), "none", or "ha" when
## ha_active says a Home Assistant entity is driving the value.
func get_sample_source(month: int, day: int, hour: float, ha_active: bool = false, year: int = 0) -> String:
	return str(sample_info(month, day, hour, ha_active, year)["source"])


## The same with its particulars: {source, data_year (the year the numbers are
## of), fetched_unix (0 = unknown), ahead_h (hours from now, < 0 gone by)}.
func sample_info(month: int, day: int, hour: float, ha_active: bool = false, year: int = 0) -> Dictionary:
	var y := _year_or_sim(year)
	var ahead := _hours_ahead(_abs_local_h(y, month, day, hour), _clock_offset_h(month, day, hour, y))
	if ha_active:
		return {"source": "ha", "data_year": y, "fetched_unix": 0, "ahead_h": ahead}
	var t := _read("temperature_2m", month, day, hour, y)
	if not is_finite(t):
		return {"source": "none", "data_year": 0, "fetched_unix": 0, "ahead_h": ahead}
	return {"source": _src, "data_year": _src_year, "fetched_unix": _src_fetched, "ahead_h": ahead}


## Parse archive JSON into a series dict without mutating the active dataset.
static func parse_archive_json_to_series(text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {}
	var hourly: Dictionary = (parsed as Dictionary).get("hourly", {}) as Dictionary
	if hourly.is_empty():
		return {}
	var new_series: Dictionary = {}
	for var_name in HOURLY_VARS.split(","):
		var raw: Array = hourly.get(var_name, []) as Array
		if raw.is_empty():
			continue
		var arr := PackedFloat32Array()
		arr.resize(raw.size())
		for i in raw.size():
			var v: Variant = raw[i]
			arr[i] = float(v) if (v is float or v is int) else NAN
		new_series[var_name] = arr
	if new_series.is_empty():
		return {}
	return new_series


## `fetched_unix`: when the file was fetched, 0 = unknown (taken as settled).
func parse_archive_json(text: String, lat: float, lon: float, year: int, fetched_unix: int = 0) -> bool:
	var new_series := parse_archive_json_to_series(text)
	if new_series.is_empty():
		return false
	_keep_loaded_year(lat, lon, year)
	_series = new_series
	data_rev += 1
	_data_utc_off_h = utc_offset_hours_of(text)
	_data_elev_m = elevation_m_of(text)
	_data_lat = lat
	_data_lon = lon
	_data_year = year
	_data_fetched_unix = fetched_unix
	return true


## The year about to be replaced stays in memory if it is of the same place.
func _keep_loaded_year(lat: float, lon: float, new_year: int) -> void:
	if not _near(lat, lon, _data_lat, _data_lon):
		_kept_years.clear()
	elif not _series.is_empty() and _data_year > 0 and _data_year != new_year:
		_kept_years[_data_year] = {"series": _series, "off": _data_utc_off_h, "elev": _data_elev_m,
			"fetched": _data_fetched_unix, "lat": _data_lat, "lon": _data_lon}
	_kept_years.erase(new_year)
	while _kept_years.size() > KEEP_YEARS:
		_kept_years.erase(_kept_years.keys()[0])


func _use_kept_year(lat: float, lon: float, year: int) -> bool:
	if not _kept_years.has(year):
		return false
	var k: Dictionary = _kept_years[year]
	if not _near(lat, lon, float(k["lat"]), float(k["lon"])):
		return false
	_keep_loaded_year(lat, lon, year)
	_series = k["series"]
	_data_utc_off_h = float(k["off"])
	_data_elev_m = float(k.get("elev", NAN))
	_data_fetched_unix = int(k["fetched"])
	_data_lat = float(k["lat"])
	_data_lon = float(k["lon"])
	_data_year = year
	return true


## ---------------------------------------------------------------------------
## Accessors — all return NAN when unavailable
## ---------------------------------------------------------------------------
##
## Every accessor takes the instant's YEAR last; 0 = the clock's own. Pass it
## whenever the date was worked out from absolute hours (a look back, a render,
## a timeline lane), or a date across New Year reads the wrong year.

## Height above sea level the loaded archive's values are for, metres; NAN when not known.
func cell_elevation_m() -> float:
	return _data_elev_m


## Any real weather at all (a year's archive, this year's, or the forecast).
func has_data() -> bool:
	return not _series.is_empty() or not _cy_series.is_empty() or has_forecast()


## Some weather for this place. A date may still have none (NAN).
func covers(lat: float, lon: float) -> bool:
	if not _series.is_empty() and _near(lat, lon, _data_lat, _data_lon):
		return true
	if has_forecast() and _near(lat, lon, _forecast_lat, _forecast_lon):
		return true
	if not _cy_series.is_empty() and _near(lat, lon, _cy_lat, _cy_lon):
		return true
	return has_generated() and _near(lat, lon, _gen_lat, _gen_lon) and is_generated_year(_year_or_sim(0))


## A whole year for this place, for anything that sums or averages one.
func has_full_year(lat: float, lon: float) -> bool:
	if not _series.is_empty() and _near(lat, lon, _data_lat, _data_lon):
		return true
	return has_generated() and _near(lat, lon, _gen_lat, _gen_lon) and is_generated_year(_year_or_sim(0))


## Which year that is: the clock's own when it is a generated one, else the
## archive year in memory. 0 = none. Pass it to the accessors, or every date is
## read for the CLOCK's year, half of which may not have happened.
func full_year_of(lat: float, lon: float) -> int:
	if not has_full_year(lat, lon):
		return 0
	var y := _year_or_sim(0)
	if is_generated_year(y) and _near(lat, lon, _gen_lat, _gen_lon):
		return y
	return _data_year


## Interpolated sample of an hourly variable at a calendar position, from the
## dataset _read picks (see the top of this file). NAN when there is none.
func sample(var_name: String, month: int, day: int, hour: float, year: int = 0) -> float:
	return _read(var_name, month, day, hour, year)


## The archive year in memory, hour by hour, for WorstWeek (the Site Report's
## "Worst weeks" card): {year, shortwave_radiation, wind_speed_10m,
## temperature_2m, cloud_cover}. The arrays are copies. Empty when no archive
## year is loaded, or it lacks one of the four. Read only: starts no fetch.
func loaded_year_series() -> Dictionary:
	if not has_data() or _series.is_empty():
		return {}
	var out := {"year": _data_year}
	for k in ["shortwave_radiation", "wind_speed_10m", "temperature_2m", "cloud_cover"]:
		var arr: PackedFloat32Array = _series.get(k, PackedFloat32Array())
		if arr.is_empty():
			return {}
		out[k] = arr.duplicate()
	return out


## The year an accessor means by 0: the clock's, live. _sim_year is only polled
## every few seconds, which put the first moments of a new year in the old one.
func _year_or_sim(year: int) -> int:
	if year > 0:
		return year
	if _main_node != null and is_instance_valid(_main_node):
		var y: Variant = _main_node.get("year")
		if y != null and int(y) > 0:
			return int(y)
	return _sim_year if _sim_year > 0 else _current_calendar_year()


## Hours from 1970-01-01 to 1 January of `year` (Gregorian). Pure.
static func _year_start_h(year: int) -> float:
	var y := year - 1
	return float((365 * (year - 1970) + floori(y / 4.0) - floori(y / 100.0) + floori(y / 400.0) - 477) * 24)


## A calendar instant in hours since 1970, in whatever offset it was given in.
static func _abs_local_h(year: int, month: int, day: int, hour: float) -> float:
	return _year_start_h(year) + float(day_of_year0(month, day, is_leap_year(year))) * 24.0 \
		+ clampf(hour, 0.0, 23.999999)


## The inverse: {year, month, day, hour}. Pure.
static func _date_of_local_h(t: float) -> Dictionary:
	var y := 1970 + floori(t / 8765.82)
	while _year_start_h(y) > t:
		y -= 1
	while _year_start_h(y + 1) <= t:
		y += 1
	var h := t - _year_start_h(y)
	var doy := floori(h / 24.0)
	var md := month_day_from_doy0(doy, is_leap_year(y))
	return {"year": y, "month": md.x, "day": md.y, "hour": h - float(doy) * 24.0}


## Hours from the real present to a clock-local instant (< 0 = gone by).
static func _hours_ahead(t_local: float, clock_off_h: float) -> float:
	var off := clock_off_h
	var now := _now_utc_h()
	if not is_finite(off):
		off = _sys_bias_h
	return t_local - off - now


## One variable at an instant: the data, with the site's storms over it
## (StormOverlay, F-048). With no storm set this IS _read_data.
func _read(var_name: String, month: int, day: int, hour: float, year: int = 0, nearest: bool = false) -> float:
	var v := _read_data(var_name, month, day, hour, year, nearest)
	_storm_w = 0.0
	if StormOverlay.idle:
		return v
	var y := _year_or_sim(year)
	var h := _abs_local_h(y, month, day, hour) + StormOverlay.ABS_H_1970
	var w := StormOverlay.weight_of(var_name, h)
	if w <= 0.0:
		return v
	# What the data says stays what it is called: the storm is laid over it.
	var src := _src
	var src_year := _src_year
	var fetched := _src_fetched
	v = StormOverlay.apply(var_name, v, h, func(n: String) -> float:
		return _read_data(n, month, day, hour, y))
	_src = src
	_src_year = src_year
	_src_fetched = fetched
	_storm_w = w
	return v


## The ONE choice of dataset, described at the top of this file. Sets _src,
## _src_year and _src_fetched. `nearest` = the nearest hour, never a mean of two.
func _read_data(var_name: String, month: int, day: int, hour: float, year: int = 0, nearest: bool = false) -> float:
	_src = ""
	_src_year = 0
	_src_fetched = 0
	var y := _year_or_sim(year)
	var t := _abs_local_h(y, month, day, hour)
	# The clock's local instant is re-expressed in each real dataset's own fixed
	# UTC offset (see _data_utc_off_h).
	var off := _clock_offset_h(month, day, hour, y)
	var pre := 0.5 if PRECEDING_HOUR_VARS.has(var_name) else 0.0
	var bearing := BEARING_VARS.has(var_name)
	var ahead := _hours_ahead(t, off)

	var fv := NAN
	if not _forecast_series.is_empty() and _forecast_start_hoy >= 0:
		var fi := t + _offset_shift(_forecast_utc_off_h, off) - _forecast_start_h()
		if fi >= 0.0:
			var farr: PackedFloat32Array = _forecast_series.get(var_name, PackedFloat32Array())
			if fi < float(farr.size()):
				fv = _at_index(farr, fi + pre, bearing, nearest)
	var made := not _generated.is_empty() and _generated_covers_date(month, day, hour, y)

	# 1. Still ahead of now.
	if ahead >= 0.0:
		if is_finite(fv) and (not made or ahead < float(FORECAST_OVERRIDE_DAYS * 24)):
			return _from("forecast", y, _forecast_fetched_unix, fv)
		if made:
			var gs: Dictionary = _generated[y]
			# A variable the generator does not make is unknown, not last year's.
			if not gs.has(var_name):
				_src = "generated"
				_src_year = y
				return NAN
			var gv := _generated_value(gs, var_name, month, day, hour, bearing, nearest)
			if is_finite(gv):
				return _from("generated", y, 0, gv)

	# 2. The archive of the instant's own year.
	var av := _archive_value(var_name, y, t, off, pre, bearing, nearest)
	if is_finite(av):
		var utc_h := t - (off if is_finite(off) else (_ds_off if is_finite(_ds_off) else 0.0))
		var settled := _ds_fetched <= 0 or utc_h * 3600.0 + float(ARCHIVE_SETTLE_SEC) <= float(_ds_fetched)
		if settled or not is_finite(fv) or _ds_fetched > _forecast_fetched_unix + ARCHIVE_NEWER_SEC:
			return _from("archive_current" if y == _current_calendar_year() else "archive", y, _ds_fetched, av)

	# 3. The forecast window's analysis of the last two weeks.
	if is_finite(fv):
		return _from("forecast", y, _forecast_fetched_unix, fv)
	if made:
		var gv2 := _generated_value(_generated[y], var_name, month, day, hour, bearing, nearest)
		if is_finite(gv2):
			return _from("generated", y, 0, gv2)

	# 4. Another year standing in.
	var arr: PackedFloat32Array = _series.get(var_name, PackedFloat32Array())
	if arr.is_empty():
		return NAN
	var i := hour_index(month, day, hour, is_leap_layout(arr.size())) + _offset_shift(_data_utc_off_h, off) + pre
	# A whole year wraps round its ends; a short one holds its last hour.
	if arr.size() >= HOURS_COMMON_YEAR:
		i = fposmod(i, float(arr.size()))
	return _from("archive_substitute", _data_year, _data_fetched_unix, _at_index(arr, i, bearing, nearest))


func _from(source: String, data_year: int, fetched: int, v: float) -> float:
	_src = source
	_src_year = data_year
	_src_fetched = fetched
	return v


func _generated_value(gs: Dictionary, var_name: String, month: int, day: int, hour: float,
		bearing: bool, nearest: bool) -> float:
	var arr: PackedFloat32Array = gs.get(var_name, PackedFloat32Array())
	if arr.is_empty():
		return NAN
	# The resampler copies real hours; the parametric engine works its radiation
	# out AT the hour (its rain follows the archive's hourly shape).
	var pre := 0.5 if PRECEDING_HOUR_VARS.has(var_name) \
		and (_gen_engine_kind == GenEngine.RESAMPLER or not var_name.ends_with("_radiation")) else 0.0
	return _at_index(arr, hour_index(month, day, hour, is_leap_layout(arr.size())) + pre, bearing, nearest)


## The archive of `y`, read at a clock-local instant, NAN where it has none.
## _ds_off / _ds_fetched are then that file's.
func _archive_value(var_name: String, y: int, t: float, off: float, pre: float,
		bearing: bool, nearest: bool) -> float:
	if not _pick_year(y):
		return NAN
	var start := _year_start_h(y)
	var i := t + _offset_shift(_ds_off, off) + pre - start
	# The file's own offset (or the half hour) can put the instant in the next
	# or the last year: read it there if we have it, else hold the end hour.
	if i < 0.0 and _pick_year(y - 1):
		i = t + _offset_shift(_ds_off, off) + pre - _year_start_h(y - 1)
	elif i >= _year_start_h(y + 1) - start:
		if _pick_year(y + 1):
			i = maxf(t + _offset_shift(_ds_off, off) + pre - _year_start_h(y + 1), 0.0)
		else:
			_pick_year(y)
	elif i < 0.0:
		_pick_year(y)
	i = maxf(i, 0.0)
	var arr: PackedFloat32Array = _ds_series.get(var_name, PackedFloat32Array())
	if arr.is_empty():
		return NAN
	# A partial year never repeats its last hour for a date past its end.
	if _ds_partial and (i >= float(arr.size()) or is_nan(arr[int(i)])):
		return NAN
	return _at_index(arr, i, bearing, nearest)


func _pick_year(y: int) -> bool:
	if not _cy_series.is_empty() and _cy_year == y:
		_ds_series = _cy_series
		_ds_off = _cy_utc_off_h
		_ds_fetched = _cy_fetched_unix
		_ds_partial = true
		return true
	if not _series.is_empty() and _data_year == y:
		_ds_series = _series
		_ds_off = _data_utc_off_h
		_ds_fetched = _data_fetched_unix
		_ds_partial = false
		return true
	if _kept_years.has(y):
		var k: Dictionary = _kept_years[y]
		_ds_series = k["series"]
		_ds_off = float(k["off"])
		_ds_fetched = int(k["fetched"])
		_ds_partial = false
		return true
	return false


## One read of an hourly array at a fractional index, clamped to its ends. A
## missing end gives way to the other. Pure.
static func _at_index(arr: PackedFloat32Array, i: float, bearing: bool, nearest: bool) -> float:
	if arr.is_empty():
		return NAN
	var i0 := clampi(int(i), 0, arr.size() - 1)
	var i1 := mini(i0 + 1, arr.size() - 1)
	var frac := clampf(i - float(i0), 0.0, 1.0)
	if nearest:
		return arr[i1] if frac >= 0.5 else arr[i0]
	var a := arr[i0]
	var b := arr[i1]
	if is_nan(a):
		return b
	if is_nan(b):
		return a
	if bearing:
		return fposmod(a + wrapf(b - a, -180.0, 180.0) * frac, 360.0)
	return lerpf(a, b, frac)


## --- time-zone alignment ------------------------------------------------------
##
## The game clock's local time is its own zone (CelestialClock: rounded
## meridian + US DST rules); each Open-Meteo file is in ONE fixed offset, the
## one in force on the day it was fetched. Reading the file by the clock's
## wall time therefore put US winter weather an hour early and a Madrid storm
## one to two hours off. Every read goes clock local -> UTC (the clock's own
## offset, so weather lines up with the in-game sun) -> the file's offset.

## Hours to add to UTC for the clock's local reading at this calendar instant,
## or NAN with no clock (selftests: no shift).
func _clock_offset_h(month: int, day: int, hour: float, year: int = 0) -> float:
	if _main_node == null or not is_instance_valid(_main_node):
		return NAN
	var clk: Variant = _main_node.get("clock")
	if clk == null or not (clk as Object).has_method("zone_offset_hours"):
		return NAN
	return float((clk as Object).call("zone_offset_hours", _year_or_sim(year), month, day, hour))


## Hours to add to a clock-local reading to land on the same instant in a
## dataset stamped at `data_off_h`. 0 when either offset is unknown.
static func _offset_shift(data_off_h: float, clock_off_h: float) -> float:
	if not is_finite(data_off_h) or not is_finite(clock_off_h):
		return 0.0
	return data_off_h - clock_off_h


## (month, day, hour) moved by `shift_h` hours with day / month carry, as
## Vector3(month, day, hour). Clamped at the year's ends (a dataset is one
## year). Pure.
static func shift_calendar(month: int, day: int, hour: float, shift_h: float, year: int) -> Vector3:
	if shift_h == 0.0:
		return Vector3(float(month), float(day), hour)
	var leap := is_leap_year(year)
	var doy := day_of_year0(month, day, leap)
	var total := float(doy) * 24.0 + clampf(hour, 0.0, 23.999) + shift_h
	var last := float((366 if leap else 365) * 24) - 0.001
	total = clampf(total, 0.0, last)
	var d0 := int(floor(total / 24.0))
	var h := total - float(d0) * 24.0
	var m := 1
	while m < 12 and d0 >= day_of_year0(m + 1, 1, leap):
		m += 1
	return Vector3(float(m), float(d0 - day_of_year0(m, 1, leap) + 1), h)


## Fixed UTC offset (hours) of an Open-Meteo response, NAN when absent.
static func utc_offset_hours_of(text: String) -> float:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary) or not (parsed as Dictionary).has("utc_offset_seconds"):
		return NAN
	return float(int((parsed as Dictionary)["utc_offset_seconds"])) / 3600.0


static var _elev_re: RegEx = null

## The `elevation` of an Open-Meteo response, NAN when absent. It stands in the
## first lines, before the hours, so only those are searched.
static func elevation_m_of(text: String) -> float:
	if _elev_re == null:
		_elev_re = RegEx.create_from_string("\"elevation\"\\s*:\\s*(-?[0-9.]+(?:[eE][-+]?[0-9]+)?)")
	var m := _elev_re.search(text.left(2000))
	return m.get_string(1).to_float() if m != null else NAN


## Gregorian leap year.
static func is_leap_year(year: int) -> bool:
	return (year % 4 == 0 and year % 100 != 0) or year % 400 == 0


## True when a FULL hourly series is laid out over a leap year (8784 hours).
## Generated years and stochastic output are always 8760; a partial series
## (the current year's archive) cannot be told by length — pass its year.
static func is_leap_layout(size: int) -> bool:
	return size >= HOURS_LEAP_YEAR


## Zero-based day of year of a calendar date in a common (leap = false) or
## leap (leap = true) layout. Feb 29 in a common layout reads Feb 28 — a
## leap-year date on a common-year dataset repeats the 28th rather than
## jumping ahead to Mar 1.
static func day_of_year0(month: int, day: int, leap: bool) -> int:
	var m := clampi(month, 1, 12)
	var d := clampi(day, 1, 31)
	if m == 2 and d == 29 and not leap:
		d = 28
	var doy := _DAYS_BEFORE_MONTH[m - 1] + d - 1
	if leap and m > 2:
		doy += 1
	return doy


## Fractional hour index of (month, day, hour) into an hourly series of the
## given layout. 2024-04-14 15:00 in a leap layout = (31+29+31+13)*24 + 15.
static func hour_index(month: int, day: int, hour: float, leap: bool) -> float:
	return float(day_of_year0(month, day, leap)) * 24.0 + clampf(hour, 0.0, 23.999)


## Inverse of day_of_year0. `doy` is 0 on 1 January.
static func month_day_from_doy0(doy: int, leap: bool) -> Vector2i:
	var month := 1
	var day := doy + 1
	for m in range(11, 0, -1):
		var before := _DAYS_BEFORE_MONTH[m]
		if leap and m >= 2:
			before += 1
		if doy >= before:
			month = m + 1
			day = doy - before + 1
			break
	return Vector2i(month, day)


## The loaded archive's hourly arrays that SiteClimate reads (shared, not copied:
## a PackedFloat32Array is copy-on-write). {} when nothing is loaded.
func climate_series() -> Dictionary:
	var out := {}
	for k in ["precipitation", "temperature_2m", "shortwave_radiation", "wind_speed_10m"]:
		var arr: Variant = _series.get(k, null)
		if arr is PackedFloat32Array:
			out[k] = arr
	return out


## The 7-day stretch of the loaded archive with the least precipitation.
## {month, day, hour, mm}, or {} when no precipitation series is loaded.
func driest_week() -> Dictionary:
	var arr: PackedFloat32Array = _series.get("precipitation", PackedFloat32Array())
	var window := 7 * 24
	if arr.size() < window:
		return {}
	var finite := false
	var run := 0.0
	for i in window:
		var v := float(arr[i])
		if is_finite(v):
			finite = true
			run += maxf(v, 0.0)
	if not finite:
		return {}
	var best := run
	var best_i := 0
	for i in range(window, arr.size()):
		var add := float(arr[i])
		var sub := float(arr[i - window])
		if is_finite(add):
			run += maxf(add, 0.0)
		if is_finite(sub):
			run -= maxf(sub, 0.0)
		if run < best:
			best = run
			best_i = i - window + 1
	var md := month_day_from_doy0(int(best_i / 24), is_leap_layout(arr.size()))
	return {"month": md.x, "day": md.y, "hour": 8, "mm": best}


## A series dict with Feb 29 cut out of every leap-layout array, so it lines
## up hour for hour with the common-year layout the weather generators train
## on and emit (they index by day of a 365-day year).
static func to_common_year(series: Dictionary) -> Dictionary:
	var out := {}
	for k in series:
		var v: Variant = series[k]
		if v is PackedFloat32Array and is_leap_layout((v as PackedFloat32Array).size()):
			var a := v as PackedFloat32Array
			out[k] = a.slice(0, FEB29_HOUR) + a.slice(FEB29_HOUR + 24)
		else:
			out[k] = v
	return out


## A site's calibration of the weather cell. It does not touch a storm's own
## numbers: those are already what blows here.
func _calibrated(key: String, v: float) -> float:
	var c := MicroclimateCorrections.apply(key, v)
	return c if _storm_w <= 0.0 else lerpf(c, v, _storm_w)


func wind_speed_ms(month: int, day: int, hour: float, year: int = 0) -> float:
	# Open-Meteo wind_speed_10m is km/h by default.
	var kmh := _read("wind_speed_10m", month, day, hour, year)
	# Site calibration (e.g. open playa vs the Gerlach grid cell); identity
	# unless the map's microclimate profile has a physics wind correction.
	return _calibrated("wind_ms", kmh / 3.6) if not is_nan(kmh) else NAN


func wind_gust_ms(month: int, day: int, hour: float, year: int = 0) -> float:
	var kmh := _read("windgusts_10m", month, day, hour, year)
	return _calibrated("wind_ms", kmh / 3.6) if not is_nan(kmh) else NAN


## True after a _read whose numbers are another year's, for a year still to
## come: the only case the climate projection moves.
func _wants_projection(year: int) -> bool:
	return _src == "archive_substitute" and _year_or_sim(year) > _current_calendar_year()


func temperature_c(month: int, day: int, hour: float, year: int = 0) -> float:
	var t := _read("temperature_2m", month, day, hour, year)
	if not is_finite(t):
		return NAN
	if _src == "generated":
		return t
	if _wants_projection(year):
		var cps := _get_climate_svc()
		if cps != null and bool(cps.call("has_projection")):
			var dt := float(cps.call("get_temp_delta", _year_or_sim(year), month))
			if not is_nan(dt):
				t += dt
	return clampf(MicroclimateCorrections.apply("t_c", t), -55.0, 55.0)


func cloud_cover_frac(month: int, day: int, hour: float, year: int = 0) -> float:
	var pct := _read("cloud_cover", month, day, hour, year)
	return clampf(_calibrated("cloud", pct / 100.0), 0.0, 1.0) if not is_nan(pct) else NAN


func rain_rate_mmh(month: int, day: int, hour: float, year: int = 0) -> float:
	var r := _read("precipitation", month, day, hour, year)
	if not is_nan(r) and _wants_projection(year):
		var cps := _get_climate_svc()
		if cps != null and bool(cps.call("has_projection")):
			var pf := float(cps.call("get_precip_factor", _year_or_sim(year), month))
			if not is_nan(pf):
				r *= pf if _storm_w <= 0.0 else lerpf(pf, 1.0, _storm_w)
	return r


func _get_climate_svc() -> Node:
	if _climate_svc != null and is_instance_valid(_climate_svc):
		return _climate_svc
	_climate_svc = get_node_or_null("/root/ClimateProjectionService")
	return _climate_svc


## Snowfall over the sampled hour, in centimetres of fresh snow (Open-Meteo unit).
## NAN when the dataset lacks snow data (e.g. stochastic-generated years).
func snowfall_cm(month: int, day: int, hour: float, year: int = 0) -> float:
	return _read("snowfall", month, day, hour, year)


## Snow depth on the ground in metres (Open-Meteo `snow_depth`). This is the
## modelled snowpack, so it already integrates accumulation and melt. NAN when
## unavailable; callers should fall back to SeasonModel's degree-day estimate.
func snow_depth_m(month: int, day: int, hour: float, year: int = 0) -> float:
	return _read("snow_depth", month, day, hour, year)


## True when the active dataset carries real snow_depth samples (archive/forecast).
## Generated/synthetic years return false so consumers use the modelled estimate.
func has_snow_data(month: int, day: int, hour: float, year: int = 0) -> bool:
	return not is_nan(_read("snow_depth", month, day, hour, year))


func solar_radiation_wm2(month: int, day: int, hour: float, year: int = 0) -> float:
	return _read("shortwave_radiation", month, day, hour, year)


func diffuse_radiation_wm2(month: int, day: int, hour: float, year: int = 0) -> float:
	return _read("diffuse_radiation", month, day, hour, year)


## Wind direction in degrees (0 = N, 90 = E, 180 = S, 270 = W — meteorological).
func wind_direction_deg(month: int, day: int, hour: float, year: int = 0) -> float:
	return _read("wind_direction_10m", month, day, hour, year)


## Low-cloud / cumulus drift: 80 m when forecast has it, else 10 m surface.
func wind_direction_deg_low(month: int, day: int, hour: float, _latitude_deg: float = 33.0, year: int = 0) -> float:
	var v80 := _read("wind_direction_80m", month, day, hour, year)
	if not is_nan(v80):
		return v80
	return wind_direction_deg(month, day, hour, year)


## High cirrus drift: 180 m in forecast window, else veered surface wind (archive years).
func wind_direction_deg_high(month: int, day: int, hour: float, latitude_deg: float = 33.0, year: int = 0) -> float:
	var v180 := _read("wind_direction_180m", month, day, hour, year)
	if not is_nan(v180):
		return v180
	var surface := wind_direction_deg(month, day, hour, year)
	if is_nan(surface):
		return NAN
	var spd := wind_speed_ms(month, day, hour, year)
	if is_nan(spd):
		spd = 3.0
	return WindMath.veered_from_deg(surface, spd, latitude_deg)


func wind_speed_ms_low(month: int, day: int, hour: float, year: int = 0) -> float:
	var kmh := _read("wind_speed_80m", month, day, hour, year)
	if not is_nan(kmh):
		return kmh / 3.6
	return wind_speed_ms(month, day, hour, year)


func wind_speed_ms_high(month: int, day: int, hour: float, year: int = 0) -> float:
	var kmh := _read("wind_speed_180m", month, day, hour, year)
	if not is_nan(kmh):
		return kmh / 3.6
	var s10 := wind_speed_ms(month, day, hour, year)
	if is_nan(s10):
		return NAN
	return s10 * 1.35


## Relative humidity as a percent (0–100). NAN when unavailable.
func humidity_pct(month: int, day: int, hour: float, year: int = 0) -> float:
	var rh := _read("relative_humidity_2m", month, day, hour, year)
	return clampf(MicroclimateCorrections.apply("rh", rh), 0.0, 100.0) if is_finite(rh) else rh


## Dew point (°C). Falls back to the Magnus form from T + RH when the series
## has no dew_point_2m (generated years, pre-v5 caches). NAN when neither.
func dew_point_c(month: int, day: int, hour: float, year: int = 0) -> float:
	var td := _read("dew_point_2m", month, day, hour, year)
	if is_finite(td):
		return td
	return dew_point_from_rh(_read("temperature_2m", month, day, hour, year),
		_read("relative_humidity_2m", month, day, hour, year))


## Magnus–Tetens dew point (Alduchov & Eskridge 1996: a = 17.625,
## b = 243.04 °C; within ±0.35 °C over −40…50 °C).
static func dew_point_from_rh(t_c: float, rh_pct: float) -> float:
	if not is_finite(t_c) or not is_finite(rh_pct) or rh_pct <= 0.0:
		return NAN
	var g := log(clampf(rh_pct, 0.1, 100.0) / 100.0) + 17.625 * t_c / (243.04 + t_c)
	return 243.04 * g / (17.625 - g)


## Low-level (< ~2 km) cloud fraction 0..1. In ERA5 a radiation fog appears
## HERE, as low cloud at RH 100 % — the cloud sits on the ground.
func low_cloud_frac(month: int, day: int, hour: float, year: int = 0) -> float:
	var pct := _read("cloud_cover_low", month, day, hour, year)
	return clampf(pct / 100.0, 0.0, 1.0) if is_finite(pct) else NAN


## The forecast model's own surface visibility (m). Forecast window only —
## the archive carries none. NAN outside the window.
func model_visibility_m(month: int, day: int, hour: float, year: int = 0) -> float:
	return _read("visibility", month, day, hour, year)


## Surface (station) pressure, hPa: the forecast window only (the last ~14
## days and the next 16); NAN outside it or before the forecast carries it.
func surface_pressure_hpa(month: int, day: int, hour: float, year: int = 0) -> float:
	return _read("surface_pressure", month, day, hour, year)


## ---------------------------------------------------------------------------
## Current-year partial archive
## ---------------------------------------------------------------------------

static func _current_year_cache_path(lat: float, lon: float, year: int) -> String:
	return "%s/om_%s_%.2f_%.2f_%d_partial.json" % [CACHE_DIR, CACHE_VERSION, lat, lon, year]





## True when the current calendar year's own archive is loaded.
func has_current_year_archive() -> bool:
	return not _cy_series.is_empty()


func ensure_current_year_archive(lat: float, lon: float) -> void:
	var year := _current_calendar_year()
	var here := not _cy_series.is_empty() and _cy_year == year and _near(lat, lon, _cy_lat, _cy_lon)
	if not here:
		_cy_series = {}
		_try_load_current_year_cache(lat, lon, year)
		here = not _cy_series.is_empty()
	var stale := not here or _now_unix() - _cy_fetched_unix > CURRENT_YEAR_MAX_AGE_SEC
	if stale and not _fetching_cy and _may_try("current_year"):
		_request_current_year(lat, lon, year)


func _try_load_current_year_cache(lat: float, lon: float, year: int) -> bool:
	var text := _read_cache_text(_current_year_cache_path(lat, lon, year))
	if text.is_empty():
		return false
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return false
	var d := parsed as Dictionary
	return parse_current_year_json(str(d.get("response_text", "")), lat, lon, year, int(d.get("fetched_unix", 0)))


## The current year's archive so far. Public so the selftest can feed it.
func parse_current_year_json(text: String, lat: float, lon: float, year: int, fetched_unix: int) -> bool:
	var series := parse_archive_json_to_series(text)
	if series.is_empty():
		return false
	_cy_series = series
	data_rev += 1
	_cy_utc_off_h = utc_offset_hours_of(text)
	_cy_year = year
	_cy_lat = lat
	_cy_lon = lon
	_cy_fetched_unix = fetched_unix
	return true


func _request_current_year(lat: float, lon: float, year: int) -> void:
	if _http_cy == null or not is_instance_valid(_http_cy):
		_http_cy = HTTPRequest.new()
		_http_cy.timeout = 45.0
		add_child(_http_cy)
		_http_cy.request_completed.connect(_on_current_year_completed)
	var end := _today_utc_str()
	if int(end.get_slice("-", 0)) != year:
		return   # 1 January here, still December in UTC: nothing to ask for yet
	var url := "%s?latitude=%.4f&longitude=%.4f&start_date=%d-01-01&end_date=%s&hourly=%s&timezone=auto" \
		% [ARCHIVE_URL, lat, lon, year, end, HOURLY_VARS]
	if SimkitMode.blocks("weather") or _http_cy.request(url) != OK:
		_note_failed("current_year")
		return
	_fetching_cy = true
	set_meta("pending_cy", {"lat": lat, "lon": lon, "year": year})


func _on_current_year_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	_fetching_cy = false
	var pending: Dictionary = get_meta("pending_cy", {})
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		_note_failed("current_year", response_code)
		return
	var lat := float(pending.get("lat", 0.0))
	var lon := float(pending.get("lon", 0.0))
	if not _is_for_site(lat, lon):
		return
	var text := body.get_string_from_utf8()
	if not parse_current_year_json(text, lat, lon, int(pending.get("year", 0)), _now_unix()):
		_note_failed("current_year")
		return
	_note_worked("current_year")
	var f := FileAccess.open(_current_year_cache_path(_cy_lat, _cy_lon, _cy_year), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"fetched_unix": _cy_fetched_unix, "response_text": text}))
		f.close()
	current_year_archive_ready.emit(_cy_lat, _cy_lon, _cy_year)
	_try_fetch_records()


## ---------------------------------------------------------------------------
## Sky sidecar (F-042): the variables the cloud deck reads
## ---------------------------------------------------------------------------
##
## The deck is cosmetic: nothing in the physics, the bake or simkit reads these.
## Every accessor returns NAN when unavailable (a generated year, a variable the
## archive does not carry, a month not yet fetched).

static func days_in_month_of(month: int, leap: bool) -> int:
	match month:
		2:
			return 29 if leap else 28
		4, 6, 9, 11:
			return 30
		_:
			return 31


## Where a calendar instant falls inside a month file of the dataset year
## `year`: {m: month, i: hour index in that month, frac: hour fraction}, after
## moving it by `shift_h` hours (the UTC alignment, `_offset_shift`). Feb 29 in
## a common-year dataset reads Feb 28, as day_of_year0 does. Pure.
static func sky_locate(month: int, day: int, hour: float, shift_h: float, year: int) -> Dictionary:
	var q := shift_calendar(month, day, hour, shift_h, year)
	var m := clampi(int(q.x), 1, 12)
	var d := clampi(int(q.y), 1, days_in_month_of(m, is_leap_year(year)))
	var h := clampf(q.z, 0.0, 23.999)
	var hi := int(h)
	return {"m": m, "i": (d - 1) * 24 + hi, "frac": h - float(hi)}


## One read of a month array at hour index `i` + `frac`. `nearest` returns the
## nearest hour and NEVER lerps (a weather code is a category, not a number).
## Otherwise it lerps like _at_index, a NAN end giving way to the
## other. The index is clamped to the month's ends. Pure.
static func sky_read(arr: PackedFloat32Array, i: int, frac: float, nearest: bool) -> float:
	if arr.is_empty():
		return NAN
	var i0 := clampi(i, 0, arr.size() - 1)
	var i1 := mini(i0 + 1, arr.size() - 1)
	if nearest:
		return arr[i1] if frac >= 0.5 else arr[i0]
	var a := arr[i0]
	var b := arr[i1]
	if is_nan(a):
		return b
	if is_nan(b):
		return a
	return lerpf(a, b, clampf(frac, 0.0, 1.0))


## Parse a sidecar month response: {vars: {name: PackedFloat32Array}, off}.
## JSON null (a real archive hole) is NAN. Empty when nothing usable.
static func parse_sky_json(text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {}
	var hourly: Dictionary = (parsed as Dictionary).get("hourly", {}) as Dictionary
	if hourly.is_empty():
		return {}
	var vars: Dictionary = {}
	for var_name in SKY_ARCHIVE_VARS.split(","):
		var raw: Array = hourly.get(var_name, []) as Array
		if raw.is_empty():
			continue
		var arr := PackedFloat32Array()
		arr.resize(raw.size())
		for i in raw.size():
			var v: Variant = raw[i]
			arr[i] = float(v) if (v is float or v is int) else NAN
		vars[var_name] = arr
	if vars.is_empty():
		return {}
	var off := NAN
	if (parsed as Dictionary).has("utc_offset_seconds"):
		off = float(int((parsed as Dictionary)["utc_offset_seconds"])) / 3600.0
	return {"vars": vars, "off": off}


static func _sky_cache_path(lat: float, lon: float, year: int, month: int) -> String:
	return "%s/omsky_%s_%.2f_%.2f_%d_%02d.json" % [CACHE_DIR, SKY_CACHE_VERSION, lat, lon, year, month]


## The sky variable at a calendar position, from the dataset that answers for
## the cloud cover there (_read), so the parts of one sky come from one model:
## the forecast window, or the month sidecar of the archive year. A generated
## year has none (NAN). A part the first choice lacks comes from the other.
## `nearest` gives the nearest hour, never an interpolation.
func sky_sample(var_name: String, month: int, day: int, hour: float, nearest: bool = false, year: int = 0) -> float:
	var v := _sky_data(var_name, month, day, hour, nearest, year)
	if StormOverlay.idle:
		return v
	var h := _abs_local_h(_year_or_sim(year), month, day, hour) + StormOverlay.ABS_H_1970
	return StormOverlay.apply(var_name, v, h, func(n: String) -> float:
		return _read_data(n, month, day, hour, year))


func _sky_data(var_name: String, month: int, day: int, hour: float, nearest: bool, year: int) -> float:
	var y := _year_or_sim(year)
	_read("cloud_cover", month, day, hour, y)
	var src := _src
	if src == "generated":
		return NAN
	var clock_off := _clock_offset_h(month, day, hour, y)
	if src == "forecast":
		var fv := _forecast_sky_read(var_name, month, day, hour, y, clock_off, nearest)
		if is_finite(fv):
			return fv
	var v := NAN
	if not _cy_series.is_empty() and _cy_year == y:
		v = _sky_read_month(_cy_year, _cy_lat, _cy_lon, _cy_utc_off_h, clock_off,
			var_name, month, day, hour, nearest)
	elif not _series.is_empty():
		var own := _kept_years.has(y) and _data_year != y
		v = _sky_read_month(y if own else _data_year, _data_lat, _data_lon,
			float((_kept_years[y] as Dictionary)["off"]) if own else _data_utc_off_h, clock_off,
			var_name, month, day, hour, nearest)
	if is_finite(v) or src == "forecast":
		return v
	return _forecast_sky_read(var_name, month, day, hour, y, clock_off, nearest)


## The same read that NEVER asks for a month file: the forecast window, memory
## and a month already on disk answer; anything else is NAN. For scans that
## visit many hours (the extreme-weather director), where one fetch per month
## would be a request storm. A month that lands later fires `sky_weather_ready`.
func sky_sample_cached(var_name: String, month: int, day: int, hour: float, nearest: bool = false, year: int = 0) -> float:
	_sky_peek = true
	var v := sky_sample(var_name, month, day, hour, nearest, year)
	_sky_peek = false
	return v


func _forecast_sky_read(var_name: String, month: int, day: int, hour: float, year: int,
		clock_off: float, nearest: bool) -> float:
	if not has_forecast():
		return NAN
	var fi := _abs_local_h(year, month, day, hour) + _offset_shift(_forecast_utc_off_h, clock_off) \
		- _forecast_start_h()
	var farr: PackedFloat32Array = _forecast_series.get(var_name, PackedFloat32Array())
	if fi < 0.0 or fi >= float(farr.size()):
		return NAN
	return _at_index(farr, fi + (0.5 if PRECEDING_HOUR_VARS.has(var_name) else 0.0), false, nearest)


## A read through a dataset year's month sidecar. The month file carries its
## own UTC offset, so the first pass locates with the dataset's and a second
## re-locates with the month's own when they differ.
func _sky_read_month(year: int, lat: float, lon: float, data_off: float, clock_off: float,
		var_name: String, month: int, day: int, hour: float, nearest: bool) -> float:
	if year <= 0 or not is_finite(lat) or not is_finite(lon):
		return NAN
	var off := data_off
	var loc: Dictionary = {}
	var entry: Dictionary = {}
	for _pass in 2:
		loc = sky_locate(month, day, hour, _offset_shift(off, clock_off), year)
		entry = _sky_entry(year, int(loc["m"]), lat, lon)
		if entry.is_empty():
			return NAN
		var eo := float(entry.get("off", NAN))
		if not is_finite(eo) or eo == off:
			break
		off = eo
	var arr: PackedFloat32Array = (entry.get("vars", {}) as Dictionary).get(var_name, PackedFloat32Array())
	return sky_read(arr, int(loc["i"]), float(loc["frac"]), nearest)


## The month's entry, from memory, else its cache file (read once), else
## queued for fetching (and {} meanwhile). A stale entry is still served while
## it is refetched.
var _sky_peek := false


func _sky_entry(year: int, month: int, lat: float, lon: float) -> Dictionary:
	var loc_key := "%.2f_%.2f" % [lat, lon]
	if loc_key != _sky_loc_key:
		_sky_series.clear()
		_sky_tried.clear()
		_sky_queue.clear()
		_sky_loc_key = loc_key
	var key := year * 100 + month
	var e: Dictionary = _sky_series.get(key, {})
	if e.is_empty():
		if not _sky_tried.has(key):
			_sky_tried[key] = true
			e = _sky_load_cache(key, lat, lon, year, month)
		if e.is_empty():
			if not _sky_peek:
				_sky_queue_fetch(year, month, lat, lon)
			return {}
	if not _sky_peek and _sky_is_stale(e, year, month):
		_sky_queue_fetch(year, month, lat, lon)
	return e


func _sky_load_cache(key: int, lat: float, lon: float, year: int, month: int) -> Dictionary:
	var text := _read_cache_text(_sky_cache_path(lat, lon, year, month))
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary) \
			or str((parsed as Dictionary).get("cache_version", "")) != SKY_CACHE_VERSION:
		return {}
	var got := parse_sky_json(str((parsed as Dictionary).get("response_text", "")))
	if got.is_empty():
		return {}
	got["fetched_unix"] = int((parsed as Dictionary).get("fetched_unix", 0))
	_sky_series[key] = got
	return got


## The current month is refetched daily (the ERA5T lag leaves its last ~5 days
## null); so is a month still inside 10 days of its end when it was fetched.
static func sky_entry_is_stale(fetched_unix: int, year: int, month: int, now_unix: int) -> bool:
	if now_unix - fetched_unix <= CURRENT_YEAR_MAX_AGE_SEC:
		return false
	var ny := year
	var nm := month + 1
	if nm > 12:
		nm = 1
		ny += 1
	var month_end := int(Time.get_unix_time_from_datetime_dict(
		{"year": ny, "month": nm, "day": 1, "hour": 0, "minute": 0, "second": 0}))
	return fetched_unix < month_end + 10 * 86400


func _sky_is_stale(e: Dictionary, year: int, month: int) -> bool:
	return sky_entry_is_stale(int(e.get("fetched_unix", 0)), year, month,
		int(Time.get_unix_time_from_system()))


func _sky_queue_fetch(year: int, month: int, lat: float, lon: float) -> void:
	if SimkitMode.blocks("weather_sky") or not is_inside_tree():
		return
	var key := year * 100 + month
	if int(_sky_inflight.get("key", -1)) == key:
		return
	for q in _sky_queue:
		if int((q as Dictionary)["key"]) == key:
			return
	var failed := int(_sky_fail_unix.get(key, 0))
	if failed > 0 and int(Time.get_unix_time_from_system()) - failed < SKY_RETRY_SEC:
		return
	# A month that has not begun has nothing to fetch.
	var this_year := _current_calendar_year()
	if year * 100 + month > this_year * 100 + _sys_month:
		return
	_sky_queue.append({"key": key, "y": year, "m": month, "lat": lat, "lon": lon})
	_sky_pump()


func _sky_pump() -> void:
	if not _sky_inflight.is_empty() or _sky_queue.is_empty():
		return
	var job: Dictionary = _sky_queue.pop_front()
	var y := int(job["y"])
	var m := int(job["m"])
	var last := days_in_month_of(m, is_leap_year(y))
	var end := "%d-%02d-%02d" % [y, m, last]
	if y == _current_calendar_year() and m == _sys_month:
		end = _today_utc_str()
		if end < "%d-%02d-01" % [y, m]:
			end = "%d-%02d-01" % [y, m]
	if _http_sky == null or not is_instance_valid(_http_sky):
		_http_sky = HTTPRequest.new()
		_http_sky.timeout = 30.0
		add_child(_http_sky)
		_http_sky.request_completed.connect(_on_sky_completed)
	var url := "%s?latitude=%.4f&longitude=%.4f&start_date=%d-%02d-01&end_date=%s&hourly=%s&timezone=auto" \
		% [ARCHIVE_URL, float(job["lat"]), float(job["lon"]), y, m, end, SKY_ARCHIVE_VARS]
	if _http_sky.request(url) != OK:
		_sky_fail_unix[int(job["key"])] = int(Time.get_unix_time_from_system())
		_sky_pump()
		return
	_sky_inflight = job


func _on_sky_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	var job := _sky_inflight
	_sky_inflight = {}
	if not job.is_empty():
		var now := int(Time.get_unix_time_from_system())
		var text := body.get_string_from_utf8()
		var got := {}
		if result == HTTPRequest.RESULT_SUCCESS and response_code == 200:
			got = parse_sky_json(text)
		var key := int(job["key"])
		if got.is_empty():
			_sky_fail_unix[key] = now
		else:
			got["fetched_unix"] = now
			# A location change while the request was out drops the result.
			if "%.2f_%.2f" % [float(job["lat"]), float(job["lon"])] == _sky_loc_key:
				_sky_series[key] = got
				_sky_fail_unix.erase(key)
				var f := FileAccess.open(_sky_cache_path(float(job["lat"]), float(job["lon"]),
						int(job["y"]), int(job["m"])), FileAccess.WRITE)
				if f != null:
					f.store_string(JSON.stringify({"cache_version": SKY_CACHE_VERSION,
						"fetched_unix": now, "response_text": text}))
					f.close()
				sky_weather_ready.emit(int(job["y"]), int(job["m"]))
	_sky_pump()


## Mid-level cloud cover, 0..1. NAN when unavailable.
func cloud_mid_frac(month: int, day: int, hour: float, year: int = 0) -> float:
	var pct := sky_sample("cloud_cover_mid", month, day, hour, false, year)
	return clampf(pct / 100.0, 0.0, 1.0) if is_finite(pct) else NAN


## High-level cloud cover, 0..1. NAN when unavailable.
func cloud_high_frac(month: int, day: int, hour: float, year: int = 0) -> float:
	var pct := sky_sample("cloud_cover_high", month, day, hour, false, year)
	return clampf(pct / 100.0, 0.0, 1.0) if is_finite(pct) else NAN


## CAPE, J/kg. Forecast window only (the archive returns it null).
func cape_jkg(month: int, day: int, hour: float, year: int = 0) -> float:
	var v := sky_sample("cape", month, day, hour, false, year)
	return maxf(v, 0.0) if is_finite(v) else NAN


## Lifted index, K. Forecast window only.
func lifted_index(month: int, day: int, hour: float, year: int = 0) -> float:
	return sky_sample("lifted_index", month, day, hour, false, year)


## Freezing-level height, m (the model's own reference). Forecast window only.
func freezing_level_m(month: int, day: int, hour: float, year: int = 0) -> float:
	var v := sky_sample("freezing_level_height", month, day, hour, false, year)
	return maxf(v, 0.0) if is_finite(v) else NAN


## WMO weather code of the NEAREST hour: a category, never interpolated.
## In the archive it carries cloud / drizzle / rain / snow classes only; shower
## and thunder codes (80-99) are real in the forecast window alone.
func weather_code_at(month: int, day: int, hour: float, year: int = 0) -> float:
	return sky_sample("weather_code", month, day, hour, true, year)


## Showers, mm/h (the part of the precipitation that fell as showers).
## Forecast window only (0.0 in the archive, so it is not fetched).
func showers_mmh(month: int, day: int, hour: float, year: int = 0) -> float:
	var v := sky_sample("showers", month, day, hour, false, year)
	return maxf(v, 0.0) if is_finite(v) else NAN


## Total precipitation (mm) over the 24 whole hours ending at the given hour.
## Returns NAN if no precipitation data is loaded at all.
func rain_24h_mm(month: int, day: int, hour: float, year: int = 0) -> float:
	var total := 0.0
	var any_data := false
	var t0 := _abs_local_h(_year_or_sim(year), month, day, floorf(hour))
	for i in 24:
		# The middle of each hour, where the read is that hour's own sum.
		var d := _date_of_local_h(t0 - 0.5 - float(i))
		var v := _read("precipitation", int(d["month"]), int(d["day"]), float(d["hour"]), int(d["year"]))
		if not is_nan(v):
			total += v
			any_data = true
	return total if any_data else NAN


## ---------------------------------------------------------------------------
## Stochastic generated future weather
## ---------------------------------------------------------------------------

func is_generated_year(year: int) -> bool:
	return _generated.has(year)


func has_generated() -> bool:
	return not _generated.is_empty()


func generated_years() -> Array[int]:
	var out: Array[int] = []
	for yr_v in _generated.keys():
		out.append(int(yr_v))
	out.sort()
	return out


func is_generating() -> bool:
	return _gen_active


func clear_generated() -> void:
	data_rev += 1
	_generated.clear()
	_generated_yearbook.clear()
	_gen_years_done.clear()
	_gen_years_queue.clear()
	_gen_year_plan.clear()
	_gen_active = false
	_gen_working.clear()
	_gen_lat = NAN
	_gen_lon = NAN


## Everything made or being made for another place or world.
func _drop_generated() -> void:
	clear_generated()
	_pending_generation.clear()
	_training_load_active = false
	_training_load_queue.clear()
	_training_fetch_queue.clear()
	if _fetching_training and _http_training != null and is_instance_valid(_http_training):
		_http_training.cancel_request()
	_fetching_training = false
	_gen_world = ""


## Drop cached generated yearbook entries (all years, or a subset).
func invalidate_generated_yearbook(years: Array = []) -> void:
	if years.is_empty():
		_generated_yearbook.clear()
		return
	for yr_v in years:
		_generated_yearbook.erase(int(yr_v))


func has_generated_yearbook(year: int) -> bool:
	return _generated_yearbook.has(year)


func get_generated_yearbook(year: int) -> Dictionary:
	return _generated_yearbook.get(year, {}) as Dictionary


## Count record-breaking days for one month using hourly generated weather.
func count_generated_record_breaks_for_month(year: int, month: int) -> Dictionary:
	var empty := {"highs": 0, "lows": 0, "precip": 0}
	if not has_records() or not _generated.has(year):
		return empty
	var series: Dictionary = _generated[year] as Dictionary
	var temp: PackedFloat32Array = series.get("temperature_2m", PackedFloat32Array())
	if temp.is_empty():
		return empty
	var precip: PackedFloat32Array = series.get("precipitation", PackedFloat32Array())
	var get_rec_fn := func(m: int, d: int) -> Dictionary:
		return get_records(m, d)
	var covered_fn := func(m: int, d: int) -> bool:
		return _generated_day_fully_covered(year, m, d)
	return RecordBreakCounter.count_month_from_hourly(
		temp, precip, month, get_rec_fn, covered_fn)


## Sum 12 months of generated record-break counts for one calendar year.
func compute_generated_yearbook_for_year(year: int) -> Dictionary:
	var out := {"highs": 0, "lows": 0, "precip": 0, "source": "generated"}
	if not has_records() or not _generated.has(year):
		return out
	for month in range(1, 13):
		RecordBreakCounter.accumulate(out, count_generated_record_breaks_for_month(year, month))
	return out


func store_generated_yearbook(year: int, entry: Dictionary) -> void:
	var stored := entry.duplicate()
	stored["source"] = "generated"
	_generated_yearbook[year] = stored
	# TODO(weather-gen): persist generated yearbook to user:// alongside gen cache;
	# rebuild automatically when records_ready arrives after generation_complete.


## True when every hour of [param day] lies inside the generated span for [param year].
func _generated_day_fully_covered(year: int, month: int, day: int) -> bool:
	if not _generated.has(year):
		return false
	var plan: Vector2i = _gen_year_plan.get(year, Vector2i(1, 12))
	if month < plan.x or month > plan.y:
		return false
	if year > _gen_start_year:
		return true
	# First tranche year: only days at/after the forecast handoff.
	return _calendar_hoy(month, day, 0) >= _gen_effective_hoy


func training_years() -> Array[int]:
	var end_year := effective_year(_current_calendar_year())
	var out: Array[int] = []
	for i in range(TRAINING_YEAR_COUNT):
		out.append(end_year - TRAINING_YEAR_COUNT + 1 + i)
	return out


func is_fetching_training() -> bool:
	return _fetching_training


func is_loading_training() -> bool:
	return _training_load_active


func has_pending_generation() -> bool:
	return not _pending_generation.is_empty()


func has_training_archives(lat: float, lon: float) -> bool:
	if is_nan(_training_lat) or is_nan(_training_lon):
		return false
	if absf(lat - _training_lat) > COVERAGE_EPSILON_DEG \
			or absf(lon - _training_lon) > COVERAGE_EPSILON_DEG:
		return false
	for yr in training_years():
		if not _training_series.has(yr):
			return false
	return true


func request_training_archives(lat: float, lon: float, force_refresh: bool = false) -> void:
	var loc_changed := is_nan(_training_lat) \
		or absf(lat - _training_lat) > COVERAGE_EPSILON_DEG \
		or absf(lon - _training_lon) > COVERAGE_EPSILON_DEG

	if force_refresh or loc_changed:
		_training_series.clear()
		_training_load_active = false
		_training_load_queue.clear()
		_training_fetch_queue.clear()

	if not force_refresh and not loc_changed and has_training_archives(lat, lon):
		training_archives_ready.emit(lat, lon)
		_try_start_pending_generation()
		return

	_training_lat = lat
	_training_lon = lon
	_training_load_queue.clear()
	for yr in training_years():
		if force_refresh or not _training_series.has(yr):
			_training_load_queue.append(yr)
	_training_load_active = not _training_load_queue.is_empty()
	if _training_load_active:
		training_archives_progress.emit(_training_series.size(), TRAINING_YEAR_COUNT)
		return
	# All training years already resident — still emit so UI can show completion.
	training_archives_progress.emit(_training_series.size(), TRAINING_YEAR_COUNT)
	training_archives_ready.emit(lat, lon)
	_try_start_pending_generation()


## Load one training archive year per call (from disk cache or network queue).
## Returns true when the disk-load phase is finished (network fetch may continue).
func training_load_step() -> bool:
	if not _training_load_active or _training_load_queue.is_empty():
		_training_load_active = false
		if _training_fetch_queue.is_empty() and has_training_archives(_training_lat, _training_lon):
			training_archives_ready.emit(_training_lat, _training_lon)
			_try_start_pending_generation()
		elif not _training_fetch_queue.is_empty() and not _fetching_training:
			_dispatch_training_fetch()
		return true
	var yr := _training_load_queue[0]
	_training_load_queue.remove_at(0)
	var cached := _read_archive_series_from_cache(_training_lat, _training_lon, yr)
	if cached.is_empty():
		if not _training_fetch_queue.has(yr):
			_training_fetch_queue.append(yr)
	else:
		_training_series[yr] = cached
	training_archives_progress.emit(_training_series.size(), TRAINING_YEAR_COUNT)
	if _training_load_queue.is_empty():
		_training_load_active = false
		if _training_fetch_queue.is_empty():
			training_archives_ready.emit(_training_lat, _training_lon)
			_try_start_pending_generation()
		else:
			_dispatch_training_fetch()
	return _training_load_queue.is_empty()


func _read_archive_series_from_cache(lat: float, lon: float, year: int) -> Dictionary:
	var text := _read_cache_text(_cache_path(lat, lon, year))
	if text.is_empty():
		return {}
	return parse_archive_json_to_series(text)


func _ensure_http_training() -> void:
	if _http_training != null and is_instance_valid(_http_training):
		return
	_http_training = HTTPRequest.new()
	_http_training.timeout = 120.0
	add_child(_http_training)
	_http_training.request_completed.connect(_on_training_request_completed)


func _dispatch_training_fetch() -> void:
	if _fetching_training or _training_fetch_queue.is_empty():
		return
	_ensure_http_training()
	var year := _training_fetch_queue[0]
	var url := "%s?latitude=%.4f&longitude=%.4f&start_date=%d-01-01&end_date=%d-12-31&hourly=%s&timezone=auto" \
		% [ARCHIVE_URL, _training_lat, _training_lon, year, year, HOURLY_VARS]
	var err := ERR_UNAVAILABLE if SimkitMode.blocks("weather") else _http_training.request(url)
	if err != OK:
		training_fetch_failed.emit("HTTPRequest error %d" % err)
		return
	_fetching_training = true
	set_meta("pending_training", {"lat": _training_lat, "lon": _training_lon, "year": year})


func _on_training_request_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	_fetching_training = false
	var pending: Dictionary = get_meta("pending_training", {})
	var lat := float(pending.get("lat", 0.0))
	var lon := float(pending.get("lon", 0.0))
	var year := int(pending.get("year", 0))
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		training_fetch_failed.emit("training fetch failed (result %d, HTTP %d)" % [result, response_code])
		_training_fetch_queue.clear()
		_pending_generation.clear()
		return
	var text := stamp_fetch_time(body.get_string_from_utf8(), _now_unix())
	var series := parse_archive_json_to_series(text)
	if series.is_empty():
		training_fetch_failed.emit("unparseable training archive response")
		_training_fetch_queue.clear()
		_pending_generation.clear()
		return
	var f := FileAccess.open(_cache_path(lat, lon, year), FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
	_training_series[year] = series
	if not _training_fetch_queue.is_empty() and _training_fetch_queue[0] == year:
		_training_fetch_queue.remove_at(0)
	training_archives_progress.emit(_training_series.size(), TRAINING_YEAR_COUNT)
	if _training_fetch_queue.is_empty():
		training_archives_ready.emit(lat, lon)
		_try_start_pending_generation()
	else:
		_dispatch_training_fetch()


func _try_start_pending_generation() -> void:
	if _pending_generation.is_empty():
		return
	if not has_training_archives(_training_lat, _training_lon):
		return
	var p := _pending_generation.duplicate()
	_pending_generation.clear()
	var plan := _compute_gen_year_plan(
		int(Time.get_date_dict_from_system().year),
		clampi(int(Time.get_date_dict_from_system().month), 1, 12),
		int(p.get("num_years", 1)),
	)
	_gen_force_refresh = bool(p.get("force_refresh", true))
	_begin_generation_impl(
		int(p.get("seed", 0)),
		int(p.get("num_years", 1)),
		float(p.get("lat", 0.0)),
		float(p.get("lon", 0.0)),
		int(p.get("scenario", -1)),
		plan,
		int(p.get("engine_kind", _default_engine_kind)),
	)


## Begin incremental generation. When force_refresh is true (default), deletes
## any on-disk generated cache for this location/seed/scenario and rebuilds
## training + weather from scratch with progress signals.
func begin_generation(seed: int, num_years: int, lat: float, lon: float, scenario: int = -1,
		force_refresh: bool = true, engine_kind: int = -1) -> bool:
	if engine_kind < 0:
		engine_kind = _default_engine_kind
	engine_kind = clampi(engine_kind, 0, GenEngine.size() - 1)
	_gen_force_refresh = force_refresh
	_gen_world = WorldPaths.active_world_id()
	var today := Time.get_date_dict_from_system()
	var start_year := int(today.year)
	var start_month := clampi(int(today.month), 1, 12)
	var plan := _compute_gen_year_plan(start_year, start_month, num_years)

	if force_refresh:
		_generated.clear()
		invalidate_generated_yearbook()
		_purge_generated_caches(lat, lon, seed, scenario, engine_kind, plan)
		_training_series.clear()
		_training_lat = NAN

	request_training_archives(lat, lon, force_refresh)

	if is_loading_training() or is_fetching_training() or not has_training_archives(lat, lon):
		_pending_generation = {
			"seed": seed,
			"num_years": num_years,
			"lat": lat,
			"lon": lon,
			"scenario": scenario,
			"force_refresh": force_refresh,
			"engine_kind": engine_kind,
		}
		return false
	return _begin_generation_impl(seed, num_years, lat, lon, scenario, plan, engine_kind)


func _compute_gen_year_plan(start_year: int, start_month: int, num_years: int) -> Dictionary:
	var plan: Dictionary = {}
	plan[start_year] = Vector2i(start_month, 12)
	for i in range(1, maxi(1, num_years)):
		var yr := start_year + i
		plan[yr] = Vector2i(1, 12)
	return plan


func _purge_generated_caches(lat: float, lon: float, seed: int, scenario: int,
		engine_kind: int, plan: Dictionary) -> void:
	for yr_v in plan.keys():
		_delete_cache_file(_gen_cache_path_for(int(yr_v), lat, lon, seed, scenario, engine_kind))
	# Also remove stale blobs for the same site/seed/scenario/engine outside this plan.
	var prefix := "gen_%s_%s_%.2f_%.2f_%d_%d_" \
		% [GEN_CACHE_VERSION, _engine_tag(engine_kind), lat, lon, seed, scenario]
	var abs_dir := ProjectSettings.globalize_path(CACHE_DIR)
	if abs_dir.is_empty():
		return
	var dir := DirAccess.open(abs_dir)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if not dir.current_is_dir() and entry.begins_with(prefix) and entry.ends_with(".json"):
			_delete_cache_file("%s/%s" % [CACHE_DIR, entry])
		entry = dir.get_next()
	dir.list_dir_end()


func _begin_generation_impl(seed: int, num_years: int, lat: float, lon: float, scenario: int,
		plan: Dictionary = {}, engine_kind: int = -1) -> bool:
	if engine_kind < 0:
		engine_kind = _default_engine_kind
	_gen_engine_kind = clampi(engine_kind, 0, GenEngine.size() - 1)
	generation_training_started.emit()
	_gen_engine = _make_engine(_gen_engine_kind)
	# The engines learn by day of a 365-day year: drop Feb 29 from leap
	# archives or every later day of those years trains on the next one.
	var common := {}
	for yr in _training_series:
		common[yr] = to_common_year(_training_series[yr] as Dictionary)
	if not _gen_engine.train_from_multi_series(common):
		push_warning("WeatherService: failed to train %s engine from %d archive years" \
			% [_engine_tag(_gen_engine_kind), _training_series.size()])
		return false
	var today := Time.get_date_dict_from_system()
	_gen_seed = seed
	_gen_scenario = scenario
	_gen_lat = lat
	_gen_lon = lon
	_gen_engine.set_location(lat, lon)
	_gen_start_year = int(today.year)
	_gen_start_month = clampi(int(today.month), 1, 12)
	_gen_num_years = maxi(1, num_years)
	_recompute_gen_effective_hoy()
	_gen_year_plan = plan if not plan.is_empty() else _compute_gen_year_plan(
		_gen_start_year, _gen_start_month, _gen_num_years)
	_gen_years_done.clear()
	_gen_years_queue.clear()
	_gen_total_months = 0
	for yr_v in _gen_year_plan.keys():
		var span: Vector2i = _gen_year_plan[yr_v]
		_gen_total_months += span.y - span.x + 1
	_gen_months_done = 0
	for yr_v in _gen_year_plan.keys():
		var yr := int(yr_v)
		if _gen_force_refresh:
			_generated.erase(yr)
		elif _try_load_generated_cache(yr):
			_gen_years_done.append(yr)
			continue
		_gen_years_queue.append(yr)
	_gen_force_refresh = false
	if _gen_years_queue.is_empty():
		_gen_active = false
		_finish_generation()
		return true
	_gen_cur_year = _gen_years_queue[0]
	var year_span: Vector2i = _gen_year_plan[_gen_cur_year]
	_gen_cur_month = year_span.x
	_gen_working.clear()
	_configure_gen_engine_for_year(_gen_cur_year)
	_gen_engine.begin_year(_gen_seed, _gen_cur_year)
	_gen_active = true
	generation_progress.emit(_gen_cur_year, _gen_cur_month, 0.0)
	return true


## Generate one calendar month; call once per frame from UI.
func generation_step() -> Dictionary:
	if not _gen_active:
		return {"done": true, "year": 0, "month": 0, "frac": 1.0}
	if _gen_years_queue.is_empty():
		_gen_active = false
		_finish_generation()
		return {"done": true, "year": _gen_start_year, "month": 12, "frac": 1.0}

	var yr := _gen_cur_year
	var mo := _gen_cur_month
	var plan: Vector2i = _gen_year_plan.get(yr, Vector2i(1, 12))
	var cps := _get_climate_svc()
	var delta_fn := func(m: int) -> float:
		if cps != null and bool(cps.call("has_projection")):
			return float(cps.call("get_temp_delta", yr, m))
		return 0.0
	var precip_fn := func(m: int) -> float:
		if cps != null and bool(cps.call("has_projection")):
			return float(cps.call("get_precip_factor", yr, m))
		return 1.0

	_gen_engine.generate_month(mo, _gen_working, delta_fn, precip_fn)
	_gen_cur_month += 1
	_gen_months_done += 1
	var total_frac := float(_gen_months_done) / float(maxi(_gen_total_months, 1))
	generation_progress.emit(yr, mo, total_frac)

	if _gen_cur_month > plan.y:
		_commit_generated_year(yr)
		_gen_years_queue.erase(yr)
		_gen_years_done.append(yr)
		_gen_working.clear()
		if _gen_years_queue.is_empty():
			_gen_active = false
			_finish_generation()
			return {"done": true, "year": yr, "month": plan.y, "frac": 1.0}
		_gen_cur_year = _gen_years_queue[0]
		var next_plan: Vector2i = _gen_year_plan[_gen_cur_year]
		_gen_cur_month = next_plan.x
		_configure_gen_engine_for_year(_gen_cur_year)
		_gen_engine.begin_year(_gen_seed, _gen_cur_year)

	return {"done": false, "year": yr, "month": mo, "frac": total_frac}


func _configure_gen_engine_for_year(year: int) -> void:
	if _gen_engine == null:
		return
	if year == _gen_start_year:
		_gen_engine.set_effective_hoy(_gen_effective_hoy)
	else:
		_gen_engine.set_effective_hoy(0)


func _commit_generated_year(year: int) -> void:
	_generated[year] = _gen_working.duplicate(true)
	data_rev += 1
	_write_generated_cache(year, _gen_working)
	# Yearbook is rebuilt incrementally by the record book panel on generation_complete.
	_generated_yearbook.erase(year)


func _finish_generation() -> void:
	var years: Array = []
	for yr in _gen_years_done:
		years.append(yr)
	years.sort()
	generation_complete.emit(years)
	_resolve_main()
	if _main_node != null:
		_main_node.set("year", _gen_start_year)
	_sim_year = _gen_start_year


func _try_load_generated_cache(year: int) -> bool:
	var path := _gen_cache_path(year)
	var text := _read_cache_text(path)
	if text.is_empty():
		return false
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return false
	var d := parsed as Dictionary
	if int(d.get("seed", -1)) != _gen_seed:
		return false
	if int(d.get("scenario", -1)) != _gen_scenario:
		return false
	if int(d.get("engine", GenEngine.PARAMETRIC)) != _gen_engine_kind:
		return false
	if year == _gen_start_year:
		if int(d.get("start_month", 1)) != _gen_start_month:
			return false
		if int(d.get("effective_hoy", -1)) != _gen_effective_hoy:
			return false
	var series_v: Variant = d.get("series", null)
	if not (series_v is Dictionary):
		return false
	_generated[year] = StochasticWeatherGenerator.series_from_dict(series_v as Dictionary)
	data_rev += 1
	return true


func _write_generated_cache(year: int, series: Dictionary) -> void:
	var payload := {
		"seed": _gen_seed,
		"scenario": _gen_scenario,
		"engine": _gen_engine_kind,
		"lat": _gen_lat,
		"lon": _gen_lon,
		"year": year,
		"start_month": _gen_start_month if year == _gen_start_year else 1,
		"effective_hoy": _gen_effective_hoy if year == _gen_start_year else 0,
		"series": StochasticWeatherGenerator.series_to_dict(series),
	}
	var f := FileAccess.open(_gen_cache_path(year), FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(payload))
	f.close()


func _gen_cache_path(year: int) -> String:
	return _gen_cache_path_for(year, _gen_lat, _gen_lon, _gen_seed, _gen_scenario, _gen_engine_kind)


static func _gen_cache_path_for(year: int, lat: float, lon: float, seed: int, scenario: int,
		engine_kind: int = GenEngine.PARAMETRIC) -> String:
	return "%s/gen_%s_%s_%.2f_%.2f_%d_%d_%d.json" \
		% [CACHE_DIR, GEN_CACHE_VERSION, _engine_tag(engine_kind), lat, lon, seed, scenario, year]




## ---------------------------------------------------------------------------
## Phase 4: Temperature record book (1940-present daily max/min)
## ---------------------------------------------------------------------------

func request_records(lat: float, lon: float) -> void:
	_records_want_lat = lat
	_records_want_lon = lon
	# The record book is read off the site's daily climate record, which
	# ClimateArchive downloads a decade at a time (see that file for why the
	# old single 86-year request left the book empty).
	var ca := _climate_archive()
	if ca != null:
		_connect_climate_archive(ca)
		ca.call("request", lat, lon)
		_adopt_archive_records(lat, lon, false)
		return
	if _near(lat, lon, _records_lat, _records_lon) and has_records():
		_records_want_lat = NAN
		_records_want_lon = NAN
		records_ready.emit.call_deferred(lat, lon)
		return
	var cache_path := _records_cache_path(lat, lon)
	var text := _read_cache_text(cache_path)
	if not text.is_empty():
		if _load_records_cache(text, lat, lon):
			_records_want_lat = NAN
			_records_want_lon = NAN
			_records_no_data = false
			records_ready.emit.call_deferred(lat, lon)
			return
	_delete_cache_file(cache_path)
	if not _may_try("records"):
		return
	_try_fetch_records()


var _archive_connected := false
var _archive_rev := -1


func _climate_archive() -> Node:
	if not is_inside_tree():
		return null
	return get_node_or_null("/root/ClimateArchive")


func _connect_climate_archive(ca: Node) -> void:
	if _archive_connected:
		return
	_archive_connected = true
	ca.connect("chunk_ready", func(la: float, lo: float, _done: int, _total: int) -> void:
		_adopt_archive_records(la, lo, true))
	ca.connect("archive_failed", func(la: float, lo: float, reason: String) -> void:
		if is_finite(_records_want_lat) and _near(la, lo, _records_want_lat, _records_want_lon):
			records_failed.emit(la, lo, 0, reason))


## Rebuilds the per-calendar-day record book from the climate record when it
## has grown. Emits records_ready when there is a book for this place.
func _adopt_archive_records(lat: float, lon: float, announce: bool) -> void:
	var ca := _climate_archive()
	if ca == null or not is_finite(_records_want_lat) or not _near(lat, lon, _records_want_lat, _records_want_lon):
		return
	var cd: ClimateDaily = ca.call("daily_for", lat, lon)
	if cd == null or cd.size() == 0:
		return
	if cd.rev != _archive_rev or not _near(lat, lon, _records_lat, _records_lon):
		_archive_rev = cd.rev
		var book := ClimateStats.doy_records(cd)
		if book.is_empty():
			return
		_records = book
		_records_lat = lat
		_records_lon = lon
		_records_fetch_year = _current_calendar_year()
		_records_no_data = false
		announce = true
	if announce:
		records_ready.emit.call_deferred(lat, lon)


func _records_deferred_by_weather() -> bool:
	if _fetching or _fetching_forecast or _fetching_cy:
		return true
	if not is_inside_tree():
		return false
	var cps := _get_climate_svc()
	if cps != null and cps.has_method("is_fetching") and bool(cps.call("is_fetching")):
		return true
	return false


func _try_fetch_records() -> void:
	if _climate_archive() != null:
		return
	if not is_finite(_records_want_lat) or not is_finite(_records_want_lon):
		return
	var lat := _records_want_lat
	var lon := _records_want_lon
	if not _is_for_site(lat, lon):
		return
	if _fetching_records or has_records() or _records_no_data:
		return
	if not _may_try("records"):
		return
	if _records_deferred_by_weather():
		return
	_start_records_network_fetch(lat, lon)


func _start_records_network_fetch(lat: float, lon: float) -> void:
	_ensure_http_records()
	var end_year := effective_year(_current_calendar_year())
	var url := "%s?latitude=%.4f&longitude=%.4f&start_date=1940-01-01&end_date=%d-12-31&daily=%s&timezone=auto" \
		% [ARCHIVE_URL, lat, lon, end_year, RECORDS_DAILY_VARS]
	var err := ERR_UNAVAILABLE if SimkitMode.blocks("forecast") else _http_records.request(url)
	if err != OK:
		_fetching_records = false
		_note_failed("records")
		records_failed.emit(lat, lon, 0, "HTTPRequest error %d" % err)
		return
	_fetching_records = true
	set_meta("pending_records", {"lat": lat, "lon": lon})


func _on_records_request_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	_fetching_records = false
	var pending: Dictionary = get_meta("pending_records", {})
	var lat := float(pending.get("lat", 0.0))
	var lon := float(pending.get("lon", 0.0))
	if not _is_for_site(lat, lon):
		_try_fetch_records()
		return
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		push_warning("WeatherService: records fetch failed (result %d, HTTP %d)" % [result, response_code])
		_note_failed("records", response_code)
		records_failed.emit(lat, lon, response_code,
			"fetch failed (result %d, HTTP %d)" % [result, response_code])
		_try_fetch_records()
		return
	var text := body.get_string_from_utf8()
	if not parse_records_json(text, lat, lon):
		push_warning("WeatherService: unparseable records response")
		if text.is_empty() or _records_response_empty(text):
			_records_no_data = true
			_records_no_data_lat = lat
			_records_no_data_lon = lon
			_records_want_lat = NAN
			_records_want_lon = NAN
			_note_worked("records")
			records_failed.emit(lat, lon, response_code, "empty records response")
		else:
			_note_failed("records", response_code)
			records_failed.emit(lat, lon, response_code, "unparseable records response")
		_try_fetch_records()
		return
	_note_worked("records")
	_records_no_data = false
	_records_want_lat = NAN
	_records_want_lon = NAN
	# Persist cache.
	var cache_data := {
		"fetch_year": _current_calendar_year(),
		"records": _records,
	}
	var f := FileAccess.open(_records_cache_path(lat, lon), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(cache_data))
		f.close()
	records_ready.emit(lat, lon)
	_try_fetch_records()


## True when daily arrays parsed but held no rows (distinct from a transport failure).
func _records_response_empty(text: String) -> bool:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return false
	var daily: Dictionary = (parsed as Dictionary).get("daily", {}) as Dictionary
	if daily.is_empty():
		return true
	var times: Array = daily.get("time", []) as Array
	return times.is_empty()


## Panel / harness: "", "waiting", "fetching", "retry", or "no_data".
func records_book_status() -> String:
	var ca := _climate_archive()
	if ca != null:
		var pr: Dictionary = ca.call("progress")
		if bool(pr.get("complete", false)):
			return "" if has_records() else "no_data"
		if int(pr.get("total", 0)) == 0:
			return ""
		return "retry" if int(pr.get("fails", 0)) > 0 and float(pr.get("waiting_s", 0.0)) > 1.0 else "fetching"
	if has_records():
		return ""
	if _records_no_data and is_finite(_records_no_data_lat) \
			and _near(_records_no_data_lat, _records_no_data_lon, _site_lat, _site_lon):
		return "no_data"
	if not is_finite(_records_want_lat):
		return ""
	if not _near(_records_want_lat, _records_want_lon, _site_lat, _site_lon):
		return ""
	if _fetching_records:
		return "fetching"
	if not _may_try("records"):
		return "retry"
	if _records_deferred_by_weather():
		return "waiting"
	return "fetching"


func is_fetching_records() -> bool:
	return _fetching_records


## Build the per-day-of-year record book from an Open-Meteo daily response.
## Public and side-effect-contained so tests can feed canned JSON.
func parse_records_json(text: String, lat: float, lon: float) -> bool:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return false
	var daily: Dictionary = (parsed as Dictionary).get("daily", {}) as Dictionary
	if daily.is_empty():
		return false
	var times:  Array = daily.get("time", []) as Array
	var highs:  Array = daily.get("temperature_2m_max", []) as Array
	var lows:   Array = daily.get("temperature_2m_min", []) as Array
	var precips: Array = daily.get("precipitation_sum", []) as Array
	if times.is_empty() or highs.is_empty():
		return false
	var new_records: Dictionary = {}
	for i in times.size():
		var date_str := str(times[i])  # "YYYY-MM-DD"
		if date_str.length() < 10:
			continue
		var key  := date_str.substr(5, 5)   # "MM-DD"
		var year := int(date_str.substr(0, 4))
		var high_v:  Variant = highs[i]   if i < highs.size()   else null
		var low_v:   Variant = lows[i]    if i < lows.size()    else null
		var prec_v:  Variant = precips[i] if i < precips.size() else null
		var high_f  := float(high_v)  if (high_v  is float or high_v  is int) else NAN
		var low_f   := float(low_v)   if (low_v   is float or low_v   is int) else NAN
		var prec_f  := float(prec_v)  if (prec_v  is float or prec_v  is int) else NAN
		var existing: Dictionary = new_records.get(key, {}) as Dictionary
		if not is_nan(high_f):
			if existing.is_empty() or high_f > float(existing.get("high", -1e9)):
				existing["high"]      = high_f
				existing["high_year"] = year
		if not is_nan(low_f):
			if existing.is_empty() or low_f < float(existing.get("low", 1e9)):
				existing["low"]      = low_f
				existing["low_year"] = year
		if not is_nan(prec_f) and prec_f > 0.0:
			if existing.is_empty() or prec_f > float(existing.get("precip", -1.0)):
				existing["precip"]      = prec_f
				existing["precip_year"] = year
		if not existing.is_empty():
			new_records[key] = existing
	if new_records.is_empty():
		return false
	_records = new_records
	_records_lat = lat
	_records_lon = lon
	_records_fetch_year = _current_calendar_year()
	return true


func _load_records_cache(text: String, lat: float, lon: float) -> bool:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return false
	var d := parsed as Dictionary
	if int(d.get("fetch_year", 0)) < _current_calendar_year():
		return false  # stale — current year still accumulating
	var recs: Variant = d.get("records", null)
	if not (recs is Dictionary) or (recs as Dictionary).is_empty():
		return false
	_records = recs as Dictionary
	_records_lat = lat
	_records_lon = lon
	_records_fetch_year = int(d.get("fetch_year", 0))
	return true


## Returns { "high": float, "high_year": int, "low": float, "low_year": int,
##           "precip": float, "precip_year": int }
## for the given calendar day, or an empty Dictionary if records are not loaded.
func get_records(month: int, day: int) -> Dictionary:
	var key := "%02d-%02d" % [month, day]
	return _records.get(key, {}) as Dictionary


func has_records() -> bool:
	return not _records.is_empty()


## Aggregate how many all-time records each year holds from the loaded record book.
## Returns { year(int): { "highs": int, "lows": int, "precip": int } }.
## Zero-cost (no fetch); call after has_records() == true.
func compute_yearbook() -> Dictionary:
	var book: Dictionary = {}
	for md_key in _records.keys():
		var rec: Dictionary = _records[md_key] as Dictionary
		var hy := int(rec.get("high_year",  0))
		var ly := int(rec.get("low_year",   0))
		var py := int(rec.get("precip_year", 0))
		if hy > 0:
			if not book.has(hy):
				book[hy] = {"highs": 0, "lows": 0, "precip": 0}
			book[hy]["highs"] = int(book[hy]["highs"]) + 1
		if ly > 0:
			if not book.has(ly):
				book[ly] = {"highs": 0, "lows": 0, "precip": 0}
			book[ly]["lows"] = int(book[ly]["lows"]) + 1
		if py > 0:
			if not book.has(py):
				book[py] = {"highs": 0, "lows": 0, "precip": 0}
			book[py]["precip"] = int(book[py]["precip"]) + 1
	return book


## Returns sorted MM-DD string lists of the records held by the given year.
## { "highs": Array[String], "lows": Array[String], "precip": Array[String] }
func get_record_dates_for_year(year: int) -> Dictionary:
	var result: Dictionary = { "highs": [], "lows": [], "precip": [] }
	for md_key in _records.keys():
		var rec: Dictionary = _records[md_key] as Dictionary
		if int(rec.get("high_year",  0)) == year:
			result["highs"].append(str(md_key))
		if int(rec.get("low_year",   0)) == year:
			result["lows"].append(str(md_key))
		if int(rec.get("precip_year", 0)) == year:
			result["precip"].append(str(md_key))
	result["highs"].sort()
	result["lows"].sort()
	result["precip"].sort()
	return result


static func _records_cache_path(lat: float, lon: float) -> String:
	return "%s/records_%s_%.4f_%.4f.json" % [CACHE_DIR, RECORDS_CACHE_VERSION, lat, lon]


## 12 monthly precipitation totals normalized to mean 1.0 — drop-in flow
## multipliers for HydroSource/HydroConfig. Empty array when unavailable.
## Total precipitation (mm) summed per calendar month over the cached year, or []
## when no precipitation series is loaded (offline).
func monthly_precip_mm() -> Array[float]:
	var arr: PackedFloat32Array = _series.get("precipitation", PackedFloat32Array())
	if arr.is_empty():
		return []
	var sums: Array[float] = []
	sums.resize(12)
	sums.fill(0.0)
	var leap := is_leap_layout(arr.size())
	for m in 12:
		var start := day_of_year0(m + 1, 1, leap) * 24
		var end := (day_of_year0(m + 2, 1, leap) * 24) if m < 11 else arr.size()
		end = mini(end, arr.size())
		for i in range(start, end):
			var v := arr[i]
			if not is_nan(v):
				sums[m] += v
	return sums


## Mean air temperature (°C) per calendar month over the cached year, or []
## when no temperature series is loaded. Feeds the ground-temperature model
## under earth-sheltered structures (EarthTemperature).
func monthly_mean_temp_c() -> Array[float]:
	var arr: PackedFloat32Array = _series.get("temperature_2m", PackedFloat32Array())
	if arr.is_empty():
		return []
	var out: Array[float] = []
	var leap := is_leap_layout(arr.size())
	for m in 12:
		var start := day_of_year0(m + 1, 1, leap) * 24
		var end := mini((day_of_year0(m + 2, 1, leap) * 24) if m < 11 else arr.size(), arr.size())
		var sum := 0.0
		var n := 0
		for i in range(start, end):
			if not is_nan(arr[i]):
				sum += arr[i]
				n += 1
		out.append(sum / float(n) if n > 0 else NAN)
	return out


func monthly_precip_multipliers() -> Array[float]:
	var sums := monthly_precip_mm()
	if sums.is_empty():
		return []
	var total := 0.0
	for s in sums:
		total += s
	if total <= 0.0:
		return []
	var mean := total / 12.0
	var mults: Array[float] = []
	for s in sums:
		mults.append(s / mean)
	return mults
