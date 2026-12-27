extends RefCounted

## A video that opens with the zoom from the globe, on a REAL world (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/clim_zoom_export_check.gd -Label clim_zoom -Timeout 1800
## The dialog's own controls switch the zoom on for a range that starts at
## 22:00; the video must start in daylight, be zoom + range long, and land on the
## range's first frame with no jump. The preview plays the same opening. Then the
## world must be exactly as found. Frames and a contact sheet land in
## screenshots\<label>\.
## env: CZ_SECONDS (zoom, 6), CZ_W (1280), CZ_H (720), CZ_FPS (30), CZ_LABEL,
## CZ_ANALEMMA=1 (an analemma at 04:00 solar), CZ_PREVIEW=0 to skip the preview.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("clim-zoom %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


static func _env(k: String, d: String) -> String:
	var v := OS.get_environment(k)
	return d if v.is_empty() else v


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await _settle(tree, 20)
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var tl_ui: Node = main.get_node_or_null("UILayer/TimelineUI")
	var solar: Node = main.get_node_or_null("UILayer/SolarUI")
	var ffmpeg := ClimelapseVideoEncoder.find_ffmpeg()
	_ok(loader != null and tl_ui != null and solar != null and not ffmpeg.is_empty(), "loader, timeline, SolarUI and ffmpeg are up")
	if not _fails.is_empty():
		return {"ok": false}
	var analemma := _env("CZ_ANALEMMA", "0") == "1"
	var now_h := float(main.call("get_absolute_hours"))
	var day0 := floorf(now_h / 24.0) * 24.0
	var noon0 := float(main.call("get_analemma_noon_offset_minutes"))
	var drift0 := float(main.call("get_analemma_diurnal_offset_min_per_day"))
	var sun: DirectionalLight3D = main.get("sun")
	var shadow0 := sun.directional_shadow_max_distance
	var props0 := PropRenderTuning.scale_override_m
	var cam := tree.root.get_viewport().get_camera_3d()
	(loader.call("climelapse_keys") as ClimelapseKeyframes).clear()
	solar.call("set_selection_abs", day0 + 22.0, day0 + 26.0)

	tl_ui.call("_on_export_clim_mp4_pressed")
	await _settle(tree, 4)
	var dlg: Node = tl_ui.get("_clim_options_dialog")
	_ok(dlg != null and is_instance_valid(dlg), "the export dialog is open")
	if dlg == null:
		return {"ok": false}
	# The player's remembered choices would decide what this checks.
	(dlg.get("_analemma_opt") as OptionButton).select(0)
	(dlg.get("_follow_opt") as OptionButton).select(0)
	(dlg.get("_cam_opt") as OptionButton).select(0)
	(dlg.get("_zoom_chk") as CheckBox).button_pressed = false
	dlg.call("_on_changed")
	dlg.call("_on_use_selection")
	(dlg.get("_speed_spin") as SpinBox).value = 2.0
	(dlg.get("_w_spin") as SpinBox).value = int(_env("CZ_W", "1280"))
	(dlg.get("_h_spin") as SpinBox).value = int(_env("CZ_H", "720"))
	(dlg.get("_fps_opt") as OptionButton).select(ClimelapseExportOptions.FPS_CHOICES.find(int(_env("CZ_FPS", "30"))))
	var out_dir := ProjectSettings.globalize_path("user://screenshots").path_join(_env("CZ_LABEL", "clim_zoom")).replace("\\", "/")
	DirAccess.make_dir_recursive_absolute(out_dir)
	(dlg.get("_folder_edit") as LineEdit).text = out_dir
	(dlg.get("_file_edit") as LineEdit).text = "zoom.mp4"
	_ok(not (dlg.get("_zoom_row") as Control).visible, "the zoom's rows are hidden until it is on")
	(dlg.get("_zoom_chk") as CheckBox).button_pressed = true
	(dlg.get("_zoom_len_spin") as SpinBox).value = float(_env("CZ_SECONDS", "6"))
	dlg.call("_on_changed")
	await _settle(tree, 2)
	_ok((dlg.get("_zoom_row") as Control).visible, "the zoom's rows show")
	print("clim-zoom note: ", (dlg.get("_zoom_note") as Label).text)
	var sun_alt := ClimelapseZoomStage.sun_altitude_fn(main)
	var set_opt: OptionButton = dlg.get("_zoom_arrive_opt")
	set_opt.select(1)
	(dlg.get("_zoom_hour_edit") as LineEdit).text = "15:30"
	dlg.call("_on_changed")
	var so: Dictionary = loader.call("resolve_climelapse_zoom", dlg.call("current_options"))
	_ok(absf(float(so["start_abs"]) - (day0 + 39.5)) < 0.01, "a set hour starts the video at 15:30 the next day")
	await _settle(tree, 2)
	tree.root.get_viewport().get_texture().get_image().save_png(out_dir.path_join("dialog.png"))
	set_opt.select(0)
	if analemma:
		(dlg.get("_analemma_opt") as OptionButton).select(1)
		dlg.call("_on_changed")
		(dlg.get("_ana_offset_spin") as SpinBox).value = -480.0
		(dlg.get("_ana_shift_spin") as SpinBox).value = 2.0
		(dlg.get("_speed_spin") as SpinBox).value = 180.0
	dlg.call("_on_changed")
	print("clim-zoom sky note: ", (dlg.get("_sky_note") as Label).text)
	print("clim-zoom summary: ", (dlg.get("_summary") as Label).text)
	await _settle(tree, 2)
	var audit := UiAudit.run(tree.root)
	print("clim-zoom dialog audit: ", UiAudit.summary_line(audit))
	tree.root.get_viewport().get_texture().get_image().save_png(out_dir.path_join("dialog_2.png"))
	var o: Dictionary = loader.call("resolve_climelapse_zoom", dlg.call("current_options"))
	if not analemma:
		var alt := float(sun_alt.call(float(o["start_abs"])))
		_ok(alt >= 11.9 and absf(float(o["end_abs"]) - float(o["start_abs"]) - 4.0) < 0.01,
			"a start at 22:00 becomes daylight, the same length (sun %.1f degrees, %s)" % [alt,
				ClimelapseExportOptions.timecode_at(float(o["start_abs"]))])
	var zoom_n := ClimelapseZoom.frames(o)
	var want := ClimelapseExportOptions.total_frames(o)

	if _env("CZ_PREVIEW", "1") == "1":
		dlg.call("_on_preview")
		await _settle(tree, 4)
		_ok(bool(loader.call("is_climelapse_previewing")), "preview running")
		var pv: Node = loader.get("_clim_preview")
		_ok(tree.root.get_viewport().disable_3d, "the preview's zoom draws the world itself")
		for s: float in [0.0, 0.4, 0.6, 0.8, 0.97]:
			pv.call("seek", s * ClimelapseZoom.seconds(o))
			pv.set("_paused", true)
			await _settle(tree, 25)
			tree.root.get_viewport().get_texture().get_image().save_png(out_dir.path_join("preview_%02d.png" % int(s * 100)))
		pv.call("seek", ClimelapseZoom.seconds(o) + (2.5 if analemma else 0.5))
		await _settle(tree, 10)
		_ok(not tree.root.get_viewport().disable_3d, "past the zoom the window draws the world again")
		loader.call("stop_climelapse_preview")
		await _settle(tree, 6)
		_ok(tree.root.get_viewport().get_camera_3d() == cam and not tree.root.get_viewport().disable_3d
			and str(main.call("clock_hold_owner")).is_empty(), "camera, window and clock back after the preview")

	var t0 := Time.get_ticks_msec()
	dlg.call("_on_export")
	await _settle(tree, 3)
	_ok(bool(loader.call("is_climelapse_exporting")), "export started")
	while bool(loader.call("is_climelapse_exporting")):
		await tree.process_frame
	var st: Dictionary = loader.call("get_climelapse_export_stats")
	print("clim-zoom result: %s — %s (%.1f s)" % [str(st.get("result")), str(st.get("message")), float(Time.get_ticks_msec() - t0) / 1000.0])
	_ok(str(st.get("result")) == "ok", "export finished ok")
	await _settle(tree, 6)
	_ok(not tree.root.get_viewport().disable_3d and tree.root.get_viewport().get_camera_3d() == cam
		and str(main.call("clock_hold_owner")).is_empty(), "camera, window and clock back after the export")
	_ok(absf(sun.directional_shadow_max_distance - shadow0) < 0.5 and is_equal_approx(PropRenderTuning.scale_override_m, props0),
		"shadow and prop reach put back (%.0f -> %.0f m, %.0f -> %.0f)" % [shadow0,
			sun.directional_shadow_max_distance, props0, PropRenderTuning.scale_override_m])
	_ok(is_equal_approx(float(main.call("get_analemma_noon_offset_minutes")), noon0)
		and is_equal_approx(float(main.call("get_analemma_diurnal_offset_min_per_day")), drift0), "Settings' analemma time untouched")

	var mp4 := out_dir.path_join("zoom.mp4")
	var probe: Array = []
	OS.execute(ffmpeg.get_base_dir().path_join("ffprobe.exe") if OS.get_name() == "Windows" else "ffprobe",
		["-v", "error", "-count_frames", "-show_entries", "stream=nb_read_frames", "-of", "default=nw=1:nk=1", mp4], probe)
	var got := int(str(probe[0]).strip_edges()) if not probe.is_empty() else 0
	var glide := int(round(ClimelapseZoom.GLIDE_S * float(int(o["fps"])))) if analemma else 0
	_ok(got == want + glide, "%d frames: %d of zoom and the rest (%d wanted)" % [got, zoom_n, want + glide])
	return {"ok": _fails.is_empty(), "fails": _fails}
