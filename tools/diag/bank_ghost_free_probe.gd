extends RefCounted
## Does freeing a ghosted battery bank model make the renderer report
## "Parameter material is null"? RunScript, sandbox only:
##   tools\harness.ps1 -World walton -RunScript res://tools/diag/bank_ghost_free_probe.gd -Label bank_ghost
## Prints "ghosterr: <step>: N engine errors".

var _h: Node = null


func _wait(tree: SceneTree, secs: float) -> void:
	await tree.create_timer(secs, true, false, true).timeout


func _errs(tag: String) -> void:
	var rep: Variant = _h.get("_report") if _h != null else null
	var n := ((rep as Object).get("engine_errors") as Array).size() if rep != null else -1
	print("ghosterr: %s: %d engine errors" % [tag, n])


func _errs_n() -> int:
	var rep: Variant = _h.get("_report") if _h != null else null
	return ((rep as Object).get("engine_errors") as Array).size() if rep != null else -1


func _model(main: Node, at: Vector3, model_id: String, extras: Dictionary) -> Node3D:
	var m := ModelCatalog.instantiate(model_id, extras)
	main.add_child(m)
	m.global_position = at
	return m


func run(main: Node, harness: Node) -> Dictionary:
	_h = harness
	var tree := main.get_tree()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var t0 := Time.get_ticks_msec()
	while not bool(loader.get("load_completed")) and Time.get_ticks_msec() - t0 < 600000:
		await _wait(tree, 1.0)
	await _wait(tree, 2.0)
	var player := main.get_node_or_null("Player") as Node3D
	var at := player.global_position + Vector3(6, 0, -6)
	var fk: Dictionary = FirstArrivalKit.template().get("kit", {})
	var cases := {
		"bank": [FirstArrivalKit.BATTERY_MODEL, {"battery_bank_spec": FirstArrivalKit.battery_bank(fk)}],
		"controller": [FirstArrivalKit.CONTROLLER_MODEL, {"controller_spec": FirstArrivalKit.controller_preset(fk)}],
	}
	_errs("start")
	for label in cases:
		var c: Array = cases[label]
		var plain := _model(main, at, str(c[0]), c[1])
		await _wait(tree, 1.0)
		plain.queue_free()
		await _wait(tree, 1.0)
		_errs("%s plain freed" % label)
		var g := _model(main, at, str(c[0]), c[1])
		PlacedPropRuntime._apply_generic_ghost(g, 0.3)
		await _wait(tree, 1.0)
		_errs("%s ghosted" % label)
		g.queue_free()
		await _wait(tree, 1.0)
		_errs("%s ghosted freed" % label)
	# The bank's materials, by kind, on a ghosted copy.
	var probe := _model(main, at, FirstArrivalKit.BATTERY_MODEL, cases["bank"][1])
	var kinds := {}
	for mi in probe.find_children("*", "GeometryInstance3D", true, false):
		var gi := mi as GeometryInstance3D
		var k := gi.get_class()
		if gi.material_override != null:
			k += "+override(%s)" % gi.material_override.get_class()
		if gi is MeshInstance3D and (gi as MeshInstance3D).mesh != null:
			var m := (gi as MeshInstance3D).mesh
			for s in m.get_surface_count():
				var sm := m.surface_get_material(s)
				k += " s%d:%s" % [s, sm.get_class() if sm != null else "none"]
		kinds[k] = int(kinds.get(k, 0)) + 1
	for k in kinds:
		print("ghosterr: node kind %s x%d" % [k, int(kinds[k])])
	probe.queue_free()
	return {"ok": true}
