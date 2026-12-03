extends CanvasLayer

## The chore board, inside the settlement view.
##
## Before this, editing the work and watching the work were mutually exclusive:
## the board lived in a full-screen modal over the 2D graph, so the loop
## "retune a priority → see the crew re-form around it" required closing the
## only surface that shows the crew. This dock closes that loop. It is
## deliberately NOT the whole Routines panel — authoring a chore from scratch,
## editing a daily routine and picking animation bindings all stay in the
## modal, reachable from the button at the bottom. What lives here is what you
## want while WATCHING: what is queued, who is on it, and the three knobs that
## change the answer.
##
## ⚠ It inherits the view's rules verbatim, and the important one is: **no
## order verb, ever.** Every control here changes a CONDITION — how important
## a job is, whether it is on hold, where it happens. None of them tells a
## named person to do a named thing. If a future control would read as "you,
## go there", it belongs somewhere else, or nowhere.
##
## No class_name — the ui_compile selftest sweeps scenes/settlement/.

const REFRESH_S := 0.5
const WIDTH := 330
## Height cap for the chore list (the dock sits at y=330 on a 720p screen).
const ROWS_MAX_PX := 300.0

## Priority is an uncapped int where LOWER sorts first. Same three bands the
## Routines panel authors with, deliberately — two vocabularies for one field
## would be worse than none. Single-sourced on NpcChoreBoard.
const PRIORITIES: Array = NpcChoreBoard.PRIORITY_BANDS

var _view: SettlementView = null
var _bridge: Variant = null
var _accum := 0.0
var _collapsed := false

var _panel: PanelContainer = null
var _rows: VBoxContainer = null
var _title: Label = null
var _summary: Label = null
var _today_lbl: Label = null
var _toggle: Button = null
var _plan_btn: Button = null
var _deep_btn: Button = null
var _rows_scroll: ScrollContainer = null


func _ready() -> void:
	layer = UITheme.LAYER_PANEL
	_build()
	set_process(false)


func bind(view: SettlementView, bridge: Variant) -> void:
	_view = view
	_bridge = bridge


func show_dock() -> void:
	visible = true
	set_process(true)
	_refresh()


func hide_dock() -> void:
	visible = false
	set_process(false)


func _process(delta: float) -> void:
	_accum += delta
	if _accum < REFRESH_S:
		return
	_accum = 0.0
	_refresh()


func _build() -> void:
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", UITheme.panel_style(0.9))
	_panel.custom_minimum_size = Vector2(WIDTH, 0)
	# Top-right column of the HUD layout, under the selection card.
	HudLayout.register(_panel, "work_dock", "top_right", {"order": 30, "priority": 7, "tuckable": false,
		"size": _hud_size})
	add_child(_panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_panel.add_child(col)

	_toggle = IconButton.make("chevron-up", "Collapse")
	_toggle.pressed.connect(func() -> void:
		_collapsed = not _collapsed
		_toggle.icon = UiIcons.icon("chevron-down" if _collapsed else "chevron-up", 16)
		_toggle.tooltip_text = "Expand" if _collapsed else "Collapse"
		_rows_scroll.visible = not _collapsed
		_summary.visible = not _collapsed
		if _today_lbl != null:
			_today_lbl.visible = not _collapsed)
	var head := DockShell.header("Work", "", Callable(), [_toggle])
	col.add_child(head["row"])
	_title = head["title"]

	_summary = Label.new()
	_summary.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_summary.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.custom_minimum_size.x = WIDTH - 24
	col.add_child(_summary)

	# A busy board grew the dock straight off the bottom of a 720p screen —
	# rows live in a height-capped scroll. The cap is sized per rebuild
	# (row-count estimate) so a short board doesn't reserve empty space.
	_rows_scroll = ScrollContainer.new()
	_rows_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(_rows_scroll)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 3)
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_scroll.add_child(_rows)

	# Who is rostered today — reporting, not commanding. Folded into _sig so
	# the signature-gated rebuild refreshes it when the rota changes.
	_today_lbl = Label.new()
	_today_lbl.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_today_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_today_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_today_lbl.custom_minimum_size.x = WIDTH - 24
	col.add_child(_today_lbl)

	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 4)
	col.add_child(btns)
	_plan_btn = Button.new()
	UITheme.style_button(_plan_btn)
	_plan_btn.text = "Plan work…"
	_plan_btn.tooltip_text = "Work Planner: recurring chores, tasks, the duty rota, per-person hours and skills"
	_plan_btn.pressed.connect(func() -> void: _open_modal("open_work_planner"))
	btns.add_child(_plan_btn)
	_deep_btn = Button.new()
	UITheme.style_button(_deep_btn)
	_deep_btn.text = "Routines…"
	_deep_btn.tooltip_text = "Full editor: add chores, edit the daily routine, site rules"
	_deep_btn.pressed.connect(_open_full_editor)
	btns.add_child(_deep_btn)


## The dock is a live view, so it rebuilds — but only when the CONTENT changed.
## A blind rebuild every 0.5 s dismisses tooltips mid-hover and makes the
## priority buttons impossible to click twice, which is most of why the modal
## panels feel unresponsive.
## Sentinel, not "": an EMPTY board produces an empty signature, so a plain ""
## initial value makes the first refresh compare equal to itself and return
## before it ever builds the empty-state row.
var _sig := "<unbuilt>"


func _refresh() -> void:
	if _bridge == null or _rows == null:
		return
	var board: Variant = _first_board()
	# With no pop-driven habitat both modal buttons would silently no-op —
	# disable them and say why instead.
	var have_crew := not _first_iid().is_empty()
	if _plan_btn != null and _plan_btn.disabled == have_crew:
		_plan_btn.disabled = not have_crew
		_deep_btn.disabled = not have_crew
		var why := "Turn on Population Simulation for a habitat first"
		_plan_btn.tooltip_text = why if not have_crew \
			else "Work Planner: recurring chores, tasks, the duty rota, per-person hours and skills"
		_deep_btn.tooltip_text = why if not have_crew \
			else "Full editor: add chores, edit the daily routine, site rules"
	if board == null:
		_summary.text = "No crew on site."
		_sig = "none"
		for c in _rows.get_children():
			c.queue_free()
		return
	var abs_h: float = _bridge.call("current_abs_hours")
	var day := int(floor(abs_h / 24.0))
	var ordered: Array = (board.get("chores") as Array).duplicate()
	ordered.sort_custom(func(a, b) -> bool:
		var da := int((a as Dictionary).get("done_day", -1)) == day
		var db := int((b as Dictionary).get("done_day", -1)) == day
		if da != db:
			return db
		return int((a as Dictionary).get("priority", 0)) \
			< int((b as Dictionary).get("priority", 0)))

	var working := 0
	var waiting := 0
	var done := 0
	var blocked: Dictionary = {}
	var weather: Dictionary = _bridge.call("current_weather")
	var roster := int(_bridge.call("roster_size_for", _first_iid()))
	var sig := ""
	# Each chore's blocked reason, worked out ONCE per refresh: the rollup,
	# the signature and the row's tooltip all read it.
	var reasons: Dictionary = {}
	var name_fn := func(aid: String) -> String: return _name_of(aid)
	var hod := fposmod(abs_h, 24.0)
	for c in ordered:
		var ch: Dictionary = c
		var w := (ch.get("workers", []) as Array).size()
		var mn := int(ch.get("min_workers", 1))
		var reason := ""
		if board.has_method("blocked_reason"):
			reason = str(board.call("blocked_reason", ch, abs_h, hod, weather, roster, name_fn))
		reasons[str(ch.get("id", ""))] = reason
		if int(ch.get("done_day", -1)) == day:
			done += 1
		elif w >= mn and w > 0:
			working += w
		elif w > 0:
			waiting += w
		elif not reason.is_empty():
			# Idle AND unexplainable is fine; idle WITH a reason feeds the
			# rollup below — the one-line answer to "why is nobody working".
			var cat := "%s %s" % [NpcChoreBoard.reason_glyph(reason),
				_reason_category(reason)]
			blocked[cat] = int(blocked.get(cat, 0)) + 1
		# Everything a row shows (the Routines panel's list): a hold, an
		# assignment or a reason changed from another panel must rebuild it.
		sig += "%s|%s|%d|%d|%d|%s|%s|%s|%s;" % [str(ch.get("id", "")),
			str(ch.get("label", "")), w, int(ch.get("priority", 0)),
			int(ch.get("done_day", -1)), str(ch.get("held", false)),
			str(ch.get("assigned_to", "")), str(ch.get("covered_by", "")), reason]
	var line := I18n.f("{working} working · {waiting} waiting · {done} done today", {"working": "%d" % working, "waiting": "%d" % waiting, "done": "%d" % done})
	if not blocked.is_empty():
		var parts := PackedStringArray()
		var total := 0
		var cats: Array = blocked.keys()
		cats.sort()
		for cat in cats:
			total += int(blocked[cat])
			parts.append("%d %s" % [int(blocked[cat]), str(cat)])
		line += I18n.f("\n{total} blocked — {parts}", {"total": "%d" % total, "parts": " · ".join(parts)})
	_summary.text = line
	# Who is rostered today, straight off the duty rota. Part of the signature,
	# or the gate would freeze this line at whatever it said on first build.
	var today_text := ""
	var duty: Variant = _bridge.call("duty_roster_for", _first_iid())
	if duty != null:
		today_text = str(duty.call("today_text", day,
			func(aid: String) -> String: return _name_of(aid)))
	sig += "|today:%s" % today_text
	if sig == _sig:
		return   # nothing moved; leave the rows (and any hover) alone
	_sig = sig
	_today_lbl.text = (I18n.f("Today: {today_text}", {"today_text": today_text})) if not today_text.is_empty() else ""
	_today_lbl.visible = not today_text.is_empty() and not _collapsed

	UITheme.keep_scroll(_rows).call()
	for c in _rows.get_children():
		c.queue_free()
	_size_rows_scroll(ordered.size())
	if ordered.is_empty():
		var none := Label.new()
		none.text = "Nothing queued."
		none.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		none.add_theme_color_override("font_color", UITheme.C_TEXT_M)
		_rows.add_child(none)
		return
	for c in ordered:
		_rows.add_child(_chore_row(board, c as Dictionary, day,
			str(reasons.get(str((c as Dictionary).get("id", "")), ""))))


## Fit the scroll to the board, capped so the dock never runs off a 720p
## screen (it sits at y=330).
func _size_rows_scroll(row_count: int) -> void:
	if _rows_scroll == null:
		return
	_rows_scroll.custom_minimum_size.y = minf(maxf(float(row_count), 1.0) * 27.0 + 4.0, ROWS_MAX_PX)


func _chore_row(board: Variant, chore: Dictionary, day: int, reason: String) -> Control:
	var cid := str(chore.get("id", ""))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UITheme.SPACE_XS)

	var w := (chore.get("workers", []) as Array).size()
	var mn := int(chore.get("min_workers", 1))
	var done_today := int(chore.get("done_day", -1)) == day
	var held := bool(chore.get("held", false))

	var dot := Label.new()
	dot.text = "●" if (w >= mn and w > 0) else ("◐" if w > 0 else "○")
	if done_today:
		dot.text = "✓"
	dot.add_theme_color_override("font_color",
		UITheme.C_OK if done_today or (w >= mn and w > 0)
		else (UITheme.C_WARN if w > 0 else UITheme.C_TEXT_M))
	row.add_child(dot)

	var lbl := Label.new()
	lbl.text = str(chore.get("label", "?"))
	lbl.clip_text = true
	lbl.custom_minimum_size.x = 132
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	var left := maxf(float(chore.get("chore_hours", 0.0))
		- float(chore.get("progress_h", 0.0)), 0.0)
	# blocked_reason in the tooltip: the dock is where the player WATCHES, so
	# "why is this not moving" must be answerable without leaving it.
	# Who is actually on it: cover outranks assignment (same rule as the
	# planner's Schedule tab).
	var cov := str(chore.get("covered_by", ""))
	var asg := str(chore.get("assigned_to", ""))
	var who_line := ""
	if not cov.is_empty():
		who_line = I18n.f("\n{cov} covering{is_empty}", {"cov": _name_of(cov), "is_empty": (" for " + _name_of(asg)) if not asg.is_empty() else ""})
	elif not asg.is_empty():
		who_line = I18n.f("\nheld for {asg}", {"asg": _name_of(asg)})
	lbl.tooltip_text = I18n.f("{left} h left · {w} of {mn} people{who_line}{is_empty}", {
		"left": "%.1f" % left,
		"w": "%d" % w,
		"mn": "%d" % mn,
		"who_line": who_line,
		"is_empty": ("\n%s %s" % [NpcChoreBoard.reason_glyph(reason), reason]) if not reason.is_empty() else "",
	})
	# Labels default to MOUSE_FILTER_IGNORE and Godot suppresses tooltips on
	# IGNORE controls — the reason line above was silently dead.
	lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(lbl)

	var crew := Label.new()
	if done_today:
		crew.text = "done"
		crew.add_theme_color_override("font_color", UITheme.C_OK)
	elif held:
		crew.text = "hold"
		crew.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	elif w == 0 and not reason.is_empty():
		# Same amber "waiting" the Routines panel uses — a blocked chore
		# rendered as a dim "0/1" was the single most confusing state on this
		# board, and the dock is the surface the player actually watches.
		crew.text = "waiting"
		crew.tooltip_text = reason
		crew.mouse_filter = Control.MOUSE_FILTER_PASS
		crew.add_theme_color_override("font_color", UITheme.C_WARN)
	else:
		crew.text = "%d/%d" % [w, mn]
		crew.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	crew.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	crew.custom_minimum_size.x = 34
	row.add_child(crew)

	# --- the three condition knobs ---------------------------------------
	var pri := Button.new()
	UITheme.style_button(pri)
	var pv := int(chore.get("priority", 0))
	pri.text = "▲" if pv < 50 else ("▼" if pv > 50 else "–")
	pri.tooltip_text = I18n.f("Priority: {pv} (click to cycle). Lower sorts first.", {"pv": _band_name(pv)})
	# A system-minted chore (machine, rota, alarm, project) carries a priority
	# its minter chose; one click here used to drop an alarm to Normal.
	var badge: Array = NpcChoreBoard.system_badge(chore)
	if not badge.is_empty():
		pri.disabled = true
		pri.tooltip_text = I18n.f("Priority: {pv} — {badge}", {"pv": _band_name(pv), "badge": str(badge[1])})
	pri.pressed.connect(func() -> void:
		board.call("update_chore", cid, {"priority": _next_band(pv)})
		_sig = "<unbuilt>"
		_refresh())
	row.add_child(pri)

	var hold := Button.new()
	UITheme.style_button(hold)
	hold.text = "▶" if held else "❙❙"
	hold.tooltip_text = "Resume" if held else "Put on hold — progress is kept"
	hold.pressed.connect(func() -> void:
		board.call("update_chore", cid, {"held": not held})
		_sig = "<unbuilt>"
		_refresh())
	row.add_child(hold)

	var go := Button.new()
	UITheme.style_button(go)
	go.text = "⌖"
	go.tooltip_text = "Look at this job"
	go.pressed.connect(func() -> void: _frame(chore))
	row.add_child(go)
	return row


## Fold a blocked_reason sentence into a short rollup category. Order matters:
## "needs a crew of 4" must not read as the skill case's "needs Electrical".
static func _reason_category(reason: String) -> String:
	if reason.begins_with("weather"):
		return "weather"
	if reason.begins_with("outside"):
		return "outside hours"
	if reason.begins_with("waiting on"):
		return "waiting on a step"
	if reason.begins_with("held for"):
		return "held for someone"
	if reason == "on hold":
		return "on hold"
	if reason.begins_with("tools down"):
		return "tools down"
	if reason.contains("crew of"):
		return "short of crew"
	if reason.begins_with("needs"):
		return "needs a skill"
	if reason.begins_with("waiting for a crew"):
		return "waiting"
	return "blocked"


## Single-sourced on the board beside reason_glyph.
static func _band_name(v: int) -> String:
	return NpcChoreBoard.band_name(v)


static func _next_band(v: int) -> int:
	return NpcChoreBoard.next_band(v)


## Point the camera at a job. Framing is not commanding — nobody is told to go
## anywhere, the viewer just looks.
##
## Resolves prop and space targets too, not only raw positions — system-minted
## work (machine chores, deliveries, duty slots at a kitchen) almost always
## targets a PROP, and a look-at button that silently ignores exactly those
## reads as broken on the rows the player most wants to watch.
func _frame(chore: Dictionary) -> void:
	if _view == null:
		return
	var cam := _view.camera()
	if cam == null:
		return
	var tgt: Dictionary = chore.get("target", {})
	var main := get_tree().current_scene
	match str(tgt.get("kind", "")):
		"pos":
			cam.look_at_xz(Vector2(float(tgt.get("x", 0.0)), float(tgt.get("z", 0.0))))
		"prop":
			if main == null:
				return
			var rec: Dictionary = PlacedPropService.get_prop_record(main, str(tgt.get("id", "")))
			if not rec.is_empty():
				cam.look_at_xz(Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0))))
		"space":
			# Fall through to the crew-site marker below — a space target's
			# position needs the registry, which the marker sweep already paid.
			_frame_via_marker(chore, cam)
		_:
			# No target: if a crew is standing at it, the marker sweep knows
			# where "at it" is.
			_frame_via_marker(chore, cam)


func _frame_via_marker(chore: Dictionary, cam: Variant) -> void:
	if _bridge == null or not _bridge.has_method("crew_site_markers"):
		return
	var main := get_tree().current_scene
	for m in (_bridge.call("crew_site_markers", main) as Array):
		var mark: Dictionary = m
		if str(mark.get("label", "")) == str(chore.get("label", "")) \
				and mark.get("pos") is Vector2:
			cam.call("look_at_xz", mark.get("pos"))
			return


func _open_full_editor() -> void:
	_open_modal("open_npc_routines")


## Close the settlement view and open one of the graph view's work modals —
## they live on the UI layer the view sits under, so the view must yield first.
func _open_modal(method: String) -> void:
	var sgv := ServiceLocator.graph()
	if sgv == null or not sgv.has_method(method):
		return
	var iid := _first_iid()
	if iid.is_empty():
		return
	if _view != null:
		_view.close()
	sgv.call(method, iid)


func _name_of(agent_id: String) -> String:
	if _bridge == null:
		return agent_id
	var agent: Variant = _bridge.call("find_agent", agent_id)
	return str(agent.get("display_name")) if agent != null else agent_id


func _first_iid() -> String:
	if _bridge == null or not _bridge.has_method("pop_driven_item_ids"):
		return ""
	var ids: Array = _bridge.call("pop_driven_item_ids")
	return str(ids[0]) if not ids.is_empty() else ""


func _first_board() -> Variant:
	var iid := _first_iid()
	if iid.is_empty():
		return null
	return _bridge.call("chore_board_for", iid)


## The dock's size for the HUD layout: its design width, or what its contents
## need when they are wider (a slot narrower than the contents hangs off the
## screen's edge).
func _hud_size() -> Vector2:
	var m := _panel.get_combined_minimum_size()
	return Vector2(maxf(WIDTH, m.x), m.y)
