extends Control

## POV warp (Z): the player's own view, re-rendered from a mirror camera and
## corner-pinned in four quads (ProjectionWarp) for projecting the first-person
## view onto a physical surface (the StarShade projector). Z toggles it (Main);
## F10 calibrates, F8 resets, Enter saves while it is up.

@export var source_camera_path: NodePath
@export var start_active: bool = false
@export var config_path: String = "user://pov_projection_warp.cfg"

@onready var source_preview: SubViewportContainer = $SourcePreview
@onready var source_subviewport: SubViewport = $SourcePreview/SourceSubViewport
@onready var source_camera: Camera3D = $SourcePreview/SourceSubViewport/SourceCamera3D

const HUD_CLAIM := "pov_warp"
## How long the "Esc or Z to leave" note stays before it fades (seconds), so a
## projector output is clean again after a moment.
const LEAVE_NOTE_HOLD_S := 2.5
const LEAVE_NOTE_FADE_S := 1.0

var warp: ProjectionWarp = null
var _source_camera_ref: Camera3D = null
var _leave_note: Label = null
var _leave_tween: Tween = null


func _ready() -> void:
	set_anchors_preset(PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The mirror camera renders the world a second time: only while warped.
	if source_subviewport != null:
		source_subviewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if source_preview != null:
		source_preview.modulate.a = 0.0
	warp = ProjectionWarp.new()
	warp.name = "ProjectionWarp"
	warp.config_path = config_path
	warp.quad_count = 4
	warp.toggle_key = false   # Z, through Main.toggle_warp_mode
	warp.title = "POV projection mapping"
	warp.key_gate = func() -> bool: return warp != null and warp.active
	warp.esc_leaves = true   # the HUD is hidden: Esc must always get you out (F-049)
	add_child(warp)
	warp.setup(source_subviewport.get_texture() if source_subviewport != null else null)
	warp.warp_changed.connect(_on_warp_changed)
	_build_leave_note()
	_resolve_source_camera()
	if start_active:
		toggle_warp_mode()
	else:
		visible = false


func _exit_tree() -> void:
	HudLayout.release(HUD_CLAIM)
	_set_pre_draw(false)


## The mirror camera is copied right before the frame is drawn, after every
## script has moved the source camera this frame. Copied in _process it could
## run before the FPV drone placed the borrowed camera and show a stale view
## (F-049).
func _on_frame_pre_draw() -> void:
	if warp == null or not warp.active:
		return
	_sync_source_camera()


func _set_pre_draw(on: bool) -> void:
	var cb := Callable(self, "_on_frame_pre_draw")
	var has := RenderingServer.frame_pre_draw.is_connected(cb)
	if on and not has:
		RenderingServer.frame_pre_draw.connect(cb)
	elif not on and has:
		RenderingServer.frame_pre_draw.disconnect(cb)


func _build_leave_note() -> void:
	_leave_note = Label.new()
	_leave_note.name = "LeaveNote"
	_leave_note.text = "Esc or Z to leave"
	_leave_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_leave_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_leave_note.add_theme_font_size_override("font_size", UITheme.FONT_LG)
	_leave_note.add_theme_color_override("font_color", UITheme.C_TEXT)
	_leave_note.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_leave_note.add_theme_constant_override("outline_size", 6)
	_leave_note.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_leave_note.offset_top = 24.0
	_leave_note.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_leave_note.visible = false
	add_child(_leave_note)


func _show_leave_note(on: bool) -> void:
	if _leave_note == null:
		return
	if _leave_tween != null and _leave_tween.is_valid():
		_leave_tween.kill()
	_leave_tween = null
	_leave_note.visible = on
	_leave_note.modulate.a = 1.0
	if not on or not is_inside_tree():
		return
	_leave_tween = create_tween()
	_leave_tween.tween_interval(LEAVE_NOTE_HOLD_S)
	_leave_tween.tween_property(_leave_note, "modulate:a", 0.0, LEAVE_NOTE_FADE_S)
	_leave_tween.tween_callback(func() -> void: _leave_note.visible = false)


## The note's state, for checks.
func leave_note_visible() -> bool:
	return _leave_note != null and _leave_note.visible and _leave_note.modulate.a > 0.01


## The mirror camera, for checks.
func mirror_camera() -> Camera3D:
	return source_camera


func toggle_warp_mode() -> void:
	if warp == null:
		return
	warp.toggle_active()


func _on_warp_changed(on: bool) -> void:
	visible = on
	# A projector output: nothing of the first-person HUD over it.
	if on:
		HudLayout.claim(HUD_CLAIM, {"hide": ["*"]})
	else:
		HudLayout.release(HUD_CLAIM)
	if source_subviewport != null:
		source_subviewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	_set_pre_draw(on)
	_show_leave_note(on)
	if on:
		_resolve_source_camera()
		_sync_source_camera()


func _resolve_source_camera() -> void:
	_source_camera_ref = null
	if source_camera_path.is_empty():
		return
	var candidate := get_node_or_null(source_camera_path)
	if candidate is Camera3D:
		_source_camera_ref = candidate as Camera3D
		if source_subviewport != null:
			source_subviewport.world_3d = _source_camera_ref.get_world_3d()


func _sync_source_camera() -> void:
	if _source_camera_ref == null or not is_instance_valid(_source_camera_ref) or source_camera == null:
		return
	source_camera.global_transform = _source_camera_ref.global_transform
	source_camera.fov = _source_camera_ref.fov
	source_camera.near = _source_camera_ref.near
	source_camera.far = _source_camera_ref.far
	if source_subviewport != null and source_subviewport.world_3d != _source_camera_ref.get_world_3d():
		source_subviewport.world_3d = _source_camera_ref.get_world_3d()
