extends TourStop

## The first arrival (F-041 P3): ten people and a StarShade drive in at dawn.
## The arrival camera (P9) takes the view: a chase behind the lead vehicle, a
## crane up over where the convoy stops, a settle on the unload.


func _init() -> void:
	id = "first_arrival"
	title = "The first arrival"
	chapter = "People"
	summary = "A convoy drives in at dawn, unloads a StarShade kit and builds its power first."
	how = PackedStringArray(["Start a new world and choose Start the arrival", "Pick a season", "Watch the convoy park and the crew build"])
	button = "Start the arrival"
	world = "burningman"
	budget_s = 150.0
	hour = 6.0
	added = "2026-12-01"
	updated = "2026-12-02"
	blurb = "A new world can open with a bus of ten people, a truck carrying a StarShade and a camper van. They arrive at dawn on the true rules with their lights on, the camera follows them in, and they unload and build their power first."


func run(ctx: TourContext) -> void:
	var main: Node = ctx.main
	var res: Dictionary = await FirstArrival.begin(main, {"season": "summer", "force": true})
	ctx.require(bool(res.get("ok", false)), "the arrival could start (%s)" % str(res.get("reason", "")))
	if not bool(res.get("ok", false)):
		return
	# Just before the convoy sets off. The camera slows the clock itself.
	main.call("set_absolute_hours", float(res.get("arrive_h", 0.0)) - 6.0 / 3600.0)
	main.set("time_scale", 1.0 / 60.0)
	var rt := main.get_node_or_null("FirstArrivalRuntime")
	ctx.caption("Ten people arrive at dawn")
	var following := false
	for i in 40:
		await ctx.wait(0.5)
		if rt != null and bool(rt.call("is_following")):
			following = true
			break
	ctx.require(following, "the camera follows the convoy in")
	if not following:
		await ctx.hero()
		return
	await ctx.wait(4.0)
	ctx.caption("The camera follows them in, then rises over where they stop")
	# To the settle: the convoy pulling up, the cargo door opening.
	for i in 120:
		var ph := str(rt.call("camera_phase"))
		if ph == "settle" or ph == "":
			break
		await ctx.wait(0.5)
	await ctx.wait(3.0)
	await ctx.hero()


func teardown(_ctx: TourContext) -> void:
	pass
