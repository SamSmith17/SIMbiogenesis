extends SceneTree

## Offline deterministic selftest for the real-camera data layer (F-052 slice 1,
## core/realcam/): CameraLens, RealCamPose, RealCamOverscan, RealCamColor,
## RealCameraRecord, RealCameraStore, RealCamTime, JpegExif.
##
## What it freezes (plans/REAL_CAMERA_MATCH_PLAN.md §1.1-1.6): the frames and
## pose conventions, the projection against hand-computed OpenCV (cv2.fisheye)
## numbers, the monotonic guard, the LUT mirror of the remap shader, the
## overscan sizing, the KEEP_WIDTH pinhole frustum (by inverting the projection
## Godot itself builds, with the flip_fov = false negative pin), the record's
## defaults / clamps / non-finite rejection / no local paths, the store's file
## round trip, the time model at the fixture site, and the EXIF reader's
## defensiveness. Slice 2 adds the remap shader's constants parsed out of
## scenes/ui/realcam/realcam_lens.gdshaderinc as text, RealCamOutput (the lens at
## the video's size) and the export's Match source timing (the ATLi numbers).
##
## Carries EXPECTED_CHECKS because a Godot runtime error aborts the enclosing
## test function while the suite still prints PASS.
##
## Run: Godot.exe.exe --headless --path . --import   (once, new class_names)
##      Godot.exe.exe --headless --path . --script core/realcam/realcam_selftest.gd

const EXPECTED_CHECKS := 289
const TMP_DIR := "user://selftest_tmp_realcam"
## Made up (counting digits): never a real home or property.
const FIX_LAT := 48.4321
const FIX_LON := -122.1234

var _fails := 0
var _checks := 0
var _timings: Dictionary = {}


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _near(a: float, b: float, eps: float) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	_test_pose()
	_test_pinhole()
	_test_equidistant()
	_test_kb()
	_test_blend_ends()
	_test_max_theta()
	_test_round_trips()
	_test_bake()
	_test_lut()
	_test_overscan()
	_test_frustum()
	_test_scaled_and_fov()
	_test_color()
	_test_record()
	_test_store()
	_test_time()
	_test_exif()
	_test_slice2()
	_test_slice3()
	_test_cube()
	_cleanup_tmp()
	print("REALCAM TIMINGS  %s" % [_timings])
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: check count drifted: expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _fails == 0:
		print("REALCAM SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("REALCAM SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


# -- 1.1 Pose ------------------------------------------------------------------------

func _test_pose() -> void:
	var fwd := RealCamPose.basis_of(90.0, 0.0, 0.0) * Vector3(0, 0, -1)
	_check("pose: heading 90 looks east (+X)", _near(fwd.x, 1.0, 1e-6) and _near(fwd.y, 0.0, 1e-6) and _near(fwd.z, 0.0, 1e-6), str(fwd))
	var north := RealCamPose.basis_of(0.0, 0.0, 0.0) * Vector3(0, 0, -1)
	_check("pose: heading 0 looks north (-Z)", _near(north.z, -1.0, 1e-6), str(north))
	var up := RealCamPose.basis_of(0.0, 10.0, 0.0) * Vector3(0, 0, -1)
	_check("pose: pitch 10 -> forward.y = sin 10", _near(up.y, 0.173648, 1e-6), str(up))
	var right := RealCamPose.basis_of(0.0, 0.0, 10.0) * Vector3(1, 0, 0)
	_check("pose: roll 10 -> camera right dips (0.984808, -0.173648, 0)",
		_near(right.x, 0.984808, 1e-6) and _near(right.y, -0.173648, 1e-6) and _near(right.z, 0.0, 1e-6), str(right))
	var rng := RandomNumberGenerator.new()
	rng.seed = 52
	var worst := 0.0
	for i in 200:
		var h := rng.randf_range(0.0, 360.0)
		var p := rng.randf_range(-84.9, 84.9)
		var r := rng.randf_range(-179.0, 179.0)
		var a := RealCamPose.angles_of(RealCamPose.basis_of(h, p, r))
		var dh := absf(wrapf(a[0] - h, -180.0, 180.0))
		worst = maxf(worst, maxf(dh, maxf(absf(a[1] - p), absf(wrapf(a[2] - r, -180.0, 180.0)))))
	_check("pose: angles_of(basis_of(h, p, r)) round trips over 200 poses", worst < 1e-3, "worst %f deg" % worst)
	# world_to_cam / cam_to_world agree with the basis.
	var xf := RealCamPose.xform_of({"heading_deg": 90.0, "pitch_deg": 0.0, "roll_deg": 0.0}, [10.0, 2.0, 5.0])
	var c := RealCamPose.world_to_cam(xf, [60.0, 2.0, 5.0])
	_check("pose: a point 50 m east of an east-facing camera is 50 m ahead (-Z)",
		_near(c[0], 0.0, 1e-5) and _near(c[1], 0.0, 1e-5) and _near(c[2], -50.0, 1e-5), str(c))
	var d := RealCamPose.cam_to_world(xf, [0.0, 0.0, -1.0])
	_check("pose: cam_to_world turns forward into +X", _near(d[0], 1.0, 1e-6) and _near(d[2], 0.0, 1e-6), str(d))


# -- 1.2 Projection pins ------------------------------------------------------------------

func _test_pinhole() -> void:
	var lens := CameraLens.make(1920, 1080, 1000.0)
	_check("pixels: image centre at 1920x1080 is (959.5, 539.5)", lens.cx == 959.5 and lens.cy == 539.5)
	var p := lens.project_cam(0.1, -0.05, -1.0)
	_check("pinhole: Godot ray (0.1, -0.05, -1) -> (1059.5, 589.5)",
		p[2] > 0.5 and _near(p[0], 1059.5, 1e-9) and _near(p[1], 589.5, 1e-9), str(p))
	var q := lens.project_cam(0.0, 0.0, -1.0)
	_check("pinhole: the axis lands on the principal point", _near(q[0], 959.5, 1e-9) and _near(q[1], 539.5, 1e-9))
	_check("pinhole: behind the camera is not ok", lens.project_cam(0.0, 0.0, 1.0)[2] < 0.5)
	_check("pinhole: is_pinhole", lens.is_pinhole())


func _test_equidistant() -> void:
	var lens := CameraLens.make(1920, 1080, 1000.0, 1.0)
	var p := lens.project_cam(sin(PI / 4.0), 0.0, -cos(PI / 4.0))
	_check("equidistant: 45 degrees in the x-z plane -> u = 959.5 + 785.398",
		_near(p[0], 1744.898, 5e-4) and _near(p[1], 539.5, 1e-9), str(p))
	var back := lens.project_cam(-sin(PI / 4.0), 0.0, -cos(PI / 4.0))
	_check("equidistant: the mirror ray lands the same distance left", _near(back[0], 959.5 - 785.398, 5e-4), str(back))
	var behind := lens.project_cam(sin(2.5), 0.0, -cos(2.5))
	_check("equidistant: reaches past 90 degrees (2.5 rad -> 2500 px)", behind[2] > 0.5 and _near(behind[0], 959.5 + 2500.0, 1e-6), str(behind))


## Values from cv2.fisheye.projectPoints by hand (theta_d = theta(1 + k1 t^2 + k2 t^4)).
func _test_kb() -> void:
	var lens := CameraLens.new()
	lens.w = 640
	lens.h = 480
	lens.f = 500.0
	lens.cx = 320.0
	lens.cy = 240.0
	lens.fisheye = 1.0
	lens.k = PackedFloat64Array([0.1, 0.01, 0.0, 0.0])
	var a := lens.project_cv(1.0, 0.0, 1.0)
	_check("KB: theta of cv (1,0,1) = 0.7853982, theta_d = 0.8368340", _near(atan2(1.0, 1.0), 0.7853982, 1e-7) and _near(lens.D(PI / 4.0), 0.8368340, 1e-7), str(lens.D(PI / 4.0)))
	_check("KB: cv (1, 0, 1) -> (738.417, 240.000)", a[2] > 0.5 and _near(a[0], 738.417, 1e-3) and _near(a[1], 240.0, 1e-9), str(a))
	var b := lens.project_cv(0.5, 0.5, 1.0)
	var theta_b := atan2(sqrt(0.5), 1.0)
	_check("KB: theta of cv (0.5, 0.5, 1) = 0.6154797, theta_d = 0.6396782", _near(theta_b, 0.6154797, 1e-7) and _near(lens.D(theta_b), 0.6396782, 1e-7), str(lens.D(theta_b)))
	_check("KB: cv (0.5, 0.5, 1) -> (546.160, 466.160)", b[2] > 0.5 and _near(b[0], 546.160, 1e-3) and _near(b[1], 466.160, 1e-3), str(b))
	# The same point through the Godot frame (x, -y, -z) gives the same pixel.
	var c := lens.project_cam(0.5, -0.5, -1.0)
	_check("KB: the Godot-frame twin of (0.5, 0.5, 1) projects identically", _near(c[0], b[0], 1e-12) and _near(c[1], b[1], 1e-12))


func _test_blend_ends() -> void:
	var pin := CameraLens.make(1920, 1080, 1000.0, 0.0)
	var wild := CameraLens.make(1920, 1080, 1000.0, 0.0, [1.0, 2.0, 3.0, 4.0])
	var same := true
	for r in [[0.1, -0.05, -1.0], [-0.7, 0.3, -1.0], [2.0, 1.0, -0.8], [0.01, 0.02, -0.001]]:
		var a := pin.project_cam(r[0], r[1], r[2])
		var b := wild.project_cam(r[0], r[1], r[2])
		if a[2] != b[2] or a[0] != b[0] or a[1] != b[1]:
			same = false
	_check("blend: F = 0 ignores k (identical to the pinhole for any k)", same)
	var eq := CameraLens.make(1920, 1080, 1000.0, 1.0)
	var exact := true
	for t in [0.0, 0.1, 0.5, 1.0, 2.0, 3.0]:
		if eq.D(t) != t:
			exact = false
	_check("blend: F = 1 with k = 0 is D(theta) = theta exactly", exact)
	var half := CameraLens.make(1920, 1080, 1000.0, 0.5)
	_check("blend: F = 0.5 lies between tan and theta", half.D(0.8) > 0.8 and half.D(0.8) < tan(0.8) and _near(half.D(0.8), 0.5 * (tan(0.8) + 0.8), 1e-12))


func _test_max_theta() -> void:
	var lens := CameraLens.make(1920, 1080, 1000.0, 1.0, [-0.5, 0.0, 0.0, 0.0])
	_check("monotonic guard: F=1, k1=-0.5 -> max_theta 0.81650", _near(lens.max_theta(), 0.81650, 1e-5), str(lens.max_theta()))
	var ok := lens.project_cv(sin(0.8), 0.0, cos(0.8))
	var bad := lens.project_cv(sin(0.9), 0.0, cos(0.9))
	_check("monotonic guard: 0.8 rad projects", ok[2] > 0.5)
	_check("monotonic guard: 0.9 rad is ok = false", bad[2] < 0.5 and is_nan(bad[0]))
	_check("monotonic guard: unproject beyond D(max_theta) is not ok", lens.unproject(959.5 + 1000.0, 539.5)[3] < 0.5)
	_check("monotonic guard: cached value follows a change of k", (func() -> bool:
		lens.k[0] = 0.0
		return lens.max_theta() > 3.0).call())
	var pin := CameraLens.make(1920, 1080, 1000.0)
	_check("monotonic guard: a pinhole stops just short of 90 degrees", pin.max_theta() > 1.5707 and pin.max_theta() < PI / 2.0)


# -- Round trips --------------------------------------------------------------------------

func _test_round_trips() -> void:
	var kb := CameraLens.new()
	kb.w = 640
	kb.h = 480
	kb.f = 500.0
	kb.cx = 320.0
	kb.cy = 240.0
	kb.fisheye = 1.0
	kb.k = PackedFloat64Array([0.1, 0.01, 0.0, 0.0])
	var cases := {
		"pinhole": CameraLens.make(1920, 1080, 1000.0),
		"equidistant": CameraLens.make(1920, 1080, 1000.0, 1.0),
		"KB": kb,
		"F=0.5": CameraLens.make(1920, 1080, 1000.0, 0.5, [-0.02, 0.003, 0.0, 0.0]),
	}
	for name in cases:
		var lens: CameraLens = cases[name]
		var rng := RandomNumberGenerator.new()
		rng.seed = 20261211
		var mt := lens.max_theta()
		var worst_ray := 0.0
		var worst_px := 0.0
		var worst_vec := 0.0
		var all_ok := true
		for i in 2000:
			var theta := rng.randf_range(0.0, 0.98 * mt)
			var phi := rng.randf_range(0.0, TAU)
			var gx := sin(theta) * cos(phi)
			var gy := -sin(theta) * sin(phi)
			var gz := -cos(theta)
			var p := lens.project_cam(gx, gy, gz)
			var r := lens.unproject(p[0], p[1])
			if p[2] < 0.5 or r[3] < 0.5:
				all_ok = false
				continue
			worst_ray = maxf(worst_ray, sqrt((r[0] - gx) * (r[0] - gx) + (r[1] - gy) * (r[1] - gy) + (r[2] - gz) * (r[2] - gz)))
			var p2 := lens.project_cam(r[0], r[1], r[2])
			worst_px = maxf(worst_px, maxf(absf(p2[0] - p[0]), absf(p2[1] - p[1])))
			# The float32 wrappers: compare with the scalar path fed the same float32 input,
			# so only the Vector2 rounding of the answer is measured (half an ulp of the
			# pixel coordinate, 5e-5 px as the floor).
			var v := Vector3(gx, gy, gz)
			var w := lens.project_v(v)
			var ref := lens.project_cam(v.x, v.y, v.z)
			var tol := maxf(5.0e-5, 6.2e-8 * maxf(absf(ref[0]), absf(ref[1])))
			worst_vec = maxf(worst_vec, maxf(absf(w.x - ref[0]), absf(w.y - ref[1])) / tol)
		_check("round trip %s: every ray projects and unprojects" % name, all_ok)
		_check("round trip %s: ray error <= 1e-9 rad" % name, worst_ray <= 1.0e-9, "worst " + String.num_scientific(worst_ray))
		_check("round trip %s: pixel round trip <= 1e-6 px" % name, worst_px <= 1.0e-6, "worst " + String.num_scientific(worst_px))
		_check("round trip %s: Vector3 wrapper within float32 tolerance (<= 5e-5 px or half an ulp)" % name, worst_vec <= 1.0, "worst %f of tolerance" % worst_vec)
		print("  round trip %s: ray %s rad, px %s, wrapper %.2f of tolerance" % [name, String.num_scientific(worst_ray), String.num_scientific(worst_px), worst_vec])
	var lens2: CameraLens = cases["equidistant"]
	var uv := lens2.unproject_v(Vector2(1200.0, 300.0))
	var uv_ref := lens2.unproject(1200.0, 300.0)
	_check("wrapper: unproject_v matches unproject to float32", _near(uv.x, uv_ref[0], 1e-6) and _near(uv.y, uv_ref[1], 1e-6) and _near(uv.z, uv_ref[2], 1e-6))


# -- bake_to_kb ----------------------------------------------------------------------------

## Measured on 2026-12-11 (the plan allows pinning it: F = 0.5 is not a KB curve,
## so the 4-term fit leaves 0.24 px at 60 degrees; under the 0.5 px target).
const BAKE_PIN_PX := 0.2405

func _test_bake() -> void:
	var lens := CameraLens.make(1920, 1080, 1000.0, 0.5)
	var res := CameraLens.bake_to_kb(lens, deg_to_rad(60.0))
	var err := float(res["max_err_px"])
	print("  bake_to_kb F=0.5 k=0 f=1000 theta_max=60 deg: max_err_px %.6f, k = %s" % [err, res["k"]])
	_check("bake_to_kb: residual under 0.5 px", err < 0.5, "measured %f" % err)
	_check("bake_to_kb: the residual is the measured value (pinned)", _near(err, BAKE_PIN_PX, 2.0e-3), "measured %f" % err)
	var kk: PackedFloat64Array = res["k"]
	_check("bake_to_kb: k1 is positive (tan stretches past theta)", kk[0] > 0.0)
	# A pure KB lens bakes to itself.
	var kb := CameraLens.make(1920, 1080, 1000.0, 1.0, [0.05, -0.01, 0.002, 0.0])
	var again := CameraLens.bake_to_kb(kb, deg_to_rad(60.0))
	_check("bake_to_kb: a pure KB lens bakes to itself", float(again["max_err_px"]) < 1.0e-6 and _near((again["k"] as PackedFloat64Array)[0], 0.05, 1e-6), str(again))
	var bk := PackedFloat64Array(res["k"])
	var fit := CameraLens.make(1920, 1080, 1000.0, 1.0, [bk[0], bk[1], bk[2], bk[3]])
	var seen := 0.0
	for s in 41:
		var t := deg_to_rad(60.0) * float(s) / 40.0
		seen = maxf(seen, absf(1000.0 * (fit.D(t) - lens.D(t))))
	_check("bake_to_kb: reported error equals the measured one", _near(seen, err, 0.05), "%f vs %f" % [seen, err])


# -- LUT mirror -------------------------------------------------------------------------------

func _test_lut() -> void:
	var lenses := {
		"F=0.5": CameraLens.make(1920, 1080, 1000.0, 0.5, [-0.02, 0.003, 0.0, 0.0]),
		"equidistant 150": CameraLens.make(1920, 1080, 960.0 / deg_to_rad(75.0), 1.0),
	}
	for name in lenses:
		var lens: CameraLens = lenses[name]
		var t0 := Time.get_ticks_usec()
		var lut := lens.lut()
		_timings["lut_%s_ms" % name] = snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.01)
		_check("LUT %s: 1024 float32 samples from theta 0" % name, lut.size() == 1024 and lut[0] == 0.0)
		var mono := true
		for i in range(1, lut.size()):
			if lut[i] <= lut[i - 1]:
				mono = false
		_check("LUT %s: strictly increasing" % name, mono)
		_check("LUT %s: the last sample is the corner angle" % name, _near(lut[1023], lens.corner_theta(), 1e-5), "%f vs %f" % [lut[1023], lens.corner_theta()])
		var plan := RealCamOverscan.plan(lens)
		var worst := 0.0
		for iy in 36:
			for ix in 64:
				var u := float(ix) / 63.0 * float(lens.w - 1)
				var v := float(iy) / 35.0 * float(lens.h - 1)
				var a := lens.remap_px(u, v, plan)
				var b := lens.remap_px_exact(u, v, plan)
				worst = maxf(worst, maxf(absf(a.x - b[0]), absf(a.y - b[1])))
		print("  LUT %s: worst %.5f px vs exact Newton over 64x36 (plan %dx%d)" % [name, worst, plan["wo"], plan["ho"]])
		_check("LUT %s: remap_px within 0.02 px of exact Newton on a 64x36 grid" % name, worst <= 0.02, "worst %f" % worst)
	var timed := CameraLens.make(1920, 1080, 1000.0, 0.5, [-0.02, 0.003, 0.0, 0.0])
	var t1 := Time.get_ticks_usec()
	timed.max_theta()
	_timings["max_theta_ms"] = snappedf(float(Time.get_ticks_usec() - t1) / 1000.0, 0.01)
	var t2 := Time.get_ticks_usec()
	timed.lut()
	_timings["lut_warm_ms"] = snappedf(float(Time.get_ticks_usec() - t2) / 1000.0, 0.01)
	_check("LUT: built twice gives the same samples", timed.lut() == timed.lut())


# -- Overscan --------------------------------------------------------------------------------------

func _test_overscan() -> void:
	var pin := CameraLens.make(1920, 1080, 1000.0, 0.0)
	var p0 := RealCamOverscan.plan(pin)
	_check("overscan: a pinhole needs exactly 1920 x 1080, s = 1", p0["wo"] == 1920 and p0["ho"] == 1080 and _near(p0["centre_density"], 1.0, 1e-12) and not p0["needs_cube"], str(p0))
	_check("overscan: pinhole fov_v = 56.738 degrees (f = 1000, H = 1080)", _near(p0["fov_v_deg"], 56.738, 5e-4), str(p0["fov_v_deg"]))
	var near_pin := CameraLens.make(1920, 1080, 1000.0, 0.01)
	var p1 := RealCamOverscan.plan(near_pin)
	_check("overscan: pinhole-ish F = 0.01 -> Wo ~ 1920, Ho ~ 1080, s = 1",
		absi(int(p1["wo"]) - 1920) <= 8 and absi(int(p1["ho"]) - 1080) <= 6 and _near(p1["centre_density"], 1.0, 1e-12), str(p1))
	var eq := CameraLens.make(1920, 1080, 960.0 / deg_to_rad(75.0), 1.0)
	_check("overscan: the 150 degree equidistant lens has f = 733.39", _near(eq.f, 733.39, 0.01), str(eq.f))
	_check("overscan: and measures 150 degrees across", _near(eq.hfov_deg(), 150.0, 1e-6), str(eq.hfov_deg()))
	# The plan's worked numbers (§1.4) are the EDGE-CENTRE rays: 75 degrees, tan = 3.7321,
	# Wo = 5474, s = 4096 / 5476 = 0.748. The plan's own algorithm ("every border pixel")
	# also covers the corners, which are at 86 degrees for this lens (tan = 14.3, x/z = 12.63),
	# so the full plan is far larger. Both are pinned: the hand numbers, then the corner-
	# inclusive truth the renderer has to honour.
	var mid := eq.unproject(-0.5, eq.cy)
	var tx_mid := absf(mid[0] / -mid[2])
	_check("overscan: the edge-centre ray is 75 degrees, tx = tan 75 = 3.7321", _near(tx_mid, 3.7321, 1e-4), str(tx_mid))
	var wo_mid := 2.0 * eq.f * tx_mid
	_check("overscan: plan hand number Wo = 5474 and s = 0.748 at the 4096 cap", absi(int(round(wo_mid)) - 5474) <= 1 and _near(4096.0 / float(RealCamOverscan._even_up(wo_mid)), 0.748, 5e-4), str(wo_mid))
	_check("overscan: the same at 3840 wide (export cap 8192): Wo = 10948, s = 0.748", _near(2.0 * eq.scaled(3840, 2160).f * tx_mid, 10948.0, 2.0) and _near(8192.0 / float(RealCamOverscan._even_up(2.0 * eq.scaled(3840, 2160).f * tx_mid)), 0.748, 5e-4))
	var p2 := RealCamOverscan.plan(eq, RealCamOverscan.CAP_INTERACTIVE)
	_check("overscan: with the corners, tx = 12.626 (86 degree corner ray) and ty = 7.102", _near(p2["tx"], 12.6258, 1e-3) and _near(p2["ty"], 7.1020, 1e-3), "%s / %s" % [p2["tx"], p2["ty"]])
	_check("overscan: with the corners, Wo = 18520 uncapped, 4096 capped, s = 0.2212",
		absi(int(p2["wo_uncapped"]) - 18520) <= 2 and p2["wo"] <= 4096 and p2["wo"] >= 4094 and _near(p2["centre_density"], 0.2212, 5e-4) and p2["capped"] and not p2["needs_cube"], str(p2))
	_check("overscan: f_o = f * s", _near(p2["f_o"], eq.f * float(p2["centre_density"]), 1e-9))
	var eq4k := eq.scaled(3840, 2160)
	var p3 := RealCamOverscan.plan(eq4k, RealCamOverscan.CAP_EXPORT)
	_check("overscan: the same lens at 3840 wide, export cap 8192: Wo = 37040 uncapped, s = 0.2212 again", p3["wo"] <= 8192 and _near(p3["centre_density"], 0.2212, 5e-4) and absi(int(p3["wo_uncapped"]) - 37040) <= 4, str(p3))
	var wide := RealCamOverscan.plan(CameraLens.make(1920, 1080, 960.0 / deg_to_rad(90.0), 1.0))
	_check("overscan: a 180 degree lens needs the cube (border ray z <= 0.02)", wide["needs_cube"] == true and wide["wo"] == 0, str(wide))
	var past := RealCamOverscan.plan(CameraLens.make(1920, 1080, 100.0, 1.0, [-0.5, 0.0, 0.0, 0.0]))
	_check("overscan: corners past max_theta need the cube", past["needs_cube"] == true)
	var half := RealCamOverscan.plan(near_pin, 4096, 0.5)
	_check("overscan: density 0.5 halves the sensor", _near(half["centre_density"], 0.5, 1e-12) and absi(int(half["wo"]) - 962) <= 6, str(half))
	_check("overscan: caps are 4096 and 8192", RealCamOverscan.CAP_INTERACTIVE == 4096 and RealCamOverscan.CAP_EXPORT == 8192)


# -- Pinhole frustum (the WindowWall contract) ----------------------------------------------------------

func _unit(v: Vector3) -> Vector3:
	return v.normalized()


func _test_frustum() -> void:
	var lens := CameraLens.make(1920, 1080, 1000.0)
	lens.cx += 100.0
	lens.cy -= 50.0
	var near_m := 0.05
	var fr := lens.frustum_for_pinhole(near_m)
	var size := float(fr["size"])
	var off: Vector2 = fr["offset"]
	_check("frustum: size is the near-plane WIDTH (near * W / f)", _near(size, near_m * 1920.0 / 1000.0, 1e-9), str(size))
	# A principal point right of / below centre moves the frustum window LEFT / UP (so
	# the axis, which is fixed at x = 0, lands right of / below the window's centre).
	_check("frustum: offset = near * (-shift_x / f, +shift_y / f) (the plan's signs were inverted)", _near(off.x, -near_m * 100.0 / 1000.0, 1e-9) and _near(off.y, -near_m * 50.0 / 1000.0, 1e-9), str(off))
	var proj := Projection.create_frustum_aspect(size, 1920.0 / 1080.0, off, near_m, 4000.0, true)
	var inv := proj.inverse()
	var ndcs := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	var worst := 0.0
	for n: Vector2 in ndcs:
		var hv: Vector4 = inv * Vector4(n.x, n.y, -1.0, 1.0)
		var dir := _unit(Vector3(hv.x, hv.y, hv.z) / hv.w)
		var u := (n.x + 1.0) * 0.5 * 1920.0 - 0.5
		var v := (1.0 - n.y) * 0.5 * 1080.0 - 0.5
		var r := lens.unproject(u, v)
		worst = maxf(worst, (dir - Vector3(r[0], r[1], r[2])).length())
	_check("frustum: the four corners match CameraLens.unproject (shift +100, -50 px) to 1e-4", worst < 1.0e-4, "worst " + String.num_scientific(worst))
	var axis: Vector4 = proj * Vector4(0, 0, -1, 1)
	var au := (axis.x / axis.w + 1.0) * 0.5 * 1920.0 - 0.5
	var av := (1.0 - axis.y / axis.w) * 0.5 * 1080.0 - 0.5
	_check("frustum: the optical axis lands on the principal point", _near(au, lens.cx, 1e-3) and _near(av, lens.cy, 1e-3), "%f, %f" % [au, av])
	var wrong := Projection.create_frustum_aspect(size, 1920.0 / 1080.0, off, near_m, 4000.0, false)
	var hv2: Vector4 = wrong.inverse() * Vector4(1.0, 1.0, -1.0, 1.0)
	var d2 := _unit(Vector3(hv2.x, hv2.y, hv2.z) / hv2.w)
	var r2 := lens.unproject(1920.0 - 0.5, -0.5)
	_check("frustum: flip_fov = false does NOT match (negative pin)", (d2 - Vector3(r2[0], r2[1], r2[2])).length() > 1.0e-3, str(d2))
	# Centred, it is a plain vertical fov.
	var c := CameraLens.make(1920, 1080, 1000.0)
	var cf := c.frustum_for_pinhole(0.1)
	_check("frustum: centred lens has zero offset", (cf["offset"] as Vector2).length() < 1e-9)


func _test_scaled_and_fov() -> void:
	var lens := CameraLens.make(1920, 1080, 1000.0, 0.3, [0.01, 0.0, 0.0, 0.0])
	var big := lens.scaled(3840, 2160)
	_check("scaled: twice the size doubles f", big != null and _near(big.f, 2000.0, 1e-9))
	_check("scaled: the centre stays the centre ((c + 0.5) scales)", _near(big.cx, 1919.5, 1e-9) and _near(big.cy, 1079.5, 1e-9))
	var ra := lens.unproject(100.0, 200.0)
	var rb := big.unproject(100.5 * 2.0 - 0.5, 200.5 * 2.0 - 0.5)
	_check("scaled: the same ray through the same sensor point", _near(ra[0], rb[0], 1e-9) and _near(ra[1], rb[1], 1e-9) and _near(ra[2], rb[2], 1e-9))
	_check("scaled: a different aspect (4:3) is refused", lens.scaled(1440, 1080) == null)
	_check("scaled: within 0.5 percent is allowed (1921x1080)", lens.scaled(1921, 1080) != null)
	_check("scaled: beyond 0.5 percent is refused (1930x1080)", lens.scaled(1930, 1080) == null)
	var d := lens.to_dict()
	var back := CameraLens.from_dict(d)
	_check("lens: to_dict / from_dict round trip", back.to_dict() == d)
	_check("lens: hfov of the pinhole is 2 atan(960 / 1000)", _near(CameraLens.make(1920, 1080, 1000.0).hfov_deg(), rad_to_deg(2.0 * atan(0.96)), 1e-9))
	_check("lens: vfov of the pinhole is 56.738", _near(CameraLens.make(1920, 1080, 1000.0).vfov_deg(), 56.738, 5e-4))


# -- 1.3 Colour --------------------------------------------------------------------------------------------

func _test_color() -> void:
	var w65 := RealCamColor.wb_gains(6500.0, 0.0)
	_check("colour: wb_gains(6500, 0) = (1, 1, 1)", w65.r == 1.0 and w65.g == 1.0 and w65.b == 1.0, str(w65))
	var w32 := RealCamColor.wb_gains(3200.0, 0.0)
	var w100 := RealCamColor.wb_gains(10000.0, 0.0)
	print("  wb_gains(3200, 0) = %s   wb_gains(10000, 0) = %s" % [w32, w100])
	_check("colour: a tungsten setting (3200 K) cuts red and boosts blue, green stays 1", w32.g == 1.0 and w32.r < 1.0 and w32.b > 1.0, str(w32))
	_check("colour: a shade setting (10000 K) does the opposite", w100.g == 1.0 and w100.r > 1.0 and w100.b < 1.0, str(w100))
	_check("colour: wb_gains(3200, 0) pinned for the shader", _near(w32.r, WB_3200.r, 2e-4) and _near(w32.b, WB_3200.b, 2e-4), str(w32))
	_check("colour: wb_gains(10000, 0) pinned for the shader", _near(w100.r, WB_10000.r, 2e-4) and _near(w100.b, WB_10000.b, 2e-4), str(w100))
	var tint := RealCamColor.wb_gains(6500.0, 1.0)
	_check("colour: tint +1 raises red and blue by 30 percent, green stays 1", _near(tint.r, 1.3, 1e-6) and _near(tint.b, 1.3, 1e-6) and tint.g == 1.0, str(tint))
	var extreme := RealCamColor.wb_gains(1500.0, 0.0)
	_check("colour: the deepest orange stays finite", is_finite(extreme.b) and extreme.b < 100.0, str(extreme))
	_check("vignette: gain at the centre is 1", RealCamColor.vignette_gain(0.0, [-0.5, 0.2, 0.1]) == 1.0)
	_check("vignette: v1 = -0.5 halves the corner", _near(RealCamColor.vignette_gain(1.0, [-0.5, 0.0, 0.0]), 0.5, 1e-12))
	_check("vignette: polynomial at rho 0.5 (1 + v1 r2 + v2 r4 + v3 r6)", _near(RealCamColor.vignette_gain(0.5, [-0.4, 0.1, -0.05]), 1.0 - 0.4 * 0.25 + 0.1 * 0.0625 - 0.05 * 0.015625, 1e-12))
	_check("vignette: clamped to [0, 1.5]", RealCamColor.vignette_gain(1.0, [-3.0, 0.0, 0.0]) == 0.0 and RealCamColor.vignette_gain(1.0, [2.0, 0.0, 0.0]) == 1.5)
	_check("vignette: rho is 1 at a corner of a centred image", _near(RealCamColor.rho(0.0, 0.0, 960.0, 540.0, 1920.0, 1080.0), 1.0, 1e-12))
	var id := {"color": {"exposure_ev": 0.0, "wb_temp_k": 6500.0, "wb_tint": 0.0, "saturation": 1.0}}
	var c := Color(0.2, 0.3, 0.1, 0.7)
	var same := RealCamColor.apply(c, id)
	_check("colour: the neutral record leaves a colour alone (alpha too)", same.is_equal_approx(c), str(same))
	var ev := RealCamColor.apply(c, {"color": {"exposure_ev": 1.0}})
	_check("colour: +1 EV doubles linear light", _near(ev.r, 0.4, 1e-6) and _near(ev.g, 0.6, 1e-6) and _near(ev.b, 0.2, 1e-6), str(ev))
	var clip := RealCamColor.apply(Color(0.8, 0.8, 0.8), {"color": {"exposure_ev": 1.0}})
	_check("colour: the result is clamped to 1", clip.r == 1.0 and clip.g == 1.0)
	var grey := RealCamColor.apply(Color(0.6, 0.2, 0.1), {"color": {"saturation": 0.0}})
	var luma := 0.2126 * 0.6 + 0.7152 * 0.2 + 0.0722 * 0.1
	_check("colour: saturation 0 is Rec.709 luma", _near(grey.r, luma, 1e-6) and _near(grey.g, luma, 1e-6) and _near(grey.b, luma, 1e-6), str(grey))
	var warm := RealCamColor.apply(Color(0.3, 0.3, 0.3), {"color": {"wb_temp_k": 3200.0}})
	_check("colour: a 3200 K setting turns grey bluish (b > g > r)", warm.b > warm.g and warm.g > warm.r, str(warm))
	# Order: exposure, THEN white balance, THEN saturation (clip happens last).
	var ordered := RealCamColor.apply(Color(0.4, 0.4, 0.4), {"color": {"exposure_ev": 1.0, "wb_temp_k": 3200.0, "saturation": 0.0}})
	var ey := 0.8 * (0.2126 * w32.r + 0.7152 * w32.g + 0.0722 * w32.b)
	_check("colour: order is exposure, white balance, saturation, clamp", _near(ordered.r, minf(ey, 1.0), 1e-6), "%f vs %f" % [ordered.r, ey])


## Measured from RealCamColor.wb_gains (Tanner Helland's blackbody fit, linear light,
## normalised to green); the shader must reproduce these.
const WB_3200 := Color(0.4809, 1.0, 2.3172)
const WB_10000 := Color(1.2014, 1.0, 0.6763)


# -- 1.5 Record ------------------------------------------------------------------------------------------------

func _test_record() -> void:
	var v0 := RealCameraRecord.from_dict({})
	_check("record: VERSION is 1", RealCameraRecord.VERSION == 1)
	_check("record: a v0 dict (no version) gets version 1 and a fresh id", v0["version"] == 1 and RealCameraRecord.is_valid_id(v0["id"]), str(v0["id"]))
	_check("record: defaults fill lens, image, colour, time, solve",
		_near(v0["lens"]["f_px"], 1000.0, 0.0) and _near(v0["lens"]["cx"], 959.5, 0.0) and v0["image"]["w"] == 1920
		and v0["color"]["wb_temp_k"] == 6500.0 and v0["time"]["interval_s"] == 15.0 and v0["solve"]["pairs"] is Array)
	_check("record: k is four numbers, v is three", (v0["lens"]["k"] as Array).size() == 4 and (v0["vignette"]["v"] as Array).size() == 3)
	var raw := {"lens": {"f_px": NAN, "fisheye": INF, "k": [NAN, 1.0, 2.0, -INF], "cx": -INF}}
	var bad_paths := RealCameraRecord.find_nonfinite(raw)
	var nf := RealCameraRecord.from_dict(raw)
	_check("record: find_nonfinite reports every NaN / inf", bad_paths.size() == 5, str(bad_paths))
	_check("record: non-finite numbers become their defaults",
		nf["lens"]["f_px"] == 1000.0 and nf["lens"]["fisheye"] == 0.0 and nf["lens"]["k"][0] == 0.0 and nf["lens"]["k"][1] == 1.0
		and nf["lens"]["k"][3] == 0.0 and nf["lens"]["cx"] == 959.5)
	_check("record: nothing non-finite survives", RealCameraRecord.find_nonfinite(nf).is_empty())
	var lo := RealCameraRecord.from_dict({"lens": {"f_px": -5.0, "fisheye": -1.0}})
	var hi := RealCameraRecord.from_dict({"lens": {"f_px": 1.0e9, "fisheye": 7.0}})
	_check("record: f clamps into [1, 100000] and F into [0, 1]",
		lo["lens"]["f_px"] == 1.0 and lo["lens"]["fisheye"] == 0.0 and hi["lens"]["f_px"] == 100000.0 and hi["lens"]["fisheye"] == 1.0)
	var misc := RealCameraRecord.from_dict({"pose": {"heading_deg": 370.0, "pitch_deg": 200.0, "roll_deg": 190.0, "mode": "bogus"},
		"color": {"saturation": 99.0, "wb_temp_k": 5.0}, "time": {"source": "carrier pigeon", "interval_s": -4.0}})
	_check("record: pose wraps heading and roll, clamps pitch, rejects a bad mode",
		_near(misc["pose"]["heading_deg"], 10.0, 1e-9) and misc["pose"]["pitch_deg"] == 90.0 and _near(misc["pose"]["roll_deg"], -170.0, 1e-9) and misc["pose"]["mode"] == "site")
	_check("record: colour and time clamp, a bad source falls back",
		misc["color"]["saturation"] == 4.0 and misc["color"]["wb_temp_k"] == 1500.0 and misc["time"]["source"] == "photo" and misc["time"]["interval_s"] == 0.001)
	var unk := RealCameraRecord.from_dict({"zzz": 5, "lens": {"extra": "keep"}, "time": {"note": [1, 2]}, "solve": {"future": true}})
	_check("record: unknown keys are kept at every level", unk["zzz"] == 5 and unk["lens"]["extra"] == "keep" and unk["time"]["note"] == [1, 2] and unk["solve"]["future"] == true)
	var tm := RealCameraRecord.from_dict({"time": {"file_name": "C:\\Users\\someone\\Videos\\CLIP.mov"}})
	var tm2 := RealCameraRecord.from_dict({"time": {"file_name": "/home/someone/clip.mov"}})
	_check("record: no local path: a Windows or POSIX path keeps only the file name", tm["time"]["file_name"] == "CLIP.mov" and tm2["time"]["file_name"] == "clip.mov")
	_check("record: no local path survives to JSON", not JSON.stringify(tm).contains("Users") and not JSON.stringify(tm2).contains("home"))
	var off_null := RealCameraRecord.from_dict({"time": {"photo_utc_offset_h": null}})
	var off_two := RealCameraRecord.from_dict({"time": {"photo_utc_offset_h": 2}})
	var off_bad := RealCameraRecord.from_dict({"time": {"photo_utc_offset_h": "x"}})
	_check("record: photo_utc_offset_h keeps null, takes a number, drops junk",
		off_null["time"]["photo_utc_offset_h"] == null and off_two["time"]["photo_utc_offset_h"] == 2.0 and off_bad["time"]["photo_utc_offset_h"] == null)
	var rec := RealCameraRecord.defaults()
	rec["id"] = "rc_0a1b2c3d"
	rec["name"] = "ATLi"
	rec["lens"]["f_px"] = 733.39
	var once := RealCameraRecord.to_dict(rec)
	_check("record: to_dict stamps VERSION and is idempotent", once["version"] == 1 and RealCameraRecord.to_dict(once) == once and once["id"] == "rc_0a1b2c3d")
	var lens := RealCameraRecord.lens_of(once)
	_check("record: lens_of builds the lens (size from image, f from lens)", lens.w == 1920 and lens.h == 1080 and _near(lens.f, 733.39, 1e-9))
	_check("record: a plain pinhole validates clean", RealCameraRecord.validate(once).is_empty())
	var wide := RealCameraRecord.defaults()
	wide["lens"]["f_px"] = 100.0
	wide["lens"]["fisheye"] = 1.0
	wide["lens"]["k"] = [-0.5, 0.0, 0.0, 0.0]
	var flags := RealCameraRecord.validate(wide)
	_check("record: validate flags corners past max_theta", flags.has(RealCameraRecord.MSG_CORNERS_PAST_MAX_THETA), str(flags))
	var shifted := RealCameraRecord.defaults()
	shifted["lens"]["cx"] = 5000.0
	_check("record: validate flags a principal point outside the image", RealCameraRecord.validate(shifted).has(RealCameraRecord.MSG_PRINCIPAL_OUTSIDE_IMAGE))
	_check("record: ids are rc_ + 8 hex and distinct", RealCameraRecord.new_id() != RealCameraRecord.new_id() and RealCameraRecord.is_valid_id(RealCameraRecord.new_id()) and not RealCameraRecord.is_valid_id("rc_XYZ"))


# -- Store -----------------------------------------------------------------------------------------------------------

func _test_store() -> void:
	_cleanup_tmp()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TMP_DIR))
	var path := TMP_DIR + "/real_cameras_test.json"
	var doc := RealCameraStore.empty_doc()
	var a := RealCameraRecord.defaults()
	a["id"] = "rc_aaaaaaaa"
	a["name"] = "ATLi"
	a["lens"]["fisheye"] = 0.4
	var b := RealCameraRecord.defaults()
	b["id"] = "rc_bbbbbbbb"
	b["name"] = "Porch"
	b["pose"]["heading_deg"] = 123.5
	b["unknown_top"] = {"keep": 1}
	RealCameraStore.upsert(doc, a)
	RealCameraStore.upsert(doc, b)
	_check("store: two cameras", (doc["cameras"] as Array).size() == 2)
	_check("store: find by id", RealCameraStore.find(doc, "rc_bbbbbbbb")["name"] == "Porch" and RealCameraStore.find(doc, "rc_nope").is_empty())
	a["name"] = "ATLi (renamed)"
	RealCameraStore.upsert(doc, a)
	_check("store: upsert replaces by id (no duplicate)", (doc["cameras"] as Array).size() == 2 and RealCameraStore.find(doc, "rc_aaaaaaaa")["name"] == "ATLi (renamed)")
	_check("store: active_id needs a known camera", not RealCameraStore.set_active(doc, "rc_zzzzzzzz") and RealCameraStore.set_active(doc, "rc_bbbbbbbb"))
	_check("store: active() is the last opened", RealCameraStore.active(doc)["id"] == "rc_bbbbbbbb")
	_check("store: save_to writes the file", RealCameraStore.save_to(path, doc) and FileAccess.file_exists(path))
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	_check("store: the file carries version 1 and both cameras", parsed is Dictionary and parsed["version"] == 1 and parsed["cameras"].size() == 2)
	var loaded := RealCameraStore.load_from(path)
	_check("store: file round trip keeps cameras, fields, unknown keys and active_id",
		(loaded["cameras"] as Array).size() == 2 and RealCameraStore.find(loaded, "rc_bbbbbbbb")["pose"]["heading_deg"] == 123.5
		and RealCameraStore.find(loaded, "rc_bbbbbbbb")["unknown_top"]["keep"] == 1 and RealCameraStore.find(loaded, "rc_aaaaaaaa")["lens"]["fisheye"] == 0.4
		and loaded["active_id"] == "rc_bbbbbbbb")
	_check("store: remove drops the camera and clears active_id", RealCameraStore.remove(doc, "rc_bbbbbbbb") and (doc["cameras"] as Array).size() == 1 and doc["active_id"] == "" and not RealCameraStore.remove(doc, "rc_bbbbbbbb"))
	_check("store: a missing file is an empty document", (RealCameraStore.load_from(TMP_DIR + "/nope.json")["cameras"] as Array).is_empty())
	var junk := FileAccess.open(TMP_DIR + "/junk.json", FileAccess.WRITE)
	junk.store_string("{ not json")
	junk.close()
	_check("store: a damaged file is an empty document", (RealCameraStore.load_from(TMP_DIR + "/junk.json")["cameras"] as Array).is_empty())
	var v0 := FileAccess.open(TMP_DIR + "/v0.json", FileAccess.WRITE)
	v0.store_string(JSON.stringify({"cameras": [{"name": "old"}]}))
	v0.close()
	var old := RealCameraStore.load_from(TMP_DIR + "/v0.json")
	_check("store: a v0 file (no versions) migrates on load", old["version"] == 1 and old["cameras"][0]["version"] == 1 and old["cameras"][0]["lens"]["f_px"] == 1000.0)
	var cfg := TMP_DIR + "/sources_test.cfg"
	_check("source pref: unknown camera -> empty", RealCameraStore.source_path("rc_aaaaaaaa", cfg) == "")
	_check("source pref: set and read back", RealCameraStore.set_source_path("rc_aaaaaaaa", "D:/footage/clip.mov", cfg) and RealCameraStore.source_path("rc_aaaaaaaa", cfg) == "D:/footage/clip.mov")
	_check("source pref: the world file never holds it", not FileAccess.get_file_as_string(path).contains("footage"))
	_check("source pref: an empty path forgets it", RealCameraStore.set_source_path("rc_aaaaaaaa", "", cfg) and RealCameraStore.source_path("rc_aaaaaaaa", cfg) == "")
	_check("store: the default source pref is user://realcam_sources.cfg", RealCameraStore.SOURCES_CFG == "user://realcam_sources.cfg")
	var saved_world := WorldPaths.active_world_id()
	WorldPaths.clear_active()
	_check("store: with no world the path is the legacy per-site literal",
		RealCameraStore.path_for_site(FIX_LAT, FIX_LON) == "user://maps/real_cameras_48p4321_n122p1234.json", RealCameraStore.path_for_site(FIX_LAT, FIX_LON))
	_check("store: kind is registered in WorldPaths.KINDS", WorldPaths.KINDS.has(["real_cameras", "json"]))
	if not saved_world.is_empty():
		push_warning("realcam selftest: a world was active; cleared")


# -- 1.6 Time -----------------------------------------------------------------------------------------------------------------

func _fixture_clock() -> CelestialClock:
	var c := CelestialClock.new()
	c.longitude = FIX_LON
	c.latitude = FIX_LAT
	return c


func _abs(c: CelestialClock, y: int, m: int, d: int, h: float) -> float:
	var k := CelestialClock.new()
	k.year = y
	k.month = m
	k.day = d
	k.day_time = h
	return k.get_absolute_hours()


func _test_time() -> void:
	_check("time: ISO 2026-03-22T20:29:37Z -> 1774211377", RealCamTime.parse_iso_utc("2026-03-22T20:29:37Z") == 1774211377.0, str(RealCamTime.parse_iso_utc("2026-03-22T20:29:37Z")))
	_check("time: +02:00 and -0700 offsets", RealCamTime.parse_iso_utc("2026-03-22T22:29:37+02:00") == 1774211377.0 and RealCamTime.parse_iso_utc("2026-03-22T13:29:37-0700") == 1774211377.0)
	_check("time: a fraction is kept, no zone means UTC", _near(RealCamTime.parse_iso_utc("2026-03-22T20:29:37.5Z"), 1774211377.5, 1e-9) and RealCamTime.parse_iso_utc("2026-03-22 20:29:37") == 1774211377.0)
	_check("time: garbage and impossible dates are NAN",
		is_nan(RealCamTime.parse_iso_utc("")) and is_nan(RealCamTime.parse_iso_utc("hello world, this is not a date")) and is_nan(RealCamTime.parse_iso_utc("2026-13-01T00:00:00Z")) and is_nan(RealCamTime.parse_iso_utc("2026-02-30T00:00:00Z")) and is_nan(RealCamTime.parse_iso_utc("2026-03-22T20:29:37+99:00")))
	var rec := RealCameraRecord.defaults()
	rec["time"]["start_utc_unix"] = RealCamTime.parse_iso_utc("2026-03-22T20:29:37Z")
	rec["time"]["interval_s"] = 15.0
	rec["time"]["frame_count"] = 15000
	_check("time: frame 0 is the start", RealCamTime.frame_unix(rec, 0) == 1774211377.0)
	_check("time: frame 1000 = +15000 s = 1774226377 (2026-03-23T00:39:37Z)", RealCamTime.frame_unix(rec, 1000) == 1774226377.0 and RealCamTime.parse_iso_utc("2026-03-23T00:39:37Z") == 1774226377.0)
	_check("time: frame_of_unix inverts frame_unix", RealCamTime.frame_of_unix(rec, RealCamTime.frame_unix(rec, 1000)) == 1000 and RealCamTime.frame_of_unix(rec, RealCamTime.frame_unix(rec, 14999)) == 14999)
	_check("time: frame_of_unix takes the nearest and clamps to the clip", RealCamTime.frame_of_unix(rec, 1774211377.0 + 22.0) == 1 and RealCamTime.frame_of_unix(rec, 1774211377.0 - 9999.0) == 0 and RealCamTime.frame_of_unix(rec, 1.0e10) == 14999)
	rec["time"]["clock_offset_s"] = 30.0
	_check("time: clock_offset_s shifts every frame and frame_of_unix undoes it", RealCamTime.frame_unix(rec, 1000) == 1774226407.0 and RealCamTime.frame_of_unix(rec, 1774226407.0) == 1000)
	rec["time"]["clock_offset_s"] = 0.0
	var clock := _fixture_clock()
	var abs_h := RealCamTime.site_abs(clock, RealCamTime.frame_unix(rec, 0))
	var want := _abs(clock, 2026, 3, 22, 13.0 + 29.0 / 60.0 + 37.0 / 3600.0)
	_check("time: frame 0 at the fixture site is 2026-03-22 13:29:37 site time (PDT)", _near(abs_h, want, 1e-6), "%f vs %f" % [abs_h, want])
	_check("time: SiteTime reads it the same way", SiteTime.format_abs(clock, abs_h) == "2026-03-22 13:30", SiteTime.format_abs(clock, abs_h))
	var winter := RealCamTime.site_abs(clock, RealCamTime.parse_iso_utc("2026-01-15T20:00:00Z"))
	_check("time: in January the same site is UTC-8 (noon)", _near(winter, _abs(clock, 2026, 1, 15, 12.0), 1e-6))
	# start_is_local: the stored start holds local wall fields written as if UTC.
	var loc := RealCameraRecord.defaults()
	loc["time"]["start_utc_unix"] = RealCamTime.parse_iso_utc("2026-03-22T13:29:37Z")
	loc["time"]["start_is_local"] = true
	_check("time: start_is_local without a clock is NAN, never a guess", is_nan(RealCamTime.frame_unix(loc, 0)))
	_check("time: start_is_local at the fixture site (PDT) shifts by exactly +7 h", RealCamTime.frame_unix(loc, 0, clock) == 1774211377.0, str(RealCamTime.frame_unix(loc, 0, clock)))
	var wloc := RealCameraRecord.defaults()
	wloc["time"]["start_utc_unix"] = RealCamTime.parse_iso_utc("2026-01-15T12:00:00Z")
	wloc["time"]["start_is_local"] = true
	_check("time: start_is_local in January (PST) shifts by exactly +8 h", RealCamTime.frame_unix(wloc, 0, clock) == RealCamTime.parse_iso_utc("2026-01-15T20:00:00Z"))
	# Photos.
	var ex := {"datetime_original": "2026:03:22 13:29:37", "offset_time_original": "-07:00", "subsec": ""}
	var prec := RealCameraRecord.defaults()
	_check("time: a photo with OffsetTimeOriginal -07:00", RealCamTime.photo_unix(ex, prec, clock) == 1774211377.0)
	ex["offset_time_original"] = "+02:00"
	_check("time: an EXIF offset of +02:00 is honoured", RealCamTime.photo_unix(ex, prec, clock) == 1774211377.0 - 9.0 * 3600.0, str(RealCamTime.photo_unix(ex, prec, clock)))
	ex["offset_time_original"] = ""
	prec["time"]["photo_utc_offset_h"] = -7.0
	_check("time: without an EXIF offset the record's photo_utc_offset_h is used (no clock needed)", RealCamTime.photo_unix(ex, prec) == 1774211377.0)
	prec["time"]["photo_utc_offset_h"] = null
	_check("time: with neither, the site's zone at that date (PDT)", RealCamTime.photo_unix(ex, prec, clock) == 1774211377.0)
	_check("time: with no offset and no clock there is no answer", is_nan(RealCamTime.photo_unix(ex, prec)))
	ex["subsec"] = "25"
	prec["time"]["clock_offset_s"] = 10.0
	_check("time: SubSecTimeOriginal 25 is +0.25 s and clock_offset_s is added", _near(RealCamTime.photo_unix(ex, prec, clock), 1774211377.0 + 0.25 + 10.0, 1e-9))
	_check("time: a photo with no date is NAN", is_nan(RealCamTime.photo_unix({}, prec, clock)))
	var live_rec := RealCameraRecord.defaults()
	live_rec["time"]["clock_offset_s"] = -120.0
	var now := Time.get_unix_time_from_system()
	_check("time: live_unix = system time + clock_offset_s", _near(RealCamTime.live_unix(live_rec), now - 120.0, 5.0))


# -- EXIF ------------------------------------------------------------------------------------------------------------------------

func _v16(v: int, le: bool) -> PackedByteArray:
	var a := PackedByteArray()
	_put16(a, v, le)
	return a


func _v32(v: int, le: bool) -> PackedByteArray:
	var a := PackedByteArray()
	_put32(a, v, le)
	return a


func _put16(a: PackedByteArray, v: int, le: bool) -> void:
	if le:
		a.append(v & 0xFF)
		a.append((v >> 8) & 0xFF)
	else:
		a.append((v >> 8) & 0xFF)
		a.append(v & 0xFF)


func _put32(a: PackedByteArray, v: int, le: bool) -> void:
	if le:
		for i in 4:
			a.append((v >> (8 * i)) & 0xFF)
	else:
		for i in 4:
			a.append((v >> (8 * (3 - i))) & 0xFF)


func _ascii(s: String) -> PackedByteArray:
	var a := s.to_ascii_buffer()
	a.append(0)
	return a


## entries: [tag, type, value bytes]; count = bytes / unit. Values over 4 bytes
## go after the IFD, which starts at TIFF offset `base`.
func _build_ifd(entries: Array, base: int, le: bool) -> PackedByteArray:
	var units := {1: 1, 2: 1, 3: 2, 4: 4, 5: 8}
	var head := PackedByteArray()
	_put16(head, entries.size(), le)
	var data := PackedByteArray()
	var data_start := base + 2 + entries.size() * 12 + 4
	for e in entries:
		var val: PackedByteArray = e[2]
		_put16(head, int(e[0]), le)
		_put16(head, int(e[1]), le)
		_put32(head, val.size() / int(units[int(e[1])]), le)
		if val.size() <= 4:
			head.append_array(val)
			for i in 4 - val.size():
				head.append(0)
		else:
			_put32(head, data_start + data.size(), le)
			data.append_array(val)
	_put32(head, 0, le)
	head.append_array(data)
	return head


func _make_jpeg(le: bool, exif_ptr: int = -1) -> PackedByteArray:
	var e0 := [
		[0x0112, 3, _v16(6, le)],
		[0x010F, 2, _ascii("TestCam")],
		[0x0110, 2, _ascii("T-1000")],
		[0x8769, 4, _v32(0, le)],
	]
	var len0 := _build_ifd(e0, 8, le).size()
	e0[3][2] = _v32(8 + len0 if exif_ptr < 0 else exif_ptr, le)
	var ifd0 := _build_ifd(e0, 8, le)
	var rat := _v32(24, le)
	rat.append_array(_v32(1, le))
	var ex := [
		[0x9003, 2, _ascii("2026:03:22 13:29:37")],
		[0x9011, 2, _ascii("-07:00")],
		[0x9291, 2, _ascii("25")],
		[0xA405, 3, _v16(24, le)],
		[0x920A, 5, rat],
		[0xA002, 4, _v32(6000, le)],
		[0xA003, 4, _v32(4000, le)],
	]
	var exif_ifd := _build_ifd(ex, 8 + len0, le)
	var tiff := PackedByteArray([0x49, 0x49] if le else [0x4D, 0x4D])
	_put16(tiff, 42, le)
	_put32(tiff, 8, le)
	tiff.append_array(ifd0)
	tiff.append_array(exif_ifd)
	var app1 := PackedByteArray([0xFF, 0xE1])
	_put16(app1, 2 + 6 + tiff.size(), false)
	app1.append_array(PackedByteArray([0x45, 0x78, 0x69, 0x66, 0, 0]))
	app1.append_array(tiff)
	var jpg := PackedByteArray([0xFF, 0xD8])
	jpg.append_array(app1)
	jpg.append_array(PackedByteArray([0xFF, 0xD9]))
	return jpg


func _test_exif() -> void:
	for le in [true, false]:
		var tag := "II" if le else "MM"
		var r := JpegExif.read(_make_jpeg(le))
		_check("exif %s: ok" % tag, r["ok"] == true, str(r))
		_check("exif %s: DateTimeOriginal, OffsetTimeOriginal, SubSec" % tag,
			r["datetime_original"] == "2026:03:22 13:29:37" and r["offset_time_original"] == "-07:00" and r["subsec"] == "25", str(r))
		_check("exif %s: orientation 6, focal_35mm 24, focal 24 mm" % tag, r["orientation"] == 6 and r["focal_35mm"] == 24 and _near(r["focal_mm"], 24.0, 1e-9), str(r))
		_check("exif %s: size 6000 x 4000, make and model" % tag, r["width"] == 6000 and r["height"] == 4000 and r["make"] == "TestCam" and r["model"] == "T-1000", str(r))
	_check("exif: f_px_guess(24, 6000, 4000) = 4000", _near(JpegExif.f_px_guess(24.0, 6000.0, 4000.0), 4000.0, 0.5), str(JpegExif.f_px_guess(24.0, 6000.0, 4000.0)))
	_check("exif: f_px_guess of nothing is 0", JpegExif.f_px_guess(0.0, 6000.0, 4000.0) == 0.0)
	var good := _make_jpeg(true)
	var trunc := good.slice(0, good.size() / 2)
	_check("exif: a truncated APP1 is ok = false", JpegExif.read(trunc)["ok"] == false)
	_check("exif: cut inside the header is ok = false", JpegExif.read(good.slice(0, 7))["ok"] == false)
	_check("exif: a pointer past the end is ok = false", JpegExif.read(_make_jpeg(true, 0x00FFFF00))["ok"] == false and JpegExif.read(_make_jpeg(false, 0x00FFFF00))["ok"] == false)
	_check("exif: a self-referencing IFD is ok = false (both byte orders)", JpegExif.read(_make_jpeg(true, 8))["ok"] == false and JpegExif.read(_make_jpeg(false, 8))["ok"] == false)
	_check("exif: a pointer into the TIFF header is ok = false", JpegExif.read(_make_jpeg(true, 2))["ok"] == false)
	_check("exif: a PNG is ok = false", JpegExif.read(PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0]))["ok"] == false)
	_check("exif: empty and tiny inputs are ok = false", JpegExif.read(PackedByteArray())["ok"] == false and JpegExif.read(PackedByteArray([0xFF, 0xD8]))["ok"] == false)
	_check("exif: a JPEG with no APP1 is ok = false", JpegExif.read(PackedByteArray([0xFF, 0xD8, 0xFF, 0xD9]))["ok"] == false)
	# An IFD that claims 65535 entries (capped at 64, which then run off the segment).
	var huge := _make_jpeg(true)
	huge[12 + 8] = 0xFF   # TIFF starts at byte 12; IFD0's entry count is at TIFF offset 8
	huge[12 + 9] = 0xFF
	_check("exif: an IFD claiming 65535 entries is ok = false", JpegExif.read(huge)["ok"] == false)
	# Junk everywhere must never raise an engine error.
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var survived := true
	for i in 300:
		var junk := _make_jpeg(i % 2 == 0)
		for j in 6:
			junk[rng.randi_range(2, junk.size() - 1)] = rng.randi_range(0, 255)
		var res := JpegExif.read(junk)
		if not (res.has("ok") and res["ok"] is bool):
			survived = false
	_check("exif: 300 randomly corrupted files all return a dict", survived)


# -- Slice 2: the remap shader's mirror, the output lens, the export's timing ------------------------------------------------
# Nothing headless compiles a shader, so the constants the .gdshaderinc and the CPU
# classes must agree on are PARSED out of the include as text (DisplayWarp's pattern).
# core/realcam/realcam_renderer.gd is read as text and never loaded here: it makes
# SubViewports.

const SHADER_INC := "res://scenes/ui/realcam/realcam_lens.gdshaderinc"
const SHADER_REMAP := "res://scenes/ui/realcam/realcam_remap.gdshader"
const RENDERER_SRC := "res://core/realcam/realcam_renderer.gd"
const COLOR_SRC := "res://core/realcam/realcam_color.gd"
const VIGNETTE_TAIL := "1.0 + r2 * (v1 + r2 * (v2 + r2 * v3)), 0.0, GAIN_MAX)"


## The numbers on the right of `const <type> NAME = ...;` (vecN constructors and the
## array type stripped), or [] when the constant is not there.
func _const_floats(src: String, cname: String) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var rx := RegEx.new()
	rx.compile("\\b" + cname + "\\b(?:\\[\\d+\\])?\\s*=\\s*([^;]*);")
	var m := rx.search(src)
	if m == null:
		return out
	var rhs := m.get_string(1).replace("vec2[4]", "").replace("vec2", "").replace("vec3", "")
	var nx := RegEx.new()
	nx.compile("-?\\d+\\.?\\d*(?:[eE][-+]?\\d+)?")
	for mm in nx.search_all(rhs):
		out.append(float(mm.get_string()))
	return out


func _test_slice2() -> void:
	var inc := FileAccess.get_file_as_string(SHADER_INC)
	var remap := FileAccess.get_file_as_string(SHADER_REMAP)
	var rsrc := FileAccess.get_file_as_string(RENDERER_SRC)
	var csrc := FileAccess.get_file_as_string(COLOR_SRC)
	_check("shader: the include, the remap shader and the renderer exist and read", not inc.is_empty() and not remap.is_empty() and not rsrc.is_empty() and not csrc.is_empty())
	var lutn := _const_floats(inc, "LUT_N")
	_check("shader: LUT_N = CameraLens.LUT_N = 1024", lutn.size() == 1 and int(lutn[0]) == CameraLens.LUT_N and CameraLens.LUT_N == 1024, str(lutn))
	var tl := _const_floats(inc, "THETA_LIMIT")
	_check("shader: THETA_LIMIT is pi/2 rounded down (rays at or past 90 degrees are black: the overscan is rectilinear)", tl.size() == 1 and tl[0] <= PI * 0.5 and tl[0] > PI * 0.5 - 1.0e-6, str(tl))
	var jt := _const_floats(inc, "JACOBIAN_TAP_SCALE")
	_check("shader: four taps only where the local scale is above 1.5", jt.size() == 1 and jt[0] == 1.5, str(jt))
	var gm := _const_floats(inc, "GAIN_MAX")
	_check("shader: GAIN_MAX = RealCamColor.GAIN_MAX", gm.size() == 1 and gm[0] == RealCamColor.GAIN_MAX, str(gm))
	var lu := _const_floats(inc, "LUMA")
	_check("shader: LUMA = RealCamColor.LUMA (Rec.709)", lu.size() == 3 and _near(lu[0], RealCamColor.LUMA.x, 1e-6) and _near(lu[1], RealCamColor.LUMA.y, 1e-6) and _near(lu[2], RealCamColor.LUMA.z, 1e-6), str(lu))
	var oc := _const_floats(inc, "OUTSIDE_COLOR")
	_check("shader: outside the overscan, or past max theta, is black, and lens_sample_linear returns it",
		oc.size() == 3 and oc[0] == 0.0 and oc[1] == 0.0 and oc[2] == 0.0 and inc.contains("return OUTSIDE_COLOR;") and inc.contains("theta < THETA_LIMIT") and inc.contains("rd <= rd_max"))
	var taps := _const_floats(inc, "TAPS")
	var tsx := 0.0
	var tsy := 0.0
	var tin := taps.size() == 8
	for i in taps.size():
		tin = tin and absf(taps[i]) < 0.5
		if i % 2 == 0:
			tsx += taps[i]
		else:
			tsy += taps[i]
	_check("shader: four rotated-grid taps inside the pixel, centred (offsets sum to zero)", tin and _near(tsx, 0.0, 1e-9) and _near(tsy, 0.0, 1e-9), str(taps))
	var missing: Array = []
	for u in ["overscan", "lut", "out_size", "f", "c", "f_o", "overscan_size", "rd_max", "v1", "v2", "v3", "exposure", "wb_gain", "saturation", "supersample"]:
		var rx := RegEx.new()
		rx.compile("uniform\\s+\\w+\\s+" + u + "\\b")
		if rx.search(inc) == null or not rsrc.contains("set_shader_parameter(\"%s\"" % u):
			missing.append(u)
	_check("shader: every uniform is declared in the include and set by the renderer", missing.is_empty(), str(missing))
	_check("shader: the LUT is nearest-filtered, a 1024 x 1 FORMAT_RF image in the renderer", inc.contains("uniform sampler2D lut : filter_nearest") and rsrc.contains("Image.FORMAT_RF") and rsrc.contains("CameraLens.LUT_N, 1,"))
	_check("shader: the vignette polynomial is the CPU one (RealCamColor.vignette_gain), clamped to [0, GAIN_MAX]",
		inc.contains("clamp(" + VIGNETTE_TAIL) and csrc.contains("clampf(" + VIGNETTE_TAIL))
	_check("shader: the remap is a canvas_item shader over the include and writes a graded sRGB colour",
		remap.contains("shader_type canvas_item") and remap.contains("#include \"" + SHADER_INC + "\"") and remap.contains("dFdx") and remap.contains("dFdy") and remap.contains("grade(") and remap.contains("linear_to_srgb("))

	# -- the output lens (RealCamOutput) --
	var rec := RealCameraRecord.defaults()
	var lens := RealCamOutput.lens_for(rec, 1920, 1080)
	_check("output: at the record's size the lens is the record's own", lens.w == 1920 and lens.h == 1080 and _near(lens.f, 1000.0, 1e-9) and _near(lens.cx, 959.5, 1e-9))
	var half_l := RealCamOutput.lens_for(rec, 960, 540)
	_check("output: at half the size f halves and the centre stays the centre", _near(half_l.f, 500.0, 1e-9) and _near(half_l.cx, 479.5, 1e-9) and RealCamOutput.aspect_matches(rec, 960, 540))
	var fit := RealCamOutput.lens_for(rec, 1440, 1080)
	_check("output: a 4:3 video fits the lens to its width (f x 0.75), centred on the sensor centre",
		not RealCamOutput.aspect_matches(rec, 1440, 1080) and fit.w == 1440 and fit.h == 1080 and _near(fit.f, 750.0, 1e-9) and _near(fit.cx, 719.5, 1e-9) and _near(fit.cy, 539.5, 1e-9), "%s %s %s" % [fit.f, fit.cx, fit.cy])
	var vrec := RealCameraRecord.defaults()
	vrec["vignette"]["v"] = [-0.2, 0.0, 0.0]
	_check("output: a neutral pinhole is the fast path (no shader), a pinhole with a vignette is not", not RealCamOutput.uses_remap(rec) and RealCamOutput.is_neutral_look(rec) and RealCamOutput.uses_remap(vrec) and not RealCamOutput.is_neutral_look(vrec))
	var erec := RealCameraRecord.defaults()
	erec["color"]["exposure_ev"] = 1.0
	var frec := RealCameraRecord.defaults()
	frec["lens"]["fisheye"] = 0.3
	_check("output: exposure takes a pinhole through the shader, and any fisheye amount does", RealCamOutput.uses_remap(erec) and RealCamOutput.uses_remap(frec))
	var wrec := RealCameraRecord.defaults()
	wrec["lens"]["f_px"] = 960.0 / deg_to_rad(75.0)
	wrec["lens"]["fisheye"] = 1.0
	var wp := RealCamOutput.plan_for(wrec, 1920, 1080, RealCamOverscan.CAP_INTERACTIVE)
	_check("output: the 150 degree equidistant record at the interactive cap: s = 0.221, capped, no cube (the dialog warns below 0.8)",
		_near(float(wp["centre_density"]), 0.2212, 5e-4) and bool(wp["capped"]) and not bool(wp["needs_cube"]), str(wp))
	var wx := RealCamOutput.plan_for(wrec, 1920, 1080, RealCamOverscan.CAP_EXPORT)
	_check("output: and at the export cap s = 0.442, Wo within 8192, no cube", _near(float(wx["centre_density"]), 0.4423, 1.0e-3) and int(wx["wo"]) <= 8192 and not bool(wx["needs_cube"]), str(wx))
	var urec := RealCameraRecord.defaults()
	urec["lens"]["f_px"] = 960.0 / deg_to_rad(90.0)
	urec["lens"]["fisheye"] = 1.0
	_check("output: a 180 degree lens needs the cube (the dialog draws it through the cube)", bool(RealCamOutput.plan_for(urec, 1920, 1080, RealCamOverscan.CAP_EXPORT)["needs_cube"]))

	# -- the export's options --
	var d := ClimelapseExportOptions.defaults()
	var bad := d.duplicate()
	bad["realcam_density"] = 9.0
	var lo := d.duplicate()
	lo["realcam_density"] = 0.0
	var nanv := d.duplicate()
	nanv["realcam_density"] = NAN
	var evil := d.duplicate()
	evil["real_camera_id"] = "../x"
	_check("options: real_camera_id defaults to the player's view, the density to 1, and normalize clamps / rejects",
		str(d["real_camera_id"]) == "" and float(d["realcam_density"]) == 1.0 \
		and float(ClimelapseExportOptions.normalize(bad)["realcam_density"]) == 1.0 \
		and _near(float(ClimelapseExportOptions.normalize(lo)["realcam_density"]), 0.1, 1e-12) \
		and float(ClimelapseExportOptions.normalize(nanv)["realcam_density"]) == 1.0 \
		and str(ClimelapseExportOptions.normalize(evil)["real_camera_id"]) == "")
	var cam_id := "rc_0badcafe"
	var withid := d.duplicate()
	withid["real_camera_id"] = cam_id
	DirAccess.make_dir_recursive_absolute(TMP_DIR)
	var prefs_path := TMP_DIR + "/clim_prefs.cfg"
	ClimelapseExportOptions.save_prefs(withid, prefs_path)
	_check("options: the camera is remembered (a persisted key) and read back from a TEMP file", ClimelapseExportOptions._PERSIST_KEYS.has("real_camera_id") and str(ClimelapseExportOptions.load_prefs(prefs_path)["real_camera_id"]) == cam_id)

	# -- Match source timing: the ATLi numbers at the fixture site --
	var clock := _fixture_clock()
	var arec := RealCameraRecord.defaults()
	arec["time"]["start_utc_unix"] = RealCamTime.parse_iso_utc("2026-03-22T20:29:37Z")
	arec["time"]["interval_s"] = 15.0
	arec["time"]["fps"] = 25.0
	arec["time"]["frame_count"] = 15000
	var m := ClimelapseExportOptions.match_source_timing(withid, arec, clock)
	_check("match timing: 15 s frames at 25 fps is 0.1041667 sim hours a second, and 25 fps", _near(float(m["hours_per_second"]), 0.1041667, 1e-7) and int(m["fps"]) == 25, "%s %s" % [m["hours_per_second"], m["fps"]])
	var want_start := _abs(clock, 2026, 3, 22, 13.0 + 29.0 / 60.0 + 37.0 / 3600.0)
	_check("match timing: the start is frame 0's site time (2026-03-22 13:29:37 PDT)", _near(float(m["start_abs"]), want_start, 1e-6), "%f vs %f" % [float(m["start_abs"]), want_start])
	_check("match timing: the end is frame 14999's, 62.4958 h later", _near(float(m["end_abs"]) - float(m["start_abs"]), 14999.0 * 15.0 / 3600.0, 1e-4), str(float(m["end_abs"]) - float(m["start_abs"])))
	_check("match timing: the video has exactly the footage's 15000 frames", ClimelapseExportOptions.frame_count(m) == 15000, str(ClimelapseExportOptions.frame_count(m)))
	_check("match timing: size from the record, no analemma, the camera kept", int(m["width"]) == 1920 and int(m["height"]) == 1080 and int(m["analemma"]) == 0 and str(m["real_camera_id"]) == cam_id)
	var nc := ClimelapseExportOptions.match_source_timing(withid, arec, null)
	var base := ClimelapseExportOptions.normalize(withid)
	_check("match timing: with no clock the range and speed stay, the frame rate and size are taken", float(nc["start_abs"]) == float(base["start_abs"]) and float(nc["end_abs"]) == float(base["end_abs"]) and float(nc["hours_per_second"]) == float(base["hours_per_second"]) and int(nc["fps"]) == 25)
	var one := arec.duplicate(true)
	one["time"]["frame_count"] = 1
	var o1 := ClimelapseExportOptions.match_source_timing(withid, one, clock)
	_check("match timing: one frame of footage has no range to match: the range stays", float(o1["start_abs"]) == float(base["start_abs"]) and float(o1["end_abs"]) == float(base["end_abs"]))
	var k4 := arec.duplicate(true)
	k4["image"] = {"w": 3840, "h": 2160}
	var m4 := ClimelapseExportOptions.match_source_timing(withid, k4, clock)
	_check("match timing: a 4K record gives a 4K video", int(m4["width"]) == 3840 and int(m4["height"]) == 2160)


# -- Slice 3: the overlay workspace's pure parts ---------------------------------------------------
# The workspace, the overlay view, RealCamRenderer, RealCamWorldPick and RealCamFrameCache's
# processes are impure (SubViewports, physics, ffmpeg) and are NEVER built here; what is pinned
# is the pure maths and the text of the rest. The cache is only asked for its static LRU plan and
# path rule (no instance, no process), the renderer and the world pick are not touched at all.

const WORKSPACE_SRC := "res://scenes/ui/realcam/realcam_workspace.gd"
const OVERLAY_SRC := "res://scenes/ui/realcam/realcam_overlay_view.gd"
const BLEND_SRC := "res://scenes/ui/realcam/realcam_blend.gdshader"
const SELF_SRC := "res://core/realcam/realcam_selftest.gd"
const SLICE3_FILES: Array = [
	"res://scenes/ui/realcam/realcam_workspace.gd",
	"res://scenes/ui/realcam/realcam_overlay_view.gd",
	"res://scenes/ui/realcam/realcam_blend.gdshader",
	"res://core/realcam/realcam_video_probe.gd",
	"res://core/realcam/realcam_frame_cache.gd",
	"res://core/realcam/realcam_exposure.gd",
	"res://core/realcam/realcam_world_pick.gd",
	"res://core/realcam/realcam_drag.gd",
	"res://tools/checks/realcam_workspace_check.gd",
	"res://core/tour/stops/53b_real_camera.gd",
]

const FFPROBE_SAMPLE := """{"streams":[{"index":0,"codec_name":"h264","codec_type":"video","width":1920,"height":1080,"r_frame_rate":"25/1","avg_frame_rate":"25/1","duration":"600.000000","nb_frames":"15000","tags":{"creation_time":"2026-03-22T20:29:37.000000Z"}},{"index":1,"codec_type":"audio"}],"format":{"duration":"600.000000","tags":{"creation_time":"2026-03-22T20:29:37.000000Z"}}}"""
const FFMPEG_BANNER := """Input #0, mov,mp4,m4a,3gp,3g2,mj2, from 'clip.mov':
  Metadata:
    creation_time   : 2026-03-22T20:29:37.000000Z
  Duration: 00:10:00.00, start: 0.000000, bitrate: 8000 kb/s
  Stream #0:0(und): Video: h264 (High) (avc1 / 0x31637661), yuv420p(tv), 1920x1080 [SAR 1:1 DAR 16:9], 7900 kb/s, 25 fps, 25 tbr, 25k tbn (default)
"""


func _dir_under(lens: CameraLens, h: float, p: float, roll: float, px: Vector2) -> PackedFloat64Array:
	var c := lens.unproject(px.x, px.y)
	return RealCamPose.cam_to_world(Transform3D(RealCamPose.basis_of(h, p, roll), Vector3.ZERO), [c[0], c[1], c[2]])


func _dir_gap(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	return maxf(absf(a[0] - b[0]), maxf(absf(a[1] - b[1]), absf(a[2] - b[2])))


func _flat_image(w: int, h: int, c: Color) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBAF)
	img.fill(c)
	return img


func _test_slice3() -> void:
	# -- the video probe's parsers --
	var ct := RealCamTime.parse_iso_utc("2026-03-22T20:29:37Z")
	var fp := RealCamVideoProbe.parse_ffprobe_json(FFPROBE_SAMPLE)
	_check("probe: ffprobe JSON gives 1920x1080, 25 fps, 15000 frames, 600 s and the creation time",
		bool(fp["ok"]) and int(fp["w"]) == 1920 and int(fp["h"]) == 1080 and _near(float(fp["fps"]), 25.0, 1e-9) and int(fp["frame_count"]) == 15000 \
		and _near(float(fp["duration_s"]), 600.0, 1e-9) and _near(float(fp["creation_time_unix"]), ct, 1e-6), str(fp))
	var fd := RealCamVideoProbe.parse_ffprobe_json("""{"streams":[{"codec_type":"video","width":1280,"height":720,"avg_frame_rate":"30000/1001","duration":"600"}],"format":{}}""")
	_check("probe: with no nb_frames the count is duration x fps (29.97 x 600 = 17982) and no tag is NAN, not a guess",
		bool(fd["ok"]) and int(fd["frame_count"]) == 17982 and is_nan(float(fd["creation_time_unix"])), str(fd))
	var bad_ok := not bool(RealCamVideoProbe.parse_ffprobe_json("")["ok"]) and not bool(RealCamVideoProbe.parse_ffprobe_json("not json")["ok"]) \
		and not bool(RealCamVideoProbe.parse_ffprobe_json("""{"streams":[{"codec_type":"audio"}]}""")["ok"]) \
		and not bool(RealCamVideoProbe.parse_ffprobe_json("""{"streams":[{"codec_type":"video","width":0,"height":0}]}""")["ok"]) \
		and not bool(RealCamVideoProbe.parse_ffprobe_json("[1,2]")["ok"])
	_check("probe: empty, garbage, audio-only, a zero size and a non-object are all refused, never raised", bad_ok)
	var fb := RealCamVideoProbe.parse_ffmpeg_banner(FFMPEG_BANNER)
	_check("probe: the ffmpeg banner gives the size (not the 0x31637661 codec tag), 25 fps, 15000 frames and the creation time",
		bool(fb["ok"]) and int(fb["w"]) == 1920 and int(fb["h"]) == 1080 and _near(float(fb["fps"]), 25.0, 1e-9) and int(fb["frame_count"]) == 15000 \
		and _near(float(fb["creation_time_unix"]), ct, 1e-6), str(fb))
	_check("probe: a banner with no video stream, or nothing, is refused",
		not bool(RealCamVideoProbe.parse_ffmpeg_banner("")["ok"]) and not bool(RealCamVideoProbe.parse_ffmpeg_banner("Stream #0:1: Audio: aac, 48000 Hz")["ok"]))
	_check("probe: rates read 25/1, 30000/1001 and 25, and 0/0, text, negatives and nothing are 0",
		_near(RealCamVideoProbe.parse_rate("25/1"), 25.0, 1e-9) and _near(RealCamVideoProbe.parse_rate("30000/1001"), 29.97003, 1e-4) \
		and _near(RealCamVideoProbe.parse_rate("25"), 25.0, 1e-9) and RealCamVideoProbe.parse_rate("0/0") == 0.0 \
		and RealCamVideoProbe.parse_rate("abc") == 0.0 and RealCamVideoProbe.parse_rate("-5") == 0.0 and RealCamVideoProbe.parse_rate("") == 0.0)

	# -- exposure matching --
	var half_lin := Color(0.5, 0.5, 0.5).srgb_to_linear()
	var twice := Color(half_lin.r * 2.0, half_lin.g * 2.0, half_lin.b * 2.0).linear_to_srgb()
	var sim := _flat_image(320, 180, Color(0.5, 0.5, 0.5))
	_check("exposure: a frame twice as bright in linear light reads +1 EV, the same picture 0, one half as bright -1",
		_near(RealCamExposure.match_ev(_flat_image(320, 180, twice), sim), 1.0, 1e-3) and _near(RealCamExposure.match_ev(sim, sim), 0.0, 1e-9) \
		and _near(RealCamExposure.match_ev(sim, _flat_image(320, 180, twice)), -1.0, 1e-3))
	var sky := _flat_image(320, 180, Color(0.5, 0.5, 0.5))
	sky.fill_rect(Rect2i(0, 0, 320, 120), Color.WHITE)
	_check("exposure: only the lower third counts (a white sky above it changes nothing)", _near(RealCamExposure.match_ev(sky, sim), 0.0, 1e-9))
	var burn := _flat_image(320, 180, Color(0.5, 0.5, 0.5))
	burn.fill_rect(Rect2i(0, 120, 160, 60), Color.WHITE)
	var mask := _flat_image(160, 90, Color.BLACK)
	mask.fill_rect(Rect2i(0, 60, 80, 30), Color(1, 0, 0))
	_check("exposure: a masked region (red > 0.5) is ignored, and unmasked the same burn-in pulls the match up",
		_near(RealCamExposure.match_ev(burn, sim, mask), 0.0, 1e-6) and RealCamExposure.match_ev(burn, sim) > 1.0,
		"%f %f" % [RealCamExposure.match_ev(burn, sim, mask), RealCamExposure.match_ev(burn, sim)])
	_check("exposure: a black frame, a null one and an empty one are 0 (nothing to compare), never infinite",
		RealCamExposure.match_ev(_flat_image(64, 36, Color.BLACK), sim) == 0.0 and RealCamExposure.match_ev(null, sim) == 0.0 \
		and RealCamExposure.match_ev(sim, Image.new()) == 0.0 and RealCamExposure.match_ev(sim, _flat_image(64, 36, Color.BLACK)) == 0.0)
	var raw := RealCamExposure.clean_table({"3": 1.0, "x": 2.0, "4": NAN, "5": 99.0, "6": "s", "07": 0.5, "-2": -99.0})
	_check("exposure: the table keeps integer-string frames with finite EVs, clamped to [-8, 8], and drops the rest",
		raw.size() == 4 and _near(float(raw["3"]), 1.0, 1e-12) and _near(float(raw["5"]), 8.0, 1e-12) and _near(float(raw["7"]), 0.5, 1e-12) \
		and _near(float(raw["-2"]), -8.0, 1e-12) and RealCamExposure.clean_table("nope").is_empty(), str(raw))
	var trec := {"color": {"ev_by_frame": {"10": 1.0, "20": 3.0}}}
	_check("exposure: the table reads exact, between (linear), before and after (held), and 0 with no table",
		_near(RealCamExposure.ev_for_frame(trec, 10), 1.0, 1e-12) and _near(RealCamExposure.ev_for_frame(trec, 15), 2.0, 1e-12) \
		and _near(RealCamExposure.ev_for_frame(trec, 12), 1.4, 1e-12) and _near(RealCamExposure.ev_for_frame(trec, 3), 1.0, 1e-12) \
		and _near(RealCamExposure.ev_for_frame(trec, 99), 3.0, 1e-12) and RealCamExposure.ev_for_frame({"color": {}}, 5) == 0.0 and RealCamExposure.ev_for_frame({}, 5) == 0.0)
	var base_rec := RealCameraRecord.defaults()
	base_rec["color"]["exposure_ev"] = 7.5
	var plus := RealCamExposure.record_with_ev(base_rec, 2.0)
	var wr := RealCameraRecord.defaults()
	RealCamExposure.set_frame_ev(wr, 42, 20.0)
	_check("exposure: record_with_ev adds the delta, clamps at 8 and leaves the stored record alone; set_frame_ev writes a clamped entry",
		_near(float(plus["color"]["exposure_ev"]), 8.0, 1e-12) and _near(float(base_rec["color"]["exposure_ev"]), 7.5, 1e-12) \
		and _near(float(wr["color"]["ev_by_frame"]["42"]), 8.0, 1e-12))
	var mr := RealCameraRecord.defaults()
	_check("record: the match defaults to off with an empty table (an old file reads the same)", not bool(mr["color"]["match_exposure"]) and (mr["color"]["ev_by_frame"] as Dictionary).is_empty() and not RealCamExposure.enabled(mr))
	mr["color"]["match_exposure"] = true
	mr["color"]["ev_by_frame"] = {"4": 0.5, "bad": 1.0, "9": 50.0}
	var cl := RealCameraRecord.from_dict(mr)
	var cl2 := RealCameraRecord.from_dict(RealCameraRecord.to_dict(cl))
	_check("record: match_exposure and a cleaned ev_by_frame survive from_dict and a to_dict round trip",
		bool(cl["color"]["match_exposure"]) and (cl["color"]["ev_by_frame"] as Dictionary).size() == 2 and _near(float(cl["color"]["ev_by_frame"]["9"]), 8.0, 1e-12) \
		and cl2["color"]["ev_by_frame"] == cl["color"]["ev_by_frame"] and bool(cl2["color"]["match_exposure"]) and RealCamExposure.enabled(cl2), str(cl["color"]))
	_check("output: the per-frame match takes a neutral pinhole through the shader, and only while it is on",
		RealCamOutput.uses_remap(cl) and not RealCamOutput.uses_remap(RealCameraRecord.defaults()))

	# -- the overlay's pointer maths --
	_check("drag: the wheel is f x 1.03^n (zero notches is the identity, zooming out inverts), clamped to the lens range",
		_near(RealCamDrag.wheel_f(1000.0, 10.0), 1000.0 * pow(1.03, 10.0), 1e-9) and RealCamDrag.wheel_f(1000.0, 0.0) == 1000.0 \
		and _near(RealCamDrag.wheel_f(RealCamDrag.wheel_f(1000.0, 7.0), -7.0), 1000.0, 1e-9) and RealCamDrag.wheel_f(1.0e6, 5.0) == RealCamDrag.F_MAX and RealCamDrag.wheel_f(2.0, -500.0) == RealCamDrag.F_MIN)
	_check("drag: a clockwise sweep round the centre rolls NEGATIVE (the picture follows the pointer); a sweep over the +-180 seam is the short way",
		_near(RealCamDrag.roll_delta_deg(Vector2(100, 100), Vector2(200, 100), Vector2(100, 200)), -90.0, 1e-9) \
		and _near(RealCamDrag.roll_delta_deg(Vector2(100, 100), Vector2(0, 99), Vector2(0, 101)), 1.1459, 1e-3) \
		and _near(RealCamDrag.roll_delta_deg(Vector2(100, 100), Vector2(100, 200), Vector2(200, 100)), 90.0, 1e-9) \
		and _near(RealCamDrag.roll_delta_deg(Vector2(100, 100), Vector2(100, 100), Vector2(100, 100)), 0.0, 1e-9))
	var rec0 := RealCameraRecord.defaults()
	var lens_p := RealCamOutput.lens_for(rec0, 1920, 1080)
	var a0 := Vector2(800, 300)
	var a1 := Vector2(1200, 700)
	var aim := RealCamDrag.aim_to_keep(lens_p, lens_p, 30.0, 10.0, 5.0, a0, a1)
	var gap_p := _dir_gap(_dir_under(lens_p, aim[0], aim[1], 5.0, a1), _dir_under(lens_p, 30.0, 10.0, 5.0, a0))
	var same := RealCamDrag.aim_to_keep(lens_p, lens_p, 30.0, 10.0, 5.0, a0, a0)
	_check("drag: the pinhole aim keeps the world direction under the pointer (gap < 1e-5) and a zero drag is the identity",
		gap_p < 1.0e-5 and _near(same[0], 30.0, 1e-6) and _near(same[1], 10.0, 1e-6), "gap " + str(gap_p))
	var frec := RealCameraRecord.defaults()
	frec["lens"]["f_px"] = 960.0 / deg_to_rad(75.0)
	frec["lens"]["fisheye"] = 1.0
	var lens_f := RealCamOutput.lens_for(frec, 1920, 1080)
	var aim_f := RealCamDrag.aim_to_keep(lens_f, lens_f, 200.0, -20.0, -3.0, Vector2(700, 400), Vector2(1300, 650))
	var gap_f := _dir_gap(_dir_under(lens_f, aim_f[0], aim_f[1], -3.0, Vector2(1300, 650)), _dir_under(lens_f, 200.0, -20.0, -3.0, Vector2(700, 400)))
	_check("drag: the same on a 150 degree equidistant lens", gap_f < 1.0e-5, "gap " + str(gap_f))
	_check("drag: dragging right turns the camera left (heading down), dragging down tilts it up (pitch up)",
		aim[0] < 30.0 and aim[1] > 10.0 and RealCamDrag.aim_to_keep(lens_p, lens_p, 30.0, 10.0, 0.0, a0, Vector2(a0.x + 50.0, a0.y))[0] < 30.0, str(aim))
	var lens_z := RealCamOutput.lens_for(rec0, 1920, 1080)
	lens_z.f = RealCamDrag.wheel_f(lens_p.f, 10.0)
	var aim_z := RealCamDrag.aim_to_keep(lens_p, lens_z, 30.0, 10.0, 5.0, a0, a0)
	var gap_z := _dir_gap(_dir_under(lens_z, aim_z[0], aim_z[1], 5.0, a0), _dir_under(lens_p, 30.0, 10.0, 5.0, a0))
	_check("drag: a wheel step re-solves the aim with the NEW lens so the pixel under the cursor keeps its world direction", gap_z < 1.0e-5 and not _near(aim_z[0], 30.0, 1e-6), "gap " + str(gap_z))
	var view := Vector2(1000, 600)
	var img := Vector2(1920, 1080)
	var ft := RealCamDrag.fit(view, img, 8.0)
	var rect := RealCamDrag.image_rect(img, view, float(ft["zoom"]), ft["centre"])
	_check("view: Fit shows the whole picture inside the margin, centred, at min(984/1920, 584/1080)",
		_near(float(ft["zoom"]), 984.0 / 1920.0, 1e-9) and rect.position.x >= 8.0 - 1e-6 and rect.position.y >= 8.0 - 1e-6 \
		and rect.end.x <= view.x - 8.0 + 1e-6 and rect.end.y <= view.y - 8.0 + 1e-6 and _near(rect.get_center().x, 500.0, 1e-6) and _near(rect.get_center().y, 300.0, 1e-6), str(rect))
	var q := Vector2(123.25, 456.5)
	var back := RealCamDrag.view_to_image(RealCamDrag.image_to_view(q, view, 0.7, Vector2(900, 500)), view, 0.7, Vector2(900, 500))
	var edge := RealCamDrag.view_to_image(rect.position, view, float(ft["zoom"]), ft["centre"])
	_check("view: view_to_image and image_to_view are inverses; the picture's outer corner is (-0.5, -0.5)",
		back.distance_to(q) < 1e-3 and edge.distance_to(Vector2(-0.5, -0.5)) < 1e-3, "%s %s" % [back, edge])
	var pv := Vector2(333, 222)
	var qa := RealCamDrag.view_to_image(pv, view, 0.5, Vector2(960, 540))
	var cen := RealCamDrag.centre_keeping(qa, pv, view, 2.0)
	_check("view: a zoom about the cursor keeps the image point under it", RealCamDrag.image_to_view(qa, view, 2.0, cen).distance_to(pv) < 1e-3)

	# -- the frame cache's LRU plan and path rule (static; the cache is never built here) --
	var ents: Array = []
	for row in [["a", 5.0], ["b", 1.0], ["c", 3.0], ["d", 3.0], ["e", 9.0]]:
		ents.append({"path": row[0], "bytes": 100, "atime": row[1]})
	var by_n := RealCamFrameCache.prune_plan(ents, 3, 1000000)
	_check("cache: over the count, the OLDEST go first and a tie goes by path (b, then c); inside both limits nothing goes",
		by_n == ["b", "c"] and RealCamFrameCache.prune_plan(ents, 5, 500).is_empty() and RealCamFrameCache.prune_plan([], 1, 1).is_empty(), str(by_n))
	_check("cache: over the bytes, entries go oldest first until the total fits (500 -> 250 removes b, c, d)",
		RealCamFrameCache.prune_plan(ents, 99, 250) == ["b", "c", "d"] and RealCamFrameCache.prune_plan(ents, 99, 0).size() == 5)
	var rev := ents.duplicate()
	rev.reverse()
	_check("cache: the plan does not depend on the order the entries came in, and does not touch them",
		RealCamFrameCache.prune_plan(rev, 3, 1000000) == by_n and ents.size() == 5 and str(ents[0]["path"]) == "a")
	var fpth := RealCamFrameCache.frame_path("abc", 7)
	var evil := RealCamFrameCache.frame_path("../x", 7)
	_check("cache: a frame lives at user://realcam_cache/<sig>/f_<n>.png, and a hostile signature cannot add a folder level",
		fpth == "user://realcam_cache/abc/f_7.png" and evil.count("/") == fpth.count("/") and not evil.contains("../"), evil)

	# -- the blend shader, the overlay view, the workspace: parsed as text --
	var blend := FileAccess.get_file_as_string(BLEND_SRC)
	var ov := FileAccess.get_file_as_string(OVERLAY_SRC)
	var ws := FileAccess.get_file_as_string(WORKSPACE_SRC)
	var undecl: Array = []
	for u in ["real_tex", "sim_tex", "mode", "opacity", "swipe_x", "flicker_phase", "real_texel", "has_real", "edge_color", "edge_gain", "diff_gain"]:
		var rx := RegEx.new()
		rx.compile("uniform\\s+\\w+\\s+" + u + "\\b")
		if rx.search(blend) == null:
			undecl.append(u)
	for u in ["real_tex", "sim_tex", "mode", "opacity", "swipe_x", "flicker_phase", "real_texel", "has_real"]:
		if not ov.contains("set_shader_parameter(\"%s\"" % u):
			undecl.append("set:" + u)
	_check("blend: every uniform is declared in the shader and the overlay view sets the eight it drives", undecl.is_empty() and blend.contains("shader_type canvas_item"), str(undecl))
	var modes_ok := ov.contains("const MODES: Array = [\"opacity\", \"difference\", \"edges\", \"flicker\", \"swipe\"]")
	for i in 5:
		modes_ok = modes_ok and blend.contains("mode == %d" % i)
	_check("blend: the five mode ids 0..4 (opacity, difference, edges, flicker, swipe) are branches of the shader and the view's MODES in that order", modes_ok and not blend.contains("mode == 5"))
	var claims_ok := true
	for needle in ["push_clock_claim", "push_camera_claim", "HudLayout.claim", "disable_3d", "_exit_tree", "func view_to_image", "I18n.t("]:
		claims_ok = claims_ok and (ws.contains(needle) or ov.contains(needle))
	_check("workspace: the clock claim, camera claim, HUD claim, the 3D toggle, the exit_tree release and view_to_image are all there", claims_ok)
	var leaked: Array = []
	var home_a := "C:" + "\\Users"
	var home_b := "C:/" + "Users"
	var movie := "atl" + "i.mov"
	for f in SLICE3_FILES:
		var src := FileAccess.get_file_as_string(str(f))
		if src.is_empty():
			leaked.append("missing:" + str(f))
		elif src.contains(home_a) or src.contains(home_b) or src.to_lower().contains(movie):
			leaked.append(str(f))
	_check("sources: every slice 3 file exists and carries no home folder or personal footage path", leaked.is_empty(), str(leaked))
	var me := FileAccess.get_file_as_string(SELF_SRC)
	var n_render := "RealCam" + "Renderer"
	var n_pick := "RealCam" + "WorldPick"
	var n_new := "RealCamFrame" + "Cache.new"
	var n_exec := "OS." + "execute"
	_check("selftest: it never names the renderer or the world pick, never builds the frame cache and never starts a process",
		not _mentions(me, n_render) and not _mentions(me, n_pick) and not me.contains(n_new) and not me.contains(n_exec))


## true when `needle` appears in `src` outside this file's own comment lines
## (the header comments above name the classes they leave alone).
func _mentions(src: String, needle: String) -> bool:
	for line in src.split("\n"):
		var t := (line as String).strip_edges()
		if t.begins_with("#") or t.begins_with("##"):
			continue
		if t.contains(needle):
			return true
	return false


# -- Slice 7: the cube render (RealCamCube, the plan's face size, the cube shader as text) -----------------------

const CUBE_SHADER := "res://scenes/ui/realcam/realcam_remap_cube.gdshader"
const DIALOG_SRC := "res://scenes/ui/climelapse_export_dialog.gd"
const CAPTURE_SRC := "res://core/climelapse/climelapse_capture.gd"


func _unitd(x: float, y: float, z: float) -> PackedFloat64Array:
	var n := sqrt(x * x + y * y + z * z)
	return PackedFloat64Array([x / n, y / n, z / n])


func _rand_dirs(n: int, seed_v: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var out: Array = []
	for _i in n:
		out.append(_unitd(rng.randfn(), rng.randfn(), rng.randfn()))
	return out


func _flat_axes() -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for face in RealCamCube.FACE_COUNT:
		for v in RealCamCube.AXES[face]:
			out.append(float(v))
	return out


func _test_cube() -> void:
	var inc := FileAccess.get_file_as_string(SHADER_INC)
	var cs := FileAccess.get_file_as_string(CUBE_SHADER)
	var rsrc := FileAccess.get_file_as_string(RENDERER_SRC)
	var dsrc := FileAccess.get_file_as_string(DIALOG_SRC)
	var csrc := FileAccess.get_file_as_string(CAPTURE_SRC)
	_check("cube: the cube shader, the dialog, the capture and the renderer read", not cs.is_empty() and not dsrc.is_empty() and not csrc.is_empty() and not rsrc.is_empty())

	# -- the shader as text, against the pure mirror --
	var ov := _const_floats(cs, "OVERLAP_DEG")
	_check("cube shader: OVERLAP_DEG = RealCamCube.OVERLAP_DEG = 5", ov.size() == 1 and ov[0] == RealCamCube.OVERLAP_DEG and RealCamCube.OVERLAP_DEG == 5.0, str(ov))
	var ids := PackedFloat64Array()
	for nm in ["FACE_FRONT", "FACE_LEFT", "FACE_RIGHT", "FACE_UP", "FACE_DOWN", "FACE_BACK", "FACE_COUNT"]:
		var v := _const_floats(cs, nm)
		ids.append(v[0] if v.size() == 1 else -1.0)
	_check("cube shader: the face ids and the count are RealCamCube's (front 0, left 1, right 2, up 3, down 4, back 5; 6)",
		ids == PackedFloat64Array([float(RealCamCube.FACE_FRONT), float(RealCamCube.FACE_LEFT), float(RealCamCube.FACE_RIGHT),
			float(RealCamCube.FACE_UP), float(RealCamCube.FACE_DOWN), float(RealCamCube.FACE_BACK), float(RealCamCube.FACE_COUNT)])
		and RealCamCube.FACE_FRONT == 0 and RealCamCube.FACE_BACK == 5 and RealCamCube.FACE_COUNT == 6, str(ids))
	var cs3 := cs.replace("vec3[6]", "vec3")
	var sh_axes := PackedFloat64Array()
	var fw := _const_floats(cs3, "FACE_FW")
	var rt := _const_floats(cs3, "FACE_RT")
	var upv := _const_floats(cs3, "FACE_UPV")
	_check("cube shader: three const arrays of 6 vec3 (forward, right, up)", fw.size() == 18 and rt.size() == 18 and upv.size() == 18, "%d %d %d" % [fw.size(), rt.size(), upv.size()])
	for face in RealCamCube.FACE_COUNT:
		for k in 3:
			sh_axes.append(fw[face * 3 + k] if fw.size() == 18 else NAN)
		for k in 3:
			sh_axes.append(rt[face * 3 + k] if rt.size() == 18 else NAN)
		for k in 3:
			sh_axes.append(upv[face * 3 + k] if upv.size() == 18 else NAN)
	_check("cube shader: the face axes are RealCamCube.AXES, number for number", sh_axes == _flat_axes())
	var tmatch := RegEx.new()
	tmatch.compile("uniform\\s+float\\s+face_tan_out\\s*=\\s*([0-9.]+)\\s*;")
	var tm_out := tmatch.search(cs)
	tmatch.compile("uniform\\s+float\\s+face_tan_in\\s*=\\s*([0-9.]+)\\s*;")
	var tm_in := tmatch.search(cs)
	_check("cube shader: the tangent defaults are tan(45 + overlap) and tan(45 - overlap)",
		tm_out != null and tm_in != null and _near(float(tm_out.get_string(1)), RealCamCube.tan_outer(), 1.0e-9) and _near(float(tm_in.get_string(1)), RealCamCube.tan_inner(), 1.0e-9))
	var samplers_ok := true
	for nm in RealCamCube.FACE_NAMES:
		var rx := RegEx.new()
		rx.compile("uniform\\s+sampler2D\\s+face_" + str(nm) + "\\b")
		samplers_ok = samplers_ok and rx.search(cs) != null and rsrc.contains("\"face_%s\"" % str(nm))
	_check("cube shader: one sampler per face, named as the renderer sets them", samplers_ok)
	var missing: Array = []
	for u in ["lut", "out_size", "f", "c", "rd_max", "supersample", "has_back", "face_tan_out", "face_tan_in", "face_f", "v1", "v2", "v3", "exposure", "wb_gain", "saturation"]:
		var rx := RegEx.new()
		rx.compile("uniform\\s+\\w+\\s+" + u + "\\b")
		if (rx.search(cs) == null and rx.search(inc) == null) or not rsrc.contains("set_shader_parameter(\"%s\"" % u):
			missing.append(u)
	_check("cube shader: every uniform it uses is declared and set by the renderer", missing.is_empty(), str(missing))
	var full_at := inc.find("vec4 cam_ray_full(")
	var full_end := inc.find("\n}\n", full_at)
	var full_body := inc.substr(full_at, full_end - full_at) if full_at >= 0 and full_end > full_at else ""
	_check("cube shader: it reads the lens through cam_ray_full, which has no 90 degree limit (the include's cam_ray still has)",
		cs.contains("cam_ray_full(") and not full_body.is_empty() and not full_body.contains("THETA_LIMIT") and full_body.contains("rd <= rd_max") and inc.contains("theta < THETA_LIMIT"))
	_check("cube shader: a canvas_item over the same include, dominant face, the feather smoothstep and the sums",
		cs.contains("shader_type canvas_item") and cs.contains("#include \"" + SHADER_INC + "\"") and cs.contains("int dominant_face(vec3 d)")
		and cs.contains("(face_tan_out - e) / (face_tan_out - face_tan_in)") and cs.contains("t * t * (3.0 - 2.0 * t)")
		and cs.contains("acc / wsum") and cs.contains("return OUTSIDE_COLOR;") and cs.contains("grade(lin, rho)") and cs.contains("linear_to_srgb(") and cs.contains("dFdx"))

	# -- faces and directions --
	var axis_ok := true
	for face in RealCamCube.FACE_COUNT:
		var ax: Array = RealCamCube.AXES[face]
		var f3 := Vector3(ax[0], ax[1], ax[2])
		var r3 := Vector3(ax[3], ax[4], ax[5])
		var u3 := Vector3(ax[6], ax[7], ax[8])
		axis_ok = axis_ok and _near(f3.length(), 1.0, 1e-12) and _near(r3.length(), 1.0, 1e-12) and _near(u3.length(), 1.0, 1e-12) \
			and _near(f3.dot(r3), 0.0, 1e-12) and _near(f3.dot(u3), 0.0, 1e-12) and _near(r3.dot(u3), 0.0, 1e-12) \
			and f3.dot(face_centre(face)) > 0.999999999
	_check("cube: every face has an orthonormal forward / right / up and its centre ray is its forward", axis_ok)
	var tie_ok := RealCamCube.face_of(_unitd(0.1, 0.2, 1.0)) == RealCamCube.FACE_FRONT and RealCamCube.face_of(_unitd(0.1, 0.2, -1.0)) == RealCamCube.FACE_BACK \
		and RealCamCube.face_of(_unitd(1.0, 0.2, 0.3)) == RealCamCube.FACE_RIGHT and RealCamCube.face_of(_unitd(-1.0, 0.2, 0.3)) == RealCamCube.FACE_LEFT \
		and RealCamCube.face_of(_unitd(0.1, 1.0, 0.3)) == RealCamCube.FACE_UP and RealCamCube.face_of(_unitd(0.1, -1.0, 0.3)) == RealCamCube.FACE_DOWN \
		and RealCamCube.face_of(PackedFloat64Array([0.5, 0.5, 0.5])) == RealCamCube.FACE_FRONT and RealCamCube.face_of(PackedFloat64Array([0.5, 0.5, 0.0])) == RealCamCube.FACE_RIGHT
	_check("cube: the dominant axis picks the face (ties go z, then x, then y)", tie_ok)
	var basis_ok := RealCamCube.face_basis(RealCamCube.FACE_FRONT).is_equal_approx(Basis.IDENTITY)
	for face in RealCamCube.FACE_COUNT:
		var b := RealCamCube.face_basis(face)
		basis_ok = basis_ok and _near(b.determinant(), 1.0, 1e-6) and b.is_equal_approx(b.orthonormalized())
	var fwd_ok := RealCamCube.face_basis(RealCamCube.FACE_RIGHT) * Vector3(0, 0, -1) == Vector3(1, 0, 0) \
		and RealCamCube.face_basis(RealCamCube.FACE_LEFT) * Vector3(0, 0, -1) == Vector3(-1, 0, 0) \
		and RealCamCube.face_basis(RealCamCube.FACE_UP) * Vector3(0, 0, -1) == Vector3(0, 1, 0) \
		and RealCamCube.face_basis(RealCamCube.FACE_DOWN) * Vector3(0, 0, -1) == Vector3(0, -1, 0) \
		and RealCamCube.face_basis(RealCamCube.FACE_BACK) * Vector3(0, 0, -1) == Vector3(0, 0, 1)
	_check("cube: the face camera bases are proper rotations; the front is the identity and each looks where its face points (Godot frame)", basis_ok and fwd_ok)
	# The Godot camera of each face sees a direction at the same tangent coordinates as face_ab.
	var dirs := _rand_dirs(400, 11)
	var link_worst := 0.0
	for face in RealCamCube.FACE_COUNT:
		var inv := RealCamCube.face_basis(face).inverse()
		for d in dirs:
			var ab := RealCamCube.face_ab(face, d)
			if ab[2] < 0.5:
				continue
			var local := inv * Vector3(d[0], d[1], -d[2])
			if -local.z <= 1.0e-3:
				continue
			link_worst = maxf(link_worst, maxf(absf(local.x / -local.z - ab[0]), absf(local.y / -local.z - ab[1])) / maxf(1.0, absf(ab[0]) + absf(ab[1])))
	_check("cube: a face camera's own basis agrees with face_ab (the shader's maths and the Camera3D are one frame)", link_worst < 1.0e-4, str(link_worst))

	# -- direction <-> face UV round trips (float64, 1e-6) --
	var uv_worst := 0.0
	var uv_ok := true
	for face in RealCamCube.FACE_COUNT:
		for iy in 17:
			for ix in 17:
				var u := float(ix) / 16.0
				var v := float(iy) / 16.0
				var d := RealCamCube.face_dir(face, u, v)
				var back := RealCamCube.face_uv(face, d)
				uv_ok = uv_ok and back[2] > 0.5 and _near(_len3(d), 1.0, 1e-12)
				uv_worst = maxf(uv_worst, maxf(absf(back[0] - u), absf(back[1] - v)))
	_check("cube: face uv -> direction -> face uv, every face on a 17 x 17 grid, within 1e-6", uv_ok and uv_worst < 1.0e-6, str(uv_worst))
	var dir_worst := 0.0
	var dir_ok := true
	var big := _rand_dirs(4000, 3)
	for d in big:
		var face := RealCamCube.face_of(d)
		var uv := RealCamCube.face_uv(face, d)
		dir_ok = dir_ok and uv[2] > 0.5 and uv[0] >= -1e-9 and uv[0] <= 1.0 + 1e-9 and uv[1] >= -1e-9 and uv[1] <= 1.0 + 1e-9
		var d2 := RealCamCube.face_dir(face, uv[0], uv[1])
		dir_worst = maxf(dir_worst, maxf(absf(d2[0] - d[0]), maxf(absf(d2[1] - d[1]), absf(d2[2] - d[2]))))
	_check("cube: direction -> dominant face -> uv -> direction, 4000 directions, uv inside the face and within 1e-6", dir_ok and dir_worst < 1.0e-6, str(dir_worst))
	var edge := RealCamCube.face_dir(RealCamCube.FACE_FRONT, 1.0, 0.5)
	_check("cube: a face's edge is 45 + 5 = 50 degrees off its axis (the 100 degree face)", _near(rad_to_deg(acos(edge[2])), 50.0, 1e-9) and _near(RealCamCube.face_fov_deg(), 100.0, 1e-12))
	var wf_worst := 0.0
	for d in big:
		# a smooth stand-in world: what each face would draw is the function at its own pixel's ray
		var w := RealCamCube.weights(d, true)
		var acc := 0.0
		for face in RealCamCube.FACE_COUNT:
			if w[face] > 0.0:
				var uv := RealCamCube.face_uv(face, d)
				var dd := RealCamCube.face_dir(face, uv[0], uv[1])
				acc += w[face] * (0.5 + 0.3 * dd[1] - 0.2 * dd[0] * dd[2])
		wf_worst = maxf(wf_worst, absf(acc - (0.5 + 0.3 * d[1] - 0.2 * d[0] * d[2])))
	_check("cube: a world function drawn per face and blended by the weights comes back exactly (1e-9)", wf_worst < 1.0e-9, str(wf_worst))

	# -- overlap weights --
	var sum_worst := 0.0
	var range_ok := true
	var n_cov := 0
	for ti in 131:
		for ai in 72:
			var d := RealCamCube.dir_of_angles(float(ti), float(ai) * 5.0)
			var w := RealCamCube.weights(d, false)
			var s := 0.0
			for x in w:
				s += x
				range_ok = range_ok and x >= 0.0 and x <= 1.0 + 1e-12
			sum_worst = maxf(sum_worst, absf(s - 1.0))
			if RealCamCube.covered(d, false):
				n_cov += 1
	_check("cube: with five faces every direction up to 130 degrees is covered and the weights sum to 1 (1e-12), each in [0, 1]", sum_worst < 1.0e-12 and range_ok and n_cov == 131 * 72, "%s %d" % [sum_worst, n_cov])
	var sum6 := 0.0
	var all_cov := true
	for d in big:
		var w6 := RealCamCube.weights(d, true)
		var s6 := 0.0
		for x in w6:
			s6 += x
		sum6 = maxf(sum6, absf(s6 - 1.0))
		all_cov = all_cov and RealCamCube.covered(d, true)
	_check("cube: with the back face the whole sphere is covered (4000 directions) and the weights still sum to 1", sum6 < 1.0e-12 and all_cov, str(sum6))
	var diag := RealCamCube.dir_of_angles(131.0, 45.0)
	_check("cube: five faces leave a hole at 131 degrees on the diagonal that the back face fills (why the back starts at 130, not 135)",
		not RealCamCube.covered(diag, false) and RealCamCube.covered(diag, true) and RealCamCube.weights(diag, false)[0] == 0.0
		and RealCamCube.dir_of_angles(130.0, 45.0)[2] < 0.0 and RealCamCube.covered(RealCamCube.dir_of_angles(130.0, 45.0), false) and RealCamCube.BACK_FACE_THETA_DEG == 130.0)
	var dom_ok := true
	var core_ok := true
	for d in big:
		var w := RealCamCube.weights(d, true)
		var face := RealCamCube.face_of(d)
		dom_ok = dom_ok and w[face] > 0.0
		var ab := RealCamCube.face_ab(face, d)
		if maxf(absf(ab[0]), absf(ab[1])) <= RealCamCube.tan_inner() - 1.0e-9:
			core_ok = core_ok and _near(w[face], 1.0, 1.0e-12)
	_check("cube: the face a ray is dominant in never has weight 0, and it has weight exactly 1 deep inside its core", dom_ok and core_ok)
	var prev_w := 1.0
	var mono := true
	var band_lo := -1.0
	var band_hi := -1.0
	for i in 2001:
		var t := 30.0 + 30.0 * float(i) / 2000.0
		var w := RealCamCube.weights(RealCamCube.dir_of_angles(t, 0.0), false)
		var wf := w[RealCamCube.FACE_FRONT]
		mono = mono and wf <= prev_w + 1e-12
		prev_w = wf
		if band_lo < 0.0 and wf < 1.0 - 1e-9:
			band_lo = t
		if band_hi < 0.0 and wf < 1e-12:
			band_hi = t
	var wmid := RealCamCube.weights(RealCamCube.dir_of_angles(45.0, 0.0), false)
	_check("cube: along the equator the front face feathers from 1 at 40 degrees to 0 at 50 (monotone), and the two faces split 50/50 on the seam",
		mono and _near(band_lo, 40.0, 0.05) and _near(band_hi, 50.0, 0.05) and _near(wmid[RealCamCube.FACE_FRONT], 0.5, 1e-9) and _near(wmid[RealCamCube.FACE_RIGHT], 0.5, 1e-9), "%s %s" % [band_lo, band_hi])
	var step_worst := 0.0
	var last_w := RealCamCube.weights(RealCamCube.dir_of_angles(30.0, 20.0), false)
	for i in range(1, 6001):
		var th := 30.0 + float(i) * 0.01
		var w := RealCamCube.weights(RealCamCube.dir_of_angles(th, 20.0), false)
		for k in RealCamCube.FACE_COUNT:
			step_worst = maxf(step_worst, absf(w[k] - last_w[k]))
		last_w = w
	_check("cube: no weight jumps across the overlap bands (a 0.01 degree step moves a weight by < 0.005)", step_worst < 0.005, str(step_worst))

	# -- the plan: when, and how big --
	var eq150 := CameraLens.make(1920, 1080, 960.0 / deg_to_rad(75.0), 1.0)
	var pc := RealCamOverscan.plan(eq150, RealCamOverscan.CAP_INTERACTIVE)
	_check("cube plan: the 150 degree equidistant lens (corner z 0.07, not needs_cube) uses the cube because its centre density is 0.22 < 0.6, with its old numbers intact",
		bool(pc["use_cube"]) and str(pc["cube_reason"]) == "density" and not bool(pc["needs_cube"]) and absi(int(pc["wo_uncapped"]) - 18520) <= 2 and _near(pc["centre_density"], 0.2212, 5e-4), str(pc))
	var fpx := int(pc["face_px"])
	_check("cube plan: five square faces of 1748 px, and the output's f is at least the face's f_o (the face is no sharper than the output at density 1)",
		fpx == 1748 and int(pc["n_faces"]) == 5 and not bool(pc["back_face"]) and _near(float(pc["corner_theta_deg"]), 86.02, 0.05) \
		and float(pc["face_f_o"]) <= eq150.f + 1e-9 and float(pc["face_f_o"]) > eq150.f - 1.0 and not bool(pc["face_capped"]) and _near(pc["face_fov_deg"], 100.0, 1e-9) and _near(pc["overlap_deg"], 5.0, 1e-12), str(pc))
	var eq120 := CameraLens.make(1920, 1080, 960.0 / deg_to_rad(60.0), 1.0)
	var p120 := RealCamOverscan.plan(eq120, RealCamOverscan.CAP_INTERACTIVE)
	_check("cube plan: a 120 degree equidistant lens keeps the single overscan (density 1) but still reports the face it would use",
		not bool(p120["use_cube"]) and str(p120["cube_reason"]) == "" and not bool(p120["needs_cube"]) and int(p120["wo"]) > 0 and int(p120["face_px"]) > 1000, str(p120))
	var p120h := RealCamOverscan.plan(CameraLens.make(1920, 1080, 1000.0, 0.0), 4096, 0.5)
	_check("cube plan: a deliberate density of 0.5 is not a trigger (the cap did not take anything away)", not bool(p120h["use_cube"]) and _near(p120h["centre_density"], 0.5, 1e-12))
	var wide := RealCamOverscan.plan(CameraLens.make(1920, 1080, 960.0 / deg_to_rad(90.0), 1.0), RealCamOverscan.CAP_EXPORT)
	_check("cube plan: a 180 degree lens needs_cube as before (sizes 0) and uses the cube, five faces", bool(wide["needs_cube"]) and bool(wide["use_cube"]) and str(wide["cube_reason"]) == "needs_cube" and wide["wo"] == 0 and int(wide["n_faces"]) == 5 and int(wide["face_px"]) > 0, str(wide))
	var huge := RealCamOverscan.plan(CameraLens.make(1920, 1080, 960.0 / deg_to_rad(135.0), 1.0), RealCamOverscan.CAP_EXPORT)
	_check("cube plan: a 270 degree lens, whose corners are past 130 degrees, adds the back face (six)",
		bool(huge["back_face"]) and int(huge["n_faces"]) == 6 and float(huge["corner_theta_deg"]) > RealCamCube.BACK_FACE_THETA_DEG, str(huge))
	var capped := RealCamCube.face_plan(3000.0, 1.0, RealCamOverscan.CAP_EXPORT)
	var small := RealCamCube.face_plan(100.0, 1.0)
	_check("cube plan: a face is capped at 4096 px (the density then falls), and never below the minimum",
		int(capped["face_px"]) == RealCamCube.CAP_FACE and bool(capped["face_capped"]) and float(capped["face_density"]) < 0.6 and int(small["face_px"]) >= RealCamCube.MIN_FACE and int(small["face_px"]) % 2 == 0)
	_check("cube plan: the trigger is 0.6 and the face cap is 4096", RealCamCube.DENSITY_TRIGGER == 0.6 and RealCamCube.CAP_FACE == 4096 and RealCamCube.OVERLAP_DEG == 5.0)

	# -- the wiring, read as text (the renderer makes viewports, so it is never loaded here) --
	_check("cube renderer: cube mode builds faces as children of the lens viewport with copied render settings and one shared, auto-exposure-off CameraAttributes",
		rsrc.contains("func _build_cube()") and rsrc.contains("_lens_svp.add_child(svp)") and rsrc.contains("ClimelapseCapture.copy_render_settings(_root_vp, svp, _opts)")
		and rsrc.contains("auto_exposure_enabled = false") and rsrc.contains("exposure_multiplier") and rsrc.contains("cam.attributes = _cube_attrs")
		and rsrc.contains("RealCamCube.face_basis(i)") and rsrc.contains("CUBE_SHADER_PATH") and rsrc.contains("force_cube") and rsrc.contains("bool(_plan[\"use_cube\"])"))
	_check("cube export: the dialog says \"Cube render: 5×\" instead of refusing, keeps the single-camera density warning, and the capture no longer refuses needs_cube",
		dsrc.contains("Cube render: 5× the GPU work") and dsrc.contains("use_cube") and dsrc.contains("elif float(rplan.get(\"centre_density\", 1.0)) < REALCAM_WARN_DENSITY")
		and not dsrc.contains("cannot draw yet") and not csrc.contains("not built yet") and not csrc.contains("bool(plan[\"needs_cube\"])"))


func face_centre(face: int) -> Vector3:
	var d := RealCamCube.face_dir(face, 0.5, 0.5)
	return Vector3(d[0], d[1], d[2])


func _len3(d: PackedFloat64Array) -> float:
	return sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2])


func _cleanup_tmp() -> void:
	var da := DirAccess.open(TMP_DIR)
	if da == null:
		return
	for f in da.get_files():
		da.remove(f)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_DIR))
