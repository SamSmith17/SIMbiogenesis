extends SceneTree

## Village charter, prices, ledger, agenda and chronicle (F-056 Year One).
## Offline: Godot.exe --headless --path . --script core/village/village_selftest.gd

const EXPECTED_CHECKS := 70

var _n := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	_n += 1
	if not cond:
		_fail += 1
		print("FAIL ", what)


func _initialize() -> void:
	_test_charter()
	_test_forecast()
	_test_prices()
	_test_ledger()
	_test_agenda()
	_test_chronicle()
	_test_save_and_say()
	if _n != EXPECTED_CHECKS:
		print("FAIL check count %d, expected %d" % [_n, EXPECTED_CHECKS])
		_fail += 1
	print("village_selftest: %d checks, %d failed -> %s" % [_n, _fail, "PASS" if _fail == 0 else "FAILED"])
	quit(0 if _fail == 0 else 1)


func _charter() -> Dictionary:
	return VillageCharter.resolve({
		"name": "Test", "budget": {"start_usd": 50000, "dues_usd_person_month": 300, "fixed_usd_month": 400},
		"goals": [
			{"id": "food", "metric": "food_from_site_pct", "target": 50, "by_day": 120},
			{"id": "water", "metric": "truck_water_m3", "target": 0, "by_day": 365, "mode": "always"},
			{"id": "bad", "metric": "no_such_metric", "target": 1},
		],
		"events": [{"day": 10, "kind": "grant", "usd": 5000, "label": "Seed grant"},
			{"day": 3, "kind": "warp", "label": "junk"}],
		"crews": 2,
	})


func _test_charter() -> void:
	var c := _charter()
	_ok((c["goals"] as Array).size() == 2, "unknown metric dropped")
	_ok((c["events"] as Array).size() == 1, "unknown event kind dropped")
	_ok(str((c["goals"] as Array)[0]["cmp"]) == ">=", "cmp from the metric")
	_ok(str((c["goals"] as Array)[1]["mode"]) == "always", "always mode kept")
	var g: Dictionary = (c["goals"] as Array)[0]
	_ok(VillageCharter.satisfies(g, 50.0) and not VillageCharter.satisfies(g, 49.0), "satisfies >=")
	var w: Dictionary = (c["goals"] as Array)[1]
	_ok(VillageCharter.satisfies(w, 0.0) and not VillageCharter.satisfies(w, 1.0), "satisfies <=")
	var hist: Array = []
	for d in 40:
		hist.append([d, float(d)])
	var ev := VillageCharter.evaluate(g, hist, 39)
	_ok(str(ev["state"]) == "on_track", "rising 1 %%/day reaches 50 %% by day 120: on track (%s)" % str(ev["state"]))
	hist.append([40, 55.0])
	ev = VillageCharter.evaluate(g, hist, 40)
	_ok(str(ev["state"]) == "met" and int(ev["met_day"]) == 40, "met on the day it crossed")
	var flat: Array = [[0, 5.0], [1, 5.0], [2, 5.0], [3, 5.0]]
	ev = VillageCharter.evaluate(g, flat, 3)
	_ok(str(ev["state"]) == "behind", "flat at 5 %: behind")
	_ok(VillageCharter.urgency(g, ev, 3) > 0.0, "behind has urgency")
	ev = VillageCharter.evaluate(g, flat, 130)
	_ok(str(ev["state"]) == "missed", "past the date: missed")
	_ok(VillageCharter.urgency(g, ev, 130) > 0.0, "a missed goal still pulls the council")
	var spike: Array = [[0, 0.0], [10, 60.0], [20, 5.0], [30, 2.0]]
	ev = VillageCharter.evaluate(g, spike, 30)
	_ok(str(ev["state"]) == "slipped" and not bool(ev["met"]), "reached once and fallen well below: slipped, not met")
	_ok(VillageCharter.urgency(g, ev, 30) > 0.0, "a slipped goal pulls the council")
	var wh: Array = [[0, 0.0], [1, 0.0], [2, 15.0]]
	ev = VillageCharter.evaluate(w, wh, 2)
	_ok(str(ev["state"]) == "failed", "an always goal broken stays broken")
	_ok(VillageCharter.urgency(w, ev, 2) == 0.0, "a broken goal has no urgency")
	_ok(VillageCharter.fmt("truck_water_m3", 1.25) == "1.2 m³" or VillageCharter.fmt("truck_water_m3", 1.25) == "1.3 m³", "fmt m³")


func _test_forecast() -> void:
	var h: Array = []
	for d in 10:
		h.append([d, 2.0 * d + 1.0])
	_ok(absf(VillageCharter.forecast(h, 50) - 101.0) < 1e-6, "line forecast exact")
	_ok(absf(VillageCharter.forecast([[0, 7.0]], 99) - 7.0) < 1e-9, "one point: flat")
	_ok(is_nan(VillageCharter.forecast([], 5)), "no data: NAN")


func _test_prices() -> void:
	var a := VillagePrices.price_of({"usd": 123.0})
	_ok(float(a["usd"]) == 123.0 and str(a["source"]) == VillagePrices.SOURCE_PROJECT, "project price wins")
	var b := VillagePrices.price_of({"price_key": "greenhouse_dome"})
	_ok(float(b["usd"]) > 10000.0 and int(b["lead_days"]) > 0, "table price for a dome")
	var c := VillagePrices.price_of({}, 900.0)
	_ok(float(c["usd"]) == 900.0 and str(c["source"]) == VillagePrices.SOURCE_PRESET, "preset cost next")
	var d := VillagePrices.price_of({})
	_ok(str(d["source"]) == VillagePrices.SOURCE_ESTIMATE, "flat estimate last")
	var e := VillagePrices.restock("water_truck_m3", 15.0)
	_ok(float(e["usd"]) > 300.0 and float(e["usd"]) < 1000.0, "a 15 m³ water load in a plausible range")
	_ok(float(VillagePrices.price_of({"price_key": "garden_plot", "qty": 2})["usd"]) == 2.0 * float(VillagePrices.row("garden_plot")["usd"]), "qty multiplies")


func _test_ledger() -> void:
	var l := VillageLedger.new()
	l.add(0, 1000.0, "start", "fund")
	l.add(5, -1500.0, "purchase", "x")
	l.add(40, 800.0, "dues", "d")
	_ok(absf(l.cash - 300.0) < 1e-9, "cash sums")
	_ok(absf(l.min_cash + 500.0) < 1e-9 and l.min_cash_day == 5, "lowest cash and its day")
	var m := l.months()
	_ok(m.size() == 2 and absf(float(m[0]["end_cash"]) + 500.0) < 1e-9 and absf(float(m[1]["end_cash"]) - 300.0) < 1e-9, "monthly ends")
	_ok(absf(l.total("purchase") + 1500.0) < 1e-9, "by kind")


func _projects() -> Array:
	return [
		{"id": "gh1", "label": "Greenhouse 1", "metric": "food_from_site_pct", "hours": 100, "crew_min": 2,
			"usd": 10000, "lead_days": 5},
		{"id": "gh2", "label": "Greenhouse 2", "metric": "food_from_site_pct", "hours": 100, "usd": 10000,
			"lead_days": 5, "after": ["gh1"]},
		{"id": "pv", "label": "PV row", "metric": "power_ok_pct", "hours": 20, "usd": 5000, "lead_days": 3},
		{"id": "huge", "label": "Palace", "metric": "food_from_site_pct", "hours": 10, "usd": 9e9, "lead_days": 1, "auto": false},
	]


func _test_agenda() -> void:
	var ag := VillageAgenda.new()
	ag.setup(_charter(), _projects(), 1)
	_ok(ag.projects.size() == 4, "projects resolved")
	var r := ag.step(0, {"people": 10, "metrics": {"food_from_site_pct": 0.0, "truck_water_m3": 0.0}})
	_ok(absf(ag.ledger.total("start") - 50000.0) < 1e-9, "start fund booked")
	_ok(absf(ag.ledger.total("dues") - 3000.0) < 1e-9, "day 0 dues for 10 people")
	_ok((r["ordered"] as Array).has("gh1"), "council orders the first food project")
	_ok(not (r["ordered"] as Array).has("gh2"), "gh2 waits for gh1")
	_ok(str(ag.project("gh1")["state"]) == "ordered", "gh1 ordered")
	for d in range(1, 5):
		ag.step(d, {"people": 10, "metrics": {"food_from_site_pct": 0.0}})
	_ok(str(ag.project("gh1")["state"]) == "ordered", "not yet arrived on day 4")
	r = ag.step(5, {"people": 10, "metrics": {"food_from_site_pct": 0.0}})
	_ok(str(ag.project("gh1")["state"]) == "building" and (r["start"] as Array).has("gh1"), "arrived and started on day 5")
	r = ag.step(6, {"people": 10, "metrics": {"food_from_site_pct": 0.0}, "build_hours": {"gh1": 60.0}})
	_ok(absf(float(ag.project("gh1")["progress_h"]) - 60.0) < 1e-9, "rates progress")
	r = ag.step(7, {"people": 10, "metrics": {"food_from_site_pct": 0.0}, "build_hours": {"gh1": 60.0}})
	_ok(str(ag.project("gh1")["state"]) == "done" and (r["done"] as Array).has("gh1"), "done when the hours are in")
	_ok((r["ordered"] as Array).has("gh2"), "the next council orders gh2 once gh1 is done")
	_ok(str(ag.project("huge")["state"]) == "proposed", "a project it cannot afford stays proposed")
	_ok(ag.step(7, {}).get("ordered", []).is_empty(), "the same day twice does nothing")
	var arrive := ag.restock(8, "water_truck_m3", 15.0, "cistern", "Water truck")
	_ok(arrive == 10, "water arrives after its lead time")
	_ok(ag.restock(8, "water_truck_m3", 15.0, "cistern", "again") == -1, "no second order while one is on its way")
	var got := false
	for d in range(8, 12):
		var rr := ag.step(d, {"people": 10, "metrics": {"food_from_site_pct": 0.0}})
		for dv: Dictionary in (rr["deliveries"] as Array):
			if str(dv["key"]) == "water_truck_m3" and d == 10:
				got = true
	_ok(got, "the delivery is handed out on its day")
	_ok(absf(ag.ledger.total("grant") - 5000.0) < 1e-9, "the charter's grant on day 10")
	var bk := ag.ledger.by_kind()
	var sum := 0.0
	for k in bk:
		sum += float(bk[k])
	_ok(absf(sum - ag.ledger.cash) < 1e-6, "every dollar accounted")
	# Set progress (agents mode).
	var ag2 := VillageAgenda.new()
	ag2.setup(_charter(), [{"id": "h", "label": "House", "kind": "house", "beds": 2, "metric": "housed_pct",
		"hours": 50, "usd": 100, "lead_days": 0}], 1)
	ag2.charter["goals"] = [VillageCharter.resolve({"goals": [{"id": "h", "metric": "housed_pct",
		"target": 100, "by_day": 60}]})["goals"][0]]
	ag2.step(0, {"people": 2, "metrics": {"housed_pct": 0.0}})
	ag2.step(1, {"people": 2, "metrics": {"housed_pct": 0.0}})
	_ok(str(ag2.project("h")["state"]) == "building", "lead 0: building the next day")
	_ok(ag2.set_progress("h", 50.0, 2) and ag2.housed_beds() == 2, "board progress finishes it; beds count")
	# Saving money: a too-dear project first in line does not stop a cheap one
	# for the same goal, and nothing outside the goals is bought meanwhile.
	var ag3 := VillageAgenda.new()
	ag3.setup(_charter(), [
		{"id": "big", "label": "Big greenhouse", "metric": "food_from_site_pct", "hours": 100, "usd": 90000, "lead_days": 5},
		{"id": "cheap", "label": "Mushroom room", "metric": "food_from_site_pct", "hours": 12, "usd": 300, "lead_days": 5},
		{"id": "extra", "label": "Shredder", "hours": 10, "usd": 500, "lead_days": 5, "auto": true}], 1)
	var r3 := ag3.step(0, {"people": 10, "metrics": {"food_from_site_pct": 0.0, "truck_water_m3": 0.0}})
	_ok((r3["ordered"] as Array).has("cheap") and str(ag3.project("big")["state"]) == "proposed",
		"a cheap project for the goal while the fund is short for the big one")
	_ok(str(ag3.project("extra")["state"]) == "proposed", "nothing outside the goals bought while saving")
	var said := false
	for e: Dictionary in ag3.chronicle.points:
		if str(e["text"]).contains("saving for Big greenhouse"):
			said = true
	_ok(said, "the chronicle says what it is saving for")


func _test_chronicle() -> void:
	var c := VillageChronicle.new()
	c.start_month = 11
	c.add(1, "build", "A", 3)
	c.add(2, "power", "AC off", 1, "ac")
	c.add(3, "power", "AC off", 1, "ac")
	c.add(40, "storm", "Dust", 2)
	var b := c.bullets()
	_ok(b.size() == 2 and str(b[0]["name"]) == "November" and str(b[1]["name"]) == "December", "month names from the start")
	_ok((b[0]["items"] as Array).size() == 2, "folded repeats")
	_ok(str((b[0]["items"] as Array)[1]).contains("2 times"), "fold count shown")
	for i in 20:
		c.add(70 + i % 5, "x", "thing %d" % i, 1)
	var b2 := c.bullets()
	_ok((b2[2]["items"] as Array).size() == VillageChronicle.MAX_PER_MONTH + 1, "capped with a remainder line")
	_ok(c.markdown("Year", ["g"], ["m"]).contains("### November"), "markdown has months")


## The live world saves the village and reloads it; the members' own say.
func _test_save_and_say() -> void:
	var ag := VillageAgenda.new()
	ag.setup(_charter(), _projects(), 3)
	for d in range(0, 12):
		ag.step(d, {"people": 10, "metrics": {"food_from_site_pct": 5.0 * d}})
	var st := ag.to_state()
	var js: Variant = JSON.parse_string(JSON.stringify(st))
	var bk := VillageAgenda.new()
	bk.from_state(js as Dictionary)
	_ok(JSON.stringify(bk.to_dict()) == JSON.stringify(ag.to_dict()), "agenda survives a JSON round trip")
	_ok(absf(bk.ledger.cash - ag.ledger.cash) < 1e-6, "the fund after reload")
	_ok(bk.chronicle.points.size() == ag.chronicle.points.size() and bk.chronicle.start_month == 3, "chronicle after reload")
	_ok(bk.last_day() == 11, "the last day lived")
	var a1 := ag.step(12, {"people": 10, "metrics": {"food_from_site_pct": 60.0}})
	var b1 := bk.step(12, {"people": 10, "metrics": {"food_from_site_pct": 60.0}})
	_ok(JSON.stringify(a1) == JSON.stringify(b1) and absf(ag.ledger.cash - bk.ledger.cash) < 1e-6, "the next day goes the same")
	# Hold / order now / move.
	var c := VillageAgenda.new()
	c.setup(_charter(), _projects(), 1)
	_ok(c.set_held("gh1", true) and str(c.project("gh1")["state"]) == "held", "held")
	var r := c.step(0, {"people": 10, "metrics": {"food_from_site_pct": 0.0}})
	_ok(not (r["ordered"] as Array).has("gh1"), "the council leaves a held project")
	_ok(c.order_now("gh2", 0).begins_with("it waits for"), "order now refuses before its after")
	_ok(c.order_now("huge", 0).begins_with("the fund has"), "order now refuses what the fund cannot pay")
	_ok(c.order_now("gh1", 0) == "" and str(c.project("gh1")["state"]) == "ordered", "order now")
	var before: String = str((c.projects[2] as Dictionary)["id"])
	_ok(c.move("huge", -1) and str((c.projects[2] as Dictionary)["id"]) == "huge" and before != "huge", "moved up")
	var ch := _charter()
	ch["name"] = "Renamed"
	c.set_charter(ch)
	_ok(str(c.charter["name"]) == "Renamed" and c.ledger.cash > 0.0, "charter edited, money kept")
