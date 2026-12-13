class_name CameraLens
extends RefCounted

## The lens of a real camera (F-052, plans/REAL_CAMERA_MATCH_PLAN.md §1.1-1.4).
##
## PURE: no autoloads, no nodes. The maths is float64 scalars and
## PackedFloat64Array. The Vector2 / Vector3 wrappers at the bottom are
## conveniences pinned at float32 tolerance and are never used internally.
##
## FRAMES. World: +X east, +Y up, -Z north. Camera (Godot): forward -Z,
## right +X, up +Y. Lens (OpenCV): x = X, y = -Y, z = -Z (forward +Z, y down);
## everything inside this class runs in the lens frame so OpenCV coefficients
## drop in unchanged. `project_cam` / `unproject` take and give the Godot
## camera frame.
##
## PIXELS. Origin top-left, u right, v down, integer coordinates are pixel
## CENTRES (OpenCV): the image centre is ((w-1)/2, (h-1)/2). The image's
## outer edge is at -0.5 and w-0.5. Square pixels, skew 0.
##
## THE CURVE. With theta = atan2(hypot(x, y), z) (valid past 90 degrees; it
## equals OpenCV's atan(r) for z > 0):
##   D(theta) = (1-F)*tan(theta) + F*theta*(1 + k1 t^2 + k2 t^4 + k3 t^6 + k4 t^8)
##   (u, v)   = (cx, cy) + f * D(theta) * (x, y) / hypot(x, y)
## F = 0 is an exact pinhole (k ignored), F = 1 is OpenCV's fisheye (Kannala-
## Brandt) model, F = 1 with k = 0 is equidistant. F is the "Fish-eye" slider.
## `max_theta()` is the first theta where D' <= 0 (scanned, then bisected;
## capped at pi * 0.999, and just under 90 degrees while F < 1 because the
## tan part has no far side). `project_*` fails (ok = 0) beyond it.

const THETA_CAP := PI * 0.999
## Just short of 90 degrees: the tan term of a blend (F < 1) is rectilinear.
const PINHOLE_EDGE := PI * 0.5 - 1.0e-6
const NEWTON_MAX_ITER := 20
const NEWTON_TOL := 1.0e-12
const LUT_N := 1024
const SCAN_STEP := 1.0e-3

var w: int = 1920
var h: int = 1080
var f: float = 1000.0
var cx: float = 959.5
var cy: float = 539.5
var fisheye: float = 0.0
var k: PackedFloat64Array = PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var near: float = 0.1
var far: float = 40000.0

# Caches keyed on the values they were built from (the fields above are
# public, so nothing can be told when one changes).
var _mt_sig: PackedFloat64Array = PackedFloat64Array()
var _mt: float = 0.0
var _d_mt: float = 0.0
var _lut_sig: PackedFloat64Array = PackedFloat64Array()
var _lut: PackedFloat32Array = PackedFloat32Array()
var _lut_rd_max_v: float = 0.0


## A lens centred in a w x h image.
static func make(w_px: int, h_px: int, f_px: float, fisheye_amount: float = 0.0,
		k_in: Array = [0.0, 0.0, 0.0, 0.0]) -> CameraLens:
	var l := CameraLens.new()
	l.w = w_px
	l.h = h_px
	l.f = f_px
	l.cx = (float(w_px) - 1.0) * 0.5
	l.cy = (float(h_px) - 1.0) * 0.5
	l.fisheye = fisheye_amount
	for i in 4:
		l.k[i] = float(k_in[i]) if i < k_in.size() else 0.0
	return l


## From the flat dict `to_dict` writes (w, h, f_px, cx, cy, fisheye, k, near_m,
## far_m). No clamping: RealCameraRecord.from_dict does that.
static func from_dict(d: Dictionary) -> CameraLens:
	var l := CameraLens.new()
	l.w = int(d.get("w", 1920))
	l.h = int(d.get("h", 1080))
	l.f = float(d.get("f_px", 1000.0))
	l.cx = float(d.get("cx", (float(l.w) - 1.0) * 0.5))
	l.cy = float(d.get("cy", (float(l.h) - 1.0) * 0.5))
	l.fisheye = float(d.get("fisheye", 0.0))
	var ks = d.get("k", [])
	if ks is Array or ks is PackedFloat64Array:
		for i in 4:
			l.k[i] = float(ks[i]) if i < ks.size() else 0.0
	l.near = float(d.get("near_m", 0.1))
	l.far = float(d.get("far_m", 40000.0))
	return l


func to_dict() -> Dictionary:
	return {
		"w": w, "h": h, "f_px": f, "cx": cx, "cy": cy, "fisheye": fisheye,
		"k": [k[0], k[1], k[2], k[3]], "near_m": near, "far_m": far,
	}


func is_pinhole() -> bool:
	return fisheye <= 0.0


# -- The curve ---------------------------------------------------------------------

## Normalised image radius of a ray theta radians off the axis.
func D(theta: float) -> float:
	var out := 0.0
	if fisheye < 1.0:
		out = (1.0 - fisheye) * tan(theta)
	if fisheye > 0.0:
		var t2 := theta * theta
		out += fisheye * theta * (1.0 + t2 * (k[0] + t2 * (k[1] + t2 * (k[2] + t2 * k[3]))))
	return out


## dD/dtheta.
func dD(theta: float) -> float:
	var out := 0.0
	if fisheye < 1.0:
		var c := cos(theta)
		out = (1.0 - fisheye) / (c * c)
	if fisheye > 0.0:
		var t2 := theta * theta
		out += fisheye * (1.0 + t2 * (3.0 * k[0] + t2 * (5.0 * k[1] + t2 * (7.0 * k[2] + t2 * 9.0 * k[3]))))
	return out


func _curve_sig() -> PackedFloat64Array:
	return PackedFloat64Array([fisheye, k[0], k[1], k[2], k[3]])


## First theta where D' <= 0 (scanned, then bisected), capped. Cached.
func max_theta() -> float:
	var sig := _curve_sig()
	if sig == _mt_sig:
		return _mt
	var hi := THETA_CAP if fisheye >= 1.0 else PINHOLE_EDGE
	var found := hi
	var prev := 0.0
	var t := SCAN_STEP
	while t < hi:
		if dD(t) <= 0.0:
			var lo := prev
			var up := t
			for _i in 80:
				var mid := 0.5 * (lo + up)
				if dD(mid) <= 0.0:
					up = mid
				else:
					lo = mid
			found = 0.5 * (lo + up)
			break
		prev = t
		t += SCAN_STEP
	_mt = found
	_d_mt = D(found)
	_mt_sig = sig
	return _mt


## The largest normalised radius the curve can give (D at max_theta).
func rd_limit() -> float:
	max_theta()
	return _d_mt


## theta for a normalised radius: Newton inside a bisection bracket
## [0, max_theta], at most 20 iterations, tolerance 1e-12. NAN beyond rd_limit.
## `guess` (> 0) warm-starts the search, as the LUT build does.
func theta_of_rd(rd: float, guess: float = -1.0) -> float:
	if rd <= 0.0:
		return 0.0
	var top := max_theta()
	if rd > _d_mt:
		return NAN
	var lo := 0.0
	var hi := top
	var t := guess
	if t <= 0.0:
		t = atan(rd) if fisheye < 0.5 else rd
	t = clampf(t, 0.0, top)
	# While F < 1 the curve carries a tan pole at 90 degrees, and plain Newton on
	# D(t) - rd crawls toward a root near it (the step halves per iteration). Newton
	# on cos(t) * (D(t) - rd) has the same root and the same sign inside [0, 90)
	# degrees but no pole, so it converges in a handful of steps.
	var tamed := fisheye < 1.0
	for _i in NEWTON_MAX_ITER:
		var q := D(t) - rd
		var err := q
		var d := dD(t)
		if tamed:
			var c := cos(t)
			err = c * q
			d = c * d - sin(t) * q
		if err > 0.0:
			hi = t
		else:
			lo = t
		var nt := 0.5 * (lo + hi)
		if d > 1.0e-300:
			nt = t - err / d
		if absf(nt - t) < NEWTON_TOL:
			return nt
		if nt < lo or nt > hi:
			nt = 0.5 * (lo + hi)
		t = nt
	return t


# -- Projection --------------------------------------------------------------------

## OpenCV-frame point -> [u, v, ok]. ok is 0 (u, v NAN) beyond max_theta.
func project_cv(x: float, y: float, z: float) -> PackedFloat64Array:
	var r := sqrt(x * x + y * y)
	if r == 0.0 and z == 0.0:
		return PackedFloat64Array([NAN, NAN, 0.0])
	var theta := atan2(r, z)
	if theta > max_theta():
		return PackedFloat64Array([NAN, NAN, 0.0])
	if r < 1.0e-300:
		return PackedFloat64Array([cx, cy, 1.0])
	if is_pinhole():
		return PackedFloat64Array([cx + f * x / z, cy + f * y / z, 1.0])
	var s := f * D(theta) / r
	return PackedFloat64Array([cx + s * x, cy + s * y, 1.0])


## Godot-camera-frame point (forward -Z, y up) -> [u, v, ok].
func project_cam(x: float, y: float, z: float) -> PackedFloat64Array:
	return project_cv(x, -y, -z)


## Pixel -> unit ray in the Godot camera frame: [x, y, z, ok].
func unproject(u: float, v: float) -> PackedFloat64Array:
	var dx := (u - cx) / f
	var dy := (v - cy) / f
	var rd := sqrt(dx * dx + dy * dy)
	var bad := PackedFloat64Array([NAN, NAN, NAN, 0.0])
	if rd == 0.0:
		return PackedFloat64Array([0.0, 0.0, -1.0, 1.0])
	var theta := theta_of_rd(rd)
	if is_nan(theta):
		return bad
	var s := sin(theta) / rd
	# OpenCV (x, y, z) -> Godot camera (x, -y, -z)
	return PackedFloat64Array([s * dx, -s * dy, -cos(theta), 1.0])


## Normalised radius of a pixel.
func rd_of_px(u: float, v: float) -> float:
	var dx := u - cx
	var dy := v - cy
	return sqrt(dx * dx + dy * dy) / f


# -- Image extent ------------------------------------------------------------------

## Largest normalised radius over the four corners of the image (pixel edges).
func corner_rd() -> float:
	var best := 0.0
	for u in [-0.5, float(w) - 0.5]:
		for v in [-0.5, float(h) - 0.5]:
			best = maxf(best, rd_of_px(u, v))
	return best


## Angle of the farthest image corner, NAN when it lies past the monotonic limit.
func corner_theta() -> float:
	return theta_of_rd(corner_rd())


## True while every image corner can be unprojected (D is still increasing there).
func corners_in_range() -> bool:
	return corner_rd() <= rd_limit()


func _signed_theta(dpx: float) -> float:
	var rd := minf(absf(dpx) / f, rd_limit())
	var t := theta_of_rd(rd)
	return t if dpx >= 0.0 else -t


## Horizontal field of view along the principal row, edge to edge, degrees.
func hfov_deg() -> float:
	return rad_to_deg(_signed_theta(float(w) - 0.5 - cx) - _signed_theta(-0.5 - cx))


## Vertical field of view along the principal column, edge to edge, degrees.
func vfov_deg() -> float:
	return rad_to_deg(_signed_theta(float(h) - 0.5 - cy) - _signed_theta(-0.5 - cy))


## The same lens at another output size. null when the aspect differs by more
## than 0.5 %. The principal point keeps its place on the sensor
## ((c + 0.5) scales, because pixel centres sit half a pixel in).
func scaled(w2: int, h2: int) -> CameraLens:
	if w2 <= 0 or h2 <= 0 or w <= 0 or h <= 0:
		return null
	var aspect_1 := float(w) / float(h)
	var aspect_2 := float(w2) / float(h2)
	if absf(aspect_2 / aspect_1 - 1.0) > 0.005:
		return null
	var sx := float(w2) / float(w)
	var sy := float(h2) / float(h)
	var o := CameraLens.new()
	o.w = w2
	o.h = h2
	o.f = f * sx
	o.cx = (cx + 0.5) * sx - 0.5
	o.cy = (cy + 0.5) * sy - 0.5
	o.fisheye = fisheye
	o.k = k.duplicate()
	o.near = near
	o.far = far
	return o


## Pinhole fast path (F = 0): the Camera3D frustum for KEEP_WIDTH, where `size`
## is the near-plane WIDTH (the WindowWall contract). The offset moves the
## frustum WINDOW; the optical axis stays at x = 0, so a principal point right
## of centre (shift_x > 0) is a window moved LEFT, and below centre (shift_y > 0)
## a window moved UP: offset = near * (-shift_x / f, +shift_y / f), where
## shift = c - (size - 1) / 2. (The plan text had both signs the other way round;
## the selftest inverts Godot's own projection and pins these.)
func frustum_for_pinhole(near_m: float) -> Dictionary:
	return {
		"size": near_m * float(w) / f,
		"offset": Vector2(
			-near_m * (cx - (float(w) - 1.0) * 0.5) / f,
			near_m * (cy - (float(h) - 1.0) * 0.5) / f),
	}


# -- LUT (the shader mirror) ---------------------------------------------------------

## r_d at the far end of the LUT: the image corner, or the monotonic limit.
func lut_rd_max() -> float:
	return minf(corner_rd(), rd_limit())


## 1024 samples (n) of theta by r_d, r_d from 0 to lut_rd_max(). This is the
## FORMAT_RF texture the shader samples linearly instead of running Newton.
func lut(n: int = LUT_N) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	var rd_max := lut_rd_max()
	var prev := 0.0
	for i in n:
		var rd := rd_max * float(i) / float(n - 1)
		var t := theta_of_rd(rd, prev)
		if is_nan(t):
			t = max_theta()
		out[i] = t
		prev = t
	return out


func _lut_signature() -> PackedFloat64Array:
	return PackedFloat64Array([float(w), float(h), f, cx, cy, fisheye, k[0], k[1], k[2], k[3]])


func _ensure_lut() -> void:
	var sig := _lut_signature()
	if sig == _lut_sig and not _lut.is_empty():
		return
	_lut = lut(LUT_N)
	_lut_rd_max_v = lut_rd_max()
	_lut_sig = sig


## theta for a normalised radius through the LUT (linear interpolation).
func theta_lut(rd: float) -> float:
	_ensure_lut()
	if rd <= 0.0 or _lut_rd_max_v <= 0.0:
		return 0.0
	var x := minf(rd / _lut_rd_max_v, 1.0) * float(LUT_N - 1)
	var i := mini(int(x), LUT_N - 2)
	var fr := x - float(i)
	return float(_lut[i]) * (1.0 - fr) + float(_lut[i + 1]) * fr


## Overscan pixel for an output pixel, EXACT (Newton). `plan` is a
## RealCamOverscan.plan dict. The overscan image is a pinhole of focal f_o
## centred on the lens axis, size wo x ho.
func remap_px_exact(u: float, v: float, plan: Dictionary) -> PackedFloat64Array:
	var dx := (u - cx) / f
	var dy := (v - cy) / f
	var rd := sqrt(dx * dx + dy * dy)
	var theta := theta_of_rd(rd)
	if is_nan(theta):
		return PackedFloat64Array([NAN, NAN])
	return _overscan_of(theta, dx, dy, rd, plan)


## The CPU mirror of the remap shader: the LUT path.
func remap_px(u: float, v: float, plan: Dictionary) -> Vector2:
	var dx := (u - cx) / f
	var dy := (v - cy) / f
	var rd := sqrt(dx * dx + dy * dy)
	var r := _overscan_of(theta_lut(rd), dx, dy, rd, plan)
	return Vector2(r[0], r[1])


func _overscan_of(theta: float, dx: float, dy: float, rd: float, plan: Dictionary) -> PackedFloat64Array:
	var f_o := float(plan["f_o"])
	var mx := (float(plan["wo"]) - 1.0) * 0.5
	var my := (float(plan["ho"]) - 1.0) * 0.5
	if rd < 1.0e-300:
		return PackedFloat64Array([mx, my])
	if theta >= PI * 0.5 - 1.0e-9:
		return PackedFloat64Array([NAN, NAN])
	var tn := tan(theta) / rd
	return PackedFloat64Array([mx + f_o * tn * dx, my + f_o * tn * dy])


# -- KB bake -------------------------------------------------------------------------

## Pure KB coefficients (F = 1) that best match this lens over [0, theta_max]:
## D(theta)/theta - 1 is linear in k, so this is a least-squares fit solved in
## closed form (normal equations on a dense theta grid, in t = theta/theta_max
## for conditioning). Returns {k: PackedFloat64Array(4), max_err_px}.
static func bake_to_kb(lens: CameraLens, theta_max: float) -> Dictionary:
	var tm := minf(theta_max, lens.max_theta())
	if tm <= 0.0:
		return {"k": PackedFloat64Array([0.0, 0.0, 0.0, 0.0]), "max_err_px": 0.0}
	var n := 512
	var a := []
	for i in 4:
		a.append([0.0, 0.0, 0.0, 0.0, 0.0])
	for s in range(1, n + 1):
		var t := float(s) / float(n)
		var theta := tm * t
		var g := lens.D(theta) / theta - 1.0
		var basis := [t * t, pow(t, 4.0), pow(t, 6.0), pow(t, 8.0)]
		for i in 4:
			for j in 4:
				a[i][j] += basis[i] * basis[j]
			a[i][4] += basis[i] * g
	var coef := _solve4(a)
	var kk := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
	for i in 4:
		kk[i] = coef[i] / pow(tm, 2.0 * float(i + 1))
	var fit := CameraLens.new()
	fit.f = lens.f
	fit.fisheye = 1.0
	fit.k = kk
	var worst := 0.0
	for s in range(1, 1001):
		var theta := tm * float(s) / 1000.0
		worst = maxf(worst, absf(lens.f * (fit.D(theta) - lens.D(theta))))
	return {"k": kk, "max_err_px": worst}


## Gauss-Jordan on a 4 x 5 augmented matrix (partial pivoting).
static func _solve4(a: Array) -> PackedFloat64Array:
	for c in 4:
		var piv := c
		for r in range(c + 1, 4):
			if absf(a[r][c]) > absf(a[piv][c]):
				piv = r
		var tmp = a[c]
		a[c] = a[piv]
		a[piv] = tmp
		var d: float = a[c][c]
		if absf(d) < 1.0e-300:
			continue
		for j in range(c, 5):
			a[c][j] /= d
		for r in 4:
			if r == c:
				continue
			var m: float = a[r][c]
			if m == 0.0:
				continue
			for j in range(c, 5):
				a[r][j] -= m * a[c][j]
	var out := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
	for i in 4:
		out[i] = a[i][4]
	return out


# -- Vector wrappers (float32; convenience only) ---------------------------------------

## Godot-camera-frame point -> pixel. Vector2(NAN, NAN) when not projectable.
func project_v(p: Vector3) -> Vector2:
	var r := project_cam(p.x, p.y, p.z)
	return Vector2(r[0], r[1])


## Pixel -> unit ray in the Godot camera frame. Vector3.ZERO when not valid.
func unproject_v(p: Vector2) -> Vector3:
	var r := unproject(p.x, p.y)
	if r[3] < 0.5:
		return Vector3.ZERO
	return Vector3(r[0], r[1], r[2])
