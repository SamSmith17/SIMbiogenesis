extends TourStop


func _init() -> void:
	id = "scad_store"
	added = "2026-10-16"
	title = "Parametric hardware store"
	chapter = "Build"
	summary = "Customise OpenSCAD parts, render them to STL and place them in the world."
	how = PackedStringArray(["Press H for the store",
		"Pick a part, adjust its parameters, render, place"])
	action = "toggle_scad_store"
	world = "burningman"
	budget_s = 100.0
	hour = 14.0
	blurb = ("A catalogue of licence-checked OpenSCAD designs with their Customizer " +
		"parameters exposed as controls. Parts render through headless OpenSCAD to " +
		"STL meshes that can be placed like any other model.")


func run(ctx: TourContext) -> void:
	ctx.main.call("open_scad_store")
	await ctx.wait(1.5)
	var ui: Variant = ctx.main.get("scad_store_ui")
	if not ctx.require(ui != null and is_instance_valid(ui) and bool((ui as CanvasItem).is_visible_in_tree()),
			"the store opened"):
		return
	var parts: Variant = ui.get("_part_list")
	if parts is ItemList and (parts as ItemList).item_count > 0:
		var pick := 0
		for i in (parts as ItemList).item_count:
			if (parts as ItemList).get_item_text(i).begins_with("●"):
				pick = i
				break
		(parts as ItemList).select(pick)
		ui.call("_on_part_selected", pick)
		ctx.caption("A parametric part and its Customizer parameters", 3.0)
		await ctx.wait(2.0)
		ui.call("_on_generate")
		ctx.caption("Rendered by OpenSCAD to an STL you can place", 3.0)
		# A CGAL render takes a few seconds; wait for it (bounded).
		var t := 0.0
		while bool(ui.get("_rendering")) and t < 25.0 and not ctx.cancelled:
			await ctx.wait(0.5)
			t += 0.5
		if str(ui.get("_last_stl")).is_empty():
			ctx.note("the render did not finish (is OpenSCAD installed?) — showing the parameters")
		# Two more variants: drag the first sliders and render again, so the parameters
		# visibly drive the shape.
		for frac in [0.85, 0.3]:
			if ctx.cancelled or str(ui.get("_last_stl")).is_empty():
				break
			var ctls: Dictionary = ui.get("_param_controls")
			var n := 0
			for k in ctls:
				var c: Variant = ctls[k]
				if c is HSlider and n < 3:
					(c as HSlider).value = lerpf((c as HSlider).min_value, (c as HSlider).max_value, frac)
					n += 1
			ctx.caption("Change the sliders, render again: a different part", 2.5)
			ui.call("_on_generate")
			var t2 := 0.0
			while bool(ui.get("_rendering")) and t2 < 20.0 and not ctx.cancelled:
				await ctx.wait(0.5)
				t2 += 0.5
			await ctx.wait(1.0)
	else:
		ctx.note("the part catalogue is empty")
	await ctx.hero()


func teardown(ctx: TourContext) -> void:
	var ui: Variant = ctx.main.get("scad_store_ui")
	if ui != null and is_instance_valid(ui) and (ui as Object).has_method("close"):
		ui.call("close")
