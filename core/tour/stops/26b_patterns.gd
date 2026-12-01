extends TourStop

## Patterns (the timeline's 🗓): the recorded days as a carpet plot, the
## battery's phase orbit and the energy budget's waterfall beside its Sankey.
## Two days are rendered ahead first so there is something to read.

var _pm: Node = null


func _init() -> void:
	id = "patterns"
	added = "2026-11-28"
	title = "Patterns"
	chapter = "Systems"
	summary = "Days side by side: a carpet plot, the battery's orbit and where the energy went."
	how = PackedStringArray(["Click 🗓 on the timeline (render a few days ahead first, or let them play)",
		"Carpet: a row a day, a column an hour; pick battery, solar, load, net or any store",
		"Phase orbit and the energy budget below it"])
	button = "🗓 Patterns"
	world = "mtvernon"
	budget_s = 60.0
	hour = 10.0
	blurb = ("Patterns reads the recorded days and lays them out so a habit shows: a " +
		"carpet plot of any channel by day and hour, the battery's charge against a " +
		"store or net power as a phase orbit with its day-to-day drift in words, and " +
		"the window's energy budget as a waterfall beside the energy Sankey.")


func run(ctx: TourContext) -> void:
	var sgv: Node = ctx.main.find_child("SystemGraphView", true, false)
	if not ctx.require(sgv != null and sgv.has_method("sim_renderer"), "the graph view is up"):
		return
	var sr: Node = sgv.call("sim_renderer")
	var now := float(ctx.main.call("get_absolute_hours"))
	var res: Dictionary = sr.call("start", now + 72.0)
	if not ctx.require(bool(res.get("ok", true)), "the render ahead started"):
		return
	ctx.caption("Three days rendered ahead…", 2.5)
	var t0 := Time.get_ticks_msec()
	while bool(sr.call("is_active")) and Time.get_ticks_msec() - t0 < 40000:
		await ctx.frames(4)
	var tl: Node = ctx.main.get_node_or_null("UILayer/TimelineUI")
	_pm = tl.call("open_patterns") if tl != null and tl.has_method("open_patterns") else null
	if not ctx.require(_pm != null and bool(_pm.call("is_open")), "Patterns opened from the timeline"):
		return
	await ctx.wait(1.0)
	var w3 := _pm.find_child("win_3", true, false) as Button
	if w3 != null:
		await ctx.click_at(HarnessInput.center_of(w3))
	ctx.caption("A row a day, a column an hour: the battery's charge", 3.0)
	await ctx.wait(3.0)
	var opt: OptionButton = _pm.get("_carpet_opt")
	if opt != null:
		for i in opt.item_count:
			if str(opt.get_item_metadata(i)) == "net_kw":
				opt.select(i)
				opt.item_selected.emit(i)
	ctx.caption("Net power: blue when the sun has a surplus, red when the battery pays", 3.5)
	await ctx.wait(1.5)
	var carpet := _pm.get("_carpet") as Control
	if carpet != null:
		await ctx.pointer_to(carpet.get_global_transform_with_canvas() * (carpet.size * Vector2(0.55, 0.45)))
	await ctx.wait(1.5)
	await ctx.hero()
	var frame: Variant = _pm.get("_frame")
	var scroll: Node = (frame as Node).get("body").get_parent() if frame is Node else null
	if scroll is ScrollContainer:
		var sc := scroll as ScrollContainer
		for k in 24:
			sc.scroll_vertical += 40
			await ctx.frames(1)
	ctx.caption("The battery's orbit, then the energy budget beside its Sankey", 4.0)
	await ctx.wait(4.0)


func teardown(ctx: TourContext) -> void:
	if _pm != null and is_instance_valid(_pm):
		var fr: Variant = _pm.get("_frame")
		if fr is Node and (fr as Node).has_method("close"):
			(fr as Node).call("close")
	var sgv: Node = ctx.main.find_child("SystemGraphView", true, false)
	if sgv != null:
		var v: Variant = sgv.get("_sim_renderer")
		if v is Node and is_instance_valid(v):
			if bool((v as Node).call("is_active")):
				(v as Node).call("cancel")
			(v as Node).call("invalidate_all")
