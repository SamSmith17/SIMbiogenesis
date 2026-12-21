extends TourStop

## F-045: the mapped street left empty for years: grime, broken windows, roofs
## falling in, moss and vines, and plants coming back round the houses.

var _world_before: Dictionary = {}
var _had := false


func _init() -> void:
	id = "ruins"
	added = "2026-12-20"
	title = "Ruins and reclamation"
	chapter = "Build"
	summary = "How long the mapped houses have stood empty and how far plants have taken them, for the whole world or one house."
	how = PackedStringArray(["Settings → Terrain → Ruins",
		"Or open a house and set its Condition"])
	button = "Ruins"
	world = "mtvernon"
	budget_s = 70.0
	hour = 14.0
	blurb = ("Pick how long the street has stood empty and how green the place is. " +
		"At a few years the windows go dark and grime streaks the walls; by decades " +
		"paint peels, glass breaks, roofs sag and fall in from one end and moss and " +
		"vines climb; by centuries walls break to jagged tops and trees stand in the " +
		"rooms. Plants and rubble come back round the houses, roads crack and weeds " +
		"push through. One house can have its own condition, or be kept as lived in, " +
		"from the House designer. It is a look: nothing in the simulation reads it.")


func run(ctx: TourContext) -> void:
	var model := ctx.klass("RuinModel")
	if not ctx.require(model != null and ctx.loader != null and ctx.loader.has_method("ruins"),
			"the map has a ruins runtime"):
		return
	var rt: Node = ctx.loader.call("ruins")
	var layer: Variant = rt.get("layer") if rt != null else null
	if not ctx.require(layer != null, "the ruins layer exists"):
		return
	_world_before = (layer.get("world") as Dictionary).duplicate(true)
	_had = true
	var c := _block_centre(ctx)
	if not ctx.require(c != Vector2.INF, "a block of houses near the start"):
		return
	var gy := ctx.ground_y(c.x, c.y)
	var eye := Vector3(c.x + 44.0, ctx.ground_y(c.x + 44.0, c.y + 36.0) + 9.0, c.y + 36.0)
	ctx.place_camera(eye, Vector3(c.x, gy + 3.0, c.y))
	layer.call("set_world", model.call("preset", "lived_in"))
	ctx.caption("A lived-in street")
	await ctx.wait(3.5)
	layer.call("set_world", model.call("preset", "abandoned_verdant"))
	ctx.caption("Empty for 25 years: dark windows, grime, moss and the first saplings")
	await ctx.wait(4.5)
	layer.call("set_world", model.call("preset", "long_abandoned_bleak"))
	ctx.caption("70 years on a dry, bleak site: peeling paint, broken glass, roofs falling in")
	await ctx.wait(4.5)
	layer.call("set_world", model.call("preset", "ancient_verdant"))
	ctx.caption("300 years, overgrown: broken walls, trees in the rooms, the road gone to weeds")
	await ctx.wait(12.0)
	await ctx.hero(true)
	await ctx.wait(1.0)


func teardown(ctx: TourContext) -> void:
	if _had and ctx.loader != null and ctx.loader.has_method("ruins"):
		var rt: Node = ctx.loader.call("ruins")
		var layer: Variant = rt.get("layer") if rt != null else null
		if layer != null:
			layer.call("set_world", _world_before)
	ctx.release_camera()


## Middle of the 150 m cell with the most houses within 1.2 km of the start.
func _block_centre(ctx: TourContext) -> Vector2:
	var data: Variant = ctx.loader.get("_buildings_data")
	if not (data is Array):
		return Vector2.INF
	var base := ctx.player_xz()
	var cells := {}
	for b in data:
		if not (b is Dictionary):
			continue
		var pts: Variant = (b as Dictionary).get("points", null)
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		var cc := Vector2.ZERO
		for q in (pts as PackedVector2Array):
			cc += q
		cc /= float((pts as PackedVector2Array).size())
		if cc.distance_to(base) > 1200.0:
			continue
		var key := Vector2i(floori(cc.x / 150.0), floori(cc.y / 150.0))
		var e: Array = cells.get(key, [0, Vector2.ZERO])
		cells[key] = [int(e[0]) + 1, (e[1] as Vector2) + cc]
	var best_n := 0
	var best := Vector2.INF
	for k in cells:
		var e: Array = cells[k]
		if int(e[0]) > best_n:
			best_n = int(e[0])
			best = (e[1] as Vector2) / float(e[0])
	return best if best_n >= 3 else Vector2.INF
