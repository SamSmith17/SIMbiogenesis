class_name StreetLookDriver
extends RefCounted

## Feeds the street shader what follows the clock and the place (F-058 phase 3b):
## how wet the road is, the snow on the site, the centre line's colour, how dusty
## the edges are, and the aerial photo's own colour of the roads. CityStreets
## calls `push` twice a second; a value is sent to the material only when it
## moved. Look only. No autoload is named here (selftests load this file).

const TICK_S := 0.5

## Checks only: values held whatever the weather says ({} = none). Keys: wet,
## pool, snow, depth, dust, plain.
var override := {}

var _sent := {}
var _rain := {}          # whole hour -> mm/h
var _rain_rev := -1
var _ws: Node = null
var _clock: Object = null
var _lat := 0.0
var _lon := 0.0
var _covered := false
var _dust := -1.0
var _dust_rev := -2
var _tint := {}
var _tint_task := -1
var _tint_job := {}
var _tint_tried := ""
var _tint_path := ""
var _pushes := 0
var _ground_tex: ImageTexture = null
var _ground_half := 0.0
var _cover_rev := -1
var _hard_covers := false

## The saved colour file's own version (a new one is read from the photo again).
const TINT_VERSION := 2
## GroundCoverLayer kinds that are hard paving: they win over a street.
const HARD_COVERS := ["asphalt", "concrete", "pavers"]


## A new set of streets: read the photo's colour again.
func reset(tint_path: String) -> void:
	_tint_path = tint_path
	_tint = {}
	_tint_tried = ""
	_ground_tex = null
	_sent.erase("street_tint_paved")
	_sent.erase("street_tint_dirt")
	_sent.erase("street_ground_rect")


func finish() -> void:
	if _tint_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_tint_task)
		_tint_task = -1


func state() -> Dictionary:
	var w: Vector2 = _sent.get("street_wet", Vector2.ZERO)
	return {"wet": w.x, "pool": w.y, "snow": float(_sent.get("snow_amount", 0.0)),
		"depth": float(_sent.get("snow_depth_m", 0.0)), "dust": float(_sent.get("street_dust", 0.0)),
		"centre": _sent.get("street_centre_color", Color.BLACK), "plain": float(_sent.get("street_plain", 0.0)),
		"tint_paved": _sent.get("street_tint_paved", Color(0, 0, 0, 0)),
		"tint_dirt": _sent.get("street_tint_dirt", Color(0, 0, 0, 0)), "pushes": _pushes,
		"ground": _ground_tex != null, "hard_covers": _hard_covers}


func push(mat: ShaderMaterial, loader: Node, quads: Array) -> void:
	if mat == null or loader == null or not is_instance_valid(loader):
		return
	var main := loader.get("_main") as Node
	if main == null or not is_instance_valid(main):
		return
	_lat = float(loader.get("_lat"))
	_lon = float(loader.get("_lon"))
	if _ws == null or not is_instance_valid(_ws):
		_ws = loader.get_node_or_null("/root/WeatherService")
	_clock = main.get("clock") as Object
	var now_h := float(main.call("get_absolute_hours")) if main.has_method("get_absolute_hours") else NAN
	# Wet: the rain of the last hours, by the clock.
	var wet := Vector2.ZERO
	if _ws != null and _clock != null and is_finite(now_h):
		var rev := int(_ws.get("data_rev")) if _ws.get("data_rev") != null else 0
		if rev != _rain_rev or _rain.size() > 96:
			_rain.clear()
			_rain_rev = rev
			_covered = not _ws.has_method("covers") or bool(_ws.call("covers", _lat, _lon))
		if _covered:
			wet = StreetLook.wetness(_rain_at, now_h)
		if rev != _dust_rev:
			_dust_rev = rev
			_dust = StreetLook.dust_for(_annual_mm())
	if override.has("wet") or override.has("pool"):
		wet = Vector2(float(override.get("wet", wet.x)), float(override.get("pool", wet.y)))
	_put(mat, "street_wet", wet.snapped(Vector2(0.01, 0.01)))
	# Snow: the site's own, as every other surface gets it.
	var sa := float(main.call("get_snow_amount")) if main.has_method("get_snow_amount") else 0.0
	var sd := float(main.call("get_snow_depth_m")) if main.has_method("get_snow_depth_m") else 0.0
	_put(mat, "snow_amount", snappedf(float(override.get("snow", sa)), 0.005))
	_put(mat, "snow_depth_m", snappedf(float(override.get("depth", sd)), 0.005))
	_put(mat, "street_centre_color", StreetLook.centre_color(_lat, _lon))
	_put(mat, "street_dust", snappedf(float(override.get("dust", _dust if _dust >= 0.0 else 0.3)), 0.01))
	_put(mat, "street_plain", 1.0 if bool(override.get("plain", false)) else 0.0)
	_tint_step(loader, quads)
	_put(mat, "street_tint_paved", _tint.get("paved", Color(0, 0, 0, 0)))
	_put(mat, "street_tint_dirt", _tint.get("dirt", Color(0, 0, 0, 0)))
	# The ground's own colour beside the dirt roads: a small picture, made once.
	if _ground_tex == null and _tint.get("ground") is Image:
		_ground_tex = ImageTexture.create_from_image(_tint["ground"])
		_ground_half = float(_tint.get("half", 0.0))
		_tint.erase("ground")
		mat.set_shader_parameter("street_ground_tex", _ground_tex)
		_pushes += 1
	var known := _ground_tex != null and _ground_half > 1.0
	_put(mat, "street_ground_rect", Vector4(-_ground_half, -_ground_half, 2.0 * _ground_half, 1.0) if known else Vector4.ZERO)
	# Hard covers the player painted: the shader looks for them only while there are any.
	var layer: Variant = loader.call("ground_covers") if loader.has_method("ground_covers") else null
	if layer is GroundCoverLayer:
		var gl := layer as GroundCoverLayer
		if gl.rev != _cover_rev:
			_cover_rev = gl.rev
			_hard_covers = false
			for a: Variant in gl.areas:
				if a is Dictionary and str((a as Dictionary).get("kind", "")) in HARD_COVERS:
					_hard_covers = true
					break
	_put(mat, "street_hard_covers", 1.0 if _hard_covers else 0.0)


func _put(mat: ShaderMaterial, key: String, v: Variant) -> void:
	if _sent.has(key) and typeof(_sent[key]) == typeof(v) and _sent[key] == v:
		return
	_sent[key] = v
	mat.set_shader_parameter(key, v)
	_pushes += 1


## Rain in mm/h for the hour `h` falls in (kept per whole hour).
func _rain_at(h: float) -> float:
	var key := int(floorf(h))
	if _rain.has(key):
		return float(_rain[key])
	var mm := 0.0
	if _ws != null and _clock != null and _ws.has_method("rain_rate_mmh"):
		var d: Dictionary = _clock.call("abs_hours_to_date", float(key) + 0.5)
		mm = float(_ws.call("rain_rate_mmh", int(d["month"]), int(d["day"]), float(d["day_time"]), int(d["year"])))
		if not is_finite(mm):
			mm = 0.0
	_rain[key] = mm
	return mm


func _annual_mm() -> float:
	if _ws == null or not _ws.has_method("monthly_precip_mm"):
		return NAN
	var m: Array = _ws.call("monthly_precip_mm")
	if m.size() < 12:
		return NAN
	var sum := 0.0
	for v: Variant in m:
		sum += float(v)
	return sum


# --- the photo's colour of the roads: read once, on a worker ----------------------------------------------------------

func _tint_step(loader: Node, quads: Array) -> void:
	if _tint_task >= 0:
		if WorkerThreadPool.is_task_completed(_tint_task):
			WorkerThreadPool.wait_for_task_completion(_tint_task)
			_tint_task = -1
			_tint = _tint_job.get("out", {})
			_tint_job = {}
		return
	if not _tint.is_empty() or quads.is_empty() or not loader.has_method("city_street_photo"):
		return
	var ph: Dictionary = loader.call("city_street_photo")
	var path := str(ph.get("path", ""))
	if path.is_empty() or path == _tint_tried:
		return
	_tint_tried = path
	_tint_job = {"photo": path, "half": float(ph.get("half", 0.0)), "quads": quads, "save": _tint_path,
		"sig": "v%d|%s|%d|%d" % [TINT_VERSION, path, FileAccess.get_modified_time(path), quads.size()], "out": {}}
	_tint_task = WorkerThreadPool.add_task(_read_tint.bind(_tint_job), false, "city street tint")


static func _read_tint(job: Dictionary) -> void:
	var save := str(job["save"])
	if not save.is_empty() and FileAccess.file_exists(save):
		var f := FileAccess.open(save, FileAccess.READ)
		if f != null:
			var d: Variant = f.get_var()
			f.close()
			if d is Dictionary and str((d as Dictionary).get("sig", "")) == str(job["sig"]):
				var res := {"paved": (d as Dictionary).get("paved", Color(0, 0, 0, 0)),
					"dirt": (d as Dictionary).get("dirt", Color(0, 0, 0, 0)), "half": float(job["half"])}
				var png: Variant = (d as Dictionary).get("ground")
				if png is PackedByteArray and not (png as PackedByteArray).is_empty():
					var gi := Image.new()
					if gi.load_png_from_buffer(png) == OK:
						res["ground"] = gi
				job["out"] = res
				return
	var img := Image.load_from_file(str(job["photo"]))
	if img == null or img.is_empty():
		job["out"] = {"paved": Color(0, 0, 0, 0), "dirt": Color(0, 0, 0, 0)}
		return
	if img.is_compressed():
		img.decompress()
	var out := StreetLook.photo_tint(StreetLook.tint_samples(job["quads"]), img, Vector2.ZERO, float(job["half"]))
	out["half"] = float(job["half"])
	var ground := StreetLook.ground_picture(img)
	if ground != null:
		out["ground"] = ground
	job["out"] = out
	if not save.is_empty():
		var w := FileAccess.open(save, FileAccess.WRITE)
		if w != null:
			w.store_var({"sig": job["sig"], "paved": out["paved"], "dirt": out["dirt"],
				"ground": ground.save_png_to_buffer() if ground != null else PackedByteArray()})
			w.close()
