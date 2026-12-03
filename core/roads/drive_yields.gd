class_name DriveYields
extends RefCounted

## A vehicle stopping for people in its way, kept so the drive stays a pure
## function of the clock (F-041 P7). Pure.
##
## A drive's record (arrival / departure) carries `yields`: [[s_stop, from_h,
## to_h], …] in route order, and `yield_horizon_h`, the last hour anything
## was recorded. VehicleDrive.plan brings the vehicle to a stop at arc length
## s_stop and holds it there to_h − from_h hours. DriveYieldRecorder writes
## them while the clock runs forward past the horizon; a scrub back or a
## replay only reads them, so a drive plays the same every time.
##
## A stop never starts inside the creep into or out of the spot (people
## there step aside) and never lasts past MAX_HOLD_H (they make way).

const STANDOFF_M := 2.5
const LOOK_M := 6.0
const MIN_LOOK_M := 8.0
## Half the corridor's width beyond the vehicle's own half width.
const SIDE_MARGIN_M := 0.5
## People step aside after this long.
const MAX_HOLD_H := 60.0 / 3600.0
## A stop is a full stop: the vehicle stands at least this long.
const MIN_HOLD_S := 2.0
## No stop within this of either end (the creep into the spot, the pull out).
const END_CLEAR_M := 20.0


## How far ahead to look at speed v: the stopping distance, a standoff and a
## little more, never under MIN_LOOK_M.
static func look_ahead_m(v: float, decel: float, half_len: float = 0.0) -> float:
	return maxf(MIN_LOOK_M, v * v / (2.0 * maxf(decel, 0.1)) + STANDOFF_M + LOOK_M) + half_len


## The first obstacle in the corridor ahead: the arc length it stands at, or
## -1. pts / s: the plan's samples and their arc lengths; obstacles: Array of
## Vector2; half_w: half the corridor's width.
static func first_block(pts: PackedVector2Array, s: PackedFloat64Array, s_now: float,
		look_m: float, half_w: float, obstacles: Array) -> float:
	if pts.size() < 2 or obstacles.is_empty():
		return -1.0
	var i0 := _index_at(s, s_now)
	var best := INF
	var i := i0
	while i < pts.size() - 1 and s[i] <= s_now + look_m:
		var a := pts[i]
		var b := pts[i + 1]
		var ab := b - a
		var L2 := maxf(ab.length_squared(), 1e-9)
		for o in obstacles:
			var p: Vector2 = o
			var t := clampf((p - a).dot(ab) / L2, 0.0, 1.0)
			if (a + ab * t).distance_to(p) > half_w:
				continue
			var so := s[i] + (s[i + 1] - s[i]) * t
			if so >= s_now - 0.5 and so <= s_now + look_m and so < best:
				best = so
		i += 1
	return best if best < INF else -1.0


static func _index_at(s: PackedFloat64Array, v: float) -> int:
	var lo := 0
	var hi := s.size() - 1
	if hi < 1 or v <= s[0]:
		return 0
	while hi - lo > 1:
		var m := (lo + hi) >> 1
		if s[m] <= v:
			lo = m
		else:
			hi = m
	return lo


## Where the vehicle at (s_now, v_now) stops for an obstacle at s_block:
## its front (half_len ahead of its middle, which is what s measures)
## STANDOFF_M short of it, but no sooner than it can brake to.
static func stop_s(s_now: float, v_now: float, s_block: float, decel: float,
		half_len: float = 0.0) -> float:
	var brake := v_now * v_now / (2.0 * maxf(decel, 0.1))
	return maxf(s_now + brake, s_block - STANDOFF_M - half_len)


## Whether a stop at s may be recorded on a route of this length (not in the
## creep at either end, not behind an earlier stop).
static func may_stop(yields: Array, s: float, total_m: float, out_bound: bool) -> bool:
	if s < END_CLEAR_M or s > total_m - END_CLEAR_M:
		return false
	if not yields.is_empty():
		var last: Array = yields[yields.size() - 1]
		if s <= float(last[0]) + 0.5:
			return false
	return true


## A new stop at s, reached at from_h and held `hold_h` to begin with (long
## enough for the next look to find it still standing there).
static func add(yields: Array, s: float, from_h: float, hold_h: float = 0.0) -> Array:
	var out := yields.duplicate(true)
	out.append([snappedf(s, 0.01), from_h, from_h + maxf(hold_h, 0.0)])
	return out


## The last stop held on to `until_h` (never past MAX_HOLD_H, never shorter
## than it was).
static func extend_last(yields: Array, until_h: float) -> Array:
	if yields.is_empty():
		return yields
	var out := yields.duplicate(true)
	var last: Array = out[out.size() - 1]
	var from_h := float(last[1])
	last[2] = clampf(until_h, float(last[2]), from_h + MAX_HOLD_H)
	out[out.size() - 1] = last
	return out


## A hold may be picked up this long after it ended (the recorder looks
## twice a second): the vehicle has rolled a few centimetres at most.
const HOLD_SLACK_H := 1.0 / 3600.0


## Whether the last stop may still grow at `now_h` (the vehicle is standing
## at it, or has only just set off, and the hold has not run out).
static func holding(yields: Array, now_h: float) -> bool:
	if yields.is_empty():
		return false
	var last: Array = yields[yields.size() - 1]
	return now_h >= float(last[1]) and now_h <= float(last[2]) + HOLD_SLACK_H \
		and float(last[2]) < float(last[1]) + MAX_HOLD_H


## The yields cleaned: sorted, finite, holds not negative.
static func clean(raw: Variant) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	for y in raw as Array:
		if not (y is Array) or (y as Array).size() < 3:
			continue
		var s := float(y[0])
		var a := float(y[1])
		var b := float(y[2])
		if is_nan(s) or is_nan(a) or is_nan(b) or is_inf(s) or is_inf(a) or is_inf(b):
			continue
		out.append([s, a, maxf(a, b)])
	out.sort_custom(func(p: Array, q: Array) -> bool: return float(p[0]) < float(q[0]))
	return out
