extends SceneTree

## OutageEvent (F-061 P6), offline:
##   Godot --headless --path . --script core/weather/outage_event_selftest.gd

const EXPECTED_CHECKS := 26
var _n := 0
var _fails := 0


func _ok(c: bool, what: String) -> void:
	_n += 1
	if not c:
		_fails += 1
		print("  FAIL: ", what)


func _initialize() -> void:
	_test_clean()
	_test_down_at()
	_test_merged()
	_test_edited()
	_test_house_timeline()
	if _n != EXPECTED_CHECKS:
		_fails += 1
		print("  FAIL: ran %d checks, expected %d" % [_n, EXPECTED_CHECKS])
	print("OUTAGE EVENT SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _n, _fails])
	quit(1 if _fails > 0 else 0)


func _test_clean() -> void:
	var e := OutageEvent.clean({"from_h": 100.0, "to_h": 104.0})
	_ok(not e.is_empty() and str(e["id"]) != "", "a cut gets an id")
	_ok(str(e["label"]) == "Power cut" and str(e["source"]) == "player", "and a name and its source")
	_ok(OutageEvent.clean({"from_h": 100.0, "to_h": 100.0}).is_empty(), "no length: refused")
	_ok(OutageEvent.clean({"from_h": 100.0, "to_h": 90.0}).is_empty(), "ends before it starts: refused")
	_ok(OutageEvent.clean({"from_h": NAN, "to_h": 4.0}).is_empty(), "not a number: refused")
	_ok(OutageEvent.clean("nope").is_empty(), "not a record: refused")
	var long := OutageEvent.clean({"from_h": 0.0, "to_h": 1.0e5})
	_ok(absf(float(long["to_h"]) - OutageEvent.MAX_H) < 1e-6, "capped at a month")
	var m := OutageEvent.make(50.0, 2.0, "Storm night")
	_ok(float(m["to_h"]) == 52.0 and str(m["label"]) == "Storm night", "make: from the hour, for the length, named")
	var lst: Array = []
	for i in 40:
		lst.append({"from_h": float(i) * 10.0, "to_h": float(i) * 10.0 + 1.0})
	_ok(OutageEvent.clean_list(lst).size() == OutageEvent.MAX, "a list keeps at most MAX")
	var shuffled := OutageEvent.clean_list([{"from_h": 30.0, "to_h": 31.0}, {"from_h": 10.0, "to_h": 11.0}])
	_ok(float(shuffled[0]["from_h"]) == 10.0, "a list is sorted by start")


func _test_down_at() -> void:
	var l := [OutageEvent.make(10.0, 4.0)]
	_ok(not OutageEvent.down_at(l, 10.0 - 1.0 / 60.0), "up the minute before")
	_ok(OutageEvent.down_at(l, 10.0), "down at the start minute")
	_ok(OutageEvent.down_at(l, 14.0 - 1.0 / 60.0), "down the last minute")
	_ok(not OutageEvent.down_at(l, 14.0), "up at the end minute")
	_ok(not OutageEvent.down_at([], 12.0), "no cuts: up")


func _test_merged() -> void:
	var j := OutageEvent.merged([{"from_h": 12.0, "to_h": 16.0}, {"from_h": 10.0, "to_h": 14.0}])
	_ok(j.size() == 1 and float(j[0]["from_h"]) == 10.0 and float(j[0]["to_h"]) == 16.0, "10-14 and 12-16 give 10-16")
	var t := OutageEvent.merged([{"from_h": 1.0, "to_h": 2.0}, {"from_h": 2.0, "to_h": 3.0}, {"from_h": 5.0, "to_h": 6.0}])
	_ok(t.size() == 2 and float(t[0]["to_h"]) == 3.0, "touching cuts join, apart ones do not")
	var l := [OutageEvent.make(10.0, 4.0), OutageEvent.make(12.0, 4.0)]
	_ok(OutageEvent.down_at(l, 15.0) and not OutageEvent.down_at(l, 16.0), "overlapping records: down to the later end")


func _test_edited() -> void:
	var a := OutageEvent.make(10.0, 4.0)
	var b := OutageEvent.make(30.0, 1.0)
	var l := OutageEvent.edited([a, b], str(a["id"]), {"hours": 12.0})
	var a2: Dictionary = l[0]
	_ok(float(a2["to_h"]) == 22.0 and float(a2["from_h"]) == 10.0, "a new length keeps the start")
	l = OutageEvent.edited(l, str(a["id"]), {"label": "Ice storm"})
	_ok(str((l[0] as Dictionary)["label"]) == "Ice storm" and str((l[0] as Dictionary)["id"]) == str(a["id"]), "a new name keeps the id")
	l = OutageEvent.edited(l, str(a["id"]), {"from_h": 40.0})
	_ok(float((l[-1] as Dictionary)["from_h"]) == 40.0 and float((l[-1] as Dictionary)["to_h"]) == 52.0, "a move keeps the length")
	_ok(l.size() == 2, "nothing else changed")
	_ok(OutageEvent.words(a).begins_with("Power cut, "), "words: the name and the length")


## The house reads the same rule: its timeline is down from the start minute to the end minute.
func _test_house_timeline() -> void:
	var spec := HousePowerModel.resolve_spec({"circuits": [{"id": "c1", "amps": 15.0, "volts": 120.0,
		"loads": [{"id": "l1", "w": 100.0}]}]})
	var tl := HousePowerTimeline.new(spec, 1000.0)
	tl.outdoor_fn = func(_h: float) -> float: return 10.0
	tl.set_outages(OutageEvent.merged([OutageEvent.make(1002.0, 2.0)]))
	tl.fill_forward_chunk(1005.0, 20_000_000)
	_ok(bool(tl.sample_at(1002.0 - 1.0 / 60.0).get("u", true)), "the house: up the minute before")
	_ok(not bool(tl.sample_at(1002.0).get("u", true)), "the house: down at the start minute")
	_ok(bool(tl.sample_at(1004.0).get("u", false)), "the house: up at the end minute")
