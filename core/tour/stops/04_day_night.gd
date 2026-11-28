extends TourStop


func _init() -> void:
	id = "day_night"
	added = "2026-10-16"
	keep_ui = PackedStringArray(["hud", "timeline"])
	title = "Time, sun and sky"
	chapter = "World"
	summary = "Scrub the clock: the real sun path, sunsets and twilight for the site's date."
	how = PackedStringArray(["Drag the timeline at the bottom of the screen",
		"Space plays and pauses; the speed buttons run time faster"])
	button = "the timeline"
	world = "burningman"
	budget_s = 40.0
	hour = 15.0
	blurb = ("The clock is reversible: sun, moon, sky, weather and even the battery " +
		"scrub backwards along exactly the curve they followed forwards. The " +
		"sunlight, skylight and colour all come from one daylight model, so a sunrise " +
		"fades in instead of switching on.")


func run(ctx: TourContext) -> void:
	# A whole day, 24 h in one continuous sweep with labels, no pauses. Camera: low on the
	# site, looking toward the noon sun so the whole arc crosses the frame.
	var rise_h := ctx.hour_for_sun(0.0, false)
	var set_h := ctx.hour_for_sun(0.0, true)
	if is_nan(rise_h):
		rise_h = 6.0
	if is_nan(set_h):
		set_h = 18.0
	ctx.set_hour(12.0)
	var clock: Variant = ctx.main.get("clock")
	var sd: Vector3 = clock.call("get_sun_direction") if clock != null else Vector3(0, 0, -1)
	var flat := Vector3(sd.x, 0.0, sd.z)
	flat = flat.normalized() if flat.length() > 1e-3 else Vector3.FORWARD
	var p := ctx.player.global_position
	var eye := p + Vector3.UP * 6.0 - flat * 20.0
	ctx.place_camera(eye, eye + flat * 100.0 + Vector3.UP * 38.0)
	var start_h := fposmod(rise_h - 1.0, 24.0)
	ctx.set_hour(start_h)
	await ctx.frames(2)
	_labels(ctx, [[rise_h, "Sunrise"], [12.0, "Noon"], [set_h, "Sunset"], [fposmod(set_h + 2.0, 24.0), "Twilight"], [0.0, "Midnight"]])
	await ctx.scrub(start_h, fposmod(start_h - 0.01, 24.0), 22.0)


## Show a caption as the clock passes each hour (concurrent with the sweep). The noon label also
## takes the stop's hero shot.
func _labels(ctx: TourContext, marks: Array) -> void:
	var shown := {}
	while not ctx.cancelled and shown.size() < marks.size():
		var cur := float(ctx.main.get("day_time"))
		for i in marks.size():
			if shown.has(i):
				continue
			var h := float((marks[i] as Array)[0])
			var d := absf(fposmod(cur - h + 12.0, 24.0) - 12.0)
			if d < 0.3:
				shown[i] = true
				ctx.caption(str((marks[i] as Array)[1]), 2.0)
				if str((marks[i] as Array)[1]) == "Noon":
					await ctx.hero(true)
		await ctx.tree().process_frame
