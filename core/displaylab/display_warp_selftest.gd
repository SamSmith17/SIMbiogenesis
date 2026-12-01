extends SceneTree

## F-032 Display Lab Phase 4 (offline): DisplayWarp, the CPU mirror of the
## sphere warp (scenes/ui/displaylab/display_warp.gdshaderinc and the two
## shaders that include it): pixel -> sphere -> lat / lon, the spin sign, the
## tilt, the edge-blend weights against DisplayCoverage, the frames a projector
## must show, what they add up to on the sphere, and the shader's constants.
##
## Carries EXPECTED_CHECKS because a Godot runtime error aborts the enclosing
## test function while the suite still prints PASS.
##   Godot.exe.exe --headless --path . --import   (once, new class_names)
##   Godot.exe.exe --headless --path . --script core/displaylab/display_warp_selftest.gd

const EXPECTED_CHECKS := 63
const INC_PATH := "res://scenes/ui/displaylab/display_warp.gdshaderinc"
const WARP_PATH := "res://scenes/ui/displaylab/display_sphere_warp.gdshader"
const VIEW_PATH := "res://scenes/ui/displaylab/display_sphere_view.gdshader"

var _checks := 0
var _fails := 0


func _initialize() -> void:
	_test_pixel_round_trip()
	_test_canonical_and_spin()
	_test_tilt()
	_test_weights()
	_test_against_coverage()
	_test_frames()
	_test_reconstruct()
	_test_shader_mirror()
	_test_rig_keys()
	_timings()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [_checks, EXPECTED_CHECKS])
	print("DISPLAY WARP SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("  FAIL " + what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.6f vs %.6f)" % [what, a, b])


func _ref_spec() -> Dictionary:
	return DisplayCatalog.spec_of("proj_ref_030")


## The L = 4R ring of the plan's hand case 6 (three on the equator).
func _ring4() -> Dictionary:
	return DisplayRig.resolve(DisplayRig.ring("ring4", 1.0, _ref_spec(), 3, 0.0, 2.0))


## Four in a tetrahedron at 4 radii with a square lens that the sphere nearly
## fills (TR 1.6: the disc is 0.83 of the half image), so coarse frames still
## carry the map at a useful size.
func _tetra() -> Dictionary:
	var spec := DisplaySpec.resolve({"kind": "projector", "res": [1024, 1024],
			"projector": {"throw_ratio": 1.6, "offset_v": 0.0, "lumens": 2000.0}})
	return DisplayRig.resolve(DisplayRig.tetrahedron("tetra", 1.0, spec, 2.0))


func _point(rig: Dictionary, lat: float, lon: float) -> Vector3:
	return DisplayRig.sphere_centre(rig) + GlobeMath.to_unit(lat, lon) * DisplayRig.sphere_radius(rig)


# ------------------------------------------------------------------ tests

## Pixel -> hit -> DisplayThrow.project -> the same pixel.
func _test_pixel_round_trip() -> void:
	var worst := 0.0
	var worst32 := 0.0
	var worst_on := 0.0
	var hits := 0
	var misses := 0
	for rig in [DisplayRig.default_rig(), _ring4(), _tetra()]:
		var p := DisplayWarp.prep(rig)
		for i in int(p["n"]):
			var xf: Transform3D = (p["xf"] as Array)[i]
			var spec: Dictionary = (p["spec"] as Array)[i]
			var inv := xf.affine_inverse()
			for iy in 9:
				for ix in 9:
					var uv := Vector2(-0.96 + 0.24 * float(ix), -0.96 + 0.24 * float(iy))
					var x := DisplayWarp.hit(p, i, uv)
					if x == Vector3.INF:
						misses += 1
						continue
					hits += 1
					var back := DisplayWarp.pixel_of(p, i, x)
					worst = maxf(worst, maxf(absf(back.x - uv.x), absf(back.y - uv.y)))
					var b32 := DisplayThrow.project(spec, inv * x)
					worst32 = maxf(worst32, maxf(absf(b32.x - uv.x), absf(b32.y - uv.y)))
					worst_on = maxf(worst_on, absf((x - (p["c"] as Vector3)).length() - float(p["r"])))
	_ok(hits > 100 and misses > 100, "the pixel grids both hit and miss the sphere (%d hits, %d misses)" % [hits, misses])
	_ok(worst < 1e-6, "pixel -> hit -> pixel_of gives the pixel back (worst %s)" % str(worst))
	# DisplayThrow.project works on float32 vectors: a few 1e-6 (0.003 px of 1920).
	_ok(worst32 < 1e-5, "DisplayThrow.project agrees to float32 precision (worst %s)" % str(worst32))
	_ok(worst_on < 1e-6, "every hit is on the sphere (worst %s m)" % str(worst_on))
	_ok(DisplayWarp.hit(_ring4(), 0, Vector2(0.99, 0.99)) == Vector3.INF, "a corner ray of the wide lens misses the sphere")
	_ok(DisplayWarp.hit(_ring4(), 7, Vector2.ZERO) == Vector3.INF, "an unknown projector hits nothing")


## One projector on +Z, auto aim: its centre pixel is lat 0 / lon 0, and the
## spin's sign.
func _test_canonical_and_spin() -> void:
	for spec in [_ref_spec(), DisplaySpec.default_projector()]:
		var rig := DisplayRig.resolve(DisplayRig.ring("one", 1.0, spec, 1, 0.0, 1.5))
		var x := DisplayWarp.hit(rig, 0, Vector2.ZERO)
		var ll := DisplayWarp.latlon_at(rig, x, 0.0)
		_ok(x != Vector3.INF and absf(ll[0]) < 1e-4 and absf(ll[1]) < 1e-4,
			"the centre pixel of a projector on +Z lands at lat 0 / lon 0 (%.5f, %.5f)" % [ll[0], ll[1]])
	var rig := DisplayRig.resolve(DisplayRig.ring("one", 1.0, _ref_spec(), 1, 0.0, 1.5))
	var x0 := DisplayWarp.hit(rig, 0, Vector2.ZERO)
	# Positive spin carries the map EAST (from +Z toward +X), so the point that
	# faces +Z shows what used to be 90 degrees to the WEST of it: lon -90.
	var l90 := DisplayWarp.latlon_at(rig, x0, 90.0)
	_near(l90[1], -90.0, 1e-4, "spin +90: the centre pixel shows longitude -90 (90 W)")
	_near(l90[0], 0.0, 1e-4, "the spin leaves the latitude alone")
	_near(DisplayWarp.latlon_at(rig, x0, -90.0)[1], 90.0, 1e-4, "spin -90 shows 90 E")
	_near(DisplayWarp.latlon_at(rig, x0, 180.0)[1], 180.0, 1e-4, "spin 180 shows the antimeridian as +180, not -180")
	# The map's 0 meridian is where the surface longitude equals the spin.
	_near(DisplayWarp.latlon_at(rig, _point(rig, 0.0, 90.0), 90.0)[1], 0.0, 1e-4, "at spin +90 the map's 0 meridian sits over +X (90 E of the room)")
	# A right-hand pixel (u > 0) of a projector on +Z looks toward +X: east.
	var east := DisplayWarp.latlon_at(rig, DisplayWarp.hit(rig, 0, Vector2(0.1, 0.0)), 0.0)
	_ok(east[1] > 1.0 and absf(east[0]) < 1e-3, "the projector's right is east (lon %.2f)" % east[1])
	var north := DisplayWarp.latlon_at(rig, DisplayWarp.hit(rig, 0, Vector2(0.0, 0.1)), 0.0)
	_ok(north[0] > 1.0 and absf(north[1]) < 1e-3, "its up is north (lat %.2f)" % north[0])
	# Many turns later the angle is still the same angle (kept wrapped).
	_near(DisplayWarp.latlon_at(rig, x0, 90.0 + 360.0 * 100000.0)[1], -90.0, 1e-4, "100,000 turns on, spin 90 is still spin 90")
	_near(DisplayWarp.wrap_deg(-30.0), 330.0, 1e-9, "the spin is kept in 0..360")
	# normal_of_latlon is the inverse.
	var worst := 0.0
	for c in [[10.0, 20.0, 35.0], [-60.0, 170.0, 300.0], [45.0, -120.0, 0.0]]:
		var nv := DisplayWarp.normal_of_latlon(rig, c[0], c[1], c[2])
		var back := DisplayWarp.latlon_at(rig, DisplayRig.sphere_centre(rig) + nv * 0.5, c[2])
		worst = maxf(worst, maxf(absf(back[0] - float(c[0])), absf(back[1] - float(c[1]))))
	_ok(worst < 1e-3, "normal_of_latlon undoes latlon_at (worst %s deg)" % str(worst))


## The tilt leans the map's north pole toward +Z.
func _test_tilt() -> void:
	var rig := DisplayRig.ring("tilted", 1.0, _ref_spec(), 1, 0.0, 1.5)
	(rig["sphere"] as Dictionary)["tilt_deg"] = 30.0
	rig = DisplayRig.resolve(rig)
	var c := DisplayRig.sphere_centre(rig)
	var top := DisplayWarp.latlon_at(rig, c + Vector3(0.0, 0.5, 0.0), 0.0)
	_near(top[0], 60.0, 1e-3, "tilted 30 degrees, the top of the sphere shows 60 N")
	_near(absf(top[1]), 180.0, 1e-3, "on the far meridian")
	var pole := DisplayWarp.normal_of_latlon(rig, 90.0, 0.0, 0.0)
	_ok(pole.distance_to(Vector3(0.0, cos(deg_to_rad(30.0)), sin(deg_to_rad(30.0)))) < 1e-5, "the map's north pole leans toward +Z (%s)" % str(pole))
	# The spin turns about that leaning axis: the pole stays put.
	var p2 := DisplayWarp.latlon_at(rig, c + pole * 0.5, 137.0)
	_near(p2[0], 90.0, 1e-2, "the pole stays the pole while the map spins")
	_ok(DisplayWarp.globe_basis(rig, 90.0).is_equal_approx(Basis(Vector3.RIGHT, deg_to_rad(30.0)) * Basis(Vector3.UP, PI * 0.5)), "a globe mesh turns the same way (tilt x spin)")


## Weights: one where a projector is alone, shared in the overlap, zero where
## nothing reaches.
func _test_weights() -> void:
	var rig := _ring4()
	var w0 := DisplayWarp.weights(rig, _point(rig, 0.0, 0.0))
	_ok(w0.size() == 3 and absf(w0[0] - 1.0) < 1e-6 and w0[1] == 0.0 and w0[2] == 0.0,
		"facing projector 1 alone, its weight is 1 (%s)" % str(w0))
	var w60 := DisplayWarp.weights(rig, _point(rig, 0.0, 60.0))
	_ok(absf(w60[0] - 0.5) < 1e-4 and absf(w60[1] - 0.5) < 1e-4 and w60[2] == 0.0,
		"half way between two projectors they share the point evenly (%s)" % str(w60))
	var w40 := DisplayWarp.weights(rig, _point(rig, 0.0, 40.0))
	_ok(w40[0] > w40[1] and absf(w40[0] + w40[1] - 1.0) < 1e-5, "nearer projector 1, it carries more (%s)" % str(w40))
	var wp := DisplayWarp.weights(rig, _point(rig, 90.0, 0.0))
	_ok(wp[0] == 0.0 and wp[1] == 0.0 and wp[2] == 0.0 and not DisplayWarp.covered(rig, _point(rig, 90.0, 0.0)),
		"the pole of the equator ring is dark: every weight is zero")
	# Over the whole sphere: the weights add up to one or are all zero.
	var p := DisplayWarp.prep(rig)
	var worst := 0.0
	var lit := 0
	var dark := 0
	for nv in DisplayCoverage.fibonacci_points(3000):
		var ws := DisplayWarp.weights(p, (p["c"] as Vector3) + nv * float(p["r"]))
		var sum := 0.0
		for w in ws:
			sum += w
		if sum == 0.0:
			dark += 1
		else:
			lit += 1
			worst = maxf(worst, absf(sum - 1.0))
	_ok(worst < 1e-5 and lit > 2000 and dark > 100, "the weights add up to one (%d points) or are all zero (%d), worst %s" % [lit, dark, str(worst)])
	# The frame edge: the score ramps from nothing at the edge to full a ramp in.
	var one := DisplayRig.resolve(DisplayRig.ring("one", 1.0, DisplaySpec.resolve({"kind": "projector", "res": [1024, 1024],
			"projector": {"throw_ratio": 1.6, "offset_v": 0.0, "lumens": 2000.0}}), 1, 0.0, 1.2))
	var s_in := DisplayWarp.scores(one, DisplayWarp.hit(one, 0, Vector2(0.5, 0.0)))[0]
	var s_mid := DisplayWarp.scores(one, DisplayWarp.hit(one, 0, Vector2(1.0 - DisplayWarp.DEFAULT_RAMP * 0.5, 0.0)))[0]
	var s_edge := DisplayWarp.scores(one, DisplayWarp.hit(one, 0, Vector2(0.9999, 0.0)))[0]
	_ok(s_in > 0.99 and absf(s_mid - 0.5) < 0.02 and s_edge < 1e-4, "the edge ramp: full inside, half way at half a ramp, nothing at the edge (%.3f, %.3f, %.5f)" % [s_in, s_mid, s_edge])
	# A wider ramp lowers the score near the edge; a higher grazing cut-off drops flat light.
	var wide := one.duplicate(true)
	(wide["blend"] as Dictionary)["ramp"] = 0.4
	_ok(DisplayWarp.scores(wide, DisplayWarp.hit(one, 0, Vector2(0.85, 0.0)))[0] < DisplayWarp.scores(one, DisplayWarp.hit(one, 0, Vector2(0.85, 0.0)))[0], "a wider ramp fades the edge sooner")
	var flat := _point(rig, 0.0, 72.0)     # 72 degrees round from projector 1: cos(incidence) 0.12
	var strict := rig.duplicate(true)
	(strict["blend"] as Dictionary)["graze_cos"] = 0.0
	_ok(DisplayWarp.scores(rig, flat)[0] == 0.0 and DisplayWarp.scores(strict, flat)[0] > 0.0, "light that arrives too flat is dropped by the grazing cut-off, and kept without it")


## DisplayWarp against DisplayCoverage: a weight needs a projector that sees
## the point, and a projector that sees it squarely gives it a weight.
func _test_against_coverage() -> void:
	var bad_w := 0
	var bad_c := 0
	var used := 0
	var cut := 0
	for rig in [_ring4(), _tetra(), DisplayRig.default_rig()]:
		var p := DisplayWarp.prep(rig)
		var c: Vector3 = p["c"]
		var r := float(p["r"])
		var g := float(p["graze"])
		for nv in DisplayCoverage.fibonacci_points(1500):
			var x := c + nv * r
			var ws := DisplayWarp.weights(p, x)
			var any_w := false
			var squarely := false
			var seen := false
			for k in int(p["n"]):
				var xf: Transform3D = (p["xf"] as Array)[k]
				var spec: Dictionary = (p["spec"] as Array)[k]
				var sees := DisplayCoverage.sees(xf, spec, c, r, x) >= 0.0
				seen = seen or sees
				if ws[k] > 0.0:
					any_w = true
					if not sees:
						bad_w += 1
				if sees:
					var uv := DisplayThrow.project(spec, xf.affine_inverse() * x)
					var cosv := (xf.origin - x).normalized().dot(nv)
					if cosv > g + 0.02 and minf(1.0 - absf(uv.x), 1.0 - absf(uv.y)) > 0.02:
						squarely = true
			if squarely and not any_w:
				bad_c += 1
			if any_w:
				used += 1
			elif seen:
				cut += 1
	_ok(bad_w == 0, "no weight without a projector that sees the point (%d)" % bad_w)
	_ok(bad_c == 0, "a point a projector sees squarely always gets a weight (%d)" % bad_c)
	_ok(used > 2000 and cut > 10, "the warp uses most lit points and drops the grazing and edge ones (%d used, %d lit but dropped)" % [used, cut])


## The frame a projector must show.
func _test_frames() -> void:
	var rig := _tetra()
	var eq := DisplayWarp.test_equirect(256, 128)
	var ed := DisplayWarp.image_data(eq)
	_ok(eq.get_size() == Vector2i(256, 128)
		and absf(DisplayWarp.eq_color(ed, 0.0, 0.0).b - 0.9) < 0.01 and absf(DisplayWarp.eq_color(ed, 0.0, 90.0).r - 0.9) < 0.01
		and absf(DisplayWarp.eq_color(ed, 90.0, 0.0).g - 0.9) < 0.01,
		"the test map's colour is the direction (+Z blue, +X red, +Y green)")
	var seam := DisplayWarp.eq_color(ed, 10.0, 179.9).r - DisplayWarp.eq_color(ed, 10.0, -179.9).r
	_ok(absf(seam) < 0.01, "sampling wraps across the antimeridian (%s)" % str(seam))
	var f := DisplayWarp.frame_image(rig, 0, ed, 96, 96, 25.0)
	var plain := DisplayWarp.frame_image(rig, 0, ed, 96, 96, 25.0, false)
	_ok(f.get_size() == Vector2i(96, 96) and f.get_pixel(0, 0) == Color(0, 0, 0) and f.get_pixel(95, 95) == Color(0, 0, 0),
		"a frame is black where its rays miss the sphere")
	# The centre pixel: the map where that ray lands, at full weight.
	var uv_c := Vector2(-1.0 + (2.0 * 48.0 + 1.0) / 96.0, 1.0 - (2.0 * 48.0 + 1.0) / 96.0)
	var xc := DisplayWarp.hit(rig, 0, uv_c)
	var want := DisplayWarp.audience_color(rig, ed, xc, 25.0)
	var got := f.get_pixel(48, 48)
	_ok(absf(DisplayWarp.weights(rig, xc)[0] - 1.0) < 1e-6 and absf(got.r - want.r) < 0.006 and absf(got.g - want.g) < 0.006 and absf(got.b - want.b) < 0.006,
		"the centre pixel carries the map at its lat / lon, at full weight (%s vs %s)" % [str(got), str(want)])
	# Without the blend the frame is the plain warped map; with it, never brighter.
	var brighter := 0
	var dimmer := 0
	for y in range(0, 96, 3):
		for x in range(0, 96, 3):
			var a := f.get_pixel(x, y)
			var b := plain.get_pixel(x, y)
			if a.r > b.r + 0.005 or a.g > b.g + 0.005 or a.b > b.b + 0.005:
				brighter += 1
			if a.g < b.g - 0.02:
				dimmer += 1
	_ok(brighter == 0 and dimmer > 20, "the blend only ever dims a frame, toward the overlaps and the limb (%d dimmed)" % dimmer)
	# Spinning moves the picture: a 20 degree turn is far outside the noise.
	var turned := DisplayWarp.frame_image(rig, 0, ed, 96, 96, 45.0)
	var same := DisplayWarp.compare(f, DisplayWarp.frame_image(rig, 0, ed, 96, 96, 25.0))
	var moved := DisplayWarp.compare(f, turned)
	print("  frame vs itself %.5f, vs the same frame 20 degrees on %.5f (mean abs, lit pixels)" % [float(same["mean"]), float(moved["mean"])])
	_ok(float(same["mean"]) == 0.0 and float(moved["mean"]) > 0.03, "a frame is deterministic, and 20 degrees of spin moves it well clear of any tolerance (%.4f)" % float(moved["mean"]))
	_ok(DisplayWarp.frame_image(rig, 9, ed, 16, 16, 0.0).get_pixel(8, 8) == Color(0, 0, 0), "an unknown projector's frame is black")
	_ok(DisplayWarp.preview_size(rig, 0) == Vector2i(384, 384) and DisplayWarp.preview_size(_ring4(), 0) == Vector2i(384, 216), "preview frames are 384 wide at the projector's aspect")


## What the frames add up to on the sphere is the map.
func _test_reconstruct() -> void:
	var rig := _tetra()
	var p := DisplayWarp.prep(rig)
	var ed := DisplayWarp.image_data(DisplayWarp.test_equirect(256, 128))
	var spin := 37.0
	var frames: Array = []
	for i in 4:
		frames.append(DisplayWarp.image_data(DisplayWarp.frame_image(p, i, ed, 128, 128, spin)))
	var c: Vector3 = p["c"]
	var r := float(p["r"])
	var sum := 0.0
	var n := 0
	var worst_well := 0.0
	var well := 0
	var dark := 0
	for nv in DisplayCoverage.fibonacci_points(900):
		var x := c + nv * r
		var got := DisplayWarp.reconstruct(p, frames, x)
		if got.a == 0.0:
			dark += 1
			continue
		var want := DisplayWarp.audience_color(p, ed, x, spin)
		var d := maxf(absf(got.r - want.r), maxf(absf(got.g - want.g), absf(got.b - want.b)))
		sum += d
		n += 1
		# Squarely lit by every projector that reaches it: clear of each one's
		# grazing band, which is under a pixel wide in a frame this coarse.
		if DisplayWarp.squareness(p, x) >= 0.5:
			well += 1
			worst_well = maxf(worst_well, d)
	var mean := sum / float(maxi(n, 1))
	print("  reconstruct: %d covered, %d dark, mean error %.4f, worst where well lit %.4f (%d points)" % [n, dark, mean, worst_well, well])
	_ok(n > 850 and dark < 30, "four projectors' frames cover nearly the whole sphere (%d of 900, %d too flat to use)" % [n, dark])
	_ok(mean < 0.012, "summed in linear light, the frames give the map back (mean error %.4f)" % mean)
	_ok(well > 300 and worst_well < 0.02, "and closely wherever a projector lights the point squarely (worst %.4f over %d points)" % [worst_well, well])
	# In an overlap the frames are each dimmer than the map, and only the sum is right.
	var xo := c + DisplayWarp.normal_of_latlon(p, 0.0, 0.0, 0.0) * r
	var ws := DisplayWarp.weights(p, xo)
	var shared := 0
	for w in ws:
		if w > 0.05:
			shared += 1
	var want_o := DisplayWarp.audience_color(p, ed, xo, spin)
	var got_o := DisplayWarp.reconstruct(p, frames, xo)
	_ok(shared >= 2 and absf(got_o.b - want_o.b) < 0.03 and absf(got_o.r - want_o.r) < 0.03, "a point two projectors share still shows the map (%d share it)" % shared)
	_ok(DisplayWarp.reconstruct(_ring4(), [], _point(_ring4(), 90.0, 0.0)).a == 0.0, "an unlit point reconstructs to nothing")
	_near(DisplayWarp.linear_to_srgb(DisplayWarp.srgb_to_linear(0.5)), 0.5, 1e-6, "sRGB encode undoes decode")
	_near(DisplayWarp.srgb_to_linear(0.5), 0.21404, 1e-4, "mid grey is 21 % in linear light")


## The shaders carry the same constants (parsed from the files).
func _test_shader_mirror() -> void:
	var inc := FileAccess.get_file_as_string(INC_PATH)
	var warp := FileAccess.get_file_as_string(WARP_PATH)
	var view := FileAccess.get_file_as_string(VIEW_PATH)
	_ok(not inc.is_empty() and not warp.is_empty() and not view.is_empty(), "the warp shaders are there")
	_ok(_int_after(inc, "const int MAX_PROJ =") == DisplayWarp.MAX_PROJ and DisplayWarp.MAX_PROJ == DisplayRig.MAX_PROJECTORS,
		"MAX_PROJ is the rig's projector limit (%d)" % _int_after(inc, "const int MAX_PROJ ="))
	var sizes_ok := true
	for nm in ["p_pos", "p_bx", "p_by", "p_bz", "p_lens"]:
		if _int_after(inc, "uniform vec3 %s[" % nm) != DisplayWarp.MAX_PROJ and _int_after(inc, "uniform vec4 %s[" % nm) != DisplayWarp.MAX_PROJ:
			sizes_ok = false
	_ok(sizes_ok, "every per-projector uniform array is MAX_PROJ long")
	_near(_float_after(inc, "uniform float ramp ="), DisplayWarp.DEFAULT_RAMP, 1e-9, "the shader's default ramp")
	_near(_float_after(inc, "uniform float graze_cos ="), DisplayWarp.DEFAULT_GRAZE_COS, 1e-9, "the shader's default grazing cut-off")
	_near(_float_after(inc, "const float GRAZE_BAND ="), DisplayWarp.GRAZE_BAND, 1e-9, "the shader's grazing band")
	_near(_float_after(inc, "const float COVER_EPS ="), DisplayWarp.COVER_EPS, 1e-12, "the shader's covered threshold")
	var inc_line := "#include \"%s\"" % INC_PATH
	var eq_line := "#include \"res://scenes/ui/globe/globe_eq.gdshaderinc\""
	_ok(warp.contains(inc_line) and view.contains(inc_line) and warp.contains(eq_line) and view.contains(eq_line)
		and warp.find(eq_line) < warp.find(inc_line) and view.find(eq_line) < view.find(inc_line),
		"both shaders include the globe's equirect lookup, then the shared warp")
	_ok(warp.begins_with("shader_type canvas_item;") and view.begins_with("shader_type spatial;") and warp.contains("globe_eq_sample(") and view.contains("globe_eq_sample("),
		"one canvas shader for a frame, one spatial shader for the sphere, both seam-free at the antimeridian")
	# The uniforms shader_params hands over exist in the include, at MAX_PROJ.
	var sp := DisplayWarp.shader_params(_ring4())
	var missing := PackedStringArray()
	for k in sp:
		if not inc.contains(" %s;" % str(k)) and not inc.contains(" %s[" % str(k)) and not inc.contains(" %s =" % str(k)):
			missing.append(str(k))
	_ok(missing.is_empty(), "every uniform DisplayWarp.shader_params sets is declared (%s)" % ", ".join(missing))
	_ok(int(sp["count"]) == 3 and (sp["p_pos"] as PackedVector3Array).size() == 4 and (sp["p_lens"] as PackedVector4Array).size() == 4
		and (sp["p_bz"] as PackedVector3Array)[0].is_equal_approx(DisplayRig.projector_xform(_ring4(), 0).basis.z)
		and absf((sp["p_lens"] as PackedVector4Array)[0].x - 0.5 / 0.3) < 1e-5,
		"the arrays are padded to four and carry the lens (sx %.4f)" % (sp["p_lens"] as PackedVector4Array)[0].x)


func _int_after(src: String, key: String) -> int:
	var at := src.find(key)
	if at < 0:
		return -1
	return src.substr(at + key.length(), 12).strip_edges().to_int()


func _float_after(src: String, key: String) -> float:
	var at := src.find(key)
	if at < 0:
		return NAN
	return src.substr(at + key.length(), 16).get_slice(";", 0).strip_edges().to_float()


## The rig carries the globe and the blend; resolve fills and clamps them.
func _test_rig_keys() -> void:
	var r := DisplayRig.resolve({"projectors": [{"spec": _ref_spec()}]})
	var g: Dictionary = r["globe"]
	var b: Dictionary = r["blend"]
	_ok(str(g["layer"]) == "grid" and absf(float(g["spin_deg_per_s"]) - DisplayRig.DEFAULT_SPIN_DEG_PER_S) < 1e-9
		and absf(float(b["ramp"]) - 0.15) < 1e-9 and absf(float(b["graze_cos"]) - 0.15) < 1e-9, "a rig with no globe or blend gets the defaults")
	var odd := DisplayRig.resolve({"projectors": [{"spec": _ref_spec()}], "globe": {"layer": "zzz", "spin_deg_per_s": 99999.0},
			"blend": {"ramp": -3.0, "graze_cos": 7.0}})
	_ok(str((odd["globe"] as Dictionary)["layer"]) == "grid" and float((odd["globe"] as Dictionary)["spin_deg_per_s"]) == DisplayRig.MAX_SPIN_DEG_PER_S
		and float((odd["blend"] as Dictionary)["ramp"]) == 0.01 and float((odd["blend"] as Dictionary)["graze_cos"]) == 0.85, "odd values are clamped")
	var kept := DisplayRig.resolve({"projectors": [{"spec": _ref_spec()}], "globe": {"layer": "pvout", "spin_deg_per_s": -4.0}, "blend": {"ramp": 0.3}})
	_ok(str((kept["globe"] as Dictionary)["layer"]) == "pvout" and float((kept["globe"] as Dictionary)["spin_deg_per_s"]) == -4.0
		and float((kept["blend"] as Dictionary)["ramp"]) == 0.3 and DisplayRig.key_of(kept) == DisplayRig.key_of(DisplayRig.resolve(kept)),
		"a saved layer, spin and ramp are kept, and resolving twice changes nothing")


## Printed, not checked.
func _timings() -> void:
	var rig := _tetra()
	var ed := DisplayWarp.image_data(DisplayWarp.test_equirect(256, 128))
	var t0 := Time.get_ticks_usec()
	DisplayWarp.frame_image(rig, 0, ed, 384, 216, 10.0)
	var t1 := Time.get_ticks_usec()
	print("  frame_image 384x216 (4 projectors): %.0f ms" % (float(t1 - t0) / 1000.0))
