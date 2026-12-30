extends Node

## 🎬 Export video: everything the export will do, set before it starts —
## range, speed (sim-hours per second of video), file, size, frame rate,
## render settings and the camera — with a live summary of what that makes and
## a Preview that plays the shot in the game window first.
##
## Opened by TimelineUI._on_export_clim_mp4_pressed(); emits `export_requested`
## with a ClimelapseExportOptions dictionary. The choices are remembered in
## user://climelapse_export.cfg (not the range or the file name).

signal export_requested(opts: Dictionary)

var _loader: Node = null
var _main: Node = null
var _frame: ModalFrame = null
var _opts: Dictionary = {}
## [start, end] absolute hours (64-bit; a Vector2 rounds them to 2 h).
var _selection := PackedFloat64Array([NAN, NAN])
var _window_size := Vector2i(1920, 1080)
var _updating := false
var _waiting_on_preview := false

var _start_edit: LineEdit = null
var _end_edit: LineEdit = null
var _range_note: Label = null
var _speed_opt: OptionButton = null
var _speed_spin: SpinBox = null
var _folder_edit: LineEdit = null
var _file_edit: LineEdit = null
var _res_opt: OptionButton = null
var _w_spin: SpinBox = null
var _h_spin: SpinBox = null
var _fps_opt: OptionButton = null
var _quality_opt: OptionButton = null
var _shadow_opt: OptionButton = null
var _msaa_opt: OptionButton = null
var _taa_opt: OptionButton = null
var _settle_spin: SpinBox = null
var _crf_spin: SpinBox = null
var _timecode_chk: CheckBox = null
var _people_chk: CheckBox = null
var _smooth_chk: CheckBox = null
var _analemma_opt: OptionButton = null
var _length_spin: SpinBox = null
var _max_btn: Button = null
var _speed_ana := false     # the speed row shows analemma days/s (else sim-h/s)
## An analemma's own time of day and daily shift (Settings' values to begin with).
var _ana_row: HBoxContainer = null
var _ana_offset_spin: SpinBox = null
var _ana_shift_spin: SpinBox = null
## The opening zoom from the globe.
var _zoom_chk: CheckBox = null
var _zoom_row: HBoxContainer = null
var _zoom_len_spin: SpinBox = null
var _zoom_arrive_opt: OptionButton = null
var _zoom_hour_edit: LineEdit = null
var _zoom_note: Label = null
var _clouds_opt: OptionButton = null
var _trails_opt: OptionButton = null
var _follow_opt: OptionButton = null
var _timing_opt: OptionButton = null
var _sky_note: Label = null
var _cam_note: Label = null
## "Render as camera…" (F-052): the Camera row. _real_ids[i] is the real camera
## id of _cam_opt item i ("" = the player's view / keyframes).
var _cam_opt: OptionButton = null
var _real_ids: Array = [""]
var _density_opt: OptionButton = null
var _realcam_edit_btn: Button = null
var _realcam_match_btn: Button = null
var _realcam_note: Label = null
var _edit_path_btn: Button = null
var _make_opt: OptionButton = null
var _film_box: VBoxContainer = null
var _film_edits: Dictionary = {}
var _film_year: SpinBox = null
var _film_shown := false
var _file_was := ""
var _preview_btn: Button = null
## The overscan densities the dialog offers (1 = as sharp as the video's centre).
const REALCAM_DENSITIES: Array = [1.0, 0.75, 0.5]
## Below this centre density the dialog warns (the overscan hit its pixel cap).
const REALCAM_WARN_DENSITY := 0.8
var _summary: Label = null
var _export_btn: Button = null
var _dir_dialog: FileDialog = null


## `selection` is the Ctrl-drag range (NAN = none: the next 24 h from `playhead`).
func open_on(loader: Node, main: Node, selection: PackedFloat64Array, playhead: float, current_rate: float) -> void:
	_loader = loader
	_main = main
	_selection = selection
	_opts = ClimelapseExportOptions.load_prefs()
	# An analemma starts from the time Settings gives it.
	if main != null and main.has_method("get_analemma_noon_offset_minutes"):
		_opts["analemma_offset_min"] = float(main.call("get_analemma_noon_offset_minutes"))
		_opts["analemma_shift_min"] = float(main.call("get_analemma_diurnal_offset_min_per_day"))
	# First export ever: start from the bar's speed when it makes a sane video
	# (a real-time day would be 24 h of footage); otherwise Max.
	if not _has_saved_rate() and current_rate >= 0.08 and not is_inf(current_rate):
		_opts["hours_per_second"] = current_rate
	if is_nan(selection[0]):
		_opts["start_abs"] = playhead
		_opts["end_abs"] = playhead + 24.0
	else:
		_opts["start_abs"] = selection[0]
		_opts["end_abs"] = selection[1]
	# An analemma (remembered from last time) defaults to a year.
	_opts = ClimelapseExportOptions.analemma_range(_opts)
	_opts["file_name"] = ClimelapseExportOptions.default_file_name(float(_opts["start_abs"]))
	var vp := get_viewport()
	if vp != null:
		_window_size = Vector2i(vp.get_visible_rect().size)
	_build()
	_load_into_controls()
	_frame.open()
	_refresh()


func _has_saved_rate() -> bool:
	var cfg := ConfigFile.new()
	return cfg.load(ClimelapseExportOptions.CFG_PATH) == OK and cfg.has_section_key("export", "hours_per_second")


func _build() -> void:
	_frame = ModalFrame.create("Export video",
		"Renders the range one frame at a time with the clock held, then encodes an MP4 with ffmpeg.",
		Vector2(780, 760), "climelapse_export")
	_frame.keep_timeline = true   # the range it exports is the one on the bar
	add_child(_frame)
	_frame.closed.connect(_on_frame_closed)
	var b := _frame.body

	_build_film(b)
	b.add_child(SectionHeader.make("Range", "clock"))
	var rr := _row(b)
	_start_edit = _line(rr, "YYYY-MM-DD HH:MM")
	_lbl(rr, "to")
	_end_edit = _line(rr, "YYYY-MM-DD HH:MM")
	var use_sel := _button(rr, "Use selection", _on_use_selection)
	use_sel.disabled = is_nan(_selection[0])
	var year_btn := _button(rr, "One year", _on_one_year)
	year_btn.tooltip_text = "A year from the start day (what an analemma needs)"
	use_sel.tooltip_text = "The range you Ctrl-dragged on the timeline"
	_start_edit.text_submitted.connect(func(_t: String) -> void: _on_changed())
	_end_edit.text_submitted.connect(func(_t: String) -> void: _on_changed())
	_start_edit.focus_exited.connect(_on_changed)
	_end_edit.focus_exited.connect(_on_changed)
	_range_note = _note(b, "")

	b.add_child(SectionHeader.make("Speed", "gauge", "how much time passes per second of video"))
	var sr := _row(b)
	_speed_opt = OptionButton.new()
	_speed_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_speed_opt.item_selected.connect(_on_speed_preset)
	sr.add_child(_speed_opt)
	_speed_spin = _spin(sr, 0.0001, ClimelapseExportOptions.MAX_RATE, 0.0001, " h/s")
	_speed_spin.custom_minimum_size = Vector2(150, 0)
	_speed_spin.allow_greater = false
	_speed_spin.value_changed.connect(func(_v: float) -> void: _on_changed())
	_max_btn = _button(sr, "Max", func() -> void:
		_speed_spin.value = float(ClimelapseExportOptions.TIME_PRESETS[ClimelapseExportOptions.MAX_PRESET][1]))
	_max_btn.tooltip_text = "The timeline bar's Max (2 h of sim time per second)"
	var lr := _row(b)
	_lbl(lr, "Video length")
	_length_spin = _spin(lr, 0.1, 36000.0, 0.1, " s")
	_length_spin.custom_minimum_size = Vector2(150, 0)
	_length_spin.tooltip_text = "Type how long the video should be; the speed follows"
	_length_spin.value_changed.connect(_on_length_changed)
	_lbl(lr, "or pick a speed above")

	b.add_child(SectionHeader.make("Opening", "globe"))
	var zr := _row(b)
	_zoom_chk = CheckBox.new()
	_zoom_chk.name = "zoom_in"
	_zoom_chk.text = "Zoom in from the globe"
	_zoom_chk.tooltip_text = "Opens the video with one unbroken move from the whole Earth down to the first frame, the world already standing in 3D as the camera comes in. Every frame waits for its sharpest imagery, so this part renders slowly."
	_zoom_chk.toggled.connect(func(_p: bool) -> void: _on_changed())
	zr.add_child(_zoom_chk)
	_zoom_row = _row(b)
	_lbl(_zoom_row, "Takes")
	_zoom_len_spin = _spin(_zoom_row, ClimelapseZoom.MIN_SECONDS, ClimelapseZoom.MAX_SECONDS, 0.5, " s")
	_zoom_len_spin.name = "zoom_seconds"
	_zoom_len_spin.value_changed.connect(func(_v: float) -> void: _on_changed())
	_lbl(_zoom_row, "Arrives")
	_zoom_arrive_opt = _choice(_zoom_row, ["In daylight", "At a time of day"])
	_zoom_arrive_opt.name = "zoom_arrive"
	_zoom_arrive_opt.tooltip_text = "In daylight: if the range starts in the dark, the video starts at the next good morning light instead. At a time of day: it starts the next time the clock reads that."
	_zoom_hour_edit = LineEdit.new()
	_zoom_hour_edit.name = "zoom_hour"
	_zoom_hour_edit.placeholder_text = "HH:MM"
	_zoom_hour_edit.custom_minimum_size = Vector2(80, 0)
	_zoom_hour_edit.text_submitted.connect(func(_t: String) -> void: _on_changed())
	_zoom_hour_edit.focus_exited.connect(_on_changed)
	_zoom_row.add_child(_zoom_hour_edit)
	_zoom_note = _note(b, "")

	b.add_child(SectionHeader.make("File", "folder-open"))
	var fr := _row(b)
	_folder_edit = _line(fr, "Folder")
	_folder_edit.text_changed.connect(func(_t: String) -> void: _on_changed())
	_button(fr, "Browse…", _on_browse)
	var nr := _row(b)
	_lbl(nr, "File name")
	_file_edit = _line(nr, "climelapse.mp4")
	_file_edit.text_changed.connect(func(_t: String) -> void: _on_changed())

	b.add_child(SectionHeader.make("Video", "layout-grid"))
	var vr := _row(b)
	_res_opt = OptionButton.new()
	_res_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for p in ClimelapseExportOptions.RES_PRESETS:
		_res_opt.add_item(str(p[0]))
	_res_opt.add_item("Game window (%d × %d)" % [_window_size.x, _window_size.y])
	_res_opt.add_item("Custom")
	_res_opt.item_selected.connect(_on_res_preset)
	vr.add_child(_res_opt)
	_w_spin = _spin(vr, ClimelapseExportOptions.MIN_SIDE, ClimelapseExportOptions.MAX_SIDE, 2, " px")
	_lbl(vr, "×")
	_h_spin = _spin(vr, ClimelapseExportOptions.MIN_SIDE, ClimelapseExportOptions.MAX_SIDE, 2, " px")
	_w_spin.value_changed.connect(func(_v: float) -> void: _on_changed())
	_h_spin.value_changed.connect(func(_v: float) -> void: _on_changed())
	var fr2 := _row(b)
	_lbl(fr2, "Frame rate")
	_fps_opt = OptionButton.new()
	for f in ClimelapseExportOptions.FPS_CHOICES:
		_fps_opt.add_item("%d fps" % int(f))
	_fps_opt.item_selected.connect(func(_i: int) -> void: _on_changed())
	fr2.add_child(_fps_opt)
	_lbl(fr2, "Quality (CRF)")
	_crf_spin = _spin(fr2, 0, 51, 1, "")
	_crf_spin.tooltip_text = "x264 quality: lower is sharper and bigger. 18 looks lossless; 23 is the usual default."
	_crf_spin.value_changed.connect(func(_v: float) -> void: _on_changed())
	_timecode_chk = CheckBox.new()
	_timecode_chk.text = "Date and time strip"
	_timecode_chk.toggled.connect(func(_on: bool) -> void: _on_changed())
	fr2.add_child(_timecode_chk)

	b.add_child(SectionHeader.make("Rendering", "sun", "only for the export; your settings come back after"))
	var q := _row(b)
	_lbl(q, "Graphics")
	_quality_opt = _preset_opt(q, _main.call("get_graphics_quality_name") if _main != null and _main.has_method("get_graphics_quality_name") else "")
	_lbl(q, "Shadows")
	_shadow_opt = _preset_opt(q, _main.call("get_shadow_quality_name") if _main != null and _main.has_method("get_shadow_quality_name") else "")
	var aa := _row(b)
	_lbl(aa, "MSAA")
	_msaa_opt = OptionButton.new()
	for m in ClimelapseExportOptions.MSAA_CHOICES:
		_msaa_opt.add_item("As in game" if int(m) < 0 else ("Off" if int(m) == 0 else "%d×" % int(m)))
	_msaa_opt.item_selected.connect(func(_i: int) -> void: _on_changed())
	aa.add_child(_msaa_opt)
	_lbl(aa, "TAA")
	_taa_opt = OptionButton.new()
	for t in ["As in game", "Off", "On"]:
		_taa_opt.add_item(t)
	_taa_opt.item_selected.connect(func(_i: int) -> void: _on_changed())
	aa.add_child(_taa_opt)
	_lbl(aa, "Settle frames")
	_settle_spin = _spin(aa, 1, 8, 1, "")
	_settle_spin.tooltip_text = "Frames rendered per video frame before it is kept. More lets TAA and the volumetric fog catch up with the jump in time (cleaner, slower)."
	_settle_spin.value_changed.connect(func(_v: float) -> void: _on_changed())

	b.add_child(SectionHeader.make("Sky", "moon", "the preview shows these too"))
	var pp := _row(b)
	_people_chk = CheckBox.new()
	_people_chk.text = "Show people"
	_people_chk.tooltip_text = "Draw the community in this video and step them forward through its hours, so a morning shows breakfast and a night shows them asleep. The preview uses the same choice. They move forward from the moment it starts; a range that begins earlier holds them until the clock reaches that moment. Their lives are put back when it ends."
	_people_chk.toggled.connect(func(_p: bool) -> void: _on_changed())
	pp.add_child(_people_chk)
	var an := _row(b)
	_lbl(an, "Analemma")
	_analemma_opt = _choice(an, ["Off", "Sun", "Moon (at its transit)"])
	_analemma_opt.tooltip_text = "The game's analemma (the timeline's ∞): the clock jumps a day at a time, the sun (or the moon) is caught at the same moment each day, and the figure-eight it traces is drawn on the sky as the video plays. A range shorter than a month becomes a year; the speed is days per second of video."
	_ana_row = _row(b)
	_lbl(_ana_row, "Time of day")
	_ana_offset_spin = _spin(_ana_row, -720.0, 720.0, 1.0, " min from solar noon")
	_ana_offset_spin.name = "analemma_offset"
	_ana_offset_spin.tooltip_text = "When each day the sun is caught: 0 = mean solar noon, -180 = three hours before it. Starts from Settings' value; changing it here changes this video only."
	_ana_offset_spin.value_changed.connect(func(_v: float) -> void: _on_changed())
	_lbl(_ana_row, "Later each day by")
	_ana_shift_spin = _spin(_ana_row, 0.0, 180.0, 0.1, " min")
	_ana_shift_spin.name = "analemma_shift"
	_ana_shift_spin.tooltip_text = "0 = the same time every day (the classic figure). More slides each day's moment later, which draws a corkscrew. This video only."
	_ana_shift_spin.value_changed.connect(func(_v: float) -> void: _on_changed())
	var cl := _row(b)
	_lbl(cl, "Clouds")
	_clouds_opt = _choice(cl, ["As the weather had them", "None (a clear sky)"])
	_clouds_opt.tooltip_text = "A clear sky hides the cloud layers and their shadows for the video only. The weather data and the energy figures do not change."
	_lbl(cl, "Star trails")
	_trails_opt = _choice(cl, ["As in the game", "Off", "Grow through the night"])
	_trails_opt.tooltip_text = "Grow through the night: a long exposure that opens at dusk and lengthens at the sky's own rate (15 degrees an hour) until dawn."
	_sky_note = _note(b, "")

	b.add_child(SectionHeader.make("Camera", "camera"))
	var rcr := _row(b)
	_lbl(rcr, I18n.t("Render as"))
	_cam_opt = OptionButton.new()
	_cam_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cam_opt.tooltip_text = I18n.t("The player's view and keyframes, or one of this world's real cameras: the export is drawn through that camera's own pose and lens, vignette and colour.")
	_cam_opt.item_selected.connect(func(_i: int) -> void: _on_changed())
	rcr.add_child(_cam_opt)
	_realcam_edit_btn = _button(rcr, I18n.t("Edit…"), _on_edit_real_camera)
	_realcam_edit_btn.tooltip_text = I18n.t("Open the camera workspace: lay this camera's photo or video over the world and set its pose, lens and look")
	_realcam_match_btn = _button(rcr, I18n.t("Match source timing"), _on_match_source_timing)
	_realcam_match_btn.tooltip_text = I18n.t("Set the range, speed, frame rate and size so that video frame n is the same instant as frame n of the camera's footage")
	var rcd := _row(b)
	_lbl(rcd, I18n.t("Sharpness behind the lens"))
	_density_opt = _choice(rcd, [I18n.t("Full"), I18n.t("Three quarters"), I18n.t("Half")])
	_density_opt.tooltip_text = I18n.t("How densely the wide picture behind the lens is drawn. Lower is faster and softer.")
	_realcam_note = _note(b, "")
	_cam_note = _note(b, "")
	var fo := _row(b)
	_lbl(fo, "Aim")
	var labels: Array = []
	for c in ClimelapseExportOptions.FOLLOW_CHOICES:
		labels.append(str(c[1]))
	_follow_opt = _choice(fo, labels)
	_follow_opt.tooltip_text = "Follow the sun or moon: the camera keeps it centred with the horizon level. Follow the stars: the camera turns with the sky like a tracking mount, so the stars hold still and the ground wheels round."
	var tr := _row(b)
	_lbl(tr, "Keyframes play")
	var tlabels: Array = []
	for c in ClimelapseExportOptions.CAMERA_TIMING_CHOICES:
		tlabels.append(str(c[1]))
	_timing_opt = _choice(tr, tlabels)
	_timing_opt.tooltip_text = "At their moments: each keyframe is reached at its hour on the timeline. Spread: the path from the first keyframe to the last fills the whole video, keeping their spacing (an analemma, or keyframes outside this range). Automatic picks for you."
	var cr := _row(b)
	_smooth_chk = CheckBox.new()
	_smooth_chk.text = "Smooth path between keyframes"
	_smooth_chk.toggled.connect(func(on: bool) -> void:
		if _updating or _loader == null:
			return
		_loader.call("set_climelapse_keys_smooth", on))
	cr.add_child(_smooth_chk)
	var edit_btn := _button(cr, "Edit camera path…", _on_edit_path)
	_edit_path_btn = edit_btn
	edit_btn.tooltip_text = "See the keyframes as a path in the world, with each one's view, and fine-tune pan, tilt and position"

	b.add_child(SectionHeader.make("Result", "check"))
	_summary = _note(b, "")
	_summary.add_theme_color_override("font_color", UITheme.C_TEXT)

	_preview_btn = _frame.add_button("Preview", ModalFrame.SECONDARY, _on_preview,
		"Play the shot in the game window at the export's speed (nothing is saved)")
	_frame.add_button("Cancel", ModalFrame.SECONDARY, _frame.close)
	_export_btn = _frame.add_button("Export", ModalFrame.PRIMARY, _on_export)


# --- controls -------------------------------------------------------------------

func _row(parent: Control) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 8)
	parent.add_child(r)
	return r


func _lbl(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	parent.add_child(l)
	return l


func _note(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	parent.add_child(l)
	return l


func _line(parent: Control, placeholder: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(e)
	return e


func _spin(parent: Control, lo: float, hi: float, step: float, suffix: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.suffix = suffix
	s.allow_greater = false
	parent.add_child(s)
	return s


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var bt := Button.new()
	bt.text = text
	bt.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(bt)
	bt.pressed.connect(cb)
	parent.add_child(bt)
	return bt


func _choice(parent: Control, items: Array) -> OptionButton:
	var o := OptionButton.new()
	for it in items:
		o.add_item(str(it))
	o.item_selected.connect(func(_i: int) -> void: _on_changed())
	parent.add_child(o)
	return o


func _preset_opt(parent: Control, current_name: String) -> OptionButton:
	var o := OptionButton.new()
	o.add_item("As in game" + (" (%s)" % current_name if not current_name.is_empty() else ""))
	for n in ["Low", "Medium", "High", "Ultra"]:
		o.add_item(n)
	o.item_selected.connect(func(_i: int) -> void: _on_changed())
	parent.add_child(o)
	return o


# --- values ----------------------------------------------------------------------

func _load_into_controls() -> void:
	_updating = true
	_start_edit.text = _fmt_abs(float(_opts["start_abs"]))
	_end_edit.text = _fmt_abs(float(_opts["end_abs"]))
	_set_speed_mode(int(_opts["analemma"]) > 0)
	_folder_edit.text = str(_opts["folder"])
	_file_edit.text = str(_opts["file_name"])
	_w_spin.value = int(_opts["width"])
	_h_spin.value = int(_opts["height"])
	_res_opt.select(_res_index(int(_opts["width"]), int(_opts["height"])))
	_fps_opt.select(maxi(0, ClimelapseExportOptions.FPS_CHOICES.find(int(_opts["fps"]))))
	_crf_spin.value = int(_opts["crf"])
	_timecode_chk.button_pressed = bool(_opts["timecode"])
	_people_chk.button_pressed = bool(_opts.get("people", false))
	_quality_opt.select(int(_opts["quality"]) + 1)
	_shadow_opt.select(int(_opts["shadows"]) + 1)
	_msaa_opt.select(maxi(0, ClimelapseExportOptions.MSAA_CHOICES.find(int(_opts["msaa"]))))
	_taa_opt.select(int(_opts["taa"]) + 1)
	_settle_spin.value = int(_opts["settle_frames"])
	_analemma_opt.select(int(_opts["analemma"]))
	_ana_offset_spin.value = _finite_or(float(_opts["analemma_offset_min"]), 0.0)
	_ana_shift_spin.value = _finite_or(float(_opts["analemma_shift_min"]), 0.0)
	_zoom_chk.button_pressed = bool(_opts["zoom_in"])
	_zoom_len_spin.value = float(_opts["zoom_seconds"])
	_zoom_arrive_opt.select(1 if str(_opts["zoom_arrive"]) == ClimelapseZoom.ARRIVE_SET else 0)
	_zoom_hour_edit.text = _hour_text(float(_opts["zoom_hour"]))
	_clouds_opt.select(0 if bool(_opts["clouds"]) else 1)
	_trails_opt.select(int(_opts["star_trails"]) + 1)
	var fi := 0
	for i in ClimelapseExportOptions.FOLLOW_CHOICES.size():
		if str(ClimelapseExportOptions.FOLLOW_CHOICES[i][0]) == str(_opts["follow"]):
			fi = i
	_follow_opt.select(fi)
	var ti := 0
	for i in ClimelapseExportOptions.CAMERA_TIMING_CHOICES.size():
		if str(ClimelapseExportOptions.CAMERA_TIMING_CHOICES[i][0]) == str(_opts.get("camera_timing", "auto")):
			ti = i
	_timing_opt.select(ti)
	var keys: ClimelapseKeyframes = _loader.call("climelapse_keys") if _loader != null else null
	_smooth_chk.button_pressed = keys == null or keys.smooth
	_fill_cameras()
	var di := 0
	for i in REALCAM_DENSITIES.size():
		if is_equal_approx(float(REALCAM_DENSITIES[i]), float(_opts.get("realcam_density", 1.0))):
			di = i
	_density_opt.select(di)
	_updating = false


## The Camera row's items: the player's view, then each real camera by name.
func _fill_cameras() -> void:
	_cam_opt.clear()
	_real_ids = [""]
	_cam_opt.add_item(I18n.t("Player view / keyframes"))
	var cams: Array = _real_doc().get("cameras", [])
	for c in cams:
		if not (c is Dictionary) or str((c as Dictionary).get("id", "")).is_empty():
			continue
		_cam_opt.add_item(str((c as Dictionary).get("name", I18n.t("Camera"))))
		_real_ids.append(str((c as Dictionary)["id"]))
	var at := _real_ids.find(str(_opts.get("real_camera_id", "")))
	_cam_opt.select(maxi(at, 0))


func _real_doc() -> Dictionary:
	if _loader != null and _loader.has_method("real_cameras_doc"):
		return _loader.call("real_cameras_doc")
	return {}


## The real camera picked in the Camera row ({} = the player's view).
func _selected_real() -> Dictionary:
	var id := str(_opts.get("real_camera_id", ""))
	if id.is_empty():
		return {}
	for c in _real_doc().get("cameras", []):
		if c is Dictionary and str((c as Dictionary).get("id", "")) == id:
			return c
	return {}


## "Edit…": the real-camera workspace (Main.open_realcam) on the picked camera.
## It hands back the camera it ended on, and the Camera row is filled again
## (a camera made or renamed there shows up here).
func _on_edit_real_camera() -> void:
	if _main == null or not _main.has_method("open_realcam"):
		return
	_read_controls()
	_main.call("open_realcam", {"camera_id": str(_opts.get("real_camera_id", "")),
		"closed": Callable(self, "_on_realcam_closed")})


func _on_realcam_closed(camera_id: String = "") -> void:
	if not is_instance_valid(_cam_opt):
		return
	if not camera_id.is_empty():
		_opts["real_camera_id"] = camera_id
	var was := _updating
	_updating = true
	_fill_cameras()
	_updating = was
	_refresh()


## "Match source timing": the range, speed, frame rate and size that make video
## frame n the same instant as frame n of the camera's footage.
func _on_match_source_timing() -> void:
	_read_controls()
	var rec := _selected_real()
	if rec.is_empty():
		return
	var clock: Object = _main.get("clock") if _main != null else null
	_opts = ClimelapseExportOptions.match_source_timing(_opts, rec, clock)
	_load_into_controls()
	_refresh()


func _res_index(w: int, h: int) -> int:
	for i in ClimelapseExportOptions.RES_PRESETS.size():
		var p: Array = ClimelapseExportOptions.RES_PRESETS[i]
		if int(p[1]) == w and int(p[2]) == h:
			return i
	if w == ClimelapseExportOptions.even_size(_window_size.x) and h == ClimelapseExportOptions.even_size(_window_size.y):
		return ClimelapseExportOptions.RES_PRESETS.size()
	return ClimelapseExportOptions.RES_PRESETS.size() + 1


func _speed_presets() -> Array:
	return ClimelapseExportOptions.ANALEMMA_PRESETS if _speed_ana else ClimelapseExportOptions.TIME_PRESETS


func _on_speed_preset(i: int) -> void:
	var presets := _speed_presets()
	if i < presets.size():
		_speed_spin.value = float(presets[i][1])
	_on_changed()


## Switch the speed row between sim-hours per second and analemma days per
## second (the presets, the unit, the value it edits).
func _set_speed_mode(ana: bool) -> void:
	var was := _updating
	_updating = true
	_speed_ana = ana
	_speed_opt.clear()
	for p in _speed_presets():
		_speed_opt.add_item(str(p[0]))
	_speed_opt.add_item("Custom")
	if ana:
		_speed_spin.min_value = 0.01
		_speed_spin.max_value = 100000.0
		_speed_spin.step = 0.01
		_speed_spin.suffix = " days/s"
		_speed_spin.value = float(_opts.get("analemma_days_per_second", 30.4375))
	else:
		_speed_spin.min_value = 0.01
		_speed_spin.max_value = ClimelapseExportOptions.MAX_RATE
		_speed_spin.step = 0.01
		_speed_spin.suffix = " h/s"
		_speed_spin.value = float(_opts.get("hours_per_second", 2.0))
	_max_btn.visible = not ana
	_select_speed_preset()
	_updating = was


func _select_speed_preset() -> void:
	var v := _speed_spin.value
	var pi := ClimelapseExportOptions.analemma_preset_for(v) if _speed_ana \
		else ClimelapseExportOptions.preset_for_rate(v)
	_speed_opt.select(pi if pi >= 0 else _speed_presets().size())


## The video length typed: the speed that gives it.
func _on_length_changed(sec: float) -> void:
	if _updating:
		return
	_read_controls()
	var sp := ClimelapseExportOptions.speed_for_length(ClimelapseExportOptions.normalize(_opts), sec)
	if is_nan(sp):
		_refresh()
		return
	_updating = true
	_speed_spin.value = sp
	_select_speed_preset()
	_updating = false
	_opts["analemma_days_per_second" if _speed_ana else "hours_per_second"] = sp
	_refresh()


## A year from the start day.
func _on_one_year() -> void:
	_read_controls()
	_end_edit.text = _fmt_abs(ClimelapseExportOptions.year_end(float(_opts["start_abs"])))
	_on_changed()


func _on_res_preset(i: int) -> void:
	_updating = true
	if i < ClimelapseExportOptions.RES_PRESETS.size():
		var p: Array = ClimelapseExportOptions.RES_PRESETS[i]
		_w_spin.value = int(p[1])
		_h_spin.value = int(p[2])
	elif i == ClimelapseExportOptions.RES_PRESETS.size():
		_w_spin.value = ClimelapseExportOptions.even_size(_window_size.x)
		_h_spin.value = ClimelapseExportOptions.even_size(_window_size.y)
	_updating = false
	_on_changed()


func _on_use_selection() -> void:
	if is_nan(_selection[0]):
		return
	_start_edit.text = _fmt_abs(_selection[0])
	_end_edit.text = _fmt_abs(_selection[1])
	_on_changed()


func _on_changed() -> void:
	if _updating:
		return
	_read_controls()
	_refresh()


func _read_controls() -> void:
	var s := _parse_abs(_start_edit.text)
	var e := _parse_abs(_end_edit.text)
	if not is_nan(s):
		_opts["start_abs"] = s
	if not is_nan(e):
		_opts["end_abs"] = e
	_opts["analemma_days_per_second" if _speed_ana else "hours_per_second"] = _speed_spin.value
	_updating = true
	_select_speed_preset()
	_res_opt.select(_res_index(int(_w_spin.value), int(_h_spin.value)))
	_updating = false
	_opts["folder"] = _folder_edit.text.strip_edges()
	_opts["file_name"] = _file_edit.text
	_opts["width"] = int(_w_spin.value)
	_opts["height"] = int(_h_spin.value)
	_opts["fps"] = int(ClimelapseExportOptions.FPS_CHOICES[maxi(_fps_opt.selected, 0)])
	_opts["crf"] = int(_crf_spin.value)
	_opts["timecode"] = _timecode_chk.button_pressed
	_opts["people"] = _people_chk.button_pressed
	_opts["quality"] = _quality_opt.selected - 1
	_opts["shadows"] = _shadow_opt.selected - 1
	_opts["msaa"] = int(ClimelapseExportOptions.MSAA_CHOICES[maxi(_msaa_opt.selected, 0)])
	_opts["taa"] = _taa_opt.selected - 1
	_opts["settle_frames"] = int(_settle_spin.value)
	_opts["analemma"] = maxi(_analemma_opt.selected, 0)
	if (int(_opts["analemma"]) > 0) != _speed_ana:
		_on_analemma_toggled(int(_opts["analemma"]) > 0)
	_opts["analemma_offset_min"] = _ana_offset_spin.value
	_opts["analemma_shift_min"] = _ana_shift_spin.value
	_opts["zoom_in"] = _zoom_chk.button_pressed
	_opts["zoom_seconds"] = _zoom_len_spin.value
	_opts["zoom_arrive"] = ClimelapseZoom.ARRIVE_SET if _zoom_arrive_opt.selected == 1 else ClimelapseZoom.ARRIVE_DAY
	var zh := _parse_hour(_zoom_hour_edit.text)
	if is_finite(zh):
		_opts["zoom_hour"] = zh
	_opts["clouds"] = _clouds_opt.selected != 1
	_opts["star_trails"] = _trails_opt.selected - 1
	_opts["follow"] = str(ClimelapseExportOptions.FOLLOW_CHOICES[maxi(_follow_opt.selected, 0)][0])
	_opts["camera_timing"] = str(ClimelapseExportOptions.CAMERA_TIMING_CHOICES[maxi(_timing_opt.selected, 0)][0])
	_opts["real_camera_id"] = str(_real_ids[_cam_opt.selected]) if _cam_opt.selected >= 0 and _cam_opt.selected < _real_ids.size() else ""
	_opts["realcam_density"] = float(REALCAM_DENSITIES[clampi(_density_opt.selected, 0, REALCAM_DENSITIES.size() - 1)])


## Analemma on: the speed row edits days per second, and a range shorter than
## a month becomes a year from its start day (the export's default for it).
func _on_analemma_toggled(on: bool) -> void:
	_set_speed_mode(on)
	if not on:
		return
	var widened := ClimelapseExportOptions.analemma_range(_opts)
	if float(widened["end_abs"]) != float(_opts["end_abs"]):
		_opts["end_abs"] = widened["end_abs"]
		var was := _updating
		_updating = true
		_end_edit.text = _fmt_abs(float(_opts["end_abs"]))
		_updating = was


func _analemma_words(o: Dictionary) -> String:
	var shift := float(o["analemma_shift_min"])
	var later := I18n.f(", {m} min later each day", {"m": UiText.num(shift)}) if shift > 0.0 else ""
	if int(o["analemma"]) == 2:
		return I18n.t("the moon at its daily transit") + later
	var at := _analemma_clock_text(o)
	var when := I18n.t("the sun at the same time each day") if shift <= 0.0 else I18n.t("the sun once a day")
	return when + (I18n.f(" (about {t} by the clock on the first day)", {"t": at}) if not at.is_empty() else "") + later


static func _finite_or(v: float, other: float) -> float:
	return v if is_finite(v) else other


static func _hour_text(h: float) -> String:
	var mins := int(round(fposmod(h, 24.0) * 60.0)) % 1440
	return "%02d:%02d" % [mins / 60, mins % 60]


## "14:30" or "14" -> hours; NAN if unreadable.
static func _parse_hour(text: String) -> float:
	var p := text.strip_edges().split(":")
	if p.is_empty() or not p[0].is_valid_int() or (p.size() > 1 and not p[1].is_valid_int()):
		return NAN
	var h := float(int(p[0])) + (float(int(p[1])) / 60.0 if p.size() > 1 else 0.0)
	return h if h >= 0.0 and h < 24.0 else NAN


## The options with the zoom's arrival worked out, as the export will use them.
func _as_filmed(o: Dictionary) -> Dictionary:
	if _loader != null and _loader.has_method("resolve_climelapse_zoom"):
		return _loader.call("resolve_climelapse_zoom", o)
	return o


## When this analemma's moment is on the range's first day, by the clock.
func _analemma_clock_text(o: Dictionary) -> String:
	var clock: Object = _main.get("clock") if _main != null else null
	if clock == null:
		return ""
	# A clock of its own on the first day (daylight saving), never the world's.
	var c := CelestialClock.new()
	c.latitude = float(clock.get("latitude"))
	c.longitude = float(clock.get("longitude"))
	c.auto_dst = bool(clock.get("auto_dst"))
	c.set_absolute_hours(float(o["start_abs"]))
	return _hour_text(c.mean_solar_time_to_clock_time(12.0 + float(o["analemma_offset_min"]) / 60.0))


func _refresh_zoom(o: Dictionary, has_real: bool) -> void:
	_zoom_chk.disabled = has_real
	var on := bool(o["zoom_in"]) and not has_real
	_zoom_row.visible = on
	_zoom_hour_edit.visible = str(o["zoom_arrive"]) == ClimelapseZoom.ARRIVE_SET
	if has_real:
		_zoom_note.text = I18n.t("A real camera's video starts on its own first frame: the zoom needs the player's view or keyframes.")
		_zoom_note.visible = bool(o["zoom_in"])
		return
	_zoom_note.visible = on
	if not on:
		return
	if int(o["analemma"]) > 0:
		_zoom_note.text = I18n.t("Arrives in the light you pick, then the clock runs on to the analemma's own time of day.")
		return
	var f := _as_filmed(o)
	var moved := float(f["start_abs"]) - float(o["start_abs"])
	if moved > 1e-4:
		_zoom_note.text = I18n.f("Arrives at {time}, so the video covers {a} to {b} (the same length, {h} later).", {
			"time": _fmt_abs(float(f["start_abs"])).get_slice(" ", 1),
			"a": _fmt_abs(float(f["start_abs"])), "b": _fmt_abs(float(f["end_abs"])),
			"h": ClimelapseExportOptions.span_label(moved)})
	else:
		_zoom_note.text = I18n.f("Arrives at {time}, where your range starts.", {
			"time": _fmt_abs(float(o["start_abs"])).get_slice(" ", 1)})


## "What to make": a timelapse of the range, or the site report film (core/sitefilm/), which sets
## its own range, camera and sky, so only the file and picture settings stay on screen.
func _build_film(b: Control) -> void:
	b.add_child(SectionHeader.make("What to make", "check"))
	_make_opt = _choice(_row(b), ["Timelapse", "Site report film"])
	_make_opt.name = "export_preset"
	_make_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_make_opt.tooltip_text = "Site report film: in from space, a year over the house, x-ray of its wiring and plumbing, the site's numbers, sun and shade by month, and a winter power cut with and without backup"
	_film_box = VBoxContainer.new()
	_film_box.name = "film_options"
	_film_box.add_theme_constant_override("separation", 6)
	b.add_child(_film_box)
	var d := SiteFilm.defaults()
	for f: Array in [["film_title", "Title", "Shown over the Earth"], ["film_subtitle", "Under it", "Land, sun, weather, wiring and backup power"],
			["film_closing", "Closing words", "Shown at the end"]]:
		var row := _row(_film_box)
		_lbl(row, str(f[1])).custom_minimum_size.x = 110.0
		var e := _line(row, str(f[2]))
		e.name = str(f[0])
		e.text = str(d[f[0]])
		_film_edits[f[0]] = e
	var yr := _row(_film_box)
	_lbl(yr, "Year").custom_minimum_size.x = 110.0
	_film_year = _spin(yr, 1950, 2100, 1, "")
	_film_year.name = "film_year"
	_film_year.value = float(d["film_year"])
	_note(_film_box, "The address is never shown. The film is made of this world as it stands now.")


func film_on() -> bool:
	return _make_opt != null and _make_opt.selected == 1


## The film's choices laid over the export's own.
func _film_options(o: Dictionary) -> Dictionary:
	if not film_on():
		return o
	o.merge(SiteFilm.defaults(), true)
	for k: String in _film_edits:
		o[k] = (_film_edits[k] as LineEdit).text.strip_edges()
	o["film_year"] = int(_film_year.value)
	return o


func _refresh() -> void:
	_refresh_timelapse()
	var on := film_on()
	if on != _film_shown:
		_film_shown = on
		var hide := false
		for n: Node in _frame.body.get_children():
			var c := n as Control
			if c == null:
				continue
			if c is SectionHeader:
				hide = ["Range", "Speed", "Opening", "Sky", "Camera"].has((c as SectionHeader).raw_title)
			if hide and on:
				c.set_meta("film_hid", c.visible)
				c.visible = false
			elif not on and c.has_meta("film_hid"):
				c.visible = bool(c.get_meta("film_hid"))
				c.remove_meta("film_hid")
		if on and _file_edit.text.begins_with("climelapse"):
			_file_was = _file_edit.text
			_file_edit.text = "Site report film.mp4"
		elif not on and _file_was != "":
			_file_edit.text = _file_was
		_read_controls()
		if not on:
			_refresh_timelapse()
	elif on:
		for n: Node in _frame.body.get_children():
			if n.has_meta("film_hid"):
				(n as Control).visible = false
	_film_box.visible = on
	_preview_btn.visible = not on
	if on:
		var o := ClimelapseExportOptions.normalize(_opts)
		var secs := SiteFilm.seconds(SiteFilm.timeline(SiteFilm.defaults(), true))
		_export_btn.disabled = _folder_edit.text.strip_edges() == "" or ClimelapseVideoEncoder.find_ffmpeg().is_empty()
		_summary.text = I18n.f("{t} of video, {n} frames at {w} × {h}. The house needs a floor plan for the x-ray; without one that part is left out.", {
			"t": UiText.duration(secs / 3600.0), "n": UiText.thousands(int(secs * float(o["fps"]))), "w": "%d" % int(o["width"]), "h": "%d" % int(o["height"])})


func _refresh_timelapse() -> void:
	var o := ClimelapseExportOptions.normalize(_opts)
	_refresh_zoom(o, not _selected_real().is_empty())
	var span := float(o["end_abs"]) - float(o["start_abs"])
	_range_note.text = ("%s of sim time." % ClimelapseExportOptions.span_label(span)) if span > 0.0 \
		else "The end must be after the start."
	if int(o["analemma"]) > 0:
		_range_note.text += " %s for the analemma." % UiText.count(int(ClimelapseExportOptions.analemma_days_in(o)), "day")
	elif is_nan(_selection[0]):
		_range_note.text += " (No Ctrl-drag selection — this is the next 24 h from the playhead.)"
	var keys: ClimelapseKeyframes = _loader.call("climelapse_keys") if _loader != null else null
	var n := keys.size() if keys != null else 0
	_timing_opt.disabled = n < 2
	if n == 0:
		_cam_note.text = "No camera keyframes: the camera holds the view you have now. Add keyframes with 📍 on the timeline (the CLIM lane: click one to edit the path, drag to retime)."
	elif n == 1:
		_cam_note.text = "1 camera keyframe: the shot is locked on that view."
	else:
		var inside := 0
		for t in keys.times():
			if t >= float(o["start_abs"]) and t <= float(o["end_abs"]):
				inside += 1
		var timing := ClimelapseExportOptions.key_timing(o, keys)
		var how := ""
		if timing == "spread":
			how = "the path from the first to the last is spread over the whole video, keeping their spacing"
			if str(o["camera_timing"]) == "auto":
				how += " (an analemma jumps a day a frame)" if int(o["analemma"]) > 0 \
					else " (they are not in this range)"
		else:
			how = "the camera reaches each at its moment on the timeline"
			if inside < n:
				how += "; outside this range it holds the nearest one"
		_cam_note.text = I18n.f("{value}, {inside} inside this range: {how}.", {"value": UiText.count(n, "camera keyframe"), "inside": "%d" % inside, "how": how})
	_smooth_chk.disabled = n < 3
	# A real camera (F-052): its own pose and lens. Keyframes and the follow
	# aim are ignored, so those rows stand down and a note says why.
	var real := _selected_real()
	var rc_ok := true
	var rc_bits: Array = []
	if not real.is_empty():
		var rplan: Dictionary = {}
		if RealCamOutput.uses_remap(real):
			rplan = RealCamOutput.plan_for(real, int(o["width"]), int(o["height"]),
					RealCamOverscan.CAP_EXPORT, float(o["realcam_density"]))
		if bool(rplan.get("use_cube", false)):
			# F-052 slice 7: a very wide lens is drawn from cube faces, not refused.
			rc_bits.append(I18n.t("Cube render: 5× the GPU work. This lens is too wide for one flat render, so the world is drawn on 5 faces and joined."))
			if bool(rplan.get("face_capped", false)) and float(rplan.get("face_density", 1.0)) < REALCAM_WARN_DENSITY:
				rc_bits.append(I18n.f("This lens is very wide at this size: the middle of the picture is drawn at {pct} % of the video's own sharpness, because the render behind the lens is limited to {cap} px. A smaller video size makes it sharper.", {
					"pct": "%d" % int(round(float(rplan["face_density"]) * 100.0)),
					"cap": "%d" % RealCamCube.CAP_FACE}))
		elif float(rplan.get("centre_density", 1.0)) < REALCAM_WARN_DENSITY:
			rc_bits.append(I18n.f("This lens is very wide at this size: the middle of the picture is drawn at {pct} % of the video's own sharpness, because the render behind the lens is limited to {cap} px. A smaller video size makes it sharper.", {
				"pct": "%d" % int(round(float(rplan["centre_density"]) * 100.0)),
				"cap": "%d" % RealCamOverscan.CAP_EXPORT}))
		if n > 0 or str(o["follow"]) != "none":
			rc_bits.append(I18n.t("The camera keyframes and the follow aim are ignored: this camera stands where its record says."))
		if not RealCamOutput.aspect_matches(real, int(o["width"]), int(o["height"])):
			rc_bits.append(I18n.t("The video's shape differs from the camera's picture: the lens is fitted to the video's width."))
	_realcam_note.text = " ".join(rc_bits)
	_realcam_note.visible = not rc_bits.is_empty()
	_cam_note.visible = real.is_empty()
	_follow_opt.disabled = not real.is_empty()
	_timing_opt.disabled = n < 2 or not real.is_empty()
	_smooth_chk.disabled = n < 3 or not real.is_empty()
	_edit_path_btn.disabled = not real.is_empty()
	_density_opt.disabled = real.is_empty()
	_realcam_match_btn.disabled = real.is_empty()
	var ana := int(o["analemma"]) > 0
	_ana_row.visible = ana
	# The moon's moment is its transit: only the daily shift applies.
	_ana_offset_spin.editable = int(o["analemma"]) == 1
	var sky_bits: Array = []
	if ana:
		sky_bits.append("Analemma, as the game's ∞ draws it: %s, the figure growing on the sky a day at a time. Speed is in days per second of video." % [
			_analemma_words(o)])
	if not bool(o["clouds"]):
		sky_bits.append("A clear sky for this video: no clouds and no cloud shadows.")
	if int(o["star_trails"]) == 1:
		sky_bits.append("Star trails open at dusk and lengthen through each night.")
	_sky_note.text = " ".join(sky_bits)
	_sky_note.visible = not sky_bits.is_empty()
	var frames := ClimelapseExportOptions.total_frames(o)
	_updating = true
	_length_spin.value = ClimelapseExportOptions.video_seconds(o)
	_updating = false
	var ok := frames > 0 and frames <= ClimelapseExportOptions.MAX_FRAMES \
		and not str(o["folder"]).is_empty() and rc_ok
	var text := ClimelapseExportOptions.summary(o)
	if bool(o.get("people", false)):
		text += "\nPeople are in the shot and live through its time. Their lives are put back when it ends."
	var step_txt := ""
	if ana:
		var dpf := ClimelapseExportOptions.analemma_dps(o) / float(int(o["fps"]))
		step_txt = ("%.2f days a frame" % dpf) if dpf >= 1.0 else ("each day held for %.1f frames" % (1.0 / dpf))
	else:
		step_txt = "one frame every %s of sim time" % _step_label(ClimelapseExportOptions.hours_per_frame(o))
	text += "\n%s. Saves to %s" % [step_txt.substr(0, 1).to_upper() + step_txt.substr(1),
		ClimelapseExportOptions.output_path(o)]
	if frames > ClimelapseExportOptions.MAX_FRAMES:
		text += "\nToo many frames — pick a faster speed or a shorter range."
	elif str(o["folder"]).is_empty():
		text += "\nPick a folder."
	elif frames > 1800:
		text += "\nThat is a long render: the world stays frozen until it is done (Cancel keeps nothing)."
	if FileAccess.file_exists(ClimelapseExportOptions.output_path(o)):
		text += "\nA file with that name exists and will be replaced."
	_summary.text = text
	if _export_btn != null:
		_export_btn.disabled = not ok
	if _preview_btn != null:
		_preview_btn.disabled = not rc_ok


static func _step_label(h: float) -> String:
	if h < 1.0 / 60.0:
		return "%.1f s" % (h * 3600.0)
	if h < 1.0:
		return "%.1f min" % (h * 60.0)
	if h < 48.0:
		return "%.2f h" % h
	return "%.1f days" % (h / 24.0)


func _fmt_abs(abs_h: float) -> String:
	var dt: Dictionary = CelestialClock.new().abs_hours_to_date(abs_h)
	var mins := int(round(float(dt.get("day_time", 0.0)) * 60.0))
	return "%04d-%02d-%02d %02d:%02d" % [int(dt["year"]), int(dt["month"]), int(dt["day"]),
		mins / 60 % 24, mins % 60]


## "2024-04-18 13:30" (time optional) → absolute hours, NAN if unreadable.
static func _parse_abs(text: String) -> float:
	var t := text.strip_edges().replace("T", " ")
	var parts := t.split(" ", false)
	if parts.is_empty():
		return NAN
	var d := parts[0].split("-")
	if d.size() != 3 or not d[0].is_valid_int() or not d[1].is_valid_int() or not d[2].is_valid_int():
		return NAN
	var hours := 0.0
	if parts.size() > 1:
		var hm := parts[1].split(":")
		if hm.is_empty() or not hm[0].is_valid_int():
			return NAN
		hours = float(int(hm[0]))
		if hm.size() > 1 and hm[1].is_valid_int():
			hours += float(int(hm[1])) / 60.0
	var c := CelestialClock.new()
	c.year = int(d[0])
	c.month = clampi(int(d[1]), 1, 12)
	c.day = clampi(int(d[2]), 1, c.get_days_in_month(c.month, c.year))
	c.day_time = clampf(hours, 0.0, 23.999)
	return c.get_absolute_hours()


func _on_browse() -> void:
	if _dir_dialog == null:
		_dir_dialog = FileDialog.new()
		_dir_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		_dir_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_dir_dialog.title = "Folder for the video"
		_dir_dialog.dir_selected.connect(func(dir: String) -> void:
			_folder_edit.text = dir.replace("\\", "/")
			_on_changed())
		add_child(_dir_dialog)
	if DirAccess.dir_exists_absolute(_folder_edit.text):
		_dir_dialog.current_dir = _folder_edit.text
	_dir_dialog.popup_centered_ratio(0.6)


func _on_export() -> void:
	_read_controls()
	var o := ClimelapseExportOptions.normalize(_opts)
	ClimelapseExportOptions.save_prefs(o)
	o = _film_options(o)
	_frame.close()
	export_requested.emit(o)


func _on_preview() -> void:
	_read_controls()
	if _loader == null or not _loader.has_method("start_climelapse_preview"):
		return
	var o := ClimelapseExportOptions.normalize(_opts)
	_waiting_on_preview = true
	_frame.visible = false
	_frame.close_on_backdrop = false
	if not bool(_loader.call("start_climelapse_preview", o)):
		_waiting_on_preview = false
		_frame.visible = true
		_frame.close_on_backdrop = true


## The camera-path editor: the dialog hides while it is open and comes back
## when it closes (its Preview plays these options).
func _on_edit_path() -> void:
	_read_controls()
	if _loader == null or not _loader.has_method("open_climelapse_path_editor"):
		return
	_waiting_on_preview = true
	_frame.visible = false
	_frame.close_on_backdrop = false
	if not bool(_loader.call("open_climelapse_path_editor", -1, ClimelapseExportOptions.normalize(_opts))):
		_waiting_on_preview = false
		_frame.visible = true
		_frame.close_on_backdrop = true


func _process(_delta: float) -> void:
	if not _waiting_on_preview or _loader == null:
		return
	if not bool(_loader.call("is_climelapse_previewing")) \
			and not bool(_loader.call("is_climelapse_path_editing")):
		_waiting_on_preview = false
		_frame.visible = true
		_frame.close_on_backdrop = true
		_refresh()


func _on_frame_closed() -> void:
	if _waiting_on_preview:
		return
	queue_free()


## Harness hook: the options as the dialog would export them now.
func current_options() -> Dictionary:
	_read_controls()
	return ClimelapseExportOptions.normalize(_opts)
