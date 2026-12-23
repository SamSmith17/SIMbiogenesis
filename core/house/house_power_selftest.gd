extends SceneTree
## F-061 P4a: the house's power contract, offline. HouseTransfer's truth table,
## HousePowerModel's breakers, generator limits, fuel and heat, HousePowerTimeline's fills,
## cuts and scrubbing.
##   Godot --headless --path . --script core/house/house_power_selftest.gd

const EXPECTED_CHECKS := 78

var _n := 0
var _fails := 0


func _ok(c: bool, what: String) -> void:
	_n += 1
	if not c:
		_fails += 1
		print("FAIL: " + what)


func _initialize() -> void:
	_test_truth_table()
	_test_breakers()
	_test_generator_limits()
	_test_fuel()
	_test_heat()
	_test_automatic()
	_test_battery()
	_test_battery_hours()
	_test_auto_share()
	_test_timeline()
	_test_speed()
	print("house_power_selftest: %d passed, %d failed" % [_n - _fails, _fails])
	if _n != EXPECTED_CHECKS:
		print("FAIL: expected %d checks, ran %d" % [EXPECTED_CHECKS, _n])
		_fails += 1
	quit(1 if _fails > 0 else 0)


# --- the truth table ---------------------------------------------------------------------------

func _test_truth_table() -> void:
	const U := HouseTransfer.SRC_UTILITY
	const A := HouseTransfer.SRC_ALTERNATE
	const N := HouseTransfer.SRC_NONE
	var rows := [
		# kind, scope, pos, U, A, in, want
		["none", "whole", "alternate", true, true, true, U], ["none", "whole", "utility", false, true, true, N],
		["interlock", "whole", "utility", true, false, false, U], ["interlock", "whole", "utility", false, true, false, N],
		["interlock", "whole", "off", true, true, true, N], ["interlock", "whole", "alternate", true, true, false, A],
		["interlock", "whole", "alternate", false, false, true, N],
		["manual", "circuits", "utility", true, true, true, U], ["manual", "circuits", "utility", false, true, true, N],
		["manual", "circuits", "off", true, true, true, N], ["manual", "circuits", "off", true, true, false, U],
		["manual", "circuits", "off", false, true, false, N], ["manual", "circuits", "alternate", false, true, true, A],
		["manual", "circuits", "alternate", true, true, false, U], ["manual", "circuits", "alternate", false, false, true, N],
		["manual", "whole", "alternate", true, true, false, A],
		["backup_panel", "circuits", "utility", true, true, false, U], ["backup_panel", "circuits", "alternate", false, true, true, A],
		["backup_panel", "circuits", "alternate", false, true, false, N], ["backup_panel", "circuits", "alternate", false, false, true, N]]
	var bad := 0
	for r: Array in rows:
		if HouseTransfer.source_for(r[0], r[1], r[2], r[3], r[4], r[5]) != r[6]:
			bad += 1
			print("  row %s" % [r])
	_ok(bad == 0, "every truth-table row gives its source (%d wrong)" % bad)
	# every combination gives exactly one of the three sources
	var all_one := true
	for k: String in HouseTransfer.KINDS:
		for sc: String in HouseTransfer.SCOPES:
			for p: String in HouseTransfer.POSITIONS:
				for u: bool in [true, false]:
					for a: bool in [true, false]:
						for i: bool in [true, false]:
							var s := HouseTransfer.source_for(k, sc, p, u, a, i)
							if not [U, A, N].has(s):
								all_one = false
							if s == A and not a:
								all_one = false
							if s == U and not u:
								all_one = false
	_ok(all_one, "every combination gives one source, never the utility while it is down nor the alternate while not ready")
	_ok(HouseTransfer.main_open("interlock", "whole", "alternate") and not HouseTransfer.main_open("interlock", "whole", "utility"),
		"an interlock on the alternate shows the main open")
	_ok(not HouseTransfer.main_open("manual", "circuits", "alternate"), "a circuits transfer switch leaves the main closed")


# --- helpers -----------------------------------------------------------------------------------

func _spec(circuits: Array, extra: Dictionary = {}) -> Dictionary:
	var sp := {"circuits": circuits}
	sp.merge(extra, true)
	return HousePowerModel.resolve_spec(sp)


func _run(spec: Dictionary, st: Dictionary, steps: int, inp_extra: Dictionary = {}) -> Array:
	var out: Array = []
	var s := st
	for k in steps:
		var inp := {"h": float(s["h"]) + 1.0 / 60.0, "utility_up": true, "outdoor_c": 10.0, "ops": []}
		inp.merge(inp_extra, true)
		var r := HousePowerModel.step(spec, s, inp, 1.0 / 60.0)
		s = r["state"]
		out.append(r)
	return out


# --- breakers ----------------------------------------------------------------------------------

func _test_breakers() -> void:
	# 4,500 W at 240 V = 18.75 A on a 30 A 2-pole: holds
	var sp := _spec([{"id": "wh", "amps": 30.0, "poles": 2, "loads": [{"watts": 4500.0}]}])
	var st := HousePowerModel.initial_state(sp, 100.0)
	var rs := _run(sp, st, 5)
	_ok(((rs[4]["sample"] as Dictionary)["open"] as Array).is_empty(), "4,500 W at 240 V on a 30 A 2-pole holds")
	_ok(absf(float(((rs[4]["state"] as Dictionary)["brk"] as Dictionary)["wh"]["live_amps"]) - 18.75) < 0.02, "and reads 18.75 A")
	# 4,000 W at 120 V = 33.3 A on 15 A: over 2 x, trips at once
	sp = _spec([{"id": "c1", "amps": 15.0, "poles": 1, "loads": [{"watts": 4000.0}]}])
	st = HousePowerModel.initial_state(sp, 100.0)
	rs = _run(sp, st, 1)
	_ok(((rs[0]["sample"] as Dictionary)["open"] as Array).has("c1"), "4,000 W at 120 V on a 15 A breaker trips at once")
	_ok(float(((rs[0]["sample"] as Dictionary)["load_w"] as Dictionary)["c1"]) == 0.0, "and carries nothing")
	# 2,000 W at 120 V = 16.7 A on 15 A: trips on the second step
	sp = _spec([{"id": "c1", "amps": 15.0, "poles": 1, "loads": [{"watts": 2000.0}]}])
	st = HousePowerModel.initial_state(sp, 100.0)
	rs = _run(sp, st, 2)
	_ok(((rs[0]["sample"] as Dictionary)["open"] as Array).is_empty(), "2,000 W on 15 A holds on the first step")
	_ok(((rs[1]["sample"] as Dictionary)["open"] as Array).has("c1"), "and trips on the second")
	# a reset op closes it
	var st2: Dictionary = rs[1]["state"]
	var r := HousePowerModel.step(sp, st2, {"h": float(st2["h"]) + 1.0 / 60.0, "utility_up": true, "outdoor_c": 10.0,
		"ops": [{"h": float(st2["h"]) + 1.0 / 120.0, "op": "breaker", "arg": {"id": "c1", "closed": true}}]}, 1.0 / 60.0)
	_ok(float(((r["sample"] as Dictionary)["load_w"] as Dictionary)["c1"]) > 0.0, "a breaker op closes it again")
	# a breaker switched off carries nothing and is not live
	r = HousePowerModel.step(sp, HousePowerModel.initial_state(sp, 100.0), {"h": 100.0 + 1.0 / 60.0, "utility_up": true,
		"ops": [{"h": 100.0 + 1.0 / 120.0, "op": "breaker", "arg": {"id": "c1", "closed": false}}]}, 1.0 / 60.0)
	_ok(str((r["sample"] as Dictionary)["src"]) == "n", "a breaker switched off is dead")
	# the utility down: nothing is live
	sp = _spec([{"id": "c1", "amps": 15.0, "loads": [{"watts": 100.0}]}])
	rs = _run(sp, HousePowerModel.initial_state(sp, 100.0), 1, {"utility_up": false})
	_ok(str((rs[0]["sample"] as Dictionary)["src"]) == "n" and float((rs[0]["sample"] as Dictionary)["total_w"]) == 0.0,
		"with the utility down and no backup, nothing is live")


# --- generator limits ----------------------------------------------------------------------------

func _gen_spec(circuits: Array, run_w: float, surge_w: float, kind: String = "manual", scope: String = "circuits") -> Dictionary:
	return _spec(circuits, {"transfer": {"kind": kind, "scope": scope, "warmup_s": 0.0}, "alternate": "generator",
		"generator": {"run_w": run_w, "surge_w": surge_w, "start_s": 0.0}, "inlet_w": 0.0})


func _on_gen(sp: Dictionary) -> Dictionary:
	var st := HousePowerModel.initial_state(sp, 100.0)
	var h := 100.0 + 1.0 / 60.0
	var r := HousePowerModel.step(sp, st, {"h": h, "utility_up": false, "outdoor_c": 10.0,
		"ops": [{"h": h - 0.01, "op": "gen_start"}, {"h": h - 0.005, "op": "transfer", "arg": "alternate"}]}, 1.0 / 60.0)
	return r


func _test_generator_limits() -> void:
	var furnace := {"id": "f", "amps": 15.0, "backup": true, "loads": [{"watts": 600.0, "surge_x": 3.0}]}
	var fridge := {"id": "k", "amps": 15.0, "backup": true, "loads": [{"watts": 150.0, "surge_x": 1.0}]}
	var heater := {"id": "h", "amps": 20.0, "backup": true, "loads": [{"watts": 1500.0}]}
	var other := {"id": "o", "amps": 15.0, "backup": false, "loads": [{"watts": 300.0}]}
	# 2,200 W unit, 1,950 W starting (600 + 1,200 surge extra + 150) starts
	var sp := _gen_spec([furnace, fridge, other], 2200.0, 2200.0)
	var r := _on_gen(sp)
	var smp: Dictionary = r["sample"]
	_ok(str((r["state"] as Dictionary)["gen"]) == "running", "a 2,200 W unit starts the furnace and the fridge (%s)" % smp["note"])
	_ok(absf(float(smp["alt_w"]) - 750.0) < 0.1, "750 W on it running (%.1f)" % float(smp["alt_w"]))
	_ok(str(smp["src"]) == "aan", "the backup circuits are on the generator, the other is dead (utility down) (%s)" % smp["src"])
	# add 1,500 W: 2,250 W running is over 2,200 W: trips on the second step
	sp = _gen_spec([furnace, fridge, heater], 2200.0, 4000.0)
	r = _on_gen(sp)
	_ok(str((r["state"] as Dictionary)["gen"]) == "running", "2,250 W holds for one step")
	var r2 := HousePowerModel.step(sp, r["state"], {"h": 100.0 + 2.0 / 60.0, "utility_up": false, "outdoor_c": 10.0, "ops": []}, 1.0 / 60.0)
	_ok(str((r2["state"] as Dictionary)["gen"]) == "tripped", "and trips the generator on the second (%s)" % (r2["sample"] as Dictionary)["note"])
	_ok(float((r2["sample"] as Dictionary)["alt_w"]) == 0.0 and str((r2["sample"] as Dictionary)["src"]) == "nnn", "after it trips the circuits are dead")
	var r3 := HousePowerModel.step(sp, r2["state"], {"h": 100.0 + 3.0 / 60.0, "utility_up": false, "ops": [{"h": 100.0 + 2.5 / 60.0, "op": "gen_reset"}]}, 1.0 / 60.0)
	_ok(str((r3["state"] as Dictionary)["gen"]) == "running", "a reset op puts it back on")
	# a start surge over the unit's surge watts trips at once
	sp = _gen_spec([furnace, fridge], 2200.0, 1500.0)
	r = _on_gen(sp)
	_ok(str((r["state"] as Dictionary)["gen"]) == "tripped", "a start surge over the surge limit trips at once (%s)" % (r["sample"] as Dictionary)["note"])
	# manual adds the largest surge; automatic whole adds them all
	var m1 := {"id": "m1", "amps": 20.0, "backup": true, "loads": [{"watts": 500.0, "surge_x": 3.0}]}
	var m2 := {"id": "m2", "amps": 20.0, "backup": true, "loads": [{"watts": 500.0, "surge_x": 3.0}]}
	sp = _gen_spec([m1, m2], 4000.0, 2100.0)    # running 1,000 + one 1,000 extra = 2,000: holds
	r = _on_gen(sp)
	_ok(str((r["state"] as Dictionary)["gen"]) == "running", "manual: one surge at a time, 2,000 W starts on 2,100 W")
	# an automatic whole-panel transfer starts the motors together: 1,000 + 2 x 1,000 = 3,000 W > 2,100 W
	sp = _gen_spec([m1, m2], 4000.0, 2100.0, "automatic", "whole")
	var st := HousePowerModel.initial_state(sp, 100.0)
	st["u_last"] = false
	st["u_s"] = 60.0
	r = HousePowerModel.step(sp, st, {"h": 100.0 + 1.0 / 60.0, "utility_up": false, "outdoor_c": 10.0, "ops": []}, 1.0 / 60.0)
	_ok(str((r["state"] as Dictionary)["gen"]) == "tripped", "automatic whole: motors start together and trip 2,100 W (%s)" % (r["sample"] as Dictionary)["note"])
	# the lowest of generator, inlet and cord wins and is named
	sp = HousePowerModel.resolve_spec({"alternate": "generator", "generator": {"run_w": 7500.0}, "inlet_w": 7200.0, "cord_w": 0.0})
	var lim := HousePowerModel.alt_limit(sp)
	_ok(float(lim[0]) == 7200.0 and str(lim[1]) == "inlet", "the 30 A inlet (7,200 W) limits a 7,500 W generator")
	sp["cord_w"] = 4800.0
	_ok(str(HousePowerModel.alt_limit(sp)[1]) == "cord", "a thinner cord limits it below the inlet")


# --- fuel --------------------------------------------------------------------------------------

func _test_fuel() -> void:
	var g := {"run_w": 7000.0, "burn_lph": [1.136, 2.271, 3.407]}
	_ok(absf(HousePowerModel.burn_lph(g, 3500.0) * 10.0 - 22.71) < 0.001, "half load for 10 h burns 22.71 L (6 US gal)")
	_ok(absf(HousePowerModel.burn_lph(g, 600.0) - 1.330) < 0.001, "600 W on a 7,000 W unit burns 1.330 L/h (%.4f)" % HousePowerModel.burn_lph(g, 600.0))
	# burn sanity: 0.6 gal/h of gasoline at 120,214 Btu/gal is 21.1 kW of fuel for 3.5 kW out
	var fuel_kw := 0.6 * 120214.0 * HousePowerModel.BTUH_W / 1000.0
	_ok(absf(fuel_kw - 21.1) < 0.1 and absf(3.5 / fuel_kw - 0.17) < 0.01, "0.6 gal/h is 21.1 kW of fuel for 3.5 kW out, about 17 %%")
	# a running generator empties its tank and stops; gasoline refuels only when stopped
	var c := {"id": "c", "amps": 30.0, "poles": 2, "backup": true, "loads": [{"watts": 3500.0}]}
	var sp := _spec([c], {"transfer": {"kind": "interlock", "warmup_s": 0.0}, "alternate": "generator",
		"generator": {"run_w": 7000.0, "tank_l": 1.0, "start_s": 0.0}})
	var r := _on_gen(sp)
	var s: Dictionary = r["state"]
	var h := 100.0 + 1.0 / 60.0
	var ran := 0
	while str(s["gen"]) == "running" and ran < 200:
		h += 1.0 / 60.0
		r = HousePowerModel.step(sp, s, {"h": h, "utility_up": false, "outdoor_c": 10.0, "ops": []}, 1.0 / 60.0)
		s = r["state"]
		ran += 1
	_ok(str(s["gen"]) == "empty", "1 L at half load lasts about 26 minutes, then it is empty (%d min)" % ran)
	_ok(ran >= 24 and ran <= 28, "26 minutes, give or take (%d)" % ran)
	var note := HousePowerModel.apply_op(sp, s, {"op": "gen_start"})
	_ok(note != "", "an empty generator will not start")
	var run_s := HousePowerModel.initial_state(sp, 0.0)
	run_s["gen"] = "running"
	_ok(HousePowerModel.apply_op(sp, run_s, {"op": "refuel"}) != "", "gasoline is not poured into a running generator")
	_ok(HousePowerModel.apply_op(sp, s, {"op": "refuel"}) == "" and float(s["fuel_l"]) == 1.0 and str(s["gen"]) == "off",
		"a stopped one refuels and is off, ready to start")


# --- heat --------------------------------------------------------------------------------------

func _test_heat() -> void:
	var c := {"id": "f", "amps": 15.0, "backup": true, "loads": []}
	var furn := {"circuit": "f", "input_btuh": 60000.0, "efficiency": 0.8, "run_w": 600.0, "surge_x": 3.0}
	var sp := _spec([c], {"furnace": furn, "thermal": {"ua_w_k": 250.0, "tau_h": 40.0, "setpoint_c": 20.0}})
	# with power the house holds the setpoint on a cold night
	var s := HousePowerModel.initial_state(sp, 0.0)
	var t_min := 99.0
	var heating := 0
	for k in 600:
		var r := HousePowerModel.step(sp, s, {"h": float(k + 1) / 60.0, "utility_up": true, "outdoor_c": -5.0}, 1.0 / 60.0)
		s = r["state"]
		t_min = minf(t_min, float(s["temp_c"]))
		if str((r["sample"] as Dictionary)["furnace"]) == "heating":
			heating += 1
	_ok(t_min > 19.5 and float(s["temp_c"]) < 20.6, "with power the furnace holds about 20 C at -5 C (low %.2f)" % t_min)
	_ok(heating > 0 and heating < 600, "and cycles (%d of 600 minutes on)" % heating)
	# without power the house cools as exp(-t/tau) toward outside
	s = HousePowerModel.initial_state(sp, 0.0)
	var last: Dictionary = {}
	for k in 600:
		var r := HousePowerModel.step(sp, s, {"h": float(k + 1) / 60.0, "utility_up": false, "outdoor_c": -5.0}, 1.0 / 60.0)
		s = r["state"]
		last = r["sample"]
	var want := -5.0 + 25.0 * exp(-10.0 / 40.0)
	_ok(absf(float(s["temp_c"]) - want) < 0.01, "a 10 h outage at -5 C cools it to %.2f C (%.2f)" % [want, float(s["temp_c"])])
	_ok(str(last["furnace"]) == "no_power", "and the furnace says it has no power")
	# no gas: the blower may have power but there is no heat
	sp["gas"] = "none"
	var r := HousePowerModel.step(sp, HousePowerModel.initial_state(sp, 0.0, 15.0), {"h": 1.0 / 60.0, "utility_up": true, "outdoor_c": -5.0}, 1.0 / 60.0)
	_ok(str((r["sample"] as Dictionary)["furnace"]) == "no_gas" and float((r["sample"] as Dictionary)["heat_w"]) == 0.0, "with no gas there is no heat")
	# heat from the furnace is input x efficiency
	sp["gas"] = "natural_gas"
	r = HousePowerModel.step(sp, HousePowerModel.initial_state(sp, 0.0, 15.0), {"h": 1.0 / 60.0, "utility_up": true, "outdoor_c": -5.0}, 1.0 / 60.0)
	_ok(absf(float((r["sample"] as Dictionary)["heat_w"]) - 60000.0 * 0.29307107 * 0.8) < 0.5, "60,000 Btu/h at 80 %% is 14.07 kW of heat")
	_ok(absf(float((r["sample"] as Dictionary)["util_w"]) - 600.0) < 0.1, "and the blower draws 600 W from the utility")
	# the furnace on a generator: heat while the generator carries its circuit
	var gsp := _spec([c], {"furnace": furn, "transfer": {"kind": "manual", "scope": "circuits", "warmup_s": 0.0},
		"alternate": "generator", "generator": {"run_w": 2200.0, "surge_w": 2200.0, "start_s": 0.0}})
	var gst := HousePowerModel.initial_state(gsp, 0.0, 15.0)
	r = HousePowerModel.step(gsp, gst, {"h": 1.0 / 60.0, "utility_up": false, "outdoor_c": -5.0,
		"ops": [{"h": 0.001, "op": "gen_start"}, {"h": 0.002, "op": "transfer", "arg": "alternate"}]}, 1.0 / 60.0)
	_ok(str((r["sample"] as Dictionary)["furnace"]) == "heating" and absf(float((r["sample"] as Dictionary)["alt_w"]) - 600.0) < 0.1,
		"on the generator the furnace heats and the generator carries its 600 W")
	_ok(str((r["state"] as Dictionary)["gen"]) == "running", "its 1,800 W start surge fits a 2,200 W unit")


# --- automatic transfer ------------------------------------------------------------------------

func _test_automatic() -> void:
	var c := {"id": "c", "amps": 15.0, "backup": true, "loads": [{"watts": 500.0}]}
	var sp := _spec([c], {"transfer": {"kind": "automatic", "scope": "whole", "detect_s": 10.0, "warmup_s": 15.0,
		"retransfer_s": 300.0, "cooldown_s": 300.0}, "alternate": "generator", "generator": {"start_s": 6.0}})
	var s := HousePowerModel.initial_state(sp, 0.0)
	var h := 0.0
	var seq: Array = []
	for k in 3:
		h += 1.0 / 60.0
		var r := HousePowerModel.step(sp, s, {"h": h, "utility_up": false, "outdoor_c": 5.0}, 1.0 / 60.0)
		s = r["state"]
		seq.append([str(s["gen"]), str(s["pos"]), str((r["sample"] as Dictionary)["src"])])
	_ok(str(seq[0][0]) == "running" and str(seq[0][1]) == "alternate", "detected, started, warmed and transferred within the first minute (%s)" % [seq[0]])
	_ok(str(seq[0][2]) == "a", "and the circuit is on the generator")
	# the utility back: retransfer after 5 minutes, then cool down 5 more
	var steps_back := 0
	while str(s["pos"]) == "alternate" and steps_back < 20:
		h += 1.0 / 60.0
		s = HousePowerModel.step(sp, s, {"h": h, "utility_up": true, "outdoor_c": 5.0}, 1.0 / 60.0)["state"]
		steps_back += 1
	_ok(steps_back == 5 and str(s["gen"]) == "cooling", "back on the utility after 5 minutes, the generator cooling (%d, %s)" % [steps_back, s["gen"]])
	var steps_cool := 0
	while str(s["gen"]) == "cooling" and steps_cool < 20:
		h += 1.0 / 60.0
		s = HousePowerModel.step(sp, s, {"h": h, "utility_up": true, "outdoor_c": 5.0}, 1.0 / 60.0)["state"]
		steps_cool += 1
	_ok(str(s["gen"]) == "off" and steps_cool == 5, "and off 5 minutes later (%d)" % steps_cool)
	# a manual switch stays on the alternate when the utility comes back
	var msp := _spec([c], {"transfer": {"kind": "manual", "scope": "whole", "warmup_s": 0.0}, "alternate": "generator", "generator": {"start_s": 0.0}})
	var r := _on_gen(msp)
	var ms: Dictionary = r["state"]
	for k in 10:
		ms = HousePowerModel.step(msp, ms, {"h": 100.0 + float(k + 2) / 60.0, "utility_up": true, "outdoor_c": 5.0}, 1.0 / 60.0)["state"]
	_ok(str(ms["pos"]) == "alternate", "after a manual transfer the utility coming back changes nothing")


# --- battery -----------------------------------------------------------------------------------

func _test_battery() -> void:
	var c := {"id": "c", "amps": 15.0, "backup": true, "loads": [{"watts": 900.0}]}
	var o := {"id": "o", "amps": 15.0, "backup": false, "loads": [{"watts": 500.0}]}
	var sp := _spec([c, o], {"transfer": {"kind": "backup_panel", "scope": "circuits", "retransfer_s": 60.0},
		"alternate": "battery", "battery": {"kwh": 1.0, "floor": 0.1, "inverter_w": 5000.0, "surge_w": 10000.0,
		"idle_w": 0.0, "charge_w": 600.0}})
	var s := HousePowerModel.initial_state(sp, 0.0)
	var r := HousePowerModel.step(sp, s, {"h": 1.0 / 60.0, "utility_up": false, "outdoor_c": 5.0}, 1.0 / 60.0)
	_ok(str((r["sample"] as Dictionary)["src"]) == "an", "on a battery the backup circuit runs, the rest is dead (%s)" % (r["sample"] as Dictionary)["src"])
	s = r["state"]
	var mins := 1
	while str(s["bat"]) != "empty" and mins < 200:
		mins += 1
		s = HousePowerModel.step(sp, s, {"h": float(mins) / 60.0, "utility_up": false, "outdoor_c": 5.0}, 1.0 / 60.0)["state"]
	_ok(mins == 57, "0.9 kWh above the floor at 900 W, 95 %% out, lasts 57 minutes (%d)" % mins)
	for k in 3:
		mins += 1
		r = HousePowerModel.step(sp, s, {"h": float(mins) / 60.0, "utility_up": true, "outdoor_c": 5.0}, 1.0 / 60.0)
		s = r["state"]
	_ok(str(s["bat"]) == "charging" and str(s["pos"]) == "utility", "the utility back: the panel returns and the battery charges")


## Runs a battery house with one always-on load until the battery is empty: the hours it lasted.
func _battery_run(load_w: float, idle_w: float, use: String = "always") -> float:
	var ld := {"watts": load_w}
	if use == "duty":
		ld = {"watts": 600.0, "use": "duty", "duty": load_w / 600.0}
	var c := {"id": "c", "amps": 15.0, "backup": true, "loads": [ld]}
	var sp := _spec([c], {"transfer": {"kind": "backup_panel", "scope": "circuits"}, "alternate": "battery",
		"battery": {"kwh": 10.0, "floor": 0.1, "inverter_w": 5000.0, "surge_w": 10000.0, "idle_w": idle_w, "charge_w": 0.0}})
	var s := HousePowerModel.initial_state(sp, 0.0)
	var mins := 0
	while str(s["bat"]) != "empty" and mins < 60 * 60:
		mins += 1
		s = HousePowerModel.step(sp, s, {"h": float(mins) / 60.0, "utility_up": false, "outdoor_c": 5.0}, 1.0 / 60.0)["state"]
	return float(mins) / 60.0


func _test_battery_hours() -> void:
	var a := _battery_run(300.0, 0.0)
	_ok(absf(a - 28.5) < 0.05, "10 kWh, 10 %% floor, 95 %% out, 300 W: 9 x 0.95 / 0.3 = 28.5 h (%.2f)" % a)
	var b := _battery_run(300.0, 30.0)
	_ok(absf(b - 25.9) < 0.05, "with 30 W idle: 25.9 h (%.2f)" % b)
	var f := _battery_run(267.0, 30.0, "duty")
	_ok(absf(f - 28.8) < 0.05, "a furnace averaging 267 W plus 30 W idle: 28.8 h (%.2f)" % f)


## The automatic switch carries only the part of the first minute after the generator is ready, and a
## short outage does not leave it running.
func _test_auto_share() -> void:
	var c := {"id": "c", "amps": 15.0, "backup": true, "loads": [{"watts": 600.0}]}
	var sp := _spec([c], {"transfer": {"kind": "automatic", "scope": "whole", "detect_s": 10.0, "warmup_s": 15.0,
		"retransfer_s": 300.0, "cooldown_s": 300.0}, "alternate": "generator", "generator": {"start_s": 0.0}})
	var s := HousePowerModel.initial_state(sp, 0.0)
	var r := HousePowerModel.step(sp, s, {"h": 1.0 / 60.0, "utility_up": false, "outdoor_c": 5.0}, 1.0 / 60.0)
	var smp: Dictionary = r["sample"]
	_ok(absf(float(smp["alt_s"]) - 35.0) < 0.01, "10 s to notice + 15 s to warm: that minute is powered 35 of 60 s (%.1f)" % float(smp["alt_s"]))
	_ok(absf(float(smp["alt_w"]) - 600.0 * 35.0 / 60.0) < 0.1, "and carries 35/60 of its energy (%.0f W)" % float(smp["alt_w"]))
	s = r["state"]
	r = HousePowerModel.step(sp, s, {"h": 2.0 / 60.0, "utility_up": false, "outdoor_c": 5.0}, 1.0 / 60.0)
	_ok(absf(float((r["sample"] as Dictionary)["alt_s"]) - 60.0) < 0.01, "the next minute all of it")
	s = r["state"]
	# the utility back after two minutes: back in 5, cool 5, then off for good
	var h := 2.0 / 60.0
	for k in 60:
		h += 1.0 / 60.0
		s = HousePowerModel.step(sp, s, {"h": h, "utility_up": true, "outdoor_c": 5.0}, 1.0 / 60.0)["state"]
	_ok(str(s["gen"]) == "off" and str(s["pos"]) == "utility", "a two-minute outage does not leave the generator running (%s, %s)" % [s["gen"], s["pos"]])
	# the utility back during the warm-up: no transfer; cool down and stop
	var sp2 := _spec([c], {"transfer": {"kind": "automatic", "scope": "whole", "detect_s": 10.0, "warmup_s": 120.0,
		"retransfer_s": 300.0, "cooldown_s": 60.0}, "alternate": "generator", "generator": {"start_s": 0.0}})
	var s2 := HousePowerModel.initial_state(sp2, 0.0)
	s2 = HousePowerModel.step(sp2, s2, {"h": 1.0 / 60.0, "utility_up": false, "outdoor_c": 5.0}, 1.0 / 60.0)["state"]
	var started := str(s2["gen"])
	var moved := false
	var h2 := 1.0 / 60.0
	for k in 5:
		h2 += 1.0 / 60.0
		s2 = HousePowerModel.step(sp2, s2, {"h": h2, "utility_up": true, "outdoor_c": 5.0}, 1.0 / 60.0)["state"]
		moved = moved or str(s2["pos"]) == "alternate"
	_ok(started == "running" and not moved and str(s2["gen"]) == "off", "the utility back in the warm-up: no transfer, cooled and stopped (%s -> %s)" % [started, s2["gen"]])


# --- the timeline ------------------------------------------------------------------------------

func _tl_spec() -> Dictionary:
	var c1 := {"id": "f", "amps": 15.0, "backup": true, "loads": []}
	var c2 := {"id": "k", "amps": 15.0, "backup": true, "loads": [{"watts": 150.0, "use": "duty", "duty": 0.4}]}
	var c3 := {"id": "l", "amps": 15.0, "backup": false, "loads": [{"watts": 200.0, "use": "hours", "hours": [18.0, 23.0]}]}
	return {"circuits": [c1, c2, c3], "transfer": {"kind": "manual", "scope": "circuits"}, "alternate": "generator",
		"furnace": {"circuit": "f", "input_btuh": 60000.0, "efficiency": 0.8, "run_w": 600.0, "surge_x": 3.0}}


func _tl() -> HousePowerTimeline:
	var tl := HousePowerTimeline.new(_tl_spec(), 1000.0)
	tl.outdoor_fn = func(h: float) -> float: return -2.0 + 4.0 * sin(h * TAU / 24.0)
	tl.outages = [{"from_h": 1003.0, "to_h": 1009.0}]
	tl.ops = [{"h": 1003.5, "op": "gen_start"}, {"h": 1003.52, "op": "transfer", "arg": "alternate"},
		{"h": 1009.5, "op": "transfer", "arg": "utility"}, {"h": 1009.51, "op": "gen_stop"}]
	return tl


func _test_timeline() -> void:
	var a := _tl()
	_ok(a.fill_forward_chunk(1012.0, 0), "one long fill reaches its target")
	_ok(a.count() == 720, "12 h is 720 samples (%d)" % a.count())
	var b := _tl()
	var tries := 0
	while not b.fill_forward_chunk(1012.0, 200) and tries < 100000:
		tries += 1
	_ok(a.digest() == b.digest(), "many small chunks give the same samples as one long fill")
	var c := _tl()
	c.fill_forward_chunk(1008.0, 0)
	c.invalidate_from(1004.2)
	c.fill_forward_chunk(1012.0, 0)
	_ok(c.digest() == a.digest(), "scrubbing back and filling forward again gives the same samples")
	var mid := a.sample_at(1006.0)
	_ok(not bool(mid["u"]) and str(mid["pos"]) == "alternate" and str(mid["gen"]) == "running", "mid-outage: utility down, on the generator (%s)" % [mid])
	_ok(str(mid["src"]).begins_with("aa") and str(mid["src"]).ends_with("n"), "the backup circuits live, the other dead (%s)" % mid["src"])
	var during := a.sample_at(1003.25)
	_ok(str(during["src"]) == "nnn", "before the generator is started everything is dead")
	var after := a.sample_at(1011.0)
	_ok(bool(after["u"]) and str(after["pos"]) == "utility" and str(after["gen"]) == "off", "after: back on the utility, the generator off")
	_ok(float(after["fuel_l"]) < 25.0, "fuel was used (%.2f L left)" % float(after["fuel_l"]))
	_ok(a.sample_at(999.0).is_empty() and a.sample_at(1013.0).is_empty(), "nothing outside what is filled")
	# an op in the past drops later ops and samples
	var d := _tl()
	d.fill_forward_chunk(1012.0, 0)
	d.add_op({"h": 1005.0, "op": "gen_stop"})
	_ok(d.ops.size() == 3 and float((d.ops.back() as Dictionary)["h"]) == 1005.0, "an op at 1005 h drops the two after it (%d ops)" % d.ops.size())
	_ok(d.end_h() <= 1005.0 + 1e-6, "and cuts the samples after it (to %.3f)" % d.end_h())
	d.fill_forward_chunk(1012.0, 0)
	_ok(str(d.sample_at(1006.0)["src"]) == "nnn", "the generator stopped at 1005 h: dead after it")
	_ok(str(d.sample_at(1004.5)["src"]).begins_with("aa"), "and live before it, as before")
	# outages changed: refill from where they changed
	var e := _tl()
	e.fill_forward_chunk(1012.0, 0)
	e.set_outages([{"from_h": 1003.0, "to_h": 1007.0}])
	_ok(e.end_h() <= 1007.0 + 1e-6, "a changed outage cuts the timeline from its first change")
	e.fill_forward_chunk(1012.0, 0)
	_ok(bool(e.sample_at(1008.0)["u"]), "and the utility is back at 1008 h")
	# live_circuits names circuits by id
	var lc := a.live_circuits(mid)
	_ok(str(lc.get("f", "")) == "alternate" and not lc.has("l"), "live_circuits maps ids to their source (%s)" % [lc])
	# folding past 14 days keeps the newest samples
	var f := HousePowerTimeline.new({"circuits": [{"id": "c", "amps": 15.0, "loads": [{"watts": 100.0}]}]}, 0.0)
	f.fill_forward_chunk(15.0 * 24.0, 0)
	_ok(f.count() <= HousePowerTimeline.MAX_SAMPLES and f.end_h() >= 15.0 * 24.0 - 1e-6, "past 14 days the oldest day is folded (%d samples)" % f.count())
	_ok(not f.sample_at(15.0 * 24.0 - 0.5).is_empty() and f.sample_at(0.5).is_empty(), "the newest stay, the oldest are gone")


func _test_speed() -> void:
	var cs: Array = []
	for k in 24:
		cs.append({"id": "c%d" % k, "amps": 20.0 if k % 3 == 0 else 15.0, "poles": 2 if k % 7 == 0 else 1, "backup": k < 6,
			"loads": [{"watts": 120.0 + 10.0 * k, "use": "duty", "duty": 0.5}, {"watts": 60.0, "use": "hours", "hours": [7.0, 22.0]}]})
	var sp := {"circuits": cs, "transfer": {"kind": "manual", "scope": "circuits"}, "alternate": "generator",
		"furnace": {"circuit": "c0", "input_btuh": 60000.0, "efficiency": 0.8, "run_w": 600.0, "surge_x": 3.0}}
	var tl := HousePowerTimeline.new(sp, 0.0)
	tl.outdoor_fn = func(_h: float) -> float: return 0.0
	var t0 := Time.get_ticks_usec()
	tl.fill_forward_chunk(24.0, 0)
	var per := float(Time.get_ticks_usec() - t0) / 1440.0 / 1000.0
	print("  house_power: %.4f ms per simulated minute for a 24-circuit house" % per)
	_ok(per < 0.25, "a 24-circuit house steps fast (%.4f ms a minute; target 0.1)" % per)
