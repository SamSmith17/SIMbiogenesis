extends RefCounted

## Show people in a climelapse, on a real world (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/climelapse_people_check.gd
## Off hides the bodies for the shot and puts them back. On draws someone for
## a camera stood next to them, steps the population an hour forward, and
## puts the roster, the settlement log and the seat claims back.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("clim-people %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _drawn(host: Node, crowd: Node) -> int:
	var n := 0
	if host != null and is_instance_valid(host):
		for c in host.get_children():
			if c is Node3D and (c as Node3D).visible:
				n += 1
	if crowd != null and is_instance_valid(crowd) and crowd.visible:
		for c2 in crowd.get_children():
			if c2 is MultiMeshInstance3D:
				var mm: MultiMesh = (c2 as MultiMeshInstance3D).multimesh
				if mm != null:
					n += mm.visible_instance_count
	return n


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await _settle(tree, 40)
	var gv: Node = main.get_node_or_null("UILayer/SystemGraphView")
	_ok(gv != null, "the graph view is up")
	if gv == null:
		return {"ok": false, "fails": _fails}
	if gv.has_method("_ensure_npc_host"):
		gv.call("_ensure_npc_host")
	if gv.has_method("_ensure_crowd_renderer"):
		gv.call("_ensure_crowd_renderer")
	var bridge: Object = gv.call("npc_population_bridge") if gv.has_method("npc_population_bridge") else null
	_ok(bridge != null, "the population bridge exists")
	if bridge == null:
		return {"ok": false, "fails": _fails}
	var has_people := false
	for _w in 20:
		has_people = bool(bridge.call("has_pop_driven")) if bridge.has_method("has_pop_driven") else false
		if has_people:
			break
		await _settle(tree, 15)
	if gv.has_method("_ensure_npc_host"):
		gv.call("_ensure_npc_host")
	if gv.has_method("_ensure_crowd_renderer"):
		gv.call("_ensure_crowd_renderer")
	await _settle(tree, 5)
	var host: Node = main.get_node_or_null("NpcPopulationHost")
	var crowd: Node = main.get_node_or_null("CrowdRenderer")
	print("clim-people: pop-driven %s, host %s, crowd %s" % [has_people, host != null, crowd != null])

	var h0 := float(main.call("get_absolute_hours"))
	var opts := ClimelapseExportOptions.normalize({
		"people": false,
		"start_abs": h0,
		"end_abs": h0 + 2.0,
		"hours_per_second": 2.0,
		"fps": 30,
	})
	var off := ClimelapsePeople.new(opts)
	var host_was := false
	var crowd_was := false
	if host != null:
		host_was = host.visible
	if crowd != null:
		crowd_was = crowd.visible
	off.begin(main)
	await _settle(tree, 3)
	if host != null:
		_ok(not host.visible, "people off hides the full-tier bodies")
	if crowd != null:
		_ok(not crowd.visible, "people off hides the crowd")
	off.end(main)
	await _settle(tree, 3)
	if host != null:
		_ok(not bool(host.call("film_active")), "the full-tier film flag lifts")
		_ok(host.visible == host_was, "full-tier visibility is back (%s)" % host.visible)
	if crowd != null:
		_ok(not bool(crowd.call("film_active")), "the crowd film flag lifts")
		_ok(crowd.visible == crowd_was, "crowd visibility is back (%s)" % crowd.visible)

	if not has_people:
		_ok(true, "this world has no pop-driven camp, so the step is not run")
		return {"ok": _fails.is_empty(), "fails": _fails}

	var before := JSON.stringify(bridge.call("snapshot_all", 0.0))
	var seq := int(bridge.settlement_log()._seq)
	var reg: Object = bridge.call("_find_registry", main) if bridge.has_method("_find_registry") else null
	var claims := JSON.stringify(reg.claim_snapshot()) if reg != null and reg.has_method("claim_snapshot") else ""
	opts["people"] = true
	var on := ClimelapsePeople.new(ClimelapseExportOptions.normalize(opts))
	on.begin(main)
	var cam := Camera3D.new()
	main.add_child(cam)
	var at := Vector3.ZERO
	var dots: Array = bridge.call("agent_dots") if bridge.has_method("agent_dots") else []
	if not dots.is_empty() and dots[0] is Dictionary:
		var p: Vector2 = (dots[0] as Dictionary).get("pos", Vector2.ZERO)
		at = Vector3(p.x, 0.0, p.y)
	elif main.get_viewport() != null and main.get_viewport().get_camera_3d() != null:
		at = main.get_viewport().get_camera_3d().global_position
	cam.global_position = at + Vector3(6.0, 2.0, 6.0)
	cam.look_at(at + Vector3(0.0, 1.5, 0.0))
	# Half a minute: far enough that the step is real, near enough that they
	# are still beside the camera.
	var t1 := h0 + 0.5 / 60.0
	on.step(main, t1, cam)
	var dots2: Array = bridge.call("agent_dots") if bridge.has_method("agent_dots") else []
	if not dots2.is_empty() and dots2[0] is Dictionary:
		var p2: Vector2 = (dots2[0] as Dictionary).get("pos", Vector2.ZERO)
		at = Vector3(p2.x, 0.0, p2.y)
		cam.global_position = at + Vector3(6.0, 2.0, 6.0)
		cam.look_at(at + Vector3(0.0, 1.5, 0.0))
		on.step(main, t1, cam)
	await _settle(tree, 6)
	var drawn := _drawn(host, crowd)
	_ok(drawn > 0, "someone is drawn for the shot camera (%d)" % drawn)
	_ok(bool(bridge.get("_film_mode")), "the step is a film (the world is not written)")
	on.end(main)
	cam.queue_free()
	await _settle(tree, 2)
	var after := JSON.stringify(bridge.call("snapshot_all", 0.0))
	_ok(before == after, "the roster is back (%d -> %d bytes)" % [before.length(), after.length()])
	_ok(int(bridge.settlement_log()._seq) == seq, "the settlement log was not written")
	if reg != null and reg.has_method("claim_snapshot"):
		_ok(JSON.stringify(reg.claim_snapshot()) == claims, "seat claims are back")
	_ok(not bool(bridge.get("_film_mode")), "film mode is off")
	_ok(not bool(gv.get("_people_tick_suspended")), "the ambient people tick is back")
	if host != null:
		_ok(not bool(host.call("film_active")), "the bodies follow the player camera again")
	return {"ok": _fails.is_empty(), "fails": _fails}
