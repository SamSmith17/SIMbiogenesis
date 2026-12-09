class_name StormBase
extends RefCounted
## The dark BASE of a storm in the sky (F-048): the low, heavy ceiling a supercell's wall cloud and
## tornado hang from, and the ceiling behind a squall line's leading edge. Pure: a FOOTPRINT on
## the ground (world metres, east / south) from the storm record and the clock, so it travels with
## the storm and scrubs. Look only: nothing in the simulation reads it.
##
## CloudSkyDriver publishes the nearest one as three shader globals (to_globals); the sky draws
## it (cl_storm_base in core/env/sky_clouds.gdshaderinc, which mirrors inside_m / rain_at and the
## constants below: the storm-base selftest block in storm_event_selftest parses them).
##
## Shapes:
##   ROUND  a supercell: an ellipse ahead of the vortex along its motion (the wall cloud under its
##          rear, the tower over its middle), with a round rain core ahead and to the left of the
##          motion (right in the south), where StormEvent puts the forward-flank rain.
##   LINE   a squall line: from just ahead of the bowed gust front back LINE_DEPTH_M, as long as
##          the line; the rain from the front back LINE_RAIN_M.
## Every size is an ESTIMATE of the general picture.

const SHAPE_ROUND := 0
const SHAPE_LINE := 1

const BASE_M := 1000.0              # over the ground (the storm cells' own base, TornadoLook.BASE_M)
const ROUND_ALONG_M := 11000.0       # half the footprint along the motion
const ROUND_ACROSS_M := 9000.0      # half of it across
const ROUND_AHEAD_M := 3000.0       # its middle is this far ahead of the storm's centre
const ROUND_RAIN_R_M := 5000.0
const LINE_DEPTH_M := 45000.0
const LINE_LEAD_M := 1000.0         # the base starts this far ahead of the gust front
const LINE_RAIN_M := 24000.0
const LINE_BOW := 0.25              # StormEvent.SQ_BOW
const REAR_SOFT := 0.3              # a line's rear edge fades over 1 / this of the edge's width
const EDGE_M := 2500.0              # the edge fades over this
const REACH_M := 90000.0            # further than this from the viewer it is not published


## The footprint of a storm record at an instant, {} when it has none (kind, not active).
## {shape, x, z (the middle; a line: the front's middle), ux, uz (unit, its motion), along_m,
##  across_m (half sizes; a line: depth, half length), base_m, strength 0..1, rain_x, rain_z,
##  rain_r_m (a line: the rain's depth)}.
static func footprint(ev: Dictionary, abs_h: float) -> Dictionary:
	var kd := str(ev.get("kind", ""))
	if kd != "tornado" and kd != "squall_line":
		return {}
	var st := StormEvent.state_at(ev, abs_h)
	if not bool(st.get("active", false)):
		return {}
	var k := float(st["strength"])
	if k <= 0.001:
		return {}
	var vel: Vector2 = st["vel"]
	var dir := vel.normalized() if vel.length() > 0.01 else Vector2(1.0, 0.0)
	var cen := Vector2(float(st["x"]), float(st["z"]))
	if kd == "squall_line":
		return line_fp(cen, dir, float(ev.get("radius_m", 100000.0)), k)
	return round_fp(cen, dir, bool(ev.get("south", false)), k)


## A supercell's footprint from its centre (the vortex's track), its motion (a unit vector) and
## its strength.
static func round_fp(cen: Vector2, dir: Vector2, south: bool, k: float) -> Dictionary:
	var right := Vector2(-dir.y, dir.x)
	var side := StormEvent.TOR_RAIN_LEFT_M if south else -StormEvent.TOR_RAIN_LEFT_M
	var mid := cen + dir * ROUND_AHEAD_M + right * (side * 0.35)
	var rain := cen + dir * StormEvent.TOR_RAIN_AHEAD_M + right * side
	return {"shape": SHAPE_ROUND, "x": mid.x, "z": mid.y, "ux": dir.x, "uz": dir.y,
		"along_m": ROUND_ALONG_M, "across_m": ROUND_ACROSS_M, "base_m": BASE_M,
		"strength": k, "rain_x": rain.x, "rain_z": rain.y, "rain_r_m": ROUND_RAIN_R_M}


## A squall line's, from the middle of its gust front, its motion and half its length.
static func line_fp(cen: Vector2, dir: Vector2, half_m: float, k: float) -> Dictionary:
	return {"shape": SHAPE_LINE, "x": cen.x, "z": cen.y, "ux": dir.x, "uz": dir.y,
		"along_m": LINE_DEPTH_M, "across_m": half_m, "base_m": BASE_M,
		"strength": k, "rain_x": cen.x, "rain_z": cen.y, "rain_r_m": LINE_RAIN_M}


## How far inside the footprint a point is, metres (negative outside; the smooth shape, without
## the ragged edge the sky adds).
static func inside_m(fp: Dictionary, x: float, z: float) -> float:
	if fp.is_empty():
		return -INF
	var d := Vector2(x - float(fp["x"]), z - float(fp["z"]))
	var u := Vector2(float(fp["ux"]), float(fp["uz"]))
	var s := d.dot(u)
	var c := d.dot(Vector2(-u.y, u.x))
	var ha := float(fp["along_m"])
	var hc := float(fp["across_m"])
	if int(fp["shape"]) == SHAPE_ROUND:
		return (1.0 - Vector2(s / ha, c / hc).length()) * minf(ha, hc)
	var uu := c / hc
	var b := -LINE_BOW * hc * uu * uu - s
	return minf(minf(b + LINE_LEAD_M, (ha - b) * REAR_SOFT), (1.0 - absf(uu)) * hc * 0.5)


## How much of the base stands over a point, 0..1 (the smooth shape x its strength).
static func cover_at(fp: Dictionary, x: float, z: float) -> float:
	if fp.is_empty():
		return 0.0
	return smoothstep(0.0, EDGE_M, inside_m(fp, x, z)) * float(fp["strength"])


## The rain under it at a point, 0..1.
static func rain_at(fp: Dictionary, x: float, z: float) -> float:
	if fp.is_empty():
		return 0.0
	var rr := float(fp["rain_r_m"])
	if int(fp["shape"]) == SHAPE_ROUND:
		var d := Vector2(x - float(fp["rain_x"]), z - float(fp["rain_z"])).length()
		return 1.0 - smoothstep(0.45 * rr, rr, d)
	var dd := Vector2(x - float(fp["x"]), z - float(fp["z"]))
	var u := Vector2(float(fp["ux"]), float(fp["uz"]))
	var hc := float(fp["across_m"])
	var uu := dd.dot(Vector2(-u.y, u.x)) / hc
	var b := -LINE_BOW * hc * uu * uu - dd.dot(u)
	return smoothstep(500.0, 2500.0, b) * (1.0 - smoothstep(0.6 * rr, rr, b)) * (1.0 - smoothstep(0.85, 1.0, absf(uu)))


## The one to draw of several storms: the footprint whose edge is nearest `at` (deepest inside
## first), {} when none is within REACH_M.
static func pick(events: Array, abs_h: float, at: Vector2) -> Dictionary:
	var best := {}
	var best_d := -REACH_M
	for ev: Variant in events:
		if not (ev is Dictionary):
			continue
		var fp := footprint(ev as Dictionary, abs_h)
		if fp.is_empty():
			continue
		var d := inside_m(fp, at.x, at.y)
		if d > best_d:
			best_d = d
			best = fp
	return best


## The three shader globals: storm_base_a (x, z, ux, uz), storm_base_b (along m, across m, base
## over the ground m, strength), storm_base_c (rain x, z, rain size m, shape). {} -> all zero.
static func to_globals(fp: Dictionary) -> Array:
	if fp.is_empty():
		return [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]
	return [
		Vector4(float(fp["x"]), float(fp["z"]), float(fp["ux"]), float(fp["uz"])),
		Vector4(float(fp["along_m"]), float(fp["across_m"]), float(fp["base_m"]), clampf(float(fp["strength"]), 0.0, 1.0)),
		Vector4(float(fp["rain_x"]), float(fp["rain_z"]), float(fp["rain_r_m"]), float(int(fp["shape"]))),
	]
