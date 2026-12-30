extends RefCounted
## The "Site report film" choice in the video export window (sandbox, REAL clicks on Export):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/site_film_preset_check.gd -Label site_film_preset
## The film is stopped as soon as it has started; site_film_check.gd films it.
var _fails := 0


func _ok(c: bool, what: String) -> void:
	print("site-film-preset %s: %s" % ["PASS" if c else "FAIL", what])
	_fails += 0 if c else 1


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	for _i in 90:
		await tree.process_frame
	var tl: Node = main.find_child("TimelineUI", true, false)
	var loader: Node = main.find_child("TerrainLoader", true, false)
	tl.call("_on_export_clim_mp4_pressed")
	for _i in 20:
		await tree.process_frame
	var dlg: Node = tl.get_node_or_null("ClimelapseExportDialog")
	_ok(dlg != null, "the export window opens")
	if dlg == null:
		return {"ok": false}
	var opt := dlg.find_child("export_preset", true, false) as OptionButton
	opt.select(1)
	opt.item_selected.emit(1)
	for _i in 20:
		await tree.process_frame
	_ok(bool(dlg.call("film_on")) and (dlg.find_child("film_options", true, false) as Control).is_visible_in_tree(), "the film's own options show")
	(dlg.get("_folder_edit") as LineEdit).text = ProjectSettings.globalize_path("user://screenshots/site_film_preset")
	var errs := 0
	for f: Dictionary in UiAudit.run(tree.root).get("findings", []):
		if str(f.get("severity", "")) == "error":
			errs += 1
			print("  audit: ", f)
	_ok(errs == 0, "nothing overlaps or is cut off")
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute("user://screenshots/site_film_preset")
	tree.root.get_viewport().get_texture().get_image().save_png("user://screenshots/site_film_preset/dialog.png")
	var b := dlg.get("_export_btn") as Button
	_ok(not b.disabled, "Export can be pressed")
	var at := b.get_global_transform_with_canvas() * (b.size * 0.5)
	for down: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		tree.root.push_input(e, true)
		await tree.process_frame
	for _i in 30:
		await tree.process_frame
	_ok(bool(loader.call("is_climelapse_exporting")), "a click on Export starts it")
	var cap: Node = loader.find_child("*SiteFilm*", true, false)
	_ok(cap is SiteFilmCapture or loader.get("_climelapse_capture") is SiteFilmCapture, "and it is the site report film")
	loader.call("cancel_climelapse_render")
	var t0 := Time.get_ticks_msec()
	while bool(loader.call("is_climelapse_exporting")) and Time.get_ticks_msec() - t0 < 300000:
		await tree.process_frame
	_ok(not bool(loader.call("is_climelapse_exporting")), "it stops when asked")
	return {"ok": _fails == 0}
