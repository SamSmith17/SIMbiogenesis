extends PanelContainer

## One station for every arena. The hue changes; the layout does not.
## Scored flows show closure, days of stock, the window's supply, and the
## one item to open. Structure and Information are present and not closed:
## no percent, no invented day count.

const CARD_W := 480.0
const TRACE_H := 120.0
const TURN_MS := 4000.0

var _view: Node = null
var _domain := ""
var _item_id := ""
var _hue := ArenaPalette.CENTER
var _stall := false
var _hold_phase := -1.0
var _trace_pts := PackedVector2Array()
var _trace_frac := true
var _face: Control = null
var _field: StyleBoxFlat
var _arrow := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])

var _accent: ColorRect
var _mark: Control
var _title: Label
var _status: Label
var _hero: Control
var _closure: Label
var _closed: Label
var _autonomy: Label
var _note: Label
var _aside: Label
var _facts: Control
var _fact_cap: Array[Label] = []
var _fact_val: Array[Label] = []
var _trace_block: Control
var _trace_cap: Label
var _trace: Control
var _trace_ago: Label
var _trace_now: Label
var _why: Label
var _worst: Button


func _ready() -> void:
	name = "ArenaStation"
	z_index = 2
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)
	_field = StyleBoxFlat.new()
	_field.bg_color = ArenaPalette.FIELD
	_field.set_corner_radius_all(16)
	_field.border_color = Color(1, 1, 1, 0.08)
	_field.set_border_width_all(1)
	_field.content_margin_left = 0.0
	_field.content_margin_right = 22.0
	_field.content_margin_top = 18.0
	_field.content_margin_bottom = 18.0
	add_theme_stylebox_override("panel", _field)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	add_child(row)
	_accent = ColorRect.new()
	_accent.custom_minimum_size = Vector2(4, 0)
	_accent.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_accent)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 14)
	row.add_child(box)
	box.add_child(_build_header())
	box.add_child(_build_hero())
	_note = _label(box, 18, "medium")
	_note.name = "Note"
	_aside = _label(box, 15, "")
	_aside.name = "Aside"
	_aside.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_aside.add_theme_color_override("font_color", UITheme.C_TEXT)
	box.add_child(_build_facts())
	box.add_child(_build_trace())
	_why = _label(box, 13, "")
	_why.name = "Why"
	_why.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	_worst = Button.new()
	_worst.name = "Worst"
	_worst.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_worst.custom_minimum_size = Vector2(0, 48)
	_worst.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_worst.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	UITheme.style_button(_worst)
	_worst.pressed.connect(_open_worst)
	box.add_child(_worst)


func bind(view: Node) -> void:
	_view = view


## Place the card in the open area. It sizes to its contents, up to CARD_W,
## and never stretches into the empty field.
func fit_into(at: Vector2, avail: Vector2) -> void:
	var w := minf(CARD_W, maxf(avail.x, 40.0))
	if not is_equal_approx(custom_minimum_size.x, w):
		custom_minimum_size = Vector2(w, 0)
	var trace_h := TRACE_H
	var traced := _trace_block != null and _trace_block.visible
	if traced:
		_trace.custom_minimum_size = Vector2(0, trace_h)
	var h := get_combined_minimum_size().y
	if traced and h > avail.y:
		trace_h = maxf(72.0, trace_h - (h - avail.y))
		_trace.custom_minimum_size = Vector2(0, trace_h)
		h = get_combined_minimum_size().y
	position = at
	size = Vector2(w, minf(maxf(h, 1.0), maxf(avail.y, 1.0)))


func show_arena(domain: String, ring: Dictionary, item: Dictionary, slice: Dictionary,
		channel: Dictionary = {}, phase: float = -1.0) -> void:
	_domain = domain
	_hue = ring.get("hue", ArenaPalette.hue(domain))
	_stall = bool(ring.get("stall", false))
	_hold_phase = phase
	_title.text = I18n.t(ArenaPalette.display_name(domain))
	_title.add_theme_color_override("font_color", _hue)
	_status.add_theme_color_override("font_color", _hue)
	_accent.color = _hue
	_field.border_color = Color(_hue.r, _hue.g, _hue.b, 0.45)
	var scored := bool(ring.get("scored", false))
	_hero.visible = scored
	_facts.visible = scored and not channel.is_empty()
	_note.visible = not scored
	_aside.visible = not scored
	_trace_block.visible = scored
	_why.visible = false
	_worst.visible = false
	_item_id = ""
	if scored:
		_status.text = I18n.t(_status_key(str(ring.get("status", ""))))
		var pct := int(round(float(ring.get("closure_pct", 0.0)) * 100.0))
		_closure.text = "%d%%" % pct
		_closure.add_theme_color_override("font_color", _hue)
		_autonomy.text = _stock_line(float(ring.get("autonomy_days", 0.0)))
		_fill_facts(domain, channel)
		_set_trace(slice, domain)
		if not item.is_empty():
			_item_id = str(item.get("id", ""))
			_why.text = I18n.t(_why_key(str(item.get("why", ""))))
			_why.visible = not _why.text.is_empty()
			_worst.text = str(item.get("name", _item_id))
			_worst.visible = true
	else:
		_status.text = I18n.t("Present")
		_note.text = I18n.t("Not closed yet")
		_note.add_theme_color_override("font_color", _hue)
		_aside.text = I18n.t(_unscored_line(domain))
	if _mark != null:
		_mark.queue_redraw()
	visible = true


func body_text() -> String:
	var parts: PackedStringArray = PackedStringArray()
	_collect_text(self, parts)
	return "\n".join(parts)


func worst_id() -> String:
	return _item_id


func dismiss_faceplate() -> bool:
	if _face != null and is_instance_valid(_face) and _face.visible:
		_face.call("dismiss")
		return true
	return false


func _process(_dt: float) -> void:
	if visible and _mark != null:
		_mark.queue_redraw()


func _build_header() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	_mark = Control.new()
	_mark.name = "Mark"
	_mark.custom_minimum_size = Vector2(44, 44)
	_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mark.draw.connect(_draw_mark)
	row.add_child(_mark)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title = _label(col, 26, "semibold")
	_title.name = "Title"
	_status = _label(col, 14, "medium")
	_status.name = "Status"
	row.add_child(col)
	return row


func _build_hero() -> Control:
	_hero = VBoxContainer.new()
	_hero.name = "Hero"
	_hero.add_theme_constant_override("separation", 0)
	_closure = _label(_hero, 44, "semibold", true)
	_closure.name = "Closure"
	_closed = _label(_hero, 14, "medium")
	_closed.name = "Closed"
	_closed.text = I18n.t("closed")
	_closed.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_autonomy = _label(_hero, 15, "")
	_autonomy.name = "Autonomy"
	_autonomy.add_theme_color_override("font_color", UITheme.C_TEXT)
	return _hero


func _build_facts() -> Control:
	_facts = VBoxContainer.new()
	_facts.name = "Facts"
	_facts.add_theme_constant_override("separation", 6)
	for i in 3:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 12)
		var cap := _label(line, 14, "")
		cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cap.add_theme_color_override("font_color", UITheme.C_TEXT_M)
		var val := _label(line, 15, "semibold", true)
		val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		val.add_theme_color_override("font_color", UITheme.C_TEXT)
		_fact_cap.append(cap)
		_fact_val.append(val)
		_facts.add_child(line)
	return _facts


func _build_trace() -> Control:
	var wrap := VBoxContainer.new()
	_trace_block = wrap
	wrap.add_theme_constant_override("separation", 4)
	var head := HBoxContainer.new()
	_trace_cap = _label(head, 12, "")
	_trace_cap.name = "TraceCaption"
	_trace_cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_trace_cap.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	wrap.add_child(head)
	_trace = Control.new()
	_trace.name = "Trace"
	_trace.custom_minimum_size = Vector2(0, TRACE_H)
	_trace.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_trace.draw.connect(_draw_trace)
	wrap.add_child(_trace)
	var axis := HBoxContainer.new()
	_trace_ago = _label(axis, 11, "")
	_trace_ago.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_trace_ago.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	_trace_ago.text = I18n.t("24 h ago")
	_trace_now = _label(axis, 11, "")
	_trace_now.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	_trace_now.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_trace_now.text = I18n.t("Now")
	wrap.add_child(axis)
	return wrap


func _fill_facts(domain: String, channel: Dictionary) -> void:
	var unit := str(channel.get("unit", ""))
	var caps: PackedStringArray
	var vals: PackedFloat32Array
	if domain == "waste":
		caps = PackedStringArray([
			I18n.t("Produced"), I18n.t("Taken back"), I18n.t("Room left")])
		vals = PackedFloat32Array([
			float(channel.get("demand", 0.0)),
			float(channel.get("supply_local", 0.0)),
			float(channel.get("stock", 0.0))])
	else:
		caps = PackedStringArray([
			I18n.t("Made here"), I18n.t("Brought in"), I18n.t("On hand")])
		vals = PackedFloat32Array([
			float(channel.get("supply_local", 0.0)),
			float(channel.get("supply_import", 0.0)),
			float(channel.get("stock", 0.0))])
	for i in 3:
		_fact_cap[i].text = caps[i]
		_fact_val[i].text = _qty(vals[i], unit)
		_fact_val[i].add_theme_color_override("font_color", _hue)


func _set_trace(slice: Dictionary, domain: String) -> void:
	_trace_cap.text = I18n.t("Charge, last 24 hours" if domain == "energy" else "Level, last 24 hours")
	var vals: Variant = slice.get("values", PackedFloat32Array())
	if not (vals is PackedFloat32Array) or (vals as PackedFloat32Array).size() < 2:
		_trace_pts = PackedVector2Array()
		_trace.visible = false
		_trace_cap.text = I18n.t("No history yet")
		_trace_ago.visible = false
		_trace_now.visible = false
		return
	var src := vals as PackedFloat32Array
	var step := maxi(1, int(ceil(float(src.size()) / 48.0)))
	var pts := PackedVector2Array()
	var i := 0
	var hi := 0.0
	while i < src.size():
		pts.append(Vector2(float(i), src[i]))
		hi = maxf(hi, src[i])
		i += step
	var last := src.size() - 1
	if int(pts[pts.size() - 1].x) != last:
		pts.append(Vector2(float(last), src[last]))
		hi = maxf(hi, src[last])
	_trace_pts = pts
	_trace_frac = hi <= 1.05
	_trace.visible = true
	_trace.custom_minimum_size = Vector2(0, TRACE_H)
	_trace_ago.visible = true
	_trace_now.visible = true
	_trace.queue_redraw()


func _draw_trace() -> void:
	var rect := Rect2(Vector2(2, 8), _trace.size - Vector2(4, 12))
	if rect.size.x < 8.0 or rect.size.y < 8.0:
		return
	var frame := Color(1, 1, 1, 0.06)
	_trace.draw_rect(rect, frame, false, 1.0)
	var base_y := rect.end.y
	_trace.draw_line(Vector2(rect.position.x, base_y), Vector2(rect.end.x, base_y),
			Color(1, 1, 1, 0.12), 1.0)
	if _trace_pts.size() < 2:
		return
	var x1 := _trace_pts[_trace_pts.size() - 1].x
	var hi := 1.0 if _trace_frac else maxf(_trace_pts[0].y, 0.001)
	if not _trace_frac:
		for p in _trace_pts:
			hi = maxf(hi, p.y)
	if _trace_frac:
		var mid_y := rect.end.y - 0.5 * rect.size.y
		_trace.draw_line(Vector2(rect.position.x, mid_y), Vector2(rect.end.x, mid_y),
				Color(1, 1, 1, 0.08), 1.0)
	var screen := PackedVector2Array()
	for p in _trace_pts:
		var x := rect.position.x + (p.x / maxf(x1, 1.0)) * rect.size.x
		var y := rect.end.y - (p.y / hi) * rect.size.y
		screen.append(Vector2(x, clampf(y, rect.position.y, rect.end.y)))
	var fill := PackedVector2Array()
	fill.append_array(screen)
	fill.append(Vector2(screen[screen.size() - 1].x, base_y))
	fill.append(Vector2(screen[0].x, base_y))
	_trace.draw_colored_polygon(fill, Color(_hue.r, _hue.g, _hue.b, 0.16))
	var col := Color(_hue.r, _hue.g, _hue.b, 0.95)
	for i in range(1, screen.size()):
		_trace.draw_line(screen[i - 1], screen[i], col, 2.0, true)
	_trace.draw_circle(screen[screen.size() - 1], 3.5, col)


func _draw_mark() -> void:
	var c := _mark.size * 0.5
	var radius := minf(_mark.size.x, _mark.size.y) * 0.36
	if radius < 2.0:
		return
	var col := _hue
	var width := maxf(radius * 0.22, 2.0)
	var phase := _ui_phase()
	if _stall and _hold_phase >= 0.0:
		phase = _hold_phase
	var gap := 0.55
	var a0 := phase + gap * 0.5
	var a1 := phase + TAU - gap * 0.5
	_mark.draw_arc(c, radius, a0, a1, 32, col, width, true)
	var tip := c + Vector2.from_angle(a1) * radius
	var fwd := Vector2.from_angle(a1 + PI * 0.5)
	var side := Vector2.from_angle(a1)
	var ah := width * 1.6
	_arrow[0] = tip + fwd * ah
	_arrow[1] = tip - fwd * ah * 0.15 + side * ah * 0.7
	_arrow[2] = tip - fwd * ah * 0.15 - side * ah * 0.7
	_mark.draw_colored_polygon(_arrow, col)


func _open_worst() -> void:
	if _view == null or _item_id.is_empty() or not _view.has_method("arena_faceplate"):
		return
	var d: Dictionary = _view.call("arena_faceplate", _item_id)
	if d.is_empty():
		d = {"id": _item_id, "title": _worst.text, "subtitle": "", "state": "",
			"lines": [], "buttons": []}
	if _face == null or not is_instance_valid(_face):
		_face = PanelContainer.new()
		_face.set_script(load("res://scenes/ui/scada/faceplate.gd"))
		_face.name = "ArenaFaceplate"
		add_child(_face)
	_face.set("touch", DisplayServer.is_touchscreen_available())
	_face.call("show_for", d, _worst.get_global_rect().get_center())


## Litres at a million or more stay in words. UiText would write "ML",
## which reads as millilitres.
func _qty(x: float, unit: String) -> String:
	if unit == "L" and absf(x) >= 1.0e6 and absf(x) < 1.0e9:
		return I18n.f("{n} million L", {"n": UiText.num(x / 1.0e6, "")})
	return UiText.num(x, unit)


func _stock_line(days: float) -> String:
	# 99 days is the "no daily draw" sentinel, not a measured stock.
	if days >= 98.5:
		return I18n.t("Stock is not the limit")
	if days < 0.05:
		return I18n.t("Stock is out")
	return I18n.f("{stock} of stock", {"stock": UiText.count(days, "day")})


func _status_key(status: String) -> String:
	match status:
		"idle":
			return "Not in use"
		"ok":
			return "Holding"
		"warn":
			return "Low"
		"critical":
			return "Stalled"
		_:
			return "Present"


func _why_key(why: String) -> String:
	match why:
		"short":
			return "Short of it"
		"store":
			return "Lowest store"
		"full":
			return "Fullest store"
		"charge":
			return "Lowest charge"
		"fuel":
			return "Lowest fuel"
		_:
			return ""


func _unscored_line(domain: String) -> String:
	if domain == "structure":
		return "Beds and shelter are not on this picture yet."
	if domain == "information":
		return "Tags and alarms are not on this picture yet."
	return "This arena is not closed yet."


func _collect_text(n: Node, parts: PackedStringArray) -> void:
	if n.name == "ArenaFaceplate":
		return
	if n is CanvasItem and not (n as CanvasItem).visible:
		return
	if n != self and (n is Label or n is Button):
		var t := str(n.get("text"))
		if not t.is_empty():
			parts.append(t)
	for c in n.get_children():
		_collect_text(c, parts)


func _label(parent: Node, size_px: int, weight: String, numeric: bool = false) -> Label:
	var lbl := Label.new()
	lbl.add_theme_font_size_override("font_size", size_px)
	lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if not weight.is_empty():
		var f := UITheme.font(weight, numeric)
		if f != null:
			lbl.add_theme_font_override("font", f)
	elif numeric:
		var f2 := UITheme.font("regular", true)
		if f2 != null:
			lbl.add_theme_font_override("font", f2)
	parent.add_child(lbl)
	return lbl


func _ui_phase() -> float:
	return fposmod(float(Time.get_ticks_msec()) / TURN_MS, 1.0) * TAU
