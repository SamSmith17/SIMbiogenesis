class_name RealCamSolver
extends RefCounted

## THE real camera solver (F-052 slice 4, plans/REAL_CAMERA_MATCH_PLAN.md §1.7).
## PURE: no TerrainLoader, no world clock, no viewport. Everything the world
## knows (ground heights at the shadow clicks, the sun's azimuth per frame, the
## water level) arrives precomputed in `items.facts`; the workspace gathers it.
## Slices 5 and 6 only add residual kinds (RealCamResiduals) and turn on param 12.
##
## PARAMETER VECTOR (fixed layout, active mask, float64; never reorder):
##    0-2  δω rotation increment (rad), applied R ← exp([δω])·R, re-linearised
##         every iteration (R maps world to the Godot camera frame)
##    3    log f                    active from 4 pairs (or a horizon + 3)
##    4    F (fish-eye blend)       [0, 1]; curve "F", needs 5 pairs
##    5-6  k1, k2                   curve "k12" (F pinned to 1 after bake_to_kb),
##                                  needs 8 pairs with 2 beyond 60 % of the radius
##    7-8  cx, cy                   flag principal, needs 10 pairs in 3 quadrants
##    9-11 Cx, Cy, Cz               flag position, needs 6 pairs, depth ratio > 3
##    12   clock_offset_s           (slice 5) the camera clock's extra offset on top of the
##                                  record's, seconds. ACTIVE ONLY with the flag AND a sun / moon
##                                  track of at least CLOCK_MIN_SPAN_S (4 h) or 2 days; a short
##                                  track confuses it with the heading, so plan() refuses it
##                                  (MSG_CLOCK_SHORT) whatever the user asks, `force` included.
##                                  No body items at all: MSG_CLOCK.
##
## BODY (slice 5): items.body = [{id, body: "sun"|"moon", u:[u,v], t, frame, on, weight?}],
## the sun or moon at infinity (RealCamResiduals "body"); facts.lat / facts.lon are the
## site's. `t` is the frame's unix time WITHOUT the record's clock_offset_s. Bodies count as
## pairs for the gates (3 to solve, 4 for f, 5 for F, 8 + 2 far for k12, 10 for the
## principal point); never for the position (a body has no depth).
##
## LOSS. Huber (δ = opts.huber_px, 2 px) on point / horizon / shadow, Cauchy
## (3 px) on skyline, plain squares on priors; IRLS weights are recomputed every
## outer iteration and a step is accepted only when the ROBUST cost falls.
## Priors on every optional active param: position σ 5 m horizontal / 1 m
## vertical about the placed spot, principal σ 2 % of W about the image centre,
## k1 / k2 σ 0.1 about 0, F σ 0.5 about the slider.
## Outliers: an item whose residual norm is > max(8 px, 3 · 1.4826 · MAD) is
## flagged (drawn red), never switched off here.
##
## LM. Central-difference Jacobian; (JᵀWJ + λ diag(JᵀWJ)) δ = −JᵀWr by Cholesky,
## Gaussian elimination as the fallback; λ from 1e-3, ×10 on a refused step,
## ÷10 on an accepted one. A step is REFUSED when the cost rises, when an image
## corner passes the lens's monotonic limit (D' ≤ 0 before the corner radius),
## when f leaves [0.1 W, 20 W], or when an item stops being evaluable. Stops on
## a relative cost change < 1e-10, |δ| < 1e-9, λ > 1e10 or max_iter.
##
## CONDITIONING. cond(JᵀWJ) after Jacobi scaling > 1e10 drops the optional
## params in the order principal → k12 → position → F (reported in `dropped`).
## When it is still singular (a horizon alone cannot see heading) the step is
## solved by a truncated eigen-decomposition, so the unseen direction does not
## move; its σ is INF and it is listed in `unsolved`. An unsolved heading with
## a solved pitch and roll is put back at its starting value (a rotation about
## the vertical changes no horizon residual).
##
## INIT (never from nothing): the record's pose and lens; with position fixed
## and ≥ 2 pairs, Horn's closed-form rotation; with f active, a log-spaced scan
## and a golden-section search of log f over [0.3 f0, 3 f0] with Horn at each
## f. The init is kept only when its robust cost beats the record's.
##
## items = {pairs: [{id, u:[u,v], X:[x,y,z], frame, on}], horizon: [{id, u,
##   frame, on}], shadows: [{id, base, tip, ground_y, frame, on}],
##   flags: {focal, curve "off"|"F"|"k12", principal, position, clock_offset},
##   facts: {water_level_y, sun_az_by_frame: {frame: deg}}}
## (`items_of(rec, facts)` builds it from rec.solve.)
## plan() and solve() give stable message CODES (MSG_*); the workspace words them.
##
## SKYLINE (slice 6) is a second entry, solve_skyline(rec, sky, opts), on the SAME
## vector, LM, loss and report. sky = {dirs: PackedVector3Array | flat
## PackedFloat64Array of unit WORLD directions (RealCamSkyline.sim_skyline_dirs),
## pyramid: RealCamSkyline.dt_pyramid of the real frame's edge image}. Active:
## rotation always, log f and the curve by the record's flags (opts.flags
## overrides), NEVER position, principal or the clock (the directions are at
## > 2 km). Levels 3, 2, 1, 0 in turn, each an LM with the Cauchy loss (3 px).
## It reports rot_moved_deg and needs_rerender (> SKY_RERENDER_DEG): the sim's
## directions belong to the pose they were rendered at, and re-rendering them is
## the caller's (impure) job. It never calls a renderer.

const NP := 13
const I_LOGF := 3
const I_F := 4
const I_K1 := 5
const I_K2 := 6
const I_CX := 7
const I_CY := 8
const I_PX := 9
const I_PY := 10
const I_PZ := 11
const I_CLOCK := 12
const PARAM_NAMES := ["rot_x", "rot_y", "rot_z", "log_f", "fisheye", "k1", "k2", "cx", "cy",
	"pos_x", "pos_y", "pos_z", "clock_offset_s"]
const FD_STEP := [1.0e-6, 1.0e-6, 1.0e-6, 1.0e-5, 1.0e-5, 1.0e-5, 1.0e-5, 0.01, 0.01,
	1.0e-3, 1.0e-3, 1.0e-3, 0.01]

const LAMBDA0 := 1.0e-3
const LAMBDA_MAX := 1.0e10
const COND_MAX := 1.0e10
const REL_COST_STOP := 1.0e-10
const STEP_STOP := 1.0e-9
const CAUCHY_PX := 3.0
const OUTLIER_MIN_PX := 8.0
const DID_NOT_FIT_PX := 10.0
const POS_SIGMA_H := 5.0
const POS_SIGMA_V := 1.0
const PRINCIPAL_SIGMA_FRAC := 0.02
const K_SIGMA := 0.1
const F_SIGMA := 0.5
const F_MIN_FRAC := 0.1
const F_MAX_FRAC := 20.0
const FAR_RADIUS_FRAC := 0.6
const DEPTH_RATIO_MIN := 3.0
const GOLDEN_SCAN := 25
const CORNER_STEP := 0.002
## Skyline refinement (slice 6): coarse to fine, fewest directions, the rotation
## after which the sim's skyline directions are stale and must be re-rendered.
const SKY_LEVELS := [3, 2, 1, 0]
const SKY_MIN_DIRS := 20
const SKY_MAX_DIRS := 1200
const SKY_ITER_COARSE := 25
const SKY_ITER_FINE := 40
const SKY_RERENDER_DEG := 2.0
## Drop order when the problem is singular: [name, params].
## The clock goes first: it is the one parameter that can hide a heading error.
const DROP_ORDER := [["clock", [12]], ["principal", [7, 8]], ["k12", [5, 6]], ["position", [9, 10, 11]], ["fisheye", [4]]]
## A clock offset is told apart from the heading only by a track at least this long.
const CLOCK_MIN_SPAN_S := 4.0 * 3600.0
const CLOCK_MIN_SPAN_DAYS_S := 2.0 * 86400.0
const CLOCK_MIN_ITEMS := 3

const MSG_OK := "solved"
const MSG_DID_NOT_FIT := "did_not_fit"
const MSG_NOT_ENOUGH := "not_enough"
const MSG_FOCAL := "focal_needs_pairs"
const MSG_CURVE_F := "curve_f_needs_5"
const MSG_CURVE_K12 := "curve_k12_needs_8_spread"
const MSG_PRINCIPAL := "principal_needs_10_quadrants"
const MSG_POSITION_FEW := "position_needs_6"
const MSG_POSITION_FAR := "position_all_far"
## The clock offset was asked for with no sun / moon track at all.
const MSG_CLOCK := "clock_offset_needs_track"
## ... with a track shorter than CLOCK_MIN_SPAN_S: "clock offset and heading are confused
## by a short track".
const MSG_CLOCK_SHORT := "clock_offset_short_track"
const MSG_NO_PROGRESS := "no_progress"
const MSG_SKY_FEW := "skyline_too_few"
const MSG_SKY_NO_EDGE := "skyline_no_edge"
const WHY_BEHIND := "behind_camera"
const WHY_PAST_LENS := "past_lens"
const WHY_NO_SUN := "no_sun"
const WHY_NO_GROUND := "misses_ground"


# ---------------------------------------------------------------------------
# Inputs
# ---------------------------------------------------------------------------

## The solver's input from a record's solve block plus the world's facts.
static func items_of(rec: Dictionary, facts: Dictionary = {}) -> Dictionary:
	var s: Dictionary = rec.get("solve", {}) if rec.get("solve") is Dictionary else {}
	var f := facts.duplicate(true)
	if not f.has("water_level_y") and s.has("water_level_y"):
		f["water_level_y"] = float(s["water_level_y"])
	return {
		"pairs": (s.get("pairs", []) as Array).duplicate(true) if s.get("pairs") is Array else [],
		"horizon": (s.get("horizon", []) as Array).duplicate(true) if s.get("horizon") is Array else [],
		"shadows": (s.get("shadows", []) as Array).duplicate(true) if s.get("shadows") is Array else [],
		"body": (s.get("body", []) as Array).duplicate(true) if s.get("body") is Array else [],
		"flags": (s.get("flags", {}) as Dictionary).duplicate(true) if s.get("flags") is Dictionary else {},
		"facts": f,
	}


static func _flags(rec: Dictionary, items: Dictionary) -> Dictionary:
	var f: Dictionary = {}
	var rs: Dictionary = rec.get("solve", {}) if rec.get("solve") is Dictionary else {}
	if rs.get("flags") is Dictionary:
		f = (rs["flags"] as Dictionary).duplicate()
	if items.get("flags") is Dictionary:
		f.merge(items["flags"] as Dictionary, true)
	return {
		"focal": bool(f.get("focal", true)),
		"curve": str(f.get("curve", "off")),
		"principal": bool(f.get("principal", false)),
		"position": bool(f.get("position", false)),
		"clock_offset": bool(f.get("clock_offset", false)),
	}


## World -> camera rotation (9 floats) of a heading / pitch / roll in degrees:
## the transpose of RealCamPose.basis_of, in float64.
static func rot_of_angles(heading_deg: float, pitch_deg: float, roll_deg: float) -> PackedFloat64Array:
	var a := deg_to_rad(-heading_deg)
	var b := deg_to_rad(pitch_deg)
	var c := deg_to_rad(-roll_deg)
	var ry := PackedFloat64Array([cos(a), 0.0, sin(a), 0.0, 1.0, 0.0, -sin(a), 0.0, cos(a)])
	var rx := PackedFloat64Array([1.0, 0.0, 0.0, 0.0, cos(b), -sin(b), 0.0, sin(b), cos(b)])
	var rz := PackedFloat64Array([cos(c), -sin(c), 0.0, sin(c), cos(c), 0.0, 0.0, 0.0, 1.0])
	var bm := RealCamLinalg.mat3_mul(RealCamLinalg.mat3_mul(ry, rx), rz)
	return RealCamLinalg.mat3_transpose(bm)


## [heading in [0, 360), pitch, roll] in degrees of a world -> camera rotation.
static func angles_of_rot(r: PackedFloat64Array) -> PackedFloat64Array:
	var b := asin(clampf(-r[7], -1.0, 1.0))
	var a := atan2(r[6], r[8])
	var c := atan2(r[1], r[4])
	return PackedFloat64Array([fposmod(-rad_to_deg(a), 360.0), rad_to_deg(b), -rad_to_deg(c)])


static func _site_of(rec: Dictionary) -> PackedFloat64Array:
	var site = (rec.get("pose", {}) as Dictionary).get("site", [0.0, 0.0, 0.0])
	return PackedFloat64Array([float(site[0]), float(site[1]), float(site[2])])


## The residual state of a (normalised) record.
static func state_of_record(rec: Dictionary, facts: Dictionary = {}) -> Dictionary:
	var pose: Dictionary = rec.get("pose", {})
	var lens := RealCameraRecord.lens_of(rec)
	var c := _site_of(rec)
	return {
		"R": rot_of_angles(float(pose.get("heading_deg", 0.0)), float(pose.get("pitch_deg", 0.0)), float(pose.get("roll_deg", 0.0))),
		"C": c, "lens": lens, "params": _params_of(lens, c, 0.0),
		"sun_az_by_frame": facts.get("sun_az_by_frame", {}),
		"water_level_y": float(facts.get("water_level_y", NAN)),
		"lat": float(facts.get("lat", NAN)), "lon": float(facts.get("lon", NAN)),
		"clock_base_s": float((rec.get("time", {}) as Dictionary).get("clock_offset_s", 0.0)),
		"body_cache": {},
	}


static func _params_of(lens: CameraLens, c: PackedFloat64Array, clock: float) -> PackedFloat64Array:
	return PackedFloat64Array([0.0, 0.0, 0.0, log(lens.f), lens.fisheye, lens.k[0], lens.k[1],
		lens.cx, lens.cy, c[0], c[1], c[2], clock])


static func _id_of(it: Dictionary, prefix: String, i: int) -> String:
	var id := str(it.get("id", ""))
	return id if not id.is_empty() else "%s%d" % [prefix, i + 1]


static func _on(it) -> bool:
	return it is Dictionary and bool((it as Dictionary).get("on", true))


# ---------------------------------------------------------------------------
# plan
# ---------------------------------------------------------------------------

## What a solve of `items` on `rec` would solve, and what it refuses and why.
## {ok, active: PackedInt32Array, refused: PackedStringArray (codes), reasons:
##  {flag: code}, excluded: [{id, kind, why}], counts: {pairs, horizon, shadows},
##  message: code}. opts.force: flag names to activate past the COUNT gates
## (the position-depth and clock refusals still hold).
static func plan(rec: Dictionary, items: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var r := RealCameraRecord.from_dict(rec)
	var facts: Dictionary = items.get("facts", {}) if items.get("facts") is Dictionary else {}
	var st := state_of_record(r, facts)
	var flags := _flags(r, items)
	var force: Array = opts.get("force", []) if opts.get("force") is Array else []
	var lens: CameraLens = st["lens"]
	var excluded: Array = []
	var pairs: Array = []
	var src_pairs: Array = items.get("pairs", []) if items.get("pairs") is Array else []
	for i in src_pairs.size():
		if not _on(src_pairs[i]):
			continue
		var it: Dictionary = src_pairs[i]
		var id := _id_of(it, "p", i)
		if RealCamResiduals.eval(RealCamResiduals.POINT, it, st).is_empty():
			excluded.append({"id": id, "kind": RealCamResiduals.POINT, "why": WHY_BEHIND})
			continue
		pairs.append(it)
	var n_h := 0
	var src_h: Array = items.get("horizon", []) if items.get("horizon") is Array else []
	for i in src_h.size():
		if not _on(src_h[i]):
			continue
		if RealCamResiduals.eval(RealCamResiduals.HORIZON, src_h[i], st).is_empty():
			excluded.append({"id": _id_of(src_h[i], "h", i), "kind": RealCamResiduals.HORIZON, "why": WHY_PAST_LENS})
			continue
		n_h += 1
	var n_s := 0
	var src_s: Array = items.get("shadows", []) if items.get("shadows") is Array else []
	for i in src_s.size():
		if not _on(src_s[i]):
			continue
		var sh: Dictionary = src_s[i]
		if is_nan(RealCamResiduals.sun_az(st, int(sh.get("frame", 0)))):
			excluded.append({"id": _id_of(sh, "s", i), "kind": RealCamResiduals.SHADOW, "why": WHY_NO_SUN})
			continue
		if RealCamResiduals.eval(RealCamResiduals.SHADOW, sh, st).is_empty():
			excluded.append({"id": _id_of(sh, "s", i), "kind": RealCamResiduals.SHADOW, "why": WHY_NO_GROUND})
			continue
		n_s += 1
	var bodies: Array = []
	var src_b: Array = items.get("body", []) if items.get("body") is Array else []
	for i in src_b.size():
		if not _on(src_b[i]):
			continue
		var bi: Dictionary = src_b[i]
		if RealCamResiduals.eval(RealCamResiduals.BODY, bi, st).is_empty():
			var why := WHY_BEHIND if not RealCamResiduals.body_world_dir(bi, st).is_empty() else WHY_NO_SUN
			excluded.append({"id": _id_of(bi, "b", i), "kind": RealCamResiduals.BODY, "why": why})
			continue
		bodies.append(bi)
	# A body counts as a pair in every COUNT gate; the position alone looks at point pairs
	# (a body at infinity has no depth).
	var n_pts := pairs.size()
	var meas: Array = pairs.duplicate()
	meas.append_array(bodies)
	var n := meas.size()
	var has_h := n_h >= 2
	var out := {"ok": false, "active": PackedInt32Array(), "refused": PackedStringArray(), "reasons": {},
		"excluded": excluded, "counts": {"pairs": n_pts, "body": bodies.size(), "horizon": n_h, "shadows": n_s},
		"message": ""}
	var refused := PackedStringArray()
	var reasons := {}
	if n < 3 and not has_h:
		refused.append(MSG_NOT_ENOUGH)
		out["refused"] = refused
		out["message"] = MSG_NOT_ENOUGH
		return out
	var active := PackedInt32Array([0, 1, 2])
	if flags["focal"]:
		if n >= 4 or (has_h and n >= 3) or force.has("focal"):
			active.append(I_LOGF)
		else:
			refused.append(MSG_FOCAL)
			reasons["focal"] = MSG_FOCAL
	var curve: String = flags["curve"]
	if curve == "F":
		if n >= 5 or force.has("curve"):
			active.append(I_F)
		else:
			refused.append(MSG_CURVE_F)
			reasons["curve"] = MSG_CURVE_F
	elif curve == "k12":
		var cxm := (float(lens.w) - 1.0) * 0.5
		var cym := (float(lens.h) - 1.0) * 0.5
		var half_diag := 0.5 * sqrt(float(lens.w * lens.w + lens.h * lens.h))
		var n_far := 0
		for it in meas:
			var u := RealCamResiduals._v2((it as Dictionary).get("u"))
			if sqrt((u[0] - cxm) * (u[0] - cxm) + (u[1] - cym) * (u[1] - cym)) > FAR_RADIUS_FRAC * half_diag:
				n_far += 1
		if (n >= 8 and n_far >= 2) or force.has("curve"):
			active.append(I_K1)
			active.append(I_K2)
		else:
			refused.append(MSG_CURVE_K12)
			reasons["curve"] = MSG_CURVE_K12
	if flags["principal"]:
		var quads := {}
		for it in meas:
			var u := RealCamResiduals._v2((it as Dictionary).get("u"))
			quads[(1 if u[0] >= lens.cx else 0) + (2 if u[1] >= lens.cy else 0)] = true
		if (n >= 10 and quads.size() >= 3) or force.has("principal"):
			active.append(I_CX)
			active.append(I_CY)
		else:
			refused.append(MSG_PRINCIPAL)
			reasons["principal"] = MSG_PRINCIPAL
	if flags["position"]:
		var c: PackedFloat64Array = st["C"]
		var near := INF
		var far := 0.0
		for it in pairs:
			var x = (it as Dictionary)["X"]
			var dx := float(x[0]) - c[0]
			var dy := float(x[1]) - c[1]
			var dz := float(x[2]) - c[2]
			var dist := sqrt(dx * dx + dy * dy + dz * dz)
			near = minf(near, dist)
			far = maxf(far, dist)
		if n_pts < 6 and not force.has("position"):
			refused.append(MSG_POSITION_FEW)
			reasons["position"] = MSG_POSITION_FEW
		elif not (near > 0.0) or far / near <= DEPTH_RATIO_MIN:
			refused.append(MSG_POSITION_FAR)
			reasons["position"] = MSG_POSITION_FAR
		else:
			for i in [I_PX, I_PY, I_PZ]:
				active.append(i)
	if flags["clock_offset"]:
		var code := clock_gate(bodies)
		if code.is_empty():
			active.append(I_CLOCK)
		else:
			refused.append(code)
			reasons["clock_offset"] = code
	out["ok"] = true
	out["active"] = active
	out["refused"] = refused
	out["reasons"] = reasons
	out["pairs_used"] = pairs
	out["bodies_used"] = bodies
	return out


## "" when a clock offset may be solved from these body items, else the refusal code:
## MSG_CLOCK (no body track) or MSG_CLOCK_SHORT (under 4 h, and under 2 days, between the
## first and the last item, or fewer than CLOCK_MIN_ITEMS). Nothing overrides it.
static func clock_gate(bodies: Array) -> String:
	if bodies.is_empty():
		return MSG_CLOCK
	var t_min := INF
	var t_max := -INF
	for b in bodies:
		var t := float((b as Dictionary).get("t", NAN))
		if is_finite(t):
			t_min = minf(t_min, t)
			t_max = maxf(t_max, t)
	if bodies.size() < CLOCK_MIN_ITEMS or not is_finite(t_min):
		return MSG_CLOCK_SHORT
	var span := t_max - t_min
	if span >= CLOCK_MIN_SPAN_S or span >= CLOCK_MIN_SPAN_DAYS_S:
		return ""
	return MSG_CLOCK_SHORT


# ---------------------------------------------------------------------------
# solve
# ---------------------------------------------------------------------------

## Solve. opts {huber_px: 2.0, max_iter: 100, init: "auto" | "none", force: []}.
## {ok, rec_out, rms_px (inliers), rms_all_px, n, iterations, ms, sigma: {name:
##  value} (deg for angles, px for f / cx / cy, m for position; INF = not seen),
##  residuals: [{id, kind, r, w, outlier, ...}], dropped, unsolved, excluded,
##  active (names), refused, rejected_monotone, cost, fit, message}.
static func solve(rec: Dictionary, items: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var pl := plan(rec, items, opts)
	if not bool(pl["ok"]):
		return {"ok": false, "rec_out": RealCameraRecord.from_dict(rec), "rms_px": 0.0, "rms_all_px": 0.0, "n": 0,
			"iterations": 0, "ms": float(Time.get_ticks_usec() - t0) * 0.001, "sigma": {}, "residuals": [],
			"dropped": [], "unsolved": [], "excluded": pl["excluded"], "active": [], "refused": pl["refused"],
			"rejected_monotone": 0, "cost": 0.0, "fit": false, "message": str(pl["message"])}
	var r := RealCameraRecord.from_dict(rec)
	var huber := float(opts.get("huber_px", 2.0))
	var max_iter := int(opts.get("max_iter", 100))
	var facts: Dictionary = items.get("facts", {}) if items.get("facts") is Dictionary else {}
	var pose: Dictionary = r["pose"]
	var lens0 := RealCameraRecord.lens_of(r)
	var active: Array = Array(pl["active"])

	# k12: the curve becomes pure KB (F = 1). A blend is baked first; only k1, k2
	# move, so a baked k3 / k4 is dropped (an imported F = 1 lens keeps its own).
	if active.has(I_K1) and lens0.fisheye < 1.0:
		var tm := lens0.corner_theta()
		if is_nan(tm):
			tm = lens0.max_theta()
		var bk := CameraLens.bake_to_kb(lens0, tm)
		var kk: PackedFloat64Array = bk["k"]
		lens0.k = PackedFloat64Array([kk[0], kk[1], 0.0, 0.0])
		lens0.fisheye = 1.0

	var prob := {
		"w": lens0.w, "h": lens0.h, "near": lens0.near, "far": lens0.far,
		"k34": PackedFloat64Array([lens0.k[2], lens0.k[3]]),
		"sun": facts.get("sun_az_by_frame", {}) if facts.get("sun_az_by_frame") is Dictionary else {},
		"water": float(facts.get("water_level_y", NAN)),
		"lat": float(facts.get("lat", NAN)), "lon": float(facts.get("lon", NAN)),
		"clock_base": float((r["time"] as Dictionary).get("clock_offset_s", 0.0)), "body_cache": {},
		"huber": huber, "items": [], "dims": [], "item_w": [],
	}
	var heading0 := float(pose["heading_deg"])
	var R := rot_of_angles(heading0, float(pose["pitch_deg"]), float(pose["roll_deg"]))
	var c0 := _site_of(r)
	var p := _params_of(lens0, c0, 0.0)
	var slider_f := float((r["lens"] as Dictionary).get("fisheye", 0.0))

	# Items (pairs as the plan kept them, then horizon, shadows, priors).
	var pairs_used: Array = pl["pairs_used"]
	var st0 := _state(prob, R, p)
	var src_pairs: Array = items.get("pairs", []) if items.get("pairs") is Array else []
	for i in src_pairs.size():
		if _on(src_pairs[i]) and pairs_used.has(src_pairs[i]):
			_add_item(prob, RealCamResiduals.POINT, _id_of(src_pairs[i], "p", i), src_pairs[i])
	var src_h: Array = items.get("horizon", []) if items.get("horizon") is Array else []
	for i in src_h.size():
		if _on(src_h[i]) and not RealCamResiduals.eval(RealCamResiduals.HORIZON, src_h[i], st0).is_empty():
			_add_item(prob, RealCamResiduals.HORIZON, _id_of(src_h[i], "h", i), src_h[i])
	var src_s: Array = items.get("shadows", []) if items.get("shadows") is Array else []
	for i in src_s.size():
		if _on(src_s[i]) and not RealCamResiduals.eval(RealCamResiduals.SHADOW, src_s[i], st0).is_empty():
			_add_item(prob, RealCamResiduals.SHADOW, _id_of(src_s[i], "s", i), src_s[i])
	var bodies_used: Array = pl["bodies_used"]
	var src_b: Array = items.get("body", []) if items.get("body") is Array else []
	for i in src_b.size():
		if _on(src_b[i]) and bodies_used.has(src_b[i]):
			_add_item(prob, RealCamResiduals.BODY, _id_of(src_b[i], "b", i), src_b[i])
	var n_meas: int = (prob["items"] as Array).size()
	var wpx := float(lens0.w)
	if active.has(I_F):
		_add_item(prob, RealCamResiduals.PRIOR, "prior_fisheye", {"param": I_F, "value": slider_f, "sigma": F_SIGMA})
	if active.has(I_K1):
		_add_item(prob, RealCamResiduals.PRIOR, "prior_k1", {"param": I_K1, "value": 0.0, "sigma": K_SIGMA})
		_add_item(prob, RealCamResiduals.PRIOR, "prior_k2", {"param": I_K2, "value": 0.0, "sigma": K_SIGMA})
	if active.has(I_CX):
		_add_item(prob, RealCamResiduals.PRIOR, "prior_cx", {"param": I_CX, "value": (wpx - 1.0) * 0.5, "sigma": PRINCIPAL_SIGMA_FRAC * wpx})
		_add_item(prob, RealCamResiduals.PRIOR, "prior_cy", {"param": I_CY, "value": (float(lens0.h) - 1.0) * 0.5, "sigma": PRINCIPAL_SIGMA_FRAC * wpx})
	if active.has(I_PX):
		_add_item(prob, RealCamResiduals.PRIOR, "prior_pos_x", {"param": I_PX, "value": c0[0], "sigma": POS_SIGMA_H})
		_add_item(prob, RealCamResiduals.PRIOR, "prior_pos_y", {"param": I_PY, "value": c0[1], "sigma": POS_SIGMA_V})
		_add_item(prob, RealCamResiduals.PRIOR, "prior_pos_z", {"param": I_PZ, "value": c0[2], "sigma": POS_SIGMA_H})

	# Init: Horn (and the f search) when the position is fixed.
	var rows := _eval_all(prob, _state(prob, R, p))
	var cost := _cost(prob, rows)
	# A body at infinity is a point at unit distance along its direction for Horn's purposes
	# (only the bearing is used): its pseudo pair is {u, X = C + s(t)}.
	var init_pairs: Array = pairs_used.duplicate()
	for bi in bodies_used:
		var sdir := RealCamResiduals.body_world_dir(bi, _state(prob, R, p))
		if not sdir.is_empty():
			init_pairs.append({"u": (bi as Dictionary)["u"], "X": [c0[0] + sdir[0], c0[1] + sdir[1], c0[2] + sdir[2]]})
	if str(opts.get("init", "auto")) != "none" and not active.has(I_PX) and init_pairs.size() >= 2:
		var cand_r := PackedFloat64Array()
		var cand_p := p.duplicate()
		if active.has(I_LOGF):
			var g := golden_f(_state(prob, R, p)["lens"], c0, init_pairs, huber)
			if not (g["R"] as PackedFloat64Array).is_empty():
				cand_r = g["R"]
				cand_p[I_LOGF] = log(float(g["f"]))
		else:
			cand_r = horn_init(_state(prob, R, p)["lens"], c0, init_pairs)
		if not cand_r.is_empty():
			var crow := _eval_all(prob, _state(prob, cand_r, cand_p))
			if _all_valid(crow):
				var cc := _cost(prob, crow)
				if cc < cost:
					R = cand_r
					p = cand_p
					rows = crow
					cost = cc

	# Conditioning: drop optional params while singular.
	var dropped: Array = []
	var deficient := false
	while true:
		var lin := _linearise(prob, R, p, active, rows)
		var cond := RealCamLinalg.cond_estimate(lin["A"], active.size(), true)
		if cond <= COND_MAX:
			break
		var did := false
		for grp in DROP_ORDER:
			var ids: Array = grp[1]
			if active.has(ids[0]):
				for j in ids:
					active.erase(j)
				_drop_priors(prob, ids)
				dropped.append(str(grp[0]))
				did = true
				break
		if not did:
			deficient = true
			break
	if not dropped.is_empty():
		rows = _eval_all(prob, _state(prob, R, p))
		cost = _cost(prob, rows)

	# Levenberg-Marquardt.
	var lm := _lm(prob, R, p, active, rows, cost, max_iter, deficient)
	R = lm["R"]
	p = lm["p"]
	rows = lm["rows"]
	cost = float(lm["cost"])

	# Report.
	var lin2 := _linearise(prob, R, p, active, rows)
	var sig := _sigmas(prob, R, p, active, lin2, rows)
	var sigma: Dictionary = sig["sigma"]
	var unsolved: Array = sig["unsolved"]
	if deficient and unsolved.has("heading") and not unsolved.has("pitch") and not unsolved.has("roll"):
		var ang := angles_of_rot(R)
		var r_back := rot_of_angles(heading0, ang[1], ang[2])
		var back_rows := _eval_all(prob, _state(prob, r_back, p))
		if _all_valid(back_rows) and _cost(prob, back_rows) <= cost * (1.0 + 1.0e-9) + 1.0e-12:
			R = r_back
			rows = back_rows
			cost = _cost(prob, back_rows)
	var flagged := _outliers(prob, rows)
	var st_end := _state(prob, R, p)
	var res_list: Array = []
	var sum2_in := 0.0
	var cnt_in := 0
	var sum2_all := 0.0
	var cnt_all := 0
	var irls := _irls(prob, rows)
	for i in (prob["items"] as Array).size():
		var e: Dictionary = (prob["items"] as Array)[i]
		var rr: PackedFloat64Array = rows[i]
		var kind: String = e["kind"]
		var entry := {"id": e["id"], "kind": kind, "r": Array(rr), "w": float(irls[i]), "outlier": bool(flagged[i])}
		var it: Dictionary = e["item"]
		match kind:
			RealCamResiduals.POINT:
				var u := RealCamResiduals._v2(it.get("u"))
				entry["u"] = [u[0], u[1]]
				if rr.size() >= 2:
					entry["proj"] = [u[0] + rr[0], u[1] + rr[1]]
			RealCamResiduals.BODY:
				var ub := RealCamResiduals._v2(it.get("u"))
				entry["u"] = [ub[0], ub[1]]
				entry["body"] = str(it.get("body", RealCamSky.SUN))
				entry["frame"] = int(it.get("frame", 0))
				if rr.size() >= 2:
					entry["proj"] = [ub[0] + rr[0], ub[1] + rr[1]]
			RealCamResiduals.HORIZON:
				var uh := RealCamResiduals._v2(it.get("u"))
				entry["u"] = [uh[0], uh[1]]
			RealCamResiduals.SHADOW:
				entry["base"] = Array(RealCamResiduals._v2(it.get("base")))
				entry["tip"] = Array(RealCamResiduals._v2(it.get("tip")))
				entry["fan"] = RealCamResiduals.shadow_fan(it, st_end)
		if kind != RealCamResiduals.PRIOR:
			for v in rr:
				sum2_all += v * v
				cnt_all += 1
				if not flagged[i]:
					sum2_in += v * v
					cnt_in += 1
		res_list.append(entry)
	var rms_in := sqrt(sum2_in / float(cnt_in)) if cnt_in > 0 else 0.0
	var rms_all := sqrt(sum2_all / float(cnt_all)) if cnt_all > 0 else 0.0
	var fit := rms_in <= DID_NOT_FIT_PX

	var lens_end: CameraLens = st_end["lens"]
	var out_rec := r.duplicate(true)
	var ang_end := angles_of_rot(R)
	var op: Dictionary = out_rec["pose"]
	op["heading_deg"] = ang_end[0]
	op["pitch_deg"] = ang_end[1]
	op["roll_deg"] = ang_end[2]
	if active.has(I_PX):
		op["mode"] = "site"
		op["site"] = [p[I_PX], p[I_PY], p[I_PZ]]
	var clock_total := float(prob["clock_base"]) + p[I_CLOCK]
	if active.has(I_CLOCK):
		# The record's offset moves by what the solver found; the items (which carry t
		# WITHOUT the offset) then still agree with the record.
		(out_rec["time"] as Dictionary)["clock_offset_s"] = clock_total
	var ol: Dictionary = out_rec["lens"]
	ol["f_px"] = lens_end.f
	ol["fisheye"] = lens_end.fisheye
	ol["k"] = [lens_end.k[0], lens_end.k[1], lens_end.k[2], lens_end.k[3]]
	ol["cx"] = lens_end.cx
	ol["cy"] = lens_end.cy
	var finite_sigma := {}
	for key in sigma.keys():
		if is_finite(float(sigma[key])):
			finite_sigma[key] = float(sigma[key])
	var n_out := 0
	for fl in flagged:
		if fl:
			n_out += 1
	(out_rec["solve"] as Dictionary)["last"] = {
		"rms_px": rms_in, "n": n_meas, "at": "", "sigma": finite_sigma,
		"params": {"heading_deg": ang_end[0], "pitch_deg": ang_end[1], "roll_deg": ang_end[2],
			"f_px": lens_end.f, "fisheye": lens_end.fisheye, "k1": lens_end.k[0], "k2": lens_end.k[1],
			"cx": lens_end.cx, "cy": lens_end.cy},
		"unsolved": unsolved.duplicate(), "outliers": n_out, "dropped": dropped.duplicate(),
	}
	if active.has(I_CLOCK):
		(((out_rec["solve"] as Dictionary)["last"] as Dictionary)["params"] as Dictionary)["clock_offset_s"] = clock_total
	var names: Array = []
	for j in active:
		names.append(PARAM_NAMES[j])
	return {
		"ok": true, "rec_out": RealCameraRecord.from_dict(out_rec), "rms_px": rms_in, "rms_all_px": rms_all,
		"n": n_meas, "iterations": int(lm["iterations"]), "ms": float(Time.get_ticks_usec() - t0) * 0.001,
		"sigma": sigma, "residuals": res_list, "dropped": dropped, "unsolved": unsolved,
		"excluded": pl["excluded"], "active": names, "refused": pl["refused"],
		"rejected_monotone": int(lm["rejected_monotone"]), "cost": cost, "fit": fit,
		"outliers": n_out, "message": MSG_OK if fit else MSG_DID_NOT_FIT,
	}


# ---------------------------------------------------------------------------
# Skyline refinement (slice 6)
# ---------------------------------------------------------------------------

## Refine rotation (and the lens, per the flags) on the far skyline. opts:
## {levels: [3, 2, 1, 0], max_iter (per level, 25 coarse / 40 fine), flags:
## {focal, curve}, max_dirs: 1200}. Same result shape as solve(), plus
## {kind: "skyline", n_dirs, n_left_out, rot_moved_deg, needs_rerender, levels:
## [{level, iterations, rms_px}]}; the residuals are one {id, kind, r, w,
## outlier, proj} per direction.
static func solve_skyline(rec: Dictionary, sky: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var r := RealCameraRecord.from_dict(rec)
	var pyr: Dictionary = sky.get("pyramid", {}) if sky.get("pyramid") is Dictionary else {}
	if pyr.is_empty() or not bool(pyr.get("has_edge", false)):
		return _sky_refused(r, MSG_SKY_NO_EDGE, t0)
	var raw: Array = []
	var dirs_in = sky.get("dirs")
	if dirs_in is PackedVector3Array:
		for v in dirs_in:
			raw.append(PackedFloat64Array([v.x, v.y, v.z]))
	elif dirs_in is PackedFloat64Array:
		for i in range(0, dirs_in.size() - 2, 3):
			raw.append(PackedFloat64Array([dirs_in[i], dirs_in[i + 1], dirs_in[i + 2]]))
	var max_dirs := maxi(int(opts.get("max_dirs", SKY_MAX_DIRS)), 1)
	var stride := maxi(int(ceil(float(raw.size()) / float(max_dirs))), 1)
	var levels: Array = []
	for l in (opts.get("levels", SKY_LEVELS) as Array):
		if int(l) >= 0 and int(l) < int(pyr["n_levels"]):
			levels.append(int(l))
	if levels.is_empty():
		levels = [0]
	var flags := _flags(r, {"flags": opts.get("flags", {})})
	var lens0 := RealCameraRecord.lens_of(r)
	var active: Array = [0, 1, 2]
	if flags["focal"]:
		active.append(I_LOGF)
	if flags["curve"] == "F":
		active.append(I_F)
	elif flags["curve"] == "k12":
		active.append(I_K1)
		active.append(I_K2)
		if lens0.fisheye < 1.0:
			var tm := lens0.corner_theta()
			if is_nan(tm):
				tm = lens0.max_theta()
			var kk: PackedFloat64Array = CameraLens.bake_to_kb(lens0, tm)["k"]
			lens0.k = PackedFloat64Array([kk[0], kk[1], 0.0, 0.0])
			lens0.fisheye = 1.0
	var prob := {
		"w": lens0.w, "h": lens0.h, "near": lens0.near, "far": lens0.far,
		"k34": PackedFloat64Array([lens0.k[2], lens0.k[3]]), "sun": {}, "water": NAN,
		"huber": float(opts.get("huber_px", 2.0)), "items": [], "dims": [], "item_w": [],
		"sky_pyr": pyr, "sky_level": int(levels[0]),
	}
	var pose: Dictionary = r["pose"]
	var R := rot_of_angles(float(pose["heading_deg"]), float(pose["pitch_deg"]), float(pose["roll_deg"]))
	var R0 := R.duplicate()
	var c0 := _site_of(r)
	var p := _params_of(lens0, c0, 0.0)
	var slider_f := float((r["lens"] as Dictionary).get("fisheye", 0.0))
	var st0 := _state(prob, R, p)
	var left_out := 0
	for j in range(0, raw.size(), stride):
		var d: PackedFloat64Array = raw[j]
		var ln := sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2])
		if not (ln > 0.0):
			left_out += 1
			continue
		var item := {"d": PackedFloat64Array([d[0] / ln, d[1] / ln, d[2] / ln])}
		if RealCamResiduals.eval(RealCamResiduals.SKYLINE, item, st0).is_empty():
			left_out += 1
			continue
		_add_item(prob, RealCamResiduals.SKYLINE, "sky%d" % j, item)
	var n_dirs: int = (prob["items"] as Array).size()
	if n_dirs < SKY_MIN_DIRS:
		return _sky_refused(r, MSG_SKY_FEW, t0)
	if active.has(I_F):
		_add_item(prob, RealCamResiduals.PRIOR, "prior_fisheye", {"param": I_F, "value": slider_f, "sigma": F_SIGMA})
	if active.has(I_K1):
		_add_item(prob, RealCamResiduals.PRIOR, "prior_k1", {"param": I_K1, "value": 0.0, "sigma": K_SIGMA})
		_add_item(prob, RealCamResiduals.PRIOR, "prior_k2", {"param": I_K2, "value": 0.0, "sigma": K_SIGMA})

	var rows := _eval_all(prob, _state(prob, R, p))
	var cost := _cost(prob, rows)
	var dropped: Array = []
	var deficient := false
	while true:
		var lin := _linearise(prob, R, p, active, rows)
		if RealCamLinalg.cond_estimate(lin["A"], active.size(), true) <= COND_MAX:
			break
		var did := false
		for grp in DROP_ORDER:
			var ids: Array = grp[1]
			if active.has(ids[0]):
				for j in ids:
					active.erase(j)
				_drop_priors(prob, ids)
				dropped.append(str(grp[0]))
				did = true
				break
		if not did:
			deficient = true
			break
	if not dropped.is_empty():
		rows = _eval_all(prob, _state(prob, R, p))

	var level_log: Array = []
	var iters := 0
	var rejected := 0
	var max_iter_opt := int(opts.get("max_iter", 0))
	for li in levels.size():
		prob["sky_level"] = int(levels[li])
		rows = _eval_all(prob, _state(prob, R, p))
		cost = _cost(prob, rows)
		var per_level := max_iter_opt if max_iter_opt > 0 else (SKY_ITER_FINE if li == levels.size() - 1 else SKY_ITER_COARSE)
		var lm := _lm(prob, R, p, active, rows, cost, per_level, deficient)
		R = lm["R"]
		p = lm["p"]
		rows = lm["rows"]
		cost = float(lm["cost"])
		iters += int(lm["iterations"])
		rejected += int(lm["rejected_monotone"])
		var s2 := 0.0
		var c2 := 0
		for i in n_dirs:
			for v in (rows[i] as PackedFloat64Array):
				s2 += v * v
				c2 += 1
		level_log.append({"level": int(levels[li]), "iterations": int(lm["iterations"]),
			"rms_px": sqrt(s2 / float(maxi(c2, 1)))})

	var lin2 := _linearise(prob, R, p, active, rows)
	var sig := _sigmas(prob, R, p, active, lin2, rows)
	var sigma: Dictionary = sig["sigma"]
	var unsolved: Array = sig["unsolved"]
	var flagged := _outliers(prob, rows)
	var irls := _irls(prob, rows)
	var st_end := _state(prob, R, p)
	var lens_end: CameraLens = st_end["lens"]
	var res_list: Array = []
	var sum_in := 0.0
	var cnt_in := 0
	var sum_all := 0.0
	var n_out := 0
	for i in n_dirs:
		var e: Dictionary = (prob["items"] as Array)[i]
		var rr: PackedFloat64Array = rows[i]
		var entry := {"id": e["id"], "kind": RealCamResiduals.SKYLINE, "r": Array(rr), "w": float(irls[i]),
			"outlier": bool(flagged[i])}
		var d2: PackedFloat64Array = (e["item"] as Dictionary)["d"]
		var pc := RealCamLinalg.mat3_apply(R, d2[0], d2[1], d2[2])
		var q := RealCamResiduals.project_cam(lens_end, pc[0], pc[1], pc[2])
		if q[2] > 0.5:
			entry["proj"] = [q[0], q[1]]
		res_list.append(entry)
		sum_all += rr[0] * rr[0]
		if flagged[i]:
			n_out += 1
		else:
			sum_in += rr[0] * rr[0]
			cnt_in += 1
	var rms_in := sqrt(sum_in / float(cnt_in)) if cnt_in > 0 else 0.0
	var rms_all := sqrt(sum_all / float(n_dirs))
	var fit := rms_in <= DID_NOT_FIT_PX

	var out_rec := r.duplicate(true)
	var ang := angles_of_rot(R)
	var op: Dictionary = out_rec["pose"]
	op["heading_deg"] = ang[0]
	op["pitch_deg"] = ang[1]
	op["roll_deg"] = ang[2]
	var ol: Dictionary = out_rec["lens"]
	ol["f_px"] = lens_end.f
	ol["fisheye"] = lens_end.fisheye
	ol["k"] = [lens_end.k[0], lens_end.k[1], lens_end.k[2], lens_end.k[3]]
	var finite_sigma := {}
	for key in sigma.keys():
		if is_finite(float(sigma[key])):
			finite_sigma[key] = float(sigma[key])
	(out_rec["solve"] as Dictionary)["last"] = {
		"rms_px": rms_in, "n": n_dirs, "at": "", "sigma": finite_sigma, "source": "skyline",
		"params": {"heading_deg": ang[0], "pitch_deg": ang[1], "roll_deg": ang[2],
			"f_px": lens_end.f, "fisheye": lens_end.fisheye, "k1": lens_end.k[0], "k2": lens_end.k[1],
			"cx": lens_end.cx, "cy": lens_end.cy},
		"unsolved": unsolved.duplicate(), "outliers": n_out, "dropped": dropped.duplicate(),
	}
	var names: Array = []
	for j in active:
		names.append(PARAM_NAMES[j])
	var rel := RealCamLinalg.mat3_mul(R, RealCamLinalg.mat3_transpose(R0))
	var moved := rad_to_deg(acos(clampf((rel[0] + rel[4] + rel[8] - 1.0) * 0.5, -1.0, 1.0)))
	return {
		"ok": true, "kind": "skyline", "rec_out": RealCameraRecord.from_dict(out_rec), "rms_px": rms_in,
		"rms_all_px": rms_all, "n": n_dirs, "n_dirs": n_dirs, "n_left_out": left_out, "iterations": iters,
		"ms": float(Time.get_ticks_usec() - t0) * 0.001, "sigma": sigma, "residuals": res_list,
		"dropped": dropped, "unsolved": unsolved, "excluded": [], "active": names, "refused": [],
		"rejected_monotone": rejected, "cost": cost, "fit": fit, "outliers": n_out,
		"rot_moved_deg": moved, "needs_rerender": moved > SKY_RERENDER_DEG, "levels": level_log,
		"message": MSG_OK if fit else MSG_DID_NOT_FIT,
	}


static func _sky_refused(r: Dictionary, msg: String, t0: int) -> Dictionary:
	return {"ok": false, "kind": "skyline", "rec_out": r, "rms_px": 0.0, "rms_all_px": 0.0, "n": 0, "n_dirs": 0,
		"n_left_out": 0, "iterations": 0, "ms": float(Time.get_ticks_usec() - t0) * 0.001, "sigma": {},
		"residuals": [], "dropped": [], "unsolved": [], "excluded": [], "active": [], "refused": [msg],
		"rejected_monotone": 0, "cost": 0.0, "fit": false, "outliers": 0, "rot_moved_deg": 0.0,
		"needs_rerender": false, "levels": [], "message": msg}


# ---------------------------------------------------------------------------
# Init
# ---------------------------------------------------------------------------

## Horn's rotation from the pairs' world bearings to the lens's camera bearings.
static func horn_init(lens: CameraLens, c: PackedFloat64Array, pairs: Array) -> PackedFloat64Array:
	var wd := PackedFloat64Array()
	var cd := PackedFloat64Array()
	for it in pairs:
		var d: Dictionary = it
		var u := RealCamResiduals._v2(d.get("u"))
		var x = d.get("X")
		if u.is_empty() or not ((x is Array or x is PackedFloat64Array) and x.size() >= 3):
			continue
		var ray := RealCamResiduals.unproject(lens, u[0], u[1])
		if ray[3] < 0.5:
			continue
		var dx := float(x[0]) - c[0]
		var dy := float(x[1]) - c[1]
		var dz := float(x[2]) - c[2]
		var l := sqrt(dx * dx + dy * dy + dz * dz)
		if l <= 0.0:
			continue
		wd.append_array(PackedFloat64Array([dx / l, dy / l, dz / l]))
		cd.append_array(PackedFloat64Array([ray[0], ray[1], ray[2]]))
	return RealCamLinalg.horn_rotation(wd, cd)


## The focal length (and Horn's rotation at it) that best explains the pairs:
## a log-spaced scan over [0.3 f0, 3 f0], then a golden-section search of log f
## around the best sample. {f, R, cost}.
static func golden_f(lens: CameraLens, c: PackedFloat64Array, pairs: Array, huber: float = 2.0) -> Dictionary:
	var f0 := lens.f
	var lo := log(0.3 * f0)
	var hi := log(3.0 * f0)
	var best_i := 0
	var best_c := INF
	var samples := PackedFloat64Array()
	for i in GOLDEN_SCAN:
		var lf := lo + (hi - lo) * float(i) / float(GOLDEN_SCAN - 1)
		var cst := float(_f_cost(lens, c, pairs, lf, huber)["cost"])
		samples.append(cst)
		if cst < best_c:
			best_c = cst
			best_i = i
	var step := (hi - lo) / float(GOLDEN_SCAN - 1)
	var a := lo + step * float(maxi(best_i - 1, 0))
	var b := lo + step * float(mini(best_i + 1, GOLDEN_SCAN - 1))
	var gr := (sqrt(5.0) - 1.0) * 0.5
	var x1 := b - gr * (b - a)
	var x2 := a + gr * (b - a)
	var c1 := float(_f_cost(lens, c, pairs, x1, huber)["cost"])
	var c2 := float(_f_cost(lens, c, pairs, x2, huber)["cost"])
	for _i in 80:
		if b - a < 1.0e-9:
			break
		if c1 < c2:
			b = x2
			x2 = x1
			c2 = c1
			x1 = b - gr * (b - a)
			c1 = float(_f_cost(lens, c, pairs, x1, huber)["cost"])
		else:
			a = x1
			x1 = x2
			c1 = c2
			x2 = a + gr * (b - a)
			c2 = float(_f_cost(lens, c, pairs, x2, huber)["cost"])
	var best := _f_cost(lens, c, pairs, 0.5 * (a + b), huber)
	best["f"] = exp(0.5 * (a + b))
	return best


static func _f_cost(lens: CameraLens, c: PackedFloat64Array, pairs: Array, log_f: float, huber: float) -> Dictionary:
	var l := _lens_copy(lens)
	l.f = exp(log_f)
	var rot := horn_init(l, c, pairs)
	if rot.is_empty():
		return {"cost": INF, "R": rot}
	var st := {"R": rot, "C": c, "lens": l}
	var cost := 0.0
	for it in pairs:
		var rr := RealCamResiduals.eval(RealCamResiduals.POINT, it, st)
		if rr.is_empty():
			cost += 1.0e12
			continue
		cost += _huber(rr[0] * rr[0] + rr[1] * rr[1], huber)
	return {"cost": cost, "R": rot}


static func _lens_copy(l: CameraLens) -> CameraLens:
	var o := CameraLens.new()
	o.w = l.w
	o.h = l.h
	o.f = l.f
	o.cx = l.cx
	o.cy = l.cy
	o.fisheye = l.fisheye
	o.k = l.k.duplicate()
	o.near = l.near
	o.far = l.far
	return o


# ---------------------------------------------------------------------------
# The problem
# ---------------------------------------------------------------------------

static func _add_item(prob: Dictionary, kind: String, id: String, item: Dictionary) -> void:
	(prob["items"] as Array).append({"kind": kind, "id": id, "item": item})
	(prob["dims"] as Array).append(2 if (kind == RealCamResiduals.POINT or kind == RealCamResiduals.BODY) else 1)
	# An item may scale its kind's weight (a moon item: RealCamSky.MOON_WEIGHT).
	(prob["item_w"] as Array).append(float(RealCamResiduals.WEIGHT.get(kind, 1.0)) * maxf(float(item.get("weight", 1.0)), 0.0))


static func _drop_priors(prob: Dictionary, params: Array) -> void:
	var items: Array = prob["items"]
	for i in items.size():
		var e: Dictionary = items[i]
		if str(e["kind"]) == RealCamResiduals.PRIOR and params.has(int((e["item"] as Dictionary).get("param", -1))):
			(prob["item_w"] as Array)[i] = 0.0


## The residual state for rotation R and vector p.
static func _state(prob: Dictionary, r: PackedFloat64Array, p: PackedFloat64Array) -> Dictionary:
	var l := CameraLens.new()
	l.w = int(prob["w"])
	l.h = int(prob["h"])
	l.f = exp(p[I_LOGF])
	l.fisheye = p[I_F]
	var k34: PackedFloat64Array = prob["k34"]
	l.k = PackedFloat64Array([p[I_K1], p[I_K2], k34[0], k34[1]])
	l.cx = p[I_CX]
	l.cy = p[I_CY]
	l.near = float(prob["near"])
	l.far = float(prob["far"])
	return {"R": r, "C": PackedFloat64Array([p[I_PX], p[I_PY], p[I_PZ]]), "lens": l, "params": p,
		"sun_az_by_frame": prob["sun"], "water_level_y": prob["water"],
		"sky_pyr": prob.get("sky_pyr", {}), "sky_level": int(prob.get("sky_level", 0)),
		"lat": float(prob.get("lat", NAN)), "lon": float(prob.get("lon", NAN)),
		"clock_base_s": float(prob.get("clock_base", 0.0)), "body_cache": prob.get("body_cache", {})}


static func _eval_all(prob: Dictionary, st: Dictionary) -> Array:
	var rows: Array = []
	for e in prob["items"]:
		rows.append(RealCamResiduals.eval(str(e["kind"]), e["item"], st))
	return rows


static func _all_valid(rows: Array) -> bool:
	for rr in rows:
		if (rr as PackedFloat64Array).is_empty():
			return false
	return true


static func _huber(n2: float, d: float) -> float:
	var a := sqrt(n2)
	return 0.5 * n2 if a <= d else d * (a - 0.5 * d)


## The robust cost: Σ w_kind · ρ(|r_item|).
static func _cost(prob: Dictionary, rows: Array) -> float:
	var items: Array = prob["items"]
	var ws: Array = prob["item_w"]
	var d := float(prob["huber"])
	var c := 0.0
	for i in items.size():
		var w := float(ws[i])
		if w <= 0.0:
			continue
		var rr: PackedFloat64Array = rows[i]
		var n2 := 0.0
		for v in rr:
			n2 += v * v
		match str(RealCamResiduals.LOSS.get(str((items[i] as Dictionary)["kind"]), "")):
			"huber":
				c += w * _huber(n2, d)
			"cauchy":
				c += w * 0.5 * CAUCHY_PX * CAUCHY_PX * log(1.0 + n2 / (CAUCHY_PX * CAUCHY_PX))
			_:
				c += w * 0.5 * n2
	return c


## Per-item total weight: the kind's weight times the IRLS weight of its loss.
static func _irls(prob: Dictionary, rows: Array) -> PackedFloat64Array:
	var items: Array = prob["items"]
	var ws: Array = prob["item_w"]
	var d := float(prob["huber"])
	var out := PackedFloat64Array()
	out.resize(items.size())
	for i in items.size():
		var w := float(ws[i])
		var rr: PackedFloat64Array = rows[i]
		var n2 := 0.0
		for v in rr:
			n2 += v * v
		match str(RealCamResiduals.LOSS.get(str((items[i] as Dictionary)["kind"]), "")):
			"huber":
				var a := sqrt(n2)
				if a > d:
					w *= d / a
			"cauchy":
				w /= 1.0 + n2 / (CAUCHY_PX * CAUCHY_PX)
		out[i] = w
	return out


## The state with param j moved by h (rotation params rotate R in the camera frame).
static func _moved(prob: Dictionary, r: PackedFloat64Array, p: PackedFloat64Array, j: int, h: float) -> Dictionary:
	if j < 3:
		var w := PackedFloat64Array([0.0, 0.0, 0.0])
		w[j] = h
		return _state(prob, RealCamLinalg.mat3_mul(RealCamLinalg.rot_exp(w[0], w[1], w[2]), r), p)
	var q := p.duplicate()
	q[j] += h
	return _state(prob, r, q)


## {A: JᵀWJ, g: JᵀWr, J (flat, m x n), wrow, rvec, m} at (R, p) for the active params.
static func _linearise(prob: Dictionary, r: PackedFloat64Array, p: PackedFloat64Array, active: Array, rows: Array) -> Dictionary:
	var n := active.size()
	var dims: Array = prob["dims"]
	var offs := PackedInt32Array()
	var m := 0
	for dm in dims:
		offs.append(m)
		m += int(dm)
	var jac := PackedFloat64Array()
	jac.resize(m * n)
	jac.fill(0.0)
	for c in n:
		var j: int = active[c]
		var h := float(FD_STEP[j])
		var rp := _eval_all(prob, _moved(prob, r, p, j, h))
		var rm := _eval_all(prob, _moved(prob, r, p, j, -h))
		for i in rows.size():
			var a: PackedFloat64Array = rp[i]
			var b: PackedFloat64Array = rm[i]
			if a.size() != int(dims[i]) or b.size() != int(dims[i]):
				continue
			for k in a.size():
				jac[(offs[i] + k) * n + c] = (a[k] - b[k]) / (2.0 * h)
	var w := _irls(prob, rows)
	var wrow := PackedFloat64Array()
	wrow.resize(m)
	var rvec := PackedFloat64Array()
	rvec.resize(m)
	rvec.fill(0.0)
	for i in rows.size():
		var rr: PackedFloat64Array = rows[i]
		for k in int(dims[i]):
			wrow[offs[i] + k] = w[i] if rr.size() == int(dims[i]) else 0.0
			rvec[offs[i] + k] = rr[k] if rr.size() == int(dims[i]) else 0.0
	var am := PackedFloat64Array()
	am.resize(n * n)
	am.fill(0.0)
	var g := PackedFloat64Array()
	g.resize(n)
	g.fill(0.0)
	for row in m:
		var wr := wrow[row]
		if wr == 0.0:
			continue
		var base := row * n
		for a2 in n:
			var ja := jac[base + a2]
			if ja == 0.0:
				continue
			g[a2] += wr * ja * rvec[row]
			for b2 in range(a2, n):
				am[a2 * n + b2] += wr * ja * jac[base + b2]
	for a3 in n:
		for b3 in range(a3 + 1, n):
			am[b3 * n + a3] = am[a3 * n + b3]
	return {"A": am, "g": g, "J": jac, "wrow": wrow, "rvec": rvec, "m": m}


## The scaling vector s_j = 1 / sqrt(A_jj) (0 for a param the data cannot see).
static func _scales(am: PackedFloat64Array, n: int) -> PackedFloat64Array:
	var s := PackedFloat64Array()
	s.resize(n)
	var dmax := 0.0
	for j in n:
		dmax = maxf(dmax, am[j * n + j])
	for j in n:
		var d := am[j * n + j]
		s[j] = 1.0 / sqrt(d) if d > dmax * 1.0e-30 and d > 0.0 else 0.0
	return s


## The Marquardt step. Normal: Cholesky, then Gauss. Deficient: truncated eigen
## in the scaled space, so a direction the data cannot see does not move.
static func _step(am: PackedFloat64Array, g: PackedFloat64Array, n: int, lam: float, deficient: bool) -> PackedFloat64Array:
	if not deficient:
		var m := am.duplicate()
		var b := PackedFloat64Array()
		b.resize(n)
		for j in n:
			m[j * n + j] = am[j * n + j] * (1.0 + lam)
			b[j] = -g[j]
		var x := RealCamLinalg.cholesky_solve(m, n, b)
		if x.is_empty():
			x = RealCamLinalg.gauss_solve(m, n, b)
		return x
	var s := _scales(am, n)
	var as_ := PackedFloat64Array()
	as_.resize(n * n)
	for i in n:
		for j in n:
			as_[i * n + j] = am[i * n + j] * s[i] * s[j]
	var eig := RealCamLinalg.jacobi_eigen_sym(as_, n)
	var vals: PackedFloat64Array = eig["values"]
	var vecs: PackedFloat64Array = eig["vectors"]
	var thr := vals[0] * (1.0 / COND_MAX)
	var ds := PackedFloat64Array()
	ds.resize(n)
	ds.fill(0.0)
	for k in n:
		if not (vals[k] > thr):
			continue
		var proj := 0.0
		for i in n:
			proj += vecs[i * n + k] * s[i] * g[i]
		var coef := -proj / (vals[k] + lam)
		for i in n:
			ds[i] += coef * vecs[i * n + k]
	var out := PackedFloat64Array()
	out.resize(n)
	for i in n:
		out[i] = ds[i] * s[i]
	return out


## True while D stays increasing out to the image's farthest corner.
static func corners_monotone(lens: CameraLens) -> bool:
	var zero_k := lens.k[0] == 0.0 and lens.k[1] == 0.0 and lens.k[2] == 0.0 and lens.k[3] == 0.0
	if zero_k and lens.fisheye >= 0.0 and lens.fisheye <= 1.0:
		return true
	var target := lens.corner_rd()
	var cap := RealCamResiduals.THETA_CAP if lens.fisheye >= 1.0 else RealCamResiduals.PINHOLE_EDGE
	var t := 0.0
	while t < cap:
		t = minf(t + CORNER_STEP, cap)
		if lens.dD(t) <= 0.0:
			return false
		if lens.D(t) >= target:
			return true
	return false


static func _lm(prob: Dictionary, r: PackedFloat64Array, p: PackedFloat64Array, active: Array, rows: Array,
		cost: float, max_iter: int, deficient: bool) -> Dictionary:
	var n := active.size()
	var lam := LAMBDA0
	var iters := 0
	var rejected_monotone := 0
	var curve_moves := active.has(I_F) or active.has(I_K1) or active.has(I_LOGF) or active.has(I_CX)
	var wpx := float(prob["w"])
	var done := false
	while iters < max_iter and not done:
		iters += 1
		var lin := _linearise(prob, r, p, active, rows)
		var am: PackedFloat64Array = lin["A"]
		var g: PackedFloat64Array = lin["g"]
		var accepted := false
		while not accepted:
			if lam > LAMBDA_MAX:
				done = true
				break
			var d := _step(am, g, n, lam, deficient)
			if d.is_empty():
				lam *= 10.0
				continue
			var r2 := r
			var p2 := p.duplicate()
			var dn := 0.0
			for c in n:
				dn += d[c] * d[c]
			dn = sqrt(dn)
			var w := PackedFloat64Array([0.0, 0.0, 0.0])
			for c in n:
				var j: int = active[c]
				if j < 3:
					w[j] = d[c]
				else:
					p2[j] += d[c]
			if active.has(0) or active.has(1) or active.has(2):
				r2 = RealCamLinalg.mat3_mul(RealCamLinalg.rot_exp(w[0], w[1], w[2]), r)
			p2[I_F] = clampf(p2[I_F], 0.0, 1.0)
			var f2 := exp(p2[I_LOGF])
			if f2 < F_MIN_FRAC * wpx or f2 > F_MAX_FRAC * wpx:
				lam *= 10.0
				continue
			var st2 := _state(prob, r2, p2)
			if curve_moves and not corners_monotone(st2["lens"]):
				rejected_monotone += 1
				lam *= 10.0
				continue
			var rows2 := _eval_all(prob, st2)
			if not _all_valid_like(rows, rows2):
				lam *= 10.0
				continue
			var cost2 := _cost(prob, rows2)
			if cost2 < cost:
				var rel := (cost - cost2) / maxf(cost, 1.0e-300)
				r = r2
				p = p2
				rows = rows2
				cost = cost2
				lam = maxf(lam / 10.0, 1.0e-12)
				accepted = true
				if rel < REL_COST_STOP or dn < STEP_STOP:
					done = true
			else:
				if dn < STEP_STOP:
					done = true
					break
				lam *= 10.0
	return {"R": r, "p": p, "rows": rows, "cost": cost, "iterations": iters, "rejected_monotone": rejected_monotone}


## Every item evaluable before is still evaluable.
static func _all_valid_like(before: Array, after: Array) -> bool:
	for i in before.size():
		if not (before[i] as PackedFloat64Array).is_empty() and (after[i] as PackedFloat64Array).is_empty():
			return false
	return true


## Outlier flags per item: norm > max(8 px, 3 · 1.4826 · MAD) (measurement kinds only).
static func _outliers(prob: Dictionary, rows: Array) -> Array:
	var items: Array = prob["items"]
	var norms := PackedFloat64Array()
	var idx := PackedInt32Array()
	for i in items.size():
		if str((items[i] as Dictionary)["kind"]) == RealCamResiduals.PRIOR or float((prob["item_w"] as Array)[i]) <= 0.0:
			continue
		var n2 := 0.0
		for v in (rows[i] as PackedFloat64Array):
			n2 += v * v
		norms.append(sqrt(n2))
		idx.append(i)
	var out: Array = []
	out.resize(items.size())
	out.fill(false)
	if norms.is_empty():
		return out
	var med := _median(norms)
	var dev := PackedFloat64Array()
	for v in norms:
		dev.append(absf(v - med))
	var thr := maxf(OUTLIER_MIN_PX, 3.0 * 1.4826 * _median(dev))
	for k in norms.size():
		if norms[k] > thr:
			out[idx[k]] = true
	return out


static func _median(a: PackedFloat64Array) -> float:
	var s := a.duplicate()
	s.sort()
	var n := s.size()
	if n == 0:
		return 0.0
	return s[n / 2] if n % 2 == 1 else 0.5 * (s[n / 2 - 1] + s[n / 2])


## σ per reported quantity from σ̂² (JᵀWJ)⁺ (a truncated pseudo-inverse in the
## scaled space: a direction the data cannot see has σ = INF). {sigma, unsolved}.
static func _sigmas(prob: Dictionary, r: PackedFloat64Array, p: PackedFloat64Array, active: Array,
		lin: Dictionary, rows: Array) -> Dictionary:
	var n := active.size()
	var am: PackedFloat64Array = lin["A"]
	var wrow: PackedFloat64Array = lin["wrow"]
	var rvec: PackedFloat64Array = lin["rvec"]
	var chi2 := 0.0
	var m_used := 0
	for i in wrow.size():
		if wrow[i] > 0.0:
			chi2 += wrow[i] * rvec[i] * rvec[i]
			m_used += 1
	var s2 := chi2 / float(maxi(m_used - n, 1))
	var s := _scales(am, n)
	var as_ := PackedFloat64Array()
	as_.resize(n * n)
	for i in n:
		for j in n:
			as_[i * n + j] = am[i * n + j] * s[i] * s[j]
	var eig := RealCamLinalg.jacobi_eigen_sym(as_, n)
	var vals: PackedFloat64Array = eig["values"]
	var vecs: PackedFloat64Array = eig["vectors"]
	var thr := vals[0] / COND_MAX if n > 0 else 0.0
	var sigma := {}
	var unsolved: Array = []
	# The angles' gradients with respect to δω (central differences).
	var grads := {}
	var hr := 1.0e-6
	var ang_g: Array = [PackedFloat64Array(), PackedFloat64Array(), PackedFloat64Array()]
	for q in 3:
		ang_g[q].resize(n)
		ang_g[q].fill(0.0)
	for c in n:
		var j: int = active[c]
		if j >= 3:
			continue
		var w1 := PackedFloat64Array([0.0, 0.0, 0.0])
		w1[j] = hr
		var a1 := angles_of_rot(RealCamLinalg.mat3_mul(RealCamLinalg.rot_exp(w1[0], w1[1], w1[2]), r))
		w1[j] = -hr
		var a2 := angles_of_rot(RealCamLinalg.mat3_mul(RealCamLinalg.rot_exp(w1[0], w1[1], w1[2]), r))
		for q in 3:
			var dlt := a1[q] - a2[q]
			if q == 0:
				dlt = wrapf(dlt, -180.0, 180.0)
			ang_g[q][c] = dlt / (2.0 * hr)
	grads["heading"] = ang_g[0]
	grads["pitch"] = ang_g[1]
	grads["roll"] = ang_g[2]
	var f_now := exp(p[I_LOGF])
	var names := {I_LOGF: ["f_px", f_now], I_F: ["fisheye", 1.0], I_K1: ["k1", 1.0], I_K2: ["k2", 1.0],
		I_CX: ["cx", 1.0], I_CY: ["cy", 1.0], I_PX: ["pos_x", 1.0], I_PY: ["pos_y", 1.0], I_PZ: ["pos_z", 1.0],
		I_CLOCK: ["clock_offset_s", 1.0]}
	for c in n:
		var j: int = active[c]
		if names.has(j):
			var gv := PackedFloat64Array()
			gv.resize(n)
			gv.fill(0.0)
			gv[c] = float(names[j][1])
			grads[str(names[j][0])] = gv
	for key in grads.keys():
		var gv: PackedFloat64Array = grads[key]
		var gs := PackedFloat64Array()
		gs.resize(n)
		var gnorm := 0.0
		var blind := false
		for i in n:
			gs[i] = gv[i] * s[i]
			gnorm += gs[i] * gs[i]
			if s[i] == 0.0 and absf(gv[i]) > 0.0:
				blind = true
		gnorm = sqrt(gnorm)
		var var_ := 0.0
		for k in n:
			var proj := 0.0
			for i in n:
				proj += gs[i] * vecs[i * n + k]
			if vals[k] > thr:
				var_ += proj * proj / vals[k]
			elif absf(proj) > 1.0e-6 * maxf(gnorm, 1.0e-300):
				blind = true
		var sg := INF if blind else sqrt(s2 * var_)
		sigma[key] = sg
		if not is_finite(sg):
			unsolved.append(key)
	unsolved.sort()
	return {"sigma": sigma, "unsolved": unsolved}
