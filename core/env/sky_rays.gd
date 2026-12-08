class_name SkyRays
extends Node

## Sun rays (F-047 slice 4): a Main child ("SkyRays", made beside "CloudShadowMap") that keeps a
## small polar picture round the sun of where the clouds shade the hazy air, and publishes it as two
## global shader uniforms (project.godot [shader_globals]):
##   sky_ray_tex     R = 0.5 + half the difference from the air beside it;
##   sky_ray_params  ( toward the sun x, y, z as the picture was drawn, strength ).
## sky.gdshader reads it once per pixel. Two passes: which way is closed (sky_ray_cover.gdshader, the
## sky's own clouds), then the shade run outward from the sun (sky_ray_map.gdshader). Both are bare
## 2D SubViewports, drawn UPDATE_ONCE when SkyRayMath.needs_update says so, at most 20 times a second.
## Strength 0 (the sky is as it was) at cloud detail 0, under the clear-sky override, with the sun
## high or well down, and under --headless. THE SIMULATION NEVER READS IT.

const COVER_SHADER := preload("res://core/env/sky_ray_cover.gdshader")
const MAP_SHADER := preload("res://core/env/sky_ray_map.gdshader")

var _cover_vp: SubViewport = null
var _map_vp: SubViewport = null
var _cover_mat: ShaderMaterial = null
var _map_mat: ShaderMaterial = null
var _prev: Dictionary = {}
var _armed_frame := -1
var _pushed := Vector4(NAN, NAN, NAN, NAN)
var _drawn_sun := Vector3.UP
var _strength := 0.0
var _renders := 0
var _suspended := false
var _camera: WeakRef = null
## Checks and look shots: {"strength": f, "sun": Vector3} laid over what the clock and weather say.
var override: Dictionary = {}


func _ready() -> void:
	if DisplayServer.get_name() == "headless" or Engine.is_editor_hint():
		return
	_map_vp = _viewport("RayMap")
	add_child(_map_vp)
	# A viewport's children are drawn before it: the cover is ready when the map reads it.
	_cover_vp = _viewport("RayCover")
	_map_vp.add_child(_cover_vp)
	_cover_mat = _rect(_cover_vp, COVER_SHADER)
	_map_mat = _rect(_map_vp, MAP_SHADER)
	_map_mat.set_shader_parameter("cover_tex", _cover_vp.get_texture())
	RenderingServer.global_shader_parameter_set(&"sky_ray_tex", _map_vp.get_texture())
	_publish(0.0)


func _viewport(n: String) -> SubViewport:
	var vp := SubViewport.new()
	vp.name = n
	vp.size = Vector2i(SkyRayMath.TEX_W, SkyRayMath.TEX_H)
	vp.disable_3d = true
	vp.use_hdr_2d = false
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return vp


func _rect(vp: SubViewport, sh: Shader) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = sh
	var r := ColorRect.new()
	r.size = Vector2(SkyRayMath.TEX_W, SkyRayMath.TEX_H)
	r.material = m
	vp.add_child(r)
	return m


func _exit_tree() -> void:
	if _map_vp != null:
		RenderingServer.global_shader_parameter_set(&"sky_ray_params", Vector4(0.0, 1.0, 0.0, 0.0))


## No rays while true (the GPU bench).
func set_suspended(on: bool) -> void:
	_suspended = on


## The camera the rays are seen from; null = the viewport's own (a video export has its own).
func set_camera(cam: Camera3D) -> void:
	_camera = weakref(cam) if cam != null else null


func state() -> Dictionary:
	return {"strength": _strength, "renders": _renders, "sun": _drawn_sun, "drawn": _map_vp != null,
		"params": _pushed, "suspended": _suspended}


func texture() -> Texture2D:
	return _map_vp.get_texture() if _map_vp != null else null


func cover_texture() -> Texture2D:
	return _cover_vp.get_texture() if _cover_vp != null else null


## Draws the rays now (a check, or the frame step of a video export).
func redraw_now() -> void:
	_prev = {}
	if _map_vp == null:
		return
	if _armed_frame >= 0:
		_disarm()
	_poll()


func _process(_delta: float) -> void:
	if _map_vp == null:
		return
	if _armed_frame >= 0 and Engine.get_frames_drawn() > _armed_frame:
		_disarm()
	_poll()


func _disarm() -> void:
	_cover_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_map_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_armed_frame = -1


func _poll() -> void:
	var main := get_parent()
	if main == null:
		return
	var sun := Vector3.UP
	var clock := main.get("clock") as CelestialClock
	if clock != null:
		sun = clock.get_sun_direction().normalized()
	sun = override.get("sun", sun)
	var humid := 0.0
	if main.has_method("horizon_weather_state"):
		humid = float((main.call("horizon_weather_state") as Dictionary).get("humid", 0.0))
	_strength = SkyRayMath.strength(rad_to_deg(asin(clampf(sun.y, -1.0, 1.0))), int(main.get("cloud_detail")),
		bool(main.get("clear_sky_override")), humid, float(main.get("sun_ray_strength")))
	_strength = float(override.get("strength", _strength))
	if _suspended:
		_strength = 0.0
	if _strength <= 0.0:
		_publish(0.0)
		return
	var deck := {}
	var drv := main.get_node_or_null("CloudSky")
	if drv != null and drv.has_method("pushed_uniforms"):
		var pu: Dictionary = drv.call("pushed_uniforms")
		for k in CloudShadowMath.DECK_KEYS:
			if pu.has(k):
				deck[k] = pu[k]
	var path: SunPath = main.get_node_or_null("SunPath")
	var skyline: Texture2D = path.far().skyline_texture() if path != null and bool(override.get("ridges", true)) else null
	if path != null:
		# Little comes through where cloud far off stands in the sun's way.
		_strength *= lerpf(0.25, 1.0, float(path.state()["glow"]))
	if not has_cloud(deck) and (skyline == null or not SkyRayMath.ridges_matter(path.far().skyline(), sun)):
		_strength = 0.0
		_publish(0.0)
		return
	var cam: Camera3D = _camera.get_ref() as Camera3D if _camera != null else null
	if cam == null or not cam.is_inside_tree():
		cam = get_viewport().get_camera_3d()
	var drift := PackedVector2Array()
	var dv: Variant = main.get("_cloud_drift_m")
	if dv is PackedVector2Array:
		drift = (dv as PackedVector2Array).duplicate()
	if drift.size() < 3:
		drift = PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	var now := {"t": Time.get_ticks_msec() * 0.001, "sun": sun, "drift": drift, "deck": deck, "skyline": skyline,
		"cam": cam.global_position if cam != null else Vector3.ZERO}
	if _armed_frame < 0 and SkyRayMath.needs_update(_prev, now):
		PerfSpan.begin("sky_rays")
		_prev = now
		draw(now, _wind(main), main.call("cloud_wave_tune") if main.has_method("cloud_wave_tune") else Vector2.ONE, _strength)
		PerfSpan.end("sky_rays")
	_publish(_strength)


## Anything in the deck that can throw a shadow through the air (ice cloud cannot).
static func has_cloud(deck: Dictionary) -> bool:
	if int(deck.get("cloud_cell_count", 0)) > 0:
		return true
	for la: Vector4 in deck.get("cloud_layers_a", PackedVector4Array()):
		if la.w >= 0.003 and CloudDeck.etage_of(int(la.x + 0.5)) <= 1:
			return true
	return false


## Draws the rays at the end of this frame from a state (see SkyRayMath.needs_update); the studio
## tool (tools/diag/cloud_look_diag.gd) calls it itself.
func draw(now: Dictionary, wind: float, tune: Vector2, strength: float) -> void:
	if _map_vp == null:
		return
	var deck: Dictionary = now["deck"]
	for k in CloudShadowMath.DECK_KEYS:
		if deck.has(k):
			_cover_mat.set_shader_parameter(k, deck[k])
	_cover_mat.set_shader_parameter("cloud_layer_drift_m", now["drift"])
	_cover_mat.set_shader_parameter("cirrus_direction", wind)
	_cover_mat.set_shader_parameter("cloud_wave_tune", tune)
	_cover_mat.set_shader_parameter("cam_pos", now["cam"])
	_cover_mat.set_shader_parameter("sun_dir", now["sun"])
	var skyline: Texture2D = now.get("skyline", null)
	_cover_mat.set_shader_parameter("ridge", SkyRayMath.RIDGE if skyline != null else 0.0)
	if skyline != null:
		_cover_mat.set_shader_parameter("skyline_tex", skyline)
	_cover_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	_map_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	_armed_frame = Engine.get_frames_drawn()
	_drawn_sun = now["sun"]
	_renders += 1
	_publish(strength)


static func _wind(main: Node) -> float:
	if main.has_method("_sky_material"):
		var mat := main.call("_sky_material") as ShaderMaterial
		if mat != null:
			var v: Variant = mat.get_shader_parameter("cirrus_direction")
			if v != null:
				return float(v)
	return 0.2


func _publish(strength: float) -> void:
	var p := Vector4(_drawn_sun.x, _drawn_sun.y, _drawn_sun.z, strength)
	if p == _pushed:
		return
	_pushed = p
	RenderingServer.global_shader_parameter_set(&"sky_ray_params", p)
