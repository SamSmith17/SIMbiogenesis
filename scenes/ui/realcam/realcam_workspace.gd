extends Control

## The real camera workspace (F-052, plan slice 3): lay a real photo, video or
## live feed over the SIM render drawn through the camera's own pose, lens and
## look, and line them up by hand. Opened by Main.open_realcam(opts):
##   opts {camera_id: "" | a record id, closed: Callable(camera_id: String)}
## Slice 3 is the OVERLAY only: no solver, no residual arrows (slice 4).
##
## WHAT IT CLAIMS (and gives back in ONE idempotent _release(), from every way
## out: Esc / the close button (the shell's modal callable), Close, a failed
## open, _exit_tree):
##   clock claim   Main.push_clock_claim("realcam_workspace", {time_scale: 0}, exclusive);
##                 the hour the clock was at is restored
##   camera claim  Main.push_camera_claim("realcam_workspace", {camera_id: <proxy>}, exclusive)
##   root viewport disable_3d = true while the workspace shows (the world is
##                 drawn once, by the renderer), restored
##   the renderer  RealCamRenderer (freed), the frame cache (shutdown: kills
##                 ffmpeg, deletes half-written files), the live feed on
##                 DisplayFeedBus (released), the pick viewport (freed)
##   HUD           HudLayout claim "realcam_workspace" hides the HUD (released)
##   cursor modal  DesignerShell's request_modal(name, close) (released by shell.close)
##
## THE CAMERA READERS (checked, not retargeted). The camera claim makes the PROXY
## Camera3D the root viewport's current camera, standing at the record's pose with
## the renderer's fov / near / far. The systems that read "the root camera" are
## therefore looking at the real camera while the workspace is open:
## veg_wind_debris, veg_leaf_fall, camp_light_pool, soi_marker, and TerrainLoader's
## pick / road helpers (`_active_camera`). They do not read the renderer's overscan
## camera. Terrain streaming and the SoI ring are NOT camera-following (they centre
## on the player: `set_center_xz`), so the world a real camera sees far away is
## whatever the player's own streaming loaded; stand near the spot first.
##
## LAYOUT (DesignerShell: left | centre | right, footer verbs Save / Export… /
## Revert / Close). Controls carry stable names for the harness (see
## `control(id)`): src_photo src_video src_live, file_path file_browse,
## frame_slider frame_spin, clock_offset interval live_toggle, mode_* opacity
## view_fit view_one, heading pitch roll pos_e pos_u pos_s pick_position f_px
## fov_readout fisheye cx cy k1..k4 v1..v3 near far, vignette exposure wb_temp
## wb_tint saturation match_exposure, image_w image_h.
##
## UNDO is whole-record snapshots; a drag is ONE step (taken at the press), an
## edit of the same field within COALESCE_S is one step. The exposure table
## (colour.ev_by_frame) is a measurement, not an edit: it is not an undo step.

const OWNER := "realcam_workspace"
const MODAL_NAME := "realcam_workspace"
const LIVE_CID := "realcam_workspace_live"
const WANT := Vector2(1700.0, 980.0)
## The picture the workspace draws is the record's size capped to this on the long side.
const OUT_MAX_SIDE := 2560
## The real frame is shown at most this big (a 6000 px photo is downscaled once).
const REAL_MAX_SIDE := 4096
const DRAG_DENSITY := 0.5
const DRAG_RESTORE_S := 0.3
const COALESCE_S := 0.6
const UNDO_MAX := 80
const BIG_STEP := 10
const PICK_EYE_M := 1.6
## Frames the sim gets to draw after a change before its brightness is read.
const EXP_SETTLE_FRAMES := 4
const EXP_PASSES := 2
const EXP_EPS := 0.04
const LIVE_TICK_S := 0.5
const FILE_FILTERS: PackedStringArray = [
	"*.jpg, *.jpeg, *.png, *.webp, *.bmp ; Pictures",
	"*.mp4, *.mov, *.m4v, *.mkv, *.webm, *.avi ; Video",
	"* ; Any file",
]

var _main: Node = null
var _loader: Node = null
var _doc: Dictionary = {}
var _clock_obj: Object = null
var _root_vp: Viewport = null
var _base_cam: Camera3D = null
var _base_xf := Transform3D.IDENTITY
var _base_fov := 75.0
var _base_far := 4000.0
var _prev_hours := NAN
var _prev_disable_3d := false
var _disable_taken := false
var _clock_claimed := false
var _camera_claimed := false
var _hud_claimed := false
var _released := true
var _closed_cb := Callable()

var _shell: DesignerShell = null
var _view: RealCamOverlayView = null
var _stack: Control = null
var _pick_rect: TextureRect = null
var _pick_svp: SubViewport = null
var _pick_cam: Camera3D = null
var _picking := false
var _status_lbl: Label = null
var _checks_lbl: Label = null
var _time_lbl: Label = null
var _source_status: Label = null
var _cam_list: ItemList = null
var _cam_name: LineEdit = null
var _cam_ids: Array = []
var _delete_armed_at := -100.0
var _file_edit: LineEdit = null
var _file_dialog: FileDialog = null
var _frame_slider: HSlider = null
var _frame_spin: SpinBox = null
var _frame_guard := false
var _clock_spin: SpinBox = null
var _interval_spin: SpinBox = null
var _live_chk: CheckBox = null
var _local_chk: CheckBox = null
var _opacity_slider: HSlider = null
var _chips: Dictionary = {}
var _src_chips: Dictionary = {}
var _revert_btn: Button = null
var _export_btn: Button = null
var _img_w: SpinBox = null
var _img_h: SpinBox = null
var _fov_row: FormRow = null
var _field_rows: Dictionary = {}
var _field_paths: Dictionary = {}
var _ids: Dictionary = {}
var _syncing := false

var _rec: Dictionary = {}
var _baseline: Dictionary = {}
var _undo: Array = []
var _redo: Array = []
var _coalesce_key := ""
var _coalesce_t := -100.0
var _dirty := false

var _rc: RealCamRenderer = null
var _rc_size := Vector2i.ZERO
var _proxy: Camera3D = null
var _density := 1.0
var _density_restore_t := -1.0
var _drag: Dictionary = {}

var _frame := 0
var _real_img: Image = null
var _real_tex: Texture2D = null
var _sim_tex: Texture2D = null
var _cache: RealCamFrameCache = null
var _video_sig := ""
var _live_bus: DisplayFeedBus = null
var _live_on := false
var _live_t := 0.0
var _exp_wait := 0
var _exp_passes := 0
## The absolute hour the clock was last set to (skip the sky refresh when it has not moved).
var _last_abs := NAN

# The match (slice 4): click tools, the solve and its result.
var _tool := ""
var _pending: Dictionary = {}
var _tool_chips: Dictionary = {}
var _match_sig := ""
var _items_box: VBoxContainer = null
var _water_spin: SpinBox = null
var _focal_chk: CheckBox = null
var _curve_opt: OptionButton = null
var _principal_chk: CheckBox = null
var _position_chk: CheckBox = null
var _plan_lbl: Label = null
var _result_lbl: Label = null
var _result: Dictionary = {}
var _plan: Dictionary = {}

# The skyline refinement (slice 6).
const SKY_MASK_W := 480
const SKY_MAX_ROUNDS := 3
var _sky_btn: Button = null
var _sky_preview_chk: CheckBox = null
var _sky_lbl: Label = null
var _sky_busy := false
var _sky_preview_on := false
var _sky_rc: RealCamRenderer = null
## {sig, mask, mask_tex, edge_pts, pyramid, img_w} of the real frame, then
## {dirs, masked_out_frac, n_far, n_cols} of the last sim render.
var _sky: Dictionary = {}

# The sun & moon track (slice 5).
const SUN_SCAN_MAX := 120
const SUN_PLAN_FRAMES := 1500
const SUN_OUTSTANDING := 4
const SUN_DETECTORS := 3
const SUN_REREQUEST_S := 2.0
const SUN_SIG_TICK_S := 0.25
const SUN_PLAN_DEBOUNCE_S := 0.7
var _sun_box: VBoxContainer = null
var _sun_scan_btn: Button = null
var _sun_cancel_btn: Button = null
var _sun_clear_btn: Button = null
var _sun_clock_chk: CheckBox = null
var _sun_progress: ProgressBar = null
var _sun_lbl: Label = null
var _sun_items_lbl: Label = null
## The last plan {sig, picks: [{n, body, t}], never, n_sun, n_moon, frames}.
var _sun_plan: Dictionary = {}
var _sun_plan_task := -1
var _sun_plan_box: Dictionary = {}
var _sun_plan_sig := ""
var _sun_plan_want_scan := false
var _sun_tick := 0.0
var _sun_seen_sig := ""
var _sun_due := -1.0
## The running scan {queue, asked: {n: {pick, at}}, waiting, detect, total, done, found, failed, sig, cancel}.
var _scan: Dictionary = {}
var _sun_pred_sig := ""
var _sun_pred: Array = []


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_ui()
	set_process(false)


func _exit_tree() -> void:
	_release()


# ---------------------------------------------------------------------------
# Open / close
# ---------------------------------------------------------------------------

## opts: {camera_id, closed}.
func open(opts: Dictionary = {}) -> void:
	if not _released:
		close()
	_released = false
	_rec = {}
	_last_abs = NAN
	_dirty = false
	_closed_cb = opts.get("closed", Callable()) as Callable
	_main = ServiceLocator.main()
	if _main == null and get_tree() != null:
		_main = get_tree().current_scene
	if _main == null:
		_fail(I18n.t("The camera workspace needs a running world."))
		return
	_loader = TerrainSurfaceQuery.find_terrain_loader(_main)
	if _loader == null or not _loader.has_method("real_cameras_doc"):
		_fail(I18n.t("This world has no camera file: open a map world first."))
		return
	_doc = _loader.call("real_cameras_doc")
	_clock_obj = _main.get("clock") as Object
	_root_vp = get_tree().root
	_base_cam = _root_vp.get_camera_3d()
	if _base_cam == null:
		_fail(I18n.t("There is no camera to look from."))
		return
	_base_xf = _base_cam.global_transform
	_base_fov = _base_cam.fov
	_base_far = _base_cam.far
	_prev_hours = float(_main.call("get_absolute_hours")) if _main.has_method("get_absolute_hours") else NAN

	# Claims. From here _release() undoes whatever was taken.
	if not _main.has_method("push_clock_claim") or not bool(_main.call("push_clock_claim", OWNER, {"time_scale": 0.0}, true)):
		_fail(I18n.t("Another tool is holding the clock: close it first."))
		return
	_clock_claimed = true
	_proxy = Camera3D.new()
	_proxy.name = "RealCamWorkspaceProxyCam"
	_proxy.top_level = true
	_proxy.environment = _base_cam.environment
	_proxy.attributes = _base_cam.attributes
	_proxy.cull_mask = _base_cam.cull_mask
	_main.add_child(_proxy)
	_proxy.global_transform = _base_xf
	_density = 1.0
	_pick_camera_for(str(opts.get("camera_id", "")))
	if _rec.is_empty():
		_fail(I18n.t("The camera could not be made."))
		return
	if not _main.has_method("push_camera_claim") or not bool(_main.call("push_camera_claim", OWNER,
			{"camera_id": _proxy.get_instance_id(), "hide_player_mesh": false}, true)):
		_fail(I18n.t("Another tool is holding the camera: close it first."))
		return
	_camera_claimed = true
	HudLayout.claim(OWNER, {"hide": ["*"]})
	_hud_claimed = true

	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_shell.open()
	if _revert_btn != null and _revert_btn.get_parent() == _shell.footer:
		# DesignerShell's verb order puts an unranked verb first; Revert sits by Close.
		_shell.footer.move_child(_revert_btn, maxi(_shell.footer.get_child_count() - 2, 0))
	_shell.scroll_top()
	set_process(true)
	_fill_camera_list()
	_load_record()
	# The renderer draws the world from here on; the window's own 3D is off.
	_prev_disable_3d = _root_vp.disable_3d
	_root_vp.disable_3d = true
	_disable_taken = true


## Close the workspace (saves the camera). Safe to call twice.
func close() -> void:
	if _released:
		return
	_autosave()
	var cb := _closed_cb
	var id := str(_rec.get("id", ""))
	_release()
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if cb.is_valid():
		cb.call(id)


func is_open() -> bool:
	return not _released


func _on_shell_closed() -> void:
	close()


func _fail(msg: String) -> void:
	_release()
	if _main != null and is_instance_valid(_main) and _main.has_method("show_toast"):
		_main.call("show_toast", msg, ToastUI.Level.WARN)
	else:
		push_warning(msg)


## EVERY way out goes through here, and it can run any number of times.
func _release() -> void:
	if _released:
		return
	_released = true
	set_process(false)
	if _view != null and is_instance_valid(_view):
		_view.cancel_drag()
	_drag = {}
	_pick_exit()
	_stop_live()
	_sun_release()  # before the cache goes: a scan holds its tickets
	if _cache != null:
		_cache.shutdown()
		_cache = null
	_free_renderer()
	if not _sky_busy:
		_sky_free_rc()  # a refine in flight frees its own when it wakes and sees _released
	if _main != null and is_instance_valid(_main):
		if _camera_claimed and _main.has_method("pop_camera_claim"):
			_main.call("pop_camera_claim", OWNER)
		if _clock_claimed and _main.has_method("pop_clock_claim"):
			_main.call("pop_clock_claim", OWNER)
		if _clock_claimed and not is_nan(_prev_hours) and _main.has_method("set_absolute_hours"):
			_main.call("set_absolute_hours", _prev_hours)
	_camera_claimed = false
	_clock_claimed = false
	if is_instance_valid(_proxy):
		_proxy.queue_free()
	_proxy = null
	if _disable_taken and _root_vp != null and is_instance_valid(_root_vp):
		_root_vp.disable_3d = _prev_disable_3d
	_disable_taken = false
	if _hud_claimed:
		HudLayout.release(OWNER)
		_hud_claimed = false
	if _shell != null and is_instance_valid(_shell) and _shell.is_open():
		_shell.close()


func _free_renderer() -> void:
	if is_instance_valid(_rc):
		_rc.queue_free()
	_rc = null
	_rc_size = Vector2i.ZERO
	_sim_tex = null


# ---------------------------------------------------------------------------
# Building the UI
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	_shell = DesignerShell.create(I18n.t("Real camera"), "camera", {
		"name_id": MODAL_NAME, "want": WANT, "undo": true,
		"left_label": I18n.t("Cameras"), "left_w": 300.0, "right_w": 430.0})
	_shell.name = "realcam_workspace"
	add_child(_shell)
	_shell.undo_requested.connect(undo)
	_shell.redo_requested.connect(redo)
	_shell.closed.connect(_on_shell_closed)
	_build_left()
	_build_centre()
	_build_right()
	_shell.set_hint(I18n.t("Drag to turn the camera · Shift-drag rolls · Alt-drag moves the principal point · wheel zooms the lens · Ctrl+wheel zooms the view · middle-drag pans the view · ← → step a frame (PageUp / PageDown ten) · Ctrl+Z undoes · closing saves"))
	var sv := _shell.add_button(I18n.t("Save"), DesignerShell.SECONDARY, save, I18n.t("Write the cameras to this world now"))
	sv.name = "save"
	_export_btn = _shell.add_button(I18n.t("Export…"), DesignerShell.SECONDARY, export_video,
		I18n.t("Save, close, and open the video export with this camera picked"))
	_export_btn.name = "export"
	_revert_btn = _shell.add_button(I18n.t("Revert"), DesignerShell.SECONDARY, revert,
		I18n.t("Put this camera back as it was when you picked it"))
	_revert_btn.name = "revert"
	var cl := _shell.add_button(I18n.t("Close"), DesignerShell.SECONDARY, close)
	cl.name = "close"


func _btn(text: String, cb: Callable, id: String = "", tip: String = "") -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(b)
	if cb.is_valid():
		b.pressed.connect(cb)
	if not id.is_empty():
		b.name = id
		_ids[id] = b
	return b


func _small_label(text: String, wrap: bool = true) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	l.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## A label over its control, for the narrow left column.
func _lrow(parent: Control, text: String, ctl: Control, unit: String = "") -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UITheme.SPACE_SM)
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(104, 0)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	l.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	h.add_child(l)
	ctl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(ctl)
	if not unit.is_empty() and ctl is SpinBox:
		(ctl as SpinBox).suffix = unit
	parent.add_child(h)
	return h


func _spin(lo: float, hi: float, step: float, id: String, cb: Callable) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.select_all_on_focus = true
	s.name = id
	_ids[id] = s
	s.value_changed.connect(cb)
	return s


func _build_left() -> void:
	var box := _shell.left
	box.add_child(SectionHeader.make(I18n.t("Cameras"), "camera"))
	_cam_list = ItemList.new()
	_cam_list.name = "camera_list"
	_ids["camera_list"] = _cam_list
	_cam_list.custom_minimum_size = Vector2(0, 104)
	_cam_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cam_list.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_cam_list.item_selected.connect(_on_cam_selected)
	box.add_child(_cam_list)
	var cr := HBoxContainer.new()
	cr.add_theme_constant_override("separation", UITheme.SPACE_SM)
	box.add_child(cr)
	var add := _btn(I18n.t("Add"), add_camera, "cam_add", I18n.t("A new camera where you stand, looking where you look"))
	add.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cr.add_child(add)
	var del := _btn(I18n.t("Delete"), _on_delete_pressed, "cam_delete", I18n.t("Delete this camera (press twice)"))
	del.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cr.add_child(del)
	_cam_name = LineEdit.new()
	_cam_name.name = "cam_name"
	_ids["cam_name"] = _cam_name
	_cam_name.placeholder_text = I18n.t("Camera name")
	_cam_name.text_submitted.connect(func(t: String) -> void: rename_camera(t))
	_cam_name.focus_exited.connect(func() -> void: rename_camera(_cam_name.text))
	box.add_child(_cam_name)

	box.add_child(SectionHeader.make(I18n.t("Picture"), "video"))
	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(chips)
	var grp := ButtonGroup.new()
	for kind in ["photo", "video", "live"]:
		var label := I18n.t("Photo") if kind == "photo" else (I18n.t("Video") if kind == "video" else I18n.t("Live"))
		var b := _btn(label, func() -> void: set_source_kind(kind), "src_" + kind)
		b.toggle_mode = true
		b.button_group = grp
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chips.add_child(b)
		_src_chips[kind] = b
	var fr := HBoxContainer.new()
	fr.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(fr)
	_file_edit = LineEdit.new()
	_file_edit.name = "file_path"
	_ids["file_path"] = _file_edit
	_file_edit.placeholder_text = I18n.t("Path to the picture or video, then Enter")
	_file_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_file_edit.text_submitted.connect(func(t: String) -> void: set_source_path(t))
	fr.add_child(_file_edit)
	fr.add_child(_btn(I18n.t("Browse…"), _on_browse, "file_browse", I18n.t("Pick the picture or video on this computer")))
	_source_status = _small_label("")
	_source_status.name = "source_status"
	box.add_child(_source_status)

	box.add_child(SectionHeader.make(I18n.t("Frame"), "clock"))
	var sr := HBoxContainer.new()
	sr.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(sr)
	sr.add_child(_btn("◀", func() -> void: step_frame(-1), "frame_prev", I18n.t("The frame before (←)")))
	_frame_slider = HSlider.new()
	_frame_slider.name = "frame_slider"
	_ids["frame_slider"] = _frame_slider
	_frame_slider.focus_mode = Control.FOCUS_NONE
	_frame_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_frame_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_frame_slider.step = 1.0
	_frame_slider.value_changed.connect(_on_frame_slider)
	sr.add_child(_frame_slider)
	sr.add_child(_btn("▶", func() -> void: step_frame(1), "frame_next", I18n.t("The frame after (→)")))
	_frame_spin = SpinBox.new()
	_frame_spin.name = "frame_spin"
	_ids["frame_spin"] = _frame_spin
	_frame_spin.step = 1.0
	_frame_spin.custom_minimum_size = Vector2(78, 0)
	_frame_spin.select_all_on_focus = true
	_frame_spin.value_changed.connect(_on_frame_spin)
	sr.add_child(_frame_spin)
	_time_lbl = _small_label("")
	_time_lbl.name = "time_readout"
	_ids["time_readout"] = _time_lbl
	box.add_child(_time_lbl)
	_clock_spin = _spin(-1.0e7, 1.0e7, 0.1, "clock_offset", func(v: float) -> void: _edit_path(["time", "clock_offset_s"], v, "clock_offset"))
	_lrow(box, I18n.t("Clock offset"), _clock_spin, " s")
	_clock_spin.tooltip_text = I18n.t("Seconds to add to the camera's clock to make it true time")
	_interval_spin = _spin(0.001, 3.2e7, 0.1, "interval", func(v: float) -> void: _edit_path(["time", "interval_s"], v, "interval"))
	_lrow(box, I18n.t("Interval"), _interval_spin, " s")
	_interval_spin.tooltip_text = I18n.t("Real seconds between one frame and the next (a timelapse's spacing)")
	_local_chk = CheckBox.new()
	_local_chk.text = I18n.t("Camera clock is local time")
	_local_chk.name = "start_is_local"
	_ids["start_is_local"] = _local_chk
	_local_chk.tooltip_text = I18n.t("Some cameras write local time into the file's creation time as if it were UTC")
	_local_chk.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_local_chk.toggled.connect(func(on: bool) -> void: _edit_path(["time", "start_is_local"], on, "start_is_local"))
	box.add_child(_local_chk)
	_live_chk = CheckBox.new()
	_live_chk.text = I18n.t("Follow the live clock")
	_live_chk.name = "live_toggle"
	_ids["live_toggle"] = _live_chk
	_live_chk.button_pressed = true
	_live_chk.tooltip_text = I18n.t("With a live camera, keep the world's clock on the time right now")
	_live_chk.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	box.add_child(_live_chk)


func _build_centre() -> void:
	var c := _shell.centre
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", UITheme.SPACE_XS)
	c.add_child(bar)
	var grp := ButtonGroup.new()
	var names := {"opacity": I18n.t("Opacity"), "difference": I18n.t("Difference"), "edges": I18n.t("Edges"),
		"flicker": I18n.t("Flicker"), "swipe": I18n.t("Swipe")}
	for i in RealCamOverlayView.MODES.size():
		var m: String = RealCamOverlayView.MODES[i]
		var b := _btn(str(names[m]), func() -> void: set_blend_mode(i), "mode_" + m)
		b.toggle_mode = true
		b.button_group = grp
		b.button_pressed = i == 0
		bar.add_child(b)
		_chips[m] = b
	_opacity_slider = HSlider.new()
	_opacity_slider.name = "opacity"
	_ids["opacity"] = _opacity_slider
	_opacity_slider.min_value = 0.0
	_opacity_slider.max_value = 1.0
	_opacity_slider.step = 0.01
	_opacity_slider.value = 0.5
	_opacity_slider.focus_mode = Control.FOCUS_NONE
	_opacity_slider.custom_minimum_size = Vector2(120, 0)
	_opacity_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_opacity_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_opacity_slider.tooltip_text = I18n.t("How much of the real frame shows over the render (0 = all render, 1 = all photo)")
	_opacity_slider.value_changed.connect(func(v: float) -> void:
		if _view != null:
			_view.set_opacity(v))
	bar.add_child(_opacity_slider)
	bar.add_child(_btn(I18n.t("Fit"), func() -> void: _view.fit_view(), "view_fit", I18n.t("Show the whole picture")))
	bar.add_child(_btn("1:1", func() -> void: _view.one_to_one(), "view_one", I18n.t("One picture pixel per screen pixel")))
	_stack = Control.new()
	_stack.name = "view_stack"
	_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stack.custom_minimum_size = Vector2(320, 200)
	c.add_child(_stack)
	_view = RealCamOverlayView.new()
	_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_view.drag_begun.connect(_on_drag_begun)
	_view.drag_moved.connect(_on_drag_moved)
	_view.drag_ended.connect(_on_drag_ended)
	_view.wheel_zoomed.connect(_on_wheel)
	_view.tool_clicked.connect(_on_tool_clicked)
	_stack.add_child(_view)
	_ids["overlay_view"] = _view
	_pick_rect = TextureRect.new()
	_pick_rect.name = "pick_view"
	_pick_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pick_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_pick_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_pick_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	_pick_rect.mouse_default_cursor_shape = Control.CURSOR_CROSS
	_pick_rect.visible = false
	_pick_rect.gui_input.connect(_on_pick_input)
	_pick_rect.resized.connect(_on_pick_resized)
	_stack.add_child(_pick_rect)
	_status_lbl = _small_label("")
	_status_lbl.name = "status"
	_ids["status"] = _status_lbl
	c.add_child(_status_lbl)


## A number row bound to a record path.
func _num(parent: Control, id: String, text: String, lo: float, hi: float, step: float, unit: String,
		path: Array, tip: String = "") -> FormRow:
	var r := FormRow.spin(text, lo, hi, step, unit, func(v: float) -> void: _on_field(id, v), tip, id)
	_field_rows[id] = r
	_field_paths[id] = path
	_ids[id] = r.control
	parent.add_child(r)
	return r


func _sld(parent: Control, id: String, text: String, lo: float, hi: float, step: float, unit: String,
		path: Array, tip: String = "") -> FormRow:
	var r := FormRow.slider(text, lo, hi, lo, step, unit, func(v: float) -> void: _on_field(id, v), tip, id)
	_field_rows[id] = r
	_field_paths[id] = path
	_ids[id] = r.control
	if r.spin_box != null:
		r.spin_box.name = id + "_box"
	parent.add_child(r)
	return r


func _build_right() -> void:
	var box := _shell.right
	box.add_child(SectionHeader.make(I18n.t("Pose"), "target"))
	_num(box, "heading", I18n.t("Heading"), 0.0, 360.0, 0.01, "°", ["pose", "heading_deg"], I18n.t("Compass bearing the camera faces: 0° north, 90° east"))
	_num(box, "pitch", I18n.t("Pitch"), -90.0, 90.0, 0.01, "°", ["pose", "pitch_deg"], I18n.t("Up (+) or down (−) from level"))
	_num(box, "roll", I18n.t("Roll"), -180.0, 180.0, 0.01, "°", ["pose", "roll_deg"], I18n.t("Positive turns the horizon counter-clockwise"))
	_num(box, "pos_e", I18n.t("East"), -1.0e6, 1.0e6, 0.01, " m", ["pose", "site", 0], I18n.t("Position in the world, metres east of the site centre"))
	_num(box, "pos_u", I18n.t("Up"), -1.0e4, 1.0e5, 0.01, " m", ["pose", "site", 1], I18n.t("Height above the world's zero"))
	_num(box, "pos_s", I18n.t("South"), -1.0e6, 1.0e6, 0.01, " m", ["pose", "site", 2], I18n.t("Position in the world, metres south of the site centre"))
	var pr := _btn(I18n.t("Pick position in world…"), enter_pick, "pick_position",
		I18n.t("Click the spot on the ground (or a roof) where the camera stood, in the view you had when this opened"))
	pr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(pr)

	box.add_child(SectionHeader.make(I18n.t("Lens"), "scan"))
	_num(box, "f_px", I18n.t("Focal length"), 1.0, 100000.0, 0.1, " px", ["lens", "f_px"], I18n.t("In picture pixels; the wheel changes it"))
	_fov_row = FormRow.value(I18n.t("Field of view"), "", I18n.t("Horizontal × vertical, edge to edge"), "fov_readout")
	_ids["fov_readout"] = _fov_row.control
	box.add_child(_fov_row)
	_sld(box, "fisheye", I18n.t("Fish-eye"), 0.0, 1.0, 0.01, "", ["lens", "fisheye"], I18n.t("0 is a straight-line lens, 1 an equidistant fish-eye"))
	_num(box, "cx", I18n.t("Principal X"), -20000.0, 80000.0, 0.1, " px", ["lens", "cx"], I18n.t("Where the lens axis meets the picture (Alt-drag)"))
	_num(box, "cy", I18n.t("Principal Y"), -20000.0, 80000.0, 0.1, " px", ["lens", "cy"], I18n.t("Where the lens axis meets the picture (Alt-drag)"))
	var imr := HBoxContainer.new()
	imr.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_img_w = _spin(16.0, float(RealCameraRecord.MAX_SIDE), 1.0, "image_w", func(v: float) -> void: _on_image_size(int(v), -1))
	_img_h = _spin(16.0, float(RealCameraRecord.MAX_SIDE), 1.0, "image_h", func(v: float) -> void: _on_image_size(-1, int(v)))
	_img_w.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_img_h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	imr.add_child(_img_w)
	var x := Label.new()
	x.text = "×"
	imr.add_child(x)
	imr.add_child(_img_h)
	var imrow := FormRow.make(I18n.t("Image size"), imr, I18n.t("The picture's size in pixels; the focal length scales with it so the field of view holds"), "px", "image_size")
	box.add_child(imrow)
	var adv := Collapsible.make(I18n.t("Advanced"), false)
	adv.name = "advanced"
	_ids["advanced"] = adv
	box.add_child(adv)
	for i in 4:
		_num(adv.body, "k%d" % (i + 1), I18n.f("Curve k{n}", {"n": "%d" % (i + 1)}), -10.0, 10.0, 0.0001, "", ["lens", "k", i],
			I18n.t("Fish-eye curve coefficients (with a fish-eye above 0)"))
	for i in 3:
		_num(adv.body, "v%d" % (i + 1), I18n.f("Vignette v{n}", {"n": "%d" % (i + 1)}), -4.0, 4.0, 0.001, "", ["vignette", "v", i],
			I18n.t("gain = 1 + v1 r² + v2 r⁴ + v3 r⁶, r from the principal point over the half-diagonal"))
	_num(adv.body, "near", I18n.t("Near"), 0.001, 1000.0, 0.01, " m", ["lens", "near_m"], I18n.t("Nearest distance drawn"))
	_num(adv.body, "far", I18n.t("Far"), 0.01, 1.0e7, 10.0, " m", ["lens", "far_m"], I18n.t("Farthest distance drawn"))

	box.add_child(SectionHeader.make(I18n.t("Look"), "sun"))
	_sld(box, "vignette", I18n.t("Vignette"), -2.0, 1.0, 0.01, "", ["vignette", "v", 0], I18n.t("Darkening (below 0) or brightening of the corners; the first vignette term"))
	_sld(box, "exposure", I18n.t("Exposure"), -8.0, 8.0, 0.01, " EV", ["color", "exposure_ev"], I18n.t("Stops added to the render"))
	_sld(box, "wb_temp", I18n.t("White balance"), 1500.0, 40000.0, 50.0, " K", ["color", "wb_temp_k"], I18n.t("The light the camera was set for (6500 K is neutral)"))
	_sld(box, "wb_tint", I18n.t("Tint"), -1.0, 1.0, 0.01, "", ["color", "wb_tint"], I18n.t("Green (−) to magenta (+)"))
	_sld(box, "saturation", I18n.t("Saturation"), 0.0, 4.0, 0.01, "", ["color", "saturation"], I18n.t("1 is as drawn, 0 is grey"))
	var me := FormRow.check(I18n.t("Exposure"), I18n.t("Match exposure to the frame"), func(on: bool) -> void: _on_field("match_exposure", on),
		I18n.t("A timelapse auto-exposes: measure the real frame's brightness in its lower third and set the render's exposure for each frame (the export follows it)"), "match_exposure")
	_field_rows["match_exposure"] = me
	_field_paths["match_exposure"] = ["color", "match_exposure"]
	_ids["match_exposure"] = me.control
	box.add_child(me)
	_checks_lbl = _small_label("")
	_checks_lbl.name = "checks"
	_ids["checks"] = _checks_lbl
	_checks_lbl.add_theme_color_override("font_color", UITheme.C_WARN)
	box.add_child(_checks_lbl)
	_build_match(box)


# ---------------------------------------------------------------------------
# Cameras
# ---------------------------------------------------------------------------

func _cameras() -> Array:
	return _doc.get("cameras", []) as Array


func _fill_camera_list() -> void:
	_cam_list.clear()
	_cam_ids.clear()
	for c in _cameras():
		if not (c is Dictionary):
			continue
		_cam_ids.append(str((c as Dictionary).get("id", "")))
		_cam_list.add_item(str((c as Dictionary).get("name", I18n.t("Camera"))))
	var at := _cam_ids.find(str(_rec.get("id", "")))
	if at >= 0:
		_cam_list.select(at)
	_cam_name.text = str(_rec.get("name", ""))


## Choose the record to work on: the asked-for id, else the world's active one,
## else the first, else a new camera where the player stands.
func _pick_camera_for(want_id: String) -> void:
	var rec := {}
	if not want_id.is_empty():
		rec = RealCameraStore.find(_doc, want_id)
	if rec.is_empty():
		rec = RealCameraStore.active(_doc)
	if rec.is_empty():
		rec = _new_record()
		rec = RealCameraStore.upsert(_doc, rec)
	_rec = RealCameraRecord.from_dict(rec.duplicate(true))
	_baseline = _rec.duplicate(true)
	_undo.clear()
	_redo.clear()
	_coalesce_key = ""


func _new_record() -> Dictionary:
	var n := _cameras().size() + 1
	var rec := RealCameraRecord.defaults()
	rec["id"] = RealCameraRecord.new_id()
	rec["name"] = I18n.f("Camera {n}", {"n": "%d" % n})
	var angles := RealCamPose.angles_of(_base_xf.basis)
	var pose: Dictionary = rec["pose"]
	pose["site"] = [_base_xf.origin.x, _base_xf.origin.y, _base_xf.origin.z]
	pose["heading_deg"] = angles[0]
	pose["pitch_deg"] = angles[1]
	pose["roll_deg"] = 0.0
	return RealCameraRecord.from_dict(rec)


func _on_cam_selected(i: int) -> void:
	if i < 0 or i >= _cam_ids.size() or str(_cam_ids[i]) == str(_rec.get("id", "")):
		return
	select_camera(str(_cam_ids[i]))


## Save the camera being edited and switch to camera `id`.
func select_camera(id: String) -> void:
	if _released:
		return
	var rec := RealCameraStore.find(_doc, id)
	if rec.is_empty():
		return
	_autosave()
	_view.cancel_drag()
	_pick_exit()
	_stop_live()
	_rec = RealCameraRecord.from_dict(rec.duplicate(true))
	_baseline = _rec.duplicate(true)
	_undo.clear()
	_redo.clear()
	_coalesce_key = ""
	_dirty = false
	_fill_camera_list()
	_load_record()


func add_camera() -> void:
	if _released:
		return
	_autosave()
	var rec := RealCameraStore.upsert(_doc, _new_record())
	select_camera(str(rec["id"]))


func rename_camera(text: String) -> void:
	var t := text.strip_edges()
	if _released or t.is_empty() or t == str(_rec.get("name", "")):
		return
	_edit_path(["name"], t, "name")
	_fill_camera_list()


func _on_delete_pressed() -> void:
	var now := Time.get_ticks_msec() * 0.001
	var b := _ids.get("cam_delete") as Button
	if now - _delete_armed_at > 3.0:
		_delete_armed_at = now
		if b != null:
			b.text = I18n.t("Sure?")
		return
	_delete_armed_at = -100.0
	if b != null:
		b.text = I18n.t("Delete")
	delete_camera()


func delete_camera() -> void:
	if _released:
		return
	var id := str(_rec.get("id", ""))
	RealCameraStore.set_source_path(id, "")
	RealCameraStore.remove(_doc, id)
	if _cameras().is_empty():
		RealCameraStore.upsert(_doc, _new_record())
	var first := str(((_cameras()[0]) as Dictionary).get("id", ""))
	_rec = {}
	_dirty = false
	_save_doc()
	select_camera(first)


func _autosave() -> void:
	if _rec.is_empty() or _loader == null:
		return
	var stored := RealCameraStore.upsert(_doc, _rec)
	RealCameraStore.set_active(_doc, str(stored.get("id", "")))
	_save_doc()
	_dirty = false


func _save_doc() -> void:
	if _loader != null and is_instance_valid(_loader) and _loader.has_method("save_real_cameras"):
		_loader.call("save_real_cameras")


# ---------------------------------------------------------------------------
# Edits and undo
# ---------------------------------------------------------------------------

## The camera record being edited (live; duplicate it before changing).
func record() -> Dictionary:
	return _rec


## One undo step: coalesced with the last step when it has the same non-empty `key`
## and came within COALESCE_S.
func _checkpoint(key: String) -> void:
	var now := Time.get_ticks_msec() * 0.001
	if not key.is_empty() and key == _coalesce_key and now - _coalesce_t <= COALESCE_S:
		_coalesce_t = now
		return
	_undo.append(_rec.duplicate(true))
	while _undo.size() > UNDO_MAX:
		_undo.remove_at(0)
	_redo.clear()
	_coalesce_key = key
	_coalesce_t = now


## Replace the record (an undo step first).
func _commit(new_rec: Dictionary, key: String = "") -> void:
	if _released:
		return
	_checkpoint(key)
	_set_rec(new_rec)


## Replace the record with no undo step (a drag in progress, the exposure table).
func _set_rec(new_rec: Dictionary) -> void:
	_rec = RealCameraRecord.from_dict(new_rec)
	_dirty = true
	_apply()


func undo() -> void:
	if _undo.is_empty() or _released:
		return
	_redo.append(_rec.duplicate(true))
	_coalesce_key = ""
	_rec = RealCameraRecord.from_dict((_undo.pop_back() as Dictionary).duplicate(true))
	_dirty = true
	_reload_after_history()


func redo() -> void:
	if _redo.is_empty() or _released:
		return
	_undo.append(_rec.duplicate(true))
	_coalesce_key = ""
	_rec = RealCameraRecord.from_dict((_redo.pop_back() as Dictionary).duplicate(true))
	_dirty = true
	_reload_after_history()


func _reload_after_history() -> void:
	var kind := str((_rec["time"] as Dictionary).get("source", "photo"))
	if kind != _loaded_kind:
		_reload_source()
	_apply()


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


func _edit_path(path: Array, v: Variant, key: String) -> void:
	if _syncing or _released:
		return
	var r := _rec.duplicate(true)
	_set_path(r, path, v)
	_commit(r, key)


func _on_field(id: String, v: Variant) -> void:
	if _syncing:
		return
	_edit_path(_field_paths[id] as Array, v, id)
	if id == "match_exposure":
		_exp_request()


static func _get_path(d: Dictionary, path: Array) -> Variant:
	var cur: Variant = d
	for k in path:
		if cur is Dictionary:
			cur = (cur as Dictionary).get(k)
		elif cur is Array and int(k) < (cur as Array).size():
			cur = (cur as Array)[int(k)]
		else:
			return null
	return cur


static func _set_path(d: Dictionary, path: Array, v: Variant) -> void:
	var cur: Variant = d
	for i in path.size() - 1:
		var k: Variant = path[i]
		if cur is Dictionary:
			cur = (cur as Dictionary).get(k)
		elif cur is Array:
			cur = (cur as Array)[int(k)]
	var last: Variant = path[path.size() - 1]
	if cur is Dictionary:
		(cur as Dictionary)[last] = v
	elif cur is Array:
		(cur as Array)[int(last)] = v


## A new picture size: the focal length scales so the field of view holds, and the
## principal point keeps its place on the sensor.
static func with_image_size(rec: Dictionary, w: int, h: int) -> Dictionary:
	var out := rec.duplicate(true)
	var img: Dictionary = out["image"]
	var lens: Dictionary = out["lens"]
	var ow := float(img["w"])
	var oh := float(img["h"])
	var nw := w if w > 0 else int(ow)
	var nh := h if h > 0 else int(oh)
	if int(ow) == nw and int(oh) == nh:
		return out
	var sx := float(nw) / ow
	var sy := float(nh) / oh
	var centred := absf(float(lens["cx"]) - (ow - 1.0) * 0.5) < 1.0 and absf(float(lens["cy"]) - (oh - 1.0) * 0.5) < 1.0
	lens["f_px"] = float(lens["f_px"]) * sx
	if centred:
		lens["cx"] = (float(nw) - 1.0) * 0.5
		lens["cy"] = (float(nh) - 1.0) * 0.5
	else:
		lens["cx"] = (float(lens["cx"]) + 0.5) * sx - 0.5
		lens["cy"] = (float(lens["cy"]) + 0.5) * sy - 0.5
	img["w"] = nw
	img["h"] = nh
	return out


func _on_image_size(w: int, h: int) -> void:
	if _syncing or _released:
		return
	_commit(with_image_size(_rec, w, h), "image_size")


func revert() -> void:
	if _released or _baseline.is_empty():
		return
	_view.cancel_drag()
	_commit(_baseline.duplicate(true), "")
	_reload_source()


func save() -> void:
	if _released:
		return
	_autosave()
	_set_status(I18n.t("Saved."))


## Save, close, and open the video export with this camera picked.
func export_video() -> void:
	if _released:
		return
	var id := str(_rec.get("id", ""))
	_autosave()
	var o := ClimelapseExportOptions.load_prefs()
	o["real_camera_id"] = id
	ClimelapseExportOptions.save_prefs(o)
	var main := _main
	close()
	if main != null and is_instance_valid(main) and main.has_method("_timeline_ui"):
		var tl: Object = main.call("_timeline_ui")
		if tl != null and tl.has_method("_on_export_clim_mp4_pressed"):
			tl.call_deferred("_on_export_clim_mp4_pressed")


# ---------------------------------------------------------------------------
# Applying a record to everything that shows it
# ---------------------------------------------------------------------------

var _loaded_kind := ""


## A record was chosen or replaced wholesale: the source, the renderer, every field.
func _load_record() -> void:
	_frame = 0
	cancel_scan()  # a scan belongs to the camera it started on
	_sun_msg = ""
	_cancel_pending()
	_result = {}
	if _view != null:
		_view.set_residuals([])
	_prefill_water_level()
	_reload_source()
	_apply()


## The record changed: draw it again everywhere.
func _apply() -> void:
	if _released:
		return
	_frame = clampi(_frame, 0, maxi(_frame_count() - 1, 0))
	_sync_renderer()
	_sync_view()
	_sync_fields()
	_sync_frame_widgets()
	_sync_time()
	_sync_checks()
	_sync_match()
	_shell.set_undo_state(not _undo.is_empty(), not _redo.is_empty())
	_exp_request()


func _frame_count() -> int:
	return maxi(int((_rec.get("time", {}) as Dictionary).get("frame_count", 1)), 1)


func _source_kind() -> String:
	return str((_rec.get("time", {}) as Dictionary).get("source", "photo"))


func _out_size_for(r: Dictionary) -> Vector2i:
	var img: Dictionary = r.get("image", {})
	var w := int(img.get("w", 1920))
	var h := int(img.get("h", 1080))
	var s := minf(1.0, float(OUT_MAX_SIDE) / float(maxi(maxi(w, h), 1)))
	return Vector2i(maxi(2, int(round(float(w) * s * 0.5)) * 2), maxi(2, int(round(float(h) * s * 0.5)) * 2))


## The record the renderer is given: with the per-frame exposure folded in when asked for.
func _render_rec() -> Dictionary:
	if RealCamExposure.enabled(_rec):
		return RealCamExposure.record_with_ev(_rec, RealCamExposure.ev_for_frame(_rec, _frame))
	return _rec


func _sync_renderer() -> void:
	if _root_vp == null or not is_instance_valid(_root_vp):
		return
	var size := _out_size_for(_rec)
	var rrec := _render_rec()
	if _rc == null or not is_instance_valid(_rc) or size != _rc_size:
		if is_instance_valid(_rc):
			_rc.queue_free()
		_rc = RealCamRenderer.new()
		_rc.name = "RealCamWorkspaceRenderer"
		add_child(_rc)
		_rc_size = size
		_rc.setup(_root_vp, _base_cam, rrec, size, {
			"mode": RealCamRenderer.MODE_INTERACTIVE, "cap_px": RealCamOverscan.CAP_INTERACTIVE,
			"density": _density})
	else:
		_rc.set_record(rrec)
	_rc.set_pose(RealCamRenderer.xform_of(_rec))
	_sim_tex = _rc.texture()
	_view.set_textures(_real_tex, _sim_tex)
	_sync_proxy()


## The proxy camera the camera claim points the root viewport at.
func _sync_proxy() -> void:
	if not is_instance_valid(_proxy):
		return
	_proxy.global_transform = RealCamRenderer.xform_of(_rec)
	var lens: Dictionary = _rec.get("lens", {})
	var oc: Camera3D = _rc.overscan_camera() if is_instance_valid(_rc) else null
	if oc != null:
		_proxy.fov = oc.fov
	_proxy.near = float(lens.get("near_m", 0.1))
	_proxy.far = float(lens.get("far_m", 40000.0))


func _sync_view() -> void:
	var img: Dictionary = _rec.get("image", {})
	_view.set_image_size(Vector2(float(img.get("w", 1920)), float(img.get("h", 1080))))
	var lens: Dictionary = _rec.get("lens", {})
	_view.set_principal(Vector2(float(lens.get("cx", 0.0)), float(lens.get("cy", 0.0))))


func _sync_fields() -> void:
	_syncing = true
	for id in _field_rows.keys():
		var v: Variant = _get_path(_rec, _field_paths[id] as Array)
		if v != null:
			(_field_rows[id] as FormRow).set_value(v)
	var img: Dictionary = _rec.get("image", {})
	_img_w.set_value_no_signal(float(img.get("w", 1920)))
	_img_h.set_value_no_signal(float(img.get("h", 1080)))
	var lens := RealCameraRecord.lens_of(_rec)
	_fov_row.set_value(I18n.f("{h}° × {v}°", {"h": LocaleFormat.decimal(lens.hfov_deg(), 1), "v": LocaleFormat.decimal(lens.vfov_deg(), 1)}))
	var tm: Dictionary = _rec.get("time", {})
	_clock_spin.set_value_no_signal(float(tm.get("clock_offset_s", 0.0)))
	_interval_spin.set_value_no_signal(float(tm.get("interval_s", 15.0)))
	_local_chk.set_pressed_no_signal(bool(tm.get("start_is_local", false)))
	var kind := str(tm.get("source", "photo"))
	for k in _src_chips.keys():
		(_src_chips[k] as Button).set_pressed_no_signal(k == kind)
	_live_chk.disabled = kind != "live"
	_cam_name.text = str(_rec.get("name", ""))
	_file_edit.editable = kind != "live"
	(_ids["file_browse"] as Button).disabled = kind == "live"
	_syncing = false


func _sync_frame_widgets() -> void:
	_frame_guard = true
	var n := _frame_count()
	var single := _source_kind() != "video" or n <= 1
	_frame_slider.min_value = 0.0
	_frame_slider.max_value = float(maxi(n - 1, 0))
	_frame_slider.set_value_no_signal(float(_frame))
	_frame_slider.editable = not single
	_frame_spin.min_value = 0.0
	_frame_spin.max_value = float(maxi(n - 1, 0))
	_frame_spin.set_value_no_signal(float(_frame))
	_frame_spin.editable = not single
	(_ids["frame_prev"] as Button).disabled = single
	(_ids["frame_next"] as Button).disabled = single
	_frame_guard = false


func _sync_checks() -> void:
	var msgs: PackedStringArray = PackedStringArray()
	for code in RealCameraRecord.validate(_rec):
		if code == RealCameraRecord.MSG_CORNERS_PAST_MAX_THETA:
			msgs.append(I18n.t("A corner of the picture is past the lens's limit: lower the fish-eye or the curve terms."))
		elif code == RealCameraRecord.MSG_PRINCIPAL_OUTSIDE_IMAGE:
			msgs.append(I18n.t("The principal point is outside the picture."))
	if is_instance_valid(_rc) and _rc.refusal() == "needs_cube":
		msgs.append(I18n.t("This lens is wider than about 150°, which this render cannot draw yet."))
	_checks_lbl.text = "\n".join(msgs)
	_checks_lbl.visible = not msgs.is_empty()
	if msgs.is_empty():
		_shell.set_badge("")
	else:
		_shell.set_badge(I18n.f("{n} to fix", {"n": "%d" % msgs.size()}), "warn", "\n".join(msgs))
	var sub := str(_rec.get("name", ""))
	_shell.set_subtitle(sub + ("  •" if _dirty else ""))


func _set_status(text: String) -> void:
	if _status_lbl != null:
		_status_lbl.text = text


# ---------------------------------------------------------------------------
# Time
# ---------------------------------------------------------------------------

## Unix time of what is on screen.
func current_unix() -> float:
	if _source_kind() == "live" and _live_chk.button_pressed:
		return RealCamTime.live_unix(_rec)
	return RealCamTime.frame_unix(_rec, _frame, _clock_obj)


## Put the world's clock at the frame's moment and write the readout.
func _sync_time() -> void:
	var t := current_unix()
	if is_nan(t) or _clock_obj == null:
		_time_lbl.text = I18n.t("The time of this frame is unknown: set the clock offset, or tick \"Camera clock is local time\" off.")
		return
	var abs_h := RealCamTime.site_abs(_clock_obj, t)
	if is_nan(abs_h):
		return
	if not is_nan(_last_abs) and absf(abs_h - _last_abs) < 1.0e-9 and not _time_lbl.text.is_empty():
		return
	_last_abs = abs_h
	if _main != null and _main.has_method("set_absolute_hours"):
		_main.call("set_absolute_hours", abs_h)
	var lines: Array = []
	lines.append(I18n.f("UTC {t}", {"t": Time.get_datetime_string_from_unix_time(int(floor(t)), true)}))
	lines.append(I18n.f("Site time {t}", {"t": SiteTime.format_abs(_clock_obj, abs_h)}))
	var sun: Vector3 = _clock_obj.call("get_sun_direction")
	var alt := rad_to_deg(asin(clampf(sun.y, -1.0, 1.0)))
	var az := fposmod(rad_to_deg(atan2(sun.x, -sun.z)), 360.0)
	lines.append(I18n.f("Sun {alt}° up, bearing {az}°", {"alt": LocaleFormat.decimal(alt, 1), "az": LocaleFormat.decimal(az, 1)}))
	var lat := float(_main.get("latitude")) if _main != null else 0.0
	var lon := float(_main.get("longitude")) if _main != null else 0.0
	lines.append(SitePrivacy.coords(lat, lon))
	_time_lbl.text = "\n".join(PackedStringArray(lines))


func frame() -> int:
	return _frame


## Go to frame `n` (clamped).
func set_frame(n: int) -> void:
	if _released:
		return
	var m := clampi(n, 0, maxi(_frame_count() - 1, 0))
	if m == _frame and _real_img != null:
		return
	_frame = m
	_sync_frame_widgets()
	_sync_time()
	if is_instance_valid(_rc) and RealCamExposure.enabled(_rec):
		_rc.set_record(_render_rec())
	if _source_kind() == "video":
		_want_video_frame()
	_exp_request()


func step_frame(d: int) -> void:
	set_frame(_frame + d)


func _on_frame_slider(v: float) -> void:
	if not _frame_guard:
		set_frame(int(v))


func _on_frame_spin(v: float) -> void:
	if not _frame_guard:
		set_frame(int(v))


# ---------------------------------------------------------------------------
# Sources
# ---------------------------------------------------------------------------

func set_source_kind(kind: String) -> void:
	if _released or not RealCameraRecord.SOURCES.has(kind) or kind == _source_kind():
		_sync_fields()
		return
	_edit_path(["time", "source"], kind, "source")
	_frame = 0
	_reload_source()
	_apply()


func _on_browse() -> void:
	if _file_dialog == null:
		_file_dialog = FileDialog.new()
		_file_dialog.name = "file_dialog"
		_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_file_dialog.use_native_dialog = true
		_file_dialog.filters = FILE_FILTERS
		_file_dialog.file_selected.connect(func(p: String) -> void: set_source_path(p))
		add_child(_file_dialog)
	_file_dialog.popup_centered_ratio(0.6)


## Where this camera's picture or video is on THIS computer (kept in
## user://realcam_sources.cfg, never in the world). Loads it.
func set_source_path(path: String) -> void:
	var p := path.strip_edges().replace("\\", "/")
	if _released or p.is_empty():
		return
	# A FOLDER of f_<n>.png is the frame cache's test seam (no ffmpeg); a file is the normal way.
	var as_folder := RealCamFrameCache.is_png_folder(p)
	if not FileAccess.file_exists(p) and not as_folder:
		_source_status.text = I18n.t("That file was not found.")
		return
	var id := str(_rec.get("id", ""))
	RealCameraStore.set_source_path(id, p)
	var sig := RealCamFrameCache.folder_signature(p) if as_folder else RealCamFrameCache.file_signature(p)
	var r := _rec.duplicate(true)
	var tm: Dictionary = r["time"]
	var fresh := str(tm.get("file_sig", "")) != str(sig["sig"])
	tm["file_name"] = p.get_file()
	tm["file_size"] = int(sig["size"])
	tm["file_sig"] = str(sig["sig"])
	_commit(r, "source_file")
	_frame = 0
	_reload_source(fresh)
	_apply()


func _show_path_text(path: String) -> void:
	if SitePrivacy.redact:
		_file_edit.text = path.get_file()
	else:
		_file_edit.text = path


## Make the source of `_rec` show: load the photo, open the video, or start the feed.
func _reload_source(fresh: bool = false) -> void:
	_stop_live()
	_real_img = null
	_real_tex = null
	_video_sig = ""
	_loaded_kind = _source_kind()
	var path := RealCameraStore.source_path(str(_rec.get("id", "")))
	_show_path_text(path)
	_source_status.text = ""
	match _loaded_kind:
		"photo":
			_load_photo(path, fresh)
		"video":
			_start_video(path)
		"live":
			_start_live()
	if _view != null:
		_view.set_textures(_real_tex, _sim_tex)
	_sync_frame_widgets()


func _load_photo(path: String, fresh: bool) -> void:
	if path.is_empty() or not FileAccess.file_exists(path):
		_source_status.text = I18n.t("Pick the photo: Browse, or type its path and press Enter.") if path.is_empty() \
			else I18n.t("The photo is not at the saved place on this computer: pick it again.")
		return
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		_source_status.text = I18n.t("That picture could not be read.")
		return
	var ext := path.get_extension().to_lower()
	if fresh and (ext == "jpg" or ext == "jpeg"):
		_apply_exif(JpegExif.read(FileAccess.get_file_as_bytes(path)), img)
	elif fresh:
		_adopt_size(img.get_width(), img.get_height())
	_set_real_image(img)
	_source_status.text = I18n.f("{w} × {h} px", {"w": "%d" % img.get_width(), "h": "%d" % img.get_height()})


## A new JPEG: its size, its time and (when the lens is still the default) its focal length.
func _apply_exif(exif: Dictionary, img: Image) -> void:
	var r := with_image_size(_rec, img.get_width(), img.get_height())
	var tm: Dictionary = r["time"]
	tm["source"] = "photo"
	tm["frame_count"] = 1
	var lens: Dictionary = r["lens"]
	if bool(exif.get("ok", false)):
		var probe := r.duplicate(true)
		(probe["time"] as Dictionary)["clock_offset_s"] = 0.0
		var t := RealCamTime.photo_unix(exif, probe, _clock_obj)
		if is_finite(t):
			tm["start_utc_unix"] = t
			tm["start_is_local"] = false
		var fpx := JpegExif.f_px_guess(float(exif.get("focal_35mm", 0)), float(img.get_width()), float(img.get_height()))
		if fpx > 0.0 and absf(float(lens["f_px"]) - 1000.0 * float(img.get_width()) / 1920.0) < 1.0:
			lens["f_px"] = fpx
		if int(exif.get("orientation", 1)) > 1:
			_source_status.text = I18n.t("This photo is rotated by its EXIF orientation, which is not applied.")
	_commit(r, "")


func _adopt_size(w: int, h: int) -> void:
	_commit(with_image_size(_rec, w, h), "")


## Show `img` as the real frame (downscaled once when it is huge).
func _set_real_image(img: Image) -> void:
	var big := maxi(img.get_width(), img.get_height())
	var show := img
	if big > REAL_MAX_SIDE:
		show = img.duplicate() as Image
		var s := float(REAL_MAX_SIDE) / float(big)
		show.resize(maxi(int(round(img.get_width() * s)), 1), maxi(int(round(img.get_height() * s)), 1), Image.INTERPOLATE_BILINEAR)
	if show.get_format() != Image.FORMAT_RGB8 and show.get_format() != Image.FORMAT_RGBA8:
		show.convert(Image.FORMAT_RGBA8)
	if not show.has_mipmaps():
		show.generate_mipmaps()
	_real_img = show
	_real_tex = ImageTexture.create_from_image(show)
	_view.set_textures(_real_tex, _sim_tex)
	_exp_request()
	_sky = {}  # the skyline of the old frame
	if _sky_preview_on:
		set_skyline_preview(true)
	else:
		_sync_skyline_ui()


# -- Video ------------------------------------------------------------------------------

func _start_video(path: String) -> void:
	var as_folder := RealCamFrameCache.is_png_folder(path)
	if path.is_empty() or not (FileAccess.file_exists(path) or as_folder):
		_source_status.text = I18n.t("Pick the video: Browse, or type its path and press Enter.") if path.is_empty() \
			else I18n.t("The video is not at the saved place on this computer: pick it again.")
		return
	if _cache == null:
		_cache = RealCamFrameCache.new()
		_cache.probe_finished.connect(_on_probe_finished)
	_video_sig = str((_rec["time"] as Dictionary).get("file_sig", ""))
	if _video_sig.is_empty():
		_video_sig = str((RealCamFrameCache.folder_signature(path) if as_folder else RealCamFrameCache.file_signature(path))["sig"])
	var tm: Dictionary = _rec["time"]
	if int(tm.get("frame_count", 1)) <= 1 or str(tm.get("file_name", "")).is_empty():
		_source_status.text = I18n.t("Reading the video…")
		_cache.probe(path)
	else:
		_want_video_frame()


func _on_probe_finished(res: Dictionary) -> void:
	if _released:
		return
	if not bool(res.get("ok", false)):
		_source_status.text = I18n.t("The video could not be read (ffmpeg is needed: put it on the PATH).") if not _cache.has_ffmpeg() \
			else I18n.t("The video could not be read.")
		return
	var r := with_image_size(_rec, int(res["w"]), int(res["h"]))
	var tm: Dictionary = r["time"]
	tm["source"] = "video"
	tm["fps"] = clampf(float(res["fps"]), 0.1, 1000.0)
	tm["frame_count"] = maxi(int(res["frame_count"]), 1)
	var ct := float(res["creation_time_unix"])
	if is_finite(ct) and float(tm.get("start_utc_unix", 0.0)) == 0.0:
		tm["start_utc_unix"] = ct
	_commit(r, "")
	_source_status.text = I18n.f("{w} × {h} px, {n} frames at {fps} per second", {
		"w": "%d" % int(res["w"]), "h": "%d" % int(res["h"]), "n": "%d" % int(res["frame_count"]),
		"fps": LocaleFormat.decimal(float(res["fps"]), 2)})
	_want_video_frame()


func _want_video_frame() -> void:
	if _cache == null or _video_sig.is_empty():
		return
	var path := RealCameraStore.source_path(str(_rec.get("id", "")))
	var fps := float((_rec["time"] as Dictionary).get("fps", 25.0))
	var img := _cache.cached_of(_video_sig, _frame)
	if img != null:
		_set_real_image(img)
	else:
		_cache.request(path, _video_sig, _frame, fps, 0)
	_cache.prefetch(path, _video_sig, _frame, fps, _frame_count())


# -- Live ---------------------------------------------------------------------------------

func _start_live() -> void:
	_live_bus = DisplayFeedBus.find()
	if _live_bus == null:
		_source_status.text = I18n.t("No camera feed is available here.")
		return
	_live_bus.acquire({"kind": "webcam", "id": ""}, LIVE_CID)
	_live_bus.set_demand(LIVE_CID, DisplayFeed.NATIVE_HZ)
	_live_on = true
	_live_t = 0.0
	_poll_live_texture()


func _stop_live() -> void:
	if _live_on and _live_bus != null and is_instance_valid(_live_bus):
		_live_bus.release(LIVE_CID)
	_live_on = false
	_live_bus = null


func _poll_live_texture() -> void:
	if not _live_on or _live_bus == null:
		return
	var tex := _live_bus.texture_of(LIVE_CID)
	if DisplayFeedBus.is_no_signal(tex):
		_source_status.text = I18n.t("No camera found (plug one in, or start the OBS virtual camera).")
		tex = null
	elif tex != null:
		var sz := tex.get_size()
		_source_status.text = I18n.f("{w} × {h} px, live", {"w": "%d" % int(sz.x), "h": "%d" % int(sz.y)})
		var img: Dictionary = _rec.get("image", {})
		if sz.x >= 16.0 and (int(sz.x) != int(img.get("w", 0)) or int(sz.y) != int(img.get("h", 0))):
			_commit(with_image_size(_rec, int(sz.x), int(sz.y)), "")
	if tex != _real_tex:
		_real_tex = tex
		_view.set_textures(_real_tex, _sim_tex)


# -- The per-frame pump ----------------------------------------------------------------

func _process(delta: float) -> void:
	if _released:
		return
	if _density_restore_t > 0.0:
		_density_restore_t -= delta
		if _density_restore_t <= 0.0:
			_density_restore_t = -1.0
			_set_density(1.0)
	if _cache != null:
		for r in _cache.poll():
			var rd: Dictionary = r
			_sun_take(rd)  # a frame the sun scan asked for (it may be the one on screen too)
			if int(rd["n"]) != _frame or str(rd["sig"]) != _video_sig:
				continue
			if rd["image"] is Image:
				_set_real_image(rd["image"] as Image)
			else:
				_source_status.text = I18n.f("Frame {n} could not be read.", {"n": "%d" % _frame}) if _cache.has_ffmpeg() \
					else I18n.t("ffmpeg was not found: video frames need it (put ffmpeg on the PATH).")
	if _live_on:
		_live_t += delta
		_poll_live_texture()
		if _live_t >= LIVE_TICK_S:
			_live_t = 0.0
			if _live_chk.button_pressed:
				_sync_time()
	_poll_exposure()
	_sun_poll(delta)


func _set_density(d: float) -> void:
	_density = d
	if is_instance_valid(_rc):
		_rc.set_density(d)


# ---------------------------------------------------------------------------
# Exposure
# ---------------------------------------------------------------------------

## "Match exposure to the frame": wait for the sim to draw, then read both pictures.
func _exp_request() -> void:
	if _released:
		return
	if RealCamExposure.enabled(_rec) and _real_img != null and _source_kind() != "live":
		_exp_wait = EXP_SETTLE_FRAMES
		_exp_passes = EXP_PASSES
	else:
		_exp_wait = 0


func _poll_exposure() -> void:
	if _exp_wait <= 0:
		return
	_exp_wait -= 1
	if _exp_wait > 0 or not _drag.is_empty():
		if not _drag.is_empty():
			_exp_wait = EXP_SETTLE_FRAMES
		return
	if not is_instance_valid(_rc) or _real_img == null or DisplayServer.get_name() == "headless":
		return
	var tex := _rc.texture()
	var sim: Image = tex.get_image() if tex != null else null
	if sim == null or sim.is_empty():
		return
	var delta_ev := RealCamExposure.match_ev(_real_img, sim)
	var now := RealCamExposure.ev_for_frame(_rec, _frame)
	RealCamExposure.set_frame_ev(_rec, _frame, now + delta_ev)
	_dirty = true
	_exp_passes -= 1
	_rc.set_record(_render_rec())
	if absf(delta_ev) > EXP_EPS and _exp_passes > 0:
		_exp_wait = EXP_SETTLE_FRAMES


## The EV the table holds for the frame on screen (the check reads it).
func frame_ev() -> float:
	return RealCamExposure.ev_for_frame(_rec, _frame)


# ---------------------------------------------------------------------------
# The pointer on the picture
# ---------------------------------------------------------------------------

func _lens_now() -> CameraLens:
	return RealCameraRecord.lens_of(_rec)


func _on_drag_begun(kind: String, _img: Vector2) -> void:
	if _released:
		return
	_checkpoint("")
	_drag = {"kind": kind, "rec0": _rec.duplicate(true), "lens0": _lens_now()}
	_density_restore_t = -1.0
	_set_density(DRAG_DENSITY)


func _on_drag_moved(kind: String, start: Vector2, cur: Vector2) -> void:
	if _drag.is_empty() or str(_drag["kind"]) != kind:
		return
	var r0: Dictionary = _drag["rec0"]
	var r := r0.duplicate(true)
	var pose: Dictionary = r["pose"]
	var lens: Dictionary = r["lens"]
	match kind:
		"aim":
			var lens0: CameraLens = _drag["lens0"]
			var hp := RealCamDrag.aim_to_keep(lens0, lens0, float(pose["heading_deg"]), float(pose["pitch_deg"]),
				float(pose["roll_deg"]), start, cur)
			pose["heading_deg"] = hp[0]
			pose["pitch_deg"] = hp[1]
		"roll":
			pose["roll_deg"] = float(pose["roll_deg"]) + RealCamDrag.roll_delta_deg(
				Vector2(float(lens["cx"]), float(lens["cy"])), start, cur)
		"principal":
			lens["cx"] = float(lens["cx"]) + (cur.x - start.x)
			lens["cy"] = float(lens["cy"]) + (cur.y - start.y)
	_set_rec(r)


func _on_drag_ended(_kind: String) -> void:
	_drag = {}
	_density_restore_t = DRAG_RESTORE_S


## A wheel notch: the lens zooms about the cursor (the pixel under it holds still).
func _on_wheel(notches: float, img: Vector2) -> void:
	if _released or _picking:
		return
	var lens0 := _lens_now()
	var r := _rec.duplicate(true)
	var lens: Dictionary = r["lens"]
	var pose: Dictionary = r["pose"]
	lens["f_px"] = RealCamDrag.wheel_f(float(lens["f_px"]), notches)
	var lens1 := RealCameraRecord.lens_of(r)
	var hp := RealCamDrag.aim_to_keep(lens0, lens1, float(pose["heading_deg"]), float(pose["pitch_deg"]),
		float(pose["roll_deg"]), img, img)
	pose["heading_deg"] = hp[0]
	pose["pitch_deg"] = hp[1]
	_commit(r, "wheel")
	_density_restore_t = DRAG_RESTORE_S
	_set_density(DRAG_DENSITY)


func set_blend_mode(i: int) -> void:
	if _view == null:
		return
	_view.set_mode(i)
	var m: String = RealCamOverlayView.MODES[clampi(i, 0, RealCamOverlayView.MODES.size() - 1)]
	if _chips.has(m):
		(_chips[m] as Button).set_pressed_no_signal(true)


# ---------------------------------------------------------------------------
# Match: clicked pairs, horizon points, shadows and the solve (slice 4)
# ---------------------------------------------------------------------------

const TOOL_KINDS := ["pair", "horizon", "shadow"]
const SOLVE_KEYS := {"pair": "pairs", "horizon": "horizon", "shadow": "shadows"}
const ID_PREFIX := {"pair": "p", "horizon": "h", "shadow": "s"}


func _build_match(box: Control) -> void:
	box.add_child(SectionHeader.make(I18n.t("Match"), "target"))
	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(chips)
	var labels := {"pair": I18n.t("Pair"), "horizon": I18n.t("Horizon"), "shadow": I18n.t("Shadow")}
	var tips := {
		"pair": I18n.t("Click a point in the picture, then the same point in the render"),
		"horizon": I18n.t("Click points on the sea or lake horizon in the picture"),
		"shadow": I18n.t("Click the foot of an upright thing, then the tip of its shadow")}
	for kind in TOOL_KINDS:
		var b := _btn(str(labels[kind]), func() -> void: set_tool("" if _tool == kind else kind), "tool_" + kind, str(tips[kind]))
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chips.add_child(b)
		_tool_chips[kind] = b
	_water_spin = _spin(-1.0e4, 1.0e5, 0.01, "water_level", func(v: float) -> void: _edit_path(["solve", "water_level_y"], v, "water_level"))
	_water_spin.tooltip_text = I18n.t("The water's height in the world, for the horizon's dip (filled from the coast or lake when there is one)")
	_lrow(box, I18n.t("Water level"), _water_spin, " m")
	_items_box = VBoxContainer.new()
	_items_box.name = "match_items"
	_ids["match_items"] = _items_box
	_items_box.add_theme_constant_override("separation", 0)
	box.add_child(_items_box)

	_focal_chk = _flag_check(I18n.t("Solve focal"), "solve_focal", "focal", I18n.t("Solve the focal length too"))
	box.add_child(_focal_chk)
	_curve_opt = OptionButton.new()
	_curve_opt.name = "solve_curve"
	_ids["solve_curve"] = _curve_opt
	_curve_opt.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	for pair in [["off", I18n.t("Off")], ["F", I18n.t("Amount")], ["k12", I18n.t("k1 + k2")]]:
		_curve_opt.add_item(str(pair[1]))
		_curve_opt.set_item_metadata(_curve_opt.item_count - 1, pair[0])
	_curve_opt.item_selected.connect(func(i: int) -> void: _edit_path(["solve", "flags", "curve"], str(_curve_opt.get_item_metadata(i)), "flag_curve"))
	_lrow(box, I18n.t("Fish-eye curve"), _curve_opt)
	_principal_chk = _flag_check(I18n.t("Principal point"), "solve_principal", "principal", I18n.t("Solve where the lens axis meets the picture"))
	box.add_child(_principal_chk)
	_position_chk = _flag_check(I18n.t("Position"), "solve_position", "position", I18n.t("Solve where the camera stands"))
	box.add_child(_position_chk)
	_plan_lbl = _small_label("")
	_plan_lbl.name = "solve_plan"
	_ids["solve_plan"] = _plan_lbl
	_plan_lbl.add_theme_color_override("font_color", UITheme.C_WARN)
	box.add_child(_plan_lbl)

	var sr := HBoxContainer.new()
	sr.add_theme_constant_override("separation", UITheme.SPACE_SM)
	box.add_child(sr)
	var sb := _btn(I18n.t("Solve"), func() -> void: solve_now(), "solve", I18n.t("Fit the camera to the clicked points"))
	sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sr.add_child(sb)
	var ax := CheckBox.new()
	ax.text = I18n.t("Arrows ×10")
	ax.name = "arrows_x10"
	_ids["arrows_x10"] = ax
	ax.tooltip_text = I18n.t("Draw the leftover errors ten times longer")
	ax.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	ax.toggled.connect(func(on: bool) -> void: _view.set_arrows_x10(on))
	sr.add_child(ax)
	_result_lbl = _small_label("")
	_result_lbl.name = "solve_result"
	_ids["solve_result"] = _result_lbl
	box.add_child(_result_lbl)
	var rr := HBoxContainer.new()
	rr.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(rr)
	var drop := _btn(I18n.t("Drop outliers and solve again"), drop_outliers_and_solve, "solve_drop",
		I18n.t("Switch the red items off and solve again"))
	drop.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rr.add_child(drop)
	rr.add_child(_btn(I18n.t("Accept"), accept_solve, "solve_accept", I18n.t("Keep the solved camera (one undo step)")))
	rr.add_child(_btn(I18n.t("Discard"), discard_solve, "solve_discard", I18n.t("Forget this solve")))
	_build_sun(box)
	_build_skyline(box)


## The far-skyline refinement block (slice 6), under the result buttons.
func _build_skyline(box: Control) -> void:
	box.add_child(HSeparator.new())
	var sr := HBoxContainer.new()
	sr.add_theme_constant_override("separation", UITheme.SPACE_SM)
	box.add_child(sr)
	_sky_btn = _btn(I18n.t("Refine on skyline"), func() -> void: refine_skyline(), "skyline_refine",
		I18n.t("Nudge the rotation and the lens so the far mountains' outline in the render lies on the picture's"))
	_sky_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sr.add_child(_sky_btn)
	_sky_preview_chk = CheckBox.new()
	_sky_preview_chk.text = I18n.t("Mask preview")
	_sky_preview_chk.name = "skyline_mask_preview"
	_ids["skyline_mask_preview"] = _sky_preview_chk
	_sky_preview_chk.tooltip_text = I18n.t("Tint the picture's sky, mark its skyline (orange) and the render's far skyline (blue)")
	_sky_preview_chk.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_sky_preview_chk.toggled.connect(func(on: bool) -> void: set_skyline_preview(on))
	sr.add_child(_sky_preview_chk)
	_sky_lbl = _small_label("")
	_sky_lbl.name = "skyline_status"
	_ids["skyline_status"] = _sky_lbl
	box.add_child(_sky_lbl)


func _flag_check(text: String, id: String, flag: String, tip: String) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.name = id
	_ids[id] = c
	c.tooltip_text = tip
	c.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	c.toggled.connect(func(on: bool) -> void: _edit_path(["solve", "flags", flag], on, "flag_" + flag))
	return c


func _solve_block() -> Dictionary:
	return _rec.get("solve", {}) if _rec.get("solve") is Dictionary else {}


## Start (or stop with "") a click tool. A half item is dropped.
func set_tool(kind: String) -> void:
	_cancel_pending()
	_tool = kind if kind in TOOL_KINDS else ""
	if _view != null:
		_view.set_tool(_tool)
	for k in _tool_chips.keys():
		(_tool_chips[k] as Button).set_pressed_no_signal(k == _tool)
	match _tool:
		"pair":
			_shell.set_mode(I18n.t("Click a point in the picture · Esc stops"))
		"horizon":
			_shell.set_mode(I18n.t("Click on the horizon in the picture · Esc stops"))
		"shadow":
			_shell.set_mode(I18n.t("Click the foot of an upright thing · Esc stops"))
		_:
			_shell.set_mode("")


func tool() -> String:
	return _tool


func pending() -> Dictionary:
	return _pending


func _cancel_pending() -> void:
	_pending = {}
	if _view != null:
		_view.set_sim_only(false)
	_sync_solve_marks()


func _on_tool_clicked(img: Vector2) -> void:
	if _released or _picking:
		return
	var w := float((_rec["image"] as Dictionary)["w"])
	var h := float((_rec["image"] as Dictionary)["h"])
	if img.x < -0.5 or img.y < -0.5 or img.x > w - 0.5 or img.y > h - 0.5:
		_set_status(I18n.t("Click inside the picture."))
		return
	match _tool:
		"pair":
			if _pending.is_empty():
				_pending = {"kind": "pair", "u": img}
				_view.set_sim_only(true)
				_shell.set_mode(I18n.t("Now click the same point in the render · Esc cancels"))
				_sync_solve_marks()
				return
			var hit := _world_pick_at(img)
			if not bool(hit.get("ok", false)):
				_set_status(I18n.t("Nothing there in the render: click the ground, a roof or a structure."))
				return
			var u: Vector2 = _pending["u"]
			var x: Array = hit["X"]
			_add_item("pair", {"u": [u.x, u.y], "X": [float(x[0]), float(x[1]), float(x[2])],
				"hit": str(hit.get("hit", "")), "frame": _frame, "on": true})
			_cancel_pending()
			set_tool("pair")
			_set_status(I18n.f("Pair added on the {hit}.", {"hit": str(hit.get("hit", "ground"))}))
		"horizon":
			_add_item("horizon", {"u": [img.x, img.y], "frame": _frame, "on": true})
		"shadow":
			if _pending.is_empty():
				var g := _world_pick_at(img)
				if not bool(g.get("ok", false)):
					_set_status(I18n.t("The render shows no ground there: click the foot where the ground is."))
					return
				_pending = {"kind": "shadow", "base": img, "ground_y": float((g["X"] as Array)[1])}
				_shell.set_mode(I18n.t("Now click the tip of its shadow · Esc cancels"))
				_sync_solve_marks()
				return
			var b: Vector2 = _pending["base"]
			_add_item("shadow", {"base": [b.x, b.y], "tip": [img.x, img.y], "ground_y": float(_pending["ground_y"]),
				"frame": _frame, "unix": current_unix(), "on": true})
			_cancel_pending()
			set_tool("shadow")


## The world point under a picture pixel, through the record's own camera.
func _world_pick_at(img: Vector2) -> Dictionary:
	var ray := _lens_now().unproject(img.x, img.y)
	if ray[3] < 0.5:
		return {"ok": false}
	var xf := RealCamRenderer.xform_of(_rec)
	var dir := (xf.basis * Vector3(ray[0], ray[1], ray[2])).normalized()
	return RealCamWorldPick.pick(_main, xf.origin, dir)


func _next_id(kind: String) -> String:
	var prefix: String = ID_PREFIX[kind]
	var top := 0
	for it in _solve_block().get(SOLVE_KEYS[kind], []):
		var id := str((it as Dictionary).get("id", ""))
		if id.begins_with(prefix) and id.substr(prefix.length()).is_valid_int():
			top = maxi(top, int(id.substr(prefix.length())))
	return "%s%d" % [prefix, top + 1]


func _add_item(kind: String, item: Dictionary) -> void:
	item["id"] = _next_id(kind)
	var r := _rec.duplicate(true)
	((r["solve"] as Dictionary)[SOLVE_KEYS[kind]] as Array).append(item)
	_commit(r, "")


func set_item_on(key: String, i: int, on: bool) -> void:
	var r := _rec.duplicate(true)
	var list: Array = (r["solve"] as Dictionary)[key]
	if i < 0 or i >= list.size():
		return
	(list[i] as Dictionary)["on"] = on
	_commit(r, "")


func delete_item(key: String, i: int) -> void:
	var r := _rec.duplicate(true)
	var list: Array = (r["solve"] as Dictionary)[key]
	if i < 0 or i >= list.size():
		return
	list.remove_at(i)
	_commit(r, "")


## The coast's or lake's water height in site metres, NAN without one.
func _world_water_level() -> float:
	if _loader == null or not is_instance_valid(_loader):
		return NAN
	var centre := float(_loader.get("_built_center_elev")) if _loader.get("_built_center_elev") != null else 0.0
	var coast: Object = _loader.get("_coast")
	if coast != null and is_instance_valid(coast) and coast.has_method("level_now"):
		var lv := float(coast.call("level_now"))
		if is_finite(lv):
			return lv - centre
	var shore: Object = _loader.get("_shoreline")
	if shore != null and is_instance_valid(shore) and shore.has_method("drawn_level_m"):
		var ls := float(shore.call("drawn_level_m"))
		if is_finite(ls):
			return ls - centre
	return NAN


func _prefill_water_level() -> void:
	var s: Variant = _rec.get("solve")
	if not (s is Dictionary) or (s as Dictionary).has("water_level_y"):
		return
	var wl := _world_water_level()
	if is_finite(wl):
		(s as Dictionary)["water_level_y"] = wl


## The world's facts for the solver: the sun's bearing at each shadow's frame, the water level.
func solve_facts() -> Dictionary:
	var sun := {}
	var lat := float(_main.get("latitude")) if _main != null else 0.0
	var lon := float(_main.get("longitude")) if _main != null else 0.0
	for sh in _solve_block().get("shadows", []):
		var d: Dictionary = sh
		var fr := int(d.get("frame", 0))
		if sun.has(fr):
			continue
		var t := float(d.get("unix", NAN)) if _source_kind() == "live" else RealCamTime.frame_unix(_rec, fr, _clock_obj)
		if is_nan(t):
			continue
		var pos := SolarPosition.get_position(lat, lon, t / 86400.0 + 2440587.5)
		sun[fr] = float(pos.get("azimuth_deg", NAN))
	var wl: float = float(_solve_block().get("water_level_y", NAN))
	# lat / lon: the site's, for the sun and moon items (never stored in the record).
	return {"sun_az_by_frame": sun, "water_level_y": wl, "lat": lat, "lon": lon}


func solve_items() -> Dictionary:
	return RealCamSolver.items_of(_rec, solve_facts())


## Solve and show the result (the record is not changed until Accept).
func solve_now() -> Dictionary:
	if _released:
		return {}
	_cancel_pending()
	var res := RealCamSolver.solve(_rec, solve_items(), {"huber_px": 2.0})
	_result = res
	_view.set_residuals(res.get("residuals", []) if bool(res.get("ok", false)) else [])
	_sync_result()
	return res


func last_result() -> Dictionary:
	return _result


## Keep the solved camera: pose, lens and solve.last in one undo step.
func accept_solve() -> void:
	if _released or not bool(_result.get("ok", false)):
		return
	var out: Dictionary = _result["rec_out"]
	var r := _rec.duplicate(true)
	r["pose"] = (out["pose"] as Dictionary).duplicate(true)
	r["lens"] = (out["lens"] as Dictionary).duplicate(true)
	if (_result.get("active", []) as Array).has("clock_offset_s"):
		# The body items carry t WITHOUT the offset, so they still agree with the new one.
		(r["time"] as Dictionary)["clock_offset_s"] = float((out["time"] as Dictionary).get("clock_offset_s", 0.0))
	var last: Dictionary = ((out["solve"] as Dictionary)["last"] as Dictionary).duplicate(true)
	last["at"] = Time.get_datetime_string_from_system(true)
	(r["solve"] as Dictionary)["last"] = last
	_commit(r, "")
	_result["accepted"] = true
	_sync_result()
	_set_status(I18n.f("Solved camera kept: {rms} px.", {"rms": LocaleFormat.decimal(float(_result.get("rms_px", 0.0)), 2)}))


func discard_solve() -> void:
	_result = {}
	if _view != null:
		_view.set_residuals([])
	_sky_push_preview()
	_sync_result()


## Switch the outliers off (one undo step) and solve again.
func drop_outliers_and_solve() -> Dictionary:
	if _released or _result.is_empty():
		return {}
	var ids := {}
	for e in _result.get("residuals", []):
		if bool((e as Dictionary).get("outlier", false)):
			ids[str((e as Dictionary).get("id", ""))] = true
	if ids.is_empty():
		return solve_now()
	var r := _rec.duplicate(true)
	for key in ["pairs", "horizon", "shadows", "body"]:
		for it in ((r["solve"] as Dictionary).get(key, []) as Array):
			if ids.has(str((it as Dictionary).get("id", ""))):
				(it as Dictionary)["on"] = false
	_commit(r, "")
	return solve_now()


# ---------------------------------------------------------------------------
# Refine on skyline (slice 6)
# ---------------------------------------------------------------------------

## "" when "Refine on skyline" may run, else why not (in words).
func skyline_blocked() -> String:
	if _released:
		return I18n.t("The workspace is closed.")
	if _sky_busy:
		return I18n.t("Working on the skyline.")
	if _real_img == null:
		return I18n.t("Load the picture first: the skyline comes from it.")
	if DisplayServer.get_name() == "headless":
		return I18n.t("The skyline needs the render, which needs a window.")
	if _skyline_gate_ok():
		return ""
	return I18n.t("Solve the camera first (under 10 px), or accept a solved camera.")


## A pending solve under 10 px, or a record whose last solve was accepted under 10 px.
func _skyline_gate_ok() -> bool:
	if bool(_result.get("ok", false)) and not bool(_result.get("accepted", false)) \
			and float(_result.get("rms_px", 99.0)) < RealCamSolver.DID_NOT_FIT_PX:
		return true
	var last: Variant = _solve_block().get("last")
	if last is Dictionary:
		return str((last as Dictionary).get("at", "")) != "" and float((last as Dictionary).get("n", 0)) > 0.0 \
			and float((last as Dictionary).get("rms_px", 99.0)) < RealCamSolver.DID_NOT_FIT_PX
	return false


func _sync_skyline_ui() -> void:
	if _sky_btn == null:
		return
	var why := skyline_blocked()
	_sky_btn.disabled = why != ""
	_sky_btn.tooltip_text = why if why != "" else I18n.t("Nudge the rotation and the lens so the far mountains' outline in the render lies on the picture's")


func _sky_set_status(text: String) -> void:
	if _sky_lbl != null:
		_sky_lbl.text = text
		_sky_lbl.visible = not text.is_empty()


## Run `job` (a Callable returning a Dictionary, on plain data only) on a worker
## thread and wait for it WITHOUT blocking the frame; the scene tree is not touched
## by the job, the caller applies the answer on the main thread.
func _sky_work(job: Callable) -> Dictionary:
	var box := {}
	var id := WorkerThreadPool.add_task(func() -> void: box["out"] = job.call(), false, "realcam skyline")
	while not WorkerThreadPool.is_task_completed(id):
		var tree := get_tree()
		if tree == null:
			break
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(id)
	return box.get("out", {}) as Dictionary


## The real frame's mask, edge and pyramid, cached against the frame (worker).
func _sky_prepare() -> Dictionary:
	var img_w := int((_rec.get("image", {}) as Dictionary).get("w", 1920))
	var frame_img := _real_img
	if frame_img == null:
		return {}
	var sig := "%d:%d" % [frame_img.get_instance_id(), img_w]
	if str(_sky.get("sig", "")) == sig and _sky.has("pyramid"):
		return _sky
	var frames: Array = [frame_img]
	var prep := await _sky_work(func() -> Dictionary: return RealCamSkyline.prepare_real(frames, img_w, {}))
	if prep.is_empty() or _released:
		return {}
	_sky = {"sig": sig, "mask": prep["mask"], "edge_pts": prep["edge_pts"], "pyramid": prep["pyramid"], "img_w": img_w,
		"mask_tex": ImageTexture.create_from_image(prep["mask"] as Image)}
	return _sky


## The sim drawn twice at `rec`'s pose, far = the record's far plane and far =
## RealCamSkyline.FAR_SPLIT_M, both through RealCamRenderer's "mask" mode, at SKY_MASK_W wide.
## {all, near, lens} or {} (refused lens, no pixels).
func _sky_render_masks(rec: Dictionary) -> Dictionary:
	_sky_free_rc()
	var img: Dictionary = rec.get("image", {})
	var w := SKY_MASK_W
	var h := maxi(2, int(round(float(img.get("h", 1080)) * float(w) / maxf(float(img.get("w", 1920)), 1.0) * 0.5)) * 2)
	_sky_rc = RealCamRenderer.new()
	_sky_rc.name = "RealCamSkylineRenderer"
	add_child(_sky_rc)
	if not _sky_rc.setup(_root_vp, _base_cam, rec, Vector2i(w, h), {"mode": RealCamRenderer.MODE_MASK}):
		_sky_free_rc()
		return {}
	_sky_rc.set_pose(RealCamRenderer.xform_of(rec))
	var lens := _sky_rc.lens()
	var rc := _sky_rc
	var all: Image = await rc.render_mask(0.0)
	if _released or not is_instance_valid(rc):
		return {}
	var near: Image = await rc.render_mask(RealCamSkyline.FAR_SPLIT_M)
	_sky_free_rc()
	if all.is_empty() or near.is_empty():
		return {}
	return {"all": all, "near": near, "lens": lens}


func _sky_free_rc() -> void:
	if is_instance_valid(_sky_rc):
		_sky_rc.queue_free()
	_sky_rc = null


## Refine the rotation (and the lens, by the Solve flags) on the far skyline.
## Starts from the pending solve when there is one, else the record. Heavy work
## (the picture's mask, EDT and pyramid; the masks to directions; the solve) runs
## on WorkerThreadPool; both renders and every scene-tree touch stay on the main
## thread. When the rotation moves more than 2 degrees the sim is drawn again at
## the new pose (up to SKY_MAX_ROUNDS). The answer goes to the same result panel
## (Accept = one undo step, Discard). A coroutine: `await refine_skyline()`.
func refine_skyline() -> Dictionary:
	var why := skyline_blocked()
	if why != "":
		_sky_set_status(why)
		return {}
	_sky_busy = true
	_cancel_pending()
	_sync_skyline_ui()
	var start: Dictionary = (_result["rec_out"] as Dictionary) if bool(_result.get("ok", false)) and not bool(_result.get("accepted", false)) else _rec
	var cur := RealCameraRecord.from_dict(start)
	_sky_set_status(I18n.t("Reading the skyline of the picture…"))
	var prep := await _sky_prepare()
	if _released:
		return _sky_done({})
	if prep.is_empty():
		_sky_set_status(I18n.t("I could not find a sky in the picture."))
		return _sky_done({})
	var result: Dictionary = {}
	var sim_info: Dictionary = {}
	var rounds := 0
	for _round in SKY_MAX_ROUNDS:
		_sky_set_status(I18n.t("Drawing the render's far skyline…"))
		var masks := await _sky_render_masks(cur)
		if _released:
			return _sky_done({})
		if masks.is_empty():
			_sky_set_status(I18n.t("The render could not be drawn for the skyline."))
			break
		_sky_set_status(I18n.t("Fitting the skyline…"))
		var lens: CameraLens = masks["lens"]
		var xf := RealCamRenderer.xform_of(cur)
		var real_mask: Image = prep["mask"]
		var pyramid: Dictionary = prep["pyramid"]
		var rec_now := cur
		var out := await _sky_work(func() -> Dictionary:
			var ma := RealCamSkyline.sim_sky_mask(masks["all"] as Image)
			var mn := RealCamSkyline.sim_sky_mask(masks["near"] as Image)
			var sim := RealCamSkyline.sim_skyline_dirs(ma, mn, lens, xf, {"real_mask": real_mask})
			var res := RealCamSolver.solve_skyline(rec_now, {"dirs": sim["dirs"], "pyramid": pyramid}, {})
			return {"sim": sim, "res": res})
		if _released:
			return _sky_done({})
		if out.is_empty():
			break
		rounds += 1
		sim_info = out["sim"]
		result = out["res"]
		if not bool(result.get("ok", false)) or not bool(result.get("needs_rerender", false)):
			break
		cur = RealCameraRecord.from_dict(result["rec_out"])
	if not result.is_empty():
		result["rounds"] = rounds
		result["masked_out_frac"] = float(sim_info.get("masked_out_frac", 0.0))
		result["n_far"] = int(sim_info.get("n_far", 0))
		result["n_cols"] = int(sim_info.get("n_cols", 0))
		_sky["dirs"] = sim_info.get("dirs", PackedVector3Array())
		_sky["masked_out_frac"] = float(sim_info.get("masked_out_frac", 0.0))
		_sky["n_far"] = int(sim_info.get("n_far", 0))
		_sky["n_cols"] = int(sim_info.get("n_cols", 0))
		_result = result
		_view.set_residuals([])
		_sky_report(sim_info, result)
		_sync_result()
	return _sky_done(result)


func _sky_done(result: Dictionary) -> Dictionary:
	_sky_busy = false
	_sky_free_rc()
	if not _released:
		_sky_push_preview()
		_sync_skyline_ui()
	return result


## What the sim's far skyline gave and how much of the width the map does not reach.
func _sky_report(sim_info: Dictionary, result: Dictionary) -> void:
	var pct := LocaleFormat.decimal(float(sim_info.get("masked_out_frac", 0.0)) * 100.0, 0)
	var lines := PackedStringArray()
	if not bool(result.get("ok", false)):
		lines.append(_reason_text(str(result.get("message", ""))))
	else:
		lines.append(I18n.f("Far skyline: {n} directions from {cols} columns.", {"n": "%d" % int(result.get("n_dirs", 0)), "cols": "%d" % int(sim_info.get("n_cols", 0))}))
	if float(sim_info.get("masked_out_frac", 0.0)) > 0.0:
		lines.append(I18n.f("The map ends before the real skyline in {pct} % of the width.", {"pct": pct}))
	_sky_set_status("\n".join(lines))


## Show or hide the mask preview (the picture's sky tinted, its skyline and the
## render's far skyline marked).
func set_skyline_preview(on: bool) -> void:
	_sky_preview_on = on
	if _sky_preview_chk != null:
		_sky_preview_chk.set_pressed_no_signal(on)
	if not on:
		_sky_push_preview()
		return
	if _sky_busy or _real_img == null:
		_sky_push_preview()
		return
	_sky_busy = true
	_sync_skyline_ui()
	await _sky_prepare()
	_sky_done({})


func skyline_preview_on() -> bool:
	return _sky_preview_on


func skyline_state() -> Dictionary:
	return {"busy": _sky_busy, "have_mask": _sky.has("mask"), "masked_out_frac": float(_sky.get("masked_out_frac", 0.0)),
		"n_far": int(_sky.get("n_far", 0)), "n_dirs": (_sky.get("dirs", PackedVector3Array()) as PackedVector3Array).size(),
		"preview": _sky_preview_on, "blocked": skyline_blocked()}


func _sky_push_preview() -> void:
	if _view == null:
		return
	if not _sky_preview_on or not _sky.has("mask"):
		_view.set_skyline_preview({})
		return
	var img_w := float(_sky.get("img_w", 1920))
	var mask: Image = _sky["mask"]
	var s := img_w / float(maxi(mask.get_width(), 1))
	var real_edge := PackedVector2Array()
	for p in (_sky["edge_pts"] as PackedVector2Array):
		real_edge.append(Vector2((p.x + 0.5) * s - 0.5, (p.y + 0.5) * s - 0.5))
	var rec_pose: Dictionary = (_result["rec_out"] as Dictionary) if bool(_result.get("ok", false)) and str(_result.get("kind", "")) == "skyline" else _rec
	var sim_pts := PackedVector2Array()
	var dirs: PackedVector3Array = _sky.get("dirs", PackedVector3Array())
	if not dirs.is_empty():
		var st := RealCamSolver.state_of_record(RealCameraRecord.from_dict(rec_pose))
		var rot: PackedFloat64Array = st["R"]
		for d in dirs:
			var pc := RealCamLinalg.mat3_apply(rot, d.x, d.y, d.z)
			if pc[2] >= 0.0:
				continue
			var q := RealCamResiduals.project_cam(st["lens"] as CameraLens, pc[0], pc[1], pc[2])
			if q[2] > 0.5:
				sim_pts.append(Vector2(q[0], q[1]))
	_view.set_skyline_preview({"mask_tex": _sky["mask_tex"], "real_edge": real_edge, "sim_pts": sim_pts})


func _reason_text(code: String) -> String:
	match code:
		RealCamSolver.MSG_SKY_FEW:
			return I18n.t("Too little far skyline in the render to fit: the map may end before the real mountains.")
		RealCamSolver.MSG_SKY_NO_EDGE:
			return I18n.t("The picture has no skyline I can read (is there sky along its top?).")
		RealCamSolver.MSG_NOT_ENOUGH:
			return I18n.t("Click at least 3 pairs, or 2 points on the horizon.")
		RealCamSolver.MSG_FOCAL:
			return I18n.t("The focal length needs 4 pairs (or 3 and the horizon).")
		RealCamSolver.MSG_CURVE_F:
			return I18n.t("The fish-eye amount needs 5 pairs.")
		RealCamSolver.MSG_CURVE_K12:
			return I18n.t("k1 + k2 need 8 pairs, 2 of them near the picture's edge.")
		RealCamSolver.MSG_PRINCIPAL:
			return I18n.t("The principal point needs 10 pairs reaching 3 corners of the picture.")
		RealCamSolver.MSG_POSITION_FEW:
			return I18n.t("The position needs 6 pairs.")
		RealCamSolver.MSG_POSITION_FAR:
			return I18n.t("Every pair is far away: the position cannot be told apart from the aim.")
		RealCamSolver.MSG_CLOCK:
			return I18n.t("The clock offset needs the sun or moon track: scan the frames first.")
		RealCamSolver.MSG_CLOCK_SHORT:
			return I18n.t("The clock offset and the heading are confused by a short track: it needs the sun or moon over at least 4 hours.")
		RealCamSolver.MSG_DID_NOT_FIT:
			return I18n.t("This did not fit (over 10 px): check the clicks before you accept.")
		RealCamSolver.MSG_NO_PROGRESS:
			return I18n.t("The solve could not improve on where the camera is.")
	return code


func _why_text(code: String) -> String:
	match code:
		RealCamSolver.WHY_BEHIND:
			return I18n.t("behind the camera")
		RealCamSolver.WHY_PAST_LENS:
			return I18n.t("past the lens")
		RealCamSolver.WHY_NO_SUN:
			return I18n.t("no time for the sun")
		RealCamSolver.WHY_NO_GROUND:
			return I18n.t("misses the ground")
	return code


func _sync_solve_marks() -> void:
	if _view == null:
		return
	var s := _solve_block()
	var pairs: Array = []
	var hz: Array = []
	var sh: Array = []
	for it in s.get("pairs", []):
		var u: Array = (it as Dictionary).get("u", [])
		if u.size() >= 2 and bool((it as Dictionary).get("on", true)):
			pairs.append(Vector2(float(u[0]), float(u[1])))
	for it in s.get("horizon", []):
		var u2: Array = (it as Dictionary).get("u", [])
		if u2.size() >= 2 and bool((it as Dictionary).get("on", true)):
			hz.append(Vector2(float(u2[0]), float(u2[1])))
	for it in s.get("shadows", []):
		var b: Array = (it as Dictionary).get("base", [])
		var t: Array = (it as Dictionary).get("tip", [])
		if b.size() >= 2 and t.size() >= 2 and bool((it as Dictionary).get("on", true)):
			sh.append([Vector2(float(b[0]), float(b[1])), Vector2(float(t[0]), float(t[1]))])
	var pend: Array = []
	if _pending.has("u"):
		pend.append(_pending["u"])
	if _pending.has("base"):
		pend.append(_pending["base"])
	var det: Array = []
	var pre: Array = []
	_sun_predicted()
	for e in _sun_pred:
		det.append(Vector2(float(e["u"]), float(e["v"])))
		if is_finite(float(e["pu"])):
			pre.append(Vector2(float(e["pu"]), float(e["pv"])))
		else:
			pre.append(Vector2(NAN, NAN))
	_view.set_solve_marks({"pairs": pairs, "horizon": hz, "shadows": sh, "pending": pend,
		"body_detected": det, "body_predicted": pre})


func _sync_match() -> void:
	if _items_box == null:
		return
	var s := _solve_block()
	var flags: Dictionary = s.get("flags", {}) if s.get("flags") is Dictionary else {}
	_syncing = true
	_water_spin.set_value_no_signal(float(s.get("water_level_y", 0.0)))
	_focal_chk.set_pressed_no_signal(bool(flags.get("focal", true)))
	_principal_chk.set_pressed_no_signal(bool(flags.get("principal", false)))
	_position_chk.set_pressed_no_signal(bool(flags.get("position", false)))
	var curve := str(flags.get("curve", "off"))
	for i in _curve_opt.item_count:
		if str(_curve_opt.get_item_metadata(i)) == curve:
			_curve_opt.select(i)
	_syncing = false
	_sun_clock_chk.set_pressed_no_signal(bool(flags.get("clock_offset", false)))
	var sig := str([s.get("pairs", []), s.get("horizon", []), s.get("shadows", []), _result.get("residuals", []).size()])
	if sig != _match_sig:
		_match_sig = sig
		_rebuild_items()
	_sync_solve_marks()
	_plan = RealCamSolver.plan(_rec, solve_items())
	var reasons: Dictionary = _plan.get("reasons", {})
	var lines := PackedStringArray()
	for flag in reasons.keys():
		lines.append(_reason_text(str(reasons[flag])))
	var body_out: Array = []
	for e in _plan.get("excluded", []):
		if str((e as Dictionary).get("kind", "")) == RealCamResiduals.BODY:
			body_out.append(e)  # up to 120 of these: one line, below
			continue
		lines.append(I18n.f("{id} left out: {why}", {"id": str((e as Dictionary)["id"]), "why": _why_text(str((e as Dictionary)["why"]))}))
	if not body_out.is_empty():
		lines.append(I18n.f("{n} sun and moon points left out: {why}", {"n": "%d" % body_out.size(),
			"why": _why_text(str((body_out[0] as Dictionary)["why"]))}))
	if not bool(_plan.get("ok", false)):
		lines.append(_reason_text(str(_plan.get("message", ""))))
	_plan_lbl.text = "\n".join(lines)
	_plan_lbl.visible = not lines.is_empty()
	var ctl := {"focal": _focal_chk, "curve": _curve_opt, "principal": _principal_chk, "position": _position_chk,
		"clock_offset": _sun_clock_chk}
	for flag in ctl.keys():
		var c: Control = ctl[flag]
		c.modulate = Color(1, 1, 1, 0.55) if reasons.has(flag) else Color.WHITE
		c.tooltip_text = _reason_text(str(reasons[flag])) if reasons.has(flag) else ""
	var sb := _ids["solve"] as Button
	sb.disabled = not bool(_plan.get("ok", false))
	sb.tooltip_text = "" if not sb.disabled else _reason_text(str(_plan.get("message", "")))
	_sync_result()
	_sync_skyline_ui()
	_sun_sync_ui()


func _rebuild_items() -> void:
	for ch in _items_box.get_children():
		_items_box.remove_child(ch)
		ch.queue_free()
	var by_id := {}
	for e in _result.get("residuals", []):
		by_id[str((e as Dictionary).get("id", ""))] = e
	var s := _solve_block()
	var names := {"pairs": I18n.t("Pair"), "horizon": I18n.t("Horizon"), "shadows": I18n.t("Shadow")}
	for key in ["pairs", "horizon", "shadows"]:
		var list: Array = s.get(key, [])
		for i in list.size():
			var it: Dictionary = list[i]
			var id := str(it.get("id", ""))
			var row := HBoxContainer.new()
			row.name = "item_" + id
			row.add_theme_constant_override("separation", UITheme.SPACE_XS)
			var on := CheckBox.new()
			on.name = "on"
			on.button_pressed = bool(it.get("on", true))
			on.tooltip_text = I18n.t("Use this in the solve")
			on.focus_mode = Control.FOCUS_NONE
			on.toggled.connect(func(v: bool) -> void: set_item_on(key, i, v))
			row.add_child(on)
			var txt := I18n.f("{kind} {id} · frame {frame}", {"kind": str(names[key]), "id": id, "frame": "%d" % int(it.get("frame", 0))})
			if by_id.has(id):
				var e: Dictionary = by_id[id]
				var rr: Array = e.get("r", [])
				var nrm := 0.0
				for v in rr:
					nrm += float(v) * float(v)
				txt += I18n.f(" · {px} px", {"px": LocaleFormat.decimal(sqrt(nrm), 1)})
				if bool(e.get("outlier", false)):
					txt += " · " + I18n.t("outlier")
			var l := _small_label(txt, false)
			l.clip_text = true
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			row.add_child(l)
			var del := _btn("✕", func() -> void: delete_item(key, i), "", I18n.t("Delete"))
			del.name = "delete"
			row.add_child(del)
			_items_box.add_child(row)


func _sync_result() -> void:
	if _result_lbl == null:
		return
	var have := not _result.is_empty()
	var ok := bool(_result.get("ok", false))
	(_ids["solve_accept"] as Button).disabled = not ok or bool(_result.get("accepted", false))
	(_ids["solve_discard"] as Button).disabled = not have
	(_ids["solve_drop"] as Button).disabled = not ok or int(_result.get("outliers", 0)) == 0 \
		or str(_result.get("kind", "")) == "skyline"
	_sync_skyline_ui()
	if not have:
		_result_lbl.text = ""
		_result_lbl.visible = false
		return
	_result_lbl.visible = true
	if not ok:
		_result_lbl.text = _reason_text(str(_result.get("message", "")))
		return
	var lines := PackedStringArray()
	lines.append(I18n.f("RMS {rms} px over {n} · {o} outliers · {it} steps, {ms} ms", {
		"rms": LocaleFormat.decimal(float(_result.get("rms_px", 0.0)), 2), "n": "%d" % int(_result.get("n", 0)),
		"o": "%d" % int(_result.get("outliers", 0)), "it": "%d" % int(_result.get("iterations", 0)),
		"ms": LocaleFormat.decimal(float(_result.get("ms", 0.0)), 0)}))
	if str(_result.get("kind", "")) == "skyline":
		lines.append(I18n.f("Skyline: {n} far directions, turned {deg}°, {r} render(s).", {
			"n": "%d" % int(_result.get("n_dirs", 0)), "deg": LocaleFormat.decimal(float(_result.get("rot_moved_deg", 0.0)), 2),
			"r": "%d" % int(_result.get("rounds", 1))}))
		if float(_result.get("masked_out_frac", 0.0)) > 0.0:
			lines.append(I18n.f("The map ends before the real skyline in {pct} % of the width.", {
				"pct": LocaleFormat.decimal(float(_result.get("masked_out_frac", 0.0)) * 100.0, 0)}))
	var sig: Dictionary = _result.get("sigma", {})
	var parts := PackedStringArray()
	for k in sig.keys():
		var v := float(sig[k])
		if is_finite(v):
			parts.append(I18n.f("{name} ±{v}", {"name": str(k), "v": LocaleFormat.decimal(v, 3)}))
	if not parts.is_empty():
		lines.append(" · ".join(parts))
	var uns: Array = _result.get("unsolved", [])
	if not uns.is_empty():
		lines.append(I18n.f("Not seen by these clicks: {list}", {"list": ", ".join(PackedStringArray(uns))}))
	var dropped: Array = _result.get("dropped", [])
	if not dropped.is_empty():
		lines.append(I18n.f("Held (too little to tell): {list}", {"list": ", ".join(PackedStringArray(dropped))}))
	if str(_result.get("message", "")) != RealCamSolver.MSG_OK:
		lines.append(_reason_text(str(_result.get("message", ""))))
	if bool(_result.get("accepted", false)):
		lines.append(I18n.t("Kept."))
	_result_lbl.text = "\n".join(lines)


# ---------------------------------------------------------------------------
# Sun & moon track (slice 5)
# ---------------------------------------------------------------------------
# "Scan frames" looks for the sun (the moon at night) in up to SUN_SCAN_MAX frames
# where the CURRENT record predicts it in view (20 degrees of margin), fetches them
# through the frame cache a few at a time (the cache itself runs at most 2 ffmpeg
# processes), detects on WorkerThreadPool and, when done, adds the finds to
# solve.body as items {id, body, u, frame, t, on, weight, src: "scan"}. `t` is the
# frame's unix time WITHOUT the record's clock offset. Solve is the usual button.
# Nothing here blocks the frame: the plan and every detection are worker tasks, and
# the main thread only asks, polls and copies one picture per result.

func _build_sun(box: Control) -> void:
	_sun_box = VBoxContainer.new()
	_sun_box.name = "sun_moon"
	_ids["sun_moon"] = _sun_box
	_sun_box.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(_sun_box)
	_sun_box.add_child(HSeparator.new())
	_sun_box.add_child(SectionHeader.make(I18n.t("Sun & moon"), "sun"))
	_sun_box.add_child(_small_label(I18n.t("Find the sun (the moon at night) in the video's frames: its track across the sky fixes the aim and the lens without a click.")))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UITheme.SPACE_SM)
	_sun_box.add_child(row)
	_sun_scan_btn = _btn(I18n.t("Scan frames"), func() -> void: scan_sun_moon(), "sun_scan",
		I18n.t("Look for the sun in up to 120 frames where this camera should see it"))
	_sun_scan_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_sun_scan_btn)
	_sun_cancel_btn = _btn(I18n.t("Cancel"), func() -> void: cancel_scan(), "sun_cancel", I18n.t("Stop scanning"))
	row.add_child(_sun_cancel_btn)
	_sun_progress = ProgressBar.new()
	_sun_progress.name = "sun_progress"
	_ids["sun_progress"] = _sun_progress
	_sun_progress.show_percentage = false
	_sun_progress.custom_minimum_size = Vector2(0, 10)
	_sun_box.add_child(_sun_progress)
	_sun_lbl = _small_label("")
	_sun_lbl.name = "sun_status"
	_ids["sun_status"] = _sun_lbl
	_sun_box.add_child(_sun_lbl)
	_sun_items_lbl = _small_label("")
	_sun_items_lbl.name = "sun_items"
	_ids["sun_items"] = _sun_items_lbl
	_sun_box.add_child(_sun_items_lbl)
	_sun_clear_btn = _btn(I18n.t("Remove scanned points"), func() -> void: clear_scanned_body(), "sun_clear",
		I18n.t("Take the sun and moon points a scan added out of the solve"))
	_sun_box.add_child(_sun_clear_btn)
	_sun_clock_chk = _flag_check(I18n.t("Solve clock offset"), "solve_clock", "clock_offset",
		I18n.t("Also find how far the camera's clock is off: needs the sun or moon over at least 4 hours"))
	_sun_box.add_child(_sun_clock_chk)
	_sun_sync_ui()


var _sun_msg := ""


func _sun_lat_lon() -> Vector2:
	var lat := float(_main.get("latitude")) if _main != null else 0.0
	var lon := float(_main.get("longitude")) if _main != null else 0.0
	return Vector2(lat, lon)


## What the sun plan depends on: the camera, the clock, the frames and the site.
func _sun_sig() -> String:
	var ll := _sun_lat_lon()
	return str([_rec.get("pose"), _rec.get("lens"), _rec.get("image"), _rec.get("time"), ll.x, ll.y, _video_sig])


func scan_active() -> bool:
	return not _scan.is_empty()


## Start a scan (from the button). false when it cannot start (not a video, a scan running).
func scan_sun_moon() -> bool:
	if _released or scan_active():
		return false
	if _source_kind() != "video" or _cache == null or _video_sig.is_empty() or _frame_count() <= 1:
		_sun_msg = I18n.t("The sun and moon scan needs a video or a timelapse.")
		_sun_sync_ui()
		return false
	_sun_plan_want_scan = true
	if bool(_sun_plan.get("never", false)) and str(_sun_plan.get("sig", "")) == _sun_sig():
		_sun_plan_want_scan = false
		_sun_sync_ui()
		return false
	if not _sun_plan.is_empty() and str(_sun_plan.get("sig", "")) == _sun_sig():
		_sun_plan_want_scan = false
		_sun_begin_fetch()
	else:
		_sun_plan_start()
	_sun_sync_ui()
	return true


func cancel_scan() -> void:
	_sun_plan_want_scan = false
	if scan_active():
		_scan["cancel"] = true
	_sun_sync_ui()


## Where the plan stands, for the harness check.
func sun_state() -> Dictionary:
	return {"active": scan_active(), "done": int(_scan.get("done", 0)), "total": int(_scan.get("total", 0)),
		"found": (_scan.get("found", []) as Array).size() if scan_active() else -1,
		"plan": _sun_plan.duplicate(), "planning": _sun_plan_task >= 0, "message": _sun_msg,
		"scan_visible": _sun_scan_btn != null and _sun_scan_btn.visible,
		"box_visible": _sun_box != null and _sun_box.visible}


func sun_plan() -> Dictionary:
	return _sun_plan


## The plan on a worker: for ~1500 evenly spread frames, is the sun (else, at night, the
## moon) predicted in view through the record as it is now?
func _sun_plan_start() -> void:
	if _sun_plan_task >= 0:
		_sun_due = 0.3  # one runs: ask again when it is done
		return
	var n := _frame_count()
	if n <= 1:
		return
	var step := maxi(int(ceil(float(n) / float(SUN_PLAN_FRAMES))), 1)
	var t0 := RealCamTime.frame_unix(_rec, 0, _clock_obj)
	var t1 := RealCamTime.frame_unix(_rec, 1, _clock_obj)
	var frames := PackedInt32Array()
	var unix := PackedFloat64Array()
	for k in range(0, n, step):
		frames.append(k)
		unix.append(t0 + float(k) * (t1 - t0))
	var ll := _sun_lat_lon()
	_sun_plan_sig = _sun_sig()
	_sun_plan_box = {}
	var off := float((_rec["time"] as Dictionary).get("clock_offset_s", 0.0))
	_sun_plan_task = WorkerThreadPool.add_task(
		_sun_plan_worker.bind(_rec.duplicate(true), ll.x, ll.y, frames, unix, off, _sun_plan_box), false, "realcam sun plan")
	_sun_sync_ui()


## WORKER THREAD, plain data only. box["cands"] = [{n, body, t}] by frame, t = unix without
## the record's clock offset.
static func _sun_plan_worker(rec: Dictionary, lat: float, lon: float, frames: PackedInt32Array,
		unix: PackedFloat64Array, offset: float, box: Dictionary) -> void:
	var cands: Array = []
	var sun := RealCamSky.project_track(rec, unix, {"kind": RealCamSky.SUN, "lat": lat, "lon": lon})
	var night_idx := PackedInt32Array()
	var night_unix := PackedFloat64Array()
	var n_sun := 0
	for i in sun.size():
		var e: Dictionary = sun[i]
		if bool(e["in_image"]):
			cands.append({"n": frames[i], "body": RealCamSky.SUN, "t": unix[i] - offset})
			n_sun += 1
		elif float(e["el"]) <= RealCamSky.MOON_SUN_MAX_ELEV_DEG:
			night_idx.append(i)
			night_unix.append(unix[i])
	var n_moon := 0
	if not night_idx.is_empty():
		var moon := RealCamSky.project_track(rec, night_unix, {"kind": RealCamSky.MOON, "lat": lat, "lon": lon})
		for j in moon.size():
			if bool((moon[j] as Dictionary)["in_image"]):
				var i2 := night_idx[j]
				cands.append({"n": frames[i2], "body": RealCamSky.MOON, "t": unix[i2] - offset})
				n_moon += 1
	cands.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["n"]) < int(b["n"]))
	box["cands"] = cands
	box["n_sun"] = n_sun
	box["n_moon"] = n_moon
	box["frames"] = frames.size()


func _sun_plan_done() -> void:
	var cands: Array = _sun_plan_box.get("cands", [])
	var picks: Array = []
	if not cands.is_empty():
		var idx := PackedInt32Array()
		for i in cands.size():
			idx.append(i)
		for j in RealCamSky.sample_evenly(idx, SUN_SCAN_MAX):
			picks.append(cands[j])
	_sun_plan = {"sig": _sun_plan_sig, "picks": picks, "cands": cands.size(), "never": cands.is_empty(),
		"n_sun": int(_sun_plan_box.get("n_sun", 0)), "n_moon": int(_sun_plan_box.get("n_moon", 0)),
		"frames": int(_sun_plan_box.get("frames", 0))}
	_sun_plan_box = {}
	if _sun_plan_want_scan:
		_sun_plan_want_scan = false
		if _sun_plan_sig != _sun_sig():
			_sun_plan_want_scan = true  # the camera moved while it ran
			_sun_plan_start()
		elif bool(_sun_plan["never"]):
			_sun_msg = ""
		else:
			_sun_begin_fetch()
	_sun_sync_ui()


func _sun_begin_fetch() -> void:
	var picks: Array = _sun_plan.get("picks", [])
	if picks.is_empty() or _cache == null:
		return
	_scan = {"queue": picks.duplicate(), "asked": {}, "waiting": [], "detect": [], "total": picks.size(),
		"done": 0, "found": [], "failed": 0, "sig": _video_sig, "cancel": false}
	_sun_msg = ""
	_sun_sync_ui()


## A frame the cache delivered: if the scan asked for it, copy it for a worker.
func _sun_take(rd: Dictionary) -> void:
	if _scan.is_empty() or str(rd.get("sig", "")) != str(_scan["sig"]):
		return
	var n := int(rd.get("n", -1))
	var asked: Dictionary = _scan["asked"]
	if not asked.has(n):
		return
	var pick: Dictionary = (asked[n] as Dictionary)["pick"]
	asked.erase(n)
	if not (rd.get("image") is Image):
		_scan["failed"] = int(_scan["failed"]) + 1
		_scan["done"] = int(_scan["done"]) + 1
		return
	var img := rd["image"] as Image
	# A copy: the cache's own picture may be on screen (and converted) at this moment.
	(_scan["waiting"] as Array).append({"pick": pick, "img": img.duplicate() as Image, "w": img.get_width(), "h": img.get_height()})


## WORKER THREAD.
static func _sun_detect_worker(img: Image, body: String, box: Dictionary) -> void:
	box["det"] = RealCamSky.detect_moon(img) if body == RealCamSky.MOON else RealCamSky.detect_sun(img)


func _sun_poll(delta: float) -> void:
	if _sun_plan_task >= 0 and WorkerThreadPool.is_task_completed(_sun_plan_task):
		WorkerThreadPool.wait_for_task_completion(_sun_plan_task)
		_sun_plan_task = -1
		_sun_plan_done()
	_sun_tick += delta
	if _sun_tick >= SUN_SIG_TICK_S:
		_sun_tick = 0.0
		if not scan_active() and _source_kind() == "video" and _frame_count() > 1 and _cache != null and not _video_sig.is_empty():
			var sg := _sun_sig()
			if sg != _sun_seen_sig:
				_sun_seen_sig = sg
				_sun_due = SUN_PLAN_DEBOUNCE_S
	if _sun_due > 0.0:
		_sun_due -= delta
		if _sun_due <= 0.0:
			_sun_due = -1.0
			if not scan_active():
				_sun_plan_start()
	if scan_active():
		_sun_pump()


func _sun_pump() -> void:
	if _cache == null:
		_sun_end(true)
		return
	if bool(_scan["cancel"]):
		_sun_end(true)
		return
	var now := float(Time.get_ticks_msec()) * 0.001
	var rec_w := int((_rec["image"] as Dictionary).get("w", 1920))
	var rec_h := int((_rec["image"] as Dictionary).get("h", 1080))
	var still: Array = []
	for d in _scan["detect"]:
		var dd: Dictionary = d
		if WorkerThreadPool.is_task_completed(int(dd["task"])):
			WorkerThreadPool.wait_for_task_completion(int(dd["task"]))
			_scan["done"] = int(_scan["done"]) + 1
			var det: Dictionary = (dd["box"] as Dictionary).get("det", {})
			if bool(det.get("ok", false)):
				var sx := float(rec_w) / float(maxi(int(dd["w"]), 1))
				var sy := float(rec_h) / float(maxi(int(dd["h"]), 1))
				var pick: Dictionary = dd["pick"]
				(_scan["found"] as Array).append({"n": int(pick["n"]), "body": str(pick["body"]), "t": float(pick["t"]),
					"u": (float(det["u"]) + 0.5) * sx - 0.5, "v": (float(det["v"]) + 0.5) * sy - 0.5, "area": int(det["area"])})
		else:
			still.append(dd)
	_scan["detect"] = still
	var waiting: Array = _scan["waiting"]
	while not waiting.is_empty() and (_scan["detect"] as Array).size() < SUN_DETECTORS:
		var w: Dictionary = waiting.pop_front()
		var box := {}
		var tid := WorkerThreadPool.add_task(_sun_detect_worker.bind(w["img"], str((w["pick"] as Dictionary)["body"]), box), false, "realcam sun detect")
		(_scan["detect"] as Array).append({"task": tid, "box": box, "pick": w["pick"], "w": w["w"], "h": w["h"]})
	var path := RealCameraStore.source_path(str(_rec.get("id", "")))
	var fps := float((_rec["time"] as Dictionary).get("fps", 25.0))
	var asked: Dictionary = _scan["asked"]
	var queue: Array = _scan["queue"]
	while asked.size() < SUN_OUTSTANDING and not queue.is_empty() and waiting.size() < SUN_DETECTORS * 2:
		var p: Dictionary = queue.pop_front()
		asked[int(p["n"])] = {"pick": p, "at": now}
		_cache.request(path, str(_scan["sig"]), int(p["n"]), fps, 3)
	for key in asked.keys():
		var a: Dictionary = asked[key]
		if now - float(a["at"]) > SUN_REREQUEST_S:
			a["at"] = now
			_cache.request(path, str(_scan["sig"]), int(key), fps, 3)  # a scrub may have dropped it: the cache dedupes
	_sun_sync_ui()
	if queue.is_empty() and asked.is_empty() and waiting.is_empty() and (_scan["detect"] as Array).is_empty():
		_sun_end(false)


func _sun_end(cancelled: bool) -> void:
	for d in _scan.get("detect", []):
		WorkerThreadPool.wait_for_task_completion(int((d as Dictionary)["task"]))
	var found: Array = _scan.get("found", [])
	var total := int(_scan.get("total", 0))
	var failed := int(_scan.get("failed", 0))
	_scan = {}
	if cancelled:
		_sun_msg = I18n.t("Scan cancelled.")
		_sun_sync_ui()
		return
	if found.is_empty():
		_sun_msg = I18n.f("The sun or moon was not found in any of the {n} frames I looked at.", {"n": "%d" % total})
		_sun_sync_ui()
		return
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["n"]) < int(b["n"]))
	var r := _rec.duplicate(true)
	var solve: Dictionary = r["solve"]
	var keep: Array = []
	var top := 0
	for it in (solve.get("body", []) as Array if solve.get("body") is Array else []):
		var d: Dictionary = it
		if str(d.get("src", "")) != "scan":
			keep.append(d)
			var id := str(d.get("id", ""))
			if id.begins_with("b") and id.substr(1).is_valid_int():
				top = maxi(top, int(id.substr(1)))
	for f in found:
		var fd: Dictionary = f
		top += 1
		keep.append({"id": "b%d" % top, "body": str(fd["body"]), "u": [float(fd["u"]), float(fd["v"])], "frame": int(fd["n"]),
			"t": float(fd["t"]), "on": true, "weight": RealCamSky.MOON_WEIGHT if str(fd["body"]) == RealCamSky.MOON else 1.0,
			"src": "scan", "area": int(fd["area"])})
	solve["body"] = keep
	_commit(r, "")
	_sun_msg = I18n.f("Found the sun or moon in {found} of {total} frames ({failed} could not be read). Press Solve.", {
		"found": "%d" % found.size(), "total": "%d" % total, "failed": "%d" % failed})
	_sun_sync_ui()


## Take every scanned point out of the solve (one undo step).
func clear_scanned_body() -> void:
	if _released:
		return
	var r := _rec.duplicate(true)
	var solve: Dictionary = r["solve"]
	if not (solve.get("body") is Array):
		return
	var keep: Array = []
	for it in (solve["body"] as Array):
		if str((it as Dictionary).get("src", "")) != "scan":
			keep.append(it)
	if keep.size() == (solve["body"] as Array).size():
		return
	solve["body"] = keep
	_commit(r, "")
	_sun_msg = ""


func _sun_release() -> void:
	for d in _scan.get("detect", []):
		WorkerThreadPool.wait_for_task_completion(int((d as Dictionary)["task"]))
	_scan = {}
	if _sun_plan_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_sun_plan_task)
		_sun_plan_task = -1
	_sun_plan_want_scan = false
	_sun_due = -1.0
	_sun_plan = {}
	_sun_plan_sig = ""
	_sun_seen_sig = ""
	_sun_msg = ""
	_sun_pred_sig = ""
	_sun_pred = []


## The scanned points of the record against where the CURRENT pose predicts the body:
## [{u, v, pu, pv, body, frame}] (cached until the camera, the clock or the points change).
func _sun_predicted() -> Array:
	var s := _solve_block()
	var items: Array = s.get("body", []) if s.get("body") is Array else []
	if items.is_empty():
		_sun_pred = []
		_sun_pred_sig = ""
		return _sun_pred
	var tm: Dictionary = _rec.get("time", {})
	var sig := str([_rec.get("pose"), _rec.get("lens"), tm.get("clock_offset_s"), items])
	if sig == _sun_pred_sig:
		return _sun_pred
	_sun_pred_sig = sig
	_sun_pred = []
	var ll := _sun_lat_lon()
	var off := float(tm.get("clock_offset_s", 0.0))
	for kind in RealCamSky.KINDS:
		var idx: Array = []
		var ts := PackedFloat64Array()
		for i in items.size():
			var it: Dictionary = items[i]
			if bool(it.get("on", true)) and str(it.get("body", RealCamSky.SUN)) == kind and is_finite(float(it.get("t", NAN))):
				idx.append(i)
				ts.append(float(it["t"]) + off)
		if idx.is_empty():
			continue
		var tr := RealCamSky.project_track(_rec, ts, {"kind": kind, "lat": ll.x, "lon": ll.y, "margin_deg": 0.0, "min_elev_deg": -90.0})
		for k in idx.size():
			var e: Dictionary = tr[k]
			var it2: Dictionary = items[idx[k]]
			var u: Array = it2.get("u", [0.0, 0.0])
			_sun_pred.append({"u": float(u[0]), "v": float(u[1]),
				"pu": float(e["u"]) if bool(e["ok"]) else NAN, "pv": float(e["v"]) if bool(e["ok"]) else NAN,
				"body": kind, "frame": int(it2.get("frame", 0))})
	return _sun_pred


func _sun_sync_ui() -> void:
	if _sun_box == null:
		return
	var video := _source_kind() == "video" and _frame_count() > 1
	_sun_box.visible = video
	if not video:
		return
	var scanning := scan_active()
	var planning := _sun_plan_task >= 0
	var plan_now := not _sun_plan.is_empty() and str(_sun_plan.get("sig", "")) == _sun_sig()
	var never := plan_now and bool(_sun_plan.get("never", false))
	_sun_scan_btn.visible = not never
	_sun_scan_btn.disabled = scanning or planning
	_sun_cancel_btn.visible = scanning
	_sun_progress.visible = scanning
	if scanning:
		_sun_progress.max_value = maxf(float(_scan.get("total", 1)), 1.0)
		_sun_progress.value = float(_scan.get("done", 0))
	var text := _sun_msg
	if scanning:
		text = I18n.f("Scanning: {done} of {total} frames, {found} found…", {"done": "%d" % int(_scan.get("done", 0)),
			"total": "%d" % int(_scan.get("total", 0)), "found": "%d" % (_scan.get("found", []) as Array).size()})
	elif planning:
		text = I18n.t("Checking where the sun and moon are…")
	elif never:
		text = I18n.t("The sun never enters this camera's view: use horizon and shadows")
	elif plan_now and int(_sun_plan.get("n_sun", 0)) == 0 and int(_sun_plan.get("n_moon", 0)) > 0:
		text = I18n.t("The sun never enters this camera's view; the moon does.")
	_sun_lbl.text = text
	_sun_lbl.visible = not text.is_empty()
	var n_on := 0
	var n_all := 0
	for it in (_solve_block().get("body", []) as Array if _solve_block().get("body") is Array else []):
		n_all += 1
		if bool((it as Dictionary).get("on", true)):
			n_on += 1
	_sun_items_lbl.text = I18n.f("{on} of {all} sun and moon points in the solve", {"on": "%d" % n_on, "all": "%d" % n_all}) if n_all > 0 else ""
	_sun_items_lbl.visible = n_all > 0
	_sun_clear_btn.visible = n_all > 0


# ---------------------------------------------------------------------------
# Pick position in world
# ---------------------------------------------------------------------------

## Show the view the player had when the workspace opened and let one click choose
## where the camera stands (RealCamWorldPick: physics, roofs, then the heightfield).
func enter_pick() -> void:
	if _released or _picking:
		return
	_picking = true
	_view.cancel_drag()
	_view.visible = false
	_pick_rect.visible = true
	_pick_svp = SubViewport.new()
	_pick_svp.name = "pick_svp"
	_pick_svp.own_world_3d = false
	_pick_svp.world_3d = _root_vp.world_3d
	_pick_svp.size = Vector2i(maxi(int(_pick_rect.size.x), 64), maxi(int(_pick_rect.size.y), 64))
	_pick_svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_pick_svp.msaa_3d = Viewport.MSAA_DISABLED
	add_child(_pick_svp)
	_pick_cam = Camera3D.new()
	_pick_cam.fov = _base_fov
	_pick_cam.far = _base_far
	if _base_cam != null and is_instance_valid(_base_cam):
		_pick_cam.environment = _base_cam.environment
		_pick_cam.attributes = _base_cam.attributes
		_pick_cam.cull_mask = _base_cam.cull_mask
	_pick_svp.add_child(_pick_cam)
	_pick_cam.global_transform = _base_xf
	_pick_cam.current = true
	_pick_rect.texture = _pick_svp.get_texture()
	_shell.set_mode(I18n.t("Click where the camera stands · Esc cancels"))


func _pick_exit() -> void:
	if not _picking and _pick_svp == null:
		return
	_picking = false
	if _pick_rect != null and is_instance_valid(_pick_rect):
		_pick_rect.visible = false
		_pick_rect.texture = null
	if _view != null and is_instance_valid(_view):
		_view.visible = true
	if is_instance_valid(_pick_svp):
		_pick_svp.queue_free()
	_pick_svp = null
	_pick_cam = null
	if _shell != null and is_instance_valid(_shell):
		_shell.set_mode("")


func is_picking() -> bool:
	return _picking


func _on_pick_resized() -> void:
	if is_instance_valid(_pick_svp) and _pick_rect != null:
		_pick_svp.size = Vector2i(maxi(int(_pick_rect.size.x), 64), maxi(int(_pick_rect.size.y), 64))


func _on_pick_input(e: InputEvent) -> void:
	if not (e is InputEventMouseButton):
		return
	var mb := e as InputEventMouseButton
	if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT or not is_instance_valid(_pick_cam):
		return
	var origin := _pick_cam.project_ray_origin(mb.position)
	var dir := _pick_cam.project_ray_normal(mb.position)
	var res := RealCamWorldPick.pick(_main, origin, dir)
	_pick_rect.accept_event()
	if not bool(res.get("ok", false)):
		_set_status(I18n.t("Nothing there: click the ground or a roof."))
		return
	var x: Array = res["X"]
	var r := _rec.duplicate(true)
	var site: Array = (r["pose"] as Dictionary)["site"]
	site[0] = float(x[0])
	site[1] = float(x[1]) + PICK_EYE_M
	site[2] = float(x[2])
	_pick_exit()
	_commit(r, "")
	_set_status(I18n.f("The camera now stands on the {hit}, {h} m up.", {"hit": str(res.get("hit", "ground")), "h": LocaleFormat.decimal(PICK_EYE_M, 1)}))


# ---------------------------------------------------------------------------
# Keys
# ---------------------------------------------------------------------------

func _input(e: InputEvent) -> void:
	if _released or not (e is InputEventKey):
		return
	var ke := e as InputEventKey
	if not ke.pressed:
		return
	if _picking and ke.keycode == KEY_ESCAPE:
		_pick_exit()
		get_viewport().set_input_as_handled()
		return
	if ke.keycode == KEY_ESCAPE and (not _pending.is_empty() or not _tool.is_empty()):
		if not _pending.is_empty():
			_cancel_pending()
			_set_status(I18n.t("Cancelled."))
		else:
			set_tool("")
		get_viewport().set_input_as_handled()
		return
	var fo := get_viewport().gui_get_focus_owner()
	if fo is LineEdit or fo is TextEdit or fo is OptionButton or fo is ItemList:
		return
	var handled := true
	if ke.ctrl_pressed and ke.keycode == KEY_Z and not ke.shift_pressed:
		undo()
	elif ke.ctrl_pressed and (ke.keycode == KEY_Y or (ke.keycode == KEY_Z and ke.shift_pressed)):
		redo()
	elif ke.ctrl_pressed or ke.alt_pressed:
		handled = false
	elif ke.keycode == KEY_LEFT:
		step_frame(-1)
	elif ke.keycode == KEY_RIGHT:
		step_frame(1)
	elif ke.keycode == KEY_PAGEUP:
		step_frame(BIG_STEP)
	elif ke.keycode == KEY_PAGEDOWN:
		step_frame(-BIG_STEP)
	else:
		handled = false
	if handled:
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------------------
# For the harness
# ---------------------------------------------------------------------------

## A control by its stable id (see the header).
func control(id: String) -> Control:
	return _ids.get(id) as Control


func shell() -> DesignerShell:
	return _shell


func view() -> RealCamOverlayView:
	return _view


func renderer() -> RealCamRenderer:
	return _rc if is_instance_valid(_rc) else null


func proxy_camera() -> Camera3D:
	return _proxy if is_instance_valid(_proxy) else null


func frame_cache() -> RealCamFrameCache:
	return _cache


func density() -> float:
	return _density


## What the workspace holds right now, for "everything was given back" checks.
func claims() -> Dictionary:
	return {"clock": _clock_claimed, "camera": _camera_claimed, "hud": _hud_claimed,
		"disable_3d": _disable_taken, "renderer": is_instance_valid(_rc), "live": _live_on,
		"cache": _cache != null, "picking": _picking}
