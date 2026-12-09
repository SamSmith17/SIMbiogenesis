class_name TornadoVfx
extends Node3D
## Draws every tornado on the ground within reach (F-048 slice 6b). A Main child ("TornadoVfx").
## What a tornado looks like at an instant is TornadoLook.look(record, clock): a pure function of
## the storm record and the sim clock, so it forms, ropes out and lifts with the clock and scrubs
## back the same way. Only the turning of the cloud and the debris runs on the cosmetic clock
## (SimFxRate: still while paused). Look only: nothing in the simulation reads it.
##
## Each tornado is a TornadoView (three ray-marched volumes in world space, depth tested against
## the scene: tornado_volume.gdshader). While no tornado is in the list (or extreme weather is
## off) nothing processes: a one-second Timer looks at StormOverlay.rev and wakes it.

const REACH_M := 25000.0      # tornadoes further than this from the camera are not drawn
const WAKE_S := 1.0
const FX_CAP := 3.0           # the cosmetic clock's cap (SimFxRate)
const GROUND_EVERY_M := 5.0   # ground height asked again after the tornado moves this far
const QUALITY := [0.5, 0.75, 1.0, 1.4]   # ray-march steps by Main.cloud_detail 0..3

var _views: Dictionary = {}         # storm id -> TornadoView
var _ground: Dictionary = {}        # storm id -> Vector3(x, y, z) of the last ground query
var _tornadoes: Array = []          # the tornado records in the list
var _rev := -1
var _t_fx := 0.0
var _noise: Texture3D = null
var _noise_task := -1
var _noise_imgs: Array = []
var _timer: Timer
var _last := {}


func _ready() -> void:
	_timer = Timer.new()
	_timer.wait_time = WAKE_S
	_timer.autostart = true
	_timer.timeout.connect(_wake)
	add_child(_timer)
	set_process(false)


func _exit_tree() -> void:
	if _noise_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_noise_task)
		_noise_task = -1


## {active (ids drawn), views, t_fx, noise, tornadoes}; for checks.
func state() -> Dictionary:
	var s := _last.duplicate()
	s["views"] = _views.size()
	s["tornadoes"] = _tornadoes.size()
	s["t_fx"] = _t_fx
	s["noise"] = _noise != null
	s["processing"] = is_processing()
	return s


## The drawn view of storm `id`, or null.
func view_of(id: String) -> TornadoView:
	return _views.get(id) as TornadoView


func _wake() -> void:
	_refresh_list()
	var want := not _tornadoes.is_empty() or not _views.is_empty()
	if want != is_processing():
		set_process(want)
	if want:
		_update()


func _process(delta: float) -> void:
	var main := get_parent()
	_t_fx += delta * SimFxRate.rate_for_cap(main, FX_CAP)
	_noise_step(main)
	_update()


## The tornado records, read again only when the storm list (or the extreme-weather switch) moved.
func _refresh_list() -> void:
	if StormOverlay.rev == _rev:
		return
	_rev = StormOverlay.rev
	_tornadoes = []
	if StormOverlay.idle:
		return
	var ew := get_node_or_null("/root/ExtremeWeather")
	if ew == null or not ew.has_method("storm_events"):
		return
	for e in ew.call("storm_events"):
		if e is Dictionary and str((e as Dictionary).get("kind", "")) == "tornado":
			_tornadoes.append(e)


func _update() -> void:
	var main := get_parent()
	_refresh_list()
	var h := float(main.call("get_absolute_hours")) if main != null and main.has_method("get_absolute_hours") else NAN
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var eye := cam.global_position if cam != null else Vector3.ZERO
	var seen := {}
	if is_finite(h):
		for ev: Dictionary in _tornadoes:
			var lk := TornadoLook.look(ev, h)
			if not bool(lk.get("on", false)):
				continue
			var x := float(lk["x"])
			var z := float(lk["z"])
			if Vector2(x - eye.x, z - eye.z).length() > REACH_M:
				continue
			var id := str(ev.get("id", ""))
			seen[id] = true
			var v := _views.get(id) as TornadoView
			if v == null:
				v = TornadoView.new()
				v.name = "Tornado_" + id.validate_node_name()
				add_child(v)
				_views[id] = v
				if _noise != null:
					v.set_noise(_noise)
			v.global_position = Vector3(x, _ground_y(main, id, x, z), z)
			v.apply(lk, _t_fx, _light(main, cam))
	for id: String in _views.keys():
		if not seen.has(id):
			(_views[id] as Node).queue_free()
			_views.erase(id)
			_ground.erase(id)
	_last = {"active": seen.keys(), "abs_h": h}


func _ground_y(main: Node, id: String, x: float, z: float) -> float:
	var g: Variant = _ground.get(id)
	if g is Vector3 and Vector2((g as Vector3).x - x, (g as Vector3).z - z).length() < GROUND_EVERY_M:
		return (g as Vector3).y
	var y := 0.0
	var loader := main.get_node_or_null("TerrainLoader") if main != null else null
	if loader != null and loader.has_method("_ground_height_at"):
		var gy := float(loader.call("_ground_height_at", x, z))
		if is_finite(gy):
			y = gy
	_ground[id] = Vector3(x, y, z)
	return y


func _light(main: Node, cam: Camera3D) -> Dictionary:
	var out := {"exposure": 1.0}
	var sun := main.get("sun") as DirectionalLight3D if main != null else null
	if sun != null:
		var to_sun := sun.global_transform.basis.z.normalized()
		var c := sun.light_color * (sun.light_energy if sun.visible else 0.0)   # as the studio tunes it
		out["sun_dir"] = to_sun
		out["sun_col"] = Vector3(c.r, c.g, c.b)
		out["sun_vis"] = 0.15 if to_sun.y > sin(deg_to_rad(8.0)) else 0.5
	var we := main.get("environment") as WorldEnvironment if main != null else null
	if we != null and we.environment != null:
		var env := we.environment
		var hz := env.fog_light_color.srgb_to_linear()
		out["haze_density"] = env.fog_density if env.fog_enabled else 0.0
		out["haze_col"] = Vector3(hz.r, hz.g, hz.b)
	var detail := int(main.get("cloud_detail")) if main != null and main.get("cloud_detail") != null else 2
	out["quality"] = QUALITY[clampi(detail, 0, 3)]
	if cam != null:
		var vh := maxf(get_viewport().get_visible_rect().size.y, 1.0)
		out["min_px_r"] = 1.2 * 2.0 * tan(deg_to_rad(cam.fov) * 0.5) / vh
	return out


## The 3D noise the volumes read: the sky's (CloudSkyDriver) when it has one, else built here once.
func _noise_step(main: Node) -> void:
	if _noise != null:
		return
	var drv := main.get_node_or_null("CloudSky") if main != null else null
	if drv != null and drv.has_method("noise_texture"):
		_noise = drv.call("noise_texture") as Texture3D
	if _noise == null:
		if _noise_task < 0:
			_noise_task = WorkerThreadPool.add_task(_build_noise, false, "tornado noise 3D")
			return
		if not WorkerThreadPool.is_task_completed(_noise_task):
			return
		WorkerThreadPool.wait_for_task_completion(_noise_task)
		_noise_task = -1
		_noise = CloudNoise3D.make_texture(_noise_imgs)
		_noise_imgs = []
	for v in _views.values():
		(v as TornadoView).set_noise(_noise)


func _build_noise() -> void:
	_noise_imgs = CloudNoise3D.build_images()
