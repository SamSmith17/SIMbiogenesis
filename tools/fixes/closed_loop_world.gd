extends RefCounted

## Build a whole-system design INTO a world: the graph, its 3D twins as packed
## kits, the people's vehicles, a gate, a cargo container, the spaces people
## use, the day's chores and an arrive -> deploy schedule, so the player can
## watch the crew drive in, unload, build the site and then run it.
##
##   $env:SYSDESIGN = "bombay_ten"      # core/simkit/designs/<name>.json
##   tools\harness.ps1 -World <new world id> -RunScript res://tools/fixes/closed_loop_world.gd            # dry run
##   tools\harness.ps1 -World <new world id> -RunScript res://tools/fixes/closed_loop_world.gd -Persist   # keep it
##
## Meant for a world made for it (tools/sysdesign/create_world.gd): it clears
## the graph and removes every prop an earlier run of it placed. Positions in
## the design's "world" block are metres east / south of the site marker.
## The work is SiteBlueprintApplier's (core/blueprints, F-041 P15); this file
## only decides the order and the opening (vehicles, gate, schedule).

const Site := preload("res://core/simkit/simkit_site.gd")
const TAG := "sysdesign"

var main: Node
var sgv: Node
var loader: Node
var model: GraphModel
var ap: SiteBlueprintApplier      # does the placing (core/blueprints)
var centre := Vector2.ZERO
var ids := {}
var notes: Array = []
var kits: Array = []          # [{pid, x, z, yaw, stow, cat}]


func run(p_main: Node, _harness: Node) -> Dictionary:
	main = p_main
	for i in 30:
		await main.get_tree().process_frame
	var design_name := OS.get_environment("SYSDESIGN")
	if design_name.is_empty():
		design_name = "bombay_ten"
	var design := Site.load_design(design_name)
	var world: Dictionary = design.get("world", {})
	sgv = ServiceLocator.graph()
	loader = main.find_child("TerrainLoader", true, false)
	if design.is_empty() or world.is_empty() or sgv == null or loader == null:
		print("closed_loop_world: design, graph view or terrain loader missing")
		return {"ok": false}
	model = sgv.get("model")
	# In memory only: the build must not run on the player's testing switches.
	PopTestPrefs.reset_defaults()
	NpcDisplayPrefs.force_npcs_for_session(true)
	main.set("time_scale", 0.0)
	centre = SiteCentre.xz(main)
	ap = SiteBlueprintApplier.new()
	ap.setup(main, TAG)
	# The applier's lists ARE ours (arrays are shared): twins and PV append kits.
	kits = ap.kits
	notes = ap.notes

	_remove_earlier_build()
	var sd: Object = sgv.call("site_deploy")
	sd.call("clear")
	await _frames(5)

	# 1. The graph (the same build the year run assessed) and the date.
	var start: Dictionary = (design.get("start", {}) as Dictionary).duplicate()
	start["hour"] = float(world.get("start_hour", 8.0))
	design["start"] = start
	var built := Site.apply(main, sgv, design)
	if not bool(built.get("ok", false)):
		for e in (built.get("errors", []) as Array):
			print("closed_loop_world: build error: ", e)
		return {"ok": false}
	ids = built["ids"]
	ap.ids = ids
	var t0 := float(built["start_abs"])
	await Site.ensure_weather(main, t0)
	sgv.get("_resource_flow").call("clear_timelines")
	print("closed_loop_world: graph built, %d items, %d wires" % [model.items.size(), model.connections.size()])

	# 2. The gate, the vehicles people arrive and live in, the container.
	ap.place_gate(world)
	var vehicle_ids: Array = []
	for vid in await ap.place_vehicles(world):
		if not str(vid).is_empty():
			vehicle_ids.append(vid)
	var container_id: String = await ap.place_container(world)

	# 3. A 3D twin for every node the design places.
	for tw: Dictionary in (world.get("twins", []) as Array):
		await ap.place_twins(tw)
	for pv: Dictionary in (world.get("pv", []) as Array):
		await ap.place_pv(pv)
	for pr: Dictionary in (world.get("props", []) as Array):
		await ap.place_prop(pr)
	await _frames(10)

	# 4. The spaces people use that are not a vehicle's or a prop's.
	var bridge: Object = sgv.call("npc_population_bridge")
	for i in 240:
		if bridge != null:
			break
		await main.get_tree().process_frame
		bridge = sgv.call("npc_population_bridge")
	var n_spaces := ap.tag_spaces(bridge, design, world.get("skip_area_spaces", []))

	# 5. Everything the crew builds starts as a kit: packed where it will
	# stand, or stowed in the container with its home remembered.
	var stowed: int = await ap.pack_and_stow_kits(container_id)
	print("closed_loop_world: %d kits (%d in the container), %d vehicles, %d area spaces" % [
		kits.size(), stowed, vehicle_ids.size(), n_spaces])

	# 5b. A design with a charter (F-056) is a village that builds the rest
	# over the year: its project kits are held back from the deploy and the
	# council orders them one by one.
	var village := {}
	if VillageHost.wants(design):
		var vrt: Node = main.call("village") if main.has_method("village") else null
		if vrt == null:
			notes.append("the design has a charter but this build has no village runtime")
		else:
			village = vrt.call("start_from_design", design, ids, t0)
			print("closed_loop_world: village: %s" % str(village))

	# 6. The schedule: everybody drives in, then the crew deploys the site.
	var sched: Dictionary = await ap.schedule_arrive_deploy(vehicle_ids, t0 + 0.1, 0.25)
	var arrive_h := float(sched["arrive_h"])
	var last_park := float(sched["last_park"])
	var deploy_h := float(sched["deploy_h"])
	print("closed_loop_world: arrive at +%.2f h, last vehicle parks at +%.2f h, deploy at +%.2f h" % [
		arrive_h - t0, last_park - t0, deploy_h - t0])

	# 7. The standing chores (the machines mint their own).
	var hab_id := str((ids.get("hab", [""]) as Array)[0])
	var n_chores := 0
	if bridge != null:
		bridge.call("tick_at", model, sgv.get("_resource_flow"), main, t0)
		var board: Object = bridge.call("chore_board_for", hab_id)
		if board != null:
			for row in standing_chores(world):
				var r: Array = row
				if not str(board.call("add_chore", str(r[0]), float(r[1]), r[2])).is_empty():
					n_chores += 1
		else:
			notes.append("no chore board yet: the standing chores were not added")

	# 8. Labour is the crew's (the ledger is only the meter), saved with the world.
	ap.set_crew_labour()

	# 9. Where the player stands and how fast the clock runs when they load it.
	main.call("set_absolute_hours", t0)
	var pl: Dictionary = world.get("player", {})
	var player: Node3D = main.get_node_or_null("Player")
	if player != null and not pl.is_empty():
		var pp := _at(pl.get("at", [0, 60]))
		player.global_position = Vector3(pp.x, TerrainSurfaceQuery.ground_height_at(main, pp.x, pp.y) + 0.2, pp.y)
		var la := _at(pl.get("look_at", [0, 0]))
		player.rotation.y = atan2(-(la.x - pp.x), -(la.y - pp.y))
	# The live AutomationEngine learns the graph's rules (a load of a saved
	# world does the same).
	var insp: Variant = sgv.get("_inspector_panel")
	if insp != null and insp.has_method("sync_all_load_automations"):
		insp.call("sync_all_load_automations", model)
	sgv.set("_autosave_pending", true)
	sgv.call("_flush_graph_autosave")
	main.set("time_scale", float(world.get("time_scale", 1.0 / 60.0)))

	for n in notes:
		print("closed_loop_world: note: ", n)
	print("closed_loop_world: %d standing chores; start %s %02d:00" % [n_chores, str(design.get("name", "")), int(world.get("start_hour", 8.0))])
	return {"ok": true, "kits": kits.size(), "stowed": stowed, "vehicles": vehicle_ids.size(),
		"deploy_h": deploy_h, "t0": t0, "notes": notes, "village": village}


func _frames(n: int) -> void:
	for i in n:
		await main.get_tree().process_frame


func _at(a: Variant) -> Vector2:
	var arr: Array = a
	return centre + Vector2(float(arr[0]), float(arr[1]))


func _remove_earlier_build() -> void:
	var gone := ap.remove_earlier_build()
	if gone > 0:
		print("closed_loop_world: removed %d props of an earlier build" % gone)


## The design's standing chores as [label, hours, opts] rows (the applier's).
func standing_chores(world: Dictionary) -> Array:
	return ap.standing_chores(world)
