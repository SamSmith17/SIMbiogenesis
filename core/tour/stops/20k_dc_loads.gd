extends TourStop

## F-021 Phase 2: loads that run off the battery on DC.

const IDS := ["tour_dc_conv", "tour_dc_router", "tour_dc_fridge"]


func _init() -> void:
	id = "dc_loads"
	added = "2026-11-26"
	title = "Loads that run straight off the battery"
	chapter = "Systems"
	summary = "Wire a load's DC terminals to the bank and it runs with the inverter off."
	how = PackedStringArray(["Inspector → Power from DC → tick \"Runs on DC\"",
		"Wire its DC + / − to the battery, a DC-DC converter or a charge controller's load output",
		"Library: 12 V Fridge, 12 V LED Lights, 12 V Router, Victron Orion (DC-DC)"])
	button = "Runs on DC"
	world = "mtvernon"
	budget_s = 45.0
	hour = 21.0
	blurb = ("A 12 V fridge or router wired to the bank never passes the inverter: it keeps running " +
		"with the inverter switched off at night, and costs the battery only its own watts, or its " +
		"watts ÷ a DC-DC converter's efficiency. On a charge controller's load output it is cut off " +
		"when the bank runs low and comes back once it has recharged.")


func run(ctx: TourContext) -> void:
	var sgv: Node = ctx.main.find_child("SystemGraphView", true, false)
	if not ctx.require(sgv != null, "the graph view"):
		return
	var model: GraphModel = sgv.get("model")
	var bat := ""
	var cx := 0.0
	var cy := 0.0
	for it in GraphNesting.walk_items(model, "root"):
		if str((it as Dictionary).get("type", "")) == "battery":
			bat = str((it as Dictionary).get("id", ""))
			cx = float((it as Dictionary).get("x", 0.0))
			cy = float((it as Dictionary).get("y", 0.0))
			break
	if not ctx.require(not bat.is_empty(), "the site has a battery bank"):
		return
	model.add_item({"id": IDS[0], "type": "controller", "x": cx + 260.0, "y": cy + 40.0, "width": 140.0,
		"height": 120.0, "scope_id": "root", "specs": {"name": "Victron Orion 12/12-30", "kind": "dc_dc",
		"conversion_efficiency": 0.87, "system_voltage": 12, "max_charge_amps": 30.0}})
	model.add_item({"id": IDS[1], "type": "appliance", "x": cx + 500.0, "y": cy + 40.0, "width": 160.0,
		"height": 104.0, "scope_id": "root", "specs": {"name": "12 V Router", "avg_watts": 10.0, "max_watts": 15.0,
		"requested_state": "on", "dc_in": true, "dc_v": 12.0}})
	model.add_item({"id": IDS[2], "type": "appliance", "x": cx + 260.0, "y": cy + 260.0, "width": 160.0,
		"height": 104.0, "scope_id": "root", "specs": {"name": "12 V Compressor Fridge", "avg_watts": 20.0,
		"max_watts": 60.0, "requested_state": "on", "dc_in": true, "dc_v": 12.0}})
	for w in [[IDS[0], "batteryPositive", bat, "positive", "positive"], [IDS[0], "batteryNegative", bat, "negative", "negative"],
			[IDS[1], "dcPositive", IDS[0], "loadPositive", "positive"], [IDS[1], "dcNegative", IDS[0], "loadNegative", "negative"],
			[IDS[2], "dcPositive", bat, "positive", "positive"], [IDS[2], "dcNegative", bat, "negative", "negative"]]:
		model.add_connection({"scope_id": "root", "polarity": str(w[4]), "source_item_id": str(w[0]),
			"source_handle_id": str(w[1]), "target_item_id": str(w[2]), "target_handle_id": str(w[3])})
	await ctx.open_graph("freeform")
	ctx.graph_sidebars(false, true)
	await ctx.wait(0.8)
	ctx.caption("A router on a DC-DC converter and a fridge straight on the bank", 3.0)
	sgv.call("focus_graph_item", IDS[1])
	await ctx.wait(1.2)
	sgv.call("select_item_by_id", IDS[1])
	await ctx.wait(1.0)
	ctx.caption("They run off the battery, not the inverter: the AC sum leaves them out", 4.0)
	await ctx.wait(1.5)
	await ctx.hero()


func teardown(ctx: TourContext) -> void:
	var sgv: Node = ctx.main.find_child("SystemGraphView", true, false)
	if sgv == null:
		return
	var model: GraphModel = sgv.get("model")
	for iid in IDS:
		if not model.get_item(iid).is_empty():
			model.remove_item(iid)
