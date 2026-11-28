extends TourStop

## The Network Designer: the camp's network (uplink, router, Home Assistant
## server, switches, PoE, access points, boards) designed, powered and costed,
## with checks that say what is wrong and fix it.


func _init() -> void:
	id = "netlab"
	added = "2026-11-26"
	title = "Network Designer"
	chapter = "Build"
	summary = "Design the camp's network: internet uplink, router, Home Assistant server, switches, PoE and access points, wired up, powered and costed, with checks that explain and fix."
	how = PackedStringArray(["Library → Designers → Network",
		"Design it for me…: say how the camp gets online and what needs connecting",
		"Add device, then drag from a port to another port to run a cable",
		"Checks: Why? explains, Fix lets the designer solve it",
		"Apply to site: every device becomes a load on the graph, its watts on the battery"])
	button = "Network"
	world = "burningman"
	budget_s = 40.0
	hour = 14.0
	blurb = ("A reduced set of the Ubiquiti gear camps actually use (UniFi and UISP), Starlink, LTE and " +
		"generic routers, switches, servers and boards. The designer works out which port powers what over PoE " +
		"(and refuses passive 24 V into a plain port), every switch's PoE budget, what each device draws at the " +
		"wall through its adapter, what reaches the server and the internet, and what one failure takes down. " +
		"The diagram reads like a maker's wiring sheet; the studio stands the gear on a shelf and a mast; the " +
		"build list prices it. Applied to the site, the network is a load on the graph like any other.")


func run(ctx: TourContext) -> void:
	var main := ctx.main
	if not ctx.require(main != null and main.has_method("open_netlab"), "Main hosts the designer"):
		return
	var ui: Variant = main.call("open_netlab", {})
	await ctx.wait(1.5)
	if not ctx.require(ui != null and is_instance_valid(ui) and bool((ui as CanvasItem).visible), "the designer opened"):
		return
	ui.call("run_wizard", {"name": "Camp network", "uplink": "gen_starlink_std", "prefer": "unifi",
		"things": [{"kind": "server"}, {"kind": "this_computer"}, {"kind": "camera"}, {"kind": "board"}, {"kind": "board"}, {"kind": "board"}]})
	ctx.caption("Design it for me: Starlink, a Home Assistant server, a camera and three boards", 3.0)
	await ctx.wait(3.5)
	ui.call("set_tab", 1)
	ctx.caption("The gear on a shelf and a mast, cabled up, PoE in yellow", 3.0)
	await ctx.wait(3.0)
	ui.call("set_tab", 2)
	ctx.caption("What to buy, and what it costs the battery to run all night", 3.0)
	await ctx.wait(3.0)
	ui.call("set_tab", 0)
	ctx.caption("The wiring diagram: every cable, PoE run and power brick", 3.0)
	await ctx.wait(1.5)
	await ctx.hero()
	await ctx.wait(1.0)


func teardown(ctx: TourContext) -> void:
	var main := ctx.main
	if main != null and main.get("netlab_ui") != null and is_instance_valid(main.get("netlab_ui")):
		(main.get("netlab_ui") as Node).call("close")
