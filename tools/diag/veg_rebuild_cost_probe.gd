extends RefCounted

## What redrawing the vegetation costs after one planting, piece by piece (the
## sandbox): tools\harness.ps1 -World walton -RunScript res://tools/diag/veg_rebuild_cost_probe.gd
## Plants env VRC_MIX (default new_england) first, so its floor and rocks count.


func run(main: Node, _harness: Node) -> Dictionary:
	var ld: Node = main.find_child("TerrainLoader", true, false)
	main.set("time_scale", 0.0)
	var p := (main.get_node("Player") as Node3D).global_position
	var c := Vector2(p.x, p.z) + Vector2(0.0, -150.0)
	_stage(ld, "as saved")
	var t := Time.get_ticks_msec()
	var mix := VegMix.preset(OS.get_environment("VRC_MIX") if OS.has_environment("VRC_MIX") else "new_england")
	ld.call("set_paint_mix", mix)
	print("vrc set_paint_mix %d ms" % (Time.get_ticks_msec() - t))
	t = Time.get_ticks_msec()
	var n := int(ld.call("populate_vegetation", VegetationPaint.circle_polygon(c, 60.0, 40), {"mix": mix, "seed": 3, "density": 1.0}))
	print("vrc populate %d plants %d ms" % [n, Time.get_ticks_msec() - t])
	_stage(ld, "with the mix")
	_stage(ld, "again")
	t = Time.get_ticks_msec()
	ld.call("place_single_vegetation", "viburnum", c.x, c.y, {})
	print("vrc one shrub %d ms" % (Time.get_ticks_msec() - t))
	for i in 30:
		await main.get_tree().process_frame
	return {"ok": true}


func _stage(ld: Node, tag: String) -> void:
	var layer: Object = ld.get("_vegetation_layer")
	var auto: Object = ld.get("_auto_veg_layer")
	var bulks: Array = [layer.get("bulk")]
	if auto != null:
		bulks.append(auto.get("bulk"))
	var counts := []
	for b: Dictionary in bulks:
		var k := 0
		for s: String in b:
			k += (b[s] as Array).size()
		counts.append(k)
	var settings: Dictionary = ld.call("_auto_veg_runtime_settings")
	var terrain: Node3D = ld.get("_main").get_node("Terrain")
	var gy := Callable(ld, "_ground_height_at")
	var t := Time.get_ticks_usec()
	if ld.has_method("_ensure_sward"):
		ld.call("_ensure_sward")
	var a := Time.get_ticks_usec()
	VegetationRuntime.rebuild(terrain, layer, gy, false, settings)
	var b2 := Time.get_ticks_usec()
	VegFloorMoss.build(bulks)
	var b3 := Time.get_ticks_usec()
	VegForestFloor.build(bulks)
	var b4 := Time.get_ticks_usec()
	var ex: Callable = ld.call("veg_point_excluded_callable")
	var b5 := Time.get_ticks_usec()
	VegDeadwood.rebuild(terrain, bulks, gy, settings, ex)
	var b6 := Time.get_ticks_usec()
	print("vrc cache ", VegAssetCache.stats())
	print("vrc %s: records %s | sward %d, plants %d, moss %d, floor %d, exclusions %d, deadwood %d ms" % [tag, counts,
		(a - t) / 1000, (b2 - a) / 1000, (b3 - b2) / 1000, (b4 - b3) / 1000, (b5 - b4) / 1000, (b6 - b5) / 1000])
