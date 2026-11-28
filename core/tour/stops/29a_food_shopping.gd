extends TourStop

## Food shopping: real products (Open Food Facts, a catalog that ships with
## the game) planned for people x days, with cost, calories and the packaging
## they will leave. A Supply Store is seeded on the graph and removed again.

const STORE_ID := "tour_food_store"

var _sgv: Node = null
var _panel: Node = null


func _init() -> void:
	id = "food_shopping"
	added = "2026-11-28"
	title = "Shopping for real food"
	chapter = "Systems"
	summary = "Plan the food for N people for N days: real products, cost, calories and the waste they leave."
	how = PackedStringArray(["Select a Supply Store on the graph → Shopping list…",
		"Type the people and days, pick a menu, Plan the list",
		"Order lands the products in the store; their packaging goes to the typed bins"])
	button = "Shopping list…"
	world = "burningman"
	budget_s = 45.0
	hour = 13.0
	blurb = ("Store-bought food is real products from Open Food Facts, each with its " +
		"price estimate, calories, nutrients and packaging. The shopping list plans " +
		"what to buy for the people and days you type, totals its cost and kcal, and " +
		"says how much plastic, metal, glass and card it will leave. Ordering puts the " +
		"products in the store, and people eat them by their calories.")


func run(ctx: TourContext) -> void:
	_sgv = ctx.main.find_child("SystemGraphView", true, false)
	if not ctx.require(_sgv != null, "the graph view is up"):
		return
	var model: Object = _sgv.get("model")
	model.call("add_item", {"id": STORE_ID, "type": "resource", "x": 80.0, "y": 80.0,
		"width": 90.0, "height": 100.0, "specs": {"name": "Supply Store",
		"resource_kind": "packaged_food", "capacity_qty": 300.0,
		"capacity_unit": "kg", "level": 0.2}})
	await ctx.frames(4)
	if not await ctx.open_graph():
		ctx.require(false, "the graph opened")
		return
	await ctx.wait(1.0)
	_sgv.call("focus_graph_item", STORE_ID)
	ctx.graph_select(STORE_ID)
	await ctx.wait(1.0)
	var btn := HarnessInput.find_button_revealing(_sgv, "Shopping list…")
	if btn != null:
		var q := btn.get_parent()
		while q != null:
			if q is ScrollContainer:
				(q as ScrollContainer).ensure_control_visible(btn)
			q = q.get_parent()
		await ctx.frames(4)
		await ctx.click_at(HarnessInput.center_of(btn))
	else:
		ctx.note("no Shopping list… button; opened through the view")
		_sgv.call("open_food_shopping", STORE_ID)
	await ctx.wait(0.8)
	_panel = _sgv.get_node_or_null("FoodShoppingPanel")
	if not ctx.require(_panel != null, "the shopping panel opened"):
		return
	(_panel.get("people_spin") as SpinBox).value = 10
	(_panel.get("days_spin") as SpinBox).value = 7.0
	ctx.caption("Ten people for a week", 2.5)
	await ctx.wait(1.5)
	await ctx.click_button("Plan the list")
	await ctx.wait(1.0)
	var lines: Array = _panel.call("lines")
	ctx.require(lines.size() >= 3, "the list has real products")
	ctx.caption("Real products: cost, calories, nutrients, and the packaging each leaves", 4.0)
	await ctx.wait(3.0)
	await ctx.hero()
	await ctx.click_button("Order")
	ctx.caption("Order: the products land in the store, their packaging heads for the bins", 3.5)
	await ctx.wait(3.5)


func teardown(ctx: TourContext) -> void:
	if _panel != null and is_instance_valid(_panel):
		var fr: Variant = _panel.get("frame")
		if fr is Node and bool((fr as Node).get("visible")) and (fr as Node).has_method("close"):
			(fr as Node).call("close")
	if _sgv != null and is_instance_valid(_sgv):
		var model: Object = _sgv.get("model")
		if model != null and not (model.call("get_item", STORE_ID) as Dictionary).is_empty():
			model.call("remove_item", STORE_ID)
	ctx.close_graph()
