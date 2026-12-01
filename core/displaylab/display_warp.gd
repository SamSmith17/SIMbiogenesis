class_name DisplayWarp
extends RefCounted

## F-032 Display Lab Phase 4: what each projector must SHOW so that a spinning
## equirect map lands on the sphere, and how the overlaps share the light. The
## CPU mirror of scenes/ui/displaylab/display_warp.gdshaderinc (the two shaders
## display_sphere_warp / display_sphere_view include it). Pure, autoload-free.
##
## Per output pixel (u, v) of projector i (v up, row 0 of a frame = v = +1):
##   ray d = basis (sx (u + off_h), sy (v + off_v), -1) from the lens
##   -> first hit X on the sphere (centre C, radius R), normal n = (X - C) / R
##   -> map direction m = Ry(-spin) Rx(-tilt) n   (GlobeMath frame: +Y north,
##      longitude 0 on +Z, 90 E on +X)
##   -> colour = equirect(lat, lon of m)  x  w_i(X)
##
## SPIN. The sphere stays still and the map turns: a surface point samples the
## map at (its own longitude - spin). Positive spin carries the map EASTWARD
## (from +Z toward +X; counter-clockwise seen from above the north pole, the
## way the Earth turns), so at spin +90 the point facing +Z shows 90 W.
## TILT. The map's axis leans by `sphere.tilt_deg` about the room's +X: its
## north pole is Rx(tilt) (+Y) = (0, cos t, sin t), toward +Z for a positive
## tilt. The spin is about that leaning axis.
##
## BLEND. For every projector k that lights X (X faces the lens and falls in
## the frame at (u_k, v_k)):
##   s_k = smoothstep(0, ramp, min(1 - |u_k|, 1 - |v_k|))
##       * smoothstep(graze_cos, graze_cos + GRAZE_BAND, cos(theta_k))
##   w_k = s_k / sum(s)      (all zero where sum(s) <= COVER_EPS)
## so the weights add up to one wherever the warp uses the surface at all. The
## grazing cut-off drops light that arrives too flat to be worth using, so the
## warp's covered region is a little smaller than DisplayCoverage's lit one.
## Light adds linearly: a frame stores encode(linear(map) x w), and what lands
## on the sphere is encode(sum of linear(frame_k)).

const MAX_PROJ := DisplayRig.MAX_PROJECTORS
const DEFAULT_RAMP := DisplayRig.DEFAULT_RAMP
const DEFAULT_GRAZE_COS := DisplayRig.DEFAULT_GRAZE_COS
const GRAZE_BAND := 0.1
const COVER_EPS := 0.0001
const PREVIEW_W := 384


## Everything the loops need, resolved once. Every function below takes a rig
## OR this dictionary (pass the prep inside a loop).
static func prep(rig: Dictionary) -> Dictionary:
	if rig.has("_warp"):
		return rig
	var rr := DisplayRig.resolve(rig)
	var projs: Array = rr["projectors"]
	var tilt := deg_to_rad(float((rr["sphere"] as Dictionary)["tilt_deg"]))
	var bl: Dictionary = rr["blend"]
	var out := {
		"_warp": true, "rig": rr,
		"c": DisplayRig.sphere_centre(rr), "r": DisplayRig.sphere_radius(rr),
		"tilt": Basis(Vector3.RIGHT, tilt), "tilt_inv": Basis(Vector3.RIGHT, -tilt),
		"ramp": maxf(float(bl.get("ramp", DEFAULT_RAMP)), 0.0001),
		"graze": float(bl.get("graze_cos", DEFAULT_GRAZE_COS)),
		"n": mini(projs.size(), MAX_PROJ),
		"xf": [], "spec": [], "pos": [], "bx": [], "by": [], "bz": [],
		"sx": [], "sy": [], "oh": [], "ov": [],
	}
	for i in int(out["n"]):
		var spec: Dictionary = (projs[i] as Dictionary)["spec"]
		var xf := DisplayRig.projector_xform(rr, i)
		var l := DisplayThrow.lens_of(spec)
		(out["xf"] as Array).append(xf)
		(out["spec"] as Array).append(spec)
		(out["pos"] as Array).append(xf.origin)
		(out["bx"] as Array).append(xf.basis.x)
		(out["by"] as Array).append(xf.basis.y)
		(out["bz"] as Array).append(xf.basis.z)
		(out["sx"] as Array).append(float(l["sx"]))
		(out["sy"] as Array).append(float(l["sy"]))
		(out["oh"] as Array).append(float(l["oh"]))
		(out["ov"] as Array).append(float(l["ov"]))
	return out


## The spin angle kept small: degrees in [0, 360), in float64.
static func wrap_deg(deg: float) -> float:
	return fposmod(deg, 360.0)


## Where pixel `uv` of projector i lands on the sphere (world), or Vector3.INF
## when its ray misses. The quadratic is solved in float64 scalars.
static func hit(rig: Dictionary, i: int, uv: Vector2) -> Vector3:
	var p := prep(rig)
	if i < 0 or i >= int(p["n"]):
		return Vector3.INF
	var xf: Transform3D = (p["xf"] as Array)[i]
	var d := xf.basis * DisplayThrow.ray_dir((p["spec"] as Array)[i], uv)
	var o: Vector3 = xf.origin - (p["c"] as Vector3)
	var r := float(p["r"])
	var dx := float(d.x)
	var dy := float(d.y)
	var dz := float(d.z)
	var ox := float(o.x)
	var oy := float(o.y)
	var oz := float(o.z)
	var a := dx * dx + dy * dy + dz * dz
	if a < 1e-20:
		return Vector3.INF
	var b := 2.0 * (ox * dx + oy * dy + oz * dz)
	var cc := ox * ox + oy * oy + oz * oz - r * r
	var disc := b * b - 4.0 * a * cc
	if disc < 0.0:
		return Vector3.INF
	var t := (-b - sqrt(disc)) / (2.0 * a)
	if t <= 0.0:
		return Vector3.INF
	return Vector3(float(xf.origin.x) + dx * t, float(xf.origin.y) + dy * t, float(xf.origin.z) + dz * t)


## The pixel (u, v) of projector i that lands on world point `x`: hit()'s
## inverse, in float64 scalars (DisplayThrow.project is the float32 form).
## Vector2.INF when the point is behind the lens.
static func pixel_of(rig: Dictionary, i: int, x: Vector3) -> Vector2:
	var p := prep(rig)
	if i < 0 or i >= int(p["n"]):
		return Vector2.INF
	var xf: Transform3D = (p["xf"] as Array)[i]
	var b := xf.basis
	var dx := float(x.x) - float(xf.origin.x)
	var dy := float(x.y) - float(xf.origin.y)
	var dz := float(x.z) - float(xf.origin.z)
	var lx := dx * float(b.x.x) + dy * float(b.x.y) + dz * float(b.x.z)
	var ly := dx * float(b.y.x) + dy * float(b.y.y) + dz * float(b.y.z)
	var t := -(dx * float(b.z.x) + dy * float(b.z.y) + dz * float(b.z.z))
	if t <= 1e-9:
		return Vector2.INF
	return Vector2(lx / t / float((p["sx"] as Array)[i]) - float((p["oh"] as Array)[i]),
			ly / t / float((p["sy"] as Array)[i]) - float((p["ov"] as Array)[i]))


## The map's [lat, lon] (degrees, lon in (-180, 180]) shown at the sphere point
## `x` (world) when the map has turned by `spin_deg`.
static func latlon_at(rig: Dictionary, x: Vector3, spin_deg: float) -> PackedFloat64Array:
	var p := prep(rig)
	return _latlon_of_normal(p, (x - (p["c"] as Vector3)).normalized(), spin_deg)


static func _latlon_of_normal(p: Dictionary, nv: Vector3, spin_deg: float) -> PackedFloat64Array:
	var ll := GlobeMath.to_latlon((p["tilt_inv"] as Basis) * nv)
	var lon := fposmod(float(ll[1]) - wrap_deg(spin_deg) + 180.0, 360.0) - 180.0
	if lon <= -180.0:
		lon += 360.0
	return PackedFloat64Array([ll[0], lon])


## The room-frame unit direction (outward normal) of the sphere point that
## shows map [lat, lon] at `spin_deg`: the inverse of latlon_at.
static func normal_of_latlon(rig: Dictionary, lat: float, lon: float, spin_deg: float) -> Vector3:
	var p := prep(rig)
	return ((p["tilt"] as Basis) * GlobeMath.to_unit(lat, lon + wrap_deg(spin_deg))).normalized()


## [u, v, s] of projector k at the sphere point with outward unit normal `nv`:
## the pixel it lands on and its blend score (0 = not lit, or lit too flat or
## exactly on the frame edge).
static func _uvs(p: Dictionary, k: int, nv: Vector3) -> Vector3:
	var r := float(p["r"])
	var x: Vector3 = (p["c"] as Vector3) + nv * r
	var d: Vector3 = x - ((p["pos"] as Array)[k] as Vector3)
	var dist := d.length()
	if dist < 1e-9:
		return Vector3.ZERO
	var cosv := -d.dot(nv) / dist
	var t := -d.dot((p["bz"] as Array)[k] as Vector3)
	if cosv <= 0.0 or t <= 1e-6:
		return Vector3.ZERO
	var u := d.dot((p["bx"] as Array)[k] as Vector3) / t / float((p["sx"] as Array)[k]) - float((p["oh"] as Array)[k])
	var v := d.dot((p["by"] as Array)[k] as Vector3) / t / float((p["sy"] as Array)[k]) - float((p["ov"] as Array)[k])
	var edge := minf(1.0 - absf(u), 1.0 - absf(v))
	if edge <= 0.0:
		return Vector3(u, v, 0.0)
	var g := float(p["graze"])
	return Vector3(u, v, smoothstep(0.0, float(p["ramp"]), edge) * smoothstep(g, g + GRAZE_BAND, cosv))


## The raw blend scores s_k at world point `x` (one per projector).
static func scores(rig: Dictionary, x: Vector3) -> PackedFloat32Array:
	var p := prep(rig)
	var nv := (x - (p["c"] as Vector3)).normalized()
	var out := PackedFloat32Array()
	out.resize(int(p["n"]))
	for k in int(p["n"]):
		out[k] = _uvs(p, k, nv).z
	return out


## The blend weights at world point `x` (on the sphere): they add up to one
## where the warp uses the point, and are all zero where it does not.
static func weights(rig: Dictionary, x: Vector3) -> PackedFloat32Array:
	var out := scores(rig, x)
	var sum := 0.0
	for s in out:
		sum += s
	if sum <= COVER_EPS:
		out.fill(0.0)
		return out
	for k in out.size():
		out[k] = out[k] / sum
	return out


## How squarely the point is lit: the SMALLEST cos(incidence) among the
## projectors that put light on world point `x` (score > 0); 0 when none does.
## Near 1 = every contributing projector meets it head on. A point with a
## contributor under about graze_cos + GRAZE_BAND sits in that projector's
## grazing band, which near the limb is a pixel or two wide in its frame, so a
## coarse frame cannot carry its own fade there (checks mask on this).
static func squareness(rig: Dictionary, x: Vector3) -> float:
	var p := prep(rig)
	var c: Vector3 = p["c"]
	var nv := (x - c).normalized()
	var xs := c + nv * float(p["r"])
	var worst := INF
	for k in int(p["n"]):
		if _uvs(p, k, nv).z <= 0.0:
			continue
		var d: Vector3 = ((p["pos"] as Array)[k] as Vector3) - xs
		worst = minf(worst, d.normalized().dot(nv))
	return worst if worst != INF else 0.0


## Whether the warp puts any light on world point `x`.
static func covered(rig: Dictionary, x: Vector3) -> bool:
	var sum := 0.0
	for s in scores(rig, x):
		sum += s
	return sum > COVER_EPS


# --------------------------------------------------------------- colours

static func srgb_to_linear(c: float) -> float:
	c = maxf(c, 0.0)
	return c / 12.92 if c < 0.04045 else pow((c + 0.055) / 1.055, 2.4)


static func linear_to_srgb(c: float) -> float:
	c = clampf(c, 0.0, 1.0)
	return c * 12.92 if c < 0.0031308 else 1.055 * pow(c, 1.0 / 2.4) - 0.055


## An image as RGB8 bytes for the samplers below: {w, h, data}.
static func image_data(img: Image) -> Dictionary:
	var im := img
	if img.get_format() != Image.FORMAT_RGB8 or img.has_mipmaps():
		im = img.duplicate() as Image
		if im.is_compressed():
			im.decompress()
		im.clear_mipmaps()
		im.convert(Image.FORMAT_RGB8)
	return {"w": im.get_width(), "h": im.get_height(), "data": im.get_data()}


## Bilinear lookup at pixel-centre coordinates (fx, fy), as the GPU's linear
## filter does it: x wraps when `wrap_x`, everything else clamps. sRGB-encoded
## values 0..1 in a Vector3.
static func _bilinear(data: PackedByteArray, w: int, h: int, fx: float, fy: float, wrap_x: bool) -> Vector3:
	var x0f := floorf(fx)
	var y0f := floorf(fy)
	var tx := fx - x0f
	var ty := fy - y0f
	var x0 := int(x0f)
	var y0 := int(y0f)
	var x1 := x0 + 1
	var y1 := y0 + 1
	if wrap_x:
		x0 = posmod(x0, w)
		x1 = posmod(x1, w)
	else:
		x0 = clampi(x0, 0, w - 1)
		x1 = clampi(x1, 0, w - 1)
	y0 = clampi(y0, 0, h - 1)
	y1 = clampi(y1, 0, h - 1)
	var a := (y0 * w + x0) * 3
	var b := (y0 * w + x1) * 3
	var c := (y1 * w + x0) * 3
	var d := (y1 * w + x1) * 3
	var w00 := (1.0 - tx) * (1.0 - ty)
	var w10 := tx * (1.0 - ty)
	var w01 := (1.0 - tx) * ty
	var w11 := tx * ty
	return Vector3(
		(float(data[a]) * w00 + float(data[b]) * w10 + float(data[c]) * w01 + float(data[d]) * w11) / 255.0,
		(float(data[a + 1]) * w00 + float(data[b + 1]) * w10 + float(data[c + 1]) * w01 + float(data[d + 1]) * w11) / 255.0,
		(float(data[a + 2]) * w00 + float(data[b + 2]) * w10 + float(data[c + 2]) * w01 + float(data[d + 2]) * w11) / 255.0)


## The equirect's colour at [lat, lon] (bilinear, the antimeridian wraps):
## sRGB-encoded, as stored. `eq` is an Image or image_data()'s dictionary.
static func eq_color(eq: Variant, lat: float, lon: float) -> Color:
	var e: Dictionary = eq if eq is Dictionary else image_data(eq as Image)
	var w := int(e["w"])
	var h := int(e["h"])
	var v := _bilinear(e["data"], w, h, (lon + 180.0) / 360.0 * float(w) - 0.5, (90.0 - lat) / 180.0 * float(h) - 0.5, true)
	return Color(v.x, v.y, v.z)


## What the audience should see at sphere point `x`: the map at lat / lon - spin.
static func audience_color(rig: Dictionary, eq: Variant, x: Vector3, spin_deg: float) -> Color:
	var ll := latlon_at(rig, x, spin_deg)
	return eq_color(eq, ll[0], ll[1])


## The frame projector i must show, w x h (row 0 = the top of its image): each
## pixel's ray, where it lands, the map there and this projector's share of
## the blend, in linear light, sRGB-encoded. Black where the ray misses the
## sphere or the warp gives this projector nothing. `blend` false leaves the
## weights out (the plain warped map, as a camera at the lens would see it).
## A coarse CPU reference (~10 us a pixel), not a renderer.
static func frame_image(rig: Dictionary, i: int, eq: Variant, w: int, h: int, spin_deg: float, blend: bool = true) -> Image:
	var p := prep(rig)
	w = maxi(w, 1)
	h = maxi(h, 1)
	var out := PackedByteArray()
	out.resize(w * h * 3)
	if i < 0 or i >= int(p["n"]):
		return Image.create_from_data(w, h, false, Image.FORMAT_RGB8, out)
	var e: Dictionary = eq if eq is Dictionary else image_data(eq as Image)
	var ew := int(e["w"])
	var eh := int(e["h"])
	var edata: PackedByteArray = e["data"]
	var np := int(p["n"])
	var c: Vector3 = p["c"]
	var r := float(p["r"])
	var pos: Vector3 = (p["pos"] as Array)[i]
	var bx: Vector3 = (p["bx"] as Array)[i]
	var by: Vector3 = (p["by"] as Array)[i]
	var bz: Vector3 = (p["bz"] as Array)[i]
	var sx := float((p["sx"] as Array)[i])
	var sy := float((p["sy"] as Array)[i])
	var oh := float((p["oh"] as Array)[i])
	var ov := float((p["ov"] as Array)[i])
	var ramp := float(p["ramp"])
	var g := float(p["graze"])
	var tilt_inv: Basis = p["tilt_inv"]
	var spin := wrap_deg(spin_deg)
	var o := pos - c
	var cc := o.dot(o) - r * r
	for iy in h:
		var v := 1.0 - (2.0 * float(iy) + 1.0) / float(h)
		var ly := sy * (v + ov)
		for ix in w:
			var u := -1.0 + (2.0 * float(ix) + 1.0) / float(w)
			var dw := bx * (sx * (u + oh)) + by * ly - bz
			var a := dw.dot(dw)
			var b := 2.0 * o.dot(dw)
			var disc := b * b - 4.0 * a * cc
			if disc <= 0.0:
				continue
			var t := (-b - sqrt(disc)) / (2.0 * a)
			if t <= 0.0:
				continue
			var nv := ((o + dw * t) / r).normalized()
			var wgt := 1.0
			if blend:
				var mine := 0.0
				var sum := 0.0
				for k in np:
					var s := 0.0
					if k == i:
						var edge := minf(1.0 - absf(u), 1.0 - absf(v))
						var cosv := -dw.dot(nv) / sqrt(a)
						if edge > 0.0 and cosv > 0.0:
							s = smoothstep(0.0, ramp, edge) * smoothstep(g, g + GRAZE_BAND, cosv)
						mine = s
					else:
						s = _uvs(p, k, nv).z
					sum += s
				if sum <= COVER_EPS or mine <= 0.0:
					continue
				wgt = mine / sum
			var m := tilt_inv * nv
			var lat := rad_to_deg(asin(clampf(m.y, -1.0, 1.0)))
			var lon := rad_to_deg(atan2(m.x, m.z)) - spin
			var col := _bilinear(edata, ew, eh, (lon + 180.0) / 360.0 * float(ew) - 0.5, (90.0 - lat) / 180.0 * float(eh) - 0.5, true)
			var q := (iy * w + ix) * 3
			out[q] = int(roundf(linear_to_srgb(srgb_to_linear(col.x) * wgt) * 255.0))
			out[q + 1] = int(roundf(linear_to_srgb(srgb_to_linear(col.y) * wgt) * 255.0))
			out[q + 2] = int(roundf(linear_to_srgb(srgb_to_linear(col.z) * wgt) * 255.0))
	return Image.create_from_data(w, h, false, Image.FORMAT_RGB8, out)


## What the projectors' frames add up to at world point `x` on the sphere: the
## sum, in linear light, of each frame where it lands there (projectors whose
## score is zero put nothing). sRGB-encoded; alpha 0 where the warp leaves the
## point dark. `frames` = one Image (or image_data dictionary) per projector.
static func reconstruct(rig: Dictionary, frames: Array, x: Vector3) -> Color:
	var p := prep(rig)
	var nv := (x - (p["c"] as Vector3)).normalized()
	var lr := 0.0
	var lg := 0.0
	var lb := 0.0
	var sum := 0.0
	for k in mini(int(p["n"]), frames.size()):
		var us := _uvs(p, k, nv)
		if us.z <= 0.0:
			continue
		sum += us.z
		var f: Dictionary = frames[k] if frames[k] is Dictionary else image_data(frames[k] as Image)
		var fw := int(f["w"])
		var fh := int(f["h"])
		var col := _bilinear(f["data"], fw, fh, (us.x * 0.5 + 0.5) * float(fw) - 0.5, (0.5 - us.y * 0.5) * float(fh) - 0.5, false)
		lr += srgb_to_linear(col.x)
		lg += srgb_to_linear(col.y)
		lb += srgb_to_linear(col.z)
	if sum <= COVER_EPS:
		return Color(0.0, 0.0, 0.0, 0.0)
	return Color(linear_to_srgb(lr), linear_to_srgb(lg), linear_to_srgb(lb), 1.0)


# --------------------------------------------------------------- the shaders

## The uniforms display_warp.gdshaderinc takes (arrays padded to MAX_PROJ).
## `spin_rad`, `which`, the textures and the mode are the caller's.
static func shader_params(rig: Dictionary) -> Dictionary:
	var p := prep(rig)
	var pos := PackedVector3Array()
	var bx := PackedVector3Array()
	var by := PackedVector3Array()
	var bz := PackedVector3Array()
	var lens := PackedVector4Array()
	for k in MAX_PROJ:
		if k < int(p["n"]):
			pos.append((p["pos"] as Array)[k])
			bx.append((p["bx"] as Array)[k])
			by.append((p["by"] as Array)[k])
			bz.append((p["bz"] as Array)[k])
			lens.append(Vector4(float((p["sx"] as Array)[k]), float((p["sy"] as Array)[k]),
					float((p["oh"] as Array)[k]), float((p["ov"] as Array)[k])))
		else:
			pos.append(Vector3.ZERO)
			bx.append(Vector3.RIGHT)
			by.append(Vector3.UP)
			bz.append(Vector3.BACK)
			lens.append(Vector4(1.0, 1.0, 0.0, 0.0))
	return {
		"count": int(p["n"]), "p_pos": pos, "p_bx": bx, "p_by": by, "p_bz": bz, "p_lens": lens,
		"sphere_centre": p["c"], "sphere_radius": float(p["r"]), "tilt_inv": p["tilt_inv"],
		"ramp": float(p["ramp"]), "graze_cos": float(p["graze"]),
	}


## The size of projector i's preview frame: PREVIEW_W wide at its own aspect
## (384 x 216 for 16:9).
static func preview_size(rig: Dictionary, i: int) -> Vector2i:
	var p := prep(rig)
	if i < 0 or i >= int(p["n"]):
		return Vector2i(PREVIEW_W, 216)
	var a := float(DisplayThrow.lens_of((p["spec"] as Array)[i])["a"])
	return Vector2i(PREVIEW_W, clampi(int(round(float(PREVIEW_W) / maxf(a, 0.1))), 16, 1024))


## The basis of a globe MESH (a SphereMesh: u = lon / 360) that shows the map
## the same way: tilt, then the spin about the leaning axis.
static func globe_basis(rig: Dictionary, spin_deg: float) -> Basis:
	var p := prep(rig)
	return (p["tilt"] as Basis) * Basis(Vector3.UP, deg_to_rad(wrap_deg(spin_deg)))


# --------------------------------------------------------------- test helpers

## A smooth equirect whose colour IS the direction: rgb = 0.5 + 0.4 n. Every
## point of the globe has its own colour, with no seam at the antimeridian and
## none at the poles, so a wrong lat / lon or spin shows as a colour error
## (0.4 x the angle in radians) and filtering cannot hide or fake one.
static func test_equirect(w: int = 256, h: int = 128) -> Image:
	w = maxi(w, 8)
	h = maxi(h, 4)
	var data := PackedByteArray()
	data.resize(w * h * 3)
	for y in h:
		var lat := 90.0 - 180.0 * (float(y) + 0.5) / float(h)
		for x in w:
			var lon := -180.0 + 360.0 * (float(x) + 0.5) / float(w)
			var n := GlobeMath.to_unit(lat, lon)
			var q := (y * w + x) * 3
			data[q] = int(roundf((0.5 + 0.4 * n.x) * 255.0))
			data[q + 1] = int(roundf((0.5 + 0.4 * n.y) * 255.0))
			data[q + 2] = int(roundf((0.5 + 0.4 * n.z) * 255.0))
	return Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)


## How two same-sized images differ, per channel in 0..1: {n, mean, max, lit_a,
## lit_b, both, total}. With `lit_only` the mean / max run over the pixels
## where BOTH are lit (any channel above `floor`); else over every pixel.
static func compare(a: Image, b: Image, lit_only: bool = true, floor_v: float = 0.012) -> Dictionary:
	var da := image_data(a)
	var db := image_data(b)
	var out := {"n": 0, "mean": 1.0, "max": 1.0, "lit_a": 0, "lit_b": 0, "both": 0, "total": 0}
	if int(da["w"]) != int(db["w"]) or int(da["h"]) != int(db["h"]):
		return out
	var pa: PackedByteArray = da["data"]
	var pb: PackedByteArray = db["data"]
	var fl := int(roundf(floor_v * 255.0))
	var total := int(da["w"]) * int(da["h"])
	var n := 0
	var sum := 0.0
	var worst := 0
	var la := 0
	var lb := 0
	var both := 0
	for i in total:
		var q := i * 3
		var a_lit := pa[q] > fl or pa[q + 1] > fl or pa[q + 2] > fl
		var b_lit := pb[q] > fl or pb[q + 1] > fl or pb[q + 2] > fl
		if a_lit:
			la += 1
		if b_lit:
			lb += 1
		if a_lit and b_lit:
			both += 1
		elif lit_only:
			continue
		for ch in 3:
			var d := absi(int(pa[q + ch]) - int(pb[q + ch]))
			sum += float(d)
			worst = maxi(worst, d)
		n += 1
	out["n"] = n
	out["mean"] = sum / float(n * 3) / 255.0 if n > 0 else 1.0
	out["max"] = float(worst) / 255.0 if n > 0 else 1.0
	out["lit_a"] = la
	out["lit_b"] = lb
	out["both"] = both
	out["total"] = total
	return out
