extends PanelContainer

## The first arrival's objective card (F-041 P4): four goals that tick
## themselves off, and one nudge when a need runs short. Never modal: it sits
## in the HUD's bottom-left column above the timeline, beside the needs strip.
## Hiding it leaves a small "Goals 2 / 4" button that brings it back.
##
## It fits the room the HUD gives it: the full card (each goal with a line
## under it, and the nudge), else a brief one (the goal names and the nudge),
## else only the Goals button, whose tooltip lists the goals. A short screen
## (720p with a tall timeline) leaves only the button; clicking it opens the
## full card over the column above until the pointer has been off it a moment.
## When the column has no room even for the button (a short window with the
## settlement view's untuckable panels down the left), the card moves to the
## top-centre chip row as its button, and back when the window is resized.
##
## The card only draws what it is given: FirstArrivalRuntime gathers the world
## once a second and calls set_view({rows: [{id, title, line, done}], done_n,
## total, nudge: {kind, text, level}}). Made by FirstArrivalRuntime.

signal hidden_changed(hidden: bool)

const HUD_ID := "first_arrival_goals"
const W := 300.0
const FULL := "full"
const BRIEF := "brief"
const BUTTON := "button"
const PEEK_LINGER_S := 1.5

var _head: HBoxContainer = null
var _full: VBoxContainer = null
var _brief: VBoxContainer = null
var _compact: Button = null
var _hidden := false
var _form := FULL
var _peek := false
var _peek_off := 0.0
var _region := "bottom_left"
## The height of the room the HUD gave the card last (bottom-left column).
var _room_h := INF
var _sig := ""
var _view: Dictionary = {}


func _ready() -> void:
	name = "ArrivalObjectiveCard"
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_theme_stylebox_override("panel", UITheme.panel_style())
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	add_child(root)

	_head = HBoxContainer.new()
	_head.name = "goals_head"
	_head.add_theme_constant_override("separation", 6)
	root.add_child(_head)
	var title := Label.new()
	title.text = "Your first week"
	title.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_head.add_child(title)
	var hide_btn := IconButton.make("x", "Hide the goals (they keep ticking)", func() -> void: set_hidden(true))
	hide_btn.name = "goals_hide"
	_head.add_child(hide_btn)

	_full = VBoxContainer.new()
	_full.name = "goals_full"
	_full.add_theme_constant_override("separation", 4)
	root.add_child(_full)
	_brief = VBoxContainer.new()
	_brief.name = "goals_brief"
	_brief.add_theme_constant_override("separation", 2)
	_brief.visible = false
	root.add_child(_brief)

	_compact = Button.new()
	_compact.name = "goals_show"
	_compact.focus_mode = Control.FOCUS_NONE
	_compact.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	UiIcons.apply(_compact, "list", "Show the goals", 14)
	_compact.pressed.connect(_on_compact_pressed)
	_compact.visible = false
	root.add_child(_compact)

	_register("bottom_left")
	get_viewport().size_changed.connect(func() -> void:
		if _region != "bottom_left":
			_register("bottom_left"))
	_apply_form(BUTTON if _hidden else FULL)


## Not tuckable: the HUD folds the top-left panels first, and the card then
## fits what is left (place below). Highest order in the column, so it is
## placed LAST and takes only the room the other panels leave.
func _register(region: String) -> void:
	_region = region
	HudLayout.register(self, HUD_ID, region, {"order": 30 if region == "bottom_left" else 8,
		"priority": 4, "tuckable": false,
		"size": func() -> Vector2: return _wanted_size(),
		"place": func(r: Rect2) -> void: _place(r)})


func region() -> String:
	return _region


func _exit_tree() -> void:
	HudLayout.unregister(HUD_ID)


func is_goals_hidden() -> bool:
	return _hidden


func is_peeking() -> bool:
	return _peek


## The Goals button: show the card. It opens over its column (a peek, until
## the pointer has been off it a moment) only when the column has no room for
## the whole card; with room it simply stands in its place again.
func _on_compact_pressed() -> void:
	_peek = _region != "bottom_left" or _form_size(FULL).y > _room_h + 0.5
	_peek_off = 0.0
	if _hidden:
		set_hidden(false)
	else:
		_relayout()


## A peek ends once the pointer has been off the card for a moment.
func _process(delta: float) -> void:
	if not _peek:
		return
	if get_global_rect().has_point(get_global_mouse_position()):
		_peek_off = 0.0
		return
	_peek_off += delta
	if _peek_off >= PEEK_LINGER_S:
		_peek = false
		_relayout()


## Which form is on screen: "full", "brief" or "button".
func form() -> String:
	return _form


func set_hidden(on: bool) -> void:
	if on == _hidden:
		return
	_hidden = on
	if on:
		_peek = false
	_apply_form(BUTTON if on else FULL)
	hidden_changed.emit(on)
	_relayout()


func view() -> Dictionary:
	return _view


## What the card shows. Rebuilt only when the text changes.
func set_view(v: Dictionary) -> void:
	_view = v
	var sig := JSON.stringify(v)
	if sig == _sig:
		return
	_sig = sig
	_fill(_full, true)
	_fill(_brief, false)
	_refresh_compact()
	_relayout()


func _fill(box: VBoxContainer, lines: bool) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	for r: Dictionary in _view.get("rows", []):
		box.add_child(_row(r, lines))
	var nudge: Dictionary = _view.get("nudge", {})
	if nudge.is_empty():
		return
	var col := UITheme.C_ERROR if str(nudge.get("level", "")) == "critical" else UITheme.C_AMBER
	var nb := PanelContainer.new()
	nb.name = "goals_nudge_box"
	nb.add_theme_stylebox_override("panel", UITheme.chip_style(Color(col.r, col.g, col.b, 0.14)))
	var l := Label.new()
	l.name = "goals_nudge"
	l.text = str(nudge.get("text", ""))
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(W - 32.0, 0.0)
	l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	l.add_theme_color_override("font_color", col)
	nb.add_child(l)
	box.add_child(nb)


func _row(r: Dictionary, with_line: bool) -> Control:
	var done := bool(r.get("done", false))
	var row := HBoxContainer.new()
	row.name = "goal_%s" % str(r.get("id", ""))
	row.add_theme_constant_override("separation", 8)
	row.set_meta("done", done)
	var mark := TextureRect.new()
	mark.texture = UiIcons.icon("circle-check" if done else "circle-dot", 16)
	mark.modulate = UITheme.C_GREEN if done else UITheme.C_TEXT_M
	mark.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	mark.custom_minimum_size = Vector2(18, 18)
	mark.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(mark)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(col)
	var t := Label.new()
	t.text = str(r.get("title", ""))
	t.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	t.add_theme_color_override("font_color", UITheme.C_TEXT_M if done else UITheme.C_TEXT)
	col.add_child(t)
	var line := str(r.get("line", ""))
	if with_line and not line.is_empty():
		var l := Label.new()
		l.text = line
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(W - 60.0, 0.0)
		l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		l.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		col.add_child(l)
	return row


# --- fitting the room ----------------------------------------------------------------

## The card's own padding (the panel's content margins), top + bottom and sides.
func _pad() -> Vector2:
	var sb := get_theme_stylebox("panel")
	if sb == null:
		return Vector2.ZERO
	return Vector2(sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT),
		sb.get_margin(SIDE_TOP) + sb.get_margin(SIDE_BOTTOM))


## The card's height in one form (measured even while that form is hidden).
func _form_size(f: String) -> Vector2:
	var pad := _pad()
	if f == BUTTON:
		return _compact.get_combined_minimum_size() + pad
	var body: Control = _full if f == FULL else _brief
	var h := _head.get_combined_minimum_size()
	var b := body.get_combined_minimum_size()
	return Vector2(maxf(maxf(h.x, b.x), W), h.y + 6.0 + b.y) + pad


func _wanted_size() -> Vector2:
	if _region != "bottom_left" and not _peek:
		return _form_size(BUTTON)
	return _form_size(BUTTON if _hidden else FULL)


## The HUD's rect for the card: the largest form that fits it, bottom-aligned.
func _place(r: Rect2) -> void:
	if _region == "bottom_left" and r.size.y + 0.5 < _form_size(BUTTON).y:
		call_deferred("_register", "top_center")
		return
	if _region == "bottom_left":
		_room_h = r.size.y
	var f := BUTTON
	if _peek and not _hidden:
		f = FULL
	elif not _hidden and _region == "bottom_left":
		for cand in [FULL, BRIEF]:
			if _form_size(cand).y <= r.size.y + 0.5:
				f = cand
				break
	_apply_form(f)
	var s := _form_size(f)
	s.x = minf(s.x, maxf(r.size.x, s.x if f == BUTTON else 0.0))
	set_anchors_preset(Control.PRESET_TOP_LEFT, true)
	size = s
	# Bottom-aligned in its column; top-aligned in the chip row.
	global_position = Vector2(r.position.x, r.end.y - s.y if _region == "bottom_left" else r.position.y)


func _apply_form(f: String) -> void:
	_form = f
	if _head == null:
		return
	_head.visible = f != BUTTON
	_full.visible = f == FULL
	_brief.visible = f == BRIEF
	_compact.visible = f == BUTTON
	_refresh_compact()


func _relayout() -> void:
	reset_size()
	var h := HudLayout.get_hud()
	if h != null:
		h.queue_layout()


func _refresh_compact() -> void:
	if _compact == null:
		return
	var nudge: Dictionary = _view.get("nudge", {})
	_compact.text = "Goals %d / %d" % [int(_view.get("done_n", 0)), int(_view.get("total", 4))]
	var col := UITheme.C_TEXT
	if not nudge.is_empty():
		col = UITheme.C_ERROR if str(nudge.get("level", "")) == "critical" else UITheme.C_AMBER
	_compact.add_theme_color_override("font_color", col)
	var tip: Array = []
	if not nudge.is_empty():
		tip.append(str(nudge.get("text", "")))
	for r: Dictionary in _view.get("rows", []):
		tip.append("%s %s" % ["✓" if bool(r.get("done", false)) else "○", str(r.get("title", ""))])
	if _hidden:
		tip.append("Click to show the goals.")
	_compact.tooltip_text = "\n".join(PackedStringArray(tip))
