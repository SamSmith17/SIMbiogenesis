class_name FloodOverlay
extends MeshInstance3D
## A flood's highest-water map painted on the ground (F-048 slice 9): Main child "FloodOverlay", one at
## a time. A full-screen quad that reads the depth buffer (as StormSwathOverlay and WildfireOverlay do);
## the texture is the map's peak depth, so it does not follow the clock.

const SHADER := preload("res://core/flood/flood_map.gdshader")
## Band edges (m) of the legend and the shader: the panel prints them.
const BANDS := [0.1, 0.3, 1.0, 2.0, 4.0]

var flood_id := ""
var _mat: ShaderMaterial = null


static func find(main: Node) -> FloodOverlay:
	return main.get_node_or_null("FloodOverlay") as FloodOverlay if main != null else null


static func show_for(main: Node, id: String, map: Dictionary) -> FloodOverlay:
	hide_for(main)
	if map.is_empty():
		return null
	var o := FloodOverlay.new()
	main.add_child(o)
	o.name = "FloodOverlay"
	o.begin(id, map)
	return o


static func hide_for(main: Node) -> void:
	var old := find(main)
	if old != null:
		old.get_parent().remove_child(old)
		old.queue_free()


## R32F, the deepest water of every cell.
static func image_of(map: Dictionary) -> Image:
	var land: Dictionary = map["land"]
	var n: int = land["n"]
	return Image.create_from_data(n, n, false, Image.FORMAT_RF, (map["peak"] as PackedFloat32Array).to_byte_array())


func begin(id: String, map: Dictionary) -> void:
	flood_id = id
	var q := QuadMesh.new()
	q.size = Vector2(2.0, 2.0)
	mesh = q
	custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.render_priority = 4
	var land: Dictionary = map["land"]
	var cell: float = land["cell"]
	var n: int = land["n"]
	var half: float = land["half"]
	_mat.set_shader_parameter("map_origin", Vector2(-half - cell * 0.5, -half - cell * 0.5))
	_mat.set_shader_parameter("map_size", float(n) * cell)
	_mat.set_shader_parameter("map_tex", ImageTexture.create_from_image(image_of(map)))
	material_override = _mat
