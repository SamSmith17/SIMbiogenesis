class_name HouseFurnDrop
extends RefCounted

## Drag and drop of the Furnish and Services palette cards into the Home Designer (F-057 phase 8).
## The modal owns one. A CARD is a Button: pressed and dragged it carries {"house_furn": pick}; the
## plan canvas and the 3D view's container are the drop targets, and both ask this class where the
## piece would stand (HouseDrop, pure) and draw its outline. A plain click on a card puts the piece
## in a free spot of the room in view (or the selected room).
##
## Nothing is armed and nothing needs Esc: a drag ends where it is released, and a release over
## anything that cannot take the piece places nothing.

const COL_OK := Color(0.3, 0.82, 0.55)
const COL_BAD := Color(0.95, 0.45, 0.35)

var m: Control = null
var yaw := 0.0
var offer: Dictionary = {}          ## a refused drop one click could fix: {pick, centre, yaw, storey, make_type, room_point, say}
var _last: Dictionary = {}          ## the last hover: {where "plan" | "3d", pick, at (plan point | container pos), free}
var _label: Label = null
var dragging := false               ## a card is being dragged and is over a target
var stat_drops := 0                 ## drops that placed something (checks)
var stat_refused := 0               ## drops that placed nothing


func _init(modal: Control) -> void:
	m = modal


func canvas() -> HousePlanCanvas:
	return m.get("_canvas") as HousePlanCanvas


func doc() -> Dictionary:
	return m.get("_doc") as Dictionary


func has_house() -> bool:
	return str(m.get("_prop_id")) != "" and bool(m.get("_has_plan"))


# --- cards ------------------------------------------------------------------------------

## A palette card for `pick` ("module:<id>", "fixture:<id>" or "svc:<kind>"). Press and drag it
## into the plan or the 3D view; a click puts it in a free spot.
func card(id: String, label: String, icon: String, tip: String, pick: String) -> Button:
	var b := Button.new()
	b.name = id
	b.text = label
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	UiIcons.apply(b, icon, "%s. Drag it into the plan or the 3D view, or click for a free spot." % tip)
	UITheme.style_button(b)
	b.focus_mode = Control.FOCUS_NONE
	b.set_meta("house_pick", pick)
	b.pressed.connect(func() -> void:
		if _moved:
			_moved = false
			return
		click_place(pick), CONNECT_DEFERRED)
	# The drag is done here, by hand, from this card's own press / motion / release: Godot's built-in
	# drag and drop does not start from pushed events, and this way a real drag and a checked one are
	# the same code. (The card keeps the mouse until the release, wherever the pointer goes.)
	b.gui_input.connect(func(ev: InputEvent) -> void: _card_input(b, pick, label, ev))
	return b


var _press: Dictionary = {}         ## {pick, label, at (viewport pos of the press)} while a card is held
var _moved := false                 ## the held card became a drag: its release is not a click
var active := false                 ## a manual drag is under way
var _tgt := {"where": "", "at": Vector2.ZERO}


func _card_input(b: Button, pick: String, label: String, ev: InputEvent) -> void:
	var xf := b.get_global_transform_with_canvas()
	if ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := ev as InputEventMouseButton
		if mb.pressed:
			_press = {"pick": pick, "label": label, "at": xf * mb.position}
			_moved = false
		else:
			if active:
				_finish_drag(pick, xf * mb.position, mb.alt_pressed)
			_press = {}
		return
	if ev is InputEventMouseMotion and not _press.is_empty():
		var vp_pt: Vector2 = xf * (ev as InputEventMouseMotion).position
		if not active:
			if vp_pt.distance_to(_press["at"]) < 8.0:
				return
			if begin_drag(b, pick, label) == null:
				_press = {}
				return
			active = true
			_moved = true
		_hover_at(pick, vp_pt, (ev as InputEventMouseMotion).alt_pressed)


## Where a viewport point lands: "plan" with the plan point, "3d" with the container point, or "".
func _target_at(vp_pt: Vector2) -> Dictionary:
	var cv := canvas()
	if cv != null and cv.is_visible_in_tree():
		var lp := cv.get_global_transform_with_canvas().affine_inverse() * vp_pt
		if Rect2(Vector2.ZERO, cv.size).has_point(lp):
			return {"where": "plan", "at": lp}
	var studio := m.call("studio") as StudioViewport
	if studio != null and studio.container != null and studio.container.is_visible_in_tree() and int(m.get("_tab")) == 1:
		var c := studio.container
		var lp3 := c.get_global_transform_with_canvas().affine_inverse() * vp_pt
		if Rect2(Vector2.ZERO, c.size).has_point(lp3):
			return {"where": "3d", "at": lp3}
	return {"where": "", "at": Vector2.ZERO}


func _hover_at(pick: String, vp_pt: Vector2, free: bool) -> void:
	_tgt = _target_at(vp_pt)
	match str(_tgt["where"]):
		"plan":
			_clear_3d()
			hover_plan(pick, canvas().to_plan(_tgt["at"]), free)
			canvas().queue_redraw()
		"3d":
			var cv := canvas()
			if not cv.drop_view.is_empty():
				cv.drop_view = {}
				cv.queue_redraw()
			hover_3d(pick, _tgt["at"], free)
		_:
			clear()
			dragging = true


func _finish_drag(pick: String, vp_pt: Vector2, free: bool) -> void:
	var t := _target_at(vp_pt)
	active = false
	match str(t["where"]):
		"plan":
			drop_plan(pick, canvas().to_plan(t["at"]), free)
		"3d":
			drop_3d(pick, t["at"], free)
		_:
			clear()
	dragging = false


## Esc while a card is held: nothing is placed.
func cancel_drag() -> bool:
	if not active:
		return false
	active = false
	_press = {}
	clear()
	return true


func begin_drag(from: Control, pick: String, label: String) -> Variant:
	if not has_house():
		m.call("_say", "Place the house first. Furniture stands in a placed house.")
		return null
	yaw = 0.0
	offer = {}
	m.call("_hide_drop_offer")
	dragging = true
	m.call("_say", "Drop it in the plan or the 3D view · R or the wheel turns it · Alt skips the wall")
	return {"house_furn": pick}


# --- the plan as a target -----------------------------------------------------------------

## True when a drop here would be taken (it places the piece, or offers to fix the room).
func hover_plan(pick: String, p: Vector2, free: bool) -> bool:
	if not HouseDrop.valid_pick(pick):
		return false
	var st := canvas().si
	var a := HouseDrop.aim(doc(), pick, p, yaw, st, free)
	var v := HouseDrop.verdict(doc(), pick, a, st)
	canvas().drop_view = {"pick": pick, "aim": a, "verdict": v, "storey": st}
	_last = {"where": "plan", "pick": pick, "at": p, "free": free}
	dragging = true
	return bool(v["ok"]) or HouseDrop.fixable(v)


func drop_plan(pick: String, p: Vector2, free: bool) -> void:
	if not HouseDrop.valid_pick(pick):
		return
	var st := canvas().si
	var a := HouseDrop.aim(doc(), pick, p, yaw, st, free)
	var v := HouseDrop.verdict(doc(), pick, a, st)
	clear()
	_commit(pick, a, v, st)


# --- the 3D view as a target --------------------------------------------------------------

func hover_3d(pick: String, pos: Vector2, free: bool) -> bool:
	var ctx := _aim_3d(pick, pos, free)
	if ctx.is_empty():
		_clear_3d()
		return false
	var a: Dictionary = ctx["aim"]
	var v: Dictionary = ctx["verdict"]
	_last = {"where": "3d", "pick": pick, "at": pos, "free": free}
	dragging = true
	_show_3d(pick, a, v, int(ctx["storey"]), pos)
	return bool(v["ok"]) or HouseDrop.fixable(v)


func drop_3d(pick: String, pos: Vector2, free: bool) -> void:
	var ctx := _aim_3d(pick, pos, free)
	clear()
	if ctx.is_empty():
		stat_refused += 1
		return
	_commit(pick, ctx["aim"], ctx["verdict"], int(ctx["storey"]))


## {aim, verdict, storey} for a container position of the 3D view, or {} when the pointer is on
## nothing the piece could stand on.
func _aim_3d(pick: String, pos: Vector2, free: bool) -> Dictionary:
	if not HouseDrop.valid_pick(pick):
		return {}
	var e3: House3DEdit = m.call("edit3d") as House3DEdit
	var studio: StudioViewport = m.call("studio") as StudioViewport
	if e3 == null or studio == null or e3.house_node() == null:
		return {}
	var ray := studio.pick_ray_local(e3.house_node(), pos)
	if ray.is_empty():
		return {}
	var d := doc()
	var storey: int = int(m.call("_pick_shown"))
	var sy := HouseDoc.storey_y(d, storey)
	var p := Vector2.INF
	if HouseDrop.kind_of(pick) == HouseDrop.KIND_SVC and HouseFixtures.mount_of(HouseDrop.id_of(pick)) == "wall":
		var pk := e3.pick_at(pos)
		if pk.has("point") and ["wall", "opening", "fixture", "corner"].has(str(pk.get("kind", ""))):
			var pt: Vector3 = pk["point"]
			p = Vector2(pt.x, pt.z)
	if p.x == INF:
		var hit: Variant = HousePick3D.plane_hit({"normal": Vector3.UP, "point": Vector3(0.0, sy, 0.0)},
			ray["origin"], ray["dir"])
		if hit == null:
			return {}
		p = Vector2((hit as Vector3).x, (hit as Vector3).z)
	var a := HouseDrop.aim(d, pick, p, yaw, storey, free)
	return {"aim": a, "verdict": HouseDrop.verdict(d, pick, a, storey), "storey": storey, "p": p}


func _show_3d(pick: String, a: Dictionary, v: Dictionary, storey: int, pos: Vector2) -> void:
	var e3: House3DEdit = m.call("edit3d") as House3DEdit
	var studio: StudioViewport = m.call("studio") as StudioViewport
	var sy := HouseDoc.storey_y(doc(), storey)
	var good := bool(v["ok"])
	var lines := PackedVector3Array()
	var c: Vector2 = a["centre"]
	if HouseDrop.is_body(pick):
		var poly := HouseRooms.item_poly(c, a["size"], float(a["yaw_deg"]))
		var h := _height_of(pick)
		var y0 := sy + (float(HouseModuleCatalog.row(HouseDrop.id_of(pick)).get("mount_y", 0.0)) if HouseDrop.is_wall_unit(pick) else 0.0) + 0.02
		for i in poly.size():
			var q := poly[i]
			var q2 := poly[(i + 1) % poly.size()]
			lines.append_array([Vector3(q.x, y0, q.y), Vector3(q2.x, y0, q2.y), Vector3(q.x, y0 + h, q.y),
				Vector3(q2.x, y0 + h, q2.y), Vector3(q.x, y0, q.y), Vector3(q.x, y0 + h, q.y)])
		# the back: a heavy line along the side that leans on a wall
		var b := HouseRooms.rot((a["back"] as Vector2).normalized(), float(a["yaw_deg"]))
		var ax := HouseRooms.rot(Vector2(1, 0), float(a["yaw_deg"]))
		var mid := c + b * (absf((a["back"] as Vector2).y) * (a["size"] as Vector2).y * 0.5)
		var half := ax * (a["size"] as Vector2).x * 0.5
		for dy in [0.0, h * 0.5, h]:
			lines.append_array([Vector3(mid.x - half.x, y0 + dy, mid.y - half.y), Vector3(mid.x + half.x, y0 + dy, mid.y + half.y)])
	else:
		var y := sy + 0.05
		if HouseFixtures.mount_of(HouseDrop.id_of(pick)) == "wall":
			y = sy + float((HouseFixtures.KINDS[HouseDrop.id_of(pick)] as Dictionary)["y"])
		var r := 0.12
		lines.append_array([Vector3(c.x - r, y, c.y), Vector3(c.x + r, y, c.y), Vector3(c.x, y - r, c.y),
			Vector3(c.x, y + r, c.y), Vector3(c.x, y, c.y - r), Vector3(c.x, y, c.y + r)])
	e3.show_ghost_lines(lines, COL_OK if good else COL_BAD)
	if studio != null:
		if _label == null or not is_instance_valid(_label):
			_label = Label.new()
			_label.name = "drop_label"
			_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_label.add_theme_font_size_override("font_size", UITheme.FONT_SM)
			_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
			_label.add_theme_constant_override("outline_size", 4)
			studio.container.add_child(_label)
		_label.text = HouseDrop.label_of(pick) if good else str(v["reason"])
		_label.add_theme_color_override("font_color", COL_OK if good else COL_BAD)
		_label.position = pos + Vector2(14, -26)
		_label.visible = true


func _height_of(pick: String) -> float:
	match HouseDrop.kind_of(pick):
		HouseDrop.KIND_FIXTURE:
			return SpaceFixtureCatalog.size_of(HouseDrop.id_of(pick)).z
		HouseDrop.KIND_MODULE:
			return HouseModuleCatalog.height_of(HouseDrop.id_of(pick))
	return 0.3


func _clear_3d() -> void:
	var e3: House3DEdit = m.call("edit3d") as House3DEdit
	if e3 != null:
		e3.show_ghost_lines(PackedVector3Array())
	if _label != null and is_instance_valid(_label):
		_label.visible = false


## Takes every outline away (a drag ended, left the view or was dropped).
func clear() -> void:
	dragging = false
	_last = {}
	var cv := canvas()
	if cv != null and not cv.drop_view.is_empty():
		cv.drop_view = {}
		cv.queue_redraw()
	_clear_3d()


## Called every frame by the modal: an outline outliving its drag (a drag cancelled with Esc, one
## released off the view) is taken away.
func tick() -> void:
	if (dragging or not _last.is_empty()) and not active and not m.get_viewport().gui_is_dragging():
		clear()


## R or the wheel while a card is held.
func turn(deg: float) -> void:
	yaw = wrapf(yaw + deg, -180.0, 180.0)
	if _last.is_empty():
		return
	var l := _last
	if str(l["where"]) == "plan":
		hover_plan(str(l["pick"]), l["at"], bool(l["free"]))
		canvas().queue_redraw()
	else:
		hover_3d(str(l["pick"]), l["at"], bool(l["free"]))


# --- placing ---------------------------------------------------------------------------------

func _commit(pick: String, a: Dictionary, v: Dictionary, storey: int) -> void:
	if bool(v["ok"]):
		stat_drops += 1
		offer = {}
		m.call("_hide_drop_offer")
		if storey != canvas().si:
			m.call("set_storey", storey)
		if HouseDrop.kind_of(pick) == HouseDrop.KIND_SVC:
			(m.get("_svc") as RefCounted).call("on_place", HouseDrop.id_of(pick), a["centre"])
		else:
			m.call("_on_furnish_place", pick, a["centre"], float(a["yaw_deg"]), storey)
		return
	stat_refused += 1
	if HouseDrop.fixable(v):
		offer = {"pick": pick, "centre": a["centre"], "yaw": float(a["yaw_deg"]), "storey": storey,
			"make_type": str(v["make_type"]), "room_point": v["room_point"], "say": str(v["reason"])}
		m.call("_say", str(v["reason"]))
		m.call("_show_drop_offer", "Make this room a %s" % str(v["make_label"]), offer)
		return
	m.call("_say", str(v["reason"]))


## "Make this room a kitchen": names the room, then puts the piece down. ONE undo step.
func accept_offer() -> bool:
	if offer.is_empty():
		return false
	var o := offer
	offer = {}
	m.call("_hide_drop_offer")
	m.call("_push_undo")
	var plan := HouseDoc.storey(doc(), int(o["storey"]))
	if not HouseDrop.make_room_type(plan, o["room_point"], str(o["make_type"])):
		m.call("_pop_undo")
		m.call("_say", "That room could not be renamed")
		return false
	m.call("_after_edit")
	m.call("_on_furnish_place", str(o["pick"]), o["centre"], float(o["yaw"]), int(o["storey"]), false)
	return true


## A click on a card: the piece goes in a free spot of the room in view (or the selected room).
func click_place(pick: String) -> void:
	if not HouseDrop.valid_pick(pick):
		return
	if not has_house():
		m.call("_say", "Place the house first. Furniture stands in a placed house.")
		return
	var cv := canvas()
	var tab3d := int(m.get("_tab")) == 1
	var storey: int = int(m.call("_pick_shown")) if tab3d else cv.si
	var near := _view_centre(storey, tab3d)
	var tag := ""
	if str(cv.sel.get("kind", "")) == "room":
		tag = str(cv.sel.get("id", ""))
	var spot := HouseDrop.free_spot(doc(), pick, storey, near, m.call("furniture"), tag)
	if bool(spot.get("ok", false)):
		var a := {"centre": spot["centre"], "yaw_deg": float(spot["yaw_deg"])}
		_commit(pick, a, {"ok": true, "reason": ""}, storey)
		return
	var a2 := {"centre": spot.get("centre", near), "yaw_deg": 0.0}
	_commit(pick, a2, spot, storey)


func _view_centre(storey: int, tab3d: bool) -> Vector2:
	if not tab3d:
		return canvas().to_plan(canvas().size * 0.5)
	var fp := HouseDoc.storey_footprint(doc(), storey)
	if fp.size() < 3:
		return Vector2.ZERO
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q: Vector2 in fp:
		lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
		hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	return (lo + hi) * 0.5
