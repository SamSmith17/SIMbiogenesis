extends RefCounted
## The site report film on a real world (sandbox), stills or the whole film:
##   tools\harness.ps1 -World <id> -RunScript res://tools/checks/site_film_check.gd -Label site_film -Timeout 1500
## env: SF_STILLS "0.5,8,20" (film seconds; "all" = a set through every chapter), SF_FULL=1 (the MP4),
## SF_RANGES "40-43,62-67" (only those film seconds, and the progress picture is watched for flashes),
## SF_SKIP (chapter ids to leave out, "space,year"), SF_W, SF_H, SF_OUT (folder), SF_NAME, SF_TITLE, SF_SUB, SF_CLOSE, SF_LABEL.

const ALL := "3,9,12.5,18,27,34,40,48,57,63,69,78,85,92,97,106,115,124,130,132,137,145,152,160,167,172,180,188,195,200,205"
var _fails := 0


func _ok(c: bool, what: String) -> void:
	print("site-film %s: %s" % ["PASS" if c else "FAIL", what])
	_fails += 0 if c else 1


static func _env(k: String, d: String) -> String:
	var v := OS.get_environment(k)
	return d if v.is_empty() else v


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	for _i in 60:
		await tree.process_frame
	var loader: Node = main.find_child("TerrainLoader", true, false)
	_ok(loader != null, "the map is up")
	if loader == null:
		return {"ok": false}
	var h0 := float(main.call("get_absolute_hours"))
	var full := _env("SF_FULL", "0") == "1"
	var o := ClimelapseExportOptions.defaults()
	o.merge(SiteFilm.defaults(), true)
	var out := _env("SF_OUT", ProjectSettings.globalize_path("user://screenshots").path_join(_env("SF_LABEL", "site_film")))
	DirAccess.make_dir_recursive_absolute(out)
	o.merge({"folder": out, "file_name": _env("SF_NAME", "Site report film.mp4"), "width": int(_env("SF_W", "1280")), "height": int(_env("SF_H", "720")),
		"fps": SiteFilm.FPS, "film_title": _env("SF_TITLE", "Site report"), "film_subtitle": _env("SF_SUB", ""), "film_closing": _env("SF_CLOSE", ""),
		"settle_frames": 2}, true)
	var parts: Array = []
	for x in _env("SF_RANGES", "").split(",", false):
		parts.append([float(x.get_slice("-", 0)), float(x.get_slice("-", 1))])
	if not parts.is_empty():
		o["film_ranges"] = parts
	var last_pic: PackedByteArray = []
	var last_done := -1
	var sui: Node = main.get_node("UILayer/SolarUI")
	var steps: Array = []
	if _env("SF_SKIP", "") != "":
		o["film_skip"] = Array(_env("SF_SKIP", "").split(",", false))
	if not full:
		var secs: Array = []
		for x in (ALL if _env("SF_STILLS", "all") == "all" else _env("SF_STILLS", "")).split(",", false):
			secs.append(float(x))
		o["film_stills"] = secs
	var body: Node3D = main.get_node("Player").get("character_model")
	var seen := [0, 0]
	var was := body.visible
	var records := JSON.stringify(loader.call("placed_prop_records")).hash()
	var t0 := Time.get_ticks_msec()
	_ok(bool(loader.call("start_climelapse_export_with", o)), "the film starts")
	while bool(loader.call("is_climelapse_exporting")):
		await tree.process_frame
		if str((loader.call("get_climelapse_export_stats") as Dictionary).get("phase", "")) == "capture":
			seen[0] += 1
			seen[1] += 1 if body.is_visible_in_tree() else 0
			var tex: Texture2D = loader.call("get_climelapse_export_preview_texture") if not parts.is_empty() else null
			if tex != null:
				var im := tex.get_image()
				im.convert(Image.FORMAT_L8)
				im.resize(64, 36, Image.INTERPOLATE_BILINEAR)
				var pic := im.get_data()
				if pic.size() == last_pic.size():
					var sum := 0
					for k in pic.size():
						sum += absi(pic[k] - last_pic[k])
					steps.append(float(sum) / pic.size())
					if steps[-1] > 8.0:
						print("site-film: the progress picture jumps %.0f after frame %d" % [steps[-1], loader.call("get_climelapse_export_stats")["done"]])
				last_pic = pic
				var dn := int(loader.call("get_climelapse_export_stats")["done"])
				if dn != last_done:
					last_done = dn
					var sn: DirectionalLight3D = main.get("sun")
					print("site-film light %d: sun %.3f shadow %.2f blur %.2f weather's %.2f/%.2f hazard %.3f exposure %.3f fog %.5f" % [dn,
						sn.light_energy, sn.shadow_opacity, sn.shadow_blur, sui.get("_target_shadow_opacity"), sui.get("_target_shadow_blur"),
						main.get("_hazard_light_factor"), main.get("_exposure_adapt"), (main.get_viewport().world_3d.environment as Environment).fog_density if main.get_viewport().world_3d.environment != null else -1.0])
	_ok(int(seen[0]) > 0 and int(seen[1]) == 0, "the player's body is not in the film (%d looks, seen %d)" % seen)
	if not steps.is_empty():
		steps.sort()
		print("site-film: progress picture, biggest steps %s of %d" % [steps.slice(-8), steps.size()])
	_ok(body.visible == was, "and it is back after")
	var st: Dictionary = loader.call("get_climelapse_export_stats")
	print("site-film: %s, %.0f s" % [st, float(Time.get_ticks_msec() - t0) / 1000.0])
	_ok(str(st.get("result", "")) != "fail", "it finished")
	_ok(absf(float(main.call("get_absolute_hours")) - h0) < 0.5, "the clock is back")
	_ok(not tree.root.get_viewport().disable_3d, "the world is drawn again")
	_ok(JSON.stringify(loader.call("placed_prop_records")).hash() == records, "nothing placed was changed")
	if full:
		var f := FileAccess.open(ClimelapseExportOptions.output_path(o), FileAccess.READ)
		_ok(f != null and f.get_length() > 1000000, "the MP4 is there")
	return {"ok": _fails == 0}
