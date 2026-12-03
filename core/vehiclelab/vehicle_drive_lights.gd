class_name VehicleDriveLights
extends RefCounted

## Headlights and tail lights for a living vehicle on a scheduled drive
## (F-041 P9). The builder draws the lamp lenses; this adds the light they
## throw while the vehicle drives in low light: two beams on the road ahead,
## a glare at each lens, a red glow behind. VehicleDriveRuntime shows them
## while its vehicle is on the road and the sun is low, and hides them when it
## parks. Nothing here casts a shadow.

const NODE_NAME := "DriveLights"
## The sun's altitude (degrees) under which the lights are fully on, and over
## which they are off.
const ON_BELOW_DEG := 3.0
const OFF_ABOVE_DEG := 9.0
const HEAD_COLOR := Color(1.0, 0.94, 0.8)
const TAIL_COLOR := Color(1.0, 0.12, 0.08)
const HEAD_ENERGY := 3.2
const HEAD_RANGE_M := 42.0
const HEAD_ANGLE_DEG := 30.0
const HEAD_DIP_DEG := 5.0
const TAIL_ENERGY := 0.9
const TAIL_RANGE_M := 4.5
const GLARE_M := 0.55

static var _glare_head: StandardMaterial3D = null
static var _glare_tail: StandardMaterial3D = null
static var _glare_tex: GradientTexture2D = null


## How bright the lights are for the sun's altitude: 1 at night and at dawn,
## 0 in daylight. sin_alt = the sine of the sun's altitude.
static func level_for(sin_alt: float) -> float:
	var alt := rad_to_deg(asin(clampf(sin_alt, -1.0, 1.0)))
	return 1.0 - smoothstep(ON_BELOW_DEG, OFF_ABOVE_DEG, alt)


## Where the lamps are in the vehicle's frame (front = -Z, origin on the
## ground under the middle of its length): {head: [Vector3 x2], tail: [x2]}.
static func points(design: Dictionary) -> Dictionary:
	var half := maxf(float(design.get("length_m", 6.0)), 2.0) * 0.5
	var w := clampf(float(design.get("width_m", 2.2)), 1.4, 2.6)
	var x := w * 0.5 - 0.3
	return {"head": [Vector3(-x, 0.85, -half - 0.06), Vector3(x, 0.85, -half - 0.06)],
		"tail": [Vector3(-x, 1.0, half + 0.06), Vector3(x, 1.0, half + 0.06)]}


## The lights node under `model` (the builder's root), made on first ask.
static func ensure(model: Node3D, design: Dictionary) -> Node3D:
	var have := model.get_node_or_null(NODE_NAME) as Node3D
	if have != null:
		return have
	var root := Node3D.new()
	root.name = NODE_NAME
	root.visible = false
	var pts := points(design)
	for p in pts["head"]:
		var spot := SpotLight3D.new()
		spot.position = p
		spot.rotation_degrees = Vector3(-HEAD_DIP_DEG, 0.0, 0.0)
		spot.light_color = HEAD_COLOR
		spot.light_energy = HEAD_ENERGY
		spot.spot_range = HEAD_RANGE_M
		spot.spot_angle = HEAD_ANGLE_DEG
		spot.spot_attenuation = 1.2
		spot.shadow_enabled = false
		spot.distance_fade_enabled = true
		spot.distance_fade_begin = 220.0
		spot.distance_fade_length = 60.0
		spot.set_meta("base_energy", HEAD_ENERGY)
		root.add_child(spot)
		# The card faces the camera, so it reaches half its size round its
		# middle: set that far out, the bumper and the lamp housing no longer
		# cut a notch out of it.
		root.add_child(_glare(p + Vector3(0.0, 0.0, -(0.04 + GLARE_M * 0.5)), false))
	var tl: Array = pts["tail"]
	var mid: Vector3 = ((tl[0] as Vector3) + (tl[1] as Vector3)) * 0.5
	var omni := OmniLight3D.new()
	omni.position = mid + Vector3(0.0, 0.0, 0.5)
	omni.light_color = TAIL_COLOR
	omni.light_energy = TAIL_ENERGY
	omni.omni_range = TAIL_RANGE_M
	omni.shadow_enabled = false
	omni.distance_fade_enabled = true
	omni.distance_fade_begin = 120.0
	omni.distance_fade_length = 40.0
	omni.set_meta("base_energy", TAIL_ENERGY)
	root.add_child(omni)
	for p in tl:
		root.add_child(_glare((p as Vector3) + Vector3(0.0, 0.0, 0.04 + GLARE_M * 0.35), true))
	model.add_child(root)
	return root


## Show the lights at `level` (0 hides them).
static func set_level(root: Node3D, level: float) -> void:
	if root == null:
		return
	var on := level > 0.02
	if root.visible != on:
		root.visible = on
	if not on:
		return
	for c in root.get_children():
		if c is Light3D:
			(c as Light3D).light_energy = float(c.get_meta("base_energy", 1.0)) * level
		elif c is MeshInstance3D:
			(c as MeshInstance3D).transparency = 1.0 - level


static func _glare(at: Vector3, tail: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(GLARE_M, GLARE_M) * (0.7 if tail else 1.0)
	mi.mesh = q
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.material_override = _glare_material(tail)
	mi.set_meta("skip_prop_collision", true)
	return mi


static func _glare_material(tail: bool) -> StandardMaterial3D:
	if _glare_tex == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		_glare_tex = GradientTexture2D.new()
		_glare_tex.gradient = g
		_glare_tex.fill = GradientTexture2D.FILL_RADIAL
		_glare_tex.fill_from = Vector2(0.5, 0.5)
		_glare_tex.fill_to = Vector2(1.0, 0.5)
		_glare_tex.width = 64
		_glare_tex.height = 64
	var have := _glare_tail if tail else _glare_head
	if have != null:
		return have
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.albedo_color = (TAIL_COLOR if tail else HEAD_COLOR) * (1.6 if tail else 2.2)
	m.albedo_texture = _glare_tex
	m.disable_fog = true
	m.disable_receive_shadows = true
	if tail:
		_glare_tail = m
	else:
		_glare_head = m
	return m
