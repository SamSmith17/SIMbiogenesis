class_name SolarStormPanel
extends VBoxContainer
## The "Solar storm" block of the Storms section (F-048 slice 13): the Kp at the clock, a storm of a chosen
## strength added to the world, and the famous ones (1859, 1921, 1989, 2003, 2024). The numbers come from
## SolarStormPlan; the world's list is ExtremeWeather's (solar_storms). A storm only counts while extreme
## weather is on. Controls are named ss_*.

const G_CHOICES := [[1, "G1  minor (Kp 5)"], [2, "G2  moderate (Kp 6)"], [3, "G3  strong (Kp 7)"],
	[4, "G4  severe (Kp 8)"], [5, "G5  extreme (Kp 9)"]]

var host: Control = null

var _g := 4
var _in_h := 2.0
var _hours := 36.0
var _fam_in_h := 3.0
var _now_lbl: Label = null
var _summary: Label = null
var _list_box: VBoxContainer = null
var _list_sig := ""
var _fam_list: ItemList = null
var _fam_summary: Label = null
var _real_btn: Button = null
var _here_btn: Button = null
var _fam_sel := ""
var _status := {}
var _tick := 0.0


func _ready() -> void:
	name = "SolarStormPanel"
	add_theme_constant_override("separation", 6)
	add_child(SectionHeader.make("Solar storm", "sun"))
	_now_lbl = Label.new()
	_now_lbl.name = "ss_now"
	_now_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_now_lbl.custom_minimum_size = Vector2(380, 0)
	_now_lbl.tooltip_text = I18n.t("Kp is the planetary geomagnetic index, 0 to 9, measured every 3 hours. NOAA's G scale names the storms: G1 is Kp 5, G5 is Kp 9.")
	_now_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(_now_lbl)
	var gr := FormRow.option("Strength", G_CHOICES,
		func(v: Variant) -> void:
			_g = int(v)
			_update_summary(), "NOAA's G scale: G1 (Kp 5) is a minor storm, G5 (Kp 9) is extreme. A G4 sometimes takes the grid down, a G5 always does.",
		"ss_g")
	(gr.control as OptionButton).select(_g - 1)
	add_child(gr)
	add_child(FormRow.slider("Arrives in", 0.0, 120.0, _in_h, 0.5, " h",
		func(v: float) -> void:
			_in_h = v
			_update_summary(), "Hours from the clock until the Kp starts to climb.", "ss_in"))
	add_child(FormRow.slider("Lasts", 6.0, 96.0, _hours, 1.0, " h",
		func(v: float) -> void:
			_hours = v
			_update_summary(), "From the start of the climb to the Kp being quiet again. It climbs in the first sixth, holds a quarter, and falls over the rest.", "ss_hours"))
	_summary = Label.new()
	_summary.name = "ss_summary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.custom_minimum_size = Vector2(380, 0)
	_summary.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_summary.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(_summary)
	var br := HBoxContainer.new()
	br.add_theme_constant_override("separation", 8)
	var add_b := Button.new()
	add_b.name = "ss_add"
	add_b.text = I18n.t("Add this storm")
	add_b.pressed.connect(func() -> void: add_current(false))
	br.add_child(add_b)
	var addw := Button.new()
	addw.name = "ss_add_watch"
	addw.text = I18n.t("Add and watch")
	addw.pressed.connect(func() -> void: add_current(true))
	br.add_child(addw)
	add_child(br)
	_list_box = VBoxContainer.new()
	_list_box.name = "ss_list"
	_list_box.add_theme_constant_override("separation", 3)
	add_child(_list_box)
	# The famous ones.
	var fl := Label.new()
	fl.text = I18n.t("Famous solar storms")
	fl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(fl)
	_fam_list = ItemList.new()
	_fam_list.name = "ss_famous"
	_fam_list.custom_minimum_size = Vector2(380, 110)
	_fam_list.auto_height = false
	_fam_list.select_mode = ItemList.SELECT_SINGLE
	_fam_list.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	for r: Dictionary in SolarStormFamous.LIST:
		_fam_list.add_item(str(r["name"]))
		_fam_list.set_item_metadata(_fam_list.item_count - 1, str(r["key"]))
		_fam_list.set_item_tooltip(_fam_list.item_count - 1, str(r["blurb"]))
	_fam_list.item_selected.connect(func(i: int) -> void: pick_famous(str(_fam_list.get_item_metadata(i))))
	add_child(_fam_list)
	_fam_summary = Label.new()
	_fam_summary.name = "ss_fam_summary"
	_fam_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_fam_summary.custom_minimum_size = Vector2(380, 0)
	_fam_summary.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_fam_summary.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(_fam_summary)
	add_child(FormRow.slider("Arrives in", 1.0, 72.0, _fam_in_h, 1.0, " h",
		func(v: float) -> void:
			_fam_in_h = v
			_update_fam(), "Hours from the clock until its Kp starts to climb.", "ss_fam_in"))
	var fb := HBoxContainer.new()
	fb.add_theme_constant_override("separation", 8)
	_real_btn = Button.new()
	_real_btn.name = "ss_add_real"
	_real_btn.text = I18n.t("On its real day")
	_real_btn.pressed.connect(func() -> void: add_real(_fam_sel))
	fb.add_child(_real_btn)
	_here_btn = Button.new()
	_here_btn.name = "ss_add_here"
	_here_btn.text = I18n.t("Here, in N h")
	_here_btn.pressed.connect(func() -> void: add_here(_fam_sel))
	fb.add_child(_here_btn)
	add_child(fb)
	_update_fam()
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


func _now_h() -> float:
	var m := _main()
	return float(m.call("get_absolute_hours")) if m != null else 0.0


func _clock() -> CelestialClock:
	var m := _main()
	var c: Variant = m.get("clock") if m != null else null
	return c as CelestialClock if c is CelestialClock else null


## The Kp at the clock: {kp, source, text}.
func now_kp() -> Dictionary:
	var sw := get_node_or_null("/root/SpaceWeather")
	var m := _main()
	var clk := _clock()
	if sw == null or m == null or clk == null:
		return {"kp": 0.0, "source": "assumed", "text": ""}
	var unix := GlobeWeather.unix_from_jd(float(clk.call("get_julian_day_utc")))
	var r: Dictionary = sw.call("kp_at", unix)
	var kp := float(r.get("kp", 0.0))
	var g := SolarStormEvent.g_level(kp)
	var src := str(r.get("source", "assumed"))
	var text := I18n.f("Kp {k} now: {state} ({src}).", {"k": "%.1f" % kp,
		"state": (SolarStormPlan.g_text(kp) + " storm") if g > 0 else I18n.t("quiet"), "src": SolarStormPlan.source_word(src)})
	return {"kp": kp, "source": src, "text": text}


## The choices as SolarStormPlan.make wants them.
func choices() -> Dictionary:
	return {"g": _g, "in_h": _in_h, "hours": _hours, "now_h": _now_h()}


func preview() -> Dictionary:
	return SolarStormPlan.make(choices())


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func _update_summary() -> void:
	if _summary == null:
		return
	var t := SolarStormPlan.words(preview())
	if _summary.text != t:
		_summary.text = t


func add_current(watch_it: bool) -> Dictionary:
	var kept := _add(preview())
	if not kept.is_empty() and watch_it:
		watch(str(kept["id"]))
	return kept


func _add(ev: Dictionary) -> Dictionary:
	var xw := _xw()
	if xw == null or ev.is_empty():
		return {}
	var kept: Dictionary = xw.call("add_solar_storm", ev)
	if kept.is_empty():
		_toast("Could not add that storm (the world holds as many as it can).", 2)
		return {}
	_toast(I18n.f("{name} added.", {"name": str(kept.get("label", ""))}), 0)
	refresh()
	return kept


func _storm(id: String) -> Dictionary:
	var xw := _xw()
	if xw != null:
		for e: Variant in xw.call("solar_storms") as Array:
			if str((e as Dictionary)["id"]) == id:
				return e as Dictionary
	return {}


func watch(id: String) -> void:
	var m := _main()
	if m == null:
		return
	if not _enabled():
		_toast("Switch extreme weather on first: solar storms only count while it is on.", 1)
		return
	var ev := _storm(id)
	var why := StormWatch.start_plan(m, SolarStormPlan.watch(ev), str(ev.get("label", "")))
	if why.is_empty():
		var cb: Variant = host.get("close_cb") if host != null else null
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call()
	else:
		_toast(why, 1)


func go_to(id: String) -> void:
	var m := _main()
	var ev := _storm(id)
	if m == null or ev.is_empty():
		return
	m.call("set_absolute_hours", SolarStormEvent.start_h(ev) - SolarStormPlan.WATCH_LEAD_H)


func remove(id: String) -> void:
	var xw := _xw()
	if xw != null and bool(xw.call("remove_solar_storm", id)):
		refresh()


func storm_ids() -> Array:
	var out: Array = []
	var xw := _xw()
	if xw != null:
		for e: Variant in xw.call("solar_storms") as Array:
			out.append(str((e as Dictionary)["id"]))
	return out


## --- the famous ones -------------------------------------------------------------

func pick_famous(key: String) -> void:
	_fam_sel = key
	_update_fam()


func _update_fam() -> void:
	if _fam_summary == null:
		return
	var row := SolarStormFamous.get_row(_fam_sel)
	var has := not row.is_empty()
	_real_btn.disabled = not has
	_here_btn.disabled = not has
	_here_btn.text = I18n.f("Here, in {n} h", {"n": roundi(_fam_in_h)})
	if not has:
		_fam_summary.text = I18n.t("Pick a storm to read about it.")
		_real_btn.tooltip_text = ""
		return
	var t := str(row["blurb"]) + " " + str(row["source"])
	if bool(row["archive"]):
		_real_btn.tooltip_text = I18n.t("Moves the clock to that day: the real Kp record (GFZ Potsdam) drives the aurora; a real power cut is laid over it.")
	else:
		t += " " + I18n.t("It is older than the Kp record, so it is a hand record: Kp, times and the failure are estimates.")
		_real_btn.tooltip_text = I18n.t("Adds the storm on its real date, made from the accounts (older than the Kp record).")
	_here_btn.tooltip_text = I18n.t("The same storm, arriving over this world a few hours from the clock.")
	_fam_summary.text = t


## "On its real day": a storm the Kp record holds only moves the clock there; an older one is laid over
## the world on its own date.
func add_real(key: String) -> Dictionary:
	var row := SolarStormFamous.get_row(key)
	var clk := _clock()
	var m := _main()
	if row.is_empty() or clk == null or m == null:
		return {}
	var start := SolarStormFamous.start_h(row, clk)
	if bool(row["archive"]):
		# The record drives the aurora; a real outage comes in as a replay record of the same storm.
		if float(row.get("blackout_h", 0.0)) > 0.0:
			_add(SolarStormFamous.record(row, start, "replay"))
		m.call("set_absolute_hours", start - 2.0)
		_toast(I18n.f("{name}: the clock is on its real day.", {"name": str(row["name"])}), 0)
		return {"moved": true, "start_h": start}
	var kept := _add(SolarStormFamous.record(row, start, "replay"))
	if not kept.is_empty():
		m.call("set_absolute_hours", start - SolarStormPlan.WATCH_LEAD_H)
	return kept


## "Here, in N h": that storm's shape over this world.
func add_here(key: String) -> Dictionary:
	var row := SolarStormFamous.get_row(key)
	if row.is_empty():
		return {}
	return _add(SolarStormFamous.record(row, _now_h() + _fam_in_h, "directed"))


func _toast(msg: String, level: int) -> void:
	var m := _main()
	if m != null and m.has_method("show_toast"):
		m.call("show_toast", msg, level, 4.0)


func refresh() -> void:
	if _list_box == null:
		return
	_update_summary()
	if _now_lbl != null:
		var nk := now_kp()
		var tx := str(nk["text"])
		if _now_lbl.text != tx:
			_now_lbl.text = tx
	var xw := _xw()
	var list: Array = xw.call("solar_storms") if xw != null else []
	# The ones Storms to come made have their own list.
	list = list.filter(func(e: Dictionary) -> bool: return str(e.get("source", "")) != "generated")
	var sig := str(hash(list))
	if sig != _list_sig:
		_list_sig = sig
		_rebuild_list(list)
	for e: Variant in list:
		var id := str((e as Dictionary)["id"])
		var l: Label = _status.get(id)
		if l != null:
			l.text = SolarStormPlan.words(e as Dictionary)
			l.tooltip_text = l.text


func _rebuild_list(list: Array) -> void:
	_status.clear()
	for c in _list_box.get_children():
		_list_box.remove_child(c)
		c.queue_free()
	for e: Variant in list:
		var ev := e as Dictionary
		var id := str(ev["id"])
		var row := HBoxContainer.new()
		row.name = "ss_row_" + id
		row.add_theme_constant_override("separation", 6)
		var name_l := Label.new()
		name_l.text = str(ev.get("label", id))
		name_l.custom_minimum_size = Vector2(110, 0)
		name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(name_l)
		var st := Label.new()
		st.name = "ss_status_" + id
		st.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		st.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		st.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		st.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		_status[id] = st
		row.add_child(st)
		for spec in [["ss_watch_", "Watch", func() -> void: watch(id)], ["ss_goto_", "Go to", func() -> void: go_to(id)]]:
			var b := Button.new()
			b.name = str(spec[0]) + id
			b.text = str(spec[1])
			b.pressed.connect(spec[2] as Callable)
			row.add_child(b)
		var rm := IconButton.make("trash-2", "Remove this storm", func() -> void: remove(id))
		rm.name = "ss_remove_" + id
		row.add_child(rm)
		_list_box.add_child(row)
