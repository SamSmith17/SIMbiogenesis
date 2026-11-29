extends RefCounted

## Phase 4 workshop hosts (sandbox, no -Persist):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/spaces_workshop_check.gd -Label spaces_workshop -Timeout 900
## A workshop owns a bin and a shredder. Moving the room carries them.
## Deleting the room deletes them. No workshop space is registered.

var _fails: Array = []
var _ids: Array[String] = []


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("spaces-workshop %s: %s %s" % ["PASS" if cond else "FAIL", what, detail])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var player := main.get_node_or_null("Player") as Node3D
	var origin := player.global_position if player != null else Vector3.ZERO
	var loader := main.get_node_or_null("TerrainLoader")
	var reg: SpaceRegistry = loader.get("npc_spaces") if loader != null else null
	var spec := SpaceDesign.add_host(SpaceDesign.preset("workshop_bay"), "waste_bin")
	spec = SpaceDesign.add_host(spec, "pp_shredder")
	var placed: Dictionary = SpaceHosts.place_room(main, spec, origin.x + 12.0, origin.z + 8.0)
	var room_id := str(placed.get("prop_id", ""))
	if not room_id.is_empty():
		_ids.append(room_id)
	await _frames(tree, 8)
	var room := PlacedPropService.get_prop_record(main, room_id)
	var hosts: Array = (room.get("space_spec", {}) as Dictionary).get("hosts", [])
	var children: Array = PlacedPropHosts.owned_children(PlacedPropService._layer_for_main(main), room_id)
	_ok(bool(placed.get("ok", false)) and children.size() == 2, "the workshop owns two machines",
		"%d" % children.size())
	var bin_id := ""
	var shred_id := ""
	for h in hosts:
		var hd: Dictionary = h
		var cid := str(hd.get("prop_id", ""))
		if not cid.is_empty():
			_ids.append(cid)
		if str(hd.get("model_id", "")) == "waste_bin":
			bin_id = cid
		elif str(hd.get("model_id", "")) == "pp_shredder":
			shred_id = cid
	var bin := PlacedPropService.get_prop_record(main, bin_id)
	var gid := str(bin.get("graph_item_id", ""))
	var again := PlacedPropService.seed_waste_bin(main, bin_id)
	_ok(PlacedPropHosts.is_owned(bin) and PlacedPropHosts.is_owned(PlacedPropService.get_prop_record(main, shred_id))
		and not gid.is_empty() and again == gid,
		"both children are owned and the bin's graph id is set once", gid)
	var before := float(bin.get("x", 0.0))
	PlacedPropService.move_prop_at(main, room_id, float(room.get("x", 0.0)) + 4.0, float(room.get("z", 0.0)))
	await _frames(tree, 4)
	var after := float(PlacedPropService.get_prop_record(main, bin_id).get("x", 0.0))
	_ok(after > before + 3.0, "moving the room carries the bin", "%.2f -> %.2f" % [before, after])
	var workshop_spaces := 0
	if reg != null:
		for item in reg.spaces:
			if str((item as Dictionary).get("space_type", "")) == "workshop":
				workshop_spaces += 1
	_ok(workshop_spaces == 0 and not SpaceTypes.is_valid("workshop"), "no workshop space is registered")
	if loader != null and loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", room_id)
	await _frames(tree, 4)
	var gone := PlacedPropService.get_prop_record(main, bin_id).is_empty() \
		and PlacedPropService.get_prop_record(main, shred_id).is_empty()
	_ok(gone, "deleting the room deletes the machines")
	_ok(_fails.is_empty(), "done")
	return {"ok": _fails.is_empty(), "fails": _fails}
