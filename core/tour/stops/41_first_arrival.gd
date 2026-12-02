extends TourStop

## The first arrival (F-041 P3): ten people and a StarShade drive in at dawn.
## The camera is the P3 stub; P9 gives it its look.


func _init() -> void:
	id = "first_arrival"
	title = "The first arrival"
	chapter = "People"
	summary = "A convoy drives in at dawn, unloads a StarShade kit and builds its power first."
	how = PackedStringArray(["Start a new world and choose Start the arrival", "Pick a season", "Watch the convoy park and the crew build"])
	button = "Start the arrival"
	world = "burningman"
	budget_s = 90.0
	hour = 6.0
	added = "2026-12-01"
	blurb = "A new world can open with a bus of ten people, a truck carrying a StarShade and a camper van. They arrive at dawn on the true rules, unload, and build their power first."


func run(ctx: TourContext) -> void:
	var main: Node = ctx.main
	var res: Dictionary = await FirstArrival.begin(main, {"season": "summer", "force": true})
	ctx.require(bool(res.get("ok", false)), "the arrival could start (%s)" % str(res.get("reason", "")))
	if not bool(res.get("ok", false)):
		return
	main.set("time_scale", 0.01)
	ctx.caption("Ten people arrive at dawn")
	await ctx.wait(8.0)
	await ctx.hero()


func teardown(_ctx: TourContext) -> void:
	pass
