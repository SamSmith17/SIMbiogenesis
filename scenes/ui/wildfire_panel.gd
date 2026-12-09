extends VBoxContainer
## The "Wildfire" block of the Storms section (F-048 slice 8a): choose where a fire starts and the
## weather it burns in, add it, and see "the hour it got here" on the ground. The numbers come from
## WildfirePlan; what spreads is WildfireSpread, worked out by the WildfireRuntime.
##
## Like storms, a fire only counts while extreme weather is on.

## The Storms panel this sits in (its enable / close callbacks are read when needed).
var host: Control = null

var _c := {}
var _in_h := 2.0
var _summary: Label = null
var _list_box: VBoxContainer = null
var _list_sig := ""
var _status := {}
var _tick := 0.0
var _clock := CelestialClock.new()


func _ready() -> void:
	name = "WildfirePanel"
	add_theme_constant_override("separation", 6)
	_c = WildfirePlan.defaults()
	add_child(SectionHeader.make("Wildfire", "flame"))
	var metric := UnitsPref.metric()
	var df := 1.0 if metric else 3.28084
	var du := " m" if metric else " ft"
	var sf := 3.6 if metric else 2.23694
	var su := " km/h" if metric else " mph"
	add_child(FormRow.option("Weather", [["red_flag", "Red flag: hot, dry, windy"], ["weather", "This world's own weather"]],
		func(v: Variant) -> void:
			_c["cond"] = str(v)
			_update_summary(), "", "wf_cond"))
	add_child(FormRow.slider("Distance away", 500.0 * df, 4000.0 * df, float(_c["dist_m"]) * df, 100.0, du,
		func(v: float) -> void:
			_c["dist_m"] = v / df
			_update_summary(), "How far from the site it starts.", "wf_dist"))
	add_child(FormRow.option("Starts", [[-1.0, "Upwind of the site"], [0.0, "To the north"], [45.0, "To the north-east"],
		[90.0, "To the east"], [135.0, "To the south-east"], [180.0, "To the south"], [225.0, "To the south-west"],
		[270.0, "To the west"], [315.0, "To the north-west"]],
		func(v: Variant) -> void:
			_c["bearing_deg"] = float(v)
			_update_summary(), "Which side of the site it starts on. A red-flag wind blows from there to the site.", "wf_bearing"))
	add_child(FormRow.slider("Wind", 5.0 * sf, 25.0 * sf, float(_c["wind_ms"]) * sf, 1.0, su,
		func(v: float) -> void:
			_c["wind_ms"] = v / sf
			_update_summary(), "Red flag only: the daytime wind. It eases at night.", "wf_wind"))
	add_child(FormRow.slider("Dryness", 0.5, 2.0, float(_c["dryness"]), 0.1, "×",
		func(v: float) -> void:
			_c["dryness"] = v
			_update_summary(), "Multiplies how fast it spreads. 1 is an ordinary dry summer.", "wf_dry"))
	add_child(FormRow.slider("Starts in", 0.0, 120.0, _in_h, 0.5, " h",
		func(v: float) -> void:
			_in_h = v
			_update_summary(), "Hours from the clock until it is lit.", "wf_in"))
	_summary = Label.new()
	_summary.name = "wf_summary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.custom_minimum_size = Vector2(380, 0)
	_summary.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_summary.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(_summary)
	var br := HBoxContainer.new()
	br.add_theme_constant_override("separation", 8)
	var add_b := Button.new()
	add_b.name = "wf_add"
	add_b.text = "Add this fire"
	add_b.pressed.connect(func() -> void: add_current(false))
	br.add_child(add_b)
	var addw := Button.new()
	addw.name = "wf_add_watch"
	addw.text = "Add and watch"
	addw.pressed.connect(func() -> void: add_current(true))
	br.add_child(addw)
	add_child(br)
	_list_box = VBoxContainer.new()
	_list_box.name = "wf_list"
	_list_box.add_theme_constant_override("separation", 3)
	add_child(_list_box)
	visibility_changed.connect(refresh)
	refresh()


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


func _runtime() -> WildfireRuntime:
	return WildfireRuntime.find(_main())


## The choices as WildfirePlan.make wants them.
func choices() -> Dictionary:
	var c := _c.duplicate()
	c["now_h"] = _now_h()
	c["in_h"] = _in_h
	if str(c["cond"]) == "weather":
		var ws := get_node_or_null("/root/WeatherService")
		if ws != null and ws.has_method("wind_speed_ms") and bool(ws.call("has_data")):
			c["rows"] = WildfirePlan.weather_rows(ws, _clock, _now_h() + _in_h, float(c["hours"]))
	return c


func preview() -> Dictionary:
	return WildfirePlan.make(choices(), _site())


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func _update_summary() -> void:
	if _summary == null:
		return
	var ev := preview()
	var t := I18n.f("It starts at {t}, {d} from the site. Add it to see how it spreads.",
		{"t": StormPlan.clock_text(float(ev.get("ignite_h", 0.0))),
		"d": UnitsPref.dist_short(float(_c["dist_m"]))}) if not ev.is_empty() else ""
	if _summary.text != t:
		_summary.text = t


func add_current(watch_it: bool) -> Dictionary:
	var xw := _xw()
	var ev := preview()
	if xw == null or ev.is_empty():
		return {}
	var kept: Dictionary = xw.call("add_wildfire", ev)
	if kept.is_empty():
		_toast("Could not add that fire (the world has too many).", 2)
		return {}
	_toast(I18n.f("{name} added.", {"name": str(kept.get("label", ""))}), 0)
	refresh()
	if watch_it:
		watch(str(kept["id"]))
	return kept


func _fire(id: String) -> Dictionary:
	var xw := _xw()
	if xw != null:
		for e: Variant in xw.call("wildfires") as Array:
			if str((e as Dictionary)["id"]) == id:
				return e as Dictionary
	return {}


func watch(id: String) -> void:
	var m := _main()
	if m == null:
		return
	if not _enabled():
		_toast("Switch extreme weather on first: fires only count while it is on.", 1)
		return
	var rt := _runtime()
	var plan := WildfirePlan.watch(_fire(id), rt.map_of(id) if rt != null else {})
	if plan.is_empty() and rt != null:
		rt.want(id)
	if plan.is_empty():
		_toast("Still working out how it spreads.", 1)
		return
	var why := StormWatch.start_plan(m, plan, str(_fire(id).get("label", "")))
	if why.is_empty():
		var cb: Variant = host.get("close_cb") if host != null else null
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call()
	else:
		_toast(why, 1)


func go_to(id: String) -> void:
	var m := _main()
	var ev := _fire(id)
	if m == null or ev.is_empty():
		return
	m.call("set_absolute_hours", WildfireEvent.start_h(ev) - WildfirePlan.WATCH_LEAD_H)


func remove(id: String) -> void:
	var xw := _xw()
	if xw != null and bool(xw.call("remove_wildfire", id)):
		var o := WildfireOverlay.find(_main())
		if o != null and o.fire_id == id:
			WildfireOverlay.hide_for(_main())
		refresh()


## The "hour it got here" map of a fire on the ground (one at a time).
func toggle_map(id: String, on: bool) -> void:
	var m := _main()
	if m == null:
		return
	if not on:
		WildfireOverlay.hide_for(m)
		return
	var rt := _runtime()
	var map := rt.map_of(id) if rt != null else {}
	if map.is_empty():
		_toast("Still working out how it spreads.", 1)
		return
	WildfireOverlay.show_for(m, id, map)


func map_shown() -> String:
	var o := WildfireOverlay.find(_main())
	return o.fire_id if o != null else ""


func fire_ids() -> Array:
	var out: Array = []
	var xw := _xw()
	if xw != null:
		for e: Variant in xw.call("wildfires") as Array:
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
	var fires: Array = xw.call("wildfires") if xw != null else []
	# The ones Storms to come made have their own list.
	fires = fires.filter(func(e: Dictionary) -> bool: return str(e.get("source", "")) != "generated")
	var sig := str(hash(fires))
	if sig != _list_sig:
		_list_sig = sig
		_rebuild_list(fires)
	var rt := _runtime()
	for e: Variant in fires:
		var id := str((e as Dictionary)["id"])
		var l: Label = _status.get(id)
		if l != null:
			var map := rt.map_of(id) if rt != null else {}
			l.text = WildfirePlan.words(e as Dictionary, map, _site())
			l.tooltip_text = l.text


func _rebuild_list(fires: Array) -> void:
	_status.clear()
	for c in _list_box.get_children():
		_list_box.remove_child(c)
		c.queue_free()
	for e: Variant in fires:
		var ev := e as Dictionary
		var id := str(ev["id"])
		var row := HBoxContainer.new()
		row.name = "wf_row_" + id
		row.add_theme_constant_override("separation", 6)
		var name_l := Label.new()
		name_l.text = str(ev.get("label", id))
		name_l.custom_minimum_size = Vector2(110, 0)
		name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(name_l)
		var st := Label.new()
		st.name = "wf_status_" + id
		st.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		st.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		st.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		st.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		_status[id] = st
		row.add_child(st)
		var mp := Button.new()
		mp.name = "wf_map_" + id
		mp.text = "Show map"
		mp.toggle_mode = true
		mp.tooltip_text = "Paints the hour the fire gets to each spot on the ground."
		mp.button_pressed = map_shown() == id
		mp.toggled.connect(func(on: bool) -> void: toggle_map(id, on))
		row.add_child(mp)
		for spec in [["wf_watch_", "Watch", func() -> void: watch(id)], ["wf_goto_", "Go to", func() -> void: go_to(id)]]:
			var b := Button.new()
			b.name = str(spec[0]) + id
			b.text = str(spec[1])
			b.pressed.connect(spec[2] as Callable)
			row.add_child(b)
		var rm := IconButton.make("trash-2", "Remove this fire", func() -> void: remove(id))
		rm.name = "wf_remove_" + id
		row.add_child(rm)
		_list_box.add_child(row)
