extends SceneTree

## Offline selftest for the sun rays (F-047 slice 4): the polar map, the strength rule, when it is drawn
## again, and the files that must agree (nothing headless compiles a shader, so they are read as text).
##
## Run: Godot.exe.exe --headless --path . --script core/env/sky_ray_selftest.gd   (after --import once)

const EXPECTED_CHECKS := 40

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	_test_map()
	_test_strength()
	_test_redraw()
	_test_files()
	_check("expected check count", _checks == EXPECTED_CHECKS, "ran %d" % _checks)
	print("sky ray selftest: %d checks, %d failure(s) -> %s" % [_checks, _fails, "PASS" if _fails == 0 else "FAIL"])
	quit(1 if _fails > 0 else 0)


func _sun(alt: float, az: float) -> Vector3:
	var a := deg_to_rad(alt)
	var z := deg_to_rad(az)
	return Vector3(sin(z) * cos(a), sin(a), -cos(z) * cos(a))


func _test_map() -> void:
	for s in [_sun(2.0, 240.0), _sun(-3.0, 90.0), _sun(25.0, 10.0)]:
		var worst := 0.0
		for i in 12:
			for j in range(1, 8):
				var uv := Vector2((i + 0.3) / 12.0, j / 8.0)
				var back := SkyRayMath.uv_of(SkyRayMath.dir_of(uv, s), s)
				worst = maxf(worst, uv.distance_to(back))
		_check("map -> direction -> map", worst < 2e-3, "%.5f" % worst)
		var up := SkyRayMath.dir_of(Vector2(0.0, 0.1), s)
		_check("angle 0 is straight up from the sun", up.y > s.y and absf(up.cross(s).y) < 1e-3)
		_check("y 1 is MAX_DEG out", absf(rad_to_deg(SkyRayMath.dir_of(Vector2(0.4, 1.0), s).angle_to(s)) - SkyRayMath.MAX_DEG) < 0.01)
	# A cloud's shadow is further out on the SAME spoke: moving away from the sun keeps the angle.
	var sun := _sun(4.0, 250.0)
	var cloud := SkyRayMath.dir_of(Vector2(0.07, 0.2), sun)
	var behind := (cloud * 1.0 + (cloud - sun) * 0.8).normalized()
	_check("the line from the sun through a cloud stays on its spoke", absf(SkyRayMath.uv_of(behind, sun).x - 0.07) < 0.002)
	_check("and goes further out", SkyRayMath.uv_of(behind, sun).y > 0.25)


func _test_strength() -> void:
	var f := func(alt: float, d := 2, clear := false, h := 0.5, amt := 1.0) -> float: return SkyRayMath.strength(alt, d, clear, h, amt)
	_check("a low sun has rays", f.call(1.0) > 0.5)
	_check("still some in mid afternoon", f.call(12.0) > 0.15 and f.call(12.0) < f.call(2.0))
	_check("none with a high sun", f.call(40.0) == 0.0)
	_check("a little after sunset, then none", f.call(-3.0) > 0.0 and f.call(-6.0) == 0.0)
	_check("none on the flat sky", f.call(2.0, 0) == 0.0)
	_check("none under the clear-sky override", f.call(2.0, 2, true) == 0.0)
	_check("the player's 0 is none, 2 is twice", f.call(2.0, 2, false, 0.5, 0.0) == 0.0 and is_equal_approx(f.call(2.0, 2, false, 0.5, 2.0), 2.0 * f.call(2.0)))
	_check("damp air shows them better", f.call(2.0, 2, false, 1.0) > f.call(2.0, 2, false, 0.0))
	_check("junk is none", f.call(NAN) == 0.0 and f.call(2.0, 2, false, 0.5, NAN) == 0.0 and is_finite(f.call(2.0, 2, false, NAN)))
	var last := 0.0
	var step := 0.0
	for i in 600:
		var v: float = f.call(-8.0 + i * 0.1)
		step = maxf(step, absf(v - last))
		last = v
	_check("it comes and goes smoothly", step < 0.06, "%.3f" % step)


func _test_redraw() -> void:
	var deck := CloudDeck.to_uniforms(CloudDeck.preset("fair_cu"), 0.0)
	var z := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	var a := {"t": 10.0, "sun": _sun(3.0, 250.0), "cam": Vector3.ZERO, "drift": z, "deck": deck}
	var b := a.duplicate()
	b["t"] = 11.0
	_check("nothing drawn yet = draw", SkyRayMath.needs_update({}, a))
	_check("nothing moved = rest", not SkyRayMath.needs_update(a, b))
	for ch in [["sun", _sun(3.4, 250.0)], ["cam", Vector3(20, 0, 0)], ["drift", PackedVector2Array([Vector2(12, 0), Vector2.ZERO, Vector2.ZERO])],
			["deck", CloudDeck.to_uniforms(CloudDeck.preset("ac"), 0.0)]]:
		var c := b.duplicate()
		c[ch[0]] = ch[1]
		_check("the %s moved = draw" % ch[0], SkyRayMath.needs_update(a, c))
		c["t"] = 10.01
		_check("but never sooner than the period (%s)" % ch[0], not SkyRayMath.needs_update(a, c))
	_check("cumulus throws rays, cirrus and a clear sky do not", SkyRays.has_cloud(deck)
		and not SkyRays.has_cloud(CloudDeck.to_uniforms(CloudDeck.preset("ci"), 0.0)) and not SkyRays.has_cloud({}))


func _test_files() -> void:
	var t := func(p: String) -> String: return FileAccess.get_file_as_string("res://" + p)
	var polar: String = t.call("core/env/sky_ray_polar.gdshaderinc")
	var mp: String = t.call("core/env/sky_ray_map.gdshader")
	var cv: String = t.call("core/env/sky_ray_cover.gdshader")
	var sky: String = t.call("core/env/sky.gdshader")
	_check("the map's reach is one number in three files", polar.contains("SRY_MAX_DEG = %.1f;" % SkyRayMath.MAX_DEG)
		and mp.contains("SRM_MAX_DEG = %.1f;" % SkyRayMath.MAX_DEG))
	_check("the sky and the cover pass share the map", sky.contains("sky_ray_polar.gdshaderinc") and cv.contains("sky_ray_polar.gdshaderinc"))
	_check("the cover pass draws the sky's own clouds", cv.contains("cloud_layer_alpha(") and cv.contains("sky_clouds_cover.gdshaderinc"))
	_check("the sky reads the rays once, off the old sky and the light on the ground", sky.count("textureLod( sky_ray_tex") == 1
		and sky.find("if( cloud_detail >= 1 && !AT_CUBEMAP_PASS )") < sky.find("textureLod( sky_ray_tex"))
	var pg: String = t.call("project.godot")
	_check("the two globals are declared, at rest", pg.contains("sky_ray_tex={") and pg.contains("\"value\": Vector4(0, 1, 0, 0)"))
	_check("Main makes the node", str(t.call("scenes/maps/main.gd")).contains("SkyRays.new()"))
	_check("the setting is saved", str(t.call("scenes/ui/sim_settings_controller.gd")).contains("\"sun_ray_strength\""))
	_check("a video draws them from its own camera", str(t.call("core/climelapse/climelapse_sky_director.gd")).count("\"SkyRays\"") == 2)
