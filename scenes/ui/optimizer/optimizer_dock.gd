extends PanelContainer

## The optimizer's dock (F-008 Phase 1): a right-edge panel that stays open
## while you play (no modal; the cursor is freed through the tool-overlay
## tier, as the Light Studio does). Goal & guardrails, the live loop (stage
## strip, what it is trying, a chart of things as they are against the best
## idea so far), weak spots, ideas waiting for you (Keep in game / Decline /
## Test again), each load's role and padlock, and the journal.
## Made by Main.open_optimizer(); the loop is core/optimizer/optimizer_loop.gd.

const DOCK_W := 440.0
const OWNER := "optimizer"
const REFRESH_S := 0.5

var _loop: Node = null
var _main: Node = null
var _status: Label = null
var _brief: Label = null
var _start_btn: Button = null
var _strip: HFlowContainer = null
var _current: Label = null
var _chart: Control = null
var _chart_note: Label = null
var _spots: VBoxContainer = null
var _ideas: VBoxContainer = null
var _loads: VBoxContainer = null
var _journal: VBoxContainer = null
var _preset: OptionButton = null
var _days: OptionButton = null
var _acc := 0.0
var _sig := {}


func setup(loop: Node, main: Node) -> void:
	_loop = loop
	_main = main
	set_meta("optimizer_dock", true)
	add_theme_stylebox_override("panel", UITheme.panel_style(0.97))
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 1.0
	offset_left = -DOCK_W - 12.0
	offset_right = -12.0
	offset_top = 12.0
	offset_bottom = -176.0
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()
	if _loop != null and _loop.has_signal("changed"):
		_loop.connect("changed", _refresh.bind(true))


func open() -> void:
	visible = true
	var cc := get_tree().root.get_node_or_null("CursorController")
	if cc != null:
		cc.call("request_tool_overlay", OWNER, Callable(self, "close"))
	HudLayout.claim_right_dock(OWNER, self, DOCK_W)
	_sig.clear()
	_refresh(true)


func close() -> void:
	if not visible:
		return
	visible = false
	var cc := get_tree().root.get_node_or_null("CursorController")
	if cc != null:
		cc.call("release_tool_overlay", OWNER)
	HudLayout.release(OWNER)


func _exit_tree() -> void:
	HudLayout.release(OWNER)


func _process(delta: float) -> void:
	if not visible:
		return
	_acc += delta
	if _acc >= REFRESH_S:
		_acc = 0.0
		_refresh(false)


# --- build --------------------------------------------------------------------------

func _build() -> void:
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", UITheme.SPACE_SM)
	add_child(outer)
	_start_btn = Button.new()
	_start_btn.name = "opt_start"
	_start_btn.text = "Start"
	UITheme.style_button(_start_btn)
	_start_btn.pressed.connect(_on_start)
	var head := DockShell.header("Optimizer", "", close, [_start_btn])
	outer.add_child(head["row"])
	_brief = head["subtitle"]
	_brief.visible = true
	_status = _label("", UITheme.C_TEXT_S, UITheme.FONT_SM)
	_status.name = "opt_status"
	outer.add_child(_status)
	# Wraps rather than clipping: six stage names do not fit one 440 px row.
	_strip = HFlowContainer.new()
	_strip.add_theme_constant_override("h_separation", 10)
	_strip.add_theme_constant_override("v_separation", 2)
	outer.add_child(_strip)
	for st in OptimizerLoop.STAGES:
		var l := Label.new()
		l.name = "stage_%s" % st
		l.text = str(OptimizerLoop.STAGE_WORDS.get(st, st))
		l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		_strip.add_child(l)

	var scroll := ScrollContainer.new()
	scroll.name = "opt_scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", UITheme.SPACE_SM)
	scroll.add_child(body)

	body.add_child(SectionHeader.make("Goal"))
	_preset = OptionButton.new()
	_preset.name = "opt_preset"
	for p in OptimizerGoals.PRESETS:
		_preset.add_item(str(OptimizerGoals.PRESET_LABELS[p]))
	_preset.item_selected.connect(_on_preset)
	_preset.tooltip_text = "Cautious keeps more in the battery and minds outages most; Bold uses more of the sun."
	body.add_child(KVRow.make_with("Style", _preset))
	_days = OptionButton.new()
	_days.name = "opt_days"
	for d in [1, 3, 7]:
		_days.add_item(UiText.count(d, "day"))
	_days.item_selected.connect(_on_days)
	_days.tooltip_text = "How far ahead each test runs (also how far back the hold-out week goes)."
	body.add_child(KVRow.make_with("Test over", _days))

	body.add_child(SectionHeader.make("Ideas waiting for you"))
	_ideas = VBoxContainer.new()
	_ideas.name = "opt_ideas"
	_ideas.add_theme_constant_override("separation", UITheme.SPACE_SM)
	body.add_child(_ideas)

	body.add_child(SectionHeader.make("Trying now"))
	_current = _label("", UITheme.C_TEXT, UITheme.FONT_SM)
	_current.name = "opt_current"
	body.add_child(_current)
	_chart = ExperimentCompareChart.new()
	_chart.custom_minimum_size.y = 260.0
	body.add_child(_chart)
	_chart_note = _label("Grey: things as they are. Cyan: the best idea so far.", UITheme.C_TEXT_M, UITheme.FONT_XS)
	body.add_child(_chart_note)

	body.add_child(SectionHeader.make("Weak spots"))
	_spots = VBoxContainer.new()
	body.add_child(_spots)

	body.add_child(SectionHeader.make("Loads", "", "Critical loads are never switched; a lock keeps the optimizer off one."))
	_loads = VBoxContainer.new()
	_loads.name = "opt_loads"
	body.add_child(_loads)

	body.add_child(SectionHeader.make("Journal"))
	_journal = VBoxContainer.new()
	body.add_child(_journal)


func _label(t: String, col: Color, size: int) -> Label:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", col)
	l.add_theme_font_size_override("font_size", size)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


# --- refresh --------------------------------------------------------------------------

func _refresh(force: bool) -> void:
	if _loop == null or not visible:
		return
	var running := bool(_loop.call("is_running"))
	_start_btn.text = "Pause" if running else "Start"
	_status.text = str(_loop.get("status_words"))
	_brief.text = str(_loop.call("briefing"))
	var stage := str(_loop.get("stage"))
	for c in _strip.get_children():
		var on := c.name == "stage_%s" % stage
		(c as Label).add_theme_color_override("font_color", UITheme.C_PRIMARY if on else UITheme.C_TEXT_M)
	_current.text = str(_loop.get("current_words")) if not str(_loop.get("current_words")).is_empty() \
		else ("Press Start to look for better automations." if not running else "")
	var g: Dictionary = _loop.call("goals")
	var pi := OptimizerGoals.PRESETS.find(str(g.get("preset", "balanced")))
	if pi >= 0 and _preset.selected != pi:
		_preset.select(pi)
	var di := [1, 3, 7].find(int(g.get("days", 3)))
	if di >= 0 and _days.selected != di:
		_days.select(di)
	_rebuild_if("chart", _chart_sig(), _fill_chart, force)
	_rebuild_if("spots", JSON.stringify(_words_of(_loop.get("weak_spots"))), _fill_spots, force)
	_rebuild_if("ideas", _ideas_sig(), _fill_ideas, force)
	_rebuild_if("loads", JSON.stringify(_loop.call("load_rows")), _fill_loads, force)
	_rebuild_if("journal", str((_loop.get("journal") as OptimizerJournal).entries.size()), _fill_journal, force)


func _rebuild_if(key: String, sig: String, fn: Callable, force: bool) -> void:
	# Rebuilt only when what it shows changed (open() clears the memory);
	# a blind rebuild would drop hovers and eat clicks.
	if str(_sig.get(key, "\u0001")) == sig:
		return
	_sig[key] = sig
	fn.call()


func _clear(box: Container) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


func _words_of(arr: Variant) -> Array:
	var out: Array = []
	if arr is Array:
		for e in arr:
			out.append(str((e as Dictionary).get("words", "")))
	return out


func _chart_sig() -> String:
	var s: Array = _loop.get("current_series")
	var parts: Array = []
	for it in s:
		parts.append(str((it["series"] as Object).get_instance_id()))
	return ",".join(PackedStringArray(parts))


func _fill_chart() -> void:
	var s: Array = _loop.get("current_series")
	_chart.call("set_data", s, _loop.get("current_span"), _main.get("clock") if _main != null else null)
	_chart.visible = not s.is_empty()
	_chart_note.visible = s.size() >= 2


func _fill_spots() -> void:
	_clear(_spots)
	var ws: Array = _loop.get("weak_spots")
	if ws.is_empty():
		_spots.add_child(_label("None found yet." if bool(_loop.call("is_running")) else "Start the optimizer to look.",
			UITheme.C_TEXT_M, UITheme.FONT_SM))
		return
	var shown := {}
	for w in ws:
		var t := str(w.get("words", ""))
		if shown.has(t) or shown.size() >= 6:
			continue
		shown[t] = true
		_spots.add_child(_label("• " + t, UITheme.C_TEXT_S, UITheme.FONT_SM))


func _ideas_sig() -> String:
	var parts: Array = []
	for i in _loop.call("ideas_waiting"):
		parts.append("%s:%s" % [str(i.get("id", "")), str(i.get("gain_pct", ""))])
	return ",".join(PackedStringArray(parts))


func _fill_ideas() -> void:
	_clear(_ideas)
	var list: Array = _loop.call("ideas_waiting")
	if list.is_empty():
		_ideas.add_child(EmptyState.row("lightbulb", "No ideas waiting. Ones that beat things as they are in every test land here."))
		return
	for rec in list:
		_ideas.add_child(_idea_card(rec))


func _idea_card(rec: Dictionary) -> Control:
	var card := PanelContainer.new()
	card.name = "idea_%s" % str(rec.get("id", ""))
	card.add_theme_stylebox_override("panel", UITheme.card_style())
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	card.add_child(v)
	v.add_child(_label(str(rec.get("words", "")), UITheme.C_TEXT, UITheme.FONT_SM))
	v.add_child(_label(I18n.f("{g} % better than things as they are.", {"g": "%.1f" % float(rec.get("gain_pct", 0.0))}),
		UITheme.C_OK, UITheme.FONT_SM))
	for m in rec.get("metrics", []):
		v.add_child(_label(I18n.f("{label}: {b} → {c}", {"label": I18n.t(str(m["label"])),
			"b": _fmt(float(m["base"]), str(m["unit"])), "c": _fmt(float(m["cand"]), str(m["unit"]))}),
			UITheme.C_TEXT_S, UITheme.FONT_XS))
	for pw in rec.get("per_window", []):
		v.add_child(_label(I18n.f("{w}{h}: {g} %", {"w": str(pw.get("label", "")),
			"h": I18n.t(" (hold-out)") if bool(pw.get("holdout", false)) else "",
			"g": "%+.1f" % float(pw.get("gain_pct", 0.0))}), UITheme.C_TEXT_M, UITheme.FONT_XS))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UITheme.SPACE_SM)
	v.add_child(row)
	var id := str(rec.get("id", ""))
	var keep := Button.new()
	keep.name = "keep_%s" % id
	keep.text = "Keep in game"
	keep.tooltip_text = "Add these rules to the world (one undo step; a snapshot of the world is saved as a fork first)."
	UITheme.style_button(keep)
	keep.pressed.connect(func() -> void:
		var why := str(_loop.call("keep_idea", id))
		if not why.is_empty() and _main != null and _main.has_method("show_toast"):
			_main.call("show_toast", why))
	row.add_child(keep)
	var dec := Button.new()
	dec.name = "decline_%s" % id
	dec.text = "Decline"
	UITheme.style_button(dec)
	dec.pressed.connect(func() -> void: _loop.call("decline_idea", id))
	row.add_child(dec)
	var again := Button.new()
	again.name = "again_%s" % id
	again.text = "Test again"
	again.tooltip_text = "Tune this one again from the world as it is now."
	UITheme.style_button(again)
	again.pressed.connect(func() -> void: _loop.call("test_again", id))
	row.add_child(again)
	return card


func _fmt(v: float, unit: String) -> String:
	match unit:
		"kWh":
			return UiText.num(v * 1000.0, "Wh")
		"h":
			return UiText.duration(v)
		"%":
			return "%d %%" % int(round(v))
	return "%.2f" % v


func _fill_loads() -> void:
	_clear(_loads)
	var rows: Array = _loop.call("load_rows")
	if rows.is_empty():
		_loads.add_child(_label("No loads the optimizer could switch.", UITheme.C_TEXT_M, UITheme.FONT_SM))
		return
	for r in rows:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", UITheme.SPACE_SM)
		var name := _label("%s  %s" % [str(r["name"]), UiText.num(float(r["watts"]), "W")], UITheme.C_TEXT_S, UITheme.FONT_SM)
		name.autowrap_mode = TextServer.AUTOWRAP_OFF
		name.clip_text = true
		name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name.tooltip_text = str(r["name"])
		name.mouse_filter = Control.MOUSE_FILTER_PASS
		h.add_child(name)
		var role := OptionButton.new()
		var iid := str(r["id"])
		role.name = "role_%s" % iid
		for ro in OptimizerGoals.ROLES:
			role.add_item(str(ro).capitalize())
		role.select(OptimizerGoals.ROLES.find(str(r["role"])))
		role.tooltip_text = "Critical: never switched. Flexible: may move in time, keeps most of its energy. Sheddable: may be cut back."
		role.item_selected.connect(func(i: int) -> void: _loop.call("set_role", iid, str(OptimizerGoals.ROLES[i])))
		h.add_child(role)
		var lock := CheckButton.new()
		lock.name = "lock_%s" % iid
		lock.text = "Lock"
		lock.button_pressed = bool(r["locked"])
		lock.tooltip_text = "Locked: the optimizer never touches this load."
		lock.toggled.connect(func(on: bool) -> void: _loop.call("set_padlock", iid, on))
		h.add_child(lock)
		_loads.add_child(h)


func _fill_journal() -> void:
	_clear(_journal)
	var j: OptimizerJournal = _loop.get("journal")
	var es: Array = j.entries.slice(maxi(0, j.entries.size() - 8))
	es.reverse()
	if es.is_empty():
		_journal.add_child(_label("Nothing yet.", UITheme.C_TEXT_M, UITheme.FONT_SM))
	for e in es:
		var col := UITheme.C_OK if str(e.get("kind", "")) in ["kept", "applied"] else UITheme.C_TEXT_M
		_journal.add_child(_label(str(e.get("words", "")), col, UITheme.FONT_XS))


func _on_start() -> void:
	if bool(_loop.call("is_running")):
		_loop.call("stop")
	else:
		var why := str(_loop.call("start"))
		if not why.is_empty() and _main != null and _main.has_method("show_toast"):
			_main.call("show_toast", why)
	_refresh(true)


func _on_preset(i: int) -> void:
	var g: Dictionary = _loop.call("goals")
	_loop.call("set_goals", OptimizerGoals.with_preset(g, str(OptimizerGoals.PRESETS[i])))


func _on_days(i: int) -> void:
	var g: Dictionary = (_loop.call("goals") as Dictionary).duplicate(true)
	g["days"] = float([1, 3, 7][i])
	_loop.call("set_goals", g)
