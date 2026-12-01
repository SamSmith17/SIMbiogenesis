extends TourStop

## The Display Lab: screens and projectors. A sphere rig shows where the light
## of each projector lands and where nothing does; the Display tab lights one
## screen as it would glow in the world at night; a placed one is a load on the
## graph billing its sheet watts at its brightness.


func _init() -> void:
	id = "displaylab"
	added = "2026-11-30"
	title = "Display Lab"
	chapter = "Build"
	summary = "Screens and projectors designed from their spec sheets: what a projector rig lights on a sphere, the picture size a throw gives, a TV glowing in the dark, and its watts on the graph."
	how = PackedStringArray(["Library → Designers → Screens and projectors",
		"Sphere: add projectors round it; the studio marks the dark spot nothing lights",
		"Display: pick a screen or projector, set its brightness, see it lit at night",
		"Place in world: a screen glows and lights the room; a projector throws its picture on the wall",
		"Its graph node bills the sheet watts at the brightness you set"])
	button = "Display Lab"
	world = "burningman"
	budget_s = 40.0
	hour = 21.5
	blurb = ("Numbers come from the spec sheet you type in (the built-ins are estimates and say so): throw ratio, lens "
		+ "shift, lumens, watts. The Sphere tab solves how much of a globe a ring of projectors covers and names the "
		+ "dark spot; the Flat wall tab gives the picture size and light at a distance; the Display tab lights one "
		+ "screen the way the game would. Placed, a screen is an appliance on the graph drawing its watts scaled by "
		+ "brightness, and a projector's picture lands on whatever it faces.")


func run(ctx: TourContext) -> void:
	var main := ctx.main
	if not ctx.require(main != null and main.has_method("open_displaylab"), "Main hosts the Display Lab"):
		return
	var ui: Variant = main.call("open_displaylab", {})
	await ctx.wait(1.5)
	if not ctx.require(ui != null and is_instance_valid(ui) and bool((ui as CanvasItem).visible), "the lab opened"):
		return
	ui.call("set_tab", 0)
	ui.call("solve_now")
	ctx.caption("Three projectors round a sphere: the studio marks the dark spot none of them lights", 3.5)
	await ctx.wait(4.0)
	ui.call("set_tab", 2)
	ui.call("set_display_preset", "panel_55_4k")
	ui.call("set_display_field", "preview.night", true)
	ui.call("set_display_field", "brightness", 0.5)
	ctx.caption("A 55-inch TV at half brightness, glowing in an evening room: 56 W of its 80 W sheet", 3.5)
	await ctx.wait(3.5)
	await ctx.hero()
	await ctx.wait(1.0)


func teardown(ctx: TourContext) -> void:
	var main := ctx.main
	if main != null and main.get("displaylab_ui") != null and is_instance_valid(main.get("displaylab_ui")):
		(main.get("displaylab_ui") as Node).call("close")
