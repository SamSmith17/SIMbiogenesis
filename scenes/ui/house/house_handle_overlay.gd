class_name HouseHandleOverlay
extends Control

## The resize handles over the House designer's 3D tab (F-057 phase 6). A Control
## laid over the studio's container (mouse_filter IGNORE: it draws, and takes a
## press only through `on_input`, which the designer's studio hook calls BEFORE
## House3DEdit, so a press within PICK_PX of a handle is a resize and anything else
## still selects, moves or orbits).
##
## What the handles are and what a drag does is HouseHandles'. Here: where they
## stand on screen (the 3D point through the studio camera, in container pixels),
## which ones are shown (at least MIN_GAP_PX apart, in the handle list's priority
## order, on screen), the drag, and its preview: while the pointer moves only a
## green outline and a readout change, nothing is rebuilt; the release makes the ONE
## edit (House3DEdit.commit_resize: one undo step, one interior rebuild).
##
## It redraws only when the view moved (studio.view_changed), the selection or the
## picture changed (`refresh`, called by House3DEdit), or a drag moves.

const PICK_PX := 11.0
const MIN_GAP_PX := 13.0
const DRAG_PX := 3.0
const HALF_PX := 5.0
const MAX_T := 40.0
const COL := Color(1.0, 0.78, 0.15)
const COL_HOT := Color(1.0, 1.0, 1.0)
const COL_EDGE := Color(0.08, 0.1, 0.14)

var host: Control = null
var edit: House3DEdit = null
var _st: StudioViewport = null
var _all: Array = []                  ## the selection's handles (HouseHandles)
var _vis: Array = []                  ## [{h, p}] the shown ones, p in container pixels
var _dirty_h := true
var _dirty_p := true
var _hover := ""
var _drag: Dictionary = {}
var _label := ""
var stat_redraws := 0
var stat_computes := 0
var stat_previews := 0


func _init(modal: Control, e: House3DEdit, studio: StudioViewport) -> void:
	host = modal
	edit = e
	_st = studio
	name = "house_handles"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_st.view_changed.connect(_on_view)


func _on_view() -> void:
	_dirty_p = true
	if is_visible_in_tree():
		queue_redraw()


## The selection or the picture changed: the handles are worked out again.
func refresh() -> void:
	_dirty_h = true
	_dirty_p = true
	if is_visible_in_tree():
		queue_redraw()


func is_dragging() -> bool:
	return not _drag.is_empty() and bool(_drag.get("moved", false))


func is_armed() -> bool:
	return not _drag.is_empty()


# --- where the handles are ---------------------------------------------------------------

func _project(p3: Vector3) -> Variant:
	var house := edit.house_node()
	if house == null or _st == null or _st.camera == null:
		return null
	var w := house.to_global(p3)
	if _st.camera.is_position_behind(w):
		return null
	var vp := _st.camera.unproject_position(w)
	var vs := Vector2(_st.viewport.size)
	var cs := _st.container.size
	return vp * (cs / vs) if vs.x > 0.0 and vs.y > 0.0 else vp


func _ensure() -> void:
	if _dirty_h:
		_dirty_h = false
		_dirty_p = true
		_all = _compute_handles()
		stat_computes += 1
	if _dirty_p:
		_dirty_p = false
		_vis = _screen_list()


func _compute_handles() -> Array:
	if edit == null or edit.house_node() == null or host == null:
		return []
	var sel: Dictionary = host.call("selection")
	if sel.is_empty():
		return []
	var doc: Dictionary = host.call("doc")
	var spec: Dictionary = (host.call("pick_spec") as Dictionary).duplicate()
	if str(sel.get("kind", "")) == "roof":
		spec["roof_pieces"] = host.call("_roof_pieces")
	return HouseHandles.handles_for(sel, doc, spec, host.call("furniture"), host.call("pick_view"))


func _screen_list() -> Array:
	var out: Array = []
	var rect := Rect2(Vector2.ZERO, _st.container.size).grow(-4.0) if _st != null else Rect2()
	for h_v: Variant in _all:
		var h: Dictionary = h_v
		var p: Variant = _project(h["at"])
		if p == null or not rect.has_point(p):
			continue
		var clear := true
		for q: Dictionary in out:
			if (q["p"] as Vector2).distance_to(p) < MIN_GAP_PX:
				clear = false
				break
		if clear:
			out.append({"h": h, "p": p})
	return out


## The handles on screen now: [{h: handle, p: container pixels}].
func shown() -> Array:
	_ensure()
	return _vis


## The container position of the shown handle `id`, or (-1, -1).
func handle_pos(id: String) -> Vector2:
	for e: Dictionary in shown():
		if str((e["h"] as Dictionary)["id"]) == id:
			return e["p"]
	return Vector2(-1, -1)


## Every handle of the selection, shown or not.
func all_handles() -> Array:
	_ensure()
	return _all


func _handle_at(pos: Vector2) -> Dictionary:
	_ensure()
	var best := {}
	var bd := PICK_PX
	for e: Dictionary in _vis:
		var d := (e["p"] as Vector2).distance_to(pos)
		if d <= bd:
			bd = d
			best = e["h"]
	return best


# --- input -------------------------------------------------------------------------------

## Called by the designer's studio hook before House3DEdit. True = taken.
func on_input(e: InputEvent) -> bool:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return false
		if mb.pressed:
			if mb.shift_pressed or not _drag.is_empty() or edit.is_pressed():
				return false
			return _begin(mb.position)
		if _drag.is_empty():
			return false
		return _end()
	if e is InputEventMouseMotion:
		var pos := (e as InputEventMouseMotion).position
		if not _drag.is_empty():
			_motion(pos)
			return true
		var h := _handle_at(pos)
		var hid := str(h.get("id", ""))
		if hid != _hover:
			_hover = hid
			queue_redraw()
	return false


func _ray(pos: Vector2) -> Dictionary:
	var house := edit.house_node()
	if house == null:
		return {}
	return _st.pick_ray_local(house, pos)


func _begin(pos: Vector2) -> bool:
	var h := _handle_at(pos)
	if h.is_empty():
		return false
	var r := _ray(pos)
	if r.is_empty():
		return false
	var grab: Variant = HouseHandles.grab_value(h, r["origin"], r["dir"])
	if grab == null:
		return false
	var sel: Dictionary = host.call("selection")
	_drag = {"h": h, "grab": grab, "pos": pos, "moved": false, "value": 0.0 if str(h["mode"]) == "axis" else Vector2.ZERO,
		"spec": host.call("pick_spec"), "sel": sel.duplicate()}
	return true


func _motion(pos: Vector2) -> void:
	if not bool(_drag["moved"]):
		if pos.distance_to(_drag["pos"]) < DRAG_PX:
			return
		_drag["moved"] = true
	var r := _ray(pos)
	if r.is_empty():
		return
	var v: Variant = HouseHandles.drag_value(_drag["h"], _drag["grab"], r["origin"], r["dir"])
	if v == null:
		return
	if v is Vector2:
		if (v as Vector2).length() > MAX_T:
			return
	elif absf(float(v)) > MAX_T:
		return
	_drag["value"] = v
	_drag["now"] = pos
	_preview(v)
	queue_redraw()


func _preview(v: Variant) -> void:
	var h: Dictionary = _drag["h"]
	var state := edit.state_copy(_drag["spec"])
	stat_previews += 1
	if not HouseHandles.apply(state, h, v):
		edit.show_ghost_lines(PackedVector3Array())
		_label = ""
		return
	var sel: Dictionary = {"kind": str(h["kind"]), "id": str(h["oid"]), "storey": int(h["storey"])}
	if str((_drag["sel"] as Dictionary).get("sid", "")) != "":
		sel["sid"] = str(_drag["sel"]["sid"])
	var bs := HousePick3D.boxes(state["doc"], state["spec"], state["items"], host.call("pick_view"))
	edit.show_ghost_lines(edit.lines_for(sel, state["doc"], state["spec"], state["items"], state["pieces"], bs))
	_label = HouseHandles.readout(state, h)


func _end() -> bool:
	var d := _drag
	_drag = {}
	_label = ""
	edit.show_ghost_lines(PackedVector3Array())
	if bool(d["moved"]):
		var v: Variant = d["value"]
		var big := (v as Vector2).length() > 0.005 if v is Vector2 else absf(float(v)) > 0.005
		if big:
			edit.commit_resize(d["h"], v)
			refresh()
	queue_redraw()
	return true


## Esc: drops a drag without an edit. True when there was one.
func cancel() -> bool:
	if _drag.is_empty():
		return false
	_drag = {}
	_label = ""
	edit.show_ghost_lines(PackedVector3Array())
	queue_redraw()
	return true


## For the harness: makes the edit of pulling handle `id` by `value` (a float along its
## axis, or a plan Vector2 for a corner) without pointer events.
func debug_commit(id: String, value: Variant) -> bool:
	var h := HouseHandles.find(all_handles(), id)
	if h.is_empty():
		return false
	var ok := edit.commit_resize(h, value)
	refresh()
	return ok


# --- drawing -----------------------------------------------------------------------------

func _draw() -> void:
	stat_redraws += 1
	if edit == null or edit.house_node() == null:
		return
	_ensure()
	var font := ThemeDB.fallback_font
	if not _drag.is_empty() and bool(_drag["moved"]):
		var h: Dictionary = _drag["h"]
		var now: Vector2 = _drag.get("now", _drag["pos"])
		_mark(now, h, true)
		if _label != "":
			var tp := now + Vector2(14.0, -12.0)
			var ts := font.get_string_size(_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
			draw_rect(Rect2(tp - Vector2(5, 14), ts + Vector2(10, 8)), Color(0.05, 0.07, 0.1, 0.85))
			draw_string(font, tp, _label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1))
		return
	for e: Dictionary in _vis:
		var hh: Dictionary = e["h"]
		_mark(e["p"], hh, str(hh["id"]) == _hover)


func _mark(p: Vector2, h: Dictionary, hot: bool) -> void:
	var fill := COL_HOT if hot else COL
	var rr := HALF_PX + (1.5 if hot else 0.0)
	if str(h.get("op", "")) == "open_move":
		# the middle: a round grip with a four-way cross
		var rm := rr + 3.0
		draw_circle(p, rm, fill)
		draw_arc(p, rm, 0.0, TAU, 24, COL_EDGE, 1.5, true)
		draw_line(p - Vector2(rm - 2.5, 0), p + Vector2(rm - 2.5, 0), COL_EDGE, 1.5, true)
		draw_line(p - Vector2(0, rm - 2.5), p + Vector2(0, rm - 2.5), COL_EDGE, 1.5, true)
	elif str(h["mode"]) == "plane" or str(h["mode"]) == "face":
		draw_circle(p, rr + 0.5, fill)
		draw_arc(p, rr + 0.5, 0.0, TAU, 20, COL_EDGE, 1.5, true)
	elif (h["axis"] as Vector3).y > 0.5 or (h["axis"] as Vector3).y < -0.5:
		var pts := PackedVector2Array([p + Vector2(0, -rr - 1.5), p + Vector2(rr + 1.5, 0), p + Vector2(0, rr + 1.5), p + Vector2(-rr - 1.5, 0)])
		draw_colored_polygon(pts, fill)
		pts.append(pts[0])
		draw_polyline(pts, COL_EDGE, 1.5, true)
	else:
		var r := Rect2(p - Vector2(rr, rr), Vector2(rr, rr) * 2.0)
		draw_rect(r, fill)
		draw_rect(r, COL_EDGE, false, 1.5)
