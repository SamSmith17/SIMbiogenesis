extends TourStop

## Projection mapping: the I canvas (the sim camera beside a live feed or a
## timelapse) with a perspective corner pin per half, then the Z POV warp
## (the player's own view cut into four quads). A corner is dragged into a
## keystone on screen; nothing is saved.

var _pc: Control = null
var _pov: Control = null
var _saved_corners := []


func _init() -> void:
	id = "projection_mapping"
	added = "2026-11-28"
	title = "Projection mapping"
	chapter = "Labs"
	summary = "Throw the world onto a wall: corner-pin each picture onto the surface it lands on."
	how = PackedStringArray(["Press I for the projection canvas, F9 to warp it, F10 to calibrate",
		"Drag each quad's corners onto the wall's corners (Tab picks the next quad)",
		"Press Z for the POV warp: your own view in four quads"])
	action = "toggle_projection_canvas"
	world = "burningman"
	budget_s = 40.0
	hour = 16.0
	blurb = ("For a projector pointed at a wall, a dome or a stage set: the canvas puts the " +
		"sim camera beside a live camera feed or a timelapse locked to the sim clock, " +
		"and each picture gets a true perspective corner pin, so a quad dragged onto a " +
		"slanted surface stays straight along its diagonals. The POV warp does the same " +
		"for the player's own view in four quads.")


func run(ctx: TourContext) -> void:
	_pc = ctx.main.call("ensure_projection_canvas") if ctx.main.has_method("ensure_projection_canvas") else null
	if not ctx.require(_pc != null, "the projection canvas exists"):
		return
	var warp: Variant = _pc.get("warp")
	if not ctx.require(warp != null, "the canvas has its warp"):
		return
	_pc.visible = true
	await ctx.wait(1.2)
	ctx.caption("The sim camera beside a live feed, ready for a projector", 3.0)
	await ctx.wait(2.5)
	if not bool(warp.get("active")):
		warp.call("set_active", true)
	if not bool(warp.get("calibrating")):
		warp.call("toggle_calibration")
	warp.call("select_quad", 1)
	var quads: Array = warp.call("quads")
	if quads.size() > 1:
		var q: Variant = quads[1]
		_saved_corners = Array(q) if q is PackedVector2Array else []
	await ctx.wait(0.6)
	var key := PackedVector2Array([Vector2(0.55, 0.08), Vector2(0.95, 0.15), Vector2(0.90, 0.85), Vector2(0.58, 0.95)])
	var start: PackedVector2Array = PackedVector2Array(_saved_corners) if _saved_corners.size() == 4 \
		else PackedVector2Array([Vector2(0.5, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.5, 1.0)])
	var vsz := ctx.tree().root.get_viewport().get_visible_rect().size
	ctx.caption("Drag each corner onto the wall: a true perspective pin, straight along its diagonals", 4.5)
	for k in 4:
		await ctx.pointer_to(start[k] * vsz, 0.35)
		for s in 12:
			var u := float(s + 1) / 12.0
			var c := start[k].lerp(key[k], u)
			warp.call("set_corner", 1, k, c)
			if ctx.captions != null:
				ctx.captions.pointer_at(c * vsz, true)
			await ctx.frames(1)
		if ctx.captions != null:
			ctx.captions.pointer_at(key[k] * vsz, false)
	await ctx.wait(0.8)
	await ctx.hero()
	warp.call("toggle_calibration")
	ctx.caption("Done: black outside the quads, the picture warped inside", 3.0)
	await ctx.wait(3.0)
	warp.call("set_active", false)
	_pc.visible = false
	await ctx.wait(0.3)
	_pov = ctx.main.call("ensure_pov_warp_overlay") if ctx.main.has_method("ensure_pov_warp_overlay") else null
	if _pov != null:
		_pov.call("toggle_warp_mode")
		ctx.caption("Z: your own view, cut into four quads to pin", 3.0)
		await ctx.wait(3.0)


func teardown(_ctx: TourContext) -> void:
	if _pov != null and is_instance_valid(_pov) and _pov.visible:
		_pov.call("toggle_warp_mode")
	if _pc != null and is_instance_valid(_pc):
		var warp: Variant = _pc.get("warp")
		if warp != null:
			if _saved_corners.size() == 4:
				for k in 4:
					warp.call("set_corner", 1, k, _saved_corners[k])
			if bool(warp.get("calibrating")):
				warp.call("toggle_calibration")
			warp.call("set_active", false)
		_pc.visible = false
