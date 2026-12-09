class_name WildfirePlumeView
extends Node3D
## One wildfire's plume drawn (F-048 slice 8b): two boxes, each ray-marched by
## wildfire_plume.gdshader (the column with its cap, and the smoke layer downwind). Placed at the
## plume's ground point; its shape comes from WildfireLook.plume. WildfireVfx owns one per fire in
## sight; the look studio (tools/diag/wildfire_look_diag.gd) uses it alone.

const SHADER := preload("res://core/wildfire/wildfire_plume.gdshader")
const PARTS := ["column", "haze"]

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
		# The layer first, the column over it.
		m.render_priority = [1, 0][i]
		mi.material_override = m
		add_child(mi)
		_mi[key] = mi
		_mat[key] = m


func set_noise(tex: Texture3D) -> void:
	for k in _mat:
		(_mat[k] as ShaderMaterial).set_shader_parameter("noise_tex", tex)


## `lk` from WildfireLook.plume; `t_fx` cosmetic seconds; `light` {sun_dir, sun_col, haze_density,
## haze_col, exposure, quality, fine, night}.
func apply(lk: Dictionary, t_fx: float, light: Dictionary) -> void:
	var bx := WildfireLook.boxes(lk)
	var o := global_position
	var seed_i := int(lk.get("seed", 1))
	var noff := Vector3(float((seed_i * 37) % 101) / 101.0, float((seed_i * 53) % 103) / 103.0, float((seed_i * 71) % 107) / 107.0)
	for key: String in PARTS:
		var mi: MeshInstance3D = _mi[key]
		var b: Array = bx[key]
		var lo: Vector3 = b[0]
		var hi: Vector3 = b[1]
		var on := float(lk["amt"]) > 0.002 and (key != "haze" or float(lk["haze_amt"]) > 0.002)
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
		m.set_shader_parameter("noff", noff)
		m.set_shader_parameter("turret", turrets(noff.x))
		for u: String in ["half_len", "r0", "lean", "h_c", "h_top", "cap", "cap_r", "amt", "glow",
				"haze_h", "haze_th", "haze_len", "haze_amt"]:
			m.set_shader_parameter(u, float(lk[u]))
		m.set_shader_parameter("ax", lk["ax"])
		m.set_shader_parameter("down", lk["down"])
		for u: String in ["sun_dir", "sun_col", "haze_density", "haze_col", "exposure", "quality", "fine", "night"]:
			if light.has(u):
				m.set_shader_parameter(u, light[u])


## The cap's four turrets for one plume (worked out here once, not per shader sample): each
## (offset x, offset z in cap radii, width, height as a share of the cap).
static func turrets(nx: float) -> PackedVector4Array:
	var out := PackedVector4Array()
	for k in 4:
		var fk := float(k) + nx * 7.0
		var ang := TAU * (float(k) / 4.0 + 0.17 * _hash1(fk + 1.0))
		var rr := 0.36 + 0.14 * _hash1(fk + 2.0)
		out.append(Vector4(cos(ang) * rr, sin(ang) * rr, 0.62 + 0.3 * _hash1(fk + 3.0), 0.6 + 0.32 * _hash1(fk + 4.0)))
	return out


static func _hash1(n: float) -> float:
	var v := sin(n * 12.9898) * 43758.5453
	return v - floorf(v)


func material(part: String) -> ShaderMaterial:
	return _mat.get(part)
