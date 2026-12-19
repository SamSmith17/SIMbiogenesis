extends PanelContainer

## Sun and shade (the timeline's sun button): where on this site does the
## light fall? A right-edge dock, no modal, in three steps:
##   setup    the area (outlined on the ground), detail, period and what may
##            cast a shadow, BEFORE anything is worked out;
##   running  the colours fill in while the study looks from each sun;
##   results  what the colours mean, the light under the pointer, the sunniest
##            places that fit something of a given size, files.
## Closing it leaves a finished map on the world; "Hide colours" takes them off.
## The last finished study is never thrown away by going back to the options,
## moving the area or cancelling: "Back to the last results" is there until
## another one finishes, and it is kept with the world (SolarAccessReport).
## Made by Main.open_solar_access(). The work is SolarAccessStudy's.

const DOCK_W := 430.0
const OWNER := "solar_access"
const CFG := "user://solar_access.cfg"
const VIEW := preload("res://scenes/ui/solar_access_view.gd")
const LAYER_WORDS := SolarAccessReport.LAYER_WORDS
const LAYER_UNITS := SolarAccessReport.LAYER_UNITS

enum { SETUP, RUNNING, RESULTS }

var step := SETUP
var options: Dictionary = {}

var _main: Node
var _study: SolarAccessStudy
var _overlay: SolarAccessOverlay
var _view: Node
var _result: SolarAccessResult   ## the last finished study, read back from the world when asked for
var _report: Dictionary = {}     ## the same for the Site Report
var _map_on := false             ## _result's colours are on the world
var _fresh := false              ## finished, its report still to be made
var _temporary := false          ## the tour's study: nothing is written
var _save_task := -1
var _places: Array = []
var _place_task := -1
var _place_again := false
var _pick := Vector2.INF        ## an area the player clicked
var _outline := Vector2.INF     ## where the square is drawn now
var _layer := "energy"
var _ramp := "heat"
var _where := "any"
var _patch := Vector2(4.0, 2.0)
var _s_per_picture := 0.03
var _sel := -1
var _hover_t := 0.0
var _press := Vector2.INF
var _pages: Array[Control] = []
var _head: Dictionary
var _rows: Dictionary = {}
var _estimate: Label
var _go: Button
var _note: AlertBanner
var _bar: ProgressBar
var _bar_words: Label
var _tiles: StatTiles
var _legend: TextureRect
var _leg_lo: Label
var _leg_hi: Label
var _leg_unit: Label
var _under: Label
var _list: VBoxContainer
var _above: Button
var _aim: Button
var _back: Button
var _colours: Button
var _facts: Label
var _scroll: ScrollContainer


func setup(main: Node) -> void:
	_main = main
	add_theme_stylebox_override("panel", UITheme.panel_style(0.97))
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_bottom = 1.0
	offset_left = -DOCK_W - 12.0
	offset_right = -12.0
	offset_top = 12.0
	offset_bottom = -176.0
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_load()
	_overlay = SolarAccessOverlay.new()
	_overlay.visible = false
	main.add_child(_overlay)
	_study = SolarAccessStudy.new()
	main.add_child(_study)
	_study.progressed.connect(_on_progress)
	_study.finished.connect(_on_finished)
	_study.failed.connect(_on_failed)
	_view = VIEW.new()
	main.add_child(_view)
	_report = SolarAccessReport.read(_file("json"))
	_build()


func _file(ext: String) -> String:
	return SolarAccessReport.path_for_view(ServiceLocator.graph(), ext)


func study() -> SolarAccessStudy:
	return _study


func overlay() -> SolarAccessOverlay:
	return _overlay


func view() -> Node:
	return _view


func result() -> SolarAccessResult:
	return _result


func places() -> Array:
	return _places


## What the Site Report shows of the last finished study, {} = there is none.
func report() -> Dictionary:
	if _place_task >= 0:
		_places_done()
	return _report


func has_results() -> bool:
	return _result != null or not _report.is_empty()


## Back to the last finished study, its colours on the world again.
func show_results() -> void:
	if _study.is_running() or not has_results():
		return
	if _result == null:
		var r := SolarAccessReport.read_map(_file("bin"), str(_report["id"]))
		if r == null:
			_back.visible = false
			_note.show_alert(AlertBanner.WARN, "The saved map could not be read. Its numbers are still in the Site Report.")
			return
		_result = r
		var patch: Dictionary = _report["patch"]
		_patch = Vector2(float(patch.get("w", _patch.x)), float(patch.get("d", _patch.y)))
		_where = str(patch.get("where", "any"))
		_rows["patch_w"].set_value(_patch.x)
		_rows["patch_d"].set_value(_patch.y)
		_rows["where"].set_value(_where)
		_places = _report["places"]
		# Options then starts from the square these results are of.
		var xz := Vector2(r.centre.x, r.centre.z)
		if xz.distance_to(_area_xz()) > 1.0:
			_pick = xz
			_rows["area"].set_value("pick")
	_show_step(RESULTS)
	_show_map(true)


## A study the player did not ask for (the tour's): nothing of it is written,
## and their own comes back when it is over.
func set_temporary(on: bool) -> void:
	_wait_places()
	_temporary = on
	if on:
		return
	_show_map(false)
	_result = null
	_places = []
	_fresh = false
	_report = SolarAccessReport.read(_file("json"))
	_show_step(SETUP)


func open() -> void:
	if visible:
		return
	visible = true
	_claim_cursor()
	HudLayout.claim_right_dock(OWNER, self, DOCK_W)
	_show_step(step)


func _claim_cursor() -> void:
	var cc := get_tree().root.get_node_or_null("CursorController")
	if cc != null:
		cc.call("request_tool_overlay", OWNER, Callable(self, "close"))


## One Esc: back out of the view from above first, then close.
func close() -> void:
	if not visible:
		return
	if _view.active:
		_look_from_above(false)
		_claim_cursor()
		return
	visible = false
	var cc := get_tree().root.get_node_or_null("CursorController")
	if cc != null:
		cc.call("release_tool_overlay", OWNER)
	HudLayout.release(OWNER)
	if step == SETUP:
		_overlay.visible = false


func _exit_tree() -> void:
	HudLayout.release(OWNER)
	_wait_places()
	_wait_save()


# --- build ------------------------------------------------------------------

func _build() -> void:
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", UITheme.SPACE_SM)
	add_child(outer)
	_head = DockShell.header("Sun and shade", "", close)
	outer.add_child(_head["row"])
	_note = AlertBanner.new()
	outer.add_child(_note)
	_note.clear()
	_scroll = ScrollContainer.new()
	_scroll.name = "solar_scroll"
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(_scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(body)
	var feet := VBoxContainer.new()
	outer.add_child(feet)
	for k in 6:
		var p := VBoxContainer.new()
		p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		p.add_theme_constant_override("separation", UITheme.SPACE_XS)
		(body if k < 3 else feet).add_child(p)
		_pages.append(p)
	_build_setup(_pages[SETUP], _pages[3 + SETUP])
	_build_running(_pages[RUNNING], _pages[3 + RUNNING])
	_build_results(_pages[RESULTS], _pages[3 + RESULTS])


func _row(box: Control, key: String, r: FormRow) -> void:
	_rows[key] = r
	box.add_child(r)
	if options.has(key):
		r.set_value(options[key])


func _build_setup(box: Control, foot: Control) -> void:
	box.add_child(SectionHeader.make("Where"))
	_row(box, "area", FormRow.option("Area", [["site", "Round the site marker"], ["me", "Round where I stand"],
		["pick", "Round a spot I click"]], _on_area, "The yellow square on the ground. Click the ground to put it there.", "sa_area"))
	_row(box, "size_m", FormRow.slider("Size", 20.0, 1000.0, options["size_m"], 10.0, "m", _choose.bind("size_m"),
		"The side of the square.", "sa_size"))
	_row(box, "cell_m", FormRow.option("Detail", [[2.0, "2 m: large fields"], [1.0, "1 m: a property"],
		[0.5, "0.5 m: roofs and gardens"], [0.25, "0.25 m: chimneys and posts"], [0.1, "0.1 m: one building"]],
		_choose.bind("cell_m"), "The distance between measured points.", "sa_cell"))
	box.add_child(SectionHeader.make("When"))
	_row(box, "period", FormRow.option("Period", [["year", "The whole year"], ["winter", "Winter"], ["spring", "Spring"],
		["summer", "Summer"], ["autumn", "Autumn"], ["month", "One month"], ["day", "The day on the clock"]],
		_choose.bind("period"), "Seasons are the site's own: summer is December to February in the south.", "sa_period"))
	var months: Array = []
	for m in 12:
		months.append([m + 1, SolarAccessPlan.MONTHS[m]])
	_row(box, "month", FormRow.option("Month", months, _choose.bind("month"), "", "sa_month"))
	box.add_child(SectionHeader.make("What casts a shadow"))
	for c in [["buildings", "Buildings", "Houses with their roofs, chimneys and eaves"],
			["trees", "Trees and shrubs", "As they are drawn, with the leaves of each month"],
			["structures", "Other structures", "Racks, tents, domes, vehicles and everything else placed here"],
			["terrain", "Hills and ground", "The land itself, and far hills on the skyline"],
			["clouds", "Clouds and weather", "The light this place really got, hour by hour. Off = a clear sky every day"]]:
		_row(box, c[0], FormRow.check(c[1], "Counted", _choose.bind(c[0]), c[2], "sa_" + str(c[0])))
	var more := Collapsible.make("More options", false).persist("solar_access", "more")
	more.name = "sa_more"
	box.add_child(more)
	_row(more.body, "receiver", FormRow.option("Light falling on", [["surface", "The surface as it lies"],
		["level", "A level face"], ["panel", "A tilted panel"]], _choose.bind("receiver"),
		"A tilted panel faces the equator. Useful for finding a place for panels on flat ground.", "sa_receiver"))
	_row(more.body, "panel_tilt", FormRow.spin("Panel tilt", -1.0, 90.0, 1.0, "°", _choose.bind("panel_tilt"),
		"-1 = the best tilt for this latitude.", "sa_tilt"))
	_row(more.body, "lift_m", FormRow.spin("Height above it", 0.0, 20.0, 0.1, "m", _choose.bind("lift_m"),
		"Measure the light this far above each surface.", "sa_lift"))
	_row(more.body, "sky", FormRow.check("Light from the sky", "Counted", _choose.bind("sky"),
		"Daylight from the whole sky, which also reaches shaded places. Off = direct sun only.", "sa_sky"))
	_row(more.body, "leaves", FormRow.option("Leaves", [["season", "As in each month"], ["now", "As they are now"]],
		_choose.bind("leaves"), "Bare trees let the winter sun through.", "sa_leaves"))
	_row(more.body, "tree_reach_m", FormRow.spin("Trees within", 0.0, 600.0, 10.0, "m", _choose.bind("tree_reach_m"),
		"Trees this far outside the area still shade it.", "sa_reach"))
	_row(more.body, "accuracy", FormRow.option("Accuracy", [[0, "Quick"], [1, "Normal"], [2, "Fine"]],
		_choose.bind("accuracy"), "How many sun positions and directions of sky are looked at.", "sa_accuracy"))
	_row(more.body, "hour_from", FormRow.spin("From", 0.0, 23.0, 1.0, "h", _choose.bind("hour_from"),
		"Only count the light after this hour.", "sa_from"))
	_row(more.body, "hour_to", FormRow.spin("Until", 1.0, 24.0, 1.0, "h", _choose.bind("hour_to"),
		"Only count the light before this hour.", "sa_to"))
	_estimate = _label("", UITheme.C_TEXT_M, UITheme.FONT_XS)
	_estimate.name = "sa_estimate"
	foot.add_child(_estimate)
	_go = IconButton.make("sun", "Work out the light on every point of the area", _start, "Calculate")
	_go.name = "sa_go"
	UITheme.style_primary_button(_go)
	_go.custom_minimum_size.y = 36.0
	_aim = _foot_button("eye", "sa_above_setup", "Look from above", func() -> void: _look_from_above(not _view.active),
		"See the whole square. Drag to move, right-drag to turn, wheel to go nearer; a click still puts the square there.")
	foot.add_child(_aim)
	_back = _foot_button("arrow-left", "sa_back", "Back to the last results", show_results,
		"The last finished study, as it was. It stays until you calculate another one.")
	_back.add_theme_color_override("font_color", UITheme.C_TEXT)
	foot.add_child(_back)
	foot.add_child(_go)


func _build_running(box: Control, foot: Control) -> void:
	_bar_words = _label("", UITheme.C_TEXT, UITheme.FONT_SM)
	box.add_child(_bar_words)
	_bar = ProgressBar.new()
	_bar.max_value = 1.0
	_bar.step = 0.001
	UITheme.style_progress(_bar)
	box.add_child(_bar)
	box.add_child(_label("The colours fill in as it goes. You can keep walking.", UITheme.C_TEXT_M, UITheme.FONT_XS))
	foot.add_child(_foot_button("x", "sa_cancel", "Cancel", _cancel, "Stop and go back to the options"))


func _build_results(box: Control, foot: Control) -> void:
	_tiles = StatTiles.make(2)
	box.add_child(_tiles)
	_facts = _label("", UITheme.C_TEXT_M, UITheme.FONT_XS)
	box.add_child(_facts)
	box.add_child(SectionHeader.make("Colours"))
	var items: Array = []
	for l in SolarAccessResult.LAYERS:
		items.append([l, LAYER_WORDS[l]])
	_row(box, "layer", FormRow.option("Show", items, _on_layer,
		"Sunlight: energy from sun and sky. Hours of sun: direct sun only. Share of open light: what is left of the light after everything in the way, whichever way the surface faces.", "sa_layer"))
	_legend = TextureRect.new()
	_legend.name = "sa_legend"
	_legend.custom_minimum_size = Vector2(0, 14)
	_legend.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_legend.stretch_mode = TextureRect.STRETCH_SCALE
	box.add_child(_legend)
	var ends := HBoxContainer.new()
	box.add_child(ends)
	_leg_lo = _label("0", UITheme.C_TEXT_S, UITheme.FONT_XS)
	_leg_unit = _label("", UITheme.C_TEXT_M, UITheme.FONT_XS)
	_leg_unit.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_leg_hi = _label("", UITheme.C_TEXT_S, UITheme.FONT_XS)
	_leg_hi.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	for l in [_leg_lo, _leg_unit, _leg_hi]:
		ends.add_child(l)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UITheme.card_style())
	box.add_child(card)
	_under = _label("", UITheme.C_TEXT, UITheme.FONT_SM)
	_under.name = "sa_under"
	_under.custom_minimum_size.y = 40.0
	card.add_child(_under)
	_row(box, "fade", FormRow.slider("Only above", 0.0, 95.0, 0.0, 5.0, "%",
		func(v: float) -> void: _overlay.set_fade_below(v / 100.0),
		"Dims everything under this share of the brightest colour.", "sa_fade"))
	_row(box, "strength", FormRow.slider("Strength", 10.0, 100.0, 80.0, 5.0, "%",
		func(v: float) -> void: _overlay.set_strength(v / 100.0),
		"How much of the world shows through.", "sa_strength"))
	_row(box, "hide_trees", FormRow.check("Trees", "Hide them", _set_trees_hidden,
		"See the ground under them. They still cast their shade.", "sa_hide_trees"))
	_row(box, "ramp", FormRow.check("Palette", "Easier for colour-blind eyes", _on_ramp,
		"Dark to light instead of blue to red.", "sa_ramp"))
	box.add_child(SectionHeader.make("Sunniest places"))
	_row(box, "where", FormRow.option("Look", [["any", "Anywhere"], ["ground", "On the ground"], ["top", "On roofs and structures"]],
		_on_where, "Roads and water are left out.", "sa_where"))
	_row(box, "patch_w", FormRow.spin("East to west", 0.5, 100.0, 0.5, "m", _on_patch.bind("x"),
		"The size of what you want to put there.", "sa_patch_w"))
	_row(box, "patch_d", FormRow.spin("North to south", 0.5, 100.0, 0.5, "m", _on_patch.bind("y"),
		"The size of what you want to put there.", "sa_patch_d"))
	_rows["patch_w"].set_value(_patch.x)
	_rows["patch_d"].set_value(_patch.y)
	_list = VBoxContainer.new()
	_list.name = "sa_places"
	box.add_child(_list)
	_above = _foot_button("eye", "sa_above", "Look from above", func() -> void: _look_from_above(not _view.active),
		"Drag to move, right-drag to turn, wheel to go nearer. Esc comes back.")
	var ch := _foot_button("sliders-horizontal", "sa_change", "Options", _show_step.bind(SETUP),
		"Back to the options. These results are kept until you calculate again.")
	var ex := _foot_button("download", "sa_export", "Export", _export, "Pictures of the three maps and a table of every point")
	_colours = _foot_button("eye-off", "sa_colours", "Hide colours", func() -> void: _show_map(not _map_on),
		"Take the colours off the world, or put them back. The results stay.")
	for pair in [[_above, ch], [ex, _colours]]:
		var line := HBoxContainer.new()
		foot.add_child(line)
		for b in pair:
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			line.add_child(b)


func _foot_button(icon: String, id: String, text: String, cb: Callable, tip: String) -> Button:
	var b := IconButton.make(icon, tip, cb, text)
	b.name = id
	UITheme.style_button(b)
	return b


func _label(t: String, col: Color, size: int) -> Label:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", col)
	l.add_theme_font_size_override("font_size", size)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


# --- setup ------------------------------------------------------------------

func _choose(v: Variant, key: String) -> void:
	options[key] = v
	options = SolarAccessPlan.resolve(options)
	_save()
	_sync_setup()


## For checks and other code: the same as using the row.
func set_option(key: String, v: Variant) -> void:
	_choose(v, key)
	if _rows.has(key):
		_rows[key].set_value(options[key])


func _on_area(v: String) -> void:
	if v != "pick":
		_pick = Vector2.INF
		options["area"] = v
		_save()
	elif not _pick.is_finite():
		_pick = SolarAccessStudy.centre_xz(_main, options)
	_sync_setup()


func set_spot(xz: Vector2) -> void:
	_pick = xz
	_rows["area"].set_value("pick")
	_sync_setup()


func _area_xz() -> Vector2:
	return _pick if _pick.is_finite() else SolarAccessStudy.centre_xz(_main, options)


func _sync_setup() -> void:
	_rows["month"].visible = options["period"] == "month"
	_rows["panel_tilt"].visible = options["receiver"] == "panel"
	_rows["leaves"].visible = options["trees"]
	_rows["tree_reach_m"].visible = options["trees"]
	var g := SolarAccessPlan.grid_for(options["size_m"], options["cell_m"])
	var shots := SolarAccessPlan.estimate_samples(options)
	var n: int = g["n"]
	# Reading the weather and the land, then the pictures, then the sums.
	var secs := 4.0 + float(shots) * _s_per_picture + float(n * n) * 1.5e-6
	var words: String = I18n.f("{points} points, {shots} looks from sun and sky: about {time}.", {
		"points": UiText.thousands(n * n), "shots": str(shots), "time": UiText.count(maxi(5, roundi(secs / 5.0) * 5), "second")})
	if float(g["cell"]) > float(options["cell_m"]) * 1.01:
		words += " " + I18n.f("That is the most one study holds, so the points are {cell} m apart.", {"cell": "%.2f" % g["cell"]})
	_estimate.text = words
	if step != SETUP:
		return
	_put_outline()
	if not SolarAccessGpu.available():
		_go.disabled = true
		_note.show_alert(AlertBanner.WARN, "This needs the desktop graphics mode (Forward+).")
	elif options["clouds"] and not _has_weather():
		_note.show_alert(AlertBanner.INFO, "This place's weather is still loading. Start now and a clear sky is used.")
	else:
		_note.clear()


## The square that will be studied. The colours of another place go when it
## moves; the study itself is kept (show_results).
func _put_outline() -> void:
	var xz := _area_xz()
	if _map_on:
		if xz.distance_to(Vector2(_result.centre.x, _result.centre.z)) < 1.0 \
				and is_equal_approx(float(_result.opts["size_m"]), float(options["size_m"])):
			_overlay.visible = visible
			return
		_show_map(false)
	_outline = xz
	_overlay.set_area(Vector3(xz.x, TerrainSurfaceQuery.ground_height_at(_main, xz.x, xz.y), xz.y), options["size_m"])
	_overlay.visible = visible


func _has_weather() -> bool:
	var ws := get_tree().root.get_node_or_null("WeatherService")
	return ws != null and bool(ws.call("covers", float(_main.get("latitude")), float(_main.get("longitude"))))


func start_now() -> void:
	_start()


func _start() -> void:
	if _study.is_running():
		return
	var why := _study.start(_main, options, _overlay, _area_xz())
	if why != "":
		_note.show_alert(AlertBanner.WARN, why)
		return
	_show_map(false)
	_overlay.visible = true
	_note.clear()
	_show_step(RUNNING)


func _cancel() -> void:
	_study.cancel()
	_overlay.clear_data()
	_show_step(SETUP)


func _on_progress(f: float, words: String) -> void:
	_bar.value = f
	_bar_words.text = words


func _on_failed(words: String) -> void:
	_overlay.clear_data()
	_show_step(SETUP)
	_note.show_alert(AlertBanner.ERROR, words)


func _on_finished(r: SolarAccessResult) -> void:
	_wait_places()
	_place_again = false
	_result = r
	_places = []
	_map_on = true
	_fresh = true
	if _study.pictures > 50:
		_s_per_picture = clampf((_study.took_s - 3.0) / float(_study.pictures), 0.004, 0.5)
		_save()
	_layer = "energy"
	_rows["layer"].set_value(_layer)
	_find_places()
	_show_step(RESULTS)
	if not visible and _main.has_method("show_toast"):
		_main.call("show_toast", "The sun and shade map is ready.", 0, 4.0)


# --- results ----------------------------------------------------------------

func _show_step(s: int) -> void:
	step = s
	for k in 3:
		_pages[k].visible = k == s
		_pages[3 + k].visible = k == s
	_scroll.scroll_vertical = 0
	if s == SETUP:
		_back.visible = has_results()
		_set_trees_hidden(false)
		_rows["hide_trees"].set_value(false)
		DockShell.set_subtitle(_head, "Where does the light fall?")
		_sync_setup()
	elif s == RUNNING:
		DockShell.set_subtitle(_head, "Working")
	else:
		_note.clear()
		_fill_results()


## _result's colours on the world, or off it. The study is kept either way.
func _show_map(on: bool) -> void:
	_map_on = on and _result != null
	if _map_on:
		_overlay.set_area(_result.centre, float(_result.opts["size_m"]))
		_overlay.show_result(_result, _layer)
		_overlay.set_ramp(_ramp)
		_overlay.set_spots(_places, _patch.x, _patch.y, _sel)
		_overlay.visible = true
	else:
		_overlay.clear_data()
		if step == RESULTS:
			_overlay.visible = false
	_colour_words()


func _colour_words() -> void:
	_colours.text = "Hide colours" if _map_on else "Show colours"
	_colours.icon = UiIcons.icon("eye-off" if _map_on else "eye", 16)


func _fill_results() -> void:
	var s := _result.stats
	DockShell.set_subtitle(_head, I18n.f("Average over {period}", {
		"period": SolarAccessReport.period_words(_result.opts, _result.plan["groups"][0])}))
	_tiles.set_tiles([
		{"caption": "Open level ground", "value": "%.1f kWh/m² a day" % s["open_level"], "tip": "What level ground gets here with nothing in the way"},
		{"caption": "Average here", "value": "%.1f kWh/m² a day" % s["mean"], "tip": "Over every measured point of the area"},
		{"caption": "In good sun", "value": UiText.pct(s["sunny_share"]), "tip": "Share of the area with at least 80 % of open ground's light"},
		{"caption": "Mostly shaded", "value": UiText.pct(s["shaded_share"]), "tip": "Share of the area with less than 40 % of open ground's light"}])
	_facts.text = SolarAccessReport.facts(_result.opts, float(_result.plan["real_share"]))
	_colour_words()
	_sync_colours()
	_fill_places()


func _on_layer(v: String) -> void:
	_layer = v
	_sync_colours()


func _on_ramp(on: bool) -> void:
	_ramp = "cividis" if on else "heat"
	_sync_colours()
	_save()
	if not _report.is_empty() and _report.get("ramp") != _ramp:
		_report["ramp"] = _ramp
		_write_report()


func _sync_colours() -> void:
	_overlay.set_ramp(_ramp)
	_legend.texture = SolarAccessResult.ramp_texture(_ramp)
	if _result == null:
		return
	_overlay.set_layer(_result, _layer)
	_leg_hi.text = "100" if _layer == "access" else "%.1f" % _result.top_of(_layer)
	_leg_unit.text = LAYER_UNITS[_layer]


func _on_where(v: String) -> void:
	_where = v
	_find_places()


func _on_patch(v: float, axis: String) -> void:
	if axis == "x":
		_patch.x = v
	else:
		_patch.y = v
	_find_places()


func _find_places() -> void:
	if _result == null:
		return
	if _place_task >= 0:
		_place_again = true
		return
	_sel = -1
	var r := _result
	var w := _patch
	var where := _where
	var patch := {"w": w.x, "d": w.y, "where": where}
	var fresh := _fresh
	var ramp := _ramp
	_fresh = false
	_place_task = WorkerThreadPool.add_task(func() -> void:
		_places = r.best_places(w.x, w.y, where, 6)
		if fresh:
			_report = SolarAccessReport.make(r, _places, patch, ramp)
		elif not _report.is_empty():
			_report["places"] = _places
			_report["patch"] = patch
		_map_to_save = fresh)


var _map_to_save := false


## The places are in: the report goes to the world's files, and a new study's
## whole map with it (on a worker, it can be tens of megabytes).
func _places_done() -> void:
	_wait_places()
	_write_report()
	if _map_to_save and not _temporary:
		_wait_save()
		var r := _result
		var path := _file("bin")
		var id := str(_report["id"])
		_save_task = WorkerThreadPool.add_task(func() -> void: SolarAccessReport.write_map(path, r, id))
	_map_to_save = false
	if _place_again:
		_place_again = false
		_find_places()
	elif step == RESULTS:
		_fill_places()


func _write_report() -> void:
	if not _temporary and not _report.is_empty():
		SolarAccessReport.write(_file("json"), _report)


func _wait_save() -> void:
	if _save_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_save_task)
		_save_task = -1


func _wait_places() -> void:
	if _place_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_place_task)
		_place_task = -1


func places_ready() -> bool:
	return _place_task < 0


func _fill_places() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	if _place_task >= 0:
		_list.add_child(EmptyState.row("search", "Looking"))
		return
	if _map_on:
		_overlay.set_spots(_places, _patch.x, _patch.y, _sel)
	if _places.is_empty():
		_list.add_child(EmptyState.row("info", "Nothing that size fits flat on one surface here. Try it smaller."))
		return
	for i in _places.size():
		var p: Dictionary = _places[i]
		var row := HBoxContainer.new()
		_list.add_child(row)
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_theme_constant_override("separation", 0)
		row.add_child(v)
		v.add_child(_label("%d. %.2f kWh/m² %s" % [i + 1, p["energy"], I18n.t("a day")], UITheme.C_TEXT, UITheme.FONT_SM))
		v.add_child(_label(SolarAccessReport.place_words(p), UITheme.C_TEXT_M, UITheme.FONT_XS))
		var b := IconButton.make("eye", "Look at this place", _look_at.bind(i))
		b.name = "sa_look_%d" % i
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(b)


func _look_at(i: int) -> void:
	_sel = i
	if not _map_on:
		_show_map(true)
	if not _view.active:
		_look_from_above(true)
	var p: Dictionary = _places[i]
	_view.look_at_place(Vector3(p["x"], p["y"], p["z"]), maxf(maxf(_patch.x, _patch.y) * 4.0, 22.0))
	_overlay.set_spots(_places, _patch.x, _patch.y, _sel)


func _look_from_above(on: bool) -> void:
	if on:
		var done := step == RESULTS
		var xz := Vector2(_result.centre.x, _result.centre.z) if done else _area_xz()
		var size := float(_result.opts["size_m"] if done else options["size_m"])
		_view.open(_main, Vector3(xz.x, TerrainSurfaceQuery.ground_height_at(_main, xz.x, xz.y), xz.y), size, DOCK_W + 12.0)
	else:
		_view.close()
	for b in [_above, _aim]:
		b.text = "Back to my eyes" if on else "Look from above"


func _set_trees_hidden(on: bool) -> void:
	var ld := TerrainSurfaceQuery.find_terrain_loader(_main)
	if ld == null:
		return
	if on:
		ld.call("set_vegetation_hidden_transient", true)
	else:
		ld.call("restore_vegetation_visibility")


func _export() -> void:
	var t := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var dir := ProjectSettings.globalize_path("user://solar_access").path_join("study_%s" % t)
	var ok := _result.write(dir, _ramp) != ""
	if _main.has_method("show_toast"):
		_main.call("show_toast", I18n.f("Saved to {folder}", {"folder": dir}) if ok else "Could not write the files.", 0 if ok else 2, 6.0)


func _process(delta: float) -> void:
	if _save_task >= 0 and WorkerThreadPool.is_task_completed(_save_task):
		_wait_save()
	if _place_task >= 0 and WorkerThreadPool.is_task_completed(_place_task):
		_places_done()
	if not visible:
		return
	_hover_t += delta
	if _hover_t < 0.08:
		return
	_hover_t = 0.0
	if step == SETUP and options["area"] == "me" and not _pick.is_finite() and not _map_on \
			and _area_xz().distance_to(_outline) > 0.5:
		_put_outline()
	if step != RESULTS or _result == null:
		return
	var t := I18n.t("Point at the map to read the light there.")
	var h := get_viewport().gui_get_hovered_control()
	var cam := get_viewport().get_camera_3d()
	if cam != null and (h == null or not (h == self or is_ancestor_of(h))):
		var m := get_viewport().get_mouse_position()
		var hit := _result.ray_hit(cam.project_ray_origin(m), cam.project_ray_normal(m))
		if hit.is_finite():
			var s := _result.sample_at(hit.x, hit.z)
			if not s.is_empty():
				t = _words_at(s)
	if _under.text != t:
		_under.text = t


func _words_at(s: Dictionary) -> String:
	var up := float(s["over_m"])
	return I18n.f("{energy} kWh/m² a day, {hours} h of sun. {share} of the open light, {where}.", {
		"energy": "%.2f" % s["energy"], "hours": "%.1f" % s["hours"], "share": UiText.pct(s["access"]),
		"where": I18n.f("{h} m above the ground", {"h": "%.1f" % up}) if up > SolarAccessResult.ON_TOP_M
			else I18n.t("on the ground")})


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	# A press that does not move is a click on the ground, from above too.
	if step == SETUP and event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var b := event as InputEventMouseButton
		if b.pressed:
			_press = b.position
		elif _press.is_finite():
			if _press.distance_to(b.position) < 8.0:
				var p := _ground_under(b.position)
				if p.is_finite():
					set_spot(p)
			_press = Vector2.INF
	if _view.handle(event):
		get_viewport().set_input_as_handled()


func _ground_under(at: Vector2) -> Vector2:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return Vector2.INF
	var o := cam.project_ray_origin(at)
	var d := cam.project_ray_normal(at)
	var t := 0.5
	while t < 3000.0:
		var p := o + d * t
		var gap := p.y - TerrainSurfaceQuery.ground_height_at(_main, p.x, p.z)
		if gap <= 0.0:
			return Vector2(p.x, p.z)
		t += maxf(0.25, gap * 0.4)
	return Vector2.INF


# --- what the player chose --------------------------------------------------

func _load() -> void:
	var c := ConfigFile.new()
	var o := {}
	if c.load(CFG) == OK:
		for k in SolarAccessPlan.DEFAULTS:
			if c.has_section_key("options", k):
				o[k] = c.get_value("options", k)
		_ramp = str(c.get_value("look", "ramp", "heat"))
		_s_per_picture = clampf(float(c.get_value("look", "s_per_picture", 0.03)), 0.004, 0.5)
	options = SolarAccessPlan.resolve(o)


func _save() -> void:
	var c := ConfigFile.new()
	for k in SolarAccessPlan.DEFAULTS:
		c.set_value("options", k, options[k])
	c.set_value("look", "ramp", _ramp)
	c.set_value("look", "s_per_picture", _s_per_picture)
	c.save(CFG)
