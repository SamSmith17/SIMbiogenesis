class_name HouseFacadeTool
extends RefCounted

## The facade tools of the House designer's 3D tab (F-057 slice 1), ported from
## the Building Builder: arm a tool (door, window, porch, steps, column, light),
## click a wall in the studio to put it there, click an opening to select it,
## drag it along its wall, edit its fields, delete it, line the wall up.
## It edits `spec["elements"]` of the designer's spec; the designer owns the
## undo stack and the rebuild. On a house with a plan the plan owns doors and
## windows, so only porch, steps, column and light are offered and listed.
##
## `host` is a Dictionary of Callables the designer hands in:
##   spec() -> Dictionary    the live spec (edited in place)
##   view_spec() -> Dictionary   the spec as built (with the plan applied)
##   planned() -> bool
##   record() -> Dictionary  (optional) the street building's centred record;
##                           empty or absent = the record the spec describes
##   studio() -> StudioViewport
##   house() -> Node3D       the house in the studio (the pick frame)
##   begin()                 push an undo step
##   changed()               rebuild the 3D view
##   undo()                  take the last step back (a cancelled drag)
##   say(text)

const PLAN_TOOLS := ["column", "light"]   ## a planned house has porch and steps as plan objects (Outside tool)

var _host: Dictionary = {}
var _armed := ""
var _selected := -1                     ## index into spec["elements"]
var _dragging := false
var _syncing := false
var _last_ms := -100000
var _buttons: Dictionary = {}
var _list: ItemList = null
var _list_map: Array = []               ## list row -> index in elements
var _inspector: VBoxContainer = null
var _delete_btn: Button = null
var _line_btn: Button = null
var _ghost: MeshInstance3D = null


func _init(host: Dictionary) -> void:
	_host = host


# --- ui -------------------------------------------------------------------------

func build_palette(box: Control) -> void:
	box.add_child(SectionHeader.make("On the walls", "plus"))
	for tool: Dictionary in BuildingFeatures.TOOL_PRESETS:
		var id := str(tool.get("id", ""))
		var btn := Button.new()
		btn.name = "wall_tool_%s" % id
		btn.text = str(tool.get("label", id))
		btn.tooltip_text = str(tool.get("tip", ""))
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		UITheme.style_button(btn)
		btn.pressed.connect(arm.bind(id))
		box.add_child(btn)
		_buttons[id] = btn


func build_features(box: Control) -> void:
	box.add_child(SectionHeader.make("Features", "", "doors, windows, porch, lights"))
	_list = ItemList.new()
	_list.name = "feature_list"
	_list.custom_minimum_size = Vector2(0, 72)
	_list.item_selected.connect(_on_list_selected)
	box.add_child(_list)
	_inspector = VBoxContainer.new()
	_inspector.name = "feature_inspector"
	_inspector.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(_inspector)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UITheme.SPACE_XS)
	box.add_child(row)
	_delete_btn = Button.new()
	_delete_btn.name = "feature_delete"
	_delete_btn.text = "Delete"
	_delete_btn.tooltip_text = "Remove the selected feature"
	UITheme.style_button(_delete_btn)
	_delete_btn.pressed.connect(delete_selected, CONNECT_DEFERRED)
	row.add_child(_delete_btn)
	_line_btn = Button.new()
	_line_btn.name = "feature_line_up"
	_line_btn.text = "Line up this wall"
	_line_btn.tooltip_text = "Centre the doors and windows already on the selected wall"
	UITheme.style_button(_line_btn)
	_line_btn.pressed.connect(line_up_wall, CONNECT_DEFERRED)
	row.add_child(_line_btn)


## Which tools show: a planned house keeps doors and windows on the plan.
func refresh_tools() -> void:
	var planned := _is_planned()
	for id: String in _buttons:
		(_buttons[id] as Button).visible = not planned or PLAN_TOOLS.has(id)
	if _armed != "" and planned and not PLAN_TOOLS.has(_armed):
		arm("")


func tool_button(id: String) -> Button:
	return _buttons.get(id) as Button


func armed_tool() -> String:
	return _armed


func selected_index() -> int:
	return _selected


func is_dragging() -> bool:
	return _dragging


func arm(tool_id: String) -> void:
	if _armed == tool_id:
		tool_id = ""
	_armed = tool_id
	for id: String in _buttons:
		(_buttons[id] as Button).set_pressed_no_signal(id == _armed)
	if _armed == "":
		_ghost_show(false)
	var label := str((_buttons[_armed] as Button).text) if _buttons.has(_armed) else ""
	_say(I18n.f("Placing {label}: click a wall in the 3D view. Esc puts it away.", {"label": label.to_lower()}) \
		if _armed != "" else "")


## Esc: ends a drag (taking it back) or puts the tool away. True when it did.
func handle_escape() -> bool:
	if _dragging:
		_dragging = false
		_call("undo")
		return true
	if _armed != "":
		arm("")
		return true
	return false


# --- the spec -------------------------------------------------------------------

func _spec() -> Dictionary:
	return _host["spec"].call() as Dictionary


func _is_planned() -> bool:
	return bool(_host["planned"].call())


func _call(name: String, arg: Variant = null) -> void:
	if _host.has(name):
		if arg == null:
			(_host[name] as Callable).call()
		else:
			(_host[name] as Callable).call(arg)


func _say(t: String) -> void:
	_call("say", t)


func _elements() -> Array:
	var sp := _spec()
	var v: Variant = sp.get("elements", [])
	if not (v is Array):
		v = []
		sp["elements"] = v
	return v


func _allowed(e: Dictionary) -> bool:
	var typ := BuildingFeatures.element_type(e)
	if not _is_planned():
		return true
	return PLAN_TOOLS.has(typ) and not str(e.get("id", "")).begins_with("hx_")


func _params() -> Dictionary:
	var vs: Dictionary = _host["view_spec"].call()
	var rec: Dictionary = {}
	if _host.has("record"):
		rec = _host["record"].call() as Dictionary
	if rec.is_empty():
		rec = BuildingFeatures.record_for(vs)
	return BuildingBuilder.resolve_building_params(rec, vs)


func _begin_quiet() -> void:
	var now := Time.get_ticks_msec()
	if now - _last_ms > 600:
		_call("begin")
	_last_ms = now


# --- editing --------------------------------------------------------------------

func place_feature(tool_id: String, edge: int, u: float) -> bool:
	var tmpl := BuildingFeatures.tool_template(tool_id)
	if tmpl.is_empty():
		return false
	if _is_planned() and not PLAN_TOOLS.has(tool_id):
		_say("Doors and windows are on the floor plan")
		return false
	var params := _params()
	var poly: PackedVector2Array = params["poly"]
	if edge < 0 or edge >= poly.size():
		return false
	var edge_len := poly[edge].distance_to(poly[(edge + 1) % poly.size()])
	var w := float(tmpl.get("w_m", tmpl.get("width_m", 0.9)))
	var uu := BuildingFeatures.clamp_u(u, maxf(w, 0.2), edge_len)
	var elems := _elements()
	var typ := BuildingFeatures.element_type(tmpl)
	if (typ == "door" or typ == "window") and BuildingFeatures.overlaps(elems, edge, uu, w):
		_say("Something is already there")
		return false
	_call("begin")
	tmpl["id"] = BuildingFeatures.fresh_id(elems)
	tmpl["edge"] = edge
	tmpl["u_m"] = uu
	if typ == "door" or typ == "steps":
		tmpl["v_m"] = 0.0
	elems.append(tmpl)
	_spec()["elements"] = elems
	_selected = elems.size() - 1
	_call("changed")
	refresh()
	return true


func select_element(idx: int) -> void:
	_selected = idx
	refresh()


func set_selected_width(w: float) -> void:
	var elems := _elements()
	if _selected < 0 or _selected >= elems.size():
		return
	_call("begin")
	var d: Dictionary = elems[_selected]
	if float(d.get("w_m", 0.0)) <= 0.0 and float(d.get("width_m", 0.0)) > 0.0:
		d["width_m"] = w
	else:
		d["w_m"] = w
	elems[_selected] = d
	_spec()["elements"] = elems
	_call("changed")
	refresh()


func delete_selected() -> void:
	var elems := _elements()
	if _selected < 0 or _selected >= elems.size():
		return
	_call("begin")
	elems.remove_at(_selected)
	_spec()["elements"] = elems
	_selected = -1
	_call("changed")
	refresh()


func line_up_wall() -> void:
	var elems := _elements()
	if elems.is_empty():
		return
	_call("begin")
	var poly: PackedVector2Array = _params()["poly"]
	if _selected >= 0 and _selected < elems.size():
		BuildingBuilder.layout_elements_on_edge(poly, int((elems[_selected] as Dictionary).get("edge", 0)), elems)
	else:
		for i in poly.size():
			BuildingBuilder.layout_elements_on_edge(poly, i, elems)
	_spec()["elements"] = elems
	_call("changed")
	refresh()


# --- list and inspector -----------------------------------------------------------

## Re-reads the elements (after an undo, a preset, a plan edit).
func refresh() -> void:
	var elems := _elements()
	if _selected >= elems.size() or (_selected >= 0 and not _allowed(elems[_selected] as Dictionary)):
		_selected = -1
	refresh_tools()
	_sync_list()
	_rebuild_inspector()


func _sync_list() -> void:
	if _list == null:
		return
	_syncing = true
	_list.clear()
	_list_map.clear()
	var elems := _elements()
	for i in elems.size():
		if not (elems[i] is Dictionary) or not _allowed(elems[i] as Dictionary):
			continue
		var d: Dictionary = elems[i]
		var typ := BuildingFeatures.element_type(d)
		_list.add_item(I18n.f("{typ} — wall {edge}, {u_m} m along", {"typ": typ.capitalize(),
			"edge": "%d" % int(d.get("edge", 0)), "u_m": "%.2f" % float(d.get("u_m", 0.0))}))
		_list_map.append(i)
		if i == _selected:
			_list.select(_list.item_count - 1)
	if _delete_btn != null:
		_delete_btn.disabled = _selected < 0
	_syncing = false


func _on_list_selected(row: int) -> void:
	if _syncing or row < 0 or row >= _list_map.size():
		return
	_selected = int(_list_map[row])
	_rebuild_inspector()
	_call("changed")


func _rebuild_inspector() -> void:
	if _inspector == null:
		return
	_syncing = true
	for c in _inspector.get_children():
		_inspector.remove_child(c)
		c.free()
	var elems := _elements()
	if _selected < 0 or _selected >= elems.size():
		_syncing = false
		return
	var el: Dictionary = elems[_selected]
	var typ := BuildingFeatures.element_type(el)
	var fields: Array = BuildingFeatures.ELEMENT_FIELDS.get(typ, [])
	for field: Dictionary in fields:
		if not BuildingFeatures.field_visible(field, el):
			continue
		var key := str(field.get("key", ""))
		var kind := str(field.get("kind", "float"))
		var label := str(field.get("label", key))
		if kind == "float":
			var r := FormRow.spin(label, float(field.get("min", 0.0)), float(field.get("max", 10.0)),
				float(field.get("step", 0.05)), str(field.get("unit", "")),
				func(v: float) -> void: _write_field(key, v), str(field.get("tip", "")), "feat_%s" % key)
			(r.control as SpinBox).set_value_no_signal(float(el.get(key, field.get("min", 0.0))))
			_inspector.add_child(r)
		elif kind == "bool":
			var r := FormRow.check(label, label, func(on: bool) -> void:
				_call("begin")
				_write_field(key, on), "", "feat_%s" % key)
			(r.control as CheckBox).set_pressed_no_signal(bool(el.get(key, false)))
			_inspector.add_child(r)
		elif kind == "option":
			var choices: Array = field.get("options", [])
			var items: Array = []
			for c: Variant in choices:
				items.append([c, BuildingFeatures.style_label(str(c))])
			var r := FormRow.option(label, items, func(v: Variant) -> void:
				_call("begin")
				_write_field(key, v)
				_rebuild_inspector.call_deferred(), str(field.get("tip", "")), "feat_%s" % key)
			FormRow.select_meta(r.control as OptionButton, el.get(key, ""))
			_inspector.add_child(r)
		elif kind == "color":
			var picker := ColorPickerButton.new()
			var raw: Variant = el.get(key, Color.WHITE)
			picker.color = raw if raw is Color else Color.WHITE
			picker.custom_minimum_size = Vector2(64, 24)
			picker.color_changed.connect(func(c: Color) -> void: _write_field(key, c))
			_inspector.add_child(FormRow.make(label, picker, "", "", "feat_%s" % key))
	_syncing = false


func _write_field(key: String, value: Variant) -> void:
	if _syncing:
		return
	var elems := _elements()
	if _selected < 0 or _selected >= elems.size():
		return
	_begin_quiet()
	var d: Dictionary = elems[_selected]
	d[key] = value
	elems[_selected] = d
	_spec()["elements"] = elems
	_call("changed")


# --- picking and the ghost -------------------------------------------------------

func _studio() -> StudioViewport:
	return _host["studio"].call() as StudioViewport


func _pick_at(pos: Vector2) -> Dictionary:
	var st := _studio()
	var house := _host["house"].call() as Node3D
	if st == null or house == null or not is_instance_valid(house):
		return {"valid": false}
	var ray := st.pick_ray_local(house, pos)
	if ray.is_empty():
		return {"valid": false}
	var params := _params()
	return BuildingBuilder.pick_wall_point(params["poly"], float(params["base_offset_m"]),
		float(params["height_m"]), ray["origin"], ray["dir"])


func _opening_at(edge: int, u: float) -> int:
	var elems := _elements()
	var best := -1
	var best_d := 0.35
	for i in elems.size():
		var d: Dictionary = elems[i]
		var typ := BuildingFeatures.element_type(d)
		if (typ != "door" and typ != "window") or str(d.get("id", "")).begins_with("hx_"):
			continue
		if int(d.get("edge", -1)) != edge:
			continue
		var dist := absf(float(d.get("u_m", 0.0)) - u)
		var reach := float(d.get("w_m", 0.9)) * 0.5 + 0.3
		if dist < reach and dist < best_d + reach:
			best = i
			best_d = dist
	return best


## The studio's click hook: true when it took the event (the view does not orbit).
func on_input(event: InputEvent) -> bool:
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging:
			_drag_to(mm.position)
			return true
		_update_ghost(mm.position)
		return false
	if not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return false
	if not mb.pressed:
		var was := _dragging
		_dragging = false
		_ghost_show(false)
		return was
	var pick := _pick_at(mb.position)
	if not bool(pick.get("valid", false)):
		return false
	var edge := int(pick["edge"])
	var u := float(pick["u_m"])
	var hit := _opening_at(edge, u)
	if hit >= 0 and _armed == "":
		_call("begin")
		_selected = hit
		_dragging = true
		refresh()
		return true
	if _armed != "":
		place_feature(_armed, edge, u)
		return true
	return false


func _drag_to(pos: Vector2) -> void:
	var pick := _pick_at(pos)
	if not bool(pick.get("valid", false)):
		return
	var elems := _elements()
	if _selected < 0 or _selected >= elems.size():
		return
	var d: Dictionary = elems[_selected]
	if int(pick["edge"]) != int(d.get("edge", -1)):
		return
	var poly: PackedVector2Array = _params()["poly"]
	var edge := int(d.get("edge", 0))
	var edge_len := poly[edge].distance_to(poly[(edge + 1) % poly.size()])
	var w := float(d.get("w_m", 0.9))
	d["u_m"] = BuildingFeatures.clamp_u(float(pick["u_m"]), maxf(w, 0.2), edge_len)
	elems[_selected] = d
	_spec()["elements"] = elems
	_call("changed")


func _ensure_ghost() -> void:
	var st := _studio()
	if st == null or st.world == null:
		return
	if _ghost != null and is_instance_valid(_ghost):
		return
	_ghost = MeshInstance3D.new()
	_ghost.name = "FeatureGhost"
	_ghost.set_meta("studio_no_frame", true)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.35, 0.9, 1.0, 0.45)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost.material_override = mat
	_ghost.visible = false
	st.world.add_child(_ghost)


func _ghost_show(on: bool) -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.visible = on


func _update_ghost(pos: Vector2) -> void:
	if _armed == "":
		return
	_ensure_ghost()
	if _ghost == null:
		return
	var pick := _pick_at(pos)
	if not bool(pick.get("valid", false)):
		_ghost_show(false)
		return
	var tmpl := BuildingFeatures.tool_template(_armed)
	if tmpl.is_empty():
		return
	var params := _params()
	var poly: PackedVector2Array = params["poly"]
	var edge := int(pick["edge"])
	var p0: Vector2 = poly[edge]
	var p1: Vector2 = poly[(edge + 1) % poly.size()]
	var edge_len := p0.distance_to(p1)
	if edge_len < 0.05:
		return
	var dir2 := (p1 - p0) / edge_len
	var out := Vector2(dir2.y, -dir2.x)
	var w := float(tmpl.get("w_m", tmpl.get("width_m", 0.9)))
	var h := float(tmpl.get("h_m", 1.2))
	var depth := float(tmpl.get("depth_m", 0.08))
	var u := BuildingFeatures.clamp_u(float(pick["u_m"]), maxf(w, 0.2), edge_len)
	var v := float(tmpl.get("v_m", 0.0))
	var typ := BuildingFeatures.element_type(tmpl)
	if typ == "porch" or typ == "steps":
		h = 0.12
		depth = maxf(depth, 1.2)
		v = 0.2
	var centre := Vector3(p0.x, float(params["base_offset_m"]) + v + h * 0.5, p0.y)
	centre += Vector3(dir2.x, 0, dir2.y) * u + Vector3(out.x, 0, out.y) * (depth * 0.5)
	var mesh := BoxMesh.new()
	mesh.size = Vector3(maxf(w, 0.3), maxf(h, 0.08), maxf(depth, 0.06))
	_ghost.mesh = mesh
	_ghost.position = centre
	_ghost.basis = Basis.looking_at(Vector3(out.x, 0, out.y), Vector3.UP)
	_ghost_show(true)
