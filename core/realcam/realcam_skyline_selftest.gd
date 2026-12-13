extends SceneTree

## Offline deterministic selftest for the far-skyline refinement (F-052 slice 6,
## plans/REAL_CAMERA_MATCH_PLAN.md "Slice 6"): RealCamSkyline (masks, edges,
## the exact distance transform and its pyramid, the sim's far directions and
## the "map ends" report), the skyline residual kind and RealCamSolver.
## solve_skyline.
##
## SYNTHETIC IMAGES ONLY, a seeded RNG, a made-up mountain profile. The camera
## stands at the origin of a made-up world, 1920 x 1080 pinhole, f = 1663 px
## (60 degrees across); its masks are 480 x 270 (4 image px per mask px).
##
## Carries EXPECTED_CHECKS because a Godot runtime error aborts the enclosing
## test function while the suite still prints PASS.
##
## Run: Godot.exe.exe --headless --path . --import   (once, new class_names)
##      Godot.exe.exe --headless --path . --script core/realcam/realcam_skyline_selftest.gd

const EXPECTED_CHECKS := 63
const W := 1920
const H := 1080
const MW := 480
const MH := 270
const F_PX := 1663.0
const TRUTH_HEADING := 40.0
const TRUTH_PITCH := 4.0
const TRUTH_ROLL := 0.3
const NO_GEOMETRY := -10.0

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
	_rng.seed = 6061
	_test_edt_known()
	_test_edt_brute_force()
	_test_pyramid_and_sampling()
	_test_sky_mask()
	_test_edges_and_median()
	_test_sim_dirs()
	_test_map_ends_report()
	_test_residual_kind()
	_test_recovery()
	_test_clutter()
	_test_contract()
	print("REALCAM SKYLINE TIMINGS  %s" % [_timings])
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: check count drifted: expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _fails == 0:
		print("REALCAM SKYLINE SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("REALCAM SKYLINE SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


# -- Fixtures -------------------------------------------------------------------------------

## An L8 image from a function of (x, y) -> 0 / 255.
func _l8(w: int, h: int, fn: Callable) -> Image:
	var d := PackedByteArray()
	d.resize(w * h)
	for y in h:
		for x in w:
			d[y * w + x] = 255 if bool(fn.call(x, y)) else 0
	return Image.create_from_data(w, h, false, Image.FORMAT_L8, d)


func _truth_lens() -> CameraLens:
	return CameraLens.make(W, H, F_PX, 0.0)


## The made-up far mountains: elevation (rad) by compass azimuth (rad).
func _far_profile(az: float) -> float:
	return 0.10 + 0.05 * sin(3.0 * az + 0.4) + 0.03 * sin(7.0 * az + 1.1) + 0.015 * sin(17.0 * az)


## A near hill (an elevation, rad) between 46 and 52 degrees of azimuth, nothing elsewhere.
func _near_profile(az: float) -> float:
	return 0.26 if (az > 0.80 and az < 0.91) else NO_GEOMETRY


func _no_geometry(_az: float) -> float:
	return NO_GEOMETRY


## The sky mask of a made-up world seen from the origin with rotation `rot`
## (world -> camera): sky where the ray's elevation is above the profile.
## One bisection per column (the profile never overhangs).
func _paint(lens: CameraLens, rot: PackedFloat64Array, prof: Callable) -> Image:
	var d := PackedByteArray()
	d.resize(MW * MH)
	d.fill(0)
	var sx := float(lens.w) / float(MW)
	var sy := float(lens.h) / float(MH)
	for x in MW:
		var u := (float(x) + 0.5) * sx - 0.5
		var lo := 0
		var hi := MH
		while lo < hi:
			var mid := (lo + hi) / 2
			var v := (float(mid) + 0.5) * sy - 0.5
			var c := RealCamResiduals.unproject(lens, u, v)
			var w := RealCamLinalg.mat3_apply_t(rot, c[0], c[1], c[2])
			var up := asin(clampf(w[1], -1.0, 1.0)) > float(prof.call(atan2(w[0], -w[2])))
			if up:
				lo = mid + 1
			else:
				hi = mid
		for y in lo:
			d[y * MW + x] = 255
	return Image.create_from_data(MW, MH, false, Image.FORMAT_L8, d)


func _rot(h: float, p: float, r: float) -> PackedFloat64Array:
	return RealCamSolver.rot_of_angles(h, p, r)


func _xf(h: float, p: float, r: float) -> Transform3D:
	return Transform3D(RealCamPose.basis_of(h, p, r), Vector3.ZERO)


func _record(h: float, p: float, r: float, f: float = F_PX) -> Dictionary:
	var rec := RealCameraRecord.defaults()
	rec["id"] = "rc_0000abcd"
	var pose: Dictionary = rec["pose"]
	pose["site"] = [0.0, 0.0, 0.0]
	pose["heading_deg"] = h
	pose["pitch_deg"] = p
	pose["roll_deg"] = r
	var lens: Dictionary = rec["lens"]
	lens["f_px"] = f
	lens["fisheye"] = 0.0
	lens["k"] = [0.0, 0.0, 0.0, 0.0]
	return RealCameraRecord.from_dict(rec)


## Pyramid of a real sky mask, as the workspace builds it (the picture is W wide).
func _pyramid_of(real_mask: Image) -> Dictionary:
	return RealCamSkyline.dt_pyramid(RealCamSkyline.edge_image(real_mask), 4, W)


func _ang_err(rec: Dictionary) -> PackedFloat64Array:
	var p: Dictionary = rec["pose"]
	return PackedFloat64Array([
		absf(wrapf(float(p["heading_deg"]) - TRUTH_HEADING, -180.0, 180.0)),
		absf(float(p["pitch_deg"]) - TRUTH_PITCH),
		absf(float(p["roll_deg"]) - TRUTH_ROLL)])


func _max_of(a: PackedFloat64Array) -> float:
	var m := 0.0
	for v in a:
		m = maxf(m, v)
	return m


## The dirs of a sim rendered at `start` (all far, optional near geometry), through the pure pipeline.
func _sim_dirs(start_pose: Array, near: Callable, real_mask: Image = null) -> Dictionary:
	var lens := _truth_lens()
	var rot := _rot(start_pose[0], start_pose[1], start_pose[2])
	var far_p := Callable(self, "_far_profile")
	var near_p := near
	var all_p := func(az: float) -> float: return maxf(far_p.call(az), near_p.call(az))
	var mask_all := _paint(lens, rot, all_p)
	var mask_near := _paint(lens, rot, near_p)
	var opts := {}
	if real_mask != null:
		opts["real_mask"] = real_mask
	return RealCamSkyline.sim_skyline_dirs(mask_all, mask_near, lens, _xf(start_pose[0], start_pose[1], start_pose[2]), opts)


# -- The exact distance transform ------------------------------------------------------------

func _test_edt_known() -> void:
	# 5 x 3, an edge at (0, 0) and one at (4, 2): hand-computed distances.
	var img := _l8(5, 3, func(x: int, y: int) -> bool: return (x == 0 and y == 0) or (x == 4 and y == 2))
	var dt := RealCamSkyline.distance_transform(img)
	var want := [0.0, 1.0, 2.0, 2.2360680, 2.0,
		1.0, 1.4142136, 2.2360680, 1.4142136, 1.0,
		2.0, 2.2360680, 2.0, 1.0, 0.0]
	var worst := 0.0
	for i in 15:
		worst = maxf(worst, absf(dt[i] - float(want[i])))
	_check("edt: the 5 x 3 hand table (15 distances) is exact", dt.size() == 15 and worst < 1.0e-5, "worst %f" % worst)
	var none := RealCamSkyline.distance_transform(_l8(6, 4, func(_x: int, _y: int) -> bool: return false))
	_check("edt: an image with no edge reads 'very far' everywhere", none.size() == 24 and none[0] > 1.0e5 and none[23] > 1.0e5)
	var one := RealCamSkyline.distance_transform(_l8(7, 1, func(x: int, _y: int) -> bool: return x == 3))
	_check("edt: a single row is |x - 3|", one.size() == 7 and absf(one[0] - 3.0) < 1e-6 and absf(one[6] - 3.0) < 1e-6 and one[3] == 0.0)


func _test_edt_brute_force() -> void:
	var w := 40
	var h := 30
	var pts: Array = []
	var img := _l8(w, h, func(x: int, y: int) -> bool:
		var on := absi(hash(Vector2i(x * 7 + 3, y * 13 + 5))) % 100 < 6
		if on:
			pts.append(Vector2i(x, y))
		return on)
	var t0 := Time.get_ticks_usec()
	var dt := RealCamSkyline.distance_transform(img)
	_timings["edt_40x30_ms"] = snappedf(float(Time.get_ticks_usec() - t0) * 0.001, 0.1)
	var worst := 0.0
	for y in h:
		for x in w:
			var best := INF
			for p in pts:
				best = minf(best, Vector2(x - p.x, y - p.y).length())
			worst = maxf(worst, absf(dt[y * w + x] - best))
	_check("edt: 40 x 30 random edges match the brute force (%d edges)" % pts.size(), pts.size() > 20 and worst < 1.0e-4, "worst %f" % worst)


func _test_pyramid_and_sampling() -> void:
	# A horizontal line at row 20 of a 64 x 40 edge image standing for a 256-px-wide picture (4 px per pixel).
	var img := _l8(64, 40, func(_x: int, y: int) -> bool: return y == 20)
	var pyr := RealCamSkyline.dt_pyramid(img, 4, 256)
	var lv: Array = pyr["levels"]
	_check("pyramid: 4 levels, sizes 64x40, 32x20, 16x10, 8x5", lv.size() == 4 and int(lv[1]["w"]) == 32 and int(lv[2]["h"]) == 10 and int(lv[3]["w"]) == 8 and int(lv[3]["h"]) == 5)
	_check("pyramid: px per DT pixel is 4, 8, 16, 32 and the edge is seen", is_equal_approx(float(lv[0]["px"]), 4.0) and is_equal_approx(float(lv[3]["px"]), 32.0) and bool(pyr["has_edge"]))
	# Image pixel v at the line: pixel row 20 has its centre at (20 + 0.5) * 4 - 0.5 = 81.5.
	_check("sample: on the line it reads 0", _near(RealCamSkyline.sample_dt(pyr, 0, 100.0, 81.5), 0.0, 1e-4))
	_check("sample: 10 image px above the line reads 10", _near(RealCamSkyline.sample_dt(pyr, 0, 100.0, 71.5), 10.0, 1e-3), str(RealCamSkyline.sample_dt(pyr, 0, 100.0, 71.5)))
	_check("sample: bilinear between pixel centres (2 px off the line = 2)", _near(RealCamSkyline.sample_dt(pyr, 0, 31.0, 83.5), 2.0, 1e-3))
	var coarse := RealCamSkyline.sample_dt(pyr, 3, 100.0, 21.5)
	_check("sample: level 3 is within its own pixel size (32 px) of level 0", absf(coarse - 60.0) <= 32.0 + 1e-3, "coarse %f" % coarse)
	var outside := RealCamSkyline.sample_dt(pyr, 0, -40.0, 81.5)
	var border := RealCamSkyline.sample_dt(pyr, 0, -0.5 + 1.5, 81.5)
	_check("sample: outside the picture it is the border value plus the way out (40 px)", outside > border + 30.0 and outside < border + 45.0, "%f vs %f" % [outside, border])
	var empty_pyr := RealCamSkyline.dt_pyramid(_l8(8, 8, func(_x: int, _y: int) -> bool: return false), 2, 8)
	_check("pyramid: an image with no edge says so", not bool(empty_pyr["has_edge"]))


# -- Masks -------------------------------------------------------------------------------------

func _synthetic_photo(w: int, h: int) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	for y in h:
		for x in w:
			var horizon := 24 + int(8.0 * sin(float(x) / 9.0))
			var c: Color
			if y < horizon:
				var t := float(y) / float(horizon)
				c = Color(0.43 + 0.29 * t, 0.62 + 0.21 * t, 0.93 + 0.03 * t)
			else:
				c = Color(0.20, 0.24, 0.18)
			img.set_pixel(x, y, c)
	for y in range(50, 56):
		for x in range(40, 48):
			img.set_pixel(x, y, Color(0.8, 0.8, 0.78))  # a bright rock in the dark ground, not touching the sky
	for y in range(6, 8):
		for x in range(20, 23):
			img.set_pixel(x, y, Color(0.1, 0.1, 0.1))  # a bird in the sky
	return img


func _test_sky_mask() -> void:
	var w := 96
	var h := 64
	var photo := _synthetic_photo(w, h)
	var t0 := Time.get_ticks_usec()
	var mask := RealCamSkyline.sky_mask(photo, {"width": w})
	_timings["sky_mask_96_ms"] = snappedf(float(Time.get_ticks_usec() - t0) * 0.001, 0.1)
	_check("sky_mask: L8 and the asked width", mask.get_format() == Image.FORMAT_L8 and mask.get_width() == w and mask.get_height() == h)
	var bad := 0
	for y in h:
		for x in w:
			var horizon := 24 + int(8.0 * sin(float(x) / 9.0))
			var want := y < horizon
			if (mask.get_pixel(x, y).r > 0.5) != want:
				bad += 1
	_check("sky_mask: the sky above the ridge, the ridge below, no wrong pixel", bad == 0, "%d wrong" % bad)
	_check("sky_mask: the bright rock inside the ground is NOT sky (top-connected)", mask.get_pixel(43, 52).r < 0.5)
	_check("sky_mask: the bird is part of the sky (islands are filled)", mask.get_pixel(21, 6).r > 0.5)
	var edge := RealCamSkyline.skyline_edge(mask)
	var edge_ok := edge.size() == w
	for p in edge:
		var horizon2 := 24 + int(8.0 * sin(p.x / 9.0))
		if absf(p.y - float(horizon2 - 1)) > 0.01:
			edge_ok = false
	_check("skyline_edge: one point per column at the last sky pixel", edge_ok, "%d points" % edge.size())
	var big := RealCamSkyline.sky_mask(photo)
	_check("sky_mask: the default is 480 wide, the height by the aspect", big.get_width() == 480 and big.get_height() == 320)
	var mid_rows := RealCamSkyline.skyline_rows(big)
	var want_mid := (24 + int(8.0 * sin(48.0 / 9.0))) * 5
	_check("sky_mask: an upscaled copy keeps the ridge within 6 px", absi(mid_rows[240] - want_mid) <= 6, "%d vs %d" % [mid_rows[240], want_mid])
	var prep := RealCamSkyline.prepare_real([photo, photo], 384, {"width": w})
	var prep_pyr: Dictionary = prep.get("pyramid", {})
	_check("prepare_real: two frames voted into one mask, its skyline and a 4-level pyramid (px per pixel 4)",
			not prep.is_empty() and (prep["mask"] as Image).get_width() == w and (prep["edge_pts"] as PackedVector2Array).size() == w
			and int(prep_pyr.get("n_levels", 0)) == 4 and is_equal_approx(float(prep_pyr.get("scale0", 0.0)), 4.0) and bool(prep_pyr.get("has_edge", false)))
	_check("prepare_real: no frames, nothing", RealCamSkyline.prepare_real([], 384).is_empty() and RealCamSkyline.prepare_real([Image.new()], 384).is_empty())
	var plain := Image.create(32, 24, false, Image.FORMAT_RGB8)
	plain.fill(Color(0.5, 0.5, 0.5))
	var pm := RealCamSkyline.sky_mask(plain, {"width": 32})
	_check("sky_mask: a flat grey image does not crash and gives a mask", pm.get_width() == 32 and pm.get_format() == Image.FORMAT_L8)
	_check("sky_mask: an empty image gives an empty mask", RealCamSkyline.sky_mask(Image.new()).is_empty())


func _test_edges_and_median() -> void:
	var a := _l8(20, 12, func(_x: int, y: int) -> bool: return y < 6)
	var b := _l8(20, 12, func(_x: int, y: int) -> bool: return y < 6)
	var c := _l8(20, 12, func(x: int, y: int) -> bool: return y < 6 and not (x >= 4 and x < 9 and y >= 2))
	var med := RealCamSkyline.median_masks([a, b, c])
	var same := true
	for y in 12:
		for x in 20:
			if (med.get_pixel(x, y).r > 0.5) != (y < 6):
				same = false
	_check("median_masks: the frame with a 'cloud' in it is outvoted", same)
	var two := RealCamSkyline.median_masks([a, c])
	_check("median_masks: a tie is not sky (more than half must say sky)", two.get_pixel(5, 3).r < 0.5 and two.get_pixel(15, 3).r > 0.5)
	_check("median_masks: no masks, none returned", RealCamSkyline.median_masks([]).is_empty())
	var ei := RealCamSkyline.edge_image(a)
	var n_edge := 0
	for y in 12:
		for x in 20:
			if ei.get_pixel(x, y).r > 0.5:
				n_edge += 1
	_check("edge_image: the sky pixels over the ridge only (one row of 20)", n_edge == 20 and ei.get_pixel(3, 5).r > 0.5 and ei.get_pixel(3, 6).r < 0.5)
	var render := Image.create(8, 4, false, Image.FORMAT_RGB8)
	render.fill(Color(1, 0, 1))
	for x in 8:
		render.set_pixel(x, 3, Color(0.3, 0.4, 0.2))
	render.set_pixel(2, 3, Color(1.0, 0.2, 0.7))  # a pink roof is not the background
	var sm := RealCamSkyline.sim_sky_mask(render)
	_check("sim_sky_mask: magenta is sky, geometry (even pink) is not", sm.get_pixel(0, 0).r > 0.5 and sm.get_pixel(5, 3).r < 0.5 and sm.get_pixel(2, 3).r < 0.5)


# -- The sim's far skyline --------------------------------------------------------------------

func _test_sim_dirs() -> void:
	var start := [41.5, 4.0, -0.4]
	var t0 := Time.get_ticks_usec()
	var res := _sim_dirs(start, Callable(self, "_no_geometry"))
	_timings["sim_masks_and_dirs_ms"] = snappedf(float(Time.get_ticks_usec() - t0) * 0.001, 1.0)
	var dirs: PackedVector3Array = res["dirs"]
	_check("sim dirs: every column with a skyline gives a far direction when nothing is near", dirs.size() > 400 and int(res["n_far"]) == dirs.size(), "%d dirs, %d far" % [dirs.size(), int(res["n_far"])])
	var worst := 0.0
	var worst_len := 0.0
	for d in dirs:
		var el := asin(clampf(d.y, -1.0, 1.0))
		var az := atan2(d.x, -d.z)
		worst = maxf(worst, absf(rad_to_deg(el - _far_profile(az))))
		worst_len = maxf(worst_len, absf(d.length() - 1.0))
	_check("sim dirs: they lie on the made-up profile within one mask pixel (0.14 degrees) and are unit", worst < 0.15 and worst_len < 1e-5, "%f deg" % worst)
	var near_res := _sim_dirs(start, Callable(self, "_near_profile"))
	var nd: PackedVector3Array = near_res["dirs"]
	var inside := 0
	for d in nd:
		var az2 := atan2(d.x, -d.z)
		if az2 > 0.81 and az2 < 0.90:
			inside += 1
	_check("sim dirs: no direction where a near hill (inside 2 km) makes the skyline", inside == 0 and nd.size() > 300 and nd.size() < dirs.size(), "%d inside, %d of %d" % [inside, nd.size(), dirs.size()])
	_check("sim dirs: the report has no masked-out width when no real mask is given", float(res["masked_out_frac"]) == 0.0 and int(res["n_masked"]) == 0)
	var cols: PackedInt32Array = res["cols"]
	_check("sim dirs: a column index for each direction, in order", cols.size() == dirs.size() and cols[0] < cols[cols.size() - 1])
	var lens := _truth_lens()
	var flat := _l8(MW, MH, func(_x: int, y: int) -> bool: return y < 100)
	var all_sky := _l8(MW, MH, func(_x: int, _y: int) -> bool: return true)
	var hand := RealCamSkyline.sim_skyline_dirs(flat, all_sky, lens, Transform3D.IDENTITY)
	# Centre column, last sky row 99: the pixel centre (u, v) = ((x + 0.5) * 4 - 0.5, 99.5 * 4 - 0.5) through an identity camera (forward -Z).
	var hd: PackedVector3Array = hand["dirs"]
	var u := (float(hand["cols"][240]) + 0.5) * 4.0 - 0.5
	var v := 99.5 * 4.0 - 0.5
	var ex := (u - lens.cx) / lens.f
	var ey := -(v - lens.cy) / lens.f
	var ez := -1.0
	var ln := sqrt(ex * ex + ey * ey + ez * ez)
	var want := Vector3(ex / ln, ey / ln, ez / ln)
	_check("sim dirs: a flat skyline at mask row 99 unprojects to the hand-computed ray", hd.size() == MW and hd[240].distance_to(want) < 1e-6, "%s vs %s" % [hd[240], want])


func _test_map_ends_report() -> void:
	var lens := _truth_lens()
	var sim_all := _l8(MW, MH, func(_x: int, y: int) -> bool: return y < 150)
	var sim_near := _l8(MW, MH, func(_x: int, _y: int) -> bool: return true)
	# The real frame has mountains (a skyline at row 80) in the left half, the sim's own flat ridge in the right.
	var real := _l8(MW, MH, func(x: int, y: int) -> bool: return y < (80 if x < 240 else 150))
	var res := RealCamSkyline.sim_skyline_dirs(sim_all, sim_near, lens, Transform3D.IDENTITY, {"real_mask": real})
	_check("map ends: half the width has a real skyline the sim has no geometry for", _near(float(res["masked_out_frac"]), 0.5, 0.02) and int(res["n_masked"]) == 240, "%f" % float(res["masked_out_frac"]))
	_check("map ends: those columns give no direction, the others do", (res["dirs"] as PackedVector3Array).size() == 240 and int(res["n_far"]) == 480)
	var same := RealCamSkyline.sim_skyline_dirs(sim_all, sim_near, lens, Transform3D.IDENTITY, {"real_mask": sim_all})
	_check("map ends: a real frame with the sim's own skyline masks nothing", float(same["masked_out_frac"]) == 0.0)
	var slightly := _l8(MW, MH, func(_x: int, y: int) -> bool: return y < 140)
	var close := RealCamSkyline.sim_skyline_dirs(sim_all, sim_near, lens, Transform3D.IDENTITY, {"real_mask": slightly})
	_check("map ends: a real skyline 10 mask px higher is inside the pose slop (2.5 degrees), not 'the map ends'", float(close["masked_out_frac"]) == 0.0)


# -- The residual kind ---------------------------------------------------------------------------

func _test_residual_kind() -> void:
	var edge := _l8(MW, MH, func(_x: int, y: int) -> bool: return y == 100)
	var pyr := RealCamSkyline.dt_pyramid(edge, 4, W)
	var lens := _truth_lens()
	var st := {"R": _rot(0.0, 0.0, 0.0), "C": PackedFloat64Array([0.0, 0.0, 0.0]), "lens": lens,
		"params": PackedFloat64Array(), "sun_az_by_frame": {}, "water_level_y": NAN, "sky_pyr": pyr, "sky_level": 0}
	# The ray straight ahead lands on (959.5, 539.5): 8 px above... mask row 100 is image row ~400.
	var r := RealCamResiduals.eval(RealCamResiduals.SKYLINE, {"d": PackedFloat64Array([0.0, 0.0, -1.0])}, st)
	var want := RealCamSkyline.sample_dt(pyr, 0, lens.cx, lens.cy)
	_check("skyline residual: DT at the projected pixel, in image px", r.size() == 1 and _near(r[0], want, 1e-9) and want > 100.0, str(r))
	_check("skyline residual: a direction behind the camera cannot be evaluated", RealCamResiduals.eval(RealCamResiduals.SKYLINE, {"d": PackedFloat64Array([0.0, 0.0, 1.0])}, st).is_empty())
	var st_none := st.duplicate()
	st_none["sky_pyr"] = {}
	_check("skyline residual: no pyramid, no residual", RealCamResiduals.eval(RealCamResiduals.SKYLINE, {"d": PackedFloat64Array([0.0, 0.0, -1.0])}, st_none).is_empty())
	# Near the border the residual fades (zero at the edge, zero outside, full 12 px in).
	var d_right := Vector3(float(W) * 0.5, 0.0, -F_PX).normalized()  # lands 960 px right of the centre: x = 1919.5, the outer edge
	var d_in := Vector3(float(W) * 0.5 - 40.0, 0.0, -F_PX).normalized()  # lands 40 px inside the right border
	var d_out := Vector3(float(W) * 0.5 + 60.0, 0.0, -F_PX).normalized()  # 60 px past it
	var r_edge := RealCamResiduals.eval(RealCamResiduals.SKYLINE, {"d": PackedFloat64Array([d_right.x, d_right.y, d_right.z])}, st)
	var r_in := RealCamResiduals.eval(RealCamResiduals.SKYLINE, {"d": PackedFloat64Array([d_in.x, d_in.y, d_in.z])}, st)
	var r_out := RealCamResiduals.eval(RealCamResiduals.SKYLINE, {"d": PackedFloat64Array([d_out.x, d_out.y, d_out.z])}, st)
	_check("skyline residual: it fades to 0 at the picture's border and past it (not a pull), full 40 px in", r_edge.size() == 1 and absf(r_edge[0]) < 1e-3 and r_out.size() == 1 and r_out[0] == 0.0 and r_in.size() == 1 and r_in[0] > 100.0, "%s %s %s" % [r_edge, r_in, r_out])
	_check("skyline residual: the kind is Cauchy-loss and weight 1", RealCamResiduals.LOSS[RealCamResiduals.SKYLINE] == "cauchy" and float(RealCamResiduals.WEIGHT[RealCamResiduals.SKYLINE]) == 1.0)
	# The camera position plays no part: the same answer from anywhere.
	var st_moved := st.duplicate()
	st_moved["C"] = PackedFloat64Array([500.0, 30.0, -200.0])
	var r2 := RealCamResiduals.eval(RealCamResiduals.SKYLINE, {"d": PackedFloat64Array([0.0, 0.0, -1.0])}, st_moved)
	_check("skyline residual: the camera position is not read (directions are at infinity)", r2.size() == 1 and r2[0] == r[0])


# -- The solve ---------------------------------------------------------------------------------

func _truth_real_mask() -> Image:
	return _paint(_truth_lens(), _rot(TRUTH_HEADING, TRUTH_PITCH, TRUTH_ROLL), Callable(self, "_far_profile"))


func _test_recovery() -> void:
	var real := _truth_real_mask()
	var pyr := _pyramid_of(real)
	var start := [TRUTH_HEADING + 1.5, TRUTH_PITCH, TRUTH_ROLL - 0.7]
	var sim := _sim_dirs(start, Callable(self, "_no_geometry"), real)
	var rec := _record(start[0], start[1], start[2])
	var flags := {"focal": false, "curve": "off"}
	var t0 := Time.get_ticks_usec()
	var res := RealCamSolver.solve_skyline(rec, {"dirs": sim["dirs"], "pyramid": pyr}, {"flags": flags})
	_timings["solve_skyline_ms"] = snappedf(float(Time.get_ticks_usec() - t0) * 0.001, 1.0)
	_check("recovery: the solve runs and fits", bool(res["ok"]) and bool(res["fit"]), str(res.get("message")))
	var err := _ang_err(res["rec_out"])
	_timings["recovery_err_deg"] = snappedf(_max_of(err), 0.0001)
	_check("recovery: heading 1.5 and roll 0.7 degrees off, back within 0.05 degrees (worst %.4f)" % _max_of(err), _max_of(err) < 0.05, str(err))
	var lv: Array = res["levels"]
	_check("recovery: four levels, coarse to fine (3, 2, 1, 0)", lv.size() == 4 and int(lv[0]["level"]) == 3 and int(lv[3]["level"]) == 0)
	_check("recovery: the fine level's RMS is under 3 px (one mask pixel is 4)", float(lv[3]["rms_px"]) < 3.0, str(lv))
	_check("recovery: 1.5 degrees is not far enough to need a re-render", not bool(res["needs_rerender"]) and float(res["rot_moved_deg"]) > 1.0 and float(res["rot_moved_deg"]) < 2.0, str(res["rot_moved_deg"]))
	var names: Array = res["active"]
	_check("recovery: rotation only (focal and curve off), never position", names == ["rot_x", "rot_y", "rot_z"], str(names))
	var again := RealCamSolver.solve_skyline(rec, {"dirs": sim["dirs"], "pyramid": pyr}, {"flags": flags})
	_check("recovery: deterministic", float((again["rec_out"]["pose"] as Dictionary)["heading_deg"]) == float((res["rec_out"]["pose"] as Dictionary)["heading_deg"]) and float(again["cost"]) == float(res["cost"]))
	# The focal length too (1 % off): the heading stays right.
	var rec_f := _record(start[0], start[1], start[2], F_PX * 1.01)
	var res_f := RealCamSolver.solve_skyline(rec_f, {"dirs": sim["dirs"], "pyramid": pyr}, {"flags": {"focal": true, "curve": "off"}})
	var err_f := _ang_err(res_f["rec_out"])
	var f_err := absf(float((res_f["rec_out"]["lens"] as Dictionary)["f_px"]) / F_PX - 1.0)
	_check("recovery with the focal length solved: heading within 0.1 degrees, f within 0.5 %% (%.4f deg, %.3f %%)" % [_max_of(err_f), f_err * 100.0], _max_of(err_f) < 0.1 and f_err < 0.005, str(err_f))
	# A 3 degree start: the rotation moves more than 2 degrees, the result says the sim's directions are stale.
	var start3 := [TRUTH_HEADING + 3.0, TRUTH_PITCH, TRUTH_ROLL]
	var sim3 := _sim_dirs(start3, Callable(self, "_no_geometry"), real)
	var res3 := RealCamSolver.solve_skyline(_record(start3[0], start3[1], start3[2]), {"dirs": sim3["dirs"], "pyramid": pyr}, {"flags": flags})
	_check("recovery: a 3 degree start moves the rotation > 2 degrees: needs_rerender", bool(res3["needs_rerender"]) and float(res3["rot_moved_deg"]) > 2.0 and _max_of(_ang_err(res3["rec_out"])) < 0.1, "%f deg, err %s" % [float(res3["rot_moved_deg"]), _ang_err(res3["rec_out"])])


func _test_clutter() -> void:
	var real := _truth_real_mask()
	# Tree-like clutter: bumps 3 to 10 mask px high and 2 to 5 columns wide on ~20 % of the columns (the real
	# frame's skyline is raised there; the sim has no trees).
	var rows := RealCamSkyline.skyline_rows(real)
	var d := real.get_data()
	var x := 3
	var bumped := 0
	while x < MW - 6:
		if _rng.randf() < 0.08:
			var bw := _rng.randi_range(2, 5)
			var bh := _rng.randi_range(3, 10)
			for xx in range(x, mini(x + bw, MW)):
				for y in range(maxi(rows[xx] - bh, 0), rows[xx]):
					d[y * MW + xx] = 0
				bumped += 1
			x += bw + 1
		else:
			x += 1
	var noisy := Image.create_from_data(MW, MH, false, Image.FORMAT_L8, d)
	var pyr := _pyramid_of(noisy)
	var start := [TRUTH_HEADING + 1.5, TRUTH_PITCH, TRUTH_ROLL - 0.7]
	var sim := _sim_dirs(start, Callable(self, "_no_geometry"), noisy)
	var rec := _record(start[0], start[1], start[2])
	var res := RealCamSolver.solve_skyline(rec, {"dirs": sim["dirs"], "pyramid": pyr}, {"flags": {"focal": false, "curve": "off"}})
	var err := _ang_err(res["rec_out"])
	_timings["clutter_err_deg"] = snappedf(_max_of(err), 0.0001)
	_check("clutter: %d of %d columns raised by tree-like bumps; the Cauchy loss keeps the error under 0.1 degrees (worst %.4f)" % [bumped, MW, _max_of(err)], bumped > 80 and bool(res["ok"]) and _max_of(err) < 0.1, str(err))
	# What the loss buys: the same data with plain least squares would be pulled by every bump (informational, not asserted).
	_check("clutter: the bumps show up as outliers, not as a bad fit", int(res["outliers"]) > 10 and bool(res["fit"]), "%d outliers" % int(res["outliers"]))


func _test_contract() -> void:
	var real := _truth_real_mask()
	var pyr := _pyramid_of(real)
	var start := [TRUTH_HEADING + 1.0, TRUTH_PITCH, TRUTH_ROLL]
	var sim := _sim_dirs(start, Callable(self, "_no_geometry"), real)
	var rec := _record(start[0], start[1], start[2])
	var flags: Dictionary = (rec["solve"] as Dictionary)["flags"]
	flags["position"] = true
	flags["principal"] = true
	flags["focal"] = false
	flags["curve"] = "off"
	var res := RealCamSolver.solve_skyline(rec, {"dirs": sim["dirs"], "pyramid": pyr})
	var names: Array = res["active"]
	_check("contract: position and principal flags are never active for the skyline", not names.has("pos_x") and not names.has("cx") and not names.has("clock_offset_s"), str(names))
	var site: Array = (res["rec_out"]["pose"] as Dictionary)["site"]
	var lens_out: Dictionary = res["rec_out"]["lens"]
	_check("contract: the camera's place and the principal point are untouched", float(site[0]) == 0.0 and float(site[1]) == 0.0 and float(lens_out["cx"]) == float((rec["lens"] as Dictionary)["cx"]))
	_check("contract: solve.last says it came from the skyline", str(((res["rec_out"]["solve"] as Dictionary)["last"] as Dictionary).get("source", "")) == "skyline")
	var no_edge := RealCamSolver.solve_skyline(rec, {"dirs": sim["dirs"], "pyramid": RealCamSkyline.dt_pyramid(_l8(16, 9, func(_x: int, _y: int) -> bool: return false), 2, W)})
	_check("contract: a frame with no skyline is refused (skyline_no_edge)", not bool(no_edge["ok"]) and str(no_edge["message"]) == RealCamSolver.MSG_SKY_NO_EDGE)
	var few := RealCamSolver.solve_skyline(rec, {"dirs": PackedVector3Array([Vector3(0, 0, -1), Vector3(0.01, 0.1, -1).normalized()]), "pyramid": pyr})
	_check("contract: fewer than 20 directions are refused (skyline_too_few)", not bool(few["ok"]) and str(few["message"]) == RealCamSolver.MSG_SKY_FEW)
	var behind := PackedVector3Array()
	for i in 40:
		behind.append(Vector3(0, 0, 1))
	var back := RealCamSolver.solve_skyline(rec, {"dirs": behind, "pyramid": pyr})
	_check("contract: directions behind the camera are left out, then too few remain", not bool(back["ok"]) and str(back["message"]) == RealCamSolver.MSG_SKY_FEW)
	# The slice-4 solve still ignores the skyline: a pairs-less solve is refused as before.
	var s4 := RealCamSolver.solve(rec, {"pairs": [], "horizon": [], "shadows": [], "facts": {}, "flags": {}})
	_check("contract: the clicked-pair solve is unchanged (no pairs, no solve)", not bool(s4["ok"]) and str(s4["message"]) == RealCamSolver.MSG_NOT_ENOUGH)
	_check("contract: constants (levels 3 2 1 0, re-render past 2 degrees, FAR_SPLIT_M 2000)", RealCamSolver.SKY_LEVELS == [3, 2, 1, 0] and RealCamSolver.SKY_RERENDER_DEG == 2.0 and RealCamSkyline.FAR_SPLIT_M == 2000.0 and RealCamSkyline.MASK_WIDTH == 480)
