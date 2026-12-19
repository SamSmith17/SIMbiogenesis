extends TourStop


func _init() -> void:
	id = "site_report"
	added = "2026-10-16"
	title = "Site Report"
	chapter = "Systems"
	updated = "2026-12-19"
	summary = "What the site can make from sun, wind, water and what grows, rated and shown over the land itself."
	how = PackedStringArray(["Press K, or click Site Report on the timeline"])
	action = "toggle_site_report"
	button = "Site Report"
	world = "mtvernon"
	budget_s = 45.0
	hour = 14.0
	blurb = ("The report reads a year of the site's real weather and the shape of its land. " +
		"It rates solar, wind, hydro and biomass whatever is installed, draws the wind " +
		"rose, the sun's path and the streams over a live view of the site, and lists " +
		"what is built there and what it makes.")


func run(ctx: TourContext) -> void:
	if not ctx.require(ctx.timeline != null, "the timeline exists"):
		return
	ctx.timeline.call("_on_site_report_pressed")
	var panel: Variant = ctx.timeline.get("_site_report_panel")
	if not ctx.require(panel != null and bool(panel.call("is_open")), "the Site Report opened"):
		return
	ctx.caption("Each source rated for this site", 3.0)
	# Wait for the compute overlay to clear (a cached report opens at once).
	var waited := 0.0
	while waited < 20.0 and (bool(panel.get("_building")) or panel.get("_data") == null) and not ctx.cancelled:
		await ctx.wait(0.5)
		waited += 0.5
	await ctx.wait(2.5)
	await ctx.hero()
	var view: Variant = panel.call("site_view") if panel.has_method("site_view") else null
	if view != null:
		ctx.caption("The sun's path over the site", 2.5)
		view.call("set_layer", "sun")
		await ctx.wait(2.5)
		ctx.caption("Streams and the fall of the land", 2.5)
		view.call("set_layer", "water")
		await ctx.wait(2.5)
		view.call("set_layer", "wind")
		ctx.caption("The wind, month by month", 3.0)
		view.call("toggle_play")
		await ctx.wait(4.0)
		view.call("set_month", -1)
	if panel.has_method("scroll_to_section"):
		ctx.caption("Then each source in detail, and what is built here", 3.0)
		for sec in ["wind", "hydro", "built"]:
			if ctx.cancelled:
				break
			panel.call("scroll_to_section", sec)
			await ctx.wait(1.6)


func teardown(ctx: TourContext) -> void:
	var panel: Variant = ctx.timeline.get("_site_report_panel") if ctx.timeline != null else null
	if panel != null and bool(panel.call("is_open")):
		panel.call("close")
