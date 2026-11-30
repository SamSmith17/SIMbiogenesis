extends SceneTree

## F-032 Display Lab Phase 0 (offline): the display_spec record, the catalog,
## the flat-wall throw maths, the rig poses and the pure coverage solver, pinned
## by the nine hand cases of plans/DISPLAY_LAB_PLAN.md (numbered below).
##
## Carries EXPECTED_CHECKS because a Godot runtime error aborts the enclosing
## test function while the suite still prints PASS.
##   Godot.exe.exe --headless --path . --import   (once, new class_names)
##   Godot.exe.exe --headless --path . --script core/displaylab/displaylab_selftest.gd

const EXPECTED_CHECKS := 83
const N := 20000       # 3-decimal pins at +-0.002

var _checks := 0
var _fails := 0


func _initialize() -> void:
	_test_case1_flat_wall()
	_test_case2_panel()
	_test_case3_watts()
	_test_case4_one_projector()
	_test_case5_three_touching()
	_test_case6_three_overlapping()
	_test_case7_tetrahedron()
	_test_case8_three_never_cover()
	_test_case9_frustum()
	_test_poses()
	_test_spec()
	_test_catalog()
	_test_coverage_misc()
	_timings()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [_checks, EXPECTED_CHECKS])
	print("DISPLAYLAB SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("  FAIL " + what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.5f vs %.5f)" % [what, a, b])


func _ref_spec() -> Dictionary:
	return DisplayCatalog.spec_of("proj_ref_030")


func _one_cap_rig(distance_m: float) -> Dictionary:
	return DisplayRig.ring("one", 1.0, _ref_spec(), 1, 0.0, distance_m)


# ------------------------------------------------------------------ cases

## 1. Flat wall, UST.
func _test_case1_flat_wall() -> void:
	var spec := DisplaySpec.resolve({"kind": "projector", "res": [1920, 1080],
			"projector": {"throw_ratio": 0.25, "offset_v": 2.0, "lumens": 2500.0}})
	var im := DisplayThrow.image_on_wall(spec, 0.40)
	_near(im["w_m"], 1.600, 1e-4, "case 1 width")
	_near(im["h_m"], 0.900, 1e-4, "case 1 height")
	_near(im["centre_up_m"], 0.900, 1e-4, "case 1 centre above the lens")
	_near(im["bottom_m"], 0.450, 1e-4, "case 1 bottom")
	_near(im["top_m"], 1.350, 1e-4, "case 1 top")
	_near(im["diag_in"], 72.3, 0.05, "case 1 diagonal in inches")
	_near(im["area_m2"], 1.44, 1e-4, "case 1 area")
	_near(im["lux"], 1736.1, 0.05, "case 1 lux")
	_near(im["nits"], 552.6, 0.05, "case 1 nits")
	_near(DisplayThrow.distance_for_width(spec, 1.6), 0.40, 1e-9, "distance_for_width inverts the throw")


## 2. Panel size and luminous flux.
func _test_case2_panel() -> void:
	var spec := DisplaySpec.resolve({"kind": "panel", "panel": {"diag_in": 55.0, "nits": 350.0}})
	var s := DisplaySpec.panel_size_m(spec)
	_near(s.x, 1.2176, 5e-4, "case 2 55in width")
	_near(s.y, 0.6849, 5e-4, "case 2 55in height")
	_near(s.x * s.y, 0.834, 1e-3, "case 2 area")
	_near(DisplaySpec.panel_lumens(spec, 1.0), 917.0, 1.0, "case 2 pi L A at 350 nits")


## 3. Watts.
func _test_case3_watts() -> void:
	var spec := DisplaySpec.resolve({"kind": "panel", "sheet_w": 80.0})
	_near(DisplaySpec.watts_at(spec, 1.0), 80.0, 1e-9, "case 3 80 W at b = 1")
	_near(DisplaySpec.watts_at(spec, 0.5), 56.0, 1e-9, "case 3 56 W at b = 0.5")
	_near(DisplaySpec.watts_at(spec, 1.0, false), 0.5, 1e-9, "switched off = standby")


## 4. One projector, R = 0.5 m, L = 2R, aimed at the centre.
func _test_case4_one_projector() -> void:
	var rig := _one_cap_rig(1.0)
	var r := DisplayCoverage.solve(rig, N)
	var cap: Dictionary = r["caps"][0]
	_near(cap["fraction"], 0.2500, 0.002, "case 4 cap fraction")
	_near(cap["lux_max"], 1600.0, 16.0, "case 4 nearest-point lux (sampled max)")
	# The exact nearest point: the sphere's pole facing the lens, 0.5 m away.
	var rr := DisplayRig.resolve(rig)
	var xf := DisplayRig.projector_xform(rr, 0)
	var c := DisplayRig.sphere_centre(rr)
	var near_pt := c + Vector3(0, 0, 0.5)
	_near(DisplayCoverage.sees(xf, (rr["projectors"][0] as Dictionary)["spec"], c, 0.5, near_pt), 1600.0, 0.5, "case 4 nearest-point lux, exact = phi / (A1 R^2)")
	var px := DisplayCoverage.pixel_hits(rig, 0)
	_near(px["hit_frac"], 0.16755, 0.004, "case 4 pixels on the sphere")
	_near(px["spill_frac"], 0.83245, 0.004, "case 4 spill")
	_near(cap["px_on_sphere_frac"], 0.16755, 0.006, "case 4 pixels on the sphere (solve's coarser grid)")
	_ok(float(cap["mm_per_px_edge"]) > float(cap["mm_per_px_centre"]) and float(cap["mm_per_px_centre"]) > 0.0, "case 4 pixels are largest at the grazing edge")


## 5. Three on the equator, 120 deg apart, L = 2R: caps just touch.
func _test_case5_three_touching() -> void:
	var rig := DisplayRig.ring("c5", 1.0, _ref_spec(), 3, 0.0, 1.0)
	var r := DisplayCoverage.solve(rig, N)
	for i in 3:
		_near((r["caps"][i] as Dictionary)["fraction"], 0.2500, 0.002, "case 5 cap %d" % i)
	_near(r["overlap_frac"], 0.0, 0.002, "case 5 overlap")
	_near(r["uncovered_frac"], 0.2500, 0.002, "case 5 uncovered")


## 6. The same ring at L = 4R.
func _test_case6_three_overlapping() -> void:
	var rig := DisplayRig.ring("c6", 1.0, _ref_spec(), 3, 0.0, 2.0)
	var r := DisplayCoverage.solve(rig, N)
	for i in 3:
		_near((r["caps"][i] as Dictionary)["fraction"], 0.3750, 0.002, "case 6 cap %d" % i)
	_near(r["uncovered_frac"], 0.05344, 0.002, "case 6 uncovered")
	# The analytic value: (3/pi) int_0^{pi/3} (1 - sqrt(1 - (R / (L cos x))^2)) dx, R / L = 1/4.
	var m := 2000
	var h := (PI / 3.0) / float(m)
	var sum := 0.0
	for k in m + 1:
		var x := h * float(k)
		var f := 1.0 - sqrt(maxf(1.0 - pow(0.25 / cos(x), 2.0), 0.0))
		sum += f * (1.0 if k == 0 or k == m else (4.0 if k % 2 == 1 else 2.0))
	var analytic := 3.0 / PI * sum * h / 3.0
	_near(analytic, 0.05344, 1e-4, "case 6 analytic integral")
	_near(r["overlap_frac"], 0.17844, 0.002, "case 6 overlap (2 or more)")
	_near(r["triple_frac"], 0.0, 0.002, "case 6 triple")


## 7. Four in a tetrahedron at L = 4R.
func _test_case7_tetrahedron() -> void:
	var rig := DisplayRig.tetrahedron("c7", 1.0, _ref_spec(), 2.0)
	var r := DisplayCoverage.solve(rig, N)
	_near(r["uncovered_frac"], 0.0, 1e-9, "case 7 uncovered is exactly 0")
	_ok(not bool(r["has_dark"]) and r["dark_poles"]["north"] == false, "case 7 no dark spot")


## 8. Property: three projectors never cover the sphere.
func _test_case8_three_never_cover() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261130
	var all_dark := true
	var all_sep := true
	var all_solved := true
	for t in 50:
		var rig := DisplayRig.ring("rand", 1.0, _ref_spec(), 3, 0.0, 1.0)
		var dirs: Array = []
		for i in 3:
			var pose: Dictionary = rig["projectors"][i]["pose"]
			pose["azimuth_deg"] = rng.randf_range(0.0, 360.0)
			pose["elevation_deg"] = rng.randf_range(-80.0, 80.0)
			pose["distance_m"] = rng.randf_range(0.75, 3.0)
			dirs.append(GlobeMath.to_unit(float(pose["elevation_deg"]), float(pose["azimuth_deg"])))
		var rr := DisplayRig.resolve(rig)
		var u := DisplayCoverage.separating_dir(dirs)
		var c := DisplayRig.sphere_centre(rr)
		for i in 3:
			if (dirs[i] as Vector3).dot(u) > 1e-6:
				all_sep = false
			var lux := DisplayCoverage.sees(DisplayRig.projector_xform(rr, i), (rr["projectors"][i] as Dictionary)["spec"], c, 0.5, c + u * 0.5)
			if lux >= 0.0:
				all_dark = false
		if float(DisplayCoverage.solve(rr, 4000)["uncovered_frac"]) <= 0.0:
			all_solved = false
	_ok(all_sep, "case 8 separating direction has u . p <= 0 for all three (50 rigs)")
	_ok(all_dark, "case 8 the point R u is dark (50 rigs)")
	_ok(all_solved, "case 8 every random 3-projector rig leaves uncovered > 0 (50 rigs)")


## 9. The frustum contract with Camera3D's own projection.
func _test_case9_frustum() -> void:
	for pair in [[0.3, 0.0, 0.0], [0.25, 1.5, 0.2], [1.5, 1.0, -0.4]]:
		var spec := DisplaySpec.resolve({"kind": "projector", "res": [1920, 1080],
				"projector": {"throw_ratio": pair[0], "offset_v": pair[1], "offset_h": pair[2], "lumens": 1000.0}})
		var f := DisplayThrow.frustum(spec, 0.05)
		var a := DisplaySpec.aspect(spec)
		var proj := Projection.create_frustum_aspect(float(f["size"]), a, f["offset"], 0.05, 4000.0, true)
		var inv := proj.inverse()
		var good := true
		for uv in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			var v: Vector4 = inv * Vector4(uv.x, uv.y, -1.0, 1.0)
			var p := Vector3(v.x, v.y, v.z) / v.w
			var got := p / -p.z
			if (got - DisplayThrow.ray_dir(spec, uv)).length() > 1e-5:
				good = false
		_ok(good, "case 9 frustum corners == ray_dir (TR %.2f, offset_v %.1f, offset_h %.1f)" % [pair[0], pair[1], pair[2]])
		_ok(f["keep"] == Camera3D.KEEP_WIDTH, "case 9 keep_aspect is KEEP_WIDTH")
		if pair[2] != 0.0:
			var wrong := Projection.create_frustum_aspect(float(f["size"]), a, f["offset"], 0.05, 4000.0, false)
			var w4: Vector4 = wrong.inverse() * Vector4(1.0, 1.0, -1.0, 1.0)
			var wp := Vector3(w4.x, w4.y, w4.z) / w4.w
			_ok((wp / -wp.z - DisplayThrow.ray_dir(spec, Vector2(1, 1))).length() > 1e-3, "case 9 negative pin: flip_fov = false fails")
		var uv0 := Vector2(0.37, -0.52)
		var back := DisplayThrow.project(spec, DisplayThrow.ray_dir(spec, uv0) * 2.7)
		_ok((back - uv0).length() < 1e-6, "project inverts ray_dir")


# ------------------------------------------------------------------ the rest

func _test_poses() -> void:
	# Auto aim: the image-centre ray passes through the sphere centre.
	var spec_off := DisplaySpec.resolve({"kind": "projector", "projector": {"throw_ratio": 0.4, "offset_v": 0.7, "offset_h": 0.3, "lumens": 1000.0}})
	var rig := DisplayRig.resolve({"projectors": [
			DisplayRig.projector(DisplaySpec.default_projector(), {"azimuth_deg": 40.0, "elevation_deg": 25.0, "distance_m": 1.2}),
			DisplayRig.projector(spec_off, {"azimuth_deg": 200.0, "elevation_deg": -10.0, "distance_m": 2.0}),
			DisplayRig.projector(spec_off, {"azimuth_deg": 90.0, "elevation_deg": 90.0, "distance_m": 2.0})]})
	var good := true
	var c := DisplayRig.sphere_centre(rig)
	for i in 3:
		var xf := DisplayRig.projector_xform(rig, i)
		var l := DisplayThrow.lens_of((rig["projectors"][i] as Dictionary)["spec"])
		var dw := xf.basis * Vector3(float(l["sx"]) * float(l["oh"]), float(l["sy"]) * float(l["ov"]), -1.0)
		var to_c := c - xf.origin
		if dw.normalized().dot(to_c.normalized()) < 0.999999 or not xf.basis.is_conformal():
			good = false
	_ok(good, "auto aim: the image-centre ray points at the sphere centre (incl. straight above)")
	# Level aim: forward horizontal, height from level_mount_height.
	var spec := DisplaySpec.resolve({"kind": "projector", "projector": {"throw_ratio": 0.5, "offset_v": 1.0, "lumens": 3000.0}})
	var sy := float(DisplayThrow.lens_of(spec)["sy"])
	var d_h := 2.0
	var drop := sy * 1.0 * d_h
	var radial := sqrt(d_h * d_h + drop * drop)
	var el := rad_to_deg(asin(-drop / radial))
	var lrig := DisplayRig.resolve({"projectors": [DisplayRig.projector(spec, {"azimuth_deg": 30.0, "elevation_deg": el, "distance_m": radial, "aim": "level"})]})
	var lxf := DisplayRig.projector_xform(lrig, 0)
	var lc := DisplayRig.sphere_centre(lrig)
	_near(lxf.origin.y, DisplayRig.level_mount_height(spec, d_h, lc.y), 1e-4, "level mount height = c_y - sy offset_v d")
	_near((-lxf.basis.z).y, 0.0, 1e-6, "level aim: the body forward is horizontal")
	var hit := lxf.origin + (lxf.basis * Vector3(0.0, sy * 1.0, -1.0)) * d_h
	_ok((hit - lc).length() < 1e-4, "level aim: the image-centre ray reaches the sphere centre")
	# Trims are applied after the aim.
	var trim := DisplayRig.resolve({"projectors": [DisplayRig.projector(spec, {"distance_m": 2.0, "yaw_deg": 10.0})]})
	var t0 := DisplayRig.projector_xform(DisplayRig.resolve({"projectors": [DisplayRig.projector(spec, {"distance_m": 2.0})]}), 0)
	var t1 := DisplayRig.projector_xform(trim, 0)
	_ok(not t0.basis.is_equal_approx(t1.basis) and t0.origin.is_equal_approx(t1.origin), "yaw trim turns the body, not the lens position")


func _test_spec() -> void:
	var p := DisplaySpec.resolve({"kind": "projector", "projector": {"throw_ratio": 0.001}, "brightness": 7.0})
	_near(p["projector"]["throw_ratio"], DisplaySpec.MIN_TR, 1e-12, "throw ratio floors at 0.05")
	_near(p["brightness"], 1.0, 1e-12, "brightness clamps to 0..1")
	_ok(DisplaySpec.resolve(p) == p, "resolve is idempotent")
	var a := DisplaySpec.default_projector()
	var b := a.duplicate(true)
	(b["projector"] as Dictionary)["lumens"] = 2500
	_ok(DisplaySpec.key_of(a) == DisplaySpec.key_of(b), "key_of ignores 2500 vs 2500.0")
	(b["projector"] as Dictionary)["lumens"] = 2600.0
	_ok(DisplaySpec.key_of(a) != DisplaySpec.key_of(b), "key_of moves with a number")
	var j := JSON.stringify(DisplaySpec.to_json_safe({"x": INF, "n": NAN, "v": Vector3(1, 2, 3), "ll": PackedFloat64Array([1.5, 2.5])}))
	_ok(JSON.parse_string(j) is Dictionary and (JSON.parse_string(j) as Dictionary)["x"] == null, "to_json_safe writes plain JSON")
	var rig := DisplayRig.default_rig()
	_ok(DisplayRig.key_of(rig) == DisplayRig.key_of(DisplayRig.resolve(rig)), "rig key_of is stable under resolve")
	var l := DisplaySpec.slopes(DisplaySpec.default_projector())
	_near(l.x, 2.0, 1e-9, "UST sx = 1 / (2 TR)")
	_near(l.y, 2.0 * 9.0 / 16.0, 1e-9, "UST sy = sx / a")


func _test_catalog() -> void:
	var rows := DisplayCatalog.all()
	var ids := {}
	var bad := []
	var panels := 0
	var projs := 0
	for r in rows:
		var d := r as Dictionary
		var id := str(d["id"])
		var s := DisplayCatalog.spec_of(id)
		var ok := id != "" and not ids.has(id) and not s.is_empty()
		ids[id] = true
		ok = ok and str(d.get("source", "")) == "estimate" and bool(d.get("verify", false)) == true
		ok = ok and float(s.get("sheet_w", 0.0)) > 0.0 and DisplaySpec.watts_at(s, 1.0) > 0.0
		if str(d["kind"]) == "panel":
			panels += 1
			ok = ok and float(s["panel"]["nits"]) > 0.0 and DisplaySpec.panel_size_m(s).x > 0.0
		else:
			projs += 1
			ok = ok and float(s["projector"]["lumens"]) > 0.0 and float(s["projector"]["throw_ratio"]) >= DisplaySpec.MIN_TR
		if not ok:
			bad.append(id)
	_ok(bad.is_empty(), "every catalog row resolves with source + verify + watts > 0: %s" % str(bad))
	_ok(panels == 7 and projs >= 4, "catalog has 7 panels and the projectors (%d / %d)" % [panels, projs])
	_ok(DisplayCatalog.row("TV (LED 55\")")["id"] == "panel_55_4k", "the 55in row answers to the old TV alias")
	_near(DisplaySpec.watts_at(DisplayCatalog.spec_of("panel_55_4k"), 1.0), 80.0, 1e-9, "55in TV is 80 W")
	_ok(DisplayCatalog.row("nope").is_empty() and DisplayCatalog.spec_of("nope").is_empty(), "unknown id -> empty")
	var rigs := DisplayCatalog.rigs()
	var rigs_ok := rigs.size() >= 4
	for e in rigs:
		var rr := (e as Dictionary)["rig"] as Dictionary
		var sv := DisplayCoverage.solve(rr, 2000)
		rigs_ok = rigs_ok and bool((e as Dictionary).get("verify", false)) and str((e as Dictionary).get("source", "")) == "estimate" \
				and (rr["projectors"] as Array).size() >= 3 and float(sv["uncovered_frac"]) >= 0.0 and float(sv["uncovered_frac"]) <= 1.0
	_ok(rigs_ok, "every built-in rig resolves and solves")
	_ok(float(DisplayCoverage.solve(rigs[1]["rig"], 4000)["uncovered_frac"]) == 0.0, "the tetrahedral rig covers the whole sphere")


func _test_coverage_misc() -> void:
	# solve's caps agree with `sees` sample by sample.
	var rig := DisplayRig.resolve(DisplayRig.ring("x", 1.0, _ref_spec(), 3, 20.0, 2.0))
	var n := 3000
	var s := DisplayCoverage.solve(rig, n)
	var pts := DisplayCoverage.fibonacci_points(n)
	var c := DisplayRig.sphere_centre(rig)
	var seen0 := 0
	var xf0 := DisplayRig.projector_xform(rig, 0)
	for p in pts:
		if DisplayCoverage.sees(xf0, (rig["projectors"][0] as Dictionary)["spec"], c, 0.5, c + p * 0.5) >= 0.0:
			seen0 += 1
	_near((s["caps"][0] as Dictionary)["fraction"], float(seen0) / float(n), 1e-9, "solve's cap 0 == a sees() count")
	_ok(is_same(s, DisplayCoverage.solve(rig, n)), "solve is cached on key_of(rig) + n")
	_ok(is_same(DisplayCoverage.fibonacci_points(n), pts), "fibonacci points are cached by n")
	# Fibonacci points: unit length, equal-area (mean of y ~ 0, n of them).
	var mean := Vector3.ZERO
	var unit := true
	for p in pts:
		mean += p
		if absf(p.length() - 1.0) > 1e-5:
			unit = false
	_ok(unit and (mean / float(n)).length() < 1e-3, "fibonacci points are unit and balanced")
	# Three on one ring leave both poles dark; the dark direction is one of them.
	var ring := DisplayCoverage.solve(DisplayRig.ring("r", 1.0, _ref_spec(), 3, 0.0, 2.0), 8000)
	_ok(ring["dark_poles"]["north"] == true and ring["dark_poles"]["south"] == true, "a ring of three leaves both poles dark")
	_ok(absf((ring["dark_dir"] as Vector3).y) > 0.97 and ring["dark_latlon"].size() == 2, "dark_dir sits on a pole")
	# The coverage image: equirect, red where nothing lights, white / amber elsewhere.
	var img := DisplayCoverage.coverage_image(DisplayRig.ring("r", 1.0, _ref_spec(), 3, 0.0, 2.0), 64, 32)
	_ok(img.get_width() == 64 and img.get_height() == 32, "coverage image has the asked size")
	var top := img.get_pixel(32, 0)
	var mid := img.get_pixel(0, 16)
	_ok(top.r > 0.8 and top.g < 0.3 and mid.g > 0.6, "coverage image: red at the pole, lit on the equator")
	# separating_dir on a coplanar triple and on a pair.
	var u := DisplayCoverage.separating_dir([Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(-1, -1, 0)])
	_ok(absf(u.dot(Vector3(1, 0, 0))) < 1e-6 and absf(u.dot(Vector3(0, 1, 0))) < 1e-6, "separating_dir of a coplanar triple is the plane normal")
	var u4 := DisplayCoverage.separating_dir([Vector3(1, 1, 1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(-1, -1, 1)])
	_ok(u4 == Vector3.ZERO, "four tetrahedral directions have no separating direction")


## Printed, not checked: how long solve takes.
func _timings() -> void:
	for n in [4000, 8000, 20000]:
		DisplayCoverage.fibonacci_points(n)
		var rig := DisplayRig.default_rig()
		(rig["sphere"] as Dictionary)["diameter_m"] = 1.0 + float(n) * 1e-9
		var t0 := Time.get_ticks_usec()
		DisplayCoverage.solve(rig, n)
		var t1 := Time.get_ticks_usec()
		(rig["sphere"] as Dictionary)["diameter_m"] = 1.0 + float(n) * 2e-9
		DisplayCoverage.solve(rig, n, 32)
		var t2 := Time.get_ticks_usec()
		print("  solve n=%d: %.1f ms (grid 128), %.1f ms (grid 32)" % [n, float(t1 - t0) / 1000.0, float(t2 - t1) / 1000.0])
	var t3 := Time.get_ticks_usec()
	DisplayCoverage.coverage_image(DisplayRig.default_rig(), 256, 128)
	print("  coverage_image 256x128: %.1f ms" % (float(Time.get_ticks_usec() - t3) / 1000.0))
	var t4 := Time.get_ticks_usec()
	DisplayCoverage.pixel_hits(DisplayRig.default_rig(), 0)
	print("  pixel_hits 192x108: %.1f ms" % (float(Time.get_ticks_usec() - t4) / 1000.0))
