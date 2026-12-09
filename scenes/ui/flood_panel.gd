class_name FloodPanel
extends VBoxContainer
## The "Flood" block of the Storms section (F-048 slice 9): choose how the water comes, add it, and
## see where it goes. The numbers come from FloodPlan; where the water goes is FloodStage, worked out
## by the FloodRuntime. A flood only counts while extreme weather is on.

const KINDS := [["river", "The river comes up"], ["rain", "From rain: a set amount"],
	["weather", "From this world's rain"], ["gauge", "From the nearest river gauge (US): the last week"],
	["flood", "A real flood at the nearest river gauge (US)"]]

var host: Control = null

var _c := {}
var _kind := "river"
var _summary: Label = null
var _list_box: VBoxContainer = null
var _list_sig := ""
var _status := {}
var _tick := 0.0
var _clock := CelestialClock.new()
var _rows := {}
var _fetch: StreamGaugeFetch = null
var _gauge: Dictionary = {}
var _gauge_msg := ""
var _peaks: Array = []
var _peak_site: Dictionary = {}
var _peak_box: VBoxContainer = null
var _peak_label: Label = null


func _ready() -> void:
	name = "FloodPanel"
	add_theme_constant_override("separation", 6)
	_c = FloodPlan.defaults()
	add_child(SectionHeader.make("Flood", "waves"))
	var metric := UnitsPref.metric()
	var df := 1.0 if metric else 3.28084
	var du := " m" if metric else " ft"
	var mm := 1.0 if metric else 0.0393701
	var mu := " mm" if metric else " in"
	_rows["kind"] = FormRow.option("How", KINDS,
		func(v: Variant) -> void:
			_kind = str(v)
			_show_rows()
			if _kind == "gauge":
				_ask_gauge()
			elif _kind == "flood":
				_ask_peaks()
			_update_summary(), "", "fl_kind")
	add_child(_rows["kind"])
	_rows["rise"] = FormRow.slider("River rises", 0.5 * df, 8.0 * df, float(_c["rise_m"]) * df, 0.1, du,
		func(v: float) -> void:
			_c["rise_m"] = v / df
			_update_summary(), "How far over its normal level the river comes up at the top.", "fl_rise")
	_rows["hours"] = FormRow.slider("Lasts", 12.0, 120.0, float(_c["hours"]), 1.0, " h",
		func(v: float) -> void:
			_c["hours"] = v
			_update_summary(), "From the start of the rise to the river being back in its channel.", "fl_hours")
	_rows["rain"] = FormRow.slider("Rain", 20.0 * mm, 400.0 * mm, float(_c["rain_mm"]) * mm, 5.0 * mm, mu,
		func(v: float) -> void:
			_c["rain_mm"] = v / mm
			_update_summary(), "All the rain of the storm.", "fl_rain")
	_rows["rain_h"] = FormRow.slider("Over", 1.0, 72.0, float(_c["rain_h"]), 1.0, " h",
		func(v: float) -> void:
			_c["rain_h"] = v
			_update_summary(), "How many hours it falls.", "fl_rain_h")
	_rows["soak"] = FormRow.slider("Ground already wet", 0.0, 1.0, float(_c["soak"]), 0.05, "",
		func(v: float) -> void:
			_c["soak"] = v
			_update_summary(), "0 = dry ground that drinks the first rain; 1 = soaked, all of it runs off.", "fl_soak")
	_rows["in"] = FormRow.slider("Starts in", 0.0, 120.0, float(_c["in_h"]), 0.5, " h",
		func(v: float) -> void:
			_c["in_h"] = v
			_update_summary(), "Hours from the clock until it begins.", "fl_in")
	for k in ["rise", "hours", "rain", "rain_h", "soak", "in"]:
		add_child(_rows[k])
	# The gauge's biggest floods (a list that arrives from the network, so its row is made then).
	_peak_box = VBoxContainer.new()
	_peak_box.name = "fl_peaks_box"
	_peak_box.add_theme_constant_override("separation", 4)
	_peak_label = Label.new()
	_peak_label.name = "fl_peaks_note"
	_peak_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_peak_label.custom_minimum_size = Vector2(380, 0)
	_peak_label.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_peak_label.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_peak_box.add_child(_peak_label)
	add_child(_peak_box)
	_summary = Label.new()
	_summary.name = "fl_summary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.custom_minimum_size = Vector2(380, 0)
	_summary.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_summary.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(_summary)
	var br := HBoxContainer.new()
	br.add_theme_constant_override("separation", 8)
	var add_b := Button.new()
	add_b.name = "fl_add"
	add_b.text = "Add this flood"
	add_b.pressed.connect(func() -> void: add_current(false))
	br.add_child(add_b)
	var addw := Button.new()
	addw.name = "fl_add_watch"
	addw.text = "Add and watch"
	addw.pressed.connect(func() -> void: add_current(true))
	br.add_child(addw)
	add_child(br)
	_list_box = VBoxContainer.new()
	_list_box.name = "fl_list"
	_list_box.add_theme_constant_override("separation", 3)
	add_child(_list_box)
	_fetch = StreamGaugeFetch.new()
	add_child(_fetch)
	_show_rows()
	visibility_changed.connect(refresh)
	refresh()


## Only the rows that apply to the way chosen.
func _show_rows() -> void:
	var river := _kind == "river"
	var rain := _kind == "rain"
	(_rows["rise"] as Control).visible = river
	(_rows["hours"] as Control).visible = river
	(_rows["rain"] as Control).visible = rain
	(_rows["rain_h"] as Control).visible = rain
	(_rows["soak"] as Control).visible = rain or _kind == "weather"
	(_rows["in"] as Control).visible = _kind != "gauge" and _kind != "flood"
	if _peak_box != null:
		_peak_box.visible = _kind == "flood"


func _process(delta: float) -> void:
	_tick += delta
	if _tick < 0.5 or not is_visible_in_tree():
		return
	_tick = 0.0
	refresh()


func _main() -> Node:
	var t := get_tree()
	if t == null:
		return null
	var cs := t.current_scene
	if cs != null and cs.has_method("push_clock_claim"):
		return cs
	return t.root.get_node_or_null("Main")


func _xw() -> Node:
	return get_node_or_null("/root/ExtremeWeather")


func _enabled() -> bool:
	var xw := _xw()
	return xw != null and bool(xw.call("is_enabled"))


func _site() -> Vector2:
	return SiteCentre.xz(_main())


func _now_h() -> float:
	var m := _main()
	return float(m.call("get_absolute_hours")) if m != null else 0.0


## The clock of the site's own longitude: a gauge's readings are Unix times.
func _site_clock() -> CelestialClock:
	var m := _main()
	if m != null and m.get("longitude") != null:
		_clock.longitude = float(m.get("longitude"))
	return _clock


func _runtime() -> FloodRuntime:
	return FloodRuntime.find(_main())


func kind() -> String:
	return _kind


## The nearest gauge's last week, asked for when "From the nearest river gauge" is chosen.
func _ask_gauge() -> void:
	var m := _main()
	if m == null or _fetch == null:
		return
	_gauge = {}
	_gauge_msg = I18n.t("Asking the river gauge...")
	var lat := float(m.get("latitude"))
	var lon := float(m.get("longitude"))
	var now := _now_h()
	var clk := _site_clock()
	var d1 := clk.abs_hours_to_date(now)
	var d0 := clk.abs_hours_to_date(now - 8.0 * 24.0)
	var fmt := func(d: Dictionary) -> String: return "%04d-%02d-%02d" % [int(d["year"]), int(d["month"]), int(d["day"])]
	_fetch.fetch(lat, lon, fmt.call(d0), fmt.call(d1), _on_readings)


## A window of a gauge's readings arrived (the last week, or the days of a real flood).
func _on_readings(res: Dictionary) -> void:
	if not bool(res.get("ok", false)):
		_gauge_msg = I18n.t(str(res.get("error", "No gauge.")))
	else:
		var st := StreamGauge.stage_rows(res["readings"])
		if not bool(st["ok"]):
			_gauge_msg = I18n.t("The gauge has too few readings.")
		else:
			_gauge = st
			_gauge["site"] = res["site"]
			_gauge_msg = ""
	_update_summary()


## The nearest gauge's biggest floods since its 15-minute record begins, asked for when "A real flood"
## is chosen. Picking one asks for the days round it.
func _ask_peaks() -> void:
	var m := _main()
	if m == null or _fetch == null:
		return
	_gauge = {}
	_peaks = []
	_gauge_msg = ""
	_peak_label.text = I18n.t("Asking the river gauge for its floods...")
	_clear_peak_row()
	_fetch.fetch_peaks(float(m.get("latitude")), float(m.get("longitude")), func(res: Dictionary) -> void:
		if not bool(res.get("ok", false)):
			_peak_label.text = I18n.t(str(res.get("error", "No gauge.")))
			return
		_peak_site = res["site"]
		_peaks = res["floods"]
		_peak_label.text = I18n.f("{n}, {d} away: its biggest floods since {y}.", {
			"n": str(_peak_site.get("name", "Gauge")), "d": UnitsPref.dist_short(float(_peak_site.get("distance_km", 0.0)) * 1000.0), "y": str(_peak_site.get("begin", "")).left(4)})
		_build_peak_row())


func _clear_peak_row() -> void:
	var old := _peak_box.get_node_or_null("fl_peak_row")
	if old != null:
		_peak_box.remove_child(old)
		old.queue_free()


func _build_peak_row() -> void:
	_clear_peak_row()
	var items: Array = [[-1, I18n.t("Choose a flood...")]]
	for i in _peaks.size():
		var p: Dictionary = _peaks[i]
		items.append([i, I18n.f("{d}: stage {s}", {"d": str(p["date"]), "s": UnitsPref.len_small(float(p["stage_ft"]) * StreamGauge.FT_TO_M)})])
	var row := FormRow.option("Flood", items, func(v: Variant) -> void: _pick_peak(int(v)), "A flood the gauge recorded. The two days before it and the five after are asked for.", "fl_peak")
	row.name = "fl_peak_row"
	_peak_box.add_child(row)


## Asks the gauge for the days of one of its floods.
func _pick_peak(i: int) -> void:
	_gauge = {}
	if i < 0 or i >= _peaks.size():
		_update_summary()
		return
	var w := StreamGauge.flood_window(str((_peaks[i] as Dictionary)["date"]))
	if w.is_empty():
		return
	_gauge_msg = I18n.t("Asking the river gauge...")
	_update_summary()
	_site_clock()
	_fetch.fetch_window(_peak_site, str(w["start"]), str(w["end"]), _on_readings)


## The peak list's choices, for checks.
func peaks() -> Array:
	return _peaks.duplicate(true)


func pick_peak(i: int) -> void:
	_pick_peak(i)


## The choices as FloodPlan.make wants them.
func choices() -> Dictionary:
	var c := _c.duplicate()
	c["now_h"] = _now_h()
	c["kind"] = "rain" if _kind == "weather" else _kind
	if _kind == "weather":
		var ws := get_node_or_null("/root/WeatherService")
		if ws != null and bool(ws.call("has_data")):
			c["weather"] = true
			c["rows"] = FloodPlan.weather_rows(ws, _clock, _now_h() + float(c["in_h"]), 48.0)
	elif _kind == "gauge" or _kind == "flood":
		if _gauge.is_empty():
			c["kind"] = "none"
		else:
			c["kind"] = "gauge"
			c["stage"] = _gauge["stage"]
			c["in_h"] = 0.0
			# Hours since the first reading, on the site's clock.
			c["now_h"] = SiteTime.unix_to_site_abs(_site_clock(), float(_gauge["start_unix"]))
			c["source"] = "replay"
	return c


func preview() -> Dictionary:
	return FloodPlan.make(choices())


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func _update_summary() -> void:
	if _summary == null:
		return
	var ev := preview()
	var t := ""
	if (_kind == "gauge" or _kind == "flood") and ev.is_empty():
		t = _gauge_msg if not _gauge_msg.is_empty() or _kind == "gauge" else I18n.t("Choose one of the gauge's floods.")
	elif not ev.is_empty():
		t = I18n.f("It starts at {t}. Add it to see where the water goes.", {"t": StormPlan.clock_text(FloodEvent.start_h(ev))})
		if _kind == "gauge" or _kind == "flood":
			# A recorded flood may be years back, so say the day. It is laid on this site's own main stream.
			t = I18n.f("It starts on {t}. Add it to see where the water goes here.", {"t": SiteTime.format_abs(_site_clock(), FloodEvent.start_h(ev))})
			t = I18n.f("{n}: {m} over normal at its highest, put on this site's main stream. ", {"n": str((_gauge.get("site", {}) as Dictionary).get("name", "Gauge")),
				"m": UnitsPref.len_small(float(_gauge["peak_m"]))}) + t
	if _summary.text != t:
		_summary.text = t


func add_current(watch_it: bool) -> Dictionary:
	var xw := _xw()
	var ev := preview()
	if xw == null or ev.is_empty():
		return {}
	var kept: Dictionary = xw.call("add_flood", ev)
	if kept.is_empty():
		_toast("Could not add that flood (the world has too many).", 2)
		return {}
	_toast(I18n.f("{name} added.", {"name": str(kept.get("label", ""))}), 0)
	refresh()
	if watch_it:
		watch(str(kept["id"]))
	return kept


func _flood(id: String) -> Dictionary:
	var xw := _xw()
	if xw != null:
		for e: Variant in xw.call("floods") as Array:
			if str((e as Dictionary)["id"]) == id:
				return e as Dictionary
	return {}


func watch(id: String) -> void:
	var m := _main()
	if m == null:
		return
	if not _enabled():
		_toast("Switch extreme weather on first: floods only count while it is on.", 1)
		return
	var rt := _runtime()
	var plan := FloodPlan.watch(_flood(id), rt.map_of(id) if rt != null else {})
	if plan.is_empty() and rt != null:
		rt.want(id)
	if plan.is_empty():
		_toast("Still working out where the water goes.", 1)
		return
	var why := StormWatch.start_plan(m, plan, str(_flood(id).get("label", "")))
	if why.is_empty():
		var cb: Variant = host.get("close_cb") if host != null else null
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call()
	else:
		_toast(why, 1)


func go_to(id: String) -> void:
	var m := _main()
	var ev := _flood(id)
	if m == null or ev.is_empty():
		return
	m.call("set_absolute_hours", FloodEvent.start_h(ev) - FloodPlan.WATCH_LEAD_H)


func remove(id: String) -> void:
	var xw := _xw()
	if xw != null and bool(xw.call("remove_flood", id)):
		var o := FloodOverlay.find(_main())
		if o != null and o.flood_id == id:
			FloodOverlay.hide_for(_main())
		refresh()


## The highest-water map of a flood on the ground (one at a time).
func toggle_map(id: String, on: bool) -> void:
	var m := _main()
	if m == null:
		return
	if not on:
		FloodOverlay.hide_for(m)
		return
	var rt := _runtime()
	var map := rt.map_of(id) if rt != null else {}
	if map.is_empty():
		_toast("Still working out where the water goes.", 1)
		return
	FloodOverlay.show_for(m, id, map)


func map_shown() -> String:
	var o := FloodOverlay.find(_main())
	return o.flood_id if o != null else ""


func flood_ids() -> Array:
	var out: Array = []
	var xw := _xw()
	if xw != null:
		for e: Variant in xw.call("floods") as Array:
			out.append(str((e as Dictionary)["id"]))
	return out


func _toast(msg: String, level: int) -> void:
	var m := _main()
	if m != null and m.has_method("show_toast"):
		m.call("show_toast", msg, level, 4.0)


func refresh() -> void:
	if _list_box == null:
		return
	_update_summary()
	var xw := _xw()
	var floods: Array = xw.call("floods") if xw != null else []
	# The ones Storms to come made have their own list.
	floods = floods.filter(func(e: Dictionary) -> bool: return str(e.get("source", "")) != "generated")
	var sig := str(hash(floods))
	if sig != _list_sig:
		_list_sig = sig
		_rebuild_list(floods)
	var rt := _runtime()
	for e: Variant in floods:
		var id := str((e as Dictionary)["id"])
		var l: Label = _status.get(id)
		if l != null:
			var map := rt.map_of(id) if rt != null else {}
			l.text = FloodPlan.words(e as Dictionary, map)
			l.tooltip_text = l.text


func _rebuild_list(floods: Array) -> void:
	_status.clear()
	for c in _list_box.get_children():
		_list_box.remove_child(c)
		c.queue_free()
	for e: Variant in floods:
		var ev := e as Dictionary
		var id := str(ev["id"])
		var row := HBoxContainer.new()
		row.name = "fl_row_" + id
		row.add_theme_constant_override("separation", 6)
		var name_l := Label.new()
		name_l.text = str(ev.get("label", id))
		name_l.custom_minimum_size = Vector2(110, 0)
		name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(name_l)
		var st := Label.new()
		st.name = "fl_status_" + id
		st.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		st.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		st.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		st.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		_status[id] = st
		row.add_child(st)
		var mp := Button.new()
		mp.name = "fl_map_" + id
		mp.text = "Show map"
		mp.toggle_mode = true
		mp.tooltip_text = "Paints the highest the water gets at each spot on the ground."
		mp.button_pressed = map_shown() == id
		mp.toggled.connect(func(on: bool) -> void: toggle_map(id, on))
		row.add_child(mp)
		for spec in [["fl_watch_", "Watch", func() -> void: watch(id)], ["fl_goto_", "Go to", func() -> void: go_to(id)]]:
			var b := Button.new()
			b.name = str(spec[0]) + id
			b.text = str(spec[1])
			b.pressed.connect(spec[2] as Callable)
			row.add_child(b)
		var rm := IconButton.make("trash-2", "Remove this flood", func() -> void: remove(id))
		rm.name = "fl_remove_" + id
		row.add_child(rm)
		_list_box.add_child(row)
