extends RefCounted

## The Display Lab coverage studio on a REAL world with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/displaylab_coverage_check.gd -Label displaylab_cov -Timeout 900
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
## Opens the Display Lab through Main, clicks the placeholder rig in the list,
## checks the plain-word note and the tiles against the solver, clicks
## projector 2 and DRAGS its elevation slider (the dark spot moves to another
## latitude), clicks the other rigs (the Uncovered tile changes), undoes with
## Ctrl+Z / Ctrl+Y, clicks Flat wall and types the plan's hand case 1 (TR 0.25,
## 16:9, offset 200 %, 2500 lm, 0.40 m: 72.3", 1736 lx), links the width box
## to the distance, adds and removes a projector by clicks, saves / exports,
## audits the UI on both tabs and closes with Esc.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("displaylab %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


## A PNG of a viewport (nothing is saved where there is no renderer).
func _shot(v: Viewport, path: String) -> void:
	var tex := v.get_texture()
	var img := tex.get_image() if tex != null else null
	if img != null:
		img.save_png(path)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


## The screen centre of a control (a full-screen modal is zoomed, so through
## its own transform, not the rect corner).
func _center(c: Control) -> Vector2:
	return c.get_global_transform() * (c.size * 0.5)


func _reveal(c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is Collapsible:
			(p as Collapsible).set_open(true)
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
		p = p.get_parent()


func _click(tree: SceneTree, vp: Viewport, c: Control) -> void:
	_reveal(c)
	await _settle(tree, 4)
	await HarnessInput.click(vp, _center(c))
	await _settle(tree, 8)


func _pick_rig(ui: Control, tree: SceneTree, vp: Viewport, name: String) -> bool:
	var entries: Array = ui.get("_entries")
	var idx := -1
	for i in entries.size():
		if str((entries[i] as Dictionary)["name"]) == name:
			idx = i
	if idx < 0:
		return false
	var shell: DesignerShell = ui.call("shell")
	if shell.is_folded() and not shell.left_popup_shown():
		shell.show_left_popup()
		await _settle(tree, 4)
	var gal: DesignGallery = ui.call("gallery")
	await HarnessInput.click(vp, _center(gal.row_button(idx)))
	await _settle(tree, 10)
	if shell.left_popup_shown():
		shell.hide_left_popup()
		await _settle(tree, 4)
	return true


func _tile(ui: Control, caption: String) -> String:
	for t in ui.call("tiles") as Array:
		if str((t as Array)[0]) == caption:
			return str((t as Array)[1])
	return ""


func _dark_lat(ui: Control) -> float:
	var ll: PackedFloat64Array = (ui.call("result") as Dictionary).get("dark_latlon", PackedFloat64Array())
	return float(ll[0]) if ll.size() == 2 else NAN


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var dir := "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(dir)
	var lib_path := "user://displaylab_library.json"
	var lib_had := FileAccess.file_exists(lib_path)
	var lib_old := FileAccess.get_file_as_string(lib_path) if lib_had else ""
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	main.set("time_scale", 0.0)
	_ok(main.has_method("open_displaylab"), "Main hosts the Display Lab")
	var ui: Control = main.call("open_displaylab", {})
	await _settle(tree, 20)
	_ok(ui != null and bool(ui.call("is_open")), "the Display Lab opened")
	if ui == null:
		return {"ok": false, "fails": _fails}
	var shell: DesignerShell = ui.call("shell")

	# --- The placeholder rig by a REAL click in the list.
	var placeholder := "Three-laser globe (placeholder)"
	_ok(await _pick_rig(ui, tree, vp, placeholder), "the list holds the placeholder rig")
	_ok(str((ui.call("rig") as Dictionary)["name"]) == placeholder, "a click loads it (%s)" % str((ui.call("rig") as Dictionary)["name"]))
	var res: Dictionary = ui.call("solve_now")
	await _settle(tree, 6)
	_ok(bool(res.get("has_dark", false)) and absf(float(res["uncovered_frac"]) - 0.636) < 0.01,
		"it leaves about 64 %% of the sphere dark (%.3f)" % float(res["uncovered_frac"]))
	var lat0 := _dark_lat(ui)
	_ok(lat0 < -45.0, "the dark spot is at the bottom, on the stand (%.1f°)" % lat0)
	var note0 := ui.find_child("note_0", true, false) as Label
	_ok(note0 != null and note0.text.find("dark region") >= 0 and note0.text.find("bottom") >= 0,
		"the first note says so in words (%s)" % (note0.text if note0 != null else "-"))
	var unc0 := _tile(ui, "Uncovered")
	_ok(unc0 == UiText.pct(float(res["uncovered_frac"]), 1), "the Uncovered tile is the solver's number (%s)" % unc0)
	_ok(shell.badge != null and shell.badge.visible and shell.badge.text.find("Estimated") >= 0, "the header says the numbers are estimates")
	var dark_mi := ui.find_child("DarkSpot", true, false) as Node3D
	_ok(dark_mi != null and dark_mi.visible, "the dark spot is marked on the sphere")
	var studio: StudioViewport = ui.call("studio")
	_shot(studio.viewport, "%s/sphere.png" % dir)
	_shot(vp, "%s/sphere_ui.png" % dir)
	var audit := UiAudit.run(vp)
	print("displaylab: ui audit (sphere) - %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the Sphere tab has no UI audit errors")

	# --- Projector 2 by a REAL click, its elevation slider by a REAL drag.
	var sel1 := ui.find_child("sel_p1", true, false) as Button
	_ok(sel1 != null, "there is a button for projector 2")
	if sel1 != null:
		await _click(tree, vp, sel1)
	_ok(int(ui.call("selected")) == 1, "a click on P2 selects it")
	var card1 := ui.find_child("p1_card", true, false) as Collapsible
	var card0 := ui.find_child("p0_card", true, false) as Collapsible
	_ok(card1 != null and not card1.folded and card0 != null and card0.folded, "its card opens and the others fold")
	var sl := ui.find_child("p1_elevation", true, false) as HSlider
	_ok(sl != null, "projector 2 has an elevation slider")
	if sl != null:
		_reveal(sl)
		await _settle(tree, 6)
		var e0 := sl.value
		var frac0 := (sl.value - sl.min_value) / (sl.max_value - sl.min_value)
		var target := -85.0
		var frac1 := (target - sl.min_value) / (sl.max_value - sl.min_value)
		var gt := sl.get_global_transform()
		var a := gt * Vector2(frac0 * sl.size.x, sl.size.y * 0.5)
		var b := gt * Vector2(frac1 * sl.size.x, sl.size.y * 0.5)
		await HarnessInput.drag(vp, a, b, 16)
		await _settle(tree, 6)
		await tree.create_timer(0.8).timeout
		_ok(sl.value < e0 - 30.0, "the drag moves the slider (%.0f° → %.0f°)" % [e0, sl.value])
		var p1el := float((((ui.call("rig") as Dictionary)["projectors"] as Array)[1] as Dictionary)["pose"]["elevation_deg"])
		_ok(absf(p1el - sl.value) < 0.6, "the rig follows the slider (%.1f°)" % p1el)
		var res2: Dictionary = ui.call("solve_now")
		await _settle(tree, 4)
		var lat1 := _dark_lat(ui)
		_ok(not is_nan(lat1) and absf(lat1 - lat0) > 5.0, "the dark spot moves to another latitude (%.1f° → %.1f°)" % [lat0, lat1])
		_ok(_tile(ui, "Uncovered") == UiText.pct(float(res2["uncovered_frac"]), 1), "the Uncovered tile follows the solve (%s)" % _tile(ui, "Uncovered"))
		_shot(studio.viewport, "%s/sphere_dragged.png" % dir)
	# Elevation alone shifts caps that do not overlap; the tile changes with a
	# whole other arrangement.
	var unc_before := _tile(ui, "Uncovered")
	_ok(await _pick_rig(ui, tree, vp, "Three on the equator, 4 radii out"), "the list holds the 4-radii reference rig")
	var r3: Dictionary = ui.call("solve_now")
	_ok(_tile(ui, "Uncovered") != unc_before and absf(float(r3["uncovered_frac"]) - 0.0534) < 0.01,
		"another rig changes the Uncovered tile (%s → %s, analytic 5.3 %%)" % [unc_before, _tile(ui, "Uncovered")])
	_ok(await _pick_rig(ui, tree, vp, "Four-projector sphere (tetrahedral)"), "the list holds the tetrahedral rig")
	var r4: Dictionary = ui.call("solve_now")
	_ok(float(r4["uncovered_frac"]) < 0.001 and not bool(r4["has_dark"]), "four projectors cover the whole sphere")
	_ok(not (ui.find_child("DarkSpot", true, false) as Node3D).visible, "so there is no dark-spot marker")
	_ok(await _pick_rig(ui, tree, vp, placeholder), "back to the placeholder")
	ui.call("solve_now")

	# --- Undo / redo of a rig edit by the keyboard.
	vp.gui_release_focus()
	var d0 := float((((ui.call("rig") as Dictionary)["projectors"] as Array)[0] as Dictionary)["pose"]["distance_m"])
	ui.call("set_field", "p0.pose.distance_m", d0 + 0.5)
	await _settle(tree, 4)
	await HarnessInput.key(vp, KEY_Z, true)
	await _settle(tree, 6)
	var d1 := float((((ui.call("rig") as Dictionary)["projectors"] as Array)[0] as Dictionary)["pose"]["distance_m"])
	_ok(absf(d1 - d0) < 1e-6, "Ctrl+Z puts the distance back (%.2f)" % d1)
	await HarnessInput.key(vp, KEY_Y, true)
	await _settle(tree, 6)
	var d2 := float((((ui.call("rig") as Dictionary)["projectors"] as Array)[0] as Dictionary)["pose"]["distance_m"])
	_ok(absf(d2 - (d0 + 0.5)) < 1e-6, "Ctrl+Y does it again (%.2f)" % d2)
	await HarnessInput.key(vp, KEY_Z, true)
	await _settle(tree, 6)

	# --- Flat wall by a REAL click; the plan's hand case 1.
	var sel0 := ui.find_child("sel_p0", true, false) as Button
	await _click(tree, vp, sel0)
	var twall := ui.find_child("tab_wall", true, false) as Button
	_ok(twall != null, "there is a Flat wall tab")
	await _click(tree, vp, twall)
	_ok(int(ui.call("tab")) == 1 and (ui.call("wall_view") as Control).is_visible_in_tree() and not studio.visible,
		"a click on Flat wall shows the wall and hides the studio")
	ui.call("set_field", "p0.spec.projector.throw_ratio", 0.25)
	ui.call("set_field", "p0.spec.projector.offset_v", 2.0)
	ui.call("set_field", "p0.spec.projector.lumens", 2500.0)
	ui.call("set_field", "wall.distance_m", 0.40)
	await _settle(tree, 6)
	var lb: Dictionary = ui.call("wall_labels")
	var nums: Dictionary = ui.call("wall_numbers")
	_ok(str(lb.get("diag", "")) == "72.3\"", "the diagonal reads 72.3\" (%s)" % str(lb.get("diag", "")))
	_ok(absf(float(nums.get("lux", 0.0)) - 1736.1) < 0.6 and str(lb.get("lux", "")) == "1736 lx", "the light reads 1736 lx (%s)" % str(lb.get("lux", "")))
	_ok(str(lb.get("width", "")) == "1.600 m" and str(lb.get("bottom", "")) == "0.450 m" and str(lb.get("top", "")) == "1.350 m",
		"1.600 m wide, 0.450 m to 1.350 m above the lens (%s, %s, %s)" % [str(lb.get("width", "")), str(lb.get("bottom", "")), str(lb.get("top", ""))])
	var ov := ui.find_child("p0_offset_v", true, false) as SpinBox
	_ok(ov != null and absf(ov.value - 200.0) < 0.01, "the lens-shift box shows 200 %% (%.0f)" % (ov.value if ov != null else -1.0))
	var wd := ui.find_child("wall_distance", true, false) as SpinBox
	var ww := ui.find_child("wall_width", true, false) as SpinBox
	_ok(wd != null and absf(wd.value - 0.4) < 0.001 and ww != null and absf(ww.value - 1.6) < 0.001, "the distance and width boxes agree (0.40 m, 1.60 m)")
	if ww != null:
		ww.value = 2.0
		await _settle(tree, 4)
		_ok(absf(float((ui.call("wall_numbers") as Dictionary)["w_m"]) - 2.0) < 1e-6 and absf(wd.value - 0.5) < 0.001,
			"typing a width of 2.0 m moves the wall to 0.50 m (%.3f)" % wd.value)
		ui.call("set_field", "wall.distance_m", 0.40)
		await _settle(tree, 4)
	_shot(vp, "%s/flat_wall.png" % dir)
	var audit2 := UiAudit.run(vp)
	print("displaylab: ui audit (flat wall) - %s" % UiAudit.summary_line(audit2))
	_ok(int(audit2.get("errors", 0)) == 0, "the Flat wall tab has no UI audit errors")
	var tsphere := ui.find_child("tab_sphere", true, false) as Button
	await _click(tree, vp, tsphere)
	_ok(int(ui.call("tab")) == 0 and studio.visible, "a click on Sphere brings the studio back")

	# --- Add and remove a projector by clicks.
	var addb := ui.find_child("add_projector", true, false) as Button
	await _click(tree, vp, addb)
	_ok(((ui.call("rig") as Dictionary)["projectors"] as Array).size() == 4, "Add a projector makes four")
	var r5: Dictionary = ui.call("solve_now")
	_ok(int(r5.get("projectors", 0)) == 4, "the solver sees four")
	var rm3 := ui.find_child("p3_remove", true, false) as Button
	_ok(rm3 != null, "the new card has a Remove button")
	if rm3 != null:
		await _click(tree, vp, rm3)
		_ok(((ui.call("rig") as Dictionary)["projectors"] as Array).size() == 3, "Remove takes it out again")

	# --- Save and export.
	var out: String = ui.call("export_files")
	_ok(FileAccess.file_exists(out + "/coverage.json") and FileAccess.file_exists(out + "/coverage.png"), "Export writes the numbers and the map")
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(out + "/coverage.json"))
	_ok(doc is Dictionary and ((doc as Dictionary).get("coverage", {}) as Dictionary).has("uncovered_frac"), "the exported JSON carries the coverage")
	var saveb := ui.find_child("save_design", true, false) as Button
	await _click(tree, vp, saveb)
	var lib: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(lib_path)) if FileAccess.file_exists(lib_path) else {}
	var kept := false
	for e in lib.get("designs", []) as Array:
		if str((e as Dictionary).get("kind", "")) == "rig":
			kept = true
	_ok(kept, "Save design keeps the rig in the library")
	if lib_had:
		var fw := FileAccess.open(lib_path, FileAccess.WRITE)
		fw.store_string(lib_old)
	elif FileAccess.file_exists(lib_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(lib_path))

	# --- Esc closes it.
	vp.gui_release_focus()
	await HarnessInput.key(vp, KEY_ESCAPE)
	await _settle(tree, 6)
	_ok(not bool(ui.call("is_open")), "Esc closed the Display Lab")
	if toasts != null:
		toasts.set("visible", true)
	print("displaylab: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
