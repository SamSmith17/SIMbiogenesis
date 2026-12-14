extends RefCounted

## The village builds while the clock jumps a day a frame (analemma mode), and
## analemma mode does not wrap a lived-in world back to 1940 (sandbox):
##   tools\harness.ps1 -World w6b1f9cff9a4f -RunScript res://tools/checks/village_analemma_check.gd -Label village_analemma -Timeout 900
##
## 1. Analemma mode on for ~30 days: days are lived, the crew's board jobs
##    (a house's chore) get work credited, projects move on;
## 2. the clock near the end of the last archive year, analemma on again: the
##    year runs on (no wrap to 1940) and no deploy is undone.

const PREFIX := "village_analemma"
const RUN_DAYS := 60.0

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("%s %s: %s" % [PREFIX, "PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(tree: SceneTree, secs: float) -> void:
	await tree.create_timer(secs, true, false, true).timeout


func _states(rt: Object) -> Dictionary:
	var out := {}
	for p in rt.get("host").agenda.projects:
		var s := str((p as Dictionary).get("state", ""))
		out[s] = int(out.get(s, 0)) + 1
	return out


func _chore_hours(rt: Object) -> float:
	var h: Object = rt.get("host")
	var board: Object = h.call("_board")
	if board == null:
		return -1.0
	var sum := 0.0
	for pid in (h.get("_chore_of") as Dictionary):
		var c: Dictionary = board.call("find", str(h.get("_chore_of")[pid]))
		sum += float(c.get("progress_h", 0.0))
	return sum


var food_pct: Array = []
var frame_ms: Array = []


func _run_analemma(main: Node, tree: SceneTree, days: float, max_s: float) -> float:
	var h0: float = main.clock.get_absolute_hours()
	main.analemma_mode = true
	var t := 0.0
	var rt: Object = main.call("village") if main.has_method("village") else null
	var last_day := -1
	while t < max_s and main.clock.get_absolute_hours() - h0 < days * 24.0:
		var t0 := Time.get_ticks_usec()
		await tree.process_frame
		frame_ms.append(float(Time.get_ticks_usec() - t0) / 1000.0)
		t += main.get_process_delta_time()
		if rt != null:
			var d := int(rt.get("host").agenda.last_day())
			if d != last_day:
				last_day = d
				food_pct.append(float(rt.get("host").call("metrics").get("food_from_site_pct", 0.0)))
	main.analemma_mode = false
	await _wait(tree, 1.0)
	return (main.clock.get_absolute_hours() - h0) / 24.0


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await _wait(tree, 4.0)
	var rt: Object = main.call("village") if main.has_method("village") else null
	_ok(rt != null and bool(rt.call("active")), "the world has a village")
	if rt == null or not bool(rt.call("active")):
		return {"ok": false, "failures": _fails}
	var sgv: Node = ServiceLocator.graph()
	var dir: Object = sgv.call("site_deploy") if sgv != null else null
	var day0 := int(rt.call("today"))
	var st0 := _states(rt)
	var hours0 := _chore_hours(rt)
	var cash0: float = rt.get("host").agenda.ledger.cash
	print("%s: day %d, %s, board hours on village jobs %.1f, fund $%d" % [PREFIX, day0, st0, hours0, roundi(cash0)])

	# 1. A month of analemma mode.
	var days := await _run_analemma(main, tree, RUN_DAYS, 150.0)
	var fm: Array = frame_ms.duplicate()
	fm.sort()
	if not fm.is_empty():
		print("%s: frame ms under analemma mode: median %.1f, p90 %.1f, max %.1f" % [PREFIX,
			float(fm[fm.size() / 2]), float(fm[int(fm.size() * 0.9)]), float(fm[fm.size() - 1])])
	var day1 := int(rt.call("today"))
	var st1 := _states(rt)
	var hours1 := _chore_hours(rt)
	print("%s: %.1f days passed; day %d, %s, board hours %.1f" % [PREFIX, days, day1, st1, hours1])
	_ok(days >= RUN_DAYS - 1.0, "analemma mode moved the clock %.0f days" % days)
	_ok(day1 - day0 >= int(RUN_DAYS) - 2, "the village lived the days (%d -> %d)" % [day0, day1])
	var done_more := int(st1.get("done", 0)) > int(st0.get("done", 0))
	var work_left := int(st0.get("building", 0)) + int(st0.get("delivered", 0)) + int(st0.get("ordered", 0)) > 0
	if work_left:
		_ok(done_more or hours1 > hours0 + 1.0,
			"work got done under analemma mode (done %d -> %d, board hours %.1f -> %.1f)" % [
				int(st0.get("done", 0)), int(st1.get("done", 0)), hours0, hours1])
		var moved := int(st1.get("delivered", 0)) < int(st0.get("delivered", 0)) or done_more
		_ok(moved, "delivered projects started or finished (delivered %d -> %d)" % [
			int(st0.get("delivered", 0)), int(st1.get("delivered", 0))])
	else:
		print("%s: nothing was being built at the start (%s): the work checks are skipped" % [PREFIX, st0])
	# Food grown while the clock jumps a day a frame: with greenhouses built
	# it is never 0 for days on end, or several times what the people need.
	var food: Array = food_pct
	var zero := 0
	var top := 0.0
	for v in food:
		if float(v) < 0.5:
			zero += 1
		top = maxf(top, float(v))
	print("%s: food grown here day by day (last 30-day share): %s" % [PREFIX, str(food.slice(-12))])
	var gh_done := 0
	for p in rt.get("host").agenda.projects:
		if str((p as Dictionary).get("id", "")).begins_with("gh") and str((p as Dictionary).get("state", "")) == "done":
			gh_done += 1
	if gh_done >= 3 and food.size() >= 40:
		var tail: Array = food.slice(30)
		var tail_zero := 0
		for v in tail:
			if float(v) < 0.5:
				tail_zero += 1
		_ok(tail_zero == 0, "with %d greenhouses, food was grown every day once a month had passed (%d days at 0 %%)" % [gh_done, tail_zero])
		_ok(top < 250.0, "food grown never far past what the people need (top %.0f %%)" % top)
	_ok(int(rt.get("host").agenda.last_day()) >= int(rt.call("today")) - 1,
		"the village kept up with the clock (lived to day %d, clock day %d)" % [int(rt.get("host").agenda.last_day()), int(rt.call("today"))])
	var gh_ordered := 0
	for p in rt.get("host").agenda.projects:
		if str((p as Dictionary).get("id", "")).begins_with("gh") and str((p as Dictionary).get("state", "")) != "proposed":
			gh_ordered += 1
	print("%s: greenhouses ordered or built: %d" % [PREFIX, gh_ordered])
	for line in (rt.get("host").agenda.chronicle.points as Array).slice(-20):
		print("%s:   day %s: %s" % [PREFIX, str((line as Dictionary).get("day")), str((line as Dictionary).get("text"))])

	# 2. Near the end of the last archive year: no wrap to 1940.
	var bounds: Vector2i = main.call("_analemma_year_bounds")
	main.clock.year = bounds.y
	main.clock.month = 12
	main.clock.day = 25
	await _wait(tree, 1.5)
	var fired_before: bool = dir != null and bool(dir.call("any_fired"))
	await _run_analemma(main, tree, 12.0, 30.0)
	_ok(int(main.clock.year) == bounds.y + 1, "analemma mode ran on into %d (no wrap to %d)" % [int(main.clock.year), bounds.x])
	_ok(not fired_before or bool(dir.call("any_fired")), "the deploy was not undone")
	_ok(bool(rt.call("active")) and int(rt.call("today")) > day1, "the village lives on (day %d)" % int(rt.call("today")))
	return {"ok": _fails.is_empty(), "failures": _fails}
