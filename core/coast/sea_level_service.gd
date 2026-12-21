class_name SeaLevelService
extends Node

## The sea at a coastal world (F-005 Phase 1 + 1b). A child of TerrainLoader
## ("Coast", `TerrainLoader.coast()`), made the first time the loader asks.
##
##  - THE LEVEL is a TwlModel: a PURE FUNCTION OF THE SIM CLOCK, so the sea
##    scrubs backwards, time-lapses and has a timeline lane. Its tide comes
##    from the nearest NOAA CO-OPS station within 50 km (harmonic
##    constituents + tidal datums, measured), else from Open-Meteo Marine's
##    sea level fitted to harmonics (modelled), else no tide (MSL).
##  - THE DATUM: a CO-OPS tide is about the station's MSL. Put on the DEM's
##    datum with MSL − NAVD88 where the hi-res DEM is USGS 3DEP (NAVD88); 0
##    for the global DEMs (EGM ≈ MSL, "estimated"). The loader's detail
##    vertical offset is added, because the drawn ground is raw + that offset.
##  - THE PLANE is one flat mesh over the whole map at the level, masked by
##    LakeSpill's reach mask over the edited ground near the site (water only
##    where a path from the ocean stays under the level) and by the coarse
##    ocean mask beyond it (never level-dependent).
##  - THE SEABED (OceanMask.seabed, applied by the loader's compose) puts a
##    Dean profile under a DEM's flat sea, blended into the Terrarium depths
##    this service fetches once and caches — used from the next load.
##
## The world's choice rides world.json `terrain_imagery.coast` (CoastRecord).

signal changed

const TIDE_DIR := "user://terrain_cache/tides"
const BATHY_DIR := "user://terrain_cache/coast"
const STATIONS_PATH := TIDE_DIR + "/coops_stations_v1.json"
const STATIONS_MAX_AGE_S := 30 * 86400
const STATION_MAX_AGE_S := 180 * 86400
const MARINE_MAX_AGE_S := 86400
const HTTP_TIMEOUT_S := 45.0
const BATHY_N := 256
const SPILL_CELL_M := 8.0
const SPILL_MAX_HALF_M := 4500.0
const SPILL_FRAME_MS := 4.0
## How far above MHHW the vegetation keeps off (beach).
const SHORE_MARGIN_M := 0.5
## By path, not the autoload names, so this file compiles under --script.
const _IMAGERY := preload("res://core/terrain/imagery_service.gd")
const _ES := preload("res://core/terrain/elevation_service.gd")
const _SHADER := preload("res://core/coast/ocean_surface.gdshader")

var _loader: Node = null
var _lat := 0.0
var _lon := 0.0
var _rec: Dictionary = {}

var _model: TwlModel = TwlModel.blank()
var _source := "none"           # what the model uses: coops | openmeteo | none
var _station: Dictionary = {}
var _harcon: Array = []
var _datums: Dictionary = {}
var _fit: Dictionary = {}
var _status := "idle"           # idle | loading | ready | failed
var _note := ""
var _shift_m := 0.0             # datum term (m)
var _tier := "none"
var _navd88 := false
var _levels: Dictionary = {}    # mhhw / mllw / msl in the DEM datum (m)

var _coarse: Dictionary = {}    # loader's {seeds (R8 bytes), n, half, sea, flat, seabed}
var _plane: MeshInstance3D = null
var _level_m := NAN             # DEM datum, the clock's instant
var _tick := 0.0
var _seen_footing := -1

var _spill_gen := 0
var _spill_n := 0
var _spill_half := 0.0
var _spill_h := PackedFloat32Array()
var _spill_row := -1
var _spill_task := -1
var _spill: PackedFloat32Array = PackedFloat32Array()
var _spill_ready := false
var _reflood_at := -1.0

var _http: HTTPRequest = null
var _queue: Array = []
var _busy := false
var _bathy_status := "idle"

# Storm surge (Phase 3): one hourly series a calendar year (UTC), NAN where
# nothing is known. year -> {v, obs, ib, at (unix)}.
const SURGE_KEEP_YEARS := 3
## Sea-level rise (Phase 5): the gauge's trend and NOAA's scenarios there.
const TRENDS_PATH := TIDE_DIR + "/coops_sealvltrends_v1.json"
const SLR_MAX_AGE_S := 180 * 86400
var _trend: Dictionary = {}     # {mm_yr, err_mm_yr, start_year, end_year, name}
var _noaa: Dictionary = {}      # SeaLevelScenarios.parse_noaa
var _slr_for := ""              # the station the two above belong to
var _slr_busy := false
var _slr_checked := ""          # station fetched or checked this session
const SURGE_REFRESH_S := 6 * 3600
const SURGE_CHECK_S := 2.0
var _surge: Dictionary = {}
var _surge_busy: Dictionary = {}
var _floods: Dictionary = {}    # minor / moderate / major about MSL, source
var _surge_acc := 0.0
var _flooded: Array = []        # [{id, label, depth}] props in seawater now
var _flood_gen := 0

# Waves (Phase 2): the sea state by UTC year (Open-Meteo Marine), turned into
# Gerstner components on a ring mesh round the camera. year -> {t0, v, at}.
const WAVE_RING_R := 1000.0
const WAVE_RINGS := 110
const WAVE_SEGS := 160
const WAVE_RING_R0 := 0.6
## The surf's clock is the cosmetic one (SimFxRate: still when paused, faster
## when sped up but capped): at the game's usual 36× a 10 s swell would pass
## in a quarter second.
const WAVE_CLOCK_CAP := 3.0
const WAVE_REFRESH_S := 6 * 3600
var _waves: Dictionary = {}
var _waves_busy: Dictionary = {}
var _wave_fail: Dictionary = {}   # year -> {n, at, why}: asked for again later, not every check
var _wave_comps: Array = []
var _wave_state: Dictionary = {}
var _wave_sig := ""
var _wave_t := 0.0
var _wave_acc := 0.0
var _ring: MeshInstance3D = null
var _spill_ground := PackedFloat32Array()
static var _ring_mesh: ArrayMesh = null


func setup(loader: Node, lat: float, lon: float, rec: Dictionary) -> void:
	_loader = loader
	_lat = lat
	_lon = lon
	_rec = CoastRecord.normalize(rec)
	_load_cached_tide()


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.timeout = HTTP_TIMEOUT_S
	add_child(_http)
	_http.request_completed.connect(_on_http_done)
	process_mode = Node.PROCESS_MODE_ALWAYS


func record() -> Dictionary:
	return CoastRecord.sparse(_rec)


# ---------------------------------------------------------------- the switch

## On: the record's choice, else wherever the map has sea.
func enabled() -> bool:
	if _rec.has("on"):
		return bool(_rec["on"])
	return sea_found()


func sea_found() -> bool:
	return bool(_coarse.get("sea", false)) or (_source != "none" and _status == "ready")


func set_enabled(on: bool) -> void:
	_rec["on"] = on
	if on:
		ensure_tide()
	_rebuild_plane()
	_notify_loader()
	changed.emit()


func seabed_enabled() -> bool:
	return bool(_rec.get("seabed", true))


func set_seabed(on: bool) -> void:
	_rec["seabed"] = on
	changed.emit()


func source_choice() -> String:
	return str(_rec.get("source", "auto"))


func set_source(src: String) -> void:
	_rec = CoastRecord.normalize(_rec.merged({"source": src}, true))
	_status = "idle"
	_source = "none"
	_harcon = []
	_fit = {}
	_load_cached_tide()
	ensure_tide()
	_rebuild_model()
	changed.emit()


func calibration_m() -> float:
	return float(_rec.get("calibration_m", 0.0))


func set_calibration_m(m: float) -> void:
	_rec["calibration_m"] = clampf(m, -5.0, 5.0)
	_rebuild_model()
	changed.emit()


## Calibrate so MHHW sits at the ground under world (x, z): the player
## clicked the wet/dry line on a high-tide photo.
func calibrate_high_tide_at(x: float, z: float) -> void:
	if _loader == null or is_nan(float(_levels.get("mhhw", NAN))):
		return
	var g := float(_loader.call("_ground_height_at", x, z)) + _center_elev()
	set_calibration_m(calibration_m() + g - float(_levels["mhhw"]))


# --------------------------------------------------------------- the loader

## Called by the loader's compose with what the coarse grid found:
## {seeds (R8 bytes 255 = ocean), n, half, sea, flat, seabed (applied)}.
func set_coarse(info: Dictionary) -> void:
	var was := sea_found()
	_coarse = info
	if sea_found() and not was:
		ensure_tide()
		ensure_bathy()
	_rebuild_model()


## The still bodies WaterBuilder draws: tidal ones (bays, estuaries, lagoons)
## are the sea's while the sea plane stands in for them.
func filter_still(still: Array) -> Array:
	if not active():
		_free_plane()
		return still
	var out: Array = []
	for it_v in still:
		if it_v is Dictionary and is_tidal_body(it_v):
			continue
		out.append(it_v)
	var rev := int(_loader.get("_footing_rev")) if _loader != null else 0
	if _plane == null or not is_instance_valid(_plane) or rev != _seen_footing:
		_seen_footing = rev
		_rebuild_plane()
	return out


static func is_tidal_body(it: Dictionary) -> bool:
	if bool(it.get("user", false)):
		return false
	var tags: Dictionary = it.get("tags", {}) if it.get("tags", {}) is Dictionary else {}
	var nat := str(tags.get("natural", ""))
	var wat := str(tags.get("water", ""))
	if nat in ["bay", "strait", "sea", "coastline"] or wat in ["bay", "lagoon", "tidal", "estuary", "sea"]:
		return true
	return str(tags.get("tidal", "")) == "yes" or str(it.get("kind", "")) in ["bay", "strait"]


## The ground under the sea changed (an earthworks commit, a sculpt): flood
## again once things settle.
func terrain_changed() -> void:
	if _plane != null:
		_reflood_at = Time.get_ticks_msec() / 1000.0 + 2.0


func _notify_loader() -> void:
	if _loader != null and _loader.has_method("_attach_water"):
		_loader.call("_attach_water")


# ----------------------------------------------------------------- the tide

func _clock() -> Object:
	var main: Node = _loader.get("_main") if _loader != null else null
	return main.get("clock") if main != null else null


func _abs_now() -> float:
	var main: Node = _loader.get("_main") if _loader != null else null
	if main != null and main.has_method("get_absolute_hours"):
		return float(main.call("get_absolute_hours"))
	return 0.0


func _cache_age_ok(p: String, max_age: float) -> bool:
	return FileAccess.file_exists(p) and Time.get_unix_time_from_system() - float(FileAccess.get_modified_time(p)) < max_age


func _station_path(id: String, what: String) -> String:
	return "%s/coops_%s_%s.json" % [TIDE_DIR, id, what]


func _marine_path() -> String:
	return "%s/marine_%s_%s.json" % [TIDE_DIR, CoordToken.token(_lat), CoordToken.token(_lon)]


## What is on disk, whatever its age (offline works from it).
func _load_cached_tide() -> void:
	var src := source_choice()
	if src == "none":
		return
	if src in ["auto", "coops"]:
		var st := _pick_cached_station()
		if not st.is_empty():
			var h := CoopsApi.parse_harcon(_read(_station_path(str(st["id"]), "harcon")))
			var d := CoopsApi.parse_datums(_read(_station_path(str(st["id"]), "datums")))
			if not h.is_empty():
				_station = st
				_harcon = h
				_datums = d
				_source = "coops"
				_status = "ready"
				_note = ""
				_load_cached_slr(str(st["id"]))
				return
	if src in ["auto", "openmeteo"] and FileAccess.file_exists(_marine_path()):
		if _use_marine(_read(_marine_path())):
			return


func _pick_cached_station() -> Dictionary:
	if not FileAccess.file_exists(STATIONS_PATH):
		return {}
	var list := CoopsApi.parse_stations(_read(STATIONS_PATH))
	var want := str(_rec.get("station_id", ""))
	if not want.is_empty():
		for s_v in list:
			if str((s_v as Dictionary)["id"]) == want:
				var s: Dictionary = (s_v as Dictionary).duplicate()
				s["km"] = LakeGauge.distance_km(_lat, _lon, float(s["lat"]), float(s["lon"]))
				return s
	return CoopsApi.pick_station(list, _lat, _lon)


func _read(p: String) -> String:
	return FileAccess.get_file_as_string(p) if FileAccess.file_exists(p) else ""


func _write(p: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(p.get_base_dir()))
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f != null:
		f.store_string(text)


## Fetch what is missing or stale (one request at a time).
func ensure_tide() -> void:
	if _status == "loading" or not enabled() and _rec.has("on"):
		return
	var src := source_choice()
	if src == "none":
		_status = "ready"
		_source = "none"
		_note = "No tide: the sea stands at mean sea level."
		_rebuild_model()
		return
	if _source == "coops" and _status == "ready" and _cache_age_ok(_station_path(str(_station.get("id", "")), "harcon"), STATION_MAX_AGE_S):
		return
	if _source == "openmeteo" and _status == "ready" and _cache_age_ok(_marine_path(), MARINE_MAX_AGE_S):
		return
	_status = "loading"
	if src in ["auto", "coops"]:
		_note = "Looking for a NOAA tide station near this site…"
		changed.emit()
		if _cache_age_ok(STATIONS_PATH, STATIONS_MAX_AGE_S):
			_with_stations(_read(STATIONS_PATH))
			return
		_fetch(CoopsApi.STATIONS_URL, func(ok: bool, code: int, body: PackedByteArray) -> void:
			var text := body.get_string_from_utf8()
			if ok and code == 200 and not CoopsApi.parse_stations(text).is_empty():
				_write(STATIONS_PATH, text)
			else:
				text = _read(STATIONS_PATH)   # an older list still works offline
			_with_stations(text))
		return
	_fetch_marine()


func _with_stations(text: String) -> void:
	var list := CoopsApi.parse_stations(text)
	var st := {}
	var want := str(_rec.get("station_id", ""))
	if not want.is_empty():
		for s_v in list:
			if str((s_v as Dictionary)["id"]) == want:
				st = (s_v as Dictionary).duplicate()
				st["km"] = LakeGauge.distance_km(_lat, _lon, float(st["lat"]), float(st["lon"]))
	if st.is_empty():
		st = CoopsApi.pick_station(list, _lat, _lon)
	if st.is_empty():
		if source_choice() == "coops":
			_fail(I18n.f("no NOAA tide station within {km} km", {"km": "%d" % int(CoopsApi.MAX_STATION_KM)}))
			return
		_fetch_marine()
		return
	var id := str(st["id"])
	if _cache_age_ok(_station_path(id, "harcon"), STATION_MAX_AGE_S) and _cache_age_ok(_station_path(id, "datums"), STATION_MAX_AGE_S):
		_use_station(st, _read(_station_path(id, "harcon")), _read(_station_path(id, "datums")))
		return
	_note = I18n.f("Reading {name}'s tide constituents…", {"name": str(st.get("name", id))})
	changed.emit()
	_fetch(CoopsApi.harcon_url(id), func(ok: bool, code: int, body: PackedByteArray) -> void:
		var htext := body.get_string_from_utf8() if ok and code == 200 else ""
		if CoopsApi.parse_harcon(htext).is_empty():
			htext = _read(_station_path(id, "harcon"))
		else:
			_write(_station_path(id, "harcon"), htext)
		_fetch(CoopsApi.datums_url(id), func(ok2: bool, code2: int, body2: PackedByteArray) -> void:
			var dtext := body2.get_string_from_utf8() if ok2 and code2 == 200 else ""
			if not bool(CoopsApi.parse_datums(dtext).get("ok", false)):
				dtext = _read(_station_path(id, "datums"))
			else:
				_write(_station_path(id, "datums"), dtext)
			_use_station(st, htext, dtext)))


func _use_station(st: Dictionary, htext: String, dtext: String) -> void:
	var h := CoopsApi.parse_harcon(htext)
	if h.is_empty():
		var why := CoopsApi.parse_error(htext)
		if source_choice() == "auto":
			_fetch_marine()
			return
		_fail(I18n.f("{name}'s constituents could not be read ({why})", {"name": str(st.get("name", "")), "why": why}))
		return
	if str(_station.get("id", "")) != str(st.get("id", "")):
		_surge.clear()
		_floods = {}
	_station = st
	_harcon = h
	_datums = CoopsApi.parse_datums(dtext)
	_source = "coops"
	_ensure_floods()
	_status = "ready"
	_note = ""
	print("SeaLevelService: tide from CO-OPS %s %s (%.1f km), %d constituents, MSL−NAVD88 %s" % [
		str(st["id"]), str(st.get("name", "")), float(st.get("km", 0.0)), h.size(),
		"%.3f m" % CoopsApi.datum_shift(_datums) if not is_nan(CoopsApi.datum_shift(_datums)) else "not tied"])
	if _slr_for != str(st["id"]):
		_load_cached_slr(str(st["id"]))
	_rebuild_model()
	changed.emit()
	_ensure_slr()


func _fetch_marine() -> void:
	if _cache_age_ok(_marine_path(), MARINE_MAX_AGE_S) and _use_marine(_read(_marine_path())):
		_rebuild_model()
		changed.emit()
		return
	_note = "Reading the Open-Meteo marine sea level for this coast…"
	changed.emit()
	_fetch(MarineApi.url(_lat, _lon), func(ok: bool, code: int, body: PackedByteArray) -> void:
		var text := body.get_string_from_utf8() if ok and code == 200 else ""
		if bool(MarineApi.parse(text).get("ok", false)):
			_write(_marine_path(), text)
		else:
			text = _read(_marine_path())
		if not _use_marine(text):
			_fail(str(MarineApi.parse(text).get("reason", "no marine sea level")) if not text.is_empty()
				else "no tide station near and the marine model did not answer")
			return
		_rebuild_model()
		changed.emit())


func _use_marine(text: String) -> bool:
	var m := MarineApi.parse(text)
	if not bool(m.get("ok", false)):
		return false
	var v: PackedFloat64Array = m["v"]
	var t := PackedFloat64Array()
	t.resize(v.size())
	for i in v.size():
		t[i] = float(m["t0"]) + float(i) * float(m["step_h"])
	var f := TideHarmonics.fit(t, v)
	if not bool(f.get("ok", false)):
		return false
	_fit = f
	_harcon = f["harcon"]
	_datums = {}
	_station = {}
	if _source != "openmeteo":
		_surge.clear()
	_floods = {}
	_source = "openmeteo"
	_status = "ready"
	_note = ""
	print("SeaLevelService: tide fitted to Open-Meteo marine sea level (%d hours, fit RMS %.2f m)" % [
		int(f["n"]), float(f["rms"])])
	return true


func _fail(why: String) -> void:
	push_warning("SeaLevelService: " + why)
	_status = "failed"
	_note = why
	_source = "none"
	_rebuild_model()
	changed.emit()


## Rebuild the TwlModel from what is known; then the plane's level.
func _rebuild_model() -> void:
	var m := TwlModel.new()
	var clk := _clock()
	if clk != null:
		m.zone_meridian_deg = float(clk.call("zone_meridian_deg"))
		m.dst_rule = "us" if bool(clk.get("auto_dst")) else "none"
	else:
		m.zone_meridian_deg = round(_lon / 15.0) * 15.0
	var voff := float(_loader.get("_detail_vertical_offset")) if _loader != null else 0.0
	_navd88 = _dem_is_navd88()
	var shift := 0.0
	var tier := "estimated"
	if _source == "coops":
		var s := CoopsApi.datum_shift(_datums)
		if _navd88 and not is_nan(s):
			shift = s
			tier = "measured"
	m.datum_name = "NAVD88" if _navd88 else "EGM≈MSL"
	_shift_m = shift + voff
	_tier = tier
	if not sea_found() or (_rec.has("on") and not bool(_rec["on"])):
		_model = TwlModel.blank()
		_levels = {}
		changed.emit()
		return
	m.add(TwlModel.term_datum(_shift_m, tier))
	if not _harcon.is_empty() and _source != "none":
		m.add(TwlModel.term_harmonic(_harcon, "measured" if _source == "coops" else "modelled",
			"Tide (NOAA %s)" % str(_station.get("id", "")) if _source == "coops" else "Tide (marine model)"))
	if absf(calibration_m()) > 1e-6:
		m.add(TwlModel.term_offset(calibration_m()))
	var curve := slr_curve()
	if _trend_on():
		m.add(TwlModel.term_trend(float(_trend["mm_yr"]), SeaLevelScenarios.TREND_EPOCH, "measured",
			SeaLevelScenarios.HANDOFF_YEAR if not curve.is_empty() else INF))
	if not curve.is_empty():
		m.add(TwlModel.term_scenario(curve["years"], curve["med"], SeaLevelScenarios.HANDOFF_YEAR,
			"modelled" if str(curve["source"]) == "noaa" else "simplified", str(curve["label"])))
	if slr_year() > 0:
		m.msl_year = float(slr_year()) + 0.5
	if surge_enabled() and _source != "none":
		var years := _surge.keys()
		years.sort()
		for y_v in years:
			var sy: Dictionary = _surge[y_v]
			m.add(TwlModel.term_series(CoastSurge.year_t0(int(y_v)), 1.0, surge_less_rise(m, int(y_v), sy),
				"surge_%d" % int(y_v), "measured" if int(sy["obs"]) > 0 else "simplified",
				"Surge (NOAA observed)" if int(sy["obs"]) > 0 else "Surge (air pressure)"))
	_attach_storm(m)
	_model = m
	var mhhw := CoopsApi.datum_about_msl(_datums, "MHHW")
	var mllw := CoopsApi.datum_about_msl(_datums, "MLLW")
	if is_nan(mhhw) and not _harcon.is_empty():
		# No published datums: the amplitude sum is the spring range bound.
		var amp := 0.0
		for r_v in _harcon:
			if str((r_v as Dictionary)["name"]) in ["M2", "S2", "K1", "O1"]:
				amp += float((r_v as Dictionary)["amplitude"])
		mhhw = amp * 0.9
		mllw = -amp * 0.9
	var base := _shift_m + calibration_m()
	_levels = {"msl": base, "mhhw": base + (mhhw if not is_nan(mhhw) else 0.0),
		"mllw": base + (mllw if not is_nan(mllw) else 0.0)}
	var fl := _floods if not _floods.is_empty() else CoastSurge.complete({}, mhhw)
	for b in ["minor", "moderate", "major"]:
		_levels[b] = base + float(fl[b])
	_levels["flood_source"] = str(fl.get("source", "estimated"))
	_apply_level(true)
	var ew := get_node_or_null("/root/ExtremeWeather")
	if ew != null and ew.has_method("invalidate"):
		ew.call("invalidate")


func _dem_is_navd88() -> bool:
	if _loader == null:
		return false
	var dh := float(_loader.get("_detail_half_extent"))
	var src := str(_ES.cached_dem_source(_lat, _lon, "detail", dh))
	return src.begins_with("opentopo_usgs")


func active() -> bool:
	return enabled() and not _model.is_blank() and bool(_coarse.get("sea", false))


func model() -> TwlModel:
	return _model


## The level (m, DEM datum) at the clock's instant; NAN without a sea.
func level_now() -> float:
	return _level_m


func level_at(abs_h: float) -> float:
	return _drawn(_model.level_at(abs_h))


func breakdown_now() -> Dictionary:
	var b := _model.breakdown_at(_abs_now())
	b["drawn"] = _drawn(float(b.get("total", NAN)))
	return b


func levels() -> Dictionary:
	return _levels


## The level the plane can show: never under a DEM flat sea left without a
## seabed (there is no ground below it to draw).
func _drawn(lv: float) -> float:
	if is_nan(lv):
		return NAN
	if bool(_coarse.get("flat", false)) and not bool(_coarse.get("seabed", false)):
		return maxf(lv, float(_loader.get("_detail_vertical_offset")) + 0.02 if _loader != null else 0.02)
	return lv


## High and low waters between now and `hours` ahead: [{abs_h, m, high}].
func next_extrema(hours: float = 26.0) -> Array:
	var out: Array = []
	var t := _model.term("tide")
	if t.is_empty():
		return out
	var now := _abs_now()
	var tu0 := _model.to_utc(now)
	for e_v in TideHarmonics.extrema(t["prep"], tu0, tu0 + hours, 0.1):
		var e: Dictionary = e_v
		var local := TwlModel.local_abs_h(float(e["t"]), _model.zone_meridian_deg, _model.dst_rule)
		out.append({"abs_h": local, "m": _model.level_at(local), "high": bool(e["high"])})
	return out


func status() -> Dictionary:
	return {"status": _status, "note": _note, "source": _source, "station": _station,
		"tier": _model.tier(), "datum": _model.datum_name, "shift_m": _shift_m,
		"navd88": _navd88, "levels": _levels, "fit_rms": float(_fit.get("rms", NAN)),
		"sea": bool(_coarse.get("sea", false)), "seabed": bool(_coarse.get("seabed", false)),
		"seabed_tier": str(_coarse.get("seabed_tier", "none")), "bathy": _bathy_status,
		"spill_ready": _spill_ready, "level_m": _level_m, "active": active(),
		"surge": surge_status(), "flooded": _flooded.size(), "waves": waves_status(),
		"slr": slr_status()}


func signature() -> String:
	return _model.signature() + "|%s|%d" % [str(active()), _spill_n if _spill_ready else -1]


# --------------------------------------------------------- sea-level rise

func trend_enabled() -> bool:
	return bool(_rec.get("trend", true))


func set_trend(on: bool) -> void:
	_rec = CoastRecord.normalize(_rec.merged({"trend": on}, true))
	_rebuild_model()
	changed.emit()


func slr_choice() -> String:
	return str(_rec.get("slr", ""))


func set_slr(id: String) -> void:
	_rec = CoastRecord.normalize(_rec.merged({"slr": id}, true))
	_rebuild_model()
	changed.emit()


## 0 = the clock's year; else the year the sea is shown at.
func slr_year() -> int:
	return int(_rec.get("slr_year", 0))


func set_slr_year(y: int) -> void:
	_rec = CoastRecord.normalize(_rec.merged({"slr_year": y}, true))
	_rebuild_model()
	changed.emit()


func _noaa_here() -> Dictionary:
	return _noaa if _slr_for == str(_station.get("id", "-")) else {}


func slr_options() -> Array:
	return SeaLevelScenarios.options(_noaa_here())


## The chosen scenario's curve here ({} for none or one not known here).
func slr_curve() -> Dictionary:
	var id := slr_choice()
	if id.is_empty():
		return {}
	return SeaLevelScenarios.curve(id, _noaa_here())


func _trend_on() -> bool:
	return trend_enabled() and _source == "coops" and not _trend.is_empty()


## The rise (m) the trend and the scenario put on the 1992 tide datum in
## calendar year `y`, with the scenario's likely range.
func rise_in_year(y: float) -> Dictionary:
	var c := slr_curve()
	var tr := 0.0
	if _trend_on():
		var yt := minf(y, SeaLevelScenarios.HANDOFF_YEAR) if not c.is_empty() else y
		tr = float(_trend["mm_yr"]) * 0.001 * (yt - SeaLevelScenarios.TREND_EPOCH)
	return {"year": y, "trend_m": tr, "scenario_m": SeaLevelScenarios.rise_after_handoff(c, y, "med"),
		"total_m": tr + SeaLevelScenarios.rise_after_handoff(c, y, "med"),
		"lo_m": tr + SeaLevelScenarios.rise_after_handoff(c, y, "lo"),
		"hi_m": tr + SeaLevelScenarios.rise_after_handoff(c, y, "hi")}


func year_now() -> float:
	return SeaLevelScenarios.year_of_j2000_h(_model.to_utc(_abs_now()))


func slr_status() -> Dictionary:
	var c := slr_curve()
	var y_now := year_now()
	var y_show := float(slr_year()) + 0.5 if slr_year() > 0 else y_now
	return {"trend": _trend, "trend_on": trend_enabled(), "trend_used": _trend_on(),
		"choice": slr_choice(), "label": str(c.get("label", "")), "source": str(c.get("source", "")),
		"noaa": not (_noaa_here().get("scenarios", {}) as Dictionary).is_empty(),
		"year": slr_year(), "year_shown": y_show, "now": rise_in_year(y_now), "shown": rise_in_year(y_show),
		"busy": _slr_busy}


func _load_cached_slr(id: String) -> void:
	_trend = (SeaLevelScenarios.parse_trends(_read(TRENDS_PATH)) as Dictionary).get(id, {})
	_noaa = SeaLevelScenarios.parse_noaa(_read(_station_path(id, "slr")))
	_slr_for = id


## The gauge's trend and NOAA's scenarios, fetched once a session (cached
## 180 days; an older copy is used offline).
func _ensure_slr() -> void:
	if _source != "coops" or _slr_busy:
		return
	var id := str(_station.get("id", ""))
	if id.is_empty() or _slr_checked == id:
		return
	_slr_busy = true
	_get_text(CoopsApi.TRENDS_URL, TRENDS_PATH, SLR_MAX_AGE_S, "tides",
		func(t: String) -> bool: return t.find("SeaLvlTrends") >= 0,
		func(text: String) -> void: _slr_trends_done(id, text))


func _slr_trends_done(id: String, text: String) -> void:
	var tr := SeaLevelScenarios.parse_trends(text)
	_get_text(CoopsApi.slr_url(id), _station_path(id, "slr"), SLR_MAX_AGE_S, "tides",
		func(t2: String) -> bool: return t2.find("SlrProjections") >= 0,
		func(text2: String) -> void: _slr_done(id, tr, text2))


func _slr_done(id: String, tr: Dictionary, text: String) -> void:
	_slr_busy = false
	_slr_checked = id
	if str(_station.get("id", "")) != id:
		return
	_trend = tr.get(id, {})
	_noaa = SeaLevelScenarios.parse_noaa(text)
	_slr_for = id
	print("SeaLevelService: %s trend %s, %d NOAA scenarios" % [id,
		"%.2f mm/yr" % float(_trend["mm_yr"]) if not _trend.is_empty() else "none",
		(_noaa.get("scenarios", {}) as Dictionary).size()])
	_rebuild_model()
	changed.emit()


## A year of surge with the trend and scenario at each MEASURED hour taken
## out: the gauge's reading already holds them, so the total still replays
## the gauge while the model adds them as their own terms. Air-pressure hours
## hold no sea-level change and are left alone.
static func surge_less_rise(m: TwlModel, year: int, sy: Dictionary) -> PackedFloat64Array:
	var v: PackedFloat64Array = sy["v"]
	var mask: PackedByteArray = sy.get("mask", PackedByteArray())
	if mask.size() != v.size() or (m.term("trend").is_empty() and m.term("scenario").is_empty()):
		return v
	var out := v.duplicate()
	var t0 := CoastSurge.year_t0(year)
	# The rise is linear within a year to well under a millimetre.
	var r0 := m.rise_at_utc(t0)
	var r1 := m.rise_at_utc(t0 + float(v.size()))
	var n := float(maxi(v.size(), 1))
	for i in out.size():
		if mask[i] == 1 and not is_nan(out[i]):
			out[i] -= lerpf(r0, r1, float(i) / n)
	return out


# ------------------------------------------------------------ storm surge

func surge_enabled() -> bool:
	return bool(_rec.get("surge", true))


func set_surge(on: bool) -> void:
	_rec = CoastRecord.normalize(_rec.merged({"surge": on}, true))
	_rebuild_model()
	changed.emit()


## {years: [{year, obs, ib, tier}], floods: source, busy}.
func surge_status() -> Dictionary:
	var ys: Array = []
	var keys := _surge.keys()
	keys.sort()
	for y_v in keys:
		var sy: Dictionary = _surge[y_v]
		ys.append({"year": int(y_v), "obs": int(sy["obs"]), "ib": int(sy["ib"]),
			"tier": "measured" if int(sy["obs"]) > 0 else "simplified"})
	return {"on": surge_enabled(), "years": ys, "busy": not _surge_busy.is_empty(),
		"floods": str(_levels.get("flood_source", ""))}


## The surge part of the level at a local instant (m; 0 where unknown).
func surge_at(abs_h: float) -> float:
	var parts: Dictionary = _model.breakdown_at(abs_h).get("parts", {})
	var s := 0.0
	for k in parts:
		if str(k).begins_with("surge_") or str(k) == "storm":
			s += float(parts[k])
	return s


# ---------------------------------------------------------------- storms (F-048 slice 7a)

var _storm_rev := -1
var _geom_key := ""
var _geom: Dictionary = {}
const STORM_SEA_NEAR_M := 30000.0


## A storm's surge at a local instant (m): what TwlModel.storm_fn calls.
func _storm_surge_at(abs_h: float) -> float:
	return StormOverlay.sea_surge(abs_h, _sea_shelf())


## Put the set storm's surge into `m`, or take it out.
func _attach_storm(m: TwlModel) -> void:
	_storm_rev = StormOverlay.rev
	if StormOverlay.has_sea and not m.is_blank():
		m.storm_fn = Callable(self, "_storm_surge_at")
		m.storm_sig = "%d" % StormOverlay.rev
	else:
		m.storm_fn = Callable()
		m.storm_sig = ""


## Every tick: a storm added, moved or removed changes what the sea does, with the clock held too.
func _sync_storm() -> void:
	if StormOverlay.rev == _storm_rev:
		return
	_attach_storm(_model)
	_wave_sig = ""
	_apply_level(true)
	var ew := get_node_or_null("/root/ExtremeWeather")
	if ew != null and ew.has_method("invalidate"):
		ew.call("invalidate")
	changed.emit()


## The shelf a storm's wind sets the water up over, with the way to open water in `to_sea` (a
## unit vector, ZERO where no ocean is known). The coarse grid holds no depths, so this is the
## 1/500 shelf of StormSea (known false); the way out is the mean direction of the ocean cells within
## 30 km of the site, else the nearest one.
func _sea_shelf() -> Dictionary:
	var site := StormOverlay.site()
	var cb: PackedByteArray = _coarse.get("seeds", PackedByteArray())
	var cn := int(_coarse.get("n", 0))
	var key := "%d|%d|%.0f|%.0f" % [cn, cb.size(), site.x, site.y]
	if key == _geom_key:
		return _geom
	var shelf := StormSea.shelf_from_profile([], 0.0)
	var ch := float(_coarse.get("half", 0.0))
	if cn >= 2 and cb.size() == cn * cn:
		var cell := 2.0 * ch / float(cn - 1)
		var sum := Vector2.ZERO
		var near_d := INF
		var near_v := Vector2.ZERO
		for row in cn:
			for col in cn:
				if cb[row * cn + col] < 128:
					continue
				var off := Vector2(-ch + float(col) * cell - site.x, -ch + float(row) * cell - site.y)
				var d := off.length()
				if d < near_d:
					near_d = d
					near_v = off
				if d <= STORM_SEA_NEAR_M:
					sum += off
		var to := sum if sum.length() > 1.0 else near_v
		shelf["to_sea"] = to.normalized() if to.length() > 1.0 else Vector2.ZERO
	_geom_key = key
	_geom = shelf
	return shelf


## "" | "minor" | "moderate" | "major" flooding at a local instant.
func flood_band_at(abs_h: float) -> String:
	return CoastSurge.band(_model.level_at(abs_h), float(_levels.get("minor", NAN)),
		float(_levels.get("moderate", NAN)), float(_levels.get("major", NAN)))


## The storm-surge hazard's inputs at a local instant (empty without a sea).
func hazard_sample(abs_h: float) -> Dictionary:
	if not active():
		return {}
	return {"twl_m": _model.level_at(abs_h), "flood_minor_m": float(_levels.get("minor", NAN)),
		"flood_moderate_m": float(_levels.get("moderate", NAN)),
		"flood_major_m": float(_levels.get("major", NAN)), "surge_m": surge_at(abs_h)}


## The next king tide within `days`: {abs_h, m, over_mhhw, spring, perigee}
## or {} — the predicted tide alone (no surge), so it can be known ahead.
func next_king_tide(days: float = 30.0) -> Dictionary:
	var t := _model.term("tide")
	if t.is_empty() or is_nan(float(_levels.get("mhhw", NAN))):
		return {}
	var now := _abs_now()
	var tu0 := _model.to_utc(now)
	var base := float(_levels["msl"])
	var mhhw := float(_levels["mhhw"]) - base
	for e_v in TideHarmonics.extrema(t["prep"], tu0, tu0 + days * 24.0, 0.1):
		var e: Dictionary = e_v
		if not bool(e["high"]):
			continue
		var tide := TideHarmonics.height(t["prep"], float(e["t"]))
		var k := CoastSurge.king_tide(tide, mhhw, float(e["t"]))
		if bool(k["king"]):
			k["abs_h"] = TwlModel.local_abs_h(float(e["t"]), _model.zone_meridian_deg, _model.dst_rule)
			k["m"] = tide + base
			return k
	return {}


## Props standing in seawater now: [{id, label, depth}].
func flooded() -> Array:
	return _flooded


## How deep seawater stands over a point at world height `y_world`
## (a prop's base, a mount's top) at the clock's instant; 0 where the sea
## does not reach (behind a berm, inside a roofed opening until it tops it).
func submersion_m(x: float, z: float, y_world: float) -> float:
	if is_nan(_level_m) or not wet_at(x, z):
		return 0.0
	return maxf(0.0, _level_m - _center_elev() - y_world)


## A placed prop's base in seawater (m): its ground + y_offset, plus a
## record `mount_h_m` (a raised mount or plinth) when it has one.
func prop_submersion_m(rec: Dictionary) -> float:
	if _loader == null:
		return 0.0
	var x := float(rec.get("x", 0.0))
	var z := float(rec.get("z", 0.0))
	var base := float(_loader.call("_ground_height_at", x, z)) + float(rec.get("y_offset", 0.0)) \
		+ float(rec.get("mount_h_m", 0.0))
	return submersion_m(x, z, base)


func _flood_scan() -> void:
	var was := _flooded.size()
	_flooded = []
	if not active() or _loader == null or not _loader.has_method("placed_prop_records"):
		if was > 0:
			_flood_gen += 1
			changed.emit()
		return
	# Nothing can be wet while the sea is under every spill level near the site.
	PerfSpan.begin("coast_flood_scan")
	for r_v in _loader.call("placed_prop_records"):
		if not (r_v is Dictionary):
			continue
		var r: Dictionary = r_v
		var so: Variant = r.get("stowed_in", null)
		if so != null and not str(so).is_empty():
			continue
		var d := prop_submersion_m(r)
		if d > 0.02:
			_flooded.append({"id": str(r.get("id", "")), "label": str(r.get("label",
				r.get("model_id", "a prop"))), "depth": d})
	PerfSpan.end("coast_flood_scan")
	if _flooded.size() != was:
		_flood_gen += 1
		changed.emit()


func flood_generation() -> int:
	return _flood_gen


const _CHIP := preload("res://scenes/ui/coast_flood_chip.gd")
var _chip: Control = null


## The HUD chip, made the first time there is a flood to show.
func _ensure_chip() -> void:
	if _chip != null and is_instance_valid(_chip):
		return
	if not active() or (_flooded.is_empty() and flood_band_at(_abs_now()).is_empty()):
		return
	var main: Node = _loader.get("_main") if _loader != null else null
	var ui: Node = main.get_node_or_null("UILayer") if main != null else null
	if ui == null:
		return
	_chip = _CHIP.new()
	_chip.name = "CoastFloodChip"
	_chip.set("service", self)
	ui.add_child(_chip)


func flood_chip() -> Control:
	return _chip


func _surge_tick() -> void:
	if not surge_enabled() or _status != "ready" or _source == "none" or not sea_found():
		return
	var tu := _model.to_utc(_abs_now())
	var y := CoastSurge.year_of(tu)
	_ensure_surge_year(y)
	# Near New Year the neighbouring year too, so the seam has data.
	if tu - CoastSurge.year_t0(y) < 48.0:
		_ensure_surge_year(y - 1)
	elif CoastSurge.year_t0(y + 1) - tu < 48.0:
		_ensure_surge_year(y + 1)


func _sys_year() -> int:
	return int(Time.get_datetime_dict_from_system(true)["year"])


func _ensure_surge_year(year: int) -> void:
	if _surge_busy.has(year) or year > _sys_year():
		return
	if _surge.has(year):
		var at := float((_surge[year] as Dictionary).get("at", 0.0))
		if year < _sys_year() or Time.get_unix_time_from_system() - at < SURGE_REFRESH_S:
			return
	_surge_busy[year] = true
	var job := {"year": year, "v": CoastSurge.blank_year(year), "obs": 0, "ib": 0,
		"src": _source, "station": str(_station.get("id", ""))}
	if _source == "coops":
		_surge_obs_half(job, 0)
	else:
		_surge_pressure(job)


func _surge_age(year: int) -> float:
	return 1e12 if year < _sys_year() else 86400.0


func _surge_obs_half(job: Dictionary, half: int) -> void:
	var y := int(job["year"])
	var id := str(job["station"])
	if half > 1:
		_surge_recent(job)
		return
	var b := "%04d0101" % y if half == 0 else "%04d0701" % y
	var e := "%04d0630" % y if half == 0 else "%04d1231" % y
	var today := Time.get_datetime_dict_from_system(true)
	if y == int(today["year"]) and half == 1 and int(today["month"]) < 7:
		_surge_recent(job)
		return
	var path := _station_path(id, "hourly_%d_%d" % [y, half])
	_get_text(CoopsApi.hourly_url(id, b, e), path, _surge_age(y), "tides",
		func(t: String) -> bool: return not CoastSurge.parse_rows(t).is_empty(),
		func(text: String) -> void:
			CoastSurge.put_rows(job["v"], y, CoastSurge.parse_rows(text))
			_surge_obs_half(job, half + 1))


func _surge_recent(job: Dictionary) -> void:
	var y := int(job["year"])
	if y != _sys_year():
		_surge_obs_done(job)
		return
	var id := str(job["station"])
	_get_text(CoopsApi.recent_url(id), _station_path(id, "recent"), 3.0 * 3600.0, "tides",
		func(t: String) -> bool: return not CoastSurge.parse_rows(t).is_empty(),
		func(text: String) -> void:
			# Preliminary 6-minute data only where no verified hour is.
			var tmp := CoastSurge.blank_year(y)
			CoastSurge.put_rows(tmp, y, CoastSurge.parse_rows(text))
			var v: PackedFloat64Array = job["v"]
			for i in v.size():
				if is_nan(v[i]) and not is_nan(tmp[i]):
					v[i] = tmp[i]
			job["v"] = v
			_surge_obs_done(job))


func _surge_obs_done(job: Dictionary) -> void:
	var v: PackedFloat64Array = job["v"]
	var n := 0
	for x in v:
		if not is_nan(x):
			n += 1
	job["obs"] = n
	var mask := PackedByteArray()
	mask.resize(v.size())
	for i in v.size():
		mask[i] = 0 if is_nan(v[i]) else 1
	job["mask"] = mask
	if n > 0 and not _harcon.is_empty():
		job["v"] = CoastSurge.residual(v, int(job["year"]), TideHarmonics.prep(_harcon))
	_surge_pressure(job)


func _pressure_path(year: int, what: String) -> String:
	return "%s/pmsl_%s_%s_%d_%s.json" % [TIDE_DIR, CoordToken.token(_lat), CoordToken.token(_lon), year, what]


func _surge_pressure(job: Dictionary) -> void:
	var y := int(job["year"])
	var today := Time.get_datetime_dict_from_system(true)
	var end := "%04d-12-31" % y
	if y == int(today["year"]):
		var d := Time.get_datetime_dict_from_unix_time(int(Time.get_unix_time_from_system()) - 2 * 86400)
		end = "%04d-%02d-%02d" % [int(d["year"]), int(d["month"]), int(d["day"])]
		if int(d["year"]) < y:
			_surge_forecast(job)
			return
	var url := CoastSurge.PRESSURE_ARCHIVE % [_lat, _lon, "%04d-01-01" % y, end]
	_get_text(url, _pressure_path(y, "archive"), _surge_age(y), "weather",
		func(t: String) -> bool: return t.find("pressure_msl") >= 0,
		func(text: String) -> void:
			job["ib"] = int(job["ib"]) + CoastSurge.put_pressure(job["v"], y, text, true)
			_surge_forecast(job))


func _surge_forecast(job: Dictionary) -> void:
	var y := int(job["year"])
	if y != _sys_year():
		_surge_done(job)
		return
	var url := CoastSurge.PRESSURE_FORECAST % [_lat, _lon]
	_get_text(url, _pressure_path(y, "forecast"), 3.0 * 3600.0, "weather",
		func(t: String) -> bool: return t.find("pressure_msl") >= 0,
		func(text: String) -> void:
			job["ib"] = int(job["ib"]) + CoastSurge.put_pressure(job["v"], y, text, true)
			_surge_done(job))


func _surge_done(job: Dictionary) -> void:
	var y := int(job["year"])
	_surge_busy.erase(y)
	if str(job["src"]) != _source:
		return
	if int(job["obs"]) == 0 and int(job["ib"]) == 0:
		print("SeaLevelService: no surge data for %d (no gauge record, no pressure)" % y)
		if _surge.has(y):
			return
	_surge[y] = {"v": job["v"], "obs": int(job["obs"]), "ib": int(job["ib"]),
		"mask": job.get("mask", PackedByteArray()),
		"at": Time.get_unix_time_from_system()}
	# Keep the years nearest the clock.
	while _surge.size() > SURGE_KEEP_YEARS:
		var now_y := CoastSurge.year_of(_model.to_utc(_abs_now()))
		var far := int(_surge.keys()[0])
		for k in _surge.keys():
			if absi(int(k) - now_y) > absi(far - now_y):
				far = int(k)
		_surge.erase(far)
	print("SeaLevelService: surge %d — %d observed hours, %d from air pressure" % [
		y, int(job["obs"]), int(job["ib"])])
	_rebuild_model()
	changed.emit()


func _ensure_floods() -> void:
	var id := str(_station.get("id", ""))
	if id.is_empty():
		return
	_get_text(CoopsApi.floodlevels_url(id), _station_path(id, "floods"), STATION_MAX_AGE_S, "tides",
		func(t: String) -> bool: return t.find("minor") >= 0,
		func(text: String) -> void:
			if str(_station.get("id", "")) != id:
				return
			_floods = CoastSurge.flood_levels(text, _datums)
			_rebuild_model()
			changed.emit())


## A cached text if fresh, else fetched (and saved when `valid`), else the
## older cached copy (offline), else "".
func _get_text(url: String, path: String, max_age: float, kind: String, valid: Callable, cb: Callable) -> void:
	if _cache_age_ok(path, max_age):
		cb.call(_read(path))
		return
	_fetch(url, func(ok: bool, code: int, body: PackedByteArray) -> void:
		var text := body.get_string_from_utf8() if ok and code == 200 else ""
		if not text.is_empty() and bool(valid.call(text)):
			_write(path, text)
		else:
			text = _read(path)
		cb.call(text), kind)


# ------------------------------------------------------------------ waves

func waves_enabled() -> bool:
	return bool(_rec.get("waves", true))


func set_waves(on: bool) -> void:
	_rec = CoastRecord.normalize(_rec.merged({"waves": on}, true))
	_wave_fail.clear()
	_rebuild_plane()
	changed.emit()


## {on, years, hs, tm, dir, power_kw_m, components} at the clock's instant.
func waves_status() -> Dictionary:
	var keys := _waves.keys()
	keys.sort()
	var st := wave_state_at(_abs_now())
	var ty := CoastSurge.year_of(_model.to_utc(_abs_now())) if not _model.is_blank() else 0
	return {"on": waves_enabled(), "years": keys, "busy": not _waves_busy.is_empty(),
		"era5": ty < MarineApi.WAVE_MODEL_YEAR, "too_early": ty < MarineApi.WAVE_FIRST_YEAR,
		"hs": float(st.get("hs", NAN)), "tm": float(st.get("tm", NAN)), "dir": float(st.get("dir", NAN)),
		"power_kw_m": float(st.get("power_kw_m", NAN)), "components": _wave_comps.size(),
		"ring": _ring != null and is_instance_valid(_ring) and _ring.visible}


## The sea state at a local instant: {hs, tm, dir, hs_s, tm_s, dir_s, hs_w,
## tm_w, dir_w, power_kw_m} (heights linear between hours, directions the
## nearer hour); {} where no year is loaded.
func wave_state_at(abs_h: float) -> Dictionary:
	var base := _day_wave_state_at(abs_h)
	if not StormOverlay.has_sea:
		return base
	# A hurricane's waves (StormSea) join the day's, or stand alone where no data covers the hour.
	return StormSea.combine_waves(base, StormOverlay.sea_waves(abs_h, _sea_shelf()["to_sea"]))


func _day_wave_state_at(abs_h: float) -> Dictionary:
	var tu := _model.to_utc(abs_h) if not _model.is_blank() else TwlModel.utc_j2000_h(abs_h, round(_lon / 15.0) * 15.0, "us")
	var y := CoastSurge.year_of(tu)
	if not _waves.has(y):
		return {}
	var w: Dictionary = _waves[y]
	var vv: Dictionary = w["v"]
	var hs_arr: PackedFloat32Array = vv["hs"]
	var f := tu - float(w["t0"])
	if f < 0.0 or f > float(hs_arr.size() - 1):
		return {}
	var i := mini(int(floor(f)), hs_arr.size() - 2)
	var fr := f - float(i)
	var near := i if fr < 0.5 else i + 1
	var out := {}
	for key in vv:
		var arr: PackedFloat32Array = vv[key]
		if str(key).begins_with("dir"):
			out[key] = arr[near]
		else:
			var a := arr[i]
			var b := arr[i + 1]
			out[key] = a if is_nan(b) else (b if is_nan(a) else lerpf(a, b, fr))
	if is_nan(float(out.get("hs", NAN))):
		return {}
	out["power_kw_m"] = OceanSpectrum.power_w_per_m(float(out["hs"]), float(out["tm"])) / 1000.0
	return out


func wave_hs_at(abs_h: float) -> float:
	return float(wave_state_at(abs_h).get("hs", NAN))


func wave_power_at(abs_h: float) -> float:
	return float(wave_state_at(abs_h).get("power_kw_m", NAN))


## Changes when a wave year arrives (timeline lanes rebin).
func wave_signature() -> String:
	var keys := _waves.keys()
	keys.sort()
	for i in keys.size():
		if bool((_waves[keys[i]] as Dictionary).get("partial", false)):
			keys[i] = "%d part" % int(keys[i])
	if StormOverlay.has_sea:
		return str(keys) + "|storm%d" % StormOverlay.rev
	return str(keys)


## Swell and wind sea as OceanSpectrum systems (the total when the split is
## missing).
static func wave_systems(st: Dictionary) -> Array:
	var out: Array = []
	var hs_s := float(st.get("hs_s", NAN))
	var hs_w := float(st.get("hs_w", NAN))
	if is_finite(hs_s) and hs_s > 0.0:
		out.append({"hs": hs_s, "tm": float(st.get("tm_s", st.get("tm", 8.0))),
			"dir_from": float(st.get("dir_s", st.get("dir", 270.0))), "swell": true})
	if is_finite(hs_w) and hs_w > 0.0:
		out.append({"hs": hs_w, "tm": float(st.get("tm_w", st.get("tm", 5.0))),
			"dir_from": float(st.get("dir_w", st.get("dir", 270.0))), "swell": false})
	if out.is_empty() and is_finite(float(st.get("hs", NAN))):
		out.append({"hs": float(st["hs"]), "tm": float(st.get("tm", 8.0)),
			"dir_from": float(st.get("dir", 270.0)), "swell": true})
	return out


func _waves_tick() -> void:
	if not waves_enabled() or not active():
		return
	var tu := _model.to_utc(_abs_now())
	var y := CoastSurge.year_of(tu)
	_ensure_wave_year(y)
	if tu - CoastSurge.year_t0(y) < 48.0:
		_ensure_wave_year(y - 1)
	elif CoastSurge.year_t0(y + 1) - tu < 48.0:
		_ensure_wave_year(y + 1)


func _wave_path(year: int, what: String = "waves") -> String:
	return "%s/%s_%s_%s_%d.json" % [TIDE_DIR, what, CoordToken.token(_lat), CoordToken.token(_lon), year]


## Seconds before a year that failed is asked for again: 1 min, then twice as
## long each time, up to an hour.
static func wave_retry_s(fails: int) -> float:
	return minf(60.0 * pow(2.0, float(maxi(fails, 1) - 1)), 3600.0)


## True while a year that failed is not to be asked for again yet.
static func wave_year_waits(fail: Dictionary, now_s: float) -> bool:
	return not fail.is_empty() and now_s - float(fail.get("at", 0.0)) < wave_retry_s(int(fail.get("n", 1)))


## Reads a UTC year of waves: the default model from 2021 on, ERA5's record
## with the wind's split for 2021 and before (MarineApi.from_era5).
func _ensure_wave_year(year: int) -> void:
	var sys_y := _sys_year()
	if _waves_busy.has(year) or year > sys_y or year < MarineApi.WAVE_FIRST_YEAR:
		return
	var now := Time.get_unix_time_from_system()
	if _waves.has(year) and not bool((_waves[year] as Dictionary).get("partial", false)):
		if year < sys_y or now - float((_waves[year] as Dictionary).get("at", 0.0)) < WAVE_REFRESH_S:
			return
	if wave_year_waits(_wave_fail.get(year, {}), now):
		return
	_waves_busy[year] = true
	if year < MarineApi.WAVE_MODEL_YEAR:
		_wave_older(year, {"ok": false})
		return
	var end := "%04d-12-31" % year
	if year == sys_y:
		var d := Time.get_datetime_dict_from_unix_time(int(now) + 7 * 86400)
		end = "%04d-%02d-%02d" % [int(d["year"]), int(d["month"]), int(d["day"])] if int(d["year"]) == year else end
	var age := 1e12 if year < sys_y else float(WAVE_REFRESH_S)
	var why := {"text": "no answer"}
	_get_text(MarineApi.waves_url(_lat, _lon, "%04d-01-01" % year, end), _wave_path(year), age, "tides",
		_wave_valid.bind(why), func(text: String) -> void:
			var w := MarineApi.parse_waves(text)
			if year == MarineApi.WAVE_MODEL_YEAR:
				_wave_older(year, w)
			else:
				_wave_done(year, w, str(why["text"])))


func _wave_valid(text: String, why: Dictionary) -> bool:
	var w := MarineApi.parse_waves(text)
	why["text"] = str(w.get("reason", "no answer"))
	return bool(w.get("ok", false))


## ERA5's year, then the wind that splits it, laid under what `newer` has.
func _wave_older(year: int, newer: Dictionary) -> void:
	var from := "%04d-01-01" % year
	var to := "%04d-12-31" % year
	var why := {"text": "no answer"}
	_get_text(MarineApi.waves_era5_url(_lat, _lon, from, to), _wave_path(year, "waves_era5"), 1e12, "tides",
		_wave_valid.bind(why), func(text: String) -> void:
			var w := MarineApi.parse_waves(text)
			if not bool(w.get("ok", false)):
				_wave_done(year, newer, str(why["text"]), true)
				return
			_get_text(MarineApi.wave_wind_url(_lat, _lon, from, to), _wave_path(year, "waves_era5wind"), 1e12, "weather",
				func(t: String) -> bool: return bool(MarineApi.parse_wave_wind(t).get("ok", false)),
				func(wind_text: String) -> void:
					var wind := MarineApi.parse_wave_wind(wind_text)
					var full := MarineApi.fill_waves(newer, MarineApi.from_era5(w, wind))
					# Without the wind the total stands alone; ask again later.
					_wave_done(year, full, "no wind to split it", not bool(wind.get("ok", false)))))


## A year is read. `partial`: keep it, but ask again for what is missing.
func _wave_done(year: int, w: Dictionary, why: String, partial: bool = false) -> void:
	_waves_busy.erase(year)
	var ok := bool(w.get("ok", false))
	if ok and not partial:
		_wave_fail.erase(year)
	else:
		var n := int((_wave_fail.get(year, {}) as Dictionary).get("n", 0)) + 1
		_wave_fail[year] = {"n": n, "at": Time.get_unix_time_from_system(), "why": why}
		if n == 1:
			print("SeaLevelService: %s for %d (%s)" % ["waves incomplete" if ok else "no wave data", year, why])
	if not ok:
		return
	w["at"] = Time.get_unix_time_from_system()
	# A partial year must not count as read, or it would never be asked for again.
	w["partial"] = partial
	_waves[year] = w
	while _waves.size() > SURGE_KEEP_YEARS:
		var now_y := CoastSurge.year_of(_model.to_utc(_abs_now()))
		var far := int(_waves.keys()[0])
		for k in _waves.keys():
			if absi(int(k) - now_y) > absi(far - now_y):
				far = int(k)
		_waves.erase(far)
	print("SeaLevelService: waves %d — %d of %d hours from %s (cell %.3f, %.3f)" % [
		year, MarineApi.wave_hours(w), (w["v"]["hs"] as PackedFloat32Array).size(),
		"the marine model" if year > MarineApi.WAVE_MODEL_YEAR else ("ERA5" if year < MarineApi.WAVE_MODEL_YEAR else "the marine model and ERA5"),
		float(w["lat"]), float(w["lon"])])
	_wave_sig = ""
	changed.emit()


## Every frame while the ring stands: the wave clock, the ring under the
## camera and the components' phases.
func _wave_frame(delta: float) -> void:
	var main: Node = _loader.get("_main") if _loader != null else null
	_wave_t += delta * SimFxRate.rate_for_cap(main, WAVE_CLOCK_CAP)
	_wave_acc += delta
	if _wave_acc >= 0.5 or _wave_sig.is_empty():
		_wave_acc = 0.0
		_update_wave_comps()
	if not _ring.visible:
		return
	var mat := _ring.material_override as ShaderMaterial
	var cam := _ring.get_viewport().get_camera_3d() if _ring.is_inside_tree() else null
	if cam != null:
		var cp := cam.global_position
		# Snapped, so the vertices do not swim with every step the camera takes.
		var sx := snappedf(cp.x, 4.0)
		var sz := snappedf(cp.z, 4.0)
		_ring.global_position = Vector3(sx, _ring.global_position.y, sz)
		mat.set_shader_parameter("ring_center", Vector2(sx, sz))
	var ph := OceanSpectrum.phases(_wave_comps, _wave_t)
	var wb := PackedVector4Array()
	wb.resize(12)
	for i in mini(_wave_comps.size(), 12):
		var c: Dictionary = _wave_comps[i]
		wb[i] = Vector4(ph[i], float(c["q"]), float(c["w"]), 0.0)
	mat.set_shader_parameter("w_b", wb)
	mat.set_shader_parameter("ripple_time", fposmod(_wave_t, 10000.0))


## The sea state now → components (on change only). Phases carry over when
## the bands are rebuilt, so a new hour of data never jumps the surf.
func _update_wave_comps() -> void:
	if _ring == null or not is_instance_valid(_ring):
		return
	var st := wave_state_at(_abs_now())
	var sig := ""
	if not st.is_empty():
		sig = "%.2f|%.1f|%.0f|%.2f|%.1f|%.0f" % [
			snappedf(float(st.get("hs_s", 0.0)), 0.05), snappedf(float(st.get("tm_s", 0.0)), 0.2),
			snappedf(float(st.get("dir_s", 0.0)), 5.0), snappedf(float(st.get("hs_w", 0.0)), 0.05),
			snappedf(float(st.get("tm_w", 0.0)), 0.2), snappedf(float(st.get("dir_w", 0.0)), 5.0)]
		if is_nan(float(st.get("hs_s", NAN))) and is_nan(float(st.get("hs_w", NAN))):
			# Only the total is known: it must still move the sea.
			sig = "total %.2f|%.1f|%.0f" % [snappedf(float(st["hs"]), 0.05),
				snappedf(float(st.get("tm", 0.0)), 0.2), snappedf(float(st.get("dir", 0.0)), 5.0)]
	if sig == _wave_sig and not sig.is_empty():
		return
	_wave_sig = sig if not sig.is_empty() else "none"
	_wave_state = st
	var old := _wave_comps
	var old_ph := OceanSpectrum.phases(old, _wave_t)
	_wave_comps = OceanSpectrum.components(wave_systems(st), hash(CoordToken.token(_lat) + CoordToken.token(_lon))) if not st.is_empty() else []
	if old.size() == _wave_comps.size():
		for i in _wave_comps.size():
			var c: Dictionary = _wave_comps[i]
			c["phase0"] = fposmod(float(old_ph[i]) - float(c["w"]) * _wave_t, TAU)
	var mat := _ring.material_override as ShaderMaterial
	var wa := PackedVector4Array()
	wa.resize(12)
	for i in mini(_wave_comps.size(), 12):
		var c: Dictionary = _wave_comps[i]
		var d: Vector2 = c["dir"]
		wa[i] = Vector4(d.x, d.y, float(c["k0"]), float(c["a"]))
	mat.set_shader_parameter("w_a", wa)
	mat.set_shader_parameter("wave_n", mini(_wave_comps.size(), 12))
	var on := not _wave_comps.is_empty()
	_ring.visible = on and _plane != null and _plane.visible
	mat.set_shader_parameter("ring_r", WAVE_RING_R if _ring.visible else 0.0)


func wave_components() -> Array:
	return _wave_comps


## A disc of rings, fine at the centre (0.6 m) and coarse at the edge, the
## radii in geometric steps; front faces up. Shared by every coast.
static func ring_mesh() -> ArrayMesh:
	if _ring_mesh != null:
		return _ring_mesh
	var g := pow(WAVE_RING_R / WAVE_RING_R0, 1.0 / float(WAVE_RINGS - 1))
	# The outer edge circumscribes the far plane's hole (no sliver of gap).
	var edge := 1.0 / cos(PI / float(WAVE_SEGS))
	var verts := PackedVector3Array()
	verts.append(Vector3.ZERO)
	for r_i in WAVE_RINGS:
		var r := WAVE_RING_R0 * pow(g, float(r_i))
		if r_i == WAVE_RINGS - 1:
			r *= edge
		for s_i in WAVE_SEGS:
			var a := TAU * float(s_i) / float(WAVE_SEGS)
			verts.append(Vector3(r * cos(a), 0.0, r * sin(a)))
	var idx := PackedInt32Array()
	var add_tri := func(a: int, b: int, c: int) -> void:
		var n := (verts[b] - verts[a]).cross(verts[c] - verts[a])
		# Godot's front face is clockwise seen from the normal side.
		if n.y < 0.0:
			idx.append_array([a, b, c])
		else:
			idx.append_array([a, c, b])
	for s_i in WAVE_SEGS:
		add_tri.call(0, 1 + s_i, 1 + (s_i + 1) % WAVE_SEGS)
	for r_i in WAVE_RINGS - 1:
		var b0 := 1 + r_i * WAVE_SEGS
		var b1 := b0 + WAVE_SEGS
		for s_i in WAVE_SEGS:
			var s1 := (s_i + 1) % WAVE_SEGS
			add_tri.call(b0 + s_i, b1 + s_i, b1 + s1)
			add_tri.call(b0 + s_i, b1 + s1, b0 + s1)
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_INDEX] = idx
	_ring_mesh = ArrayMesh.new()
	_ring_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return _ring_mesh


# ---------------------------------------------------------------- the plane

func _center_elev() -> float:
	return float(_loader.get("_built_center_elev")) if _loader != null else 0.0


func _rebuild_plane() -> void:
	_free_plane()
	if not active():
		return
	var main: Node = _loader.get("_main") if _loader != null else null
	var terrain: Node3D = main.get_node_or_null("Terrain") as Node3D if main != null else null
	if terrain == null:
		return
	var half := float(_loader.get("_half_extent"))
	var pm := PlaneMesh.new()
	pm.size = Vector2(2.0 * half, 2.0 * half)
	pm.subdivide_width = 7
	pm.subdivide_depth = 7
	_plane = MeshInstance3D.new()
	_plane.name = "Sea"
	_plane.mesh = pm
	var mat := ShaderMaterial.new()
	mat.shader = _SHADER
	_plane.material_override = mat
	_plane.layers = WaterBuilder.WATER_RENDER_LAYER
	_plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	terrain.add_child(_plane)
	_plane.set_instance_shader_parameter("ring_mode", 0.0)
	if waves_enabled():
		_ring = MeshInstance3D.new()
		_ring.name = "SeaWaves"
		_ring.mesh = ring_mesh()
		_ring.material_override = mat
		_ring.layers = WaterBuilder.WATER_RENDER_LAYER
		_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# The waves move its vertices up to a few metres: never cull it early.
		_ring.extra_cull_margin = 16.0
		_ring.visible = false
		terrain.add_child(_ring)
		_ring.set_instance_shader_parameter("ring_mode", 1.0)
		_wave_sig = ""
	_push_coarse()
	_start_spill()
	_apply_level(true)


func _push_coarse() -> void:
	if _plane == null:
		return
	var mat := _plane.material_override as ShaderMaterial
	var bytes: PackedByteArray = _coarse.get("seeds", PackedByteArray())
	var n := int(_coarse.get("n", 0))
	if mat == null or n < 2 or bytes.size() != n * n:
		return
	var img := Image.create_from_data(n, n, false, Image.FORMAT_R8, bytes)
	var half := float(_coarse.get("half", 0.0))
	mat.set_shader_parameter("coarse_tex", ImageTexture.create_from_image(img))
	mat.set_shader_parameter("coarse_rect", Vector4(-half, -half, 1.0 / (2.0 * half), 1.0 / (2.0 * half)))
	mat.set_shader_parameter("use_coarse", true)


func _free_plane() -> void:
	_spill_gen += 1
	_spill_row = -1
	_spill_ready = false
	if _plane != null and is_instance_valid(_plane):
		_plane.get_parent().remove_child(_plane)
		_plane.queue_free()
	_plane = null
	if _ring != null and is_instance_valid(_ring):
		_ring.get_parent().remove_child(_ring)
		_ring.queue_free()
	_ring = null


func _apply_level(force: bool = false) -> void:
	var lv := _drawn(_model.level_at(_abs_now()))
	if not force and (is_equal_approx(lv, _level_m) or (is_nan(lv) and is_nan(_level_m))):
		return
	_level_m = lv
	if _plane == null or not is_instance_valid(_plane):
		return
	_plane.visible = not is_nan(lv)
	if is_nan(lv):
		return
	var y := lv - _center_elev()
	_plane.position.y = y + WaterBuilder.SURFACE_OFFSET_M
	if _ring != null and is_instance_valid(_ring):
		_ring.position.y = _plane.position.y
	var mat := _plane.material_override as ShaderMaterial
	if mat != null:
		mat.set_shader_parameter("spill_level", y)


func _process(delta: float) -> void:
	if _spill_row >= 0:
		_sample_spill_rows()
	if _ring != null and is_instance_valid(_ring):
		_wave_frame(delta)
	if _reflood_at > 0.0 and Time.get_ticks_msec() / 1000.0 >= _reflood_at:
		_reflood_at = -1.0
		_start_spill()
	_tick += delta
	if _tick < 0.1:
		return
	_tick = 0.0
	_sync_storm()
	if _plane != null:
		PerfSpan.begin("coast_level")
		_apply_level()
		PerfSpan.end("coast_level")
	_surge_acc += 0.1
	if _surge_acc >= SURGE_CHECK_S:
		_surge_acc = 0.0
		_surge_tick()
		_ensure_slr()
		_waves_tick()
		_flood_scan()
		_ensure_chip()


# ------------------------------------------------------------ the reach mask

func _start_spill() -> void:
	if _plane == null or _loader == null:
		return
	_spill_gen += 1
	_spill_ready = false
	var dh := float(_loader.get("_detail_half_extent"))
	_spill_half = clampf(dh + 1000.0, 1500.0, SPILL_MAX_HALF_M)
	_spill_n = LakeSpill.grid_n(_spill_half, SPILL_CELL_M)
	_spill_h = PackedFloat32Array()
	_spill_h.resize(_spill_n * _spill_n)
	_spill_row = 0


func _sample_spill_rows() -> void:
	if _loader == null or _plane == null or not is_instance_valid(_plane):
		_spill_row = -1
		return
	var t0 := Time.get_ticks_usec()
	var n := _spill_n
	var cell := 2.0 * _spill_half / float(n - 1)
	while _spill_row < n:
		var z := -_spill_half + float(_spill_row) * cell
		for c in n:
			_spill_h[_spill_row * n + c] = float(_loader.call("water_height_at", -_spill_half + float(c) * cell, z))
		_spill_row += 1
		if float(Time.get_ticks_usec() - t0) / 1000.0 > SPILL_FRAME_MS:
			return
	_spill_row = -1
	var gen := _spill_gen
	var h := _spill_h
	_spill_ground = h
	var half := _spill_half
	var sea_y := float(_loader.get("_detail_vertical_offset")) - _center_elev()
	var coarse := _coarse.duplicate()
	var task := func() -> void:
		var sd := fine_seeds(h, n, half, sea_y, coarse)
		var sp := LakeSpill.spill(h, n, sd)
		_spill_done.call_deferred(gen, sp)
	_spill_task = WorkerThreadPool.add_task(task, false, "sea_spill")


## Ocean cells of the fine grid: at or below the DEM's sea, connected to the
## grid's border, and ocean in the coarse mask too (a polder below sea level
## on the fine grid's edge is not the sea). Pure.
static func fine_seeds(h: PackedFloat32Array, n: int, half: float, sea_y: float, coarse: Dictionary) -> PackedByteArray:
	var sd := OceanMask.edge_seeds(h, n, n, sea_y)
	var cb: PackedByteArray = coarse.get("seeds", PackedByteArray())
	var cn := int(coarse.get("n", 0))
	var ch := float(coarse.get("half", 0.0))
	if cn < 2 or cb.size() != cn * cn or ch <= 0.0:
		return sd
	var cell := 2.0 * half / float(n - 1)
	var ccell := 2.0 * ch / float(cn - 1)
	for r in n:
		var z := -half + float(r) * cell
		var cr := clampi(int(round((z + ch) / ccell)), 0, cn - 1)
		for c in n:
			var i := r * n + c
			if sd[i] != 1:
				continue
			var x := -half + float(c) * cell
			var cc := clampi(int(round((x + ch) / ccell)), 0, cn - 1)
			if cb[cr * cn + cc] < 128:
				# Allow a cell when any coarse neighbour is ocean (the coast is
				# one coarse cell wide).
				var near := false
				for dr in [-1, 0, 1]:
					for dc in [-1, 0, 1]:
						var rr := clampi(cr + int(dr), 0, cn - 1)
						var c2 := clampi(cc + int(dc), 0, cn - 1)
						if cb[rr * cn + c2] >= 128:
							near = true
				if not near:
					sd[i] = 0
	return sd


func _spill_done(gen: int, sp: PackedFloat32Array) -> void:
	if _spill_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_spill_task)
		_spill_task = -1
	if gen != _spill_gen or _plane == null or not is_instance_valid(_plane):
		return
	_spill = sp
	_spill_ready = true
	var n := _spill_n
	var img := Image.create_from_data(n, n, false, Image.FORMAT_RF, sp.to_byte_array())
	var mat := _plane.material_override as ShaderMaterial
	if mat != null:
		var size := 2.0 * _spill_half
		mat.set_shader_parameter("spill_tex", ImageTexture.create_from_image(img))
		mat.set_shader_parameter("spill_rect", Vector4(-_spill_half, -_spill_half, 1.0 / size, 1.0 / size))
		mat.set_shader_parameter("use_spill", true)
		if _spill_ground.size() == n * n:
			var gimg := Image.create_from_data(n, n, false, Image.FORMAT_RF, _spill_ground.to_byte_array())
			mat.set_shader_parameter("ground_tex", ImageTexture.create_from_image(gimg))
			mat.set_shader_parameter("use_ground", true)
	print("SeaLevelService: sea reach mask %dx%d at %.1f m over a %.0f m square" % [n, n,
		2.0 * _spill_half / float(n - 1), 2.0 * _spill_half])
	_apply_level(true)
	changed.emit()


func spill_ready() -> bool:
	return _spill_ready


## The sea's spill level (world Y) at (x, z): from the reach mask inside it,
## else the coarse grid's (ocean = the ground, land = UNREACHED).
func _spill_at(x: float, z: float) -> float:
	if _spill_ready:
		var s := LakeSpill.spill_at(_spill, _spill_n, _spill_half, x, z)
		if not is_nan(s):
			return s
	if _coarse_ocean(x, z) and _loader != null:
		return float(_loader.call("_ground_height_at", x, z))
	return LakeSpill.UNREACHED


func _coarse_ocean(x: float, z: float) -> bool:
	var cb: PackedByteArray = _coarse.get("seeds", PackedByteArray())
	var cn := int(_coarse.get("n", 0))
	var ch := float(_coarse.get("half", 0.0))
	if cn < 2 or cb.size() != cn * cn:
		return false
	var cell := 2.0 * ch / float(cn - 1)
	var fx := (x + ch) / cell
	var fz := (z + ch) / cell
	if fx < 0.0 or fz < 0.0 or fx > float(cn - 1) or fz > float(cn - 1):
		return false
	return cb[int(round(fz)) * cn + int(round(fx))] >= 128


## Whether the sea stands at world (x, z) at the clock's instant.
func wet_at(x: float, z: float) -> bool:
	return wet_at_level(x, z, _level_m)


func wet_at_level(x: float, z: float, level_dem_m: float) -> bool:
	if is_nan(level_dem_m) or _loader == null or not active():
		return false
	var y := level_dem_m - _center_elev()
	# Inside a basement / Earthship the walls keep the sea out until it
	# stands over the roof.
	var wy := float(_loader.call("water_height_at", x, z))
	if wy > float(_loader.call("surface_height_at", x, z)) + 0.01:
		return wy < y
	return _spill_at(x, z) < y


## Depth of the sea over the ground at (x, z) now (0 where dry).
func flood_depth_at(x: float, z: float) -> float:
	if not wet_at(x, z):
		return 0.0
	return maxf(0.0, _level_m - _center_elev() - float(_loader.call("water_height_at", x, z)))


## Ground the sea reaches at mean higher-high water (plus a beach margin):
## vegetation keeps off it.
func in_intertidal(x: float, z: float) -> bool:
	if not active() or not _spill_ready:
		return false
	var top := float(_levels.get("mhhw", NAN))
	if is_nan(top):
		return false
	return _spill_at(x, z) < top - _center_elev() + SHORE_MARGIN_M


func shore_signature() -> String:
	if not active() or not _spill_ready:
		return ""
	return "%.2f|%d" % [float(_levels.get("mhhw", 0.0)), _spill_n]


# ------------------------------------------------------------- the seabed

static func bathy_path(lat: float, lon: float, half: float) -> String:
	return "%s/bathy_%s_%s_%d_%d.json" % [BATHY_DIR, CoordToken.token(lat), CoordToken.token(lon),
		int(round(half)), BATHY_N]


## Terrarium depths over the base square from the cache: {grid, n, half}.
static func cached_bathy(lat: float, lon: float, half: float) -> Dictionary:
	var p := bathy_path(lat, lon, half)
	if not FileAccess.file_exists(p):
		return {}
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (d is Dictionary) or not ((d as Dictionary).get("grid", null) is Array):
		return {}
	var g := PackedFloat32Array()
	for v in (d as Dictionary)["grid"]:
		g.append(NAN if v == null else float(v))
	var n := int((d as Dictionary).get("n", 0))
	if g.size() != n * n:
		return {}
	return {"grid": g, "n": n, "half": half}


## Fetch Terrarium tiles over the base square once (keyed players have no
## seabed in their DEM); used from the next load.
func ensure_bathy() -> void:
	if _bathy_status != "idle" or _loader == null or not seabed_enabled():
		return
	var half := float(_loader.get("_half_extent"))
	if FileAccess.file_exists(bathy_path(_lat, _lon, half)):
		_bathy_status = "ready"
		return
	if not bool(_coarse.get("flat", false)):
		_bathy_status = "not needed"
		return
	var bbox := GeoMath.bbox_for(_lat, _lon, half)
	var plan: Dictionary = _ES.terrarium_plan(bbox, BATHY_N)
	var px := 256
	var w := int(plan["ntx"]) * px
	var hgt := int(plan["nty"]) * px
	var mosaic := PackedFloat32Array()
	mosaic.resize(w * hgt)
	mosaic.fill(NAN)
	_bathy_status = "loading"
	_bathy_tile(plan, 0, mosaic, w, hgt, bbox, half)


func _bathy_tile(plan: Dictionary, i: int, mosaic: PackedFloat32Array, w: int, hgt: int,
		bbox: Dictionary, half: float) -> void:
	var tiles: Array = plan["tiles"]
	if i >= tiles.size():
		var grid: PackedFloat32Array = _ES.sample_terrarium_mosaic(mosaic, w, hgt, int(plan["z"]),
			int(plan["x0"]), int(plan["y0"]), bbox, BATHY_N)
		var arr: Array = []
		for v in grid:
			arr.append(null if is_nan(v) else snappedf(v, 0.1))
		_write(bathy_path(_lat, _lon, half), JSON.stringify({"n": BATHY_N, "half": half, "z": int(plan["z"]),
			"source": "terrarium", "grid": arr}))
		_bathy_status = "ready"
		print("SeaLevelService: Terrarium seabed cached (%d tiles, z%d) — used from the next load" % [
			tiles.size(), int(plan["z"])])
		changed.emit()
		return
	var t: Vector2i = tiles[i]
	_fetch(_ES.TERRARIUM_URL % [int(plan["z"]), t.x, t.y], func(ok: bool, code: int, body: PackedByteArray) -> void:
		if not ok or code != 200:
			_bathy_status = "failed"
			changed.emit()
			return
		var hts: PackedFloat32Array = _ES.decode_terrarium_png(body)
		if hts.size() != 256 * 256:
			_bathy_status = "failed"
			changed.emit()
			return
		var ox := (t.x - int(plan["x0"])) * 256
		var oy := (t.y - int(plan["y0"])) * 256
		for row in 256:
			for col in 256:
				mosaic[(oy + row) * w + ox + col] = hts[row * 256 + col]
		_bathy_tile(plan, i + 1, mosaic, w, hgt, bbox, half), "terrain")


# ------------------------------------------------------------------- HTTP

func _fetch(url: String, cb: Callable, kind: String = "tides") -> void:
	_queue.append({"url": url, "cb": cb, "kind": kind})
	_pump()


func _pump() -> void:
	if _busy or _queue.is_empty() or _http == null:
		return
	var job0: Dictionary = _queue[0]
	if _IMAGERY.offline_for_test or SimkitMode.blocks(str(job0["kind"])):
		_queue.pop_front()
		(job0["cb"] as Callable).call_deferred(false, 0, PackedByteArray())
		_pump.call_deferred()
		return
	_busy = true
	var err := _http.request(str(job0["url"]))
	if err != OK:
		_busy = false
		_queue.pop_front()
		(job0["cb"] as Callable).call(false, 0, PackedByteArray())
		_pump()


func _on_http_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_busy = false
	if _queue.is_empty():
		return
	var job: Dictionary = _queue.pop_front()
	(job["cb"] as Callable).call(result == HTTPRequest.RESULT_SUCCESS, code, body)
	_pump()


func _exit_tree() -> void:
	if _chip != null and is_instance_valid(_chip):
		_chip.queue_free()
	if _spill_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_spill_task)
		_spill_task = -1
