extends TourStop

## The New England forest: the mix planted on open ground, its leaf-littered
## floor, then October. It plants over the world's own vegetation, so it only
## runs in the tour's throwaway copy of a world, never in a player's own.

var _planted := false


func _init() -> void:
	id = "new_england_forest"
	added = "2026-12-19"
	title = "A New England forest"
	chapter = "Build"
	summary = "Oak, pine, maple, hemlock, birch and beech over leaf litter, ferns, rocks and fallen logs."
	how = PackedStringArray(["Open the edit toolbar (V) and choose Paint, then Mix",
		"Pick New England forest, or one of its three relatives",
		"The Hedge tool draws a clipped or loose hedge along a line"])
	action = "vegetation_edit"
	world = "walton"
	budget_s = 150.0
	hour = 13.0
	blurb = ("A forest mix modelled on eastern Massachusetts: red, black and white oak with white " +
		"pine, red and sugar maple, hemlock, black birch, beech, hickory and ash. The understory is " +
		"open, with ferns, blueberry and witch hazel, and the floor is last year's leaves with a few " +
		"rocks and logs. Every species turns its own colour in its own week of autumn.")


func _open_spot(ctx: TourContext, p: Vector2) -> Vector2:
	var best := p
	var best_score := INF
	# Clear of what is already built: no prop within 70 m, no painted camp.
	var built: Array[Vector2] = []
	for rec: Dictionary in ctx.prop_records():
		built.append(Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0))))
	for iz in range(-10, 11):
		for ix in range(-10, 11):
			var x := p.x + float(ix) * 50.0
			var z := p.y + float(iz) * 50.0
			var trees := int(ctx.loader.call("forest_trees_within", x, z, 60.0))
			var y0 := ctx.ground_y(x, z)
			var slope := absf(ctx.ground_y(x + 40.0, z) - y0) + absf(ctx.ground_y(x, z + 40.0) - y0)
			var near := 0
			for b in built:
				if b.distance_squared_to(Vector2(x, z)) < 4900.0:
					near += 1
			for o: Vector2 in [Vector2.ZERO, Vector2(45, 0), Vector2(-45, 0), Vector2(0, 45), Vector2(0, -45)]:
				if bool((ctx.loader.call("pick_camp_at_world", x + o.x, z + o.y) as Dictionary).get("valid", false)):
					near += 1
			var score := float(near) * 60.0 + float(trees) * 4.0 + slope * 6.0 + Vector2(ix, iz).length()
			if score < best_score:
				best_score = score
				best = Vector2(x, z)
	return best


func _set_date(ctx: TourContext, month: int, day: int) -> void:
	ctx.main.set("month", month)
	ctx.main.set("day", day)


func run(ctx: TourContext) -> void:
	if not FileAccess.file_exists("user://.harness_sandbox"):
		ctx.caption("Planted in the recorded tour only", 2.0)
		return
	if not ctx.require(ctx.loader != null and ctx.loader.has_method("set_paint_mix"), "a map to plant on"):
		return
	var mix_class: Variant = ctx.klass("VegMix")
	var paint_class: Variant = ctx.klass("VegetationPaint")
	if not ctx.require(mix_class != null and paint_class != null, "the forest mixes exist"):
		return
	_set_date(ctx, 6, 20)
	var c := _open_spot(ctx, ctx.player_xz())
	var mix: Dictionary = mix_class.preset("new_england")
	ctx.loader.call("set_paint_mix", mix)
	var patch: PackedVector2Array = paint_class.circle_polygon(c, 60.0, 40)
	var n := int(ctx.loader.call("populate_vegetation", patch, {"mix": mix, "seed": 11, "density": 1.0}))
	_planted = true
	if not ctx.require(n > 60, "the forest is planted (%d)" % n):
		return
	var gy := ctx.ground_y(c.x, c.y)
	ctx.place_camera(Vector3(c.x, gy + 1.7, c.y + 14.0), Vector3(c.x + 9.0, gy + 1.0, c.y - 14.0))
	await ctx.wait(3.0)
	ctx.caption("Oak, pine, maple and hemlock over leaf litter, with ferns, rocks and logs")
	var look := Vector3(c.x + 9.0, gy + 1.2, c.y - 16.0)
	await ctx.fly([[Vector3(c.x, gy + 1.7, c.y + 14.0), look], [Vector3(c.x + 3.0, gy + 1.7, c.y + 6.0), look]], 5.0)
	_set_date(ctx, 10, 16)
	ctx.caption("October: each species turns its own colour")
	await ctx.wait(4.0)
	await ctx.hero()
	ctx.place_camera(Vector3(c.x, gy + 20.0, c.y + 100.0), Vector3(c.x, gy + 8.0, c.y))
	await ctx.wait(3.5)


func teardown(ctx: TourContext) -> void:
	if _planted and ctx.loader != null and ctx.loader.has_method("undo_vegetation"):
		ctx.loader.call("undo_vegetation")
	_planted = false
