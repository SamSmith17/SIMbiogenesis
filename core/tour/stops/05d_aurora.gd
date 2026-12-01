extends TourStop

## The aurora from the ground (F-024). The real Kp comes from NOAA / GFZ for
## the clock's date; the tour forces one (demo data) so it needs no network
## and always has a storm to show: Kp 9 fills the northern sky, Kp 2 shows
## nothing, which is the honest answer at this latitude on a quiet night.

var _saved_date := []
var _saved_on := true
var _saved_bright := 1.0
var _aur: Node = null


func _init() -> void:
	id = "aurora"
	added = "2026-11-28"
	title = "Aurora from the ground"
	chapter = "World"
	summary = "The northern lights where the real auroral oval puts them, for any night and Kp."
	how = PackedStringArray(["Scrub the timeline to a night of a geomagnetic storm (May 2024 is one)",
		"Settings → Stars & Planets → Aurora sets it on or off and its brightness",
		"The Kp comes from NOAA and GFZ Potsdam for the clock's date"])
	button = "Settings → Stars & Planets → Aurora"
	world = "burningman"
	budget_s = 40.0
	hour = 23.5
	blurb = ("A Kp-driven auroral oval in the geomagnetic frame decides where the light " +
		"is; from the ground the sky is drawn as folded curtains of green with red " +
		"above, dimmed through the air near the horizon. The Kp is the real one for " +
		"the clock's date (NOAA's last week and forecast, GFZ Potsdam's archive), so " +
		"a historical storm replays as a storm. The tour forces the Kp (demo data).")


func run(ctx: TourContext) -> void:
	_aur = ctx.main.get_node_or_null("AuroraSky")
	if not ctx.require(_aur != null, "Main has its AuroraSky"):
		return
	var klass := ctx.klass("AuroraSky")
	_saved_on = bool(klass.call("pref_on"))
	_saved_bright = float(klass.call("pref_brightness"))
	klass.call("set_prefs", true, 3.0)
	# A moonless clear winter night.
	_saved_date = [ctx.main.get("year"), ctx.main.get("month"), ctx.main.get("day")]
	ctx.main.set("year", 2026)
	ctx.main.set("month", 1)
	ctx.main.set("day", 18)
	ctx.set_hour(23.5)
	ctx.clear_sky(true)
	ctx.hud(false)
	var p := ctx.player.global_position + Vector3.UP * 2.0
	var north_low := p + Vector3(0.0, 14.0, -100.0)
	var north_high := p + Vector3(0.0, 55.0, -80.0)
	var cam := ctx.tour_camera()
	cam.fov = 85.0
	_aur.set("kp_override", 9.0)
	_aur.call("push_now")
	ctx.place_camera(p, north_low)
	await ctx.wait(1.2)
	ctx.caption("A great storm (Kp 9, demo data): curtains fill the northern sky", 4.0)
	await ctx.wait(2.5)
	await ctx.hero(true)
	await ctx.fly([[p, north_low], [p, north_high]], 4.0)
	ctx.run_clock(90.0)
	ctx.caption("They fold and pulse as the night goes on", 3.0)
	await ctx.wait(3.0)
	ctx.run_clock(0.0)
	_aur.set("kp_override", 5.0)
	_aur.call("push_now")
	await ctx.fly([[p, north_high], [p, north_low]], 2.5)
	ctx.caption("Kp 5: a glow low toward the pole", 3.0)
	await ctx.wait(3.0)
	_aur.set("kp_override", 2.0)
	_aur.call("push_now")
	ctx.caption("A quiet night (Kp 2): nothing this far south, as outside", 3.0)
	await ctx.wait(3.0)


func teardown(ctx: TourContext) -> void:
	if _aur != null and is_instance_valid(_aur):
		_aur.set("kp_override", NAN)
	var klass := ctx.klass("AuroraSky")
	if klass != null:
		klass.call("set_prefs", _saved_on, _saved_bright)
	if _aur != null and is_instance_valid(_aur):
		_aur.call("push_now")
	ctx.clear_sky(false)
	if _saved_date.size() == 3:
		ctx.main.set("year", _saved_date[0])
		ctx.main.set("month", _saved_date[1])
		ctx.main.set("day", _saved_date[2])
	ctx.hud(true)
