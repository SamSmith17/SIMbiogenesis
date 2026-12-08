class_name FarTerrain
extends Node

## The mountains far round the site (F-047 slice 5): the highest ground in each 4 km cell out to 320 km, from
## the Terrarium tiles the terrain also uses, fetched once per site and kept in user://terrain_cache/far/.
## A low sun's light on the clouds passes over them (SunPath), and the skyline seen from here cuts the sun
## rays (SkyRays). A child of SunPath. Nothing of it is drawn; the sim never reads it.

signal far_ready()

## The autoload's own script: its tile maths are static, and its name does not compile under --script.
const ELEV := preload("res://core/terrain/elevation_service.gd")
const DIR := "user://terrain_cache/far"
const HALF_KM := 320.0
const N := 160
const MAX_TILES := 16
## A request that fails is tried again after this long, twice as long each time, up to RETRY_MAX_S.
const RETRY_FIRST_S := 15.0
const RETRY_MAX_S := 1800.0
const EARTH_R_M := 6371000.0
## The skyline: this many bearings, and how far apart the looks along each are (a share of the distance).
const SKY_N := 256
const SKY_FROM_M := 400.0
const SKY_GROW := 1.07
## and never further than this: a range is a cell or two wide.
const SKY_STEP_M := 3000.0
## Looked at again once the camera has moved this far.
const SKY_MOVE_M := 40.0

var _loc := ""
var _grid := PackedFloat32Array()     # metres above the sea, north row first, N x N cells
var _tex: ImageTexture = null
var _http: HTTPRequest = null
var _job: Dictionary = {}
var _failed_at := 0.0
var _fails := 0
var _task := -1
var _task_out: Dictionary = {}        # written by the worker, read once it is done
var _sky := PackedFloat32Array()      # degrees over level, SKY_N bearings from north, clockwise
var _sky_tex: ImageTexture = null
var _sky_at := Vector3(NAN, NAN, NAN)
var _sky_rev := -1
var _rev := 0


func _exit_tree() -> void:
	_join()


func _join() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func grid() -> PackedFloat32Array:
	return _grid


func texture() -> Texture2D:
	return _tex


func skyline() -> PackedFloat32Array:
	return _sky


func skyline_texture() -> Texture2D:
	return _sky_tex


static func cache_path(loc: String) -> String:
	return "%s/far_v1_%s.bin" % [DIR, loc]


# --------------------------------------------------------------------------
# Pure
# --------------------------------------------------------------------------

## The highest ground of each cell of an N x N square out of a Terrarium mosaic (w x h, its top left tile x0 / y0 at zoom z).
static func pool(mosaic: PackedFloat32Array, w: int, h: int, z: int, x0: int, y0: int, bbox: Dictionary) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(N * N)
	var px := float(ELEV.TERRARIUM_TILE_PX)
	var cols := PackedInt32Array()
	var rows := PackedInt32Array()
	for i in N + 1:
		var f := float(i) / N
		cols.append(clampi(int((ELEV.terrarium_tile_xf(lerpf(float(bbox["west"]), float(bbox["east"]), f), z) - x0) * px), 0, w - 1))
		rows.append(clampi(int((ELEV.terrarium_tile_yf(lerpf(float(bbox["north"]), float(bbox["south"]), f), z) - y0) * px), 0, h - 1))
	for r in N:
		for c in N:
			var top := 0.0
			for y in range(rows[r], maxi(rows[r + 1], rows[r] + 1)):
				for x in range(cols[c], maxi(cols[c + 1], cols[c] + 1)):
					top = maxf(top, mosaic[y * w + x])      # a NAN never wins
			out[r * N + c] = minf(top, 9000.0)
	return out


## The far ground at a place (metres east, south of the site), metres above the sea; 0 outside.
static func height_m(g: PackedFloat32Array, x_m: float, z_m: float) -> float:
	if g.size() != N * N:
		return 0.0
	var fx := (x_m / (2000.0 * HALF_KM) + 0.5) * N - 0.5
	var fy := (z_m / (2000.0 * HALF_KM) + 0.5) * N - 0.5
	if fx < -0.5 or fy < -0.5 or fx > N - 0.5 or fy > N - 0.5:
		return 0.0
	var x0 := clampi(int(floor(fx)), 0, N - 1)
	var y0 := clampi(int(floor(fy)), 0, N - 1)
	var x1 := mini(x0 + 1, N - 1)
	var y1 := mini(y0 + 1, N - 1)
	var tx := clampf(fx - x0, 0.0, 1.0)
	return lerpf(lerpf(g[y0 * N + x0], g[y0 * N + x1], tx), lerpf(g[y1 * N + x0], g[y1 * N + x1], tx), clampf(fy - y0, 0.0, 1.0))


## The skyline from a camera: the highest angle of ground over level, degrees, by bearing (from north, clockwise).
##   near / near_n / near_side_m  the map's own height grid (metres above the sea, north first), its side
##   cam     world metres; centre_elev = the sea level height of the world's y = 0
static func skyline_of(cam: Vector3, centre_elev: float, near: PackedFloat32Array, near_n: int, near_side_m: float,
		far: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(SKY_N)
	var eye := cam.y + centre_elev
	var half := near_side_m * 0.5
	for k in SKY_N:
		var b := TAU * k / SKY_N
		var dx := sin(b)
		var dz := -cos(b)
		var best := -0.09
		var d := SKY_FROM_M
		while d < HALF_KM * 900.0:
			var x := cam.x + dx * d
			var z := cam.z + dz * d
			var g := 0.0
			if near_n > 1 and absf(x) < half and absf(z) < half:
				g = TerrainBuilder.sample_bilinear(near, near_n, near_n, x / near_side_m + 0.5, z / near_side_m + 0.5)
			elif far.size() == N * N:
				g = height_m(far, x, z)
			else:
				break
			best = maxf(best, (g - eye) / d - d / (2.0 * EARTH_R_M))
			d += minf(d * (SKY_GROW - 1.0), SKY_STEP_M)
		out[k] = rad_to_deg(atan(best))
	return out


# --------------------------------------------------------------------------
# Fetch and cache
# --------------------------------------------------------------------------

## Makes sure the ground round this site is here or on its way.
func ensure(lat: float, lon: float) -> void:
	if not is_finite(lat) or not is_finite(lon) or absf(lat) > 80.0:
		return
	var loc := "%.3f_%.3f" % [lat, lon]
	if loc != _loc:
		_join()
		_loc = loc
		_job = {}
		if _http != null:
			_http.cancel_request()
		_failed_at = 0.0
		_fails = 0
		_set_grid(PackedFloat32Array())
		if FileAccess.file_exists(cache_path(loc)):
			var b := FileAccess.get_file_as_bytes(cache_path(loc)).to_float32_array()
			if b.size() == N * N:
				_set_grid(b)
	if not _grid.is_empty() or not _job.is_empty() or SimkitMode.blocks("terrain") or not is_inside_tree():
		return
	if Time.get_unix_time_from_system() - _failed_at < retry_s(_fails):
		return
	var bbox := GeoMath.bbox_for(lat, lon, HALF_KM * 1000.0)
	var n := N * 3
	var plan := ELEV.terrarium_plan(bbox, n)
	while (plan["tiles"] as Array).size() > MAX_TILES and n > 16:
		n /= 2
		plan = ELEV.terrarium_plan(bbox, n)
	_job = {"loc": loc, "bbox": bbox, "plan": plan, "i": 0, "bodies": []}
	if _http == null:
		_http = HTTPRequest.new()
		_http.timeout = 30.0
		add_child(_http)
		_http.request_completed.connect(_on_tile)
	_next_tile()


func _next_tile() -> void:
	var plan: Dictionary = _job["plan"]
	var t: Vector2i = (plan["tiles"] as Array)[int(_job["i"])]
	if _http.request(ELEV.TERRARIUM_URL % [int(plan["z"]), t.x, t.y]) != OK:
		_give_up()


## How long after the n-th failure in a row to ask again.
static func retry_s(fails: int) -> float:
	return 0.0 if fails <= 0 else minf(RETRY_FIRST_S * pow(2.0, fails - 1), RETRY_MAX_S)


func _give_up() -> void:
	_job = {}
	_fails += 1
	_failed_at = Time.get_unix_time_from_system()


func _on_tile(result: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
	if _job.is_empty():
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_give_up()
		return
	(_job["bodies"] as Array).append(body)
	_job["i"] = int(_job["i"]) + 1
	if int(_job["i"]) < ((_job["plan"] as Dictionary)["tiles"] as Array).size():
		_next_tile()


static func _build(job: Dictionary, out: Dictionary) -> void:
	var plan: Dictionary = job["plan"]
	var px := ELEV.TERRARIUM_TILE_PX
	var w := int(plan["ntx"]) * px
	var h := int(plan["nty"]) * px
	var mosaic := PackedFloat32Array()
	mosaic.resize(w * h)
	for i in (job["bodies"] as Array).size():
		var t: Vector2i = (plan["tiles"] as Array)[i]
		var tile := ELEV.decode_terrarium_png(job["bodies"][i])
		if tile.size() != px * px:
			return
		var ox := (t.x - int(plan["x0"])) * px
		var oy := (t.y - int(plan["y0"])) * px
		for r in px:
			for c in px:
				mosaic[(oy + r) * w + ox + c] = tile[r * px + c]
	out["grid"] = pool(mosaic, w, h, int(plan["z"]), int(plan["x0"]), int(plan["y0"]), job["bbox"])


func _set_grid(g: PackedFloat32Array) -> void:
	_grid = g
	_rev += 1
	_tex = null
	if g.size() != N * N:
		return
	var km := g.duplicate()
	for i in km.size():
		km[i] *= 0.001
	_tex = ImageTexture.create_from_image(Image.create_from_data(N, N, false, Image.FORMAT_RF, km.to_byte_array()))


# --------------------------------------------------------------------------
# The worker: the grid once its tiles are here, else the skyline when the camera has moved
# --------------------------------------------------------------------------

func poll(cam: Vector3, centre_elev: float, near: PackedFloat32Array, near_n: int, near_side_m: float) -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		_join()
		if _task_out.has("grid"):
			if str(_job.get("loc", "")) == _loc:
				_set_grid(_task_out["grid"])
				DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
				var f := FileAccess.open(cache_path(_loc), FileAccess.WRITE)
				if f != null:
					f.store_buffer(_grid.to_byte_array())
					f.close()
			_job = {}
			far_ready.emit()
		elif _task_out.has("sky"):
			_sky = _task_out["sky"]
			_sky_tex = ImageTexture.create_from_image(Image.create_from_data(SKY_N, 1, false, Image.FORMAT_RF, _sky.to_byte_array()))
		elif not _job.is_empty() and int(_job["i"]) >= ((_job["plan"] as Dictionary)["tiles"] as Array).size():
			_give_up()
		_task_out = {}
	if not _job.is_empty() and int(_job["i"]) >= ((_job["plan"] as Dictionary)["tiles"] as Array).size():
		_task_out = {}
		_task = WorkerThreadPool.add_task(_build.bind(_job, _task_out), false, "far terrain")
		return
	var moved := not _sky_at.is_finite() or _sky_at.distance_to(cam) > SKY_MOVE_M
	if (moved or _sky_rev != _rev + near.size()) and cam.is_finite() and (near_n > 1 or not _grid.is_empty()):
		_sky_at = cam
		_sky_rev = _rev + near.size()
		_task_out = {}
		var out := _task_out
		var far := _grid
		_task = WorkerThreadPool.add_task(func() -> void:
			out["sky"] = skyline_of(cam, centre_elev, near, near_n, near_side_m, far), false, "skyline")
