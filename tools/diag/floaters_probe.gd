extends RefCounted
## What is drawn high above the ground (NOT a check): loads the world as it was
## left, runs the clock at each of FLO_SPEEDS (x real time) and lists every
## visible thing near the site more than FLO_MIN_M over the terrain, with its
## node path, plus the people's and build sites' heights. Reports frame times.
##   tools\harness.ps1 -World <w> -RunScript res://tools/diag/floaters_probe.gd -Timeout 900


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var min_m := float(OS.get_environment("FLO_MIN_M")) if OS.has_environment("FLO_MIN_M") else 25.0
	var sp := OS.get_environment("FLO_SPEEDS") if OS.has_environment("FLO_SPEEDS") else "0,60,600"
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	print("floaters: terrain ready=", loader.call("is_terrain_ready"), " loaded=", loader.get("load_completed"))
	var c := SiteCentre.xz(main)
	var gc := TerrainSurfaceQuery.ground_height_at(main, c.x, c.y)
	print("floaters: site ", c, " ground ", gc, " player ", (main.get_node("Player") as Node3D).global_position)
	# FLO_BUILD=<model id>: pack up to two of them and hand them to the crew.
	if OS.has_environment("FLO_BUILD"):
		var gv := ServiceLocator.graph()
		var dir = gv.call("site_deploy")
		var n := 0
		for rec in (loader.call("placed_prop_records") as Array).duplicate():
			if str(rec.get("model_id", "")) != OS.get_environment("FLO_BUILD") or bool(rec.get("packed", false)) or n >= 2:
				continue
			n += 1
			await loader.call("set_prop_packed", str(rec["id"]), true)
			print("floaters: packed ", rec["id"], " -> queue ", dir.call("queue_item", "prop", str(rec["id"]), "deploy"))
	var total := 0
	for s in sp.split(","):
		var x := float(s)
		main.set("time_scale", x / 3600.0)
		var frames: Array = []
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < 25000:
			var f0 := Time.get_ticks_usec()
			await tree.process_frame
			frames.append(float(Time.get_ticks_usec() - f0) / 1000.0)
		frames.sort()
		print("floaters: at %sx frame median %.1f ms p95 %.1f max %.1f" % [s, frames[frames.size() / 2], frames[int(frames.size() * 0.95)], frames[-1]])
		var found := _scan(main, c, min_m)
		total += found.size()
		for l in found.slice(0, 60):
			print("  FLOATING ", l)
		print("floaters: at %sx %d thing(s) over %.0f m up" % [s, found.size(), min_m])
		for n in tree.get_nodes_in_group("npc_avatars"):
			var a := n as Node3D
			print("  avatar ", a.name, " vis ", a.is_visible_in_tree(), " ", a.global_position, " ground ", TerrainSurfaceQuery.ground_height_at(main, a.global_position.x, a.global_position.z))
		for r in loader.call("placed_prop_records"):
			if r.has("build_run") or r.has("build_state"):
				var node := PlacedPropRuntime.find_by_prop_id(main, str(r["id"]))
				print("  building ", r["id"], " ", r.get("model_id"), " rec ground_y ", r.get("ground_y"), " node y ", node.global_position.y if node != null else NAN)
	main.set("time_scale", 0.0)
	return {"ok": true, "floating": total}


func _scan(main: Node, c: Vector2, min_m: float) -> Array:
	var out: Array = []
	var stack: Array = [main]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is SubViewport or n is CanvasLayer or n is Camera3D:
			continue
		if n is Node3D and not (n as Node3D).visible:
			continue
		for k in n.get_children():
			stack.append(k)
		if not (n is GeometryInstance3D):
			continue
		var g := n as GeometryInstance3D
		var bb := g.global_transform * g.get_aabb()
		var p := bb.get_center()
		if Vector2(p.x, p.z).distance_to(c) > 400.0 or bb.size.length() > 150.0:
			continue
		var h := bb.position.y - TerrainSurfaceQuery.ground_height_at(main, p.x, p.z)
		if h > min_m:
			out.append("%.0f m up at %s size %s: %s" % [h, p, bb.size, main.get_path_to(g)])
	return out
