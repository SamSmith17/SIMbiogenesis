extends RefCounted

## Phase 1 kitchen layout on a real world (sandbox, no -Persist):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/spaces_kitchen_check.gd -Label spaces_kitchen
## A camp kitchen with two prep counters carries those stations. One with no
## space_spec still matches the meal planner's defaults. The Spaces card
## opens the designer; UiAudit must be clean. Both props are removed.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("spaces-kitchen %s: %s %s" % ["PASS" if cond else "FAIL", what, detail])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var player := main.get_node_or_null("Player") as Node3D
	var origin := player.global_position if player != null else Vector3.ZERO
	var two := SpaceDesign.preset("camp_kitchen_two_prep")
	var placed := PlacedPropService.place_model_at_xz(main, CampKitchenBuilder.MODEL_ID,
		origin.x + 6.0, origin.z + 4.0, {"space_spec": two, "yaw": 0.0})
	var bare := PlacedPropService.place_model_at_xz(main, CampKitchenBuilder.MODEL_ID,
		origin.x + 6.0, origin.z + 10.0, {"yaw": 0.0})
	var two_id := str(placed.get("prop_id", ""))
	var bare_id := str(bare.get("prop_id", ""))
	_ok(bool(placed.get("ok", false)) and bool(bare.get("ok", false)), "placed both kitchens")
	await _frames(tree, 8)
	var two_prop := PlacedPropRuntime.find_by_prop_id(main, two_id)
	var bare_prop := PlacedPropRuntime.find_by_prop_id(main, bare_id)
	var two_model := two_prop.get_node_or_null("ModelRoot") if two_prop != null else null
	var bare_model := bare_prop.get_node_or_null("ModelRoot") if bare_prop != null else null
	var two_st: Dictionary = two_model.get_meta("stations", {}) if two_model != null else {}
	var bare_st: Dictionary = bare_model.get_meta("stations", {}) if bare_model != null else {}
	_ok(str(bare_st) == str(MealJobPlan.default_stations()), "a kitchen with no space_spec keeps the default stations")
	var jobs: Array = MealJobPlan.jobs_for(MealJobPlan.STEP_PREP, 32.0, 3, two_st)
	var chops: Array = jobs.filter(func(j): return str(j["kind"]) == "chop")
	_ok(chops.size() >= 2 and str(chops[0]["station"]) == "prep#0" and str(chops[1]["station"]) == "prep#1",
		"the two-prep kitchen's chops use prep#0 and prep#1")
	var tl := MealJobPlan.build(MealJobPlan.STEP_PREP, 32.0, 3, {"stations": two_st})
	var tchops: Array = (tl["jobs"] as Array).filter(func(j): return str(j["kind"]) == "chop")
	var t := maxf(float(tchops[0]["t0"]), float(tchops[1]["t0"])) + 0.05 if tchops.size() >= 2 else 0.0
	var at := CrewJobPlan.state_at(tl, t)
	var spots: Array = []
	if tchops.size() >= 2:
		for w in at["workers"]:
			if str(w["activity"]) == "work" and (int(w["job"]) == int(tchops[0]["id"]) or int(w["job"]) == int(tchops[1]["id"])):
				spots.append(w["pos"])
	var apart := spots.size() == 2 and Vector2(spots[0].x, spots[0].z).distance_to(Vector2(spots[1].x, spots[1].z)) > CrewJobPlan.SIDE_STEP_M
	_ok(apart, "those cooks stand on the two poses")
	var meshes := two_model.find_children("*", "MeshInstance3D", true, false).size() if two_model != null else 0
	_ok(meshes > 0 and meshes <= 8, "the laid-out kitchen is at most 8 meshes", "%d" % meshes)

	if is_instance_valid(CursorController):
		CursorController.set_paused(true)
	main.call("open_unified_library")
	await _frames(tree, 8)
	var lib: Control = main.get("unified_library_ui")
	_ok(lib != null and lib.visible, "the Library opens")
	if lib != null:
		var chip := lib.find_child("section_spaces", true, false) as Button
		_ok(chip != null, "Spaces is a section")
		if chip != null:
			await HI.click(vp, HI.center_of(chip))
			await _frames(tree, 6)
		_ok(str(lib.call("section_shown")) == "Spaces" and int(lib.call("card_count", "Spaces")) >= 1,
			"Spaces shows the kitchen card")
		var card: Control = null
		var sec: Dictionary = (lib.get("_sections") as Dictionary).get("Spaces", {})
		for c in sec.get("cards", []):
			var e: Dictionary = (c as Control).get_meta("entry")
			if str(e.get("kind", "")) == "spaces_kitchen":
				card = c
		_ok(card != null and card.is_visible_in_tree(), "the camp kitchen card is on the page")
		if card != null:
			var verb := card.find_child("verb", true, false) as Button
			if verb != null:
				await HI.click(vp, HI.center_of(verb))
				await _frames(tree, 20)
		var modal := tree.root.find_child("spaces_designer", true, false)
		_ok(modal != null and modal.has_method("is_open") and bool(modal.call("is_open")), "Design… opens the kitchen designer")
		var audit := UiAudit.run(vp)
		print("spaces-kitchen ui audit — %s viewport %s" % [UiAudit.summary_line(audit), str(audit.get("viewport", []))])
		for fd in audit.get("findings", []):
			print("spaces-kitchen finding %s owner=%s text=%s rect=%s other=%s path=%s" % [
				str(fd.get("kind", "")), str(fd.get("owner", "")), str(fd.get("text", "")),
				str(fd.get("rect", [])), str(fd.get("other_text", fd.get("other", ""))), str(fd.get("path", ""))])
		_ok(int(audit.get("errors", 0)) == 0, "the open designer has no UI audit errors")
		if modal != null and modal.has_method("close"):
			modal.call("close")
			await _frames(tree, 4)

	var loader := main.get_node_or_null("TerrainLoader")
	if loader != null and loader.has_method("delete_prop_by_id"):
		if not two_id.is_empty():
			loader.call("delete_prop_by_id", two_id)
		if not bare_id.is_empty():
			loader.call("delete_prop_by_id", bare_id)
	_ok(_fails.is_empty(), "done")
	return {"ok": _fails.is_empty(), "fails": _fails}
