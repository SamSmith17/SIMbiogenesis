class_name HouseHearthFire
extends Node3D

## The fire in a house's fireplace (HouseFireplace): flames and a few sparks over the
## logs, and a warm flickering light, on the FIRE cosmetic clock (SimFxRate) so they
## dance faster as the sim speeds up and hang still while it is paused. It stands in
## the firebox; the node is made by HouseInteriorBuilder.attach for every lit fireplace.
## Local frame: +X along the wall (the firebox's width), origin on the firebox floor.

const _FLAME_AMOUNT := 40
const _SPARK_AMOUNT := 6
const _LIGHT_ENERGY := 1.6
const _LIGHT_RANGE_M := 5.5
const _LIGHT_FADE_M := 40.0

var _main: Node = null
var _flames: GPUParticles3D
var _sparks: GPUParticles3D
var _light: OmniLight3D
var _flick := 0.0
var _width := 0.9
var _height := 0.75
var _depth := 0.4


## w / h / depth = the firebox's opening width, height and depth (metres).
func configure(w: float, h: float, depth: float) -> void:
	_width = maxf(w, 0.2)
	_height = maxf(h, 0.2)
	_depth = maxf(depth, 0.1)


func _ready() -> void:
	_main = _find_main()
	_build()


func _find_main() -> Node:
	var n: Node = self
	while n != null:
		if n.has_method("get_absolute_hours"):
			return n
		n = n.get_parent()
	return null


func _build() -> void:
	var lw := minf(_width * 0.7, 0.75)
	_flames = _make_particles("Flames", _FLAME_AMOUNT, 0.55, 0.16,
		Color(1.0, 0.86, 0.45, 0.95), Color(1.0, 0.42, 0.08, 0.7), Color(0.5, 0.08, 0.02, 0.0))
	var fm := _flames.process_material as ParticleProcessMaterial
	fm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	fm.emission_box_extents = Vector3(lw * 0.45, 0.03, minf(_depth * 0.25, 0.1))
	fm.direction = Vector3.UP
	fm.spread = 8.0
	fm.initial_velocity_min = 0.35
	fm.initial_velocity_max = 0.7
	fm.gravity = Vector3(0.0, 0.4, 0.0)
	fm.scale_min = 0.7
	fm.scale_max = 1.3
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.6))
	curve.add_point(Vector2(0.3, 1.0))
	curve.add_point(Vector2(1.0, 0.1))
	var ct := CurveTexture.new()
	ct.curve = curve
	fm.scale_curve = ct
	_flames.position = Vector3(0.0, 0.16, 0.0)
	add_child(_flames)

	_sparks = _make_particles("Sparks", _SPARK_AMOUNT, 0.9, 0.02,
		Color(1.0, 0.8, 0.4, 1.0), Color(1.0, 0.45, 0.1, 0.9), Color(0.6, 0.1, 0.0, 0.0))
	var sm := _sparks.process_material as ParticleProcessMaterial
	sm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	sm.emission_box_extents = Vector3(lw * 0.35, 0.02, 0.05)
	sm.direction = Vector3.UP
	sm.spread = 20.0
	sm.initial_velocity_min = 0.6
	sm.initial_velocity_max = 1.2
	sm.gravity = Vector3(0.0, -0.3, 0.0)
	_sparks.position = Vector3(0.0, 0.22, 0.0)
	add_child(_sparks)

	_light = OmniLight3D.new()
	_light.name = "Warmth"
	_light.light_color = Color(1.0, 0.55, 0.22)
	_light.omni_range = _LIGHT_RANGE_M
	_light.omni_attenuation = 1.4
	_light.shadow_enabled = false
	_light.light_energy = _LIGHT_ENERGY
	_light.distance_fade_enabled = true
	_light.distance_fade_begin = _LIGHT_FADE_M
	_light.distance_fade_length = 15.0
	_light.position = Vector3(0.0, minf(_height * 0.55, 0.45), 0.0)
	add_child(_light)


func _make_particles(nm: String, amount: int, life: float, size: float,
		c0: Color, c1: Color, c2: Color) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = nm
	p.amount = amount
	p.lifetime = life
	p.emitting = true
	p.local_coords = false
	p.visibility_aabb = AABB(Vector3(-1, -0.2, -1), Vector3(2, 2, 2))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	var grad := Gradient.new()
	grad.set_color(0, c0)
	grad.set_color(1, c2)
	grad.add_point(0.45, c1)
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size * 1.5)
	var qm := StandardMaterial3D.new()
	qm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	qm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	qm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	qm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	qm.vertex_color_use_as_albedo = true
	qm.albedo_color = Color(3.0, 2.6, 2.2)       # HDR: the glow pass blooms it
	qm.cull_mode = BaseMaterial3D.CULL_DISABLED
	qm.disable_fog = true
	var soft := GradientTexture2D.new()
	soft.fill = GradientTexture2D.FILL_RADIAL
	soft.fill_from = Vector2(0.5, 0.5)
	soft.fill_to = Vector2(1.0, 0.5)
	var sg := Gradient.new()
	sg.set_color(0, Color(1, 1, 1, 1))
	sg.set_color(1, Color(1, 1, 1, 0))
	soft.gradient = sg
	soft.width = 32
	soft.height = 32
	qm.albedo_texture = soft
	quad.material = qm
	p.draw_pass_1 = quad
	return p


func _process(delta: float) -> void:
	var rate := SimFxRate.rate(_main, SimFxRate.SYS_FIRE) if _main != null else 1.0
	_flames.speed_scale = rate
	_sparks.speed_scale = rate
	_flick += delta * rate
	var f := 0.8 + 0.12 * sin(_flick * 10.0) + 0.08 * sin(_flick * 21.3 + 1.1)
	_light.light_energy = _LIGHT_ENERGY * f
