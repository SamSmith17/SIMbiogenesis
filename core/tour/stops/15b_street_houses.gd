extends TourStop

## F-023: mapped houses at storey height with real eaves, painted windows
## and night lights, and a house style for the whole world.

var _before := ""


func _init() -> void:
	id = "street_houses"
	added = "2026-11-27"
	title = "Houses that read as houses"
	chapter = "Build"
	summary = "Mapped houses stand at storey height with eaves and windows, light up at night, and take one style for the world."
	how = PackedStringArray(["Terrain options → House style",
		"Or Building Builder → Style → Use for every house here"])
	button = "House style"
	world = "mtvernon"
	budget_s = 55.0
	hour = 14.0
	blurb = ("A house OSM gives no height is one storey under 120 m² and two above, " +
		"with its roof rising at its real pitch. Walls carry painted windows and a door, " +
		"the roof runs out past the walls as eaves, and at night some windows glow " +
		"and the street shows a warm light per house from the air. One style per " +
		"world (craftsman, ranch, colonial, Victorian, cottage, farmhouse, modern, " +
		"mission, adobe, industrial, trailer park) sets wall materials (siding, brick, " +
		"board and batten, cedar shingle, stucco), roof shapes and materials (shingle, " +
		"metal, clay tile), trim, shutters, chimneys and windows; each house varies " +
		"inside it and OSM tags still win.")


func run(ctx: TourContext) -> void:
	if not ctx.require(ctx.loader != null and ctx.loader.has_method("get_street_style"),
			"the map has mapped buildings"):
		return
	_before = str(ctx.loader.call("get_street_style"))
	var c := _block_centre(ctx)
	if not ctx.require(c != Vector2.INF, "a block of houses near the start"):
		return
	var gy := ctx.ground_y(c.x, c.y)
	var eye := Vector3(c.x + 32.0, ctx.ground_y(c.x + 32.0, c.y + 22.0) + 1.7, c.y + 22.0)
	ctx.place_camera(eye, Vector3(c.x, gy + 3.0, c.y))
	ctx.caption("Untagged houses stand at storey height, with eaves and windows")
	await ctx.wait(4.0)
	ctx.loader.call("set_street_style", "colonial")
	ctx.caption("One style for the world: colonial — brick, shutters, chimneys")
	await ctx.wait(3.0)
	await ctx.hero(true)
	ctx.loader.call("set_street_style", "victorian")
	ctx.caption("Victorian — shingled upper storeys, steep gables")
	await ctx.wait(3.0)
	ctx.loader.call("set_street_style", "mission")
	ctx.caption("Mission — stucco, clay tile, arched windows")
	await ctx.wait(3.0)
	ctx.set_hour(22.0)
	ctx.caption("At night some windows glow")
	await ctx.wait(3.0)
	await ctx.fly([[Vector3(c.x + 260.0, gy + 140.0, c.y + 180.0), Vector3(c.x, gy, c.y)]], 4.0)
	ctx.caption("From the air, a warm light per house")
	await ctx.wait(3.0)


func teardown(ctx: TourContext) -> void:
	if ctx.loader != null and _before != "":
		ctx.loader.call("set_street_style", _before)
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
