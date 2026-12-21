extends SceneTree

## Offline selftest for the LOOK of the winter and storm hazards (F-048 slice
## 1b): WinterLook's rules (snow, hail, glaze, frost, diamond dust, the drift
## layer, the storm deck, the sun ceiling), the HazardState look fields, the
## shader mirror, and who may read any of it.
##
## Run: Godot.exe.exe --headless --path . --script core/weather/winter_look_selftest.gd
##      (--import first: WinterLook is a class_name)
##
## Nothing headless compiles a shader, so the shader side is checked as TEXT:
## the mirrored constants, who includes the look, and the rules a shader must
## keep (prefixed names, no instance uniform, no TIME, no sine hash).
## No autoload is named here (the --script rule).

const EXPECTED_CHECKS := 203

const INC := "res://core/weather/winter_look.gdshaderinc"
const PARTICLE := "res://core/precip_particle.gdshader"
const SURFACE_SHADERS := [
	"res://core/terrain/terrain_detail_body.gdshaderinc",
	"res://core/terrain/building_roof.gdshader",
	"res://core/terrain/building_wall.gdshader",
	"res://vegetation/bark.gdshader",
	"res://vegetation/foliage.gdshader",
	"res://vegetation/leaf_canopy.gdshader",
	"res://vegetation/grass.gdshader",
	"res://vegetation/veg_impostor.gdshader",
]
const HAZARDS := ["blizzard", "ice_storm", "cold_snap", "hailstorm", "thunderstorm"]
const FLOAT_LOOKS := ["snow_look", "glaze_look", "frost_look", "hail_look", "drift_look",
	"snowfall_look_cmh", "rain_look_mmh", "sky_deck_cover"]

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
	_test_blank_is_identity()
	_test_profiles()
	_test_old_hazards_untouched()
	_test_combine()
	_test_surfaces()
	_test_snow()
	_test_snow_emitter()
	_test_hail()
	_test_diamond_dust()
	_test_precip_for()
	_test_drift_layer()
	_test_sun_factor()
	_test_deck()
	_test_sky_gain()
	_test_nan()
	_test_tiers()
	_test_wiring()
	_test_readers()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a test function aborted?)"
			% [_checks, EXPECTED_CHECKS])
	if _fails == 0:
		print("WINTER LOOK SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("WINTER LOOK SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path)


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


func _profile(id: String, sev: float) -> Dictionary:
	var d: Dictionary = {}
	match id:
		"blizzard": d = HazardEvaluators._profile_blizzard(sev)
		"ice_storm": d = HazardEvaluators._profile_ice_storm(sev)
		"cold_snap": d = HazardEvaluators._profile_cold_snap(sev)
		"hailstorm": d = HazardEvaluators._profile_hailstorm(sev)
		"thunderstorm": d = HazardEvaluators._profile_thunderstorm(sev)
		"wildfire_smoke": d = HazardEvaluators._profile_wildfire_smoke(sev)
		"dust_storm": d = HazardEvaluators._profile_dust_storm(sev)
		"damaging_winds": d = HazardEvaluators._profile_damaging_winds(sev)
		"heatwave": d = HazardEvaluators._profile_heatwave(sev)
		"storm_surge": d = HazardEvaluators._profile_storm_surge(sev)
	return HazardState.sanitize(d)


# --- the shader mirror ---------------------------------------------------------

func _test_mirror_constants() -> void:
	var inc := _read(INC)
	_check("the include exists", inc.length() > 500)
	var floats := {
		"WXL_SNOW_LOOK_DEPTH_M": WinterLook.SNOW_LOOK_DEPTH_M,
		"WXL_HAIL_COVER_MAX": WinterLook.HAIL_COVER_MAX,
		"WXL_HAIL_PATCH_PER_M": WinterLook.HAIL_PATCH_PER_M,
		"WXL_HAIL_PLANT_HOLD": WinterLook.HAIL_PLANT_HOLD,
		"WXL_HAIL_SPREAD": WinterLook.HAIL_SPREAD,
		"WXL_FROST_MAX": WinterLook.FROST_MAX,
		"WXL_FROST_SIDE": WinterLook.FROST_SIDE,
		"WXL_FROST_EDGE": WinterLook.FROST_EDGE,
		"WXL_FROST_GROUND_MAX": WinterLook.FROST_GROUND_MAX,
		"WXL_FROST_GROUND_LOW": WinterLook.FROST_GROUND_LOW,
		"WXL_FROST_GROUND_HIGH": WinterLook.FROST_GROUND_HIGH,
		"WXL_FROST_ROUGH": WinterLook.FROST_ROUGH,
		"WXL_GLAZE_DARKEN": WinterLook.GLAZE_DARKEN,
		"WXL_GLAZE_ROUGH": WinterLook.GLAZE_ROUGH,
		"WXL_GLAZE_SPEC": WinterLook.GLAZE_SPEC,
		"WXL_GLAZE_F0": WinterLook.GLAZE_F0,
		"WXL_GLAZE_REFLECT": WinterLook.GLAZE_REFLECT,
		"WXL_SPARKLE_FAR_M": WinterLook.SPARKLE_FAR_M,
		"WXL_SPARKLE_GAIN": WinterLook.SPARKLE_GAIN,
		"WXL_SPARKLE_CELLS_PER_M": WinterLook.SPARKLE_CELLS_PER_M,
		"WXL_SPARKLE_GROW_FROM_M": WinterLook.SPARKLE_GROW_FROM_M,
		"WXL_FILL_SIDE": WinterLook.FILL_SIDE,
	}
	var bad: Array = []
	for k: String in floats.keys():
		if not _near(_shader_float(inc, k), float(floats[k]), 1e-6):
			bad.append(k)
	_check("every float constant is mirrored", bad.is_empty(), str(bad))
	_check("hail colour mirrored", _shader_vec3(inc, "WXL_HAIL_COLOR").distance_to(WinterLook.HAIL_COLOR) < 1e-6)
	_check("frost colour mirrored", _shader_vec3(inc, "WXL_FROST_COLOR").distance_to(WinterLook.FROST_COLOR) < 1e-6)
	_check("the sky seen in glaze is mirrored",
		_shader_vec3(inc, "WXL_GLAZE_SKY").distance_to(WinterLook.GLAZE_SKY) < 1e-6)
	_check("the rules are written as the mirror says",
		inc.contains("return max( wxl_real, wx_look.x * wx_look_receive );")
		and inc.contains("return max( wxl_real_m, wx_look.x * wx_look_receive * WXL_SNOW_LOOK_DEPTH_M );")
		and inc.contains("return 0.5 - ( wxl_cover - 0.5 ) * wxl_spread;")
		and inc.contains("wxl_patch_level( wxl_k.z * WXL_HAIL_COVER_MAX, WXL_HAIL_SPREAD )")
		and inc.contains("smoothstep( wxl_lv - 0.14, wxl_lv + 0.14, wxl_n ) * 0.92")
		and inc.contains("smoothstep( 0.55, 0.9, wxl_u ) * ( wxl_kind < 0.5 ? WXL_HAIL_PLANT_HOLD : 1.0 )")
		and inc.contains("wxl_m = WXL_FROST_GROUND_MAX * wxl_k.y * wxl_k.y * wxl_k.y")
		and inc.contains("* mix( WXL_FROST_GROUND_LOW, WXL_FROST_GROUND_HIGH, smoothstep( 0.3, 0.7, wxl_n ) );")
		and inc.contains("( WXL_FROST_SIDE + ( 1.0 - WXL_FROST_SIDE ) * wxl_u )")
		and inc.contains("WXL_GLAZE_F0 + ( 1.0 - WXL_GLAZE_F0 ) * wxl_f2 * wxl_f2 * wxl_fr")
		and inc.contains("WXL_SPARKLE_CELLS_PER_M / exp2( wxl_oct )")
		and inc.contains("wxl_emit += wxl_albedo * wxl_fill * mix( WXL_FILL_SIDE, 1.0, wxl_u );"))
	_check("glaze reflects the sky and glints as LIGHT, it does not repaint the surface",
		inc.contains("wxl_albedo *= mix( 1.0, WXL_GLAZE_DARKEN, wxl_g );")
		and inc.contains("wxl_emit += WXL_GLAZE_SKY * ( wxl_refl * WXL_GLAZE_REFLECT * wxl_g * wxl_day );")
		and not inc.contains("WXL_GLAZE_SHEEN"))

func _test_shader_text() -> void:
	var inc := _read(INC)
	var proj := _read("res://project.godot")
	_check("the look is a GLOBAL uniform", inc.contains("global uniform vec4 wx_look;"))
	_check("project.godot declares wx_look as a zero vec4",
		proj.contains("wx_look={") and proj.contains("\"value\": Vector4(0, 0, 0, 0)"))
	_check("the include has a per-material opt-out, on by default",
		inc.contains("uniform float wx_look_receive : hint_range( 0.0, 1.0 ) = 1.0;"))
	_check("the soft light is a GLOBAL too, (0, 0, 0, 1) with no look",
		inc.contains("global uniform vec4 wx_light;") and proj.contains("wx_light={")
		and proj.contains("\"value\": Vector4(0, 0, 0, 1)"))
	_check("the surface rule returns before any work at zero, with no light and no cover",
		inc.contains("wxl_emit = vec3( 0.0 );\n\twxl_cover = 0.0;")
		and inc.contains("if ( wxl_k.x + wxl_k.y + wxl_k.z + wxl_fill.r + wxl_fill.g + wxl_fill.b <= 0.0005 ) {\n\t\treturn;"))
	_check("no instance uniform, TIME or sine hash in the include",
		not inc.contains("\ninstance uniform") and not inc.contains("TIME") and not inc.contains("43758"))
	# Every name the include declares starts with wxl_ / WXL_ / wx_look.
	var re_v := RegEx.create_from_string("\\b(?:float|int|bool|vec2|vec3|vec4|mat3|mat4|void)\\s+(\\w+)")
	var loose: Array = []
	for m in re_v.search_all(inc):
		var nm := m.get_string(1)
		if not (nm.begins_with("wxl_") or nm.begins_with("WXL_") or nm.begins_with("wx_look")
				or nm == "wx_light" or nm == "water_sky_zenith"):
			loose.append(nm)
	_check("every name in the include is prefixed", loose.is_empty(), str(loose))
	# A local or parameter named like a uniform of the including shader does
	# not compile ("Redefinition"), and nothing headless would see it.
	var re_u := RegEx.create_from_string("(?m)^\\s*(?:global\\s+|instance\\s+)?(?:uniform|varying|const)\\s+\\w+\\s+(\\w+)")
	var clash: Array = []
	var includes := 0
	var calls := 0
	var raised := 0
	var no_instance := true
	for path: String in SURFACE_SHADERS:
		var src := _read(path)
		if src.contains("#include \"%s\"" % INC):
			includes += 1
		if src.contains("wxl_surface("):
			calls += 1
		if src.contains("float wxl_sa = wxl_snow_amount(snow_amount);") \
				and src.contains("float wxl_sd = wxl_snow_depth(snow_depth_m);"):
			raised += 1
		no_instance = no_instance and not src.contains("\ninstance uniform")
		var names := {}
		for m in re_u.search_all(src):
			names[m.get_string(1)] = true
		for m in re_v.search_all(inc):
			if names.has(m.get_string(1)):
				clash.append(path.get_file() + ":" + m.get_string(1))
		# The names this slice added to the shader itself.
		for nm: String in ["wxl_sa", "wxl_sd", "wxl_sp", "wxl_al", "wxl_ro", "wxl_em", "wxl_cv", "wxl_hid"]:
			if names.has(nm):
				clash.append(path.get_file() + ":" + nm)
	_check("all eight surface shaders include the look", includes == SURFACE_SHADERS.size(), str(includes))
	_check("all eight apply hail, frost and glaze", calls == SURFACE_SHADERS.size(), str(calls))
	_check("all eight raise their snow cover to the look", raised == SURFACE_SHADERS.size(), str(raised))
	_check("no name of the include is a uniform of a shader that takes it", clash.is_empty(), str(clash))
	_check("no instance uniform in a surface shader", no_instance)
	var lit := 0
	for path: String in SURFACE_SHADERS:
		var src := _read(path)
		if src.contains("wxl_em, wxl_cv);") and (src.contains("+ wxl_em") or src.contains("+= wxl_em")):
			lit += 1
	_check("all eight take the look's light (the sky in the ice, glints, the closed sky's fill)",
		lit == SURFACE_SHADERS.size(), str(lit))
	var fol := _read("res://vegetation/foliage.gdshader")
	var can := _read("res://vegetation/leaf_canopy.gdshader")
	_check("a covered leaf lets no sun through (a backlit crown stayed its own colour)",
		fol.contains("BACKLIGHT *= 1.0 - max(wxl_hid, wxl_cv);") and can.contains("BACKLIGHT *= 1.0 - max(wxl_hid, wxl_cv);")
		and fol.find("BACKLIGHT *= 1.0 - max(") > fol.find("BACKLIGHT =") and can.find("BACKLIGHT *= 1.0 - max(") > can.find("BACKLIGHT ="))
	var imp := _read("res://vegetation/veg_impostor.gdshader")
	_check("the far tree cards (unshaded) take the look's share of the sun and its light",
		imp.contains("* light_mul * mix(1.0, wx_light.a, wx_look_receive) + wxl_em;"))
	_check("grass and the ground take the ground's rule, plants the plant's",
		_read("res://vegetation/grass.gdshader").contains("length(VERTEX), 1.0, albedo, grass_rough")
		and _read("res://core/terrain/terrain_detail_body.gdshaderinc").contains("length(VERTEX), 1.0, col, rough")
		and fol.contains("length(VERTEX), 0.0, albedo, snow_rough") and _read("res://vegetation/bark.gdshader").contains("length(VERTEX), 0.0, albedo, bark_rough"))
	var old_snow := 0
	for path: String in SURFACE_SHADERS:
		var src := _read(path)
		# Past its uniform line, a shader reads the snow only through the look.
		var body := src.substr(src.find("wxl_snow_amount(snow_amount)") + 30)
		if body.contains("snow_amount") or body.contains("snow_depth_m /"):
			old_snow += 1
	_check("no surface shader still reads the bare snow cover after the raise", old_snow == 0, str(old_snow))
	var pp := RegEx.create_from_string("//[^\n]*").sub(_read(PARTICLE), "", true)
	var pp_loose: Array = []
	for m in re_v.search_all(pp):
		var nm := m.get_string(1)
		if not nm.begins_with("pp_") and nm != "water_sky_zenith" and nm != "vertex" and nm != "fragment":
			pp_loose.append(nm)
	_check("every name in the particle shader starts with pp_", pp.length() > 500 and pp_loose.is_empty(), str(pp_loose))
	_check("the particle shader is lit by the day with a floor, and holds no clock",
		pp.contains("global uniform vec4 water_sky_zenith;") and pp.contains("pp_light_floor")
		and not pp.contains("TIME") and not pp.contains("43758") and not pp.contains("instance uniform"))
	_check("a flake is streaked along its own velocity and fades near the eye",
		pp.contains("MODEL_MATRIX[1].xyz") and pp.contains("smoothstep(pp_near_m, pp_near_m * 2.5, pp_dist)"))
	_check("flakes differ in brightness, keep a pixel's width and take the scene's light; all three default to no change",
		pp.contains("uniform float pp_min_angle = 0.0;") and pp.contains("uniform float pp_bright_var = 0.0;")
		and pp.contains("uniform float pp_scene_light = 1.0;")
		and pp.contains("max(pp_sz, pp_dist * pp_min_angle)")
		and pp.contains("(1.0 + pp_bright_var * pp_bright)"))
	var rain := _read("res://core/rain_streak.gdshader")
	_check("a raindrop against the eye is not drawn, and a drop is lit by the scene (default: as it was)",
		rain.contains("uniform float rain_light = 1.0;") and rain.contains("v_near = smoothstep(NEAR_NONE_M, NEAR_FULL_M, tl);")
		and rain.contains("ALBEDO = drop_color.rgb * rain_light * mix(NIGHT_LIGHT, 1.0, clamp(water_sky_zenith.a, 0.0, 1.0));") and rain.contains("* edge * tail * v_near;")
		and not rain.contains("TIME"))


# --- identity --------------------------------------------------------------------

func _test_blank_is_identity() -> void:
	var b := HazardState.blank()
	var zero := true
	for k: String in FLOAT_LOOKS:
		zero = zero and float(b[k]) == 0.0
	_check("blank(): every look amount is 0", zero)
	_check("blank(): no deck, no sun ceiling, sky gain 1",
		str(b["sky_deck_look"]) == "" and float(b["sun_look_ceiling"]) == 1.0 and float(b["sky_gain"]) == 1.0)
	var all_keys := true
	for k: String in WinterLook.LOOK_KEYS:
		all_keys = all_keys and b.has(k)
	_check("blank() carries every look key", all_keys)
	var look := WinterLook.of(b)
	_check("the blank look draws nothing", WinterLook.is_blank(look) and WinterLook.is_blank(WinterLook.of({})))
	_check("the blank look's shader vector is exactly zero", WinterLook.shader_vec(look) == Vector4.ZERO)
	_check("no drift layer, no raised precipitation at blank",
		WinterLook.drift_layer(look).is_empty()
		and WinterLook.precip_for("rain", 3.0, 0.0, look) == {"kind": "rain", "rate_mmh": 3.0, "snow_cmh": 0.0}
		and WinterLook.precip_for("none", 0.0, 0.0, look)["kind"] == "none")
	_check("the sun factor at blank is exactly 1", WinterLook.sun_factor(1.0, 0.3) == 1.0
		and WinterLook.sun_factor(float(b["sun_look_ceiling"]), 1.0) == 1.0)
	var deck := CloudDeck.preset("fair_cu")
	_check("no deck look returns the very same deck",
		is_same(WinterLook.raise_deck(deck, "", 0.0), deck) and is_same(WinterLook.raise_deck(deck, "storm", 0.0), deck)
		and is_same(WinterLook.raise_deck(deck, "nonsense", 0.9), deck))
	var vol := AtmosphereApplier.volumetric_for(b)
	_check("no drift layer leaves the volumetric settings alone",
		is_same(WinterLook.volumetric_with_drift(vol, {}), vol))
	var zero_sev := true
	for id: String in HAZARDS:
		var z := WinterLook.of(_profile(id, 0.0))
		zero_sev = zero_sev and WinterLook.is_blank(z) and WinterLook.shader_vec(z) == Vector4.ZERO
	_check("every hazard at severity 0 has the blank look", zero_sev)
	_check("surface mirror: no look returns the real snow", WinterLook.snow_amount_look(0.37, 0.0) == 0.37
		and WinterLook.snow_depth_look(0.2, 0.0) == 0.2 and WinterLook.hail_cover(0.0, 1.0, 1.0) == 0.0
		and WinterLook.frost_mask(0.0, 1.0, 1.0, 1.0) == 0.0)
	_check("the blank look brings no light, no shadow ceiling, no storm tint and full-bright particles",
		WinterLook.light_vec(look, 1.0, 0.0) == Vector4(0.0, 0.0, 0.0, 1.0)
		and WinterLook.light_vec(look, 0.0, 1.0) == Vector4(0.0, 0.0, 0.0, 1.0)
		and WinterLook.shadow_ceiling(look) == 1.0 and float(look["fill"]) == 0.0 and float(look["storm"]) == 0.0
		and WinterLook.air_light(look) == 1.0 and float(look["wind_floor_ms"]) == 0.0)
	var g0 := WinterLook.glaze_surface(0.0, 1.0, 0.7, 0.3)
	_check("surface mirror: no glaze leaves a surface as it was",
		float(g0["albedo_mult"]) == 1.0 and float(g0["reflect"]) == 0.0
		and _near(float(g0["roughness"]), 0.7) and _near(float(g0["specular"]), 0.3))


# --- the five hazards --------------------------------------------------------------

func _test_profiles() -> void:
	# Each hazard carries its own look and not the others'.
	var bz := WinterLook.of(_profile("blizzard", 1.0))
	_check("blizzard: snow cover, falling snow, drift, a snow deck",
		float(bz["snow"]) > 0.95 and float(bz["snowfall_cmh"]) > 4.0 and float(bz["drift"]) > 0.95
		and str(bz["deck"]) == WinterLook.DECK_SNOW and float(bz["deck_cover"]) > 0.95)
	_check("blizzard: no glaze, frost, hail or rain",
		float(bz["glaze"]) == 0.0 and float(bz["frost"]) == 0.0 and float(bz["hail"]) == 0.0
		and float(bz["rain_mmh"]) == 0.0)
	var bzp := _profile("blizzard", 1.0)
	_check("blizzard: the sky is veiled and the light flat and bright",
		float(bzp["sky_veil"]) > 0.95 and float(bzp["ambient_mult"]) > 1.4
		and float(bzp["sun_look_ceiling"]) <= 0.2001 and float(bzp["sky_tint_strength"]) > 0.95)
	var ice := WinterLook.of(_profile("ice_storm", 1.0))
	_check("ice storm: glaze, freezing rain, a grey deck, nothing white",
		float(ice["glaze"]) > 0.95 and float(ice["rain_mmh"]) > 3.0 and str(ice["deck"]) == WinterLook.DECK_ICE
		and float(ice["snow"]) == 0.0 and float(ice["frost"]) == 0.0 and float(ice["snowfall_cmh"]) == 0.0)
	var cold := WinterLook.of(_profile("cold_snap", 1.0))
	_check("cold snap: frost under a clear sky",
		float(cold["frost"]) > 0.95 and str(cold["deck"]) == "" and float(cold["deck_cover"]) == 0.0
		and float(cold["sun_ceiling"]) == 1.0 and float(cold["snow"]) == 0.0 and float(cold["rain_mmh"]) == 0.0)
	_check("cold snap: the sky is not veiled", float(_profile("cold_snap", 1.0)["sky_veil"]) == 0.0)
	var hail := WinterLook.of(_profile("hailstorm", 1.0))
	_check("hail: stones, rain, a storm deck",
		float(hail["hail"]) > 0.95 and float(hail["rain_mmh"]) > 10.0 and str(hail["deck"]) == WinterLook.DECK_STORM)
	var ts := WinterLook.of(_profile("thunderstorm", 1.0))
	_check("thunderstorm: heavy rain under a storm deck, no hail",
		float(ts["rain_mmh"]) >= 30.0 and str(ts["deck"]) == WinterLook.DECK_STORM
		and float(ts["deck_cover"]) > 0.9 and float(ts["hail"]) == 0.0)
	_check("a storm sky is dark, a whiteout bright",
		float(_profile("thunderstorm", 1.0)["sky_gain"]) < 0.5 and float(_profile("blizzard", 1.0)["sky_gain"]) >= 0.9)
	# A storm is closed and dark from the first, a moderate blizzard already white.
	var ts4 := WinterLook.of(_profile("thunderstorm", 0.4))
	var hl4 := WinterLook.of(_profile("hailstorm", 0.4))
	_check("a storm at 0.4 already has a closed deck and a dim sun",
		float(ts4["deck_cover"]) > 0.9 and float(hl4["deck_cover"]) > 0.9 and float(ts4["sun_ceiling"]) < 0.2
		and float(ts4["storm"]) > 0.95)
	var bz4 := WinterLook.of(_profile("blizzard", 0.4))
	_check("a blizzard at 0.4 has nearly its whole snow cover", float(bz4["snow"]) > 0.85 and float(bz4["deck_cover"]) > 0.85)
	var sc: Color = _profile("thunderstorm", 1.0)["haze_color"]
	_check("a storm's air is slate: dark and a little blue, never lilac",
		sc.b > sc.r and sc.g >= sc.r and maxf(sc.r, maxf(sc.g, sc.b)) < 0.45 and float(_profile("thunderstorm", 1.0)["sky_veil"]) < 0.15)
	# Monotone and bounded in severity; aod stays 0.
	var mono := true
	var bounded := true
	var no_aod := true
	for id: String in HAZARDS:
		var prev := WinterLook.of(_profile(id, 0.0))
		for i in range(1, 41):
			var sev := float(i) / 40.0
			var p := _profile(id, sev)
			var cur := WinterLook.of(p)
			no_aod = no_aod and float(p["aod"]) == 0.0
			for k: String in ["snow", "glaze", "frost", "hail", "drift", "snowfall_cmh", "rain_mmh", "deck_cover"]:
				mono = mono and float(cur[k]) >= float(prev[k]) - 1e-6
			mono = mono and float(cur["sun_ceiling"]) <= float(prev["sun_ceiling"]) + 1e-6
			for k: String in ["snow", "glaze", "frost", "hail", "drift", "deck_cover"]:
				bounded = bounded and float(cur[k]) >= 0.0 and float(cur[k]) <= 1.0
			bounded = bounded and float(cur["sun_ceiling"]) >= WinterLook.SUN_FLOOR and float(cur["sun_ceiling"]) <= 1.0
			prev = cur
	_check("every look rises with severity", mono)
	_check("every look stays in range", bounded)
	_check("aod stays 0 for the five", no_aod)
	# Nothing switches on: a twentieth of the way in, every look is small.
	var soft := true
	for id: String in HAZARDS:
		var s := WinterLook.of(_profile(id, 0.02))
		soft = soft and float(s["snow"]) < 0.05 and float(s["glaze"]) < 0.05 and float(s["frost"]) < 0.05 \
			and float(s["hail"]) < 0.05 and float(s["deck_cover"]) < 0.1 and float(s["sun_ceiling"]) > 0.95
	_check("nothing switches on at the first trace of a hazard", soft)
	# The consequence channels 1a pinned are untouched by the look.
	var bz7 := _profile("blizzard", 0.7)
	_check("blizzard at the NWS line still sees 400 m and stays cold",
		_near(float(bz7["visibility_m"]), 400.0, 1.0) and _near(float(bz7["thermal_stress"]), -0.42, 1e-4))
	_check("the look sets no energy factor",
		float(bz7["dni_factor"]) == 1.0 and float(bz7["ghi_factor"]) == 1.0 and float(bz7["sun_energy_mult"]) == 1.0
		and float(_profile("thunderstorm", 1.0)["sun_energy_mult"]) == 1.0)


func _test_old_hazards_untouched() -> void:
	var ok := true
	for id: String in ["wildfire_smoke", "damaging_winds", "heatwave", "storm_surge"]:
		for sev: float in [0.3, 1.0]:
			var p := _profile(id, sev)
			ok = ok and WinterLook.is_blank(WinterLook.of(p)) and float(p["sky_gain"]) == 1.0
	_check("smoke, wind, heat and surge carry no winter look", ok)
	var dust := _profile("dust_storm", 0.8)
	_check("dust carries no winter look", WinterLook.is_blank(WinterLook.of(dust))
		and float(dust["sky_gain"]) == 1.0)
	var src := _read("res://scenes/maps/main.gd")
	_check("the dust layer still takes the player's dust look, the snow drift never",
		src.contains("\"streak\": ExtremeWeatherPrefs.dust_streaks,")
		and not src.substr(src.find("func _update_snow_drift")).substr(0, 2400).contains("ExtremeWeatherPrefs"))


# --- combine ------------------------------------------------------------------------

func _test_combine() -> void:
	var a := _profile("blizzard", 0.6)
	a["severity"] = 0.6
	var b := _profile("thunderstorm", 0.9)
	b["severity"] = 0.9
	var c := _profile("cold_snap", 0.5)
	c["severity"] = 0.5
	var ab := HazardState.combine(a, b)
	var ba := HazardState.combine(b, a)
	var same := true
	for k: String in WinterLook.LOOK_KEYS:
		same = same and str(ab[k]) == str(ba[k])
	_check("combine is commutative on every look key", same)
	_check("combine takes the larger look and the lower sun ceiling",
		_near(float(ab["snow_look"]), float(a["snow_look"])) and _near(float(ab["rain_look_mmh"]), float(b["rain_look_mmh"]))
		and _near(float(ab["sun_look_ceiling"]), minf(float(a["sun_look_ceiling"]), float(b["sun_look_ceiling"]))))
	_check("the more closed sky names the deck",
		str(ab["sky_deck_look"]) == (str(a["sky_deck_look"]) if float(a["sky_deck_cover"]) > float(b["sky_deck_cover"])
			else str(b["sky_deck_look"])))
	var a2 := a.duplicate()
	var b2 := b.duplicate()
	a2["sky_deck_cover"] = 0.8
	b2["sky_deck_cover"] = 0.8
	_check("a tie in cover does not depend on the order",
		str(HazardState.combine(a2, b2)["sky_deck_look"]) == str(HazardState.combine(b2, a2)["sky_deck_look"]))
	var ac := HazardState.combine(a, c)
	_check("frost and snow stand together", float(ac["frost_look"]) > 0.0 and float(ac["snow_look"]) > 0.0)
	var with_blank := HazardState.combine(a, HazardState.blank())
	var kept := true
	for k: String in WinterLook.LOOK_KEYS:
		kept = kept and str(with_blank[k]) == str(a[k])
	_check("combine with blank keeps the look", kept)


# --- surfaces -----------------------------------------------------------------------

func _test_surfaces() -> void:
	_check("a full snow look is the cover and a metre of pack",
		WinterLook.snow_amount_look(0.0, 1.0) == 1.0 and _near(WinterLook.snow_depth_look(0.0, 1.0), 1.0))
	_check("real snow deeper than the look is kept (raised, never added)",
		WinterLook.snow_amount_look(0.9, 0.5) == 0.9 and WinterLook.snow_depth_look(1.4, 0.5) == 1.4)
	_check("a material that opts out takes no look",
		WinterLook.snow_amount_look(0.1, 1.0, 0.0) == 0.1 and WinterLook.snow_depth_look(0.0, 1.0, 0.0) == 0.0)
	# The ground's own rule (terrain shader): cover = snow*0.35 + depth/1.5*0.75.
	var cover := WinterLook.snow_amount_look(0.0, 1.0) * 0.35 + WinterLook.snow_depth_look(0.0, 1.0) / 1.5 * 0.75
	_check("by hand: a full look whitens flat ground 85 %", _near(cover, 0.85, 1e-4))
	# The patch level: half covered at 0.5; hail at full (cover 0.48) lies above
	# 0.5 - (0.48 - 0.5) x 0.36 = 0.5072.
	_check("by hand: the patch level for full hail is 0.5072", _near(WinterLook.patch_level(0.5, 0.3), 0.5)
		and _near(WinterLook.patch_level(WinterLook.HAIL_COVER_MAX, WinterLook.HAIL_SPREAD), 0.5072, 1e-6))
	_check("hail on the ground is clumps: white inside one, nothing between",
		_near(WinterLook.hail_cover(1.0, 0.7, 1.0, 1), 0.92, 1e-6) and WinterLook.hail_cover(1.0, 0.3, 1.0, 1) == 0.0)
	_check("lighter hail lies in fewer clumps",
		WinterLook.patch_level(0.4 * WinterLook.HAIL_COVER_MAX, WinterLook.HAIL_SPREAD)
			> WinterLook.patch_level(WinterLook.HAIL_COVER_MAX, WinterLook.HAIL_SPREAD)
		and WinterLook.hail_cover(0.3, 0.48, 1.0, 1) == 0.0 and WinterLook.hail_cover(1.0, 0.66, 1.0, 1) > 0.9)
	_check("hail lies only on what faces up", WinterLook.hail_cover(1.0, 0.9, 0.4, 1) == 0.0)
	_check("hail never sheets the ground: under half of it at the heaviest", WinterLook.HAIL_COVER_MAX < 0.5)
	# A plant holds 2 % of what the ground does: 0.92 x 0.02 = 0.0184.
	_check("by hand: a crown holds 2 % where the ground is white",
		_near(WinterLook.hail_cover(1.0, 0.9, 1.0, 0), 0.0184, 1e-6) and WinterLook.hail_cover(1.0, 0.9, 1.0, 0) < 0.1)
	# Frost on a plant, by hand: f 1, noise 1, up 1, fresnel 0 -> 0.72.
	_check("by hand: full frost on a crown's top is 72 %", _near(WinterLook.frost_mask(1.0, 1.0, 1.0, 0.0), 0.72, 1e-5))
	# A side face: 0.72 * 0.35 = 0.252; at a grazing edge + 0.3.
	_check("by hand: a side face keeps 35 % of it, an edge gains 0.3",
		_near(WinterLook.frost_mask(1.0, 1.0, 0.0, 0.0), 0.252, 1e-5)
		and _near(WinterLook.frost_mask(1.0, 1.0, 0.0, 1.0), 0.552, 1e-5))
	_check("frost is bounded", WinterLook.frost_mask(1.0, 1.0, 1.0, 1.0) <= 1.0 and WinterLook.frost_mask(1.0, 1.0, 1.0, 1.0, 1) <= 1.0)
	# Frost on the ground lets the green through: 0.65 f^3 of it is white.
	_check("by hand: a full frost whitens 65 % of the ground, a 0.74 frost 26 %",
		_near(WinterLook.frost_ground_cover(1.0), 0.65) and _near(WinterLook.frost_ground_cover(0.74), 0.2634, 1e-3))
	_check("a cold snap at 0.4 leaves most of the ground green",
		WinterLook.frost_ground_cover(float(WinterLook.of(_profile("cold_snap", 0.4))["frost"])) < 0.35
		and WinterLook.frost_ground_cover(float(WinterLook.of(_profile("cold_snap", 0.4))["frost"])) > 0.15)
	# Full frost: 0.65 x 1.25 = 0.8125 on the tips, 0.65 x 0.4 = 0.26 in the hollows.
	_check("by hand: ground frost is a veil, thick on the tips and thin in the hollows",
		_near(WinterLook.frost_mask(1.0, 0.8, 1.0, 0.0, 1), 0.8125, 1e-6)
		and _near(WinterLook.frost_mask(1.0, 0.2, 1.0, 0.0, 1), 0.26, 1e-6)
		and WinterLook.frost_mask(0.5, 0.2, 1.0, 0.0, 1) < 0.1)
	var g := WinterLook.glaze_surface(1.0, 1.0, 0.8, 0.25)
	# Schlick at grazing: (0.05 + 0.95 x 1) x 0.42 = 0.42; facing the eye 0.05 x 0.42 = 0.021.
	_check("by hand: full glaze is smooth, shiny, darker, and mirrors the sky at a grazing angle",
		_near(float(g["roughness"]), 0.08) and _near(float(g["specular"]), 0.85)
		and _near(float(g["albedo_mult"]), 0.72) and _near(float(g["reflect"]), 0.42))
	var gf := WinterLook.glaze_surface(1.0, 0.0, 0.8, 0.25)
	_check("by hand: facing the eye it mirrors 2 %: glass, not paint", _near(float(gf["reflect"]), 0.021))
	_check("glaze never lightens the surface's own colour", float(g["albedo_mult"]) < 1.0 and WinterLook.GLAZE_DARKEN < 1.0)
	_check("glaze and frost differ: frost is rough and white, glaze smooth and dark",
		WinterLook.FROST_ROUGH > 0.9 and WinterLook.GLAZE_ROUGH < 0.15)
	var half := WinterLook.glaze_surface(0.5, 1.0, 0.8, 0.25)
	_check("glaze eases in with its amount",
		float(half["roughness"]) > float(g["roughness"]) and float(half["roughness"]) < 0.8
		and float(half["reflect"]) < float(g["reflect"]))
	# Glints: 30 cells a metre to 5 m, 15 to 10 m, 7.5 to 20 m and on to 40 m.
	_check("by hand: glint cells double in size with the distance",
		_near(WinterLook.sparkle_cells_per_m(2.0), 30.0) and _near(WinterLook.sparkle_cells_per_m(12.0), 15.0)
		and _near(WinterLook.sparkle_cells_per_m(25.0), 7.5) and _near(WinterLook.sparkle_cells_per_m(39.0), 7.5))
	# A cell seen from d metres is 1 / (cells x d) radians wide.
	var a_near := 1.0 / (WinterLook.sparkle_cells_per_m(5.1) * 5.1)
	var a_far := 1.0 / (WinterLook.sparkle_cells_per_m(39.0) * 39.0)
	_check("so a glint at 39 m is half as wide on screen as at 5 m (an eighth with cells of one size)",
		a_far > a_near * 0.45 and a_far > 3.5 / (WinterLook.SPARKLE_CELLS_PER_M * 39.0)
		and WinterLook.SPARKLE_FAR_M >= 40.0)

# --- snow ----------------------------------------------------------------------------

func _test_snow() -> void:
	# Locatelli & Hobbs: v = 0.8 D^0.16. By hand: D 9 mm -> 0.8 * 9^0.16 = 1.137.
	_check("by hand: a 9 mm flake falls 1.14 m/s", _near(WinterLook.snow_fall_ms(9.0), 0.8 * pow(9.0, 0.16), 1e-6)
		and _near(WinterLook.snow_fall_ms(9.0), 1.137, 0.002))
	_check("by hand: a 2.5 mm crystal falls 0.93 m/s", _near(WinterLook.snow_fall_ms(2.5), 0.926, 0.002))
	_check("every flake falls about a metre a second",
		WinterLook.snow_fall_ms(1.0) > 0.7 and WinterLook.snow_fall_ms(15.0) < 1.3)
	_check("calm flakes are big, gale flakes small",
		_near(WinterLook.snow_flake_mm(0.0), 9.0) and _near(WinterLook.snow_flake_mm(20.0), 2.5)
		and WinterLook.snow_flake_mm(8.0) < 9.0 and WinterLook.snow_flake_mm(8.0) > 2.5)
	var calm := WinterLook.snow_look(0.5, 0.0, Vector2(1, 0))
	var cv: Vector3 = calm["velocity"]
	_check("calm snow falls straight, slowly and round",
		cv.x == 0.0 and cv.z == 0.0 and _near(cv.y, -WinterLook.snow_fall_ms(9.0))
		and _near(float(calm["length_m"]), float(calm["size_m"])) and float(calm["slant_deg"]) == 0.0)
	_check("calm snow is big and wanders", float(calm["size_m"]) > 0.025 and float(calm["flutter"]) == 1.0)
	# A 20 m/s wind at 10 m is 14.4 m/s at eye height (x 0.72).
	var gale := WinterLook.snow_look(4.0, 20.0, Vector2(0, 1), 1.0)
	var gv: Vector3 = gale["velocity"]
	_check("by hand: a 20 m/s wind carries snow at 14.4 m/s", _near(gv.z, 14.4, 1e-4) and gv.x == 0.0)
	_check("by hand: it slants 86 degrees from the vertical",
		_near(float(gale["slant_deg"]), rad_to_deg(atan2(14.4, float(gale["fall_ms"]))), 1e-3)
		and float(gale["slant_deg"]) > 85.0)
	# Streak = speed x 0.022 s: |(14.4, 0.926)| = 14.43 -> 0.317 m.
	_check("by hand: its streak is 0.32 m", _near(float(gale["length_m"]), 0.3175, 0.002))
	_check("gale flakes are small, straight and many",
		float(gale["size_m"]) < 0.01 and float(gale["flutter"]) < 0.02 and float(gale["density"]) == 1.0)
	_check("a flake keeps a pixel's width and its own brightness",
		float(gale["min_angle"]) > 0.001 and float(gale["min_angle"]) < 0.003
		and float(gale["bright_var"]) > 0.15 and float(gale["bright_var"]) < 0.5)
	_check("light calm snow is sparse", float(calm["density"]) > 0.2 and float(calm["density"]) < 0.5)
	_check("no snow, no flakes; blowing snow alone still fills the air",
		WinterLook.snow_density(0.0) == 0.0 and WinterLook.snow_density(0.0, 1.0) > 0.5)
	var mono := true
	var prev := 0.0
	for i in range(0, 60):
		var d := WinterLook.snow_density(float(i) * 0.1)
		mono = mono and d >= prev - 1e-6 and d <= 1.0
		prev = d
	_check("flakes in the air rise with the snowfall, to 1", mono and prev == 1.0)
	var no_dir := WinterLook.snow_look(1.0, 12.0, Vector2.ZERO)
	_check("a wind with no direction is still air", (no_dir["velocity"] as Vector3).x == 0.0
		and float(no_dir["wind_eye_ms"]) == 0.0)


func _test_snow_emitter() -> void:
	var calm: Vector3 = WinterLook.snow_look(1.0, 0.0, Vector2(1, 0))["velocity"]
	var e := WinterLook.snow_emitter(calm)
	_check("the particle material always carries one speed",
		_near(float(e["set_speed_ms"]), WinterLook.SNOW_PATH_M / WinterLook.SNOW_LIFE_S))
	_check("calm: the emitter's clock runs at the fall speed", _near(float(e["speed_scale"]), calm.length(), 1e-5))
	_check("calm: the spawn box sits half a path above the eye",
		(e["offset"] as Vector3).distance_to(Vector3(0.0, WinterLook.SNOW_PATH_M * 0.5, 0.0)) < 1e-4)
	var gale: Vector3 = WinterLook.snow_look(4.0, 20.0, Vector2(0, 1))["velocity"]
	var g := WinterLook.snow_emitter(gale)
	# speed_scale x set speed = the real speed, so a flake covers the same
	# path in less of the world's time and never needs a new lifetime.
	_check("gale: the clock carries the real speed",
		_near(float(g["speed_scale"]) * float(g["set_speed_ms"]), gale.length(), 1e-4))
	_check("gale: a flake's path is as long as in calm air",
		_near(float(g["set_speed_ms"]) * WinterLook.SNOW_LIFE_S, WinterLook.SNOW_PATH_M))
	var off: Vector3 = g["offset"]
	_check("gale: the spawn box sits upwind", off.z < -WinterLook.SNOW_PATH_M * 0.45 and off.y > 0.0 and off.y < 1.0)
	_check("the flakes pass the eye in the middle of their lives",
		(off + (g["direction"] as Vector3) * WinterLook.SNOW_PATH_M * 0.5).length() < 1e-4)
	var bad := WinterLook.snow_emitter(Vector3(NAN, 0.0, 0.0))
	_check("a broken velocity still gives a falling emitter",
		is_finite(float(bad["speed_scale"])) and (bad["direction"] as Vector3).y < -0.9)
	var src := _read("res://core/precipitation_vfx.gd")
	_check("the snow emitter is in world space with a lifetime set once",
		src.contains("snow_particles.local_coords = false")
		and src.count("snow_particles.lifetime =") == 1
		and src.contains("snow_particles.lifetime = WinterLook.SNOW_LIFE_S"))


# --- hail -------------------------------------------------------------------------------

func _test_hail() -> void:
	# Matson & Huggins: v = 11.45 sqrt(D cm). 1 cm -> 11.45; 2 cm -> 16.19; 4.5 cm -> 24.29.
	_check("by hand: a 1 cm stone falls 11.45 m/s", _near(WinterLook.hail_terminal_ms(10.0), 11.45, 1e-4))
	_check("by hand: a 2 cm stone falls 16.2 m/s", _near(WinterLook.hail_terminal_ms(20.0), 16.193, 0.002))
	_check("by hand: a 4.5 cm stone falls 24.3 m/s", _near(WinterLook.hail_terminal_ms(45.0), 24.289, 0.002))
	# Drag balance v = sqrt(4 g rho_ice D / (3 Cd rho_air)), Cd 0.6: 12.8 m/s at 1 cm.
	var drag := sqrt(4.0 * 9.81 * 900.0 * 0.01 / (3.0 * 0.6 * 1.2))
	_check("the relation agrees with a drag balance within 15 %",
		absf(WinterLook.hail_terminal_ms(10.0) - drag) / drag < 0.15)
	_check("stones run from pea size to 45 mm with the look",
		_near(WinterLook.hail_diameter_mm(0.0), 5.0) and _near(WinterLook.hail_diameter_mm(1.0), 45.0)
		and WinterLook.hail_diameter_mm(0.5) > 5.0 and WinterLook.hail_diameter_mm(0.5) < 45.0)
	var h := WinterLook.hail_look(1.0, 20.0, Vector2(1, 0))
	var hv: Vector3 = h["velocity"]
	# Sideways: 20 x 0.72 x 0.35 = 5.04 m/s.
	_check("by hand: hail is carried sideways far less than rain", _near(hv.x, 5.04, 1e-4) and _near(hv.y, -24.289, 0.002))
	# 45 mm + 3 mm = 48 mm across; along its fall + 24.8 m/s x 0.0025 s = 62 mm more.
	_check("by hand: a stone is drawn 3 mm larger than it is", _near(float(h["size_m"]), 0.048, 1e-6))
	_check("by hand: and streaked a little along its fall",
		_near(float(h["length_m"]), 0.048 + (h["velocity"] as Vector3).length() * 0.0025, 1e-6)
		and float(h["length_m"]) < float(h["size_m"]) * 2.5)
	var pea := WinterLook.hail_look(0.0, 0.0, Vector2(1, 0))
	_check("pea hail is drawn under a centimetre", float(pea["size_m"]) < 0.01)
	_check("no hail, no stones; some hail, at least a quarter of them",
		WinterLook.hail_density(0.0) == 0.0 and WinterLook.hail_density(0.05) >= 0.25 and WinterLook.hail_density(1.0) == 1.0)
	_check("a stone keeps a share of its speed off the ground", WinterLook.HAIL_BOUNCE > 0.1 and WinterLook.HAIL_BOUNCE < 0.5)


func _test_diamond_dust() -> void:
	_check("diamond dust needs frost, daylight and still air",
		WinterLook.diamond_dust(1.0, 1.0, false) == 1.0 and WinterLook.diamond_dust(1.0, 0.0, false) == 0.0
		and WinterLook.diamond_dust(0.0, 1.0, false) == 0.0 and WinterLook.diamond_dust(1.0, 1.0, true) == 0.0)
	_check("a light frost has none yet", WinterLook.diamond_dust(0.2, 1.0, false) == 0.0
		and WinterLook.diamond_dust(0.6, 1.0, false) > 0.0)


# --- raised, never doubled ---------------------------------------------------------------

func _test_precip_for() -> void:
	var bz := WinterLook.of(_profile("blizzard", 1.0))
	var p := WinterLook.precip_for("none", 0.0, 0.0, bz)
	_check("a blizzard on a dry day draws snow at its floor",
		str(p["kind"]) == "snow" and _near(float(p["snow_cmh"]), float(bz["snowfall_cmh"])))
	var real := WinterLook.precip_for("snow", 1.0, 9.0, bz)
	_check("real snow heavier than the floor is drawn once, as it is",
		str(real["kind"]) == "snow" and float(real["snow_cmh"]) == 9.0)
	var from_rain := WinterLook.precip_for("rain", 5.0, 0.0, bz)
	_check("a blizzard over rain draws snow, not both", str(from_rain["kind"]) == "snow")
	var ts := WinterLook.of(_profile("thunderstorm", 1.0))
	var r := WinterLook.precip_for("none", 0.0, 0.0, ts)
	_check("a storm on a dry day draws rain at its floor",
		str(r["kind"]) == "rain" and _near(float(r["rate_mmh"]), float(ts["rain_mmh"])))
	var heavy := WinterLook.precip_for("rain", 60.0, 0.0, ts)
	_check("real rain heavier than the floor is kept", float(heavy["rate_mmh"]) == 60.0)
	var light := WinterLook.precip_for("rain", 2.0, 0.0, ts)
	_check("real rain lighter than the floor is raised to it, not added",
		_near(float(light["rate_mmh"]), float(ts["rain_mmh"])))
	var snowing := WinterLook.precip_for("snow", 1.0, 2.0, ts)
	_check("a rain floor never turns real snow into rain",
		str(snowing["kind"]) == "snow" and float(snowing["snow_cmh"]) == 2.0)
	var src := _read("res://scenes/ui/solar_ui.gd")
	_check("the weather's own rain rate knows nothing of the look",
		not src.contains("WinterLook") and not src.contains("rain_look_mmh") and not src.contains("winter_look_state"))


# --- the drift layer -------------------------------------------------------------------------

func _test_drift_layer() -> void:
	var look := WinterLook.of(_profile("blizzard", 1.0))
	var layer := WinterLook.drift_layer(look)
	# Visibility 100 m: sigma = 3.912 / 100 x 2 = 0.078, capped at 0.07.
	_check("by hand: a full blizzard's drift is capped at 0.07 per metre", _near(float(layer["sigma"]), 0.07, 1e-6))
	var air: Color = look["air_color"]
	var dc: Color = layer["color"]
	_check("it reaches 22 m", _near(float(layer["top_m"]), 22.0))
	_check("it takes the colour of the AIR (the sky veil's), so the distance and the sky are one value",
		_near(dc.r, air.r * WinterLook.DRIFT_MATCH) and _near(dc.g, air.g * WinterLook.DRIFT_MATCH)
		and _near(dc.b, air.b * WinterLook.DRIFT_MATCH) and dc.r > 0.6 and absf(dc.b - dc.r) < 0.08)
	var veil: Color = AtmosphereApplier.sky_haze_for(_profile("blizzard", 1.0), 0.0)["veil_color"]
	_check("the air's colour IS the sky veil's", _near(air.r, veil.r) and _near(air.g, veil.g) and _near(air.b, veil.b))
	_check("it thins round the eye and gusts in bands that pass in seconds",
		_near(float(layer["near_clear_m"]), 15.0) and float(layer["gust_scale"]) > 1.5 and float(layer["gust"]) > 0.9)
	_check("it streams with the wind", float(layer["streak"]) > 0.8 and float(layer["drift_frac"]) > 0.8)
	var mild := WinterLook.drift_layer(WinterLook.of(_profile("blizzard", 0.3)))
	_check("a mild blizzard's drift is thinner and lower",
		not mild.is_empty() and float(mild["sigma"]) < float(layer["sigma"]) and float(mild["top_m"]) < 12.0)
	_check("no drift, no layer", WinterLook.drift_layer(WinterLook.of(_profile("ice_storm", 1.0))).is_empty()
		and WinterLook.drift_layer(WinterLook.of(_profile("blizzard", 0.1))).is_empty())
	var vol := AtmosphereApplier.volumetric_for(HazardState.blank())
	var with := WinterLook.volumetric_with_drift(vol, layer)
	_check("a drift alone turns the volumetric pass on with white, thin settings",
		bool(with["vol_force"]) and float(with["vol_density"]) == 0.0 and float(with["vol_sky_affect"]) < 0.5
		and float(with["layer_sigma"]) == 0.0 and not bool(vol["vol_force"]))
	var dusty := AtmosphereApplier.volumetric_for(HazardState.blank())
	dusty["vol_force"] = true
	dusty["vol_albedo"] = Color(0.8, 0.6, 0.4)
	dusty["vol_sky_affect"] = 0.77
	var both := WinterLook.volumetric_with_drift(dusty, layer)
	var fog := _read("res://core/env/ground_fog.gdshader")
	var fogl := _read("res://core/env/ground_fog_layer.gd")
	_check("the fog layer's new controls default to no change (the valley fog and the dust layer are as they were)",
		fog.contains("uniform float gust_scale = 1.0;") and fog.contains("uniform float near_clear_m = 0.0;")
		and fog.contains("if (near_clear_m > 0.001) {")
		and fogl.contains("float(st.get(\"gust_scale\", 1.0))") and fogl.contains("float(st.get(\"near_clear_m\", 0.0))")
		and fogl.contains("float(st.get(\"emission_gain\", 1.0))"))
	var dust_src := _read("res://scenes/maps/main.gd")
	var dust_fn := dust_src.substr(dust_src.find("func _update_dust_layer")).substr(0, 2600)
	_check("the dust layer passes none of them", not dust_fn.contains("gust_scale") and not dust_fn.contains("near_clear_m"))
	_check("a dust wall keeps every setting of its own",
		both["vol_albedo"] == Color(0.8, 0.6, 0.4) and float(both["vol_sky_affect"]) == 0.77)


# --- the light ----------------------------------------------------------------------------------

func _test_sun_factor() -> void:
	_check("by hand: a 0.2 ceiling on a clear day dims the sun to a fifth", _near(WinterLook.sun_factor(0.2, 1.0), 0.2))
	_check("by hand: under a real overcast at 0.4 only half more", _near(WinterLook.sun_factor(0.2, 0.4), 0.5))
	_check("a sky already darker than the look is not dimmed again",
		WinterLook.sun_factor(0.2, 0.2) == 1.0 and WinterLook.sun_factor(0.2, 0.1) == 1.0)
	var never_brighter := true
	for i in range(0, 21):
		for j in range(1, 21):
			var f := WinterLook.sun_factor(float(i) / 20.0, float(j) / 10.0)
			never_brighter = never_brighter and f >= 0.0 and f <= 1.0
	_check("the factor only dims", never_brighter)
	var src := _read("res://scenes/maps/main.gd")
	_check("Main holds the ceiling against the weather's own light",
		src.contains("WinterLook.sun_factor( float( hz.get( \"sun_look_ceiling\", 1.0 ) ), weather_light_factor )"))
	# The closed sky's own light.
	var bz := WinterLook.of(_profile("blizzard", 0.4))
	var ice := WinterLook.of(_profile("ice_storm", 1.0))
	var ts := WinterLook.of(_profile("thunderstorm", 1.0))
	var cold := WinterLook.of(_profile("cold_snap", 1.0))
	_check("by hand: a snow sky fills 0.6, an ice sky 0.36, a storm 0.24; a clear cold day nothing",
		_near(float(bz["fill"]), 0.6) and _near(float(ice["fill"]), 0.36) and _near(float(ts["fill"]), 0.24)
		and float(cold["fill"]) == 0.0)
	# Ambient off, full day: fill 0.6 x (0.93, 0.96, 1.0); the sun's share is the ceiling.
	var lv := WinterLook.light_vec(bz, 1.0, 0.0)
	_check("by hand: with the ambient off a snow sky adds (0.558, 0.576, 0.6) of a surface's colour",
		_near(lv.x, 0.558, 1e-5) and _near(lv.y, 0.576, 1e-5) and _near(lv.z, 0.6, 1e-5)
		and _near(lv.w, float(bz["sun_ceiling"])))
	# Ambient at 1: 35 % of it. Night: 3 %.
	_check("by hand: with the ambient on it adds 35 % of that, at night 3 %",
		_near(WinterLook.light_vec(bz, 1.0, 1.0).z, 0.21, 1e-5) and _near(WinterLook.light_vec(bz, 0.0, 0.0).z, 0.018, 1e-5))
	_check("a storm is darker than a snow sky, and a cold snap keeps the whole sun",
		WinterLook.light_vec(ts, 1.0, 0.0).z < lv.z * 0.5 and WinterLook.light_vec(cold, 1.0, 0.0) == Vector4(0.0, 0.0, 0.0, 1.0))
	# Snow under a moderate blizzard: albedo 0.9 x (fill 0.6 + the sun's share x ~0.4) is
	# brighter than clear grass (0.12 x sun ~0.5): the snow ground is the brightest ground.
	_check("snow under a snow sky outshines clear-day grass",
		0.9 * (lv.z + float(bz["sun_ceiling"]) * 0.4) > 0.12 * 1.0 * 3.0)
	_check("by hand: under a closed deck the sun's shadows fade to 0.15, half way at a cover of 0.55",
		_near(WinterLook.shadow_ceiling(bz), 0.15) and _near(WinterLook.shadow_ceiling({"deck_cover": 0.55}), 0.575)
		and WinterLook.shadow_ceiling({"deck_cover": 0.2}) == 1.0 and WinterLook.shadow_ceiling(cold) == 1.0)
	_check("rain, hail and snow in the air are lit by the scene: a third under a full storm",
		WinterLook.air_light(ts) > 0.25 and WinterLook.air_light(ts) < 0.45 and WinterLook.air_light(cold) == 1.0)
	_check("Main publishes the light only when it moves, caps the sun's shadows after SolarUI wrote them, and lets go",
		src.contains("var lv := WinterLook.light_vec( look, _fog_sky_light, ambient_energy_mult )")
		and src.contains("RenderingServer.global_shader_parameter_set( \"wx_light\", lv )")
		and src.contains("RenderingServer.global_shader_parameter_set( \"wx_light\", Vector4( 0.0, 0.0, 0.0, 1.0 ) )")
		and src.contains("RenderingServer.frame_pre_draw.connect( _cap_sun_shadow )")
		and src.contains("RenderingServer.frame_pre_draw.disconnect( _cap_sun_shadow )")
		and src.contains("if is_instance_valid( sun ) and sun.shadow_opacity > _wx_shadow_ceiling :"))
	var sui := _read("res://scenes/ui/solar_ui.gd")
	_check("SolarUI still owns the sun's shadow opacity and knows no ceiling",
		sui.contains("sun.shadow_opacity = _current_shadow_opacity") and not sui.contains("_wx_shadow_ceiling")
		and not sui.contains("wx_light"))


# --- the sky deck -----------------------------------------------------------------------------------

func _layer_of(deck: Dictionary, genus: int) -> Dictionary:
	for l in deck.get("layers", []):
		if int((l as Dictionary)["genus"]) == genus:
			return l
	return {}


func _test_deck() -> void:
	var clear := CloudDeck.preset("clear")
	var storm := WinterLook.raise_deck(clear, WinterLook.DECK_STORM, 0.9)
	# A closed nimbostratus sheet under the towers: a cumulonimbus LAYER is
	# thinned to a quarter by the sky wherever cells stand (blue sky in a storm).
	var cb := _layer_of(storm, CloudDeck.Genus.NS)
	_check("a storm over a clear sky is a closed sheet", not cb.is_empty() and _near(float(cb["cover"]), 0.9)
		and _layer_of(storm, CloudDeck.Genus.CB).is_empty() and int(cb["org"]) == CloudDeck.Org.SHEET)
	var cells: Array = storm["cells"]
	var cb_cells := 0
	for c in cells:
		if int((c as Dictionary)["genus"]) == CloudDeck.Genus.CB:
			cb_cells += 1
	_check("with storm cells that can flash", cb_cells >= 2 and float((cells[0] as Dictionary)["thunder"]) > 0.0)
	_check("the clear deck itself was not touched", (clear["layers"] as Array).is_empty() and (clear["cells"] as Array).is_empty())
	_check("its total cover is the layer's", _near(float(storm["total_cover"]), 0.9))
	var real := CloudDeck.preset("cb_anvil")
	var raised := WinterLook.raise_deck(real, WinterLook.DECK_STORM, 0.9)
	_check("a real storm keeps its own cells and gets no second set",
		(raised["cells"] as Array).size() == (real["cells"] as Array).size())
	var rns := _layer_of(raised, CloudDeck.Genus.NS)
	var rcb := _layer_of(raised, CloudDeck.Genus.CB)
	# The storm's own layer (cover 0.55) gives way: 0.55 x (1 - 0.9) = 0.055.
	_check("by hand: its own layer gives way to the sheet, which closes the sky",
		_near(float(rns["cover"]), 0.9) and _near(float(rcb["cover"]), 0.055, 1e-5)
		and float(raised["total_cover"]) >= 0.9)
	var sheet := CloudDeck.preset("ns_rain")
	var thick := sheet.duplicate(true)
	for l in thick["layers"]:
		if int((l as Dictionary)["genus"]) == CloudDeck.Genus.NS:
			(l as Dictionary)["cover"] = 0.97
	var kept := WinterLook.raise_deck(thick, WinterLook.DECK_STORM, 0.6)
	var ns_layers := 0
	for l in kept["layers"]:
		if int((l as Dictionary)["genus"]) == CloudDeck.Genus.NS:
			ns_layers += 1
	_check("a real sheet more closed than the look is left as closed, one layer, not two",
		ns_layers == 1 and _near(float(_layer_of(kept, CloudDeck.Genus.NS)["cover"]), 0.97))
	var cu := CloudDeck.preset("fair_cu")
	var snow := WinterLook.raise_deck(cu, WinterLook.DECK_SNOW, 1.0)
	_check("a full snow sky replaces fair-weather cumulus with nimbostratus",
		not _layer_of(snow, CloudDeck.Genus.NS).is_empty() and _layer_of(snow, CloudDeck.Genus.CU).is_empty()
		and (snow["cells"] as Array).is_empty())
	var half := WinterLook.raise_deck(cu, WinterLook.DECK_SNOW, 0.5)
	_check("half way, the cumulus has given way by half",
		_near(float(_layer_of(half, CloudDeck.Genus.CU)["cover"]), 0.35 * 0.5, 1e-5)
		and _near(float(_layer_of(half, CloudDeck.Genus.NS)["cover"]), 0.5))
	var hi := CloudDeck.preset("ci")
	var under := WinterLook.raise_deck(hi, WinterLook.DECK_ICE, 0.9)
	_check("high cloud above the look is left alone",
		_near(float(_layer_of(under, CloudDeck.Genus.CI)["cover"]), 0.4))
	var grow := true
	var prev := 0.0
	for i in range(0, 21):
		var d := WinterLook.raise_deck(cu, WinterLook.DECK_STORM, float(i) / 20.0)
		var t := float(d["total_cover"])
		grow = grow and is_finite(t) and t <= 1.0
		if i >= 8:
			grow = grow and t >= prev - 1e-6
		prev = t
	_check("the sky closes as the look grows", grow)
	_check("every layer has what the sky shader needs",
		cb.has("genus") and cb.has("base_m") and cb.has("top_m") and cb.has("cover") and cb.has("org") and cb.has("seed")
		and (storm["layers"] as Array).size() <= CloudDeck.MAX_LAYERS and cells.size() <= CloudDeck.MAX_CELLS)
	var uni := CloudDeck.to_uniforms(storm, 0.0)
	_check("the raised deck packs into the sky's uniforms", not uni.is_empty())
	var drv := _read("res://core/env/cloud_sky_driver.gd")
	var skyt := _read("res://core/env/sky.gdshader")
	var skyi := _read("res://core/env/sky_clouds.gdshaderinc")
	var mn := _read("res://scenes/maps/main.gd")
	_check("the sky takes a storm tint of its own, 0 by default and reset when the hazard goes",
		skyt.contains("uniform float hazard_storm : hint_range( 0.0, 1.0, 0.01 ) = 0.0;")
		and skyi.contains("max( clouds_weight, hazard_storm ) * 0.82 * low")
		and skyi.contains("body *= 1.0 - hazard_storm * 0.4 * low;")
		and mn.contains("m.set_shader_parameter( \"hazard_storm\", 0.0 )")
		and mn.contains("sky_mat.set_shader_parameter( \"hazard_storm\", float( WinterLook.of( hz ).get( \"storm\", 0.0 ) ) )"))
	_check("a hazard sky that arrives at once is SHOWN at once (eased, the old cloud type stood for 45 clock minutes)",
		drv.contains("if absf(hz_cover - _hz_cover_last) > HZ_JUMP_COVER:") and drv.contains("snap = snap or _hz_snap")
		and drv.contains("_hz_snap = false") and drv.contains("const HZ_JUMP_COVER := 0.25"))
	_check("the driver raises the weather's deck only, after forced and clear",
		drv.contains("deck = WinterLook.raise_deck(deck, hz_deck, hz_cover)")
		and drv.find("WinterLook.raise_deck(") > drv.find("if not _forced and not clear:\n\t\tdeck = CloudDeck.scale_high_cover")
		and drv.contains("var key: Array = [h, cover, cirrus, gy, clear, _forced, src, hz_deck, hz_cover]"))


func _test_sky_gain() -> void:
	var hz := _profile("thunderstorm", 1.0)
	hz["severity"] = 1.0
	var sh := AtmosphereApplier.sky_haze_for(hz, 0.0)
	var c: Color = sh["haze_color"]
	_check("a storm's sky tint is dark slate", maxf(c.r, maxf(c.g, c.b)) < 0.4 and maxf(c.r, maxf(c.g, c.b)) > 0.2
		and c.b > c.r)
	var bz := _profile("blizzard", 1.0)
	bz["severity"] = 1.0
	var sb := AtmosphereApplier.sky_haze_for(bz, 0.0)
	var cb: Color = sb["haze_color"]
	_check("a blizzard's sky is white-grey, not blue",
		cb.r > 0.8 and absf(cb.b - cb.r) < 0.08 and float(sb["veil"]) > 0.95)
	var night := AtmosphereApplier.sky_haze_for(bz, 1.0)
	var vn: Color = night["veil_color"]
	_check("at night its veil is dark", maxf(vn.r, maxf(vn.g, vn.b)) < 0.12)
	var smoke := _profile("wildfire_smoke", 1.0)
	smoke["severity"] = 1.0
	var lifted := AtmosphereApplier.lift_sky_color(smoke["haze_color"] as Color)
	var ss: Color = AtmosphereApplier.sky_haze_for(smoke, 0.0)["haze_color"]
	_check("a gain of 1 is the sky colour as it always was", ss.r == lifted.r and ss.g == lifted.g and ss.b == lifted.b)


# --- broken numbers ------------------------------------------------------------------------------------

func _test_nan() -> void:
	var bad := {"snow_look": NAN, "glaze_look": INF, "frost_look": -INF, "hail_look": NAN, "drift_look": NAN,
		"snowfall_look_cmh": NAN, "rain_look_mmh": INF, "sky_deck_cover": NAN, "sun_look_ceiling": NAN,
		"visibility_m": NAN}
	var look := WinterLook.of(bad)
	var fin := true
	for k: String in look.keys():
		if look[k] is float:
			fin = fin and is_finite(float(look[k]))
	_check("a look read from broken numbers is finite", fin)
	var v := WinterLook.shader_vec(look)
	_check("its shader vector is finite and in range",
		is_finite(v.x) and is_finite(v.y) and is_finite(v.z) and is_finite(v.w)
		and v.x >= 0.0 and v.x <= 1.0 and v.y <= 1.0 and v.z <= 1.0 and v.w <= 1.0)
	var all_fin := true
	for x: float in [NAN, INF, -INF, -5.0, 1e9]:
		all_fin = all_fin and is_finite(WinterLook.snow_fall_ms(x)) and is_finite(WinterLook.snow_flake_mm(x)) \
			and is_finite(WinterLook.hail_terminal_ms(x)) and is_finite(WinterLook.hail_diameter_mm(x)) \
			and is_finite(WinterLook.snow_density(x, x)) and is_finite(WinterLook.hail_density(x)) \
			and is_finite(WinterLook.sun_factor(x, x)) and is_finite(WinterLook.diamond_dust(x, x, false)) \
			and is_finite(WinterLook.hail_cover(x, x, x)) and is_finite(WinterLook.frost_mask(x, x, x, x)) \
				and is_finite(WinterLook.frost_mask(x, x, x, x, 1)) and is_finite(WinterLook.patch_level(x, 0.3) if is_finite(x) else 0.0) \
				and is_finite(WinterLook.sparkle_cells_per_m(x)) and is_finite(WinterLook.frost_ground_cover(x)) \
				and is_finite(WinterLook.shadow_ceiling({"deck_cover": x})) and is_finite(WinterLook.air_light({"sun_ceiling": x}))
		var lvx := WinterLook.light_vec({"fill": x, "sun_ceiling": x}, x, x)
		all_fin = all_fin and is_finite(lvx.x) and is_finite(lvx.y) and is_finite(lvx.z) and is_finite(lvx.w) \
			and lvx.w > 0.0 and lvx.w <= 1.0 and lvx.x >= 0.0 and lvx.x <= 1.0
		var sl := WinterLook.snow_look(x, x, Vector2(x, x), x)
		var hl := WinterLook.hail_look(x, x, Vector2(x, x))
		for d: Dictionary in [sl, hl]:
			for k: String in d.keys():
				if d[k] is float:
					all_fin = all_fin and is_finite(float(d[k]))
				elif d[k] is Vector3:
					all_fin = all_fin and is_finite((d[k] as Vector3).length())
		for id: String in HAZARDS:
			var p := WinterLook.of(_profile(id, x))
			for k: String in p.keys():
				if p[k] is float:
					all_fin = all_fin and is_finite(float(p[k]))
	_check("every rule is finite under NaN, infinity and nonsense", all_fin)
	var san := HazardState.sanitize(bad)
	_check("sanitize puts broken look fields back on the identity",
		float(san["snow_look"]) == 0.0 and float(san["sun_look_ceiling"]) == 1.0 and float(san["rain_look_mmh"]) == 0.0)


# --- tiers and wiring --------------------------------------------------------------------------------------

func _test_tiers() -> void:
	var low: Dictionary = RenderProfile.weather_look_profile(RenderProfile.QUALITY_LOW)
	var med: Dictionary = RenderProfile.weather_look_profile(RenderProfile.QUALITY_MEDIUM)
	var high: Dictionary = RenderProfile.weather_look_profile(RenderProfile.QUALITY_HIGH)
	var ultra: Dictionary = RenderProfile.weather_look_profile(RenderProfile.QUALITY_ULTRA)
	_check("Low draws under half the particles and no drift layer or ice dust",
		float(low["particles"]) < 0.5 and not bool(low["drift"]) and not bool(low["ice_dust"]))
	_check("the tiers are ordered",
		float(low["particles"]) < float(med["particles"]) and float(med["particles"]) < float(high["particles"])
		and float(high["particles"]) == 1.0 and high == ultra and bool(high["drift"]) and bool(high["hail"]))


func _test_wiring() -> void:
	var pv := _read("res://core/precipitation_vfx.gd")
	_check("precipitation stands still while the sim is paused",
		pv.contains("func _apply_pause()") and pv.contains("snow_particles.speed_scale = 0.0 if _paused else float(em[\"speed_scale\"])"))
	_check("hail bounces on the roof field and nothing else changes a lifetime",
		pv.contains("ParticleProcessMaterial.COLLISION_RIGID") and pv.contains("_hail_mat.collision_bounce = WinterLook.HAIL_BOUNCE")
		and pv.count("hail_particles.lifetime =") == 1 and pv.count("dust_particles.lifetime =") == 1)
	_check("the look only raises what the weather draws", pv.contains("WinterLook.precip_for(kind, rate_mmh, snowfall_cmh, _look)"))
	_check("in a look the snow takes the air's colour and the drops and stones the scene's light",
		pv.contains("col = _look[\"air_color\"]") and pv.contains("WinterLook.air_light(_look) if _look_on else 1.0")
		and pv.contains("_hail_mat3d.set_shader_parameter(\"pp_scene_light\", WinterLook.air_light(_look))"))
	_check("flakes wander in the shader, not by a noise per flake per step",
		not pv.contains("_snow_mat.turbulence") and pv.contains("\"pp_flutter\", 0.12 * flutter"))
	var main := _read("res://scenes/maps/main.gd")
	_check("Main publishes the look global only when it moves, and every world's first frame",
		main.contains("if v != _wx_look_pushed :") and main.contains("var _wx_look_pushed : Vector4 = Vector4( -1.0, -1.0, -1.0, -1.0 )")
		and main.contains("RenderingServer.global_shader_parameter_set( \"wx_look\", Vector4.ZERO )"))
	_check("Main never adds a shader global at runtime", not main.contains("global_shader_parameter_add"))
	_check("the snow is never drawn in still air under a blizzard",
		main.contains("wind_ms = maxf( wind_ms, float( look.get( \"wind_floor_ms\", 0.0 ) ) )")
		and float(WinterLook.of(_profile("blizzard", 1.0))["wind_floor_ms"]) > 15.0)
	var bake := _read("res://vegetation/veg_impostor_baker.gd")
	var studio := _read("res://scenes/ui/vegetation_preview_editor.gd")
	var bb := _read("res://core/terrain/building_builder.gd")
	var tl := _read("res://core/terrain/terrain_loader.gd")
	_check("the impostor bake and the Tune-look studio take no look",
		bake.contains("[\"wx_look_receive\", 0.0]") and studio.contains("mat.set_shader_parameter(\"wx_look_receive\", 0.0)"))
	_check("a building material takes the look only once the world says so",
		bb.count("mat.set_shader_parameter(\"wx_look_receive\", 0.0)") == 2
		and tl.contains("sm.set_shader_parameter(\"wx_look_receive\", 1.0)"))
	var he := _read("res://core/weather/hazard_evaluators.gd")
	var merged := 0
	for id: String in HAZARDS:
		if he.contains("s.merge(WinterLook.%s(sev), true)" % id):
			merged += 1
	_check("each of the five profiles takes its look from WinterLook", merged == 5, str(merged))


# --- who may read what ----------------------------------------------------------------------------------------

func _test_readers() -> void:
	# The hazard's look fields: only the state, the look rules, the applier
	# (sky_gain) and Main (the sun ceiling) may name them.
	var key_allowed := [
		"res://core/weather/hazard_state.gd", "res://core/weather/winter_look.gd",
		"res://core/weather/atmosphere_applier.gd", "res://scenes/maps/main.gd",
	]
	var key_off: Array = []
	var needles: Array = []
	for k: String in WinterLook.LOOK_KEYS:
		needles.append("\"%s\"" % k)
	_scan("res://", key_allowed, needles, key_off)
	_check("only the look's own files name a look field", key_off.is_empty(), str(key_off))
	# The rules themselves: only the hazard profiles and the renderers.
	var rule_allowed := [
		"res://core/weather/winter_look.gd", "res://core/weather/hazard_evaluators.gd",
		"res://core/precipitation_vfx.gd", "res://vegetation/veg_wind_debris.gd", "res://scenes/maps/main.gd", "res://core/env/cloud_sky_driver.gd",
		"res://core/snow/snow_cover_map.gd", # look only: is previewed snow drawn here?
		"res://core/snow/snow_skin.gd", # the same question, for the snow with depth
	]
	var rule_off: Array = []
	_scan("res://", rule_allowed, ["WinterLook.", "winter_look_state", "wx_look"], rule_off)
	# The bake, the studio and the two building files only switch the look OFF or ON for a material.
	var allowed_receive := ["res://vegetation/veg_impostor_baker.gd", "res://scenes/ui/vegetation_preview_editor.gd",
		"res://core/terrain/building_builder.gd", "res://core/terrain/terrain_loader.gd"]
	var real_off: Array = []
	for p: String in rule_off:
		if not (p in allowed_receive):
			real_off.append(p)
		else:
			var t := _read(p)
			if t.contains("WinterLook.") or t.contains("winter_look_state") \
					or t.replace("wx_look_receive", "").contains("wx_look"):
				real_off.append(p)
	_check("only the renderers read the look: no energy, people, water or sim file", real_off.is_empty(), str(real_off))
	var main := _read("res://scenes/maps/main.gd")
	_check("the snowpack and its readers are as they were: Main's snow cover knows no look",
		main.contains("func get_snow_amount() -> float :\n\treturn _snow_amount")
		and main.contains("_snow_amount = SeasonModel.snow_cover_from_depth( _snow_depth_m )"))


func _scan(dir_path: String, allowed: Array, needles: Array, offenders: Array) -> void:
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
				_scan(p, allowed, needles, offenders)
		elif f.ends_with(".gd") and not f.ends_with("_selftest.gd") and not (p in allowed) \
				and not p.begins_with("res://tools/"):
			var text := _read(p)
			for n: String in needles:
				if text.contains(n):
					offenders.append(p)
					break
		f = d.get_next()
	d.list_dir_end()
