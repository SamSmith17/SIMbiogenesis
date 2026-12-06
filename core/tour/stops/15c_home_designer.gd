extends TourStop

## F-043: the home designer. A house drawn as a plan (walls, rooms, doors,
## windows, fixtures), its wiring and plumbing laid in the wall cavities, and the
## x-ray key that shows them through the walls.

var _pid := ""
var _held := false


func _init() -> void:
	id = "home_designer"
	added = "2026-12-05"
	title = "Design a home"
	chapter = "Build"
	summary = "Draw a house as a plan, wire and plumb it, then hold a key to see its services through the walls."
	how = PackedStringArray(["Library → Designers → Houses, or click a house and Edit this house",
		"Draw walls, rooms, doors and windows on the plan; add storeys and stairs",
		"Services tool: outlets, switches, lights, a panel, taps, drains and vents; runs follow the wall cavities",
		"Systems / As built: the graph shows only this house",
		"Hold the x-ray key beside a house to see the wiring and pipes through its walls"])
	action = "xray_peek"
	world = "mtvernon"
	budget_s = 70.0
	hour = 13.0
	hide_trees_if_blocked = true
	blurb = ("A house is a plan: walls with a thickness, rooms found from them, doors and windows in the walls, " +
		"storeys, stairs and floors open to below. Apply writes it into the placed house, and you can walk in. " +
		"Outlets, a panel with its circuits, taps, drains and vents are graph items that live in the walls: their " +
		"wires and pipes run through the cavities and floors, a drain falls its two percent, a breaker trips on a " +
		"short. The graph's Systems view shows only the house, and holding the x-ray key lets you see all of it " +
		"through the walls.")


func run(ctx: TourContext) -> void:
	var demo := ctx.klass("HouseDemo")
	if not ctx.require(demo != null and ctx.player != null and ctx.loader != null, "the world and the house demo"):
		return
	var at := ctx.find_flat(ctx.player_xz() + Vector2(14.0, 6.0), 9.0, 200.0, 10.0)
	var made: Variant = demo.call("place", ctx.main, at.x, at.z)
	if not ctx.require(made is Dictionary and not (made as Dictionary).is_empty(), "a house placed"):
		return
	_pid = str((made as Dictionary)["prop_id"])
	await ctx.wait(1.0)
	var gy := ctx.ground_y(at.x, at.z)
	# The plan in the designer.
	var err: Variant = ctx.klass("DesignerRegistry").call("open", "building", ctx.tree(), {"prop_id": _pid})
	await ctx.wait(1.5)
	ctx.caption("A house is a plan: walls, rooms, doors and windows drawn to scale", 3.0)
	await ctx.wait(3.5)
	var layer := ctx.main.get_node_or_null("UILayer/HomeDesignerLayer")
	var ui := layer.get_node_or_null("HomeDesignerModal") if layer != null else null
	if ui != null and ui.has_method("close"):
		ui.call("close")
	await ctx.wait(0.8)
	# Outside, then inside beside the plumbing wall.
	ctx.place_camera(Vector3(at.x + 13.0, gy + 2.2, at.z + 12.0), Vector3(at.x, gy + 1.2, at.z))
	ctx.caption("Placed in the world: walk right in", 3.0)
	await ctx.wait(3.0)
	ctx.player.global_position = Vector3(at.x - 2.2, gy + 0.7, at.z + 1.0)
	ctx.release_camera()
	await ctx.wait(0.6)
	ctx.aim_player_at(Vector3(at.x - 4.7, gy + 1.0, at.z - 2.0))
	ctx.caption("Wiring and plumbing sit in the walls and under the floor", 3.0)
	await ctx.wait(2.5)
	_held = HarnessInput.action_key("xray_peek", true)
	await ctx.wait(1.0)
	ctx.caption("Hold %s: outlets, pipes and the drain show through the walls" % ctx.key_label("xray_peek"), 3.0)
	await ctx.wait(2.0)
	await ctx.hero(true)
	await ctx.wait(1.0)
	HarnessInput.action_key("xray_peek", false)
	_held = false
	await ctx.wait(0.8)


func teardown(ctx: TourContext) -> void:
	if _held:
		HarnessInput.action_key("xray_peek", false)
		_held = false
	var main := ctx.main
	if _pid != "" and main != null:
		var svc := ctx.klass("HouseServices")
		if svc != null:
			svc.call("remove_all", main, _pid)
		ctx.remove_prop(_pid)
	_pid = ""
	ctx.release_camera()
