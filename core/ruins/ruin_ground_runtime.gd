class_name RuinGroundRuntime
extends Node

## Ruins and reclamation (F-045 Phase 4a): keeps the ground mask for the
## terrain shader. A child of RuinRuntime. The mask is built (RuinGround, on a
## WorkerThreadPool task) only while something is ruined, and again only when
## roads, houses or the painted records change: the years are the shader's
## globals, so moving the slider rebuilds nothing. Frees the textures and zeroes
## the globals when nothing is ruined any more, and on exit.

const TICK_S := 0.5
const GLOBAL_RECT := "ruin_ground_rect"
const GLOBAL_TEX := "ruin_ground_tex"
const GLOBAL_TABLE := "ruin_table_tex"

var _ruins: RuinRuntime
var _loader: Node
var _acc := 0.0
var _waited := 0
var _task := -1
var _out := {}
var _task_sig := ""
var _built_sig := ""
var _again := false
var _tex: ImageTexture
var _table: ImageTexture
## For checks: how many masks were built, the last one's size, its build time.
var builds := 0
var last_px := 0
var start_us := 0   ## main-thread cost of handing the job over (check API)
var finish_us := 0   ## main-thread cost of the upload (check API)
var last_ms := 0
var last_result: Dictionary = {}
## Checks hold the mask off (or back on) without touching the world.
var enabled := true


func setup(ruins: RuinRuntime, loader: Node) -> void:
	_ruins = ruins
	_loader = loader


func _process(delta: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_finish()
	_acc += delta
	if _acc < TICK_S and _waited == 0:
		return
	_acc = 0.0
	_check()


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	_clear_globals()


## The signature of everything the mask is made from but the years.
func signature() -> String:
	if _loader == null or not is_instance_valid(_loader):
		return ""
	var half := float(_loader.get("_detail_half_extent"))
	return "%d|%d|%s|%.1f|%d|%s" % [(_loader.call("get_osm_roads") as Array).size(),
		(_loader.call("get_osm_buildings") as Array).size(), _ruins.layer.bake_sig(), half, _max_px_tier(),
		str(_loader.call("roads_rev")) if _loader.has_method("roads_rev") else ""]


func is_built() -> bool:
	return not _built_sig.is_empty()


func is_busy() -> bool:
	return _task >= 0 or _waited > 0


func _max_px_tier() -> int:
	var main: Variant = _ruins.get("_main")
	if main != null and is_instance_valid(main) and main.get("graphics_quality") != null:
		return int(main.get("graphics_quality"))
	return 2


func _check() -> void:
	if _ruins == null or not is_instance_valid(_ruins) or _loader == null or not is_instance_valid(_loader):
		return
	if not enabled or not _ruins.is_active():
		if is_built():
			_clear_globals()
			_built_sig = ""
		_waited = 0
		return
	var sig := signature()
	if sig.is_empty() or sig == _built_sig or sig == _task_sig:
		_waited = 0
		return
	if _task >= 0:
		_again = true
		return
	if not FramePacer.claim("ruin_ground", _waited):
		_waited += 1
		return
	_waited = 0
	_start(sig)


func _start(sig: String) -> void:
	var t_start := Time.get_ticks_usec()
	var layer := _ruins.layer
	var half := float(_loader.get("_detail_half_extent"))
	var side := half * 2.0
	var px := RuinGround.px_for(side, _max_px_tier())
	var roads: Array = (_loader.call("get_osm_roads") as Array).duplicate()
	var houses: Array = (_loader.call("get_osm_buildings") as Array).duplicate()
	var regions: Array = []
	for r: Dictionary in layer.regions:
		regions.append({"poly": r["poly"], "rec": (r["rec"] as Dictionary).duplicate(true)})
	var recs: Dictionary = layer.recs_all().duplicate(true)
	var out := _out
	out.clear()
	_task_sig = sig
	_task = WorkerThreadPool.add_task(_work.bind(roads, houses, regions, recs, half, side, px, out,
		Time.get_ticks_msec()), false, "ruin ground mask")
	start_us = Time.get_ticks_usec() - t_start


static func _work(roads: Array, houses: Array, regions: Array, recs: Dictionary, half: float,
		side: float, px: int, out: Dictionary, t0: int) -> void:
	var res := RuinGround.build(roads, houses, regions, recs, Vector2(-half, -half), side, px)
	res["ms"] = Time.get_ticks_msec() - t0
	out.merge(res, true)


func _finish() -> void:
	var t_fin := Time.get_ticks_usec()
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	var res := _out.duplicate()
	var sig := _task_sig
	_task_sig = ""
	if res.is_empty():
		return
	var px: int = res["px"]
	var img := Image.create_from_data(px, px, false, Image.FORMAT_RGBA8, res["tex"])
	_tex = ImageTexture.create_from_image(img)
	var timg := Image.create_from_data(RuinGround.TABLE_W, 2, false, Image.FORMAT_RGBAF,
		(res["table"] as PackedFloat32Array).to_byte_array())
	_table = ImageTexture.create_from_image(timg)
	var rmin: Vector2 = res["rect_min"]
	RenderingServer.global_shader_parameter_set(GLOBAL_TEX, _tex)
	RenderingServer.global_shader_parameter_set(GLOBAL_TABLE, _table)
	RenderingServer.global_shader_parameter_set(GLOBAL_RECT, Vector4(rmin.x, rmin.y, 1.0 / float(res["size_m"]), 1.0))
	_built_sig = sig
	builds += 1
	last_px = px
	last_ms = int(res.get("ms", 0))
	last_result = res
	finish_us = Time.get_ticks_usec() - t_fin
	if _again:
		_again = false
		_check()


func _clear_globals() -> void:
	RenderingServer.global_shader_parameter_set(GLOBAL_RECT, Vector4(0.0, 0.0, 1.0, 0.0))
	_tex = null
	_table = null
