extends TourStop

const MODAL_SCRIPT := "res://scenes/ui/packing_lab_modal.gd"


func _init() -> void:
	id = "packing_lab"
	added = "2026-10-16"
	updated = "2026-11-28"
	title = "Packing Lab"
	chapter = "Labs"
	summary = "Will the whole site fit in the truck? Auto-pack it into real vehicle interiors."
	how = PackedStringArray(["Press Q for the Packing Lab (or Site Report → packing card)",
		"Pick a truck, trailer or container; Auto-pack, or place boxes by hand",
		"Load: Pallets palletizes the loose gear first; Export lists writes printable packing lists",
		"🚚 Deliver kit drops the packed crates on the site"])
	action = "toggle_packing_lab"
	world = "burningman"
	budget_s = 50.0
	hour = 14.0
	blurb = ("Everything on the site has a packed shipping size and mass. The Lab packs " +
		"the site's cargo into U-Haul, trailer and ISO container interiors with door " +
		"apertures and payload limits, and reports the load's centre of mass. It can " +
		"palletize the small gear first and writes printable packing lists with a " +
		"label per piece.")


func run(ctx: TourContext) -> void:
	var script := load(MODAL_SCRIPT) as Script
	if not ctx.require(script != null, "the Packing Lab script loads"):
		return
	script.call("open_site_cargo", ctx.tree())
	await ctx.wait(1.5)
	var modal := _modal(ctx)
	if not ctx.require(modal != null, "the Packing Lab opened"):
		return
	ctx.caption("The site's cargo, by real packed size and mass", 3.0)
	await ctx.wait(2.0)
	modal.call("_on_autopack")
	ctx.caption("Auto-pack into the truck", 2.5)
	await ctx.wait(3.0)
	await ctx.hero()
	await ctx.wait(1.5)
	# Palletize first, then stuff a 20 ft container; write the packing lists.
	var pdefs := ctx.klass("PackDefs")
	var ptree := ctx.klass("PackTree")
	var mixed: Array = (ptree.call("flatten", pdefs.call("realize", "starshade_kit")) as Dictionary)["items"]
	mixed.append_array((ptree.call("flatten", pdefs.call("realize", "solar_starter_kit")) as Dictionary)["items"])
	modal.call("open_with_units", mixed, "StarShade + Solar Starter", "container_20")
	modal.call("set_load_level", "pallets", "pallet_gma")
	modal.call("autopack")
	ctx.caption("Loose gear goes onto pallets first, then the pallets into a 20 ft container", 3.5)
	await ctx.wait(3.5)
	ctx.require(int(modal.call("pallet_count")) > 0, "the kit was palletized")
	var dir := "user://packing_lists/tour"
	var out := str(modal.call("export_packing_lists", ProjectSettings.globalize_path(dir)))
	ctx.require(not out.is_empty(), "the packing lists were written")
	ctx.caption("A printable packing list: what is on each pallet, with a label per piece", 3.5)
	await ctx.wait(1.0)
	await ctx.shot("palletized")
	await ctx.wait(2.5)
	modal.call("set_load_level", "loose")


func _modal(ctx: TourContext) -> Node:
	for c in ctx.tree().root.get_children():
		var s: Variant = c.get_script()
		if s is Script and (s as Script).resource_path == MODAL_SCRIPT and bool(c.get("visible")):
			return c
	return null


func teardown(ctx: TourContext) -> void:
	var m := _modal(ctx)
	if m != null:
		m.call("close")
