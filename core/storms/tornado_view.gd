class_name TornadoView
extends Node3D
## One tornado drawn (F-048 slice 6b): three boxes, each a volume ray-marched by
## tornado_volume.gdshader (the funnel, the wall cloud, the debris cloud). Placed at the vortex's
## ground point; its shape comes from TornadoLook. TornadoVfx owns one per tornado in sight; the
## look studio (tools/diag/tornado_look_diag.gd) uses it alone.

const SHADER := preload("res://core/storms/tornado_volume.gdshader")
const PARTS := ["funnel", "wall", "debris"]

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
		for u: String in ["sun_dir", "sun_col", "sun_vis", "haze_density", "haze_col", "exposure", "quality", "min_px_r"]:
			if light.has(u):
				m.set_shader_parameter(u, light[u])


func material(part: String) -> ShaderMaterial:
	return _mat.get(part)
