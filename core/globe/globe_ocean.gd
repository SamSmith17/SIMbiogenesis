class_name GlobeOcean
extends RefCounted
## The globe's sea as water (F-059): which pixels are water and how deep
## (core/globe/data/ocean_mask.bin, baked by tools/globe/ocean_build.py) and
## the Sun's glint on it (Cox and Munk). Pure; globe_ocean.gdshaderinc is its
## mirror and the selftest reads the include's constants against these.

const MASK_PATH := "res://core/globe/data/ocean_mask.bin"
const W := 8192
const H := 4096
const HEADER_BYTES := 12

## Cox and Munk (1954): the variance of the sea's slopes against wind (m/s).
const SLOPE_BASE := 0.003
const SLOPE_PER_MS := 0.00512
const F0 := 0.02               # water's reflectance head on
const MU_MIN := 0.1            # keeps the glint finite at the limb
const WIND_DEFAULT := 7.0      # m/s, about the mean over the oceans
const WIND_SCALE := 40.0       # a wind texel of 1.0 is this many m/s
## Camera-to-ground distance (radii): whole beyond FADE_FAR, gone below
## FADE_NEAR (the photo keeps coasts and reefs).
const FADE_FAR := 0.30
const FADE_NEAR := 0.10
## A sampled mask value fades the water in between these.
const MASK_LO := 0.25
const MASK_HI := 0.50
## |n.y| at 82 and 85 degrees: the water fades to the photo toward the poles.
const POLE_LO := 0.99027
const POLE_HI := 0.99619
## The look of the glint: a hazy patch with one soft peak. Its size is Cox
## and Munk's; it falls off like exp(-FALL x angle), rounded at the middle by
## SOFT. Strength = K x (the physical peak) ^ POW. Estimates.
const GLINT_K := 1.24
const GLINT_POW := 0.3
const GLINT_FALL := 1.6
const GLINT_SOFT := 0.1
## The most of a pixel the glint may take: under a low Sun it would turn a
## whole sea solid white.
const GLINT_MAX := 0.78
## A faint glint is blue-silver; it is sunlight from TINT_FULL up.
const TINT_FULL := 0.7
## Under a low Sun (n.l from LOW_HI down to LOW_LO) even a faint glint is warm.
const LOW_LO := 0.15
const LOW_HI := 0.50
## The glint is gone below GLINT_NEAR radii from the ground, whole from
## GLINT_FAR (lower down it would veil the whole view).
const GLINT_NEAR := 0.35
const GLINT_FAR := 0.90
## The glint dies away toward a coast: the mask read COAST_LOD mips down (a
## blur some 400 km wide) is 0.5 or more over water of any depth; the glint
## is whole from COAST_HI (just under that) and gone at COAST_LO. A look.
const COAST_LOD := 6.5
const COAST_LO := 0.14
const COAST_HI := 0.46
## The sky mirrored in the sea: at most SKY_MAX, by day only (n.l range).
const SKY_MAX := 0.30
const SKY_DARK := -0.05
const SKY_DAY := 0.25
## Linear colours: sunlight, the sky, and what air takes from each channel
## per air mass (blue most, so a low Sun's glint is warm). Estimates.
const SUN := Vector3(1.0, 0.97, 0.93)
const SILVER := Vector3(0.30, 0.52, 0.95)
const SKY := Vector3(0.13, 0.30, 0.82)
const AIR := Vector3(0.05, 0.10, 0.20)

static var _tex: Texture2D      # made once, by GlobeView


static func has_data() -> bool:
	return FileAccess.file_exists(MASK_PATH)


## The mask file's bytes as an R8 image (no mipmaps), null when damaged.
static func parse(bytes: PackedByteArray) -> Image:
	if bytes.size() <= HEADER_BYTES or bytes.slice(0, 4).get_string_from_ascii() != "OCNM" or bytes[4] != 1:
		return null
	var w := bytes.decode_u16(8)
	var h := bytes.decode_u16(10)
	if w <= 0 or h <= 0 or w > 16384 or h > 16384:
		return null
	var raw := bytes.slice(HEADER_BYTES).decompress(w * h, FileAccess.COMPRESSION_DEFLATE)
	if raw.size() != w * h:
		return null
	return Image.create_from_data(w, h, false, Image.FORMAT_R8, raw)


## The mask's value (0..255) at a place: 0 = not water.
static func value_at(img: Image, lat: float, lon: float) -> int:
	var x := posmod(int(floorf((lon + 180.0) / 360.0 * float(img.get_width()))), img.get_width())
	var y := clampi(int(floorf((90.0 - lat) / 180.0 * float(img.get_height()))), 0, img.get_height() - 1)
	return roundi(img.get_pixel(x, y).r * 255.0)


static func slope_var(w: float) -> float:
	return SLOPE_BASE + SLOPE_PER_MS * clampf(w, 0.0, 40.0)


## Sunlight mirrored toward the eye by the waves (Cox and Munk), before the
## look and the limit. n = the sea's up, l = toward the Sun, v = toward the eye (units).
static func glint_raw(n: Vector3, l: Vector3, v: Vector3, w: float) -> float:
	var nl := n.dot(l)
	var nv := n.dot(v)
	if nl <= 0.0 or nv <= 0.0:
		return 0.0
	var hv := l + v
	var h := hv / maxf(hv.length(), 1e-4)
	var cb := n.dot(h)
	if cb < 0.05:
		return 0.0
	var s2 := slope_var(w)
	var cb2 := cb * cb
	var tan2 := maxf(1.0 - cb2, 0.0) / cb2
	var f := F0 + (1.0 - F0) * pow(maxf(1.0 - h.dot(v), 0.0), 5.0)
	return f * exp(-tan2 / s2) / (4.0 * s2 * maxf(nv, MU_MIN) * cb2 * cb2)


## The glint before its limit: one soft peak with a long tail. Wind makes it
## wider and a little dimmer.
static func glint_x(n: Vector3, l: Vector3, v: Vector3, w: float) -> float:
	var nl := n.dot(l)
	var nv := n.dot(v)
	if nl <= 0.0 or nv <= 0.0:
		return 0.0
	var hv := l + v
	var h := hv / maxf(hv.length(), 1e-4)
	var cb := n.dot(h)
	if cb < 0.05:
		return 0.0
	var s2 := slope_var(w)
	var cb2 := cb * cb
	var t := maxf(1.0 - cb2, 0.0) / (cb2 * s2)
	var f := F0 + (1.0 - F0) * pow(maxf(1.0 - h.dot(v), 0.0), 5.0)
	var base := f / (4.0 * s2 * maxf(nv, MU_MIN) * cb2 * cb2)
	return GLINT_K * pow(maxf(base, 0.0), GLINT_POW) * exp(-GLINT_FALL * (sqrt(t + GLINT_SOFT) - sqrt(GLINT_SOFT)))


## How much of a pixel is the mirrored Sun, 0..1.
static func glint(n: Vector3, l: Vector3, v: Vector3, w: float, gain: float) -> float:
	var x := maxf(gain, 0.0) * glint_x(n, l, v, w)
	var x2 := x * x / (GLINT_MAX * GLINT_MAX)
	return x / pow(1.0 + x2 * x2, 0.25) * smoothstep(0.0, 0.10, n.dot(l))


## The glint's colour (linear) at strength g: blue-silver when faint, sunlight
## when strong, warm when Sun or eye is low.
static func sun_tint(nl: float, nv: float, g: float) -> Vector3:
	var m := maxf(1.0 / maxf(nl, MU_MIN) + 1.0 / maxf(nv, MU_MIN) - 2.0, 0.0)
	var c := SILVER.lerp(SUN, maxf(smoothstep(0.0, TINT_FULL, g), 1.0 - smoothstep(LOW_LO, LOW_HI, nl)))
	return Vector3(c.x * exp(-AIR.x * m), c.y * exp(-AIR.y * m), c.z * exp(-AIR.z * m))


## How much of a pixel is the sky mirrored in the sea, by day.
static func sky(nv: float, nl: float) -> float:
	var f := F0 + (1.0 - F0) * pow(1.0 - clampf(nv, 0.0, 1.0), 5.0)
	return minf(f, SKY_MAX) * smoothstep(SKY_DARK, SKY_DAY, nl)


## The glint against the camera's distance to the ground (radii).
static func glint_fade(d: float) -> float:
	return smoothstep(GLINT_NEAR, GLINT_FAR, d)


## ui_prefs.cfg [globe] ocean, the Ocean check's own setting (default on).
static func pref_on() -> bool:
	var cf := ConfigFile.new()
	if cf.load("user://ui_prefs.cfg") != OK:
		return true
	return bool(cf.get_value("globe", "ocean", true))


## The shader's wind texture when nothing is loaded: 360 x 180 of 7 m/s.
static func flat_wind_image() -> Image:
	var img := Image.create(360, 180, false, Image.FORMAT_R8)
	var t := roundf(WIND_DEFAULT / WIND_SCALE * 255.0) / 255.0
	img.fill(Color(t, t, t))
	return img


## 360 x 360: the new field on top, the one it fades from below. null = flat.
static func wind_pair_image(new_img: Image, old_img: Image) -> Image:
	var out := Image.create(360, 360, false, Image.FORMAT_R8)
	var flat := flat_wind_image()
	out.blit_rect(flat if new_img == null else new_img, Rect2i(0, 0, 360, 180), Vector2i(0, 0))
	out.blit_rect(flat if old_img == null else old_img, Rect2i(0, 0, 360, 180), Vector2i(0, 180))
	return out
