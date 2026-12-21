extends VBoxContainer

## "Streets and power" block of Terrain options (F-058): what has been downloaded
## of this town's ramps, courts, poles and power lines, and whether the ramps
## join the roads. All state lives in the loader's CityRuntime.

var _rt: CityRuntime
var _on: CheckBox
var _streets: Label
var _grid: Label
var _refresh_btn: Button


func _ready() -> void:
	add_theme_constant_override("separation", UITheme.SPACE_XS)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var fold := Collapsible.make("Streets and power", false,
		"Ramps, courts, poles and power lines from OpenStreetMap, on top of the mapped roads.")
	add_child(fold)
	var box: VBoxContainer = fold.body
	var row := FormRow.check("Ramps", "Use mapped ramps", Callable(),
		"Adds motorway and main road ramps to this world's roads. Vehicles already scheduled keep the route they have; trips scheduled after this can use the ramps.",
		"city_streets")
	_on = row.control
	_on.toggled.connect(_on_streets)
	box.add_child(row)
	_streets = _line("city_status_streets")
	box.add_child(FormRow.make("Streets", _streets, "What was found inside the detailed map area, and when."))
	_grid = _line("city_status_grid")
	box.add_child(FormRow.make("Power grid", _grid, "Transmission lines in the wider map, up to 30 km out."))
	_refresh_btn = Button.new()
	_refresh_btn.name = "city_refresh"
	_refresh_btn.text = "Download again"
	_refresh_btn.tooltip_text = "Gets the newest map data. What you have now stays until it arrives."
	_refresh_btn.pressed.connect(_on_refresh)
	UITheme.style_button(_refresh_btn)
	box.add_child(_refresh_btn)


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
