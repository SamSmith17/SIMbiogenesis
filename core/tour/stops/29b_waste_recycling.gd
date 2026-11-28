extends TourStop

## Waste & Recycling (plans/FOOD_WASTE_REALISM_PLAN.md Phase 10): typed bins
## that fill with the real packaging the site unpacks. Four bins, each bound
## to its own graph store, take items into their ledgers over a sim day; the
## clock is scrubbed across it so the piles grow, and back so they empty.

const BINS := [
	["pet_waste", "pet_bottle_500", 0.024, 260],
	["steel_waste", "steel_can_400", 0.055, 420],
	["glass_waste", "glass_jar_400", 0.220, 300],
	["cardboard_waste", "card_box_small", 0.030, 420],
]

var _props: Array = []
var _clock: Dictionary = {}


func _init() -> void:
	id = "waste_recycling"
	added = "2026-11-25"
	title = "Waste & recycling"
	chapter = "Systems"
	summary = "Real packaging from real food products, sorted into typed bins that visibly fill."
	how = PackedStringArray(["Library → Waste → a typed bin (PET, cans, glass, card & paper)",
		"Wire Unpack & Sort Supplies' typed outputs into the bins",
		"Can Crusher, Glass Crusher and Cardboard Shredder empty them"])
	action = ""
	button = "Library → Waste"
	world = "burningman"
	budget_s = 45.0
	hour = 13.0
	blurb = ("Store-bought food comes from Open Food Facts products, each with its own " +
		"packaging. Unpacking a delivery sorts the bottles, cans, jars and boxes into " +
		"typed bins whose piles are drawn from what the store holds, so scrubbing the " +
		"timeline back empties them. On-site crushers and shredders turn the bins into " +
		"scrap, cullet and compost feed.")


func run(ctx: TourContext) -> void:
	var pps := ctx.klass("PlacedPropService")
	var ppr := ctx.klass("PlacedPropRuntime")
	var sl := ctx.klass("ServiceLocator")
	if not ctx.require(pps != null and ppr != null and sl != null, "the placed-prop services exist"):
		return
	var gv: Node = sl.call("graph")
	if not ctx.require(gv != null, "the graph view exists"):
		return
	var model = gv.get("model")
	var engine = gv.get("_resource_flow")
	if not ctx.require(model != null and engine != null, "the flow engine exists"):
		return
	_clock = ctx.save_clock()
	ctx.main.set("time_scale", 0.0)
	var h0 := float(ctx.main.call("get_absolute_hours"))
	var fwd := ctx.player_forward()
	var side := Vector3(-fwd.z, 0.0, fwd.x)
	var mid := ctx.ahead(4.0)
	var leds: Array = []
	for k in BINS.size():
		var b: Array = BINS[k]
		var at := mid + side * (float(k) - 1.5) * 1.5
		var res: Dictionary = pps.call("place_model_at_xz", ctx.main, "waste_bin", at.x, at.z,
			{"bin_spec": {"kind": str(b[0])}})
		var pid := str(res.get("prop_id", ""))
		if not pid.is_empty():
			_props.append(pid)
	await ctx.frames(8)   # the store binding is deferred
	for k in _props.size():
		var b: Array = BINS[k]
		var rec: Dictionary = pps.call("get_prop_record", ctx.main, str(_props[k]))
		var gid := str(rec.get("graph_item_id", ""))
		if gid.is_empty():
			continue
		# The tank must hold the kg the ledger claims, or the engine's drain
		# reconcile empties the ledger on the first step.
		var sp: Dictionary = (model.get_item(gid).get("specs", {}) as Dictionary).duplicate(true)
		var cap := maxf(float(sp.get("capacity_qty", 1.0)), 1.0)
		var kg := float(b[2]) * float(b[3])
		var lvl := clampf(kg / cap + 0.01, 0.0, 1.0)
		sp["level"] = lvl
		model.update_item(gid, {"specs": sp})
		var tl: Object = engine.call("get_timeline", gid)
		if tl != null:
			tl.call("set_current_level", h0 - 13.0, lvl)
		var led = engine.call("ensure_item_ledger", gid)
		if led == null:
			continue
		# The arrivals spread over twelve sim hours: deliveries unpacked in turn.
		var n := int(b[3])
		var steps := 6
		for s in steps:
			var c := n / steps if s < steps - 1 else n - (n / steps) * (steps - 1)
			led.call("record", h0 - 12.0 + 2.0 * float(s), str(b[1]), c, float(c) * float(b[2]))
		leds.append(led)
	if not ctx.require(leds.size() == BINS.size(), "every bin bound a typed store with a ledger"):
		return
	var centre := mid + Vector3(0, 0.6, 0)
	ctx.main.call("set_absolute_hours", h0 - 12.5)
	ctx.place_camera(centre + fwd * -5.5 + Vector3(0, 2.4, 0), centre)
	ctx.caption("Four typed bins: PET, steel cans, glass, card", 2.5)
	await ctx.wait(1.5)
	ctx.caption("Deliveries are unpacked through the day; the bins fill", 3.0)
	await _sweep(ctx, h0 - 12.5, h0, 5.0)
	await ctx.wait(0.8)
	var drawn: Dictionary = {}
	var prop: Node = ppr.call("find_by_prop_id", ctx.main, str(_props[0]))
	var rt: Node = prop.get_node_or_null("WasteBinRuntime") if prop != null else null
	if rt != null:
		drawn = rt.call("drawn_counts")
	ctx.require(int(drawn.get("pet_bottle", 0)) > 100, "the PET bin's pile follows its ledger")
	await ctx.fly([[centre + fwd * -2.4 + Vector3(0, 3.0, 0), centre + fwd * 0.3]], 2.5)
	await ctx.hero(true)
	ctx.caption("Scrub back and the bins empty again", 2.5)
	await _sweep(ctx, h0, h0 - 9.0, 2.5)
	await ctx.wait(0.8)


## Sweep the clock between two ABSOLUTE hours (ctx.scrub takes hours of the
## day), eased, through set_absolute_hours so every store follows.
func _sweep(ctx: TourContext, a: float, b: float, seconds: float) -> void:
	ctx.reveal()
	var dur := maxf(seconds * ctx.pace, 0.05)
	var t := 0.0
	while t < dur and not ctx.cancelled:
		ctx.main.call("set_absolute_hours", lerpf(a, b, smoothstep(0.0, 1.0, t / dur)))
		await ctx.tree().process_frame
		t += ctx.host.get_process_delta_time()
	ctx.main.call("set_absolute_hours", b)


func teardown(ctx: TourContext) -> void:
	if ctx.loader != null:
		for pid in _props:
			ctx.loader.call("delete_prop_by_id", str(pid))
	_props.clear()
	if not _clock.is_empty():
		ctx.restore_clock(_clock)
	_clock = {}
	ctx.release_camera()
