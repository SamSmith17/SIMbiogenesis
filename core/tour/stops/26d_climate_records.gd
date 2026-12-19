extends TourStop

## Needs the site's climate record (downloaded once per site, then cached).


func _init() -> void:
	id = "climate_records"
	added = "2026-12-19"
	title = "Climate records"
	chapter = "Systems"
	summary = "The hottest day, the wettest, the deepest snow and the strongest gust since 1940, each replayed over the site."
	how = PackedStringArray(["Open the Site Report and click a record", "Or open the Climate Record Book on the timeline"])
	button = "Site Report"
	world = "mtvernon"
	budget_s = 70.0
	hour = 14.0
	optional = true
	blurb = ("Every site has a daily climate record back to 1940. The Site Report lists its " +
		"extremes for this year and for the whole record; a click on one shows that day over " +
		"the site, hour by hour. The Climate Record Book draws the same record as warming " +
		"stripes, rain and snow by year, hot and frosty days, and a typical year.")


func run(ctx: TourContext) -> void:
	if not ctx.require(ctx.timeline != null, "the timeline exists"):
		return
	ctx.timeline.call("_on_site_report_pressed")
	var panel: Variant = ctx.timeline.get("_site_report_panel")
	if not ctx.require(panel != null and bool(panel.call("is_open")), "the Site Report opened"):
		return
	ctx.caption("The records of this place since 1940", 3.0)
	var waited := 0.0
	while waited < 40.0 and (panel.call("records") as Dictionary).get("ever", []).is_empty() and not ctx.cancelled:
		await ctx.wait(0.5)
		waited += 0.5
	if not ctx.require(not (panel.call("records") as Dictionary).get("ever", []).is_empty(), "the climate record arrived"):
		return
	panel.call("scroll_to_section", "records")
	await ctx.wait(2.5)
	var view: Variant = panel.call("site_view")
	for pair in [["snow_ever", "The deepest snow, as it fell"], ["hot_ever", "The hottest day on record"]]:
		if ctx.cancelled:
			break
		if panel.call("record_button", str(pair[0])) == null:
			continue
		panel.get("_scroll").set("scroll_vertical", 0)
		panel.call("play_record", str(pair[0]))
		ctx.caption(str(pair[1]), 3.5)
		await ctx.wait(4.0)
		if str(pair[0]) == "snow_ever" or str((view.call("event_state") as Dictionary)["id"]) == "hot_ever":
			if str(pair[0]) == "hot_ever":
				await ctx.hero()
	panel.call("play_record", "")
	panel.call("close")
	await ctx.wait(0.4)
	ctx.timeline.call("_on_record_book_pressed")
	ctx.caption("The Climate Record Book: is it getting warmer here?", 3.5)
	await ctx.wait(4.0)


func teardown(ctx: TourContext) -> void:
	if ctx.timeline == null:
		return
	var panel: Variant = ctx.timeline.get("_site_report_panel")
	if panel != null and bool(panel.call("is_open")):
		panel.call("play_record", "")
		panel.call("close")
	var book: Variant = ctx.timeline.get("_record_book_panel")
	if book != null and bool(book.call("is_open")):
		book.call("close")
