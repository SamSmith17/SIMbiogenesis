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

	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	box.add_child(_note)
	refresh()


func bind(loader: Node) -> void:
	_layer = null
	if loader != null and loader.has_method("ruins"):
		_layer = (loader.call("ruins") as RuinRuntime).layer
		if not _layer.world_changed.is_connected(refresh):
			_layer.world_changed.connect(refresh)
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
	_note.text = "Mapped houses only. Houses you placed stay as they are, and nothing in the simulation changes."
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
