extends SceneTree

## Offline selftest for "wind you can see" (F-048 slice 4): VegWindLook's lean,
## gust field and debris rules, their shader mirror, and the hazard look floor.
##
## Run: Godot.exe.exe --headless --path . --script vegetation/veg_wind_look_selftest.gd
##      (--import first: VegWindLook is a class_name)
##
## Nothing headless compiles a shader, so the shader side is checked as TEXT:
## the mirrored constants, who includes what, and the rules a shader must keep
## (no instance uniforms, no speed x TIME, the bake's neutral = no lean).
## No autoload is named here (the --script rule).

const EXPECTED_CHECKS := 157

const INC := "res://vegetation/veg_wind_look.gdshaderinc"
const WIND_INC := "res://vegetation/wind_vertex.gdshaderinc"
const VEG_SHADERS := [
	"res://vegetation/bark.gdshader", "res://vegetation/foliage.gdshader",
	"res://vegetation/leaf_canopy.gdshader", "res://vegetation/grass.gdshader",
]
const IMPOSTOR := "res://vegetation/veg_impostor.gdshader"
const DEBRIS_SHADER := "res://vegetation/veg_wind_debris.gdshader"

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _near(a: float, b: float, eps: float = 1e-5) -> bool:
	return is_finite(a) and is_finite(b) and absf(a - b) <= eps


func _initialize() -> void:
	_test_mirror_constants()
	_test_shader_text()
	_test_calm_is_today()
	_test_lean_curve()
	_test_bend_shape()
	_test_bark_and_foliage_agree()
	_test_world_frame()
	_test_gust_field()
	_test_gust_drift()
	_test_sheen()
	_test_baker_neutral()
	_test_hazard_floor()
	_test_debris()
	_test_debris_shapes()
	_test_cull_margin()
	_test_readers()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a test function aborted?)"
			% [_checks, EXPECTED_CHECKS])
	if _fails == 0:
		print("VEG WIND LOOK SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("VEG WIND LOOK SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path)


## "const float NAME = 1.5;" -> 1.5 (NAN when missing).
func _shader_float(text: String, name: String) -> float:
	var re := RegEx.new()
	re.compile("const\\s+float\\s+%s\\s*=\\s*([-0-9.eE]+)\\s*;" % name)
	var m := re.search(text)
	return float(m.get_string(1)) if m != null else NAN


func _shader_vec3(text: String, name: String) -> Vector3:
	var num := "\\s*([-0-9.eE]+)\\s*"
	var re := RegEx.new()
	re.compile("const\\s+vec3\\s+%s\\s*=\\s*vec3\\(%s,%s,%s\\)\\s*;" % [name, num, num, num])
	var m := re.search(text)
	if m == null:
		return Vector3(NAN, NAN, NAN)
	return Vector3(float(m.get_string(1)), float(m.get_string(2)), float(m.get_string(3)))


func _test_mirror_constants() -> void:
	var t := _read(INC)
	_check("include found", not t.is_empty())
	var pairs := {
		"VWL_LEAN_CALM_MS": VegWindLook.LEAN_CALM_MS,
		"VWL_LEAN_REF_MS": VegWindLook.LEAN_REF_MS,
		"VWL_LEAN_MAX_RAD": VegWindLook.LEAN_MAX_RAD,
		"VWL_LEAN_H0_M": VegWindLook.LEAN_H0_M,
		"VWL_GRASS_LEAN_MAX_RAD": VegWindLook.GRASS_LEAN_MAX_RAD,
		"VWL_GRASS_LEAN_H0_M": VegWindLook.GRASS_LEAN_H0_M,
		"VWL_STRENGTH_GATE": VegWindLook.STRENGTH_GATE,
		"VWL_GUST_PERIOD_M": VegWindLook.GUST_PERIOD_M,
		"VWL_GUST_KA": VegWindLook.GUST_KA,
		"VWL_GUST_KB": VegWindLook.GUST_KB,
		"VWL_GUST_CROSS_M": VegWindLook.GUST_CROSS_M,
		"VWL_GUST_BEND_A": VegWindLook.GUST_BEND_A,
		"VWL_GUST_BEND_B": VegWindLook.GUST_BEND_B,
		"VWL_GUST_B_SHARE": VegWindLook.GUST_B_SHARE,
		"VWL_GUST_GAIN": VegWindLook.GUST_GAIN,
		"VWL_SHEEN_GUST_FULL": VegWindLook.SHEEN_GUST_FULL,
		"VWL_SHEEN_CONIFER": VegWindLook.SHEEN_CONIFER,
		"VWL_SHEEN_BROADLEAF": VegWindLook.SHEEN_BROADLEAF,
		"VWL_SHEEN_SHRUB": VegWindLook.SHEEN_SHRUB,
		"VWL_SHEEN_GRASS": VegWindLook.SHEEN_GRASS,
		"VWL_SHEEN_GAIN": VegWindLook.SHEEN_GAIN,
		"VWL_GUST_FROM_MS": VegWindLook.GUST_FROM_MS,
		"VWL_GUST_FULL_MS": VegWindLook.GUST_FULL_MS,
		"VWL_GUST_LULL": VegWindLook.GUST_LULL,
	}
	for k: String in pairs:
		var got := _shader_float(t, k)
		_check("mirror %s" % k, _near(got, float(pairs[k]), 1e-7), "%s vs %s" % [got, pairs[k]])
	_check("mirror the sheen's pale tint",
		_shader_vec3(t, "VWL_SHEEN_PALE").is_equal_approx(VegWindLook.SHEEN_PALE))
	# Whole numbers of waves in a period: the field repeats every GUST_PERIOD_M
	# along the wind, which is what lets the drift be wrapped.
	_check("gust waves are whole numbers to a period",
		VegWindLook.GUST_KA == roundf(VegWindLook.GUST_KA)
		and VegWindLook.GUST_KB == roundf(VegWindLook.GUST_KB)
		and VegWindLook.GUST_KA != VegWindLook.GUST_KB)
	_check("the field's two waves cannot clip it flat",
		(1.0 + VegWindLook.GUST_B_SHARE) * VegWindLook.GUST_GAIN > 0.5
		and VegWindLook.GUST_GAIN < 0.5)


func _test_shader_text() -> void:
	var inc := _read(INC)
	var wind := _read(WIND_INC)
	var imp := _read(IMPOSTOR)
	var proj := _read("res://project.godot")
	_check("drift is a GLOBAL uniform", inc.contains("global uniform vec2 veg_gust_drift;"))
	_check("project.godot declares veg_gust_drift",
		proj.contains("veg_gust_drift={") and proj.contains("\"type\": \"vec2\""))
	_check("wind include includes the look", wind.contains("#include \"%s\"" % INC))
	_check("impostor includes the look", imp.contains("#include \"%s\"" % INC))
	_check("impostor leans by the shared rule",
		imp.contains("vwl_lean_world(") and imp.contains("vwl_gust("))
	_check("impostor reads the gust at the instance origin, as the near mesh does",
		imp.contains("vwl_gust(wind_speed_ms, gust_intensity, MODEL_MATRIX[3].xz, w2)")
		and wind.contains("vwl_gust(wind_speed_ms, gust_intensity, inst_pos.xz, wind_world)"))
	# A parameter or local named like a uniform of the including shader is a shader compile error
	# ("Redefinition of ..."), which nothing headless sees.
	# Checked for every shader that takes the include, the wind include's own
	# locals, and the debris shader (which keeps to a debris_ prefix).
	var re_u := RegEx.create_from_string("(?m)^\\s*(?:global\\s+|instance\\s+)?(?:uniform|varying|const)\\s+\\w+\\s+(\\w+)")
	var re_v := RegEx.create_from_string("\\b(?:float|int|bool|vec2|vec3|vec4|mat3|mat4)\\s+(\\w+)")
	var re_decl := RegEx.create_from_string("(?m)^\\s*(?:global\\s+|instance\\s+)?(?:uniform|varying|const)\\b.*$")
	var clash: Array = []
	var seen := 0
	for path: String in VEG_SHADERS + [IMPOSTOR]:
		var src := _read(path)
		var names := {}
		for m in re_u.search_all(src + "\n" + wind):
			names[m.get_string(1)] = true
		seen += names.size()
		# Locals and parameters: the look include, the wind include and the
		# shader itself, with the declarations themselves taken out.
		var bodies := inc
		if path != IMPOSTOR:
			bodies += "\n" + wind
		bodies += "\n" + src
		bodies = re_decl.sub(bodies, "", true)
		for m in re_v.search_all(bodies):
			if names.has(m.get_string(1)) and not clash.has(path.get_file() + ":" + m.get_string(1)):
				clash.append(path.get_file() + ":" + m.get_string(1))
	_check("no local or parameter is named like a uniform of its shader",
		seen > 60 and clash.is_empty(), str(clash))
	var deb_sh := _read(DEBRIS_SHADER)
	var loose: Array = []
	for m in re_v.search_all(deb_sh):
		var nm := m.get_string(1)
		if not nm.begins_with("debris_") and nm != "water_sky_zenith":
			loose.append(nm)
	_check("every name in the debris shader starts with debris_", not deb_sh.is_empty() and loose.is_empty(), str(loose))
	_check("the debris shader draws cut-out shapes with a floor on their light",
		deb_sh.contains("ALPHA_SCISSOR_THRESHOLD") and deb_sh.contains("debris_light_floor")
		and deb_sh.contains("global uniform vec4 water_sky_zenith;") and not deb_sh.contains("43758")
		and not deb_sh.contains("instance uniform") and not deb_sh.contains("TIME"))
	_check("the debris tumbles, fades near the eye and stretches in a storm",
		deb_sh.contains("debris_turn(") and deb_sh.contains("smoothstep(debris_near_m, debris_near_full_m, debris_dist)")
		and deb_sh.contains("debris_stretch"))
	var sheen_ok := wind.contains("out float sheen_out") \
			and wind.contains("sheen_out = gust_here.y * look_gate * vwl_sheen_amount(wind_profile);") \
			and imp.contains("v_wind_sheen = gust_here.y * look_gate")
	for path: String in ["foliage", "leaf_canopy", "grass", "veg_impostor"]:
		var src := _read("res://vegetation/%s.gdshader" % path)
		sheen_ok = sheen_ok and src.contains("varying float v_wind_sheen;") and src.contains("vwl_sheen_lift(albedo, v_wind_sheen)")
	_check("foliage, leaf canopy, grass and the far card carry the sheen", sheen_ok)
	_check("bark takes no sheen", not _read("res://vegetation/bark.gdshader").contains("vwl_sheen_lift"))
	_check("near lean is by height in metres, not top_mask",
		wind.contains("vwl_lean_world(height_m, theta, lean_h0, wind_world)")
		and wind.contains("float height_m = vertex.y * length(model3[1]);"))
	_check("near lean is turned into the instance frame",
		wind.contains("vertex += vwl_to_local(model3, lean);"))
	_check("wind_strength 0 gates gust and lean",
		wind.contains("float look_gate = clamp(wind_strength / VWL_STRENGTH_GATE, 0.0, 1.0);")
		and wind.contains("if (look_gate > 0.0 && local_ms > VWL_LEAN_CALM_MS)"))
	var callers := true
	# At the start of a line: comments may say the words.
	var decl := "\ninstance uniform"
	var no_instance := not inc.contains(decl) and not wind.contains(decl) \
			and not imp.contains(decl)
	for p: String in VEG_SHADERS:
		var s := _read(p)
		callers = callers and s.contains(
			"apply_vegetation_wind(VERTEX, inst_pos, mat3(MODEL_MATRIX), top_mask, vert_phase, wind_sheen)")
		no_instance = no_instance and not s.contains(decl)
	_check("every wind shader passes its model matrix", callers)
	_check("no instance uniform in a vegetation shader", no_instance)
	_check("the gust never rides speed x TIME",
		not inc.contains("TIME") and not wind.contains("wind_speed_ms * TIME")
		and not wind.contains("TIME * wind_speed_ms"))
	_check("no sine hash in the look include", not inc.contains("43758"))


func _test_calm_is_today() -> void:
	var exact := true
	for v in [0.0, 1.0, 1.5, 2.0, 3.0]:
		exact = exact and VegWindLook.lean_rad(float(v)) == 0.0
	_check("no lean up to the calm speed", exact)
	_check("NaN wind leans nothing", VegWindLook.lean_rad(NAN) == 0.0)
	# 8 m/s (a fresh breeze): under 2 degrees, about a metre at the top of a 40 m tree.
	var l8 := VegWindLook.lean_rad(8.0)
	_check("8 m/s leans under 2 degrees", l8 > 0.0 and l8 < deg_to_rad(2.0), "%.4f" % l8)
	_check("8 m/s moves a 40 m top about a metre",
		VegWindLook.lean_offset_m(40.0, l8) < 1.3)
	_check("no gust field under GUST_FROM", VegWindLook.gust_weight(5.99) == 0.0
		and VegWindLook.gust_weight(2.0) == 0.0)
	var same := true
	for i in 20:
		var xz := Vector2(i * 37.0, -i * 91.0)
		same = same and VegWindLook.gust_at(5.0, 0.8, xz, Vector2(13, 0), Vector2(1, 0)) == Vector2(5.0, 0.0)
	_check("ordinary wind is the mean everywhere, with no sheen", same)
	_check("no gusts = the mean and no sheen",
		VegWindLook.gust_at(25.0, 0.0, Vector2(5, 5), Vector2.ZERO, Vector2(1, 0)) == Vector2(25.0, 0.0))
	_check("calm adds nothing to a vertex", VegWindLook.lean_local(Vector3(1, 20, 2),
		Basis.IDENTITY, Vector2.ZERO, 2.0, 0.5, Vector2(0, 1), Vector2.ZERO, 0.03) == Vector3.ZERO)


func _test_lean_curve() -> void:
	var mono := true
	var bounded := true
	var prev := -1.0
	for i in 161:
		var v := i * 0.5
		var l := VegWindLook.lean_rad(v)
		mono = mono and l >= prev
		bounded = bounded and l >= 0.0 and l < VegWindLook.LEAN_MAX_RAD
		prev = l
	_check("lean never falls as the wind rises", mono)
	_check("lean stays under its largest angle", bounded)
	_check("a hurricane does not lay a trunk flat", VegWindLook.lean_rad(500.0) < deg_to_rad(32.0))
	var l20 := rad_to_deg(VegWindLook.lean_rad(20.0))
	var l32 := rad_to_deg(VegWindLook.lean_rad(32.0))
	_check("20 m/s leans 10 to 16 degrees", l20 > 10.0 and l20 < 16.0, "%.1f" % l20)
	_check("32 m/s leans 18 to 24 degrees", l32 > 18.0 and l32 < 24.0, "%.1f" % l32)
	_check("grass lies over further than a trunk",
		VegWindLook.lean_rad(25.0, VegWindLook.GRASS_LEAN_MAX_RAD) > VegWindLook.lean_rad(25.0))
	# Continuous at the calm speed: no step when the wind passes 3 m/s.
	_check("no step at the calm speed",
		VegWindLook.lean_rad(VegWindLook.LEAN_CALM_MS + 0.01) < 1e-5)


func _test_bend_shape() -> void:
	var th := 0.4
	_check("base stays put", VegWindLook.lean_offset_m(0.0, th) == 0.0
		and VegWindLook.lean_world(0.0, th, VegWindLook.LEAN_H0_M, Vector2(1, 0)) == Vector3.ZERO)
	_check("below the base stays put",
		VegWindLook.lean_world(-0.5, th, VegWindLook.LEAN_H0_M, Vector2(1, 0)).is_equal_approx(Vector3.ZERO))
	var mono := true
	var slope_ok := true
	var prev := 0.0
	for i in range(1, 401):
		var h := i * 0.1
		var d := VegWindLook.lean_offset_m(h, th)
		mono = mono and d > prev
		slope_ok = slope_ok and (d - prev) / 0.1 <= th + 1e-6
		prev = d
	_check("offset grows with height", mono)
	_check("the trunk's slope never exceeds the lean angle", slope_ok)
	# No kink at the base: the slope starts at zero.
	_check("upright at the base", VegWindLook.lean_offset_m(0.01, th) / 0.01 < 0.001)
	# Length: a 40 m trunk bent by a strong gale stays 40 m within 1.5 %.
	var length := 0.0
	var p0 := Vector2.ZERO
	for i in range(1, 401):
		var h := i * 0.1
		var d := VegWindLook.lean_offset_m(h, th)
		var p := Vector2(d, h - VegWindLook.lean_drop_m(h, d))
		length += p.distance_to(p0)
		p0 = p
	_check("a bent trunk keeps its length", absf(length - 40.0) < 0.6, "%.2f m" % length)
	var stretched := Vector2(VegWindLook.lean_offset_m(40.0, th), 40.0).length()
	_check("without the drop it would stretch", stretched > 41.5, "%.2f" % stretched)
	var w := VegWindLook.lean_world(30.0, th, VegWindLook.LEAN_H0_M, Vector2(0.6, 0.8))
	_check("lean goes downwind and down", w.x > 0.0 and w.z > 0.0 and w.y < 0.0
		and _near(w.x / w.z, 0.75, 1e-4))


func _test_bark_and_foliage_agree() -> void:
	# Bark's wind_strength is 0.3 x the foliage's and its top_mask is another
	# thing altogether: neither may enter the lean.
	var b := Basis(Vector3.UP, 1.1).scaled(Vector3.ONE * 1.3)
	var drift := Vector2(40, 90)
	var ok := true
	for hh in [0.5, 4.0, 12.0, 27.0]:
		var v := Vector3(0.3, float(hh), -0.2)
		var fol := VegWindLook.lean_local(v, b, Vector2(100, 50), 24.0, 0.4, Vector2(1, 0), drift, 0.03)
		var bark := VegWindLook.lean_local(v, b, Vector2(100, 50), 24.0, 0.4, Vector2(1, 0), drift, 0.009)
		ok = ok and fol == bark and fol.length() > 0.0
	_check("bark and foliage lean alike at every height", ok)
	var lo := VegWindLook.lean_local(Vector3(0, 10, 0), b, Vector2.ZERO, 24.0, 0.0,
		Vector2(1, 0), drift, 0.0006)
	var hi := VegWindLook.lean_local(Vector3(0, 10, 0), b, Vector2.ZERO, 24.0, 0.0,
		Vector2(1, 0), drift, 0.12)
	_check("the player's Wind slider does not change the lean", lo == hi)
	# The lean depends on height only: two points at one height, anywhere in
	# the crown, move by the same amount.
	var a1 := VegWindLook.lean_local(Vector3(3, 15, -2), b, Vector2.ZERO, 24.0, 0.0, Vector2(1, 0), drift, 0.03)
	var a2 := VegWindLook.lean_local(Vector3(-4, 15, 5), b, Vector2.ZERO, 24.0, 0.0, Vector2(1, 0), drift, 0.03)
	_check("one height, one offset", a1 == a2)
	var g := VegWindLook.lean_local(Vector3(0, 0.4, 0), Basis.IDENTITY, Vector2.ZERO, 24.0, 0.0,
		Vector2(1, 0), drift, 0.04, true)
	var t := VegWindLook.lean_local(Vector3(0, 0.4, 0), Basis.IDENTITY, Vector2.ZERO, 24.0, 0.0,
		Vector2(1, 0), drift, 0.04, false)
	_check("grass bends at its own height", g.x > t.x * 5.0 and g.x > 0.05 and g.x < 0.4,
		"%.3f vs %.3f" % [g.x, t.x])


func _test_world_frame() -> void:
	# Every instance has its own yaw and scale; the WORLD lean must not care.
	var wind := Vector2(0.8, -0.6)
	var drift := Vector2(11, 300)
	var ref := Vector3.ZERO
	var same := true
	var first := true
	for yaw in [0.0, 0.7, 1.5708, 2.9, 4.4, 6.0]:
		for sc in [0.6, 1.0, 1.7]:
			var b := Basis(Vector3.UP, float(yaw)).scaled(Vector3.ONE * float(sc))
			# A point 18 m above the base in the WORLD, whatever the scale.
			var v := Vector3(0.0, 18.0 / float(sc), 0.0)
			var world := b * VegWindLook.lean_local(v, b, Vector2(5, 5), 26.0, 0.3, wind, drift, 0.03)
			if first:
				ref = world
				first = false
			same = same and world.distance_to(ref) < 1e-4
	_check("the same world lean whatever the yaw and scale", same)
	var flat := Vector2(ref.x, ref.z)
	_check("it points downwind", flat.length() > 1.0 and flat.normalized().dot(wind) > 0.99999)
	# A stretched instance (taller than wide) too.
	var bs := Basis(Vector3.UP, 0.9) * Basis.from_scale(Vector3(1.0, 1.4, 1.0))
	var ws := bs * VegWindLook.lean_local(Vector3(0, 18.0 / 1.4, 0), bs, Vector2(5, 5), 26.0, 0.3, wind, drift, 0.03)
	_check("non-uniform scale: still the same world lean", ws.distance_to(ref) < 1e-4)
	var l := VegWindLook.to_local(Basis(Vector3.UP, 1.2), Vector3(1, 0, 0))
	_check("to_local undoes the basis", (Basis(Vector3.UP, 1.2) * l).is_equal_approx(Vector3(1, 0, 0)))


func _test_gust_field() -> void:
	var east := Vector2(1, 0)
	var lo := 1.0
	var hi := 0.0
	var sum := 0.0
	var n := 0
	for i in 72:
		for j in 60:
			var f := VegWindLook.gust_field(Vector2(i * 5.0, j * 5.0), Vector2.ZERO, east)
			lo = minf(lo, f)
			hi = maxf(hi, f)
			sum += f
			n += 1
	_check("field stays in 0..1", lo >= 0.0 and hi <= 1.0)
	_check("field has gusts and lulls", lo < 0.02 and hi > 0.98)
	_check("field averages near a half", absf(sum / n - 0.5) < 0.04, "%.3f" % (sum / n))
	var p := VegWindLook.GUST_PERIOD_M
	var per := true
	for i in 12:
		var xz := Vector2(i * 53.0 - 200.0, i * 17.0 + 3000.0)
		var f0 := VegWindLook.gust_field(xz, Vector2(100, 0), east)
		per = per and _near(f0, VegWindLook.gust_field(xz, Vector2(100 + p, 0), east), 1e-4)
		per = per and _near(f0, VegWindLook.gust_field(xz + east * p, Vector2(100, 0), east), 1e-4)
	_check("field repeats every period along the wind (the drift can wrap)", per)
	# The field is carried: a gust is L further downwind after the drift grew by L.
	var carried := true
	for dir: Vector2 in [east, Vector2(0.6, 0.8), Vector2(-0.8, 0.6), Vector2(0, -1)]:
		for i in 10:
			var xz := Vector2(i * 41.0, -i * 77.0)
			var l := 13.0 * float(i)
			carried = carried and _near(VegWindLook.gust_field(xz, Vector2.ZERO, dir),
				VegWindLook.gust_field(xz + dir * l, Vector2(l, 0), dir), 1e-4)
	_check("the field travels downwind with its drift, whatever the wind's bearing", carried)
	# Fronts lie ACROSS the wind: over 20 m the field changes far more along the
	# wind than across it.
	var along := 0.0
	var across := 0.0
	for i in 40:
		for j in 40:
			var xz := Vector2(i * 9.0, j * 9.0)
			var f := VegWindLook.gust_field(xz, Vector2.ZERO, east)
			along += absf(VegWindLook.gust_field(xz + Vector2(20, 0), Vector2.ZERO, east) - f)
			across += absf(VegWindLook.gust_field(xz + Vector2(0, 20), Vector2.ZERO, east) - f)
	_check("gust fronts lie across the wind", along > across * 2.5, "%.1f vs %.1f" % [along, across])
	_check("a front is broken along its length", across > along * 0.05)
	# Another wind bearing turns the whole pattern with it.
	var turned := true
	var north := Vector2(0, 1)
	for i in 20:
		var xz := Vector2(i * 23.0, i * 7.0 - 60.0)
		# East wind at (x, z) = north wind at (-z, x): the pattern turned a quarter.
		turned = turned and _near(VegWindLook.gust_field(xz, Vector2(40, 0), east),
			VegWindLook.gust_field(Vector2(-xz.y, xz.x), Vector2(40, 0), north), 1e-4)
	_check("the fronts turn with the wind", turned)
	_check("no wind direction: a default, never NaN",
		is_finite(VegWindLook.gust_field(Vector2(3, 4), Vector2.ZERO, Vector2.ZERO)))
	var v := VegWindLook.local_speed(20.0, 0.4, Vector2(1, 2), Vector2.ZERO, east)
	_check("local wind lies between the lull and the gust", v >= 20.0 * (1.0 - 0.4 * 0.5) - 1e-4
		and v <= 28.0 + 1e-4)
	var vmax := 0.0
	var vmin := 1e9
	for i in 400:
		var s := VegWindLook.local_speed(20.0, 0.4, Vector2(i * 7.0, i * 3.0), Vector2.ZERO, east)
		vmax = maxf(vmax, s)
		vmin = minf(vmin, s)
	_check("a gust reaches the gust speed", _near(vmax, 28.0, 0.2), "%.2f" % vmax)
	_check("a lull falls under the mean", vmin < 17.0, "%.2f" % vmin)


func _test_gust_drift() -> void:
	var d := Vector2.ZERO
	var dir := Vector2(0.6, 0.8)
	var dt := 1.0 / 60.0
	# 5 m/s for a while, then 30 m/s at once: each frame moves speed x dt and
	# nothing more. (speed x TIME would move it by 25 x elapsed in one frame.)
	var worst := 0.0
	var prev := d
	for i in 240:
		var sp := 5.0 if i < 120 else 30.0
		d = VegWindLook.step_drift(d, dir, sp, dt)
		var step := absf(d.x - prev.x)
		step = minf(step, absf(step - VegWindLook.GUST_PERIOD_M))
		worst = maxf(worst, absf(step - sp * VegWindLook.GUST_TRAVEL * dt))
		prev = d
	_check("a speed change never jumps the field", worst < 1e-3, "%.5f" % worst)
	var one := VegWindLook.step_drift(Vector2.ZERO, dir, 20.0, 1.0)
	_check("it travels along the wind at about the wind's speed",
		_near(one.x, 20.0 * VegWindLook.GUST_TRAVEL, 1e-3) and one.y == 0.0
		and VegWindLook.GUST_TRAVEL >= 0.6 and VegWindLook.GUST_TRAVEL <= 1.0)
	_check("a paused world (dt 0) holds it", VegWindLook.step_drift(Vector2(7, 0), dir, 30.0, 0.0) == Vector2(7, 0))
	_check("NaN speed holds it", VegWindLook.step_drift(Vector2(7, 0), dir, NAN, 0.1) == Vector2(7, 0))
	_check("no direction holds it", VegWindLook.step_drift(Vector2(7, 0), Vector2.ZERO, 30.0, 0.1) == Vector2(7, 0))
	var w := Vector2.ZERO
	var inside := true
	for i in 2000:
		w = VegWindLook.step_drift(w, Vector2(-0.6, 0.8), 35.0, 0.25)
		inside = inside and w.x >= 0.0 and w.x < VegWindLook.GUST_PERIOD_M and w.y == 0.0
	_check("the drift stays wrapped", inside)
	# Wrapping is invisible: the field after a wrap equals the unwrapped one.
	var a := Vector2(350.0, 0.0)
	var b := VegWindLook.step_drift(a, Vector2(1, 0), 25.0, 1.0)
	var raw := a + Vector2(25.0 * VegWindLook.GUST_TRAVEL, 0.0)
	_check("a wrap does not move the picture", b.x < a.x and _near(
		VegWindLook.gust_field(Vector2(123, 456), b, Vector2(1, 0)),
		VegWindLook.gust_field(Vector2(123, 456), raw, Vector2(1, 0)), 1e-4))


func _test_sheen() -> void:
	var east := Vector2(1, 0)
	var none := true
	for i in 30:
		var xz := Vector2(i * 31.0, i * 13.0)
		for sp in [0.0, 2.0, 4.0, VegWindLook.GUST_FROM_MS]:
			none = none and VegWindLook.gust_at(float(sp), 0.6, xz, Vector2(9, 0), east).y == 0.0
	_check("no sheen up to the wind where gusts begin", none)
	var top := 0.0
	var low := 1.0
	var bounded := true
	for i in 600:
		var g := VegWindLook.gust_at(20.0, 0.4, Vector2(i * 3.0, i * 1.7), Vector2.ZERO, east)
		top = maxf(top, g.y)
		low = minf(low, g.y)
		bounded = bounded and g.y >= 0.0 and g.y <= 1.0
	_check("the sheen stays in 0..1", bounded)
	_check("a gust front is bright and a lull is not", top > 0.95 and low < 0.03, "%.2f %.2f" % [top, low])
	# The sheen follows the same field as the bend: more wind, more sheen.
	var together := true
	var prev_g := VegWindLook.gust_at(20.0, 0.4, Vector2.ZERO, Vector2.ZERO, east)
	for i in range(1, 200):
		var g := VegWindLook.gust_at(20.0, 0.4, Vector2(i * 1.5, 0), Vector2.ZERO, east)
		together = together and (g.x - prev_g.x) * (g.y - prev_g.y) >= -1e-9
		prev_g = g
	_check("the bright band is where the trees bend most", together)
	var weak := VegWindLook.gust_at(20.0, 0.1, Vector2(40, 0), Vector2.ZERO, east).y
	var strong := VegWindLook.gust_at(20.0, 0.4, Vector2(40, 0), Vector2.ZERO, east).y
	_check("steadier wind shows less sheen", weak < strong or strong == 0.0)
	_check("grass and broad leaves show it more than needles",
		VegWindLook.sheen_amount(3.0) > VegWindLook.sheen_amount(0.0) * 2.0
		and VegWindLook.sheen_amount(1.0) > VegWindLook.sheen_amount(0.0) * 2.0
		and VegWindLook.sheen_amount(2.0) > VegWindLook.sheen_amount(0.0))
	var c := Color(0.12, 0.2, 0.07)
	_check("no sheen leaves a colour as it was", VegWindLook.sheen_lift(c, 0.0) == c)
	var lit := VegWindLook.sheen_lift(c, VegWindLook.SHEEN_GRASS)
	var gain := lit.get_luminance() / c.get_luminance()
	_check("a full gust lifts grass by a third to two thirds", gain > 1.33 and gain < 1.75, "%.2f" % gain)
	var needle := VegWindLook.sheen_lift(c, VegWindLook.SHEEN_CONIFER).get_luminance() / c.get_luminance()
	_check("needles lift by under a quarter", needle > 1.05 and needle < 1.25, "%.2f" % needle)
	# wind_strength 0 (the bake): the shader multiplies the sheen by the same gate as the lean.
	_check("the bake's wind_strength 0 gates the sheen",
		clampf(0.0 / VegWindLook.STRENGTH_GATE, 0.0, 1.0) == 0.0)


func _test_baker_neutral() -> void:
	# The impostor bake (and any still studio) sets wind_strength 0: no lean and
	# no gust at ANY wind, so cached atlases stay valid.
	var none := true
	for sp in [0.0, 10.0, 32.0, 60.0]:
		none = none and VegWindLook.lean_local(Vector3(1, 25, 1), Basis.IDENTITY, Vector2(9, 9),
			float(sp), 1.0, Vector2(1, 0), Vector2(50, 50), 0.0) == Vector3.ZERO
	_check("wind_strength 0 = no lean at any wind", none)
	var baker := _read("res://vegetation/veg_impostor_baker.gd")
	_check("the baker's neutral look sets wind_strength 0", baker.contains("[\"wind_strength\", 0.0]"))
	# Default uniforms (a plain mesh in a studio): wind_speed_ms 2.0 is calm.
	var wind := _read(WIND_INC)
	_check("default wind speed is under the calm speed",
		wind.contains("uniform float wind_speed_ms : hint_range(0.0, 40.0) = 2.0;")
		and 2.0 < VegWindLook.LEAN_CALM_MS)
	_check("the gate is full for any real strength",
		clampf(0.03 * 0.3 / VegWindLook.STRENGTH_GATE, 0.0, 1.0) == 1.0
		and clampf(0.005 * 0.3 / VegWindLook.STRENGTH_GATE, 0.0, 1.0) == 1.0)


func _test_hazard_floor() -> void:
	var blank := HazardState.blank()
	_check("blank carries no look floor", float(blank.get("wind_look_floor_ms", -1.0)) == 0.0
		and float(blank.get("gust_look_floor_ms", -1.0)) == 0.0)
	var idn := VegWindLook.apply_look_floor(7.25, 11.5, blank)
	_check("blank is the identity, bit for bit", idn.x == 7.25 and idn.y == 11.5)
	var mt := VegWindLook.apply_look_floor(7.25, 11.5, {})
	_check("missing keys are the identity", mt.x == 7.25 and mt.y == 11.5)
	var storm: Dictionary = HazardEvaluators.state_for("damaging_winds", 1.0)
	var mult := WindMath.apply_hazard_wind(2.0, 2.4, storm)
	_check("the multiplier alone leaves a still day a breeze", mult.x < 6.0)
	var fl := VegWindLook.apply_look_floor(mult.x, mult.y, storm)
	_check("a full storm on a still day is drawn as a storm",
		_near(fl.x, HazardEvaluators.WIND_DAMAGE_FULL_MS) and _near(fl.y, HazardEvaluators.GUST_DAMAGE_FULL_MS),
		"%s" % fl)
	var big := VegWindLook.apply_look_floor(40.0, 55.0, storm)
	_check("a floor never lowers a real wind", big.x == 40.0 and big.y == 55.0)
	var prev := 0.0
	var mono := true
	for i in 21:
		var st: Dictionary = HazardEvaluators.state_for("damaging_winds", i / 20.0)
		var f := float(st.get("wind_look_floor_ms", 0.0))
		mono = mono and f >= prev
		prev = f
	_check("the floor rises with severity", mono)
	var faint: Dictionary = HazardEvaluators.state_for("damaging_winds", 0.02)
	_check("a faint event has a faint floor (it eases in)",
		float(faint.get("wind_look_floor_ms", 99.0)) < 1.5)
	var others := true
	for id in ["wildfire_smoke", "dust_storm", "heatwave"]:
		var st: Dictionary = HazardEvaluators.state_for(str(id), 1.0)
		others = others and float(st.get("wind_look_floor_ms", 0.0)) == 0.0
	_check("no other hazard sets a floor", others)
	var smoke: Dictionary = HazardEvaluators.state_for("wildfire_smoke", 0.8)
	var both := HazardState.combine(smoke, storm)
	var both2 := HazardState.combine(storm, smoke)
	_check("combine keeps the larger floor, either way round",
		_near(float(both["wind_look_floor_ms"]), HazardEvaluators.WIND_DAMAGE_FULL_MS)
		and _near(float(both2["gust_look_floor_ms"]), HazardEvaluators.GUST_DAMAGE_FULL_MS))
	_check("combine with blank changes nothing",
		float(HazardState.combine(storm, blank)["wind_look_floor_ms"]) == float(storm["wind_look_floor_ms"])
		and float(HazardState.combine(blank, blank)["wind_look_floor_ms"]) == 0.0)
	var bad := storm.duplicate()
	bad["wind_look_floor_ms"] = NAN
	bad["gust_look_floor_ms"] = INF
	var clean := HazardState.sanitize(bad)
	_check("sanitize turns a NaN floor into none",
		float(clean["wind_look_floor_ms"]) == 0.0 and float(clean["gust_look_floor_ms"]) == 0.0)
	var nanf := VegWindLook.apply_look_floor(5.0, 6.0, {"wind_look_floor_ms": NAN, "gust_look_floor_ms": -3.0})
	_check("a NaN or negative floor is the identity", nanf.x == 5.0 and nanf.y == 6.0)


func _test_debris() -> void:
	var zero := true
	for v in [0.0, 2.0, 8.0, 12.0, VegWindLook.DEBRIS_FROM_MS]:
		zero = zero and VegWindLook.debris_amount(float(v)) == 0.0
	_check("no debris up to the threshold", zero)
	_check("NaN wind = no debris", VegWindLook.debris_amount(NAN) == 0.0)
	_check("all of it in a storm", VegWindLook.debris_amount(VegWindLook.DEBRIS_FULL_MS) == 1.0
		and VegWindLook.debris_amount(60.0) == 1.0)
	var mono := true
	var prev := 0.0
	for i in 80:
		var a := VegWindLook.debris_amount(i * 0.5)
		mono = mono and a >= prev and a <= 1.0
		prev = a
	_check("debris rises with the wind", mono)
	_check("no trees, no debris", VegWindLook.debris_presence(0) == 0.0
		and VegWindLook.debris_presence(3) > 0.0 and VegWindLook.debris_presence(500) == 1.0)
	var summer := {"autumn": 0.0, "leaf_coverage": 1.0}
	var fall := {"autumn": 1.0, "leaf_coverage": 0.8}
	var winter := {"autumn": 0.0, "leaf_coverage": 0.0}
	var c_s := VegWindLook.debris_color(summer, 1.0)
	var c_f := VegWindLook.debris_color(fall, 1.0)
	var c_w := VegWindLook.debris_color(winter, 1.0)
	_check("summer leaves are green", c_s.g > c_s.r and c_s.g > c_s.b)
	_check("autumn leaves are warm", c_f.r > c_f.g and c_f.g > c_f.b)
	_check("bare trees shed brown twigs", c_w.r > c_w.g and c_w.g > c_w.b and c_w.r < 0.5)
	_check("conifer debris does not follow the leaf season",
		VegWindLook.debris_color(summer, 0.0) == VegWindLook.debris_color(fall, 0.0))
	_check("an empty season still gives a colour",
		VegWindLook.debris_color({}, 0.5).a == 1.0 and is_finite(VegWindLook.debris_color({}, 0.5).r))
	var cs: Dictionary = VegWindLook.debris_colors(summer)
	var cf: Dictionary = VegWindLook.debris_colors(fall)
	_check("the shader's three colours: leaves follow the season, needles and twigs do not",
		(cs["leaf"] as Color).g > (cs["leaf"] as Color).r and (cf["leaf"] as Color).r > (cf["leaf"] as Color).g
		and cs["needle"] == cf["needle"] and cs["twig"] == cf["twig"])


func _test_debris_shapes() -> void:
	var cells := VegWindLook.DEBRIS_CELLS
	_check("a table row for every shape", VegWindLook.DEBRIS_ASPECT.size() == cells
		and VegWindLook.DEBRIS_LEN_MIN.size() == cells and VegWindLook.DEBRIS_LEN_MAX.size() == cells)
	var real := true
	for k in cells:
		real = real and VegWindLook.DEBRIS_LEN_MIN[k] >= 0.03 and VegWindLook.DEBRIS_LEN_MAX[k] <= 0.32 \
				and VegWindLook.DEBRIS_LEN_MAX[k] >= VegWindLook.DEBRIS_LEN_MIN[k]
	_check("real sizes: leaves 4 to 9 cm, twigs longer and thin", real
		and VegWindLook.DEBRIS_LEN_MIN[0] == 0.04 and VegWindLook.DEBRIS_LEN_MAX[0] == 0.09
		and VegWindLook.DEBRIS_LEN_MIN[3] > VegWindLook.DEBRIS_LEN_MAX[0]
		and VegWindLook.DEBRIS_ASPECT[3] < VegWindLook.DEBRIS_ASPECT[0])
	# Each shape: some of its cell, not most of it (a brick fills it), and
	# clear of the cell's edge.
	var shares: Array = []
	var edge_clear := true
	for k in cells:
		var inside := 0
		for iy in 40:
			for ix in 40:
				var u := (ix + 0.5) / 20.0 - 1.0
				var v := (iy + 0.5) / 20.0 - 1.0
				if VegWindLook.debris_shape(k, u, v):
					inside += 1
					edge_clear = edge_clear and absf(u) <= 0.95 and absf(v) <= 0.95
		shares.append(inside / 1600.0)
	_check("a leaf fills about half its quad", float(shares[0]) > 0.35 and float(shares[0]) < 0.75
		and float(shares[1]) > 0.3 and float(shares[1]) < 0.75, str(shares))
	_check("a sprig and a twig are thin", float(shares[2]) > 0.05 and float(shares[2]) < 0.4
		and float(shares[3]) > 0.04 and float(shares[3]) < 0.4, str(shares))
	_check("shapes keep clear of their cell's edge", edge_clear)
	_check("the corners of a quad are empty", not VegWindLook.debris_shape(0, 0.9, 0.9)
		and not VegWindLook.debris_shape(1, -0.9, 0.9) and not VegWindLook.debris_shape(3, 0.9, -0.9))
	var img := VegWindLook.debris_atlas_image(32)
	_check("the atlas is one row of cells with mipmaps",
		img != null and img.get_width() == 32 * cells and img.get_height() == 32 and img.has_mipmaps())
	var solid := 0
	var clear := 0
	for y in 32:
		for x in 32 * cells:
			var a := img.get_pixel(x, y).a
			if a > 0.9:
				solid += 1
			elif a < 0.1:
				clear += 1
	_check("the atlas is cut-outs: both solid and empty texels",
		solid > 300 and clear > 1200, "%d solid, %d clear" % [solid, clear])
	var deb := _read("res://vegetation/veg_wind_debris.gd")
	_check("the debris node draws with the shader and the atlas",
		deb.contains("veg_wind_debris.gdshader") and deb.contains("VegWindLook.debris_atlas_image()")
		and not deb.contains("BILLBOARD_PARTICLES"))
	_check("the debris starts low, by the ground, not round the camera's height",
		deb.contains("ground_height_at") and deb.contains("base_y + EMIT_UP_M"))


func _test_cull_margin() -> void:
	var ok := true
	for top in [8.0, 20.0, 35.0, 45.0]:
		var need := VegWindLook.lean_offset_m(float(top), VegWindLook.lean_rad(32.0 * 1.4))
		ok = ok and VegWindLook.cull_margin_m(float(top)) >= need
	_check("the batch margin holds a crown bent by a 32 m/s wind's gusts", ok)
	_check("short plants need little room", VegWindLook.cull_margin_m(0.5) < 1.0)
	_check("no mesh, no margin", VegWindLook.cull_margin_for(null) == 0.0)
	var rt := _read("res://vegetation/vegetation_runtime.gd") + _read("res://vegetation/auto_vegetation_runtime.gd")
	_check("every veg batch takes the wind margin",
		rt.count("mi.extra_cull_margin = 2.0 + VegWindLook.cull_margin_for(mm)") == 4
		and not rt.contains("mi.extra_cull_margin = 2.0\n"))


## Who may read what. The look floor is for the trees and the flying leaves:
## no energy, turbine, people or sim path may read it.
func _test_readers() -> void:
	var allowed := [
		"res://core/weather/hazard_state.gd", "res://core/weather/hazard_evaluators.gd",
		"res://vegetation/veg_wind_look.gd", "res://vegetation/vegetation_wind_driver.gd",
		# The snow in the air flies in the wind the trees are drawn in (look only).
		"res://core/weather/winter_look.gd",
	]
	var offenders: Array = []
	_scan("res://", allowed, offenders)
	_check("only the trees and the drawn snow read the look floor", offenders.is_empty(), str(offenders))
	var drv := _read("res://vegetation/vegetation_wind_driver.gd")
	_check("the driver integrates the drift", drv.contains("VegWindLook.step_drift(")
		and drv.contains("global_shader_parameter_set(GUST_GLOBAL"))
	_check("the driver holds the drift while paused", drv.contains("SimFxRate.is_paused("))
	_check("the driver applies the look floor after the hazard multiplier",
		drv.find("VegWindLook.apply_look_floor(") > drv.find("WindMath.apply_hazard_wind("))
	_check("the driver has an override and a read-back",
		drv.contains("func set_override(") and drv.contains("func state() -> Dictionary"))
	var deb := _read("res://vegetation/veg_wind_debris.gd")
	_check("the debris idles without processing", deb.contains("set_process(false)")
		and deb.contains("VegWindLook.debris_amount("))
	_check("the debris names no autoload", not deb.contains("VegetationWindDriver.")
		and not deb.contains("WeatherService.") and not deb.contains("ExtremeWeather."))
	var prof_low: Dictionary = RenderProfile.veg_profile(RenderProfile.QUALITY_LOW)
	var prof_high: Dictionary = RenderProfile.veg_profile(RenderProfile.QUALITY_HIGH)
	_check("debris is off at Low and on at High",
		not bool(prof_low.get("wind_debris", true)) and bool(prof_high.get("wind_debris", false)))


func _scan(dir_path: String, allowed: Array, offenders: Array) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	var f := d.get_next()
	while f != "":
		var p := dir_path.path_join(f)
		if d.current_is_dir():
			if not f.begins_with(".") and f != "addons" and f != "plans" and f != "screenshots" \
					and f != "release" and f != "docs":
				_scan(p, allowed, offenders)
		elif f.ends_with(".gd") and not f.ends_with("_selftest.gd") and not (p in allowed) \
				and not p.begins_with("res://tools/"):
			if _read(p).contains("look_floor_ms"):
				offenders.append(p)
		f = d.get_next()
	d.list_dir_end()
