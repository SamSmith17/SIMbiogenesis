extends SceneTree

## Upper air + the wave-cloud rule (F-047 slice 3), offline:
##   Godot --headless --path . --script core/weather/upper_air_selftest.gd

const EXPECTED_CHECKS := 30

var _n := 0
var _bad := 0


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
		print("FAIL  ", what)


func _initialize() -> void:
	_test_parse()
	_test_layer()
	_test_keys()
	_test_waves()
	_check("every check ran", _n == EXPECTED_CHECKS - 1)
	print("upper_air_selftest: %d checks, %d failed: %s" % [_n, _bad, "PASS" if _bad == 0 else "FAIL"])
	quit(1 if _bad > 0 else 0)


## Three hours: the last has a hole at 500 hPa.
func _canned() -> String:
	var h := {"time": [1700000000, 1700003600, 1700007200]}
	var t := {850: 8.0, 700: 0.0, 500: -18.0, 300: -45.0}
	var z := {850: 1500.0, 700: 3050.0, 500: 5650.0, 300: 9250.0}
	var w := {850: 6.0, 700: 12.0, 500: 24.0, 300: 40.0}
	for p in UpperAir.LEVELS:
		h["temperature_%dhPa" % p] = [t[p], t[p] + 2.0, t[p]]
		h["wind_speed_%dhPa" % p] = [w[p], w[p], w[p]]
		h["wind_direction_%dhPa" % p] = [350.0, 10.0, 270.0]
		h["geopotential_height_%dhPa" % p] = [z[p], z[p], z[p]]
	h["temperature_500hPa"][2] = null
	return JSON.stringify({"hourly": h})


func _test_parse() -> void:
	var s := UpperAir.parse(_canned())
	_check("a response parses", int(s.get("n", 0)) == 3 and float(s.get("t0", 0)) == 1700000000.0)
	_check("rubbish gives nothing", UpperAir.parse("no").is_empty() and UpperAir.parse("{}").is_empty()
		and UpperAir.parse("{\"hourly\":{\"time\":[]}}").is_empty())
	var all_null := {"hourly": {"time": [1700000000], "temperature_850hPa": [null]}}
	_check("a file of holes gives nothing", UpperAir.parse(JSON.stringify(all_null)).is_empty())
	var c := UpperAir.column_at(s, 1700000000.0)
	_check("four levels, from the ground up", c.size() == 4 and float(c[0]["z_m"]) == 1500.0 and float(c[3]["z_m"]) == 9250.0)
	# theta at 700 hPa and 0 C: 273.15 (1000 / 700)^0.286 = 302.5 K
	_check("potential temperature by hand", absf(float(c[1]["theta"]) - 302.48) < 0.1)
	_check("a north wind blows south", float(c[0]["v"]) < -5.8 and absf(float(c[0]["u"])) < 1.1)
	var mid := UpperAir.column_at(s, 1700001800.0)
	_check("between 350 and 10 degrees the wind is from north, not south", float(mid[0]["v"]) < -5.8 and absf(float(mid[0]["u"])) < 0.01)
	_check("heights are above the site's ground", float(UpperAir.column_at(s, 1700000000.0, 400.0)[0]["z_m"]) == 1100.0)
	_check("outside the series there is nothing", UpperAir.column_at(s, 1699999000.0).is_empty()
		and UpperAir.column_at(s, 1700009000.0).is_empty() and UpperAir.column_at({}, 1700000000.0).is_empty()
		and UpperAir.column_at(s, NAN).is_empty())
	_check("a missing level is left out", UpperAir.column_at(s, 1700007200.0).size() >= 3)
	_check("the last hour itself reads", not UpperAir.column_at(s, 1700007200.0).is_empty())


func _col(dth: float, w0: float, w1: float) -> Array:
	return [{"z_m": 3000.0, "theta": 300.0, "u": w0, "v": 0.0}, {"z_m": 5000.0, "theta": 300.0 + dth, "u": w1, "v": 0.0}]


func _test_layer() -> void:
	var l := UpperAir.layer_at(_col(6.0, 10.0, 20.0), 4000.0)
	# N2 = 9.80665 / 303 x 6 / 2000 = 9.71e-5; shear 0.005 -> Ri 3.88
	_check("N2 by hand", absf(float(l["n2"]) - 9.71e-5) < 1e-6)
	_check("Ri by hand", absf(float(l["ri"]) - 3.88) < 0.03)
	_check("the wind at the layer", absf(float(l["wind_ms"]) - 15.0) < 0.01)
	_check("below the lowest level the lowest pair answers", not UpperAir.layer_at(_col(6.0, 10.0, 20.0), 500.0).is_empty())
	_check("calm air makes no waves", UpperAir.wave_score(_col(12.0, 2.0, 3.0), 4000.0) == 0.0)
	_check("windy stable air does", UpperAir.wave_score(_col(12.0, 25.0, 25.0), 4000.0) > 0.95)
	_check("windy, neutral and unsheared does not", UpperAir.wave_score(_col(2.0, 25.0, 25.0), 4000.0) < 0.05)
	_check("strong shear does", UpperAir.wave_score(_col(5.0, 10.0, 35.0), 4000.0) > 0.7)
	_check("no air: not known", is_nan(UpperAir.wave_score([], 4000.0)) and is_nan(UpperAir.wave_score(_col(5.0, 10.0, 12.0), NAN)))


func _test_keys() -> void:
	var now := Time.get_unix_time_from_datetime_dict({"year": 2026, "month": 12, "day": 7, "hour": 12, "minute": 0, "second": 0}) as float
	_check("today and next week: the live window", UpperAirService.key_for(now, now) == "live"
		and UpperAirService.key_for(now + 7.0 * 86400.0, now) == "live" and UpperAirService.key_for(now - 10.0 * 86400.0, now) == "live")
	_check("further back: its month", UpperAirService.key_for(now - 40.0 * 86400.0, now) == "2026_10")
	_check("before the models' record, or far ahead: nothing", UpperAirService.key_for(now - 6.0 * 365.0 * 86400.0, now) == ""
		and UpperAirService.key_for(now + 30.0 * 86400.0, now) == "")
	var url := UpperAir.month_url(48.43215, -122.12345, 2024, 2)
	_check("rounded coordinates, the whole month", url.contains("latitude=48.43&") and url.contains("longitude=-122.12&")
		and url.contains("end_date=2024-02-29"))


func _share(air: Array, genus: int, base: float) -> float:
	var hits := 0
	for h in 6000:
		if CloudDeck.waves(77, 17000000.0 + float(h) * 3.0, genus, CloudDeck.Org.CELLS, base, air):
			hits += 1
	return float(hits) / 6000.0


func _test_waves() -> void:
	var good := _col(12.0, 25.0, 25.0)
	var g := _share(good, CloudDeck.Genus.AC, 4000.0)
	var blind := _share([], CloudDeck.Genus.AC, 4000.0)
	print("  waves: %.2f of the hours in the best air, %.2f blind" % [g, blind])
	_check("in wave weather most hours, never all", g > 0.5 and g < 0.98)
	_check("with nothing known, seldom", blind > 0.02 and blind < 0.25)
	_check("never in calm air, never cumulus or a turreted deck", _share(_col(12.0, 2.0, 2.0), CloudDeck.Genus.AC, 4000.0) == 0.0
		and _share(good, CloudDeck.Genus.CU, 1500.0) == 0.0
		and not CloudDeck.waves(77, 17000000.0, CloudDeck.Genus.AC, CloudDeck.Org.TOWERS, 4000.0, good))
	# Through the resolver: the same hour twice, and only the organisation differs.
	var s := {"cc": 0.5, "cc_low": 0.0, "cc_mid": 0.5, "cc_high": 0.0, "lat_deg": 40.0, "t_c": 12.0, "td_c": 4.0}
	var wavy := {}
	var h := 17000000.0
	while wavy.is_empty() and h < 17002000.0:
		var sw := s.duplicate()
		sw["air"] = good
		var d := CloudDeck.resolve(sw, h, 77)
		if not (d["layers"] as Array).is_empty() and int(d["layers"][0]["org"]) == CloudDeck.Org.WAVES:
			wavy = d
			_check("a resolve is repeatable", CloudDeck.resolve(sw, h, 77) == d)
			sw["air"] = _col(12.0, 2.0, 2.0)
			var plain := CloudDeck.resolve(sw, h, 77)
			_check("calm air: the same layer, not in waves", int(plain["layers"][0]["org"]) == CloudDeck.Org.CELLS
				and float(plain["layers"][0]["cover"]) == float(d["layers"][0]["cover"]))
		h += 3.0
