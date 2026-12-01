extends RefCounted

## Where are Walton's people? (sandbox, read-only)
##   tools\harness.ps1 -World walton -RunScript res://tools/diag/walton_people_probe.gd -Timeout 600
## Prints the deploy schedule's events, the vehicle arrivals, the bridge's away camps, the
## agent count the bridge hands the renderers, and the festival state, so the tour can be
## made to start with people on site.


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	for _i in 120:
		await tree.process_frame
	var sl: Variant = tree.root.get_node_or_null("ServiceLocator")
	var graph: Node = ServiceLocator.graph()
	var out := {}
	print("probe: day_time %.2f abs %.2f" % [float(main.get("day_time")), float(main.call("get_absolute_hours"))])
	if graph == null:
		print("probe: no graph")
		return {"ok": false}
	var dir: Variant = graph.call("site_deploy")
	if dir != null:
		var evs: Array = dir.call("events")
		print("probe: %d deploy events" % evs.size())
		for e in evs:
			print("probe:   ", JSON.stringify(e))
		print("probe: people present now = ", dir.call("people_present_at", float(main.call("get_absolute_hours"))))
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	if loader != null and loader.has_method("vehicle_arrivals"):
		var arr: Array = loader.call("vehicle_arrivals")
		print("probe: %d scheduled vehicle drives" % arr.size())
		for a in arr:
			print("probe:   ", JSON.stringify(a).substr(0, 160))
	var bridge: Variant = graph.get("_npc_population")
	print("probe: bridge ", bridge != null, "  npcs_enabled ", NpcDisplayPrefs.npcs_enabled)
	if bridge != null:
		print("probe: away camps = ", JSON.stringify(bridge.call("away_camps")))
		print("probe: agent dots = ", (bridge.call("agent_dots") as Array).size())
	print("probe: festival mode active = ", main.call("festival_mode_active") if main.has_method("festival_mode_active") else "?")
	print("probe: sl ", sl != null)
	return {"ok": true}
