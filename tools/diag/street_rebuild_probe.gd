extends RefCounted

## Which house step rebuilds the merged street mesh (BuildingMeshes)? Places a
## plain cottage with a plan, opens the House designer on it, Applies, closes and
## deletes it, printing the street mesh RID after each step.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/diag/street_rebuild_probe.gd -Label street_probe

const HouseCheckSpot := preload("res://tools/checks/house_check_spot.gd")


func _rid(main: Node) -> String:
	var street := main.find_child("BuildingMeshes", true, false) as MeshInstance3D
	return str(street.mesh.get_rid()) if street != null and street.mesh != null else "none"


func _wait(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader := TerrainSurfaceQuery.find_terrain_loader(main)
	var player := main.get_node_or_null("Player") as Node3D
	await _wait(tree, 30)
	print("streetprobe: start %s" % _rid(main))
	var p0 := player.global_position if player != null else Vector3.ZERO
	var at := HouseCheckSpot.free_spot(main, Vector2(p0.x, p0.z))
	var l := PackedVector2Array([Vector2(-6, -3), Vector2(6, -3), Vector2(6, 1), Vector2(-2, 1),
		Vector2(-2, 6), Vector2(-6, 6)])
	var spec := HouseSync.apply_plan(BuildingPresets.cottage(), HouseDoc.from_footprint(l, 1))
	var pid := PlacedPropService.place_prepped_at(main, BuildingFeatures.MODEL_ID,
		{"record_extra": {"building_spec": spec, "collision_enabled": true}}, at.x, at.y, 0.0)
	await _wait(tree, 40)
	print("streetprobe: placed %s" % _rid(main))
	DesignerRegistry.open("building", tree, {"prop_id": pid, "loader": loader})
	await _wait(tree, 40)
	print("streetprobe: opened %s" % _rid(main))
	var ui := main.get_node_or_null("UILayer/HomeDesignerLayer/HomeDesignerModal") as HomeDesignerModal
	if ui != null:
		ui.apply()
		await _wait(tree, 40)
		print("streetprobe: applied %s" % _rid(main))
		ui.close()
		await _wait(tree, 20)
		print("streetprobe: closed %s" % _rid(main))
	if loader != null and loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", pid)
	await _wait(tree, 40)
	print("streetprobe: deleted %s" % _rid(main))
	return {"ok": true}
