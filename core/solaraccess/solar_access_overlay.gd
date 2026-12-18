class_name SolarAccessOverlay
extends MeshInstance3D

## A sun and shade study drawn on the world (Main child "SolarAccessOverlay"):
## the area's outline while it is being chosen, the colours as they come in,
## and the places picked out of them. One full-screen quad, no collision.

const SHADER := preload("res://core/solaraccess/solar_access_overlay.gdshader")
const MAX_SPOTS := 12

var _m := ShaderMaterial.new()
var _live: Texture2DRD


func _init() -> void:
	name = "SolarAccessOverlay"
	var q := QuadMesh.new()
	q.size = Vector2(2.0, 2.0)
	mesh = q
	custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_m.shader = SHADER
	_m.render_priority = 5
	material_override = _m
	set_ramp("heat")


func set_area(centre: Vector3, size_m: float) -> void:
	_m.set_shader_parameter("centre", centre)
	_m.set_shader_parameter("size_m", size_m)


## The sums as they stand on the graphics card, while a study runs.
func show_live(tex: RID, points: int, top: float) -> void:
	if _live == null:
		_live = Texture2DRD.new()
	_live.texture_rd_rid = tex
	_put(_live, points, 0, top)


func show_result(r: SolarAccessResult, layer: String) -> void:
	drop_live()
	var tex := ImageTexture.create_from_image(Image.create_from_data(r.n, r.n, false, Image.FORMAT_RGBAF,
		r.data.to_byte_array()))
	_put(tex, r.n, SolarAccessResult.LAYERS.find(layer), r.top_of(layer))


func set_layer(r: SolarAccessResult, layer: String) -> void:
	_m.set_shader_parameter("layer", SolarAccessResult.LAYERS.find(layer))
	_m.set_shader_parameter("top", r.top_of(layer))


func _put(tex: Texture2D, points: int, layer: int, top: float) -> void:
	_m.set_shader_parameter("data_tex", tex)
	_m.set_shader_parameter("points", points)
	_m.set_shader_parameter("layer", layer)
	_m.set_shader_parameter("top", maxf(top, 1e-4))
	_m.set_shader_parameter("has_data", true)


func clear_data() -> void:
	_m.set_shader_parameter("has_data", false)
	drop_live()
	_m.set_shader_parameter("data_tex", null)
	set_spots([], 1.0, 1.0)


## Before the graphics card's own texture goes, nothing may point at it.
func drop_live() -> void:
	if _live != null:
		_m.set_shader_parameter("data_tex", null)
		_live.texture_rd_rid = RID()
		_live = null


func set_ramp(id: String) -> void:
	_m.set_shader_parameter("ramp_tex", SolarAccessResult.ramp_texture(id))


func set_strength(v: float) -> void:
	_m.set_shader_parameter("strength", clampf(v, 0.0, 1.0))


func set_fade_below(share: float) -> void:
	_m.set_shader_parameter("fade_below", clampf(share, 0.0, 1.0))


func set_spots(places: Array, w: float, d: float, sel: int = -1) -> void:
	var a := PackedVector4Array()
	var y := PackedFloat32Array()
	for p in places.slice(0, MAX_SPOTS):
		a.append(Vector4(p["x"], p["z"], w, d))
		y.append(p["y"])
	var count := a.size()
	a.resize(MAX_SPOTS)
	y.resize(MAX_SPOTS)
	_m.set_shader_parameter("spots", a)
	_m.set_shader_parameter("spot_y", y)
	_m.set_shader_parameter("spot_count", count)
	_m.set_shader_parameter("spot_sel", sel)


func _exit_tree() -> void:
	drop_live()
