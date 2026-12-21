class_name SnowSkin
extends Node

## Depth on the ground (F-051 Phase 3): a child of SnowRuntime ("Skin") that keeps the snow skin's window
## round the camera. LOOK ONLY: feet, people, props, energy, water and rain never read it.
##
## The skin is ONE flat mesh of SnowGround.CELLS squares; the shader (core/snow/snow_skin_body.gdshaderinc)
## lifts each vertex off the drawn ground by the snow's depth there. This node makes what the shader reads
## for a window, as three shader globals (project.godot):
##   snow_ground_tex  the drawn ground under each vertex, how much snow may lie, the ground's normal
##   snow_clear_tex   where no skin lies (houses, water), a thin one (roads), under evergreens
##   snow_skin_rect   (smallest x, smallest z, 1 / span, on)
##
## WHEN. Only while snow deep enough to stand off the ground lies here, at Medium graphics and up, with the
## camera near the ground and not flying fast: otherwise there is no mesh and nothing is worked out. A new
## window is made when the camera has moved a SNAP_M step, the ground on screen changed, or what stands on it
## did; at most every SnowGround.MIN_PERIOD_S. Standing still makes nothing. The window is worked out on a
## WorkerThreadPool task (always joined on exit) and goes to the graphics card in one step on a turn from
## FramePacer: both textures and the window's place in the same frame, the old window drawn until then.

const NODE_MESH := "SkinMesh"
const LOOK_S := 0.5
const OFF := Vector4(0.0, 0.0, 1.0, 0.0)
const P_SHADER := "res://core/snow/snow_skin.gdshader"
const P_SHADER_NO_SDFGI := "res://core/snow/snow_skin_no_sdfgi.gdshader"
## Snow thinner than this everywhere in the window: nothing to stand off the ground.
const MIN_DEPTH_M := SnowGround.THIN_FROM_M * 0.8
const KEEP_STEPS := 32

var _loader: Node
var _main: Node
var _snow: Node
var _camera: WeakRef = null
var _headless := false
var _enabled := true
var _depth_scale := 1.0
var _shown := true

var _acc := LOOK_S
var _on := false
var _origin := Vector2.ZERO
var _placed := false
var _prev: Dictionary = {}
var _waited := 0
var _hi_origin := Vector2(INF, INF)
var _hi_y := 0.0
var _ground_under_cam := 0.0
var _last_cam := Vector3(INF, INF, INF)
var _last_cam_ms := 0
var _speed_ms := 0.0

var _sources: Dictionary = {}
var _sources_sig := 0
var _have_sources := false

var _task := -1
var _job: Dictionary = {}
var _pending: Dictionary = {}

var _mi: MeshInstance3D = null
var _mat: ShaderMaterial = null
var _ground_tex: ImageTexture = null
var _clear_tex: ImageTexture = null
var _ground: PackedFloat32Array = PackedFloat32Array()
var _clear: PackedByteArray = PackedByteArray()
var _rect := OFF
var _rect_sent := false
var _builds := 0
## The flat grid and the shader, kept while the snow is away (under 1 MB), so its return costs no long frame.
var _mesh: ArrayMesh
var _shader: Shader
## What the last windows cost: [{sources_ms, gather_ms, build_ms, upload_ms}], newest last.
var _steps: Array = []
var _sources_ms := 0.0


func setup(loader: Node, main: Node, snow: Node) -> void:
	_loader = loader
	_main = main
	_snow = snow


func _ready() -> void:
	_headless = DisplayServer.get_name() == "headless"
	_warm()
	_push(OFF)


func _exit_tree() -> void:
	_cancel_job()
	_join()
	_push(OFF)
	_drop_mesh()


# --- the tick -----------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _headless or _main == null or not is_instance_valid(_main) or _loader == null or not is_instance_valid(_loader):
		return
	_poll_worker()
	if not _pending.is_empty():
		if FramePacer.claim("snow_skin", _waited):
			_waited = 0
			PerfSpan.begin("snow_skin")
			_publish(_pending)
			_pending = {}
			PerfSpan.end("snow_skin")
		else:
			_waited += 1
	_acc += delta
	if _acc >= LOOK_S:
		_acc = 0.0
		PerfSpan.begin("snow_skin")
		_look()
		PerfSpan.end("snow_skin")
	if _mi != null:
		_follow_eye()


func _cam() -> Camera3D:
	var cam: Camera3D = _camera.get_ref() as Camera3D if _camera != null else null
	if cam == null or not cam.is_inside_tree():
		cam = get_viewport().get_camera_3d()
	return cam


## Every frame the skin is there: where the eye is, and how much of the skin its height leaves.
func _follow_eye() -> void:
	var cam := _cam()
	if cam == null:
		return
	var eye := cam.global_position
	var fade := SnowGround.alt_fade(eye.y - _ground_under_cam)
	if _speed_ms > SnowGround.SPEED_MAX_MS:
		fade = 0.0
	_mat.set_shader_parameter("ssk_eye", eye)
	_mat.set_shader_parameter("ssk_fade", fade)
	_mi.visible = _shown and fade > 0.001 and _rect.w > 0.5


func _look() -> void:
	var cam := _cam()
	var want := _enabled and cam != null and bool(_loader.get("load_completed")) and _tier() >= 1
	if want:
		var eye := cam.global_position
		var now_ms := Time.get_ticks_msec()
		if _last_cam.is_finite() and now_ms > _last_cam_ms:
			_speed_ms = _last_cam.distance_to(eye) / (float(now_ms - _last_cam_ms) / 1000.0)
		_last_cam = eye
		_last_cam_ms = now_ms
		_ground_under_cam = float(_loader.call("ground_height_at", eye.x, eye.z))
		_origin = SnowGround.origin_for(Vector2(eye.x, eye.z))
		_placed = true
		want = _snow_in_window() and eye.y - _ground_under_cam < SnowGround.ALT_TO_M
	if want != _on:
		_on = want
		if not want:
			_sleep()
	if not _on:
		return
	_push_state()
	# What stands on the ground: read again only when it changed, on a turn of its own.
	var sig := int(_loader.call("snow_sources_sig"))
	if not _have_sources or sig != _sources_sig:
		if not FramePacer.claim("snow_skin", _waited):
			_waited += 1
			_acc = LOOK_S
			return
		_waited = 0
		var t0 := Time.get_ticks_usec()
		_sources = _loader.call("snow_sources")
		_sources_ms = float(Time.get_ticks_usec() - t0) / 1000.0
		_sources_sig = sig
		_have_sources = true
	_maybe_build()


## The shader is compiled while the world loads: left to the first snowfall it was one 130 to 230 ms frame.
func _warm() -> void:
	if _headless or _main == null or _tier() < 1:
		return
	_shader = load(P_SHADER if TerrainBuilder.sdfgi_on_terrain else P_SHADER_NO_SDFGI) as Shader
	_mat = ShaderMaterial.new()
	_mat.shader = _shader
	# Asking for its parameters makes the renderer finish it now.
	RenderingServer.get_shader_parameter_list(_shader.get_rid())


func _tier() -> int:
	var q: Variant = _main.get("graphics_quality")
	return int(q) if q != null else 2


## Is the snow anywhere in this window deep enough to stand off the ground?
func _snow_in_window() -> bool:
	if not _placed:
		return false
	if _snow != null and bool(_snow.get("force_on")):
		return true
	var look: Variant = _main.get("_wx_look_pushed")
	if look is Vector4 and (look as Vector4).x > MIN_DEPTH_M:
		return true
	var bands: Node = _snow.get("bands") if _snow != null else null
	if bands != null and bool(bands.call("on")):
		if _hi_origin != _origin:
			_hi_origin = _origin
			_hi_y = -INF
			for i in 25:
				var p := _origin + Vector2(float(i % 5), float(i / 5)) * (SnowGround.SPAN_M / 4.0)
				_hi_y = maxf(_hi_y, float(_loader.call("ground_height_at", p.x, p.y)))
		return float(bands.call("depth_at_y", _hi_y)) > MIN_DEPTH_M
	return float(_main.call("get_snow_depth_m")) > MIN_DEPTH_M


## The ground material's own snow values, so the skin's snow is the ground's.
func _push_state() -> void:
	if _mat == null:
		return
	var path := P_SHADER if TerrainBuilder.sdfgi_on_terrain else P_SHADER_NO_SDFGI
	if _mat.shader == null or _mat.shader.resource_path != path:
		_mat.shader = load(path) as Shader
	_mat.set_shader_parameter("snow_amount", clampf(float(_main.call("get_snow_amount")), 0.0, 1.0))
	_mat.set_shader_parameter("snow_depth_m", clampf(float(_main.call("get_snow_depth_m")), 0.0, SeasonModel.SNOW_DEPTH_MAX_M))
	_mat.set_shader_parameter("ssk_scale", _depth_scale)
	var terrain := _main.get_node_or_null("Terrain")
	var ground: MeshInstance3D = null
	if terrain != null:
		ground = terrain.get_node_or_null("DetailGround") as MeshInstance3D
		if ground == null:
			ground = terrain.get_node_or_null("Ground") as MeshInstance3D
	var gm := ground.material_override as ShaderMaterial if ground != null else null
	if gm != null:
		for key: String in ["snow_color", "snow_slope_min", "snow_slope_max", "ground_sky_fill", "cloud_shadow_receive"]:
			var v: Variant = gm.get_shader_parameter(key)
			if v != null:
				_mat.set_shader_parameter(key, v)


# --- a window ---------------------------------------------------------------------------------------------------------

func _maybe_build() -> void:
	if _task >= 0 or not _pending.is_empty():
		return
	var now := {"t": float(Time.get_ticks_msec()) / 1000.0, "origin": _origin, "on": true,
			"sig": hash([int(_loader.call("drawn_ground_rev")), _sources_sig])}
	if not SnowGround.needs_update(_prev, now):
		return
	var t0 := Time.get_ticks_usec()
	var inp: Dictionary = _loader.call("snow_ground_inputs", _origin)
	# The edit tiles may have been brought up to date just now.
	now["sig"] = hash([int(_loader.call("drawn_ground_rev")), _sources_sig])
	inp["blocked"] = _sources.get("blocked", [])
	inp["ploughed"] = _sources.get("ploughed", [])
	inp["crowns"] = _sources.get("crowns", PackedFloat32Array())
	_prev = now
	_job = {"inp": inp, "origin": _origin, "stop": [false], "sources_ms": _sources_ms, "need_mesh": _mesh == null,
			"shader_path": P_SHADER if TerrainBuilder.sdfgi_on_terrain else P_SHADER_NO_SDFGI,
			"gather_ms": float(Time.get_ticks_usec() - t0) / 1000.0}
	_sources_ms = 0.0
	_task = WorkerThreadPool.add_task(_work.bind(_job), false, "snow skin")


## On a worker: only its own job.
static func _work(job: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var stop: Array = job["stop"]
	var out := SnowGround.build(job["inp"], job["origin"], func() -> bool: return bool(stop[0]))
	if out.is_empty():
		return
	var v := SnowGround.VERTS
	var px := SnowGround.CLEAR_PX
	# Made once and kept: on the main thread the grid and the shader were a 125 ms frame when snow first lay.
	if bool(job["need_mesh"]):
		job["mesh_arrays"] = SnowGround.mesh_arrays()
	job["shader"] = load(str(job["shader_path"]))
	job["ground"] = out["ground"]
	job["clear"] = out["clear"]
	job["y_min"] = out["y_min"]
	job["y_max"] = out["y_max"]
	job["ground_img"] = Image.create_from_data(v, v, false, Image.FORMAT_RGBAF, (out["ground"] as PackedFloat32Array).to_byte_array())
	job["clear_img"] = Image.create_from_data(px, px, false, Image.FORMAT_RG8, out["clear"])
	job["build_ms"] = float(Time.get_ticks_usec() - t0) / 1000.0


func _poll_worker() -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_join()
		if _on and _job.has("ground_img"):
			_pending = _job
		_job = {}


func _cancel_job() -> void:
	if _job.has("stop"):
		(_job["stop"] as Array)[0] = true


func _join() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


## The new window: both textures and its place in one frame.
func _publish(job: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	_ensure_mesh(job)
	var first := _ground_tex == null
	if first:
		_ground_tex = ImageTexture.create_from_image(job["ground_img"])
		_clear_tex = ImageTexture.create_from_image(job["clear_img"])
		RenderingServer.global_shader_parameter_set("snow_ground_tex", _ground_tex)
		RenderingServer.global_shader_parameter_set("snow_clear_tex", _clear_tex)
	else:
		_ground_tex.update(job["ground_img"])
		_clear_tex.update(job["clear_img"])
	_ground = job["ground"]
	_clear = job["clear"]
	var o: Vector2 = job["origin"]
	var lo := float(job["y_min"])
	var hi := float(job["y_max"])
	_mi.custom_aabb = AABB(Vector3(o.x, lo - 1.0, o.y), Vector3(SnowGround.SPAN_M, hi - lo + SnowGround.LIFT_MAX_M + 2.0, SnowGround.SPAN_M))
	_push(Vector4(o.x, o.y, 1.0 / SnowGround.SPAN_M, 1.0))
	_push_state()
	_follow_eye()
	_builds += 1
	_steps.append({"sources_ms": float(job.get("sources_ms", 0.0)), "gather_ms": float(job.get("gather_ms", 0.0)),
			"build_ms": float(job.get("build_ms", 0.0)), "upload_ms": float(Time.get_ticks_usec() - t0) / 1000.0})
	if _steps.size() > KEEP_STEPS:
		_steps.pop_front()


func _ensure_mesh(job: Dictionary) -> void:
	if _mi != null:
		return
	if _mesh == null:
		_mesh = ArrayMesh.new()
		_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, job["mesh_arrays"] if job.has("mesh_arrays") else SnowGround.mesh_arrays())
	if _mat == null or _shader != job["shader"]:
		_shader = job["shader"] as Shader
		_mat = ShaderMaterial.new()
		_mat.shader = _shader
	_mi = MeshInstance3D.new()
	_mi.name = NODE_MESH
	_mi.mesh = _mesh
	_mi.material_override = _mat
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_mi.visible = false
	add_child(_mi)


func _drop_mesh() -> void:
	if is_instance_valid(_mi):
		_mi.queue_free()
	_mi = null
	_ground_tex = null
	_clear_tex = null
	_ground = PackedFloat32Array()
	_clear = PackedByteArray()


func _push(v: Vector4) -> void:
	if v == _rect and _rect_sent:
		return
	_rect = v
	_rect_sent = true
	RenderingServer.global_shader_parameter_set("snow_skin_rect", v)


## No snow to stand off the ground: no mesh, nothing published, nothing to do.
func _sleep() -> void:
	_cancel_job()
	_pending = {}
	_prev = {}
	_have_sources = false
	_sources = {}
	_push(OFF)
	_drop_mesh()


# --- for others ------------------------------------------------------------------------------------------------------------

## The camera the window follows; null = the one on screen (a video export draws through its own).
func set_camera(cam: Camera3D) -> void:
	if cam == (_camera.get_ref() if _camera != null else null):
		return
	_camera = weakref(cam) if cam != null else null
	_acc = LOOK_S


## Off: the ground's snow is colour only, as before the skin. For checks and comparisons.
func set_enabled(on: bool) -> void:
	_enabled = on
	_acc = LOOK_S


func enabled() -> bool:
	return _enabled


## Not drawn, but kept up to date (an on / off comparison with nothing made again). For checks.
func set_shown(on: bool) -> void:
	_shown = on
	if _mi != null:
		_mi.visible = _mi.visible and on


## "Snow depth drawn": 0 = a flat skin (none), 1 = the modelled depth.
func set_depth_scale(v: float) -> void:
	_depth_scale = clampf(v, 0.0, 1.0)
	if _mat != null:
		_mat.set_shader_parameter("ssk_scale", _depth_scale)


## A new window as soon as it can be made, changed or not.
func redraw_now() -> void:
	_prev = {}
	_waited = FramePacer.MAX_WAIT_FRAMES
	_acc = LOOK_S


## Nothing waiting: what is published is what stands here.
func settled() -> bool:
	return _task < 0 and _pending.is_empty() and (not _on or (not _prev.is_empty() and _rect.w > 0.5 \
			and Vector2(_rect.x, _rect.y) == _origin))


## The published window's ground (SnowGround.build's `ground`, a reference) and mask; empty with none.
func ground() -> PackedFloat32Array:
	return _ground if _rect.w > 0.5 else PackedFloat32Array()


func clear_mask() -> PackedByteArray:
	return _clear if _rect.w > 0.5 else PackedByteArray()


func mesh_instance() -> MeshInstance3D:
	return _mi


## {on, shown, builds, origin, rect, busy, settled, speed_ms, steps: [{sources_ms, gather_ms, build_ms, upload_ms}]}
func state() -> Dictionary:
	return {"on": _on, "shown": _mi != null and _mi.visible, "builds": _builds, "origin": Vector2(_rect.x, _rect.y),
			"rect": _rect, "busy": _task >= 0 or not _pending.is_empty(), "settled": settled(),
			"speed_ms": _speed_ms, "steps": _steps.duplicate(true)}
