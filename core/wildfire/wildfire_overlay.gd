class_name WildfireOverlay
extends MeshInstance3D
## The arrival map painted on the ground (F-048 slice 8a): Main child "WildfireOverlay", one at a
## time. A full-screen quad that reads the depth buffer, as StormSwathOverlay does; the shader gets
## the clock as hours since ignition every frame, so it scrubs both ways.

const SHADER := preload("res://core/wildfire/wildfire_map.gdshader")

var fire_id := ""
var _main: Node = null
var _ignite_h := 0.0
var _mat: ShaderMaterial = null


static func find(main: Node) -> WildfireOverlay:
	return main.get_node_or_null("WildfireOverlay") as WildfireOverlay if main != null else null


static func show_for(main: Node, id: String, map: Dictionary) -> WildfireOverlay:
	hide_for(main)
	if map.is_empty():
		return null
	var o := WildfireOverlay.new()
	main.add_child(o)
	o.name = "WildfireOverlay"
	o.begin(main, id, map)
	return o


static func hide_for(main: Node) -> void:
	var old := find(main)
	if old != null:
		old.get_parent().remove_child(old)
		old.queue_free()


## The texture: RG float, R = arrival hours x mask, G = the mask.
static func image_of(map: Dictionary) -> Image:
	var n: int = map["n"]
	var arrival: PackedFloat32Array = map["arrival"]
	var data := PackedFloat32Array()
	data.resize(n * n * 2)
	for i in n * n:
		var a := arrival[i]
		if a < WildfireSpread.NEVER:
			data[i * 2] = a
			data[i * 2 + 1] = 1.0
	return Image.create_from_data(n, n, false, Image.FORMAT_RGF, data.to_byte_array())


func begin(main: Node, id: String, map: Dictionary) -> void:
	fire_id = id
	_main = main
	_ignite_h = float(map["ignite_h"])
	var q := QuadMesh.new()
	q.size = Vector2(2.0, 2.0)
	mesh = q
	custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.render_priority = 4
	var c: Vector2 = map["centre"]
	var cell: float = map["cell"]
	var n: int = map["n"]
	var half: float = map["half"]
	_mat.set_shader_parameter("map_origin", Vector2(c.x - half - cell * 0.5, c.y - half - cell * 0.5))
	_mat.set_shader_parameter("map_size", float(n) * cell)
	_mat.set_shader_parameter("map_tex", ImageTexture.create_from_image(image_of(map)))
	material_override = _mat
	_update_clock()


func _process(_d: float) -> void:
	_update_clock()


func _update_clock() -> void:
	if _main != null and is_instance_valid(_main) and _mat != null:
		_mat.set_shader_parameter("now_h", float(_main.call("get_absolute_hours")) - _ignite_h)
