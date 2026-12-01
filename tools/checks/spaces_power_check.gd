extends RefCounted

## Phase 5 power and server rooms (sandbox, no -Persist):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/spaces_power_check.gd -Label spaces_power -Timeout 900
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/spaces_power_check.gd -Label spaces_power_720 -UserArgs @("--window-size=1280x720") -Timeout 900
## A power room owns a controller and a bank, each with its own graph node.
## Runs are drawn in the designer and not on the placed prop. A lone network
## device is marked outdoors; the cabinet is not.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _ids: Array[String] = []


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("spaces-power %s: %s %s" % ["PASS" if cond else "FAIL", what, detail])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _audit(vp: Viewport) -> void:
	var audit := UiAudit.run(vp)
	print("spaces-power ui audit — %s viewport %s" % [UiAudit.summary_line(audit), str(audit.get("viewport", []))])
	for fd in audit.get("findings", []):
		print("spaces-power finding %s owner=%s text=%s rect=%s path=%s" % [
			str(fd.get("kind", "")), str(fd.get("owner", "")), str(fd.get("text", "")),
			str(fd.get("rect", [])), str(fd.get("path", ""))])
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit clean")


func _graph_item(main: Node, prop_id: String) -> Dictionary:
	var gid := str(PlacedPropService.get_prop_record(main, prop_id).get("graph_item_id", ""))
	var sgv := PlacedPropService._system_graph_view(main)
	var model: Variant = sgv.get("model") if sgv != null else null
	if gid.is_empty() or model == null:
		return {}
	var item: Variant = model.call("get_item", gid)
	return item if item is Dictionary else {}


func _open_ground(main: Node, origin: Vector3) -> Vector2:
	var owner := main.get_node_or_null("Player") as Node3D
	for radius in [30.0, 50.0, 80.0, 120.0]:
		for step in 8:
			var a := TAU * float(step) / 8.0
			var x: float = origin.x + cos(a) * float(radius)
			var z: float = origin.z + sin(a) * float(radius)
			if owner == null or _clear_patch(main, owner, x, z):
				return Vector2(x, z)
	return Vector2(origin.x + 80.0, origin.z)


func _clear_patch(main: Node, owner: Node3D, x: float, z: float) -> bool:
	for dx in [-3.0, 0.0, 3.0]:
		for dz in [-3.0, 0.0, 3.0]:
			var y := TerrainSurfaceQuery.ground_height_at(main, x + float(dx), z + float(dz))
			var probe: Dictionary = Shelter.probe(owner, Vector3(x + float(dx), y + 1.0, z + float(dz)))
			if float(probe.get("covered", 1.0)) >= 0.5:
				return false
	return true


func _gear_detail(main: Node, prop_id: String) -> String:
	var rec := PlacedPropService.get_prop_record(main, prop_id)
	var node := PlacedPropRuntime.find_by_prop_id(main, prop_id) as Node3D
	var covered := -1.0
	if node != null and node.is_inside_tree():
		var probe: Dictionary = Shelter.probe(node, node.global_position + Vector3(0.0, 1.0, 0.0))
		covered = float(probe.get("covered", -1.0))
	var item := _graph_item(main, prop_id)
	return "id=%s gid=%s model=%s dev=%s cab=%s out=%s covered=%.2f" % [
		prop_id, str(rec.get("graph_item_id", "")), str(rec.get("model_id", "")),
		str(rec.has("net_device_spec")), str(rec.has("net_cabinet_spec")),
		str(_outdoor(item)), covered]


func _outdoor(item: Dictionary) -> bool:
	var opts: Dictionary = ((item.get("specs", {}) as Dictionary).get("net_opts", {}) as Dictionary)
	return bool(opts.get("placed_outdoor", false))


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
			if str(e.get("kind", "")) == "spaces_power":
				card = c
	_ok(card != null, "the power room card is on the page")
	if card != null:
		var verb := card.find_child("verb", true, false) as Button
		if verb != null:
			await HI.click(vp, HI.center_of(verb))
			await _frames(tree, 20)
	var modal := tree.root.find_child("spaces_designer", true, false)
	var services := modal.find_child("Services", true, false) if modal != null else null
	_ok(modal != null and services != null, "the open designer draws Services")
	_audit(vp)
	if modal != null and modal.has_method("close"):
		modal.call("close")
		await _frames(tree, 8)
	# The autoload is also named Services. The studio node is the one that
	# has to leave with the designer.
	var svc_why := "freed"
	if services != null and is_instance_valid(services):
		var parent := services.get_parent()
		svc_why = "alive in_tree=%s parent=%s" % [str(services.is_inside_tree()),
			str(parent.name) if parent != null else "-"]
	_ok(not is_instance_valid(services), "closing the designer removes Services", svc_why)

	var power: Dictionary = SpaceHosts.place_room(main, SpaceDesign.preset("power_room"),
		origin.x + 14.0, origin.z + 6.0)
	var room_id := str(power.get("prop_id", ""))
	if not room_id.is_empty():
		_ids.append(room_id)
	await _frames(tree, 10)
	var prec := PlacedPropService.get_prop_record(main, room_id)
	var hosts: Array = (prec.get("space_spec", {}) as Dictionary).get("hosts", [])
	var ids: Array = []
	for h in hosts:
		var cid := str((h as Dictionary).get("prop_id", ""))
		if cid.is_empty():
			continue
		_ids.append(cid)
		var gid := str(PlacedPropService.get_prop_record(main, cid).get("graph_item_id", ""))
		if not gid.is_empty():
			ids.append(gid)
	var prop := PlacedPropRuntime.find_by_prop_id(main, room_id)
	var on_prop := prop.find_child("Services", true, false) if prop != null else null
	_ok(hosts.size() == 2 and ids.size() == 2 and ids[0] != ids[1] and on_prop == null,
		"two lab units, two graph nodes, no Services on the prop",
		"%d hosts %d ids" % [hosts.size(), ids.size()])

	# A shed has no collision, so it is not shelter. The house roof is. Both
	# rooms go where nothing is overhead, or the lone device would read as
	# indoors for the wrong reason.
	var open_at := _open_ground(main, origin)
	var device_spec := SpaceDesign.add_host(
		{"type": "server", "shell": "shed", "name": "Switch"}, "netlab_device")
	var device: Dictionary = SpaceHosts.place_room(main, device_spec, open_at.x, open_at.y)
	var dev_room := str(device.get("prop_id", ""))
	if not dev_room.is_empty():
		_ids.append(dev_room)
	var cab: Dictionary = SpaceHosts.place_room(main, SpaceDesign.preset("server_room"),
		open_at.x + 8.0, open_at.y)
	var cab_room := str(cab.get("prop_id", ""))
	if not cab_room.is_empty():
		_ids.append(cab_room)
	await _frames(tree, 10)
	var dev_id := ""
	var cab_id := ""
	for h in (PlacedPropService.get_prop_record(main, dev_room).get("space_spec", {}) as Dictionary).get("hosts", []):
		dev_id = str((h as Dictionary).get("prop_id", ""))
	for h in (PlacedPropService.get_prop_record(main, cab_room).get("space_spec", {}) as Dictionary).get("hosts", []):
		cab_id = str((h as Dictionary).get("prop_id", ""))
	if not dev_id.is_empty():
		_ids.append(dev_id)
	if not cab_id.is_empty():
		_ids.append(cab_id)
	var dev_item := _graph_item(main, dev_id)
	var cab_item := _graph_item(main, cab_id)
	_ok(_outdoor(dev_item) and not _outdoor(cab_item),
		"a lone device is outdoors and the cabinet is not",
		"%s | %s" % [_gear_detail(main, dev_id), _gear_detail(main, cab_id)])

	if loader != null and loader.has_method("delete_prop_by_id"):
		for pid in [room_id, dev_room, cab_room]:
			if not pid.is_empty():
				loader.call("delete_prop_by_id", pid)
	_ok(_fails.is_empty(), "done")
	return {"ok": _fails.is_empty(), "fails": _fails}
