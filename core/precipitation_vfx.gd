class_name PrecipitationVfx
extends Node3D

## Rain streaks, snowflakes, hailstones and ice crystals in the air round the
## eye. Rain and the weather's own snow are driven by SolarUI (update_frame);
## Main lays an extreme-weather LOOK over them (set_look: a blizzard's snow, a
## storm's rain and hail, a cold snap's diamond dust; rules in WinterLook).
## The look only RAISES what is drawn. It never reaches a rain gauge.
##
## Snow lives in WORLD space and is carried by the wind. Its emitter's lifetime
## is fixed (changing a lifetime restarts an emitter): the emitter's own clock
## (speed_scale) carries the flakes' real speed instead, see
## WinterLook.snow_emitter. Everything stands still while the sim is paused.

const PRECIP_THRESHOLD_MMH := 0.01
const RAIN_RATE_HEAVY_MMH := 15.0
const SNOW_RATE_HEAVY_CMH := 2.0
const RAIN_AMOUNT_MAX := 14000
const SNOW_AMOUNT_MAX := 9000
const HAIL_AMOUNT_MAX := 1400
const DUST_AMOUNT_MAX := 500
const LERP_SPEED := 5.0
## Half-extents of the 3D spawn box — tall & symmetric so precip fills sky + ground view.
const EMIT_HALF := Vector3(42.0, 58.0, 42.0)
## Symmetric culling AABB (Godot defaults were biased below centre → horizon clip).
const VIS_AABB := AABB(Vector3(-65, -65, -65), Vector3(130, 130, 130))

## --- rain physics (what a given rain rate LOOKS like) ------------------------
## Drop size: Marshall & Palmer (1948) give the median-volume drop diameter
## D0 = 0.89 R^0.21 mm (R in mm/h). The drops you SEE are the big end of the
## distribution, so the drawn diameter is VISIBLE_DROP_FACTOR x D0.
## Fall speed: Atlas, Srivastava & Sekhon (1973), v = 9.65 - 10.3 exp(-0.6 D)
## m/s for D in mm (terminal velocity; drops do not accelerate in the box).
## Count: the water flux is R = N x drop volume x fall speed, so the number of
## visible drops in the air goes as R / (D^3 v) ~ R^0.37 / v, normalised to a
## violent 50 mm/h downpour.
## Rate classes: AMS Glossary — light < 2.5 mm/h, moderate < 7.6, heavy < 50,
## violent beyond (the same bands NpcWeatherGate uses).
const VISIBLE_DROP_FACTOR := 1.6
const RAIN_DENSITY_REF_MMH := 50.0
## Streak length = the distance a drop falls in this time — a camera-shutter
## exposure, so fast heavy drops draw long and slow drizzle draws short.
const STREAK_EXPOSURE_S := 0.05
## Drawn streak width per mm of drop diameter (a 3 mm drop draws ~2.4 cm wide —
## exaggerated over the real 3 mm so drops survive at screen resolution).
const STREAK_WIDTH_PER_MM := 0.011
## Wind at drop height from the 10 m wind: log law, z0 = 3 cm (open ground):
## ln(2/0.03) / ln(10/0.03) = 0.72. Drops reach the air's horizontal speed
## within a few metres, so they travel with it.
const WIND_2M_FACTOR := 0.72
## Rain spawn box round the camera (half extents). Drops live long enough to
## cross it top to bottom at their own fall speed. Kept tight round the eye:
## a drop past ~15 m is sub-pixel anyway, and a big box spread a heavy
## downpour so thin it read as a few stray streaks.
const RAIN_EMIT_HALF := Vector3(13.0, 9.0, 13.0)
const RAIN_SHADER := preload("res://core/rain_streak.gdshader")
const PARTICLE_SHADER := preload("res://core/precip_particle.gdshader")

## --- roofs stop the rain (F-007) ---------------------------------------------
## A heightfield of everything drawn over the camera, captured top-down on the
## GPU: a drop below it (under a roof, a deck, a vehicle's roof, the ground)
## is hidden on contact, so rain stops exactly at the roofs on screen and still
## falls past a doorway. Vegetation is left out (VEG_RENDER_LAYER): rain falls
## through canopies as before. Only Forward+ runs particle collision; on the
## Compatibility fallback the rain is as it was.
const ROOF_FIELD_HALF := Vector3(32.0, 60.0, 32.0)
## The field re-renders only when it moves; it moves in steps of this.
const ROOF_FIELD_SNAP_M := 4.0
## Layers the field captures: everything but vegetation and the POI name tags.
const ROOF_FIELD_MASK := 0xFFFFF & ~(1 << 17) & ~(1 << 18)
## Set false to let rain fall through roofs again (A/B benches).
static var roofs_stop_precip := true

var _roof_field: GPUParticlesCollisionHeightField3D
## Checks and the tour: draw this kind ("rain" | "snow") at this rate whatever
## the weather says ("" = follow the weather).
var force_kind := ""
var force_rate := 0.0

var rain_particles: GPUParticles3D
var snow_particles: GPUParticles3D
var hail_particles: GPUParticles3D
var dust_particles: GPUParticles3D

## Graphics tier (RenderProfile.weather_look_profile): share of the particles
## drawn, and whether hail and diamond dust are drawn at all.
var quality_scale := 1.0
var hail_enabled := true
var dust_enabled := true

var _rain_mat: ParticleProcessMaterial
var _snow_mat: ParticleProcessMaterial
var _rain_mesh: QuadMesh
var _rain_mat3d: ShaderMaterial
## Smoothed log rain rate (a 1 mm/h step should not snap the look).
var _rain_log_rate := log(PRECIP_THRESHOLD_MMH)
var _rain_wind_ms := 0.0
var _rain_wind_dir := Vector2.ZERO
var _snow_mesh: QuadMesh
var _snow_mat3d: ShaderMaterial
var _snow_vel := Vector3(0.0, -1.0, 0.0)
var _snow_state: Dictionary = {}
var _hail_mat: ParticleProcessMaterial
var _hail_mat3d: ShaderMaterial
var _hail_blend := 0.0
var _hail_state: Dictionary = {}
var _dust_mat: ParticleProcessMaterial
var _dust_mat3d: ShaderMaterial
var _dust_blend := 0.0
## The extreme-weather look (WinterLook.of) and where and how it is drawn.
var _look: Dictionary = {}
var _look_on := false
var _look_wind_dir := Vector2.ZERO
var _look_wind_ms := 0.0
var _look_cam := Vector3.ZERO
var _daylight := 1.0
var _paused := false
var _last_update_frame := -1000
var _rain_blend := 0.0
var _snow_blend := 0.0
var _active_kind := "none"


func _ready() -> void:
	_setup_rain()
	_setup_snow()
	_setup_hail()
	_setup_dust()
	_setup_roof_field()


func _setup_roof_field() -> void:
	_roof_field = GPUParticlesCollisionHeightField3D.new()
	_roof_field.name = "RoofField"
	_roof_field.top_level = true
	_roof_field.size = ROOF_FIELD_HALF * 2.0
	# 64 m across in 1024 texels: 6 cm, finer than a roof's overhang.
	_roof_field.resolution = GPUParticlesCollisionHeightField3D.RESOLUTION_1024
	_roof_field.update_mode = GPUParticlesCollisionHeightField3D.UPDATE_MODE_WHEN_MOVED
	_roof_field.cull_mask = ROOF_FIELD_MASK
	add_child(_roof_field)
	_apply_roof_collision()


## Turns the drops' collision on or off to follow `roofs_stop_precip`.
func _apply_roof_collision() -> void:
	var mode := ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT if roofs_stop_precip 		else ParticleProcessMaterial.COLLISION_DISABLED
	for m in [_rain_mat, _snow_mat, _dust_mat]:
		if m != null and m.collision_mode != mode:
			m.collision_mode = mode
			m.collision_use_scale = false
	for p in [rain_particles, snow_particles, dust_particles]:
		if p != null:
			p.collision_base_size = 0.02
	# Hail bounces off whatever it lands on (a roof, the ground) and so never
	# falls indoors either.
	var hail_mode := ParticleProcessMaterial.COLLISION_RIGID if roofs_stop_precip \
		else ParticleProcessMaterial.COLLISION_DISABLED
	if _hail_mat != null and _hail_mat.collision_mode != hail_mode:
		_hail_mat.collision_mode = hail_mode
		_hail_mat.collision_use_scale = false
	if _roof_field != null:
		_roof_field.visible = roofs_stop_precip and (_active_kind != "none"
			or _hail_blend > 0.002 or _dust_blend > 0.002)


## Where the field stands for a camera at `pos`: snapped so it re-renders only
## every few metres. Pure.
static func roof_field_origin(pos: Vector3) -> Vector3:
	var s := ROOF_FIELD_SNAP_M
	return Vector3(snappedf(pos.x, s), snappedf(pos.y, s), snappedf(pos.z, s))


func _setup_rain() -> void:
	rain_particles = GPUParticles3D.new()
	rain_particles.name = "RainParticles"
	rain_particles.amount = RAIN_AMOUNT_MAX
	rain_particles.amount_ratio = 0.0
	rain_particles.lifetime = 4.0
	rain_particles.emitting = false
	# World space: drops keep falling where they are while the player walks
	# through them (they used to ride along with the camera).
	rain_particles.local_coords = false
	rain_particles.visibility_aabb = VIS_AABB

	_rain_mat = ParticleProcessMaterial.new()
	_rain_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_rain_mat.emission_box_extents = RAIN_EMIT_HALF
	_rain_mat.direction = Vector3(0, -1, 0)
	_rain_mat.spread = 1.5
	_rain_mat.initial_velocity_min = 6.0
	_rain_mat.initial_velocity_max = 6.0
	_rain_mat.gravity = Vector3.ZERO
	# Each drop's Y axis follows its velocity; the streak shader draws along it.
	_rain_mat.particle_flag_align_y = true
	_rain_mat.scale_min = 1.0
	_rain_mat.scale_max = 1.0
	rain_particles.process_material = _rain_mat

	_rain_mesh = QuadMesh.new()
	_rain_mesh.size = Vector2.ONE
	_rain_mat3d = ShaderMaterial.new()
	_rain_mat3d.shader = RAIN_SHADER
	_rain_mesh.material = _rain_mat3d
	rain_particles.draw_pass_1 = _rain_mesh
	add_child(rain_particles)


func _setup_snow() -> void:
	snow_particles = GPUParticles3D.new()
	snow_particles.name = "SnowParticles"
	snow_particles.amount = SNOW_AMOUNT_MAX
	snow_particles.amount_ratio = 0.0
	# Set once and never again: see the header.
	snow_particles.lifetime = WinterLook.SNOW_LIFE_S
	snow_particles.emitting = false
	# World space: a flake keeps falling where it is while the player walks.
	snow_particles.local_coords = false
	snow_particles.visibility_aabb = VIS_AABB

	_snow_mat = ParticleProcessMaterial.new()
	_snow_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_snow_mat.emission_box_extents = WinterLook.SNOW_BOX_HALF
	_snow_mat.direction = Vector3(0, -1, 0)
	_snow_mat.spread = 3.0
	var set_speed := WinterLook.SNOW_PATH_M / WinterLook.SNOW_LIFE_S
	_snow_mat.initial_velocity_min = set_speed * 0.9
	_snow_mat.initial_velocity_max = set_speed * 1.1
	_snow_mat.gravity = Vector3.ZERO
	# Each flake's Y axis follows its velocity; the shader streaks along it.
	_snow_mat.particle_flag_align_y = true
	_snow_mat.scale_min = 1.0
	_snow_mat.scale_max = 1.0
	# No particle turbulence (a 3D noise per flake per step): the shader's flutter
	# makes calm flakes wander, and a gale carries them straight.
	snow_particles.process_material = _snow_mat

	_snow_mesh = QuadMesh.new()
	_snow_mesh.size = Vector2.ONE
	_snow_mat3d = ShaderMaterial.new()
	_snow_mat3d.shader = PARTICLE_SHADER
	_snow_mat3d.set_shader_parameter("pp_streak", true)
	_snow_mat3d.set_shader_parameter("pp_soft", 1.0)
	_snow_mat3d.set_shader_parameter("pp_size_var", 0.55)
	_snow_mat3d.set_shader_parameter("pp_light_floor", 0.07)
	_snow_mesh.material = _snow_mat3d
	snow_particles.draw_pass_1 = _snow_mesh
	add_child(snow_particles)


func _setup_hail() -> void:
	hail_particles = GPUParticles3D.new()
	hail_particles.name = "HailParticles"
	hail_particles.amount = HAIL_AMOUNT_MAX
	hail_particles.amount_ratio = 0.0
	hail_particles.lifetime = WinterLook.HAIL_LIFE_S
	hail_particles.emitting = false
	hail_particles.local_coords = false
	hail_particles.visibility_aabb = VIS_AABB
	hail_particles.collision_base_size = 0.02

	_hail_mat = ParticleProcessMaterial.new()
	_hail_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_hail_mat.emission_box_extents = Vector3(12.0, 1.5, 12.0)
	_hail_mat.emission_shape_offset = Vector3(0.0, WinterLook.HAIL_SPAWN_UP_M, 0.0)
	_hail_mat.direction = Vector3(0, -1, 0)
	_hail_mat.spread = 2.0
	_hail_mat.initial_velocity_min = 10.0
	_hail_mat.initial_velocity_max = 12.0
	# Real gravity, so a stone that bounces comes down again.
	_hail_mat.gravity = Vector3(0.0, -9.8, 0.0)
	# Each stone's Y axis follows its velocity: it is drawn a little streaked.
	_hail_mat.particle_flag_align_y = true
	_hail_mat.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	_hail_mat.collision_bounce = WinterLook.HAIL_BOUNCE
	_hail_mat.collision_friction = 0.5
	_hail_mat.collision_use_scale = false
	hail_particles.process_material = _hail_mat

	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE
	_hail_mat3d = ShaderMaterial.new()
	_hail_mat3d.shader = PARTICLE_SHADER
	_hail_mat3d.set_shader_parameter("pp_streak", true)
	_hail_mat3d.set_shader_parameter("pp_soft", 0.0)
	_hail_mat3d.set_shader_parameter("pp_size_var", 0.6)
	_hail_mat3d.set_shader_parameter("pp_light_floor", 0.08)
	_hail_mat3d.set_shader_parameter("pp_near_m", 0.3)
	_hail_mat3d.set_shader_parameter("pp_color", Color(0.9, 0.92, 0.95, 0.95))
	mesh.material = _hail_mat3d
	hail_particles.draw_pass_1 = mesh
	add_child(hail_particles)


func _setup_dust() -> void:
	dust_particles = GPUParticles3D.new()
	dust_particles.name = "DiamondDust"
	dust_particles.amount = DUST_AMOUNT_MAX
	dust_particles.amount_ratio = 0.0
	dust_particles.lifetime = WinterLook.DUST_LIFE_S
	dust_particles.emitting = false
	dust_particles.local_coords = false
	dust_particles.visibility_aabb = VIS_AABB

	_dust_mat = ParticleProcessMaterial.new()
	_dust_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_dust_mat.emission_box_extents = WinterLook.DUST_BOX_HALF
	_dust_mat.direction = Vector3(0, -1, 0)
	_dust_mat.spread = 25.0
	_dust_mat.initial_velocity_min = WinterLook.DUST_FALL_MS * 0.6
	_dust_mat.initial_velocity_max = WinterLook.DUST_FALL_MS * 1.4
	_dust_mat.gravity = Vector3.ZERO
	dust_particles.process_material = _dust_mat

	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE
	_dust_mat3d = ShaderMaterial.new()
	_dust_mat3d.shader = PARTICLE_SHADER
	_dust_mat3d.set_shader_parameter("pp_streak", false)
	_dust_mat3d.set_shader_parameter("pp_soft", 1.0)
	_dust_mat3d.set_shader_parameter("pp_size", 0.014)
	_dust_mat3d.set_shader_parameter("pp_length", 0.014)
	_dust_mat3d.set_shader_parameter("pp_size_var", 0.5)
	_dust_mat3d.set_shader_parameter("pp_sparkle", 1.0)
	_dust_mat3d.set_shader_parameter("pp_light_floor", 0.0)
	_dust_mat3d.set_shader_parameter("pp_color", Color(1.0, 1.0, 1.0, 1.0))
	mesh.material = _dust_mat3d
	dust_particles.draw_pass_1 = mesh
	add_child(dust_particles)


## Drawn (visible) drop diameter in mm at a rain rate. Marshall & Palmer D0.
static func drop_diameter_mm(rate_mmh: float) -> float:
	var r := maxf(rate_mmh, PRECIP_THRESHOLD_MMH) if is_finite(rate_mmh) else PRECIP_THRESHOLD_MMH
	return VISIBLE_DROP_FACTOR * 0.89 * pow(r, 0.21)


## Terminal fall speed (m/s) of a drop of diameter d_mm. Atlas et al. 1973.
static func terminal_velocity_ms(d_mm: float) -> float:
	var d := maxf(d_mm, 0.0) if is_finite(d_mm) else 0.0
	return maxf(9.65 - 10.3 * exp(-0.6 * d), 0.5)


## Visible drops in the air relative to a violent 50 mm/h downpour (0..1).
static func rain_density_ratio(rate_mmh: float) -> float:
	if not is_finite(rate_mmh) or rate_mmh <= PRECIP_THRESHOLD_MMH:
		return 0.0
	var f := func(r: float) -> float:
		return pow(r, 0.37) / terminal_velocity_ms(drop_diameter_mm(r))
	return clampf(float(f.call(rate_mmh)) / float(f.call(RAIN_DENSITY_REF_MMH)), 0.0, 1.0)


## AMS rain-rate class name.
static func rain_class(rate_mmh: float) -> String:
	if not is_finite(rate_mmh) or rate_mmh <= PRECIP_THRESHOLD_MMH:
		return "none"
	if rate_mmh < 2.5:
		return "light"
	if rate_mmh < 7.6:
		return "moderate"
	if rate_mmh < 50.0:
		return "heavy"
	return "violent"


## Everything the rain draws at a rate and a 10 m wind (m/s) blowing toward
## `wind_dir_xz` (unit, world XZ): drop diameter, fall speed, the drop's full
## velocity (slanted by the wind), streak size, how many drops and how opaque.
## Pure, so the look is pinned offline.
static func rain_look(rate_mmh: float, wind10_ms: float, wind_dir_xz: Vector2) -> Dictionary:
	var d := drop_diameter_mm(rate_mmh)
	var vt := terminal_velocity_ms(d)
	var w := maxf(wind10_ms, 0.0) * WIND_2M_FACTOR if is_finite(wind10_ms) else 0.0
	var dir := wind_dir_xz.normalized() if wind_dir_xz.length() > 0.001 else Vector2.ZERO
	var vel := Vector3(dir.x * w, -vt, dir.y * w)
	var speed := vel.length()
	var density := rain_density_ratio(rate_mmh)
	return {
		"class": rain_class(rate_mmh),
		"diameter_mm": d,
		"fall_ms": vt,
		"velocity": vel,
		"speed_ms": speed,
		"slant_deg": rad_to_deg(atan2(w, vt)),
		"width_m": d * STREAK_WIDTH_PER_MM,
		"length_m": speed * STREAK_EXPOSURE_S,
		"density": density,
		# Bigger drops are more opaque; a curtain of them reads denser still.
		"alpha": clampf(0.22 + 0.11 * d + 0.25 * density, 0.0, 0.9),
	}


static func rain_intensity_t(rate_mmh: float) -> float:
	if rate_mmh <= PRECIP_THRESHOLD_MMH:
		return 0.0
	var lo := log(maxf(PRECIP_THRESHOLD_MMH, 0.001))
	var hi := log(RAIN_RATE_HEAVY_MMH)
	return clampf((log(maxf(rate_mmh, PRECIP_THRESHOLD_MMH)) - lo) / (hi - lo), 0.0, 1.0)


static func snow_intensity_t(rate_cmh: float) -> float:
	if rate_cmh <= 0.01:
		return 0.0
	var lo := log(0.01)
	var hi := log(SNOW_RATE_HEAVY_CMH)
	return clampf((log(maxf(rate_cmh, 0.01)) - lo) / (hi - lo), 0.0, 1.0)


## The extreme-weather look for this frame (Main, every frame): `look` is
## WinterLook.of(hazard), the wind is the one the trees are drawn in (m/s at
## 10 m, blowing toward `wind_dir_xz`), `cam_pos` the active camera, `daylight`
## 0..1, `paused` the sim's pause. If SolarUI is not driving the weather's own
## precipitation this frame, the look is drawn from here.
func set_look(delta: float, look: Dictionary, wind_dir_xz: Vector2, wind_ms: float,
		cam_pos: Vector3, daylight: float, paused: bool) -> void:
	_look = look
	_look_on = not WinterLook.is_blank(look)
	_look_wind_dir = wind_dir_xz
	_look_wind_ms = wind_ms if is_finite(wind_ms) else 0.0
	_look_cam = cam_pos
	_daylight = clampf(daylight, 0.0, 1.0) if is_finite(daylight) else 1.0
	_paused = paused
	_apply_pause()
	if Engine.get_process_frames() - _last_update_frame > 2 and (_look_on
			or _snow_blend > 0.002 or _hail_blend > 0.002 or _dust_blend > 0.002):
		update_frame(delta, "none", 0.0, 0.0, wind_dir_xz, cam_pos, 0.0)


## Checks and probes: what is being drawn.
func state() -> Dictionary:
	return {
		"kind": _active_kind,
		"look": _look_on,
		"paused": _paused,
		"rain": {"emitting": rain_particles.emitting, "ratio": rain_particles.amount_ratio,
			"speed_scale": rain_particles.speed_scale},
		"snow": {"emitting": snow_particles.emitting, "ratio": snow_particles.amount_ratio,
			"speed_scale": snow_particles.speed_scale, "lifetime": snow_particles.lifetime,
			"local_coords": snow_particles.local_coords, "look": _snow_state},
		"hail": {"emitting": hail_particles.emitting, "ratio": hail_particles.amount_ratio,
			"speed_scale": hail_particles.speed_scale, "look": _hail_state},
		"dust": {"emitting": dust_particles.emitting, "ratio": dust_particles.amount_ratio},
	}


## A paused sim holds every particle where it is.
func _apply_pause() -> void:
	var s := 0.0 if _paused else 1.0
	for p in [rain_particles, hail_particles, dust_particles]:
		if p != null and p.speed_scale != s:
			p.speed_scale = s
	if _paused and snow_particles != null and snow_particles.speed_scale != 0.0:
		snow_particles.speed_scale = 0.0


## kind: "none" | "rain" | "snow"
## `wind_ms` is the 10 m wind speed; 0 (the old callers) means still air.
func update_frame(delta: float, kind: String, rate_mmh: float, snowfall_cmh: float,
		wind_down: Vector2, follow_pos: Vector3, wind_ms: float = 0.0) -> void:
	_last_update_frame = Engine.get_process_frames()
	var hail := 0.0
	var frost := 0.0
	var drift := 0.0
	if force_kind != "":
		kind = force_kind
		rate_mmh = force_rate
		snowfall_cmh = force_rate
	elif _look_on:
		# The look raises what the weather draws; it never adds to it.
		var p := WinterLook.precip_for(kind, rate_mmh, snowfall_cmh, _look)
		kind = str(p["kind"])
		rate_mmh = float(p["rate_mmh"])
		snowfall_cmh = float(p["snow_cmh"])
		hail = float(_look.get("hail", 0.0)) if hail_enabled else 0.0
		frost = float(_look.get("frost", 0.0)) if dust_enabled else 0.0
		drift = float(_look.get("drift", 0.0))
		# Drawn where the player is looking from, in the wind the trees show.
		follow_pos = _look_cam
		wind_ms = maxf(wind_ms if is_finite(wind_ms) else 0.0, _look_wind_ms)
		if _look_wind_dir.length() > 0.001:
			wind_down = _look_wind_dir
	_active_kind = kind
	global_position = follow_pos
	if _roof_field != null:
		_apply_roof_collision()
		var o := roof_field_origin(follow_pos)
		if _roof_field.global_position != o:
			_roof_field.global_position = o
	_rain_wind_ms = wind_ms if is_finite(wind_ms) else 0.0
	_rain_wind_dir = wind_down

	var wind3 := Vector3(wind_down.x, -1.0, wind_down.y).normalized()

	if kind == "rain":
		rain_particles.emitting = true
		if _rain_blend < 0.05:
			_rain_blend = rain_intensity_t(rate_mmh) * 0.65
			_rain_log_rate = log(maxf(rate_mmh, PRECIP_THRESHOLD_MMH))
		_update_rain(delta, rate_mmh, wind3)
		_update_snow(delta, false, 0.0, 0.0)
	elif kind == "snow":
		rain_particles.emitting = false
		rain_particles.amount_ratio = 0.0
		_update_snow(delta, true, snowfall_cmh, drift)
	else:
		rain_particles.emitting = false
		_update_rain(delta, 0.0, wind3)
		_update_snow(delta, false, 0.0, 0.0)
		rain_particles.amount_ratio = 0.0
	_update_hail(delta, hail)
	_update_dust(delta, WinterLook.diamond_dust(frost, _daylight, kind != "none"))
	_apply_pause()


func _update_rain(delta: float, rate_mmh: float, _wind3: Vector3) -> void:
	var target_t := rain_intensity_t(rate_mmh)
	var k := 1.0 - exp(-delta * LERP_SPEED)
	_rain_blend = lerpf(_rain_blend, target_t, k)
	if rate_mmh <= PRECIP_THRESHOLD_MMH:
		return
	_rain_log_rate = lerpf(_rain_log_rate, log(maxf(rate_mmh, PRECIP_THRESHOLD_MMH)), k)
	var look := rain_look(exp(_rain_log_rate), _rain_wind_ms, _rain_wind_dir)
	var vel: Vector3 = look["velocity"]
	var speed := float(look["speed_ms"])
	# Fade in with the blend so rain starting does not pop on.
	rain_particles.amount_ratio = clampf(float(look["density"]), 0.04, 1.0) * clampf(_rain_blend / 0.3, 0.0, 1.0)
	_rain_mat.direction = vel / maxf(speed, 0.001)
	_rain_mat.initial_velocity_min = speed
	_rain_mat.initial_velocity_max = speed * 1.08
	# Long enough to cross the box top to bottom at the fall speed. Changing
	# lifetime restarts the emitter, so only on a real change.
	var life := clampf(2.0 * RAIN_EMIT_HALF.y / float(look["fall_ms"]), 1.5, 12.0)
	if absf(rain_particles.lifetime - life) > life * 0.1:
		rain_particles.lifetime = life
	_rain_mat3d.set_shader_parameter("streak_width", float(look["width_m"]))
	_rain_mat3d.set_shader_parameter("streak_length", float(look["length_m"]))
	_rain_mat3d.set_shader_parameter("drop_color", Color(0.90, 0.93, 0.98, float(look["alpha"])))
	# Under a storm look the drops are lit by the storm's light, not the day's.
	_rain_mat3d.set_shader_parameter("rain_light", WinterLook.air_light(_look) if _look_on else 1.0)


## Snow: `on` false eases it out. Flakes take the wind in _rain_wind_*.
func _update_snow(delta: float, on: bool, rate_cmh: float, drift: float) -> void:
	var k := 1.0 - exp(-delta * LERP_SPEED)
	var target := WinterLook.snow_density(rate_cmh, drift) if on else 0.0
	if on and _snow_blend < 0.01:
		# Starting: begin part-way, at the wind as it is, so it does not creep in.
		_snow_blend = target * 0.5
		_snow_vel = WinterLook.snow_look(rate_cmh, _rain_wind_ms, _rain_wind_dir, drift)["velocity"]
	_snow_blend = lerpf(_snow_blend, target, k)
	if _snow_blend < 0.002 and target <= 0.0:
		_snow_blend = 0.0
		snow_particles.emitting = false
		snow_particles.amount_ratio = 0.0
		_snow_state = {}
		return
	snow_particles.emitting = true
	snow_particles.amount_ratio = clampf(_snow_blend * quality_scale, 0.0, 1.0)
	if not on:
		return
	var look := WinterLook.snow_look(rate_cmh, _rain_wind_ms, _rain_wind_dir, drift)
	_snow_vel = _snow_vel.lerp(look["velocity"] as Vector3, k)
	var em := WinterLook.snow_emitter(_snow_vel)
	_snow_mat.direction = em["direction"]
	_snow_mat.emission_shape_offset = em["offset"]
	# The emitter's clock carries the real speed (0 while the sim is paused).
	snow_particles.speed_scale = 0.0 if _paused else float(em["speed_scale"])
	var flutter := float(look["flutter"])
	_snow_mat.spread = lerpf(4.0, 9.0, flutter)
	_snow_mat3d.set_shader_parameter("pp_size", float(look["size_m"]))
	_snow_mat3d.set_shader_parameter("pp_length", float(look["length_m"]))
	_snow_mat3d.set_shader_parameter("pp_flutter", 0.12 * flutter)
	_snow_mat3d.set_shader_parameter("pp_min_angle", float(look["min_angle"]))
	_snow_mat3d.set_shader_parameter("pp_bright_var", float(look["bright_var"]))
	# In a look the flakes take the colour of the air they fly in (each a
	# little lighter or darker), so they read against a whiteout and are not
	# glowing dots in a dark storm. The weather's own snow stays white.
	var col := Color(0.96, 0.97, 1.0)
	if _look_on and _look.has("air_color") and float(_look.get("deck_cover", 0.0)) > 0.3:
		col = _look["air_color"]
	_snow_mat3d.set_shader_parameter("pp_color", Color(col.r, col.g, col.b, float(look["alpha"])))
	_snow_state = look


func _update_hail(delta: float, hail: float) -> void:
	var k := 1.0 - exp(-delta * LERP_SPEED)
	var target := WinterLook.hail_density(hail)
	_hail_blend = lerpf(_hail_blend, target, k)
	if _hail_blend < 0.002 and target <= 0.0:
		_hail_blend = 0.0
		hail_particles.emitting = false
		hail_particles.amount_ratio = 0.0
		_hail_state = {}
		return
	hail_particles.emitting = true
	hail_particles.amount_ratio = clampf(_hail_blend * quality_scale, 0.0, 1.0)
	if target <= 0.0:
		return
	var look := WinterLook.hail_look(hail, _rain_wind_ms, _rain_wind_dir)
	var vel: Vector3 = look["velocity"]
	var speed := float(look["speed_ms"])
	_hail_mat.direction = vel / maxf(speed, 0.001)
	_hail_mat.initial_velocity_min = speed * 0.8
	_hail_mat.initial_velocity_max = speed
	# Spawned upwind of the eye by as far as the wind carries a stone on its way down.
	var fall_s := WinterLook.HAIL_SPAWN_UP_M / maxf(float(look["fall_ms"]), 1.0)
	_hail_mat.emission_shape_offset = Vector3(-vel.x * fall_s, WinterLook.HAIL_SPAWN_UP_M, -vel.z * fall_s)
	var size := float(look["size_m"])
	hail_particles.collision_base_size = size * 0.5
	_hail_mat3d.set_shader_parameter("pp_size", size)
	_hail_mat3d.set_shader_parameter("pp_length", float(look["length_m"]))
	_hail_mat3d.set_shader_parameter("pp_scene_light", WinterLook.air_light(_look))
	_hail_state = look


func _update_dust(delta: float, amount: float) -> void:
	var k := 1.0 - exp(-delta * LERP_SPEED)
	_dust_blend = lerpf(_dust_blend, amount, k)
	if _dust_blend < 0.002 and amount <= 0.0:
		_dust_blend = 0.0
		dust_particles.emitting = false
		dust_particles.amount_ratio = 0.0
		return
	dust_particles.emitting = true
	dust_particles.amount_ratio = clampf(_dust_blend * quality_scale, 0.0, 1.0)
	# The crystals hang in the air and drift with a light wind.
	var w := minf(_rain_wind_ms * WinterLook.WIND_EYE_FACTOR, WinterLook.DUST_WIND_CAP_MS)
	var v := Vector3(_rain_wind_dir.x * w, -WinterLook.DUST_FALL_MS, _rain_wind_dir.y * w)
	_dust_mat.direction = v.normalized()
	_dust_mat.initial_velocity_min = v.length() * 0.6
	_dust_mat.initial_velocity_max = v.length() * 1.4
