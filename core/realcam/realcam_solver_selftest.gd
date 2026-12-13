extends SceneTree

## Offline deterministic selftest for the real camera SOLVER (F-052 slice 4,
## plans/REAL_CAMERA_MATCH_PLAN.md §1.7): RealCamLinalg, RealCamResiduals,
## RealCamSolver.
##
## Synthetic data only, seeded RNG, made-up coordinates: the truth camera stands
## at (0, 12, 0) site metres, heading 250°, pitch −3°, roll 1.2°, f = 900 px,
## F = 1, k1 = 0.04, 1920 × 1080. What it freezes: the float64 pose maths
## against RealCamPose, the residual lens maths against CameraLens, the linear
## algebra, the dip pin, the clicked-pair solve (curve F with two gross
## outliers, curve k12 to the corners), Horn alone, the golden-section f, the
## horizon (pitch / roll solved, heading NOT reported as solved), horizon +
## shadow (heading from the sun), the refusals, the priors, determinism and
## the time budget.
##
## Carries EXPECTED_CHECKS because a Godot runtime error aborts the enclosing
## test function while the suite still prints PASS.
##
## Run: Godot.exe.exe --headless --path . --import   (once, new class_names)
##      Godot.exe.exe --headless --path . --script core/realcam/realcam_solver_selftest.gd

const EXPECTED_CHECKS := 61
const W := 1920
const H := 1080
const TRUTH_HEADING := 250.0
const TRUTH_PITCH := -3.0
const TRUTH_ROLL := 1.2
const TRUTH_F := 900.0
const TRUTH_K1 := 0.04
const BUDGET_MS := 200.0

var _fails := 0
var _checks := 0
var _timings: Dictionary = {}
var _rng := RandomNumberGenerator.new()


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _near(a: float, b: float, eps: float) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	_test_pose_maths()
	_test_lens_mirror()
	_test_linalg()
	_test_residual_kinds()
	_test_points_curve_f()
	_test_points_k12()
	_test_horn_and_golden()
	_test_horizon()
	_test_shadow()
	_test_refusals()
	_test_monotone()
	_test_priors()
	_test_determinism_and_time()
	print("REALCAM SOLVER TIMINGS  %s" % [_timings])
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: check count drifted: expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _fails == 0:
		print("REALCAM SOLVER SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("REALCAM SOLVER SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


# -- Fixtures -------------------------------------------------------------------------------

func _truth_lens(k1: float = TRUTH_K1) -> CameraLens:
	return CameraLens.make(W, H, TRUTH_F, 1.0, [k1, 0.0, 0.0, 0.0])


func _truth_state(lens: CameraLens = null) -> Dictionary:
	return {"R": RealCamSolver.rot_of_angles(TRUTH_HEADING, TRUTH_PITCH, TRUTH_ROLL),
		"C": PackedFloat64Array([0.0, 12.0, 0.0]), "lens": lens if lens != null else _truth_lens(),
		"params": PackedFloat64Array(), "sun_az_by_frame": {}, "water_level_y": NAN}


## World point seen by the truth camera at image pixel (u, v), `depth` metres out.
func _world_at(st: Dictionary, u: float, v: float, depth: float) -> Array:
	var d := RealCamResiduals.world_ray(st, u, v)
	var c: PackedFloat64Array = st["C"]
	return [c[0] + depth * d[0], c[1] + depth * d[1], c[2] + depth * d[2]]


## Pairs at the given pixels, depths log-uniform in [d_lo, d_hi], Gaussian pixel
## noise, `outliers` = indices given +40 px in u.
func _pairs(st: Dictionary, px: Array, d_lo: float, d_hi: float, noise: float, outliers: Array = []) -> Array:
	var out: Array = []
	for i in px.size():
		var q: Array = px[i]
		var depth := exp(_rng.randf_range(log(d_lo), log(d_hi)))
		var x := _world_at(st, float(q[0]), float(q[1]), depth)
		var pr := RealCamResiduals.project_world(st, float(x[0]), float(x[1]), float(x[2]))
		var u := pr[0] + (_rng.randfn(0.0, noise) if noise > 0.0 else 0.0)
		var v := pr[1] + (_rng.randfn(0.0, noise) if noise > 0.0 else 0.0)
		if outliers.has(i):
			u += 40.0
		out.append({"id": "p%d" % (i + 1), "u": [u, v], "X": x, "hit": "terrain", "frame": 0, "on": true})
	return out


func _record(heading: float, pitch: float, roll: float, f: float, fisheye: float, k: Array, curve: String,
		principal: bool = false, position: bool = false) -> Dictionary:
	var r := RealCameraRecord.defaults()
	r["id"] = "rc_0000abcd"
	var pose: Dictionary = r["pose"]
	pose["site"] = [0.0, 12.0, 0.0]
	pose["heading_deg"] = heading
	pose["pitch_deg"] = pitch
	pose["roll_deg"] = roll
	var lens: Dictionary = r["lens"]
	lens["f_px"] = f
	lens["fisheye"] = fisheye
	lens["k"] = k
	var flags: Dictionary = (r["solve"] as Dictionary)["flags"]
	flags["curve"] = curve
	flags["principal"] = principal
	flags["position"] = position
	return RealCameraRecord.from_dict(r)


func _init_record(curve: String) -> Dictionary:
	return _record(TRUTH_HEADING + 6.0, TRUTH_PITCH - 4.0, 0.0, TRUTH_F * 1.2, 0.5, [0.0, 0.0, 0.0, 0.0], curve)


func _items(pairs: Array, horizon: Array = [], shadows: Array = [], facts: Dictionary = {}, flags: Dictionary = {}) -> Dictionary:
	return {"pairs": pairs, "horizon": horizon, "shadows": shadows, "facts": facts, "flags": flags}


func _ang_err(rec: Dictionary) -> PackedFloat64Array:
	var p: Dictionary = rec["pose"]
	return PackedFloat64Array([
		absf(wrapf(float(p["heading_deg"]) - TRUTH_HEADING, -180.0, 180.0)),
		absf(float(p["pitch_deg"]) - TRUTH_PITCH),
		absf(float(p["roll_deg"]) - TRUTH_ROLL)])


func _residual_of(res: Dictionary, id: String) -> Dictionary:
	for e in res["residuals"]:
		if str((e as Dictionary)["id"]) == id:
			return e
	return {}


const PX_CENTRAL := [[960, 540], [640, 330], [1280, 330], [640, 750], [1280, 750], [960, 260], [960, 820],
	[500, 540], [1420, 540], [820, 520], [1100, 610], [1050, 380]]
const PX_CORNERS := [[960, 540], [80, 70], [1840, 70], [80, 1010], [1840, 1010], [480, 270], [1440, 270],
	[480, 810], [1440, 810], [960, 120], [960, 960], [150, 540], [1770, 540], [1200, 500]]


# -- Pose maths -------------------------------------------------------------------------------

func _test_pose_maths() -> void:
	var worst := 0.0
	var worst_rt := 0.0
	for hpr in [[250.0, -3.0, 1.2], [10.0, 20.0, -30.0], [359.0, -60.0, 170.0], [90.0, 0.0, 0.0]]:
		var r := RealCamSolver.rot_of_angles(hpr[0], hpr[1], hpr[2])
		var b := RealCamPose.basis_of(hpr[0], hpr[1], hpr[2])
		var cols := [b.x, b.y, b.z]
		for i in 3:
			var col: Vector3 = cols[i]
			worst = maxf(worst, absf(r[i * 3] - col.x) + absf(r[i * 3 + 1] - col.y) + absf(r[i * 3 + 2] - col.z))
		var back := RealCamSolver.angles_of_rot(r)
		worst_rt = maxf(worst_rt, absf(wrapf(back[0] - hpr[0], -180.0, 180.0)) + absf(back[1] - hpr[1]) + absf(back[2] - hpr[2]))
	_check("pose: rot_of_angles rows = RealCamPose.basis_of columns (float32 tolerance)", worst < 2e-6, "%s" % worst)
	_check("pose: angles_of_rot round trip (float64)", worst_rt < 1e-9, "%s" % worst_rt)
	var e := RealCamLinalg.rot_exp(0.1, -0.2, 0.3)
	_check("linalg: rot_exp angle = |w|", _near(RealCamLinalg.rot_angle_between(PackedFloat64Array([1, 0, 0, 0, 1, 0, 0, 0, 1]), e), sqrt(0.14), 1e-12))


# -- Residual lens maths vs CameraLens ------------------------------------------------------------

func _test_lens_mirror() -> void:
	var worst_p := 0.0
	var worst_u := 0.0
	for lens in [_truth_lens(), CameraLens.make(W, H, 1000.0, 0.5, [0.0, 0.0, 0.0, 0.0]), CameraLens.make(W, H, 1000.0, 0.0)]:
		var l: CameraLens = lens
		for pt in [[0.3, 0.2, -1.0], [-0.8, 0.4, -1.0], [0.05, -0.6, -0.7], [1.2, 0.5, -1.0]]:
			var a := RealCamResiduals.project_cam(l, pt[0], pt[1], pt[2])
			var b := l.project_cam(pt[0], pt[1], pt[2])
			if b[2] > 0.5:
				worst_p = maxf(worst_p, absf(a[0] - b[0]) + absf(a[1] - b[1]))
		for px in [[100.0, 80.0], [960.0, 540.0], [1500.0, 900.0], [1910.0, 20.0]]:
			var c := RealCamResiduals.unproject(l, px[0], px[1])
			var d := l.unproject(px[0], px[1])
			if d[3] > 0.5:
				worst_u = maxf(worst_u, absf(c[0] - d[0]) + absf(c[1] - d[1]) + absf(c[2] - d[2]))
	_check("residuals: project_cam = CameraLens.project_cam (pinhole, blend, KB)", worst_p < 1e-9, "%s" % worst_p)
	_check("residuals: unproject = CameraLens.unproject", worst_u < 1e-10, "%s" % worst_u)


# -- Linear algebra --------------------------------------------------------------------------------

func _test_linalg() -> void:
	var a := PackedFloat64Array([4.0, 2.0, 0.6, 2.0, 5.0, 1.0, 0.6, 1.0, 3.0])
	var b := PackedFloat64Array([1.0, 2.0, 3.0])
	var x := RealCamLinalg.cholesky_solve(a, 3, b)
	var resid := 0.0
	for i in 3:
		resid += absf(a[i * 3] * x[0] + a[i * 3 + 1] * x[1] + a[i * 3 + 2] * x[2] - b[i])
	_check("linalg: cholesky_solve solves an SPD system", x.size() == 3 and resid < 1e-12, "%s" % resid)
	_check("linalg: cholesky_solve is empty on an indefinite matrix",
		RealCamLinalg.cholesky_solve(PackedFloat64Array([1.0, 2.0, 2.0, 1.0]), 2, PackedFloat64Array([1.0, 1.0])).is_empty())
	var g := PackedFloat64Array([0.0, 2.0, 1.0, 1.0, 1.0, 0.0, 3.0, 0.0, 1.0])
	var y := RealCamLinalg.gauss_solve(g, 3, b)
	var resid_g := 0.0
	for i in 3:
		resid_g += absf(g[i * 3] * y[0] + g[i * 3 + 1] * y[1] + g[i * 3 + 2] * y[2] - b[i])
	_check("linalg: gauss_solve with a zero first pivot", y.size() == 3 and resid_g < 1e-12, "%s" % resid_g)
	var inv := RealCamLinalg.invert_spd(a, 3)
	var off := 0.0
	for i in 3:
		for j in 3:
			var s := 0.0
			for k in 3:
				s += a[i * 3 + k] * inv[k * 3 + j]
			off += absf(s - (1.0 if i == j else 0.0))
	_check("linalg: invert_spd · A = I", off < 1e-12, "%s" % off)
	var eig := RealCamLinalg.jacobi_eigen_sym(PackedFloat64Array([2.0, 1.0, 1.0, 2.0]), 2)
	var ev: PackedFloat64Array = eig["values"]
	_check("linalg: jacobi eigenvalues of [[2,1],[1,2]] = 3, 1", _near(ev[0], 3.0, 1e-12) and _near(ev[1], 1.0, 1e-12), str(ev))
	_check("linalg: cond_estimate of diag(1, 1e-12) after scaling is 1, unscaled 1e12",
		_near(RealCamLinalg.cond_estimate(PackedFloat64Array([1.0, 0.0, 0.0, 1e-12]), 2, true), 1.0, 1e-9)
		and _near(RealCamLinalg.cond_estimate(PackedFloat64Array([1.0, 0.0, 0.0, 1e-12]), 2, false) / 1e12, 1.0, 1e-6))


# -- Residual kinds ---------------------------------------------------------------------------------

func _test_residual_kinds() -> void:
	_check("dip: h = 10 m gives 0.0016526 rad", _near(RealCamResiduals.dip(10.0), 0.0016526, 1e-7), "%.8f" % RealCamResiduals.dip(10.0))
	_check("dip: h = 10 m is 0.0947 degrees", _near(rad_to_deg(RealCamResiduals.dip(10.0)), 0.0947, 1e-4))
	var st := _truth_state()
	# Slice 5: the body residual is real. Without a site it is empty; with one and a camera aimed at the
	# sun it is two numbers that vanish at the sun's own pixel (the full pins live in realcam_sky_selftest).
	var bt := 1774211377.0  # 2026-03-22T20:29:37Z at the fixture site (48.4321, -122.1234)
	var b_az := RealCamSky.body_azel(RealCamSky.SUN, 48.4321, -122.1234, bt)
	var bst := _truth_state()
	bst["R"] = RealCamSolver.rot_of_angles(float(b_az["az"]), float(b_az["el"]), 0.0)
	var b_item := {"u": [959.5, 539.5], "body": "sun", "t": bt, "frame": 0}
	var b_none := RealCamResiduals.eval(RealCamResiduals.BODY, b_item, bst)
	bst["lat"] = 48.4321
	bst["lon"] = -122.1234
	var b_res := RealCamResiduals.eval(RealCamResiduals.BODY, b_item, bst)
	_check("residuals: body is empty with no site and 2 values, ~0 at the principal point, when aimed at the sun",
		b_none.is_empty() and b_res.size() == 2 and absf(b_res[0]) < 0.5 and absf(b_res[1]) < 0.5,
		"%s %s" % [b_none, b_res])
	_check("residuals: skyline with no direction and no pyramid is empty (the real kind is pinned in realcam_skyline_selftest)", RealCamResiduals.eval(RealCamResiduals.SKYLINE, {}, st).is_empty())
	var x := _world_at(st, 700.0, 400.0, 250.0)
	var r := RealCamResiduals.eval(RealCamResiduals.POINT, {"u": [700.0, 400.0], "X": x}, st)
	_check("residuals: a point through the truth camera has a zero residual", r.size() == 2 and absf(r[0]) + absf(r[1]) < 1e-8, str(r))
	var st2 := st.duplicate()
	st2["params"] = PackedFloat64Array([0, 0, 0, 0, 0.7, 0, 0, 0, 0, 0, 0, 0, 0])
	var pr := RealCamResiduals.eval(RealCamResiduals.PRIOR, {"param": 4, "value": 0.5, "sigma": 0.5}, st2)
	_check("residuals: prior = (param − prior) / σ", pr.size() == 1 and _near(pr[0], 0.4, 1e-12), str(pr))


# -- Points -----------------------------------------------------------------------------------------

func _test_points_curve_f() -> void:
	_rng.seed = 52001
	var st := _truth_state()
	var pairs := _pairs(st, PX_CENTRAL, 30.0, 3000.0, 0.5, [4, 9])
	var rec := _init_record("F")
	var pl := RealCamSolver.plan(rec, _items(pairs))
	_check("curve F: plan activates rotation, log f and F", pl["ok"] and Array(pl["active"]) == [0, 1, 2, 3, 4], str(pl["active"]))
	var res := RealCamSolver.solve(rec, _items(pairs))
	_timings["curve_f_ms"] = snappedf(float(res["ms"]), 0.1)
	var out: Dictionary = res["rec_out"]
	var e := _ang_err(out)
	var f := float((out["lens"] as Dictionary)["f_px"])
	print("curve F: heading err %.4f°, pitch err %.4f°, roll err %.4f°, f %.2f, F %.4f, inlier rms %.3f px, %d iterations" % [
		e[0], e[1], e[2], f, float((out["lens"] as Dictionary)["fisheye"]), float(res["rms_px"]), int(res["iterations"])])
	_check("curve F: solved ok", bool(res["ok"]), str(res["message"]))
	_check("curve F: angles within 0.05°", e[0] < 0.05 and e[1] < 0.05 and e[2] < 0.05, str(e))
	_check("curve F: f within 0.5 %", absf(f / TRUTH_F - 1.0) < 0.005, "%.3f" % f)
	_check("curve F: inlier RMS < 0.8 px", float(res["rms_px"]) < 0.8, "%.3f" % float(res["rms_px"]))
	_check("curve F: both gross outliers flagged",
		bool(_residual_of(res, "p5").get("outlier", false)) and bool(_residual_of(res, "p10").get("outlier", false)))
	_check("curve F: no inlier flagged", int(res["outliers"]) == 2, "%d" % int(res["outliers"]))
	_check("curve F: solve.last carries the RMS", _near(float(((out["solve"] as Dictionary)["last"] as Dictionary)["rms_px"]), float(res["rms_px"]), 1e-12))


func _test_points_k12() -> void:
	_rng.seed = 52002
	var st := _truth_state()
	var pairs := _pairs(st, PX_CORNERS, 30.0, 3000.0, 0.5)
	var rec := _init_record("k12")
	var pl := RealCamSolver.plan(rec, _items(pairs))
	_check("k12: plan activates k1, k2 (8 pairs, 2 beyond 60 %)", Array(pl["active"]).has(5) and Array(pl["active"]).has(6), str(pl["active"]))
	var res := RealCamSolver.solve(rec, _items(pairs))
	_timings["k12_ms"] = snappedf(float(res["ms"]), 0.1)
	var out: Dictionary = res["rec_out"]
	var k1 := float(((out["lens"] as Dictionary)["k"] as Array)[0])
	var e := _ang_err(out)
	print("k12: k1 %.5f, k2 %.5f, f %.2f, heading err %.4f°, rms %.3f px" % [k1, float(((out["lens"] as Dictionary)["k"] as Array)[1]),
		float((out["lens"] as Dictionary)["f_px"]), e[0], float(res["rms_px"])])
	_check("k12: F pinned to 1", _near(float((out["lens"] as Dictionary)["fisheye"]), 1.0, 0.0))
	_check("k12: k1 within 0.01", absf(k1 - TRUTH_K1) < 0.01, "%.5f" % k1)
	_check("k12: the corners stay inside the lens's monotonic range", RealCameraRecord.lens_of(out).corners_in_range())


# -- Init ---------------------------------------------------------------------------------------------

func _test_horn_and_golden() -> void:
	_rng.seed = 52003
	var st := _truth_state()
	var pairs := _pairs(st, PX_CENTRAL, 30.0, 3000.0, 0.0)
	var r := RealCamSolver.horn_init(_truth_lens(), st["C"], pairs)
	var err := RealCamLinalg.rot_angle_between(r, st["R"])
	_check("horn: rotation within 1e-6 rad with no noise (f at truth)", r.size() == 9 and err < 1e-6, "%s rad" % err)
	var l2 := _truth_lens()
	l2.f = TRUTH_F * 2.0
	var g := RealCamSolver.golden_f(l2, st["C"], pairs, 2.0)
	print("golden: f %.3f from a x2 start" % float(g["f"]))
	_check("golden: f within 2 % from a x2 start", absf(float(g["f"]) / TRUTH_F - 1.0) < 0.02, "%.3f" % float(g["f"]))


# -- Horizon ------------------------------------------------------------------------------------------

func _horizon_items(st: Dictionary, offsets: Array) -> Array:
	var dp := RealCamResiduals.dip(10.0)
	var out: Array = []
	for i in offsets.size():
		var az := deg_to_rad(TRUTH_HEADING + float(offsets[i]))
		var ce := cos(-dp)
		var d := PackedFloat64Array([ce * sin(az), sin(-dp), -ce * cos(az)])
		var c := RealCamLinalg.mat3_apply(st["R"], d[0], d[1], d[2])
		var q := RealCamResiduals.project_cam(st["lens"], c[0], c[1], c[2])
		out.append({"id": "h%d" % (i + 1), "u": [q[0], q[1]], "frame": 0, "on": true})
	return out


func _horizon_record() -> Dictionary:
	return _record(TRUTH_HEADING + 6.0, TRUTH_PITCH - 4.0, 0.0, TRUTH_F, 1.0, [TRUTH_K1, 0.0, 0.0, 0.0], "off")


func _test_horizon() -> void:
	var st := _truth_state()
	var facts := {"water_level_y": 2.0}
	var flags := {"focal": false, "curve": "off"}
	for n_pts in [8, 3]:
		var offs: Array = [-45, -32, -19, -6, 6, 19, 32, 45] if n_pts == 8 else [-30, 0, 30]
		var hz := _horizon_items(st, offs)
		var rec := _horizon_record()
		var res := RealCamSolver.solve(rec, _items([], hz, [], facts, flags))
		var out: Dictionary = res["rec_out"]
		var e := _ang_err(out)
		var hd := float((out["pose"] as Dictionary)["heading_deg"])
		var sh := float((res["sigma"] as Dictionary).get("heading", 0.0))
		print("horizon %d: pitch err %.5f°, roll err %.5f°, heading %.6f (init %.1f), sigma heading %s, unsolved %s, dropped %s" % [
			n_pts, e[1], e[2], hd, TRUTH_HEADING + 6.0, str(sh), str(res["unsolved"]), str(res["dropped"])])
		_check("horizon %d: pitch within 0.02°" % n_pts, bool(res["ok"]) and e[1] < 0.02, "%.5f" % e[1])
		_check("horizon %d: roll within 0.02°" % n_pts, e[2] < 0.02, "%.5f" % e[2])
		_check("horizon %d: heading stays at init" % n_pts, absf(wrapf(hd - (TRUTH_HEADING + 6.0), -180.0, 180.0)) < 1e-6, "%.8f" % hd)
		_check("horizon %d: heading NOT reported as solved" % n_pts,
			(res["unsolved"] as Array).has("heading") and (not is_finite(sh) or sh > 1.0), str(sh))


# -- Shadow -------------------------------------------------------------------------------------------

func _test_shadow() -> void:
	var st := _truth_state()
	var hz := _horizon_items(st, [-45, -32, -19, -6, 6, 19, 32, 45])
	var b := [40.0 * sin(deg_to_rad(255.0)), 0.0, -40.0 * cos(deg_to_rad(255.0))]
	var s := [float(b[0]) + 8.0 * sin(deg_to_rad(70.0)), 0.0, float(b[2]) - 8.0 * cos(deg_to_rad(70.0))]
	var pb := RealCamResiduals.project_world(st, b[0], b[1], b[2])
	var ps := RealCamResiduals.project_world(st, s[0], s[1], s[2])
	var sh := {"id": "s1", "base": [pb[0], pb[1]], "tip": [ps[0], ps[1]], "ground_y": 0.0, "frame": 0, "on": true}
	var st_t := st.duplicate()
	st_t["sun_az_by_frame"] = {0: 250.0}
	var r0 := RealCamResiduals.eval(RealCamResiduals.SHADOW, sh, st_t)
	_check("shadow: zero residual through the truth camera with the sun at 250°", r0.size() == 1 and absf(r0[0]) < 1e-6, str(r0))
	var facts := {"water_level_y": 2.0, "sun_az_by_frame": {"0": 250.0}}
	var res := RealCamSolver.solve(_horizon_record(), _items([], hz, [sh], facts, {"focal": false, "curve": "off"}))
	var e := _ang_err(res["rec_out"])
	print("shadow + horizon: heading err %.5f°, pitch err %.5f°, roll err %.5f°, unsolved %s" % [e[0], e[1], e[2], str(res["unsolved"])])
	_check("shadow + horizon: heading within 0.3°", bool(res["ok"]) and e[0] < 0.3, "%.5f" % e[0])
	_check("shadow + horizon: heading is reported as solved", not (res["unsolved"] as Array).has("heading"), str(res["unsolved"]))
	_check("shadow + horizon: the fan is drawn", (_residual_of(res, "s1").get("fan", []) as Array).size() == 3)


# -- Refusals -----------------------------------------------------------------------------------------

func _test_refusals() -> void:
	_rng.seed = 52004
	var st := _truth_state()
	var two := _pairs(st, [[700, 400], [1200, 600]], 50.0, 500.0, 0.0)
	var pl := RealCamSolver.plan(_init_record("F"), _items(two))
	_check("refuse: 2 pairs is not enough", not bool(pl["ok"]) and str(pl["message"]) == RealCamSolver.MSG_NOT_ENOUGH, str(pl["message"]))
	var res2 := RealCamSolver.solve(_init_record("F"), _items(two))
	_check("refuse: solve on 2 pairs is not ok", not bool(res2["ok"]) and str(res2["message"]) == RealCamSolver.MSG_NOT_ENOUGH)
	var far := _pairs(st, PX_CENTRAL.slice(0, 8), 1200.0, 3000.0, 0.0)
	var rec_pos := _record(TRUTH_HEADING, TRUTH_PITCH, TRUTH_ROLL, TRUTH_F, 1.0, [TRUTH_K1, 0, 0, 0], "off", false, true)
	var plp := RealCamSolver.plan(rec_pos, _items(far))
	_check("refuse: position with every point > 1 km (depth ratio < 3)",
		(plp["refused"] as PackedStringArray).has(RealCamSolver.MSG_POSITION_FAR) and not Array(plp["active"]).has(9), str(plp["refused"]))
	_check("refuse: the position reason names the flag", str((plp["reasons"] as Dictionary).get("position", "")) == RealCamSolver.MSG_POSITION_FAR)
	var pairs := _pairs(st, PX_CENTRAL, 30.0, 3000.0, 0.5)
	var fwd := RealCamResiduals.world_ray(st, 959.5, 539.5)
	pairs.append({"id": "behind", "u": [960.0, 540.0], "X": [-50.0 * fwd[0], 12.0 - 50.0 * fwd[1], -50.0 * fwd[2]], "frame": 0, "on": true})
	var plb := RealCamSolver.plan(_init_record("F"), _items(pairs))
	var listed := false
	for ex in plb["excluded"]:
		if str((ex as Dictionary)["id"]) == "behind" and str((ex as Dictionary)["why"]) == RealCamSolver.WHY_BEHIND:
			listed = true
	_check("refuse: a point behind the camera is excluded and listed", listed, str(plb["excluded"]))
	var resb := RealCamSolver.solve(_init_record("F"), _items(pairs))
	_check("refuse: the excluded point is not in the residuals, the solve still runs",
		bool(resb["ok"]) and _residual_of(resb, "behind").is_empty() and int(resb["n"]) == 12, "n %d" % int(resb["n"]))
	var plc := RealCamSolver.plan(_init_record("F"), _items(pairs, [], [], {}, {"clock_offset": true}))
	_check("refuse: clock_offset with no sun / moon track is refused (the track gate is pinned in realcam_sky_selftest)", (plc["refused"] as PackedStringArray).has(RealCamSolver.MSG_CLOCK) and not Array(plc["active"]).has(12))


# -- Monotonicity -------------------------------------------------------------------------------------

func _test_monotone() -> void:
	var bad := CameraLens.make(W, H, TRUTH_F, 1.0, [-0.5, 0.0, 0.0, 0.0])
	var good := _truth_lens()
	_check("monotone: k1 = −0.5 breaks the corners (agrees with CameraLens)",
		not RealCamSolver.corners_monotone(bad) and not bad.corners_in_range())
	_check("monotone: k1 = 0.04 keeps them (agrees with CameraLens)",
		RealCamSolver.corners_monotone(good) and good.corners_in_range())
	# Data from a lens whose own corners are past its limit (k1 = −0.2): the solve
	# wants that k1, and every step that breaks the corners is refused.
	_rng.seed = 52005
	var st := _truth_state(_truth_lens(-0.2))
	var px := [[960, 540], [260, 540], [1660, 540], [300, 200], [1620, 880], [700, 400], [1220, 680], [960, 250], [960, 830], [600, 700]]
	var pairs := _pairs(st, px, 30.0, 3000.0, 0.0)
	var rec := _record(TRUTH_HEADING, TRUTH_PITCH, TRUTH_ROLL, TRUTH_F, 1.0, [0.0, 0.0, 0.0, 0.0], "k12")
	var res := RealCamSolver.solve(rec, _items(pairs))
	var out_lens := RealCameraRecord.lens_of(res["rec_out"])
	print("monotone: k1 %.4f k2 %.4f, refused steps %d, rms %.2f px" % [out_lens.k[0], out_lens.k[1], int(res["rejected_monotone"]), float(res["rms_px"])])
	_check("monotone: steps that break the corners were refused", int(res["rejected_monotone"]) > 0, "%d" % int(res["rejected_monotone"]))
	_check("monotone: the result's corners are inside the lens's range", out_lens.corners_in_range())
	_check("monotone: the record validates", RealCameraRecord.validate(res["rec_out"]).is_empty(), str(RealCameraRecord.validate(res["rec_out"])))


# -- Priors -------------------------------------------------------------------------------------------

func _test_priors() -> void:
	_rng.seed = 52006
	var st := _truth_state()
	var pairs := _pairs(st, PX_CENTRAL.slice(0, 6), 30.0, 3000.0, 0.5)
	var rec := _record(TRUTH_HEADING + 2.0, TRUTH_PITCH - 1.0, 0.0, TRUTH_F * 1.1, 0.5, [0, 0, 0, 0], "F", true)
	var pl := RealCamSolver.plan(rec, _items(pairs))
	_check("priors: 6 pairs refuse the principal point by count", (pl["reasons"] as Dictionary).get("principal", "") == RealCamSolver.MSG_PRINCIPAL)
	var res := RealCamSolver.solve(rec, _items(pairs), {"force": ["principal"]})
	var lens: Dictionary = (res["rec_out"] as Dictionary)["lens"]
	var sg := 0.02 * float(W)
	var dcx := absf(float(lens["cx"]) - (float(W) - 1.0) * 0.5)
	var dcy := absf(float(lens["cy"]) - (float(H) - 1.0) * 0.5)
	print("priors: cx off by %.2f px, cy off by %.2f px (2 sigma = %.1f px)" % [dcx, dcy, 2.0 * sg])
	_check("priors: forced principal point is solved", (res["active"] as Array).has("cx"), str(res["active"]))
	_check("priors: cx / cy stay within 2 sigma of the centre", dcx < 2.0 * sg and dcy < 2.0 * sg)


# -- Determinism and time -----------------------------------------------------------------------------

func _strip(res: Dictionary) -> Dictionary:
	var d := res.duplicate(true)
	d.erase("ms")
	return d


func _test_determinism_and_time() -> void:
	_rng.seed = 52001
	var st := _truth_state()
	var pairs := _pairs(st, PX_CENTRAL, 30.0, 3000.0, 0.5, [4, 9])
	var a := RealCamSolver.solve(_init_record("F"), _items(pairs))
	var b := RealCamSolver.solve(_init_record("F"), _items(pairs))
	_check("determinism: the same input gives a bit-identical result", var_to_bytes(_strip(a)) == var_to_bytes(_strip(b)))
	var rec := _init_record("F")
	(((rec["solve"] as Dictionary)["flags"]) as Dictionary)["principal"] = true
	var t := RealCamSolver.solve(rec, _items(pairs))
	var ms := float(t["ms"])
	_timings["12_pairs_7_params_ms"] = snappedf(ms, 0.1)
	print("timing: 12 pairs, %d params (%s): %.1f ms, %d iterations" % [(t["active"] as Array).size(), str(t["active"]), ms, int(t["iterations"])])
	_check("timing: 7 active params", (t["active"] as Array).size() == 7, str(t["active"]))
	_check("timing: a 12-pair, 7-param solve takes < %d ms headless" % int(BUDGET_MS), ms < BUDGET_MS, "%.1f ms" % ms)
