class_name SnowRuntime
extends Node

## Snow in a running world (F-051): a child of TerrainLoader ("Snow", TerrainLoader.snow()).
## Phase 1 keeps only the HOLD MAP: where snow can lie. It waits until the map has finished loading
## and snow lies now, asks the service (SnowHoldService) for the far and near layers, and publishes
## them to the terrain shader as four globals. With no snow on the ground it does nothing at all
## (a half-second timer that looks and goes back to sleep); the globals stay zero, which is the
## terrain as it was.
## Phase 2 adds the SNOWLINE: how deep the snow lies at each height (SnowBandRuntime, `bands`).
## Phase 4a adds the COVER map: what lies under a roof has no snow (SnowCoverMap, `cover`).
## Look only: nothing in the simulation reads any of it.

const NODE_NAME := "Snow"
const TICK_S := 0.5
## Any snow at all on the ground, or in the air, starts the work.
const SNOW_MIN := 0.001
const GLOBALS := ["snow_hold_rect", "snow_hold_near_rect"]

var hold: SnowHoldService
var bands: SnowBandRuntime
var cover: SnowCoverMap
## Depth on the ground near the camera (F-051 Phase 3).
var skin: SnowSkin
## Snow on roofs and props (Phase 4b).
var caps: SnowCaps

var _loader: Node
var _main: Node
var _timer: Timer
var _far_rev := -1
var _near_rev := -1
var _far_tex: ImageTexture = null
var _near_tex: ImageTexture = null
## Phase 1b: the look's noise texture (SnowHold.noise_image), made once on a worker. The hold map stays
## off until it is there: the terrain reads it wherever the map is on.
var _noise_tex: ImageTexture = null
var _noise_img: Image = null
var _noise_task := -1
var _base: Dictionary = {}
var _detail: Dictionary = {}
var _started := false
## The rects as published (w 1 = on); a check turns the map off and on again through `set_hold_enabled`.
var _far_rect := Vector4(0.0, 0.0, 1.0, 0.0)
var _near_rect := Vector4(0.0, 0.0, 1.0, 0.0)
var _enabled := true
## A check or the world can ask for the work with no snow on the ground (the cache refresh, a preview).
var force_on := false
## Counts of what was published, for checks.
var published := {"far": 0, "near": 0}


func setup(loader: Node, main: Node) -> void:
	_loader = loader
	_main = main


func _ready() -> void:
	hold = SnowHoldService.new()
	hold.name = "Hold"
	add_child(hold)
	hold.hold_ready.connect(_on_hold_ready)
	bands = SnowBandRuntime.new()
	bands.name = "Bands"
	bands.setup(_loader, _main)
	add_child(bands)
	cover = SnowCoverMap.new()
	cover.name = "Cover"
	cover.setup(_loader, _main, self)
	add_child(cover)
	skin = SnowSkin.new()
	skin.name = "Skin"
	skin.setup(_loader, _main, self)
	add_child(skin)
	caps = SnowCaps.new()
	caps.name = "Caps"
	caps.setup(_loader, _main, self)
	add_child(caps)
	# "Snow depth drawn" (Settings -> Terrain), as saved.
	if _loader != null and _loader.has_method("snow_depth_scale"):
		set_depth_scale(float(_loader.call("snow_depth_scale")))
	_timer = Timer.new()
	_timer.wait_time = TICK_S
	_timer.one_shot = false
	add_child(_timer)
	_timer.timeout.connect(_tick)
	_timer.start()


func _exit_tree() -> void:
	# The service joins its workers in its own _exit_tree; the globals go back to nothing.
	if _noise_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_noise_task)
		_noise_task = -1
	_clear_globals()


func _ensure_noise() -> void:
	if _noise_tex != null or _noise_task >= 0:
		return
	_noise_task = WorkerThreadPool.add_task(_make_noise)


func _make_noise() -> void:
	_noise_img = SnowHold.noise_image()
	_noise_done.call_deferred()


func _noise_done() -> void:
	if _noise_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_noise_task)
	_noise_task = -1
	if _noise_img == null:
		return
	_noise_tex = ImageTexture.create_from_image(_noise_img)
	_noise_img = null
	RenderingServer.global_shader_parameter_set("snow_noise_tex", _noise_tex)
	_push_rects()


## True once the look's noise texture is published (a check waits on it).
func noise_ready() -> bool:
	return _noise_tex != null


## The height grids the loader has, before it resamples them. `base` is the whole map at its own spacing
## ({grid, cols, rows, half_m}), `detail` the raw detail DEM ({grid, res, half_m}).
func set_grids(base: Dictionary, detail: Dictionary) -> void:
	if not base.is_empty():
		_base = base
	if not detail.is_empty():
		_detail = detail
	if hold != null and _started:
		# Better data arrived after the work began: start again on it.
		_started = false


func snow_lies() -> bool:
	if force_on:
		return true
	if _main == null or not is_instance_valid(_main):
		return false
	# Snow on the hills above a bare site counts too.
	if bands != null and bands.on():
		return true
	return float(_main.call("get_snow_amount")) > SNOW_MIN or float(_main.call("get_snow_depth_m")) > SNOW_MIN


func _tier() -> int:
	if _main != null and is_instance_valid(_main) and _main.get("graphics_quality") != null:
		return int(_main.get("graphics_quality"))
	return 2


func _tick() -> void:
	if _loader == null or not is_instance_valid(_loader) or hold == null:
		return
	if not bool(_loader.get("load_completed")):
		return
	if _started or not snow_lies():
		return
	# Read afresh each start: the loader may hold a newer grid than last time.
	var now := _base_from_loader()
	if not now.is_empty():
		_base = now
	if _base.is_empty():
		return
	_started = true
	_ensure_noise()
	var lat := float(_loader.get("_lat"))
	var lon := float(_loader.get("_lon"))
	var base := {"grid": _base["grid"], "cols": int(_base["cols"]), "rows": int(_base["rows"]),
			"half_m": float(_base["half_m"]), "lat": lat, "lon": lon}
	var det := {}
	if not _detail.is_empty():
		det = {"grid": _detail["grid"], "res": int(_detail["res"]), "half_m": float(_detail["half_m"])}
	hold.set_grids(base, det)
	hold.ensure(lat, lon, float(_base["half_m"]), float(_detail.get("half_m", 0.0)), _tier())


## The whole map's height grid the loader holds, at the spacing it was fetched at; {} when it is not a real one
## (the flat stand-in an offline load uses is 2 x 2).
func _base_from_loader() -> Dictionary:
	var g: PackedFloat32Array = _loader.get("_elev_grid")
	var cols := int(_loader.get("_elev_cols"))
	var rows := int(_loader.get("_elev_rows"))
	if cols < 8 or rows != cols or g.size() != cols * rows:
		return {}
	return {"grid": g, "cols": cols, "rows": rows, "half_m": float(_loader.get("_half_extent"))}


## The snow of this very date at every height, worked out now if it is not ready: a video frame cannot wait.
func ensure_now() -> void:
	if bands != null:
		bands.ensure_now()


## The camera the cover map's window follows (a video's own); null = the one on screen.
func set_camera(cam: Camera3D) -> void:
	if cover != null:
		cover.set_camera(cam)
	if skin != null:
		skin.set_camera(cam)
	if caps != null:
		caps.set_camera(cam)


## "Snow depth drawn": how much of the snow's depth the skin and the caps stand up, 0..1.
func set_depth_scale(v: float) -> void:
	if skin != null:
		skin.set_depth_scale(v)
	if caps != null:
		caps.set_depth_scale(v)


## The snowline off (the site's own snow at every height) and on again; for checks.
func set_bands_enabled(on: bool) -> void:
	if bands != null:
		bands.set_enabled(on)


func bands_enabled() -> bool:
	return bands != null and bands.enabled()


## The service's own maps are thrown away (Refresh all layers): ask again the next time snow lies.
func invalidate() -> void:
	if hold != null:
		hold.invalidate()
	if bands != null:
		bands.invalidate()
	_started = false
	_far_rev = -1
	_near_rev = -1
	_clear_globals()


func _on_hold_ready(which: String) -> void:
	if which == "far":
		_publish_far()
	elif which == "near":
		_publish_near()


func _publish_far() -> void:
	var img := hold.far_image()
	if int(img["rev"]) == _far_rev:
		return
	_far_rev = int(img["rev"])
	if not hold.has_far():
		_far_tex = null
		_far_rect = Vector4(0.0, 0.0, 1.0, 0.0)
		_push_rects()
		return
	_far_tex = _texture(img)
	RenderingServer.global_shader_parameter_set("snow_hold_tex", _far_tex)
	var half := float(_base["half_m"])
	_far_rect = Vector4(-half, -half, 1.0 / (2.0 * half), 1.0)
	_push_rects()
	published["far"] = int(published["far"]) + 1


func _publish_near() -> void:
	var img := hold.near_image()
	if int(img["rev"]) == _near_rev:
		return
	_near_rev = int(img["rev"])
	if not hold.has_near():
		_near_tex = null
		_near_rect = Vector4(0.0, 0.0, 1.0, 0.0)
		_push_rects()
		return
	_near_tex = _texture(img)
	RenderingServer.global_shader_parameter_set("snow_hold_near_tex", _near_tex)
	var half := float(_detail.get("half_m", 0.0))
	_near_rect = Vector4(-half, -half, 1.0 / (2.0 * half), 1.0)
	_push_rects()
	published["near"] = int(published["near"]) + 1


## The upload is the only main-thread cost: the image and its mipmaps were made on a worker.
func _texture(img: Dictionary) -> ImageTexture:
	return ImageTexture.create_from_image(img["image"] as Image)


## Both layers off (the terrain keeps the mesh slope alone) and on again; for checks that compare the two.
func set_hold_enabled(on: bool) -> void:
	_enabled = on
	_push_rects()


func hold_enabled() -> bool:
	return _enabled


func _push_rects() -> void:
	var f := _far_rect
	var n := _near_rect
	if not _enabled or _noise_tex == null:
		f.w = 0.0
		n.w = 0.0
	RenderingServer.global_shader_parameter_set("snow_hold_rect", f)
	RenderingServer.global_shader_parameter_set("snow_hold_near_rect", n)


func _set_rect(name: String, x: float, z: float, inv: float, on: float) -> void:
	RenderingServer.global_shader_parameter_set(name, Vector4(x, z, inv, on))


func _clear_globals() -> void:
	_far_rect = Vector4(0.0, 0.0, 1.0, 0.0)
	_near_rect = Vector4(0.0, 0.0, 1.0, 0.0)
	for g: String in GLOBALS:
		_set_rect(g, 0.0, 0.0, 1.0, 0.0)
	_far_tex = null
	_near_tex = null
