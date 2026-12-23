extends SceneTree
## F-061 P8: the outage test and the electrician sheet, offline.
##   Godot --headless --path . --script core/house/house_outage_test_selftest.gd

const EXPECTED_CHECKS := 41

var _n := 0
var _fails := 0


func _ok(c: bool, what: String) -> void:
	_n += 1
	if not c:
		_fails += 1
		print("FAIL: " + what)


func _initialize() -> void:
	_test_cooling_by_hand()
	_test_generator_holds()
	_test_battery_and_shed()
	_test_order_free()
	_test_refuel_modes()
	_test_cancel()
	_test_coldest_week()
	_test_sheet()
	print("house_outage_test_selftest: %d passed, %d failed" % [_n - _fails, _fails])
	if _n != EXPECTED_CHECKS:
		print("FAIL: expected %d checks, ran %d" % [EXPECTED_CHECKS, _n])
		_fails += 1
	quit(1 if _fails > 0 else 0)


func _flat(c: float, n: int = HouseOutageTest.WEEK_H + 1) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	for i in n:
		a.append(c)
	return a


func _house(extra: Dictionary = {}) -> Dictionary:
	var sp := {"circuits": [
		{"id": "furn", "amps": 15.0, "poles": 1, "backup": true, "loads": []},
		{"id": "fridge", "amps": 20.0, "poles": 1, "backup": true, "loads": [{"watts": 150.0, "surge_x": 4.0}]},
		{"id": "kitchen", "amps": 20.0, "poles": 1, "loads": [{"watts": 300.0}]},
		{"id": "dryer", "amps": 30.0, "poles": 2, "loads": [{"watts": 5000.0}]}],
		"furnace": {"circuit": "furn", "input_btuh": 60000.0, "efficiency": 0.8, "run_w": 600.0, "surge_x": 3.0},
		"thermal": {"ua_w_k": 250.0, "tau_h": 40.0, "setpoint_c": 20.0, "gain_w": 0.0, "source": "estimate"},
		"gas": "natural_gas"}
	sp.merge(extra, true)
	return sp


func _choice(choices: Array, id: String) -> Dictionary:
	for c: Dictionary in choices:
		if str(c["id"]) == id:
			return c
	return {}


func _test_cooling_by_hand() -> void:
	# constant -5 C, nothing, the outage from the first minute: 20 C after 8 h is
	# -5 + 25 exp(-8 / 40) = 15.47 C
	var ch := _choice(HouseOutageTest.choices_for(_house()), "none")
	var r := HouseOutageTest.run(ch, {"out_c": _flat(-5.0), "hours": 8.0, "outage_from_h": 0.0, "outage_h": 8.0})
	var want := -5.0 + 25.0 * exp(-8.0 / 40.0)
	_ok(absf(float(r["min_c"]) - want) < 0.02, "no backup: 20 C falls to %.2f C after 8 h (got %.2f)" % [want, float(r["min_c"])])
	_ok(absf(float(r["no_heat_h"]) - 8.0) < 0.05, "and has no heat the whole 8 h")
	var mr: Array = r["min_range"]
	_ok(float(mr[0]) < float(mr[1]) and float(mr[1]) < float(mr[2]), "an estimated tau gives a range lo < mid < hi")
	_ok(absf(float(mr[1]) - want) < 0.05, "the range's middle is the run's own")
	# a measured tau gives no range
	var ch2 := _choice(HouseOutageTest.choices_for(_house({"thermal": {"ua_w_k": 250.0, "tau_h": 40.0, "setpoint_c": 20.0, "source": "test"}})), "none")
	var r2 := HouseOutageTest.run(ch2, {"out_c": _flat(-5.0), "hours": 8.0, "outage_from_h": 0.0, "outage_h": 8.0})
	var mr2: Array = r2["min_range"]
	_ok(is_equal_approx(float(mr2[0]), float(mr2[2])), "a measured tau: no range")
	_ok((r["stayed_on"] as Array).is_empty(), "nothing stays on with no backup")


func _test_generator_holds() -> void:
	# a generator that never runs dry (refuelled when low) holds the setpoint band
	var cs := HouseOutageTest.choices_for(_house())
	var ch := _choice(cs, "generator")
	_ok(bool(ch["sample"]), "a house with no generator gets the sample one, marked")
	var r := HouseOutageTest.run(ch, {"out_c": _flat(-5.0), "hours": 48.0, "outage_from_h": 6.0, "outage_h": 36.0})
	_ok(float(r["min_c"]) > 20.0 - HousePowerModel.BAND_C - 1.0, "a generator that never runs dry keeps it near the setpoint (%.2f C)" % float(r["min_c"]))
	_ok(float(r["below15_h"]) == 0.0, "never below 15 C on the generator")
	_ok(float(r["fuel_l"]) > 1.0, "it burned fuel (%.1f L)" % float(r["fuel_l"]))
	_ok(int(r["refuels"]) >= 1, "and was refuelled (%d)" % int(r["refuels"]))
	_ok(absf(float(r["fuel_gal"]) * HouseOutageTest.L_PER_GAL - float(r["fuel_l"])) < 1e-6, "litres and gallons agree")
	_ok((r["stayed_on"] as Array).has("furn") and (r["stayed_on"] as Array).has("fridge"), "the backed circuits stayed on")
	_ok((r["lost"] as Array).has("dryer"), "the circuits switched off were lost")
	_ok(float(r["no_heat_h"]) <= HouseOutageTest.REACT_H + HouseOutageTest.REFUEL_STOP_H + 0.05, "without heat only while it is hooked up or refuelled")
	_ok(str(r["behaviour"]).contains("15 min"), "the person's part is said in words")


func _test_battery_and_shed() -> void:
	var cs := HouseOutageTest.choices_for(_house())
	var ch := _choice(cs, "battery")
	var r := HouseOutageTest.run(ch, {"out_c": _flat(-5.0), "hours": 96.0, "outage_from_h": 6.0, "outage_h": 72.0})
	_ok(float(r["min_soc_kwh"]) >= 0.0, "a battery reports its lowest charge")
	_ok(float(r["battery_empty_at_h"]) > 6.0, "a 10 kWh battery runs down in a 72 h outage (at %.1f h)" % float(r["battery_empty_at_h"]))
	_ok(str(r["limits"]).contains("ran down"), "and says so")
	_ok(float(r["fuel_l"]) == 0.0, "a battery burns no fuel")
	# no circuit marked: the battery carries the furnace's
	var sp := _house()
	for c: Dictionary in sp["circuits"]:
		c["backup"] = false
	var b2 := _choice(HouseOutageTest.choices_for(sp), "battery")
	var furn_backed := false
	for c: Dictionary in (b2["spec"] as Dictionary)["circuits"]:
		if str(c["id"]) == "furn":
			furn_backed = bool(c.get("backup", false))
	_ok(furn_backed, "with none marked the battery carries the furnace's circuit")


func _test_order_free() -> void:
	var cs := HouseOutageTest.choices_for(_house())
	var opts := {"out_c": HouseOutageTest.estimate_week(), "hours": 72.0, "outage_from_h": 12.0, "outage_h": 48.0}
	var a := HouseOutageTest.run_all(cs, opts)
	var rev := cs.duplicate()
	rev.reverse()
	var b := HouseOutageTest.run_all(rev, opts)
	b.reverse()
	var c := HouseOutageTest.run_all(cs, opts)
	_ok(HouseOutageTest.digest(a) == HouseOutageTest.digest(b), "three runs in any order give the same results (reversed)")
	_ok(HouseOutageTest.digest(a) == HouseOutageTest.digest(c), "and run again")
	# the spec handed in is never changed
	var before := JSON.stringify(cs[1]["spec"])
	HouseOutageTest.run(cs[1], opts)
	_ok(JSON.stringify(cs[1]["spec"]) == before, "a run leaves the choice's spec as it was")
	_ok(a.size() == 3, "three choices: nothing, a generator, a battery")


func _test_refuel_modes() -> void:
	var ch := _choice(HouseOutageTest.choices_for(_house()), "generator")
	var opts := {"out_c": _flat(-5.0), "hours": 60.0, "outage_from_h": 2.0, "outage_h": 56.0, "refuel": "none"}
	var r := HouseOutageTest.run(ch, opts)
	_ok(float(r["dry_at_h"]) > 2.0, "with nobody to refuel the generator runs dry (%.1f h)" % float(r["dry_at_h"]))
	_ok(int(r["refuels"]) == 0, "and no refuels counted")
	_ok(str(r["limits"]).contains("ran dry"), "the limit says it ran dry")
	opts["refuel"] = "every"
	opts["refuel_every_h"] = 6.0
	var r2 := HouseOutageTest.run(ch, opts)
	_ok(int(r2["refuels"]) >= 6, "refuelling every 6 h refuels about that often (%d)" % int(r2["refuels"]))


func _test_cancel() -> void:
	var job := HouseOutageTest.Job.new()
	job.cancelled = true
	var out := HouseOutageTest.run_all(HouseOutageTest.choices_for(_house()), {"out_c": _flat(0.0)}, job)
	_ok(out.size() == 1 and bool(out[0]["cancelled"]), "a cancelled job stops after the first look")
	var j2 := HouseOutageTest.Job.new()
	HouseOutageTest.run_all(HouseOutageTest.choices_for(_house()), {"out_c": _flat(0.0), "hours": 4.0}, j2)
	_ok(j2.finished and is_equal_approx(j2.fraction(), 1.0), "a finished job reads 100 %")


func _test_coldest_week() -> void:
	var year := PackedFloat32Array()
	for h in 8760:
		year.append(10.0 if h < 24 * 40 or h >= 24 * 47 else -12.0)
	var w := HouseOutageTest.coldest_week(year)
	_ok(int(w.get("doy0", -1)) == 40, "the coldest week starts on day 40")
	_ok((w["out_c"] as PackedFloat32Array).size() == HouseOutageTest.WEEK_H + 1 and is_equal_approx(float((w["out_c"] as PackedFloat32Array)[3]), -12.0),
		"and carries its hours")
	_ok(HouseOutageTest.coldest_week(PackedFloat32Array()).is_empty(), "no weather: no week")


func _test_sheet() -> void:
	var sp := _house({"generator": {"run_w": 7000.0}})
	var cs := HouseOutageTest.choices_for(sp)
	var res := HouseOutageTest.run_all(cs, {"out_c": _flat(-5.0), "hours": 24.0, "outage_from_h": 2.0, "outage_h": 20.0})
	var svc := HouseBackupParts.defaults()
	(svc["generator"] as Dictionary)["source"] = "sample"
	# a fake place is handed in among the keys; it must not come out
	var input := {"svc": svc, "spec": sp,
		"rows": [{"space": 1, "poles": 1, "amps": 15.0, "label": "Furnace", "circuit": "furn", "backup": true},
			{"space": 3, "poles": 1, "amps": 20.0, "label": "Fridge", "circuit": "fridge", "backup": true},
			{"space": 2, "poles": 2, "amps": 30.0, "label": "Dryer", "circuit": "dryer"}],
		"rows_src": "sample", "checks": [{"level": "warn", "text": "The cord is short.", "why": "It must reach.", "src": "CDC"}],
		"distances": [{"what": "Generator to the nearest window", "m": 7.0}], "results": res,
		"test": {"week": "cold week", "outage_h": 20.0},
		"address": "1234 Made Up Road, Faketown", "lat": 48.4321, "lon": -122.1234, "world_name": "Faketown house"}
	var out := HouseBackupSheet.build(input)
	var md := str(out["markdown"])
	var ht := str(out["html"])
	for bad: String in ["1234 Made Up Road", "Faketown", "48.4321", "-122.1234"]:
		_ok(not md.contains(bad) and not ht.contains(bad), "the sheet never shows '%s'" % bad)
	_ok(md.contains("(sample)") and md.contains("(estimate)"), "numbers carry their source")
	_ok(md.contains("Ask your electrician") and md.contains("permit") and md.contains("check the edition in force"),
		"the electrician's questions, the code by topic and its edition")
	_ok(ht.begins_with("<!DOCTYPE html>") and ht.contains("<table>") and ht.contains("<b>"), "the HTML has its tables and bold")
