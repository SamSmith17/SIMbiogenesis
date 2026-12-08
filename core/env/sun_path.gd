class_name SunPath
extends Node

## What stands between a low sun and the clouds here (F-047 slice 5): a Main child ("SunPath", made beside
## "SkyRays") that follows the sun's light back past the weather 75 to 375 km toward the sun
## (SunwardSkyService) and the mountains (FarTerrain), and publishes, as global shader uniforms:
##   sun_way_tex   a small map round the camera: the light each of the deck's three layers gets (R, G, B);
##   sun_way       ( toward the sun over the ground: east, south; how much the rule counts; is the weather known );
##   sun_way_h     the light at SunPathMath.TOWER_H up over the site, for the towers;
##   sun_way_glow  the light in the air toward the sun: how bright the horizon burns.
## clouds_layered, the towers and the twilight read them; SkyRays reads `glow` and the skyline. The map is a bare
## 2D SubViewport drawn UPDATE_ONCE when something moved, at most ten times a second.
## Nothing (all light) at cloud detail 0, under the clear-sky override, with the sun well up or long gone and
## under --headless; the weather part only where the deck comes from the weather. THE SIM NEVER READS IT.

const MAP_SHADER := preload("res://core/env/sun_path_map.gdshader")
const MIN_PERIOD_S := 0.1
const ALT_MOVE_DEG := 0.05
const CAM_MOVE_M := 1500.0
const KNOWN_PER_S := 0.6
const WEATHER_SOURCES := ["model", "proxy", "metar"]

var _vp: SubViewport = null
var _mat: ShaderMaterial = null
var _air: SunwardSkyService = SunwardSkyService.new()
var _far: FarTerrain = FarTerrain.new()
var _armed_frame := -1
var _prev: Dictionary = {}
var _state: Dictionary = {"weight": 0.0, "known": 0.0, "glow": 1.0, "way": [], "renders": 0}
var _known := 0.0
var _last_way: Array = []
var _pushed: Array = []
var _camera: WeakRef = null
var _video := false
var _suspended := false
## Checks and look shots: {"way": Array, "terrain": bool, "sun": Vector3} in place of the weather, the mountains, the clock.
var override: Dictionary = {}


func _ready() -> void:
	_air.name = "SunwardSky"
	add_child(_air)
	_far.name = "FarTerrain"
	add_child(_far)
	if DisplayServer.get_name() == "headless" or Engine.is_editor_hint():
		set_process(false)
		return
	_vp = SubViewport.new()
	_vp.name = "Map"
	_vp.size = Vector2i(SunPathMath.MAP_N, SunPathMath.MAP_N)
	_vp.disable_3d = true
	_vp.use_hdr_2d = false
	_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_mat = ShaderMaterial.new()
	_mat.shader = MAP_SHADER
	var r := ColorRect.new()
	r.size = Vector2(_vp.size)
	r.material = _mat
	_vp.add_child(r)
	add_child(_vp)
	RenderingServer.global_shader_parameter_set(&"sun_way_tex", _vp.get_texture())
	_publish(Vector4.ZERO, Vector4.ONE, 1.0)


func _exit_tree() -> void:
	if _vp != null:
		_publish(Vector4.ZERO, Vector4.ONE, 1.0)


func state() -> Dictionary:
	return _state


func far() -> FarTerrain:
	return _far


func sunward() -> SunwardSkyService:
	return _air


func texture() -> Texture2D:
	return _vp.get_texture() if _vp != null else null


## All light while true (the GPU bench).
func set_suspended(on: bool) -> void:
	_suspended = on


func set_camera(cam: Camera3D) -> void:
	_camera = weakref(cam) if cam != null else null
	_video = cam != null


## One sentence for the settings page.
func describe() -> String:
	return SunPathMath.describe(_state["way"], bool(_state.get("evening", true)), float(_state["glow"])) if float(_state["known"]) > 0.5 else ""


func redraw_now() -> void:
	_prev = {}
	if _vp == null:
		return
	if _armed_frame >= 0:
		_disarm()
	_poll(0.0)


func _process(delta: float) -> void:
	if _armed_frame >= 0 and Engine.get_frames_drawn() > _armed_frame:
		_disarm()
	_poll(delta)


func _disarm() -> void:
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_armed_frame = -1


func _poll(delta: float) -> void:
	var main := get_parent()
	if main == null:
		return
	var clock := main.get("clock") as CelestialClock
	var sun: Vector3 = override.get("sun", clock.get_sun_direction().normalized() if clock != null else Vector3.UP)
	var alt := rad_to_deg(asin(clampf(sun.y, -1.0, 1.0)))
	var w := SunPathMath.weight(alt)
	if _suspended or w <= 0.0 or int(main.get("cloud_detail")) < 1 or bool(main.get("clear_sky_override")):
		_state["weight"] = 0.0
		_state["glow"] = 1.0
		_prev = {}
		_publish(Vector4.ZERO, Vector4.ONE, 1.0)
		return
	var cam: Camera3D = _camera.get_ref() as Camera3D if _camera != null else null
	if cam == null or not cam.is_inside_tree():
		cam = get_viewport().get_camera_3d()
	var at := cam.global_position if cam != null else Vector3.ZERO
	var lat := float(main.get("latitude"))
	var lon := float(main.get("longitude"))
	var asl := float(main.get("cloud_ground_asl_m"))
	_poll_terrain(main, lat, lon, at)
	# ---- The weather toward the sun ------------------------------------------------------------
	var bearing := fposmod(rad_to_deg(atan2(sun.x, -sun.z)), 360.0)
	var evening := bearing > 180.0
	var side := SunwardSky.Side.EVENING if evening else SunwardSky.Side.MORNING
	var way: Array = []
	var fit := 1.0
	var drv := main.get_node_or_null("CloudSky")
	if override.has("way"):
		way = override["way"]
	elif clock != null and drv != null and str((drv.call("state") as Dictionary).get("source", "")) in WEATHER_SOURCES:
		way = _air.way_at(lat, lon, CloudSkyDriver.utc_unix_of(clock, float(main.call("get_absolute_hours"))), side)
		fit = SunPathMath.bearing_weight(bearing, SunwardSky.horizon_bearing_deg(lat, (int(main.get("month")) - 1) * 30.4 + int(main.get("day")), side))
	var known := fit if not way.is_empty() else 0.0
	_known = known if _video or override.has("way") else move_toward(_known, known, delta * KNOWN_PER_S)
	if way.is_empty():
		way = _last_way          # fading out
	_last_way = way
	# ---- The map ----------------------------------------------------------------------------------
	var hz := Vector2(sun.x, sun.z)
	var u := hz.normalized() if hz.length() > 0.001 else Vector2(0.0, 1.0)
	var heights := _layer_heights(drv)
	var terrain := _far.texture() != null and is_finite(asl) and bool(override.get("terrain", true))
	var now := {"t": Time.get_ticks_msec() * 0.001, "alt": alt, "u": u, "h": heights, "way": way, "known": _known,
		"cam": at, "ground": asl if is_finite(asl) else 0.0, "terrain": terrain}
	if _armed_frame < 0 and needs_update(_prev, now):
		PerfSpan.begin("sun_path")
		_prev = now
		draw(now, w)
		PerfSpan.end("sun_path")
	_state["weight"] = w
	_state["known"] = _known
	_state["way"] = way
	_state["evening"] = evening


func _poll_terrain(main: Node, lat: float, lon: float, at: Vector3) -> void:
	_far.ensure(lat, lon)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader != null and bool(loader.get("_built")):
		var g: PackedFloat32Array = loader.get("_base_dem_grid")
		var n := int(round(sqrt(float(g.size()))))
		_far.poll(at, float(loader.get("_built_center_elev")), g, n if n * n == g.size() else 0, float(loader.get("_built_extent")))


## The bases of the deck's three layers over the site's ground, km.
static func _layer_heights(drv: Node) -> Vector3:
	var out := Vector3(1.5, 4.0, 9.0)
	if drv == null:
		return out
	var pu: Dictionary = drv.call("pushed_uniforms")
	var gy := float(pu.get("cloud_ground_y", 0.0))
	var la: PackedVector4Array = pu.get("cloud_layers_a", PackedVector4Array())
	for i in mini(3, la.size()):
		if la[i].w > 0.0:
			out[i] = (la[i].y - gy) * 0.001
	return out


static func needs_update(prev: Dictionary, now: Dictionary) -> bool:
	if prev.is_empty():
		return true
	if float(now["t"]) - float(prev["t"]) < MIN_PERIOD_S:
		return false
	return absf(float(now["alt"]) - float(prev["alt"])) > ALT_MOVE_DEG \
		or (now["u"] as Vector2).distance_to(prev["u"]) > 0.003 \
		or ((now["h"] as Vector3) - (prev["h"] as Vector3)).length() > 0.03 \
		or (now["cam"] as Vector3).distance_to(prev["cam"]) > CAM_MOVE_M \
		or absf(float(now["known"]) - float(prev["known"])) > 0.01 \
		or bool(now["terrain"]) != bool(prev["terrain"]) \
		or absf(float(now["ground"]) - float(prev["ground"])) > 50.0 \
		or _way_moved(now["way"], prev["way"])


static func _way_moved(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return true
	for i in a.size():
		var d: Vector4 = (a[i] as Vector4) - (b[i] as Vector4)
		if absf(d.y) + absf(d.z) + absf(d.w) > 0.01:
			return true
	return false


## Draws the map at the end of this frame and works out the few numbers beside it. The studio tool
## (tools/diag/cloud_look_diag.gd) calls it itself.
func draw(now: Dictionary, weight: float) -> void:
	var way: Array = now["way"]
	var known := float(now["known"]) if not way.is_empty() else 0.0
	var u: Vector2 = now["u"]
	var alt := float(now["alt"])
	var cam: Vector3 = now["cam"]
	var terrain := bool(now["terrain"]) and _far.texture() != null
	var h: Vector3 = now["h"]
	if _mat != null:
		_mat.set_shader_parameter("layer_h", Vector4(h.x, h.y, h.z, 0.0))
		_mat.set_shader_parameter("sun_alt_deg", alt)
		_mat.set_shader_parameter("sun_u", u)
		_mat.set_shader_parameter("way_known", known)
		_mat.set_shader_parameter("cam_km", Vector2(cam.x, cam.z) * 0.001)
		_mat.set_shader_parameter("ground_km", float(now["ground"]) * 0.001)
		_mat.set_shader_parameter("far_half_km", FarTerrain.HALF_KM if terrain else 0.0)
		if terrain:
			_mat.set_shader_parameter("far_tex", _far.texture())
		var pw := PackedVector4Array()
		for k in 4:
			pw.append(way[k] if k < way.size() else Vector4(100.0 * (k + 1), 0.0, 0.0, 0.0))
		_mat.set_shader_parameter("way", pw)
		_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		_armed_frame = Engine.get_frames_drawn()
	var rise := rise_fn(now) if terrain else Callable()
	var th := Vector4.ONE
	for k in 4:
		var open := SunPathMath.light(float(SunPathMath.TOWER_H[k]), Vector2.ZERO, alt, [], rise) if terrain else 1.0
		th[k] = open * lerpf(1.0, SunPathMath.light(float(SunPathMath.TOWER_H[k]), Vector2.ZERO, alt, way), known)
	var glow := 1.0
	if known > 0.0:
		glow = lerpf(1.0, 0.5 * (SunPathMath.light(1.5, Vector2(90.0, 0.0), alt, way) + SunPathMath.light(4.5, Vector2(90.0, 0.0), alt, way)), known)
	_state["renders"] = int(_state["renders"]) + 1
	_state["glow"] = glow
	_state["towers"] = th
	_publish(Vector4(u.x, u.y, weight, known), th, lerpf(1.0, glow, weight))


## The far ground over the site's, km, as SunPathMath.light asks for it.
func rise_fn(now: Dictionary) -> Callable:
	var g := _far.grid()
	var u: Vector2 = now["u"]
	var r := Vector2(-u.y, u.x)
	var cam := Vector2((now["cam"] as Vector3).x, (now["cam"] as Vector3).z)
	var ground := float(now["ground"])
	return func(toward: float, right: float) -> float:
		var p := cam + (u * toward + r * right) * 1000.0
		return (FarTerrain.height_m(g, p.x, p.y) - ground) * 0.001


func _publish(p: Vector4, towers: Vector4, glow: float) -> void:
	var key := [p, towers, glow]
	if key == _pushed:
		return
	_pushed = key
	RenderingServer.global_shader_parameter_set(&"sun_way", p)
	RenderingServer.global_shader_parameter_set(&"sun_way_h", towers)
	RenderingServer.global_shader_parameter_set(&"sun_way_glow", glow)
