class_name ArrivalCamera
extends RefCounted

## The arrival camera (F-041 P9): one continuous shot of the convoy coming in.
##  - CHASE: low behind the lead vehicle, a little to the road's side, looking
##    past it down the road;
##  - CRANE: over the last CRANE_M of the lead's route the camera rises and
##    pulls back to a high three-quarter view of where the convoy stops (the
##    kerb drop-off in a city, the parking spot on a site);
##  - SETTLE: it holds there, drifting slowly round the stop, while the rest of
##    the convoy pulls up and the cargo door opens;
##  - OUTRO: it glides to the player's own camera, then the claim is popped.
##
## The framing is a pure function (`frame`) of the lead's pose and how far it
## still has to drive, so the shot scrubs with the clock. Only the heading's
## smoothing, the settle's hold and the outro run on real seconds.
##
## Vehicle poses come from VehicleDrive.pose_of. Heights come from the drive
## runtime's own prop node; the ground is asked once for the stop and a few
## times a second under the eye, never per frame.

const PHASE_CHASE := "chase"
const PHASE_CRANE := "crane"
const PHASE_SETTLE := "settle"
const PHASE_OUTRO := "outro"
const PHASE_DONE := "done"

# The chase rig, in metres off the lead vehicle.
const CHASE_BACK_M := 11.0
const CHASE_SIDE_M := 2.4
const CHASE_UP_M := 3.2
const CHASE_AHEAD_M := 7.0
const CHASE_AIM_UP_M := 1.5
const CHASE_FOV := 58.0

## The crane starts this many route metres before the lead's stop.
const CRANE_M := 45.0
## Extra height at the middle of the crane (it rises, then eases down).
const CRANE_ARC_M := 2.0

# The settle rig, in metres off the stop.
const SETTLE_BACK_M := 17.0
const SETTLE_SIDE_M := 6.0
const SETTLE_UP_M := 9.5
const SETTLE_AIM_UP_M := 1.2
const SETTLE_FOV := 46.0
const DRIFT_DEG_S := 1.2
const DRIFT_MAX_DEG := 28.0

## Real seconds held after the last vehicle is here.
const SETTLE_HOLD_S := 6.0
## Real seconds in the settle at most, however late the others are.
const SETTLE_MAX_S := 30.0
const OUTRO_S := 1.6
const YAW_TAU_S := 0.6
## Stops this close to the lead's stop share the settle's focus.
const FOCUS_REACH_M := 40.0
## The eye is kept this far over the ground under it.
const EYE_CLEAR_M := 1.4
const FLOOR_POLL_S := 0.25

## While the camera follows, the clock runs no faster than this multiple of
## real time (a clock claim, dropped the moment the player changes speed). The
## opening runs at 60x, where the whole drive would pass in a second. 0 = never
## touch the clock.
const FILM_SPEED_X := 4.0


# --- pure framing -------------------------------------------------------------------

static func forward(yaw: float) -> Vector3:
	return Vector3(-sin(yaw), 0.0, -cos(yaw))


static func right_of(yaw: float) -> Vector3:
	return Vector3(cos(yaw), 0.0, -sin(yaw))


## How far into the crane the lead is: 0 until CRANE_M before its stop, 1 at it.
static func crane_k(rem_m: float) -> float:
	if is_nan(rem_m) or rem_m >= CRANE_M:
		return 0.0
	return smoothstep(0.0, 1.0, 1.0 - maxf(rem_m, 0.0) / CRANE_M)


## The chase view of a vehicle at `pos` heading `yaw`. side: +1 = to its
## right, -1 = to its left (the road's side where traffic keeps right).
static func chase_rig(pos: Vector3, yaw: float, side: float) -> Dictionary:
	var f := forward(yaw)
	var r := right_of(yaw)
	return {"eye": pos - f * CHASE_BACK_M + r * (CHASE_SIDE_M * side) + Vector3.UP * CHASE_UP_M,
		"target": pos + f * CHASE_AHEAD_M + Vector3.UP * CHASE_AIM_UP_M}


## The settle view of the stop at `focus`, reached heading `yaw`; `drift_rad`
## turns the eye about the stop.
static func settle_rig(focus: Vector3, yaw: float, side: float, drift_rad: float = 0.0, pick: Dictionary = {}) -> Dictionary:
	var back := float(pick.get("back", SETTLE_BACK_M))
	var up := float(pick.get("up", SETTLE_UP_M))
	var off := -forward(yaw) * back + right_of(yaw) * (SETTLE_SIDE_M * side)
	off = off.rotated(Vector3.UP, float(pick.get("turn", 0.0)))
	off = off.rotated(Vector3.UP, drift_rad * side * float(pick.get("drift", 1.0)))
	return {"eye": focus + off + Vector3.UP * up, "target": focus + Vector3.UP * SETTLE_AIM_UP_M}


## Candidate settle placements, best first: the plain rig, then turned round
## the stop, pulled in and lifted. A city street is a canyon, so the plain
## rig 17 m back is often inside the next building.
const SETTLE_TURNS_DEG := [0.0, 35.0, -35.0, 70.0, -70.0, 110.0, -110.0, 180.0]
const SETTLE_BACKS_M := [SETTLE_BACK_M, 12.0, 8.0]
const SETTLE_UPS_M := [SETTLE_UP_M, 14.0, 20.0, 30.0]


## The first settle placement whose eye sees the stop. clear_fn(eye, target)
## -> bool: nothing stands between them. -> {turn, back, up, drift (+1 / -1 /
## 0: the way the drift may go and stay clear)}; the plain rig if none clears.
static func choose_settle(focus: Vector3, yaw: float, side: float, clear_fn: Callable) -> Dictionary:
	var full := deg_to_rad(DRIFT_MAX_DEG)
	for up in SETTLE_UPS_M:
		for back in SETTLE_BACKS_M:
			for tdeg in SETTLE_TURNS_DEG:
				var pick := {"turn": deg_to_rad(float(tdeg)), "back": float(back), "up": float(up), "drift": 1.0}
				var s0 := settle_rig(focus, yaw, side, 0.0, pick)
				if not bool(clear_fn.call(s0["eye"], s0["target"])):
					continue
				for dsign in [1.0, -1.0]:
					pick["drift"] = dsign
					var s1 := settle_rig(focus, yaw, side, full, pick)
					if bool(clear_fn.call(s1["eye"], s1["target"])):
						return pick
				pick["drift"] = 0.0
				return pick
	return {"turn": 0.0, "back": SETTLE_BACK_M, "up": SETTLE_UP_M, "drift": 1.0}


## The settle's drift after `settle_s` seconds (eases to DRIFT_MAX_DEG).
static func drift_rad(settle_s: float) -> float:
	var lim := deg_to_rad(DRIFT_MAX_DEG)
	return lim * (1.0 - exp(-maxf(settle_s, 0.0) * deg_to_rad(DRIFT_DEG_S) / lim))


## The shot at one instant. ctx: pos (Vector3, the lead), heading (rad, the
## lead's smoothed yaw), rem_m (route metres to its stop; INF = no stop: a
## departure), stopped (the lead is at its stop), focus (Vector3), stop_yaw,
## side (+1 / -1), settle_s (seconds in the settle).
## -> {phase, eye, target, fov, k}.
static func frame(ctx: Dictionary) -> Dictionary:
	var side := float(ctx.get("side", -1.0))
	var focus: Vector3 = ctx.get("focus", Vector3.ZERO)
	var stop_yaw := float(ctx.get("stop_yaw", 0.0))
	var pick: Dictionary = ctx.get("pick", {})
	if bool(ctx.get("stopped", false)):
		var s := settle_rig(focus, stop_yaw, side, drift_rad(float(ctx.get("settle_s", 0.0))), pick)
		return {"phase": PHASE_SETTLE, "eye": s["eye"], "target": s["target"], "fov": SETTLE_FOV, "k": 1.0}
	var c := chase_rig(ctx.get("pos", Vector3.ZERO), float(ctx.get("heading", 0.0)), side)
	var k := crane_k(float(ctx.get("rem_m", INF)))
	if k <= 0.0:
		return {"phase": PHASE_CHASE, "eye": c["eye"], "target": c["target"], "fov": CHASE_FOV, "k": 0.0}
	var s0 := settle_rig(focus, stop_yaw, side, 0.0, pick)
	var eye: Vector3 = (c["eye"] as Vector3).lerp(s0["eye"], k) + Vector3.UP * (CRANE_ARC_M * sin(k * PI))
	return {"phase": PHASE_CRANE, "eye": eye, "target": (c["target"] as Vector3).lerp(s0["target"], k),
		"fov": lerpf(CHASE_FOV, SETTLE_FOV, k), "k": k}


## The camera transform that looks from `eye` at `target`.
static func look(eye: Vector3, target: Vector3) -> Transform3D:
	var d := target - eye
	if d.length_squared() < 1e-6:
		d = Vector3.FORWARD
	# Straight down has no "up": lean the look a touch.
	if absf(d.normalized().y) > 0.999:
		d += Vector3(0.0, 0.0, -0.02) * d.length()
	return Transform3D(Basis.looking_at(d, Vector3.UP), eye)


## Whether the settle is over: `settle_s` seconds in it, `all_here_s` seconds
## since the last vehicle was here (< 0: some are still on their way).
static func settle_over(settle_s: float, all_here_s: float) -> bool:
	return settle_s >= SETTLE_MAX_S or all_here_s >= SETTLE_HOLD_S


## The outro: from the shot's last view to the player's camera, u in 0..1.
static func outro(from: Transform3D, from_fov: float, to: Transform3D, to_fov: float, u: float) -> Dictionary:
	var e := smoothstep(0.0, 1.0, clampf(u, 0.0, 1.0))
	var q := from.basis.get_rotation_quaternion().slerp(to.basis.get_rotation_quaternion(), e)
	return {"xf": Transform3D(Basis(q), from.origin.lerp(to.origin, e)), "fov": lerpf(from_fov, to_fov, e)}


## Where and when a vehicle's arrival stops for the crew: its kerb drop-off
## when it has one, else its spot. {pos: Vector2, yaw (rad), s (route m),
## here_h}.
static func stop_of(rec: Dictionary) -> Dictionary:
	var a: Variant = rec.get("arrival")
	var park := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	var park_yaw := deg_to_rad(float(rec.get("yaw", 0.0)))
	if not (a is Dictionary) or (a as Dictionary).is_empty():
		return {"pos": park, "yaw": park_yaw, "s": 0.0, "here_h": -INF}
	var arr: Dictionary = a
	var w := VehicleDrive.dropoff_window(arr)
	if w.size() == 2:
		var p := VehicleDrive.pose_at(arr, w[0])
		if str(p.get("state", "")) == VehicleDrive.STATE_DRIVING:
			return {"pos": p["pos"], "yaw": float(p["yaw"]), "s": float(p.get("s", 0.0)), "here_h": w[0]}
	var pk: Array = arr.get("park", [])
	if pk.size() >= 3:
		park = Vector2(float(pk[0]), float(pk[1]))
		park_yaw = deg_to_rad(float(pk[2]))
	return {"pos": park, "yaw": park_yaw, "s": float(VehicleDrive.plan(arr).get("length", 0.0)),
		"here_h": VehicleDrive.park_h(arr)}


## The vehicles still to arrive at `now`, first to set off first:
## [{id, start_h, stop}].
static func convoy_of(records: Array, now: float) -> Array:
	var out: Array = []
	for r in records:
		var rec: Dictionary = r
		var a: Variant = rec.get("arrival")
		if not (a is Dictionary) or (a as Dictionary).is_empty() or bool((a as Dictionary).get("out", false)):
			continue
		if VehicleDrive.park_h(a) <= now:
			continue
		out.append({"id": str(rec.get("id", "")), "start_h": float((a as Dictionary).get("start_h", 0.0)),
			"stop": stop_of(rec)})
	out.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return float(p["start_h"]) < float(q["start_h"]))
	return out


## The settle's focus: the middle of the stops near the lead's (index 0).
static func focus_of(convoy: Array) -> Vector2:
	if convoy.is_empty():
		return Vector2.ZERO
	var lead: Vector2 = (convoy[0]["stop"] as Dictionary)["pos"]
	var sum := Vector2.ZERO
	var n := 0
	for c in convoy:
		var p: Vector2 = ((c as Dictionary)["stop"] as Dictionary)["pos"]
		if p.distance_to(lead) <= FOCUS_REACH_M:
			sum += p
			n += 1
	return sum / float(maxi(n, 1))


## clear_fn for choose_settle on a world: nothing between eye and target
## under an OSM roof (buildings have no collider; the loader marches the ray)
## and the eye not under the ground. No loader = always clear.
static func sight_fn(loader: Object) -> Callable:
	if loader == null or not loader.has_method("roof_ray"):
		return func(_e: Vector3, _t: Vector3) -> bool: return true
	return func(eye: Vector3, target: Vector3) -> bool:
		var d := eye - target
		var n := d.length()
		if n < 0.5:
			return true
		var hit: Dictionary = loader.call("roof_ray", target, d / n, n)
		return not bool(hit.get("ok", false))


# --- the running shot ----------------------------------------------------------------

var lead_id := ""
var phase := ""
var _convoy: Array = []
var _focus := Vector3.ZERO
var _stop: Dictionary = {}
var _pick: Dictionary = {}
var _side := -1.0
var _heading := 0.0
var _have_heading := false
var _settle_s := 0.0
var _all_here_s := -1.0
var _outro_s := 0.0
var _outro_from := Transform3D()
var _outro_fov := SETTLE_FOV
var _lead_y := NAN
var _floor := NAN
var _floor_acc := 99.0
var _last := Transform3D()
var _last_fov := CHASE_FOV


## Start a shot on the lead vehicle `id`. side: -1 where traffic keeps right
## (the camera stays over the road), +1 where it keeps left.
func begin(main: Node, records: Array, now: float, id: String, side: float) -> void:
	lead_id = id
	_side = side
	phase = PHASE_CHASE
	_have_heading = false
	_settle_s = 0.0
	_all_here_s = -1.0
	_outro_s = 0.0
	_floor = NAN
	_floor_acc = 99.0
	_convoy = convoy_of(records, now)
	# The lead first, whatever the list's order.
	for i in _convoy.size():
		if str((_convoy[i] as Dictionary)["id"]) == id:
			var c: Dictionary = _convoy[i]
			_convoy.remove_at(i)
			_convoy.push_front(c)
			break
	_stop = {}
	_pick = {}
	if not _convoy.is_empty() and str((_convoy[0] as Dictionary)["id"]) == id:
		_stop = (_convoy[0] as Dictionary)["stop"]
		var f2 := focus_of(_convoy)
		# The ground at the stop: asked once for the whole shot.
		var gy := TerrainSurfaceQuery.ground_height_at(main, f2.x, f2.y)
		_focus = Vector3(f2.x, gy if not is_nan(gy) else 0.0, f2.y)
		var loader := main.find_child("TerrainLoader", true, false) if main != null else null
		_pick = choose_settle(_focus, float(_stop.get("yaw", 0.0)), side, sight_fn(loader))


## The settle placement chosen at the start (see choose_settle).
func settle_pick() -> Dictionary:
	return _pick


## The convoy's vehicle ids, the lead first.
func convoy_ids() -> Array:
	return _convoy.map(func(c: Dictionary) -> String: return str(c["id"]))


## The hour convoy vehicle `id` is here (INF when it is not in the convoy).
func here_h_of(id: String) -> float:
	for c in _convoy:
		if str((c as Dictionary)["id"]) == id:
			return float(((c as Dictionary)["stop"] as Dictionary).get("here_h", INF))
	return INF


## One frame. Places `cam`; false = the shot is over (pop the claim).
func step(main: Node, cam: Camera3D, delta: float, now: float) -> bool:
	if phase == PHASE_DONE or lead_id.is_empty():
		return false
	if phase == PHASE_OUTRO:
		return _step_outro(main, cam, delta)
	var rec := PlacedPropService.get_prop_record(main, lead_id)
	if rec.is_empty():
		phase = PHASE_DONE
		return false
	var pose := VehicleDrive.pose_of(rec, now)
	var st := str(pose.get("state", ""))
	var leaving := _stop.is_empty()
	if st == VehicleDrive.STATE_AWAY or (leaving and st != VehicleDrive.STATE_DRIVING):
		# Scrubbed back before it set off, or a departure through the gate.
		phase = PHASE_DONE
		return false
	var pos2: Vector2 = pose["pos"]
	# The height the drive runtime gave the vehicle (its own cached ground).
	var node := PlacedPropRuntime.find_by_prop_id(main, lead_id) as Node3D
	if node != null and node.visible:
		_lead_y = node.global_position.y
	elif is_nan(_lead_y):
		_lead_y = _focus.y
	var yaw := float(pose["yaw"])
	if not _have_heading:
		_heading = yaw
		_have_heading = true
	else:
		_heading = lerp_angle(_heading, yaw, 1.0 - exp(-delta / YAW_TAU_S))
	var stopped := not leaving and (st == VehicleDrive.STATE_PARKED or now >= float(_stop.get("here_h", INF)))
	if stopped:
		_settle_s += delta
		var here := true
		for c in _convoy:
			if now < float(((c as Dictionary)["stop"] as Dictionary).get("here_h", -INF)):
				here = false
				break
		if here:
			_all_here_s = maxf(_all_here_s, 0.0) + delta
		else:
			_all_here_s = -1.0
	else:
		_settle_s = 0.0
		_all_here_s = -1.0
	var fr := frame({"pos": Vector3(pos2.x, _lead_y, pos2.y), "heading": _heading,
		"rem_m": INF if leaving else float(_stop.get("s", 0.0)) - float(pose.get("s", 0.0)),
		"stopped": stopped, "focus": _focus, "stop_yaw": float(_stop.get("yaw", yaw)), "side": _side,
		"settle_s": _settle_s, "pick": _pick})
	phase = str(fr["phase"])
	var eye: Vector3 = fr["eye"]
	eye.y = maxf(eye.y, _eye_floor(main, eye, delta) + EYE_CLEAR_M)
	_last = look(eye, fr["target"])
	_last_fov = float(fr["fov"])
	cam.global_transform = _last
	cam.fov = _last_fov
	if stopped and settle_over(_settle_s, _all_here_s):
		_outro_from = _last
		_outro_fov = _last_fov
		_outro_s = 0.0
		phase = PHASE_OUTRO
	return true


## The ground under the eye, asked a few times a second and eased between.
func _eye_floor(main: Node, eye: Vector3, delta: float) -> float:
	_floor_acc += delta
	if _floor_acc >= FLOOR_POLL_S or is_nan(_floor):
		_floor_acc = 0.0
		var g := TerrainSurfaceQuery.ground_height_at(main, eye.x, eye.z)
		if not is_nan(g):
			_floor = g if is_nan(_floor) else lerpf(_floor, g, 0.5)
	return _floor if not is_nan(_floor) else eye.y - EYE_CLEAR_M


func _step_outro(main: Node, cam: Camera3D, delta: float) -> bool:
	var base := player_camera(main)
	if base == null or base == cam:
		phase = PHASE_DONE
		return false
	_outro_s += delta
	var o := outro(_outro_from, _outro_fov, base.global_transform, base.fov, _outro_s / OUTRO_S)
	cam.global_transform = o["xf"]
	cam.fov = float(o["fov"])
	if _outro_s >= OUTRO_S:
		phase = PHASE_DONE
		return false
	return true


## The camera the view falls back to when the claim is popped.
static func player_camera(main: Node) -> Camera3D:
	if main == null:
		return null
	var id := int(main.get("_base_camera_id")) if main.get("_base_camera_id") != null else 0
	var cam := instance_from_id(id) as Camera3D if id != 0 else null
	return cam if cam != null and is_instance_valid(cam) else null
