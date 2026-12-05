extends TourStop


func _init() -> void:
	id = "weather"
	added = "2026-10-16"
	updated = "2026-12-05"
	keep_ui = PackedStringArray(["hud"])
	title = "Weather and extreme events"
	chapter = "World"
	summary = "Archived and forecast weather drive the sky and its cloud types; smoke, dust and heat can be simulated."
	how = PackedStringArray(["Weather follows Open-Meteo automatically",
		"Settings -> Extreme Weather -> Preview a hazard",
		"Microclimate on the timeline calibrates local fog and wind"])
	button = "Settings -> Extreme Weather"
	world = "burningman"
	budget_s = 55.0
	hour = 14.0
	blurb = ("Clouds, wind, temperature and rain come from the real hourly record for " +
		"the site, so solar output and the look of the day match what happened. " +
		"The cloud types (fair-weather cumulus, thunderstorm towers with their anvils, " +
		"high ice sheets with a halo) are inferred from that record, not observed. " +
		"Wildfire smoke, dust storms, damaging wind and heatwaves are resolved from " +
		"alert and air-quality data — and can be previewed on demand.")


func run(ctx: TourContext) -> void:
	var xw := ctx.autoload("ExtremeWeather")
	if not ctx.require(xw != null, "the ExtremeWeather service exists"):
		return
	var p := ctx.player.global_position
	var f := ctx.player_forward()
	var eye := p + Vector3.UP * 20.0 - f * 20.0
	var look := p + f * 600.0 + Vector3.UP * 10.0
	ctx.place_camera(eye, look)
	# The cloud types, shown one after another (in play they follow the weather record).
	var deck_class := ctx.klass("CloudDeck")
	var sky: Node = ctx.main.get_node_or_null("CloudSky")
	if ctx.require(deck_class != null and sky != null and sky.has_method("force_deck"), "the cloud deck driver exists"):
		ctx.caption("Fair-weather cumulus", 3.0)
		sky.call("force_deck", deck_class.call("preset", "fair_cu"))
		await ctx.wait(3.5)
		# The storm preset's first cell stands 12 km off: look at the middle of its tower.
		var storm: Dictionary = deck_class.call("preset", "cb_anvil")
		var cell: Dictionary = (storm["cells"] as Array)[0]
		var tower := Vector3(float(cell["x_m"]), eye.y + 0.42 * float(cell["top_m"]), float(cell["z_m"]))
		ctx.caption("Thunderstorm building: cumulonimbus with anvil", 4.0)
		sky.call("force_deck", storm)
		var side := (tower - eye).cross(Vector3.UP).normalized()
		await ctx.fly([[eye, look], [eye + side * 12.0 + Vector3.UP * 4.0, tower]], 3.5)
		await ctx.wait(1.5)
		await ctx.hero(true)
		# A high ice sheet: the 22 degree halo rings the sun.
		var clock: Object = ctx.main.get("clock")
		var to_sun: Vector3 = (clock.call("get_sun_direction") as Vector3) if clock != null else Vector3(0.0, 0.7, 0.7)
		ctx.caption("Cirrostratus with a 22° halo", 3.5)
		sky.call("force_deck", deck_class.call("preset", "cs_halo"))
		await ctx.fly([[eye + side * 12.0 + Vector3.UP * 4.0, tower], [eye, eye + to_sun * 600.0]], 3.0)
		await ctx.wait(2.0)
		sky.call("clear_forced")
	ctx.caption("Preview: wildfire smoke", 3.0)
	xw.call("force_hazard", "wildfire_smoke", 0.75, 24.0)
	await ctx.fly([[eye, look], [eye + f * 30.0 + Vector3.UP * 6.0, look]], 4.0)
	ctx.caption("Preview: dust storm", 3.0)
	xw.call("force_hazard", "dust_storm", 0.7, 24.0)
	await ctx.wait(3.5)


func teardown(ctx: TourContext) -> void:
	var xw := ctx.autoload("ExtremeWeather")
	if xw != null:
		xw.call("clear_forced")
	var sky: Node = ctx.main.get_node_or_null("CloudSky") if ctx.main != null else null
	if sky != null and sky.has_method("clear_forced"):
		sky.call("clear_forced")
