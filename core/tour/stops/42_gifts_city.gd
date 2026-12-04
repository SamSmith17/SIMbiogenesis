extends TourStop

## F-041 P13: a gift station on a city street. The crew hands out tea and soup
## to people who walk past; some stop, and the ones who vibe with the camp may
## walk in and stay.


func _init() -> void:
	id = "gifts_city"
	title = "Tea for the street"
	chapter = "People"
	summary = "A gift station hands out tea and soup to people walking past, and some of them stay."
	how = PackedStringArray(["Library -> Structures -> Gift station", "Wire it to a water and a food store", "Watch the street stop"])
	button = "Place"
	added = "2026-12-03"
	updated = "2026-12-03"
	world = "berlin"
	budget_s = 40.0
	hour = 12.0
	blurb = "A trestle table, an urn and a kettle under an awning. While the camp's crew staffs it, people walking by stop for a cup, the water, food and power are billed to the station itself, and a camp that is having a good time can win a passer-by over for good."


func run(ctx: TourContext) -> void:
	ctx.caption("Tea for the street")
	await ctx.wait(4.0)
	var loader: Node = ctx.main.get_node_or_null("TerrainLoader")
	var recs: Array = loader.call("placed_prop_records") if loader != null else []
	var found := false
	for r in recs:
		if str((r as Dictionary).get("model_id", "")) == "gift_station":
			found = true
			ctx.place_camera(Vector3(float((r as Dictionary).get("x", 0.0)) + 4.0, 2.2, float((r as Dictionary).get("z", 0.0)) + 6.0),
				Vector3(float((r as Dictionary).get("x", 0.0)), 1.1, float((r as Dictionary).get("z", 0.0))))
			break
	ctx.require(found, "a gift station stands on this site")
	await ctx.wait(3.0)
	await ctx.hero()


func teardown(_ctx: TourContext) -> void:
	pass
