extends RefCounted
## What one crew build costs the main thread when it starts and ends (NOT a
## check): per kind of packable prop on the site, cutting it into pieces,
## planning, and packing / unpacking it through the loader.
##   tools\harness.ps1 -World <w> -RunScript res://tools/diag/build_start_cost_probe.gd -Timeout 600

func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	main.set("time_scale", 0.0)
	for i in 200:
		await tree.process_frame
	var seen := {}
	for rec in (loader.call("placed_prop_records") as Array).duplicate():
		var mid := str(rec.get("model_id", ""))
		if seen.has(mid) or PlacedPropRuntime.packed_spec_for_record(rec).is_empty():
			continue
		seen[mid] = true
		var id := str(rec["id"])
		var line := "%-28s" % mid
		var t := Time.get_ticks_usec()
		var root: Node3D = null
		if mid != PalletRackBuilder.MODEL_ID:
			root = StructureUnits.units_node(rec, Vector3.ONE * ModelCatalog.resolved_scale(mid, float(rec.get("scale", 1.0))), null)
		line += " cut %7.1f" % _ms(t)
		if root != null:
			var u: Dictionary = root.get_meta("units", {})
			t = Time.get_ticks_usec()
			PalletRackBuildPlan.plan_units(u, 6, {"yard_side": "-z"})
			line += " plan %6.1f (%d pieces)" % [_ms(t), u.size()]
			root.free()
		var was := bool(rec.get("packed", false))
		for k in 2:
			t = Time.get_ticks_usec()
			loader.call("set_prop_packed", id, not was if k == 0 else was)
			line += " | %s %6.1f" % ["flip" if k == 0 else "back", _ms(t)]
			var worst := 0.0
			for i in 8:
				t = Time.get_ticks_usec()
				await tree.process_frame
				worst = maxf(worst, _ms(t))
			line += " then worst frame %6.1f" % worst
		print("buildcost: ", line, " ms")
	return {"pass": true}


func _ms(t: int) -> float:
	return (Time.get_ticks_usec() - t) / 1000.0
