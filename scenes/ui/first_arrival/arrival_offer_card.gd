extends PanelContainer

## "Start the arrival?" (F-041 P3): a small card, never modal, offered once on
## an empty world. The player picks a season (with how hard it is said beside
## it) and starts it, or leaves it. Starting hands the season to the caller;
## Main runs FirstArrival.begin. Made by Main.show_first_arrival_offer.

signal started(season: String)
signal declined
signal dismissed

var _season: OptionButton = null
var _start: Button = null


func _ready() -> void:
	name = "ArrivalOfferCard"
	add_theme_stylebox_override("panel", UITheme.panel_style())
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	add_child(v)
	var title := Label.new()
	title.text = "Start the arrival?"
	title.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	v.add_child(title)
	var body := Label.new()
	body.text = ("Ten people and a StarShade are on the road. They drive in at dawn, unload, and build "
		+ "their power first. They bring a week of supplies. Pick when the day begins.")
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(340.0, 0.0)
	body.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	v.add_child(body)
	_season = OptionButton.new()
	_season.name = "season_pick"
	for i in ArrivalWorldRules.SEASONS.size():
		var sid := str(ArrivalWorldRules.SEASONS[i])
		_season.add_item(ArrivalWorldRules.season_choice_text(sid), i)
		_season.set_item_tooltip(i, str((ArrivalWorldRules.SEASON_INFO[sid] as Dictionary).get("note", "")))
	_season.tooltip_text = "The season the day begins in. It changes how much sun the array has."
	v.add_child(_season)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	v.add_child(row)
	_start = Button.new()
	_start.name = "arrival_start"
	_start.text = "Start the arrival"
	_start.pressed.connect(func() -> void:
		started.emit(selected_season())
		queue_free())
	row.add_child(_start)
	var later := Button.new()
	later.name = "arrival_not_now"
	later.text = "Not now"
	later.pressed.connect(func() -> void:
		dismissed.emit()
		queue_free())
	row.add_child(later)
	var no := Button.new()
	no.name = "arrival_decline"
	no.text = "No thanks"
	no.tooltip_text = "Do not offer it again on this world."
	no.pressed.connect(func() -> void:
		declined.emit()
		queue_free())
	row.add_child(no)
	HudLayout.register(self, "first_arrival_offer", "top_center", {"order": 4, "priority": 9,
		"tuckable": false, "size": func() -> Vector2: return get_combined_minimum_size()})


func selected_season() -> String:
	var i := _season.get_selected_id() if _season != null else 0
	return str(ArrivalWorldRules.SEASONS[clampi(i, 0, ArrivalWorldRules.SEASONS.size() - 1)])


func select_season(season: String) -> void:
	var i := ArrivalWorldRules.SEASONS.find(season)
	if i >= 0 and _season != null:
		_season.select(i)
