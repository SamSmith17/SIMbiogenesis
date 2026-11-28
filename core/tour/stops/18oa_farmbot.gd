extends TourStop

## The FarmBot designer: a gantry robot over a raised bed. The bed's crop layout,
## the robot's day move by move, and what it saves against the same work by hand.


func _init() -> void:
	id = "farmbot"
	added = "2026-11-27"
	title = "Garden robots (FarmBot)"
	chapter = "Build"
	summary = "Lay out a raised bed of any size with a gantry robot: pick the crops and how they pack, and watch the robot's day: watering, seeding, weeding, photos."
	how = PackedStringArray(["Library → Structures → Garden robots (FarmBot)",
		"Pick a design, or change the bed size, the crop mix and the packing",
		"Play the day: the gantry moves axis by axis like the real firmware",
		"See hours saved a year and the payback against doing it by hand"])
	button = "Garden robots (FarmBot)"
	world = "burningman"
	budget_s = 60.0
	hour = 11.0
	blurb = ("A FarmBot-style gantry robot on a raised bed of any size. The designer lays out "
		+ "the crops by their real spacing, in rows, blocks or interleaved, hex or square "
		+ "packed, then plays the robot's day move by move with the real firmware's per-axis "
		+ "motion: watering, seeding, weeding and photo surveys, and tells you the hours "
		+ "saved and the payback against the same work by hand.")


func run(ctx: TourContext) -> void:
	var m := ctx.main
	if not ctx.require(m.has_method("open_farmbotlab"), "Main hosts the FarmBot designer"):
		return
	var ui: Control = m.call("open_farmbotlab", {})
	await ctx.wait(1.5)
	if not ctx.require(ui != null and bool(ui.call("is_open")), "the designer opened"):
		return
	var presets := ctx.klass("FarmBotPresets")
	ctx.caption("A raised bed with a gantry robot over it", 2.5)
	await ctx.wait(2.0)
	# The bed layout: the crops, then how they pack.
	ctx.caption("Layout: each crop at its real spacing", 2.5)
	ui.call("edit", "crops", "packing", "square")
	await ctx.wait(1.6)
	ctx.caption("…hex packing fits more plants in the same bed", 2.5)
	ui.call("edit", "crops", "packing", "hex")
	await ctx.wait(1.8)
	ui.call("set_tab", 1)
	await ctx.wait(1.5)
	ui.call("set_tab", 0)
	if presets != null:
		var ids: Array = presets.get("ORDER")
		await ctx.sweep_presets(ids.slice(0, 5), func(pid: String) -> void: ui.call("set_spec", presets.call("spec", pid)), 1.3)
	# The robot's day.
	ctx.caption("Play the day: watering, seeding, weeding, photos", 3.0)
	var play: Variant = ui.get("_play_btn")
	var opt: Variant = ui.get("_speed_opt")
	if opt != null:
		opt.select(3)
	ui.set("_speed", 300.0)
	if play is Button:
		(play as Button).pressed.emit()
	await ctx.wait(7.0)
	await ctx.hero()
	if play is Button:
		(play as Button).pressed.emit()


func teardown(ctx: TourContext) -> void:
	var m := ctx.main
	var ui: Variant = null
	if m.has_method("open_farmbotlab"):
		ui = m.get("farmbotlab_ui") if m.get("farmbotlab_ui") != null else null
	if ui != null and is_instance_valid(ui) and (ui as Object).has_method("close"):
		ui.call("close")
