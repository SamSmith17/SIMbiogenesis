extends Control

## The Network Designer's diagram (plans/NETWORK_DESIGNER_PLAN.md Phase 2):
## draws a NetSheet layout (page mm, y down) at a zoom, the way a maker's
## wiring diagram reads: each device a card with a picture of it (the same
## NetLook shapes the 3D studio draws), cables with rounded corners, a plug
## at each port, curved radio links, power bricks on a power strip, and a
## legend. Wheel zooms about the pointer, a drag on paper pans, a click on a
## card / cable selects it, a press on a port and a drag to another port asks
## for a cable between them. The +, − and fit buttons sit top-right; F (from
## the modal) fits.
##
## Preloaded by scenes/ui/netlab_modal.gd (no class_name).

signal device_clicked(uid: String)
signal cable_clicked(uid: String)
signal background_clicked
signal cable_requested(a: Dictionary, b: Dictionary)

const ICONS := preload("res://scenes/ui/netlab_icon_draw.gd")
const ZOOM_MIN := 0.6
const ZOOM_MAX := 12.0
const COL_BG := Color(0.065, 0.078, 0.104)
const COL_DOT := Color(1, 1, 1, 0.045)
const COL_ERR := Color(0.92, 0.36, 0.32)
const COL_WARN := Color(0.88, 0.66, 0.25)
const COL_OK := Color(0.3, 0.82, 0.55)
const COL_CABLE := Color(0.38, 0.6, 1.0)
const COL_POE := Color(0.98, 0.76, 0.24)
const COL_FIBER := Color(0.3, 0.85, 0.9)
const COL_RADIO := Color(0.68, 0.62, 1.0)
const COL_WIFI := Color(0.55, 0.8, 1.0)
const COL_POWER := Color(0.6, 0.62, 0.66)
const COL_CARD := Color(0.135, 0.158, 0.205)
const COL_CARD_TOP := Color(0.165, 0.19, 0.245)
const COL_CARD_EDGE := Color(0.3, 0.35, 0.44)
const COL_ICON_BG := Color(0.2, 0.225, 0.28)
const COL_BAND := Color(1, 1, 1, 0.025)
const COL_SEL := Color(1.0, 0.85, 0.35)
const COL_TEXT := Color(0.93, 0.95, 0.98)
const COL_TEXT_S := Color(0.6, 0.66, 0.74)

var lay: Dictionary = {}
var selected_dev := ""
var selected_cable := ""
var zoom := 3.0
var pan := Vector2(20, 20)
var show_legend := true
## Measured signal per device uid (NetObserved entries, Phase 4); the badge
## text each card shows, for checks.
var measured: Dictionary = {}
var badges: Dictionary = {}

var _press := Vector2.INF
var _panning := false
var _drag_from: Dictionary = {}
var _mouse := Vector2.ZERO
var _hover_port: Dictionary = {}
var _hover_dev := ""
var _hover_cable := ""
var _font: Font
var _font_b: Font
var _zoom_box: HBoxContainer


func _ready() -> void:
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	mouse_filter = Control.MOUSE_FILTER_STOP
	_font = UITheme.font()
	_font_b = UITheme.font("semibold")
	_zoom_box = HBoxContainer.new()
	_zoom_box.name = "zoom_box"
	_zoom_box.add_theme_constant_override("separation", 2)
	_zoom_box.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_zoom_box.position = Vector2(-120, 8)
	add_child(_zoom_box)
	for z in [["zoom_out", "minus", "Zoom out"], ["zoom_in", "plus", "Zoom in"], ["zoom_fit", "scan", "Fit the diagram (F)"]]:
		var b := Button.new()
		b.name = str(z[0])
		UiIcons.apply(b, str(z[1]), str(z[2]))
		UITheme.style_button(b)
		b.custom_minimum_size = Vector2(32, 30)
		b.focus_mode = Control.FOCUS_NONE
		var what := str(z[0])
		b.pressed.connect(func() -> void:
			if what == "zoom_fit":
				fit()
			else:
				_zoom_about(size * 0.5, 1.25 if what == "zoom_in" else 0.8))
		_zoom_box.add_child(b)


## True from a fit until the player zooms or pans: while it holds, a resize
## (the window, the view being laid out after it opened) fits again, so the
## first fit at a not-yet-final size never sticks.
var _auto_fit := false


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and _zoom_box != null:
		_zoom_box.position = Vector2(size.x - _zoom_box.get_combined_minimum_size().x - 10.0, 8.0)
	if (what == NOTIFICATION_RESIZED or what == NOTIFICATION_VISIBILITY_CHANGED) and _auto_fit and is_visible_in_tree():
		fit.call_deferred()


func set_layout(l: Dictionary, refit: bool = false) -> void:
	lay = l
	if refit:
		fit()
	queue_redraw()


func fit() -> void:
	_auto_fit = true
	if lay.is_empty() or size.x < 10.0:
		return
	var b: Rect2 = lay["bounds"]
	var room := size - Vector2(30.0, 96.0)
	zoom = clampf(minf(room.x / maxf(b.size.x, 1.0), room.y / maxf(b.size.y, 1.0)), ZOOM_MIN, ZOOM_MAX)
	pan = Vector2((size.x - b.size.x * zoom) * 0.5, 40.0 + (room.y - b.size.y * zoom) * 0.5) - b.position * zoom
	queue_redraw()


func _zoom_about(at: Vector2, f: float) -> void:
	_auto_fit = false
	var before := to_page(at)
	zoom = clampf(zoom * f, ZOOM_MIN, ZOOM_MAX)
	pan = at - before * zoom
	queue_redraw()


func to_page(p: Vector2) -> Vector2:
	return (p - pan) / zoom


func to_screen(p: Vector2) -> Vector2:
	return p * zoom + pan


## Where a device's box centre / a port is on screen (for checks).
func device_screen(uid: String) -> Vector2:
	if lay.is_empty() or not (lay["devices"] as Dictionary).has(uid):
		return Vector2.INF
	return to_screen((lay["devices"][uid]["rect"] as Rect2).get_center())


func port_screen(uid: String, pid: String) -> Vector2:
	if lay.is_empty() or not (lay["devices"] as Dictionary).has(uid):
		return Vector2.INF
	var ports: Dictionary = lay["devices"][uid]["ports"]
	return to_screen(ports[pid]) if ports.has(pid) else Vector2.INF


func _gui_input(e: InputEvent) -> void:
	if lay.is_empty():
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				_zoom_about(mb.position, 1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15)
			accept_event()
			return
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			grab_focus()
			_press = mb.position
			_panning = false
			var pp := to_page(mb.position)
			_drag_from = NetSheet.port_at(lay, pp, 3.5)
			accept_event()
		else:
			var pp2 := to_page(mb.position)
			if not _drag_from.is_empty():
				var to := NetSheet.port_at(lay, pp2, 4.0)
				var to_dev := str(to.get("dev", NetSheet.device_at(lay, pp2)))
				if to_dev != "" and to_dev != str(_drag_from["dev"]):
					cable_requested.emit(_drag_from, {"dev": to_dev, "port": str(to.get("port", ""))})
				elif _press.distance_to(mb.position) < 4.0:
					device_clicked.emit(str(_drag_from["dev"]))
			elif not _panning:
				var d := NetSheet.device_at(lay, pp2)
				var c := "" if d != "" else NetSheet.cable_at(lay, pp2, 2.0 + 2.0 / zoom)
				if d != "":
					device_clicked.emit(d)
				elif c != "":
					cable_clicked.emit(c)
				else:
					background_clicked.emit()
			_drag_from = {}
			_press = Vector2.INF
			_panning = false
			queue_redraw()
			accept_event()
	elif e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		_mouse = mm.position
		if _press != Vector2.INF and _drag_from.is_empty() and (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			if _panning or _press.distance_to(mm.position) > 4.0:
				_panning = true
				_auto_fit = false
				pan += mm.relative
		var pg := to_page(mm.position)
		_hover_port = NetSheet.port_at(lay, pg, 3.5)
		_hover_dev = NetSheet.device_at(lay, pg)
		_hover_cable = "" if _hover_dev != "" else NetSheet.cable_at(lay, pg, 2.0 + 2.0 / zoom)
		tooltip_text = _tip()
		queue_redraw()


func _tip() -> String:
	if not _hover_port.is_empty():
		return "%s · %s\nDrag to another port to run a cable" % [str(lay["devices"][_hover_port["dev"]]["title"]), str(_hover_port["port"])]
	if _hover_dev != "":
		var od: Dictionary = lay["devices"][_hover_dev]
		var t := "%s\n%s" % [str(od["title"]), str(od["sub"])]
		var m: Dictionary = measured.get(_hover_dev, {}) as Dictionary
		if not m.is_empty() and str(m.get("kind", "")) == "board" and str(m.get("entity", "")) != "":
			t += "\nWi-Fi: %s (%s)\n%s" % [str(m.get("word", "")), NetMeasure.age_words(float(m.get("age_s", NAN))), NetMeasure.TIP]
		return t
	return ""


func _level_col(lv: String, base: Color) -> Color:
	return COL_ERR if lv == "error" else (COL_WARN if lv == "warn" else base)


func _scr(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(to_screen(p))
	return out


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), COL_BG)
	_draw_grid()
	if lay.is_empty():
		return
	var fs := clampi(int(3.1 * zoom), 9, 22)
	var fs_s := clampi(int(2.4 * zoom), 8, 16)
	var w := maxf(1.2, 0.5 * zoom)
	_draw_columns(fs_s)
	_draw_power(w, fs_s)
	_draw_radio(w, fs_s)
	_draw_cables(w, fs_s)
	_draw_cards(fs, fs_s)
	if not _drag_from.is_empty():
		var from := port_screen(str(_drag_from["dev"]), str(_drag_from["port"]))
		if from != Vector2.INF:
			var mid := Vector2(from.x, (from.y + _mouse.y) * 0.5 + 20.0)
			var pts := PackedVector2Array()
			for k in 13:
				var t := float(k) / 12.0
				pts.append(from.lerp(mid, t).lerp(mid.lerp(_mouse, t), t))
			draw_polyline(pts, COL_SEL, 2.0, true)
			draw_circle(_mouse, 4.0, COL_SEL)
	if show_legend:
		_draw_legend()


func _draw_grid() -> void:
	var step := 10.0 * zoom
	while step < 14.0:
		step *= 2.0
	var ox := fposmod(pan.x, step)
	var oy := fposmod(pan.y, step)
	var r := maxf(1.0, zoom * 0.18)
	var y := oy
	while y < size.y:
		var x := ox
		while x < size.x:
			draw_rect(Rect2(x, y, r, r), COL_DOT)
			x += step
		y += step


func _draw_columns(fs_s: int) -> void:
	# A faint band behind each column, its title in small capitals on top.
	var spans := {}
	for uid in lay["devices"]:
		var od: Dictionary = lay["devices"][uid]
		var c := int(od["col"])
		var r: Rect2 = od["rect"]
		spans[c] = (spans[c] as Rect2).merge(r) if spans.has(c) else r
	var ci := 0
	for col in lay["columns"]:
		var cd := col as Dictionary
		if bool(cd.get("empty", false)) or not spans.has(ci):
			ci += 1
			continue
		var sp: Rect2 = spans[ci]
		var band := Rect2(to_screen(Vector2(sp.position.x - 4.0, sp.position.y - 11.0)),
			Vector2(sp.size.x + 8.0, sp.size.y + 16.0) * zoom)
		ICONS._rr_fill(self, band, 3.0 * zoom, COL_BAND)
		var title := str(cd["title"]).to_upper()
		draw_string(_font_b, band.position + Vector2(3.0 * zoom, 5.5 * zoom), title, HORIZONTAL_ALIGNMENT_LEFT, band.size.x - 4.0, fs_s, COL_TEXT_S)
		ci += 1


func _draw_power(w: float, fs_s: int) -> void:
	var bricks: Array = lay["bricks"]
	if bricks.is_empty():
		return
	var rail: Dictionary = lay["rail"]
	var ry := float(rail["y"])
	for b in bricks:
		var bd := b as Dictionary
		draw_polyline(_scr(bd["cord"]), COL_POWER.darkened(0.25), w * 1.1, true)
		var br: Rect2 = bd["rect"]
		draw_line(to_screen(Vector2(br.get_center().x, br.end.y)), to_screen(Vector2(br.get_center().x, ry - 1.5)), COL_POWER.darkened(0.25), w * 1.1)
	# The power strip: a long bar with an outlet under every brick.
	var strip := Rect2(to_screen(Vector2(float(rail["x0"]), ry - 2.0)), Vector2(float(rail["x1"]) - float(rail["x0"]), 4.0) * zoom)
	ICONS._box(self, strip, Color(0.88, 0.88, 0.86), 1.5 * zoom)
	draw_rect(Rect2(strip.end.x - 6.0 * zoom, strip.position.y + 1.0 * zoom, 3.5 * zoom, 2.0 * zoom), Color(0.95, 0.3, 0.2))
	draw_string(_font, Vector2(strip.position.x, strip.end.y + fs_s + 2.0), "Mains outlets", HORIZONTAL_ALIGNMENT_LEFT, -1, fs_s, COL_TEXT_S)
	for b in bricks:
		var bd := b as Dictionary
		var br: Rect2 = bd["rect"]
		var oc := to_screen(Vector2(br.get_center().x, ry))
		ICONS._rr_fill(self, Rect2(oc - Vector2(2.2, 1.2) * zoom, Vector2(4.4, 2.4) * zoom), 0.6 * zoom, Color(0.25, 0.25, 0.27))
		var r := Rect2(to_screen(br.position), br.size * zoom)
		ICONS._box(self, r, Color(0.16, 0.165, 0.18), 1.4 * zoom)
		draw_circle(r.position + Vector2(r.size.x - 2.2 * zoom, 2.2 * zoom), maxf(1.2, 0.6 * zoom), Color(0.35, 0.65, 1.0))
		var v := float(bd.get("v", 0.0))
		if v > 0.0 and zoom > 1.6:
			draw_string(_font, r.position + Vector2(2.0 * zoom, r.size.y * 0.5 + fs_s * 0.35), UiText.num(v, "V"),
				HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 4.0 * zoom, maxi(8, fs_s - 2), Color(0.8, 0.82, 0.86))


func _draw_radio(w: float, fs_s: int) -> void:
	for rl in lay["radio"]:
		var rd := rl as Dictionary
		var pts := _scr(rd.get("pts", PackedVector2Array([rd["a"], rd["b"]])))
		var base := COL_WIFI if str(rd["kind"]) == "wifi" else COL_RADIO
		var col := _level_col(str(rd["level"]), base)
		if str(rd["level"]) == "":
			col.a = 0.6
		# A Wi-Fi fan takes the colour of the board's measured signal.
		var mk := _measured_key(str(rd.get("db", "")))
		if mk == "":
			mk = _measured_key(str(rd.get("da", "")))
		if str(rd["kind"]) == "wifi" and mk != "":
			col = Color(NetMeasure.color_of(mk), 0.85)
		var dash := 2.4 * zoom
		var acc := 0.0
		var on := true
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var seg := a.distance_to(b)
			var t := 0.0
			while t < seg:
				var step := minf(dash - acc, seg - t)
				if on:
					draw_line(a.lerp(b, t / seg), a.lerp(b, (t + step) / seg), col, w, true)
				t += step
				acc += step
				if acc >= dash - 0.001:
					acc = 0.0
					on = not on
		var mid := pts[pts.size() / 2]
		var tip := pts[pts.size() - 1]
		_wave(tip + (pts[pts.size() - 3] - tip).normalized() * 4.0 * zoom, Color(col, 1.0), zoom * 0.8)
		if str(rd["chip"]) != "":
			_chip(mid, str(rd["chip"]), Color(col, 1.0), fs_s)


## Three arcs: the Wi-Fi / radio sign.
func _wave(at: Vector2, col: Color, z: float) -> void:
	draw_circle(at, maxf(3.6, 2.6 * z), COL_BG)
	for k in 3:
		draw_arc(at + Vector2(0, 0.8 * z), (0.6 + 0.6 * k) * z, -PI * 0.78, -PI * 0.22, 8, col, maxf(1.0, 0.3 * z), true)


func _draw_cables(w: float, fs_s: int) -> void:
	for c in lay["cables"]:
		var cd := c as Dictionary
		var pts := _scr(cd.get("round", cd["pts"]))
		var base := COL_POE if bool(cd["poe"]) else (COL_FIBER if str(cd["kind"]) == "fiber" else COL_CABLE)
		var col := _level_col(str(cd["level"]), base)
		var sel := str(cd["uid"]) == selected_cable
		var hov := str(cd["uid"]) == _hover_cable
		var cw := w * (1.5 if bool(cd["poe"]) else 1.15)
		if sel:
			draw_polyline(pts, COL_SEL, cw + 5.0, true)
		draw_polyline(pts, Color(0.02, 0.03, 0.05, 0.85), cw + 2.4, true)
		draw_polyline(pts, col.lightened(0.15) if hov else col, cw, true)
		# Plugs at both ends.
		for e in [pts[0], pts[pts.size() - 1]]:
			var pr := Rect2((e as Vector2) + Vector2(-1.4, 0.2) * zoom, Vector2(2.8, 2.6) * zoom)
			ICONS._rr_fill(self, pr, 0.5 * zoom, col.darkened(0.3))
			draw_rect(Rect2(pr.position.x + pr.size.x * 0.2, pr.position.y, pr.size.x * 0.6, pr.size.y * 0.35), Color(0.85, 0.88, 0.92, 0.7))
		if str(cd["chip"]) != "":
			_chip(to_screen(cd.get("chip_at", Vector2.ZERO)), str(cd["chip"]), col, fs_s)


## The colour key of a device's measured signal ("" with none).
func _measured_key(uid: String) -> String:
	var m: Dictionary = measured.get(uid, {}) as Dictionary
	if m.is_empty() or str(m.get("kind", "")) != "board" or str(m.get("band", "")) == "":
		return ""
	return str(m.get("color_key", "off"))


## The measured badge over a card's top right: "-71 dBm · Weak · 3 min ago"
## for a board, "Home Assistant: connected" for a server; grey when stale.
func _draw_measured(uid: String, r: Rect2, fs_s: int) -> void:
	var m: Dictionary = measured.get(uid, {}) as Dictionary
	if m.is_empty():
		badges.erase(uid)
		return
	var text := ""
	if str(m.get("kind", "")) == "server":
		text = str(m.get("word", ""))
	elif str(m.get("entity", "")) != "":
		text = NetMeasure.badge_text(m) if str(m.get("band", "")) != "" else str(m.get("short", ""))
		var age := float(m.get("age_s", NAN))
		if not is_nan(age) and age >= 60.0:
			text += " · " + NetMeasure.age_words(age).trim_prefix("measured ")
	if text == "":
		badges.erase(uid)
		return
	badges[uid] = text
	var col := NetMeasure.color_of(str(m.get("color_key", "off")))
	var fsz := maxi(9, fs_s)
	var sz := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz)
	_chip(Vector2(r.end.x - sz.x * 0.5 - 6.0, r.position.y - sz.y * 0.5 - 2.0), text, col, fsz)


func _draw_cards(fs: int, fs_s: int) -> void:
	for uid in lay["devices"]:
		var od: Dictionary = lay["devices"][uid]
		var pr: Rect2 = od["rect"]
		var r := Rect2(to_screen(pr.position), pr.size * zoom)
		var rad := 2.2 * zoom
		var lv := str(od["level"])
		var edge := _level_col(lv, COL_CARD_EDGE)
		# Shadow, body with a lighter top, edge.
		ICONS._rr_fill(self, Rect2(r.position + Vector2(0, 1.2 * zoom), r.size), rad, Color(0, 0, 0, 0.35))
		var pts := ICONS._rr(r, rad)
		ICONS._grad_poly(self, pts, COL_CARD_TOP, COL_CARD)
		if str(uid) == selected_dev:
			ICONS._rr_line(self, r.grow(3.0), rad + 2.0, COL_SEL, 2.0)
		elif str(uid) == _hover_dev:
			ICONS._rr_line(self, r.grow(1.5), rad + 1.0, Color(1, 1, 1, 0.35), 1.5)
		ICONS._rr_line(self, r, rad, edge, maxf(1.0, 0.3 * zoom) * (2.0 if lv != "" else 1.0))
		# The device picture.
		var icon := Rect2(r.position + Vector2(2.5, 2.5) * zoom, Vector2(NetSheet.ICON, NetSheet.BOX_H - 9.0) * zoom)
		ICONS._rr_fill(self, icon, 1.6 * zoom, COL_ICON_BG)
		var state := "ok" if bool(od["powered"]) else "error"
		if lv == "warn" and state == "ok":
			state = "warn"
		ICONS.draw(self, icon.grow(-1.6 * zoom), od.get("look", {}), state,
			{"ports": (od["ports"] as Dictionary).size(), "poe": int(od.get("poe_n", 0)),
				"lit": (od.get("lit", []) as Array).size(), "size_mm": od.get("size_mm", [150, 30, 100])})
		# Title, sub line and a status pill.
		var tx := icon.end.x + 2.5 * zoom
		var tw := r.end.x - tx - 2.0 * zoom
		draw_string(_font_b, Vector2(tx, r.position.y + 3.0 * zoom + fs), str(od["title"]), HORIZONTAL_ALIGNMENT_LEFT, tw, fs, COL_TEXT)
		draw_string(_font, Vector2(tx, r.position.y + 4.5 * zoom + fs + fs_s), str(od["sub"]), HORIZONTAL_ALIGNMENT_LEFT, tw, fs_s, COL_TEXT_S)
		var pill_txt := str(od.get("how", "On")) if bool(od["powered"]) else "No power"
		var pc := COL_OK
		if not bool(od["powered"]) or lv == "error":
			pc = COL_ERR
		elif lv == "warn":
			pc = COL_WARN
		elif pill_txt.contains("PoE"):
			pc = COL_POE
		_pill(Vector2(tx, r.position.y + 7.5 * zoom + fs + fs_s), pill_txt, pc, maxi(8, fs_s - 1))
		# Ports: jacks along the bottom edge.
		var ports: Dictionary = od["ports"]
		var lit: Array = od.get("lit", []) as Array
		for pid in ports:
			var ps := to_screen(ports[pid])
			var poe := bool((od["port_poe"] as Dictionary).get(pid, false))
			var hov := str(_hover_port.get("dev", "")) == str(uid) and str(_hover_port.get("port", "")) == str(pid)
			var pw := maxf(5.0, NetSheet.PORT_W * zoom * 0.72)
			var jr := Rect2(ps - Vector2(pw * 0.5, pw * 0.62), Vector2(pw, pw * 0.62))
			ICONS._rr_fill(self, jr.grow(1.0), 1.0, COL_POE if poe else Color(0.45, 0.5, 0.58))
			draw_rect(jr, Color(0.04, 0.045, 0.055))
			draw_rect(Rect2(jr.position.x + jr.size.x * 0.12, jr.position.y + 1.0, jr.size.x * 0.25, maxf(1.0, jr.size.y * 0.18)),
				COL_OK if str(pid) in lit else Color(0.22, 0.24, 0.24))
			if hov:
				ICONS._rr_line(self, jr.grow(2.5), 2.0, COL_SEL, 1.5)
				if zoom > 1.2:
					_chip(ps + Vector2(0, 5.0 * zoom), str(pid), COL_SEL, maxi(8, fs_s - 1))
		_draw_measured(str(uid), r, fs_s)


func _chip(at: Vector2, text: String, col: Color, fs: int) -> void:
	var sz := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var r := Rect2(at - Vector2(sz.x * 0.5 + 5.0, sz.y * 0.5 + 1.0), sz + Vector2(10.0, 2.0))
	ICONS._rr_fill(self, r, r.size.y * 0.5, Color(0.05, 0.06, 0.085, 0.94))
	ICONS._rr_line(self, r, r.size.y * 0.5, col.darkened(0.1), 1.0)
	draw_string(_font, Vector2(r.position.x + 5.0, r.position.y + sz.y * 0.8 + 1.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col.lightened(0.35))


func _pill(at: Vector2, text: String, col: Color, fs: int) -> void:
	var sz := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var r := Rect2(at, Vector2(sz.x + fs + 8.0, sz.y + 1.0))
	ICONS._rr_fill(self, r, r.size.y * 0.5, Color(col.r, col.g, col.b, 0.16))
	draw_circle(r.position + Vector2(r.size.y * 0.5 + 1.0, r.size.y * 0.5), r.size.y * 0.22, col)
	draw_string(_font, Vector2(r.position.x + r.size.y + 2.0, r.position.y + sz.y * 0.82), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col.lightened(0.3))


func _draw_legend() -> void:
	# One row along the bottom edge; fit() leaves room for it.
	var items := [["Ethernet", COL_CABLE, "line"], ["PoE (carries power)", COL_POE, "line"], ["Fiber", COL_FIBER, "line"],
		["Wi-Fi", COL_WIFI, "dash"], ["Radio link", COL_RADIO, "dash"], ["Power cord", COL_POWER, "line"]]
	var fs := 12
	var widths: Array = []
	var total := 16.0
	for it in items:
		var tw := _font.get_string_size(str(it[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		widths.append(tw)
		total += tw + 46.0
	var box := Rect2(Vector2(10.0, size.y - 32.0), Vector2(total, 24.0))
	ICONS._rr_fill(self, box, 6.0, Color(0.05, 0.06, 0.085, 0.9))
	ICONS._rr_line(self, box, 6.0, Color(1, 1, 1, 0.08))
	var x := box.position.x + 10.0
	var y := box.get_center().y
	for i in items.size():
		var col: Color = items[i][1]
		if str(items[i][2]) == "dash":
			for k in 3:
				draw_line(Vector2(x + k * 9.0, y), Vector2(x + k * 9.0 + 5.0, y), col, 2.0, true)
		else:
			draw_line(Vector2(x, y), Vector2(x + 24.0, y), Color(0.02, 0.03, 0.05), 5.0, true)
			draw_line(Vector2(x, y), Vector2(x + 24.0, y), col, 2.6, true)
		draw_string(_font, Vector2(x + 30.0, y + 4.5), str(items[i][0]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, COL_TEXT_S)
		x += float(widths[i]) + 46.0
