extends TourStop

## Two designed arrays placed in the world side by side, a fixed Unistrut rack and a
## single-axis tracker, with the sun run from morning to evening: the fixed rack
## faces one way all day while the tracker's rows follow the sun east to west.

var _ids: Array = []


func _init() -> void:
	id = "solar_tracking"
	added = "2026-11-27"
	title = "Trackers vs fixed racks"
	chapter = "Build"
	summary = "Place a designed array in the world and watch a single-axis tracker follow the sun while a fixed rack stands still."
	how = PackedStringArray(["Solar designer → Place in world",
		"Trackers turn their rows to the sun and back-track so no row shades the next",
		"The graph's solar numbers follow the real angles through the day"])
	button = "Solar designer → Place in world"
	world = "burningman"
	budget_s = 40.0
	hour = 7.0
	blurb = ("A designed array is a real object in the world. A fixed rack faces one way all "
		+ "day; the tracker turns its rows east to west with the sun and backtracks at the "
		+ "ends of the day so no row shades the next, which is why it makes more power on "
		+ "the same ground.")


func run(ctx: TourContext) -> void:
	var pps := ctx.klass("PlacedPropService")
	var presets := ctx.klass("PvLabPresets")
	if not ctx.require(pps != null and presets != null, "the placement service and presets exist"):
		return
	var a := ctx.ahead(22.0, -14.0)
	var b := ctx.ahead(22.0, 14.0)
	var specs := [["unistrut_ground", a], ["tracker_1p", b]]
	for e in specs:
		var spec: Variant = (presets.call("builtin", str(e[0])) as Dictionary).get("spec")
		if not (spec is Dictionary):
			continue
		var at: Vector3 = e[1]
		var placed: Dictionary = pps.call("place_model_at_xz", ctx.main, "pvlab_array", at.x, at.z,
			{"pvlab_spec": (spec as Dictionary).duplicate(true)})
		var pid := str(placed.get("prop_id", ""))
		if not pid.is_empty():
			_ids.append(pid)
	if not ctx.require(_ids.size() == 2, "both arrays were placed"):
		return
	await ctx.frames(20)
	var mid := (a + b) * 0.5
	var eye := mid + Vector3(0.0, 26.0, 0.0) + ctx.player_forward() * -30.0
	ctx.hud(false)
	ctx.place_camera(eye, mid)
	ctx.set_hour(7.0)
	ctx.caption("A fixed rack and a single-axis tracker, side by side", 3.0)
	await ctx.wait(2.5)
	ctx.caption("Morning: the tracker faces east", 2.5)
	await ctx.scrub(7.0, 12.5, 7.0)
	await ctx.hero()
	ctx.caption("Noon: both level. Afternoon: the tracker follows the sun west", 3.5)
	await ctx.scrub(12.5, 17.5, 7.0)
	await ctx.wait(0.8)


func teardown(ctx: TourContext) -> void:
	for pid in _ids:
		ctx.remove_prop(str(pid))
	_ids = []
	ctx.hud(true)
