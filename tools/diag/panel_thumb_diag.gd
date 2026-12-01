extends SceneTree

## Solar panel library thumbnails, as the library draws them (WINDOWED, not a
## selftest; run with APPDATA at a scratch folder):
##   Godot --path . --windowed --resolution 900x600 --script res://tools/diag/panel_thumb_diag.gd -- --out=<dir>
## Writes one PNG per panel entry (up to 12) into <dir>.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var out := "user://panel_thumbs"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	var host := Control.new()
	host.size = Vector2(900, 600)
	root.add_child(host)
	var tr := ThumbRenderer.make("panel_diag")
	host.add_child(tr)
	var rects: Array = []
	var n := 0
	for e in LibraryCatalog.entries():
		var d: Dictionary = e
		if not LibraryCatalog._is_panel_entry(d) or n >= 12:
			continue
		var t := TextureRect.new()
		host.add_child(t)
		tr.request(LibraryCatalog.thumb_key(d), LibraryCatalog.model_builder(d), t)
		rects.append([t, str(d["label"])])
		n += 1
	print("panel-thumbs: %d panel entries" % n)
	for _i in 600:
		await process_frame
		if tr.pending() == 0:
			break
	var k := 0
	for p in rects:
		var t: TextureRect = p[0]
		if t.texture != null:
			var img := t.texture.get_image()
			img.save_png("%s/%02d_%s.png" % [out, k, str(p[1]).validate_filename()])
			k += 1
	print("panel-thumbs: wrote %d to %s" % [k, ProjectSettings.globalize_path(out)])
	quit()
