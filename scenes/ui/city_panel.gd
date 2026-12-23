extends VBoxContainer

## "Streets and power" block of Terrain options (F-058): what has been downloaded
## of this town's ramps, courts, poles and power lines, and whether the ramps
## join the roads. All state lives in the loader's CityRuntime.

var _rt: CityRuntime
var _on: CheckBox
var _guess := {}   # {CityLayer switch: CheckBox}
var _streets: Label
var _grid: Label
var _refresh_btn: Button
var _open: Button


func _ready() -> void:
	add_theme_constant_override("separation", UITheme.SPACE_XS)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var fold := Collapsible.make("Streets and power", false,
		"Ramps, courts, poles and power lines from OpenStreetMap, on top of the mapped roads.")
	add_child(fold)
	var box: VBoxContainer = fold.body
	var row := FormRow.check("Streets", "Draw streets and ramps", Callable(),
		"Draws this town's mapped streets, level in the ground, with its ramps, poles and street lights. Vehicles already scheduled keep the route they have; trips scheduled after this can use the ramps.",
		"city_streets")
	_on = row.control
	_on.toggled.connect(_on_streets)
	box.add_child(row)
	_guess_row(box, CityLayer.POLES, "Power poles", "Add poles and wires (estimated)", "city_poles",
		"Few towns have their power poles mapped. This adds poles, wires and a line to each house along the streets that would have them, by common spacing rules. Mapped poles are always shown.")
	_guess_row(box, CityLayer.LIGHTS, "Street lights", "Add street lights (estimated)", "city_lights",
		"Adds a light at town junctions, and along streets the map says are lit. Mapped street lights are always shown.")
	_streets = _line("city_status_streets")
	box.add_child(FormRow.make("Map data", _streets, "What was found inside the detailed map area, and when."))
	_grid = _line("city_status_grid")
	box.add_child(FormRow.make("Power grid", _grid, "High-voltage lines in the wider map, up to 30 km out. Drawn while Streets is on. Where the map leaves a tower out, one is estimated."))
	_open = Button.new()
	_open.name = "city_grid"
	_open.text = "The grid here…"
	_open.tooltip_text = "What this town uses, hour by hour, what makes it, and its feeders."
	_open.pressed.connect(func() -> void:
		if _rt != null:
			GridWindow.open(get_tree().current_scene, _rt.grid()))
	UITheme.style_button(_open)
	box.add_child(_open)
	_refresh_btn = Button.new()
	_refresh_btn.name = "city_refresh"
	_refresh_btn.text = "Download again"
	_refresh_btn.tooltip_text = "Gets the newest map data. What you have now stays until it arrives."
	_refresh_btn.pressed.connect(_on_refresh)
	UITheme.style_button(_refresh_btn)
	box.add_child(_refresh_btn)


func _guess_row(box: VBoxContainer, what: String, label: String, text: String, id: String, tip: String) -> void:
	var row := FormRow.check(label, text, Callable(), tip, id)
	var c: CheckBox = row.control
	c.toggled.connect(func(on: bool) -> void:
		if _rt != null:
			_rt.set_derived(what, on))
	_guess[what] = c
	box.add_child(row)


func _line(id: String) -> Label:
	var l := Label.new()
	l.name = id
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	return l


func bind(loader: Node) -> void:
	_rt = loader.call("city") if loader != null and loader.has_method("city") else null
	if _rt != null and not _rt.changed.is_connected(refresh):
		_rt.changed.connect(refresh)
	refresh()


func refresh() -> void:
	if _rt == null or _on == null:
		return
	_on.set_pressed_no_signal(_rt.streets_on())
	for what: String in _guess:
		(_guess[what] as CheckBox).set_pressed_no_signal(_rt.layer.is_on(what))
		(_guess[what] as CheckBox).disabled = not _rt.streets_on()
	_open.disabled = not _rt.streets_on()
	_streets.text = _rt.status_text(CityOsmParse.STREETS)
	_grid.text = _rt.status_text(CityOsmParse.GRID)
	var busy := false
	for kind: String in CityRuntime.KINDS:
		busy = busy or str((_rt.status.get(kind, {}) as Dictionary).get("state", "")) == "asked"
	_refresh_btn.disabled = busy


func _on_streets(on: bool) -> void:
	if _rt != null:
		_rt.set_streets(on)


func _on_refresh() -> void:
	if _rt != null:
		_rt.fetch(true)
