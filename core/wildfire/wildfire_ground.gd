class_name WildfireGround
extends RefCounted
## The fire's mark on the ground (F-048 slice 8c): publishes ONE fire's arrival map as the shader
## globals fire_ground.gdshaderinc reads (fire_ground_tex, fire_ground, fire_ground_b; declared in
## project.godot). With no fire in play fire_ground.w is 0 and every reader is exactly as before.
## Static: the last texture is kept so the same map is not uploaded twice.

static var _tex: ImageTexture = null
static var _key := 0
static var _rect := Vector3.ZERO
static var _on := false
static var last := {}


static func _key_of(map: Dictionary) -> int:
	return hash([map.get("ignite_h", 0.0), map.get("burned_n", 0), map.get("centre", Vector2.ZERO), map.get("last_h", 0.0)])


## Shows `map` at `abs_h` (hours); `night` 0..1. Before ignition nothing is shown.
static func publish(map: Dictionary, abs_h: float, night: float, ember_gain: float = 1.0, char_k: float = 1.0) -> void:
	if map.is_empty():
		clear()
		return
	var now := abs_h - float(map["ignite_h"])
	if now < 0.0:
		clear()
		return
	var k := _key_of(map)
	if _tex == null or k != _key:
		_tex = ImageTexture.create_from_image(WildfireLook.ground_image(map))
		_key = k
		_rect = WildfireLook.ground_rect(map)
		RenderingServer.global_shader_parameter_set("fire_ground_tex", _tex)
	RenderingServer.global_shader_parameter_set("fire_ground", Vector4(_rect.x, _rect.y, _rect.z, 1.0))
	RenderingServer.global_shader_parameter_set("fire_ground_b", Vector4(now, clampf(night, 0.0, 1.0), ember_gain, char_k))
	_on = true
	last = {"on": true, "now_h": now, "rect": _rect, "night": night}


## Back to the identity (no fire).
static func clear() -> void:
	if _on or last.is_empty():
		RenderingServer.global_shader_parameter_set("fire_ground", Vector4(0.0, 0.0, 0.0, 0.0))
	_on = false
	last = {"on": false}


## For the GPU timing: on / off without forgetting the map.
static func set_enabled(on: bool) -> void:
	RenderingServer.global_shader_parameter_set("fire_ground", Vector4(_rect.x, _rect.y, _rect.z, 1.0 if on and _tex != null else 0.0))


static func is_on() -> bool:
	return _on
