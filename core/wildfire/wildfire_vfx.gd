class_name WildfireVfx
extends Node3D
## Draws the wildfires (F-048 slices 8b and 8c): Main child "WildfireVfx", made by the ExtremeWeather
## director beside WildfireRuntime. For every fire whose arrival map is worked out:
##   * the plume (WildfirePlumeView, wildfire_plume.gdshader) while it burns, seen from far off;
##   * the ground and plants charred behind the front and embers at night (WildfireGround's shader
##     globals, read by the terrain and the vegetation; one fire at a time: the nearest);
##   * the flame cards along the burning edge near the camera (WildfireFlames).
## All of it is WildfireLook of the record, the map and the clock: it scrubs. The billows and the
## flames move on the fire's cosmetic clock (SimFxRate: still while paused). Look only.
## While nothing burns nothing processes: a one-second Timer looks at the clock and the runtime, and
## keeps the burnt ground's map up (or takes it down before an ignition).

const NODE_NAME := "WildfireVfx"
const REACH_M := 60000.0
const WAKE_S := 1.0
const GROUND_EVERY_M := 50.0
const QUALITY := [0.3, 0.5, 0.75, 1.2]   # ray-march steps by Main.cloud_detail 0..3

var _views: Dictionary = {}      # fire id -> WildfirePlumeView
var _ground_y: Dictionary = {}   # fire id -> Vector3(x, y, z) of the last ground query
var _flames: WildfireFlames
var _noise: Texture3D = null
var _noise_task := -1
var _noise_imgs: Array = []
var _timer: Timer
var _last := {}
var _no_fuel_fn := Callable()
var _no_fuel_key := 0


static func find(main: Node) -> WildfireVfx:
	return main.get_node_or_null(NODE_NAME) as WildfireVfx if main != null else null


func _ready() -> void:
	_timer = Timer.new()
	_timer.wait_time = WAKE_S
	_timer.autostart = true
	_timer.timeout.connect(_wake)
	add_child(_timer)
	_flames = WildfireFlames.new()
	add_child(_flames)
	set_process(false)
	_wake.call_deferred()


func _exit_tree() -> void:
	if _noise_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_noise_task)
		_noise_task = -1
	WildfireGround.clear()


## {burning (ids with a plume), views, ground (WildfireGround.last), flames, processing, abs_h}; checks.
func state() -> Dictionary:
	var s := _last.duplicate()
	s["views"] = _views.size()
	s["flames"] = _flames.count if _flames != null else 0
	s["ground"] = WildfireGround.last.duplicate()
	s["processing"] = is_processing()
	s["noise"] = _noise != null
	return s


func view_of(id: String) -> WildfirePlumeView:
	return _views.get(id) as WildfirePlumeView


func flames() -> WildfireFlames:
	return _flames


func _wake() -> void:
	var burning := _update()
	if burning != is_processing():
		set_process(burning)


func _process(_delta: float) -> void:
	_noise_step(get_parent())
	if not _update():
		set_process(false)


## Draws what the clock says; true while a fire burns (a plume to draw).
func _update() -> bool:
	var main := get_parent()
	var rt := WildfireRuntime.find(main)
	var h := float(main.call("get_absolute_hours")) if main != null and main.has_method("get_absolute_hours") else NAN
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var eye := cam.global_position if cam != null else Vector3.ZERO
	var light := _light(main, cam)
	var t_fx := SimFxRate.now(main, SimFxRate.SYS_FIRE)
	var seen := {}
	var ground_map := {}
	var ground_d := INF
	if rt != null and is_finite(h):
		for id: String in rt.ids():
			var map := rt.map_of(id)
			if map.is_empty():
				continue
			var ev := rt.ev_of(id)
			if h >= float(map["ignite_h"]):
				var c: Vector2 = map["centre"]
				var dc := Vector2(c.x - eye.x, c.y - eye.z).length()
				if dc < ground_d:
					ground_d = dc
					ground_map = map
			var lk := WildfireLook.plume(ev, map, h)
			if not bool(lk.get("on", false)):
				continue
			var x := float(lk["x"])
			var z := float(lk["z"])
			if Vector2(x - eye.x, z - eye.z).length() > REACH_M:
				continue
			seen[id] = true
			var v := _views.get(id) as WildfirePlumeView
			if v == null:
				v = WildfirePlumeView.new()
				v.name = "Plume_" + id.validate_node_name()
				add_child(v)
				_views[id] = v
				if _noise != null:
					v.set_noise(_noise)
			v.global_position = Vector3(x, _ground(main, id, x, z), z)
			v.apply(lk, t_fx, light)
	for id: String in _views.keys():
		if not seen.has(id):
			(_views[id] as Node).queue_free()
			_views.erase(id)
			_ground_y.erase(id)
	var night := float(light.get("night", 0.0))
	if ground_map.is_empty():
		WildfireGround.clear()
		_flames.clear()
	else:
		WildfireGround.publish(ground_map, h, night)
		var loader := TerrainSurfaceQuery.find_terrain_loader(main) if main != null else null
		var hf := Callable()
		if loader != null and loader.has_method("_ground_height_at"):
			hf = func(x: float, z: float) -> float: return float(loader.call("_ground_height_at", x, z))
		if not seen.is_empty():
			_flames.update_flames(ground_map, h, eye, t_fx, night, float(light.get("quality", 1.0)), hf, _no_fuel(loader, ground_map))
		else:
			_flames.clear()
	_last = {"burning": seen.keys(), "abs_h": h}
	return not seen.is_empty()


## Where nothing burns whatever the 20 m fuel raster says (a road, water, a building): the loader's
## own test, made once per fire map.
func _no_fuel(loader: Node, map: Dictionary) -> Callable:
	var k := hash([map.get("ignite_h", 0.0), map.get("burned_n", 0), map.get("centre", Vector2.ZERO)])
	if k != _no_fuel_key:
		_no_fuel_key = k
		_no_fuel_fn = Callable()
		if loader != null and loader.has_method("veg_point_excluded_callable"):
			var c: Variant = loader.call("veg_point_excluded_callable")
			if c is Callable:
				_no_fuel_fn = c
	return _no_fuel_fn


func _ground(main: Node, id: String, x: float, z: float) -> float:
	var g: Variant = _ground_y.get(id)
	if g is Vector3 and Vector2((g as Vector3).x - x, (g as Vector3).z - z).length() < GROUND_EVERY_M:
		return (g as Vector3).y
	var y := 0.0
	var loader := TerrainSurfaceQuery.find_terrain_loader(main) if main != null else null
	if loader != null and loader.has_method("_ground_height_at"):
		var gy := float(loader.call("_ground_height_at", x, z))
		if is_finite(gy):
			y = gy
	_ground_y[id] = Vector3(x, y, z)
	return y


func _light(main: Node, cam: Camera3D) -> Dictionary:
	var out := {"exposure": 1.0, "night": 0.0}
	var sun := main.get("sun") as DirectionalLight3D if main != null else null
	if sun != null:
		var to_sun := sun.global_transform.basis.z.normalized()
		var c := sun.light_color * (sun.light_energy if sun.visible else 0.0)
		out["sun_dir"] = to_sun
		out["sun_col"] = Vector3(c.r, c.g, c.b)
		out["night"] = DaylightModel.night_amount(to_sun.y)
	var we := main.get("environment") as WorldEnvironment if main != null else null
	if we != null and we.environment != null:
		var env := we.environment
		var hz := env.fog_light_color.srgb_to_linear()
		out["haze_density"] = env.fog_density if env.fog_enabled else 0.0
		out["haze_col"] = Vector3(hz.r, hz.g, hz.b)
	var detail := int(main.get("cloud_detail")) if main != null and main.get("cloud_detail") != null else 2
	out["quality"] = QUALITY[clampi(detail, 0, 3)]
	out["fine"] = 1.0 if detail >= 2 else 0.0
	return out


## The 3D noise the plume reads: the sky's (CloudSkyDriver) when it has one, else built here once.
func _noise_step(main: Node) -> void:
	if _noise != null:
		return
	var drv := main.get_node_or_null("CloudSky") if main != null else null
	if drv != null and drv.has_method("noise_texture"):
		_noise = drv.call("noise_texture") as Texture3D
	if _noise == null:
		if _noise_task < 0:
			_noise_task = WorkerThreadPool.add_task(_build_noise, false, "wildfire noise 3D")
			return
		if not WorkerThreadPool.is_task_completed(_noise_task):
			return
		WorkerThreadPool.wait_for_task_completion(_noise_task)
		_noise_task = -1
		_noise = CloudNoise3D.make_texture(_noise_imgs)
		_noise_imgs = []
	for v in _views.values():
		(v as WildfirePlumeView).set_noise(_noise)


func _build_noise() -> void:
	_noise_imgs = CloudNoise3D.build_images()
