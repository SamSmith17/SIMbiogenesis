class_name GlobePolarFill
extends Node

## The caps past Web Mercator's ±85.05°. A polar-stereographic image per pole:
## the day's satellite picture from NASA GIBS (GlobeSatChain, as the rest of
## the satellite of the day) while that is shown, and a generated ice picture
## otherwise and in the polar night, so the Arctic is never a flat grey disc.
##
## UV: the pole is the centre of the texture, longitude 0 is up, and the
## circle of radius 0.5 is the Mercator edge. North and south share the
## orientation (lon 0 up); the latitude sign is the caller's.

signal cap_ready(north: bool, tex: Texture2D, live: bool)

const SIZE := 512
## The strip asked for: STRIP_LAT..90 degrees, all longitudes.
const STRIP_LAT := 85.0
const STRIP_W := 2048
const STRIP_H := 128
const CREDIT := "Poles: NASA GIBS"
const _URL := "https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi?SERVICE=WMS&REQUEST=GetMap&VERSION=1.3.0&LAYERS=%s&STYLES=&FORMAT=image/jpeg&CRS=EPSG:4326&TIME=%s&BBOX=%d,-180,%d,180&WIDTH=%d&HEIGHT=%d"

var _http: Array[HTTPRequest] = []  # one a pole, north first
var _job := {}          # north (bool) -> {date, step, strip}
var _tasks: Array = []
var _want := ""


static func uv_of(lat_deg: float, lon_deg: float) -> Vector2:
	var span := 90.0 - GlobeMath.MERCATOR_MAX_LAT
	var t := clampf((90.0 - absf(lat_deg)) / span, 0.0, 1.0)
	var rad := t * 0.5
	var lon := deg_to_rad(lon_deg)
	return Vector2(0.5 + rad * sin(lon), 0.5 - rad * cos(lon))


## [lat, lon] of a texture pixel. `u`/`v` are 0..1, v down.
static func latlon_of(north: bool, u: float, v: float) -> PackedFloat64Array:
	var dx := u - 0.5
	var dy := 0.5 - v
	var rad := clampf(sqrt(dx * dx + dy * dy) / 0.5, 0.0, 1.0)
	var span := 90.0 - GlobeMath.MERCATOR_MAX_LAT
	var lat := 90.0 - rad * span
	if not north:
		lat = -lat
	var lon := rad_to_deg(atan2(dx, dy)) if rad > 1e-6 else 0.0
	return PackedFloat64Array([lat, lon])


## Ice (north: sea ice with a few leads; south: the ice sheet) so a failed
## fetch still reads as a pole rather than the grey placeholder.
static func fallback_image(north: bool) -> Image:
	var n := 256
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	for y in n:
		for x in n:
			var ll := latlon_of(north, (float(x) + 0.5) / float(n), (float(y) + 0.5) / float(n))
			var lat := ll[0]
			var lon := ll[1]
			var lead := 0.5 + 0.5 * sin(lon * 0.11 + lat * 0.4) * sin(lon * 0.37 - lat * 0.2)
			lead = smoothstep(0.72, 0.86, lead)
			var grain := 0.04 * sin(lon * 0.7 + lat) * sin(lon * 1.3 - lat * 0.5)
			var c := Color(0.78 + grain, 0.82 + grain, 0.78)
			if north:
				c = Color(0.72, 0.80, 0.84).lerp(Color(0.10, 0.22, 0.34), lead * 0.75)
			img.set_pixel(x, y, c)
	return img


static func fallback_texture(north: bool) -> ImageTexture:
	return ImageTexture.create_from_image(fallback_image(north))


func _ready() -> void:
	for i in 2:
		var h := HTTPRequest.new()
		h.timeout = 30.0
		h.use_threads = true
		add_child(h)
		h.request_completed.connect(_on_done.bind(i == 0))
		_http.append(h)


func _exit_tree() -> void:
	for t: Dictionary in _tasks:
		WorkerThreadPool.wait_for_task_completion(int(t.task))
	_tasks.clear()


## Ask for both caps on `date` (YYYY-MM-DD). A cached composite is used as-is.
## No network while GlobeTileFetcher.offline_for_test is set.
func request_date(date: String) -> void:
	if date == _want or date.is_empty():
		return
	_want = date
	_job.clear()
	for h in _http:
		h.cancel_request()
	if GlobeTileFetcher.offline_for_test:
		return
	for north: bool in [true, false]:
		var cached := _cache_path(date, north)
		if FileAccess.file_exists(cached):
			var img := Image.new()
			if img.load(cached) == OK:
				cap_ready.emit(north, ImageTexture.create_from_image(img), true)
				continue
		_job[north] = {"date": date, "step": 0, "strip": null}
		_ask(north)


## Forget the date: the next request_date asks again.
func clear() -> void:
	_want = ""
	_job.clear()
	for h in _http:
		h.cancel_request()


func _cache_path(date: String, north: bool) -> String:
	return "user://globe_cache/polar/v2_%s_%s.png" % [date, "n" if north else "s"]


## The address of one pole's strip: the band past the Mercator edge, all the
## way round.
static func strip_url(layer: String, date: String, north: bool) -> String:
	return _URL % [layer, date, STRIP_LAT if north else -90, 90 if north else -STRIP_LAT, STRIP_W, STRIP_H]


func _ask(north: bool) -> void:
	if not _job.has(north):
		return
	var job: Dictionary = _job[north]
	var ch := GlobeSatChain.chain(str(job.date))
	if int(job.step) >= ch.size():
		_job.erase(north)
		return
	var s: Dictionary = ch[int(job.step)]
	if _http[0 if north else 1].request(strip_url(str(s.layer), str(s.date), north)) != OK:
		_job.erase(north)


func _on_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, north: bool) -> void:
	if not _job.has(north):
		return
	var job: Dictionary = _job[north]
	var out := {}
	var last := int(job.step) + 1 >= GlobeSatChain.chain(str(job.date)).size()
	var ok := result == HTTPRequest.RESULT_SUCCESS and code == 200
	_tasks.append({"north": north, "date": str(job.date), "out": out,
		"task": WorkerThreadPool.add_task(_work.bind(body if ok else PackedByteArray(), job.strip, north,
			str(job.date), last, out), false, "globe polar cap")})


func _process(_dt: float) -> void:
	for i in range(_tasks.size() - 1, -1, -1):
		var t: Dictionary = _tasks[i]
		if not WorkerThreadPool.is_task_completed(int(t.task)):
			continue
		WorkerThreadPool.wait_for_task_completion(int(t.task))
		_tasks.remove_at(i)
		var north: bool = t.north
		if str(t.date) != _want or not _job.has(north):
			continue
		var out: Dictionary = t.out
		if out.has("cap"):
			_job.erase(north)
			var img: Image = out.cap
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://globe_cache/polar"))
			img.save_png(_cache_path(str(t.date), north))
			cap_ready.emit(north, ImageTexture.create_from_image(img), true)
			continue
		_job[north].step = int(_job[north].step) + 1
		_job[north].strip = out.strip
		_ask(north)


## Worker: put a strip into what there is and, when it is whole (or the last
## one), draw the cap.
static func _work(body: PackedByteArray, have: Image, north: bool, date: String, last: bool, out: Dictionary) -> void:
	var strip := have
	var lit := PackedByteArray()
	lit.resize(STRIP_H / GlobeSatChain.BLOCK)
	lit.fill(1 if GlobeSatChain.noon_sun_deg(STRIP_LAT if north else -STRIP_LAT, date) > GlobeSatChain.MIN_NOON_SUN else 0)
	var img := Image.new()
	# (An error page comes back as 200 too: only a JPEG is read as one.)
	if body.size() > 2 and body[0] == 0xFF and body[1] == 0xD8 and img.load_jpg_from_buffer(body) == OK \
			and img.get_width() == STRIP_W and img.get_height() == STRIP_H:
		img.convert(Image.FORMAT_RGB8)
		strip = img if have == null else GlobeSatChain.fill(have, img,
			GlobeSatChain.gaps(have, lit).mask, GlobeSatChain.gaps(img, lit).mask)
	out["strip"] = strip
	if strip != null and (last or float(GlobeSatChain.gaps(strip, lit).share) < GlobeSatChain.WORTH_IT):
		out["cap"] = cap_from_strip(north, strip)


## The strip turned into the cap's round picture. Where it is black (the
## polar night) the drawn ice shows instead.
static func cap_from_strip(north: bool, strip: Image) -> Image:
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	var ice := fallback_image(north)
	var w := strip.get_width()
	var h := strip.get_height()
	var k := float(ice.get_width()) / float(SIZE)
	for y in SIZE:
		for x in SIZE:
			var ll := latlon_of(north, (float(x) + 0.5) / float(SIZE), (float(y) + 0.5) / float(SIZE))
			var v := (90.0 - ll[0]) / (90.0 - STRIP_LAT) if north else (-STRIP_LAT - ll[0]) / (90.0 - STRIP_LAT)
			var c := strip.get_pixel(posmod(int(floor((ll[1] + 180.0) / 360.0 * w)), w), clampi(int(v * h), 0, h - 1))
			var dark := 1.0 - smoothstep(0.05, 0.16, maxf(c.r, maxf(c.g, c.b)))
			if dark > 0.0:
				c = c.lerp(ice.get_pixel(int(x * k), int(y * k)), dark)
			img.set_pixel(x, y, c)
	return img
