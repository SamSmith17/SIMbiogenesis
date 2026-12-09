class_name RealStormsPanel
extends VBoxContainer
## The "Real storms" block of the Storms section (F-048 slice 10): real tornadoes and tropical cyclones
## that passed near this place ("Near here"), a hand list of famous ones ("Famous"), and two ways to
## bring one into the world: on its real day (a storm that really passed here), or moved so it comes
## over the site in a few hours. The record is made by StormArchive and goes through
## ExtremeWeather.add_storm_event, so the list, the timeline band, Watch and Remove all work as for
## any other storm. Controls are named rs_*.

var host: Control = null

var _search: LineEdit = null
var _near_list: ItemList = null
var _fam_list: ItemList = null
var _near_label: Label = null
var _empty: Label = null
var _summary: Label = null
var _real_btn: Button = null
var _here_btn: Button = null
var _goto_btn: Button = null
var _in_row: Control = null
var _in_h := 3.0
var _near: Array = []
var _fam: Array = []
var _near_key := ""
var _sel := {}                  # the selected row
var _sel_near := false          # ...and whether it is from the "Near here" list
var _last_id := ""
var _tick := 0.0
var _stale := false             # the sentence is for another arrival hour


func _ready() -> void:
	name = "RealStormsPanel"
	add_theme_constant_override("separation", 6)
	add_child(SectionHeader.make("Real storms", "wind"))
	_search = LineEdit.new()
	_search.name = "rs_search"
	_search.placeholder_text = I18n.t("Search by name or year")
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t: String) -> void: _fill())
	add_child(_search)
	_near_label = Label.new()
	_near_label.text = I18n.t("Near here")
	_near_label.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(_near_label)
	_near_list = _make_list("rs_near", true)
	add_child(_near_list)
	_empty = Label.new()
	_empty.name = "rs_empty"
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.custom_minimum_size = Vector2(380, 0)
	_empty.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_empty.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(_empty)
	var fl := Label.new()
	fl.text = I18n.t("Famous")
	fl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(fl)
	_fam_list = _make_list("rs_famous", false)
	add_child(_fam_list)
	_summary = Label.new()
	_summary.name = "rs_summary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.custom_minimum_size = Vector2(380, 0)
	_summary.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_summary.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	add_child(_summary)
	_in_row = FormRow.slider("Arrives in", 1.0, 72.0, _in_h, 1.0, " h",
		func(v: float) -> void:
			_in_h = v
			_stale = true
			_update_buttons(), "Hours from the clock until the strongest part of it is over the site.", "rs_in_h")
	add_child(_in_row)
	var br := HBoxContainer.new()
	br.add_theme_constant_override("separation", 8)
	_real_btn = Button.new()
	_real_btn.name = "rs_add_real"
	_real_btn.text = I18n.t("On its real day")
	_real_btn.tooltip_text = I18n.t("Its real track at its real time. Only for a storm that really came by here.")
	_real_btn.pressed.connect(func() -> void: add_real())
	br.add_child(_real_btn)
	_here_btn = Button.new()
	_here_btn.name = "rs_add_here"
	_here_btn.pressed.connect(func() -> void: add_here())
	br.add_child(_here_btn)
	_goto_btn = Button.new()
	_goto_btn.name = "rs_goto"
	_goto_btn.text = I18n.t("Go to it")
	_goto_btn.tooltip_text = I18n.t("Moves the clock to just before the storm you added.")
	_goto_btn.pressed.connect(func() -> void: go_to(_last_id))
	_goto_btn.visible = false
	br.add_child(_goto_btn)
	add_child(br)
	visibility_changed.connect(refresh)
	refresh()


func _make_list(id: String, near: bool) -> ItemList:
	var l := ItemList.new()
	l.name = id
	l.custom_minimum_size = Vector2(380, 116)
	l.auto_height = false
	l.select_mode = ItemList.SELECT_SINGLE
	l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	l.item_selected.connect(func(i: int) -> void: _on_pick(near, i))
	return l


func _process(delta: float) -> void:
	_tick += delta
	if _stale and _tick > 0.2:
		_stale = false
		_summary.text = _describe(_sel) if not _sel.is_empty() else ""
	if _tick < 1.0 or not is_visible_in_tree():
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


func _site_ll() -> Dictionary:
	var m := _main()
	if m == null or m.get("latitude") == null:
		return {}
	return {"lat": float(m.get("latitude")), "lon": float(m.get("longitude"))}


func _site_xz() -> Vector2:
	return SiteCentre.xz(_main())


func _now_h() -> float:
	var m := _main()
	return float(m.call("get_absolute_hours")) if m != null else 0.0


## Reads the near list again when the place has changed, and the famous list the first time.
func refresh() -> void:
	if _near_list == null:
		return
	var ll := _site_ll()
	var key := "none" if ll.is_empty() else "%.3f,%.3f" % [float(ll["lat"]), float(ll["lon"])]
	if key == _near_key and not _fam.is_empty():
		return
	_near_key = key
	if not StormArchive.available():
		_near = []
		_fam = []
		_empty.text = I18n.t("The storm records are missing from this copy of the game.")
		_fill()
		return
	_near = StormArchive.near(float(ll["lat"]), float(ll["lon"])) if not ll.is_empty() else []
	_fam = StormArchive.famous({"lon": float(ll.get("lon", 0.0))})
	_fill()


func _row_text(r: Dictionary, with_km: bool) -> String:
	var t := "%s  -  %s" % [str(r["name"]), str(r["date"]).left(10)]
	if not str(r["name"]).begins_with(str(r["strength"])):
		t += "  -  " + str(r["strength"])
	if with_km:
		t += "  -  " + UnitsPref.dist_short(float(r["closest_km"]) * 1000.0)
	return t


func _matches(r: Dictionary) -> bool:
	var q := _search.text.strip_edges().to_lower()
	return q.is_empty() or (str(r["name"]) + " " + str(r["date"]) + " " + str(r.get("blurb", ""))).to_lower().contains(q)


func _fill() -> void:
	if _near_list == null:
		return
	_near_list.clear()
	_fam_list.clear()
	var shown_near: Array = []
	for r: Dictionary in _near:
		if _matches(r):
			shown_near.append(r)
			_near_list.add_item(_row_text(r, true))
	var shown_fam: Array = []
	for r: Dictionary in _fam:
		if bool(r["found"]) and _matches(r):
			shown_fam.append(r)
			_fam_list.add_item(_row_text(r, false) if not str(r["date"]).is_empty() else str(r["name"]))
			_fam_list.set_item_tooltip(_fam_list.item_count - 1, str(r["blurb"]))
	_near_list.set_meta("rows", shown_near)
	_fam_list.set_meta("rows", shown_fam)
	if StormArchive.available():
		if _near.is_empty():
			_empty.text = I18n.t("No tornado or tropical storm in the records has passed near here. Pick a famous one and move it here.")
		elif shown_near.is_empty():
			_empty.text = I18n.t("None of the storms near here match that search.")
		else:
			_empty.text = ""
	_empty.visible = not _empty.text.is_empty()
	_near_list.visible = not shown_near.is_empty()
	_fam_list.visible = not shown_fam.is_empty()
	_near_label.text = I18n.f("Near here ({n})", {"n": _near.size()})
	_sel = {}
	_summary.text = ""
	_update_buttons()


func _on_pick(near: bool, i: int) -> void:
	var rows: Array = (_near_list if near else _fam_list).get_meta("rows", [])
	if i < 0 or i >= rows.size():
		return
	_select(rows[i] as Dictionary, near)


## Selects a row (also called by checks).
func _select(row: Dictionary, near: bool) -> void:
	_sel = row
	_sel_near = near
	if near:
		_fam_list.deselect_all()
	else:
		_near_list.deselect_all()
	_summary.text = _describe(row)
	_update_buttons()


func select_famous(key: String) -> bool:
	for i in (_fam_list.get_meta("rows", []) as Array).size():
		if str(((_fam_list.get_meta("rows") as Array)[i] as Dictionary)["key"]) == key:
			_fam_list.select(i)
			_on_pick(false, i)
			return true
	return false


func select_near(id: String) -> bool:
	var rows: Array = _near_list.get_meta("rows", [])
	for i in rows.size():
		if str((rows[i] as Dictionary)["id"]) == id:
			_near_list.select(i)
			_on_pick(true, i)
			return true
	return false


## One paragraph: what it does at the site (as moved here, or as it was), and where its numbers come from.
func _describe(row: Dictionary) -> String:
	var ll := _site_ll()
	if ll.is_empty():
		return ""
	var opts := {"name": str(row["name"]), "mode": "replay" if _sel_near else "transplant", "site_xz": _site_xz(), "arrives_abs_h": _now_h() + _in_h}
	var res := StormArchive.make(str(row["id"]), ll, opts)
	if not bool(res["ok"]):
		return str(res["error"])
	var parts: Array = [StormPlan.words(res["record"], _site_xz()), StormArchive.provenance(row)]
	var notes: Array = res["notes"]
	if not notes.is_empty():
		parts.append(" ".join(PackedStringArray(notes)))
	return "\n".join(PackedStringArray(parts))


func _update_buttons() -> void:
	if _real_btn == null:
		return
	var has := not _sel.is_empty()
	_real_btn.disabled = not (has and _sel_near)
	_here_btn.disabled = not has
	_here_btn.text = I18n.f("Here, in {n} h", {"n": int(_in_h)})
	_goto_btn.visible = not _last_id.is_empty()


func selection() -> Dictionary:
	return _sel.duplicate(true)


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func near_rows() -> Array:
	return _near.duplicate(true)


func famous_rows() -> Array:
	return _fam.duplicate(true)


## Adds the selected storm on its real day. {} when nothing is selected or it is not a near one.
func add_real() -> Dictionary:
	if _sel.is_empty() or not _sel_near:
		return {}
	return _add({"mode": "replay"})


## Adds the selected storm moved so it comes over the site `_in_h` hours from the clock.
func add_here(hours: float = -1.0) -> Dictionary:
	if _sel.is_empty():
		return {}
	if hours > 0.0:
		_in_h = hours
	return _add({"mode": "transplant", "arrives_abs_h": _now_h() + _in_h})


func _add(opts: Dictionary) -> Dictionary:
	var ll := _site_ll()
	var xw := _xw()
	if ll.is_empty() or xw == null:
		return {}
	opts["site_xz"] = _site_xz()
	opts["name"] = str(_sel["name"])
	var res := StormArchive.make(str(_sel["id"]), ll, opts)
	if not bool(res["ok"]):
		_toast(str(res["error"]), 2)
		return {}
	var kept: Dictionary = xw.call("add_storm_event", res["record"])
	if kept.is_empty():
		_toast("Could not add that storm (the world has too many).", 2)
		return {}
	_last_id = str(kept["id"])
	_toast(I18n.f("{name} added.", {"name": str(kept.get("label", ""))}), 0)
	_update_buttons()
	return kept


## Moves the clock to just before the storm is felt at the site.
func go_to(id: String) -> void:
	var xw := _xw()
	var m := _main()
	if xw == null or m == null or id.is_empty():
		return
	for e: Variant in xw.call("storm_events") as Array:
		if str((e as Dictionary)["id"]) == id:
			var sm := StormPlan.summary(e as Dictionary, _site_xz())
			var h := float(sm["first_h"]) if bool(sm["hits"]) else StormEvent.start_h(e as Dictionary)
			m.call("set_absolute_hours", h - StormPlan.WATCH_LEAD_H)
			return


func _toast(msg: String, level: int) -> void:
	var m := _main()
	if m != null and m.has_method("show_toast"):
		m.call("show_toast", msg, level, 4.0)
