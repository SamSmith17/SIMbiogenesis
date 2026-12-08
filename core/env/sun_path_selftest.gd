extends SceneTree

## What stands between a low sun and the clouds (F-047 slice 5; offline): SunwardSky (bearings, places, the request,
## the answer, the hour between), SunwardSkyService's keys and freshness, SunPathMath (the ray, the bands, the light),
## FarTerrain (pooling, sampling, the skyline), SkyRayMath.ridges_matter, the mirrors in the shaders and the wiring as
## text (nothing headless compiles a shader).
##   Godot --headless --path . --script core/env/sun_path_selftest.gd

const EXPECTED_CHECKS := 60
var _n := 0
var _bad := 0


func _check(what: String, ok: bool, detail: String = "") -> void:
	_n += 1
	if not ok:
		_bad += 1
		printerr("FAIL: %s  %s" % [what, detail])


func _near(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol


func _initialize() -> void:
	_places()
	_answer()
	_ray()
	_light()
	_terrain()
	_mirrors()
	if _n != EXPECTED_CHECKS:
		_bad += 1
		printerr("FAIL: %d checks ran, %d expected" % [_n, EXPECTED_CHECKS])
	print("sun path selftest: %d checks, %d failure(s) -> %s" % [_n, _bad, "PASS" if _bad == 0 else "FAIL"])
	quit(0 if _bad == 0 else 1)


func _places() -> void:
	var E := SunwardSky.Side.EVENING
	var M := SunwardSky.Side.MORNING
	_check("at the equinox the sun sets due west", _near(SunwardSky.horizon_bearing_deg(48.0, 81.0, E), 270.0, 2.0))
	_check("and rises due east", _near(SunwardSky.horizon_bearing_deg(48.0, 81.0, M), 90.0, 2.0))
	_check("in June at 48 N it sets in the north-west", _near(SunwardSky.horizon_bearing_deg(48.0, 172.0, E), 306.5, 2.0), str(SunwardSky.horizon_bearing_deg(48.0, 172.0, E)))
	_check("in December in the south-west", _near(SunwardSky.horizon_bearing_deg(48.0, 355.0, E), 233.5, 2.0))
	_check("where it never sets the bearing is still one", is_finite(SunwardSky.horizon_bearing_deg(75.0, 172.0, E)))
	var p := SunwardSky.place_at(48.4321, -122.1234, 0.0, 111.195)
	_check("111 km north is a degree of latitude", _near(p[0], 49.5, 0.13) and _near(p[1], -122.0, 0.13), str(p))
	p = SunwardSky.place_at(0.0, 179.9, 90.0, 222.0)
	_check("a place past the date line comes round", p[1] < -177.0, str(p))
	var pts := SunwardSky.places(48.4321, -122.1234, 81.0)
	_check("eight places: the morning's are east, the evening's west", pts.size() == 8 and pts[0][1] > -122.0 and pts[4][1] < -123.0 and pts[7][1] < pts[4][1])
	var url := SunwardSky.live_url(pts)
	_check("one request for all of them, to a quarter of a degree", url.count("latitude=") == 1 and url.split("latitude=")[1].split("&")[0].split(",").size() == 8 and not url.contains("48.43"))
	var now := Time.get_unix_time_from_datetime_string("2026-12-07T12:00:00")
	_check("a past month is asked for whole", SunwardSky.month_url(pts, 2024, 2, now).ends_with("start_date=2024-02-01&end_date=2024-02-29"))
	_check("the present one as far as there is", SunwardSky.month_url(pts, 2026, 12, now).ends_with("end_date=2026-12-05"))
	_check("today is live, last year a month, next year nothing", SunwardSkyService.key_for(now, now) == "live"
		and SunwardSkyService.key_for(now - 400.0 * 86400.0, now) == "2025_11" and SunwardSkyService.key_for(now + 30.0 * 86400.0, now) == "")
	_check("a finished month stays good, a running one for a day", SunwardSkyService.is_fresh("2024_02", now - 9e7 + 9e7, now)
		and SunwardSkyService.is_fresh("2026_11", now - 3600.0, now) and not SunwardSkyService.is_fresh("2026_11", Time.get_unix_time_from_datetime_string("2026-11-28T00:00:00"), now))
	_check("the live one for six hours", SunwardSkyService.is_fresh("live", now - 3600.0, now) and not SunwardSkyService.is_fresh("live", now - 30000.0, now))


func _answer() -> void:
	var all := []
	for k in 8:
		all.append({"hourly": {"time": [1000000.0, 1003600.0, 1007200.0], "cloud_cover_low": [k * 10.0, k * 10.0 + 10.0, null],
			"cloud_cover_mid": [50, 50, 50], "cloud_cover_high": [0, 100, 0]}})
	var s := SunwardSky.parse(JSON.stringify(all))
	_check("the answer reads", not s.is_empty() and int(s["n"]) == 3)
	var w := SunwardSky.way_at(s, 1001800.0, SunwardSky.Side.EVENING)
	_check("half past is half way, nearest place first", w.size() == 4 and _near((w[0] as Vector4).y, 0.45, 1e-4) and _near((w[3] as Vector4).y, 0.75, 1e-4) and _near((w[0] as Vector4).w, 0.5, 1e-4), str(w))
	_check("and knows how far off it is", (w[0] as Vector4).x == 75.0 and (w[3] as Vector4).x == 375.0)
	_check("the morning has its own places", _near((SunwardSky.way_at(s, 1000000.0, SunwardSky.Side.MORNING)[1] as Vector4).y, 0.1, 1e-4))
	_check("an hour with a hole is not known", SunwardSky.way_at(s, 1007200.0, SunwardSky.Side.EVENING).is_empty())
	_check("nor one outside", SunwardSky.way_at(s, 900000.0, 0).is_empty() and SunwardSky.way_at({}, 1000000.0, 0).is_empty() and SunwardSky.way_at(s, NAN, 0).is_empty())
	_check("rubbish reads as nothing", SunwardSky.parse("no").is_empty() and SunwardSky.parse("{}").is_empty() and SunwardSky.parse("[{},{}]").is_empty())


func _way(low: float, mid: float = 0.0, high: float = 0.0) -> Array:
	var out := []
	for k in SunwardSky.DIST_KM:
		out.append(Vector4(float(k), low, mid, high))
	return out


func _ray() -> void:
	# A cloud at 3 km loses the sun when it is 1.76 degrees down; that light touched the ground 195 km away.
	var dep := CloudDeck.sunlit_depression_deg(3000.0)
	var d := deg_to_rad(dep) * SunPathMath.EARTH_R_KM
	_check("the last light on a cloud skimmed the ground", _near(SunPathMath.ray_height_km(3.0, -dep, d), 0.0, 0.02), "%.3f km, %.0f km off" % [SunPathMath.ray_height_km(3.0, -dep, d), d])
	_check("it starts at the cloud", SunPathMath.ray_height_km(3.0, -1.0, 0.0) == 3.0)
	_check("with the sun up it only climbs", SunPathMath.ray_height_km(1.0, 5.0, 50.0) > 5.3)
	_check("the site's own clouds are not counted twice", SunPathMath.cover_at(_way(1.0), 20.0) == Vector3.ZERO)
	_check("cover runs from place to place", _near(SunPathMath.cover_at([Vector4(75, 0, 0, 0), Vector4(150, 1, 0, 0), Vector4(250, 1, 0, 0), Vector4(375, 0, 0, 0)], 112.5).x, 0.5, 0.01))


func _light() -> void:
	var z := Vector2.ZERO
	_check("an open way gives all the light", _near(SunPathMath.light(2.0, z, 0.0, _way(0.0)), 1.0, 1e-6) and _near(SunPathMath.light(2.0, z, 0.0, []), 1.0, 1e-6))
	var l3 := SunPathMath.light(3.0, z, -1.0, _way(0.3))
	var l9 := SunPathMath.light(3.0, z, -1.0, _way(0.95))
	_check("low cloud far off takes it, more the more there is", l9 < 0.02 and l3 > l9 + 0.1 and l3 < 0.9, "0.3: %.2f, 0.95: %.3f" % [l3, l9])
	_check("a high sun comes over it", SunPathMath.light(3.0, z, 8.0, _way(0.95)) > 0.97)
	_check("high cloud is thin", SunPathMath.light(5.0, z, 0.0, _way(0.0, 0.0, 0.9)) > 0.4, str(SunPathMath.light(5.0, z, 0.0, _way(0.0, 0.0, 0.9))))
	_check("cirrus keeps the light a low deck has lost", SunPathMath.light(9.0, z, 0.0, _way(0.9)) > 0.95 and SunPathMath.light(1.2, z, 0.0, _way(0.9)) < 0.2,
		"%.2f %.2f" % [SunPathMath.light(9.0, z, 0.0, _way(0.9)), SunPathMath.light(1.2, z, 0.0, _way(0.9))])
	var prev := 1.1
	var down := true
	var cont := true
	for i in 101:
		var v := SunPathMath.light(3.0, z, -1.0, _way(i * 0.01))
		down = down and v <= prev + 1e-6
		cont = cont and (i == 0 or prev - v < 0.06)
		prev = v
	_check("it falls with the cover, without a step", down and cont)
	prev = SunPathMath.light(2.0, z, -2.0, _way(0.5))
	var worst := 0.0
	for i in range(1, 281):
		var v := SunPathMath.light(2.0, z, -2.0 + i * 0.05, _way(0.5))
		worst = maxf(worst, absf(v - prev))
		prev = v
	_check("and is smooth as the sun moves", worst < 0.06, "%.3f in a twentieth of a degree" % worst)
	# A wall 3 km high 60 km off toward the sun, on the right half only.
	var wall := func(toward: float, right: float) -> float: return 3.0 if absf(toward - 60.0) < 6.0 and right > 0.0 else 0.0
	_check("a range in the way shades the cloud behind it", SunPathMath.light(2.0, Vector2(0.0, 20.0), -0.5, [], wall) < 0.01)
	_check("not the cloud beside it", SunPathMath.light(2.0, Vector2(0.0, -20.0), -0.5, [], wall) > 0.99)
	_check("nor the cirrus above", SunPathMath.light(9.0, Vector2(0.0, 20.0), -0.5, [], wall) > 0.99)
	_check("nor the cloud on its sunny side", SunPathMath.light(2.0, Vector2(90.0, 20.0), -0.5, [], wall) > 0.99)
	_check("the rule is for a low sun", SunPathMath.weight(0.0) == 1.0 and SunPathMath.weight(13.0) == 0.0 and SunPathMath.weight(-9.0) == 0.0 and SunPathMath.weight(NAN) == 0.0)
	_check("and for the bearing the places lie on", SunPathMath.bearing_weight(260.0, 270.0) == 1.0 and SunPathMath.bearing_weight(180.0, 270.0) == 0.0 and SunPathMath.bearing_weight(355.0, 5.0) == 1.0)
	_check("it can be said", SunPathMath.describe(_way(0.9), true, 0.1) == "Toward the sunset: low cloud up to 375 km off, little of the light gets through." and SunPathMath.describe([], true, 1.0) == "")


func _terrain() -> void:
	var N := FarTerrain.N
	var g := PackedFloat32Array()
	g.resize(N * N)
	# A 3000 m range 100 km west, in the northern half.
	for r in int(N / 2.0):
		for c in N:
			var x := (c + 0.5) / N * 640.0 - 320.0
			if absf(x + 100.0) < 6.0:
				g[r * N + c] = 3000.0
	_check("the far ground is where it is", _near(FarTerrain.height_m(g, -100000.0, -50000.0), 3000.0, 1.0) and FarTerrain.height_m(g, -100000.0, 50000.0) == 0.0 and FarTerrain.height_m(g, 100000.0, -50000.0) == 0.0)
	_check("and nothing outside", FarTerrain.height_m(g, 9e5, 0.0) == 0.0 and FarTerrain.height_m(PackedFloat32Array(), 0.0, 0.0) == 0.0)
	var sky := FarTerrain.skyline_of(Vector3(0, 2, 0), 0.0, PackedFloat32Array(), 0, 0.0, g)
	var nw := sky[int(FarTerrain.SKY_N * 290.0 / 360.0)]
	_check("it stands over the horizon as high as it should", _near(nw, rad_to_deg(atan(3000.0 / 106000.0 - 106000.0 / 2.0 / 6371000.0)), 0.15), "%.2f" % nw)
	_check("the south-west is level", absf(sky[int(FarTerrain.SKY_N * 250.0 / 360.0)]) < 0.15)
	var near := PackedFloat32Array()
	near.resize(9)
	near.fill(500.0)
	sky = FarTerrain.skyline_of(Vector3(0, 2, 0), 500.0, near, 3, 30000.0, g)
	_check("the map's own ground counts from the world's height", absf(sky[64]) < 0.15, str(sky[64]))
	var m := PackedFloat32Array()
	m.resize(256 * 256)
	m[100 * 256 + 30] = 4000.0
	var pooled := FarTerrain.pool(m, 256, 256, 6, 10, 22, {"west": FarTerrain.ELEV.terrarium_tile_x_to_lon(10.0, 6), "east": FarTerrain.ELEV.terrarium_tile_x_to_lon(11.0, 6),
		"north": FarTerrain.ELEV.terrarium_tile_y_to_lat(22.0, 6), "south": FarTerrain.ELEV.terrarium_tile_y_to_lat(23.0, 6)})
	var top := 0.0
	for v in pooled:
		top = maxf(top, v)
	_check("a lone peak is not averaged away", top == 4000.0)
	var flat := PackedFloat32Array()
	flat.resize(256)
	var range_w := flat.duplicate()
	for k in range(180, 192):
		range_w[k] = 3.0
	var sun := Vector3(-1.0, 0.01, 0.0).normalized()
	_check("an uneven range before the sun throws rays", SkyRayMath.ridges_matter(range_w, sun))
	_check("a level one does not, nor with the sun over it", not SkyRayMath.ridges_matter(flat, sun) and not SkyRayMath.ridges_matter(range_w, Vector3(-1.0, 0.2, 0.0).normalized()) and not SkyRayMath.ridges_matter(PackedFloat32Array(), sun))


func _num(src: String, what: String) -> float:
	return float(src.split("const float %s = " % what)[1].split(";")[0]) if src.contains("const float %s = " % what) else NAN


func _vec(src: String, what: String) -> Vector2:
	if not src.contains("const vec2 %s = vec2( " % what):
		return Vector2(NAN, NAN)
	var p := src.split("const vec2 %s = vec2( " % what)[1].split(" )")[0].split(",")
	return Vector2(float(p[0]), float(p[1]))


func _mirrors() -> void:
	var t := func(p: String) -> String: return FileAccess.get_file_as_string("res://" + p)
	var m: String = t.call("core/env/sun_path_map.gdshader")
	for k in [["SPM_R_KM", SunPathMath.EARTH_R_KM], ["SPM_HALF_KM", SunPathMath.MAP_HALF_KM], ["SPM_STEP_KM", SunPathMath.STEP_KM], ["SPM_BAND_SOFT_KM", SunPathMath.BAND_SOFT_KM]]:
		_check("the map shader's %s" % k[0], is_equal_approx(_num(m, k[0]), float(k[1])))
	_check("its reaches", is_equal_approx(_num(m, "SPM_REACH_LOW_KM"), SunPathMath.REACH_LOW_KM) and is_equal_approx(_num(m, "SPM_REACH_MID_KM"), SunPathMath.REACH_MID_KM) and is_equal_approx(_num(m, "SPM_REACH_HIGH_KM"), SunPathMath.REACH_HIGH_KM))
	_check("its bands", _vec(m, "SPM_LOW") == SunPathMath.LOW and _vec(m, "SPM_MID") == SunPathMath.MID and _vec(m, "SPM_HIGH") == SunPathMath.HIGH and _vec(m, "SPM_NEAR_KM") == SunPathMath.NEAR_KM)
	_check("its edges and steps", is_equal_approx(_num(m, "SPM_SUN_HALF_RAD"), SunPathMath.SUN_HALF_RAD) and is_equal_approx(_num(m, "SPM_EDGE_KM"), SunPathMath.EDGE_KM) and m.contains("SPM_STEPS = %d;" % SunPathMath.STEPS))
	var inc: String = t.call("core/env/sky_clouds.gdshaderinc")
	_check("the sky reads the map at its own size", inc.contains("/ %.1f + 0.5" % (2.0 * SunPathMath.MAP_HALF_KM)))
	_check("and the towers at their heights", inc.contains("smoothstep( 1.0, 3.5, h_km )") and inc.contains("smoothstep( 3.5, 7.0, h_km )") and inc.contains("smoothstep( 7.0, 11.0, h_km )") and SunPathMath.TOWER_H == [1.0, 3.5, 7.0, 11.0])
	var proj: String = t.call("project.godot")
	var sky: String = t.call("core/env/sky.gdshader")
	var ok := true
	for k in ["sun_way_tex", "sun_way", "sun_way_h", "sun_way_glow"]:
		ok = ok and proj.contains("\n%s={" % k) and sky.contains(" %s" % k)
	_check("the four globals are declared", ok)
	_check("Main makes it, a video draws it from its own camera", str(t.call("scenes/maps/main.gd")).contains("SunPath.new()") and str(t.call("core/climelapse/climelapse_sky_director.gd")).count("\"SunPath\"") == 2)
	_check("the simulation never reads it", not str(t.call("scenes/ui/solar_ui.gd")).contains("SunPath") and not str(t.call("core/weather_service.gd")).contains("Sunward"))
