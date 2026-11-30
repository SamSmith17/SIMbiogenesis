class_name DisplayPatterns
extends RefCounted

## F-032 Display Lab: the built-in test patterns a screen or projector shows
## until live feeds arrive (Phase 3). Procedural and cached, MoverGobo style:
## nothing ships as an image, so there is nothing to licence.
##   "bars" - colour bars over a grey ramp
##   "grid" - an alignment grid with a centre cross, a circle and corner marks
##   "logo" - a sun over a horizon on a dark card
## `color_at` is pure (the selftest samples it); `texture` builds a 320 x 180
## image once per pattern with mipmaps.

const IDS := ["bars", "grid", "logo"]
const W := 320
const H := 180

static var _cache: Dictionary = {}
static var _mean: Dictionary = {}


static func normalize(id: String) -> String:
	return id if IDS.has(id) else "bars"


static func texture(id: String) -> Texture2D:
	var pid := normalize(id)
	if _cache.has(pid):
		return _cache[pid] as Texture2D
	var img := image(pid)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache[pid] = tex
	return tex


static func image(id: String) -> Image:
	var pid := normalize(id)
	var img := Image.create(W, H, false, Image.FORMAT_RGB8)
	for y in H:
		var v := (float(y) + 0.5) / float(H)
		for x in W:
			img.set_pixel(x, y, color_at(pid, (float(x) + 0.5) / float(W), v))
	return img


## Mean colour of a pattern (what its light adds up to), cached.
static func mean_color(id: String) -> Color:
	var pid := normalize(id)
	if _mean.has(pid):
		return _mean[pid] as Color
	var r := 0.0
	var g := 0.0
	var b := 0.0
	var n := 0
	for j in 18:
		for i in 32:
			var c := color_at(pid, (float(i) + 0.5) / 32.0, (float(j) + 0.5) / 18.0)
			r += c.r
			g += c.g
			b += c.b
			n += 1
	var m := Color(r / float(n), g / float(n), b / float(n))
	_mean[pid] = m
	return m


## Mean luminance (Rec. 709) of a pattern, 0..1.
static func mean_luma(id: String) -> float:
	var m := mean_color(id)
	return clampf(0.2126 * m.r + 0.7152 * m.g + 0.0722 * m.b, 0.0, 1.0)


## The pattern's colour at (u, v) in [0, 1]^2, v DOWN (image rows). sRGB.
static func color_at(id: String, u: float, v: float) -> Color:
	match normalize(id):
		"grid":
			return _grid(u, v)
		"logo":
			return _logo(u, v)
		_:
			return _bars(u, v)


static func _bars(u: float, v: float) -> Color:
	if v > 0.86:
		# A grey ramp along the bottom.
		var k := clampf(floorf(u * 11.0) / 10.0, 0.0, 1.0)
		return Color(k, k, k)
	if v > 0.72:
		# Reversed dim bars (the classic castellation).
		var j := clampi(int(u * 7.0), 0, 6)
		var dim: Array = [Color(0.0, 0.0, 0.75), Color(0.07, 0.07, 0.07), Color(0.75, 0.0, 0.75),
			Color(0.07, 0.07, 0.07), Color(0.0, 0.75, 0.75), Color(0.07, 0.07, 0.07), Color(0.75, 0.75, 0.75)]
		return dim[j] as Color
	var i := clampi(int(u * 7.0), 0, 6)
	var bars: Array = [Color(0.75, 0.75, 0.75), Color(0.75, 0.75, 0.0), Color(0.0, 0.75, 0.75),
		Color(0.0, 0.75, 0.0), Color(0.75, 0.0, 0.75), Color(0.75, 0.0, 0.0), Color(0.0, 0.0, 0.75)]
	return bars[i] as Color


static func _grid(u: float, v: float) -> Color:
	var bg := Color(0.05, 0.07, 0.10)
	var line := Color(0.92, 0.95, 1.0)
	# 16 x 9 cells; lines 6 % of a cell wide.
	var cu := absf(fposmod(u * 16.0 + 0.5, 1.0) - 0.5)
	var cv := absf(fposmod(v * 9.0 + 0.5, 1.0) - 0.5)
	var on := cu < 0.035 or cv < 0.035
	# A circle touching top and bottom (drawn for a 16:9 picture).
	var dx := (u - 0.5) * 16.0 / 9.0
	var dy := v - 0.5
	var r := sqrt(dx * dx + dy * dy)
	if absf(r - 0.46) < 0.006:
		return Color(1.0, 0.85, 0.2)
	# The centre cross.
	if (absf(u - 0.5) < 0.004 and absf(dy) < 0.12) or (absf(dy) < 0.007 and absf(dx) < 0.12):
		return Color(1.0, 0.3, 0.25)
	# Corner marks: red, green, blue, white (TL, TR, BL, BR).
	if u < 0.0625 and v < 0.111:
		return Color(0.9, 0.15, 0.1)
	if u > 0.9375 and v < 0.111:
		return Color(0.1, 0.8, 0.2)
	if u < 0.0625 and v > 0.889:
		return Color(0.15, 0.3, 0.95)
	if u > 0.9375 and v > 0.889:
		return Color(1, 1, 1)
	# The outer frame, so the picture's edge is plain on a wall.
	if u < 0.008 or u > 0.992 or v < 0.014 or v > 0.986:
		return line
	return line if on else bg


static func _logo(u: float, v: float) -> Color:
	var top := Color(0.05, 0.10, 0.22)
	var low := Color(0.02, 0.05, 0.10)
	var bg := top.lerp(low, clampf(v, 0.0, 1.0))
	var dx := (u - 0.5) * 16.0 / 9.0
	var dy := v - 0.52
	var r := sqrt(dx * dx + dy * dy)
	# The ground: a green band under the horizon.
	if v > 0.60:
		var g := Color(0.10, 0.42, 0.20).lerp(Color(0.04, 0.18, 0.10), clampf((v - 0.60) / 0.40, 0.0, 1.0))
		# Rows running to the horizon.
		var row := absf(fposmod((u - 0.5) / maxf(v - 0.585, 0.02) * 0.9 + 0.5, 1.0) - 0.5)
		return g.lerp(Color(0.16, 0.55, 0.25), 0.6) if row < 0.08 else g
	# The sun: a disc with rays, cut by the horizon.
	if r < 0.17:
		return Color(1.0, 0.82, 0.25)
	if r < 0.30:
		var ang := atan2(dy, dx)
		var ray := absf(fposmod(ang / TAU * 16.0 + 0.5, 1.0) - 0.5)
		if ray < 0.16 and r > 0.20:
			return Color(1.0, 0.62, 0.15)
	return bg
