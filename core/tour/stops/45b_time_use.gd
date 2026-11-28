extends TourStop

## Time use: how the people really spend their days, measured as the clock
## runs and laid beside the US government's time-use survey (ATUS). Closed
## Loop Ten's ten full-tier people live a whole day at speed first, so the
## readout is a whole day, not a part of one.

var _cs: Node = null
var _easy_was := false


func _init() -> void:
	id = "time_use"
	added = "2026-11-28"
	title = "How their days are spent"
	chapter = "People"
	summary = "Every person's day measured as they live it: sleep, work, meals, queues, idle, beside real survey data."
	how = PackedStringArray(["Run the clock: the time is measured as people live it",
		"Community schedule → Balance: tiles, the average day, a bar per person",
		"Site Report → Time use; the dashboard's work line"])
	button = "Community schedule → Balance"
	world = "closedloop"
	budget_s = 200.0
	hour = 23.5
	blurb = ("Each person's time is counted by what they are doing at every tick: " +
		"sleeping, at the toilet, washing, eating, working, walking, queueing, at a " +
		"venue, socialising or standing idle. Whole days are compared with the American " +
		"Time Use Survey, and the work per person a week is judged sustainable or not, " +
		"beside what the rota plans.")


func run(ctx: TourContext) -> void:
	var b: Variant = ctx.population_bridge()
	var t0 := Time.get_ticks_msec()
	while (b == null or (b.call("pop_driven_item_ids") as Array).is_empty()) and Time.get_ticks_msec() - t0 < 20000:
		await ctx.wait(0.5)
		b = ctx.population_bridge()
	if not ctx.require(b != null, "a simulated camp"):
		return
	# Easy supplies for this stop (festival mode's switch), so a whole day is
	# measured whatever the camp's stores: on 2026-11-28 a fork of this world
	# (v9, stuck deploy) had all its people walk out by mid-morning.
	var pop := ctx.klass("PopTestPrefs")
	_easy_was = bool(pop.call("easy_override"))
	pop.call("set_easy_override", true)
	ctx.caption("A whole day lived at speed: each person's time is counted as they live it", 4.0)
	ctx.run_clock(1700.0)
	var h0 := float(ctx.main.call("get_absolute_hours"))
	t0 = Time.get_ticks_msec()
	while float(ctx.main.call("get_absolute_hours")) - h0 < 26.0 and Time.get_ticks_msec() - t0 < 75000:
		await ctx.wait(0.5)
	ctx.run_clock(0.0)
	var tu: Dictionary = b.call("time_use_summary", 7, "")
	ctx.require(int(tu.get("people", 0)) >= 1, "time was recorded")
	if bool(tu.get("partial", true)):
		ctx.note("only part of a day was measured (%.1f sim-h lived)" % (float(ctx.main.call("get_absolute_hours")) - h0))
	var tl: Node = ctx.main.get_node_or_null("UILayer/TimelineUI")
	if not ctx.require(tl != null and tl.has_method("open_community_schedule"), "the timeline"):
		return
	_cs = tl.call("open_community_schedule", "Balance")
	if not ctx.require(_cs != null and bool(_cs.call("is_open")), "the Community schedule opened"):
		return
	await ctx.wait(0.8)
	var tab := _cs.find_child("tab_balance", true, false) as Control
	if tab != null:
		await ctx.click_at(HarnessInput.center_of(tab))
	await ctx.wait(0.8)
	var groups := _cs.find_child("time_use_groups", true, false) as Control
	if groups != null:
		var sc := groups.get_parent()
		while sc != null and not (sc is ScrollContainer):
			sc = sc.get_parent()
		if sc != null:
			(sc as ScrollContainer).ensure_control_visible(groups)
		await ctx.frames(3)
		await ctx.pointer_to(groups.get_global_transform_with_canvas() * Vector2(groups.size.x * 0.35, 12.0))
	ctx.caption("The average day beside the US time-use survey (the white ticks)", 4.0)
	await ctx.wait(2.5)
	await ctx.hero()
	ctx.caption("A bar per person, and whether the work a week is sustainable", 3.0)
	await ctx.wait(3.0)


func teardown(ctx: TourContext) -> void:
	var pop := ctx.klass("PopTestPrefs")
	if pop != null:
		pop.call("set_easy_override", _easy_was)
	if _cs != null and is_instance_valid(_cs) and bool(_cs.call("is_open")):
		_cs.call("close")
