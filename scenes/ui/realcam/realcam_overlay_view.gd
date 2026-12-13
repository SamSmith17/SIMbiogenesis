class_name RealCamOverlayView
extends Control

## The centre of the real camera workspace (F-052, plan slice 3): the REAL frame
## letterboxed, the SIM render laid over it through realcam_blend.gdshader, and
## the pointer. It draws and reports; it never changes a record. The workspace
## turns its signals into edits (RealCamDrag has the maths).
##
## GEOMETRY (RealCamDrag.fit / view_to_image / image_to_view). The picture's
## outer edge is at image pixel -0.5 and w - 0.5; the view shows it with a zoom
## (screen px per image px) and the image point at the view's centre. The blend
## ColorRect covers exactly that rectangle, so its UV is the image and both
## textures line up pixel for pixel (they share the record's aspect).
##
## POINTER (all position-based; the signals carry IMAGE pixels):
##   left drag            "aim"        the point under the pointer stays under it
##   Shift + left drag    "roll"       about the principal point
##   Alt + left drag      "principal"  (cx, cy) follow the pointer
##   wheel                `wheel_zoomed(notches, image_px)` (the workspace changes f_px)
##   Ctrl + wheel         the VIEW zooms about the cursor
##   middle drag          the VIEW pans
##   swipe mode, drag the white line: the line moves (no camera change)
##   pick mode (the world pick): one left click is `picked(image_px)`
##   a solve tool (slice 4: "pair" | "horizon" | "shadow"): a left click is
##   `tool_clicked(image_px)`; the workspace builds the item
##
## SOLVE MARKS (slice 4). `set_solve_marks` draws the record's pairs (white
## cross), horizon points (cyan dots), shadows (yellow base → tip) and the half
## item being clicked (magenta). `set_residuals` draws the solver's residuals:
## a point's arrow from the clicked pixel to where the solved camera puts its
## world point, green ≤ 2 px, amber ≤ 8 px, red for an outlier (or beyond);
## horizon ticks (the residual along the image's vertical); shadow azimuth fans
## (the predicted shadow direction ± 3° from the base). `arrows_x10` scales the
## arrows and ticks ×10. `arrow_count()` is what was drawn last.

signal drag_begun(kind: String, img: Vector2)
signal drag_moved(kind: String, start_img: Vector2, img: Vector2)
signal drag_ended(kind: String)
signal wheel_zoomed(notches: float, img: Vector2)
signal picked(img: Vector2)
signal tool_clicked(img: Vector2)
signal view_changed

## Index = the shader's `mode`.
const MODES: Array = ["opacity", "difference", "edges", "flicker", "swipe"]
const SHADER_PATH := "res://scenes/ui/realcam/realcam_blend.gdshader"
const VIEW_WHEEL_STEP := 1.15
const SWIPE_GRAB_PX := 7.0
const FLICKER_HZ := 1.5

var mode := 0
var opacity := 0.5
var swipe_x := 0.5
## The principal point (image px) the cross is drawn at; (-1e9, ...) hides it.
var principal := Vector2(-1.0e9, -1.0e9)
## Image-pixel marks (the world pick's targets).
var marks: Array = []
var pick_mode := false
## The solve tool taking left clicks ("" = none).
var tool := ""
var arrows_x10 := false

const ARROW_OK_PX := 2.0
const ARROW_WARN_PX := 8.0
const C_OK := Color(0.25, 0.95, 0.35)
const C_WARN := Color(1.0, 0.72, 0.15)
const C_BAD := Color(1.0, 0.25, 0.2)

var _solve_marks: Dictionary = {}
var _sky_prev: Dictionary = {}
var _residuals: Array = []
var _arrow_count := 0
var _sim_only := false

var _img := Vector2(1920.0, 1080.0)
var _zoom := 0.5
var _centre := Vector2(959.5, 539.5)
var _fit := true
var _blend: ColorRect = null
var _mat: ShaderMaterial = null
var _marks_layer: Control = null
var _real_tex: Texture2D = null
var _sim_tex: Texture2D = null
var _drag := ""
var _drag_start_img := Vector2.ZERO
var _pan_from := Vector2.ZERO
var _pan_centre := Vector2.ZERO
var _flicker_override := -1.0


func _init() -> void:
	name = "overlay_view"
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_CLICK
	custom_minimum_size = Vector2(320, 200)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_mat = ShaderMaterial.new()
	_mat.shader = load(SHADER_PATH) as Shader
	_blend = ColorRect.new()
	_blend.name = "blend"
	_blend.color = Color.BLACK
	_blend.material = _mat
	_blend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_blend)
	_marks_layer = Control.new()
	_marks_layer.name = "marks"
	_marks_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_marks_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_marks_layer.draw.connect(_draw_marks)
	add_child(_marks_layer)
	resized.connect(_on_resized)
	_push_uniforms()
	set_process(false)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.04, 0.05))


# -- What is shown ------------------------------------------------------------------------

## The image's size in pixels (the record's). Re-fits when the view is fitting.
func set_image_size(sz: Vector2) -> void:
	_img = Vector2(maxf(sz.x, 1.0), maxf(sz.y, 1.0))
	if _fit:
		_apply_fit()
	_relayout()


## `real` may be null (nothing loaded yet: the sim is shown alone).
func set_textures(real: Texture2D, sim: Texture2D) -> void:
	_real_tex = real
	_sim_tex = sim
	if _mat == null:
		return
	_mat.set_shader_parameter("real_tex", real)
	_mat.set_shader_parameter("sim_tex", sim)
	_mat.set_shader_parameter("has_real", real != null)
	if real != null:
		var rs := real.get_size()
		_mat.set_shader_parameter("real_texel", Vector2(1.0 / maxf(rs.x, 1.0), 1.0 / maxf(rs.y, 1.0)))
	_marks_layer.queue_redraw()


func has_real() -> bool:
	return _real_tex != null


func set_mode(i: int) -> void:
	mode = clampi(i, 0, MODES.size() - 1)
	set_process(mode == 3)
	_push_uniforms()


func set_opacity(v: float) -> void:
	opacity = clampf(v, 0.0, 1.0)
	_push_uniforms()


func set_swipe(v: float) -> void:
	swipe_x = clampf(v, 0.0, 1.0)
	_push_uniforms()


## Hold the flicker at a phase (0..1; < 0.5 shows the sim) instead of running it; -1 releases.
func hold_flicker(phase: float) -> void:
	_flicker_override = phase
	_push_uniforms()


func set_principal(p: Vector2) -> void:
	principal = p
	_marks_layer.queue_redraw()


func set_marks(m: Array) -> void:
	marks = m
	_marks_layer.queue_redraw()


func set_tool(t: String) -> void:
	tool = t


## Show the render alone (a pair's second click lands on the sim), without touching the mode.
func set_sim_only(on: bool) -> void:
	_sim_only = on
	_push_uniforms()


func is_sim_only() -> bool:
	return _sim_only


## {pairs: [Vector2], horizon: [Vector2], shadows: [[base, tip]], pending: [Vector2]}, image px.
func set_solve_marks(m: Dictionary) -> void:
	_solve_marks = m
	_marks_layer.queue_redraw()


## The solver's `residuals` list (empty clears the arrows).
func set_residuals(list: Array) -> void:
	_residuals = list
	_marks_layer.queue_redraw()


## The skyline preview (slice 6): {mask_tex: Texture2D (the real frame's sky mask,
## drawn as a tint over the whole picture), real_edge: PackedVector2Array (the
## real skyline, image px, orange), sim_pts: PackedVector2Array (the sim's far
## skyline at the current or solved pose, image px, cyan)}. An empty dict clears it.
func set_skyline_preview(d: Dictionary) -> void:
	_sky_prev = d
	_marks_layer.queue_redraw()


func has_skyline_preview() -> bool:
	return not _sky_prev.is_empty()


func set_arrows_x10(on: bool) -> void:
	arrows_x10 = on
	_marks_layer.queue_redraw()


## Arrows + horizon ticks + shadow fans drawn by the last redraw.
func arrow_count() -> int:
	return _arrow_count


func _push_uniforms() -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter("mode", 0 if _sim_only else mode)
	_mat.set_shader_parameter("opacity", 0.0 if _sim_only else opacity)
	_mat.set_shader_parameter("swipe_x", swipe_x)
	_mat.set_shader_parameter("flicker_phase", _flicker_override if _flicker_override >= 0.0 else _flicker_now())


func _flicker_now() -> float:
	return fposmod(float(Time.get_ticks_msec()) * 0.001 * FLICKER_HZ, 1.0)


func _process(_delta: float) -> void:
	if mode == 3 and _mat != null and _flicker_override < 0.0:
		_mat.set_shader_parameter("flicker_phase", _flicker_now())


## The mode's uniform values as the shader has them (the check reads these).
func shader_state() -> Dictionary:
	return {"mode": int(_mat.get_shader_parameter("mode")), "opacity": float(_mat.get_shader_parameter("opacity")),
		"swipe_x": float(_mat.get_shader_parameter("swipe_x")),
		"flicker_phase": float(_mat.get_shader_parameter("flicker_phase")),
		"has_real": bool(_mat.get_shader_parameter("has_real"))}


# -- Geometry ---------------------------------------------------------------------------------

func zoom() -> float:
	return _zoom


func centre() -> Vector2:
	return _centre


func is_fitting() -> bool:
	return _fit


func fit_view() -> void:
	_fit = true
	_apply_fit()
	_relayout()


## 1:1: one image pixel is one logical screen pixel, centred where it was.
func one_to_one() -> void:
	_fit = false
	_zoom = 1.0
	_relayout()


func set_view(zoom_v: float, centre_v: Vector2) -> void:
	_fit = false
	_zoom = clampf(zoom_v, RealCamDrag.ZOOM_MIN, RealCamDrag.ZOOM_MAX)
	_centre = centre_v
	_relayout()


func view_to_image(p: Vector2) -> Vector2:
	return RealCamDrag.view_to_image(p, size, _zoom, _centre)


func image_to_view(q: Vector2) -> Vector2:
	return RealCamDrag.image_to_view(q, size, _zoom, _centre)


## The picture's rectangle in this view's coordinates.
func image_rect() -> Rect2:
	return RealCamDrag.image_rect(_img, size, _zoom, _centre)


func _apply_fit() -> void:
	var f := RealCamDrag.fit(size, _img)
	_zoom = float(f["zoom"])
	_centre = f["centre"]


func _on_resized() -> void:
	if _fit:
		_apply_fit()
	_relayout()


func _relayout() -> void:
	if _blend == null:
		return
	var r := image_rect()
	_blend.position = r.position
	_blend.size = r.size
	_marks_layer.queue_redraw()
	view_changed.emit()


func _draw_skyline_preview() -> void:
	if _sky_prev.is_empty():
		return
	var tex := _sky_prev.get("mask_tex") as Texture2D
	if tex != null:
		_marks_layer.draw_texture_rect(tex, image_rect(), false, Color(1.0, 0.25, 0.25, 0.4))
	var real_edge: PackedVector2Array = _sky_prev.get("real_edge", PackedVector2Array())
	for p in real_edge:
		_marks_layer.draw_circle(image_to_view(p), 1.5, Color(1.0, 0.6, 0.1, 0.95))
	var sim_pts: PackedVector2Array = _sky_prev.get("sim_pts", PackedVector2Array())
	for p in sim_pts:
		_marks_layer.draw_circle(image_to_view(p), 1.5, Color(0.0, 0.9, 1.0, 0.95))


func _draw_marks() -> void:
	_draw_skyline_preview()
	var cyan := Color(0.0, 0.9, 1.0, 0.95)
	if principal.x > -1.0e8:
		var p := image_to_view(principal)
		_marks_layer.draw_line(p + Vector2(-9, 0), p + Vector2(9, 0), cyan, 1.0)
		_marks_layer.draw_line(p + Vector2(0, -9), p + Vector2(0, 9), cyan, 1.0)
	for m in marks:
		var q := image_to_view(m as Vector2)
		_marks_layer.draw_arc(q, 7.0, 0.0, TAU, 20, Color(1.0, 0.8, 0.1), 2.0)
		_marks_layer.draw_circle(q, 2.0, Color(1.0, 0.8, 0.1))
	_draw_solve_marks()
	_draw_residuals()


func _draw_solve_marks() -> void:
	var white := Color(1.0, 1.0, 1.0, 0.9)
	for u in _solve_marks.get("pairs", []):
		var p := image_to_view(u as Vector2)
		_marks_layer.draw_line(p + Vector2(-5, -5), p + Vector2(5, 5), white, 1.5)
		_marks_layer.draw_line(p + Vector2(-5, 5), p + Vector2(5, -5), white, 1.5)
	for u in _solve_marks.get("horizon", []):
		_marks_layer.draw_circle(image_to_view(u as Vector2), 3.0, Color(0.0, 0.9, 1.0))
	for s in _solve_marks.get("shadows", []):
		var b := image_to_view((s as Array)[0] as Vector2)
		var t := image_to_view((s as Array)[1] as Vector2)
		_marks_layer.draw_line(b, t, Color(1.0, 0.9, 0.2), 2.0)
		_marks_layer.draw_circle(b, 3.0, Color(1.0, 0.9, 0.2))
	for u in _solve_marks.get("pending", []):
		var p := image_to_view(u as Vector2)
		_marks_layer.draw_arc(p, 8.0, 0.0, TAU, 20, Color(1.0, 0.3, 1.0), 2.0)
	_draw_body_track()


## The sun / moon track (slice 5): where the scan FOUND the body (orange ring) against where
## the record's CURRENT pose predicts it (cyan dot, joined by a thin line). The two lists run
## in step; a prediction the lens cannot project is NAN and is left out.
func _draw_body_track() -> void:
	var det: Array = _solve_marks.get("body_detected", [])
	var pre: Array = _solve_marks.get("body_predicted", [])
	var orange := Color(1.0, 0.6, 0.1, 0.95)
	var cyan := Color(0.0, 0.9, 1.0, 0.8)
	var prev := Vector2(NAN, NAN)
	for i in det.size():
		var d := det[i] as Vector2
		if not (is_finite(d.x) and is_finite(d.y)):
			continue
		var a := image_to_view(d)
		_marks_layer.draw_arc(a, 5.0, 0.0, TAU, 16, orange, 1.5)
		if i < pre.size():
			var pr := pre[i] as Vector2
			if is_finite(pr.x) and is_finite(pr.y):
				var b := image_to_view(pr)
				_marks_layer.draw_line(a, b, Color(cyan, 0.45), 1.0)
				_marks_layer.draw_circle(b, 2.0, cyan)
				if is_finite(prev.x):
					_marks_layer.draw_line(prev, b, Color(cyan, 0.35), 1.0)
				prev = b


static func _vec(a: Variant) -> Vector2:
	if a is Vector2:
		return a
	if a is Array or a is PackedFloat64Array or a is PackedFloat32Array:
		if a.size() >= 2:
			return Vector2(float(a[0]), float(a[1]))
	return Vector2(NAN, NAN)


func _residual_colour(norm: float, outlier: bool) -> Color:
	if outlier or norm > ARROW_WARN_PX:
		return C_BAD
	return C_OK if norm <= ARROW_OK_PX else C_WARN


func _draw_residuals() -> void:
	_arrow_count = 0
	var k := 10.0 if arrows_x10 else 1.0
	for e in _residuals:
		var d: Dictionary = e
		var r: Array = d.get("r", [])
		var outlier := bool(d.get("outlier", false))
		match String(d.get("kind", "")):
			RealCamResiduals.POINT, RealCamResiduals.BODY:  # a body is a point at infinity: same arrow
				if r.size() < 2 or not d.has("u") or not d.has("proj"):
					continue
				var u := _vec(d["u"])
				var q := _vec(d["proj"])
				var norm := u.distance_to(q)
				var a := image_to_view(u)
				var b := image_to_view(u + (q - u) * k)
				var c := _residual_colour(norm, outlier)
				_marks_layer.draw_line(a, b, c, 2.0)
				if a.distance_to(b) > 4.0:
					var dir := (b - a).normalized()
					var side := Vector2(-dir.y, dir.x)
					_marks_layer.draw_line(b, b - dir * 6.0 + side * 3.5, c, 2.0)
					_marks_layer.draw_line(b, b - dir * 6.0 - side * 3.5, c, 2.0)
				_marks_layer.draw_circle(a, 2.0, c)
				_arrow_count += 1
			RealCamResiduals.HORIZON:
				if r.is_empty() or not d.has("u"):
					continue
				var u2 := _vec(d["u"])
				var px := float(r[0])
				var a2 := image_to_view(u2)
				var b2 := image_to_view(u2 + Vector2(0.0, px * k))
				var c2 := _residual_colour(absf(px), outlier)
				_marks_layer.draw_line(a2 + Vector2(-6, 0), a2 + Vector2(6, 0), c2, 1.5)
				_marks_layer.draw_line(a2, b2, c2, 2.0)
				_arrow_count += 1
			RealCamResiduals.SHADOW:
				if not d.has("base") or not d.has("fan"):
					continue
				var base := image_to_view(_vec(d["base"]))
				var c3 := _residual_colour(absf(float(r[0])) if not r.is_empty() else 0.0, outlier)
				var fan: Array = d["fan"]
				for i in fan.size():
					var w := 2.0 if i == fan.size() >> 1 else 1.0
					_marks_layer.draw_line(base, image_to_view(_vec(fan[i])), Color(c3, 0.8), w)
				_arrow_count += 1


# -- Pointer ------------------------------------------------------------------------------------

func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if not mb.pressed:
				return
			var dir_sign := 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
			var amount := mb.factor if mb.factor > 0.0 else 1.0
			if mb.ctrl_pressed:
				_zoom_view_about(mb.position, pow(VIEW_WHEEL_STEP, dir_sign * amount))
			else:
				wheel_zoomed.emit(dir_sign * amount, view_to_image(mb.position))
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_MIDDLE:
			if mb.pressed:
				_drag = "pan"
				_pan_from = mb.position
				_pan_centre = _centre
			elif _drag == "pan":
				_drag = ""
			accept_event()
			return
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			grab_focus()
			var img := view_to_image(mb.position)
			if pick_mode:
				picked.emit(img)
				accept_event()
				return
			if tool != "":
				tool_clicked.emit(img)
				accept_event()
				return
			if mode == 4 and absf(mb.position.x - _swipe_view_x()) <= SWIPE_GRAB_PX:
				_drag = "swipe"
			elif mb.alt_pressed:
				_drag = "principal"
			elif mb.shift_pressed:
				_drag = "roll"
			else:
				_drag = "aim"
			_drag_start_img = img
			if _drag != "swipe":
				drag_begun.emit(_drag, img)
			accept_event()
		else:
			if _drag != "" and _drag != "pan":
				var kind := _drag
				_drag = ""
				if kind != "swipe":
					drag_ended.emit(kind)
				accept_event()
	elif e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		if _drag == "pan":
			_fit = false
			_centre = _pan_centre - (mm.position - _pan_from) / _zoom
			_relayout()
			accept_event()
		elif _drag == "swipe":
			var r := image_rect()
			set_swipe((mm.position.x - r.position.x) / maxf(r.size.x, 1.0))
			accept_event()
		elif _drag != "":
			drag_moved.emit(_drag, _drag_start_img, view_to_image(mm.position))
			accept_event()


func _swipe_view_x() -> float:
	var r := image_rect()
	return r.position.x + swipe_x * r.size.x


## Stop a drag in progress (the record changed under it, or the workspace closed).
func cancel_drag() -> void:
	if _drag != "" and _drag != "pan" and _drag != "swipe":
		drag_ended.emit(_drag)
	_drag = ""


func is_dragging() -> bool:
	return _drag != ""


func _zoom_view_about(p: Vector2, factor: float) -> void:
	var q := view_to_image(p)
	_fit = false
	_zoom = clampf(_zoom * factor, RealCamDrag.ZOOM_MIN, RealCamDrag.ZOOM_MAX)
	_centre = RealCamDrag.centre_keeping(q, p, size, _zoom)
	_relayout()
