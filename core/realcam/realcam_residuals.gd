class_name RealCamResiduals
extends RefCounted

## The residual kinds of the real camera solver (F-052 slice 4, plan §1.7).
## PURE and static, float64 scalars throughout. Slices 5 and 6 only ADD kinds
## here (body, skyline); the solver's parameter vector does not change.
##
## eval(kind, item, state) -> PackedFloat64Array, in image PIXELS (prior: in
## sigmas). EMPTY means "cannot be evaluated at this state" (behind the camera,
## past the lens, a ray that misses the ground, a stubbed kind): the solver
## excludes the item at the start and refuses a step that makes it empty.
##
## state = {
##   R: PackedFloat64Array(9)  world -> camera rotation, row-major (camera = Godot
##                             frame: forward -Z, right +X, up +Y)
##   C: PackedFloat64Array(3)  camera centre, site metres
##   lens: CameraLens          f, cx, cy, fisheye, k are read (never max_theta(),
##                             which rescans per curve change; the solver checks
##                             the corners once per step instead)
##   params: PackedFloat64Array(13)  the solver's vector (for priors)
##   sun_az_by_frame: Dictionary     frame (int or its string) -> sun azimuth deg
##   water_level_y: float            site y of the water (NAN: no dip)
## }
##
## KINDS
##   point    item {u: [u, v], X: [x, y, z]}: project(R·(X − C)) − u, 2 values.
##   horizon  item {u}: (asin(d.y) + dip) · f, d = the world ray of u. 1 value.
##            dip = sqrt(2 h (1 − κ) / R_e), h = C.y − water_level_y.
##   shadow   item {base, tip, ground_y, frame}: both rays meet the plane
##            y = ground_y (sampled ONCE at the click, carried by the item);
##            sin(az(S − B) − (sun_az + 180°)) · |tip − base| px. 1 value.
##   prior    item {param, value, sigma}: (params[param] − value) / sigma.
##   body     slice 5, a sun or moon at INFINITY, item {u: [u, v], body: "sun" | "moon", t,
##            weight?}: project(R · s(t)) − u, 2 values. s(t) is the body's unit WORLD
##            direction (RealCamSky.body_dir64: SolarPosition / LunarPosition, float64), the
##            camera position plays no part. The time is
##            t + state.clock_base_s + params[12]: `t` is the frame's unix time WITHOUT the
##            record's clock_offset_s (so an accepted offset does not shift the item),
##            clock_base_s is that offset, params[12] the solver's extra clock_offset_s.
##            Needs state.lat / state.lon (degrees; the site's, from the facts). Empty with no
##            site, no time, a body behind the camera or past the lens. state.body_cache (an
##            optional Dictionary) memoises the direction by body and time.
##   skyline  slice 6 (distance-transform chamfer) item {d: [x, y, z]}, a unit WORLD
##            direction of the sim's far skyline; state.sky_pyr (RealCamSkyline.
##            dt_pyramid) and state.sky_level pick the real frame's distance
##            transform. r = DT_level(project(R·d)), bilinear, in image px, faded to
##            0 over SKY_FADE_PX inside the picture's border (0 outside it); the
##            camera position is NOT used (directions are at > 2 km). 1 value,
##            Cauchy loss. Empty with no pyramid, no direction, a direction
##            behind the camera or past the lens.

const POINT := "point"
const HORIZON := "horizon"
const SHADOW := "shadow"
const PRIOR := "prior"
const BODY := "body"
const SKYLINE := "skyline"
const KINDS := [POINT, HORIZON, SHADOW, PRIOR, BODY, SKYLINE]

## Base weight of a kind in the cost (multiplies the IRLS weight).
const WEIGHT := {POINT: 1.0, HORIZON: 1.0, SHADOW: 0.5, PRIOR: 1.0, BODY: 1.0, SKYLINE: 1.0}
## The robust loss of a kind: "huber", "cauchy" or "" (plain least squares).
const LOSS := {POINT: "huber", HORIZON: "huber", SHADOW: "huber", PRIOR: "", BODY: "huber", SKYLINE: "cauchy"}

const REFRACTION_K := 0.13
const EARTH_R_M := 6371000.0
const THETA_CAP := PI * 0.999
const PINHOLE_EDGE := PI * 0.5 - 1.0e-6
const NEWTON_MAX_ITER := 30
const NEWTON_TOL := 1.0e-13
const SCAN_STEP := 0.02
## The skyline residual fades to zero this many px inside the picture's border.
const SKY_FADE_PX := 12.0


static func eval(kind: String, item: Dictionary, state: Dictionary) -> PackedFloat64Array:
	match kind:
		POINT:
			return _point(item, state)
		HORIZON:
			return _horizon(item, state)
		SHADOW:
			return _shadow(item, state)
		PRIOR:
			return _prior(item, state)
		BODY:
			return _body(item, state)
		SKYLINE:
			return _skyline(item, state)
	return PackedFloat64Array()


## Horizon dip below level (rad) for an eye h metres above the water.
static func dip(h: float) -> float:
	if not (h > 0.0):
		return 0.0
	return sqrt(2.0 * h * (1.0 - REFRACTION_K) / EARTH_R_M)


# -- Lens maths (CameraLens's curve, without its max_theta scan) -------------------------

## Godot camera-frame point -> [u, v, ok]. Agrees with CameraLens.project_cam
## wherever that is ok (pinned in the selftest).
static func project_cam(lens: CameraLens, x: float, y: float, z: float) -> PackedFloat64Array:
	var xc := x
	var yc := -y
	var zc := -z
	var r := sqrt(xc * xc + yc * yc)
	if r == 0.0 and zc == 0.0:
		return PackedFloat64Array([NAN, NAN, 0.0])
	var theta := atan2(r, zc)
	var cap := THETA_CAP if lens.fisheye >= 1.0 else PINHOLE_EDGE
	if theta > cap:
		return PackedFloat64Array([NAN, NAN, 0.0])
	if r < 1.0e-300:
		return PackedFloat64Array([lens.cx, lens.cy, 1.0])
	if lens.fisheye <= 0.0:
		return PackedFloat64Array([lens.cx + lens.f * xc / zc, lens.cy + lens.f * yc / zc, 1.0])
	var s := lens.f * lens.D(theta) / r
	return PackedFloat64Array([lens.cx + s * xc, lens.cy + s * yc, 1.0])


## Pixel -> unit ray in the Godot camera frame [x, y, z, ok].
static func unproject(lens: CameraLens, u: float, v: float) -> PackedFloat64Array:
	var dx := (u - lens.cx) / lens.f
	var dy := (v - lens.cy) / lens.f
	var rd := sqrt(dx * dx + dy * dy)
	if rd == 0.0:
		return PackedFloat64Array([0.0, 0.0, -1.0, 1.0])
	var theta := theta_of_rd(lens, rd)
	if is_nan(theta):
		return PackedFloat64Array([NAN, NAN, NAN, 0.0])
	var s := sin(theta) / rd
	return PackedFloat64Array([s * dx, -s * dy, -cos(theta), 1.0])


## theta with D(theta) = rd: Newton inside a sign bracket [0, cap]. NAN when the
## curve never reaches rd below the cap.
static func theta_of_rd(lens: CameraLens, rd: float) -> float:
	if rd <= 0.0:
		return 0.0
	var hi := THETA_CAP if lens.fisheye >= 1.0 else PINHOLE_EDGE
	var lo := 0.0
	if lens.fisheye > 0.0 and (lens.k[0] < 0.0 or lens.k[1] < 0.0 or lens.k[2] < 0.0 or lens.k[3] < 0.0):
		# A negative term can turn D back down: bracket the FIRST crossing.
		var t0 := 0.0
		var found := false
		while t0 < hi:
			var t1 := minf(t0 + SCAN_STEP, hi)
			if lens.dD(t1) <= 0.0:
				return NAN
			if lens.D(t1) >= rd:
				lo = t0
				hi = t1
				found = true
				break
			t0 = t1
		if not found:
			return NAN
	elif lens.D(hi) < rd:
		return NAN
	var t := atan(rd) if lens.fisheye < 0.5 else rd
	t = clampf(t, lo, hi)
	var tamed := lens.fisheye < 1.0
	for _i in NEWTON_MAX_ITER:
		var q := lens.D(t) - rd
		var err := q
		var d := lens.dD(t)
		if tamed:
			var c := cos(t)
			err = c * q
			d = c * d - sin(t) * q
		if q > 0.0:
			hi = t
		else:
			lo = t
		var nt := 0.5 * (lo + hi)
		if d > 1.0e-300:
			nt = t - err / d
		if nt < lo or nt > hi:
			nt = 0.5 * (lo + hi)
		if absf(nt - t) < NEWTON_TOL:
			return nt
		t = nt
	return t


## World direction (unit) of pixel (u, v) at this state: [x, y, z, ok].
static func world_ray(state: Dictionary, u: float, v: float) -> PackedFloat64Array:
	var c := unproject(state["lens"] as CameraLens, u, v)
	if c[3] < 0.5:
		return c
	var w := RealCamLinalg.mat3_apply_t(state["R"] as PackedFloat64Array, c[0], c[1], c[2])
	return PackedFloat64Array([w[0], w[1], w[2], 1.0])


## A world point -> [u, v, ok] at this state.
static func project_world(state: Dictionary, x: float, y: float, z: float) -> PackedFloat64Array:
	var cc: PackedFloat64Array = state["C"]
	var p := RealCamLinalg.mat3_apply(state["R"] as PackedFloat64Array, x - cc[0], y - cc[1], z - cc[2])
	return project_cam(state["lens"] as CameraLens, p[0], p[1], p[2])


## Where pixel (u, v) meets the plane y = ground_y: [x, y, z, ok].
static func ground_point(state: Dictionary, u: float, v: float, ground_y: float) -> PackedFloat64Array:
	var bad := PackedFloat64Array([NAN, NAN, NAN, 0.0])
	var d := world_ray(state, u, v)
	if d[3] < 0.5 or d[1] > -1.0e-9:
		return bad
	var cc: PackedFloat64Array = state["C"]
	var t := (ground_y - cc[1]) / d[1]
	if not (t > 0.0) or not is_finite(t):
		return bad
	return PackedFloat64Array([cc[0] + t * d[0], ground_y, cc[2] + t * d[2], 1.0])


## Compass azimuth (deg, 0 = north, 90 = east) of a horizontal displacement.
static func azimuth_deg(dx: float, dz: float) -> float:
	return fposmod(rad_to_deg(atan2(dx, -dz)), 360.0)


static func sun_az(state: Dictionary, frame: int) -> float:
	var t: Dictionary = state.get("sun_az_by_frame", {})
	if t.has(frame):
		return float(t[frame])
	if t.has(str(frame)):
		return float(t[str(frame)])
	return NAN


# -- Kinds ------------------------------------------------------------------------------

static func _v2(a) -> PackedFloat64Array:
	if (a is Array or a is PackedFloat64Array or a is PackedFloat32Array) and a.size() >= 2:
		return PackedFloat64Array([float(a[0]), float(a[1])])
	if a is Vector2:
		return PackedFloat64Array([float(a.x), float(a.y)])
	return PackedFloat64Array()


static func _point(item: Dictionary, state: Dictionary) -> PackedFloat64Array:
	var u := _v2(item.get("u"))
	var xw = item.get("X")
	if u.is_empty() or not ((xw is Array or xw is PackedFloat64Array) and xw.size() >= 3):
		return PackedFloat64Array()
	var cc: PackedFloat64Array = state["C"]
	var p := RealCamLinalg.mat3_apply(state["R"] as PackedFloat64Array,
		float(xw[0]) - cc[0], float(xw[1]) - cc[1], float(xw[2]) - cc[2])
	if p[2] >= 0.0:
		return PackedFloat64Array()  # at or behind the camera plane
	var q := project_cam(state["lens"] as CameraLens, p[0], p[1], p[2])
	if q[2] < 0.5:
		return PackedFloat64Array()
	return PackedFloat64Array([q[0] - u[0], q[1] - u[1]])


## The solver's clock parameter (RealCamSolver.I_CLOCK; not referenced by name so this
## file does not depend on the solver).
const CLOCK_PARAM := 12
const BODY_CACHE_MAX := 4096


## The unit world direction of a body item at this state's time: [x, y, z], empty when
## the site or the time is missing.
static func body_world_dir(item: Dictionary, state: Dictionary) -> PackedFloat64Array:
	var lat := float(state.get("lat", NAN))
	var lon := float(state.get("lon", NAN))
	var t := float(item.get("t", NAN))
	if not is_finite(lat) or not is_finite(lon) or not is_finite(t):
		return PackedFloat64Array()
	t += float(state.get("clock_base_s", 0.0))
	var p: PackedFloat64Array = state.get("params", PackedFloat64Array())
	if p.size() > CLOCK_PARAM:
		t += p[CLOCK_PARAM]
	var body := str(item.get("body", RealCamSky.SUN))
	var cache = state.get("body_cache")
	var key := ""
	if cache is Dictionary:
		key = "%s|%.5f" % [body, t]
		if (cache as Dictionary).has(key):
			return (cache as Dictionary)[key]
	var dir := RealCamSky.body_dir64(body, lat, lon, t)
	if cache is Dictionary:
		if (cache as Dictionary).size() >= BODY_CACHE_MAX:
			(cache as Dictionary).clear()
		(cache as Dictionary)[key] = dir
	return dir


static func _body(item: Dictionary, state: Dictionary) -> PackedFloat64Array:
	var u := _v2(item.get("u"))
	if u.is_empty():
		return PackedFloat64Array()
	var s := body_world_dir(item, state)
	if s.is_empty():
		return PackedFloat64Array()
	var p := RealCamLinalg.mat3_apply(state["R"] as PackedFloat64Array, s[0], s[1], s[2])
	if p[2] >= 0.0:
		return PackedFloat64Array()  # at or behind the camera plane
	var q := project_cam(state["lens"] as CameraLens, p[0], p[1], p[2])
	if q[2] < 0.5:
		return PackedFloat64Array()
	return PackedFloat64Array([q[0] - u[0], q[1] - u[1]])


static func _horizon(item: Dictionary, state: Dictionary) -> PackedFloat64Array:
	var u := _v2(item.get("u"))
	if u.is_empty():
		return PackedFloat64Array()
	var d := world_ray(state, u[0], u[1])
	if d[3] < 0.5:
		return PackedFloat64Array()
	var cc: PackedFloat64Array = state["C"]
	var wl := float(state.get("water_level_y", NAN))
	var dp := dip(cc[1] - wl) if is_finite(wl) else 0.0
	var lens: CameraLens = state["lens"]
	return PackedFloat64Array([(asin(clampf(d[1], -1.0, 1.0)) + dp) * lens.f])


static func _shadow(item: Dictionary, state: Dictionary) -> PackedFloat64Array:
	var b := _v2(item.get("base"))
	var s := _v2(item.get("tip"))
	var gy := float(item.get("ground_y", NAN))
	var az_sun := sun_az(state, int(item.get("frame", 0)))
	if b.is_empty() or s.is_empty() or not is_finite(gy) or is_nan(az_sun):
		return PackedFloat64Array()
	var pb := ground_point(state, b[0], b[1], gy)
	var ps := ground_point(state, s[0], s[1], gy)
	if pb[3] < 0.5 or ps[3] < 0.5:
		return PackedFloat64Array()
	var dx := ps[0] - pb[0]
	var dz := ps[2] - pb[2]
	if dx * dx + dz * dz < 1.0e-12:
		return PackedFloat64Array()
	var az := atan2(dx, -dz)
	var want := deg_to_rad(az_sun) + PI
	var len_px := sqrt((s[0] - b[0]) * (s[0] - b[0]) + (s[1] - b[1]) * (s[1] - b[1]))
	return PackedFloat64Array([sin(az - want) * len_px])


static func _skyline(item: Dictionary, state: Dictionary) -> PackedFloat64Array:
	var pyr = state.get("sky_pyr")
	if not (pyr is Dictionary) or (pyr as Dictionary).is_empty():
		return PackedFloat64Array()
	var d = item.get("d")
	if not (d is PackedFloat64Array or d is Array or d is PackedFloat32Array) or d.size() < 3:
		return PackedFloat64Array()
	var p := RealCamLinalg.mat3_apply(state["R"] as PackedFloat64Array, float(d[0]), float(d[1]), float(d[2]))
	if p[2] >= 0.0:
		return PackedFloat64Array()  # at or behind the camera plane
	var q := project_cam(state["lens"] as CameraLens, p[0], p[1], p[2])
	if q[2] < 0.5:
		return PackedFloat64Array()
	# A direction near or past the picture's border has no counterpart in the real
	# frame: its residual fades to zero over SKY_FADE_PX inside the border (smooth,
	# so no step in the cost, and no pull towards leaving or entering the picture).
	var lens := state["lens"] as CameraLens
	var edge := minf(minf(q[0] + 0.5, float(lens.w) - 0.5 - q[0]), minf(q[1] + 0.5, float(lens.h) - 0.5 - q[1]))
	if edge <= 0.0:
		return PackedFloat64Array([0.0])
	var fade := smoothstep(0.0, SKY_FADE_PX, edge)
	return PackedFloat64Array([fade * RealCamSkyline.sample_dt(pyr, int(state.get("sky_level", 0)), q[0], q[1])])


static func _prior(item: Dictionary, state: Dictionary) -> PackedFloat64Array:
	var i := int(item.get("param", -1))
	var p: PackedFloat64Array = state.get("params", PackedFloat64Array())
	var sg := float(item.get("sigma", 0.0))
	if i < 0 or i >= p.size() or not (sg > 0.0):
		return PackedFloat64Array()
	return PackedFloat64Array([(p[i] - float(item.get("value", 0.0))) / sg])


## The shadow's display fan: image points of the PREDICTED shadow tip (the sun's
## direction + 180°, laid from the base at the clicked length) at want − spread,
## want and want + spread. Empty when the shadow cannot be evaluated.
static func shadow_fan(item: Dictionary, state: Dictionary, spread_deg: float = 3.0) -> Array:
	var b := _v2(item.get("base"))
	var s := _v2(item.get("tip"))
	var gy := float(item.get("ground_y", NAN))
	var az_sun := sun_az(state, int(item.get("frame", 0)))
	if b.is_empty() or s.is_empty() or not is_finite(gy) or is_nan(az_sun):
		return []
	var pb := ground_point(state, b[0], b[1], gy)
	var ps := ground_point(state, s[0], s[1], gy)
	if pb[3] < 0.5 or ps[3] < 0.5:
		return []
	var l := sqrt((ps[0] - pb[0]) * (ps[0] - pb[0]) + (ps[2] - pb[2]) * (ps[2] - pb[2]))
	var out: Array = []
	for k in [-1.0, 0.0, 1.0]:
		var a := deg_to_rad(az_sun + 180.0 + k * spread_deg)
		var q := project_world(state, pb[0] + l * sin(a), gy, pb[2] - l * cos(a))
		if q[2] < 0.5:
			return []
		out.append([q[0], q[1]])
	return out
