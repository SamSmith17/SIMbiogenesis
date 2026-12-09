extends SceneTree

## Wildfires (offline, F-048 slice 8a): the rates by hand, slope, the ellipse, the arrival map on
## synthetic land (head / flank / back, circle, uphill, a river, spotting, rain, a wind shift),
## determinism, the queries, the smoke, the land rasteriser, the record and the plan.
##   Godot --headless --path . --script core/wildfire/wildfire_selftest.gd   (--import first)

const EXPECTED_CHECKS := 90
const H0 := 17758000.0

var _n := 0
var _fails := 0


func _ck(name: String, cond: bool, detail: String = "") -> void:
	_n += 1
	if not cond:
		_fails += 1
		print("FAIL: ", name, "  ", detail)


func _near(got: float, want: float, rel: float) -> bool:
	return is_finite(got) and absf(got - want) <= absf(want) * rel


func _initialize() -> void:
	UnitsPref.reset_for_test(false)
	_test_rates()
	_test_slope_shape()
	_test_flat_grass()
	_test_circle_and_slope()
	_test_barriers()
	_test_rain_and_wind_shift()
	_test_queries_and_smoke()
	_test_land()
	_test_record_and_plan()
	_test_timing()
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("WILDFIRE SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


## --- helpers ---------------------------------------------------------------------

## A record with the same weather every hour.
func _ev(wind_ms: float, from_deg: float, temp: float, rh: float, rain: float, hours: float,
		dry: float = 1.0, rows_over: Array = []) -> Dictionary:
	var rows: Array = rows_over
	if rows.is_empty():
		for i in int(ceilf(hours)) + 1:
			rows.append([wind_ms, from_deg, temp, rh, rain])
	return WildfireEvent.clean({"id": "t", "ignite_h": H0, "x": 0.0, "z": 0.0, "hours": hours,
		"dryness": dry, "seed": 7, "wx": rows})


## A land of one fuel; a height function and `blocks` (a Callable(i, j) -> bool for no fuel).
func _land(n: int, cell: float, fuel: int, cover: float, ign: Vector2, hfn: Callable = Callable(),
		blocks: Callable = Callable()) -> Dictionary:
	var half := float(n - 1) * cell * 0.5
	var fa := PackedByteArray()
	var ca := PackedFloat32Array()
	var ha := PackedFloat32Array()
	fa.resize(n * n)
	ca.resize(n * n)
	ha.resize(n * n)
	for j in n:
		for i in n:
			var idx := j * n + i
			fa[idx] = fuel
			ca[idx] = cover
			if hfn.is_valid():
				ha[idx] = float(hfn.call(-half + float(i) * cell, -half + float(j) * cell))
			if blocks.is_valid() and bool(blocks.call(i, j)):
				fa[idx] = 0
				ca[idx] = 0.0
	return {"n": n, "half": half, "cell": cell, "centre": Vector2.ZERO, "ign": ign, "fuel": fa, "cover": ca,
		"height": ha}


func _arr(map: Dictionary, x: float, z: float) -> float:
	var idx := WildfireSpread.cell_index(map, x, z)
	return float((map["arrival"] as PackedFloat32Array)[idx]) if idx >= 0 else -1.0


## --- 1 ---------------------------------------------------------------------------

func _test_rates() -> void:
	# Grass at 35 C, RH 12 %, 40 km/h (by hand, Cheney 1998).
	var m := WildfireSpread.moisture(35.0, 12.0)
	_ck("moisture by hand", _near(m, 4.0612, 0.001), str(m))
	var r := WildfireSpread.grass_rate_kmh(40.0, m)
	_ck("grass head rate 11.76 km/h", _near(r, 11.76, 0.01), str(r))
	_ck("grass slow wind uses the low branch", _near(WildfireSpread.grass_rate_kmh(2.0, 6.0),
		(0.054 + 0.269 * 2.0) * exp(-0.108 * 6.0), 0.001))
	_ck("wet fuel does not carry (M 15, 20 km/h)", WildfireSpread.grass_rate_kmh(20.0, 30.0) == 0.0)
	# Forest at the same hour, dryness 1 (D = 7).
	var d := WildfireSpread.drought_factor(1.0)
	_ck("drought factor 7 at 1, 10 at 1.2", d == 7.0 and WildfireSpread.drought_factor(1.2) == 10.0)
	var f := WildfireSpread.forest_f(d, 35.0, 12.0, 40.0)
	_ck("forest F by hand", _near(f, 2.0 * exp(-0.45 + 0.987 * log(7.0) - 0.0345 * 12.0 + 0.0338 * 35.0 + 0.0234 * 40.0), 0.0001)
		and _near(f, 47.9, 0.01), str(f))
	var tab := WildfireSpread.hour_table(_ev(40.0 / 3.6, 270.0, 35.0, 12.0, 0.0, 6.0))
	_ck("conifer rate R = 0.0012 F W", _near(float((tab["r"] as PackedFloat64Array)[4]) / 1000.0, 0.0012 * f * 18.0, 0.001))
	_ck("shrub is 0.6 of grass", _near(float((tab["r"] as PackedFloat64Array)[2]), 0.6 * float((tab["r"] as PackedFloat64Array)[1]), 0.0001))
	_ck("dryness multiplies the rates", _near(float((WildfireSpread.hour_table(_ev(10.0, 270.0, 30.0, 20.0, 0.0, 6.0, 2.0))["r"] as PackedFloat64Array)[1]),
		2.0 * float((WildfireSpread.hour_table(_ev(10.0, 270.0, 30.0, 20.0, 0.0, 6.0, 1.0))["r"] as PackedFloat64Array)[1]), 0.0001))
	var rain_tab := WildfireSpread.hour_table(_ev(10.0, 270.0, 30.0, 20.0, 2.0, 6.0))
	_ck("rain hour: no spread", float((rain_tab["r"] as PackedFloat64Array)[1]) == 0.0 and float((rain_tab["r"] as PackedFloat64Array)[4]) == 0.0)
	var wet := WildfireSpread.hour_table(_ev(10.0, 270.0, -10.0, 100.0, 0.0, 6.0))
	_ck("fuel moisture over 24 %: no spread", float((wet["r"] as PackedFloat64Array)[1]) == 0.0)


func _test_slope_shape() -> void:
	_ck("uphill 10 deg = exp(0.069 x 10)", _near(WildfireSpread.slope_factor(tan(deg_to_rad(10.0))), exp(0.69), 0.001))
	_ck("downhill 10 deg about 0.5", _near(WildfireSpread.slope_factor(-tan(deg_to_rad(10.0))), exp(-0.69), 0.001))
	_ck("steep downhill is held at 0.5", WildfireSpread.slope_factor(-2.0) == 0.5)
	_ck("uphill is capped at 30 deg", _near(WildfireSpread.slope_factor(5.0), exp(0.069 * 30.0), 0.001))
	_ck("flat is 1", WildfireSpread.slope_factor(0.0) == 1.0)
	var lb := WildfireSpread.lb_forest(30.0)
	_ck("forest LB (Alexander) by hand", _near(lb, 1.0 + 8.729 * pow(1.0 - exp(-0.9), 2.155), 0.001))
	_ck("grass LB min 1 and max 6", WildfireSpread.lb_grass(0.0) == 1.0 and WildfireSpread.lb_grass(500.0) == 6.0)
	var e := WildfireSpread.eccentricity(3.0)
	_ck("e = sqrt(1 - 1/LB^2)", _near(e, sqrt(1.0 - 1.0 / 9.0), 0.0001))
	_ck("rate at the head is R, at the back R (1-e)/(1+e)",
		_near(WildfireSpread.rate_at_angle(10.0, e, 0.0), 10.0, 0.0001)
		and _near(WildfireSpread.rate_at_angle(10.0, e, PI), 10.0 * (1.0 - e) / (1.0 + e), 0.0001))


## --- 2 ---------------------------------------------------------------------------

func _test_flat_grass() -> void:
	var ev := _ev(6.0, 270.0, 30.0, 25.0, 0.0, 9.0)
	var land := _land(161, 20.0, WildfireSpread.GRASS, 1.0, Vector2(-1000.0, 0.0))
	var map := WildfireSpread.solve(ev, land, {"site": Vector2(500.0, 0.0)})
	var tab := WildfireSpread.hour_table(ev)
	var rh := float((tab["r"] as PackedFloat64Array)[1])
	var e := float((tab["e"] as PackedFloat64Array)[1])
	var head := _arr(map, 0.0, 0.0)
	_ck("head arrival = distance / R within 5 %", _near(head, 1000.0 / rh, 0.05), "%f vs %f" % [head, 1000.0 / rh])
	var flank := _arr(map, -1000.0, -400.0)
	_ck("flank arrival matches the ellipse (10 %)", _near(flank, 400.0 / (rh * (1.0 - e)), 0.10), "%f vs %f" % [flank, 400.0 / (rh * (1.0 - e))])
	var back := _arr(map, -1400.0, 0.0)
	var back_want := 400.0 / (rh * (1.0 - e) / (1.0 + e))
	_ck("back arrival matches the ellipse (10 %)", _near(back, back_want, 0.10), "%f vs %f" % [back, back_want])
	_ck("head is much earlier than the back", head < 0.5 * back)
	# Determinism, and the pure queries.
	var map2 := WildfireSpread.solve(ev, land, {"site": Vector2(500.0, 0.0)})
	_ck("two solves are the same bits", (map["arrival"] as PackedFloat32Array) == (map2["arrival"] as PackedFloat32Array))
	var prev := -1.0
	var mono := true
	for k in 25:
		var a := WildfireSpread.area_ha(map, float(k) * 0.25)
		if a < prev:
			mono = false
		prev = a
	_ck("area never shrinks", mono and prev > 0.0)
	_ck("area_ha is cells x cell^2", _near(WildfireSpread.area_ha(map, 99.0), float(map["burned_n"]) * 0.04, 0.0001))
	# Phases at the head cell, a little each side of the arrival.
	var hx := 0.0
	var ign_h := float(map["ignite_h"])
	var s0 := WildfireSpread.state_at(map, hx, 0.0, ign_h + head - 0.02, ev)
	var s1 := WildfireSpread.state_at(map, hx, 0.0, ign_h + head + 0.02, ev)
	var s2 := WildfireSpread.state_at(map, hx, 0.0, ign_h + head + 0.2, ev)
	var s3 := WildfireSpread.state_at(map, hx, 0.0, ign_h + head + 2.0, ev)
	_ck("unburnt, flaming, smouldering, burnt in turn", s0["phase"] == "unburnt" and s1["phase"] == "flaming"
		and s2["phase"] == "smouldering" and s3["phase"] == "burnt")
	_ck("flames have a length while flaming", float(s1["flame_m"]) > 0.3 and float(s2["flame_m"]) == 0.0, str(s1["flame_m"]))
	var fwd: Array = []
	var bwd: Array = []
	for k in 10:
		fwd.append(WildfireSpread.state_at(map, hx, 0.0, ign_h + float(k) * 0.3, ev)["phase"])
	for k in range(9, -1, -1):
		bwd.append(WildfireSpread.state_at(map, hx, 0.0, ign_h + float(k) * 0.3, ev)["phase"])
	bwd.reverse()
	_ck("scrubbing back gives the same states", fwd == bwd)
	_ck("nearest front: near the burning edge and far from the middle",
		WildfireSpread.nearest_front_m(map, 0.0, 0.0, ign_h + head + 0.02, 600.0) < 60.0
		and is_inf(WildfireSpread.nearest_front_m(map, 1500.0, 0.0, ign_h + 0.05, 300.0)))
	_ck("the site's own arrival is found", is_finite(float(map["site_arrival"])) and float(map["site_arrival"]) > head * 0.3)
	# Smoke.
	_ck("no smoke before ignition", WildfireSpread.smoke_at(map, ev, 500.0, 0.0, ign_h - 0.1) == 0.0)
	var t_s := ign_h + 0.4
	var q := WildfireSpread.source_q(map, t_s)
	var cx := float((map["src_x"] as PackedFloat32Array)[int(0.4 / WildfireSpread.BUCKET_H + 0.5)])
	var down := WildfireSpread.smoke_at(map, ev, cx + 700.0, 0.0, t_s)
	var up := WildfireSpread.smoke_at(map, ev, cx - 700.0, 0.0, t_s)
	_ck("smoke is stronger downwind than upwind", down > up * 1.5 and down > 0.0, "%f %f" % [down, up])
	_ck("smoke stays in 0..1", down <= 1.0 and up >= 0.0)
	_ck("the burning area grows early on", WildfireSpread.source_q(map, ign_h + 0.3) > WildfireSpread.source_q(map, ign_h + 0.1) and q > 0.0)
	# Spotting and rain and the plan's words, on this fire.
	var pl := WildfirePlan.words(ev, map)
	_ck("the words say when it reaches the site", pl.contains("reaches the site about") and pl.contains("flames"), pl)


func _test_circle_and_slope() -> void:
	# Calm conifer forest (F < 25, so no embers): a circle; and a 10 degree hillside.
	var ev := _ev(0.0, 270.0, 35.0, 10.0, 0.0, 24.0)
	var land := _land(161, 20.0, WildfireSpread.CONIFER, 1.0, Vector2.ZERO)
	var map := WildfireSpread.solve(ev, land)
	var te := _arr(map, 400.0, 0.0)
	var tn := _arr(map, 0.0, -400.0)
	var td := _arr(map, 280.0, 280.0)
	var dd := sqrt(280.0 * 280.0 * 2.0)
	_ck("no wind: east = north within 8 %", _near(te, tn, 0.08), "%f %f" % [te, tn])
	_ck("no wind: diagonal speed = axis speed within 8 %", _near(td / dd, te / 400.0, 0.08), "%f %f" % [td / dd, te / 400.0])
	var hill := func(x: float, _z: float) -> float: return x * tan(deg_to_rad(10.0))
	var land2 := _land(161, 20.0, WildfireSpread.CONIFER, 1.0, Vector2.ZERO, hill)
	var map2 := WildfireSpread.solve(ev, land2)
	var tu := _arr(map2, 400.0, 0.0)
	var tdn := _arr(map2, -400.0, 0.0)
	_ck("uphill arrives well before downhill", tu < 0.5 * tdn, "%f %f" % [tu, tdn])
	_ck("uphill is faster than on the flat", tu < 0.7 * te, "%f %f" % [tu, te])


func _test_barriers() -> void:
	var ev := _ev(6.0, 270.0, 30.0, 25.0, 0.0, 6.0)
	var river := func(i: int, _j: int) -> bool: return i >= 105 and i <= 107
	var land := _land(161, 20.0, WildfireSpread.GRASS, 1.0, Vector2(-1000.0, 0.0), Callable(), river)
	var map := WildfireSpread.solve(ev, land, {"site": Vector2(1000.0, 0.0)})
	_ck("fire reaches the river bank", _arr(map, -1600.0 + 104.0 * 20.0, 0.0) < WildfireSpread.NEVER)
	_ck("a 3 cell river stops grass fire (no spotting)", _arr(map, -1600.0 + 112.0 * 20.0, 0.0) >= WildfireSpread.NEVER
		and _arr(map, -1600.0 + 112.0 * 20.0, 300.0) >= WildfireSpread.NEVER)
	_ck("and the words say where it dies out", WildfirePlan.words(ev, map).contains("dies out"), WildfirePlan.words(ev, map))
	var one := func(i: int, _j: int) -> bool: return i == 105
	var land1 := _land(161, 20.0, WildfireSpread.GRASS, 1.0, Vector2(-1000.0, 0.0), Callable(), one)
	var map1 := WildfireSpread.solve(ev, land1)
	_ck("a one cell road stops it too (no knight jump over it)", _arr(map1, -1600.0 + 112.0 * 20.0, 0.0) >= WildfireSpread.NEVER)
	# Embers cross an 80 m band in dry, windy forest.
	var hot := _ev(14.0, 270.0, 38.0, 8.0, 0.0, 6.0)
	var band := func(i: int, _j: int) -> bool: return i >= 100 and i <= 103
	var forest := _land(161, 20.0, WildfireSpread.CONIFER, 1.0, Vector2(-1000.0, 0.0), Callable(), band)
	var fm := WildfireSpread.solve(hot, forest)
	var fm_off := WildfireSpread.solve(hot, forest, {"spotting": false})
	var beyond := 0
	var beyond_off := 0
	for j in 161:
		for i in range(106, 161):
			if float((fm["arrival"] as PackedFloat32Array)[j * 161 + i]) < WildfireSpread.NEVER:
				beyond += 1
			if float((fm_off["arrival"] as PackedFloat32Array)[j * 161 + i]) < WildfireSpread.NEVER:
				beyond_off += 1
	_ck("embers cross an 80 m band", beyond > 0 and int(fm["spots"]) > 0, "%d, spots %d" % [beyond, int(fm["spots"])])
	_ck("without spotting nothing crosses it", beyond_off == 0)


func _test_rain_and_wind_shift() -> void:
	var rows: Array = []
	for h in 5:
		rows.append([3.0, 270.0, 25.0, 30.0, 5.0 if h == 1 else 0.0])
	var ev := _ev(0.0, 0.0, 0.0, 0.0, 0.0, 4.0, 1.0, rows)
	var land := _land(161, 20.0, WildfireSpread.GRASS, 1.0, Vector2.ZERO)
	var map := WildfireSpread.solve(ev, land)
	var dry_rows: Array = []
	for h in 5:
		dry_rows.append([3.0, 270.0, 25.0, 30.0, 0.0])
	var ctrl := WildfireSpread.solve(_ev(0.0, 0.0, 0.0, 0.0, 0.0, 4.0, 1.0, dry_rows), land)
	_ck("a rain hour puts grass fire out", float(map["last_h"]) <= 1.0 + 1.0e-4 and int(map["burned_n"]) > 20,
		"%f %d" % [float(map["last_h"]), int(map["burned_n"])])
	_ck("the dry control keeps burning past it", float(ctrl["last_h"]) > 1.5 and int(ctrl["burned_n"]) > 2 * int(map["burned_n"]))
	# A wind shift turns the front: west wind for an hour, then from the south.
	var shift: Array = []
	for h in 7:
		shift.append([3.0, 270.0 if h < 1 else 180.0, 25.0, 30.0, 0.0])
	var steady: Array = []
	for h in 7:
		steady.append([3.0, 270.0, 25.0, 30.0, 0.0])
	var ms := WildfireSpread.solve(_ev(0.0, 0.0, 0.0, 0.0, 0.0, 6.0, 1.0, shift), land)
	var mc := WildfireSpread.solve(_ev(0.0, 0.0, 0.0, 0.0, 0.0, 6.0, 1.0, steady), land)
	var a_shift := _arr(ms, 0.0, -500.0)
	var a_steady := _arr(mc, 0.0, -500.0)
	_ck("a wind shift to the south sends it north sooner", a_shift < 0.9 * a_steady and a_shift < WildfireSpread.NEVER,
		"%f %f" % [a_shift, a_steady])


## --- 3 ---------------------------------------------------------------------------

func _test_queries_and_smoke() -> void:
	var ev := _ev(6.0, 270.0, 30.0, 25.0, 0.0, 6.0)
	var land := _land(121, 20.0, WildfireSpread.GRASS, 1.0, Vector2(-600.0, 0.0))
	var map := WildfireSpread.solve(ev, land, {"site": Vector2(0.0, 0.0)})
	var ign_h := float(map["ignite_h"])
	_ck("the fire ends inside the followed hours", float(map["last_h"]) <= 6.0)
	_ck("near_front_site_m is infinite before the fire", is_inf(WildfireSpread.near_front_site_m(map, ign_h - 1.0)))
	var best := INF
	for k in 40:
		best = minf(best, WildfireSpread.near_front_site_m(map, ign_h + float(k) * 0.05))
	_ck("the front passes the site", best < 40.0, str(best))
	_ck("smoke at the site in the first hours is real", WildfireSpread.smoke_at(map, ev, 0.0, 0.0, ign_h + 0.5) > 0.0)
	_ck("smoke far away is less", WildfireSpread.smoke_at(map, ev, 0.0, 1200.0, ign_h + 0.5) < WildfireSpread.smoke_at(map, ev, 0.0, 0.0, ign_h + 0.5))
	_ck("smoke ends long after the fire", WildfireSpread.smoke_at(map, ev, 0.0, 0.0, ign_h + 60.0) == 0.0)
	var img := WildfireOverlay.image_of(map)
	_ck("the overlay texture is RG float, n x n", img.get_format() == Image.FORMAT_RGF and img.get_width() == 121)
	var masked := 0
	for j in 121:
		for i in 121:
			if img.get_pixel(i, j).g == 1.0:
				masked += 1
	_ck("the mask marks exactly the burnt cells", masked == int(map["burned_n"]) and img.get_pixel(60, 60).r > 0.0)


func _test_land() -> void:
	var tri := func(c: Vector2, h: float) -> PackedVector2Array:
		return PackedVector2Array([c + Vector2(-h, -h), c + Vector2(h, -h), c + Vector2(h, h), c + Vector2(-h, h)])
	var trees := PackedFloat32Array()
	for q in 6:
		trees.append_array(PackedFloat32Array([-300.0 + float(q % 3) * 5.0, 300.0 + float(q / 3) * 5.0, 1.0]))
	trees.append_array(PackedFloat32Array([200.0, 300.0, 0.0]))
	var src := {
		"height_fn": func(x: float, z: float) -> float: return 0.01 * x + 0.02 * z,
		"veg": [{"points": tri.call(Vector2(0.0, 0.0), 100.0), "kind": "wood", "tags": {}},
			{"points": tri.call(Vector2(-300.0, -300.0), 60.0), "kind": "scrub", "tags": {}}],
		"trees": trees,
		"water": [tri.call(Vector2(300.0, 0.0), 40.0)],
		"buildings": [{"points": tri.call(Vector2(0.0, 300.0), 30.0)}],
		"roads": [{"points": PackedVector2Array([Vector2(-500.0, 200.0), Vector2(500.0, 200.0)]), "half_width_m": 6.0},
			{"points": PackedVector2Array([Vector2(-500.0, -200.0), Vector2(500.0, -200.0)]), "half_width_m": 2.0}],
		"annual_rain_mm": 600.0, "sea_level": NAN,
	}
	var land := WildfireLand.new(src, Vector2(-100.0, 0.0), Vector2(100.0, 0.0), {"half": 600.0, "margin": 100.0})
	var slices := 0
	while not land.step(500):
		slices += 1
		if slices > 100000:
			break
	_ck("the land finishes, in slices", land.is_done() and slices > 0)
	_ck("a wood polygon is broadleaf forest", land.fuel_at(0.0, 0.0) == WildfireSpread.BROAD and land.cover_at(0.0, 0.0) > 0.8)
	_ck("scrub polygon is shrub", land.fuel_at(-300.0, -300.0) == WildfireSpread.SHRUB)
	_ck("open ground is grass", land.fuel_at(-400.0, 100.0) == WildfireSpread.GRASS)
	_ck("water and buildings are not fuel", land.fuel_at(300.0, 0.0) == 0 and land.fuel_at(0.0, 300.0) == 0)
	_ck("a wide road is not fuel", land.fuel_at(-200.0, 200.0) == 0 and land.fuel_at(150.0, 200.0) == 0)
	_ck("a narrow road halves the continuity", land.fuel_at(-300.0, -200.0) == WildfireSpread.GRASS
		and land.cover_at(-300.0, -200.0) < 0.6 * land.cover_at(-300.0, -100.0) + 0.001)
	_ck("six conifers within 60 m make conifer forest", land.fuel_at(-300.0, 300.0) == WildfireSpread.CONIFER)
	_ck("one tree on grass is shrub", land.fuel_at(200.0, 300.0) == WildfireSpread.SHRUB)
	var res := land.result()
	_ck("heights come from the function", _near(float((res["height"] as PackedFloat32Array)[30 * 61 + 40]),
		0.01 * (-600.0 + 40.0 * 20.0) + 0.02 * (-600.0 + 30.0 * 20.0), 0.001))
	var far := WildfireLand.new({}, Vector2(9000.0, 0.0), Vector2(0.0, 0.0))
	_ck("a far ignition is pulled in", far.pulled and absf(far.ign.x - far.centre.x) <= WildfireLand.HALF_M - WildfireLand.MARGIN_M + 0.01
		and far.n == 301)
	_ck("grass cover from the climate", WildfireLand.grass_cover_for_rain(50.0) == 0.1 and _near(WildfireLand.grass_cover_for_rain(250.0), 0.5, 0.001)
		and WildfireLand.grass_cover_for_rain(900.0) == 1.0 and WildfireLand.grass_cover_for_rain(-1.0) == 1.0)
	var desert := WildfireLand.new({"annual_rain_mm": 50.0}, Vector2.ZERO, Vector2(100.0, 0.0), {"half": 300.0, "margin": 100.0})
	while not desert.step(100000):
		pass
	_ck("desert grass does not carry", desert.cover_at(0.0, 0.0) < WildfireSpread.CARRY_COVER)


func _test_record_and_plan() -> void:
	_ck("junk is no record", WildfireEvent.clean(5).is_empty() and WildfireEvent.clean({}).is_empty()
		and WildfireEvent.clean({"ignite_h": NAN, "x": 0.0, "z": 0.0, "wx": [[1, 1, 1, 1, 1]]}).is_empty()
		and WildfireEvent.clean({"ignite_h": 1.0, "x": 0.0, "z": 0.0}).is_empty())
	_ck("a NaN weather row refuses it", WildfireEvent.clean({"ignite_h": 1.0, "x": 0.0, "z": 0.0, "wx": [[NAN, 0, 20, 30, 0]]}).is_empty())
	var ev := WildfireEvent.clean({"ignite_h": H0, "x": 10.0, "z": 20.0, "hours": 500.0, "dryness": 9.0, "line_m": -5.0,
		"wx": [[99.0, 400.0, 20.0, 130.0, -1.0]]})
	_ck("limits are clamped", float(ev["hours"]) == 72.0 and float(ev["dryness"]) == 2.0 and float(ev["line_m"]) == 0.0
		and (ev["wx"] as Array)[0] == [60.0, 40.0, 20.0, 100.0, 0.0])
	_ck("an id is made", str(ev["id"]).begins_with("fire_"))
	var many: Array = []
	for k in 12:
		many.append({"id": "f%d" % k, "ignite_h": H0 + float(k), "x": 0.0, "z": 0.0, "wx": [[5, 270, 20, 30, 0]]})
	many.append({"id": "f1", "ignite_h": H0, "x": 0.0, "z": 0.0, "wx": [[5, 270, 20, 30, 0]]})
	_ck("a world keeps at most 8, each id once", WildfireEvent.clean_list(many).size() == 8)
	var c := WildfirePlan.defaults()
	c["now_h"] = H0
	c["in_h"] = 0.0
	var rec := WildfirePlan.make(c, Vector2(100.0, 50.0))
	_ck("default fire is 2000 m from the site, upwind", _near(Vector2(float(rec["x"]) - 100.0, float(rec["z"]) - 50.0).length(), 2000.0, 0.001)
		and float(rec["x"]) < 100.0)
	var rows: Array = rec["wx"]
	_ck("red flag: hot, dry, windy by day", float((rows[0] as Array)[0]) == 12.0 and float((rows[0] as Array)[3]) == 12.0
		and float((rows[0] as Array)[2]) == 35.0)
	var night := WildfirePlan.make({"now_h": float(int(H0 / 24.0) * 24 + 18), "in_h": 0.0}, Vector2.ZERO)
	var nr: Array = (night["wx"] as Array)[4]
	_ck("red flag eases at night (22:00)", _near(float(nr[0]), 4.8, 0.001) and float(nr[3]) == 40.0)
	_ck("the wind blows from the start toward the site", float((rows[0] as Array)[1]) == 270.0)
	var bear := WildfirePlan.make({"now_h": H0, "bearing_deg": 0.0, "dist_m": 1000.0}, Vector2.ZERO)
	_ck("seen from the north is -Z", _near(float(bear["z"]), -1000.0, 0.001) and absf(float(bear["x"])) < 0.01)
	var b := WildfirePlan.band(rec, {})
	_ck("a band before the map is worked out runs from ignition", float(b["first_h"]) == H0 and float(b["last_h"]) > H0)
	_ck("words wait for the map", WildfirePlan.words(rec, {}).contains("Working out"))
	_ck("watch needs a map", WildfirePlan.watch(rec, {}).is_empty())
	var ev2 := _ev(6.0, 270.0, 30.0, 25.0, 0.0, 6.0)
	var map := WildfireSpread.solve(ev2, _land(121, 20.0, WildfireSpread.GRASS, 1.0, Vector2(-600.0, 0.0)), {"site": Vector2.ZERO})
	var w := WildfirePlan.watch(ev2, map)
	_ck("watch runs from 0.3 h before and takes about a minute", _near(float(w["start_h"]), H0 - 0.3, 0.000001)
		and float(w["end_h"]) > float(w["start_h"]) and float(w["time_scale"]) <= 1.0 and float(w["time_scale"]) > 0.0)
	var s := WildfirePlan.summary(ev2, map)
	_ck("summary: arrives, with a speed and flames", bool(s["arrives"]) and float(s["front_kmh"]) > 0.0 and float(s["flame_m"]) > 0.0
		and float(s["after_h"]) > 0.0)
	_ck("summary: area by midnight or the end", float(s["area_ha"]) > 0.0 and str(s["area_at"]) in ["midnight", "the end"])
	UnitsPref.reset_for_test(true)
	_ck("metric words use km and ha", WildfirePlan.words(ev2, map).contains("ha") or WildfirePlan.words(ev2, map).contains("m flames"))
	UnitsPref.reset_for_test(false)


func _test_timing() -> void:
	var ev := _ev(8.0, 250.0, 33.0, 15.0, 0.0, 24.0)
	var land := _land(301, 20.0, WildfireSpread.GRASS, 1.0, Vector2(-800.0, 200.0))
	var t0 := Time.get_ticks_usec()
	var map := WildfireSpread.solve(ev, land, {"site": Vector2(900.0, 0.0)})
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("wildfire timing: 301x301 grass, ", int(map["burned_n"]), " cells burnt, solve ", "%.0f" % ms, " ms")
	_ck("a 301x301 grass solve finishes", int(map["burned_n"]) > 10000)
	var forest := _land(301, 20.0, WildfireSpread.CONIFER, 1.0, Vector2(-800.0, 200.0))
	t0 = Time.get_ticks_usec()
	var map2 := WildfireSpread.solve(_ev(12.0, 250.0, 36.0, 10.0, 0.0, 24.0), forest, {"site": Vector2(900.0, 0.0)})
	ms = float(Time.get_ticks_usec() - t0) / 1000.0
	print("wildfire timing: 301x301 conifer (spotting), ", int(map2["burned_n"]), " cells burnt, ", int(map2["spots"]), " embers, solve ", "%.0f" % ms, " ms")
	_ck("a 301x301 forest solve finishes", int(map2["burned_n"]) > 10000)
