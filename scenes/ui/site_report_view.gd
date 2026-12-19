extends Control

## The Site Report's live view of the site: the real world seen from above
## through its own camera (a SubViewport sharing the game's world), with the
## report's findings drawn ON the land:
##   wind     the wind rose draped over the site, streaks blowing the way the
##            wind really blows
##   sun      the sun's path over the site for a month (or both solstices and
##            the equinox), the sun moving along it
##   water    the streams that cross the site with their drop, the water that
##            stands above it, and the line of steepest fall
##   systems  what is built here, pinned where it stands
##
## Drag to orbit, Ctrl + wheel (or the buttons) to zoom, double click to start
## the slow turn again. A month strip under the picture drives the rose and the
## sun path; the panel listens to month_changed to light the same month in its
## charts. Nothing here writes to the world.

signal month_changed(month: int)
signal layer_changed(layer: String)
signal event_changed(id: String)

const LAYERS: Array[String] = ["wind", "sun", "water", "systems"]
const LAYER_WORDS := {"wind": "Wind", "sun": "Sun", "water": "Water", "systems": "Built here"}
const LAYER_ICONS := {"wind": "wind", "sun": "sun", "water": "droplet", "systems": "house"}
const MONTHS := SiteReportMetrics.MONTH_ABBR
const MAX_VP_W := 1280
const AUTO_ORBIT_DEG_S := 3.5
const STREAKS := 90
const PLAY_MONTH_S := 1.4

var _main: Node = null
var _loader: Node = null
var _vp: SubViewport = null
var _cam: Camera3D = null
var _tex: TextureRect = null
var _overlay: Control = null
var _chips: Dictionary = {}
var _month_btns: Array = []
var _play_btn: Button = null
var _hint: Label = null
var _readout: Label = null

var _centre := Vector3.ZERO
var _radius := 300.0
var _yaw := deg_to_rad(35.0)
var _pitch := deg_to_rad(42.0)
var _dist := 900.0
var _auto := true
var _dragging := false
var _active := false
var _layer := "wind"
var _month := -1
var _playing := false
var _play_t := 0.0
var _clock := 0.0

var _data: SiteReportData = null
var _survey: Dictionary = {}
var _hydro: Dictionary = {}
var _structures: Array = []

# Rose: what is drawn eases from the last month's rose to the chosen one.
var _rose_from: Dictionary = {}
var _rose_to: Dictionary = {}
var _rose_t := 1.0
var _ring_pts: Array = []          # three draped rings of world points
var _sun_paths: Array = []         # [{label, pts PackedVector3Array (unit dirs), hours, noon_el, day_h}]
var _hover_sector := -1
var _mouse := Vector2(-1, -1)


func setup(main: Node) -> void:
	_main = main
	_loader = main.find_child("TerrainLoader", true, false) if main != null else null
	if _tex != null:
		return
	clip_contents = true
	# PASS: a plain wheel turn goes on to the page's scroll.
	mouse_filter = Control.MOUSE_FILTER_PASS
	custom_minimum_size = Vector2(420, 380)

	_tex = TextureRect.new()
	_tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_tex.stretch_mode = TextureRect.STRETCH_SCALE
	_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_tex)

	_overlay = Control.new()
	_overlay.name = "overlay"
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)

	# Layer chips, top left.
	var chips := HBoxContainer.new()
	chips.name = "layers"
	chips.position = Vector2(10, 10)
	chips.add_theme_constant_override("separation", 6)
	add_child(chips)
	for l in LAYERS:
		var b := Button.new()
		b.name = "layer_%s" % l
		b.text = str(LAYER_WORDS[l])
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		UiIcons.apply(b, str(LAYER_ICONS[l]), "")
		b.text = str(LAYER_WORDS[l])
		UITheme.style_button(b)
		b.pressed.connect(set_layer.bind(l))
		chips.add_child(b)
		_chips[l] = b

	# Zoom buttons, top right.
	var zoom := HBoxContainer.new()
	zoom.name = "zoom"
	zoom.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	zoom.offset_left = -84.0
	zoom.offset_right = -10.0
	zoom.offset_top = 10.0
	zoom.offset_bottom = 40.0
	zoom.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	zoom.add_theme_constant_override("separation", 4)
	add_child(zoom)
	for spec in [["zoom_in", "+", 0.8, "Closer"], ["zoom_out", "−", 1.25, "Further"]]:
		var zb := Button.new()
		zb.name = str(spec[0])
		zb.text = str(spec[1])
		zb.tooltip_text = str(spec[3])
		zb.focus_mode = Control.FOCUS_NONE
		zb.custom_minimum_size = Vector2(32, 30)
		UITheme.style_button(zb)
		zb.pressed.connect(_zoom_by.bind(float(spec[2])))
		zoom.add_child(zb)

	# Month strip along the bottom.
	var strip := HBoxContainer.new()
	strip.name = "months"
	strip.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	strip.offset_left = 10
	strip.offset_right = -10
	strip.offset_top = -40
	strip.offset_bottom = -10
	strip.add_theme_constant_override("separation", 3)
	add_child(strip)
	_play_btn = Button.new()
	_play_btn.name = "play_year"
	_play_btn.focus_mode = Control.FOCUS_NONE
	_play_btn.tooltip_text = "Play the year month by month"
	UiIcons.apply(_play_btn, "play", "Play the year month by month")
	UITheme.style_button(_play_btn)
	_play_btn.pressed.connect(toggle_play)
	strip.add_child(_play_btn)
	for i in range(-1, 12):
		var mb := Button.new()
		mb.name = "month_%d" % i
		mb.text = "Year" if i < 0 else MONTHS[i]
		mb.toggle_mode = true
		mb.focus_mode = Control.FOCUS_NONE
		mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mb.clip_text = true
		mb.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		UITheme.style_button(mb)
		mb.pressed.connect(_on_month_btn.bind(i))
		strip.add_child(mb)
		_month_btns.append(mb)

	_readout = Label.new()
	_readout.name = "readout"
	_readout.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_readout.offset_left = 12
	_readout.offset_right = -12
	_readout.offset_top = -66
	_readout.offset_bottom = -44
	_readout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_readout.clip_text = true
	_readout.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_readout.add_theme_color_override("font_color", UITheme.C_TEXT)
	_readout.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_readout.add_theme_constant_override("outline_size", 4)
	add_child(_readout)

	_hint = Label.new()
	_hint.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_hint.offset_top = 46
	_hint.offset_left = 12
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.text = "Drag to turn · Ctrl + wheel to zoom"
	_hint.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	_hint.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	_hint.add_theme_constant_override("outline_size", 3)
	add_child(_hint)

	_build_event_bar()
	resized.connect(_fit_viewport)
	mouse_exited.connect(func() -> void:
		_mouse = Vector2(-1, -1)
		_hover_sector = -1)
	set_process(false)
	_sync_buttons()


# ---------------------------------------------------------------------------
# The viewport
# ---------------------------------------------------------------------------

## Starts (true) or stops (false) drawing the world. Stopped, the viewport is
## freed: nothing is rendered for a closed report.
func set_active(on: bool) -> void:
	if on == _active:
		return
	_active = on
	set_process(on)
	if on:
		_make_viewport()
		_frame_site()
	else:
		_playing = false
		stop_event()
		if _vp != null:
			_tex.texture = null
			_vp.queue_free()
			_vp = null
			_cam = null


func _make_viewport() -> void:
	if _vp != null:
		return
	var root := get_tree().root
	_vp = SubViewport.new()
	_vp.name = "SiteReportWorld"
	ClimelapseCapture.copy_render_settings(root, _vp, {"msaa": 2, "taa": 0})
	_vp.scaling_3d_scale = 1.0
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.disable_3d = false
	_cam = Camera3D.new()
	_cam.name = "Cam"
	_cam.fov = 38.0
	_cam.near = 1.0
	_cam.far = 20000.0
	var active := root.get_camera_3d()
	if active != null:
		_cam.attributes = active.attributes
		_cam.cull_mask = active.cull_mask
	# The world's own sky and light, without its haze: from this far up the
	# distance fog would grey the whole site out.
	var env: Environment = active.environment if active != null else null
	if env == null and root.world_3d != null:
		env = root.world_3d.environment
	if env != null:
		var clear := env.duplicate() as Environment
		clear.fog_enabled = false
		clear.volumetric_fog_enabled = false
		_cam.environment = clear
	_vp.add_child(_cam)
	add_child(_vp)
	_cam.current = true
	_tex.texture = _vp.get_texture()
	_fit_viewport()


func _fit_viewport() -> void:
	if _vp == null:
		return
	var w := clampi(int(size.x), 64, MAX_VP_W)
	var h := clampi(int(size.y * float(w) / maxf(size.x, 1.0)), 64, MAX_VP_W)
	_vp.size = Vector2i(w, h)


func _gy(x: float, z: float) -> float:
	if _loader != null and is_instance_valid(_loader) and _loader.has_method("ground_height_at"):
		var y := float(_loader.call("ground_height_at", x, z))
		if not is_nan(y):
			return y
	return _centre.y


## Centres on the site marker with the whole site in view.
func _frame_site() -> void:
	var c := SiteCentre.xz(_main)
	var soi := get_node_or_null("/root/SoiService")
	var r := float(soi.call("radius_m")) if soi != null and soi.has_method("radius_m") else 0.0
	_radius = clampf(r if r > 0.0 else 250.0, 120.0, 1500.0)
	_centre = Vector3(c.x, 0.0, c.y)
	_centre.y = _gy(c.x, c.y)
	_dist = _radius * 3.4
	_ring_pts = []
	_place_camera()


func _place_camera() -> void:
	if _cam == null:
		return
	var dir := Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch))
	var eye := _centre + dir * _dist
	# Never under the ground it looks across.
	eye.y = maxf(eye.y, _gy(eye.x, eye.z) + 6.0)
	_cam.far = _dist * 6.0 + 4000.0
	_cam.look_at_from_position(eye, _centre + Vector3(0, _radius * 0.04, 0), Vector3.UP)


func _zoom_by(k: float) -> void:
	_dist = clampf(_dist * k, _radius * 0.9, _radius * 9.0)
	_place_camera()


# ---------------------------------------------------------------------------
# Data
# ---------------------------------------------------------------------------

func set_report(d: SiteReportData, survey: Dictionary, hydro: Dictionary, structures: Array) -> void:
	_data = d
	_survey = survey
	_hydro = hydro
	_structures = structures
	_rose_from = {}
	_rose_to = d.rose_for_month(_month) if d != null else {}
	_rose_t = 1.0
	_rebuild_sun_paths()
	_update_readout()


func radius_m() -> float:
	return _radius


func layer() -> String:
	return _layer


func month() -> int:
	return _month


func is_playing() -> bool:
	return _playing


func set_layer(l: String) -> void:
	if not (l in LAYERS):
		return
	_layer = l
	_sync_buttons()
	_update_readout()
	layer_changed.emit(l)


func set_month(m: int) -> void:
	m = clampi(m, -1, 11)
	if m == _month:
		_sync_buttons()
		return
	_month = m
	if _data != null:
		_rose_from = _current_rose()
		_rose_to = _data.rose_for_month(m)
		_rose_t = 0.0
	_rebuild_sun_paths()
	_sync_buttons()
	_update_readout()
	month_changed.emit(m)


func toggle_play() -> void:
	_playing = not _playing
	_play_t = 0.0
	if _playing and _month < 0:
		set_month(0)
	_sync_buttons()


func _on_month_btn(m: int) -> void:
	_playing = false
	set_month(m)


func _sync_buttons() -> void:
	for l in _chips:
		(_chips[l] as Button).set_pressed_no_signal(l == _layer)
	for i in _month_btns.size():
		(_month_btns[i] as Button).set_pressed_no_signal(i - 1 == _month)
	if _play_btn != null:
		UiIcons.apply(_play_btn, "pause" if _playing else "play", "Play the year month by month")


## Words a check (or the panel) can read: what the view is showing now.
func state() -> Dictionary:
	return {"active": _active, "layer": _layer, "month": _month, "playing": _playing,
		"radius_m": _radius, "has_world": _vp != null and _cam != null, "auto": _auto,
		"yaw": _yaw, "dist": _dist, "streams": (_survey.get("streams", []) as Array).size(),
		"structures": _structures.size(), "sun_paths": _sun_paths.size(),
		"readout": _readout.text if _readout != null else "",
		"viewport_size": _vp.size if _vp != null else Vector2i.ZERO}


# ---------------------------------------------------------------------------
# Frame
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_clock += delta
	if _auto and not _dragging:
		_yaw = fmod(_yaw + deg_to_rad(AUTO_ORBIT_DEG_S) * delta, TAU)
		_place_camera()
	if _rose_t < 1.0:
		_rose_t = minf(_rose_t + delta / 0.6, 1.0)
	if _playing:
		_play_t += delta
		if _play_t >= PLAY_MONTH_S:
			_play_t = 0.0
			set_month((_month + 1) % 12)
	if not _event.is_empty():
		_step_event(delta)
	_overlay.queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.double_click:
				_auto = true
				_frame_site()
			_dragging = mb.pressed
			accept_event()
		elif mb.pressed and mb.ctrl_pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_zoom_by(0.88 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.14)
			accept_event()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		_mouse = mm.position
		if _dragging:
			_auto = false
			_yaw = fmod(_yaw - mm.relative.x * 0.008, TAU)
			_pitch = clampf(_pitch + mm.relative.y * 0.006, deg_to_rad(12.0), deg_to_rad(86.0))
			_place_camera()
			accept_event()


# ---------------------------------------------------------------------------
# Projection helpers
# ---------------------------------------------------------------------------

func _scale() -> Vector2:
	if _vp == null:
		return Vector2.ONE
	return Vector2(_overlay.size.x / float(maxi(_vp.size.x, 1)), _overlay.size.y / float(maxi(_vp.size.y, 1)))


func _to_screen(p: Vector3) -> Vector2:
	return _cam.unproject_position(p) * _scale()


func _ok(p: Vector3) -> bool:
	return not _cam.is_position_behind(p)


func _line3(a: Vector3, b: Vector3, col: Color, w: float = 1.5) -> void:
	if _ok(a) and _ok(b):
		_overlay.draw_line(_to_screen(a), _to_screen(b), col, w, true)


func _poly_line3(pts: PackedVector3Array, col: Color, w: float = 1.5, closed: bool = false) -> void:
	var run := PackedVector2Array()
	for p in pts:
		if _ok(p):
			run.append(_to_screen(p))
		else:
			if run.size() >= 2:
				_overlay.draw_polyline(run, col, w, true)
			run = PackedVector2Array()
	if closed and run.size() >= 2 and pts.size() > 0 and _ok(pts[0]):
		run.append(_to_screen(pts[0]))
	if run.size() >= 2:
		_overlay.draw_polyline(run, col, w, true)


func _text(at: Vector2, s: String, col: Color = UITheme.C_TEXT, size_px: int = UITheme.FONT_SM, centre: bool = true) -> Rect2:
	var f := UITheme.font("medium")
	var sz := f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px)
	var pos := at - Vector2(sz.x * 0.5 if centre else 0.0, -sz.y * 0.3)
	var box := Rect2(pos - Vector2(5, sz.y * 0.85), sz + Vector2(10, 4))
	_overlay.draw_style_box(_label_box(), box)
	_overlay.draw_string(f, pos, s, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, col)
	return box


var _label_sb: StyleBoxFlat = null


func _label_box() -> StyleBoxFlat:
	if _label_sb == null:
		_label_sb = StyleBoxFlat.new()
		_label_sb.bg_color = Color(UITheme.C_BG, 0.72)
		_label_sb.set_corner_radius_all(4)
	return _label_sb


## A point `r` metres from the centre toward compass bearing `deg`, on the ground.
func _ground_at(deg: float, r: float, lift: float = 1.0) -> Vector3:
	var a := deg_to_rad(deg)
	var x := _centre.x + sin(a) * r
	var z := _centre.z - cos(a) * r
	return Vector3(x, _gy(x, z) + lift, z)


# ---------------------------------------------------------------------------
# Overlay
# ---------------------------------------------------------------------------

func _draw_overlay() -> void:
	if _cam == null or _vp == null:
		return
	_draw_compass()
	if not _event.is_empty():
		_draw_event()
		return
	match _layer:
		"wind": _draw_wind()
		"sun": _draw_sun()
		"water": _draw_water()
		"systems": _draw_systems()
	_draw_you()


func _ensure_rings() -> void:
	if not _ring_pts.is_empty():
		return
	for k in [0.33, 0.66, 1.0]:
		var ring := PackedVector3Array()
		for i in 73:
			ring.append(_ground_at(float(i) * 5.0, _rose_r() * float(k)))
		_ring_pts.append(ring)


func _rose_r() -> float:
	return _radius * 0.92


func _draw_compass() -> void:
	_ensure_rings()
	var outer: PackedVector3Array = _ring_pts[2]
	_poly_line3(outer, Color(1, 1, 1, 0.55), 1.5)
	for spec in [[0.0, "N"], [90.0, "E"], [180.0, "S"], [270.0, "W"]]:
		var p := _ground_at(float(spec[0]), _rose_r() * 1.08, 2.0)
		if _ok(p):
			var is_n := str(spec[1]) == "N"
			_text(_to_screen(p), I18n.t(str(spec[1])), UITheme.C_AMBER if is_n else UITheme.C_TEXT, UITheme.FONT_MD if is_n else UITheme.FONT_SM)


func _draw_you() -> void:
	var player: Variant = _main.get("player") if _main != null else null
	if player is Node3D:
		var pp: Vector3 = (player as Node3D).global_position
		if _ok(pp) and Vector2(pp.x - _centre.x, pp.z - _centre.z).length() < _radius * 2.5:
			var s := _to_screen(pp)
			_overlay.draw_circle(s, 5.0, Color(0, 0, 0, 0.6))
			_overlay.draw_circle(s, 3.5, UITheme.C_PRIMARY)


# --- wind -------------------------------------------------------------------

func _current_rose() -> Dictionary:
	if _rose_to.is_empty():
		return {}
	if _rose_t >= 1.0 or _rose_from.is_empty():
		return _rose_to
	var fa: PackedFloat32Array = _rose_from["freq"]
	var fb: PackedFloat32Array = _rose_to["freq"]
	var ma: PackedFloat32Array = _rose_from["mean_ms"]
	var mb: PackedFloat32Array = _rose_to["mean_ms"]
	if fa.size() != fb.size():
		return _rose_to
	var t := smoothstep(0.0, 1.0, _rose_t)
	var f := PackedFloat32Array()
	var m := PackedFloat32Array()
	for i in fb.size():
		f.append(lerpf(fa[i], fb[i], t))
		m.append(lerpf(ma[i], mb[i], t))
	return {"freq": f, "mean_ms": m}


func _draw_wind() -> void:
	var rose := _current_rose()
	if rose.is_empty():
		return
	var freq: PackedFloat32Array = rose["freq"]
	var mean: PackedFloat32Array = rose["mean_ms"]
	var n := freq.size()
	if n < 4:
		return
	var fmax := 0.0001
	var smax := 0.5
	for i in n:
		fmax = maxf(fmax, freq[i])
		smax = maxf(smax, mean[i])
	for k in 2:
		_poly_line3(_ring_pts[k], Color(1, 1, 1, 0.22), 1.0)
	_hover_sector = _sector_under_mouse(n)
	var half_deg := 360.0 / float(n) * 0.42
	var rr := _rose_r()
	for i in n:
		var frac := clampf(freq[i] / fmax, 0.0, 1.0)
		if frac < 0.01:
			continue
		var deg0 := float(i) / float(n) * 360.0
		var col := UITheme.C_PRIMARY.lerp(UITheme.C_ERROR, clampf(mean[i] / smax, 0.0, 1.0))
		if i == _hover_sector:
			col = col.lightened(0.35)
		var poly := PackedVector2Array()
		var all_ok := _ok(_centre)
		poly.append(_to_screen(_centre + Vector3(0, 1.0, 0)))
		for s in 9:
			var p := _ground_at(deg0 - half_deg + 2.0 * half_deg * float(s) / 8.0, rr * frac, 1.5)
			all_ok = all_ok and _ok(p)
			poly.append(_to_screen(p))
		if not all_ok:
			continue
		if Geometry2D.triangulate_polygon(poly).size() >= 3:
			_overlay.draw_colored_polygon(poly, Color(col, 0.50 if i != _hover_sector else 0.72))
		poly.append(poly[0])
		_overlay.draw_polyline(poly, Color(col.lightened(0.3), 0.95), 1.5, true)
	_draw_streaks(freq, mean, smax)
	if _hover_sector >= 0:
		var labels := SiteReportMetrics.sector_labels(n)
		_text(_mouse + Vector2(0, -22), I18n.f("From the {dir}: {pct} of the time, {ms} m/s on average", {
			"dir": labels[_hover_sector], "pct": "%.0f %%" % (freq[_hover_sector] * 100.0),
			"ms": "%.1f" % mean[_hover_sector]}))


## Streaks of air crossing the site, each from a direction drawn by how often
## the wind comes from there, as fast as it blows from there.
func _draw_streaks(freq: PackedFloat32Array, mean: PackedFloat32Array, smax: float) -> void:
	var n := freq.size()
	var total := 0.0
	for v in freq:
		total += v
	if total <= 0.0:
		return
	var rr := _rose_r()
	for k in STREAKS:
		var u := fposmod(float(k) * 0.61803398875, 1.0) * total
		var sector := 0
		var acc := 0.0
		for i in n:
			acc += freq[i]
			if u <= acc:
				sector = i
				break
		var spd := mean[sector]
		if spd <= 0.05:
			continue
		var a := deg_to_rad(float(sector) / float(n) * 360.0 + (fposmod(float(k) * 0.37, 1.0) - 0.5) * 360.0 / float(n))
		# The wind comes FROM bearing a and travels the other way.
		var from_dir := Vector2(sin(a), -cos(a))
		var along := -from_dir
		var side := Vector2(-along.y, along.x)
		var lateral := (fposmod(float(k) * 0.7548776662, 1.0) - 0.5) * 2.0 * rr
		var half := sqrt(maxf(rr * rr - lateral * lateral, 0.0))
		if half < 5.0:
			continue
		var pace := 0.035 + 0.11 * spd / smax
		var ph := fposmod(_clock * pace + float(k) * 0.4142, 1.0)
		var s0 := -half + ph * 2.0 * half
		var seg := rr * (0.05 + 0.12 * spd / smax)
		var p0 := Vector2(_centre.x, _centre.z) + side * lateral + along * s0
		var p1 := p0 + along * seg
		var fade := sin(ph * PI)
		var w0 := Vector3(p0.x, _gy(p0.x, p0.y) + 4.0, p0.y)
		var w1 := Vector3(p1.x, _gy(p1.x, p1.y) + 4.0, p1.y)
		_line3(w0, w1, Color(1, 1, 1, 0.55 * fade), 1.6)


func _sector_under_mouse(n: int) -> int:
	if _mouse.x < 0.0 or _cam == null:
		return -1
	var vp_pos := _mouse / _scale()
	var o := _cam.project_ray_origin(vp_pos)
	var d := _cam.project_ray_normal(vp_pos)
	if absf(d.y) < 1e-4:
		return -1
	var t := (_centre.y - o.y) / d.y
	if t <= 0.0:
		return -1
	var hit := o + d * t
	var v := Vector2(hit.x - _centre.x, hit.z - _centre.z)
	if v.length() > _rose_r() or v.length() < _rose_r() * 0.04:
		return -1
	return SiteReportMetrics.windrose_sector_index(rad_to_deg(atan2(v.x, -v.y)), n)


# --- sun --------------------------------------------------------------------

func _rebuild_sun_paths() -> void:
	_sun_paths = []
	if _data == null or _main == null:
		return
	var clock: Variant = _main.get("clock")
	if clock == null or not (clock as Object).has_method("abs_hours_to_julian_day_utc"):
		return
	var months: Array = [_month + 1] if _month >= 0 else [6, 3, 12]
	for m in months:
		var pts := PackedVector3Array()
		var hours := PackedFloat32Array()
		var noon_el := -90.0
		var day_h := 0.0
		for q in 97:
			var h := float(q) * 0.25
			var abs_h := SiteReportMetrics.date_to_abs_hours(_data.year, int(m), 21, minf(h, 23.99))
			var jd := float((clock as Object).call("abs_hours_to_julian_day_utc", abs_h))
			var sp := SolarPosition.get_position(_data.latitude, _data.longitude, jd)
			var el := float(sp.get("elevation_deg", -90.0))
			if el <= 0.0:
				continue
			pts.append(SolarPosition.direction_from_horizon(float(sp.get("azimuth_deg", 180.0)), el))
			hours.append(h)
			noon_el = maxf(noon_el, el)
			day_h += 0.25
		_sun_paths.append({"label": "%s 21" % MONTHS[int(m) - 1], "pts": pts, "hours": hours,
			"noon_el": noon_el, "day_h": day_h})


func _draw_sun() -> void:
	var dome := _rose_r()
	var base := _centre + Vector3(0, 1.0, 0)
	# A faint dome rib north-south and east-west so the arcs read as overhead.
	for bearing in [0.0, 90.0]:
		var rib := PackedVector3Array()
		for i in 37:
			var e := deg_to_rad(float(i) * 5.0)
			var a := deg_to_rad(float(bearing))
			rib.append(base + Vector3(sin(a) * cos(e), sin(e), -cos(a) * cos(e)) * dome)
		_poly_line3(rib, Color(1, 1, 1, 0.12), 1.0)
	for pi in _sun_paths.size():
		var path: Dictionary = _sun_paths[pi]
		var dirs: PackedVector3Array = path["pts"]
		if dirs.size() < 2:
			continue
		var main_path := pi == 0
		var col := UITheme.C_GOLD if main_path else Color(UITheme.C_GOLD, 0.55)
		var world := PackedVector3Array()
		for d in dirs:
			world.append(base + d * dome)
		_poly_line3(world, col, 3.0 if main_path else 1.6)
		var hours: PackedFloat32Array = path["hours"]
		for i in dirs.size():
			var h := hours[i]
			if absf(h - roundf(h)) < 0.01 and int(roundf(h)) % 3 == 0 and _ok(world[i]):
				var s := _to_screen(world[i])
				_overlay.draw_circle(s, 3.0, col)
				if main_path:
					_overlay.draw_string(UITheme.font("regular"), s + Vector2(6, -6), "%d:00" % int(roundf(h)),
						HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, Color(1, 1, 1, 0.9))
		var mid := world[int(dirs.size() / 2.0)]
		if _ok(mid):
			_text(_to_screen(mid) + Vector2(0, -16), I18n.t(str(path["label"])), col, UITheme.FONT_XS)
		if main_path:
			# The sun moving through the day, its ray to the site and the
			# shadow a pole at the centre would throw.
			var f := fposmod(_clock * 0.07, 1.0) * float(dirs.size() - 1)
			var i0 := int(f)
			var i1 := mini(i0 + 1, dirs.size() - 1)
			var dir := dirs[i0].lerp(dirs[i1], f - float(i0)).normalized()
			var sun := base + dir * dome
			if _ok(sun):
				var ss := _to_screen(sun)
				_line3(sun, base, Color(UITheme.C_GOLD, 0.35), 1.5)
				for g in 3:
					_overlay.draw_circle(ss, 18.0 - float(g) * 5.0, Color(1.0, 0.85, 0.35, 0.18 + 0.2 * float(g)))
				_overlay.draw_circle(ss, 6.0, Color(1.0, 0.97, 0.8))
			if dir.y > 0.05:
				var shadow_m := minf(dome * 0.12 / tan(asin(dir.y)), dome * 0.9)
				var tip := Vector3(base.x - dir.x / maxf(Vector2(dir.x, dir.z).length(), 1e-4) * shadow_m, 0.0,
					base.z - dir.z / maxf(Vector2(dir.x, dir.z).length(), 1e-4) * shadow_m)
				tip.y = _gy(tip.x, tip.z) + 1.0
				_line3(base, tip, Color(0.05, 0.07, 0.15, 0.8), 4.0)


# --- water ------------------------------------------------------------------

func _draw_water() -> void:
	var blue := Color(0.35, 0.72, 1.0)
	var streams: Array = _hydro.get("streams", [])
	var by_id := {}
	for s_v in streams:
		by_id[str((s_v as Dictionary).get("id", ""))] = s_v
	var boxes: Array = []
	for s_v in _survey.get("streams", []):
		var s: Dictionary = s_v
		var pts: PackedVector3Array = s.get("pts", PackedVector3Array())
		if pts.size() < 2:
			continue
		var res: Dictionary = by_id.get(str(s.get("id", "")), {})
		var w := clampf(2.0 + log(1.0 + float(res.get("power_w", 0.0))) * 0.6, 2.0, 7.0)
		_poly_line3(pts, Color(blue, 0.9), w)
		# Beads running downhill.
		var downhill := pts[0].y >= pts[pts.size() - 1].y
		for b in 6:
			var ph := fposmod(_clock * 0.25 + float(b) / 6.0, 1.0)
			var fi := (ph if downhill else 1.0 - ph) * float(pts.size() - 1)
			var i0 := int(fi)
			var p := pts[i0].lerp(pts[mini(i0 + 1, pts.size() - 1)], fi - float(i0)) + Vector3(0, 0.5, 0)
			if _ok(p):
				_overlay.draw_circle(_to_screen(p), 3.0, Color(0.85, 0.95, 1.0, 0.95))
		var mid := pts[int(pts.size() / 2.0)]
		if _ok(mid) and boxes.size() < 8:
			var words := I18n.f("{name}: falls {drop} m, about {w}", {"name": str(s.get("name", "Stream")),
				"drop": "%.1f" % float(s.get("drop_m", 0.0)), "w": UiText.num(float(res.get("power_w", 0.0)), "W")})
			_place_label(_to_screen(mid) + Vector2(0, -14), words, blue.lightened(0.4), boxes)
	for b_v in _survey.get("bodies", []):
		var b: Dictionary = b_v
		var poly: PackedVector2Array = b.get("pts", PackedVector2Array())
		var ring := PackedVector3Array()
		for p2 in poly:
			ring.append(Vector3(p2.x, float(b.get("level_y", _centre.y)) + 0.3, p2.y))
		_poly_line3(ring, Color(0.5, 0.9, 1.0, 0.95), 2.0, true)
		var c: Vector2 = b.get("pos", Vector2.ZERO)
		var cp := Vector3(c.x, float(b.get("level_y", _centre.y)) + 1.0, c.y)
		if _ok(cp) and boxes.size() < 14:
			_place_label(_to_screen(cp), I18n.f("{label}: {head} m above the site's low point", {
				"label": str(b.get("label", "Water")), "head": "%.0f" % float(b.get("head_m", 0.0))}),
				Color(0.7, 0.95, 1.0), boxes)
	# The line of steepest fall across the site.
	if bool(_survey.get("known", false)):
		var hi: Vector2 = _survey["high"]
		var lo: Vector2 = _survey["low"]
		var a := Vector3(hi.x, _gy(hi.x, hi.y) + 1.5, hi.y)
		var z := Vector3(lo.x, _gy(lo.x, lo.y) + 1.5, lo.y)
		var line := PackedVector3Array()
		for i in 25:
			var q := hi.lerp(lo, float(i) / 24.0)
			line.append(Vector3(q.x, _gy(q.x, q.y) + 1.5, q.y))
		_poly_line3(line, Color(UITheme.C_AMBER, 0.85), 2.0)
		if _ok(a):
			_overlay.draw_circle(_to_screen(a), 5.0, UITheme.C_AMBER)
			_place_label(_to_screen(a) + Vector2(0, -14), I18n.f("Highest ground: {m} m above the lowest", {
				"m": "%.0f" % float(_survey.get("relief_m", 0.0))}), UITheme.C_AMBER, boxes)
		if _ok(z):
			_overlay.draw_circle(_to_screen(z), 5.0, UITheme.C_AMBER)
			_place_label(_to_screen(z) + Vector2(0, 16), I18n.t("Lowest ground"), UITheme.C_AMBER, boxes)


## Draws a label unless it would land on one already drawn.
func _place_label(at: Vector2, words: String, col: Color, boxes: Array) -> bool:
	var f := UITheme.font("medium")
	var sz := f.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS)
	var want := Rect2(at - Vector2(sz.x * 0.5 + 5, sz.y), sz + Vector2(10, 6))
	if want.position.x < 0 or want.end.x > _overlay.size.x or want.position.y < 40 or want.end.y > _overlay.size.y - 70:
		return false
	for b in boxes:
		if (b as Rect2).intersects(want):
			return false
	boxes.append(_text(at, words, col, UITheme.FONT_XS))
	return true


# --- what is built ----------------------------------------------------------

func _draw_systems() -> void:
	var boxes: Array = []
	var drawn := 0
	for s_v in _structures:
		var s: Dictionary = s_v
		var x := float(s.get("x", 0.0))
		var z := float(s.get("z", 0.0))
		if Vector2(x - _centre.x, z - _centre.z).length() > _radius * 2.0:
			continue
		var foot := Vector3(x, _gy(x, z), z)
		var head := foot + Vector3(0, maxf(_radius * 0.05, 6.0), 0)
		if not _ok(foot) or not _ok(head):
			continue
		var col: Color = s.get("color", UITheme.C_PRIMARY)
		var hs := _to_screen(head)
		_overlay.draw_line(_to_screen(foot), hs, Color(col, 0.8), 1.5, true)
		_overlay.draw_circle(hs, 5.5, Color(0, 0, 0, 0.55))
		_overlay.draw_circle(hs, 4.0, col)
		drawn += 1
		if boxes.size() < 16:
			_place_label(hs + Vector2(0, -12), str(s.get("label", "")), col.lightened(0.35), boxes)
	if drawn == 0:
		_text(_overlay.size * 0.5, I18n.t("Nothing is built on the site yet."), UITheme.C_TEXT_S)


# ---------------------------------------------------------------------------
# Readout line
# ---------------------------------------------------------------------------

func _update_readout() -> void:
	if _readout == null:
		return
	if not _event.is_empty():
		_readout.text = ""
		return
	var when := I18n.t("the whole year") if _month < 0 else I18n.t(MONTHS[_month])
	var words := ""
	match _layer:
		"wind":
			if _data != null and _data.has_weather:
				var rose := _data.rose_for_month(_month)
				var freq: PackedFloat32Array = rose["freq"]
				var best := 0
				for i in freq.size():
					if freq[i] > freq[best]:
						best = i
				var labels := SiteReportMetrics.sector_labels(freq.size())
				var ms := _data.wind_mean_speed_ms if _month < 0 else float(_data.wind_monthly_mean_ms[_month])
				words = I18n.f("Wind over {when}: mostly from the {dir} ({pct}), {ms} m/s on average", {"when": when,
					"dir": labels[best] if best < labels.size() else "?", "pct": "%.0f %%" % (freq[best] * 100.0), "ms": "%.1f" % ms})
			else:
				words = I18n.t("No wind record for this site yet.")
		"sun":
			if not _sun_paths.is_empty():
				var p: Dictionary = _sun_paths[0]
				words = I18n.f("Sun on {label}: {h} h of daylight, {el}° high at noon", {"label": str(p["label"]),
					"h": "%.1f" % float(p["day_h"]), "el": "%.0f" % float(p["noon_el"])})
		"water":
			if bool(_hydro.get("known", false)):
				words = I18n.f("{streams} cross the site, {bodies} above it; the land falls {relief} m", {
					"streams": UiText.count((_hydro.get("streams", []) as Array).size(), "stream"),
					"bodies": UiText.count((_hydro.get("bodies", []) as Array).size(), "body of water", "bodies of water"),
					"relief": "%.0f" % float(_hydro.get("relief_m", 0.0))})
			else:
				words = I18n.t("No terrain to read on this map.")
		"systems":
			words = I18n.f("{n} on the site", {"n": UiText.count(_structures.size(), "thing")})
	_readout.text = words


# ---------------------------------------------------------------------------
# Replaying a recorded day
# ---------------------------------------------------------------------------
# A record from the climate book (ClimateStats.superlatives) shown over the
# site: the sun of that day and hour, a sky, wind in the trees and on the
# ground, rain or snow, and the hours of the day along the bottom. LOOK ONLY.
# While it plays it holds the clock (exclusive claim "site_report_event") on
# that day of THIS year (the sun is the same; the real year's weather archive
# is not fetched), with the simulation's ambient tick suspended; stop_event()
# puts the clock, the sky, the wind and the hazard preview back.

const EVENT_OWNER := "site_report_event"
const EVENT_SPAN_H := 6.0
const EVENT_LOOP_S := 16.0

var _event: Dictionary = {}
var _replay: Dictionary = {}
var _ev_prev_hours := NAN
var _ev_claimed := false
var _ev_t := 0.0
var _ev_hour0 := 11.0
var _ev_hourly: Dictionary = {}
var _ev_saved_view: Array = []
var _ev_bar: PanelContainer = null
var _ev_title: Label = null
var _ev_sub: Label = null
var _ev_note := ""
var _ev_last_hour := -1.0


func _build_event_bar() -> void:
	_ev_bar = PanelContainer.new()
	_ev_bar.name = "event_bar"
	_ev_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_ev_bar.offset_left = 10
	_ev_bar.offset_right = -100
	_ev_bar.offset_top = 48
	_ev_bar.offset_bottom = 104
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(UITheme.C_BG, 0.82)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(8)
	sb.border_width_left = 4
	sb.border_color = UITheme.C_PRIMARY
	_ev_bar.add_theme_stylebox_override("panel", sb)
	_ev_bar.visible = false
	add_child(_ev_bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_ev_bar.add_child(row)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 0)
	row.add_child(col)
	_ev_title = Label.new()
	_ev_title.name = "event_title"
	_ev_title.clip_text = true
	_ev_title.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	_ev_title.add_theme_color_override("font_color", UITheme.C_TEXT)
	col.add_child(_ev_title)
	_ev_sub = Label.new()
	_ev_sub.name = "event_sub"
	_ev_sub.clip_text = true
	_ev_sub.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_ev_sub.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	col.add_child(_ev_sub)
	var stop := Button.new()
	stop.name = "event_stop"
	stop.text = "Back to today"
	stop.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(stop)
	stop.pressed.connect(stop_event)
	row.add_child(stop)


func _graph_view() -> Node:
	return _main.get_node_or_null("UILayer/SystemGraphView") if _main != null else null


func event_id() -> String:
	return str(_event.get("id", ""))


## {id, claimed, hour, deck, hazard, rain, snow, wind_ms, hourly, note}.
func event_state() -> Dictionary:
	return {"id": event_id(), "claimed": _ev_claimed, "hour": _ev_last_hour,
		"deck": str(_replay.get("deck", "")), "hazard": str(_replay.get("hazard", "")),
		"rain": float(_replay.get("rain", 0.0)), "snow": float(_replay.get("snow", 0.0)),
		"wind_ms": float(_replay.get("wind_ms", 0.0)), "hourly": not _ev_hourly.is_empty(),
		"note": _ev_note, "bar": _ev_bar != null and _ev_bar.visible}


## Shows one record over the site. `e` is an entry of ClimateStats.superlatives.
func play_event(e: Dictionary) -> void:
	if e.is_empty() or _main == null or not _active:
		return
	stop_event()
	_event = e.duplicate(true)
	_replay = ClimateStats.replay_for(e, UnitsPref.metric())
	_ev_hourly = {}
	_ev_t = 0.0
	_ev_note = ""
	_playing = false
	_ev_hour0 = clampf(float(_replay.get("hour", 14.0)) - EVENT_SPAN_H * 0.5, 0.0, 24.0 - EVENT_SPAN_H)
	_ev_saved_view = [_pitch, _dist, _auto]
	_pitch = deg_to_rad(24.0)
	_dist = clampf(_radius * 2.3, _radius * 0.9, _radius * 9.0)
	_auto = true
	# The clock: that day of this year, held.
	if _main.has_method("get_absolute_hours") and _main.has_method("push_clock_claim"):
		_ev_prev_hours = float(_main.call("get_absolute_hours"))
		if bool(_main.call("push_clock_claim", EVENT_OWNER, {"time_scale": 0.0}, true)):
			_ev_claimed = true
			var gv := _graph_view()
			if gv != null and gv.has_method("set_ambient_flow_suspended"):
				gv.call("set_ambient_flow_suspended", true)
			if gv != null and gv.has_method("set_people_tick_suspended"):
				gv.call("set_people_tick_suspended", true)
		else:
			_ev_note = I18n.t("Something else is holding the clock, so the sun stays where it is.")
	_set_event_hour(_ev_hour0)
	# Sky, wind, and the look of the weather.
	var sky := _main.get_node_or_null("CloudSky")
	if sky != null and sky.has_method("force_deck"):
		var deck := str(_replay.get("deck", ""))
		sky.call("force_deck", CloudDeck.preset(deck) if deck != "" else CloudDeck.blank())
	var wind := get_node_or_null("/root/VegetationWindDriver")
	if wind != null and wind.has_method("set_override"):
		wind.call("set_override", {"speed": float(_replay.get("wind_ms", 3.0)),
			"gust": float(_replay.get("gust_ms", 5.0)), "from_deg": float(_replay.get("wind_from_deg", 270.0))})
	var xw := get_node_or_null("/root/ExtremeWeather")
	var hz := str(_replay.get("hazard", ""))
	if xw != null and hz != "" and _ev_claimed and xw.has_method("force_hazard"):
		xw.call("force_hazard", hz, float(_replay.get("severity", 0.5)), 24.0)
	# The day hour by hour, when the archive has it.
	var ca := get_node_or_null("/root/ClimateArchive")
	if ca != null and not bool(e.get("whole_year", false)):
		if not ca.is_connected("day_ready", _on_event_day):
			ca.connect("day_ready", _on_event_day)
		ca.call("request_day", e.get("date", []))
	_ev_title.text = "%s: %s" % [I18n.t(str(e.get("title", ""))),
		str(ClimateStats.words_for(str(e.get("kind", "")), float(e.get("value", 0.0)), UnitsPref.metric())[0])]
	_ev_sub.text = "%s · %s" % [str(e.get("when", "")), str(_replay.get("words", ""))]
	var k: Dictionary = ClimateStats.KINDS.get(str(e.get("kind", "")), {})
	(_ev_bar.get_theme_stylebox("panel") as StyleBoxFlat).border_color = k.get("color", UITheme.C_PRIMARY)
	_ev_bar.visible = true
	_hint.visible = false
	_place_camera()
	_update_readout()
	event_changed.emit(event_id())


func stop_event() -> void:
	if _event.is_empty():
		return
	_event = {}
	var xw := get_node_or_null("/root/ExtremeWeather")
	if xw != null and xw.has_method("clear_forced") and str(_replay.get("hazard", "")) != "":
		xw.call("clear_forced")
	var wind := get_node_or_null("/root/VegetationWindDriver")
	if wind != null and wind.has_method("set_override"):
		wind.call("set_override", {})
	if _main != null and is_instance_valid(_main):
		var sky := _main.get_node_or_null("CloudSky")
		if sky != null and sky.has_method("clear_forced"):
			sky.call("clear_forced")
		if _ev_claimed:
			_main.call("pop_clock_claim", EVENT_OWNER)
			if not is_nan(_ev_prev_hours):
				_main.call("set_absolute_hours", _ev_prev_hours)
			var gv := _graph_view()
			if gv != null and gv.has_method("set_ambient_flow_suspended"):
				gv.call("set_ambient_flow_suspended", false)
			if gv != null and gv.has_method("set_people_tick_suspended"):
				gv.call("set_people_tick_suspended", false)
	_ev_claimed = false
	_ev_prev_hours = NAN
	_replay = {}
	_ev_hourly = {}
	if _ev_saved_view.size() == 3:
		_pitch = float(_ev_saved_view[0])
		_dist = float(_ev_saved_view[1])
		_auto = bool(_ev_saved_view[2])
	_ev_saved_view = []
	if _ev_bar != null:
		_ev_bar.visible = false
	if _hint != null:
		_hint.visible = true
	_place_camera()
	_update_readout()
	event_changed.emit("")


func _exit_tree() -> void:
	stop_event()


func _on_event_day(key: String) -> void:
	if _event.is_empty():
		return
	var ca := get_node_or_null("/root/ClimateArchive")
	var date: Array = _event.get("date", [])
	if ca == null or date.size() < 3 or key != "%04d%02d%02d" % [int(date[0]), int(date[1]), int(date[2])]:
		return
	_ev_hourly = ca.call("day_hourly", date)
	# Open on the hours the record was set in.
	var pick := {"hot": "temp", "heat": "temp", "rain": "precip", "snow": "snow", "gust": "gust", "wind": "wind"}
	var kind := str(_event.get("kind", ""))
	if kind in ["cold", "freeze"]:
		var t: PackedFloat32Array = _ev_hourly.get("temp", PackedFloat32Array())
		var bi := ClimateStats.extreme(t, 0, t.size(), false)
		if bi >= 0:
			_ev_hour0 = clampf(float(bi) - 1.0, 0.0, 24.0 - EVENT_SPAN_H)
	elif pick.has(kind):
		var a: PackedFloat32Array = _ev_hourly.get(str(pick[kind]), PackedFloat32Array())
		var bi2 := ClimateStats.extreme(a, 0, a.size(), true)
		if bi2 >= 0:
			_ev_hour0 = clampf(float(bi2) - EVENT_SPAN_H * 0.5, 0.0, 24.0 - EVENT_SPAN_H)
	_ev_t = 0.0


func _event_hour() -> float:
	return _ev_hour0 + EVENT_SPAN_H * clampf(_ev_t / EVENT_LOOP_S, 0.0, 1.0)


func _set_event_hour(hour: float) -> void:
	_ev_last_hour = hour
	if not _ev_claimed:
		return
	var date: Array = _event.get("date", [])
	if date.size() < 3:
		return
	var y := int(_main.get("year")) if _main.get("year") != null else int(date[0])
	var m := int(date[1])
	var d := int(date[2])
	if m == 2 and d == 29 and not ClimateDaily.is_leap(y):
		d = 28
	_main.call("set_absolute_hours", SiteReportMetrics.date_to_abs_hours(y, m, d, hour))


func _step_event(delta: float) -> void:
	_ev_t += delta
	if _ev_t > EVENT_LOOP_S + 2.0:
		_ev_t = 0.0
	var h := _event_hour()
	if absf(h - _ev_last_hour) >= 0.02:
		_set_event_hour(h)


func _hash01(i: int, salt: int) -> float:
	var x := (i * 374761393 + salt * 668265263) & 0x7fffffff
	x = ((x ^ (x >> 13)) * 1274126177) & 0x7fffffff
	return float(x % 10000) / 10000.0


func _draw_event() -> void:
	var sz := _overlay.size
	var warm := float(_replay.get("warm", 0.0))
	var rain := float(_replay.get("rain", 0.0))
	var snow := float(_replay.get("snow", 0.0))
	var wind_ms := float(_replay.get("wind_ms", 3.0))
	var gust_ms := float(_replay.get("gust_ms", wind_ms))
	var from_deg := float(_replay.get("wind_from_deg", 270.0))
	var kind := str(_event.get("kind", ""))
	# Heat and cold as a wash over the picture.
	if kind in ["hot", "heat", "dry"] and warm > 0.2:
		_overlay.draw_rect(Rect2(Vector2.ZERO, sz), Color(1.0, 0.42, 0.1, 0.10 * warm))
		# Heat shimmer: faint rising bands.
		for i in 7:
			var yy := fposmod(sz.y * (0.95 - _hash01(i, 3)) - _clock * (14.0 + 10.0 * _hash01(i, 5)), sz.y)
			_overlay.draw_line(Vector2(0, yy), Vector2(sz.x, yy + 6.0 * sin(_clock + float(i))), Color(1.0, 0.8, 0.5, 0.05), 3.0)
	elif kind in ["cold", "freeze"] or (warm < -0.5 and snow <= 0.0):
		_overlay.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.45, 0.7, 1.0, 0.10))
	# Wind along the ground: streaks travelling downwind, faster and denser with the gusts.
	var to_rad := deg_to_rad(from_deg + 180.0)
	var dirw := Vector3(sin(to_rad), 0.0, -cos(to_rad))
	var n_streak := clampi(int(12.0 + gust_ms * 3.0), 12, 110)
	var span := _radius * 2.4
	for i in n_streak:
		var ox := (_hash01(i, 11) - 0.5) * span
		var oz := (_hash01(i, 17) - 0.5) * span
		var travel := fposmod(_clock * maxf(wind_ms, 1.5) * 4.0 + _hash01(i, 23) * span, span) - span * 0.5
		var side := Vector3(dirw.z, 0.0, -dirw.x)
		var p := _centre + side * ox + dirw * travel + Vector3(0.0, 4.0 + 30.0 * _hash01(i, 29), 0.0) + Vector3(0, oz * 0.0, 0)
		var q := p + dirw * (8.0 + gust_ms * 1.6)
		var edge := 1.0 - absf(travel) / (span * 0.5)
		_line3(p, q, Color(1, 1, 1, 0.10 + 0.28 * edge * clampf(gust_ms / 25.0, 0.2, 1.0)), 1.5)
	# Rain and snow in front of the picture, leaning with the wind as seen from here.
	var cam_right := _cam.global_transform.basis.x
	var lean := clampf(dirw.dot(cam_right) * wind_ms / 14.0, -1.2, 1.2)
	if rain > 0.02 and snow <= 0.02:
		var n := int(60.0 + 420.0 * rain)
		var fall := 900.0 + 500.0 * rain
		var col := Color(0.75, 0.85, 1.0, 0.16 + 0.22 * rain)
		for i in n:
			var x0 := _hash01(i, 31) * (sz.x + 200.0) - 100.0
			var y0 := fposmod(_hash01(i, 37) * sz.y + _clock * fall * (0.8 + 0.4 * _hash01(i, 41)), sz.y + 40.0) - 20.0
			var ln := 12.0 + 22.0 * rain
			_overlay.draw_line(Vector2(x0 + lean * y0 * 0.25, y0), Vector2(x0 + lean * (y0 * 0.25 + ln * 0.5), y0 + ln), col, 1.2)
	if snow > 0.02:
		var ns := int(80.0 + 380.0 * snow)
		for i in ns:
			var sp := 50.0 + 60.0 * _hash01(i, 43)
			var y1 := fposmod(_hash01(i, 47) * sz.y + _clock * sp, sz.y + 20.0) - 10.0
			var x1 := fposmod(_hash01(i, 53) * sz.x + lean * _clock * 90.0 + 14.0 * sin(_clock * 1.3 + float(i)), sz.x)
			var r := 1.2 + 2.2 * _hash01(i, 59)
			_overlay.draw_circle(Vector2(x1, y1), r, Color(1, 1, 1, 0.55 + 0.3 * _hash01(i, 61)))
	# The wind's bearing, as an arrow on the ground through the site.
	var a0 := _centre - dirw * _radius * 0.55 + Vector3(0, 3, 0)
	var a1 := _centre + dirw * _radius * 0.55 + Vector3(0, 3, 0)
	a0.y = _gy(a0.x, a0.z) + 3.0
	a1.y = _gy(a1.x, a1.z) + 3.0
	var kc: Color = (ClimateStats.KINDS.get(kind, {}) as Dictionary).get("color", UITheme.C_PRIMARY)
	if _ok(a0) and _ok(a1):
		_line3(a0, a1, Color(kc, 0.75), 3.0)
		var s1 := _to_screen(a1)
		var back := (_to_screen(a0) - s1).normalized()
		_overlay.draw_colored_polygon(PackedVector2Array([s1, s1 + back.rotated(0.45) * 16.0, s1 + back.rotated(-0.45) * 16.0]), Color(kc, 0.9))
		_text(s1 - back * 26.0, str(ClimateStats.words_for("gust", gust_ms, UnitsPref.metric())[0]), UITheme.C_TEXT, UITheme.FONT_XS)
	_draw_event_hours(kc)


## The hours of the day along the bottom: temperature as a line, rain and snow
## as bars, gusts as a faint line, and where the replay is now.
func _draw_event_hours(kc: Color) -> void:
	var sz := _overlay.size
	var box := Rect2(Vector2(12, sz.y - 150.0), Vector2(sz.x - 24.0, 76.0))
	_overlay.draw_style_box(_label_box(), box.grow(4))
	var f := UITheme.font("medium")
	var now_h := _ev_last_hour
	if _ev_hourly.is_empty():
		_overlay.draw_string(f, box.position + Vector2(8, 22), I18n.t("Loading that day hour by hour…") if _ev_note == "" else _ev_note,
			HORIZONTAL_ALIGNMENT_LEFT, box.size.x - 16.0, UITheme.FONT_XS, UITheme.C_TEXT_S)
	else:
		var temp: PackedFloat32Array = _ev_hourly.get("temp", PackedFloat32Array())
		var pr: PackedFloat32Array = _ev_hourly.get("precip", PackedFloat32Array())
		var gu: PackedFloat32Array = _ev_hourly.get("gust", PackedFloat32Array())
		var tmin := INF
		var tmax := -INF
		var pmax := 0.5
		var gmax := 5.0
		for i in 24:
			if i < temp.size() and not is_nan(temp[i]):
				tmin = minf(tmin, temp[i]); tmax = maxf(tmax, temp[i])
			if i < pr.size() and not is_nan(pr[i]):
				pmax = maxf(pmax, pr[i])
			if i < gu.size() and not is_nan(gu[i]):
				gmax = maxf(gmax, gu[i])
		var cw := box.size.x / 24.0
		for i in 24:
			if i < pr.size() and not is_nan(pr[i]) and pr[i] > 0.0:
				var bh := (box.size.y - 16.0) * pr[i] / pmax
				_overlay.draw_rect(Rect2(box.position.x + float(i) * cw + 2.0, box.end.y - bh, cw - 4.0, bh), Color(0.3, 0.6, 1.0, 0.55))
		if tmax > tmin:
			var pts := PackedVector2Array()
			var gp := PackedVector2Array()
			for i in 24:
				var x := box.position.x + (float(i) + 0.5) * cw
				if i < temp.size() and not is_nan(temp[i]):
					pts.append(Vector2(x, box.end.y - 4.0 - (box.size.y - 20.0) * (temp[i] - tmin) / (tmax - tmin)))
				if i < gu.size() and not is_nan(gu[i]):
					gp.append(Vector2(x, box.end.y - 4.0 - (box.size.y - 20.0) * gu[i] / gmax))
			if gp.size() >= 2:
				_overlay.draw_polyline(gp, Color(0.6, 0.95, 0.9, 0.45), 1.5, true)
			if pts.size() >= 2:
				_overlay.draw_polyline(pts, Color(1.0, 0.6, 0.35, 0.95), 2.0, true)
			_overlay.draw_string(f, box.position + Vector2(4, 12), _ev_temp(tmax), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, Color(1.0, 0.7, 0.45))
			_overlay.draw_string(f, Vector2(box.position.x + 4, box.end.y - 4), _ev_temp(tmin), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, Color(1.0, 0.7, 0.45))
		for hh in [0, 6, 12, 18]:
			_overlay.draw_string(f, Vector2(box.position.x + float(hh) * cw + 2.0, box.position.y - 6.0), "%02d:00" % hh,
				HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, Color(1, 1, 1, 0.6))
	if now_h >= 0.0:
		var nx := box.position.x + box.size.x * now_h / 24.0
		_overlay.draw_line(Vector2(nx, box.position.y), Vector2(nx, box.end.y), Color(kc, 0.95), 2.0)
		_text(Vector2(nx, box.position.y - 8.0), "%02d:%02d" % [int(now_h), int(fmod(now_h, 1.0) * 60.0)], UITheme.C_TEXT, UITheme.FONT_XS)


func _ev_temp(c: float) -> String:
	return "%.0f °C" % c if UnitsPref.metric() else "%.0f °F" % (c * 1.8 + 32.0)
