extends SceneTree
## HouseThermal (F-061 P5): the plan's hand numbers (UA 250 W/K, tau 40 h, outdoor -5 C).
##   Godot --headless --path . --script core/house/house_thermal_selftest.gd

const EXPECTED_CHECKS := 25
var _n := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	_n += 1
	if not cond:
		_fail += 1
		print("FAIL: " + what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.4f vs %.4f)" % [what, a, b])


func _initialize() -> void:
	_hand_numbers()
	_inputs()
	_fit()
	_ranges()
	_against_model()
	if _n != EXPECTED_CHECKS:
		print("FAIL: ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
		_fail += 1
	print("HOUSE THERMAL SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _fail == 0 else "FAIL", _n, _fail])
	quit(1 if _fail > 0 else 0)


func _hand_numbers() -> void:
	_near(HouseThermal.temp_after(20.0, -5.0, 0.0, 250.0, 40.0, 8.0), 15.47, 0.01, "no heat for 8 h from 20 C")
	_near(HouseThermal.hours_to(20.0, 10.0, -5.0, 0.0, 250.0, 40.0), 20.43, 0.01, "20 C to 10 C at tau 40 h")
	_near(HouseThermal.hours_to(20.0, 10.0, -5.0, 0.0, 250.0, 104.0), 53.13, 0.01, "... at tau 104 h")
	_near(HouseThermal.hold_w(20.0, -5.0, 250.0), 6250.0, 0.01, "heat to hold 20 C")
	var out := HouseThermal.furnace_out_w(60000.0, 0.8)
	_near(out, 14067.4, 0.5, "60,000 Btu/h at 80 %")
	var d := HouseThermal.duty(6250.0, out)
	_near(d, 0.4443, 0.001, "runs 44.4 % of the time")
	_near(HouseThermal.blower_avg_w(600.0, d), 266.6, 0.5, "a 600 W blower averages")
	_near(HouseThermal.blower_kwh_day(600.0, d), 6.40, 0.01, "... 6.4 kWh a day")
	_near(HouseThermal.gas_cuft_day(60000.0, d), 617.5, 0.5, "617 cu ft of gas a day")


func _inputs() -> void:
	_ok(HouseThermal.hours_to(20.0, 10.0, 15.0, 0.0, 250.0, 40.0) == INF, "never below the outdoor temperature")
	_ok(HouseThermal.hours_to(20.0, 10.0, -5.0, 6250.0, 250.0, 40.0) == INF, "held, it never cools")
	_near(HouseThermal.temp_after(10.0, -5.0, 6250.0, 250.0, 40.0, 1e6), 20.0, 1e-6, "with heat it settles at the setpoint")
	_near(HouseThermal.duty(20000.0, 14067.4), 1.0, 1e-9, "a furnace too small runs all the time")
	_near(HouseThermal.cuft_of_kwh(60000.0 * HouseThermal.BTUH_W / 1000.0), 60000.0 / 1036.0, 0.05, "a meter's cubic feet from kWh")
	var r := HouseThermal.resolve({"ua_w_k": 1e9, "tau_h": -3.0})
	_ok(float(r["ua_w_k"]) == 3000.0 and float(r["tau_h"]) == 2.0 and float(r["setpoint_c"]) == 20.0, "resolve clamps and fills")


func _fit() -> void:
	var t := HouseThermal.tau_from_test(20.0, 15.468, -5.0, 8.0)
	_ok(bool(t["ok"]), "a real test fits")
	_near(float(t["tau_h"]), 40.0, 0.02, "... and gives back 40 h")
	_ok(not bool(HouseThermal.tau_from_test(20.0, 15.0, -5.0, 2.0)["ok"]), "under 3 h is refused")
	_ok(not bool(HouseThermal.tau_from_test(20.0, 19.5, -5.0, 8.0)["ok"]), "under 1 C of drop is refused")
	_ok(not bool(HouseThermal.tau_from_test(20.0, -6.0, -5.0, 8.0)["ok"]), "an end below the outdoor average is refused")
	_ok(str(HouseThermal.tau_from_test(20.0, 15.0, -5.0, 2.0)["why"]).contains("3 hours"), "a refusal says why")


func _ranges() -> void:
	var est := HouseThermal.resolve({})
	var r := HouseThermal.hours_range(20.0, 10.0, -5.0, 0.0, est)
	_ok(float(r[0]) < float(r[1]) and float(r[1]) < float(r[2]), "an estimate gives a range")
	_ok(HouseThermal.range_words(r).begins_with("about ") and HouseThermal.range_words(r).contains(" to "), "said as a range (%s)" % HouseThermal.range_words(r))
	var tst := HouseThermal.resolve({"source": "test", "tau_h": 40.0})
	var r2 := HouseThermal.hours_range(20.0, 10.0, -5.0, 0.0, tst)
	_ok(HouseThermal.range_words(r2) == "about 20 h", "a measured house gives one number (%s)" % HouseThermal.range_words(r2))


## HousePowerModel's own step must agree with the exact solution: 8 h with no power.
func _against_model() -> void:
	var spec := HousePowerModel.resolve_spec({"furnace": {"circuit": "c1", "input_btuh": 60000.0, "efficiency": 0.8},
		"circuits": [{"id": "c1", "amps": 15.0, "poles": 1, "backup": true,
			"loads": [{"watts": 600.0, "surge_x": 3.0, "use": "thermostat"}]}]})
	var st := HousePowerModel.initial_state(spec, 0.0)
	st["temp_c"] = 20.0
	for i in 480:
		var h := float(i + 1) / 60.0
		var res := HousePowerModel.step(spec, st, {"h": h, "utility_up": false, "outdoor_c": -5.0, "ops": []}, 1.0 / 60.0)
		st = res["state"]
	_near(float(st["temp_c"]), 15.47, 0.02, "the power model's 8 h with no power matches")
