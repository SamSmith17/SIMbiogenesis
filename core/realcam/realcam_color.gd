class_name RealCamColor
extends RefCounted

## Vignette and colour of a real camera (F-052, plan §1.3). Pure, static.
## These are the CPU MIRRORS of what the remap shader does in linear light, so
## a later shader can be checked against them.
##
## Vignette: gain = 1 + v1 rho^2 + v2 rho^4 + v3 rho^6 (the Adobe lens-profile
## polynomial), rho = distance from the principal point / half the diagonal,
## clamped to [0, 1.5].
##
## Colour, in this order: exposure x 2^EV, white balance (per-channel gains
## from `wb_gains`), saturation about Rec.709 luma, clamp to [0, 1].

const GAIN_MAX := 1.5
const REF_TEMP_K := 6500.0
const TEMP_MIN_K := 1500.0
const TEMP_MAX_K := 40000.0
## Linear floor for the blackbody colour so a deep-orange 1500 K does not make
## an infinite blue gain.
const CHANNEL_FLOOR := 0.02
const TINT_STRENGTH := 0.3
const LUMA := Vector3(0.2126, 0.7152, 0.0722)


## Distance from (cx, cy) over the half-diagonal of a w x h image.
static func rho(u: float, v: float, cx: float, cy: float, w: float, h: float) -> float:
	var half_diag := 0.5 * sqrt(w * w + h * h)
	if half_diag <= 0.0:
		return 0.0
	return sqrt((u - cx) * (u - cx) + (v - cy) * (v - cy)) / half_diag


## Vignette polynomial gain. `v` = [v1, v2, v3] (Array or PackedFloat64Array).
static func vignette_gain(rho_v: float, v) -> float:
	var r2 := rho_v * rho_v
	var v1 := float(v[0]) if v.size() > 0 else 0.0
	var v2 := float(v[1]) if v.size() > 1 else 0.0
	var v3 := float(v[2]) if v.size() > 2 else 0.0
	return clampf(1.0 + r2 * (v1 + r2 * (v2 + r2 * v3)), 0.0, GAIN_MAX)


## Linear-light RGB of a black-body-ish light of `temp_k` (Tanner Helland's
## fit, 1000 K .. 40000 K), floored at CHANNEL_FLOOR.
static func _light_rgb(temp_k: float) -> Vector3:
	var t := clampf(temp_k, TEMP_MIN_K, TEMP_MAX_K) / 100.0
	var r := 255.0
	var g := 255.0
	var b := 255.0
	if t <= 66.0:
		g = 99.4708025861 * log(t) - 161.1195681661
	else:
		r = 329.698727446 * pow(t - 60.0, -0.1332047592)
		g = 288.1221695283 * pow(t - 60.0, -0.0755148492)
	if t < 66.0:
		b = 0.0 if t <= 19.0 else 138.5177312231 * log(t - 10.0) - 305.0447927307
	return Vector3(
		maxf(_srgb_to_linear(clampf(r, 0.0, 255.0) / 255.0), CHANNEL_FLOOR),
		maxf(_srgb_to_linear(clampf(g, 0.0, 255.0) / 255.0), CHANNEL_FLOOR),
		maxf(_srgb_to_linear(clampf(b, 0.0, 255.0) / 255.0), CHANNEL_FLOOR))


static func _srgb_to_linear(c: float) -> float:
	if c <= 0.04045:
		return c / 12.92
	return pow((c + 0.055) / 1.055, 2.4)


## Per-channel gains for a camera white-balance setting: the camera was set to
## `temp_k` (so it treats a light of that colour as white) and `tint` in
## [-1, 1] (+ = more magenta). Normalised to green; (6500 K, 0) = (1, 1, 1).
static func wb_gains(temp_k: float, tint: float) -> Color:
	var ref_rgb := _light_rgb(REF_TEMP_K)
	var lit := _light_rgb(temp_k)
	var gr := (ref_rgb.x / lit.x) / (ref_rgb.y / lit.y)
	var gb := (ref_rgb.z / lit.z) / (ref_rgb.y / lit.y)
	var tn := 1.0 + TINT_STRENGTH * clampf(tint, -1.0, 1.0)
	return Color(gr * tn, 1.0, gb * tn, 1.0)


## Exposure, white balance, saturation, clamp on one LINEAR colour. `rec` is a
## camera record (or just its "color" dict). Alpha is kept.
static func apply(c_linear: Color, rec: Dictionary) -> Color:
	var col: Dictionary = rec.get("color", rec)
	var ev := float(col.get("exposure_ev", 0.0))
	var gains := wb_gains(float(col.get("wb_temp_k", REF_TEMP_K)), float(col.get("wb_tint", 0.0)))
	var sat := float(col.get("saturation", 1.0))
	var e := pow(2.0, ev)
	var r := c_linear.r * e * gains.r
	var g := c_linear.g * e * gains.g
	var b := c_linear.b * e * gains.b
	var y := LUMA.x * r + LUMA.y * g + LUMA.z * b
	r = y + (r - y) * sat
	g = y + (g - y) * sat
	b = y + (b - y) * sat
	return Color(clampf(r, 0.0, 1.0), clampf(g, 0.0, 1.0), clampf(b, 0.0, 1.0), c_linear.a)
