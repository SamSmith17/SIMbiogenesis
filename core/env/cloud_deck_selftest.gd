extends SceneTree

## Offline deterministic selftest for CloudDeck (core/env/cloud_deck.gd).
##
## Run: Godot.exe.exe --headless --path . --script core/env/cloud_deck_selftest.gd
##
## No autoloads, no network. Pins what a screenshot cannot: the rule table (one
## canned sample per genus), the identity (a clear sky is all zeros), that the
## resolver is a pure function (same input, same deck; another hour another
## seed; another site other cells), that nothing it returns is ever NaN or Inf,
## that the layer covers overlap to the live sky cover, that convective cells
## are born, drift and die continuously, the genus ids the sky shader mirrors,
## the geometry the layered sky is drawn with (slice 3b: sunlit depression, shell
## distance) and the constants parsed out of core/env/sky_clouds.gdshaderinc.
## Slice 4a adds the tower profile (CloudDeck.tower_profile and its shader twin's
## constants), the half-resolution pass's wiring in sky.gdshader and the cells ->
## uniforms round trip.
##
## The ARCHIVE facts it encodes (measured 2026-12-04, Open-Meteo ERA5): the
## archive has cloud_cover_mid / high and weather_code but CAPE, lifted index
## and freezing level are null and its weather code never carries shower or
## thunder codes, so on an archive day convection can only come from the PROXY.
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test
## function while the suite still prints PASS.

const EXPECTED_CHECKS := 136

var _fails := 0
var _checks := 0

const SITE := 4242


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	_test_ids_and_helpers()
	_test_identity()
	_test_determinism()
	_test_rules()
	_test_archive_and_proxy()
	_test_cover()
	_test_blend()
	_test_cells()
	_test_presets_and_uniforms()
	_test_driver_helpers()
	_test_sky_geometry()
	_test_shader_mirror()
	_test_tower_profile()
	_test_towers_plumbing()
	_test_fuzz()
	_test_cost()
	_check("expected check count", _checks == EXPECTED_CHECKS,
		"ran %d, expected %d: a runtime error aborted a test function, or update EXPECTED_CHECKS" % [_checks, EXPECTED_CHECKS])
	if _fails == 0:
		print("CLOUD DECK SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("CLOUD DECK SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


## A fair-weather mid-latitude sample (39 N, a July noon); `extra` overrides.
func _s(extra: Dictionary = {}) -> Dictionary:
	var s := {
		"t_c": 24.0, "td_c": 16.0, "precip_mmh": 0.0, "showers_mmh": 0.0,
		"cc": 0.0, "cc_low": 0.0, "cc_mid": 0.0, "cc_high": 0.0,
		"sun_sin_alt": 0.8, "local_hour": 13.0, "doy": 196, "lat_deg": 39.0,
		"wind_low_ms": 3.0, "wind_low_dir": 270.0, "wind_high_ms": 8.0, "wind_high_dir": 280.0,
	}
	for k in extra.keys():
		s[k] = extra[k]
	return s


func _genera(deck: Dictionary) -> Array:
	var out: Array = []
	for l in deck["layers"]:
		out.append(int((l as Dictionary)["genus"]))
	return out


func _layer_of(deck: Dictionary, genus: int) -> Dictionary:
	for l in deck["layers"]:
		if int((l as Dictionary)["genus"]) == genus:
			return l
	return {}


func _all_zero(arr: PackedVector4Array) -> bool:
	for v in arr:
		if v != Vector4.ZERO:
			return false
	return true


func _vec_finite(arr: PackedVector4Array) -> bool:
	for v in arr:
		if not (is_finite(v.x) and is_finite(v.y) and is_finite(v.z) and is_finite(v.w)):
			return false
	return true


# ---------------------------------------------------------------------------

func _test_ids_and_helpers() -> void:
	# The sky shader mirrors these ids; never reorder.
	_check("genus ids pinned",
		CloudDeck.Genus.NONE == 0 and CloudDeck.Genus.ST == 1 and CloudDeck.Genus.SC == 2
		and CloudDeck.Genus.CU == 3 and CloudDeck.Genus.TCU == 4 and CloudDeck.Genus.CB == 5
		and CloudDeck.Genus.NS == 6 and CloudDeck.Genus.AC == 7 and CloudDeck.Genus.AS == 8
		and CloudDeck.Genus.CS == 9 and CloudDeck.Genus.CI == 10 and CloudDeck.Genus.CC == 11)
	_check("organisation ids pinned",
		CloudDeck.Org.SHEET == 0 and CloudDeck.Org.CELLS == 1 and CloudDeck.Org.ROLLS == 2
		and CloudDeck.Org.STREAKS == 3 and CloudDeck.Org.TOWERS == 4 and CloudDeck.Org.WAVES == 5)
	_check("limits", CloudDeck.MAX_LAYERS == 3 and CloudDeck.MAX_CELLS == 8
		and CloudDeck.EARTH_R_M == 6371000.0 and CloudDeck.LCL_M_PER_C == 125.0)
	# Espy 1836: 125 m per degree of dew-point depression.
	_check("LCL: 8 C depression = 1000 m", absf(CloudDeck.lcl_m(24.0, 16.0) - 1000.0) <= 1.0)
	_check("LCL clamps to 150..4000 m",
		CloudDeck.lcl_m(10.0, 10.0) == 150.0 and CloudDeck.lcl_m(40.0, 0.0) == 4000.0)
	_check("LCL with unknown inputs is finite (6 C assumed = 750 m)",
		CloudDeck.lcl_m(NAN, 5.0) == 750.0 and CloudDeck.lcl_m(INF, NAN) == 750.0)
	_check("tropopause: ~16 km tropics, 11 km at 45, 9 km polar",
		CloudDeck.tropopause_m(0.0) == 16000.0 and CloudDeck.tropopause_m(45.0) == 11000.0
		and CloudDeck.tropopause_m(85.0) == 9000.0 and CloudDeck.tropopause_m(-45.0) == 11000.0)
	var t39 := CloudDeck.tropopause_m(39.0)
	_check("tropopause at 39 N is above 11 km and falls poleward",
		t39 > 11000.0 and t39 < 16000.0 and CloudDeck.tropopause_m(60.0) < t39)
	var a := CloudDeck.site_seed(47.40, -122.20)
	_check("site seed is stable, rounds to 0.01 degree and tells sites apart",
		a == CloudDeck.site_seed(47.4004, -122.2004) and a != CloudDeck.site_seed(47.41, -122.20)
		and a != CloudDeck.site_seed(47.40, -122.19) and a > 0 and a < 0x80000000
		and CloudDeck.site_seed(NAN, INF) > 0)
	var e := CloudDeck.etages(39.0)
	_check("WMO etages: mid 2-7 km, high 5-13 km at temperate latitudes",
		float(e["mid_lo"]) == 2000.0 and absf(float(e["mid_hi"]) - 7000.0) < 400.0
		and float(e["high_lo"]) > 4500.0 and float(e["high_hi"]) < 15000.0)


func _test_identity() -> void:
	var b := CloudDeck.blank()
	_check("blank: no layers, no cells, none source, zero cover",
		(b["layers"] as Array).is_empty() and (b["cells"] as Array).is_empty()
		and b["source"] == "none" and float(b["total_cover"]) == 0.0)
	var clear := CloudDeck.resolve(_s(), 1000.0, SITE)
	_check("cc 0 resolves to no layers and no cells",
		(clear["layers"] as Array).is_empty() and (clear["cells"] as Array).is_empty()
		and float(clear["total_cover"]) == 0.0)
	_check("resolve of an empty sample is blank", CloudDeck.resolve({}, 5.0, SITE)["source"] == "none")
	var u := CloudDeck.to_uniforms(CloudDeck.blank(), 0.0)
	_check("to_uniforms(blank) layers are all zeros",
		_all_zero(u["cloud_layers_a"]) and _all_zero(u["cloud_layers_b"]))
	_check("to_uniforms(blank) cells are all zeros, count and halo 0",
		_all_zero(u["cloud_cells_a"]) and _all_zero(u["cloud_cells_b"]) and _all_zero(u["cloud_cells_c"])
		and int(u["cloud_cell_count"]) == 0 and float(u["cloud_halo"]) == 0.0)
	var u2 := CloudDeck.to_uniforms(CloudDeck.blank(), 321.0)
	_check("ground height only moves slots that are used",
		_all_zero(u2["cloud_layers_a"]) and _all_zero(u2["cloud_cells_a"]))
	_check("fixed sizes", (u["cloud_layers_a"] as PackedVector4Array).size() == CloudDeck.MAX_LAYERS
		and (u["cloud_cells_a"] as PackedVector4Array).size() == CloudDeck.MAX_CELLS)
	_check("describe(blank)", CloudDeck.describe(CloudDeck.blank()) == "Clear sky.")


func _test_determinism() -> void:
	var s := _s({"cc": 0.9, "cc_low": 0.5, "cc_mid": 0.6, "cc_high": 0.7, "cape": 700.0, "li": -2.0})
	var a := CloudDeck.resolve(s, 17000.5, SITE)
	var b := CloudDeck.resolve(s, 17000.5, SITE)
	_check("same input, same deck", var_to_str(a) == var_to_str(b))
	var c := CloudDeck.resolve(s, 17001.5, SITE)
	var seeds_differ := true
	for i in mini((a["layers"] as Array).size(), (c["layers"] as Array).size()):
		if int(a["layers"][i]["seed"]) == int(c["layers"][i]["seed"]):
			seeds_differ = false
	_check("another hour, another layer seed", seeds_differ and not (a["layers"] as Array).is_empty())
	var cb := _s({"cc": 0.8, "cc_low": 0.7, "wcode": 95, "cape": 2000.0, "precip_mmh": 5.0,
		"showers_mmh": 5.0})
	var c1 := CloudDeck.resolve(cb, 17000.5, SITE)
	var c2 := CloudDeck.resolve(cb, 17000.5, SITE + 1)
	_check("another site, other cells", not (c1["cells"] as Array).is_empty()
		and var_to_str(c1["cells"]) != var_to_str(c2["cells"]))


func _test_rules() -> void:
	# Cb: a thunderstorm code, with an anvil above 10 km at 39 N.
	var cb := CloudDeck.resolve(_s({"cc": 0.8, "cc_low": 0.7, "wcode": 95, "cape": 2000.0,
		"precip_mmh": 6.0, "showers_mmh": 6.0}), 17000.5, SITE)
	var cbl := _layer_of(cb, CloudDeck.Genus.CB)
	_check("code 95 gives a Cb layer from the model", not cbl.is_empty() and cb["source"] == "model")
	_check("Cb layer reaches the tropopause region (> 10 km) and starts at the LCL",
		float(cbl["top_m"]) > 10000.0 and absf(float(cbl["base_m"]) - 1000.0) <= 1.0)
	_check("Cb has cells with an anvil base above 7.5 km", not (cb["cells"] as Array).is_empty()
		and float(cb["cells"][0]["anvil_base_m"]) > 7500.0)
	var peak_top := 0.0
	var peak_anvil := 0.0
	for k in 60:
		for c in CloudDeck.cells_at(_s({"cc": 0.8, "cc_low": 0.7, "wcode": 95, "cape": 2000.0}),
				17000.0 + float(k) * 0.05, SITE, true):
			peak_top = maxf(peak_top, float(c["top_m"]))
			peak_anvil = maxf(peak_anvil, float(c["anvil_radius_m"]))
	_check("a Cb tower tops out above 10 km and its anvil spreads", peak_top > 10000.0 and peak_anvil > 10000.0,
		"top %.0f anvil %.0f" % [peak_top, peak_anvil])
	# CAPE > 1000 with showers also makes a Cb.
	var cb2 := CloudDeck.resolve(_s({"cc": 0.7, "cc_low": 0.6, "cape": 1500.0, "showers_mmh": 2.0,
		"precip_mmh": 2.0}), 17000.5, SITE)
	_check("CAPE 1500 with showers is a Cb", not _layer_of(cb2, CloudDeck.Genus.CB).is_empty())
	# TCu: CAPE 600 at 15:00.
	var tcu := CloudDeck.resolve(_s({"cc": 0.5, "cc_low": 0.5, "cape": 600.0, "li": -3.0,
		"local_hour": 15.0}), 17000.5, SITE)
	_check("CAPE 600 at 15:00 is a TCu with cells",
		not _layer_of(tcu, CloudDeck.Genus.TCU).is_empty() and not (tcu["cells"] as Array).is_empty())
	var tl := _layer_of(tcu, CloudDeck.Genus.TCU)
	_check("TCu top is 4-7 km above ground", float(tl["top_m"]) >= 4000.0 and float(tl["top_m"]) <= 7000.0)
	# TCu from a shower code with no thunder.
	var tcu2 := CloudDeck.resolve(_s({"cc": 0.5, "cc_low": 0.5, "wcode": 81, "showers_mmh": 1.0,
		"precip_mmh": 1.0}), 17000.5, SITE)
	_check("shower code 81 without thunder is a TCu", not _layer_of(tcu2, CloudDeck.Genus.TCU).is_empty())
	# Ns: steady rain under a low and mid overcast.
	var ns := CloudDeck.resolve(_s({"cc": 0.97, "cc_low": 0.9, "cc_mid": 0.9, "precip_mmh": 2.0,
		"cape": 20.0, "li": 3.0, "sun_sin_alt": 0.4}), 17000.5, SITE)
	var nl := _layer_of(ns, CloudDeck.Genus.NS)
	_check("2 mm/h steady, low+mid overcast, CAPE 20 is Ns", not nl.is_empty())
	_check("Ns base 500-1500 m and tops well above the freezing level estimate",
		float(nl["base_m"]) >= 500.0 and float(nl["base_m"]) <= 1500.0
		and float(nl["top_m"]) >= float(nl["base_m"]) + 1500.0)
	_check("Ns replaces the mid layer (no separate As under it)",
		_layer_of(ns, CloudDeck.Genus.AS).is_empty() and _layer_of(ns, CloudDeck.Genus.AC).is_empty())
	# Sc: a stable evening under a low deck.
	var sc := CloudDeck.resolve(_s({"cc": 0.8, "cc_low": 0.8, "cape": 20.0, "li": 3.0,
		"local_hour": 19.0, "sun_sin_alt": 0.1}), 17000.5, SITE)
	_check("a stable 19:00 with cc_low 0.8 is Sc", not _layer_of(sc, CloudDeck.Genus.SC).is_empty())
	# Cu: a fair noon with LCL 1200 m and cc_low 0.3.
	var cu := CloudDeck.resolve(_s({"cc": 0.3, "cc_low": 0.3, "t_c": 28.0, "td_c": 18.4, "cape": 200.0,
		"li": -1.0}), 17000.5, SITE)
	var cul := _layer_of(cu, CloudDeck.Genus.CU)
	_check("a fair noon with LCL 1200 m is a Cu based at the LCL",
		not cul.is_empty() and absf(float(cul["base_m"]) - 1200.0) <= 1.0)
	# St: fog-height base, saturated, stable.
	var st := CloudDeck.resolve(_s({"cc": 0.9, "cc_low": 0.9, "t_c": 8.0, "td_c": 7.6, "cape": 0.0,
		"li": 5.0, "local_hour": 6.0, "sun_sin_alt": 0.1}), 17000.5, SITE)
	var stl := _layer_of(st, CloudDeck.Genus.ST)
	_check("saturated, stable, low base is St under 300 m", not stl.is_empty() and float(stl["base_m"]) <= 300.0)
	# Mid levels.
	var as_deck := CloudDeck.resolve(_s({"cc": 0.9, "cc_mid": 0.9}), 17000.5, SITE)
	_check("cc_mid 0.9 is As (2-7 km)", not _layer_of(as_deck, CloudDeck.Genus.AS).is_empty()
		and float(_layer_of(as_deck, CloudDeck.Genus.AS)["base_m"]) >= 2000.0)
	var ac_deck := CloudDeck.resolve(_s({"cc": 0.4, "cc_mid": 0.4}), 17000.5, SITE)
	_check("cc_mid 0.4 is Ac", not _layer_of(ac_deck, CloudDeck.Genus.AC).is_empty())
	# High levels.
	var cs := CloudDeck.resolve(_s({"cc": 0.85, "cc_high": 0.85}), 17000.5, SITE)
	_check("cc_high 0.85 is Cs above 5 km", not _layer_of(cs, CloudDeck.Genus.CS).is_empty()
		and float(_layer_of(cs, CloudDeck.Genus.CS)["base_m"]) >= 5000.0)
	_check("a Cs sheet with good ice carries a 22 degree halo, and with bad ice none",
		CloudDeck.halo_of(CloudDeck.preset("cs_halo")) > 0.5
		and CloudDeck.halo_of({"layers": [{"genus": CloudDeck.Genus.CS, "cover": 0.8, "ice": 0.0}]}) == 0.0)
	_check("the resolver says how good the ice is", _layer_of(cs, CloudDeck.Genus.CS).has("ice"))
	# Good ice: cold, nothing thick below, and not often.
	var lucky := 0
	var best_h := 0.0
	var best := 0.0
	var ice_ok := true
	for k in 8760:
		var v := CloudDeck.ice_halo(SITE, 17000.0 + k, 9500.0, 3000.0, 12.0, 0.0)
		ice_ok = ice_ok and is_finite(v) and v >= 0.0 and v <= 1.0
		if v > 0.3:
			lucky += 1
		if v > best:
			best = v
			best_h = 17000.0 + k
	_check("cold ice is good enough for a halo part of the time only",
		ice_ok and lucky > 8760 * 0.05 and lucky < 8760 * 0.45, "%d of 8760 h" % lucky)
	_check("no halo from warm cloud or over a thick deck",
		CloudDeck.ice_halo(SITE, best_h, 5500.0, 4500.0, 25.0, 0.0) == 0.0
		and CloudDeck.ice_halo(SITE, best_h, 9500.0, 3000.0, 12.0, 0.8) == 0.0)
	_check("ice_halo takes a missing freezing level",
		is_finite(CloudDeck.ice_halo(SITE, best_h, 9500.0, NAN, NAN, NAN)))
	var ci_n := 0
	var cs_n := 0
	var wrong := 0
	for k in 20:
		var d := CloudDeck.resolve(_s({"cc": 0.3, "cc_high": 0.3}), 17000.5 + float(k), SITE)
		var g := _genera(d)
		if g.has(CloudDeck.Genus.CI):
			ci_n += 1
		if g.has(CloudDeck.Genus.CS):
			cs_n += 1
		if not (g.has(CloudDeck.Genus.CI) or g.has(CloudDeck.Genus.CC)):
			wrong += 1
	_check("cc_high 0.3 is Ci (sometimes rippled Cc), never Cs", cs_n == 0 and wrong == 0 and ci_n >= 8,
		"ci %d cs %d wrong %d" % [ci_n, cs_n, wrong])
	_check("the etages stack: low < mid < high bases",
		_ordered_stack(CloudDeck.resolve(_s({"cc": 0.95, "cc_low": 0.4, "cc_mid": 0.5, "cc_high": 0.6,
			"cape": 100.0, "li": 1.0}), 17000.5, SITE)))


func _ordered_stack(deck: Dictionary) -> bool:
	var layers: Array = deck["layers"]
	if layers.size() != 3:
		return false
	return float(layers[0]["base_m"]) < float(layers[1]["base_m"]) \
		and float(layers[1]["base_m"]) < float(layers[2]["base_m"])


func _test_archive_and_proxy() -> void:
	# An archive-style hour: weather code 63 (rain, never a shower or thunder
	# code), CAPE null, 8 mm/h at 16:00 in July at 26 C. Convection must come
	# from the PROXY, not from the code.
	var arch := _s({"cc": 0.9, "cc_low": 0.7, "cc_mid": 0.4, "cc_high": 0.3, "wcode": 63,
		"precip_mmh": 8.0, "t_c": 26.0, "td_c": 20.0, "local_hour": 16.0, "doy": 196})
	var d := CloudDeck.resolve(arch, 17000.5, SITE)
	_check("archive code 63 + 8 mm/h, 16:00, July, 26 C resolves convective by the proxy",
		not _layer_of(d, CloudDeck.Genus.CB).is_empty() and d["source"] == "proxy")
	_check("the proxy deck has cells (a Cb needs towers)", not (d["cells"] as Array).is_empty())
	# The same hour with the model's CAPE is a model decision.
	var model := CloudDeck.resolve(_s({"cc": 0.9, "cc_low": 0.7, "wcode": 63, "precip_mmh": 8.0,
		"showers_mmh": 8.0, "cape": 2000.0, "t_c": 26.0, "td_c": 20.0, "local_hour": 16.0}), 17000.5, SITE)
	_check("with CAPE present the decision is the model's", model["source"] == "model"
		and not _layer_of(model, CloudDeck.Genus.CB).is_empty())
	# An archive code 65 (heavy rain) must not be read as "not thunder".
	var d65 := CloudDeck.resolve(_s({"cc": 0.9, "cc_low": 0.6, "wcode": 65, "precip_mmh": 12.0,
		"t_c": 27.0, "td_c": 21.0, "local_hour": 15.0}), 17000.5, SITE)
	_check("archive code 65 with heavy afternoon rain is still convective (proxy)",
		not _layer_of(d65, CloudDeck.Genus.CB).is_empty() and d65["source"] == "proxy")
	# The proxy needs the afternoon, a warm surface and a warm season.
	var night := CloudDeck.resolve(_s({"cc": 0.9, "cc_low": 0.6, "wcode": 63, "precip_mmh": 8.0,
		"local_hour": 2.0, "sun_sin_alt": -0.5}), 17000.5, SITE)
	var winter := CloudDeck.resolve(_s({"cc": 0.9, "cc_low": 0.6, "wcode": 63, "precip_mmh": 8.0,
		"t_c": 5.0, "td_c": 4.0, "doy": 15, "lat_deg": 50.0, "local_hour": 15.0}), 17000.5, SITE)
	_check("no proxy convection at 02:00 or in a cold season",
		_layer_of(night, CloudDeck.Genus.CB).is_empty() and _layer_of(winter, CloudDeck.Genus.CB).is_empty()
		and _layer_of(night, CloudDeck.Genus.TCU).is_empty() and _layer_of(winter, CloudDeck.Genus.TCU).is_empty())
	# Total cover only (a generated year, HA live, the manual slider).
	var tot := CloudDeck.resolve(_s({"cc": 0.6}), 17000.5, SITE)
	_check("a total only is total_only, with layers", tot["source"] == "total_only"
		and not (tot["layers"] as Array).is_empty())
	var tot2 := CloudDeck.resolve({"cc": 0.9, "lat_deg": 10.0}, 17000.5, SITE)
	_check("a bare total with nothing else is still a deck", tot2["source"] == "total_only"
		and float(tot2["total_cover"]) > 0.8)


func _test_cover() -> void:
	var cases: Array = [
		_s({"cc": 0.2, "cc_low": 0.1, "cc_mid": 0.1, "cc_high": 0.05}),
		_s({"cc": 0.5, "cc_low": 0.4, "cc_mid": 0.3, "cc_high": 0.5}),
		_s({"cc": 0.8, "cc_low": 0.6, "cc_mid": 0.7, "cc_high": 0.9, "cape": 400.0}),
		_s({"cc": 0.95, "cc_low": 0.9, "cc_mid": 0.9, "cc_high": 0.9, "precip_mmh": 1.5, "cape": 30.0}),
		_s({"cc": 0.35, "cc_mid": 0.8}),
		_s({"cc": 0.6, "cc_high": 0.9}),
		_s({"cc": 0.97, "cc_low": 0.3, "cc_mid": 0.2}),
		_s({"cc": 0.1, "cc_low": 0.6, "cc_mid": 0.6}),
		_s({"cc": 0.7}),
		_s({"cc": 0.99, "cc_low": 0.1, "cc_mid": 0.1, "cc_high": 0.1}),
	]
	var worst := 0.0
	for c in cases:
		var d := CloudDeck.resolve(c, 17000.5, SITE)
		var covers: Array = []
		for l in d["layers"]:
			covers.append(float((l as Dictionary)["cover"]))
		var overlap := 1.0
		for x in covers:
			overlap *= 1.0 - float(x)
		overlap = 1.0 - overlap
		worst = maxf(worst, maxf(absf(overlap - minf(float(c["cc"]), 0.995)),
			absf(float(d["total_cover"]) - overlap)))
	_check("layer covers overlap to the supplied sky cover within 0.03", worst <= 0.03, "worst %.4f" % worst)
	# With no total, the split's own overlap stands.
	var d2 := CloudDeck.resolve(_s({"cc": NAN, "cc_low": 0.5, "cc_mid": 0.5}), 17000.5, SITE)
	_check("without a total the split is taken as it is (overlap 0.75)",
		absf(float(d2["total_cover"]) - 0.75) <= 0.03, str(d2["total_cover"]))
	# Microclimate's low_delta moves the low deck only.
	var base := CloudDeck.resolve(_s({"cc": NAN, "cc_low": 0.6, "cc_high": 0.3}), 17000.5, SITE)
	var cleared := CloudDeck.resolve(_s({"cc": NAN, "cc_low": 0.6, "cc_high": 0.3, "low_delta": -0.6}), 17000.5, SITE)
	_check("low_delta thins the low cloud and not the high",
		float(cleared["total_cover"]) < float(base["total_cover"]) - 0.2
		and not _layer_of(cleared, CloudDeck.Genus.CI).is_empty())


func _test_blend() -> void:
	var a := CloudDeck.resolve(_s({"cc": 0.3, "cc_mid": 0.3}), 17000.5, SITE)
	var b := CloudDeck.resolve(_s({"cc": 0.9, "cc_mid": 0.6, "cc_high": 0.6}), 17001.5, SITE)
	_check("blend f=0 is a, f=1 is b", var_to_str(CloudDeck.blend(a, b, 0.0)) == var_to_str(a)
		and var_to_str(CloudDeck.blend(a, b, 1.0)) == var_to_str(b))
	var prev := -1.0
	var mono := true
	for i in 11:
		var m := CloudDeck.blend(a, b, float(i) / 10.0)
		var tc := float(m["total_cover"])
		if tc < prev - 1e-9:
			mono = false
		prev = tc
	_check("blend total cover rises monotonically from a to b", mono)
	var half := CloudDeck.blend(a, b, 0.5)
	_check("a layer on one side only fades (a high deck appears at half cover)",
		not _layer_of(half, CloudDeck.Genus.CI).is_empty() or not _layer_of(half, CloudDeck.Genus.CS).is_empty()
		or not _layer_of(half, CloudDeck.Genus.CC).is_empty())
	var cu := CloudDeck.preset("fair_cu")
	var fade := CloudDeck.blend(cu, CloudDeck.blank(), 0.5)
	_check("fading to a clear sky halves the cover",
		absf(float(_layer_of(fade, CloudDeck.Genus.CU)["cover"]) - 0.175) < 1e-6)
	_check("blend with garbage f is a", var_to_str(CloudDeck.blend(a, b, NAN)) == var_to_str(a))
	var same := CloudDeck.blend(CloudDeck.preset("ac"), CloudDeck.preset("ac"), 0.5)
	_check("the same genus on both sides lerps in place (one layer)",
		(same["layers"] as Array).size() == 1)


func _test_cells() -> void:
	var s := _s({"cc": 0.8, "cc_low": 0.7, "wcode": 95, "cape": 2000.0, "precip_mmh": 4.0,
		"showers_mmh": 4.0, "wind_low_ms": 1.0, "wind_low_dir": 270.0, "wind_high_ms": 2.0,
		"wind_high_dir": 270.0})
	_check("no cells unless convective", CloudDeck.cells_at(s, 17000.5, SITE, false).is_empty())
	# Scrubbing forward and back gives the same cells at the same hours.
	var fwd: Dictionary = {}
	var h0 := 17000.0
	for k in 81:
		fwd[k] = var_to_str(CloudDeck.cells_at(s, h0 + float(k) * 0.05, SITE, true))
	var same := true
	for k in range(80, -1, -1):
		if var_to_str(CloudDeck.cells_at(s, h0 + float(k) * 0.05, SITE, true)) != fwd[k]:
			same = false
	_check("cells are the same scrubbing forward and back", same)
	# Step size over one 0.01 h tick: the cells' own travel, no pops.
	var max_step := 0.0
	var count_ok := true
	var min_count := 99
	var matched := 0
	var t := 17002.0
	while t < 17008.0:
		var c0 := CloudDeck.cells_at(s, t, SITE, true)
		var c1 := CloudDeck.cells_at(s, t + 0.01, SITE, true)
		if c0.size() > CloudDeck.MAX_CELLS or c1.size() > CloudDeck.MAX_CELLS:
			count_ok = false
		min_count = mini(min_count, c0.size())
		for x in c0:
			for y in c1:
				if int(x["id"]) == int(y["id"]):
					matched += 1
					var dx := float(y["x_m"]) - float(x["x_m"])
					var dz := float(y["z_m"]) - float(x["z_m"])
					max_step = maxf(max_step, sqrt(dx * dx + dz * dz))
		t += 0.01
	_check("a cell moves < 60 m in 0.01 h (1.4 m/s steering wind = 50 m)", matched > 100 and max_step < 60.0 \
		and max_step > 40.0, "max %.1f over %d pairs" % [max_step, matched])
	_check("never more than MAX_CELLS cells", count_ok)
	_check("a Cb hour always holds a cell (the anvil outlives the tower)", min_count >= 1, "min %d" % min_count)
	# A strong wind still moves cells only by its own travel.
	var strong := s.duplicate()
	strong["wind_low_ms"] = 15.0
	strong["wind_high_ms"] = 15.0
	var max_strong := 0.0
	var t2 := 17002.0
	while t2 < 17005.0:
		var d0 := CloudDeck.cells_at(strong, t2, SITE, true)
		var d1 := CloudDeck.cells_at(strong, t2 + 0.01, SITE, true)
		for x in d0:
			for y in d1:
				if int(x["id"]) == int(y["id"]):
					var dx2 := float(y["x_m"]) - float(x["x_m"])
					var dz2 := float(y["z_m"]) - float(x["z_m"])
					max_strong = maxf(max_strong, sqrt(dx2 * dx2 + dz2 * dz2))
		t2 += 0.01
	_check("at 15 m/s a step is the wind's travel (540 m) and no more", max_strong <= 15.0 * 36.0 * 1.001
		and max_strong >= 15.0 * 36.0 * 0.99, "%.1f" % max_strong)
	# Maturity and the anvil are 0 where a cell is born and where it ends.
	var seen: Dictionary = {}
	var last: Dictionary = {}
	var born_ok := true
	var end_ok := true
	var t3 := 17000.0
	while t3 < 17008.0:
		var cs := CloudDeck.cells_at(s, t3, SITE, true)
		var ids_now: Dictionary = {}
		for c in cs:
			var id := int(c["id"])
			ids_now[id] = true
			if not seen.has(id):
				seen[id] = true
				if t3 > 17000.1 and (float(c["maturity"]) > 0.05 or float(c["anvil_radius_m"]) > 300.0):
					born_ok = false
			last[id] = c
		for id in last.keys():
			if not ids_now.has(id) and t3 > 17000.1:
				var lc: Dictionary = last[id]
				if float(lc["maturity"]) > 0.05 or float(lc["anvil_radius_m"]) > 300.0:
					end_ok = false
				last.erase(id)
		t3 += 0.005
	_check("cells are born with maturity 0 and no anvil (nothing pops in)", born_ok and seen.size() > 5)
	_check("cells end with maturity 0 and no anvil (nothing pops out)", end_ok)
	# TCu: life under an hour, no anvil, always one about.
	var ts := _s({"cc": 0.5, "cc_low": 0.5, "cape": 600.0, "li": -3.0})
	var tmin := 99
	var tanvil := 0.0
	var tt := 17000.0
	while tt < 17010.0:
		var tc := CloudDeck.cells_at(ts, tt, SITE, true)
		tmin = mini(tmin, tc.size())
		for c in tc:
			tanvil = maxf(tanvil, float(c["anvil_radius_m"]))
		tt += 0.05
	_check("TCu cells carry no anvil and are always present", tanvil == 0.0 and tmin >= 1, "min %d" % tmin)


func _test_presets_and_uniforms() -> void:
	var want := {
		"clear": CloudDeck.Genus.NONE, "fair_cu": CloudDeck.Genus.CU, "sc_overcast": CloudDeck.Genus.SC,
		"ns_rain": CloudDeck.Genus.NS, "tcu": CloudDeck.Genus.TCU, "cb_anvil": CloudDeck.Genus.CB,
		"ac": CloudDeck.Genus.AC, "as": CloudDeck.Genus.AS, "cs_halo": CloudDeck.Genus.CS,
		"ci": CloudDeck.Genus.CI,
	}
	var all_named := true
	var all_forced := true
	var all_finite := true
	for name in CloudDeck.PRESET_NAMES:
		var d := CloudDeck.preset(name)
		var g := _genera(d)
		var expect: int = want[name]
		if expect == CloudDeck.Genus.NONE:
			if not g.is_empty():
				all_named = false
		elif not g.has(expect):
			all_named = false
		if d["source"] != "forced":
			all_forced = false
		var u := CloudDeck.to_uniforms(d, 50.0)
		if not (_vec_finite(u["cloud_layers_a"]) and _vec_finite(u["cloud_cells_a"])
				and _vec_finite(u["cloud_cells_b"]) and is_finite(float(u["cloud_halo"]))):
			all_finite = false
	_check("every preset carries its named genus", all_named and CloudDeck.PRESET_NAMES.size() == 10)
	_check("presets are forced decks and their uniforms are finite", all_forced and all_finite)
	_check("an unknown preset is the identity", var_to_str(CloudDeck.preset("nonsense")) == var_to_str(CloudDeck.blank()))
	var cb := CloudDeck.preset("cb_anvil")
	var u := CloudDeck.to_uniforms(cb, 100.0)
	var la: PackedVector4Array = u["cloud_layers_a"]
	_check("uniforms: layer slot 0 is (genus id, base + ground, top + ground, cover)",
		int(la[0].x) == CloudDeck.Genus.CB and la[0].y == 1300.0 and la[0].z == 10600.0 and absf(la[0].w - 0.55) < 1e-6)
	_check("uniforms: cell count and the anvil fields pack",
		int(u["cloud_cell_count"]) == 2 and (u["cloud_cells_b"] as PackedVector4Array)[0].z == 28000.0
		and (u["cloud_cells_b"] as PackedVector4Array)[0].y == 8600.0)
	_check("uniforms: the halo is only for a high ice sheet",
		float(CloudDeck.to_uniforms(CloudDeck.preset("cs_halo"), 0.0)["cloud_halo"]) > 0.5
		and float(CloudDeck.to_uniforms(CloudDeck.preset("fair_cu"), 0.0)["cloud_halo"]) == 0.0
		and float(CloudDeck.to_uniforms(CloudDeck.preset("ci"), 0.0)["cloud_halo"]) < 0.2)
	var words := CloudDeck.describe(CloudDeck.preset("fair_cu"))
	_check("describe names the genus and its height", words.begins_with("Cumulus at 1.3 km"), words)
	var mixed := CloudDeck.resolve(_s({"cc": 0.9, "cc_low": 0.3, "cc_high": 0.5, "cape": 100.0, "li": 1.0}), 17000.5, SITE)
	var dtext := CloudDeck.describe(mixed)
	_check("describe lists the layers low to high and says how they were inferred",
		dtext.contains(" at ") and dtext.contains("km") and dtext.contains("model"), dtext)


func _test_driver_helpers() -> void:
	var G := CloudDeck.Genus
	var map_ok := true
	for g in [G.ST, G.SC, G.CU, G.TCU, G.CB, G.NS]:
		map_ok = map_ok and CloudDeck.etage_of(g) == 0
	for g in [G.AC, G.AS]:
		map_ok = map_ok and CloudDeck.etage_of(g) == 1
	for g in [G.CS, G.CI, G.CC]:
		map_ok = map_ok and CloudDeck.etage_of(g) == 2
	_check("etage_of: low / mid / high by genus", map_ok and CloudDeck.etage_of(G.NONE) == 0)
	var deck := {
		"layers": [
			{"genus": G.CU, "base_m": 1200.0, "top_m": 2000.0, "cover": 0.4, "org": CloudDeck.Org.CELLS, "seed": 11},
			{"genus": G.AC, "base_m": 4500.0, "top_m": 5000.0, "cover": 0.3, "org": CloudDeck.Org.CELLS, "seed": 22},
			{"genus": G.CI, "base_m": 9000.0, "top_m": 10000.0, "cover": 0.5, "org": CloudDeck.Org.STREAKS, "seed": 33},
		],
		"cells": [], "source": "model", "inferred": true, "total_cover": 0.0,
	}
	deck["cells"] = (CloudDeck.preset("cb_anvil")["cells"] as Array).slice(0, 2)
	deck["total_cover"] = 1.0 - (1.0 - 0.4) * (1.0 - 0.3) * (1.0 - 0.5)
	var ec := CloudDeck.etage_covers(deck)
	_check("etage_covers: the largest cover of each etage",
		absf(ec.x - 0.4) < 1e-6 and absf(ec.y - 0.3) < 1e-6 and absf(ec.z - 0.5) < 1e-6)
	var rs := CloudDeck.rescale_cover(deck, 0.5)
	_check("rescale_cover: the overlap total becomes the target, genera and order kept",
		absf(float(rs["total_cover"]) - 0.5) < 0.01 and _genera(rs) == [G.CU, G.AC, G.CI]
		and float(_layer_of(rs, G.CU)["cover"]) < 0.4 and float(deck["layers"][0]["cover"]) == 0.4)
	_check("rescale_cover: no layers, or already there, returns the deck; target 0 clears it and its cells",
		CloudDeck.rescale_cover(CloudDeck.blank(), 0.8)["layers"].is_empty()
		and CloudDeck.rescale_cover(deck, float(deck["total_cover"])) == deck
		and (CloudDeck.rescale_cover(deck, 0.0)["layers"] as Array).is_empty()
		and (CloudDeck.rescale_cover(deck, 0.0)["cells"] as Array).is_empty())
	var hi := CloudDeck.scale_high_cover(deck, 0.5)
	_check("scale_high_cover: only the high layers scale (capped at 1); 1.0 is the identity",
		absf(float(_layer_of(hi, G.CI)["cover"]) - 0.25) < 1e-6 and float(_layer_of(hi, G.CU)["cover"]) == 0.4
		and float(_layer_of(CloudDeck.scale_high_cover(deck, 2.0), G.CI)["cover"]) == 1.0
		and CloudDeck.scale_high_cover(deck, 1.0) == deck and (CloudDeck.scale_high_cover(deck, 0.0)["layers"] as Array).size() == 2)
	var u := CloudDeck.to_uniforms(deck, 30.0)
	var la: PackedVector4Array = u["cloud_layers_a"]
	var lb: PackedVector4Array = u["cloud_layers_b"]
	_check("packing contract: layers 3 x vec4 twice, cells 8 x vec4 three times, a count and a halo",
		la.size() == 3 and lb.size() == 3 and (u["cloud_cells_a"] as PackedVector4Array).size() == 8
		and (u["cloud_cells_b"] as PackedVector4Array).size() == 8 and (u["cloud_cells_c"] as PackedVector4Array).size() == 8
		and u["cloud_cell_count"] is int and u["cloud_halo"] is float and u.size() == 7)
	var rt := true
	for i in 3:
		var l: Dictionary = deck["layers"][i]
		rt = rt and int(la[i].x) == int(l["genus"]) and la[i].y == 30.0 + float(l["base_m"]) and la[i].z == 30.0 + float(l["top_m"]) and absf(la[i].w - float(l["cover"])) < 1e-6 and int(lb[i].x) == int(l["org"]) and lb[i].y >= 0.0 and lb[i].y <= 1.0
	_check("packing contract: a 3-layer deck round-trips genus, base, top, cover and organisation", rt)
	var ca: PackedVector4Array = u["cloud_cells_a"]
	var cc: PackedVector4Array = u["cloud_cells_c"]
	var cells_ok := int(u["cloud_cell_count"]) == 2 and int(cc[0].x) == G.CB and int(cc[1].x) == G.TCU and ca[0].w > ca[0].z and ca[2] == Vector4.ZERO and ca[7] == Vector4.ZERO
	_check("packing contract: two cells fill slots 0 and 1, the rest stay zero", cells_ok)
	var ec2 := CloudDeck.etage_covers(CloudDeck.preset("cb_anvil"))
	_check("etage_covers of a storm: the cloud is in the low etage", ec2.x > 0.4 and ec2.y == 0.0 and ec2.z == 0.0, str(ec2))


## The geometry the sky shader draws the layers with (slice 3b).
func _test_sky_geometry() -> void:
	_check("HALO_DEG is the 22 degree halo's inner edge", absf(CloudDeck.HALO_DEG - 21.84) < 1e-9)
	var d10 := CloudDeck.sunlit_depression_deg(10000.0)
	var d3 := CloudDeck.sunlit_depression_deg(3000.0)
	_check("a cloud 10 km up is lit until the sun is ~3.2 degrees down", absf(d10 - 3.21) < 0.02, "%.3f" % d10)
	_check("a cloud 3 km up until ~1.76 degrees", absf(d3 - 1.76) < 0.01, "%.3f" % d3)
	_check("sunlit depression: 0 on the ground, finite for garbage, rising with height",
		CloudDeck.sunlit_depression_deg(0.0) == 0.0 and CloudDeck.sunlit_depression_deg(-50.0) == 0.0
		and CloudDeck.sunlit_depression_deg(NAN) == 0.0 and d10 > d3
		and CloudDeck.sunlit_depression_deg(1000.0) < d3)
	# The arctangent the shader uses is the same angle.
	var r := CloudDeck.EARTH_R_M
	var at10 := rad_to_deg(atan(sqrt(10000.0 * (2.0 * r + 10000.0)) / r))
	_check("the shader's arctangent form is the same angle", absf(at10 - d10) < 1e-6, "%.6f vs %.6f" % [at10, d10])
	_check("shell distance straight up is the height",
		absf(CloudDeck.shell_distance_m(90.0, 1300.0) - 1300.0) < 0.01
		and absf(CloudDeck.shell_distance_m(90.0, 9000.0) - 9000.0) < 0.01)
	var hz := CloudDeck.shell_distance_m(0.0, 10000.0)
	_check("shell distance at the horizon is sqrt(2 R h + h^2)",
		absf(hz - sqrt(2.0 * r * 10000.0 + 10000.0 * 10000.0)) < 0.5 and absf(hz - 357099.0) < 200.0, "%.0f" % hz)
	var mono := true
	var last := INF
	for e in [0.0, 1.0, 2.0, 5.0, 10.0, 20.0, 45.0, 70.0, 90.0]:
		var t := CloudDeck.shell_distance_m(e, 2000.0)
		if not (t < last) or t < 2000.0 - 0.01:
			mono = false
		last = t
	_check("shell distance falls as the ray climbs and is never under the height", mono)
	# The hit point really is on the shell: |eye * t - centre| = R + h.
	var on_shell := true
	for e in [-2.0, 0.0, 3.0, 30.0, 90.0]:
		var t := CloudDeck.shell_distance_m(e, 5000.0)
		var er := deg_to_rad(e)
		var x := t * cos(er)
		var y := t * sin(er) + r
		if absf(sqrt(x * x + y * y) - (r + 5000.0)) > 0.05:
			on_shell = false
	_check("the hit point is on the shell (also a little below the horizontal)", on_shell)
	_check("shell distance: 0 for a shell at or under the ground, finite for garbage",
		CloudDeck.shell_distance_m(30.0, 0.0) == 0.0 and CloudDeck.shell_distance_m(30.0, -10.0) == 0.0
		and CloudDeck.shell_distance_m(NAN, NAN) == 0.0 and is_finite(CloudDeck.shell_distance_m(NAN, 1000.0)))


const INC_PATH := "res://core/env/sky_clouds.gdshaderinc"
## The per-genus cover functions and the mirrored ids moved here byte for byte (slice 6a); read with the include.
const COVER_PATH := "res://core/env/sky_clouds_cover.gdshaderinc"
const SKY_PATH := "res://core/env/sky.gdshader"


func _int_after(src: String, key: String) -> int:
	var at := src.find(key)
	if at < 0:
		return -999
	return src.substr(at + key.length(), 12).get_slice(";", 0).strip_edges().to_int()


func _float_after(src: String, key: String) -> float:
	var at := src.find(key)
	if at < 0:
		return NAN
	return src.substr(at + key.length(), 16).get_slice(";", 0).strip_edges().to_float()


## The sky shader's include carries the same ids and constants (parsed from
## the file: nothing headless can compile it).
func _test_shader_mirror() -> void:
	var inc := FileAccess.get_file_as_string(INC_PATH) + FileAccess.get_file_as_string(COVER_PATH)
	var sky := FileAccess.get_file_as_string(SKY_PATH)
	_check("the layered-cloud include and the sky shader are there", not inc.is_empty() and not sky.is_empty())
	var ids_ok := true
	var bad := PackedStringArray()
	for nm: String in CloudDeck.Genus.keys():
		if _int_after(inc, "const int CL_GENUS_%s =" % nm) != int(CloudDeck.Genus[nm]):
			ids_ok = false
			bad.append(nm)
	_check("the shader's genus ids are CloudDeck.Genus", ids_ok and CloudDeck.Genus.size() == 12, ", ".join(bad))
	var org_ok := true
	for nm: String in CloudDeck.Org.keys():
		if _int_after(inc, "const int CL_ORG_%s =" % nm) != int(CloudDeck.Org[nm]):
			org_ok = false
	_check("the shader's organisation ids are CloudDeck.Org", org_ok and CloudDeck.Org.size() == 6)
	_check("the shader's Earth radius and halo angle are CloudDeck's",
		absf(_float_after(inc, "const float CL_EARTH_R_KM =") * 1000.0 - CloudDeck.EARTH_R_M) < 0.5
		and absf(_float_after(inc, "const float CL_HALO_DEG =") - CloudDeck.HALO_DEG) < 1e-6)
	# cl_etage: each "if( ... ) return N;" line names the genera of etage N; the rest are 0.
	var at := inc.find("int cl_etage( int genus )")
	var body := inc.substr(at, inc.find("}", at) - at) if at >= 0 else ""
	var etage_ok := at >= 0
	for nm: String in CloudDeck.Genus.keys():
		var got := 0
		for line in body.split("\n"):
			if line.contains("CL_GENUS_%s " % nm) and line.contains("return"):
				got = line.get_slice("return", 1).get_slice(";", 0).strip_edges().to_int()
		if got != CloudDeck.etage_of(int(CloudDeck.Genus[nm])):
			etage_ok = false
	_check("the shader's cl_etage is CloudDeck.etage_of for every genus", etage_ok)
	# The sky shader: the include sits after the noise it calls and before sky(),
	# and the layered path is taken from tier 1 up, never in the cubemap pass.
	var inc_line := "#include \"%s\"" % INC_PATH
	var i_inc := sky.find(inc_line)
	_check("sky.gdshader includes it after the noise functions and before sky()",
		i_inc > sky.find("float gen_cirrus_noise(") and sky.find("float gen_cirrus_noise(") > 0
		and i_inc > sky.find("#include \"res://core/env/sky_noise_value.gdshaderinc\"") and i_inc < sky.find("void sky()"))
	var i_branch := sky.find("if( cloud_detail >= 1 && !AT_CUBEMAP_PASS )")
	_check("the layered path is tier 1 and up, never the radiance cubemap pass",
		i_branch > sky.find("void sky()") and sky.find("clouds_layered(", i_branch) > i_branch
		and sky.find("//////////////////// CIRRUS") > i_branch and sky.find("//////////////////// CLOUDS //") > i_branch
		and sky.find("//////////////////// RAINBOW") > sky.find("//////////////////// CLOUDS //")
		and sky.find("//////////////////// HAZARD VEIL") > sky.find("//////////////////// RAINBOW"))
	# Every uniform the include reads is declared in the sky shader (the cells and the towers'
	# noise volume since slice 4b).
	var missing := PackedStringArray()
	for u in ["cloud_layers_a", "cloud_layers_b", "cloud_layer_drift_m", "cloud_halo", "cloud_ground_y",
			"cloud_cells_a", "cloud_cells_b", "cloud_cells_c", "cloud_cell_count", "cloud_noise3d", "cloud_detail",
			"clouds_top_color", "clouds_bottom_color", "storm_cloud_color", "clouds_weight", "cirrus_direction",
			"cirrus_scale", "cirrus_stretch", "horizon_height", "hazard_haze"]:
		if not inc.contains(u) or (not sky.contains(" %s " % u) and not sky.contains(" %s[" % u) and not sky.contains(" %s;" % u)):
			missing.append(u)
	_check("every uniform the include reads is declared in sky.gdshader", missing.is_empty(), ", ".join(missing))
	_check("the include declares no uniform; it reads the cells and the noise volume (slice 4b)",
		not inc.contains("\nuniform ") and inc.contains("cloud_cells_a[") and inc.contains("cloud_cell_count")
		and inc.contains("textureLod( cloud_noise3d,"))


# ---------------------------------------------------------------------------
# Convective towers, slice 4a: the profile, the sky shader's wiring, the cells
# ---------------------------------------------------------------------------

func _profile_max(genus: int, m: float, h0: float, h1: float) -> float:
	var best := 0.0
	var steps := 200
	for i in steps + 1:
		var h := h0 + (h1 - h0) * float(i) / float(steps)
		if h >= 1.0:
			break
		best = maxf(best, CloudDeck.tower_profile(genus, h, m))
	return best


func _profile_integral(genus: int, m: float) -> float:
	var steps := 400
	var sum := 0.0
	for i in steps:
		sum += CloudDeck.tower_profile(genus, (float(i) + 0.5) / float(steps), m)
	return sum / float(steps)


func _test_tower_profile() -> void:
	var G := CloudDeck.Genus
	for g in [G.TCU, G.CB]:
		var nm: String = "TCu" if g == G.TCU else "Cb"
		_check("%s profile: 0 at and above the top, 0 below the base" % nm,
			CloudDeck.tower_profile(g, 1.0, 1.0) == 0.0 and CloudDeck.tower_profile(g, 1.7, 1.0) == 0.0
			and CloudDeck.tower_profile(g, -0.01, 1.0) == 0.0
			and CloudDeck.tower_profile(g, 0.0, 1.0) > 0.5 and CloudDeck.tower_profile(g, 0.999, 1.0) < 0.2)
		_check("%s profile: the integral rises with maturity (0.2, 0.5, 1.0)" % nm,
			_profile_integral(g, 0.2) < _profile_integral(g, 0.5) and _profile_integral(g, 0.5) < _profile_integral(g, 1.0),
			"%.3f %.3f %.3f" % [_profile_integral(g, 0.2), _profile_integral(g, 0.5), _profile_integral(g, 1.0)])
	var wide_h := 0.0
	var wide_v := 0.0
	for i in 100:
		var h := float(i) / 100.0
		var v := CloudDeck.tower_profile(G.TCU, h, 1.0)
		if v > wide_v:
			wide_v = v
			wide_h = h
	_check("TCu is widest in the lower half, at about a third of the way up, at full width",
		wide_h < 0.5 and absf(wide_h - 0.33) < 0.05 and absf(wide_v - 1.0) < 0.02, "h %.2f v %.3f" % [wide_h, wide_v])
	_check("TCu closes in a dome: the top fifth is narrower than the widest part",
		_profile_max(G.TCU, 1.0, 0.8, 1.0) < 0.9 * wide_v)
	var stem := _profile_max(G.CB, 1.0, 0.0, 0.6)
	var top := _profile_max(G.CB, 1.0, 0.8, 1.0)
	_check("Cb at maturity 1 bulges for the anvil above 0.8 of its height, past its stem",
		top > stem and top > 1.2, "stem %.2f top %.2f" % [stem, top])
	_check("that bulge drops to nothing at the top", CloudDeck.tower_profile(G.CB, 0.9999, 1.0) < 0.1 and CloudDeck.tower_profile(G.CB, 0.95, 1.0) < top)
	var stem_y := _profile_max(G.CB, 0.2, 0.0, 0.6)
	var top_y := _profile_max(G.CB, 0.2, 0.8, 1.0)
	_check("Cb at maturity 0.2 has no bulge (it looks like a towering cumulus)",
		top_y < stem_y and stem_y <= 1.0, "stem %.2f top %.2f" % [stem_y, top_y])
	var others_zero := true
	for g in [G.NONE, G.ST, G.SC, G.CU, G.NS, G.AC, G.AS, G.CS, G.CI, G.CC, -3, 99]:
		for h in [0.0, 0.2, 0.5, 0.9]:
			if CloudDeck.tower_profile(g, h, 1.0) != 0.0:
				others_zero = false
	_check("every other genus has no tower", others_zero)
	var finite_ok := true
	for g in [G.TCU, G.CB, G.CU]:
		for h in [NAN, INF, -INF, 0.5, 1e30, -1e30]:
			for m in [NAN, INF, -INF, 0.0, 1.0, 7.0, -2.0]:
				var v := CloudDeck.tower_profile(g, h, m)
				if not is_finite(v) or v < 0.0:
					finite_ok = false
	_check("the profile is finite and never negative for any input", finite_ok)
	_check("a non-finite h is 0 and a non-finite maturity counts as full",
		CloudDeck.tower_profile(G.TCU, NAN, 1.0) == 0.0 and CloudDeck.tower_profile(G.CB, INF, 1.0) == 0.0
		and CloudDeck.tower_profile(G.CB, 0.9, NAN) == CloudDeck.tower_profile(G.CB, 0.9, 1.0))


## The sky shader's wiring for the half-resolution pass, the TOWER_* mirror and the
## cells -> uniforms round trip (parsed from the files: nothing headless can compile a shader).
func _test_towers_plumbing() -> void:
	var inc := FileAccess.get_file_as_string(INC_PATH) + FileAccess.get_file_as_string(COVER_PATH)
	var sky := FileAccess.get_file_as_string(SKY_PATH)
	var consts: Dictionary = (load("res://core/env/cloud_deck.gd") as GDScript).get_script_constant_map()
	var tower_n := 0
	var bad := PackedStringArray()
	for k: String in consts.keys():
		if k.begins_with("TOWER_"):
			tower_n += 1
			var twin := _float_after(inc, "const float CL_%s =" % k)
			if not is_finite(twin) or absf(twin - float(consts[k])) > 1e-6:
				bad.append(k)
	_check("every TOWER_* constant equals its CL_TOWER_* twin in the include", tower_n >= 18 and bad.is_empty(),
		"%d constants; off: %s" % [tower_n, ", ".join(bad)])
	_check("the include has cl_tower_profile and both tower renderers",
		inc.contains("float cl_tower_profile( int genus, float h_norm, float maturity )")
		and inc.contains("vec4 cl_towers_traced( vec3 eye, vec3 cam_pos, vec3 sun_dir, float sun_dist )")
		and inc.contains("vec4 cl_towers_flat( vec3 eye, vec3 cam_pos, vec3 sun_dir, float sun_dist )")
		and inc.contains("float cl_stem_field(") and inc.contains("float cl_anvil_density(")
		and inc.contains("vec2 cl_tower_entry(") and inc.contains("vec4 cl_tower_finish("))
	_check("the anvil's depth is one number in both files",
		absf(_float_after(inc, "const float CL_ANVIL_DEPTH_KM =") * 1000.0 - CloudDeck.CB_ANVIL_DEPTH_M) < 1e-3)
	_check("sky.gdshader asks for the half-resolution pass (slice 4b: sharper towers) and reads its two built-ins",
		sky.contains("\nrender_mode use_half_res_pass;") and sky.contains("AT_HALF_RES_PASS")
		and sky.contains("HALF_RES_COLOR") and not sky.contains("QUARTER_RES"))
	_check("sky.gdshader declares the 3D noise sampler",
		sky.contains("uniform sampler3D cloud_noise3d"))
	# The half-resolution branch draws the towers at every tier (traced from tier 2, flat below)
	# and writes nothing with no cell or in the cubemap pass. The main pass hands what it drew
	# to clouds_layered from tier 1; tier 0 lays it under the old cloud blocks.
	var i_sky := sky.find("void sky()")
	var i_q := sky.find("if( AT_HALF_RES_PASS )", i_sky)
	var i_off := sky.find("if( AT_CUBEMAP_PASS || cloud_cell_count == 0 )", i_q)
	var i_branch := sky.find("if( cloud_detail >= 1 && !AT_CUBEMAP_PASS )", i_sky)
	var i_lay := sky.find("COLOR = clouds_layered(", i_branch)
	var i_read := sky.find("_tw = HALF_RES_COLOR;", i_branch)
	var i_t0 := sky.find("vec4 _tw0 = HALF_RES_COLOR;", i_lay)
	var i_traced := sky.find("_tw = cl_towers_traced(", i_q)
	var i_flat := sky.find("_tw = cl_towers_flat(", i_q)
	_check("the half-resolution branch is the first thing in sky() and writes nothing under its conditions",
		i_q > i_sky and i_off > i_q and i_off < sky.find("float time =", i_sky)
		and sky.substr(i_off, 160).contains("ALPHA = 0.0"))
	_check("that branch traces the towers from tier 2 and draws the flat ones below it",
		i_traced > i_off and i_flat > i_traced and i_flat < sky.find("float time =", i_sky)
		and sky.substr(i_off, i_traced - i_off).contains("if( cloud_detail >= 2 )"))
	_check("the layered branch hands the half-resolution towers to clouds_layered when there are cells",
		i_lay > i_branch and i_read > i_branch and i_read < i_lay
		and sky.substr(i_branch, i_read - i_branch).contains("if( cloud_cell_count > 0 )")
		and sky.substr(i_lay, 260).contains("_tw, _tw_th,"))
	_check("tier 0 lays the towers under the old blocks, with cells and outside the cubemap pass",
		i_t0 > i_lay and i_t0 < sky.find("//////////////////// CIRRUS", i_branch)
		and sky.substr(i_t0 - 260, 260).contains("if( cloud_cell_count > 0 && !AT_CUBEMAP_PASS )")
		and sky.substr(i_t0, 400).contains("COLOR = mix( COLOR, _tw0.rgb, _tw0.a );"))
	# A sky() may not `return`: no `return` token in its body (comments stripped).
	var in_sky := sky.substr(i_sky)
	var has_return := false
	for line in in_sky.split("\n"):
		var code: String = line.get_slice("//", 0)
		var re := RegEx.new()
		re.compile("\\breturn\\b")
		if re.search(code) != null:
			has_return = true
	_check("sky() has no return statement", i_sky > 0 and not has_return)
	# The cells -> uniforms round trip: each slot gives its cell back, the rest are zero.
	var gy := 123.0
	var ok := true
	var detail := ""
	for nm in ["cb_anvil", "tcu"]:
		var deck := CloudDeck.preset(nm)
		var cells: Array = deck["cells"]
		var u := CloudDeck.to_uniforms(deck, gy)
		var ca: PackedVector4Array = u["cloud_cells_a"]
		var cb: PackedVector4Array = u["cloud_cells_b"]
		var cc: PackedVector4Array = u["cloud_cells_c"]
		if int(u["cloud_cell_count"]) != cells.size() or cells.size() < 2:
			ok = false
			detail += "%s count " % nm
		for i in CloudDeck.MAX_CELLS:
			if i < cells.size():
				var c: Dictionary = cells[i]
				var ab := float(c["anvil_base_m"])
				var want_a := Vector4(float(c["x_m"]), float(c["z_m"]), gy + float(c["base_m"]), gy + float(c["top_m"]))
				var want_b := Vector4(float(c["radius_m"]), gy + ab if ab > 0.0 else 0.0,
					float(c["anvil_radius_m"]), float(c["maturity"]))
				var want_c := Vector4(float(int(c["genus"])), float(int(c["id"]) & 0xFFFF) / 65535.0, 0.0, 0.0)
				if not _near4(ca[i], want_a) or not _near4(cb[i], want_b) or not _near4(cc[i], want_c):
					ok = false
					detail += "%s slot %d " % [nm, i]
			elif ca[i] != Vector4.ZERO or cb[i] != Vector4.ZERO or cc[i] != Vector4.ZERO:
				ok = false
				detail += "%s unused %d " % [nm, i]
	_check("cells -> uniforms: every cell comes back exactly from its slot, unused slots are zero", ok, detail)
	_check("cells -> uniforms: the Cb preset has a Cb cell with an anvil and a TCu cell with none",
		int((CloudDeck.preset("cb_anvil")["cells"] as Array)[0]["genus"]) == CloudDeck.Genus.CB
		and float((CloudDeck.preset("cb_anvil")["cells"] as Array)[0]["anvil_radius_m"]) > float((CloudDeck.preset("cb_anvil")["cells"] as Array)[0]["radius_m"])
		and float((CloudDeck.to_uniforms(CloudDeck.preset("cb_anvil"), gy)["cloud_cells_b"] as PackedVector4Array)[1].y) == 0.0)


func _near4(a: Vector4, b: Vector4) -> bool:
	return absf(a.x - b.x) <= 1e-3 + 1e-5 * absf(b.x) and absf(a.y - b.y) <= 1e-3 + 1e-5 * absf(b.y) \
		and absf(a.z - b.z) <= 1e-3 + 1e-5 * absf(b.z) and absf(a.w - b.w) <= 1e-3 + 1e-5 * absf(b.w)


func _test_fuzz() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261204
	var keys := ["t_c", "td_c", "precip_mmh", "showers_mmh", "cc", "cc_low", "cc_mid", "cc_high", "cape",
		"li", "fzl_m", "wcode", "sun_sin_alt", "local_hour", "doy", "lat_deg", "wind_low_ms", "wind_low_dir",
		"wind_high_ms", "wind_high_dir", "low_delta"]
	var finite_ok := true
	var struct_ok := true
	var cells_ok := true
	var uniforms_ok := true
	var text_ok := true
	var blend_ok := true
	var prev: Dictionary = {}
	for run in 200:
		var s: Dictionary = {}
		for k in keys:
			var r := rng.randi_range(0, 9)
			if r == 0:
				continue    # missing
			elif r == 1:
				s[k] = NAN
			elif r == 2:
				s[k] = INF if rng.randf() < 0.5 else -INF
			elif r == 3:
				s[k] = rng.randf_range(-500.0, 500.0)
			elif r == 4:
				s[k] = "garbage"
			else:
				s[k] = rng.randf_range(0.0, 1.0) * (100.0 if k in ["cape", "t_c"] else 1.0)
		var abs_h := rng.randf_range(10000.0, 80000.0) if rng.randf() < 0.9 else NAN
		var d := CloudDeck.resolve(s, abs_h, rng.randi())
		if not _deck_finite(d):
			finite_ok = false
		var layers: Array = d["layers"]
		if layers.size() > CloudDeck.MAX_LAYERS:
			struct_ok = false
		var last_base := -1.0
		for l in layers:
			var lay: Dictionary = l
			if float(lay["base_m"]) < last_base or float(lay["base_m"]) >= float(lay["top_m"]) \
					or float(lay["cover"]) < 0.0 or float(lay["cover"]) > 1.0:
				struct_ok = false
			last_base = float(lay["base_m"])
		if float(d["total_cover"]) < 0.0 or float(d["total_cover"]) > 1.0:
			struct_ok = false
		if (d["cells"] as Array).size() > CloudDeck.MAX_CELLS:
			cells_ok = false
		var forced := CloudDeck.cells_at(s, abs_h, 7, true)
		if forced.size() > CloudDeck.MAX_CELLS:
			cells_ok = false
		for c in forced:
			for k in ["x_m", "z_m", "base_m", "top_m", "radius_m", "anvil_base_m", "anvil_radius_m", "maturity"]:
				if not is_finite(float((c as Dictionary)[k])):
					cells_ok = false
		var u := CloudDeck.to_uniforms(d, rng.randf_range(-100.0, 3000.0) if run % 3 else NAN)
		if not (_vec_finite(u["cloud_layers_a"]) and _vec_finite(u["cloud_layers_b"])
				and _vec_finite(u["cloud_cells_a"]) and _vec_finite(u["cloud_cells_b"])
				and _vec_finite(u["cloud_cells_c"]) and is_finite(float(u["cloud_halo"]))):
			uniforms_ok = false
		if CloudDeck.describe(d).is_empty():
			text_ok = false
		if not prev.is_empty():
			if not _deck_finite(CloudDeck.blend(prev, d, rng.randf())):
				blend_ok = false
		prev = d
	_check("fuzz: every output is finite under NaN / Inf / garbage input (200 runs)", finite_ok)
	_check("fuzz: at most 3 layers, sorted by base, base < top, covers in 0..1", struct_ok)
	_check("fuzz: at most MAX_CELLS cells, every cell number finite", cells_ok)
	_check("fuzz: uniforms are finite (a NaN ground height too)", uniforms_ok)
	_check("fuzz: describe always says something, and a blend stays finite", text_ok and blend_ok)


func _deck_finite(d: Dictionary) -> bool:
	if not is_finite(float(d["total_cover"])):
		return false
	for l in d["layers"]:
		for k in ["base_m", "top_m", "cover"]:
			if not is_finite(float((l as Dictionary)[k])):
				return false
	for c in d["cells"]:
		for k in ["x_m", "z_m", "base_m", "top_m", "radius_m", "anvil_base_m", "anvil_radius_m", "maturity"]:
			if not is_finite(float((c as Dictionary)[k])):
				return false
	return true


func _test_cost() -> void:
	var s := _s({"cc": 0.9, "cc_low": 0.7, "cc_mid": 0.5, "cc_high": 0.4, "cape": 900.0, "li": -2.0,
		"precip_mmh": 2.0, "showers_mmh": 2.0})
	var n := 2000
	var t0 := Time.get_ticks_usec()
	for i in n:
		CloudDeck.resolve(s, 17000.0 + float(i) * 0.01, SITE)
	var us := float(Time.get_ticks_usec() - t0) / float(n)
	print("cloud deck: resolve %.1f us a call (a convective deck with cells; target < 50 us on a release build)" % us)
	_check("resolve stays far below a frame (< 1000 us a call even in a debug build)", us < 1000.0, "%.1f us" % us)
