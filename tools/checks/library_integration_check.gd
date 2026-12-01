extends RefCounted

## The one library with REAL input (sandbox; plan "One library"):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/library_integration_check.gd -Label library
##   (and with -UserArgs @("--window-size=1280x720"))
## The graph sidebar's rows get their pictures; typing "EG4" finds the
## Controller Lab's EG4 under its old graph label; a real drag of that row
## onto the canvas makes a controller node carrying its design and model; a
## dome design placed from the library stands on the site with a STRUCTURE
## node bound to it; that node's Design… button opens the dome designer;
## the U Library shows the same entry with a picture; the graph's People
## button adds a habitat. UiAudit. Everything it adds is removed again.

const HI := preload("res://core/terrain/harness/harness_input.gd")

var _fails: Array = []
var _dir := "user://screenshots/library_integration"


func _ok(cond: bool, what: String) -> void:
	print("library-integration %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _shot(main: Node, name: String) -> void:
	DirAccess.make_dir_recursive_absolute(_dir)
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _wait_thumbs(tree: SceneTree, src: Object, fn: String, limit: int = 2400) -> int:
	var waited := 0
	while int(src.call(fn)) > 0 and waited < limit:
		await tree.process_frame
		waited += 1
	return waited


func _ids(model: Object) -> Dictionary:
	var out := {}
	for it in model.call("get_items_in_scope", "root"):
		out[str((it as Dictionary).get("id", ""))] = true
	return out


func _new_items(model: Object, before: Dictionary) -> Array:
	var out: Array = []
	for it in model.call("get_items_in_scope", "root"):
		if not before.has(str((it as Dictionary).get("id", ""))):
			out.append(it)
	return out


func run(main: Node, _harness: Node) -> Dictionary:
	if _harness != null and "shots_dir" in _harness:
		var sd := str(_harness.get("shots_dir"))
		if sd.begins_with("user://"):
			_dir = sd
		elif not sd.is_empty():
			_dir = "user://screenshots/%s" % sd
	var tree := main.get_tree()
	var vp := main.get_viewport()
	if is_instance_valid(CursorController):
		CursorController.set_paused(true)
	var sgv: Node = ServiceLocator.graph()
	_ok(sgv != null, "the graph view is on the scene")
	if sgv == null:
		return {"ok": false, "fails": _fails}
	var model: Object = sgv.get("model")
	sgv.call("open_graph_view")
	sgv.set("_sidebar_r_open", true)
	await _frames(tree, 10)
	var lp: Control = sgv.get("_lib_panel")
	_ok(lp != null and lp.is_visible_in_tree(), "the graph's library sidebar is open")
	if lp == null:
		return {"ok": false, "fails": _fails}

	# ---- Search finds the Controller Lab's EG4 under its old label --------
	var search: LineEdit = null
	for le in lp.find_children("*", "LineEdit", true, false):
		if (le as LineEdit).placeholder_text.begins_with("Search"):
			search = le
			break
	_ok(search != null, "the sidebar has a search box")
	search.grab_focus()
	search.text = "eg4 6000xp"
	search.text_changed.emit(search.text)
	await _frames(tree, 6)
	var row: Button = null
	for b in lp.find_children("*", "Button", true, false):
		var bb := b as Button
		if bb.has_meta("entry_id") and str(bb.get_meta("entry_id")).begins_with("ctrllab:") \
				and bb.is_visible_in_tree():
			row = bb
			break
	_ok(row != null, "typing 'eg4 6000xp' shows a Controller Lab row")
	var waited := await _wait_thumbs(tree, lp, "thumbnails_pending")
	var tr := row.find_child("Thumb", true, false) as TextureRect if row != null else null
	_ok(tr != null and tr.texture != null, "the row has its picture (after %d frames)" % waited)
	_shot(main, "01_sidebar_search")

	# ---- A real drag onto the canvas makes the node ------------------------
	if row != null:
		var before := _ids(model)
		var canvas: Control = sgv.get("_graph_canvas")
		var to := canvas.get_global_rect().get_center()
		await HI.drag(vp, HI.center_of(row), to, 16)
		await _frames(tree, 10)
		var added := _new_items(model, before)
		var ctrl: Dictionary = {}
		for it in added:
			if str((it as Dictionary).get("type", "")) == "controller":
				ctrl = it
		var sp: Dictionary = ctrl.get("specs", {}) if not ctrl.is_empty() else {}
		_ok(not ctrl.is_empty(), "a real drag of the row onto the canvas adds a controller")
		_ok(not str(sp.get("model_id", "")).is_empty() and sp.get("controller_spec") is Dictionary,
			"it carries its design and its model (%s)" % str(sp.get("model_id", "")))
		_ok(DesignerRegistry.for_item(ctrl) == "ctrllab", "the registry says the Controller Lab made it")
		_shot(main, "02_controller_dropped")
		for it in added:
			model.call("remove_item", str((it as Dictionary).get("id", "")))
	search.text = ""
	search.text_changed.emit("")
	await _frames(tree, 4)

	# ---- A dome design placed from the library: a structure node ----------
	var dome_e: Dictionary = {}
	for e in LibraryCatalog.listed():
		if str((e as Dictionary).get("designer", "")) == "domelab":
			dome_e = e
			break
	_ok(not dome_e.is_empty(), "the library lists the dome designer's designs")
	var loader: Node = main.get_node_or_null("TerrainLoader")
	var player: Node3D = main.get_node_or_null("Player") as Node3D
	var at := (player.global_position if player != null else Vector3.ZERO) + Vector3(14.0, 0.0, 6.0)
	at.y = TerrainSurfaceQuery.ground_height_at(main, at.x, at.z)
	var before2 := _ids(model)
	var why := LibraryActions.place(tree, dome_e, at)
	await _frames(tree, 30)
	_ok(why.is_empty(), "Place from the library places it (%s)" % why)
	var structure: Dictionary = {}
	for it in _new_items(model, before2):
		if str((it as Dictionary).get("type", "")) == "structure":
			structure = it
	var bound := str((structure.get("specs", {}) as Dictionary).get("bound_prop_id", "")) if not structure.is_empty() else ""
	_ok(not structure.is_empty() and not bound.is_empty(), "a structure node is bound to the placed dome")
	var rec := PlacedPropService.get_prop_record(main, bound) if not bound.is_empty() else {}
	_ok(rec.get("domelab_spec") is Dictionary and str(rec.get("graph_item_id", "")) == str(structure.get("id", "x")),
		"the prop carries the design and points back at its node")

	# ---- Its Design… button opens the dome designer on it -----------------
	if not structure.is_empty():
		sgv.call("open_graph_view")
		await _frames(tree, 6)
		var canvas2: Control = sgv.get("_graph_canvas")
		canvas2.call("_select_item", str(structure["id"]))
		await _frames(tree, 8)
		var insp: Control = sgv.get("_inspector_panel")
		var dbtn: Button = insp.find_child("design_node", true, false) as Button if insp != null else null
		_ok(dbtn != null and dbtn.is_visible_in_tree(), "the structure's inspector has one Design… button")
		_shot(main, "03_structure_inspector")
		if dbtn != null:
			await HI.click(vp, HI.center_of(dbtn))
			await _frames(tree, 20)
			var dome: Control = loader.call("domelab_designer") if loader != null and loader.has_method("domelab_designer") else null
			_ok(dome != null and dome.is_visible_in_tree(), "a real click on it opens the dome designer")
			_shot(main, "04_dome_designer")
			# ---- Find in library from the designer's header --------------
			var fb := dome.find_child("find_in_library", true, false) as Button if dome != null else null
			_ok(fb != null and fb.is_visible_in_tree(), "the designer's header has Find in library")
			if fb != null:
				await HI.click(vp, HI.center_of(fb))
				await _frames(tree, 12)
				var lib0: Control = main.get("unified_library_ui")
				_ok(dome != null and not dome.is_visible_in_tree(), "a real click on it closes the designer")
				var only := str(lib0.call("designer_only")) if lib0 != null else ""
				var shown := 0
				var wrong := 0
				if lib0 != null:
					for card in ((lib0.get("_sections") as Dictionary).get("Library", {}) as Dictionary).get("cards", []):
						if (card as Control).is_visible_in_tree():
							shown += 1
							var le: Dictionary = ((card as Control).get_meta("entry") as Dictionary).get("entry", {})
							if str(le.get("designer", "")) != "domelab":
								wrong += 1
				_ok(lib0 != null and lib0.visible and only == "domelab" and shown > 0 and wrong == 0,
					"…and the Library shows only the dome designs (%d, %d others)" % [shown, wrong])
				_shot(main, "04b_find_in_library")
				if lib0 != null:
					lib0.call("close")
			while is_instance_valid(CursorController) and CursorController.has_blocking_modal():
				if not CursorController.pop_top_modal():
					break
			await _frames(tree, 6)
	# ---- The prop editor has one Edit in designer -------------------------
	if not bound.is_empty():
		var pe: Control = main.get_node_or_null("UILayer/PlacedPropEditUI")
		if pe != null:
			pe.call("open_for_prop", bound)
			await _frames(tree, 8)
			var eb := pe.find_child("edit_in_designer", true, false) as Button
			_ok(eb != null and eb.is_visible_in_tree() and eb.text.contains("Domes"),
				"the prop editor has one Edit in designer (%s)" % (eb.text if eb != null else "none"))
			_shot(main, "04c_prop_editor")
			pe.call("close")
			await _frames(tree, 4)
	# ---- The world drawer adds a placed design back as its structure ------
	if not bound.is_empty():
		model.call("remove_item", str(structure.get("id", "")))
		PlacedPropService.update_prop_record(main, bound, {"graph_item_id": ""}, false)
		await _frames(tree, 4)
		var row_w: Dictionary = {}
		for r in GraphWorldInventory.collect(sgv):
			if str((r as Dictionary).get("id", "")) == "prop:" + bound:
				row_w = r
		_ok(not row_w.is_empty() and str(row_w.get("name", "")).contains("Domes"),
			"the world drawer lists the dome as a design (%s)" % str(row_w.get("name", "")))
		if not row_w.is_empty():
			var ok_add := bool((row_w["add"] as Callable).call())
			await _frames(tree, 4)
			var gid2 := str(sgv.call("find_item_by_bound_prop_id", bound))
			_ok(ok_add and not gid2.is_empty() and str(model.call("get_item", gid2).get("type", "")) == "structure",
				"its Add makes the structure node again")
			structure = model.call("get_item", gid2)
	if not bound.is_empty() and loader != null:
		loader.call("delete_prop_by_id", bound)
		await _frames(tree, 6)
		_ok(str(sgv.call("find_item_by_bound_prop_id", bound)).is_empty(), "deleting the dome removes its node")

	# ---- The U Library shows the same entry with its picture --------------
	main.call("open_unified_library")
	await _frames(tree, 6)
	var lib: Control = main.get("unified_library_ui")
	_ok(lib != null and lib.visible, "the U Library opens")
	if lib != null:
		var chip := lib.find_child("section_library", true, false) as Button
		if chip != null:
			await HI.click(vp, HI.center_of(chip))
		else:
			lib.call("open", "Library")
		await _frames(tree, 6)
		var card: Control = lib.call("card_for", str(dome_e.get("label", "")))
		_ok(card != null and card.is_visible_in_tree(), "the dome design is a card in its Library section")
		await _wait_thumbs(tree, lib.get("_thumbs"), "pending")
		var pic := false
		if card != null:
			for t in card.find_children("*", "TextureRect", true, false):
				if (t as TextureRect).texture is ImageTexture:
					pic = true
		_ok(pic, "…with the same picture")
		_shot(main, "05_u_library")
		var audit := UiAudit.run(vp)
		print("library-integration: ui audit — %s" % UiAudit.summary_line(audit))
		_ok(int(audit.get("errors", 0)) == 0, "the Library page has no UI audit errors")
		lib.call("close")
		await _frames(tree, 4)

	# ---- A design saved in a designer shows under Yours --------------------
	var lib_path := DomeLabPresets.LIBRARY_PATH
	var had := FileAccess.file_exists(lib_path)
	var old_text := FileAccess.get_file_as_string(lib_path) if had else ""
	var designs := DomeLabPresets.load_library()
	designs.append({"id": "lib_check", "name": "Library check dome",
		"spec": (DomeLabPresets.builtins()[0] as Dictionary)["spec"]})
	DomeLabPresets.save_library(designs)
	sgv.call("open_graph_view")
	await _frames(tree, 6)
	var lib_tab: Button = sgv.get("_lib_tab_btn")
	if lib_tab != null and not lp.is_visible_in_tree():
		await HI.click(vp, HI.center_of(lib_tab))
	await _frames(tree, 30)
	_ok(lp.is_visible_in_tree(), "the Library tab is back on the sidebar")
	var yb := lp.call("entry_button", "yours:domelab:lib_check") as Button
	_ok(yb != null, "a design saved in the dome designer is in the sidebar")
	var chip_y := lp.find_child("filter_yours", true, false) as Button
	if chip_y != null:
		await HI.click(vp, HI.center_of(chip_y))
		await _frames(tree, 6)
	var yrow: Control = (yb.get_meta("row") as Control) if yb != null and yb.has_meta("row") else yb
	_ok(yrow != null and yrow.is_visible_in_tree(), "…and shows under Yours")
	_shot(main, "06_yours")
	var chip_a := lp.find_child("filter_all", true, false) as Button
	if chip_a != null:
		await HI.click(vp, HI.center_of(chip_a))
	if had:
		var fw := FileAccess.open(lib_path, FileAccess.WRITE)
		fw.store_string(old_text)
		fw.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(lib_path))

	# ---- People ------------------------------------------------------------
	sgv.call("open_graph_view")
	await _frames(tree, 6)
	var pb := sgv.find_child("add_people", true, false) as Button
	_ok(pb != null and pb.is_visible_in_tree(), "the graph's top bar has People")
	if pb != null:
		var before3 := _ids(model)
		await HI.click(vp, HI.center_of(pb))
		await _frames(tree, 6)
		var hab := false
		for it in _new_items(model, before3):
			if str(((it as Dictionary).get("specs", {}) as Dictionary).get("role", "")) == "habitat":
				hab = true
			model.call("remove_item", str((it as Dictionary).get("id", "")))
		_ok(hab, "a real click on People adds a habitat")
	return {"ok": _fails.is_empty(), "fails": _fails}
