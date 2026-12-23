extends Node

## ExtremeWeather — resolves which extreme-weather hazards are happening at any
## instant, as a PURE FUNCTION of absolute hours.
##
## Why not a CrisisEvent subclass. crisis_events/crisis_event_manager.gd is a
## stateful realtime FSM: it rolls triggers on real seconds and PAUSES every
## event whenever time_scale differs from 1x realtime (see its REALTIME_SCALE).
## That is right for a fire the player is standing next to, and wrong for
## weather — a three-day smoke event cannot blink out because the player fast-
## forwarded, and it must survive scrubbing the timeline backwards.
##
## This project's sun, moon, sky and weather are already pure functions of
## CelestialClock.get_absolute_hours(), which is exactly why the timeline scrubs
## in both directions for free. Extreme weather joins them: nothing is stored
## between frames, so replaying, scrubbing and prebaked challenge renders all
## agree by construction rather than by careful bookkeeping.
##
## Dependency direction is one-way: a crisis event may READ this director (a
## severe Red Flag raising fire probability would be a natural later feature);
## this director never reads crisis state.
##
## RESOLUTION LADDER, evaluated per hazard, highest-confidence first:
##   1. Alert spans   — NWS/IEM VTEC history, 1986..now, US only. Authoritative
##                      timing. Shaped into an hourly curve by layer 2.
##   2. Measured      — air-quality + weather series (added in the evaluator
##                      phase). Gives the curve its real peak, and can raise a
##                      hazard on its own below alert threshold.
##   3. Climatology   — deterministic synthesis, ONLY where layers 1 and 2 have
##                      no DATA (not merely no event), so a 1950s sim year still
##                      gets weather without inventing smoke onto a clean day.
##   4. blank()
##
## Offline / non-US / disabled behaviour: resolve_at() returns HazardState
## blank(), which is the identity element for every applier — so the world
## renders exactly as it did before this subsystem existed.

signal hazard_began(id: String, severity: float)
signal hazard_ended(id: String)
signal risk_profile_ready()
signal state_changed(state: Dictionary)

## IEM's VTEC record effectively begins in 1986.
const HIST_FIRST_YEAR := 1986

## resolve_at() memo granularity, in hours. Purely a performance device — the
## function is total and deterministic at any resolution, and the cache is
## dropped whenever anything it depends on changes.
const MEMO_QUANTUM_H := 1.0 / 60.0
## Inside a storm: a tornado is over the site for well under a minute (F-048 slice 6a).
const MEMO_STORM_QUANTUM_H := 2.0 / 3600.0
## Sized so a prebaked-challenge sweep (up to 20160 samples, each on its own
## quantum) fits without thrashing. Memory stays small because a quiet
## instant memoizes as a pointer to ONE shared blank dict (most instants are
## quiet); eviction drops the oldest quarter in a batch instead of the old
## clear-on-full, which a single bake wiped ~40 times over.
const MEMO_MAX_ENTRIES := 24000
const MEMO_EVICT_BATCH := 6000

## How often the live state is re-evaluated from the clock (seconds, real time).
const TICK_INTERVAL := 0.25

## Fraction of an alert span spent ramping in / out. A weather event arrives
## and leaves; a rectangular pulse reads as a bug.
const RAMP_IN_FRAC := 0.15
const RAMP_OUT_FRAC := 0.25

var _main_node: Node = null
var _tick_acc := 0.0

## Insertion order of memo keys, for batched FIFO eviction.
var _memo_keys: Array[int] = []
## The ONE blank every quiet instant memoizes to — never mutate it.
var _memo_blank: Dictionary = HazardState.blank()
## Scratch objects reused across samples: _sample_at + _climatology_severity
## used to allocate a fresh CelestialClock (and an RNG) PER SAMPLE — pure
## churn on the hottest path in the subsystem (a bake calls them ~20k times).
## Safe to share: abs_hours_to_date is pure and the RNG is reseeded per use.
var _scratch_clock: CelestialClock = CelestialClock.new()
var _scratch_rng := RandomNumberGenerator.new()
## Climatology stats memo: the ~11,700-call synchronous WeatherService sweep
## used to run on every settings-tab open (sometimes twice). Keyed by site +
## sim year so relocation/new data recomputes.
var _climo_cache: Dictionary = {}
var _coast_loader: WeakRef = null
var _climo_cache_key := ""

## hazard id -> Array[{from_abs, to_abs, base, id}], sorted by from_abs.
var _spans: Dictionary = {}
var _spans_zone := ""
var _spans_requested_zone := ""

var _profile: Dictionary = {}
var _profile_zone := ""
var _profile_ready := false

## Site-relative heat threshold, derived from local climatology — 38 C is a
## heatwave in Portland and a Tuesday in Phoenix, so an absolute threshold would
## either never fire in one place or never stop firing in the other.
var _heat_threshold_c := NAN
## Same for cold (F-048 1a): the wind chill only 2 % of the site's year is
## colder than (HazardEvaluators.cold_site_threshold). NAN until the profile is built.
var _cold_threshold_c := NAN
## Ice-storm bookkeeping. Whole hour -> Vector2(ice added mm, degrees above
## freezing) for that hour, and whole hour -> the ice on the ground then (the
## sum over the last ICE_WINDOW_H hours). Both pure in the loaded weather,
## cleared with the memo.
var _ice_term_cache: Dictionary = {}
var _ice_cache: Dictionary = {}
## Dust erodibility of the site's ground (HazardEvaluators.dust_ground_factor of
## its annual rainfall), set with the risk profile. NAN until then = 1.0.
var _dust_ground := NAN
## floor(abs hour) -> rain (mm) over the dry window ending at that hour. The
## window sum is ~25 WeatherService samples; one per whole hour keeps a bake
## sweep cheap, and it is cleared with the memo.
var _rain_window_cache: Dictionary = {}
## The weather and air-quality data the memo was worked out from.
var _data_sig := ""

## Hazards layer 3 (climatology synthesis) never invents. See _resolve_hazard.
const NO_SYNTHESIS: Array[String] = ["blizzard", "ice_storm", "cold_snap", "hailstorm", "thunderstorm", "flooding",
		"geomagnetic_storm", "blackout"]

## Manual override: {id, severity, from_abs, to_abs}. Never persisted — this is
## a testing/storytelling affordance, and a forced hazard surviving a reload
## would be indistinguishable from a bug.
var _forced: Dictionary = {}

## The world's storms (F-048): StormEvent records, saved per world. Pushed into
## StormOverlay, so the WEATHER has them, only while extreme weather is on.
var _storms: Array = []
var _storms_path := ""
var _storm_sig := ""

## The world's wildfires (F-048 slice 8a): WildfireEvent records, saved per world. Worked out by the
## WildfireRuntime (a Main child) only while extreme weather is on.
var _fires: Array = []
var _fires_path := ""
var _fire_sig := ""

## The world's floods (F-048 slice 9): FloodEvent records, saved per world. Worked out by the
## FloodRuntime (a Main child) only while extreme weather is on.
var _floods: Array = []
var _floods_path := ""
var _flood_sig := ""

## The world's solar storms (F-048 slice 13): SolarStormEvent records, saved per world. Laid over the real
## Kp series (SolarStormOverlay) only while extreme weather is on.
var _solars: Array = []
var _solars_path := ""
## The player's own power cuts (F-061 P6): they work with extreme weather off too.
var _outages: Array = []
var _outages_path := ""
## Moves when a power cut is added, moved or removed (the house timelines key on it).
var outage_rev := 0
var _solar_sig := ""
## round(abs hours * 60) -> how far the grid is down. Cleared with the memo.
var _grid_cache: Dictionary = {}
## The last grid_power given to the shader (1 = on). A getter, since a global cannot be read back.
var _grid_pushed := 1.0
var _grid_down := false
var _grid_toast_ms := -100000

var _memo: Dictionary = {}
var _state: Dictionary = {}
var _active_ids: Dictionary = {}


func _ready() -> void:
	_state = HazardState.blank()
	ExtremeWeatherPrefs.ensure_loaded()
	set_process(true)
	var svc := _alert_service()
	if svc != null and svc.has_signal("all_hist_years_ready"):
		svc.all_hist_years_ready.connect(_on_zone_history_ready)
	# A sky month (weather code, CAPE) arriving changes what hail, thunder and
	# freezing rain can see; the director only ever PEEKS at them.
	var wsv := get_node_or_null("/root/WeatherService")
	if wsv != null and wsv.has_signal("sky_weather_ready"):
		wsv.sky_weather_ready.connect(_on_sky_weather_ready)
	# A Kp month or the forecast arriving changes what a solar storm and the grid can see.
	var spw := get_node_or_null("/root/SpaceWeather")
	if spw != null and spw.has_signal("updated"):
		spw.updated.connect(invalidate)


func _process(delta: float) -> void:
	_tick_acc += delta
	if _tick_acc < TICK_INTERVAL:
		return
	_tick_acc = 0.0
	_resolve_main()
	if _main_node == null:
		_storm_sig = ""
		_fire_sig = ""
		_flood_sig = ""
		_solar_sig = ""
		StormOverlay.clear()
		SolarStormOverlay.clear()
		_set_grid_power(1.0)
		return
	_maybe_request_history()
	_load_storms()
	_push_storms()
	_load_fires()
	_push_fires()
	_load_floods()
	_push_floods()
	_load_solars()
	_push_solars()
	_load_outages()
	# Build the climatology profile as soon as Main and the weather series are
	# up, rather than waiting on alert history. Most sites have no NWS zone at
	# all, and a zone that never resolves would otherwise leave the settings tab
	# reading "Loading…" forever with every hazard UNKNOWN.
	var ws := get_node_or_null("/root/WeatherService")
	if not _profile_ready and ws != null and _full_weather_year(ws) > 0:
		refresh_risk_profile()
	var aq := get_node_or_null("/root/AirQualityService")
	var sig := "%s|%s|%s" % [ws.get("data_rev") if ws != null else 0,
		aq.get("_start_abs") if aq != null else 0, aq.get("_fetched_unix") if aq != null else 0]
	if sig != _data_sig:
		_data_sig = sig
		invalidate()
	var abs_h := _current_abs_hours()
	if is_nan(abs_h):
		return
	var next := resolve_at(abs_h)
	_diff_and_emit(next)
	_state = next
	_push_grid_power(abs_h)


## --- public API --------------------------------------------------------------

## The hazard state at an arbitrary instant. Pure with respect to loaded data:
## calling it twice with the same argument returns the same dict, and calling it
## with a decreasing sequence returns the same values it returned going up.
func resolve_at(abs_hours: float) -> Dictionary:
	if not is_finite(abs_hours):
		return HazardState.blank()
	# A FORCED preview works with the master switch OFF: the Preview button
	# used to permanently flip GameplayRules.extreme_weather_enabled + the
	# per-hazard prefs just to be visible, then never restored either —
	# "not saved" was only half true. Disabled AND unforced still resolves
	# blank (the identity the selftest pins).
	if not is_enabled() and _forced.is_empty():
		return HazardState.blank()

	var sw := StormOverlay.weight(abs_hours)
	var key := int(round(abs_hours / MEMO_QUANTUM_H))
	if sw > 0.0:
		# A storm that changes over minutes (a hurricane) keeps a minute's key, not 2 s: days of 2 s keys
		# would only churn the memo's cap. A passing front or vortex keeps the fine step.
		key = -int(round(abs_hours / (MEMO_QUANTUM_H if StormOverlay.slow else MEMO_STORM_QUANTUM_H)))
	if _memo.has(key):
		return _memo[key]

	var states: Array = []
	if is_enabled():
		var sample := _sample_at(abs_hours)
		for id: String in HazardCatalog.simulated_ids():
			var s := {}
			if ExtremeWeatherPrefs.is_active(id):
				s = _resolve_hazard(id, abs_hours, sample)
			elif id == "wildfire_smoke" and sample.has("fire_smoke"):
				# That switch is about smoke in the air-quality data. A fire the player lit here counts.
				s = _fire_state(sample)
			elif id == "flooding" and sample.has("flood_depth_m"):
				# Water the player's own flood put on the ground counts whatever that switch says.
				s = _flood_state(sample)
			else:
				continue
			if HazardState.is_active(s):
				states.append(s)

	var forced := _forced_state_at(abs_hours)
	if not forced.is_empty():
		states.append(forced)

	# Quiet instant: memoize the ONE shared blank rather than a fresh dict —
	# most instants are quiet, so a 20k-sample sweep stores 20k pointers.
	var out := _memo_blank if states.is_empty() else HazardState.combine_all(states)
	# Inside a storm the weather's wind already IS the storm's, so the hazard it
	# raised must not multiply what the trees see by it again.
	if sw > 0.0 and not states.is_empty():
		out = without_wind_twice(out, sw)
	if _memo.size() >= MEMO_MAX_ENTRIES:
		for _i in mini(MEMO_EVICT_BATCH, _memo_keys.size()):
			_memo.erase(_memo_keys.pop_front())
	_memo[key] = out
	_memo_keys.append(key)
	return out


## The state at the live playhead, refreshed on the tick.
func current() -> Dictionary:
	return _state if not _state.is_empty() else HazardState.blank()


func current_severity() -> float:
	return float(current().get("severity", 0.0))


func is_enabled() -> bool:
	var gr := GameplayRulesImpl.from_tree(get_tree())
	if gr == null:
		return false
	return gr.is_extreme_weather_enabled()


func set_enabled(on: bool) -> void:
	var gr := GameplayRulesImpl.from_tree(get_tree())
	if gr != null:
		gr.extreme_weather_enabled = on
	invalidate()


## Drop the memo and the live state. Call after ANY change to prefs, location,
## or loaded data — a cached severity outliving its inputs is the one way a pure
## function can still go wrong.
func invalidate() -> void:
	_drop_caches()
	# A live state stands for one more frame and is then worked out again. It
	# used to go blank until the next tick, so a storm blinked off for up to a
	# quarter second whenever alert history or weather data arrived.
	_tick_acc = TICK_INTERVAL
	if not is_inside_tree() or (not is_enabled() and _forced.is_empty()):
		_state = HazardState.blank()


## The worked-out answers only.
func _drop_caches() -> void:
	_memo.clear()
	_memo_keys.clear()
	_rain_window_cache.clear()
	_ice_term_cache.clear()
	_ice_cache.clear()
	_grid_cache.clear()


## Force a hazard on for a window starting now — the review affordance that
## makes this feature testable at a site where nothing is currently happening.
## Deliberately not persisted.
func force_hazard(id: String, severity: float, duration_h: float = 6.0) -> void:
	if not HazardCatalog.is_simulated(id):
		push_warning("ExtremeWeather: '%s' has no resolver; cannot force it." % id)
		return
	var now := _current_abs_hours()
	if is_nan(now):
		# An unresolved clock used to plant the window at absolute hour ZERO —
		# year 1, where the preview would never be seen. Refuse loudly instead.
		push_warning("ExtremeWeather: clock not resolved yet — try Preview again in a moment.")
		return
	var dur := maxf(duration_h, 0.01)
	# Anchor the window so NOW sits at the START OF THE PLATEAU. The pulse is
	# still _span_shape-ramped (scrubbing back through it shows a real
	# arrival, and it fades out at the end), but the player pressing Preview
	# must see the full effect IMMEDIATELY — starting the ramp at `now` made a
	# 6 h preview invisible for its first sim-hour, which at low time scales
	# is minutes of real time staring at a clear sky (and read as "Preview is
	# broken" in the capture harness's severity dump).
	var lead := dur * RAMP_IN_FRAC
	_forced = {
		"id": id,
		"severity": clampf(severity, 0.0, 1.0),
		"from_abs": now - lead,
		"to_abs": now - lead + dur,
	}
	invalidate()


func clear_forced() -> void:
	_forced = {}
	invalidate()


func has_forced() -> bool:
	return not _forced.is_empty()


## --- storms with a place and a path (F-048) ----------------------------------

func storm_events() -> Array:
	return _storms.duplicate(true)


## Replaces the list (through StormEvent.clean_list) and saves it with the world.
func set_storm_events(events: Array) -> void:
	_resolve_main()
	_load_storms()
	_storms = StormEvent.clean_list(events)
	_save_storms()
	_push_storms()


## The record as kept ({} = refused). One with the same id is replaced.
func add_storm_event(raw: Dictionary) -> Dictionary:
	var ev := StormEvent.clean(raw)
	if ev.is_empty():
		return {}
	var list := storm_events().filter(func(e: Dictionary) -> bool: return e["id"] != ev["id"])
	if list.size() >= StormEvent.MAX_EVENTS:
		return {}
	list.append(ev)
	set_storm_events(list)
	return ev.duplicate(true)


## --- generated disasters (F-048 slice 11) -----------------------------------------

## How many more of each list a generator may fill: the lists' own caps less what the player put there
## (their own storms, real ones, anything not generated).
func generated_room() -> Dictionary:
	_resolve_main()
	_load_storms()
	_load_fires()
	_load_floods()
	_load_solars()
	return {"storm": StormEvent.MAX_EVENTS - _count_not_generated(_storms),
		"wildfire": WildfireEvent.MAX - _count_not_generated(_fires),
		"flood": FloodEvent.MAX - _count_not_generated(_floods),
		"solar": SolarStormEvent.MAX - _count_not_generated(_solars)}


static func _count_not_generated(list: Array) -> int:
	var n := 0
	for e: Variant in list:
		if str((e as Dictionary).get("source", "")) != "generated":
			n += 1
	return n


static func _not_generated(list: Array) -> Array:
	return list.filter(func(e: Dictionary) -> bool: return str(e.get("source", "")) != "generated")


## Puts a batch of generated disasters in the world, replacing the earlier generated ones in the three
## lists and never touching anything else. `list` = [{type "storm" | "wildfire" | "flood", record, at_h}].
## Each list is written ONCE (one save, one invalidate). Returns {added, left_out, storm, wildfire, flood}:
## what does not fit (the soonest are kept) is counted in left_out.
func add_generated(list: Array) -> Dictionary:
	var room := generated_room()
	var keep := {"storm": _not_generated(_storms), "wildfire": _not_generated(_fires), "flood": _not_generated(_floods),
		"solar": _not_generated(_solars)}
	var had_generated := _storms.size() != (keep["storm"] as Array).size()
	had_generated = had_generated or _fires.size() != (keep["wildfire"] as Array).size()
	had_generated = had_generated or _floods.size() != (keep["flood"] as Array).size()
	had_generated = had_generated or _solars.size() != (keep["solar"] as Array).size()
	var items := list.duplicate()
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("at_h", 0.0)) < float(b.get("at_h", 0.0)))
	var out := {"added": 0, "left_out": 0, "storm": 0, "wildfire": 0, "flood": 0, "solar": 0}
	for it: Dictionary in items:
		var t := str(it.get("type", ""))
		if not keep.has(t) or not (it.get("record") is Dictionary):
			continue
		if int(out[t]) >= int(room[t]):
			out["left_out"] = int(out["left_out"]) + 1
			continue
		(keep[t] as Array).append((it["record"] as Dictionary).duplicate(true))
		out[t] = int(out[t]) + 1
		out["added"] = int(out["added"]) + 1
	if int(out["added"]) > 0 or had_generated:
		set_storm_events(keep["storm"])
		set_wildfires(keep["wildfire"])
		set_floods(keep["flood"])
		set_solar_storms(keep["solar"])
	return out


## Takes every generated disaster out of the world. How many went.
func clear_generated() -> int:
	_resolve_main()
	_load_storms()
	_load_fires()
	_load_floods()
	_load_solars()
	var st := _not_generated(_storms)
	var fi := _not_generated(_fires)
	var fl := _not_generated(_floods)
	var so := _not_generated(_solars)
	var n := (_storms.size() - st.size()) + (_fires.size() - fi.size()) + (_floods.size() - fl.size()) \
		+ (_solars.size() - so.size())
	if n > 0:
		set_storm_events(st)
		set_wildfires(fi)
		set_floods(fl)
		set_solar_storms(so)
	return n


func remove_storm_event(id: String) -> bool:
	var list := storm_events().filter(func(e: Dictionary) -> bool: return e["id"] != id)
	if list.size() == _storms.size():
		return false
	set_storm_events(list)
	return true


## A hazard state with its wind multipliers given up by `w`. A copy: states are
## memoised and shared.
static func without_wind_twice(hz: Dictionary, w: float) -> Dictionary:
	var out := hz.duplicate()
	for k: String in ["wind_mult", "gust_mult"]:
		out[k] = lerpf(float(hz.get(k, 1.0)), 1.0, clampf(w, 0.0, 1.0))
	return out


## The list of the world that is open now.
func _load_storms() -> void:
	var ld := TerrainSurfaceQuery.find_terrain_loader(_main_node) if _main_node != null else null
	var path := ""
	if ld != null:
		var lat: Variant = ld.get("_lat")
		var lon: Variant = ld.get("_lon")
		if lat is float and lon is float and not (is_zero_approx(lat) and is_zero_approx(lon)):
			path = WorldPaths.site_file("storm_events", float(lat), float(lon))
	if path == _storms_path:
		return
	_storms_path = path
	_storms = []
	if not path.is_empty() and FileAccess.file_exists(path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if d is Dictionary:
			_storms = StormEvent.clean_list((d as Dictionary).get("events", []))


func _save_storms() -> void:
	if _storms_path.is_empty():
		return
	if _storms.is_empty():
		if FileAccess.file_exists(_storms_path):
			DirAccess.remove_absolute(_storms_path)
		return
	var f := FileAccess.open(_storms_path, FileAccess.WRITE)
	if f != null:
		# Full precision: an absolute hour is 1.8e7 and a tornado lasts minutes.
		f.store_string(JSON.stringify({"v": 1, "events": _storms}, "\t", true, true))


## Hands the storms to the weather when the list, the switch or the site moved.
func _push_storms() -> void:
	var on := not _storms.is_empty() and is_enabled()
	var at := SiteCentre.xz(_main_node) if on else Vector2.ZERO
	var sig := "%s|%d|%d" % [hash(_storms), roundi(at.x / 50.0), roundi(at.y / 50.0)] if on else ""
	if sig == _storm_sig:
		return
	_storm_sig = sig
	if on:
		StormOverlay.set_events(_storms, at)
	else:
		StormOverlay.clear()
	# Everything that keeps answers worked out from the weather compares this.
	var ws := get_node_or_null("/root/WeatherService")
	if ws != null:
		ws.set("data_rev", int(ws.get("data_rev")) + 1)
	invalidate()


## --- wildfires (F-048 slice 8a) ---------------------------------------------------

func wildfires() -> Array:
	return _fires.duplicate(true)


func set_wildfires(events: Array) -> void:
	_load_fires()
	_fires = WildfireEvent.clean_list(events)
	_save_fires()
	_push_fires()


## Adds a wildfire (an id is made when the record has none). The record kept, {} when refused.
func add_wildfire(raw: Dictionary) -> Dictionary:
	var ev := WildfireEvent.clean(raw)
	if ev.is_empty():
		return {}
	var list := wildfires().filter(func(e: Dictionary) -> bool: return e["id"] != ev["id"])
	list.append(ev)
	if list.size() > WildfireEvent.MAX:
		return {}
	set_wildfires(list)
	return ev


func remove_wildfire(id: String) -> bool:
	var list := wildfires().filter(func(e: Dictionary) -> bool: return e["id"] != id)
	if list.size() == _fires.size():
		return false
	set_wildfires(list)
	return true


func fire_runtime() -> WildfireRuntime:
	return WildfireRuntime.find(_main_node)


func _load_fires() -> void:
	var ld := TerrainSurfaceQuery.find_terrain_loader(_main_node) if _main_node != null else null
	var path := ""
	if ld != null:
		var lat: Variant = ld.get("_lat")
		var lon: Variant = ld.get("_lon")
		if lat is float and lon is float and not (is_zero_approx(lat) and is_zero_approx(lon)):
			path = WorldPaths.site_file("wildfires", float(lat), float(lon))
	if path == _fires_path:
		return
	_fires_path = path
	_fires = []
	if not path.is_empty() and FileAccess.file_exists(path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if d is Dictionary:
			_fires = WildfireEvent.clean_list((d as Dictionary).get("events", []))


func _save_fires() -> void:
	if _fires_path.is_empty():
		return
	if _fires.is_empty():
		if FileAccess.file_exists(_fires_path):
			DirAccess.remove_absolute(_fires_path)
		return
	var f := FileAccess.open(_fires_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"v": 1, "events": _fires}, "\t", true, true))


## Hands the fires to the runtime when the list, the switch or the site moved.
func _push_fires() -> void:
	var on := not _fires.is_empty() and is_enabled()
	var at := SiteCentre.xz(_main_node) if on else Vector2.ZERO
	var sig := "%s|%d|%d" % [hash(_fires), roundi(at.x / 50.0), roundi(at.y / 50.0)] if on else ""
	if sig == _fire_sig:
		return
	_fire_sig = sig
	var rt := WildfireRuntime.find(_main_node)
	if on:
		if rt == null:
			rt = WildfireRuntime.new()
			rt.name = WildfireRuntime.NODE_NAME
			_main_node.add_child(rt)
			rt.map_ready.connect(func(_id: String) -> void: invalidate())
		rt.set_events(_fires, _main_node)
		# The fires seen (F-048 slices 8b, 8c): the plume, the flames and the burnt ground.
		if WildfireVfx.find(_main_node) == null:
			var vfx := WildfireVfx.new()
			vfx.name = WildfireVfx.NODE_NAME
			_main_node.add_child(vfx)
	elif rt != null:
		rt.set_events([], _main_node)
	invalidate()


## What the fires add to a sample: `fire_smoke` (0..1) and `fire_front_m`, only once a fire is worked out.
func _fire_sample(abs_hours: float, out: Dictionary) -> void:
	if _fires.is_empty() or not is_enabled():
		return
	var rt := WildfireRuntime.find(_main_node)
	if rt == null:
		return
	var s := rt.smoke_at_site(abs_hours)
	if is_nan(s):
		return
	out["fire_smoke"] = s
	var fm := rt.near_front_at_site(abs_hours)
	if is_finite(fm):
		out["fire_front_m"] = fm


## --- solar storms (F-048 slice 13) ---------------------------------------------------

func solar_storms() -> Array:
	return _solars.duplicate(true)


func set_solar_storms(events: Array) -> void:
	_load_solars()
	_solars = SolarStormEvent.clean_list(events)
	_save_solars()
	_push_solars()


## Adds a solar storm (an id is made when the record has none). The record kept, {} when refused (it
## cannot be a storm, or the player already holds SolarStormEvent.MAX_OWN of their own).
func add_solar_storm(raw: Dictionary) -> Dictionary:
	_load_solars()
	var ev := SolarStormEvent.clean(raw)
	if ev.is_empty():
		return {}
	var list := solar_storms().filter(func(e: Dictionary) -> bool: return e["id"] != ev["id"])
	if str(ev.get("source", "")) != "generated" and _count_not_generated(list) >= SolarStormEvent.MAX_OWN:
		return {}
	list.append(ev)
	if list.size() > SolarStormEvent.MAX:
		return {}
	set_solar_storms(list)
	return ev


func remove_solar_storm(id: String) -> bool:
	var list := solar_storms().filter(func(e: Dictionary) -> bool: return e["id"] != id)
	if list.size() == _solars.size():
		return false
	set_solar_storms(list)
	return true


func _load_solars() -> void:
	var ld := TerrainSurfaceQuery.find_terrain_loader(_main_node) if _main_node != null else null
	var path := ""
	if ld != null:
		var lat: Variant = ld.get("_lat")
		var lon: Variant = ld.get("_lon")
		if lat is float and lon is float and not (is_zero_approx(lat) and is_zero_approx(lon)):
			path = WorldPaths.site_file("solar_storms", float(lat), float(lon))
	if path == _solars_path:
		return
	_solars_path = path
	_solars = []
	if not path.is_empty() and FileAccess.file_exists(path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if d is Dictionary:
			_solars = SolarStormEvent.clean_list((d as Dictionary).get("events", []))


func _save_solars() -> void:
	if _solars_path.is_empty():
		return
	if _solars.is_empty():
		if FileAccess.file_exists(_solars_path):
			DirAccess.remove_absolute(_solars_path)
		return
	var f := FileAccess.open(_solars_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"v": 1, "events": _solars}, "\t", true, true))


## The site clock's zone for converting a record's hours to Unix time (the scratch clock follows the site).
func _site_clock() -> CelestialClock:
	if _main_node != null and is_instance_valid(_main_node):
		var lon: Variant = _main_node.get("longitude")
		if lon != null:
			_scratch_clock.longitude = float(lon)
	return _scratch_clock


## Hands the records to SolarStormOverlay (so the Kp, the aurora and the globe have them) when the list,
## the switch or the site moved.
func _push_solars() -> void:
	var on := not _solars.is_empty() and is_inside_tree() and is_enabled() and _main_node != null
	var sig := "%s|%d" % [hash(_solars), roundi(float(_main_node.get("longitude")) * 100.0)] if on else ""
	if sig == _solar_sig:
		return
	_solar_sig = sig
	if on:
		var clk := _site_clock()
		var entries: Array = []
		for e: Dictionary in _solars:
			entries.append({"ev": e, "unix0": SiteTime.site_abs_to_unix(clk, SolarStormEvent.start_h(e))})
		SolarStormOverlay.set_entries(entries)
	else:
		SolarStormOverlay.clear()
	invalidate()


## Unix time of an absolute hour on the site's clock.
func _unix_of(abs_hours: float) -> float:
	return SiteTime.site_abs_to_unix(_site_clock(), abs_hours)


## How far the grid is down at `abs_hours` (0..1): the world's own storms. The real Kp record never fails the
## grid by itself: most real G5 nights did not (May 2024); the real outages come in as replay records.
func _grid_sev(abs_hours: float) -> float:
	var key := int(round(abs_hours * 60.0))
	if _grid_cache.has(key):
		return float(_grid_cache[key])
	var sev := 0.0
	for e: Dictionary in _solars:
		sev = maxf(sev, SolarStormEvent.blackout_sev(e, abs_hours))
	if _grid_cache.size() > 8192:
		_grid_cache.clear()
	_grid_cache[key] = sev
	return sev


## What the solar storms and the Kp add to a sample: `kp` + `kp_source`, and `grid_down`.
func _space_sample(abs_hours: float, out: Dictionary) -> void:
	if _main_node == null or not is_instance_valid(_main_node):
		return
	var unix := _unix_of(abs_hours)
	var spw := get_node_or_null("/root/SpaceWeather")
	if spw != null and spw.has_method("kp_at"):
		var r: Dictionary = spw.call("kp_at", unix)
		out["kp"] = float(r.get("kp", 0.0))
		out["kp_source"] = str(r.get("source", "assumed"))
	elif not SolarStormOverlay.idle():
		var e := SolarStormOverlay.kp_at(unix)
		if e > 0.0:
			out["kp"] = e
			out["kp_source"] = "event"
	out["grid_down"] = _grid_sev(abs_hours)


## How far the grid is down at an instant, for anything that wants to know (0..1): the same number the
## blackout hazard has, and the same the town's lights follow.
func grid_down_at(abs_hours: float) -> float:
	# The player's own power cut, before the switch: it works with disasters off.
	if OutageEvent.down_at(_outages, abs_hours):
		return 1.0
	var sev := 0.0
	if is_enabled() and ExtremeWeatherPrefs.is_active("blackout"):
		sev = _grid_sev(abs_hours)
	if not _forced.is_empty() and str(_forced.get("id", "")) == "blackout" \
			and abs_hours >= float(_forced["from_abs"]) and abs_hours <= float(_forced["to_abs"]):
		sev = maxf(sev, float(_forced["severity"]) * _span_shape(_forced, abs_hours))
	return clampf(sev, 0.0, 1.0)


## The `grid_power` shader global as last given (1 = the grid is up).
func grid_power_pushed() -> float:
	return _grid_pushed


func _set_grid_power(v: float) -> void:
	if absf(v - _grid_pushed) > 0.004 or (v == 1.0 and _grid_pushed != 1.0):
		_grid_pushed = v
		RenderingServer.global_shader_parameter_set("grid_power", v)


func _push_grid_power(abs_hours: float) -> void:
	var down := grid_down_at(abs_hours)
	_set_grid_power(1.0 - down)
	# Said once when it goes and when it is back (at most one word a few seconds: a scrub across it
	# must not make a pile of toasts).
	var was := _grid_down
	if down >= 0.5:
		_grid_down = true
	elif down < 0.2:
		_grid_down = false
	if was == _grid_down or not ExtremeWeatherPrefs.notify:
		return
	var now := Time.get_ticks_msec()
	if now - _grid_toast_ms < 4000:
		return
	_grid_toast_ms = now
	if _main_node != null and _main_node.has_method("show_toast"):
		if _grid_down:
			_main_node.call("show_toast", "%s The grid is down. The town goes dark; a system of your own keeps its lights." % HazardCatalog.icon("blackout"), 2, 7.0)  # ToastUI.Level.WARN
		else:
			_main_node.call("show_toast", "%s The grid is back." % HazardCatalog.icon("blackout"), 0, 5.0)  # ToastUI.Level.INFO


## --- the player's power cuts (F-061 P6) -------------------------------------------

func outages() -> Array:
	_resolve_main()
	_load_outages()
	return _outages.duplicate(true)


func set_outages(list: Array) -> void:
	_resolve_main()
	_load_outages()
	_outages = OutageEvent.clean_list(list)
	_save_outages()
	outage_rev += 1
	invalidate()


## Adds a power cut. The record kept, {} when refused (not a cut, or OutageEvent.MAX already).
func add_outage(raw: Dictionary) -> Dictionary:
	var ev := OutageEvent.clean(raw)
	if ev.is_empty():
		return {}
	var list := outages().filter(func(e: Dictionary) -> bool: return e["id"] != ev["id"])
	if list.size() >= OutageEvent.MAX:
		return {}
	list.append(ev)
	set_outages(list)
	return ev


## Rename, move or change the length of one: patch keys from_h, hours, label.
func edit_outage(id: String, patch: Dictionary) -> bool:
	var list := outages()
	if not list.any(func(e: Dictionary) -> bool: return str(e["id"]) == id):
		return false
	set_outages(OutageEvent.edited(list, id, patch))
	return true


func remove_outage(id: String) -> bool:
	var list := outages().filter(func(e: Dictionary) -> bool: return e["id"] != id)
	if list.size() == _outages.size():
		return false
	set_outages(list)
	return true


## The spans [{from_h, to_h}] the grid is down (0.5 or more) between a_h and b_h, joined: the
## player's cuts, a solar storm's blackout (with extreme weather and the hazard on), a blackout
## preview. What a house with its own service reads.
func grid_outage_spans(a_h: float, b_h: float) -> Array:
	_load_outages()
	var spans: Array = []
	for e: Dictionary in _outages:
		if float(e["to_h"]) > a_h and float(e["from_h"]) < b_h:
			spans.append({"from_h": float(e["from_h"]), "to_h": float(e["to_h"])})
	if is_enabled() and ExtremeWeatherPrefs.is_active("blackout"):
		var half := SolarStormEvent.BLACKOUT_RAMP_H * 0.5
		for so: Dictionary in _solars:
			var w := SolarStormEvent.blackout_window(so)
			if w.size() == 2:
				var f := float(w[0])
				var t := float(w[1])
				var r := minf(SolarStormEvent.BLACKOUT_RAMP_H, (t - f) * 0.5) * 0.5
				if r > 0.0 and t - r > f + r and t - r > a_h and f + r < b_h:
					spans.append({"from_h": f + minf(r, half), "to_h": t - minf(r, half)})
	if not _forced.is_empty() and str(_forced.get("id", "")) == "blackout" and float(_forced["severity"]) >= 0.5:
		var fa := float(_forced["from_abs"])
		var fb := float(_forced["to_abs"])
		var dur := fb - fa
		if dur > 0.0:
			var u := _smooth_inverse(0.5 / float(_forced["severity"]))
			spans.append({"from_h": fa + dur * RAMP_IN_FRAC * u, "to_h": fb - dur * RAMP_OUT_FRAC * u})
	return OutageEvent.merged(spans)


## x in 0..1 where smoothstep(0, 1, x) = y.
static func _smooth_inverse(y: float) -> float:
	var lo := 0.0
	var hi := 1.0
	for _i in 40:
		var m := (lo + hi) * 0.5
		if smoothstep(0.0, 1.0, m) < y:
			lo = m
		else:
			hi = m
	return (lo + hi) * 0.5


func _load_outages() -> void:
	var ld := TerrainSurfaceQuery.find_terrain_loader(_main_node) if _main_node != null else null
	var path := ""
	if ld != null:
		var lat: Variant = ld.get("_lat")
		var lon: Variant = ld.get("_lon")
		if lat is float and lon is float and not (is_zero_approx(lat) and is_zero_approx(lon)):
			path = WorldPaths.site_file("outages", float(lat), float(lon))
	if path == _outages_path:
		return
	_outages_path = path
	_outages = []
	outage_rev += 1
	if not path.is_empty() and FileAccess.file_exists(path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if d is Dictionary:
			_outages = OutageEvent.clean_list((d as Dictionary).get("events", []))


func _save_outages() -> void:
	if _outages_path.is_empty():
		return
	if _outages.is_empty():
		if FileAccess.file_exists(_outages_path):
			DirAccess.remove_absolute(_outages_path)
		return
	var f := FileAccess.open(_outages_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"v": 1, "events": _outages}, "\t", true, true))


## --- floods (F-048 slice 9) ---------------------------------------------------------

func floods() -> Array:
	return _floods.duplicate(true)


func set_floods(events: Array) -> void:
	_load_floods()
	_floods = FloodEvent.clean_list(events)
	_save_floods()
	_push_floods()


## Adds a flood (an id is made when the record has none). The record kept, {} when refused.
func add_flood(raw: Dictionary) -> Dictionary:
	var ev := FloodEvent.clean(raw)
	if ev.is_empty():
		return {}
	var list := floods().filter(func(e: Dictionary) -> bool: return e["id"] != ev["id"])
	list.append(ev)
	if list.size() > FloodEvent.MAX:
		return {}
	set_floods(list)
	return ev


func remove_flood(id: String) -> bool:
	var list := floods().filter(func(e: Dictionary) -> bool: return e["id"] != id)
	if list.size() == _floods.size():
		return false
	set_floods(list)
	return true


func flood_runtime() -> FloodRuntime:
	return FloodRuntime.find(_main_node)


func _load_floods() -> void:
	var ld := TerrainSurfaceQuery.find_terrain_loader(_main_node) if _main_node != null else null
	var path := ""
	if ld != null:
		var lat: Variant = ld.get("_lat")
		var lon: Variant = ld.get("_lon")
		if lat is float and lon is float and not (is_zero_approx(lat) and is_zero_approx(lon)):
			path = WorldPaths.site_file("floods", float(lat), float(lon))
	if path == _floods_path:
		return
	_floods_path = path
	_floods = []
	if not path.is_empty() and FileAccess.file_exists(path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if d is Dictionary:
			_floods = FloodEvent.clean_list((d as Dictionary).get("events", []))


func _save_floods() -> void:
	if _floods_path.is_empty():
		return
	if _floods.is_empty():
		if FileAccess.file_exists(_floods_path):
			DirAccess.remove_absolute(_floods_path)
		return
	var f := FileAccess.open(_floods_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"v": 1, "events": _floods}, "\t", true, true))


## Hands the floods to the runtime when the list, the switch or the site moved.
func _push_floods() -> void:
	var on := not _floods.is_empty() and is_enabled()
	var at := SiteCentre.xz(_main_node) if on else Vector2.ZERO
	var sig := "%s|%d|%d" % [hash(_floods), roundi(at.x / 50.0), roundi(at.y / 50.0)] if on else ""
	if sig == _flood_sig:
		return
	_flood_sig = sig
	var rt := FloodRuntime.find(_main_node)
	if on:
		if rt == null:
			rt = FloodRuntime.new()
			rt.name = FloodRuntime.NODE_NAME
			_main_node.add_child(rt)
			rt.map_ready.connect(func(_id: String) -> void: invalidate())
		rt.set_events(_floods, _main_node)
	elif rt != null:
		rt.set_events([], _main_node)
	invalidate()


## What the floods add to a sample: `flood_depth_m` (the water over the site) and `flood_near_m` (the
## distance to flooded ground within 300 m), only once a flood is worked out.
func _flood_sample(abs_hours: float, out: Dictionary) -> void:
	if _floods.is_empty() or not is_enabled():
		return
	var rt := FloodRuntime.find(_main_node)
	if rt == null:
		return
	var d := rt.site_depth(abs_hours)
	if is_nan(d):
		return
	out["flood_depth_m"] = d
	var nr := rt.site_near(abs_hours)
	if is_finite(nr):
		out["flood_near_m"] = nr


## Live info for the preview badge: {id, label, severity, from_abs, to_abs}.
## Empty when nothing is forced.
func forced_info() -> Dictionary:
	if _forced.is_empty():
		return {}
	return {
		"id": str(_forced["id"]),
		"label": HazardCatalog.display_name(str(_forced["id"])),
		"severity": float(_forced["severity"]),
		"from_abs": float(_forced["from_abs"]),
		"to_abs": float(_forced["to_abs"]),
	}


## Retune a running preview's severity without moving its window — the panel's
## severity slider is live while a preview runs.
func update_forced_severity(severity: float) -> void:
	if _forced.is_empty():
		return
	_forced["severity"] = clampf(severity, 0.0, 1.0)
	invalidate()


## {hazard_id -> risk entry}; empty until the zone history resolves. See
## HazardRiskProfile for the entry shape.
func risk_profile() -> Dictionary:
	return _profile


func is_risk_profile_ready() -> bool:
	return _profile_ready


## True when the profile came from real alert history rather than climatology.
func risk_profile_is_observed() -> bool:
	return not _spans_zone.is_empty()


func risk_profile_zone() -> String:
	return _profile_zone


## Recompute the profile from whatever data is currently loaded. Safe to call
## repeatedly; the settings tab calls it on open and on Refresh.
func refresh_risk_profile() -> void:
	_profile_ready = false
	var ugc := _zone()
	var svc := _alert_service()
	var vtec: Dictionary = {}
	if not ugc.is_empty() and svc != null and svc.has_method("has_zone_history") \
			and bool(svc.call("has_zone_history", ugc)):
		var events: Dictionary = svc.call("get_all_alert_events", ugc)
		var this_year := _current_year()
		vtec = HazardRiskProfile.from_vtec_history(events, HIST_FIRST_YEAR, this_year)
		_profile_zone = ugc
	var stats := _climatology_stats()
	# A heatwave is heat unusual FOR THIS SITE. Anchor a few degrees below the
	# site's own annual maximum: the hottest hours of a normal year sit at the
	# top of the ordinary range, and a heatwave is what exceeds it.
	var smax := float(stats.get("summer_max_c", NAN))
	_heat_threshold_c = (smax - 4.0) if is_finite(smax) else NAN
	_cold_threshold_c = float(stats.get("cold_chill_c", NAN))
	_dust_ground = HazardEvaluators.dust_ground_factor(
		float(stats.get("annual_precip_mm", NAN)))
	var climo := HazardRiskProfile.from_climatology(stats)
	_profile = HazardRiskProfile.merge(vtec, climo) if not vtec.is_empty() else climo
	_profile_ready = true
	invalidate()
	risk_profile_ready.emit()


## --- resolution --------------------------------------------------------------

## One hazard's state at an instant, resolved down the four-layer ladder.
func _resolve_hazard(id: String, abs_hours: float, sample: Dictionary) -> Dictionary:
	var source := "none"
	var sev := 0.0

	# Layer 2 — measured drivers. Also SHAPES layer 1: a flat six-hour alert box
	# becomes an hourly curve with a real peak.
	var measured := 0.0
	var surge := id == "storm_surge"
	# Flooding is the world's own flood water: no water on the ground, no hazard (never an alert alone,
	# never synthesised), like the surge.
	var flood := id == "flooding"
	if bool(sample.get("has_data", false)) or (surge and sample.has("twl_m")) \
			or (id == "wildfire_smoke" and sample.has("fire_smoke")) or (flood and sample.has("flood_depth_m")) \
			or (id == "geomagnetic_storm" and sample.has("kp")) or (id == "blackout" and sample.has("grid_down")):
		measured = HazardEvaluators.evaluate(id, sample)
		if measured > 0.005:
			source = "aq" if bool(sample.get("has_aq", false)) else "weather"

	# Layer 1 — alert spans. Authoritative for TIMING wherever the site has an
	# NWS zone; the measured curve modulates its amplitude when available.
	var span := _span_covering(id, abs_hours) if not flood else {}
	if not span.is_empty():
		var alert_sev := float(span.get("base", 0.45)) * _span_shape(span, abs_hours)
		if measured > 0.005:
			# Blend toward the measurement so a warning during a genuinely
			# extreme reading reads as extreme, not as a flat 0.75.
			alert_sev = maxf(alert_sev, alert_sev * 0.5 + measured * 0.7)
		if alert_sev > sev:
			sev = alert_sev
			source = "alert"

	sev = maxf(sev, measured)

	# Layer 3 — climatology synthesis, ONLY where layers 1 and 2 have no DATA
	# at this instant (not merely no event). Synthesising onto a day we can
	# actually measure would invent smoke over a verifiably clean sky.
	# Storm surge is the Coast's sea level: never synthesised.
	# The winter and convective hazards are never synthesised: a blizzard needs
	# real snow and wind, hail and thunder need real evidence, and a climatology
	# roll cannot tell July from January or a freezing site from a tropical one.
	if sev <= 0.005 and not surge and not flood and not NO_SYNTHESIS.has(id) \
			and not bool(sample.get("has_data", false)):
		sev = _climatology_severity(id, abs_hours)
		if sev > 0.005:
			source = "climatology"

	if sev <= 0.005:
		return HazardState.blank()
	# The Drama slider scales presentation only. It is applied here rather than
	# inside the profiles so the severity that reaches the ENERGY and LIFE
	# channels can be kept honest if that separation is ever wanted.
	sev = clampf(sev * ExtremeWeatherPrefs.intensity, 0.0, 1.0)
	var st := HazardEvaluators.state_for(id, sev, source)
	return _with_front(st, sample) if id == "wildfire_smoke" else st


## The state of the world's own wildfire alone (F-048 slice 8a).
func _fire_state(sample: Dictionary) -> Dictionary:
	var sev := HazardEvaluators.evaluate_wildfire_smoke({"fire_smoke": sample["fire_smoke"],
		"fire_front_m": sample.get("fire_front_m", INF)})
	if sev <= 0.005:
		return HazardState.blank()
	sev = clampf(sev * ExtremeWeatherPrefs.intensity, 0.0, 1.0)
	return _with_front(HazardEvaluators.state_for("wildfire_smoke", sev, "weather"), sample)


## The state of the world's own flood water (F-048 slice 9).
func _flood_state(sample: Dictionary) -> Dictionary:
	var sev := HazardEvaluators.evaluate_flooding(sample)
	if sev <= 0.005:
		return HazardState.blank()
	sev = clampf(sev * ExtremeWeatherPrefs.intensity, 0.0, 1.0)
	return HazardEvaluators.state_for("flooding", sev, "weather")


## A fire's front near the site: people take cover.
func _with_front(st: Dictionary, sample: Dictionary) -> Dictionary:
	if float(sample.get("fire_front_m", INF)) >= WildfirePlan.FRONT_NEAR_M:
		return st
	var out := st.duplicate()
	out["shelter_required"] = true
	out["take_cover"] = true
	return out


## Deterministic pseudo-random synthesis for instants with no data at all —
## anything before the air-quality window (which begins in 2022) at a site with
## no alert history. Seeded by hazard + rounded site + sim DAY, never randf(),
## so it is a pure function of absolute hours and scrubs identically in both
## directions. This is what lets a 1950s sim year still have weather.
func _climatology_severity(id: String, abs_hours: float) -> float:
	if _profile.is_empty():
		return 0.0
	var entry: Dictionary = _profile.get(id, {}) as Dictionary
	if entry.is_empty():
		return 0.0
	var level := str(entry.get("level", HazardCatalog.RISK_NONE))
	var chance := HazardCatalog.risk_fill(level) * 0.06   # per-day probability
	if chance <= 0.0:
		return 0.0

	var day := floori(abs_hours / 24.0)
	var lat_q := 0.0
	var lon_q := 0.0
	if _main_node != null and is_instance_valid(_main_node):
		lat_q = roundf(float(_main_node.get("latitude")) * 4.0)
		lon_q = roundf(float(_main_node.get("longitude")) * 4.0)
	var rng := _scratch_rng
	rng.seed = hash("%s|%d|%d|%d" % [id, int(lat_q), int(lon_q), day])
	if rng.randf() > chance:
		return 0.0

	# Seasonality from the site's own alert history, when it has one.
	var month_gate := 1.0
	var hist: Array = entry.get("month_histogram", []) as Array
	if hist.size() == 12:
		var total := 0
		for n: Variant in hist:
			total += int(n)
		if total > 0:
			var dd: Dictionary = _scratch_clock.abs_hours_to_date(abs_hours)
			var m := clampi(int(dd.get("month", 1)), 1, 12)
			month_gate = clampf(float(int(hist[m - 1])) / (float(total) / 12.0), 0.0, 2.0)
			if month_gate <= 0.05:
				return 0.0

	# A within-day curve so a synthesised event arrives and leaves.
	var peak := rng.randf_range(0.35, 1.0)
	var centre := rng.randf_range(6.0, 20.0)
	var width := rng.randf_range(3.0, 9.0)
	var hour := abs_hours - float(day) * 24.0
	var t := clampf(1.0 - absf(hour - centre) / width, 0.0, 1.0)
	return clampf(peak * smoothstep(0.0, 1.0, t) * clampf(month_gate, 0.0, 1.0), 0.0, 1.0)


## One sample of every driver at an instant, assembled from AirQualityService
## (when the instant is inside its ~99-day window) and WeatherService (which
## covers every sim year via archive, forecast or its stochastic generator).
func _sample_at(abs_hours: float) -> Dictionary:
	var out: Dictionary = {"has_aq": false, "has_data": false}
	var dd: Dictionary = _scratch_clock.abs_hours_to_date(abs_hours)
	var month := int(dd.get("month", 6))
	var day := int(dd.get("day", 15))
	var hour := float(dd.get("day_time", 12.0))
	var year := int(dd.get("year", 0))

	var aq := get_node_or_null("/root/AirQualityService")
	if aq != null and bool(aq.call("covers_time", abs_hours)):
		out["pm25"] = float(aq.call("pm25_ugm3", abs_hours))
		out["pm10"] = float(aq.call("pm10_ugm3", abs_hours))
		out["dust"] = float(aq.call("dust_ugm3", abs_hours))
		out["aod"] = float(aq.call("aerosol_optical_depth", abs_hours))
		out["us_aqi"] = float(aq.call("us_aqi", abs_hours))
		out["has_aq"] = true
		out["has_data"] = true

	var ws := get_node_or_null("/root/WeatherService")
	if ws != null and ws.has_method("has_data") and bool(ws.call("has_data")):
		out["wind_ms"] = float(ws.call("wind_speed_ms", month, day, hour, year))
		out["gust_ms"] = float(ws.call("wind_gust_ms", month, day, hour, year))
		out["temp_c"] = float(ws.call("temperature_c", month, day, hour, year))
		out["rain_mmh"] = float(ws.call("rain_rate_mmh", month, day, hour, year))
		out["humidity_pct"] = float(ws.call("humidity_pct", month, day, hour, year))
		out["has_data"] = true
		# Winter and convective drivers (F-048 1a). The sky ones are PEEKED: never
		# a month fetch from here (a year scan would ask for twelve), so on an
		# archive day without a cached month they read NAN and give 0.
		out["snow_cm_h"] = float(ws.call("snowfall_cm", month, day, hour, year))
		out["snow_depth_m"] = float(ws.call("snow_depth_m", month, day, hour, year))
		out["dew_c"] = float(ws.call("dew_point_c", month, day, hour, year))
		out["cloud_low"] = float(ws.call("low_cloud_frac", month, day, hour, year))
		out["wcode"] = _sky_peek(ws, "weather_code", month, day, hour, year, true)
		out["cape"] = _sky_peek(ws, "cape", month, day, hour, year, false)
		out["li"] = _sky_peek(ws, "lifted_index", month, day, hour, year, false)
		out["fzl_m"] = _sky_peek(ws, "freezing_level_height", month, day, hour, year, false)
		out["showers_mmh"] = _sky_peek(ws, "showers", month, day, hour, year, false)
		out["local_hour"] = hour
		out["doy"] = float(_scratch_clock._calculate_day_of_year(month, day, year))
		out["ice_mm"] = _ice_mm(ws, abs_hours)
		# Wind-blown dust: the dry-ground gate and the player's threshold.
		out["rain_prev_mm"] = _rain_prev_mm(ws, abs_hours)
		out["vortex"] = bool(StormOverlay.field(abs_hours).get("vortex", false))
		out["dust_wind_threshold_ms"] = ExtremeWeatherPrefs.dust_wind_threshold_ms()
		out["dust_ground"] = _dust_ground if (ExtremeWeatherPrefs.dust_climate_scale
			and is_finite(_dust_ground)) else 1.0
	if is_finite(_heat_threshold_c):
		out["heat_threshold_c"] = _heat_threshold_c
	if is_finite(_cold_threshold_c):
		out["cold_threshold_c"] = _cold_threshold_c
	if _main_node != null and is_instance_valid(_main_node):
		var latv: Variant = _main_node.get("latitude")
		if latv != null:
			out["lat_deg"] = float(latv)
	# A Severe Thunderstorm alert in force eases hail's evidence bar (it cannot
	# make hail by itself: the catalog gives hail no alert codes).
	out["severe_alert"] = not _span_covering("thunderstorm", abs_hours).is_empty()
	# The sea (F-005): total water level and flood thresholds.
	var coast := _coast_service()
	if coast != null:
		out.merge(coast.call("hazard_sample", abs_hours) as Dictionary, true)
	_fire_sample(abs_hours, out)
	_flood_sample(abs_hours, out)
	_space_sample(abs_hours, out)
	return out


## The loader's sea service, only when one exists (never made from here: a
## world with no sea has none). The loader is found once per Main.
func _coast_service() -> Object:
	if _main_node == null or not is_instance_valid(_main_node):
		return null
	var ld: Node = _coast_loader.get_ref() as Node if _coast_loader != null else null
	if ld == null or not is_instance_valid(ld) or not _main_node.is_ancestor_of(ld):
		ld = _main_node.find_child("TerrainLoader", true, false)
		_coast_loader = weakref(ld) if ld != null else null
	if ld == null:
		return null
	var c: Variant = ld.get("_coast")
	return c if c is Object and is_instance_valid(c) else null


## Rain (mm) over the player's dry window (ExtremeWeatherPrefs.dust_dry_hours)
## ending at the whole hour containing `abs_hours`. Pure in the loaded data —
## a function of the clock like everything here, so it scrubs backwards.
func _rain_prev_mm(ws: Node, abs_hours: float) -> float:
	var hour_key := floori(abs_hours)
	if _rain_window_cache.has(hour_key):
		return float(_rain_window_cache[hour_key])
	var clk := _scratch_clock
	var rain_at := func(t: float) -> float:
		var d: Dictionary = clk.abs_hours_to_date(t)
		return float(ws.call("rain_rate_mmh", int(d.get("month", 6)),
			int(d.get("day", 15)), float(d.get("day_time", 12.0)), int(d.get("year", 0))))
	var mm := HazardEvaluators.rain_in_window(
		rain_at, float(hour_key), ExtremeWeatherPrefs.dust_dry_hours)
	if _rain_window_cache.size() > 4096:
		_rain_window_cache.clear()
	_rain_window_cache[hour_key] = mm
	return mm


## A sky-sidecar value that never starts a download (WeatherService.sky_sample_cached).
func _sky_peek(ws: Node, var_name: String, month: int, day: int, hour: float, year: int,
		nearest: bool) -> float:
	if not ws.has_method("sky_sample_cached"):
		return NAN
	return float(ws.call("sky_sample_cached", var_name, month, day, hour, nearest, year))


## One whole hour's ice terms (HazardEvaluators.ice_hour_terms), cached.
func _ice_terms_at(ws: Node, hour_key: int) -> Vector2:
	if _ice_term_cache.has(hour_key):
		return _ice_term_cache[hour_key]
	var d: Dictionary = _scratch_clock.abs_hours_to_date(float(hour_key))
	var mo := int(d.get("month", 6))
	var dy := int(d.get("day", 15))
	var hr := float(d.get("day_time", 12.0))
	var yr := int(d.get("year", 0))
	var terms := HazardEvaluators.ice_hour_terms(
		float(ws.call("rain_rate_mmh", mo, dy, hr, yr)),
		float(ws.call("snowfall_cm", mo, dy, hr, yr)),
		float(ws.call("temperature_c", mo, dy, hr, yr)),
		float(ws.call("humidity_pct", mo, dy, hr, yr)),
		_sky_peek(ws, "weather_code", mo, dy, hr, yr, true))
	if _ice_term_cache.size() > 16384:
		_ice_term_cache.clear()
	_ice_term_cache[hour_key] = terms
	return terms


## Ice on the surfaces at the whole hour containing `abs_hours`: accretion over
## the last ICE_WINDOW_H hours (HazardEvaluators.ice_accretion_mm). A pure
## function of the loaded weather, so it scrubs backwards.
func _ice_mm(ws: Node, abs_hours: float) -> float:
	var hour_key := floori(abs_hours)
	if _ice_cache.has(hour_key):
		return float(_ice_cache[hour_key])
	var terms: Array = []
	for k in range(HazardEvaluators.ICE_WINDOW_H, -1, -1):
		terms.append(_ice_terms_at(ws, hour_key - k))
	var mm := HazardEvaluators.ice_accretion_mm(terms)
	if _ice_cache.size() > 8192:
		_ice_cache.clear()
	_ice_cache[hour_key] = mm
	return mm


## The wind-blown-dust drivers at an instant, for the settings tab's live line:
## {has_data, wind_ms, rain_prev_mm, threshold_ms, ground, severity}.
func dust_drivers_at(abs_hours: float) -> Dictionary:
	var s := _sample_at(abs_hours)
	return {
		"has_data": s.has("wind_ms"),
		"wind_ms": float(s.get("wind_ms", NAN)),
		"rain_prev_mm": float(s.get("rain_prev_mm", NAN)),
		"threshold_ms": float(s.get("dust_wind_threshold_ms",
			ExtremeWeatherPrefs.dust_wind_threshold_ms())),
		"ground": float(s.get("dust_ground", 1.0)),
		"severity": HazardEvaluators.evaluate_wind_dust(s),
	}


func dust_drivers_now() -> Dictionary:
	var t := _current_abs_hours()
	if is_nan(t):
		return {"has_data": false}
	return dust_drivers_at(t)


## Ramp in, plateau, ramp out. Deterministic and pure in `abs_hours`, so a
## scrub through an event retraces exactly the curve it played forward.
func _span_shape(span: Dictionary, abs_hours: float) -> float:
	var a := float(span.get("from_abs", 0.0))
	var b := float(span.get("to_abs", 0.0))
	var dur := b - a
	if dur <= 0.0:
		return 0.0
	var t := clampf((abs_hours - a) / dur, 0.0, 1.0)
	if t < RAMP_IN_FRAC:
		return smoothstep(0.0, 1.0, t / RAMP_IN_FRAC)
	if t > 1.0 - RAMP_OUT_FRAC:
		return smoothstep(0.0, 1.0, (1.0 - t) / RAMP_OUT_FRAC)
	return 1.0


func _span_covering(id: String, abs_hours: float) -> Dictionary:
	var arr: Variant = _spans.get(id, null)
	if not (arr is Array):
		return {}
	var spans := arr as Array
	# Binary search for the last span starting at or before abs_hours, then walk
	# back over any that overlap it. Overlapping alerts are common (an advisory
	# upgraded to a warning mid-event), and the strongest should win.
	var lo := 0
	var hi := spans.size() - 1
	var idx := -1
	while lo <= hi:
		var mid := (lo + hi) / 2
		if float((spans[mid] as Dictionary)["from_abs"]) <= abs_hours:
			idx = mid
			lo = mid + 1
		else:
			hi = mid - 1
	var best: Dictionary = {}
	var probe := idx
	while probe >= 0 and probe > idx - 8:
		var s: Dictionary = spans[probe]
		if abs_hours <= float(s["to_abs"]):
			if best.is_empty() or float(s["base"]) > float(best["base"]):
				best = s
		probe -= 1
	return best


func _forced_state_at(abs_hours: float) -> Dictionary:
	if _forced.is_empty():
		return {}
	if abs_hours < float(_forced["from_abs"]) or abs_hours > float(_forced["to_abs"]):
		return {}
	# Same envelope real alert spans get: a rectangular pulse reads as a bug
	# (the whole reason _span_shape exists), and the preview's entire job is
	# to look like the real thing.
	var shaped := float(_forced["severity"]) * _span_shape(_forced, abs_hours)
	if shaped <= 0.005:
		return {}
	return HazardEvaluators.state_for(str(_forced["id"]), shaped, "forced")


## --- alert span index --------------------------------------------------------

func _maybe_request_history() -> void:
	var ugc := _zone()
	if ugc.is_empty() or ugc == _spans_requested_zone:
		return
	var svc := _alert_service()
	if svc == null:
		return
	_spans_requested_zone = ugc
	svc.call("request_all_hist_years", ugc, HIST_FIRST_YEAR, _current_year())


func _on_zone_history_ready(ugc: String) -> void:
	_build_span_index(ugc)
	refresh_risk_profile()


func _build_span_index(ugc: String) -> void:
	_spans = {}
	_spans_zone = ""
	var svc := _alert_service()
	if svc == null or ugc.is_empty():
		return
	if not svc.has_method("get_all_alert_events"):
		return
	var events: Dictionary = svc.call("get_all_alert_events", ugc)
	if events.is_empty():
		return

	var total := 0
	var nan_rows := 0
	for year_v: Variant in events.keys():
		var rows: Variant = events[year_v]
		if not (rows is Array):
			continue
		for row_v: Variant in (rows as Array):
			if not (row_v is Dictionary):
				continue
			var row := row_v as Dictionary
			total += 1
			var id := HazardCatalog.id_for_alert(
				str(row.get("phenomena", "")), str(row.get("event", "")))
			if id.is_empty():
				continue
			var a := float(row.get("onset_abs", NAN))
			var b := float(row.get("expires_abs", NAN))
			if not is_finite(a) or not is_finite(b) or b <= a:
				nan_rows += 1
				continue
			if not _spans.has(id):
				_spans[id] = []
			(_spans[id] as Array).append({
				"id": id, "from_abs": a, "to_abs": b,
				"base": HazardCatalog.alert_base(str(row.get("phenomena", "")),
					str(row.get("significance", "")), str(row.get("event", ""))),
			})

	# NwsAlertService converts IEM timestamps through Main's clock and returns
	# NAN when Main has not resolved. Every span being NAN therefore means "we
	# asked too early", which must be reported rather than silently rendered as
	# "this zone has no hazards" — the two are indistinguishable downstream.
	if total > 0 and nan_rows == total:
		push_warning(
			"ExtremeWeather: all %d alert rows for %s parsed to NAN (clock not ready?) — no span index built."
			% [total, ugc])
		return

	for id: String in _spans.keys():
		(_spans[id] as Array).sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
			return float(x["from_abs"]) < float(y["from_abs"]))
	_spans_zone = ugc
	invalidate()


## --- signals -----------------------------------------------------------------

## hazard_began / hazard_ended are derived by DIFFING the evaluated set, never
## by a trigger. That is what makes them correct under scrubbing: rewinding out
## of a smoke event emits `ended` exactly as fast-forwarding past it does.
func _diff_and_emit(next: Dictionary) -> void:
	var now_ids: Dictionary = {}
	var id := str(next.get("id", ""))
	if HazardState.is_active(next) and not id.is_empty():
		now_ids[id] = float(next.get("severity", 0.0))

	for k: String in now_ids.keys():
		if not _active_ids.has(k):
			hazard_began.emit(k, float(now_ids[k]))
	for k: String in _active_ids.keys():
		if not now_ids.has(k):
			hazard_ended.emit(k)

	_active_ids = now_ids
	if absf(float(next.get("severity", 0.0)) - float(_state.get("severity", 0.0))) > 0.005:
		state_changed.emit(next)


## --- environment helpers -----------------------------------------------------

func _resolve_main() -> void:
	if _main_node != null and is_instance_valid(_main_node):
		return
	_main_node = null
	var tree := get_tree()
	if tree == null:
		return
	for child in tree.root.get_children():
		if "day_time" in child and "sun" in child:
			_main_node = child
			_hook_location_changed()
			return
	var scene := tree.current_scene
	if scene != null and "day_time" in scene:
		_main_node = scene
		_hook_location_changed()


## Relocation must invalidate the risk profile + the site-relative heat
## threshold: they used to recompute ONLY when NWS zone history landed, which
## never fires at a non-US site — move from Portland to Phoenix outside the
## zone path and heat severity kept Portland's threshold until a manual
## "Refresh risk profile". The _process loop rebuilds the profile once the
## weather series covers the new site.
func _hook_location_changed() -> void:
	if _main_node == null or not _main_node.has_signal("location_changed"):
		return
	if not _main_node.is_connected("location_changed", _on_location_changed):
		_main_node.connect("location_changed", _on_location_changed)


func _on_location_changed(_lat: float, _lon: float) -> void:
	_profile_ready = false
	_climo_cache = {}
	_climo_cache_key = ""
	_heat_threshold_c = NAN
	_cold_threshold_c = NAN
	_dust_ground = NAN
	invalidate()


func _on_sky_weather_ready(_year: int, _month: int) -> void:
	invalidate()


func _current_abs_hours() -> float:
	if _main_node == null or not is_instance_valid(_main_node):
		return NAN
	var clk: Variant = _main_node.get("clock")
	if clk == null or not clk.has_method("get_absolute_hours"):
		return NAN
	return float(clk.get_absolute_hours())


func _current_year() -> int:
	if _main_node == null or not is_instance_valid(_main_node):
		return Time.get_date_dict_from_system().get("year", 2026)
	var y: Variant = _main_node.get("year")
	return int(y) if y != null else Time.get_date_dict_from_system().get("year", 2026)


func _zone() -> String:
	if _main_node == null or not is_instance_valid(_main_node):
		return ""
	var zs := get_node_or_null("/root/NwsZoneService")
	if zs == null or not zs.has_method("get_ugc_zone"):
		return ""
	var lat: Variant = _main_node.get("latitude")
	var lon: Variant = _main_node.get("longitude")
	if lat == null or lon == null:
		return ""
	return str(zs.call("get_ugc_zone", float(lat), float(lon)))


func _alert_service() -> Node:
	return get_node_or_null("/root/NwsAlertService")


## Climatology inputs for the non-US / no-history fallback. Everything here is
## derived from WeatherService's already-loaded year, so it costs no fetch.
func _climatology_stats() -> Dictionary:
	var out: Dictionary = {}
	if _main_node == null or not is_instance_valid(_main_node):
		return out
	var lat: Variant = _main_node.get("latitude")
	if lat != null:
		out["latitude"] = float(lat)
	var ws := get_node_or_null("/root/WeatherService")
	var full := _full_weather_year(ws)
	if full == 0:
		return out

	# Memoized per site + weather year: this sweep is ~11,700 synchronous
	# WeatherService calls on the main thread, and the settings tab used to
	# re-run it on every open (sometimes twice — its own not-ready check plus
	# the Refresh button). Same site + year ⇒ same stats.
	var lon: Variant = _main_node.get("longitude")
	var cache_key := "%.4f|%.4f|%d" % [float(lat) if lat != null else 0.0,
		float(lon) if lon != null else 0.0, full]
	if cache_key == _climo_cache_key and not _climo_cache.is_empty():
		return _climo_cache.duplicate(true)

	# One pass over the loaded year at 3-hour steps: fine enough for maxima and
	# dry spells, ~2900 samples, and it only runs when the profile is refreshed.
	var max_wind := 0.0
	var summer_max := -100.0
	var winter_min := 100.0
	var chills := PackedFloat32Array()
	var hours_35 := 0.0
	var precip_total := 0.0
	var max_rain_24h := 0.0
	var snow_total := 0.0
	var dry_run := 0.0
	var longest_dry := 0.0
	var rolling_24: Array[float] = []

	for doy in range(0, 365):
		var md := _month_day_for_doy(doy)
		var day_rain := 0.0
		for step in range(0, 8):
			var hour := float(step) * 3.0
			var w := float(ws.call("wind_speed_ms", md.x, md.y, hour, full))
			if is_finite(w):
				max_wind = maxf(max_wind, w)
			var t := float(ws.call("temperature_c", md.x, md.y, hour, full))
			if is_finite(t):
				summer_max = maxf(summer_max, t)
				winter_min = minf(winter_min, t)
				var wch := HazardEvaluators.wind_chill_c(t, w)
				if is_finite(wch):
					chills.append(wch)
				if t > 35.0:
					hours_35 += 3.0
			var r := float(ws.call("rain_rate_mmh", md.x, md.y, hour, full))
			if is_finite(r):
				day_rain += r * 3.0
			var s := float(ws.call("snowfall_cm", md.x, md.y, hour, full))
			if is_finite(s):
				snow_total += s
		precip_total += day_rain
		rolling_24.append(day_rain)
		max_rain_24h = maxf(max_rain_24h, day_rain)
		# "Dry" at the daily scale is the conventional < 1 mm, not zero.
		if day_rain < 1.0:
			dry_run += 1.0
			longest_dry = maxf(longest_dry, dry_run)
		else:
			dry_run = 0.0

	out["annual_precip_mm"] = precip_total
	out["max_month_wind_ms"] = max_wind
	out["longest_dry_days"] = longest_dry
	out["summer_max_c"] = summer_max
	out["winter_min_c"] = winter_min
	out["cold_chill_c"] = HazardEvaluators.cold_site_threshold(chills)
	out["annual_snow_cm"] = snow_total
	out["max_rain_24h_mm"] = max_rain_24h
	out["hours_above_35c"] = hours_35
	# Coastal proxy for the surge/hurricane gate. Absent DEM leaves the key out,
	# so those hazards stay UNKNOWN rather than being guessed from latitude.
	var loader := _find_terrain_loader()
	if loader != null and loader.has_method("get_min_elevation_m"):
		var e := float(loader.call("get_min_elevation_m"))
		if is_finite(e):
			out["min_elevation_m"] = e
	if loader != null and loader.has_method("coast_is_coastal"):
		var c: Variant = loader.call("coast_is_coastal")
		if c is bool:
			out["coastal"] = c
	_climo_cache = out.duplicate(true)
	_climo_cache_key = cache_key
	return out


## The whole year of weather in memory for this place, 0 = none. A climate
## taken from the clock's own year would be made of half a year, or a forecast.
func _full_weather_year(ws: Node) -> int:
	if ws == null or not ws.has_method("full_year_of") or _main_node == null or not is_instance_valid(_main_node):
		return 0
	var lat: Variant = _main_node.get("latitude")
	var lon: Variant = _main_node.get("longitude")
	if lat == null or lon == null:
		return 0
	return int(ws.call("full_year_of", float(lat), float(lon)))


func _find_terrain_loader() -> Node:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return null
	return tree.current_scene.find_child("TerrainLoader", true, false)


## Month/day for a day-of-year in a non-leap year, as a Vector2i(month, day).
func _month_day_for_doy(doy: int) -> Vector2i:
	const DAYS: Array[int] = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	var d := doy
	for m in range(12):
		if d < DAYS[m]:
			return Vector2i(m + 1, d + 1)
		d -= DAYS[m]
	return Vector2i(12, 31)
