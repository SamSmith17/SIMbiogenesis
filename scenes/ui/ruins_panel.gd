extends VBoxContainer

## "Ruins" block of Terrain options (F-045): how long ago this world's mapped
## houses were left, how far plants have taken over, and what struck them. It
## is the look of the street only: nothing in the simulation changes, and
## houses the player placed are left alone. All state lives in the loader's
## RuinRuntime; this only reads and asks.

const CUSTOM := "custom"
const DAMAGE := [
	["fire", "Fire", 1.0, "Soot and broken windows; from about half way, burnt roofs."],
	["flood_m", "Flood depth", RuinModel.FLOOD_MAX_M, "How high the water stood against the walls."],
	["quake", "Earthquake", 1.0, "Cracks, then leaning walls and broken roofs."],
	["wind", "Wind", 1.0, "Broken windows and stripped roofs."],
]

var _layer: RuinLayer
var _preset: OptionButton
var _years: HSlider
var _years_lbl: Label
var _plants: HSlider
var _plants_lbl: Label
var _date_on: CheckBox
var _date_row: Control
var _date: SpinBox
var _note: Label
var _dmg := {}        # key -> [HSlider, Label]
var _filling := false
# ---- disasters and marks (phase 6) ----
const PAST_KINDS := [["tornado", "Tornado"], ["quake", "Earthquake"], ["fire", "Fire"], ["flood", "Flood"]]
var _rt: RuinRuntime
var _marks: CheckBox
var _kind: OptionButton
var _strength: HSlider
var _p_year: SpinBox
var _width_row: FormRow
var _heading_row: FormRow
var _radius_row: FormRow
var _level_row: FormRow
var _fields_box: VBoxContainer
var _past_note: Label
var _fields_sig := ""
# ---- consequences (phase 7) ----
var _shelter: CheckBox


func _ready() -> void:
	add_theme_constant_override("separation", UITheme.SPACE_XS)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var fold := Collapsible.make("Ruins", false,
		"How the mapped houses here look after years with nobody in them. Only the look: nothing in the simulation changes, and houses you placed yourself stay as they are.")
	add_child(fold)
	var box: VBoxContainer = fold.body

	var items: Array = []
	for id in RuinModel.preset_ids():
		items.append([id, RuinModel.preset_label(id)])
	items.append([CUSTOM, "Your own"])
	var row := FormRow.option("Condition", items, Callable(), "A starting point. Moving a slider makes it your own.", "ruins_preset")
	_preset = row.control
	_preset.item_selected.connect(_on_preset)
	box.add_child(row)

	# Squared: the first decades get most of the slider.
	_years = _slide(1.0)
	_years_lbl = _value()
	box.add_child(FormRow.make("Years since left", _pair(_years, _years_lbl),
		"How long the houses have stood empty, 0 to %d years." % int(RuinModel.YEARS_MAX), "", "ruins_years_row"))
	_years.name = "ruins_years"
	_years.value_changed.connect(_on_years)

	_plants = _slide(1.0)
	_plants_lbl = _value()
	_plants.name = "ruins_plants"
	box.add_child(FormRow.make("Plant growth", _pair(_plants, _plants_lbl),
		"How far moss and climbers have taken the walls: bare to overgrown.", "", "ruins_plants_row"))
	_plants.value_changed.connect(_on_plants)

	var date := FormRow.check("From a date", "Count the years from", Callable(),
		"The houses age as the timeline moves: scrub back past that year and they are whole again.", "ruins_from_date")
	_date_on = date.control
	_date_on.toggled.connect(_on_date_toggled)
	box.add_child(date)
	_date_row = FormRow.spin("Left in the year", RuinModel.YEAR_MIN, RuinModel.YEAR_MAX, 1.0, "", Callable(), "", "ruins_date")
	_date = (_date_row as FormRow).control
	_date.value_changed.connect(_on_date)
	box.add_child(_date_row)

	var dmg := Collapsible.make("Damage", false, "What struck the place. Marks add to the years.")
	box.add_child(dmg)
	for d: Array in DAMAGE:
		var sl := _slide(1.0)
		sl.name = "ruins_%s" % d[0]
		var lb := _value()
		_dmg[d[0]] = [sl, lb]
		dmg.body.add_child(FormRow.make(d[1], _pair(sl, lb), d[3], "", "ruins_%s_row" % d[0]))
		sl.value_changed.connect(_on_damage.bind(str(d[0]), float(d[2])))

	_build_disasters(box)

	var sh := FormRow.check("Shelter", "Ruined roofs let the rain in", _on_shelter,
		"Off: ruins are only a look. On: a mapped house with more than half its roof gone keeps no rain or snow off the people and sounds inside it. Houses you placed are never affected.", "ruins_shelter")
	_shelter = sh.control
	box.add_child(sh)

	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	box.add_child(_note)
	refresh()


func bind(loader: Node) -> void:
	_layer = null
	_rt = null
	if loader != null and loader.has_method("ruins"):
		_rt = loader.call("ruins") as RuinRuntime
		_layer = _rt.layer
		if not _layer.world_changed.is_connected(refresh):
			_layer.world_changed.connect(refresh)
		if not _layer.fields_changed.is_connected(refresh):
			_layer.fields_changed.connect(refresh)
	refresh()


func _slide(max_v: float) -> HSlider:
	var s := HSlider.new()
	s.max_value = max_v
	s.step = 0.002
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.custom_minimum_size.x = 90.0
	return s


func _value() -> Label:
	var l := Label.new()
	l.custom_minimum_size.x = 62.0
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return l


func _pair(s: HSlider, l: Label) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(s)
	h.add_child(l)
	return h


## Writes the controls from the record. Never writes the record.
func refresh() -> void:
	if _preset == null:
		return
	var w: Dictionary = _layer.world if _layer != null else RuinModel.clean_world({})
	var on := bool(w["on"])
	var dated := str(w["mode"]) == "date"
	_filling = true
	var id := str(w["preset"])
	if not on and not _any_damage(w):
		id = "lived_in"
	elif RuinModel.preset(id).is_empty() or id == "lived_in":
		id = CUSTOM
	FormRow.select_meta(_preset, id)
	var y := float(w["years"]) if on else 0.0
	_years.set_value_no_signal(sqrt(y / RuinModel.YEARS_MAX))
	_years.editable = not dated
	_years_lbl.text = "by date" if dated else (UiText.count(roundi(y), "year") if y >= 0.5 else "none")
	_plants.set_value_no_signal(float(w["verdancy"]))
	_plants_lbl.text = UiText.pct(float(w["verdancy"]))
	_date_on.set_pressed_no_signal(dated)
	_date_row.visible = dated
	_date.set_value_no_signal(float(w["abandoned_y"]))
	for d: Array in DAMAGE:
		var v := float(w[d[0]]) if on else 0.0
		(_dmg[d[0]][0] as HSlider).set_value_no_signal(v / float(d[2]))
		(_dmg[d[0]][1] as Label).text = "none" if v <= 0.0 else \
			(UiText.num(v, "m", 2) if d[0] == "flood_m" else UiText.pct(v))
	var sheltered := _layer != null and _layer.consequence_on("shelter")
	_shelter.set_pressed_no_signal(sheltered)
	_note.text = "Mapped houses only. Houses you placed stay as they are. " + \
		("A roof more than half gone lets the rain in; nothing else in the simulation changes." if sheltered \
		else "Nothing in the simulation changes.")
	_marks.set_pressed_no_signal(bool(w.get("marks", false)))
	_refresh_fields()
	_filling = false


func _any_damage(w: Dictionary) -> bool:
	if not bool(w["on"]):
		return false
	for c: String in RuinModel.CAUSES:
		if float(w[c]) > 0.0:
			return true
	return false


func _write(patch: Dictionary) -> void:
	if _filling or _layer == null:
		return
	_layer.set_world(patch)
	refresh()


func _on_preset(i: int) -> void:
	var id := str(_preset.get_item_metadata(i))
	if id == CUSTOM:
		_write({"preset": ""})
		return
	var p := RuinModel.preset(id)
	if id == "lived_in":
		for c: String in RuinModel.CAUSES:
			p[c] = 0.0
	_write(p)


func _on_years(t: float) -> void:
	var y := t * t * RuinModel.YEARS_MAX
	y = roundf(y) if y >= 10.0 else snappedf(y, 0.1)
	_write({"on": y > 0.0 or _any_damage(_layer.world if _layer != null else {"on": false}), "mode": "years", "years": y, "preset": ""})


func _on_plants(v: float) -> void:
	_write({"verdancy": v, "preset": ""})


func _on_date_toggled(on: bool) -> void:
	_write({"on": true, "mode": "date" if on else "years", "preset": ""})


func _on_date(v: float) -> void:
	_write({"on": true, "mode": "date", "abandoned_y": v, "preset": ""})


func _on_damage(v: float, key: String, top: float) -> void:
	_write({"on": true, key: snappedf(v * top, 0.01), "preset": ""})



# ------------------------------------------------- disasters and marks ----

func _build_disasters(box: VBoxContainer) -> void:
	var fold := Collapsible.make("Disasters", false,
		"Storms, fires and floods can leave their marks on the mapped houses, and you can add a past one.")
	box.add_child(fold)
	var b: VBoxContainer = fold.body
	var mk := FormRow.check("Leave marks", "Disasters leave marks", _on_marks,
		"When the clock passes a storm, tornado, wildfire or flood on this world, the houses it struck keep its marks: stripped roofs, burnt houses, a silt line. Scrub back before it and they are whole.", "ruins_marks")
	_marks = mk.control
	b.add_child(mk)
	var items: Array = []
	for k: Array in PAST_KINDS:
		items.append(k)
	var kr := FormRow.option("Add a past disaster", items, func(_m: Variant) -> void: _show_kind_rows(),
		"What struck the place.", "ruins_past_kind")
	_kind = kr.control
	b.add_child(kr)
	_strength = _slide(1.0)
	_strength.value = 0.6
	_strength.name = "ruins_past_strength"
	b.add_child(FormRow.make("Strength", _strength, "Weak to devastating.", "", "ruins_past_strength"))
	var yr := FormRow.spin("Year", RuinModel.YEAR_MIN, RuinModel.YEAR_MAX, 1.0, "", Callable(),
		"It shows from this year on: scrub back before it and the houses are whole.", "ruins_past_year")
	_p_year = yr.control
	_p_year.value = 2026.0
	b.add_child(yr)
	_width_row = FormRow.spin("Track width", 30.0, 1500.0, 10.0, "m", Callable(), "How wide the damage path is.", "ruins_past_width")
	(_width_row.control as SpinBox).value = 250.0
	b.add_child(_width_row)
	_heading_row = FormRow.spin("Heading", 0.0, 359.0, 1.0, "deg", Callable(), "The way it moved: 0 north, 90 east.", "ruins_past_heading")
	(_heading_row.control as SpinBox).value = 45.0
	b.add_child(_heading_row)
	_radius_row = FormRow.spin("Fire reach", 40.0, 1500.0, 10.0, "m", Callable(), "How far from the point it burnt.", "ruins_past_radius")
	(_radius_row.control as SpinBox).value = 250.0
	b.add_child(_radius_row)
	_level_row = FormRow.spin("Water level", 0.1, RuinModel.FLOOD_MAX_M, 0.1, "m", Callable(), "How deep the water stood at the point.", "ruins_past_level")
	(_level_row.control as SpinBox).value = 1.2
	b.add_child(_level_row)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", UITheme.SPACE_XS)
	var here := Button.new()
	here.text = "Add where I stand"
	here.name = "ruins_past_here"
	UITheme.style_button(here)
	here.pressed.connect(_on_add_past.bind("here"))
	h.add_child(here)
	var mrk := Button.new()
	mrk.text = "Add at the site marker"
	mrk.name = "ruins_past_marker"
	UITheme.style_button(mrk)
	mrk.pressed.connect(_on_add_past.bind("marker"))
	h.add_child(mrk)
	b.add_child(h)
	_past_note = Label.new()
	_past_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_past_note.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_past_note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_past_note.text = "Damage is a rough illustration, not a prediction."
	_past_note.name = "ruins_past_note"
	b.add_child(_past_note)
	_fields_box = VBoxContainer.new()
	_fields_box.name = "ruins_fields"
	b.add_child(_fields_box)
	_show_kind_rows()


func _show_kind_rows() -> void:
	if _kind == null:
		return
	var k := str(_kind.get_item_metadata(_kind.selected))
	_width_row.visible = k == "tornado"
	_heading_row.visible = k == "tornado"
	_radius_row.visible = k == "fire"
	_level_row.visible = k == "flood"


func _on_shelter(on: bool) -> void:
	if _filling or _layer == null:
		return
	_layer.set_consequence("shelter", on)


func _on_marks(on: bool) -> void:
	if _filling or _layer == null:
		return
	_layer.set_world({"marks": on})


## The point to add a disaster at: where the player stands, or the marker.
func _point(where: String) -> Vector2:
	var main: Variant = _rt.get("_main") if _rt != null else null
	if where == "here" and main != null and is_instance_valid(main):
		var pl: Variant = (main as Node).get("player")
		if pl is Node3D and is_instance_valid(pl):
			var p := (pl as Node3D).global_position
			return Vector2(p.x, p.z)
	var ld: Variant = _rt.get("_loader") if _rt != null else null
	return SiteCentre.xz(ld as Node) if ld is Node else Vector2.ZERO


func _on_add_past(where: String) -> void:
	if _rt == null:
		return
	var k := str(_kind.get_item_metadata(_kind.selected))
	add_past(k, _point(where))


## Adds the panel's disaster at a point (the buttons and checks). The id, "" refused.
func add_past(kind: String, at: Vector2) -> String:
	if _rt == null:
		return ""
	var id := _rt.add_past_disaster(kind, at, {"year": _p_year.value, "strength": _strength.value,
		"width_m": (_width_row.control as SpinBox).value, "heading_deg": (_heading_row.control as SpinBox).value,
		"radius_m": (_radius_row.control as SpinBox).value, "level_m": (_level_row.control as SpinBox).value})
	_past_note.text = "Damage is a rough illustration, not a prediction." + \
		("" if not id.is_empty() else "  Not added: there are already %d disasters you added." % RuinDamage.MAX_FIELDS)
	refresh()
	return id


func _refresh_fields() -> void:
	if _fields_box == null:
		return
	var fields: Array = _layer.fields if _layer != null else []
	var sig := str(fields.size())
	for f: Dictionary in fields:
		sig += "|%s|%s" % [f["id"], f["label"]]
	if sig == _fields_sig:
		return
	_fields_sig = sig
	for c in _fields_box.get_children():
		_fields_box.remove_child(c)
		c.queue_free()
	for f: Dictionary in fields:
		var row := HBoxContainer.new()
		var lb := Label.new()
		var lab := str(f.get("label", ""))
		if lab.is_empty():
			lab = "%s, %d" % [str(f["cause"]).capitalize(), int(float(f["at_y"]))]
		lb.text = lab + ("" if bool(f.get("authored", false)) else "  (recorded)")
		lb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lb.clip_text = true
		lb.tooltip_text = lb.text
		lb.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(lb)
		var x := IconButton.make("trash-2", "Remove its marks", _on_remove_field.bind(str(f["id"])))
		x.name = "ruins_field_del_%s" % str(f["id"]).replace(":", "_")
		row.add_child(x)
		_fields_box.add_child(row)


func _on_remove_field(id: String) -> void:
	if _layer != null:
		_layer.remove_field(id)
	refresh()
