extends TourStop

## Sun and shade (the timeline's sun button): the options, the study, the map
## from above and the sunniest places.

var _dock: Node = null
var _saved := {}


func _init() -> void:
	id = "sun_and_shade"
	added = "2026-12-17"
	title = "Sun and shade"
	chapter = "Systems"
	summary = "Where the light falls over a year: on every roof, round every wall, under every tree."
	how = PackedStringArray(["Click the sun button on the timeline (it may be in the … menu)",
		"Choose the area, the detail, the period and what casts a shadow, then Calculate",
		"Point at the map to read a spot; Sunniest places lists where panels or beds would do best"])
	button = "Sun and shade"
	world = "mtvernon"
	budget_s = 90.0
	hour = 12.5
	blurb = ("The study looks at the drawn world from the sun's own place, hour by hour " +
		"through the period, with this place's weather record, so roofs, chimneys, " +
		"trees, hills and clouds all count. The map reads from blue (mostly shaded) to " +
		"red (full sun), and it ranks the sunniest places for a panel or a garden bed.")


func run(ctx: TourContext) -> void:
	_dock = ctx.main.call("open_solar_access")
	if not ctx.require(_dock != null and _dock.visible, "the options open first"):
		return
	_saved = (_dock.get("options") as Dictionary).duplicate()
	_dock.call("set_temporary", true)
	_dock.call("set_option", "size_m", 80.0)
	_dock.call("set_option", "cell_m", 0.5)
	_dock.call("set_option", "accuracy", 0)
	# The map's house nearest the marker: a roof, its walls and the trees round it.
	var loader: Node = ctx.main.find_child("TerrainLoader", true, false)
	var best := Vector2.INF
	var c0: Vector2 = _dock.call("_area_xz")
	for b in (loader.call("get_osm_buildings") if loader != null else []):
		var pts: PackedVector2Array = b.get("points", PackedVector2Array())
		if pts.size() < 4:
			continue
		var m := Vector2.ZERO
		for q in pts:
			m += q / pts.size()
		if not best.is_finite() or m.distance_to(c0) < best.distance_to(c0):
			best = m
	if ctx.require(best.is_finite(), "a house to study"):
		_dock.call("set_spot", best)
	ctx.caption("Choose the area, the detail and what casts a shadow", 3.0)
	await ctx.wait(3.0)
	_dock.call("start_now")
	ctx.caption("Looking from the sun, hour by hour through the year", 4.0)
	var t0 := Time.get_ticks_msec()
	while _dock.call("study").is_running() and Time.get_ticks_msec() - t0 < 60000:
		await ctx.frames(4)
	if not ctx.require(_dock.call("study").result != null, "the study finished"):
		return
	_dock.call("_look_from_above", true)
	ctx.caption("Red is full sun, blue is mostly shade", 3.5)
	await ctx.wait(3.5)
	await ctx.hero()


func teardown(ctx: TourContext) -> void:
	if _dock != null and is_instance_valid(_dock):
		_dock.call("study").cancel()
		_dock.call("set_temporary", false)
		for k in _saved:
			_dock.call("set_option", k, _saved[k])
		_dock.call("close")
	_dock = null
