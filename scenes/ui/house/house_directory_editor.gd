extends Node

## The panel directory window (F-061 P1): the breakers of a house panel as a two-column
## table, like the label inside a panel door. Odd spaces on the left, even on the right.
## Each space: its breaker's name, amps, 1 or 2 poles, what it feeds and whether it
## must stay on in an outage. A space can hold a tandem (two circuits). Apply writes the
## panel's circuits and `load_center` as ONE undo step of the Home designer.
##
##   HouseDirectoryEditor.open(designer, panel_id)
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


static func open(designer: Control, panel_id: String) -> Node:
	var ed: Node = SELF.new()
	ed.name = "HouseDirectoryEditor"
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
	_frame.closed.connect(queue_free)
	_build()
	var smp := _frame.add_button("Fill with a sample", ModalFrame.SECONDARY, _fill_sample,
		"Puts in a made-up directory of a typical 100 A panel to start from")
	smp.name = "dir_sample"
	_frame.add_button("Cancel", ModalFrame.SECONDARY, _frame.close)
	var ap := _frame.add_button("Apply", ModalFrame.PRIMARY, apply, "Writes the directory into the house (one undo step)")
	ap.name = "dir_apply"
	_frame.open()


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
	head.text = "Odd spaces on the left, even on the right, from the top. A 2-pole breaker takes the space under it too."
	head.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	head.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	_frame.body.add_child(head)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 460)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_frame.body.add_child(scroll)
	_table = GridContainer.new()
	_table.columns = 2
	_table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_table.add_theme_constant_override("h_separation", 18)
	_table.add_theme_constant_override("v_separation", 4)
	scroll.add_child(_table)
	_issues_box = VBoxContainer.new()
	_issues_box.name = "dir_issues"
	_frame.body.add_child(_issues_box)
	_fill_table()


func _fill_table() -> void:
	for c in _table.get_children():
		c.queue_free()
	_focus_order.clear()
	var spaces := int(_box["spaces"])
	var under := {}          # space -> the 2-pole space above it
	for r: Dictionary in _rows:
		if int(r["poles"]) == 2:
			under[int(r["space"]) + 2] = int(r["space"])
	# left column then right column per row: a GridContainer fills row by row.
	for s in range(1, spaces + 1):
		_table.add_child(_space_cell(s, under))
	_refresh_issues()
	_chain_focus()


func _rows_at(s: int) -> Array:
	var out: Array = []
	for r: Dictionary in _rows:
		if int(r["space"]) == s:
			out.append(r)
	return out


func _space_cell(s: int, under: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if under.has(s):
		var l := Label.new()
		l.text = "%d   (2-pole with %d)" % [s, int(under[s])]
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
			box.add_child(_line(s, h, _row_for(s, h)))
	else:
		box.add_child(_line(s, "", _row_for(s, "")))
	return box


func _row_for(s: int, h: String) -> Dictionary:
	for r: Dictionary in _rows:
		if int(r["space"]) == s and str(r["half"]) == h:
			return r
	return {}


func _sfx(s: int, h: String) -> String:
	return "%d" % s if h == "" else "%d_%s" % [s, h]


func _line(s: int, h: String, r: Dictionary) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 6)
	var num := Label.new()
	num.text = ("%d" % s) if h == "" else ("%d%s" % [s, h])
	num.custom_minimum_size = Vector2(32, 0)
	line.add_child(num)
	var nm := LineEdit.new()
	nm.name = "dir_name_%s" % _sfx(s, h)
	nm.placeholder_text = "spare" if float(r.get("amps", 0.0)) > 0.0 else "empty"
	nm.text = str(r.get("name", ""))
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nm.custom_minimum_size = Vector2(150, 0)
	nm.text_changed.connect(func(v: String) -> void: _edit(s, h, {"name": v}))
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
	feeds.custom_minimum_size = Vector2(90, 0)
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
	_frame.close()
