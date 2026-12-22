extends Node

## The panel directory window (F-061 P1): the house panel drawn as it stands, its
## breakers down the middle, odd spaces' fields on the left and even spaces' on the
## right, each beside its breaker, so a real panel can be copied space by space.
## A click on a drawn breaker puts the cursor in its name.
## Each space: its breaker's name, amps, 1 or 2 poles, what it feeds and whether it
## must stay on in an outage. A space can hold a tandem (two circuits). Apply writes the
## panel's circuits and `load_center` as ONE undo step of the Home designer.
##
##   HouseDirectoryEditor.open(designer, panel_id, {from_world})  (from_world: opened from the
##   card in the house; Apply also applies the house and both windows close)
## Nodes for checks: dir_spaces, dir_main, dir_tandems, dir_make, dir_sample, dir_apply,
## and per space n (and half): dir_name_<n>[_a|_b], dir_amps_<n>..., dir_poles_<n>,
## dir_feeds_<n>..., dir_backup_<n>..., dir_tandem_<n>. Check API: rows(), set_row(n, patch),
## apply(), issues().

const SELF := preload("res://scenes/ui/house/house_directory_editor.gd")
const AMP_ITEMS := [[0.0, "none"], [15.0, "15 A"], [20.0, "20 A"], [30.0, "30 A"], [40.0, "40 A"], [50.0, "50 A"], [60.0, "60 A"]]

var _designer: Control = null
var _panel_id := ""
var _frame: ModalFrame = null
var _rows: Array = []          # HouseDirectory rows
var _box: Dictionary = {}
var _source := "typed"
var _table: GridContainer = null
var _issues_box: VBoxContainer = null
var _issues: Array = []
var _focus_order: Array = []
var _slices: Array = []        # the drawn panel's rows (BoxSlice)
var _from_world := false
var _applied := false

const SLICE_W := 210.0


static func open(designer: Control, panel_id: String, opts: Dictionary = {}) -> Node:
	var ed: Node = SELF.new()
	ed.name = "HouseDirectoryEditor"
	ed.set("_from_world", bool(opts.get("from_world", false)))
	designer.add_child(ed)
	ed.call("_open", designer, panel_id)
	return ed


func _doc() -> Dictionary:
	return _designer.get("_doc") as Dictionary


func _panel() -> Dictionary:
	var pe := HouseFixtures.find(_doc(), _panel_id)
	return pe.get("fx", {}) as Dictionary


func _open(designer: Control, panel_id: String) -> void:
	_designer = designer
	_panel_id = panel_id
	var fx := _panel()
	_rows = HouseDirectory.rows_of(fx)
	_box = HouseDirectory.box_of(fx)
	_source = "typed" if str(_box.get("source", "auto")) == "auto" else str(_box["source"])
	_frame = ModalFrame.create("Panel directory", "What each breaker in the panel feeds, as written inside its door",
		Vector2(1180, 820), "house_panel_directory")
	_frame.content_max_w = 0.0
	add_child(_frame)
	_frame.closed.connect(_on_closed)
	_build()
	var smp := _frame.add_button("Fill with a sample", ModalFrame.SECONDARY, _fill_sample,
		"Puts in a made-up directory of a typical 100 A panel to start from")
	smp.name = "dir_sample"
	_frame.add_button("Cancel", ModalFrame.SECONDARY, _frame.close)
	var ap := _frame.add_button("Apply", ModalFrame.PRIMARY, apply, "Writes the directory into the house (one undo step)")
	ap.name = "dir_apply"
	_frame.open()


func _on_closed() -> void:
	# opened from the card in the house: the designer behind it goes too
	if _from_world and _designer != null and is_instance_valid(_designer) and _designer.has_method("close"):
		_designer.call("close")
	queue_free()


# --- building ---------------------------------------------------------------------------

func _build() -> void:
	for c in _frame.body.get_children():
		c.queue_free()
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	_frame.body.add_child(top)
	var sp := FormRow.spin("Spaces", 4.0, float(LoadCenter.SPACES_MAX), 2.0, "", func(v: float) -> void: _set_box("spaces", int(v)),
		"How many full-size breakers the panel holds", "dir_spaces")
	(sp.control as SpinBox).set_value_no_signal(float(_box["spaces"]))
	top.add_child(sp)
	var mn := FormRow.spin("Main breaker", 30.0, 400.0, 5.0, "A", func(v: float) -> void: _set_box("main_a", v),
		"The big breaker at the top of the panel", "dir_main")
	(mn.control as SpinBox).set_value_no_signal(float(_box["main_a"]))
	top.add_child(mn)
	var tk := FormRow.option("Tandems", [["all", "Any space"], ["none", "None"]], func(v: Variant) -> void: _set_box("tandem_ok", v),
		"Whether the panel takes tandem breakers (two circuits in one space): it says on the label", "dir_tandems")
	FormRow.select_meta(tk.control as OptionButton, "none" if str(_box["tandem_ok"]) == "none" else "all")
	top.add_child(tk)
	var mk := FormRow.text_edit("Make", "Square D Homeline", func(v: String) -> void: _box["make"] = v,
		"What it says on the panel's label", "dir_make")
	(mk.control as LineEdit).text = str(_box["make"])
	top.add_child(mk)
	if _source == "sample":
		var warn := Label.new()
		warn.text = "This is a made-up sample. Type in the real directory from inside the panel door."
		warn.add_theme_color_override("font_color", UITheme.C_WARN)
		_frame.body.add_child(warn)
	var head := Label.new()
	head.text = "The panel as it stands: odd spaces on the left, even on the right, from the top. Click a breaker to name it. A 2-pole breaker takes the space under it too."
	head.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	head.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	_frame.body.add_child(head)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 460)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_frame.body.add_child(scroll)
	_table = GridContainer.new()
	_table.name = "dir_table"
	_table.columns = 3
	_table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_table.add_theme_constant_override("h_separation", 10)
	_table.add_theme_constant_override("v_separation", 0)
	scroll.add_child(_table)
	_issues_box = VBoxContainer.new()
	_issues_box.name = "dir_issues"
	_frame.body.add_child(_issues_box)
	_fill_table()


func _fill_table() -> void:
	for c in _table.get_children():
		_table.remove_child(c)
		c.queue_free()
	_focus_order.clear()
	_slices.clear()
	var spaces := int(_box["spaces"])
	var under := {}          # space -> the 2-pole space above it
	for r: Dictionary in _rows:
		if int(r["poles"]) == 2:
			under[int(r["space"]) + 2] = int(r["space"])
	# the main breaker over the bus
	_table.add_child(Control.new())
	_table.add_child(_slice("head", {}, {}, -1))
	_table.add_child(Control.new())
	# then a row a pair of spaces: odd fields | the panel's row | even fields
	var row := 0
	for s in range(1, spaces + 1, 2):
		_table.add_child(_space_cell(s, under, true))
		_table.add_child(_slice("row", _desc(s, under), _desc(s + 1, under), row))
		_table.add_child(_space_cell(s + 1, under, false) if s + 1 <= spaces else Control.new())
		row += 1
	_table.add_child(Control.new())
	_table.add_child(_slice("foot", {}, {}, -1))
	_table.add_child(Control.new())
	_refresh_issues()
	_chain_focus()


## What a space shows on the drawn panel: {space, state empty | single | tandem | pole2_top |
## pole2_bottom, amps, names: [..], named}.
func _desc(s: int, under: Dictionary) -> Dictionary:
	if s > int(_box["spaces"]):
		return {}
	if under.has(s):
		var top := _row_for(int(under[s]), "")
		return {"space": s, "pick": int(under[s]), "state": "pole2_bottom", "amps": float(top.get("amps", 0.0)), "names": [str(top.get("name", ""))]}
	var here := _rows_at(s)
	if here.is_empty():
		return {"space": s, "pick": s, "state": "empty", "amps": 0.0, "names": []}
	var tandem := false
	for r: Dictionary in here:
		tandem = tandem or str(r["half"]) != ""
	if tandem:
		var names: Array = []
		var amps: Array = []
		for h: String in ["a", "b"]:
			var r := _row_for(s, h)
			names.append(str(r.get("name", "")))
			amps.append(float(r.get("amps", 0.0)))
		return {"space": s, "pick": s, "state": "tandem", "amps": amps, "names": names}
	var r1 := _row_for(s, "")
	var st := "pole2_top" if int(r1.get("poles", 1)) == 2 else ("single" if float(r1.get("amps", 0.0)) > 0.0 else "empty")
	return {"space": s, "pick": s, "state": st, "amps": float(r1.get("amps", 0.0)), "names": [str(r1.get("name", ""))]}


func _slice(kind: String, left: Dictionary, right: Dictionary, row: int) -> Control:
	var sl := BoxSlice.new()
	sl.kind = kind
	sl.left = left
	sl.right = right
	sl.main_a = float(_box.get("main_a", 100.0))
	sl.name = "dir_box_%s" % (kind if row < 0 else str(row))
	sl.custom_minimum_size = Vector2(SLICE_W, 46.0 if kind == "head" else (14.0 if kind == "foot" else 34.0))
	sl.size_flags_vertical = Control.SIZE_FILL
	sl.picked.connect(_pick_space)
	_slices.append(sl)
	return sl


## A drawn breaker was clicked: the cursor goes to its name.
func _pick_space(s: int, half: String) -> void:
	var le := _table.find_child("dir_name_%s" % _sfx(s, half), true, false) as LineEdit
	if le == null:
		le = _table.find_child("dir_name_%s" % _sfx(s, "a"), true, false) as LineEdit
	if le == null:
		le = _table.find_child("dir_name_%d" % s, true, false) as LineEdit
	if le != null:
		le.grab_focus()
		le.select_all()


func _mark_focus(s: int) -> void:
	for sl: BoxSlice in _slices:
		if is_instance_valid(sl):
			sl.focus_space = s
			sl.queue_redraw()


func _rows_at(s: int) -> Array:
	var out: Array = []
	for r: Dictionary in _rows:
		if int(r["space"]) == s:
			out.append(r)
	return out


func _space_cell(s: int, under: Dictionary, left_side: bool = false) -> Control:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 2)
	if under.has(s):
		var l := Label.new()
		l.text = ("(2-pole with %d)   %d" if left_side else "%d   (2-pole with %d)") % ([int(under[s]), s] if left_side else [s, int(under[s])])
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if left_side else HORIZONTAL_ALIGNMENT_LEFT
		l.add_theme_color_override("font_color", UITheme.C_TEXT_M)
		l.custom_minimum_size = Vector2(0, 30)
		box.add_child(l)
		return box
	var here := _rows_at(s)
	var tandem := false
	for r: Dictionary in here:
		tandem = tandem or str(r["half"]) != ""
	if tandem:
		for h: String in ["a", "b"]:
			box.add_child(_line(s, h, _row_for(s, h), left_side))
	else:
		box.add_child(_line(s, "", _row_for(s, ""), left_side))
	return box


func _row_for(s: int, h: String) -> Dictionary:
	for r: Dictionary in _rows:
		if int(r["space"]) == s and str(r["half"]) == h:
			return r
	return {}


func _sfx(s: int, h: String) -> String:
	return "%d" % s if h == "" else "%d_%s" % [s, h]


## One space's fields. On the left side they run outward from the panel: the number by the
## breaker, then the name, size, poles, what it feeds, stays on, tandem.
func _line(s: int, h: String, r: Dictionary, left_side: bool = false) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 4)
	line.custom_minimum_size = Vector2(0, 32)
	var num := Label.new()
	num.text = ("%d" % s) if h == "" else ("%d%s" % [s, h])
	num.custom_minimum_size = Vector2(32, 0)
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if left_side else HORIZONTAL_ALIGNMENT_LEFT
	line.add_child(num)
	var nm := LineEdit.new()
	nm.name = "dir_name_%s" % _sfx(s, h)
	nm.placeholder_text = "spare" if float(r.get("amps", 0.0)) > 0.0 else "empty"
	nm.text = str(r.get("name", ""))
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nm.custom_minimum_size = Vector2(120, 0)
	nm.text_changed.connect(func(v: String) -> void: _edit(s, h, {"name": v}))
	nm.focus_entered.connect(func() -> void: _mark_focus(s))
	line.add_child(nm)
	_focus_order.append(nm)
	var amps := OptionButton.new()
	amps.name = "dir_amps_%s" % _sfx(s, h)
	for i in AMP_ITEMS.size():
		amps.add_item(str((AMP_ITEMS[i] as Array)[1]), i)
		amps.set_item_metadata(i, (AMP_ITEMS[i] as Array)[0])
	FormRow.select_meta(amps, float(r.get("amps", 0.0)) if not r.is_empty() else 0.0)
	amps.item_selected.connect(func(i: int) -> void: _edit(s, h, {"amps": float(amps.get_item_metadata(i))}))
	line.add_child(amps)
	if h == "":
		var poles := OptionButton.new()
		poles.name = "dir_poles_%s" % _sfx(s, h)
		poles.add_item("1-pole", 0)
		poles.set_item_metadata(0, 1)
		poles.add_item("2-pole", 1)
		poles.set_item_metadata(1, 2)
		poles.tooltip_text = "A 2-pole breaker is 240 V and takes this space and the one under it"
		poles.select(1 if int(r.get("poles", 1)) == 2 else 0)
		poles.disabled = s + 2 > int(_box["spaces"])
		poles.item_selected.connect(func(i: int) -> void: _edit(s, h, {"poles": int(poles.get_item_metadata(i))}, true))
		line.add_child(poles)
	var feeds := LineEdit.new()
	feeds.name = "dir_feeds_%s" % _sfx(s, h)
	feeds.placeholder_text = "feeds"
	feeds.tooltip_text = "Rooms or things it feeds (kitchen, furnace): helps the house wire itself onto it"
	feeds.text = str(r.get("feeds", ""))
	feeds.custom_minimum_size = Vector2(72, 0)
	feeds.text_changed.connect(func(v: String) -> void: _edit(s, h, {"feeds": v}))
	line.add_child(feeds)
	var bk := CheckBox.new()
	bk.name = "dir_backup_%s" % _sfx(s, h)
	bk.text = "stays on"
	bk.tooltip_text = "Must stay on in a power cut: on the backup supply"
	bk.button_pressed = bool(r.get("backup", false))
	bk.toggled.connect(func(v: bool) -> void: _edit(s, h, {"backup": v}))
	line.add_child(bk)
	if h != "b":
		var td := CheckBox.new()
		td.name = "dir_tandem_%d" % s
		td.text = "tandem"
		td.tooltip_text = "Two circuits in this one space"
		td.button_pressed = h == "a"
		td.disabled = str(_box["tandem_ok"]) == "none" or int(r.get("poles", 1)) == 2
		td.toggled.connect(func(v: bool) -> void: _set_tandem(s, v))
		line.add_child(td)
	if left_side:
		# mirror the order: the number sits against the panel
		var kids := line.get_children()
		kids.reverse()
		for i in kids.size():
			line.move_child(kids[i], i)
	return line


func _chain_focus() -> void:
	# Tab moves down a column: space 1, 3, 5 ... then 2, 4, 6 ...
	var by_space := {}
	for le: LineEdit in _focus_order:
		var sfx := str(le.name).trim_prefix("dir_name_")
		by_space[sfx] = le
	var keys: Array = by_space.keys()
	keys.sort_custom(func(a: String, b: String) -> bool:
		var sa := int(a.get_slice("_", 0))
		var sb := int(b.get_slice("_", 0))
		if sa % 2 != sb % 2:
			return sa % 2 == 1
		if sa != sb:
			return sa < sb
		return a < b)
	for i in keys.size():
		var le: LineEdit = by_space[keys[i]]
		var nx: LineEdit = by_space[keys[(i + 1) % keys.size()]]
		le.focus_next = le.get_path_to(nx)
		nx.focus_previous = nx.get_path_to(le)


# --- editing ----------------------------------------------------------------------------

func _edit(s: int, h: String, patch: Dictionary, rebuild: bool = false) -> void:
	var r := _row_for(s, h)
	if r.is_empty():
		r = {"space": s, "half": h, "poles": 1, "amps": 0.0, "name": "", "feeds": "", "backup": false,
			"circuit": "", "auto": false, "role": "branch"}
		_rows.append(r)
	r.merge(patch, true)
	if patch.has("name") and str(patch["name"]) != "" and float(r["amps"]) <= 0.0:
		r["amps"] = 15.0                    # a named breaker has a size: shown at once, typing goes on
		var ob: OptionButton = (_table.find_child("dir_amps_%s" % _sfx(s, h), true, false) as OptionButton) if _table != null else null
		if ob != null:
			FormRow.select_meta(ob, 15.0)
	if int(r.get("poles", 1)) == 2:          # a 2-pole breaker: the space under it is its own
		var keep: Array = []
		for o: Dictionary in _rows:
			if not (int(o["space"]) == s + 2) or is_same(o, r):
				keep.append(o)
		_rows = keep
	if _source == "sample":
		_source = "typed"
	if rebuild:
		_fill_table()
	else:
		_refresh_issues()
		_refresh_slices()


func _refresh_slices() -> void:
	var under := {}
	for r: Dictionary in _rows:
		if int(r["poles"]) == 2:
			under[int(r["space"]) + 2] = int(r["space"])
	for sl: BoxSlice in _slices:
		if not is_instance_valid(sl) or sl.kind != "row":
			continue
		if not sl.left.is_empty():
			sl.left = _desc(int(sl.left["space"]), under)
		if not sl.right.is_empty():
			sl.right = _desc(int(sl.right["space"]), under)
		sl.main_a = float(_box.get("main_a", 100.0))
		sl.queue_redraw()


func _set_tandem(s: int, on: bool) -> void:
	var here := _rows_at(s)
	if on:
		var a: Dictionary = here[0] if not here.is_empty() else {}
		if a.is_empty():
			_edit(s, "a", {})
		else:
			a["half"] = "a"
		_edit(s, "b", {}, true)
	else:
		var keep: Array = []
		for r: Dictionary in _rows:
			if int(r["space"]) != s or str(r["half"]) != "b":
				keep.append(r)
		_rows = keep
		for r: Dictionary in _rows:
			if int(r["space"]) == s:
				r["half"] = ""
		_fill_table()


func _set_box(key: String, v: Variant) -> void:
	_box[key] = v
	if key == "spaces" or key == "tandem_ok":
		_fill_table()
	else:
		_refresh_issues()
		for sl: BoxSlice in _slices:
			if is_instance_valid(sl):
				sl.main_a = float(_box.get("main_a", 100.0))
				sl.queue_redraw()


func _fill_sample() -> void:
	var sm := HouseDirectory.sample()
	# keep the circuit ids the panel already has, space by space
	var by_space := {}
	for r: Dictionary in _rows:
		if str(r.get("circuit", "")) != "":
			by_space[_sfx(int(r["space"]), str(r["half"]))] = str(r["circuit"])
	_rows = sm["rows"]
	for r: Dictionary in _rows:
		r["circuit"] = str(by_space.get(_sfx(int(r["space"]), str(r["half"])), ""))
	_box.merge(sm["box"], true)
	_source = "sample"
	_build()


func _refresh_issues() -> void:
	var res := HouseDirectory.apply(_panel(), _rows, _box, _source)
	_issues = res["issues"]
	if _issues_box == null:
		return
	for c in _issues_box.get_children():
		c.queue_free()
	for i: Dictionary in _issues:
		var l := Label.new()
		l.text = str(i["text"])
		l.add_theme_color_override("font_color", UITheme.C_ERROR if str(i["level"]) == "bad" else UITheme.C_WARN)
		_issues_box.add_child(l)


# --- check API --------------------------------------------------------------------------

func rows() -> Array:
	return _rows


func issues() -> Array:
	return _issues


func set_row(s: int, patch: Dictionary, half: String = "") -> void:
	_edit(s, half, patch, true)


func apply() -> void:
	var res := HouseDirectory.apply(_panel(), _rows, _box, _source)
	for i: Dictionary in res["issues"]:
		if str(i["level"]) == "bad":
			_designer.call("_say", str(i["text"]))
			return
	_designer.call("_push_undo")
	HouseDirectory.write(_doc(), _panel_id, res)
	var sp: Variant = _designer.get("_svc")
	if sp != null and sp.has_method("changed"):
		sp.call("changed")
	else:
		_designer.call("_after_edit")
	_designer.call("_say", "Panel directory written: %d circuits" % (res["circuits"] as Array).size())
	if _from_world and _designer.has_method("apply"):
		_designer.call("apply")             # opened from the card: the house takes it at once
	_applied = true
	_frame.close()


func slices() -> Array:
	return _slices


# --- the drawn panel --------------------------------------------------------------------

## One row of the drawn panel: the box's sides, the bus down the middle, the odd space's
## breaker on the left and the even one's on the right. A 2-pole breaker is drawn over its
## two rows with the tie bar between the handles; a tandem as two half-height breakers.
class BoxSlice extends Control:
	signal picked(space: int, half: String)
	var kind := "row"
	var left: Dictionary = {}
	var right: Dictionary = {}
	var main_a := 100.0
	var focus_space := -1
	var _hover := ""          # "l" / "r" / "l_a" ...

	const STEEL := Color(0.62, 0.64, 0.66)
	const TUB := Color(0.30, 0.31, 0.33)
	const BUS := Color(0.72, 0.48, 0.26)
	const BREAKER := Color(0.13, 0.13, 0.14)
	const HANDLE := Color(0.05, 0.05, 0.05)
	const FILLER := Color(0.52, 0.54, 0.56)
	const SIDE := 12.0
	const BUS_W := 14.0
	const BRK_W := 76.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_exited.connect(func() -> void:
			_hover = ""
			queue_redraw())

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var cx := w * 0.5
		var font := get_theme_default_font()
		draw_rect(Rect2(0, 0, w, h), STEEL)
		var top := 8.0 if kind == "head" else 0.0
		var bot := h - 8.0 if kind == "foot" else h
		draw_rect(Rect2(SIDE, top, w - SIDE * 2.0, bot - top), TUB)
		if kind == "head":
			var mr := Rect2(cx - 40.0, top + 4.0, 80.0, h - top - 4.0)
			draw_rect(mr, BREAKER)
			draw_rect(Rect2(cx - 22.0, mr.position.y + 6.0, 44.0, 10.0), HANDLE)
			draw_string(font, Vector2(mr.position.x, mr.end.y - 6.0), "MAIN %d A" % int(main_a), HORIZONTAL_ALIGNMENT_CENTER, mr.size.x, 11, Color(0.86, 0.86, 0.84))
			return
		if kind == "foot":
			return
		draw_rect(Rect2(cx - BUS_W * 0.5, 0, BUS_W, h), BUS)
		_side(left, true, cx, h, font)
		_side(right, false, cx, h, font)

	func _side(d: Dictionary, is_left: bool, cx: float, h: float, font: Font) -> void:
		if d.is_empty():
			return
		var x0 := cx - BUS_W * 0.5 - 2.0 - BRK_W if is_left else cx + BUS_W * 0.5 + 2.0
		var st := str(d.get("state", "empty"))
		var key := "l" if is_left else "r"
		var focused := int(d.get("pick", -1)) == focus_space or int(d.get("space", -1)) == focus_space
		if st == "empty":
			var fr := Rect2(x0, 3.0, BRK_W, h - 6.0)
			draw_rect(fr, FILLER.lightened(0.15) if (_hover == key or focused) else FILLER)
			draw_string(font, Vector2(fr.position.x, fr.get_center().y + 4.0), "empty", HORIZONTAL_ALIGNMENT_CENTER, fr.size.x, 10, Color(0.25, 0.26, 0.28))
			return
		if st == "tandem":
			var names: Array = d.get("names", ["", ""])
			var amps: Array = d.get("amps", [0.0, 0.0])
			for k in 2:
				var hh := (h - 6.0) * 0.5
				var r := Rect2(x0, 3.0 + float(k) * hh, BRK_W, hh - 1.0)
				var hk := key + ("_a" if k == 0 else "_b")
				_breaker(r, is_left, float(amps[k]), str(names[k]), _hover == hk or focused, font, true)
			return
		var r2 := Rect2(x0, 3.0, BRK_W, h - 6.0)
		if st == "pole2_top":
			r2 = Rect2(x0, 3.0, BRK_W, h - 3.0)
		elif st == "pole2_bottom":
			r2 = Rect2(x0, 0.0, BRK_W, h - 3.0)
		var names2: Array = d.get("names", [""])
		_breaker(r2, is_left, float(d.get("amps", 0.0)), str(names2[0]) if st != "pole2_bottom" else "", _hover == key or focused, font, false)
		# the tie bar joining a 2-pole breaker's handles
		var hx := r2.position.x + (r2.size.x - 22.0 if is_left else 4.0)
		if st == "pole2_top":
			draw_rect(Rect2(hx + 7.0, r2.get_center().y, 4.0, size.y - r2.get_center().y), HANDLE)
		elif st == "pole2_bottom":
			draw_rect(Rect2(hx + 7.0, 0.0, 4.0, r2.get_center().y), HANDLE)

	func _breaker(r: Rect2, is_left: bool, amps: float, nm: String, lit: bool, font: Font, small: bool) -> void:
		draw_rect(r, BREAKER.lightened(0.25) if lit else BREAKER)
		if lit:
			draw_rect(r, UITheme.C_AMBER, false, 2.0)
		# the handle at the bus end, the rating on it
		var hw := 18.0
		var hr := Rect2(r.position.x + (r.size.x - hw - 4.0 if is_left else 4.0), r.position.y + 3.0, hw, r.size.y - 6.0)
		draw_rect(hr, HANDLE)
		if amps > 0.0:
			draw_string(font, Vector2(hr.position.x - 2.0, hr.get_center().y + 4.0), "%d" % int(amps), HORIZONTAL_ALIGNMENT_CENTER, hw + 4.0, 9 if small else 10, Color(0.86, 0.86, 0.84))
		# the name, in the room left on the breaker's face
		if nm != "":
			var tx := r.position.x + 3.0 if is_left else hr.end.x + 3.0
			var tw := r.size.x - hw - 10.0
			draw_string(font, Vector2(tx, r.get_center().y + 4.0), nm, HORIZONTAL_ALIGNMENT_LEFT if is_left else HORIZONTAL_ALIGNMENT_LEFT, tw, 9, Color(0.78, 0.79, 0.80))

	func _which(p: Vector2) -> String:
		if kind != "row":
			return ""
		var cx := size.x * 0.5
		var is_left := p.x < cx - BUS_W * 0.5
		var is_right := p.x > cx + BUS_W * 0.5
		if not is_left and not is_right:
			return ""
		var d := left if is_left else right
		if d.is_empty():
			return ""
		var key := "l" if is_left else "r"
		if str(d.get("state", "")) == "tandem":
			key += "_a" if p.y < size.y * 0.5 else "_b"
		return key

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			var k := _which((event as InputEventMouseMotion).position)
			if k != _hover:
				_hover = k
				queue_redraw()
		elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
				and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			var k2 := _which((event as InputEventMouseButton).position)
			if k2 == "":
				return
			var d := left if k2.begins_with("l") else right
			var half := ""
			if k2.ends_with("_a"):
				half = "a"
			elif k2.ends_with("_b"):
				half = "b"
			picked.emit(int(d.get("pick", d.get("space", -1))), half)
			accept_event()
