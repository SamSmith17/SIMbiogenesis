class_name CloudSkyDriver
extends Node

## The cloud deck's DRIVER (F-042 slice 3a, plans/CLOUD_TYPES_PLAN.md): a Main
## child ("CloudSky", made beside AuroraSky) that resolves the cloud deck from
## the weather and pushes it to the sky shader as uniforms.
##
## It draws nothing itself: from cloud detail 1 up the sky shader reads the
## layers, the halo, the drift and the ground height (slice 3b,
## core/env/sky_clouds.gdshaderinc). The convective cells are packed and pushed
## too, for the towers of the half-resolution pass (Phase 4: slice 4a is the
## plumbing, slice 4b draws them). Whenever there are cells it also makes the 3D noise
## volume the towers read (`cloud_noise3d`, core/env/cloud_noise3d.gd) once per
## session, on a WorkerThreadPool task, and hands it to the sky material.
##
## THE SIM NEVER READS THE DECK. This node never writes `cloud_cover`, the
## light factor, PV, the bake or simkit anything; it reads SolarUI's sky cover
## (the number the sky already shows) and writes only sky-material uniforms.
##
## Each tick (TICK_S at walking speeds, FAST_TICK_S when the clock runs fast or the sky is
## changing, or at once when the clock jumped more than JUMP_H):
##   1. the deck of the two whole hours round the clock, memoised per hour and
##      cleared when the weather data changes (CloudDeckSampler + CloudDeck.resolve);
##   2. blended by the fraction of the hour (one layer a height band), rescaled so its
##      total cover is SolarUI's live sky cover, the high layers scaled by cirrus_user_scale;
##   3. fresh convective cells for the exact instant;
##   4. that is the TARGET: CloudDeckEase moves the deck on screen toward it (heights,
##      types, cover and towers change at a pace the eye accepts). A jump of the clock, a
##      forced sky and any change while the clock is held show the target at once;
##   5. CloudDeck.to_uniforms, pushed through Main._sky_set, change-gated twice
##      (here and there): a held clock re-sends nothing, because a sky material
##      write marks the sky radiance dirty.
## Between two pushes the cells go on moving through the global uniform cloud_ahead_cells
## (a global marks nothing dirty); Main does the same for the layers' drift.
##
## A VIDEO (export or preview) holds the clock and places every frame itself: it calls
## begin_video(), video_step() once a frame with the video's own seconds and speed, and
## end_video(). This node's own tick stands down meanwhile.
## Not weather-driven (the player's cloud slider, Home Assistant, synthetic or
## generated weather) -> the resolver's total_only path from the total cover.
## Main's clear_sky_override -> the blank deck.
##
## A memo MISS (two resolves, ~60 us) takes a FramePacer turn; push_now() never
## waits. The driver exists only under Main, never under simkit or a selftest.

const TICK_S := 0.25
## The pace of Main's own sky throttle (20 Hz): while there are convective cells, while the
## deck on screen is still on its way to the target, and above FAST_SPEED_X.
const FAST_TICK_S := 0.05
const FAST_SPEED_X := 20.0
## The cells live at most this many hours a second: at the top speeds a storm's hour is half
## a second, and towers would flicker on and off.
const CELL_H_PER_S := 0.15
## A clock jump over this many hours pushes at once (a scrub, a date change, a video frame).
const JUMP_H := 0.25
const MEMO_MAX := 200
const STORM_MEMO_MAX := 12

## The deck the caller forced (a harness, the tour); {} = none.
var _forced_deck: Dictionary = {}
var _forced := false

var _memo: Dictionary = {}          # whole hour (int) -> {deck, sample, conv}
var _memo_order: Array = []         # insertion order, for eviction
var _memo_min: Dictionary = {}      # sim minute (int) -> {deck, sample, conv}, only while a storm is near
var _memo_min_order: Array = []
var _memo_storm_rev := 0
var _memo_asl := NAN
var _memo_lat := NAN
var _memo_lon := NAN
var _acc := 0.0
var _waited := 0
var _pending := false
var _last_h := NAN
var _last_key: Array = []
## The hazard look's deck as last seen, and the change of cover in one step
## that counts as a jump (see hz_jump).
const HZ_JUMP_COVER := 0.25
var _hz_deck_last := ""
var _hz_cover_last := 0.0
var _hz_snap := false
var _last_pushed: Dictionary = {}
var _mat_id := 0
var _state: Dictionary = {"noise_ready": false, "noise_ms": 0.0}
## The 3D noise volume: built once, on a worker, the first time the sky holds a convective
## cell or the cloud detail is 2 or more.
var _noise_task := -1
## The deck last pushed holds convective cells.
var _cells_live := false
var _noise_started := false
var _noise_images: Array[Image] = []   # written by the worker task only, read after it has completed
var _noise_us := 0                     # the same
var _noise_tex: Texture3D = null
var _noise_mat_id := 0
var _pushes := 0
var _last_us := 0
## The deck on screen on its way to the target, and what it needs to know.
var _ease := CloudDeckEase.new()
var _since := 0.0          # seconds since the deck on screen last moved
var _snap_next := true     # the next push shows the target as it is
var _was_pinned := false   # the last push was a forced or a cleared sky
var _moving := false       # the deck on screen has not reached its target
var _cell_h := NAN         # the hour the cells are at (the clock's, unless it runs too fast)
var _ahead := Vector2.ZERO
var _video := false
var _video_dt := 0.0
var _video_hps := 0.0
var _ws: Node = null
var _connected := false
var _air: UpperAirService = UpperAirService.new()


func _ready() -> void:
	_air.name = "UpperAir"
	add_child(_air)
	_air.upper_air_ready.connect(_on_data_changed)
	_connect_sources()


func _connect_sources() -> void:
	if _connected:
		return
	_ws = get_node_or_null("/root/WeatherService")
	if _ws != null:
		for sig in ["sky_weather_ready", "forecast_data_ready", "weather_data_ready",
				"current_year_archive_ready", "generation_complete"]:
			if _ws.has_signal(sig) and not _ws.is_connected(sig, _on_data_changed):
				_ws.connect(sig, _on_data_changed)
	var mt := get_node_or_null("/root/MetarService")
	if mt != null and mt.has_signal("metar_ready") and not mt.is_connected("metar_ready", _on_data_changed):
		mt.connect("metar_ready", _on_data_changed)
	var mc := get_node_or_null("/root/Microclimate")
	if mc != null and mc.has_signal("profile_changed") and not mc.is_connected("profile_changed", _on_data_changed):
		mc.connect("profile_changed", _on_data_changed)
	_connected = true


## Any weather data landing (or the site's calibration changing) drops the memo
## and the push gate, so the next tick re-resolves and re-sends.
func _on_data_changed(_a: Variant = null, _b: Variant = null, _c: Variant = null) -> void:
	_memo.clear()
	_memo_order.clear()
	_last_key = []
	_pending = true


# --------------------------------------------------------------------------
# The public API
# --------------------------------------------------------------------------

## The upper-air data the wave clouds read (checks: `forced_column`, `pending()`).
func upper_air() -> UpperAirService:
	return _air


## Pins the sky to a deck (a CloudDeck.preset, a hand-built one) until
## clear_forced(). Clear-sky override still wins.
func force_deck(deck: Dictionary) -> void:
	_forced_deck = deck.duplicate(true)
	_forced = true
	push_now()


func clear_forced() -> void:
	_forced = false
	_forced_deck = {}
	push_now()


## Pins the sky to NO cloud until clear_forced(). For a capture that needs to see the sky
## itself (the star capture, the tour's clear-sky hold): unlike Main's clear_sky_override
## it leaves the weather light and the cloud shadows alone. Setting the old sky's
## clouds_cutoff alone does not clear the layered deck.
func force_clear() -> void:
	force_deck(CloudDeck.blank())


func is_forced() -> bool:
	return _forced


## What the driver last did: {deck, source, forced, abs_hour, memo_size, pushes,
## last_us, ground_y, cover}. `pushes` counts uniform writes that changed a value.
func state() -> Dictionary:
	return _state


## Resolve and push right now, the target as it is (a forced sky, a check). Never
## waits for the frame pacer.
func push_now() -> void:
	_last_key = []
	_snap_next = true
	_do_push(false)


## A video export or preview takes over the steps: see video_step.
func begin_video() -> void:
	_video = true
	_video_dt = 0.0
	_snap_next = true


## One video frame: the clock already stands at its instant. `dt_s` = video seconds since the
## last frame, `hours_per_s` = the video's speed, `snap` = not the next frame (the first one, a
## scrub): show the sky of that instant as it is.
func video_step(dt_s: float, hours_per_s: float, snap: bool = false) -> void:
	_video_dt = maxf(dt_s, 0.0) if is_finite(dt_s) else 0.0
	_video_hps = hours_per_s
	_snap_next = _snap_next or snap
	_do_push(false)


func end_video() -> void:
	if not _video:
		return
	_video = false
	_snap_next = true
	_last_key = []
	_pending = true


## The deck the weather asks for (what the sky is on its way to), beside state().deck, the
## one on screen.
func target_deck() -> Dictionary:
	return _state.get("target", {})


## The uniforms last written to the sky material (cloud_layers_a / _b, cloud_cells_a / _b / _c,
## cloud_cell_count, cloud_ground_y, cloud_halo, ...), a shallow copy. The cloud shadow map
## (core/env/cloud_shadow_map.gd) draws from the same values, so the shadow on the ground is the
## cloud above it. Empty until the first push; refilled whole when the sky material is replaced.
func pushed_uniforms() -> Dictionary:
	return _last_pushed.duplicate()


## One sentence for the Settings readout: the layers by type and height, and how
## they were worked out.
func describe() -> String:
	var deck: Dictionary = _state.get("target", {})
	if deck.is_empty():
		return "Waiting for the weather."
	return CloudDeck.describe(deck)


# --------------------------------------------------------------------------
# The tick
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	var main := get_parent()
	_noise_step(main)
	if _video:
		return
	_acc += delta
	_since += delta
	var h := _abs_hour(main)
	var ts := float(main.get("time_scale")) if main != null else 0.0
	var jumped := is_finite(_last_h) and is_finite(h) and _is_jump(h - _last_h, ts * _since)
	var fast := _cells_live or _moving or SimFxRate.multiple(absf(ts)) > FAST_SPEED_X
	if _acc >= (FAST_TICK_S if fast else TICK_S) or jumped or _pending:
		_acc = 0.0
		_do_push(true)
	_push_ahead(_ease.cell_velocity() * (_rate(ts) * _since) if _cells_live else Vector2.ZERO)


## The clock moved by `dh` hours where its speed accounts for `expected`.
static func _is_jump(dh: float, expected: float) -> bool:
	return absf(dh - expected) > maxf(JUMP_H, 0.5 * absf(expected))


## How fast clouds travel on screen, as a multiple of their true wind (Main's drift rule).
func _rate(hours_per_s: float) -> float:
	var main := get_parent()
	if main != null and main.has_method("cloud_drift_rate"):
		return float(main.call("cloud_drift_rate", hours_per_s))
	return SimFxRate.target_rate(hours_per_s, 40.0)


## The storm's dark base (StormBase): the footprint of the nearest tornado or squall line as three
## globals the sky reads (cl_storm_base). Zero with none, with a forced or cleared sky and under
## the clear-sky override: the sky is then exactly what it was. `override_base` is a check's.
var override_base: Variant = null
var _base_sent: Array = [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]

func _push_storm_base(main: Node, h: float) -> void:
	var fp := {}
	if override_base is Dictionary:
		fp = override_base
	elif not StormOverlay.idle and not is_forced() and main != null and not bool(main.get("clear_sky_override")) and is_finite(h):
		var at := StormOverlay.site()
		var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
		if cam != null:
			at = Vector2(cam.global_position.x, cam.global_position.z)
		fp = StormOverlay.base(_cell_h if is_finite(_cell_h) else h, at)
	var g := StormBase.to_globals(fp)
	_state["storm_base"] = fp
	for i in 3:
		if g[i] != _base_sent[i]:
			_base_sent[i] = g[i]
			RenderingServer.global_shader_parameter_set([&"storm_base_a", &"storm_base_b", &"storm_base_c"][i], g[i])


## Where the cells are since the last push, metres: a global, so it marks no radiance dirty.
func _push_ahead(m: Vector2) -> void:
	if m == _ahead:
		return
	_ahead = m
	RenderingServer.global_shader_parameter_set(&"cloud_ahead_cells", m)


# --------------------------------------------------------------------------
# The 3D noise volume (slice 4a)
# --------------------------------------------------------------------------

## Starts the one build when the sky first holds a convective cell (the towers of every
## tier read it) or the cloud detail reaches 2, collects it on the main
## thread when the worker is done, and keeps it on the sky material (re-sent when the
## material is replaced).
func _noise_step(main: Node) -> void:
	if _noise_tex == null:
		if _noise_task < 0 and not _noise_started and main != null and (_cells_live or int(main.get("cloud_detail")) >= 2):
			_noise_started = true
			_noise_task = WorkerThreadPool.add_task(_build_noise, false, "cloud noise 3D")
		elif _noise_task >= 0 and WorkerThreadPool.is_task_completed(_noise_task):
			WorkerThreadPool.wait_for_task_completion(_noise_task)
			_noise_task = -1
			_noise_tex = CloudNoise3D.make_texture(_noise_images)
			_noise_images = []
			_state["noise_ready"] = true
			_state["noise_ms"] = float(_noise_us) / 1000.0
			_noise_mat_id = 0
	if _noise_tex != null and main != null:
		var mat := _sky_material(main)
		if mat != null and mat.get_instance_id() != _noise_mat_id:
			_put_noise(main, mat)


## The 3D noise volume once built (null before); TornadoVfx reads the same one.
func noise_texture() -> Texture3D:
	return _noise_tex


## The worker task: pure, touches no node.
func _build_noise() -> void:
	var t0 := Time.get_ticks_usec()
	_noise_images = CloudNoise3D.build_images()
	_noise_us = Time.get_ticks_usec() - t0


func _put_noise(main: Node, mat: ShaderMaterial) -> void:
	if _noise_tex == null:
		return
	_sync_material(mat)
	_noise_mat_id = mat.get_instance_id()
	_put(main, mat, "cloud_noise3d", _noise_tex)


## A new sky material has none of what was written to the old one.
func _sync_material(mat: ShaderMaterial) -> void:
	if mat.get_instance_id() != _mat_id:
		_mat_id = mat.get_instance_id()
		_last_pushed.clear()


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(&"cloud_ahead_cells", Vector2.ZERO)
	for nm: StringName in [&"storm_base_a", &"storm_base_b", &"storm_base_c"]:
		RenderingServer.global_shader_parameter_set(nm, Vector4.ZERO)
	# An un-waited WorkerThreadPool task has crashed this project on quit before.
	if _noise_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_noise_task)
		_noise_task = -1


func _abs_hour(main: Node) -> float:
	if main != null and main.has_method("get_absolute_hours"):
		return float(main.call("get_absolute_hours"))
	return NAN


func _sky_material(main: Node) -> ShaderMaterial:
	if main != null and main.has_method("_sky_material"):
		return main.call("_sky_material") as ShaderMaterial
	return null


func _solar(main: Node) -> Node:
	return main.get_node_or_null("UILayer/SolarUI") if main != null else null


func _do_push(paced: bool) -> void:
	var main := get_parent()
	if main == null:
		return
	if not _connected:
		_connect_sources()
	var mat := _sky_material(main)
	if mat == null:
		return
	var clock := main.get("clock") as CelestialClock
	var h := _abs_hour(main)
	if clock == null or not is_finite(h):
		return
	_push_storm_base(main, h)
	PerfSpan.begin("cloud_deck")
	var t0 := Time.get_ticks_usec()
	var ok := _resolve_and_push(main, mat, clock, h, paced)
	if ok:
		_last_us = Time.get_ticks_usec() - t0
		_state["last_us"] = _last_us
	PerfSpan.end("cloud_deck")


## False when it had to wait for the frame pacer (it tries again next frame).
func _resolve_and_push(main: Node, mat: ShaderMaterial, clock: CelestialClock, h: float, paced: bool) -> bool:
	var lat := float(main.get("latitude"))
	var lon := float(main.get("longitude"))
	var solar := _solar(main)
	var cover := NAN
	var src := "weather"
	if solar != null and solar.has_method("get_sky_cover"):
		cover = float(solar.call("get_sky_cover"))
		src = str(solar.call("get_sky_cloud_source"))
	if not is_finite(cover):
		cover = clampf(1.0 - float(main.get("clouds_cutoff")), 0.0, 1.0)
		src = "manual"
	var cirrus := float(main.get("cirrus_user_scale"))
	var gy := float(main.get("cloud_ground_y"))
	var asl := float(main.get("cloud_ground_asl_m"))
	var clear := bool(main.get("clear_sky_override"))
	# A held clock with nothing else changed sends nothing and computes nothing.
	# The sky an extreme-weather look asks for (F-048 1b: a snow, ice or storm
	# deck). Look only; a forced deck and the clear-sky override still win.
	var hz_deck := ""
	var hz_cover := 0.0
	if main.has_method("winter_look_state"):
		var wl: Dictionary = main.call("winter_look_state")
		hz_deck = str(wl.get("deck", ""))
		hz_cover = snappedf(float(wl.get("deck_cover", 0.0)), 0.01) if hz_deck != "" else 0.0
	var key: Array = [h, cover, cirrus, gy, clear, _forced, src, hz_deck, hz_cover]
	if key == _last_key and not _snap_next:
		_pending = false
		_since = 0.0
		return true
	_last_key = []
	var ts := _video_hps if _video else float(main.get("time_scale"))
	var dt := _video_dt if _video else _since
	var pinned := clear or _forced
	# A new place in time: the winds start over too.
	var jump := not is_finite(_last_h) or (_video and _snap_next) \
		or (not _video and _is_jump(h - _last_h, ts * dt))
	# A hazard's sky that arrives or goes all at once (a preview, a clock jump into a
	# storm) is shown at once: eased, the deck on screen kept its old cloud TYPE for
	# 45 minutes of the clock (a storm previewed at 1x stood under fair-weather cumulus).
	# A real storm builds over hours, a few hundredths a step, and is eased as before.
	if absf(hz_cover - _hz_cover_last) > HZ_JUMP_COVER:
		_hz_snap = true
	elif hz_deck != _hz_deck_last and maxf(hz_cover, _hz_cover_last) > HZ_JUMP_COVER:
		_hz_snap = true
	_hz_deck_last = hz_deck
	_hz_cover_last = hz_cover
	var snap := _snap_next or jump or pinned or _was_pinned or _ease.is_empty() or (not _video and ts == 0.0)
	snap = snap or _hz_snap
	if snap or absf(ts) <= CELL_H_PER_S or not is_finite(_cell_h):
		_cell_h = h
	else:
		_cell_h += dt * CELL_H_PER_S * signf(ts)
	var deck: Dictionary
	var source := ""
	if clear:
		deck = CloudDeck.blank()
		source = "clear_sky"
	elif _forced:
		deck = _forced_deck
		source = "forced"
	elif src == "weather" and _ws != null and bool(_ws.call("has_data")) \
			and bool(_ws.call("covers", lat, lon)):
		var got := _weather_deck(clock, lat, lon, h, cover, asl, paced)
		if got.is_empty():
			return false
		deck = got
		source = str(deck.get("source", "model"))
	else:
		deck = _total_only(clock, lat, lon, h, cover)
		source = "total_only"
	if not _forced and not clear:
		deck = CloudDeck.scale_high_cover(deck, cirrus)
		# Raised toward the hazard's sky, never doubled (WinterLook.raise_deck:
		# cover 0 returns the deck itself).
		if hz_cover > 0.0:
			deck = WinterLook.raise_deck(deck, hz_deck, hz_cover)
	var target := deck
	if snap:
		deck = _ease.snap(target)
		if jump and main.has_method("snap_cloud_wind"):
			main.call("snap_cloud_wind")
	else:
		var wl := (main.get("_cloud_wind_low") as Vector2).length()
		var wh := (main.get("_cloud_wind_high") as Vector2).length()
		var rate := _rate(ts)
		deck = _ease.step(target, dt, ts, Vector3(wl, 0.5 * (wl + wh), wh) * rate, rate)
	_moving = not snap and not _ease.arrived(target)
	_snap_next = false
	_hz_snap = false
	_was_pinned = pinned
	_since = 0.0
	_push_deck(main, mat, deck, gy)
	_push_ahead(Vector2.ZERO)
	_last_key = key
	_last_h = h
	_waited = 0
	_pending = false
	_cells_live = not (deck.get("cells", []) as Array).is_empty()
	_state["deck"] = deck
	_state["target"] = target
	_state["source"] = source
	_state["forced"] = _forced
	_state["hazard_deck"] = hz_deck if (hz_cover > 0.0 and not _forced and not clear) else ""
	_state["abs_hour"] = h
	_state["memo_size"] = _memo.size()
	_state["pushes"] = _pushes
	_state["ground_y"] = gy
	_state["cover"] = cover
	_state["station"] = str(deck.get("station", ""))
	_state["obs_unix"] = float(deck.get("obs_unix", 0.0))
	return true


## The weather deck for the clock's instant, or {} while the frame pacer says wait.
func _weather_deck(clock: CelestialClock, lat: float, lon: float, h: float, cover: float,
		asl: float, paced: bool) -> Dictionary:
	# The memo is only valid for one place, one ground height and one set of storms.
	if _memo_storm_rev != StormOverlay.rev or lat != _memo_lat or lon != _memo_lon or (is_finite(asl) != is_finite(_memo_asl)) \
			or (is_finite(asl) and absf(asl - _memo_asl) > 50.0):
		_memo.clear()
		_memo_order.clear()
		_memo_min.clear()
		_memo_min_order.clear()
		_memo_lat = lat
		_memo_lon = lon
		_memo_asl = asl
		_memo_storm_rev = StormOverlay.rev
	# A storm's cloud or one of its towers within reach: the deck is resolved for
	# the exact instant (rounded to a sim minute), since a line of storms passes
	# between two hourly samples, and its towers come from the storm itself.
	var storm_at := StormOverlay.site()
	if not StormOverlay.idle and StormOverlay.near(_cell_h if is_finite(_cell_h) else h, storm_at):
		return _storm_deck(clock, lat, lon, h, cover, asl, paced, storm_at)
	var h0 := int(floor(h))
	var frac := h - float(h0)
	if not (_memo.has(h0) and _memo.has(h0 + 1)):
		if paced and not FramePacer.claim("cloud_deck", _waited):
			_waited += 1
			_pending = true
			return {}
		var site := CloudDeck.site_seed(lat, lon)
		for hh in [h0, h0 + 1]:
			if not _memo.has(hh):
				var s := CloudDeckSampler.sample_abs(_ws, clock, lat, float(hh), {"ground_asl_m": asl,
					"air": _air.column_at(lat, lon, utc_unix_of(clock, float(hh)), asl)})
				var d := CloudDeck.resolve(s, float(hh), site)
				var conv := false
				for l in d.get("layers", []):
					var g := int((l as Dictionary).get("genus", 0))
					if g == CloudDeck.Genus.TCU or g == CloudDeck.Genus.CB:
						conv = true
				_memo[hh] = {"deck": d, "sample": s, "conv": conv}
				_memo_order.append(hh)
		while _memo_order.size() > MEMO_MAX:
			_memo.erase(_memo_order.pop_front())
	var a: Dictionary = (_memo[h0] as Dictionary)["deck"]
	var b: Dictionary = (_memo[h0 + 1] as Dictionary)["deck"]
	var deck := CloudDeck.blend_etages(a, b, frac)
	var near: Dictionary = _memo[h0] if frac < 0.5 else _memo[h0 + 1]
	var typed_total := false
	if is_finite(cover):
		deck = CloudDeck.rescale_cover(deck, cover)
		# A weather sample that shows (almost) no cloud while the sky is
		# overcast (SolarUI's own variation): type the total instead.
		if (deck.get("layers", []) as Array).is_empty() and cover >= 0.05:
			deck = _total_only(clock, lat, lon, h, cover)
			typed_total = true
	# Cells for the exact instant, from the nearer hour's sample (they are a
	# pure function of the abs hour, so they drift between ticks).
	if not typed_total:
		var cells: Array = []
		if bool(near["conv"]) and not (deck.get("layers", []) as Array).is_empty():
			cells = CloudDeck.cells_at(near["sample"], _cell_h, CloudDeck.site_seed(lat, lon), true)
		deck["cells"] = cells
	return _with_observation(deck, near["sample"], clock, lat, lon, h)


## The deck while a squall line's cloud or towers are near: layers from the
## weather at the exact minute, cells from the storm. A forced deck, the clear-sky
## override and the player's own sky never get here.
func _storm_deck(clock: CelestialClock, lat: float, lon: float, h: float, cover: float,
		asl: float, paced: bool, site: Vector2) -> Dictionary:
	var mk := int(roundf(h * 60.0))
	if not _memo_min.has(mk):
		if paced and not FramePacer.claim("cloud_deck", _waited):
			_waited += 1
			_pending = true
			return {}
		var hq := float(mk) / 60.0
		var s := CloudDeckSampler.sample_abs(_ws, clock, lat, hq, {"ground_asl_m": asl,
			"air": _air.column_at(lat, lon, utc_unix_of(clock, hq), asl)})
		_memo_min[mk] = {"deck": CloudDeck.resolve(s, hq, CloudDeck.site_seed(lat, lon)), "sample": s}
		_memo_min_order.append(mk)
		while _memo_min_order.size() > STORM_MEMO_MAX:
			_memo_min.erase(_memo_min_order.pop_front())
	var e: Dictionary = _memo_min[mk]
	var deck: Dictionary = (e["deck"] as Dictionary).duplicate(true)
	if is_finite(cover):
		deck = CloudDeck.rescale_cover(deck, cover)
		if (deck.get("layers", []) as Array).is_empty() and cover >= 0.05:
			deck = _total_only(clock, lat, lon, h, cover)
	deck["cells"] = StormOverlay.cells(_cell_h if is_finite(_cell_h) else h, site)
	# No station report here: the airport saw the real day, not this storm.
	return deck


## Slice 5: where a station near the site reported the sky at this hour, the
## reported layers replace the inferred low and mid ones. The METAR service is an
## autoload found by path; without it, offline or far from a station the deck
## is returned as it is.
func _with_observation(deck: Dictionary, sample: Dictionary, clock: CelestialClock,
		lat: float, lon: float, h: float) -> Dictionary:
	var ms := get_node_or_null("/root/MetarService")
	if ms == null:
		return deck
	var utc := utc_unix_of(clock, h)
	ms.call("ensure", lat, lon, utc)
	var o: Dictionary = ms.call("observation_at", lat, lon, utc)
	if o.is_empty():
		return deck
	var ob: Dictionary = (o["obs"] as Dictionary).duplicate()
	ob["station"] = str(o["station"])
	ob["obs_unix"] = float(o["obs_unix"])
	var w := float(o["w_space"]) * float(o["w_time"])
	return CloudDeck.merge_observed(deck, ob, w, {"sample": sample, "abs_hour": h, "cell_hour": _cell_h,
		"site_seed": CloudDeck.site_seed(lat, lon), "lat_deg": lat})


## The clock's absolute hour as unix seconds in UTC (the same zone rule the sky
## and the weather use: CelestialClock's, rounded meridian + US daylight time).
static func utc_unix_of(clock: CelestialClock, abs_hour: float) -> float:
	return (clock.abs_hours_to_julian_day_utc(abs_hour) - 2440587.5) * 86400.0


func _total_only(clock: CelestialClock, lat: float, lon: float, h: float, cover: float) -> Dictionary:
	var s := CloudDeckSampler.sample_abs(null, clock, lat, h, {"cc": cover})
	return CloudDeck.resolve(s, h, CloudDeck.site_seed(lat, lon))


func _push_deck(main: Node, mat: ShaderMaterial, deck: Dictionary, ground_y: float) -> void:
	_sync_material(mat)
	var u := CloudDeck.to_uniforms(deck, ground_y)
	for k in u.keys():
		_put(main, mat, str(k), u[k])
	_put(main, mat, "cloud_ground_y", ground_y)
	if _noise_tex != null:
		_put_noise(main, mat)
	main.set("cloud_etage_cover", CloudDeck.etage_covers(deck))


## One uniform, written only when it differs from what was last written here.
func _put(main: Node, mat: ShaderMaterial, param: String, value: Variant) -> void:
	if _last_pushed.has(param) and _last_pushed[param] == value:
		return
	_last_pushed[param] = value
	_pushes += 1
	if main.has_method("_sky_set"):
		main.call("_sky_set", mat, param, value)
	else:
		mat.set_shader_parameter(param, value)
