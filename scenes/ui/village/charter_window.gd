extends Node

## The village's charter window (F-056): what the members want and how it is
## going. Three tabs:
## - Charter: name, vision, goals (each with how it is going), the budget and
##   planned events. Edits wait in a draft until Apply.
## - Agenda: every project by state; Order now, Hold / Allow, move up / down
##   (the council takes the first project that helps a goal, so the order is
##   the members' priority).
## - Money: the fund now, the low point, month by month.
## Opened by Main.open_village_charter(tab); the HUD pill is the way in.

const TABS := ["charter", "agenda", "money"]
const TAB_LABELS := {"charter": "Charter", "agenda": "Agenda", "money": "Money"}
const STATE_WORDS := {"proposed": "Planned", "held": "On hold", "ordered": "Ordered",
	"delivered": "Delivered", "building": "Building", "done": "Built"}
const STATE_ORDER := ["building", "delivered", "ordered", "proposed", "held", "done"]
const GOAL_COLORS := {"met": UITheme.C_OK, "on_track": UITheme.C_OK, "behind": UITheme.C_WARN,
	"missed": UITheme.C_ERROR, "failed": UITheme.C_ERROR, "slipped": UITheme.C_WARN}

var _rt: Node = null
var _main: Node = null
var _frame: ModalFrame = null
var _tab := "charter"
var _tab_bar: HBoxContainer = null
var _content: VBoxContainer = null
var _draft: Dictionary = {}
var _dirty := false
var _apply_btn: Button = null
var _note: Label = null
var _stale := false


func setup(rt: Node, main: Node) -> void:
	_rt = rt
	_main = main
	_frame = ModalFrame.create("Charter", "", Vector2(1040, 760), "village_charter")
	add_child(_frame)
	_tab_bar = HBoxContainer.new()
	_tab_bar.name = "Tabs"
	_tab_bar.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_frame.body.add_child(_tab_bar)
	for t in TABS:
		var b := Button.new()
		b.name = "tab_" + t
		b.text = TAB_LABELS[t]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(func() -> void: set_tab(t))
		_tab_bar.add_child(b)
	_note = Label.new()
	_note.name = "note"
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.add_theme_color_override("font_color", UITheme.C_WARN)
	_note.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_note.visible = false
	_frame.body.add_child(_note)
	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", UITheme.SPACE_SM)
	_frame.body.add_child(_content)
	_frame.add_button("Chronicle…", ModalFrame.SECONDARY, func() -> void:
		close()
		if _main != null and _main.has_method("open_village_chronicle"):
			_main.call("open_village_chronicle"), "The year as bullet points").name = "to_chronicle"
	_apply_btn = _frame.add_button("Apply", ModalFrame.PRIMARY, apply_draft, "Save the charter's changes")
	_apply_btn.name = "apply"
	_frame.add_button("Close", ModalFrame.SECONDARY, close).name = "close"
	if _rt != null and _rt.has_signal("changed"):
		_rt.connect("changed", func() -> void: _stale = true)


func open(tab: String = "") -> void:
	_reset_draft()
	if TABS.has(tab):
		_tab = tab
	_frame.open()
	_rebuild()


func close() -> void:
	_frame.close()


func is_open() -> bool:
	return _frame != null and _frame.is_open()


func frame() -> ModalFrame:
	return _frame


func set_tab(t: String) -> void:
	if not TABS.has(t):
		return
	_tab = t
	_rebuild()


func tab() -> String:
	return _tab


func _host() -> VillageHost:
	return _rt.get("host") as VillageHost if _rt != null else null


func _reset_draft() -> void:
	var h := _host()
	_draft = h.agenda.charter.duplicate(true) if h != null else VillageCharter.defaults()
	_dirty = false


func _process(_delta: float) -> void:
	if _stale and is_open() and _tab != "charter":
		_stale = false
		_rebuild()
	if _apply_btn != null:
		_apply_btn.disabled = not _dirty


# -- Building the tabs ---------------------------------------------------------------

func _rebuild() -> void:
	_stale = false
	for b in _tab_bar.get_children():
		(b as Button).set_pressed_no_signal(b.name == "tab_" + _tab)
		UITheme.style_toggle(b as Button, b.name == "tab_" + _tab, UITheme.FONT_MD)
		(b as Button).custom_minimum_size = Vector2(110, 34)
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	var h := _host()
	if h == null:
		_frame.set_title("Charter", "This world has no village yet")
		_content.add_child(EmptyState.make("sprout", "This world has no charter. A village starts from a design with a charter (the Radial Ten Year One world has one)."))
		return
	var d := int(_rt.call("today"))
	_frame.set_title("%s: charter" % h.title, "Day %d · %s in the fund · %d people" % [maxi(d, 0),
		"$" + UiText.thousands(roundi(h.agenda.ledger.cash)), h.call("_people")])
	match _tab:
		"charter":
			_build_charter(h, d)
		"agenda":
			_build_agenda(h, d)
		"money":
			_build_money(h)


func _label(text: String, size: int = UITheme.FONT_MD, color: Color = UITheme.C_TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _card() -> VBoxContainer:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", UITheme.card_style())
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_child(pc)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", UITheme.SPACE_XS)
	pc.add_child(v)
	return v


func _button(text: String, name_id: String, cb: Callable, tip: String = "") -> Button:
	var b := Button.new()
	b.text = text
	b.name = name_id
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(b)
	b.pressed.connect(cb)
	return b


func _date_of(day: int) -> String:
	var start := float(_rt.get("start_h")) if _rt != null else NAN
	var clock: Variant = _main.get("clock") if _main != null else null
	if is_nan(start) or clock == null:
		return "day %d" % day
	var dt: Dictionary = (clock as CelestialClock).abs_hours_to_date(start + 24.0 * float(day))
	var mo := int(dt.get("month", 1))
	return "%s %d %d" % [VillageChronicle.MONTHS[clampi(mo - 1, 0, 11)].substr(0, 3), int(dt.get("day", 1)), int(dt.get("year", 0))]


func _changed() -> void:
	_dirty = true


func _build_charter(h: VillageHost, today: int) -> void:
	_content.add_child(SectionHeader.make("What the village is for"))
	var name_e := LineEdit.new()
	name_e.name = "c_name"
	name_e.text = str(_draft.get("name", ""))
	name_e.placeholder_text = "The village's name"
	name_e.text_changed.connect(func(t: String) -> void:
		_draft["name"] = t
		_changed())
	_content.add_child(FormRow.make("Name", name_e))
	var vis := LineEdit.new()
	vis.name = "c_vision"
	vis.text = str(_draft.get("vision", ""))
	vis.placeholder_text = "One sentence: what the members want this place to become"
	vis.text_changed.connect(func(t: String) -> void:
		_draft["vision"] = t
		_changed())
	_content.add_child(FormRow.make("Vision", vis))
	# Goals.
	_content.add_child(SectionHeader.make("Goals", "", "The council orders what the goal furthest behind needs"))
	var goals: Array = _draft.get("goals", [])
	for i in goals.size():
		_goal_card(h, goals[i] as Dictionary, i, today)
	var add_row := HBoxContainer.new()
	var metric_pick := OptionButton.new()
	metric_pick.name = "add_goal_metric"
	for m in VillageCharter.METRICS:
		metric_pick.add_item(str((VillageCharter.METRICS[m] as Dictionary)["label"]))
		metric_pick.set_item_metadata(metric_pick.item_count - 1, m)
	add_row.add_child(metric_pick)
	add_row.add_child(_button("Add a goal", "add_goal", func() -> void:
		var m := str(metric_pick.get_item_metadata(metric_pick.selected))
		add_goal(m), "A new goal on this measure"))
	_content.add_child(add_row)
	# Budget.
	_content.add_child(SectionHeader.make("Money", "", "What the members pay in and what the camp costs to run"))
	var b: Dictionary = _draft.get("budget", {})
	_content.add_child(_spin_row("Dues a person a month", "b_dues", 0, 5000, 10, "$", float(b.get("dues_usd_person_month", 0.0)),
		func(v: float) -> void: (_draft["budget"] as Dictionary)["dues_usd_person_month"] = v))
	_content.add_child(_spin_row("Running costs a month", "b_fixed", 0, 20000, 10, "$", float(b.get("fixed_usd_month", 0.0)),
		func(v: float) -> void: (_draft["budget"] as Dictionary)["fixed_usd_month"] = v,
		"Internet, insurance, phones: paid every 30 days"))
	_content.add_child(_spin_row("Keep in reserve", "b_reserve", 0, 24, 0.5, "months", float(b.get("reserve_months", 2.0)),
		func(v: float) -> void: (_draft["budget"] as Dictionary)["reserve_months"] = v,
		"The council does not spend this much of the fund (months of running costs and food)"))
	_content.add_child(_spin_row("Building crews", "b_crews", 1, 8, 1, "at once", float(_draft.get("crews", 2)),
		func(v: float) -> void: _draft["crews"] = int(v), "How many big builds go on at the same time"))
	# Events.
	_content.add_child(SectionHeader.make("Planned events", "", "Grants, people joining, big purchases, open days"))
	var evs: Array = _draft.get("events", [])
	for i in evs.size():
		_event_row(evs[i] as Dictionary, i, today)
	_content.add_child(_button("Add an event", "add_event", func() -> void:
		(_draft["events"] as Array).append({"day": maxi(today, 0) + 30, "kind": "note", "label": "", "usd": 0.0, "k": 0})
		_changed()
		_rebuild()))


func _spin_row(text: String, id: String, mn: float, mx: float, step: float, unit: String, v: float,
		cb: Callable, tip: String = "") -> FormRow:
	var sp := SpinBox.new()
	sp.name = id
	sp.min_value = mn
	sp.max_value = mx
	sp.step = step
	sp.value = v
	sp.suffix = unit if unit != "$" else ""
	sp.prefix = "$" if unit == "$" else ""
	sp.value_changed.connect(func(x: float) -> void:
		cb.call(x)
		_changed())
	return FormRow.make(text, sp, tip)


func _goal_card(h: VillageHost, g: Dictionary, i: int, today: int) -> void:
	var v := _card()
	v.name = "goal_%d" % i
	var top := HBoxContainer.new()
	var lbl := LineEdit.new()
	lbl.name = "g%d_label" % i
	lbl.text = str(g.get("label", ""))
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.text_changed.connect(func(t: String) -> void:
		g["label"] = t
		_changed())
	top.add_child(lbl)
	var rm := IconButton.make("trash-2", "Remove this goal", func() -> void:
		(_draft["goals"] as Array).remove_at(i)
		_changed()
		_rebuild())
	rm.name = "g%d_remove" % i
	top.add_child(rm)
	v.add_child(top)
	var m: Dictionary = VillageCharter.METRICS.get(str(g["metric"]), {})
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UITheme.SPACE_SM)
	var what := _label("%s %s" % [str(m.get("label", g["metric"])), "at least" if str(g["cmp"]) == ">=" else "at most"],
		UITheme.FONT_SM, UITheme.C_TEXT_S)
	what.autowrap_mode = TextServer.AUTOWRAP_OFF
	row.add_child(what)
	var tg := SpinBox.new()
	tg.name = "g%d_target" % i
	tg.min_value = 0
	tg.max_value = 10000000
	tg.step = 1
	tg.value = float(g.get("target", 0.0))
	tg.suffix = str(m.get("unit", "")) if str(m.get("unit", "")) != "$" else ""
	tg.prefix = "$" if str(m.get("unit", "")) == "$" else ""
	tg.value_changed.connect(func(x: float) -> void:
		g["target"] = x
		_changed())
	row.add_child(tg)
	var mode := OptionButton.new()
	mode.name = "g%d_mode" % i
	mode.add_item("by day")
	mode.add_item("every day until")
	mode.selected = 1 if str(g.get("mode", "by")) == "always" else 0
	mode.item_selected.connect(func(ix: int) -> void:
		g["mode"] = "always" if ix == 1 else "by"
		_changed())
	row.add_child(mode)
	var bd := SpinBox.new()
	bd.name = "g%d_by" % i
	bd.min_value = 1
	bd.max_value = 3650
	bd.step = 1
	bd.value = float(g.get("by_day", 365))
	bd.tooltip_text = "Days from the arrival"
	var date_l := _label(_date_of(int(g.get("by_day", 365))), UITheme.FONT_SM, UITheme.C_TEXT_M)
	date_l.autowrap_mode = TextServer.AUTOWRAP_OFF
	bd.value_changed.connect(func(x: float) -> void:
		g["by_day"] = int(x)
		date_l.text = _date_of(int(x))
		_changed())
	row.add_child(bd)
	row.add_child(date_l)
	v.add_child(row)
	# How it is going (from the last day lived, not the draft).
	var ev: Dictionary = h.agenda.goal_state.get(str(g.get("id", "")), {})
	if not ev.is_empty():
		var st := str(ev.get("state", ""))
		var words := _label(str(ev.get("words", "")), UITheme.FONT_SM, GOAL_COLORS.get(st, UITheme.C_TEXT_S))
		words.name = "g%d_words" % i
		v.add_child(words)
		var val := float(ev.get("value", NAN))
		if is_finite(val) and str(g["cmp"]) == ">=" and float(g["target"]) > 0.0:
			var bar := ProgressBar.new()
			bar.name = "g%d_bar" % i
			bar.show_percentage = false
			bar.custom_minimum_size = Vector2(0, 6)
			bar.max_value = 1.0
			bar.value = clampf(val / float(g["target"]), 0.0, 1.0)
			UITheme.style_progress(bar, GOAL_COLORS.get(st, UITheme.C_PRIMARY))
			v.add_child(bar)
	else:
		v.add_child(_label("Not measured yet: the first day has not closed.", UITheme.FONT_SM, UITheme.C_TEXT_M))
	v.add_child(_label(str(m.get("why", "")), UITheme.FONT_XS, UITheme.C_TEXT_M))


func _event_row(e: Dictionary, i: int, today: int) -> void:
	var row := HBoxContainer.new()
	row.name = "event_%d" % i
	row.add_theme_constant_override("separation", UITheme.SPACE_SM)
	var day := SpinBox.new()
	day.name = "e%d_day" % i
	day.min_value = 0
	day.max_value = 3650
	day.value = float(e.get("day", 0))
	day.prefix = "day"
	day.value_changed.connect(func(x: float) -> void:
		e["day"] = int(x)
		_changed())
	row.add_child(day)
	var kind := OptionButton.new()
	kind.name = "e%d_kind" % i
	for k in VillageCharter.EVENT_KINDS:
		kind.add_item(str(k).capitalize())
	kind.selected = maxi(VillageCharter.EVENT_KINDS.find(str(e.get("kind", "note"))), 0)
	kind.item_selected.connect(func(ix: int) -> void:
		e["kind"] = VillageCharter.EVENT_KINDS[ix]
		_changed()
		_rebuild())
	row.add_child(kind)
	var k := str(e.get("kind", "note"))
	if k in ["grant", "expense", "income"]:
		var usd := SpinBox.new()
		usd.name = "e%d_usd" % i
		usd.max_value = 10000000
		usd.step = 100
		usd.prefix = "$"
		usd.value = float(e.get("usd", 0.0))
		usd.value_changed.connect(func(x: float) -> void:
			e["usd"] = x
			_changed())
		row.add_child(usd)
	elif k == "join":
		var n := SpinBox.new()
		n.name = "e%d_k" % i
		n.min_value = 1
		n.max_value = 50
		n.suffix = "people"
		n.value = maxf(float(e.get("k", 1)), 1.0)
		n.value_changed.connect(func(x: float) -> void:
			e["k"] = int(x)
			_changed())
		row.add_child(n)
	var lbl := LineEdit.new()
	lbl.name = "e%d_label" % i
	lbl.text = str(e.get("label", ""))
	lbl.placeholder_text = "What happens"
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.text_changed.connect(func(t: String) -> void:
		e["label"] = t
		_changed())
	row.add_child(lbl)
	if int(e.get("day", 0)) <= today:
		var hp := _label("happened", UITheme.FONT_XS, UITheme.C_TEXT_M)
		hp.autowrap_mode = TextServer.AUTOWRAP_OFF
		row.add_child(hp)
	var rm := IconButton.make("trash-2", "Remove this event", func() -> void:
		(_draft["events"] as Array).remove_at(i)
		_changed()
		_rebuild())
	row.add_child(rm)
	_content.add_child(row)


func _build_agenda(h: VillageHost, today: int) -> void:
	var counts := {}
	for p: Dictionary in h.agenda.projects:
		counts[str(p["state"])] = int(counts.get(str(p["state"]), 0)) + 1
	var tiles := StatTiles.make(4)
	tiles.name = "agenda_tiles"
	_content.add_child(tiles)
	tiles.set_tiles([
		{"caption": "Building", "value": str(int(counts.get("building", 0)))},
		{"caption": "On the way", "value": str(int(counts.get("ordered", 0)) + int(counts.get("delivered", 0)))},
		{"caption": "Planned", "value": str(int(counts.get("proposed", 0)) + int(counts.get("held", 0)))},
		{"caption": "Built", "value": str(int(counts.get("done", 0)))},
	])
	_content.add_child(_label("The council meets every %d days. It orders, for the goal furthest behind, the first planned project here that helps it and that the fund can pay for. Move a project up to have it built sooner." % VillageAgenda.COUNCIL_EVERY_D,
		UITheme.FONT_SM, UITheme.C_TEXT_S))
	for st in STATE_ORDER:
		var rows: Array = []
		for p: Dictionary in h.agenda.projects:
			if str(p["state"]) == st:
				rows.append(p)
		if rows.is_empty():
			continue
		if st == "done":
			var col := Collapsible.make("%s (%d)" % [STATE_WORDS[st], rows.size()], false)
			col.name = "done_section"
			_content.add_child(col)
			for p: Dictionary in rows:
				col.body.add_child(_label("%s · built on day %d · $%s" % [str(p["label"]), int(p["done_day"]),
					UiText.thousands(roundi(float(p["usd"])))], UITheme.FONT_SM, UITheme.C_TEXT_S))
			continue
		_content.add_child(SectionHeader.make("%s (%d)" % [STATE_WORDS[st], rows.size()]))
		for p: Dictionary in rows:
			_project_row(h, p, today)


func _project_row(h: VillageHost, p: Dictionary, today: int) -> void:
	var pid := str(p["id"])
	var v := _card()
	v.name = "proj_" + pid
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", UITheme.SPACE_SM)
	var title := _label(str(p["label"]), UITheme.FONT_MD)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	var st := str(p["state"])
	if st in ["proposed", "held"]:
		top.add_child(_button("Order now", "order_" + pid, func() -> void: order_now(pid),
			"Buy it now, whatever the council would do"))
		if st == "proposed":
			top.add_child(_button("Hold", "hold_" + pid, func() -> void: set_held(pid, true), "The council leaves it alone"))
		else:
			top.add_child(_button("Allow", "allow_" + pid, func() -> void: set_held(pid, false), "The council may order it again"))
		var up := IconButton.make("chevron-up", "Sooner", func() -> void: move(pid, -1))
		up.name = "up_" + pid
		top.add_child(up)
		var dn := IconButton.make("chevron-down", "Later", func() -> void: move(pid, 1))
		dn.name = "down_" + pid
		top.add_child(dn)
	v.add_child(top)
	var goal := str(p.get("metric", ""))
	var helps := str((VillageCharter.METRICS.get(goal, {}) as Dictionary).get("label", "")) if goal != "" else "the camp's own loops"
	var line := "$%s · %d person-hours · helps: %s" % [UiText.thousands(roundi(float(p["usd"]))), roundi(float(p["hours"])), helps]
	if str(p.get("price_source", "")) == VillagePrices.SOURCE_ESTIMATE:
		line += " · price estimated"
	match st:
		"ordered":
			line += " · arrives on day %d" % int(p["arrive_day"])
		"building":
			line += " · started on day %d" % int(p["started_day"])
	v.add_child(_label(line, UITheme.FONT_SM, UITheme.C_TEXT_S))
	if st == "building":
		var bar := ProgressBar.new()
		bar.name = "prog_" + pid
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 6)
		bar.max_value = 1.0
		bar.value = clampf(float(p["progress_h"]) / maxf(float(p["hours"]), 0.1), 0.0, 1.0)
		UITheme.style_progress(bar)
		v.add_child(bar)
	var wait := h.agenda.waiting_on(pid)
	if st in ["proposed", "held"] and not wait.is_empty():
		v.add_child(_label("Waits for: %s" % ", ".join(wait), UITheme.FONT_XS, UITheme.C_TEXT_M))


func _build_money(h: VillageHost) -> void:
	var led := h.agenda.ledger
	var bk := led.by_kind()
	var spent := 0.0
	var got := 0.0
	for k in bk:
		if float(bk[k]) < 0.0:
			spent -= float(bk[k])
		elif str(k) != "start":
			got += float(bk[k])
	var tiles := StatTiles.make(4)
	tiles.name = "money_tiles"
	_content.add_child(tiles)
	tiles.set_tiles([
		{"caption": "In the fund", "value": "$" + UiText.thousands(roundi(led.cash)),
			"level": "error" if led.cash < 0.0 else ""},
		{"caption": "Lowest", "value": "$" + UiText.thousands(roundi(led.min_cash if is_finite(led.min_cash) else led.cash)),
			"tip": "On day %d" % led.min_cash_day},
		{"caption": "Spent", "value": "$" + UiText.thousands(roundi(spent))},
		{"caption": "Came in", "value": "$" + UiText.thousands(roundi(got)), "tip": "Dues, grants and income"},
	])
	for line in h.money_lines():
		_content.add_child(_label(str(line), UITheme.FONT_SM, UITheme.C_TEXT_S))
	_content.add_child(SectionHeader.make("Month by month"))
	var grid := GridContainer.new()
	grid.name = "months"
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", UITheme.SPACE_LG)
	for head in ["Month", "In", "Out", "At the end"]:
		grid.add_child(_label(head, UITheme.FONT_SM, UITheme.C_TEXT_M))
	for mo: Dictionary in led.months():
		grid.add_child(_label(h.agenda.chronicle.month_name(int(mo["month"])), UITheme.FONT_SM))
		grid.add_child(_label("+$" + UiText.thousands(roundi(float(mo["in"]))), UITheme.FONT_SM, UITheme.C_OK))
		grid.add_child(_label("−$" + UiText.thousands(roundi(float(mo["out"]))), UITheme.FONT_SM, UITheme.C_TEXT_S))
		var end := float(mo["end_cash"])
		grid.add_child(_label("$" + UiText.thousands(roundi(end)), UITheme.FONT_SM, UITheme.C_ERROR if end < 0.0 else UITheme.C_TEXT))
	_content.add_child(grid)


# -- Actions (also the API for checks) ---------------------------------------------

func add_goal(metric: String) -> void:
	if not VillageCharter.METRICS.has(metric):
		return
	var m: Dictionary = VillageCharter.METRICS[metric]
	var n := (_draft["goals"] as Array).size() + 1
	(_draft["goals"] as Array).append({"id": "g_%d_%d" % [n, Time.get_ticks_msec() % 100000],
		"label": str(m["label"]), "metric": metric, "cmp": m["cmp"], "target": 0.0,
		"by_day": maxi(int(_rt.call("today")), 0) + 90, "priority": 1.0, "mode": "by"})
	_changed()
	_rebuild()


func apply_draft() -> void:
	if _rt == null or not _dirty:
		return
	_rt.call("set_charter", _draft.duplicate(true))
	_reset_draft()
	_flash("The charter is saved.", UITheme.C_OK)
	_rebuild()


func draft() -> Dictionary:
	return _draft


func is_dirty() -> bool:
	return _dirty


func order_now(pid: String) -> String:
	var why := str(_rt.call("order_now", pid)) if _rt != null else "no village"
	if not why.is_empty():
		_flash("Not ordered: %s." % why, UITheme.C_WARN)
	_rebuild()
	return why


func set_held(pid: String, held: bool) -> void:
	if _rt != null:
		_rt.call("set_held", pid, held)
	_rebuild()


func move(pid: String, dir: int) -> void:
	if _rt != null:
		_rt.call("move", pid, dir)
	_rebuild()


func _flash(text: String, color: Color) -> void:
	_note.text = text
	_note.add_theme_color_override("font_color", color)
	_note.visible = true
	var tw := create_tween()
	tw.tween_interval(4.0)
	tw.tween_callback(func() -> void: _note.visible = false)
