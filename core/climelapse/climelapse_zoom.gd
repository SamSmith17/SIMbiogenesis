class_name ClimelapseZoom
extends RefCounted

## The video export's opening shot: from the whole Earth down to the video's
## first camera pose, as one unbroken move. Pure maths, no nodes (selftested);
## ClimelapseZoomStage draws it.
##
## The camera homes on the pose the video starts from. Its distance D from
## that pose shrinks by about the same share every moment (a logarithmic
## zoom), eased at both ends, and reaches exactly 0 at rest, so the first frame
## of the timelapse is the last frame of the zoom. High up it looks straight
## down with north at the top; lower it turns to the shot's own heading, leans
## over behind it, and over the last kilometre or two turns to look the way the
## shot looks.
##
## Two pictures share that one camera: the globe, and the world in 3D. The
## world fades in over the globe once it fills the frame.
##
## Frames: local metres are the world's (X east, Y up, -Z north). The globe's
## are GlobeMath's (Earth radius 1). Pin the tangent frame at the end pose's
## own latitude and longitude.

const EARTH_RADIUS_M := GlobeMath.EARTH_RADIUS_KM * 1000.0
## Where the shot starts: the whole Earth in a 40 degree lens.
const START_DIST_M := 2.45 * EARTH_RADIUS_M
const START_FOV := 40.0
## D = LOG_H_M * (exp(l) - 1): a logarithmic zoom far out, a straight
## slow-down over the last few tens of metres.
const LOG_H_M := 40.0
## The share of the zoom spent speeding up and slowing down.
const EASE_IN := 0.16
const EASE_OUT := 0.36
## The turn from looking at the spot to looking the shot's way.
const VIEW_TURN_M := 1500.0
## The lean is finished this far out, so the last stretch is a straight line.
const LEAN_DONE_M := 320.0
const MIN_APPROACH_EL := 25.0
const MAX_APPROACH_EL := 82.0
## The last stretch, cut where a way in that is not clear is judged (metres out).
const APPROACH_LEGS := [1.2, 6.0, 12.0, 20.0, 32.0, 50.0, 80.0, 130.0, 260.0]

const DEFAULT_SECONDS := 14.0
const MIN_SECONDS := 5.0
const MAX_SECONDS := 60.0

const ARRIVE_DAY := "day"
const ARRIVE_SET := "set"
## "In daylight": the sun at least this high at the range's start keeps that
## start; otherwise the first later moment with the sun at DAY_ALT_DEG.
const DAY_OK_ALT_DEG := 12.0
const DAY_ALT_DEG := 20.0
const DAY_SEARCH_H := 48.0
const DAY_STEP_H := 0.25
## The clock runs up to the video's speed over the end of the zoom instead of
## jumping to it: at most this long, and at most this much clock time.
const RUN_UP_S := 2.0
const RUN_UP_MAX_H := 0.75
## An analemma that starts in the dark: the clock glides there after landing.
const GLIDE_S := 2.0


# --- options ------------------------------------------------------------------

static func is_on(o: Dictionary) -> bool:
	return bool(o.get("zoom_in", false)) and str(o.get("real_camera_id", "")).is_empty()


static func frames(o: Dictionary) -> int:
	if not is_on(o):
		return 0
	return maxi(2, int(round(clampf(float(o.get("zoom_seconds", DEFAULT_SECONDS)), MIN_SECONDS, MAX_SECONDS)
		* float(maxi(int(o.get("fps", 30)), 1)))))


static func seconds(o: Dictionary) -> float:
	return float(frames(o)) / float(maxi(int(o.get("fps", 30)), 1))


## The instant the zoom arrives at, for a video that would start at `h`.
## `sun_alt` is Callable(abs_h) -> the sun's altitude in degrees.
static func arrival_for(h: float, mode: String, hour: float, sun_alt: Callable) -> float:
	if mode == ARRIVE_SET:
		var day := floorf(h / 24.0) * 24.0
		var t := day + clampf(hour, 0.0, 23.999)
		while t < h - 1e-4:
			t += 24.0
		return t
	if not sun_alt.is_valid() or float(sun_alt.call(h)) >= DAY_OK_ALT_DEG:
		return h
	# The first moment the sun stands at DAY_ALT_DEG; where it never gets there
	# (a high-latitude winter), its highest moment in the next day.
	var best := h
	var best_alt := -INF
	var n := int(round(DAY_SEARCH_H / DAY_STEP_H))
	for i in range(1, n + 1):
		var t := h + float(i) * DAY_STEP_H
		var a := float(sun_alt.call(t))
		if a >= DAY_ALT_DEG:
			return t
		if t - h <= 24.0 and a > best_alt:
			best_alt = a
			best = t
	return best


## The options as they will be filmed. A timelapse keeps its length and its
## range moves to start at the arrival; an analemma keeps its range (its time
## of day is its own) and the stage glides there. Resolving twice changes nothing.
static func resolve(opts: Dictionary, sun_alt: Callable) -> Dictionary:
	var o := opts.duplicate()
	if not is_on(o) or int(o.get("analemma", 0)) > 0:
		return o
	var a := float(o.get("start_abs", 0.0))
	var t := arrival_for(a, str(o.get("zoom_arrive", ARRIVE_DAY)), float(o.get("zoom_hour", 12.0)), sun_alt)
	if absf(t - a) > 1e-6:
		o["end_abs"] = float(o.get("end_abs", a)) + (t - a)
		o["start_abs"] = t
	return o


## Hours the clock still has to run before the video's first instant, with
## `left_s` seconds of zoom to go, for a video running `rate` hours a second.
static func run_up_h(left_s: float, rate: float) -> float:
	if rate <= 0.0 or left_s <= 0.0:
		return 0.0
	var span := minf(RUN_UP_S, 2.0 * RUN_UP_MAX_H / rate)
	var s := minf(left_s, span)
	return rate * (s - s * s / (2.0 * span))


# --- the path -----------------------------------------------------------------

## 0..1 -> 0..1 with no speed at either end and none of the jerk of a straight
## speed ramp.
static func eased(t: float) -> float:
	var x := clampf(t, 0.0, 1.0)
	var peak := 1.0 / (1.0 - 0.5 * (EASE_IN + EASE_OUT))
	if x < EASE_IN:
		var u := x / EASE_IN
		return peak * EASE_IN * (u * u * u - 0.5 * u * u * u * u)
	if x <= 1.0 - EASE_OUT:
		return peak * (0.5 * EASE_IN + (x - EASE_IN))
	var w := (1.0 - x) / EASE_OUT
	return 1.0 - peak * EASE_OUT * (w * w * w - 0.5 * w * w * w * w)


## Metres still to go at eased progress e.
static func distance_at(e: float, start_m: float = START_DIST_M) -> float:
	return LOG_H_M * (exp(log(1.0 + start_m / LOG_H_M) * (1.0 - clampf(e, 0.0, 1.0))) - 1.0)


static func _log_d(d: float) -> float:
	return log(1.0 + maxf(d, 0.0) / LOG_H_M)


static func _smoother(x: float) -> float:
	var u := clampf(x, 0.0, 1.0)
	return u * u * u * (u * (u * 6.0 - 15.0) + 10.0)


## 1 at `near_m` and closer, 0 at `far_m` and beyond, even in log distance.
static func near_weight(d: float, near_m: float, far_m: float) -> float:
	return 1.0 - _smoother((_log_d(d) - _log_d(near_m)) / maxf(_log_d(far_m) - _log_d(near_m), 1e-6))


## The heading a camera looks along, degrees clockwise from north. A camera
## looking straight down or up has the heading its top edge points to.
static func heading_of(b: Basis) -> float:
	var f := -b.z
	if absf(f.y) > 0.995:
		f = b.y if f.y < 0.0 else -b.y
	return rad_to_deg(atan2(f.x, -f.z))


## The camera that looks at a point from `el_deg` above it, heading
## `heading_deg`. Never degenerate: straight down keeps its heading.
static func orbit_basis(heading_deg: float, el_deg: float) -> Basis:
	var h := deg_to_rad(heading_deg)
	var e := deg_to_rad(el_deg)
	var fwd := Vector3(sin(h), 0.0, -cos(h))
	var back := Vector3.UP * sin(e) - fwd * cos(e)
	var up := fwd * sin(e) + Vector3.UP * cos(e)
	return Basis(up.cross(back).normalized(), up, back)


## How far from the spot the world starts showing over the globe, and where the
## globe is gone: {start, end}. The world starts once its map (`half_m` from the
## spot to the nearest edge) fills the frame. Closer than ~2 km the globe's own
## 32-bit positions would shake.
static func blend_range(half_m: float, aspect: float, fov_deg: float = START_FOV) -> Dictionary:
	var half_w := tan(deg_to_rad(fov_deg) * 0.5) * maxf(aspect, 1.0) * 1.12
	var start := clampf(0.92 * half_m / half_w, 4500.0, 40000.0)
	return {"start": start, "end": clampf(start * 0.22, 2300.0, start * 0.55)}


## The path to an end pose. `opts`: half_m (to the map's nearest edge), aspect,
## approach {el, heading} (choose_approach).
static func make_path(end_xf: Transform3D, end_fov: float, opts: Dictionary = {}) -> Dictionary:
	var br := blend_range(float(opts.get("half_m", 15000.0)), float(opts.get("aspect", 16.0 / 9.0)))
	var ap: Dictionary = opts.get("approach", {})
	var basis := end_xf.basis.orthonormalized()
	return {
		"pos": end_xf.origin,
		"basis": basis,
		"fov": end_fov,
		"el": float(ap.get("el", default_elevation(basis))),
		"heading": float(ap.get("heading", heading_of(basis))),
		"blend_start": float(br["start"]),
		"blend_end": float(br["end"]),
		"start_m": float(opts.get("start_m", START_DIST_M)),
	}


static func default_elevation(b: Basis) -> float:
	# b.z points back from the view: behind and above what the shot looks at.
	return clampf(rad_to_deg(asin(clampf(b.z.y, -1.0, 1.0))), MIN_APPROACH_EL, MAX_APPROACH_EL)


## Elevation over the spot and heading at distance d.
static func _orbit_at(path: Dictionary, d: float) -> Vector2:
	var lean_from := maxf(float(path["blend_end"]) * 1.5, LEAN_DONE_M * 3.0)
	var el := lerpf(90.0, float(path["el"]), near_weight(d, LEAN_DONE_M, lean_from))
	# North up from space; turned to the shot's heading by the time it leans.
	var turn := wrapf(float(path["heading"]), -180.0, 180.0)
	return Vector2(el, turn * near_weight(d, lean_from, 2.5e6))


## The camera with `d` metres to go: {pos (local metres), basis, fov, dist,
## back (unit vector from the spot to the camera)}.
static func pose_at_distance(path: Dictionary, d: float) -> Dictionary:
	var end_pos: Vector3 = path["pos"]
	var end_basis: Basis = path["basis"]
	if d <= 1e-4:
		return {"pos": end_pos, "basis": end_basis, "fov": float(path["fov"]), "dist": 0.0, "back": end_basis.z}
	var o := _orbit_at(path, d)
	var b := orbit_basis(o.y, o.x)
	var w := near_weight(d, 0.0, VIEW_TURN_M)
	var view := b
	if w > 0.0:
		view = Basis(b.get_rotation_quaternion().slerp(end_basis.get_rotation_quaternion(), w))
	return {
		"pos": end_pos + b.z * d,
		"basis": view,
		"fov": lerpf(START_FOV, float(path["fov"]), near_weight(d, 0.0, 30000.0)),
		"dist": d,
		"back": b.z,
	}


## The camera at time t (0..1) of the zoom.
static func pose_at(path: Dictionary, t: float) -> Dictionary:
	if t >= 1.0:
		return pose_at_distance(path, 0.0)
	return pose_at_distance(path, distance_at(eased(t), float(path["start_m"])))


## How much of the world shows over the globe: 0 = globe only, 1 = world only.
static func world_weight(path: Dictionary, d: float) -> float:
	var a := log(float(path["blend_start"]))
	var b := log(float(path["blend_end"]))
	var u := clampf((a - log(maxf(d, 1.0))) / (a - b), 0.0, 1.0)
	return u * u * (3.0 - 2.0 * u)


## The same camera on the globe. `above_m` is the end pose's height over the
## globe's ground there.
static func globe_transform(pose: Dictionary, lat: float, lon: float, above_m: float = 0.0) -> Transform3D:
	var up := GlobeMath.to_unit(lat, lon)
	var fr := Basis(GlobeMath.east_at(lon), up, -GlobeMath.north_at(lat, lon))
	var back: Vector3 = fr * (pose["back"] as Vector3)
	return Transform3D(fr * (pose["basis"] as Basis),
		up + up * (above_m / EARTH_RADIUS_M) + back * (float(pose["dist"]) / EARTH_RADIUS_M))


# --- the way in ---------------------------------------------------------------

## The last few hundred metres come in along a straight line. Pick one that
## clears the ground and goes through nothing: as near as possible to straight
## behind the shot. `ground` = Callable(x, z) -> y; `blocked` = Callable(from,
## to) -> bool (trees, roofs, props). Returns {el, heading, clear}.
static func choose_approach(end_xf: Transform3D, ground: Callable, blocked: Callable) -> Dictionary:
	var basis := end_xf.basis.orthonormalized()
	var el0 := default_elevation(basis)
	var h0 := heading_of(basis)
	var cands: Array = []
	var el := el0
	while el <= MAX_APPROACH_EL + 0.01:
		for off in [0.0, 25.0, -25.0, 50.0, -50.0, 80.0, -80.0, 120.0, -120.0, 160.0, -160.0]:
			cands.append([(el - el0) / 11.0 + absf(float(off)) / 35.0, el, h0 + float(off)])
		el += 8.0
	cands.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var p := end_xf.origin
	var h_end := 1.7
	if ground.is_valid():
		h_end = maxf(p.y - float(ground.call(p.x, p.z)), 0.0)
	var fallback := {}
	var best_cost := INF
	for c: Array in cands:
		var back := orbit_basis(float(c[2]), float(c[1])).z
		if not _clears_ground(p, back, h_end, ground):
			continue
		# How much of the last stretch goes through something, the part nearest
		# the shot counting most: it is the slowest and fills the frame.
		var through := 0.0
		if blocked.is_valid() and bool(blocked.call(p + back * 260.0, p + back * 1.2)):
			for i in range(1, APPROACH_LEGS.size()):
				var near := float(APPROACH_LEGS[i - 1])
				if bool(blocked.call(p + back * float(APPROACH_LEGS[i]), p + back * near)):
					through += 1.0 + 3.0 / (1.0 + near / 12.0)
		if through <= 0.0:
			return {"el": float(c[1]), "heading": float(c[2]), "clear": true}
		var cost := through * 4.0 + float(c[0])
		if cost < best_cost:
			best_cost = cost
			fallback = {"el": float(c[1]), "heading": float(c[2]), "clear": false}
	if not fallback.is_empty():
		return fallback
	return {"el": MAX_APPROACH_EL, "heading": h0, "clear": false}


static func _clears_ground(p: Vector3, back: Vector3, h_end: float, ground: Callable) -> bool:
	if not ground.is_valid():
		return true
	for d: float in [3.0, 7.0, 15.0, 30.0, 60.0, 110.0, 200.0, 350.0, 600.0, 1000.0]:
		var q := p + back * d
		var g := float(ground.call(q.x, q.z))
		if is_finite(g) and q.y - g < minf(h_end * 0.6 + 0.07 * d, 25.0):
			return false
	return true
