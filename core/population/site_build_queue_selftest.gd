extends SceneTree

## Headless self-test for the swarm build queue (core/population/
## site_build_queue.gd, F-041 P2): the hands rule (free hands = roster minus
## the crews of what is in progress), the order and its categories, a
## pack-up's reversed order, a small job slipping in beside a big one, the
## crew that is big enough getting the heavy item, and that every item is
## started in the end. Carries EXPECTED_CHECKS (a runtime error aborts a test
## function while PASS still prints). Run --import first.
##   godot --headless --path . --script core/population/site_build_queue_selftest.gd

const EXPECTED_CHECKS := 37
const DEP := SiteDeploySchedule.ACTION_DEPLOY
const PKU := SiteDeploySchedule.ACTION_PACKUP

var _failures := 0
var _checks := 0


func _init() -> void:
	_test_hands_rule()
	_test_order()
	_test_crews()
	_test_drain()
	_test_next_up_mark()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("SITE BUILD QUEUE SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("SITE BUILD QUEUE SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _item(id: String, model: String = "shiftpod", pos: Vector2 = Vector2.ZERO) -> Dictionary:
	return {"kind": "prop", "id": id, "label": model.capitalize(), "pos": pos,
		"mass_kg": 34.0, "model_id": model}


func _camp(id: String) -> Dictionary:
	return {"kind": "camp", "id": id, "label": "Camp " + id, "pos": Vector2.ZERO, "structures": 10}


func _crew(iid: String, roster: int, home: Vector2 = Vector2.ZERO) -> Dictionary:
	return {"iid": iid, "home": home, "roster": roster, "free_chores": 160, "free_projects": 48}


func _ids(items: Array) -> Array:
	var out: Array = []
	for it in items:
		out.append(str((it as Dictionary).get("id", "")))
	return out


func _started(res: Dictionary, iid: String) -> Array:
	return _ids((res["start"] as Dictionary).get(iid, []))


func _many(n: int) -> Array:
	var out: Array = []
	for k in n:
		out.append(_item("k%02d" % k))
	return out


# ---------------------------------------------------------------------------

func _test_hands_rule() -> void:
	var items := _many(12)
	var order := SiteBuildQueue.default_order(items)
	var res := SiteBuildQueue.release(items, [_crew("c", 10)], {}, order, DEP)
	_check("10 people / crew of 4: two start", _started(res, "c").size() == 2)
	_check("the other ten wait", (res["wait"] as Array).size() == 10)
	_check("next up is the first waiting", str(res["next_up"]) == "k02")
	_check("the order is respected: k00 and k01 start", _started(res, "c") == ["k00", "k01"])

	# What is already in progress costs hands.
	var res2 := SiteBuildQueue.release(items.slice(1), [_crew("c", 10)], {"c": [items[0]]}, order, DEP)
	_check("one in progress: one more starts (10 - 4 = 6 free)", _started(res2, "c").size() == 1)
	var res3 := SiteBuildQueue.release(items.slice(2), [_crew("c", 10)], {"c": [items[0], items[1]]}, order, DEP)
	_check("two in progress: nothing starts", (res3["start"] as Dictionary).is_empty()
		and str(res3["next_up"]) == "k02")

	# A 4-person job beside a 2-person job.
	var mixed := [_item("a"), _camp("b")]
	var res4 := SiteBuildQueue.release(mixed, [_crew("c", 6)], {}, ["a", "b"], DEP)
	_check("a 4-person prop and a 2-person camp both start on 6 hands", _started(res4, "c") == ["a", "b"])
	# A camp slips in beside a prop that is blocked.
	var trio := [_item("p1"), _item("p2"), _camp("cz")]
	var res5 := SiteBuildQueue.release(trio, [_crew("c", 6)], {}, ["p1", "p2", "cz"], DEP)
	_check("the camp starts while the second prop waits for hands", _started(res5, "c") == ["p1", "cz"]
		and str(res5["next_up"]) == "p2")

	# Board room caps still apply.
	var capped := _crew("c", 20)
	capped["free_projects"] = 1
	var res6 := SiteBuildQueue.release(items, [capped], {}, order, DEP)
	_check("one project slot: one starts", _started(res6, "c").size() == 1)
	var rows := _crew("c", 20)
	rows["free_chores"] = 4
	var res7 := SiteBuildQueue.release(items, [rows], {}, order, DEP)
	_check("room for 4 chores: one 3-row structure starts", _started(res7, "c").size() == 1)

	# A crew that grows starts more.
	var res8 := SiteBuildQueue.release(items, [_crew("c", 20)], {}, order, DEP)
	_check("20 people start five", _started(res8, "c").size() == 5)
	_check("a bigger roster starts more than a smaller one",
		_started(res8, "c").size() > _started(res, "c").size())

	# Repeated releases never exceed 2 in progress on 10 people.
	var ip: Dictionary = {"c": []}
	var pending := items.duplicate()
	var worst := 0
	for _round in 3:
		var r := SiteBuildQueue.release(pending, [_crew("c", 10)], ip, order, DEP)
		for sid in _started(r, "c"):
			for p in pending:
				if str((p as Dictionary)["id"]) == str(sid):
					(ip["c"] as Array).append(p)
					pending.erase(p)
					break
		worst = maxi(worst, (ip["c"] as Array).size())
	_check("repeated releases never exceed 2 in progress on 10 people", worst == 2)
	_check("nothing pending: nothing next up",
		str(SiteBuildQueue.release([], [_crew("c", 10)], {}, [], DEP)["next_up"]) == "")


func _test_order() -> void:
	var items := [_item("a_other", "crate"), _item("b_food", "greenhouse"), _item("c_water", "water_tank"),
		_item("d_shelter", "shiftpod"), _item("e_power", "solar_array")]
	_check("default order: power, shelter, water, food, other",
		SiteBuildQueue.default_order(items) == ["e_power", "d_shelter", "c_water", "b_food", "a_other"])
	_check("a camp is shelter", SiteBuildQueue.category_of(_camp("x")) == "shelter")
	_check("an explicit category wins",
		SiteBuildQueue.category_of({"id": "z", "model_id": "shiftpod", "category": "power"}) == "power")
	_check("a power-bound item is power",
		SiteBuildQueue.category_of({"id": "z", "model_id": "crate", "bound_power": true}) == "power")
	_check("default order is deterministic",
		SiteBuildQueue.default_order(items) == SiteBuildQueue.default_order(items.duplicate()))
	var pk_order := SiteBuildQueue.effective_order([], items, PKU)
	_check("a pack-up is the deploy order reversed (power last)",
		pk_order[pk_order.size() - 1] == "e_power" and pk_order[0] == "a_other")
	var saved := SiteBuildQueue.effective_order(["a_other", "gone"], items, DEP)
	_check("saved ids lead, unknown ones drop, the rest follow by default",
		saved == ["a_other", "e_power", "d_shelter", "c_water", "b_food"])

	var many := _many(6)
	var crew := _crew("c", 8)   # two at a time
	var fwd: Array = _ids(many)
	var r1 := SiteBuildQueue.release(many, [crew], {}, fwd, DEP)
	var flipped: Array = fwd.duplicate()
	flipped.reverse()
	var r2 := SiteBuildQueue.release(many, [crew], {}, flipped, DEP)
	_check("reordering changes the next start", _started(r1, "c") == ["k00", "k01"]
		and _started(r2, "c") == ["k05", "k04"])
	_check("reordering changes only which start: the counts hold",
		(r1["wait"] as Array).size() == (r2["wait"] as Array).size()
		and str(r2["next_up"]) == "k03")
	var m := SiteBuildQueue.move(["a", "b", "c"], "c", -1)
	_check("move up swaps with the one above", m == ["a", "c", "b"])
	_check("move at the top or bottom is a no-op",
		SiteBuildQueue.move(["a", "b"], "a", -1) == ["a", "b"] and SiteBuildQueue.move(["a", "b"], "b", 1) == ["a", "b"])
	var again := SiteBuildQueue.release(many, [crew], {}, fwd, DEP)
	_check("the same input gives the same release", _started(again, "c") == _started(r1, "c")
		and str(again["next_up"]) == str(r1["next_up"]))


func _test_crews() -> void:
	# The heavy item goes to a crew that can field it, not the 2-person camp beside it.
	var item := _item("heavy", "intermodal_unit", Vector2(1, 0))
	item["mass_kg"] = 4000.0
	var small := _crew("small", 2, Vector2(0, 0))
	var big := _crew("big", 12, Vector2(300, 0))
	var res := SiteBuildQueue.release([item], [small, big], {}, ["heavy"], DEP)
	_check("the heavy item goes to the big crew", _started(res, "big") == ["heavy"]
		and not (res["start"] as Dictionary).has("small"))
	var big_near := _crew("big_near", 8, Vector2(50, 0))
	var res2 := SiteBuildQueue.release([item], [small, big, big_near], {}, ["heavy"], DEP)
	_check("the nearest crew big enough takes it", _started(res2, "big_near") == ["heavy"])
	var full: Dictionary = {"big": [_item("x"), _item("y"), _item("z")]}
	var res3 := SiteBuildQueue.release([item], [small, big], full, ["heavy"], DEP)
	_check("with the big crew full it waits, the small camp is not handed it",
		(res3["start"] as Dictionary).is_empty() and str(res3["next_up"]) == "heavy")
	var tiny := [_crew("t2", 2), _crew("t3", 3)]
	var res4 := SiteBuildQueue.release([item], tiny, {}, ["heavy"], DEP)
	_check("when nobody is big enough the largest crew takes it", _started(res4, "t3") == ["heavy"])
	_check("crew_for is clamped to the roster", SiteDeployPlanner.crew_for(item, 3) == 3)
	var rack := _item("rack1", PalletRackBuilder.MODEL_ID)
	_check("a pallet rack wants 4", SiteDeployPlanner.crew_need(rack, DEP) == 4)


func _test_drain() -> void:
	# Simulate completions: every item is eventually started, never above the cap.
	var items := _many(13)
	var order := SiteBuildQueue.default_order(items)
	var crews := [_crew("a", 10), _crew("b", 6, Vector2(100, 0)), _crew("c", 2, Vector2(200, 0))]
	var pending := items.duplicate()
	var started_total := 0
	var over := false
	var rounds := 0
	while not pending.is_empty() and rounds < 20:
		rounds += 1
		var r := SiteBuildQueue.release(pending, crews, {}, order, DEP)
		var started: Dictionary = r["start"]
		for iid in started:
			var list: Array = started[iid]
			var roster := 0
			for c in crews:
				if str((c as Dictionary)["iid"]) == str(iid):
					roster = int((c as Dictionary)["roster"])
			if list.size() > maxi(roster / 4, 1):
				over = true
			for it in list:
				pending.erase(it)
				started_total += 1
		# every structure finishes before the next round
		if started.is_empty():
			break
	_check("every item is eventually started", pending.is_empty() and started_total == 13)
	_check("it takes only a few rounds", rounds <= 5, "rounds %d" % rounds)
	_check("no crew ever ran more than roster / 4 at once", not over)


func _test_next_up_mark() -> void:
	_check("the next mark shows in % only and Full", NextUpMark.shown(BuildLabels.MODE_PCT, false)
		and NextUpMark.shown(BuildLabels.MODE_FULL, false))
	_check("the next mark hides when Build labels is Off or while filming",
		not NextUpMark.shown(BuildLabels.MODE_OFF, false) and not NextUpMark.shown(BuildLabels.MODE_PCT, true))
