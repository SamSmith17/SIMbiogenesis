extends Control

## Site Report — interactive, site-specific infographic modal.
##
## Opened from the timeline toolbar (📊) or the `toggle_site_report` key. Computes
## a full representative year of month-by-month site analysis (solar radiation,
## PV potential of the current graph, windrose + wind energy, rainflow, and
## temperature) via SiteReportBuilder (async, chunked, disk-cached), then paints
## it into a scrollable set of cards using SiteReportCharts.
##
## Structure follows record_book_panel.gd (added to the parent CanvasLayer so the
## modal isn't clipped by the timeline bar; CursorController.request_modal to
## release the mouse).

const MONTHS := SiteReportMetrics.MONTH_ABBR
const MODAL_NAME := "site_report"
const WEATHER_WAIT_TIMEOUT_S := 10.0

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
var _wind_rose_canvas: Control = null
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
var _packing_stat: RichTextLabel = null
var _site_now_stat: RichTextLabel = null
var _time_use_bars: TimeUseBars = null
var _time_use_stat: RichTextLabel = null
var _worst_week_stat: RichTextLabel = null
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
	_header_lbl.text = "📊 Site Report"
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
	refresh_btn.text = "⟳ Recompute"
	refresh_btn.focus_mode = Control.FOCUS_NONE
	refresh_btn.tooltip_text = "Discard the cached report and recompute for the current site + graph."
	UITheme.style_button(refresh_btn)
	refresh_btn.pressed.connect(_on_recompute_pressed)
	hbox.add_child(refresh_btn)

	_export_btn = Button.new()
	_export_btn.text = "📷 PNG"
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
		_export_btn.text = "📷 failed"
	else:
		_export_btn.text = "📷 " + path.get_file()
		print("SiteReport: exported %s (%d x %d)" % [ProjectSettings.globalize_path(path), out.get_width(), out.get_height()])
	get_tree().create_timer(4.0).timeout.connect(func() -> void:
		if is_instance_valid(_export_btn):
			_export_btn.text = "📷 PNG")


func _build_cards(parent: VBoxContainer) -> void:
	# Solar resource + PV potential side by side.
	var row1 := HBoxContainer.new()
	row1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row1.add_theme_constant_override("separation", UITheme.SPACE_MD)
	parent.add_child(row1)
	_solar_canvas = Control.new()
	_solar_stat = _mk_stat()
	_add_card(row1, "☀ Solar Radiation Resource", _solar_canvas, _solar_stat, _draw_solar)
	_pv_canvas = Control.new()
	_pv_stat = _mk_stat()
	_add_card(row1, "🔆 PV Potential (current graph)", _pv_canvas, _pv_stat, _draw_pv)

	_build_sun_card(parent)

	# Wind rose + wind energy.
	var row2 := HBoxContainer.new()
	row2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row2.add_theme_constant_override("separation", UITheme.SPACE_MD)
	parent.add_child(row2)
	_wind_rose_canvas = Control.new()
	var rose_stat := _mk_stat()
	_add_card(row2, "🧭 Wind Rose", _wind_rose_canvas, rose_stat, _draw_windrose, 190)
	_wind_canvas = Control.new()
	_wind_stat = _mk_stat()
	_add_card(row2, "🌀 Wind Energy Potential", _wind_canvas, _wind_stat, _draw_wind, 190)

	# Rainflow + temperature.
	var row3 := HBoxContainer.new()
	row3.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row3.add_theme_constant_override("separation", UITheme.SPACE_MD)
	parent.add_child(row3)
	_precip_canvas = Control.new()
	_precip_stat = _mk_stat()
	_add_card(row3, "🌧 Rainflow (precipitation)", _precip_canvas, _precip_stat, _draw_precip)
	_temp_canvas = Control.new()
	_temp_stat = _mk_stat()
	_add_card(row3, "🌡 Temperature", _temp_canvas, _temp_stat, _draw_temp)

	# Hydro (hidden unless the graph has hydro items).
	var row4 := HBoxContainer.new()
	row4.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row4)
	_hydro_canvas = Control.new()
	_hydro_stat = _mk_stat()
	_hydro_card = _add_card(row4, "💧 Hydro Potential (current graph)", _hydro_canvas, _hydro_stat, _draw_hydro)
	_hydro_card.visible = false

	# The year hour by hour (carpet plots): a column per day, midnight at the
	# top, so the seasons read across and the daily rhythm down.
	var row_c := HBoxContainer.new()
	row_c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_c.add_theme_constant_override("separation", UITheme.SPACE_SM)
	parent.add_child(row_c)
	for spec in [["🔆 PV output, hour by hour", "pv"], ["🌡 Temperature, hour by hour", "temp"]]:
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_stylebox_override("panel", UITheme.card_style())
		row_c.add_child(card)
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", UITheme.SPACE_XS)
		card.add_child(vb)
		var t := Label.new()
		t.text = str(spec[0])
		t.add_theme_color_override("font_color", UITheme.C_TEXT)
		t.add_theme_font_size_override("font_size", UITheme.FONT_MD)
		vb.add_child(t)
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

	# Packing & logistics (PACKING_PLAN.md Phase 2) — text-only card computed
	# LIVE at populate time from the current graph + placed props (cheap
	# greedy solve), deliberately outside the cached report pipeline so a
	# graph edit never serves a stale packing verdict.
	var row5 := HBoxContainer.new()
	row5.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row5)
	var pack_card := PanelContainer.new()
	pack_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pack_card.add_theme_stylebox_override("panel", UITheme.card_style())
	row5.add_child(pack_card)
	var pack_vb := VBoxContainer.new()
	pack_vb.add_theme_constant_override("separation", UITheme.SPACE_XS)
	pack_card.add_child(pack_vb)
	var pack_title := Label.new()
	pack_title.text = "📦 Packing & Logistics — will it fit?"
	pack_title.add_theme_color_override("font_color", UITheme.C_TEXT)
	pack_title.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	pack_vb.add_child(pack_title)
	_packing_stat = _mk_stat()
	pack_vb.add_child(_packing_stat)
	var lab_btn := Button.new()
	lab_btn.text = "🧳 Open Packing Lab…"
	lab_btn.focus_mode = Control.FOCUS_NONE
	lab_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	lab_btn.pressed.connect(_open_packing_lab)
	pack_vb.add_child(lab_btn)

	# The site as it stands: people and camps, the ponds, labour, cost —
	# everything the year-round charts above do not carry. Live at populate
	# time, like the packing card.
	var row6 := HBoxContainer.new()
	row6.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row6)
	var now_card := PanelContainer.new()
	now_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	now_card.add_theme_stylebox_override("panel", UITheme.card_style())
	row6.add_child(now_card)
	var now_vb := VBoxContainer.new()
	now_vb.add_theme_constant_override("separation", UITheme.SPACE_XS)
	now_card.add_child(now_vb)
	var now_title := Label.new()
	now_title.text = "🏕 The site now — people, water, labour, cost"
	now_title.add_theme_color_override("font_color", UITheme.C_TEXT)
	now_title.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	now_vb.add_child(now_title)
	_site_now_stat = _mk_stat()
	now_vb.add_child(_site_now_stat)
	# How the community spends its time (NpcTimeUse), live like the card above.
	var tu_card := PanelContainer.new()
	tu_card.name = "TimeUseCard"
	tu_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tu_card.add_theme_stylebox_override("panel", UITheme.card_style())
	parent.add_child(tu_card)
	var tu_vb := VBoxContainer.new()
	tu_vb.add_theme_constant_override("separation", UITheme.SPACE_XS)
	tu_card.add_child(tu_vb)
	var tu_title := Label.new()
	tu_title.text = "🕑 Time use — how the people here spend their days"
	tu_title.add_theme_color_override("font_color", UITheme.C_TEXT)
	tu_title.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	tu_vb.add_child(tu_title)
	_time_use_stat = _mk_stat()
	tu_vb.add_child(_time_use_stat)
	_time_use_bars = TimeUseBars.new()
	_time_use_bars.mode = "groups"
	tu_vb.add_child(_time_use_bars)

	# The worst weeks of the weather year already loaded (WorstWeek, F-009
	# slice 2): reads WeatherService, never starts a fetch, runs no design.
	var ww_card := PanelContainer.new()
	ww_card.name = "WorstWeeksCard"
	ww_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ww_card.add_theme_stylebox_override("panel", UITheme.card_style())
	parent.add_child(ww_card)
	var ww_vb := VBoxContainer.new()
	ww_vb.add_theme_constant_override("separation", UITheme.SPACE_XS)
	ww_card.add_child(ww_vb)
	var ww_title := Label.new()
	ww_title.text = "🌦 Worst weeks"
	ww_title.add_theme_color_override("font_color", UITheme.C_TEXT)
	ww_title.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	ww_vb.add_child(ww_title)
	_worst_week_stat = _mk_stat()
	ww_vb.add_child(_worst_week_stat)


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
	hint.text = "Analyzing a full year of hourly weather + physics for this site."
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
	_begin(false)


func close() -> void:
	visible = false
	_waiting_weather = false
	set_process(false)
	if _builder != null and _builder.is_building():
		_builder.cancel()
		_building = false
	if _claimed_main_modal:
		_claimed_main_modal = false
		CursorController.release_modal(MODAL_NAME)
		HudLayout.release(MODAL_NAME)


func is_open() -> bool:
	return visible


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
		set_process(true)


func _process(delta: float) -> void:
	if not _waiting_weather:
		set_process(false)
		return
	_weather_wait_left -= delta
	var refs := _resolve_refs()
	var main: Node = refs["main"]
	if main == null:
		_waiting_weather = false
		set_process(false)
		return
	var lat := float(main.get("latitude")) if main.get("latitude") != null else 0.0
	var lon := float(main.get("longitude")) if main.get("longitude") != null else 0.0
	var covers := WeatherService.has_full_year(lat, lon)
	if covers or _weather_wait_left <= 0.0:
		_waiting_weather = false
		set_process(false)
		_progress_lbl.text = "Computing site report…"
		_start_builder(main, refs["solar_ui"], refs["model"], _current_sim_year(main))


func _on_weather_ready(_lat: float, _lon: float, _year: int) -> void:
	if not visible or not _waiting_weather:
		return
	_waiting_weather = false
	set_process(false)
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
	_refresh_packing_card()
	_refresh_site_now_card()
	_refresh_time_use_card()
	_refresh_worst_weeks_card()
	_refresh_sun_card()
	if _data == null:
		return
	var d := _data
	_fill_carpets(d)
	var src_txt: String = {"archive": I18n.f("🌎 Archive {year}", {"year": "%d" % d.year}),
		"generated": I18n.f("🔮 Generated {year}", {"year": "%d" % d.year}),
		"synthetic": "🔄 Synthetic"}.get(d.weather_source, d.weather_source)
	_source_chip.text = src_txt
	var chip_col := UITheme.C_INFO
	if d.weather_source == "generated":
		chip_col = UITheme.C_LAVENDER
	elif d.weather_source == "synthetic":
		chip_col = UITheme.C_WARN
	_source_chip.add_theme_color_override("font_color", chip_col)

	# Solar resource.
	_solar_stat.text = I18n.f("[b]{solar_annual_kwh_m2}[/b] kWh/m²·yr   ·   [b]{solar_peak_sun_hours}[/b] peak-sun-h/day   ·   climatology [b]{ghi_climatology_kwh_m2_day}[/b] kWh/m²·day ({ghi_zone})", {
		"solar_annual_kwh_m2": "%.0f" % d.solar_annual_kwh_m2,
		"solar_peak_sun_hours": "%.1f" % d.solar_peak_sun_hours,
		"ghi_climatology_kwh_m2_day": "%.1f" % d.ghi_climatology_kwh_m2_day,
		"ghi_zone": d.ghi_zone_label,
	})

	# PV.
	if d.pv_peak_kw > 0.0:
		_pv_stat.text = I18n.f("[b]{pv_annual_kwh}[/b] kWh/yr  ·  [b]{pv_peak_kw}[/b] kWp ({pv_panel_count})  ·  capacity factor [b]{pv_capacity_factor}%[/b]  ·  tilt {pv_panel_tilt_deg}° az {pv_panel_azimuth_deg}°", {
			"pv_annual_kwh": "%.0f" % d.pv_annual_kwh,
			"pv_peak_kw": "%.1f" % d.pv_peak_kw,
			"pv_panel_count": UiText.count(d.pv_panel_count, "panel"),
			"pv_capacity_factor": "%.1f" % (d.pv_capacity_factor * 100.0),
			"pv_panel_tilt_deg": "%.0f" % d.pv_panel_tilt_deg,
			"pv_panel_azimuth_deg": "%.0f" % d.pv_panel_azimuth_deg,
		})
	else:
		_pv_stat.text = "[color=#8090a8]No PV panels in the current graph — add panels to see production potential.[/color]"

	# Wind.
	if d.wind_turbine_count > 0:
		_wind_stat.text = I18n.f("[b]{wind_annual_kwh}[/b] kWh/yr  ·  {wind_turbine_count}, [b]{wind_rated_kw}[/b] kW rated  ·  capacity factor [b]{wind_capacity_factor}%[/b]  ·  mean wind [b]{wind_mean_speed_ms}[/b] m/s", {
			"wind_annual_kwh": "%.0f" % d.wind_annual_kwh,
			"wind_turbine_count": UiText.count(d.wind_turbine_count, "turbine"),
			"wind_rated_kw": "%.1f" % d.wind_rated_kw,
			"wind_capacity_factor": "%.1f" % (d.wind_capacity_factor * 100.0),
			"wind_mean_speed_ms": "%.1f" % d.wind_mean_speed_ms,
		})
	else:
		_wind_stat.text = I18n.f("[color=#8090a8]No wind turbines in the graph — mean site wind [b]{wind_mean_speed_ms}[/b] m/s. Add a turbine to estimate yield.[/color]", {"wind_mean_speed_ms": "%.1f" % d.wind_mean_speed_ms})

	# Precip.
	_precip_stat.text = I18n.f("[b]{precip_annual_mm}[/b] mm/yr  ·  [b]{precip_wet_days_total}[/b] wet days", {
		"precip_annual_mm": "%.0f" % d.precip_annual_mm,
		"precip_wet_days_total": "%d" % d.precip_wet_days_total,
	})

	# Temp.
	_temp_stat.text = I18n.f("mean [b]{temp_annual_mean_c}[/b]°C  ·  range [b]{temp_annual_min_c}[/b]…[b]{temp_annual_max_c}[/b]°C", {
		"temp_annual_mean_c": "%.1f" % d.temp_annual_mean_c,
		"temp_annual_min_c": "%.0f" % d.temp_annual_min_c,
		"temp_annual_max_c": "%.0f" % d.temp_annual_max_c,
	})

	# Hydro card visibility.
	_hydro_card.visible = d.hydro_count > 0
	if d.hydro_count > 0:
		_hydro_stat.text = I18n.f("[b]{hydro_annual_kwh}[/b] kWh/yr  ·  {hydro_count}  (precipitation-scaled seasonal flow)", {
			"hydro_annual_kwh": "%.0f" % d.hydro_annual_kwh,
			"hydro_count": UiText.count(d.hydro_count, "hydro unit"),
		})

	_footnote_lbl.text = ("Representative year %d for %s. PV uses the graph's global tilt/azimuth "
		+ "and ignores 3D terrain shading (live-only). Hover any chart for month detail. "
		+ "Multi-year / climate-scenario reports are a future extension.") % [d.year, SitePrivacy.coords(d.latitude, d.longitude)]

	for cv in [_solar_canvas, _pv_canvas, _wind_rose_canvas, _wind_canvas,
			_precip_canvas, _temp_canvas, _hydro_canvas]:
		if cv != null:
			cv.queue_redraw()


# ---------------------------------------------------------------------------
# Chart draw callbacks
# ---------------------------------------------------------------------------

func _font() -> Font:
	return ThemeDB.fallback_font


func _draw_solar() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_monthly_bars(_solar_canvas, _data.solar_monthly_kwh_m2,
		UITheme.C_GOLD, "kWh/m²", _font(), _hover_of(_solar_canvas), "%.0f")


func _draw_pv() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_monthly_bars(_pv_canvas, _data.pv_monthly_kwh,
		UITheme.C_PRIMARY, "kWh", _font(), _hover_of(_pv_canvas), "%.0f")


func _draw_windrose() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_windrose(_wind_rose_canvas, _data.windrose_freq,
		_data.windrose_mean_ms, _font(), _hover_of(_wind_rose_canvas))


func _draw_wind() -> void:
	if _data == null:
		return
	if _data.wind_turbine_count <= 0:
		var r := Rect2(Vector2.ZERO, _wind_canvas.size)
		_wind_canvas.draw_rect(r, Color(UITheme.C_BG, 0.55), true)
		_wind_canvas.draw_rect(r, Color(UITheme.C_BORDER, 0.45), false, 1.0)
		var f := _font()
		if f != null:
			var msg := I18n.f("Mean wind {wind_mean_speed_ms} m/s — place a turbine to chart monthly yield", {"wind_mean_speed_ms": "%.1f" % _data.wind_mean_speed_ms})
			var tw := f.get_string_size(msg, HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_SM).x
			_wind_canvas.draw_string(f, Vector2(maxf((r.size.x - tw) * 0.5, 8.0), r.size.y * 0.5 + 5.0),
				I18n.t(msg), HORIZONTAL_ALIGNMENT_LEFT, maxf(r.size.x - 16.0, 40.0), UITheme.FONT_SM, UITheme.C_TEXT_M)
		return
	SiteReportCharts.draw_monthly_bars(_wind_canvas, _data.wind_monthly_kwh,
		UITheme.C_LAVENDER, "kWh", _font(), _hover_of(_wind_canvas), "%.0f")


func _draw_precip() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_monthly_bars(_precip_canvas, _data.precip_monthly_mm,
		Color(0.25, 0.55, 1.0, 1.0), "mm", _font(), _hover_of(_precip_canvas), "%.0f")


func _draw_temp() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_temp_band(_temp_canvas, _data.temp_monthly_mean_c,
		_data.temp_monthly_min_c, _data.temp_monthly_max_c, _font(), _hover_of(_temp_canvas))


func _draw_hydro() -> void:
	if _data == null:
		return
	SiteReportCharts.draw_monthly_bars(_hydro_canvas, _data.hydro_monthly_kwh,
		UITheme.C_GREEN, "kWh", _font(), _hover_of(_hydro_canvas), "%.0f")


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
	if canvas == _wind_rose_canvas and _data != null:
		idx = SiteReportCharts.windrose_sector_at(canvas, mm.position, _data.windrose_sectors)
	elif canvas == _sun_canvas:
		idx = SiteReportCharts.light_band_at(canvas, mm.position.x)
	else:
		idx = _month_at_x(canvas, mm.position.x)
	var key := canvas.get_instance_id()
	if int(_hover.get(key, -1)) != idx:
		_hover[key] = idx
		canvas.queue_redraw()


func _on_canvas_exit(canvas: Control) -> void:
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

## Live "will it fit" readout — PACKING_PLAN.md Phase 2. Sweeps the graph
## (nesting-aware, virtual mirrors skipped) + placed props, resolves packed
## specs, and solves against the standard fleet smallest-first.
func _refresh_site_now_card() -> void:
	if _site_now_stat == null:
		return
	var refs := _resolve_refs()
	var model: Object = refs["model"]
	var sgv: Node = refs["sgv"]
	var main: Node = refs["main"]
	var muted := UITheme.C_TEXT_M.to_html(false)
	var lines: Array = []
	# People and camps.
	var people := 0
	var vibe_txt := ""
	if sgv != null and sgv.has_method("npc_population_bridge"):
		var bridge: Variant = sgv.call("npc_population_bridge")
		if bridge != null and bridge.has_method("vibe_summaries"):
			var vibe: Dictionary = FestivalVibe.compute(bridge.call("vibe_summaries"))
			people = int(vibe.get("people", 0))
			if people > 0:
				vibe_txt = I18n.f(" · mood [b]{label}[/b]", {"label": str(vibe.get("label", ""))})
				if float(vibe.get("blocked_share", 0.0)) > 0.0:
					vibe_txt += I18n.f(" · [color=#{to_html}]{blocked_share}% blocked on a need[/color]", {"to_html": UITheme.C_WARN.to_html(false), "blocked_share": "%d" % (roundi(float(vibe.get("blocked_share", 0.0)) * 100.0))})
	var camps := 0
	var camp_people := 0
	if model != null:
		var fest: Dictionary = CampLedger.festival(model)
		camps = (fest.get("camps", []) as Array).size()
		camp_people = int(fest.get("people", 0))
	if people > 0 or camps > 0:
		lines.append(I18n.f("👥 [b]{people}[/b] simulated{vibe} · {camps} ({camp_people} planned)", {"people": UiText.count(people, "person", "people"), "vibe": vibe_txt, "camps": UiText.count(camps, "camp"), "camp_people": UiText.count(camp_people, "person", "people")}))
	else:
		lines.append(I18n.f("[color=#{muted}]👥 Nobody is simulated yet — add a Population node or start Festival mode.[/color]", {"muted": muted}))
	# Water.
	if model != null:
		var bal := SiteBalance.compute(GraphNesting.walk_items(model, "root"), {})
		var ponds: Array = bal.get("ponds", []) as Array
		if ponds.is_empty():
			lines.append(I18n.f("[color=#{muted}]💧 No pond on the graph.[/color]", {"muted": muted}))
		else:
			var in_lph := 0.0
			var out_lph := 0.0
			var spill := 0.0
			for p_v in ponds:
				var p: Dictionary = p_v
				in_lph += float(p.get("stream_lph", 0.0)) + float(p.get("rain_lph", 0.0))
				out_lph += float(p.get("draw_lph", 0.0))
				spill += float(p.get("spill_lph", 0.0))
			lines.append(I18n.f("💧 {ponds} · in [b]{in_lph}[/b] m³/h · out [b]{out_lph}[/b] m³/h{spill}", {"ponds": UiText.count(ponds.size(), "pond"), "in_lph": UiText.num(in_lph / 1000.0), "out_lph": UiText.num(out_lph / 1000.0), "spill": (" · spilling %s m³/h" % UiText.num(spill / 1000.0)) if spill > 1.0 else ""}))
	# Labour.
	var loader: Node = main.find_child("TerrainLoader", true, false) if main != null else null
	if loader != null and loader.has_method("get_chore_ledger"):
		var led: Object = loader.call("get_chore_ledger")
		if led != null:
			var total := float(led.get("chore_hours_consumed_total"))
			var ytd := float(led.get("chore_hours_consumed_ytd"))
			lines.append(I18n.f("🔧 Labour: [b]{total}[/b] worked, {ytd} this year{infinite_labor}", {"total": UiText.duration(total), "ytd": UiText.duration(ytd), "infinite_labor": (" · [color=#%s]infinite labour on[/color]" % muted) if bool(led.get("infinite_labor")) else ""}))
	# Cost.
	var graph_usd := 0.0
	if model != null and model.has_method("total_cost"):
		graph_usd = float(model.call("total_cost"))
	var placed := {"usd": 0.0, "priced": 0, "unpriced": 0}
	if loader != null and loader.has_method("placed_prop_records"):
		placed = SiteCost.placed_total(loader.call("placed_prop_records"))
	var cost_line := I18n.f("💲 Site cost [b]{usd}[/b] — graph {graph_usd} · placed structures {usd_2}", {"usd": SiteCost.format_usd(graph_usd + float(placed["usd"])), "graph_usd": SiteCost.format_usd(graph_usd), "usd_2": SiteCost.format_usd(float(placed["usd"]))})
	if int(placed["unpriced"]) > 0:
		cost_line += I18n.f(" [color=#{muted}]({unpriced} unpriced)[/color]", {"muted": muted, "unpriced": UiText.count(int(placed["unpriced"]), "structure")})
	lines.append(cost_line)
	_site_now_stat.text = "\n".join(lines)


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


func _refresh_time_use_card() -> void:
	if _time_use_stat == null:
		return
	var sgv: Node = _resolve_refs()["sgv"]
	var bridge: Variant = sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null
	var tu: Dictionary = bridge.call("time_use_summary", 7, "") if bridge != null and bridge.has_method("time_use_summary") else {}
	var muted := UITheme.C_TEXT_M.to_html(false)
	if int(tu.get("people", 0)) == 0 or float(tu.get("recorded_h", 0.0)) < 1.0:
		_time_use_stat.text = I18n.f("[color=#{muted}]Nothing measured yet: time is counted while the clock runs with people simulated.[/color]", {"muted": muted})
		_time_use_bars.visible = false
		return
	_time_use_bars.visible = true
	_time_use_bars.set_summary(tu)
	var v := str(tu["verdict"])
	var vc := NpcTimeUse.verdict_color(v).to_html(false)
	var planned := float(tu.get("planned_h_week", 0.0))
	_time_use_stat.text = I18n.f("Work this site takes: [b]{work_h_week} per person a week[/b] [color=#{vc}]({value})[/color]{planned} · leisure {leisure_h_day} a day · {people} over {days}\n[color=#{muted}]Ticks: {atus_source}. A reference, not a target.[/color]", {
		"work_h_week": UiText.duration(float(tu["work_h_week"])),
		"vc": vc,
		"value": v,
		"planned": (I18n.f(" · the rota plans {planned}", {"planned": UiText.duration(planned)})) if planned > 0.0 else "",
		"leisure_h_day": UiText.duration(float(tu["leisure_h_day"])),
		"people": UiText.count(int(tu["people"]), "person", "people"),
		"days": "part of a day so far" if bool(tu.get("partial", false)) else UiText.count(int(tu["days"]), "day"),
		"muted": muted,
		"atus_source": NpcTimeUse.ATUS_SOURCE,
	})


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


func _refresh_packing_card() -> void:
	if _packing_stat == null:
		return
	var refs := _resolve_refs()
	var lines: Array = []
	var model: Object = refs["model"]
	if model != null and model.has_method("get_items_in_scope"):
		lines.append_array(CampManifest.from_graph_items(
			GraphNesting.walk_items(model, "root")))
	var main: Node = refs["main"]
	var loader: Node = main.find_child("TerrainLoader", true, false) \
		if main != null else null
	if loader != null and loader.has_method("placed_prop_records"):
		lines.append_array(CampManifest.from_prop_records(
			loader.call("placed_prop_records")))
	var manifest := CampManifest.merge(lines)
	if manifest.is_empty():
		_packing_stat.text = "Nothing packable on this site yet — add components to the graph or place 3D props."
		return
	var units := CampManifest.expand_for_solver(manifest)
	var mass := CampManifest.total_mass_kg(manifest)
	var vol := CampManifest.total_volume_m3(manifest)
	var ok_hex := UITheme.C_OK.to_html(false)
	var err_hex := UITheme.C_ERROR.to_html(false)
	var warn_hex := UITheme.C_WARN.to_html(false)
	var head := I18n.f("[b]{units}[/b] packed units · [b]{vol}[/b] m³ · [b]{mass_kg}[/b] kg ({mass_kg_2} lb)", {"units": "%d" % units.size(), "vol": "%.1f" % vol, "mass_kg": "%.0f" % mass["mass_kg"], "mass_kg_2": "%.0f" % (mass["mass_kg"] * 2.20462)})
	if int(mass["unknown_count"]) > 0:
		head += I18n.f(" · {unknown_count} unweighed", {"unknown_count": "%d" % int(mass["unknown_count"])})
	var body := ""
	var first_fit_seen := false
	for fr in CampManifest.fleet_report(manifest):
		var res: Dictionary = (fr as Dictionary)["result"]
		var label := str((fr as Dictionary)["label"])
		if bool(res["fit"]):
			var line := I18n.f("[color=#{ok_hex}]✔ {label}[/color] — {utilization}% full", {"ok_hex": ok_hex, "label": label, "utilization": "%d" % (roundi(float(res["utilization"]) * 100.0))})
			if not bool(res["payload_ok"]):
				line += I18n.f("  [color=#{warn_hex}]⚠ over payload[/color]", {"warn_hex": warn_hex})
			elif not first_fit_seen:
				line = "→ " + line + "  (smallest fit)"
				first_fit_seen = true
			body += "\n" + line
		else:
			# Name the offenders (dedup + count) so "won't fit" is actionable.
			var door_n := 0
			var by_label: Dictionary = {}
			var label_order: Array = []
			for ov in (res["overflow"] as Array):
				var od := ov as Dictionary
				if str(od.get("reason", "")) == "door":
					door_n += 1
				var ol := str(od.get("label", "?"))
				if not by_label.has(ol):
					by_label[ol] = 0
					label_order.append(ol)
				by_label[ol] = int(by_label[ol]) + 1
			var names: Array = []
			for ol in label_order.slice(0, 3):
				var n := int(by_label[ol])
				names.append(("%d× %s" % [n, ol]) if n > 1 else str(ol))
			if label_order.size() > 3:
				names.append(I18n.f("+{label_order} more", {"label_order": "%d" % ((label_order.size() - 3))}))
			var why := I18n.f("{overflow} won't fit: {names}", {"overflow": "%d" % ((res["overflow"] as Array).size()), "names": ", ".join(names)})
			if door_n > 0:
				why += I18n.f(" ({door_n} door-blocked)", {"door_n": "%d" % door_n})
			body += I18n.f("\n[color=#{err_hex}]✘ {label}[/color] — {why}", {"err_hex": err_hex, "label": label, "why": why})
	body += "\n[color=#%s]Greedy pack (≈ a careful crew) · door, stacking + payload honoured · dims mostly estimated[/color]" \
		% UITheme.C_TEXT_M.to_html(false)
	_packing_stat.text = head + body


## Same sweep as the card, handed to the interactive Packing Lab
## (PACKING_PLAN.md Phase 4). Preselects the smallest fitting vehicle.
func _open_packing_lab() -> void:
	var refs := _resolve_refs()
	var lines: Array = []
	var model: Object = refs["model"]
	if model != null and model.has_method("get_items_in_scope"):
		lines.append_array(CampManifest.from_graph_items(
			GraphNesting.walk_items(model, "root")))
	var main: Node = refs["main"]
	var loader: Node = main.find_child("TerrainLoader", true, false) \
		if main != null else null
	if loader != null and loader.has_method("placed_prop_records"):
		lines.append_array(CampManifest.from_prop_records(
			loader.call("placed_prop_records")))
	var manifest := CampManifest.merge(lines)
	var units := CampManifest.expand_for_solver(manifest)
	var preselect := "uhaul_15"
	for fr in CampManifest.fleet_report(manifest):
		if bool(((fr as Dictionary)["result"] as Dictionary)["fit"]):
			preselect = str((fr as Dictionary)["id"])
			break
	var modal: CanvasLayer = load("res://scenes/ui/packing_lab_modal.gd").new()
	get_tree().root.add_child(modal)
	modal.call("open_with_units", units, "Site cargo (%s)" % UiText.count(units.size(), "unit"),
		preselect)
	modal.connect("closed", Callable(modal, "queue_free"))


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
	_header_lbl.text = I18n.f("📊 Site Report — {label}", {"label": SitePrivacy.place(label)})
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
