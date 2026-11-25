class_name ToastUI
extends CanvasLayer

## Global HUD toast stack. Surfaces failures/confirmations that were
## previously console-only (push_warning), so the player actually sees them.
##
## Wiring split to avoid duplicate toasts for the same event:
## - WeatherService's weather_fetch_failed/forecast_fetch_failed have no other
##   subscriber, so ToastUI connects to them directly here in _ready().
## - ElevationService/ImageryService's elevation_failed/imagery_failed are
##   already exclusively owned by terrain_loader.gd (it connects/disconnects
##   them per load and already picks curated fallback messages), so ToastUI
##   does NOT also subscribe to those raw signals — terrain_loader calls
##   show_toast() directly at its fallback branches instead.
##
## Usage: get the instance from Main (main.gd creates it under UILayer) and
## call show_toast(text, level, duration), or use Main.show_toast(...).
## Part-complete celebrations: show_part_up(label, count) / Main.show_part_up(...).
## Stack is centered just above the timeline so it never covers the right sidebar.

enum Level { INFO, OK, WARN, ERROR }

const _UI_SFX := preload("res://core/ui_sfx.gd")
const MAX_TOASTS := 3
const DEFAULT_DURATION := 3.0
const PART_UP_DURATION := 2.2
const FADE_S := 0.2
const POP_S := 0.14
const TOAST_WIDTH := 220.0
const STACK_HEIGHT := 160.0
const ABOVE_TIMELINE_GAP := 10.0

var _stack: VBoxContainer = null
var _entries: Array[PanelContainer] = []


func _ready() -> void:
	layer = UITheme.LAYER_TOAST
	_build_stack()
	_connect_service_signals()
	_bind_timeline_clearance()


## Make room for one more toast. Pending Confirm chips are EXEMPT from
## eviction — the recipe they gate has no other surface to resume it — so the
## oldest ORDINARY toast goes instead. If the stack is nothing but confirm
## chips, allow a brief overflow rather than eat one.
func _evict_for_new_entry() -> void:
	if _entries.size() < MAX_TOASTS:
		return
	for e in _entries:
		var p := e as PanelContainer
		if is_instance_valid(p) and bool(p.get_meta("confirm_chip", false)):
			continue
		_remove_entry(p)
		return


## level: one of ToastUI.Level. duration: seconds before auto-dismiss.
func show_toast(text: String, level: Level = Level.INFO, duration: float = DEFAULT_DURATION) -> void:
	if _stack == null:
		return
	_refresh_stack_top()
	_play_level_sfx(level)
	_evict_for_new_entry()
	var entry := _make_entry(text, level)
	_stack.add_child(entry)
	_entries.append(entry)
	_pop_in(entry)
	var timer := get_tree().create_timer(duration)
	timer.timeout.connect(_fade_and_remove.bind(entry), CONNECT_ONE_SHOT)


## One hook covers every toast in the game: the severity the caller already
## passes picks the feedback tier. INFO stays silent — most toasts are status
## chatter, and a sound on all of them would train the player to ignore it.
## `danger` is skipped when a destroy FX is already booming (it plays its own).
func _play_level_sfx(level: Level, allow_danger: bool = true) -> void:
	var sfx := get_node_or_null("/root/UiSound")
	if sfx == null:
		return
	match level:
		Level.OK:
			sfx.call("play_ui", _UI_SFX.SUCCESS, 120)
		Level.WARN:
			sfx.call("play_ui", _UI_SFX.WARN, 250)
		Level.ERROR:
			if allow_danger:
				sfx.call("play_ui", _UI_SFX.DANGER, 250)


## Community status chip: an icon, a short headline, and an optional dim
## detail line — "👋  Devi left / no water". Built for the settlement's story
## beats (departures, collapse, qualifications), which used to render as one
## long sentence in the graph view's private single-slot label and were
## therefore invisible everywhere else. Same stack, same cap, same fades as
## every other toast.
##
## Two behaviours the part-up chip already proved out:
## - `on_click` makes the chip a DOORWAY (a qualification opens that person's
##   ledger, a departure opens the settlement view); clicking dismisses it.
## - Consecutive same-kind chips AGGREGATE into the newest one ("Wren left ·
##   +2 more") instead of churning the 3-slot stack — at 400× a collapse is
##   ten departures in seconds, and ten chips racing through three slots is
##   noise, not news. The log keeps every individual line.
func show_community(kind: String, title: String, detail: String = "",
		level: Level = Level.INFO, duration: float = 4.0,
		on_click: Callable = Callable()) -> void:
	if _stack == null:
		return
	_refresh_stack_top()
	# Aggregate into the newest live chip when it carries the same kind.
	if not _entries.is_empty():
		var last: PanelContainer = _entries[-1]
		if is_instance_valid(last) \
				and str(last.get_meta("community_kind", "")) == kind:
			var n := int(last.get_meta("community_count", 1)) + 1
			last.set_meta("community_count", n)
			var head: Label = last.get_meta("community_head", null)
			if head != null:
				head.text = I18n.f("{title} · +{value} more", {"title": title, "value": "%d" % (n - 1)})
			var sub: Label = last.get_meta("community_sub", null)
			if sub != null and not detail.is_empty():
				sub.text = detail
			# The chip is a doorway to the NEWEST event it shows — keeping the
			# first on_click opened the wrong person's ledger once aggregated.
			if on_click.is_valid():
				last.set_meta("community_click", on_click)
				last.mouse_filter = Control.MOUSE_FILTER_STOP
				last.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
				last.tooltip_text = "Click to open"
			# Refresh the lifetime: bump the generation so the OLD timer's
			# fade (already scheduled) no-ops, and arm a fresh one.
			var gen := int(last.get_meta("community_gen", 0)) + 1
			last.set_meta("community_gen", gen)
			var t := get_tree().create_timer(duration)
			t.timeout.connect(func() -> void:
				if is_instance_valid(last) \
						and int(last.get_meta("community_gen", 0)) == gen:
					_fade_and_remove(last), CONNECT_ONE_SHOT)
			return
	_play_level_sfx(level)
	_evict_for_new_entry()
	var entry := _make_community_entry(kind, title, detail, level, on_click)
	entry.set_meta("community_kind", kind)
	entry.set_meta("community_count", 1)
	entry.set_meta("community_gen", 0)
	_stack.add_child(entry)
	_entries.append(entry)
	_pop_in(entry)
	var timer := get_tree().create_timer(duration)
	timer.timeout.connect(func() -> void:
		if is_instance_valid(entry) \
				and int(entry.get_meta("community_gen", 0)) == 0:
			_fade_and_remove(entry), CONNECT_ONE_SHOT)


func _make_community_entry(kind: String, title: String, detail: String,
		level: Level, on_click: Callable = Callable()) -> PanelContainer:
	var color := _level_color(level)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.modulate = Color(1.0, 1.0, 1.0, 0.0)
	panel.pivot_offset = Vector2(TOAST_WIDTH * 0.5, 18.0)
	panel.scale = Vector2(0.94, 0.94)
	panel.add_theme_stylebox_override("panel", UITheme.chip_style(color))
	# The click target lives in meta so aggregation can retarget it to the
	# newest event; the handler is connected unconditionally for the same
	# reason (a later aggregated event may bring the first valid on_click).
	panel.set_meta("community_click", on_click)
	if on_click.is_valid():
		panel.mouse_filter = Control.MOUSE_FILTER_STOP
		panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		panel.tooltip_text = "Click to open"
	panel.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed \
				and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			var cb: Callable = panel.get_meta("community_click", Callable())
			if cb.is_valid():
				cb.call()
				_fade_and_remove(panel))
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", UITheme.SPACE_SM)
	margin.add_theme_constant_override("margin_right", UITheme.SPACE_SM)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 4)
	panel.add_child(margin)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	margin.add_child(row)
	var icon := Label.new()
	icon.text = SettlementLog.icon_for(kind)
	icon.add_theme_font_size_override("font_size", UITheme.FONT_MD)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(col)
	var head := Label.new()
	head.text = title
	head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.custom_minimum_size = Vector2(TOAST_WIDTH - 52.0, 0.0)
	head.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	head.add_theme_color_override("font_color", UITheme.C_TEXT)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(head)
	panel.set_meta("community_head", head)
	if not detail.is_empty():
		var sub := Label.new()
		sub.text = detail
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub.custom_minimum_size = Vector2(TOAST_WIDTH - 52.0, 0.0)
		sub.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		# NOT C_TEXT_S: the chip background is TINTED, and the muted grey
		# disappears into it — the detail is the "why", which must survive.
		sub.add_theme_color_override("font_color", Color(UITheme.C_TEXT, 0.78))
		sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(sub)
		panel.set_meta("community_sub", sub)
	return panel


## Compact +N UP chip when a fabricated part lands in inventory.
func show_part_up(label: String, count: int = 1, duration: float = PART_UP_DURATION) -> void:
	if _stack == null:
		return
	_refresh_stack_top()
	_evict_for_new_entry()
	var n := maxi(count, 1)
	var entry := _make_part_up_entry(label, n)
	_stack.add_child(entry)
	_entries.append(entry)
	_pop_in(entry)
	var timer := get_tree().create_timer(duration)
	timer.timeout.connect(_fade_and_remove.bind(entry), CONNECT_ONE_SHOT)


func _build_stack() -> void:
	_stack = VBoxContainer.new()
	_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stack.add_theme_constant_override("separation", 4)
	_stack.alignment = BoxContainer.ALIGNMENT_BEGIN
	# LEFT edge, tucked under the Power Scoreboard — dead centre put every
	# toast on top of whatever the player was actually looking at (the
	# crosshair, a graph node, the person mid-frame), which read as an
	# interruption rather than a status column. The left rail is already the
	# status side (weather chip, scoreboard), so news belongs there too.
	_stack.anchor_left = 0.0
	_stack.anchor_right = 0.0
	_stack.anchor_top = 0.66
	_stack.anchor_bottom = 1.0
	_stack.grow_horizontal = Control.GROW_DIRECTION_END
	_stack.custom_minimum_size = Vector2(TOAST_WIDTH, 0.0)
	# Placement: the HUD layout manager's bottom-left region, stacked up from
	# just above the timeline and never under the scoreboard (the manager
	# replaced the live probing of SolarUI's edge below).
	HudLayout.register(_stack, "toasts", "bottom_left", {"order": 0, "tuckable": false,
		"size": func() -> Vector2: return Vector2(TOAST_WIDTH, _stack.get_combined_minimum_size().y)})
	_apply_stack_clearance(UiScreenLayout.timeline_stack_height())
	add_child(_stack)


func _bind_timeline_clearance() -> void:
	call_deferred("_refresh_timeline_clearance")
	var tree := get_tree()
	if tree == null:
		return
	var tl := tree.root.find_child("TimelineUI", true, false)
	if tl != null and tl.has_signal("stack_height_changed") \
			and not tl.stack_height_changed.is_connected(_on_timeline_stack_height):
		tl.stack_height_changed.connect(_on_timeline_stack_height)


func _on_timeline_stack_height(h: float) -> void:
	_apply_stack_clearance(h)


func _refresh_timeline_clearance() -> void:
	var tree := get_tree()
	if tree == null:
		return
	var tl := tree.root.find_child("TimelineUI", true, false)
	if tl != null and tl.has_method("get_stack_height"):
		_apply_stack_clearance(float(tl.call("get_stack_height")))
		if tl.has_signal("stack_height_changed") \
				and not tl.stack_height_changed.is_connected(_on_timeline_stack_height):
			tl.stack_height_changed.connect(_on_timeline_stack_height)
	else:
		_apply_stack_clearance(UiScreenLayout.timeline_stack_height())


func _apply_stack_clearance(timeline_h: float) -> void:
	if _stack == null:
		return
	if HudLayout.get_hud() != null:
		HudLayout.get_hud().queue_layout()
		return
	var clearance := maxf(timeline_h, UiScreenLayout.timeline_stack_height()) + ABOVE_TIMELINE_GAP
	# Anchored to the left rail; the bottom still respects the timeline so a
	# tall stack never slides under it. The TOP tracks the scoreboard's live
	# edge — see _refresh_stack_top.
	_stack.offset_bottom = -clearance
	_stack.offset_left = 16.0
	_stack.offset_right = 16.0 + TOAST_WIDTH
	_refresh_stack_top()


## Tuck the column under the Power Scoreboard's ACTUAL bottom edge. The
## scoreboard's height varies (content rows, collapse), so a fixed fraction
## either overlaps it or floats in dead space; probed live and cheaply on
## every show. Falls back to the 0.66 fraction when the panel is not found.
var _solar_ui: Node = null

func _refresh_stack_top() -> void:
	if _stack == null:
		return
	if HudLayout.get_hud() != null:
		HudLayout.get_hud().queue_layout()
		return
	var vh := get_viewport().get_visible_rect().size.y
	var top := 0.66 * vh
	if _solar_ui == null or not is_instance_valid(_solar_ui):
		_solar_ui = get_tree().root.find_child("SolarUI", true, false)
	if _solar_ui != null:
		var bottom := 0.0
		var probes: Array = [_solar_ui] if _solar_ui is Control \
			else _solar_ui.get_children()
		for c in probes:
			if c is Control and (c as Control).visible:
				var r := (c as Control).get_global_rect()
				# Left-rail panels only; ignore stray full-width overlays.
				if r.position.x < 600.0 and r.size.y > 40.0:
					bottom = maxf(bottom, r.end.y)
		if bottom > 0.0:
			top = clampf(bottom + 10.0, 100.0, vh * 0.8)
	_stack.anchor_top = 0.0
	_stack.offset_top = top


func _make_entry(text: String, level: Level) -> PanelContainer:
	var color := _level_color(level)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Starts transparent + slightly shrunk for the same _pop_in every chip
	# gets — plain toasts used to just appear, one of two entrance styles on
	# one stack.
	panel.modulate = Color(1.0, 1.0, 1.0, 0.0)
	panel.pivot_offset = Vector2(TOAST_WIDTH * 0.5, 14.0)
	panel.scale = Vector2(0.94, 0.94)
	panel.add_theme_stylebox_override("panel", UITheme.chip_style(color))
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", UITheme.SPACE_SM)
	margin.add_theme_constant_override("margin_right", UITheme.SPACE_SM)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 4)
	panel.add_child(margin)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	margin.add_child(row)
	var dot := Label.new()
	dot.text = _level_icon(level)
	dot.add_theme_color_override("font_color", color)
	dot.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	row.add_child(dot)
	var lbl := Label.new()
	lbl.text = text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.custom_minimum_size = Vector2(TOAST_WIDTH - 40.0, 0.0)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	lbl.add_theme_color_override("font_color", UITheme.C_TEXT)
	row.add_child(lbl)
	return panel


func _make_part_up_entry(label: String, count: int) -> PanelContainer:
	var color := UITheme.C_OK
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.modulate = Color(1.0, 1.0, 1.0, 0.0)
	panel.pivot_offset = Vector2(TOAST_WIDTH * 0.5, 18.0)
	panel.scale = Vector2(0.94, 0.94)
	var style := UITheme.chip_style(color)
	style.set_content_margin_all(4)
	style.content_margin_left = UITheme.SPACE_SM
	style.content_margin_right = UITheme.SPACE_SM
	panel.add_theme_stylebox_override("panel", style)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 6)
	panel.add_child(row)

	var title := Label.new()
	title.text = I18n.f("+{value} UP", {"value": "%d" % count})
	title.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	title.add_theme_color_override("font_color", color)
	row.add_child(title)

	var body := Label.new()
	var part := label.strip_edges()
	if part.is_empty():
		part = "part"
	body.text = part
	body.clip_text = true
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.custom_minimum_size = Vector2(72.0, 0.0)
	body.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	body.add_theme_color_override("font_color", UITheme.C_TEXT)
	row.add_child(body)

	var btn := Button.new()
	btn.text = "Bag"
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	btn.add_theme_color_override("font_color", color)
	btn.add_theme_stylebox_override("normal", _part_up_btn_style(Color(color, 0.12)))
	btn.add_theme_stylebox_override("hover", _part_up_btn_style(Color(color, 0.22)))
	btn.add_theme_stylebox_override("pressed", _part_up_btn_style(Color(color, 0.30)))
	btn.pressed.connect(_on_part_up_inventory_pressed.bind(panel))
	row.add_child(btn)
	return panel


func _part_up_btn_style(bg: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(3)
	sb.set_content_margin_all(2)
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	return sb


func _pop_in(entry: PanelContainer) -> void:
	if not is_instance_valid(entry):
		return
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(entry, "modulate:a", 1.0, POP_S).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(entry, "scale", Vector2.ONE, POP_S).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _on_part_up_inventory_pressed(entry: PanelContainer) -> void:
	var sgv := get_tree().root.find_child("SystemGraphView", true, false)
	if sgv != null and sgv.has_method("open_inventory_panel"):
		sgv.call("open_inventory_panel")
	_fade_and_remove(entry)


## Hybrid chore gate: recipe paused until Confirm. Calls on_confirm then dismisses.
func show_chore_confirm(item_id: String, label: String, chore_hours: float = 0.0,
		on_confirm: Callable = Callable(), duration: float = 12.0) -> void:
	if _stack == null:
		return
	_refresh_stack_top()
	_evict_for_new_entry()
	var entry := _make_chore_confirm_entry(item_id, label, chore_hours, on_confirm)
	# Exempt from eviction: the recipe stays GATED until this chip is clicked,
	# so losing it to three ordinary toasts left the step stuck with no
	# surface to resume it.
	entry.set_meta("confirm_chip", true)
	_stack.add_child(entry)
	_entries.append(entry)
	_pop_in(entry)
	var timer := get_tree().create_timer(duration)
	timer.timeout.connect(_fade_and_remove.bind(entry), CONNECT_ONE_SHOT)


func _make_chore_confirm_entry(item_id: String, label: String, chore_hours: float,
		on_confirm: Callable) -> PanelContainer:
	var color := UITheme.C_INFO
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.modulate = Color(1.0, 1.0, 1.0, 0.0)
	panel.pivot_offset = Vector2(TOAST_WIDTH * 0.5, 24.0)
	panel.scale = Vector2(0.94, 0.94)
	var style := UITheme.chip_style(color)
	style.set_content_margin_all(UITheme.SPACE_SM)
	panel.add_theme_stylebox_override("panel", style)

	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 2)
	panel.add_child(col)

	var title := Label.new()
	title.text = "Chore"
	title.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	title.add_theme_color_override("font_color", color)
	col.add_child(title)

	var body := Label.new()
	var hrs := ""
	if chore_hours > 0.001:
		hrs = " (%.2f h)" % chore_hours
	body.text = "%s%s" % [label, hrs]
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(TOAST_WIDTH - 24.0, 0.0)
	body.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	body.add_theme_color_override("font_color", UITheme.C_TEXT)
	col.add_child(body)

	var btn := Button.new()
	btn.text = "Confirm"
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	btn.add_theme_color_override("font_color", color)
	btn.add_theme_stylebox_override("normal", _part_up_btn_style(Color(color, 0.12)))
	btn.add_theme_stylebox_override("hover", _part_up_btn_style(Color(color, 0.22)))
	btn.add_theme_stylebox_override("pressed", _part_up_btn_style(Color(color, 0.30)))
	btn.pressed.connect(func():
		if on_confirm.is_valid():
			on_confirm.call()
		else:
			var sgv := get_tree().root.find_child("SystemGraphView", true, false)
			if sgv != null and sgv.has_method("confirm_recipe_chore"):
				sgv.call("confirm_recipe_chore", item_id)
		_fade_and_remove(panel)
	)
	col.add_child(btn)
	return panel


func _level_color(level: Level) -> Color:
	match level:
		Level.OK:
			return UITheme.C_OK
		Level.WARN:
			return UITheme.C_WARN
		Level.ERROR:
			return UITheme.C_ERROR
		_:
			return UITheme.C_INFO


func _level_icon(level: Level) -> String:
	match level:
		Level.OK:
			return "✓"
		Level.WARN:
			return "⚠"
		Level.ERROR:
			return "✕"
		_:
			return "ℹ"


## Untyped on purpose: a timer can fire after the toast was freed, and a
## typed parameter errors on the freed object before the check below runs.
func _fade_and_remove(entry) -> void:
	if not is_instance_valid(entry):
		return
	var tw := create_tween()
	tw.tween_property(entry, "modulate:a", 0.0, FADE_S)
	tw.tween_callback(_remove_entry.bind(entry))


func _remove_entry(entry) -> void:
	if not is_instance_valid(entry):
		return
	_entries.erase(entry)
	entry.queue_free()


func _connect_service_signals() -> void:
	var weather := get_node_or_null("/root/WeatherService")
	if weather != null:
		if weather.has_signal("weather_fetch_failed") \
				and not weather.weather_fetch_failed.is_connected(_on_weather_fetch_failed):
			weather.weather_fetch_failed.connect(_on_weather_fetch_failed)
		if weather.has_signal("forecast_fetch_failed") \
				and not weather.forecast_fetch_failed.is_connected(_on_forecast_fetch_failed):
			weather.forecast_fetch_failed.connect(_on_forecast_fetch_failed)


func _on_weather_fetch_failed(reason: String) -> void:
	show_toast(I18n.f("Weather data unavailable — {reason}", {"reason": reason}), Level.WARN)


func _on_forecast_fetch_failed(reason: String) -> void:
	show_toast(I18n.f("Forecast unavailable — {reason}", {"reason": reason}), Level.WARN)
