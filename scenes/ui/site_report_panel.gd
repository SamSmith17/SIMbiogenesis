extends Control

## Site Report: what this site can make, what is built on it, and how it sits
## in its land and weather.
##
## Opened from the timeline toolbar or the `toggle_site_report` key. The top is
## a live view of the site (SiteReportView: the wind rose, the sun's path, the
## water and what is built, drawn over the real world) beside a rating for each
## source (SitePotential: solar, wind, hydro, biomass) whatever is installed.
## Below, a section per source, the climate, and the systems on the site.
##
## A representative year is computed by SiteReportBuilder (async, chunked,
## cached on disk). The terrain reading (SiteHydroSurvey), the ratings and the
## list of what is built are worked out each time the report is filled, so an
## edit to the land or the site is never served stale.

const MONTHS := SiteReportMetrics.MONTH_ABBR
const MODAL_NAME := "site_report"
const WEATHER_WAIT_TIMEOUT_S := 10.0
const ViewScript := preload("res://scenes/ui/site_report_view.gd")
## Seconds the gauges and bars take to rise when the report is filled.
const ANIM_S := 1.3
const HERO_H := 580
const RATINGS_W := 430
## Which view layer goes with which rating card.
const RATING_LAYER := {"solar": "sun", "wind": "wind", "hydro": "water"}

var _timeline: Node = null
var _main_node: Node = null

var _backdrop: ColorRect = null
var _panel: PanelContainer = null
var _header_lbl: Label = null
var _sub_lbl: Label = null
var _source_chip: Label = null
var _scroll: ScrollContainer = null
var _cards_vbox: VBoxContainer = null
var _progress_overlay: Control = null
var _progress_bar: ProgressBar = null
var _progress_lbl: Label = null
var _footnote_lbl: Label = null

# Chart canvases + their hover state.
var _solar_canvas: Control = null
var _pv_canvas: Control = null
var _wind_canvas: Control = null
var _precip_canvas: Control = null
var _temp_canvas: Control = null
var _hydro_canvas: Control = null
var _hydro_card: Control = null
## The year hour by hour: PV output and temperature as carpet plots.
var _carpet_pv: CarpetPlot = null
var _carpet_temp: CarpetPlot = null
var _carpet_note: Label = null

# Summary labels per card.
var _solar_stat: RichTextLabel = null
var _pv_stat: RichTextLabel = null
var _wind_stat: RichTextLabel = null
var _precip_stat: RichTextLabel = null
var _temp_stat: RichTextLabel = null
var _hydro_stat: RichTextLabel = null

var _hover: Dictionary = {}   # canvas instance id -> month/sector idx

var _builder: SiteReportBuilder = null
var _worst_week_stat: RichTextLabel = null

# The live site view, the ratings and what they are worked out from.
var _view: Control = null
var _rating_cards: Dictionary = {}   # source id -> Control
var _rating_rows: Dictionary = {}    # source id -> SitePotential row
var _rating_hover := ""
var _verdict: RichTextLabel = null
var _survey: Dictionary = {}
var _hydro_res: Dictionary = {}
var _biomass: Dictionary = {}
var _structures: Array = []
var _sections: Dictionary = {}       # section id -> Control (scroll targets)
var _sel_month := -1
var _anim := 1.0
var _kwp_canvas: Control = null
var _wind_speed_canvas: Control = null
var _hub_canvas: Control = null
var _profile_canvas: Control = null
var _profile_hover_x := -1.0
var _biomass_canvas: Control = null
var _biomass_stat: RichTextLabel = null
var _kwp_stat: RichTextLabel = null
var _wind_speed_stat: RichTextLabel = null
var _profile_stat: RichTextLabel = null
var _made_canvas: Control = null
var _made_stat: RichTextLabel = null
var _built_tiles: StatTiles = null
var _built_stat: RichTextLabel = null
var _prev_disable_3d := false
var _took_disable_3d := false
## The last sun and shade study of this world (hidden until there is one).
var _sun_card: Control = null
var _sun_title: Label = null
var _sun_stat: RichTextLabel = null
var _sun_canvas: Control = null
var _sun_places: RichTextLabel = null
var _sun_maps: Dictionary = {}    # layer -> {map: TextureRect, ramp: TextureRect, top: Label}
var _sun_report: Dictionary = {}
var _data: SiteReportData = null
var _building: bool = false
var _waiting_weather: bool = false
var _weather_wait_left: float = 0.0
var _signals_connected: bool = false


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

func bind_timeline(tl: Node) -> void:
	_timeline = tl
	_main_node = tl.get("_main")
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	set_process(false)
	_build_modal()
	var layer := tl.get_parent()
	if layer != null:
		layer.add_child(self)
	else:
		tl.add_child(self)
	_builder = SiteReportBuilder.new()
	_builder.name = "SiteReportBuilder"
	add_child(_builder)
	if not _signals_connected:
		_signals_connected = true
		_builder.progress.connect(_on_build_progress)
		_builder.report_ready.connect(_on_report_ready)
		if WeatherService.has_signal("weather_data_ready"):
			WeatherService.weather_data_ready.connect(_on_weather_ready)


func _build_modal() -> void:
	_backdrop = ColorRect.new()
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.color = Color(0.0, 0.0, 0.0, 0.6)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.gui_input.connect(_on_backdrop_input)
	add_child(_backdrop)

	_panel = PanelContainer.new()
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.offset_left = -580
	_panel.offset_right = 580
	_panel.offset_top = -370
	_panel.offset_bottom = 370
	var sb := UITheme.panel_style(0.99)
	sb.shadow_size = 16
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.5)
	_panel.add_theme_stylebox_override("panel", sb)
	add_child(_panel)

	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", UITheme.SPACE_SM)
	_panel.add_child(root)

	_build_header(root)

	# Body: scroll area with cards, plus an overlay for the compute progress.
	var body := Control.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)

	_scroll = ScrollContainer.new()
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	body.add_child(_scroll)

	_cards_vbox = VBoxContainer.new()
	_cards_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cards_vbox.add_theme_constant_override("separation", UITheme.SPACE_MD)
	_scroll.add_child(_cards_vbox)

	_build_cards(_cards_vbox)
	_build_footnote(_cards_vbox)
	_build_progress_overlay(body)
	# Above the timeline and inside the screen at any size (it was a fixed
	# 1160 x 740 centred on the whole window); long header text shortens.
	UiFit.tame_widths(_panel)
	UiFit.keep_fitted(_panel, Vector2(1160, 740))


func _build_header(parent: VBoxContainer) -> void:
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", UITheme.SPACE_SM)
	parent.add_child(hbox)

	var title_box := VBoxContainer.new()
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_box.add_theme_constant_override("separation", 0)
	hbox.add_child(title_box)

	_header_lbl = Label.new()
	_header_lbl.text = "Site Report"
	_header_lbl.add_theme_color_override("font_color", UITheme.C_PRIMARY)
	_header_lbl.add_theme_font_size_override("font_size", UITheme.FONT_XL)
	title_box.add_child(_header_lbl)

	_sub_lbl = Label.new()
	_sub_lbl.text = "—"
	_sub_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_sub_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	title_box.add_child(_sub_lbl)

	_source_chip = Label.new()
	_source_chip.text = ""
	_source_chip.add_theme_color_override("font_color", UITheme.C_TEXT)
	_source_chip.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_source_chip.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_source_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hbox.add_child(_source_chip)

	var refresh_btn := Button.new()
	refresh_btn.text = "Recompute"
	refresh_btn.focus_mode = Control.FOCUS_NONE
	refresh_btn.tooltip_text = "Discard the cached report and recompute for the current site + graph."
	UITheme.style_button(refresh_btn)
	refresh_btn.pressed.connect(_on_recompute_pressed)
	hbox.add_child(refresh_btn)

	_export_btn = Button.new()
	_export_btn.text = "Save picture"
	_export_btn.focus_mode = Control.FOCUS_NONE
	_export_btn.tooltip_text = "Save this report as a PNG under the game's screenshots folder."
	UITheme.style_button(_export_btn)
	_export_btn.pressed.connect(_on_export_pressed)
	hbox.add_child(_export_btn)

	var close_btn := IconButton.close(close)
	close_btn.custom_minimum_size = Vector2(32, 32)
	hbox.add_child(close_btn)


var _export_btn: Button = null


## Export the report as the player sees it: the rendered panel, cropped out
## of the frame after the next draw, to user://screenshots/. The button then
## shows the file name for a few seconds. The site label is whatever the
## panel prints (SitePrivacy decides that), so a harness export is redacted.
func _on_export_pressed() -> void:
	if _panel == null or not is_inside_tree():
		return
	_export_btn.disabled = true
	await RenderingServer.frame_post_draw
	var vp := get_viewport()
	var img: Image = vp.get_texture().get_image() if vp != null else null
	if img == null:
		_export_btn.disabled = false
		return
	# The panel sits on a CanvasLayer: its canvas rect through the viewport's
	# final transform is its place in the rendered frame (UI scale included).
	var xf := vp.get_final_transform() * _panel.get_global_transform_with_canvas()
	var r: Rect2 = xf * Rect2(Vector2.ZERO, _panel.size)
	var ri := Rect2i(r.position.round(), r.size.round()).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if ri.size.x < 8 or ri.size.y < 8:
		_export_btn.disabled = false
		return
	var out := img.get_region(ri)
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var stamp := Time.get_datetime_string_from_system(false, true).replace(":", "").replace("-", "").replace("T", "_")
	var path := "user://screenshots/site_report_%s.png" % stamp
	var err := out.save_png(path)
	_export_btn.disabled = false
	if err != OK:
		_export_btn.text = "Could not save"
	else:
		_export_btn.text = path.get_file()
		print("SiteReport: exported %s (%d x %d)" % [ProjectSettings.globalize_path(path), out.get_width(), out.get_height()])
	get_tree().create_timer(4.0).timeout.connect(func() -> void:
		if is_instance_valid(_export_btn):
			_export_btn.text = "Save picture")


func _build_cards(parent: VBoxContainer) -> void:
	_build_hero(parent)
	_build_records(parent)

	# --- The sun ---
	_section(parent, "solar", "The sun", "sun", "What a kilowatt of panels makes here, whatever is installed")
	var row1 := _row(parent)
	_kwp_canvas = Control.new()
	_kwp_stat = _mk_stat()
	_add_card(row1, "Each kW of panels makes", _kwp_canvas, _kwp_stat, _draw_kwp)
	_solar_canvas = Control.new()
	_solar_stat = _mk_stat()
	_add_card(row1, "Sunlight on level ground", _solar_canvas, _solar_stat, _draw_solar)
	_build_sun_card(parent)

	# --- The wind ---
	_section(parent, "wind", "The wind", "wind", "A small turbine's yield for each kW of its rating")
	var row2 := _row(parent)
	_wind_canvas = Control.new()
	_wind_stat = _mk_stat()
	_add_card(row2, "Each kW of turbine makes (20 m tower)", _wind_canvas, _wind_stat, _draw_wind, 170)
	var col2 := VBoxContainer.new()
	col2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col2.add_theme_constant_override("separation", UITheme.SPACE_MD)
	row2.add_child(col2)
	_hub_canvas = Control.new()
	_add_card(col2, "A taller tower", _hub_canvas, _mk_stat(), _draw_hubs, 78)
	_wind_speed_canvas = Control.new()
	_wind_speed_stat = _mk_stat()
	_add_card(col2, "Mean wind speed", _wind_speed_canvas, _wind_speed_stat, _draw_wind_speed, 92)

	# --- Water ---
	_section(parent, "hydro", "Water and the fall of the land", "waves", "Streams, water held above the site, and rain running off it")
	var row3 := _row(parent)
	_profile_canvas = Control.new()
	_profile_stat = _mk_stat()
	_add_card(row3, "The land from its highest point to its lowest", _profile_canvas, _profile_stat, _draw_profile, 170)
	_precip_canvas = Control.new()
	_precip_stat = _mk_stat()
	_add_card(row3, "Rain and snow", _precip_canvas, _precip_stat, _draw_precip, 170)
	_hydro_stat = _mk_stat()
	_hydro_card = PanelContainer.new()
	_hydro_card.name = "HydroPotentialCard"
	_hydro_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hydro_card.add_theme_stylebox_override("panel", UITheme.card_style())
	parent.add_child(_hydro_card)
	_hydro_card.add_child(_hydro_stat)

	# --- Biomass ---
	_section(parent, "biomass", "What grows here", "trees", "Plant growth the climate allows, and the fuel in it")
	_biomass_canvas = Control.new()
	_biomass_stat = _mk_stat()
	_add_card(parent, "A hectare a year", _biomass_canvas, _biomass_stat, _draw_biomass, 70)

	# --- Climate ---
	_section(parent, "climate", "The climate", "thermometer", "The year this report is worked out from")
	var row5 := _row(parent)
	_temp_canvas = Control.new()
	_temp_stat = _mk_stat()
	_add_card(row5, "Temperature", _temp_canvas, _temp_stat, _draw_temp)
	# The worst weeks of the weather year already loaded (WorstWeek): reads
	# WeatherService, never starts a fetch.
	var ww_card := PanelContainer.new()
	ww_card.name = "WorstWeeksCard"
	ww_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ww_card.add_theme_stylebox_override("panel", UITheme.card_style())
	row5.add_child(ww_card)
	var ww_vb := VBoxContainer.new()
	ww_vb.add_theme_constant_override("separation", UITheme.SPACE_XS)
	ww_card.add_child(ww_vb)
	ww_vb.add_child(_card_title("Hardest weeks"))
	_worst_week_stat = _mk_stat()
	ww_vb.add_child(_worst_week_stat)

	# --- What is built here ---
	_section(parent, "built", "What is built here", "house", "The systems and structures on the site now")
	_built_tiles = StatTiles.make(6)
	_built_tiles.name = "built_tiles"
	parent.add_child(_built_tiles)
	var row6 := _row(parent)
	_made_canvas = Control.new()
	_made_stat = _mk_stat()
	_add_card(row6, "What the installed systems make", _made_canvas, _made_stat, _draw_made, 170)
	var b_card := PanelContainer.new()
	b_card.name = "StructuresCard"
	b_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b_card.add_theme_stylebox_override("panel", UITheme.card_style())
	row6.add_child(b_card)
	var b_vb := VBoxContainer.new()
	b_vb.add_theme_constant_override("separation", UITheme.SPACE_XS)
	b_card.add_child(b_vb)
	b_vb.add_child(_card_title("Structures"))
	_built_stat = _mk_stat()
	b_vb.add_child(_built_stat)
	var show_btn := Button.new()
	show_btn.name = "show_built"
	show_btn.text = "Show them on the site"
	show_btn.focus_mode = Control.FOCUS_NONE
	show_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	show_btn.custom_minimum_size = Vector2(200, 32)
	UITheme.style_button(show_btn)
	show_btn.pressed.connect(func() -> void: _show_layer("systems"))
	b_vb.add_child(show_btn)
	# Kept for the installed-hydro chart some checks read.
	_pv_canvas = _made_canvas
	_pv_stat = _made_stat
	_hydro_canvas = _made_canvas

	# The year hour by hour (carpet plots): a column per day, midnight at the
	# top, so the seasons read across and the daily rhythm down.
	var row_c := _row(parent)
	for spec in [["Solar output, hour by hour", "pv"], ["Temperature, hour by hour", "temp"]]:
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_stylebox_override("panel", UITheme.card_style())
		row_c.add_child(card)
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", UITheme.SPACE_XS)
		card.add_child(vb)
		vb.add_child(_card_title(str(spec[0])))
		var cp := CarpetPlot.new()
		cp.name = "carpet_%s" % str(spec[1])
		cp.custom_minimum_size = Vector2(0, 190)
		cp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb.add_child(cp)
		if str(spec[1]) == "pv":
			_carpet_pv = cp
			_carpet_note = Label.new()
			_carpet_note.add_theme_font_size_override("font_size", UITheme.FONT_SM)
			_carpet_note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
			_carpet_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			vb.add_child(_carpet_note)
		else:
			_carpet_temp = cp


## The top of the report: the live site view beside a rating per source.
func _build_hero(parent: VBoxContainer) -> void:
	var hero := HBoxContainer.new()
	hero.name = "Hero"
	hero.custom_minimum_size = Vector2(0, HERO_H)
	hero.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hero.add_theme_constant_override("separation", UITheme.SPACE_MD)
	parent.add_child(hero)

	var frame := PanelContainer.new()
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var fsb := UITheme.card_style()
	fsb.set_content_margin_all(2)
	frame.add_theme_stylebox_override("panel", fsb)
	frame.clip_contents = true
	hero.add_child(frame)
	_view = ViewScript.new()
	_view.name = "SiteView"
	_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.add_child(_view)
	_view.connect("month_changed", _on_view_month)

	var right := VBoxContainer.new()
	right.name = "Ratings"
	right.custom_minimum_size = Vector2(RATINGS_W, 0)
	right.add_theme_constant_override("separation", UITheme.SPACE_SM)
	hero.add_child(right)
	_verdict = _mk_stat()
	_verdict.name = "verdict"
	_verdict.add_theme_font_size_override("normal_font_size", UITheme.FONT_MD)
	_verdict.add_theme_color_override("default_color", UITheme.C_TEXT)
	right.add_child(_verdict)
	for id in SitePotential.SOURCES:
		var c := Control.new()
		c.name = "rating_%s" % id
		c.custom_minimum_size = Vector2(0, 100)
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
		c.mouse_filter = Control.MOUSE_FILTER_STOP
		c.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		c.tooltip_text = "Show this in the report"
		c.draw.connect(_draw_rating.bind(id))
		c.mouse_entered.connect(func() -> void:
			_rating_hover = id
			c.queue_redraw())
		c.mouse_exited.connect(func() -> void:
			if _rating_hover == id:
				_rating_hover = ""
			c.queue_redraw())
		c.gui_input.connect(_on_rating_input.bind(id))
		right.add_child(c)
		_rating_cards[id] = c


# ---------------------------------------------------------------------------
# Records: the site's extremes, from its daily climate record
# ---------------------------------------------------------------------------

var _rec_status: Label = null
var _rec_year_title: Label = null
var _rec_year_flow: HFlowContainer = null
var _rec_ever_title: Label = null
var _rec_ever_flow: HFlowContainer = null
var _rec_stats: Dictionary = {}
var _rec_sig := ""
var _rec_connected := false
var _rec_buttons: Dictionary = {}    # record id -> Button
var _rec_playing := ""


func _build_records(parent: VBoxContainer) -> void:
	_section(parent, "records", "Records", "star", "The extremes of this place since 1940. Click one to see that day over the site")
	_rec_status = Label.new()
	_rec_status.name = "records_status"
	_rec_status.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_rec_status.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_rec_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(_rec_status)
	_rec_year_title = _card_title("")
	parent.add_child(_rec_year_title)
	_rec_year_flow = HFlowContainer.new()
	_rec_year_flow.name = "records_year"
	_rec_year_flow.add_theme_constant_override("h_separation", UITheme.SPACE_SM)
	_rec_year_flow.add_theme_constant_override("v_separation", UITheme.SPACE_SM)
	parent.add_child(_rec_year_flow)
	_rec_ever_title = _card_title("")
	parent.add_child(_rec_ever_title)
	_rec_ever_flow = HFlowContainer.new()
	_rec_ever_flow.name = "records_ever"
	_rec_ever_flow.add_theme_constant_override("h_separation", UITheme.SPACE_SM)
	_rec_ever_flow.add_theme_constant_override("v_separation", UITheme.SPACE_SM)
	parent.add_child(_rec_ever_flow)
	if _view != null:
		_view.connect("event_changed", _on_view_event)


func _climate_archive() -> Node:
	return get_node_or_null("/root/ClimateArchive")


func _site_latlon() -> Vector2:
	var m := _main_node
	if m == null or m.get("latitude") == null:
		return Vector2(NAN, NAN)
	return Vector2(float(m.get("latitude")), float(m.get("longitude")))


func _request_records() -> void:
	var ca := _climate_archive()
	var ll := _site_latlon()
	if ca == null or is_nan(ll.x):
		_rec_status.text = I18n.t("No climate record for this place.")
		return
	if not _rec_connected:
		_rec_connected = true
		ca.connect("chunk_ready", func(_la: float, _lo: float, _d: int, _t: int) -> void: _refresh_records())
		ca.connect("archive_failed", func(_la: float, _lo: float, _r: String) -> void: _refresh_records())
	ca.call("request", ll.x, ll.y)
	_refresh_records()


func _refresh_records() -> void:
	if not visible or _rec_status == null:
		return
	var ca := _climate_archive()
	var ll := _site_latlon()
	if ca == null or is_nan(ll.x):
		return
	var pr: Dictionary = ca.call("progress")
	var year := _current_sim_year(_main_node) if _main_node != null else 0
	var st: Dictionary = ca.call("superlatives", ll.x, ll.y, year)
	_rec_stats = st
	if not bool(st.get("ok", false)):
		_rec_status.text = str(pr.get("words", ""))
		_rec_year_title.visible = false
		_rec_ever_title.visible = false
		return
	var note := I18n.f("From the daily climate record of this place, {y0} to {y1} (a weather model's reading for the area: a thermometer on the spot would read a little more extreme).",
		{"y0": "%d" % int(st["first_year"]), "y1": "%d" % int(st["last_year"])})
	if not bool(pr.get("complete", false)):
		note = str(pr.get("words", "")) + ". " + note
	_rec_status.text = note
	var sig := "%d|%d|%d|%s" % [int(st["first_year"]), int(st["year"]), (st["ever"] as Array).size(), str(UnitsPref.metric())]
	for e_v in (st["ever"] as Array) + (st["year_list"] as Array):
		sig += "|%s%.2f" % [str((e_v as Dictionary)["id"]), float((e_v as Dictionary)["value"])]
	if sig == _rec_sig:
		return
	_rec_sig = sig
	_rec_buttons.clear()
	_rec_year_title.visible = true
	_rec_ever_title.visible = true
	_rec_year_title.text = I18n.f("In {year}", {"year": "%d" % int(st["year"])})
	_rec_ever_title.text = I18n.f("Since {year}", {"year": "%d" % int(st["first_year"])})
	_fill_record_flow(_rec_year_flow, st["year_list"])
	_fill_record_flow(_rec_ever_flow, st["ever"])
	_sync_record_buttons()
	if _rec_pending != "":
		var want := _rec_pending
		_rec_pending = ""
		play_record(want)


func _fill_record_flow(flow: HFlowContainer, list: Array) -> void:
	for ch in flow.get_children():
		flow.remove_child(ch)
		ch.queue_free()
	for e_v in list:
		var e: Dictionary = e_v
		flow.add_child(_record_card(e))


func _record_card(e: Dictionary) -> Button:
	var kind := str(e["kind"])
	var k: Dictionary = ClimateStats.KINDS.get(kind, {})
	var col: Color = k.get("color", UITheme.C_PRIMARY)
	var can_play := not bool(e.get("whole_year", false))
	var b := Button.new()
	b.name = "record_%s" % str(e["id"])
	b.custom_minimum_size = Vector2(228, 112)
	b.toggle_mode = can_play
	b.focus_mode = Control.FOCUS_NONE
	b.clip_contents = true
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if can_play else Control.CURSOR_ARROW
	b.tooltip_text = I18n.t("Show this day over the site") if can_play else I18n.t("A whole year: there is no single day to show")
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var sb := UITheme.card_style()
		sb.border_width_left = 4
		sb.border_color = col
		if state == "hover" and can_play:
			sb.bg_color = sb.bg_color.lightened(0.06)
		if state == "pressed":
			sb.bg_color = Color(col, 0.22)
			sb.set_border_width_all(2)
			sb.border_width_left = 4
		b.add_theme_stylebox_override(state, sb)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 10)
	box.offset_left = 14
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 0)
	b.add_child(box)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", 6)
	box.add_child(head)
	var ic := TextureRect.new()
	ic.texture = UiIcons.icon(str(k.get("icon", "thermometer")), 16)
	ic.modulate = col
	ic.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(ic)
	var t := Label.new()
	t.text = str(e["title"])
	t.clip_text = true
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	t.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	head.add_child(t)
	if can_play:
		var play := TextureRect.new()
		play.name = "play_icon"
		play.texture = UiIcons.icon("play", 14)
		play.modulate = Color(1, 1, 1, 0.55)
		play.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		play.mouse_filter = Control.MOUSE_FILTER_IGNORE
		head.add_child(play)
	var words := ClimateStats.words_for(kind, float(e["value"]), UnitsPref.metric())
	var v := Label.new()
	v.text = str(words[0])
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_font_override("font", UITheme.font("semibold", true))
	v.add_theme_font_size_override("font_size", 26)
	v.add_theme_color_override("font_color", UITheme.C_TEXT)
	box.add_child(v)
	var w := Label.new()
	var aside := str(words[1])
	w.text = str(e["when"]) + (("  ·  " + aside) if aside != "" else "")
	w.clip_text = true
	w.mouse_filter = Control.MOUSE_FILTER_IGNORE
	w.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	w.add_theme_color_override("font_color", UITheme.C_TEXT)
	box.add_child(w)
	var n := Label.new()
	n.text = str(e.get("note", ""))
	n.clip_text = true
	n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	n.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	n.add_theme_color_override("font_color", col if int(e.get("rank", 0)) == 1 else UITheme.C_TEXT_M)
	box.add_child(n)
	if can_play:
		b.pressed.connect(_on_record_pressed.bind(str(e["id"])))
		_rec_buttons[str(e["id"])] = b
	return b


func _record_by_id(id: String) -> Dictionary:
	for e_v in (_rec_stats.get("ever", []) as Array) + (_rec_stats.get("year_list", []) as Array):
		if str((e_v as Dictionary)["id"]) == id:
			return e_v
	return {}


func _on_record_pressed(id: String) -> void:
	play_record("" if _rec_playing == id else id)


## Shows a record's day in the site view ("" = back to today). Checks call it.
func play_record(id: String) -> void:
	if _view == null:
		return
	if id == "":
		_view.call("stop_event")
		return
	var e := _record_by_id(id)
	if e.is_empty():
		return
	_view.call("play_event", e)
	if _scroll != null:
		create_tween().tween_property(_scroll, "scroll_vertical", 0, 0.3).set_trans(Tween.TRANS_SINE)


func _on_view_event(id: String) -> void:
	_rec_playing = id
	_sync_record_buttons()


func _sync_record_buttons() -> void:
	for id in _rec_buttons:
		var b: Button = _rec_buttons[id]
		if is_instance_valid(b):
			b.set_pressed_no_signal(str(id) == _rec_playing)


var _rec_pending := ""


## Plays a record once the report is open and its records are in (the Climate
## Record Book's tiles come here).
func play_record_when_ready(id: String) -> void:
	if not _record_by_id(id).is_empty() and _view != null and bool((_view.call("state") as Dictionary).get("active", false)):
		play_record(id)
	else:
		_rec_pending = id
		_rec_sig = ""
		_refresh_records()


## What the records section shows: ClimateStats.superlatives (checks).
func records() -> Dictionary:
	return _rec_stats


func record_button(id: String) -> Button:
	return _rec_buttons.get(id, null)


func _row(parent: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", UITheme.SPACE_MD)
	parent.add_child(row)
	return row


func _section(parent: Control, id: String, title: String, icon: String, note: String) -> void:
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, UITheme.SPACE_SM)
	parent.add_child(gap)
	var h := SectionHeader.make(title, icon, note)
	h.name = "section_%s" % id
	parent.add_child(h)
	_sections[id] = h


func _card_title(text: String) -> Label:
	var t := Label.new()
	t.text = text
	t.add_theme_color_override("font_color", UITheme.C_TEXT)
	t.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	return t


func _draw_rating(id: String) -> void:
	var c: Control = _rating_cards.get(id)
	if c == null or not _rating_rows.has(id):
		return
	var sel := _view != null and str(RATING_LAYER.get(id, "")) == str(_view.call("layer"))
	SiteReportCharts.draw_rating_card(c, _rating_rows[id], _anim, _rating_hover == id, sel)


func _on_rating_input(event: InputEvent, id: String) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
			and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		select_source(id)


## A rating card was clicked: the site view shows that source and the page
## scrolls to its section.
func select_source(id: String) -> void:
	if RATING_LAYER.has(id) and _view != null:
		_view.call("set_layer", str(RATING_LAYER[id]))
	for c in _rating_cards.values():
		(c as Control).queue_redraw()
	scroll_to_section(id)


func scroll_to_section(id: String) -> void:
	var h: Control = _sections.get(id)
	if h == null or _scroll == null:
		return
	var target := maxf(h.position.y - 8.0, 0.0)
	var tw := create_tween()
	tw.tween_property(_scroll, "scroll_vertical", int(target), 0.45).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _show_layer(layer: String) -> void:
	if _view != null:
		_view.call("set_layer", layer)
	if _scroll != null:
		var tw := create_tween()
		tw.tween_property(_scroll, "scroll_vertical", 0, 0.4).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	for c in _rating_cards.values():
		(c as Control).queue_redraw()


func _on_view_month(m: int) -> void:
	_sel_month = m
	_redraw_charts()


## Sun and shade: what the last study found. Totals, the three maps, how the
## light is spread over the area and the sunniest places.
func _build_sun_card(parent: VBoxContainer) -> void:
	var card := PanelContainer.new()
	card.name = "SunShadeCard"
	card.visible = false
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", UITheme.card_style())
	parent.add_child(card)
	_sun_card = card
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UITheme.SPACE_SM)
	card.add_child(vb)
	var head := HBoxContainer.new()
	vb.add_child(head)
	_sun_title = Label.new()
	_sun_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sun_title.add_theme_color_override("font_color", UITheme.C_TEXT)
	_sun_title.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	head.add_child(_sun_title)
	var go := IconButton.make("sun", "Close the report and show this study on the ground", _open_sun_map, "Show on the site")
	go.name = "sun_open"
	UITheme.style_button(go)
	head.add_child(go)
	_sun_stat = _mk_stat()
	vb.add_child(_sun_stat)
	var maps := HBoxContainer.new()
	maps.add_theme_constant_override("separation", UITheme.SPACE_MD)
	vb.add_child(maps)
	for l in SolarAccessResult.LAYERS:
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		maps.add_child(col)
		col.add_child(_sun_label(SolarAccessReport.LAYER_WORDS[l], UITheme.C_TEXT_S, UITheme.FONT_SM))
		var map := TextureRect.new()
		map.name = "sun_map_%s" % l
		map.custom_minimum_size = Vector2(0, 230)
		map.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		map.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		map.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		col.add_child(map)
		var ramp := TextureRect.new()
		ramp.custom_minimum_size = Vector2(0, 8)
		ramp.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ramp.stretch_mode = TextureRect.STRETCH_SCALE
		col.add_child(ramp)
		var ends := HBoxContainer.new()
		col.add_child(ends)
		ends.add_child(_sun_label("0", UITheme.C_TEXT_M, UITheme.FONT_XS))
		var top := _sun_label("", UITheme.C_TEXT_M, UITheme.FONT_XS)
		top.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		ends.add_child(top)
		_sun_maps[l] = {"map": map, "ramp": ramp, "top": top}
	var low := HBoxContainer.new()
	low.add_theme_constant_override("separation", UITheme.SPACE_MD)
	vb.add_child(low)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	low.add_child(left)
	left.add_child(_sun_label("How much of the area gets how much of open ground's light", UITheme.C_TEXT_S, UITheme.FONT_SM))
	_sun_canvas = Control.new()
	_sun_canvas.name = "sun_bands"
	_sun_canvas.custom_minimum_size = Vector2(0, 150)
	_sun_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sun_canvas.draw.connect(_draw_sun_bands)
	_sun_canvas.gui_input.connect(_on_canvas_input.bind(_sun_canvas))
	_sun_canvas.mouse_exited.connect(_on_canvas_exit.bind(_sun_canvas))
	left.add_child(_sun_canvas)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	low.add_child(right)
	right.add_child(_sun_label("Sunniest places", UITheme.C_TEXT_S, UITheme.FONT_SM))
	_sun_places = _mk_stat()
	right.add_child(_sun_places)


func _sun_label(t: String, col: Color, size: int) -> Label:
	var l := Label.new()
	l.text = t
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_color_override("font_color", col)
	l.add_theme_font_size_override("font_size", size)
	return l


func _refresh_sun_card() -> void:
	if _sun_card == null:
		return
	var main: Node = _resolve_refs()["main"]
	_sun_report = main.call("solar_access_report") if main != null and main.has_method("solar_access_report") else {}
	_sun_card.visible = not _sun_report.is_empty()
	if _sun_report.is_empty():
		return
	var o: Dictionary = _sun_report["opts"]
	var s: Dictionary = _sun_report["stats"]
	var muted := UITheme.C_TEXT_M.to_html(false)
	var side := "%d" % roundi(float(o["size_m"]))
	_sun_title.text = I18n.f("🌤 Sun and shade: {side} × {side} m, average over {period}", {"side": side,
		"period": SolarAccessReport.period_words(o, _sun_report["first_day"])})
	_sun_stat.text = I18n.f("Open level ground [b]{open}[/b] kWh/m² a day  ·  average here [b]{mean}[/b]  ·  in good sun [b]{sunny}[/b] of the area  ·  mostly shaded [b]{shaded}[/b]\n[color=#{muted}]{facts} Worked out {date}.[/color]", {
		"open": "%.1f" % s["open_level"], "mean": "%.1f" % s["mean"], "sunny": UiText.pct(s["sunny_share"]),
		"shaded": UiText.pct(s["shaded_share"]), "muted": muted,
		"facts": SolarAccessReport.facts(o, float(_sun_report.get("real_share", 0.0))),
		"date": Time.get_date_string_from_unix_time(int(_sun_report.get("made_unix", 0)))})
	for l in SolarAccessResult.LAYERS:
		var m: Dictionary = _sun_maps[l]
		(m["map"] as TextureRect).texture = SolarAccessReport.map_texture(_sun_report, l)
		(m["ramp"] as TextureRect).texture = SolarAccessResult.ramp_texture(str(_sun_report.get("ramp", "heat")))
		(m["top"] as Label).text = ("100 %" if l == "access" else "%.1f %s" % [
			float((_sun_report["tops"] as Dictionary).get(l, 0.0)), I18n.t(SolarAccessReport.LAYER_UNITS[l])])
	var patch: Dictionary = _sun_report["patch"]
	var lines: Array = [I18n.f("[color=#{muted}]For something {w} × {d} m[/color]", {"muted": muted,
		"w": String.num(float(patch.get("w", 0.0)), 1), "d": String.num(float(patch.get("d", 0.0)), 1)})]
	for i in (_sun_report["places"] as Array).size():
		var p: Dictionary = _sun_report["places"][i]
		lines.append(I18n.f("{n}. [b]{energy}[/b] kWh/m² a day [color=#{muted}]{where}[/color]", {"n": str(i + 1),
			"energy": "%.2f" % p["energy"], "muted": muted, "where": SolarAccessReport.place_words(p)}))
	if lines.size() == 1:
		lines.append(I18n.t("Nothing that size fits flat on one surface here."))
	_sun_places.text = "\n".join(lines)
	_sun_canvas.queue_redraw()


func _draw_sun_bands() -> void:
	if not _sun_report.is_empty():
		SiteReportCharts.draw_light_bands(_sun_canvas, (_sun_report["stats"] as Dictionary).get("bands", []),
			UITheme.C_GOLD, _font(), _hover_of(_sun_canvas))


func _open_sun_map() -> void:
	var main: Node = _resolve_refs()["main"]
	close()
	if main != null and main.has_method("open_solar_access"):
		main.call("open_solar_access", true)


func _add_card(parent: Control, title: String, canvas: Control, stat: RichTextLabel,
		draw_cb: Callable, chart_h: int = 150) -> Control:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", UITheme.card_style())
	parent.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UITheme.SPACE_XS)
	card.add_child(vb)

	var t := Label.new()
	t.text = title
	t.add_theme_color_override("font_color", UITheme.C_TEXT)
	t.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	vb.add_child(t)

	canvas.custom_minimum_size = Vector2(0, chart_h)
	canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	canvas.draw.connect(draw_cb)
	canvas.gui_input.connect(_on_canvas_input.bind(canvas))
	canvas.mouse_exited.connect(_on_canvas_exit.bind(canvas))
	vb.add_child(canvas)

	vb.add_child(stat)
	return card


func _mk_stat() -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.custom_minimum_size = Vector2(0, 34)
	r.add_theme_color_override("default_color", UITheme.C_TEXT_S)
	r.add_theme_font_size_override("normal_font_size", UITheme.FONT_SM)
	r.text = ""
	return r


func _build_footnote(parent: VBoxContainer) -> void:
	_footnote_lbl = Label.new()
	_footnote_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footnote_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	_footnote_lbl.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_footnote_lbl.text = ""
	parent.add_child(_footnote_lbl)


func _build_progress_overlay(parent: Control) -> void:
	_progress_overlay = ColorRect.new()
	(_progress_overlay as ColorRect).color = Color(UITheme.C_BG, 0.82)
	_progress_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_progress_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_progress_overlay.visible = false
	parent.add_child(_progress_overlay)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_progress_overlay.add_child(center)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UITheme.SPACE_MD)
	vb.custom_minimum_size = Vector2(360, 0)
	center.add_child(vb)

	_progress_lbl = Label.new()
	_progress_lbl.text = "Computing site report…"
	_progress_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_progress_lbl.add_theme_color_override("font_color", UITheme.C_PRIMARY)
	_progress_lbl.add_theme_font_size_override("font_size", UITheme.FONT_LG)
	vb.add_child(_progress_lbl)

	_progress_bar = ProgressBar.new()
	_progress_bar.min_value = 0.0
	_progress_bar.max_value = 1.0
	_progress_bar.value = 0.0
	_progress_bar.custom_minimum_size = Vector2(360, 18)
	_progress_bar.show_percentage = true
	vb.add_child(_progress_bar)

	var hint := Label.new()
	hint.text = "Reading a full year of hourly weather for this site."
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	hint.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	vb.add_child(hint)


# ---------------------------------------------------------------------------
# Open / close
# ---------------------------------------------------------------------------

func toggle() -> void:
	if visible:
		close()
	else:
		open()


var _claimed_main_modal: bool = false


func open() -> void:
	_main_node = _timeline.get("_main") if _timeline != null else _main_node
	if _main_node == null:
		_main_node = ServiceLocator.main()
	if _main_node == null:
		_main_node = get_tree().current_scene
	var in_secondary := UiFit.is_secondary_window(self)
	if _backdrop != null:
		_backdrop.color = UITheme.C_BG if in_secondary else Color(0, 0, 0, 0.55)
	visible = true
	move_to_front()
	_claimed_main_modal = not in_secondary
	if _claimed_main_modal:
		CursorController.request_modal(MODAL_NAME, Callable(self, "close"))
		HudLayout.claim_modal(MODAL_NAME)
		# The report covers the screen and draws the world itself (the site
		# view): the game window's own 3D is not drawn under it meanwhile.
		var root := get_tree().root
		_prev_disable_3d = root.disable_3d
		root.disable_3d = true
		_took_disable_3d = true
	if _view != null:
		_view.call("setup", _main_node)
		_view.call("set_active", true)
	_request_records()
	set_process(true)
	_begin(false)


func close() -> void:
	visible = false
	_waiting_weather = false
	set_process(false)
	if _view != null:
		_view.call("set_active", false)
	if _took_disable_3d:
		_took_disable_3d = false
		if is_inside_tree():
			get_tree().root.disable_3d = _prev_disable_3d
	if _builder != null and _builder.is_building():
		_builder.cancel()
		_building = false
	if _claimed_main_modal:
		_claimed_main_modal = false
		CursorController.release_modal(MODAL_NAME)
		HudLayout.release(MODAL_NAME)


func is_open() -> bool:
	return visible


func _exit_tree() -> void:
	if _took_disable_3d:
		_took_disable_3d = false
		get_tree().root.disable_3d = _prev_disable_3d


# ---------------------------------------------------------------------------
# Build orchestration
# ---------------------------------------------------------------------------

func _begin(force: bool) -> void:
	var refs := _resolve_refs()
	var main: Node = refs["main"]
	if main == null:
		_show_message("Site report needs an active map.")
		return
	var solar_ui: Node = refs["solar_ui"]
	var model: Object = refs["model"]
	var lat := float(main.get("latitude")) if main.get("latitude") != null else 0.0
	var lon := float(main.get("longitude")) if main.get("longitude") != null else 0.0
	var sim_year := _current_sim_year(main)

	var covers := WeatherService.has_full_year(lat, lon)
	var generated := WeatherService.has_method("is_generated_year") \
		and bool(WeatherService.call("is_generated_year", int(WeatherService.effective_year(sim_year))))
	var sig := SiteReportBuilder.signature_for(main, solar_ui, model, sim_year, covers, generated)

	_update_header(main, lat, lon)

	if not force:
		var cached := SiteReportBuilder.load_cached(lat, lon, sim_year, sig)
		if cached != null:
			_data = cached
			_populate()
			_set_progress_visible(false)
			return

	# Need to compute. Ensure weather coverage first (best effort), then build.
	_set_progress_visible(true)
	_progress_bar.value = 0.0
	if covers:
		_start_builder(main, solar_ui, model, sim_year)
	else:
		_progress_lbl.text = "Fetching weather for this site…"
		if WeatherService.has_method("request_weather"):
			WeatherService.call("request_weather", lat, lon, int(WeatherService.effective_year(sim_year)))
		_waiting_weather = true
		_weather_wait_left = WEATHER_WAIT_TIMEOUT_S


func _process(delta: float) -> void:
	if _anim < 1.0:
		_anim = minf(_anim + delta / ANIM_S, 1.0)
		_redraw_charts()
	if not _waiting_weather:
		return
	_weather_wait_left -= delta
	var refs := _resolve_refs()
	var main: Node = refs["main"]
	if main == null:
		_waiting_weather = false
		return
	var lat := float(main.get("latitude")) if main.get("latitude") != null else 0.0
	var lon := float(main.get("longitude")) if main.get("longitude") != null else 0.0
	var covers := WeatherService.has_full_year(lat, lon)
	if covers or _weather_wait_left <= 0.0:
		_waiting_weather = false
		_progress_lbl.text = "Computing site report…"
		_start_builder(main, refs["solar_ui"], refs["model"], _current_sim_year(main))


func _on_weather_ready(_lat: float, _lon: float, _year: int) -> void:
	if not visible or not _waiting_weather:
		return
	_waiting_weather = false
	var refs := _resolve_refs()
	var main: Node = refs["main"]
	if main == null:
		return
	_progress_lbl.text = "Computing site report…"
	_start_builder(main, refs["solar_ui"], refs["model"], _current_sim_year(main))


func _start_builder(main: Node, solar_ui: Node, model: Object, sim_year: int) -> void:
	if _builder == null:
		return
	_building = true
	var soi := get_node_or_null("/root/SoiService")
	var soi_r := float(soi.call("radius_m")) if soi != null and soi.has_method("radius_m") else 0.0
	var soi_a := float(soi.call("area_m2")) if soi != null and soi.has_method("area_m2") else 0.0
	var label := _site_label(main)
	_builder.start(main, solar_ui, model, sim_year, label, soi_r, soi_a)


func _on_build_progress(frac: float) -> void:
	if _progress_bar != null:
		_progress_bar.value = frac


func _on_report_ready(data: SiteReportData) -> void:
	_building = false
	_data = data
	_populate()
	_set_progress_visible(false)


func _on_recompute_pressed() -> void:
	if _building or _waiting_weather:
		return
	_begin(true)


# ---------------------------------------------------------------------------
# Populate (labels + chart redraw)
# ---------------------------------------------------------------------------

func _populate() -> void:
	_refresh_worst_weeks_card()
	_refresh_sun_card()
	if _data == null:
		return
	var d := _data
	var refs := _resolve_refs()
	var main: Node = refs["main"]
	var muted := UITheme.C_TEXT_M.to_html(false)
	_fill_carpets(d)
	var src_txt: String = {"archive": I18n.f("Weather of {year}", {"year": "%d" % d.year}),
		"generated": I18n.f("Generated weather, {year}", {"year": "%d" % d.year}),
		"synthetic": I18n.t("No weather record: estimated")}.get(d.weather_source, d.weather_source)
	_source_chip.text = src_txt
	var chip_col := UITheme.C_INFO
	if d.weather_source == "generated":
		chip_col = UITheme.C_LAVENDER
	elif d.weather_source == "synthetic":
		chip_col = UITheme.C_WARN
	_source_chip.add_theme_color_override("font_color", chip_col)

	# The land, read now (never cached: the player can reshape it).
	_read_site(main, d)
	var rows := SitePotential.assess(d, _hydro_res, _forest_census(main))
	_rating_rows.clear()
	for r_v in rows:
		_rating_rows[str((r_v as Dictionary)["id"])] = r_v
	_verdict.text = _verdict_words(rows)
	if _view != null:
		_view.call("setup", main)
		_view.call("set_report", d, _survey, _hydro_res, _structures)

	# Sun.
	_kwp_stat.text = I18n.f("[b]{kwh}[/b] kWh a year for each kW of panels  ·  they work at [b]{cf}%[/b] of their rating over the year\n[color=#{muted}]Panels facing {way} at {tilt}°, the best fixed angle for this latitude.[/color]", {
		"kwh": "%.0f" % d.solar_kwh_per_kwp, "cf": "%.1f" % (SitePotential.capacity_factor(d.solar_kwh_per_kwp) * 100.0),
		"way": I18n.t("south") if d.latitude >= 0.0 else I18n.t("north"),
		"tilt": "%.0f" % SolarArrayBuilder.default_tilt_deg(d.latitude), "muted": muted})
	_solar_stat.text = I18n.f("[b]{solar_annual_kwh_m2}[/b] kWh/m² a year  ·  [b]{solar_peak_sun_hours}[/b] sun hours a day  ·  long-term average [b]{ghi}[/b] kWh/m² a day ({ghi_zone})", {
		"solar_annual_kwh_m2": "%.0f" % d.solar_annual_kwh_m2,
		"solar_peak_sun_hours": "%.1f" % d.solar_peak_sun_hours,
		"ghi": "%.1f" % d.ghi_climatology_kwh_m2_day,
		"ghi_zone": d.ghi_zone_label,
	})

	# Wind.
	var wref := d.wind_ref_kwh_per_kw
	if d.has_weather and wref.size() >= 3:
		_wind_stat.text = I18n.f("[b]{kwh}[/b] kWh a year for each kW of turbine  ·  it runs at [b]{cf}%[/b] of its rating  ·  mean wind [b]{ms}[/b] m/s at 10 m\n[color=#{muted}]A 1 kW turbine that starts at 3 m/s and reaches its rating at 11 m/s, on open ground. Trees and buildings near the tower lower this.[/color]", {
			"kwh": "%.0f" % wref[SitePotential.WIND_RATING_HUB],
			"cf": "%.0f" % (SitePotential.capacity_factor(wref[SitePotential.WIND_RATING_HUB]) * 100.0),
			"ms": "%.1f" % d.wind_mean_speed_ms, "muted": muted})
	else:
		_wind_stat.text = I18n.f("[color=#{muted}]No wind record for this site yet. Recompute once the weather has loaded.[/color]", {"muted": muted})
	_wind_speed_stat.text = I18n.f("[b]{ms}[/b] m/s over the year, measured 10 m up", {"ms": "%.1f" % d.wind_mean_speed_ms})

	# Water.
	_precip_stat.text = I18n.f("[b]{precip_annual_mm}[/b] mm a year  ·  [b]{precip_wet_days_total}[/b] wet days", {
		"precip_annual_mm": "%.0f" % d.precip_annual_mm,
		"precip_wet_days_total": "%d" % d.precip_wet_days_total,
	})
	_profile_stat.text = _profile_words()
	_hydro_stat.text = _hydro_words(d)

	# Biomass.
	_biomass = SitePotential.biomass(d.temp_annual_mean_c, d.precip_annual_mm) if d.has_weather else {"known": false}
	if bool(_biomass.get("known", false)):
		var forest := _forest_census(main)
		var trees := int(forest.get("trees", 0))
		_biomass_stat.text = I18n.f("The climate grows about [b]{npp}[/b] tonnes of dry plant matter a hectare a year; growth is held back by [b]{limit}[/b]. Taking a quarter of it as fuel gives [b]{fuel}[/b] t, about [b]{heat}[/b] MWh of heat.{trees}\n[color=#{muted}]An estimate from the year's mean temperature and rainfall (Miami model, Lieth 1975). Soil and what is planted decide the rest.[/color]", {
			"npp": "%.1f" % float(_biomass["npp_t_ha"]), "limit": I18n.t(str(_biomass["limit"])),
			"fuel": "%.1f" % float(_biomass["fuel_t_ha"]), "heat": "%.1f" % float(_biomass["heat_mwh_ha"]),
			"trees": (" " + I18n.f("{n} stand within the site now.", {"n": UiText.count(trees, "tree")})) if trees > 0 else "",
			"muted": muted})
	else:
		_biomass_stat.text = I18n.f("[color=#{muted}]No climate record for this site yet.[/color]", {"muted": muted})

	# Climate.
	_temp_stat.text = I18n.f("mean [b]{temp_annual_mean_c}[/b] °C  ·  from [b]{temp_annual_min_c}[/b] to [b]{temp_annual_max_c}[/b] °C", {
		"temp_annual_mean_c": "%.1f" % d.temp_annual_mean_c,
		"temp_annual_min_c": "%.0f" % d.temp_annual_min_c,
		"temp_annual_max_c": "%.0f" % d.temp_annual_max_c,
	})

	_fill_built(d, refs)

	_footnote_lbl.text = I18n.f("Worked out from the weather of {year} at {where}. Ratings compare this site with others: they are for a kilowatt installed, not for what is installed here. Hydro and biomass are estimates from the terrain and the climate. Installed solar uses the site's own panel angles and ignores shade from terrain.", {
		"year": "%d" % d.year, "where": SitePrivacy.coords(d.latitude, d.longitude)})

	_anim = 0.0
	_redraw_charts()


## Terrain, water and what is built, read from the world as it is now.
func _read_site(main: Node, d: SiteReportData) -> void:
	_survey = {}
	_hydro_res = {"known": false}
	_structures = []
	if main == null:
		return
	var loader: Node = main.find_child("TerrainLoader", true, false)
	var centre: Vector2 = SiteCentre.xz(main)
	var radius := float(_view.call("radius_m")) if _view != null else 0.0
	if radius <= 0.0:
		radius = clampf(d.soi_radius_m, 120.0, 1500.0) if d.soi_radius_m > 0.0 else 300.0
	if loader != null and loader.has_method("ground_height_at"):
		_survey = SiteHydroSurvey.survey(loader, centre, radius)
		_hydro_res = SitePotential.hydro(_survey, d.precip_annual_mm)
	_structures = _collect_structures(loader, _resolve_refs()["model"], centre)


func _forest_census(main: Node) -> Dictionary:
	if main == null or _survey.is_empty():
		return {}
	var loader: Node = main.find_child("TerrainLoader", true, false)
	if loader == null or not loader.has_method("forest_census_within"):
		return {}
	var c: Vector2 = _survey.get("centre", Vector2.ZERO)
	return loader.call("forest_census_within", c.x, c.y, float(_survey.get("radius_m", 300.0)))


## Placed structures (plants, crates and stowed things left out) and the graph's
## placed machines, as pins for the site view: [{x, z, label, color, group}].
func _collect_structures(loader: Node, model: Object, centre: Vector2) -> Array:
	var out: Array = []
	if loader != null and loader.has_method("placed_prop_records"):
		for rec_v in loader.call("placed_prop_records"):
			if rec_v is not Dictionary:
				continue
			var rec: Dictionary = rec_v
			var mid := str(rec.get("model_id", ""))
			if mid.is_empty() or bool(rec.get("packed", false)) or bool(loader.call("prop_is_plant", mid)):
				continue
			if not str(rec.get("stowed_in", "")).is_empty() or rec.has("mount_host"):
				continue
			var entry: Dictionary = ModelCatalog.find(mid)
			var cat := str(entry.get("category", "structures"))
			var label := str(rec.get("label", ""))
			if label.is_empty():
				label = str(entry.get("label", UiText.from_id(mid)))
			var col := UITheme.C_PRIMARY
			var group := "Structures"
			if cat == "vehicles":
				col = UITheme.C_LAVENDER
				group = "Vehicles"
			elif cat == "tools":
				col = UITheme.C_GOLD
				group = "Machines and equipment"
			elif mid.contains("pv") or mid.contains("solar") or mid.contains("linkage"):
				col = UITheme.C_GOLD
				group = "Solar"
			out.append({"x": float(rec.get("x", 0.0)), "z": float(rec.get("z", 0.0)), "label": label,
				"color": col, "group": group})
	if model != null:
		for it_v in GraphNesting.walk_items(model, "root"):
			var it: Dictionary = it_v
			if not str(it.get("bound_prop_id", (it.get("specs", {}) as Dictionary).get("bound_prop_id", ""))).is_empty():
				continue
			if not it.has("site_x_m") or not it.has("site_z_m"):
				continue
			var t := str(it.get("type", ""))
			if t in ["compound", "resource", "pbi"] or bool(it.get("virtual", false)):
				continue
			var nm := str(it.get("name", ""))
			out.append({"x": centre.x + float(it["site_x_m"]), "z": centre.y + float(it["site_z_m"]),
				"label": nm if not nm.is_empty() else UiText.from_id(t).capitalize(), "color": UITheme.C_GREEN, "group": "On the systems graph"})
	return out


func _verdict_words(rows: Array) -> String:
	var best: Dictionary = {}
	for r_v in rows:
		var r: Dictionary = r_v
		if int(r.get("rating", -1)) < 0:
			continue
		if best.is_empty() or float(r["score"]) > float(best["score"]):
			best = r
	if best.is_empty():
		return I18n.t("Not enough is known about this site yet to rate it.")
	var col := SitePotential.rating_color(int(best["rating"])).to_html(false)
	return I18n.f("This site's strongest source is [b][color=#{col}]{name}[/color][/b]. Click a rating to see why.", {
		"col": col, "name": I18n.t(str(best["name"])).to_lower()})


func _profile_words() -> String:
	var muted := UITheme.C_TEXT_M.to_html(false)
	if not bool(_survey.get("known", false)):
		return I18n.f("[color=#{muted}]No terrain to read on this map.[/color]", {"muted": muted})
	return I18n.f("[b]{relief}[/b] m between the highest and lowest ground within {r} m of the site  ·  average slope [b]{slope}%[/b]", {
		"relief": "%.0f" % float(_survey["relief_m"]), "r": "%.0f" % float(_survey["radius_m"]),
		"slope": "%.0f" % float(_survey["mean_slope_pct"])})


func _hydro_words(d: SiteReportData) -> String:
	var muted := UITheme.C_TEXT_M.to_html(false)
	if not bool(_hydro_res.get("known", false)):
		return I18n.f("[color=#{muted}]No terrain to read on this map.[/color]", {"muted": muted})
	var lines: Array[String] = []
	var streams: Array = _hydro_res["streams"]
	if streams.is_empty():
		lines.append(I18n.t("[b]Streams[/b]: none mapped inside the site."))
	else:
		lines.append(I18n.f("[b]Streams[/b]: {n} cross the site. The best one, piped down its whole fall, gives about [b]{w}[/b] all year. The site is rated on that one: a stream's water is also in the stream it joins.", {
			"n": "%d" % streams.size(), "w": UiText.num(float(_hydro_res["stream_w"]), "W")}))
		for i in mini(streams.size(), 4):
			var s: Dictionary = streams[i]
			lines.append(I18n.f("    {name}: falls [b]{drop}[/b] m over {len} m, about {q} L/s on average → [b]{w}[/b] ({kwh} kWh a year)", {
				"name": str(s["name"]), "drop": "%.1f" % float(s["drop_m"]), "len": "%.0f" % float(s["length_m"]),
				"q": "%.1f" % float(s["q_lps"]), "w": UiText.num(float(s["power_w"]), "W"),
				"kwh": UiText.thousands(roundi(float(s["kwh_year"])))}))
	var bodies: Array = _hydro_res["bodies"]
	if bodies.is_empty():
		lines.append(I18n.t("[b]Water held above the site[/b]: none found near by."))
	else:
		lines.append(I18n.f("[b]Water held above the site[/b]: {n} found, holding about [b]{kwh}[/b] kWh if run down to the site's low point.", {
			"n": UiText.count(bodies.size(), "body", "bodies"), "kwh": UiText.thousands(roundi(float(_hydro_res["stored_kwh"])))}))
		for i in mini(bodies.size(), 4):
			var b: Dictionary = bodies[i]
			lines.append(I18n.f("    {name}: [b]{head}[/b] m above the low point, {area} m² of surface, {dist} m away → {kwh} kWh stored{est}", {
				"name": str(b["label"]), "head": "%.0f" % float(b["head_m"]),
				"area": UiText.thousands(roundi(float(b["area_m2"]))), "dist": "%.0f" % float(b["dist_m"]),
				"kwh": UiText.thousands(roundi(float(b["kwh"]))),
				"est": I18n.t(" (depth estimated)") if bool(b.get("volume_estimated", false)) else ""}))
	lines.append(I18n.f("[b]Rain on the site[/b]: a quarter of {mm} mm runs off, {q} L/s on average; caught and dropped half the site's fall it gives [b]{w}[/b] ({kwh} kWh a year).", {
		"mm": "%.0f" % d.precip_annual_mm, "q": "%.2f" % float(_hydro_res["runoff_lps"]),
		"w": UiText.num(float(_hydro_res["runoff_w"]), "W"),
		"kwh": UiText.thousands(roundi(float(_hydro_res["runoff_kwh_year"])))}))
	lines.append(I18n.f("[color=#{muted}]Estimates: turbine, pipe and generator together turn half the water's energy into electricity; flow is the year's average, so a stream that dries in summer makes less then.[/color]", {"muted": muted}))
	return "\n".join(lines)


## The systems and structures section.
func _fill_built(d: SiteReportData, refs: Dictionary) -> void:
	var solar_ui: Node = refs["solar_ui"]
	var batt := float(solar_ui.get("BATTERY_CAPACITY_KWH")) if solar_ui != null and solar_ui.get("BATTERY_CAPACITY_KWH") != null else 0.0
	var groups: Dictionary = {}
	var order: Array = []
	for s_v in _structures:
		var g := str((s_v as Dictionary).get("group", "Structures"))
		if not groups.has(g):
			groups[g] = {}
			order.append(g)
		var lbl := str((s_v as Dictionary).get("label", ""))
		(groups[g] as Dictionary)[lbl] = int((groups[g] as Dictionary).get(lbl, 0)) + 1
	_built_tiles.set_tiles([
		{"caption": "Solar installed", "value": UiText.num(d.pv_peak_kw * 1000.0, "W") if d.pv_peak_kw > 0.0 else "None"},
		{"caption": "Solar made a year", "value": ("%s kWh" % UiText.thousands(roundi(d.pv_annual_kwh))) if d.pv_peak_kw > 0.0 else "None"},
		{"caption": "Wind installed", "value": UiText.num(d.wind_rated_kw * 1000.0, "W") if d.wind_turbine_count > 0 else "None"},
		{"caption": "Hydro turbines", "value": ("%d" % d.hydro_count) if d.hydro_count > 0 else "None"},
		{"caption": "Battery", "value": ("%.1f kWh" % batt) if batt > 0.0 else "None"},
		{"caption": "Structures placed", "value": "%d" % _structures.size()},
	])
	var muted := UITheme.C_TEXT_M.to_html(false)
	var total := d.pv_annual_kwh + d.wind_annual_kwh + d.hydro_annual_kwh
	if total > 0.0:
		var parts: Array[String] = []
		if d.pv_peak_kw > 0.0:
			parts.append(I18n.f("solar [b]{kwh}[/b] kWh ({n}, tilt {tilt}°, working at {cf}% of rating)", {
				"kwh": UiText.thousands(roundi(d.pv_annual_kwh)), "n": UiText.count(d.pv_panel_count, "panel"),
				"tilt": "%.0f" % d.pv_panel_tilt_deg, "cf": "%.1f" % (d.pv_capacity_factor * 100.0)}))
		if d.wind_turbine_count > 0:
			parts.append(I18n.f("wind [b]{kwh}[/b] kWh ({n})", {"kwh": UiText.thousands(roundi(d.wind_annual_kwh)),
				"n": UiText.count(d.wind_turbine_count, "turbine")}))
		if d.hydro_count > 0:
			parts.append(I18n.f("hydro [b]{kwh}[/b] kWh ({n})", {"kwh": UiText.thousands(roundi(d.hydro_annual_kwh)),
				"n": UiText.count(d.hydro_count, "turbine")}))
		_made_stat.text = I18n.f("[b]{total}[/b] kWh a year: {parts}", {"total": UiText.thousands(roundi(total)), "parts": "  ·  ".join(parts)})
	else:
		_made_stat.text = I18n.f("[color=#{muted}]Nothing on the site makes power yet. The ratings above say what would do best here.[/color]", {"muted": muted})
	if order.is_empty():
		_built_stat.text = I18n.f("[color=#{muted}]Nothing is placed on the site yet.[/color]", {"muted": muted})
	else:
		var lines: Array[String] = []
		for g in order:
			var names: Array[String] = []
			var gd: Dictionary = groups[g]
			var keys := gd.keys()
			for i in mini(keys.size(), 8):
				var n := int(gd[keys[i]])
				names.append(("%d × %s" % [n, keys[i]]) if n > 1 else str(keys[i]))
			if keys.size() > 8:
				names.append(I18n.f("and {n} more", {"n": "%d" % (keys.size() - 8)}))
			lines.append("[b]%s[/b]: %s" % [I18n.t(str(g)), ", ".join(names)])
		_built_stat.text = "\n".join(lines)


func _redraw_charts() -> void:
	for cv in [_kwp_canvas, _solar_canvas, _wind_canvas, _hub_canvas, _wind_speed_canvas, _profile_canvas,
			_precip_canvas, _biomass_canvas, _temp_canvas, _made_canvas]:
		if cv != null:
			(cv as Control).queue_redraw()
	for c in _rating_cards.values():
		(c as Control).queue_redraw()


# ---------------------------------------------------------------------------
# For checks
# ---------------------------------------------------------------------------

func ratings() -> Dictionary:
	return _rating_rows


func site_view() -> Control:
	return _view


func hydro_result() -> Dictionary:
	return _hydro_res


func survey() -> Dictionary:
	return _survey


# ---------------------------------------------------------------------------
# Chart draw callbacks
# ---------------------------------------------------------------------------

func _font() -> Font:
	return ThemeDB.fallback_font


## The month a monthly chart highlights: the one under the pointer, else the
## one picked in the site view.
func _month_of(canvas: Control) -> int:
	var h := _hover_of(canvas)
	return h if h >= 0 else _sel_month


func _draw_kwp() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_monthly_bars(_kwp_canvas, _data.solar_monthly_kwh_per_kwp,
		UITheme.C_GOLD, "kWh/kW", _font(), _month_of(_kwp_canvas), "%.0f", _anim)


func _draw_solar() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_monthly_bars(_solar_canvas, _data.solar_monthly_kwh_m2,
		UITheme.C_GOLD.darkened(0.18), "kWh/m²", _font(), _month_of(_solar_canvas), "%.0f", _anim)


func _draw_wind() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_monthly_bars(_wind_canvas, _data.wind_ref_monthly_kwh_per_kw,
		UITheme.C_LAVENDER, "kWh/kW", _font(), _month_of(_wind_canvas), "%.0f", _anim)


func _draw_hubs() -> void:
	if _data == null or _data.wind_ref_kwh_per_kw.size() < 3:
		return
	var rows: Array = []
	for i in SitePotential.WIND_REF_HUBS.size():
		rows.append({"label": I18n.f("{m} m tower", {"m": "%d" % int(SitePotential.WIND_REF_HUBS[i])}),
			"value": _data.wind_ref_kwh_per_kw[i],
			"color": UITheme.C_LAVENDER if i == SitePotential.WIND_RATING_HUB else UITheme.C_LAVENDER.darkened(0.3)})
	SiteReportCharts.draw_named_bars(_hub_canvas, rows, "kWh/kW", _font(), _anim)


func _draw_wind_speed() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_monthly_bars(_wind_speed_canvas, _data.wind_monthly_mean_ms,
		UITheme.C_LAVENDER.darkened(0.2), "m/s", _font(), _month_of(_wind_speed_canvas), "%.1f", _anim)


func _draw_profile() -> void:
	var prof: PackedVector2Array = _survey.get("profile", PackedVector2Array())
	if prof.size() < 2:
		return
	SiteReportCharts.draw_profile(_profile_canvas, prof, _font(), _profile_hover_x, _anim)


func _draw_precip() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_monthly_bars(_precip_canvas, _data.precip_monthly_mm,
		Color(0.25, 0.55, 1.0, 1.0), "mm", _font(), _month_of(_precip_canvas), "%.0f", _anim)


func _draw_biomass() -> void:
	if not bool(_biomass.get("known", false)):
		return
	SiteReportCharts.draw_named_bars(_biomass_canvas, [
		{"label": "Plant growth", "value": float(_biomass["npp_t_ha"]), "color": UITheme.C_GREEN},
		{"label": "Taken as fuel", "value": float(_biomass["fuel_t_ha"]), "color": UITheme.C_GREEN.darkened(0.3)},
	], "t", _font(), _anim, "%.1f")


func _draw_temp() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_temp_band(_temp_canvas, _data.temp_monthly_mean_c,
		_data.temp_monthly_min_c, _data.temp_monthly_max_c, _font(), _month_of(_temp_canvas))


func _draw_made() -> void:
	if _data == null:
		return
	var series: Array = []
	if _data.pv_peak_kw > 0.0:
		series.append({"label": "Solar", "color": UITheme.C_GOLD, "values": _data.pv_monthly_kwh})
	if _data.wind_turbine_count > 0:
		series.append({"label": "Wind", "color": UITheme.C_LAVENDER, "values": _data.wind_monthly_kwh})
	if _data.hydro_count > 0:
		series.append({"label": "Hydro", "color": Color(0.25, 0.55, 1.0), "values": _data.hydro_monthly_kwh})
	if series.is_empty():
		return
	SiteReportCharts.draw_stacked_months(_made_canvas, series, "kWh", _font(), _month_of(_made_canvas), _anim)


# ---------------------------------------------------------------------------
# Hover interactivity
# ---------------------------------------------------------------------------

func _hover_of(canvas: Control) -> int:
	if canvas == null:
		return -1
	return int(_hover.get(canvas.get_instance_id(), -1))


func _on_canvas_input(event: InputEvent, canvas: Control) -> void:
	if event is not InputEventMouseMotion:
		return
	var mm := event as InputEventMouseMotion
	var idx: int
	if canvas == _profile_canvas:
		_profile_hover_x = mm.position.x
		canvas.queue_redraw()
		return
	if canvas == _sun_canvas:
		idx = SiteReportCharts.light_band_at(canvas, mm.position.x)
	else:
		idx = _month_at_x(canvas, mm.position.x)
	var key := canvas.get_instance_id()
	if int(_hover.get(key, -1)) != idx:
		_hover[key] = idx
		canvas.queue_redraw()


func _on_canvas_exit(canvas: Control) -> void:
	if canvas == _profile_canvas:
		_profile_hover_x = -1.0
		canvas.queue_redraw()
		return
	var key := canvas.get_instance_id()
	if int(_hover.get(key, -1)) != -1:
		_hover[key] = -1
		canvas.queue_redraw()


func _month_at_x(canvas: Control, x: float) -> int:
	var pad := 6.0
	var plot_w := canvas.size.x - pad * 2.0
	if plot_w <= 0.0:
		return -1
	var rel := x - pad
	if rel < 0.0 or rel > plot_w:
		return -1
	return clampi(int(rel / (plot_w / 12.0)), 0, 11)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

## The "Worst weeks" card: WorstWeek words the three windows of the loaded
## year; this only shows them. No loaded year = a plain note, no fetch.
func _refresh_worst_weeks_card() -> void:
	if _worst_week_stat == null:
		return
	var sc := WorstWeek.scorecard(WeatherService.loaded_year_series())
	var muted := UITheme.C_TEXT_M.to_html(false)
	var lines: Array[String] = []
	if bool(sc["loaded"]):
		lines.append("[color=#%s]%s[/color]" % [muted, str(sc["heading"])])
	lines.append_array(sc["lines"])
	_worst_week_stat.text = "\n".join(lines)


## The year's hourly PV and temperature as carpet plots (CarpetPlot).
func _fill_carpets(d: SiteReportData) -> void:
	if _carpet_pv == null:
		return
	const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	var ticks: Array = []
	var day_label := func(day: int) -> String:
		var md := SiteReportMetrics.month_day_from_doy(day)
		return "%s %d" % [MONTHS[clampi(md.x - 1, 0, 11)], md.y]
	for doy in 365:
		var md2 := SiteReportMetrics.month_day_from_doy(doy)
		if md2.y == 1:
			ticks.append([doy, MONTHS[clampi(md2.x - 1, 0, 11)]])
	var days := floori(mini(d.hourly_pv_kw.size(), d.hourly_temp_c.size()) / 24.0)
	if days <= 0:
		_carpet_pv.set_data(PackedFloat32Array(), 0)
		_carpet_temp.set_data(PackedFloat32Array(), 0)
		_carpet_note.text = "Recompute to see the year hour by hour."
		return
	_carpet_pv.set_data(d.hourly_pv_kw, days, {"ramp": "sun", "ticks": ticks, "day_label": day_label,
		"fmt": func(v: float) -> String: return UiText.num(v * 1000.0, "W")})
	var tr := PatternData.finite_range(d.hourly_temp_c)
	var mid := 0.5 * (tr.x + tr.y) if not is_nan(tr.x) else 15.0
	# Temperature as a diverging scale round the year's middle: blue colder,
	# red warmer (the carpet's diverging pair is red for low; flip the sign).
	var flipped := PackedFloat32Array()
	flipped.resize(d.hourly_temp_c.size())
	for i in d.hourly_temp_c.size():
		flipped[i] = mid - float(d.hourly_temp_c[i])
	_carpet_temp.set_data(flipped, days, {"ramp": "diverging", "ticks": ticks, "day_label": day_label,
		"fmt": func(v: float) -> String: return "%.0f °C" % (mid - v)})
	_carpet_note.text = ("Each column is a day, midnight at the top. Light = the array making the " +
		"most; the dark band is night, and how wide it is through the year is the length of the day.")


func _resolve_refs() -> Dictionary:
	var main := _main_node
	if main == null:
		main = get_tree().current_scene
	var solar_ui: Node = null
	var sgv: Node = null
	if main != null:
		solar_ui = main.get_node_or_null("UILayer/SolarUI")
		sgv = ServiceLocator.graph()
	var model: Object = null
	if sgv != null and "model" in sgv:
		model = sgv.get("model")
	return {"main": main, "solar_ui": solar_ui, "model": model, "sgv": sgv}


func _current_sim_year(main: Node) -> int:
	var y: Variant = main.get("year")
	if y != null:
		return int(y)
	return int(Time.get_date_dict_from_system().year)


func _site_label(main: Node) -> String:
	var lat := float(main.get("latitude")) if main.get("latitude") != null else 0.0
	var lon := float(main.get("longitude")) if main.get("longitude") != null else 0.0
	# Prefer the persisted place label from location_prefs.cfg.
	if main.has_method("_location_prefs_section"):
		var cfg := ConfigFile.new()
		if cfg.load("user://location_prefs.cfg") == OK:
			var section := str(main.call("_location_prefs_section"))
			var lbl := str(cfg.get_value(section, "label", ""))
			if not lbl.is_empty():
				return lbl
	return "%.4f, %.4f" % [lat, lon]


func _update_header(main: Node, lat: float, lon: float) -> void:
	if _header_lbl == null:
		return
	var label := _site_label(main)
	_header_lbl.text = I18n.f("Site Report: {label}", {"label": SitePrivacy.place(label)})
	_sub_lbl.text = SitePrivacy.coords(lat, lon)


func _show_message(msg: String) -> void:
	_set_progress_visible(true)
	_progress_bar.visible = false
	_progress_lbl.text = msg


func _set_progress_visible(v: bool) -> void:
	if _progress_overlay != null:
		_progress_overlay.visible = v
	if _progress_bar != null:
		_progress_bar.visible = v


func _on_backdrop_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			close()
