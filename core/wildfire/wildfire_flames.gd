class_name WildfireFlames
extends MultiMeshInstance3D
## The flame cards along a wildfire's burning edge (F-048 slice 8c): up to MAX_CARDS camera-facing
## cards (wildfire_flame.gdshader) on the burning cells nearest the camera (WildfireLook.flames), and a
## few shadowless lights at the nearest flames. Rebuilt only when the clock or the camera moved enough;
## the tongues move on the fire's cosmetic clock in the shader.

const SHADER := preload("res://core/wildfire/wildfire_flame.gdshader")
const MAX_CARDS := 1600
const REACH_M := 2500.0
const LIGHTS := 4
const REBUILD_H := 0.01
const REBUILD_M := 40.0
## Cards a cell, by its flame height (a short grass fire is a row of small tongues).
const CARDS_TALL := 2
const CARDS_SHORT := 3

var _mat: ShaderMaterial
var _lights: Array = []
var _last_h := NAN
var _last_eye := Vector3(1e9, 0.0, 0.0)
var _last_key := 0
var count := 0


func _init() -> void:
	name = "WildfireFlames"
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var q := QuadMesh.new()
	q.size = Vector2(1.0, 1.0)
	mm.mesh = q
	multimesh = mm
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3(-1e5, -1e4, -1e5), Vector3(2e5, 2e4, 2e5))
	set_meta("skip_prop_collision", true)
	for i in LIGHTS:
		var l := OmniLight3D.new()
		l.shadow_enabled = false
		l.light_color = Color(1.0, 0.5, 0.18)
		l.omni_range = 60.0
		l.distance_fade_enabled = true
		l.distance_fade_begin = 300.0
		l.distance_fade_length = 150.0
		l.visible = false
		add_child(l)
		_lights.append(l)


## `height_fn` Callable(x, z) -> ground y; `quality` 0.5 .. 1.4 scales the card count.
func update_flames(map: Dictionary, abs_h: float, eye: Vector3, _t_fx: float, night: float, quality: float, height_fn: Callable = Callable()) -> void:
	_mat.set_shader_parameter("night", night)
	var k := hash([map.get("ignite_h", 0.0), map.get("burned_n", 0)])
	if is_finite(_last_h) and absf(abs_h - _last_h) < REBUILD_H and eye.distance_to(_last_eye) < REBUILD_M and k == _last_key:
		_update_lights(night)
		return
	_last_h = abs_h
	_last_eye = eye
	_last_key = k
	var max_n := int(float(MAX_CARDS) * clampf(quality, 0.3, 1.4) / 1.4)
	var fl := WildfireLook.flames(map, abs_h, eye.x, eye.z, REACH_M, max_n)
	var mm := multimesh
	var want := 0
	for f: Array in fl:
		want += CARDS_TALL if float(f[2]) > 4.0 else CARDS_SHORT
	want = mini(want, max_n)
	mm.instance_count = want
	var cell: float = float(map.get("cell", 20.0))
	var q := 0
	var lit: Array = []
	for f: Array in fl:
		var per := CARDS_TALL if float(f[2]) > 4.0 else CARDS_SHORT
		for c in per:
			if q >= want:
				break
			var s := float(f[4]) * 13.7 + float(c) * 0.37
			var ox := (fposmod(s * 7.1, 1.0) - 0.5) * cell * 0.9
			var oz := (fposmod(s * 3.3, 1.0) - 0.5) * cell * 0.9
			var x := float(f[0]) + ox
			var z := float(f[1]) + oz
			var y := float(height_fn.call(x, z)) if height_fn.is_valid() else 0.0
			var h := float(f[2]) * (0.75 + 0.5 * fposmod(s * 5.3, 1.0))
			mm.set_instance_transform(q, Transform3D(Basis.IDENTITY, Vector3(x, y - 0.2, z)))
			mm.set_instance_custom_data(q, Color(h, maxf(h * 0.75, 1.2) + (cell * 0.35 if per == CARDS_TALL else 0.0), float(f[3]), fposmod(s, 1.0)))
			q += 1
		if lit.size() < LIGHTS:
			var y2 := float(height_fn.call(float(f[0]), float(f[1]))) if height_fn.is_valid() else 0.0
			lit.append([Vector3(float(f[0]), y2 + float(f[2]) * 0.6, float(f[1])), float(f[2])])
	count = q
	for i in LIGHTS:
		var l: OmniLight3D = _lights[i]
		if i < lit.size():
			l.global_position = lit[i][0]
			l.omni_range = clampf(float(lit[i][1]) * 4.0 + 20.0, 25.0, 90.0)
			l.visible = true
		else:
			l.visible = false
	_update_lights(night)


func _update_lights(night: float) -> void:
	for l: OmniLight3D in _lights:
		l.light_energy = 1.5 + 6.0 * night


func clear() -> void:
	multimesh.instance_count = 0
	count = 0
	_last_h = NAN
	for l: OmniLight3D in _lights:
		l.visible = false
