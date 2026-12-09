class_name TornadoView
extends Node3D
## One tornado drawn (F-048 slice 6b): three boxes drawn by tornado_volume.gdshader (the funnel, the
## wall cloud's underside, the dust cloud) and one MultiMesh of bits whirling round its foot
## (tornado_bits.gdshader, "Bits": seen within BITS_REACH_M). Placed at the vortex's ground point;
## its shape comes from TornadoLook. TornadoVfx owns one per tornado in sight; the
## look studio (tools/diag/tornado_look_diag.gd) uses it alone.

const SHADER := preload("res://core/storms/tornado_volume.gdshader")
const BITS_SHADER := preload("res://core/storms/tornado_bits.gdshader")
const PARTS := ["funnel", "wall", "debris"]
const BITS := 700
const BITS_REACH_M := 2500.0

var _bits: MultiMeshInstance3D
var _bits_mat: ShaderMaterial

var _mi: Dictionary = {}
var _mat: Dictionary = {}


func _init() -> void:
	for i in PARTS.size():
		var key: String = PARTS[i]
		var mi := MeshInstance3D.new()
		mi.name = key.capitalize()
		mi.mesh = BoxMesh.new()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_meta("skip_prop_collision", true)
		var m := ShaderMaterial.new()
		m.shader = SHADER
		m.set_shader_parameter("part", i)
		# The wall cloud first (its upper part darkens the sky behind it, read from the screen, which
		# holds no transparent object), then the funnel over it, then the debris over its foot.
		m.render_priority = [1, 0, 2][i]
		mi.material_override = m
		add_child(mi)
		_mi[key] = mi
		_mat[key] = m
	_bits = MultiMeshInstance3D.new()
	_bits.name = "Bits"
	_bits.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bits.set_meta("skip_prop_collision", true)
	_bits.visibility_range_end = BITS_REACH_M
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	mm.mesh = quad
	mm.instance_count = BITS
	# Where each bit flies is in its custom data (hashed, the same every time); the shader moves it.
	var st := 12345
	for i in BITS:
		var c := [0.0, 0.0, 0.0, 0.0]
		for k in 4:
			st = (st * 1103515245 + 12345) & 0x7fffffff
			c[k] = float(st >> 8) / float(0x7fffff)
		mm.set_instance_transform(i, Transform3D.IDENTITY)
		mm.set_instance_custom_data(i, Color(c[0], c[1], c[2], c[3]))
	_bits.multimesh = mm
	_bits_mat = ShaderMaterial.new()
	_bits_mat.shader = BITS_SHADER
	_bits.material_override = _bits_mat
	add_child(_bits)


func set_noise(tex: Texture3D) -> void:
	for k in _mat:
		(_mat[k] as ShaderMaterial).set_shader_parameter("noise_tex", tex)


## `lk` from TornadoLook.look / shape; `t_fx` cosmetic seconds; `light` {sun_dir, sun_col, sun_vis,
## haze_density, haze_col, exposure, quality, min_px_r}.
func apply(lk: Dictionary, t_fx: float, light: Dictionary) -> void:
	var bx := TornadoLook.boxes(lk)
	var o := global_position
	var amt := {"funnel": float(lk["funnel_amt"]), "wall": float(lk["wall_amt"]), "debris": float(lk["deb_amt"])}
	for key: String in PARTS:
		var mi: MeshInstance3D = _mi[key]
		var b: Array = bx[key]
		var lo: Vector3 = b[0]
		var hi: Vector3 = b[1]
		var on := float(amt[key]) > 0.002
		mi.visible = on
		if not on:
			continue
		(mi.mesh as BoxMesh).size = hi - lo
		mi.position = (lo + hi) * 0.5
		var m: ShaderMaterial = _mat[key]
		m.set_shader_parameter("org", o)
		m.set_shader_parameter("bmin", lo)
		m.set_shader_parameter("bmax", hi)
		m.set_shader_parameter("t_fx", t_fx)
		for u: String in ["h_top", "r0", "r1", "tip", "spin", "funnel_amt", "wall_r", "wall_bot", "wall_top",
				"wall_amt", "deb_r", "deb_h", "deb_amt"]:
			m.set_shader_parameter(u, float(lk[u]))
		m.set_shader_parameter("bend", lk["bend"])
		for u: String in ["sun_dir", "sun_col", "sun_vis", "haze_density", "haze_col", "haze_cap", "exposure", "quality", "min_px_r"]:
			if light.has(u):
				m.set_shader_parameter(u, light[u])
	_bits.visible = float(lk["deb_amt"]) > 0.05
	if _bits.visible:
		var dr := float(lk["deb_r"])
		var dh := float(lk["deb_h"])
		_bits.custom_aabb = AABB(Vector3(-dr, -2.0, -dr), Vector3(dr * 2.0, dh * 1.4 + 4.0, dr * 2.0))
		_bits_mat.set_shader_parameter("t_fx", t_fx)
		_bits_mat.set_shader_parameter("foot", Vector2.ZERO)
		_bits_mat.set_shader_parameter("amt", float(lk["deb_amt"]))
		for u: String in ["spin", "r0", "deb_r", "deb_h"]:
			_bits_mat.set_shader_parameter(u, float(lk[u]))
		for u: String in ["exposure", "min_px_r"]:
			if light.has(u):
				_bits_mat.set_shader_parameter(u, light[u])


func material(part: String) -> ShaderMaterial:
	return _mat.get(part)
