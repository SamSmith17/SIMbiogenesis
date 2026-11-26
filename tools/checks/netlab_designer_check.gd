extends RefCounted

## The Network Designer on a REAL world with REAL input (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/netlab_designer_check.gd -Label netlab
## Run it at 1080 and with -UserArgs @("--window-size=1280x720").
## Opens it through Main, clicks a built-in in the gallery, audits the UI,
## adds a device from the Add device flyout, undoes / redoes it, clicks a
## cable and deletes it, drags port to port to run it again, looks at the
## Studio and the Build list, fixes a PoE problem with the Fix button, runs
## Design it for me…, round-trips a share code, exports the files, saves and
## forgets a design (library restored), and applies it to the site's graph.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("netlab %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func _reveal(c: Control) -> void:
	var p := c.get_parent()
	while p != null:
		if p is Collapsible:
			(p as Collapsible).set_open(true)
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
		p = p.get_parent()


func _click_btn(ui: Control, tree: SceneTree, vp: Viewport, b: Button) -> void:
	_reveal(b)
	await _settle(tree, 4)
	await HarnessInput.click(vp, HarnessInput.center_of(b))
	await _settle(tree, 8)


func _dg(ui: Control, p: Vector2) -> Vector2:
	var dgm: Control = ui.call("diagram")
	return dgm.get_global_transform() * p


func _errors(d: Dictionary) -> int:
	var n := 0
	for c in d.get("checks", []) as Array:
		if str((c as Dictionary)["level"]) == "error":
			n += 1
	return n


func run(main: Node, harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var vp := main.get_viewport()
	var dir := "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(dir)
	var lib_path := "user://netlab_library.json"
	var lib_had := FileAccess.file_exists(lib_path)
	var lib_old := FileAccess.get_file_as_string(lib_path) if lib_had else ""
	var toasts := main.get_node_or_null("UILayer/ToastUI")
	if toasts != null:
		toasts.set("visible", false)
	main.set("time_scale", 0.0)
	_ok(main.has_method("open_netlab"), "Main hosts the Network Designer")
	var ui: Control = main.call("open_netlab", {})
	await _settle(tree, 20)
	_ok(ui != null and bool(ui.call("is_open")), "the Network Designer opened")
	if ui == null:
		return {"ok": false, "fails": _fails}
	var shell: DesignerShell = ui.call("shell")
	# --- A built-in by a REAL click in the gallery.
	var entries: Array = ui.get("_entries")
	var idx := -1
	for i in entries.size():
		if str((entries[i] as Dictionary)["name"]) == "Starlink camp (UniFi)":
			idx = i
	_ok(idx >= 0, "the gallery lists the Starlink built-in")
	if shell.is_folded() and not shell.left_popup_shown():
		shell.show_left_popup()
		await _settle(tree, 4)
	var gal: DesignGallery = ui.call("gallery")
	await _click_btn(ui, tree, vp, gal.row_button(idx))
	if shell.left_popup_shown():
		shell.hide_left_popup()
		await _settle(tree, 4)
	var spec: Dictionary = ui.call("spec")
	_ok(str(spec["name"]) == "Starlink camp (UniFi)", "a click loads the built-in (%s)" % spec["name"])
	var n0 := (spec["devices"] as Array).size()
	await _settle(tree, 10)
	(ui.call("diagram") as Control).call("fit")
	await _settle(tree, 4)
	vp.get_texture().get_image().save_png("%s/diagram.png" % dir)
	var audit := UiAudit.run(vp)
	print("netlab: ui audit — %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the open designer has no UI audit errors")
	_ok(_errors(ui.call("design")) == 0, "the built-in has no problems")
	# --- Add device from the flyout, then Ctrl+Z / Ctrl+Y.
	shell.show_flyout("devices")
	await _settle(tree, 6)
	vp.get_texture().get_image().save_png("%s/add_device.png" % dir)
	var addb := ui.find_child("dev_esp_board", true, false) as Button
	_ok(addb != null, "the Add device flyout lists the ESP board")
	_ok(addb != null and addb.get_node_or_null("pic") != null, "each device in the list has its picture")
	if addb != null:
		await _click_btn(ui, tree, vp, addb)
	spec = ui.call("spec")
	_ok((spec["devices"] as Array).size() == n0 + 1, "a click adds a device (%d)" % (spec["devices"] as Array).size())
	shell.hide_flyout()
	await _settle(tree, 4)
	await HarnessInput.key(vp, KEY_Z, true)
	await _settle(tree, 6)
	_ok(((ui.call("spec") as Dictionary)["devices"] as Array).size() == n0, "Ctrl+Z takes it away")
	await HarnessInput.key(vp, KEY_Y, true)
	await _settle(tree, 6)
	_ok(((ui.call("spec") as Dictionary)["devices"] as Array).size() == n0 + 1, "Ctrl+Y puts it back")
	await HarnessInput.key(vp, KEY_Z, true)
	await _settle(tree, 6)
	# --- A cable: click it, Delete, then drag port to port to run it again.
	var dgm: Control = ui.call("diagram")
	var lay: Dictionary = dgm.get("lay")
	var cab: Dictionary = {}
	for c in lay["cables"] as Array:
		var cd := c as Dictionary
		if (lay["devices"] as Dictionary).has(cd["a"]) and str(cd["chip"]).find("PoE") < 0:
			cab = cd
			break
	_ok(not cab.is_empty(), "the diagram draws a plain cable")
	if not cab.is_empty():
		var l0 := ((ui.call("spec") as Dictionary)["links"] as Array).size()
		var link := NetSpec.link(ui.call("spec"), str(cab["uid"])).duplicate(true)
		var pts: PackedVector2Array = cab["pts"]
		var mid := (pts[2] + pts[3]) * 0.5
		var longest := 0.0
		for k in range(1, pts.size() - 2):
			if pts[k].distance_to(pts[k + 1]) > longest:
				longest = pts[k].distance_to(pts[k + 1])
				mid = (pts[k] + pts[k + 1]) * 0.5
		var at := _dg(ui, dgm.call("to_screen", mid))
		HarnessInput.mouse_move(vp, at)
		await _settle(tree, 3)
		await HarnessInput.click(vp, at)
		await _settle(tree, 6)
		var hov := vp.gui_get_hovered_control()
		print("netlab: cable click at %s (page %s) hovered %s, diagram rect %s" % [str(at), str(mid),
			str(hov.get_path()) if hov != null else "-", str(dgm.get_global_rect())])
		_ok(str(ui.call("selected_cable")) == str(cab["uid"]), "a click on the cable selects it (got %s / %s, picked %s)" % [
			ui.call("selected_cable"), ui.call("selected_device"), NetSheet.cable_at(lay, mid, 3.0)])
		vp.get_texture().get_image().save_png("%s/cable_selected.png" % dir)
		await HarnessInput.key(vp, KEY_DELETE)
		await _settle(tree, 6)
		_ok(((ui.call("spec") as Dictionary)["links"] as Array).size() == l0 - 1, "Delete unplugs it")
		var a := str(link["a"]["dev"])
		var b := str(link["b"]["dev"])
		var pa: Vector2 = dgm.call("port_screen", a, str(link["a"]["port"]))
		var pb: Vector2 = dgm.call("port_screen", b, str(link["b"]["port"]))
		_ok(pa != Vector2.INF and pb != Vector2.INF, "both ports are on the diagram")
		if pa != Vector2.INF and pb != Vector2.INF:
			await HarnessInput.drag(vp, _dg(ui, pa), _dg(ui, pb), 14)
			await _settle(tree, 8)
			var sp2: Dictionary = ui.call("spec")
			var back := false
			for l in sp2["links"] as Array:
				var ld := l as Dictionary
				if (str(ld["a"]["dev"]) == a and str(ld["b"]["dev"]) == b) or (str(ld["a"]["dev"]) == b and str(ld["b"]["dev"]) == a):
					back = true
			_ok(back, "a drag from port to port runs the cable again")
	# --- The diagram's zoom buttons; a card clicked shows its picture.
	var z0 := float(dgm.get("zoom"))
	var zin := dgm.find_child("zoom_in", true, false) as Button
	_ok(zin != null, "the diagram has zoom buttons")
	if zin != null:
		await _click_btn(ui, tree, vp, zin)
		_ok(float(dgm.get("zoom")) > z0, "a click on + zooms in (%.2f → %.2f)" % [z0, float(dgm.get("zoom"))])
		dgm.call("fit")
		await _settle(tree, 4)
	var any_uid := str(((ui.call("spec") as Dictionary)["devices"] as Array)[0]["uid"])
	var dp: Vector2 = dgm.call("device_screen", any_uid)
	HarnessInput.mouse_move(vp, _dg(ui, dp))
	await _settle(tree, 3)
	await HarnessInput.click(vp, _dg(ui, dp))
	await _settle(tree, 8)
	_ok(str(ui.call("selected_device")) == any_uid and ui.find_child("card_pic", true, false) != null,
		"a click on a card selects it and the card shows its picture (%s)" % str(ui.call("selected_device")))
	vp.get_texture().get_image().save_png("%s/device_card.png" % dir)
	# --- The Studio and the Build list by REAL clicks on the tabs.
	var tabs := ui.find_child("net_tabs", true, false) as TabBar
	await HarnessInput.click(vp, tabs.get_global_transform() * tabs.get_tab_rect(1).get_center())
	await _settle(tree, 20)
	var studio: StudioViewport = ui.call("studio")
	_ok(studio.visible, "a click on Studio shows the studio")
	var bld: NetBuilder = ui.call("builder")
	_ok(bld.jacks().size() == ((ui.call("spec") as Dictionary)["devices"] as Array).size(), "every device stands in the studio")
	studio.viewport.get_texture().get_image().save_png("%s/studio.png" % dir)
	var other_uid := ""
	for d0 in (ui.call("spec") as Dictionary)["devices"] as Array:
		if str(d0["uid"]) != any_uid:
			other_uid = str(d0["uid"])
			break
	_ok(bld.label_visible(any_uid) and not bld.label_visible(other_uid), "the studio names only the selected device")
	var nb := ui.find_child("studio_names", true, false) as Button
	if nb != null:
		await _click_btn(ui, tree, vp, nb)
	_ok(nb != null and bld.label_visible(other_uid), "a click on Names names every device")
	studio.viewport.get_texture().get_image().save_png("%s/studio_names.png" % dir)
	if nb != null:
		await _click_btn(ui, tree, vp, nb)
	await HarnessInput.click(vp, tabs.get_global_transform() * tabs.get_tab_rect(2).get_center())
	await _settle(tree, 8)
	_ok((ui.find_child("net_bom", true, false) as Control).visible, "a click on Build list shows it")
	vp.get_texture().get_image().save_png("%s/build_list.png" % dir)
	await HarnessInput.click(vp, tabs.get_global_transform() * tabs.get_tab_rect(0).get_center())
	await _settle(tree, 6)
	# --- A PoE problem and its Fix button.
	var bad := NetSpec.empty("PoE test")
	var r := NetSpec.add_device(bad, "gen_router")
	var ap := NetSpec.add_device(bad, "ui_u6_plus")
	NetSpec.connect_devices(bad, r, ap, "ethernet")
	ui.call("close")
	await _settle(tree, 4)
	ui = main.call("open_netlab", {"spec": bad})
	await _settle(tree, 12)
	var e0 := _errors(ui.call("design"))
	_ok(e0 > 0, "an AP on a router with no PoE is a problem (%d)" % e0)
	var fixb := ui.find_child("fix", true, false) as Button
	_ok(fixb != null, "the problem has a Fix button")
	if fixb != null:
		await _click_btn(ui, tree, vp, fixb)
		_ok(_errors(ui.call("design")) < e0, "Fix solves it (%d left)" % _errors(ui.call("design")))
		vp.get_texture().get_image().save_png("%s/fixed.png" % dir)
	# --- Design it for me… by REAL clicks.
	shell = ui.call("shell")
	shell.show_flyout("wizard")
	await _settle(tree, 6)
	var go := ui.find_child("wiz_design", true, false) as Button
	_ok(go != null, "the wizard has a Design button")
	if go != null:
		await _click_btn(ui, tree, vp, go)
		var ws: Dictionary = ui.call("spec")
		_ok((ws["devices"] as Array).size() >= 5, "the wizard designs a network (%d devices)" % (ws["devices"] as Array).size())
		_ok(_errors(ui.call("design")) == 0, "the wizard's network has no problems")
		vp.get_texture().get_image().save_png("%s/wizard.png" % dir)
	# --- Share code, export.
	var code: String = ui.call("share_code")
	var key0 := NetSpec.key_of(NetPack.clean(ui.call("spec")))
	_ok(bool(ui.call("load_code", code)) and NetSpec.key_of(ui.call("spec")) == key0, "a share code reads back to the same design")
	var out: String = ui.call("export_files")
	_ok(FileAccess.file_exists(out + "/diagram.svg") and FileAccess.file_exists(out + "/bom.csv") and FileAccess.file_exists(out + "/design.json"),
		"Export writes the diagram, build list and design")
	# --- Save to the library and forget it.
	ui.call("save_design")
	await _settle(tree, 4)
	var lib: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(lib_path)) if FileAccess.file_exists(lib_path) else {}
	_ok((lib.get("designs", []) as Array).size() >= 1, "Save design keeps it in the library")
	# --- Apply to site by a REAL click; the graph gets the devices.
	var view: Node = ServiceLocator.graph()
	var model: GraphModel = view.get("model")
	var before := 0
	for it in model.items:
		if str((it as Dictionary).get("specs", {}).get("net_design", "")) != "":
			before += 1
	var applyb := ui.find_child("apply", true, false) as Button
	await _click_btn(ui, tree, vp, applyb)
	var after := 0
	for it in model.items:
		if str((it as Dictionary).get("specs", {}).get("net_design", "")) != "":
			after += 1
	_ok(after == ((ui.call("spec") as Dictionary)["devices"] as Array).size(), "Apply to site puts every device on the graph (%d → %d)" % [before, after])
	# Clean up: an empty design removes them, the library is put back.
	view.call("apply_network_design", NetSpec.empty(), {})
	if lib_had:
		var fw := FileAccess.open(lib_path, FileAccess.WRITE)
		fw.store_string(lib_old)
	elif FileAccess.file_exists(lib_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(lib_path))
	ui.call("close")
	await _settle(tree, 4)
	if toasts != null:
		toasts.set("visible", true)
	_ok(not bool(ui.call("is_open")), "the Network Designer closes")
	return {"ok": _fails.is_empty(), "fails": _fails}
