class_name SolarAccessStudy
extends Node

## Runs one sun and shade study (Main child "SolarAccessStudy").
##
## It looks at the real world from the sun. One camera straight down finds the
## top surface of the area. Then, for every sun position of the period and
## every patch of sky (SolarAccessPlan), a camera stands in that direction and
## draws what is there: hills, houses with their chimneys, trees with the
## leaves of that month, everything placed. SolarAccessGpu compares that
## picture with the surface and adds the light to the points it reached.
##
## The clock does not move and nothing in the world is changed for good: the
## study's render layers, the sun's own shadow map and the leaves all go back
## the moment it ends, is cancelled or leaves the tree.

signal progressed(fraction: float, words: String)
signal finished(result: SolarAccessResult)
signal failed(words: String)

enum { IDLE, WEATHER, GROUND, SURFACE, SURFACE_READ, LIGHT, READ, ANALYSE, DONE }

## The longest way a ray is followed through the drawn world.
const REACH_MAX_M := 8000.0
const FAR_HILLS_M := 60000.0
const GROUND_N := 160
const POOL := 4
const PX_MIN := 1024
const PX_MAX := 4096
const CPU_BUDGET_US := 14000
const LIVE_EVERY_MS := 350
## Pictures a frame go up while frames stay under this, and down past it.
const FRAME_TARGET_MS := 55.0

var opts: Dictionary = {}
var result: SolarAccessResult
var state := IDLE
var centre := Vector3.ZERO
var n := 0
var cell := 1.0
var pictures := 0
var took_s := 0.0
var casters := SolarAccessCasters.new()

var _main: Node
var _gpu: SolarAccessGpu
var _builder: SolarAccessPlan.Builder
var _plan: Dictionary = {}
var _overlay: SolarAccessOverlay
var _cams: Array[Camera3D] = []
var _caps: Array[SolarAccessGpu.Capture] = []
var _down: SubViewport
var _px := PX_MIN
var _pool := POOL
var _next := 0
var _per_frame := 1
var _group := -1
var _heights := PackedFloat32Array()
var _y_min := 0.0
var _y_max := 0.0
var _relief := 0.0
var _reach := 1000.0
var _ground := PackedFloat32Array()
var _blocked := PackedByteArray()
var _ground_at := 0
var _ground_fn := Callable()
var _blocked_fn := Callable()
var _sun_shadow := false
var _moon_shadow := false
var _light_total := 0.0
var _light_done := 0.0
var _live_ms := 0
var _t0 := 0
var _task := -1
var _wait := 0
var _tagged := false


## Where a study of these options would stand: the site's marker or the player.
static func centre_xz(main: Node, o: Dictionary) -> Vector2:
	if str(o.get("area", "site")) == "me":
		var p := main.get_node_or_null("Player") as Node3D
		if p != null:
			return Vector2(p.global_position.x, p.global_position.z)
	return SiteCentre.xz(main)


## "" = under way, else why not.
func start(main: Node, options: Dictionary, overlay: SolarAccessOverlay, at: Vector2 = Vector2.INF) -> String:
	if is_running():
		return "A study is already running."
	if not SolarAccessGpu.available():
		return "This needs the desktop graphics mode (Forward+)."
	cancel()
	result = null
	casters = SolarAccessCasters.new()
	pictures = 0
	took_s = 0.0
	_plan = {}
	_heights = PackedFloat32Array()
	_ground = PackedFloat32Array()
	_blocked = PackedByteArray()
	_ground_at = 0
	_blocked_fn = Callable()
	_next = 0
	_per_frame = 1
	_group = -1
	_light_done = 0.0
	_live_ms = 0
	_wait = 0
	_main = main
	_overlay = overlay
	opts = SolarAccessPlan.resolve(options)
	var c := at if at.is_finite() else centre_xz(main, opts)
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	_ground_fn = func(x: float, z: float) -> float: return TerrainSurfaceQuery.ground_height_at(main, x, z)
	if loader != null:
		_ground_fn = loader.ground_height_at
		_blocked_fn = loader.veg_point_excluded_callable()
	var y := float(_ground_fn.call(c.x, c.y))
	centre = Vector3(c.x, y if is_finite(y) else 0.0, c.y)
	var g := SolarAccessPlan.grid_for(opts["size_m"], opts["cell_m"])
	n = g["n"]
	cell = g["cell"]
	_reach = REACH_MAX_M
	if loader != null and float(loader.get("_half_extent")) > 0.0:
		_reach = clampf(float(loader.get("_half_extent")), 500.0, REACH_MAX_M)
	var lat := float(main.get("latitude"))
	var lon := float(main.get("longitude"))
	var clock: CelestialClock = main.get("clock")
	var ws := get_tree().root.get_node_or_null("WeatherService")
	var now_y := int(main.get("year"))
	var year := now_y
	var light_fn := Callable()
	if bool(opts["clouds"]) and ws != null:
		var full := int(ws.full_year_of(lat, lon))
		if opts["period"] != "day" and full > 0:
			year = full
		light_fn = func(mo: int, d: int, h: float) -> Dictionary:
			return {"ghi": ws.solar_radiation_wm2(mo, d, h, year), "dhi": ws.diffuse_radiation_wm2(mo, d, h, year),
				"cloud": ws.cloud_cover_frac(mo, d, h, year)}
	_builder = SolarAccessPlan.Builder.new(opts, year, lat, lon, int(main.get("month")), int(main.get("day")), light_fn,
		clock.auto_dst if clock != null else true, clock.manual_dst if clock != null else false)
	_gpu = SolarAccessGpu.new()
	_gpu.start(n, cell)
	_t0 = Time.get_ticks_msec()
	state = WEATHER
	set_process(true)
	# Ruins (F-045): nothing is missing from the street while it is measured.
	add_to_group("solar_access_studies")
	get_tree().call_group("ruin_runtimes", "refresh")
	return ""


func is_running() -> bool:
	return state != IDLE and state != DONE


func cancel() -> void:
	var was := is_running()
	_put_back()
	_drop_gpu()
	state = IDLE
	if was and is_inside_tree():
		get_tree().call_group("ruin_runtimes", "refresh")


func _ready() -> void:
	name = "SolarAccessStudy"
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)


func _exit_tree() -> void:
	cancel()


func _process(delta: float) -> void:
	if _tagged:
		casters.hide_from(get_tree().root.get_camera_3d())
	match state:
		WEATHER:
			if _gpu.error != "":
				_fail("The graphics card could not set this up: %s" % _gpu.error)
			elif _builder.step(CPU_BUDGET_US):
				state = GROUND
				_ground.resize(GROUND_N * GROUND_N)
				_blocked.resize(GROUND_N * GROUND_N)
			progressed.emit(0.06 * _builder.progress(), "Reading the weather")
		GROUND:
			if _measure_ground():
				_plan = _builder.finish(_far_hills())
				_begin_pictures()
			progressed.emit(0.06 + 0.04 * float(_ground_at) / float(GROUND_N * GROUND_N), "Measuring the ground")
		SURFACE:
			if (_caps[0] as SolarAccessGpu.Capture).taken > 0:
				_gpu.run_normals()
				_gpu.read("height", _on_heights)
				state = SURFACE_READ
		LIGHT:
			_light(delta)
		ANALYSE:
			if WorkerThreadPool.is_task_completed(_task):
				WorkerThreadPool.wait_for_task_completion(_task)
				_task = -1
				took_s = float(Time.get_ticks_msec() - _t0) / 1000.0
				state = DONE
				set_process(false)
				get_tree().call_group("ruin_runtimes", "refresh")
				_overlay.show_result(result, "energy")
				_drop_gpu()
				finished.emit(result)


func _fail(words: String) -> void:
	cancel()
	set_process(false)
	failed.emit(words)


# -- before the pictures ----------------------------------------------------

func _measure_ground() -> bool:
	var t := Time.get_ticks_usec()
	var s := float(opts["size_m"]) / float(GROUND_N)
	while _ground_at < _ground.size():
		for k in 64:
			if _ground_at >= _ground.size():
				break
			var x := centre.x + (float(_ground_at % GROUND_N) + 0.5 - GROUND_N * 0.5) * s
			var z := centre.z + (float(_ground_at / GROUND_N) + 0.5 - GROUND_N * 0.5) * s
			var y := float(_ground_fn.call(x, z))
			_ground[_ground_at] = y if is_finite(y) else centre.y
			if _blocked_fn.is_valid() and bool(_blocked_fn.call(Vector2(x, z))):
				_blocked[_ground_at] = 1
			_ground_at += 1
		if Time.get_ticks_usec() - t > CPU_BUDGET_US:
			return false
	# How much higher than the area the land round it stands: how far up a
	# camera must be to have the hills in front of it.
	_relief = 60.0
	for r in 12:
		for b in 36:
			var d := _reach * pow(float(r + 1) / 12.0, 1.7)
			var y := float(_ground_fn.call(centre.x + sin(TAU * b / 36.0) * d, centre.z + cos(TAU * b / 36.0) * d))
			if is_finite(y):
				_relief = maxf(_relief, y - centre.y + 60.0)
	return true


func _far_hills() -> PackedFloat32Array:
	if not bool(opts["terrain"]):
		return PackedFloat32Array()
	var sp := _main.get_node_or_null("SunPath")
	var loader := TerrainSurfaceQuery.find_terrain_loader(_main)
	if sp == null or loader == null or sp.far() == null:
		return PackedFloat32Array()
	var g: PackedFloat32Array = sp.far().grid()
	if g.is_empty():
		return PackedFloat32Array()
	var sea: float = loader.get("_built_center_elev")
	return SolarAccessPlan.horizon_profile(centre, _reach, FAR_HILLS_M,
		func(x: float, z: float) -> float: return FarTerrain.height_m(g, x, z) - sea)


func _begin_pictures() -> void:
	casters.tag(_main, opts, Rect2(centre.x - opts["size_m"] * 0.5, centre.z - opts["size_m"] * 0.5, opts["size_m"], opts["size_m"]))
	_tagged = true
	var sun := _main.get("sun") as Light3D
	var moon := _main.get("moon") as Light3D
	# Every camera in the world pays for the sun's shadow map; the study's
	# cameras have no use for it.
	if sun != null:
		_sun_shadow = sun.shadow_enabled
		sun.shadow_enabled = false
	if moon != null:
		_moon_shadow = moon.shadow_enabled
		moon.shadow_enabled = false
	_light_total = 0.0
	for s in _plan["samples"]:
		_light_total += _light_of(s)
	var lo := INF
	var hi := -INF
	for v in _ground:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	# Straight down, high enough for a tower.
	var up := hi - centre.y + 400.0
	var far := hi - lo + 900.0
	var cam := _camera(n, SolarAccessCasters.SURFACE)
	_place(cam, Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3(0.0, up, 0.0), opts["size_m"], 0.5, far)
	_caps[0].job = {"mode": SolarAccessGpu.MODE_SURFACE, "cam": Vector3(0.0, up, 0.0), "size": opts["size_m"], "near": 0.5, "far": far}
	_down = cam.get_parent() as SubViewport
	_down.render_target_update_mode = SubViewport.UPDATE_ONCE
	state = SURFACE


static func _light_of(s: Dictionary) -> float:
	return float(s["beam"]) * maxf((s["dir"] as Vector3).y, 0.05) if int(s["kind"]) == 0 else float(s["weight"]) * (s["dir"] as Vector3).y


func _on_heights(v: PackedFloat32Array) -> void:
	if state != SURFACE_READ:
		return
	if v.size() != n * n * 2:
		_fail("The area's surface could not be read back.")
		return
	_y_min = INF
	_y_max = -INF
	var st := maxi(1, n / 256)
	for r in range(0, n, st):
		for c in range(0, n, st):
			var i := (r * n + c) * 2
			if v[i + 1] > 0.5:
				_y_min = minf(_y_min, v[i])
				_y_max = maxf(_y_max, v[i])
	if _y_min > _y_max:
		_fail("There is no ground in that area.")
		return
	_heights = v
	_y_min -= 2.0
	_y_max += 6.0
	_down.queue_free()
	_cams.clear()
	_caps.clear()
	var px := clampi(nearest_po2(ceili(float(opts["size_m"]) * 1.2 / (cell * 0.5))), PX_MIN, PX_MAX)
	_px = px
	_pool = POOL if px <= 2048 else 2
	_camera(px, SolarAccessCasters.CASTER)
	_per_frame = 1
	if _overlay != null:
		_overlay.set_area(centre, opts["size_m"])
		_gpu.run_out(1.0, 1.0)
		_overlay.show_live(_gpu.out_tex, n, _live_top())
	state = LIGHT


func _live_top() -> float:
	return maxf(float(_plan["ghi_day"]), 0.05)


# -- the pictures -----------------------------------------------------------

func _camera(px: int, layers: int) -> Camera3D:
	var vp := SubViewport.new()
	vp.size = Vector2i(px, px)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	vp.positional_shadow_atlas_size = 0
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.use_taa = false
	vp.use_occlusion_culling = false
	vp.mesh_lod_threshold = 1.0
	vp.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
	vp.gui_disable_input = true
	vp.audio_listener_enable_3d = false
	add_child(vp)
	vp.world_3d = get_tree().root.world_3d
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.cull_mask = layers
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	cam.environment = env
	var cap := SolarAccessGpu.Capture.new()
	cap.gpu = _gpu
	var comp := Compositor.new()
	comp.compositor_effects = [cap]
	cam.compositor = comp
	vp.add_child(cam)
	cam.current = true
	_cams.append(cam)
	_caps.append(cap)
	return cam


## `from` = the camera's place from the centre of the area.
func _place(cam: Camera3D, b: Basis, from: Vector3, size: float, near: float, far: float) -> void:
	cam.global_transform = Transform3D(b, centre + from)
	cam.size = size
	cam.near = near
	cam.far = far


func _light(delta: float) -> void:
	var samples: Array = _plan["samples"]
	var ms := delta * 1000.0
	if ms > FRAME_TARGET_MS * 1.4:
		_per_frame = maxi(1, _per_frame - 1)
	elif ms < FRAME_TARGET_MS:
		# One new camera a frame: each brings its own picture to set up.
		_per_frame = mini(_pool, _per_frame + 1)
		if _cams.size() < _per_frame:
			_camera(_px, SolarAccessCasters.CASTER)
	var busy := 0
	for c in _caps:
		if not c.job.is_empty():
			busy += 1
	if busy > 0:
		# The frame the last pictures were asked for has not been drawn yet (a
		# hidden window draws nothing); ask again after a while.
		_wait += 1
		if _wait % 60 == 0:
			for k in _caps.size():
				if not _caps[k].job.is_empty():
					(_cams[k].get_parent() as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
		return
	_wait = 0
	if _next >= samples.size():
		_put_back()
		_gpu.run_out(float(_plan["days"]), 1.0)
		_gpu.read("out", _on_out)
		state = READ
		progressed.emit(0.96, "Adding it up")
		return
	var g := int(samples[_next]["group"])
	if g != _group:
		_group = g
		_leaves(g)
	for k in _per_frame:
		if _next >= samples.size() or int(samples[_next]["group"]) != g:
			break
		_shoot(k, samples[_next])
		_light_done += _light_of(samples[_next])
		_next += 1
		pictures += 1
	var now := Time.get_ticks_msec()
	if now - _live_ms > LIVE_EVERY_MS and _light_done > 0.0:
		_live_ms = now
		_gpu.run_out(float(_plan["days"]), _light_total / _light_done)
	progressed.emit(0.10 + 0.85 * float(_next) / float(samples.size()),
		"Looking from the sun" if int(samples[_next - 1]["kind"]) == 0 else "Looking from the sky")


func _shoot(k: int, s: Dictionary) -> void:
	var dir: Vector3 = s["dir"]
	var size_m := float(opts["size_m"])
	var b := SolarAccessPlan.light_basis(dir)
	var lift := float(opts["lift_m"])
	var f := SolarAccessPlan.light_frame(b, Vector3.ZERO, size_m * 0.5, _y_min, _y_max + lift)
	var size: float = f["size"]
	var back := size_m * 0.75 + (_y_max - _y_min) + 100.0
	# High enough to have every hill in front, no further than the drawn world.
	var flat := Vector2(dir.x, dir.z).length()
	var d := clampf(_relief / maxf(dir.y, 0.01), back, maxf(_reach / maxf(flat, 0.05), back))
	d = minf(d, maxf(REACH_MAX_M, back))
	var from: Vector3 = (f["centre"] as Vector3) + dir * d
	var far := d + back
	var near := 0.5
	_place(_cams[k], b, from, size, near, far)
	var sun := int(s["kind"]) == 0
	_caps[k].job = {"mode": SolarAccessGpu.MODE_SUN if sun else SolarAccessGpu.MODE_SKY,
		"cam": from, "size": size, "near": near, "far": far, "basis": b, "lift": lift,
		"weight": s["beam"] if sun else s["weight"], "hours": s.get("hours", 0.0),
		"receiver": SolarAccessPlan.receiver_normal(opts, float(_main.get("latitude")))}
	(_cams[k].get_parent() as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE


## The trees as they stand in the middle of group g.
func _leaves(g: int) -> void:
	if opts["leaves"] != "season" or not bool(opts["trees"]) or not _main.has_method("set_climelapse_season_override"):
		return
	var day: Dictionary = {}
	var gd: Array = _plan["groups"][g]
	day = SeasonModel.season_signals(int(gd[2]), float(_main.get("latitude")))
	_main.call("set_climelapse_season_override", day)
	var sync := get_tree().root.get_node_or_null("VegetationEnvironmentSync")
	if sync != null:
		sync.call("apply_now")


# -- after ------------------------------------------------------------------

func _on_out(v: PackedFloat32Array) -> void:
	if state != READ:
		return
	if v.size() != n * n * 4:
		_fail("The result could not be read back.")
		return
	var r := SolarAccessResult.new()
	r.n = n
	r.cell = cell
	r.centre = centre
	r.opts = opts
	r.data = v
	r.ground = _ground
	r.blocked = _blocked
	r.ground_n = GROUND_N
	r.receiver = SolarAccessPlan.receiver_normal(opts, float(_main.get("latitude")))
	r.plan = _plan.duplicate()
	r.plan.erase("samples")
	result = r
	state = ANALYSE
	_task = WorkerThreadPool.add_task(r.analyse)


func _put_back() -> void:
	if _tagged:
		_tagged = false
		casters.restore()
		var sun := _main.get("sun") as Light3D
		var moon := _main.get("moon") as Light3D
		if sun != null:
			sun.shadow_enabled = _sun_shadow
		if moon != null:
			moon.shadow_enabled = _moon_shadow
		if _group >= 0 and _main.has_method("clear_climelapse_season_override"):
			_main.call("clear_climelapse_season_override")
	for c in _cams:
		if is_instance_valid(c):
			c.get_parent().queue_free()
	for c in _caps:
		c.job = {}
	_cams.clear()
	_caps.clear()


func _drop_gpu() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if is_instance_valid(_overlay):
		_overlay.drop_live()
	if _gpu != null:
		_gpu.free_all()
		_gpu = null
