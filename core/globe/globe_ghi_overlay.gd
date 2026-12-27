class_name GlobeGhiOverlay
extends RefCounted

## The solar-energy-zone layer for the globe: the 2D picker's own numbers
## (GhiService, NASA POWER 2001-2020 mean all-sky GHI, 1°, bilinear) as an
## equirect texture, R = GHI / MAX_GHI, G = land. The sunlight is worked out on
## a 360 x 180 grid and smoothed up to OUT_W x OUT_H; the land is the globe's
## own ocean mask at that size, so the colour ends at the coast. (The country
## outlines used before lost a whole ring of latitude across Siberia.)
## Built once on a worker thread and cached as a PNG.

const MAX_GHI := 8.0
const W := 360
const H := 180
const OUT_W := 1440
const OUT_H := 720
const CACHE := "user://globe_cache/ghi_overlay_v7.png"
## Natural Earth 110m's Antarctica stops reading as land past about 85° S
## (the even-odd test fails near the pole), which left a bare ring round the
## pole. Everything south of this is Antarctica, so it is land.
const ANTARCTIC_LAND_LAT := -84.0
const GHI := preload("res://scenes/ui/location_picker/ghi_service.gd")


## Band edges and colours, straight from GHI.ZONES.
static func steps() -> Array:
	var out: Array = []
	for z in GHI.ZONES:
		var hi := float(z.range_hi)
		if not is_inf(hi):
			out.append(hi)
	return out


static func colors() -> Array:
	var out: Array = []
	for z in GHI.ZONES:
		out.append(z.color)
	return out


static func load_cached() -> Texture2D:
	if not FileAccess.file_exists(CACHE):
		return null
	var img := Image.load_from_file(ProjectSettings.globalize_path(CACHE))
	if img == null or img.is_empty() or img.get_width() != OUT_W:
		return null
	return ImageTexture.create_from_image(img)


## Pure: the image from a GHI sampler and a land test (both Callables taking
## (lat, lon) / (lon, lat) as GhiService / TopojsonLoader do). Row 0 = 90° N.
static func build_image(ghi_at: Callable, on_land: Callable) -> Image:
	var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
	for y in H:
		var lat := 90.0 - (float(y) + 0.5) * 180.0 / float(H)
		for x in W:
			var lon := -180.0 + (float(x) + 0.5) * 360.0 / float(W)
			# Majority of three latitudes: TopojsonLoader's even-odd test reads a
			# whole row as land where a polygon crossing the antimeridian has an
			# edge at exactly that latitude (Fiji: the -16.5 row was land all
			# the way round, a red line across the oceans).
			var votes := 0
			for dl in [-0.3, 0.0, 0.3]:
				if bool(on_land.call(lon, lat + dl)):
					votes += 1
			var land := votes >= 2 or lat < ANTARCTIC_LAND_LAT
			var g := float(ghi_at.call(lat, lon))
			img.set_pixel(x, y, Color(clampf(g / MAX_GHI, 0.0, 1.0), 1.0 if land else 0.0, 0.0, 1.0))
	return img


## `img` (build_image) at OUT_W x OUT_H with its land read off the ocean mask
## (GlobeOcean.parse: 0 = no sea). Pure.
static func with_coast(img: Image, mask: Image) -> Image:
	var out := img.duplicate() as Image
	out.resize(OUT_W, OUT_H, Image.INTERPOLATE_CUBIC)
	var px := out.get_data()
	var m := mask.get_data()
	var mw := mask.get_width()
	var mh := mask.get_height()
	# The mask says nothing north of 86 N, and no land reaches 84.
	var y_top := int(ceilf(6.0 / 180.0 * OUT_H))
	for y in OUT_H:
		if y < y_top:
			for x in OUT_W:
				px[(y * OUT_W + x) * 4 + 1] = 0
			continue
		# Two rows and two columns of the mask a pixel.
		var r0 := int((float(y) + 0.25) / OUT_H * mh) * mw
		var r1 := int((float(y) + 0.75) / OUT_H * mh) * mw
		for x in OUT_W:
			var c0 := int((float(x) + 0.25) / OUT_W * mw)
			var c1 := int((float(x) + 0.75) / OUT_W * mw)
			var land := int(m[r0 + c0] == 0) + int(m[r0 + c1] == 0) + int(m[r1 + c0] == 0) + int(m[r1 + c1] == 0)
			px[(y * OUT_W + x) * 4 + 1] = mini(land * 64, 255)
	return Image.create_from_data(OUT_W, OUT_H, false, Image.FORMAT_RGBA8, px)


## A point-in-land test over outer rings that copes with the antimeridian.
## In countries-110m two small islands cross 180° (Fiji at -16.5°, Wrangel at
## 71°): read raw, their bounding box covers every longitude and the even-odd
## test marked a whole band of latitudes as land all the way round the world.
## A ring wide in longitude (> 180°) but short in latitude (< 10°) is such an
## island: it is unwrapped onto 0..360 and tested at lon and lon + 360. The
## big rings that also span every longitude (Antarctica, and one 1324-point
## stitched outline from -35° to 78°) are right as they are and stay raw.
static func land_test(rings: Array) -> Callable:
	var polys: Array[PackedVector2Array] = []
	var boxes: Array[Rect2] = []
	var wrapped: Array[bool] = []
	for r in rings:
		var ring: PackedVector2Array = r
		if ring.size() < 3:
			continue
		var bb := Rect2(ring[0], Vector2.ZERO)
		for p in ring:
			bb = bb.expand(p)
		var wrap := bb.size.x > 180.0 and bb.size.y < 10.0
		if wrap:
			var u := PackedVector2Array()
			for p in ring:
				u.append(Vector2(p.x + 360.0 if p.x < 0.0 else p.x, p.y))
			ring = u
			bb = Rect2(ring[0], Vector2.ZERO)
			for p in ring:
				bb = bb.expand(p)
		polys.append(ring)
		boxes.append(bb.grow(0.05))
		wrapped.append(wrap)
	return func(lon: float, lat: float) -> bool:
		for i in polys.size():
			var b: Rect2 = boxes[i]
			if lat < b.position.y or lat > b.end.y:
				continue
			for x in ([lon, lon + 360.0] if wrapped[i] else [lon]):
				if x < b.position.x or x > b.end.x:
					continue
				if Geometry2D.is_point_in_polygon(Vector2(x, lat), polys[i]):
					return true
		return false


## Builds (or loads) the texture and calls done(tex) on the main thread.
## Returns the WorkerThreadPool task id (-1 when it came from the cache); the
## caller must wait on it before it is freed (an un-waited task crashes quit).
static func build_async(ghi: Node, done: Callable) -> int:
	var cached := load_cached()
	if cached != null:
		done.call(cached)
		return -1
	var has_mask := GlobeOcean.has_data()
	var on_land := func(_lon: float, _lat: float) -> bool: return true
	if not has_mask:
		var topo := TopojsonLoader.new()
		if topo.load_from_path():
			on_land = land_test(topo.get_outer_rings())
		else:
			push_warning("GlobeGhiOverlay: no coastline; the layer covers sea too")
	var ghi_at := func(lat: float, lon: float) -> float:
		return float(ghi.call("ghi_kwh_per_m2_day", lat, lon))
	return WorkerThreadPool.add_task(func() -> void:
		var img := build_image(ghi_at, on_land)
		var mask: Image = GlobeOcean.parse(FileAccess.get_file_as_bytes(GlobeOcean.MASK_PATH)) if has_mask else null
		if mask != null:
			img = with_coast(img, mask)
		else:
			img.resize(OUT_W, OUT_H, Image.INTERPOLATE_CUBIC)
		var finish := func() -> void:
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE.get_base_dir()))
			img.save_png(CACHE)
			done.call(ImageTexture.create_from_image(img))
		finish.call_deferred())
