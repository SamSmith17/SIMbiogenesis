class_name WildfireFlames
extends MultiMeshInstance3D
## The flame cards along a wildfire's burning edge (F-048 slice 8c): up to MAX_CARDS camera-facing
## strips of flame (wildfire_flame.gdshader) on the burning cells nearest the camera
## (WildfireLook.flames), overlapping into one line and lying on the ground's slope, and a
## few shadowless lights at the nearest flames. Rebuilt only when the clock or the camera moved enough;
## the tongues move on the fire's cosmetic clock in the shader.

const SHADER := preload("res://core/wildfire/wildfire_flame.gdshader")
const MAX_CARDS := 1600
const REACH_M := 2500.0
const LIGHTS := 4
const REBUILD_H := 0.01
const REBUILD_M := 40.0
## Cards a burning cell (each a strip of flame about a cell wide: they overlap into one line).
const CARDS_CELL := 3
## The ground's slope under a cell is measured over this many metres.
const SLOPE_M := 6.0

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


## `height_fn` Callable(x, z) -> ground y; `quality` 0.5 .. 1.4 scales the card count; `no_fuel_fn`
## Callable(Vector2) -> bool is true where nothing burns (a road, water, a building): no card there.
func update_flames(map: Dictionary, abs_h: float, eye: Vector3, _t_fx: float, night: float, quality: float,
		height_fn: Callable = Callable(), no_fuel_fn: Callable = Callable()) -> void:
	_mat.set_shader_parameter("night", night)
	var k := hash([map.get("ignite_h", 0.0), map.get("burned_n", 0)])
	if is_finite(_last_h) and absf(abs_h - _last_h) < REBUILD_H and eye.distance_to(_last_eye) < REBUILD_M and k == _last_key:
		_update_lights(night)
		return
	_last_h = abs_h
	_last_eye = eye
	_last_key = k
	var max_n := int(float(MAX_CARDS) * clampf(quality, 0.3, 1.4) / 1.4)
	var fl := WildfireLook.flames(map, abs_h, eye.x, eye.z, REACH_M, maxi(max_n / CARDS_CELL, 1))
	var mm := multimesh
	var cell: float = float(map.get("cell", 20.0))
	var xf: Array = []
	var cd: Array = []
	var lit: Array = []
	var has_h := height_fn.is_valid()
	var has_nf := no_fuel_fn.is_valid()
	for f: Array in fl:
		if xf.size() >= max_n:
			break
		var cx := float(f[0])
		var cz := float(f[1])
		# The ground under the cell as a plane: its height and slope (three queries a cell).
		var y0 := float(height_fn.call(cx, cz)) if has_h else 0.0
		var gx := (float(height_fn.call(cx + SLOPE_M, cz)) - y0) / SLOPE_M if has_h else 0.0
		var gz := (float(height_fn.call(cx, cz + SLOPE_M)) - y0) / SLOPE_M if has_h else 0.0
		if not is_finite(y0):
			continue
		gx = clampf(gx, -1.0, 1.0) if is_finite(gx) else 0.0
		gz = clampf(gz, -1.0, 1.0) if is_finite(gz) else 0.0
		var placed := false
		# A wall of flame where the front is; behind it only scattered flames are left.
		var age := float(f[3])
		var n_cards := CARDS_CELL if age < 0.22 else (2 if age < 0.45 else 1)
		if age > 0.6 and fposmod(float(f[4]) * 91.7, 1.0) > 1.6 - 1.6 * age:
			continue
		for c in n_cards:
			var s := float(f[4]) * 13.7 + float(c) * 0.37
			# One card a third of the cell, jittered: the strips overlap along the front.
			var ox := (fposmod(s * 7.1, 1.0) - 0.5) * cell * 0.85
			var oz := (fposmod(s * 3.3, 1.0) - 0.5) * cell * 0.85
			var x := cx + ox
			var z := cz + oz
			if has_nf and bool(no_fuel_fn.call(Vector2(x, z))):
				continue
			var h := float(f[2]) * (0.75 + 0.5 * fposmod(s * 5.3, 1.0))
			var w := maxf(cell * (0.95 + 0.3 * fposmod(s * 2.9, 1.0)), h * 0.8)
			xf.append(Transform3D(Basis(Vector3.RIGHT, Vector3(gx, 1.0, gz), Vector3.BACK), Vector3(x, y0 + gx * ox + gz * oz, z)))
			cd.append(Color(h, w, float(f[3]), fposmod(s, 1.0)))
			placed = true
		if placed and lit.size() < LIGHTS:
			lit.append([Vector3(cx, y0 + float(f[2]) * 0.6, cz), float(f[2])])
	mm.instance_count = xf.size()
	for i in xf.size():
		mm.set_instance_transform(i, xf[i])
		mm.set_instance_custom_data(i, cd[i])
	count = xf.size()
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
