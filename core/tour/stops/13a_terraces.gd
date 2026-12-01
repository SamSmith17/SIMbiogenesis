extends TourStop

## Terraced rice paddies cut into a slope near the start, filled, the water
## spilling step to step.

var _id := ""


func _init() -> void:
	id = "terraces"
	added = "2026-11-17"
	title = "Terraced fields"
	chapter = "Build"
	summary = "Cut a hillside into level steps: rice paddies, reed beds or dry terraces, with water cascading down."
	how = PackedStringArray(["Open the edit toolbar (T), pick Terrace",
		"Hill: click a slope — everything above the click is terraced; or draw an outline",
		"Click a field to change its steps, water, crop and wiring"])
	action = "terrain_edit"
	button = "Terrace"
	world = "walton"
	budget_s = 110.0
	hour = 11.0
	blurb = ("The Terrace tool cuts a slope into level steps that follow its contours. Each " +
		"step is a paddy behind a low bund: water pumped to the top fills it and spills to " +
		"the next, down to the bottom. Rice, reeds or taro grow in flooded steps, potatoes " +
		"or sorghum in dry ones, and each field is one node on the systems graph that " +
		"takes water and gives a harvest.")


const HAB := "tour_terrace_hab"
const TANKS := ["tour_terrace_water", "tour_terrace_food", "tour_terrace_grey", "tour_terrace_black"]
var _easy := false


func run(ctx: TourContext) -> void:
	var rt: Object = ctx.loader.call("terraces") if ctx.loader != null and ctx.loader.has_method("terraces") else null
	if not ctx.require(rt != null, "the terraces runtime exists"):
		return
	var spot := _slope_spot(ctx, ctx.player_xz(), 160.0)
	if not ctx.require(not spot.is_empty(), "a slope near the start"):
		return
	var at: Vector2 = spot["p"]
	var down: Vector2 = spot["down"]
	var c := Vector3(at.x, ctx.ground_y(at.x, at.y), at.y)
	# A small crew camp beside the slope, supplies taken care of.
	var pop := ctx.klass("PopTestPrefs")
	if pop != null:
		pop.call("set_easy_override", true)
		_easy = true
	_seed_people(ctx, at + down * 30.0)
	ctx.run_clock(60.0)
	for _i in 90:
		await ctx.frames(1)
	var poly: PackedVector2Array = rt.call("hill_outline", at + down * 10.0, 30.0)
	if not ctx.require(poly.size() >= 3, "a hill to terrace"):
		return
	var step_h: float = float(ctx.klass("TerraceField").call("auto_step_h", poly, Callable(ctx.loader, "ground_without_terraces")))
	_id = str(rt.call("create", poly, {"step_h": step_h, "crop": "rice", "flooded": true,
		"labour": "people", "build_mode": "hand"}))
	if not ctx.require(not _id.is_empty(), "the field is marked out"):
		return
	ctx.caption("Marked out: the camp digs the terraces by hand, top step first", 3.5)
	var ex := at.x - down.x * 36.0
	var ez := at.y - down.y * 36.0
	var eye := Vector3(ex, ctx.ground_y(ex, ez) + 18.0, ez)
	ctx.place_camera(eye, c)
	ctx.run_clock(500.0)
	await ctx.wait(8.0)
	await ctx.shot("dig", true)
	ctx.caption("The cut follows the crew down the slope", 3.0)
	await ctx.wait(6.0)
	rt.call("finish_dig_now", _id)
	ctx.run_clock(0.0)
	await ctx.wait(1.0)
	ctx.caption("Water fills each paddy and spills to the next", 3.5)
	rt.call("set_fill", _id, 1.0)
	await ctx.orbit(c, 55.0, 30.0, 20.0, 80.0, 5.0)
	await ctx.hero()
	# Rice growing: a low, close timelapse over a season.
	ctx.caption("Rice: a season in a few seconds", 3.0)
	rt.call("update", _id, {"labour": "free"}, true)
	rt.call("sow_now", _id)
	ctx.set_hour(11.0)
	ctx.clear_sky(true)
	await ctx.frames(2)
	var lx := at.x - down.x * 8.0
	var lz := at.y - down.y * 8.0
	var low := Vector3(lx, ctx.ground_y(lx, lz) + 3.5, lz)
	ctx.place_camera(low, Vector3(at.x + down.x * 10.0, ctx.ground_y(at.x + down.x * 10.0, at.y + down.y * 10.0), at.y + down.y * 10.0))
	# The analemma's trick: a whole day per step, always at the same noon hour, so the light
	# never pulses through day and night while the rice grows.
	var t0 := float(ctx.main.call("get_absolute_hours"))
	var noon0 := floorf(t0 / 24.0) * 24.0 + 11.0
	var days := 100
	for k in days + 1:
		if ctx.cancelled:
			break
		ctx.main.call("set_absolute_hours", noon0 + 24.0 * float(k))
		await ctx.frames(2)
	await ctx.shot("rice", true)
	ctx.main.call("set_absolute_hours", t0)


func _seed_people(ctx: TourContext, home: Vector2) -> void:
	var model: Variant = ctx.graph.get("model")
	if model == null:
		return
	for iid in [HAB] + TANKS:
		if not (model.call("get_item", str(iid)) as Dictionary).is_empty():
			model.call("remove_item", str(iid))
	model.call("add_item", {"id": HAB, "type": "processor", "x": -600.0, "y": -400.0, "width": 150.0, "height": 150.0,
		"specs": {"name": "Terrace crew camp", "role": "habitat", "occupants": 14, "pop_driven": true,
			"watts": 0.0, "energy_source": "", "efficiency": 1.0, "home_x": home.x, "home_z": home.y,
			"inputs": [{"kind": "water", "rate": 2.083, "unit": "L/h"}, {"kind": "food", "rate": 0.0625, "unit": "kg/h"}],
			"outputs": [{"kind": "greywater", "rate": 1.666, "unit": "L/h"}, {"kind": "blackwater", "rate": 0.417, "unit": "L/h"}]}})
	var defs := [[TANKS[0], "water", "L", 5000.0, 1.0], [TANKS[1], "food", "kg", 300.0, 1.0],
		[TANKS[2], "greywater", "L", 5000.0, 0.0], [TANKS[3], "blackwater", "L", 2000.0, 0.0]]
	for i in defs.size():
		var t: Array = defs[i]
		model.call("add_item", {"id": str(t[0]), "type": "resource", "x": -800.0 + 120.0 * i, "y": -200.0,
			"width": 90.0, "height": 100.0, "specs": {"name": str(t[1]).capitalize(),
				"resource_kind": str(t[1]), "capacity_qty": float(t[3]), "capacity_unit": str(t[2]), "level": float(t[4])}})
	for cn in [[TANKS[0], "output", HAB, "res_in_0", "water"], [TANKS[1], "output", HAB, "res_in_1", "food"],
			[HAB, "res_out_0", TANKS[2], "input", "greywater"], [HAB, "res_out_1", TANKS[3], "input", "blackwater"]]:
		model.call("add_connection", {"polarity": "resource", "resource_type": str(cn[4]), "source_item_id": str(cn[0]),
			"source_handle_id": str(cn[1]), "target_item_id": str(cn[2]), "target_handle_id": str(cn[3])})


func _slope_spot(ctx: TourContext, c: Vector2, reach: float) -> Dictionary:
	var best := {}
	var best_s := 0.0
	var step := 12.0
	var n := int(reach / step)
	for j in range(-n, n + 1):
		for i in range(-n, n + 1):
			var p := c + Vector2(i, j) * step
			if p.distance_to(c) > reach:
				continue
			var gx := float(ctx.loader.call("ground_without_terraces", p.x + 10.0, p.y)) \
				- float(ctx.loader.call("ground_without_terraces", p.x - 10.0, p.y))
			var gz := float(ctx.loader.call("ground_without_terraces", p.x, p.y + 10.0)) \
				- float(ctx.loader.call("ground_without_terraces", p.x, p.y - 10.0))
			var s := Vector2(gx, gz).length() / 20.0
			if s > best_s and s >= 0.06 and s <= 0.6:
				best_s = s
				best = {"p": p, "down": -Vector2(gx, gz).normalized()}
	return best


func teardown(ctx: TourContext) -> void:
	if ctx.loader == null:
		return
	var rt: Object = ctx.loader.call("terraces")
	if rt != null and not _id.is_empty():
		rt.call("delete", _id)
	_id = ""
	ctx.run_clock(0.0)
	var model: Variant = ctx.graph.get("model") if ctx.graph != null else null
	if model != null:
		for iid in [HAB] + TANKS:
			if not (model.call("get_item", str(iid)) as Dictionary).is_empty():
				model.call("remove_item", str(iid))
	if _easy:
		ctx.klass("PopTestPrefs").call("set_easy_override", false)
		_easy = false
