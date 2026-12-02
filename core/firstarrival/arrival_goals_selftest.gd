extends SceneTree

## Headless self-test for the first arrival's goals and nudges (F-041 P4):
## each predicate true and false, ticks kept by abs hour (a scrub back shows a
## goal open again, an earlier meeting moves the tick back), the progress
## lines in plain words (UiText counts), and the nudge: none while every need
## has two days, the worst need named, a starved need critical. Carries
## EXPECTED_CHECKS. Run --import first.
##   godot --headless --path . --script core/firstarrival/arrival_goals_selftest.gd

const EXPECTED_CHECKS := 35

var _failures := 0
var _checks := 0


func _init() -> void:
	_test_predicates()
	_test_ticks()
	_test_progress()
	_test_nudges()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("ARRIVAL GOALS SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("ARRIVAL GOALS SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _ctx(more: Dictionary = {}) -> Dictionary:
	var c := {"now_h": 1000.0, "started_h": 990.0, "arrive_h": 995.0, "crates": 9, "crates_stowed": 0,
		"frame_up": false, "frame_pct": -1.0, "ac_on": false, "people": 10, "people_start": 10,
		"greenhouses": 0}
	c.merge(more, true)
	return c


func _test_predicates() -> void:
	var G := ArrivalGoals
	_check("order has four goals", G.ORDER.size() == 4)
	_check("every goal has a title", G.ORDER.all(func(id): return not G.title(id).is_empty() and G.title(id) != id))
	var t := G.evaluate(_ctx())
	_check("unload: every crate out after the arrival", bool(t[G.UNLOAD]))
	_check("unload: a crate still stowed", not bool(G.evaluate(_ctx({"crates_stowed": 1}))[G.UNLOAD]))
	_check("unload: not before the convoy arrives", not bool(G.evaluate(_ctx({"now_h": 994.0}))[G.UNLOAD]))
	_check("unload: no crates at all is not done", not bool(G.evaluate(_ctx({"crates": 0}))[G.UNLOAD]))
	_check("power: frame down", not bool(t[G.POWER]))
	_check("power: frame up, AC off", not bool(G.evaluate(_ctx({"frame_up": true}))[G.POWER]))
	_check("power: frame up, AC on", bool(G.evaluate(_ctx({"frame_up": true, "ac_on": true}))[G.POWER]))
	_check("week: day 1 not done", not bool(t[G.WEEK]))
	_check("week: 7 days with people", bool(G.evaluate(_ctx({"now_h": 990.0 + 168.0}))[G.WEEK]))
	_check("week: 7 days with nobody left", not bool(G.evaluate(_ctx({"now_h": 990.0 + 200.0, "people": 0}))[G.WEEK]))
	_check("week: no start is never done", not bool(G.evaluate(_ctx({"started_h": INF, "now_h": 1e7}))[G.WEEK]))
	_check("greenhouse: none", not bool(t[G.GREENHOUSE]))
	_check("greenhouse: one", bool(G.evaluate(_ctx({"greenhouses": 1}))[G.GREENHOUSE]))
	_check("an empty context meets nothing", G.evaluate({}).values().all(func(v): return not bool(v)))


func _test_ticks() -> void:
	var G := ArrivalGoals
	var done := G.merge_done({}, {G.UNLOAD: true, G.POWER: false}, 1000.0)
	_check("a met goal is recorded at now", done.has(G.UNLOAD) and is_equal_approx(float(done[G.UNLOAD]), 1000.0))
	_check("an unmet goal is not recorded", not done.has(G.POWER))
	_check("ticked once the clock is past it", G.is_done(done, G.UNLOAD, 1001.0))
	_check("open again on a scrub back before it", not G.is_done(done, G.UNLOAD, 990.0))
	var again := G.merge_done(done, {G.UNLOAD: true}, 1500.0)
	_check("a later meeting keeps the first tick", is_equal_approx(float(again[G.UNLOAD]), 1000.0))
	var earlier := G.merge_done(done, {G.UNLOAD: true}, 980.0)
	_check("an earlier meeting moves the tick back", is_equal_approx(float(earlier[G.UNLOAD]), 980.0))
	_check("merge does not write into its input", is_equal_approx(float(done[G.UNLOAD]), 1000.0))
	_check("done_count counts only ticked goals", G.done_count(again, 1200.0) == 1 and G.done_count(again, 900.0) == 0)


func _test_progress() -> void:
	var G := ArrivalGoals
	_check("unload under way", G.progress(G.UNLOAD, _ctx({"crates_stowed": 3}), false) == "6 of 9 crates out")
	_check("unload one crate", G.progress(G.UNLOAD, _ctx({"crates": 1}), true) == "All 1 crate out of the trucks")
	_check("unload before arrival", G.progress(G.UNLOAD, _ctx({"now_h": 900.0}), false).contains("on its way"))
	_check("power while the crew builds", G.progress(G.POWER, _ctx({"frame_pct": 0.45}), false).contains("45 %"))
	_check("week line counts people in words",
		G.progress(G.WEEK, _ctx({"now_h": 990.0 + 30.0, "people": 7}), false) == "Day 2 of 7 · 7 of 10 people here")
	_check("week one person", G.progress(G.WEEK, _ctx({"now_h": 990.0 + 200.0, "people": 1}), true).contains("1 person"))


func _test_nudges() -> void:
	var G := ArrivalGoals
	var green := {"water": {"active": true, "autonomy_days": 5.0}, "food": {"active": true, "autonomy_days": 3.0},
		"energy": {"active": true, "autonomy_days": 2.5}, "waste": {"active": false}}
	_check("no nudge while every need has two days", G.nudge_for(green).is_empty())
	var amber := green.duplicate(true)
	(amber["water"] as Dictionary)["autonomy_days"] = 1.5
	var n := G.nudge_for(amber)
	_check("water short is nudged", str(n.get("kind", "")) == "water" and str(n.get("level", "")) == "warn")
	_check("nudge text in words", str(n.get("text", "")).begins_with("Water lasts about 36 h"), str(n.get("text", "")))
	(amber["food"] as Dictionary)["starved"] = true
	var worst := G.nudge_for(amber)
	_check("a starved need wins and is critical", str(worst.get("kind", "")) == "food" and str(worst.get("level", "")) == "critical")
	_check("inactive needs are never nudged", G.nudge_for({"water": {"active": false, "autonomy_days": 0.0}}).is_empty())
