extends SceneTree

## F-032 Display Lab Phase 0 (offline): the display_spec record, the catalog,
## the flat-wall throw maths, the rig poses and the pure coverage solver, pinned
## by the nine hand cases of plans/DISPLAY_LAB_PLAN.md (numbered below).
## Phase 2a: the placed model (DisplayBuilder), the photo maps, the patterns
## and the projector's patch on a flat wall.
##
## Carries EXPECTED_CHECKS because a Godot runtime error aborts the enclosing
## test function while the suite still prints PASS.
##   Godot.exe.exe --headless --path . --import   (once, new class_names)
##   Godot.exe.exe --headless --path . --script core/displaylab/displaylab_selftest.gd

const EXPECTED_CHECKS := 180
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
	_test_studio_contracts()
	_test_builder()
	_test_photo()
	_test_patterns()
	_test_patch()
	_test_registry_row()
	_test_feed()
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


## The contracts the Phase 1 studio leans on: the 3D sphere's UV mapping (so the
## coverage map lines up with the drawn sphere) and the map's pixels against
## `DisplayCoverage.sees` at the same latitude / longitude.
func _test_studio_contracts() -> void:
	# SphereMesh: u = longitude / 360 (0 on +Z toward +X), v = (90 - lat) / 180.
	# The studio's material offsets u by 0.5 because the image starts at -180.
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 64
	sm.rings = 32
	var arr := sm.get_mesh_arrays()
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	var worst := 0.0
	for k in vs.size():
		var ll := GlobeMath.to_latlon(vs[k])
		if absf(ll[0]) > 89.0:
			continue
		var du := absf(uvs[k].x - fposmod(ll[1] / 360.0, 1.0))
		du = minf(du, 1.0 - du)
		worst = maxf(worst, maxf(du, absf(uvs[k].y - (90.0 - ll[0]) / 180.0)))
	_ok(worst < 1e-5, "SphereMesh uv is (lon / 360, (90 - lat) / 180), worst error %s" % str(worst))
	# The image's pixels are the count of projectors that see that lat / lon.
	var bad := 0
	var tested := 0
	for rg in [DisplayRig.ring("r", 1.0, _ref_spec(), 3, 0.0, 2.0), DisplayRig.resolve(DisplayRig.default_rig()),
			DisplayRig.resolve(DisplayRig.tetrahedron("t", 1.0, _ref_spec(), 2.0))]:
		var rr := DisplayRig.resolve(rg)
		var w := 64
		var h := 32
		var img := DisplayCoverage.coverage_image(rr, w, h)
		var c := DisplayRig.sphere_centre(rr)
		var r := DisplayRig.sphere_radius(rr)
		for y in range(1, h, 3):
			for x in range(0, w, 5):
				var lat := 90.0 - 180.0 * (float(y) + 0.5) / float(h)
				var lon := -180.0 + 360.0 * (float(x) + 0.5) / float(w)
				var cnt := 0
				for i in (rr["projectors"] as Array).size():
					var xf := DisplayRig.projector_xform(rr, i)
					if DisplayCoverage.sees(xf, ((rr["projectors"] as Array)[i] as Dictionary)["spec"], c, r, c + GlobeMath.to_unit(lat, lon) * r) >= 0.0:
						cnt += 1
				var px := img.get_pixel(x, y)
				var got := 0 if (px.r > 0.8 and px.g < 0.3) else (1 if px.b > 0.9 else (2 if px.b < 0.2 and px.g > 0.6 else 3))
				tested += 1
				if got != mini(cnt, 3):
					bad += 1
	_ok(bad == 0 and tested > 100, "coverage_image pixels match sees() at their lat / lon (%d of %d differ)" % [bad, tested])
	# The dark direction is a red pixel of the same map.
	var def_rig := DisplayRig.default_rig()
	var res := DisplayCoverage.solve(def_rig, 8000)
	var dl: PackedFloat64Array = res["dark_latlon"]
	var dimg := DisplayCoverage.coverage_image(def_rig, 256, 128)
	var dx := clampi(int((float(dl[1]) + 180.0) / 360.0 * 256.0), 0, 255)
	var dy := clampi(int((90.0 - float(dl[0])) / 180.0 * 128.0), 0, 127)
	var dp := dimg.get_pixel(dx, dy)
	_ok(dp.r > 0.8 and dp.g < 0.3, "the dark direction is red on the coverage map")

# ------------------------------------------------------------------ Phase 2a

func _mesh_count(n: Node) -> int:
	var c := 0
	for m in n.find_children("*", "MeshInstance3D", true, false):
		if (m as MeshInstance3D).mesh != null:
			c += 1
	return c


## The lowest drawn point of a model built from primitives (local frame).
func _lowest_y(root: Node3D) -> float:
	var low := INF
	for m in root.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		var bb: AABB = mi.transform * mi.mesh.get_aabb()
		low = minf(low, bb.position.y)
	return low


func _w75() -> float:
	return WindowWallLayout.monitor_size_m(75.0, 16.0, 9.0).x


## The placed model: the lit face is exactly the panel's size, every catalog
## row builds, nothing hangs under the ground, the shipping box is sane.
func _test_builder() -> void:
	var size_bad := []
	var mesh_bad := []
	var low_bad := []
	var pack_bad := []
	var meta_bad := []
	for r in DisplayCatalog.all():
		var d := r as Dictionary
		var id := str(d["id"])
		var s := DisplayCatalog.spec_of(id)
		var root := DisplayBuilder.build_node(s, "T")
		if _mesh_count(root) <= 0:
			mesh_bad.append(id)
		if absf(_lowest_y(root)) > 1e-4:
			low_bad.append("%s %.4f" % [id, _lowest_y(root)])
		var screen := root.get_node_or_null(DisplayBuilder.SCREEN_NODE) as MeshInstance3D
		if str(d["kind"]) == "panel":
			var want := DisplaySpec.panel_size_m(s)
			var got := Vector2.ZERO
			if screen != null and screen.mesh is QuadMesh:
				got = (screen.mesh as QuadMesh).size
			if absf(got.x - want.x) > 0.001 or absf(got.y - want.y) > 0.001:
				size_bad.append(id)
			if screen == null or str(root.get_meta("display_screen", "")) != DisplayBuilder.SCREEN_NODE \
					or not (screen.material_override is ShaderMaterial) \
					or not screen.position.is_equal_approx(DisplayBuilder.lens_local(s)):
				meta_bad.append(id)
		else:
			if screen != null or not root.has_meta("display_lens") \
					or not (root.get_meta("display_lens") as Vector3).is_equal_approx(DisplayBuilder.lens_local(s)) \
					or root.get_node_or_null(DisplayBuilder.LENS_NODE) == null:
				meta_bad.append(id)
		var ps := PackedSpec.normalize(DisplayBuilder.packed_spec(s))
		var ok := float(ps.get("w_m", 0.0)) > 0.05 and float(ps.get("d_m", 0.0)) > 0.02 and float(ps.get("h_m", 0.0)) > 0.02 \
				and float(ps.get("mass_kg", 0.0)) > 0.1 and float(ps.get("mass_kg", 0.0)) < 200.0
		if str(d["kind"]) == "panel":
			var sz := DisplaySpec.panel_size_m(s)
			ok = ok and float(ps["w_m"]) >= sz.x and float(ps["h_m"]) >= sz.y
		if not ok:
			pack_bad.append(id)
		root.free()
	_ok(size_bad.is_empty(), "every panel's Screen is its panel_size_m within 1 mm: %s" % str(size_bad))
	_ok(mesh_bad.is_empty(), "every catalog row builds meshes: %s" % str(mesh_bad))
	_ok(low_bad.is_empty(), "every model stands on y = 0: %s" % str(low_bad))
	_ok(meta_bad.is_empty(), "screen / lens metas and nodes are where the builder says: %s" % str(meta_bad))
	_ok(pack_bad.is_empty(), "every row's shipping box is sane: %s" % str(pack_bad))
	_near(float(DisplayBuilder.packed_spec(DisplayCatalog.spec_of("panel_55_4k"))["mass_kg"]), 16.5, 1e-6, "a boxed 55in TV is 0.3 kg per inch")
	# A 75" spec is a 75" screen (the model_extras trap, at the builder).
	var s75 := DisplayCatalog.spec_of("panel_55_4k")
	(s75["panel"] as Dictionary)["diag_in"] = 75.0
	var r75 := DisplayBuilder.build_node(s75, "T75")
	var q75 := (r75.get_node(DisplayBuilder.SCREEN_NODE) as MeshInstance3D).mesh as QuadMesh
	_near(q75.size.x, _w75(), 0.001, "a 75in spec builds a 75in screen")
	r75.free()
	# Mounts: a wall panel has no stand and still stands on y = 0.
	var wall := DisplayCatalog.spec_of("panel_55_4k")
	wall["mount"] = "wall"
	var rw := DisplayBuilder.build_node(wall, "TW")
	_ok(rw.get_node_or_null("Bracket") != null and rw.get_node_or_null("Foot") == null and absf(_lowest_y(rw)) < 1e-4, "a wall mount has a bracket, no feet, and sits on y = 0")
	rw.free()
	# Lit state: on = emission and a light; off = neither; brightness scales.
	var tv := DisplayCatalog.spec_of("panel_55_4k")
	var rt := DisplayBuilder.build_node(tv, "TV")
	rt.add_child(DisplayBuilder.make_light(tv))
	var on := DisplayBuilder.apply_state(rt, tv, true, 1.0)
	var lt := rt.get_node(DisplayBuilder.LIGHT_NODE) as Light3D
	var mat := (rt.get_node(DisplayBuilder.SCREEN_NODE) as MeshInstance3D).material_override as ShaderMaterial
	_ok(float(on["screen_energy"]) > 0.0 and float(mat.get_shader_parameter("energy")) == float(on["screen_energy"]) \
			and lt is OmniLight3D and lt.visible and lt.light_energy > 0.0 and lt.distance_fade_enabled, "a lit panel emits and its omni light is on")
	_near(float(on["screen_energy"]), 350.0 / DisplayPhoto.NITS_REF, 1e-6, "a 350-nit TV at night emits nits / NITS_REF")
	var off := DisplayBuilder.apply_state(rt, tv, false, 1.0)
	_ok(float(off["screen_energy"]) == 0.0 and float(mat.get_shader_parameter("energy")) == 0.0 and lt.light_energy == 0.0 and not lt.visible, "switched off: no emission, no light")
	var dim := tv.duplicate(true)
	dim["brightness"] = 0.5
	var half := DisplayBuilder.apply_state(rt, dim, true, 1.0)
	_ok(float(half["screen_energy"]) < float(on["screen_energy"]) and float(half["light_energy"]) < float(on["light_energy"]) and float(half["light_energy"]) > 0.0, "half brightness is dimmer")
	_ok(float(DisplayBuilder.apply_state(rt, tv, true, 0.0)["screen_energy"]) < float(on["screen_energy"]), "by day the same screen reads dimmer")
	rt.free()
	# A projector's light: a spot at the lens whose cone holds the frustum.
	var ust := DisplayCatalog.spec_of("proj_ust_laser")
	var sp := DisplayBuilder.make_light(ust) as SpotLight3D
	var cone := DisplayThrow.cone_of(ust)
	var holds := sp != null and sp.position.is_equal_approx(DisplayBuilder.lens_local(ust))
	if sp != null:
		var axis := -sp.basis.z
		for uv in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			var ang := rad_to_deg(acos(clampf(axis.dot(DisplayThrow.ray_dir(ust, uv).normalized()), -1.0, 1.0)))
			if ang > sp.spot_angle + 1e-3:
				holds = false
		holds = holds and sp.spot_angle <= float(cone["half_angle_deg"]) + 1.01 and sp.spot_angle < 89.5
		sp.free()
	_ok(holds, "the projector's spot sits at the lens and its cone just holds the four corner rays")
	# The catalog entry and its forwarding (the record's spec reaches the model).
	_ok(not ModelCatalog.find(DisplayBuilder.MODEL_ID).is_empty() and PackedSpec.DYNAMIC_MODELS.has(DisplayBuilder.MODEL_ID), "the model is in the catalog and has a packing decision")
	var rec := {"id": "t1", "model_id": DisplayBuilder.MODEL_ID, "display_spec": s75}
	var inst := ModelCatalog.instantiate(DisplayBuilder.MODEL_ID, PlacedPropRuntime.model_extras(rec))
	var got_w := -1.0
	if inst != null and inst.get_node_or_null(DisplayBuilder.SCREEN_NODE) != null:
		got_w = ((inst.get_node(DisplayBuilder.SCREEN_NODE) as MeshInstance3D).mesh as QuadMesh).size.x
	_near(got_w, _w75(), 0.001, "a record's display_spec reaches the placed model (a 75in record is a 75in screen)")
	if inst != null:
		inst.free()
	var pr := PlacedPropRuntime.packed_spec_for_record(rec)
	_ok(float(pr.get("mass_kg", 0.0)) > 20.0 and float(pr.get("w_m", 0.0)) > 1.6, "a record's packed spec is its own display's box")
	_ok(DisplayLabRuntime.node_name_for("p_1") != DisplayLabRuntime.node_name_for("p_2") and DisplayLabRuntime.node_name_for("p_1").begins_with("DisplayRuntime_"), "each display's runtime has its own node name")


## The artistic maps: monotonic, finite, on their anchors.
func _test_photo() -> void:
	_near(DisplayPhoto.screen_energy(250.0, 1.0), 1.0, 1e-9, "a 250-nit screen is emission 1.0")
	_near(DisplayPhoto.light_energy(800.0), 1.4, 1e-9, "800 lumens is the J bulb's energy 1.4")
	_near(DisplayPhoto.patch_emission(1736.1), 1736.1 * 0.8 / PI / 250.0, 1e-9, "hand case 1's lux on a matte wall")
	var mono := true
	var prev_s := -1.0
	var prev_l := -1.0
	var prev_p := -1.0
	for k in 60:
		var x := pow(1.25, float(k))
		var a := DisplayPhoto.screen_energy(x, 1.0)
		var b := DisplayPhoto.light_energy(x)
		var c := DisplayPhoto.patch_emission(x)
		if a < prev_s or b < prev_l or c < prev_p or not (is_finite(a) and is_finite(b) and is_finite(c)):
			mono = false
		prev_s = a
		prev_l = b
		prev_p = c
	_ok(mono, "the three maps never fall as the input rises")
	var finite := true
	for bad in [NAN, INF, -INF, -5.0, 0.0, 1e30]:
		var x2 := float(bad)
		for v in [DisplayPhoto.screen_energy(x2, 1.0), DisplayPhoto.screen_energy(350.0, x2), DisplayPhoto.light_energy(x2),
				DisplayPhoto.patch_emission(x2), DisplayPhoto.light_range_m(x2), DisplayPhoto.screen_exposure(x2), DisplayPhoto.patch_exposure(x2)]:
			if not is_finite(float(v)) or float(v) < 0.0:
				finite = false
	_ok(finite, "no input gives NaN, infinity or a negative")
	_ok(DisplayPhoto.screen_energy(1e9, 1.0) <= DisplayPhoto.ENERGY_MAX and DisplayPhoto.light_energy(1e12) <= DisplayPhoto.LIGHT_ENERGY_MAX, "the maps are capped")
	_ok(DisplayPhoto.screen_energy(350.0, 0.5) < DisplayPhoto.screen_energy(350.0, 1.0) and DisplayPhoto.screen_energy(350.0, 0.0) == 0.0, "brightness scales the screen")
	_ok(DisplayPhoto.screen_exposure(0.0) < 1.0 and DisplayPhoto.screen_exposure(1.0) == 1.0 and DisplayPhoto.patch_exposure(0.0) < DisplayPhoto.screen_exposure(0.0), "by day a screen is dimmer and a projected picture washes out more")
	# A TV is not a floodlight: its room light is about one bulb's.
	var tv_e := DisplayPhoto.light_energy(DisplayBuilder.room_lumens(DisplayCatalog.spec_of("panel_55_4k")))
	_ok(tv_e > 0.3 and tv_e < 2.0, "a 55in TV lights the room about like one bulb (energy %.2f)" % tv_e)


func _test_patterns() -> void:
	var ok := true
	for id in DisplayPatterns.IDS:
		var img := DisplayPatterns.image(str(id))
		var m := DisplayPatterns.mean_luma(str(id))
		if img.get_width() != DisplayPatterns.W or img.get_height() != DisplayPatterns.H or m <= 0.01 or m >= 0.99:
			ok = false
		if not is_same(DisplayPatterns.texture(str(id)), DisplayPatterns.texture(str(id))):
			ok = false
	_ok(ok, "every pattern builds at 320 x 180, is neither black nor white, and is cached")
	_ok(DisplayPatterns.normalize("nope") == "bars" and DisplayBuilder.pattern_of({"feed": {"kind": "pattern", "id": "grid"}}) == "grid" \
			and DisplayBuilder.pattern_of({"feed": {"kind": "webcam", "id": "x"}}) == "bars", "an unknown pattern or a live feed shows the bars")
	_ok(DisplayPatterns.color_at("bars", 0.05, 0.3).is_equal_approx(Color(0.75, 0.75, 0.75)) and DisplayPatterns.color_at("bars", 0.95, 0.3).b > 0.7, "the bars run grey to blue")


## The projector's picture on a flat wall: hand case 1, and the patch mesh.
## Phase 2b: the Screens and projectors row in the one library, and the graph
## preset a design becomes (watts = sheet x brightness, max = full).
func _test_registry_row() -> void:
	var row := DesignerRegistry.info("displaylab")
	_ok(str(row.get("key", "")) == "display_spec" and str(row.get("model", "")) == DisplayBuilder.MODEL_ID, "registry row keys display_spec / displaylab_display")
	var bi := DesignerRegistry.builtins("displaylab")
	var tv: Dictionary = {}
	var rigs_in := false
	for e in bi:
		var ed := e as Dictionary
		if str(ed["id"]) == "panel_55_4k":
			tv = ed
		if str(ed["id"]).begins_with("rig_"):
			rigs_in = true
	_ok(bi.size() == DisplayCatalog.all().size() - 1 and not rigs_in, "built-ins are the catalog rows (no rigs, no reference lens)")
	_ok(str(tv.get("alias", "")) == "TV (LED 55\")", "the 55 inch row stands for the old TV preset")
	var p := DesignerRegistry.graph_preset("displaylab", tv)
	var sp: Dictionary = p.get("specs", {}) as Dictionary
	_ok(str(p.get("type", "")) == "appliance", "graph preset is an appliance")
	_near(float(sp.get("avg_watts", 0.0)), 80.0, 1e-9, "graph preset 80 W at brightness 1")
	_near(float(sp.get("max_watts", 0.0)), 80.0, 1e-9, "graph preset max 80 W")
	var half: Dictionary = (tv["spec"] as Dictionary).duplicate(true)
	half["brightness"] = 0.5
	var p2 := DesignerRegistry.graph_preset("displaylab", {"id": "panel_55_4k", "label": "TV", "spec": half})
	_near(float((p2["specs"] as Dictionary).get("avg_watts", 0.0)), 56.0, 1e-9, "graph preset 56 W at brightness 0.5")
	_ok(DesignerRegistry.for_specs(sp) == "displaylab" and str((sp["design_ref"] as Dictionary)["designer"]) == "displaylab", "the node's design_ref names the designer")
	_ok(DesignerRegistry.for_model(DisplayBuilder.MODEL_ID) == "displaylab", "the model belongs to the designer")


func _test_patch() -> void:
	var spec := DisplaySpec.resolve({"kind": "projector", "res": [1920, 1080],
			"projector": {"throw_ratio": 0.25, "offset_v": 2.0, "lumens": 2500.0}})
	var im := DisplayThrow.image_on_wall(spec, 0.40)
	var wall := Plane(Vector3(0, 0, 1), Vector3(0, 0, -0.40))
	var c := DisplayThrow.patch_corners(Transform3D.IDENTITY, spec, wall)
	var want: Array[Vector3] = [Vector3(-0.8, 0.45, -0.4), Vector3(0.8, 0.45, -0.4), Vector3(0.8, 1.35, -0.4), Vector3(-0.8, 1.35, -0.4)]
	var worst := INF if c.size() != 4 else 0.0
	for k in c.size():
		worst = maxf(worst, c[k].distance_to(want[k]))
	_ok(worst < 0.001, "case 1 patch corners on the wall at 0.40 m (worst %.5f m)" % worst)
	_ok(c.size() == 4 and absf(c[1].x - c[0].x - float(im["w_m"])) < 0.001 and absf(c[3].y - c[0].y - float(im["h_m"])) < 0.001 \
			and absf(c[0].y - float(im["bottom_m"])) < 0.001 and absf(c[2].y - float(im["top_m"])) < 0.001, "the patch is image_on_wall's rectangle")
	# Moved and turned: the corners move with the lens transform.
	var xf := Transform3D(Basis(Vector3.UP, 0.7), Vector3(3.0, 1.2, -5.0))
	var wall2 := Plane(xf.basis * Vector3(0, 0, 1), xf * Vector3(0, 0, -0.40))
	var c2 := DisplayThrow.patch_corners(xf, spec, wall2)
	var worst2 := INF if c2.size() != 4 else 0.0
	for k in c2.size():
		worst2 = maxf(worst2, c2[k].distance_to(xf * want[k]))
	_ok(worst2 < 0.001, "the corners follow the lens transform (worst %.5f m)" % worst2)
	_ok(DisplayThrow.patch_corners(Transform3D.IDENTITY, spec, Plane(Vector3(0, 0, 1), Vector3(0, 0, 0.40))).is_empty(), "a wall behind the lens gets no patch")
	# Lux on the perpendicular wall is lumens / area everywhere (case 1: 1736.1).
	_near(DisplayThrow.lux_at(Transform3D.IDENTITY, spec, 2500.0, Vector3(0.0, 0.9, -0.4), Vector3(0, 0, 1)), 1736.1, 0.1, "simplified lux at the picture's middle")
	_near(DisplayThrow.lux_at(Transform3D.IDENTITY, spec, 2500.0, want[2], Vector3(0, 0, 1)), 1736.1, 0.1, "and at a corner (a perpendicular wall is evenly lit)")
	# The grid and its mesh.
	var grid := DisplayBuilder.patch_grid_on_plane(Transform3D.IDENTITY, spec, wall)
	var gc := DisplayBuilder.patch_grid_corners(grid)
	var same := gc.size() == 4 and c.size() == 4
	if same:
		for k in 4:
			if gc[k].distance_to(c[k]) > 1e-5:
				same = false
	_ok(same, "the grid's corners are patch_corners")
	var mesh := DisplayBuilder.patch_mesh(grid, Vector3(0.0, 0.9, -0.4))
	var arr := mesh.surface_get_arrays(0)
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var u2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2]
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	_ok(vs.size() == (DisplayBuilder.PATCH_COLS + 1) * (DisplayBuilder.PATCH_ROWS + 1) and ix.size() == DisplayBuilder.PATCH_COLS * DisplayBuilder.PATCH_ROWS * 6, "the patch mesh is the grid")
	# 5 mm off the wall, toward the lens (+Z here); emission from the lux.
	_near(vs[0].z, DisplayBuilder.PATCH_OFFSET_M, 1e-6, "the patch stands 5 mm off the wall")
	_near(u2[0].x, DisplayPhoto.patch_emission(1736.1), 1e-3, "each vertex carries patch_emission(lux)")
	# Clockwise seen from the projector: Godot's front face is clockwise, so
	# cross(b - a, c - a) points AWAY from the viewer the face is turned to.
	var cw := true
	for t in range(0, ix.size(), 3):
		var a := vs[ix[t]]
		var b := vs[ix[t + 1]]
		var cc := vs[ix[t + 2]]
		if (b - a).cross(cc - a).dot(ns[ix[t]]) >= 0.0:
			cw = false
	_ok(cw, "the patch's triangles are clockwise seen from the projector")
	# The picture is upright: the bottom-left vertex shows the texture's bottom-left.
	_ok(uv[0].is_equal_approx(Vector2(0, 1)) and uv[uv.size() - 1].is_equal_approx(Vector2(1, 0)), "the picture is the right way up")


## 8-bit colours: within a hair of the colour asked.
func _col_near(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.01 and absf(a.g - b.g) < 0.01 and absf(a.b - b.b) < 0.01


class FakeFeed extends RefCounted:
	var fid := 0
	var nm := ""

	func _init(i: int, n: String) -> void:
		fid = i
		nm = n

	func get_id() -> int:
		return fid

	func get_name() -> String:
		return nm


## Phase 3: the feed rules (DisplayFeed), the equirect grid against the
## shader's own uv convention, DisplaySpec filling the feed, and the camera
## pick the projection canvas and the webcam source share.
func _test_feed() -> void:
	_ok(DisplayFeed.KINDS.size() == 7 and DisplayFeed.KINDS.has("simcam") and DisplayFeed.KINDS.has("snapshot"), "seven feed kinds")
	var p0 := DisplayFeed.parse({})
	_ok(str(p0["kind"]) == "pattern" and str(p0["id"]) == "bars" and (p0["opts"] as Dictionary).is_empty(), "an empty feed is the bars pattern")
	_ok(str(DisplayFeed.parse({"kind": "nope"})["kind"]) == "pattern", "an unknown kind is a pattern")
	_ok(str(DisplayFeed.parse({"kind": "globe", "id": "zzz"})["id"]) == "grid", "an unknown map layer is the grid")
	_ok(not (DisplayFeed.parse({"kind": "simcam", "opts": {"xf": [1, 2, 3]}})["opts"] as Dictionary).has("xf"), "a bad sim-camera view is dropped")
	var pf := DisplayFeed.parse({"kind": "clip", "id": "user://a.ogv", "opts": {"loop": true}})
	_ok(DisplayFeed.parse(pf) == pf, "parse is idempotent")
	# Keys: one source per key.
	var xa := DisplayFeed.xf_to_array(Transform3D(Basis.IDENTITY, Vector3(1.2, 1.5, -3.0)))
	var k1 := DisplayFeed.key_of({"kind": "simcam", "opts": {"xf": xa}})
	var k2 := DisplayFeed.key_of({"opts": {"xf": xa.duplicate()}, "kind": "simcam", "id": ""})
	_ok(k1 == k2, "the same feed (any key order) shares a key")
	var xb := xa.duplicate()
	xb[9] = 2.0
	_ok(DisplayFeed.key_of({"kind": "simcam", "opts": {"xf": xb}}) != k1, "a different sim-camera view is a different key")
	_ok(DisplayFeed.key_of({"kind": "clip", "id": "a.ogv"}) != DisplayFeed.key_of({"kind": "clip", "id": "b.ogv"}), "a different clip is a different key")
	_ok(DisplayFeed.key_of({"kind": "pattern", "id": "grid"}) != DisplayFeed.key_of({"kind": "pattern", "id": "logo"}), "a different pattern is a different key")
	_ok(DisplayFeed.key_of({"kind": "status", "id": "bars"}) == DisplayFeed.key_of({"kind": "status"}), "a status board has no id to tell two apart")
	# The rate table: [near 5 m, far 15 m, beyond 30 m, unpowered, switched off, off screen].
	var table := {
		"pattern": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
		"globe": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
		"snapshot": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
		"status": [1.0, 1.0, 0.0, 0.0, 0.0, 0.0],
		"simcam": [10.0, 2.0, 0.0, 0.0, 0.0, 0.0],
		"webcam": [DisplayFeed.NATIVE_HZ, DisplayFeed.NATIVE_HZ, 0.0, 0.0, 0.0, 0.0],
		"clip": [DisplayFeed.NATIVE_HZ, DisplayFeed.NATIVE_HZ, 0.0, 0.0, 0.0, 0.0],
	}
	for kind in table:
		var got := [
			DisplayFeed.rate_hz(kind, true, true, 5.0, true), DisplayFeed.rate_hz(kind, true, true, 15.0, true),
			DisplayFeed.rate_hz(kind, true, true, 30.0, true), DisplayFeed.rate_hz(kind, false, true, 5.0, true),
			DisplayFeed.rate_hz(kind, true, false, 5.0, true), DisplayFeed.rate_hz(kind, true, true, 5.0, false)]
		_ok(got == table[kind], "rate_hz table for %s: %s" % [kind, str(got)])
	_ok(DisplayFeed.rate_hz("simcam", true, true, 8.0, true) == 10.0 and DisplayFeed.rate_hz("simcam", true, true, 8.01, true) == 2.0, "a sim camera is full rate to 8 m, slow past it")
	_ok(DisplayFeed.rate_hz("simcam", true, true, 25.0, true) == 2.0 and DisplayFeed.rate_hz("simcam", true, true, 25.01, true) == 0.0, "and not at all past 25 m")
	# The view in the record.
	var xf := Transform3D(Basis(Vector3.UP, 0.7), Vector3(3.0, 1.25, -4.5))
	var back: Variant = DisplayFeed.xf_from_array(DisplayFeed.xf_to_array(xf))
	_ok(back is Transform3D and (back as Transform3D).origin.distance_to(xf.origin) < 2e-3 and (back as Transform3D).basis.x.distance_to(xf.basis.x) < 2e-3 and (back as Transform3D).basis.z.distance_to(xf.basis.z) < 2e-3, "a view round-trips through its 12 floats")
	_ok(DisplayFeed.xf_from_array([1.0]) == null and DisplayFeed.xf_from_array("x") == null, "a bad view is null")
	var screen := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(0, 1.0, 0))
	var fr := DisplayFeed.front_xf(screen, 2.0)
	var screen_fwd := screen.basis.z.normalized()
	_ok(fr.origin.is_equal_approx(screen.origin + screen_fwd * 2.0) and (-fr.basis.z).is_equal_approx(screen_fwd), "a screen's front view stands 2 m ahead, looking away")
	_ok((DisplayFeed.with_front({"kind": "simcam"}, screen)["opts"] as Dictionary).has("xf") and not (DisplayFeed.with_front({"kind": "status"}, screen)["opts"] as Dictionary).has("xf"), "only a sim camera gets a front view")
	# The equirect grid and the shader's own uv convention.
	var gw := 512
	var gh := 256
	var g := DisplayFeed.equirect_grid(gw, gh)
	_ok(g.get_width() == gw and g.get_height() == gh, "the grid has the size asked")
	_ok(_col_near(g.get_pixel(gw / 2, gh / 2), DisplayFeed.GRID_EQUATOR), "lat 0 / lon 0 (u 0.5, v 0.5) is the equator mark")
	var y15 := int(DisplayFeed.uv_of_lonlat(0.0, 15.0).y * float(gh))
	_ok(_col_near(g.get_pixel(gw / 2, y15), DisplayFeed.GRID_LON0), "the 0 meridian is green")
	_ok(_col_near(g.get_pixel(int(DisplayFeed.uv_of_lonlat(90.0, 0.0).x * float(gw)), y15), DisplayFeed.GRID_LON90), "90 E is magenta (east is to the right)")
	_ok(_col_near(g.get_pixel(int(DisplayFeed.uv_of_lonlat(-90.0, 0.0).x * float(gw)), y15), DisplayFeed.GRID_LINE), "90 W is an ordinary line")
	_ok(_col_near(g.get_pixel(int(DisplayFeed.uv_of_lonlat(15.0, 0.0).x * float(gw)), y15), DisplayFeed.GRID_BG), "between the lines is the background")
	_ok(_col_near(g.get_pixel(int(DisplayFeed.uv_of_lonlat(40.0, 0.0).x * float(gw)), int(DisplayFeed.uv_of_lonlat(0.0, 30.0).y * float(gh))), DisplayFeed.GRID_LINE), "a parallel every 30 degrees")
	# globe_eq_uv, mirrored line for line, against uv_of_lonlat on the globe's own frame.
	var worst := 0.0
	for ll in [[0.0, 0.0], [90.0, 0.0], [-90.0, 20.0], [150.0, -45.0], [-170.0, 60.0], [33.0, -80.0]]:
		var n := GlobeMath.to_unit(float(ll[1]), float(ll[0]))
		var shader_uv := Vector2(atan2(n.x, n.z) / TAU + 0.5, 0.5 - asin(clampf(n.y, -1.0, 1.0)) / PI)
		var mine := DisplayFeed.uv_of_lonlat(float(ll[0]), float(ll[1]))
		worst = maxf(worst, maxf(absf(shader_uv.x - mine.x), absf(shader_uv.y - mine.y)))
	_ok(worst < 1e-6, "uv_of_lonlat matches globe_eq_uv on GlobeMath's frame (worst %.8f)" % worst)
	var inc := FileAccess.get_file_as_string("res://scenes/ui/globe/globe_eq.gdshaderinc")
	_ok(inc.contains("atan(n.x, n.z) / (2.0 * PI) + 0.5") and inc.contains("0.5 - asin(clamp(n.y, -1.0, 1.0)) / PI"), "the shader still has the formula this file mirrors")
	# The no-signal card and the data-layer colours.
	_ok(DisplayFeed.no_signal_image(32, 18).get_size() == Vector2i(32, 18), "the no-signal card")
	var raw := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	raw.set_pixel(0, 0, Color(1.0, 0.0, 0.0, 1.0))
	raw.set_pixel(1, 0, Color(1.0, 1.0, 0.0, 1.0))
	var painted := DisplayFeed.colorize_layer(raw)
	_ok(painted.get_pixel(0, 0).b > painted.get_pixel(0, 0).r and painted.get_pixel(1, 0).r > 0.9, "a layer: no data is dark blue, high values bright")
	# The spec fills the feed.
	_ok(str((DisplaySpec.resolve({"kind": "panel"})["feed"] as Dictionary)["kind"]) == "pattern", "a record with no feed shows a pattern")
	var rs := DisplaySpec.resolve({"kind": "projector", "feed": {"kind": "status"}})["feed"] as Dictionary
	_ok(str(rs["kind"]) == "status" and str(rs["id"]) == "" and rs["opts"] is Dictionary, "a live feed named with no id has none")
	_ok(str((DisplaySpec.resolve({"kind": "panel", "feed": {"kind": "pattern", "id": "logo"}})["feed"] as Dictionary)["id"]) == "logo", "a pattern keeps its id")
	# The camera pick (the projection canvas's rule, shared with the webcam source).
	var obs := [FakeFeed.new(3, "Integrated Webcam"), FakeFeed.new(7, "OBS Virtual Camera")]
	_ok(CameraFeedPick.pick(obs) == 7, "the OBS virtual camera is picked first")
	_ok(CameraFeedPick.pick(obs, 3) == 3, "a saved camera id wins when it exists")
	_ok(CameraFeedPick.pick(obs, 99, "integrated webcam") == 3, "a saved name finds its camera")
	_ok(CameraFeedPick.pick([FakeFeed.new(4, "USB cam")]) == 4 and CameraFeedPick.pick([FakeFeed.new(4, "USB cam")], -1, "", false) == -1, "without OBS, the first camera (unless told not to)")
	_ok(CameraFeedPick.pick([]) == -1 and CameraFeedPick.find_by_id(obs, 5) == null, "no cameras is -1")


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
