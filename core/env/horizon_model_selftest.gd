extends SceneTree
## HorizonModel (F-042 slice 6b): the horizon's colour, band and haze thickness for the weather.
## Offline, pure. Run:
##   Godot --headless --path . --script core/env/horizon_model_selftest.gd
## Carries EXPECTED_CHECKS: a runtime error aborts a test function while PASS still prints.

const EXPECTED_CHECKS := 41
const P_SKY := "res://core/env/sky.gdshader"
const P_SKY_INC := "res://core/env/sky_clouds.gdshaderinc"
const P_COVER := "res://core/env/sky_clouds_cover.gdshaderinc"
const CLEAR := Color(0.68, 0.78, 0.94)
const UNDER := Color(0.83, 0.83, 0.94)

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	_test_identity()
	_test_deck_summary()
	_test_colour()
	_test_humidity_and_rain()
	_test_band()
	_test_mirrors()
	_check("expected check count", _checks == EXPECTED_CHECKS,
		"ran %d, expected %d: a runtime error aborted a test function, or update EXPECTED_CHECKS" % [_checks, EXPECTED_CHECKS])
	print("horizon model selftest: %d checks, %d failure(s) -> %s" % [_checks, _fails, "PASS" if _fails == 0 else "FAIL"])
	quit(1 if _fails > 0 else 0)


func _deck(layers: Array, cells: int = 0) -> Dictionary:
	var la := PackedVector4Array()
	la.resize(3)
	for i in mini(layers.size(), 3):
		la[i] = layers[i]
	return {"cloud_layers_a": la, "cloud_cell_count": cells, "cloud_ground_y": 0.0}


func _inp(deck: Dictionary, rh: float = 0.5, rain: float = 0.0, amount: float = 1.0,
		twilight: float = 0.0, night: float = 0.0) -> Dictionary:
	return {"clear_haze": CLEAR, "under_color": UNDER, "deck": deck, "rh": rh, "rain_mmh": rain,
		"amount": amount, "twilight": twilight, "night": night}


func _lum(c: Color) -> float:
	return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b


## How blue a colour is: blue over the mean of red and green (1 = neutral grey).
func _blueness(c: Color) -> float:
	return c.b / maxf((c.r + c.g) * 0.5, 1e-4)


func _test_identity() -> void:
	var G := CloudDeck.Genus
	var ns := _deck([Vector4(G.NS, 600.0, 3600.0, 1.0)])
	var off := HorizonModel.resolve(_inp(ns, 0.95, 8.0, 0.0))
	_check("amount 0 is the identity: the clear haze, untouched", (off["haze_color"] as Color) == CLEAR)
	_check("...no air tint, no density, band or height change", float(off["air"]) == 0.0 and float(off["density_mult"]) == 1.0
		and float(off["band_mult"]) == 1.0 and float(off["band_height_mult"]) == 1.0)
	var dry := HorizonModel.resolve(_inp({}, 0.5, 0.0))
	_check("a clear sky at 50 % humidity: the clear haze, no air tint", (dry["haze_color"] as Color).is_equal_approx(CLEAR)
		and float(dry["air"]) == 0.0)
	_check("...and nearly the clear day's thickness", absf(float(dry["density_mult"]) - HorizonModel.DRY_DENSITY) < 1e-6
		and float(dry["band_mult"]) == 1.0)
	var empty := HorizonModel.resolve({})
	_check("no inputs at all still answers (finite, the default haze)", (empty["haze_color"] as Color).r > 0.0
		and is_finite(float(empty["density_mult"])))
	var junk := HorizonModel.resolve(_inp({"cloud_layers_a": "nonsense"}, NAN, NAN))
	_check("garbage in, finite out", is_finite(_lum(junk["haze_color"])) and is_finite(float(junk["density_mult"]))
		and is_finite(float(junk["band_mult"])))


func _test_deck_summary() -> void:
	var G := CloudDeck.Genus
	var none := HorizonModel.deck_summary({})
	_check("no deck: no cover, grey 1", float(none["cover"]) == 0.0 and float(none["grey"]) == 1.0 and float(none["high"]) == 0.0)
	var cu := HorizonModel.deck_summary(_deck([Vector4(G.CU, 1500.0, 2500.0, 0.35)]))
	_check("fair cumulus: its cover", absf(float(cu["cover"]) - 0.35) < 1e-6)
	var ns := HorizonModel.deck_summary(_deck([Vector4(G.NS, 600.0, 3600.0, 1.0)]))
	var st := HorizonModel.deck_summary(_deck([Vector4(G.ST, 300.0, 600.0, 1.0)]))
	_check("nimbostratus is closed and much darker than thin stratus", float(ns["cover"]) > 0.99
		and float(ns["grey"]) < float(st["grey"]) - 0.2)
	_check("thin stratus keeps most of its brightness", float(st["grey"]) > 0.75)
	var ci := HorizonModel.deck_summary(_deck([Vector4(G.CI, 9000.0, 10000.0, 0.7)]))
	_check("cirrus is a high veil, not opaque cover", float(ci["cover"]) == 0.0 and absf(float(ci["high"]) - 0.7) < 1e-6)
	var tcu := Vector4(G.TCU, 1200.0, 5000.0, 0.4)
	_check("a broken tower deck with cells keeps a quarter of its cover",
		absf(float(HorizonModel.deck_summary(_deck([tcu], 3))["cover"]) - 0.4 * HorizonModel.TOWER_FIELD_COVER) < 1e-6
		and absf(float(HorizonModel.deck_summary(_deck([tcu], 0))["cover"]) - 0.4) < 1e-6)
	var both := HorizonModel.deck_summary(_deck([Vector4(G.SC, 1200.0, 1700.0, 0.5), Vector4(G.AC, 4000.0, 4400.0, 0.5)]))
	_check("two layers overlap at random", absf(float(both["cover"]) - (1.0 - (1.0 - 0.5 * 0.98) * (1.0 - 0.5 * 0.9))) < 1e-6)
	_check("shade: little under fair cumulus, nearly all from six oktas", HorizonModel.shade_amount(0.3, 0.0) < 0.25
		and HorizonModel.shade_amount(0.75, 0.0) > 0.85 and HorizonModel.shade_amount(0.0, 0.0) == 0.0
		and HorizonModel.shade_amount(1.0, 0.0) == 1.0)


func _test_colour() -> void:
	var G := CloudDeck.Genus
	var clear := HorizonModel.resolve(_inp({}))
	var st := HorizonModel.resolve(_inp(_deck([Vector4(G.ST, 300.0, 600.0, 1.0)])))
	var ns := HorizonModel.resolve(_inp(_deck([Vector4(G.NS, 600.0, 3600.0, 1.0)])))
	var cu := HorizonModel.resolve(_inp(_deck([Vector4(G.CU, 1500.0, 2500.0, 0.3)])))
	var c0: Color = clear["haze_color"]
	var c_st: Color = st["haze_color"]
	var c_ns: Color = ns["haze_color"]
	_check("THE COMPLAINT: under an overcast the horizon is grey, not the clear day's blue",
		_blueness(c_st) < 1.10 and _blueness(c_ns) < 1.10 and _blueness(c0) > 1.25,
		"clear %.2f, St %.2f, Ns %.2f" % [_blueness(c0), _blueness(c_st), _blueness(c_ns)])
	_check("nimbostratus is a dark horizon, thin stratus a light one", _lum(c_ns) < _lum(c_st) - 0.2 and _lum(c_ns) < 0.56
		and _lum(c_st) > 0.6, "St %.2f, Ns %.2f" % [_lum(c_st), _lum(c_ns)])
	_check("an overcast takes the air fully; fair cumulus barely", float(st["air"]) == 1.0 and float(ns["air"]) == 1.0
		and float(cu["air"]) < 0.25)
	_check("fair cumulus keeps a blue horizon", _blueness(cu["haze_color"]) > 1.18)
	var prev := -1.0
	var mono := true
	for i in 11:
		var r := HorizonModel.resolve(_inp(_deck([Vector4(G.SC, 1200.0, 1700.0, float(i) / 10.0)])))
		if float(r["air"]) < prev - 1e-6:
			mono = false
		prev = float(r["air"])
	_check("more cover never means less grey (monotone)", mono)
	var half := HorizonModel.resolve(_inp(_deck([Vector4(G.NS, 600.0, 3600.0, 1.0)]), 0.5, 0.0, 0.5))
	_check("the player's amount scales it (half way at 0.5)", (half["haze_color"] as Color).is_equal_approx(CLEAR.lerp(c_ns, 0.5))
		and absf(float(half["air"]) - 0.5) < 1e-6)
	var dusk := HorizonModel.resolve(_inp(_deck([Vector4(G.ST, 300.0, 600.0, 1.0)]), 0.5, 0.0, 1.0, 1.0, 0.0))
	_check("at dusk a deck's horizon is dimmer and never warm", _lum(dusk["haze_color"]) < _lum(c_st)
		and (dusk["haze_color"] as Color).r <= (dusk["haze_color"] as Color).b)
	var night := HorizonModel.resolve(_inp(_deck([Vector4(G.ST, 300.0, 600.0, 1.0)]), 0.5, 0.0, 1.0, 0.0, 1.0))
	_check("at night it is the night haze", (night["haze_color"] as Color).is_equal_approx(CLEAR.lerp(HorizonModel.NIGHT_HAZE, 1.0)))
	# The grey is the cloud underside the sky draws, pulled DECK_NEUTRAL toward neutral at the
	# same brightness, in linear light.
	var k := 0.5 * HorizonModel.DECK_AIR
	var ul := UNDER.srgb_to_linear()
	var ulum := ul.get_luminance()
	var n := HorizonModel.DECK_NEUTRAL
	var want := Color(lerpf(ul.r, ulum, n) * k, lerpf(ul.g, ulum, n) * k, lerpf(ul.b, ulum, n) * k).linear_to_srgb()
	_check("the deck's air is the underside colour x its grey, greyed, in linear light",
		HorizonModel.deck_air_color(UNDER, 0.5, 0.0, 0.0).is_equal_approx(Color(want.r, want.g, want.b, 1.0)))


func _test_humidity_and_rain() -> void:
	_check("humidity: nothing at 50 %, all of it at 95 %, a middling day when unknown",
		HorizonModel.humid_amount(0.5) == 0.0 and HorizonModel.humid_amount(0.95) == 1.0
		and HorizonModel.humid_amount(NAN) > 0.0 and HorizonModel.humid_amount(NAN) < 0.1)
	var dry := HorizonModel.resolve(_inp({}, 0.2))
	var damp := HorizonModel.resolve(_inp({}, 0.92))
	_check("damp clear air: a whiter, less blue horizon", _lum(damp["haze_color"]) > _lum(dry["haze_color"])
		and _blueness(damp["haze_color"]) < _blueness(dry["haze_color"]))
	_check("...and thicker haze", float(damp["density_mult"]) > float(dry["density_mult"]) + 0.2)
	_check("density by hand: dry, damp, and 4 mm/h of rain",
		is_equal_approx(HorizonModel.density_mult(0.0, 0.0), HorizonModel.DRY_DENSITY)
		and is_equal_approx(HorizonModel.density_mult(1.0, 0.0), HorizonModel.HUMID_DENSITY)
		and absf(HorizonModel.density_mult(1.0, 4.0) - 1.3 * (1.0 + 0.3 * pow(4.0, 0.7))) < 1e-6)
	_check("density is capped and finite for garbage", is_equal_approx(HorizonModel.density_mult(1.0, 500.0), HorizonModel.DENSITY_CAP)
		and is_finite(HorizonModel.density_mult(0.5, NAN)))
	var rain := HorizonModel.resolve(_inp({}, 0.9, 5.0))
	_check("rain greys the horizon even with no deck known", float(rain["air"]) == 1.0 and _blueness(rain["haze_color"]) < 1.10)
	var night_damp := HorizonModel.resolve(_inp({}, 0.95, 0.0, 1.0, 0.0, 1.0))
	_check("damp air does not whiten the night", (night_damp["haze_color"] as Color).is_equal_approx(CLEAR))


func _test_band() -> void:
	var G := CloudDeck.Genus
	var ns := HorizonModel.resolve(_inp(_deck([Vector4(G.NS, 600.0, 3600.0, 1.0)])))
	_check("under a deck the band is stronger and taller", float(ns["band_mult"]) > 1.4 and float(ns["band_height_mult"]) > 1.8)
	_check("band strength is capped", is_equal_approx(HorizonModel.band_strength(0.9, 1.6), HorizonModel.BAND_MAX))
	_check("a band the player switched off stays off", HorizonModel.band_strength(0.0, 1.6) == 0.0)
	_check("band strength by hand", is_equal_approx(HorizonModel.band_strength(0.45, 1.6), 0.72))


func _float_after(src: String, key: String) -> float:
	var i := src.find(key)
	if i < 0:
		return NAN
	var j := i + key.length()
	var k := j
	while k < src.length() and src[k] in " \t":
		k += 1
	var e := k
	while e < src.length() and (src[e].is_valid_int() or src[e] in ".-+e"):
		e += 1
	return src.substr(k, e - k).to_float()


func _test_mirrors() -> void:
	var inc := FileAccess.get_file_as_string(P_SKY_INC)
	var cover := FileAccess.get_file_as_string(P_COVER)
	var sky := FileAccess.get_file_as_string(P_SKY)
	var G := CloudDeck.Genus
	# The grey each genus's underside is drawn in: "grey = <x>;" after its branch in clouds_layered.
	var grey_ok := true
	var bad := PackedStringArray()
	for pair in [["genus == CL_GENUS_SC )", G.SC], ["genus == CL_GENUS_ST )", G.ST], ["genus == CL_GENUS_NS )", G.NS],
			["genus == CL_GENUS_AC )", G.AC], ["genus == CL_GENUS_AS )", G.AS]]:
		var i := inc.find("else if( " + str(pair[0]))
		var v := _float_after(inc.substr(maxi(i, 0), 600), "grey =") if i >= 0 else NAN
		if not is_finite(v) or absf(v - float(HorizonModel.GREY[pair[1]])) > 1e-6:
			grey_ok = false
			bad.append(str(pair[0]))
	_check("the sheet and cell greys are clouds_layered's", grey_ok, ", ".join(bad))
	_check("the cumulus greys are clouds_layered's (light field, heavy towers)",
		inc.contains("grey = mix( 0.76, 0.46, heavy );") and is_equal_approx(float(HorizonModel.GREY[G.CU]), 0.76)
		and is_equal_approx(float(HorizonModel.GREY[G.CB]), 0.46) and is_equal_approx(float(HorizonModel.GREY[G.TCU]), 0.46))
	_check("the opacities are cl_opacity's",
		cover.contains("if( genus == CL_GENUS_SC ) return 0.98;") and is_equal_approx(float(HorizonModel.OPACITY[G.SC]), 0.98)
		and cover.contains("if( genus == CL_GENUS_ST ) return 0.97;") and is_equal_approx(float(HorizonModel.OPACITY[G.ST]), 0.97)
		and cover.contains("if( genus == CL_GENUS_AS ) return 0.92;") and is_equal_approx(float(HorizonModel.OPACITY[G.AS]), 0.92)
		and cover.contains("if( genus == CL_GENUS_AC ) return 0.9;") and is_equal_approx(float(HorizonModel.OPACITY[G.AC]), 0.9))
	_check("the tower field cover is the cover include's",
		absf(_float_after(cover, "const float CL_TW_FIELD_COVER =") - HorizonModel.TOWER_FIELD_COVER) < 1e-6)
	_check("the sky declares the weather's airlight, and uses it only from cloud detail 1",
		sky.contains("uniform vec3 weather_air_color : source_color") and sky.contains("uniform float weather_air :")
		and sky.contains("if( weather_air > 0.001 && cloud_detail >= 1 )"))
	_check("distant cloud fades into the same airlight", inc.contains("far_col = mix( far_col, mix( weather_air_color, sky_color,"))
	var main := FileAccess.get_file_as_string("res://scenes/maps/main.gd")
	_check("Main pushes the airlight and the band from the one model", main.contains("HorizonModel.resolve( inp )")
		and main.contains("_sky_set( m, \"weather_air\"") and main.contains("HorizonModel.band_strength( horizon_haze"))
