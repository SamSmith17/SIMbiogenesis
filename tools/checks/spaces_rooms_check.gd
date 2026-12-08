extends RefCounted

## Phases 2 and 3 of the spaces designer (sandbox, no -Persist):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/spaces_rooms_check.gd -Label spaces_rooms
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/spaces_rooms_check.gd -Label spaces_rooms_720 -UserArgs @("--window-size=1280x720")
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/spaces_rooms_check.gd -Label spaces_rooms_walton
## Match changes the open spec only. Apply writes the shower. A dining room
## is a dining space. A drawn area hosts one prop and does not grow a second
## bank. Moving the polygon leaves the prop where it stands.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _props: Array[String] = []
var _spaces: Array[String] = []


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("spaces-rooms %s: %s %s" % ["PASS" if cond else "FAIL", what, detail])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _layer(main: Node) -> PlacedPropLayer:
	return PlacedPropService._layer_for_main(main)


func _prop_count(main: Node) -> int:
	var layer := _layer(main)
	return layer.props.size() if layer != null else -1


func _model_count(main: Node, model_id: String) -> int:
	var layer := _layer(main)
	if layer == null:
		return -1
	var n := 0
	for item in layer.props:
		if str((item as Dictionary).get("model_id", "")) == model_id:
			n += 1
	return n


func _remember_prop(res: Dictionary) -> String:
	var pid := str(res.get("prop_id", ""))
	if not pid.is_empty():
		_props.append(pid)
	return pid


func _spaces_for_prop(reg: SpaceRegistry, prop_id: String) -> Array:
	var out: Array = []
	if reg == null:
		return out
	for item in reg.spaces:
		var tgt: Dictionary = (item as Dictionary).get("target", {})
		if str(tgt.get("prop_id", "")) == prop_id:
			out.append(item)
	return out


func _kitchen_area_ids(reg: SpaceRegistry) -> Array:
	var out: Array = []
	if reg == null:
		return out
	for item in reg.spaces:
		var rec: Dictionary = item
		var tgt: Dictionary = rec.get("target", {})
		if str(rec.get("space_type", "")) == "kitchen" and str(tgt.get("kind", "")) == "area":
			out.append(str(rec.get("id", "")))
	return out


func _button(root: Node, text: String) -> Button:
	if root == null:
		return null
	for c in root.find_children("*", "Button", true, false):
		if str((c as Button).text) == text:
			return c
	return null


func _audit(vp: Viewport, what: String) -> void:
	var audit := UiAudit.run(vp)
	print("spaces-rooms ui audit %s — %s viewport %s" % [what, UiAudit.summary_line(audit), str(audit.get("viewport", []))])
	for fd in audit.get("findings", []):
		print("spaces-rooms finding %s owner=%s text=%s rect=%s path=%s" % [
			str(fd.get("kind", "")), str(fd.get("owner", "")), str(fd.get("text", "")),
			str(fd.get("rect", [])), str(fd.get("path", ""))])
	_ok(int(audit.get("errors", 0)) == 0, "UiAudit clean: %s" % what)


func _open_card(main: Node, vp: Viewport, kind: String) -> Node:
	var tree := main.get_tree()
	main.call("open_unified_library")
	await _frames(tree, 8)
	var lib: Control = main.get("unified_library_ui")
	_ok(lib != null and lib.visible, "the Library opens for %s" % kind)
	if lib == null:
		return null
	var chip := lib.find_child("section_spaces", true, false) as Button
	if chip != null:
		await HI.click(vp, HI.center_of(chip))
		await _frames(tree, 6)
	var card: Control = null
	var sec: Dictionary = (lib.get("_sections") as Dictionary).get("Spaces", {})
	for c in sec.get("cards", []):
		var e: Dictionary = (c as Control).get_meta("entry")
		if str(e.get("kind", "")) == kind:
			card = c
	_ok(card != null and card.is_visible_in_tree(), "%s is on the Spaces page" % kind)
	if card == null:
		return null
	var verb := card.find_child("verb", true, false) as Button
	if verb != null:
		await HI.click(vp, HI.center_of(verb))
		await _frames(tree, 20)
	return tree.root.find_child("spaces_designer", true, false)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var player := main.get_node_or_null("Player") as Node3D
	var origin := player.global_position if player != null else Vector3.ZERO
	var loader := main.get_node_or_null("TerrainLoader")
	var reg: SpaceRegistry = loader.get("npc_spaces") if loader != null else null
	var kitchen_ids := _kitchen_area_ids(reg)
	var world := WorldStore.get_world(WorldPaths.active_world_id())
	var map: Dictionary = world.get("map", {})
	var place := ("%s %s" % [str(world.get("name", "")), str(map.get("label", loader.get("_map_label") if loader != null else ""))]).to_lower()
	var walton := WorldPaths.active_world_id() == str(HarnessRegistry.WORLD_IDS["walton"]) or place.contains("walton")
	print("spaces-rooms site %s, kitchen areas %d" % ["walton" if walton else "other", kitchen_ids.size()])
	if walton:
		_ok(kitchen_ids.size() > 0, "Walton still has kitchen areas", "%d" % kitchen_ids.size())
	_ok(SpaceTypes.spaces_for_need("hunger")[0] == "kitchen", "hunger still lists the kitchen first")

	if is_instance_valid(CursorController):
		CursorController.set_paused(true)

	var shower_spec: Dictionary = SpaceDesign.builder_spec(SpaceDesign.preset("camp_4"))
	var shower_res := PlacedPropService.place_model_at_xz(main, ShowerHouseBuilder.MODEL_ID,
		origin.x + 8.0, origin.z + 4.0, {"shower_spec": shower_spec, "yaw": 0.0})
	var shower_id := _remember_prop(shower_res)
	_ok(bool(shower_res.get("ok", false)), "placed a 4-stall shower")
	var before_props := _prop_count(main)

	var modal := await _open_card(main, vp, "spaces_shower")
	_ok(modal != null and modal.has_method("is_open") and bool(modal.call("is_open")), "Design… opens the shower")
	if modal != null:
		var gallery: Node = modal.get("_list")
		if gallery != null and gallery.has_method("select"):
			gallery.call("select", 0)
			await _frames(tree, 4)
		var shown: Dictionary = modal.call("current_spec")
		_ok(str(shown.get("name", "")) == "4-stall timber shower house", "the first shower is the 4-stall house",
			str(shown.get("name", "")))
		var match_btn := modal.find_child("match_site", true, false) as Button
		_ok(match_btn != null and match_btn.visible, "Match is on the shower")
		if match_btn != null:
			await HI.click(vp, HI.center_of(match_btn))
			await _frames(tree, 6)
		var matched: Dictionary = modal.call("current_spec")
		# With nobody living near, Match says so and leaves the layout alone.
		var people := SpaceDesign.headcount_at(main, Vector2(origin.x, origin.z))
		var expect := int(SpaceDesign.match_counts("shower",
			CampProvisioning.requirements(people))["stalls"]) if people > 0 else 4
		_ok(int((matched.get("params", {}) as Dictionary).get("stalls", -1)) == expect,
			"Match writes the site's stall count into the spec",
			"spec %s expected %d" % [str((matched.get("params", {}) as Dictionary).get("stalls", -1)), expect])
		_ok(_prop_count(main) == before_props, "Match does not place a prop")
		var still: Dictionary = PlacedPropService.get_prop_record(main, shower_id)
		_ok(int((still.get("shower_spec", {}) as Dictionary).get("stalls", -1)) == 4,
			"the placed shower is unchanged until Apply")
		_audit(vp, "shower")
		if modal.has_method("close"):
			modal.call("close")
			await _frames(tree, 4)

	modal = load("res://scenes/ui/spaces_modal.gd").call("open", tree, {"type": "shower", "prop_id": shower_id})
	await _frames(tree, 8)
	if modal != null:
		var apply_btn := _button(modal, I18n.t("Apply"))
		# The designer's own Stalls box (the placed house has four).
		var srow: FormRow = (modal.get("_rows") as Dictionary).get("stalls")
		if srow != null:
			(srow.control as SpinBox).value = 6.0
			await _frames(tree, 4)
		var want := int((modal.call("current_spec").get("params", {}) as Dictionary).get("stalls", 0))
		_ok(apply_btn != null and apply_btn.visible, "Apply is offered on the placed shower")
		if apply_btn != null:
			await HI.click(vp, HI.center_of(apply_btn))
			await _frames(tree, 10)
		var after: Dictionary = PlacedPropService.get_prop_record(main, shower_id)
		var stalls := int((after.get("shower_spec", {}) as Dictionary).get("stalls", -1))
		var prop := PlacedPropRuntime.find_by_prop_id(main, shower_id)
		var model := prop.get_node_or_null("ModelRoot") if prop != null else null
		var spots: Array = model.get_meta("stall_spots", []) if model != null else []
		_ok(stalls == want and spots.size() == want, "Apply writes the stall count onto the house",
			"record %d spots %d want %d" % [stalls, spots.size(), want])
		if modal.has_method("close"):
			modal.call("close")
			await _frames(tree, 4)

	var dining_res := PlacedPropService.place_model_at_xz(main, SpaceRoomBuilder.MODEL_ID,
		origin.x + 8.0, origin.z + 12.0,
		{"space_spec": SpaceDesign.preset("dining_4"), "yaw": 0.0})
	var dining_id := _remember_prop(dining_res)
	var dining_spaces := _spaces_for_prop(reg, dining_id)
	var dining_ok := false
	for s in dining_spaces:
		var tgt: Dictionary = (s as Dictionary).get("target", {})
		if str((s as Dictionary).get("space_type", "")) == "dining" and str(tgt.get("role", "")) == "dining" \
				and int((s as Dictionary).get("capacity", 0)) == 4:
			dining_ok = true
	var dprop := PlacedPropRuntime.find_by_prop_id(main, dining_id)
	var dmodel := dprop.get_node_or_null("ModelRoot") if dprop != null else null
	var dseats: Array = dmodel.get_meta("seat_spots", []) if dmodel != null else []
	_ok(dining_ok and dseats.size() == 4, "a dining room is a dining space with four seats")

	modal = await _open_card(main, vp, "spaces_dining")
	_ok(modal != null and bool(modal.call("is_open")) if modal != null else false, "Design… opens the dining room")
	if modal != null:
		_audit(vp, "dining")
		if modal.has_method("close"):
			modal.call("close")
			await _frames(tree, 4)

	var space_n := reg.spaces.size() if reg != null else -1
	var laundry_res := PlacedPropService.place_model_at_xz(main, SpaceRoomBuilder.MODEL_ID,
		origin.x + 14.0, origin.z + 4.0,
		{"space_spec": SpaceDesign.preset("laundry_pair"), "yaw": 0.0})
	var laundry_id := _remember_prop(laundry_res)
	_ok(bool(laundry_res.get("ok", false)) and _spaces_for_prop(reg, laundry_id).is_empty()
		and (reg.spaces.size() if reg != null else -1) == space_n,
		"laundry places furniture and tags nothing")

	var shed_spec := SpaceDesign.preset("camp_kitchen")
	shed_spec["shell"] = "shed"
	shed_spec = SpaceDesign.normalize(shed_spec)
	var shed_res := PlacedPropService.place_model_at_xz(main, CampKitchenBuilder.MODEL_ID,
		origin.x + 14.0, origin.z + 12.0, {"space_spec": shed_spec, "yaw": 0.0})
	var shed_id := _remember_prop(shed_res)
	var shed_kitchen := false
	for s in _spaces_for_prop(reg, shed_id):
		if str((s as Dictionary).get("space_type", "")) == "kitchen":
			shed_kitchen = true
	var sprop := PlacedPropRuntime.find_by_prop_id(main, shed_id)
	var smodel := sprop.get_node_or_null("ModelRoot") if sprop != null else null
	_ok(shed_kitchen and smodel != null and str(smodel.get_meta("door_axis", "")) == "+Z"
		and SpaceRoomBuilder.door_gap_clear(smodel),
		"a shed kitchen places and tags like a camp kitchen")

	var banks_before := _model_count(main, ToiletBankBuilder.MODEL_ID)
	var corner := Vector2(origin.x + 22.0, origin.z + 22.0)
	var poly := [[corner.x, corner.y], [corner.x + 6.0, corner.y],
		[corner.x + 6.0, corner.y + 6.0], [corner.x, corner.y + 6.0]]
	var area_id := ""
	if reg != null:
		area_id = reg.set_space_type({"kind": "area", "poly": poly}, "restroom", 0, "Check restroom")
		if not area_id.is_empty():
			_spaces.append(area_id)
	modal = load("res://scenes/ui/spaces_modal.gd").call("open", tree,
		{"type": "restroom", "space_id": area_id, "shell": "area"})
	var placed: Dictionary = modal.call("place_on_area") if modal != null else {}
	var room_id := str(placed.get("prop_id", ""))
	_remember_prop(placed)
	if modal != null and modal.has_method("close"):
		modal.call("close")
	await _frames(tree, 90)
	var area_rec: Dictionary = reg.find_by_id(area_id) if reg != null else {}
	var banks_after := _model_count(main, ToiletBankBuilder.MODEL_ID)
	_ok(bool(placed.get("ok", false)) and str(area_rec.get("room_prop", "")) == room_id
		and _spaces_for_prop(reg, room_id).is_empty()
		and banks_after == banks_before + 1,
		"the area hosts one restroom and does not grow a second bank",
		"ok %s room %s banks %d -> %d" % [str(placed.get("ok", false)), room_id, banks_before, banks_after])
	var px := float(PlacedPropService.get_prop_record(main, room_id).get("x", 0.0))
	var pz := float(PlacedPropService.get_prop_record(main, room_id).get("z", 0.0))
	if reg != null and not area_id.is_empty():
		reg.translate_areas(Vector2(4.0, 0.0), func(rec: Dictionary) -> bool: return str(rec.get("id", "")) == area_id)
	var stayed := PlacedPropService.get_prop_record(main, room_id)
	_ok(is_equal_approx(float(stayed.get("x", 0.0)), px) and is_equal_approx(float(stayed.get("z", 0.0)), pz),
		"moving the polygon leaves the prop where it stands")

	var still_kitchen := true
	for sid in kitchen_ids:
		if reg == null or str(reg.find_by_id(str(sid)).get("space_type", "")) != "kitchen":
			still_kitchen = false
	_ok(still_kitchen, "pre-existing kitchen areas stay kitchens")

	for pid in _props:
		if loader != null and loader.has_method("delete_prop_by_id") and not pid.is_empty():
			loader.call("delete_prop_by_id", pid)
	if reg != null:
		for sid2 in _spaces:
			reg.remove_space(sid2)
	_ok(_fails.is_empty(), "done")
	return {"ok": _fails.is_empty(), "fails": _fails}
