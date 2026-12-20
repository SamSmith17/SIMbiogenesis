extends TourStop

## A mown lawn beside a wild meadow in June, then the same meadow cured in
## late summer. The grass is painted for the stop and taken away after.

var _added := {}


func _init() -> void:
	id = "lawn_meadow"
	added = "2026-12-19"
	title = "Lawns and wild meadows"
	chapter = "Build"
	summary = "Grass that grows: a lawn mown every week or two, and a meadow of tall grass and wildflowers that cures to straw."
	how = PackedStringArray(["Open the edit toolbar (V), paint Lawn or Field grass",
		"Or aim at a mapped field and choose its Ground: lawn, meadow, hay or a crop",
		"Add to graph: clippings and hay count as biomass"])
	action = "vegetation_edit"
	world = "mtvernon"
	budget_s = 60.0
	hour = 14.0
	blurb = ("Lawns and meadows are drawn as blades of grass near you and a soft sward further " +
		"away. Both grow with the season. A lawn is mown every week or two in spring and summer; " +
		"a meadow grows tall, flowers in early summer and cures to straw. On the systems graph " +
		"each is a biomass crop: clippings from the lawn, hay from the field.")


func _paint(layer: Object, species: String, x0: float, z0: float, w: float, d: float, step: float) -> void:
	var bulk: Dictionary = layer.get("bulk")
	if not (bulk.get(species) is Array):
		bulk[species] = []
	var arr: Array = bulk[species]
	var n := 0
	var row := 0
	var z := z0
	while z <= z0 + d:
		var x := x0 + (step * 0.5 if row % 2 == 1 else 0.0)
		while x <= x0 + w:
			arr.append({"x": x, "z": z, "yaw": 0.0, "scale": 1.0})
			n += 1
			x += step
		z += step * 0.866
		row += 1
	_added[species] = int(_added.get(species, 0)) + n


func _open_spot(ctx: TourContext, p: Vector2) -> Vector2:
	var best := p
	var best_score := INF
	for iz in range(-3, 4):
		for ix in range(-3, 4):
			var x := p.x + float(ix) * 40.0
			var z := p.y + float(iz) * 40.0
			var trees := int(ctx.loader.call("forest_trees_within", x, z, 45.0))
			var y0 := ctx.ground_y(x, z)
			var slope := absf(ctx.ground_y(x + 30.0, z) - y0) + absf(ctx.ground_y(x, z + 30.0) - y0)
			var score := float(trees) * 6.0 + slope * 4.0 + Vector2(ix, iz).length()
			if score < best_score:
				best_score = score
				best = Vector2(x, z)
	return best


func _set_date(ctx: TourContext, month: int, day: int) -> void:
	ctx.main.set("month", month)
	ctx.main.set("day", day)


func run(ctx: TourContext) -> void:
	var ok: bool = ctx.loader != null and ctx.loader.has_method("sward")
	if not ctx.require(ok, "the grass renderer exists"):
		return
	var layer: Object = ctx.loader.get("_vegetation_layer")
	if not ctx.require(layer != null, "the world has a painted vegetation layer"):
		return
	var c := _open_spot(ctx, ctx.player_xz())
	_paint(layer, "grass_lawn", c.x - 36.0, c.y - 14.0, 36.0, 28.0, 0.7)
	_paint(layer, "grass_field", c.x + 0.5, c.y - 18.0, 44.0, 36.0, 0.8)
	ctx.loader.call("_ensure_sward")
	var sw: Object = ctx.loader.call("sward")
	if not ctx.require(sw != null, "the grass is drawn"):
		return
	sw.call("invalidate")
	_set_date(ctx, 6, 20)
	var gy := ctx.ground_y(c.x, c.y)
	ctx.place_camera(Vector3(c.x - 9.0, gy + 1.5, c.y + 9.0), Vector3(c.x + 14.0, gy + 0.5, c.y - 6.0))
	await ctx.wait(2.5)
	ctx.caption("A mown lawn beside a wild meadow, in June")
	var look := Vector3(c.x + 14.0, gy + 0.5, c.y - 6.0)
	await ctx.fly([[Vector3(c.x - 9.0, gy + 1.5, c.y + 9.0), look], [Vector3(c.x - 3.0, gy + 1.3, c.y + 8.0), look],
		[Vector3(c.x + 3.0, gy + 1.4, c.y + 6.0), look]], 7.0)
	await ctx.wait(1.5)
	await ctx.hero()
	_set_date(ctx, 8, 25)
	ctx.caption("By late August the meadow has cured to straw; the lawn is still mown")
	await ctx.wait(4.0)
	ctx.place_camera(Vector3(c.x - 6.0, gy + 14.0, c.y + 34.0), Vector3(c.x + 4.0, gy, c.y))
	await ctx.wait(3.5)


func teardown(ctx: TourContext) -> void:
	if ctx.loader == null:
		return
	var layer: Object = ctx.loader.get("_vegetation_layer")
	if layer != null:
		var bulk: Dictionary = layer.get("bulk")
		for species: String in _added:
			if bulk.get(species) is Array:
				var arr: Array = bulk[species]
				arr.resize(maxi(arr.size() - int(_added[species]), 0))
	_added.clear()
	var sw: Object = ctx.loader.call("sward") if ctx.loader.has_method("sward") else null
	if sw != null:
		sw.call("invalidate")
