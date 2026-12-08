class_name VegWindDebris
extends Node3D

## Leaves, needles and twigs streaming past the camera in strong wind
## (F-048 slice 4). The rules are VegWindLook's; the wind is what
## VegetationWindDriver last pushed to the trees (so a check's override and a
## hazard's look floor apply here too, and nothing here feeds the sim).
##
## One camera-following GPUParticles3D that is never destroyed (DustSmokeVfx's
## pattern), bounded at AMOUNT_MAX. In ordinary wind it costs nothing: the
## emitter is off and this node does not process. A Timer looks at the wind
## twice a second and wakes it.
##
## Off: under the graphics tier's gate (RenderProfile.veg_profile
## "wind_debris"), indoors (ShelterFx: an enclosed room), with no trees near,
## and with "Show vegetation" off (this node sits under Terrain and is hidden
## with the plants). Paused world: the particles stand still.

const AMOUNT_MAX := 2400
const LIFETIME_S := 1.6
const CHECK_S := 0.5
## How often the trees round the camera are counted while the wind is up.
const CENSUS_S := 2.0
const CENSUS_RADIUS_M := 70.0
## The box the debris starts in: low, from the ground to about canopy
## height, NOT round the camera's own height (a drone high up sees it below).
const EMIT_HALF := Vector3(14.0, 5.0, 14.0)
const EMIT_UP_M := 5.5
const SHADER := preload("res://vegetation/veg_wind_debris.gdshader")
## Symmetric and wide: the emitter sits upwind of the camera.
const VIS_AABB := AABB(Vector3(-140, -60, -140), Vector3(280, 120, 280))
const EASE_PER_S := 2.0
## An amount at or under this is none (a gust that only just touches the threshold).
const IDLE_BELOW := 0.002

var enabled := true

var _loader: Node = null
var _particles: GPUParticles3D
var _mat: ParticleProcessMaterial
var _draw: ShaderMaterial
var _ground_y := NAN
var _timer: Timer
var _blend := 0.0
var _target := 0.0
var _trees := 0
var _broadleaf := 0.5
var _census_at_ms := -1000000
var _census_xz := Vector2(INF, INF)
var _speed_ms := 0.0


func bind_loader(loader: Node) -> void:
	_loader = loader


func set_enabled(on: bool) -> void:
	enabled = on
	if not on:
		_go_idle()


func _ready() -> void:
	_setup()
	set_process(false)
	_timer = Timer.new()
	_timer.wait_time = CHECK_S
	_timer.autostart = true
	_timer.timeout.connect(_check)
	add_child(_timer)


## Checks and probes: {emitting, amount, target, speed_ms, trees,
## broadleaf_share, processing, enabled}.
func state() -> Dictionary:
	return {
		"emitting": is_emitting(),
		"amount": _blend,
		"target": _target,
		"speed_ms": _speed_ms,
		"trees": _trees,
		"broadleaf_share": _broadleaf,
		"processing": is_processing(),
		"enabled": enabled,
	}


func is_emitting() -> bool:
	return _particles != null and is_instance_valid(_particles) and _particles.emitting


## Looks now instead of at the next timer tick (checks).
func check_now() -> void:
	_census_at_ms = -1000000
	_check()


func _driver() -> Node:
	if not is_inside_tree():
		return null
	return get_node_or_null("/root/VegetationWindDriver")


func _wind() -> Dictionary:
	var d := _driver()
	if d == null or not d.has_method("state"):
		return {}
	var s: Variant = d.call("state")
	return s as Dictionary if s is Dictionary else {}


func _main() -> Node:
	var tree := get_tree()
	return tree.get_first_node_in_group("main_scene") if tree != null else null


## Debris left in the air when a hazard's snow lies on everything (0..1): loose
## leaves and twigs are under it (estimate).
static func snow_keep(snow: float) -> float:
	return lerpf(1.0, 0.15, clampf(snow, 0.0, 1.0)) if is_finite(snow) else 1.0


func _snow_look(main: Node) -> float:
	if main == null or not main.has_method("winter_look_state"):
		return 0.0
	return float((main.call("winter_look_state") as Dictionary).get("snow", 0.0))


## The slow look: is there enough wind, vegetation and open air for debris?
func _check() -> void:
	if not enabled or not is_visible_in_tree():
		_go_idle()
		return
	var w := _wind()
	var speed := float(w.get("speed_ms", 0.0))
	var gust := float(w.get("gust_ms", speed))
	# Nothing can be in the air below the threshold even in the strongest gust.
	if w.is_empty() or VegWindLook.debris_amount(maxf(speed, gust)) <= IDLE_BELOW:
		_target = 0.0
		if _blend <= 0.002:
			_go_idle()
		return
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	if cam == null:
		_go_idle()
		return
	_census(cam.global_position)
	if _trees <= 0:
		_target = 0.0
		if _blend <= 0.002:
			_go_idle()
		return
	if not is_processing():
		set_process(true)


func _census(pos: Vector3) -> void:
	var now := Time.get_ticks_msec()
	var xz := Vector2(pos.x, pos.z)
	if now - _census_at_ms < int(CENSUS_S * 1000.0) and xz.distance_to(_census_xz) < 25.0:
		return
	_census_at_ms = now
	_census_xz = xz
	_trees = 0
	_ground_y = NAN
	if _loader == null or not is_instance_valid(_loader):
		return
	if _loader.has_method("ground_height_at"):
		_ground_y = float(_loader.call("ground_height_at", pos.x, pos.z))
	if _loader.has_method("forest_census_within"):
		var c: Dictionary = _loader.call("forest_census_within", pos.x, pos.z, CENSUS_RADIUS_M)
		_trees = int(c.get("trees", 0))
		var known := int(c.get("broadleaf", 0)) + int(c.get("conifer", 0))
		_broadleaf = float(c.get("broadleaf", 0)) / float(known) if known > 0 else 0.5
	elif _loader.has_method("forest_trees_within"):
		_trees = int(_loader.call("forest_trees_within", pos.x, pos.z, CENSUS_RADIUS_M))


func _go_idle() -> void:
	_target = 0.0
	_blend = 0.0
	if _particles != null and is_instance_valid(_particles) and _particles.emitting:
		_particles.emitting = false
	if is_processing():
		set_process(false)


func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	var w := _wind()
	if cam == null or w.is_empty() or not enabled or not is_visible_in_tree():
		_go_idle()
		return
	var main := _main()
	var paused := SimFxRate.is_paused(main)
	# A paused world is still: the leaves hang where they were.
	_particles.speed_scale = 0.0 if paused else 1.0
	if paused:
		return
	var speed := float(w.get("speed_ms", 0.0))
	var gi := float(w.get("gust_intensity", 0.0))
	var dir: Vector2 = w.get("direction", Vector2(0.0, 1.0))
	var drift: Vector2 = w.get("drift", Vector2.ZERO)
	var cp := cam.global_position
	# The wind HERE: debris comes with the gust band that bends the trees.
	_speed_ms = VegWindLook.local_speed(speed, gi, Vector2(cp.x, cp.z), drift, dir)
	var keep := 1.0
	var shelter: Node = main.get_node_or_null("ShelterFx") if main != null else null
	if shelter != null and shelter.has_method("gains"):
		# "fog" = 1 - enclosed: nothing blows through a closed room.
		keep = float((shelter.call("gains") as Dictionary).get("fog", 1.0))
	var season: Dictionary = {}
	if main != null and main.has_method("get_season_signals"):
		var sv: Variant = main.call("get_season_signals")
		if sv is Dictionary:
			season = sv
	# Bare broadleaves shed only twigs: less in the air.
	var leafy := lerpf(1.0, lerpf(0.45, 1.0, clampf(float(season.get("leaf_coverage", 1.0)), 0.0, 1.0)),
		_broadleaf)
	_target = VegWindLook.debris_amount(_speed_ms) * VegWindLook.debris_presence(_trees) \
			* clampf(keep, 0.0, 1.0) * leafy * snow_keep(_snow_look(main))
	_blend = lerpf(_blend, _target, 1.0 - exp(-delta * EASE_PER_S))
	if _blend <= 0.002:
		if _particles.emitting:
			_particles.emitting = false
		if _target <= IDLE_BELOW:
			set_process(false)
		return
	if not _particles.emitting:
		_particles.emitting = true
	_particles.amount_ratio = clampf(_blend, 0.0, 1.0)
	# Carried along the wind at its speed: the box sits upwind so the stream
	# crosses the camera about half way through each particle's life.
	var d3 := Vector3(dir.x, 0.0, dir.y)
	var carry := maxf(_speed_ms, 4.0)
	var base_y := _ground_y if is_finite(_ground_y) else cp.y - 1.7
	global_position = Vector3(cp.x, base_y + EMIT_UP_M, cp.z) - d3 * (carry * LIFETIME_S * 0.45)
	_mat.direction = d3
	_mat.initial_velocity_min = carry * 0.7
	_mat.initial_velocity_max = carry * 1.05
	var cols := VegWindLook.debris_colors(season)
	_draw.set_shader_parameter("debris_leaf_color", cols["leaf"])
	_draw.set_shader_parameter("debris_needle_color", cols["needle"])
	_draw.set_shader_parameter("debris_twig_color", cols["twig"])
	# Bare broadleaves shed twigs, not leaves.
	var cover := clampf(float(season.get("leaf_coverage", 1.0)), 0.0, 1.0)
	_draw.set_shader_parameter("debris_broadleaf", _broadleaf * cover)
	_draw.set_shader_parameter("debris_twig_share",
		lerpf(VegWindLook.DEBRIS_TWIG_SHARE, 0.6, _broadleaf * (1.0 - cover)))
	_draw.set_shader_parameter("debris_wind", d3)
	_draw.set_shader_parameter("debris_speed", _speed_ms)


func _setup() -> void:
	_particles = GPUParticles3D.new()
	_particles.name = "Debris"
	_particles.amount = AMOUNT_MAX
	_particles.amount_ratio = 0.0
	_particles.lifetime = LIFETIME_S
	_particles.randomness = 0.5
	_particles.emitting = false
	_particles.local_coords = false
	_particles.fixed_fps = 30
	_particles.interpolate = true
	_particles.visibility_aabb = VIS_AABB
	_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_mat = ParticleProcessMaterial.new()
	_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_mat.emission_box_extents = EMIT_HALF
	_mat.direction = Vector3(0, 0, 1)
	_mat.spread = 9.0
	_mat.initial_velocity_min = 10.0
	_mat.initial_velocity_max = 16.0
	# Mostly carried; it sinks a little and tumbles.
	_mat.gravity = Vector3(0.0, -1.6, 0.0)
	# Size, shape, colour and tumble are the draw shader's, from the particle's number.
	_mat.turbulence_enabled = true
	_mat.turbulence_noise_strength = 2.2
	_mat.turbulence_noise_scale = 3.0
	# The influence is applied EVERY step: at the default 0.1 the stream is
	# scrambled into random directions in a third of a second and never reaches
	# the camera (worse the stronger the wind, as it starts further upwind).
	_mat.turbulence_influence_min = 0.004
	_mat.turbulence_influence_max = 0.016
	_particles.process_material = _mat
	_particles.draw_pass_1 = _debris_mesh()
	add_child(_particles)


## One unit quad shared by every particle; veg_wind_debris.gdshader gives each
## its shape (from the atlas), size, colour and tumble.
func _debris_mesh() -> QuadMesh:
	var m := QuadMesh.new()
	m.size = Vector2.ONE
	_draw = ShaderMaterial.new()
	_draw.shader = SHADER
	_draw.set_shader_parameter("debris_atlas",
		ImageTexture.create_from_image(VegWindLook.debris_atlas_image()))
	var asp := VegWindLook.DEBRIS_ASPECT
	var lo := VegWindLook.DEBRIS_LEN_MIN
	var hi := VegWindLook.DEBRIS_LEN_MAX
	_draw.set_shader_parameter("debris_aspect", Vector4(asp[0], asp[1], asp[2], asp[3]))
	_draw.set_shader_parameter("debris_len_min", Vector4(lo[0], lo[1], lo[2], lo[3]))
	_draw.set_shader_parameter("debris_len_max", Vector4(hi[0], hi[1], hi[2], hi[3]))
	_draw.set_shader_parameter("debris_twig_share", VegWindLook.DEBRIS_TWIG_SHARE)
	_draw.set_shader_parameter("debris_lifetime", LIFETIME_S)
	m.material = _draw
	return m
