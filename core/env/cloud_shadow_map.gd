class_name CloudShadowMap
extends Node

## Cloud shadows on the ground (F-042 slice 6a, plans/CLOUD_TYPES_PLAN.md): a Main child
## ("CloudShadowMap", made beside "CloudSky") that keeps a 256 x 256 map of where the cloud deck
## shades the ground in an 8 km window round the camera, and publishes it as two global shader
## uniforms (project.godot [shader_globals]):
##   cloud_shadow_tex     the map: R = how much of the sun the clouds above that spot take, 0..1;
##   cloud_shadow_params  ( window centre x, centre z, extent in metres, strength 0..1 ).
## Terrain, foliage, leaf canopy, impostors and grass read it through
## core/env/cloud_shadow.gdshaderinc. THE SIMULATION NEVER READS IT: PV, the bake and simkit see
## nothing of it; only pictures change.
##
## The map is drawn by core/env/cloud_shadow_map.gdshader in a bare, 2D-only SubViewport, from
## the SAME deck uniforms the sky shader reads (CloudSkyDriver.pushed_uniforms()) and the same
## drift Main pushes to the sky, so the shadow on the ground is the noise of the cloud above it.
## It is redrawn only when CloudShadowMath.needs_update says so (the deck, the drift, the sun or
## the window's centre moved; at most 10 Hz). Each redraw is UPDATE_ONCE and this node sets the
## viewport back to UPDATE_DISABLED itself a frame later.
##
## Strength is 0 (every reader renders as before, exactly) at cloud detail 0, with the player's
## cloud shadows off, under Main's clear-sky override, with the sun under about 2 degrees, and
## under --headless. While it is active (cloud detail 1+, shadows on, no override) Main's own
## whole-world sun dimmer stands down (Main._compute_cloud_shadow_factor), so the light is not
## dimmed twice. `weather_light_factor` is untouched.

const SHADER := preload("res://core/env/cloud_shadow_map.gdshader")
## How often the inputs are looked at (the redraw rate is capped by CloudShadowMath.MIN_PERIOD_S).
const POLL_S := 0.05

var _vp: SubViewport = null
var _rect: ColorRect = null
var _mat: ShaderMaterial = null
var _prev: Dictionary = {}
var _armed_frame := -1
var _acc := 0.0
var _suspended := false
var _headless := false
var _centre := Vector2.ZERO
var _strength := 0.0
var _pushed := Vector4(NAN, NAN, NAN, NAN)
var _renders := 0
var _sun := Vector3.UP
var _sun_override := Vector3.ZERO
var _camera: WeakRef = null
var _active := false
var _gain := 1.0
var _mean := 0.0


func _ready() -> void:
	_headless = DisplayServer.get_name() == "headless"
	if _headless or Engine.is_editor_hint():
		return
	_vp = SubViewport.new()
	_vp.name = "ShadowViewport"
	_vp.size = Vector2i(CloudShadowMath.TEX_PX, CloudShadowMath.TEX_PX)
	_vp.disable_3d = true
	_vp.transparent_bg = false
	_vp.use_hdr_2d = false
	_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_rect = ColorRect.new()
	_rect.name = "ShadowRect"
	_rect.size = Vector2(CloudShadowMath.TEX_PX, CloudShadowMath.TEX_PX)
	_rect.color = Color.BLACK
	_rect.material = _mat
	_vp.add_child(_rect)
	RenderingServer.global_shader_parameter_set(&"cloud_shadow_tex", _vp.get_texture())
	_publish(Vector2.ZERO, 0.0)


func _exit_tree() -> void:
	# Leave every reader as it was before this node existed.
	if not _headless and not Engine.is_editor_hint():
		RenderingServer.global_shader_parameter_set(&"cloud_shadow_params", Vector4(0.0, 0.0, CloudShadowMath.WINDOW_M, 0.0))
		RenderingServer.global_shader_parameter_set(&"cloud_shadow_gain", 1.0)


# --------------------------------------------------------------------------
# The public API
# --------------------------------------------------------------------------

## True while the map applies (cloud detail 1+, shadows on, no clear-sky override): Main's
## whole-world dimmer stands down then. Independent of the sun and of --headless.
func is_active() -> bool:
	var main := get_parent()
	if main == null:
		return false
	return CloudShadowMath.is_active(int(main.get("cloud_detail")), bool(main.get("cloud_shadows_enabled")),
		bool(main.get("clear_sky_override")))


## Switches the readers off (strength 0) while true: the GPU bench's `cloud_shadow_off`.
func set_suspended(on: bool) -> void:
	_suspended = on
	_acc = POLL_S


## For checks and look shots: the map is drawn (and its strength judged) as if the sun stood at
## `dir` (toward the sun). Vector3.ZERO hands it back to the clock. The scene's own light is not moved.
func set_sun_override(dir: Vector3) -> void:
	_sun_override = dir.normalized() if dir.length_squared() > 1e-9 else Vector3.ZERO
	_acc = POLL_S


## The camera the window is centred on; null = the viewport's own. A video export draws through
## a camera of its own while the player's stays the window's current one.
func set_camera(cam: Camera3D) -> void:
	_camera = weakref(cam) if cam != null else null


## What the map last did: {active, strength, centre, extent, renders, armed, suspended, drawn, params, sun}
## (`params` = the cloud_shadow_params last published: nothing can read a global shader uniform back).
func state() -> Dictionary:
	return {"active": _active, "strength": _strength, "centre": _centre, "sun": _sun,
		"extent": CloudShadowMath.WINDOW_M, "renders": _renders, "armed": _armed_frame >= 0,
		"suspended": _suspended, "drawn": _vp != null, "params": _pushed,
		"gain": _gain, "mean": _mean}


## The map's texture (null under --headless).
func texture() -> Texture2D:
	return _vp.get_texture() if _vp != null else null


func viewport() -> SubViewport:
	return _vp


## Draws the map now from the deck and the sun as they are (a check; the frame step of a video
## export). It is rendered at the end of this frame: read the image a frame later.
func redraw_now() -> void:
	_prev = {}
	_acc = POLL_S
	if _armed_frame >= 0:
		_disarm()
	_poll(0.0)


# --------------------------------------------------------------------------
# The tick
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _vp == null:
		return
	if _armed_frame >= 0 and Engine.get_frames_drawn() > _armed_frame:
		_disarm()
	_acc += delta
	if _acc < POLL_S:
		return
	_acc = 0.0
	_poll(delta)


func _disarm() -> void:
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_armed_frame = -1


func _poll(_delta: float) -> void:
	var main := get_parent()
	if main == null or _vp == null:
		return
	var clock := main.get("clock") as CelestialClock
	if clock != null:
		_sun = clock.get_sun_direction()
	if _sun_override != Vector3.ZERO:
		_sun = _sun_override
	var alt := rad_to_deg(asin(clampf(_sun.y, -1.0, 1.0)))
	_active = is_active()
	var s := CloudShadowMath.strength(alt, int(main.get("cloud_detail")), bool(main.get("cloud_shadows_enabled")),
		bool(main.get("clear_sky_override")), float(main.get("cloud_shadow_strength")), _headless)
	if _suspended:
		s = 0.0
	if s <= 0.0:
		_strength = 0.0
		_mean = 0.0
		_publish(_centre, 0.0)
		_publish_gain(1.0)
		return
	var cam: Camera3D = _camera.get_ref() as Camera3D if _camera != null else null
	if cam == null or not cam.is_inside_tree():
		cam = get_viewport().get_camera_3d() if get_viewport() != null else null
	var cam_xz := Vector2(cam.global_position.x, cam.global_position.z) if cam != null else _centre
	var centre := CloudShadowMath.snap_centre(cam_xz)
	var drift: PackedVector2Array = PackedVector2Array()
	var dv: Variant = main.get("_cloud_drift_m")
	if dv is PackedVector2Array:
		drift = (dv as PackedVector2Array).duplicate()
	var deck := _deck()
	# The map moves light, it does not remove it: the weather's dimming of the sun carries the
	# deck's mean, so the readers' factor is scaled to average 1 over the ground (and the
	# strength held back where that would over-brighten the gaps of a nearly closed deck).
	_mean = CloudShadowMath.mean_shadow(deck)
	s = CloudShadowMath.balanced_strength(s, _mean)
	_strength = s
	var now := {"t": float(Time.get_ticks_msec()) * 0.001, "centre": centre, "sun": _sun, "drift": drift, "deck": deck}
	# One redraw at a time: wait for the last to land.
	if _armed_frame < 0 and CloudShadowMath.needs_update(_prev, now):
		_arm(main, now)
		_prev = now
	_publish(_centre, s)
	_publish_gain(CloudShadowMath.gain(s, _mean))


## The deck uniforms the sky material holds, as CloudSkyDriver last pushed them.
func _deck() -> Dictionary:
	var out := {}
	var drv := get_parent().get_node_or_null("CloudSky") if get_parent() != null else null
	if drv != null and drv.has_method("pushed_uniforms"):
		var pu: Dictionary = drv.call("pushed_uniforms")
		for k in CloudShadowMath.DECK_KEYS:
			if pu.has(k):
				out[k] = pu[k]
	return out


func _arm(main: Node, now: Dictionary) -> void:
	PerfSpan.begin("cloud_shadow")
	var deck: Dictionary = now["deck"]
	var zero4 := PackedVector4Array()
	zero4.resize(3)
	var zero8 := PackedVector4Array()
	zero8.resize(8)
	_mat.set_shader_parameter("cloud_layers_a", deck.get("cloud_layers_a", zero4))
	_mat.set_shader_parameter("cloud_layers_b", deck.get("cloud_layers_b", zero4))
	_mat.set_shader_parameter("cloud_cells_a", deck.get("cloud_cells_a", zero8))
	_mat.set_shader_parameter("cloud_cells_b", deck.get("cloud_cells_b", zero8))
	_mat.set_shader_parameter("cloud_cells_c", deck.get("cloud_cells_c", zero8))
	_mat.set_shader_parameter("cloud_cell_count", int(deck.get("cloud_cell_count", 0)))
	_mat.set_shader_parameter("cloud_ground_y", float(deck.get("cloud_ground_y", 0.0)))
	var drift: PackedVector2Array = now["drift"]
	if drift.size() < 3:
		drift = PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	_mat.set_shader_parameter("cloud_layer_drift_m", drift)
	_mat.set_shader_parameter("cirrus_direction", _wind_direction(main))
	if main.has_method("cloud_wave_tune"):
		_mat.set_shader_parameter("cloud_wave_tune", main.call("cloud_wave_tune"))
	_centre = now["centre"]
	_mat.set_shader_parameter("win_centre", _centre)
	_mat.set_shader_parameter("win_extent", CloudShadowMath.WINDOW_M)
	_mat.set_shader_parameter("sun_dir", _sun)
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	_armed_frame = Engine.get_frames_drawn()
	_renders += 1
	# The new window goes out with the redraw: both land in the same frame, before the readers draw.
	_publish(_centre, _strength)
	PerfSpan.end("cloud_shadow")


## The wind bearing the sky is using (Main writes it to the sky material beside the drift).
func _wind_direction(main: Node) -> float:
	if main.has_method("_sky_material"):
		var mat := main.call("_sky_material") as ShaderMaterial
		if mat != null:
			var v: Variant = mat.get_shader_parameter("cirrus_direction")
			if v != null:
				return float(v)
	return 0.2


func _publish_gain(g: float) -> void:
	if is_equal_approx(g, _gain):
		return
	_gain = g
	RenderingServer.global_shader_parameter_set(&"cloud_shadow_gain", g)


## The global uniform, written only when it changes.
func _publish(centre: Vector2, strength: float) -> void:
	var p := Vector4(centre.x, centre.y, CloudShadowMath.WINDOW_M, strength)
	if p == _pushed:
		return
	_pushed = p
	RenderingServer.global_shader_parameter_set(&"cloud_shadow_params", p)
