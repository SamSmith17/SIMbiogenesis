class_name DisplayThrow
extends RefCounted

## F-032 Display Lab: throw maths for one projector (flat wall, pixel rays,
## the Camera3D frustum form, simplified lux). Pure, autoload-free.
##
## Projector frame: forward -Z, up +Y. Pixel (u, v) in [-1, 1] (v up):
##   d = (sx (u + offset_h), sy (v + offset_v), -1)
## sx = 1 / (2 TR), sy = sx / a. Lux is "simplified": Lambertian gain 1, no
## hotspot or vignetting, no room light.


## Everything the inner loops need, read once: slopes, offsets, lumens (at the
## spec's own brightness), the image area at 1 m, native resolution.
static func lens_of(spec: Dictionary) -> Dictionary:
	var pj: Variant = spec.get("projector")
	var p: Dictionary = pj if pj is Dictionary else {}
	var tr := maxf(float(p.get("throw_ratio", 0.25)), DisplaySpec.MIN_TR)
	var res: Array = spec.get("res", [1920, 1080])
	var rw := 1920.0
	var rh := 1080.0
	if res.size() >= 2:
		rw = maxf(float(res[0]), 1.0)
		rh = maxf(float(res[1]), 1.0)
	var sx := 0.5 / tr
	var sy := sx * rh / rw
	var b := clampf(float(spec.get("brightness", 1.0)), 0.0, 1.0)
	return {
		"sx": sx, "sy": sy,
		"oh": float(p.get("offset_h", 0.0)), "ov": float(p.get("offset_v", 0.0)),
		"a": rw / rh, "a1": 4.0 * sx * sy, "tr": tr,
		"lumens": maxf(float(p.get("lumens", 0.0)), 0.0) * b,
		"res_w": rw, "res_h": rh,
	}


## The ray (z = -1, not normalised) through pixel uv in the projector frame.
static func ray_dir(spec: Dictionary, uv: Vector2) -> Vector3:
	var l := lens_of(spec)
	return Vector3(float(l["sx"]) * (uv.x + float(l["oh"])), float(l["sy"]) * (uv.y + float(l["ov"])), -1.0)


## Pixel (u, v) a local point lands on; Vector2.INF when it is behind the lens.
static func project(spec: Dictionary, p_local: Vector3) -> Vector2:
	if p_local.z >= -1e-9:
		return Vector2.INF
	var l := lens_of(spec)
	var t := -p_local.z
	return Vector2(p_local.x / t / float(l["sx"]) - float(l["oh"]), p_local.y / t / float(l["sy"]) - float(l["ov"]))


static func in_frame(uv: Vector2) -> bool:
	return absf(uv.x) <= 1.0 and absf(uv.y) <= 1.0


## The image on a flat wall `distance_m` straight ahead of the lens: size,
## where it stands against the lens axis, area, mean lux (lumens / area; ANSI
## lumens are already the mean over a perpendicular screen) and matte nits.
static func image_on_wall(spec: Dictionary, distance_m: float, gain: float = 1.0) -> Dictionary:
	var l := lens_of(spec)
	var w := distance_m / float(l["tr"])
	var h := w / float(l["a"])
	var up := float(l["ov"]) * h * 0.5
	var area := w * h
	var lux := float(l["lumens"]) / area if area > 0.0 else 0.0
	return {
		"w_m": w, "h_m": h,
		"diag_in": sqrt(w * w + h * h) / DisplaySpec.INCH_M,
		"centre_up_m": up, "centre_right_m": float(l["oh"]) * w * 0.5,
		"bottom_m": up - h * 0.5, "top_m": up + h * 0.5,
		"area_m2": area, "lux": lux, "nits": lux * gain / PI,
	}


## The lens-to-wall distance that gives an image `w_m` wide.
static func distance_for_width(spec: Dictionary, w_m: float) -> float:
	return w_m * float(lens_of(spec)["tr"])


## Camera3D frustum form (KEEP_WIDTH: `size` is the near-plane WIDTH):
## size = near / TR, offset = near (sx offset_h, sy offset_v). The selftest
## inverts Projection.create_frustum_aspect(size, a, offset, near, far, true).
static func frustum(spec: Dictionary, near: float) -> Dictionary:
	var l := lens_of(spec)
	return {
		"size": near / float(l["tr"]),
		"offset": Vector2(near * float(l["sx"]) * float(l["oh"]), near * float(l["sy"]) * float(l["ov"])),
		"keep": Camera3D.KEEP_WIDTH,
		"near": near, "aspect": float(l["a"]),
	}


## Luminous intensity (candela: the lumens spread over the image's solid
## angle) along local direction d_local: (lumens / A1) r^3, with
## r = |(x / -z, y / -z, -1)|.
static func intensity(spec: Dictionary, lumens: float, d_local: Vector3) -> float:
	if d_local.z >= -1e-12:
		return 0.0
	var l := lens_of(spec)
	var k := -d_local.z
	var r2 := (d_local.x * d_local.x + d_local.y * d_local.y) / (k * k) + 1.0
	return lumens / float(l["a1"]) * r2 * sqrt(r2)
