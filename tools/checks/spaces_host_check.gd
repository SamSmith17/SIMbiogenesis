extends RefCounted

## Phase 6 (sandbox, no -Persist):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/spaces_host_check.gd -Label spaces_host -Timeout 900
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/spaces_host_check.gd -Label spaces_host_720 -UserArgs @("--window-size=1280x720") -Timeout 900
## A room sits in another prop's frame and is not owned by it. Moving the
## prop carries the room. Deleting the prop leaves the room on the ground.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _ids: Array[String] = []


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("spaces-host %s: %s %s" % ["PASS" if cond else "FAIL", what, detail])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _audit(vp: Viewport) -> void:
	var audit := UiAudit.run(vp)
	print("spaces-host ui audit — %s viewport %s" % [UiAudit.summary_line(audit), str(audit.get("viewport", []))])
	for fd in audit.get("findings", []):
		print("spaces-host finding %s owner=%s text=%s rect=%s path=%s" % [
			str(fd.get("kind", "")), str(fd.get("owner", "")), str(fd.get("text", "")),
			str(fd.get("rect", [])), str(fd.get("path", ""))])
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit clean")


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var player := main.get_node_or_null("Player") as Node3D
	var origin := player.global_position if player != null else Vector3.ZERO
	var loader := main.get_node_or_null("TerrainLoader")
	_ok(SpaceTypes.TYPES.size() == 18, "no new space type", "%d" % SpaceTypes.TYPES.size())

	if is_instance_valid(CursorController):
		CursorController.set_paused(true)
	main.call("open_unified_library")
	await _frames(tree, 8)
	var lib: Control = main.get("unified_library_ui")
	var chip := lib.find_child("section_spaces", true, false) as Button if lib != null else null
	if chip != null:
		await HI.click(vp, HI.center_of(chip))
		await _frames(tree, 6)
	var card: Control = null
	if lib != null:
		var sec: Dictionary = (lib.get("_sections") as Dictionary).get("Spaces", {})
		for c in sec.get("cards", []):
			var e: Dictionary = (c as Control).get_meta("entry")
			if str(e.get("kind", "")) == "spaces_kitchen":
				card = c
	_ok(card != null, "the kitchen card is on the page")
	if card != null:
		var verb := card.find_child("verb", true, false) as Button
		if verb != null:
			await HI.click(vp, HI.center_of(verb))
			await _frames(tree, 16)
	var modal := tree.root.find_child("spaces_designer", true, false)
	var sit := modal.find_child("host_sit", true, false) as Button if modal != null else null
	if sit != null:
		await HI.click(vp, HI.center_of(sit))
		await _frames(tree, 6)
	elif modal != null and modal.has_method("set_shell"):
		# The designer picks where a room stands from one dropdown now.
		modal.call("set_shell", "host")
		await _frames(tree, 6)
	var note := modal.find_child("host_note", true, false) if modal != null else null
	_ok(note != null and note.is_visible_in_tree(), "the designer says the frame is the whole prop")
	_audit(vp)
	if modal != null and modal.has_method("close"):
		modal.call("close")
		await _frames(tree, 6)

	var host: Dictionary = PlacedPropService.place_model_at_xz(main, CampKitchenBuilder.MODEL_ID,
		origin.x + 16.0, origin.z + 6.0, {"yaw": 0.0})
	var host_id := str(host.get("prop_id", ""))
	if not host_id.is_empty():
		_ids.append(host_id)
	var spec := SpaceDesign.normalize({
		"type": "laundry", "shell": "host", "name": "In the kitchen",
		"host_prop_id": host_id, "host_x": 1.5, "host_z": 0.4,
	})
	var placed: Dictionary = SpaceHosts.place_room(main, spec, origin.x + 16.0, origin.z + 6.0)
	var room_id := str(placed.get("prop_id", ""))
	if not room_id.is_empty():
		_ids.append(room_id)
	await _frames(tree, 8)
	var room := PlacedPropService.get_prop_record(main, room_id)
	_ok(PlacedPropHosts.host_of(room) == host_id and not PlacedPropHosts.is_owned(room),
		"the room sits in the prop and is not owned", PlacedPropHosts.host_of(room))
	var before := float(room.get("x", 0.0))
	var href := PlacedPropService.get_prop_record(main, host_id)
	PlacedPropService.move_prop_at(main, host_id, float(href.get("x", 0.0)) + 4.0, float(href.get("z", 0.0)))
	await _frames(tree, 4)
	var after := float(PlacedPropService.get_prop_record(main, room_id).get("x", 0.0))
	_ok(after > before + 3.0, "moving the prop carries the room", "%.2f -> %.2f" % [before, after])
	if loader != null and loader.has_method("delete_prop_by_id"):
		loader.call("delete_prop_by_id", host_id)
	await _frames(tree, 4)
	var left := PlacedPropService.get_prop_record(main, room_id)
	_ok(not left.is_empty() and PlacedPropHosts.host_of(left).is_empty(),
		"deleting the prop leaves the room on the ground")
	if loader != null and loader.has_method("delete_prop_by_id") and not room_id.is_empty():
		loader.call("delete_prop_by_id", room_id)
	_ok(_fails.is_empty(), "done")
	return {"ok": _fails.is_empty(), "fails": _fails}
