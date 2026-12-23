extends SceneTree

## Offline deterministic selftest for the snowline (F-051 Phase 2): the pure rules in SnowBands (the water
## year, one band by hand, the steady year, the table, the anchor), SnowForcing against a made-up weather
## service that records every call, the weather cell's height, and the files that must agree, parsed as
## text because nothing headless compiles a shader.
##
## Run: Godot.exe.exe --headless --path . --script core/snow/snow_bands_selftest.gd
## (after --import once, so the class_names register).
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test function while the
## suite still prints PASS.

const EXPECTED_CHECKS := 136

const WS := preload("res://core/weather_service.gd")
const P_BAND := "res://core/snow/snow_band.gdshaderinc"
const P_MAP := "res://core/snow/snow_map.gdshaderinc"
const P_LOOK := "res://core/weather/winter_look.gdshaderinc"
const PIN_A := "float wxl_sa = wxl_snow_amount(snow_amount);"
const PIN_D := "float wxl_sd = wxl_snow_depth(snow_depth_m);"
## Every shader that covers something in the world with snow, and what it hands snm_local.
const READERS := {
	"res://core/terrain/terrain_detail_body.gdshaderinc": "snm_local(v_world_pos, v_world_normal, wxl_sa, wxl_sd);",
	"res://core/terrain/building_roof.gdshader": "snm_local(v_world_pos, v_world_normal, wxl_sa, wxl_sd);",
	"res://core/terrain/building_wall.gdshader": "snm_local(v_world_pos, v_world_normal, wxl_sa, wxl_sd);",
	"res://vegetation/bark.gdshader": "snm_local(v_inst_pos, vec3(0.0, 1.0, 0.0), wxl_sa, wxl_sd);",
	"res://vegetation/foliage.gdshader": "snm_local(v_inst_pos, vec3(0.0, 1.0, 0.0), wxl_sa, wxl_sd);",
	"res://vegetation/leaf_canopy.gdshader": "snm_local(v_inst_pos, vec3(0.0, 1.0, 0.0), wxl_sa, wxl_sd);",
	"res://vegetation/veg_impostor.gdshader": "snm_local(v_origin, vec3(0.0, 1.0, 0.0), wxl_sa, wxl_sd);",
	"res://vegetation/grass.gdshader": "snm_local(v_world_pos, vec3(0.0, 1.0, 0.0), wxl_sa, wxl_sd);",
	"res://vegetation/sward/sward_blade.gdshader": "snm_local(v_world_pos, vec3(0.0, 1.0, 0.0), wxl_sa, wxl_sd);",
	"res://vegetation/sward/sward_carpet.gdshader": "snm_local(v_world_pos, vec3(0.0, 1.0, 0.0), wxl_sa, wxl_sd);",
	# Listed with the user's word, 2026-12-22 (F-058 phase 3b).
	"res://core/city/street.gdshader": "snm_local(v_world_pos, v_world_normal, wxl_sa, wxl_sd);",
}
## Two that had no weather look: they hand it their own cover.
const PLAIN_READERS := {
	"res://vegetation/sward/sward_flower.gdshader": "snm_local(inst_pos, vec3(0.0, 1.0, 0.0), snow_here, deep_here);",
	"res://vegetation/ruins/ruin_tuft.gdshader": "snm_local(v_world_pos, vec3(0.0, 1.0, 0.0), snow_here, deep_here);",
}

# A made-up place (the plan's test coordinates).
const LAT := 48.4321

var _fails := 0
var _checks := 0


## A weather service that is only sums, and remembers how it was asked.
class FakeWeather extends Object:
	var calls := 0
	var no_year := 0
	var dates := {}

	func temperature_c(month: int, day: int, hour: float, year: int = 0) -> float:
		calls += 1
		if year <= 0:
			no_year += 1
		var k := "%d-%02d-%02d" % [year, month, day]
		dates[k] = int(dates.get(k, 0)) + 1
		# The year's own number is in the answer: a wrong year shows.
		return float(year - 2000) + (hour - 12.0) * 0.5

	func rain_24h_mm(_month: int, day: int, hour: float, year: int = 0) -> float:
		calls += 1
		if year <= 0 or hour != 0.0:
			no_year += 1
		return float(day)


## The same, with a wind: from the west (270) at 13 m/s at 15 h in January and February, calm otherwise.
class WindyWeather extends FakeWeather:
	func wind_speed_ms(month: int, _day: int, hour: float, year: int = 0) -> float:
		calls += 1
		if year <= 0:
			no_year += 1
		return 13.0 if month <= 2 and hour == 15.0 else 3.0

	func wind_direction_deg(_month: int, _day: int, _hour: float, year: int = 0) -> float:
		calls += 1
		if year <= 0:
			no_year += 1
		return 270.0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _near(a: float, b: float, eps: float) -> bool:
	return absf(a - b) <= eps


func _read(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text().replace("\r\n", "\n") if f != null else ""


func _bare(path: String) -> String:
	# Not the // of a res:// path: the includes are followed.
	return RegEx.create_from_string("(?<!:)//[^\n]*").sub(_read(path), "", true)


func _initialize() -> void:
	_test_water_year()
	_test_levels()
	_test_band_by_hand()
	_test_heights_and_slopes()
	_test_steady()
	_test_gaps()
	_test_anchor()
	_test_lookup()
	_test_forcing()
	_test_cell_elevation()
	_test_shader_text()
	_test_clashes()
	_test_wiring()
	_test_drift_and_wet()
	_test_wind_forcing()
	_test_look_files()
	_check("expected check count", _checks == EXPECTED_CHECKS,
		"ran %d, expected %d: a runtime error aborted a test function, or update EXPECTED_CHECKS" % [_checks, EXPECTED_CHECKS])
	print("snow bands selftest: %d checks, %d failure(s) -> %s" % [_checks, _fails, "PASS" if _fails == 0 else "FAIL"])
	quit(1 if _fails > 0 else 0)


func _flat(n: int, v: float) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(n)
	a.fill(v)
	return a


## A year of weather from 1 September: a cosine of temperature (mean, half range), rain every third day.
func _year(mean: float, amp: float, wet_mm: float, days: int = 365) -> Array:
	var t := PackedFloat32Array()
	var p := PackedFloat32Array()
	t.resize(days)
	p.resize(days)
	for i in days:
		# Coldest around 20 January (day 141).
		t[i] = mean - amp * cos(TAU * float(i - 141) / float(days)) + 2.0 * sin(float(i) * 1.7)
		p[i] = wet_mm if i % 3 == 0 else 0.0
	return [t, p]


func _test_water_year() -> void:
	_check("31 August north ends its year", SnowBands.water_year_of(2024, 8, 31, LAT) == Vector2i(2023, 365),
		str(SnowBands.water_year_of(2024, 8, 31, LAT)))
	_check("1 September north starts one", SnowBands.water_year_of(2024, 9, 1, LAT) == Vector2i(2024, 0))
	_check("the year holding 29 February has 366 days", SnowBands.water_year_days(2023) == 366 and SnowBands.water_year_days(2024) == 365)
	_check("31 August of a common year is day 364", SnowBands.water_year_of(2025, 8, 31, LAT) == Vector2i(2024, 364))
	_check("29 February south ends its year", SnowBands.water_year_of(2024, 2, 29, -LAT) == Vector2i(2023, 365))
	_check("28 February south ends a common one", SnowBands.water_year_of(2025, 2, 28, -LAT) == Vector2i(2024, 364))
	_check("1 March south starts one", SnowBands.water_year_of(2024, 3, 1, -LAT) == Vector2i(2024, 0)
		and SnowBands.water_year_of(2025, 3, 1, -LAT) == Vector2i(2025, 0))
	var a := SnowBands.water_year_of(2023, 12, 31, LAT)
	var b := SnowBands.water_year_of(2024, 1, 1, LAT)
	_check("1 January runs straight on", a.x == b.x and b.y == a.y + 1, "%s %s" % [a, b])
	var bad := 0
	for lat: float in [LAT, -LAT]:
		for wy: int in [2022, 2023, 2024, 2099]:
			for i in SnowBands.water_year_days(wy):
				var d := SnowBands.date_of(wy, i, lat)
				if SnowBands.water_year_of(d.x, d.y, d.z, lat) != Vector2i(wy, i):
					bad += 1
	_check("every day of eight years goes there and back", bad == 0, str(bad))
	var after := SnowBands.date_of(2024, SnowBands.water_year_days(2024), LAT)
	_check("the day after the last is the next year's first", after == Vector3i(2025, 9, 1), str(after))
	var agree := 0
	for y: int in [2023, 2024, 1900, 2000]:
		for m in range(1, 13):
			if SnowBands.doy0(y, m, 1) == WS.day_of_year0(m, 1, WS.is_leap_year(y)):
				agree += 1
	_check("the calendar is WeatherService's", agree == 48, str(agree))


func _test_levels() -> void:
	var lv := SnowBands.levels(100.0, 2500.0, 700.0)
	var even := true
	var step := lv[1] - lv[0]
	var hit := false
	for i in SnowBands.N:
		hit = hit or absf(lv[i] - 700.0) < 0.001
		if i > 0:
			even = even and absf(lv[i] - lv[i - 1] - step) < 0.01
	_check("16 even heights over the ground, one on the site's own", lv.size() == 16 and even and hit
		and lv[0] <= 100.0 and lv[15] >= 2500.0, str(lv))
	var low := SnowBands.levels(0.0, 90.0, 30.0)
	_check("never closer than 40 m", absf(low[1] - low[0] - 40.0) < 0.001 and low[0] <= 0.0 and low[15] >= 90.0)
	var out := SnowBands.levels(500.0, 2000.0, 100.0)
	_check("a site outside the map's heights leaves them on the ground", absf(out[0] - 500.0) < 0.01 and absf(out[15] - 2000.0) < 0.01)
	var odd := SnowBands.levels(NAN, INF, NAN)
	_check("broken heights still give 16 finite ones", odd.size() == 16 and is_finite(odd[0]) and is_finite(odd[15]))


func _test_band_by_hand() -> void:
	_check("all snow at -0.4, none at 2.4, half at 1.0", SnowBands.snow_share(-0.4) == 1.0 and SnowBands.snow_share(-9.0) == 1.0
		and SnowBands.snow_share(2.4) == 0.0 and SnowBands.snow_share(9.0) == 0.0 and _near(SnowBands.snow_share(1.0), 0.5, 1e-6))
	var r := SnowBands.run_band(_flat(30, -5.0), _flat(30, 5.0), 0.0, 1.0)
	var swe: PackedFloat32Array = r["swe"]
	_check("30 days at -5 with 5 mm a day leave 150 mm", swe.size() == 31 and swe[0] == 0.0 and _near(swe[30], 150.0, 0.001), str(swe[30]))
	var rho := (r["end"] as Vector2).y
	_check("it has settled between new and old snow", rho > 200.0 and rho < 300.0, str(rho))
	_check("its depth is water over density", _near((r["depth"] as PackedFloat32Array)[30], 150.0 / rho, 1e-4))
	var m: PackedFloat32Array = SnowBands.run_band(_flat(8, 5.0), _flat(8, 0.0), 0.0, 1.0, r["end"])["swe"]
	_check("at +5 it loses 22.5 mm a day and is gone on the seventh", _near(m[1], 127.5, 0.001) and _near(m[6], 15.0, 0.001)
		and m[7] == 0.0 and m[8] == 0.0, str(m))
	var up: PackedFloat32Array = SnowBands.run_band(_flat(4, 5.0), _flat(4, 0.0), 1000.0, 1.0, Vector2(150.0, 300.0))["swe"]
	_check("1000 m higher is 6.5 degrees colder: no melt at +5", _near(up[4], 150.0, 0.001))
	var one: PackedFloat32Array = SnowBands.run_band(_flat(1, 7.5), _flat(1, 0.0), 1000.0, 1.0, Vector2(150.0, 300.0))["swe"]
	_check("and one degree over it melts 4.5 mm", _near(one[1], 145.5, 0.001), str(one[1]))
	var sun: PackedFloat32Array = SnowBands.run_band(_flat(1, 2.0), _flat(1, 0.0), 0.0, 1.3, Vector2(150.0, 300.0))["swe"]
	_check("a sunny slope melts 1.3 times as fast", _near(sun[1], 150.0 - 11.7, 0.001))
	var fresh: PackedFloat32Array = SnowBands.run_band(_flat(1, -10.0), _flat(1, 10.0), 0.0, 1.0)["depth"]
	_check("10 mm of fresh snow is about 7 cm by the evening", fresh[1] > 0.06 and fresh[1] < 0.1, str(fresh[1]))
	var deep := SnowBands.run_band(_flat(300, -20.0), _flat(300, 20.0), 0.0, 1.0)
	_check("no pack passes the cap in water or depth", (deep["end"] as Vector2).x == SnowBands.SWE_CAP_MM
		and (deep["depth"] as PackedFloat32Array)[300] == SnowBands.DEPTH_MAX_M)


func _test_heights_and_slopes() -> void:
	var y := _year(6.0, 9.0, 12.0)
	var lv := SnowBands.levels(0.0, 3000.0, 200.0)
	var swe := []   # [row][band]
	for r in SnowBands.ROWS:
		var row := []
		for b in SnowBands.N:
			row.append(SnowBands.run_steady(y[0], y[1], lv[b] - 200.0, float(SnowBands.ASPECT[r]))["swe"])
		swe.append(row)
	var up_bad := 0
	var slope_bad := 0
	for i in 366:
		for b in SnowBands.N:
			var flat: float = swe[1][b][i]
			if b > 0 and swe[1][b - 1][i] > flat + 0.01:
				up_bad += 1
			if swe[2][b][i] > flat + 0.01 or flat > swe[0][b][i] + 0.01:
				slope_bad += 1
	_check("every day more water lies higher up", up_bad == 0, str(up_bad))
	_check("every day sunny holds least and shaded most", slope_bad == 0, str(slope_bad))
	var tab := SnowBands.build(y[0], y[1], 200.0, lv)
	_check("the table has a row before the first day and one after each", (tab["depth"] as PackedFloat32Array).size() == 366 * 48
		and (tab["ref"] as PackedFloat32Array).size() == 366 * 3)
	var top := 0.0
	var fin := true
	for v in (tab["depth"] as PackedFloat32Array):
		top = maxf(top, v)
		fin = fin and is_finite(v) and v >= 0.0
	_check("every depth is a number between nothing and the cap", fin and top <= SnowBands.DEPTH_MAX_M and top > 0.5, str(top))
	var b0 := SnowBands.sample(tab, 0.0)
	var b1 := SnowBands.sample(tab, 0.5)
	var b2 := SnowBands.sample(tab, 1.0)
	var line := true
	for i in b1.size():
		line = line and _near(b1[i], 0.5 * (b0[i] + b2[i]), 1e-5)
	_check("midday is half way between two rows", line)
	var jump := 0.0
	for b in SnowBands.N:
		jump = maxf(jump, absf(SnowBands.sample(tab, 122.0)[16 + b] - SnowBands.sample(tab, 121.999)[16 + b]))
	_check("nothing jumps at New Year", jump < 0.001, str(jump))


func _test_steady() -> void:
	# Ordinary: gone by summer. High: some left and the same every year, or the cap.
	var y := _year(6.0, 9.0, 12.0)
	var seasonal := SnowBands.run_steady(y[0], y[1], 300.0, 1.0)
	_check("a seasonal pack starts and ends bare", (seasonal["swe"] as PackedFloat32Array)[0] == 0.0
		and (seasonal["end"] as Vector2).x <= SnowBands.GONE_MM and (seasonal["depth"] as PackedFloat32Array)[150] > 0.1)
	var worst := 0.0
	var perennial := 0
	var over := false
	for dz in range(0, 5200, 100):
		var s := SnowBands.run_steady(y[0], y[1], float(dz), 1.0)
		var a: PackedFloat32Array = s["swe"]
		if a[a.size() - 1] > SnowBands.GONE_MM:
			perennial += 1
			worst = maxf(worst, absf(a[a.size() - 1] - a[0]))
		for v in a:
			over = over or v > SnowBands.SWE_CAP_MM
	_check("a pack that outlasts the summer ends the year as it began (1 mm)", worst < 1.0 and perennial > 5, "%.3f mm, %d bands" % [worst, perennial])
	_check("nothing passes the cap", not over)
	var hot := _year(25.0, 4.0, 20.0)
	var warm := SnowBands.build(hot[0], hot[1], 10.0, SnowBands.levels(0.0, 300.0, 10.0))
	var any := false
	for v in (warm["depth"] as PackedFloat32Array):
		any = any or v > 0.0
	_check("a warm place has none at any height", not any)


func _test_gaps() -> void:
	var t := _flat(10, 4.0)
	var p := _flat(10, 2.0)
	t[0] = NAN
	t[5] = NAN
	t[6] = NAN
	t[7] = 10.0
	p[3] = NAN
	var f := SnowBands.fill_gaps(t, p)
	var g: PackedFloat32Array = f["t"]
	_check("a hole takes a straight line across, the edge its neighbour", _near(g[5], 6.0, 1e-5) and _near(g[6], 8.0, 1e-5) and g[0] == 4.0)
	_check("a day with no rain reading has none", (f["p"] as PackedFloat32Array)[3] == 0.0)
	_check("six good days of ten are too few", not bool(f["ok"]))
	t = _flat(10, 4.0)
	t[2] = NAN
	_check("nine of ten will do", bool(SnowBands.fill_gaps(t, _flat(10, 0.0))["ok"]))
	var none := SnowBands.fill_gaps(_flat(10, NAN), _flat(10, NAN))
	_check("no weather at all makes no table", not bool(none["ok"]) and (none["t"] as PackedFloat32Array)[4] == 0.0)
	_check("no days makes none either", not bool(SnowBands.fill_gaps(PackedFloat32Array(), PackedFloat32Array())["ok"]))


func _test_anchor() -> void:
	var y := _year(6.0, 9.0, 12.0)
	var z := 700.0
	var lv := SnowBands.levels(100.0, 2600.0, z)
	var tab := SnowBands.build(y[0], y[1], z, lv)
	var here := -1
	for b in SnowBands.N:
		if absf(lv[b] - z) < 0.01:
			here = b
	var worst := 0.0
	var climbs := true
	var order := true
	var fin := true
	for live: float in [0.0, 0.03, 0.73, 2.5]:
		for day: float in [0.0, 60.4, 101.0, 150.7, 196.2, 260.0, 364.9]:
			var d := SnowBands.anchor(tab, day, live, z)
			worst = maxf(worst, absf(d[16 + here] - live))
			for b in SnowBands.N:
				for r in 3:
					fin = fin and is_finite(d[r * 16 + b]) and d[r * 16 + b] >= 0.0 and d[r * 16 + b] <= SnowBands.DEPTH_MAX_M
					if b > 0:
						climbs = climbs and d[r * 16 + b] >= d[r * 16 + b - 1] - 1e-6
				order = order and d[b] >= d[16 + b] and d[16 + b] >= d[32 + b]
	_check("flat ground at the site carries exactly the snow lying there", here >= 0 and worst < 1e-6, str(worst))
	_check("the snow never thins with height", climbs)
	_check("shaded over flat over sunny at every height", order)
	_check("every depth stays in range", fin)
	var bare := SnowBands.anchor(tab, 200.0, 0.0, z)
	_check("a bare site leaves the hills white and the valley bare", bare[16 + 15] > 0.3 and bare[16] == 0.0 and bare[32] == 0.0, str(bare[31]))
	_check("with bare ground at the site the snowline stands above it", SnowBands.snowline_m(bare, lv) > z)
	var deep := SnowBands.anchor(tab, 150.0, 0.5, z)
	_check("and below it with snow at the site", SnowBands.snowline_m(deep, lv) < z)
	_check("no snow, no snowline", is_nan(SnowBands.snowline_m(_flat(48, 0.0), lv)))
	# Scrubbing: the same instant gives the same numbers whichever way it is reached.
	var once := SnowBands.anchor(tab, 133.25, 0.2, z)
	for day: float in [133.0, 134.0, 20.0, 300.0]:
		SnowBands.anchor(tab, day, 0.2, z)
	_check("one instant, one picture, forward, back or by a jump", SnowBands.anchor(tab, 133.25, 0.2, z) == once)
	# A site whose weather cell stands lower than any ground on the map.
	var hi := SnowBands.levels(1500.0, 3000.0, z)
	var h := SnowBands.anchor(SnowBands.build(y[0], y[1], z, hi), 150.0, 0.0, z)
	var ok := true
	for v in h:
		ok = ok and is_finite(v)
	_check("a weather cell below the whole map still anchors", ok and h[16 + 15] >= h[16] and h[16] > 0.0)
	_check("a broken live depth counts as bare", SnowBands.anchor(tab, 200.0, NAN, z) == bare)


func _test_lookup() -> void:
	var lv := SnowBands.levels(0.0, 1500.0)
	var d := PackedFloat32Array()
	d.resize(48)
	for b in 16:
		d[b] = float(b) * 0.1 + 0.2
		d[16 + b] = float(b) * 0.1
		d[32 + b] = maxf(float(b) * 0.1 - 0.2, 0.0)
	_check("flat ground at a band is that band", _near(SnowBands.depth_at(d, lv, 300.0, 0.0, 1.0), 0.3, 1e-5))
	_check("between two bands it is between", _near(SnowBands.depth_at(d, lv, 350.0, 0.0, 1.0), 0.35, 1e-5))
	_check("a south slope in the north is the sunny row, a north one the shaded",
		_near(SnowBands.depth_at(d, lv, 800.0, 0.5, SnowBands.sun_side(48.0)), 0.6, 1e-5)
		and _near(SnowBands.depth_at(d, lv, 800.0, -0.5, SnowBands.sun_side(48.0)), 1.0, 1e-5))
	_check("the other way round in the south", _near(SnowBands.depth_at(d, lv, 800.0, 0.5, SnowBands.sun_side(-48.0)), 1.0, 1e-5))
	_check("near the equator the slope does not matter", SnowBands.sun_side(3.0) == 0.0 and SnowBands.sun_side(-3.0) == 0.0
		and _near(absf(SnowBands.sun_side(35.0)), 1.0, 1e-6))
	_check("under and over the bands takes the end ones", _near(SnowBands.depth_at(d, lv, -50.0, 0.0, 1.0), 0.0, 1e-5)
		and _near(SnowBands.depth_at(d, lv, 9000.0, 0.0, 1.0), 1.5, 1e-5))


func _test_forcing() -> void:
	for lat: float in [LAT, -LAT]:
		var ws := FakeWeather.new()
		var f := SnowForcing.new(ws)
		_check("nothing to do before it is asked", not f.active() and not f.done() and not f.tick(1.0))
		f.want(2023, lat, "a")
		var turns := 0
		while not f.tick(0.02) and turns < 5000:
			turns += 1
		_check("it reads the year in slices", f.done() and turns > 3, str(turns))
		_check("every call carried a year", ws.no_year == 0 and ws.calls == 366 * 5, "%d of %d" % [ws.no_year, ws.calls])
		var first := SnowBands.date_of(2023, 0, lat)
		var last := SnowBands.date_of(2023, 365, lat)
		_check("each day of the water year four times, 29 February among them", ws.dates.size() == 366
			and int(ws.dates.get("2024-02-29", 0)) == 4 and ws.dates.has("%d-%02d-%02d" % [first.x, first.y, first.z])
			and ws.dates.has("%d-%02d-%02d" % [last.x, last.y, last.z]))
		_check("the day's own year answered", _near(f.t[0], 23.0, 1e-5) and _near(f.t[365], 24.0, 1e-5), "%s %s" % [f.t[0], f.t[365]])
		# Day 0 is a 1st: its rain is the 24 hours up to the 2nd.
		_check("a day's rain is asked at the start of the next", _near(f.p[0], 2.0, 1e-6) and _near(f.p[365], 1.0, 1e-6))
		var calls := ws.calls
		f.want(2023, lat, "a")
		f.tick(1.0)
		_check("the same question is not asked twice", ws.calls == calls and f.done())
		f.want(2024, lat, "b")
		_check("another year starts afresh", f.active() and not f.done() and f.t.size() == 365 and f.finish() and _near(f.t[0], 24.0, 1e-5))
		ws.free()
	var gone := SnowForcing.new(null)
	gone.want(2024, LAT, "x")
	_check("with no weather service it just waits", not gone.tick(1.0) and gone.active())


func _test_cell_elevation() -> void:
	var head := "{\"latitude\":48.4,\"longitude\":-122.1,\"utc_offset_seconds\":-28800,\"elevation\":%s,\"hourly_units\":{\"time\":\"iso8601\"},\"hourly\":{\"time\":[]}}"
	_check("the cell's height is read from the first lines", _near(WS.elevation_m_of(head % "312.0"), 312.0, 1e-6)
		and _near(WS.elevation_m_of(head % "-72.5"), -72.5, 1e-6))
	_check("no height is NAN, not zero", is_nan(WS.elevation_m_of("{\"latitude\":48.4}")) and is_nan(WS.elevation_m_of("")))
	var src := _read("res://core/weather_service.gd")
	_check("it goes and comes with its year and is dropped with the place", src.contains("\"off\": _data_utc_off_h, \"elev\": _data_elev_m")
		and src.contains("_data_elev_m = float(k.get(\"elev\", NAN))") and src.contains("\t\t_data_elev_m = NAN\n")
		and src.contains("\t_data_elev_m = elevation_m_of(text)\n") and src.contains("func cell_elevation_m() -> float:\n\treturn _data_elev_m"))


# --- the files ------------------------------------------------------------------------------------------

func _shader_float(src: String, name: String) -> float:
	var m := RegEx.create_from_string("const float " + name + "\\s*=\\s*([-0-9.]+);").search(src)
	return m.get_string(1).to_float() if m != null else NAN


func _test_shader_text() -> void:
	var inc := _read(P_BAND)
	_check("the shader reads as many bands as there are", _near(_shader_float(inc, "SNM_BANDS"), float(SnowBands.N), 0.0)
		and inc.contains("0.5 + snm_f / 3.0") and SnowBands.ROWS == 3)
	_check("a covered depth is SeasonModel's", _near(_shader_float(inc, "SNM_COVER_DEPTH_M"), SeasonModel.COVER_DEPTH_M, 1e-6)
		and SnowBands.DEPTH_MAX_M == SeasonModel.SNOW_DEPTH_MAX_M)
	_check("the slope rule is the pure one's", _near(_shader_float(inc, "SNM_FACING_FULL"), 0.35, 1e-6)
		and _read("res://core/snow/snow_bands.gd").contains("normal_z * side / 0.35"))
	_check("off is out before anything is read", inc.contains("if (snow_band_params.w * snow_map_receive <= 0.0) {\n\t\treturn;")
		and inc.find("\t\treturn;") < inc.find("textureLod("))
	_check("a previewed blizzard still counts", inc.contains("snm_sd = wxl_snow_depth(snm_d);")
		and inc.contains("snm_sa = wxl_snow_amount(clamp(snm_d / SNM_COVER_DEPTH_M, 0.0, 1.0));"))
	var code := _bare(P_BAND)
	_check("no derivative, clock or instance uniform", not code.contains("dFdx") and not code.contains("fwidth")
		and not code.contains("TIME") and not code.contains("instance uniform") and not code.contains("texture("))
	_check("the switch for private worlds stands here and nowhere else", code.contains("uniform float snow_map_receive = 1.0;")
		and not _read(P_MAP).contains("uniform float snow_map_receive"))
	var proj := _read("res://project.godot")
	_check("both globals are declared, off", proj.contains("snow_band_tex={\n\"type\": \"sampler2D\",\n\"value\": \"\"\n}")
		and proj.contains("snow_band_params={\n\"type\": \"vec4\",\n\"value\": Vector4(0, 0, 1, 0)\n}"))
	var body := _read("res://core/terrain/terrain_detail_body.gdshaderinc")
	_check("the terrain takes the bands before the hold map", body.find(P_BAND) > body.find(P_LOOK) and body.find(P_BAND) < body.find(P_MAP))
	var bad: Array = []
	for path: String in READERS.keys():
		var src := _read(path)
		var a := src.find(PIN_A)
		var d := src.find(PIN_D)
		var l := src.find(str(READERS[path]))
		var use := src.find("if (wxl_sa > 0.001")
		if not (a > 0 and d > a and l > d and use > l):
			bad.append(path.get_file())
		if src.find(P_LOOK) < 0 or src.find(P_BAND) < src.find(P_LOOK):
			bad.append(path.get_file() + ": include")
	_check("eleven surfaces raise their snow, take this height's, then use it", bad.is_empty() and READERS.size() == 11, str(bad))
	bad.clear()
	for path: String in PLAIN_READERS.keys():
		var src := _read(path)
		if src.find(P_LOOK) < 0 or src.find(P_BAND) < src.find(P_LOOK) or not src.contains(str(PLAIN_READERS[path])) \
				or not src.contains("float snow_here = snow_amount;"):
			bad.append(path.get_file())
	_check("the flowers and the ruin grass start from the site's own cover", bad.is_empty(), str(bad))
	var carpet := _read("res://vegetation/sward/sward_carpet.gdshader")
	_check("tall grass is pressed down by this height's snow", carpet.contains("snm_local(world, vec3(0.0, 1.0, 0.0), snow_c, snow_d);")
		and carpet.find("snow_c, snow_d)") < carpet.find("lift = max(lift * (1.0 - clamp(snow_d"))
	# Whoever covers the world with snow must know heights: a new reader shows up here.
	var loose: Array = []
	_scan_shaders("res://", loose)
	_check("no other shader covers anything with the site's snow", loose.is_empty(), str(loose))


func _scan_shaders(dir_path: String, out: Array) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	for sub in d.get_directories():
		if not sub.begins_with(".") and not (sub in ["addons", "plans", "release", "docs", "screenshots", "build"]):
			_scan_shaders(dir_path.path_join(sub), out)
	for f in d.get_files():
		if not (f.ends_with(".gdshader") or f.ends_with(".gdshaderinc")):
			continue
		var p := dir_path.path_join(f)
		# The snow skin (slice 3) and the caps on roofs and props (4b) ARE the snow: they draw with the same functions, look only.
		if p == P_BAND or p == "res://core/snow/snow_skin_body.gdshaderinc" or p == "res://core/snow/snow_cap.gdshader" or READERS.has(p) or PLAIN_READERS.has(p):
			continue
		var src := _bare(p)
		if src.contains("snow_amount") and p != P_LOOK:
			out.append(p)
		if src.contains("snm_local"):
			out.append(p + ": calls it unlisted")


## Everything a shader declares at its top level, its includes' declarations with it.
func _declared(path: String, seen: Dictionary) -> Dictionary:
	var out := {}
	if seen.has(path):
		return out
	seen[path] = true
	var src := _bare(path)
	for m in RegEx.create_from_string("(?m)^\\s*#include\\s+\"([^\"]+)\"").search_all(src):
		var inc := m.get_string(1)
		if inc != P_BAND and inc != P_LOOK:
			out.merge(_declared(inc, seen))
	for m in RegEx.create_from_string("(?m)^(?:global\\s+|instance\\s+)?(?:uniform|varying|const)\\s+(?:flat\\s+)?\\w+\\s+(\\w+)").search_all(src):
		out[m.get_string(1)] = path.get_file()
	for m in RegEx.create_from_string("(?m)^(?:float|int|bool|vec2|vec3|vec4|mat3|mat4|void)\\s+(\\w+)\\s*\\(").search_all(src):
		out[m.get_string(1)] = path.get_file()
	for m in RegEx.create_from_string("(?m)^#define\\s+(\\w+)").search_all(src):
		out[m.get_string(1)] = path.get_file()
	return out


## Nothing headless compiles a shader: a name of the band include that an including shader also declares
## (itself or through another include) would be "Redefinition" on the GPU.
func _test_clashes() -> void:
	var re_v := RegEx.create_from_string("\\b(?:float|int|bool|vec2|vec3|vec4|mat3|mat4|void|sampler2D)\\s+(\\w+)")
	var mine := {}
	var unprefixed: Array = []
	for m in re_v.search_all(_bare(P_BAND)):
		var nm := m.get_string(1)
		mine[nm] = true
		if not (nm.begins_with("snm_") or nm.begins_with("SNM_") or nm in ["snow_band_tex", "snow_band_params", "snow_map_receive"]):
			unprefixed.append(nm)
	_check("every name of the include is its own", unprefixed.is_empty() and mine.size() >= 12, "%s of %d" % [unprefixed, mine.size()])
	var look := {}
	for m in re_v.search_all(_bare(P_LOOK)):
		look[m.get_string(1)] = true
	var clash: Array = []
	var all: Array = READERS.keys() + PLAIN_READERS.keys()
	for path: String in all:
		var names := _declared(path, {})
		for nm: String in mine.keys():
			if names.has(nm) or look.has(nm):
				clash.append("%s:%s" % [path.get_file(), nm])
		# The two that did not have the weather look before now take all its names in as well.
		if PLAIN_READERS.has(path):
			for nm: String in look.keys():
				if names.has(nm):
					clash.append("%s:%s" % [path.get_file(), nm])
		if names.size() < 10:
			clash.append(path.get_file() + ": nothing parsed")
	_check("no including shader declares one of them", clash.is_empty(), str(clash))
	# A local of a shader that carries one of these names would hide it.
	var hid: Array = []
	var locals := RegEx.create_from_string("\\b(?:float|int|bool|vec2|vec3|vec4)\\s+(snm_local|wxl_snow_depth|wxl_snow_amount|snow_band_params|snow_band_tex|snow_map_receive)\\b")
	var twice: Array = []
	for path: String in all:
		var src := _bare(path)
		if locals.search(src) != null:
			hid.append(path.get_file())
		for nm: String in ["snow_here", "deep_here", "snow_c"]:
			if src.count("float %s " % nm) > 1:
				hid.append(path.get_file() + ":" + nm)
		if src.count("#include \"%s\"" % P_BAND) != 1 or src.count("#include \"%s\"" % P_LOOK) != 1:
			twice.append(path.get_file())
	_check("nor hides one", hid.is_empty(), str(hid))
	_check("each includes both once", twice.is_empty(), str(twice))


func _test_wiring() -> void:
	var sm := _read("res://core/season_model.gd")
	_check("the site's own snow is worked out as before", sm.contains("static func estimate_snow_depth_m(ws: Object, month: int, day: int, hour: float, latitude: float) -> float:\n\tif ws != null and ws.has_method(\"has_snow_data\") and bool(ws.call(\"has_snow_data\", month, day, hour)):")
		and sm.contains("return clampf(maxf(depth, 0.0), 0.0, SNOW_DEPTH_MAX_M)") and not sm.contains("SnowBand"))
	var main := _read("res://scenes/maps/main.gd")
	_check("Main hands it out as before", main.contains("func get_snow_amount() -> float :\n\treturn _snow_amount")
		and main.contains("func get_snow_depth_m() -> float :\n\treturn _snow_depth_m") and not main.contains("SnowBand"))
	_check("the bake, the studio and a building preview take no map snow",
		_read("res://vegetation/veg_impostor_baker.gd").contains("[\"snow_map_receive\", 0.0]")
		and _read("res://scenes/ui/vegetation_preview_editor.gd").contains("mat.set_shader_parameter(\"snow_map_receive\", 0.0)")
		and _read("res://core/terrain/building_builder.gd").count("mat.set_shader_parameter(\"snow_map_receive\", 0.0)") == 2)
	_check("the world's buildings do", _read("res://core/terrain/terrain_loader.gd").contains("sm.set_shader_parameter(\"snow_map_receive\", 1.0)"))
	var rt := _read("res://core/snow/snow_band_runtime.gd")
	_check("the runtime reads the site's snow and writes nothing back", rt.contains("_main.call(\"get_snow_depth_m\")")
		and not rt.contains("_main.set(") and not rt.contains("_weather.set("))
	_check("the worker is always waited for", rt.contains("func _exit_tree() -> void:\n\t_join()\n\t_push_params(OFF)")
		and rt.contains("WorkerThreadPool.wait_for_task_completion(_task)"))
	_check("the weather is read on the main thread, behind the pacer", rt.contains("FramePacer.claim(\"snow_forcing\", _waited)")
		and not rt.substr(rt.find("static func _work("), 700).contains("_weather"))
	var sr := _read("res://core/snow/snow_runtime.gd")
	_check("the snow runtime owns it and a video frame waits for it", sr.contains("bands = SnowBandRuntime.new()") and sr.contains("bands.ensure_now()")
		and _read("res://core/climelapse/climelapse_sky_director.gd").contains("(loader.call(\"snow\") as Node).call(\"ensure_now\")"))
	# Look only: nothing else in the project may ask the bands anything.
	var off: Array = []
	_scan_users("res://", off)
	_check("only the snow files name the bands", off.is_empty(), str(off))


func _scan_users(dir_path: String, out: Array) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	for sub in d.get_directories():
		if not sub.begins_with(".") and not (sub in ["addons", "plans", "release", "docs", "screenshots", "build", "tools"]):
			_scan_users(dir_path.path_join(sub), out)
	for f in d.get_files():
		var p := dir_path.path_join(f)
		if f.ends_with(".gd") and not p.begins_with("res://core/snow/"):
			var src := _read(p)
			if src.contains("SnowBand") or src.contains("SnowForcing") or src.contains("snow_band_"):
				out.append(p)


# --- Phase 5: drifts and wet snow ------------------------------------------------------------------------

func _drift_of(tab: Dictionary, day_f: float, band: int) -> Vector2:
	var d: PackedFloat32Array = SnowBands.look(tab, day_f)["drift"]
	return Vector2(d[band * 2], d[band * 2 + 1])


func _test_drift_and_wet() -> void:
	_check("wind at or under 7 m/s carries nothing, nor one with no reading", SnowBands.transport(6.9, 270.0) == Vector2.ZERO
		and SnowBands.transport(7.0, 270.0) == Vector2.ZERO and SnowBands.transport(NAN, 270.0) == Vector2.ZERO
		and SnowBands.transport(12.0, NAN) == Vector2.ZERO and SnowBands.DRIFT_WIND_MS == 7.0)
	var west := SnowBands.transport(10.0, 270.0)
	_check("a west wind of 10 m/s carries 3 toward the east", _near(west.x, 3.0, 1e-5) and _near(west.y, 0.0, 1e-5), str(west))
	var north := SnowBands.transport(9.0, 0.0)
	_check("a north wind carries toward the south (+z)", _near(north.x, 0.0, 1e-5) and _near(north.y, 2.0, 1e-5), str(north))

	var n := 60
	var lv := SnowBands.levels(0.0, 1500.0, 0.0)
	var cold := _flat(n, -5.0)
	var snowy := _flat(n, 4.0)
	var calm := SnowBands.build(cold, snowy, 0.0, lv)
	var any := false
	for v in (calm["drift"] as PackedFloat32Array):
		any = any or v != 0.0
	_check("no wind: no drift", not any and (calm["drift"] as PackedFloat32Array).size() == (n + 1) * 16 * 2)
	var still := SnowBands.build(cold, snowy, 0.0, lv, _flat(n, 0.0), _flat(n, 0.0))
	any = false
	for v in (still["drift"] as PackedFloat32Array):
		any = any or v != 0.0
	_check("a year of calm days: none either", not any)

	# One windy day (day 30): 6 m/s over the threshold all day, from the west.
	var wx := _flat(n, 0.0)
	var wz := _flat(n, 0.0)
	wx[30] = 6.0
	var tab := SnowBands.build(cold, snowy, 0.0, lv, wx, wz)
	var d31 := _drift_of(tab, 31.0, 0)
	_check("a west wind puts the drift on the east side", d31.x > 0.0 and d31.y == 0.0 and _near(d31.x, 6.0 / SnowBands.DRIFT_FULL, 1e-5), str(d31))
	_check("the day before the wind there is none", _drift_of(tab, 30.0, 0) == Vector2.ZERO)
	_check("between the two it grows", _drift_of(tab, 30.5, 0).x > 0.0 and _drift_of(tab, 30.5, 0).x < d31.x)
	var d35 := _drift_of(tab, 35.0, 0)
	_check("it fades with age and is gone after ten days", d35.x > 0.0 and d35.x < d31.x and _near(d35.x, d31.x * 0.6, 1e-5)
		and _drift_of(tab, 41.0, 0) == Vector2.ZERO and _drift_of(tab, 40.0, 0).x > 0.0, "%s %s" % [d35, _drift_of(tab, 40.0, 0)])
	# The same wind on a day over 0 C drifts nothing low down, but still does higher up where it freezes.
	var mild := _flat(n, -5.0)
	mild[30] = 3.0
	var tm := SnowBands.build(mild, snowy, 0.0, lv, wx, wz)
	_check("over 0 C the wind drifts nothing; a band that still froze has its drift", _drift_of(tm, 31.0, 0) == Vector2.ZERO
		and lv[15] > 1000.0 and _drift_of(tm, 31.0, 15).x > 0.0)
	# A gale for days: never longer than 1.
	var gale := SnowBands.build(cold, snowy, 0.0, lv, _flat(n, 9.0), _flat(n, 9.0))
	var g := _drift_of(gale, 40.0, 3)
	_check("the strongest drift is 1 long", _near(g.length(), 1.0, 1e-5) and g.x > 0.0 and g.y > 0.0, str(g))

	# Wetness.
	var wet_cold: PackedFloat32Array = SnowBands.look(tab, 20.0)["wet"]
	any = false
	for v in wet_cold:
		any = any or v != 0.0
	_check("wetness is 0 below 0 C", not any and wet_cold.size() == 48 and SnowBands.wet_of(-0.1, 1.3) == 0.0 and SnowBands.wet_of(0.0, 1.0) == 0.0)
	var thaw := SnowBands.build(_flat(n, 2.0), snowy, 0.0, lv)
	var w: PackedFloat32Array = SnowBands.look(thaw, 10.0)["wet"]
	_check("at +2 C a flat band melts 9 mm a day: 0.6 wet; less in the shade, more in the sun",
		_near(w[SnowBands.ROW_FLAT * 16], 0.6, 1e-5) and _near(w[SnowBands.ROW_SHADED * 16], 0.45, 1e-5)
		and _near(w[SnowBands.ROW_SUNNY * 16], 0.78, 1e-5), "%s %s %s" % [w[16], w[0], w[32]])
	_check("a band high enough to freeze is dry", w[SnowBands.ROW_FLAT * 16 + 15] == 0.0 and w[SnowBands.ROW_SUNNY * 16 + 15] == 0.0)
	_check("15 mm of melt in a day or more is fully wet", SnowBands.wet_of(10.0, 1.0) == 1.0 and _near(SnowBands.wet_of(15.0 / 4.5, 1.0), 1.0, 1e-5))
	var turn := _flat(n, -5.0)
	turn[20] = 2.0
	var tt := SnowBands.build(turn, snowy, 0.0, lv)
	_check("the wetness is the last day's melt: there the day after, gone the next",
		_near((SnowBands.look(tt, 21.0)["wet"] as PackedFloat32Array)[16], 0.6, 1e-5)
		and (SnowBands.look(tt, 20.0)["wet"] as PackedFloat32Array)[16] == 0.0
		and (SnowBands.look(tt, 22.0)["wet"] as PackedFloat32Array)[16] == 0.0)

	# The clock may go either way.
	var a := SnowBands.look(tab, 33.3)
	SnowBands.look(tab, 50.0)
	SnowBands.look(tab, 2.0)
	var b := SnowBands.look(tab, 33.3)
	var again := SnowBands.build(cold, snowy, 0.0, lv, wx, wz)
	_check("the same answer forward and backward", (a["drift"] as PackedFloat32Array) == (b["drift"] as PackedFloat32Array)
		and (a["wet"] as PackedFloat32Array) == (b["wet"] as PackedFloat32Array)
		and (again["drift"] as PackedFloat32Array) == (tab["drift"] as PackedFloat32Array) and (again["wet"] as PackedFloat32Array) == (tab["wet"] as PackedFloat32Array))
	_check("the depths are as without the wind", (tab["depth"] as PackedFloat32Array) == (calm["depth"] as PackedFloat32Array)
		and (tab["ref"] as PackedFloat32Array) == (calm["ref"] as PackedFloat32Array))
	var old := {"days": n, "levels": lv, "z_ref": 0.0, "depth": tab["depth"], "ref": tab["ref"]}
	var lo := SnowBands.look(old, 31.0)
	any = false
	for v in (lo["drift"] as PackedFloat32Array):
		any = any or v != 0.0
	for v in (lo["wet"] as PackedFloat32Array):
		any = any or v != 0.0
	_check("a table made before this gives no drift and no wetness", not any and (lo["wet"] as PackedFloat32Array).size() == 48
		and (lo["drift"] as PackedFloat32Array).size() == 32)

	# The far map's scour leans to the windward side.
	_check("with no drift the scour is as it was", SnowBands.scour_lean(0.5, -0.3, Vector2.ZERO) == 1.0)
	var blow := Vector2(1.0, 0.0)
	_check("a slope facing the wind is scoured more, its lee less", _near(SnowBands.scour_lean(-0.5, 0.0, blow), 1.3, 1e-6)
		and _near(SnowBands.scour_lean(0.5, 0.0, blow), 0.7, 1e-6) and SnowBands.scour_lean(0.0, 0.7, blow) == 1.0)


func _test_wind_forcing() -> void:
	var ws := WindyWeather.new()
	var f := SnowForcing.new(ws)
	f.want(2023, LAT, "w")
	_check("the wind is read with the year too", f.finish() and ws.no_year == 0 and ws.calls == 366 * 13, "%d of %d" % [ws.no_year, ws.calls])
	# 1 September 2023 is day 0; 15 January 2024 is day 136. One hour of four at 13 m/s: (13 - 7) / 4.
	_check("a day's wind is what its hours carried, toward the east for a west wind", f.wx.size() == 366 and _near(f.wx[136], 1.5, 1e-5)
		and _near(f.wz[136], 0.0, 1e-5) and f.wx[10] == 0.0, "%s %s" % [f.wx[136], f.wx[10]])
	ws.free()
	var plain := FakeWeather.new()
	var g := SnowForcing.new(plain)
	g.want(2023, LAT, "p")
	g.finish()
	var any := false
	for v in g.wx:
		any = any or v != 0.0
	_check("a weather object with no wind gives none", not any and g.wx.size() == 366 and plain.calls == 366 * 5)
	plain.free()


func _test_look_files() -> void:
	var inc := _read(P_BAND)
	var code := _bare(P_BAND)
	_check("the shader's lean is the pure one's", _near(_shader_float(inc, "SNM_SCOUR_LEAN"), SnowBands.SCOUR_LEAN, 1e-6)
		and code.contains("clamp(1.0 - SNM_SCOUR_LEAN * dot(snm_lean_n.xz, snm_lean_d), 0.0, 2.0)"))
	var wd := code.substr(code.find("vec3 snm_wet_drift(vec3 snm_pos, vec3 snm_n)"), 600)
	_check("wetness and drift come from the same table, and off is out before it is read",
		wd.contains("if (snow_band_params.w * snow_map_receive <= 0.0) {\n\t\treturn vec3(0.0);") and wd.contains(".gba;")
		and wd.find("return vec3(0.0);") < wd.find("textureLod(") and code.count("textureLod(") == 2)
	_check("the wet look gives its input back with no wetness", code.contains("mix(snm_wc, snm_wc * SNM_WET_TINT, clamp(snm_ww, 0.0, 1.0))")
		and code.contains("snm_wr * (1.0 - SNM_WET_SMOOTH * clamp(snm_ww, 0.0, 1.0))")
		and code.contains("snm_wn * (1.0 - SNM_WET_PATCH * clamp(snm_ww, 0.0, 1.0) * (1.0 - snm_wn))"))
	var body := _read("res://core/terrain/terrain_detail_body.gdshaderinc")
	var at := body.find("if (wxl_sa > 0.001 || wxl_sd > 0.001) {")
	_check("the ground reads them once, only where snow lies", body.count("snm_wet_drift(") == 1 and at > 0
		and body.find("snm_wet_drift(v_world_pos, v_world_normal)") > at
		and body.count("snm_m.z *= snm_lean(v_world_normal, snm_wd.yz);") == 1
		and body.find("snm_m.z *= snm_lean(") < body.find("snm_k = snm_hold(slope_hold, snm_m, depth_t);"))
	_check("and wet snow is darker, smoother and patchier there", body.contains("pack_col = snm_wet_snow(pack_col, snm_wd.x);")
		and body.contains("snow_rough = snm_wet_rough(snow_rough, snm_wd.x);")
		and body.contains("snm_wet_thin(clamp(wxl_sd / SNM_OPAQUE_M, 0.0, 1.0), snm_wd.x)")
		and body.find("pack_col = snm_wet_snow(") < body.find("col = mix(col, pack_col, cover);"))
	var others: Array = []
	for path: String in READERS.keys() + PLAIN_READERS.keys():
		if path != "res://core/terrain/terrain_detail_body.gdshaderinc" and _bare(path).contains("snm_wet_drift"):
			others.append(path.get_file())
	_check("roofs and plants do not read the table a second time", others.is_empty(), str(others))
	var rt := _read("res://core/snow/snow_band_runtime.gd")
	_check("the runtime hands the wind to the worker and sends four numbers a band", rt.contains("job[\"lv\"], job[\"wx\"], job[\"wz\"])")
		and rt.contains("Image.FORMAT_RGBAF") and not rt.contains("FORMAT_RGF") and rt.contains("\"wx\": _forcing.wx.duplicate()"))
	_check("a forced look is for checks and is not saved or sent anywhere else", rt.contains("func set_look_override(look: Dictionary) -> void:")
		and rt.count("_look_override") >= 4 and not rt.contains("FileAccess"))
