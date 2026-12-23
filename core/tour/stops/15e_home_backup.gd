extends TourStop

## F-061: backup power for a house. Its 100 A panel in 3D, a power cut that stops the gas
## furnace (it needs electricity for its blower), a portable generator on its pad, an
## interlock, and the outage test: the same cold week with no backup, a generator and a
## battery, side by side. Runs on the demo house, never on a real one.

var _pid := ""
var _ui: Node = null
var _win: Node = null


func _init() -> void:
	id = "home_backup"
	added = "2026-12-22"
	title = "Keep the heat on in a power cut"
	chapter = "Build"
	summary = "A house's panel in 3D, a generator, an interlock and the furnace that needs power to heat; then a cold week tried three ways."
	how = PackedStringArray(["Home designer → Services: the panel's directory, Its own utility service, the backup gear",
		"Place for me puts the meter, inlet, pad and generator where the rules allow",
		"Walk up to the panel and press Interact: the door opens, breakers switch",
		"Home power card: start the generator, the main breaker off, move to generator",
		"Outage test…: the same cold week with no backup, a generator or a battery, and a sheet for an electrician"])
	action = "interact"
	world = "mtvernon"
	budget_s = 95.0
	hour = 13.0
	hide_trees_if_blocked = true
	blurb = ("A gas furnace needs electricity for its blower and igniter, so a power cut also stops the heat. " +
		"The house's panel is drawn as it stands, each circuit's cable on its own breaker and the directory typed " +
		"from the real label. Outside go the meter, a 240 V inlet, a pad and a generator with its cord, checked " +
		"against the distance rules. With its own utility service the house runs on the grid or the backup, never " +
		"both: in an outage someone starts the generator, turns the main off and moves the interlock, and the " +
		"furnace's circuit comes back. The outage test runs the same cold week three ways and writes a worksheet " +
		"for an electrician. Every number says whether it was typed, a sample or an estimate.")


func _panel_node(ctx: TourContext) -> Node3D:
	for n: Node in ctx.tree().get_nodes_in_group("vehicle_walk_in"):
		if n is Node3D and n.has_method("open_directory") and str(n.call("_find_prop_id")) == _pid:
			return n as Node3D
	return null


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
	ctx.klass("DesignerRegistry").call("open", "building", ctx.tree(), {"prop_id": _pid})
	await ctx.wait(1.5)
	var layer := ctx.main.get_node_or_null("UILayer/HomeDesignerLayer")
	_ui = layer.get_node_or_null("HomeDesignerModal") if layer != null else null
	if not ctx.require(_ui != null, "the house designer"):
		return
	# a furnace in the first room, the backup gear, an interlock, the wiring, its own service
	var rooms: Array = ctx.klass("HouseRooms").call("rooms", _ui.call("doc"))
	for r: Dictionary in rooms:
		if int(r.get("storey", 0)) == 0 and not bool(r.get("zone", false)):
			_ui.call("_on_furnish_place", "module:furnace", r["point"], 0.0)
			break
	_ui.call("set_tool", "services")
	await ctx.wait(0.5)
	var sp: Object = _ui.get("_svc")
	if not ctx.require(sp != null, "the services panel"):
		return
	sp.call("place_for_me")
	await ctx.wait(0.5)
	sp.call("_on_transfer", "interlock")
	sp.call("wire_house")
	await ctx.wait(1.0)
	sp.call("set_service", true)
	await ctx.wait(0.5)
	ctx.caption("The panel's directory, its cables, and the backup gear outside", 3.0)
	await ctx.wait(3.0)
	if _ui.has_method("apply"):
		_ui.call("apply")
	await ctx.wait(0.8)
	if _ui.has_method("close"):
		_ui.call("close")
	await ctx.wait(1.0)
	# the panel in 3D, its door open
	var pn := _panel_node(ctx)
	if pn != null:
		var face := pn.global_transform.basis.z.normalized()
		var p := pn.global_position
		ctx.place_camera(p + face * 1.5 + Vector3(0.3, 0.1, 0.0), p)
		await ctx.wait(0.6)
		pn.call("set_open", true)
		ctx.caption("The house's 100 A panel: each circuit on its own breaker", 3.0)
		await ctx.wait(3.0)
	# the generator on its pad
	var view: Node = ctx.klass("HouseServices").call("view", ctx.main)
	var gid := str(view.call("house_power_group", _pid)) if view != null else ""
	var gn: Node3D = null
	for n: Node in ctx.tree().get_nodes_in_group("vehicle_walk_in"):
		if n is Node3D and n.has_method("pick_world") and n.has_method("refresh_lamps"):
			var g: Vector3 = n.call("pick_world", "generator")
			if g != Vector3.INF and Vector2(g.x - at.x, g.z - at.z).length() < 40.0:
				gn = n as Node3D
				ctx.place_camera(g + Vector3(4.5, 2.0, 4.5), g + Vector3(0.0, 0.4, 0.0))
				break
	ctx.caption("A gas furnace needs power for its blower: when the grid goes, so does the heat", 3.5)
	await ctx.wait(1.5)
	if view != null and gid != "":
		var t0 := float(ctx.main.call("get_absolute_hours"))
		view.call("house_set_outages", gid, [{"from_h": t0 + 0.01, "to_h": t0 + 6.0}])
		ctx.main.call("set_absolute_hours", t0 + 0.05)
		view.call("_tick_house_power", t0 + 0.05)
		await ctx.wait(2.0)
		view.call("house_power_op", gid, "gen_start")
		view.call("_tick_house_power", t0 + 0.08)
		view.call("house_power_op", gid, "main", {"closed": false})
		view.call("house_power_op", gid, "transfer", "alternate")
		view.call("house_power_op", gid, "main", {"closed": true})
		ctx.main.call("set_absolute_hours", t0 + 0.12)
		view.call("_tick_house_power", t0 + 0.12)
		if gn != null:
			gn.call("refresh_lamps")
		ctx.caption("Start the generator, main off, move the interlock: the furnace's circuit is back", 3.5)
		await ctx.wait(3.5)
	# the outage test, three ways
	ctx.klass("DesignerRegistry").call("open", "building", ctx.tree(), {"prop_id": _pid})
	await ctx.wait(1.2)
	_ui = layer.get_node_or_null("HomeDesignerModal") if layer != null else null
	if _ui != null and _ui.get("_svc") != null:
		_win = (_ui.get("_svc") as Object).call("open_outage_test")
		await ctx.wait(0.8)
		if _win != null:
			_win.call("run_now")
			ctx.caption("The same cold week three ways, and a worksheet for an electrician", 3.5)
			await ctx.wait(2.0)
			await ctx.hero(false)
			await ctx.wait(1.5)
	ctx.release_camera()


func teardown(ctx: TourContext) -> void:
	if _win != null and is_instance_valid(_win):
		var fr: Variant = _win.get("_frame")
		if fr is Object and (fr as Object).has_method("close"):
			(fr as Object).call("close")
	_win = null
	var layer := ctx.main.get_node_or_null("UILayer/HomeDesignerLayer") if ctx.main != null else null
	var ui := layer.get_node_or_null("HomeDesignerModal") if layer != null else null
	if ui != null and ui.has_method("close"):
		ui.call("close")
	_ui = null
	var main := ctx.main
	if _pid != "" and main != null:
		var view: Node = ctx.klass("HouseServices").call("view", main)
		if view != null:
			var gid := str(view.call("house_power_group", _pid))
			if gid != "":
				view.call("house_set_outages", gid, [])
		var svc := ctx.klass("HouseServices")
		if svc != null:
			svc.call("remove_all", main, _pid)
		ctx.remove_prop(_pid)
	_pid = ""
	ctx.release_camera()
