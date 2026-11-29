extends RefCounted

## The Spaces designer with REAL input (sandbox, no -Persist):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/spaces_designer_check.gd -Label spaces_designer -Timeout 900
## Run it again with -UserArgs @("--window-size=1280x720").
##
## Every room type opens with its own title, passes UiAudit and is shot. In
## the kitchen: a real click selects the stove, a real drag moves it, R turns
## it, Del removes it (the check then says cooking will not run), Ctrl+Z
## brings it back, a real click on "Fridge" adds one. Dining: the Seats box
## lays tables out again and every chair faces its table. Restroom: stalls
## and kind reach the layout. A shed is cut away in the view. Save design
## lands in the library (the file is put back). In the world: a placed
## dining room's seats face the table; a placed workshop's machine moves
## with Apply after a drag in the designer and is deleted when removed.

const HI := preload("res://core/terrain/harness/harness_input.gd")
const MODAL := "res://scenes/ui/spaces_modal.gd"

var _fails: Array = []
var _dir := "user://screenshots/spaces_designer"


func _ok(cond: bool, what: String, detail: String = "") -> void:
	print("spaces-designer %s: %s %s" % ["PASS" if cond else "FAIL", what, detail])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _shot(main: Node, tree: SceneTree, name: String) -> void:
	await _frames(tree, 4)
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


## Where a point of the room frame is on the screen.
func _screen_of(modal: Node, local: Vector3) -> Vector2:
	var studio: StudioViewport = modal.get("_studio")
	var root: Node3D = modal.get("_preview_root")
	var holder := root.get_node_or_null("RoomFrame") as Node3D
	var w := holder.global_transform * local
	var px := studio.camera.unproject_position(w)
	var cs := studio.container.size
	var vs := Vector2(studio.viewport.size)
	return studio.screen_pos(px * (cs / vs))


func _audit(vp: Viewport, what: String) -> void:
	var audit := UiAudit.run(vp)
	for fd in audit.get("findings", []):
		if str(fd.get("level", "error")) == "error" or str(fd.get("severity", "")) == "error":
			print("spaces-designer finding %s owner=%s text=%s rect=%s path=%s" % [
				str(fd.get("kind", "")), str(fd.get("owner", "")), str(fd.get("text", "")),
				str(fd.get("rect", [])), str(fd.get("path", ""))])
	_ok(int(audit.get("errors", 0)) == 0, "%s: no UI audit errors" % what, UiAudit.summary_line(audit))


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var lib_path := SpaceDesign.LIBRARY_PATH
	var lib_before := FileAccess.get_file_as_string(lib_path) if FileAccess.file_exists(lib_path) else ""
	var had_lib := FileAccess.file_exists(lib_path)
	if is_instance_valid(CursorController):
		CursorController.set_paused(true)

	# --- every room type opens, reads right and audits clean ------------------
	var titles := {"kitchen": "Kitchen", "dining": "Dining room", "laundry": "Laundry",
		"restroom": "Restroom", "shower": "Shower house", "workshop": "Workshop",
		"recycling": "Recycling floor", "power": "Power room", "server": "Server room"}
	for ty in titles.keys():
		var m: Node = load(MODAL).call("open", tree, {"type": ty})
		await _frames(tree, 30)
		var shell: DesignerShell = m.get("_shell")
		var title_ok := shell != null and shell.title_label != null and shell.title_label.text == str(titles[ty])
		_ok(title_ok and str(m.call("room_type")) == ty, "%s opens under its own title" % ty,
			shell.title_label.text if shell != null and shell.title_label != null else "")
		_audit(vp, str(ty))
		await _shot(main, tree, "type_%s" % ty)
		m.call("close")
		await _frames(tree, 6)

	# --- kitchen: select, drag, turn, delete, undo, add ------------------------
	var k: Node = load(MODAL).call("open", tree, {"type": "kitchen"})
	await _frames(tree, 30)
	var spec0: Dictionary = k.call("current_spec")
	var stove0 := SpaceFixtureCatalog.body_centre(SpaceDesign.item_by_id(spec0, "fx_stove"))
	var at := _screen_of(k, stove0 + Vector3(0, 0.9, 0))
	await HI.click(vp, at)
	await _frames(tree, 4)
	_ok(str(k.call("selected_id")) == "fx_stove", "a real click on the stove selects it", str(k.call("selected_id")))
	var sel_box: Control = k.get("_sel_box")
	var title := sel_box.find_child("sel_title", true, false) as Label if sel_box != null else null
	_ok(title != null and title.text == "Stove", "the Selected card names it")
	await _shot(main, tree, "kitchen_stove_selected")
	# Drag it a metre and a half toward the door.
	var to := _screen_of(k, stove0 + Vector3(0.0, 0.0, 2.6))
	await HI.drag(vp, _screen_of(k, stove0), to, 14)
	await _frames(tree, 4)
	var spec1: Dictionary = k.call("current_spec")
	var stove1 := SpaceFixtureCatalog.body_centre(SpaceDesign.item_by_id(spec1, "fx_stove"))
	_ok(stove1.z - stove0.z > 1.2 and absf(stove1.x - stove0.x) < 0.6, "a real drag moves the stove across the floor",
		"%.2f, %.2f -> %.2f, %.2f" % [stove0.x, stove0.z, stove1.x, stove1.z])
	var cook: Dictionary = (SpaceDesign.derive(spec1)["stations"] as Dictionary)["stove"]
	_ok((cook["pos"] as Vector3).distance_to(stove1) < 0.6, "the cook's station moved with it")
	await HI.key(vp, KEY_R)
	await _frames(tree, 3)
	var yaw := float(SpaceDesign.item_by_id(k.call("current_spec"), "fx_stove").get("yaw_deg", 0.0))
	_ok(absf(absf(yaw) - 90.0) < 0.5, "R turns it a quarter turn", "%.0f" % yaw)
	await _shot(main, tree, "kitchen_stove_moved")
	await HI.key(vp, KEY_DELETE)
	await _frames(tree, 3)
	var spec2: Dictionary = k.call("current_spec")
	_ok(SpaceDesign.item_by_id(spec2, "fx_stove").is_empty(), "Del removes the stove")
	var checks: Control = k.get("_checks_box")
	var said := false
	for lbl in checks.find_children("*", "Label", true, false):
		if (lbl as Label).text.to_lower().contains("no stove"):
			said = true
	_ok(said, "the checks say cooking will not run")
	var shell_k: DesignerShell = k.get("_shell")
	_ok(shell_k.badge != null and shell_k.badge.visible and shell_k.badge.text.contains("problem"),
		"the header badge counts the problem", shell_k.badge.text if shell_k.badge != null else "")
	await _shot(main, tree, "kitchen_no_stove")
	await HI.key(vp, KEY_Z, true)
	await _frames(tree, 3)
	_ok(not SpaceDesign.item_by_id(k.call("current_spec"), "fx_stove").is_empty(), "Ctrl+Z brings it back")
	for _i in 4:
		await HI.key(vp, KEY_Z, true)
	await _frames(tree, 3)
	var back := SpaceFixtureCatalog.body_centre(SpaceDesign.item_by_id(k.call("current_spec"), "fx_stove"))
	_ok(back.distance_to(stove0) < 0.01, "undo walks back to where it started")
	var add := (k.get("_palette_box") as Control).find_child("add_fridge", true, false) as Button
	_ok(add != null and add.is_visible_in_tree(), "the palette has a Fridge button")
	if add != null:
		await HI.click(vp, HI.center_of(add))
		await _frames(tree, 4)
	var spec3: Dictionary = k.call("current_spec")
	var fridges := 0
	for f in spec3["fixtures"]:
		if str((f as Dictionary)["catalog"]) == "fridge":
			fridges += 1
	var overlap := false
	for c in SpaceDesign.checks(spec3):
		if str((c as Dictionary)["text"]).contains("same spot"):
			overlap = true
	_ok(fridges == 1 and not overlap and not str(k.call("selected_id")).is_empty(),
		"a real click adds a fridge on free floor and selects it")
	# In a shed the view is cut away.
	k.call("_set_shell", "shed")
	await _frames(tree, 6)
	var room: Node3D = k.get("_room_node")
	_ok(room != null and SpaceRoomBuilder.merged_aabb(room).size.y < 2.5,
		"a shed is cut away in the designer so the counters show")
	await _shot(main, tree, "kitchen_in_shed")
	_audit(vp, "kitchen with a selection")
	# Save design, then forget it.
	var shell2: DesignerShell = k.get("_shell")
	if shell2.name_edit != null:
		shell2.name_edit.text = "Harness kitchen"
	var save := HI.find_button(k, "Save design")
	if save != null:
		await HI.click(vp, HI.center_of(save))
		await _frames(tree, 4)
	var saved := false
	for d in SpaceDesign.load_library(lib_path):
		if str((d as Dictionary)["name"]) == "Harness kitchen":
			saved = true
	_ok(saved, "Save design writes the layout to your designs")
	k.call("close")
	await _frames(tree, 6)
	if had_lib:
		var f := FileAccess.open(lib_path, FileAccess.WRITE)
		f.store_string(lib_before)
		f.close()
	elif FileAccess.file_exists(lib_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(lib_path))

	# --- dining: seats ----------------------------------------------------------
	var dn: Node = load(MODAL).call("open", tree, {"type": "dining"})
	await _frames(tree, 30)
	var rows: Dictionary = dn.get("_rows")
	var seats_row: FormRow = rows.get("seats")
	_ok(seats_row != null and seats_row.is_visible_in_tree(), "dining has a Seats box")
	if seats_row != null:
		(seats_row.control as SpinBox).value = 20.0
		await _frames(tree, 6)
	var dspec: Dictionary = dn.call("current_spec")
	var dseats: Array = SpaceDesign.derive(dspec)["seats"]
	var tables := 0
	for f2 in dspec["fixtures"]:
		if str((f2 as Dictionary)["catalog"]) == "table":
			tables += 1
	_ok(dseats.size() == 20 and tables == 5, "20 seats lay out as five tables of four", "%d seats, %d tables" % [dseats.size(), tables])
	await _shot(main, tree, "dining_20")
	_audit(vp, "dining for twenty")
	dn.call("close")
	await _frames(tree, 6)

	# --- restroom: its own controls --------------------------------------------
	var rr: Node = load(MODAL).call("open", tree, {"type": "restroom"})
	await _frames(tree, 30)
	var rrows: Dictionary = rr.get("_rows")
	((rrows["stalls"] as FormRow).control as SpinBox).value = 7.0
	await _frames(tree, 4)
	var style := (rrows["style"] as FormRow).control as OptionButton
	style.select(1)
	style.item_selected.emit(1)
	await _frames(tree, 6)
	var rparams: Dictionary = (rr.call("current_spec") as Dictionary)["params"]
	_ok(int(rparams.get("stalls", 0)) == 7 and str(rparams.get("style", "")) == "compost",
		"restroom stalls and kind reach the layout", str(rparams))
	await _shot(main, tree, "restroom_7_compost")
	rr.call("close")
	await _frames(tree, 6)

	# --- in the world: dining seats face the table ----------------------------
	var player := main.get_node_or_null("Player") as Node3D
	var origin := player.global_position if player != null else Vector3.ZERO
	var loader := main.get_node_or_null("TerrainLoader")
	var made: Array = []
	var dres := PlacedPropService.place_model_at_xz(main, SpaceRoomBuilder.MODEL_ID,
		origin.x + 8.0, origin.z + 6.0, {"space_spec": SpaceDesign.preset("dining_12"), "yaw": 37.0})
	var did := str(dres.get("prop_id", ""))
	made.append(did)
	await _frames(tree, 10)
	var dprop := PlacedPropRuntime.find_by_prop_id(main, did) as Node3D
	var spots: Array = NpcPopulationBridge.furniture_spots(dprop) if dprop != null else []
	var model := dprop.get_node_or_null("ModelRoot") as Node3D if dprop != null else null
	var facing_ok := spots.size() == 12 and model != null
	if facing_ok:
		var tpts: Array = []
		for f3 in SpaceDesign.preset("dining_12")["fixtures"]:
			if str((f3 as Dictionary)["catalog"]) == "table":
				var w: Vector3 = model.global_transform * Vector3(float(f3["x"]), 0.0, float(f3["z"]))
				tpts.append(Vector2(w.x, w.z))
		for sp in spots:
			var p: Vector2 = (sp as Dictionary)["pos"]
			var y := float((sp as Dictionary)["yaw"])
			var look := Vector2(-sin(y), -cos(y))
			var best := Vector2.INF
			for t in tpts:
				if best == Vector2.INF or (t as Vector2).distance_to(p) < best.distance_to(p):
					best = t
			if look.dot((best - p).normalized()) < 0.7 or float((sp as Dictionary).get("elev", 0.0)) < 0.3:
				facing_ok = false
	_ok(facing_ok, "a placed, turned dining room's twelve seats face their tables at chair height",
		"%d spots" % spots.size())
	var reg: SpaceRegistry = loader.get("npc_spaces") if loader != null else null
	var tagged := false
	if reg != null:
		for sp2 in reg.spaces_of_type("dining"):
			if str(((sp2 as Dictionary).get("target", {}) as Dictionary).get("prop_id", "")) == did:
				tagged = int((sp2 as Dictionary).get("capacity", 0)) == 12
	_ok(tagged, "it is a dining space with twelve places")

	# --- in the world: a workshop's machine follows the designer ---------------
	var shop := SpaceDesign.add_host(SpaceDesign.preset("workshop_bay"), "waste_bin")
	shop = SpaceDesign.add_host(shop, "waste_bin")
	var wres := PlacedPropService.place_model_at_xz(main, SpaceRoomBuilder.MODEL_ID,
		origin.x - 9.0, origin.z + 6.0, {"space_spec": shop, "yaw": 0.0})
	var wid := str(wres.get("prop_id", ""))
	made.append(wid)
	await _frames(tree, 12)
	var wrec := PlacedPropService.get_prop_record(main, wid)
	var hosts: Array = SpaceDesign.normalize(wrec.get("space_spec", {}))["hosts"]
	var bin_a := str((hosts[0] as Dictionary).get("prop_id", "")) if hosts.size() > 0 else ""
	var bin_b := str((hosts[1] as Dictionary).get("prop_id", "")) if hosts.size() > 1 else ""
	_ok(not bin_a.is_empty() and not bin_b.is_empty(), "the workshop placed its two bins")
	var wm: Node = load(MODAL).call("open", tree, {"prop_id": wid})
	await _frames(tree, 30)
	_ok(str(wm.call("room_type")) == "workshop", "Edit room… opens the workshop designer on it")
	var a_before := PlacedPropService.get_prop_record(main, bin_a).duplicate(true)
	var ha: Dictionary = (wm.call("current_spec") as Dictionary)["hosts"][0]
	var hb: Dictionary = (wm.call("current_spec") as Dictionary)["hosts"][1]
	var from := Vector3(float(ha["x"]), 0.3, float(ha["z"]))
	await HI.drag(vp, _screen_of(wm, from), _screen_of(wm, from + Vector3(0.0, 0.0, 1.5)), 14)
	await _frames(tree, 4)
	var ha2: Dictionary = SpaceDesign.item_by_id(wm.call("current_spec"), str(ha["id"]))
	_ok(float(ha2.get("z", 0.0)) - float(ha["z"]) > 1.0, "a real drag moves the bin in the designer",
		"%.2f -> %.2f sel=%s" % [float(ha["z"]), float(ha2.get("z", 0.0)), str(wm.call("selected_id"))])
	wm.call("select_item", str(hb["id"]))
	wm.call("remove_selected")
	await _frames(tree, 4)
	await _shot(main, tree, "workshop_edit")
	var apply := HI.find_button(wm, "Apply")
	if apply != null:
		await HI.click(vp, HI.center_of(apply))
	await _frames(tree, 20)
	var a_after := PlacedPropService.get_prop_record(main, bin_a)
	var moved := Vector2(float(a_after.get("x", 0.0)) - float(a_before.get("x", 0.0)),
		float(a_after.get("z", 0.0)) - float(a_before.get("z", 0.0))).length()
	_ok(moved > 1.0 and moved < 2.2, "Apply moves the dragged bin in the world", "%.2f m" % moved)
	_ok(PlacedPropService.get_prop_record(main, bin_b).is_empty(), "Apply deletes the bin removed in the designer")
	wm.call("close")
	await _frames(tree, 6)

	for pid in made:
		if loader != null and not str(pid).is_empty():
			loader.call("delete_prop_by_id", str(pid))
	await _frames(tree, 6)
	_ok(PlacedPropService.get_prop_record(main, bin_a).is_empty(), "deleting the workshop takes its bin with it")
	_ok(_fails.is_empty(), "done")
	return {"ok": _fails.is_empty(), "fails": _fails}
