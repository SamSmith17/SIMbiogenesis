extends SceneTree

## Offline deterministic selftest for the globe's pure maths (core/globe/):
## GlobeMath (sphere frame, round trips, ray picks, great circles, Web
## Mercator tile maths pinned against GeoMath, ancestor UV rects, the
## sub-solar point pinned against Meeus's SPA (SolarPosition) and the 2024
## equinox / solstice) and GlobeQuadtree (far view = low zooms only, a close
## view refines to street-block tiles over the target, nothing behind the
## globe, no tile drawn with its ancestor, the budget held, determinism).
##
## Carries EXPECTED_CHECKS because a Godot runtime error aborts the enclosing
## test function while the suite still prints PASS.
##
## Run: Godot.exe.exe --headless --path . --import   (once, new class_names)
##      Godot.exe.exe --headless --path . --script core/globe/globe_selftest.gd

const EXPECTED_CHECKS := 392

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	_test_frame()
	_test_ray_and_distance()
	_test_tiles()
	_test_sun()
	_test_quadtree()
	_test_overlay()
	_test_weather()
	_test_grib()
	_test_gfs_helpers()
	_test_wind_field()
	_test_drape()
	_test_solar_atlas()
	_test_sea_ice()
	_test_ocean()
	_test_labels_and_climate()
	_test_aurora()
	_test_globe_improvements()
	_test_launch_transition_and_fast_cache()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a test function aborted?)" % [_checks, EXPECTED_CHECKS])
	if _fails == 0:
		print("globe_selftest: PASS (%d checks)" % _checks)
	else:
		print("globe_selftest: FAIL (%d of %d)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


func _test_frame() -> void:
	_check("lat0 lon0 is +Z", GlobeMath.to_unit(0, 0).distance_to(Vector3(0, 0, 1)) < 1e-6)
	_check("lon 90E is +X", GlobeMath.to_unit(0, 90).distance_to(Vector3(1, 0, 0)) < 1e-6)
	_check("north pole is +Y", GlobeMath.to_unit(90, 17).distance_to(Vector3(0, 1, 0)) < 1e-6)
	var worst := 0.0
	var pts := [[48.4321, -122.1234], [-33.86, 151.21], [0.0, 179.9], [-89.0, -45.0], [64.1, -21.9]]
	for p in pts:
		var ll := GlobeMath.to_latlon(GlobeMath.to_unit(p[0], p[1]))
		worst = maxf(worst, maxf(absf(ll[0] - p[0]), absf(ll[1] - p[1])))
	_check("lat/lon round trip within float32 (2e-5 deg)", worst < 2e-5, "worst %.7f" % worst)
	var e := GlobeMath.east_at(30.0)
	var n := GlobeMath.north_at(10.0, 30.0)
	var u := GlobeMath.to_unit(10.0, 30.0)
	_check("east is tangent", absf(e.dot(u)) < 1e-6)
	_check("north is tangent", absf(n.dot(u)) < 1e-6)
	_check("north points to higher latitude",
		GlobeMath.to_latlon(u + n * 0.01)[0] > 10.0)
	_check("east points to higher longitude",
		GlobeMath.to_latlon(u + e * 0.01)[1] > 30.0)
	_check("up x east = north (right-handed, east to the right)", u.cross(e).distance_to(n) < 1e-5)
	var s := GlobeMath.slerp_dir(GlobeMath.to_unit(0, 0), GlobeMath.to_unit(0, 90), 0.5)
	_check("slerp halfway is lon 45", absf(GlobeMath.to_latlon(s)[1] - 45.0) < 1e-4)


func _test_ray_and_distance() -> void:
	var t := GlobeMath.ray_sphere(Vector3(0, 0, 3), Vector3(0, 0, -1))
	_check("ray from 3R hits at t=2", absf(t - 2.0) < 1e-6, str(t))
	_check("ray pointing away misses", GlobeMath.ray_sphere(Vector3(0, 0, 3), Vector3(0, 0, 1)) < 0.0)
	_check("ray past the limb misses", GlobeMath.ray_sphere(Vector3(0, 1.01, 3), Vector3(0, 0, -1)) < 0.0)
	_check("ray from inside hits the far side",
		absf(GlobeMath.ray_sphere(Vector3.ZERO, Vector3(1, 0, 0)) - 1.0) < 1e-6)
	# London - Paris ~ 343.5 km (haversine on the mean radius).
	var d := GlobeMath.great_circle_km(51.5074, -0.1278, 48.8566, 2.3522)
	_check("London-Paris great circle ~343.5 km", absf(d - 343.5) < 1.5, "%.1f" % d)
	_check("quarter meridian = pi/2 R",
		absf(GlobeMath.great_circle_km(0, 0, 90, 0) - PI * 0.5 * GlobeMath.EARTH_RADIUS_KM) < 0.01)


func _test_tiles() -> void:
	# Mercator rows vs GeoMath (the terrain's tile maths).
	var worst := 0.0
	for z in [1, 5, 12]:
		for y in [0, 1, (1 << z) / 3, (1 << z) - 1]:
			var g: Vector2 = GeoMath.tile_to_lonlat(0.0, float(y), z)
			worst = maxf(worst, absf(GlobeMath.mercator_lat(float(y) / float(1 << z)) - g.y))
	_check("mercator_lat matches GeoMath", worst < 1e-4, "%.7f" % worst)
	_check("row 0 edge = 85.0511", absf(GlobeMath.mercator_lat(0.0) - GlobeMath.MERCATOR_MAX_LAT) < 1e-9)
	_check("mercator_y inverts mercator_lat",
		absf(GlobeMath.mercator_y(GlobeMath.mercator_lat(0.3)) - 0.3) < 1e-9)
	var mv := GlobeMath.tile_at(48.4321, -122.1234, 12)
	var gm := GeoMath.lonlat_to_tile(-122.1234, 48.4321, 12)
	_check("tile_at matches GeoMath", mv.y == gm.x and mv.z == gm.y, "%s vs %s" % [mv, gm])
	var b := GlobeMath.tile_bounds(mv.x, mv.y, mv.z)
	_check("Mount Vernon inside its tile bounds",
		48.4321 <= b[0] and 48.4321 >= b[1] and -122.1234 >= b[2] and -122.1234 <= b[3])
	var c := GlobeMath.tile_point(mv.x, mv.y, mv.z, 0.5, 0.5)
	var cl := GlobeMath.to_latlon(c)
	_check("tile centre lon is the middle", absf(cl[1] - (b[2] + b[3]) * 0.5) < 1e-4)
	var anc := GlobeMath.ancestor(Vector3i(5, 13, 22), 3)
	_check("ancestor z5 -> z3", anc == Vector3i(3, 3, 5), str(anc))
	var r := GlobeMath.uv_rect_in(Vector3i(5, 13, 22), anc)
	_check("uv rect scale 1/4", is_equal_approx(r.z, 0.25) and is_equal_approx(r.w, 0.25))
	_check("uv rect offset (1/4, 2/4)", is_equal_approx(r.x, 0.25) and is_equal_approx(r.y, 0.5), str(r))
	_check("uv rect of self is identity",
		GlobeMath.uv_rect_in(Vector3i(4, 1, 2), Vector3i(4, 1, 2)) == Vector4(0, 0, 1, 1))


func _test_sun() -> void:
	# Pinned against Meeus's SPA: at the sub-solar point the Sun is overhead.
	var worst_el := 90.0
	for i in 12:
		var jd := 2460310.5 + float(i) * 31.37 + float(i) * 0.137   # 2024 through the year
		var s := GlobeMath.subsolar_point(jd)
		var el: float = float(SolarPosition.get_position(s[0], s[1], jd).elevation_deg)
		worst_el = minf(worst_el, el)
	_check("Sun overhead at the sub-solar point (SPA > 89.6 deg)", worst_el > 89.6, "%.3f" % worst_el)
	# 2024 March equinox 2024-03-20 03:06 UTC: declination ~ 0.
	var eq := GlobeMath.subsolar_point(GlobeMath.jd_from_unix(1710903960.0))
	_check("equinox: sub-solar latitude ~0", absf(eq[0]) < 0.05, "%.3f" % eq[0])
	# 2024 June solstice 2024-06-20 20:51 UTC: declination ~ +23.44.
	var so := GlobeMath.subsolar_point(GlobeMath.jd_from_unix(1718916660.0))
	_check("solstice: sub-solar latitude ~23.44", absf(so[0] - 23.44) < 0.05, "%.3f" % so[0])
	# Midnight UTC near the equinox: the Sun is over the antimeridian.
	var mid := GlobeMath.subsolar_point(GlobeMath.jd_from_unix(1710892800.0))
	_check("00:00 UTC: sub-solar lon near 180", absf(absf(mid[1]) - 180.0) < 3.0, "%.2f" % mid[1])
	var sd := GlobeMath.sun_dir(GlobeMath.jd_from_unix(1710892800.0))
	_check("sun_dir is unit", absf(sd.length() - 1.0) < 1e-5)


func _cam(lat: float, lon: float, alt: float, tilt_deg: float = 0.0) -> Dictionary:
	var p := GlobeMath.to_unit(lat, lon)
	var n := GlobeMath.north_at(lat, lon)
	var t := deg_to_rad(tilt_deg)
	var back := p * cos(t) - n * sin(t)
	var pos := p + back * alt
	var up_hint := n * cos(t) + p * sin(t)
	var xf := Transform3D(Basis.IDENTITY, pos).looking_at(p, up_hint)
	return {"pos": pos, "basis": xf.basis}


func _sel(c: Dictionary, max_zoom: int = 17, budget: int = 220) -> Array[Vector3i]:
	return GlobeQuadtree.select(c.pos, c.basis, 40.0, 16.0 / 9.0, 1080.0, max_zoom, budget)


func _no_ancestor_pairs(keys: Array[Vector3i]) -> bool:
	var set := {}
	for k in keys:
		set[k] = true
	for k in keys:
		for z in range(GlobeQuadtree.MIN_ZOOM, k.x):
			if set.has(GlobeMath.ancestor(k, z)):
				return false
	return true


func _test_quadtree() -> void:
	var far := _sel(_cam(20.0, 0.0, 3.0))
	var far_max := 0
	for k in far:
		far_max = maxi(far_max, k.x)
	_check("far view: tiles selected", far.size() > 0)
	_check("far view: low zooms only (<= 4)", far_max <= 4, "max z %d" % far_max)
	var behind := 0
	var dir := GlobeMath.to_unit(20.0, 0.0)
	for k in far:
		if GlobeMath.tile_point(k.x, k.y, k.z, 0.5, 0.5).dot(dir) < -0.3:
			behind += 1
	_check("far view: nothing on the far side", behind == 0, "%d behind" % behind)
	_check("far view: no tile with its ancestor", _no_ancestor_pairs(far))

	# Close over Mount Vernon (6 km up, looking down).
	var near_c := _cam(48.4321, -122.1234, 0.001)
	var near := _sel(near_c)
	var top := 0
	for k in near:
		top = maxi(top, k.x)
	_check("close view: refines to >= z11", top >= 11, "max z %d" % top)
	var under := GlobeMath.tile_at(48.4321, -122.1234, top)
	var covered := false
	for k in near:
		if GlobeMath.ancestor(under, k.x) == k:
			covered = true
	_check("close view: the target point is covered", covered)
	_check("close view: no tile with its ancestor", _no_ancestor_pairs(near))
	_check("close view: within the budget", near.size() <= 220, str(near.size()))
	_check("close view: deterministic", near == _sel(near_c))
	var far_off := 0
	for k in near:
		var b := GlobeMath.tile_bounds(k.x, k.y, k.z)
		if b[3] < -150.0 or b[2] > -90.0:
			far_off += 1
	_check("close view: nothing on the other side of the world", far_off == 0, str(far_off))
	# Every screen corner lands on a selected tile (a float32 acos once
	# rounded z14 tiles to 0 rad and culled the corner: a hole in the ground).
	var t := tan(deg_to_rad(20.0))
	var holes := 0
	for cc in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		var d: Vector3 = (near_c.basis * Vector3(cc.x * t * 16.0 / 9.0, cc.y * t, -1.0)).normalized()
		var ll := GlobeMath.to_latlon(near_c.pos + d * GlobeMath.ray_sphere(near_c.pos, d))
		var hit := false
		for k in near:
			var b := GlobeMath.tile_bounds(k.x, k.y, k.z)
			if ll[0] <= b[0] and ll[0] >= b[1] and ll[1] >= b[2] and ll[1] <= b[3]:
				hit = true
		if not hit:
			holes += 1
	_check("close view: every screen corner is covered", holes == 0, "%d holes" % holes)
	var capped := _sel(near_c, 9)
	var cmax := 0
	for k in capped:
		cmax = maxi(cmax, k.x)
	_check("zoom cap respected", cmax <= 9, str(cmax))
	var small := _sel(near_c, 17, 30)
	_check("tiny budget respected", small.size() <= 30, str(small.size()))
	_check("tiny budget: still covers the view", small.size() > 0)

	# Tilted low view (horizon in frame): still bounded, still clean.
	var tilt := _sel(_cam(48.4321, -122.1234, 0.002, 70.0))
	_check("tilted: within the budget", tilt.size() <= 220, str(tilt.size()))
	_check("tilted: no tile with its ancestor", _no_ancestor_pairs(tilt))
	var tmax := 0
	var tmin := 99
	for k in tilt:
		tmax = maxi(tmax, k.x)
		tmin = mini(tmin, k.x)
	_check("tilted: near tiles finer than far tiles", tmax - tmin >= 3, "%d..%d" % [tmin, tmax])
	# Poles are caps, not tiles: a polar view still selects border rows.
	var pole := _sel(_cam(89.0, 0.0, 0.5))
	_check("polar view selects tiles", pole.size() > 0)
	var row0 := false
	for k in pole:
		if k.z == 0:
			row0 = true
	_check("polar view uses the top row", row0)


func _test_overlay() -> void:
	var ghi := func(lat: float, _lon: float) -> float: return 4.0 if lat > 0.0 else 2.0
	# A land test that is wrong on exactly one latitude (the Fiji row).
	var row_bug := func(_lon: float, lat: float) -> bool: return absf(lat + 16.5) < 1e-6
	var img := GlobeGhiOverlay.build_image(ghi, row_bug)
	var land := 0
	for x in GlobeGhiOverlay.W:
		if img.get_pixel(x, 106).g > 0.5:
			land += 1
	_check("overlay: a one-latitude land glitch is voted out", land == 0, "%d land px" % land)
	var north := func(_lon: float, lat: float) -> bool: return lat > 0.0
	var img2 := GlobeGhiOverlay.build_image(ghi, north)
	_check("overlay: northern land kept", img2.get_pixel(10, 40).g > 0.5)
	_check("overlay: southern sea is not land", img2.get_pixel(10, 140).g < 0.5)
	_check("overlay: GHI encoded as value / MAX_GHI",
		absf(img2.get_pixel(10, 40).r * GlobeGhiOverlay.MAX_GHI - 4.0) < 0.05,
		"%.3f" % (img2.get_pixel(10, 40).r * GlobeGhiOverlay.MAX_GHI))
	# A ring across the antimeridian (Fiji in Natural Earth 110m) and one that
	# spans every longitude (Antarctica).
	var fiji := PackedVector2Array([Vector2(178, -16), Vector2(-179, -16),
		Vector2(-179, -17.5), Vector2(178, -17.5)])
	var ant := PackedVector2Array([Vector2(-180, -70), Vector2(180, -70),
		Vector2(180, -90), Vector2(-180, -90)])
	var lt := GlobeGhiOverlay.land_test([fiji, ant])
	_check("land test: open ocean at Fiji's latitude is sea", not bool(lt.call(0.0, -16.8)))
	_check("land test: Fiji west of 180 is land", bool(lt.call(179.0, -16.8)))
	_check("land test: Fiji east of -180 is land", bool(lt.call(-179.5, -16.8)))
	_check("land test: Antarctica still land", bool(lt.call(0.0, -80.0)))
	# F-050: Natural Earth's Antarctica stops reading as land near the pole,
	# which left a bare ring round it. Every row south of 84 S is land.
	var no_land := func(_lon: float, _lat: float) -> bool: return false
	var img3 := GlobeGhiOverlay.build_image(ghi, no_land)
	var ring_ok := true
	for y in GlobeGhiOverlay.H:
		var lat := 90.0 - (float(y) + 0.5) * 180.0 / float(GlobeGhiOverlay.H)
		if lat >= GlobeGhiOverlay.ANTARCTIC_LAND_LAT:
			continue
		for x in range(0, GlobeGhiOverlay.W, 7):
			if img3.get_pixel(x, y).g < 0.5:
				ring_ok = false
	_check("overlay: every row south of 84 S is land", ring_ok)
	_check("overlay: the north pole stays sea", img3.get_pixel(0, 0).g < 0.5)
	# The solar atlas's fill past 65 N / 60 S.
	_check("atlas fill: none inside the atlas", GlobeSolarAtlas.fill_weight(50.0) == 0.0 and GlobeSolarAtlas.fill_weight(-40.0) == 0.0)
	_check("atlas fill: whole past 65 N and 60 S", GlobeSolarAtlas.fill_weight(65.0) == 1.0 and GlobeSolarAtlas.fill_weight(-60.0) == 1.0)
	_check("atlas fill: blended before the edge", GlobeSolarAtlas.fill_weight(63.5) > 0.0 and GlobeSolarAtlas.fill_weight(63.5) < 1.0)
	var f70 := GlobeSolarAtlas.filled_value(NAN, 2.5, 70.0)
	_check("atlas fill: 70 N has a value from GHI", absf(float(f70.value) - 2.5 * GlobeSolarAtlas.FILL_RATIO_N) < 1e-6 and bool(f70.estimate))
	var fs := GlobeSolarAtlas.filled_value(NAN, 3.0, -80.0)
	_check("atlas fill: Antarctica uses the southern ratio", absf(float(fs.value) - 3.0 * GlobeSolarAtlas.FILL_RATIO_S) < 1e-6)
	var f40 := GlobeSolarAtlas.filled_value(4.5, 3.0, 40.0)
	_check("atlas fill: the atlas itself is untouched", float(f40.value) == 4.5 and not bool(f40.estimate))
	var fb := GlobeSolarAtlas.filled_value(3.0, 2.0, 63.5)
	_check("atlas fill: a blend lies between atlas and fill", float(fb.value) < 3.0 and float(fb.value) > 2.0 * GlobeSolarAtlas.FILL_RATIO_N)
	_check("atlas fill: no GHI leaves the atlas value", is_nan(float(GlobeSolarAtlas.filled_value(NAN, NAN, 70.0).value)))
	# The shader mirrors the rule: its defaults are the atlas's constants.
	var sh := FileAccess.get_file_as_string("res://scenes/ui/globe/globe_surface.gdshader")
	_check("atlas fill: shader mirrors the edges and ratios",
		sh.contains("fill_lat_n = %.1f" % GlobeSolarAtlas.FILL_LAT_N)
		and sh.contains("fill_lat_s = %.1f" % GlobeSolarAtlas.FILL_LAT_S)
		and sh.contains("fill_ratio_n = %s" % str(GlobeSolarAtlas.FILL_RATIO_N))
		and sh.contains("fill_ratio_s = %s" % str(GlobeSolarAtlas.FILL_RATIO_S))
		and sh.contains("fill_blend = %.1f" % GlobeSolarAtlas.FILL_BLEND_DEG))
	_check("overlay: the shader keeps to the data rows (no wrap into the other pole)",
		sh.contains("clamp(lat_u, 0.5 / ov_h, 1.0 - 0.5 / ov_h)"))


func _test_weather() -> void:
	var u := GlobeWeather.parse_iso("2026-11-05T19:00:00.000Z")
	_check("weather: ISO with millis + Z parses", u == float(Time.get_unix_time_from_datetime_string("2026-11-05T19:00:00")))
	_check("weather: iso() round trips", GlobeWeather.parse_iso(GlobeWeather.iso(u)) == u, GlobeWeather.iso(u))
	_check("weather: unix_from_jd inverts jd_from_unix",
		absf(GlobeWeather.unix_from_jd(GlobeMath.jd_from_unix(1.7e9)) - 1.7e9) < 0.01)
	var caps := "<Layer><Name>other</Name><Dimension name=\"time\">2020-01-01T00:00:00Z</Dimension></Layer>" \
		+ "<Layer><Name>global_longwave_imagery_mosaic</Name><Title>x</Title>" \
		+ "<Dimension name=\"time\" default=\"2026-11-05T23:00:00Z\" units=\"ISO8601\">" \
		+ "2026-11-05T22:00:00.000Z,2026-11-05T19:00:00.000Z,2026-11-05T21:00:00.000Z</Dimension></Layer>"
	var times := GlobeWeather.layer_times(caps, GlobeWeather.CLOUD_LAYER)
	_check("weather: the cloud layer's times, sorted", times.size() == 3 and times[0] == u,
		str(times))
	_check("weather: nearest frame inside the gap", GlobeWeather.nearest_frame(times, u + 1500.0, 1.5) == 0)
	_check("weather: no frame beyond the gap", GlobeWeather.nearest_frame(times, u - 3.0 * 3600.0, 1.5) == -1)
	var now := u + 10.0 * 3600.0
	var slot := GlobeWeather.rain_slot(u + 1000.0, now)
	_check("weather: rain slot floors to the half hour", slot == u, GlobeWeather.iso(slot))
	var late := GlobeWeather.rain_slot(now, now)
	_check("weather: rain slot never newer than the latency",
		late <= now - GlobeWeather.RAIN_LATENCY_H * 3600.0 and fmod(late, 1800.0) == 0.0, GlobeWeather.iso(late))
	_check("weather: satellite date is yesterday at the newest",
		GlobeWeather.daily_date(now, now) == GlobeWeather.date_of(now - 86400.0))
	_check("weather: an older date is kept", GlobeWeather.daily_date(u - 5.0 * 86400.0, now) == "2026-10-31")
	var f := GlobeTileFetcher.new()
	f.register_layer("daily_2026-10-31", GlobeWeather.daily_layer_def("2026-10-31"))
	var url := f.tile_url("daily_2026-10-31", Vector3i(3, 2, 5))
	_test_fourth_pass()
	_check("weather: daily tile URL is z / y / x on the date", url.ends_with("/2026-10-31/GoogleMapsCompatible_Level9/3/5/2.jpg"), url)
	f.free()
	var blank := Image.create(256, 128, false, Image.FORMAT_RGBA8)
	_check("weather: a transparent image is empty", GlobeWeather.is_empty_image(blank))
	blank.fill_rect(Rect2i(40, 40, 30, 20), Color(0.2, 0.4, 1.0, 1.0))
	_check("weather: an image with rain is not empty", not GlobeWeather.is_empty_image(blank))


static func _be(v: int, n: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(n)
	for i in n:
		b[n - 1 - i] = (v >> (8 * i)) & 0xFF
	return b


## Signed, sign-magnitude, n bytes.
static func _sm(v: int, n: int) -> PackedByteArray:
	var b := _be(absi(v), n)
	if v < 0:
		b[0] = b[0] | 0x80
	return b


## A whole GRIB2 message: 3 x 2 lat/lon grid, simple packing (5.0), values
## (R + X) / 10 with X = 0..5, scan mode as given.
static func _tiny_grib(scan: int) -> PackedByteArray:
	var s1 := PackedByteArray([0, 0, 0, 21, 1, 0, 7, 0, 0, 2, 1, 1]) + _be(2024, 2) \
		+ PackedByteArray([6, 1, 12, 0, 0, 0, 1])
	var s3 := _be(72, 4) + PackedByteArray([3, 0]) + _be(6, 4) + PackedByteArray([0, 0]) + _be(0, 2)
	s3 += PackedByteArray([6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])  # shape + radii
	s3 += _be(3, 4) + _be(2, 4) + _be(0, 4) + _be(0, 4)                       # Ni Nj angle subdiv
	s3 += _sm(10000000, 4) + _sm(0, 4) + PackedByteArray([48])                # La1 Lo1 flags
	s3 += _sm(0, 4) + _sm(20000000, 4) + _be(10000000, 4) + _be(10000000, 4) # La2 Lo2 Di Dj
	s3 += PackedByteArray([scan])
	var s4 := _be(34, 4) + PackedByteArray([4]) + _be(0, 2) + _be(0, 2) \
		+ PackedByteArray([0, 2, 2, 0, 96]) + _be(0, 2) + PackedByteArray([0, 1]) + _be(6, 4) \
		+ PackedByteArray([103, 0]) + _be(2, 4) + PackedByteArray([255, 0]) + _be(0, 4)
	var r := PackedByteArray()
	r.resize(4)
	r.encode_float(0, 10.0)
	r.reverse()
	var s5 := _be(21, 4) + PackedByteArray([5]) + _be(6, 4) + _be(0, 2) + r + _sm(0, 2) + _sm(1, 2) \
		+ PackedByteArray([8, 0])
	var s6 := _be(6, 4) + PackedByteArray([6, 255])
	var s7 := _be(11, 4) + PackedByteArray([7, 0, 1, 2, 3, 4, 5])
	var body := s1 + s3 + s4 + s5 + s6 + s7 + "7777".to_ascii_buffer()
	return "GRIB".to_ascii_buffer() + PackedByteArray([0, 0, 0, 2]) + _be(16 + body.size(), 8) + body


func _test_grib() -> void:
	var m := Grib2Decoder.decode(_tiny_grib(0))
	_check("grib: a hand-built simple-packing message decodes", bool(m.ok), str(m.get("error", "")))
	var vals: PackedFloat32Array = m.get("values", PackedFloat32Array())
	_check("grib: Y = (R + X) / 10^D", vals.size() == 6 and absf(vals[0] - 1.0) < 1e-6
		and absf(vals[5] - 1.5) < 1e-6, str(vals))
	_check("grib: grid and product read", int(m.ni) == 3 and int(m.nj) == 2 and absf(float(m.la1) - 10.0) < 1e-9
		and int(m.forecast_h) == 6 and int(m.number) == 2 and absf(float(m.level) - 2.0) < 1e-9)
	var f := Grib2Decoder.to_field(m)
	_check("grib: north row first in a field", absf(f.values[0] - 1.0) < 1e-6 and absf(float(f.lat0) - 10.0) < 1e-9)
	var f2 := Grib2Decoder.to_field(Grib2Decoder.decode(_tiny_grib(0x40)))
	_check("grib: scan +j (south first) is flipped north-up", absf(f2.values[0] - 1.3) < 1e-6, str(f2.values))
	var bad := Grib2Decoder.decode("GRIB".to_ascii_buffer() + PackedByteArray([0, 0, 0, 1]))
	_check("grib: edition 1 refused", not bool(bad.ok))
	# The real NOAA GFS fields (2026-11-05 00z analysis, complex packing 5.3),
	# checked against Open-Meteo's GFS at the same hour where the 1° grid and
	# the finer model agree (open sea, Iceland's coast).
	var parts := {}
	for k in ["ugrd10m", "vgrd10m", "tmp2m"]:
		parts[k] = Grib2Decoder.decode(FileAccess.get_file_as_bytes(
			"res://core/globe/testdata/gfs_2026110500_f000_%s.grb2" % k))
	_check("grib: GFS fields decode (5.3)", bool(parts.ugrd10m.ok) and bool(parts.vgrd10m.ok)
		and bool(parts.tmp2m.ok) and int(parts.ugrd10m.template) == 3, str(parts.ugrd10m.get("error", "")))
	_check("grib: GFS 1° grid 360 x 181 from 90 N, 0 E", int(parts.ugrd10m.ni) == 360
		and int(parts.ugrd10m.nj) == 181 and absf(float(parts.ugrd10m.la1) - 90.0) < 1e-6)
	_check("grib: UGRD / VGRD / TMP by category and number",
		int(parts.ugrd10m.category) == 2 and int(parts.ugrd10m.number) == 2
		and int(parts.vgrd10m.number) == 3 and int(parts.tmp2m.category) == 0 and int(parts.tmp2m.number) == 0)
	_check("grib: reference time 2026-11-05 00z",
		float(parts.ugrd10m.ref_unix) == float(Time.get_unix_time_from_datetime_string("2026-11-05T00:00:00")))
	var fu := Grib2Decoder.to_field(parts.ugrd10m)
	var fv := Grib2Decoder.to_field(parts.vgrd10m)
	var ft := Grib2Decoder.to_field(parts.tmp2m)
	var sp := GlobeWindField.speed_at(fu, fv, 0.0, -150.0)
	_check("grib: equatorial Pacific wind ~ Open-Meteo 1.84 m/s", absf(sp - 1.84) < 0.5, "%.2f" % sp)
	var tp := Grib2Decoder.sample(ft, 0.0, -150.0) - 273.15
	_check("grib: equatorial Pacific 2 m air ~ Open-Meteo 28.8 °C", absf(tp - 28.8) < 0.6, "%.2f" % tp)
	var si := GlobeWindField.speed_at(fu, fv, 64.1, -21.9)
	_check("grib: Iceland wind ~ Open-Meteo 10.8 m/s", absf(si - 10.84) < 1.5, "%.2f" % si)
	var di := GlobeWindField.from_dir_deg(Grib2Decoder.sample(fu, 64.1, -21.9), Grib2Decoder.sample(fv, 64.1, -21.9))
	_check("grib: Iceland wind from ~128° like Open-Meteo", absf(di - 128.0) < 12.0, "%.0f" % di)
	var mn := 1e9
	var mx := -1e9
	for x in fu.values:
		mn = minf(mn, x)
		mx = maxf(mx, x)
	_check("grib: u wind in a plausible range", mn > -60.0 and mx < 60.0 and mx - mn > 20.0, "%.1f..%.1f" % [mn, mx])


func _test_gfs_helpers() -> void:
	var t := float(Time.get_unix_time_from_datetime_string("2026-03-20T15:00:00"))
	var ch := GlobeWeather.gfs_choice(t, t + 30.0 * 86400.0)
	_check("gfs: a past time uses its own 12z run +3 h",
		float(ch.cycle) == float(Time.get_unix_time_from_datetime_string("2026-03-20T12:00:00")) and int(ch.fhour) == 3, str(ch))
	var live := GlobeWeather.gfs_choice(t, t)
	_check("gfs: now uses the newest run that is out (06z +9 h)",
		float(live.cycle) == float(Time.get_unix_time_from_datetime_string("2026-03-20T06:00:00")) and int(live.fhour) == 9, str(live))
	_check("gfs: before the archive there is nothing", GlobeWeather.gfs_choice(1.5e9, 1.8e9).is_empty())
	var fut := GlobeWeather.gfs_choice(t + 30.0 * 86400.0, t)
	_check("gfs: far future clamps to the last forecast hour", int(fut.fhour) == GlobeWeather.GFS_MAX_FHOUR)
	var url := GlobeWeather.gfs_url(float(ch.cycle), 3)
	_check("gfs: bucket path", url.ends_with("/gfs.20260320/12/atmos/gfs.t12z.pgrb2.1p00.f003"), url)
	var idx := "580:34314607:d=2026110500:TMP:2 m above ground:anl:\n585:34680294:d=2026110500:UGRD:10 m above ground:anl:\n586:34758670:d=2026110500:VGRD:10 m above ground:anl:\n"
	var r := GlobeWeather.idx_ranges(idx, GlobeWeather.GFS_VARS)
	_check("gfs: idx ranges end at the next record", r.size() == 3 and r.u == Vector2i(34680294, 34758670)
		and r.t == Vector2i(34314607, 34680294), str(r))
	_check("gfs: the last record's range is open-ended", r.v == Vector2i(34758670, -1))
	_check("gfs: label", GlobeWeather.gfs_label(float(ch.cycle), 3) == "GFS 2026-03-20 12z +3 h")


func _field(fn: Callable) -> Dictionary:
	var vals := PackedFloat32Array()
	for j in 37:
		for i in 72:
			vals.append(float(fn.call(90.0 - float(j) * 5.0, float(i) * 5.0)))
	return {"nx": 72, "ny": 37, "lat0": 90.0, "lon0": 0.0, "dlat": 5.0, "dlon": 5.0, "values": vals}


func _test_wind_field() -> void:
	var east := _field(func(_la: float, _lo: float) -> float: return 10.0)
	var zero := _field(func(_la: float, _lo: float) -> float: return 0.0)
	var lines := GlobeWindField.trace(east, zero, {"seeds": 400, "max_lines": 400})
	_check("wind field: a uniform west wind makes lines", lines.size() > 20, str(lines.size()))
	var flat := true
	var eastward := true
	for l in lines:
		var ll: PackedFloat64Array = l.ll
		if absf(ll[0] - ll[ll.size() - 2]) > 1e-6:
			flat = false
		for q in range(1, ll.size() / 2):
			var d := fposmod(ll[q * 2 + 1] - ll[q * 2 - 1] + 180.0, 360.0) - 180.0
			if d <= 0.0:
				eastward = false
	_check("wind field: lines follow the latitude", flat)
	_check("wind field: lines run downwind (east)", eastward)
	var calm := GlobeWindField.trace(zero, zero, {"seeds": 200})
	_check("wind field: calm air makes no lines", calm.is_empty())
	var fu := Grib2Decoder.to_field(Grib2Decoder.decode(FileAccess.get_file_as_bytes(
		"res://core/globe/testdata/gfs_2026110500_f000_ugrd10m.grb2")))
	var fv := Grib2Decoder.to_field(Grib2Decoder.decode(FileAccess.get_file_as_bytes(
		"res://core/globe/testdata/gfs_2026110500_f000_vgrd10m.grb2")))
	var real := GlobeWindField.trace(fu, fv)
	_check("wind field: the real field makes 500..2600 lines", real.size() >= 500 and real.size() <= 2600, str(real.size()))
	_check("wind field: deterministic", real.size() == GlobeWindField.trace(fu, fv).size())
	var arr := GlobeWindField.line_arrays(real, 1.0025, 0.45)
	var verts: PackedVector3Array = arr.verts
	_check("wind field: line list is pairs on the shell", verts.size() % 2 == 0
		and absf(verts[0].length() - 1.0025) < 1e-4 and verts.size() < 200000, str(verts.size()))
	var p := GlobeWindField.power_density(10.0)
	_check("wind field: 10 m/s at 10 m -> ~1668 W/m² at 100 m (log law, z0 3 cm)", absf(p - 1668.0) < 5.0, "%.0f" % p)
	_check("wind field: a north wind blows from 0°", absf(GlobeWindField.from_dir_deg(0.0, -5.0)) < 1e-4)
	_check("wind field: a west wind blows from 270°", absf(GlobeWindField.from_dir_deg(5.0, 0.0) - 270.0) < 1e-4)


func _test_drape() -> void:
	var files := PackedStringArray([
		"img_v1_48.4321_-122.1234_15000_z12.png", "img_v1_48.4321_-122.1234_1500_z17.png",
		"img_v3_48.4321_-122.1234_1000_z18.png", "img_v3_48.4321_-122.1234_1500_z18.png",
		"img_v3_48.4321_-122.1234_1500_z18_skagit_2021_9in.png",
		"img_v3_48.4321_-122.1234_1500_z18_skagit_2021_9in.sources.json",
		"img_v3_48.4321_-122.1234_4000_z16.png", "img_v3_48.4321_-122.1234_500_z19.png",
		"img_v3_48.4321_-122.1234_600_z19_skagit_2021_9in.png",
		"img_v3_48.4321_-122.1234_600_z19_wayback_12345.png",
		"img_v1_-13.1643_-72.5450_1500_z17.png", "notes.txt"])
	var a := GlobeDrape.parse_name("img_v3_48.4321_-122.1234_600_z19_skagit_2021_9in.png")
	_check("drape: a chained cache name parses", float(a.half) == 600.0 and int(a.z) == 19
		and str(a.src) == "skagit_2021_9in" and absf(float(a.lon) + 122.1234) < 1e-9, str(a))
	var b := GlobeDrape.parse_name("img_v1_-13.1643_-72.5450_1500_z17.png")
	_check("drape: negative coordinates parse", absf(float(b.lat) + 13.1643) < 1e-9 and str(b.src).is_empty())
	_check("drape: other files are not drapes", GlobeDrape.parse_name("notes.txt").is_empty()
		and GlobeDrape.parse_name("img_v3_x.sources.json").is_empty())
	var c := GlobeDrape.drapes_for(48.4321, -122.1234, files)
	_check("drape: the site's own files, no archive photos", c.size() == 8, str(c.size()))
	var pk := GlobeDrape.pick(c)
	_check("drape: fine = the 9-inch county orthophoto", str(pk.fine.get("file", "")) == "img_v3_48.4321_-122.1234_600_z19_skagit_2021_9in.png", str(pk.fine.get("file", "")))
	_check("drape: wide = the sharpest few-km drape", str(pk.wide.get("file", "")) == "img_v3_48.4321_-122.1234_1500_z18_skagit_2021_9in.png", str(pk.wide.get("file", "")))
	var d := GlobeDrape.parse_name("img_v3_48.4321_-122.1234_1500_z18.png")
	var prm := GlobeDrape.shader_params("d0_", d)
	var mid := GlobeDrape.uv_of(prm, "d0_", 48.4321, -122.1234)
	var bb := GeoMath.bbox_for(48.4321, -122.1234, 1500.0)
	# The centre rides to the shader as float32 (Vector2), so like the shader
	# this is good to ~1e-4 of a 3 km box (~0.3 m), not to double precision.
	_check("drape: the site is in the middle (to float32, ~0.3 m)",
		absf(mid.x - 0.5) < 3e-4 and absf(mid.y - 0.5) < 3e-4, str(mid))
	var nw := GlobeDrape.uv_of(prm, "d0_", float(bb.north), float(bb.west))
	var se := GlobeDrape.uv_of(prm, "d0_", float(bb.south), float(bb.east))
	_check("drape: the box's corners are 0 and 1 (to float32)", nw.length() < 3e-4 and se.distance_to(Vector2.ONE) < 3e-4,
		"%s %s" % [nw, se])
	# The series against exact Mercator inside the box.
	var worst := 0.0
	for i in 11:
		var lat := lerpf(float(bb.south), float(bb.north), float(i) / 10.0)
		var exact := (GlobeDrape.merc_exact(deg_to_rad(float(bb.north))) - GlobeDrape.merc_exact(deg_to_rad(lat))) \
			/ (GlobeDrape.merc_exact(deg_to_rad(float(bb.north))) - GlobeDrape.merc_exact(deg_to_rad(float(bb.south))))
		worst = maxf(worst, absf(GlobeDrape.uv_of(prm, "d0_", lat, -122.1234).y - exact))
	_check("drape: the d³ series follows exact Mercator (to float32)", worst < 3e-5, "%.9f" % worst)
	var far := GlobeDrape.uv_of(prm, "d0_", 48.4321, 57.8766)
	_check("drape: the far side of the world is far outside", absf(far.x - 0.5) > 100.0)
	var circ := GlobeMode.circle_points(48.4321, -122.1234, 300.0, 36)
	var dmax := 0.0
	var dmin := 1e9
	for i in 36:
		var km := GlobeMath.great_circle_km(48.4321, -122.1234, circ[i * 2], circ[i * 2 + 1])
		dmax = maxf(dmax, km)
		dmin = minf(dmin, km)
	_check("drape: the SoI ring is 300 m round", absf(dmin - 0.3) < 0.003 and absf(dmax - 0.3) < 0.003, "%.4f..%.4f km" % [dmin, dmax])
	var sq := GlobeMode.square_points(48.4321, -122.1234, 15000.0)
	_check("drape: the map square's side is 30 km", absf(GlobeMath.great_circle_km(sq[0], sq[1], sq[2], sq[3]) - 30.0) < 0.3)


func _test_solar_atlas() -> void:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/globe/testdata/gsa_lta_mtvernon.json"))
	var a := GlobeSolarAtlas.parse_lta(d)
	_check("atlas: Mount Vernon parses", bool(a.ok) and absf(float(a.ghi_year) - 1197.609375) < 1e-6
		and absf(float(a.pvout_year) - 1186.5770263671875) < 1e-6, str(a))
	_check("atlas: per day is per year / 365", absf(float(a.pvout_day) - 1186.5770263671875 / 365.0) < 1e-9)
	_check("atlas: best tilt and temperature", int(a.tilt_deg) == 36 and absf(float(a.temp_c) - 9.1875) < 1e-6)
	var pm: PackedFloat64Array = a.pvout_monthly
	var tot := 0.0
	for v in pm:
		tot += v
	_check("atlas: twelve months that sum to the year", pm.size() == 12 and absf(tot - float(a.pvout_year)) < 2.0,
		"%.1f vs %.1f" % [tot, float(a.pvout_year)])
	var t := GlobeSolarAtlas.card_text(a)
	_check("atlas: the card line", t.contains("3.25 kWh/day") and t.contains("1,187 kWh/yr")
		and t.contains("best tilt 36°") and t.contains("best Jul, worst Dec"), t)
	var o: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/globe/testdata/gsa_lta_ocean.json"))
	var b := GlobeSolarAtlas.parse_lta(o)
	_check("atlas: the open sea has no solar data", not bool(b.ok) and GlobeSolarAtlas.card_text(b).contains("no data here"))
	# An image: lon -180 at the left, north up, R = value / max, G = coverage.
	var img := Image.create(360, 180, false, Image.FORMAT_RGB8)
	img.set_pixel(57, 41, Color(5.0 / GlobeSolarAtlas.MAX_PVOUT, 1.0, 0.0))  # 48.3 N, 122.2 W
	var v := GlobeSolarAtlas.sample(img, 48.4321, -122.1234)
	_check("atlas: a layer pixel reads back its value", absf(v - 5.0) < 0.03, "%.3f" % v)
	_check("atlas: no coverage is NAN", is_nan(GlobeSolarAtlas.sample(img, 0.0, 0.0)))
	_check("atlas: longitude wraps", absf(GlobeSolarAtlas.sample(img, 48.4321, -122.1234 + 360.0) - v) < 1e-6)
	_check("atlas: cache keys are 0.001 deg", GlobeSolarAtlas.key_of(48.43214, -122.12341) == "48.432,-122.123")
	_check("atlas: legend numbers", GlobeMode._num(3.25) == "3.25" and GlobeMode._num(2.5) == "2.5" and GlobeMode._num(12.0) == "12")


## A sea-ice file as sea_ice_build.py writes it: header + zlib stream.
func _ice_bytes(pole: int, kind: int, step: int, ya: int, yb: int, months: Dictionary, w: int, h: int) -> PackedByteArray:
	var head := PackedByteArray()
	head.resize(GlobeSeaIce.HEADER_BYTES)
	head.fill(0)
	head.encode_u8(0, 0x53)
	head.encode_u8(1, 0x49)
	head.encode_u8(2, 0x43)
	head.encode_u8(3, 0x45)
	head.encode_u8(4, GlobeSeaIce.VERSION)
	head.encode_u8(5, pole)
	head.encode_u8(6, kind)
	head.encode_u8(7, step)
	head.encode_u16(8, ya)
	var mm := 0
	var body := PackedByteArray()
	var keys := months.keys()
	keys.sort()
	for m in keys:
		mm |= 1 << (int(m) - 1)
		body.append_array(months[m])
	head.encode_u16(10, mm)
	head.encode_u16(12, w)
	head.encode_u16(14, h)
	head.encode_u16(16, yb)
	head.append_array(body.compress(FileAccess.COMPRESSION_DEFLATE))
	return head


## North-grid extent (million km², cells at 15 % or more x 625 km²) of a month.
func _ice_extent(pole: int, year: int, month: int) -> float:
	var pl := GlobeSeaIce.month_plane(pole, year, month)
	var mk := GlobeSeaIce.mask(pole)
	if not bool(pl.ok) or not bool(mk.ok):
		return NAN
	var cells: PackedByteArray = pl.cells
	var mc: PackedByteArray = mk.cells
	var n := 0
	for i in cells.size():
		if mc[i] == GlobeSeaIce.CELL_OCEAN and float(cells[i]) * float(pl.step) >= 15.0:
			n += 1
	return float(n) * 625.0 / 1.0e6


func _test_sea_ice() -> void:
	# The files and what the build wrote.
	_check("ice: the data is shipped", GlobeSeaIce.has_data())
	_check("ice: both poles span 1978..2026",
		GlobeSeaIce.record_span(0) == Vector2i(1978, 2026) and GlobeSeaIce.record_span(1) == Vector2i(1978, 2026),
		"%s %s" % [GlobeSeaIce.record_span(0), GlobeSeaIce.record_span(1)])
	_check("ice: the 1987-88 gap is in the index (north Aug + Dec 1987, Jan 1988)",
		((GlobeSeaIce.record_mask(0, 1987) >> 7) & 1) == 0 and ((GlobeSeaIce.record_mask(0, 1987) >> 11) & 1) == 0
		and (GlobeSeaIce.record_mask(0, 1988) & 1) == 0 and (GlobeSeaIce.record_mask(0, 1988) >> 1) == 0x7FF)
	_check("ice: a whole year has twelve months", GlobeSeaIce.record_mask(1, 2000) == 0xFFF)
	var total := 0
	for fn in DirAccess.get_files_at(GlobeSeaIce.DATA_DIR):
		total += FileAccess.get_file_as_bytes(GlobeSeaIce.DATA_DIR + "/" + fn).size()
	_check("ice: the shipped data stays under 12 MB", total > 1000000 and total < 12000000, "%d bytes" % total)
	# The file reader on hand-made bytes.
	var p1 := PackedByteArray([1, 2, 3, 4, 5, 6])
	var p3 := PackedByteArray([9, 8, 7, 6, 5, 4])
	var fb := _ice_bytes(1, GlobeSeaIce.KIND_YEAR, 5, 1999, 1999, {3: p3, 1: p1}, 3, 2)
	var pf := GlobeSeaIce.parse_file(fb)
	_check("ice file: a hand-made file parses", bool(pf.ok) and pf.pole == 1 and pf.kind == GlobeSeaIce.KIND_YEAR
		and pf.step == 5 and pf.year_a == 1999 and pf.w == 3 and pf.h == 2, str(pf.get("error", "")))
	var pl_a: Array = pf.planes
	_check("ice file: months land in their own slots", pf.months_mask == 5 and pl_a[0] == p1 and pl_a[2] == p3
		and pl_a[1].is_empty() and pl_a[11].is_empty())
	_check("ice file: a bad magic is refused", not bool(GlobeSeaIce.parse_file(PackedByteArray([1, 2, 3])).ok))
	var bad := fb.duplicate()
	bad.encode_u8(4, 9)
	_check("ice file: a newer version is refused", not bool(GlobeSeaIce.parse_file(bad).ok))
	# The projection against NSIDC's published north-grid corner coordinates.
	var g: Dictionary = GlobeSeaIce.GRIDS[0]
	var want := [[168.35, 30.98], [102.34, 31.37], [-80.74, 33.92], [-9.97, 34.35]]
	var corners := [[0, 0], [304, 0], [0, 448], [304, 448]]
	var worst := 0.0
	for i in 4:
		var ll := GlobeSeaIce.unproject(0, float(g.x0) + corners[i][0] * 25000.0, float(g.y0) - corners[i][1] * 25000.0)
		# unproject gives (latitude, longitude); `want` is [longitude, latitude].
		worst = maxf(worst, maxf(absf(ll.x - want[i][1]), absf(wrapf(ll.y - want[i][0], -180.0, 180.0))))
	_check("ice grid: the north grid's four corners are NSIDC's", worst < 0.01, "%.4f deg off" % worst)
	var gp := GlobeSeaIce.grid_pos(0, 90.0, 0.0)
	_check("ice grid: the north pole is cell corner (154, 234)", gp.distance_to(Vector2(154.0, 234.0)) < 1e-6, str(gp))
	var gs := GlobeSeaIce.grid_pos(1, -90.0, 0.0)
	_check("ice grid: the south pole is cell corner (158, 174)", gs.distance_to(Vector2(158.0, 174.0)) < 1e-6, str(gs))
	var rt := 0.0
	for pole in 2:
		for lat in [35.0, 60.0, 75.0, 89.0]:
			for lon in [-170.0, -45.0, 0.0, 77.0, 179.0]:
				var la: float = lat if pole == 0 else -lat
				var v := GlobeSeaIce.project(pole, la, lon)
				var r := GlobeSeaIce.unproject(pole, v.x, v.y)
				rt = maxf(rt, absf(r.x - la) + absf(wrapf(r.y - lon, -180.0, 180.0)))
	_check("ice grid: project / unproject round trip (40 points, both poles)", rt < 1e-7, str(rt))
	# True scale at 70 degrees: a degree of longitude along the parallel.
	var a70 := GlobeSeaIce.project(0, 70.0, -45.0)
	var b70 := GlobeSeaIce.project(0, 70.0, -44.0)
	var phi := deg_to_rad(70.0)
	var by_hand := GlobeSeaIce.ELL_A * cos(phi) / sqrt(1.0 - GlobeSeaIce.ELL_E2 * sin(phi) * sin(phi)) * deg_to_rad(1.0)
	_check("ice grid: true scale at 70 N (a degree of longitude, by hand)",
		absf(a70.distance_to(b70) / by_hand - 1.0) < 3e-4, "%.6f" % (a70.distance_to(b70) / by_hand))
	# Along each grid's own central meridian the south is the north's mirror image.
	var up_n := GlobeSeaIce.project(0, 70.0, -45.0)
	var up_s := GlobeSeaIce.project(1, -70.0, 0.0)
	_check("ice grid: the south mirrors the north (central meridians 45 W / 0, 70 degrees out)",
		absf(up_n.x) < 1e-6 and absf(up_s.x) < 1e-6 and absf(up_n.y + up_s.y) < 1e-6 and up_s.y > 0.0)
	_check("ice grid: the pole follows the latitude's sign", GlobeSeaIce.pole_of(10.0) == 0 and GlobeSeaIce.pole_of(-10.0) == 1)
	# The mask counts (what the build read from NSIDC's own flags).
	var mn := GlobeSeaIce.mask(0)
	var ms := GlobeSeaIce.mask(1)
	var nl := 0
	var nc := 0
	for v in (mn.cells as PackedByteArray):
		nl += 1 if v == GlobeSeaIce.CELL_LAND else 0
		nc += 1 if v == GlobeSeaIce.CELL_COAST else 0
	var sl := 0
	var sc := 0
	for v in (ms.cells as PackedByteArray):
		sl += 1 if v == GlobeSeaIce.CELL_LAND else 0
		sc += 1 if v == GlobeSeaIce.CELL_COAST else 0
	_check("ice mask: north 63212 land and 5052 coast cells", mn.w == 304 and mn.h == 448 and nl == 63212 and nc == 5052, "%d %d" % [nl, nc])
	_check("ice mask: south 21103 land and 902 coast cells", ms.w == 316 and ms.h == 332 and sl == 21103 and sc == 902, "%d %d" % [sl, sc])
	# Which data a date uses.
	_check("ice source: a month the record has", GlobeSeaIce.source_for(2000, 3, 0xFFF).kind == "record")
	_check("ice source: Dec 1987 (the gap) takes the early median", GlobeSeaIce.source_for(1987, 12, 0x7FF).kind == "early")
	_check("ice source: before 1979 takes early", GlobeSeaIce.source_for(1950, 6, 0).kind == "early")
	_check("ice source: 2002 with no record takes early, 2003 recent",
		GlobeSeaIce.source_for(2002, 6, 0).kind == "early" and GlobeSeaIce.source_for(2003, 6, 0).kind == "recent")
	_check("ice source: past the record takes recent", GlobeSeaIce.source_for(2040, 3, 0).kind == "recent")
	_check("ice source: Dec 2026 (beyond the last month) takes recent",
		GlobeSeaIce.source_for(2026, 12, GlobeSeaIce.record_mask(0, 2026)).kind == "recent"
		and GlobeSeaIce.source_for(2026, 11, GlobeSeaIce.record_mask(0, 2026)).kind == "record")
	var u := float(Time.get_unix_time_from_datetime_string("2026-12-09T13:30:00"))
	_check("ice date: a unix time and its Julian date give the same month",
		GlobeSeaIce.month_of_unix(u) == Vector2i(2026, 12) and GlobeSeaIce.month_of_jd(GlobeMath.jd_from_unix(u)) == Vector2i(2026, 12))
	_check("ice date: the last second of a month stays in it",
		GlobeSeaIce.month_of_unix(float(Time.get_unix_time_from_datetime_string("2000-02-29T23:59:59"))) == Vector2i(2000, 2))
	# The planes: exact cells against the TIFFs (python reads them with its own reader).
	var m00 := GlobeSeaIce.month_plane(0, 2000, 3)
	var cn: PackedByteArray = m00.cells
	_check("ice plane: Mar 2000 north has a plane and a label", bool(m00.ok) and m00.label == "Mar 2000" and m00.step == 5)
	_check("ice plane: pole hole filled (20 = 100 %), pack ice 19, Greenland 0",
		cn[234 * 304 + 154] == 20 and cn[200 * 304 + 100] == 19 and cn[120 * 304 + 200] == 0)
	var m12 := GlobeSeaIce.month_plane(0, 2012, 9)
	var c12: PackedByteArray = m12.cells
	_check("ice plane: Sep 2012 pole 75 % and the open Beaufort sea 0",
		c12[234 * 304 + 154] == 15 and c12[200 * 304 + 100] == 0)
	var s00 := GlobeSeaIce.month_plane(1, 2000, 9)
	var cs: PackedByteArray = s00.cells
	_check("ice plane: Sep 2000 south pack 100 / 75 / 50 %", cs[100 * 316 + 100] == 20 and cs[30 * 316 + 200] == 15 and cs[150 * 316 + 50] == 10)
	_check("ice plane: a month that does not exist is refused", not bool(GlobeSeaIce.month_plane(0, 2000, 13).ok))
	# The extents, to what NSIDC publishes (their area table differs a little).
	var e_mar := _ice_extent(0, 2000, 3)
	_check("ice extent: north Mar 2000 ~15.3 million km²", e_mar > 14.5 and e_mar < 16.5, "%.2f" % e_mar)
	var e_sep := _ice_extent(0, 2012, 9)
	_check("ice extent: north Sep 2012 (the record low) ~3.4", e_sep > 3.0 and e_sep < 4.2, "%.2f" % e_sep)
	var s_sep := _ice_extent(1, 2000, 9)
	_check("ice extent: south Sep 2000 ~19", s_sep > 18.0 and s_sep < 21.5, "%.2f" % s_sep)
	_check("ice extent: the north is smallest in September and largest in March",
		_ice_extent(0, 2000, 3) > 2.0 * _ice_extent(0, 2000, 9))
	# The climatologies.
	var early := GlobeSeaIce.month_plane(0, 1987, 12)
	var recent := GlobeSeaIce.month_plane(0, 2040, 9)
	_check("ice clim: early is 1979-1988 and recent the last ten complete years (2016-2025)",
		early.kind == "early" and early.year_a == 1979 and early.year_b == 1988
		and recent.kind == "recent" and recent.year_a == 2016 and recent.year_b == 2025)
	var ok12 := true
	for pole in 2:
		for kind in ["early", "recent"]:
			for m in range(1, 13):
				ok12 = ok12 and bool(GlobeSeaIce.month_plane(pole, 1960 if kind == "early" else 2040, m).ok)
	_check("ice clim: all twelve months exist in both climatologies at both poles", ok12)
	var ee := _ice_extent(0, 1960, 9)
	var er := _ice_extent(0, 2040, 9)
	_check("ice clim: the recent September holds far less Arctic ice than the early one", er < 0.8 * ee, "%.2f vs %.2f" % [er, ee])
	_check("ice clim: the recent September matches the real recent Septembers (~4.5)", er > 3.5 and er < 5.8, "%.2f" % er)
	# Reading a point.
	_check("ice point: the pole is ice in March 2000", absf(GlobeSeaIce.concentration(89.5, 0.0, 2000, 3) - 1.0) < 1e-6)
	_check("ice point: Greenland is not ocean", is_nan(GlobeSeaIce.concentration(72.0, -40.0, 2000, 3)))
	_check("ice point: the Gulf of Mexico is off the polar grid", is_nan(GlobeSeaIce.concentration(25.0, -90.0, 2000, 3)))
	_check("ice point: Hudson Bay freezes in March and thaws by September",
		GlobeSeaIce.concentration(60.0, -85.0, 2000, 3) > 0.6 and GlobeSeaIce.concentration(60.0, -85.0, 2000, 9) < 0.05)
	_check("ice point: the Weddell Sea gains ice from February to September",
		GlobeSeaIce.concentration(-72.0, -40.0, 2000, 9) > GlobeSeaIce.concentration(-72.0, -40.0, 2000, 2))
	_check("ice point: the open Atlantic at 50 N has none", GlobeSeaIce.concentration(50.0, -30.0, 2000, 3) == 0.0)
	_check("ice point: Antarctica is not ocean", is_nan(GlobeSeaIce.concentration(-85.0, 0.0, 2000, 9)))
	# The interpolation, on a hand-made plane (a cell centre reads that cell).
	var hw := 304
	var hh := 448
	var cells := PackedByteArray()
	cells.resize(hw * hh)
	cells.fill(0)
	var mk := PackedByteArray()
	mk.resize(hw * hh)
	mk.fill(GlobeSeaIce.CELL_OCEAN)
	cells[300 * hw + 100] = 10
	cells[300 * hw + 101] = 20
	for dj in range(-1, 2):             # a coast cell (103, 300) ringed by ocean at 100 %
		for di in range(-1, 2):
			cells[(300 + dj) * hw + 103 + di] = 20
	mk[300 * hw + 103] = GlobeSeaIce.CELL_COAST
	for dj in range(-3, 4):             # a land block, 7 x 7, round (50, 50)
		for di in range(-3, 4):
			mk[(50 + dj) * hw + 50 + di] = GlobeSeaIce.CELL_LAND
	var pl := {"w": hw, "h": hh, "step": 5, "cells": cells}
	var mkd := {"w": hw, "h": hh, "cells": mk}
	var cen := func(i: float, j: float) -> Vector2:
		return GlobeSeaIce.unproject(0, float(g.x0) + i * 25000.0, float(g.y0) - j * 25000.0)
	var c0: Vector2 = cen.call(100.5, 300.5)
	_check("ice sample: a cell centre reads its cell (10 x 5 % = 0.5)", absf(GlobeSeaIce.sample(0, pl, mkd, c0.x, c0.y) - 0.5) < 1e-4)
	var c1: Vector2 = cen.call(101.0, 300.5)
	_check("ice sample: halfway between two cells is their mean (0.75)", absf(GlobeSeaIce.sample(0, pl, mkd, c1.x, c1.y) - 0.75) < 1e-4)
	var c2: Vector2 = cen.call(103.0, 300.5)
	_check("ice sample: a coast cell does not drag the value down (1.0)", absf(GlobeSeaIce.sample(0, pl, mkd, c2.x, c2.y) - 1.0) < 1e-4)
	var c3: Vector2 = cen.call(103.5, 300.5)
	_check("ice sample: the centre of a coast cell reads the nearest ocean cell (1.0)", absf(GlobeSeaIce.sample(0, pl, mkd, c3.x, c3.y) - 1.0) < 1e-4)
	var c4: Vector2 = cen.call(50.5, 50.5)
	_check("ice sample: the middle of a land block is NAN", is_nan(GlobeSeaIce.sample(0, pl, mkd, c4.x, c4.y)))
	_check("ice sample: off the grid is NAN", is_nan(GlobeSeaIce.sample(0, pl, mkd, 20.0, 0.0)))
	# The cap image a shader will draw.
	var mar := GlobeSeaIce.month_plane(0, 2000, 3)
	var img := GlobeSeaIce.equirect_image(0, mar, GlobeSeaIce.mask(0), 60.0, 2.0)
	_check("ice image: a 60-90 N cap at 2 degrees is 180 x 15 R8", img.get_width() == 180 and img.get_height() == 15
		and img.get_format() == Image.FORMAT_R8)
	_check("ice image: ice at the pole row, none over Greenland, none in the open Norwegian Sea",
		img.get_pixel(90, 0).r > 0.9 and img.get_pixel(int((-40.0 + 180.0) / 2.0), int((90.0 - 72.0) / 2.0)).r == 0.0
		and img.get_pixel(int((5.0 + 180.0) / 2.0), int((90.0 - 66.0) / 2.0)).r == 0.0)
	var sep := GlobeSeaIce.month_plane(1, 2000, 9)
	var simg := GlobeSeaIce.equirect_image(1, sep, GlobeSeaIce.mask(1), 60.0, 2.0)
	_check("ice image: the south cap runs -60 to -90, ice at its top edge in September, land at the pole",
		simg.get_height() == 15 and simg.get_pixel(70, 1).r > 0.5 and simg.get_pixel(90, 14).r == 0.0)
	_test_sea_ice_layer()


## F-050 slice 2b: the shader include's constants, which two months a date
## shows, the hover words, and the texture the shader reads.
func _test_sea_ice_layer() -> void:
	# The include mirrors GlobeSeaIce (the aurora pattern: read it as text).
	var inc := FileAccess.get_file_as_string("res://core/globe/sea_ice.gdshaderinc")
	_check("ice shader: the include is shipped and the surface shader includes it",
		inc.contains("float sea_ice_amount(") and inc.contains("texelFetch(")
		and FileAccess.get_file_as_string("res://scenes/ui/globe/globe_surface.gdshader").contains("res://core/globe/sea_ice.gdshaderinc"))
	var gn: Dictionary = GlobeSeaIce.GRIDS[0]
	var gsd: Dictionary = GlobeSeaIce.GRIDS[1]
	for pair in [["SI_A", GlobeSeaIce.ELL_A], ["SI_E2", GlobeSeaIce.ELL_E2], ["SI_LAT_TS", gn.lat_ts],
			["SI_CELL", gn.cell], ["SI_N_W", gn.w], ["SI_N_H", gn.h], ["SI_N_X0", gn.x0], ["SI_N_Y0", gn.y0],
			["SI_N_LON0", gn.lon0], ["SI_S_W", gsd.w], ["SI_S_H", gsd.h], ["SI_S_X0", gsd.x0],
			["SI_S_Y0", gsd.y0], ["SI_S_LON0", gsd.lon0], ["SI_MIN", GlobeSeaIce.ICE_MIN],
			["SI_FADE_FAR", GlobeSeaIce.FADE_FAR], ["SI_FADE_NEAR", GlobeSeaIce.FADE_NEAR],
			["SI_SHORE", GlobeSeaIce.SHORE_SHARE]]:
		var rx := RegEx.create_from_string("const float %s = (-?[0-9.]+);" % pair[0])
		var mm := rx.search(inc)
		_check("ice shader: %s == GlobeSeaIce" % pair[0],
			mm != null and absf(float(mm.get_string(1)) - float(pair[1])) < 1e-9, str(pair[0]))
	# Which two months a date shows.
	var jd_of := func(s: String) -> float:
		return GlobeMath.jd_from_unix(float(Time.get_unix_time_from_datetime_string(s)))
	var mid := GlobeSeaIce.month_pair(jd_of.call("2012-03-16T12:00:00"))
	_check("ice pair: the middle of March is all March (A = Mar, B = Apr, weight 0)",
		mid.ay == 2012 and mid.am == 3 and mid.by == 2012 and mid.bm == 4 and absf(float(mid.w)) < 1e-6, str(mid))
	var m15 := GlobeSeaIce.month_pair(jd_of.call("2012-03-15T02:00:00"))
	_check("ice pair: 15 March 2012 is between Feb and Mar, weight 28.6 / 30 days",
		m15.key == "2012-02|2012-03" and absf(float(m15.w) - 28.583333 / 30.0) < 1e-4, str(m15))
	var d20 := GlobeSeaIce.month_pair(jd_of.call("2011-12-20T00:00:00"))
	var j03 := GlobeSeaIce.month_pair(jd_of.call("2012-01-03T00:00:00"))
	_check("ice pair: Dec 20 and Jan 3 share the Dec 2011 / Jan 2012 pair across the new year",
		d20.key == "2011-12|2012-01" and j03.key == "2011-12|2012-01", "%s %s" % [d20.key, j03.key])
	_check("ice pair: the weight grows with the date (3.5 / 31, then 17.5 / 31 days)",
		absf(float(d20.w) - 3.5 / 31.0) < 1e-4 and absf(float(j03.w) - 17.5 / 31.0) < 1e-4, "%.4f %.4f" % [d20.w, j03.w])
	# The hover words, one real month and one typical month.
	var real_txt := GlobeSeaIce.hover_text(89.5, 0.0, 2012, 3)
	_check("ice hover: a real month names the percentage and the month",
		real_txt.begins_with(" · sea ice ") and real_txt.ends_with("% (Mar 2012)"), real_txt)
	var clim_txt := GlobeSeaIce.hover_text(89.5, 0.0, 2040, 3)
	_check("ice hover: a date past the record says typical month and why",
		clim_txt.begins_with(" · sea ice ") and clim_txt.contains("typical Mar, 2016–2025")
		and clim_txt.ends_with("(no record for this date)"), clim_txt)
	_check("ice hover: open water (50 N, 30 W) and Greenland say nothing",
		GlobeSeaIce.hover_text(50.0, -30.0, 2012, 3).is_empty() and GlobeSeaIce.hover_text(72.0, -40.0, 2012, 3).is_empty())
	_check("ice hover: under 15 % (the Beaufort in September 2012) and below 30 degrees say nothing",
		GlobeSeaIce.hover_text(75.0, 150.0, 2012, 9).is_empty() and GlobeSeaIce.hover_text(10.0, 0.0, 2012, 3).is_empty())
	# The texture the shader reads, for 15 March 2012 (Feb | Mar).
	var pr := GlobeSeaIce.month_pair(jd_of.call("2012-03-15T02:00:00"))
	var bn := GlobeSeaIce.pair_image(0, pr)
	var bs := GlobeSeaIce.pair_image(1, pr)
	var ni: Image = bn.get("image")
	var si: Image = bs.get("image")
	_check("ice texture: the north is 3 grids of 304 x 448 in R8, step 5 %",
		ni != null and ni.get_width() == 3 * 304 and ni.get_height() == 448 and ni.get_format() == Image.FORMAT_R8
		and absf(float(bn.step) - 5.0) < 1e-9)
	var mar_only := 1.0           # weight 1 = the second month, March 2012
	_check("ice texture: the pole reads as ice in March 2012 through the texture (>= 0.9)",
		ni != null and GlobeSeaIce.image_sample(0, ni, float(bn.step), 89.5, 0.0, mar_only) >= 0.9)
	var worst := 0.0
	for p in [[89.5, 0.0], [82.0, 100.0], [78.0, -160.0], [85.0, -90.0], [84.0, 30.0]]:
		var a := GlobeSeaIce.image_sample(0, ni, float(bn.step), p[0], p[1], mar_only)
		var b := GlobeSeaIce.concentration(p[0], p[1], 2012, 3)
		worst = maxf(worst, 9.0 if is_nan(a) or is_nan(b) else absf(a - b))
	_check("ice texture: the north texture reads like GlobeSeaIce.concentration at five ocean points",
		worst < 0.01, "worst %.4f" % worst)
	_check("ice texture: Greenland (72 N, 40 W) stays empty (land masked out)",
		is_nan(GlobeSeaIce.image_sample(0, ni, float(bn.step), 72.0, -40.0, mar_only)))
	var sp := GlobeSeaIce.month_pair(jd_of.call("2012-09-20T00:00:00"))    # Sep | Oct
	var bs9 := GlobeSeaIce.pair_image(1, sp)
	var si9: Image = bs9.get("image")
	var wd_img := GlobeSeaIce.image_sample(1, si9, float(bs9.step), -72.0, -40.0, 0.0)
	var wd := GlobeSeaIce.concentration(-72.0, -40.0, 2012, 9)
	_check("ice texture: the south is 3 grids of 316 x 332 and the Weddell Sea reads as in September 2012",
		si != null and si.get_width() == 3 * 316 and si.get_height() == 332 and not is_nan(wd_img)
		and absf(wd_img - wd) < 0.01 and wd > 0.5, "%.3f vs %.3f" % [wd_img, wd])
	_check("ice texture: Antarctica (85 S, 0) stays empty",
		is_nan(GlobeSeaIce.image_sample(1, si9, float(bs9.step), -85.0, 0.0, 0.0)))


## The 2026-12 pass: satellite gaps, near lamps, the solar layer's coast, snow.
func _test_fourth_pass() -> void:
	# The cloud mosaic's empty first and last columns take their neighbours'.
	var seam := Image.create(8, 4, false, Image.FORMAT_LA8)
	seam.fill(Color(0.5, 0.5, 0.5, 1.0))
	seam.fill_rect(Rect2i(0, 0, 1, 4), Color(0, 0, 0, 0))
	seam.fill_rect(Rect2i(7, 0, 1, 4), Color(0, 0, 0, 0))
	GlobeWeather.close_seam(seam)
	_check("clouds: no empty column at 180 degrees", seam.get_pixel(0, 2).a > 0.9 and seam.get_pixel(7, 2).a > 0.9
		and absf(seam.get_pixel(0, 2).r - 0.5) < 0.01, str(seam.get_pixel(0, 2)))
	# Which satellites a date may use, best first.
	var c24 := GlobeSatChain.chain("2024-07-01")
	_check("sat: a recent day starts with VIIRS and has something to fall back on",
		str(c24[0].layer).begins_with("VIIRS") and c24.size() >= 2 and c24.size() <= GlobeSatChain.MAX_STEPS, str(c24))
	_check("sat: 2001 has only Terra", str(GlobeSatChain.chain("2001-06-01")[0].layer).contains("Terra"), str(GlobeSatChain.chain("2001-06-01")))
	var c05 := GlobeSatChain.chain("2005-06-01")
	_check("sat: 2005 has Terra and Aqua the same day", str(c05[0].layer).contains("MODIS") and str(c05[1].layer).contains("MODIS")
		and str(c05[0].date) == str(c05[1].date) and str(c05[0].layer) != str(c05[1].layer), str(c05))
	# A black wedge is found and filled, and only the wedge.
	var base := Image.create(256, 256, false, Image.FORMAT_RGB8)
	base.fill(Color(0.4, 0.5, 0.6))
	base.fill_rect(Rect2i(100, 0, 24, 256), Color.BLACK)
	var other := Image.create(256, 256, false, Image.FORMAT_RGB8)
	other.fill(Color(0.4, 0.5, 0.6))
	var k := Vector3i(3, 2, 3)
	var lit := GlobeSatChain.lit_rows(k, "2024-06-21", 256 / GlobeSatChain.BLOCK)
	var g0 := GlobeSatChain.gaps(base, lit)
	var g1 := GlobeSatChain.gaps(other, lit)
	_check("sat: the gap between two orbits is found", absf(float(g0.share) - 24.0 / 256.0) < 0.03 and float(g1.share) == 0.0,
		"%.4f %.4f" % [float(g0.share), float(g1.share)])
	base = GlobeSatChain.fill(base, other, g0.mask, g1.mask)
	var dark := 0
	for x in range(0, 256, 4):
		dark += int(base.get_pixel(x, 128).g < 0.4)
	_check("sat: the gap is filled from the other satellite", dark == 0, "%d dark" % dark)
	var night := Image.create(256, 256, false, Image.FORMAT_RGB8)
	var kn := Vector3i(3, 2, 0)
	_check("sat: the polar night is not a gap",
		float(GlobeSatChain.gaps(night, GlobeSatChain.lit_rows(kn, "2024-12-21", 256 / GlobeSatChain.BLOCK)).share) == 0.0)
	# Near lamps: the window holds its middle, and is stitched in order.
	var o := GlobeCityLights.near_origin(52.4, 4.9)
	var mid := GlobeMath.tile_at(52.4, 4.9, GlobeCityLights.NEAR_Z)
	_check("lights: the near window is centred", o == Vector2i(mid.y - 2, mid.z - 2), str(o))
	var st := GlobeCityLights.stitch(o, func(kk: Vector3i) -> Image:
		var im := Image.create(256, 256, false, Image.FORMAT_RGB8)
		im.fill(Color8((kk.y - o.x) * 40, (kk.z - o.y) * 40, 0))
		return im if kk != Vector3i(8, o.x, o.y) else null)
	_check("lights: the window is stitched tile by tile", st.get_pixel(256 * 3 + 9, 256 * 1 + 9).is_equal_approx(Color8(120, 40, 0))
		and st.get_pixel(5, 5) == Color.BLACK)
	var ln := FileAccess.get_file_as_string("res://core/globe/globe_lights_near.gdshaderinc")
	_check("lights: the points hand over to the ground on the way down",
		ln.contains("LN_Z = %d;" % GlobeCityLights.NEAR_Z) and GlobeCityLights.ground_share(2.8) == 0.0
		and GlobeCityLights.ground_share(0.4) == 1.0 and GlobeCityLights.ground_share(0.8) > 0.2 and GlobeCityLights.ground_share(0.8) < 0.8)
	# The solar layer's land.
	var mask := GlobeOcean.parse(FileAccess.get_file_as_bytes(GlobeOcean.MASK_PATH))
	var sol := GlobeGhiOverlay.with_coast(GlobeGhiOverlay.build_image(
		func(_la: float, _lo: float) -> float: return 3.0, func(_lo: float, _la: float) -> bool: return false), mask)
	var land_at := func(lat: float, lon: float) -> float:
		return sol.get_pixel(int((lon + 180.0) / 360.0 * sol.get_width()), int((90.0 - lat) / 180.0 * sol.get_height())).g
	var arctic := ""
	for p in [[74.0, 100.0], [70.0, 69.0], [72.0, 120.0], [71.2, -179.5], [72.5, 142.0], [70.0, -156.0], [73.0, -87.5]]:
		if float(land_at.call(p[0], p[1])) < 0.9:
			arctic += str(p)
	_check("solar: the Arctic coast is land from Taymyr to Alaska", arctic.is_empty(), arctic)
	_check("solar: open sea is not", float(land_at.call(76.0, 75.0)) < 0.1 and float(land_at.call(89.0, 20.0)) < 0.1 and float(land_at.call(-16.5, -150.0)) < 0.1)
	# Snow.
	_check("snow: the data is there", GlobeSnow.has_data() and GlobeSnow.step() > 0 and not GlobeSnow.plane(2024, 1).is_empty())
	_check("snow: Siberia is white in January, bare in July", GlobeSnow.cover(62.0, 100.0, 2024, 1) > 0.8
		and GlobeSnow.cover(62.0, 100.0, 2024, 7) < 0.1,
		"%.2f %.2f" % [GlobeSnow.cover(62.0, 100.0, 2024, 1), GlobeSnow.cover(62.0, 100.0, 2024, 7)])
	_check("snow: the polar night keeps its snow", GlobeSnow.cover(72.5, 100.0, 2023, 12) > 0.6 and GlobeSnow.cover(68.0, -150.0, 2020, 1) > 0.8)
	_check("snow: none in the Sahara or on the sea", GlobeSnow.cover(23.0, 10.0, 2024, 1) < 0.05 and is_nan(GlobeSnow.cover(40.0, -40.0, 2024, 1)))
	_check("snow: Greenland keeps it all year", GlobeSnow.cover(74.0, -40.0, 2024, 7) > 0.8)
	var south := func(year: int) -> float:
		var s := 0.0
		for lo in range(-105, -84):
			s += GlobeSnow.cover(41.5, float(lo), year, 2)
		return s
	_check("snow: one winter is not another", absf(float(south.call(2010)) - float(south.call(2012))) > 2.0,
		"%.1f %.1f" % [float(south.call(2010)), float(south.call(2012))])
	_check("snow: a month with no record is the average", not bool(GlobeSnow.plane(1995, 1).record)
		and not bool(GlobeSnow.plane(2001, 6).record) and bool(GlobeSnow.plane(2011, 1).record))
	_check("snow: a damaged file is refused", GlobeSnow.parse(PackedByteArray()).is_empty()
		and GlobeSnow.parse("SNOWxxxxxxxxxxxxxxxxxxxx".to_ascii_buffer()).is_empty())
	var inc := FileAccess.get_file_as_string("res://core/globe/globe_snow.gdshaderinc")
	_check("snow: the shader has the same numbers", inc.contains("SNW_FADE_NEAR = %.3f;" % GlobeSnow.FADE_NEAR)
		and inc.contains("SNW_FADE_FAR = %.3f;" % GlobeSnow.FADE_FAR) and inc.contains("SNW_LAT_BOTTOM = %.1f;" % GlobeSnow.LAT_BOTTOM))


func _test_ocean() -> void:
	var inc := FileAccess.get_file_as_string("res://core/globe/globe_ocean.gdshaderinc")
	var surf := FileAccess.get_file_as_string("res://scenes/ui/globe/globe_surface.gdshader")
	_check("ocean shader: the include is there and the surface shader includes it",
		inc.contains("float ocean_glint(") and surf.contains("res://core/globe/globe_ocean.gdshaderinc"))
	var consts := (GlobeOcean as Script).get_script_constant_map()
	var rx := RegEx.create_from_string("const float OC_([A-Z0-9_]+) = (-?[0-9.]+);")
	var found := rx.search_all(inc)
	var bad := "" if found.size() >= 12 else "only %d constants" % found.size()
	for m in found:
		var name := m.get_string(1)
		if not bad.is_empty():
			break
		if not consts.has(name) or absf(float(consts[name]) - float(m.get_string(2))) > 1e-9:
			bad = name
	_check("ocean shader: every OC_ constant == GlobeOcean", bad.is_empty(), bad)
	var sv_ok := true
	for pr in [[0.0, 0.003], [2.0, 0.01324], [7.0, 0.03884], [15.0, 0.0798]]:
		if absf(GlobeOcean.slope_var(pr[0]) - float(pr[1])) > 1e-9:
			sv_ok = false
	_check("ocean: slope variance at 0, 2, 7, 15 m/s (Cox and Munk)", sv_ok)
	var up := Vector3(0, 0, 1)
	for pr in [[2.0, 0.377644], [7.0, 0.128733], [15.0, 0.062657]]:
		var g := GlobeOcean.glint_raw(up, up, up, pr[0])
		_check("ocean: glint overhead at %d m/s" % int(pr[0]), absf(g - float(pr[1])) < 1e-4, "%.6f" % g)
	var off := func(deg: float) -> Vector3:
		var r := deg_to_rad(deg)
		return Vector3(sin(r), 0.0, cos(r))
	var t10: Vector3 = off.call(10.0)
	var g10 := GlobeOcean.glint_raw(up, t10, t10, 7.0)
	_check("ocean: glint at 10 degrees of tilt, 7 m/s", absf(g10 - 0.062414) < 1e-4, "%.6f" % g10)
	var t20: Vector3 = off.call(20.0)
	var g20 := GlobeOcean.glint_raw(up, t20, t20, 15.0)
	_check("ocean: glint at 20 degrees of tilt, 15 m/s", absf(g20 - 0.016258) < 1e-4, "%.6f" % g20)
	var g60 := GlobeOcean.glint_raw(up, off.call(60.0), off.call(-60.0), 7.0)
	_check("ocean: glint mirrored at 60 degrees, 7 m/s", absf(g60 - 0.651712) < 1e-4, "%.6f" % g60)
	var g0 := GlobeOcean.glint_raw(up, up, up, 0.0)
	_check("ocean: no wind stays finite", is_finite(g0) and absf(g0 - 1.666667) < 1e-4, "%.6f" % g0)
	_check("ocean: nothing on the night side",
		GlobeOcean.glint(up, off.call(100.0), up, 7.0, 1.0) == 0.0)
	var limb := GlobeOcean.glint(up, off.call(85.0), off.call(-85.0), 7.0, 1.0)
	_check("ocean: the mirror at the limb stays within 1", is_finite(limb) and limb >= 0.0 and limb <= 1.0, str(limb))
	_check("ocean: calm is brighter overhead, windy brighter 20 degrees off",
		GlobeOcean.glint_raw(up, up, up, 2.0) > GlobeOcean.glint_raw(up, up, up, 15.0)
		and GlobeOcean.glint_raw(up, t20, t20, 15.0) > GlobeOcean.glint_raw(up, t20, t20, 2.0))
	var bytes := FileAccess.get_file_as_bytes(GlobeOcean.MASK_PATH)
	var mask := GlobeOcean.parse(bytes)
	var junk := bytes.slice(0, 64)
	junk[0] = 0
	_check("ocean mask: 8192 x 4096 R8, damaged bytes give null",
		mask != null and mask.get_width() == GlobeOcean.W and mask.get_height() == GlobeOcean.H
		and mask.get_format() == Image.FORMAT_R8 and GlobeOcean.parse(junk) == null
		and GlobeOcean.parse(bytes.slice(0, 12)) == null and GlobeOcean.parse(PackedByteArray()) == null)
	if mask == null:
		return
	var at := func(lat: float, lon: float) -> int: return GlobeOcean.value_at(mask, lat, lon)
	_check("ocean mask: water in the Pacific, the Black Sea and the Baltic",
		at.call(0.0, -160.0) >= 128 and at.call(43.0, 34.0) >= 128 and at.call(58.0, 20.0) >= 128,
		"%d %d %d" % [at.call(0.0, -160.0), at.call(43.0, 34.0), at.call(58.0, 20.0)])
	_check("ocean mask: not the Caspian, Lake Superior or the Ross and Ronne ice shelves",
		at.call(42.0, 50.5) == 0 and at.call(47.7, -87.5) == 0 and at.call(-81.0, -175.0) == 0
		and at.call(-79.0, -60.0) == 0)
	_check("ocean mask: the mid-Pacific is deeper than the North Sea",
		at.call(0.0, -160.0) > at.call(56.0, 3.0) and at.call(56.0, 3.0) >= 128,
		"%d %d" % [at.call(0.0, -160.0), at.call(56.0, 3.0)])
	var fu := Grib2Decoder.to_field(Grib2Decoder.decode(FileAccess.get_file_as_bytes(
		"res://core/globe/testdata/gfs_2026110500_f000_ugrd10m.grb2")))
	var fv := Grib2Decoder.to_field(Grib2Decoder.decode(FileAccess.get_file_as_bytes(
		"res://core/globe/testdata/gfs_2026110500_f000_vgrd10m.grb2")))
	var si := GlobeWindField.speed_image(fu, fv)
	var worst := 0.0
	for p in [[0.5, -150.5], [64.5, -21.5], [-45.5, 179.5]]:
		var x := int(floorf(float(p[1]) + 180.0))
		var y := int(floorf(90.0 - float(p[0])))
		var got := si.get_pixel(x, y).r * GlobeOcean.WIND_SCALE
		worst = maxf(worst, absf(got - GlobeWindField.speed_at(fu, fv, p[0], p[1])))
	_check("ocean wind: the speed image matches the GFS field at three cells",
		si.get_width() == 360 and si.get_height() == 180 and si.get_format() == Image.FORMAT_R8
		and worst < 0.1, "worst %.3f m/s" % worst)
	var flat := Image.create(360, 180, false, Image.FORMAT_R8)
	flat.fill(Color(0.5, 0.5, 0.5))
	var pair := GlobeOcean.wind_pair_image(si, flat)
	_check("ocean wind: the pair holds the new field on top and the old below",
		pair.get_width() == 360 and pair.get_height() == 360
		and pair.get_pixel(29, 90).r == si.get_pixel(29, 90).r
		and pair.get_pixel(29, 270).r == flat.get_pixel(29, 90).r
		and GlobeOcean.wind_pair_image(si, null).get_pixel(0, 180).r == GlobeOcean.flat_wind_image().get_pixel(0, 0).r)
	var at_overlay := surf.find("if (has_overlay) {")
	var at_glint := surf.find("ocean_glint(")
	var at_haze := surf.find("rim * haze")
	_check("ocean shader: the glint comes after the data layer and under the rim haze",
		at_overlay >= 0 and at_glint > at_overlay and at_haze > at_glint,
		"%d %d %d" % [at_overlay, at_glint, at_haze])
	# Slice 2, the look: the glint's shape and colour, the sky's reflection,
	# and the video zoom waiting for the mask.
	var rx3 := RegEx.create_from_string("const vec3 OC_([A-Z0-9_]+) = vec3\\((-?[0-9.]+), (-?[0-9.]+), (-?[0-9.]+)\\);")
	var found3 := rx3.search_all(inc)
	var bad3 := "" if found3.size() == 4 else "%d vec3 constants" % found3.size()
	for m in found3:
		var name3 := m.get_string(1)
		if not bad3.is_empty():
			break
		var want := Vector3(float(m.get_string(2)), float(m.get_string(3)), float(m.get_string(4)))
		if not consts.has(name3) or not (consts[name3] is Vector3) or (consts[name3] as Vector3).distance_to(want) > 1e-6:
			bad3 = name3
	_check("ocean shader: every OC_ colour == GlobeOcean", bad3.is_empty(), bad3)
	var gx := GlobeOcean.glint_x(up, up, up, 7.0)
	var gl7 := GlobeOcean.glint(up, up, up, 7.0, 1.0)
	_check("ocean: the shaped glint overhead at 7 m/s (1.24 x peak ^ 0.3)",
		absf(gx - 0.67035) < 1e-3 and absf(gl7 - 0.67035 / pow(1.0 + pow(0.67035 / GlobeOcean.GLINT_MAX, 4.0), 0.25)) < 1e-3
		and GlobeOcean.glint(up, up, up, 7.0, 0.0) == 0.0, "%.5f %.5f" % [gx, gl7])
	var t25: Vector3 = off.call(25.0)
	var t2: Vector3 = off.call(2.0)
	var g2 := GlobeOcean.glint(up, up, up, 2.0, 1.0)
	var g15 := GlobeOcean.glint(up, up, up, 15.0, 1.0)
	_check("ocean: one soft peak, no plateau, a long tail, dimmer in wind",
		gl7 > 0.55 and gl7 < 0.72 and g2 > gl7 and gl7 > g15 and g2 < 0.9 and g15 > 0.4
		and GlobeOcean.glint(up, t2, t2, 7.0, 1.0) < 0.96 * gl7
		and GlobeOcean.glint(up, t10, t10, 7.0, 1.0) < 0.5 * gl7
		and GlobeOcean.glint_x(up, t25, t25, 7.0) > 3.0 * GlobeOcean.glint_raw(up, t25, t25, 7.0)
		and GlobeOcean.glint(up, t25, t25, 7.0, 1.0) < 0.05
		and GlobeOcean.glint(up, up, up, 7.0, 1000.0) <= GlobeOcean.GLINT_MAX + 1e-6 and GlobeOcean.GLINT_MAX < 0.85,
		"%.4f at 10, %.4f at 25 degrees" % [GlobeOcean.glint(up, t10, t10, 7.0, 1.0), GlobeOcean.glint(up, t25, t25, 7.0, 1.0)])
	var tw := GlobeOcean.sun_tint(1.0, 1.0, 1.0)
	var tl := GlobeOcean.sun_tint(0.1, 0.7, 1.0)
	var tf := GlobeOcean.sun_tint(1.0, 1.0, 0.0)
	_check("ocean: the glint is near white overhead, warm under a low Sun, blue when faint",
		tw.is_equal_approx(GlobeOcean.SUN) and tw.z > 0.9 and tl.x > 2.0 * tl.z and tl.x > tl.y and tl.y > tl.z
		and GlobeOcean.sun_tint(0.0, 0.0, 1.0).x > 0.0
		and tf.is_equal_approx(GlobeOcean.SILVER) and tf.z > 2.0 * tf.x and tf.z > tf.y
		and GlobeOcean.sun_tint(0.15, 0.7, 0.0).x > GlobeOcean.sun_tint(0.15, 0.7, 0.0).z,
		"%s %s %s" % [str(tw), str(tl), str(tf)])
	_check("ocean: the sky's reflection head on is water's 2 %",
		absf(GlobeOcean.sky(1.0, 1.0) - GlobeOcean.F0) < 1e-9, "%.4f" % GlobeOcean.sky(1.0, 1.0))
	_check("ocean: the sky's reflection at the limb is held to its limit",
		GlobeOcean.sky(0.02, 1.0) == GlobeOcean.SKY_MAX and GlobeOcean.sky(-0.5, 1.0) == GlobeOcean.SKY_MAX
		and GlobeOcean.sky(0.5, 1.0) < GlobeOcean.sky(0.3, 1.0) and GlobeOcean.SKY_MAX <= 0.35,
		"%.4f" % GlobeOcean.sky(0.02, 1.0))
	_check("ocean: no sky reflection at night, no glint near the ground",
		GlobeOcean.sky(0.05, -0.2) == 0.0 and GlobeOcean.sky(1.0, GlobeOcean.SKY_DARK) == 0.0
		and GlobeOcean.glint_fade(GlobeOcean.GLINT_NEAR) == 0.0 and GlobeOcean.glint_fade(0.2) == 0.0
		and GlobeOcean.glint_fade(2.8) == 1.0 and GlobeOcean.GLINT_NEAR >= GlobeOcean.FADE_NEAR)
	var view_src := FileAccess.get_file_as_string("res://scenes/ui/globe/globe_view.gd")
	var stage_src := FileAccess.get_file_as_string("res://core/climelapse/climelapse_zoom_stage.gd")
	var at_gate := view_src.find("func _film_settled()")
	var gate := view_src.substr(at_gate, 400) if at_gate >= 0 else ""
	var at_step := view_src.find("\t_step_ocean(dt)")
	var at_ready := view_src.find("_film_ready = _film_settled()")
	_check("ocean: a video zoom follows the Ocean setting and waits for the mask, never for good",
		gate.contains("_ocean_on and _ocean_task >= 0 and not ocean_ready()")
		and at_step >= 0 and at_ready > at_step
		and stage_src.contains("_globe.set_ocean(GlobeOcean.pref_on())")
		and surf.contains("ocean_sky(") and surf.contains("ocean_glint_fade(") and surf.contains("ocean_sun_tint("))


func _test_labels_and_climate() -> void:
	_check("labels: an address becomes its town",
		GlobeMode.short_name("1234 Made Up Road, Mount Vernon, Skagit County, Washington, 00000, United States") == "Mount Vernon")
	_check("labels: a road with no number is skipped",
		GlobeMode.short_name("Fir Road, Mount Vernon, Washington, United States") == "Mount Vernon")
	_check("labels: a plain place name stays", GlobeMode.short_name("Bombay Beach, Imperial County, California") == "Bombay Beach")
	_check("labels: a short name stays whole", GlobeMode.short_name("My camp") == "My camp")
	var long := GlobeMode.short_name("The very long name of a world somebody typed")
	_check("labels: a long name is cut", long.length() == GlobeMode.PIN_NAME_MAX and long.ends_with("…"), long)
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/globe/testdata/power_clim_mtvernon.json"))
	var c := GlobeClimate.parse(d)
	_check("climate: Mount Vernon parses", bool(c.ok) and absf(float(c.ws50.ann) - 3.4) < 1e-9
		and absf(float(c.t2m.ann) - 9.88) < 1e-9 and (c.rain.monthly as PackedFloat64Array).size() == 12)
	_check("climate: grid key is 0.5 deg", GlobeClimate.key_of(48.4321, -122.1234) == "48.5,-122.0")
	# 3.4 m/s at 50 m -> 3.718 at 100 m; 0.5 * 1.225 * (6/pi) * 3.718^3 = 59.7 W/m2
	_check("climate: mean power at 100 m by hand", absf(GlobeClimate.power_100m(3.4) - 59.7) < 0.5,
		"%.2f" % GlobeClimate.power_100m(3.4))
	var wl := GlobeClimate.wind_line(c)
	_check("climate: the wind line", wl.contains("3.4 m/s at 50 m") and wl.contains("2.1 at 10 m") and wl.contains("W/m² at 100 m"), wl)
	var tl := GlobeClimate.temp_line(c)
	_check("climate: the temperature line", tl.contains("Average 9.9 °C") and tl.contains("Dec 4 °C") and tl.contains("Aug 17 °C"), tl)
	var rl := GlobeClimate.rain_line(c)
	_check("climate: the rain line", rl.contains("3.6 mm/day") and rl.contains("wettest Nov") and rl.contains("driest Jul"), rl)
	_check("climate: the cloud line", GlobeClimate.cloud_line(c).contains("68 %") and GlobeClimate.cloud_line(c).contains("clearest Jul"))


## F-024: the oval is where the light is, the horizon supplies the viewline.
## Mount Vernon (53.7 deg magnetic) and Berlin (52.2) see nothing on an ordinary
## night even right down at the horizon; Kp 5 sits low toward the pole; Kp 9
## (and the May 2024 storm's 8.3) is overhead. Checked at magnetic midnight,
## where the oval reaches furthest south.
func _test_aurora_from_ground(may_sun: Vector3) -> void:
	_check("aurora: extinction is 1 at the zenith and dims the horizon",
		absf(AuroraModel.extinction(90.0) - 1.0) < 1e-3 and AuroraModel.extinction(2.0) < 0.1
		and AuroraModel.extinction(10.0) > 0.4, "%.3f %.3f" % [AuroraModel.extinction(2.0), AuroraModel.extinction(10.0)])
	for site: Array in [["Mount Vernon", 48.4321, -122.1234], ["Berlin", 52.52, 13.405]]:
		var lat := float(site[1])
		var lon := float(site[2])
		var sun := _midnight_sun(lat, lon)
		var b := AuroraModel.pole_bearing(lat, lon)
		var worst := 0.0
		for kp: float in [0.0, 1.0, 2.0, 3.0]:
			for e: float in [0.5, 1.0, 2.0, 4.0, 8.0, 15.0, 30.0, 60.0]:
				worst = maxf(worst, AuroraModel.sky_strength(lat, lon, b, e, kp, sun))
			worst = maxf(worst, AuroraModel.strength(GlobeMath.to_unit(lat, lon), kp, sun))
		_check("aurora: %s sees nothing up to Kp 3, not even on the horizon" % site[0],
			worst < 0.35 * AuroraModel.VISIBLE, "%.3f" % worst)
		_check("aurora: %s at Kp 2 is not seen" % site[0], AuroraModel.seen_from(lat, lon, 2.0, sun) == "")
		_check("aurora: %s at Kp 9 is overhead" % site[0], AuroraModel.seen_from(lat, lon, 9.0, sun) == "overhead")
	var mvsun := _midnight_sun(48.4321, -122.1234)
	_check("aurora: Mount Vernon at Kp 5 is low toward the pole",
		AuroraModel.seen_from(48.4321, -122.1234, 5.0, mvsun) == "low toward the pole",
		AuroraModel.seen_from(48.4321, -122.1234, 5.0, mvsun))
	_check("aurora: the May 2024 storm (Kp 8.3) is overhead at Mount Vernon",
		AuroraModel.seen_from(48.4321, -122.1234, 8.3, may_sun) == "overhead")
	var inc := FileAccess.get_file_as_string("res://core/globe/aurora.gdshaderinc")
	_check("aurora: the ground sky has its own curtains and no horizon boost",
		inc.contains("float aur_ground_curtain(") and not inc.contains("inversesqrt") and inc.contains("aur_air_mass"))


## A sun direction that puts a site at its own magnetic midnight.
func _midnight_sun(lat: float, lon: float) -> Vector3:
	var p := GlobeMath.to_unit(lat, lon)
	var pole := AuroraModel.pole_dir()
	return -(p - pole * p.dot(pole)).normalized()


func _test_aurora() -> void:
	# The shader include mirrors AuroraModel's constants.
	var inc := FileAccess.get_file_as_string("res://core/globe/aurora.gdshaderinc")
	for pair in [["AUR_EQ_MID0", AuroraModel.EQ_MID0], ["AUR_EQ_PER_KP", AuroraModel.EQ_PER_KP],
			["AUR_EQ_NOON", AuroraModel.EQ_NOON], ["AUR_WIDTH0", AuroraModel.WIDTH0],
			["AUR_WIDTH_PER_KP", AuroraModel.WIDTH_PER_KP], ["AUR_OVATION_FULL", AuroraModel.OVATION_FULL], ["AUR_OVATION_MIN", AuroraModel.OVATION_MIN],
			["AUR_EXT_K", AuroraModel.EXT_K], ["AUR_VISIBLE", AuroraModel.VISIBLE]]:
		var rx := RegEx.create_from_string("const float %s = ([0-9.]+);" % pair[0])
		var mm := rx.search(inc)
		_check("aurora: shader %s == model" % pair[0], mm != null and absf(float(mm.get_string(1)) - float(pair[1])) < 1e-9)
	var pole := AuroraModel.pole_dir()
	_check("aurora: the geomagnetic pole is at 90 mag lat", absf(AuroraModel.mag_lat(pole) - 90.0) < 0.05)
	_check("aurora: Mount Vernon is ~54 deg magnetic", absf(AuroraModel.mag_lat(GlobeMath.to_unit(48.4321, -122.1234)) - 54.0) < 1.5,
		"%.2f" % AuroraModel.mag_lat(GlobeMath.to_unit(48.4321, -122.1234)))
	_check("aurora: the edge at midnight follows Kp", absf(AuroraModel.edge_lat(3.0, 0.0) - 60.5) < 1e-9
		and absf(AuroraModel.edge_lat(9.0, 0.0) - 48.5) < 1e-9)
	_check("aurora: the day side edge is EQ_NOON higher", absf(AuroraModel.edge_lat(3.0, PI) - 69.5) < 1e-9)
	# A sun over lon 0 at the equinox: a point at the pole's meridian on the
	# far side is near magnetic midnight, the one under the sun near noon.
	var sun := GlobeMath.to_unit(0.0, 0.0)
	var night := GlobeMath.to_unit(60.0, 180.0)
	var day := GlobeMath.to_unit(60.0, 0.0)
	_check("aurora: midnight and noon", AuroraModel.from_midnight(night, sun) < 0.6 and AuroraModel.from_midnight(day, sun) > 2.5,
		"%.2f %.2f" % [AuroraModel.from_midnight(night, sun), AuroraModel.from_midnight(day, sun)])
	# Peak of the band at midnight: mag lat = edge + width / 2.
	var best := 0.0
	var best_lat := 0.0
	for i in 400:
		var ml := 40.0 + i * 0.1
		var q := _point_at_mag_lat(ml, sun)
		var st := AuroraModel.strength(q, 5.0, sun)
		if st > best:
			best = st
			best_lat = absf(AuroraModel.mag_lat(q))
	var want := AuroraModel.edge_lat(5.0, 0.0) + 0.5 * AuroraModel.width(5.0, 0.0)
	_check("aurora: the band peaks mid-oval", absf(best_lat - want) < 1.2, "%.2f vs %.2f" % [best_lat, want])
	_check("aurora: stronger with Kp", AuroraModel.strength(_point_at_mag_lat(56.0, sun), 7.0, sun)
		> AuroraModel.strength(_point_at_mag_lat(56.0, sun), 2.0, sun) * 5.0)
	_check("aurora: the southern oval too", AuroraModel.strength(-_point_at_mag_lat(-best_lat, sun), 5.0, sun) > 0.0)
	_check("aurora: a 10 deg ray reaches 110 km ~ 500 km away", absf(AuroraModel.ground_km(10.0) - 502.0) < 20.0,
		"%.0f km" % AuroraModel.ground_km(10.0))
	_check("aurora: G scale", AuroraModel.g_scale(4.0) == "" and AuroraModel.g_scale(5.0) == "G1"
		and AuroraModel.g_scale(9.0) == "G5" and AuroraModel.g_scale(7.0) == "G3")
	# May 10-11, 2024: Kp 9 — the aurora reached Mount Vernon's sky at night.
	var msun := GlobeMath.sun_dir(GlobeMath.jd_from_unix(Time.get_unix_time_from_datetime_string("2024-05-11T07:00:00")))
	_check("aurora: Kp 9 is overhead at Mount Vernon at night", AuroraModel.seen_from(48.4321, -122.1234, 9.0, msun) == "overhead")
	_check("aurora: Kp 1 is not seen there", AuroraModel.seen_from(48.4321, -122.1234, 1.0, msun) == "")
	_test_aurora_from_ground(msun)
	# Space weather parsers.
	var g: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/globe/testdata/gfz_kp_2024-05-10.json"))
	var gs := SpaceWeatherService.parse_gfz(g)
	var t11 := float(Time.get_unix_time_from_datetime_string("2024-05-11T01:30:00"))
	_check("aurora: GFZ archive parses (Kp 9 on 11 May 00-03 UTC)", gs.size() == 16 and absf(SpaceWeatherService.lookup(gs, t11) - 9.0) < 1e-6)
	var f: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/globe/testdata/swpc_kp_forecast.json"))
	var fs := SpaceWeatherService.parse_swpc(f)
	var has_fc := false
	for r in fs:
		if str(r[2]) == "predicted":
			has_fc = true
	_check("aurora: SWPC observed + forecast parse", fs.size() > 50 and has_fc, "%d rows" % fs.size())
	var o: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/globe/testdata/ovation_sample.json"))
	var ov := SpaceWeatherService.parse_ovation(o)
	var img: Image = ov.image
	_check("aurora: OVATION grid parses", img.get_width() == 360 and img.get_height() == 181 and float(ov.max) > 0.0
		and float(ov.forecast) > float(ov.obs))
	_check("aurora: month keys", SpaceWeatherService.month_key(t11) == "2024-05")


func _test_globe_improvements() -> void:
	# Field-line curtains. A dipole leans equatorward as it rises: colatitude grows.
	var lo: Dictionary = AuroraCurtains.sample(5.0, 0.0, 1, AuroraCurtains.H0_KM)
	var hi: Dictionary = AuroraCurtains.sample(5.0, 0.0, 1, AuroraCurtains.H1_KM)
	_check("curtains: the footpoint sits on the oval",
		absf(absf(float(lo.mag_lat)) - absf(float(lo.peak))) < 0.2,
		"%.2f vs %.2f" % [float(lo.mag_lat), float(lo.peak)])
	_check("curtains: colatitude grows with height (leans equatorward)",
		float(hi.theta) > float(lo.theta) + 1e-4, "%.5f -> %.5f" % [float(lo.theta), float(hi.theta)])
	var pole := AuroraModel.pole_dir()
	_check("curtains: magnetic longitude stays put up the line",
		absf(wrapf(AuroraCurtains.mag_lon(lo.pos, pole) - AuroraCurtains.mag_lon(hi.pos, pole), -PI, PI)) < 1e-3)
	var south: Dictionary = AuroraCurtains.sample(5.0, 0.0, -1, AuroraCurtains.H0_KM)
	_check("curtains: the southern line is the southern oval",
		float(south.mag_lat) < 0.0 and absf(absf(float(south.mag_lat)) - absf(float(south.peak))) < 0.2,
		"%.2f" % float(south.mag_lat))
	var mesh := AuroraCurtains.build_mesh(5.0, GlobeMath.to_unit(0.0, 0.0))
	_check("curtains: the sheet mesh is built", mesh.get_surface_count() == 1)
	# Continuous: one closed strip per sheet per hemisphere, every column joined
	# to the next (the first cut was 72 ribbons with gaps between them).
	var arr := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var cols_per_sheet := (AuroraCurtains.LON_STEPS + 1) * (AuroraCurtains.H_STEPS + 1)
	_check("curtains: three sheets per hemisphere, columns shared",
		verts.size() == 2 * AuroraCurtains.SHEETS.size() * cols_per_sheet, str(verts.size()))
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	_check("curtains: every column is stitched to its neighbour",
		idx.size() == 2 * AuroraCurtains.SHEETS.size() * AuroraCurtains.LON_STEPS * AuroraCurtains.H_STEPS * 6)
	var seam_gap := verts[0].distance_to(verts[AuroraCurtains.LON_STEPS * (AuroraCurtains.H_STEPS + 1)])
	_check("curtains: the strip closes on itself", seam_gap < 1e-5, "%.6f" % seam_gap)
	var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	_check("curtains: the sheet normal is tangent (poleward)", absf(norms[0].dot(verts[0].normalized())) < 0.05)
	var inc := FileAccess.get_file_as_string("res://core/globe/aurora.gdshaderinc")
	_check("curtains: the shader include carries the fold and band functions",
		inc.contains("float aur_fold(") and inc.contains("float aurora_band("))
	# Polar cap UV.
	var centre := GlobePolarFill.uv_of(90.0, 40.0)
	_check("poles: the pole is the centre of the cap texture", centre.distance_to(Vector2(0.5, 0.5)) < 1e-4)
	var rim := GlobePolarFill.latlon_of(true, 0.5, 0.0)
	_check("poles: the cap's outer ring is the Mercator limit",
		absf(float(rim[0]) - GlobeMath.MERCATOR_MAX_LAT) < 1e-4, "%.5f" % float(rim[0]))
	var back := GlobePolarFill.uv_of(87.0, 40.0)
	var ll := GlobePolarFill.latlon_of(true, back.x, back.y)
	_check("poles: cap UV round trip", absf(float(ll[0]) - 87.0) < 1e-3 and absf(float(ll[1]) - 40.0) < 1e-2,
		"%s" % str(ll))
	# A year of time, and the numbers on the readout.
	var eq_jd := GlobeMath.jd_from_unix(1710903960.0)
	var so_jd := GlobeMath.jd_from_unix(1718916660.0)
	_check("time: equinox day length at the equator is 12 h",
		absf(GlobeMath.day_length_hours(0.0, eq_jd) - 12.0) < 0.15,
		"%.3f" % GlobeMath.day_length_hours(0.0, eq_jd))
	_check("time: June solstice is a polar day at 80 N", GlobeMath.day_length_hours(80.0, so_jd) == 24.0)
	_check("time: June solstice is a polar night at 80 S", GlobeMath.day_length_hours(-80.0, so_jd) == 0.0)
	var sub := GlobeMath.subsolar_point(so_jd)
	_check("time: the Sun is overhead at the subsolar point",
		GlobeMath.solar_elevation_deg(sub[0], sub[1], so_jd) > 89.0)
	_check("time: the strip spans a year both ways", absf(GlobeMode.TIME_SPAN_H - 366.0 * 24.0) < 1e-6)
	var track := AnalemmaPaths.subsolar_track(so_jd)
	var worst_lat := 0.0
	var half := int(track.size() / 2)
	var ref_lon := GlobeMath.subsolar_point(so_jd)[1]
	var lon_lo := 0.0
	var lon_hi := 0.0
	var mid_err := 0.0
	for i in track.size():
		var pll := GlobeMath.to_latlon(track[i])
		worst_lat = maxf(worst_lat, absf(pll[0]))
		var dl := wrapf(pll[1] - ref_lon, -180.0, 180.0)
		lon_lo = minf(lon_lo, dl)
		lon_hi = maxf(lon_hi, dl)
		if i == half:
			mid_err = maxf(absf(pll[0] - sub[0]), absf(wrapf(pll[1] - sub[1], -180.0, 180.0)))
	_check("paths: the subsolar track stays inside the tropics", worst_lat < 23.5 and worst_lat > 23.0,
		"%.3f" % worst_lat)
	_check("paths: the equation of time spreads the track in longitude", lon_hi - lon_lo > 2.0,
		"%.2f deg" % (lon_hi - lon_lo))
	_check("paths: the middle of the track is that day", mid_err < 0.05, "%.4f" % mid_err)
	var sky := AnalemmaPaths.sun_sky(0.0, 0.0, 2024, 12.0)
	var alt_lo := 90.0
	var alt_hi := -90.0
	var unit_ok := true
	for d in sky:
		if absf(d.length() - 1.0) > 1e-3:
			unit_ok = false
		var alt := rad_to_deg(asin(clampf(d.y, -1.0, 1.0)))
		alt_lo = minf(alt_lo, alt)
		alt_hi = maxf(alt_hi, alt)
	_check("paths: the sky analemma is unit directions with a seasonal swing",
		unit_ok and sky.size() >= 365 and alt_hi - alt_lo > 20.0, "%.1f..%.1f" % [alt_lo, alt_hi])
	var g0 := AnalemmaPaths.equatorial_to_globe(0.0) * Vector3(1, 0, 0)
	_check("paths: GMST 0 puts RA 0 on longitude 0", g0.distance_to(Vector3(0, 0, 1)) < 1e-5)
	var g90 := AnalemmaPaths.equatorial_to_globe(90.0) * Vector3(1, 0, 0)
	_check("paths: GMST 90 puts RA 0 on longitude -90", g90.distance_to(Vector3(-1, 0, 0)) < 1e-5)
	# The line mesh: two vertices per point, the tangent as the normal, sides -1 / +1.
	var pts := PackedVector3Array([Vector3(0, 0, 1), Vector3(0.1, 0, 1), Vector3(0.2, 0, 1), Vector3(0.3, 0, 1)])
	var lm := AnalemmaPaths.line_mesh(pts, 0.5)
	var la := lm.surface_get_arrays(0)
	var lv: PackedVector3Array = la[Mesh.ARRAY_VERTEX]
	var ln: PackedVector3Array = la[Mesh.ARRAY_NORMAL]
	var lu: PackedVector2Array = la[Mesh.ARRAY_TEX_UV]
	_check("paths: line mesh doubles every point", lv.size() == 8 and lv[0] == lv[1] and lv[6] == pts[3])
	_check("paths: the normal is the tangent", ln[2].normalized().distance_to(Vector3(1, 0, 0)) < 0.02, str(ln[2]))
	_check("paths: sides and the fraction along", lu[0].x == -1.0 and lu[1].x == 1.0 and absf(lu[7].y - 1.0) < 1e-6)
	var broken := AnalemmaPaths.line_mesh(PackedVector3Array([Vector3(0, 0, 1), Vector3(0, 0, -1), Vector3(0.1, 0, -1), Vector3(0.2, 0, -1)]), 0.5)
	var bi: PackedInt32Array = broken.surface_get_arrays(0)[Mesh.ARRAY_INDEX]
	_check("paths: a jump breaks the strip", bi.size() == 12, str(bi.size()))
	var orbit := AnalemmaPaths.moon_orbit(so_jd, 27.32, 1.0)
	var r_lo := INF
	var r_hi := 0.0
	for q in orbit:
		r_lo = minf(r_lo, q.length())
		r_hi = maxf(r_hi, q.length())
	_check("paths: the Moon's orbit runs 55-64 Earth radii out", r_lo > 55.0 and r_hi < 64.5 and r_hi - r_lo > 2.0,
		"%.1f..%.1f" % [r_lo, r_hi])
	var py := AnalemmaPaths.planet_year("mars", so_jd, 10)
	_check("paths: a planet's year is unit equatorial vectors with today in the middle",
		(py.points as PackedVector3Array).size() == 21 and absf(((py.points as PackedVector3Array)[10]).length() - 1.0) < 1e-4
		and ((py.points as PackedVector3Array)[10]).distance_to(py.now) < 1e-6 and str(py.title) == "Mars")
	_check("paths: day of year", AnalemmaPaths.doy_of(GlobeMath.jd_from_unix(1704067200.0)) == 0
		and AnalemmaPaths.doy_of(GlobeMath.jd_from_unix(1735603200.0)) == 365)
	_check("paths: month ticks", AnalemmaPaths.month_fractions(2024).size() == 12
		and absf(AnalemmaPaths.month_fractions(2024)[1] - 31.0 / 366.0) < 1e-6)
	# The Moon.
	var eqm := LunarPosition.equatorial(so_jd)
	var sub_m := MoonGlobe.sublunar_point(so_jd)
	_check("moon: sublunar latitude is the declination", absf(float(sub_m[0]) - float(eqm.dec)) < 1e-4)
	var face: Vector3 = MoonGlobe.basis(so_jd) * Vector3(0, 0, 1)
	_check("moon: the prime meridian points at the Earth", face.dot(-MoonGlobe.direction(so_jd)) > 0.999)
	var sun_b := MoonGlobe.sun_body(so_jd)
	_check("moon: irradiance at the subsolar point is the solar constant",
		absf(MoonGlobe.irradiance(sun_b, sun_b) - SolarIrradiance.SOLAR_CONSTANT) < 1e-3)
	_check("moon: the anti-solar point is dark", MoonGlobe.irradiance(-sun_b, sun_b) == 0.0)
	var later := MoonGlobe.sun_body(so_jd + 0.5)
	_check("moon: twelve hours does not spin the lunar day around",
		sun_b.normalized().dot(later.normalized()) > 0.85, "%.3f" % sun_b.dot(later))
	# True distance: 356 400 - 406 700 km, the position along the sublunar direction.
	var dk := MoonGlobe.distance_km(so_jd)
	_check("moon: the distance is the real one", dk > 356000.0 and dk < 407000.0, "%.0f km" % dk)
	var mp := MoonGlobe.position(so_jd)
	_check("moon: it stands 56-64 Earth radii out, under the sublunar point",
		mp.length() > 55.9 and mp.length() < 63.9 and mp.normalized().distance_to(MoonGlobe.direction(so_jd)) < 1e-6,
		"%.2f radii" % mp.length())
	_check("moon: the Earth from the Moon is ~220 Moon radii", absf(MoonGlobe.earth_distance_moon_radii(so_jd) - dk / MoonGlobe.RADIUS_KM) < 1e-6)
	# Phase: full on 2024-05-23 13:53 UTC, new on 2024-05-08 03:22 UTC (USNO).
	var full := MoonGlobe.phase(GlobeMath.jd_from_unix(1716472380.0))
	var new_m := MoonGlobe.phase(GlobeMath.jd_from_unix(1715138520.0))
	_check("moon: full on 23 May 2024", float(full.lit) > 0.99 and str(full.name) == "Full Moon", "%.3f %s" % [float(full.lit), str(full.name)])
	_check("moon: new on 8 May 2024", float(new_m.lit) < 0.01 and str(new_m.name) == "New Moon", "%.3f %s" % [float(new_m.lit), str(new_m.name)])
	var fq := MoonGlobe.phase(GlobeMath.jd_from_unix(1715138520.0 + 7.38 * 86400.0))
	_check("moon: a week after new it is waxing, near first quarter", bool(fq.waxing) and absf(float(fq.lit) - 0.5) < 0.08
		and str(fq.name) == "First quarter", "%.3f %s" % [float(fq.lit), str(fq.name)])
	# City lights: a synthetic tile with two bright pixels.
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.02, 0.02, 0.03))
	img.set_pixel(2, 3, Color(0.9, 0.8, 0.6))
	img.set_pixel(6, 6, Color(0.3, 0.3, 0.3))
	var ex := GlobeCityLights.extract(img, Vector3i(2, 1, 1))
	_check("lights: the bright pixels become points", (ex.pos as PackedVector3Array).size() == 2
		and (ex.lum as PackedFloat32Array)[0] > 0.7 and (ex.lum as PackedFloat32Array)[1] < 0.35)
	var p0: Vector3 = (ex.pos as PackedVector3Array)[0]
	_check("lights: a point sits on its pixel just over the ground",
		absf(p0.length() - GlobeCityLights.HEIGHT) < 1e-5
		and p0.normalized().distance_to(GlobeMath.tile_point(2, 1, 1, 2.5 / 8.0, 3.5 / 8.0)) < TAU / 32.0 * 0.5)
	var ang := TAU / (8.0 * 4.0)
	_check("lights: the footprint is the pixel's", absf((ex.foot as PackedFloat32Array)[0] - ang * sqrt(1.0 - p0.normalized().y * p0.normalized().y)) < 1e-6)
	# The overlay fades out a few hundred km up now, not at 20 km.
	_check("overlay: the zone layer is gone by ~300 km up",
		GlobeView.OVERLAY_FADE_FAR * GlobeView.OVERLAY_FADE_RATIO * GlobeMath.EARTH_RADIUS_KM > 250.0
		and GlobeView.OVERLAY_FADE_FAR * GlobeMath.EARTH_RADIUS_KM < 2000.0)
	_check("overlay: the finer atlas fades closer", GlobeSolarAtlas.FADE_FAR < GlobeView.OVERLAY_FADE_FAR
		and GlobeSolarAtlas.FADE_NEAR * GlobeMath.EARTH_RADIUS_KM > 50.0)
	_check("moon: the legend ramp is gold at the subsolar point and dark at night",
		GlobeMode.irradiance_color(1361.0).r > 0.95 and GlobeMode.irradiance_color(0.0).get_luminance() < 0.1)
	var now_u := 1.7e9
	_check("layers: no wind before 2021", GlobeWeather.layer_gap("wind", 1.6e9, now_u).contains("2021"))
	_check("layers: no rain before 1998", GlobeWeather.layer_gap("rain", 8.0e8, now_u).contains("1998"))
	_check("layers: no satellite before 2000", GlobeWeather.layer_gap("sat", 9.0e8, now_u).contains("2000"))
	_check("layers: no clouds a day from now",
		GlobeWeather.layer_gap("clouds", now_u + 86400.0, now_u).contains("last few hours"))
	_check("layers: clouds are offered within the hour",
		GlobeWeather.layer_gap("clouds", now_u + 1800.0, now_u).is_empty())
	# Compact Energy Zone helpers + coordinate parser (Launch Hub UX parity).
	_check("zone bar: every zone 1..6 has a difficulty and concise hint",
		not GlobeZoneBar.difficulty_of(1).is_empty() and not GlobeZoneBar.difficulty_of(6).is_empty()
		and not GlobeZoneBar.short_hint_of(1).is_empty() and not GlobeZoneBar.short_hint_of(6).is_empty())
	_check("zone bar: out-of-range zones return empty strings",
		GlobeZoneBar.difficulty_of(0).is_empty() and GlobeZoneBar.short_hint_of(7).is_empty())
	_check("zone bar: compact population formatting",
		GlobeZoneBar.compact_pop(2_450_000_000) == "2.45B" and GlobeZoneBar.compact_pop(125_000_000) == "125M")
	var parsed_ll := GlobeMode._parse_coords("33.3560, -115.7266")
	_check("coords: comma pair parses lat/lon",
		parsed_ll.size() == 2 and absf(parsed_ll[0] - 33.3560) < 1e-6 and absf(parsed_ll[1] + 115.7266) < 1e-6)
	_check("coords: out-of-range latitude is rejected",
		GlobeMode._parse_coords("95.0, -115.0").is_empty())


func _test_launch_transition_and_fast_cache() -> void:
	var rec := {"id": "w_test", "map": {"scene_path": MapDefinition.GENERATED_SCENE,
		"lat": 48.4321, "lon": -122.1234, "half_extent_m": 5000.0}}
	# Player standing 120 m East (+X), 80 m North (-Z) facing West (yaw = +PI/2 -> heading 270°).
	var snap := {
		"player": {
			"position": {"x": 120.0, "y": 12.0, "z": -80.0},
			"rotation": {"x": 0.0, "y": PI * 0.5, "z": 0.0},
		},
		"main": {
			"latitude": 48.4321, "longitude": -122.1234,
			"year": 2026, "month": 6, "day": 21, "day_time": 14.5,
			"auto_dst": true, "manual_dst": false,
		},
	}
	var tgt := WorldPrewarmer.launch_camera_target(rec, snap)
	var mpd := GeoMath.meters_per_deg(48.4321)
	var dx_m := (float(tgt.lon) - (-122.1234)) * float(mpd.x)
	var dz_m := (48.4321 - float(tgt.lat)) * float(mpd.y)
	_check("launch target: saved player XZ maps to exact target lat/lon",
		absf(dx_m - 120.0) < 1e-3 and absf(dz_m + 80.0) < 1e-3, "%.4f, %.4f" % [dx_m, dz_m])
	_check("launch target: saved player yaw +PI/2 (West) maps to 270 deg globe heading",
		bool(tgt.has_heading) and absf(float(tgt.heading_deg) - 270.0) < 1e-3, str(tgt.heading_deg))
	var clk := CelestialClock.new()
	clk.latitude = 48.4321
	clk.longitude = -122.1234
	clk.auto_dst = true
	clk.year = 2026
	clk.month = 6
	clk.day = 21
	clk.day_time = 14.5
	_check("launch target: saved clock JD matches CelestialClock.get_julian_day_utc()",
		bool(tgt.has_jd) and absf(float(tgt.jd_utc) - clk.get_julian_day_utc()) < 1e-7)

	# Local tangent pose isomorphism: heading 270° (West = -X) at tilt 60° puts
	# the camera East (+X) of the look target, looking West (-X) and down (-Y).
	var pose := WorldPrewarmer.local_pose_for_globe_camera(
		float(tgt.lat), float(tgt.lon), 0.0002, 270.0, 60.0, 48.4321, -122.1234, 15.0)
	var xf: Transform3D = pose.transform
	var fwd := -xf.basis.z.normalized()
	var horiz_fwd := Vector3(fwd.x, 0.0, fwd.z).normalized()
	_check("arrival pose: horizontal forward matches West (-X) for heading 270",
		horiz_fwd.distance_to(Vector3(-1.0, 0.0, 0.0)) < 1e-4, str(horiz_fwd))
	_check("arrival pose: pitch below horizon is 90 - tilt (30 deg)",
		absf(rad_to_deg(asin(clampf(-fwd.y, -1.0, 1.0))) - 30.0) < 0.05)
	_check("arrival pose: distance to ground target == cam_range * Earth radius",
		absf((pose.pos as Vector3).distance_to(pose.look as Vector3) - 0.0002 * WorldPrewarmer.EARTH_RADIUS_M) < 0.1)

	# TerrainFastCache round-trip & automatic invalidation when JSON changes.
	var tmp_dir := "user://__fastcache_selftest"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(tmp_dir))
	var jp := "%s/dem_v4_detail_x_48.4321_-122.1234_1500_4.json" % tmp_dir
	var grid := PackedFloat32Array([10.5, 11.25, 12.0, 13.75, 14.0, 15.5, 16.0, 17.25,
		18.0, 19.5, 20.0, 21.25, 22.0, 23.5, 24.0, 25.75])
	var jf := FileAccess.open(jp, FileAccess.WRITE)
	jf.store_string('{"cols":4,"rows":4}')
	jf.close()
	TerrainFastCache.write_dem(jp, 4, 4, grid)
	var rd := TerrainFastCache.read_dem(jp)
	_check("fast cache: DEM float32 round-trip is bit-exact",
		int(rd.get("cols", 0)) == 4 and (rd.get("grid", PackedFloat32Array()) as PackedFloat32Array) == grid)
	var jf2 := FileAccess.open(jp, FileAccess.WRITE)
	jf2.store_string('{"cols":4,"rows":4,"edited":true}')
	jf2.close()
	_check("fast cache: modified JSON invalidates binary DEM sidecar",
		TerrainFastCache.read_dem(jp).is_empty())
	var osm_p := "%s/osm_v6_48.4321_-122.1234_1500.json" % tmp_dir
	var of := FileAccess.open(osm_p, FileAccess.WRITE)
	of.store_string('{"v":6}')
	of.close()
	var sample_payload := {"buildings": [{"idx": 0, "points": PackedVector2Array([Vector2(1.5, -2.5), Vector2(4.0, 8.0)])}]}
	TerrainFastCache.write_payload(osm_p, sample_payload)
	var ro := TerrainFastCache.read_payload(osm_p)
	var bpts: PackedVector2Array = ((ro.get("buildings", [{}]) as Array)[0] as Dictionary).get("points", PackedVector2Array())
	_check("fast cache: OSM PackedVector2Array payload round-trips",
		bpts.size() == 2 and bpts[0].distance_to(Vector2(1.5, -2.5)) < 1e-5)
	TerrainFastCache.invalidate_token("48.4321_-122.1234")
	_check("fast cache: invalidate_token removes site binaries",
		TerrainFastCache.read_payload(osm_p).is_empty())
	DirAccess.remove_absolute(ProjectSettings.globalize_path(jp))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(osm_p))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_dir))


## A point at magnetic latitude `ml` on the magnetic midnight meridian.
func _point_at_mag_lat(ml: float, sun: Vector3) -> Vector3:
	var pole := AuroraModel.pole_dir()
	var away := -(sun - pole * sun.dot(pole)).normalized()
	var a := deg_to_rad(ml)
	return (pole * sin(a) + away * cos(a)).normalized()
