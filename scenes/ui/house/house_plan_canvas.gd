class_name HousePlanCanvas
extends Control

## The plan view of the Home designer (F-043 Phase 2): draws one storey of a
## HouseDoc and turns the pointer into edits. Every rule lives in
## HousePlanEdit; this only draws, finds what is under the pointer and calls
## it. The doc is owned by the modal: the canvas edits it in place and says
## so (`edit_begin` just before the first change of a gesture, `changed`
## after), so the modal can keep its undo snapshots.
##
## Mouse: wheel zooms about the pointer; middle or right drag pans (so does a
## left drag on empty paper with the Select tool); left press / drag / release
## do the armed tool's work. A move of under 4 px is a click.
## Keys come from the modal (`handle_key`): typing a length with a wall or a
## room under way, Enter commits it, Backspace edits it, Esc clears it.

signal edit_begin
signal edit_cancelled
signal changed
signal selection_changed(pk: Dictionary)
signal status(text: String)
signal measured(len_m: float)
signal name_requested(p: Vector2)
signal tool_finished
signal underlay_picked(px: Vector2)
## Furnish: the player put the armed piece down / moved / turned a piece / asked to remove it.
signal furnish_place(pick: String, centre: Vector2, yaw_deg: float)
signal furnish_move(uid: String, centre: Vector2, yaw_deg: float)
signal furnish_remove(uid: String)
signal furnish_selected(uid: String)
signal furn_resize(uid: String, size: Vector2, centre: Vector2, height: float)   ## a handle pulled a piece to a new size
signal tool_wanted(tool_id: String)   ## Select pressed on a thing another tool owns (furniture, a deck)
signal furn_dropped(pick: String, centre: Vector2, yaw_deg: float)   ## a card dropped on a place that takes it
signal furn_drop_refused(pick: String, centre: Vector2, yaw_deg: float, verdict: Dictionary)   ## ... on a room the wrong type
signal service_place(kind: String, p: Vector2)
signal service_picked(fid: String, p: Vector2)
signal service_remove(fid: String)
## The generator (and its pad) put down or dragged to plan point `p` (F-061 P3a).
signal backup_gen_placed(p: Vector2)
signal roof_commit(pieces: Array, sel_id: String, msg: String)
signal roof_selected(id: String)

const TOOLS := ["select", "wall", "room", "zone", "door", "window", "opening", "fireplace", "name", "measure", "delete", "void", "vault", "stair", "furnish", "services", "roof", "outside"]
const ZOOM_MIN := 8.0
const ZOOM_MAX := 400.0
const CLICK_PX := 4.0
const PICK_PX := 9.0
const LABEL_MIN_ZOOM := 22.0
const COL_BG := Color(0.075, 0.086, 0.112)
const COL_GRID := Color(1, 1, 1, 0.05)
const COL_GRID_MAJOR := Color(1, 1, 1, 0.1)
const COL_WALL := Color(0.78, 0.8, 0.84)
const COL_WALL_EXT := Color(0.9, 0.91, 0.94)
const COL_WALL_EDGE := Color(0.12, 0.13, 0.16)
const COL_SEL := Color(1.0, 0.82, 0.3)
const COL_HOVER := Color(0.45, 0.8, 1.0)
const COL_GHOST := Color(0.6, 0.65, 0.75, 0.16)
const COL_VOID := Color(0.75, 0.55, 1.0)
const COL_VAULT := Color(1.0, 0.72, 0.3)       ## an open-to-above area (a vaulted ceiling)
const COL_STAIR := Color(0.85, 0.7, 0.45)
const COL_TEXT := Color(0.93, 0.95, 0.98)
const COL_TEXT_S := Color(0.62, 0.68, 0.76)
const COL_OK := Color(0.3, 0.82, 0.55)
const COL_WARN := Color(0.95, 0.35, 0.3)
const ROOM_HUES := {"living": 0.08, "kitchen": 0.14, "dining": 0.11, "bedroom": 0.6, "bathroom": 0.5,
	"office": 0.72, "hall": 0.0, "utility": 0.33, "storage": 0.4, "garage": 0.0, "other": 0.9}

var doc: Dictionary = HouseDoc.empty()
var si := 0
var tool := "select"
var sel: Dictionary = {}
var zoom := 50.0
var pan := Vector2(80, 80)
## What the next stair looks like (the modal edits it).
var stair_opts: Dictionary = {"shape": "straight", "yaw_deg": 0.0, "turn": "left"}
## What the next door / window is (the modal edits it).
var opening_opts: Dictionary = {"door": {"style": "single"}, "window": {"style": "double_hung"}, "opening": {},
	"fireplace": {}}
## What the next zone (a space drawn inside a room, no walls) is: {name, type, label}.
## An empty name takes `label` (the modal sets it to the kind's word).
var zone_opts: Dictionary = {"name": "", "type": "kitchen", "label": "Kitchen"}
var wall_t := HousePlan.INT_T
var show_dims := true
var show_below := true
var ul_tex: Texture2D = null          # the plan picture (see set_underlay)
var ul_xf: Array = []
var ul_opacity := 0.5
var ul_shown := true
var ul_mode := ""                     # "" | "scale" | "move"
var ul_picks: Array = []              # picture pixels clicked while scaling
var _ul_drag := Vector2.INF

var _rev := 0
var _cache_rev := -1
var _cache_si := -1
var _rooms: Array = []
var _font: Font
var _font_b: Font
var _mouse := Vector2.ZERO
var _snap: Dictionary = {}
var _hover: Dictionary = {}
var _press_s := Vector2.INF
var _press_btn := 0
var _pan_mode := false
var _drag: Dictionary = {}
var _edit_open := false
var _chain: Variant = null          # Vector2: where the next wall starts
var _room_a: Variant = null         # Vector2: the first inside corner
var _room_dragging := false
var _meas_a: Variant = null
var _meas_b: Variant = null
var _void_a: Variant = null
var _zone_a: Variant = null           # Vector2: a zone rectangle's first corner (drag)
var _zone_drag := false
var _zone_pts: PackedVector2Array = PackedVector2Array()   # a zone drawn corner by corner
var _typed := ""
var _auto_fit := true
var _zoom_box: HBoxContainer
var _last_opening: Dictionary = {}
var ghost_marks: Array = []            ## what the door ghost drew last (for checks)
## Furnish: what stands in the house (HouseSpaces.items), what is wrong with it
## (uid -> true), the selected piece's uid. A palette card is DRAGGED in (F-057 phase 8):
## `drop_ctl` (HouseFurnDrop) answers where it would land; `drop_view` is what the outline
## under the pointer shows ({pick, aim, verdict, storey}; {} = nothing is being dragged).
var furn_items: Array = []
var furn_warn: Dictionary = {}
var furn_sel := ""
var drop_ctl: RefCounted = null
var drop_view: Dictionary = {}
var _furn_drag: Dictionary = {}
const HANDLE_OUT_PX := 13.0
const HANDLE_PICK_PX := 9.0


func _ready() -> void:
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	mouse_filter = Control.MOUSE_FILTER_STOP
	_font = UITheme.font()
	_font_b = UITheme.font("semibold")
	_zoom_box = HBoxContainer.new()
	_zoom_box.name = "zoom_box"
	_zoom_box.add_theme_constant_override("separation", 2)
	add_child(_zoom_box)
	for z in [["zoom_out", "minus", "Zoom out"], ["zoom_in", "plus", "Zoom in"], ["zoom_fit", "scan", "Fit the plan (F)"]]:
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


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and _zoom_box != null:
		_zoom_box.position = Vector2(size.x - _zoom_box.get_combined_minimum_size().x - 10.0, 8.0)
	if (what == NOTIFICATION_RESIZED or what == NOTIFICATION_VISIBILITY_CHANGED) and _auto_fit and is_visible_in_tree():
		fit.call_deferred()
	if what == NOTIFICATION_DRAG_END or what == NOTIFICATION_MOUSE_EXIT:
		if not drop_view.is_empty():
			drop_view = {}
			queue_redraw()


## Drag and drop of a palette card (F-057 phase 8). The outline follows the pointer; a spot that
## cannot take it is red with the reason; a room of the wrong type still takes the drop, which
## then offers to rename the room.
func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
	if drop_ctl == null or not (data is Dictionary) or not (data as Dictionary).has("house_furn"):
		return false
	var ok: bool = drop_ctl.call("hover_plan", str((data as Dictionary)["house_furn"]), to_plan(at_position),
		Input.is_key_pressed(KEY_ALT))
	queue_redraw()
	return ok


func _drop_data(at_position: Vector2, data: Variant) -> void:
	if drop_ctl == null or not (data is Dictionary):
		return
	drop_ctl.call("drop_plan", str((data as Dictionary).get("house_furn", "")), to_plan(at_position),
		Input.is_key_pressed(KEY_ALT))
	drop_view = {}
	queue_redraw()


# --- view -----------------------------------------------------------------------

func to_screen(p: Vector2) -> Vector2:
	return p * zoom + pan


func to_plan(s: Vector2) -> Vector2:
	return (s - pan) / zoom


func plan() -> Dictionary:
	return HouseDoc.storey(doc, si)


## The plan changed from outside (undo, another storey): redraw everything.
func refresh() -> void:
	_rev += 1
	queue_redraw()


func set_storey(i: int) -> void:
	si = clampi(i, 0, HouseDoc.count(doc) - 1)
	cancel_draft()
	sel = {}
	selection_changed.emit(sel)
	refresh()


func set_tool(t: String) -> void:
	if not TOOLS.has(t):
		return
	cancel_draft()
	tool = t
	_snap = {}
	status.emit(tool_hint())
	queue_redraw()


func tool_hint() -> String:
	match tool:
		"select":
			return "Click anything to select it · drag it to move it · drag a yellow square to resize it · Delete removes it"
		"wall":
			return "Click to start a wall, click again to carry on · type a length and Enter · double-click or Esc ends"
		"room":
			return "Drag across a room (inside corners) · or click a corner and type 3.6 x 2.8 and Enter"
		"zone":
			return "A space with no walls (the kitchen end of an open plan): drag a rectangle · or click corners and Enter (or click the first corner) · Esc cancels"
		"fireplace":
			return "Click a wall to put a fireplace in it · a thick wall can take one open on both sides · change it on the right"
		"door", "window", "opening":
			return "Click a wall to put it there · drag to slide it · change it on the right afterwards"
		"name":
			return "Click a room to name it"
		"measure":
			return "Click two points: a wall face snaps to the face"
		"delete":
			return "Click what to delete"
		"void":
			return "Drag a rectangle that is open to the floor below"
		"vault":
			return "Drag a rectangle whose ceiling is open to the roof above (a vaulted ceiling)"
		"stair":
			return "Click where the first step starts · R turns it"
		"furnish":
			return "Drag a piece from the right into the plan (or click it for a free spot) · R turns it · drag a placed piece to move it · Delete removes it"
		"services":
			return "Drag a fixture from the right onto a wall (a light or drain: a spot on the floor) · Circuit: click a panel, then what it feeds, then Enter · Pipe / Duct: click two fixtures"
		"roof":
			return roof_hint()
		"outside":
			return outside_hint()
	return ""


## Shows every point of `pts` (plan metres), with a margin; zooms out as far as needed.
func frame_points(pts: PackedVector2Array, margin_px: float = 80.0) -> void:
	if pts.is_empty() or size.x < 10.0:
		return
	var lo := pts[0]
	var hi := pts[0]
	for q in pts:
		lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
		hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	var ext := (hi - lo).max(Vector2(1.0, 1.0))
	var room := (size - Vector2(margin_px, margin_px) * 2.0).max(Vector2(40.0, 40.0))
	zoom = clampf(minf(room.x / ext.x, room.y / ext.y), 4.0, 200.0)
	pan = size * 0.5 - (lo + hi) * 0.5 * zoom
	_auto_fit = false
	queue_redraw()


func fit() -> void:
	_auto_fit = true
	if size.x < 10.0:
		return
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for i in HouseDoc.count(doc):
		var pl := HouseDoc.storey(doc, i)
		for nid: String in pl["nodes"]:
			var q := HousePlan.pos(pl, nid)
			lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
			hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	for st: Dictionary in doc["stairs"]:
		for poly: PackedVector2Array in HouseDoc.stair_footprint(doc, str(st["id"])):
			for q: Vector2 in poly:
				lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
				hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	for oo: Dictionary in HouseOutdoor.list(doc):
		for q: Vector2 in HouseOutdoor.poly_of(oo):
			lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
			hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	var svc_b := HouseBackupParts.of(doc)
	if bool((svc_b["generator"] as Dictionary)["placed"]):
		for q: Vector2 in HouseBackupParts.gen_poly(svc_b):
			lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
			hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	if lo.x == INF:
		zoom = 50.0
		pan = size * 0.5 - Vector2(3, 2) * zoom
		queue_redraw()
		return
	var ext := hi - lo
	var room := size - Vector2(90.0, 90.0)
	zoom = clampf(minf(room.x / maxf(ext.x, 0.5), room.y / maxf(ext.y, 0.5)), ZOOM_MIN, 160.0)
	pan = (size - ext * zoom) * 0.5 - lo * zoom
	queue_redraw()


func _zoom_about(at: Vector2, f: float) -> void:
	_auto_fit = false
	var before := to_plan(at)
	zoom = clampf(zoom * f, ZOOM_MIN, ZOOM_MAX)
	pan = at - before * zoom
	queue_redraw()


func _tol() -> float:
	return PICK_PX / zoom


# --- state for checks -----------------------------------------------------------

func typed() -> String:
	return _typed


func draft_active() -> bool:
	return _chain != null or _room_a != null or _meas_a != null or _void_a != null or _zone_a != null \
		or not _zone_pts.is_empty() or not _drag.is_empty() or not _out_drag.is_empty() or not _bar_pts.is_empty()


func chain_from() -> Variant:
	return _chain


func hover_snap() -> Dictionary:
	return _snap


func last_opening() -> Dictionary:
	return _last_opening


# --- drafts ---------------------------------------------------------------------

func cancel_draft() -> void:
	if not _drag.is_empty() and _edit_open:
		_restore(_drag["base"])
		_rev += 1
		edit_cancelled.emit()
		changed.emit()
	if not _out_drag.is_empty() and _edit_open and _out_drag.has("base"):
		_restore(_out_drag["base"])
		_rev += 1
		edit_cancelled.emit()
		changed.emit()
	_out_drag = {}
	_bar_pts = PackedVector2Array()
	_drag = {}
	_chain = null
	_room_a = null
	_room_dragging = false
	_meas_a = null
	_meas_b = null
	_void_a = null
	_zone_a = null
	_zone_drag = false
	_zone_pts = PackedVector2Array()
	_typed = ""
	_press_s = Vector2.INF
	_pan_mode = false
	_edit_open = false
	queue_redraw()


func _begin_edit() -> void:
	if not _edit_open:
		_edit_open = true
		edit_begin.emit()


func _end_edit() -> void:
	_edit_open = false


func _done() -> void:
	_rev += 1
	changed.emit()
	queue_redraw()


func _restore(base: Dictionary) -> void:
	doc.clear()
	for k: String in base:
		doc[k] = (base[k] as Variant).duplicate(true) if base[k] is Dictionary or base[k] is Array else base[k]


func _snap_opts(ev_mods: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var o := {"tol": _tol() * 1.0, "ctrl": bool(ev_mods.get("ctrl", false)),
		"alt": bool(ev_mods.get("alt", false)), "shift": bool(ev_mods.get("shift", false))}
	for k: String in extra:
		o[k] = extra[k]
	return o


func _mods(ev: InputEventWithModifiers) -> Dictionary:
	return {"ctrl": ev.ctrl_pressed, "alt": ev.alt_pressed, "shift": ev.shift_pressed}


# --- input ----------------------------------------------------------------------

func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				if not drop_view.is_empty() and drop_ctl != null:
					drop_ctl.call("turn", 90.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -90.0)
				else:
					_zoom_about(mb.position, 1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_MIDDLE or mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_pan_mode = true
				_press_btn = mb.button_index
				_press_s = mb.position
			elif _press_btn == mb.button_index:
				_pan_mode = false
				_press_s = Vector2.INF
			accept_event()
			return
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		grab_focus()
		_mouse = mb.position
		if mb.pressed:
			_on_press(mb)
		else:
			_on_release(mb)
		accept_event()
	elif e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		_mouse = mm.position
		if _pan_mode:
			_auto_fit = false
			pan += mm.relative
			queue_redraw()
			return
		_on_motion(mm)


func _on_press(mb: InputEventMouseButton) -> void:
	_press_s = mb.position
	_press_btn = MOUSE_BUTTON_LEFT
	if ul_mode != "" and ul_tex != null and not ul_xf.is_empty():
		if ul_mode == "scale":
			var px := HousePlanEdit.underlay_to_px(ul_xf, to_plan(mb.position))
			if ul_picks.size() >= 2:
				ul_picks.clear()
			ul_picks.append(px)
			underlay_picked.emit(px)
			queue_redraw()
		elif ul_mode == "move":
			_ul_drag = to_plan(mb.position)
			edit_begin.emit()
		return
	var mods := _mods(mb)
	var p := to_plan(mb.position)
	var pl := plan()
	match tool:
		"select":
			var hd := _plan_handle_at(mb.position)
			if not hd.is_empty():
				_drag = {"mode": "handle", "id": str(sel.get("id", "")), "h": hd["h"], "out": hd["out"],
					"base": doc.duplicate(true), "from": p, "started": false, "corner": -1}
				queue_redraw()
				return
			var pk := HousePlanEdit.pick_doc(doc, si, p, _tol())
			# Select picks anything: a piece of furniture or a deck under the pointer
			# hands over to the tool that owns it, and the press carries on there.
			if pk.is_empty() or ["room", "zone", "void"].has(str(pk.get("kind", ""))):
				if not _furn_at(p).is_empty():
					_set_sel({})
					tool_wanted.emit("furnish")
					_press_s = mb.position
					_furnish_press(p)
					queue_redraw()
					return
				if pk.is_empty() and not _out_pick_here(p).is_empty():
					_set_sel({})
					tool_wanted.emit("outside")
					_press_s = mb.position
					_out_press(p, mods)
					queue_redraw()
					return
			_set_sel(pk)
			if pk.is_empty():
				_pan_mode = true
				_press_btn = MOUSE_BUTTON_LEFT
			elif ["node", "wall", "opening", "stair", "zone", "zone_corner"].has(str(pk["kind"])):
				_drag = {"mode": str(pk["kind"]), "id": str(pk["id"]), "base": doc.duplicate(true),
					"from": p, "started": false, "corner": int(pk.get("corner", -1))}
		"wall":
			if mb.double_click:
				_chain = null
				_typed = ""
				queue_redraw()
				tool_finished.emit()
				return
			var s := HousePlanEdit.snap(pl, p, _chain, _snap_opts(mods))
			var q: Vector2 = s["p"]
			if _chain == null:
				_chain = q
			else:
				_commit_wall(_chain as Vector2, q)
				_chain = q
			_snap = s
		"room":
			var s2 := HousePlanEdit.snap(pl, p, null, _snap_opts(mods))
			if _room_a == null:
				_room_a = s2["p"]
				_room_dragging = true
			else:
				_commit_room(_room_a as Vector2, s2["p"], str(s2["kind"]) != "grid" and str(s2["kind"]) != "none")
				_room_a = null
		"zone":
			var sz := HousePlanEdit.snap(pl, p, null, _snap_opts(mods))
			var qz: Vector2 = sz["p"]
			if not _zone_pts.is_empty():
				if _zone_pts.size() >= 3 and to_screen(_zone_pts[0]).distance_to(mb.position) <= PICK_PX * 1.4:
					_commit_zone_poly()
				elif mb.double_click and _zone_pts.size() >= 3:
					_commit_zone_poly()
				else:
					_zone_pts.append(qz)
			else:
				_zone_a = qz
				_zone_drag = true
		"door", "window", "opening", "fireplace":
			_drag = {"mode": "place", "started": false}
		"name":
			name_requested.emit(p)
		"measure":
			var s3 := HousePlanEdit.snap(pl, p, null, _snap_opts(mods, {"grid": 0.01, "tol": 0.0}))
			if _meas_a == null or _meas_b != null:
				_meas_a = s3["p"]
				_meas_b = null
			else:
				_meas_b = s3["p"]
				var m := HousePlanEdit.measure(pl, _meas_a as Vector2, _meas_b as Vector2, _tol() * 1.5)
				_meas_a = m["a"]
				_meas_b = m["b"]
				measured.emit(float(m["len"]))
				status.emit("%s across" % HousePlanEdit.format_length(float(m["len"])))
		"delete":
			var pk2 := HousePlanEdit.pick_doc(doc, si, p, _tol())
			if not pk2.is_empty():
				_begin_edit()
				HousePlanEdit.delete_doc(doc, si, pk2)
				_end_edit()
				_set_sel({})
				_done()
		"void":
			if si == 0:
				status.emit("There is no floor below the ground storey to open to")
			else:
				_void_a = HousePlanEdit.snap(pl, p, null, _snap_opts(mods))["p"]
		"vault":
			if si != HouseDoc.count(doc) - 1:
				status.emit("Only the top storey has the roof over it: go up a storey to open a ceiling to it")
			else:
				_void_a = HousePlanEdit.snap(pl, p, null, _snap_opts(mods))["p"]
		"furnish":
			_furnish_press(p)
		"services":
			_services_press(p)
		"roof":
			_roof_press(p, mods)
		"outside":
			if not _bar_press(p, mods, mb.double_click):
				_out_press(p, mods)
		"stair":
			if si > HouseDoc.count(doc) - 2:
				status.emit("Add a storey above first: a stair goes up to the next one")
			else:
				var s4 := HousePlanEdit.snap(pl, p, null, _snap_opts(mods, {"grid": 0.05}))
				_begin_edit()
				var sid := HousePlanEdit.place_stair(doc, si, s4["p"], stair_opts)
				_end_edit()
				if sid != "":
					_set_sel({"kind": "stair", "id": sid})
					_done()
	queue_redraw()


func _on_motion(mm: InputEventMouseMotion) -> void:
	if ul_mode == "move" and _ul_drag != Vector2.INF and not ul_xf.is_empty():
		var q := to_plan(mm.position)
		set_underlay_xf(HousePlanEdit.underlay_move(ul_xf, q - _ul_drag))
		_ul_drag = q
		return
	if ul_mode != "":
		_mouse = mm.position
		queue_redraw()
		return
	var mods := _mods(mm)
	var p := to_plan(mm.position)
	var pl := plan()
	_hover = {}
	var left := (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0
	if _pan_mode and _press_btn == MOUSE_BUTTON_LEFT and left:
		_auto_fit = false
		pan += mm.relative
		queue_redraw()
		return
	match tool:
		"roof":
			_roof_motion(p, mods, left)
		"outside":
			_out_motion(p, mods, left)
		"select":
			if not _drag.is_empty() and left:
				_drag_motion(mm, p, mods)
			else:
				_hover = HousePlanEdit.pick_doc(doc, si, p, _tol())
		"wall":
			_snap = HousePlanEdit.snap(pl, p, _chain, _snap_opts(mods))
		"room":
			_snap = HousePlanEdit.snap(pl, p, null, _snap_opts(mods))
		"zone":
			_snap = HousePlanEdit.snap(pl, p, null, _snap_opts(mods))
		"door", "window", "opening", "fireplace":
			_snap = {}
			_last_opening = HousePlanEdit.place_opening(pl, p, tool, _opening_w())
		"measure":
			_snap = HousePlanEdit.snap(pl, p, null, _snap_opts(mods, {"grid": 0.01, "tol": 0.0}))
		"void", "vault", "stair":
			_snap = HousePlanEdit.snap(pl, p, null, _snap_opts(mods))
		"furnish":
			_furnish_motion(mm, p, left)
		"services":
			_mouse = mm.position
			_gen_motion(p)
		_:
			_hover = HousePlanEdit.pick_doc(doc, si, p, _tol())
	queue_redraw()


func _opening_w() -> float:
	return float((opening_opts.get(tool, {}) as Dictionary).get("w", 0.0))


func _drag_motion(mm: InputEventMouseMotion, p: Vector2, mods: Dictionary) -> void:
	if not bool(_drag["started"]):
		if mm.position.distance_to(_press_s) < CLICK_PX:
			return
		_drag["started"] = true
		_begin_edit()
	var base: Dictionary = _drag["base"]
	_restore(base)
	var pl := plan()
	var bpl := HouseDoc.storey(base, si)
	match str(_drag["mode"]):
		"node":
			var s := HousePlanEdit.snap(bpl, p, null, _snap_opts(mods, {"skip_nodes": [str(_drag["id"])]}))
			_snap = s
			HousePlanEdit.drag_node(pl, str(_drag["id"]), s["p"], false)
		"wall":
			var delta := p - (_drag["from"] as Vector2)
			var w: Dictionary = bpl["walls"][str(_drag["id"])]
			var a := HousePlan.pos(bpl, str(w["a"]))
			var d := (HousePlan.pos(bpl, str(w["b"])) - a).normalized()
			var n := Vector2(-d.y, d.x)
			var across := delta.dot(n)
			if not bool(mods.get("alt", false)):
				across = snappedf(across, HousePlanEdit.FINE_M if bool(mods.get("ctrl", false)) else 0.05)
			HousePlanEdit.drag_wall(pl, str(_drag["id"]), n * across)
		"opening":
			HousePlanEdit.move_opening_to(pl, str(_drag["id"]), p)
		"stair":
			var st := HouseDoc.stair(base, str(_drag["id"]))
			var at0 := Vector2(float(st["at"][0]), float(st["at"][1]))
			var dl := p - (_drag["from"] as Vector2)
			if not bool(mods.get("alt", false)):
				dl = Vector2(snappedf(dl.x, 0.05), snappedf(dl.y, 0.05))
			HousePlanEdit.move_stair(doc, str(_drag["id"]), at0 + dl)
		"zone", "zone_corner":
			_zone_drag_to(bpl, p, mods)
		"handle":
			_handle_drag_to(p, mods)
	_rev += 1
	changed.emit()


## A resize handle of the selected wall, opening or stair pulled to p (HouseHandles'
## own rule, the one the 3D view uses).
func _handle_drag_to(p: Vector2, mods: Dictionary) -> void:
	var out: Vector2 = _drag["out"]
	var t := (p - (_drag["from"] as Vector2)).dot(out)
	if not bool(mods.get("alt", false)):
		t = snappedf(t, HousePlanEdit.FINE_M if bool(mods.get("ctrl", false)) else 0.05)
	var state := {"doc": doc, "spec": outside_spec, "items": [], "pieces": []}
	if HouseHandles.apply(state, _drag["h"], t):
		status.emit(HouseHandles.readout(state, _drag["h"]))


## The handles of what is selected, on the plan: [{h, out, s: screen point, round}].
## A wall's, an opening's or a stair's stand HANDLE_OUT_PX out from the thing, so a
## press on the thing itself still moves it.
func _plan_handles() -> Array:
	var pk := {}
	var off := HANDLE_OUT_PX
	if furn_sel != "" and (tool == "furnish" or tool == "select"):
		pk = {"kind": "furn", "id": furn_sel, "storey": si}
		off = 0.0
		# a small piece (a chair) seen from far: its edge handles would cover its middle,
		# and a press meant to move it would resize it. Stand them off instead.
		var fit := furn_item(furn_sel)
		if fit.get("size") is Vector2:
			var ppm := (to_screen(Vector2(1, 0)) - to_screen(Vector2.ZERO)).length()
			var fs: Vector2 = fit["size"]
			if minf(fs.x, fs.y) * 0.5 * ppm < HANDLE_PICK_PX * 2.2:
				off = HANDLE_OUT_PX
	elif tool == "select" and ["wall", "opening", "stair"].has(str(sel.get("kind", ""))):
		pk = {"kind": str(sel["kind"]), "id": str(sel["id"]), "storey": si}
	if pk.is_empty():
		return []
	var out: Array = []
	for m: Dictionary in HouseHandles.plan_marks(pk, doc, outside_spec, furn_items):
		var o: Vector2 = m["out"]
		out.append({"h": m["h"], "out": o, "round": bool(m["round"]), "s": to_screen(m["at"]) + o * off})
	return out


func _plan_handle_at(spos: Vector2) -> Dictionary:
	var best := {}
	var bd := HANDLE_PICK_PX
	for e: Dictionary in _plan_handles():
		var d := (e["s"] as Vector2).distance_to(spos)
		if d <= bd:
			bd = d
			best = e
	return best


func _draw_plan_handles() -> void:
	if not _furn_drag.is_empty() or (not _drag.is_empty() and bool(_drag.get("started", false))):
		return
	for e: Dictionary in _plan_handles():
		var q: Vector2 = e["s"]
		if bool(e["round"]):
			draw_circle(q, 5.0, COL_SEL)
			draw_arc(q, 5.0, 0.0, TAU, 16, COL_BG, 1.5, true)
		else:
			var r := Rect2(q - Vector2(4.5, 4.5), Vector2(9, 9))
			draw_rect(r, COL_SEL)
			draw_rect(r, COL_BG, false, 1.5)


## A zone drag: the whole zone, or one corner (snapped to wall faces and corners).
func _zone_drag_to(bpl: Dictionary, p: Vector2, mods: Dictionary) -> void:
	var zid := str(_drag["id"])
	if str(_drag["mode"]) == "zone_corner":
		var s := HousePlanEdit.snap(bpl, p, null, _snap_opts(mods))
		_snap = s
		HousePlanEdit.move_zone_corner(plan(), zid, int(_drag["corner"]), s["p"])
		return
	var dl := p - (_drag["from"] as Vector2)
	if not bool(mods.get("alt", false)):
		dl = Vector2(snappedf(dl.x, 0.05), snappedf(dl.y, 0.05))
	HousePlan.move_zone(plan(), zid, dl)


func _on_release(mb: InputEventMouseButton) -> void:
	if ul_mode != "":
		_ul_drag = Vector2.INF
		return
	var mods := _mods(mb)
	var p := to_plan(mb.position)
	var pl := plan()
	var clicked := _press_s != Vector2.INF and mb.position.distance_to(_press_s) < CLICK_PX
	if _pan_mode and _press_btn == MOUSE_BUTTON_LEFT:
		_pan_mode = false
	match tool:
		"services":
			_gen_release()
		"roof":
			_roof_release(p)
		"outside":
			_out_release(p, mods)
		"furnish":
			_furnish_release(p)
		"select":
			if not _drag.is_empty():
				if bool(_drag["started"]):
					# Release: do the move for real (settle), from the pre-drag doc.
					var base: Dictionary = _drag["base"]
					_restore(base)
					var bpl := HouseDoc.storey(base, si)
					var plx := plan()
					match str(_drag["mode"]):
						"node":
							var s := HousePlanEdit.snap(bpl, p, null, _snap_opts(mods, {"skip_nodes": [str(_drag["id"])]}))
							var dropped := HousePlanEdit.drag_node(plx, str(_drag["id"]), s["p"], true)
							if not dropped.is_empty():
								status.emit("%d door or window did not fit and was removed" % dropped.size())
							_set_sel({} if not (plx["nodes"] as Dictionary).has(str(_drag["id"])) else sel)
						"wall":
							var w: Dictionary = bpl["walls"][str(_drag["id"])]
							var a := HousePlan.pos(bpl, str(w["a"]))
							var d := (HousePlan.pos(bpl, str(w["b"])) - a).normalized()
							var n := Vector2(-d.y, d.x)
							var across := (p - (_drag["from"] as Vector2)).dot(n)
							if not bool(mods.get("alt", false)):
								across = snappedf(across, HousePlanEdit.FINE_M if bool(mods.get("ctrl", false)) else 0.05)
							HousePlanEdit.drag_wall(plx, str(_drag["id"]), n * across)
						"opening":
							HousePlanEdit.move_opening_to(plx, str(_drag["id"]), p)
						"stair":
							var st := HouseDoc.stair(base, str(_drag["id"]))
							var at0 := Vector2(float(st["at"][0]), float(st["at"][1]))
							var dl := p - (_drag["from"] as Vector2)
							if not bool(mods.get("alt", false)):
								dl = Vector2(snappedf(dl.x, 0.05), snappedf(dl.y, 0.05))
							HousePlanEdit.move_stair(doc, str(_drag["id"]), at0 + dl)
						"zone", "zone_corner":
							_zone_drag_to(bpl, p, mods)
						"handle":
							_handle_drag_to(p, mods)
					_end_edit()
					_snap = {}
					_done()
				_drag = {}
		"wall":
			pass
		"room":
			if _room_a != null and _room_dragging:
				_room_dragging = false
				if not clicked:
					var s2 := HousePlanEdit.snap(pl, p, null, _snap_opts(mods))
					_commit_room(_room_a as Vector2, s2["p"], str(s2["kind"]) != "grid" and str(s2["kind"]) != "none")
					_room_a = null
		"zone":
			if _zone_a != null and _zone_drag:
				_zone_drag = false
				if clicked:
					# a click starts a zone drawn corner by corner
					_zone_pts = PackedVector2Array([_zone_a as Vector2])
					_zone_a = null
				else:
					var sz2 := HousePlanEdit.snap(pl, p, null, _snap_opts(mods))
					_commit_zone_rect(_zone_a as Vector2, sz2["p"])
					_zone_a = null
		"door", "window", "opening", "fireplace":
			if not _drag.is_empty():
				_drag = {}
				_place_opening_at(p)
		"void", "vault":
			if _void_a != null:
				var s3 := HousePlanEdit.snap(pl, p, null, _snap_opts(mods))
				_begin_edit()
				var vid := HousePlanEdit.add_void_rect(doc, si, _void_a as Vector2, s3["p"],
					HouseVault.AREA_KIND if tool == "vault" else "")
				_end_edit()
				_void_a = null
				if vid != "":
					_set_sel({"kind": "void", "id": vid})
					_done()
				else:
					status.emit("Drag a rectangle at least 30 cm each way")
	_press_s = Vector2.INF
	queue_redraw()


func _place_opening_at(p: Vector2) -> void:
	var pl := plan()
	var opts: Dictionary = (opening_opts.get(tool, {}) as Dictionary).duplicate(true)
	var r := HousePlanEdit.place_opening(pl, p, tool, float(opts.get("w", 0.0)))
	if not bool(r["ok"]):
		status.emit("No room on a wall there")
		return
	if tool == "fireplace" and str(opts.get("sides", "")) != "both":
		opts["sides"] = fireplace_side(pl, str(r["wid"]), p)
	_begin_edit()
	var oid := HousePlanEdit.add_opening_at(pl, p, tool, float(opts.get("w", 0.0)), opts)
	_end_edit()
	if oid == "":
		status.emit("No room on a wall there")
		return
	_set_sel({"kind": "opening", "id": oid})
	_done()


## Which face of wall `wid` a fireplace placed at p opens on: the side of the wall the
## pointer is on, but never the outside of the house.
static func fireplace_side(pl: Dictionary, wid: String, p: Vector2) -> String:
	var w: Dictionary = pl["walls"][wid]
	var a := HousePlan.pos(pl, str(w["a"]))
	var d := (HousePlan.pos(pl, str(w["b"])) - a).normalized()
	var nl := Vector2(-d.y, d.x)
	var side := "l" if (p - a).dot(nl) >= 0.0 else "r"
	var outer := HousePlan.outer_poly(pl)
	if outer.size() >= 3:
		var mid := a + d * (Geometry2D.get_closest_point_to_segment(p, a, HousePlan.pos(pl, str(w["b"]))) - a).dot(d)
		var probe := mid + (nl if side == "l" else -nl) * (float(w["t"]) * 0.5 + 0.1)
		if not Geometry2D.is_point_in_polygon(probe, outer):
			side = "r" if side == "l" else "l"
	return side


func _commit_wall(a: Vector2, b: Vector2) -> void:
	if a.distance_to(b) < HousePlan.SNAP_M:
		return
	_begin_edit()
	HousePlan.add_wall(plan(), a, b, {"t": wall_t})
	_end_edit()
	_done()


func _zone_name() -> String:
	var nm := str(zone_opts.get("name", "")).strip_edges()
	return nm if nm != "" else str(zone_opts.get("label", ""))


func _commit_zone_rect(a: Vector2, b: Vector2) -> void:
	_begin_edit()
	var zid := HousePlanEdit.add_zone_rect(plan(), a, b, _zone_name(), str(zone_opts.get("type", "")))
	_end_edit()
	if zid == "":
		status.emit("Drag a space at least 30 cm each way")
		return
	_set_sel({"kind": "zone", "id": zid})
	status.emit("%s marked: a space with no walls" % (_zone_name() if _zone_name() != "" else "A space"))
	_done()


## Closes the zone drawn corner by corner. True when there was one to close.
func _commit_zone_poly() -> bool:
	if _zone_pts.size() < 3:
		return false
	var pts := _zone_pts
	_zone_pts = PackedVector2Array()
	_begin_edit()
	var zid := HousePlanEdit.add_zone_poly(plan(), pts, _zone_name(), str(zone_opts.get("type", "")))
	_end_edit()
	if zid == "":
		status.emit("That space is too small")
		return true
	_set_sel({"kind": "zone", "id": zid})
	_done()
	return true


func _commit_room(a: Vector2, b: Vector2, snap_walls: bool) -> void:
	_begin_edit()
	var r := HousePlanEdit.rect_room(plan(), a, b, true, {"t": wall_t, "snap_walls": snap_walls})
	_end_edit()
	if not bool(r["ok"]):
		status.emit("That is too small for a room")
		return
	var rc: Rect2 = r["inside"]
	status.emit("Room %s x %s inside" % [HousePlanEdit.format_length(rc.size.x), HousePlanEdit.format_length(rc.size.y)])
	_done()


func _set_sel(pk: Dictionary) -> void:
	if pk.hash() == sel.hash() and str(pk.get("id", "")) == str(sel.get("id", "")):
		return
	sel = pk
	selection_changed.emit(sel)
	queue_redraw()


func select(pk: Dictionary) -> void:
	_set_sel(pk)


## Delete what is selected.
func delete_selected() -> bool:
	if sel.is_empty():
		return false
	_begin_edit()
	var r := HousePlanEdit.delete_doc(doc, si, sel)
	_end_edit()
	if not bool(r["ok"]):
		return false
	_set_sel({})
	_done()
	return true


# --- typed lengths and keys ------------------------------------------------------

func _wants_typing() -> bool:
	return (tool == "wall" and _chain != null) or (tool == "room" and _room_a != null) or (tool == "measure" and _meas_a != null)


## A key from the modal. Returns true when the canvas used it.
func handle_key(k: InputEventKey) -> bool:
	if not k.pressed:
		return false
	if tool == "services" and not k.ctrl_pressed:
		if (k.keycode == KEY_DELETE or k.keycode == KEY_BACKSPACE) and svc_sel != "":
			service_remove.emit(svc_sel)
			return true
		if k.keycode == KEY_ESCAPE and (svc_pick != "" or svc_first != "" or not svc_members.is_empty()):
			svc_pick = ""
			svc_first = ""
			svc_members = []
			queue_redraw()
			service_picked.emit("", Vector2.INF)
			return true
	if tool == "outside" and not k.ctrl_pressed and not _bar_pts.is_empty():
		if k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			_bar_commit()
			return true
		if k.keycode == KEY_BACKSPACE:
			_bar_pts.remove_at(_bar_pts.size() - 1)
			queue_redraw()
			return true
		if k.keycode == KEY_ESCAPE:
			_bar_pts = PackedVector2Array()
			queue_redraw()
			return true
	if tool == "outside" and not k.ctrl_pressed:
		if k.keycode == KEY_ESCAPE and (not _out_drag.is_empty() or outside_sub != "edit" or outside_sel != ""):
			if not _out_drag.is_empty():
				cancel_draft()
			elif outside_sub != "edit":
				set_outside_sub("edit")
			else:
				select_outside("")
			queue_redraw()
			return true
		if (k.keycode == KEY_DELETE or k.keycode == KEY_BACKSPACE) and outside_sel != "":
			outside_delete_selected()
			return true
	if tool == "roof" and not k.ctrl_pressed:
		if k.keycode == KEY_ESCAPE and (not _roof_drag.is_empty() or roof_sub != "edit" or roof_sel != ""):
			if not _roof_drag.is_empty():
				_roof_drag = {}
			elif roof_sub != "edit":
				set_roof_sub("edit")
			else:
				roof_sel = ""
				roof_selected.emit("")
			queue_redraw()
			return true
		if (k.keycode == KEY_DELETE or k.keycode == KEY_BACKSPACE) and roof_sel != "":
			roof_delete()
			return true
	if tool == "furnish" and not k.ctrl_pressed:
		if k.keycode == KEY_R:
			furnish_turn(-90.0 if k.shift_pressed else 90.0)
			return true
		if (k.keycode == KEY_DELETE or k.keycode == KEY_BACKSPACE) and furn_sel != "":
			furnish_remove.emit(furn_sel)
			return true
	if tool == "zone" and not _zone_pts.is_empty() and not k.ctrl_pressed:
		if k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			if not _commit_zone_poly():
				status.emit("Click at least three corners")
			queue_redraw()
			return true
		if k.keycode == KEY_BACKSPACE:
			_zone_pts.remove_at(_zone_pts.size() - 1)
			queue_redraw()
			return true
	if k.keycode == KEY_ESCAPE:
		if _typed != "":
			_typed = ""
			queue_redraw()
			return true
		if draft_active():
			cancel_draft()
			return true
		return false
	if _wants_typing():
		if k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			return commit_typed()
		if k.keycode == KEY_BACKSPACE and _typed != "":
			_typed = _typed.substr(0, _typed.length() - 1)
			queue_redraw()
			return true
		var ch := _char_of(k)
		if ch != "" and _typing_char_ok(ch):
			_typed += ch
			queue_redraw()
			return true
	return false


func _char_of(k: InputEventKey) -> String:
	if k.unicode > 0:
		return char(k.unicode)
	if k.keycode >= KEY_0 and k.keycode <= KEY_9:
		return char(int(k.keycode))
	match k.keycode:
		KEY_PERIOD, KEY_KP_PERIOD:
			return "."
		KEY_APOSTROPHE:
			return "\"" if k.shift_pressed else "'"
		KEY_SLASH:
			return "/"
		KEY_SPACE:
			return " "
		KEY_X:
			return "x"
	return ""


func _typing_char_ok(ch: String) -> bool:
	if _typed == "":
		return ch >= "0" and ch <= "9" or ch == "."
	return "0123456789.'\"/ xmcinft".contains(ch)


## Types a whole string as if keys were pressed (checks).
func type_text(text: String) -> void:
	for i in text.length():
		var ch := text[i]
		if _wants_typing() and _typing_char_ok(ch):
			_typed += ch
	queue_redraw()


## Enter on the typed text: a wall of that inside length along the mouse
## direction, or a room of W x D from the first corner toward the mouse.
func commit_typed() -> bool:
	if _typed.strip_edges() == "":
		return false
	var txt := _typed
	var pl := plan()
	if tool == "wall" and _chain != null:
		var ln := HousePlanEdit.parse_length(txt)
		if is_nan(ln) or ln < 0.05:
			status.emit("That is not a length. Try 3.6m or 12'6\"")
			return true
		var from := _chain as Vector2
		var toward := _dir_toward(from)
		_begin_edit()
		var r := HousePlanEdit.add_wall_typed(pl, from, from + toward, ln, {"t": wall_t})
		_end_edit()
		_typed = ""
		if bool(r["ok"]):
			var wid := str(r["wid"])
			if wid != "" and (plan()["walls"] as Dictionary).has(wid):
				var w: Dictionary = plan()["walls"][wid]
				_chain = HousePlan.pos(plan(), str(w["b"]))
			else:
				_chain = from + toward * ln
			status.emit("Wall %s inside" % HousePlanEdit.format_length(ln))
		_done()
		return true
	if tool == "room" and _room_a != null:
		var parts := txt.to_lower().split("x", false)
		var w_m := HousePlanEdit.parse_length(parts[0].strip_edges()) if parts.size() > 0 else NAN
		var d_m := HousePlanEdit.parse_length(parts[1].strip_edges()) if parts.size() > 1 else w_m
		if is_nan(w_m) or is_nan(d_m):
			status.emit("Type width x depth, like 3.6 x 2.8m")
			return true
		var a := _room_a as Vector2
		var m := to_plan(_mouse)
		var sx := -1.0 if m.x < a.x else 1.0
		var sy := -1.0 if m.y < a.y else 1.0
		_commit_room(a, a + Vector2(sx * w_m, sy * d_m), false)
		_room_a = null
		_typed = ""
		return true
	if tool == "measure" and _meas_a != null:
		_typed = ""
		return true
	return false


func _dir_toward(from: Vector2) -> Vector2:
	var m := to_plan(_mouse) - from
	if m.length() < 1e-4:
		return Vector2.RIGHT
	var s := HousePlanEdit.snap(plan(), to_plan(_mouse), from, {"tol": 0.0, "grid": 0.01})
	var d := (s["p"] as Vector2) - from
	if d.length() < 1e-4:
		d = m
	return d.normalized()


# --- drawing --------------------------------------------------------------------

func _refresh_cache() -> void:
	if _cache_rev == _rev and _cache_si == si:
		return
	_cache_rev = _rev
	_cache_si = si
	_rooms = HousePlan.rooms(plan())


func _draw() -> void:
	if _font == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), COL_BG)
	_refresh_cache()
	_draw_grid()
	_draw_underlay()
	if show_below and si > 0:
		_draw_ghost(HouseDoc.storey(doc, si - 1))
	var pl := plan()
	_draw_rooms()
	_draw_zones()
	_draw_voids()
	_draw_walls(pl)
	_draw_openings(pl)
	_draw_outdoor()
	if tool == "roof":
		_draw_roof()
		_draw_scale_bar()
		return
	_draw_stairs()
	_draw_furniture()
	_draw_services()
	if show_dims and zoom >= LABEL_MIN_ZOOM:
		_draw_dims(pl)
	_draw_selection(pl)
	_draw_plan_handles()
	_draw_draft(pl)
	_draw_scale_bar()


# --- the plan picture ---------------------------------------------------------------

## Shows storey `si`'s picture: `tex` with the doc's record `rec` ({xf, opacity,
## shown}). An empty record or no texture takes it away.
func set_underlay(tex: Texture2D, rec: Dictionary) -> void:
	ul_tex = tex
	if rec.is_empty() or tex == null:
		ul_xf = []
		ul_tex = null
		ul_mode = ""
		ul_picks.clear()
	else:
		ul_xf = (rec["xf"] as Array).duplicate()
		ul_opacity = float(rec.get("opacity", 0.5))
		ul_shown = bool(rec.get("shown", true))
	queue_redraw()


## A new transform from a move, written to the doc.
func set_underlay_xf(xf: Array) -> void:
	ul_xf = xf
	var rec := HouseDoc.underlay(doc, si).duplicate(true)
	if not rec.is_empty():
		rec["xf"] = xf
		HouseDoc.set_underlay(doc, si, rec)
	changed.emit()
	queue_redraw()


func set_underlay_mode(m: String) -> void:
	ul_mode = m if ul_tex != null else ""
	ul_picks.clear()
	_ul_drag = Vector2.INF
	queue_redraw()


func _draw_underlay() -> void:
	if ul_tex == null or ul_xf.is_empty() or not ul_shown:
		return
	var rot := float(ul_xf[2])
	var k := float(ul_xf[3]) * zoom
	var origin := to_screen(Vector2(float(ul_xf[0]), float(ul_xf[1])))
	draw_set_transform_matrix(Transform2D(Vector2(cos(rot), sin(rot)) * k, Vector2(-sin(rot), cos(rot)) * k, origin))
	draw_texture_rect(ul_tex, Rect2(Vector2.ZERO, ul_tex.get_size()), false, Color(1, 1, 1, ul_opacity))
	draw_set_transform_matrix(Transform2D.IDENTITY)
	for px: Vector2 in ul_picks:
		var s := to_screen(HousePlanEdit.underlay_to_plan(ul_xf, px))
		draw_circle(s, 5.0, COL_SEL)
		draw_arc(s, 8.0, 0.0, TAU, 20, Color(0, 0, 0, 0.8), 2.0)
	if ul_picks.size() == 2:
		draw_line(to_screen(HousePlanEdit.underlay_to_plan(ul_xf, ul_picks[0])),
			to_screen(HousePlanEdit.underlay_to_plan(ul_xf, ul_picks[1])), COL_SEL, 2.0)


func _scr(poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in poly:
		out.append(to_screen(p))
	return out


func _fill(poly: PackedVector2Array, col: Color) -> void:
	if poly.size() < 3:
		return
	if Geometry2D.triangulate_polygon(poly).is_empty():
		return
	draw_colored_polygon(poly, col)


func _line_poly(poly: PackedVector2Array, col: Color, w: float, closed: bool = true) -> void:
	if poly.size() < 2:
		return
	var pts := poly.duplicate()
	if closed:
		pts.append(poly[0])
	draw_polyline(pts, col, w, true)


func _text(at: Vector2, s: String, col: Color, fs: int = 12, centre: bool = true, bold: bool = false) -> void:
	var f := _font_b if bold else _font
	var w := f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var x := at.x - w * 0.5 if centre else at.x
	draw_string(f, Vector2(x, at.y + fs * 0.35), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


func _draw_grid() -> void:
	var step := 0.1
	for c in [0.1, 0.5, 1.0, 5.0, 10.0, 50.0]:
		step = c
		if c * zoom >= 14.0:
			break
	var lo := to_plan(Vector2.ZERO)
	var hi := to_plan(size)
	var x0 := floorf(lo.x / step) * step
	var x := x0
	while x <= hi.x:
		var maj := absf(fmod(x + 1e-6, step * 5.0)) < 1e-4 or step >= 1.0
		var sx := to_screen(Vector2(x, 0)).x
		draw_line(Vector2(sx, 0), Vector2(sx, size.y), COL_GRID_MAJOR if maj and step < 1.0 else COL_GRID, 1.0)
		x += step
	var z := floorf(lo.y / step) * step
	while z <= hi.y:
		var maj2 := absf(fmod(z + 1e-6, step * 5.0)) < 1e-4 or step >= 1.0
		var sy := to_screen(Vector2(0, z)).y
		draw_line(Vector2(0, sy), Vector2(size.x, sy), COL_GRID_MAJOR if maj2 and step < 1.0 else COL_GRID, 1.0)
		z += step


func _draw_ghost(below: Dictionary) -> void:
	if below.is_empty():
		return
	for wid: String in below["walls"]:
		var o := HousePlan.outline(below, wid)
		_fill(_scr(o), COL_GHOST)


func _room_col(r: Dictionary) -> Color:
	var typ := str(r.get("type", ""))
	if typ == "":
		return Color(1, 1, 1, 0.05)
	var h := float(ROOM_HUES.get(typ, (float(typ.hash() % 100)) / 100.0))
	return Color.from_hsv(h, 0.45, 0.85, 0.16)


func _draw_rooms() -> void:
	for r: Dictionary in _rooms:
		var net: PackedVector2Array = r["net"]
		_fill(_scr(net), _room_col(r))
		if bool(r.get("open", false)):
			_hatch(net, COL_VOID)
		var c := to_screen(_room_label_at(r))
		var nm := str(r["name"])
		var area := HousePlanEdit.format_area(float(r["net_area"]))
		if zoom >= 14.0:
			if nm != "":
				_text(c + Vector2(0, -7), nm, COL_TEXT, 13, true, true)
				_text(c + Vector2(0, 8), area, COL_TEXT_S, 11)
			else:
				_text(c, area, COL_TEXT_S, 11)


## Where a room's name goes: its centre, or (when a zone covers that) the middle
## of the biggest part of the room no zone covers.
func _room_label_at(r: Dictionary) -> Vector2:
	var c: Vector2 = r["centroid"]
	var zs: Array = plan().get("zones", [])
	if zs.is_empty():
		return c
	var covered := false
	for z: Dictionary in zs:
		if Geometry2D.is_point_in_polygon(c, HousePlan.zone_poly(z)):
			covered = true
			break
	if not covered:
		return c
	var pieces: Array = [r["net"]]
	for z: Dictionary in zs:
		var next: Array = []
		for pc: PackedVector2Array in pieces:
			for q: PackedVector2Array in Geometry2D.clip_polygons(pc, HousePlan.zone_poly(z)):
				if HouseGeo.area(q) > 0.05:
					next.append(q)
		pieces = next
	var best := PackedVector2Array()
	var best_a := 0.0
	for pc: PackedVector2Array in pieces:
		if HouseGeo.area(pc) > best_a:
			best_a = HouseGeo.area(pc)
			best = pc
	return HouseGeo.inner_point(best) if best.size() >= 3 else c


## Zones (spaces with no walls): a light fill in the kind's colour, a dashed edge,
## the name. They lie over the room they are in.
func _draw_zones() -> void:
	for z: Dictionary in HousePlan.zones(plan(), _rooms):
		var poly: PackedVector2Array = z["poly"]
		var col := _room_col(z)
		col.a = 0.22
		_fill(_scr(poly), col)
		var edge := Color.from_hsv(col.h, 0.5, 1.0, 0.9) if str(z["type"]) != "" else COL_TEXT_S
		var sp := _scr(poly)
		for i in sp.size():
			_dashed(sp[i], sp[(i + 1) % sp.size()], edge)
		if zoom >= 14.0:
			var c := to_screen(z["centroid"])
			var nm := str(z["name"])
			_text(c + Vector2(0, -7), nm if nm != "" else "Space", Color(edge, 1.0), 12, true, true)
			_text(c + Vector2(0, 8), HousePlanEdit.format_area(float(z["net_area"])), COL_TEXT_S, 10)


func _hatch(poly: PackedVector2Array, col: Color) -> void:
	if poly.size() < 3:
		return
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var step := 0.35
	var k := lo.x - (hi.y - lo.y)
	while k < hi.x:
		var a := Vector2(k, lo.y)
		var b := Vector2(k + (hi.y - lo.y), hi.y)
		var seg := Geometry2D.clip_polyline_with_polygon(PackedVector2Array([a, b]), poly)
		for s in seg:
			if s.size() >= 2:
				draw_line(to_screen(s[0]), to_screen(s[1]), Color(col, 0.55), 1.0, true)
		k += step
	_line_poly(_scr(poly), Color(col, 0.9), 1.5)


func _draw_voids() -> void:
	for v: Dictionary in plan()["voids"]:
		var poly := HousePlan._poly_of(v["poly"])
		var above := HouseVault.is_area(v)
		var vcol := COL_VAULT if above else COL_VOID
		_fill(_scr(poly), Color(vcol, 0.14))
		_hatch(poly, vcol)
		if zoom >= 14.0:
			_text(to_screen(HousePlan._centroid(poly)), "Open to above" if above else "Open to below", vcol, 11)
	# What the storey below opens up here: stairwells of a stair that arrives.
	if si > 0:
		for st: Dictionary in doc["stairs"]:
			if int(st["storey"]) != si - 1:
				continue
			for w: PackedVector2Array in HouseDoc.stair_well(doc, str(st["id"])):
				_fill(_scr(w), Color(COL_STAIR, 0.1))
				_line_poly(_scr(w), Color(COL_STAIR, 0.8), 1.5)
				if zoom >= 14.0:
					_text(to_screen(HousePlan._centroid(w)) + Vector2(0, 0), "stairwell", COL_STAIR, 10)


func _draw_walls(pl: Dictionary) -> void:
	var outer := HousePlan.outer_walls(pl)
	for wid: String in pl["walls"]:
		var o := HousePlan.outline(pl, wid)
		var col := COL_WALL_EXT if outer.has(wid) else COL_WALL
		_fill(_scr(o), col)
	for nid: String in pl["nodes"]:
		var j := HousePlan.joint(pl, nid)
		if j.size() >= 3:
			_fill(_scr(j), COL_WALL)
	for wid2: String in pl["walls"]:
		var o2 := HousePlan.outline(pl, wid2)
		_line_poly(_scr(o2), COL_WALL_EDGE, 1.0)


func _draw_openings(pl: Dictionary) -> void:
	for oid: String in pl["openings"]:
		var o: Dictionary = pl["openings"][oid]
		var box := HousePlan.opening_box(pl, oid)
		var wall: Dictionary = pl["walls"][str(o["wall"])]
		var a := HousePlan.pos(pl, str(wall["a"]))
		var d := (HousePlan.pos(pl, str(wall["b"])) - a).normalized()
		var n := Vector2(-d.y, d.x)
		var t := float(wall["t"])
		var c := a + d * float(o["at"])
		var w := float(o["w"])
		if HouseFireplace.is_fireplace(o):
			_draw_fireplace(pl, oid)
			continue
		# Cut the wall: a slightly fatter box so the band edges go too.
		var cut := PackedVector2Array([c - d * w * 0.5 - n * t * 0.52, c + d * w * 0.5 - n * t * 0.52,
			c + d * w * 0.5 + n * t * 0.52, c - d * w * 0.5 + n * t * 0.52])
		_fill(_scr(cut), COL_BG)
		var typ := str(o["type"])
		var col := COL_TEXT
		if typ == "window":
			_line_poly(_scr(box), col, 1.2)
			draw_line(to_screen(c - d * w * 0.5), to_screen(c + d * w * 0.5), Color(0.55, 0.8, 1.0), 2.0, true)
			draw_line(to_screen(c - d * w * 0.5 - n * t * 0.25), to_screen(c + d * w * 0.5 - n * t * 0.25), Color(col, 0.6), 1.0, true)
			draw_line(to_screen(c - d * w * 0.5 + n * t * 0.25), to_screen(c + d * w * 0.5 + n * t * 0.25), Color(col, 0.6), 1.0, true)
		elif typ == "opening":
			draw_line(to_screen(c - d * w * 0.5 - n * t * 0.5), to_screen(c - d * w * 0.5 + n * t * 0.5), col, 1.5)
			draw_line(to_screen(c + d * w * 0.5 - n * t * 0.5), to_screen(c + d * w * 0.5 + n * t * 0.5), col, 1.5)
		else:
			_draw_door(c, d, n, w, o, col)


const COL_FIREBOX := Color(0.16, 0.10, 0.08)
const COL_HEARTH := Color(0.42, 0.40, 0.38)
const COL_FLAME := Color(1.0, 0.55, 0.18)


## A fireplace in plan: the breast standing out of the wall, the hearth on the floor,
## the firebox through the wall and a flame mark in it.
func _draw_fireplace(pl: Dictionary, oid: String) -> void:
	var mk := HouseFireplace.plan_marks(pl, oid)
	for hp: PackedVector2Array in mk["hearths"]:
		_fill(_scr(hp), Color(COL_HEARTH, 0.85))
		_line_poly(_scr(hp), Color(COL_TEXT_S, 0.8), 1.0)
	for bp: PackedVector2Array in mk["breasts"]:
		_fill(_scr(bp), COL_WALL)
		_line_poly(_scr(bp), COL_WALL_EDGE, 1.0)
	var box: PackedVector2Array = mk["box"]
	_fill(_scr(box), COL_FIREBOX)
	_line_poly(_scr(box), COL_FLAME.darkened(0.3), 1.2)
	var c := to_screen(mk["fire"] as Vector2)
	var r := clampf(0.12 * zoom, 3.0, 14.0)
	var flame := PackedVector2Array([c + Vector2(0, -r * 1.3), c + Vector2(r * 0.7, r * 0.4), c + Vector2(0, r * 0.8),
		c + Vector2(-r * 0.7, r * 0.4)])
	draw_colored_polygon(flame, COL_FLAME if bool(pl["openings"][oid].get("lit", true)) else Color(COL_FLAME, 0.35))


## A door's leaf and swing arc. Swing "l" hinges at the wall's a-side jamb,
## "r" at the b-side; the leaf opens to the left of a -> b, `flip` to the right.
static func door_geometry(c: Vector2, d: Vector2, n: Vector2, w: float, o: Dictionary) -> Dictionary:
	var hinge_a := str(o.get("swing", "l")) != "r"
	var side := -1.0 if bool(o.get("flip", false)) else 1.0
	var h := c - d * w * 0.5 if hinge_a else c + d * w * 0.5
	var closed := c + d * w * 0.5 if hinge_a else c - d * w * 0.5
	var open_tip := h + n * side * w
	return {"hinge": h, "closed": closed, "open": open_tip}


## Draws a door and returns the marks it drew (HousePlanEdit.door_marks).
func _draw_door(c: Vector2, d: Vector2, n: Vector2, w: float, o: Dictionary, col: Color) -> Array:
	var style := str(o.get("style", "single"))
	var marks := HousePlanEdit.door_marks(style)
	if style == "double":
		var half := {"swing": "l", "flip": o.get("flip", false)}
		var gl := door_geometry(c - d * w * 0.25, d, n, w * 0.5, half)
		var half_r := {"swing": "r", "flip": o.get("flip", false)}
		var gr := door_geometry(c + d * w * 0.25, d, n, w * 0.5, half_r)
		for g: Dictionary in [gl, gr]:
			draw_line(to_screen(g["hinge"]), to_screen(g["open"]), col, 2.0, true)
			_arc(g["hinge"], g["closed"], g["open"], col)
		return marks
	if marks == ["track"]:
		draw_line(to_screen(c - d * w * 0.5 + n * 0.03), to_screen(c + d * w * 0.5 + n * 0.03), col, 2.0, true)
		return marks
	var g := door_geometry(c, d, n, w, o)
	draw_line(to_screen(g["hinge"]), to_screen(g["open"]), col, 2.0, true)
	_arc(g["hinge"], g["closed"], g["open"], col)
	return marks


func _arc(h: Vector2, from: Vector2, to: Vector2, col: Color) -> void:
	var r := h.distance_to(from)
	var a0 := (from - h).angle()
	var a1 := (to - h).angle()
	var da := angle_difference(a0, a1)
	var pts := PackedVector2Array()
	for i in 13:
		pts.append(to_screen(h + Vector2.from_angle(a0 + da * float(i) / 12.0) * r))
	draw_polyline(pts, Color(col, 0.7), 1.0, true)


func _draw_stairs() -> void:
	for st: Dictionary in doc["stairs"]:
		var lower := int(st["storey"])
		if lower != si and lower != si - 1:
			continue
		var sol := HouseDoc.stair_solved(doc, str(st["id"]))
		if sol.is_empty():
			continue
		var here := lower == si
		var col := COL_STAIR if here else Color(COL_STAIR, 0.45)
		if lower == si - 1:
			# The upper end: only what sits above this storey's floor shows as a dashed outline.
			for poly: PackedVector2Array in sol["footprint"]:
				_line_poly(_scr(poly), Color(col, 0.7), 1.0)
			for trl: Dictionary in (sol["spiral"] as Dictionary).get("treads", []):
				if bool(trl.get("landing", false)):
					_fill(_scr(trl["poly"]), Color(col, 0.3))
					_line_poly(_scr(trl["poly"]), col, 1.5)
			var srun: Dictionary = (sol["spiral"] as Dictionary).get("run", {})
			if not srun.is_empty():
				_fill(_scr(srun["poly"]), Color(col, 0.3))
				_line_poly(_scr(srun["poly"]), col, 1.5)
			continue
		for poly: PackedVector2Array in sol["footprint"]:
			_fill(_scr(poly), Color(col, 0.18))
			_line_poly(_scr(poly), col, 1.5)
		for f: Dictionary in sol["flights"]:
			var fo: Vector2 = f["foot"]
			var di: Vector2 = f["dir"]
			var nl := Vector2(di.y, -di.x)
			var wd := float(sol["width"])
			var tr := float(sol["tread"])
			for k in range(int(f["m"])):
				var q := fo + di * (float(k) * tr)
				draw_line(to_screen(q - nl * wd * 0.5), to_screen(q + nl * wd * 0.5), Color(col, 0.8), 1.0)
		for tr2: Dictionary in (sol["spiral"] as Dictionary).get("treads", []):
			_line_poly(_scr(tr2["poly"]), Color(col, 0.8), 1.0)
		var walk: Array = sol["walk"]
		if walk.size() >= 2:
			var pts := PackedVector2Array()
			for q3: Vector3 in walk:
				pts.append(to_screen(Vector2(q3.x, q3.z)))
			draw_polyline(pts, Color(COL_TEXT, 0.7), 1.5, true)
			var tip := pts[pts.size() - 1]
			var back := pts[pts.size() - 2]
			var dir := (tip - back).normalized()
			if dir != Vector2.ZERO:
				var nrm := Vector2(-dir.y, dir.x)
				draw_colored_polygon(PackedVector2Array([tip, tip - dir * 9 + nrm * 4, tip - dir * 9 - nrm * 4]), Color(COL_TEXT, 0.85))
			_text(pts[0] + Vector2(0, 12), "UP", Color(COL_TEXT, 0.85), 10)


func _draw_dims(pl: Dictionary) -> void:
	var drawn := {}
	for r: Dictionary in _rooms:
		var cen: Vector2 = r["centroid"]
		for wid: String in r["walls"]:
			if not (pl["walls"] as Dictionary).has(wid):
				continue
			var w: Dictionary = pl["walls"][wid]
			var a := HousePlan.pos(pl, str(w["a"]))
			var b := HousePlan.pos(pl, str(w["b"]))
			var d := (b - a).normalized()
			var nl := Vector2(-d.y, d.x)
			var mid := (a + b) * 0.5
			var side := "l" if (cen - mid).dot(nl) > 0.0 else "r"
			var key := "%s%s" % [wid, side]
			if drawn.has(key):
				continue
			drawn[key] = true
			var fl := HousePlan.face_len(pl, wid, side)
			if fl * zoom < 38.0:
				continue
			var towards := nl if side == "l" else -nl
			var at := to_screen(mid) + towards * (float(w["t"]) * 0.5 * zoom + 8.0)
			var ang := d.angle()
			if ang > PI * 0.5 or ang < -PI * 0.5:
				ang += PI
			draw_set_transform(at, ang, Vector2.ONE)
			_text(Vector2.ZERO, HousePlanEdit.format_length(fl), COL_TEXT_S, 11)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_selection(pl: Dictionary) -> void:
	_mark(sel, COL_SEL, 2.5, pl)
	if not _hover.is_empty() and _hover != sel and tool in ["select", "delete"]:
		_mark(_hover, COL_HOVER if tool == "select" else COL_WARN, 1.5, pl)


func _mark(pk: Dictionary, col: Color, w: float, pl: Dictionary) -> void:
	match str(pk.get("kind", "")):
		"node":
			if (pl["nodes"] as Dictionary).has(str(pk["id"])):
				draw_arc(to_screen(HousePlan.pos(pl, str(pk["id"]))), 7.0, 0.0, TAU, 20, col, w, true)
		"wall":
			if (pl["walls"] as Dictionary).has(str(pk["id"])):
				_line_poly(_scr(HousePlan.outline(pl, str(pk["id"]))), col, w)
		"opening":
			if (pl["openings"] as Dictionary).has(str(pk["id"])):
				_line_poly(_scr(HousePlan.opening_box(pl, str(pk["id"]))), col, w)
		"room":
			var r := HousePlanEdit.room_by_key(pl, str(pk["id"]))
			if not r.is_empty():
				_line_poly(_scr(r["net"]), col, w)
		"void":
			for v: Dictionary in pl["voids"]:
				if str(v["id"]) == str(pk["id"]):
					_line_poly(_scr(HousePlan._poly_of(v["poly"])), col, w)
		"zone", "zone_corner":
			var z := HousePlan.zone(pl, str(pk["id"]))
			if not z.is_empty():
				var zp := HousePlan.zone_poly(z)
				_line_poly(_scr(zp), col, w)
				for i in zp.size():
					var cs := to_screen(zp[i])
					var hot := str(pk.get("kind", "")) == "zone_corner" and int(pk.get("corner", -1)) == i
					draw_rect(Rect2(cs - Vector2(4, 4), Vector2(8, 8)), col if hot else Color(col, 0.6), hot, 1.5)
		"stair":
			for poly: PackedVector2Array in HouseDoc.stair_footprint(doc, str(pk["id"])):
				_line_poly(_scr(poly), col, w)


func _draw_draft(pl: Dictionary) -> void:
	# The snap marker.
	if not _snap.is_empty() and (tool != "select" or not _drag.is_empty()):
		var sp := to_screen(_snap["p"])
		match str(_snap["kind"]):
			"node":
				draw_arc(sp, 8.0, 0.0, TAU, 20, COL_OK, 2.0, true)
			"wall":
				draw_line(sp + Vector2(-6, 0), sp + Vector2(6, 0), COL_OK, 2.0)
				draw_line(sp + Vector2(0, -6), sp + Vector2(0, 6), COL_OK, 2.0)
			"guide":
				var g: Array = _snap.get("guide", [])
				if g.size() == 2:
					_dashed(to_screen(g[0]), to_screen(g[1]), COL_HOVER)
				draw_arc(sp, 5.0, 0.0, TAU, 14, COL_HOVER, 1.5, true)
			"angle":
				draw_arc(sp, 5.0, 0.0, TAU, 14, COL_SEL, 1.5, true)
			_:
				draw_circle(sp, 2.5, Color(1, 1, 1, 0.5))
	match tool:
		"wall":
			if _chain != null and not _snap.is_empty():
				var a := _chain as Vector2
				var b: Vector2 = _snap["p"]
				_draft_wall(a, b)
		"room":
			if _room_a != null and not _snap.is_empty():
				var a2 := _room_a as Vector2
				var b2: Vector2 = _snap["p"]
				_draft_room(a2, b2)
		"door", "window", "opening", "fireplace":
			if not _last_opening.is_empty():
				_draw_opening_ghost()
		"measure":
			if _meas_a != null:
				var pa := _meas_a as Vector2
				var pb: Vector2 = _meas_b if _meas_b != null else (_snap["p"] if not _snap.is_empty() else pa)
				draw_line(to_screen(pa), to_screen(pb), COL_SEL, 2.0, true)
				draw_circle(to_screen(pa), 3.5, COL_SEL)
				draw_circle(to_screen(pb), 3.5, COL_SEL)
				var m := HousePlanEdit.measure(pl, pa, pb, 0.0) if _meas_b == null else {"len": pa.distance_to(pb)}
				_pill((to_screen(pa) + to_screen(pb)) * 0.5 + Vector2(0, -14), HousePlanEdit.format_length(float(m["len"])))
		"zone":
			if _zone_a != null and not _snap.is_empty():
				var za := _zone_a as Vector2
				var zb: Vector2 = _snap["p"]
				var zr := PackedVector2Array([za, Vector2(zb.x, za.y), zb, Vector2(za.x, zb.y)])
				_fill(_scr(zr), Color(COL_HOVER, 0.12))
				_line_poly(_scr(zr), COL_HOVER, 1.5)
				_pill((to_screen(za) + to_screen(zb)) * 0.5, "%s x %s" % [HousePlanEdit.format_length(absf(zb.x - za.x)),
					HousePlanEdit.format_length(absf(zb.y - za.y))])
			elif not _zone_pts.is_empty():
				var pts := _zone_pts.duplicate()
				if not _snap.is_empty():
					pts.append(_snap["p"])
				var sp := _scr(pts)
				for i in range(sp.size() - 1):
					draw_line(sp[i], sp[i + 1], COL_HOVER, 1.5, true)
				if pts.size() >= 3:
					_dashed(sp[sp.size() - 1], sp[0], Color(COL_HOVER, 0.6))
				for q in sp:
					draw_circle(q, 3.0, COL_HOVER)
				draw_arc(sp[0], PICK_PX * 1.4, 0.0, TAU, 18, Color(COL_OK, 0.8), 1.5, true)
		"void", "vault":
			if _void_a != null and not _snap.is_empty():
				var va := _void_a as Vector2
				var vb: Vector2 = _snap["p"]
				var rect := PackedVector2Array([va, Vector2(vb.x, va.y), vb, Vector2(va.x, vb.y)])
				_line_poly(_scr(rect), COL_VAULT if tool == "vault" else COL_VOID, 1.5)
		"stair":
			if not _snap.is_empty() and si <= HouseDoc.count(doc) - 2:
				_draw_stair_ghost(_snap["p"])


func _draft_wall(a: Vector2, b: Vector2) -> void:
	var d := b - a
	if d.length() < 0.01:
		return
	var n := Vector2(-d.y, d.x).normalized() * wall_t * 0.5
	_fill(_scr(PackedVector2Array([a - n, b - n, b + n, a + n])), Color(COL_SEL, 0.35))
	draw_line(to_screen(a), to_screen(b), COL_SEL, 1.5, true)
	var txt := _typed + "|" if _typed != "" else HousePlanEdit.format_length(d.length())
	_pill(to_screen((a + b) * 0.5) - d.normalized().orthogonal() * 16.0, txt, _typed != "")


func _draft_room(a: Vector2, b: Vector2) -> void:
	var rect := PackedVector2Array([a, Vector2(b.x, a.y), b, Vector2(a.x, b.y)])
	_fill(_scr(rect), Color(COL_SEL, 0.12))
	_line_poly(_scr(rect), COL_SEL, 1.5)
	var w := absf(b.x - a.x)
	var h := absf(b.y - a.y)
	var cen := to_screen((a + b) * 0.5)
	if _typed != "":
		_pill(cen, _typed + "|", true)
	else:
		_text(cen + Vector2(0, -8), HousePlanEdit.format_length(w), COL_TEXT, 12, true, true)
		_text(cen + Vector2(0, 8), HousePlanEdit.format_length(h), COL_TEXT, 12, true, true)


func _draw_opening_ghost() -> void:
	ghost_marks = []
	var r := _last_opening
	var col := COL_OK if bool(r["ok"]) else COL_WARN
	if str(r.get("wid", "")) == "" or not (plan()["walls"] as Dictionary).has(str(r["wid"])):
		return
	var pl := plan()
	var wall: Dictionary = pl["walls"][str(r["wid"])]
	var a := HousePlan.pos(pl, str(wall["a"]))
	var d := (HousePlan.pos(pl, str(wall["b"])) - a).normalized()
	var n := Vector2(-d.y, d.x)
	var w := float(r["w"])
	var c := a + d * float(r["at"])
	var t := float(wall["t"])
	var box := PackedVector2Array([c - d * w * 0.5 - n * t * 0.5, c + d * w * 0.5 - n * t * 0.5,
		c + d * w * 0.5 + n * t * 0.5, c - d * w * 0.5 + n * t * 0.5])
	_fill(_scr(box), Color(col, 0.4))
	_line_poly(_scr(box), col, 1.5)
	if bool(r["ok"]):
		if tool == "door":
			# The tool's own style, drawn the way the finished door will be.
			var dopts: Dictionary = (opening_opts.get("door", {}) as Dictionary).duplicate()
			dopts["swing"] = "l"
			ghost_marks = _draw_door(c, d, n, w, dopts, col)
		_pill(to_screen(c) - n * 22.0, HousePlanEdit.format_length(w))


func _draw_stair_ghost(at: Vector2) -> void:
	var o := stair_opts.duplicate(true)
	o["at"] = [at.x, at.y]
	var sol := HouseStair.solve(HouseStair.resolve(o), HouseDoc.level_h(doc, si),
		float(HouseDoc.storey(doc, si + 1).get("joist_m", HousePlan.JOIST_M)))
	for poly: PackedVector2Array in sol["footprint"]:
		_fill(_scr(poly), Color(COL_STAIR, 0.25))
		_line_poly(_scr(poly), COL_STAIR, 1.5)


func _dashed(a: Vector2, b: Vector2, col: Color) -> void:
	var len_s := a.distance_to(b)
	var d := (b - a).normalized()
	var k := 0.0
	while k < len_s:
		draw_line(a + d * k, a + d * minf(k + 5.0, len_s), col, 1.0)
		k += 9.0


func _pill(at: Vector2, text: String, active: bool = false) -> void:
	var fs := 12
	var w := _font_b.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 14.0
	var r := Rect2(at - Vector2(w * 0.5, 10.0), Vector2(w, 20.0))
	draw_rect(r, Color(0.05, 0.06, 0.09, 0.92))
	draw_rect(r, COL_SEL if active else Color(1, 1, 1, 0.25), false, 1.0)
	_text(at, text, COL_TEXT, fs, true, true)


func _draw_scale_bar() -> void:
	var metric := UnitsPref.metric()
	var unit_m := 1.0 if metric else HousePlanEdit.FT_M
	var n := 1.0
	for c in [1.0, 2.0, 5.0, 10.0, 20.0]:
		n = c
		if c * unit_m * zoom >= 60.0:
			break
	var wpx := n * unit_m * zoom
	var base := Vector2(14, size.y - 16)
	draw_line(base, base + Vector2(wpx, 0), COL_TEXT_S, 2.0)
	draw_line(base + Vector2(0, -4), base + Vector2(0, 4), COL_TEXT_S, 2.0)
	draw_line(base + Vector2(wpx, -4), base + Vector2(wpx, 4), COL_TEXT_S, 2.0)
	_text(base + Vector2(wpx + 8, 0), "%d %s" % [int(n), "m" if metric else "ft"], COL_TEXT_S, 11, false)


# --- services (F-043 Phase 7) -------------------------------------------------------

var svc_pick := ""             ## a fixture kind to put down, "circuit", "run" or "" (select)
var svc_sel := ""              ## the selected fixture
var svc_first := ""            ## the first fixture of a run being drawn
var svc_members: Array = []    ## fixtures picked for a circuit
var svc_marks: Array = []      ## [{a: Vector2, b: Vector2, col: Color}] the runs and circuits to draw
var svc_warn: Dictionary = {}  ## fixture id -> true: draw it in the warning colour

const SVC_COLORS := {"power": Color(0.98, 0.78, 0.2), "water": Color(0.35, 0.65, 1.0), "drain": Color(0.62, 0.64, 0.68),
	"hot": Color(0.95, 0.35, 0.28), "gas": Color(0.92, 0.6, 0.18), "air": Color(0.7, 0.9, 0.9), "data": Color(0.35, 0.85, 0.75)}


func set_svc_pick(pick: String) -> void:
	svc_pick = pick
	svc_first = ""
	if pick != "circuit":
		svc_members = []
	queue_redraw()


func _services_press(p: Vector2) -> void:
	if svc_pick == "generator":
		backup_gen_placed.emit(p)
		return
	var svc := HouseBackupParts.of(doc)
	if si == 0 and bool((svc["generator"] as Dictionary).get("placed", false)) \
			and Geometry2D.is_point_in_polygon(p, _grow(HouseBackupParts.gen_poly(svc), 0.15)):
		_gen_drag = {"from": p, "at": HouseBackupParts.gen_pos(svc), "now": HouseBackupParts.gen_pos(svc), "moved": false}
		svc_sel = ""
		queue_redraw()
		return
	var fid := HouseFixtures.pick(doc, si, p, 0.4)
	if fid == "":
		svc_sel = ""
		service_picked.emit("", p)
		_pan_mode = true
		_press_btn = MOUSE_BUTTON_LEFT
		queue_redraw()
		return
	svc_sel = fid
	service_picked.emit(fid, p)
	queue_redraw()


var backup_level := ""          ## the generator's worst issue: "bad" | "warn" | "info" | ""
var _gen_drag: Dictionary = {}


static func _grow(poly: PackedVector2Array, by: float) -> PackedVector2Array:
	var g := Geometry2D.offset_polygon(poly, by)
	return g[0] if not g.is_empty() else poly


func gen_drag_active() -> bool:
	return not _gen_drag.is_empty()


func _gen_motion(p: Vector2) -> void:
	if _gen_drag.is_empty():
		return
	var d: Vector2 = p - (_gen_drag["from"] as Vector2)
	_gen_drag["now"] = (_gen_drag["at"] as Vector2) + Vector2(snappedf(d.x, 0.05), snappedf(d.y, 0.05))
	if d.length() > 0.05:
		_gen_drag["moved"] = true
	queue_redraw()


func _gen_release() -> void:
	if _gen_drag.is_empty():
		return
	var g := _gen_drag
	_gen_drag = {}
	if bool(g["moved"]):
		backup_gen_placed.emit(g["now"])
	queue_redraw()


## The pad, the generator and its cord (F-061 P3a), on the ground storey.
func _draw_backup() -> void:
	if si != 0:
		return
	var svc := HouseBackupParts.of(doc)
	var g: Dictionary = svc["generator"]
	if not bool(g.get("placed", false)):
		return
	var shown := svc
	if not _gen_drag.is_empty():
		shown = HouseBackupParts.with_generator(svc, _gen_drag["now"], HouseBackupParts.gen_yaw(svc))
	var col := COL_TEXT_S
	match backup_level:
		"bad":
			col = COL_WARN
		"warn":
			col = Color(0.95, 0.72, 0.25)
	if bool((shown["pad"] as Dictionary).get("placed", false)):
		var pp := PackedVector2Array()
		for q in HouseBackupParts.pad_poly(shown):
			pp.append(to_screen(q))
		draw_colored_polygon(pp, Color(0.62, 0.62, 0.6, 0.45))
		pp.append(pp[0])
		draw_polyline(pp, Color(0.75, 0.75, 0.72), 1.0)
	var gp := PackedVector2Array()
	for q in HouseBackupParts.gen_poly(shown):
		gp.append(to_screen(q))
	draw_colored_polygon(gp, Color(col, 0.35))
	gp.append(gp[0])
	draw_polyline(gp, col, 2.0)
	_text(to_screen(HouseBackupParts.gen_pos(shown)) + Vector2(0, 4), "Generator", COL_TEXT, 10, true)
	if str(g.get("mount", "portable")) != "portable":
		return
	var trial := doc
	if not _gen_drag.is_empty():
		trial = doc.duplicate()
		trial[HouseBackupParts.KEY] = shown
	var cd := HouseBackupParts.cord(trial)
	if not bool(cd.get("ok", false)):
		return
	var line := PackedVector2Array()
	for v: Vector3 in cd["points"]:
		line.append(to_screen(Vector2(v.x, v.z)))
	draw_polyline(line, COL_WARN if not bool(cd["reaches"]) else Color(0.95, 0.66, 0.2), 1.5)
	if not bool(cd["reaches"]):
		_text(to_screen(((cd["from"] as Vector2) + (cd["to"] as Vector2)) * 0.5) + Vector2(0, -6),
			"cord too short", COL_WARN, 10, true)


func _draw_services() -> void:
	_draw_backup()
	if tool != "services":
		return
	for m: Dictionary in svc_marks:
		draw_line(to_screen(m["a"]), to_screen(m["b"]), Color(m["col"], (m["col"] as Color).a * 0.8), 2.0)
	for fx_v: Variant in HouseFixtures.list(doc, si):
		var fx: Dictionary = fx_v
		var fid := str(fx["id"])
		var c := to_screen(HouseFixtures.plan_point(doc, si, fx))
		var kd: Dictionary = HouseFixtures.KINDS[str(fx["kind"])]
		var col: Color = SVC_COLORS.get(str(kd["domain"]), COL_TEXT)
		if bool(svc_warn.get(fid, false)):
			col = COL_WARN
		draw_circle(c, 8.0, Color(col, 0.35))
		draw_arc(c, 8.0, 0.0, TAU, 20, col, 2.0 if fid != svc_sel else 3.0)
		_text(c + Vector2(0, 3), str(kd["label"]).substr(0, 1), COL_TEXT, 10, true)
		if fid == svc_sel:
			draw_arc(c, 12.0, 0.0, TAU, 24, COL_SEL, 2.0)
		if svc_members.has(fid) or fid == svc_first:
			draw_arc(c, 12.0, 0.0, TAU, 24, COL_OK, 2.0)


# --- furnish ---------------------------------------------------------------------------

func furn_item(uid: String) -> Dictionary:
	for it: Dictionary in furn_items:
		if str(it["uid"]) == uid:
			return it
	return {}


func select_furn(uid: String) -> void:
	furn_sel = uid
	furnish_selected.emit(uid)
	queue_redraw()


## Turns the selected piece a quarter turn.
func furnish_turn(deg: float) -> void:
	if furn_sel != "":
		var it := furn_item(furn_sel)
		if not it.is_empty():
			furnish_move.emit(furn_sel, it["centre"], wrapf(float(it["yaw"]) + deg, -180.0, 180.0))
	queue_redraw()


func _furn_at(p: Vector2) -> Dictionary:
	var best := {}
	var best_a := INF
	for it: Dictionary in furn_items:
		if int(it["storey"]) != si:
			continue
		var poly := HouseRooms.item_poly(it["centre"], it["size"], float(it["yaw"]))
		if Geometry2D.is_point_in_polygon(p, poly):
			var a := (it["size"] as Vector2).x * (it["size"] as Vector2).y
			if a < best_a:
				best_a = a
				best = it
	return best


func _furnish_press(p: Vector2) -> void:
	var hd := _plan_handle_at(_press_s) if _press_s != Vector2.INF else {}
	if not hd.is_empty() and str((hd["h"] as Dictionary)["kind"]) == "furn":
		_furn_drag = {"uid": furn_sel, "from": p, "resize": hd["h"], "out": hd["out"], "started": false}
		return
	var it := _furn_at(p)
	if it.is_empty():
		select_furn("")
		_pan_mode = true
		_press_btn = MOUSE_BUTTON_LEFT
		return
	select_furn(str(it["uid"]))
	_furn_drag = {"uid": str(it["uid"]), "from": p, "centre": it["centre"], "started": false}


func _furnish_motion(mm: InputEventMouseMotion, p: Vector2, left: bool) -> void:
	if not _furn_drag.is_empty() and left:
		if not bool(_furn_drag["started"]):
			if mm.position.distance_to(_press_s) < CLICK_PX:
				return
			_furn_drag["started"] = true
		var it := furn_item(str(_furn_drag["uid"]))
		if it.is_empty():
			return
		if _furn_drag.has("resize"):
			# a handle: HouseHandles' rule on a copy; the release makes the one edit
			var h: Dictionary = _furn_drag["resize"]
			var cp := it.duplicate(true)
			var dl := p - (_furn_drag["from"] as Vector2)
			var tv: Variant = Vector2(snappedf(dl.x, 0.05), snappedf(dl.y, 0.05))
			if str(h["mode"]) != "plane":
				tv = snappedf(dl.dot(_furn_drag["out"] as Vector2), 0.05)
			var state := {"doc": doc, "items": [cp]}
			HouseHandles.apply(state, h, tv)
			_furn_drag["size"] = cp["size"]
			_furn_drag["now"] = cp["centre"]
			_furn_drag["yaw"] = float(it["yaw"])
			status.emit("%s x %s" % [HousePlanEdit.format_length((cp["size"] as Vector2).x), HousePlanEdit.format_length((cp["size"] as Vector2).y)])
			queue_redraw()
			return
		var c: Vector2 = (_furn_drag["centre"] as Vector2) + (p - (_furn_drag["from"] as Vector2))
		var r := HouseRooms.back_snap(plan(), c, it["size"], float(it["yaw"]), it["back"], HouseRooms.BACK_TOL_M, false) \
			if not mm.alt_pressed else {"centre": c, "yaw_deg": float(it["yaw"])}
		_furn_drag["now"] = r["centre"]
		_furn_drag["yaw"] = float(r["yaw_deg"])
		queue_redraw()
	else:
		_hover = {}


func _furnish_release(_p: Vector2) -> void:
	if _furn_drag.is_empty():
		return
	var d := _furn_drag
	_furn_drag = {}
	if bool(d.get("started", false)) and d.has("resize"):
		if d.has("size"):
			furn_resize.emit(str(d["uid"]), d["size"], d["now"], -1.0)
	elif bool(d.get("started", false)) and d.has("now"):
		furnish_move.emit(str(d["uid"]), d["now"], float(d["yaw"]))
	queue_redraw()


func _draw_furniture() -> void:
	for it: Dictionary in furn_items:
		if int(it["storey"]) != si:
			continue
		var uid := str(it["uid"])
		var c: Vector2 = it["centre"]
		var yaw := float(it["yaw"])
		if not _furn_drag.is_empty() and str(_furn_drag["uid"]) == uid and _furn_drag.has("now"):
			c = _furn_drag["now"]
			yaw = float(_furn_drag["yaw"])
		var fsz: Vector2 = it["size"]
		if not _furn_drag.is_empty() and str(_furn_drag["uid"]) == uid and _furn_drag.has("size"):
			fsz = _furn_drag["size"]
		_furn_shape(c, fsz, yaw, it["back"], bool(furn_warn.get(uid, false)), uid == furn_sel,
			str(it["label"]), bool(it.get("wall", false)))
	_draw_drop()


## The outline of the card being dragged over the plan.
func _draw_drop() -> void:
	if drop_view.is_empty():
		return
	var pick := str(drop_view["pick"])
	var aimed: Dictionary = drop_view["aim"]
	var v: Dictionary = drop_view["verdict"]
	var good := bool(v["ok"])
	var col := COL_OK if good else COL_WARN
	var anchor: Vector2
	if HouseDrop.is_body(pick):
		var poly := _scr(HouseRooms.item_poly(aimed["centre"], aimed["size"], float(aimed["yaw_deg"])))
		_fill(poly, Color(col, 0.28))
		_line_poly(poly, col, 2.4)
		var b := HouseRooms.rot((aimed["back"] as Vector2).normalized(), float(aimed["yaw_deg"]))
		var ax := HouseRooms.rot(Vector2(1, 0), float(aimed["yaw_deg"]))
		var half := absf((aimed["back"] as Vector2).y) * (aimed["size"] as Vector2).y * 0.5
		var mid: Vector2 = (aimed["centre"] as Vector2) + b * half
		var along := ax * (aimed["size"] as Vector2).x * 0.5
		draw_line(to_screen(mid - along), to_screen(mid + along), col, 3.5)
		anchor = to_screen(aimed["centre"])
	else:
		anchor = to_screen(aimed["centre"])
		draw_circle(anchor, 7.0, Color(col, 0.35))
		draw_arc(anchor, 9.0, 0.0, TAU, 20, col, 2.2)
	var txt := str(v["reason"]) if not good else HouseDrop.label_of(pick)
	var w := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 12.0
	var r := Rect2(anchor + Vector2(14, -26), Vector2(w, 20))
	draw_rect(r, Color(COL_BG, 0.92))
	draw_rect(r, col, false, 1.0)
	_text(r.position + Vector2(6, 14), txt, COL_TEXT, 12, false)


## The handles the 3D view pulls a selected piece of furniture or a deck by, drawn on
## the plan (HouseHandles.plan_marks, the same rules): a square on a side, a ring on a
## corner. A deck's corners are drawn already, so `edges_only` leaves them out.
func _draw_resize_marks(pk: Dictionary, edges_only: bool = false) -> void:
	var spec: Dictionary = outside_spec
	for m: Dictionary in HouseHandles.plan_marks(pk, doc, spec, furn_items):
		if edges_only and bool(m["round"]):
			continue
		var q := to_screen(m["at"])
		if bool(m["round"]):
			draw_circle(q, 5.0, COL_SEL)
			draw_arc(q, 5.0, 0.0, TAU, 16, COL_BG, 1.5, true)
		else:
			var r := Rect2(q - Vector2(4, 4), Vector2(8, 8))
			draw_rect(r, COL_SEL)
			draw_rect(r, COL_BG, false, 1.5)


func _furn_shape(c: Vector2, size: Vector2, yaw: float, back: Vector2, warn: bool, selected: bool,
		label: String, wall_unit: bool, ghost: bool = false) -> void:
	var poly := _scr(HouseRooms.item_poly(c, size, yaw))
	var col := COL_WARN if warn else (COL_SEL if selected else Color(0.55, 0.78, 1.0))
	_fill(poly, Color(col, 0.30 if not ghost else 0.22))
	_line_poly(poly, col, 2.0 if selected else 1.4)
	# The back: a heavy line along the side that leans on a wall.
	var b := HouseRooms.rot(back.normalized(), yaw)
	var ax := HouseRooms.rot(Vector2(1, 0), yaw)
	var half := absf(back.y) * size.y * 0.5
	var mid := c + b * half
	var along := ax * size.x * 0.5
	draw_line(to_screen(mid - along), to_screen(mid + along), col, 3.5 if not wall_unit else 2.0)
	if wall_unit:
		_dashed(to_screen(mid - along), to_screen(mid + along), COL_TEXT)
	if label != "" and zoom >= 22.0:
		_text(to_screen(c), label, COL_TEXT, 11, true, true)


# --- the roof tool (F-057 phase 3) ----------------------------------------------------

var roof_source: Callable = Callable()   ## returns the house's roof pieces (the modal's spec)
var roof_sel := ""                       ## the selected piece
var roof_sub := "edit"                   ## "edit" | "dormer" | "shed" | "clerestory"
const ROOF_SUBS := ["edit", "dormer", "shed", "clerestory"]
var _roof_drag: Dictionary = {}          ## {kind, id, base, start, work, moved}
var _roof_hover: Dictionary = {}
var roof_marks: Array = []               ## what the roof plan drew last (for checks): [{kind, id, at}]

const COL_RIDGE := Color(1.0, 0.8, 0.3)
const COL_HIP := Color(1.0, 0.58, 0.25)
const COL_VALLEY := Color(0.45, 0.72, 1.0)
const COL_ROOF_EDGE := Color(0.7, 0.74, 0.82)
const ROOF_HANDLE_PX := 6.0


func roof_hint() -> String:
	if roof_sub == "dormer":
		return "Click on a roof slope to put a dormer there · Esc goes back to editing"
	if roof_sub == "shed":
		return "Drag a rectangle over the part that needs a lean-to roof (a bay, a porch): it takes the slope of the roof beside it · Esc goes back"
	if roof_sub == "clerestory":
		return "Drag a rectangle on a roof slope: that strip of roof is raised with a band of windows under it · Esc goes back"
	if _roof_list().is_empty():
		return "This house has one ridge over everything · Fit to the wings on the right splits it by wing"
	return "Drag a ridge end, the ridge or an eave line · click a slope to select its piece · Shift: no snapping · Delete removes a piece"


func set_roof_sub(sub: String) -> void:
	roof_sub = sub if ROOF_SUBS.has(sub) else "edit"
	_roof_drag = {}
	status.emit(roof_hint())
	queue_redraw()


func _roof_list() -> Array:
	if roof_source.is_valid():
		var v: Variant = roof_source.call()
		if v is Array:
			return v
	return []


## The pieces a new piece is added to: a house with one plain ridge has no
## pieces of its own yet, so its ridge is taken as the first piece.
var roof_seed: Callable
func _roof_base() -> Array:
	var cur := _roof_list()
	if cur.is_empty() and roof_seed.is_valid():
		var v: Variant = roof_seed.call()
		if v is Array:
			return v
	return cur


func _roof_eaves() -> Dictionary:
	return HouseRoofEdit.eaves_for(doc)


## The pieces on screen: the drag's working copy while one runs.
func _roof_shown() -> Array:
	if not _roof_drag.is_empty() and _roof_drag.has("work"):
		return _roof_drag["work"]
	return _roof_list()


func roof_select(id: String) -> void:
	if roof_sel == id:
		return
	roof_sel = id
	roof_selected.emit(id)
	queue_redraw()


func roof_delete() -> void:
	if roof_sel == "":
		return
	var out := HouseRoofEdit.remove(_roof_list(), roof_sel)
	roof_sel = ""
	roof_selected.emit("")
	roof_commit.emit(out, "", "Piece removed")


func _roof_press(p: Vector2, mods: Dictionary) -> void:
	var pieces := _roof_list()
	if roof_sub == "dormer":
		var r := HouseRoofEdit.add_dormer(pieces, p, {"wall_top": HouseDoc.wall_top_m(doc), "eaves": _roof_eaves()})
		if bool(r["ok"]):
			roof_sub = "edit"
			roof_commit.emit(r["pieces"], str(r["id"]), "Dormer added")
		else:
			status.emit(str(r["error"]))
		return
	if roof_sub == "shed" or roof_sub == "clerestory":
		var sp: Vector2 = p if bool(mods.get("shift", false)) else p.snappedf(0.05)
		_roof_drag = {"kind": "rect", "id": "", "start": sp, "to": sp, "moved": false}
		return
	var pk := HouseRoofEdit.pick(pieces, p, _tol())
	if pk.is_empty():
		roof_select("")
		_pan_mode = true
		_press_btn = MOUSE_BUTTON_LEFT
		return
	roof_select(str(pk["id"]))
	var kind := str(pk["kind"])
	if kind != "piece":
		_roof_drag = {"kind": kind, "id": str(pk["id"]), "base": pieces.duplicate(true), "start": p, "moved": false}


func _roof_motion(p: Vector2, mods: Dictionary, left: bool) -> void:
	if _roof_drag.is_empty() or not left:
		_roof_hover = HouseRoofEdit.pick(_roof_list(), p, _tol()) if roof_sub == "edit" else {}
		return
	if str(_roof_drag["kind"]) == "rect":
		_roof_drag["to"] = p if bool(mods.get("shift", false)) else p.snappedf(0.05)
		_roof_drag["moved"] = (p - (_roof_drag["start"] as Vector2)).length() > 0.02
		queue_redraw()
		return
	var base: Array = _roof_drag["base"]
	var id := str(_roof_drag["id"])
	var pc := HouseRoofEdit.get_piece(base, id)
	if pc.is_empty():
		return
	var nopts := bool(mods.get("shift", false))
	var e := HouseRoofEdit._ends(pc)
	var a: Vector2 = e[0]
	var b: Vector2 = e[1]
	var d := (b - a).normalized() if a.distance_to(b) > 1e-9 else Vector2(1, 0)
	var n := Vector2(-d.y, d.x)
	var start: Vector2 = _roof_drag["start"]
	var work: Array = base
	match str(_roof_drag["kind"]):
		"ridge_a", "ridge_b":
			var which := "a" if str(_roof_drag["kind"]) == "ridge_a" else "b"
			var o := b if which == "a" else a
			var sn := HouseRoofEdit.snap(doc, base, p, {"tol": _tol(), "skip_id": id, "shift": nopts,
				"axis": {"o": o, "d": d}})
			_snap = {"p": sn["p"], "kind": sn["kind"]}
			work = HouseRoofEdit.move_ridge_end(base, id, which, sn["p"], true)
		"ridge":
			var dl := (p - start).dot(n)
			if not nopts:
				dl = snappedf(dl, 0.05)
			work = HouseRoofEdit.move_ridge(base, id, dl)
		"eave_l", "eave_r":
			var sgn := 1.0 if str(_roof_drag["kind"]) == "eave_l" else -1.0
			var de := (p - start).dot(n) * sgn
			if not nopts:
				de = snappedf(de, 0.05)
			work = HouseRoofEdit.move_eave(base, id, "l" if sgn > 0.0 else "r", de)
	_roof_drag["work"] = work
	_roof_drag["moved"] = (p - start).length() > 0.02
	queue_redraw()


func _roof_release(_p: Vector2) -> void:
	if _pan_mode:
		_pan_mode = false
	if _roof_drag.is_empty():
		return
	var d := _roof_drag
	_roof_drag = {}
	_snap = {}
	if str(d.get("kind", "")) == "rect":
		var r0: Vector2 = d["start"]
		var r1: Vector2 = d["to"]
		var rect := Rect2(Vector2(minf(r0.x, r1.x), minf(r0.y, r1.y)), (r1 - r0).abs())
		var kind := roof_sub
		var res := HouseRoofEdit.add_lean(_roof_base(), rect, kind,
			{"wall_top": HouseDoc.wall_top_m(doc), "eaves": _roof_eaves()})
		if bool(res["ok"]):
			roof_sub = "edit"
			roof_commit.emit(res["pieces"], str(res["id"]),
				"Clerestory added" if kind == "clerestory" else "Lean-to roof added")
		else:
			status.emit(str(res["error"]))
		queue_redraw()
		return
	if bool(d.get("moved", false)) and d.has("work"):
		roof_commit.emit(d["work"], str(d["id"]), "Roof edited")
	queue_redraw()


func _draw_roof() -> void:
	roof_marks = []
	draw_rect(Rect2(Vector2.ZERO, size), Color(COL_BG.r, COL_BG.g, COL_BG.b, 0.62))
	var pieces := _roof_shown()
	if pieces.is_empty():
		var msg := "One ridge over the whole house"
		draw_string(_font, Vector2(14, 28), I18n.t(msg), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, COL_TEXT_S)
		return
	var m := RoofPieces.model(RoofPieces.normalize(pieces), _roof_eaves(), 0.0)
	for sg: Dictionary in RoofPieces.crease_segments(m):
		var col := COL_ROOF_EDGE
		var w := 1.5
		match str(sg["kind"]):
			"ridge":
				col = COL_RIDGE
				w = 2.5
			"hip":
				col = COL_HIP
				w = 2.0
			"valley":
				col = COL_VALLEY
				w = 2.0
		var on_sel := roof_sel != "" and str(sg.get("piece", "")) == roof_sel
		if on_sel:
			w += 1.5
		draw_line(to_screen(sg["a"]), to_screen(sg["b"]), col if on_sel or roof_sel == "" else col.darkened(0.35), w, true)
	for pc: Dictionary in RoofPieces.normalize(pieces):
		var id := str(pc["id"])
		var e := HouseRoofEdit._ends(pc)
		var sel := id == roof_sel
		var hot := not _roof_hover.is_empty() and str(_roof_hover.get("id", "")) == id
		var col := COL_SEL if sel else (COL_HOVER if hot else COL_RIDGE.darkened(0.2))
		var a := to_screen(e[0])
		var b := to_screen(e[1])
		draw_circle(a, ROOF_HANDLE_PX, col)
		draw_circle(b, ROOF_HANDLE_PX, col)
		draw_circle(a, ROOF_HANDLE_PX, COL_WALL_EDGE, false, 1.5)
		draw_circle(b, ROOF_HANDLE_PX, COL_WALL_EDGE, false, 1.5)
		var mid := (a + b) * 0.5
		draw_rect(Rect2(mid - Vector2(ROOF_HANDLE_PX, ROOF_HANDLE_PX), Vector2.ONE * ROOF_HANDLE_PX * 2.0), col)
		roof_marks.append({"kind": "ridge_a", "id": id, "at": a})
		roof_marks.append({"kind": "ridge_b", "id": id, "at": b})
		roof_marks.append({"kind": "ridge", "id": id, "at": mid})
		for side in ["l", "r"]:
			var ln := HouseRoofEdit.eave_line(pc, side)
			var ma := to_screen(((ln[0] as Vector2) + (ln[1] as Vector2)) * 0.5)
			var dir := (to_screen(ln[1]) - to_screen(ln[0]))
			dir = dir.normalized() * minf(HouseRoofEdit.BAR_HALF_M * zoom, 40.0) if dir.length() > 1.0 else Vector2(10, 0)
			draw_line(ma - dir, ma + dir, col, 4.0, true)
			roof_marks.append({"kind": "eave_" + side, "id": id, "at": ma})
		if sel or zoom >= LABEL_MIN_ZOOM:
			var eaves := _roof_eaves()
			var txt := "%s  %s" % [id, HousePlanEdit.format_length(HouseRoofEdit.ridge_height(pc, eaves) - float(eaves.get(int(pc.get("storey", -1)), eaves[-1])))]
			draw_string(_font, mid + Vector2(10, -10), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, COL_TEXT if sel else COL_TEXT_S)
	if str(_roof_drag.get("kind", "")) == "rect":
		var q0 := to_screen(_roof_drag["start"])
		var q1 := to_screen(_roof_drag["to"])
		var rr := Rect2(Vector2(minf(q0.x, q1.x), minf(q0.y, q1.y)), (q1 - q0).abs())
		draw_rect(rr, Color(COL_SEL.r, COL_SEL.g, COL_SEL.b, 0.18))
		draw_rect(rr, COL_SEL, false, 2.0)
	if not _snap.is_empty() and not _roof_drag.is_empty() and _snap.has("p"):
		var q := to_screen(_snap["p"])
		draw_circle(q, 8.0, COL_OK, false, 2.0)


# --- the Outside tool (F-057 phase 4) --------------------------------------------------
## Decks, porches and pergolas (HouseOutdoor), drawn on the ground storey. The
## doc is edited through HouseOutdoor on a copy that is restored every motion,
## and committed on release: one undo step each.

signal outside_selected(id: String)

var outside_sub := "edit"               ## edit | deck | porch | pergola | garage | stair | rail
var outside_sel := ""                    ## the selected object's id
var outside_sel_stair := ""
var outside_spec: Dictionary = {}        ## the house spec (the floor step); the modal keeps it current
var outside_opts: Dictionary = {}        ## keys the next object starts with (top_m, h_m, board, ...)
var _out_drag: Dictionary = {}

const COL_DECK := Color(0.72, 0.58, 0.40)
const COL_POOL := Color(0.30, 0.66, 0.88)
const COL_PORCH := Color(0.82, 0.55, 0.38)
const COL_PERGOLA := Color(0.55, 0.78, 0.45)
const COL_GARAGE := Color(0.62, 0.66, 0.78)
const COL_GARAGE_DOOR := Color(0.96, 0.96, 0.93)
const COL_RAIL := Color(0.95, 0.95, 0.92)


func outside_hint() -> String:
	match outside_sub:
		"deck", "porch", "pergola":
			return "Drag out the %s (it sticks to the house wall) · Esc goes back to editing" % outside_sub
		"garage":
			return "Click to put a garage down (against a house wall it joins the house) or drag out any size · Esc goes back"
		"pool":
			return "Drag out the pool's water · the ground is dug out and levelled round it · Esc goes back to editing"
		"stair":
			return "Click an edge of a deck or porch to put a stair there"
		"rail":
			return "Click an edge to put a rail on it or take it away"
		"fence":
			return "Click along the line of the fence · double-click or Enter ends it · Backspace takes the last point back"
		"retwall":
			return "Click along the wall · double-click or Enter ends it · the hatched side is the higher ground"
		"gate":
			return "Click a fence where the gate goes"
	return "Click to select · drag a corner, an edge or the whole thing · Delete removes it"


func set_outside_sub(sub: String) -> void:
	outside_sub = sub if ["edit", "deck", "porch", "pergola", "garage", "pool", "stair", "rail", "fence", "retwall", "gate"].has(sub) else "edit"
	cancel_draft()
	status.emit(outside_hint())
	queue_redraw()


func _out_fs() -> float:
	return HouseOutdoor.floor_step(outside_spec) if not outside_spec.is_empty() else 0.35


func _out_snap(p: Vector2, mods: Dictionary) -> Vector2:
	return HousePlanEdit.snap(plan(), p, null, _snap_opts(mods, {"grid": 0.1}))["p"]


func select_outside(id: String, sid: String = "") -> void:
	outside_sel = id
	outside_sel_stair = sid
	outside_selected.emit(id)
	queue_redraw()


## The nearest edge of any object within reach of p that is off the house: {id, i, at}.
func _out_edge_at(p: Vector2) -> Dictionary:
	var best := {}
	var bd := _tol() * 1.5
	for o: Dictionary in HouseOutdoor.list(doc):
		var poly := HouseOutdoor.poly_of(o)
		for i in poly.size():
			if HouseOutdoor.touches_house(doc, o, i):
				continue
			var f := HouseOutdoor.edge_frame(o, i)
			var c := Geometry2D.get_closest_point_to_segment(p, f["p0"], f["p1"])
			var d := p.distance_to(c)
			if d < bd:
				bd = d
				best = {"id": str(o["id"]), "i": i, "at": ((c - (f["p0"] as Vector2)).dot(f["dir"] as Vector2))}
	return best


## -1 / +1 when `p` is on the start / end width handle of the selected stair, else 0.
func _stair_w_at(p: Vector2) -> float:
	var o := HouseOutdoor.find(doc, outside_sel)
	var st := HouseOutdoor.find_stair(o, outside_sel_stair)
	if st.is_empty():
		return 0.0
	var f := HouseOutdoor.edge_frame(o, int(st["edge"]))
	if f.is_empty():
		return 0.0
	var gap := HouseOutdoor.stair_gap(st)
	for k in [-1.0, 1.0]:
		var q: Vector2 = (f["p0"] as Vector2) + (f["dir"] as Vector2) * float(gap[0] if k < 0.0 else gap[1])
		if p.distance_to(q) <= _tol() * 1.2:
			return k
	return 0.0


## What is under `p` among the objects level with the storey on screen.
func _out_pick_here(p: Vector2) -> Dictionary:
	var pk := HouseOutdoor.pick(doc, p, _tol(), outside_spec)
	if pk.is_empty():
		return pk
	var o := HouseOutdoor.find(doc, str(pk.get("id", "")))
	if not o.is_empty() and HouseOutdoor.level_of(doc, o) != si:
		return {}
	return pk


func _out_press(p: Vector2, mods: Dictionary) -> void:
	if si != 0 and not outside_sub in ["deck", "porch", "stair", "rail"]:
		status.emit("That stands on the ground: go to the ground storey")
		return
	match outside_sub:
		"deck", "porch", "pergola", "garage", "pool":
			var s := _out_snap(p, mods)
			_out_drag = {"mode": "draw", "a": s, "b": s, "moved": false}
		"stair":
			var e := _out_edge_at(p)
			if e.is_empty():
				status.emit("Click an edge of a deck or porch that is away from the house")
				return
			_begin_edit()
			var sid := HouseOutdoor.add_stair(doc, str(e["id"]), int(e["i"]), snappedf(float(e["at"]), 0.05))
			_end_edit()
			if sid == "":
				status.emit("There is no room for a stair there")
				return
			select_outside(str(e["id"]), sid)
			_done()
		"rail":
			var e2 := _out_edge_at(p)
			if e2.is_empty():
				return
			var o := HouseOutdoor.find(doc, str(e2["id"]))
			if str(o.get("kind", "")) == "pergola":
				status.emit("A pergola has no rail")
				return
			_begin_edit()
			var rails := HouseOutdoor.rails_of(doc, _out_fs(), o)
			rails[int(e2["i"])] = not bool(rails[int(e2["i"])])
			o["rails"] = rails
			_end_edit()
			select_outside(str(e2["id"]))
			_done()
		_:
			# the width handles of the selected stair come before anything under them
			if outside_sel_stair != "":
				var wk := _stair_w_at(p)
				if wk != 0.0:
					_out_drag = {"mode": "stair_w", "id": outside_sel, "sid": outside_sel_stair, "k": wk,
						"base": doc.duplicate(true), "from": p, "moved": false}
					return
			var pk := _out_pick_here(p)
			if pk.is_empty():
				select_outside("")
				_pan_mode = true
				_press_btn = MOUSE_BUTTON_LEFT
				return
			select_outside(str(pk["id"]), str(pk.get("sid", "")))
			if ["vertex", "edge", "body", "stair"].has(str(pk["part"])):
				_out_drag = {"mode": str(pk["part"]), "id": str(pk["id"]), "i": int(pk.get("i", 0)),
					"sid": str(pk.get("sid", "")), "base": doc.duplicate(true), "from": p, "moved": false}


func _out_motion(p: Vector2, mods: Dictionary, left: bool) -> void:
	if _out_drag.is_empty():
		_hover = _out_pick_here(p) if outside_sub == "edit" else {}
		return
	if str(_out_drag["mode"]) == "draw":
		_out_drag["b"] = _out_snap(p, mods)
		if _mouse.distance_to(_press_s) >= CLICK_PX:
			_out_drag["moved"] = true
		return
	if not left:
		return
	if not bool(_out_drag["moved"]):
		if _mouse.distance_to(_press_s) < CLICK_PX:
			return
		_out_drag["moved"] = true
		_begin_edit()
	_restore(_out_drag["base"])
	var id := str(_out_drag["id"])
	var from: Vector2 = _out_drag["from"]
	match str(_out_drag["mode"]):
		"vertex":
			var to := HouseOutdoor.snap_poly(doc, PackedVector2Array([_out_snap(p, mods)]))[0]
			HouseOutdoor.move_vertex(doc, id, int(_out_drag["i"]), to)
		"edge":
			var f := HouseOutdoor.edge_frame(HouseOutdoor.find(doc, id), int(_out_drag["i"]))
			if not f.is_empty():
				var across := snappedf((p - from).dot(f["out"] as Vector2), 0.05)
				HouseOutdoor.move_edge(doc, id, int(_out_drag["i"]), across)
		"body":
			var dl := p - from
			HouseOutdoor.move(doc, id, Vector2(snappedf(dl.x, 0.05), snappedf(dl.y, 0.05)))
		"stair":
			# slides along its edge, and round a corner onto the next edge the pointer is nearer
			var sid := str(_out_drag.get("sid", ""))
			HouseOutdoor.move_stair_near(doc, id, sid, p)
		"bar_point":
			if HouseBarriers.move_point(doc, id, int(_out_drag["i"]), _out_snap(p, mods)):
				_bar_fit(id, false)
		"bar_line":
			var bl := p - from
			HouseBarriers.move(doc, id, Vector2(snappedf(bl.x, 0.05), snappedf(bl.y, 0.05)))
			_bar_fit(id, false)
		"bar_gate":
			var bo := HouseBarriers.find(doc, id)
			HouseBarriers.set_gate(doc, id, str(_out_drag["sid"]), {"at_m": snappedf(float(HouseBarriers.nearest(HouseBarriers.path_of(bo), p)["s"]), 0.05)})
		"stair_w":
			var sid2 := str(_out_drag["sid"])
			var ob1 := HouseOutdoor.find(_out_drag["base"], id)
			var st1 := HouseOutdoor.find_stair(ob1, sid2)
			var sf1 := HouseOutdoor.edge_frame(ob1, int(st1.get("edge", -1))) if not st1.is_empty() else {}
			if not sf1.is_empty():
				var kk: float = _out_drag["k"]
				var w0 := float(st1["w"])
				var w1 := clampf(w0 + snappedf((p - from).dot((sf1["dir"] as Vector2) * kk), 0.05), HouseOutdoor.STAIR_W_MIN, HouseOutdoor.STAIR_W_MAX)
				HouseOutdoor.set_stair_keys(doc, id, sid2, {"w": w1, "at": float(st1["at"]) + kk * (w1 - w0) * 0.5})
	_rev += 1
	changed.emit()


func _out_release(p: Vector2, mods: Dictionary) -> void:
	if _out_drag.is_empty():
		return
	var d := _out_drag
	_out_drag = {}
	if str(d["mode"]) == "draw":
		var a: Vector2 = d["a"]
		var b := _out_snap(p, mods)
		if outside_sub == "garage":
			_garage_release(a, b, bool(d["moved"]))
			return
		if not bool(d["moved"]) or absf(a.x - b.x) < 0.3 or absf(a.y - b.y) < 0.3:
			status.emit("Drag out a rectangle at least 30 cm each way")
			return
		_begin_edit()
		var poly := HouseOutdoor.snap_poly(doc, HouseOutdoor.rect(a, b), HouseOutdoor.SNAP_M, si)
		var opts := outside_opts.duplicate(true)
		if outside_sub == "pergola":
			opts.erase("top_m")
		if outside_sub == "pool":
			# a pool lies in the ground: its rim a little over it
			opts = {"top_m": -_out_fs() + 0.05}
		if si > 0:
			# an upper deck or balcony: level with this storey's floor
			opts["storey"] = si
			opts["top_m"] = HouseDoc.storey_y(doc, si)
		var id := HouseOutdoor.add(doc, outside_sub, poly, opts)
		_end_edit()
		if id == "":
			edit_cancelled.emit()
			status.emit("That does not fit: too small, or inside the house")
			return
		select_outside(id)
		_done()
		return
	if bool(d["moved"]):
		_end_edit()
		_done()


# --- fences and retaining walls (HouseBarriers): things drawn as a path ---------------

## Callable(Vector2 plan point) -> the ground's height in the plan frame, NAN when
## unknown. Set by the designer for a placed house; fences follow it.
var barrier_ground_fn: Callable = Callable()
var _bar_pts := PackedVector2Array()
const COL_FENCE := Color(0.80, 0.66, 0.46)
const COL_RETWALL := Color(0.72, 0.72, 0.70)
const BAR_STYLE_KEYS := {"fence": ["style", "h_m", "color", "curved"],
	"retwall": ["material", "h_m", "cap_m", "thick_m", "fill_w", "cut_w", "backfill", "curved"]}


func _bar_fit(id: String, place: bool) -> void:
	if barrier_ground_fn.is_valid():
		HouseBarriers.fit_ground(doc, id, barrier_ground_fn, _out_fs(), place)


## A press of the Outside tool that belongs to a fence or a wall. False = not ours.
func _bar_press(p: Vector2, mods: Dictionary, double: bool) -> bool:
	if outside_sub == "fence" or outside_sub == "retwall":
		if si != 0:
			status.emit("That stands on the ground: go to the ground storey")
			return true
		var s := _out_snap(p, mods)
		if not _bar_pts.is_empty() and (double or to_screen(_bar_pts[_bar_pts.size() - 1]).distance_to(_mouse) <= PICK_PX):
			_bar_commit()
			return true
		_bar_pts.append(s)
		queue_redraw()
		return true
	if si != 0:
		return false
	if outside_sub == "gate":
		var pk := HouseBarriers.pick(doc, p, _tol() * 1.5)
		var o := HouseBarriers.find(doc, str(pk.get("id", "")))
		if o.is_empty() or str(o.get("kind", "")) != "fence":
			status.emit("Click a fence where the gate goes")
			return true
		_begin_edit()
		var gid := HouseBarriers.add_gate(doc, str(o["id"]), float(HouseBarriers.nearest(HouseBarriers.path_of(o), p)["s"]))
		_end_edit()
		if gid == "":
			edit_cancelled.emit()
			status.emit("There is no room for a gate there")
			return true
		select_outside(str(o["id"]), gid)
		_done()
		return true
	if outside_sub != "edit":
		return false
	var pk2 := HouseBarriers.pick(doc, p, _tol())
	if pk2.is_empty():
		return false
	var id := str(pk2["id"])
	if double and str(pk2["part"]) != "gate":
		# a double click on the line puts a point there; on a point takes it away
		_begin_edit()
		var ok := HouseBarriers.insert_point(doc, id, p) >= 0 if str(pk2["part"]) == "line" \
			else HouseBarriers.remove_point(doc, id, int(pk2["i"]))
		if ok:
			_bar_fit(id, false)
		_end_edit()
		if not ok:
			edit_cancelled.emit()
		select_outside(id)
		_done()
		return true
	select_outside(id, str(pk2.get("sid", "")))
	_out_drag = {"mode": "bar_" + str(pk2["part"]), "id": id, "i": int(pk2.get("i", 0)),
		"sid": str(pk2.get("sid", "")), "base": doc.duplicate(true), "from": p, "moved": false}
	return true


## Ends the path being clicked out and makes the fence or wall. A new one takes
## the look of the last one of its kind.
func _bar_commit() -> bool:
	var pts := HouseBarriers.tidy(_bar_pts)
	_bar_pts = PackedVector2Array()
	queue_redraw()
	if pts.size() < 2:
		status.emit("Click at least two points")
		return false
	var kind := outside_sub
	var opts := {}
	var arr := HouseBarriers.list(doc)
	for k in range(arr.size() - 1, -1, -1):
		if str((arr[k] as Dictionary).get("kind", "")) == kind:
			for key: String in BAR_STYLE_KEYS[kind]:
				if (arr[k] as Dictionary).has(key):
					opts[key] = (arr[k] as Dictionary)[key]
			break
	_begin_edit()
	var id := HouseBarriers.add(doc, kind, pts, opts)
	if id != "":
		_bar_fit(id, true)
	_end_edit()
	if id == "":
		edit_cancelled.emit()
		status.emit("That is too short")
		return false
	select_outside(id)
	_done()
	return true


func _bar_screen(path: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in path:
		out.append(to_screen(q))
	return out


func _draw_barriers() -> void:
	var fs := _out_fs()
	for o: Dictionary in HouseBarriers.list(doc):
		var path := HouseBarriers.path_of(o)
		if path.size() < 2:
			continue
		var picked := str(o["id"]) == outside_sel
		var sp := _bar_screen(path)
		if str(o["kind"]) == "fence":
			var col := COL_SEL if picked else COL_FENCE
			var parts := HouseBarriers.fence_parts(o, fs)
			for s: Dictionary in parts["spans"]:
				draw_line(to_screen(s["a"]), to_screen(s["b"]), col, 2.0, true)
			for g: Dictionary in parts["gates"]:
				var ga := to_screen(g["a"])
				var gb := to_screen(g["b"])
				var gsel := picked and str(g.get("id", "")) == outside_sel_stair
				draw_dashed_line(ga, gb, COL_SEL if gsel else COL_TEXT, 2.0, 5.0)
				# the leaf swung open, as a door is drawn on a plan
				var sw := (gb - ga).rotated(-PI * 0.28)
				draw_line(ga, ga + sw, COL_SEL if gsel else COL_TEXT, 1.5, true)
				draw_arc(ga, (gb - ga).length(), (gb - ga).angle() - PI * 0.28, (gb - ga).angle(), 10, COL_TEXT_S, 1.0, true)
			if zoom >= 18.0:
				for q: Dictionary in parts["posts"]:
					draw_rect(Rect2(to_screen(q["p"]) - Vector2(2.5, 2.5), Vector2(5, 5)), col)
		else:
			var th := maxf(float(o.get("thick_m", 0.3)) * zoom, 4.0)
			var sg := HouseBarriers.wall_side(o)
			var back := _bar_screen(HouseBarriers.strip(path, sg * 0.1, sg * (0.15 + HouseBarriers.backfill_w(o))))
			if back.size() >= 3 and not Geometry2D.triangulate_polygon(back).is_empty():
				draw_colored_polygon(back, Color(0.40, 0.52, 0.30, 0.22))
			draw_polyline(sp, COL_SEL if picked else COL_RETWALL, th, true)
			draw_polyline(sp, HouseBarrierBuilder.wall_color(o).darkened(0.2), maxf(th - 3.0, 1.0), true)
			# ticks toward the higher ground
			var ln := HouseBarriers.length_of(path)
			var n := clampi(ceili(ln / 0.6), 1, 200)
			for i in range(n + 1):
				var at := HouseBarriers.at_length(path, ln * float(i) / float(n))
				var nrm: Vector2 = HouseBarriers.left_of(at["dir"]) * sg
				draw_line(to_screen(at["p"]), to_screen((at["p"] as Vector2) + nrm * 0.45), COL_SEL if picked else COL_RETWALL, 1.0, true)
		if zoom >= LABEL_MIN_ZOOM:
			var mid := HouseBarriers.at_length(path, HouseBarriers.length_of(path) * 0.5)
			var label := ("Fence  %s" if str(o["kind"]) == "fence" else "Retaining wall  %s") % HousePlanEdit.format_length(HouseBarriers.length_of(path))
			draw_string(_font, to_screen(mid["p"]) + Vector2(8, -8), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, COL_TEXT)
		if picked and tool == "outside":
			for q2 in HouseBarriers.pts_of(o):
				draw_rect(Rect2(to_screen(q2) - Vector2(4, 4), Vector2(8, 8)), COL_SEL)
	if tool == "outside" and not _bar_pts.is_empty():
		var dp := _bar_screen(_bar_pts)
		dp.append(_mouse)
		draw_polyline(dp, COL_SEL, 2.0, true)
		for q3 in _bar_pts:
			draw_rect(Rect2(to_screen(q3) - Vector2(3, 3), Vector2(6, 6)), COL_SEL)
		var last := _bar_pts[_bar_pts.size() - 1]
		draw_string(_font, _mouse + Vector2(14, -10), HousePlanEdit.format_length(last.distance_to(to_plan(_mouse))),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 13, COL_TEXT)


## The size (width, depth) of the garage the tool puts down on a click.
func garage_size() -> Vector2:
	var pre := str(outside_opts.get("garage_preset", "double"))
	if pre == "typed":
		return Vector2(clampf(float(outside_opts.get("garage_w", 4.0)), HouseGarage.MIN_W, HouseGarage.MAX_SIDE),
			clampf(float(outside_opts.get("garage_d", 6.0)), HouseGarage.MIN_D, HouseGarage.MAX_SIDE))
	return HouseGarage.preset_size(pre)


func _garage_opts() -> Dictionary:
	var out: Dictionary = {}
	for k: String in ["roof", "door_style", "door_w", "door_h", "wall_h", "pitch_deg"]:
		if outside_opts.has(k):
			out[k] = outside_opts[k]
	return out


## A click puts the chosen size down (against the nearest house wall when one is in
## reach); a drag draws any rectangle, its door on the side facing away from the house.
func _garage_release(a: Vector2, b: Vector2, moved: bool) -> void:
	_begin_edit()
	var id := ""
	if not moved or absf(a.x - b.x) < 0.3 or absf(a.y - b.y) < 0.3:
		var sz := garage_size()
		id = HouseGarage.add_at(doc, b, sz.x, sz.y, _garage_opts())
	else:
		id = HouseGarage.add_rect(doc, HouseOutdoor.rect(a, b), _garage_opts())
	_end_edit()
	if id == "":
		edit_cancelled.emit()
		status.emit("That does not fit: too small, or inside the house")
		return
	select_outside(id)
	_done()


func outside_delete_selected() -> bool:
	if outside_sel == "":
		return false
	_begin_edit()
	var ok := false
	if HouseBarriers.is_id(outside_sel):
		if outside_sel_stair != "":
			ok = HouseBarriers.remove_gate(doc, outside_sel, outside_sel_stair)
			outside_sel_stair = ""
		else:
			ok = HouseBarriers.remove(doc, outside_sel)
			outside_sel = ""
	elif outside_sel_stair != "":
		ok = HouseOutdoor.remove_stair(doc, outside_sel, outside_sel_stair)
		outside_sel_stair = ""
	else:
		ok = HouseOutdoor.remove(doc, outside_sel)
		outside_sel = ""
	_end_edit()
	if not ok:
		edit_cancelled.emit()
		return false
	outside_selected.emit(outside_sel)
	_done()
	return true


func _out_poly_screen(poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in poly:
		out.append(to_screen(q))
	return out


## The objects on the plan (ground storey) and, with the tool up, the draw ghost.
## The door of a garage drawn as a thick light bar on its door edge (no swing, like a
## sliding door), with a line for each panel joint, and the shared house door as a gap.
func _draw_garage(o: Dictionary, base: Color) -> void:
	var sp := HouseGarage.door_span(o)
	var f := HouseOutdoor.edge_frame(o, 0)
	if f.is_empty():
		return
	var p0: Vector2 = f["p0"]
	var d: Vector2 = f["dir"]
	var a := to_screen(p0 + d * float(sp[0]))
	var b := to_screen(p0 + d * float(sp[1]))
	draw_line(a, b, COL_GARAGE_DOOR, 5.0)
	draw_line(a, b, base.darkened(0.45), 1.5)
	var inn := (f["out"] as Vector2) * -1.0
	for k in range(1, 4):
		var q := p0 + d * lerpf(float(sp[0]), float(sp[1]), float(k) / 4.0)
		draw_line(to_screen(q), to_screen(q + inn * 0.25), COL_GARAGE_DOOR.darkened(0.2), 1.0)


func _draw_outdoor() -> void:
	var fs := _out_fs()
	if si == 0:
		_draw_barriers()
	for o: Dictionary in HouseOutdoor.list(doc):
		# each storey's plan shows the decks level with it
		if HouseOutdoor.level_of(doc, o) != si:
			continue
		var poly := HouseGeo.ccw(HouseOutdoor.poly_of(o))
		if poly.size() < 3:
			continue
		var sp := _out_poly_screen(poly)
		var kind := str(o["kind"])
		var base := COL_PERGOLA if kind == "pergola" else (COL_PORCH if kind == "porch" else (COL_GARAGE if kind == "garage" else COL_DECK))
		if kind == "pool":
			base = COL_POOL
			var ring := HouseOutdoor.pool_ring(o, HouseOutdoor.pool_coping(o) + HouseOutdoor.pool_apron(o))
			if ring.size() >= 3:
				draw_colored_polygon(_out_poly_screen(ring), Color(0.72, 0.71, 0.68, 0.35))
		var picked := str(o["id"]) == outside_sel
		if kind != "pergola":
			draw_colored_polygon(sp, Color(base.r, base.g, base.b, 0.55))
		else:
			draw_colored_polygon(sp, Color(base.r, base.g, base.b, 0.12))
		var closed := sp.duplicate()
		closed.append(sp[0])
		draw_polyline(closed, COL_SEL if picked else base, 2.0 if picked else 1.5, true)
		if kind == "pergola":
			for r: Array in HouseOutdoor.rafters(o):
				draw_line(to_screen(r[0]), to_screen(r[1]), Color(base.r, base.g, base.b, 0.45), 1.0)
		elif kind == "deck" or kind == "porch":
			for r: Array in HouseOutdoor.rail_runs(doc, fs, o):
				draw_line(to_screen(r[0]), to_screen(r[1]), COL_RAIL, 3.0)
		elif kind == "garage":
			_draw_garage(o, base)
		for s: Variant in o.get("stairs", []):
			var sol := HouseOutdoor.stair_solved_fs(doc, fs, str(o["id"]), str((s as Dictionary)["id"]))
			var sel_s := picked and str((s as Dictionary)["id"]) == outside_sel_stair
			for fpoly: PackedVector2Array in sol.get("footprint", []):
				var fp2 := _out_poly_screen(fpoly)
				draw_colored_polygon(fp2, Color(COL_STAIR.r, COL_STAIR.g, COL_STAIR.b, 0.8))
				var cl := fp2.duplicate()
				cl.append(fp2[0])
				draw_polyline(cl, COL_SEL if sel_s else COL_WALL_EDGE, 1.5, true)
		if zoom >= LABEL_MIN_ZOOM:
			var bb := HouseGeo.bounds(poly)
			var label := "%s  %s x %s" % [kind.capitalize(), HousePlanEdit.format_length(bb.size.x), HousePlanEdit.format_length(bb.size.y)]
			draw_string(_font, to_screen(bb.get_center()) - Vector2(40, -4), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, COL_TEXT)
		if picked and tool == "outside":
			for q in sp:
				draw_rect(Rect2(q - Vector2(4, 4), Vector2(8, 8)), COL_SEL)
		if picked:
			var mark_pk := {"kind": "outdoor", "id": outside_sel, "storey": 0}
			if outside_sel_stair != "":
				mark_pk["sid"] = outside_sel_stair
			_draw_resize_marks(mark_pk, true)
	if tool == "outside" and outside_sub == "garage" and _out_drag.is_empty() and Rect2(Vector2.ZERO, size).has_point(_mouse):
		# the garage a click would put down, at the pointer
		var sz := garage_size()
		var pl := HouseGarage.place_poly(doc, to_plan(_mouse), sz.x, sz.y)
		var gp := _out_poly_screen(pl["poly"])
		draw_colored_polygon(gp, Color(COL_GARAGE.r, COL_GARAGE.g, COL_GARAGE.b, 0.3))
		var gl := gp.duplicate()
		gl.append(gp[0])
		draw_polyline(gl, COL_SEL, 1.5, true)
	if tool == "outside" and not _out_drag.is_empty() and str(_out_drag["mode"]) == "draw":
		var r := HouseOutdoor.snap_poly(doc, HouseOutdoor.rect(_out_drag["a"], _out_drag["b"]))
		var gs := _out_poly_screen(r)
		draw_colored_polygon(gs, Color(COL_SEL.r, COL_SEL.g, COL_SEL.b, 0.25))
		var gc := gs.duplicate()
		gc.append(gs[0])
		draw_polyline(gc, COL_SEL, 1.5, true)
		var bb2 := HouseGeo.bounds(r)
		draw_string(_font, _mouse + Vector2(14, -10), "%s x %s" % [HousePlanEdit.format_length(bb2.size.x),
			HousePlanEdit.format_length(bb2.size.y)], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, COL_TEXT)
