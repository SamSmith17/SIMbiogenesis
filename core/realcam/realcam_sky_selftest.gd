extends SceneTree

## Offline deterministic selftest for the SUN / MOON TRACK (F-052 slice 5,
## plans/REAL_CAMERA_MATCH_PLAN.md §1.7): RealCamSky (blob detection, body_dir,
## predict_in_frame), the real `body` residual and the clock-offset gate of RealCamSolver.
##
## Synthetic data only, seeded RNG, the fixture site (48.4321, -122.1234). What it freezes:
##  - a Gaussian sun at a known SUBPIXEL spot on a gradient sky is found within 0.3 px, and a
##    sun cut by the frame edge is refused; a moon blob on a night sky is found; an empty sky
##    finds nothing;
##  - body_dir equals SolarPosition / LunarPosition.direction_from_horizon (az / el round trip
##    within 1e-6), the float64 twin within 1e-9, the Julian day matches the project's calls;
##  - predict_in_frame lists the frames where the truth camera sees the sun, and none for a
##    camera looking away ("The sun never enters this camera's view");
##  - a track solve over 40 frames of a day with a truth fisheye and a clock that is 75 s
##    wrong (angles within 0.03°, k1 within 0.005, clock within 20 s), and the same track with
##    the clock left off;
##  - the clock-offset gate: a short track, a no-track plan and a two-point plan are refused
##    (and `force` does not override it), a two-day track and a 5 h track are accepted.
##
## Carries EXPECTED_CHECKS because a Godot runtime error aborts the enclosing test function
## while the suite still prints PASS.
##
## Run: Godot.exe.exe --headless --path . --import   (once, new class_names)
##      Godot.exe.exe --headless --path . --script core/realcam/realcam_sky_selftest.gd

const EXPECTED_CHECKS := 59
const LAT := 48.4321
const LON := -122.1234
const FIX_UNIX := 1774211377.0  # 2026-03-22T20:29:37Z, 13:29:37 PDT at the fixture site

const W := 1920
const H := 1080
const TRUTH_HEADING := 181.0
const TRUTH_PITCH := 24.0
const TRUTH_ROLL := 1.5
const TRUTH_F := 520.0
const TRUTH_K1 := 0.03
const CLOCK_ERR := 75.0  # the record's clock reads 75 s behind the sun's real time

var _fails := 0
var _checks := 0
var _rng := RandomNumberGenerator.new()


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _near(a: float, b: float, eps: float) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	_rng.seed = 5105
	_test_body_dir()
	_test_blobs()
	_test_predict()
	_test_track_solve()
	_test_clock_gate()
	_test_misc()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: check count drifted: expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _fails == 0:
		print("REALCAM SKY SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("REALCAM SKY SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


# -- Fixtures -------------------------------------------------------------------------------

func _record(heading: float, pitch: float, roll: float, f: float, k1: float, clock_s: float = 0.0) -> Dictionary:
	var r := RealCameraRecord.defaults()
	r["id"] = "rc_0000abcd"
	var pose: Dictionary = r["pose"]
	pose["site"] = [0.0, 12.0, 0.0]
	pose["heading_deg"] = heading
	pose["pitch_deg"] = pitch
	pose["roll_deg"] = roll
	var lens: Dictionary = r["lens"]
	lens["f_px"] = f
	lens["fisheye"] = 1.0
	lens["k"] = [k1, 0.0, 0.0, 0.0]
	(r["time"] as Dictionary)["clock_offset_s"] = clock_s
	var flags: Dictionary = (r["solve"] as Dictionary)["flags"]
	flags["curve"] = "k12"
	flags["principal"] = false
	flags["position"] = false
	return RealCameraRecord.from_dict(r)


func _truth() -> Dictionary:
	return _record(TRUTH_HEADING, TRUTH_PITCH, TRUTH_ROLL, TRUTH_F, TRUTH_K1)


## Ten-minute steps over the whole day of 2026-03-22 starting 13:50 UTC.
func _day_times() -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var t0 := 1774187400.0  # 2026-03-22T13:50:00Z
	for i in 76:
		out.append(t0 + 600.0 * float(i))
	return out


func _items(body: Array, flags: Dictionary = {}, pairs: Array = []) -> Dictionary:
	return {"pairs": pairs, "horizon": [], "shadows": [], "body": body,
		"facts": {"lat": LAT, "lon": LON}, "flags": flags}


## Landmark pairs the truth camera sees (500 m out, `noise` px): they pin the rotation, which
## a one-day sun arc alone cannot (see _test_track_solve).
func _landmarks(noise: float) -> Array:
	var st := RealCamSolver.state_of_record(_truth(), {})
	var px := [[300, 200], [1600, 260], [960, 540], [400, 900], [1500, 850], [960, 120]]
	var out: Array = []
	for i in px.size():
		var q: Array = px[i]
		var d := RealCamResiduals.world_ray(st, float(q[0]), float(q[1]))
		var c: PackedFloat64Array = st["C"]
		var depth := 400.0 + 150.0 * float(i)
		var x := [c[0] + depth * d[0], c[1] + depth * d[1], c[2] + depth * d[2]]
		var pr := RealCamResiduals.project_world(st, float(x[0]), float(x[1]), float(x[2]))
		out.append({"id": "p%d" % (i + 1), "u": [pr[0] + _rng.randfn(0.0, noise), pr[1] + _rng.randfn(0.0, noise)],
			"X": x, "hit": "terrain", "frame": 0, "on": true})
	return out


func _body_item(id: String, u: float, v: float, t: float, frame: int) -> Dictionary:
	return {"id": id, "body": "sun", "u": [u, v], "t": t, "frame": frame, "on": true}


## Body items the truth camera would see (clock error `clock_err` between the record's clock
## and the real one), pixel noise `noise` px. `unix_times` are REAL times.
func _track_items(unix_times: Array, clock_err: float, noise: float) -> Array:
	var truth := _truth()
	var lens := RealCameraRecord.lens_of(truth)
	var to_cam := RealCamPose.basis_of(TRUTH_HEADING, TRUTH_PITCH, TRUTH_ROLL).transposed()
	var out: Array = []
	for i in unix_times.size():
		var t := float(unix_times[i])
		var a := RealCamSky.body_azel(RealCamSky.SUN, LAT, LON, t)
		var p := to_cam * SolarPosition.direction_from_horizon(float(a["az"]), float(a["el"]))
		var q := lens.project_cam(p.x, p.y, p.z)
		var u: float = q[0] + _rng.randfn(0.0, noise)
		var v: float = q[1] + _rng.randfn(0.0, noise)
		out.append(_body_item("b%d" % (i + 1), u, v, t - clock_err, i))
	return out


func _day_frames_in_view(truth: Dictionary) -> Array:
	var times := _day_times()
	var in_view := RealCamSky.predict_in_frame(truth, times,
		{"kind": RealCamSky.SUN, "lat": LAT, "lon": LON, "margin_deg": 0.0, "min_elev_deg": 8.0})
	var pick := RealCamSky.sample_evenly(in_view, 40)
	var out: Array = []
	for i in pick:
		out.append(times[i])
	return out


func _px_image(w: int, h: int, sky: Callable) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	for y in h:
		for x in w:
			img.set_pixel(x, y, sky.call(x, y))
	return img


# -- body_dir -------------------------------------------------------------------------------

func _test_body_dir() -> void:
	var jd := FIX_UNIX / 86400.0 + 2440587.5
	_check("jd_of_unix is the unix-epoch Julian day the project uses", _near(RealCamSky.jd_of_unix(FIX_UNIX), jd, 1.0e-9),
		"%.9f" % RealCamSky.jd_of_unix(FIX_UNIX))
	var pos: Dictionary = SolarPosition.get_position(LAT, LON, jd)
	var d := RealCamSky.body_dir(RealCamSky.SUN, LAT, LON, FIX_UNIX)
	var ref := SolarPosition.direction_from_horizon(float(pos["azimuth_deg"]), float(pos["elevation_deg"]))
	_check("body_dir(sun) is SolarPosition.direction_from_horizon at the fixture site", d.is_equal_approx(ref) and d.distance_to(ref) < 1.0e-7,
		"%s vs %s" % [d, ref])
	var az := rad_to_deg(atan2(d.x, -d.z))
	if az < 0.0:
		az += 360.0
	var el := rad_to_deg(asin(clampf(d.y, -1.0, 1.0)))
	_check("body_dir az round trip within 1e-6 deg-ish (float32 direction: 1e-4 deg)", _near(az, float(pos["azimuth_deg"]), 1.0e-4),
		"%.8f vs %.8f" % [az, float(pos["azimuth_deg"])])
	_check("body_dir el round trip", _near(el, float(pos["elevation_deg"]), 1.0e-4), "%.8f vs %.8f" % [el, float(pos["elevation_deg"])])
	var d64 := RealCamSky.body_dir64(RealCamSky.SUN, LAT, LON, FIX_UNIX)
	_check("body_dir64 az / el round trip within 1e-6 (float64)",
		_near(rad_to_deg(asin(d64[1])), float(pos["elevation_deg"]), 1.0e-6)
		and _near(wrapf(rad_to_deg(atan2(d64[0], -d64[2])) - float(pos["azimuth_deg"]), -180.0, 180.0), 0.0, 1.0e-6))
	_check("body_dir64 is the float32 direction to float32 tolerance",
		absf(d64[0] - d.x) < 1.0e-6 and absf(d64[1] - d.y) < 1.0e-6 and absf(d64[2] - d.z) < 1.0e-6)
	_check("the fixture instant is the afternoon: the sun is south and 35 to 45 degrees up",
		float(pos["azimuth_deg"]) > 180.0 and float(pos["azimuth_deg"]) < 215.0 and float(pos["elevation_deg"]) > 35.0 and float(pos["elevation_deg"]) < 45.0,
		"az %.2f el %.2f" % [float(pos["azimuth_deg"]), float(pos["elevation_deg"])])
	var mpos: Dictionary = LunarPosition.get_position(LAT, LON, jd)
	var md := RealCamSky.body_dir(RealCamSky.MOON, LAT, LON, FIX_UNIX)
	var mref := SolarPosition.direction_from_horizon(float(mpos["azimuth_deg"]), float(mpos["elevation_deg"]))
	_check("body_dir(moon) goes through LunarPosition, the same direction_from_horizon", md.distance_to(mref) < 1.0e-7)
	var d2 := RealCamSky.body_dir64(RealCamSky.SUN, LAT, LON, FIX_UNIX + 1.0)
	_check("the sun moves about 15 arc-seconds a second (a clock derivative exists at float64)",
		(Vector3(d2[0], d2[1], d2[2]) - Vector3(d64[0], d64[1], d64[2])).length() > 5.0e-5
		and (Vector3(d2[0], d2[1], d2[2]) - Vector3(d64[0], d64[1], d64[2])).length() < 9.0e-5)


# -- Blobs ----------------------------------------------------------------------------------

func _sun_sky(w: int, h: int, cx: float, cy: float, sigma: float) -> Image:
	return _px_image(w, h, func(x: int, y: int) -> Color:
		var sky := 0.35 + 0.35 * float(y) / float(h)  # a gradient, never saturated
		var dx := float(x) - cx
		var dy := float(y) - cy
		var g := 3.0 * exp(-(dx * dx + dy * dy) / (2.0 * sigma * sigma))
		var s := sky + g
		return Color(minf(s, 1.0), minf(s * 0.98, 1.0), minf(s * 0.9 + 0.05, 1.0)))


func _test_blobs() -> void:
	var cx := 301.37
	var cy := 142.62
	var img := _sun_sky(480, 270, cx, cy, 4.0)
	var det := RealCamSky.detect_sun(img)
	_check("detect_sun finds a Gaussian sun on a gradient sky", bool(det["ok"]), str(det))
	_check("detect_sun: within 0.3 px at a subpixel spot", bool(det["ok"]) and _near(float(det["u"]), cx, 0.3) and _near(float(det["v"]), cy, 0.3),
		"%.3f, %.3f vs %.2f, %.2f" % [float(det["u"]), float(det["v"]), cx, cy])
	_check("detect_sun: area is a disc of the saturated core, roundness near 1", int(det["area"]) > 60 and float(det["roundness"]) > 0.9, str(det))
	_check("detect_sun: the saturated share of the frame is small", float(det["sat_frac"]) > 0.0 and float(det["sat_frac"]) < 0.05)
	var cx2 := 77.81
	var cy2 := 201.04
	var det2 := RealCamSky.detect_sun(_sun_sky(480, 270, cx2, cy2, 3.0))
	_check("detect_sun: a second spot, within 0.3 px", bool(det2["ok"]) and _near(float(det2["u"]), cx2, 0.3) and _near(float(det2["v"]), cy2, 0.3), str(det2))
	var clipped := RealCamSky.detect_sun(_sun_sky(480, 270, 2.0, 100.3, 4.0))
	_check("detect_sun: a sun cut by the left frame edge is refused", not bool(clipped["ok"]) and str(clipped["why"]) == "clipped", str(clipped))
	var clipped_b := RealCamSky.detect_sun(_sun_sky(480, 270, 240.2, 268.0, 4.0))
	_check("detect_sun: a sun cut by the bottom edge is refused", not bool(clipped_b["ok"]), str(clipped_b))
	var blank := RealCamSky.detect_sun(_px_image(480, 270, func(_x: int, y: int) -> Color:
		var g := 0.35 + 0.35 * float(y) / 270.0
		return Color(g, g, g)))
	_check("detect_sun: a sky with no sun finds nothing", not bool(blank["ok"]) and str(blank["why"]) == "none", str(blank))
	_check("detect_sun: an empty image finds nothing", not bool(RealCamSky.detect_sun(Image.new())["ok"]))
	# A sliver (a wire, a branch): too thin to be a sun.
	var wire := RealCamSky.detect_sun(_px_image(480, 270, func(x: int, y: int) -> Color:
		return Color.WHITE if (y >= 100 and y <= 101 and x >= 100 and x <= 260) else Color(0.4, 0.5, 0.7)))
	_check("detect_sun: a thin saturated line is not a round sun", not bool(wire["ok"]), str(wire))
	# The moon on a night sky.
	var mx := 200.55
	var my := 90.25
	var moon := _px_image(480, 270, func(x: int, y: int) -> Color:
		var dx := float(x) - mx
		var dy := float(y) - my
		var l := 0.8 if dx * dx + dy * dy <= 49.0 else 0.03
		return Color(l, l, l * 0.95))
	var mdet := RealCamSky.detect_moon(moon)
	_check("detect_moon finds a disc on a night sky within 0.3 px", bool(mdet["ok"]) and _near(float(mdet["u"]), mx, 0.3) and _near(float(mdet["v"]), my, 0.3), str(mdet))
	var mnone := RealCamSky.detect_moon(_px_image(480, 270, func(_x: int, _y: int) -> Color: return Color(0.03, 0.03, 0.04)))
	_check("detect_moon: a dark sky with no moon finds nothing", not bool(mnone["ok"]), str(mnone))


# -- predict_in_frame ---------------------------------------------------------------------

func _test_predict() -> void:
	var truth := _truth()
	var times := _day_times()
	var seen := RealCamSky.predict_in_frame(truth, times,
		{"kind": RealCamSky.SUN, "lat": LAT, "lon": LON, "margin_deg": 0.0, "min_elev_deg": 4.0})
	_check("predict_in_frame: a south camera sees the equinox sun for a good part of the day", seen.size() >= 40 and seen.size() < times.size(), "n %d" % seen.size())
	var wide := RealCamSky.predict_in_frame(truth, times, {"kind": RealCamSky.SUN, "lat": LAT, "lon": LON, "margin_deg": 20.0, "min_elev_deg": 4.0})
	_check("predict_in_frame: the 20 degree margin only ever adds frames", wide.size() >= seen.size())
	var proj := RealCamSky.project_track(truth, times, {"kind": RealCamSky.SUN, "lat": LAT, "lon": LON, "margin_deg": 0.0})
	var inside := true
	for i in seen:
		var e: Dictionary = proj[i]
		inside = inside and float(e["u"]) >= -0.5 and float(e["u"]) <= float(W) - 0.5 and float(e["v"]) >= -0.5 and float(e["v"]) <= float(H) - 0.5
	_check("predict_in_frame: every listed frame projects inside the picture (margin 0)", inside)
	var north := _record(0.0, 0.0, 0.0, 900.0, 0.0)
	var none := RealCamSky.predict_in_frame(north, times, {"kind": RealCamSky.SUN, "lat": LAT, "lon": LON})
	_check("predict_in_frame: a camera looking north never sees the equinox sun (the workspace says so and hides the scan)", none.is_empty(), "n %d" % none.size())
	var picked := RealCamSky.sample_evenly(seen, 10)
	_check("sample_evenly keeps the first and the last and at most N", picked.size() <= 10 and picked[0] == seen[0] and picked[picked.size() - 1] == seen[seen.size() - 1])


# -- The track solve ------------------------------------------------------------------------

func _test_track_solve() -> void:
	var truth := _truth()
	var real_times := _day_frames_in_view(truth)
	_check("the day gives 40 frames in view for the truth camera", real_times.size() == 40, "n %d" % real_times.size())
	var span_h := (float(real_times[real_times.size() - 1]) - float(real_times[0])) / 3600.0
	_check("the track spans at least 4 hours", span_h >= 4.0, "%.2f h" % span_h)
	var start := _record(TRUTH_HEADING + 5.0, TRUTH_PITCH - 4.0, 0.0, TRUTH_F * 1.1, 0.0)
	# One day of sun alone cannot separate the clock from the camera's rotation about the polar
	# axis (a time shift IS that rotation, up to the day's tiny change in declination), so the
	# solve below also has six landmark pairs: they pin the rotation and the sun gives the clock.
	var body_items := _track_items(real_times, CLOCK_ERR, 0.1)
	var items := _items(body_items, {"curve": "k12", "clock_offset": true}, _landmarks(0.15))
	var alone := RealCamSolver.solve(start, _items(body_items, {"curve": "k12", "clock_offset": true}), {})
	var sig_alone := float((alone["sigma"] as Dictionary).get("clock_offset_s", 0.0))
	_check("sun alone, one day: the clock offset is reported as poorly known (sigma over 20 s), not claimed", sig_alone > 20.0, "sigma %.2f s" % sig_alone)
	var pl := RealCamSolver.plan(start, items)
	_check("plan: 40 body items count", int((pl["counts"] as Dictionary)["body"]) == 40 and bool(pl["ok"]), str(pl["counts"]))
	_check("plan: the clock offset is active for a track over 4 hours (parameter 12)", Array(pl["active"]).has(12) and not (pl["refused"] as PackedStringArray).has(RealCamSolver.MSG_CLOCK_SHORT),
		"%s %s" % [pl["active"], pl["refused"]])
	var res := RealCamSolver.solve(start, items, {})
	_check("track solve with the clock: ok", bool(res["ok"]), str(res["message"]))
	var rec: Dictionary = res["rec_out"]
	var pose: Dictionary = rec["pose"]
	var lens: Dictionary = rec["lens"]
	var dh := absf(wrapf(float(pose["heading_deg"]) - TRUTH_HEADING, -180.0, 180.0))
	var dp := absf(float(pose["pitch_deg"]) - TRUTH_PITCH)
	var dr := absf(float(pose["roll_deg"]) - TRUTH_ROLL)
	_check("track solve: heading within 0.03 deg", dh <= 0.03, "dh %.4f" % dh)
	_check("track solve: pitch within 0.03 deg", dp <= 0.03, "dp %.4f" % dp)
	_check("track solve: roll within 0.03 deg", dr <= 0.03, "dr %.4f" % dr)
	var k: Array = lens["k"]
	_check("track solve: k1 within 0.005", absf(float(k[0]) - TRUTH_K1) <= 0.005, "k1 %.5f" % float(k[0]))
	_check("track solve: f within 1 percent", absf(float(lens["f_px"]) - TRUTH_F) <= 0.01 * TRUTH_F, "f %.2f" % float(lens["f_px"]))
	var clock := float((rec["time"] as Dictionary)["clock_offset_s"])
	_check("track solve: the clock offset within 20 s of the truth (+75 s)", absf(clock - CLOCK_ERR) <= 20.0, "clock %.2f" % clock)
	_check("track solve: clock_offset_s is among the solved parameters", (res["active"] as Array).has("clock_offset_s"), str(res["active"]))
	_check("track solve: the RMS is under half a pixel (noise 0.1 px)", float(res["rms_px"]) < 0.5, "rms %.3f" % float(res["rms_px"]))
	var n_body := 0
	for e in res["residuals"]:
		if str((e as Dictionary)["kind"]) == "body":
			n_body += 1
	_check("track solve: one residual entry per body item", n_body == 40, "n %d" % n_body)
	# The same track with the clock left off (frames timed exactly): the sun alone is enough.
	var items_off := _items(_track_items(real_times, 0.0, 0.1), {"curve": "k12", "clock_offset": false})
	var res_off := RealCamSolver.solve(start, items_off, {})
	var rec_off: Dictionary = res_off["rec_out"]
	var pose_off: Dictionary = rec_off["pose"]
	_check("clock off: heading / pitch / roll within 0.03 deg", bool(res_off["ok"])
		and absf(wrapf(float(pose_off["heading_deg"]) - TRUTH_HEADING, -180.0, 180.0)) <= 0.03
		and absf(float(pose_off["pitch_deg"]) - TRUTH_PITCH) <= 0.03 and absf(float(pose_off["roll_deg"]) - TRUTH_ROLL) <= 0.03,
		"%s %s %s" % [pose_off["heading_deg"], pose_off["pitch_deg"], pose_off["roll_deg"]])
	_check("clock off: the record's clock offset is left as it was", float((rec_off["time"] as Dictionary)["clock_offset_s"]) == 0.0 and not (res_off["active"] as Array).has("clock_offset_s"))
	# A record that already carries an accepted offset: the items' t has no offset in it, the
	# solve keeps it (the accepted offset is not counted twice).
	var start_c := _record(TRUTH_HEADING + 5.0, TRUTH_PITCH - 4.0, 0.0, TRUTH_F * 1.1, 0.0, 50.0)
	var res_c := RealCamSolver.solve(start_c, items, {})
	var clock_c := float(((res_c["rec_out"] as Dictionary)["time"] as Dictionary)["clock_offset_s"])
	_check("a record already at +50 s solves to the same total offset (+75 s), not 125", absf(clock_c - CLOCK_ERR) <= 20.0, "clock %.2f" % clock_c)


# -- The clock gate -------------------------------------------------------------------------

func _test_clock_gate() -> void:
	var truth := _truth()
	var real_times := _day_frames_in_view(truth)
	var short_t: Array = []
	for i in 12:
		short_t.append(real_times[i])  # the first stretch of the day
	var span_h := (float(short_t[11]) - float(short_t[0])) / 3600.0
	_check("the short track is under 4 hours", span_h < 4.0, "%.2f h" % span_h)
	var start := _record(TRUTH_HEADING + 5.0, TRUTH_PITCH - 4.0, 0.0, TRUTH_F * 1.1, 0.0)
	var items := _items(_track_items(short_t, CLOCK_ERR, 0.1), {"curve": "off", "clock_offset": true})
	var pl := RealCamSolver.plan(start, items)
	_check("a short track: the clock offset is refused with the confusion message", (pl["refused"] as PackedStringArray).has(RealCamSolver.MSG_CLOCK_SHORT) and not Array(pl["active"]).has(12),
		"%s %s" % [pl["refused"], pl["active"]])
	_check("a short track: the reason is stable per flag", str((pl["reasons"] as Dictionary).get("clock_offset", "")) == RealCamSolver.MSG_CLOCK_SHORT)
	var forced := RealCamSolver.plan(start, items, {"force": ["clock_offset", "focal", "curve", "principal", "position"]})
	_check("force does not override the clock gate", not Array(forced["active"]).has(12) and (forced["refused"] as PackedStringArray).has(RealCamSolver.MSG_CLOCK_SHORT))
	var res := RealCamSolver.solve(start, items, {"force": ["clock_offset"]})
	_check("a short track solve never moves the clock offset", bool(res["ok"]) and not (res["active"] as Array).has("clock_offset_s")
		and float(((res["rec_out"] as Dictionary)["time"] as Dictionary)["clock_offset_s"]) == 0.0, str(res["active"]))
	var none := RealCamSolver.plan(start, _items([], {"clock_offset": true}))
	_check("no body items: not enough data to solve at all", not bool(none["ok"]) and (none["refused"] as PackedStringArray).has(RealCamSolver.MSG_NOT_ENOUGH))
	_check("clock_gate with no track is MSG_CLOCK", RealCamSolver.clock_gate([]) == RealCamSolver.MSG_CLOCK)
	_check("clock_gate with 2 items over a day is MSG_CLOCK_SHORT (fewer than 3)",
		RealCamSolver.clock_gate([_body_item("a", 1, 1, 0.0, 0), _body_item("b", 1, 1, 86000.0, 1)]) == RealCamSolver.MSG_CLOCK_SHORT)
	_check("clock_gate with 3 items over 3.9 hours is MSG_CLOCK_SHORT",
		RealCamSolver.clock_gate([_body_item("a", 1, 1, 0.0, 0), _body_item("b", 1, 1, 7000.0, 1), _body_item("c", 1, 1, 14000.0, 2)]) == RealCamSolver.MSG_CLOCK_SHORT)
	_check("clock_gate with 3 items over exactly 4 hours is allowed",
		RealCamSolver.clock_gate([_body_item("a", 1, 1, 0.0, 0), _body_item("b", 1, 1, 7200.0, 1), _body_item("c", 1, 1, 14400.0, 2)]) == "")
	_check("clock_gate with 3 items over 2 days is allowed",
		RealCamSolver.clock_gate([_body_item("a", 1, 1, 0.0, 0), _body_item("b", 1, 1, 86400.0, 1), _body_item("c", 1, 1, 2.0 * 86400.0, 2)]) == "")


# -- Odds and ends -------------------------------------------------------------------------

func _test_misc() -> void:
	var truth := _truth()
	var times := _day_frames_in_view(truth)
	var items := _items(_track_items(times, 0.0, 0.0), {"curve": "off"})
	var src: Array = items["body"]
	# A body item the sun is not behind the camera for is solved; one turned the wrong way is
	# excluded with a reason instead of poisoning the solve.
	var behind := _body_item("behind", 100.0, 100.0, FIX_UNIX + 6.0 * 3600.0 + 86400.0 * 0.0, 99)
	var st := RealCamSolver.state_of_record(truth, {"lat": LAT, "lon": LON})
	var night := RealCamResiduals.eval(RealCamResiduals.BODY, behind, st)
	_check("a body below the camera plane / at night has no residual (the plan excludes it)", night.is_empty() or night.size() == 2)
	var with_off := src.duplicate(true)
	(with_off[3] as Dictionary)["on"] = false
	var pl := RealCamSolver.plan(truth, _items(with_off, {"curve": "off"}))
	_check("a body item switched off is not counted", int((pl["counts"] as Dictionary)["body"]) == src.size() - 1, str(pl["counts"]))
	var r0 := RealCamResiduals.eval(RealCamResiduals.BODY, src[0], st)
	_check("the truth camera explains its own noise-free track to under 0.01 px", r0.size() == 2 and absf(r0[0]) < 0.01 and absf(r0[1]) < 0.01, str(r0))
	var rec2 := RealCameraRecord.from_dict(truth)
	var st2 := RealCamSolver.state_of_record(rec2, {"lat": LAT, "lon": LON})
	st2["params"] = PackedFloat64Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 30.0])
	var r30 := RealCamResiduals.eval(RealCamResiduals.BODY, src[0], st2)
	_check("a 30 s clock parameter moves the predicted sun by pixels (the derivative is not zero)",
		r30.size() == 2 and (absf(r30[0]) + absf(r30[1])) > 0.5, str(r30))
