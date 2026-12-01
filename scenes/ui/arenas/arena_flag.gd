extends Control

## The six-ring flag. Every ring is a full circle; closure does not clip it.
## A tap moves that ring into the rail and opens one station. The white
## center, or Esc, comes back. Arrows crawl on the UI clock.

const TURN_MS := 4000.0
const HIT_FLOOR := 96.0
const RAIL_FLOOR := 56.0
var _arrow := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])

var _view: Node = null
var _station: Control = null
var _board: Dictionary = {}
var _closure: Dictionary = {}
var _focused := ""
var _focus_t := 0.0
var _geom_key := ""
var _pos := {}
var _rad := {}
var _white := Vector2.ZERO
var _white_r := 0.0
var _frozen := {}
var _refresh_ms := 0
var _items: Array = []


func bind(view: Node) -> void:
	_view = view
	if _station != null:
		_station.call("bind", view)
		_refresh_board()


func _ready() -> void:
	name = "ArenaFlag"
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)
	_station = PanelContainer.new()
	_station.set_script(load("res://scenes/ui/arenas/arena_station.gd"))
	add_child(_station)
	_station.visible = false
	if _view != null:
		_station.call("bind", _view)
	_refresh_board()


func focused_id() -> String:
	return _focused


func ring_center(id: String) -> Vector2:
	_ensure_geom()
	if id == "center":
		return _white
	return _pos.get(id, Vector2.ZERO)


func press_at(pos: Vector2) -> String:
	_ensure_geom()
	var id := _hit(pos)
	_apply_hit(id)
	return id


## Esc: put away a faceplate first, then the focused ring. False when the
## flag is already on the whole picture.
func dismiss_top() -> bool:
	if _station != null and bool(_station.call("dismiss_faceplate")):
		return true
	if not _focused.is_empty():
		_set_focus("")
		return true
	return false


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			press_at(mb.position)
			accept_event()
	elif event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			press_at(st.position)
			accept_event()


func _process(_dt: float) -> void:
	if not is_visible_in_tree():
		return
	var target := 0.0 if _focused.is_empty() else 1.0
	var next := move_toward(_focus_t, target, _dt / 0.35)
	if not is_equal_approx(next, _focus_t):
		_focus_t = next
		_geom_key = ""
	var now := Time.get_ticks_msec()
	if now - _refresh_ms >= 200:
		_refresh_board()
	queue_redraw()
	_place_station()


func _refresh_board() -> void:
	_refresh_ms = Time.get_ticks_msec()
	if _view == null or not _view.has_method("compute_closure_metrics"):
		_closure = {}
		_board = ArenaBoard.evaluate({})
		return
	_closure = _view.call("compute_closure_metrics")
	_board = ArenaBoard.evaluate(_closure)
	_items = _view.call("arena_items") if _view.has_method("arena_items") else []
	_sync_freeze()
	if not _focused.is_empty():
		_fill_station()


func _sync_freeze() -> void:
	var rings: Dictionary = _board.get("rings", {}) as Dictionary
	var phase := _ui_phase()
	for id in ArenaPalette.PLACEMENT:
		var stall := bool((rings.get(id, {}) as Dictionary).get("stall", false))
		if stall and not _frozen.has(id):
			_frozen[id] = phase
		elif not stall:
			_frozen.erase(id)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_geom_key = ""


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.012, 0.014, 0.02), true)
	_ensure_geom()
	var rings: Dictionary = _board.get("rings", {}) as Dictionary
	var live := _ui_phase()
	for id in ArenaPalette.PLACEMENT:
		var ring: Dictionary = rings.get(id, {}) as Dictionary
		var col: Color = ring.get("hue", ArenaPalette.hue(id))
		col.a = float(ring.get("alpha", 1.0))
		var phase: float = _frozen.get(id, live)
		_draw_ring(_pos.get(id, Vector2.ZERO), float(_rad.get(id, 1.0)), col, phase)
	var white := ArenaPalette.CENTER
	white.a = 1.0 if bool(_board.get("center_lit", false)) else 0.34
	_draw_ring(_white, _white_r, white, live)


func _draw_ring(c: Vector2, radius: float, col: Color, phase: float) -> void:
	if radius < 2.0:
		return
	var width := maxf(radius * 0.20, 6.0)
	var gap := 0.55
	var a0 := phase + gap * 0.5
	var a1 := phase + TAU - gap * 0.5
	draw_arc(c, radius, a0, a1, 72, col, width, true)
	var tip := c + Vector2.from_angle(a1) * radius
	var fwd := Vector2.from_angle(a1 + PI * 0.5)
	var side := Vector2.from_angle(a1)
	var ah := width * 1.7
	_arrow[0] = tip + fwd * ah
	_arrow[1] = tip - fwd * ah * 0.15 + side * ah * 0.72
	_arrow[2] = tip - fwd * ah * 0.15 - side * ah * 0.72
	draw_colored_polygon(_arrow, col)


func _ensure_geom() -> void:
	var key := "%s|%.3f|%d|%d" % [_focused, _focus_t, int(size.x), int(size.y)]
	if key == _geom_key and not _pos.is_empty():
		return
	_geom_key = key
	var geo_full := _constellation_geo()
	var geo_rail := _rail_geo()
	var t := _focus_t
	_pos.clear()
	_rad.clear()
	for id in ArenaPalette.PLACEMENT:
		var a: Vector2 = (geo_full["pos"] as Dictionary).get(id, Vector2.ZERO)
		var b: Vector2 = (geo_rail["pos"] as Dictionary).get(id, a)
		_pos[id] = a.lerp(b, t)
		_rad[id] = lerpf(float((geo_full["rad"] as Dictionary).get(id, 1.0)),
				float((geo_rail["rad"] as Dictionary).get(id, 1.0)), t)
	_white = (geo_full["white"] as Vector2).lerp(geo_rail["white"], t)
	_white_r = lerpf(float(geo_full["white_r"]), float(geo_rail["white_r"]), t)


func _constellation_geo() -> Dictionary:
	var extent := minf(size.x, size.y) * 0.46
	var ring_r := maxf(extent * 0.34, HIT_FLOOR) if minf(size.x, size.y) > 520.0 else extent * 0.34
	var orbit := ring_r * 1.18
	var mid := size * 0.5
	var pos := {}
	var rad := {}
	for i in ArenaPalette.PLACEMENT.size():
		var id: String = ArenaPalette.PLACEMENT[i]
		var ang := deg_to_rad(-120.0 + float(i) * 60.0)
		pos[id] = mid + Vector2.from_angle(ang) * orbit
		rad[id] = ring_r
	return {
		"pos": pos, "rad": rad,
		"white": mid, "white_r": ring_r * 0.46,
	}


func _rail_geo() -> Dictionary:
	var n := ArenaPalette.PLACEMENT.size() + 1
	var gap := 10.0
	var usable := maxf(size.y - gap * 2.0, 40.0)
	var r := minf(RAIL_FLOOR, (usable - gap * float(n)) / float(n) * 0.5)
	r = maxf(r, 18.0)
	var step := r * 2.0 + gap
	var x := gap + r
	var y0 := gap + r
	var pos := {}
	var rad := {}
	for i in ArenaPalette.PLACEMENT.size():
		var id: String = ArenaPalette.PLACEMENT[i]
		pos[id] = Vector2(x, y0 + step * float(i))
		rad[id] = r
	return {
		"pos": pos, "rad": rad,
		"white": Vector2(x, y0 + step * float(ArenaPalette.PLACEMENT.size())),
		"white_r": r * 0.72,
	}


func _place_station() -> void:
	if _station == null:
		return
	var show := _focus_t > 0.02
	_station.visible = show
	if not show:
		return
	_ensure_geom()
	# Stay to the right of the rings while they travel in from the middle.
	var clear := 36.0
	for id in ArenaPalette.PLACEMENT:
		var c: Vector2 = _pos.get(id, Vector2.ZERO)
		clear = maxf(clear, c.x + float(_rad.get(id, 0.0)) + 18.0)
	clear = maxf(clear, _white.x + _white_r + 18.0)
	var avail := Vector2(
			maxf(size.x - clear - 28.0, 40.0),
			maxf(size.y - 36.0, 40.0))
	_station.call("fit_into", Vector2(clear, 18.0), avail)
	_station.modulate.a = _focus_t


func _apply_hit(id: String) -> void:
	if id == "center":
		_set_focus("")
	elif not id.is_empty():
		_set_focus(id)


func _set_focus(id: String) -> void:
	if id == _focused:
		return
	_focused = id
	_geom_key = ""
	if _station != null and id.is_empty():
		_station.call("dismiss_faceplate")
	if not id.is_empty():
		_fill_station()


func _fill_station() -> void:
	if _station == null or _focused.is_empty():
		return
	var ring: Dictionary = (_board.get("rings", {}) as Dictionary).get(_focused, {}) as Dictionary
	var item := {}
	var slice := {}
	if bool(ring.get("scored", false)):
		item = ArenaBoard.worst(_focused, _items)
		if _view != null and _view.has_method("arena_slice"):
			slice = _view.call("arena_slice", _focused, str(item.get("id", "")))
	var channel: Dictionary = (_closure.get("channels", {}) as Dictionary).get(_focused, {}) as Dictionary
	var phase := _ui_phase()
	if _frozen.has(_focused):
		phase = float(_frozen[_focused])
	_station.call("show_arena", _focused, ring, item, slice, channel, phase)


func _hit(pos: Vector2) -> String:
	if pos.distance_to(_white) <= maxf(_white_r, 28.0):
		return "center"
	var best := ""
	var best_d := INF
	for id in ArenaPalette.PLACEMENT:
		var c: Vector2 = _pos.get(id, Vector2.ZERO)
		var r := float(_rad.get(id, 0.0))
		var d := pos.distance_to(c)
		if d <= r and d < best_d:
			best = id
			best_d = d
	return best


func _ui_phase() -> float:
	return fposmod(float(Time.get_ticks_msec()) / TURN_MS, 1.0) * TAU
