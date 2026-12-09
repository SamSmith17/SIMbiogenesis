class_name WildfirePlumeView
extends Node3D
## One wildfire's plume drawn (F-048 slice 8b): two boxes, each ray-marched by
## wildfire_plume.gdshader (the column, and the smoke layer downwind), and the pyrocumulus cap, a
## grid mesh shaped and lit by wildfire_cap.gdshader (opaque: the smoke stops at it). Placed at the
## plume's ground point; its shape comes from WildfireLook.plume. WildfireVfx owns one per fire in
## sight; the look studio (tools/diag/wildfire_look_diag.gd) uses it alone.

const SHADER := preload("res://core/wildfire/wildfire_plume.gdshader")
const CAP_SHADER := preload("res://core/wildfire/wildfire_cap.gdshader")
const PARTS := ["column", "haze"]
## The cap's grid: round the axis x along the profile.
const CAP_SEG := 176
const CAP_RINGS := 120

static var _cap_mesh: ArrayMesh = null

var _mi: Dictionary = {}
var _mat: Dictionary = {}
var _cap: MeshInstance3D
var _cap_mat: ShaderMaterial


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
	_cap = MeshInstance3D.new()
	_cap.name = "Cap"
	_cap.mesh = cap_mesh()
	_cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_cap.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_cap.set_meta("skip_prop_collision", true)
	_cap_mat = ShaderMaterial.new()
	_cap_mat.shader = CAP_SHADER
	_cap.material_override = _cap_mat
	_cap.visible = false
	add_child(_cap)


## The cap's grid mesh, shared: UV = (turn round the axis 0..1, place along the profile 0 top .. 1
## foot); the shader puts the vertices where the cap is.
static func cap_mesh() -> ArrayMesh:
	if _cap_mesh != null:
		return _cap_mesh
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for j in CAP_RINGS + 1:
		for i in CAP_SEG + 1:
			verts.append(Vector3.ZERO)
			uvs.append(Vector2(float(i) / float(CAP_SEG), float(j) / float(CAP_RINGS)))
	for j in CAP_RINGS:
		for i in CAP_SEG:
			var a := j * (CAP_SEG + 1) + i
			var b := a + 1
			var c := a + CAP_SEG + 1
			var d := c + 1
			idx.append_array(PackedInt32Array([a, b, c, b, d, c]))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	_cap_mesh = ArrayMesh.new()
	_cap_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return _cap_mesh


func set_noise(tex: Texture3D) -> void:
	for k in _mat:
		(_mat[k] as ShaderMaterial).set_shader_parameter("noise_tex", tex)
	_cap_mat.set_shader_parameter("noise_tex", tex)


## `lk` from WildfireLook.plume; `t_fx` cosmetic seconds; `light` {sun_dir, sun_col, haze_density,
## haze_col, exposure, quality, fine, night}.
func apply(lk: Dictionary, t_fx: float, light: Dictionary) -> void:
	var bx := WildfireLook.boxes(lk)
	var o := global_position
	var seed_i := int(lk.get("seed", 1))
	var noff := Vector3(float((seed_i * 37) % 101) / 101.0, float((seed_i * 53) % 103) / 103.0, float((seed_i * 71) % 107) / 107.0)
	_apply_cap(lk, t_fx, light, o, noff)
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
		for u: String in ["half_len", "r0", "lean", "h_c", "h_top", "cap", "cap_r", "amt", "glow",
				"haze_h", "haze_th", "haze_len", "haze_amt"]:
			m.set_shader_parameter(u, float(lk[u]))
		m.set_shader_parameter("ax", lk["ax"])
		m.set_shader_parameter("down", lk["down"])
		for u: String in ["sun_dir", "sun_col", "haze_density", "haze_col", "exposure", "quality", "fine", "night"]:
			if light.has(u):
				m.set_shader_parameter(u, light[u])


func _apply_cap(lk: Dictionary, t_fx: float, light: Dictionary, o: Vector3, noff: Vector3) -> void:
	var cap := float(lk["cap"])
	var on := cap > 0.02 and float(lk["amt"]) > 0.002
	_cap.visible = on
	if not on:
		return
	var cc := WildfireLook.cap_centre(lk)
	var r := float(lk["cap_r"])
	var h_c := float(lk["h_c"])
	var h_top := float(lk["h_top"])
	_cap.custom_aabb = AABB(Vector3(cc.x - r * 2.0, h_c - r, cc.y - r * 2.0), Vector3(r * 4.0, h_top - h_c + r * 2.0, r * 4.0))
	var m := _cap_mat
	m.set_shader_parameter("org", o)
	m.set_shader_parameter("cc", cc)
	m.set_shader_parameter("h_c", h_c)
	m.set_shader_parameter("h_top", h_top)
	m.set_shader_parameter("cap", cap)
	m.set_shader_parameter("cap_r", r)
	var r_c := float(lk["r0"]) + WildfireLook.SPREAD * minf(h_c, h_top) + float(lk["half_len"]) * 0.35
	m.set_shader_parameter("foot_r", clampf(r_c / r, 0.2, 0.55))
	m.set_shader_parameter("down", lk["down"])
	m.set_shader_parameter("t_fx", t_fx)
	m.set_shader_parameter("noff", noff)
	m.set_shader_parameter("glow", float(lk["glow"]))
	m.set_shader_parameter("turret", turrets(noff.x))
	for u: String in ["sun_dir", "sun_col", "haze_density", "haze_col", "exposure", "fine", "night"]:
		if light.has(u):
			m.set_shader_parameter(u, light[u])


## The cap's four big lobes for one plume (worked out here once, not per shader sample): each
## (offset x, offset z, radius, all in cap radii; height of its middle as a share of the cap).
static func turrets(nx: float) -> PackedVector4Array:
	var out := PackedVector4Array()
	for k in 4:
		var fk := float(k) + nx * 7.0
		var ang := TAU * (float(k) / 4.0 + 0.17 * _hash1(fk + 1.0))
		var rr := 0.3 + 0.12 * _hash1(fk + 2.0)
		out.append(Vector4(cos(ang) * rr, sin(ang) * rr, 0.3 + 0.08 * _hash1(fk + 3.0), 0.15 + 0.3 * _hash1(fk + 4.0)))
	return out


static func _hash1(n: float) -> float:
	var v := sin(n * 12.9898) * 43758.5453
	return v - floorf(v)


func material(part: String) -> ShaderMaterial:
	return _cap_mat if part == "cap" else _mat.get(part)
