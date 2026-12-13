extends SceneTree

## Headless self-test for ChallengeDef / Catalog / Runner evaluation.
## Run:
##   Godot.exe.exe --headless --path . --script gameplay/challenge_selftest.gd
## Carries EXPECTED_CHECKS (a runtime error aborts a test function while the
## suite still prints PASS). F-053 3a added the endurance gate.

const EXPECTED_CHECKS := 39

const ChallengeDefScript := preload("res://gameplay/challenge_def.gd")
const HighScoreStoreScript := preload("res://core/high_score_store.gd")
const ResourceTimelineScript := preload("res://core/resource_timeline.gd")


class FakeFlow extends RefCounted:
	var tls: Dictionary = {}

	func get_timeline(id: String) -> RefCounted:
		return tls.get(id, null)


## The runner's parent stands in for Main (made-up test site), so it never
## asks for a tree.
class FakeMain extends Node:
	var latitude := 48.4321
	var longitude := -122.1234

	func get_absolute_hours() -> float:
		return 72.0
const ChallengeCatalogScript := preload("res://gameplay/challenge_catalog.gd")
const ChallengeRunnerScript := preload("res://gameplay/challenge_runner.gd")
const GraphModelScript := preload("res://system_graph/data/graph_model.gd")
const ClosureMetricsScript := preload("res://system_graph/closure_metrics.gd")

var _failures: int = 0
var _checks: int = 0


func _initialize() -> void:
	_test_catalog()
	_test_def_roundtrip()
	_test_starvation_fail()
	_test_close_loop_win_rules()
	_test_driest_week_math()
	_test_endurance_fields()
	_test_endurance_gate()
	_test_endurance_runner()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		push_error("FAIL: check count drifted — expected %d, ran %d (a runtime error aborted a test function?)" % [EXPECTED_CHECKS, _checks])
	if _failures == 0:
		print("CHALLENGE SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("CHALLENGE SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _test_catalog() -> void:
	var all: Array = ChallengeCatalogScript.all_challenges()
	_check("catalog has 7 challenges", all.size() == 7, "n=%d" % all.size())
	var ids: Array = []
	for d: ChallengeDef in all:
		ids.append(d.id)
	_check("has keep_lights_on", ids.has("keep_lights_on"))
	_check("has dry_week", ids.has("dry_week"))
	_check("has close_the_loop", ids.has("close_the_loop"))
	var lights: ChallengeDef = ChallengeCatalogScript.by_id("keep_lights_on")
	_check("lights duration 72h", lights != null and absf(lights.duration_hours - 72.0) < 0.01)
	_check("lights tracks AC", lights != null and lights.track_ac_availability)
	_check("lights max AC down 0.5h", lights != null and absf(lights.max_ac_down_hours - 0.5) < 0.01)
	var dry: ChallengeDef = ChallengeCatalogScript.by_id("dry_week")
	_check("dry week 168h", dry != null and absf(dry.duration_hours - 168.0) < 0.01)
	_check("dry week driest", dry != null and dry.use_driest_week)
	var loop: ChallengeDef = ChallengeCatalogScript.by_id("close_the_loop")
	_check("loop water closure 0.6", loop != null and absf(loop.min_water_closure_pct - 0.6) < 0.01)


func _test_def_roundtrip() -> void:
	var d: ChallengeDef = ChallengeCatalogScript.by_id("close_the_loop")
	var d2: ChallengeDef = ChallengeDefScript.from_dict(d.to_dict())
	_check("roundtrip id", d2.id == d.id)
	_check("roundtrip water closure", absf(d2.min_water_closure_pct - d.min_water_closure_pct) < 0.001)
	_check("roundtrip fail kinds", d2.fail_on_kinds.has("water"))


func _test_starvation_fail() -> void:
	var model := GraphModelScript.new()
	model.add_item({
		"id": "hab", "type": "processor", "x": 0.0, "y": 0.0,
		"specs": {
			"role": "habitat", "occupants": 1,
			"starved_kinds": ["water"], "is_starved": true,
			"inputs": [{"kind": "water", "rate": 2.083, "unit": "L/h"}],
			"outputs": [],
		},
	})
	var m: Dictionary = ClosureMetricsScript.compute(model, null, null, 100.0)
	_check("metrics any_starved", bool(m.get("any_starved", false)))
	var def: ChallengeDef = ChallengeCatalogScript.by_id("keep_lights_on")
	_check("lights is power-only (no starvation fail)", def != null and not def.fail_on_starvation)
	_check("lights has no water/food fail kinds", def != null and def.fail_on_kinds.is_empty())


func _test_close_loop_win_rules() -> void:
	var def: ChallengeDef = ChallengeCatalogScript.by_id("close_the_loop")
	_check("loop water closure threshold", def.min_water_closure_pct >= 0.6)
	_check("loop fail on water stockout", def.fail_on_kinds.has("water"))
	_check("loop no AC track", not def.track_ac_availability)


func _test_driest_week_math() -> void:
	## Offline sliding-window minimum (mirrors ChallengeRunner.find_driest_week_start).
	var day_totals := PackedFloat32Array([10.0, 8.0, 6.0, 4.0, 2.0, 1.0, 0.5, 0.5, 9.0, 9.0])
	var n := day_totals.size()
	var best_i := 0
	var window := 0.0
	for i in range(7):
		window += day_totals[i]
	var best_sum := window
	for i in range(7, n):
		window += day_totals[i] - day_totals[i - 7]
		if window < best_sum:
			best_sum = window
			best_i = i - 6
	_check("driest window index", best_i == 1, "best_i=%d sum=%.1f" % [best_i, best_sum])
	var runner_probe: Node = ChallengeRunnerScript.new()
	_check("runner has driest helper", runner_probe.has_method("find_driest_week_start"))
	runner_probe.free()


# --- F-053 3a: endurance ------------------------------------------------------------

func _test_endurance_fields() -> void:
	var d0: ChallengeDef = ChallengeDefScript.from_dict({"id": "old"})
	_check("an old def: no endurance threshold, no energy import",
		d0.min_endurance_days == 0.0 and not d0.allow_energy_import)
	var d1: ChallengeDef = ChallengeDefScript.from_dict({"id": "b2", "min_endurance_days": 30.0, "allow_energy_import": true})
	var d2: ChallengeDef = ChallengeDefScript.from_dict(d1.to_dict())
	_check("round trip keeps min_endurance_days", d2.min_endurance_days == 30.0)
	_check("round trip keeps allow_energy_import", d2.allow_energy_import)
	var untouched := true
	for d: ChallengeDef in ChallengeCatalogScript.all_challenges():
		if d.min_endurance_days != 0.0 or d.allow_energy_import:
			untouched = false
	_check("no catalog challenge sets an endurance rule", untouched)
	var label := ChallengeDef.reason_label("endurance_low")
	_check("endurance_low has its own label", label != "endurance_low" and not label.is_empty())


func _test_endurance_gate() -> void:
	var zero: ChallengeDef = ChallengeDefScript.from_dict({"id": "z"})
	_check("threshold 0 ignores an old metrics dict", zero.endurance_fail({"score": 5.0}).is_empty())
	_check("threshold 0 ignores a short endurance", zero.endurance_fail({"endurance_days": 0.1, "endurance_indefinite": false}).is_empty())
	var ten: ChallengeDef = ChallengeDefScript.from_dict({"id": "t", "min_endurance_days": 10.0})
	_check("12 days passes 10", ten.endurance_fail({"endurance_days": 12.0, "endurance_indefinite": false}).is_empty())
	_check("5 days fails 10", ten.endurance_fail({"endurance_days": 5.0, "endurance_indefinite": false}) == "endurance_low")
	_check("indefinite passes", ten.endurance_fail({"endurance_days": INF, "endurance_indefinite": true}).is_empty())
	_check("nothing measured fails a real threshold", ten.endurance_fail({"score": 5.0}) == "endurance_low")


## An open, sky-breathing site with no seal: rain fills the water tank, the
## beds fill the food store. ClosureMetrics grades it, the runner judges it.
func _open_site_metrics() -> Dictionary:
	var model := GraphModelScript.new()
	model.add_item({"id": "hab", "type": "processor", "x": 0.0, "y": 0.0,
		"specs": {"role": "habitat", "occupants": 2, "watts": 0.0, "energy_source": "",
			"inputs": [{"kind": "water", "rate": 2.083, "unit": "L/h"}, {"kind": "food", "rate": 0.0625, "unit": "kg/h"}],
			"outputs": []}})
	model.add_item({"id": "roof", "type": "catchment", "x": 0.0, "y": 0.0,
		"specs": {"catchment_kind": "rain", "area_m2": 50.0}})
	model.add_item({"id": "bed", "type": "plant", "x": 0.0, "y": 0.0, "specs": {"food_fraction": 0.5}})
	model.add_item({"id": "wt", "type": "resource", "x": 0.0, "y": 0.0,
		"specs": {"resource_kind": "water", "capacity_qty": 1000.0, "level": 0.5}})
	model.add_item({"id": "ft", "type": "resource", "x": 0.0, "y": 0.0,
		"specs": {"resource_kind": "food", "capacity_qty": 40.0, "level": 0.5}})
	var flow := FakeFlow.new()
	for pair in [["wt", 10.0, 1000.0], ["ft", 0.2, 40.0]]:
		var tl := ResourceTimelineScript.new()
		tl.configure(float(pair[2]))
		tl.init_anchor(0.0, 0.5)
		for h in range(1, 25):
			tl.record_step(float(h), float(pair[1]), float(pair[1]), 0.0)
		flow.tls[str(pair[0])] = tl
	return ClosureMetricsScript.compute(model, flow, null, 24.0, ClosureMetricsScript.WINDOW_HOURS,
		ClosureMetricsScript.BATTERY_ROUND_TRIP_EFF, {"bad_week": {"sun_frac": 0.5, "rain_frac": 0.5, "wind_frac": 0.5}})


func _runner_judge(def: ChallengeDef, metrics: Dictionary) -> Dictionary:
	var fake_main := FakeMain.new()
	var runner: Node = ChallengeRunnerScript.new()
	fake_main.add_child(runner)
	runner.set("_def", def)
	runner.set("_active", true)
	var r: Dictionary = runner.call("_check_win", {"status": "running", "elapsed_h": 72.0}, metrics)
	fake_main.free()
	return r


func _test_endurance_runner() -> void:
	HighScoreStoreScript.root_override = OS.get_temp_dir().path_join("challenge_selftest_%d" % Time.get_ticks_usec())
	var open_m := _open_site_metrics()
	_check("the open site has no air channel", not (open_m["channels"] as Dictionary).has("atmosphere"))
	_check("the open site endures indefinitely on its own flows", bool(open_m["endurance_indefinite"]),
		"days=%s lim=%s" % [str(open_m["endurance_days"]), str(open_m["endurance_limiting"])])
	var def: ChallengeDef = ChallengeDefScript.from_dict({"id": "endure_test", "min_endurance_days": 30.0,
		"duration_hours": 72.0})
	var won := _runner_judge(def, open_m)
	_check("the open site wins a 30-day endurance challenge", str(won.get("status", "")) == "won", str(won.get("reason", "")))
	var entry: Dictionary = (HighScoreStoreScript.load_scores(48.4321, -122.1234)["entries"] as Dictionary).get("endure_test", {})
	_check("the record keeps the flag, never INF", bool(entry.get("endurance_indefinite", false)) and not entry.has("endurance_days"))
	var short := open_m.duplicate(true)
	short["endurance_indefinite"] = false
	short["endurance_days"] = 12.0
	var lost := _runner_judge(ChallengeDefScript.from_dict({"id": "endure_test2", "min_endurance_days": 30.0}), short)
	_check("12 days fails a 30-day endurance challenge", str(lost.get("status", "")) == "failed"
		and str(lost.get("reason", "")) == "endurance_low")
	var close: ChallengeDef = ChallengeCatalogScript.by_id("close_the_loop")
	var old_metrics := {"mean_closure_pct": 0.5, "min_autonomy_days": 3.0, "autonomy_person_days": 3.0,
		"score": 325.0, "any_starved": false, "channels": {"water": {"closure_pct": 0.7}}}
	var cl := _runner_judge(close, old_metrics)
	_check("close_the_loop still wins on an old metrics dict (no endurance fields)", str(cl.get("status", "")) == "won",
		str(cl.get("reason", "")))
	_check("an old high-score record reads absent, not zero",
		not bool(EnduranceGrade.from_record((HighScoreStoreScript.load_scores(48.4321, -122.1234)["entries"] as Dictionary).get("close_the_loop", {}))["present"]))
	var path := HighScoreStoreScript.path_for(48.4321, -122.1234)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(HighScoreStoreScript.root_override)
	HighScoreStoreScript.root_override = ""
