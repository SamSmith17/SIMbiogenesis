@tool
extends Node3D

## Realistic day/night cycle simulation with astronomically accurate moon phases and full date/time tracking.
## Supports real-world dates from year 1 to 9999, with proper sun/moon/star positions.

const HOURS_IN_DAY : float = 24.0
const DAYS_IN_YEAR : int = 365
const DAYS_IN_LEAP_YEAR : int = 366
const PLACED_PROPS_UI_SCRIPT := preload("res://scenes/ui/placed_props_ui.gd")
const PlacedLightService := preload("res://core/placed_lights/placed_light_service.gd")

# ==================== DATE/TIME SYSTEM ====================

## Astronomy + timekeeping engine (see core/celestial_clock.gd). Owns the
## calendar, observer location, and all celestial math; Main delegates state
## to it and applies the results to lights, sky shader, and environment.
## Declared before the exported properties below so it already exists when
## their default initializers run the delegating setters during _init.
var clock : CelestialClock = CelestialClock.new()

## Year (1-9999) - defaults to current system year
@export_range( 1, 9999, 1 ) var year : int = 2026 :
	set( value ) :
		clock.year = value
		_force_planet_update()
		_update()
	get :
		return clock.year

## Month (1-12) - defaults to current system month
@export_range( 1, 12, 1 ) var month : int = 1 :
	set( value ) :
		clock.month = value
		_force_planet_update()
		_update()
	get :
		return clock.month

## Day of month (1-31, clamped to valid days for month) - defaults to current system day
@export_range( 1, 31, 1 ) var day : int = 26 :
	set( value ) :
		clock.day = value
		_force_planet_update()
		_update()
	get :
		return clock.day

## Time of day in hours (0-24)
@export_range( 0.0, HOURS_IN_DAY, 0.0001 ) var day_time : float = 12.0 :
	set( value ) :
		clock.day_time = value
		_force_planet_update()
		_update()
	get :
		return clock.day_time

## Day of year (1-365/366, calculated from month/day)
var day_of_year : int :
	get:
		return clock.day_of_year

## Absolute hours since year 1 Jan 1 00:00 — the canonical reversible timecode.
## Setting it scrubs the whole calendar + time-of-day and refreshes the sky.
func get_absolute_hours() -> float :
	return clock.get_absolute_hours()

func set_absolute_hours( h: float ) -> void :
	clock.set_absolute_hours( h )
	if not Engine.is_editor_hint() :
		_force_planet_update()
		_update()

# ==================== LOCATION ====================

## Latitude in degrees (-90 to 90). Default: Bombay Beach, CA.
## Full GPS precision (1e-7° ≈ 1 cm); prefer apply_location() so all location
## consumers (weather, persistence, other UIs) stay in sync.
@export_range( -90.0, 90.0, 0.0000001 ) var latitude : float = 33.3561 :
	set( value ) :
		clock.latitude = value
		_update()
	get :
		return clock.latitude

## Longitude in degrees (-180 to 180). Default: Bombay Beach, CA.
@export_range( -180.0, 180.0, 0.0000001 ) var longitude : float = -115.7366 :
	set( value ) :
		clock.longitude = value
		_update()
	get :
		return clock.longitude

## Emitted whenever the observer location changes (any source). UIs listen to
## stay in sync; WeatherService re-fetches on its own location poll.
signal location_changed( lat : float, lon : float )

## Automatically switch DST on/off based on US rules (2nd Sunday March - 1st Sunday November)
@export var auto_dst : bool = true :
	set( value ) :
		clock.auto_dst = value
		_update()
	get :
		return clock.auto_dst

## Manual DST override (only used when auto_dst is false)
@export var manual_dst : bool = false :
	set( value ) :
		clock.manual_dst = value
		_update()
	get :
		return clock.manual_dst

## Returns true if DST is currently active (either auto-calculated or manual)
func is_dst_active() -> bool :
	return clock.is_dst_active()

# ==================== ASTRONOMICAL PARAMETERS ====================

## Earth's axial tilt (causes seasons)
@export_range( -180.0, 180.0, 0.01 ) var planet_axial_tilt : float = 23.44 :
	set( value ) :
		clock.planet_axial_tilt = value
		_update()
	get :
		return clock.planet_axial_tilt

## Moon's orbital inclination to the ecliptic
@export_range( -180.0, 180.0, 0.01 ) var moon_orbital_inclination : float = 5.14 :
	set( value ) :
		moon_orbital_inclination = value
		_update_moon()

## Synodic month - time for moon to complete phase cycle
@export_range( 0.1, DAYS_IN_YEAR, 0.01 ) var moon_orbital_period : float = 29.530588 :
	set( value ) :
		clock.moon_orbital_period = value
		_update_moon()
	get :
		return clock.moon_orbital_period

## Day of the lunar cycle to start on (0 = new moon, ~14.76 = full moon)
@export_range( 0.0, 29.53, 0.01 ) var moon_phase_offset : float = 0.0 :
	set( value ) :
		clock.moon_phase_offset = value
		_update_moon()
	get :
		return clock.moon_phase_offset

# ==================== VISUAL SETTINGS ====================

@export_range( 0.0, 1.0, 0.01 ) var clouds_cutoff : float = 0.5 :
	set( value ) :
		# Reject non-finite: this is pushed to the sky shader, where NaN/Inf can hang the GPU.
		var v := clampf( value, 0.0, 1.0 ) if is_finite( value ) else 0.5
		if v == clouds_cutoff :
			return
		clouds_cutoff = v
		_update_clouds()

@export_range( 0.0, 1.0, 0.01 ) var clouds_weight : float = 0.0 :
	set( value ) :
		var v := clampf( value, 0.0, 1.0 ) if is_finite( value ) else 0.0
		if v == clouds_weight :
			return
		clouds_weight = v
		_update_clouds()

## High wispy cirrus streak clouds (independent of the cumulus layer above).
## 0 = none, ~0.35 = fair-weather wisps, 1 = heavily streaked sky. The live value is
## written by SolarUI from the weather (scaled by cirrus_user_scale below).
@export_range( 0.0, 1.0, 0.01 ) var cirrus_amount : float = 0.3 :
	set( value ) :
		var v := clampf( value, 0.0, 1.0 ) if is_finite( value ) else 0.0
		if v == cirrus_amount :
			return
		cirrus_amount = v
		_update_clouds()

## User multiplier over the weather-driven cirrus amount (gear slider). 1.0 = as the
## weather dictates, 0 = suppress cirrus, 2 = double. SolarUI reads this each tick.
var cirrus_user_scale : float = 1.0 :
	set( value ) :
		cirrus_user_scale = clampf( value, 0.0, 2.0 ) if is_finite( value ) else 1.0

var cirrus_wave_frequency_scale : float = 1.0 :
	set( value ) :
		cirrus_wave_frequency_scale = clampf( value, 0.0, 5.0 ) if is_finite( value ) else 1.0

var cirrus_wave_intensity_scale : float = 1.0 :
	set( value ) :
		cirrus_wave_intensity_scale = clampf( value, 0.0, 2.0 ) if is_finite( value ) else 1.0

## Weather light factor - set by SolarUI to attenuate sun/moon based on cloud cover
## 1.0 = clear sky full brightness, 0.15 = heavy overcast
## Setter rejects non-finite values: a NaN/Inf here would propagate into
## DirectionalLight3D.light_energy and hang the GPU driver (TDR), corrupting the
## whole desktop compositor. This is the first line of GPU-safety defense.
var weather_light_factor : float = 1.0 :
	set(value):
		weather_light_factor = clampf(value, 0.0, 4.0) if is_finite(value) else 1.0
		if clear_sky_override :
			weather_light_factor = 1.0

## A clear sky for a video export ("Clouds: none"): no cloud layers, no cloud
## shadows, the sun at full clear-sky strength. Visual only — the weather data,
## the PV physics and every reading are unchanged. Set by ClimelapseSkyDirector
## for the length of an export or a preview, never saved.
var clear_sky_override : bool = false :
	set(value):
		clear_sky_override = value
		if value :
			weather_light_factor = 1.0
		_update_clouds()

## Extreme-weather sun dimming, 0..1. SEPARATE from weather_light_factor on
## purpose: solar_ui._apply_smooth_weather_lighting owns that one through a
## per-frame lerp (see the note at _update_sun), so a hazard writing it directly
## would strobe. This multiplies alongside it instead, leaving one owner each.
var _hazard_light_factor : float = 1.0 :
	set( value ) :
		_hazard_light_factor = clampf( value, 0.0, 1.0 ) if is_finite( value ) else 1.0
## Tonemap exposure shift under haze, added alongside lightning_flash_boost.
var _hazard_exposure_offset : float = 0.0
## Volumetric-fog overrides for an emissive dust wall, produced by
## AtmosphereApplier.volumetric_for and consumed by
## _apply_advanced_rendering_toggles (which owns volumetric fog).
var _hazard_vol : Dictionary = {}
## The sun's clear-air colour for the current altitude (DaylightModel) and the
## extreme-weather tint on top of it. The light carries their PRODUCT, so a
## cleared hazard restores the altitude colour rather than flat white.
var _sun_clear_color : Color = Color.WHITE
var _hazard_sun_tint : Color = Color.WHITE

## Atmospheric perspective/fog (0 = clear, 0.2 = light haze, 0.5 = moderate, 1 = heavy)
@export_range( 0.0, 1.0, 0.01 ) var fog_amount : float = 0.2 :
	set( value ) :
		fog_amount = value
		_update_environment()

## Dusk anti-washout control: reduces haze density while sun is still above the horizon.
## Higher values keep distant mountains darker from ~17:00 to sunset.
@export_range( 0.0, 0.00025, 0.00001 ) var pre_sunset_reduction_strength : float = 0.00010 :
	set( value ) :
		pre_sunset_reduction_strength = value
		_update_environment()

## Dusk color bias: 0 = warmer dusk haze, 1 = cooler blue-grey dusk haze.
## Increase this to push mountains toward realistic blue-dark silhouettes.
@export_range( 0.0, 1.0, 0.01 ) var twilight_cool_bias : float = 0.65 :
	set( value ) :
		twilight_cool_bias = value
		_update_environment()

@export var use_day_time_for_shader : bool = false :
	set( value ) :
		use_day_time_for_shader = value
		_update_shader()

## Time multiplier. 0 = paused, 1.0 = 1 hour per second, 1/3600 = 1x real-time
## (TimeDirector.REALTIME_SCALE_REF); the 0.01 default is 36x.
## Writing this sets the USER's intent (`clock.base_time_scale`); reading it
## returns the EFFECTIVE value, which a subsystem holding a clock claim may be
## overriding. See push_clock_claim below.
@export_range( 0.0, 10.0, 0.0001 ) var time_scale : float = 0.01 :
	set( value ) :
		clock.time_scale = value
	get :
		return clock.time_scale


## Take a named, temporary claim on clock state — the supported way for a
## subsystem to commandeer the clock. `values` may carry "time_scale" and
## "analemma_mode". Pass exclusive=true for the "this system owns the clock"
## contract (video export, challenge bake): competing claims then become logged
## no-ops. Returns false if refused.
##
## This replaces nine private `_saved_time_scale` fields that each stashed and
## restored the value by hand. They did not nest — a claim taken while another
## was live snapshotted the OTHER one's temporary value and restored that, so
## e.g. opening the SoI snowglobe during CSV playback left the clock stuck
## paused with nothing able to unpause it. See core/clock_claims.gd.
func push_clock_claim( owner: String, values: Dictionary, exclusive: bool = false ) -> bool :
	var ok : bool = clock.claim_clock( owner, values, exclusive )
	if ok :
		_apply_clock_claim_values()
	return ok


## Release a named claim. Idempotent, so it is safe on every exit path.
func pop_clock_claim( owner: String ) -> void :
	clock.release_clock( owner )
	_apply_clock_claim_values()


## True while some subsystem holds the clock exclusively (UI should disable its
## speed controls rather than let the user press a button that a logged no-op
## will silently swallow).
func clock_is_owned() -> bool :
	return not clock.clock_owner().is_empty()


## Owner of the claim that is HOLDING the clock still (a time_scale claim of
## 0), or "" when time is free to run. The timeline shows it, because Play and
## the speed buttons write the user's base scale and a 0 claim above it makes
## them silently do nothing.
func clock_hold_owner() -> String :
	var owner : String = clock.claims.owner_of( "time_scale" )
	if owner.is_empty() :
		return ""
	if float( clock.claims.value_or( "time_scale", 1.0 ) ) > 0.0 :
		return ""
	return owner


## `analemma_mode` lives here, not on the clock, and its setter has side
## effects — so the claim stack carries the value and Main applies it. Absent
## from every live claim means "whatever the user last chose", which is what
## `_analemma_user_intent` remembers.
func _apply_clock_claim_values() -> void :
	var want : bool = bool( clock.claims.value_or( "analemma_mode", _analemma_user_intent ) )
	if analemma_mode != want :
		_analemma_applying_claim = true
		analemma_mode = want
		_analemma_applying_claim = false


# ==================== CAMERA CLAIMS ====================

## Which camera is live, as an ordered claim stack — the camera counterpart of
## the clock claims above, and for the same reason. See core/camera_claims.gd
## for the bug that private saved-camera fields cannot avoid.
##
## The service is PURE (it stores instance ids, never nodes); everything
## side-effecting lives here, in ONE place, so restore knowledge is not spread
## across eleven subsystems.
var camera_claims : CameraClaims = CameraClaims.new()
## The camera to fall back to when the stack empties — the player's, captured
## the first time anyone claims.
var _base_camera_id : int = 0
var _saved_shadow_distance : float = -1.0


## Take a named claim on the active camera. `values` may carry `camera_id`
## (int, from Object.get_instance_id()), `hide_player_mesh`,
## `shadow_max_distance` and `prop_cull_scale_m`. Returns false if refused by
## a foreign exclusive claim.
func push_camera_claim( owner: String, values: Dictionary, exclusive: bool = false ) -> bool :
	if _base_camera_id == 0 :
		var cur := get_viewport().get_camera_3d()
		if cur != null :
			_base_camera_id = cur.get_instance_id()
	var ok : bool = camera_claims.claim( owner, values, exclusive )
	if ok :
		_apply_camera_claim()
	return ok


## Release a named claim. Idempotent, so it is safe on every exit path —
## including one that runs twice.
func pop_camera_claim( owner: String ) -> void :
	camera_claims.release( owner )
	_apply_camera_claim()


func camera_is_owned() -> bool :
	return not camera_claims.exclusive_owner().is_empty()


## Resolve the top-most claim and apply it. An id whose object has been freed
## falls through to the base camera rather than leaving the viewport pointing
## at nothing — which is the failure mode the whole service exists to prevent.
func _apply_camera_claim() -> void :
	var want_id : int = camera_claims.effective_camera_id()
	if want_id == 0 :
		want_id = _base_camera_id
	var cam := instance_from_id( want_id ) as Camera3D if want_id != 0 else null
	if cam == null and want_id != _base_camera_id :
		cam = instance_from_id( _base_camera_id ) as Camera3D if _base_camera_id != 0 else null
	if cam != null and is_instance_valid( cam ) :
		cam.current = true

	# Side-effecting keys. Each reverts by construction when the stack empties,
	# because value_or() falls back to the base we pass in.
	var hide_mesh : bool = bool( camera_claims.value_or( "hide_player_mesh", false ) )
	var body := get_node_or_null( "Player" )
	if body != null and body.has_method( "set_body_visible" ) :
		body.call( "set_body_visible", not hide_mesh )

	if sun != null :
		if _saved_shadow_distance < 0.0 :
			_saved_shadow_distance = sun.directional_shadow_max_distance
		sun.directional_shadow_max_distance = maxf(
			float( camera_claims.value_or( "shadow_max_distance", _saved_shadow_distance ) ),
			_saved_shadow_distance )

	# Distance culling is tuned for eye level; a camera 2 km up needs its reach
	# extended or the settlement renders as bare terrain. 0 restores the tier.
	var cull : float = float( camera_claims.value_or( "prop_cull_scale_m", 0.0 ) )
	if not is_equal_approx( cull, PropRenderTuning.scale_override_m ) :
		PropRenderTuning.scale_override_m = cull
		PropRenderTuning.apply_to_all( self )

# ==================== GAMEPLAY MECHANICS ====================

## When true, survival mechanics (health drain, hydration loss, fire, fall damage) are disabled.
## Managed by TimeUI based on time speed and user toggle.
var gameplay_mechanics_paused : bool = true   # Off by default; TimeUI toggle can enable

## Hydro Lab open: pause heavy world CPU (terrain snow, veg uniforms, player,
## conduit follow) while ResourceFlowEngine + Lab UI keep ticking. Root viewport
## already has disable_3d while the graph is open — this kills the leftover
## _process storm that kept Lab at ~10 fps on 30 km maps.
var _world_suspended_for_lab: bool = false
var _lab_saved_player_process: Node.ProcessMode = Node.PROCESS_MODE_INHERIT
var _lab_soi_lite_was_on: bool = false


func is_world_suspended_for_lab() -> bool:
	return _world_suspended_for_lab


func set_world_suspended_for_lab(on: bool) -> void:
	if _world_suspended_for_lab == on:
		return
	_world_suspended_for_lab = on
	var soi := get_node_or_null("/root/SoiService")
	var veg_sync := get_node_or_null("/root/VegetationEnvironmentSync")
	var veg_wind := get_node_or_null("/root/VegetationWindDriver")
	if on:
		_lab_soi_lite_was_on = bool(soi.get("preview_lite")) if soi != null else false
		if soi != null and soi.has_method("set_preview_lite"):
			soi.call("set_preview_lite", true)
		if veg_sync != null:
			veg_sync.set_process(false)
		if veg_wind != null:
			veg_wind.set_process(false)
		if player != null and is_instance_valid(player):
			_lab_saved_player_process = player.process_mode
			player.process_mode = Node.PROCESS_MODE_DISABLED
	else:
		if veg_sync != null:
			veg_sync.set_process(true)
		if veg_wind != null:
			veg_wind.set_process(true)
		if player != null and is_instance_valid(player):
			player.process_mode = _lab_saved_player_process
		if soi != null and soi.has_method("set_preview_lite"):
			# Restore prior lite flag; Elev/Site will re-enable if they need it.
			soi.call("set_preview_lite", _lab_soi_lite_was_on)

# ==================== FIRE SETTINGS ====================

## Enable random fires (fires can still be triggered manually with F key when disabled)
@export var enable_random_fires : bool = false

## Spawn fire extinguisher pickups around the scene (disable to hide pickups)
@export var spawn_extinguisher_pickups : bool = false

## Optional per-map rules and crisis/pickup data. If null, rules autoload is filled from exports above.
@export var scenario_config : ScenarioConfig

## Fire spread range in meters (how far fire can jump to nearby objects)
@export_range( 1.0, 40.0, 0.5 ) var fire_spread_range : float = 8.0

## Fire engulf range in meters (how far fire can engulf nearby objects when intense)
@export_range( 1.0, 30.0, 0.5 ) var fire_engulf_range : float = 5.0

## Sun light intensity (0 = use node default)
@export_range( 0.0, 10.0, 0.01 ) var sun_base_enegry : float = 0.0 :
	set( value ) :
		sun_base_enegry = value
		_update_sun()

## Sun apparent size in the sky
@export_range( 0.02, 0.5, 0.01 ) var sun_size : float = 0.15 :
	set( value ) :
		sun_size = value
		_update_celestial_sizes()

## Sun corona glow strength (soft radial halo around the disc; 0 = hard disc only)
@export_range( 0.0, 4.0, 0.05 ) var sun_glow : float = 1.4 :
	set( value ) :
		sun_glow = value
		_update_celestial_sizes()

## Sun corona glow radius (multiple of the sun disc size)
@export_range( 1.0, 30.0, 0.5 ) var sun_glow_size : float = 9.0 :
	set( value ) :
		sun_glow_size = value
		_update_celestial_sizes()

## Broad atmospheric aureole washing the sky around the sun (Mie forward-scatter; sunset drama)
@export_range( 0.0, 3.0, 0.05 ) var sun_aureole : float = 0.8 :
	set( value ) :
		sun_aureole = value
		_update_celestial_sizes()

## Twilight drama: scales the horizon fire band, the aureole/glow near the
## horizon and the Belt of Venus opposite the sun (sky.gdshader). 1 = natural.
@export_range( 0.0, 2.0, 0.05 ) var twilight_drama : float = 1.2 :
	set( value ) :
		twilight_drama = clampf( value, 0.0, 2.0 ) if is_finite( value ) else 1.2
		_update_celestial_sizes()

## Twilight length: scales the solar-depression ramp that the sky, the ambient,
## the fog and the glow all follow after sunset (DaylightModel.sky_light —
## mirrored by daylight_fraction() in sky.gdshader). 1 = exp(−0.25/°), the
## physical twilight compressed for a fixed-exposure renderer; 2 = twice as slow.
@export_range( 0.25, 3.0, 0.05 ) var twilight_length : float = 1.0 :
	set( value ) :
		twilight_length = clampf( value, 0.25, 3.0 ) if is_finite( value ) else 1.0
		_update_celestial_sizes()
		_update_environment()

## Low-sun warmth: strength of the Rayleigh reddening of the DIRECT sun and
## moon light near the horizon (DaylightModel.direct_color). 0 = white light at
## every altitude; 1 = ≈2100 K on the horizon, ≈3700 K at 5°, neutral by 30°.
@export_range( 0.0, 2.0, 0.05 ) var sun_warmth : float = 1.0 :
	set( value ) :
		sun_warmth = clampf( value, 0.0, 2.0 ) if is_finite( value ) else 1.0
		_update_sun()
		_update_moon()

## Night sky — airglow band strength/colour, light-pollution dome, moonlit-sky
## wash. Each is a separate light source in the shader's NIGHT block; all zero
## on a moonless night = a Bortle-1 wilderness sky.
@export_range( 0.0, 1.0, 0.01 ) var airglow_strength : float = 0.25 :
	set( value ) :
		airglow_strength = clampf( value, 0.0, 1.0 ) if is_finite( value ) else 0.25
		_update_celestial_sizes()
@export var airglow_color : Color = Color( 0.16, 0.30, 0.22 ) :
	set( value ) :
		airglow_color = value
		_update_celestial_sizes()
@export_range( 0.0, 1.0, 0.01 ) var light_pollution : float = 0.0 :
	set( value ) :
		light_pollution = clampf( value, 0.0, 1.0 ) if is_finite( value ) else 0.0
		_update_celestial_sizes()
@export var light_pollution_color : Color = Color( 0.95, 0.62, 0.35 ) :
	set( value ) :
		light_pollution_color = value
		_update_celestial_sizes()
@export_range( 0.0, 2.0, 0.05 ) var moon_sky_glow : float = 1.0 :
	set( value ) :
		moon_sky_glow = clampf( value, 0.0, 2.0 ) if is_finite( value ) else 1.0
		_update_celestial_sizes()

## Horizon — where the ground meets the sky (sky.gdshader HORIZON block).
## Settings → Environment → Horizon. Angles are in degrees here and pushed to
## the shader as sin(elevation).
## Raise (+) or lower (−) the sky's horizon line.
@export_range( -5.0, 5.0, 0.05 ) var horizon_height_deg : float = 0.0 :
	set( value ) :
		horizon_height_deg = clampf( value, -5.0, 5.0 ) if is_finite( value ) else 0.0
		_update_celestial_sizes()
## How far below the line the sky takes to reach the horizon colour.
@export_range( 0.05, 10.0, 0.05 ) var horizon_softness_deg : float = 1.7 :
	set( value ) :
		horizon_softness_deg = clampf( value, 0.05, 10.0 ) if is_finite( value ) else 1.7
		_update_celestial_sizes()
## A band of horizon colour fading up into the sky (0 = none).
@export_range( 0.0, 1.0, 0.01 ) var horizon_haze : float = 0.45 :
	set( value ) :
		horizon_haze = clampf( value, 0.0, 1.0 ) if is_finite( value ) else 0.45
		_update_celestial_sizes()
@export_range( 0.5, 25.0, 0.5 ) var horizon_haze_height_deg : float = 5.0 :
	set( value ) :
		horizon_haze_height_deg = clampf( value, 0.5, 25.0 ) if is_finite( value ) else 5.0
		_update_celestial_sizes()
## true = the horizon takes the live haze colour (the colour the fog paints
## distant ground), so far terrain and the sky under it match at every hour.
## false = horizon_user_color.
@export var horizon_match_haze : bool = true :
	set( value ) :
		horizon_match_haze = value
		_update_environment()
@export var horizon_user_color : Color = Color( 0.0, 0.5, 0.6 ) :
	set( value ) :
		horizon_user_color = value
		_update_environment()

## Atmospheric haze (distance fog) — scales on the time-of-day curve in
## _update_environment, so 1.0 everywhere = the built-in look.
@export_range( 0.0, 4.0, 0.05 ) var haze_density_mult : float = 1.0 :
	set( value ) :
		haze_density_mult = clampf( value, 0.0, 4.0 ) if is_finite( value ) else 1.0
		_update_environment()
## How much of distant ground takes the sky's own colour (fog_aerial_perspective).
@export_range( 0.0, 1.6, 0.05 ) var haze_aerial_mult : float = 1.0 :
	set( value ) :
		haze_aerial_mult = clampf( value, 0.0, 1.6 ) if is_finite( value ) else 1.0
		_update_environment()
## The haze's brightening toward the sun (fog_sun_scatter).
@export_range( 0.0, 4.0, 0.05 ) var haze_sun_glow_mult : float = 1.0 :
	set( value ) :
		haze_sun_glow_mult = clampf( value, 0.0, 4.0 ) if is_finite( value ) else 1.0
		_update_environment()
@export var day_haze_color : Color = Color( 0.68, 0.78, 0.94 ) :
	set( value ) :
		day_haze_color = value
		_update_environment()
## How far the horizon and the distance haze follow the weather (HorizonModel):
## grey under a cloud deck, dark under rain cloud, whiter and thicker in damp
## air, thicker in rain. 0 = the same clear-day haze whatever the sky does.
@export_range( 0.0, 1.0, 0.01 ) var horizon_weather : float = 1.0 :
	set( value ) :
		horizon_weather = clampf( value, 0.0, 1.0 ) if is_finite( value ) else 1.0
		_update_environment()
## Exposure follows the light (ExposureAdapt): 1 = an overcast noon and the hour round sunset are
## exposed up the way an eye or a camera would, 0 = one fixed exposure whatever the light.
@export_range( 0.0, 1.0, 0.01 ) var exposure_follows_light : float = 1.0 :
	set( value ) :
		exposure_follows_light = clampf( value, 0.0, 1.0 ) if is_finite( value ) else 1.0
## The eased multiplier on tonemap_exposure (1 = none) and when it was last stepped.
var _exposure_adapt : float = 1.0
var _exposure_adapt_ms : int = 0
var _exposure_adapt_hour : float = 0.0
## HorizonModel's last answer (see _horizon_for_weather); {} before the first update.
var _horizon_wx : Dictionary = {}
## For checks and tour shots: {"rh": 0..1, "rain_mmh": x} laid over the weather's own
## humidity and rain ({} = the weather). Never saved.
var horizon_inputs_override : Dictionary = {}
## The weather's humidity and rain, read at most once a second (the model runs at 20 Hz).
var _horizon_wx_inputs : Dictionary = {}
var _horizon_wx_inputs_ms : int = -100000
var _horizon_wx_inputs_h : float = -1.0e12
## What the two are on their way to (advance_clouds).
var _horizon_wx_target : Dictionary = {}

## Defaults for Settings → Environment's "Reset horizon & haze".
const HORIZON_HAZE_DEFAULTS := {
	"horizon_height_deg": 0.0,
	"horizon_softness_deg": 1.7,
	"horizon_haze": 0.45,
	"horizon_haze_height_deg": 5.0,
	"horizon_match_haze": true,
	"horizon_user_color": Color( 0.0, 0.5, 0.6 ),
	"haze_density_mult": 1.0,
	"haze_aerial_mult": 1.0,
	"haze_sun_glow_mult": 1.0,
	"day_haze_color": Color( 0.68, 0.78, 0.94 ),
	"horizon_weather": 1.0,
	"exposure_follows_light": 1.0,
	"twilight_cool_bias": 0.65,
	"late_day_clearing": 0.4,
	"sky_zenith_color": Color( 0.25, 0.55, 0.95 ),
	"sky_horizon_color": Color( 0.7, 0.85, 1.0 ),
}

## Moon light intensity (0 = use node default)
@export_range( 0.0, 10.0, 0.01 ) var moon_base_enegry : float = 0.0 :
	set( value ) :
		moon_base_enegry = value
		_update_moon()

## Enable moon shadows (pale moonlight shadows on clear nights)
@export var moon_shadows_enabled : bool = true

## Moon shadow max distance (how far moon shadows render)
@export_range( 10.0, 500.0, 10.0 ) var moon_shadow_distance : float = 150.0

## Minimum moon brightness (0-1) required to cast shadows
## Full moon = 1.0, so 0.7 means shadows only near full moon
@export_range( 0.0, 1.0, 0.05 ) var moon_shadow_threshold : float = 0.5

## Site Plan night-visibility boost (set by graph_soi_preview_service while
## the top-down preview is live, restored to 1.0 on every exit path). Lives
## HERE because _update_moon rewrites light_energy/shadow_enabled every pass —
## a boost applied from outside would be stomped on the next update. >1 also
## relaxes the phase gate so a part moon still casts the readable moonshadows
## the plan view asks for.
var moon_light_boost : float = 1.0

## Shadow quality profile:
## 0 = Low (performance), 1 = Medium, 2 = High, 3 = Ultra (sharpest/longest shadows)
@export_range( 0, 3, 1 ) var shadow_quality : int = 2 :
	set( value ) :
		shadow_quality = clampi( value, 0, 3 )
		_apply_shadow_quality()

## The opacity of directional shadows cast by the sun and moon.
@export_range( 0.0, 1.0, 0.05 ) var shadow_opacity : float = 1.0 :
	set( value ) :
		shadow_opacity = clampf( value, 0.0, 1.0 )
		if is_instance_valid( sun ) :
			sun.set("light_energy", sun_base_enegry) # Ensure properties reset or trigger updates
			sun.set("shadow_opacity", shadow_opacity)
		if is_instance_valid( moon ) :
			moon.set("shadow_opacity", shadow_opacity)

## Vegetation shadow casting (trees/shrubs). OFF by default — wide-area vegetation
## shadows are a heavy GPU cost in normal play and only matter for solar shadow
## analysis. Toggling this flips already-scattered vegetation live (no regen);
## grass never casts. See VegetationShadowPolicy.
@export var vegetation_shadows_enabled : bool = false :
	set( value ) :
		vegetation_shadows_enabled = value
		if is_inside_tree() :
			VegetationShadowPolicy.set_enabled( value, get_tree() )

## Global graphics quality preset (distinct from per-light shadow_quality above).
## Bundles the heaviest GPU knobs the project formerly hardcoded in project.godot:
## directional shadow atlas size, soft-shadow filter quality, and TAA.
## 0 = Low, 1 = Medium, 2 = High, 3 = Ultra (Phase 4: also drives the
## vegetation tier — detail rings, leaf shells, instance caps, veg shadows).
## Default (High) reproduces the project baseline.
@export_range( 0, 3, 1 ) var graphics_quality : int = 2 :
	set( value ) :
		graphics_quality = clampi( value, 0, 3 )
		_apply_graphics_quality()

## Moon apparent size in the sky
@export_range( 0.01, 0.2, 0.005 ) var moon_size : float = 0.148 :
	set( value ) :
		moon_size = value
		_update_celestial_sizes()

## Moon glow intensity (0 = no glow, 1 = moderate, 2 = strong)
@export_range( 0.0, 2.0, 0.05 ) var moon_glow : float = 0.5 :
	set( value ) :
		moon_glow = value
		_update_celestial_sizes()

# ==================== CAMERA (user-tunable) ====================

## First-person player camera field of view, in degrees. 0 = leave the scene's
## own camera FOV untouched (per-map default). Non-zero overrides it.
var player_fov : float = 0.0 :
	set( value ) :
		if is_finite( value ) and value > 0.0 :
			player_fov = clampf( value, 30.0, 120.0 )
		else :
			player_fov = 0.0
		_apply_camera_fov()

## FPV drone camera field of view, in degrees (the drone reuses the player camera,
## so this is applied while mounted and reverted to player_fov on dismount).
## 0 = leave the scene default untouched.
var drone_fov : float = 0.0 :
	set( value ) :
		if is_finite( value ) and value > 0.0 :
			drone_fov = clampf( value, 30.0, 120.0 )
		else :
			drone_fov = 0.0
		_apply_camera_fov()

# ==================== ADVANCED RENDERING (user-tunable) ====================

## Multiplier over the automatic day/night ambient energy ramp.
var ambient_energy_mult : float = 1.0 :
	set( value ) :
		ambient_energy_mult = clampf( value, 0.0, 4.0 ) if is_finite( value ) else 1.0
		_update_environment()

## Sky contribution to ambient light (absolute, not ramped).
var ambient_sky_contribution : float = 0.15 :
	set( value ) :
		ambient_sky_contribution = clampf( value, 0.0, 1.0 ) if is_finite( value ) else 0.15
		_update_environment()

## Multiplier over the automatic day/night glow intensity ramp.
var glow_intensity_mult : float = 1.0 :
	set( value ) :
		glow_intensity_mult = clampf( value, 0.0, 4.0 ) if is_finite( value ) else 1.0
		_update_glow( _vegetation_night_factor )

## Master glow on/off (absolute toggle).
var glow_user_enabled : bool = true :
	set( value ) :
		glow_user_enabled = value
		_update_glow( _vegetation_night_factor )

var ssao_user_enabled : bool = true :
	set( value ) :
		ssao_user_enabled = value
		_apply_advanced_rendering_toggles()

# Default OFF: under Forward+ SSIL is real (it was a silent no-op on the old
# GL Compatibility renderer) and costs noticeably more than SSAO for a subtle
# effect on this outdoor scene. Users can enable it in gear settings (persisted).
var ssil_user_enabled : bool = false :
	set( value ) :
		ssil_user_enabled = value
		_apply_advanced_rendering_toggles()

var sdfgi_user_enabled : bool = false :
	set( value ) :
		sdfgi_user_enabled = value
		_apply_advanced_rendering_toggles()

## Multiplier over the DaylightModel-calibrated SDFGI baseline (1.0 = matches
## open-sky ambient outside the cascade; 0 = off; >1 boosts indoor/wall bounce).
var sdfgi_energy_mult : float = 1.0 :
	set( value ) :
		sdfgi_energy_mult = clampf( value, 0.0, 4.0 ) if is_finite( value ) else 1.0
		_update_sdfgi_state( 0.0, false )

## When false ("SDFGI on terrain" unchecked), Ground/DetailGround/sculpt tiles
## use `terrain_detail_no_sdfgi.gdshader` (`ambient_light_disabled` + sky-matched
## `terrain_sky_ambient`) so only 3D structures/props/vehicles receive SDFGI.
var sdfgi_terrain_enabled : bool = true :
	set( value ) :
		sdfgi_terrain_enabled = value
		TerrainBuilder.sdfgi_on_terrain = value
		if is_inside_tree() :
			var loader = get_node_or_null( "TerrainLoader" )
			if loader != null and loader.has_method( "set_sdfgi_on_terrain" ) :
				loader.set_sdfgi_on_terrain( value )
		_update_sdfgi_state( 0.0, false )

var volumetric_fog_user_enabled : bool = false :
	set( value ) :
		volumetric_fog_user_enabled = value
		_apply_advanced_rendering_toggles()

## Crepuscular "god rays" (light shafts). Implemented via Godot's volumetric fog +
## a boosted directional-light volumetric energy, so the sun casts visible shafts,
## most dramatically at sunrise/sunset. Tuned thin so it adds shafts, not a grey haze.
var god_rays_enabled : bool = false :
	set( value ) :
		god_rays_enabled = value
		# _apply_advanced_rendering_toggles fully handles the volumetric-fog + sun
		# shaft setup; no need for the heavier full _update_environment() here.
		_apply_advanced_rendering_toggles()

## Drifting cloud shadows: the direct sun dims and brightens as clouds pass, synced
## to the sky's cloud density/drift. A cheap global light attenuation (no per-pixel
## ground projection), so it costs nothing beyond one noise sample per env update.
var cloud_shadows_enabled : bool = true :
	set( value ) :
		cloud_shadows_enabled = value
		_update_sun()
		
var building_shadows_enabled : bool = false :
	set( value ) :
		building_shadows_enabled = value
		if is_inside_tree() :
			var loader = get_node_or_null( "TerrainLoader" )
			if loader != null and loader.has_method( "set_building_shadows" ) :
				loader.set_building_shadows( value )

## The rays the clouds' shadows leave in the sky round a low sun (SkyRays); 0 = none.
var sun_ray_strength : float = 1.0
## How bright the storms' lightning is (LightningVfx); 0 = none, no flashing.
var lightning_amount : float = 1.0

## How deeply a passing cloud can dim the direct sun (0 = off, 1 = strong).
var cloud_shadow_strength : float = 0.6 :
	set( value ) :
		cloud_shadow_strength = clampf( value, 0.0, 1.0 ) if is_finite( value ) else 0.6
		_update_sun()

## Lazily-created noise for the cloud-shadow drift (see _compute_cloud_shadow_factor).
var _cloud_shadow_noise : FastNoiseLite = null
## Cached cloud drift speed/direction — refreshed from Open-Meteo wind in _update_clouds().
var _cloud_shadow_speed : float = 2.0
var _cloud_shadow_dir : float = 0.2

## Explicit cloud texture scroll offsets accumulated per-frame from real velocity.
## Fixes the "boiling" glitch where changing direction/speed multiplied against
## a large elapsed time value.
var _cloud_uv_offset : Vector2 = Vector2.ZERO
var _cirrus_uv_offset : Vector2 = Vector2.ZERO

## F-042 slice 3a: the cloud deck's drift, in METRES, one slot per ETAGE (0 low,
## 1 mid, 2 high; scene x = east, y = south, the cells' own frame). Each slot
## integrates ITS wind (low = the 80 m wind, high = the 180 m wind, mid = their
## mean) at the cosmetic rate (SimFxRate.target_rate: true wind speed up to 1x,
## the square root of the clock's speed above it, at most CLOUD_DRIFT_RATE_CAP),
## so it never jumps with a speed change and stands still while paused. A slot wraps at +-4000 km only while its
## étage has no cloud (`cloud_etage_cover`, set by CloudSkyDriver), so the wrap is
## never seen. Pushed to the sky as `cloud_layer_drift_m` beside `cloud_uv_offset`
## (in _update_clouds). Cosmetic: not part of the deck, the sim never reads it.
const CLOUD_DRIFT_WRAP_M := 4000000.0
const CLOUD_DRIFT_RATE_CAP := 40.0
## A deck takes this long (real or video seconds) to take up a new wind.
const CLOUD_WIND_TAU_S := 10.0
## How fast the bearing of streaks and rolls may turn, degrees a second at 1x (more as the
## drift speeds up): a real wind turns a few tens of degrees in an hour.
const CLOUD_TURN_DEG_S := 0.01
## The shapes' own pace: the fine octaves slide this fast over the coarse one at 1x, so a
## cumulus is another cloud after about ten minutes; capped later than the drift, since
## in a time-lapse the boiling is what reads as weather.
const CLOUD_EVOLVE_MS := 0.7
const CLOUD_EVOLVE_RATE_CAP := 100.0
const CLOUD_EVOLVE_MAX_KM := 400.0
## Cover, storm weight and cirrus amount of the sky, and the horizon's damp and rain.
const CLOUD_SHOW_TAU_S := 0.7
var _cloud_drift_sent : PackedVector2Array = PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
var _cloud_ahead_lm : Vector4 = Vector4.ZERO
var _cloud_ahead_h : Vector2 = Vector2.ZERO
var _cloud_pattern_ang : float = 0.2 * TAU
var _cloud_evolve_s : float = 0.0
var _cloud_evolve_km : float = 0.0
## What the sky shows of (clouds_cutoff, clouds_weight, cirrus_amount).
var _sky_shown : Vector3 = Vector3( 1.0, 0.0, 0.0 )
## A video export or preview is placing the frames: the clock is held, but time passes for
## the clouds (ClimelapseSkyDirector calls advance_clouds).
var cloud_video : bool = false
var _cloud_drift_m : PackedVector2Array = PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
var _cloud_wind_low : Vector2 = Vector2( 4.0, 0.0 )
var _cloud_wind_high : Vector2 = Vector2( 12.0, 0.0 )
var _cloud_wind_low_target : Vector2 = Vector2( 4.0, 0.0 )
var _cloud_wind_high_target : Vector2 = Vector2( 12.0, 0.0 )
## The largest cover of each étage in the deck last pushed (low, mid, high).
var cloud_etage_cover : Vector3 = Vector3.ZERO
## The terrain's world y under the player, and its height above SEA level (NAN
## unknown): where the deck's heights start. Refreshed after the player has
## moved 200 m, and every 5 s (the terrain finishes loading after the first frame).
var cloud_ground_y : float = 0.0
var cloud_ground_asl_m : float = NAN
var _cloud_ground_known : bool = false
var _cloud_ground_xz : Vector2 = Vector2.ZERO
var _cloud_ground_age_s : float = 0.0

## Smoothly tracks the target Open-Meteo wind vectors so clouds have inertia
## and drift along curves during weather transitions instead of snapping.
var _current_cloud_vel : Vector2 = Vector2.ZERO
var _current_cirrus_vel : Vector2 = Vector2.ZERO
var _target_cloud_vel : Vector2 = Vector2.ZERO
var _target_cirrus_vel : Vector2 = Vector2.ZERO

## Antisolar rainbow visibility (0–1), driven by SolarUI when sun + rain align.
var rainbow_strength : float = 0.0

## Brief exposure bump when lightning strikes (decays in _process).
var lightning_flash_boost : float = 0.0

var _precipitation_vfx : PrecipitationVfx
var _lightning_vfx : LightningVfx
var _dust_smoke_vfx : DustSmokeVfx
## Microclimate ground fog (core/env/ground_fog_layer.gd) and the last resolved
## microclimate state it was fed — _apply_advanced_rendering_toggles reads the
## latter to force the volumetric pass on while the fog is present.
var _ground_fog : GroundFogLayer
var _mc_state : Dictionary = {}
## Blowing dust's ground-hugging layer: a second GroundFogLayer, capped at
## HazardState.haze_layer_m above the ground under the camera (fed from
## AtmosphereApplier.volumetric_for's layer_* keys in _update_hazard_vfx).
var _dust_layer : GroundFogLayer
var _dust_layer_ground_y : float = NAN
var _dust_layer_ground_xz : Vector2 = Vector2.INF
## The winter and storm LOOK (F-048 slice 1b): WinterLook.of( the combined
## hazard ), refreshed every frame. Look only: it reaches the `wx_look` shader
## global (snow cover, glaze, frost, hail on surfaces), PrecipitationVfx
## (snow, hail, ice crystals), the blowing-snow layer below and
## CloudSkyDriver (the storm deck). Nothing that simulates reads it.
var _winter_look : Dictionary = {}
## (-1: nothing pushed yet. The global outlives a scene, so the first frame
## of every world publishes its own, a zero included.)
var _wx_look_pushed : Vector4 = Vector4( -1.0, -1.0, -1.0, -1.0 )
## `wx_light` as last published: the closed sky's soft light and the look's
## share of the sun (WinterLook.light_vec). (0, 0, 0, 1) with no look.
var _wx_light_pushed : Vector4 = Vector4( -1.0, -1.0, -1.0, -1.0 )
## The most opaque the sun's shadows may be under the look's sky (1 = no look).
## SolarUI writes sun.shadow_opacity every frame and knows nothing of this:
## while the ceiling is under 1, _cap_sun_shadow runs after every _process
## (frame_pre_draw) and lowers what was written. When the look goes, the hook
## is dropped and SolarUI's next write stands as it is.
var _wx_shadow_ceiling : float = 1.0
## Blowing snow's low white layer: a third GroundFogLayer (its own colour and
## streaks, never the player's dust look).
var _snow_drift : GroundFogLayer
var _snow_drift_ground_y : float = NAN
var _snow_drift_ground_xz : Vector2 = Vector2.INF
## RenderProfile.weather_look_profile for the graphics preset.
var _weather_look_tier : Dictionary = {}
## DaylightModel.sky_light from the last environment update — lights the
## ground fog's droplets (GroundFogLayer.update_from).
var _fog_sky_light : float = 1.0
## Last value pushed to the `npc_night` global shader uniform (glow sticks).
var _npc_night_pushed : float = -1.0
## Cached ground elevation under the active camera + baseline ambient for SDFGI matching.
var _sdfgi_ground_y : float = NAN
var _sdfgi_ground_xz : Vector2 = Vector2.INF
var _sdfgi_prev_agl_m : float = 1.7
var _base_env_ambient_energy : float = 0.30
var _sdfgi_env_mod_mult : float = 1.0
var _last_moon_ambient : float = 0.0
var _last_night_amount : float = 0.0
var _terrain_sky_ambient_pushed : Vector3 = Vector3( -1.0, -1.0, -1.0 )

const CLOUDS_SPEED_BASE : float = 2.0
const CIRRUS_SPEED_BASE : float = 1.0

# ACES over Linear (Forward+ default): an A/B screenshot comparison (vista/
# golden-hour/night, both maps) showed Linear leaves distant terrain visibly
# pale/washed-out under the real HDR pipeline — ACES fixed that with no
# regression elsewhere. AgX was also compared and was nearly indistinguishable
# from Linear in this scene, so it wasn't chosen. Gear-panel override persists.
var tonemap_mode : int = Environment.TONE_MAPPER_ACES :
	set( value ) :
		tonemap_mode = clampi( value, 0, 4 )
		_apply_tonemap_settings()

var tonemap_exposure : float = 1.0 :
	set( value ) :
		tonemap_exposure = clampf( value, 0.1, 4.0 ) if is_finite( value ) else 1.0
		_apply_tonemap_settings()

var tonemap_white : float = 1.0 :
	set( value ) :
		tonemap_white = clampf( value, 0.1, 16.0 ) if is_finite( value ) else 1.0
		_apply_tonemap_settings()

## Forward+ MSAA level, independent of the TAA implied by graphics_quality —
## some players prefer MSAA's sharper edges over TAA's smoothing/ghosting
## trade-off on wind-animated vegetation. 0=Off, 1=2x, 2=4x, 3=8x.
var msaa_level : int = 0 :
	set( value ) :
		msaa_level = clampi( value, 0, 3 )
		_apply_msaa_level()
## While true the preset's MSAA (RenderProfile.graphics_profile "msaa") is
## applied with the preset; a level picked in Settings → Lighting turns it
## off (set_msaa_level) and that level stays through preset changes.
var msaa_follows_preset : bool = true
## F-042 Phase 2: the cloud detail tier (0 flat .. 3 towers+). Followed from
## the graphics preset while the player has not picked one, like MSAA, and
## pushed to the sky shader's cloud_detail uniform by _apply_cloud_detail().
var cloud_detail : int = 2
var cloud_detail_follows_preset : bool = true
## F-044 slice 5: the water tier (0 simple .. 3 full), followed from the graphics
## preset the same way and pushed to the water shaders' `water_quality` global.
var water_quality : int = 2
var water_quality_follows_preset : bool = true

## 3D render resolution scale (0.5–1.0). Below 1.0 the 3D world renders at a
## fraction of window resolution and is upscaled — the single biggest GPU lever
## for fill-bound scenes. UI stays at native resolution. Persisted to
## user://perf_prefs.cfg so it survives across sessions (hardware pref, not a
## per-save setting). Applied in _ready after the prefs load.
var render_scale_3d : float = 1.0 :
	set( value ) :
		render_scale_3d = clampf( value, 0.5, 1.0 )
		_apply_render_scale()

# ==================== CALCULATED SUNRISE/SUNSET ====================

## Calculated sunrise hour for current date/location (read-only, in clock time)
var sunrise_hour : float :
	get :
		return clock.sunrise_hour

## Calculated sunset hour for current date/location (read-only, in clock time)
var sunset_hour : float :
	get :
		return clock.sunset_hour

## Convert solar time to clock time (reverse of get_solar_time)
func solar_time_to_clock_time( solar_time: float ) -> float :
	return clock.solar_time_to_clock_time( solar_time )

# ==================== NODE REFERENCES ====================

@onready var environment : WorldEnvironment = get_node_or_null( "WorldEnvironment" ) as WorldEnvironment
@onready var sun : DirectionalLight3D = get_node_or_null( "Sun" ) as DirectionalLight3D
@onready var moon : DirectionalLight3D = get_node_or_null( "Moon" ) as DirectionalLight3D
@onready var planet_system : Node3D = get_node_or_null( "PlanetSystem" ) as Node3D
@onready var star_system : StarSystem = get_node_or_null( "StarSystem" ) as StarSystem
@onready var structure : Node3D = get_node_or_null( "LinkageLab_Export2" ) as Node3D
@onready var player : CharacterBody3D = get_node_or_null( "Player" ) as CharacterBody3D
@onready var game_over_ui : CanvasLayer = get_node_or_null( "UILayer/GameOverUI" ) as CanvasLayer
@onready var interaction_ui : CanvasLayer = get_node_or_null( "UILayer/InteractionPromptUI" ) as CanvasLayer
@onready var euc_ui : CanvasLayer = get_node_or_null( "UILayer/EUCUI" ) as CanvasLayer
@onready var crisis_event_manager : Node = get_node_or_null( "CrisisEventManager" )
@onready var crisis_event_ui : CanvasLayer = get_node_or_null( "UILayer/CrisisEventUI" ) as CanvasLayer
@onready var save_load_ui : CanvasLayer = get_node_or_null( "UILayer/SaveLoadUI" ) as CanvasLayer
## ChallengeRunner — systems-graph puzzle missions (lazy Main child).
var challenge_runner : Node = null
var toast_ui : ToastUI = null
var help_overlay_ui : HelpOverlayUI = null
var unified_library_ui : Control = null
const UNIFIED_LIBRARY_MODAL_SCRIPT := preload( "res://scenes/ui/unified_library_modal.gd" )
var linkage_lab_ui : Control = null
const LINKAGE_LAB_MODAL_SCRIPT := preload( "res://scenes/ui/linkage_lab_modal.gd" )
var linkage_build_guide_ui : Control = null
const LINKAGE_BUILD_GUIDE_SCRIPT := preload( "res://scenes/ui/linkage_build_guide_modal.gd" )
var linkage_hardware_ui : Control = null
var npc_anim_editor_ui : Control = null
var peltonlab_ui : Control = null
const PELTONLAB_MODAL_SCRIPT := preload( "res://scenes/ui/peltonlab_modal.gd" )
var windlab_ui : Control = null
const WINDLAB_MODAL_SCRIPT := preload( "res://scenes/ui/windlab_modal.gd" )
var tclab_ui : Control = null
const TCLAB_MODAL_SCRIPT := preload( "res://scenes/ui/tclab_modal.gd" )
var esplab_ui : Control = null
const ESPLAB_MODAL_SCRIPT := preload( "res://scenes/ui/esplab_modal.gd" )
var csplab_ui : Control = null
const CSPLAB_MODAL_SCRIPT := preload( "res://scenes/ui/csplab_modal.gd" )
var farmbotlab_ui : Control = null
const FARMBOTLAB_MODAL_SCRIPT := preload( "res://scenes/ui/farmbotlab_modal.gd" )
var batterylab_ui : Control = null
const BATTERYLAB_MODAL_SCRIPT := preload( "res://scenes/ui/batterylab_modal.gd" )
var ctrllab_ui : Control = null
const CTRLLAB_MODAL_SCRIPT := preload( "res://scenes/ui/ctrllab_modal.gd" )
var netlab_ui : Control = null
const NETLAB_MODAL_SCRIPT := preload( "res://scenes/ui/netlab_modal.gd" )
var displaylab_ui : Control = null
const DISPLAYLAB_MODAL_SCRIPT := preload( "res://scenes/ui/displaylab_modal.gd" )
## The real camera workspace (F-052, scenes/ui/realcam/realcam_workspace.gd).
var realcam_ui : Control = null
const REALCAM_WORKSPACE_SCRIPT := preload( "res://scenes/ui/realcam/realcam_workspace.gd" )
var material_library_ui : Control = null
const MATERIAL_LIBRARY_MODAL_SCRIPT := preload( "res://scenes/ui/material_library_modal.gd" )
const NPC_ANIM_EDITOR_SCRIPT := preload( "res://scenes/ui/npc_anim_editor.gd" )
const LINKAGE_HARDWARE_SCRIPT := preload( "res://scenes/ui/linkage_hardware_modal.gd" )
var scad_store_ui : Control = null
const SCAD_STORE_MODAL_SCRIPT := preload( "res://scenes/ui/scad_store_modal.gd" )
@onready var location_picker : Control = get_node_or_null( "UILayer/LocationPickerUI" ) as Control
@onready var projection_canvas : Control = get_node_or_null( "UILayer/ProjectionCanvas" ) as Control
@onready var pov_warp_overlay : Control = get_node_or_null( "UILayer/POVWarpOverlay" ) as Control

## First-run / confirmed location: written when user sets location in LocationPickerUI
const _LOCATION_USER_CFG : String = "user://location_prefs.cfg"
var _location_picker_open : bool = false

var _moon_shadow_quality_distance_scale : float = 1.0
var _session_playtime_seconds : float = 0.0

# Player spawn position
var player_spawn_position : Vector3 = Vector3(0, 2, 0)
var _placed_props_ui : Control = null
var player_spawn_rotation : Vector3 = Vector3.ZERO


## Autoload singleton "SaveSystem" is not available as global identifier in @tool scripts; use /root lookup.
func _save_game_service() -> SaveGameService:
	var ml := Engine.get_main_loop()
	if ml == null or not ( ml is SceneTree ) :
		return null
	var n : Node = ( ml as SceneTree ).root.get_node_or_null( "SaveSystem" )
	if n == null :
		return null
	return n as SaveGameService


# ==================== INITIALIZATION ====================

## Initialize date and time from the system clock
func _init_from_system_time() -> void :
	clock.init_from_system_time()
	_update()

func _enter_tree() -> void:
	# Register early: a parent's _enter_tree fires before its children's _ready(),
	# so ServiceLocator.main() resolves for the whole scene from the first frame.
	ServiceLocator.provide(ServiceLocator.MAIN, self)


func _ready() -> void :
	# Add to group so planet system can find us
	add_to_group( "main_scene" )
	# Tool-mode guard: avoid runtime-only wiring while editing the scene in the editor.
	if Engine.is_editor_hint() :
		_update()
		return
	var ul_svc := get_node_or_null( "UILayer" )
	if ul_svc != null :
		ServiceLocator.provide( ServiceLocator.UI_LAYER, ul_svc )
	# The UISP connection (Network Designer Phase 5): Main-owned, not an
	# autoload; reconnects on its own only to an instance that has worked.
	var uisp := UispService.new()
	uisp.name = "Uisp"
	add_child( uisp )
	ServiceLocator.provide( &"uisp", uisp )
	# What placed screens and projectors show (Display Lab Phase 3): one source
	# per feed, run only while a powered display showing it is watched.
	var display_feeds := DisplayFeedBus.new()
	display_feeds.name = "DisplayFeeds"
	add_child( display_feeds )

	# Initialize date/time from system clock (only at runtime, not in editor)
	_init_from_system_time()

	# Restore the user's chosen location so it persists across playtests
	# (independent of save games). Default scene coords stand until first set.
	_load_location_prefs()

	# The HUD layout manager: every always-on panel registers a region with it
	# and tools claim screen space, so nothing overlaps (scenes/ui/hud/).
	var hud := HudLayout.new()
	hud.name = "HudLayout"
	add_child( hud )

	_setup_toast_ui()
	_setup_help_overlay_ui()
	_setup_unified_library_ui()
	_setup_optimizer()
	_setup_village()
	_maybe_show_first_run_help()
	# Designs an AI tool simulated and sent to the game (docs/SIMKIT_MCP.md).
	if not SimkitMode.active() :
		get_tree().create_timer( 8.0 ).timeout.connect( _notify_ai_inbox )

	_apply_scenario_rules()

	if is_instance_valid( sun ) :
		sun.position = Vector3( 0.0, 0.0, 0.0 )
		sun.rotation = Vector3( 0.0, 0.0, 0.0 )
		sun.rotation_order = EULER_ORDER_ZXY
		if sun_base_enegry == 0.0 :
			sun_base_enegry = sun.light_energy
	if is_instance_valid( moon ) :
		moon.position = Vector3( 0.0, 0.0, 0.0 )
		moon.rotation = Vector3( 0.0, 0.0, 0.0 )
		moon.rotation_order = EULER_ORDER_ZXY
		if moon_base_enegry == 0.0 :
			moon_base_enegry = moon.light_energy
	# Defer shadow setup to ensure all nodes are fully loaded
	call_deferred( "_setup_shadows" )
	# Disable expensive shadow maps on decorative string-light OmniLights
	call_deferred( "_disable_string_light_omni_shadows" )
	# Store initial player spawn position
	if is_instance_valid( player ) :
		player_spawn_position = player.global_position
		player_spawn_rotation = player.rotation
		# Connect player fall death signal
		if player.has_signal( "player_died" ) :
			if not player.is_connected( "player_died", Callable( self, "_on_player_died_with_message" ) ) :
				player.connect( "player_died", Callable( self, "_on_player_died_with_message" ) )
		# Re-apply the configured FOV whenever the player enters/leaves FPV drone
		# mode (both modes share the player's Camera3D).
		var fov_cb := Callable( self, "_on_vehicle_camera_change" )
		if player.has_signal( "mounted_vehicle" ) and not player.is_connected( "mounted_vehicle", fov_cb ) :
			player.connect( "mounted_vehicle", fov_cb )
		if player.has_signal( "dismounted_vehicle" ) and not player.is_connected( "dismounted_vehicle", fov_cb ) :
			player.connect( "dismounted_vehicle", fov_cb )
		_apply_camera_fov()
	# Connect game over UI respawn signal
	if is_instance_valid( game_over_ui ) and game_over_ui.has_signal( "respawn_requested" ) :
		var respawn_cb := Callable( self, "_respawn_player" )
		if not game_over_ui.is_connected( "respawn_requested", respawn_cb ) :
			game_over_ui.connect( "respawn_requested", respawn_cb )
	# Connect all death zones
	_connect_death_zones()
	# Setup interaction UI for player
	_setup_interaction_ui()
	# Setup crisis event UI
	_setup_crisis_event_ui()
	# Connect all EUC/vehicles
	_connect_vehicles()
	# Auto-generate collision for structures (deferred to ensure meshes are loaded)
	call_deferred( "_setup_auto_collision" )
	# Setup crisis event system (deferred to ensure structure is loaded)
	call_deferred( "_setup_crisis_events" )
	call_deferred( "_build_placed_lights" )
	# Challenge runner (systems-graph missions; UI cards deferred to Composer)
	call_deferred( "_setup_challenge_runner" )
	# Spawn fire extinguisher pickups at strategic locations
	call_deferred( "_spawn_fire_extinguisher_pickups" )
	TerrainBuilder.sdfgi_on_terrain = sdfgi_terrain_enabled
	var tl_sdfgi := get_node_or_null( "TerrainLoader" )
	if tl_sdfgi != null and tl_sdfgi.has_method( "set_sdfgi_on_terrain" ) :
		tl_sdfgi.set_sdfgi_on_terrain( sdfgi_terrain_enabled )
	_apply_advanced_rendering_toggles()
	_apply_tonemap_settings()
	_apply_msaa_level()
	_load_render_scale_pref()
	_apply_render_scale()
	_setup_environment_vfx()
	_update()
	_setup_save_load_ui()
	_setup_location_picker()
	_setup_baked_placed_props_ui()
	_try_apply_pending_resume()
	call_deferred( "_setup_multi_monitor_on_load" )


func _try_apply_pending_resume() -> void :
	var sg : SaveGameService = _save_game_service()
	if sg == null :
		return
	var data : Dictionary = sg.take_pending_resume_payload()
	if data.is_empty() :
		return
	if not _apply_save_snapshot( data ) :
		push_warning( "Save/Load: pending resume could not be applied." )
		show_toast( "Could not resume your save — data was invalid or incompatible.", ToastUI.Level.ERROR )
		return
	# A world's resume also re-mounts the vehicle and reopens festival mode —
	# both need the built world, so this waits for the load itself.
	WorldSession.restore_extras( self, data )
	# Player._ready DEFERS _init_first_person_camera, which zeroes the camera
	# rotation after this resume already set it (every resume came back
	# looking at the horizon). Queued after it, this puts the saved view back.
	call_deferred( "_reapply_resume_view", data )


func _reapply_resume_view( data: Dictionary ) -> void :
	if not is_instance_valid( player ) :
		return
	var pd : Variant = data.get( "player", {} )
	if not ( pd is Dictionary ) or bool( ( pd as Dictionary ).get( "is_fpv_drone_mode", false ) ) :
		return
	var pdict : Dictionary = pd
	var cam_arm : Node3D = player.get_node_or_null( "CameraArm" )
	if cam_arm != null and pdict.has( "camera_arm_rotation" ) and not cam_arm.top_level :
		cam_arm.rotation = SaveSerialization.dict_to_vec3( pdict.get( "camera_arm_rotation", {} ) )
	var cam3d : Camera3D = player.get_node_or_null( "CameraArm/Camera3D" ) as Camera3D
	if cam3d != null and pdict.has( "camera_rotation" ) :
		cam3d.rotation = SaveSerialization.dict_to_vec3( pdict.get( "camera_rotation", {} ) )


func _consume_save_payload( data: Dictionary ) -> bool :
	if data.is_empty() :
		return false
	var sg : SaveGameService = _save_game_service()
	if sg == null or not sg.validate_payload( data ) :
		return false
	var want : String = MapDefinition.normalize_scene_path( str( data.get( "scene_path", "" ) ).strip_edges() )
	if not MapDefinition.is_trusted_scene_path( want ) :
		want = MapDefinition.snapshot_scene_path( self )
	var want_file : String = MapDefinition.resolve_playable_scene_path( want )
	var cur : String = MapDefinition.normalize_scene_path( String( scene_file_path ).strip_edges() )
	# Every user location map shares one scene shell (generated_location.tscn), so
	# matching scene paths is NOT sufficient — a save from Washington and one from
	# Texas both report that same scene. For generated maps also compare the saved
	# coordinates; when the site differs we must rebuild the terrain, not just
	# stamp the saved time/position onto whatever world is currently loaded.
	var same_target : bool = ( want == cur )
	if same_target and want == MapDefinition.GENERATED_SCENE :
		same_target = _save_matches_current_site( data )
	if same_target :
		return _apply_save_snapshot( data )
	var payload : Dictionary = data.duplicate( true )
	payload["scene_path"] = want
	sg.set_pending_resume_payload( payload )
	# Generated maps can't receive args across change_scene_to_file, so hand the
	# saved site to the loader via MapContext and flag it as a resume (rebuild the
	# right terrain, but keep the restored player position instead of re-centring).
	if want == MapDefinition.GENERATED_SCENE :
		_set_map_context_from_save( data )
	var err : Error = get_tree().change_scene_to_file( want_file )
	if err != OK :
		sg.clear_pending_resume_payload()
		push_warning( "Save/Load: could not change scene to %s (err %d)" % [ want, err ] )
		show_toast( "Could not load that map — the scene failed to change.", ToastUI.Level.ERROR )
		return false
	return true


## True when the save's coordinates match the live world (same generated site).
## ~1e-4° ≈ 11 m tolerance absorbs float round-trips while still distinguishing
## genuinely different cities.
func _save_matches_current_site( data: Dictionary ) -> bool :
	var md : Variant = data.get( "main", {} )
	if not ( md is Dictionary ) :
		return true
	var d : Dictionary = md
	var slat : float = float( d.get( "latitude", latitude ) )
	var slon : float = float( d.get( "longitude", longitude ) )
	return absf( slat - latitude ) < 1e-4 and absf( slon - longitude ) < 1e-4


## Seed MapContext from a save payload so the generated-map loader rebuilds the
## saved site (from_resume keeps the restored player position).
func _set_map_context_from_save( data: Dictionary ) -> void :
	var ctx := get_node_or_null( "/root/MapContext" )
	if ctx == null or not ctx.has_method( "set_pending" ) :
		return
	var md : Variant = data.get( "main", {} )
	var d : Dictionary = md if md is Dictionary else {}
	var slat : float = float( d.get( "latitude", latitude ) )
	var slon : float = float( d.get( "longitude", longitude ) )
	var half : float = float( data.get( "half_extent_m", 0.0 ) )
	var detail_half : float = float( data.get( "detail_half_extent_m", 0.0 ) )
	var osm_half : float = float( data.get( "osm_half_extent_m", 0.0 ) )
	var label : String = str( data.get( "map_display_name", "" ) )
	ctx.set_pending( slat, slon, label, half, true, detail_half, osm_half )


func _terrain_half_extent_for_save() -> float:
	var loader := get_node_or_null( "TerrainLoader" )
	if loader != null and loader.has_method( "get_terrain_extents" ):
		return float( loader.call( "get_terrain_extents" ).get( "half_extent_m", 0.0 ) )
	return 0.0


func _terrain_detail_half_extent_for_save() -> float:
	var loader := get_node_or_null( "TerrainLoader" )
	if loader != null and loader.has_method( "get_terrain_extents" ):
		return float( loader.call( "get_terrain_extents" ).get( "detail_half_extent_m", 0.0 ) )
	return 0.0


func _terrain_osm_half_extent_for_save() -> float:
	var loader := get_node_or_null( "TerrainLoader" )
	if loader != null and loader.has_method( "get_terrain_extents" ):
		return float( loader.call( "get_terrain_extents" ).get( "osm_half_extent_m", 0.0 ) )
	return 0.0


func _apply_scenario_rules() -> void :
	var gr := GameplayRulesImpl.from_node( self )
	if gr == null :
		return
	if scenario_config != null :
		gr.apply_scenario( scenario_config )
	else :
		gr.apply_fallback_from_main( self )
	gr.sync_survival_paused_from_main( self )
	gr.sync_main_from_rules( self )


func _setup_location_picker() -> void :
	if not Engine.is_editor_hint() and is_instance_valid( location_picker ) :
		if location_picker.has_signal( "location_confirmed" ) :
			if not location_picker.location_confirmed.is_connected( _on_location_picker_confirmed ) :
				location_picker.location_confirmed.connect( _on_location_picker_confirmed )
		if location_picker.has_signal( "picker_dismissed" ) :
			if not location_picker.picker_dismissed.is_connected( _on_location_picker_dismissed ) :
				location_picker.picker_dismissed.connect( _on_location_picker_dismissed )


func _location_user_has_been_set() -> bool :
	var cfg : ConfigFile = ConfigFile.new()
	if cfg.load( _LOCATION_USER_CFG ) != OK :
		return false
	return bool( cfg.get_value( "location", "has_been_set", false ) ) == true

func _location_has_any_save() -> bool :
	var sg2 : SaveGameService = _save_game_service()
	if sg2 == null :
		return false
	return sg2.has_autosave() or sg2.has_any_manual_save()

## Single entry point for changing the observer location. Every UI (TimeUI
## SpinBoxes, LocationPickerUI map/coords) routes through here so the new
## coordinates drive the clock (sun/moon/stars are pure functions of it),
## persist across playtests, and notify listeners. WeatherService re-fetches on
## its own location poll once latitude/longitude change.
func apply_location( lat : float, lon : float, label : String = "", persist : bool = true ) -> void :
	latitude = lat
	longitude = lon
	if persist :
		_save_location_prefs( lat, lon, label )
	location_changed.emit( lat, lon )
	var ws := get_node_or_null( "/root/WeatherService" )
	if ws != null and ws.has_method( "notify_location_changed" ):
		ws.call( "notify_location_changed", lat, lon )
	# Refresh the nearest-NWS-station lookup immediately instead of waiting for its
	# ~10 s location poll, so the weather tooltip never shows a previous map's
	# station (e.g. Hanscom AFB from a prior Lincoln, MA map).
	var nz := get_node_or_null( "/root/NwsZoneService" )
	if nz != null and nz.has_method( "request_zone" ):
		nz.call( "request_zone", lat, lon )

func _save_location_prefs( lat : float, lon : float, label : String ) -> void :
	var cfg2 : ConfigFile = ConfigFile.new()
	cfg2.load( _LOCATION_USER_CFG )   # preserve any other keys
	var section := _location_prefs_section()
	cfg2.set_value( section, "has_been_set", true )
	cfg2.set_value( section, "latitude", lat )
	cfg2.set_value( section, "longitude", lon )
	cfg2.set_value( section, "label", label )
	var err2 : int = cfg2.save( _LOCATION_USER_CFG )
	if err2 != OK :
		push_warning( "Location prefs: could not write %s (err %d)" % [ _LOCATION_USER_CFG, err2 ] )

## Config section that scopes the remembered location to the ACTIVE map (by scene
## path). Each map keeps its own last-used location so a site chosen in one map
## never leaks into another — e.g. a generated Lincoln, MA map bleeding its
## coordinates (and NWS station) into the Bombay Beach Mars sandbox.
func _location_prefs_section() -> String :
	var path := String( scene_file_path ).strip_edges()
	if path.is_empty() :
		return "location"
	var key := path.replace( "res://", "" ).replace( "/", "_" ).replace( ".", "_" )
	return "location_" + key

## Apply the persisted location at startup so a chosen site survives across
## playtests independent of save games. No-op when nothing has been set yet for
## THIS map (keeps the scene's baked default until the user picks a location).
func _load_location_prefs() -> void :
	# Generated location maps get their coordinates from MapContext / the save
	# payload (authoritative), so they must NOT read the shared prefs — that would
	# briefly seat them at a previous generated map's location and fire a wasteful
	# weather/NWS fetch for the wrong site before the loader corrects it.
	if MapDefinition.normalize_scene_path( String( scene_file_path ) ) == MapDefinition.GENERATED_SCENE :
		return
	var cfg : ConfigFile = ConfigFile.new()
	if cfg.load( _LOCATION_USER_CFG ) != OK :
		return
	var section := _location_prefs_section()
	if not bool( cfg.get_value( section, "has_been_set", false ) ) :
		return
	var lat : Variant = cfg.get_value( section, "latitude", null )
	var lon : Variant = cfg.get_value( section, "longitude", null )
	if lat == null or lon == null :
		return
	# persist=false: we're loading the saved value, not re-writing it.
	apply_location( float( lat ), float( lon ), str( cfg.get_value( section, "label", "" ) ), false )

func _on_location_picker_confirmed( lat2 : float, lnn2 : float, plabel2 : String ) -> void :
	apply_location( lat2, lnn2, plabel2 )
	_location_picker_open = false
	_restore_player_mouse_after_ui()
	if _save_game_service() != null :
		request_autosave()

func _on_location_picker_dismissed() -> void :
	_location_picker_open = false
	_restore_player_mouse_after_ui()

func _release_player_mouse_for_ui() -> void :
	var player := get_node_or_null( "Player" )
	if player != null and player.has_method( "_release_mouse" ) :
		player.call( "_release_mouse" )

func _restore_player_mouse_after_ui() -> void :
	if _location_picker_open :
		return
	var player := get_node_or_null( "Player" )
	if player != null and player.has_method( "_capture_mouse" ) :
		player.call( "_capture_mouse" )

func _toggle_location_picker() -> void :
	if not is_instance_valid( location_picker ) or not location_picker.has_method( "show_picker" ) or not location_picker.has_method( "hide_picker" ) :
		return
	if location_picker.visible :
		location_picker.call( "hide_picker" )
		_location_picker_open = false
		_restore_player_mouse_after_ui()
	else :
		_release_player_mouse_for_ui()
		location_picker.call( "show_picker" )
		_location_picker_open = true

func _unhandled_input( e : InputEvent ) -> void :
	if Engine.is_editor_hint() :
		return
	# Every branch below uses e.is_action_pressed(), NOT
	# Input.is_action_just_pressed(). The latter is frame-scoped rather than
	# event-scoped: it stays true for every event delivered in the same frame,
	# so pressing two shortcut keys within one frame made the second event
	# re-run the first branch and toggle that panel straight back shut.
	# exact_match (the third argument) is load-bearing too: without it Ctrl+Z
	# matches the plain-Z POV warp, so reaching for undo turned the warp on
	# and hid the whole HUD (F-049). The T / V / C docks already match exactly.
	if InputMap.has_action( "toggle_solar_ui" ) and e.is_action_pressed( "toggle_solar_ui", false, true ) :
		var solar_node := get_node_or_null( "UILayer/SolarUI" )
		if solar_node != null :
			solar_node.visible = not solar_node.visible
		get_viewport().set_input_as_handled()
		return
	if e is not InputEventKey or not ( e as InputEventKey ).pressed or ( e as InputEventKey ).echo :
		return
	# Nothing below may fire while a text field has focus or a blocking modal is
	# up: these handlers call set_input_as_handled(), so an unguarded one both
	# triggers its panel AND swallows the character being typed.
	if InputGuard.blocked( get_viewport() ) :
		return
	if InputMap.has_action( "placed_props_edit" ) and e.is_action_pressed( "placed_props_edit", false, true ) :
		_ensure_placed_props_ui()
		if _placed_props_ui != null and _placed_props_ui.has_method( "toggle_mode" ) :
			_placed_props_ui.call( "toggle_mode" )
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action( "place_light" ) and e.is_action_pressed( "place_light", false, true ) :
		# J: the Light Studio dock (scenes/ui/lights/light_dock.gd).
		PlacedLightService.toggle_studio( self )
		get_viewport().set_input_as_handled()
		return
	var key_event : InputEventKey = e as InputEventKey
	if InputMap.has_action( "toggle_pov_warp" ) and e.is_action_pressed( "toggle_pov_warp", false, true ) :
		var pov := ensure_pov_warp_overlay()
		if is_instance_valid( pov ) and pov.has_method( "toggle_warp_mode" ) :
			pov.call( "toggle_warp_mode" )
			get_viewport().set_input_as_handled()
			return
	# GPU A/B levers on the editor-safe F7 key (F5/F6/F8 are the editor's own
	# run/stop shortcuts and would kill the game): F7 = toggle veg shadows,
	# Shift+F7 = hide/show ALL trees (measures the canopy's total GPU share).
	# Left as a raw key rather than an InputMap action because the three
	# modifier variants would need three actions on one key -- exactly the
	# double-binding shape core/input_map_selftest.gd exists to reject.
	if InputGuard.key_pressed( key_event, KEY_F7 ) :
		if key_event.ctrl_pressed :
			_cycle_render_scale()
		elif key_event.shift_pressed :
			_toggle_veg_canopy()
		else :
			vegetation_shadows_enabled = not vegetation_shadows_enabled
			show_toast( I18n.f("Vegetation shadows: {vegetation_shadows_enabled}", {"vegetation_shadows_enabled": ( "ON" if vegetation_shadows_enabled else "OFF" )}),
				ToastUI.Level.INFO, 2.5 )
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action( "toggle_projection_canvas" ) and e.is_action_pressed( "toggle_projection_canvas", false, true ) :
		var pc := ensure_projection_canvas()
		if is_instance_valid( pc ) :
			pc.visible = not pc.visible
			get_viewport().set_input_as_handled()
			return
	# Shift+L, checked before the picker's L (an L action also matches Shift+L).
	if InputMap.has_action( "toggle_globe" ) and e.is_action_pressed( "toggle_globe", false, true ) :
		toggle_globe_mode()
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action( "toggle_location_picker" ) and e.is_action_pressed( "toggle_location_picker", false, true ) :
		_toggle_location_picker()
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action( "toggle_site_report" ) and e.is_action_pressed( "toggle_site_report", false, true ) :
		var tl := get_node_or_null( "UILayer/TimelineUI" )
		if tl != null and tl.has_method( "_on_site_report_pressed" ) :
			tl.call( "_on_site_report_pressed" )
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action( "toggle_packing_lab" ) and e.is_action_pressed( "toggle_packing_lab", false, true ) :
		# Direct entry (Q) — the Lab used to hide three levels deep behind the
		# Site Report's packing card.
		load( "res://scenes/ui/packing_lab_modal.gd" ).call( "open_site_cargo", get_tree() )
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action( "toggle_linkage_lab" ) and e.is_action_pressed( "toggle_linkage_lab", false, true ) :
		open_linkage_lab()
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action( "toggle_scad_store" ) and e.is_action_pressed( "toggle_scad_store", false, true ) :
		open_scad_store()
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action( "toggle_pallet_rack" ) and e.is_action_pressed( "toggle_pallet_rack", false, true ) :
		var prl := get_node_or_null( "TerrainLoader" )
		if prl != null and prl.has_method( "open_pallet_rack_builder" ) :
			prl.call( "open_pallet_rack_builder" )
		get_viewport().set_input_as_handled()
		return
	if InputMap.has_action( "system_graph_toggle" ) and e.is_action_pressed( "system_graph_toggle", false, true ) :
		var sgv_mm := ServiceLocator.graph()
		if sgv_mm != null and sgv_mm.has_method( "is_undocked_window" ) and bool( sgv_mm.call( "is_undocked_window" ) ) :
			sgv_mm.call( "focus_undocked_window" )
			show_toast( "Focused Systems Graph window (click ↙ Dock on that monitor to bring it back here)", ToastUI.Level.INFO, 2.5 )
			get_viewport().set_input_as_handled()
			return
	if InputMap.has_action( "toggle_window_wall" ) and e.is_action_pressed( "toggle_window_wall", false, true ) :
		# F11: the Window Wall (multi-monitor viewport). While it is open the
		# modal blocks this branch and the view's own handler closes on F11.
		toggle_window_wall_view()
		get_viewport().set_input_as_handled()

func _setup_save_load_ui() -> void :
	if not is_instance_valid( save_load_ui ) :
		return
	if save_load_ui.has_signal( "continue_requested" ) :
		save_load_ui.continue_requested.connect( _on_save_load_continue )
	if save_load_ui.has_signal( "load_slot_requested" ) :
		save_load_ui.load_slot_requested.connect( _on_save_load_slot )
	if save_load_ui.has_signal( "save_slot_requested" ) :
		save_load_ui.save_slot_requested.connect( _on_save_slot )
	if save_load_ui.has_signal( "delete_slot_requested" ) :
		save_load_ui.delete_slot_requested.connect( _on_delete_slot )

func _on_save_load_continue() -> void :
	var sg : SaveGameService = _save_game_service()
	if sg == null :
		return
	var data : Dictionary = sg.load_continue_payload()
	if not _consume_save_payload( data ) :
		if is_instance_valid( save_load_ui ) and save_load_ui.has_method( "show_load_message" ) :
			save_load_ui.show_load_message( "No valid save to continue.", false )
		return

func _on_save_load_slot( slot_index: int ) -> void :
	var sg : SaveGameService = _save_game_service()
	if sg == null :
		return
	var data : Dictionary = sg.load_manual_slot( slot_index )
	if not _consume_save_payload( data ) :
		if is_instance_valid( save_load_ui ) and save_load_ui.has_method( "show_load_message" ) :
			save_load_ui.show_load_message( "Could not load that slot.", false )
		return

func _on_save_slot( slot_index: int ) -> void :
	var sg : SaveGameService = _save_game_service()
	if sg == null :
		return
	var snap : Dictionary = build_save_snapshot()
	if not sg.save_manual_slot( slot_index, snap ) :
		push_warning( "Save/Load: could not write slot %d." % slot_index )
		show_toast( I18n.f("Save failed — could not write slot {slot_index}.", {"slot_index": "%d" % (( slot_index + 1 ))}), ToastUI.Level.ERROR )

func _on_delete_slot( slot_index: int ) -> void :
	var sg : SaveGameService = _save_game_service()
	if sg == null :
		return
	sg.delete_manual_slot( slot_index )

## Called periodically by SaveSystem autoload.
func request_autosave() -> void :
	if Engine.is_editor_hint() or SimkitMode.active() :
		return
	# Inside a world the autosave IS the world save (snapshot + flush; asset
	# vendoring is left to explicit saves and exit — it parses the graph).
	if WorldPaths.has_active_world() :
		if not WorldSession.save_now( self, false, true ) :
			show_toast( "Autosave failed — check disk space.", ToastUI.Level.WARN )
		return
	var sg : SaveGameService = _save_game_service()
	if sg == null :
		return
	if not sg.save_autosave( build_save_snapshot() ) :
		push_warning( "Save/Load: autosave failed to write." )
		show_toast( "Autosave failed — check disk space.", ToastUI.Level.WARN )


## Closing the window saves the running world (always-live worlds: the
## snapshot is the only part not already on disk). Notifications are
## delivered before the quit completes.
func _notification( what: int ) -> void :
	if what == NOTIFICATION_WM_CLOSE_REQUEST and not Engine.is_editor_hint() :
		if WorldPaths.has_active_world() :
			WorldSession.save_now( self, true, false )


## `with_graph` false leaves the graph out (a WORLD save: the world's graph
## file is the truth, and WorldStore.record_save drops the key anyway).
func build_save_snapshot( with_graph : bool = true ) -> Dictionary :
	var main_state : Dictionary = {
		"year": year,
		"month": month,
		"day": day,
		"day_time": day_time,
		"time_scale": time_scale,
		"gameplay_mechanics_paused": gameplay_mechanics_paused,
		"latitude": latitude,
		"longitude": longitude,
		"auto_dst": auto_dst,
		"manual_dst": manual_dst,
	}
	var player_state : Dictionary = {}
	var health_state : Dictionary = {}
	if is_instance_valid( player ) :
		player_state = {
			"position": SaveSerialization.vec3_to_dict( player.global_position ),
			"rotation": SaveSerialization.vec3_to_dict( player.rotation ),
			"velocity": SaveSerialization.vec3_to_dict( player.velocity ),
			"extinguisher_count": player.extinguisher_count,
		}
		var cam_arm : Node3D = player.get_node_or_null( "CameraArm" )
		if cam_arm != null :
			player_state["camera_arm_rotation"] = SaveSerialization.vec3_to_dict( cam_arm.rotation )
		var cam3d : Camera3D = player.get_node_or_null( "CameraArm/Camera3D" ) as Camera3D
		var in_fpv : bool = player.is_fpv_drone_mode and is_instance_valid( player.current_vehicle ) and player.current_vehicle.has_method( "collect_save_state" )
		if in_fpv :
			player_state["is_fpv_drone_mode"] = true
			player_state["fpv_drone_path"] = str( get_path_to( player.current_vehicle ) )
			player_state["fpv_drone_state"] = player.current_vehicle.collect_save_state()
		else :
			player_state["is_fpv_drone_mode"] = false
			if cam3d != null :
				player_state["camera_rotation"] = SaveSerialization.vec3_to_dict( cam3d.rotation )
		var ph : Node = player.get_node_or_null( "PlayerHealth" )
		if ph != null and "current_health" in ph :
			health_state = {
				"current_health": ph.current_health,
				"current_hydration": ph.current_hydration,
			}
	var solar_state : Dictionary = {}
	var solar : Node = get_node_or_null( "UILayer/SolarUI" )
	if solar != null and solar.has_method( "collect_save_state" ) :
		solar_state = solar.collect_save_state()
	var mars_credits_state : Dictionary = {}
	var mcc : Node = get_node_or_null( "UILayer/MarsCollegeCreditsUI" )
	if mcc != null and mcc.has_method( "collect_save_state" ) :
		mars_credits_state = mcc.collect_save_state()
	var system_graph_state : Dictionary = {}
	var sg_view : Node = ServiceLocator.graph()
	if with_graph and sg_view != null and sg_view.has_method( "collect_save_state" ) :
		system_graph_state = sg_view.collect_save_state()
	var soi_state : Dictionary = {}
	var soi_svc := get_node_or_null( "/root/SoiService" )
	if soi_svc != null and soi_svc.has_method( "collect_save_state" ) :
		soi_state = soi_svc.collect_save_state()
	var rules_save : Dictionary = {}
	var gr_save := GameplayRulesImpl.from_node( self )
	if gr_save != null :
		rules_save = gr_save.to_save_dict()
	return {
		"save_version": SaveSerialization.SAVE_VERSION,
		"created_at_unix": Time.get_unix_time_from_system(),
		"playtime_seconds": _session_playtime_seconds,
		"scene_path": MapDefinition.snapshot_scene_path( self ),
		"half_extent_m": _terrain_half_extent_for_save(),
		"detail_half_extent_m": _terrain_detail_half_extent_for_save(),
		"osm_half_extent_m": _terrain_osm_half_extent_for_save(),
		"main": main_state,
		"player": player_state,
		"health": health_state,
		"solar": solar_state,
		"mars_credits": mars_credits_state,
		"system_graph": system_graph_state,
		"soi": soi_state,
		"gameplay_rules": rules_save,
	}


func _apply_save_snapshot( data: Dictionary ) -> bool :
	var sg : SaveGameService = _save_game_service()
	if sg == null or data.is_empty() :
		return false
	if not sg.validate_payload( data ) :
		push_warning( "Save/Load: invalid or incompatible save data." )
		show_toast( "Save data invalid or incompatible — could not load.", ToastUI.Level.ERROR )
		return false
	var main_d: Variant = data.get( "main", {} )
	if main_d is Dictionary :
		var md: Dictionary = main_d
		year = int( md.get( "year", year ) )
		month = int( md.get( "month", month ) )
		day = int( md.get( "day", day ) )
		day_time = float( md.get( "day_time", day_time ) )
		time_scale = float( md.get( "time_scale", time_scale ) )
		gameplay_mechanics_paused = bool( md.get( "gameplay_mechanics_paused", gameplay_mechanics_paused ) )
		# Route through apply_location so a loaded save also persists the location
		# and syncs every UI (TimeUI SpinBoxes, etc.) — keeps all paths unified.
		apply_location( float( md.get( "latitude", latitude ) ), float( md.get( "longitude", longitude ) ) )
		auto_dst = bool( md.get( "auto_dst", auto_dst ) )
		manual_dst = bool( md.get( "manual_dst", manual_dst ) )
	var gr_node := GameplayRulesImpl.from_node( self )
	if gr_node != null :
		gr_node.sync_survival_paused_from_main( self )
	var gr_d: Variant = data.get( "gameplay_rules", {} )
	if gr_d is Dictionary :
		var grdict: Dictionary = gr_d
		if not grdict.is_empty() and gr_node != null :
			gr_node.apply_save_state( grdict )
	if gr_node != null :
		gr_node.sync_main_from_rules( self )
	var solar_d: Variant = data.get( "solar", {} )
	var solar : Node = get_node_or_null( "UILayer/SolarUI" )
	if solar != null and solar_d is Dictionary and solar.has_method( "apply_save_state" ) :
		solar.apply_save_state( solar_d )
	var mcc_d: Variant = data.get( "mars_credits", {} )
	var mcc : Node = get_node_or_null( "UILayer/MarsCollegeCreditsUI" )
	if mcc != null and mcc_d is Dictionary and mcc.has_method( "apply_save_state" ) :
		mcc.apply_save_state( mcc_d )
	var sg_d: Variant = data.get( "system_graph", {} )
	var sg_view : Node = ServiceLocator.graph()
	# A WORLD snapshot carries no graph — the world's own graph file (always
	# newer) is loaded by the graph view as on any map boot. Applying an empty
	# dict here would latch "a game save owns the graph" and skip that load.
	if sg_view != null and sg_d is Dictionary and not ( sg_d as Dictionary ).is_empty() \
			and sg_view.has_method( "apply_save_state" ) :
		sg_view.apply_save_state( sg_d, {"from_game_save": true} )
	var soi_d: Variant = data.get( "soi", {} )
	var soi_svc := get_node_or_null( "/root/SoiService" )
	if soi_svc != null and soi_d is Dictionary and soi_svc.has_method( "apply_save_state" ) :
		soi_svc.apply_save_state( soi_d )
	if is_instance_valid( player ) :
		if player.is_riding and player.has_method( "_dismount_vehicle" ) :
			player._dismount_vehicle()
		var pd: Variant = data.get( "player", {} )
		if pd is Dictionary :
			var pdict: Dictionary = pd
			var restore_fpv: bool = bool( pdict.get( "is_fpv_drone_mode", false ) )
			var fpv_st: Variant = pdict.get( "fpv_drone_state", {} )
			if restore_fpv and not ( fpv_st is Dictionary ) :
				restore_fpv = false
			if restore_fpv and fpv_st is Dictionary :
				var fpd: Dictionary = fpv_st
				if fpd.is_empty() :
					restore_fpv = false
			player.global_position = SaveSerialization.dict_to_vec3( pdict.get( "position", {} ) )
			player.rotation = SaveSerialization.dict_to_vec3( pdict.get( "rotation", {} ) )
			player.velocity = SaveSerialization.dict_to_vec3( pdict.get( "velocity", {} ) )
			player.extinguisher_count = int( pdict.get( "extinguisher_count", player.extinguisher_count ) )
			var cam_arm : Node3D = player.get_node_or_null( "CameraArm" )
			if cam_arm != null and pdict.has( "camera_arm_rotation" ) :
				cam_arm.rotation = SaveSerialization.dict_to_vec3( pdict.get( "camera_arm_rotation", {} ) )
			var cam3d_restore : Camera3D = player.get_node_or_null( "CameraArm/Camera3D" ) as Camera3D
			if not restore_fpv and cam3d_restore != null and pdict.has( "camera_rotation" ) :
				cam3d_restore.rotation = SaveSerialization.dict_to_vec3( pdict.get( "camera_rotation", {} ) )
			player_spawn_position = player.global_position
			player_spawn_rotation = player.rotation
			if restore_fpv :
				var fpv_path: String = str( pdict.get( "fpv_drone_path", "" ) )
				var drone: Node = get_node_or_null( NodePath( fpv_path ) ) if fpv_path != "" else null
				# A generated map makes its survey drone on first use, so a world
				# saved mid-flight has none yet at resume: make it the way Tab
				# does, then put the flight back.
				if drone == null and fpv_path.get_file() == "FPVDrone" :
					var tl : Node = find_child( "TerrainLoader", true, false )
					if tl != null and tl.has_method( "ensure_explore_drone" ) :
						drone = tl.call( "ensure_explore_drone" )
				if drone != null and drone.has_method( "restore_from_save" ) and fpv_st is Dictionary :
					if drone.restore_from_save( player, fpv_st ) and player.has_method( "apply_fpv_drone_restore_after_load" ) :
						player.apply_fpv_drone_restore_after_load( drone )
					else :
						push_warning( "Save/Load: FPV drone restore failed for path %s" % fpv_path )
				else :
					push_warning( "Save/Load: could not find FPV drone at path %s" % fpv_path )
			if player.has_method( "_capture_mouse" ) :
				player._capture_mouse()
		var hd: Variant = data.get( "health", {} )
		var ph : Node = player.get_node_or_null( "PlayerHealth" )
		if ph != null and hd is Dictionary :
			var hdict: Dictionary = hd
			if "current_health" in ph :
				ph.current_health = float( hdict.get( "current_health", ph.current_health ) )
			if "current_hydration" in ph :
				ph.current_hydration = float( hdict.get( "current_hydration", ph.current_hydration ) )
	var pt: Variant = data.get( "playtime_seconds", null )
	if pt != null :
		_session_playtime_seconds = float( pt )
	_update()
	if solar != null and solar.has_method( "refresh_after_save_load" ) :
		solar.refresh_after_save_load()
	var tu : Node = get_node_or_null( "UILayer/TimeUI" )
	if tu != null and tu.has_method( "refresh_controls_from_main" ) :
		tu.refresh_controls_from_main()
	if is_instance_valid( SimSettingsController ) :
		SimSettingsController.reset_scene_binding()
		SimSettingsController.refresh_from_main()
	var tl : Node = get_node_or_null( "UILayer/TimelineUI" )
	if tl != null and tl.has_method( "refresh_from_main" ) :
		tl.refresh_from_main()
	if is_instance_valid( save_load_ui ) and save_load_ui.has_method( "refresh_slot_list" ) :
		save_load_ui.refresh_slot_list()
	if is_instance_valid( save_load_ui ) and save_load_ui.has_method( "hide_panel" ) :
		save_load_ui.hide_panel()
	return true

func _setup_shadows() -> void :
	# Enable shadow casting on ALL mesh instances in the scene
	_enable_shadows_recursive( self )
	# Apply quality profile to directional lights
	_apply_shadow_quality()
	# Apply the global graphics preset (shadow atlas size, soft-shadow filter, TAA)
	_apply_graphics_quality()

func get_shadow_quality_name() -> String :
	match shadow_quality :
		0 :
			return "Low"
		1 :
			return "Medium"
		2 :
			return "High"
		3 :
			return "Ultra"
		_ :
			return "High"

func set_shadow_quality_level( level: int ) -> void :
	shadow_quality = clampi( level, 0, 3 )
	_apply_shadow_quality()

func get_shadow_quality_level() -> int :
	return shadow_quality

func set_shadow_opacity( level: float ) -> void :
	shadow_opacity = level

func get_shadow_opacity() -> float :
	return shadow_opacity

func get_graphics_quality_name() -> String :
	return RenderProfile.quality_name( graphics_quality )

func set_graphics_quality_level( level: int ) -> void :
	graphics_quality = clampi( level, 0, 3 )
	_apply_graphics_quality()

func get_graphics_quality_level() -> int :
	return graphics_quality

func set_ambient_energy_mult( value: float ) -> void :
	ambient_energy_mult = value

func get_ambient_energy_mult() -> float :
	return ambient_energy_mult

func set_ambient_sky_contribution( value: float ) -> void :
	ambient_sky_contribution = value

func get_ambient_sky_contribution() -> float :
	return ambient_sky_contribution

func set_glow_intensity_mult( value: float ) -> void :
	glow_intensity_mult = value

func get_glow_intensity_mult() -> float :
	return glow_intensity_mult

func set_glow_user_enabled( on: bool ) -> void :
	glow_user_enabled = on

func get_glow_user_enabled() -> bool :
	return glow_user_enabled

func set_ssao_enabled( on: bool ) -> void :
	ssao_user_enabled = on

func get_ssao_enabled() -> bool :
	return ssao_user_enabled

func set_ssil_enabled( on: bool ) -> void :
	ssil_user_enabled = on

func get_ssil_enabled() -> bool :
	return ssil_user_enabled

func set_sdfgi_enabled( on: bool ) -> void :
	sdfgi_user_enabled = on

func get_sdfgi_enabled() -> bool :
	return sdfgi_user_enabled

func set_sdfgi_energy_mult( value: float ) -> void :
	sdfgi_energy_mult = value

func get_sdfgi_energy_mult() -> float :
	return sdfgi_energy_mult

func set_sdfgi_terrain_enabled( on: bool ) -> void :
	sdfgi_terrain_enabled = on

func get_sdfgi_terrain_enabled() -> bool :
	return sdfgi_terrain_enabled

func set_volumetric_fog_enabled( on: bool ) -> void :
	volumetric_fog_user_enabled = on

func get_volumetric_fog_enabled() -> bool :
	return volumetric_fog_user_enabled

func set_tonemap_mode( mode: int ) -> void :
	tonemap_mode = mode

func get_tonemap_mode() -> int :
	return tonemap_mode

func set_tonemap_exposure( value: float ) -> void :
	tonemap_exposure = value

func get_tonemap_exposure() -> float :
	return tonemap_exposure

func set_tonemap_white( value: float ) -> void :
	tonemap_white = value

func get_tonemap_white() -> float :
	return tonemap_white

func set_sun_size( value: float ) -> void :
	sun_size = value

func get_sun_size() -> float :
	return sun_size

func set_moon_size( value: float ) -> void :
	moon_size = value

func get_moon_size() -> float :
	return moon_size

func set_moon_glow( value: float ) -> void :
	moon_glow = value

func get_moon_glow() -> float :
	return moon_glow

func set_sun_glow( value: float ) -> void :
	sun_glow = value

func get_sun_glow() -> float :
	return sun_glow

func set_sun_glow_size( value: float ) -> void :
	sun_glow_size = value

func get_sun_glow_size() -> float :
	return sun_glow_size

func set_sun_aureole( value: float ) -> void :
	sun_aureole = value

func get_sun_aureole() -> float :
	return sun_aureole

func set_twilight_drama( value: float ) -> void :
	twilight_drama = value

func get_twilight_drama() -> float :
	return twilight_drama

func set_twilight_length( value: float ) -> void :
	twilight_length = value

func get_twilight_length() -> float :
	return twilight_length

func set_sun_warmth( value: float ) -> void :
	sun_warmth = value

func get_sun_warmth() -> float :
	return sun_warmth

func set_airglow_strength( value: float ) -> void :
	airglow_strength = value

func get_airglow_strength() -> float :
	return airglow_strength

func set_airglow_color( value: Color ) -> void :
	airglow_color = value

func get_airglow_color() -> Color :
	return airglow_color

func set_light_pollution( value: float ) -> void :
	light_pollution = value

func get_light_pollution() -> float :
	return light_pollution

func set_light_pollution_color( value: Color ) -> void :
	light_pollution_color = value

func get_light_pollution_color() -> Color :
	return light_pollution_color

func set_moon_sky_glow( value: float ) -> void :
	moon_sky_glow = value

func get_moon_sky_glow() -> float :
	return moon_sky_glow

# --- Horizon + haze (Settings → Environment). Generic set_/get_ pairs so
# SimSettingsController.apply_sky_setting and its [rendering_adv] loops carry them.
func set_horizon_height_deg( value: float ) -> void :
	horizon_height_deg = value

func get_horizon_height_deg() -> float :
	return horizon_height_deg

func set_horizon_softness_deg( value: float ) -> void :
	horizon_softness_deg = value

func get_horizon_softness_deg() -> float :
	return horizon_softness_deg

func set_horizon_haze( value: float ) -> void :
	horizon_haze = value

func get_horizon_haze() -> float :
	return horizon_haze

func set_horizon_haze_height_deg( value: float ) -> void :
	horizon_haze_height_deg = value

func get_horizon_haze_height_deg() -> float :
	return horizon_haze_height_deg

## Variant: the settings file loader hands every [rendering_adv] key over as a float.
func set_horizon_match_haze( value ) -> void :
	horizon_match_haze = bool( value )

func get_horizon_match_haze() -> bool :
	return horizon_match_haze

func set_horizon_user_color( value: Color ) -> void :
	horizon_user_color = value

func get_horizon_user_color() -> Color :
	return horizon_user_color

func set_haze_density_mult( value: float ) -> void :
	haze_density_mult = value

func get_haze_density_mult() -> float :
	return haze_density_mult

func set_haze_aerial_mult( value: float ) -> void :
	haze_aerial_mult = value

func get_haze_aerial_mult() -> float :
	return haze_aerial_mult

func set_haze_sun_glow_mult( value: float ) -> void :
	haze_sun_glow_mult = value

func get_haze_sun_glow_mult() -> float :
	return haze_sun_glow_mult

func set_day_haze_color( value: Color ) -> void :
	day_haze_color = value

func get_day_haze_color() -> Color :
	return day_haze_color

func set_exposure_follows_light( value: float ) -> void :
	exposure_follows_light = value

func get_exposure_follows_light() -> float :
	return exposure_follows_light

## The exposure multiplier in force now (1 = none), for checks.
func exposure_adapt_now() -> float :
	return _exposure_adapt

func set_horizon_weather( value: float ) -> void :
	horizon_weather = value

func get_horizon_weather() -> float :
	return horizon_weather

## What the horizon model last said: {haze_color, air, density_mult, band_mult,
## band_height_mult, shade, grey, humid} ({} before the first update).
func horizon_weather_state() -> Dictionary :
	return _horizon_wx.duplicate()

func set_twilight_cool_bias( value: float ) -> void :
	twilight_cool_bias = clampf( value, 0.0, 1.0 ) if is_finite( value ) else 0.65

func get_twilight_cool_bias() -> float :
	return twilight_cool_bias

## 0..1 in the UI; pre_sunset_reduction_strength's real range is 0..0.00025
## (fog density per metre taken off in the hours before sunset).
func set_late_day_clearing( value: float ) -> void :
	var v := clampf( value, 0.0, 1.0 ) if is_finite( value ) else 0.4
	pre_sunset_reduction_strength = v * 0.00025

func get_late_day_clearing() -> float :
	return pre_sunset_reduction_strength / 0.00025

func horizon_haze_defaults() -> Dictionary :
	return HORIZON_HAZE_DEFAULTS.duplicate()

## Pushes Main.cloud_detail to the sky material's cloud_detail uniform (change-gated
## through _sky_set). No-op while the sky material does not exist yet.
func _apply_cloud_detail() -> void :
	if Engine.is_editor_hint() :
		return
	var mat := _sky_material()
	if mat == null :
		return
	_sky_set( mat, "cloud_detail", clampi( cloud_detail, 0, 3 ) )


## Pushes Main.water_quality to every water shader (a global; nothing can read one
## back at runtime, so checks read Main.water_quality).
func _apply_water_quality() -> void :
	if Engine.is_editor_hint() :
		return
	RenderingServer.global_shader_parameter_set( "water_quality", clampi( water_quality, 0, 3 ) )
	# Simple is its own compiled shader (no screen read): swap every water material.
	WaterLook.set_tier( clampi( water_quality, 0, 3 ) )


## What the water shaders take from the world (WaterLook): the sky they reflect
## where the real one is not on screen, the rain for the rings, and the wind that
## carries the ripples. The wind drift moves every frame on the water clock (still
## while paused); the sky and the rain are read four times a second.
var _water_look_ms : int = -1000
var _water_look_sky : Dictionary = {}
var _water_look_rain : float = 0.0

func _push_water_look() -> void :
	var now_ms := Time.get_ticks_msec()
	if now_ms - _water_look_ms >= 250 or _water_look_sky.is_empty() :
		_water_look_ms = now_ms
		var haze := Color( 0.6, 0.68, 0.76 )
		if is_instance_valid( environment ) and environment.environment != null :
			var env : Environment = environment.environment
			haze = env.fog_light_color * env.fog_light_energy
		var cover := 0.0
		var m := _sky_material()
		if m != null and not clear_sky_override :
			var cut : Variant = m.get_shader_parameter( "clouds_cutoff" )
			if cut is float :
				cover = 1.0 - clampf( float( cut ), 0.0, 1.0 )
		_water_look_sky = WaterLook.sky_colors( get_sky_zenith_color(), haze, _fog_sky_light, cover )
		var rain := 0.0
		var ws := _autoload( "WeatherService" )
		if ws != null and ws.has_method( "rain_rate_mmh" ) and not clear_sky_override :
			rain = float( ws.call( "rain_rate_mmh", month, day, day_time ) )
		_water_look_rain = WaterLook.rain01( rain )
	var dt := get_process_delta_time() * SimFxRate.rate( self, SimFxRate.SYS_WATER )
	WaterLook.push_globals( _water_look_sky, _water_look_rain, WaterLook.step_wind( _frame_wind_xz( 1.5 ), dt ) )


## The daytime sky gradient lives on the scene's sky material (no script var):
## zenith = day_top_color, horizon = day_bottom_color.
func _sky_material() -> ShaderMaterial :
	if not is_instance_valid( environment ) or environment.environment == null :
		return null
	var sk := environment.environment.sky
	if sk == null :
		return null
	return sk.sky_material as ShaderMaterial

func _sky_color_param( param: String, fallback: Color ) -> Color :
	var m := _sky_material()
	if m == null :
		return fallback
	var v = m.get_shader_parameter( param )
	if v is Color :
		return v
	if v is Vector3 :
		return Color( v.x, v.y, v.z )
	return fallback

func set_sky_zenith_color( value: Color ) -> void :
	var m := _sky_material()
	if m != null :
		m.set_shader_parameter( "day_top_color", value )

func get_sky_zenith_color() -> Color :
	return _sky_color_param( "day_top_color", HORIZON_HAZE_DEFAULTS[ "sky_zenith_color" ] )

func set_sky_horizon_color( value: Color ) -> void :
	var m := _sky_material()
	if m != null :
		m.set_shader_parameter( "day_bottom_color", value )

func get_sky_horizon_color() -> Color :
	return _sky_color_param( "day_bottom_color", HORIZON_HAZE_DEFAULTS[ "sky_horizon_color" ] )

func set_cirrus_amount( value: float ) -> void :
	cirrus_amount = value

func get_cirrus_amount() -> float :
	return cirrus_amount

func set_cirrus_user_scale( value: float ) -> void :
	cirrus_user_scale = value

func get_cirrus_user_scale() -> float :
	return cirrus_user_scale

# The layered sky's wave clouds: ( how strong, how close the crests stand ).
func cloud_wave_tune() -> Vector2 :
	return Vector2( cirrus_wave_intensity_scale, cirrus_wave_frequency_scale )

func set_cirrus_wave_frequency_scale( value: float ) -> void :
	cirrus_wave_frequency_scale = value

func get_cirrus_wave_frequency_scale() -> float :
	return cirrus_wave_frequency_scale

func set_cirrus_wave_intensity_scale( value: float ) -> void :
	cirrus_wave_intensity_scale = value

func get_cirrus_wave_intensity_scale() -> float :
	return cirrus_wave_intensity_scale

func set_cloud_shadows_enabled( on: bool ) -> void :
	cloud_shadows_enabled = on

func get_cloud_shadows_enabled() -> bool :
	return cloud_shadows_enabled

func set_sun_ray_strength( value: float ) -> void :
	sun_ray_strength = clampf( value, 0.0, 2.0 ) if is_finite( value ) else 1.0

func get_sun_ray_strength() -> float :
	return sun_ray_strength

func set_lightning_amount( value: float ) -> void :
	lightning_amount = clampf( value, 0.0, 1.0 ) if is_finite( value ) else 1.0

func get_lightning_amount() -> float :
	return lightning_amount

func set_cloud_shadow_strength( value: float ) -> void :
	cloud_shadow_strength = value

func get_cloud_shadow_strength() -> float :
	return cloud_shadow_strength

func set_building_shadows_enabled( on: bool ) -> void :
	building_shadows_enabled = on

func get_building_shadows_enabled() -> bool :
	return building_shadows_enabled

func set_god_rays_enabled( on: bool ) -> void :
	god_rays_enabled = on

func get_god_rays_enabled() -> bool :
	return god_rays_enabled

func set_plant_growth_enabled( on: bool ) -> void :
	plant_growth_enabled = on

func get_plant_growth_enabled() -> bool :
	return plant_growth_enabled

func set_show_sun_path( value: bool ) -> void :
	show_sun_path = value

func get_show_sun_path() -> bool :
	return show_sun_path

func set_show_moon_path( value: bool ) -> void :
	show_moon_path = value

func get_show_moon_path() -> bool :
	return show_moon_path

func set_show_planet_paths( value: bool ) -> void :
	show_planet_paths = value

func get_show_planet_paths() -> bool :
	return show_planet_paths

func set_analemma_star_reveal( value: float ) -> void :
	analemma_star_reveal = clampf( value, 0.0, 1.0 )
	if analemma_mode :
		_update()

func get_analemma_star_reveal() -> float :
	return analemma_star_reveal

func set_planet_path_frame( value: int ) -> void :
	planet_path_frame = value

func get_planet_path_frame() -> int :
	return planet_path_frame

func set_analemma_type( value: int ) -> void :
	analemma_type = value

func get_analemma_type() -> int :
	return analemma_type

func set_analemma_diurnal_offset_min_per_day( minutes: float ) -> void :
	analemma_diurnal_offset_min_per_day = clampf( minutes, 0.0, 180.0 )
	if analemma_mode and not _analemma_using_trail :
		_build_analemma_preview_mesh()
		_build_moon_preview_mesh()
		_build_planet_preview_meshes()

func get_analemma_diurnal_offset_min_per_day() -> float :
	return analemma_diurnal_offset_min_per_day

func set_analemma_noon_offset_minutes( minutes: float ) -> void :
	analemma_noon_offset_minutes = clampf( minutes, -720.0, 720.0 )
	if analemma_mode and not _analemma_using_trail :
		_build_analemma_preview_mesh()
		_build_planet_preview_meshes()

func get_analemma_noon_offset_minutes() -> float :
	return analemma_noon_offset_minutes

## Mean solar hour (0..24) sampled on analemma day `day_index` (0 = first step).
func analemma_mean_solar_hours_for_day( day_index: int ) -> float :
	var base_h : float = 12.0 + ( analemma_noon_offset_minutes / 60.0 )
	if is_zero_approx( analemma_diurnal_offset_min_per_day ) :
		return base_h
	var offset_h : float = float( day_index ) * analemma_diurnal_offset_min_per_day / 60.0
	return fmod( base_h + offset_h, 24.0 )

# ---- Camera field of view (player + FPV drone share one Camera3D) ----

func _player_camera() -> Camera3D :
	if not is_instance_valid( player ) :
		return null
	return player.get_node_or_null( "CameraArm/Camera3D" ) as Camera3D

## Push the correct FOV onto the shared camera based on the current mode. The
## drone borrows the player's Camera3D, so it gets drone_fov while mounted and
## reverts to player_fov once the player is back on foot.
func _apply_camera_fov() -> void :
	var cam := _player_camera()
	if cam == null :
		return
	var drone_active : bool = false
	if is_instance_valid( player ) and player.get( "is_fpv_drone_mode" ) != null :
		drone_active = bool( player.get( "is_fpv_drone_mode" ) )
	var target : float = drone_fov if drone_active else player_fov
	if target > 0.0 and is_finite( target ) :
		cam.fov = clampf( target, 1.0, 179.0 )

func set_player_fov( value: float ) -> void :
	player_fov = value

func get_player_fov() -> float :
	if player_fov > 0.0 :
		return player_fov
	var cam := _player_camera()
	return cam.fov if cam != null else 50.0

func set_drone_fov( value: float ) -> void :
	drone_fov = value

func get_drone_fov() -> float :
	if drone_fov > 0.0 :
		return drone_fov
	return get_player_fov()

## Re-apply FOV when the player mounts/dismounts a vehicle (deferred so the
## mode flag has settled). Ignores the emitted vehicle argument.
func _on_vehicle_camera_change( _vehicle: Node3D = null ) -> void :
	call_deferred( "_apply_camera_fov" )

func set_fog_amount( value: float ) -> void :
	fog_amount = value

func get_fog_amount() -> float :
	return fog_amount

func get_star_system() -> StarSystem :
	return star_system

func get_planet_system() -> Node3D :
	return planet_system

func _force_planet_update() -> void :
	if is_instance_valid( planet_system ) and planet_system.has_method( "force_update" ) :
		planet_system.call( "force_update" )

func _apply_advanced_rendering_toggles() -> void :
	if not is_instance_valid( environment ) or environment.environment == null :
		return
	var env : Environment = environment.environment
	env.ssao_enabled = ssao_user_enabled
	env.ssil_enabled = ssil_user_enabled
	_update_sdfgi_state( 0.0, not is_finite( _sdfgi_prev_agl_m ) )
	# God rays ride on the volumetric fog pass, so enable it when either the plain
	# volumetric-fog toggle OR the god-rays toggle is on.
	# Skip shafts while the graph Elevation CT SubViewport owns the shared world —
	# volumetric fog was painting a yellow sunstreak through the slice (and the
	# old per-frame suppress fight contributed to AMD TDRs on G).
	var soi_ct := _graph_soi_section_preview_active()
	var want_god_rays := god_rays_enabled and not soi_ct
	# A wind-driven dust wall lights from WITHIN — sunlight scattered inside the
	# dust volume — which only volumetric fog can express. It is forced on here
	# rather than at the environment choke point because THIS function owns
	# volumetric fog and is also reachable straight from the settings panel;
	# writing it in both places meant toggling god-rays erased the dust wall.
	var haz_vol : bool = bool( _hazard_vol.get( "vol_force", false ) ) and not soi_ct
	# Microclimate ground fog lives in a FogVolume, which only draws inside the
	# volumetric pass — forced on for the same reason as the dust wall.
	var ground_fog_on : bool = float( _mc_state.get( "fog_sigma", 0.0 ) ) > 1e-5 and not soi_ct
	env.volumetric_fog_enabled = volumetric_fog_user_enabled or want_god_rays or haz_vol or ground_fog_on
	# The player's own fog, from the "Fog amount" slider. Every branch below
	# COMPOSES its density from this explicitly — never by reading
	# env.volumetric_fog_density back. Reading it back is what made the slider
	# inert: the plain-toggle branch never wrote density at all, so the scene
	# file's 0.2546 /m (≈15 m visibility) rendered at every slider position, and
	# the other branches max()'d against whatever an earlier toggle had left.
	var user_density : float = 0.0
	if volumetric_fog_user_enabled :
		user_density = FogOptics.volumetric_density_for_amount( fog_amount )
	# Fog fades its ambient lift at night or the froxel frustum glows as a box.
	var night_fade : float = lerpf( 0.8, 0.0, _vegetation_night_factor )
	# How much of the fog the moon lights. All of it, except the god rays' own thin haze (below).
	var moon_fog : float = 1.0
	if haz_vol :
		env.volumetric_fog_density = maxf( float( _hazard_vol[ "vol_density" ] ), user_density )
		env.volumetric_fog_length = float( _hazard_vol[ "vol_length" ] )
		env.volumetric_fog_anisotropy = -0.37   # the scene value the dust wall was tuned against
		# A shallow dust layer must leave the sky above it visible.
		env.volumetric_fog_sky_affect = float( _hazard_vol.get( "vol_sky_affect", 1.0 ) )
		env.volumetric_fog_detail_spread = 2.0
		env.volumetric_fog_gi_inject = 0.0
		env.volumetric_fog_ambient_inject = 0.9
		env.volumetric_fog_albedo = _hazard_vol[ "vol_albedo" ]
		env.volumetric_fog_emission = _hazard_vol[ "vol_emission" ]
		env.volumetric_fog_emission_energy = float( _hazard_vol[ "vol_emission_energy" ] )
		if is_instance_valid( sun ) :
			sun.light_volumetric_fog_energy = float( _hazard_vol[ "vol_sun_energy" ] )
	elif want_god_rays :
		# Emission is a hazard-only effect; clear it or a dust wall's glow
		# outlives the storm that made it.
		env.volumetric_fog_emission_energy = 0.0
		# Thin fog + strong in-scattering length so the sun scatters into visible
		# shafts without fogging the whole scene into a grey wash.
		var god_ray_density : float = 0.002
		env.volumetric_fog_density = maxf( god_ray_density, user_density )
		# Shafts need a short froxel range; a thick user fog needs a longer one
		# or it stops building up past 96 m.
		env.volumetric_fog_length = maxf( 96.0,
			FogOptics.volumetric_length_for_visibility( FogOptics.visibility_for_amount( fog_amount ) )
			if user_density > god_ray_density else 96.0 )
		env.volumetric_fog_detail_spread = 2.0
		env.volumetric_fog_gi_inject = 0.0
		env.volumetric_fog_ambient_inject = night_fade
		env.volumetric_fog_albedo = Color( 1.0, 0.95, 0.85 )
		env.volumetric_fog_anisotropy = 0.6   # the air scatters forward: the shafts show toward the sun
		env.volumetric_fog_sky_affect = 1.0
		if is_instance_valid( sun ) :
			# Tie god ray visibility to cloud cover so beams only show when clouds occlude
			var ray_energy = 1.5 + (clouds_weight * 2.5)
			sun.light_volumetric_fog_energy = ray_energy
		# That haze is there for the SUN's shafts. Lit by the moon it is no shaft, just a wide beige
		# patch on the night sky around a high moon. Only the fog the player asked for catches moonlight.
		if not ground_fog_on :
			moon_fog = smoothstep( god_ray_density, god_ray_density * 4.0, user_density )
	else :
		# Plain volumetric fog: the slider IS the density (0 = none). Writes the
		# whole parameter set, so nothing a dust wall or god rays left behind
		# (length 96/180, dust albedo, ambient 0.9) outlives them here.
		env.volumetric_fog_emission_energy = 0.0
		env.volumetric_fog_density = user_density
		env.volumetric_fog_length = FogOptics.volumetric_length_for_visibility(
			FogOptics.visibility_for_amount( fog_amount ) )
		env.volumetric_fog_detail_spread = 2.0
		env.volumetric_fog_gi_inject = 0.0
		env.volumetric_fog_ambient_inject = night_fade
		env.volumetric_fog_albedo = Color( 0.92, 0.94, 0.96 )
		# Fog droplets scatter strongly forward (Mie, g ≈ 0.7–0.85); a softened
		# 0.6 keeps the bright halo round the sun without blowing it out.
		env.volumetric_fog_anisotropy = 0.6
		env.volumetric_fog_sky_affect = 1.0
		if is_instance_valid( sun ) :
			sun.light_volumetric_fog_energy = 0.0 if soi_ct else 1.0
	if is_instance_valid( moon ) :
		moon.light_volumetric_fog_energy = moon_fog
	if ground_fog_on :
		# A low sun is ~2000-3500 K; its beam scattering through a thick fog
		# volume tints the whole valley mustard yellow. Fog droplets scatter all
		# colours alike, so fade the beam's share of the fog as it warms and let
		# the (white) skylight emission carry the look. Full sun at noon, so
		# daytime fog and god rays are unchanged.
		if is_instance_valid( sun ) :
			var sc : Color = sun.light_color
			var warmth := clampf( 1.0 - sc.b / maxf( sc.r, 0.001 ), 0.0, 1.0 )
			sun.light_volumetric_fog_energy *= lerpf( 1.0, 0.15, clampf( warmth * 1.6, 0.0, 1.0 ) )
			if _ground_fog != null and is_instance_valid( _ground_fog ) :
				_ground_fog.sun_warmth = warmth
		var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
		if cam != null :
			_fit_volumetric_length_to_ground_fog( cam.global_position.y )

## Per-frame dust grains (wildfire smoke has no particle system — see
## DustSmokeVfx). Driven from _process rather than from the ~20 Hz
## environment recompute, because the emitter blend is an exponential ease that
## needs a real frame delta to stay frame-rate independent.
func _update_hazard_vfx( delta : float ) -> void :
	if _dust_smoke_vfx == null or not is_instance_valid( _dust_smoke_vfx ) :
		return
	var hz := _combined_visual_hazard()
	var cam := get_viewport().get_camera_3d()
	if cam == null :
		return
	# Grains ride the air, so they take their direction from the SAME helper the
	# turbines and the vegetation shader use (WindMath.downwind_xz). One wind
	# source means nothing on screen can visibly disagree about which way it is
	# blowing.
	var w2 := _frame_wind_xz( 4.0 )
	var wind := Vector3( w2.x, 0.0, w2.y ) * float( hz.get( "wind_mult", 1.0 ) )
	var shelter := get_node_or_null( "ShelterFx" ) as ShelterFx
	var dust_keep := float( shelter.gains().get( "dust", 1.0 ) ) if shelter != null else 1.0
	_dust_smoke_vfx.update_frame( delta, hz, wind, cam.global_position, dust_keep )
	_update_dust_layer( delta, cam, w2 * float( hz.get( "wind_mult", 1.0 ) ) )


## Blowing dust's low, thick layer. `_hazard_vol` (refreshed by the hazard pass)
## carries layer_sigma / layer_top_m; the layer's floor is the ground under the
## camera, sampled only when the camera has moved 8 m (a terrain query per
## frame is not free). Hidden under the graph's section preview, like the
## microclimate fog, and whenever no dust layer is wanted.
func _update_dust_layer( delta : float, cam : Camera3D, wind_xz : Vector2 ) -> void :
	if _dust_layer == null or not is_instance_valid( _dust_layer ) :
		return
	var sigma := float( _hazard_vol.get( "layer_sigma", 0.0 ) )
	if sigma <= 1e-6 or _graph_soi_section_preview_active() :
		_dust_layer.visible = false
		return
	var p := cam.global_position
	var xz := Vector2( p.x, p.z )
	if is_nan( _dust_layer_ground_y ) or xz.distance_to( _dust_layer_ground_xz ) > 8.0 :
		_dust_layer_ground_y = TerrainSurfaceQuery.ground_height_at( self, p.x, p.z )
		_dust_layer_ground_xz = xz
	var floor_y := _dust_layer_ground_y if is_finite( _dust_layer_ground_y ) else p.y - 1.7
	var st := {
		"fog_sigma": sigma,
		"fog_floor_y": floor_y,
		"fog_top_y": floor_y + float( _hazard_vol.get( "layer_top_m", 30.0 ) ),
		"fog_color": _hazard_vol.get( "layer_color", AtmosphereApplier.DUST_ALBEDO ),
		# Dust streams with the wind (the valley fog drifts at a third of it).
		"drift_cap_ms": 25.0,
		"drift_frac": 0.9,
		"keep_hue": true,
		# Streams in bands along the wind, with gust fronts sweeping downwind
		# (Settings → Extreme Weather → Dust look → Wind streaks).
		"wind_dir": wind_xz.normalized() if wind_xz.length() > 0.05 else Vector2( 1.0, 0.0 ),
		"streak": ExtremeWeatherPrefs.dust_streaks,
		"gust": ExtremeWeatherPrefs.dust_streaks * 0.8,
		"noise_amount": lerpf( 0.35, 0.7, ExtremeWeatherPrefs.dust_streaks ),
		"noise_scale": 0.012,
	}
	_dust_layer.sun_warmth = 0.0
	_dust_layer.update_from( st, p, wind_xz, delta, _vegetation_night_factor, _fog_sky_light )


## The winter and storm look for this frame (see _winter_look). With no
## hazard look standing this publishes nothing new and draws nothing.
func _update_winter_look( delta : float ) -> void :
	var look := WinterLook.of( _combined_visual_hazard() )
	_winter_look = look
	var v := WinterLook.shader_vec( look )
	if v != _wx_look_pushed :
		_wx_look_pushed = v
		RenderingServer.global_shader_parameter_set( "wx_look", v )
	# Under a closed deck the land is lit by the whole sky: soft light on every
	# surface (the player's ambient can be 0) and the sun's shadows nearly gone.
	var lv := WinterLook.light_vec( look, _fog_sky_light, ambient_energy_mult )
	if lv.distance_to( _wx_light_pushed ) > 0.002 or ( lv != _wx_light_pushed and lv == Vector4( 0.0, 0.0, 0.0, 1.0 ) ) :
		_wx_light_pushed = lv
		RenderingServer.global_shader_parameter_set( "wx_light", lv )
	_set_sun_shadow_ceiling( WinterLook.shadow_ceiling( look ) )
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null :
		return
	# The wind the trees are drawn in (the look floors included), so the snow
	# flies the way the canopy leans.
	var wind_dir := Vector2( 0.0, 1.0 )
	var wind_ms := 0.0
	var drv := _autoload( "VegetationWindDriver" )
	if drv != null and drv.has_method( "state" ) :
		var ws : Dictionary = drv.call( "state" )
		var d : Variant = ws.get( "direction", Vector2( 0.0, 1.0 ) )
		if d is Vector2 and ( d as Vector2 ).length() > 0.001 :
			wind_dir = ( d as Vector2 ).normalized()
		wind_ms = float( ws.get( "speed_ms", 0.0 ) )
	else :
		var w2 := _frame_wind_xz( 0.0 )
		if w2.length() > 0.001 :
			wind_dir = w2.normalized()
			wind_ms = w2.length()
	if not is_finite( wind_ms ) :
		wind_ms = 0.0
	# A blizzard is never drawn in still air (the hazard's own look floor).
	wind_ms = maxf( wind_ms, float( look.get( "wind_floor_ms", 0.0 ) ) )
	var paused := SimFxRate.is_paused( self )
	if _precipitation_vfx != null and is_instance_valid( _precipitation_vfx ) :
		_precipitation_vfx.set_look( delta, look, wind_dir, wind_ms, cam.global_position,
			1.0 - _vegetation_night_factor, paused )
	_update_snow_drift( delta, cam, look, Vector2.ZERO if paused else wind_dir * wind_ms )


## The look globals outlive this world: leave them clear for the next scene.
func _exit_tree() -> void :
	if not Engine.is_editor_hint() :
		RenderingServer.global_shader_parameter_set( "wx_look", Vector4.ZERO )
		RenderingServer.global_shader_parameter_set( "wx_light", Vector4( 0.0, 0.0, 0.0, 1.0 ) )
	_set_sun_shadow_ceiling( 1.0 )


## See _wx_shadow_ceiling.
func _set_sun_shadow_ceiling( c : float ) -> void :
	c = clampf( c, 0.0, 1.0 ) if is_finite( c ) else 1.0
	_wx_shadow_ceiling = c
	var hooked := RenderingServer.frame_pre_draw.is_connected( _cap_sun_shadow )
	if c < 0.999 and not hooked :
		RenderingServer.frame_pre_draw.connect( _cap_sun_shadow )
	elif c >= 0.999 and hooked :
		RenderingServer.frame_pre_draw.disconnect( _cap_sun_shadow )


func _cap_sun_shadow() -> void :
	if is_instance_valid( sun ) and sun.shadow_opacity > _wx_shadow_ceiling :
		sun.shadow_opacity = _wx_shadow_ceiling


## The look as last worked out: WinterLook.of( hazard ). CloudSkyDriver reads
## `deck` / `deck_cover`; checks read the rest.
func winter_look_state() -> Dictionary :
	return _winter_look


## Blowing snow over the ground: `_snow_drift`, fed from WinterLook.drift_layer.
## Like the dust layer its floor is the ground under the camera (sampled when
## the camera has moved 8 m), and it hides under the graph's section preview.
func _update_snow_drift( delta : float, cam : Camera3D, look : Dictionary, wind_xz : Vector2 ) -> void :
	if _snow_drift == null or not is_instance_valid( _snow_drift ) :
		return
	var layer : Dictionary = {}
	if bool( _weather_look_tier.get( "drift", true ) ) :
		layer = WinterLook.drift_layer( look )
	if layer.is_empty() or _graph_soi_section_preview_active() :
		_snow_drift.visible = false
		return
	var p := cam.global_position
	var xz := Vector2( p.x, p.z )
	if is_nan( _snow_drift_ground_y ) or xz.distance_to( _snow_drift_ground_xz ) > 8.0 :
		_snow_drift_ground_y = TerrainSurfaceQuery.ground_height_at( self, p.x, p.z )
		_snow_drift_ground_xz = xz
	var floor_y := _snow_drift_ground_y if is_finite( _snow_drift_ground_y ) else p.y - 1.7
	var st := {
		"fog_sigma": float( layer[ "sigma" ] ),
		"fog_floor_y": floor_y,
		"fog_top_y": floor_y + float( layer[ "top_m" ] ),
		"fog_color": layer[ "color" ],
		"drift_cap_ms": float( layer[ "drift_cap_ms" ] ),
		"drift_frac": float( layer[ "drift_frac" ] ),
		"keep_hue": true,
		"wind_dir": wind_xz.normalized() if wind_xz.length() > 0.05 else Vector2( 1.0, 0.0 ),
		"streak": float( layer[ "streak" ] ),
		"gust": float( layer[ "gust" ] ),
		"noise_amount": float( layer[ "noise_amount" ] ),
		"noise_scale": float( layer[ "noise_scale" ] ),
		"gust_scale": float( layer.get( "gust_scale", 1.0 ) ),
		"near_clear_m": float( layer.get( "near_clear_m", 0.0 ) ),
	}
	_snow_drift.sun_warmth = 0.0
	_snow_drift.update_from( st, p, wind_xz, delta, _vegetation_night_factor, _fog_sky_light )


## The per-frame VFX passes (hazard particles, ground fog) each asked the
## weather service for the wind twice a frame through `/root/…` lookups. One
## resolution per frame, shared: downwind XZ × speed (m/s), or a `fallback`
## m/s eastward wind when no weather covers the site.
var _frame_wind_frame : int = -1
var _frame_wind : Vector2 = Vector2.ZERO
var _autoload_cache : Dictionary = {}


func _autoload( name : String ) -> Node :
	var n : Variant = _autoload_cache.get( name )
	if n is Node and is_instance_valid( n ) :
		return n
	var found := get_node_or_null( "/root/" + name )
	if found != null :
		_autoload_cache[ name ] = found
	return found


func _frame_wind_xz( fallback : float ) -> Vector2 :
	var f := Engine.get_process_frames()
	if f == _frame_wind_frame :
		return _frame_wind
	_frame_wind_frame = f
	_frame_wind = Vector2( fallback, 0.0 )
	var ws := _autoload( "WeatherService" )
	if ws != null and ws.has_method( "has_data" ) and bool( ws.call( "has_data" ) ) :
		var s : float = ws.call( "wind_speed_ms", month, day, day_time )
		var from_deg : float = ws.call( "wind_direction_deg", month, day, day_time )
		var dir2 := Vector2( 1.0, 0.0 )
		if is_finite( from_deg ) :
			dir2 = WindMath.downwind_xz( from_deg )
		_frame_wind = dir2 * ( s if is_finite( s ) else fallback )
	return _frame_wind


## Extreme weather combined with the site's microclimate VISUAL layer (haze,
## dust, sun dimming, visual wind). One combined state for every visual
## consumer, through HazardState.combine — worst optics win, so a calibrated
## site haze and a smoke event compound rather than fight.
func _combined_visual_hazard() -> Dictionary :
	var hz : Dictionary = HazardState.blank()
	var xw := _autoload( "ExtremeWeather" )
	if xw != null :
		hz = xw.call( "current" )
	var mc := _autoload( "Microclimate" )
	if mc != null :
		var vh := MicroclimateResolver.visual_hazard( mc.call( "current" ) )
		if HazardState.is_active( vh ) :
			hz = HazardState.combine( hz, vh )
	return hz


## Per-frame ground fog: follows the camera, fed from the microclimate state.
func _update_ground_fog( delta : float ) -> void :
	if _ground_fog == null or not is_instance_valid( _ground_fog ) :
		return
	var mc := _autoload( "Microclimate" )
	var cam := get_viewport().get_camera_3d()
	if mc == null or cam == null or _graph_soi_section_preview_active() :
		_mc_state = {}
		_ground_fog.visible = false
		return
	var st : Dictionary = mc.call( "current" )
	var was_on := float( _mc_state.get( "fog_sigma", 0.0 ) ) > 1e-5
	_mc_state = st
	# No weather → no wind (the fog stands still), as before.
	var wind := _frame_wind_xz( 0.0 )
	_ground_fog.update_from( st, cam.global_position, wind, delta, _vegetation_night_factor, _fog_sky_light )
	# The volumetric pass is switched on/off by the toggles; re-run them on the
	# edge so the fog appears the frame it starts, not at the next env update.
	var is_on := float( st.get( "fog_sigma", 0.0 ) ) > 1e-5
	if is_on != was_on :
		_apply_advanced_rendering_toggles()
	elif is_on :
		_fit_volumetric_length_to_ground_fog( cam.global_position.y )


## The froxel range must reach the fog: from the drone the layer may be
## hundreds of metres below. Clamped — a longer range means coarser froxels.
func _fit_volumetric_length_to_ground_fog( cam_y : float ) -> void :
	if not is_instance_valid( environment ) or environment.environment == null :
		return
	var vis := float( _mc_state.get( "fog_vis_m", INF ) )
	var above := maxf( GroundFogLayer.camera_above_top( _mc_state, cam_y ), 0.0 )
	var want := clampf( maxf( FogOptics.volumetric_length_for_visibility( vis ), above * 1.6 + 150.0 ),
		96.0, 1200.0 )
	var env : Environment = environment.environment
	# A dust wall sets its own range; never shorten it.
	if bool( _hazard_vol.get( "vol_force", false ) ) :
		want = maxf( want, float( _hazard_vol.get( "vol_length", 0.0 ) ) )
	if absf( env.volumetric_fog_length - want ) > 8.0 :
		env.volumetric_fog_length = want


func _setup_environment_vfx() -> void :
	if Engine.is_editor_hint() :
		return
	_precipitation_vfx = PrecipitationVfx.new()
	_precipitation_vfx.name = "PrecipitationVfx"
	add_child( _precipitation_vfx )
	# Shelter at the camera (F-007): rain heard indoors, fog cleared inside.
	var shelter := ShelterFx.new()
	shelter.name = "ShelterFx"
	add_child( shelter )
	_lightning_vfx = LightningVfx.new()
	_lightning_vfx.name = "LightningVfx"
	add_child( _lightning_vfx )
	_lightning_vfx.flash_triggered.connect( _on_lightning_flash )
	# Tornadoes you can see (F-048 slice 6b): idle unless one is in the storm list.
	var tornado_vfx := TornadoVfx.new()
	tornado_vfx.name = "TornadoVfx"
	add_child( tornado_vfx )
	# Ash / dust grains for extreme weather. The volumetric fog already colours
	# the air; this is what makes it read as BLOWING rather than painted.
	_dust_smoke_vfx = DustSmokeVfx.new()
	_dust_smoke_vfx.name = "DustSmokeVfx"
	add_child( _dust_smoke_vfx )
	_ground_fog = GroundFogLayer.new()
	_ground_fog.name = "GroundFogLayer"
	add_child( _ground_fog )
	_dust_layer = GroundFogLayer.new()
	_dust_layer.name = "DustLayer"
	add_child( _dust_layer )
	_snow_drift = GroundFogLayer.new()
	_snow_drift.name = "SnowDrift"
	add_child( _snow_drift )
	_apply_weather_look_tier()
	# Visual style post pass (Settings → Lighting → Visual style).
	var style := RenderStyleDriver.new()
	style.name = "RenderStyle"
	style.setup( self )
	add_child( style )


func _on_lightning_flash( boost: float ) -> void :
	lightning_flash_boost = maxf( lightning_flash_boost, boost )
	_apply_tonemap_settings()


func _apply_tonemap_settings() -> void :
	if not is_instance_valid( environment ) or environment.environment == null :
		return
	var env : Environment = environment.environment
	env.tonemap_mode = tonemap_mode as Environment.ToneMapper
	# Haze darkens the frame slightly on top of the lightning flash — both are
	# transient offsets on the user's exposure, so they share the same slot.
	env.tonemap_exposure = maxf(
		tonemap_exposure * _exposure_adapt + lightning_flash_boost + _hazard_exposure_offset, 0.05 )
	env.tonemap_white = tonemap_white

func _apply_msaa_level() -> void :
	if Engine.is_editor_hint() :
		return
	var vp := get_viewport()
	if vp != null :
		vp.msaa_3d = msaa_level as Viewport.MSAA

func set_msaa_level( level: int ) -> void :
	msaa_follows_preset = false
	msaa_level = level

func set_msaa_follows_preset( on: bool ) -> void :
	msaa_follows_preset = on
	if on :
		msaa_level = int( RenderProfile.graphics_profile( graphics_quality ).get( "msaa", msaa_level ) )

func get_msaa_follows_preset() -> bool :
	return msaa_follows_preset

func set_cloud_detail( level: int ) -> void :
	cloud_detail_follows_preset = false
	cloud_detail = clampi( level, 0, 3 )
	_apply_cloud_detail()

func set_cloud_detail_follows_preset( on: bool ) -> void :
	cloud_detail_follows_preset = on
	if on :
		cloud_detail = int( RenderProfile.graphics_profile( graphics_quality ).get( "clouds", cloud_detail ) )
	_apply_cloud_detail()

func get_cloud_detail() -> int :
	return cloud_detail

func get_cloud_detail_follows_preset() -> bool :
	return cloud_detail_follows_preset

func set_water_quality( level: int ) -> void :
	water_quality_follows_preset = false
	water_quality = clampi( level, 0, 3 )
	_apply_water_quality()

func set_water_quality_follows_preset( on: bool ) -> void :
	water_quality_follows_preset = on
	if on :
		water_quality = int( RenderProfile.graphics_profile( graphics_quality ).get( "water", water_quality ) )
	_apply_water_quality()

func get_water_quality() -> int :
	return water_quality

func get_water_quality_follows_preset() -> bool :
	return water_quality_follows_preset

func get_msaa_level() -> int :
	return msaa_level

## Path now lives with the rest of the render settings (RenderProfile);
## re-exported here because other code reads main's constant.
const _PERF_PREFS_CFG : String = RenderProfile.PERF_PREFS_CFG

func _apply_render_scale() -> void :
	if Engine.is_editor_hint() :
		return
	var vp := get_viewport()
	if vp != null :
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = render_scale_3d

## Load the persisted 3D render scale (shares perf_prefs.cfg with PropRenderTuning's
## [props] section — ConfigFile preserves the other sections on save).
func _load_render_scale_pref() -> void :
	render_scale_3d = RenderProfile.load_render_scale( render_scale_3d )

func set_render_scale_3d( value: float ) -> void :
	render_scale_3d = value
	RenderProfile.save_render_scale( render_scale_3d )

func get_render_scale_3d() -> float :
	return render_scale_3d

## Apply the global graphics preset via RenderingServer + the active viewport.
## These are global/viewport knobs (not per-light), so they take effect immediately.
func _apply_graphics_quality() -> void :
	if Engine.is_editor_hint() :
		return
	var p : Dictionary = RenderProfile.graphics_profile( graphics_quality )
	RenderingServer.directional_shadow_atlas_set_size( int( p[ "atlas_size" ] ), true )
	RenderingServer.directional_soft_shadow_filter_set_quality( int( p[ "soft_quality" ] ) )
	RenderingServer.positional_soft_shadow_filter_set_quality( int( p[ "soft_quality" ] ) )
	var vp := get_viewport()
	if vp != null :
		vp.use_taa = bool( p[ "taa" ] )
	if msaa_follows_preset :
		msaa_level = int( p.get( "msaa", msaa_level ) )
	if cloud_detail_follows_preset :
		cloud_detail = int( p.get( "clouds", cloud_detail ) )
	_apply_cloud_detail()
	if water_quality_follows_preset :
		water_quality = int( p.get( "water", water_quality ) )
	_apply_water_quality()
	# Veg overhaul Phase 4: the preset also carries the vegetation tier —
	# canopy shadow casting here, ring radii/shell counts/instance caps via
	# the terrain loader (which re-scatters or rebuilds as needed).
	var veg : Dictionary = RenderProfile.veg_profile( graphics_quality )
	vegetation_shadows_enabled = bool( veg.get( "veg_shadows", false ) )
	_apply_weather_look_tier()
	var tl : Node = ServiceLocator.terrain_loader()
	if tl != null and tl.has_method( "on_graphics_quality_changed" ) :
		tl.call( "on_graphics_quality_changed", graphics_quality )
	if sdfgi_user_enabled :
		_update_sdfgi_state( 0.0, true )

## How much of the winter and storm look the graphics preset draws.
func _apply_weather_look_tier() -> void :
	_weather_look_tier = RenderProfile.weather_look_profile( graphics_quality )
	if _precipitation_vfx != null and is_instance_valid( _precipitation_vfx ) :
		_precipitation_vfx.quality_scale = float( _weather_look_tier.get( "particles", 1.0 ) )
		_precipitation_vfx.hail_enabled = bool( _weather_look_tier.get( "hail", true ) )
		_precipitation_vfx.dust_enabled = bool( _weather_look_tier.get( "ice_dust", true ) )


func _get_shadow_profile() -> Dictionary :
	return RenderProfile.shadow_profile( shadow_quality )

func _apply_shadow_quality() -> void :
	var profile := _get_shadow_profile()
	if profile.is_empty() :
		return

	_moon_shadow_quality_distance_scale = profile.get( "moon_distance_scale", 1.0 )

	if is_instance_valid( sun ) :
		sun.shadow_enabled = sun.light_energy > SUN_SHADOW_MIN_ENERGY
		_sun_lit_for_shadow = 1 if sun.shadow_enabled else 0
		sun.shadow_opacity = 0.98
		sun.shadow_blur = profile.get( "blur", 0.55 )
		sun.shadow_bias = profile.get( "bias", 0.03 )
		sun.shadow_normal_bias = profile.get( "normal_bias", 1.0 )
		sun.directional_shadow_mode = profile.get( "mode", DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS )
		sun.directional_shadow_blend_splits = true
		sun.directional_shadow_max_distance = profile.get( "max_distance", 230.0 )
		# A view holding a longer shadow reach (the settlement view) keeps it.
		if _saved_shadow_distance >= 0.0 :
			_saved_shadow_distance = sun.directional_shadow_max_distance
			sun.directional_shadow_max_distance = maxf(
				float( camera_claims.value_or( "shadow_max_distance", _saved_shadow_distance ) ),
				_saved_shadow_distance )
		sun.directional_shadow_split_1 = profile.get( "split_1", 0.08 )
		sun.directional_shadow_split_2 = profile.get( "split_2", 0.25 )
		sun.directional_shadow_split_3 = profile.get( "split_3", 0.58 )
		sun.directional_shadow_pancake_size = profile.get( "pancake", 40.0 )

	if is_instance_valid( moon ) :
		moon.shadow_blur = profile.get( "blur", 0.55 ) + 0.15
		moon.shadow_bias = profile.get( "bias", 0.03 ) * 1.25
		moon.shadow_normal_bias = profile.get( "normal_bias", 1.0 ) * 1.2
		moon.directional_shadow_mode = profile.get( "mode", DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS )
		moon.directional_shadow_blend_splits = true
		moon.directional_shadow_split_1 = profile.get( "split_1", 0.08 )
		moon.directional_shadow_split_2 = profile.get( "split_2", 0.25 )
		moon.directional_shadow_split_3 = profile.get( "split_3", 0.58 )
		moon.directional_shadow_pancake_size = profile.get( "pancake", 40.0 )

## Disable shadow casting for decorative string-light OmniLight3D nodes.
## Each shadow-casting OmniLight requires 6 cubemap shadow passes, so turning
## these off removes a large GPU cost with minimal visual impact.
func _disable_string_light_omni_shadows() -> void :
	_disable_string_light_omni_shadows_recursive( self )

func _disable_string_light_omni_shadows_recursive( node : Node ) -> void :
	if node == null :
		return
	
	if node is OmniLight3D :
		var path_text : String = String( node.get_path() ).to_lower()
		if path_text.contains( "stringlights" ) :
			var omni : OmniLight3D = node as OmniLight3D
			omni.shadow_enabled = false
	
	for child in node.get_children() :
		_disable_string_light_omni_shadows_recursive( child )

## Auto-generate collision for imported meshes in the structure
func _setup_auto_collision() -> void :
	if Engine.is_editor_hint() :
		return
	
	# Structure collision
	if is_instance_valid( structure ) :
		_generate_collision_recursive( structure )
	
	# Terrain collision (walkable ground and mountain base)
	var terrain_root := get_node_or_null( "Terrain" )
	if terrain_root == null :
		# `main- maybe unstable.tscn` uses this imported terrain root name.
		terrain_root = get_node_or_null( "Soak site 3" )
	if terrain_root == null :
		# Extra fallback if the node is renamed in future scene revisions.
		terrain_root = get_node_or_null( "Soak Site 3" )
	if terrain_root != null :
		_generate_collision_recursive( terrain_root )
	
	# Distant mountain model collision (allow hiking/climbing slopes).
	# Filter out tiny decorative meshes to keep startup cost reasonable.
	var mountain_root := get_node_or_null( "Mars 2026 - Aerial Located smaller" )
	if mountain_root != null :
		_generate_collision_recursive( mountain_root, 25.0 )

	# Hidden meshes (like disabled terrain helper planes) should not keep collision.
	_strip_hidden_mesh_collision_recursive( self )
	
	# Imported GLB toilets often ship with tight StaticBody shells that block Area3D death zones.
	call_deferred( "_strip_portapotty_blocking_collision" )

## Remove StaticBody3D collision under portable-toilet hierarchies (visuals stay; traps stay triggerable).
func _strip_portapotty_blocking_collision() -> void :
	if Engine.is_editor_hint() :
		return
	for root_name : String in [ "Mars 2026 -Final", "Mars 2026 - 2-4-26", "LinkageLab_Export2" ] :
		var sub : Node = get_node_or_null( root_name )
		if sub != null :
			_strip_portapotty_collision_recursive( sub )


func _strip_portapotty_collision_recursive( node : Node ) -> void :
	if node == null :
		return
	var nm : String = String( node.name ).to_lower()
	if nm.contains( "portojohn" ) or nm.contains( "portapotty" ) or nm.contains( "porta potty" ) or nm.contains( "portable toilet" ) :
		_queue_free_static_bodies_under( node )
	for child in node.get_children() :
		_strip_portapotty_collision_recursive( child )


func _queue_free_static_bodies_under( root : Node ) -> void :
	var stack : Array[Node] = [ root ]
	var to_remove : Array[Node] = []
	while not stack.is_empty() :
		var n : Node = stack.pop_back()
		for ch in n.get_children() :
			if ch is StaticBody3D or ch is AnimatableBody3D :
				to_remove.append( ch )
			else :
				stack.append( ch )
	for sb in to_remove :
		if is_instance_valid( sb ) :
			sb.queue_free()

## Recursively generate collision for MeshInstance3D nodes
func _generate_collision_recursive( node : Node, min_mesh_extent : float = 0.0 ) -> void :
	if node == null :
		return
	
	if node is MeshInstance3D :
		var mesh_inst : MeshInstance3D = node as MeshInstance3D
		# Respect mesh visibility: hidden helper meshes should not become walkable colliders.
		if not mesh_inst.is_visible_in_tree() :
			for child in mesh_inst.get_children() :
				if child is StaticBody3D or child is AnimatableBody3D :
					child.queue_free()
			for child in node.get_children() :
				_generate_collision_recursive( child, min_mesh_extent )
			return
		# Skip if already has collision (check for StaticBody3D child)
		var has_collision := false
		for child in mesh_inst.get_children() :
			if child is StaticBody3D :
				has_collision = true
				break
		
		# Skip certain types of meshes by name
		var mesh_name := mesh_inst.name.to_lower()
		var skip_keywords := [ "light", "bulb", "halo", "glass", "window", "glow", "wire", "stringlight", "cable", "rope", "starshade", "shade_panel", "ibc_glow" ]
		var should_skip := false
		for keyword in skip_keywords :
			if mesh_name.contains( keyword ) :
				should_skip = true
				break
		if not should_skip and _collision_excluded_by_ancestor( mesh_inst ) :
			should_skip = true
		
		var too_small := false
		if min_mesh_extent > 0.0 and mesh_inst.mesh != null :
			var aabb_size : Vector3 = mesh_inst.get_aabb().size
			var max_extent : float = maxf( aabb_size.x, maxf( aabb_size.y, aabb_size.z ) )
			too_small = max_extent < min_mesh_extent
		
		# Generate collision if mesh doesn't have it and shouldn't be skipped
		if not has_collision and not should_skip and not too_small and mesh_inst.mesh != null :
			var static_body := StaticBody3D.new()
			static_body.name = "AutoCollision"
			var collision_shape := CollisionShape3D.new()
			collision_shape.shape = mesh_inst.mesh.create_trimesh_shape()
			static_body.add_child( collision_shape )
			mesh_inst.add_child( static_body )
	
	for child in node.get_children() :
		_generate_collision_recursive( child, min_mesh_extent )


## Remove collision children from hidden mesh nodes so invisible helper planes
## cannot block movement.
func _strip_hidden_mesh_collision_recursive( node : Node ) -> void :
	if node == null :
		return
	if node is MeshInstance3D :
		var mesh_inst : MeshInstance3D = node as MeshInstance3D
		if not mesh_inst.is_visible_in_tree() :
			for child in mesh_inst.get_children() :
				if child is StaticBody3D or child is AnimatableBody3D :
					child.queue_free()
	for child in node.get_children() :
		_strip_hidden_mesh_collision_recursive( child )


## Skip trimesh on props that snag the capsule (toilets use separate death Area3D).
func _collision_excluded_by_ancestor( mesh_inst : MeshInstance3D ) -> bool :
	var p : Node = mesh_inst
	while p != null :
		var pn : String = String( p.name ).to_lower()
		if (
			pn.contains( "portojohn" )
			or pn.contains( "portapotty" )
			or pn.contains( "porta potty" )
			or pn.contains( "portable toilet" )
			or pn.contains( "starshade" )
			or pn.contains( "linkagelab_export" )
			or pn.contains( "ibc_glow" )
		) :
			return true
		p = p.get_parent()
	return false

## Recursively enable shadow casting on all MeshInstance3D nodes
func _enable_shadows_recursive( node : Node ) -> void :
	if node == null :
		return
	if node is MeshInstance3D :
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for child in node.get_children() :
		_enable_shadows_recursive( child )

## Set the in-game calendar and time-of-day from a Unix timestamp.
## Converts the absolute instant to the player's local timezone for sun/sky.
func set_world_time_from_unix( t_unix: int ) -> void :
	if Engine.is_editor_hint() :
		return
	clock.set_from_unix( t_unix )
	_force_planet_update()
	_update()

# Heavy environment recompute (sun/moon/planets/stars/clouds/sky shader/fog) is
# throttled to this interval instead of running every frame. Direct setter writes
# (UI date/time, location change, save-load) still force an immediate _update().
const _ENV_UPDATE_INTERVAL : float = 0.05  # ~20 Hz
var _env_update_accum : float = 0.0
## Cached ref to the 2D graph overlay. While the graph is open the root
## viewport has disable_3d=true, so env updates are skipped — unless the live
## SoI SubViewport backdrop is active (then sun/sky still need to tick).
var _graph_view_node : Node = null
var _graph_view_was_visible : bool = false

func _graph_view_visible() -> bool :
	if _graph_view_node == null or not is_instance_valid( _graph_view_node ) :
		_graph_view_node = ServiceLocator.graph()
	if _graph_view_node == null or not bool( _graph_view_node.get( "visible" ) ) :
		return false
	# When SystemGraphView is undocked onto a secondary monitor window, the root
	# 3D viewport is still live and must keep ticking sun/sky/environment.
	if _graph_view_node.has_method( "is_undocked_window" ) and bool( _graph_view_node.call( "is_undocked_window" ) ) :
		return false
	return true


func _graph_soi_preview_active() -> bool :
	if not _graph_view_visible() :
		return false
	if _graph_view_node != null and _graph_view_node.has_method( "is_soi_preview_active" ) :
		return bool( _graph_view_node.call( "is_soi_preview_active" ) )
	return false


func _graph_soi_section_preview_active() -> bool :
	if not _graph_view_visible() :
		return false
	if _graph_view_node != null and _graph_view_node.has_method( "is_soi_section_preview_active" ) :
		return bool( _graph_view_node.call( "is_soi_section_preview_active" ) )
	return false


var _vegetation_night_factor : float = 0.0
var _vegetation_sun_direction : Vector3 = Vector3.UP
## The live scene ambient (environment.ambient_light_energy as computed by
## _update_environment, incl. moon + eclipse). VegetationEnvironmentSync reads
## it to scale the UNSHADED impostor tier's night floor: lit trees darken with
## this ambient for free, an unshaded card must be told.
var _vegetation_ambient_energy : float = 0.3
## Seasonal phenology signals + weather-driven snow cover, cached in
## _update_environment() and read by VegetationEnvironmentSync / TerrainLoader.
var _season_signals : Dictionary = {
	"leaf_coverage": 1.0, "autumn": 0.0, "bud": 0.0, "summer": 1.0, "winter": 0.0
}
var _climelapse_season_override : Dictionary = {}
var _solar_eclipse : Dictionary = {}
var _snow_amount : float = 0.0
var _snow_depth_m : float = 0.0
var _water_flow : Dictionary = {
	"width_scale": 1.0,
	"level_m": 0.0,
	"speed_scale": 1.0,
	"churn": 1.0,
	"water_alpha": 0.88,
	"hydro": 0.0,
}
var _weather_service_node : Node = null
## When true, _process discrete-steps one day per frame to its mean solar noon,
## tracing the analemma and advancing across successive years (set by TimelineUI's
## ∞ speed preset). time_scale is held at 0 so the sim is visual-only.
var analemma_mode : bool = false :
	set( value ) :
		var was : bool = analemma_mode
		analemma_mode = value
		# A write that did NOT come from _apply_clock_claim_values is the user
		# (or a UI) expressing intent, so remember it as what to fall back to
		# when a claim that overrode analemma is released.
		if not _analemma_applying_claim :
			_analemma_user_intent = value
		if value != was :
			_on_analemma_mode_changed( value )
		if not value :
			analemma_days_per_frame = 1

## The user's own analemma choice, preserved across claims that override it.
var _analemma_user_intent : bool = false
## True while a video export / preview drives the analemma frame by frame
## (analemma_export_begin / _step / _end): _process stops stepping it, and the
## year never wraps back to 1940 in the middle of a render.
var analemma_external_step : bool = false
var _analemma_export_prev : Dictionary = {}
## Guard so a claim-driven write to analemma_mode is not mistaken for intent.
var _analemma_applying_claim : bool = false

## Calendar days advanced per frame while analemma_mode is active (1 = ∞, 2 = ∞×2).
var analemma_days_per_frame : int = 1 :
	set( value ) :
		analemma_days_per_frame = clampi( value, 1, 7 )

## Live vegetation growth (scale + reseed). Off = skip per-frame growth work (faster ∞ / analemma).
var plant_growth_enabled : bool = true

## Minutes added to mean solar noon each ∞ / analemma day (0 = fixed noon figure-eight).
var analemma_diurnal_offset_min_per_day : float = 0.0

## Fixed offset from solar noon for the analemma start time (in minutes).
var analemma_noon_offset_minutes : float = 0.0

## Dynamic white sun-trail built during ∞ playback (corkscrew when offset ≠ 0).
var _analemma_trail : PackedVector3Array = PackedVector3Array()
var _analemma_session_day_index : int = 0
var _analemma_using_trail : bool = false
var _analemma_path_mat : StandardMaterial3D = null
var _analemma_path_offset_cached : float = INF

var analemma_path_thickness : float = 1.0
var analemma_solar_color : Color = Color( 1.0, 0.9, 0.3 )
var analemma_lunar_color : Color = Color( 0.7, 0.85, 1.0 )
const ANALEMMA_TRAIL_MAX_POINTS : int = 5000

## Earliest year the ∞ analemma view cycles back to before wrapping — the start
## of the Open-Meteo ERA5 archive, so every pass down to 1940 still lands on a
## year with real historical weather.
const ANALEMMA_ARCHIVE_START_YEAR : int = 1940

## Distance (m) at which the white analemma guide path is drawn around the camera.
## Kept comfortably inside the default camera far plane (4000 m) so the whole
## figure-eight stays visible while reading as if painted on the sky dome.
const ANALEMMA_PATH_RADIUS : float = 2000.0

## Educational overlay: the white curve the sun traces at mean solar noon over a
## full year. Only shown in analemma mode. Rebuilt when the observer moves
## (the figure-eight's tilt and span are latitude-dependent).
var show_sun_path : bool = true :
	set( value ) :
		show_sun_path = value
		_update_analemma_paths_visibility()
		if value and not _analemma_using_trail :
			_build_analemma_preview_mesh()

var show_moon_path : bool = false :
	set( value ) :
		show_moon_path = value
		_update_analemma_paths_visibility()
		if value and not _analemma_using_trail :
			_build_moon_preview_mesh()

## Planet paths in analemma mode: each planet sampled at the SAME instants as
## the sun/moon trail (mean solar noon, or the lunar-day step in Lunar mode), so
## the curves share one frame with the figure-eight. At a fixed solar time the
## sky frame turns with the sun, which is what makes this informative: Mercury
## and Venus draw loops that hug the sun's analemma (their elongation swinging
## east↔west of it), while Mars/Jupiter/Saturn sweep the whole sky once per
## SYNODIC period. Colours come from PlanetSystem's own per-planet colours, and a
## planet disabled there gets no path. Positions come from
## PlanetSystem.calculate_planet_position — the same Kepler solve that places the
## dots in the sky shader, so a path can never disagree with its planet.
var show_planet_paths : bool = false :
	set( value ) :
		show_planet_paths = value
		_update_analemma_paths_visibility()
		if value and not _analemma_using_trail :
			_build_planet_preview_meshes()

## "Stars through daylight" while analemma_mode is on (0 = off). Every ∞ sample
## is at noon, so the star field — which the sky turns correctly the whole
## time — would otherwise be invisible. StarSystem reads this each sky tick and
## sky.gdshader dims the visible dome (never the ambient) and lets the stars,
## Milky Way, planets and zodiac through. Default on: analemma mode is already
## an explicitly didactic, photograph-bending view.
var analemma_star_reveal : float = 0.75

var _planet_paths : Dictionary = {}   # planet name -> MeshInstance3D
var _planet_trails : Dictionary = {}  # planet name -> PackedVector3Array
var _planet_trails_dirty : bool = false

## What the planet paths are drawn AGAINST:
##   SKY   — the horizon frame at each sample instant (the default above): the
##           same frame as the sun's figure-eight, so the curves compare to it.
##   STARS — the star field. Each sample is stored as the planet's RA/Dec and
##           the whole path is turned with the sky by the LIVE sidereal time, so
##           it sits on the stars it actually crossed. This is how real
##           retrograde-loop composites are made (frames from many nights,
##           registered on the background stars), and it is the frame in which
##           the loops appear: at a fixed clock time the sky frame turns ~1°/day
##           with the sun and smears them out.
enum PlanetPathFrame { SKY = 0, STARS = 1 }
var planet_path_frame : int = PlanetPathFrame.SKY :
	set( value ) :
		value = clampi( value, 0, 1 )
		if value == planet_path_frame :
			return
		planet_path_frame = value
		# Old samples live in the other frame's coordinates — they cannot be kept.
		_planet_trails.clear()
		_planet_trails_dirty = false
		for pname in _planet_paths :
			var node : MeshInstance3D = _planet_paths[pname]
			if is_instance_valid( node ) :
				node.mesh = null
		if analemma_mode :
			_build_planet_preview_meshes()
		_position_analemma_path()

## STARS-frame preview spans ±this many days around today: one full Mars
## synodic period (~780 d, Standish/Meeus mean value) so every planet —
## including Mars, whose loop comes only every ~26 months — shows a retrograde
## loop in the preview whatever the date.
const PLANET_STAR_PREVIEW_HALF_DAYS : int = 390

var analemma_type : int = 0 : # 0 = Solar, 1 = Lunar
	set( value ) :
		analemma_type = value
		if analemma_mode :
			_on_analemma_mode_changed( true )
		else :
			_on_analemma_mode_changed( false )

var _moon_path : MeshInstance3D = null
var _moon_path_mat : StandardMaterial3D = null
var _moon_trail : PackedVector3Array = PackedVector3Array()
var _lunar_analemma_start_abs_hours : float = 0.0
var _moon_ghosts_container : Node3D = null
var _moon_ghosts_trail : Array = []
var _ghost_shader : Shader = null

var _analemma_path : MeshInstance3D = null
var _analemma_path_lat : float = INF
var _analemma_path_lon : float = INF

func _process( delta: float ) -> void :
	if lightning_flash_boost > 0.001 :
		lightning_flash_boost = lerpf( lightning_flash_boost, 0.0, 1.0 - exp( -delta * 18.0 ) )
		_apply_tonemap_settings()
	# F3 `main_fx`: the hazard particles, the ground fog and the cosmetic clocks
	# run before (and independently of) the `world_env` span below.
	PerfMonitor.begin("main_fx")
	_update_hazard_vfx( delta )
	_update_ground_fog( delta )
	if not Engine.is_editor_hint() :
		_update_winter_look( delta )
		# The cosmetic clocks (fire / crowd / lights) — advanced once per frame
		# and pushed as global shader uniforms. Frozen while paused.
		SimFxRate.tick( self )
		_push_water_look()
	PerfMonitor.end("main_fx")
	if not Engine.is_editor_hint() :
		# Analemma / ∞ view: each frame jumps to the next day's solar noon and
		# refreshes the world. Visual-only — time_scale is 0 so no other system
		# integrates (battery/energy stay frozen).
		if analemma_mode :
			# A video export / preview steps the analemma itself, one day per
			# rendered frame (analemma_export_step), not one per game frame.
			if not analemma_external_step :
				_step_analemma()
			_session_playtime_seconds += delta
			return
		# Advance the clock directly so the date still rolls (clock.day_time setter
		# handles rollover both directions) WITHOUT triggering the per-frame
		# _update() inside main.gd's day_time setter. The visual recompute is
		# throttled below.
		clock.day_time += delta * time_scale
		_session_playtime_seconds += delta
		
		# The clouds' own motion (kept running even while the world is hidden,
		# so cloud position doesn't jump when the graph overlay closes).
		advance_clouds( delta, time_scale )
		_step_cloud_ground( delta )

		# The graph overlay disables 3D rendering entirely while open — skip
		# the light-placement raycast, the per-frame planet push, and the
		# 20 Hz sun/moon/sky/environment recompute, none of which affects a
		# single visible pixel while hidden. Force one full _update() on the
		# graph-closes transition so lighting/sky/planets are correct
		# immediately instead of stale by up to however long the graph was open.
		var graph_visible := _graph_view_visible()
		if _graph_view_was_visible and not graph_visible :
			_env_update_accum = 0.0
			_update()
		_graph_view_was_visible = graph_visible

		if sdfgi_user_enabled and ( not graph_visible or _graph_soi_preview_active() ) :
			_update_sdfgi_state( delta, false )

		# Run env updates when the graph is closed, OR when its live SoI
		# SubViewport backdrop needs sun/sky to keep ticking.
		if not graph_visible or _graph_soi_preview_active() :
			PerfMonitor.begin("world_env")
			# Planets are tiny points, so the 20 Hz sky throttle below makes them
			# visibly jump at high speed while the sun/moon glide. Push them every
			# frame (cheap — 5 planets × a few uniforms); PlanetSystem eases each
			# rendered direction toward its freshly computed position per frame, so
			# the motion stays smooth even at Max speed. `_update()` pushes them
			# itself, so on its frames they are not pushed twice.
			_env_update_accum += delta
			if _env_update_accum >= _ENV_UPDATE_INTERVAL :
				_env_update_accum = 0.0
				_update()
			else :
				_update_planets()
			PerfMonitor.end("world_env")
		_push_cloud_ahead()

func _update() -> void :
	_solar_eclipse = clock.sample_solar_eclipse()
	_update_sun()
	_update_moon()
	_update_planets()
	# StarSystem defers `_find_main_scene`; in `@tool` scenes it can also be a script placeholder
	# during editor load. `has_method`/`call` still see placeholder methods — use direct calls only
	# after `main_scene_ready` and normal tree membership.
	if (
		is_instance_valid( star_system )
		and star_system.is_inside_tree()
		and star_system is StarSystem
	) :
		var ss : StarSystem = star_system as StarSystem
		if ("main_scene_ready" in ss) and ss.main_scene_ready :
			ss.update_reference_stars()
			ss.update_stars()
	_update_clouds()
	_update_shader()
	_update_environment()
	_update_celestial_sizes()

# ==================== DATE CALCULATIONS ====================

## Get number of days in a month (public for UI access)
func get_days_in_month( m: int, y: int ) -> int :
	return clock.get_days_in_month( m, y )

# ==================== ASTRONOMICAL CALCULATIONS ====================

## Calculate Julian Day Number (days since Jan 1, 4713 BC)
func get_julian_day() -> float :
	return clock.get_julian_day()

## Calculate Equation of Time (correction for sun's position due to Earth's elliptical orbit)
func get_equation_of_time( jd: float ) -> float :
	return clock.get_equation_of_time( jd )

## Calculate sun's declination (angle from celestial equator)
func get_sun_declination( jd: float ) -> float :
	return clock.get_sun_declination( jd )

# ==================== SUN UPDATE ====================

## Convert local clock time to Local Apparent Solar Time
## This accounts for: timezone, longitude offset, DST, and Equation of Time
func get_solar_time() -> float :
	return clock.get_solar_time()

func _update_sun() -> void :
	if not is_instance_valid( sun ) :
		return

	var sun_direction : Vector3 = clock.get_sun_direction()

	# Point the DirectionalLight3D so its -Z axis aims FROM sun direction toward scene
	# We use look_at with a target behind the light and an appropriate up vector
	if sun_direction.length() > 0.001 :
		var up_vector : Vector3 = Vector3.UP
		# When sun is near zenith or nadir, use a different up vector to avoid gimbal lock
		if abs( sun_direction.y ) > 0.99 :
			up_vector = Vector3.FORWARD
		sun.look_at( sun.global_position - sun_direction, up_vector )

	# Direct beam: zero until the refracted upper limb clears the horizon, then
	# Kasten-Young air mass through the PV model's own clear-sky transmittance
	# (DaylightModel) — 2.5 % of noon and ≈2100 K ON the horizon, 31 % / ≈3700 K
	# at 5°, 52 % at 10°, 85 % at 30°. The old smoothstep(-0.1, 0.2) put 26 %
	# of noon, in pure white, on the ground with the sun still 5.7° DOWN —
	# the "lightbulb" sunrise. SUN_ZENITH_GAIN keeps the midday look the old
	# high-sun boost produced; the shape is all atmosphere.
	var sy : float = sun_direction.y
	var direct : float = DaylightModel.direct_fraction( sy ) * DaylightModel.SUN_ZENITH_GAIN
	_sun_clear_color = DaylightModel.direct_color( sy, sun_warmth )
	sun.light_color = _sun_clear_color * _hazard_sun_tint
	# Apply weather attenuation (clouds reduce direct sunlight) plus the drifting
	# cloud-shadow factor (a passing cloud briefly dims the direct sun).
	# Final clamp at the GPU boundary: a non-finite light_energy hard-hangs the
	# Vulkan renderer (full-desktop "shattered glass" + reboot), so never let one through.
	var sun_e : float = direct * sun_base_enegry * weather_light_factor * _compute_cloud_shadow_factor()
	sun_e *= _eclipse_sun_transmission()
	# Extreme-weather dimming multiplies alongside weather_light_factor rather
	# than into it: solar_ui owns that value through a per-frame lerp, so two
	# writers would fight and strobe.
	sun_e *= _hazard_light_factor
	sun.light_energy = clampf(sun_e, 0.0, 64.0) if is_finite(sun_e) else 0.0
	_sync_sun_shadow_to_energy()


## The sun keeps its shadow map while it gives light and drops it once its
## energy is zero (below the horizon): Godot renders every cascade of a
## shadowed light at zero energy. Edge-triggered: the flag is only written when
## the sun crosses the threshold, so a toggle made in between (the GPU bench
## switches the shadow off to measure it) stays.
const SUN_SHADOW_MIN_ENERGY := 1e-3
var _sun_lit_for_shadow := -1


func _sync_sun_shadow_to_energy() -> void :
	if not is_instance_valid( sun ) :
		return
	var lit := 1 if sun.light_energy > SUN_SHADOW_MIN_ENERGY else 0
	if lit == _sun_lit_for_shadow :
		return
	_sun_lit_for_shadow = lit
	sun.shadow_enabled = lit == 1


## Direct sunlight retained during eclipse (corona sliver at totality).
func _eclipse_sun_transmission() -> float :
	var obs := float( _solar_eclipse.get( "obscuration", 0.0 ) )
	if obs <= 0.001 :
		return 1.0
	if bool( _solar_eclipse.get( "is_total", false ) ) :
		return 0.03
	return clampf( 1.0 - obs * 0.96, 0.04, 1.0 )

## Global direct-sun attenuation that drifts with the visible clouds, giving the
## "sun ducked behind a cloud" dimming on partly-cloudy days. Returns 1.0 (no
## change) when disabled or when the sky is clear. Cheap: one noise sample.
func _compute_cloud_shadow_factor() -> float :
	if not cloud_shadows_enabled or clear_sky_override :
		return 1.0
	# From cloud detail 1 the shadows lie on the ground where the clouds are (CloudShadowMap):
	# the light is not dimmed a second time here. Detail 0 keeps this single dimmer as it was.
	var csm := get_node_or_null( "CloudShadowMap" ) as CloudShadowMap
	if csm != null and csm.is_active() :
		return 1.0
	var coverage : float = clampf( 1.0 - clouds_cutoff, 0.0, 1.0 )
	if coverage <= 0.001 :
		return 1.0
	if _cloud_shadow_noise == null :
		_cloud_shadow_noise = FastNoiseLite.new()
		_cloud_shadow_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_cloud_shadow_noise.fractal_octaves = 2
		_cloud_shadow_noise.frequency = 0.5
	# Drift along the exact accumulated UV offset of the clouds.
	# Scale by a large factor so the noise frequency looks right for shadows.
	var n : float = _cloud_shadow_noise.get_noise_2d( _cloud_uv_offset.x * 60.0, _cloud_uv_offset.y * 60.0 ) * 0.5 + 0.5
	# Only denser cloud patches cast a shadow; more coverage → shadowed more often.
	var shadow : float = smoothstep( 1.0 - coverage, 1.0 - coverage * 0.35, n )
	var factor : float = 1.0 - shadow * cloud_shadow_strength * coverage
	return clampf( factor, 0.12, 1.0 ) if is_finite( factor ) else 1.0

# ==================== MOON UPDATE ====================

## Calculate Julian Day in UTC from local clock time
## day_time is treated as local clock time, we convert to UTC
func get_julian_day_utc() -> float :
	return clock.get_julian_day_utc()

## Calculate Local Sidereal Time in degrees (using UTC-based Julian Day)
func get_local_sidereal_time( jd_utc: float ) -> float :
	return clock.get_local_sidereal_time( jd_utc )

## Calculate moon's ecliptic coordinates (longitude, latitude)
func get_moon_position( jd_utc: float ) -> Dictionary :
	return clock.get_moon_position( jd_utc )

## Convert ecliptic coordinates to equatorial (Right Ascension, Declination)
func ecliptic_to_equatorial( ecl_lon: float, ecl_lat: float ) -> Dictionary :
	return clock.ecliptic_to_equatorial( ecl_lon, ecl_lat )

func _update_moon() -> void :
	if not is_instance_valid( moon ) or not is_instance_valid( sun ):
		return

	var moon_direction : Vector3 = clock.get_moon_direction()

	# Point the DirectionalLight3D
	if moon_direction.length() > 0.001 :
		var up_vector : Vector3 = Vector3.UP
		if abs( moon_direction.y ) > 0.99 :
			up_vector = Vector3.FORWARD
		moon.look_at( moon.global_position - moon_direction, up_vector )

	# Get realistic phase brightness using improved model
	var phase_brightness : float = clock.get_lunar_phase_brightness()

	# The same atmosphere as the sun: extinction and reddening on the horizon
	# (DaylightModel), so a rising moon is dim and orange, not full white at 8°.
	var my : float = moon_direction.y
	var direct : float = DaylightModel.direct_fraction( my )
	moon.light_color = DaylightModel.direct_color( my, sun_warmth )

	# Apply weather attenuation (clouds block moonlight too).
	var final_brightness : float = direct * phase_brightness * weather_light_factor
	var moon_e : float = final_brightness * moon_base_enegry * maxf( moon_light_boost, 0.0 )
	moon.light_energy = clampf(moon_e, 0.0, 64.0) if is_finite(moon_e) else 0.0

	# === DYNAMIC MOON SHADOWS ===
	# Enable shadows only when moon is bright enough and above horizon
	var moon_above_horizon : bool = moon_direction.y > 0.05
	var shadow_gate : float = moon_shadow_threshold if moon_light_boost <= 1.0 \
			else minf( moon_shadow_threshold, 0.15 )
	var bright_enough_for_shadows : bool = phase_brightness >= shadow_gate
	var clear_enough_for_shadows : bool = weather_light_factor > 0.5  # Not too cloudy
	# Moon shadows are invisible once the sun is up, but the cascade still costs a
	# full extra shadow pass — skip it in daylight (a real GPU saving at noon).
	var sun_up : bool = clock != null and clock.get_sun_direction().y > 0.0

	if moon_shadows_enabled and moon_above_horizon and bright_enough_for_shadows and clear_enough_for_shadows and not sun_up :
		moon.shadow_enabled = true
		# Shadow distance scales with brightness - fuller moon = longer shadows
		moon.directional_shadow_max_distance = moon_shadow_distance * _moon_shadow_quality_distance_scale * phase_brightness
		# NOTE: shadow_opacity is intentionally NOT set here. SolarUI's
		# _apply_smooth_weather_lighting() owns it exclusively (per-frame smoothed,
		# folding in this same phase_brightness via get_lunar_phase_brightness()).
		# This function used to hard-reset it every _ENV_UPDATE_INTERVAL (20 Hz)
		# while SolarUI's continuous lerp fought to pull it back toward its own
		# cloud-only target — the two competing writers sawtoothed the moon's
		# shadow darkness on a visible rhythm. The sun has no such fight (only
		# SolarUI ever touches sun.shadow_opacity), which is why only moon shadows
		# used to pulse.
	else :
		moon.shadow_enabled = false

# ==================== PLANETS UPDATE ====================

func _update_planets() -> void :
	if not is_instance_valid( environment ) or not is_instance_valid( planet_system ) :
		return
	
	# Check if planet_system has the required method
	if not planet_system.has_method( "get_shader_data" ) :
		return
	
	var shader_data : Dictionary = planet_system.get_shader_data()
	var directions : Array = shader_data.get( "directions", [] )
	var colors : Array = shader_data.get( "colors", [] )
	var sizes : Array = shader_data.get( "sizes", [] )
	var enabled : Array = shader_data.get( "enabled", [] )
	var glows : Array = shader_data.get( "glows", [] )
	var glow_colors : Array = shader_data.get( "glow_colors", [] )
	
	var sky_material : ShaderMaterial = environment.environment.sky.sky_material

	# Update each planet's shader parameters. Pushed every frame: names are
	# built once and a uniform is written only when its value moved (a sky
	# material write every frame kept the sky radiance dirty even when paused).
	for i in range( min( 5, directions.size() ) ) :
		var dir : Vector3 = directions[i]
		var dir_key : String = _PLANET_DIR_PARAMS[i]
		var last_dir : Variant = _sky_param_cache.get( dir_key ) if _sky_cache_valid( sky_material ) else null
		if not ( last_dir is Vector3 ) or ( last_dir as Vector3 ).distance_squared_to( dir ) > 1e-11 :
			_sky_set( sky_material, dir_key, dir )
		_sky_set( sky_material, _PLANET_COLOR_PARAMS[i], Vector3( colors[i].r, colors[i].g, colors[i].b ) )
		_sky_set( sky_material, _PLANET_SIZE_PARAMS[i], sizes[i] )
		_sky_set( sky_material, _PLANET_ENABLED_PARAMS[i], 1.0 if enabled[i] else 0.0 )
		_sky_set( sky_material, _PLANET_GLOW_PARAMS[i], glows[i] if i < glows.size() else 0.0 )
		if i < glow_colors.size() :
			_sky_set( sky_material, _PLANET_GLOW_COLOR_PARAMS[i], Vector3( glow_colors[i].r, glow_colors[i].g, glow_colors[i].b ) )


const _PLANET_DIR_PARAMS : Array[String] = [ "planet_direction_0", "planet_direction_1", "planet_direction_2", "planet_direction_3", "planet_direction_4" ]
const _PLANET_COLOR_PARAMS : Array[String] = [ "planet_color_0", "planet_color_1", "planet_color_2", "planet_color_3", "planet_color_4" ]
const _PLANET_SIZE_PARAMS : Array[String] = [ "planet_size_0", "planet_size_1", "planet_size_2", "planet_size_3", "planet_size_4" ]
const _PLANET_ENABLED_PARAMS : Array[String] = [ "planet_enabled_0", "planet_enabled_1", "planet_enabled_2", "planet_enabled_3", "planet_enabled_4" ]
const _PLANET_GLOW_PARAMS : Array[String] = [ "planet_glow_0", "planet_glow_1", "planet_glow_2", "planet_glow_3", "planet_glow_4" ]
const _PLANET_GLOW_COLOR_PARAMS : Array[String] = [ "planet_glow_color_0", "planet_glow_color_1", "planet_glow_color_2", "planet_glow_color_3", "planet_glow_color_4" ]

## Last value main.gd wrote to each sky uniform it owns (planets, the sizes /
## glow / horizon look), for the sky material it was written to. Only these
## writers go through it; another system writing the same names would not see
## its value re-sent (none does today).
var _sky_param_cache : Dictionary = {}
var _sky_param_mat_id : int = 0


func _sky_cache_valid( mat : Object ) -> bool :
	return mat != null and mat.get_instance_id() == _sky_param_mat_id


func _sky_set( mat : Object, param : String, value : Variant ) -> void :
	if mat == null :
		return
	var id := mat.get_instance_id()
	if id != _sky_param_mat_id :
		_sky_param_cache.clear()
		_sky_param_mat_id = id
	if _sky_param_cache.has( param ) and _sky_param_cache[param] == value :
		return
	_sky_param_cache[param] = value
	mat.set_shader_parameter( param, value )

# ==================== UTILITY FUNCTIONS ====================

func get_lunar_phase() -> float :
	return clock.get_lunar_phase()

func get_lunar_phase_name() -> String :
	return clock.get_lunar_phase_name()

## The wind as a drift vector in the cells' frame (x east, y south), m/s. `from_deg`
## is the meteorological FROM direction; an unknown value falls back to a gentle
## westerly (the deck's own default), an unknown speed to `fallback_speed`.
static func _cloud_wind_vec( from_deg: float, speed: float, fallback_speed: float ) -> Vector2 :
	var spd := speed if is_finite( speed ) else fallback_speed
	var from := from_deg if is_finite( from_deg ) else 270.0
	var to := deg_to_rad( from + 180.0 )
	return Vector2( sin( to ), -cos( to ) ) * maxf( spd, 0.0 )


## The clouds' motion over `dt` seconds with the clock running at `hours_per_s`: called
## every frame with the game's own, and by a video (export or preview) with the VIDEO's
## seconds and speed, whose held clock would otherwise leave every cloud standing still.
##   * each étage's wind eases toward its target, so a deck turns along a curve;
##   * the three drift slots integrate: real metres at 1x, above it the cosmetic rule (the
##     square root of the speed, capped), so a time-lapsed deck moves and never streaks past;
##   * the bearing the streaks and rolls lie along turns only as fast as the drift hides it
##     (a pattern that swings round the zenith reads as the sky being rotated);
##   * `cloud_evolve_km` slides the fine octaves of the noise over the coarse one: clouds
##     change shape as they travel instead of being carried past like a photograph;
##   * the cover, storm weight and cirrus amount of the sky ease (SolarUI sets them ten
##     times a second, and rain starts with a jump).
func advance_clouds( dt: float, hours_per_s: float ) -> void :
	if hours_per_s == 0.0 or not ( dt > 0.0 ) :
		return
	var vel_blend := 1.0 - exp( -dt * 0.2 )
	_current_cloud_vel = _current_cloud_vel.lerp( _target_cloud_vel, vel_blend )
	_current_cirrus_vel = _current_cirrus_vel.lerp( _target_cirrus_vel, vel_blend )
	# The old flat sky's scroll, in its own units, at most at the bar's Max.
	var cloud_ts := minf( hours_per_s, 2.0 )
	_cloud_uv_offset += _current_cloud_vel * dt * cloud_ts
	_cirrus_uv_offset += _current_cirrus_vel * dt * cloud_ts
	var rate := cloud_drift_rate( hours_per_s )
	var wind_blend := 1.0 - exp( -dt / CLOUD_WIND_TAU_S )
	_cloud_wind_low = _cloud_wind_low.lerp( _cloud_wind_low_target, wind_blend )
	_cloud_wind_high = _cloud_wind_high.lerp( _cloud_wind_high_target, wind_blend )
	_cloud_drift_m[0] += _cloud_wind_low * ( dt * rate )
	_cloud_drift_m[1] += ( _cloud_wind_low + _cloud_wind_high ) * ( 0.5 * dt * rate )
	_cloud_drift_m[2] += _cloud_wind_high * ( dt * rate )
	for i in 3 :
		var v := _cloud_drift_m[i]
		if absf( v.x ) > CLOUD_DRIFT_WRAP_M or absf( v.y ) > CLOUD_DRIFT_WRAP_M :
			if cloud_etage_cover[i] < 0.01 :
				_cloud_drift_m[i] = Vector2(
					fposmod( v.x + CLOUD_DRIFT_WRAP_M, 2.0 * CLOUD_DRIFT_WRAP_M ) - CLOUD_DRIFT_WRAP_M,
					fposmod( v.y + CLOUD_DRIFT_WRAP_M, 2.0 * CLOUD_DRIFT_WRAP_M ) - CLOUD_DRIFT_WRAP_M )
	if _current_cirrus_vel.length_squared() > 1e-12 :
		var want := atan2( _current_cirrus_vel.x, _current_cirrus_vel.y )
		var lim := deg_to_rad( CLOUD_TURN_DEG_S ) * rate * dt
		_cloud_pattern_ang = wrapf( _cloud_pattern_ang + clampf( angle_difference( _cloud_pattern_ang, want ), -lim, lim ), -PI, PI )
	_cloud_evolve_s += dt * SimFxRate.target_rate( hours_per_s, CLOUD_EVOLVE_RATE_CAP )
	var show := 1.0 - exp( -dt / CLOUD_SHOW_TAU_S )
	_sky_shown = _sky_shown.lerp( Vector3( clouds_cutoff, clouds_weight, cirrus_amount ), show )
	for k in _horizon_wx_target :
		var to := float( _horizon_wx_target[k] )
		var was := float( _horizon_wx_inputs.get( k, to ) )
		_horizon_wx_inputs[k] = lerpf( was, to, show ) if is_finite( was ) and is_finite( to ) else to


## How fast the decks travel on screen with the clock at `hours_per_s`, x their true wind.
static func cloud_drift_rate( hours_per_s: float ) -> float :
	return SimFxRate.target_rate( hours_per_s, CLOUD_DRIFT_RATE_CAP )


## The winds, the pattern's bearing and the sky's amounts as they are now, with no easing: the
## clock was moved (CloudSkyDriver says so), or this is the first sky.
func snap_cloud_wind() -> void :
	_current_cloud_vel = _target_cloud_vel
	_current_cirrus_vel = _target_cirrus_vel
	_cloud_wind_low = _cloud_wind_low_target
	_cloud_wind_high = _cloud_wind_high_target
	if _target_cirrus_vel.length_squared() > 1e-12 :
		_cloud_pattern_ang = atan2( _target_cirrus_vel.x, _target_cirrus_vel.y )
	_sky_shown = Vector3( clouds_cutoff, clouds_weight, cirrus_amount )
	_horizon_wx_inputs = _horizon_wx_target.duplicate()


## How far the drift has come since it was last written to the sky material (20 times a second),
## and the shapes' own clock, as GLOBAL uniforms: the sky moves every frame and its radiance is
## not marked dirty by it.
func _push_cloud_ahead() -> void :
	var lm := _cloud_drift_m[0] - _cloud_drift_sent[0]
	var mm := _cloud_drift_m[1] - _cloud_drift_sent[1]
	var a := Vector4( lm.x, lm.y, mm.x, mm.y )
	if a != _cloud_ahead_lm :
		_cloud_ahead_lm = a
		RenderingServer.global_shader_parameter_set( &"cloud_ahead_lm", a )
	var h := _cloud_drift_m[2] - _cloud_drift_sent[2]
	if h != _cloud_ahead_h :
		_cloud_ahead_h = h
		RenderingServer.global_shader_parameter_set( &"cloud_ahead_h", h )
	# There and back, so it never grows past what float32 noise coordinates can carry.
	var e := pingpong( _cloud_evolve_s * CLOUD_EVOLVE_MS * 0.001, CLOUD_EVOLVE_MAX_KM )
	if e != _cloud_evolve_km :
		_cloud_evolve_km = e
		RenderingServer.global_shader_parameter_set( &"cloud_evolve_km", e )


## Keeps the ground height under the player that the deck's heights start from.
func _step_cloud_ground( delta: float ) -> void :
	_cloud_ground_age_s += delta
	if player != null :
		var p := player.global_position
		var xz := Vector2( p.x, p.z )
		var moved := xz.distance_squared_to( _cloud_ground_xz ) > 40000.0
		if not _cloud_ground_known or moved or _cloud_ground_age_s > 5.0 :
			_refresh_cloud_ground( xz )


## One ground query for the cloud deck: the world y under (x, z) and its height
## above sea level (the loader's footing + the map's centre elevation, as the
## ESP probe does it; NAN when there is no loader).
func _refresh_cloud_ground( xz: Vector2 ) -> void :
	_cloud_ground_age_s = 0.0
	_cloud_ground_known = true
	_cloud_ground_xz = xz
	var gy := TerrainSurfaceQuery.ground_height_at( self, xz.x, xz.y )
	cloud_ground_y = gy if is_finite( gy ) else 0.0
	var loader := TerrainSurfaceQuery.find_terrain_loader( self )
	if loader != null and loader.has_method( "ground_height_at" ) :
		cloud_ground_asl_m = cloud_ground_y + float( loader.get( "_built_center_elev" ) )
	else :
		cloud_ground_asl_m = NAN


func _update_clouds() -> void :
	if not is_instance_valid( environment ) :
		return
	var mat := environment.environment.sky.sky_material
	# Eased by advance_clouds while time passes; while it stands still a change is an edit.
	if time_scale == 0.0 and not cloud_video :
		_sky_shown = Vector3( clouds_cutoff, clouds_weight, cirrus_amount )
	mat.set_shader_parameter( "clouds_cutoff", 1.0 if clear_sky_override else _sky_shown.x )
	mat.set_shader_parameter( "clouds_weight", 0.0 if clear_sky_override else _sky_shown.y )
	mat.set_shader_parameter( "cirrus_amount", 0.0 if clear_sky_override else _sky_shown.z )
	mat.set_shader_parameter( "rainbow_strength", rainbow_strength )
	var m := month
	var d := day
	var h := day_time
	var low_dir := WeatherService.wind_direction_deg_low( m, d, h, latitude )
	var high_dir := WeatherService.wind_direction_deg_high( m, d, h, latitude )
	var low_spd := WeatherService.wind_speed_ms_low( m, d, h )
	var high_spd := WeatherService.wind_speed_ms_high( m, d, h )
	var low_bear := WindMath.bearing_fraction( low_dir )
	var high_bear := WindMath.bearing_fraction( high_dir )
	
	var spd_scale := clampf( low_spd / 6.0, 0.6, 2.5 ) if is_finite( low_spd ) and not is_nan( low_spd ) else 1.0
	var cir_scale := clampf( high_spd / 8.0, 0.5, 2.0 ) if is_finite( high_spd ) and not is_nan( high_spd ) else 1.0
	
	var c_ang := low_bear * TAU
	var c_spd := CLOUDS_SPEED_BASE * spd_scale * 1.0
	_target_cloud_vel = Vector2( sin( c_ang ), cos( c_ang ) ) * c_spd
	
	var cir_ang := high_bear * TAU
	var cir_spd := CIRRUS_SPEED_BASE * cir_scale * 0.3
	_target_cirrus_vel = Vector2( sin( cir_ang ), cos( cir_ang ) ) * cir_spd
	
	_cloud_wind_low_target = _cloud_wind_vec( low_dir, low_spd, 4.0 )
	_cloud_wind_high_target = _cloud_wind_vec( high_dir, high_spd, 12.0 )
	mat.set_shader_parameter( "cloud_uv_offset", _cloud_uv_offset )
	# The deck's per-étage drift goes out on the same cadence (this runs from
	# the throttled _update), change-gated: a held clock re-sends nothing.
	# A COPY: packed arrays are shared by reference, and _sky_set keeps the
	# value it last sent to compare against (the live array would always
	# equal itself and never be sent again).
	_cloud_drift_sent = _cloud_drift_m.duplicate()
	_sky_set( mat, "cloud_layer_drift_m", _cloud_drift_sent )
	_push_cloud_ahead()
	mat.set_shader_parameter( "cirrus_uv_offset", _cirrus_uv_offset )
	mat.set_shader_parameter( "cirrus_direction", _cloud_pattern_ang / TAU )
	
	_sky_set( mat, "cloud_wave_tune", cloud_wave_tune() )
	# The old flat sky's mackerel waves, tied to the cloud speed
	var wave_freq = (10.0 + _current_cirrus_vel.length() * 5.0) * cirrus_wave_frequency_scale
	var wave_int = clampf(_current_cirrus_vel.length() * 0.25, 0.1, 0.7) * cirrus_wave_intensity_scale
	mat.set_shader_parameter( "cirrus_wave_frequency", wave_freq )
	mat.set_shader_parameter( "cirrus_wave_intensity", wave_int )


func _update_celestial_sizes() -> void :
	if is_instance_valid( environment ) :
		var _skym : ShaderMaterial = environment.environment.sky.sky_material
		_sky_set( _skym, "sun_size", sun_size )
		_sky_set( _skym, "moon_size", moon_size )
		_sky_set( _skym, "moon_glow", moon_glow )
		_sky_set( _skym, "sun_glow", sun_glow )
		_sky_set( _skym, "sun_glow_size", sun_glow_size )
		_sky_set( _skym, "sun_aureole", sun_aureole )
		_sky_set( _skym, "twilight_drama", twilight_drama )
		_sky_set( _skym, "twilight_length", twilight_length )
		_sky_set( _skym, "airglow_strength", airglow_strength )
		_sky_set( _skym, "airglow_color", airglow_color )
		_sky_set( _skym, "light_pollution", light_pollution )
		_sky_set( _skym, "light_pollution_color", light_pollution_color )
		_sky_set( _skym, "moon_sky_glow", moon_sky_glow )
		_sky_set( _skym, "horizon_height", sin( deg_to_rad( horizon_height_deg ) ) )
		_sky_set( _skym, "horizon_blur", sin( deg_to_rad( horizon_softness_deg ) ) )
		_push_horizon_band( _skym )
		var obs := float( _solar_eclipse.get( "obscuration", 0.0 ) )
		_sky_set( _skym, "eclipse_obscuration", obs )
		var tot := 1.0 if bool( _solar_eclipse.get( "is_total", false ) ) else 0.0
		_sky_set( _skym, "eclipse_totality", tot )

func _update_environment() -> void :
	if not is_instance_valid( environment ) or not is_instance_valid( sun ) :
		return

	var eclipse_obs := float( _solar_eclipse.get( "obscuration", 0.0 ) )
	var eclipse_total := bool( _solar_eclipse.get( "is_total", false ) )
	
	# Get sun direction to determine day/night
	var sun_direction = sun.to_global( Vector3( 0.0, 0.0, 1.0 ) ).normalized()
	var sun_height : float = sun_direction.y
	
	# Night amount (0 = full day, 1 = full night) and the skylight fraction, both
	# from DaylightModel so the ground (ambient, fog, glow) and the sky
	# (daylight_fraction in sky.gdshader) darken on ONE solar-depression curve:
	# exp(-0.25/° of depression) below the horizon, scaled by twilight_length.
	var sky_light : float = DaylightModel.sky_light( sun_height, twilight_length )
	_fog_sky_light = sky_light
	var night_amount : float = DaylightModel.night_amount( sun_height, twilight_length )
	# The crowd's glow sticks (crowd_figure / crowd_card / NpcSimpleFigure)
	# light up on the same curve the sky darkens on.
	if absf( night_amount - _npc_night_pushed ) > 0.004 :
		_npc_night_pushed = night_amount
		RenderingServer.global_shader_parameter_set( "npc_night", night_amount )
	
	# Vegetation's "the direct beam is gone" signal (kills the canopy's fake sun
	# highlights, darkens the albedo) follows the beam itself — 0 above ~5°, 1
	# by the horizon — instead of the old separate 4.6° step at sunset.
	var veg_night : float = DaylightModel.vegetation_night( sun_height )

	# Totality / deep partial eclipse: daylight collapses even with the sun above the horizon.
	if sun_height > 0.0 and eclipse_obs > 0.05 :
		var eclipse_night := eclipse_obs * ( 0.92 if eclipse_total else 0.55 )
		night_amount = maxf( night_amount, eclipse_night )
		veg_night = maxf( veg_night, eclipse_night )
		
	_vegetation_night_factor = veg_night
	if sun_direction.length_squared() > 1e-6 :
		_vegetation_sun_direction = sun_direction.normalized()
	_update_seasonal()
	
	# Sunset amount: broad indicator around dawn/dusk.
	var sunset_amount : float = clamp( 0.5 - abs( sun_height ), 0.0, 0.5 ) * 2.0
	# Golden-hour amount: narrower window close to horizon to avoid "pale/white"
	# haze hours before sunset.
	var golden_hour_amount : float = 1.0 - smoothstep( 0.08, 0.30, abs( sun_height ) )
	var twilight_amount : float = golden_hour_amount * ( 1.0 - night_amount * 0.7 )
	# Extra weighting while sun is still above the horizon (late afternoon to sunset).
	# This is where distant mountains were washing out too pale.
	var pre_sunset_amount : float = 0.0
	if sun_height > 0.0 :
		pre_sunset_amount = clampf(( 0.32 - sun_height ) / 0.30, 0.0, 1.0 )
	
	# === ATMOSPHERIC PERSPECTIVE ===
	# fog_aerial_perspective samples the sky shader's own rendered color per pixel
	# and blends it into distant geometry — essentially free since the sky is already
	# rendered.  Mountains naturally take on the sunset amber/grey-blue gradient without
	# any dedicated volumetric pass.
	#
	# Haze color: used for the exponential depth falloff curve.
	# Keep twilight haze predominantly cool/blue-grey so distant mountains shift darker/bluer.
	var day_haze    : Color = day_haze_color              # cool blue-grey, daytime (Settings → Environment)
	var sunset_haze_cool := Color( 0.43, 0.48, 0.60 )     # blue-grey dusk haze (mountain silhouette tone)
	var sunset_haze_warm := Color( 0.52, 0.38, 0.26 )     # subtle warm horizon tint
	var warm_mix : float = ( 1.0 - twilight_cool_bias ) * twilight_amount * 0.35
	var sunset_haze : Color = sunset_haze_cool.lerp( sunset_haze_warm, warm_mix )
	var night_haze  := Color( 0.02, 0.015, 0.04 )         # near-black at night
	var atmo_haze_color : Color = day_haze.lerp( sunset_haze, twilight_amount ).lerp( night_haze, night_amount )
	# The weather's say on the horizon: grey under cloud, whiter in damp air, thicker in rain.
	_horizon_wx = _horizon_for_weather( atmo_haze_color, twilight_amount, night_amount )
	atmo_haze_color = _horizon_wx[ "haze_color" ]
	environment.environment.fog_light_color = atmo_haze_color
	
	# Sun scatter: keep this moderate at twilight.
	# High values can over-brighten distant terrain into white bands.
	environment.environment.fog_sun_scatter = lerpf( 0.03, 0.12, twilight_amount ) * haze_sun_glow_mult
	
	# Density: higher than the original so closer mountains (~300 units) pick up haze,
	# but low enough that far mountains don't become fully sky-colored.
	# Peaks at sunset (Rayleigh scattering is stronger near the horizon at low sun).
	var base_density : float = 0.00030
	var sunset_boost : float = 0.00003 * twilight_amount
	var pre_sunset_reduction : float = pre_sunset_reduction_strength * pre_sunset_amount
	var night_reduction : float = 0.00016 * night_amount
	environment.environment.fog_density = clampf( base_density + sunset_boost - pre_sunset_reduction - night_reduction, 0.00008, 0.0010 ) * haze_density_mult * float( _horizon_wx.get( "density_mult", 1.0 ) )
	
	# Aerial perspective: how much the fog color is replaced by the sky shader's color.
	# Reduce this at twilight/night so mountains keep more of their own dark albedo.
	# Day: 0.62, Twilight: ~0.36, Night baseline: ~0.26.
	var aerial_amount : float = lerpf( 0.62, 0.36, twilight_amount )
	# Further reduce during pre-sunset hours to avoid bright/pale distant ridges.
	aerial_amount -= 0.06 * pre_sunset_amount
	aerial_amount = lerpf( aerial_amount, 0.26, night_amount )
	# Moonlit nights can lift aerial perspective slightly, but should stay dark.
	var moon_visibility : float = 0.0
	if is_instance_valid( moon ) :
		var moon_direction_for_fog = moon.to_global( Vector3( 0.0, 0.0, 1.0 ) ).normalized()
		var moon_above_horizon_for_fog : float = clamp( moon_direction_for_fog.y, 0.0, 1.0 )
		moon_visibility = moon_above_horizon_for_fog * get_lunar_phase_brightness()
	aerial_amount += night_amount * moon_visibility * 0.02
	aerial_amount = clampf( aerial_amount, 0.22, 0.62 )
	# Under a cloud deck the far ground takes the weather's airlight (the fog colour), not
	# the sky's own colour: that sky is the clear day's blue wherever the deck leaves a gap.
	aerial_amount *= 1.0 - 0.85 * float( _horizon_wx.get( "air", 0.0 ) )
	environment.environment.fog_aerial_perspective = clampf( aerial_amount * haze_aerial_mult, 0.0, 1.0 )
	
	# Extend fog depth end far enough that density alone governs the falloff curve
	# rather than a hard clamp at 2365 units (the scene file default) turning
	# everything beyond that distance into a pure sky-colored blob.
	environment.environment.fog_depth_end = 8000.0
	
	# Keep fog out of the sky itself (otherwise it muddies the sky shader output)
	environment.environment.fog_sky_affect = 0.0
	
	# No height fog — it creates colour artifacts on elevated distant geometry
	environment.environment.fog_height_density = 0.0
	
	# Always enabled; atmospheric perspective is never zero in real desert air
	environment.environment.fog_enabled = true
	environment.environment.volumetric_fog_enabled = volumetric_fog_user_enabled
	environment.environment.ambient_light_sky_contribution = ambient_sky_contribution
	# Exposure follows the light: eased in real time, so a cloud passing never pops.
	# A hazard's own darkness (smoke, dust) is meant: it is taken back out of what is compensated.
	var sun_e : float = sun.light_energy / maxf( _hazard_light_factor, 0.05 ) \
			if is_instance_valid( sun ) and sun.visible else 0.0
	var exp_target := ExposureAdapt.gain( sun_e, sun_height, sky_light, night_amount, exposure_follows_light )
	var exp_now_ms := Time.get_ticks_msec()
	var exp_dt := float( exp_now_ms - _exposure_adapt_ms ) * 0.001 if _exposure_adapt_ms > 0 else 1000.0
	_exposure_adapt_ms = exp_now_ms
	# A long gap (a load) or a jump of the clock takes the new value at once.
	var exp_hours : float = day_time
	var exp_jump : bool = absf( exp_hours - _exposure_adapt_hour ) > 0.25 \
			and absf( absf( exp_hours - _exposure_adapt_hour ) - 24.0 ) > 0.25
	_exposure_adapt_hour = exp_hours
	_exposure_adapt = exp_target if ( exp_dt > 2.0 or exp_jump ) \
			else ExposureAdapt.ease( _exposure_adapt, exp_target, exp_dt )
	_apply_tonemap_settings()
	
	# Calculate moon's ambient contribution based on phase, position, and weather
	var moon_ambient_contribution : float = 0.0
	if is_instance_valid( moon ) and night_amount > 0.1 :
		var moon_direction = moon.to_global( Vector3( 0.0, 0.0, 1.0 ) ).normalized()
		var moon_above_horizon : float = clamp( moon_direction.y, 0.0, 1.0 )
		var phase_brightness : float = get_lunar_phase_brightness()
		# Keep night scenes dark even under full moon; moonlight should lift contrast
		# subtly, not flatten silhouettes.
		moon_ambient_contribution = moon_above_horizon * phase_brightness * night_amount * weather_light_factor * 0.018
		moon_ambient_contribution = minf( moon_ambient_contribution, 0.008 )
	
	# Dynamic ambient light - brighter during day, dimmer at night but with moon contribution
	_last_moon_ambient = moon_ambient_contribution
	var day_ambient : float = 0.3
	var night_ambient : float = 0.003 + moon_ambient_contribution
	var ambient := lerpf( night_ambient, day_ambient, sky_light ) * ambient_energy_mult
	if eclipse_obs > 0.05 and sun_height > 0.0 :
		ambient *= lerpf( 1.0, 0.04 if eclipse_total else 0.18, eclipse_obs )
	environment.environment.ambient_light_energy = ambient
	_vegetation_ambient_energy = ambient
	_push_veg_sky_fill( sky_light )

	_update_glow( night_amount )

	# fog_amount export can boost haze further (e.g. dusty/smoky conditions)
	# The baseline atmospheric perspective above is always active.
	if fog_amount > 0.01:
		environment.environment.fog_density += fog_amount * 0.00015

	# Extreme weather is the LAST word on the atmosphere: everything above has
	# computed the clean-air look for this instant (night, twilight, eclipse,
	# the user fog knob), and a hazard is a modifier on that. One choke point,
	# so no existing branch above needs to know this subsystem exists.
	# The visual style (Settings → Lighting → Visual style) goes BEFORE it, so
	# a hazard still thickens the air the style has cleared.
	_apply_render_style_env()
	_apply_hazard_atmosphere( night_amount, sun_height )
	_last_night_amount = night_amount
	_base_env_ambient_energy = environment.environment.ambient_light_energy
	_sdfgi_env_mod_mult = clampf( _base_env_ambient_energy / maxf( ambient, 1e-4 ), 0.0, 4.0 ) if ambient > 1e-4 else 1.0
	# Volumetric fog AFTER the hazard pass: _apply_hazard_atmosphere refreshes
	# _hazard_vol, which this reads. Called before it, the dust wall always ran
	# one environment update behind the storm.
	_apply_advanced_rendering_toggles()
	_push_terrain_sky_ambient( night_amount )
	_push_horizon_color()


func _sample_camera_agl_m() -> float :
	var vp := get_viewport()
	if vp == null :
		return 1.7
	var cam := vp.get_camera_3d()
	if cam == null or not is_instance_valid( cam ) :
		return 1.7
	var p := cam.global_position
	var xz := Vector2( p.x, p.z )
	if is_nan( _sdfgi_ground_y ) or xz.distance_to( _sdfgi_ground_xz ) > 6.0 :
		_sdfgi_ground_y = TerrainSurfaceQuery.ground_height_at( self, p.x, p.z )
		_sdfgi_ground_xz = xz
	var gy := _sdfgi_ground_y if is_finite( _sdfgi_ground_y ) else 0.0
	return maxf( 0.0, p.y - gy )


func _update_sdfgi_state( _delta: float, _immediate: bool = false ) -> void :
	if not is_instance_valid( environment ) or environment.environment == null :
		return
	var env : Environment = environment.environment
	if not sdfgi_user_enabled or sdfgi_energy_mult <= 0.0 or _graph_soi_section_preview_active() or globe_mode_open() :
		if env.sdfgi_enabled :
			env.sdfgi_enabled = false
		env.sdfgi_energy = 0.0
		env.ambient_light_sky_contribution = ambient_sky_contribution
		if is_finite( _base_env_ambient_energy ) :
			env.ambient_light_energy = _base_env_ambient_energy
			_vegetation_ambient_energy = _base_env_ambient_energy
		_push_terrain_sky_ambient( _last_night_amount )
		return
	var prof := SdfgiPolicy.apply_cascade_profile( env, graphics_quality )
	var agl := _sample_camera_agl_m()
	_sdfgi_prev_agl_m = agl
	var gi_energy := SdfgiPolicy.calibrated_energy(
		_fog_sky_light,
		_last_moon_ambient,
		sdfgi_energy_mult,
		_sdfgi_env_mod_mult
	)
	# Match outside fallback (and survey-altitude landscape) to the SAME sky cubemap
	# irradiance as open ground inside the SDFGI cascade, so `mix(outside, sdfgi, blend)`
	# has zero brightness or hue step across the cascade boundary AND zero brightness
	# shift when SDFGI suspends above `suspend_agl_m`.
	var matched_amb := SdfgiPolicy.matched_sky_ambient_energy( gi_energy, _fog_sky_light )
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = matched_amb
	_vegetation_ambient_energy = matched_amb
	var want_on := SdfgiPolicy.should_enable_at_agl(
		agl,
		float( prof.get( "suspend_agl_m", 210.0 ) ),
		env.sdfgi_enabled
	)
	env.sdfgi_energy = gi_energy if want_on else 0.0
	if env.sdfgi_enabled != want_on :
		env.sdfgi_enabled = want_on
	_push_terrain_sky_ambient( _last_night_amount )


func _push_terrain_sky_ambient( night_amount: float ) -> void :
	if not is_instance_valid( environment ) or environment.environment == null :
		return
	var env : Environment = environment.environment
	var rgb := SdfgiPolicy.terrain_custom_ambient_color(
		env.ambient_light_energy,
		_fog_sky_light,
		night_amount,
		env.fog_light_color,
		env.ambient_light_sky_contribution,
		env.ambient_light_color
	)
	if rgb.distance_squared_to( _terrain_sky_ambient_pushed ) < 1e-7 :
		return
	_terrain_sky_ambient_pushed = rgb
	RenderingServer.global_shader_parameter_set( "terrain_sky_ambient", rgb )


## The sky below the horizon line. Matched to the FINAL haze colour (after the
## hazard pass) because that is what the fog paints distant ground: on a flat
## map the terrain's edge meets the sky there, and a different colour reads as
## a stripe between the two.
func _push_horizon_color() -> void :
	var m := _sky_material()
	if m == null :
		return
	var haze : Color = environment.environment.fog_light_color
	var c : Color = haze if horizon_match_haze else horizon_user_color
	m.set_shader_parameter( "horizon_color", c )
	# What distant cloud and the low sky fade into, and how far (0 = as on a clear day).
	_sky_set( m, "weather_air_color", haze )
	_sky_set( m, "weather_air", float( _horizon_wx.get( "air", 0.0 ) ) )
	_push_horizon_band( m )


## The haze band above the horizon line: the player's strength and height, made
## stronger and taller by thick or shaded air (HorizonModel).
func _push_horizon_band( m : Object ) -> void :
	var band := HorizonModel.band_strength( horizon_haze, float( _horizon_wx.get( "band_mult", 1.0 ) ) )
	var height_deg := minf( horizon_haze_height_deg * float( _horizon_wx.get( "band_height_mult", 1.0 ) ), 25.0 )
	_sky_set( m, "horizon_haze", band )
	_sky_set( m, "horizon_haze_height", sin( deg_to_rad( height_deg ) ) )


## HorizonModel for this instant: the clean-air haze of the hour, the cloud deck the
## sky is drawing (CloudSkyDriver's own values), and the weather's humidity and rain.
## Display only.
func _horizon_for_weather( clear_haze : Color, twilight_amount : float, night_amount : float ) -> Dictionary :
	var inp := {
		"clear_haze": clear_haze, "twilight": twilight_amount, "night": night_amount,
		"amount": horizon_weather, "deck": {}, "rh": NAN, "rain_mmh": 0.0,
	}
	if horizon_weather > 0.0 and not clear_sky_override :
		var drv := get_node_or_null( "CloudSky" )
		if drv != null and drv.has_method( "pushed_uniforms" ) :
			inp[ "deck" ] = drv.call( "pushed_uniforms" )
		var now_ms := Time.get_ticks_msec()
		var now_h := float( get_absolute_hours() )
		if now_ms - _horizon_wx_inputs_ms > 1000 or absf( now_h - _horizon_wx_inputs_h ) > 0.1 :
			_horizon_wx_inputs_ms = now_ms
			_horizon_wx_inputs_h = now_h
			var rh := WeatherService.humidity_pct( month, day, day_time )
			var rain := WeatherService.rain_rate_mmh( month, day, day_time )
			_horizon_wx_target = {
				"rh": rh / 100.0 if is_finite( rh ) else NAN,
				"rain_mmh": rain if is_finite( rain ) else 0.0,
			}
			# advance_clouds eases toward it while time passes.
			if _horizon_wx_inputs.is_empty() or ( time_scale == 0.0 and not cloud_video ) :
				_horizon_wx_inputs = _horizon_wx_target.duplicate()
		inp.merge( _horizon_wx_inputs, true )
		inp.merge( horizon_inputs_override, true )
	var m := _sky_material()
	if m != null :
		var under = m.get_shader_parameter( "clouds_bottom_color" )
		if under is Color :
			inp[ "under_color" ] = under
	return HorizonModel.resolve( inp )


## Single injection point for extreme weather. AtmosphereApplier does the maths
## (pure and selftest-pinned); this only writes the result onto the live nodes.
##
## Zero-severity is a genuine no-op: resolve() returns the base dictionary field
## for field, so a disabled or quiet hazard system leaves every value exactly as
## the code above set it.
func _apply_hazard_atmosphere( night_amount : float, sun_height : float ) -> void :
	# Extreme weather + the site's microclimate visual layer, combined.
	var hz := _combined_visual_hazard()
	if float( hz.get( "severity", 0.0 ) ) <= 0.005 :
		_hazard_light_factor = 1.0
		_hazard_vol = {}
		_hazard_exposure_offset = 0.0
		# Restoring these is not optional: the sun's tint and the sky's haze
		# uniform both persist, so a cleared hazard that skipped this would
		# leave the world permanently reddened. The light carries the
		# altitude colour × the hazard tint (see _update_sun).
		if _hazard_sun_tint != Color.WHITE :
			_hazard_sun_tint = Color.WHITE
			if is_instance_valid( sun ) :
				sun.light_color = _sun_clear_color
		if environment.environment.sky != null :
			var m = environment.environment.sky.sky_material
			if m != null :
				m.set_shader_parameter( "hazard_haze", 0.0 )
				m.set_shader_parameter( "hazard_veil", 0.0 )
				m.set_shader_parameter( "hazard_storm", 0.0 )
		return

	var env : Environment = environment.environment
	var base := {
		"fog_density": env.fog_density,
		"fog_depth_end": env.fog_depth_end,
		"fog_light_color": env.fog_light_color,
		"fog_aerial_perspective": env.fog_aerial_perspective,
		"fog_sun_scatter": env.fog_sun_scatter,
		"fog_sky_affect": env.fog_sky_affect,
		"ambient_energy": env.ambient_light_energy,
		"glow_intensity": env.glow_intensity,
		"glow_hdr_threshold": env.glow_hdr_threshold,
		"exposure_offset": 0.0,
	}
	var out := AtmosphereApplier.resolve( base, hz, night_amount, sun_height )

	env.fog_density            = float( out[ "fog_density" ] )
	env.fog_depth_end          = float( out[ "fog_depth_end" ] )
	env.fog_light_color        = out[ "fog_light_color" ]
	env.fog_aerial_perspective = float( out[ "fog_aerial_perspective" ] )
	env.fog_sun_scatter        = float( out[ "fog_sun_scatter" ] )
	env.fog_sky_affect         = float( out[ "fog_sky_affect" ] )
	env.ambient_light_energy   = float( out[ "ambient_energy" ] )
	env.glow_intensity         = float( out[ "glow_intensity" ] )
	env.glow_hdr_threshold     = float( out[ "glow_hdr_threshold" ] )

	# The hazard tint multiplies the sun's altitude colour (_update_sun owns the
	# write) and MUST be restored to white above when the hazard clears, or a
	# smoke event permanently reddens the world.
	_hazard_sun_tint = out[ "sun_tint" ]
	if is_instance_valid( sun ) :
		sun.light_color = _sun_clear_color * _hazard_sun_tint

	# The sky itself. Environment.fog_sky_affect can only blend the FOG colour
	# into the sky, and that same colour is simultaneously the terrain haze —
	# which under smoke must be dark while the sky must be luminous. So the sky
	# gets its own uniform, and this is why sky.gdshader carries a hazard block.
	if environment.environment.sky != null :
		var sky_mat = environment.environment.sky.sky_material
		if sky_mat != null :
			# The colour comes back already lifted to sky brightness (the sky is
			# scattered light and reads far brighter than the same aerosol over
			# shadowed ground) — AtmosphereApplier.lift_sky_color.
			var sh := AtmosphereApplier.sky_haze_for( hz, night_amount )
			var sc : Color = sh[ "haze_color" ]
			sky_mat.set_shader_parameter( "hazard_haze_color", Vector3( sc.r, sc.g, sc.b ) )
			sky_mat.set_shader_parameter( "hazard_haze", float( sh[ "haze_strength" ] ) )
			# Smoke takes the whole dome, a dust layer mostly the horizon.
			sky_mat.set_shader_parameter( "hazard_horizon_bias", float( sh[ "horizon_bias" ] ) )
			# The veil covers the sun, clouds and stars too (a dust whiteout).
			var vc : Color = sh[ "veil_color" ]
			sky_mat.set_shader_parameter( "hazard_veil_color", Vector3( vc.r, vc.g, vc.b ) )
			sky_mat.set_shader_parameter( "hazard_veil", float( sh[ "veil" ] ) )
			# A storm look darkens the low decks' undersides (WinterLook, look only).
			sky_mat.set_shader_parameter( "hazard_storm", float( WinterLook.of( hz ).get( "storm", 0.0 ) ) )

	# Handed to _update_sun / solar_ui rather than written here: solar_ui owns
	# weather_light_factor through a per-frame lerp and would fight a direct
	# write (main.gd:2392 documents that ownership).
	# A storm or snow sky's dim light (WinterLook, look only): held against what
	# the weather already dims the sun to, so a real overcast is not dimmed twice.
	_hazard_light_factor = float( out[ "sun_energy_mult" ] ) \
		* WinterLook.sun_factor( float( hz.get( "sun_look_ceiling", 1.0 ) ), weather_light_factor )
	_hazard_exposure_offset = float( out[ "exposure_offset" ] )
	# Volumetric fog is owned by _apply_advanced_rendering_toggles, which is
	# also reachable from the settings panel — so it reads this rather than
	# being written here, or toggling god-rays would erase the dust wall.
	_hazard_vol = AtmosphereApplier.volumetric_for( hz, sun_height )
	# Blowing snow is a FogVolume too: it needs the volumetric pass.
	if bool( _weather_look_tier.get( "drift", true ) ) :
		_hazard_vol = WinterLook.volumetric_with_drift( _hazard_vol,
			WinterLook.drift_layer( WinterLook.of( hz ) ) )

## Bloom / glow, driven by the same day->night signal as the rest of the
## environment.  This is the single post-process pass that turns the camp
## generator's emissive night-light MultiMesh into a field of coloured points
## visible from the air (the "Black Rock City from a drone" look) at a cost that
## is independent of how many markers exist.  It also gives the IBC tanks and the
## sun/moon discs a soft halo.
##
## Tuned to avoid the washed-out "dirty contacts" haze that earlier glow setups
## produced:
##   - glow_bloom = 0            : only HDR-bright pixels bloom, never the whole frame.
##   - SCREEN blend (not additive): brightens toward the source colour, no blowout.
##   - fine levels 1-4 only      : compact halos around lights, not a wide grey veil.
##   - HDR threshold ramps HIGH by day (only the very bright sun disc passes, so
##     daytime terrain never fuzzes) -> LOWER at night (so the colourful camp
##     markers and the IBC glow bloom).  Intensity ramps the same way.
func _update_glow( night_amount : float ) -> void :
	if not is_instance_valid( environment ) :
		return
	var env : Environment = environment.environment
	if env == null :
		return

	# Static, day/night-independent shape of the bloom (idempotent — cheap to set).
	env.glow_enabled = glow_user_enabled
	env.glow_normalized = true
	env.glow_bloom = 0.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.glow_mix = 0.02
	env.glow_strength = 0.85
	env.glow_hdr_scale = 2.0
	# Cap how hard a single very-bright pixel (the sun) can bloom, so its halo
	# stays a tasteful flare instead of a giant white smear.
	env.glow_hdr_luminance_cap = 8.0
	# Fine mips (1-4) give each light a compact bright core.  The wide mips (5-6)
	# are what produce the soft surrounding "glow" halo — but they are also what
	# create a full-screen hazy veil by day, so they are ramped in by night only.
	env.set( "glow_levels/1", 1.0 )
	env.set( "glow_levels/2", 1.0 )
	env.set( "glow_levels/3", 0.7 )
	env.set( "glow_levels/4", 0.4 )
	env.set( "glow_levels/5", lerpf( 0.0, 0.6, night_amount ) )
	env.set( "glow_levels/6", lerpf( 0.0, 0.25, night_amount ) )
	env.set( "glow_levels/7", 0.0 )

	# Day -> subtle (essentially just a small sun halo); night -> the camp lights,
	# IBC glow and moon bloom strongly into points of light.
	env.glow_intensity = lerpf( 0.30, 1.4, night_amount ) * glow_intensity_mult
	# Day -> high threshold (only the very bright sun disc passes, so mid-tone
	# terrain never blooms); night -> low so the saturated emissive markers
	# (cores up to ~14.0) bloom into coloured halos.
	env.glow_hdr_threshold = lerpf( 1.5, 0.6, night_amount )
	RenderStyle.apply_env( env, RenderStylePrefs.resolved(), "glow" )


## The environment half of the visual style (RenderStyle): multipliers on the
## values computed just above, so applying it again is harmless. Vegetation
## takes its ambient from _vegetation_ambient_energy, which follows too.
func _apply_render_style_env() -> void :
	var p := RenderStylePrefs.resolved()
	RenderStyle.apply_env( environment.environment, p, "env" )
	_vegetation_ambient_energy *= float( p.get( "ambient_mult", 1.0 ) )

## Get moon brightness based on phase using realistic non-linear scaling
## Based on the visible illuminated fraction and opposition surge effect
## Returns 0.0 at new moon, 1.0 at full moon
func get_lunar_phase_brightness() -> float :
	return clock.get_lunar_phase_brightness()


## Cached in _update_environment(); read by VegetationEnvironmentSync autoload.
func get_vegetation_night_factor() -> float :
	return _vegetation_night_factor


func get_vegetation_sun_direction() -> Vector3 :
	return _vegetation_sun_direction


## Shade fill for foliage (veg_lighting.gdshaderinc `veg_sky_fill`): the sky
## dome's light on leaves the sun does not reach, restored only for the share of
## the ambient the player has turned off (0 at the default multiplier of 1).
## Without it a crown of crossed cards - mostly in its own shadow - printed
## black under a low ambient while the self-lit SoI soil beside it read crisp.
const VEG_SHADE_FILL : float = 0.16
var _veg_sky_fill_pushed : float = -1.0

func _push_veg_sky_fill( sky_light : float ) -> void :
	var fill := VEG_SHADE_FILL * clampf( sky_light, 0.0, 1.0 ) \
			* ( 1.0 - clampf( ambient_energy_mult, 0.0, 1.0 ) )
	if absf( fill - _veg_sky_fill_pushed ) < 0.002 :
		return
	_veg_sky_fill_pushed = fill
	RenderingServer.global_shader_parameter_set( "veg_sky_fill", fill )

func get_vegetation_ambient_energy() -> float :
	return _vegetation_ambient_energy


## Recompute seasonal phenology + snow cover for the current clock date.
## Cheap phenology (pure math) plus a throttled-by-frequency snow estimate.
func _update_seasonal() -> void :
	var lat : float = latitude
	_season_signals = SeasonModel.season_signals( day_of_year, lat )
	if _weather_service_node == null or not is_instance_valid( _weather_service_node ) :
		_weather_service_node = get_node_or_null( "/root/WeatherService" )
	_snow_depth_m = SeasonModel.estimate_snow_depth_m(
		_weather_service_node, month, day, day_time, lat
	)
	_snow_amount = SeasonModel.snow_cover_from_depth( _snow_depth_m )
	_water_flow = WaterFlowModel.compute(
		_weather_service_node, month, day, day_time, _snow_depth_m
	)


## Seasonal phenology signals (leaf_coverage/autumn/bud/summer/winter), read by
## VegetationEnvironmentSync. Cached in _update_environment().
func get_season_signals() -> Dictionary :
	if not _climelapse_season_override.is_empty() :
		return _climelapse_season_override
	return _season_signals


func set_climelapse_season_override( sig: Dictionary ) -> void :
	_climelapse_season_override = sig.duplicate( true )


func clear_climelapse_season_override() -> void :
	_climelapse_season_override = {}


func has_climelapse_season_override() -> bool :
	return not _climelapse_season_override.is_empty()


## Weather-driven ground snow cover, 0..1. Read by VegetationEnvironmentSync and
## TerrainLoader to drive snow shaders.
func get_snow_amount() -> float :
	return _snow_amount


## Modelled snowpack depth on the ground in metres (Open-Meteo or degree-day fallback).
func get_snow_depth_m() -> float :
	return _snow_depth_m


## Weather-driven water-flow visuals (width/level/speed/churn/alpha).
func get_water_flow() -> Dictionary :
	return _water_flow


## Advance one calendar day and snap to that day's MEAN solar noon. The sun
## retraces its analemma over each year, and the year advances naturally from one
## to the next so every winter pulls that year's *real* historical weather (snow,
## etc.). Once we run past the newest complete-archive year we wrap back to the
## start of the recent historical window, cycling through distinct real years
## rather than replaying one.
##
## Holding a FIXED MEAN solar time (not apparent solar noon) is what makes the sun
## trace the figure-eight: the equation of time (up to ~±16 min ≈ ±4° of hour
## angle) then shows up as the sun's day-to-day east/west wander, while the
## declination drives the ±23.4° north/south swing. Snapping to apparent solar
## noon instead pins the hour angle to 0 and collapses the analemma to a vertical
## line — the bug this replaces.
func _step_analemma() -> void :
	for _day in analemma_days_per_frame :
		if not _advance_analemma_one_day() :
			break
	# Rebuild preview if the observer moved; trail playback owns the mesh otherwise.
	if not _analemma_using_trail :
		if not is_equal_approx( _analemma_path_lat, clock.latitude ) \
				or not is_equal_approx( _analemma_path_lon, clock.longitude ) \
				or not is_equal_approx( _analemma_path_offset_cached, analemma_diurnal_offset_min_per_day ) :
			_build_analemma_preview_mesh()
			_build_moon_preview_mesh()
			_build_planet_preview_meshes()
	# Planet trails are appended per day but re-meshed once per FRAME: five
	# planets × up to 7 days/frame × a 5000-point tube would otherwise dominate ∞.
	if _planet_trails_dirty :
		_planet_trails_dirty = false
		for pname in _planet_trails :
			_apply_planet_line_mesh( pname, _planet_trails[pname] )
	_position_analemma_path()


## Apply DST correction to standard local time for analemma.
func _apply_dst_correction_to_clock( c: CelestialClock, base_abs_h: float ) -> void :
	c.set_absolute_hours( base_abs_h )
	var is_dst := false
	if c.auto_dst :
		var st_mod : float = fmod( c.day_time + 24.0, 24.0 )
		var d1 := c._calculate_dst_for_date( c.year, c.month, c.day, st_mod )
		var d2 := c._calculate_dst_for_date( c.year, c.month, c.day, fmod( st_mod + 1.0, 24.0 ) )
		is_dst = d1 and d2
	elif c.manual_dst :
		is_dst = true
	
	if is_dst :
		c.set_absolute_hours( base_abs_h + 1.0 )


## Find moon transit hour for current day.
func _find_moon_transit_hour_for_current_day() -> float :
	var best_hour : float = 12.0
	var max_elevation : float = -999.0
	var tc := _analemma_throwaway_clock()
	tc.year = clock.year
	tc.month = clock.month
	tc.day = clock.day
	for h in range( 24 ) :
		tc.day_time = float( h )
		var pos : Dictionary = LunarPosition.get_position( tc.latitude, tc.longitude, tc.get_julian_day_utc() )
		var elev : float = float( pos.elevation_deg )
		if elev > max_elevation :
			max_elevation = elev
			best_hour = float( h )
	var start_h : float = maxf( 0.0, best_hour - 1.0 )
	var end_h : float = minf( 24.0, best_hour + 1.0 )
	for i in range( 11 ) :
		var h : float = start_h + ( end_h - start_h ) * float( i ) / 10.0
		tc.day_time = h
		var pos : Dictionary = LunarPosition.get_position( tc.latitude, tc.longitude, tc.get_julian_day_utc() )
		var elev : float = float( pos.elevation_deg )
		if elev > max_elevation :
			max_elevation = elev
			best_hour = h
	return best_hour


## Video export / preview: hand the analemma to an outside stepper. `body` 0 =
## the sun, 1 = the moon. Call BEFORE switching analemma_mode on (the clock
## claim does that): the lunar start time is read off the clock's day then.
## The first analemma_export_step(1) lands on the start day.
func analemma_export_begin( start_abs: float, body: int ) -> void :
	if _analemma_export_prev.is_empty() :
		_analemma_export_prev = { "type": analemma_type, "days": analemma_days_per_frame }
	analemma_external_step = true
	analemma_type = clampi( body, 0, 1 )
	clock.set_absolute_hours( floor( start_abs / 24.0 ) * 24.0 - 1.0 )
	if analemma_mode :
		_on_analemma_mode_changed( true )


## Advance `days` analemma days (one video frame) and draw the figure so far.
## Returns the instant the frame shows.
func analemma_export_step( days: int ) -> float :
	analemma_days_per_frame = clampi( days, 1, 7 )
	_step_analemma()
	return clock.get_absolute_hours()


func analemma_export_end() -> void :
	analemma_external_step = false
	if not _analemma_export_prev.is_empty() :
		analemma_type = int( _analemma_export_prev.get( "type", 0 ) )
		analemma_days_per_frame = int( _analemma_export_prev.get( "days", 1 ) )
	_analemma_export_prev = {}


## Advance one calendar day. Returns false when climelapse playback reached its
## Out point and motion should stop (analemma + playback are cleared).
func _advance_analemma_one_day() -> bool :
	var clim_rng := _climelapse_playback_range()
	var clim_play := not is_nan( clim_rng[0] )
	var start_year : int = clock.year
	var cur : float = clock.get_absolute_hours()
	if clim_play and cur >= clim_rng[1] - 0.01 :
		_stop_climelapse_analemma_at( clim_rng[1], clim_rng[0] )
		return false
		
	var next_time : float
	if analemma_type == 1 : # Lunar
		var mean_lunar_day_h : float = 24.0 * clock.moon_orbital_period / ( clock.moon_orbital_period - 1.0 )
		var drift_h : float = analemma_diurnal_offset_min_per_day / 60.0
		_analemma_session_day_index += 1
		next_time = _lunar_analemma_start_abs_hours + _analemma_session_day_index * ( mean_lunar_day_h + drift_h )
	else : # Solar
		var next_midnight : float = ( floor( cur / 24.0 ) + 1.0 ) * 24.0
		if clim_play and next_midnight > clim_rng[1] + 0.01 :
			_stop_climelapse_analemma_at( clim_rng[1], clim_rng[0] )
			return false
		next_time = next_midnight

	if analemma_type == 1 : # Lunar
		_apply_dst_correction_to_clock( clock, next_time )
	else :
		clock.set_absolute_hours( next_time )
	
	if clim_play :
		# Baked climelapse scrub: stay inside the rendered span — never wrap to 1940.
		if clock.get_absolute_hours() > clim_rng[1] + 0.01 :
			_stop_climelapse_analemma_at( clim_rng[1], clim_rng[0] )
			return false
	elif not analemma_external_step :
		# Wrap only when we *cross* past the top of the archive window (Dec 31 → Jan 1
		# of year bounds.y + 1). Playheads already above bounds.y (e.g. current calendar
		# year) must not snap to 1940 on the first ∞ step.
		var bounds : Vector2i = _analemma_year_bounds()
		if start_year <= bounds.y and clock.year > bounds.y and not _analemma_world_is_lived_in() :
			var abs_before : float = clock.get_absolute_hours()
			clock.year = bounds.x
			clock.month = 1
			clock.day = 1
			var abs_after : float = clock.get_absolute_hours()
			if analemma_type == 1 :
				_lunar_analemma_start_abs_hours += ( abs_after - abs_before )
				
	# When the calendar year changed, force WeatherService to refetch that year's
	# archive right away so snow/weather match the new year without poll lag.
	if clock.year != start_year :
		_notify_weather_year_changed()
		
	# Fixed mean solar noon (+ optional diurnal drift) traces the analemma; drift ≠ 0
	# adds a time-of-day wander that turns the figure-eight into a corkscrew.
	if not _analemma_using_trail :
		_analemma_using_trail = true
		_analemma_trail.clear()
		_moon_trail.clear()
		_planet_trails.clear()
		_clear_ghost_moons()
		_moon_ghosts_trail.clear()
		_ensure_analemma_path()
		_ensure_moon_path()
		_ensure_planet_paths()

	if analemma_type == 0 : # Solar
		var sample_mean : float = analemma_mean_solar_hours_for_day( _analemma_session_day_index )
		clock.day_time = clock.mean_solar_time_to_clock_time( sample_mean )
		_analemma_session_day_index += 1
		
	_append_analemma_trail_point()
	_force_planet_update()
	_update()
	return true


func _climelapse_playback_range() -> PackedFloat64Array :
	var loader := get_node_or_null( "TerrainLoader" )
	if loader == null or not loader.has_method( "is_climelapse_playback" ) \
			or not bool( loader.call( "is_climelapse_playback" ) ) :
		return PackedFloat64Array( [ NAN, NAN ] )
	if not loader.has_method( "get_climelapse_range_abs" ) :
		return PackedFloat64Array( [ NAN, NAN ] )
	return loader.call( "get_climelapse_range_abs" )


func _stop_climelapse_analemma_at( end_abs: float, _start_abs: float ) -> void :
	clock.set_absolute_hours( end_abs )
	var idx : int = maxi( 0, _analemma_session_day_index - 1 )
	if analemma_type == 0 :
		clock.day_time = clock.mean_solar_time_to_clock_time(
			analemma_mean_solar_hours_for_day( idx ) )
	var loader := get_node_or_null( "TerrainLoader" )
	if loader != null and loader.has_method( "set_climelapse_playback" ) :
		loader.call( "set_climelapse_playback", false )
	analemma_mode = false
	_force_planet_update()
	_update()

# ==================== ANALEMMA GUIDE PATH ====================

## Show/hide the analemma guides when ∞ mode toggles.
func _on_analemma_mode_changed( active: bool ) -> void :
	if Engine.is_editor_hint() or not is_inside_tree() :
		return
	if active :
		_analemma_session_day_index = 0
		_analemma_using_trail = false
		_analemma_trail.clear()
		_moon_trail.clear()
		_planet_trails.clear()
		_clear_ghost_moons()
		_moon_ghosts_trail.clear()
		if analemma_type == 1 :
			var transit_h : float = _find_moon_transit_hour_for_current_day()
			clock.day_time = transit_h
			_lunar_analemma_start_abs_hours = clock.get_absolute_hours()
		_ensure_analemma_path()
		_ensure_moon_path()
		_ensure_planet_paths()
		_build_analemma_preview_mesh()
		_build_moon_preview_mesh()
		_build_planet_preview_meshes()
		_update_analemma_paths_visibility()
		_position_analemma_path()
	else :
		_update_analemma_paths_visibility()
		_analemma_using_trail = false
		_clear_ghost_moons()
		_moon_ghosts_trail.clear()

## Create the path node + material once.
func _ensure_analemma_path() -> void :
	if Engine.is_editor_hint() or not is_inside_tree() :
		return
	if not is_instance_valid( _analemma_path ) :
		_analemma_path = MeshInstance3D.new()
		_analemma_path.name = "SunAnalemmaPath"
		_analemma_path.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_analemma_path.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_analemma_path.visible = analemma_mode and show_sun_path
		add_child( _analemma_path )
	if _analemma_path_mat == null :
		_analemma_path_mat = StandardMaterial3D.new()
		_analemma_path_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_analemma_path_mat.disable_receive_shadows = true
		_analemma_path.material_override = _analemma_path_mat
	_analemma_path_mat.albedo_color = analemma_solar_color

func _ensure_moon_path() -> void :
	if Engine.is_editor_hint() or not is_inside_tree() :
		return
	if not is_instance_valid( _moon_path ) :
		_moon_path = MeshInstance3D.new()
		_moon_path.name = "MoonAnalemmaPath"
		_moon_path.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_moon_path.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_moon_path.visible = analemma_mode and show_moon_path
		add_child( _moon_path )
	if _moon_path_mat == null :
		_moon_path_mat = StandardMaterial3D.new()
		_moon_path_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_moon_path_mat.disable_receive_shadows = true
		_moon_path.material_override = _moon_path_mat
	_moon_path_mat.albedo_color = analemma_lunar_color
	if not is_instance_valid( _moon_ghosts_container ) :
		_moon_ghosts_container = Node3D.new()
		_moon_ghosts_container.name = "MoonGhostsContainer"
		_moon_ghosts_container.visible = analemma_mode and show_moon_path
		add_child( _moon_ghosts_container )

func _update_analemma_paths_visibility() -> void :
	if is_instance_valid( _analemma_path ) :
		_analemma_path.visible = analemma_mode and show_sun_path
	if is_instance_valid( _moon_path ) :
		_moon_path.visible = analemma_mode and show_moon_path
	if is_instance_valid( _moon_ghosts_container ) :
		_moon_ghosts_container.visible = analemma_mode and show_moon_path
	for pname in _planet_paths :
		var node : MeshInstance3D = _planet_paths[pname]
		if is_instance_valid( node ) :
			node.visible = analemma_mode and show_planet_paths and _planet_path_enabled( pname )

func _ensure_ghost_shader() -> void :
	if _ghost_shader == null :
		_ghost_shader = Shader.new()
		_ghost_shader.code = "shader_type spatial;\nrender_mode unshaded;\nuniform vec3 sun_dir_world;\nuniform float alpha : hint_range(0.0, 1.0) = 0.5;\nuniform vec3 moon_color : source_color = vec3(0.7, 0.85, 1.0);\nvoid fragment() {\n\tvec3 world_normal = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);\n\tfloat n_dot_l = dot(world_normal, sun_dir_world);\n\tfloat phase = smoothstep(-0.05, 0.05, n_dot_l);\n\tALBEDO = moon_color;\n\tALPHA = alpha * phase;\n}"

func _create_ghost_moon( local_pos: Vector3, sun_dir: Vector3, alpha: float ) -> MeshInstance3D :
	_ensure_ghost_shader()
	if not is_instance_valid( _moon_ghosts_container ) :
		_ensure_moon_path()
	if not is_instance_valid( _moon_ghosts_container ) :
		return null
	var ghost := MeshInstance3D.new()
	ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ghost.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	
	var sphere := SphereMesh.new()
	var radius : float = ANALEMMA_PATH_RADIUS * moon_size
	sphere.radius = radius
	sphere.height = radius * 2.0
	ghost.mesh = sphere
	
	var mat := ShaderMaterial.new()
	mat.shader = _ghost_shader
	mat.set_shader_parameter( "sun_dir_world", sun_dir )
	mat.set_shader_parameter( "alpha", alpha )
	mat.set_shader_parameter( "moon_color", Color( 0.7, 0.85, 1.0 ) )
	ghost.material_override = mat
	
	_moon_ghosts_container.add_child( ghost )
	ghost.position = local_pos
	return ghost

func _clear_ghost_moons() -> void :
	if is_instance_valid( _moon_ghosts_container ) :
		for child in _moon_ghosts_container.get_children() :
			child.queue_free()

## Full-year preview curve (before ∞ playback starts, or when offset changes while paused).
func _build_analemma_preview_mesh() -> void :
	if not is_instance_valid( _analemma_path ) :
		return
	_ensure_analemma_path()
	var tc := _analemma_throwaway_clock()
	var days : int = 365
	if tc._is_leap_year( tc.year ) :
		days = 366
	var verts := PackedVector3Array()
	verts.resize( days + 1 )
	for i in range( days + 1 ) :
		var doy : int = ( i % days ) + 1
		_set_clock_to_doy( tc, doy )
		tc.day_time = tc.mean_solar_time_to_clock_time(
			analemma_mean_solar_hours_for_day( i ) )
		verts[i] = tc.get_sun_direction() * ANALEMMA_PATH_RADIUS
	_apply_analemma_line_mesh( verts )
	_analemma_path_lat = clock.latitude
	_analemma_path_lon = clock.longitude
	_analemma_path_offset_cached = analemma_diurnal_offset_min_per_day

func _build_moon_preview_mesh() -> void :
	if not is_instance_valid( _moon_path ) :
		return
	_ensure_moon_path()
	_clear_ghost_moons()
	var tc := _analemma_throwaway_clock()
	var start_hour : float = _find_moon_transit_hour_for_current_day()
	var start_abs : float = tc.get_absolute_hours() - tc.day_time + start_hour
	var mean_lunar_day_h : float = 24.0 * tc.moon_orbital_period / ( tc.moon_orbital_period - 1.0 )
	var verts := PackedVector3Array()
	verts.resize( 31 )
	for i in range( 31 ) :
		var abs_h : float = start_abs + float( i ) * mean_lunar_day_h
		_apply_dst_correction_to_clock( tc, abs_h )
		var moon_dir : Vector3 = tc.get_moon_direction()
		verts[i] = moon_dir * ANALEMMA_PATH_RADIUS
		if show_moon_path :
			_create_ghost_moon( verts[i], tc.get_sun_direction(), 0.4 )
	_apply_moon_line_mesh( verts )

func _append_analemma_trail_point() -> void :
	if show_sun_path :
		_analemma_trail.append( clock.get_sun_direction() * ANALEMMA_PATH_RADIUS )
		if _analemma_trail.size() > ANALEMMA_TRAIL_MAX_POINTS :
			_analemma_trail = _analemma_trail.slice( _analemma_trail.size() - ANALEMMA_TRAIL_MAX_POINTS )
		_apply_analemma_line_mesh( _analemma_trail )
	if show_moon_path :
		var local_pos : Vector3 = clock.get_moon_direction() * ANALEMMA_PATH_RADIUS
		_moon_trail.append( local_pos )
		if _moon_trail.size() > ANALEMMA_TRAIL_MAX_POINTS :
			_moon_trail = _moon_trail.slice( _moon_trail.size() - ANALEMMA_TRAIL_MAX_POINTS )
		_apply_moon_line_mesh( _moon_trail )
		
		# Instantiate a new live trail ghost
		_ensure_moon_path()
		var new_ghost := _create_ghost_moon( local_pos, clock.get_sun_direction(), 0.8 )
		if new_ghost != null :
			_moon_ghosts_trail.append( new_ghost )
			
		# Limit trail ghosts to the last 60 steps
		const MAX_GHOSTS : int = 60
		if _moon_ghosts_trail.size() > MAX_GHOSTS :
			var old_ghost = _moon_ghosts_trail.pop_front()
			if is_instance_valid( old_ghost ) :
				old_ghost.queue_free()
				
		# Update opacity based on age
		for idx in range( _moon_ghosts_trail.size() ) :
			var ghost = _moon_ghosts_trail[idx]
			if is_instance_valid( ghost ) :
				var age : int = _moon_ghosts_trail.size() - 1 - idx
				var fade_alpha : float = 0.8 * ( 1.0 - float( age ) / float( MAX_GHOSTS ) )
				if ghost.material_override is ShaderMaterial :
					ghost.material_override.set_shader_parameter( "alpha", fade_alpha )
	if show_planet_paths :
		var pts : Dictionary = _planet_points_for_clock( clock )
		for pname in pts :
			var trail : PackedVector3Array = _planet_trails.get( pname, PackedVector3Array() )
			trail.append( pts[pname] as Vector3 )
			if trail.size() > ANALEMMA_TRAIL_MAX_POINTS :
				trail = trail.slice( trail.size() - ANALEMMA_TRAIL_MAX_POINTS )
			_planet_trails[pname] = trail
		_planet_trails_dirty = true

# ==================== PLANET PATHS (analemma mode) ====================

## Planet names PlanetSystem knows, or [] on a scene without one.
func _planet_path_names() -> Array :
	if not is_instance_valid( planet_system ) :
		return []
	var names : Variant = planet_system.get( "PLANET_NAMES" )
	return names if names is Array else []

## A planet disabled in PlanetSystem (Settings → Stars & Planets) gets no path either.
func _planet_path_enabled( pname: String ) -> bool :
	if not is_instance_valid( planet_system ) :
		return false
	var on : Variant = planet_system.get( pname + "_enabled" )
	return on == null or bool( on )

## Path vertex for every planet at clock `c`'s instant, in the active frame's
## coordinates, through the SAME solve PlanetSystem uses for the sky dots.
##   SKY   — the world (horizon-frame) direction × radius.
##   STARS — the equatorial unit vector (x → RA 0h, y → RA 6h, z → NCP) ×
##           radius; StarSkyMath.equatorial_to_world_basis() turns it onto the live sky.
func _planet_points_for_clock( c: CelestialClock ) -> Dictionary :
	var out : Dictionary = {}
	if not is_instance_valid( planet_system ) \
			or not planet_system.has_method( "calculate_planet_position" ) :
		return out
	var jd : float = c.get_julian_day_utc()
	var lst : float = c.get_local_sidereal_time( jd )
	for pname in _planet_path_names() :
		var res : Dictionary = planet_system.call( "calculate_planet_position", pname, jd, lst, c.latitude )
		if planet_path_frame == PlanetPathFrame.STARS :
			out[pname] = StarSkyMath.equatorial_vector( float( res.get( "ra", 0.0 ) ),
				float( res.get( "dec", 0.0 ) ) ) * ANALEMMA_PATH_RADIUS
		else :
			out[pname] = ( res.get( "direction", Vector3.UP ) as Vector3 ) * ANALEMMA_PATH_RADIUS
	return out


## Create one path node (+ name tag) per planet, coloured from PlanetSystem.
func _ensure_planet_paths() -> void :
	if Engine.is_editor_hint() or not is_inside_tree() :
		return
	for pname in _planet_path_names() :
		var node : MeshInstance3D = _planet_paths.get( pname )
		if not is_instance_valid( node ) :
			node = MeshInstance3D.new()
			node.name = "PlanetAnalemmaPath_" + str( pname )
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			var mat := StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.disable_receive_shadows = true
			node.material_override = mat
			var tag := Label3D.new()
			tag.name = "Tag"
			tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			tag.fixed_size = true
			tag.no_depth_test = true
			tag.pixel_size = 0.0012
			tag.font_size = 22
			tag.outline_size = 6
			tag.offset = Vector2( 0.0, 14.0 )
			var titles : Variant = planet_system.get( "PLANET_TITLES" )
			tag.text = str( ( titles as Dictionary ).get( pname, pname ) ) if titles is Dictionary else str( pname )
			node.add_child( tag )
			add_child( node )
			_planet_paths[pname] = node
		var col : Variant = planet_system.get( str( pname ) + "_color" )
		var c : Color = col if col is Color else Color.WHITE
		( node.material_override as StandardMaterial3D ).albedo_color = c
		( node.get_node( "Tag" ) as Label3D ).modulate = c
		node.visible = analemma_mode and show_planet_paths and _planet_path_enabled( pname )

## Preview curves before ∞ playback starts: the same sample instants as the sun
## preview (a year of mean solar noons) or, in Lunar mode, the moon preview's
## 30 lunar days — so each planet's curve lines up point-for-point with the
## body it is being compared against.
func _build_planet_preview_meshes() -> void :
	if not show_planet_paths or not analemma_mode :
		return
	_ensure_planet_paths()
	if _planet_paths.is_empty() :
		return
	var tc := _analemma_throwaway_clock()
	var per : Dictionary = {}
	for pname in _planet_paths :
		per[pname] = PackedVector3Array()
	var tag_index : int = 0
	if planet_path_frame == PlanetPathFrame.STARS :
		# Against the stars the time of day barely matters (a planet moves at
		# most ~2°/day across them), so sample daily at the CURRENT clock time,
		# centred on today, long enough to hold a retrograde loop of every planet.
		var now_abs : float = clock.get_absolute_hours()
		var half : int = PLANET_STAR_PREVIEW_HALF_DAYS
		for k in range( -half, half + 1 ) :
			tc.set_absolute_hours( now_abs + float( k ) * 24.0 )
			_append_planet_samples( per, tc )
		tag_index = half
	elif analemma_type == 1 :
		var start_hour : float = _find_moon_transit_hour_for_current_day()
		var start_abs : float = tc.get_absolute_hours() - tc.day_time + start_hour
		var mean_lunar_day_h : float = 24.0 * tc.moon_orbital_period / ( tc.moon_orbital_period - 1.0 )
		for i in range( 31 ) :
			_apply_dst_correction_to_clock( tc, start_abs + float( i ) * mean_lunar_day_h )
			_append_planet_samples( per, tc )
	else :
		var days : int = 366 if tc._is_leap_year( tc.year ) else 365
		var today_doy : int = clock.day
		for m in range( 1, clock.month ) :
			today_doy += clock.get_days_in_month( m, clock.year )
		tag_index = clampi( today_doy - 1, 0, days )
		for i in range( days + 1 ) :
			_set_clock_to_doy( tc, ( i % days ) + 1 )
			tc.day_time = tc.mean_solar_time_to_clock_time(
				analemma_mean_solar_hours_for_day( i ) )
			_append_planet_samples( per, tc )
	for pname in per :
		_apply_planet_line_mesh( pname, per[pname], tag_index )

func _append_planet_samples( per: Dictionary, c: CelestialClock ) -> void :
	var pts : Dictionary = _planet_points_for_clock( c )
	for pname in per :
		if pts.has( pname ) :
			# Packed arrays are value types: append to a local and store it back.
			var verts : PackedVector3Array = per[pname]
			verts.append( pts[pname] as Vector3 )
			per[pname] = verts

## Re-mesh one planet's path and park its name tag on vertex `tag_index`
## (-1 = the newest trail point, i.e. where the planet is now).
func _apply_planet_line_mesh( pname: String, verts: PackedVector3Array, tag_index: int = -1 ) -> void :
	var node : MeshInstance3D = _planet_paths.get( pname )
	if not is_instance_valid( node ) or verts.size() < 2 :
		return
	node.mesh = _build_tube_mesh( verts, analemma_path_thickness )
	var tag := node.get_node_or_null( "Tag" ) as Label3D
	if tag != null :
		var idx : int = verts.size() - 1 if tag_index < 0 else mini( tag_index, verts.size() - 1 )
		tag.position = verts[idx]

func _build_tube_mesh( verts: PackedVector3Array, thickness: float ) -> ArrayMesh :
	var mesh := ArrayMesh.new()
	if verts.size() < 2 : return mesh
	
	if thickness <= 1.0:
		var arrays : Array = []
		arrays.resize( Mesh.ARRAY_MAX )
		arrays[Mesh.ARRAY_VERTEX] = verts
		mesh.add_surface_from_arrays( Mesh.PRIMITIVE_LINE_STRIP, arrays )
		return mesh
		
	var out_verts := PackedVector3Array()
	var out_indices := PackedInt32Array()
	var segments := 4
	for i in verts.size() :
		var p = verts[i]
		var forward : Vector3
		if i < verts.size() - 1 :
			forward = ( verts[i+1] - p ).normalized()
		else :
			forward = ( p - verts[i-1] ).normalized()
			
		var up := Vector3.UP
		if abs( forward.y ) > 0.99 :
			up = Vector3.RIGHT
		var right = forward.cross( up ).normalized()
		up = right.cross( forward ).normalized()
		
		for s in segments :
			var angle = ( float( s ) / segments ) * TAU
			var offset = ( right * cos( angle ) + up * sin( angle ) ) * thickness
			out_verts.append( p + offset )
			
		if i > 0 :
			var curr = i * segments
			var prev = ( i - 1 ) * segments
			for s in segments :
				var next_s = ( s + 1 ) % segments
				out_indices.append( prev + s )
				out_indices.append( curr + s )
				out_indices.append( curr + next_s )
				
				out_indices.append( prev + s )
				out_indices.append( curr + next_s )
				out_indices.append( prev + next_s )
				
	var arr := []
	arr.resize( Mesh.ARRAY_MAX )
	arr[Mesh.ARRAY_VERTEX] = out_verts
	arr[Mesh.ARRAY_INDEX] = out_indices
	mesh.add_surface_from_arrays( Mesh.PRIMITIVE_TRIANGLES, arr )
	return mesh

func _apply_analemma_line_mesh( verts: PackedVector3Array ) -> void :
	if not is_instance_valid( _analemma_path ) or verts.size() < 2 :
		return
	_analemma_path.mesh = _build_tube_mesh( verts, analemma_path_thickness )

func _apply_moon_line_mesh( verts: PackedVector3Array ) -> void :
	if not is_instance_valid( _moon_path ) or verts.size() < 2 :
		return
	_moon_path.mesh = _build_tube_mesh( verts, analemma_path_thickness )

func _analemma_throwaway_clock() -> CelestialClock :
	var tc := CelestialClock.new()
	tc.latitude = clock.latitude
	tc.longitude = clock.longitude
	tc.planet_axial_tilt = clock.planet_axial_tilt
	tc.auto_dst = clock.auto_dst
	tc.manual_dst = clock.manual_dst
	tc.year = clock.year
	return tc

## Legacy name kept for call sites — rebuilds preview or refreshes lat/lon cache.
func _build_analemma_mesh() -> void :
	_build_analemma_preview_mesh()
	_build_moon_preview_mesh()
	_build_planet_preview_meshes()

## Set a clock's month/day from a 1-based day-of-year (uses the clock's own
## month-length rules so leap years are handled).
func _set_clock_to_doy( c: CelestialClock, doy: int ) -> void :
	var m : int = 1
	var d : int = doy
	while m < 12 :
		var dim : int = c.get_days_in_month( m, c.year )
		if d <= dim :
			break
		d -= dim
		m += 1
	c.month = m
	c.day = clampi( d, 1, c.get_days_in_month( m, c.year ) )

## Pin the guide's origin to the active camera so its direction-based vertices sit
## on the sky dome regardless of where the player walks.
func _position_analemma_path() -> void :
	var vp := get_viewport()
	if vp == null :
		return
	var cam := vp.get_camera_3d()
	if cam != null :
		if is_instance_valid( _analemma_path ) :
			_analemma_path.global_position = cam.global_position
		if is_instance_valid( _moon_path ) :
			_moon_path.global_position = cam.global_position
		if is_instance_valid( _moon_ghosts_container ) :
			_moon_ghosts_container.global_position = cam.global_position
		# STARS-frame paths turn with the sky every frame (live sidereal time),
		# so they stay glued to the star field however the clock moves.
		var sky_basis := Basis.IDENTITY
		if planet_path_frame == PlanetPathFrame.STARS and not _planet_paths.is_empty() :
			sky_basis = StarSkyMath.equatorial_to_world_basis(
				clock.get_local_sidereal_time( clock.get_julian_day_utc() ), clock.latitude )
		for pname in _planet_paths :
			var node : MeshInstance3D = _planet_paths[pname]
			if is_instance_valid( node ) :
				node.global_transform = Transform3D( sky_basis, cam.global_position )

## A world whose site has been built or whose village has started is not
## wrapped back to 1940 by analemma mode: to the deploy schedule that is a
## scrub back, which strikes the whole site, and the village would stop. The
## clock runs on into years with generated weather instead.
func _analemma_world_is_lived_in() -> bool :
	if _village != null and is_instance_valid( _village ) and _village.call( "active" ) :
		return true
	var sgv : Node = ServiceLocator.graph()
	if sgv != null and sgv.has_method( "site_deploy" ) :
		var dir : Object = sgv.call( "site_deploy" )
		if dir != null and dir.has_method( "any_fired" ) and bool( dir.call( "any_fired" ) ) :
			return true
	return false

## Inclusive [min, max] sim-year range the ∞ analemma view cycles through: the
## full weather archive, from 1940 (the ERA5 archive start) up to the newest
## complete year — extended FORWARD through any generated future weather so the
## analemma also scrubs the projected years with their synthesized weather
## (snow/cloud/temperature) instead of stopping at real history.
func _analemma_year_bounds() -> Vector2i :
	var hi : int = int( Time.get_date_dict_from_system().year )
	hi = maxi( hi, clock.year )
	if _weather_service_node == null or not is_instance_valid( _weather_service_node ) :
		_weather_service_node = get_node_or_null( "/root/WeatherService" )
	if _weather_service_node != null and _weather_service_node.has_method( "generated_years" ) :
		for y_v in _weather_service_node.call( "generated_years" ) :
			hi = maxi( hi, int( y_v ) )
	var lo : int = mini( ANALEMMA_ARCHIVE_START_YEAR, hi )
	return Vector2i( lo, hi )

## Nudge WeatherService to refresh immediately for the current year instead of
## waiting up to its ~3 s location poll (keeps analemma weather in step).
func _notify_weather_year_changed() -> void :
	if _weather_service_node == null or not is_instance_valid( _weather_service_node ) :
		_weather_service_node = get_node_or_null( "/root/WeatherService" )
	if _weather_service_node != null and _weather_service_node.has_method( "notify_location_changed" ) :
		_weather_service_node.notify_location_changed( latitude, longitude )

func _update_shader() -> void :
	if is_instance_valid( environment ) :
		environment.environment.sky.sky_material.set_shader_parameter(
			"overwritten_time",
			( day_of_year * HOURS_IN_DAY + day_time ) * 100.0 if use_day_time_for_shader else 0.0
		)

# ==================== DEATH/RESPAWN SYSTEM ====================

## Connect all death zones in the scene
func _connect_death_zones() -> void :
	var death_zones = get_tree().get_nodes_in_group( "death_zone" )
	for zone in death_zones :
		if zone.has_signal( "player_died" ) :
			zone.player_died.connect( _on_player_died_with_message )

## Called when player dies with a custom message (e.g., death zone, fall damage)
func _on_player_died_with_message( message: String = "" ) -> void :
	if is_instance_valid( game_over_ui ) :
		game_over_ui.show_game_over( message )

## Respawn the player at the spawn position
func _respawn_player() -> void :
	if is_instance_valid( player ) :
		player.global_position = player_spawn_position
		player.rotation = player_spawn_rotation
		player.velocity = Vector3.ZERO
		# Reset fall tracking
		player.is_falling = false
		player.fall_start_height = player_spawn_position.y
		player.highest_point_during_fall = player_spawn_position.y
		if "void_reference_y" in player:
			player.void_reference_y = player_spawn_position.y
		# Re-capture mouse for player control
		Input.set_mouse_mode( Input.MOUSE_MODE_CAPTURED )
		if player.has_method( "_capture_mouse" ) :
			player._capture_mouse()

# ==================== VEHICLE/EUC SYSTEM ====================

## Setup interaction UI reference for the player
func _setup_interaction_ui() -> void :
	if is_instance_valid( player ) and is_instance_valid( interaction_ui ) :
		player.interaction_ui = interaction_ui
	if is_instance_valid( player ) and is_instance_valid( euc_ui ) :
		player.euc_ui = euc_ui


## Instances the global HUD toast stack under UILayer (once per scene tree).
func _setup_toast_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing := ui_layer.get_node_or_null( "ToastUI" )
	if existing != null :
		toast_ui = existing as ToastUI
	else :
		toast_ui = ToastUI.new()
		toast_ui.name = "ToastUI"
		ui_layer.add_child( toast_ui )
	# Extreme-weather badge + onset toasts (preview countdown chip; the
	# hazard_began/ended listeners that make the "Warn me" pref real).
	if ui_layer.get_node_or_null( "HazardBadgeUI" ) == null :
		var badge : Control = load( "res://scenes/ui/hazard_badge_ui.gd" ).new()
		badge.name = "HazardBadgeUI"
		ui_layer.add_child( badge )
	# Festival "Overall Vibe" chip — visible only while the graph carries
	# festival camps (festival plan Phase 7); reads SystemGraphView.festival_vibe().
	if ui_layer.get_node_or_null( "FestivalVibeChip" ) == null :
		var vibe_chip : Control = load( "res://scenes/ui/festival_vibe_chip.gd" ).new()
		vibe_chip.name = "FestivalVibeChip"
		ui_layer.add_child( vibe_chip )
	# Peak Experience score (FUCK YES! onsets) under the vibe chip, and its
	# toast — both read the population bridge, both quiet with nobody about.
	if ui_layer.get_node_or_null( "PeakScoreChip" ) == null :
		var peak_chip : Control = load( "res://scenes/ui/peak_score_chip.gd" ).new()
		peak_chip.name = "PeakScoreChip"
		ui_layer.add_child( peak_chip )
	if get_node_or_null( "PeakToast" ) == null :
		var peak_toast : CanvasLayer = load( "res://scenes/ui/peak_toast.gd" ).new()
		peak_toast.name = "PeakToast"
		add_child( peak_toast )
	# ...and the green rings each onset sends out across the ground (how far
	# that peak's contagion reaches).
	if get_node_or_null( "PeakRippleFx" ) == null :
		var ripples : Node3D = load( "res://core/population/peak_ripple_fx.gd" ).new()
		ripples.name = "PeakRippleFx"
		add_child( ripples )
	# Venue music: a stage's track from its speakers while its set is on
	# (StageMusic; positional, falls off with distance).
	if get_node_or_null( "StageMusic" ) == null :
		var music : Node3D = load( "res://core/population/stage_music.gd" ).new()
		music.name = "StageMusic"
		add_child( music )
	# The first-person ambient bed: wind, rain, the nearest stream and
	# birdsong from the weather, the water network and the forest round the
	# listener (AmbientBed; silent when paused or away from first person).
	if get_node_or_null( "AmbientBed" ) == null :
		var bed : Node = load( "res://core/audio/ambient_bed.gd" ).new()
		bed.name = "AmbientBed"
		add_child( bed )
	# The aurora in the sky, from real space weather at the sim clock's time.
	if get_node_or_null( "AuroraSky" ) == null :
		var aur := AuroraSky.new()
		aur.name = "AuroraSky"
		add_child( aur )
	# The cloud deck: types and heights of the clouds from the weather, pushed to
	# the sky as uniforms (F-042 slice 3a; the sky does not read them yet).
	if get_node_or_null( "CloudSky" ) == null :
		var csky := CloudSkyDriver.new()
		csky.name = "CloudSky"
		add_child( csky )
	# Where those clouds shade the ground: a map drawn from the same deck (F-042 slice 6a).
	if get_node_or_null( "CloudShadowMap" ) == null :
		var cshadow := CloudShadowMap.new()
		cshadow.name = "CloudShadowMap"
		add_child( cshadow )
	# What stands between a low sun and those clouds: the weather and the mountains toward it (F-047 slice 5).
	if get_node_or_null( "SunPath" ) == null :
		var spath := SunPath.new()
		spath.name = "SunPath"
		add_child( spath )
	# Where those clouds shade the hazy air toward the sun: the sun rays (F-047 slice 4).
	if get_node_or_null( "SkyRays" ) == null :
		var srays := SkyRays.new()
		srays.name = "SkyRays"
		add_child( srays )
	# Hold the x-ray key beside a house to see its wiring and plumbing through the walls
	# (F-043 Phase 8; input-event driven, no per-frame work).
	if get_node_or_null( "HouseXray" ) == null :
		var hxr := HouseXray.new()
		hxr.name = "HouseXray"
		add_child( hxr )
	# Where a FUCK YES!!! happened: a beacon over the person each toast names.
	if get_node_or_null( "PeakBeacon" ) == null :
		var beacon : Node3D = load( "res://core/population/peak_beacon.gd" ).new()
		beacon.name = "PeakBeacon"
		add_child( beacon )
	# Fire Flow: flaming poi on each performer while the burn's flow is on.
	if get_node_or_null( "FirePropFx" ) == null :
		var poi : Node3D = load( "res://core/population/fire_prop_fx.gd" ).new()
		poi.name = "FirePropFx"
		add_child( poi )
	# The Fun Meter: the crowd's overall vibe as a needle gauge (draggable).
	if ui_layer.get_node_or_null( "FunMeter" ) == null :
		var fun : Control = load( "res://scenes/ui/fun_meter.gd" ).new()
		fun.name = "FunMeter"
		ui_layer.add_child( fun )


## Returns the POV warp overlay (Z), instancing it under UILayer on maps that
## don't ship one (every generated location map). Lazy for the same reason as
## the canvas: its mirror camera renders the world again while it is up.
func ensure_pov_warp_overlay() -> Control :
	if is_instance_valid( pov_warp_overlay ) :
		return pov_warp_overlay
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return null
	var existing := ui_layer.get_node_or_null( "POVWarpOverlay" ) as Control
	if existing == null :
		var packed := load( "res://scenes/ui/projection/POVWarpOverlay.tscn" ) as PackedScene
		if packed == null :
			return null
		existing = packed.instantiate() as Control
		if existing == null :
			return null
		existing.name = "POVWarpOverlay"
		if get_node_or_null( "Player/CameraArm/Camera3D" ) != null :
			existing.set( "source_camera_path", NodePath( "../../Player/CameraArm/Camera3D" ) )
		ui_layer.add_child( existing )
	pov_warp_overlay = existing
	return pov_warp_overlay


## Returns the ProjectionCanvas, instancing it under UILayer on maps that don't
## ship one (mars_aerial + every generated location map — only soak_festival and
## the legacy main.tscn have the node authored in the scene). Without this the
## timeline's video/live-feed buttons and the "I" toggle silently no-op there.
## Deliberately LAZY: the canvas owns an always-updating SubViewport, so it is
## only paid for once the player asks for it.
func ensure_projection_canvas() -> Control :
	if is_instance_valid( projection_canvas ) :
		return projection_canvas
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return null
	var existing := ui_layer.get_node_or_null( "ProjectionCanvas" ) as Control
	if existing != null :
		projection_canvas = existing
		return projection_canvas
	var packed := load( "res://scenes/ui/projection/ProjectionCanvas.tscn" ) as PackedScene
	if packed == null :
		push_warning( "Main: could not load ProjectionCanvas.tscn" )
		return null
	var pc := packed.instantiate() as Control
	if pc == null :
		return null
	pc.name = "ProjectionCanvas"
	pc.visible = false
	# Match the authored soak / legacy instances: the sim camera mirrors the
	# player camera by the same relative path the scene files use.
	if get_node_or_null( "Player/CameraArm/Camera3D" ) != null and "source_camera_path" in pc :
		pc.set( "source_camera_path", NodePath( "../../Player/CameraArm/Camera3D" ) )
	ui_layer.add_child( pc )
	projection_canvas = pc
	return projection_canvas


## Shows a HUD toast. level: ToastUI.Level (INFO/OK/WARN/ERROR).
func show_toast( text: String, level: ToastUI.Level = ToastUI.Level.INFO, duration: float = 5.0 ) -> void :
	if is_instance_valid( toast_ui ) :
		toast_ui.show_toast( text, level, duration )


## Shift+F7 canopy A/B toggle — hide/show all trees to measure their GPU share.
var _veg_canopy_hidden : bool = false

func _toggle_veg_canopy() -> void :
	_veg_canopy_hidden = not _veg_canopy_hidden
	VegetationShadowPolicy.set_canopy_hidden( _veg_canopy_hidden, get_tree() )
	show_toast( I18n.f("Trees (canopy): {veg_canopy_hidden}", {"veg_canopy_hidden": ( "HIDDEN" if _veg_canopy_hidden else "SHOWN" )}),
		ToastUI.Level.INFO, 2.5 )


## Ctrl+F7 3D render-scale A/B cycle. The scene is fragment/overdraw-bound on weak
## GPUs (foliage), so rendering the 3D at a lower internal resolution + upscaling
## is the biggest single lever; 2D/UI stays crisp at native resolution.
const _RENDER_SCALES : Array[ float ] = [ 1.0, 0.85, 0.7, 0.6 ]
var _render_scale_idx : int = 0

func _cycle_render_scale() -> void :
	_render_scale_idx = ( _render_scale_idx + 1 ) % _RENDER_SCALES.size()
	var sc : float = _RENDER_SCALES[ _render_scale_idx ]
	var vp := get_viewport()
	if vp != null :
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = sc
	show_toast( I18n.f("3D render scale: {sc}%", {"sc": "%d" % (int( round( sc * 100.0 ) ))}), ToastUI.Level.INFO, 2.5 )


## Achievement toast when a fabricated part is credited to inventory (+N UP!).
func show_part_up( label: String, count: int = 1, duration: float = 5.5 ) -> void :
	if is_instance_valid( toast_ui ) :
		toast_ui.show_part_up( label, count, duration )


## Hybrid chore confirm toast (process recipe paused for human attention).
func show_chore_confirm( item_id: String, label: String, chore_hours: float = 0.0 ) -> void :
	if is_instance_valid( toast_ui ) :
		toast_ui.show_chore_confirm( item_id, label, chore_hours )


## Instances the F1 controls/tips overlay under UILayer (once per scene tree).
func _setup_help_overlay_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing := ui_layer.get_node_or_null( "HelpOverlayUI" )
	if existing != null :
		help_overlay_ui = existing as HelpOverlayUI
		return
	help_overlay_ui = HelpOverlayUI.new()
	help_overlay_ui.name = "HelpOverlayUI"
	ui_layer.add_child( help_overlay_ui )


## Wave 7 unified library — available on every map (not only TerrainLoader maps).
func _setup_unified_library_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "UnifiedLibraryLayer" )
	if existing_layer != null :
		unified_library_ui = existing_layer.get_node_or_null( "UnifiedLibraryModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "UnifiedLibraryLayer"
	layer.layer = UITheme.LAYER_MODAL
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "UnifiedLibraryModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( UNIFIED_LIBRARY_MODAL_SCRIPT )
	layer.add_child( ui )
	unified_library_ui = ui


## Linkage Lab — full-screen scissor-linkage designer (lazy, every map).
func _setup_linkage_lab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "LinkageLabLayer" )
	if existing_layer != null :
		linkage_lab_ui = existing_layer.get_node_or_null( "LinkageLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "LinkageLabLayer"
	layer.layer = UITheme.LAYER_MODAL
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "LinkageLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( LINKAGE_LAB_MODAL_SCRIPT )
	layer.add_child( ui )
	linkage_lab_ui = ui


## Build Guide — BOM, cut list, drill templates and assembly sequence for a
## linkage design. Its own CanvasLayer so it stacks OVER the Lab: CursorController
## keeps a modal STACK, so Esc pops the guide and a second Esc pops the Lab.
# ==================== SETTLEMENT VIEW ====================

var settlement_view : SettlementView = null


## Open (or close) the settlement view — watch the community work from
## anywhere between standing height and the whole site. Lazily built, the same
## way the Record Book and Site Report panels are.
func toggle_settlement_view( at: Vector2 = Vector2.INF ) -> void :
	if settlement_view != null and is_instance_valid( settlement_view ) and settlement_view.is_open() :
		settlement_view.close()
		return
	open_settlement_view( at )


## Returns the view so a caller can drive it further — the Routines panel's
## "Where…" button opens it in one-shot pick mode this way.
## `start_h` is the opening camera height (festival mode frames a whole site).
func open_settlement_view( at: Vector2 = Vector2.INF, start_h: float = 60.0 ) -> SettlementView :
	if settlement_view == null or not is_instance_valid( settlement_view ) :
		settlement_view = SettlementView.new()
		settlement_view.name = "SettlementView"
		add_child( settlement_view )
	settlement_view.open( self, at, start_h )
	return settlement_view


func settlement_view_open() -> bool :
	return settlement_view != null and is_instance_valid( settlement_view ) \
		and settlement_view.is_open()


# ==================== FESTIVAL MODE ====================

var festival_mode : FestivalMode = null


## Festival mode: populate every painted camp, seed the venues a festival
## needs, assume every camp stocked (PopTestPrefs easy override) and open the
## settlement view over the crowd -- the one-button test drive of the crowd
## simulation. Toggles: pressed again it hands the guardrails back.
func toggle_festival_mode() -> void :
	if festival_mode_active() :
		festival_mode.close()
		return
	open_festival_mode()


func open_festival_mode() -> FestivalMode :
	if festival_mode == null or not is_instance_valid( festival_mode ) :
		festival_mode = FestivalMode.new()
		festival_mode.name = "FestivalMode"
		add_child( festival_mode )
	festival_mode.open( self )
	return festival_mode


func close_festival_mode() -> void :
	if festival_mode_active() :
		festival_mode.close()


func festival_mode_active() -> bool :
	return festival_mode != null and is_instance_valid( festival_mode ) \
		and ( festival_mode.is_active() or festival_mode.is_opening() )


# ==================== MULTI-MONITOR & WINDOW WALL ====================

var multi_monitor_host : MultiMonitorHost = null
var window_wall_view : WindowWallView = null


func ensure_multi_monitor_host() -> MultiMonitorHost :
	if multi_monitor_host == null or not is_instance_valid( multi_monitor_host ) :
		multi_monitor_host = MultiMonitorHost.new()
		multi_monitor_host.name = "MultiMonitorHost"
		multi_monitor_host.setup( self )
		add_child( multi_monitor_host )
	return multi_monitor_host


func open_multi_monitor_windows() -> MultiMonitorHost :
	var h := ensure_multi_monitor_host()
	h.open_all_enabled()
	return h


func close_multi_monitor_windows() -> void :
	if multi_monitor_host != null and is_instance_valid( multi_monitor_host ) :
		multi_monitor_host.close_all()


func _setup_multi_monitor_on_load() -> void :
	if DisplayServer.get_name() == "headless" :
		return
	for a in OS.get_cmdline_user_args() :
		if a.begins_with( "--capture=" ) or a.begins_with( "--run-script=" ) :
			return
	MultiMonitorHost.apply_main_window_prefs( get_tree() )
	MultiMonitorPrefs.ensure_loaded()
	if not MultiMonitorPrefs.enabled() or not MultiMonitorPrefs.auto_open_on_world_load() :
		return
	var loader := get_node_or_null( "TerrainLoader" )
	if loader != null and not bool( loader.get( "load_completed" ) ) :
		await loader.map_load_complete
	if not is_inside_tree() :
		return
	await get_tree().process_frame
	if is_inside_tree() and MultiMonitorPrefs.enabled() and MultiMonitorPrefs.auto_open_on_world_load() :
		ensure_multi_monitor_host().open_all_enabled()


## Open (or close) the Window Wall — the world rendered across a row of
## physical monitors as if they were windows out of the bus. Optional and off
## by default (Settings → Window Wall); F11 or the tab's button. Lazily built
## the same way the settlement view is.
func toggle_window_wall_view() -> void :
	if window_wall_view_open() :
		# request_close, not close: this can run from an input dispatch, and the
		# teardown frees the extra windows (and their input relays).
		window_wall_view.request_close()
		return
	open_window_wall_view()


func open_window_wall_view() -> WindowWallView :
	if window_wall_view == null or not is_instance_valid( window_wall_view ) :
		window_wall_view = WindowWallView.new()
		window_wall_view.name = "WindowWallView"
		add_child( window_wall_view )
	window_wall_view.open( self )
	return window_wall_view


## Globe mode (scenes/ui/globe/globe_mode.gd): the 3D Earth on this world's
## site, on the sim clock. The 3D world is not drawn while it is up.
var _globe_mode : GlobeMode = null
var _globe_prev_disable_3d := false

func open_globe_mode() -> GlobeMode :
	if globe_mode_open() :
		return _globe_mode
	var tp := func() -> float : return float( clock.get_julian_day_utc() )
	_globe_mode = GlobeMode.open( self, PackedFloat64Array( [ latitude, longitude ] ), tp, _globe_site_info() )
	_globe_prev_disable_3d = get_viewport().disable_3d
	get_viewport().disable_3d = true
	_globe_mode.closed.connect( func() -> void :
		get_viewport().disable_3d = _globe_prev_disable_3d
		_globe_mode = null )
	return _globe_mode


## What the globe draws round this world: the Sphere of Influence (centre +
## radius, from SoiService / SiteCentre), the map's half extent, and the
## sim's weather now (WeatherService at the clock's date).
func _globe_site_info() -> Dictionary :
	var info := {}
	var soi := get_node_or_null( "/root/SoiService" )
	if soi != null and soi.has_method( "radius_m" ) :
		var c : Vector2 = SiteCentre.xz( self )
		var mpd : Vector2 = GeoMath.meters_per_deg( latitude )
		info[ "soi_lat" ] = latitude - float( c.y ) / float( mpd.y )
		info[ "soi_lon" ] = longitude + float( c.x ) / maxf( float( mpd.x ), 1.0 )
		info[ "soi_r" ] = float( soi.call( "radius_m" ) )
	var loader := find_child( "TerrainLoader", true, false )
	if loader != null and loader.get( "_half_extent" ) != null :
		info[ "map_half" ] = float( loader.get( "_half_extent" ) )
	info[ "weather" ] = func() -> Dictionary :
		var ws := get_node_or_null( "/root/WeatherService" )
		if ws == null or not ws.call( "has_data" ) :
			return {}
		return { "temp_c": float( ws.call( "temperature_c", month, day, day_time ) ),
			"wind_ms": float( ws.call( "wind_speed_ms", month, day, day_time ) ) }
	return info


func globe_mode_open() -> bool :
	return _globe_mode != null and is_instance_valid( _globe_mode )


func toggle_globe_mode() -> void :
	if globe_mode_open() :
		_globe_mode.close()
	else :
		open_globe_mode()


func close_window_wall_view() -> void :
	if window_wall_view_open() :
		window_wall_view.request_close()


func window_wall_view_open() -> bool :
	return window_wall_view != null and is_instance_valid( window_wall_view ) and window_wall_view.is_open()


func _setup_linkage_build_guide_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "LinkageBuildGuideLayer" )
	if existing_layer != null :
		linkage_build_guide_ui = existing_layer.get_node_or_null( "LinkageBuildGuideModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "LinkageBuildGuideLayer"
	# One band above the Lab so the guide always draws on top of it.
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "LinkageBuildGuideModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( LINKAGE_BUILD_GUIDE_SCRIPT )
	layer.add_child( ui )
	linkage_build_guide_ui = ui


## Open the Build Guide for a v30 config dict (the Lab's 📋 button).
func open_linkage_build_guide( config: Dictionary = {}, name_hint := "" ) -> void :
	if not is_instance_valid( linkage_build_guide_ui ) :
		_setup_linkage_build_guide_ui()
	if not is_instance_valid( linkage_build_guide_ui ) :
		return
	var loader := get_node_or_null( "TerrainLoader" )
	if loader == null :
		loader = TerrainSurfaceQuery.find_terrain_loader( self )
	if linkage_build_guide_ui.has_method( "bind_loader" ) :
		linkage_build_guide_ui.call( "bind_loader", loader )
	var p := LinkageParams.new()
	if not config.is_empty() :
		p.from_config( config )
	if linkage_build_guide_ui.has_method( "open" ) :
		linkage_build_guide_ui.call( "open", p, name_hint )


## Build Guide for a linkage structure already standing in the world.
func open_linkage_build_guide_for_prop( prop_id: String ) -> void :
	if not is_instance_valid( linkage_build_guide_ui ) :
		_setup_linkage_build_guide_ui()
	if not is_instance_valid( linkage_build_guide_ui ) :
		return
	var loader := get_node_or_null( "TerrainLoader" )
	if loader == null :
		loader = TerrainSurfaceQuery.find_terrain_loader( self )
	if linkage_build_guide_ui.has_method( "bind_loader" ) :
		linkage_build_guide_ui.call( "bind_loader", loader )
	if linkage_build_guide_ui.has_method( "open_for_prop" ) :
		linkage_build_guide_ui.call( "open_for_prop", prop_id )


## Hardware Detail — the parametric assembly editor behind each joint. Stacks
## over the Lab like the Build Guide does.
func _setup_linkage_hardware_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "LinkageHardwareLayer" )
	if existing_layer != null :
		linkage_hardware_ui = existing_layer.get_node_or_null( "LinkageHardwareModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "LinkageHardwareLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "LinkageHardwareModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( LINKAGE_HARDWARE_SCRIPT )
	layer.add_child( ui )
	linkage_hardware_ui = ui


## Open the Hardware Detail editor on a LinkageParams. The caller keeps the
## reference, so edits land straight back on its assembly graph.
func open_linkage_hardware_editor( p: LinkageParams ) -> Control :
	if not is_instance_valid( linkage_hardware_ui ) :
		_setup_linkage_hardware_ui()
	if not is_instance_valid( linkage_hardware_ui ) :
		return null
	if linkage_hardware_ui.has_method( "open" ) :
		linkage_hardware_ui.call( "open", p )
	return linkage_hardware_ui


## NPC animation editor (fabrication swarm B3): pose + keyframe the stick
## figure with a tool in hand. Its own layer above the Lab and the hardware
## editor (it can be opened from either). Lazy, every map.
func _setup_npc_anim_editor_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "NpcAnimEditorLayer" )
	if existing_layer != null :
		npc_anim_editor_ui = existing_layer.get_node_or_null( "NpcAnimEditor" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "NpcAnimEditorLayer"
	layer.layer = UITheme.LAYER_MODAL + 2
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "NpcAnimEditor"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( NPC_ANIM_EDITOR_SCRIPT )
	layer.add_child( ui )
	npc_anim_editor_ui = ui


## The Pelton wheel designer (scenes/ui/peltonlab_modal.gd), on its own
## CanvasLayer above the graph and the Hydro Lab — it opens from both.
func _setup_peltonlab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "PeltonLabLayer" )
	if existing_layer != null :
		peltonlab_ui = existing_layer.get_node_or_null( "PeltonLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "PeltonLabLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "PeltonLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( PELTONLAB_MODAL_SCRIPT )
	layer.add_child( ui )
	peltonlab_ui = ui


## The wind turbine designer (scenes/ui/windlab_modal.gd), on its own
## CanvasLayer above the graph — it opens from the graph's wind nodes too.
func _setup_windlab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "WindLabLayer" )
	if existing_layer != null :
		windlab_ui = existing_layer.get_node_or_null( "WindLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "WindLabLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "WindLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( WINDLAB_MODAL_SCRIPT )
	layer.add_child( ui )
	windlab_ui = ui


## Open the wind turbine designer. opts: {spec, turbine_id, graph_view, prop_id}.
func open_windlab( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( windlab_ui ) :
		_setup_windlab_ui()
	if not is_instance_valid( windlab_ui ) :
		return null
	windlab_ui.call( "open", opts )
	return windlab_ui


## The tri-clamp (sanitary) process designer (scenes/ui/tclab_modal.gd), on
## its own CanvasLayer like the other Main-hosted designers.
func _setup_tclab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "TcLabLayer" )
	if existing_layer != null :
		tclab_ui = existing_layer.get_node_or_null( "TcLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "TcLabLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "TcLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( TCLAB_MODAL_SCRIPT )
	layer.add_child( ui )
	tclab_ui = ui


## Open the tri-clamp designer. opts: {spec}.
func open_tclab( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( tclab_ui ) :
		_setup_tclab_ui()
	if not is_instance_valid( tclab_ui ) :
		return null
	tclab_ui.call( "open", opts )
	return tclab_ui


## The ESP board designer (scenes/ui/esplab_modal.gd): ESPHome boards, parts
## wired by protocol, the YAML. On its own CanvasLayer like the other
## Main-hosted designers, so it opens on every map.
func _setup_esplab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "EspLabLayer" )
	if existing_layer != null :
		esplab_ui = existing_layer.get_node_or_null( "EspLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "EspLabLayer"
	layer.layer = UITheme.LAYER_MODAL + 2   # above the TC designer, which opens it on a process's controller
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "EspLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( ESPLAB_MODAL_SCRIPT )
	layer.add_child( ui )
	esplab_ui = ui


## Open the ESP board designer. opts: {spec}.
func open_esplab( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( esplab_ui ) :
		_setup_esplab_ui()
	if not is_instance_valid( esplab_ui ) :
		return null
	esplab_ui.call( "open", opts )
	return esplab_ui


## The solar concentrator designer (scenes/ui/csplab_modal.gd), on its own
## CanvasLayer above the graph — it opens from the graph's concentrators too.
func _setup_csplab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "CspLabLayer" )
	if existing_layer != null :
		csplab_ui = existing_layer.get_node_or_null( "CspLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "CspLabLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "CspLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( CSPLAB_MODAL_SCRIPT )
	layer.add_child( ui )
	csplab_ui = ui


## The FarmBot designer (scenes/ui/farmbotlab_modal.gd), on its own
## CanvasLayer above the graph.
func _setup_farmbotlab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "FarmBotLabLayer" )
	if existing_layer != null :
		farmbotlab_ui = existing_layer.get_node_or_null( "FarmBotLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "FarmBotLabLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "FarmBotLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( FARMBOTLAB_MODAL_SCRIPT )
	layer.add_child( ui )
	farmbotlab_ui = ui


## Open the FarmBot designer. opts: {spec, prop_id}.
func open_farmbotlab( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( farmbotlab_ui ) :
		_setup_farmbotlab_ui()
	if not is_instance_valid( farmbotlab_ui ) :
		return null
	farmbotlab_ui.call( "open", opts )
	return farmbotlab_ui


## The Battery Lab (scenes/ui/batterylab_modal.gd), on its own
## CanvasLayer above the graph.
func _setup_batterylab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "BatteryLabLayer" )
	if existing_layer != null :
		batterylab_ui = existing_layer.get_node_or_null( "BatteryLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "BatteryLabLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "BatteryLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( BATTERYLAB_MODAL_SCRIPT )
	layer.add_child( ui )
	batterylab_ui = ui


## Open the Battery Lab. opts: {spec, prop_id}.
func open_batterylab( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( batterylab_ui ) :
		_setup_batterylab_ui()
	if not is_instance_valid( batterylab_ui ) :
		return null
	batterylab_ui.call( "open", opts )
	return batterylab_ui


## The Controller Lab (scenes/ui/ctrllab_modal.gd), on its own CanvasLayer
## above the graph.
func _setup_ctrllab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "CtrlLabLayer" )
	if existing_layer != null :
		ctrllab_ui = existing_layer.get_node_or_null( "CtrlLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "CtrlLabLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "CtrlLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( CTRLLAB_MODAL_SCRIPT )
	layer.add_child( ui )
	ctrllab_ui = ui


## Open the Controller Lab. opts: {spec, preset}.
func open_ctrllab( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( ctrllab_ui ) :
		_setup_ctrllab_ui()
	if not is_instance_valid( ctrllab_ui ) :
		return null
	ctrllab_ui.call( "open", opts )
	return ctrllab_ui


## The Network Designer (scenes/ui/netlab_modal.gd), on its own CanvasLayer
## above the graph.
func _setup_netlab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "NetLabLayer" )
	if existing_layer != null :
		netlab_ui = existing_layer.get_node_or_null( "NetLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "NetLabLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "NetLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( NETLAB_MODAL_SCRIPT )
	layer.add_child( ui )
	netlab_ui = ui


## Open the Network Designer. opts: {spec, scope, graph_item_id}.
func open_netlab( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( netlab_ui ) :
		_setup_netlab_ui()
	if not is_instance_valid( netlab_ui ) :
		return null
	netlab_ui.call( "open", opts )
	return netlab_ui


## The Display Lab (scenes/ui/displaylab_modal.gd), on its own CanvasLayer
## above the graph.
func _setup_displaylab_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "DisplayLabLayer" )
	if existing_layer != null :
		displaylab_ui = existing_layer.get_node_or_null( "DisplayLabModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "DisplayLabLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "DisplayLabModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( DISPLAYLAB_MODAL_SCRIPT )
	layer.add_child( ui )
	displaylab_ui = ui


## Open the Display Lab. opts: {rig, spec, prop_id, graph_item_id}.
func open_displaylab( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( displaylab_ui ) :
		_setup_displaylab_ui()
	if not is_instance_valid( displaylab_ui ) :
		return null
	displaylab_ui.call( "open", opts )
	return displaylab_ui


## The real camera workspace (scenes/ui/realcam/realcam_workspace.gd), on its
## own CanvasLayer at LAYER_MODAL + 1, like the Display Lab.
func _setup_realcam_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "RealCamLayer" )
	if existing_layer != null :
		realcam_ui = existing_layer.get_node_or_null( "RealCamWorkspace" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "RealCamLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "RealCamWorkspace"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( REALCAM_WORKSPACE_SCRIPT )
	layer.add_child( ui )
	realcam_ui = ui


## Open the real camera workspace. opts: {camera_id, closed: Callable(camera_id: String)}.
## Returns the workspace, or null when it could not be made (no world).
func open_realcam( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( realcam_ui ) :
		_setup_realcam_ui()
	if not is_instance_valid( realcam_ui ) :
		return null
	realcam_ui.call( "open", opts )
	return realcam_ui


func _setup_material_library_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "MaterialLibraryLayer" )
	if existing_layer != null :
		material_library_ui = existing_layer.get_node_or_null( "MaterialLibraryModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "MaterialLibraryLayer"
	layer.layer = UITheme.LAYER_MODAL + 1
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "MaterialLibraryModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( MATERIAL_LIBRARY_MODAL_SCRIPT )
	layer.add_child( ui )
	material_library_ui = ui


## Open the Parametric Materials Studio. opts: {material_id}.
func open_material_library( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( material_library_ui ) :
		_setup_material_library_ui()
	if not is_instance_valid( material_library_ui ) :
		return null
	material_library_ui.call( "open", opts )
	return material_library_ui


## Open the solar concentrator designer. opts: {spec, prop_id}.
func open_csplab( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( csplab_ui ) :
		_setup_csplab_ui()
	if not is_instance_valid( csplab_ui ) :
		return null
	csplab_ui.call( "open", opts )
	return csplab_ui


## Open the Pelton wheel designer. opts: {spec, turbine_id, graph_view, prop_id}.
func open_peltonlab( opts: Dictionary = {} ) -> Control :
	if not is_instance_valid( peltonlab_ui ) :
		_setup_peltonlab_ui()
	if not is_instance_valid( peltonlab_ui ) :
		return null
	peltonlab_ui.call( "open", opts )
	return peltonlab_ui


## Open the NPC animation editor on a clip id ("" = the first clip).
func open_npc_anim_editor( clip_id: String = "" ) -> Control :
	if not is_instance_valid( npc_anim_editor_ui ) :
		_setup_npc_anim_editor_ui()
	if not is_instance_valid( npc_anim_editor_ui ) :
		return null
	npc_anim_editor_ui.call( "open", clip_id )
	return npc_anim_editor_ui


## Parametric Hardware Store — full-screen OpenSCAD part store (lazy, every map).
func _setup_scad_store_ui() -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing_layer := ui_layer.get_node_or_null( "ScadStoreLayer" )
	if existing_layer != null :
		scad_store_ui = existing_layer.get_node_or_null( "ScadStoreModal" ) as Control
		return
	var layer := CanvasLayer.new()
	layer.name = "ScadStoreLayer"
	layer.layer = UITheme.LAYER_MODAL
	ui_layer.add_child( layer )
	var ui := Control.new()
	ui.name = "ScadStoreModal"
	ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	ui.set_script( SCAD_STORE_MODAL_SCRIPT )
	layer.add_child( ui )
	scad_store_ui = ui


## Open the Parametric Hardware Store (H key).
func open_scad_store() -> void :
	if not is_instance_valid( scad_store_ui ) :
		_setup_scad_store_ui()
	if not is_instance_valid( scad_store_ui ) :
		return
	if scad_store_ui.has_method( "bind_loader" ) :
		scad_store_ui.call( "bind_loader", get_node_or_null( "TerrainLoader" ) )
	if scad_store_ui.has_method( "open" ) :
		scad_store_ui.call( "open" )


## Open the Linkage Lab designer, optionally seeded with a v30 config dict.
func open_linkage_lab( config: Dictionary = {} ) -> void :
	if not is_instance_valid( linkage_lab_ui ) :
		_setup_linkage_lab_ui()
	if not is_instance_valid( linkage_lab_ui ) :
		return
	var loader := get_node_or_null( "TerrainLoader" )
	if loader == null :
		loader = TerrainSurfaceQuery.find_terrain_loader( self )
	if linkage_lab_ui.has_method( "bind_loader" ) :
		linkage_lab_ui.call( "bind_loader", loader )
	if linkage_lab_ui.has_method( "open" ) :
		linkage_lab_ui.call( "open", config )


## Edit-in-place: open the Linkage Lab bound to a placed linkage structure
## ("Apply to structure" rebuilds that prop with the edited design).
func open_linkage_lab_for_prop( prop_id: String ) -> void :
	if not is_instance_valid( linkage_lab_ui ) :
		_setup_linkage_lab_ui()
	if not is_instance_valid( linkage_lab_ui ) :
		return
	var loader := get_node_or_null( "TerrainLoader" )
	if loader == null :
		loader = TerrainSurfaceQuery.find_terrain_loader( self )
	if linkage_lab_ui.has_method( "bind_loader" ) :
		linkage_lab_ui.call( "bind_loader", loader )
	if linkage_lab_ui.has_method( "open_for_prop" ) :
		linkage_lab_ui.call( "open_for_prop", prop_id )


## Open the unified library browser (Buildings / Graph / Vegetation / Structures).
func open_unified_library( tab: String = "" ) -> void :
	if not is_instance_valid( unified_library_ui ) :
		_setup_unified_library_ui()
	if not is_instance_valid( unified_library_ui ) :
		return
	var loader := get_node_or_null( "TerrainLoader" )
	if loader == null :
		loader = TerrainSurfaceQuery.find_terrain_loader( self )
	if unified_library_ui.has_method( "bind_loader" ) :
		unified_library_ui.call( "bind_loader", loader )
	if unified_library_ui.has_method( "open" ) :
		unified_library_ui.call( "open", tab )


const _UI_PREFS_CFG : String = "user://ui_prefs.cfg"

## Auto-opens the help overlay once on this PC's first boot, staggered a beat
## after any terrain-load overlay clears so the two full-screen modals never
## stack. No-op on every later boot (persists a "seen" flag).
func _maybe_show_first_run_help( attempts_left: int = 120 ) -> void :
	var cfg := ConfigFile.new()
	if cfg.load( _UI_PREFS_CFG ) == OK and bool( cfg.get_value( "help", "first_run_seen", false ) ) :
		return
	var ui_layer := get_node_or_null( "UILayer" )
	var loading := ui_layer != null and ui_layer.get_node_or_null( "TerrainLoadOverlay" ) != null
	if loading and attempts_left > 0 :
		get_tree().create_timer( 0.5 ).timeout.connect( _maybe_show_first_run_help.bind( attempts_left - 1 ), CONNECT_ONE_SHOT )
		return
	var cfg2 := ConfigFile.new()
	cfg2.load( _UI_PREFS_CFG )
	cfg2.set_value( "help", "first_run_seen", true )
	var err := cfg2.save( _UI_PREFS_CFG )
	if err != OK :
		push_warning( "UI prefs: could not write %s (err %d)" % [ _UI_PREFS_CFG, err ] )
	if is_instance_valid( help_overlay_ui ) :
		help_overlay_ui.open()
	_queue_first_run_hint_toasts()


## "Start here (guided)" landed: once the loading overlay and the first-run
## help are out of the way, open the mission picker on Challenge 1. `seeded`
## is false when the world already had a habitat (a second guided start).
func offer_first_mission( seeded: bool = true, attempts_left: int = 120 ) -> void :
	var ui_layer := get_node_or_null( "UILayer" )
	var loading := ui_layer != null and ui_layer.get_node_or_null( "TerrainLoadOverlay" ) != null
	var help_open := is_instance_valid( help_overlay_ui ) and help_overlay_ui.visible
	if ( loading or help_open ) and attempts_left > 0 :
		get_tree().create_timer( 1.0 ).timeout.connect(
			offer_first_mission.bind( seeded, attempts_left - 1 ), CONNECT_ONE_SHOT )
		return
	var tl := _timeline_ui()
	if seeded :
		show_toast( "Starter site ready: a habitat, its tanks and the site's sun, wind and rain are on the graph (G).", ToastUI.Level.INFO, 8.0 )
	if tl != null and tl.has_method( "ensure_challenge_picker" ) :
		var picker : Control = tl.call( "ensure_challenge_picker" ) as Control
		if picker != null and picker.has_method( "open" ) :
			picker.call( "open" )


## F-041 P3: the arrival offered on an empty world (FirstArrival.offer_if_empty):
## a small card, never modal. Start runs the opening at the chosen season.
var _arrival_offer : Control = null


func show_first_arrival_offer() -> void :
	if is_instance_valid( _arrival_offer ) :
		return
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var card : PanelContainer = PanelContainer.new()
	card.set_script( load( "res://scenes/ui/first_arrival/arrival_offer_card.gd" ) )
	ui_layer.add_child( card )
	_arrival_offer = card
	card.connect( "started", Callable( self, "start_first_arrival" ) )
	card.connect( "declined", func() -> void : FirstArrival.decline() )


## Run the opening on this world: ten people and a StarShade drive in at dawn.
func start_first_arrival( season : String = "spring" ) -> Dictionary :
	var res : Dictionary = await FirstArrival.begin( self, { "season": season, "force": false } )
	if not bool( res.get( "ok", false ) ) :
		show_toast( "The arrival did not start: %s." % str( res.get( "reason", "unknown" ) ), ToastUI.Level.WARN, 6.0 )
	return res


## "Show me around": the feature tour (core/tour/) on THIS world, live — title
## cards and captions, no screenshots kept apart from the heroes, Esc ends it
## after the current stop. The stops are the ones authored for this world
## when it is one of the tour's three (HarnessRegistry aliases); any other
## world gets the open-ground set, and a stop whose feature is not on this
## site simply moves on.
var _feature_tour : Node = null


func is_feature_tour_running() -> bool :
	return is_instance_valid( _feature_tour )


func start_feature_tour() -> void :
	if is_feature_tour_running() :
		return
	var director := TourDirector.new()
	director.name = "FeatureTour"
	director.live = true
	director.shots_dir = "user://screenshots/tour_live"
	director.audit_mode = "off"
	var rec := WorldSession.active_record()
	var alias := ""
	for a in HarnessRegistry.WORLD_ALIASES.keys() :
		var picked := HarnessRegistry.pick_world( str( a ), [ rec ] )
		if not picked.is_empty() :
			alias = str( a )
			break
	director.world_alias = alias if not alias.is_empty() else "burningman"
	director.world_label = SitePrivacy.place( WorldStore.display_name( rec ) ) if not rec.is_empty() else ""
	_feature_tour = director
	add_child( director )
	await director.run()
	if is_instance_valid( director ) :
		director.queue_free()
	_feature_tour = null


func _queue_first_run_hint_toasts() -> void :
	var hints := [
		"Press G for the systems graph; 🎯 Mission on the timeline starts Challenge 1.",
		"Interact with the SoI pin (O) to open Snowglobe and resize your radius.",
		"The ⚡💧🍎♻ chips on the timeline show whether each loop closes — click one for the System Review.",
		"Press F1 for controls and tips, or Show me around for a guided tour.",
	]
	for i in hints.size() :
		var delay : float = 4.0 + float( i ) * 5.0
		get_tree().create_timer( delay ).timeout.connect(
			show_toast.bind( hints[ i ], ToastUI.Level.INFO, 6.0 ), CONNECT_ONE_SHOT )


func _setup_baked_placed_props_ui() -> void :
	if find_child( "TerrainLoader", true, false ) != null :
		return
	_ensure_placed_props_ui()


func _ensure_placed_props_ui() -> void :
	if _placed_props_ui != null and is_instance_valid( _placed_props_ui ) :
		return
	var ui_layer := get_node_or_null( "UILayer" )
	if ui_layer == null :
		return
	var existing := ui_layer.get_node_or_null( "PlacedPropsUI" )
	if existing != null :
		_placed_props_ui = existing as Control
		return
	var edit_ui := Control.new()
	edit_ui.name = "PlacedPropsUI"
	edit_ui.set_anchors_and_offsets_preset( Control.PRESET_FULL_RECT )
	edit_ui.set_script( PLACED_PROPS_UI_SCRIPT )
	ui_layer.add_child( edit_ui )
	_placed_props_ui = edit_ui

## Build this map's placed lights. Generated maps rebuild again from
## TerrainLoader once the site is known (the lights file is keyed by site);
## built-in scenes have no loader, so this is the only call they get.
func _build_placed_lights() -> void :
	if get_node_or_null( "TerrainLoader" ) == null :
		PlacedLightService.ensure_built( self )

## Setup crisis event UI
func _setup_crisis_event_ui() -> void :
	# Create crisis event UI if it doesn't exist
	if not is_instance_valid( crisis_event_ui ) :
		var ui_scene := preload( "res://crisis_events/crisis_event_ui.tscn" )
		if ui_scene != null :
			var ui := ui_scene.instantiate()
			if ui != null :
				# Add to UILayer
				var ui_layer := get_node_or_null( "UILayer" )
				if ui_layer != null :
					ui_layer.add_child( ui )
					crisis_event_ui = ui
				else :
					# Fallback: add directly to main
					add_child( ui )
					crisis_event_ui = ui

## Connect all EUC/vehicle nodes to the player
func _connect_vehicles() -> void :
	# Find all nodes with the euc_vehicle.gd script attached
	_connect_vehicles_recursive( self )
	# Also connect charging stations
	_connect_charging_stations_recursive( self )

func _connect_vehicles_recursive( node : Node ) -> void :
	if node == null :
		return
	
	# Check if this node has vehicle signals
	if node.has_signal( "player_entered_range" ) and node.has_signal( "player_exited_range" ) :
		node.player_entered_range.connect( _on_vehicle_player_entered )
		node.player_exited_range.connect( _on_vehicle_player_exited )
	
	for child in node.get_children() :
		_connect_vehicles_recursive( child )

func _connect_charging_stations_recursive( node : Node ) -> void :
	if node == null :
		return
	
	# Check if this node has charging station signals
	if node.has_signal( "euc_entered_range" ) and node.has_signal( "euc_exited_range" ) :
		node.euc_entered_range.connect( _on_charging_station_euc_entered )
		node.euc_exited_range.connect( _on_charging_station_euc_exited )
	
	for child in node.get_children() :
		_connect_charging_stations_recursive( child )

func _on_vehicle_player_entered( vehicle : Node3D ) -> void :
	if is_instance_valid( player ) and player.has_method( "on_vehicle_nearby" ) :
		player.on_vehicle_nearby( vehicle )

func _on_vehicle_player_exited( vehicle : Node3D ) -> void :
	if is_instance_valid( player ) and player.has_method( "on_vehicle_left_range" ) :
		player.on_vehicle_left_range( vehicle )

func _on_charging_station_euc_entered( station : Node3D, _euc : Node3D ) -> void :
	if is_instance_valid( player ) and player.has_method( "on_charging_station_nearby" ) :
		player.on_charging_station_nearby( station )

func _on_charging_station_euc_exited( station : Node3D ) -> void :
	if is_instance_valid( player ) and player.has_method( "on_charging_station_left_range" ) :
		player.on_charging_station_left_range( station )

# ==================== FIRE EXTINGUISHER PICKUP SYSTEM ====================

## Spawn fire extinguisher pickups at strategic locations in buildings
func _spawn_fire_extinguisher_pickups() -> void :
	if Engine.is_editor_hint() :
		return
	
	var gr_pickups := GameplayRulesImpl.from_node( self )
	if gr_pickups == null or not gr_pickups.is_fire_tools_enabled() :
		return
	
	var pickup_scene := load( "res://gameplay/player_tools/fire_extinguisher_pickup.tscn" ) as PackedScene
	if pickup_scene == null :
		push_warning( "[Main] Could not load fire extinguisher pickup scene" )
		return
	
	var pickup_locations : Array = []
	if scenario_config != null and not scenario_config.extinguisher_pickups.is_empty() :
		pickup_locations = scenario_config.extinguisher_pickups
	else :
		# Define pickup locations (wall-mounted positions in buildings)
		# Format: Vector3 position, String display name
		pickup_locations = [
		# LinkageLab area - near charging station
		{ "position": Vector3( -7.0, 1.2, 21.0 ), "name": "LinkageLab Extinguisher" },
		# Near the Mars Aerial structure entrance
		{ "position": Vector3( -15.0, 1.2, 38.0 ), "name": "Mars Aerial Extinguisher 1" },
		# Another spot in the Mars Aerial area
		{ "position": Vector3( -10.0, 1.2, 45.0 ), "name": "Mars Aerial Extinguisher 2" },
		# Near Appa / golf cart area
		{ "position": Vector3( -18.0, 1.2, 55.0 ), "name": "Workshop Extinguisher" },
		]

	for loc in pickup_locations :
		var pickup := pickup_scene.instantiate() as Node3D
		if pickup != null :
			if pickup.has_method( "set" ) and "display_name" in pickup :
				pickup.display_name = loc["name"]
			# add_child BEFORE setting global_position — global transforms require the
			# node to be inside the tree (otherwise !is_inside_tree() warnings).
			add_child( pickup )
			pickup.global_position = loc["position"]

# ==================== CHALLENGE RUNNER ====================

## Lazy-create ChallengeRunner (Main child) and wire HUD signals.
func _setup_challenge_runner() -> void :
	if Engine.is_editor_hint() :
		return
	if is_instance_valid( challenge_runner ) :
		return
	var runner_script := load( "res://gameplay/challenge_runner.gd" ) as GDScript
	if runner_script == null :
		return
	var runner: Node = runner_script.new()
	runner.name = "ChallengeRunner"
	add_child( runner )
	challenge_runner = runner
	_wire_challenge_runner_signals()


func _wire_challenge_runner_signals() -> void :
	if not is_instance_valid( challenge_runner ) :
		return
	if challenge_runner.has_signal( "challenge_toast" ) \
			and not challenge_runner.is_connected( "challenge_toast", Callable( self, "_on_challenge_toast" ) ) :
		challenge_runner.connect( "challenge_toast", Callable( self, "_on_challenge_toast" ) )
	if challenge_runner.has_signal( "challenge_started" ) \
			and not challenge_runner.is_connected( "challenge_started", Callable( self, "_on_challenge_started" ) ) :
		challenge_runner.connect( "challenge_started", Callable( self, "_on_challenge_started" ) )
	if challenge_runner.has_signal( "challenge_tick" ) \
			and not challenge_runner.is_connected( "challenge_tick", Callable( self, "_on_challenge_tick" ) ) :
		challenge_runner.connect( "challenge_tick", Callable( self, "_on_challenge_tick" ) )
	if challenge_runner.has_signal( "challenge_won" ) \
			and not challenge_runner.is_connected( "challenge_won", Callable( self, "_on_challenge_won" ) ) :
		challenge_runner.connect( "challenge_won", Callable( self, "_on_challenge_won" ) )
	if challenge_runner.has_signal( "challenge_failed" ) \
			and not challenge_runner.is_connected( "challenge_failed", Callable( self, "_on_challenge_failed" ) ) :
		challenge_runner.connect( "challenge_failed", Callable( self, "_on_challenge_failed" ) )
	if challenge_runner.has_signal( "challenge_aborted" ) \
			and not challenge_runner.is_connected( "challenge_aborted", Callable( self, "_on_challenge_aborted" ) ) :
		challenge_runner.connect( "challenge_aborted", Callable( self, "_on_challenge_aborted" ) )


func _timeline_ui() -> Node :
	return get_node_or_null( "UILayer/TimelineUI" )


## Settings opened on one page ("Home Assistant", "Lighting", …).
func open_settings_page( title: String ) -> void :
	var tl := _timeline_ui()
	if tl != null and tl.has_method( "open_settings_page" ) :
		tl.call( "open_settings_page", title )


## Home Assistant Live links (scenes/ui/ha_links_modal.gd), optionally opened
## on one tracked value (an HaTargets id). The links belong to the graph's
## HAEntityLinker, so the modal needs the graph view.
var _ha_links_modal : Node = null

func open_ha_links( target_id: String = "" ) -> void :
	var g := ServiceLocator.graph()
	var linker : Node = g.get( "_ha_linker" ) if g != null else null
	if linker == null :
		show_toast( "Live links need the system graph — load a world first.", ToastUI.Level.WARN )
		return
	if linker.has_method( "refresh_subscriptions" ) :
		linker.call( "refresh_subscriptions" )
	if _ha_links_modal == null or not is_instance_valid( _ha_links_modal ) :
		var script := load( "res://scenes/ui/ha_links_modal.gd" ) as Script
		if script == null :
			return
		_ha_links_modal = Node.new()
		_ha_links_modal.name = "HaLinksModal"
		_ha_links_modal.set_script( script )
		add_child( _ha_links_modal )
	_ha_links_modal.call( "open_on", linker, target_id )


## The optimizer (F-008, core/optimizer/): a loop that simulates the next
## days as they are and with changed automations, and keeps what beats them
## for the player to keep or decline. Its dock and pill live in
## scenes/ui/optimizer/. Not made under the headless sim kernel.
var _optimizer : Node = null
var _optimizer_dock : Control = null
var _optimizer_pill : Control = null

func _setup_optimizer() -> void :
	if SimkitMode.active() :
		return
	_optimizer = OptimizerLoop.new()
	_optimizer.name = "Optimizer"
	add_child( _optimizer )
	_optimizer.call( "setup", self )
	var ui := get_node_or_null( "UILayer" )
	var pill_script := load( "res://scenes/ui/optimizer/optimizer_pill.gd" ) as Script
	if ui != null and pill_script != null :
		_optimizer_pill = Button.new()
		_optimizer_pill.set_script( pill_script )
		_optimizer_pill.name = "OptimizerPill"
		ui.add_child( _optimizer_pill )
		_optimizer_pill.call( "setup", _optimizer, self )


func optimizer() -> Node :
	return _optimizer


## The village (F-056, core/village/): a world with a charter lives it a
## sim-day at a time; its charter and chronicle windows are in scenes/ui/village/.
var _village : Node = null
var _village_pill : Control = null
var _village_window : Node = null
var _village_chronicle : Node = null

func _setup_village() -> void :
	if SimkitMode.active() :
		return
	_village = VillageRuntime.new()
	_village.name = "Village"
	add_child( _village )
	_village.call( "setup", self )
	var ui := get_node_or_null( "UILayer" )
	var pill_script := load( "res://scenes/ui/village/village_pill.gd" ) as Script
	if ui != null and pill_script != null :
		_village_pill = Button.new()
		_village_pill.set_script( pill_script )
		_village_pill.name = "VillagePill"
		ui.add_child( _village_pill )
		_village_pill.call( "setup", _village, self )


func village() -> Node :
	return _village


## The charter window (goals, the agenda, money). tab: "charter" | "agenda" | "money".
func open_village_charter( tab: String = "" ) -> Node :
	if _village == null :
		return null
	if _village_window == null or not is_instance_valid( _village_window ) :
		_village_window = _make_village_window( "res://scenes/ui/village/charter_window.gd", "VillageCharter" )
	if _village_window != null :
		_village_window.call( "open", tab )
	return _village_window


## The chronicle window: the year as bullet points by month.
func open_village_chronicle() -> Node :
	if _village == null :
		return null
	if _village_chronicle == null or not is_instance_valid( _village_chronicle ) :
		_village_chronicle = _make_village_window( "res://scenes/ui/village/chronicle_window.gd", "VillageChronicle" )
	if _village_chronicle != null :
		_village_chronicle.call( "open" )
	return _village_chronicle


func _make_village_window( path: String, node_name: String ) -> Node :
	var script := load( path ) as Script
	var ui := get_node_or_null( "UILayer" )
	if script == null or ui == null :
		return null
	var w := Node.new()
	w.set_script( script )
	w.name = node_name
	ui.add_child( w )
	w.call( "setup", _village, self )
	return w


## Open (or close) the optimizer dock. Returns the dock.
func open_optimizer( start: bool = false ) -> Control :
	if _optimizer == null :
		return null
	if _optimizer_dock == null or not is_instance_valid( _optimizer_dock ) :
		var script := load( "res://scenes/ui/optimizer/optimizer_dock.gd" ) as Script
		var ui := get_node_or_null( "UILayer" )
		if script == null or ui == null :
			return null
		_optimizer_dock = PanelContainer.new()
		_optimizer_dock.set_script( script )
		_optimizer_dock.name = "OptimizerDock"
		ui.add_child( _optimizer_dock )
		_optimizer_dock.call( "setup", _optimizer, self )
	_optimizer_dock.call( "open" )
	if start and not bool( _optimizer.call( "is_running" ) ) :
		_optimizer.call( "start" )
	return _optimizer_dock


var _solar_access_dock : Control = null

## What the Site Report shows of this world's last sun and shade study, {} = none.
func solar_access_report() -> Dictionary :
	if _solar_access_dock != null and is_instance_valid( _solar_access_dock ) :
		return _solar_access_dock.call( "report" )
	return SolarAccessReport.read( SolarAccessReport.path_for_view( ServiceLocator.graph(), "json" ) )


## Sun and shade: open the dock (its options come first, or the last finished
## study with `results`). Returns it.
func open_solar_access( results : bool = false ) -> Control :
	if _solar_access_dock == null or not is_instance_valid( _solar_access_dock ) :
		var script := load( "res://scenes/ui/solar_access_dock.gd" ) as Script
		var ui := get_node_or_null( "UILayer" )
		if script == null or ui == null :
			return null
		_solar_access_dock = PanelContainer.new()
		_solar_access_dock.set_script( script )
		_solar_access_dock.name = "SolarAccessDock"
		ui.add_child( _solar_access_dock )
		_solar_access_dock.call( "setup", self )
	_solar_access_dock.call( "open" )
	if results :
		_solar_access_dock.call( "show_results" )
	return _solar_access_dock


func toggle_solar_access() -> void :
	if _solar_access_dock != null and is_instance_valid( _solar_access_dock ) and _solar_access_dock.visible :
		_solar_access_dock.call( "close" )
	else :
		open_solar_access()


func toggle_optimizer() -> void :
	if _optimizer_dock != null and is_instance_valid( _optimizer_dock ) and _optimizer_dock.visible :
		_optimizer_dock.call( "close" )
	else :
		open_optimizer()


## ⧉ Compare (scenes/ui/experiment/compare_view.gd): simulate a past span of
## this world and lay it over what really happened. `selection` is the
## timeline's Ctrl-drag range (NAN = none). One window at a time.
var _compare_view : Node = null

## `opts`: {mode: "calibration" | "ab", a, b: variant ids ("current" or a
## fork id), run: bool}.
## `selection`: [start, end] absolute hours as a PackedFloat64Array (a
## Vector2 is accepted but float32 has already rounded it to 2 h).
## A toast when designs from AI tools are waiting in user://simkit/inbox.
func _notify_ai_inbox() -> void :
	var inbox := load( "res://core/simkit/simkit_inbox.gd" )
	var n : int = int( inbox.call( "count" ) ) if inbox != null else 0
	if n > 0 :
		show_toast( I18n.f("{value} from your AI tools: open Compare (⧉ on the timeline) → A vs B → From AI tools.", {"value": UiText.count( n, "design" )}) )


func open_compare_view( selection: Variant = PackedFloat64Array( [ NAN, NAN ] ), opts: Dictionary = {} ) -> Node :
	if _compare_view != null and is_instance_valid( _compare_view ) :
		if not opts.is_empty() and _compare_view.has_method( "apply_opts" ) :
			_compare_view.call( "apply_opts", opts )
		return _compare_view
	var script := load( "res://scenes/ui/experiment/compare_view.gd" ) as Script
	if script == null :
		return null
	_compare_view = Node.new()
	_compare_view.name = "CompareView"
	_compare_view.set_script( script )
	add_child( _compare_view )
	_compare_view.call( "open_on", self, selection, opts )
	return _compare_view


## Edit an experiment fork in the graph view (scenes/ui/experiment/
## fork_edit_bar.gd owns the session; Done comes back to Compare).
var _fork_edit_bar : Node = null

func edit_experiment_fork( fork_id: String ) -> bool :
	if _fork_edit_bar != null and is_instance_valid( _fork_edit_bar ) :
		show_toast( "A fork is already being edited.", ToastUI.Level.WARN )
		return false
	var gv := ServiceLocator.graph()
	var script := load( "res://scenes/ui/experiment/fork_edit_bar.gd" ) as Script
	if gv == null or script == null :
		return false
	if _compare_view != null and is_instance_valid( _compare_view ) and _compare_view.has_method( "close" ) :
		_compare_view.call( "close" )
	_fork_edit_bar = CanvasLayer.new()
	_fork_edit_bar.name = "ForkEditBar"
	_fork_edit_bar.set_script( script )
	add_child( _fork_edit_bar )
	if not bool( _fork_edit_bar.call( "start", self, gv, fork_id ) ) :
		_fork_edit_bar.queue_free()
		_fork_edit_bar = null
		show_toast( "That fork cannot be edited right now (the tutorial or another fork is open).", ToastUI.Level.WARN )
		return false
	return true


## The inspector's "A/B this automation": a fork of the world WITHOUT that
## automation, compared with the world as it is over the next week.
func ab_test_automation( item_id: String, auto_id: String ) -> void :
	var gv := ServiceLocator.graph()
	var m: Object = gv.get( "model" ) if gv != null else null
	if m == null :
		return
	var path := ExperimentStore.path_for_view( gv )
	if path.is_empty() :
		show_toast( "Experiments need a world — load one first.", ToastUI.Level.WARN )
		return
	var graph: Dictionary = m.call( "serialize" )
	var without := ExperimentStore.without_automation( graph, item_id, auto_id )
	if without.is_empty() :
		show_toast( "Save the automation first, then A/B it.", ToastUI.Level.WARN )
		return
	var alias := ExperimentStore.automation_alias( graph, item_id, auto_id )
	var store := ExperimentStore.load_from( path )
	# One fork per automation: asking again refreshes it from the world now.
	var name := I18n.f("Without “{alias}”", {"alias": alias})
	var fid := store.find_by_name( name )
	if fid.is_empty() :
		fid = store.add_fork( name, without, "The world as it is, minus one automation." )
	else :
		store.set_fork_graph( fid, without )
	store.save_to( path )
	open_compare_view( Vector2( NAN, NAN ), {"mode": "ab", "a": ExperimentStore.CURRENT, "b": fid,
		"span": "next_7d", "run": true} )


## One-click device presets (HaPresets) for the Live links window.
func open_ha_presets( target_id: String = "" ) -> void :
	var g := ServiceLocator.graph()
	var linker : Node = g.get( "_ha_linker" ) if g != null else null
	var script := load( "res://scenes/ui/ha_presets_modal.gd" ) as Script
	if linker == null or script == null :
		return
	var m := Node.new()
	m.set_script( script )
	add_child( m )
	m.call( "open_on", linker, target_id )


func open_challenge_picker() -> void :
	var tl := _timeline_ui()
	if tl != null and tl.has_method( "_open_challenge_picker" ) :
		tl.call( "_open_challenge_picker" )


func _on_challenge_toast( message: String, level: int ) -> void :
	show_toast( message, level )


func _on_challenge_started( id: String, def: Variant ) -> void :
	var tl := _timeline_ui()
	if tl != null and tl.has_method( "on_challenge_started" ) :
		tl.call( "on_challenge_started", id, def )


func _on_challenge_tick( id: String, metrics: Dictionary, elapsed_h: float ) -> void :
	var tl := _timeline_ui()
	if tl != null and tl.has_method( "on_challenge_tick" ) :
		tl.call( "on_challenge_tick", id, metrics, elapsed_h )


func _on_challenge_won( id: String, result: Dictionary ) -> void :
	var tl := _timeline_ui()
	if tl != null and tl.has_method( "on_challenge_finished" ) :
		tl.call( "on_challenge_finished" )
	if tl != null and tl.has_method( "show_challenge_result" ) :
		tl.call( "show_challenge_result", id, true, result )
	var score := float( result.get( "score", 0.0 ) )
	var extra := " — new best!" if bool( result.get( "new_best", false ) ) else ""
	show_toast( I18n.f("Challenge won! Score {score}{extra}", {"score": "%.0f" % score, "extra": extra}), ToastUI.Level.OK, 7.0 )


func _on_challenge_failed( id: String, reason: String ) -> void :
	var tl := _timeline_ui()
	if tl != null and tl.has_method( "on_challenge_finished" ) :
		tl.call( "on_challenge_finished" )
	var payload := {"reason": reason}
	if is_instance_valid( challenge_runner ) and challenge_runner.has_method( "last_metrics" ) :
		payload["metrics"] = challenge_runner.call( "last_metrics" )
	if tl != null and tl.has_method( "show_challenge_result" ) :
		tl.call( "show_challenge_result", id, false, payload )
	var label := ChallengeDef.reason_label(reason)
	show_toast(I18n.f("Challenge failed — {label}", {"label": label}), ToastUI.Level.ERROR, 7.0)


func _on_challenge_aborted( _id: String ) -> void :
	var tl := _timeline_ui()
	if tl != null and tl.has_method( "on_challenge_finished" ) :
		tl.call( "on_challenge_finished" )


func start_challenge( challenge_id: String ) -> bool :
	if not is_instance_valid( challenge_runner ) :
		_setup_challenge_runner()
	if not is_instance_valid( challenge_runner ) :
		return false
	if challenge_runner.has_method( "start_challenge_id" ) :
		return bool( challenge_runner.call( "start_challenge_id", challenge_id ) )
	return false


func abort_challenge() -> void :
	if is_instance_valid( challenge_runner ) and challenge_runner.has_method( "abort_challenge" ) :
		challenge_runner.call( "abort_challenge" )


# ==================== CRISIS EVENT SYSTEM ====================

## Setup crisis event manager and scan for burnable meshes
func _setup_crisis_events() -> void :
	if Engine.is_editor_hint() :
		return
	
	# Create crisis event manager if it doesn't exist
	if not is_instance_valid( crisis_event_manager ) :
		var manager_script := load( "res://crisis_events/crisis_event_manager.gd" ) as GDScript
		if manager_script != null :
			var manager: Node = manager_script.new()
			manager.name = "CrisisEventManager"
			add_child( manager )
			crisis_event_manager = manager
	
	# Initialize crisis event manager
	if is_instance_valid( crisis_event_manager ) :
		# Register fire event type
		var fire_event_script := load( "res://crisis_events/fire/fire_event.gd" ) as GDScript
		if fire_event_script != null :
			crisis_event_manager.register_event_type( fire_event_script, 1.0, "Fire" )
		
		# Add to group for easy access
		crisis_event_manager.add_to_group( "crisis_event_manager" )
	
	var gr_crisis := GameplayRulesImpl.from_node( self )
	if gr_crisis == null or not gr_crisis.is_crisis_events_enabled() :
		return
	
	if scenario_config != null and not scenario_config.burnable_scan_node_paths.is_empty() :
		for path_str in scenario_config.burnable_scan_node_paths :
			var scan_root : Node = get_node_or_null( NodePath( path_str ) )
			if scan_root == null :
				scan_root = get_node_or_null( path_str )
			if is_instance_valid( scan_root ) :
				_scan_for_burnables( scan_root )
		return
	
	if is_instance_valid( structure ) :
		_scan_for_burnables( structure )
	
	var mars_aerial := get_node_or_null( "Mars 2026 - Aerial Located" )
	if is_instance_valid( mars_aerial ) :
		_scan_for_burnables( mars_aerial )

## Recursively scan for MeshInstance3D nodes and add BurnableComponent
func _scan_for_burnables( node : Node ) -> void :
	if node == null :
		return
	
	# Check if this is a MeshInstance3D
	if node is MeshInstance3D :
		var mesh_inst : MeshInstance3D = node as MeshInstance3D
		
		# Check if it already has a BurnableComponent
		var has_burnable := false
		for child in mesh_inst.get_children() :
			if child is BurnableComponent :
				has_burnable = true
				break
		
		# Check if it uses wood material
		if not has_burnable :
			var is_wood := _check_if_wood_material( mesh_inst )
			
			# Add BurnableComponent if it's wood
			if is_wood :
				var burnable_script := load( "res://crisis_events/fire/burnable_component.gd" ) as GDScript
				if burnable_script != null :
					var burnable_comp: Node3D = burnable_script.new()
					mesh_inst.add_child( burnable_comp )
					burnable_comp.name = "BurnableComponent"
	
	# Recursively check children
	for child in node.get_children() :
		_scan_for_burnables( child )

## Check if a mesh instance uses wood/plywood material
func _check_if_wood_material( mesh_inst : MeshInstance3D ) -> bool :
	# Check surface material overrides
	for i in range( mesh_inst.get_surface_override_material_count() ) :
		var mat := mesh_inst.get_surface_override_material( i )
		if mat != null :
			if _check_material_for_plywood( mat ) :
				return true
	
	# Check mesh material
	if mesh_inst.mesh != null :
		var mesh_mat := mesh_inst.mesh.surface_get_material( 0 )
		if mesh_mat != null :
			if _check_material_for_plywood( mesh_mat ) :
				return true
	
	return false

## Check if a material uses plywood texture
func _check_material_for_plywood( mat : Material ) -> bool :
	if mat == null :
		return false
	
	# Check material resource path
	var mat_path := mat.resource_path
	if "Wood034" in mat_path or "plywood" in mat_path.to_lower() :
		return true
	
	# Check if material uses the plywood texture
	if mat is StandardMaterial3D :
		var std_mat := mat as StandardMaterial3D
		# Check albedo texture
		if std_mat.albedo_texture != null :
			var tex_path := std_mat.albedo_texture.resource_path
			if "Mars 2026 - Aerial Located_14" in tex_path :
				return true
			if "Wood034" in tex_path or "plywood" in tex_path.to_lower() :
				return true
	
	return false
